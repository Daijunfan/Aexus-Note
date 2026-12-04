import XCTest
@testable import AexusCore
@testable import AexusWorkspace

final class CommercialPolishM10WorkspaceTests: XCTestCase {

    @MainActor
    func testBlockWorkspaceQuickCaptureAndNoteBridgeRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommercialWorkspace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("ws.sqlite"))
        let wsRepo = WorkspaceRepository(database: db)
        let wsStore = WorkspaceStore(repository: wsRepo)
        let store = BlockWorkspaceStore(
            database: db,
            workspaceStore: wsStore
        )
        store.bootstrapIfNeeded()

        _ = store.openOrCreateTodayDailyBrief()
        let todosBefore = store.workspaceTodos.count
        store.quickCaptureToDailyBrief(text: "完成 M10 商业级 UI 巡检与回归验证", asTodo: true)
        XCTAssertEqual(store.workspaceTodos.count, todosBefore + 1)
        XCTAssertTrue(store.workspaceTodos.contains { $0.text.contains("M10 商业级 UI 巡检") })

        if let captured = store.workspaceTodos.first(where: { $0.text.contains("M10 商业级 UI 巡检") }) {
            XCTAssertFalse(captured.isChecked)
            store.toggleWorkspaceTodo(captured)
            let updated = store.workspaceTodos.first(where: { $0.blockId == captured.blockId })
            XCTAssertEqual(updated?.isChecked, true)
        }
    }
}
