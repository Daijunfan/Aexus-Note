import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02EditorContentTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var notes: NoteRepository!
    private let epoch = UUID()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02EditorContent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("editor.sqlite"))
        notes = NoteRepository(database: database, attachmentStore: AttachmentStore(baseURL: directory))
    }

    override func tearDownWithError() throws {
        notes = nil
        database = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func write(
        noteID: UUID, document: NoteDocument, sequence: UInt64 = 1
    ) -> EditorContentWrite {
        EditorContentWrite(
            ticket: EditorWriteTicket(storeEpoch: epoch, sequence: sequence, noteID: noteID),
            document: document, retainedCostBytes: 4096
        )
    }

    private func storedDocument(_ noteID: UUID) throws -> Data? {
        try database.read { conn in
            try conn.queryOne(
                "SELECT document_json FROM notes WHERE id = ?;", params: [.uuid(noteID)]
            ) { $0.blob(0) } ?? nil
        }
    }

    private func ftsRows(_ noteID: UUID) throws -> [[String]] {
        try database.read { conn in
            try conn.query(
                "SELECT title, plain_text, tags, ocr_text FROM notes_fts WHERE note_id = ?;",
                params: [.uuid(noteID)]
            ) { [$0.string(0), $0.string(1), $0.string(2), $0.string(3)] }
        }
    }

    private func metadata(_ noteID: UUID) throws -> [String?] {
        try XCTUnwrap(database.read { conn in
            try conn.queryOne(
                """
                SELECT folder_id, sort_order, is_pinned, is_locked, is_quick_note,
                       is_deleted, deleted_at, created_at, hex(encrypted_payload), hex(salt),
                       thumbnail_attachment_id
                FROM notes WHERE id = ?;
                """,
                params: [.uuid(noteID)]
            ) {
                [$0.optionalString(0), $0.optionalString(1), $0.optionalString(2),
                 $0.optionalString(3), $0.optionalString(4), $0.optionalString(5),
                 $0.optionalString(6), $0.optionalString(7), $0.optionalString(8),
                 $0.optionalString(9), $0.optionalString(10)]
            }
        })
    }

    private func projection(_ note: Note) -> NoteContentProjection {
        NoteContentProjection(
            title: note.title, snippet: note.snippet, plainText: note.plainText, tags: note.tags,
            hasChecklist: note.hasChecklist, hasAttachments: note.hasAttachments,
            hasTables: note.hasTables, hasSketches: note.hasSketches, hasLinks: note.hasLinks,
            hasMath: note.hasMath, wordCount: note.wordCount, characterCount: note.characterCount,
            thumbnailAttachmentID: note.thumbnailAttachmentId
        )
    }

    private func indexedDocument(title: String, target: Note, taskTitle: String) -> NoteDocument {
        NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: title)]),
                RichParagraph(runs: [
                    TextRun(text: target.title, link: .note(noteId: target.id, title: target.title))
                ]),
                RichParagraph(style: .checklist, runs: [TextRun(text: taskTitle)])
            ])
        ])
    }

    private func assertPrimaryFailure(
        _ write: EditorContentWrite,
        installing install: (DatabaseConnection) throws -> Void
    ) throws {
        let before = try XCTUnwrap(notes.fetchNote(id: write.ticket.noteID))
        let beforeBlob = try storedDocument(before.id)
        let beforeFTS = try ftsRows(before.id)
        let beforeLinks = try notes.fetchOutgoingLinks(for: before.id)
        let beforeTasks = try notes.fetchIndexedTasks().filter { $0.noteId == before.id }
        XCTAssertFalse(beforeLinks.isEmpty)
        XCTAssertFalse(beforeTasks.isEmpty)
        try database.inTransaction(install)

        let outcome = notes.saveEditorContent(write)
        guard case .unconfirmed(let ticket, let failure) = outcome else {
            XCTFail("Expected an unconfirmed primary write, received \(outcome)")
            return
        }
        XCTAssertEqual(ticket, write.ticket)
        XCTAssertEqual(failure.stage, .primaryTransaction)
        XCTAssertFalse(failure.description.isEmpty)
        XCTAssertEqual(try notes.fetchNote(id: before.id), before)
        XCTAssertEqual(try storedDocument(before.id), beforeBlob)
        XCTAssertEqual(try ftsRows(before.id), beforeFTS)
        XCTAssertEqual(try notes.fetchOutgoingLinks(for: before.id), beforeLinks)
        XCTAssertEqual(
            try notes.fetchIndexedTasks().filter { $0.noteId == before.id }, beforeTasks
        )
    }

    func testRejectsMissingLockedAndDeletedRowsWithoutChangingBodies() throws {
        let missing = write(noteID: UUID(), document: .fromPlainText("Must not insert"))
        XCTAssertEqual(notes.saveEditorContent(missing), .rejected(missing.ticket, .noteMissing))
        XCTAssertNil(try notes.fetchNote(id: missing.ticket.noteID))

        let locked = try notes.createNote(document: .fromPlainText("Locked\nRetained body"))
        let deleted = try notes.createNote(document: .fromPlainText("Deleted\nRetained body"))
        try notes.softDeleteNote(id: deleted.id)
        try database.inTransaction { conn in
            try conn.run("UPDATE notes SET is_locked = 1 WHERE id = ?;", params: [.uuid(locked.id)])
        }

        let cases: [(UUID, EditorContentRejection)] = [
            (locked.id, .noteLocked), (deleted.id, .noteDeleted)
        ]
        for (id, reason) in cases {
            let before = try XCTUnwrap(notes.fetchNote(id: id))
            let blob = try storedDocument(id)
            let fts = try ftsRows(id)
            let payload = write(noteID: id, document: .fromPlainText("Must not replace"))
            XCTAssertEqual(notes.saveEditorContent(payload), .rejected(payload.ticket, reason))
            XCTAssertEqual(try notes.fetchNote(id: id), before)
            XCTAssertEqual(try storedDocument(id), blob)
            XCTAssertEqual(try ftsRows(id), fts)
        }
    }

    func testRejectsNestedWriterTransactionBeforeMutatingContent() throws {
        let note = try notes.createNote(document: .fromPlainText("Before\nBody"))
        let before = try XCTUnwrap(notes.fetchNote(id: note.id))
        let payload = write(noteID: note.id, document: .fromPlainText("Nested replacement"))
        let outcome = try database.inTransaction { _ in notes.saveEditorContent(payload) }
        XCTAssertEqual(outcome, .rejected(payload.ticket, .nestedTransactionUnsupported))
        XCTAssertEqual(try notes.fetchNote(id: note.id), before)
    }

    func testCorruptGuardRejectsOnlyNonemptyUnreadableBlobWithEmptyIncomingBody() throws {
        let note = try notes.createNote(document: .fromPlainText("Before\nPreserve unreadable data"))
        let invalid = Data("not-json".utf8)
        try database.inTransaction { conn in
            try conn.run(
                "UPDATE notes SET document_json = ? WHERE id = ?;",
                params: [.blob(invalid), .uuid(note.id)]
            )
        }
        let beforeFTS = try ftsRows(note.id)
        let empty = write(noteID: note.id, document: .empty())
        XCTAssertEqual(
            notes.saveEditorContent(empty), .rejected(empty.ticket, .corruptExistingDocument)
        )
        XCTAssertEqual(try storedDocument(note.id), invalid)
        XCTAssertEqual(try ftsRows(note.id), beforeFTS)

        let repaired = write(noteID: note.id, document: .fromPlainText("Repaired\nMeaningful body"), sequence: 2)
        guard case .committed = notes.saveEditorContent(repaired) else {
            return XCTFail("Meaningful incoming content must retain the legacy repair path.")
        }
        XCTAssertEqual(try notes.fetchNote(id: note.id)?.document, repaired.document)

        for literal in ["NULL", "X''"] {
            let sparse = try notes.createNote(document: .fromPlainText("Sparse legacy body"))
            try database.inTransaction { conn in
                try conn.run(
                    "UPDATE notes SET document_json = \(literal) WHERE id = ?;", params: [.uuid(sparse.id)]
                )
            }
            let replacement = write(noteID: sparse.id, document: .empty())
            guard case .committed = notes.saveEditorContent(replacement) else {
                return XCTFail("Absent or zero-length blobs are outside the legacy corruption guard.")
            }
            XCTAssertEqual(try notes.fetchNote(id: sparse.id)?.document, replacement.document)
        }
    }

    func testContentWritePreservesWriterCurrentMetadataAndOpaquePayloads() throws {
        let note = try notes.createNote(document: .fromPlainText("Before\nBody"))
        let payload = write(noteID: note.id, document: .fromPlainText("Edited\nNew body #content"))
        let destination = try notes.createFolder(name: "Current placement")
        let thumbnail = UUID()
        try database.inTransaction { conn in
            try conn.run(
                """
                UPDATE notes SET folder_id = ?, sort_order = 37, is_pinned = 1,
                    is_quick_note = 1, is_locked = 0, is_deleted = 0, deleted_at = 3456,
                    created_at = 1234, updated_at = 2000, encrypted_payload = ?, salt = ?,
                    thumbnail_attachment_id = ?
                WHERE id = ?;
                """,
                params: [
                    .uuid(destination.id), .blob(Data([0, 255, 1, 2])), .blob(Data([3, 4, 5])),
                    .uuid(thumbnail), .uuid(note.id)
                ]
            )
        }
        let beforeMetadata = try metadata(note.id)
        guard case .committed(let receipt, _) = notes.saveEditorContent(payload) else {
            return XCTFail("Expected content commit for an active unlocked row.")
        }
        let stored = try XCTUnwrap(notes.fetchNote(id: note.id))
        XCTAssertEqual(try metadata(note.id), beforeMetadata)
        XCTAssertEqual(stored.document, payload.document)
        XCTAssertEqual(receipt.ticket, payload.ticket)
        XCTAssertEqual(receipt.content, projection(stored))
        XCTAssertEqual(receipt.committedAt.timeIntervalSince1970, stored.updatedAt.timeIntervalSince1970)
        XCTAssertNotEqual(stored.updatedAt.timeIntervalSince1970, 2000)
    }

    func testReceiptMatchesDurableBodyAndCurrentAttachmentLinkTaskIndexes() throws {
        let note = try notes.createNote(document: .fromPlainText("Before\nOld body"))
        let target = try notes.createNote(document: .fromPlainText("Current target title"))
        let attachmentID = UUID()
        let due = Date(timeIntervalSince1970: 1_700_000_000)
        let task = RichParagraph(
            style: .checklist, runs: [TextRun(text: "Ship the update")], indentLevel: 2,
            taskMeta: TaskMetadata(dueDate: due, hasTime: true, priority: .high, isFlagged: true)
        )
        let document = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Committed title")]),
                RichParagraph(runs: [TextRun(text: "A body #delivery")]),
                RichParagraph(runs: [
                    TextRun(text: "Target link", link: .note(noteId: target.id, title: "Stale title hint"))
                ]),
                task
            ]),
            .attachment(id: UUID(), attachmentId: attachmentID, displaySize: .small),
            .table(id: UUID(), data: TableData(rows: [["Left", "Right"]])),
            .sketch(id: UUID(), sketchData: SketchPayload()),
            .latex(id: UUID(), expression: "x^2")
        ])
        let payload = write(noteID: note.id, document: document)
        let ocr = "Current OCR attachment text"
        // The attachment arrives after capture and must be read from the writer transaction.
        try database.inTransaction { conn in
            try conn.run(
                """
                INSERT INTO attachments
                    (id, note_id, kind, filename, mime_type, ut_type_identifier,
                     byte_size, relative_path, ocr_text, created_at)
                VALUES (?, ?, 'image', 'fixture.png', 'image/png', NULL, 1, 'fixture.png', ?, 1000);
                """,
                params: [.uuid(attachmentID), .uuid(note.id), .text(ocr)]
            )
        }
        guard case .committed(let receipt, _) = notes.saveEditorContent(payload) else {
            return XCTFail("Expected primary content and derived indexes to commit.")
        }
        let stored = try XCTUnwrap(notes.fetchNote(id: note.id))
        XCTAssertEqual(stored.document, document)
        XCTAssertEqual(stored.title, "Committed title")
        XCTAssertEqual(stored.tags, ["delivery"])
        XCTAssertTrue(stored.hasChecklist && stored.hasAttachments && stored.hasLinks)
        XCTAssertTrue(stored.hasTables && stored.hasSketches && stored.hasMath)
        XCTAssertEqual(stored.thumbnailAttachmentId, attachmentID)
        XCTAssertEqual(receipt.ticket, payload.ticket)
        XCTAssertEqual(receipt.content, projection(stored))
        XCTAssertEqual(receipt.committedAt.timeIntervalSince1970, stored.updatedAt.timeIntervalSince1970)
        XCTAssertEqual(
            receipt.changes, [.body, .title, .tags, .outgoingLinks, .tasks, .attachmentMetrics]
        )
        XCTAssertEqual(
            try ftsRows(note.id),
            [[stored.title, stored.plainText, stored.tags.joined(separator: " "), ocr]]
        )
        let links = try notes.fetchOutgoingLinks(for: note.id)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.targetNoteId, target.id)
        XCTAssertEqual(links.first?.targetTitle, target.title)
        let indexed = try notes.fetchIndexedTasks().filter { $0.noteId == note.id }
        XCTAssertEqual(indexed.count, 1)
        let indexedTask = try XCTUnwrap(indexed.first)
        XCTAssertEqual(indexedTask.paragraphId, task.id)
        XCTAssertEqual(indexedTask.noteTitle, stored.title)
        XCTAssertEqual(indexedTask.title, task.plainText)
        XCTAssertEqual(indexedTask.indentLevel, task.indentLevel)
        XCTAssertEqual(indexedTask.dueDate, due)
        XCTAssertTrue(indexedTask.hasTime && indexedTask.isFlagged)
        XCTAssertEqual(indexedTask.priority, .high)
        XCTAssertFalse(indexedTask.isChecked)

        let unchanged = write(noteID: note.id, document: document, sequence: 2)
        guard case .committed(let repeatedReceipt, _) = notes.saveEditorContent(unchanged) else {
            return XCTFail("Expected an unchanged content write to commit.")
        }
        // Existing tasks still invalidate because their queries depend on note.updated_at.
        XCTAssertEqual(repeatedReceipt.changes, [.tasks])
    }

    func testLatePrimaryStatementFailureReturnsUnconfirmedAndRollsBackIndexes() throws {
        let oldTarget = try notes.createNote(document: .fromPlainText("Old target"))
        let newTarget = try notes.createNote(document: .fromPlainText("New target"))
        let source = try notes.createNote(document: indexedDocument(
            title: "Before", target: oldTarget, taskTitle: "Old task"
        ))
        let payload = write(noteID: source.id, document: indexedDocument(
            title: "After", target: newTarget, taskTitle: "New task"
        ))
        try assertPrimaryFailure(payload) { conn in
            try conn.run(
                """
                CREATE TRIGGER editor_fail_task_publication
                BEFORE INSERT ON note_tasks_index
                WHEN NEW.note_id = '\(source.id.uuidString)'
                BEGIN
                    SELECT RAISE(ABORT, 'editor task publication failure');
                END;
                """
            )
        }
    }

    func testOuterCommitFailureNeverReturnsDurableReceipt() throws {
        let oldTarget = try notes.createNote(document: .fromPlainText("Old target"))
        let newTarget = try notes.createNote(document: .fromPlainText("New target"))
        let source = try notes.createNote(document: indexedDocument(
            title: "Before", target: oldTarget, taskTitle: "Old task"
        ))
        let payload = write(noteID: source.id, document: indexedDocument(
            title: "After", target: newTarget, taskTitle: "New task"
        ))
        try assertPrimaryFailure(payload) { conn in
            try conn.run("CREATE TABLE editor_commit_parent (id INTEGER PRIMARY KEY);")
            try conn.run(
                """
                CREATE TABLE editor_commit_probe (
                    note_id TEXT PRIMARY KEY,
                    parent_id INTEGER REFERENCES editor_commit_parent(id)
                        DEFERRABLE INITIALLY DEFERRED
                );
                """
            )
            try conn.run(
                """
                CREATE TRIGGER editor_fail_outer_commit
                AFTER UPDATE OF document_json ON notes
                WHEN NEW.id = '\(source.id.uuidString)'
                BEGIN
                    INSERT INTO editor_commit_probe (note_id, parent_id) VALUES (NEW.id, 42);
                END;
                """
            )
        }
        let probeCount = try database.read { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM editor_commit_probe;")
        }
        XCTAssertEqual(probeCount, 0)
    }
}
