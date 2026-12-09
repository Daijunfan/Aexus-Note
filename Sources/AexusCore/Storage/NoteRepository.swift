import Foundation

public enum RepositoryError: Error, LocalizedError, Sendable {
    case folderNotFound(UUID), noteNotFound(UUID), folderCycleDetected, cannotDeleteDefaultFolder
    case lockedNoteRequiresPassword, corruptedDocument(UUID), invalidOperation(String)
    public var errorDescription: String? {
        switch self {
        case .folderNotFound(let id): return "Folder not found: \(id)"
        case .noteNotFound(let id): return "Note not found: \(id)"
        case .folderCycleDetected: return "Moving this folder would create a parent cycle."
        case .cannotDeleteDefaultFolder: return "The default Notes folder cannot be deleted."
        case .lockedNoteRequiresPassword: return "A password is required to lock or unlock this note."
        case .corruptedDocument(let id): return "Refused to overwrite corrupted document data for note \(id)."
        case .invalidOperation(let msg): return msg
        }
    }
}

/// Primary repository orchestrating Folders, Notes, Smart Folders, Tags, Links, Attachments, Versions, Templates, and Settings.
public final class NoteRepository: @unchecked Sendable {
    public let database: DatabaseManager
    public let attachmentStore: AttachmentStore
    public let cryptoService: NoteCryptoService
    private static let defaultFolderMetadataKey = "default_notes_folder_id"
    private static let settingsMetadataKey = "app_settings_json"
    private static let folderColumns = "id, name, parent_id, icon, color_hex, sort_order, sort_preference, created_at, updated_at"
    private static let attachmentColumns = "id, note_id, kind, filename, mime_type, ut_type_identifier, byte_size, relative_path, ocr_text, created_at"
    private static let versionColumns = "id, note_id, title, document_json, plain_text, reason, created_at"
    private struct WriterIndexCache {
        var dataVersion: Int
        var totalChanges: Int
        var linkTargets: LinkAndTagParser.PrebuiltLinkTargets?
        var ftsRowIDs: [UUID: Int64] = [:]
        func matches(dataVersion: Int, totalChanges: Int) -> Bool {
            self.dataVersion == dataVersion && self.totalChanges == totalChanges
        }
    }
    private static let emptyGraphPlaceholder = NoteDocument.empty()
    private static let emptyLockedDocument = NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: [])
    private let defaultFolderLock = NSLock()
    private var cachedDefaultFolderId: UUID?
    private let writerIndexCacheLock = NSLock()
    private var writerIndexCache: WriterIndexCache?
    internal let incomingLinkRepairState = IncomingLinkRepairState()
    internal static func makeEncoder() -> JSONEncoder { AexusJSON.epochEncoder }
    internal static func makeDecoder() -> JSONDecoder { AexusJSON.epochDecoder }
    public init(database: DatabaseManager, attachmentStore: AttachmentStore = AttachmentStore(), cryptoService: NoteCryptoService? = nil) {
        self.database = database
        self.attachmentStore = attachmentStore
        self.cryptoService = cryptoService ?? NoteCryptoService(database: database)
    }

    // MARK: - Folders
    @discardableResult public func defaultNotesFolder() throws -> Folder {
        defaultFolderLock.lock(); let cachedId = cachedDefaultFolderId; defaultFolderLock.unlock()
        if let cachedId, let existing = try fetchFolder(id: cachedId) { return existing }
        if let data = try database.metadataValue(forKey: Self.defaultFolderMetadataKey),
           let folderId = UUID(uuidString: String(data: data, encoding: .utf8) ?? ""),
           let existing = try fetchFolder(id: folderId) {
            defaultFolderLock.lock(); cachedDefaultFolderId = existing.id; defaultFolderLock.unlock()
            return existing
        }
        let folder = try database.inTransaction { conn -> Folder in
            if let metadata = try conn.queryOne("SELECT value FROM metadata WHERE key = ?;", params: [.text(Self.defaultFolderMetadataKey)], map: { $0.blob(0) ?? Data() }),
               let id = UUID(uuidString: String(data: metadata, encoding: .utf8) ?? ""),
               let existing = try conn.queryOne("SELECT \(Self.folderColumns) FROM folders WHERE id = ?;", params: [.uuid(id)], map: Self.mapFolder) {
                return existing
            }
            let existing = try conn.queryOne(
                "SELECT \(Self.folderColumns) FROM folders WHERE name = 'Notes' AND parent_id IS NULL ORDER BY sort_order ASC, created_at ASC LIMIT 1;",
                map: Self.mapFolder
            )
            let resolved: Folder
            if let existing {
                resolved = existing
            } else {
                let order = try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM folders;")
                let now = Date()
                resolved = Folder(name: "Notes", sortOrder: order, createdAt: now, updatedAt: now)
                try Self.insertFolder(resolved, on: conn)
            }
            try conn.run(
                "INSERT INTO metadata(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                params: [.text(Self.defaultFolderMetadataKey), .blob(Data(resolved.id.uuidString.utf8))]
            )
            return resolved
        }
        defaultFolderLock.lock(); cachedDefaultFolderId = folder.id; defaultFolderLock.unlock()
        return folder
    }
    public func fetchFolder(id: UUID) throws -> Folder? {
        try database.read { try $0.queryOne("SELECT \(Self.folderColumns) FROM folders WHERE id = ?;", params: [.uuid(id)], map: Self.mapFolder) }
    }
    public func fetchAllFolders() throws -> [Folder] {
        try database.read { try $0.query("SELECT \(Self.folderColumns) FROM folders ORDER BY sort_order ASC, created_at ASC;", map: Self.mapFolder) }
    }
    @discardableResult public func createFolder(
        name: String, parentId: UUID? = nil, icon: String = "folder", colorHex: String? = nil,
        sortOrder: Int? = nil, sortPreference: NoteSortOption? = nil
    ) throws -> Folder {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines), now = Date()
        return try database.inTransaction { conn in
            if let parentId, try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(parentId)]) == 0 {
                throw RepositoryError.folderNotFound(parentId)
            }
            let nextOrder = try sortOrder ?? conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM folders;")
            let folder = Folder(
                id: UUID(), name: trimmed.isEmpty ? "New Folder" : trimmed, parentId: parentId,
                icon: icon, colorHex: colorHex, sortOrder: nextOrder, sortPreference: sortPreference, createdAt: now, updatedAt: now
            )
            try Self.insertFolder(folder, on: conn)
            return folder
        }
    }
    public func updateFolder(_ folder: Folder) throws {
        var updated = folder; updated.updatedAt = Date()
        try database.inTransaction { try Self.updateFolder(updated, on: $0) }
    }
    private static func updateFolder(_ updated: Folder, on conn: DatabaseConnection) throws {
        guard try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(updated.id)]) > 0 else {
            throw RepositoryError.folderNotFound(updated.id)
        }
        if let newParent = updated.parentId { try validateNoFolderCycle(folderId: updated.id, proposedParentId: newParent, on: conn) }
        try conn.run(
            "UPDATE folders SET name = ?, parent_id = ?, icon = ?, color_hex = ?, sort_order = ?, sort_preference = ?, updated_at = ? WHERE id = ?;",
            params: [.text(updated.name), .optionalUUID(updated.parentId), .text(updated.icon), .optionalText(updated.colorHex),
                     .int(Int64(updated.sortOrder)), .optionalText(updated.sortPreference?.rawValue), .date(updated.updatedAt), .uuid(updated.id)]
        )
    }
    public func moveFolder(id: UUID, newParentId: UUID?) throws {
        try database.inTransaction { conn in
            guard var folder = try conn.queryOne("SELECT \(Self.folderColumns) FROM folders WHERE id = ?;", params: [.uuid(id)], map: Self.mapFolder) else {
                throw RepositoryError.folderNotFound(id)
            }
            folder.parentId = newParentId; folder.updatedAt = Date()
            try Self.updateFolder(folder, on: conn)
        }
    }
    public func deleteFolder(id: UUID) throws {
        let defaultFolder = try defaultNotesFolder()
        if id == defaultFolder.id { throw RepositoryError.cannotDeleteDefaultFolder }
        let now = Date()
        try database.inTransaction { conn in
            guard let target = try conn.queryOne("SELECT \(Self.folderColumns) FROM folders WHERE id = ?;", params: [.uuid(id)], map: Self.mapFolder) else {
                throw RepositoryError.folderNotFound(id)
            }
            try conn.run("UPDATE folders SET parent_id = ?, updated_at = ? WHERE parent_id = ?;", params: [.optionalUUID(target.parentId), .date(now), .uuid(id)])
            let descendants: [(String, UUID)] = try conn.query(
                """
                WITH RECURSIVE descendants(kind, id) AS (
                    SELECT 'notes', id FROM notes WHERE folder_id = ?1
                    UNION SELECT 'notion', id FROM block_pages WHERE folder_id = ?1 AND is_template = 0
                    UNION SELECT 'notes', n.id FROM descendants d JOIN notes n ON n.parent_note_id = d.id WHERE d.kind = 'notes'
                    UNION SELECT 'notion', p.id FROM descendants d JOIN block_pages p ON p.parent_note_id = d.id WHERE d.kind = 'notes' AND p.is_template = 0
                    UNION SELECT 'notes', n.id FROM descendants d JOIN notes n ON n.parent_page_id = d.id WHERE d.kind = 'notion' AND n.parent_note_id IS NULL
                    UNION SELECT 'notion', p.id FROM descendants d JOIN block_pages p ON p.parent_page_id = d.id WHERE d.kind = 'notion' AND p.parent_note_id IS NULL AND p.is_template = 0
                )
                SELECT kind, id FROM descendants;
                """,
                params: [.uuid(id)]
            ) { ($0.string(0), try $0.uuid(1)) }
            let affectedNotes = descendants.compactMap { $0.0 == "notes" ? $0.1 : nil }
            let affectedBlockPages = descendants.compactMap { $0.0 == "notion" ? $0.1 : nil }
            for start in stride(from: 0, to: affectedNotes.count, by: 450) {
                let slice = affectedNotes[start..<min(start + 450, affectedNotes.count)]
                let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
                try conn.run(
                    "UPDATE notes SET folder_id = ?, page_trash_root_id = CASE WHEN is_deleted = 0 THEN ? ELSE page_trash_root_id END, is_deleted = 1, deleted_at = COALESCE(deleted_at, ?), is_pinned = 0, updated_at = ? WHERE id IN (\(placeholders));",
                    params: [.uuid(defaultFolder.id), .uuid(id), .date(now), .date(now)] + slice.map { .uuid($0) }
                )
            }
            for start in stride(from: 0, to: affectedBlockPages.count, by: 450) {
                let slice = affectedBlockPages[start..<min(start + 450, affectedBlockPages.count)]
                let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
                try conn.run(
                    "UPDATE block_pages SET folder_id = ?, page_trash_root_id = CASE WHEN is_deleted = 0 THEN ? ELSE page_trash_root_id END, is_deleted = 1, updated_at = ? WHERE id IN (\(placeholders)) AND is_template = 0;",
                    params: [.uuid(defaultFolder.id), .uuid(id), .date(now)] + slice.map { .uuid($0) }
                )
            }
            try conn.run("UPDATE block_pages SET folder_id = NULL WHERE folder_id = ?;", params: [.uuid(id)])
            try Self.deleteUUIDsInBatches(table: "notes_fts", column: "note_id", ids: affectedNotes, on: conn)
            try Self.deleteUUIDsInBatches(table: "note_tasks_index", column: "note_id", ids: affectedNotes, on: conn)
            try conn.run("DELETE FROM folders WHERE id = ?;", params: [.uuid(id)])
        }
    }

    // MARK: - Notes
    public func hasAnyNotes(includeDeleted: Bool = true) throws -> Bool {
        try database.read { try $0.queryOne(includeDeleted ? "SELECT 1 FROM notes LIMIT 1;" : "SELECT 1 FROM notes WHERE is_deleted = 0 LIMIT 1;") { _ in true } ?? false }
    }
    public func fetchNoteId(matchingTitle title: String, includeDeleted: Bool = false) throws -> UUID? {
        try database.read {
            let filter = includeDeleted ? "title = ?" : "is_deleted = 0 AND title = ?"
            return try $0.queryOne("SELECT id FROM notes WHERE \(filter) ORDER BY is_pinned DESC, updated_at DESC LIMIT 1;", params: [.text(title)]) { try $0.uuid(0) }
        }
    }
    public func fetchAllNotes(includeDeleted: Bool = false) throws -> [Note] {
        try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            let tail = includeDeleted ? " ORDER BY is_pinned DESC, updated_at DESC;" : " WHERE is_deleted = 0 ORDER BY is_pinned DESC, updated_at DESC;"
            return try fetchNotesParallel(sql: Self.selectNotesSQL + tail)
        }
    }
    public func fetchNotesForGraph() throws -> [Note] {
        try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            try database.read { conn in
                let decoder = Self.makeDecoder()
                let sql = Self.noteSelectionSQL(document: "CASE WHEN has_checklist != 0 THEN document_json END", plainText: "''")
                    + " WHERE is_deleted = 0 AND is_locked = 0 ORDER BY is_pinned DESC, updated_at DESC;"
                return try conn.query(sql) { try Self.mapNote($0, decoder: decoder, sharedEmpty: Self.emptyGraphPlaceholder) }
            }
        }
    }
    public func fetchNotes(inFolder folderId: UUID, includeDeleted: Bool = false) throws -> [Note] {
        try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            let condition = includeDeleted ? "folder_id = ?" : "folder_id = ? AND is_deleted = 0"
            return try fetchNotesParallel(sql: Self.selectNotesSQL + " WHERE \(condition) ORDER BY is_pinned DESC, updated_at DESC;", params: [.uuid(folderId)])
        }
    }
    public func fetchNotes(ids: [UUID], includeDeleted: Bool = false) throws -> [Note] {
        guard !ids.isEmpty else { return [] }
        return try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            var seen = Set<UUID>()
            let uniqueIds = ids.filter { seen.insert($0).inserted }
            let encoded = try AexusJSON.encodeString(uniqueIds.map(\.uuidString))
            let deletedFilter = includeDeleted ? "" : " AND is_deleted = 0"
            let sql = Self.selectNotesSQL + " WHERE id IN (SELECT value FROM json_each(?))\(deletedFilter) ORDER BY is_pinned DESC, updated_at DESC;"
            return try fetchNotesParallel(sql: sql, params: [.text(encoded)])
        }
    }
    internal func fetchNotesByRawIDs(_ rawIDs: [String], includeDeleted: Bool = false) throws -> [String: Note] {
        try Task.checkCancellation()
        guard !rawIDs.isEmpty else { return [:] }
        return try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            let staged = try database.read { conn in
                try Self.fetchRawNotesByRawIDs(rawIDs, on: conn, includeDeleted: includeDeleted)
            }
            return try Self.decodeRawNotesByRawIDs(staged.rows, slab: staged.slab)
        }
    }
    internal func fetchNotesMatchingSQLWhere(whereClause: String, params: [SQLiteValue]) throws -> [Note] {
        try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            let sql = """
            SELECT n.id, n.folder_id, n.title, n.snippet, n.document_json, n.plain_text,
                   n.is_pinned, n.is_locked, n.is_quick_note, n.is_deleted, n.deleted_at,
                   n.created_at, n.updated_at, n.tags_json, n.has_checklist, n.has_attachments,
                   n.has_tables, n.has_sketches, n.has_links, n.has_math, n.word_count,
                   n.character_count, n.thumbnail_attachment_id, n.sort_order
            FROM notes n WHERE \(whereClause) ORDER BY n.is_pinned DESC, n.updated_at DESC;
            """
            return try fetchNotesParallel(sql: sql, params: params)
        }
    }
    internal func fetchActiveNoteLinkTargets() throws -> [(id: UUID, title: String)] {
        try database.read { try Self.fetchActiveNoteLinkTargets(on: $0) }
    }
    internal static func fetchActiveNoteLinkTargets(on conn: DatabaseConnection) throws -> [(id: UUID, title: String)] {
        try conn.query("SELECT id, title FROM notes WHERE is_deleted = 0;") { (try $0.uuid(0), $0.string(1)) }
    }
    public func fetchRecentlyDeletedNotes() throws -> [Note] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.query(Self.selectNotesSQL + " WHERE is_deleted = 1 ORDER BY deleted_at DESC, updated_at DESC;") { try Self.mapNote($0, decoder: decoder) }
        }
    }
    public func fetchNote(id: UUID) throws -> Note? {
        try database.read { try Self.fetchNote(id: id, on: $0) }
    }
    internal static func fetchNote(id: UUID, on conn: DatabaseConnection) throws -> Note? {
        let decoder = makeDecoder()
        return try conn.queryOne(selectNotesSQL + " WHERE id = ?;", params: [.uuid(id)]) { try mapNote($0, decoder: decoder) }
    }
    internal static func fetchNotesWithRawIdentity(rawIDs: [String], on conn: DatabaseConnection, includeDeleted: Bool = true) throws -> [(rawID: String, note: Note)] {
        guard !rawIDs.isEmpty else { return [] }
        let decoder = makeDecoder()
        let placeholders = Array(repeating: "?", count: rawIDs.count).joined(separator: ",")
        let deletedFilter = includeDeleted ? "" : " AND is_deleted = 0"
        return try conn.query(selectNotesSQL + " WHERE id IN (\(placeholders))\(deletedFilter) ORDER BY is_pinned DESC, updated_at DESC;", params: rawIDs.map { .text($0) }) {
            (rawID: $0.string(0), note: try mapNote($0, decoder: decoder))
        }
    }
    @discardableResult public func createNote(
        inFolder folderId: UUID? = nil, title: String = "", document: NoteDocument? = nil,
        isPinned: Bool = false, isQuickNote: Bool = false, placement: PageTreeDestination? = nil, id: UUID = UUID()
    ) throws -> Note {
        let resolvedFolderId = try folderId ?? defaultNotesFolder().id
        let initialDoc: NoteDocument = if let document { document }
        else if !title.isEmpty {
            NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: [.richText(id: UUID(), paragraphs: [RichParagraph(style: .title, runs: [TextRun(text: title)])])])
        } else { .empty() }
        let now = Date()
        let note = Note(
            id: id, folderId: resolvedFolderId, title: title, snippet: "", document: initialDoc, plainText: "",
            isPinned: isPinned, isLocked: false, isQuickNote: isQuickNote, isDeleted: false, deletedAt: nil,
            createdAt: now, updatedAt: now, sortOrder: try nextNoteSortOrder(in: resolvedFolderId)
        )
        return try saveNote(note, preserveUpdatedAt: true, placement: placement, duringEditing: false)
    }
    @discardableResult public func saveNote(_ note: Note, preserveUpdatedAt: Bool = false, duringEditing: Bool = false) throws -> Note {
        try saveNote(note, preserveUpdatedAt: preserveUpdatedAt, placement: nil, duringEditing: duringEditing)
    }
    private func saveNote(
        _ note: Note, preserveUpdatedAt: Bool, placement: PageTreeDestination?, duringEditing: Bool,
        removingLegacyTargetId: UUID? = nil, attachmentCopies: [Attachment]? = nil,
        onCommit: ((Note) -> Void)? = nil, transactionConnection: DatabaseConnection? = nil,
        indexOutgoingLinksInTransaction: Bool = false
    ) throws -> Note {
        if note.isLocked { return try saveLockedMetadataOnly(note, preserveUpdatedAt: preserveUpdatedAt) }
        return try AexusPerfMetrics.shared.measure(.noteSave) {
            var updated = note
            if !preserveUpdatedAt { updated.updatedAt = Date() }
            let encoder = Self.makeEncoder()
            var titleChangedOrNewlyActive = true
            let useWriterCache = transactionConnection == nil
            var pendingCache: WriterIndexCache?
            let persist: (DatabaseConnection) throws -> Void = { conn in
                var workingCache: WriterIndexCache?
                if useWriterCache {
                    let startDataVersion = try conn.scalarInt("PRAGMA data_version;")
                    let startTotalChanges = conn.totalChanges
                    self.writerIndexCacheLock.lock()
                    let existingCache = self.writerIndexCache
                    self.writerIndexCache = nil
                    self.writerIndexCacheLock.unlock()
                    if let existingCache, existingCache.matches(dataVersion: startDataVersion, totalChanges: startTotalChanges) {
                        workingCache = existingCache
                    } else {
                        workingCache = WriterIndexCache(dataVersion: startDataVersion, totalChanges: startTotalChanges)
                    }
                }
                let noteAttachments = try attachmentCopies ?? Self.fetchAttachments(for: updated.id, on: conn)
                let metrics = LinkAndTagParser.analyze(document: updated.document, attachments: noteAttachments)
                updated.title = metrics.title; updated.snippet = metrics.snippet; updated.plainText = metrics.plainText
                updated.tags = metrics.tags; updated.hasChecklist = metrics.hasChecklist; updated.hasAttachments = metrics.hasAttachments
                updated.hasTables = metrics.hasTables; updated.hasSketches = metrics.hasSketches; updated.hasLinks = metrics.hasLinks
                updated.hasMath = metrics.hasMath; updated.wordCount = metrics.wordCount; updated.characterCount = metrics.characterCount
                if updated.thumbnailAttachmentId == nil { updated.thumbnailAttachmentId = metrics.thumbnailAttachmentId }
                let docData = try FastNoteDocumentCodec.encodeDocument(updated.document) ?? encoder.encode(updated.document)
                let tagsJSON = (try? AexusJSON.encodeString(updated.tags)) ?? "[]"
                let combinedOCR = noteAttachments.compactMap(\.ocrText).joined(separator: "\n")
                if duringEditing {
                    guard let existing = try conn.queryOne(
                        "SELECT folder_id, sort_order, is_deleted, deleted_at, is_pinned, title FROM notes WHERE id = ?;",
                        params: [.uuid(updated.id)],
                        map: { (try $0.uuid(0), $0.int(1), $0.int(2) != 0, $0.optionalDate(3), $0.int(4) != 0, $0.string(5)) }
                    ) else { throw RepositoryError.noteNotFound(updated.id) }
                    (updated.folderId, updated.sortOrder, updated.isDeleted, updated.deletedAt, updated.isPinned) = (existing.0, existing.1, existing.2, existing.3, existing.4)
                    titleChangedOrNewlyActive = existing.5 != updated.title
                } else if transactionConnection == nil {
                    if let existing = try conn.queryOne("SELECT title, is_deleted FROM notes WHERE id = ?;", params: [.uuid(updated.id)], map: { ($0.string(0), $0.int(1) != 0) }) {
                        titleChangedOrNewlyActive = existing.0 != updated.title || (existing.1 && !updated.isDeleted)
                    } else {
                        titleChangedOrNewlyActive = true
                    }
                }
                guard try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(updated.folderId)]) > 0 else {
                    throw RepositoryError.folderNotFound(updated.folderId)
                }
                if metrics.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !metrics.hasTables, !metrics.hasSketches, !metrics.hasAttachments,
                   let existingBlob = (try conn.queryOne("SELECT document_json FROM notes WHERE id = ? AND is_locked = 0;", params: [.uuid(updated.id)]) { $0.blob(0) }) ?? nil,
                   !existingBlob.isEmpty, (try? Self.makeDecoder().decode(NoteDocument.self, from: existingBlob)) == nil {
                    throw RepositoryError.corruptedDocument(updated.id)
                }
                try conn.run(
                    """
                    INSERT INTO notes (
                        id, folder_id, title, snippet, document_json, plain_text, encrypted_payload, salt,
                        is_pinned, is_locked, is_quick_note, is_deleted, deleted_at, created_at, updated_at, tags_json,
                        has_checklist, has_attachments, has_tables, has_sketches, has_links, has_math,
                        word_count, character_count, thumbnail_attachment_id, sort_order
                    ) VALUES (?, ?, ?, ?, ?, ?, NULL, NULL, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        folder_id = excluded.folder_id, title = excluded.title, snippet = excluded.snippet,
                        document_json = excluded.document_json, plain_text = excluded.plain_text, encrypted_payload = NULL,
                        salt = NULL, is_pinned = excluded.is_pinned, is_locked = 0, is_quick_note = excluded.is_quick_note,
                        is_deleted = excluded.is_deleted, deleted_at = excluded.deleted_at, updated_at = excluded.updated_at,
                        tags_json = excluded.tags_json, has_checklist = excluded.has_checklist,
                        has_attachments = excluded.has_attachments, has_tables = excluded.has_tables,
                        has_sketches = excluded.has_sketches, has_links = excluded.has_links, has_math = excluded.has_math,
                        word_count = excluded.word_count, character_count = excluded.character_count,
                        thumbnail_attachment_id = excluded.thumbnail_attachment_id, sort_order = excluded.sort_order;
                    """,
                    params: [
                        .uuid(updated.id), .uuid(updated.folderId), .text(updated.title), .text(updated.snippet),
                        .blob(docData), .text(updated.plainText), .bool(updated.isPinned), .bool(updated.isQuickNote),
                        .bool(updated.isDeleted), .optionalDate(updated.deletedAt), .date(updated.createdAt), .date(updated.updatedAt),
                        .text(tagsJSON), .bool(updated.hasChecklist), .bool(updated.hasAttachments), .bool(updated.hasTables),
                        .bool(updated.hasSketches), .bool(updated.hasLinks), .bool(updated.hasMath),
                        .int(Int64(updated.wordCount)), .int(Int64(updated.characterCount)),
                        .optionalUUID(updated.thumbnailAttachmentId), .int(Int64(updated.sortOrder))
                    ]
                )
                if let placement {
                    let placed = try PageTreeRepository.placeNewLeaf(.init(kind: .notes, id: updated.id), in: placement, fallbackFolderId: updated.folderId, on: conn)
                    updated.sortOrder = placed.sortOrder
                    if let placedFolder = placed.folderId { updated.folderId = placedFolder }
                }
                for attachment in attachmentCopies ?? [] { try Self.upsertAttachment(attachment, on: conn) }
                if var cache = workingCache {
                    let nextRowID = try Self.syncFTS(on: conn, note: updated, ocrText: combinedOCR, cachedRowID: cache.ftsRowIDs[updated.id])
                    if let nextRowID { cache.ftsRowIDs[updated.id] = nextRowID } else { cache.ftsRowIDs.removeValue(forKey: updated.id) }
                    if titleChangedOrNewlyActive || updated.isDeleted { cache.linkTargets = nil }
                    if metrics.hasLinks {
                        let prebuilt: LinkAndTagParser.PrebuiltLinkTargets
                        if let cached = cache.linkTargets {
                            prebuilt = cached
                        } else {
                            prebuilt = LinkAndTagParser.PrebuiltLinkTargets(targets: try Self.fetchActiveNoteLinkTargets(on: conn))
                            cache.linkTargets = prebuilt
                        }
                        try Self.replaceOutgoingLinks(LinkAndTagParser.extractLinks(sourceNoteId: updated.id, document: updated.document, prebuiltTargets: prebuilt), for: updated.id, on: conn)
                    } else {
                        try conn.run("DELETE FROM note_links WHERE source_note_id = ?;", params: [.uuid(updated.id)])
                    }
                    workingCache = cache
                } else {
                    _ = try Self.syncFTS(on: conn, note: updated, ocrText: combinedOCR)
                    if transactionConnection == nil || indexOutgoingLinksInTransaction {
                        if metrics.hasLinks {
                            let targets = try Self.fetchActiveNoteLinkTargets(on: conn)
                            try Self.replaceOutgoingLinks(LinkAndTagParser.extractLinks(sourceNoteId: updated.id, document: updated.document, noteTargets: targets), for: updated.id, on: conn)
                        } else {
                            try conn.run("DELETE FROM note_links WHERE source_note_id = ?;", params: [.uuid(updated.id)])
                        }
                    }
                }
                if let removingLegacyTargetId { _ = try Self.removeLegacyNoteConnection(from: updated.id, to: removingLegacyTargetId, on: conn) }
                try Self.syncNoteTasksIndexOnConnection(conn, noteId: updated.id, document: updated.document, isDeleted: updated.isDeleted, isLocked: updated.isLocked)
                if var cache = workingCache {
                    cache.totalChanges = conn.totalChanges
                    pendingCache = cache
                }
            }
            if let transactionConnection { try persist(transactionConnection); return updated }
            try database.perform { conn in
                try conn.execute("BEGIN IMMEDIATE;")
                do {
                    try persist(conn)
                    try conn.execute("COMMIT;")
                } catch {
                    try? conn.execute("ROLLBACK;")
                    throw error
                }
                // Stamp totalChanges AFTER COMMIT because FTS5 flushes shadow-table writes during COMMIT.
                if var cache = pendingCache {
                    cache.totalChanges = conn.totalChanges
                    writerIndexCacheLock.lock()
                    writerIndexCache = cache
                    writerIndexCacheLock.unlock()
                }
            }
            onCommit?(updated)
            if titleChangedOrNewlyActive { try refreshIncomingLinks(for: updated) }
            return updated
        }
    }
    private func refreshIncomingLinks(for note: Note) throws {
        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !note.isDeleted else { return }
        if case .failed(let stage, let error) = runIncomingLinkRefresh(noteID: note.id, titleHint: title), stage == .incomingLinkInput { throw error }
    }

    // MARK: - Note Locking & Encryption
    private static func scrubLockedNoteCopy(_ note: inout Note, now: Date) {
        note.document = NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: [])
        note.plainText = ""; note.snippet = ""; note.tags = []
        note.hasChecklist = false; note.hasAttachments = false; note.hasTables = false
        note.hasSketches = false; note.hasLinks = false; note.hasMath = false
        note.wordCount = 0; note.characterCount = 0; note.thumbnailAttachmentId = nil
        note.isLocked = true; note.updatedAt = now
    }
    @discardableResult public func lockNote(id: UUID, password: String) throws -> Note {
        guard !password.isEmpty else { throw RepositoryError.lockedNoteRequiresPassword }
        guard var note = try fetchNote(id: id) else { throw RepositoryError.noteNotFound(id) }
        if note.isLocked { return note }
        let payload = try cryptoService.encrypt(document: note.document, password: password)
        let salt = cryptoService.extractSalt(from: payload), now = Date()
        try database.inTransaction { conn in
            try conn.run(
                """
                UPDATE notes SET document_json = NULL, plain_text = '', snippet = '', encrypted_payload = ?, salt = ?,
                    is_locked = 1, tags_json = '[]', has_checklist = 0, has_attachments = 0, has_tables = 0,
                    has_sketches = 0, has_links = 0, has_math = 0, word_count = 0, character_count = 0,
                    thumbnail_attachment_id = NULL, updated_at = ?
                WHERE id = ?;
                """,
                params: [.blob(payload), .optionalBlob(salt), .date(now), .uuid(id)]
            )
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(id)])
            try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(id)])
            try conn.run("DELETE FROM note_links WHERE source_note_id = ?;", params: [.uuid(id)])
            try conn.run("DELETE FROM note_versions WHERE note_id = ?;", params: [.uuid(id)])
            try conn.run("UPDATE attachments SET ocr_text = NULL WHERE note_id = ?;", params: [.uuid(id)])
            try DrawioRepository.redactLockedNotesOnConnection(conn, noteIds: [id])
        }
        Self.scrubLockedNoteCopy(&note, now: now)
        return note
    }
    public func unlockNote(id: UUID, password: String) throws -> Note {
        guard var note = try fetchNote(id: id) else { throw RepositoryError.noteNotFound(id) }
        guard note.isLocked else { return note }
        guard let payload = try database.read({ try $0.queryOne("SELECT encrypted_payload FROM notes WHERE id = ?;", params: [.uuid(id)]) { $0.blob(0) } ?? nil }) else {
            throw CryptoError.corruptedPayload
        }
        let document = try cryptoService.decrypt(payload: payload, password: password)
        let metrics = LinkAndTagParser.analyze(document: document, attachments: try fetchAttachments(for: id))
        note.document = document; note.title = metrics.title; note.snippet = metrics.snippet
        note.plainText = metrics.plainText; note.tags = metrics.tags
        note.wordCount = metrics.wordCount; note.characterCount = metrics.characterCount
        return note
    }
    @discardableResult public func saveLockedNote(_ note: Note, password: String) throws -> Note {
        let payload = try cryptoService.encrypt(document: note.document, password: password)
        let salt = cryptoService.extractSalt(from: payload)
        let metrics = LinkAndTagParser.analyze(document: note.document), now = Date()
        try database.inTransaction { conn in
            try conn.run(
                """
                UPDATE notes SET title = ?, snippet = '', document_json = NULL, plain_text = '', encrypted_payload = ?, salt = ?,
                    is_locked = 1, tags_json = '[]', has_checklist = 0, has_attachments = 0, has_tables = 0,
                    has_sketches = 0, has_links = 0, has_math = 0, word_count = 0, character_count = 0,
                    thumbnail_attachment_id = NULL, updated_at = ?
                WHERE id = ?;
                """,
                params: [.text(metrics.title), .blob(payload), .optionalBlob(salt), .date(now), .uuid(note.id)]
            )
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(note.id)])
            try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(note.id)])
            try conn.run("DELETE FROM note_versions WHERE note_id = ?;", params: [.uuid(note.id)])
            try conn.run("UPDATE attachments SET ocr_text = NULL WHERE note_id = ?;", params: [.uuid(note.id)])
        }
        var lockedCopy = note; lockedCopy.title = metrics.title
        Self.scrubLockedNoteCopy(&lockedCopy, now: now)
        return lockedCopy
    }
    @discardableResult public func removeLock(id: UUID, password: String) throws -> Note {
        var unlocked = try unlockNote(id: id, password: password)
        unlocked.isLocked = false
        return try saveNote(unlocked)
    }
    public func changeMasterPasswordAndReencryptLockedNotes(old: String, new: String, hint: String? = nil) throws {
        guard cryptoService.hasMasterPassword() else { throw CryptoError.masterPasswordNotSet }
        guard !new.isEmpty, cryptoService.verifyMasterPassword(old) else { throw CryptoError.invalidPassword }
        let newMaster = try cryptoService.prepareMasterPasswordRecords(password: new, hint: hint)
        let reencrypted: [(id: UUID, payload: Data, salt: Data?)] = try fetchAllNotes(includeDeleted: true).filter(\.isLocked).map { locked in
            let unlocked = try unlockNote(id: locked.id, password: old)
            let newPayload = try cryptoService.encrypt(document: unlocked.document, password: new)
            return (locked.id, newPayload, cryptoService.extractSalt(from: newPayload))
        }
        try database.inTransaction { conn in
            for item in reencrypted {
                try conn.run("UPDATE notes SET encrypted_payload = ?, salt = ? WHERE id = ?;", params: [.blob(item.payload), .optionalBlob(item.salt), .uuid(item.id)])
            }
            let upsertMeta = "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;"
            try conn.run(upsertMeta, params: [.text(NoteCryptoService.MetadataKey.salt), .blob(newMaster.salt)])
            try conn.run(upsertMeta, params: [.text(NoteCryptoService.MetadataKey.verifier), .blob(newMaster.verifier)])
            if let hintData = newMaster.hintData {
                try conn.run(upsertMeta, params: [.text(NoteCryptoService.MetadataKey.hint), .blob(hintData)])
            } else {
                try conn.run("DELETE FROM metadata WHERE key = ?;", params: [.text(NoteCryptoService.MetadataKey.hint)])
            }
        }
        cryptoService.syncInMemoryMasterPassword(salt: newMaster.salt, verifier: newMaster.verifier, hintData: newMaster.hintData)
    }
    private func saveLockedMetadataOnly(_ note: Note, preserveUpdatedAt: Bool) throws -> Note {
        var updated = note
        if !preserveUpdatedAt { updated.updatedAt = Date() }
        try database.inTransaction { conn in
            guard try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(updated.folderId)]) > 0 else {
                throw RepositoryError.folderNotFound(updated.folderId)
            }
            if try conn.scalarInt("SELECT COUNT(*) FROM notes WHERE id = ?;", params: [.uuid(updated.id)]) > 0 {
                try conn.run(
                    "UPDATE notes SET folder_id = ?, is_pinned = ?, is_quick_note = ?, is_deleted = ?, deleted_at = ?, updated_at = ?, sort_order = ?, document_json = NULL, plain_text = '', snippet = '' WHERE id = ?;",
                    params: [.uuid(updated.folderId), .bool(updated.isPinned), .bool(updated.isQuickNote), .bool(updated.isDeleted),
                             .optionalDate(updated.deletedAt), .date(updated.updatedAt), .int(Int64(updated.sortOrder)), .uuid(updated.id)]
                )
            } else {
                try conn.run(
                    """
                    INSERT INTO notes (
                        id, folder_id, title, snippet, document_json, plain_text, encrypted_payload, salt,
                        is_pinned, is_locked, is_quick_note, is_deleted, deleted_at, created_at, updated_at, tags_json,
                        has_checklist, has_attachments, has_tables, has_sketches, has_links, has_math,
                        word_count, character_count, thumbnail_attachment_id, sort_order
                    ) VALUES (?, ?, ?, '', NULL, '', NULL, NULL, ?, 1, ?, ?, ?, ?, ?, '[]', 0, 0, 0, 0, 0, 0, 0, 0, NULL, ?);
                    """,
                    params: [.uuid(updated.id), .uuid(updated.folderId), .text(updated.title), .bool(updated.isPinned),
                             .bool(updated.isQuickNote), .bool(updated.isDeleted), .optionalDate(updated.deletedAt),
                             .date(updated.createdAt), .date(updated.updatedAt), .int(Int64(updated.sortOrder))]
                )
            }
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(updated.id)])
            try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(updated.id)])
        }
        updated.document = NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: [])
        updated.plainText = ""; updated.snippet = ""; updated.tags = []
        return updated
    }

    // MARK: - Note Lifecycle Actions
    public func softDeleteNote(id: UUID) throws { try PageTreeRepository(notes: self).trash(.init(kind: .notes, id: id)) }
    public func restoreNote(id: UUID) throws { try PageTreeRepository(notes: self).restore(.init(kind: .notes, id: id)) }
    internal static func setPageTreeNoteDeleted(_ deleted: Bool, id: UUID, trashRootId: UUID?, now: Date, on conn: DatabaseConnection) throws {
        if deleted {
            try conn.run(
                "UPDATE notes SET is_deleted = 1, deleted_at = ?, is_pinned = 0, updated_at = ?, page_trash_root_id = ? WHERE id = ?;",
                params: [.date(now), .date(now), .optionalUUID(trashRootId), .uuid(id)]
            )
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(id)])
            try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(id)])
            return
        }
        guard var existing = try conn.queryOne(selectNotesSQL + " WHERE id = ?;", params: [.uuid(id)], map: mapNote(_:)) else {
            throw RepositoryError.noteNotFound(id)
        }
        existing.isDeleted = false
        try conn.run("UPDATE notes SET is_deleted = 0, deleted_at = NULL, updated_at = ?, page_trash_root_id = NULL WHERE id = ?;", params: [.date(now), .uuid(id)])
        let ocr = existing.isLocked ? [] : try conn.query("SELECT ocr_text FROM attachments WHERE note_id = ? AND ocr_text IS NOT NULL ORDER BY created_at;", params: [.uuid(id)]) { $0.string(0) }
        try syncFTS(on: conn, note: existing, ocrText: ocr.joined(separator: "\n"))
        try syncNoteTasksIndexOnConnection(conn, noteId: id, document: existing.isLocked ? nil : existing.document, isDeleted: false, isLocked: existing.isLocked)
        if !existing.isLocked {
            let targets = try fetchActiveNoteLinkTargets(on: conn)
            try replaceOutgoingLinks(LinkAndTagParser.extractLinks(sourceNoteId: id, document: existing.document, noteTargets: targets), for: id, on: conn)
        }
    }
    public func permanentlyDeleteNote(id: UUID) throws {
        try database.inTransaction { conn in
            try DrawioRepository.stripDeletedNotesOnConnection(conn, noteIds: [id])
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(id)])
            try conn.run("DELETE FROM notes WHERE id = ?;", params: [.uuid(id)])
        }
        try attachmentStore.deleteNoteDirectory(noteId: id)
    }
    @discardableResult public func purgeDeletedNotes(olderThanDays days: Int = 30, now: Date = Date()) throws -> Int {
        let cutoff = now.addingTimeInterval(-TimeInterval(max(0, days)) * 86_400)
        let expiredIds: [UUID] = try database.inTransaction { conn in
            let ids = try conn.query("SELECT id FROM notes WHERE is_deleted = 1 AND deleted_at IS NOT NULL AND deleted_at < ?;", params: [.date(cutoff)]) { try $0.uuid(0) }
            guard !ids.isEmpty else { return [] }
            try DrawioRepository.stripDeletedNotesOnConnection(conn, noteIds: ids)
            try Self.deleteUUIDsInBatches(table: "notes_fts", column: "note_id", ids: ids, on: conn)
            try Self.deleteUUIDsInBatches(table: "notes", column: "id", ids: ids, on: conn)
            return ids
        }
        for noteId in expiredIds { try attachmentStore.deleteNoteDirectory(noteId: noteId) }
        return expiredIds.count
    }
    @discardableResult public func duplicateNote(id: UUID) throws -> Note {
        guard let source = try fetchNote(id: id) else { throw RepositoryError.noteNotFound(id) }
        let placement = try database.read { try PageTreeRepository.parent(of: .init(kind: .notes, id: id), on: $0).map(PageTreeDestination.page) ?? .folder(source.folderId) }
        let copyId = UUID()
        var committedCopy: Note?
        do {
            let originals = try database.readTransaction { try Self.duplicateAttachmentSources(for: source, on: $0) }
            let (copy, attachments) = try stageDuplicate(source, id: copyId, rootTitle: "\(source.title) Copy", folderId: source.folderId, sortOrder: source.sortOrder, now: Date(), originals: originals)
            return try saveNote(copy, preserveUpdatedAt: true, placement: placement, duringEditing: false, attachmentCopies: attachments, onCommit: { committedCopy = $0 })
        } catch {
            if let committedCopy { return committedCopy }
            try? attachmentStore.deleteNoteDirectory(noteId: copyId)
            throw error
        }
    }
    internal func duplicateTreeNote(
        _ source: Note, id: UUID, rootTitle: String?, folderId: UUID, sortOrder: Int, now: Date,
        references: PageTreeCopyReferences, on conn: DatabaseConnection
    ) throws -> Note {
        let originals = try Self.duplicateAttachmentSources(for: source, on: conn)
        let (staged, attachments) = try stageDuplicate(source, id: id, rootTitle: rootTitle, folderId: folderId, sortOrder: sortOrder, now: now, originals: originals)
        var copy = staged; references.remap(&copy.document)
        return try saveNote(copy, preserveUpdatedAt: true, placement: nil, duringEditing: false, attachmentCopies: attachments, transactionConnection: conn)
    }
    internal static func indexOutgoingLinks(_ notes: [Note], on conn: DatabaseConnection) throws {
        guard !notes.isEmpty else { return }
        let targets = try fetchActiveNoteLinkTargets(on: conn)
        for note in notes {
            try replaceOutgoingLinks(LinkAndTagParser.extractLinks(sourceNoteId: note.id, document: note.document, noteTargets: targets), for: note.id, on: conn)
        }
    }
    private static func duplicateAttachmentSources(for source: Note, on conn: DatabaseConnection) throws -> [Attachment] {
        guard !source.isLocked else { throw RepositoryError.invalidOperation("Unlock a locked note before duplicating it.") }
        var originals = try fetchAttachments(for: source.id, on: conn)
        var seen = Set(originals.map(\.id))
        let referencedIds = source.document.referencedAttachmentIds.filter { seen.insert($0).inserted }
        let referenced = try attachmentSources(ids: referencedIds, on: conn)
        for id in referencedIds {
            guard let attachment = referenced[id] else { throw RepositoryError.invalidOperation("Cannot duplicate a note with an unavailable attachment (\(id)).") }
            originals.append(attachment)
        }
        return originals
    }
    private static func attachmentSources(ids: [UUID], on conn: DatabaseConnection) throws -> [UUID: Attachment] {
        guard !ids.isEmpty else { return [:] }
        var attachments: [UUID: Attachment] = [:]; attachments.reserveCapacity(ids.count)
        for start in stride(from: 0, to: ids.count, by: 450) {
            let batch = Array(ids[start..<min(start + 450, ids.count)])
            let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
            let rows = try conn.query(
                "SELECT a.id, a.note_id, a.kind, a.filename, a.mime_type, a.ut_type_identifier, a.byte_size, a.relative_path, a.ocr_text, a.created_at FROM attachments a JOIN notes n ON a.note_id = n.id WHERE a.id IN (\(placeholders)) AND n.is_locked = 0;",
                params: batch.map { .uuid($0) }, map: mapAttachment
            )
            for attachment in rows { attachments[attachment.id] = attachment }
        }
        return attachments
    }
    private func stageDuplicate(_ source: Note, id: UUID, rootTitle: String?, folderId: UUID, sortOrder: Int, now: Date, originals: [Attachment]) throws -> (Note, [Attachment]) {
        var document = source.document
        if let rootTitle, case .richText(let segmentId, var paragraphs)? = document.segments.first, !paragraphs.isEmpty {
            paragraphs[0].runs = [TextRun(text: rootTitle)]
            document.segments[0] = .richText(id: segmentId, paragraphs: paragraphs)
        }
        var attachmentIds: [UUID: UUID] = [:]
        let attachments = try originals.map { original -> Attachment in
            let copy = try attachmentStore.copyAttachment(original, toNote: id)
            attachmentIds[original.id] = copy.id
            return copy
        }
        document.remapAttachmentReferences(attachmentIds)
        let copy = Note(
            id: id, folderId: folderId, title: rootTitle ?? source.title, document: document, isQuickNote: source.isQuickNote,
            createdAt: now, updatedAt: now, thumbnailAttachmentId: source.thumbnailAttachmentId.flatMap { attachmentIds[$0] }, sortOrder: sortOrder
        )
        return (copy, attachments)
    }
    private func nextNoteSortOrder(in folderId: UUID) throws -> Int {
        try database.read { try $0.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM notes WHERE folder_id = ? AND is_deleted = 0;", params: [.uuid(folderId)]) }
    }
    @discardableResult public func moveNote(id: UUID, toFolder folderId: UUID) throws -> Int {
        try PageTreeRepository(notes: self).move(.init(kind: .notes, id: id), to: .folder(folderId))
    }
    @discardableResult public func reorderNotes(inFolder folderId: UUID, orderedNoteIds: [UUID], movingNoteIds: Set<UUID> = [], setManualSortPreference: Bool = true) throws -> [UUID: Int] {
        guard try fetchFolder(id: folderId) != nil else { throw RepositoryError.folderNotFound(folderId) }
        let now = Date()
        return try database.inTransaction { conn in
            let existingInFolder = try conn.query("SELECT id FROM notes WHERE folder_id = ? AND is_deleted = 0 ORDER BY sort_order ASC, updated_at DESC;", params: [.uuid(folderId)]) { try $0.uuid(0) }
            let existingSet = Set(existingInFolder)
            let candidateMovingIds = Array(movingNoteIds).filter { !existingSet.contains($0) }
            var validMovingIds = Set<UUID>()
            for start in stride(from: 0, to: candidateMovingIds.count, by: 450) {
                let batch = Array(candidateMovingIds[start..<min(start + 450, candidateMovingIds.count)])
                let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
                validMovingIds.formUnion(try conn.query("SELECT id FROM notes WHERE is_deleted = 0 AND id IN (\(placeholders));", params: batch.map { .uuid($0) }) { try $0.uuid(0) })
            }
            let allowedIds = existingSet.union(validMovingIds)
            var seen = Set<UUID>()
            let finalOrder = orderedNoteIds.filter { allowedIds.contains($0) && seen.insert($0).inserted }
                + existingInFolder.filter { seen.insert($0).inserted }
                + validMovingIds.filter { seen.insert($0).inserted }
            var assignedOrders: [UUID: Int] = [:]; assignedOrders.reserveCapacity(finalOrder.count)
            for (index, noteId) in finalOrder.enumerated() {
                if validMovingIds.contains(noteId) {
                    try conn.run("UPDATE notes SET folder_id = ?, sort_order = ?, updated_at = ? WHERE id = ?;", params: [.uuid(folderId), .int(Int64(index)), .date(now), .uuid(noteId)])
                } else {
                    try conn.run("UPDATE notes SET sort_order = ? WHERE id = ?;", params: [.int(Int64(index)), .uuid(noteId)])
                }
                assignedOrders[noteId] = index
            }
            if setManualSortPreference {
                try conn.run("UPDATE folders SET sort_preference = ?, updated_at = ? WHERE id = ?;", params: [.text(NoteSortOption.manual.rawValue), .date(now), .uuid(folderId)])
            }
            return assignedOrders
        }
    }
    @discardableResult public func togglePin(id: UUID) throws -> Note {
        try database.inTransaction { conn in
            guard var note = try Self.fetchNote(id: id, on: conn) else { throw RepositoryError.noteNotFound(id) }
            note.isPinned.toggle(); note.updatedAt = Date()
            try conn.run("UPDATE notes SET is_pinned = ?, updated_at = ? WHERE id = ?;", params: [.bool(note.isPinned), .date(note.updatedAt), .uuid(id)])
            return note
        }
    }

    // MARK: - Smart Folders
    public func fetchAllSmartFolders() throws -> [SmartFolder] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.query("SELECT id, name, icon, match_mode, rules_json, created_at, updated_at FROM smart_folders ORDER BY created_at ASC;") { row in
                SmartFolder(
                    id: try row.uuid(0), name: row.string(1), icon: row.string(2),
                    matchMode: SmartMatchMode(rawValue: row.string(3)) ?? .all,
                    rules: (try? decoder.decode([SmartFolderRule].self, from: Data(row.string(4).utf8))) ?? [],
                    createdAt: row.date(5), updatedAt: row.date(6)
                )
            }
        }
    }
    public func saveSmartFolder(_ smartFolder: SmartFolder) throws {
        var folder = smartFolder; folder.updatedAt = Date()
        let rulesJSON = String(data: try Self.makeEncoder().encode(folder.rules), encoding: .utf8) ?? "[]"
        try database.perform {
            try $0.run(
                """
                INSERT INTO smart_folders (id, name, icon, match_mode, rules_json, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name = excluded.name, icon = excluded.icon, match_mode = excluded.match_mode, rules_json = excluded.rules_json, updated_at = excluded.updated_at;
                """,
                params: [.uuid(folder.id), .text(folder.name), .text(folder.icon), .text(folder.matchMode.rawValue), .text(rulesJSON), .date(folder.createdAt), .date(folder.updatedAt)]
            )
        }
    }
    public func deleteSmartFolder(id: UUID) throws {
        try database.perform { try $0.run("DELETE FROM smart_folders WHERE id = ?;", params: [.uuid(id)]) }
    }

    // MARK: - Tags
    public func fetchAllTags() throws -> [(tag: String, count: Int)] {
        let tagLists: [[String]] = try database.read { conn in
            try conn.query("SELECT tags_json FROM notes WHERE is_deleted = 0 AND is_locked = 0 AND tags_json != '[]';") { row in
                let raw = row.string(0)
                return raw.isEmpty ? [] : ((try? AexusJSON.decode([String].self, from: raw)) ?? [])
            }
        }
        return Self.countTags(tagLists).rows
    }
    public func tagCounts(forActiveSummaries summaries: [NoteSummary]) throws -> [(tag: String, count: Int)] {
        let result = Self.countTags(summaries.lazy.filter { !$0.isDeleted && !$0.isLocked }.map(\.tags))
        return result.hasVariants ? try fetchAllTags() : result.rows
    }
    private static func countTags<Lists: Sequence>(_ tagLists: Lists) -> (rows: [(tag: String, count: Int)], hasVariants: Bool) where Lists.Element == [String] {
        var hasVariants = false
        var counts: [String: (display: String, count: Int)] = [:]
        for tags in tagLists {
            for tag in tags {
                let key = tag.lowercased()
                if let existing = counts[key] {
                    if !hasVariants && !tag.utf8.elementsEqual(existing.display.utf8) { hasVariants = true }
                    counts[key] = (existing.display, existing.count + 1)
                } else {
                    counts[key] = (tag, 1)
                }
            }
        }
        let rows = counts.values.map { (tag: $0.display, count: $0.count) }.sorted { $0.tag.localizedCaseInsensitiveCompare($1.tag) == .orderedAscending }
        return (rows, hasVariants)
    }
    @discardableResult public func renameTag(from oldTag: String, to newTag: String) throws -> Int {
        let trimSet = CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)
        let cleanOld = oldTag.trimmingCharacters(in: trimSet), cleanNew = newTag.trimmingCharacters(in: trimSet)
        guard !cleanOld.isEmpty, !cleanNew.isEmpty else { return 0 }
        let (updatedCount, retitled) = try database.inTransaction { conn in
            var renamed: [Note] = [], retitled: [Note] = []
            for id in try Self.fetchNoteIdsContainingTag(cleanOld, on: conn) {
                guard var note = try Self.fetchNote(id: id, on: conn) else { continue }
                note.document = Self.replacingTag(cleanOld, with: cleanNew, in: note.document)
                let updated = try saveNote(note, preserveUpdatedAt: false, placement: nil, duringEditing: false, transactionConnection: conn)
                renamed.append(updated)
                if updated.title != note.title { retitled.append(updated) }
            }
            try Self.indexOutgoingLinks(renamed, on: conn)
            let decoder = Self.makeDecoder(), encoder = Self.makeEncoder()
            for (id, json) in try conn.query("SELECT id, rules_json FROM smart_folders;", map: { (try $0.uuid(0), $0.string(1)) }) {
                guard let rules = try? decoder.decode([SmartFolderRule].self, from: Data(json.utf8)) else { continue }
                let updatedRules = rules.map { rule -> SmartFolderRule in
                    guard case .tag(let tag) = rule, tag.trimmingCharacters(in: trimSet).caseInsensitiveCompare(cleanOld) == .orderedSame else { return rule }
                    return .tag(cleanNew)
                }
                guard updatedRules != rules else { continue }
                try conn.run("UPDATE smart_folders SET rules_json = ?, updated_at = ? WHERE id = ?;", params: [.text(String(decoding: try encoder.encode(updatedRules), as: UTF8.self)), .date(Date()), .uuid(id)])
            }
            return (renamed.count, retitled)
        }
        for note in retitled { try? refreshIncomingLinks(for: note) }
        return updatedCount
    }
    @discardableResult public func deleteTag(_ tag: String) throws -> Int {
        let cleanTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !cleanTag.isEmpty else { return 0 }
        let (updatedCount, retitled) = try database.inTransaction { conn in
            let matchingIds = try Self.fetchNoteIdsContainingTag(cleanTag, on: conn)
            guard !matchingIds.isEmpty else { return (0, [Note]()) }
            var modified: [Note] = [], retitled: [Note] = []
            for id in matchingIds {
                guard var note = try Self.fetchNote(id: id, on: conn), !note.isLocked,
                      note.tags.contains(where: { $0.caseInsensitiveCompare(cleanTag) == .orderedSame }) else { continue }
                let previousTitle = note.title
                note.document = Self.replacingTag(cleanTag, with: nil, in: note.document)
                let updated = try saveNote(note, preserveUpdatedAt: false, placement: nil, duringEditing: false, transactionConnection: conn)
                modified.append(updated)
                if updated.title != previousTitle { retitled.append(updated) }
            }
            try Self.indexOutgoingLinks(modified, on: conn)
            return (modified.count, retitled)
        }
        for note in retitled { try? refreshIncomingLinks(for: note) }
        return updatedCount
    }
    private static func fetchNoteIdsContainingTag(_ targetTag: String, on conn: DatabaseConnection) throws -> [UUID] {
        var ids: [UUID] = []
        _ = try conn.query("SELECT id, tags_json FROM notes WHERE is_deleted = 0 AND is_locked = 0 AND tags_json != '[]';") { row -> Void in
            guard let tags = try? AexusJSON.decode([String].self, from: row.string(1)),
                  tags.contains(where: { $0.caseInsensitiveCompare(targetTag) == .orderedSame }) else { return }
            ids.append(try row.uuid(0))
        }
        return ids
    }

    // MARK: - Note Links & Backlinks
    private static func noteTopologySQL(noteLinksWhere: String = "", crossLinksFilter: String = "") -> String {
        """
        SELECT l.source_note_id, l.target_note_id, l.target_title, l.context_snippet
        FROM (
            SELECT source_note_id, target_note_id, target_title, context_snippet FROM note_links \(noteLinksWhere)
            UNION ALL
            SELECT UPPER(c.source_id), UPPER(c.target_id), target.title, ''
            FROM entity_cross_links c JOIN notes target ON target.id = UPPER(c.target_id)
            WHERE c.source_kind = 'note' AND c.target_kind = 'note' AND c.relation_type = 'reference'
              AND c.source_sub_id IS NULL AND c.target_sub_id IS NULL AND c.source_id COLLATE NOCASE <> c.target_id
              \(crossLinksFilter)
              AND NOT EXISTS (SELECT 1 FROM note_links authored WHERE authored.source_note_id = UPPER(c.source_id) AND authored.target_note_id = UPPER(c.target_id))
        ) l
        JOIN notes src ON src.id = l.source_note_id AND src.is_deleted = 0 AND src.is_locked = 0
        JOIN notes dst ON dst.id = l.target_note_id AND dst.is_deleted = 0 AND dst.is_locked = 0
        """
    }

    public struct NoteContextSnapshot: Sendable {
        public let attachments: [Attachment]
        public let backlinks: [NoteLink]
        public let outgoingLinks: [NoteLink]
        public let diagramBacklinks: [DrawioNoteBacklink]
        public let crossLinks: [ResolvedCrossLinkSummary]
        public init(attachments: [Attachment], backlinks: [NoteLink], outgoingLinks: [NoteLink], diagramBacklinks: [DrawioNoteBacklink], crossLinks: [ResolvedCrossLinkSummary]) {
            self.attachments = attachments; self.backlinks = backlinks; self.outgoingLinks = outgoingLinks
            self.diagramBacklinks = diagramBacklinks; self.crossLinks = crossLinks
        }
    }
    public func fetchNoteContextSnapshot(noteId: UUID, unlockedNoteIds: Set<UUID> = [], includeDrawio: Bool = true) throws -> NoteContextSnapshot {
        try database.readTransaction { conn in
            NoteContextSnapshot(
                attachments: try Self.fetchAttachments(for: noteId, on: conn),
                backlinks: try Self.fetchBacklinks(for: noteId, on: conn),
                outgoingLinks: try Self.fetchOutgoingLinks(for: noteId, on: conn),
                diagramBacklinks: includeDrawio ? try DrawioRepository.fetchDiagramBacklinks(forNote: noteId, on: conn) : [],
                crossLinks: try CrossLinkRepository.resolvedBacklinks(for: .note, id: noteId, unlockedNoteIds: unlockedNoteIds, on: conn)
            )
        }
    }
    public func fetchOutgoingLinks(for noteId: UUID) throws -> [NoteLink] {
        try database.read { try Self.fetchOutgoingLinks(for: noteId, on: $0) }
    }
    private static func fetchOutgoingLinks(for noteId: UUID, on conn: DatabaseConnection) throws -> [NoteLink] {
        try conn.query(noteTopologySQL(noteLinksWhere: "WHERE source_note_id = ?1", crossLinksFilter: "AND UPPER(c.source_id) = UPPER(?1)") + ";", params: [.uuid(noteId)], map: mapNoteLink)
    }
    public func fetchBacklinks(for noteId: UUID) throws -> [NoteLink] {
        try database.read { try Self.fetchBacklinks(for: noteId, on: $0) }
    }
    private static func fetchBacklinks(for noteId: UUID, on conn: DatabaseConnection) throws -> [NoteLink] {
        try conn.query(noteTopologySQL(noteLinksWhere: "WHERE target_note_id = ?1", crossLinksFilter: "AND UPPER(c.target_id) = UPPER(?1)") + ";", params: [.uuid(noteId)], map: mapNoteLink)
    }
    public func fetchAllLinks() throws -> [NoteLink] {
        try database.readTransaction { conn in
            let hasEdges = try conn.scalarInt("SELECT EXISTS(SELECT 1 FROM note_links) OR EXISTS(SELECT 1 FROM entity_cross_links WHERE source_kind = 'note' AND target_kind = 'note');") != 0
            return hasEdges ? try conn.query(Self.noteTopologySQL(), map: Self.mapNoteLink) : []
        }
    }
    @discardableResult public func setNoteConnection(from sourceId: UUID, to targetId: UUID, connected: Bool) throws -> Bool {
        let outcome: (changed: Bool, refresh: Note?) = try database.inTransaction { conn in
            guard var source = try Self.fetchNote(id: sourceId, on: conn), !source.isDeleted else { throw RepositoryError.noteNotFound(sourceId) }
            guard !source.isLocked else { throw RepositoryError.lockedNoteRequiresPassword }
            let existing = try Self.fetchOutgoingLinks(for: sourceId, on: conn).first { $0.targetNoteId == targetId }
            let updated: NoteDocument
            if connected {
                guard let target = try Self.fetchNote(id: targetId, on: conn), !target.isDeleted else { throw RepositoryError.noteNotFound(targetId) }
                guard !target.isLocked else { throw RepositoryError.lockedNoteRequiresPassword }
                guard existing == nil else { return (false, nil) }
                updated = LinkAndTagParser.addingNoteLink(to: source.document, targetId: targetId, targetTitle: target.title, checkTextReferences: false)
            } else {
                let title = existing?.targetTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let resolved = title.isEmpty ? nil : try Self.fetchActiveNoteLinkTargets(on: conn).first {
                    $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == title.lowercased()
                }
                updated = LinkAndTagParser.removingNoteLink(from: source.document, targetId: targetId, targetTitle: resolved?.id == targetId ? title : "")
            }
            guard updated != source.document else {
                return connected ? (false, nil) : (try Self.removeLegacyNoteConnection(from: sourceId, to: targetId, on: conn), nil)
            }
            let previousTitle = source.title; source.document = updated
            let saved = try self.saveNote(source, preserveUpdatedAt: false, placement: nil, duringEditing: true, removingLegacyTargetId: connected ? nil : targetId, transactionConnection: conn, indexOutgoingLinksInTransaction: true)
            return (true, saved.title != previousTitle ? saved : nil)
        }
        if let note = outcome.refresh { try refreshIncomingLinks(for: note) }
        return outcome.changed
    }
    @discardableResult public func removeLegacyNoteConnection(from sourceId: UUID, to targetId: UUID) throws -> Bool {
        try database.inTransaction { try Self.removeLegacyNoteConnection(from: sourceId, to: targetId, on: $0) }
    }
    private static func removeLegacyNoteConnection(from sourceId: UUID, to targetId: UUID, on conn: DatabaseConnection) throws -> Bool {
        try conn.run(
            "DELETE FROM entity_cross_links WHERE source_kind = 'note' AND UPPER(source_id) = ? AND source_sub_id IS NULL AND target_kind = 'note' AND UPPER(target_id) = ? AND target_sub_id IS NULL AND relation_type = 'reference';",
            params: [.uuid(sourceId), .uuid(targetId)]
        ) > 0
    }
    public func syncLinks(for note: Note) throws {
        guard !note.isLocked, !note.isDeleted else {
            try database.perform { try $0.run("DELETE FROM note_links WHERE source_note_id = ?;", params: [.uuid(note.id)]) }
            return
        }
        let links = LinkAndTagParser.extractLinks(sourceNoteId: note.id, document: note.document, noteTargets: try fetchActiveNoteLinkTargets())
        try database.inTransaction { try Self.replaceOutgoingLinks(links, for: note.id, on: $0) }
    }

    // MARK: - Attachments
    public func fetchAttachments(for noteId: UUID) throws -> [Attachment] {
        try database.read { try Self.fetchAttachments(for: noteId, on: $0) }
    }
    internal static func fetchAttachments(for noteId: UUID, on conn: DatabaseConnection) throws -> [Attachment] {
        try conn.query("SELECT \(attachmentColumns) FROM attachments WHERE note_id = ? ORDER BY created_at ASC;", params: [.uuid(noteId)], map: mapAttachment)
    }
    public func fetchAllAttachments() throws -> [Attachment] {
        try database.read { try $0.query("SELECT \(Self.attachmentColumns) FROM attachments ORDER BY created_at DESC;", map: Self.mapAttachment) }
    }
    func searchAttachments(
        matching query: String, ownerWhere: String, params: [SQLiteValue],
        substringAnchors: [String], matchesTags: (([String]) -> Bool)?, limit: Int
    ) throws -> [(Attachment, String)] {
        try database.read { conn in
            try Task.checkCancellation()
            var params = params, textPrefilter = ""
            let fields = ["a.filename", "a.mime_type", "a.ocr_text"]
            if !substringAnchors.isEmpty {
                textPrefilter = "AND (\(substringAnchors.flatMap { _ in fields.map { "instr(\($0), ?) > 0" } }.joined(separator: " OR ")))"
                params += substringAnchors.flatMap { anchor in fields.map { _ in .text(anchor) } }
            } else if query.unicodeScalars.allSatisfy(\.isASCII) {
                textPrefilter = "AND (\(fields.map { "(instr(lower(\($0)), ?) > 0 OR length(\($0)) != length(CAST(\($0) AS BLOB)))" }.joined(separator: " OR ")))"
                params.append(contentsOf: fields.map { _ in .text(query.lowercased()) })
            }
            var results: [(Attachment, String)] = []
            try conn.visitRows(
                """
                SELECT a.id, a.note_id, a.kind, a.filename, a.mime_type, a.ut_type_identifier,
                       a.byte_size, a.relative_path, a.ocr_text, a.created_at, n.title, n.tags_json
                FROM attachments a JOIN notes n ON n.id = a.note_id
                WHERE \(ownerWhere) \(textPrefilter) ORDER BY a.created_at DESC, a.id;
                """,
                params: params
            ) { row in
                try Task.checkCancellation()
                guard results.count < limit else { return false }
                let attachment = try Self.mapAttachment(row)
                guard attachment.matchesSearch(query, noteTitle: nil) else { return true }
                if let matchesTags, !matchesTags((try? AexusJSON.decode([String].self, from: row.string(11))) ?? []) { return true }
                results.append((attachment, row.string(10)))
                return results.count < limit
            }
            return results
        }
    }
    public func saveAttachment(_ attachment: Attachment) throws {
        try database.inTransaction { conn in
            let isLocked = try conn.scalarInt("SELECT COALESCE(is_locked, 0) FROM notes WHERE id = ?;", params: [.uuid(attachment.noteId)]) != 0
            var saved = attachment; if isLocked { saved.ocrText = nil }
            try Self.upsertAttachment(saved, on: conn)
            try conn.run("UPDATE notes SET has_attachments = 1 WHERE id = ? AND is_locked = 0;", params: [.uuid(attachment.noteId)])
        }
    }
    private static func upsertAttachment(_ attachment: Attachment, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO attachments (\(attachmentColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET kind = excluded.kind, filename = excluded.filename, mime_type = excluded.mime_type,
                ut_type_identifier = excluded.ut_type_identifier, byte_size = excluded.byte_size,
                relative_path = excluded.relative_path, ocr_text = excluded.ocr_text;
            """,
            params: [.uuid(attachment.id), .uuid(attachment.noteId), .text(attachment.kind.rawValue), .text(attachment.filename),
                     .text(attachment.mimeType), .optionalText(attachment.utTypeIdentifier), .int(attachment.byteSize),
                     .text(attachment.relativePath), .optionalText(attachment.ocrText), .date(attachment.createdAt)]
        )
    }
    @discardableResult public func updateAttachmentOCR(id attachmentId: UUID, ocrText: String) throws -> Bool {
        try database.inTransaction { conn in
            let changed = try conn.run(
                "UPDATE attachments SET ocr_text = ? WHERE id = ? AND EXISTS (SELECT 1 FROM notes WHERE id = attachments.note_id AND is_locked = 0);",
                params: [.text(ocrText), .uuid(attachmentId)]
            )
            guard changed > 0 else { return false }
            guard let noteId = try conn.queryOne("SELECT note_id FROM attachments WHERE id = ?;", params: [.uuid(attachmentId)], map: { try $0.uuid(0) }),
                  let note = try Self.fetchNote(id: noteId, on: conn), !note.isLocked, !note.isDeleted else { return true }
            let ocrPieces = try conn.query("SELECT ocr_text FROM attachments WHERE note_id = ? AND ocr_text IS NOT NULL ORDER BY created_at ASC;", params: [.uuid(noteId)]) { $0.string(0) }
            try Self.syncFTS(on: conn, note: note, ocrText: ocrPieces.joined(separator: "\n"))
            return true
        }
    }
    public func deleteAttachment(id: UUID) throws {
        guard let attachment = try database.read({ try $0.queryOne("SELECT \(Self.attachmentColumns) FROM attachments WHERE id = ?;", params: [.uuid(id)], map: Self.mapAttachment) }) else { return }
        try database.inTransaction { conn in
            try conn.run("DELETE FROM attachments WHERE id = ?;", params: [.uuid(id)])
            if let owningNote = try Self.fetchNote(id: attachment.noteId, on: conn), !owningNote.isLocked {
                let remaining = try Self.fetchAttachments(for: attachment.noteId, on: conn)
                let metrics = LinkAndTagParser.analyze(document: owningNote.document, attachments: remaining)
                let nextThumb = owningNote.thumbnailAttachmentId == id ? metrics.thumbnailAttachmentId : owningNote.thumbnailAttachmentId
                try conn.run("UPDATE notes SET has_attachments = ?, thumbnail_attachment_id = ? WHERE id = ?;", params: [.bool(metrics.hasAttachments), .optionalUUID(nextThumb), .uuid(attachment.noteId)])
                try Self.syncFTS(on: conn, note: owningNote, ocrText: remaining.compactMap(\.ocrText).joined(separator: "\n"))
            }
        }
        try attachmentStore.deleteAttachmentFile(attachment)
    }

    // MARK: - Versions
    public func fetchVersions(for noteId: UUID) throws -> [NoteVersion] {
        try database.read { try $0.query("SELECT \(Self.versionColumns) FROM note_versions WHERE note_id = ? ORDER BY created_at DESC;", params: [.uuid(noteId)], map: Self.mapVersion) }
    }
    public func fetchVersion(id: UUID) throws -> NoteVersion? {
        try database.read { try $0.queryOne("SELECT \(Self.versionColumns) FROM note_versions WHERE id = ?;", params: [.uuid(id)], map: Self.mapVersion) }
    }
    @discardableResult public func createVersionSnapshot(for noteId: UUID, reason: String = "Manual Snapshot") throws -> NoteVersion {
        guard let note = try fetchNote(id: noteId) else { throw RepositoryError.noteNotFound(noteId) }
        if note.isLocked { throw RepositoryError.invalidOperation("Unlock note before saving version history snapshot.") }
        let version = NoteVersion(id: UUID(), noteId: noteId, title: note.title, documentJSON: try Self.makeEncoder().encode(note.document), plainText: note.plainText, reason: reason, createdAt: Date())
        try database.perform {
            try $0.run(
                "INSERT INTO note_versions (\(Self.versionColumns)) VALUES (?, ?, ?, ?, ?, ?, ?);",
                params: [.uuid(version.id), .uuid(version.noteId), .text(version.title), .blob(version.documentJSON), .text(version.plainText), .text(version.reason), .date(version.createdAt)]
            )
        }
        return version
    }
    @discardableResult public func restoreVersion(_ version: NoteVersion) throws -> Note {
        guard let current = try fetchNote(id: version.noteId) else { throw RepositoryError.noteNotFound(version.noteId) }
        if current.isLocked { throw RepositoryError.invalidOperation("Cannot restore version history on a locked note.") }
        _ = try? createVersionSnapshot(for: current.id, reason: "Before Restore")
        let restoredDocument = try Self.makeDecoder().decode(NoteDocument.self, from: version.documentJSON)
        let (saved, shouldRefreshIncoming) = try database.inTransaction { conn -> (Note, Bool) in
            guard var latest = try Self.fetchNote(id: version.noteId, on: conn) else { throw RepositoryError.noteNotFound(version.noteId) }
            if latest.isLocked { throw RepositoryError.invalidOperation("Cannot restore version history on a locked note.") }
            let previousTitle = latest.title, wasDeleted = latest.isDeleted
            latest.document = restoredDocument
            let saved = try self.saveNote(latest, preserveUpdatedAt: false, placement: nil, duringEditing: false, transactionConnection: conn, indexOutgoingLinksInTransaction: true)
            return (saved, previousTitle != saved.title || (wasDeleted && !saved.isDeleted))
        }
        if shouldRefreshIncoming { try refreshIncomingLinks(for: saved) }
        return saved
    }

    // MARK: - Templates
    private struct TemplateContent: Codable { let document: NoteDocument; let attachments: [Attachment]? }
    private static func decodeTemplateContent(_ data: Data, decoder: JSONDecoder) -> TemplateContent {
        if let content = try? decoder.decode(TemplateContent.self, from: data) { return content }
        return TemplateContent(document: (try? decoder.decode(NoteDocument.self, from: data)) ?? .empty(), attachments: nil)
    }
    static func encodeTemplateContent(_ template: NoteTemplate) throws -> Data {
        let encoder = makeEncoder()
        if let files = template.attachments, !files.isEmpty { return try encoder.encode(TemplateContent(document: template.document, attachments: files)) }
        return try encoder.encode(template.document)
    }
    public func fetchAllTemplates() throws -> [NoteTemplate] {
        try ensureBuiltInTemplatesSeeded()
        return try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.query("SELECT id, name, icon, description, document_json, is_built_in FROM templates ORDER BY is_built_in DESC, name ASC;") { row in
                let content = Self.decodeTemplateContent(row.blob(4) ?? Data(), decoder: decoder)
                return NoteTemplate(id: try row.uuid(0), name: row.string(1), icon: row.string(2), description: row.string(3), document: content.document, isBuiltIn: row.bool(5), attachments: content.attachments)
            }
        }
    }
    @discardableResult public func saveTemplate(_ template: NoteTemplate) throws -> NoteTemplate {
        var saved = template, addedFiles: [Attachment] = [], attachmentIds: [UUID: UUID] = [:]
        do {
            let attachments = try templateAttachmentSources(template).map { source -> Attachment in
                if source.noteId == template.id { return source }
                let copy = try attachmentStore.copyAttachment(source, toTemplate: template.id)
                addedFiles.append(copy); attachmentIds[source.id] = copy.id
                return copy
            }
            saved.document.remapAttachmentReferences(attachmentIds)
            saved.attachments = attachments.isEmpty ? nil : attachments
            let docData = try Self.encodeTemplateContent(saved)
            let previousAttachments = try database.inTransaction { conn -> [Attachment] in
                let previous = try Self.storedTemplateAttachments(id: saved.id, on: conn)
                try conn.run(
                    """
                    INSERT INTO templates (id, name, icon, description, document_json, is_built_in) VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name = excluded.name, icon = excluded.icon, description = excluded.description,
                        document_json = excluded.document_json, is_built_in = excluded.is_built_in;
                    """,
                    params: [.uuid(saved.id), .text(saved.name), .text(saved.icon), .text(saved.description), .blob(docData), .bool(saved.isBuiltIn)]
                )
                return previous
            }
            let kept = Set(attachments.map(\.id))
            for file in previousAttachments where !kept.contains(file.id) { try? attachmentStore.deleteAttachmentFile(file) }
            return saved
        } catch {
            for file in addedFiles { try? attachmentStore.deleteAttachmentFile(file) }
            throw error
        }
    }
    public func deleteTemplate(id: UUID) throws {
        let attachments = try database.inTransaction { conn -> [Attachment] in
            let attachments = try Self.storedTemplateAttachments(id: id, on: conn)
            return try conn.run("DELETE FROM templates WHERE id = ? AND is_built_in = 0;", params: [.uuid(id)]) > 0 ? attachments : []
        }
        for file in attachments { try attachmentStore.deleteAttachmentFile(file) }
    }
    @discardableResult public func createNote(fromTemplate template: NoteTemplate, inFolder folderId: UUID? = nil) throws -> Note {
        let originals = try templateAttachmentSources(template)
        guard !originals.isEmpty else { return try createNote(inFolder: folderId, title: template.name, document: template.document) }
        let targetFolder = try folderId ?? defaultNotesFolder().id, id = UUID(), now = Date()
        var committedNote: Note?
        do {
            var document = template.document, attachmentIds: [UUID: UUID] = [:]
            let attachments = try originals.map { source -> Attachment in
                let copy = try attachmentStore.copyAttachment(source, toNote: id)
                attachmentIds[source.id] = copy.id
                return copy
            }
            document.remapAttachmentReferences(attachmentIds)
            let note = Note(id: id, folderId: targetFolder, title: template.name, document: document, createdAt: now, updatedAt: now, sortOrder: try nextNoteSortOrder(in: targetFolder))
            return try saveNote(note, preserveUpdatedAt: true, placement: nil, duringEditing: false, attachmentCopies: attachments, onCommit: { committedNote = $0 })
        } catch {
            if let committedNote { return committedNote }
            try? attachmentStore.deleteNoteDirectory(noteId: id)
            throw error
        }
    }
    private static func storedTemplateAttachments(id: UUID, on conn: DatabaseConnection) throws -> [Attachment] {
        try conn.queryOne("SELECT document_json FROM templates WHERE id = ?;", params: [.uuid(id)]) {
            decodeTemplateContent($0.blob(0) ?? Data(), decoder: makeDecoder()).attachments ?? []
        } ?? []
    }
    private func templateAttachmentSources(_ template: NoteTemplate) throws -> [Attachment] {
        var seen = Set<UUID>()
        let references = template.document.referencedAttachmentIds.filter { seen.insert($0).inserted }
        guard !references.isEmpty else { return [] }
        let owned = Dictionary(uniqueKeysWithValues: (template.attachments ?? []).map { ($0.id, $0) })
        return try database.readTransaction { conn in
            let fetched = try Self.attachmentSources(ids: references.filter { owned[$0] == nil }, on: conn)
            return try references.map { id in
                guard let attachment = owned[id] ?? fetched[id] else { throw RepositoryError.invalidOperation("Template attachment is unavailable (\(id)).") }
                return attachment
            }
        }
    }

    // MARK: - Task Categories & In-Page Task Index
    public func syncNoteTasksIndex(noteId: UUID, document: NoteDocument?, isDeleted: Bool, isLocked: Bool) throws {
        try database.inTransaction { try Self.syncNoteTasksIndexOnConnection($0, noteId: noteId, document: document, isDeleted: isDeleted, isLocked: isLocked) }
    }
    internal static func syncNoteTasksIndexOnConnection(_ conn: DatabaseConnection, noteId: UUID, document: NoteDocument?, isDeleted: Bool, isLocked: Bool) throws {
        try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(noteId)])
        guard !isDeleted, !isLocked, let document else { return }
        var validCategoryIds: Set<UUID>?
        var sortOrder = 0
        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs where paragraph.style == .checklist {
                let meta = paragraph.taskMeta
                var resolvedCategoryId = meta?.categoryId
                if let candidateId = resolvedCategoryId {
                    if validCategoryIds == nil { validCategoryIds = Set(try conn.query("SELECT id FROM task_categories;") { try $0.uuid(0) }) }
                    if validCategoryIds?.contains(candidateId) != true { resolvedCategoryId = nil }
                }
                try conn.run(
                    "INSERT OR REPLACE INTO note_tasks_index (note_id, paragraph_id, title, indent_level, is_checked, completed_at, due_date, has_time, priority, is_flagged, category_id, sort_order) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);",
                    params: [.uuid(noteId), .uuid(paragraph.id), .text(paragraph.plainText), .int(Int64(paragraph.indentLevel)),
                             .bool(paragraph.isChecked), .optionalDate(meta?.completedAt), .optionalDate(meta?.dueDate),
                             .bool(meta?.hasTime ?? false), .int(Int64((meta?.priority ?? .none).rawValue)),
                             .bool(meta?.isFlagged ?? false), .optionalUUID(resolvedCategoryId), .int(Int64(sortOrder))]
                )
                sortOrder += 1
            }
        }
    }
    public func fetchTaskCategories() throws -> [TaskCategory] {
        try database.read { try $0.query("SELECT id, name, icon, color_hex, sort_order, created_at, updated_at FROM task_categories ORDER BY sort_order ASC, created_at ASC;", map: Self.mapTaskCategory) }
    }
    @discardableResult public func createTaskCategory(name: String, icon: String = "folder.badge.gearshape", colorHex: String = "#007AFF") throws -> TaskCategory {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines), now = Date()
        return try database.inTransaction { conn in
            let nextOrder = try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM task_categories;")
            let category = TaskCategory(id: UUID(), name: trimmed.isEmpty ? "Category" : trimmed, icon: icon.isEmpty ? "folder.badge.gearshape" : icon, colorHex: colorHex.isEmpty ? "#007AFF" : colorHex, sortOrder: nextOrder, createdAt: now, updatedAt: now)
            try Self.upsertTaskCategory(category, on: conn)
            return category
        }
    }
    public func updateTaskCategory(_ category: TaskCategory) throws {
        var updated = category
        let trimmed = updated.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { updated.name = trimmed }
        updated.updatedAt = Date()
        try database.inTransaction { try Self.upsertTaskCategory(updated, on: $0) }
    }
    public func reorderTaskCategories(_ orderedIds: [UUID]) throws {
        let now = Date()
        try database.inTransaction { conn in
            let existingIds = try conn.query("SELECT id FROM task_categories ORDER BY sort_order ASC, created_at ASC;") { try $0.uuid(0) }
            let existingSet = Set(existingIds)
            var seen = Set<UUID>()
            let finalOrder = orderedIds.filter { existingSet.contains($0) && seen.insert($0).inserted } + existingIds.filter { seen.insert($0).inserted }
            for (index, id) in finalOrder.enumerated() {
                try conn.run("UPDATE task_categories SET sort_order = ?, updated_at = ? WHERE id = ?;", params: [.int(Int64(index)), .date(now), .uuid(id)])
            }
        }
    }
    public func deleteTaskCategory(id: UUID) throws {
        let encoder = Self.makeEncoder(), decoder = Self.makeDecoder(), idNeedle = id.uuidString
        try database.inTransaction { conn in
            let candidates: [(UUID, Data?)] = try conn.query("SELECT id, document_json FROM notes WHERE is_locked = 0 AND has_checklist = 1 AND document_json IS NOT NULL;") { (try $0.uuid(0), $0.blob(1)) }
            for (noteId, blob) in candidates {
                guard let blob, String(decoding: blob, as: UTF8.self).range(of: idNeedle, options: .caseInsensitive) != nil,
                      var doc = try? decoder.decode(NoteDocument.self, from: blob) else { continue }
                var modified = false
                for segIdx in doc.segments.indices {
                    if case .richText(let segId, var paragraphs) = doc.segments[segIdx] {
                        var segChanged = false
                        for pIdx in paragraphs.indices where paragraphs[pIdx].taskMeta?.categoryId == id {
                            paragraphs[pIdx].taskMeta?.categoryId = nil; segChanged = true
                        }
                        if segChanged { doc.segments[segIdx] = .richText(id: segId, paragraphs: paragraphs); modified = true }
                    }
                }
                if modified {
                    try conn.run("UPDATE notes SET document_json = ? WHERE id = ?;", params: [.blob(try encoder.encode(doc)), .uuid(noteId)])
                }
            }
            try conn.run("DELETE FROM task_categories WHERE id = ?;", params: [.uuid(id)])
        }
    }
    public func fetchIndexedTasks(categoryId: UUID? = nil, folderId: UUID? = nil, includeCompleted: Bool = true) throws -> [IndexedNoteTask] {
        try database.read { conn in
            var conditions = ["n.is_deleted = 0", "n.is_locked = 0"], params: [SQLiteValue] = []
            if let categoryId { conditions.append("t.category_id = ?"); params.append(.uuid(categoryId)) }
            if let folderId { conditions.append("n.folder_id = ?"); params.append(.uuid(folderId)) }
            if !includeCompleted { conditions.append("t.is_checked = 0") }
            return try conn.query(
                """
                SELECT t.note_id, n.folder_id, n.title, t.paragraph_id, t.title, t.indent_level, t.is_checked,
                       t.completed_at, t.due_date, t.has_time, t.priority, t.is_flagged, t.category_id, t.sort_order
                FROM note_tasks_index t INNER JOIN notes n ON n.id = t.note_id
                WHERE \(conditions.joined(separator: " AND "))
                ORDER BY t.is_checked ASC, CASE WHEN t.due_date IS NULL THEN 1 ELSE 0 END ASC, t.due_date ASC,
                         t.priority DESC, n.is_pinned DESC, n.updated_at DESC, t.sort_order ASC;
                """,
                params: params
            ) {
                IndexedNoteTask(
                    noteId: try $0.uuid(0), folderId: $0.optionalUUID(1), noteTitle: $0.string(2), paragraphId: try $0.uuid(3),
                    title: $0.string(4), indentLevel: $0.int(5), isChecked: $0.bool(6), completedAt: $0.optionalDate(7),
                    dueDate: $0.optionalDate(8), hasTime: $0.bool(9), priority: TaskPriority(rawValue: $0.int(10)) ?? .none,
                    isFlagged: $0.bool(11), categoryId: $0.optionalUUID(12), sortOrder: $0.int(13)
                )
            }
        }
    }
    internal static func upsertTaskCategory(_ category: TaskCategory, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO task_categories (id, name, icon, color_hex, sort_order, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name = excluded.name, icon = excluded.icon, color_hex = excluded.color_hex, sort_order = excluded.sort_order, updated_at = excluded.updated_at;
            """,
            params: [.uuid(category.id), .text(category.name), .text(category.icon), .text(category.colorHex), .int(Int64(category.sortOrder)), .date(category.createdAt), .date(category.updatedAt)]
        )
    }
    private static func mapTaskCategory(_ row: SQLiteRow) throws -> TaskCategory {
        TaskCategory(id: try row.uuid(0), name: row.string(1), icon: row.string(2), colorHex: row.string(3), sortOrder: row.int(4), createdAt: row.date(5), updatedAt: row.date(6))
    }

    // MARK: - Settings
    public func loadSettings() throws -> AppSettings {
        guard let data = try database.metadataValue(forKey: Self.settingsMetadataKey) else { return AppSettings() }
        return (try? Self.makeDecoder().decode(AppSettings.self, from: data)) ?? AppSettings()
    }
    public func saveSettings(_ settings: AppSettings) throws {
        try database.setMetadataValue(try Self.makeEncoder().encode(settings), forKey: Self.settingsMetadataKey)
    }

    // MARK: - Private Helpers
    public func refreshBuiltInTemplatesToBodyDefault() throws {
        for template in Self.builtInTemplates() { try saveTemplate(template) }
    }
    private func ensureBuiltInTemplatesSeeded() throws {
        guard try database.read({ try $0.scalarInt("SELECT COUNT(*) FROM templates WHERE is_built_in = 1;") }) < 6 else { return }
        for template in Self.builtInTemplates() { try saveTemplate(template) }
    }
    private static func builtInTemplates() -> [NoteTemplate] {
        func p(_ style: ParagraphStyle, _ text: String) -> RichParagraph { RichParagraph(style: style, runs: [TextRun(text: text)]) }
        func tpl(_ suffix: String, _ name: String, _ icon: String, _ desc: String, _ segments: [DocumentSegment]) -> NoteTemplate {
            NoteTemplate(id: UUID(uuidString: "A0000000-0000-4000-8000-00000000000\(suffix)")!, name: name, icon: icon, description: desc, document: NoteDocument(segments: segments), isBuiltIn: true)
        }
        return [
            tpl("1", "Meeting Notes", "person.2.fill", "Agenda, attendees, discussion notes, and action items.", [.richText(id: UUID(), paragraphs: [
                p(.body, "Meeting Notes"), p(.heading, "Attendees"), p(.bulletList, "Participant 1"),
                p(.heading, "Agenda & Decisions"), p(.body, ""), p(.heading, "Action Items"), p(.checklist, "Follow up on next steps")
            ])]),
            tpl("2", "Daily Journal", "sun.max.fill", "Morning priorities, reflections, and gratitude.", [.richText(id: UUID(), paragraphs: [
                p(.body, "Daily Journal"), p(.heading, "Top Priorities"), p(.checklist, "Most important task today"), p(.heading, "Reflections"), p(.body, "#journal")
            ])]),
            tpl("3", "Project Brief", "doc.richtext.fill", "Goals, milestones table, risks, and stakeholders.", [
                .richText(id: UUID(), paragraphs: [p(.body, "Project Brief"), p(.heading, "Objective"), p(.body, "Describe the core outcome and scope."), p(.heading, "Milestones")]),
                .table(id: UUID(), data: TableData(rows: [["Phase", "Owner", "Target"], ["Discovery", "TBD", "Week 1"], ["Launch", "TBD", "Week 4"]], hasHeaderRow: true))
            ]),
            tpl("4", "Cornell Notes", "book.closed.fill", "Cues, detailed lecture notes, and key summary.", [.richText(id: UUID(), paragraphs: [
                p(.body, "Cornell Notes"), p(.heading, "Key Questions & Cues"), p(.bulletList, "Core concept or question"),
                p(.heading, "Detailed Notes"), p(.body, ""), p(.heading, "Summary"), p(.blockQuote, "Key takeaway in 2-3 sentences.")
            ])]),
            tpl("5", "Bug Report", "ladybug.fill", "Environment, repro steps, expected vs actual behavior.", [.richText(id: UUID(), paragraphs: [
                p(.body, "Bug Report"), p(.heading, "Steps to Reproduce"), p(.numberedList, "Open Aexus Notes"),
                p(.heading, "Expected vs Actual"), p(.body, ""), p(.heading, "Logs & Stack Trace"), p(.monostyled, "// Paste diagnostic output here")
            ])]),
            tpl("6", "Weekly Review", "calendar.badge.checkmark", "Wins, lessons learned, and next week's focus.", [.richText(id: UUID(), paragraphs: [
                p(.body, "Weekly Review"), p(.heading, "Highlights & Wins"), p(.bulletList, "Key milestone achieved"),
                p(.heading, "Carry-Over Tasks"), p(.checklist, "Plan next week's top 3 goals")
            ])])
        ]
    }
    private static func replacingTag(_ targetTag: String, with replacement: String?, in document: NoteDocument) -> NoteDocument {
        let escaped = NSRegularExpression.escapedPattern(for: targetTag)
        let regex = try? NSRegularExpression(pattern: "(?:^|(?<=[\\s(\\[{\"'“‘]))#\(escaped)(?![A-Za-z0-9_\\-/\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}])", options: [.caseInsensitive])
        let replacementText = replacement.map { "#\($0)" } ?? ""
        var modified = document
        modified.segments = document.segments.map { segment in
            guard case .richText(let segId, let paragraphs) = segment else { return segment }
            return .richText(id: segId, paragraphs: paragraphs.map { paragraph in
                var p = paragraph
                p.runs = paragraph.runs.map { run in
                    var r = run
                    if let tagName = r.tagName, tagName.caseInsensitiveCompare(targetTag) == .orderedSame { r.tagName = replacement }
                    if let regex {
                        var updated = regex.stringByReplacingMatches(in: r.text, range: NSRange(location: 0, length: (r.text as NSString).length), withTemplate: NSRegularExpression.escapedTemplate(for: replacementText))
                        if replacement == nil { updated = updated.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces) }
                        r.text = updated
                    }
                    return r
                }
                if p.runs.isEmpty { p.runs = [TextRun(text: "")] }
                return p
            })
        }
        return modified
    }
    private static func insertFolder(_ folder: Folder, on conn: DatabaseConnection) throws {
        try conn.run(
            "INSERT INTO folders (\(folderColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);",
            params: [.uuid(folder.id), .text(folder.name), .optionalUUID(folder.parentId), .text(folder.icon),
                     .optionalText(folder.colorHex), .int(Int64(folder.sortOrder)), .optionalText(folder.sortPreference?.rawValue),
                     .date(folder.createdAt), .date(folder.updatedAt)]
        )
    }
    private static func validateNoFolderCycle(folderId: UUID, proposedParentId: UUID, on conn: DatabaseConnection) throws {
        if folderId == proposedParentId { throw RepositoryError.folderCycleDetected }
        var current: UUID? = proposedParentId, visited = Set<UUID>([folderId])
        while let candidate = current {
            if !visited.insert(candidate).inserted { throw RepositoryError.folderCycleDetected }
            guard let parent = try conn.queryOne("SELECT parent_id FROM folders WHERE id = ?;", params: [.uuid(candidate)], map: { $0.optionalUUID(0) }) else {
                if candidate == proposedParentId, try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(proposedParentId)]) == 0 {
                    throw RepositoryError.folderNotFound(proposedParentId)
                }
                break
            }
            current = parent
        }
    }
    @discardableResult
    internal static func syncFTS(on conn: DatabaseConnection, note: Note, ocrText: String, cachedRowID: Int64? = nil) throws -> Int64? {
        if let cachedRowID {
            let deleted = try conn.run("DELETE FROM notes_fts WHERE rowid = ?;", params: [.int(cachedRowID)])
            if deleted == 0 {
                try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(note.id)])
            }
        } else {
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(note.id)])
        }
        guard !note.isLocked && !note.isDeleted else { return nil }
        try conn.run(
            "INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES (?, ?, ?, ?, ?);",
            params: [.uuid(note.id), .text(note.title), .text(note.plainText), .text(note.tags.joined(separator: " ")), .text(ocrText)]
        )
        return conn.lastInsertRowID
    }
    private static func deleteUUIDsInBatches(table: String, column: String, ids: [UUID], on conn: DatabaseConnection) throws {
        for start in stride(from: 0, to: ids.count, by: 450) {
            let slice = ids[start..<min(start + 450, ids.count)]
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            try conn.run("DELETE FROM \(table) WHERE \(column) IN (\(placeholders));", params: slice.map { .uuid($0) })
        }
    }
    internal static func replaceOutgoingLinks(_ links: [NoteLink], for sourceNoteId: UUID, on conn: DatabaseConnection, rawSourceID: String? = nil) throws {
        try conn.run("DELETE FROM note_links WHERE source_note_id = ?;", params: [rawSourceID.map(SQLiteValue.text) ?? .uuid(sourceNoteId)])
        guard !links.isEmpty else { return }
        let candidateIds = Array(Set(links.map(\.targetNoteId)))
        var validTargetIds = Set<UUID>()
        for start in stride(from: 0, to: candidateIds.count, by: 450) {
            let slice = candidateIds[start..<min(start + 450, candidateIds.count)]
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            validTargetIds.formUnion(try conn.query("SELECT id FROM notes WHERE id IN (\(placeholders));", params: slice.map { .uuid($0) }) { try $0.uuid(0) })
        }
        for link in links where validTargetIds.contains(link.targetNoteId) {
            try conn.run(
                """
                INSERT INTO note_links (source_note_id, target_note_id, target_title, context_snippet) VALUES (?, ?, ?, ?)
                ON CONFLICT(source_note_id, target_note_id) DO UPDATE SET target_title = excluded.target_title, context_snippet = excluded.context_snippet;
                """,
                params: [rawSourceID.map(SQLiteValue.text) ?? .uuid(link.sourceNoteId), .uuid(link.targetNoteId), .text(link.targetTitle), .text(link.contextSnippet)]
            )
        }
    }

    // MARK: - SQL Mappers
    private static let selectNotesSQL = noteSelectionSQL(document: "document_json", plainText: "plain_text")
    private static func noteSelectionSQL(document: String, plainText: String) -> String {
        "SELECT id, folder_id, title, snippet, \(document), \(plainText), is_pinned, is_locked, is_quick_note, is_deleted, deleted_at, created_at, updated_at, tags_json, has_checklist, has_attachments, has_tables, has_sketches, has_links, has_math, word_count, character_count, thumbnail_attachment_id, sort_order FROM notes"
    }
    private static func mapFolder(_ row: SQLiteRow) throws -> Folder {
        Folder(id: try row.uuid(0), name: row.string(1), parentId: row.optionalUUID(2), icon: row.string(3), colorHex: row.optionalString(4), sortOrder: row.int(5), sortPreference: row.optionalString(6).flatMap(NoteSortOption.init(rawValue:)), createdAt: row.date(7), updatedAt: row.date(8))
    }
    internal struct RawNoteRow {
        let id: UUID, folderId: UUID
        let title: ByteSlab.SliceRef, snippet: ByteSlab.SliceRef, document: ByteSlab.SliceRef?, plainText: ByteSlab.SliceRef
        let isPinned: Bool, isLocked: Bool, isQuickNote: Bool, isDeleted: Bool
        let deletedAt: Date?, createdAt: Date, updatedAt: Date
        let tags: ByteSlab.SliceRef
        let hasChecklist: Bool, hasAttachments: Bool, hasTables: Bool, hasSketches: Bool, hasLinks: Bool, hasMath: Bool
        let wordCount: Int, characterCount: Int
        let thumbnailAttachmentId: UUID?
        let sortOrder: Int
    }
    private static func stageRawNote(_ row: SQLiteRow, into slab: inout ByteSlab) throws -> RawNoteRow {
        let isLocked = row.bool(7)
        return RawNoteRow(
            id: try row.uuid(0), folderId: try row.uuid(1),
            title: row.appendTextBytes(2, into: &slab),
            snippet: isLocked ? .empty : row.appendTextBytes(3, into: &slab),
            document: isLocked ? nil : row.appendBlobBytes(4, into: &slab),
            plainText: isLocked ? .empty : row.appendTextBytes(5, into: &slab),
            isPinned: row.bool(6), isLocked: isLocked, isQuickNote: row.bool(8), isDeleted: row.bool(9),
            deletedAt: row.optionalDate(10), createdAt: row.date(11), updatedAt: row.date(12),
            tags: isLocked ? .empty : row.appendTextBytes(13, into: &slab),
            hasChecklist: row.bool(14), hasAttachments: row.bool(15), hasTables: row.bool(16),
            hasSketches: row.bool(17), hasLinks: row.bool(18), hasMath: row.bool(19),
            wordCount: row.int(20), characterCount: row.int(21),
            thumbnailAttachmentId: row.optionalUUID(22), sortOrder: row.int(23)
        )
    }
    private static func decodeRawNote(_ raw: RawNoteRow, slab: ByteSlab, decoder: JSONDecoder, useSharedEmptyDocument: Bool) -> Note {
        let doc: NoteDocument
        if raw.isLocked {
            doc = emptyLockedDocument
        } else if let docRef = raw.document {
            if docRef.length == 0 {
                doc = .empty()
            } else {
                doc = slab.withBytes(docRef) { ptr, count in
                    if let fast = FastNoteDocumentCodec.decodeDocument(base: ptr, count: count) { return fast }
                    return (try? decoder.decode(NoteDocument.self, from: Data(bytes: ptr, count: count))) ?? .empty()
                }
            }
        } else {
            doc = useSharedEmptyDocument ? emptyGraphPlaceholder : .empty()
        }
        let tags: [String]
        if raw.isLocked || raw.tags.length <= 2 {
            tags = []
        } else {
            tags = slab.withBytes(raw.tags) { ptr, count in
                if let fast = FastNoteDocumentCodec.decodeStringArray(base: ptr, count: count) { return fast }
                return (try? AexusJSON.decoder.decode([String].self, from: Data(bytes: ptr, count: count))) ?? []
            }
        }
        return Note(
            id: raw.id, folderId: raw.folderId, title: slab.decodeString(raw.title),
            snippet: raw.isLocked ? "" : slab.decodeString(raw.snippet), document: doc,
            plainText: raw.isLocked ? "" : slab.decodeString(raw.plainText),
            isPinned: raw.isPinned, isLocked: raw.isLocked, isQuickNote: raw.isQuickNote, isDeleted: raw.isDeleted,
            deletedAt: raw.deletedAt, createdAt: raw.createdAt, updatedAt: raw.updatedAt, tags: tags,
            hasChecklist: raw.hasChecklist, hasAttachments: raw.hasAttachments, hasTables: raw.hasTables,
            hasSketches: raw.hasSketches, hasLinks: raw.hasLinks, hasMath: raw.hasMath,
            wordCount: raw.wordCount, characterCount: raw.characterCount,
            thumbnailAttachmentId: raw.thumbnailAttachmentId, sortOrder: raw.sortOrder
        )
    }
    private static func decodeRawNotes(_ rawRows: [RawNoteRow], slab: ByteSlab, useSharedEmptyDocument: Bool) -> [Note] {
        let count = rawRows.count
        guard count > 0 else { return [] }
        if count < 64 {
            let decoder = makeDecoder()
            return rawRows.map { decodeRawNote($0, slab: slab, decoder: decoder, useSharedEmptyDocument: useSharedEmptyDocument) }
        }
        let workerCount = max(1, min(ProcessInfo.processInfo.activeProcessorCount, (count + 31) / 32))
        let chunkSize = (count + workerCount - 1) / workerCount
        return [Note](unsafeUninitializedCapacity: count) { buffer, initializedCount in
            let base = buffer.baseAddress!
            rawRows.withUnsafeBufferPointer { source in
                DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
                    let start = worker * chunkSize
                    let end = min(count, start + chunkSize)
                    guard start < end else { return }
                    let decoder = makeDecoder()
                    for index in start..<end {
                        base.advanced(by: index).initialize(
                            to: decodeRawNote(source[index], slab: slab, decoder: decoder, useSharedEmptyDocument: useSharedEmptyDocument)
                        )
                    }
                }
            }
            initializedCount = count
        }
    }
    private func fetchNotesParallel(sql: String, params: [SQLiteValue] = [], useSharedEmptyDocument: Bool = false) throws -> [Note] {
        let (rawRows, slab): ([RawNoteRow], ByteSlab) = try database.read { conn in
            var rows: [RawNoteRow] = []
            var slab = ByteSlab()
            try conn.visitRows(sql, params: params) { row in
                rows.append(try Self.stageRawNote(row, into: &slab))
                return true
            }
            return (rows, slab)
        }
        return Self.decodeRawNotes(rawRows, slab: slab, useSharedEmptyDocument: useSharedEmptyDocument)
    }
    internal static func fetchRawNotesByRawIDs(
        _ rawIDs: [String], on conn: DatabaseConnection, includeDeleted: Bool
    ) throws -> (rows: [(rawID: String, row: RawNoteRow)], slab: ByteSlab) {
        try Task.checkCancellation()
        guard !rawIDs.isEmpty else { return ([], ByteSlab()) }
        var seen = Set<String>()
        seen.reserveCapacity(rawIDs.count)
        let uniqueIDs = rawIDs.filter { seen.insert($0).inserted }
        let encoded = try AexusJSON.encodeString(uniqueIDs)
        let deletedFilter = includeDeleted ? "" : " AND is_deleted = 0"
        var rows: [(rawID: String, row: RawNoteRow)] = []
        rows.reserveCapacity(uniqueIDs.count)
        var slab = ByteSlab(chunkCapacity: min(512 * 1024, max(32 * 1024, uniqueIDs.count * 4096)))
        try conn.visitRows(selectNotesSQL + " WHERE id IN (SELECT value FROM json_each(?))\(deletedFilter);", params: [.text(encoded)]) { row in
            try Task.checkCancellation()
            rows.append((rawID: row.string(0), row: try stageRawNote(row, into: &slab)))
            return true
        }
        return (rows, slab)
    }
    internal static func decodeRawNotesByRawIDs(_ rows: [(rawID: String, row: RawNoteRow)], slab: ByteSlab) throws -> [String: Note] {
        guard !rows.isEmpty else { return [:] }
        try Task.checkCancellation()
        let decoded = decodeRawNotes(rows.map(\.row), slab: slab, useSharedEmptyDocument: false)
        var byRawID: [String: Note] = [:]
        byRawID.reserveCapacity(rows.count)
        for index in rows.indices { byRawID[rows[index].rawID] = decoded[index] }
        return byRawID
    }
    private static func mapNote(_ row: SQLiteRow) throws -> Note { try mapNote(row, decoder: makeDecoder()) }
    private static func mapNote(_ row: SQLiteRow, decoder: JSONDecoder, sharedEmpty: NoteDocument? = nil) throws -> Note {
        let isLocked = row.bool(7)
        let doc = isLocked ? emptyLockedDocument : row.decodeNoteDocument(4, fallback: decoder, sharedEmpty: sharedEmpty)
        let tags = isLocked ? [] : row.fastStringArray(13)
        return Note(
            id: try row.uuid(0), folderId: try row.uuid(1), title: row.string(2),
            snippet: isLocked ? "" : row.string(3), document: doc, plainText: isLocked ? "" : row.string(5),
            isPinned: row.bool(6), isLocked: isLocked, isQuickNote: row.bool(8), isDeleted: row.bool(9),
            deletedAt: row.optionalDate(10), createdAt: row.date(11), updatedAt: row.date(12), tags: tags,
            hasChecklist: row.bool(14), hasAttachments: row.bool(15), hasTables: row.bool(16), hasSketches: row.bool(17),
            hasLinks: row.bool(18), hasMath: row.bool(19), wordCount: row.int(20), characterCount: row.int(21),
            thumbnailAttachmentId: row.optionalUUID(22), sortOrder: row.int(23)
        )
    }
    private static func mapAttachment(_ row: SQLiteRow) throws -> Attachment {
        Attachment(id: try row.uuid(0), noteId: try row.uuid(1), kind: AttachmentKind(rawValue: row.string(2)) ?? .file, filename: row.string(3), mimeType: row.string(4), utTypeIdentifier: row.optionalString(5), byteSize: row.int64(6), relativePath: row.string(7), ocrText: row.optionalString(8), createdAt: row.date(9))
    }
    private static func mapNoteLink(_ row: SQLiteRow) throws -> NoteLink {
        NoteLink(sourceNoteId: try row.uuid(0), targetNoteId: try row.uuid(1), targetTitle: row.string(2), contextSnippet: row.string(3))
    }
    private static func mapVersion(_ row: SQLiteRow) throws -> NoteVersion {
        NoteVersion(id: try row.uuid(0), noteId: try row.uuid(1), title: row.string(2), documentJSON: row.blob(3) ?? Data(), plainText: row.string(4), reason: row.string(5), createdAt: row.date(6))
    }
}
