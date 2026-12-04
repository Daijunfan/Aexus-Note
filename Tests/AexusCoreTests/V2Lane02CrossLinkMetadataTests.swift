import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02CrossLinkMetadataTests: XCTestCase {
    func testBatchedMetadataPreservesCaseFallbackAndNoteStatesAcrossChunks() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02CrossLinks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try DatabaseManager(databaseURL: directory.appendingPathComponent("metadata.sqlite"))
        let repository = CrossLinkRepository(database: db)
        let folderID = UUID()
        let hubID = UUID()
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let canonicalID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAA1"))
        let lowercaseOnlyID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAA2"))
        let lockedID = UUID()
        let deletedID = UUID()
        let lockedDeletedID = UUID()
        let missingID = UUID()
        let bulkIDs = (0..<401).map { _ in UUID() }
        let specialIDs = [canonicalID, lowercaseOnlyID, lockedID, deletedID, lockedDeletedID, missingID]
        let targets = (specialIDs + bulkIDs).map { CrossLinkEndpoint(kind: .note, id: $0) }
        let endpoints = Set(targets)

        try db.inTransaction { conn in
            try conn.run(
                "INSERT INTO folders (id, name, created_at, updated_at) VALUES (?, 'Metadata fixtures', ?, ?);",
                params: [.uuid(folderID), .date(stamp), .date(stamp)]
            )
            func insertNote(
                _ rawID: String, title: String, snippet: String,
                locked: Bool = false, deleted: Bool = false
            ) throws {
                try conn.run(
                    """
                    INSERT INTO notes (
                        id, folder_id, title, snippet, is_locked, is_deleted, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        .text(rawID), .uuid(folderID), .text(title), .text(snippet),
                        .bool(locked), .bool(deleted), .date(stamp), .date(stamp)
                    ]
                )
            }
            try insertNote(hubID.uuidString, title: "Hub", snippet: "Hub snippet")
            try insertNote(canonicalID.uuidString, title: "  Canonical winner  ", snippet: "Canonical snippet")
            try insertNote(
                canonicalID.uuidString.lowercased(), title: "Lowercase shadow",
                snippet: "Shadow snippet", locked: true, deleted: true
            )
            try insertNote(
                lowercaseOnlyID.uuidString.lowercased(), title: "Lowercase fallback", snippet: "Lowercase snippet"
            )
            try insertNote(lockedID.uuidString, title: "Secret title", snippet: "Secret snippet", locked: true)
            try insertNote(deletedID.uuidString, title: "Deleted title", snippet: "Deleted snippet", deleted: true)
            try insertNote(
                lockedDeletedID.uuidString, title: "Locked deleted title",
                snippet: "Locked deleted snippet", locked: true, deleted: true
            )
            for (index, id) in bulkIDs.enumerated() {
                try insertNote(id.uuidString, title: "Bulk \(index)", snippet: "Bulk snippet \(index)")
            }
        }

        let createdLinks = try repository.replaceOutgoingLinks(sourceKind: .note, sourceId: hubID, targets: targets)
        let expectedOrder = createdLinks.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }.map(\.id)
        let titles = try repository.displayTitles(for: endpoints)
        XCTAssertEqual(endpoints.count, 407)
        XCTAssertEqual(titles.count, endpoints.count)
        func title(for id: UUID) -> String? { titles[CrossLinkEndpoint(kind: .note, id: id)] }
        XCTAssertEqual(title(for: canonicalID), "Canonical winner")
        XCTAssertEqual(title(for: lowercaseOnlyID), "Lowercase fallback")
        XCTAssertEqual(title(for: lockedID), "Locked Note")
        XCTAssertEqual(title(for: deletedID), "Deleted title")
        XCTAssertEqual(title(for: lockedDeletedID), "Locked Note")
        XCTAssertEqual(title(for: missingID), "Deleted Note")
        for (index, id) in bulkIDs.enumerated() { XCTAssertEqual(title(for: id), "Bulk \(index)") }

        let summaries = try repository.resolvedBacklinks(for: .note, id: hubID)
        XCTAssertEqual(summaries.count, endpoints.count)
        XCTAssertEqual(summaries.map(\.link.id), expectedOrder)
        XCTAssertEqual(Set(summaries.map(\.counterpart)), endpoints)
        XCTAssertTrue(summaries.allSatisfy { $0.direction == .outgoing })

        func assertMetadata(
            _ values: [ResolvedCrossLinkSummary], id: UUID, title: String, subtitle: String,
            icon: String = "doc.text", redacted: Bool = false,
            file: StaticString = #filePath, line: UInt = #line
        ) throws {
            let value = try XCTUnwrap(values.first { $0.counterpart.entityId == id }, file: file, line: line)
            XCTAssertEqual(value.title, title, file: file, line: line)
            XCTAssertEqual(value.subtitle, subtitle, file: file, line: line)
            XCTAssertEqual(value.iconName, icon, file: file, line: line)
            XCTAssertEqual(value.isRedactedLocked, redacted, file: file, line: line)
        }
        try assertMetadata(summaries, id: canonicalID, title: "Canonical winner", subtitle: "Canonical snippet")
        try assertMetadata(summaries, id: lowercaseOnlyID, title: "Lowercase fallback", subtitle: "Lowercase snippet")
        try assertMetadata(
            summaries, id: lockedID, title: "Locked Note", subtitle: "Protected", icon: "lock.fill", redacted: true
        )
        try assertMetadata(summaries, id: deletedID, title: "Deleted title", subtitle: "Recently Deleted")
        try assertMetadata(
            summaries, id: lockedDeletedID, title: "Locked Note", subtitle: "Protected",
            icon: "lock.fill", redacted: true
        )
        try assertMetadata(summaries, id: missingID, title: "Deleted Note", subtitle: "")
        let unlocked = try repository.resolvedBacklinks(
            for: .note, id: hubID, unlockedNoteIds: [lockedID, lockedDeletedID]
        )
        XCTAssertEqual(unlocked.map(\.link.id), expectedOrder)
        try assertMetadata(unlocked, id: lockedID, title: "Secret title", subtitle: "Secret snippet")
        try assertMetadata(unlocked, id: lockedDeletedID, title: "Locked deleted title", subtitle: "Recently Deleted")
    }
}
