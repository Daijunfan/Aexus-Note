import Foundation

extension NoteRepository {
    /// Commits an unlocked editor body without writing captured placement or lifecycle metadata.
    public func saveEditorContent(_ write: EditorContentWrite) -> EditorContentOutcome {
        guard !database.isExecutingWriterTransaction else {
            return .rejected(write.ticket, .nestedTransactionUnsupported)
        }

        let primary: EditorContentPrimaryResult
        do {
            primary = try AexusPerfMetrics.shared.measure(.noteSave) {
                try database.inTransaction { conn in
                    try Self.persistEditorContent(write, on: conn)
                }
            }
        } catch {
            return .unconfirmed(
                write.ticket,
                EditorWriteFailure(stage: .primaryTransaction, description: error.localizedDescription)
            )
        }

        switch primary {
        case .rejected(let reason):
            return .rejected(write.ticket, reason)
        case .stored(let content, let changes, let updatedAt, let titleHint):
            // No durable receipt exists until the outer COMMIT above has returned.
            let receipt = DurableNoteContentReceipt(
                ticket: write.ticket, committedAt: updatedAt, content: content, changes: changes
            )
            let incoming = editorIncomingLinkFollowup(
                noteID: write.ticket.noteID, titleHint: titleHint
            )
            return .committed(receipt, incoming: incoming)
        }
    }

    private enum EditorContentPrimaryResult {
        case rejected(EditorContentRejection)
        case stored(
            content: NoteContentProjection,
            changes: NoteContentChange,
            updatedAt: Date,
            titleHint: String?
        )
    }

    private static func persistEditorContent(
        _ write: EditorContentWrite, on conn: DatabaseConnection
    ) throws -> EditorContentPrimaryResult {
        let noteID = write.ticket.noteID
        guard let current = try fetchNote(id: noteID, on: conn) else {
            return .rejected(.noteMissing)
        }
        guard !current.isLocked else { return .rejected(.noteLocked) }
        guard !current.isDeleted else { return .rejected(.noteDeleted) }

        let attachments = try fetchAttachments(for: noteID, on: conn)
        let metrics = LinkAndTagParser.analyze(document: write.document, attachments: attachments)

        // Match the legacy guard against replacing unreadable content with an empty fallback.
        if metrics.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !metrics.hasTables, !metrics.hasSketches, !metrics.hasAttachments,
           let existingBlob = (try conn.queryOne(
               "SELECT document_json FROM notes WHERE id = ?;",
               params: [.uuid(noteID)]
           ) { $0.blob(0) }) ?? nil,
           !existingBlob.isEmpty,
           (try? makeDecoder().decode(NoteDocument.self, from: existingBlob)) == nil {
            return .rejected(.corruptExistingDocument)
        }

        let previousLinks = try editorAuthoredLinks(for: noteID, on: conn)
        let hadIndexedTasks = try conn.scalarInt(
            "SELECT EXISTS(SELECT 1 FROM note_tasks_index WHERE note_id = ?);",
            params: [.uuid(noteID)]
        ) != 0

        var updated = current
        updated.document = write.document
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
        updated.thumbnailAttachmentId = current.thumbnailAttachmentId ?? metrics.thumbnailAttachmentId
        updated.updatedAt = Date()

        let encoder = makeEncoder()
        let documentData = try encoder.encode(updated.document)
        let tagsData = try encoder.encode(updated.tags)
        let tagsJSON = String(data: tagsData, encoding: .utf8) ?? "[]"
        let affected = try conn.run(
            """
            UPDATE notes SET
                title = ?, snippet = ?, document_json = ?, plain_text = ?, tags_json = ?,
                has_checklist = ?, has_attachments = ?, has_tables = ?, has_sketches = ?,
                has_links = ?, has_math = ?, word_count = ?, character_count = ?,
                thumbnail_attachment_id = ?, updated_at = ?
            WHERE id = ? AND is_locked = 0 AND is_deleted = 0;
            """,
            params: [
                .text(updated.title), .text(updated.snippet), .blob(documentData),
                .text(updated.plainText), .text(tagsJSON), .bool(updated.hasChecklist),
                .bool(updated.hasAttachments), .bool(updated.hasTables), .bool(updated.hasSketches),
                .bool(updated.hasLinks), .bool(updated.hasMath), .int(Int64(updated.wordCount)),
                .int(Int64(updated.characterCount)), .optionalUUID(updated.thumbnailAttachmentId),
                .date(updated.updatedAt), .uuid(noteID)
            ]
        )
        guard affected == 1 else {
            throw DatabaseError.executionFailed(
                "Editor content UPDATE affected \(affected) rows; expected one."
            )
        }

        try syncFTS(
            on: conn, note: updated,
            ocrText: attachments.compactMap(\.ocrText).joined(separator: "\n")
        )
        let outgoing: [NoteLink]
        if metrics.hasLinks {
            let targets = try fetchActiveNoteLinkTargets(on: conn)
            outgoing = LinkAndTagParser.extractLinks(
                sourceNoteId: noteID, document: updated.document, noteTargets: targets
            )
        } else {
            outgoing = []
        }
        try replaceOutgoingLinks(outgoing, for: noteID, on: conn)
        try syncNoteTasksIndexOnConnection(
            conn, noteId: noteID, document: updated.document,
            isDeleted: updated.isDeleted, isLocked: updated.isLocked
        )
        let currentLinks = try editorAuthoredLinks(for: noteID, on: conn)

        var changes: NoteContentChange = []
        if current.document != updated.document || current.snippet != updated.snippet
            || current.plainText != updated.plainText || current.wordCount != updated.wordCount
            || current.characterCount != updated.characterCount {
            changes.insert(.body)
        }
        if current.title != updated.title { changes.insert(.title) }
        if current.tags != updated.tags { changes.insert(.tags) }
        if previousLinks != currentLinks || current.hasLinks != updated.hasLinks {
            changes.insert(.outgoingLinks)
        }
        // Task queries also order by note.updated_at, so unchanged tasks still need invalidation.
        if hadIndexedTasks || current.hasChecklist || updated.hasChecklist {
            changes.insert(.tasks)
        }
        if current.hasAttachments != updated.hasAttachments || current.hasTables != updated.hasTables
            || current.hasSketches != updated.hasSketches || current.hasMath != updated.hasMath
            || current.thumbnailAttachmentId != updated.thumbnailAttachmentId {
            changes.insert(.attachmentMetrics)
        }

        let content = NoteContentProjection(
            title: updated.title, snippet: updated.snippet, plainText: updated.plainText,
            tags: updated.tags, hasChecklist: updated.hasChecklist,
            hasAttachments: updated.hasAttachments, hasTables: updated.hasTables,
            hasSketches: updated.hasSketches, hasLinks: updated.hasLinks, hasMath: updated.hasMath,
            wordCount: updated.wordCount, characterCount: updated.characterCount,
            thumbnailAttachmentID: updated.thumbnailAttachmentId
        )
        return .stored(
            content: content, changes: changes, updatedAt: updated.updatedAt,
            titleHint: changes.contains(.title) ? updated.title : nil
        )
    }

    private static func editorAuthoredLinks(
        for noteID: UUID, on conn: DatabaseConnection
    ) throws -> Set<NoteLink> {
        Set(try conn.query(
            """
            SELECT source_note_id, target_note_id, target_title, context_snippet
            FROM note_links WHERE source_note_id = ?;
            """,
            params: [.uuid(noteID)]
        ) { row in
            NoteLink(
                sourceNoteId: try row.uuid(0), targetNoteId: try row.uuid(1),
                targetTitle: row.string(2), contextSnippet: row.string(3)
            )
        })
    }
}
