import Foundation
import XCTest
@testable import AexusCore

final class V2Lane10SmartFolderSnapshotTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var repository: NoteRepository!
    private var attachmentStore: AttachmentStore!
    private var folderID: UUID!
    private let sharedID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let otherID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let referenceDate = Date(timeIntervalSince1970: 1_750_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane10SmartFolderSnapshot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("snapshot.sqlite"))
        attachmentStore = AttachmentStore(
            baseURL: directory,
            attachmentsRootURL: directory.appendingPathComponent("Attachments", isDirectory: true)
        )
        repository = NoteRepository(database: database, attachmentStore: attachmentStore)
        folderID = try repository.defaultNotesFolder().id
    }

    override func tearDownWithError() throws {
        repository = nil
        database = nil
        attachmentStore = nil
        folderID = nil
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        directory = nil
    }

    func testDocumentOnlyOverlayKeepsEachRawRowsStoredPlaintext() throws {
        let stored = try seedCaseVariantNotes()
        XCTAssertEqual(stored.map(\.id), [sharedID, sharedID])
        XCTAssertEqual(stored.map(\.title), ["Stored upper", "Stored lower"])

        let document = liveChecklistDocument()
        let folder = SmartFolder(
            name: "Text and live checklist",
            rules: [.textContains("needle"), .checklist(.hasUnchecked)]
        )
        let plan = SmartFolderEvaluationPlan(smartFolder: folder, referenceDate: referenceDate)
        let legacy = stored.map { storedNote in
            var note = storedNote
            note.document = document
            return note
        }
        let expected = SmartFolderEvaluator.evaluate(
            folder, notes: legacy, attachments: [], referenceDate: referenceDate
        )
        XCTAssertEqual(expected.map(\.title), ["Stored upper"])

        // Even a supplied plaintext is ignored until the metadata cadence owns that field.
        let offeredPlaintexts: [String?] = [nil, "other", "needle"]
        for offered in offeredPlaintexts {
            let draft = draftMetadataNote(document: document, plainText: offered ?? "")
            let input = SmartFolderRuleInput(
                summary: NoteSummary(draft),
                plainText: offered,
                checklist: .init(hasAny: true, hasUnchecked: true),
                hasAudioSegment: false,
                attachmentKinds: []
            )
            let snapshot = try repository.fetchSmartFolderSnapshot(
                plans: [folder.id: plan],
                overlays: [sharedID: SmartFolderDraftOverlay(input: input, replacesMetadata: false)]
            )
            XCTAssertEqual(snapshot.summaries, stored.map { NoteSummary($0) })
            XCTAssertEqual(try XCTUnwrap(snapshot.matchingIndicesByFolder[folder.id]), [0])
            XCTAssertEqual(try matchedTitles(snapshot, folderID: folder.id), expected.map(\.title))
        }
    }

    func testMetadataOverlaySharesProvidedPlaintextAcrossRawRows() throws {
        let stored = try seedCaseVariantNotes()
        let document = liveChecklistDocument()
        let folder = SmartFolder(
            name: "Committed metadata cadence",
            rules: [.textContains("needle"), .checklist(.hasUnchecked)]
        )
        let plan = SmartFolderEvaluationPlan(smartFolder: folder, referenceDate: referenceDate)
        let cases: [(plaintext: String, indices: [Int])] = [
            ("needle from current draft metadata", [0, 1]),
            ("", [])
        ]

        for item in cases {
            let draft = draftMetadataNote(document: document, plainText: item.plaintext)
            let overlay = SmartFolderDraftOverlay(
                input: SmartFolderRuleInput(
                    summary: NoteSummary(draft),
                    plainText: item.plaintext,
                    checklist: .init(hasAny: true, hasUnchecked: true),
                    hasAudioSegment: false,
                    attachmentKinds: []
                ),
                replacesMetadata: true
            )
            let snapshot = try repository.fetchSmartFolderSnapshot(
                plans: [folder.id: plan], overlays: [sharedID: overlay]
            )
            XCTAssertEqual(snapshot.summaries.map(\.id), [sharedID, sharedID])
            XCTAssertEqual(snapshot.summaries.map(\.title), [draft.title, draft.title])
            XCTAssertEqual(snapshot.summaries.map(\.tags), [draft.tags, draft.tags])
            XCTAssertEqual(snapshot.summaries.map(\.hasChecklist), [true, true])
            XCTAssertEqual(snapshot.summaries.map(\.updatedAt), [draft.updatedAt, draft.updatedAt])
            XCTAssertEqual(snapshot.summaries.map(\.folderId), [folderID!, folderID!])
            XCTAssertEqual(snapshot.summaries.map(\.isPinned), [true, false])
            XCTAssertEqual(snapshot.summaries.map(\.isQuickNote), [false, false])
            XCTAssertEqual(try XCTUnwrap(snapshot.matchingIndicesByFolder[folder.id]), item.indices)

            let legacy = stored.map { storedNote in
                var note = storedNote
                note.document = document
                note.title = draft.title
                note.plainText = item.plaintext
                note.tags = draft.tags
                note.hasChecklist = true
                note.updatedAt = draft.updatedAt
                return note
            }
            let expected = SmartFolderEvaluator.evaluate(
                folder, notes: legacy, attachments: [], referenceDate: referenceDate
            )
            XCTAssertEqual(try matchedTitles(snapshot, folderID: folder.id), expected.map(\.title))
        }
    }

    func testAttachmentKindsUnionIncludesDeletedCaseVariantOwner() throws {
        _ = try seedCaseVariantNotes(lowerIsDeleted: true)
        try insertRawNote(
            rawID: otherID.uuidString, title: "Other owner", plaintext: "Other owner",
            isPinned: false, isDeleted: false, updatedAt: referenceDate
        )
        try insertRawAttachment(owner: sharedID.uuidString, kind: .image)
        try insertRawAttachment(owner: sharedID.uuidString.lowercased(), kind: .pdf)
        try insertRawAttachment(owner: otherID.uuidString, kind: .audio)

        let stored = try repository.fetchAllNotes(includeDeleted: false)
        let attachments = try repository.fetchAllAttachments()
        XCTAssertEqual(stored.map(\.id), [sharedID, otherID])
        XCTAssertEqual(attachments.filter { $0.noteId == sharedID }.count, 2)

        let pdf = SmartFolder(name: "PDF", rules: [.hasAttachments(.pdf)])
        let image = SmartFolder(name: "Image", rules: [.hasAttachments(.image)])
        let audio = SmartFolder(name: "Audio", rules: [.hasAttachments(.audio)])
        let folders = [pdf, image, audio]
        let plans = Dictionary(uniqueKeysWithValues: folders.map {
            ($0.id, SmartFolderEvaluationPlan(smartFolder: $0, referenceDate: referenceDate))
        })
        let snapshot = try repository.fetchSmartFolderSnapshot(plans: plans)
        XCTAssertEqual(snapshot.summaries.map(\.id), [sharedID, otherID])
        XCTAssertEqual(try XCTUnwrap(snapshot.matchingIndicesByFolder[pdf.id]), [0])
        XCTAssertEqual(try XCTUnwrap(snapshot.matchingIndicesByFolder[image.id]), [0])
        XCTAssertEqual(try XCTUnwrap(snapshot.matchingIndicesByFolder[audio.id]), [1])

        for folder in folders {
            let expected = SmartFolderEvaluator.evaluate(
                folder, notes: stored, attachments: attachments, referenceDate: referenceDate
            )
            XCTAssertEqual(try matchedTitles(snapshot, folderID: folder.id), expected.map(\.title))
        }
    }

    private func seedCaseVariantNotes(lowerIsDeleted: Bool = false) throws -> [Note] {
        try insertRawNote(
            rawID: sharedID.uuidString, title: "Stored upper", plaintext: "Stored upper\nneedle",
            isPinned: true, isDeleted: false, updatedAt: referenceDate.addingTimeInterval(20)
        )
        try insertRawNote(
            rawID: sharedID.uuidString.lowercased(), title: "Stored lower", plaintext: "Stored lower\nother",
            isPinned: false, isDeleted: lowerIsDeleted, updatedAt: referenceDate.addingTimeInterval(10)
        )
        return try repository.fetchAllNotes(includeDeleted: false)
    }

    private func insertRawNote(
        rawID: String, title: String, plaintext: String,
        isPinned: Bool, isDeleted: Bool, updatedAt: Date
    ) throws {
        let document = NoteDocument.fromPlainText(plaintext)
        let data = try JSONEncoder().encode(document)
        try database.inTransaction { connection in
            try connection.run(
                """
                INSERT INTO notes (
                    id, folder_id, title, snippet, document_json, plain_text,
                    is_pinned, is_deleted, deleted_at, created_at, updated_at
                ) VALUES (?, ?, ?, '', ?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .text(rawID), .uuid(folderID), .text(title), .blob(data), .text(plaintext),
                    .bool(isPinned), .bool(isDeleted),
                    isDeleted ? .date(referenceDate) : .null,
                    .date(referenceDate), .date(updatedAt)
                ]
            )
        }
    }

    private func insertRawAttachment(owner: String, kind: AttachmentKind) throws {
        try database.inTransaction { connection in
            try connection.run(
                """
                INSERT INTO attachments (
                    id, note_id, kind, filename, mime_type, byte_size, relative_path, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .uuid(UUID()), .text(owner), .text(kind.rawValue), .text("\(kind.rawValue).bin"),
                    .text("application/octet-stream"), .int(1),
                    .text("fixture/\(kind.rawValue).bin"), .date(referenceDate)
                ]
            )
        }
    }

    private func liveChecklistDocument() -> NoteDocument {
        NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Draft title")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Live task")], isChecked: false)
            ])
        ])
    }

    private func draftMetadataNote(document: NoteDocument, plainText: String) -> Note {
        Note(
            id: sharedID, folderId: otherID, title: "Draft title", snippet: "Draft snippet",
            document: document, plainText: plainText, isPinned: false, isQuickNote: true,
            createdAt: referenceDate, updatedAt: referenceDate.addingTimeInterval(300),
            tags: ["draft"], hasChecklist: true
        )
    }

    private func matchedTitles(
        _ snapshot: SmartFolderCatalogSnapshot, folderID: UUID
    ) throws -> [String] {
        let indices = try XCTUnwrap(snapshot.matchingIndicesByFolder[folderID])
        return try indices.map { index in
            let summary = try XCTUnwrap(
                snapshot.summaries.indices.contains(index) ? snapshot.summaries[index] : nil
            )
            return summary.title
        }
    }
}
