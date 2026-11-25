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
        workspaceItems: [WorkspaceItem]? = nil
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

        var versions: [NoteVersion] = []
        for note in notes where !note.isLocked {
            versions.append(contentsOf: try repository.fetchVersions(for: note.id))
        }

        let noteRecords: [BackupNoteRecord] = try notes.map { note in
            let cryptoData: (Data?, Data?) = try repository.database.perform { conn in
                try conn.queryOne(
                    "SELECT encrypted_payload, salt FROM notes WHERE id = ?;",
                    params: [.uuid(note.id)]
                ) { row in
                    (row.blob(0), row.blob(1))
                } ?? (nil, nil)
            }
            return BackupNoteRecord(note: note, encryptedPayload: cryptoData.0, salt: cryptoData.1)
        }

        let workspaceRepository = WorkspaceRepository(database: repository.database)
        let workspaceDatabases = try workspaceRepository.fetchDatabases()
        let workspaceItems = try workspaceRepository.fetchAllItems()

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
            workspaceItems: workspaceItems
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
        for attachment in manifest.attachments {
            _ = try repository.attachmentStore.validatedFileURL(relativePath: attachment.relativePath)
        }

        // 2. Stage attachment directory into a temporary sibling directory without modifying live Attachments/.
        let sourceAttachments = bundleURL.appendingPathComponent("Attachments", isDirectory: true)
        let hasSourceAttachments = fm.fileExists(atPath: sourceAttachments.path)
        let stagingRoot = repository.attachmentStore.baseURL
            .appendingPathComponent(".restore-staging-\(UUID().uuidString)", isDirectory: true)
        let stagedAttachments = stagingRoot.appendingPathComponent("Attachments", isDirectory: true)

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

        // 3. Pre-compute note payloads, derived metrics, and outgoing links outside the transaction.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970

        let attachmentsByNote = Dictionary(grouping: manifest.attachments, by: \.noteId)
        let unlockedActiveNotes = manifest.notes.map(\.note).filter { !$0.isLocked && !$0.isDeleted }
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
                knownNotes: unlockedActiveNotes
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
            .map { ($0, try encoder.encode($0.document)) }

        // 4. Perform the entire DB restore inside ONE atomic transaction.
        try repository.database.inTransaction { conn in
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

            // Restore workspace databases & items (schemaVersion >= 2).
            if let workspaceDatabases = manifest.workspaceDatabases {
                for workspaceDB in workspaceDatabases {
                    try WorkspaceRepository.upsertDatabase(workspaceDB, on: conn)
                }
            }
            if let workspaceItems = manifest.workspaceItems {
                for item in workspaceItems {
                    try WorkspaceRepository.upsertItem(item, on: conn)
                }
            }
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

        let hadExistingAttachments = fm.fileExists(atPath: destAttachments.path)
        if hadExistingAttachments {
            try fm.moveItem(at: destAttachments, to: backupOldAttachments)
        }
        do {
            if hasSourceAttachments {
                try fm.createDirectory(at: repository.attachmentStore.baseURL, withIntermediateDirectories: true)
                try fm.moveItem(at: stagedAttachments, to: destAttachments)
            }
            if fm.fileExists(atPath: backupOldAttachments.path) {
                try? fm.removeItem(at: backupOldAttachments)
            }
        } catch {
            if hadExistingAttachments && fm.fileExists(atPath: backupOldAttachments.path) && !fm.fileExists(atPath: destAttachments.path) {
                try? fm.moveItem(at: backupOldAttachments, to: destAttachments)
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
