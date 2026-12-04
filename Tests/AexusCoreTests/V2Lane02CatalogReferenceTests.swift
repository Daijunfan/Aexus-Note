import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02CatalogReferenceTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: NoteRepository!
    private var folderID: UUID!
    private let sharedID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let referenceDate = Date(timeIntervalSince1970: 1_750_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02CatalogReference-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("catalog.sqlite"))
        repository = NoteRepository(
            database: database,
            attachmentStore: AttachmentStore(
                baseURL: directory,
                attachmentsRootURL: directory.appendingPathComponent("Attachments", isDirectory: true)
            )
        )
        folderID = try repository.defaultNotesFolder().id
    }

    override func tearDownWithError() throws {
        repository = nil
        database = nil
        folderID = nil
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        directory = nil
    }

    func testLowercaseReferenceHydratesPersistedBodyAndLeavesCanonicalReadsUnchanged() throws {
        try insertRawNote(
            rawID: sharedID.uuidString.lowercased(),
            title: "Lower only", body: "Persisted lowercase body", updatedAt: referenceDate
        )
        let legacy = try repository.fetchAllNotes()
        let persisted = try XCTUnwrap(legacy.first)
        XCTAssertEqual(legacy.count, 1)

        var draft = persisted
        draft.title = "Visible draft title"
        draft.updatedAt = referenceDate.addingTimeInterval(10)
        let folder = SmartFolder(name: "Draft text", rules: [.textContains("draft needle")])
        let snapshot = try repository.fetchNoteCatalogSnapshot(
            plans: [folder.id: SmartFolderEvaluationPlan(smartFolder: folder, referenceDate: referenceDate)],
            overlays: [
                sharedID: SmartFolderDraftOverlay(
                    input: SmartFolderRuleInput(
                        summary: NoteSummary(draft), plainText: "draft needle"
                    ),
                    replacesMetadata: true
                )
            ]
        )
        XCTAssertEqual(snapshot.smartFolders.persistedSummaries, legacy.map { NoteSummary($0) })
        XCTAssertEqual(snapshot.smartFolders.summaries.map(\.title), [draft.title])
        XCTAssertEqual(snapshot.smartFolders.matchingIndicesByFolder[folder.id], [0])
        XCTAssertTrue(snapshot.recentlyDeletedSummaries.isEmpty)
        XCTAssertEqual(snapshot.referencesByID.count, 1)

        let reference = try XCTUnwrap(snapshot.referencesByID[sharedID])
        XCTAssertEqual(reference.noteID, sharedID)
        XCTAssertFalse(reference.isCanonicalUUIDKey)
        XCTAssertEqual(try XCTUnwrap(repository.fetchNote(reference: reference)), persisted)

        let requested = [reference, reference]
        let bodies = try repository.fetchNotes(references: requested)
        XCTAssertEqual(bodies.count, 1)
        let repeated = try requested.map { try XCTUnwrap(bodies[$0]) }
        XCTAssertEqual(repeated, [persisted, persisted])

        // The additive reference API does not retarget the existing canonical UUID methods.
        XCTAssertNil(try repository.fetchNote(id: sharedID))
        XCTAssertTrue(try repository.fetchNotes(ids: [sharedID], includeDeleted: true).isEmpty)
    }

    func testActiveVariantWinnerFollowsLegacyOrderIncludingTiesAndBatchReferencesStayDistinct() throws {
        try insertRawNote(
            rawID: sharedID.uuidString,
            title: "Upper active", body: "Upper document body",
            updatedAt: referenceDate.addingTimeInterval(20)
        )
        let upperSnapshot = try repository.fetchNoteCatalogSnapshot(plans: [:])
        let upperReference = try XCTUnwrap(upperSnapshot.referencesByID[sharedID])
        let upperBody = try XCTUnwrap(repository.fetchNote(reference: upperReference))
        XCTAssertTrue(upperReference.isCanonicalUUIDKey)

        try insertRawNote(
            rawID: sharedID.uuidString.lowercased(),
            title: "Lower active", body: "Lower document body",
            updatedAt: referenceDate.addingTimeInterval(10)
        )
        let strictLegacy = try repository.fetchAllNotes()
        XCTAssertEqual(strictLegacy.map(\.title), ["Upper active", "Lower active"])
        let strictSnapshot = try repository.fetchNoteCatalogSnapshot(plans: [:])
        XCTAssertEqual(
            strictSnapshot.smartFolders.persistedSummaries,
            strictLegacy.map { NoteSummary($0) }
        )
        XCTAssertEqual(strictSnapshot.smartFolders.summaries.map(\.id), [sharedID, sharedID])
        let lowerReference = try XCTUnwrap(strictSnapshot.referencesByID[sharedID])
        let lowerBody = try XCTUnwrap(repository.fetchNote(reference: lowerReference))
        XCTAssertEqual(lowerBody, try XCTUnwrap(strictLegacy.last))
        XCTAssertEqual(lowerReference.noteID, upperReference.noteID)
        XCTAssertNotEqual(lowerReference, upperReference)
        XCTAssertFalse(lowerReference.isCanonicalUUIDKey)

        let requested = [lowerReference, upperReference, lowerReference]
        let bodies = try repository.fetchNotes(references: requested)
        XCTAssertEqual(bodies.count, 2)
        let repeated = try requested.map { try XCTUnwrap(bodies[$0]) }
        XCTAssertEqual(repeated, [lowerBody, upperBody, lowerBody])
        XCTAssertEqual(try XCTUnwrap(repository.fetchNote(id: sharedID)), upperBody)
        XCTAssertEqual(try repository.fetchNotes(ids: [sharedID], includeDeleted: true), [upperBody])

        try database.inTransaction { connection in
            try connection.run(
                "UPDATE notes SET is_pinned = 0, updated_at = ? WHERE id IN (?, ?);",
                params: [
                    .date(referenceDate), .text(sharedID.uuidString),
                    .text(sharedID.uuidString.lowercased())
                ]
            )
        }
        // Do not invent a raw-key tie-break: compare the actual legacy full-array order.
        let tiedLegacy = try repository.fetchAllNotes()
        let tiedSnapshot = try repository.fetchNoteCatalogSnapshot(plans: [:])
        XCTAssertEqual(
            tiedSnapshot.smartFolders.persistedSummaries,
            tiedLegacy.map { NoteSummary($0) }
        )
        let tiedWinner = try XCTUnwrap(tiedLegacy.last { $0.id == sharedID })
        let tiedReference = try XCTUnwrap(tiedSnapshot.referencesByID[sharedID])
        XCTAssertEqual(try XCTUnwrap(repository.fetchNote(reference: tiedReference)), tiedWinner)
    }

    func testTrashLastWinnerHydratesExactlyAndRemovedReferenceNeverFallsBack() throws {
        let upperKey = sharedID.uuidString
        let lowerKey = upperKey.lowercased()
        let mixedKey = "aAaAaAaA-bBbB-cCcC-dDdD-eEeEeEeEeEeE"
        XCTAssertEqual(UUID(uuidString: mixedKey), sharedID)

        try insertRawNote(
            rawID: upperKey, title: "Upper active", body: "Active canonical body",
            updatedAt: referenceDate.addingTimeInterval(500), isPinned: true
        )
        let initial = try repository.fetchNoteCatalogSnapshot(plans: [:])
        let activeReference = try XCTUnwrap(initial.referencesByID[sharedID])
        let activeBody = try XCTUnwrap(repository.fetchNote(reference: activeReference))
        try insertRawNote(
            rawID: lowerKey, title: "Recent trash", body: "Lower trash body",
            updatedAt: referenceDate.addingTimeInterval(100),
            isDeleted: true, deletedAt: referenceDate.addingTimeInterval(20)
        )
        try insertRawNote(
            rawID: mixedKey, title: "Older trash", body: "Mixed-case trash body",
            updatedAt: referenceDate.addingTimeInterval(400), isPinned: true,
            isDeleted: true, deletedAt: referenceDate.addingTimeInterval(10)
        )

        let active = try repository.fetchAllNotes()
        let trash = try repository.fetchRecentlyDeletedNotes()
        XCTAssertEqual(trash.map(\.title), ["Recent trash", "Older trash"])
        let snapshot = try repository.fetchNoteCatalogSnapshot(plans: [:])
        XCTAssertEqual(snapshot.smartFolders.persistedSummaries, active.map { NoteSummary($0) })
        XCTAssertEqual(snapshot.recentlyDeletedSummaries, trash.map { NoteSummary($0) })
        var legacyByID: [UUID: Note] = [:]
        for note in active { legacyByID[note.id] = note }
        for note in trash { legacyByID[note.id] = note }
        let expectedWinner = try XCTUnwrap(legacyByID[sharedID])
        let deletedReference = try XCTUnwrap(snapshot.referencesByID[sharedID])
        XCTAssertFalse(deletedReference.isCanonicalUUIDKey)
        XCTAssertNotEqual(deletedReference, activeReference)
        let deletedBody = try XCTUnwrap(repository.fetchNote(reference: deletedReference))
        XCTAssertTrue(deletedBody.isDeleted)
        XCTAssertEqual(deletedBody, expectedWinner)
        XCTAssertEqual(try XCTUnwrap(repository.fetchNote(id: sharedID)), activeBody)

        try database.inTransaction { connection in
            try connection.run("DELETE FROM notes WHERE id = ?;", params: [.text(mixedKey)])
        }
        XCTAssertNil(try repository.fetchNote(reference: deletedReference))
        let remaining = try repository.fetchNotes(references: [deletedReference, activeReference, deletedReference])
        XCTAssertNil(remaining[deletedReference])
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining[activeReference], activeBody)
        XCTAssertEqual(try XCTUnwrap(repository.fetchNote(id: sharedID)), activeBody)

        let refreshed = try repository.fetchNoteCatalogSnapshot(plans: [:])
        let nextReference = try XCTUnwrap(refreshed.referencesByID[sharedID])
        XCTAssertNotEqual(nextReference, deletedReference)
        let nextBody = try XCTUnwrap(repository.fetchNote(reference: nextReference))
        XCTAssertEqual(nextBody.title, "Recent trash")
        XCTAssertTrue(nextBody.isDeleted)
    }

    private func insertRawNote(
        rawID: String,
        title: String,
        body: String,
        updatedAt: Date,
        isPinned: Bool = false,
        isDeleted: Bool = false,
        deletedAt: Date? = nil
    ) throws {
        let plaintext = "\(title)\n\(body)"
        let document = NoteDocument.fromPlainText(plaintext)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let payload = try encoder.encode(document)
        try database.inTransaction { connection in
            try connection.run(
                """
                INSERT INTO notes (
                    id, folder_id, title, snippet, document_json, plain_text,
                    is_pinned, is_deleted, deleted_at, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .text(rawID), .uuid(folderID), .text(title), .text("Snippet for \(title)"),
                    .blob(payload), .text(plaintext), .bool(isPinned), .bool(isDeleted),
                    .optionalDate(deletedAt), .date(referenceDate), .date(updatedAt)
                ]
            )
        }
    }
}
