import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02SmartFolderTextBatchTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var notes: NoteRepository!
    private let referenceDate = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02SmartFolderText-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("text.sqlite"))
        notes = NoteRepository(
            database: database,
            attachmentStore: AttachmentStore(
                baseURL: directory,
                attachmentsRootURL: directory.appendingPathComponent("Attachments", isDirectory: true)
            )
        )
    }

    override func tearDownWithError() throws {
        notes = nil
        database = nil
        if let directory { try FileManager.default.removeItem(at: directory) }
        directory = nil
    }

    func testStoredTextMembershipPreservesGlobalPositionsAndRawCaseTwins() throws {
        let stored = try makeCatalog()
        let boundary = SmartFolder(name: "Boundary text", rules: [.textContains(" BOUNDARY NEEDLE ")])
        let upper = SmartFolder(name: "Upper raw body", rules: [.textContains("upper raw marker")])
        let lower = SmartFolder(name: "Lower raw body", rules: [.textContains("lower raw marker")])
        let locked = SmartFolder(name: "Locked", rules: [.isLocked(true)])
        let folders = [
            boundary, upper, lower, locked,
            SmartFolder(
                name: "All text and hierarchical tag",
                rules: [.tag("#BATCH"), .textContains("ordinary needle")]
            ),
            SmartFolder(
                name: "Any locked or text", matchMode: .any,
                rules: [.isLocked(true), .textContains("boundary needle")]
            ),
            SmartFolder(
                name: "Metadata only", rules: [.isPinned(false), .hasLinks(true), .isQuickNote(true)]
            ),
            SmartFolder(name: "No rules")
        ]
        let snapshot = try assertParity(folders, persisted: stored, effective: stored)

        XCTAssertEqual(snapshot.matchingIndicesByFolder[boundary.id], [449, 450, 452, 899, 900])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[upper.id], [449])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[lower.id], [900])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[locked.id], [451, 901])
        XCTAssertEqual(snapshot.summaries[449].id, snapshot.summaries[900].id)
        XCTAssertNotEqual(snapshot.summaries[449].title, snapshot.summaries[900].title)
        XCTAssertTrue(snapshot.summaries[451].snippet.isEmpty)
        XCTAssertTrue(snapshot.summaries[901].tags.isEmpty)
    }

    func testMetadataAndDocumentOnlyOverlaysKeepTheirDistinctTextOwnership() throws {
        let stored = try makeCatalog()
        var effective = stored
        effective[450].title = "Published draft"
        effective[450].snippet = "Published preview"
        effective[450].plainText = "live overlay needle"
        effective[450].tags = ["draft/live"]
        effective[450].updatedAt = referenceDate.addingTimeInterval(100)
        var metadataDraft = effective[450]
        metadataDraft.folderId = UUID()
        metadataDraft.isPinned = true
        metadataDraft.isDeleted = true

        effective[899].title = "Live overlay needle title"
        effective[899].snippet = "Title-only draft"
        effective[899].plainText = ""
        effective[899].tags = ["draft/title"]
        effective[899].updatedAt = referenceDate.addingTimeInterval(200)

        // A document-only overlay applies to both decoded-ID twins, but neither stored text changes.
        var documentDraft = stored[449]
        documentDraft.title = "Ignored overlay needle title"
        documentDraft.tags = ["draft/ignored"]
        documentDraft.isPinned = true
        documentDraft.isDeleted = true

        var lockedDraft = stored[901]
        lockedDraft.isLocked = false
        lockedDraft.title = "Live overlay needle locked draft"
        lockedDraft.snippet = "Hidden draft preview"
        lockedDraft.tags = ["draft/locked"]
        lockedDraft.updatedAt = referenceDate.addingTimeInterval(300)
        effective[901].title = lockedDraft.title
        effective[901].updatedAt = lockedDraft.updatedAt

        let overlays: [UUID: SmartFolderDraftOverlay] = [
            stored[450].id: .init(
                input: .init(summary: NoteSummary(metadataDraft), plainText: metadataDraft.plainText),
                replacesMetadata: true
            ),
            stored[899].id: .init(
                input: .init(summary: NoteSummary(effective[899]), plainText: ""),
                replacesMetadata: true
            ),
            stored[449].id: .init(
                input: .init(summary: NoteSummary(documentDraft), plainText: "ignored overlay needle"),
                replacesMetadata: false
            ),
            stored[901].id: .init(
                input: .init(summary: NoteSummary(lockedDraft), plainText: "live overlay needle"),
                replacesMetadata: true
            )
        ]
        let live = SmartFolder(name: "Published text", rules: [.textContains("live overlay needle")])
        let storedText = SmartFolder(name: "Stored text", rules: [.textContains("boundary needle")])
        let upper = SmartFolder(name: "Upper raw body", rules: [.textContains("upper raw marker")])
        let lower = SmartFolder(name: "Lower raw body", rules: [.textContains("lower raw marker")])
        let ignored = SmartFolder(name: "Document-only text", rules: [.textContains("ignored overlay needle")])
        let draftTag = SmartFolder(name: "Published tag", rules: [.tag("draft")])
        let pinned = SmartFolder(name: "Persisted pin", rules: [.isPinned(true)])
        let locked = SmartFolder(name: "Persisted lock", rules: [.isLocked(true)])
        let snapshot = try assertParity(
            [live, storedText, upper, lower, ignored, draftTag, pinned, locked],
            persisted: stored, effective: effective, overlays: overlays
        )

        XCTAssertEqual(snapshot.matchingIndicesByFolder[live.id], [450, 899])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[storedText.id], [449, 452, 900])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[upper.id], [449])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[lower.id], [900])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[ignored.id], [])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[draftTag.id], [450, 899])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[pinned.id], [])
        XCTAssertEqual(snapshot.matchingIndicesByFolder[locked.id], [451, 901])
        XCTAssertEqual(snapshot.summaries[450].folderId, stored[450].folderId)
        XCTAssertFalse(snapshot.summaries[450].isDeleted)
        XCTAssertTrue(snapshot.summaries[901].isLocked)
        XCTAssertTrue(snapshot.summaries[901].snippet.isEmpty)
        XCTAssertTrue(snapshot.summaries[901].tags.isEmpty)
    }

    func testSparseStoredTextCandidatesAndTrailingTitleMatchesKeepGlobalOrder() throws {
        _ = try makeCatalog()
        try database.inTransaction { connection in
            try connection.run(
                """
                UPDATE notes SET title = 'Ordinary needle title'
                WHERE sort_order % 2 = 1 OR sort_order >= 921;
                """
            )
        }
        let stored = try notes.fetchAllNotes()
        let folder = SmartFolder(name: "Sparse text", rules: [.textContains("ordinary needle")])
        let snapshot = try assertParity([folder], persisted: stored, effective: stored)
        // Interleaved titles leave 461 body candidates before the title-only suffix.
        let expectedIndices = (0..<925).filter { index in
            index != 451 && index != 901
                && (!index.isMultiple(of: 2) || index >= 921
                    || (index.isMultiple(of: 2) && index.isMultiple(of: 7)))
        }
        XCTAssertEqual(snapshot.matchingIndicesByFolder[folder.id], expectedIndices)
    }

    func testUnresolvedOverlayErrorKeepsPlanThenGlobalRowOrderAcrossBatches() throws {
        let stored = try makeCatalog()
        try database.inTransaction { connection in
            try connection.run(
                """
                UPDATE notes SET tags_json = '["error/alpha","error/beta"]';
                """
            )
        }
        let alpha = SmartFolder(
            name: "Alpha", rules: [.tag("error/alpha"), .textContains("missing captured text")]
        )
        let beta = SmartFolder(
            name: "Beta", rules: [.tag("error/beta"), .textContains("missing captured text")]
        )
        let plans = makePlans([alpha, beta])
        // Inspect this exact immutable Dictionary; insertion order and UUID order are not contracts.
        let orderedPlans = Array(plans)
        let firstID = try XCTUnwrap(orderedPlans.first?.key)
        let secondID = try XCTUnwrap(orderedPlans.last?.key)
        let tagsByFolder = [alpha.id: "error/alpha", beta.id: "error/beta"]
        let firstTag = try XCTUnwrap(tagsByFolder[firstID])
        let secondTag = try XCTUnwrap(tagsByFolder[secondID])

        var earlySecondPlan = stored[448]
        earlySecondPlan.tags = [secondTag]
        var lateFirstPlan = stored[902]
        lateFirstPlan.tags = [firstTag]
        var laterFirstPlan = stored[924]
        laterFirstPlan.tags = [firstTag]
        let overlays: [UUID: SmartFolderDraftOverlay] = [
            earlySecondPlan.id: .init(
                input: .init(summary: NoteSummary(earlySecondPlan)), replacesMetadata: true
            ),
            lateFirstPlan.id: .init(
                input: .init(summary: NoteSummary(lateFirstPlan)), replacesMetadata: true
            ),
            laterFirstPlan.id: .init(
                input: .init(summary: NoteSummary(laterFirstPlan)), replacesMetadata: true
            )
        ]

        XCTAssertThrowsError(try notes.fetchSmartFolderSnapshot(plans: plans, overlays: overlays)) { error in
            XCTAssertEqual(
                error as? SmartFolderMaterializationError,
                .unresolvedOverlay(noteID: lateFirstPlan.id, requirements: .plainText)
            )
        }
    }

    private func makePlans(_ folders: [SmartFolder]) -> [UUID: SmartFolderEvaluationPlan] {
        Dictionary(uniqueKeysWithValues: folders.map {
            ($0.id, SmartFolderEvaluationPlan(smartFolder: $0, referenceDate: referenceDate))
        })
    }

    private func assertParity(
        _ folders: [SmartFolder],
        persisted: [Note],
        effective: [Note],
        overlays: [UUID: SmartFolderDraftOverlay] = [:]
    ) throws -> SmartFolderCatalogSnapshot {
        let snapshot = try notes.fetchSmartFolderSnapshot(plans: makePlans(folders), overlays: overlays)
        XCTAssertEqual(snapshot.persistedSummaries, persisted.map { NoteSummary($0) })
        XCTAssertEqual(snapshot.summaries, effective.map { NoteSummary($0) })
        for folder in folders {
            let expectedIndices = effective.indices.filter {
                SmartFolderEvaluator.matches(
                    effective[$0], smartFolder: folder, referenceDate: referenceDate
                )
            }
            XCTAssertEqual(
                try XCTUnwrap(snapshot.matchingIndicesByFolder[folder.id]), expectedIndices, folder.name
            )
        }
        return snapshot
    }

    private func makeCatalog() throws -> [Note] {
        let seed = try notes.createNote(document: .fromPlainText("Seed\nStored document"))
        var rawIDs = (0..<925).map { _ in UUID().uuidString }
        rawIDs[0] = seed.id.uuidString
        rawIDs[449] = "ABCDABCD-ABCD-4ABC-8ABC-ABCDEFABCDEF"
        rawIDs[900] = rawIDs[449].lowercased()
        try database.inTransaction { connection in
            try connection.run(
                """
                UPDATE notes SET title = 'Row 0', snippet = 'preview', plain_text = ?,
                    is_pinned = 0, is_locked = 0, is_quick_note = 1,
                    created_at = ?, updated_at = ?, tags_json = '["batch/even"]',
                    has_links = 1, sort_order = 0 WHERE id = ?;
                """,
                params: [
                    .text(fixtureText(at: 0)), .date(referenceDate.addingTimeInterval(-172_800)),
                    .date(referenceDate), .uuid(seed.id)
                ]
            )
            for index in 1..<rawIDs.count {
                let isLocked = index == 451 || index == 901
                let title = index == 452 ? "Boundary needle title"
                    : (isLocked ? "Boundary needle locked \(index)" : "Row \(index)")
                try connection.run(
                    """
                    INSERT INTO notes (
                        id, folder_id, title, snippet, document_json, plain_text,
                        is_pinned, is_locked, is_quick_note, is_deleted, deleted_at,
                        created_at, updated_at, tags_json,
                        has_checklist, has_attachments, has_tables, has_sketches, has_links, has_math,
                        word_count, character_count, thumbnail_attachment_id, sort_order
                    )
                    SELECT ?, folder_id, ?, 'preview', document_json, ?,
                           0, ?, ?, 0, NULL, created_at, ?, ?,
                           0, 0, 0, 0, ?, 0, word_count, character_count, NULL, ?
                    FROM notes WHERE id = ?;
                    """,
                    params: [
                        .text(rawIDs[index]), .text(title), .text(fixtureText(at: index)),
                        .bool(isLocked), .bool(index.isMultiple(of: 5)),
                        .date(referenceDate.addingTimeInterval(-Double(index))),
                        .text(index.isMultiple(of: 2) ? #"["batch/even"]"# : #"["batch/odd"]"#),
                        .bool(index.isMultiple(of: 11)), .int(Int64(index)), .uuid(seed.id)
                    ]
                )
            }
        }
        let loaded = try notes.fetchAllNotes()
        XCTAssertEqual(loaded.count, rawIDs.count)
        XCTAssertEqual(loaded.map(\.sortOrder), Array(rawIDs.indices))
        XCTAssertEqual(loaded[449].id, loaded[900].id)
        return loaded
    }

    private func fixtureText(at index: Int) -> String {
        var text = String(repeating: "padding ", count: 60)
        text += index.isMultiple(of: 7) ? "ordinary needle" : "plain payload"
        if [449, 450, 451, 899, 900, 901].contains(index) {
            text += " boundary needle"
        }
        if index == 449 { text += " upper raw marker" }
        if index == 900 { text += " lower raw marker" }
        return text
    }
}
