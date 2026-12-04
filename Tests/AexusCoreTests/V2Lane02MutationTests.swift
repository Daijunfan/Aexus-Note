import Dispatch
import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02MutationTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var otherDatabase: DatabaseManager!
    private var notes: NoteRepository!
    private var otherNotes: NoteRepository!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02Mutation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("mutations.sqlite")
        database = try DatabaseManager(databaseURL: url)
        otherDatabase = try DatabaseManager(databaseURL: url)
        let store = AttachmentStore(
            baseURL: directory,
            attachmentsRootURL: directory.appendingPathComponent("Attachments", isDirectory: true)
        )
        notes = NoteRepository(database: database, attachmentStore: store)
        otherNotes = NoteRepository(database: otherDatabase, attachmentStore: store)
    }

    override func tearDownWithError() throws {
        notes = nil
        otherNotes = nil
        database = nil
        otherDatabase = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func history(noteId: UUID, text: String) throws -> NoteVersion {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return NoteVersion(
            noteId: noteId,
            title: "Ignored stored snapshot title",
            documentJSON: try encoder.encode(NoteDocument.fromPlainText(text)),
            plainText: "Ignored stored snapshot plaintext"
        )
    }

    private func structuredTargets(_ document: NoteDocument) -> Set<UUID> {
        var result = Set<UUID>()
        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs {
                for run in paragraph.runs {
                    if case .note(let id, _)? = run.link { result.insert(id) }
                }
            }
        }
        return result
    }

    func testConcurrentConnectionMutationsPreserveDocumentAndIndex() throws {
        let first = try XCTUnwrap(notes)
        let second = try XCTUnwrap(otherNotes)
        let source = try first.createNote(document: .fromPlainText("Source\nUnrelated body"))
        var targetIds: [UUID] = []
        for index in 0..<24 {
            let target = try first.createNote(document: .fromPlainText("Unique target \(index)"))
            targetIds.append(target.id)
        }
        let targets = targetIds
        let repositories = [first, second]
        let sourceId = source.id

        for connected in [true, false] {
            let results = MutationResults()
            DispatchQueue.concurrentPerform(iterations: targets.count) { index in
                do {
                    let changed = try repositories[index % repositories.count].setNoteConnection(
                        from: sourceId, to: targets[index], connected: connected
                    )
                    results.record(changed: changed)
                } catch {
                    results.record(error: error)
                }
            }
            let result = results.snapshot()
            XCTAssertTrue(result.errors.isEmpty, result.errors.joined(separator: "\n"))
            XCTAssertEqual(result.changed.count, targets.count)
            XCTAssertTrue(result.changed.allSatisfy { $0 })
            let saved = try XCTUnwrap(first.fetchNote(id: sourceId))
            XCTAssertEqual(saved, try XCTUnwrap(second.fetchNote(id: sourceId)))
            let expected = connected ? Set(targets) : Set<UUID>()
            XCTAssertEqual(structuredTargets(saved.document), expected)
            XCTAssertEqual(Set(try first.fetchOutgoingLinks(for: sourceId).map(\.targetNoteId)), expected)
            XCTAssertTrue(saved.plainText.contains("Unrelated body"))
            XCTAssertFalse(try first.setNoteConnection(
                from: sourceId, to: targets[0], connected: connected
            ))
        }
    }

    func testMoveFolderPreservesMappedMetadataAndValidation() throws {
        let parentA = try notes.createFolder(name: "Parent A")
        let parentB = try notes.createFolder(name: "Parent B")
        let moving = try notes.createFolder(name: "Moving", parentId: parentA.id)
        let child = try notes.createFolder(name: "Child", parentId: moving.id)
        try database.inTransaction { conn in
            try conn.run(
                """
                UPDATE folders SET name = '  Raw folder name  ', icon = '  custom.icon  ',
                    color_hex = 'legacy-color', sort_order = 37,
                    sort_preference = 'unknown-future-sort', created_at = 1000, updated_at = 2000
                WHERE id = ?;
                """,
                params: [.uuid(moving.id)]
            )
        }
        let before = try XCTUnwrap(notes.fetchFolder(id: moving.id))
        try notes.moveFolder(id: moving.id, newParentId: parentB.id)
        let after = try XCTUnwrap(otherNotes.fetchFolder(id: moving.id))
        var expected = before
        expected.parentId = parentB.id
        expected.updatedAt = after.updatedAt
        XCTAssertEqual(after, expected)
        let rawPreference: String? = try database.read { conn in
            try conn.queryOne(
                "SELECT sort_preference FROM folders WHERE id = ?;",
                params: [.uuid(moving.id)]
            ) { $0.optionalString(0) } ?? nil
        }
        XCTAssertNil(rawPreference)

        for invalidParent in [moving.id, child.id] {
            XCTAssertThrowsError(try notes.moveFolder(id: moving.id, newParentId: invalidParent)) { error in
                guard case RepositoryError.folderCycleDetected = error else {
                    XCTFail("Expected folder cycle, received \(error)")
                    return
                }
            }
            XCTAssertEqual(try XCTUnwrap(notes.fetchFolder(id: moving.id)), after)
        }
        let missingParent = UUID()
        XCTAssertThrowsError(try notes.moveFolder(id: moving.id, newParentId: missingParent)) { error in
            guard case RepositoryError.folderNotFound(let id) = error else {
                XCTFail("Expected missing parent, received \(error)")
                return
            }
            XCTAssertEqual(id, missingParent)
        }
        let missingSource = UUID()
        XCTAssertThrowsError(try notes.moveFolder(id: missingSource, newParentId: missingParent)) { error in
            guard case RepositoryError.folderNotFound(let id) = error else {
                XCTFail("Expected missing source, received \(error)")
                return
            }
            XCTAssertEqual(id, missingSource)
        }
        XCTAssertEqual(try XCTUnwrap(notes.fetchFolder(id: moving.id)), after)
        try notes.moveFolder(id: moving.id, newParentId: nil)
        XCTAssertNil(try XCTUnwrap(notes.fetchFolder(id: moving.id)).parentId)
    }

    func testRestoreUsesWriterCurrentMetadataAfterSnapshot() throws {
        let current = try notes.createNote(document: .fromPlainText("Current\nCurrent body"))
        let destination = try notes.createFolder(name: "Destination")
        let version = try history(noteId: current.id, text: "Historical\nRestored body")
        try database.perform { conn in
            try conn.execute(
                """
                CREATE TRIGGER v2_lane02_restore_metadata
                AFTER INSERT ON note_versions
                WHEN NEW.note_id = '\(current.id.uuidString)' AND NEW.reason = 'Before Restore'
                BEGIN
                    UPDATE notes SET folder_id = '\(destination.id.uuidString)',
                        is_pinned = 1, is_quick_note = 1, is_deleted = 1, deleted_at = 1234,
                        sort_order = 77, created_at = 1000, updated_at = 2000
                    WHERE id = NEW.note_id;
                END;
                """
            )
        }
        let saved = try notes.restoreVersion(version)
        XCTAssertEqual(saved.folderId, destination.id)
        XCTAssertTrue(saved.isPinned)
        XCTAssertTrue(saved.isQuickNote)
        XCTAssertTrue(saved.isDeleted)
        XCTAssertEqual(saved.deletedAt, Date(timeIntervalSince1970: 1234))
        XCTAssertEqual(saved.createdAt, Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(saved.sortOrder, 77)
        XCTAssertEqual(saved.title, "Historical")
        XCTAssertTrue(saved.plainText.contains("Restored body"))
        XCTAssertNotEqual(saved.updatedAt, Date(timeIntervalSince1970: 2000))
        var expectedStored = saved
        expectedStored.updatedAt = Date(timeIntervalSince1970: saved.updatedAt.timeIntervalSince1970)
        XCTAssertEqual(expectedStored, try XCTUnwrap(otherNotes.fetchNote(id: current.id)))
        let ftsCount = try database.read {
            try $0.scalarInt("SELECT COUNT(*) FROM notes_fts WHERE note_id = ?;", params: [.uuid(current.id)])
        }
        XCTAssertEqual(ftsCount, 0)
        let snapshots = try notes.fetchVersions(for: current.id)
        XCTAssertEqual(snapshots.filter { $0.reason == "Before Restore" }.count, 1)
        XCTAssertEqual(snapshots.first { $0.reason == "Before Restore" }?.plainText, current.plainText)
    }

    func testRestoreDoesNotResurrectNoteDeletedAfterSnapshot() throws {
        let current = try notes.createNote(document: .fromPlainText("Current\nCurrent body"))
        let version = try history(noteId: current.id, text: "Historical\nRestored body")
        try database.perform { conn in
            try conn.execute(
                """
                CREATE TRIGGER v2_lane02_restore_delete
                AFTER INSERT ON note_versions
                WHEN NEW.note_id = '\(current.id.uuidString)' AND NEW.reason = 'Before Restore'
                BEGIN
                    DELETE FROM notes WHERE id = NEW.note_id;
                END;
                """
            )
        }
        XCTAssertThrowsError(try notes.restoreVersion(version)) { error in
            guard case RepositoryError.noteNotFound(let id) = error else {
                XCTFail("Expected missing note, received \(error)")
                return
            }
            XCTAssertEqual(id, current.id)
        }
        XCTAssertNil(try notes.fetchNote(id: current.id))
        XCTAssertNil(try otherNotes.fetchNote(id: current.id))
    }

    func testRestoreSnapshotsBeforeRejectingMalformedHistory() throws {
        let current = try notes.createNote(document: .fromPlainText("Current\nCurrent body"))
        let persistedBefore = try XCTUnwrap(notes.fetchNote(id: current.id))
        let malformed = NoteVersion(
            noteId: current.id, title: "Ignored", documentJSON: Data("not-json".utf8), plainText: "Ignored"
        )
        XCTAssertThrowsError(try notes.restoreVersion(malformed)) { error in
            XCTAssertTrue(error is DecodingError)
        }
        XCTAssertEqual(persistedBefore, try XCTUnwrap(notes.fetchNote(id: current.id)))
        let snapshots = try notes.fetchVersions(for: current.id)
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].reason, "Before Restore")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        XCTAssertEqual(try decoder.decode(NoteDocument.self, from: snapshots[0].documentJSON), current.document)
    }

    func testRestoreContinuesAfterBeforeRestoreSnapshotFailure() throws {
        let current = try notes.createNote(document: .fromPlainText("Current\nCurrent body"))
        let version = try history(noteId: current.id, text: "Historical\nRestored body")
        try database.perform { conn in
            try conn.execute(
                """
                CREATE TRIGGER v2_lane02_restore_reject_snapshot
                BEFORE INSERT ON note_versions
                WHEN NEW.note_id = '\(current.id.uuidString)' AND NEW.reason = 'Before Restore'
                BEGIN
                    SELECT RAISE(ABORT, 'v2 lane02 snapshot failure');
                END;
                """
            )
        }
        let saved = try notes.restoreVersion(version)
        XCTAssertEqual(saved.title, "Historical")
        XCTAssertTrue(saved.plainText.contains("Restored body"))
        var expectedStored = saved
        expectedStored.updatedAt = Date(timeIntervalSince1970: saved.updatedAt.timeIntervalSince1970)
        XCTAssertEqual(expectedStored, try XCTUnwrap(otherNotes.fetchNote(id: current.id)))
        XCTAssertTrue(try notes.fetchVersions(for: current.id).isEmpty)
    }

    func testRestoreRefreshReadFailurePropagatesAfterCommit() throws {
        let target = try notes.createNote(document: .fromPlainText("Original target\nCurrent body"))
        let source = try notes.createNote(document: .fromPlainText("Source\n[[Renamed target]]"))
        let malformedFolderID = "v2-lane02-restore-invalid-folder"
        try database.inTransaction { conn in
            try conn.run(
                "INSERT INTO folders (id, name, created_at, updated_at) VALUES (?, 'Malformed source folder', 1, 1);",
                params: [.text(malformedFolderID)]
            )
            try conn.run(
                "UPDATE notes SET folder_id = ? WHERE id = ?;",
                params: [.text(malformedFolderID), .uuid(source.id)]
            )
        }
        let version = try history(noteId: target.id, text: "Renamed target\nHistorical body")
        XCTAssertThrowsError(try notes.restoreVersion(version)) { error in
            guard case DatabaseError.invalidData(let message) = error else {
                XCTFail("Expected source mapping failure, received \(error)")
                return
            }
            XCTAssertTrue(message.contains(malformedFolderID))
        }
        let committed = try XCTUnwrap(otherNotes.fetchNote(id: target.id))
        XCTAssertEqual(committed.title, "Renamed target")
        XCTAssertTrue(committed.plainText.contains("Historical body"))
        XCTAssertEqual(try notes.fetchVersions(for: target.id).filter { $0.reason == "Before Restore" }.count, 1)
    }

    private final class MutationResults: @unchecked Sendable {
        private let lock = NSLock()
        private var changed: [Bool] = []
        private var errors: [String] = []

        func record(changed value: Bool) {
            lock.lock()
            defer { lock.unlock() }
            changed.append(value)
        }

        func record(error: any Error) {
            lock.lock()
            defer { lock.unlock() }
            errors.append(String(describing: error))
        }

        func snapshot() -> (changed: [Bool], errors: [String]) {
            lock.lock()
            defer { lock.unlock() }
            return (changed, errors)
        }
    }
}
