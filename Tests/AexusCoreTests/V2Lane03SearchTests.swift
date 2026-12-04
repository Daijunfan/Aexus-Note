import XCTest
import Foundation
@testable import AexusCore

final class V2Lane03SearchTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var store: AttachmentStore!
    private var repo: NoteRepository!

    private var engine: SearchEngine {
        SearchEngine(repository: repo, database: db)
    }

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "V2Lane03Search-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("search.sqlite"))
        store = AttachmentStore(baseURL: tempDir)
        repo = NoteRepository(database: db, attachmentStore: store)
    }

    override func tearDownWithError() throws {
        repo = nil
        db = nil
        store = nil
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
    }

    func testFilterOnlyRanksBeforeLimitAndReturnsCompleteNote() throws {
        var old = try repo.createNote(
            document: .fromPlainText("Old pinned\nOlder content #ranking"), isPinned: true
        )
        old.updatedAt = Date().addingTimeInterval(-90 * 86_400)
        _ = try repo.saveNote(old, preserveUpdatedAt: true)
        let document = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Fresh unpinned")]),
                RichParagraph(style: .body, runs: [TextRun(text: "Complete searchable content #ranking")])
            ]),
            .table(id: UUID(), data: TableData(rows: [["Key", "Value"], ["Payload", "Retained"]]))
        ])
        let fresh = try repo.createNote(document: document)
        let hits = try engine.search(query: "", filters: [.tag("ranking")], limit: 1)
        XCTAssertEqual(hits.map(\.id), [fresh.id])
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.note.document, fresh.document)
        XCTAssertEqual(hit.note.plainText, fresh.plainText)
        XCTAssertFalse(hit.note.isPinned)
        XCTAssertTrue(hit.note.hasTables)
    }

    func testTagResidualFiltersBeforeApplyingResultLimit() throws {
        let wanted = try repo.createNote(document: .fromPlainText("Wanted\nNested tag #work/swift"))
        _ = try repo.createNote(
            document: .fromPlainText("Wrong prefix\nUnrelated tag #workshop"), isPinned: true
        )
        let hits = try engine.search(query: "", filters: [.tag(" #WoRk ")], limit: 1)
        XCTAssertEqual(hits.map(\.id), [wanted.id])
    }

    func testUnicodeAndEmojiSubstringsReturnCompleteNote() throws {
        let note = try repo.createNote(
            document: .fromPlainText("Unicode fixture\n系统架构实践与知识管理 🧠")
        )
        _ = try repo.createNote(document: .fromPlainText("Unrelated\nOrdinary text"))
        for query in ["架构", "🧠", "架构 🧠"] {
            let hits = try engine.search(query: query, limit: 1)
            XCTAssertEqual(hits.map(\.id), [note.id], query)
            let hit = try XCTUnwrap(hits.first)
            XCTAssertEqual(hit.note.document, note.document, query)
            XCTAssertEqual(hit.note.plainText, note.plainText, query)
        }
    }

    func testDeferredFTSSnippetMatchesLegacySQLWithMaximumLimit() throws {
        let body = String(repeating: "context ", count: 40) + "needle ending words"
        let note = try repo.createNote(document: .fromPlainText("Stored document\n" + body))
        let expected: String? = try db.read { connection in
            try connection.queryOne(
                """
                SELECT snippet(notes_fts, 2, '<mark>', '</mark>', '…', 18)
                FROM notes_fts
                WHERE notes_fts MATCH ? AND note_id = ?;
                """,
                params: [.text("\"need\"*"), .uuid(note.id)]
            ) { $0.string(0) }
        }
        let expectedSnippet = try XCTUnwrap(expected)
        let hits = try engine.search(query: "need", limit: Int.max)
        XCTAssertEqual(hits.map(\.id), [note.id])
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.highlightedSnippet, expectedSnippet)
        XCTAssertTrue(hit.highlightedSnippet.contains("<mark>"))
        XCTAssertEqual(hit.matchedTerms, ["need"])
    }

    func testPrecancelledSearchThrowsCancellationError() async {
        let subject = engine
        let task = Task.detached { [subject] () throws -> [SearchResult] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try subject.search(query: "needle")
        }
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError, "Unexpected error: \(error)")
        }
    }

    func testDuplicateFTSRowsPreserveLegacyWinningSnippetAndOriginalNote() throws {
        let original = try repo.createNote(
            document: .fromPlainText("Original document\nOriginal needle body must remain intact")
        )
        let duplicateText = String(repeating: "padding ", count: 60) + "needle duplicate tail"
        try db.perform { connection in
            _ = try connection.run(
                """
                INSERT INTO notes_fts(note_id, title, plain_text, tags)
                VALUES (?, ?, ?, ?);
                """,
                params: [
                    .uuid(original.id), .text("Synthetic index row"),
                    .text(duplicateText), .text("")
                ]
            )
        }
        let legacyRows = try db.read { connection in
            try connection.query(
                """
                SELECT note_id,
                       snippet(notes_fts, 2, '<mark>', '</mark>', '…', 18),
                       bm25(notes_fts)
                FROM notes_fts
                WHERE notes_fts MATCH ?
                  AND note_id IN (
                      SELECT id FROM notes n
                      WHERE n.is_deleted = 0 AND n.is_locked = 0
                  )
                ORDER BY bm25(notes_fts)
                LIMIT 100;
                """,
                params: [.text("\"needle\"*")]
            ) { row in
                (noteID: row.string(0), snippet: row.string(1), rank: row.double(2))
            }
        }
        XCTAssertEqual(legacyRows.count, 2)
        let legacyWinner = try XCTUnwrap(legacyRows.last(where: { $0.noteID == original.id.uuidString }))
        let hits = try engine.search(query: "needle", limit: 1)
        XCTAssertEqual(hits.map(\.id), [original.id])
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.highlightedSnippet, legacyWinner.snippet)
        XCTAssertEqual(hit.note.document, original.document)
        XCTAssertEqual(hit.note.plainText, original.plainText)
    }

    func testFilterOnlySearchPreservesLowercaseRawPrimaryKeyPayload() throws {
        let seed = try repo.createNote(document: .fromPlainText("Raw identity fixture seed"))
        try db.perform { connection in
            _ = try connection.run(
                "UPDATE notes SET is_deleted = 1, deleted_at = ? WHERE id = ?;",
                params: [.date(Date()), .uuid(seed.id)]
            )
        }

        let rawID = "abcdef12-3456-4789-abcd-ef0123456789"
        let decodedID = try XCTUnwrap(UUID(uuidString: rawID))
        XCTAssertNotEqual(rawID, decodedID.uuidString)

        let title = "Lowercase-only row"
        let plainText = "Lowercase-only row\nComplete lowercase document payload"
        let document = NoteDocument.fromPlainText(plainText)
        try insertRawNote(
            rawID: rawID, folderID: seed.folderId,
            title: title, document: document, plainText: plainText,
            updatedAt: Date()
        )

        let hits = try engine.search(query: "", limit: 100)

        XCTAssertEqual(hits.count, 1)
        let hit = try XCTUnwrap(hits.first)
        XCTAssertEqual(hit.id, decodedID)
        XCTAssertEqual(hit.note.folderId, seed.folderId)
        XCTAssertEqual(hit.note.title, title)
        XCTAssertEqual(hit.note.document, document)
        XCTAssertEqual(hit.note.plainText, plainText)
    }

    func testFilterOnlySearchPreservesCaseVariantRowsAndRankedPayloadOrder() throws {
        let seed = try repo.createNote(document: .fromPlainText("Raw identity fixture seed"))
        try db.perform { connection in
            _ = try connection.run(
                "UPDATE notes SET is_deleted = 1, deleted_at = ? WHERE id = ?;",
                params: [.date(Date()), .uuid(seed.id)]
            )
        }

        let upperID = "ABCDEF12-3456-4789-ABCD-EF0123456789"
        let lowerID = upperID.lowercased()
        let decodedID = try XCTUnwrap(UUID(uuidString: upperID))
        XCTAssertNotEqual(upperID, lowerID)
        XCTAssertEqual(UUID(uuidString: lowerID), decodedID)

        let now = Date()
        let upperTitle = "Older uppercase pinned row"
        let upperText = "Older uppercase pinned row\nOriginal uppercase payload"
        let upperDocument = NoteDocument.fromPlainText(upperText)
        let lowerTitle = "Fresh lowercase unpinned row"
        let lowerText = "Fresh lowercase unpinned row\nDifferent lowercase payload"
        let lowerDocument = NoteDocument.fromPlainText(lowerText)

        try insertRawNote(
            rawID: upperID, folderID: seed.folderId,
            title: upperTitle, document: upperDocument, plainText: upperText,
            isPinned: true, updatedAt: now.addingTimeInterval(-90 * 86_400)
        )
        try insertRawNote(
            rawID: lowerID, folderID: seed.folderId,
            title: lowerTitle, document: lowerDocument, plainText: lowerText,
            updatedAt: now
        )

        let hits = try engine.search(query: "", limit: 100)

        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits.map(\.id), [decodedID, decodedID])
        XCTAssertEqual(hits.map { $0.note.title }, [lowerTitle, upperTitle])
        XCTAssertEqual(hits.map { $0.note.document }, [lowerDocument, upperDocument])
        XCTAssertEqual(hits.map { $0.note.plainText }, [lowerText, upperText])
        XCTAssertEqual(hits.map { $0.note.isPinned }, [false, true])
        let first = try XCTUnwrap(hits.first)
        let last = try XCTUnwrap(hits.last)
        XCTAssertGreaterThan(first.score, last.score)
    }

    private func insertRawNote(
        rawID: String,
        folderID: UUID,
        title: String,
        document: NoteDocument,
        plainText: String,
        isPinned: Bool = false,
        updatedAt: Date
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let documentJSON = try encoder.encode(document)

        try db.perform { connection in
            _ = try connection.run(
                """
                INSERT INTO notes (
                    id, folder_id, title, snippet, document_json, plain_text,
                    is_pinned, created_at, updated_at
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .text(rawID), .uuid(folderID), .text(title), .text(""),
                    .blob(documentJSON), .text(plainText), .bool(isPinned),
                    .date(updatedAt), .date(updatedAt)
                ]
            )
        }
    }
}
