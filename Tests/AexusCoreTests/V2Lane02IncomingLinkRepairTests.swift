import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02IncomingLinkRepairTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: NoteRepository!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02IncomingRepair-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("repair.sqlite"))
        repository = NoteRepository(
            database: database,
            attachmentStore: AttachmentStore(
                baseURL: directory,
                attachmentsRootURL: directory.appendingPathComponent("Attachments", isDirectory: true)
            )
        )
    }

    override func tearDownWithError() throws {
        repository = nil
        database = nil
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        directory = nil
    }

    func testInputFailureStaysPendingUntilSuccessfulFullRepair() throws {
        let folderID = try repository.defaultNotesFolder().id
        let target = try repository.createNote(inFolder: folderID, title: "Input repair destination")
        let source = try repository.createNote(
            inFolder: folderID, document: .fromPlainText("Input source\n[[Input repair destination]]")
        )
        let before = try indexRows()
        let malformedFolderID = "incoming-repair-non-uuid-folder"
        try database.inTransaction { conn in
            try conn.run(
                "INSERT INTO folders (id, name, created_at, updated_at) VALUES (?, 'Malformed folder', ?, ?);",
                params: [.text(malformedFolderID), .date(Date()), .date(Date())]
            )
            try conn.run(
                "UPDATE notes SET folder_id = ? WHERE id = ?;",
                params: [.text(malformedFolderID), .uuid(source.id)]
            )
        }

        let failure = try requireFailure(
            repository.editorIncomingLinkFollowup(noteID: target.id, titleHint: target.title),
            stage: .incomingLinkInput
        )
        XCTAssertTrue(failure.description.contains(malformedFolderID))
        XCTAssertLessThanOrEqual(failure.description.utf8.count, 2_048)
        XCTAssertTrue(repository.hasPendingIncomingLinkRepair)
        XCTAssertEqual(repository.pendingIncomingLinkRepairFailure, failure)
        XCTAssertEqual(try indexRows(), before)
        _ = try requireFailure(repository.repairPendingIncomingLinks(), stage: .incomingLinkInput)
        XCTAssertTrue(repository.hasPendingIncomingLinkRepair)

        try database.perform { conn in
            try conn.run(
                "UPDATE notes SET folder_id = ? WHERE id = ?;",
                params: [.uuid(folderID), .uuid(source.id)]
            )
        }
        XCTAssertEqual(repository.repairPendingIncomingLinks(), .complete)
        XCTAssertFalse(repository.hasPendingIncomingLinkRepair)
        XCTAssertNil(repository.pendingIncomingLinkRepairFailure)
        XCTAssertEqual(repository.repairPendingIncomingLinks(), .notRequired)
        XCTAssertEqual(try indexRows(), before)
    }

    func testPublicationRollbackAndTargetedSuccessKeepRepairUntilExplicitPassWithoutBodySave() throws {
        let folderID = try repository.defaultNotesFolder().id
        let target = try repository.createNote(inFolder: folderID, title: "Publication repair destination")
        let first = try repository.createNote(
            inFolder: folderID,
            document: .fromPlainText("First source\n[[Publication repair destination]]")
        )
        _ = try repository.createNote(
            inFolder: folderID,
            document: .fromPlainText("Second source\n[[Publication repair destination]]")
        )
        try markIndexStale()
        let stale = try indexRows()
        XCTAssertEqual(stale.count, 2)
        try installPublicationFailure(sourceRawID: first.id.uuidString)
        let failure = try requireFailure(
            repository.editorIncomingLinkFollowup(noteID: target.id, titleHint: target.title),
            stage: .incomingLinkPublication
        )
        XCTAssertEqual(try indexRows(), stale)
        XCTAssertEqual(repository.pendingIncomingLinkRepairFailure, failure)

        try removePublicationFailure()
        XCTAssertEqual(
            repository.editorIncomingLinkFollowup(noteID: target.id, titleHint: target.title), .complete
        )
        XCTAssertTrue(repository.hasPendingIncomingLinkRepair)
        XCTAssertEqual(repository.pendingIncomingLinkRepairFailure, failure)
        XCTAssertEqual(repository.editorIncomingLinkFollowup(noteID: target.id, titleHint: nil), .notRequired)
        XCTAssertTrue(repository.hasPendingIncomingLinkRepair)

        try markIndexStale()
        let beforeNotes = try repository.fetchAllNotes(includeDeleted: true)
            .sorted { $0.id.uuidString < $1.id.uuidString }
        try database.perform { conn in
            try conn.execute(
                """
                CREATE TRIGGER v2_incoming_reject_note_updates
                BEFORE UPDATE ON notes
                BEGIN
                    SELECT RAISE(ABORT, 'incoming repair must not resave note content');
                END;
                """
            )
        }
        XCTAssertEqual(repository.repairPendingIncomingLinks(), .complete)
        XCTAssertFalse(repository.hasPendingIncomingLinkRepair)
        XCTAssertNil(repository.pendingIncomingLinkRepairFailure)
        let repaired = try indexRows()
        XCTAssertEqual(repaired.count, 2)
        XCTAssertTrue(repaired.allSatisfy { $0.title == target.title && $0.context != "stale context" })
        let afterNotes = try repository.fetchAllNotes(includeDeleted: true)
            .sorted { $0.id.uuidString < $1.id.uuidString }
        XCTAssertEqual(afterNotes, beforeNotes)
    }

    func testFullRepairPreservesCaseVariantAndLowercaseOnlySourceKeys() throws {
        let folderID = try repository.defaultNotesFolder().id
        let first = try repository.createNote(inFolder: folderID, title: "Uppercase source destination")
        let second = try repository.createNote(inFolder: folderID, title: "Lowercase twin destination")
        let third = try repository.createNote(inFolder: folderID, title: "Lowercase only destination")
        let upperRawID = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let lowerRawID = upperRawID.lowercased()
        let onlyLowerRawID = "abcdefab-cdef-abcd-efab-cdefabcdefab"
        let fixtures = [
            (rawID: upperRawID, title: "Upper source", target: first),
            (rawID: lowerRawID, title: "Lower twin", target: second),
            (rawID: onlyLowerRawID, title: "Lower source", target: third)
        ]
        try database.inTransaction { conn in
            for fixture in fixtures {
                try insertSource(
                    rawID: fixture.rawID, folderID: folderID, title: fixture.title,
                    reference: fixture.target.title, on: conn
                )
                try insertStaleLink(sourceRawID: fixture.rawID, targetID: first.id, on: conn)
            }
        }
        try installPublicationFailure(sourceRawID: upperRawID)
        _ = try requireFailure(
            repository.editorIncomingLinkFollowup(noteID: first.id, titleHint: first.title),
            stage: .incomingLinkPublication
        )
        try removePublicationFailure()

        XCTAssertEqual(repository.repairPendingIncomingLinks(), .complete)
        XCTAssertFalse(repository.hasPendingIncomingLinkRepair)
        let rows = try indexRows()
        XCTAssertEqual(rows.count, fixtures.count)
        for fixture in fixtures {
            let links = rows.filter { $0.sourceID == fixture.rawID }
            XCTAssertEqual(links.map(\.targetID), [fixture.target.id.uuidString])
            XCTAssertEqual(links.map(\.title), [fixture.target.title])
            XCTAssertTrue(links.allSatisfy { $0.context != "stale context" })
        }
        let storedSourceIDs = try database.read { conn in
            try conn.query("SELECT id FROM notes WHERE has_links = 1 ORDER BY id;") { $0.string(0) }
        }
        XCTAssertEqual(Set(storedSourceIDs), Set(fixtures.map { $0.rawID }))
    }

    func testLaterRepairPageFailureRollsBackEarlierPages() throws {
        let folderID = try repository.defaultNotesFolder().id
        let target = try repository.createNote(inFolder: folderID, title: "Paged repair destination")
        let rawIDs = (0..<130).map { index in
            "10000000-0000-0000-0000-" + String(format: "%012d", Int32(index))
        }
        try database.inTransaction { conn in
            for (index, rawID) in rawIDs.enumerated() {
                try insertSource(
                    rawID: rawID, folderID: folderID, title: "Paged source \(index)",
                    reference: target.title, on: conn
                )
                try insertStaleLink(sourceRawID: rawID, targetID: target.id, on: conn)
            }
        }
        let stale = try indexRows()
        XCTAssertEqual(stale.count, 130)
        try installPublicationFailure(sourceRawID: try XCTUnwrap(rawIDs.last))
        _ = try requireFailure(
            repository.editorIncomingLinkFollowup(noteID: target.id, titleHint: target.title),
            stage: .incomingLinkPublication
        )
        _ = try requireFailure(repository.repairPendingIncomingLinks(), stage: .incomingLinkPublication)
        XCTAssertTrue(repository.hasPendingIncomingLinkRepair)
        XCTAssertEqual(try indexRows(), stale)

        try removePublicationFailure()
        XCTAssertEqual(repository.repairPendingIncomingLinks(), .complete)
        XCTAssertFalse(repository.hasPendingIncomingLinkRepair)
        let repaired = try indexRows()
        XCTAssertEqual(repaired.count, 130)
        XCTAssertEqual(Set(repaired.map(\.sourceID)), Set(rawIDs))
        XCTAssertTrue(repaired.allSatisfy { $0.title == target.title && $0.context != "stale context" })
    }

    func testDeferredCommitFailureIsNotMisreportedAsPublication() throws {
        let folderID = try repository.defaultNotesFolder().id
        let target = try repository.createNote(inFolder: folderID, title: "Commit repair destination")
        let source = try repository.createNote(
            inFolder: folderID, document: .fromPlainText("Commit source\n[[Commit repair destination]]")
        )
        try markIndexStale()
        let stale = try indexRows()
        try database.perform { conn in
            try conn.execute(
                """
                CREATE TABLE v2_incoming_deferred_guard (
                    note_id TEXT NOT NULL REFERENCES notes(id) DEFERRABLE INITIALLY DEFERRED
                );
                CREATE TRIGGER v2_incoming_fail_commit
                AFTER INSERT ON note_links
                WHEN NEW.source_note_id = '\(source.id.uuidString)'
                BEGIN
                    INSERT INTO v2_incoming_deferred_guard (note_id)
                    VALUES ('v2-incoming-nonexistent-note');
                END;
                """
            )
        }
        _ = try requireFailure(
            repository.editorIncomingLinkFollowup(noteID: target.id, titleHint: target.title),
            stage: .incomingLinkAcquisitionOrCommit
        )
        XCTAssertTrue(repository.hasPendingIncomingLinkRepair)
        XCTAssertEqual(try indexRows(), stale)
        _ = try requireFailure(
            repository.repairPendingIncomingLinks(), stage: .incomingLinkAcquisitionOrCommit
        )
        XCTAssertEqual(try indexRows(), stale)
        let guardRows = try database.read { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM v2_incoming_deferred_guard;")
        }
        XCTAssertEqual(guardRows, 0)

        try database.perform { try $0.execute("DROP TRIGGER v2_incoming_fail_commit;") }
        XCTAssertEqual(repository.repairPendingIncomingLinks(), .complete)
        XCTAssertFalse(repository.hasPendingIncomingLinkRepair)
        XCTAssertEqual(try indexRows().map(\.title), [target.title])
    }

    func testCommittedEditorReceiptKeepsIncomingFailureSeparateFromDurableContent() throws {
        let observerDatabase = try DatabaseManager(databaseURL: directory.appendingPathComponent("repair.sqlite"))
        let observer = NoteRepository(database: observerDatabase, attachmentStore: repository.attachmentStore)
        let folderID = try repository.defaultNotesFolder().id
        let epoch = UUID()
        let stages: [EditorWriteFailure.Stage] = [.incomingLinkInput, .incomingLinkPublication]

        for (index, expectedStage) in stages.enumerated() {
            XCTAssertFalse(repository.hasPendingIncomingLinkRepair)
            let newTitle = "Integrated renamed target \(index)"
            let target = try repository.createNote(
                inFolder: folderID, document: .fromPlainText("Integrated original target \(index)\nOld body")
            )
            let source = try repository.createNote(
                inFolder: folderID, document: .fromPlainText("Integrated source \(index)\n[[\(newTitle)]]")
            )
            XCTAssertTrue(source.hasLinks)
            XCTAssertTrue(try observer.fetchOutgoingLinks(for: source.id).isEmpty)
            let malformedFolderID = "incoming-integrated-invalid-folder-\(index)"
            if expectedStage == .incomingLinkInput {
                try database.inTransaction { conn in
                    try conn.run(
                        "INSERT INTO folders (id, name, created_at, updated_at) VALUES (?, 'Invalid source folder', ?, ?);",
                        params: [.text(malformedFolderID), .date(Date()), .date(Date())]
                    )
                    try conn.run(
                        "UPDATE notes SET folder_id = ? WHERE id = ?;",
                        params: [.text(malformedFolderID), .uuid(source.id)]
                    )
                }
            } else {
                try installPublicationFailure(sourceRawID: source.id.uuidString)
            }

            let marker = "incomingrepairmarker\(index)"
            let document = NoteDocument.fromPlainText("\(newTitle)\n\(marker)")
            let ticket = EditorWriteTicket(storeEpoch: epoch, sequence: UInt64(index + 1), noteID: target.id)
            let write = EditorContentWrite(
                ticket: ticket, document: document,
                retainedCostBytes: try NoteRepository.makeEncoder().encode(document).count
            )
            let outcome = repository.saveEditorContent(write)
            guard case .committed(let receipt, incoming: .failed(let failure)) = outcome else {
                XCTFail("Expected durable content with an incoming-link failure, received \(outcome)")
                return
            }
            XCTAssertEqual(receipt.ticket, ticket)
            XCTAssertTrue(receipt.changes.contains(.body))
            XCTAssertTrue(receipt.changes.contains(.title))
            XCTAssertEqual(failure.stage, expectedStage)
            XCTAssertTrue(repository.hasPendingIncomingLinkRepair)
            XCTAssertEqual(repository.pendingIncomingLinkRepairFailure, failure)

            let committed = try XCTUnwrap(observer.fetchNote(id: target.id))
            XCTAssertEqual(committed.document, document)
            XCTAssertEqual(committed.title, newTitle)
            XCTAssertTrue(committed.plainText.contains(marker))
            XCTAssertFalse(committed.hasLinks)
            XCTAssertEqual(receipt.content.title, committed.title)
            XCTAssertEqual(receipt.content.plainText, committed.plainText)
            XCTAssertEqual(receipt.content.snippet, committed.snippet)
            XCTAssertEqual(
                receipt.committedAt.timeIntervalSince1970, committed.updatedAt.timeIntervalSince1970,
                accuracy: 0.000_001
            )
            let (ftsRows, indexedCount) = try observerDatabase.read { conn in
                let rows = try conn.query(
                    "SELECT title, plain_text FROM notes_fts WHERE note_id = ?;",
                    params: [.uuid(target.id)]
                ) { [$0.string(0), $0.string(1)] }
                let count = try conn.scalarInt(
                    "SELECT COUNT(*) FROM notes_fts WHERE note_id = ? AND notes_fts MATCH ?;",
                    params: [.uuid(target.id), .text(marker)]
                )
                return (rows, count)
            }
            XCTAssertEqual(ftsRows, [[newTitle, committed.plainText]])
            XCTAssertEqual(indexedCount, 1)
            XCTAssertTrue(try indexRows().filter { $0.sourceID == source.id.uuidString }.isEmpty)

            if expectedStage == .incomingLinkInput {
                try database.perform { conn in
                    try conn.run(
                        "UPDATE notes SET folder_id = ? WHERE id = ?;",
                        params: [.uuid(folderID), .uuid(source.id)]
                    )
                }
            } else {
                try removePublicationFailure()
            }
            let beforeRepair = try XCTUnwrap(observer.fetchNote(id: target.id))
            XCTAssertEqual(beforeRepair, committed)
            XCTAssertEqual(repository.repairPendingIncomingLinks(), .complete)
            XCTAssertFalse(repository.hasPendingIncomingLinkRepair)
            XCTAssertNil(repository.pendingIncomingLinkRepairFailure)
            XCTAssertEqual(try XCTUnwrap(observer.fetchNote(id: target.id)), beforeRepair)
            XCTAssertEqual(try observer.fetchOutgoingLinks(for: source.id).map(\.targetNoteId), [target.id])
        }
    }

    private func requireFailure(
        _ outcome: IncomingLinkFollowup,
        stage: EditorWriteFailure.Stage,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> EditorWriteFailure {
        var value: EditorWriteFailure? = nil
        if case .failed(let failure) = outcome { value = failure }
        let failure = try XCTUnwrap(value, "Expected incoming-link failure", file: file, line: line)
        XCTAssertEqual(failure.stage, stage, file: file, line: line)
        return failure
    }

    private func installPublicationFailure(sourceRawID: String) throws {
        try database.perform { conn in
            try conn.execute(
                """
                CREATE TRIGGER v2_incoming_fail_publication
                BEFORE INSERT ON note_links
                WHEN NEW.source_note_id = '\(sourceRawID)'
                BEGIN
                    SELECT RAISE(ABORT, 'incoming repair publication fixture');
                END;
                """
            )
        }
    }

    private func removePublicationFailure() throws {
        try database.perform { try $0.execute("DROP TRIGGER v2_incoming_fail_publication;") }
    }

    private func markIndexStale() throws {
        try database.perform { conn in
            try conn.run("UPDATE note_links SET target_title = 'stale title', context_snippet = 'stale context';")
        }
    }

    private func insertSource(
        rawID: String, folderID: UUID, title: String, reference: String,
        on conn: DatabaseConnection
    ) throws {
        let plainText = "\(title)\n[[\(reference)]]"
        let document = NoteDocument.fromPlainText(plainText)
        let data = try NoteRepository.makeEncoder().encode(document)
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        try conn.run(
            """
            INSERT INTO notes (
                id, folder_id, title, snippet, document_json, plain_text, has_links, created_at, updated_at
            ) VALUES (?, ?, ?, '', ?, ?, 1, ?, ?);
            """,
            params: [.text(rawID), .uuid(folderID), .text(title), .blob(data), .text(plainText), .date(date), .date(date)]
        )
    }

    private func insertStaleLink(sourceRawID: String, targetID: UUID, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO note_links (source_note_id, target_note_id, target_title, context_snippet)
            VALUES (?, ?, 'stale title', 'stale context');
            """,
            params: [.text(sourceRawID), .uuid(targetID)]
        )
    }

    private struct IndexRow: Equatable {
        let sourceID: String
        let targetID: String
        let title: String
        let context: String
    }

    private func indexRows() throws -> [IndexRow] {
        try database.read { conn in
            try conn.query(
                """
                SELECT source_note_id, target_note_id, target_title, context_snippet
                FROM note_links ORDER BY source_note_id, target_note_id;
                """
            ) { IndexRow(sourceID: $0.string(0), targetID: $0.string(1), title: $0.string(2), context: $0.string(3)) }
        }
    }
}
