import Foundation

/// Errors thrown by `NoteRepository`.
public enum RepositoryError: Error, LocalizedError, Sendable {
    case folderNotFound(UUID)
    case noteNotFound(UUID)
    case folderCycleDetected
    case cannotDeleteDefaultFolder
    case lockedNoteRequiresPassword
    case corruptedDocument(UUID)
    case invalidOperation(String)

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

    private static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        return enc
    }

    private static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return dec
    }

    public init(
        database: DatabaseManager,
        attachmentStore: AttachmentStore = AttachmentStore(),
        cryptoService: NoteCryptoService? = nil
    ) {
        self.database = database
        self.attachmentStore = attachmentStore
        self.cryptoService = cryptoService ?? NoteCryptoService(database: database)
    }

    // MARK: - Folders

    /// Returns (and lazily creates if missing) the root default "Notes" folder.
    @discardableResult
    public func defaultNotesFolder() throws -> Folder {
        if let data = try database.metadataValue(forKey: Self.defaultFolderMetadataKey),
           let folderId = UUID(uuidString: String(data: data, encoding: .utf8) ?? ""),
           let existing = try fetchFolder(id: folderId) {
            return existing
        }
        let existingFolders = try fetchAllFolders()
        if let notesFolder = existingFolders.first(where: { $0.name == "Notes" && $0.parentId == nil }) {
            try database.setMetadataValue(Data(notesFolder.id.uuidString.utf8), forKey: Self.defaultFolderMetadataKey)
            return notesFolder
        }
        let created = try createFolder(name: "Notes", parentId: nil, icon: "folder")
        try database.setMetadataValue(Data(created.id.uuidString.utf8), forKey: Self.defaultFolderMetadataKey)
        return created
    }

    public func fetchFolder(id: UUID) throws -> Folder? {
        try database.perform { conn in
            try conn.queryOne(
                """
                SELECT id, name, parent_id, icon, color_hex, sort_order, sort_preference, created_at, updated_at
                FROM folders WHERE id = ?;
                """,
                params: [.uuid(id)],
                map: Self.mapFolder
            )
        }
    }

    public func fetchAllFolders() throws -> [Folder] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT id, name, parent_id, icon, color_hex, sort_order, sort_preference, created_at, updated_at
                FROM folders
                ORDER BY sort_order ASC, created_at ASC;
                """,
                map: Self.mapFolder
            )
        }
    }

    @discardableResult
    public func createFolder(
        name: String,
        parentId: UUID? = nil,
        icon: String = "folder",
        colorHex: String? = nil,
        sortOrder: Int? = nil,
        sortPreference: NoteSortOption? = nil
    ) throws -> Folder {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        return try database.inTransaction { conn in
            if let parentId {
                let exists = try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(parentId)]) > 0
                guard exists else { throw RepositoryError.folderNotFound(parentId) }
            }
            let nextOrder: Int
            if let sortOrder {
                nextOrder = sortOrder
            } else {
                nextOrder = try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM folders;")
            }
            let folder = Folder(
                id: UUID(),
                name: trimmedName.isEmpty ? "New Folder" : trimmedName,
                parentId: parentId,
                icon: icon,
                colorHex: colorHex,
                sortOrder: nextOrder,
                sortPreference: sortPreference,
                createdAt: now,
                updatedAt: now
            )
            try Self.insertFolder(folder, on: conn)
            return folder
        }
    }

    public func updateFolder(_ folder: Folder) throws {
        var updated = folder
        updated.updatedAt = Date()
        try database.inTransaction { conn in
            let existing = try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(updated.id)]) > 0
            guard existing else { throw RepositoryError.folderNotFound(updated.id) }

            if let newParent = updated.parentId {
                try Self.validateNoFolderCycle(folderId: updated.id, proposedParentId: newParent, on: conn)
            }

            try conn.run(
                """
                UPDATE folders
                SET name = ?, parent_id = ?, icon = ?, color_hex = ?, sort_order = ?, sort_preference = ?, updated_at = ?
                WHERE id = ?;
                """,
                params: [
                    .text(updated.name),
                    .optionalUUID(updated.parentId),
                    .text(updated.icon),
                    .optionalText(updated.colorHex),
                    .int(Int64(updated.sortOrder)),
                    .optionalText(updated.sortPreference?.rawValue),
                    .date(updated.updatedAt),
                    .uuid(updated.id)
                ]
            )
        }
    }

    public func moveFolder(id: UUID, newParentId: UUID?) throws {
        guard var folder = try fetchFolder(id: id) else {
            throw RepositoryError.folderNotFound(id)
        }
        folder.parentId = newParentId
        try updateFolder(folder)
    }

    public func deleteFolder(id: UUID) throws {
        let defaultFolder = try defaultNotesFolder()
        if id == defaultFolder.id {
            throw RepositoryError.cannotDeleteDefaultFolder
        }
        let now = Date()
        try database.inTransaction { conn in
            guard let target = try conn.queryOne(
                "SELECT id, name, parent_id, icon, color_hex, sort_order, sort_preference, created_at, updated_at FROM folders WHERE id = ?;",
                params: [.uuid(id)],
                map: Self.mapFolder
            ) else {
                throw RepositoryError.folderNotFound(id)
            }

            // Re-parent subfolders to the deleted folder's parent.
            try conn.run(
                "UPDATE folders SET parent_id = ?, updated_at = ? WHERE parent_id = ?;",
                params: [.optionalUUID(target.parentId), .date(now), .uuid(id)]
            )

            // Soft-delete notes inside this folder and move their folder_id to defaultFolder so FK holds.
            let affectedNoteIds = try conn.query(
                "SELECT id FROM notes WHERE folder_id = ?;",
                params: [.uuid(id)]
            ) { try $0.uuid(0) }

            try conn.run(
                """
                UPDATE notes
                SET folder_id = ?, is_deleted = 1, deleted_at = COALESCE(deleted_at, ?), is_pinned = 0, updated_at = ?
                WHERE folder_id = ?;
                """,
                params: [.uuid(defaultFolder.id), .date(now), .date(now), .uuid(id)]
            )

            for noteId in affectedNoteIds {
                try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(noteId)])
                try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(noteId)])
            }

            try conn.run("DELETE FROM folders WHERE id = ?;", params: [.uuid(id)])
        }
    }

    // MARK: - Notes

    public func fetchAllNotes(includeDeleted: Bool = false) throws -> [Note] {
        try database.perform { conn in
            let sql: String
            if includeDeleted {
                sql = Self.selectNotesSQL + " ORDER BY is_pinned DESC, updated_at DESC;"
            } else {
                sql = Self.selectNotesSQL + " WHERE is_deleted = 0 ORDER BY is_pinned DESC, updated_at DESC;"
            }
            return try conn.query(sql, map: Self.mapNote)
        }
    }

    public func fetchNotes(inFolder folderId: UUID, includeDeleted: Bool = false) throws -> [Note] {
        try database.perform { conn in
            let condition = includeDeleted ? "folder_id = ?" : "folder_id = ? AND is_deleted = 0"
            return try conn.query(
                Self.selectNotesSQL + " WHERE \(condition) ORDER BY is_pinned DESC, updated_at DESC;",
                params: [.uuid(folderId)],
                map: Self.mapNote
            )
        }
    }

    public func fetchRecentlyDeletedNotes() throws -> [Note] {
        try database.perform { conn in
            try conn.query(
                Self.selectNotesSQL + " WHERE is_deleted = 1 ORDER BY deleted_at DESC, updated_at DESC;",
                map: Self.mapNote
            )
        }
    }

    public func fetchNote(id: UUID) throws -> Note? {
        try database.perform { conn in
            try conn.queryOne(
                Self.selectNotesSQL + " WHERE id = ?;",
                params: [.uuid(id)],
                map: Self.mapNote
            )
        }
    }

    @discardableResult
    public func createNote(
        inFolder folderId: UUID? = nil,
        title: String = "",
        document: NoteDocument? = nil,
        isPinned: Bool = false,
        isQuickNote: Bool = false
    ) throws -> Note {
        let resolvedFolderId: UUID
        if let folderId {
            resolvedFolderId = folderId
        } else {
            resolvedFolderId = try defaultNotesFolder().id
        }

        let initialDoc: NoteDocument
        if let document {
            initialDoc = document
        } else if !title.isEmpty {
            initialDoc = NoteDocument(
                schemaVersion: NoteDocument.currentSchemaVersion,
                segments: [.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: title)])])]
            )
        } else {
            initialDoc = .empty()
        }

        let nextSortOrder: Int = try database.perform { conn in
            try conn.scalarInt(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM notes WHERE folder_id = ? AND is_deleted = 0;",
                params: [.uuid(resolvedFolderId)]
            )
        }

        let now = Date()
        let note = Note(
            id: UUID(),
            folderId: resolvedFolderId,
            title: title,
            snippet: "",
            document: initialDoc,
            plainText: "",
            isPinned: isPinned,
            isLocked: false,
            isQuickNote: isQuickNote,
            isDeleted: false,
            deletedAt: nil,
            createdAt: now,
            updatedAt: now,
            sortOrder: nextSortOrder
        )
        return try saveNote(note, preserveUpdatedAt: true)
    }

    /// Saves or inserts an unlocked note, updating derived metrics, FTS5, and note links.
    /// If `note.isLocked` is true, plaintext content is NEVER persisted and FTS5 is deleted.
    @discardableResult
    public func saveNote(_ note: Note, preserveUpdatedAt: Bool = false) throws -> Note {
        if note.isLocked {
            return try saveLockedMetadataOnly(note, preserveUpdatedAt: preserveUpdatedAt)
        }

        var updated = note
        if !preserveUpdatedAt {
            updated.updatedAt = Date()
        }

        let allNotesSnapshot = try fetchAllNotes(includeDeleted: false)
        let noteAttachments = try fetchAttachments(for: updated.id)
        let metrics = LinkAndTagParser.analyze(document: updated.document, attachments: noteAttachments)
        updated.title = metrics.title
        updated.snippet = metrics.snippet
        updated.plainText = metrics.plainText
        updated.tags = metrics.tags
        updated.hasChecklist = metrics.hasChecklist
        updated.hasAttachments = metrics.hasAttachments
        updated.hasTables = metrics.hasTables
        updated.hasSketches = metrics.hasSketches
        updated.hasLinks = metrics.hasLinks
        updated.hasMath = metrics.hasMath
        updated.wordCount = metrics.wordCount
        updated.characterCount = metrics.characterCount
        if updated.thumbnailAttachmentId == nil {
            updated.thumbnailAttachmentId = metrics.thumbnailAttachmentId
        }

        let encoder = Self.makeEncoder()
        let docData = try encoder.encode(updated.document)
        let tagsData = try encoder.encode(updated.tags)
        let tagsJSON = String(data: tagsData, encoding: .utf8) ?? "[]"
        let combinedOCR = noteAttachments.compactMap(\.ocrText).joined(separator: "\n")
        let outgoingLinks = LinkAndTagParser.extractLinks(
            sourceNoteId: updated.id,
            document: updated.document,
            knownNotes: allNotesSnapshot
        )

        try database.inTransaction { conn in
            let folderExists = try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(updated.folderId)]) > 0
            guard folderExists else { throw RepositoryError.folderNotFound(updated.folderId) }

            // Refuse to silently overwrite an existing undecodable document_json with an empty fallback document.
            if metrics.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !metrics.hasTables,
               !metrics.hasSketches,
               !metrics.hasAttachments,
               let existingBlob = (try conn.queryOne(
                   "SELECT document_json FROM notes WHERE id = ? AND is_locked = 0;",
                   params: [.uuid(updated.id)]
               ) { $0.blob(0) }) ?? nil,
               !existingBlob.isEmpty,
               (try? Self.makeDecoder().decode(NoteDocument.self, from: existingBlob)) == nil {
                throw RepositoryError.corruptedDocument(updated.id)
            }

            try conn.run(
                """
                INSERT INTO notes (
                    id, folder_id, title, snippet, document_json, plain_text,
                    encrypted_payload, salt, is_pinned, is_locked, is_quick_note,
                    is_deleted, deleted_at, created_at, updated_at, tags_json,
                    has_checklist, has_attachments, has_tables, has_sketches,
                    has_links, has_math, word_count, character_count, thumbnail_attachment_id,
                    sort_order
                ) VALUES (?, ?, ?, ?, ?, ?, NULL, NULL, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    folder_id = excluded.folder_id,
                    title = excluded.title,
                    snippet = excluded.snippet,
                    document_json = excluded.document_json,
                    plain_text = excluded.plain_text,
                    encrypted_payload = NULL,
                    salt = NULL,
                    is_pinned = excluded.is_pinned,
                    is_locked = 0,
                    is_quick_note = excluded.is_quick_note,
                    is_deleted = excluded.is_deleted,
                    deleted_at = excluded.deleted_at,
                    updated_at = excluded.updated_at,
                    tags_json = excluded.tags_json,
                    has_checklist = excluded.has_checklist,
                    has_attachments = excluded.has_attachments,
                    has_tables = excluded.has_tables,
                    has_sketches = excluded.has_sketches,
                    has_links = excluded.has_links,
                    has_math = excluded.has_math,
                    word_count = excluded.word_count,
                    character_count = excluded.character_count,
                    thumbnail_attachment_id = excluded.thumbnail_attachment_id,
                    sort_order = excluded.sort_order;
                """,
                params: [
                    .uuid(updated.id),
                    .uuid(updated.folderId),
                    .text(updated.title),
                    .text(updated.snippet),
                    .blob(docData),
                    .text(updated.plainText),
                    .bool(updated.isPinned),
                    .bool(updated.isQuickNote),
                    .bool(updated.isDeleted),
                    .optionalDate(updated.deletedAt),
                    .date(updated.createdAt),
                    .date(updated.updatedAt),
                    .text(tagsJSON),
                    .bool(updated.hasChecklist),
                    .bool(updated.hasAttachments),
                    .bool(updated.hasTables),
                    .bool(updated.hasSketches),
                    .bool(updated.hasLinks),
                    .bool(updated.hasMath),
                    .int(Int64(updated.wordCount)),
                    .int(Int64(updated.characterCount)),
                    .optionalUUID(updated.thumbnailAttachmentId),
                    .int(Int64(updated.sortOrder))
                ]
            )

            try Self.syncFTS(on: conn, note: updated, ocrText: combinedOCR)
            try Self.replaceOutgoingLinks(outgoingLinks, for: updated.id, on: conn)
            try Self.syncNoteTasksIndexOnConnection(
                conn,
                noteId: updated.id,
                document: updated.document,
                isDeleted: updated.isDeleted,
                isLocked: updated.isLocked
            )
        }

        // Re-resolve any existing unlocked notes that already link to this note's title.
        let normalizedTitle = updated.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedTitle.isEmpty && !updated.isDeleted {
            for candidate in allNotesSnapshot where candidate.id != updated.id && !candidate.isLocked && candidate.hasLinks {
                if candidate.plainText.localizedCaseInsensitiveContains(normalizedTitle) {
                    try? syncLinks(for: candidate)
                }
            }
        }

        return updated
    }

    // MARK: - Note Locking & Encryption

    /// Encrypts a note's document with AES-GCM and wipes all plaintext, version history, OCR text, and FTS5 entries from disk.
    @discardableResult
    public func lockNote(id: UUID, password: String) throws -> Note {
        guard !password.isEmpty else {
            throw RepositoryError.lockedNoteRequiresPassword
        }
        guard var note = try fetchNote(id: id) else {
            throw RepositoryError.noteNotFound(id)
        }
        if note.isLocked {
            return note
        }

        let payload = try cryptoService.encrypt(document: note.document, password: password)
        let salt = cryptoService.extractSalt(from: payload)
        let now = Date()

        try database.inTransaction { conn in
            try conn.run(
                """
                UPDATE notes
                SET document_json = NULL,
                    plain_text = '',
                    snippet = '',
                    encrypted_payload = ?,
                    salt = ?,
                    is_locked = 1,
                    tags_json = '[]',
                    has_checklist = 0,
                    has_attachments = 0,
                    has_tables = 0,
                    has_sketches = 0,
                    has_links = 0,
                    has_math = 0,
                    word_count = 0,
                    character_count = 0,
                    thumbnail_attachment_id = NULL,
                    updated_at = ?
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

        note.document = NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: [])
        note.plainText = ""
        note.snippet = ""
        note.tags = []
        note.hasChecklist = false
        note.hasAttachments = false
        note.hasTables = false
        note.hasSketches = false
        note.hasLinks = false
        note.hasMath = false
        note.wordCount = 0
        note.characterCount = 0
        note.thumbnailAttachmentId = nil
        note.isLocked = true
        note.updatedAt = now
        return note
    }

    /// Decrypts a locked note into memory without removing its on-disk protection.
    public func unlockNote(id: UUID, password: String) throws -> Note {
        guard var note = try fetchNote(id: id) else {
            throw RepositoryError.noteNotFound(id)
        }
        guard note.isLocked else {
            return note
        }
        let payload = try database.perform { conn in
            try conn.queryOne(
                "SELECT encrypted_payload FROM notes WHERE id = ?;",
                params: [.uuid(id)]
            ) { $0.blob(0) } ?? nil
        }
        guard let payload else {
            throw CryptoError.corruptedPayload
        }

        let document = try cryptoService.decrypt(payload: payload, password: password)
        let attachments = try fetchAttachments(for: id)
        let metrics = LinkAndTagParser.analyze(document: document, attachments: attachments)
        note.document = document
        note.title = metrics.title
        note.snippet = metrics.snippet
        note.plainText = metrics.plainText
        note.tags = metrics.tags
        note.wordCount = metrics.wordCount
        note.characterCount = metrics.characterCount
        return note
    }

    /// Saves edits to an already-locked note by re-encrypting the document with zero plaintext written to disk.
    @discardableResult
    public func saveLockedNote(_ note: Note, password: String) throws -> Note {
        let payload = try cryptoService.encrypt(document: note.document, password: password)
        let salt = cryptoService.extractSalt(from: payload)
        let metrics = LinkAndTagParser.analyze(document: note.document)
        let now = Date()

        try database.inTransaction { conn in
            try conn.run(
                """
                UPDATE notes
                SET title = ?,
                    snippet = '',
                    document_json = NULL,
                    plain_text = '',
                    encrypted_payload = ?,
                    salt = ?,
                    is_locked = 1,
                    tags_json = '[]',
                    has_checklist = 0,
                    has_attachments = 0,
                    has_tables = 0,
                    has_sketches = 0,
                    has_links = 0,
                    has_math = 0,
                    word_count = 0,
                    character_count = 0,
                    thumbnail_attachment_id = NULL,
                    updated_at = ?
                WHERE id = ?;
                """,
                params: [
                    .text(metrics.title),
                    .blob(payload),
                    .optionalBlob(salt),
                    .date(now),
                    .uuid(note.id)
                ]
            )
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(note.id)])
            try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(note.id)])
            try conn.run("DELETE FROM note_versions WHERE note_id = ?;", params: [.uuid(note.id)])
            try conn.run("UPDATE attachments SET ocr_text = NULL WHERE note_id = ?;", params: [.uuid(note.id)])
        }

        var lockedCopy = note
        lockedCopy.title = metrics.title
        lockedCopy.document = NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: [])
        lockedCopy.plainText = ""
        lockedCopy.snippet = ""
        lockedCopy.tags = []
        lockedCopy.hasChecklist = false
        lockedCopy.hasAttachments = false
        lockedCopy.hasTables = false
        lockedCopy.hasSketches = false
        lockedCopy.hasLinks = false
        lockedCopy.hasMath = false
        lockedCopy.wordCount = 0
        lockedCopy.characterCount = 0
        lockedCopy.thumbnailAttachmentId = nil
        lockedCopy.isLocked = true
        lockedCopy.updatedAt = now
        return lockedCopy
    }

    /// Permanently removes lock protection after password verification and restores FTS5 indexing.
    @discardableResult
    public func removeLock(id: UUID, password: String) throws -> Note {
        var unlocked = try unlockNote(id: id, password: password)
        unlocked.isLocked = false
        return try saveNote(unlocked)
    }

    /// Changes the master password and re-encrypts all currently locked notes atomically inside a single SQLite transaction.
    public func changeMasterPasswordAndReencryptLockedNotes(old: String, new: String, hint: String? = nil) throws {
        guard cryptoService.hasMasterPassword() else {
            throw CryptoError.masterPasswordNotSet
        }
        guard !new.isEmpty else {
            throw CryptoError.invalidPassword
        }
        guard cryptoService.verifyMasterPassword(old) else {
            throw CryptoError.invalidPassword
        }

        let newMaster = try cryptoService.prepareMasterPasswordRecords(password: new, hint: hint)
        let allNotes = try fetchAllNotes(includeDeleted: true)
        let lockedNotes = allNotes.filter(\.isLocked)
        var reencrypted: [(id: UUID, payload: Data, salt: Data?)] = []

        for locked in lockedNotes {
            let unlocked = try unlockNote(id: locked.id, password: old)
            let newPayload = try cryptoService.encrypt(document: unlocked.document, password: new)
            let newSalt = cryptoService.extractSalt(from: newPayload)
            reencrypted.append((locked.id, newPayload, newSalt))
        }

        try database.inTransaction { conn in
            for item in reencrypted {
                try conn.run(
                    "UPDATE notes SET encrypted_payload = ?, salt = ? WHERE id = ?;",
                    params: [.blob(item.payload), .optionalBlob(item.salt), .uuid(item.id)]
                )
            }
            try conn.run(
                "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                params: [.text(NoteCryptoService.MetadataKey.salt), .blob(newMaster.salt)]
            )
            try conn.run(
                "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                params: [.text(NoteCryptoService.MetadataKey.verifier), .blob(newMaster.verifier)]
            )
            if let hintData = newMaster.hintData {
                try conn.run(
                    "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                    params: [.text(NoteCryptoService.MetadataKey.hint), .blob(hintData)]
                )
            } else {
                try conn.run(
                    "DELETE FROM metadata WHERE key = ?;",
                    params: [.text(NoteCryptoService.MetadataKey.hint)]
                )
            }
        }
        cryptoService.syncInMemoryMasterPassword(
            salt: newMaster.salt,
            verifier: newMaster.verifier,
            hintData: newMaster.hintData
        )
    }

    private func saveLockedMetadataOnly(_ note: Note, preserveUpdatedAt: Bool) throws -> Note {
        var updated = note
        if !preserveUpdatedAt {
            updated.updatedAt = Date()
        }
        try database.inTransaction { conn in
            let exists = try conn.scalarInt("SELECT COUNT(*) FROM notes WHERE id = ?;", params: [.uuid(updated.id)]) > 0
            guard exists else { throw RepositoryError.noteNotFound(updated.id) }
            try conn.run(
                """
                UPDATE notes
                SET folder_id = ?,
                    is_pinned = ?,
                    is_quick_note = ?,
                    is_deleted = ?,
                    deleted_at = ?,
                    updated_at = ?,
                    sort_order = ?,
                    document_json = NULL,
                    plain_text = '',
                    snippet = ''
                WHERE id = ?;
                """,
                params: [
                    .uuid(updated.folderId),
                    .bool(updated.isPinned),
                    .bool(updated.isQuickNote),
                    .bool(updated.isDeleted),
                    .optionalDate(updated.deletedAt),
                    .date(updated.updatedAt),
                    .int(Int64(updated.sortOrder)),
                    .uuid(updated.id)
                ]
            )
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(updated.id)])
            try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(updated.id)])
        }
        updated.document = NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: [])
        updated.plainText = ""
        updated.snippet = ""
        updated.tags = []
        return updated
    }

    // MARK: - Note Lifecycle Actions

    public func softDeleteNote(id: UUID) throws {
        let now = Date()
        try database.inTransaction { conn in
            let changed = try conn.run(
                "UPDATE notes SET is_deleted = 1, deleted_at = ?, is_pinned = 0, updated_at = ? WHERE id = ?;",
                params: [.date(now), .date(now), .uuid(id)]
            )
            guard changed > 0 else { throw RepositoryError.noteNotFound(id) }
            try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(id)])
            try conn.run("DELETE FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(id)])
        }
    }

    public func restoreNote(id: UUID) throws {
        let fallbackFolder = try defaultNotesFolder()
        let now = Date()
        guard var existing = try fetchNote(id: id) else {
            throw RepositoryError.noteNotFound(id)
        }
        let targetFolderId = (try fetchFolder(id: existing.folderId))?.id ?? fallbackFolder.id
        let attachments = existing.isLocked ? [] : (try fetchAttachments(for: id))
        let combinedOCR = attachments.compactMap(\.ocrText).joined(separator: "\n")

        existing.folderId = targetFolderId
        existing.isDeleted = false
        existing.deletedAt = nil
        existing.updatedAt = now

        // Update lifecycle flags directly without rewriting document_json (preserves corrupted blobs if any).
        try database.inTransaction { conn in
            try conn.run(
                "UPDATE notes SET folder_id = ?, is_deleted = 0, deleted_at = NULL, updated_at = ? WHERE id = ?;",
                params: [.uuid(targetFolderId), .date(now), .uuid(id)]
            )
            try Self.syncFTS(on: conn, note: existing, ocrText: combinedOCR)
            try Self.syncNoteTasksIndexOnConnection(
                conn,
                noteId: existing.id,
                document: existing.isLocked ? nil : existing.document,
                isDeleted: false,
                isLocked: existing.isLocked
            )
        }

        if !existing.isLocked {
            try? syncLinks(for: existing)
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

    /// Permanently removes notes in Recently Deleted older than `days` days (default 30).
    @discardableResult
    public func purgeDeletedNotes(olderThanDays days: Int = 30, now: Date = Date()) throws -> Int {
        let cutoff = now.addingTimeInterval(-TimeInterval(max(0, days)) * 86_400)
        let expiredIds = try database.perform { conn in
            try conn.query(
                "SELECT id FROM notes WHERE is_deleted = 1 AND deleted_at IS NOT NULL AND deleted_at < ?;",
                params: [.date(cutoff)]
            ) { try $0.uuid(0) }
        }
        guard !expiredIds.isEmpty else { return 0 }
        try database.inTransaction { conn in
            try DrawioRepository.stripDeletedNotesOnConnection(conn, noteIds: expiredIds)
            for noteId in expiredIds {
                try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(noteId)])
                try conn.run("DELETE FROM notes WHERE id = ?;", params: [.uuid(noteId)])
            }
        }
        for noteId in expiredIds {
            try attachmentStore.deleteNoteDirectory(noteId: noteId)
        }
        return expiredIds.count
    }

    @discardableResult
    public func duplicateNote(id: UUID) throws -> Note {
        guard let source = try fetchNote(id: id) else {
            throw RepositoryError.noteNotFound(id)
        }
        if source.isLocked {
            throw RepositoryError.invalidOperation("Unlock a locked note before duplicating it.")
        }
        var copyDoc = source.document
        if case .richText(let segId, var paragraphs)? = copyDoc.segments.first,
           !paragraphs.isEmpty {
            paragraphs[0].runs = [TextRun(text: "\(source.title) Copy")]
            copyDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }
        return try createNote(
            inFolder: source.folderId,
            title: "\(source.title) Copy",
            document: copyDoc,
            isPinned: false,
            isQuickNote: source.isQuickNote
        )
    }

    @discardableResult
    public func moveNote(id: UUID, toFolder folderId: UUID) throws -> Int {
        guard try fetchFolder(id: folderId) != nil else {
            throw RepositoryError.folderNotFound(folderId)
        }
        let now = Date()
        return try database.inTransaction { conn in
            let nextSortOrder = try conn.scalarInt(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM notes WHERE folder_id = ? AND is_deleted = 0 AND id != ?;",
                params: [.uuid(folderId), .uuid(id)]
            )
            let changed = try conn.run(
                "UPDATE notes SET folder_id = ?, sort_order = ?, updated_at = ? WHERE id = ?;",
                params: [.uuid(folderId), .int(Int64(nextSortOrder)), .date(now), .uuid(id)]
            )
            guard changed > 0 else { throw RepositoryError.noteNotFound(id) }
            return nextSortOrder
        }
    }

    /// Atomically persists the manual sort order for active notes in `folderId` (optionally moving
    /// `movingNoteIds` into `folderId` at their exact positions in `orderedNoteIds` and switching
    /// the folder's `sort_preference` to `.manual`). Returns the new `sortOrder` per note ID.
    @discardableResult
    public func reorderNotes(
        inFolder folderId: UUID,
        orderedNoteIds: [UUID],
        movingNoteIds: Set<UUID> = [],
        setManualSortPreference: Bool = true
    ) throws -> [UUID: Int] {
        guard try fetchFolder(id: folderId) != nil else {
            throw RepositoryError.folderNotFound(folderId)
        }
        let now = Date()
        return try database.inTransaction { conn in
            let existingInFolder: [UUID] = try conn.query(
                "SELECT id FROM notes WHERE folder_id = ? AND is_deleted = 0 ORDER BY sort_order ASC, updated_at DESC;",
                params: [.uuid(folderId)]
            ) { try $0.uuid(0) }
            let existingSet = Set(existingInFolder)

            var validMovingIds: Set<UUID> = []
            for id in movingNoteIds where !existingSet.contains(id) {
                let exists = try conn.scalarInt(
                    "SELECT COUNT(*) FROM notes WHERE id = ? AND is_deleted = 0;",
                    params: [.uuid(id)]
                ) > 0
                if exists {
                    validMovingIds.insert(id)
                }
            }

            let allowedIds = existingSet.union(validMovingIds)
            var seen = Set<UUID>()
            var finalOrder: [UUID] = []
            finalOrder.reserveCapacity(allowedIds.count)

            for id in orderedNoteIds where allowedIds.contains(id) && seen.insert(id).inserted {
                finalOrder.append(id)
            }
            for id in existingInFolder where seen.insert(id).inserted {
                finalOrder.append(id)
            }
            for id in validMovingIds where seen.insert(id).inserted {
                finalOrder.append(id)
            }

            var assignedOrders: [UUID: Int] = [:]
            assignedOrders.reserveCapacity(finalOrder.count)

            for (index, noteId) in finalOrder.enumerated() {
                if validMovingIds.contains(noteId) {
                    try conn.run(
                        "UPDATE notes SET folder_id = ?, sort_order = ?, updated_at = ? WHERE id = ?;",
                        params: [.uuid(folderId), .int(Int64(index)), .date(now), .uuid(noteId)]
                    )
                } else {
                    try conn.run(
                        "UPDATE notes SET sort_order = ? WHERE id = ?;",
                        params: [.int(Int64(index)), .uuid(noteId)]
                    )
                }
                assignedOrders[noteId] = index
            }

            if setManualSortPreference {
                try conn.run(
                    "UPDATE folders SET sort_preference = ?, updated_at = ? WHERE id = ?;",
                    params: [.text(NoteSortOption.manual.rawValue), .date(now), .uuid(folderId)]
                )
            }

            return assignedOrders
        }
    }

    @discardableResult
    public func togglePin(id: UUID) throws -> Note {
        guard var note = try fetchNote(id: id) else {
            throw RepositoryError.noteNotFound(id)
        }
        note.isPinned.toggle()
        note.updatedAt = Date()
        try database.perform { conn in
            try conn.run(
                "UPDATE notes SET is_pinned = ?, updated_at = ? WHERE id = ?;",
                params: [.bool(note.isPinned), .date(note.updatedAt), .uuid(id)]
            )
        }
        return note
    }

    // MARK: - Smart Folders

    public func fetchAllSmartFolders() throws -> [SmartFolder] {
        try database.perform { conn in
            let decoder = Self.makeDecoder()
            return try conn.query(
                "SELECT id, name, icon, match_mode, rules_json, created_at, updated_at FROM smart_folders ORDER BY created_at ASC;"
            ) { row in
                let rulesData = Data(row.string(4).utf8)
                let rules = (try? decoder.decode([SmartFolderRule].self, from: rulesData)) ?? []
                let mode = SmartMatchMode(rawValue: row.string(3)) ?? .all
                return SmartFolder(
                    id: try row.uuid(0),
                    name: row.string(1),
                    icon: row.string(2),
                    matchMode: mode,
                    rules: rules,
                    createdAt: row.date(5),
                    updatedAt: row.date(6)
                )
            }
        }
    }

    public func saveSmartFolder(_ smartFolder: SmartFolder) throws {
        var folder = smartFolder
        folder.updatedAt = Date()
        let rulesData = try Self.makeEncoder().encode(folder.rules)
        let rulesJSON = String(data: rulesData, encoding: .utf8) ?? "[]"
        try database.perform { conn in
            try conn.run(
                """
                INSERT INTO smart_folders (id, name, icon, match_mode, rules_json, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    icon = excluded.icon,
                    match_mode = excluded.match_mode,
                    rules_json = excluded.rules_json,
                    updated_at = excluded.updated_at;
                """,
                params: [
                    .uuid(folder.id),
                    .text(folder.name),
                    .text(folder.icon),
                    .text(folder.matchMode.rawValue),
                    .text(rulesJSON),
                    .date(folder.createdAt),
                    .date(folder.updatedAt)
                ]
            )
        }
    }

    public func deleteSmartFolder(id: UUID) throws {
        try database.perform { conn in
            try conn.run("DELETE FROM smart_folders WHERE id = ?;", params: [.uuid(id)])
        }
    }

    // MARK: - Tags

    public func fetchAllTags() throws -> [(tag: String, count: Int)] {
        let notes = try fetchAllNotes(includeDeleted: false)
        var counts: [String: (display: String, count: Int)] = [:]
        for note in notes where !note.isLocked {
            for tag in note.tags {
                let key = tag.lowercased()
                if let existing = counts[key] {
                    counts[key] = (existing.display, existing.count + 1)
                } else {
                    counts[key] = (tag, 1)
                }
            }
        }
        return counts.values
            .map { (tag: $0.display, count: $0.count) }
            .sorted { $0.tag.localizedCaseInsensitiveCompare($1.tag) == .orderedAscending }
    }

    @discardableResult
    public func renameTag(from oldTag: String, to newTag: String) throws -> Int {
        let cleanOld = oldTag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        let cleanNew = newTag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !cleanOld.isEmpty, !cleanNew.isEmpty else { return 0 }

        let notes = try fetchAllNotes(includeDeleted: false)
        var updatedCount = 0
        for var note in notes where !note.isLocked {
            guard note.tags.contains(where: { $0.caseInsensitiveCompare(cleanOld) == .orderedSame }) else {
                continue
            }
            note.document = Self.replacingTag(cleanOld, with: cleanNew, in: note.document)
            _ = try saveNote(note)
            updatedCount += 1
        }
        return updatedCount
    }

    @discardableResult
    public func deleteTag(_ tag: String) throws -> Int {
        let cleanTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !cleanTag.isEmpty else { return 0 }

        let notes = try fetchAllNotes(includeDeleted: false)
        var updatedCount = 0
        for var note in notes where !note.isLocked {
            guard note.tags.contains(where: { $0.caseInsensitiveCompare(cleanTag) == .orderedSame }) else {
                continue
            }
            note.document = Self.replacingTag(cleanTag, with: nil, in: note.document)
            _ = try saveNote(note)
            updatedCount += 1
        }
        return updatedCount
    }

    // MARK: - Note Links & Backlinks

    public func fetchOutgoingLinks(for noteId: UUID) throws -> [NoteLink] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT l.source_note_id, l.target_note_id, l.target_title, l.context_snippet
                FROM note_links l
                INNER JOIN notes src ON src.id = l.source_note_id AND src.is_deleted = 0 AND src.is_locked = 0
                INNER JOIN notes dst ON dst.id = l.target_note_id AND dst.is_deleted = 0 AND dst.is_locked = 0
                WHERE l.source_note_id = ?;
                """,
                params: [.uuid(noteId)],
                map: Self.mapNoteLink
            )
        }
    }

    public func fetchBacklinks(for noteId: UUID) throws -> [NoteLink] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT l.source_note_id, l.target_note_id, l.target_title, l.context_snippet
                FROM note_links l
                INNER JOIN notes src ON src.id = l.source_note_id AND src.is_deleted = 0 AND src.is_locked = 0
                INNER JOIN notes dst ON dst.id = l.target_note_id AND dst.is_deleted = 0 AND dst.is_locked = 0
                WHERE l.target_note_id = ?;
                """,
                params: [.uuid(noteId)],
                map: Self.mapNoteLink
            )
        }
    }

    public func fetchAllLinks() throws -> [NoteLink] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT l.source_note_id, l.target_note_id, l.target_title, l.context_snippet
                FROM note_links l
                INNER JOIN notes src ON src.id = l.source_note_id AND src.is_deleted = 0 AND src.is_locked = 0
                INNER JOIN notes dst ON dst.id = l.target_note_id AND dst.is_deleted = 0 AND dst.is_locked = 0;
                """,
                map: Self.mapNoteLink
            )
        }
    }

    public func syncLinks(for note: Note) throws {
        guard !note.isLocked, !note.isDeleted else {
            try database.perform { conn in
                try conn.run("DELETE FROM note_links WHERE source_note_id = ?;", params: [.uuid(note.id)])
            }
            return
        }
        let allNotes = try fetchAllNotes(includeDeleted: false)
        let links = LinkAndTagParser.extractLinks(
            sourceNoteId: note.id,
            document: note.document,
            knownNotes: allNotes
        )
        try database.inTransaction { conn in
            try Self.replaceOutgoingLinks(links, for: note.id, on: conn)
        }
    }

    // MARK: - Attachments

    public func fetchAttachments(for noteId: UUID) throws -> [Attachment] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT id, note_id, kind, filename, mime_type, ut_type_identifier, byte_size, relative_path, ocr_text, created_at
                FROM attachments WHERE note_id = ? ORDER BY created_at ASC;
                """,
                params: [.uuid(noteId)],
                map: Self.mapAttachment
            )
        }
    }

    public func fetchAllAttachments() throws -> [Attachment] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT id, note_id, kind, filename, mime_type, ut_type_identifier, byte_size, relative_path, ocr_text, created_at
                FROM attachments ORDER BY created_at DESC;
                """,
                map: Self.mapAttachment
            )
        }
    }

    public func saveAttachment(_ attachment: Attachment) throws {
        try database.inTransaction { conn in
            let isLocked = try conn.scalarInt(
                "SELECT COALESCE(is_locked, 0) FROM notes WHERE id = ?;",
                params: [.uuid(attachment.noteId)]
            ) != 0
            let persistedOCR: String? = isLocked ? nil : attachment.ocrText

            try conn.run(
                """
                INSERT INTO attachments (id, note_id, kind, filename, mime_type, ut_type_identifier, byte_size, relative_path, ocr_text, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    kind = excluded.kind,
                    filename = excluded.filename,
                    mime_type = excluded.mime_type,
                    ut_type_identifier = excluded.ut_type_identifier,
                    byte_size = excluded.byte_size,
                    relative_path = excluded.relative_path,
                    ocr_text = excluded.ocr_text;
                """,
                params: [
                    .uuid(attachment.id),
                    .uuid(attachment.noteId),
                    .text(attachment.kind.rawValue),
                    .text(attachment.filename),
                    .text(attachment.mimeType),
                    .optionalText(attachment.utTypeIdentifier),
                    .int(attachment.byteSize),
                    .text(attachment.relativePath),
                    .optionalText(persistedOCR),
                    .date(attachment.createdAt)
                ]
            )
            try conn.run(
                "UPDATE notes SET has_attachments = 1 WHERE id = ? AND is_locked = 0;",
                params: [.uuid(attachment.noteId)]
            )
        }
    }

    public func updateAttachmentOCR(id attachmentId: UUID, ocrText: String) throws {
        try database.inTransaction { conn in
            let changed = try conn.run(
                """
                UPDATE attachments
                SET ocr_text = ?
                WHERE id = ?
                  AND EXISTS (SELECT 1 FROM notes WHERE id = attachments.note_id AND is_locked = 0);
                """,
                params: [.text(ocrText), .uuid(attachmentId)]
            )
            guard changed > 0 else { return }

            guard let noteId = try conn.queryOne(
                "SELECT note_id FROM attachments WHERE id = ?;",
                params: [.uuid(attachmentId)],
                map: { try $0.uuid(0) }
            ),
                  let note = try conn.queryOne(
                      Self.selectNotesSQL + " WHERE id = ?;",
                      params: [.uuid(noteId)],
                      map: Self.mapNote
                  ),
                  !note.isLocked,
                  !note.isDeleted else {
                return
            }

            let ocrPieces = try conn.query(
                "SELECT ocr_text FROM attachments WHERE note_id = ? AND ocr_text IS NOT NULL ORDER BY created_at ASC;",
                params: [.uuid(noteId)]
            ) { $0.string(0) }
            try Self.syncFTS(on: conn, note: note, ocrText: ocrPieces.joined(separator: "\n"))
        }
    }

    public func deleteAttachment(id: UUID) throws {
        let attachment = try database.perform { conn in
            try conn.queryOne(
                """
                SELECT id, note_id, kind, filename, mime_type, ut_type_identifier, byte_size, relative_path, ocr_text, created_at
                FROM attachments WHERE id = ?;
                """,
                params: [.uuid(id)],
                map: Self.mapAttachment
            )
        }
        guard let attachment else { return }

        try database.inTransaction { conn in
            try conn.run("DELETE FROM attachments WHERE id = ?;", params: [.uuid(id)])

            if let owningNote = try conn.queryOne(
                Self.selectNotesSQL + " WHERE id = ?;",
                params: [.uuid(attachment.noteId)],
                map: Self.mapNote
            ) {
                let remainingAttachments = try conn.query(
                    """
                    SELECT id, note_id, kind, filename, mime_type, ut_type_identifier, byte_size, relative_path, ocr_text, created_at
                    FROM attachments WHERE note_id = ? ORDER BY created_at ASC;
                    """,
                    params: [.uuid(attachment.noteId)],
                    map: Self.mapAttachment
                )

                if !owningNote.isLocked {
                    let metrics = LinkAndTagParser.analyze(document: owningNote.document, attachments: remainingAttachments)
                    let nextThumb: UUID?
                    if owningNote.thumbnailAttachmentId == id {
                        nextThumb = metrics.thumbnailAttachmentId
                    } else {
                        nextThumb = owningNote.thumbnailAttachmentId
                    }
                    try conn.run(
                        "UPDATE notes SET has_attachments = ?, thumbnail_attachment_id = ? WHERE id = ?;",
                        params: [.bool(metrics.hasAttachments), .optionalUUID(nextThumb), .uuid(attachment.noteId)]
                    )
                    let combinedOCR = remainingAttachments.compactMap(\.ocrText).joined(separator: "\n")
                    try Self.syncFTS(on: conn, note: owningNote, ocrText: combinedOCR)
                }
            }
        }
        try attachmentStore.deleteAttachmentFile(attachment)
    }

    // MARK: - Versions

    public func fetchVersions(for noteId: UUID) throws -> [NoteVersion] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT id, note_id, title, document_json, plain_text, reason, created_at
                FROM note_versions WHERE note_id = ? ORDER BY created_at DESC;
                """,
                params: [.uuid(noteId)],
                map: Self.mapVersion
            )
        }
    }

    @discardableResult
    public func createVersionSnapshot(for noteId: UUID, reason: String = "Manual Snapshot") throws -> NoteVersion {
        guard let note = try fetchNote(id: noteId) else {
            throw RepositoryError.noteNotFound(noteId)
        }
        if note.isLocked {
            throw RepositoryError.invalidOperation("Unlock note before saving version history snapshot.")
        }
        let docData = try Self.makeEncoder().encode(note.document)
        let version = NoteVersion(
            id: UUID(),
            noteId: noteId,
            title: note.title,
            documentJSON: docData,
            plainText: note.plainText,
            reason: reason,
            createdAt: Date()
        )
        try database.perform { conn in
            try conn.run(
                """
                INSERT INTO note_versions (id, note_id, title, document_json, plain_text, reason, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .uuid(version.id),
                    .uuid(version.noteId),
                    .text(version.title),
                    .blob(version.documentJSON),
                    .text(version.plainText),
                    .text(version.reason),
                    .date(version.createdAt)
                ]
            )
        }
        return version
    }

    @discardableResult
    public func restoreVersion(_ version: NoteVersion) throws -> Note {
        guard var current = try fetchNote(id: version.noteId) else {
            throw RepositoryError.noteNotFound(version.noteId)
        }
        if current.isLocked {
            throw RepositoryError.invalidOperation("Cannot restore version history on a locked note.")
        }
        _ = try? createVersionSnapshot(for: current.id, reason: "Before Restore")
        let restoredDocument = try Self.makeDecoder().decode(NoteDocument.self, from: version.documentJSON)
        current.document = restoredDocument
        return try saveNote(current)
    }

    // MARK: - Templates

    public func fetchAllTemplates() throws -> [NoteTemplate] {
        try ensureBuiltInTemplatesSeeded()
        return try database.perform { conn in
            let decoder = Self.makeDecoder()
            return try conn.query(
                "SELECT id, name, icon, description, document_json, is_built_in FROM templates ORDER BY is_built_in DESC, name ASC;"
            ) { row in
                let docData = row.blob(4) ?? Data()
                let doc = (try? decoder.decode(NoteDocument.self, from: docData)) ?? .empty()
                return NoteTemplate(
                    id: try row.uuid(0),
                    name: row.string(1),
                    icon: row.string(2),
                    description: row.string(3),
                    document: doc,
                    isBuiltIn: row.bool(5)
                )
            }
        }
    }

    public func saveTemplate(_ template: NoteTemplate) throws {
        let docData = try Self.makeEncoder().encode(template.document)
        try database.perform { conn in
            try conn.run(
                """
                INSERT INTO templates (id, name, icon, description, document_json, is_built_in)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    icon = excluded.icon,
                    description = excluded.description,
                    document_json = excluded.document_json,
                    is_built_in = excluded.is_built_in;
                """,
                params: [
                    .uuid(template.id),
                    .text(template.name),
                    .text(template.icon),
                    .text(template.description),
                    .blob(docData),
                    .bool(template.isBuiltIn)
                ]
            )
        }
    }

    public func deleteTemplate(id: UUID) throws {
        try database.perform { conn in
            try conn.run("DELETE FROM templates WHERE id = ? AND is_built_in = 0;", params: [.uuid(id)])
        }
    }

    @discardableResult
    public func createNote(fromTemplate template: NoteTemplate, inFolder folderId: UUID? = nil) throws -> Note {
        try createNote(inFolder: folderId, title: template.name, document: template.document)
    }

    // MARK: - Task Categories & In-Page Task Index

    /// Rebuilds the `note_tasks_index` entries for a single note inside a transaction.
    public func syncNoteTasksIndex(
        noteId: UUID,
        document: NoteDocument?,
        isDeleted: Bool,
        isLocked: Bool
    ) throws {
        try database.inTransaction { conn in
            try Self.syncNoteTasksIndexOnConnection(
                conn,
                noteId: noteId,
                document: document,
                isDeleted: isDeleted,
                isLocked: isLocked
            )
        }
    }

    internal static func syncNoteTasksIndexOnConnection(
        _ conn: DatabaseConnection,
        noteId: UUID,
        document: NoteDocument?,
        isDeleted: Bool,
        isLocked: Bool
    ) throws {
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
                    if validCategoryIds == nil {
                        let existingIds: [UUID] = try conn.query("SELECT id FROM task_categories;") { try $0.uuid(0) }
                        validCategoryIds = Set(existingIds)
                    }
                    if validCategoryIds?.contains(candidateId) != true {
                        resolvedCategoryId = nil
                    }
                }

                try conn.run(
                    """
                    INSERT OR REPLACE INTO note_tasks_index (
                        note_id, paragraph_id, title, indent_level, is_checked,
                        completed_at, due_date, has_time, priority, is_flagged,
                        category_id, sort_order
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        .uuid(noteId),
                        .uuid(paragraph.id),
                        .text(paragraph.plainText),
                        .int(Int64(paragraph.indentLevel)),
                        .bool(paragraph.isChecked),
                        .optionalDate(meta?.completedAt),
                        .optionalDate(meta?.dueDate),
                        .bool(meta?.hasTime ?? false),
                        .int(Int64((meta?.priority ?? .none).rawValue)),
                        .bool(meta?.isFlagged ?? false),
                        .optionalUUID(resolvedCategoryId),
                        .int(Int64(sortOrder))
                    ]
                )
                sortOrder += 1
            }
        }
    }

    public func fetchTaskCategories() throws -> [TaskCategory] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT id, name, icon, color_hex, sort_order, created_at, updated_at
                FROM task_categories
                ORDER BY sort_order ASC, created_at ASC;
                """,
                map: Self.mapTaskCategory
            )
        }
    }

    @discardableResult
    public func createTaskCategory(
        name: String,
        icon: String = "folder.badge.gearshape",
        colorHex: String = "#007AFF"
    ) throws -> TaskCategory {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        return try database.inTransaction { conn in
            let nextOrder = try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM task_categories;")
            let category = TaskCategory(
                id: UUID(),
                name: trimmed.isEmpty ? "Category" : trimmed,
                icon: icon.isEmpty ? "folder.badge.gearshape" : icon,
                colorHex: colorHex.isEmpty ? "#007AFF" : colorHex,
                sortOrder: nextOrder,
                createdAt: now,
                updatedAt: now
            )
            try Self.upsertTaskCategory(category, on: conn)
            return category
        }
    }

    public func updateTaskCategory(_ category: TaskCategory) throws {
        var updated = category
        let trimmed = updated.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            updated.name = trimmed
        }
        updated.updatedAt = Date()
        try database.inTransaction { conn in
            try Self.upsertTaskCategory(updated, on: conn)
        }
    }

    public func reorderTaskCategories(_ orderedIds: [UUID]) throws {
        let now = Date()
        try database.inTransaction { conn in
            let existingIds: [UUID] = try conn.query(
                "SELECT id FROM task_categories ORDER BY sort_order ASC, created_at ASC;"
            ) { try $0.uuid(0) }
            let existingSet = Set(existingIds)
            var seen = Set<UUID>()
            var finalOrder: [UUID] = []
            for id in orderedIds where existingSet.contains(id) && seen.insert(id).inserted {
                finalOrder.append(id)
            }
            for id in existingIds where seen.insert(id).inserted {
                finalOrder.append(id)
            }
            for (index, id) in finalOrder.enumerated() {
                try conn.run(
                    "UPDATE task_categories SET sort_order = ?, updated_at = ? WHERE id = ?;",
                    params: [.int(Int64(index)), .date(now), .uuid(id)]
                )
            }
        }
    }

    public func deleteTaskCategory(id: UUID) throws {
        let encoder = Self.makeEncoder()
        let decoder = Self.makeDecoder()

        try database.inTransaction { conn in
            // Clear categoryId from unlocked notes' documents that reference this category.
            let candidateNotes: [(noteId: UUID, docBlob: Data?)] = try conn.query(
                "SELECT id, document_json FROM notes WHERE is_locked = 0 AND document_json IS NOT NULL;"
            ) { (try $0.uuid(0), $0.blob(1)) }

            for entry in candidateNotes {
                guard let blob = entry.docBlob,
                      var doc = try? decoder.decode(NoteDocument.self, from: blob) else {
                    continue
                }
                var modified = false
                for segIdx in doc.segments.indices {
                    if case .richText(let segId, var paragraphs) = doc.segments[segIdx] {
                        var segChanged = false
                        for pIdx in paragraphs.indices {
                            if paragraphs[pIdx].taskMeta?.categoryId == id {
                                paragraphs[pIdx].taskMeta?.categoryId = nil
                                segChanged = true
                            }
                        }
                        if segChanged {
                            doc.segments[segIdx] = .richText(id: segId, paragraphs: paragraphs)
                            modified = true
                        }
                    }
                }
                if modified {
                    let encoded = try encoder.encode(doc)
                    try conn.run(
                        "UPDATE notes SET document_json = ? WHERE id = ?;",
                        params: [.blob(encoded), .uuid(entry.noteId)]
                    )
                }
            }

            // ON DELETE SET NULL automatically clears note_tasks_index.category_id.
            try conn.run("DELETE FROM task_categories WHERE id = ?;", params: [.uuid(id)])
        }
    }

    public func fetchIndexedTasks(
        categoryId: UUID? = nil,
        folderId: UUID? = nil,
        includeCompleted: Bool = true
    ) throws -> [IndexedNoteTask] {
        try database.perform { conn in
            var conditions: [String] = ["n.is_deleted = 0", "n.is_locked = 0"]
            var params: [SQLiteValue] = []
            if let categoryId {
                conditions.append("t.category_id = ?")
                params.append(.uuid(categoryId))
            }
            if let folderId {
                conditions.append("n.folder_id = ?")
                params.append(.uuid(folderId))
            }
            if !includeCompleted {
                conditions.append("t.is_checked = 0")
            }

            let sql = """
            SELECT t.note_id, n.folder_id, n.title, t.paragraph_id, t.title,
                   t.indent_level, t.is_checked, t.completed_at, t.due_date,
                   t.has_time, t.priority, t.is_flagged, t.category_id, t.sort_order
            FROM note_tasks_index t
            INNER JOIN notes n ON n.id = t.note_id
            WHERE \(conditions.joined(separator: " AND "))
            ORDER BY t.is_checked ASC,
                     CASE WHEN t.due_date IS NULL THEN 1 ELSE 0 END ASC,
                     t.due_date ASC,
                     t.priority DESC,
                     n.is_pinned DESC,
                     n.updated_at DESC,
                     t.sort_order ASC;
            """
            return try conn.query(sql, params: params) { row in
                IndexedNoteTask(
                    noteId: try row.uuid(0),
                    folderId: row.optionalUUID(1),
                    noteTitle: row.string(2),
                    paragraphId: try row.uuid(3),
                    title: row.string(4),
                    indentLevel: row.int(5),
                    isChecked: row.bool(6),
                    completedAt: row.optionalDate(7),
                    dueDate: row.optionalDate(8),
                    hasTime: row.bool(9),
                    priority: TaskPriority(rawValue: row.int(10)) ?? .none,
                    isFlagged: row.bool(11),
                    categoryId: row.optionalUUID(12),
                    sortOrder: row.int(13)
                )
            }
        }
    }

    internal static func upsertTaskCategory(_ category: TaskCategory, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO task_categories (id, name, icon, color_hex, sort_order, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                icon = excluded.icon,
                color_hex = excluded.color_hex,
                sort_order = excluded.sort_order,
                updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(category.id),
                .text(category.name),
                .text(category.icon),
                .text(category.colorHex),
                .int(Int64(category.sortOrder)),
                .date(category.createdAt),
                .date(category.updatedAt)
            ]
        )
    }

    private static func mapTaskCategory(_ row: SQLiteRow) throws -> TaskCategory {
        TaskCategory(
            id: try row.uuid(0),
            name: row.string(1),
            icon: row.string(2),
            colorHex: row.string(3),
            sortOrder: row.int(4),
            createdAt: row.date(5),
            updatedAt: row.date(6)
        )
    }

    // MARK: - Settings

    public func loadSettings() throws -> AppSettings {
        guard let data = try database.metadataValue(forKey: Self.settingsMetadataKey) else {
            return AppSettings()
        }
        return (try? Self.makeDecoder().decode(AppSettings.self, from: data)) ?? AppSettings()
    }

    public func saveSettings(_ settings: AppSettings) throws {
        let data = try Self.makeEncoder().encode(settings)
        try database.setMetadataValue(data, forKey: Self.settingsMetadataKey)
    }

    // MARK: - Private Helpers

    /// Updates all built-in template rows in `templates` so their first paragraph defaults to `.body`.
    public func refreshBuiltInTemplatesToBodyDefault() throws {
        for template in Self.builtInTemplates() {
            try saveTemplate(template)
        }
    }

    private func ensureBuiltInTemplatesSeeded() throws {
        let count = try database.perform { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM templates WHERE is_built_in = 1;")
        }
        guard count < 6 else { return }
        for template in Self.builtInTemplates() {
            try saveTemplate(template)
        }
    }

    private static func builtInTemplates() -> [NoteTemplate] {
        [
            NoteTemplate(
                id: UUID(uuidString: "A0000000-0000-4000-8000-000000000001")!,
                name: "Meeting Notes",
                icon: "person.2.fill",
                description: "Agenda, attendees, discussion notes, and action items.",
                document: NoteDocument(segments: [
                    .richText(id: UUID(), paragraphs: [
                        RichParagraph(style: .body, runs: [TextRun(text: "Meeting Notes")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Attendees")]),
                        RichParagraph(style: .bulletList, runs: [TextRun(text: "Participant 1")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Agenda & Decisions")]),
                        RichParagraph(style: .body, runs: [TextRun(text: "")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Action Items")]),
                        RichParagraph(style: .checklist, runs: [TextRun(text: "Follow up on next steps")])
                    ])
                ]),
                isBuiltIn: true
            ),
            NoteTemplate(
                id: UUID(uuidString: "A0000000-0000-4000-8000-000000000002")!,
                name: "Daily Journal",
                icon: "sun.max.fill",
                description: "Morning priorities, reflections, and gratitude.",
                document: NoteDocument(segments: [
                    .richText(id: UUID(), paragraphs: [
                        RichParagraph(style: .body, runs: [TextRun(text: "Daily Journal")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Top Priorities")]),
                        RichParagraph(style: .checklist, runs: [TextRun(text: "Most important task today")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Reflections")]),
                        RichParagraph(style: .body, runs: [TextRun(text: "#journal")])
                    ])
                ]),
                isBuiltIn: true
            ),
            NoteTemplate(
                id: UUID(uuidString: "A0000000-0000-4000-8000-000000000003")!,
                name: "Project Brief",
                icon: "doc.richtext.fill",
                description: "Goals, milestones table, risks, and stakeholders.",
                document: NoteDocument(segments: [
                    .richText(id: UUID(), paragraphs: [
                        RichParagraph(style: .body, runs: [TextRun(text: "Project Brief")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Objective")]),
                        RichParagraph(style: .body, runs: [TextRun(text: "Describe the core outcome and scope.")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Milestones")])
                    ]),
                    .table(id: UUID(), data: TableData(rows: [
                        ["Phase", "Owner", "Target"],
                        ["Discovery", "TBD", "Week 1"],
                        ["Launch", "TBD", "Week 4"]
                    ], hasHeaderRow: true))
                ]),
                isBuiltIn: true
            ),
            NoteTemplate(
                id: UUID(uuidString: "A0000000-0000-4000-8000-000000000004")!,
                name: "Cornell Notes",
                icon: "book.closed.fill",
                description: "Cues, detailed lecture notes, and key summary.",
                document: NoteDocument(segments: [
                    .richText(id: UUID(), paragraphs: [
                        RichParagraph(style: .body, runs: [TextRun(text: "Cornell Notes")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Key Questions & Cues")]),
                        RichParagraph(style: .bulletList, runs: [TextRun(text: "Core concept or question")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Detailed Notes")]),
                        RichParagraph(style: .body, runs: [TextRun(text: "")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Summary")]),
                        RichParagraph(style: .blockQuote, runs: [TextRun(text: "Key takeaway in 2-3 sentences.")])
                    ])
                ]),
                isBuiltIn: true
            ),
            NoteTemplate(
                id: UUID(uuidString: "A0000000-0000-4000-8000-000000000005")!,
                name: "Bug Report",
                icon: "ladybug.fill",
                description: "Environment, repro steps, expected vs actual behavior.",
                document: NoteDocument(segments: [
                    .richText(id: UUID(), paragraphs: [
                        RichParagraph(style: .body, runs: [TextRun(text: "Bug Report")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Steps to Reproduce")]),
                        RichParagraph(style: .numberedList, runs: [TextRun(text: "Open Aexus Notes")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Expected vs Actual")]),
                        RichParagraph(style: .body, runs: [TextRun(text: "")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Logs & Stack Trace")]),
                        RichParagraph(style: .monostyled, runs: [TextRun(text: "// Paste diagnostic output here")])
                    ])
                ]),
                isBuiltIn: true
            ),
            NoteTemplate(
                id: UUID(uuidString: "A0000000-0000-4000-8000-000000000006")!,
                name: "Weekly Review",
                icon: "calendar.badge.checkmark",
                description: "Wins, lessons learned, and next week's focus.",
                document: NoteDocument(segments: [
                    .richText(id: UUID(), paragraphs: [
                        RichParagraph(style: .body, runs: [TextRun(text: "Weekly Review")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Highlights & Wins")]),
                        RichParagraph(style: .bulletList, runs: [TextRun(text: "Key milestone achieved")]),
                        RichParagraph(style: .heading, runs: [TextRun(text: "Carry-Over Tasks")]),
                        RichParagraph(style: .checklist, runs: [TextRun(text: "Plan next week's top 3 goals")])
                    ])
                ]),
                isBuiltIn: true
            )
        ]
    }

    private static func replacingTag(_ targetTag: String, with replacement: String?, in document: NoteDocument) -> NoteDocument {
        let escaped = NSRegularExpression.escapedPattern(for: targetTag)
        let pattern = "(?:^|(?<=[\\s(\\[{\"'“‘]))#\(escaped)(?![A-Za-z0-9_\\-/\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}])"
        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let replacementText = replacement.map { "#\($0)" } ?? ""

        var modified = document
        modified.segments = document.segments.map { segment in
            guard case .richText(let segId, let paragraphs) = segment else { return segment }
            let updatedParagraphs = paragraphs.map { paragraph -> RichParagraph in
                var p = paragraph
                p.runs = paragraph.runs.compactMap { run -> TextRun? in
                    var r = run
                    if let tagName = r.tagName, tagName.caseInsensitiveCompare(targetTag) == .orderedSame {
                        r.tagName = replacement
                    }
                    if let regex {
                        let nsText = r.text as NSString
                        var updated = regex.stringByReplacingMatches(
                            in: r.text,
                            options: [],
                            range: NSRange(location: 0, length: nsText.length),
                            withTemplate: NSRegularExpression.escapedTemplate(for: replacementText)
                        )
                        if replacement == nil {
                            updated = updated.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
                        }
                        r.text = updated
                    }
                    return r
                }
                if p.runs.isEmpty {
                    p.runs = [TextRun(text: "")]
                }
                return p
            }
            return .richText(id: segId, paragraphs: updatedParagraphs)
        }
        return modified
    }

    private static func insertFolder(_ folder: Folder, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO folders (id, name, parent_id, icon, color_hex, sort_order, sort_preference, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            params: [
                .uuid(folder.id),
                .text(folder.name),
                .optionalUUID(folder.parentId),
                .text(folder.icon),
                .optionalText(folder.colorHex),
                .int(Int64(folder.sortOrder)),
                .optionalText(folder.sortPreference?.rawValue),
                .date(folder.createdAt),
                .date(folder.updatedAt)
            ]
        )
    }

    private static func validateNoFolderCycle(folderId: UUID, proposedParentId: UUID, on conn: DatabaseConnection) throws {
        if folderId == proposedParentId {
            throw RepositoryError.folderCycleDetected
        }
        var current: UUID? = proposedParentId
        var visited = Set<UUID>([folderId])
        while let candidate = current {
            if !visited.insert(candidate).inserted {
                throw RepositoryError.folderCycleDetected
            }
            let parent = try conn.queryOne(
                "SELECT parent_id FROM folders WHERE id = ?;",
                params: [.uuid(candidate)]
            ) { $0.optionalUUID(0) }
            guard let parent else {
                // Verify the starting proposedParentId exists at least once.
                if candidate == proposedParentId {
                    let exists = try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(proposedParentId)]) > 0
                    if !exists {
                        throw RepositoryError.folderNotFound(proposedParentId)
                    }
                }
                break
            }
            current = parent
        }
    }

    private static func syncFTS(on conn: DatabaseConnection, note: Note, ocrText: String) throws {
        try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(note.id)])
        guard !note.isLocked && !note.isDeleted else { return }
        let tagsText = note.tags.joined(separator: " ")
        try conn.run(
            "INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES (?, ?, ?, ?, ?);",
            params: [
                .uuid(note.id),
                .text(note.title),
                .text(note.plainText),
                .text(tagsText),
                .text(ocrText)
            ]
        )
    }

    private static func replaceOutgoingLinks(_ links: [NoteLink], for sourceNoteId: UUID, on conn: DatabaseConnection) throws {
        try conn.run("DELETE FROM note_links WHERE source_note_id = ?;", params: [.uuid(sourceNoteId)])
        for link in links {
            let targetExists = try conn.scalarInt("SELECT COUNT(*) FROM notes WHERE id = ?;", params: [.uuid(link.targetNoteId)]) > 0
            guard targetExists else { continue }
            try conn.run(
                """
                INSERT INTO note_links (source_note_id, target_note_id, target_title, context_snippet)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(source_note_id, target_note_id) DO UPDATE SET
                    target_title = excluded.target_title,
                    context_snippet = excluded.context_snippet;
                """,
                params: [
                    .uuid(link.sourceNoteId),
                    .uuid(link.targetNoteId),
                    .text(link.targetTitle),
                    .text(link.contextSnippet)
                ]
            )
        }
    }

    // MARK: - SQL Mappers

    private static let selectNotesSQL = """
    SELECT id, folder_id, title, snippet, document_json, plain_text,
           is_pinned, is_locked, is_quick_note, is_deleted, deleted_at,
           created_at, updated_at, tags_json,
           has_checklist, has_attachments, has_tables, has_sketches,
           has_links, has_math, word_count, character_count, thumbnail_attachment_id,
           sort_order
    FROM notes
    """

    private static func mapFolder(_ row: SQLiteRow) throws -> Folder {
        Folder(
            id: try row.uuid(0),
            name: row.string(1),
            parentId: row.optionalUUID(2),
            icon: row.string(3),
            colorHex: row.optionalString(4),
            sortOrder: row.int(5),
            sortPreference: row.optionalString(6).flatMap(NoteSortOption.init(rawValue:)),
            createdAt: row.date(7),
            updatedAt: row.date(8)
        )
    }

    private static func mapNote(_ row: SQLiteRow) throws -> Note {
        let isLocked = row.bool(7)
        let decoder = makeDecoder()
        let doc: NoteDocument
        if isLocked {
            doc = NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: [])
        } else if let blob = row.blob(4), let decoded = try? decoder.decode(NoteDocument.self, from: blob) {
            doc = decoded
        } else {
            doc = .empty()
        }

        let tagsData = Data(row.string(13).utf8)
        let tags = isLocked ? [] : ((try? decoder.decode([String].self, from: tagsData)) ?? [])

        return Note(
            id: try row.uuid(0),
            folderId: try row.uuid(1),
            title: row.string(2),
            snippet: isLocked ? "" : row.string(3),
            document: doc,
            plainText: isLocked ? "" : row.string(5),
            isPinned: row.bool(6),
            isLocked: isLocked,
            isQuickNote: row.bool(8),
            isDeleted: row.bool(9),
            deletedAt: row.optionalDate(10),
            createdAt: row.date(11),
            updatedAt: row.date(12),
            tags: tags,
            hasChecklist: row.bool(14),
            hasAttachments: row.bool(15),
            hasTables: row.bool(16),
            hasSketches: row.bool(17),
            hasLinks: row.bool(18),
            hasMath: row.bool(19),
            wordCount: row.int(20),
            characterCount: row.int(21),
            thumbnailAttachmentId: row.optionalUUID(22),
            sortOrder: row.int(23)
        )
    }

    private static func mapAttachment(_ row: SQLiteRow) throws -> Attachment {
        Attachment(
            id: try row.uuid(0),
            noteId: try row.uuid(1),
            kind: AttachmentKind(rawValue: row.string(2)) ?? .file,
            filename: row.string(3),
            mimeType: row.string(4),
            utTypeIdentifier: row.optionalString(5),
            byteSize: row.int64(6),
            relativePath: row.string(7),
            ocrText: row.optionalString(8),
            createdAt: row.date(9)
        )
    }

    private static func mapNoteLink(_ row: SQLiteRow) throws -> NoteLink {
        NoteLink(
            sourceNoteId: try row.uuid(0),
            targetNoteId: try row.uuid(1),
            targetTitle: row.string(2),
            contextSnippet: row.string(3)
        )
    }

    private static func mapVersion(_ row: SQLiteRow) throws -> NoteVersion {
        NoteVersion(
            id: try row.uuid(0),
            noteId: try row.uuid(1),
            title: row.string(2),
            documentJSON: row.blob(3) ?? Data(),
            plainText: row.string(4),
            reason: row.string(5),
            createdAt: row.date(6)
        )
    }
}
