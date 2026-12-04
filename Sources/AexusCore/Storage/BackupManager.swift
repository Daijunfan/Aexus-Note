import Foundation

/// Serializable snapshot of a note including encrypted payload for locked notes.
public struct BackupNoteRecord: Codable, Sendable {
    public var note: Note
    public var encryptedPayload: Data?
    public var salt: Data?
}

/// Complete portable archive manifest written inside `.aexusbackup`.
public struct BackupManifest: Codable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var exportedAt: Date
    public var folders: [Folder]
    public var notes: [BackupNoteRecord]
    public var smartFolders: [SmartFolder]
    public var attachments: [Attachment]
    public var links: [NoteLink]
    public var versions: [NoteVersion]
    public var templates: [NoteTemplate]
    public var settings: AppSettings
    public var masterPasswordSalt: Data?
    public var masterPasswordVerifier: Data?
    public var masterPasswordHint: String?
    public var workspaceDatabases: [WorkspaceDatabase]?
    public var workspaceItems: [WorkspaceItem]?
    public var drawioDiagrams: [DrawioDiagram]?
    public var drawioNodeBindings: [DrawioNodeBinding]?
    public var taskCategories: [TaskCategory]?
    public var studyDocuments: [StudyDocument]?
    public var studyExcerpts: [StudyExcerpt]?
    public var studyInkStrokes: [StudyInkStroke]?
    public var studyFlashcards: [StudyFlashcard]?
    public var studyReviewUndoRecords: [UUID: Data]?
    public var blockPages: [BlockPage]?
    public var pageTreePlacements: [PageTreePlacement]?
    public var databaseAdvancedConfigs: [UUID: DatabaseAdvancedConfig]?
    public var databaseParentPageIds: [UUID: UUID]?
    public var mindMapDocuments: [MindMapDocument]?
    public var entityCrossLinks: [EntityCrossLink]?

    public init(
        schemaVersion: Int = BackupManifest.currentSchemaVersion,
        exportedAt: Date,
        folders: [Folder],
        notes: [BackupNoteRecord],
        smartFolders: [SmartFolder],
        attachments: [Attachment],
        links: [NoteLink],
        versions: [NoteVersion],
        templates: [NoteTemplate],
        settings: AppSettings,
        masterPasswordSalt: Data? = nil,
        masterPasswordVerifier: Data? = nil,
        masterPasswordHint: String? = nil,
        workspaceDatabases: [WorkspaceDatabase]? = nil,
        workspaceItems: [WorkspaceItem]? = nil,
        drawioDiagrams: [DrawioDiagram]? = nil,
        drawioNodeBindings: [DrawioNodeBinding]? = nil,
        taskCategories: [TaskCategory]? = nil,
        studyDocuments: [StudyDocument]? = nil,
        studyExcerpts: [StudyExcerpt]? = nil,
        studyInkStrokes: [StudyInkStroke]? = nil,
        studyFlashcards: [StudyFlashcard]? = nil,
        studyReviewUndoRecords: [UUID: Data]? = nil,
        blockPages: [BlockPage]? = nil,
        pageTreePlacements: [PageTreePlacement]? = nil,
        databaseAdvancedConfigs: [UUID: DatabaseAdvancedConfig]? = nil,
        databaseParentPageIds: [UUID: UUID]? = nil,
        mindMapDocuments: [MindMapDocument]? = nil,
        entityCrossLinks: [EntityCrossLink]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.folders = folders
        self.notes = notes
        self.smartFolders = smartFolders
        self.attachments = attachments
        self.links = links
        self.versions = versions
        self.templates = templates
        self.settings = settings
        self.masterPasswordSalt = masterPasswordSalt
        self.masterPasswordVerifier = masterPasswordVerifier
        self.masterPasswordHint = masterPasswordHint
        self.workspaceDatabases = workspaceDatabases
        self.workspaceItems = workspaceItems
        self.drawioDiagrams = drawioDiagrams
        self.drawioNodeBindings = drawioNodeBindings
        self.taskCategories = taskCategories
        self.studyDocuments = studyDocuments
        self.studyExcerpts = studyExcerpts
        self.studyInkStrokes = studyInkStrokes
        self.studyFlashcards = studyFlashcards
        self.studyReviewUndoRecords = studyReviewUndoRecords
        self.blockPages = blockPages
        self.pageTreePlacements = pageTreePlacements
        self.databaseAdvancedConfigs = databaseAdvancedConfigs
        self.databaseParentPageIds = databaseParentPageIds
        self.mindMapDocuments = mindMapDocuments
        self.entityCrossLinks = entityCrossLinks
    }
}

/// Exports and restores complete `.aexusbackup` directory bundles.
public final class BackupManager: Sendable {
    public static let currentSchemaVersion = BackupManifest.currentSchemaVersion

    public init() {}

    /// Exports the full database state and attachment files into a `.aexusbackup` bundle at `destinationURL`.
    @discardableResult
    public func exportBackup(from repository: NoteRepository, to destinationURL: URL) throws -> URL {
        let bundleURL: URL
        if destinationURL.pathExtension == "aexusbackup" {
            bundleURL = destinationURL
        } else {
            bundleURL = destinationURL.appendingPathComponent("AexusNotes.aexusbackup", isDirectory: true)
        }

        if FileManager.default.fileExists(atPath: bundleURL.path) {
            try FileManager.default.removeItem(at: bundleURL)
        }
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)

        let folders = try repository.fetchAllFolders()
        let notes = try repository.fetchAllNotes(includeDeleted: true)
        let smartFolders = try repository.fetchAllSmartFolders()
        let attachments = try repository.fetchAllAttachments()
        let links = try repository.fetchAllLinks()
        let templates = try repository.fetchAllTemplates()
        let settings = try repository.loadSettings()

        let masterSalt = try repository.database.metadataValue(forKey: NoteCryptoService.MetadataKey.salt)
        let masterVerifier = try repository.database.metadataValue(forKey: NoteCryptoService.MetadataKey.verifier)
        let masterHintData = try repository.database.metadataValue(forKey: NoteCryptoService.MetadataKey.hint)
        let masterHint = masterHintData.flatMap { String(data: $0, encoding: .utf8) }

        let versions: [NoteVersion] = try repository.database.perform { conn in
            try conn.query(
                """
                SELECT v.id, v.note_id, v.title, v.document_json, v.plain_text, v.reason, v.created_at
                FROM note_versions v
                INNER JOIN notes n ON n.id = v.note_id AND n.is_locked = 0
                ORDER BY v.created_at DESC;
                """
            ) { row in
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

        let cryptoByNoteId: [UUID: (Data?, Data?)] = try repository.database.perform { conn in
            let rows = try conn.query(
                "SELECT id, encrypted_payload, salt FROM notes WHERE encrypted_payload IS NOT NULL OR salt IS NOT NULL;"
            ) { row -> (UUID, Data?, Data?) in
                (try row.uuid(0), row.blob(1), row.blob(2))
            }
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.0, ($0.1, $0.2)) })
        }

        let noteRecords: [BackupNoteRecord] = notes.map { note in
            let cryptoData = cryptoByNoteId[note.id] ?? (nil, nil)
            return BackupNoteRecord(note: note, encryptedPayload: cryptoData.0, salt: cryptoData.1)
        }

        let workspaceRepository = WorkspaceRepository(database: repository.database)
        let workspaceDatabases = try workspaceRepository.fetchDatabases()
        let workspaceItems = try workspaceRepository.fetchAllItems()

        let drawioRepository = DrawioRepository(database: repository.database)
        let drawioDiagrams = try drawioRepository.fetchAllDiagrams()
        let drawioNodeBindings = try drawioRepository.fetchAllBindings()
        let taskCategories = try repository.fetchTaskCategories()

        let studyRepository = StudyRepository(database: repository.database)
        let studyDocuments = (try? studyRepository.fetchAllDocuments()) ?? []
        let studyExcerpts = (try? studyRepository.fetchAllExcerpts()) ?? []
        let studyInkStrokes = studyDocuments.flatMap { (try? studyRepository.fetchInkStrokes(documentId: $0.id)) ?? [] }
        let studyFlashcards = (try? studyRepository.fetchAllFlashcards()) ?? []
        let studyCardIds = Set(studyFlashcards.map(\.id))
        let studyReviewUndoRecords = try repository.database.perform { conn in
            let prefix = StudyRepository.lastReviewPrefix
            let rows = try conn.query("SELECT key, value FROM metadata WHERE key GLOB ?;", params: [.text(prefix + "*")]) {
                ($0.string(0), $0.blob(1))
            }
            return rows.reduce(into: [UUID: Data]()) { result, row in
                if let id = UUID(uuidString: String(row.0.dropFirst(prefix.count))),
                   studyCardIds.contains(id), let undo = row.1 {
                    result[id] = undo
                }
            }
        }

        let blockPageRepository = BlockPageRepository(database: repository.database)
        let blockPages = (try? blockPageRepository.fetchAllPages(
            includeDeleted: true,
            includeTemplates: true,
            includeSyncedSources: true
        )) ?? []
        let databaseAdvancedConfigs = (try? workspaceRepository.fetchAllAdvancedConfigs()) ?? [:]
        var databaseParentPageIds: [UUID: UUID] = [:]
        for db in workspaceDatabases {
            if let pid = try? workspaceRepository.parentPageId(forDatabase: db.id) {
                databaseParentPageIds[db.id] = pid
            }
        }

        let mindMapRepository = MindMapRepository(database: repository.database)
        let mindMapDocuments = (try? mindMapRepository.fetchAllDocuments()) ?? []

        let crossLinkRepository = CrossLinkRepository(database: repository.database)
        let entityCrossLinks = (try? crossLinkRepository.fetchAllLinks()) ?? []

        let manifest = BackupManifest(
            schemaVersion: Self.currentSchemaVersion,
            exportedAt: Date(),
            folders: folders,
            notes: noteRecords,
            smartFolders: smartFolders,
            attachments: attachments,
            links: links,
            versions: versions,
            templates: templates,
            settings: settings,
            masterPasswordSalt: masterSalt,
            masterPasswordVerifier: masterVerifier,
            masterPasswordHint: masterHint,
            workspaceDatabases: workspaceDatabases,
            workspaceItems: workspaceItems,
            drawioDiagrams: drawioDiagrams,
            drawioNodeBindings: drawioNodeBindings,
            taskCategories: taskCategories,
            studyDocuments: studyDocuments,
            studyExcerpts: studyExcerpts,
            studyInkStrokes: studyInkStrokes,
            studyFlashcards: studyFlashcards,
            studyReviewUndoRecords: studyReviewUndoRecords.isEmpty ? nil : studyReviewUndoRecords,
            blockPages: blockPages,
            pageTreePlacements: try PageTreeRepository(notes: repository).fetchPlacements(),
            databaseAdvancedConfigs: databaseAdvancedConfigs,
            databaseParentPageIds: databaseParentPageIds,
            mindMapDocuments: mindMapDocuments,
            entityCrossLinks: entityCrossLinks
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: bundleURL.appendingPathComponent("manifest.json"), options: .atomic)

        let attachmentsSource = repository.attachmentStore.attachmentsRootURL
        if FileManager.default.fileExists(atPath: attachmentsSource.path) {
            let attachmentsDest = bundleURL.appendingPathComponent("Attachments", isDirectory: true)
            try FileManager.default.copyItem(at: attachmentsSource, to: attachmentsDest)
        }

        let studyLibrarySource = repository.attachmentStore.baseURL.appendingPathComponent("StudyLibrary", isDirectory: true)
        if FileManager.default.fileExists(atPath: studyLibrarySource.path) {
            let studyLibraryDest = bundleURL.appendingPathComponent("StudyLibrary", isDirectory: true)
            try FileManager.default.copyItem(at: studyLibrarySource, to: studyLibraryDest)
        }

        return bundleURL
    }

    /// Restores a `.aexusbackup` bundle atomically into the target `NoteRepository`.
    /// Validates paths and stages attachments before modifying SQLite, and swaps `Attachments/` only after DB commit.
    public func restoreBackup(from bundleURL: URL, into repository: NoteRepository) throws {
        let fm = FileManager.default
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        let data = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let manifest = try decoder.decode(BackupManifest.self, from: data)

        // 1. Validate every attachment relativePath before touching disk or DB.
        let templateAttachments = manifest.templates.flatMap { $0.attachments ?? [] }
        for attachment in manifest.attachments + templateAttachments {
            _ = try repository.attachmentStore.validatedFileURL(relativePath: attachment.relativePath)
        }

        // 2. Stage the two asset directories without changing the target library.
        let sourceAttachments = bundleURL.appendingPathComponent("Attachments", isDirectory: true)
        let hasSourceAttachments = fm.fileExists(atPath: sourceAttachments.path)
        let sourceStudyLibrary = bundleURL.appendingPathComponent("StudyLibrary", isDirectory: true)
        let hasSourceStudyLibrary = fm.fileExists(atPath: sourceStudyLibrary.path)
        let stagingRoot = repository.attachmentStore.baseURL
            .appendingPathComponent(".restore-staging-\(UUID().uuidString)", isDirectory: true)
        let stagedAttachments = stagingRoot.appendingPathComponent("Attachments", isDirectory: true)
        let stagedStudyLibrary = stagingRoot.appendingPathComponent("StudyLibrary", isDirectory: true)

        defer {
            if fm.fileExists(atPath: stagingRoot.path) {
                try? fm.removeItem(at: stagingRoot)
            }
        }

        if hasSourceAttachments {
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            try fm.copyItem(at: sourceAttachments, to: stagedAttachments)
            try validateNoEscapingSymlinks(in: stagedAttachments)
        }
        if hasSourceStudyLibrary {
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            try fm.copyItem(at: sourceStudyLibrary, to: stagedStudyLibrary)
            try validateNoEscapingSymlinks(in: stagedStudyLibrary)
        }

        // 3. Pre-compute note payloads, derived metrics, and outgoing links outside the transaction.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970

        let attachmentsByNote = Dictionary(grouping: manifest.attachments, by: \.noteId)
        let unlockedActiveTargets: [(id: UUID, title: String)] = manifest.notes.compactMap { rec in
            guard !rec.note.isLocked && !rec.note.isDeleted else { return nil }
            let cleanTitle = LinkAndTagParser.analyze(document: rec.note.document).title
            return (rec.note.id, cleanTitle)
        }
        let lockedNoteIds = Set(manifest.notes.filter { $0.note.isLocked }.map(\.note.id))

        struct PreparedNoteRow {
            var note: Note
            var docData: Data?
            var tagsJSON: String
            var encryptedPayload: Data?
            var salt: Data?
            var combinedOCR: String
            var outgoingLinks: [NoteLink]
        }

        let preparedNotes: [PreparedNoteRow] = try manifest.notes.map { record in
            var note = record.note
            if note.isLocked {
                return PreparedNoteRow(
                    note: note,
                    docData: nil,
                    tagsJSON: "[]",
                    encryptedPayload: record.encryptedPayload,
                    salt: record.salt,
                    combinedOCR: "",
                    outgoingLinks: []
                )
            }

            let noteAttachments = attachmentsByNote[note.id] ?? []
            let metrics = LinkAndTagParser.analyze(document: note.document, attachments: noteAttachments)
            note.title = metrics.title
            note.snippet = metrics.snippet
            note.plainText = metrics.plainText
            note.tags = metrics.tags
            note.hasChecklist = metrics.hasChecklist
            note.hasAttachments = metrics.hasAttachments
            note.hasTables = metrics.hasTables
            note.hasSketches = metrics.hasSketches
            note.hasLinks = metrics.hasLinks
            note.hasMath = metrics.hasMath
            note.wordCount = metrics.wordCount
            note.characterCount = metrics.characterCount
            if note.thumbnailAttachmentId == nil {
                note.thumbnailAttachmentId = metrics.thumbnailAttachmentId
            }

            let docData = try encoder.encode(note.document)
            let tagsData = try encoder.encode(note.tags)
            let tagsJSON = String(data: tagsData, encoding: .utf8) ?? "[]"
            let combinedOCR = noteAttachments.compactMap(\.ocrText).joined(separator: "\n")
            let links = note.isDeleted ? [] : LinkAndTagParser.extractLinks(
                sourceNoteId: note.id,
                document: note.document,
                noteTargets: unlockedActiveTargets
            )
            return PreparedNoteRow(
                note: note,
                docData: docData,
                tagsJSON: tagsJSON,
                encryptedPayload: nil,
                salt: nil,
                combinedOCR: combinedOCR,
                outgoingLinks: links
            )
        }

        let settingsData = try encoder.encode(manifest.settings)
        let smartFolderPayloads: [(SmartFolder, String)] = try manifest.smartFolders.map { sf in
            let rulesData = try encoder.encode(sf.rules)
            return (sf, String(data: rulesData, encoding: .utf8) ?? "[]")
        }
        let customTemplatePayloads: [(NoteTemplate, Data)] = try manifest.templates
            .filter { !$0.isBuiltIn }
            .map { ($0, try NoteRepository.encodeTemplateContent($0)) }

        // 4. Perform the entire DB restore inside ONE atomic transaction.
        try repository.database.inTransaction { conn in
            try conn.run("DELETE FROM entity_cross_links;")
            try conn.run("DELETE FROM study_flashcards;")
            try conn.run("DELETE FROM study_ink_strokes;")
            try conn.run("DELETE FROM study_excerpts;")
            try conn.run("DELETE FROM mindmap_documents;")
            try conn.run("DELETE FROM study_documents;")
            try conn.run("DELETE FROM block_pages;")
            try conn.run("DELETE FROM note_tasks_index;")
            try conn.run("DELETE FROM task_categories;")
            try conn.run("DELETE FROM drawio_node_bindings;")
            try conn.run("DELETE FROM drawio_diagrams;")
            try conn.run("DELETE FROM workspace_items;")
            try conn.run("DELETE FROM workspace_databases;")
            try conn.run("DELETE FROM notes_fts;")
            try conn.run("DELETE FROM note_links;")
            try conn.run("DELETE FROM note_versions;")
            try conn.run("DELETE FROM attachments;")
            try conn.run("DELETE FROM notes;")
            try conn.run("DELETE FROM folders;")
            try conn.run("DELETE FROM smart_folders;")
            try conn.run("DELETE FROM templates WHERE is_built_in = 0;")
            try conn.run(
                "DELETE FROM metadata WHERE key IN ('default_notes_folder_id', ?, ?, ?);",
                params: [
                    .text(NoteCryptoService.MetadataKey.salt),
                    .text(NoteCryptoService.MetadataKey.verifier),
                    .text(NoteCryptoService.MetadataKey.hint)
                ]
            )
            try conn.run("DELETE FROM metadata WHERE key GLOB ?;", params: [.text(StudyRepository.lastReviewPrefix + "*")])

            // Insert folders topologically (root folders before child folders).
            var remaining = manifest.folders
            var insertedIds = Set<UUID>()
            while !remaining.isEmpty {
                let batch = remaining.filter { folder in
                    guard let parentId = folder.parentId else { return true }
                    return insertedIds.contains(parentId)
                }
                let nextToInsert = batch.isEmpty ? remaining : batch
                for folder in nextToInsert {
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
                    insertedIds.insert(folder.id)
                }
                remaining.removeAll { insertedIds.contains($0.id) }
            }

            // Insert all notes (locked and unlocked).
            for prepared in preparedNotes {
                let note = prepared.note
                if note.isLocked {
                    try conn.run(
                        """
                        INSERT INTO notes (
                            id, folder_id, title, snippet, document_json, plain_text,
                            encrypted_payload, salt, is_pinned, is_locked, is_quick_note,
                            is_deleted, deleted_at, created_at, updated_at, tags_json,
                            has_checklist, has_attachments, has_tables, has_sketches,
                            has_links, has_math, word_count, character_count, thumbnail_attachment_id,
                            sort_order
                        ) VALUES (?, ?, ?, '', NULL, '', ?, ?, ?, 1, ?, ?, ?, ?, ?, '[]', 0, 0, 0, 0, 0, 0, 0, 0, NULL, ?);
                        """,
                        params: [
                            .uuid(note.id),
                            .uuid(note.folderId),
                            .text(note.title),
                            .optionalBlob(prepared.encryptedPayload),
                            .optionalBlob(prepared.salt),
                            .bool(note.isPinned),
                            .bool(note.isQuickNote),
                            .bool(note.isDeleted),
                            .optionalDate(note.deletedAt),
                            .date(note.createdAt),
                            .date(note.updatedAt),
                            .int(Int64(note.sortOrder))
                        ]
                    )
                } else {
                    try conn.run(
                        """
                        INSERT INTO notes (
                            id, folder_id, title, snippet, document_json, plain_text,
                            encrypted_payload, salt, is_pinned, is_locked, is_quick_note,
                            is_deleted, deleted_at, created_at, updated_at, tags_json,
                            has_checklist, has_attachments, has_tables, has_sketches,
                            has_links, has_math, word_count, character_count, thumbnail_attachment_id,
                            sort_order
                        ) VALUES (?, ?, ?, ?, ?, ?, NULL, NULL, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                        """,
                        params: [
                            .uuid(note.id),
                            .uuid(note.folderId),
                            .text(note.title),
                            .text(note.snippet),
                            .optionalBlob(prepared.docData),
                            .text(note.plainText),
                            .bool(note.isPinned),
                            .bool(note.isQuickNote),
                            .bool(note.isDeleted),
                            .optionalDate(note.deletedAt),
                            .date(note.createdAt),
                            .date(note.updatedAt),
                            .text(prepared.tagsJSON),
                            .bool(note.hasChecklist),
                            .bool(note.hasAttachments),
                            .bool(note.hasTables),
                            .bool(note.hasSketches),
                            .bool(note.hasLinks),
                            .bool(note.hasMath),
                            .int(Int64(note.wordCount)),
                            .int(Int64(note.characterCount)),
                            .optionalUUID(note.thumbnailAttachmentId),
                            .int(Int64(note.sortOrder))
                        ]
                    )
                    if !note.isDeleted {
                        try conn.run(
                            "INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES (?, ?, ?, ?, ?);",
                            params: [
                                .uuid(note.id),
                                .text(note.title),
                                .text(note.plainText),
                                .text(note.tags.joined(separator: " ")),
                                .text(prepared.combinedOCR)
                            ]
                        )
                    }
                }
            }

            // Insert attachments (scrubbing OCR text if owning note is locked).
            for attachment in manifest.attachments {
                let ocr = lockedNoteIds.contains(attachment.noteId) ? nil : attachment.ocrText
                try conn.run(
                    """
                    INSERT INTO attachments (id, note_id, kind, filename, mime_type, ut_type_identifier, byte_size, relative_path, ocr_text, created_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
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
                        .optionalText(ocr),
                        .date(attachment.createdAt)
                    ]
                )
            }

            // Insert smart folders.
            for (folder, rulesJSON) in smartFolderPayloads {
                try conn.run(
                    """
                    INSERT INTO smart_folders (id, name, icon, match_mode, rules_json, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?);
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

            // Insert custom templates.
            for (template, docData) in customTemplatePayloads {
                try conn.run(
                    """
                    INSERT OR REPLACE INTO templates (id, name, icon, description, document_json, is_built_in)
                    VALUES (?, ?, ?, ?, ?, 0);
                    """,
                    params: [
                        .uuid(template.id),
                        .text(template.name),
                        .text(template.icon),
                        .text(template.description),
                        .blob(docData)
                    ]
                )
            }

            // Insert version history (excluding any locked notes).
            for version in manifest.versions where !lockedNoteIds.contains(version.noteId) {
                try conn.run(
                    """
                    INSERT OR REPLACE INTO note_versions (id, note_id, title, document_json, plain_text, reason, created_at)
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

            // Insert resolved outgoing links for unlocked active notes.
            for prepared in preparedNotes where !prepared.note.isLocked && !prepared.note.isDeleted {
                for link in prepared.outgoingLinks {
                    try conn.run(
                        """
                        INSERT OR REPLACE INTO note_links (source_note_id, target_note_id, target_title, context_snippet)
                        VALUES (?, ?, ?, ?);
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

            // Restore settings metadata.
            try conn.run(
                "INSERT INTO metadata (key, value) VALUES ('app_settings_json', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                params: [.blob(settingsData)]
            )

            // Restore master password verifier/salt/hint if present in manifest.
            if let salt = manifest.masterPasswordSalt, let verifier = manifest.masterPasswordVerifier {
                try conn.run(
                    "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                    params: [.text(NoteCryptoService.MetadataKey.salt), .blob(salt)]
                )
                try conn.run(
                    "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                    params: [.text(NoteCryptoService.MetadataKey.verifier), .blob(verifier)]
                )
                if let hint = manifest.masterPasswordHint, !hint.isEmpty {
                    try conn.run(
                        "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                        params: [.text(NoteCryptoService.MetadataKey.hint), .blob(Data(hint.utf8))]
                    )
                }
            }

            // Restore task categories before rebuilding note_tasks_index.
            if let taskCategories = manifest.taskCategories {
                for category in taskCategories {
                    try NoteRepository.upsertTaskCategory(category, on: conn)
                }
            }

            // Rebuild note_tasks_index for all unlocked active notes.
            for prepared in preparedNotes where !prepared.note.isLocked && !prepared.note.isDeleted {
                try NoteRepository.syncNoteTasksIndexOnConnection(
                    conn,
                    noteId: prepared.note.id,
                    document: prepared.note.document,
                    isDeleted: false,
                    isLocked: false
                )
            }

            // Restore workspace databases & items (schemaVersion >= 2).
            if let workspaceDatabases = manifest.workspaceDatabases {
                for var workspaceDB in workspaceDatabases {
                    if let fid = workspaceDB.folderId, !insertedIds.contains(fid) {
                        workspaceDB.folderId = nil
                    }
                    try WorkspaceRepository.upsertDatabase(workspaceDB, on: conn)
                }
            }
            if let workspaceItems = manifest.workspaceItems {
                for item in workspaceItems {
                    try WorkspaceRepository.upsertItem(item, on: conn)
                }
            }

            // Restore Draw.io multi-page diagrams & node-to-note bindings.
            let validNoteIdsForBindings = Set(preparedNotes.map(\.note.id))
            if let drawioDiagrams = manifest.drawioDiagrams {
                for var diagram in drawioDiagrams {
                    if let fid = diagram.folderId, !insertedIds.contains(fid) {
                        diagram.folderId = nil
                    }
                    try DrawioRepository.upsertDiagram(diagram, on: conn)
                }
                let validDiagramIds = Set(drawioDiagrams.map(\.id))
                if let bindings = manifest.drawioNodeBindings {
                    for binding in bindings where validDiagramIds.contains(binding.diagramId) && validNoteIdsForBindings.contains(binding.noteId) {
                        try DrawioRepository.insertBinding(binding, on: conn)
                    }
                }
            }
        }

        // 4b. Restore Schema v6 Study Studio, Block Pages, DatabaseV2 configs, MindMaps & CrossLinks (outside inner DB queue closure).
        let restoredFolderIds = Set(manifest.folders.map(\.id))
        let restoredNoteIds = Set(preparedNotes.map(\.note.id))

        let restoredDBIds = Set((manifest.workspaceDatabases ?? []).map(\.id))
        if let dbConfigs = manifest.databaseAdvancedConfigs, !dbConfigs.isEmpty {
            let wsRepo = WorkspaceRepository(database: repository.database)
            for (dbId, cfg) in dbConfigs where restoredDBIds.contains(dbId) {
                try? wsRepo.saveAdvancedConfig(cfg, forDatabase: dbId)
            }
        }

        let studyLibrary: URL?
        if hasSourceStudyLibrary {
            let base = repository.attachmentStore.baseURL
            let destination = base.appendingPathComponent("StudyLibrary", isDirectory: true)
            try installStagedDirectory(
                stagedStudyLibrary, at: destination,
                previous: base.appendingPathComponent(".study-library-old-\(UUID().uuidString)", isDirectory: true)
            )
            studyLibrary = destination
        } else {
            studyLibrary = nil
        }
        let studyRepo = StudyRepository(database: repository.database)
        var restoredStudyDocIds = Set<UUID>()
        if let studyDocs = manifest.studyDocuments, !studyDocs.isEmpty {
            for var doc in studyDocs {
                if let fid = doc.folderId, !restoredFolderIds.contains(fid) { doc.folderId = nil }
                if let nid = doc.linkedNoteId, !restoredNoteIds.contains(nid) { doc.linkedNoteId = nil }
                doc.filePath = restoredStudyAssetPath(doc.filePath, in: studyLibrary)
                if (try? studyRepo.saveDocument(doc, preserveUpdatedAt: true)) != nil {
                    restoredStudyDocIds.insert(doc.id)
                }
            }

            if let excerpts = manifest.studyExcerpts {
                var remainingExcerpts = excerpts.filter { restoredStudyDocIds.contains($0.documentId) }
                var insertedExcerptIds = Set<UUID>()
                while !remainingExcerpts.isEmpty {
                    let batch = remainingExcerpts.filter { ex in
                        guard let pid = ex.parentId else { return true }
                        return insertedExcerptIds.contains(pid)
                    }
                    let nextBatch = batch.isEmpty ? remainingExcerpts : batch
                    for var ex in nextBatch {
                        if batch.isEmpty { ex.parentId = nil }
                        if let nid = ex.linkedNoteId, !restoredNoteIds.contains(nid) { ex.linkedNoteId = nil }
                        if let snapshot = ex.snapshotImagePath {
                            ex.snapshotImagePath = restoredStudyAssetPath(snapshot, in: studyLibrary)
                        }
                        _ = try? studyRepo.saveExcerpt(ex, preserveUpdatedAt: true)
                        insertedExcerptIds.insert(ex.id)
                    }
                    remainingExcerpts.removeAll { insertedExcerptIds.contains($0.id) }
                }
            }

            if let strokes = manifest.studyInkStrokes {
                let validStrokes = strokes.filter { restoredStudyDocIds.contains($0.documentId) }
                if !validStrokes.isEmpty {
                    try? studyRepo.saveInkStrokesBatch(validStrokes)
                }
            }
        }

        if let flashcards = manifest.studyFlashcards, !flashcards.isEmpty {
            let validCards = flashcards.filter { card in
                guard let did = card.documentId else { return true }
                return restoredStudyDocIds.contains(did)
            }
            if !validCards.isEmpty {
                try studyRepo.saveFlashcardsBatch(
                    validCards, preserveUpdatedAt: true, restoringReviewUndos: manifest.studyReviewUndoRecords ?? [:]
                )
            }
        }

        var insertedPageIds = Set<UUID>()
        if let pages = manifest.blockPages, !pages.isEmpty {
            let pageRepo = BlockPageRepository(database: repository.database)
            var remainingPages = pages
            while !remainingPages.isEmpty {
                let batch = remainingPages.filter { pg in
                    guard let pid = pg.parentPageId else { return true }
                    return insertedPageIds.contains(pid)
                }
                let nextBatch = batch.isEmpty ? remainingPages : batch
                for var pg in nextBatch {
                    if batch.isEmpty { pg.parentPageId = nil }
                    if let fid = pg.folderId, !restoredFolderIds.contains(fid) { pg.folderId = nil }
                    if let nid = pg.linkedNoteId, !restoredNoteIds.contains(nid) { pg.linkedNoteId = nil }
                    _ = try? pageRepo.savePage(pg)
                    insertedPageIds.insert(pg.id)
                }
                remainingPages.removeAll { insertedPageIds.contains($0.id) }
            }
        }

        if let placements = manifest.pageTreePlacements, !placements.isEmpty {
            try PageTreeRepository(notes: repository).restorePlacements(placements)
        }

        if let parentPageMap = manifest.databaseParentPageIds, !parentPageMap.isEmpty {
            let wsRepo = WorkspaceRepository(database: repository.database)
            for (dbId, pageId) in parentPageMap where restoredDBIds.contains(dbId) && insertedPageIds.contains(pageId) {
                try? wsRepo.setParentPageId(pageId, forDatabase: dbId)
            }
        }

        if let mindMaps = manifest.mindMapDocuments, !mindMaps.isEmpty {
            let mmRepo = MindMapRepository(database: repository.database)
            let restoredStudyIds = Set((manifest.studyDocuments ?? []).map(\.id))
            for var mm in mindMaps {
                if let fid = mm.folderId, !restoredFolderIds.contains(fid) { mm.folderId = nil }
                if let nid = mm.linkedNoteId, !restoredNoteIds.contains(nid) { mm.linkedNoteId = nil }
                if let sid = mm.linkedStudyDocId, !restoredStudyIds.contains(sid) { mm.linkedStudyDocId = nil }
                _ = try? mmRepo.saveDocument(mm, preserveUpdatedAt: true)
            }
        }

        if let crossLinks = manifest.entityCrossLinks, !crossLinks.isEmpty {
            let clRepo = CrossLinkRepository(database: repository.database)
            for link in crossLinks {
                _ = try? clRepo.upsertLink(link)
            }
            _ = try? clRepo.pruneOrphanedLinks()
        }

        // Sync in-memory crypto fallback if repository's crypto service isn't database-backed.
        if let salt = manifest.masterPasswordSalt, let verifier = manifest.masterPasswordVerifier {
            let hintData = manifest.masterPasswordHint.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
            repository.cryptoService.syncInMemoryMasterPassword(salt: salt, verifier: verifier, hintData: hintData)
        }

        // 5. Commit succeeded: atomically swap staged Attachments/ into place.
        let destAttachments = repository.attachmentStore.attachmentsRootURL
        let backupOldAttachments = repository.attachmentStore.baseURL
            .appendingPathComponent(".attachments-old-\(UUID().uuidString)", isDirectory: true)
        try installStagedDirectory(hasSourceAttachments ? stagedAttachments : nil, at: destAttachments, previous: backupOldAttachments)
        AexusRenderCache.shared.invalidatePrefix(directoryURL: destAttachments)
    }

    private func restoredStudyAssetPath(_ storedPath: String, in library: URL?) -> String {
        guard let library else { return storedPath }
        let components = (storedPath as NSString).pathComponents
        guard let marker = components.lastIndex(of: "StudyLibrary") else { return storedPath }
        let relative = components.dropFirst(marker + 1)
        guard !relative.isEmpty, relative.allSatisfy({ $0 != "." && $0 != ".." }) else { return storedPath }
        let candidate = relative.reduce(library) { $0.appendingPathComponent($1) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return storedPath
        }
        return candidate.path
    }

    private func installStagedDirectory(_ staged: URL?, at destination: URL, previous: URL) throws {
        let fm = FileManager.default
        let hadPrevious = fm.fileExists(atPath: destination.path)
        if hadPrevious {
            try fm.moveItem(at: destination, to: previous)
        }
        do {
            if let staged {
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: staged, to: destination)
            }
            if hadPrevious {
                try? fm.removeItem(at: previous)
            }
        } catch {
            if hadPrevious && !fm.fileExists(atPath: destination.path) {
                try? fm.moveItem(at: previous, to: destination)
            }
            throw error
        }
    }

    private func validateNoEscapingSymlinks(in rootURL: URL) throws {
        let canonicalRoot = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else {
            return
        }
        for case let itemURL as URL in enumerator {
            let resolved = itemURL.resolvingSymlinksInPath()
            if !resolved.path.hasPrefix(rootPrefix) && resolved.path != canonicalRoot.path {
                throw AttachmentStoreError.invalidRelativePath(itemURL.lastPathComponent)
            }
        }
    }
}
