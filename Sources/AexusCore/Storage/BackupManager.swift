import Foundation

/// Serializable snapshot of a note including encrypted payload for locked notes.
public struct BackupNoteRecord: Codable, Sendable {
    public var note: Note
    public var encryptedPayload: Data?
    public var salt: Data?
}

/// Complete portable archive manifest written inside `.aexusbackup`.
public struct BackupManifest: Codable, Sendable {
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
}

/// Exports and restores complete `.aexusbackup` directory bundles.
public final class BackupManager: Sendable {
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

        var versions: [NoteVersion] = []
        for note in notes {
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

        let manifest = BackupManifest(
            schemaVersion: 1,
            exportedAt: Date(),
            folders: folders,
            notes: noteRecords,
            smartFolders: smartFolders,
            attachments: attachments,
            links: links,
            versions: versions,
            templates: templates,
            settings: settings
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

    /// Restores a `.aexusbackup` bundle into the target `NoteRepository`.
    public func restoreBackup(from bundleURL: URL, into repository: NoteRepository) throws {
        let manifestURL = bundleURL.appendingPathComponent("manifest.json")
        let data = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let manifest = try decoder.decode(BackupManifest.self, from: data)

        // Restore attachment files first so saved notes see files on disk.
        let sourceAttachments = bundleURL.appendingPathComponent("Attachments", isDirectory: true)
        if FileManager.default.fileExists(atPath: sourceAttachments.path) {
            let destAttachments = repository.attachmentStore.attachmentsRootURL
            if FileManager.default.fileExists(atPath: destAttachments.path) {
                try FileManager.default.removeItem(at: destAttachments)
            }
            try FileManager.default.createDirectory(at: repository.attachmentStore.baseURL, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: sourceAttachments, to: destAttachments)
        }

        try repository.database.inTransaction { conn in
            try conn.run("DELETE FROM notes_fts;")
            try conn.run("DELETE FROM note_links;")
            try conn.run("DELETE FROM note_versions;")
            try conn.run("DELETE FROM attachments;")
            try conn.run("DELETE FROM notes;")
            try conn.run("DELETE FROM folders;")
            try conn.run("DELETE FROM smart_folders;")
            try conn.run("DELETE FROM metadata WHERE key = 'default_notes_folder_id';")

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
        }

        for record in manifest.notes {
            let note = record.note
            if note.isLocked {
                try repository.database.inTransaction { conn in
                    try conn.run(
                        """
                        INSERT INTO notes (
                            id, folder_id, title, snippet, document_json, plain_text,
                            encrypted_payload, salt, is_pinned, is_locked, is_quick_note,
                            is_deleted, deleted_at, created_at, updated_at, tags_json,
                            has_checklist, has_attachments, has_tables, has_sketches,
                            has_links, has_math, word_count, character_count, thumbnail_attachment_id
                        ) VALUES (?, ?, ?, '', NULL, '', ?, ?, ?, 1, ?, ?, ?, ?, ?, '[]', ?, ?, ?, ?, ?, ?, ?, ?, ?);
                        """,
                        params: [
                            .uuid(note.id),
                            .uuid(note.folderId),
                            .text(note.title),
                            .optionalBlob(record.encryptedPayload),
                            .optionalBlob(record.salt),
                            .bool(note.isPinned),
                            .bool(note.isQuickNote),
                            .bool(note.isDeleted),
                            .optionalDate(note.deletedAt),
                            .date(note.createdAt),
                            .date(note.updatedAt),
                            .bool(note.hasChecklist),
                            .bool(note.hasAttachments),
                            .bool(note.hasTables),
                            .bool(note.hasSketches),
                            .bool(note.hasLinks),
                            .bool(note.hasMath),
                            .int(Int64(note.wordCount)),
                            .int(Int64(note.characterCount)),
                            .optionalUUID(note.thumbnailAttachmentId)
                        ]
                    )
                }
            } else {
                _ = try repository.saveNote(note, preserveUpdatedAt: true)
            }
        }

        for attachment in manifest.attachments {
            try repository.saveAttachment(attachment)
        }
        for smartFolder in manifest.smartFolders {
            try repository.saveSmartFolder(smartFolder)
        }
        for template in manifest.templates where !template.isBuiltIn {
            try repository.saveTemplate(template)
        }
        for version in manifest.versions {
            try repository.database.perform { conn in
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
        }
        for note in manifest.notes.map(\.note) where !note.isLocked && !note.isDeleted {
            try repository.syncLinks(for: note)
        }
        try repository.saveSettings(manifest.settings)
    }
}
