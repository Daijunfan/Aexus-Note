import Foundation

/// Serializable snapshot of a note including encrypted payload for locked notes.
public struct BackupNoteRecord: Codable, Sendable {
    public var note: Note, encryptedPayload: Data?, salt: Data?
}

/// Complete portable archive manifest written inside `.aexusbackup`.
public struct BackupManifest: Codable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int, exportedAt: Date, folders: [Folder], notes: [BackupNoteRecord]
    public var smartFolders: [SmartFolder], attachments: [Attachment], links: [NoteLink], versions: [NoteVersion]
    public var templates: [NoteTemplate], settings: AppSettings
    public var masterPasswordSalt: Data?, masterPasswordVerifier: Data?, masterPasswordHint: String?
    public var workspaceDatabases: [WorkspaceDatabase]?, workspaceItems: [WorkspaceItem]?
    public var drawioDiagrams: [DrawioDiagram]?, drawioNodeBindings: [DrawioNodeBinding]?
    public var taskCategories: [TaskCategory]?, blockPages: [BlockPage]?, pageTreePlacements: [PageTreePlacement]?
    public var databaseAdvancedConfigs: [UUID: DatabaseAdvancedConfig]?, databaseParentPageIds: [UUID: UUID]?
    public var mindMapDocuments: [MindMapDocument]?, entityCrossLinks: [EntityCrossLink]?

    public init(
        schemaVersion: Int = BackupManifest.currentSchemaVersion, exportedAt: Date,
        folders: [Folder], notes: [BackupNoteRecord], smartFolders: [SmartFolder],
        attachments: [Attachment], links: [NoteLink], versions: [NoteVersion],
        templates: [NoteTemplate], settings: AppSettings,
        masterPasswordSalt: Data? = nil, masterPasswordVerifier: Data? = nil, masterPasswordHint: String? = nil,
        workspaceDatabases: [WorkspaceDatabase]? = nil, workspaceItems: [WorkspaceItem]? = nil,
        drawioDiagrams: [DrawioDiagram]? = nil, drawioNodeBindings: [DrawioNodeBinding]? = nil,
        taskCategories: [TaskCategory]? = nil, blockPages: [BlockPage]? = nil,
        pageTreePlacements: [PageTreePlacement]? = nil,
        databaseAdvancedConfigs: [UUID: DatabaseAdvancedConfig]? = nil,
        databaseParentPageIds: [UUID: UUID]? = nil,
        mindMapDocuments: [MindMapDocument]? = nil, entityCrossLinks: [EntityCrossLink]? = nil
    ) {
        self.schemaVersion = schemaVersion; self.exportedAt = exportedAt; self.folders = folders; self.notes = notes
        self.smartFolders = smartFolders; self.attachments = attachments; self.links = links; self.versions = versions
        self.templates = templates; self.settings = settings
        self.masterPasswordSalt = masterPasswordSalt; self.masterPasswordVerifier = masterPasswordVerifier
        self.masterPasswordHint = masterPasswordHint; self.workspaceDatabases = workspaceDatabases
        self.workspaceItems = workspaceItems; self.drawioDiagrams = drawioDiagrams
        self.drawioNodeBindings = drawioNodeBindings; self.taskCategories = taskCategories
        self.blockPages = blockPages; self.pageTreePlacements = pageTreePlacements
        self.databaseAdvancedConfigs = databaseAdvancedConfigs; self.databaseParentPageIds = databaseParentPageIds
        self.mindMapDocuments = mindMapDocuments; self.entityCrossLinks = entityCrossLinks
    }
}

/// Exports and restores complete `.aexusbackup` directory bundles.
public final class BackupManager: Sendable {
    public static let currentSchemaVersion = BackupManifest.currentSchemaVersion
    public init() {}

    /// Exports the full database state and attachment files into a `.aexusbackup` bundle at `destinationURL`.
    @discardableResult
    public func exportBackup(from repository: NoteRepository, to destinationURL: URL) throws -> URL {
        let fm = FileManager.default
        let bundleURL = destinationURL.pathExtension == "aexusbackup"
            ? destinationURL : destinationURL.appendingPathComponent("AexusNotes.aexusbackup", isDirectory: true)
        if fm.fileExists(atPath: bundleURL.path) { try fm.removeItem(at: bundleURL) }
        try fm.createDirectory(at: bundleURL, withIntermediateDirectories: true)

        let folders = try repository.fetchAllFolders(), notes = try repository.fetchAllNotes(includeDeleted: true)
        let smartFolders = try repository.fetchAllSmartFolders(), attachments = try repository.fetchAllAttachments()
        let links = try repository.fetchAllLinks(), templates = try repository.fetchAllTemplates()
        let settings = try repository.loadSettings()
        let masterSalt = try repository.database.metadataValue(forKey: NoteCryptoService.MetadataKey.salt)
        let masterVerifier = try repository.database.metadataValue(forKey: NoteCryptoService.MetadataKey.verifier)
        let masterHint = try repository.database.metadataValue(forKey: NoteCryptoService.MetadataKey.hint).flatMap { String(data: $0, encoding: .utf8) }

        let versions: [NoteVersion] = try repository.database.perform { conn in
            try conn.query("SELECT v.id, v.note_id, v.title, v.document_json, v.plain_text, v.reason, v.created_at FROM note_versions v INNER JOIN notes n ON n.id = v.note_id AND n.is_locked = 0 ORDER BY v.created_at DESC;") { row in
                NoteVersion(id: try row.uuid(0), noteId: try row.uuid(1), title: row.string(2), documentJSON: row.blob(3) ?? Data(), plainText: row.string(4), reason: row.string(5), createdAt: row.date(6))
            }
        }
        let cryptoByNoteId: [UUID: (Data?, Data?)] = try repository.database.perform { conn in
            let rows: [(UUID, Data?, Data?)] = try conn.query("SELECT id, encrypted_payload, salt FROM notes WHERE encrypted_payload IS NOT NULL OR salt IS NOT NULL;") { (try $0.uuid(0), $0.blob(1), $0.blob(2)) }
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.0, ($0.1, $0.2)) })
        }
        let noteRecords = notes.map { let c = cryptoByNoteId[$0.id] ?? (nil, nil); return BackupNoteRecord(note: $0, encryptedPayload: c.0, salt: c.1) }

        let wsRepo = WorkspaceRepository(database: repository.database)
        let workspaceDatabases = try wsRepo.fetchDatabases(), workspaceItems = try wsRepo.fetchAllItems()
        let drawioRepo = DrawioRepository(database: repository.database)
        let drawioDiagrams = try drawioRepo.fetchAllDiagrams(), drawioNodeBindings = try drawioRepo.fetchAllBindings()
        let taskCategories = try repository.fetchTaskCategories()
        let blockPages = (try? BlockPageRepository(database: repository.database).fetchAllPages(includeDeleted: true, includeTemplates: true, includeSyncedSources: true)) ?? []
        let databaseAdvancedConfigs = (try? wsRepo.fetchAllAdvancedConfigs()) ?? [:]
        var databaseParentPageIds: [UUID: UUID] = [:]
        for db in workspaceDatabases { if let pid = try? wsRepo.parentPageId(forDatabase: db.id) { databaseParentPageIds[db.id] = pid } }

        let manifest = BackupManifest(
            schemaVersion: Self.currentSchemaVersion, exportedAt: Date(),
            folders: folders, notes: noteRecords, smartFolders: smartFolders, attachments: attachments,
            links: links, versions: versions, templates: templates, settings: settings,
            masterPasswordSalt: masterSalt, masterPasswordVerifier: masterVerifier, masterPasswordHint: masterHint,
            workspaceDatabases: workspaceDatabases, workspaceItems: workspaceItems,
            drawioDiagrams: drawioDiagrams, drawioNodeBindings: drawioNodeBindings, taskCategories: taskCategories,
            blockPages: blockPages, pageTreePlacements: try PageTreeRepository(notes: repository).fetchPlacements(),
            databaseAdvancedConfigs: databaseAdvancedConfigs, databaseParentPageIds: databaseParentPageIds,
            mindMapDocuments: (try? MindMapRepository(database: repository.database).fetchAllDocuments()) ?? [],
            entityCrossLinks: (try? CrossLinkRepository(database: repository.database).fetchAllLinks()) ?? []
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(manifest).write(to: bundleURL.appendingPathComponent("manifest.json"), options: .atomic)

        let attachmentsSource = repository.attachmentStore.attachmentsRootURL
        if fm.fileExists(atPath: attachmentsSource.path) {
            try fm.copyItem(at: attachmentsSource, to: bundleURL.appendingPathComponent("Attachments", isDirectory: true))
        }
        return bundleURL
    }

    /// Restores a `.aexusbackup` bundle atomically into the target `NoteRepository`.
    public func restoreBackup(from bundleURL: URL, into repository: NoteRepository) throws {
        let fm = FileManager.default
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        let manifest = try decoder.decode(BackupManifest.self, from: Data(contentsOf: bundleURL.appendingPathComponent("manifest.json")))

        // 1. Validate every attachment relativePath before touching disk or DB.
        for attachment in manifest.attachments + manifest.templates.flatMap({ $0.attachments ?? [] }) {
            _ = try repository.attachmentStore.validatedFileURL(relativePath: attachment.relativePath)
        }

        // 2. Stage Attachments directory without changing the target library.
        let sourceAttachments = bundleURL.appendingPathComponent("Attachments", isDirectory: true)
        let hasSourceAttachments = fm.fileExists(atPath: sourceAttachments.path)
        let stagingRoot = repository.attachmentStore.baseURL.appendingPathComponent(".restore-staging-\(UUID().uuidString)", isDirectory: true)
        let stagedAttachments = stagingRoot.appendingPathComponent("Attachments", isDirectory: true)
        defer { if fm.fileExists(atPath: stagingRoot.path) { try? fm.removeItem(at: stagingRoot) } }
        if hasSourceAttachments {
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            try fm.copyItem(at: sourceAttachments, to: stagedAttachments)
            try validateNoEscapingSymlinks(in: stagedAttachments)
        }

        // 3. Pre-compute note payloads, derived metrics, and outgoing links outside the transaction.
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        let attachmentsByNote = Dictionary(grouping: manifest.attachments, by: \.noteId)
        let unlockedActiveTargets: [(id: UUID, title: String)] = manifest.notes.compactMap { rec in
            guard !rec.note.isLocked && !rec.note.isDeleted else { return nil }
            return (rec.note.id, LinkAndTagParser.analyze(document: rec.note.document).title)
        }
        let lockedNoteIds = Set(manifest.notes.filter(\.note.isLocked).map(\.note.id))

        struct PreparedNoteRow {
            var note: Note, docData: Data?, tagsJSON: String, encryptedPayload: Data?, salt: Data?, combinedOCR: String, outgoingLinks: [NoteLink]
        }

        let preparedNotes: [PreparedNoteRow] = try manifest.notes.map { record in
            var note = record.note
            if note.isLocked {
                return PreparedNoteRow(note: note, docData: nil, tagsJSON: "[]", encryptedPayload: record.encryptedPayload, salt: record.salt, combinedOCR: "", outgoingLinks: [])
            }
            let noteAttachments = attachmentsByNote[note.id] ?? []
            let m = LinkAndTagParser.analyze(document: note.document, attachments: noteAttachments)
            note.title = m.title; note.snippet = m.snippet; note.plainText = m.plainText; note.tags = m.tags
            note.hasChecklist = m.hasChecklist; note.hasAttachments = m.hasAttachments; note.hasTables = m.hasTables
            note.hasSketches = m.hasSketches; note.hasLinks = m.hasLinks; note.hasMath = m.hasMath
            note.wordCount = m.wordCount; note.characterCount = m.characterCount
            if note.thumbnailAttachmentId == nil { note.thumbnailAttachmentId = m.thumbnailAttachmentId }

            let docData = try encoder.encode(note.document)
            let tagsJSON = String(data: try encoder.encode(note.tags), encoding: .utf8) ?? "[]"
            let combinedOCR = noteAttachments.compactMap(\.ocrText).joined(separator: "\n")
            let links = note.isDeleted ? [] : LinkAndTagParser.extractLinks(sourceNoteId: note.id, document: note.document, noteTargets: unlockedActiveTargets)
            return PreparedNoteRow(note: note, docData: docData, tagsJSON: tagsJSON, encryptedPayload: nil, salt: nil, combinedOCR: combinedOCR, outgoingLinks: links)
        }

        let settingsData = try encoder.encode(manifest.settings)
        let smartFolderPayloads: [(SmartFolder, String)] = try manifest.smartFolders.map { ($0, String(data: try encoder.encode($0.rules), encoding: .utf8) ?? "[]") }
        let customTemplatePayloads: [(NoteTemplate, Data)] = try manifest.templates.filter { !$0.isBuiltIn }.map { ($0, try NoteRepository.encodeTemplateContent($0)) }

        // 4. Perform the entire DB restore inside ONE atomic transaction.
        try repository.database.inTransaction { conn in
            for table in [
                "entity_cross_links", "mindmap_documents", "block_pages", "note_tasks_index", "task_categories",
                "drawio_node_bindings", "drawio_diagrams", "workspace_items", "workspace_databases",
                "notes_fts", "note_links", "note_versions", "attachments", "notes", "folders", "smart_folders"
            ] { try conn.run("DELETE FROM \(table);") }
            try conn.run("DELETE FROM templates WHERE is_built_in = 0;")
            try conn.run(
                "DELETE FROM metadata WHERE key IN ('default_notes_folder_id', ?, ?, ?);",
                params: [.text(NoteCryptoService.MetadataKey.salt), .text(NoteCryptoService.MetadataKey.verifier), .text(NoteCryptoService.MetadataKey.hint)]
            )

            var remaining = manifest.folders, insertedIds = Set<UUID>()
            while !remaining.isEmpty {
                let batch = remaining.filter { $0.parentId.map(insertedIds.contains) ?? true }
                for f in (batch.isEmpty ? remaining : batch) {
                    try conn.run(
                        "INSERT INTO folders (id, name, parent_id, icon, color_hex, sort_order, sort_preference, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);",
                        params: [.uuid(f.id), .text(f.name), .optionalUUID(f.parentId), .text(f.icon), .optionalText(f.colorHex), .int(Int64(f.sortOrder)), .optionalText(f.sortPreference?.rawValue), .date(f.createdAt), .date(f.updatedAt)]
                    )
                    insertedIds.insert(f.id)
                }
                remaining.removeAll { insertedIds.contains($0.id) }
            }

            let noteCols = "id, folder_id, title, snippet, document_json, plain_text, encrypted_payload, salt, is_pinned, is_locked, is_quick_note, is_deleted, deleted_at, created_at, updated_at, tags_json, has_checklist, has_attachments, has_tables, has_sketches, has_links, has_math, word_count, character_count, thumbnail_attachment_id, sort_order"
            for prepared in preparedNotes {
                let n = prepared.note
                if n.isLocked {
                    try conn.run(
                        "INSERT INTO notes (\(noteCols)) VALUES (?, ?, ?, '', NULL, '', ?, ?, ?, 1, ?, ?, ?, ?, ?, '[]', 0, 0, 0, 0, 0, 0, 0, 0, NULL, ?);",
                        params: [.uuid(n.id), .uuid(n.folderId), .text(n.title), .optionalBlob(prepared.encryptedPayload), .optionalBlob(prepared.salt), .bool(n.isPinned), .bool(n.isQuickNote), .bool(n.isDeleted), .optionalDate(n.deletedAt), .date(n.createdAt), .date(n.updatedAt), .int(Int64(n.sortOrder))]
                    )
                } else {
                    try conn.run(
                        "INSERT INTO notes (\(noteCols)) VALUES (?, ?, ?, ?, ?, ?, NULL, NULL, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);",
                        params: [.uuid(n.id), .uuid(n.folderId), .text(n.title), .text(n.snippet), .optionalBlob(prepared.docData), .text(n.plainText), .bool(n.isPinned), .bool(n.isQuickNote), .bool(n.isDeleted), .optionalDate(n.deletedAt), .date(n.createdAt), .date(n.updatedAt), .text(prepared.tagsJSON), .bool(n.hasChecklist), .bool(n.hasAttachments), .bool(n.hasTables), .bool(n.hasSketches), .bool(n.hasLinks), .bool(n.hasMath), .int(Int64(n.wordCount)), .int(Int64(n.characterCount)), .optionalUUID(n.thumbnailAttachmentId), .int(Int64(n.sortOrder))]
                    )
                    if !n.isDeleted {
                        try conn.run("INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES (?, ?, ?, ?, ?);", params: [.uuid(n.id), .text(n.title), .text(n.plainText), .text(n.tags.joined(separator: " ")), .text(prepared.combinedOCR)])
                    }
                }
            }

            for a in manifest.attachments {
                let ocr = lockedNoteIds.contains(a.noteId) ? nil : a.ocrText
                try conn.run("INSERT INTO attachments (id, note_id, kind, filename, mime_type, ut_type_identifier, byte_size, relative_path, ocr_text, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", params: [.uuid(a.id), .uuid(a.noteId), .text(a.kind.rawValue), .text(a.filename), .text(a.mimeType), .optionalText(a.utTypeIdentifier), .int(a.byteSize), .text(a.relativePath), .optionalText(ocr), .date(a.createdAt)])
            }
            for (sf, rulesJSON) in smartFolderPayloads {
                try conn.run("INSERT INTO smart_folders (id, name, icon, match_mode, rules_json, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);", params: [.uuid(sf.id), .text(sf.name), .text(sf.icon), .text(sf.matchMode.rawValue), .text(rulesJSON), .date(sf.createdAt), .date(sf.updatedAt)])
            }
            for (t, docData) in customTemplatePayloads {
                try conn.run("INSERT OR REPLACE INTO templates (id, name, icon, description, document_json, is_built_in) VALUES (?, ?, ?, ?, ?, 0);", params: [.uuid(t.id), .text(t.name), .text(t.icon), .text(t.description), .blob(docData)])
            }
            for v in manifest.versions where !lockedNoteIds.contains(v.noteId) {
                try conn.run("INSERT OR REPLACE INTO note_versions (id, note_id, title, document_json, plain_text, reason, created_at) VALUES (?, ?, ?, ?, ?, ?, ?);", params: [.uuid(v.id), .uuid(v.noteId), .text(v.title), .blob(v.documentJSON), .text(v.plainText), .text(v.reason), .date(v.createdAt)])
            }
            for prepared in preparedNotes where !prepared.note.isLocked && !prepared.note.isDeleted {
                for l in prepared.outgoingLinks {
                    try conn.run("INSERT OR REPLACE INTO note_links (source_note_id, target_note_id, target_title, context_snippet) VALUES (?, ?, ?, ?);", params: [.uuid(l.sourceNoteId), .uuid(l.targetNoteId), .text(l.targetTitle), .text(l.contextSnippet)])
                }
            }

            func upsertMeta(_ key: String, _ value: Data) throws {
                try conn.run("INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;", params: [.text(key), .blob(value)])
            }
            try upsertMeta("app_settings_json", settingsData)
            if let salt = manifest.masterPasswordSalt, let verifier = manifest.masterPasswordVerifier {
                try upsertMeta(NoteCryptoService.MetadataKey.salt, salt); try upsertMeta(NoteCryptoService.MetadataKey.verifier, verifier)
                if let hint = manifest.masterPasswordHint, !hint.isEmpty { try upsertMeta(NoteCryptoService.MetadataKey.hint, Data(hint.utf8)) }
            }

            for category in manifest.taskCategories ?? [] { try NoteRepository.upsertTaskCategory(category, on: conn) }
            for prepared in preparedNotes where !prepared.note.isLocked && !prepared.note.isDeleted {
                try NoteRepository.syncNoteTasksIndexOnConnection(conn, noteId: prepared.note.id, document: prepared.note.document, isDeleted: false, isLocked: false)
            }
            for var wsDB in manifest.workspaceDatabases ?? [] {
                if let fid = wsDB.folderId, !insertedIds.contains(fid) { wsDB.folderId = nil }
                try WorkspaceRepository.upsertDatabase(wsDB, on: conn)
            }
            for item in manifest.workspaceItems ?? [] { try WorkspaceRepository.upsertItem(item, on: conn) }

            let validNoteIds = Set(preparedNotes.map(\.note.id))
            if let drawioDiagrams = manifest.drawioDiagrams {
                for var diagram in drawioDiagrams {
                    if let fid = diagram.folderId, !insertedIds.contains(fid) { diagram.folderId = nil }
                    try DrawioRepository.upsertDiagram(diagram, on: conn)
                }
                let validDiagramIds = Set(drawioDiagrams.map(\.id))
                for b in manifest.drawioNodeBindings ?? [] where validDiagramIds.contains(b.diagramId) && validNoteIds.contains(b.noteId) {
                    try DrawioRepository.insertBinding(b, on: conn)
                }
            }
        }

        // 4b. Restore Schema v6 Block Pages, DatabaseV2 configs, MindMaps & CrossLinks.
        let restoredFolderIds = Set(manifest.folders.map(\.id)), restoredNoteIds = Set(preparedNotes.map(\.note.id))
        let restoredDBIds = Set((manifest.workspaceDatabases ?? []).map(\.id))
        if let dbConfigs = manifest.databaseAdvancedConfigs, !dbConfigs.isEmpty {
            let wsRepo = WorkspaceRepository(database: repository.database)
            for (dbId, cfg) in dbConfigs where restoredDBIds.contains(dbId) { try? wsRepo.saveAdvancedConfig(cfg, forDatabase: dbId) }
        }

        var insertedPageIds = Set<UUID>()
        if let pages = manifest.blockPages, !pages.isEmpty {
            let pageRepo = BlockPageRepository(database: repository.database); var remainingPages = pages
            while !remainingPages.isEmpty {
                let batch = remainingPages.filter { $0.parentPageId.map(insertedPageIds.contains) ?? true }
                for var pg in (batch.isEmpty ? remainingPages : batch) {
                    if batch.isEmpty { pg.parentPageId = nil }
                    if let fid = pg.folderId, !restoredFolderIds.contains(fid) { pg.folderId = nil }
                    if let nid = pg.linkedNoteId, !restoredNoteIds.contains(nid) { pg.linkedNoteId = nil }
                    _ = try? pageRepo.savePage(pg); insertedPageIds.insert(pg.id)
                }
                remainingPages.removeAll { insertedPageIds.contains($0.id) }
            }
        }
        if let placements = manifest.pageTreePlacements, !placements.isEmpty { try PageTreeRepository(notes: repository).restorePlacements(placements) }
        if let parentPageMap = manifest.databaseParentPageIds, !parentPageMap.isEmpty {
            let wsRepo = WorkspaceRepository(database: repository.database)
            for (dbId, pageId) in parentPageMap where restoredDBIds.contains(dbId) && insertedPageIds.contains(pageId) { try? wsRepo.setParentPageId(pageId, forDatabase: dbId) }
        }
        if let mindMaps = manifest.mindMapDocuments, !mindMaps.isEmpty {
            let mmRepo = MindMapRepository(database: repository.database)
            for var mm in mindMaps {
                if let fid = mm.folderId, !restoredFolderIds.contains(fid) { mm.folderId = nil }
                if let nid = mm.linkedNoteId, !restoredNoteIds.contains(nid) { mm.linkedNoteId = nil }
                mm.linkedStudyDocId = nil; _ = try? mmRepo.saveDocument(mm, preserveUpdatedAt: true)
            }
        }
        if let crossLinks = manifest.entityCrossLinks, !crossLinks.isEmpty {
            let clRepo = CrossLinkRepository(database: repository.database)
            for link in crossLinks { _ = try? clRepo.upsertLink(link) }
            _ = try? clRepo.pruneOrphanedLinks()
        }
        if let salt = manifest.masterPasswordSalt, let verifier = manifest.masterPasswordVerifier {
            let hintData = manifest.masterPasswordHint.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
            repository.cryptoService.syncInMemoryMasterPassword(salt: salt, verifier: verifier, hintData: hintData)
        }

        // 5. Commit succeeded: atomically swap staged Attachments/ into place.
        let destAttachments = repository.attachmentStore.attachmentsRootURL
        let backupOldAttachments = repository.attachmentStore.baseURL.appendingPathComponent(".attachments-old-\(UUID().uuidString)", isDirectory: true)
        try installStagedDirectory(hasSourceAttachments ? stagedAttachments : nil, at: destAttachments, previous: backupOldAttachments)
        AexusRenderCache.shared.invalidatePrefix(directoryURL: destAttachments)
    }

    private func installStagedDirectory(_ staged: URL?, at destination: URL, previous: URL) throws {
        let fm = FileManager.default, hadPrevious = fm.fileExists(atPath: destination.path)
        if hadPrevious { try fm.moveItem(at: destination, to: previous) }
        do {
            if let staged {
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: staged, to: destination)
            }
            if hadPrevious { try? fm.removeItem(at: previous) }
        } catch {
            if hadPrevious && !fm.fileExists(atPath: destination.path) { try? fm.moveItem(at: previous, to: destination) }
            throw error
        }
    }

    private func validateNoEscapingSymlinks(in rootURL: URL) throws {
        let canonicalRoot = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        guard let enumerator = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else { return }
        for case let itemURL as URL in enumerator {
            let resolved = itemURL.resolvingSymlinksInPath()
            if !resolved.path.hasPrefix(rootPrefix) && resolved.path != canonicalRoot.path {
                throw AttachmentStoreError.invalidRelativePath(itemURL.lastPathComponent)
            }
        }
    }
}
