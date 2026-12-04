import Dispatch
import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02AtomicityTests: XCTestCase {
    private var directory: URL!
    private var firstDatabase: DatabaseManager!
    private var secondDatabase: DatabaseManager!
    private var attachments: AttachmentStore!
    private var firstRepository: NoteRepository!
    private var secondRepository: NoteRepository!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02Atomicity-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("atomicity.sqlite")
        firstDatabase = try DatabaseManager(databaseURL: databaseURL)
        secondDatabase = try DatabaseManager(databaseURL: databaseURL)
        attachments = AttachmentStore(
            baseURL: directory,
            attachmentsRootURL: directory.appendingPathComponent("Attachments", isDirectory: true)
        )
        firstRepository = NoteRepository(database: firstDatabase, attachmentStore: attachments)
        secondRepository = NoteRepository(database: secondDatabase, attachmentStore: attachments)
    }

    override func tearDownWithError() throws {
        firstRepository = nil
        secondRepository = nil
        firstDatabase = nil
        secondDatabase = nil
        attachments = nil
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        directory = nil
    }

    func testConcurrentPinsPreserveParityAndReturnedStates() throws {
        let first = try XCTUnwrap(firstRepository)
        let second = try XCTUnwrap(secondRepository)
        let folder = try first.defaultNotesFolder()
        let note = try first.createNote(inFolder: folder.id, title: "Concurrent pin fixture")
        let repositories = [first, second]
        let noteId = note.id

        for operationCount in [64, 65] {
            let starting = try XCTUnwrap(first.fetchNote(id: noteId))
            let results = PinResults()
            DispatchQueue.concurrentPerform(iterations: operationCount) { index in
                let repository = repositories[index % repositories.count]
                do { results.record(note: try repository.togglePin(id: noteId)) }
                catch { results.record(error: error) }
            }
            let snapshot = results.snapshot()
            XCTAssertTrue(snapshot.errors.isEmpty, snapshot.errors.joined(separator: "\n"))
            XCTAssertEqual(snapshot.states.count, operationCount)
            XCTAssertEqual(snapshot.ids.count, operationCount)
            XCTAssertEqual(Set(snapshot.ids), Set([noteId]))
            let expectedPinnedResults = starting.isPinned ? operationCount / 2 : (operationCount + 1) / 2
            XCTAssertEqual(snapshot.states.filter { $0 }.count, expectedPinnedResults)
            let expectedFinalState = operationCount.isMultiple(of: 2) ? starting.isPinned : !starting.isPinned
            let finalFromFirst = try XCTUnwrap(first.fetchNote(id: noteId))
            let finalFromSecond = try XCTUnwrap(second.fetchNote(id: noteId))
            XCTAssertEqual(finalFromFirst.isPinned, expectedFinalState)
            XCTAssertEqual(finalFromSecond.isPinned, expectedFinalState)
            XCTAssertEqual(finalFromFirst, finalFromSecond)
        }
    }

    func testPinPreservesMissingLockedAndDeletedBehavior() throws {
        let first = try XCTUnwrap(firstRepository)
        let second = try XCTUnwrap(secondRepository)
        let database = try XCTUnwrap(firstDatabase)
        let missingId = UUID()
        XCTAssertThrowsError(try first.togglePin(id: missingId)) { error in
            guard case RepositoryError.noteNotFound(let actualId) = error else {
                XCTFail("Expected noteNotFound, received \(error)")
                return
            }
            XCTAssertEqual(actualId, missingId)
        }

        let folder = try first.defaultNotesFolder()
        let locked = try first.createNote(inFolder: folder.id, title: "Locked pin fixture")
        let deleted = try first.createNote(inFolder: folder.id, title: "Deleted pin fixture")
        let deletedAt = Date(timeIntervalSince1970: 1_700_000_000)
        try database.inTransaction { connection in
            try connection.run("UPDATE notes SET is_locked = 1 WHERE id = ?;", params: [.uuid(locked.id)])
            try connection.run(
                "UPDATE notes SET is_deleted = 1, deleted_at = ? WHERE id = ?;",
                params: [.date(deletedAt), .uuid(deleted.id)]
            )
        }
        for id in [locked.id, deleted.id] {
            let original = try XCTUnwrap(first.fetchNote(id: id))
            XCTAssertFalse(original.isPinned)
            let pinned = try first.togglePin(id: id)
            var expectedPinned = original
            expectedPinned.isPinned = true
            expectedPinned.updatedAt = pinned.updatedAt
            XCTAssertEqual(pinned, expectedPinned)
            // SQLite stores Unix seconds; require that exact round-trip representation.
            var expectedStoredPinned = pinned
            expectedStoredPinned.updatedAt = Date(timeIntervalSince1970: pinned.updatedAt.timeIntervalSince1970)
            XCTAssertEqual(try XCTUnwrap(second.fetchNote(id: id)), expectedStoredPinned)
            let unpinned = try second.togglePin(id: id)
            var expectedUnpinned = original
            expectedUnpinned.isPinned = false
            expectedUnpinned.updatedAt = unpinned.updatedAt
            XCTAssertEqual(unpinned, expectedUnpinned)
            var expectedStoredUnpinned = unpinned
            expectedStoredUnpinned.updatedAt = Date(timeIntervalSince1970: unpinned.updatedAt.timeIntervalSince1970)
            XCTAssertEqual(try XCTUnwrap(first.fetchNote(id: id)), expectedStoredUnpinned)
        }
        let lockedAfter = try XCTUnwrap(first.fetchNote(id: locked.id))
        XCTAssertTrue(lockedAfter.isLocked)
        XCTAssertFalse(lockedAfter.isDeleted)
        XCTAssertTrue(lockedAfter.document.segments.isEmpty)
        XCTAssertTrue(lockedAfter.snippet.isEmpty)
        XCTAssertTrue(lockedAfter.tags.isEmpty)
        let deletedAfter = try XCTUnwrap(first.fetchNote(id: deleted.id))
        XCTAssertTrue(deletedAfter.isDeleted)
        XCTAssertFalse(deletedAfter.isLocked)
        XCTAssertEqual(deletedAfter.deletedAt, deletedAt)
    }

    func testPurgeUsesStrictCutoffAndCleansOnlyDeletedAttachments() throws {
        let repository = try XCTUnwrap(firstRepository)
        let reader = try XCTUnwrap(secondRepository)
        let database = try XCTUnwrap(firstDatabase)
        let store = try XCTUnwrap(attachments)
        let folder = try repository.defaultNotesFolder()
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        let cases: [(name: String, isDeleted: Bool, deletedAt: Date?)] = [
            ("Expired", true, cutoff.addingTimeInterval(-1)),
            ("At cutoff", true, cutoff),
            ("Recent", true, cutoff.addingTimeInterval(1)),
            ("Without deletion date", true, nil),
            ("Active", false, cutoff.addingTimeInterval(-1))
        ]
        var fixtures: [(note: Note, attachment: Attachment, payload: Data)] = []
        for entry in cases {
            let note = try repository.createNote(inFolder: folder.id, title: entry.name)
            let payload = Data("Attachment for \(entry.name)".utf8)
            let attachment = try store.saveData(
                payload, noteId: note.id, filename: "marker.txt", kind: .file, mimeType: "text/plain"
            )
            try repository.saveAttachment(attachment)
            fixtures.append((note, attachment, payload))
        }
        try database.inTransaction { connection in
            for (entry, fixture) in zip(cases, fixtures) {
                try connection.run(
                    "UPDATE notes SET is_deleted = ?, deleted_at = ? WHERE id = ?;",
                    params: [.bool(entry.isDeleted), .optionalDate(entry.deletedAt), .uuid(fixture.note.id)]
                )
            }
        }
        let expired = fixtures[0]
        XCTAssertEqual(try repository.purgeDeletedNotes(olderThanDays: 30, now: now), 1)
        XCTAssertNil(try reader.fetchNote(id: expired.note.id))
        XCTAssertTrue(try reader.fetchAttachments(for: expired.note.id).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directoryURL(for: expired.note.id).path))
        let expiredFTSCount = try database.read { connection in
            try connection.scalarInt(
                "SELECT COUNT(*) FROM notes_fts WHERE note_id = ?;", params: [.uuid(expired.note.id)]
            )
        }
        XCTAssertEqual(expiredFTSCount, 0)
        for (entry, fixture) in zip(cases.dropFirst(), fixtures.dropFirst()) {
            let survivor = try XCTUnwrap(reader.fetchNote(id: fixture.note.id))
            XCTAssertEqual(survivor.isDeleted, entry.isDeleted)
            XCTAssertEqual(survivor.deletedAt, entry.deletedAt)
            XCTAssertEqual(try reader.fetchAttachments(for: fixture.note.id).map(\.id), [fixture.attachment.id])
            XCTAssertEqual(try store.readData(for: fixture.attachment), fixture.payload)
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.directoryURL(for: fixture.note.id).path))
        }
        let survivingIds = try reader.fetchAllNotes(includeDeleted: true).map(\.id)
        XCTAssertEqual(Set(survivingIds), Set(fixtures.dropFirst().map { $0.note.id }))
        XCTAssertEqual(try repository.purgeDeletedNotes(olderThanDays: 30, now: now), 0)
    }

    func testIncomingRefreshReadFailurePropagatesAfterPrimarySaveCommit() throws {
        let db = try XCTUnwrap(firstDatabase)
        let notes = try XCTUnwrap(firstRepository)
        let folderID = try notes.defaultNotesFolder().id
        var target = try notes.createNote(
            inFolder: folderID, document: .fromPlainText("Original target\nOriginal body")
        )
        let source = try notes.createNote(
            inFolder: folderID, document: .fromPlainText("Source\n[[Renamed target]]")
        )
        XCTAssertTrue(source.hasLinks)
        let malformedFolderID = "v2-lane02-not-a-uuid"
        try db.inTransaction { conn in
            try conn.run(
                "INSERT INTO folders (id, name, created_at, updated_at) VALUES (?, 'Malformed source folder', ?, ?);",
                params: [.text(malformedFolderID), .date(Date()), .date(Date())]
            )
            try conn.run(
                "UPDATE notes SET folder_id = ? WHERE id = ?;",
                params: [.text(malformedFolderID), .uuid(source.id)]
            )
        }
        target.document = .fromPlainText("Renamed target\nCommitted body")
        XCTAssertThrowsError(try notes.saveNote(target)) { error in
            guard let databaseError = error as? DatabaseError,
                  case .invalidData(let message) = databaseError else {
                XCTFail("Expected source mapping failure, received \(error)")
                return
            }
            XCTAssertTrue(message.contains(malformedFolderID))
        }
        let committed = try XCTUnwrap(notes.fetchNote(id: target.id))
        XCTAssertEqual(committed.title, "Renamed target")
        XCTAssertTrue(committed.plainText.contains("Committed body"))
        XCTAssertEqual(committed.folderId, folderID)
        XCTAssertFalse(committed.hasLinks)
    }

    func testIncomingRefreshPublicationFailureRollsBackAndPreservesSaveSuccess() throws {
        let db = try XCTUnwrap(firstDatabase)
        let notes = try XCTUnwrap(firstRepository)
        let folderID = try notes.defaultNotesFolder().id
        let existing = try notes.createNote(
            inFolder: folderID, document: .fromPlainText("Existing target\nExisting body")
        )
        var target = try notes.createNote(
            inFolder: folderID, document: .fromPlainText("Original target\nOriginal body")
        )
        let source = try notes.createNote(
            inFolder: folderID, document: .fromPlainText("Source\n[[Existing target]]\n[[Renamed target]]")
        )
        let before = try notes.fetchOutgoingLinks(for: source.id)
        XCTAssertEqual(before.map(\.targetNoteId), [existing.id])
        try db.perform { conn in
            try conn.execute(
                """
                CREATE TRIGGER v2_lane02_reject_incoming_index
                BEFORE INSERT ON note_links
                WHEN NEW.source_note_id = '\(source.id.uuidString)'
                BEGIN
                    SELECT RAISE(ABORT, 'v2 lane02 incoming index failure');
                END;
                """
            )
        }
        target.document = .fromPlainText("Renamed target\nCommitted body")
        let saved = try notes.saveNote(target)
        XCTAssertEqual(saved.title, "Renamed target")
        XCTAssertFalse(saved.hasLinks)
        let committed = try XCTUnwrap(notes.fetchNote(id: target.id))
        XCTAssertEqual(committed.title, "Renamed target")
        XCTAssertTrue(committed.plainText.contains("Committed body"))
        let after = try notes.fetchOutgoingLinks(for: source.id)
        XCTAssertEqual(after.map(\.targetNoteId), before.map(\.targetNoteId))
        XCTAssertEqual(after.map(\.targetTitle), before.map(\.targetTitle))
        XCTAssertEqual(after.map(\.contextSnippet), before.map(\.contextSnippet))
        try db.perform { try $0.execute("DROP TRIGGER v2_lane02_reject_incoming_index;") }
        var retrigger = saved
        retrigger.document = .fromPlainText("Temporary target title")
        retrigger = try notes.saveNote(retrigger)
        retrigger.document = .fromPlainText("Renamed target\nCommitted body")
        _ = try notes.saveNote(retrigger)
        let refreshed = try notes.fetchOutgoingLinks(for: source.id)
        XCTAssertEqual(Set(refreshed.map(\.targetNoteId)), Set([existing.id, target.id]))
    }

    private final class PinResults: @unchecked Sendable {
        private let lock = NSLock()
        private var states: [Bool] = []
        private var ids: [UUID] = []
        private var errors: [String] = []

        func record(note: Note) {
            lock.lock()
            defer { lock.unlock() }
            states.append(note.isPinned)
            ids.append(note.id)
        }

        func record(error: any Error) {
            lock.lock()
            defer { lock.unlock() }
            errors.append(String(describing: error))
        }

        func snapshot() -> (states: [Bool], ids: [UUID], errors: [String]) {
            lock.lock()
            defer { lock.unlock() }
            return (states, ids, errors)
        }
    }
}
