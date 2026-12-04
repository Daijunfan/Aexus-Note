import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02AttachmentSearchTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var notes: NoteRepository!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusV2Lane02AttachmentSearch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("search.sqlite"))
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
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func attachment(
        id: UUID = UUID(),
        owner: UUID,
        filename: String,
        ocrText: String? = nil,
        timestamp: TimeInterval
    ) throws -> Attachment {
        let item = Attachment(
            id: id,
            noteId: owner,
            kind: .file,
            filename: filename,
            mimeType: "application/octet-stream",
            utTypeIdentifier: "public.data",
            byteSize: 12_345,
            relativePath: "\(owner.uuidString)/\(id.uuidString).bin",
            ocrText: ocrText,
            createdAt: Date(timeIntervalSince1970: timestamp)
        )
        try notes.saveAttachment(item)
        return item
    }

    func testLimitCountsAcceptedLocalizedAndHierarchicalTagMatches() throws {
        let project = try notes.createNote(document: .fromPlainText("Project owner"))
        let unrelated = try notes.createNote(document: .fromPlainText("Unrelated owner"))
        try database.inTransaction { connection in
            try connection.run(
                "UPDATE notes SET tags_json = ? WHERE id = ?;",
                params: [.text("[\"work/project\"]"), .uuid(project.id)]
            )
            try connection.run(
                "UPDATE notes SET tags_json = ? WHERE id = ?;",
                params: [.text("[\"home\"]"), .uuid(unrelated.id)]
            )
        }

        // Unicode admits this candidate to the conservative SQL prefilter.
        _ = try attachment(owner: project.id, filename: "账单.txt", timestamp: 10_060)
        _ = try attachment(owner: unrelated.id, filename: "invoice-tag-miss.txt", timestamp: 10_050)
        let first = try attachment(
            owner: project.id, filename: "INVOICE-first.txt",
            ocrText: "Complete first payload", timestamp: 10_040
        )
        let second = try attachment(
            owner: project.id, filename: "scan.txt",
            ocrText: "Full invoice OCR payload", timestamp: 10_030
        )
        _ = try attachment(owner: project.id, filename: "invoice-later.txt", timestamp: 10_020)

        let matchesTags: ([String]) -> Bool = { tags in
            tags.contains { $0 == "work" || $0.hasPrefix("work/") }
        }
        let results = try notes.searchAttachments(
            matching: "invoice",
            ownerWhere: "n.is_locked = 0 AND n.is_deleted = 0",
            params: [],
            substringAnchors: [],
            matchesTags: matchesTags,
            limit: 2
        )
        XCTAssertEqual(results.map { $0.0 }, [first, second])
        XCTAssertEqual(results.map { $0.1 }, [project.title, project.title])

        for limit in [0, -1] {
            let empty = try notes.searchAttachments(
                matching: "invoice",
                ownerWhere: "n.is_locked = 0 AND n.is_deleted = 0",
                params: [],
                substringAnchors: [],
                matchesTags: matchesTags,
                limit: limit
            )
            XCTAssertTrue(empty.isEmpty)
        }
    }

    func testAnchorPrefilterStillAppliesWholeQueryBeforeAcceptedLimit() throws {
        let owner = try notes.createNote(document: .fromPlainText("Receipt owner"))
        _ = try attachment(owner: owner.id, filename: "receipt draft.txt", timestamp: 20_030)
        let accepted = try attachment(
            owner: owner.id, filename: "receipt final.txt",
            ocrText: "Retained payload", timestamp: 20_020
        )
        _ = try attachment(owner: owner.id, filename: "receipt final older.txt", timestamp: 20_010)

        let results = try notes.searchAttachments(
            matching: "receipt final",
            ownerWhere: "n.is_locked = 0 AND n.is_deleted = 0",
            params: [],
            substringAnchors: ["receipt"],
            matchesTags: nil,
            limit: 1
        )
        XCTAssertEqual(results.map { $0.0 }, [accepted])
        XCTAssertEqual(results.map { $0.1 }, [owner.title])
    }
}
