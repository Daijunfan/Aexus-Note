import SwiftUI
import XCTest
@testable import AexusCore
@testable import AexusWorkspace

final class PlaceholderTests: XCTestCase {
    func testWorkspaceStubsInitializeCleanly() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusWorkspaceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("workspace.sqlite"))
        let repo = WorkspaceRepository(database: db)
        let store = WorkspaceStore(repository: repo)

        let studio = DatabaseStudioView(
            store: store,
            availableNotes: [(id: UUID(), title: "Sample Note")],
            accentColor: .accentColor,
            accentHex: "#007AFF"
        )
        XCTAssertEqual(studio.accentHex, "#007AFF")
        XCTAssertEqual(studio.availableNotes.count, 1)

        let dbId = UUID()
        let inlineBlock = InlineDatabaseBlockView(
            store: store,
            databaseId: dbId,
            preferredViewType: .board,
            availableNotes: [],
            accentColor: .accentColor,
            onOpenFullStudio: { _, _ in }
        )
        XCTAssertEqual(inlineBlock.databaseId, dbId)
        XCTAssertEqual(inlineBlock.preferredViewType, .board)
    }
}
