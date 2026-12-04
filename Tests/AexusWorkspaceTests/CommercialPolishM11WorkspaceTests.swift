import XCTest
@testable import AexusCore
@testable import AexusWorkspace

final class CommercialPolishM11WorkspaceTests: XCTestCase {

    // MARK: - 1. BlockWorkspaceNoteBridge Todo Aggregation, GFM Table Export & MindMap Compilation

    func testWorkspaceTodoExtractionMarkdownDatabaseExportAndMindMapProvenance() {
        let now = Date()
        let activePage = BlockPage(
            title: "Q4 Launch Plan",
            icon: "sparkles",
            blocks: [
                .heading1("Milestones"),
                .todo("Ship Omni-Search ⌘K", isChecked: false),
                .todo("Archive legacy search rail icon", isChecked: true),
                .callout("Zero main-thread stalls", icon: "⚡️", tone: .amber)
            ],
            properties: ["Lead": "Design Engineering"],
            updatedAt: now
        )
        var deletedPage = BlockPage(
            title: "Trashed Draft",
            blocks: [.todo("Should never appear in Home todos", isChecked: false)],
            updatedAt: now.addingTimeInterval(60)
        )
        deletedPage.isDeleted = true

        var templatePage = BlockPage(
            title: "Blueprint",
            blocks: [.todo("Template placeholder todo", isChecked: false)],
            updatedAt: now.addingTimeInterval(120)
        )
        templatePage.isTemplate = true

        // 1. Todo aggregation ignores deleted & template pages, sorting pending tasks before completed
        let todos = BlockWorkspaceNoteBridge.extractWorkspaceTodos(from: [activePage, deletedPage, templatePage])
        XCTAssertEqual(todos.count, 2)
        XCTAssertEqual(todos[0].text, "Ship Omni-Search ⌘K")
        XCTAssertFalse(todos[0].isChecked)
        XCTAssertEqual(todos[1].text, "Archive legacy search rail icon")
        XCTAssertTrue(todos[1].isChecked)

        // Toggle todo block immutably
        let toggledBlocks = BlockWorkspaceNoteBridge.toggleTodoBlock(blockId: todos[0].blockId, in: activePage.blocks)
        let updatedTodos = BlockWorkspaceNoteBridge.extractWorkspaceTodos(
            from: [BlockPage(id: activePage.id, title: activePage.title, blocks: toggledBlocks)]
        )
        XCTAssertTrue(updatedTodos.allSatisfy { $0.isChecked })

        // 2. Rich Markdown export expands inlineDatabase with pipe-escaped cell text
        let colTodo = KanbanColumn(name: "In Progress", colorHex: "#007AFF", sortOrder: 0)
        let db = WorkspaceDatabase(
            title: "Sprint Board",
            icon: "tablecells",
            colorHex: "#007AFF",
            columns: [colTodo],
            defaultView: .table
        )
        let rowItem = WorkspaceItem(
            databaseId: db.id,
            title: "Polish Hover | Spring",
            columnId: colTodo.id,
            priority: .high
        )
        var pageWithDB = activePage
        pageWithDB.blocks.append(PageBlock(type: .inlineDatabase, inlineDatabaseId: db.id))

        let exportedMD = BlockWorkspaceNoteBridge.exportRichMarkdown(
            page: pageWithDB,
            databasesById: [db.id: db],
            itemsByDatabaseId: [db.id: [rowItem]]
        )
        XCTAssertTrue(exportedMD.contains("### 📊 Sprint Board"))
        XCTAssertTrue(exportedMD.contains("Polish Hover \\| Spring"))
        XCTAssertTrue(exportedMD.contains("- **Lead**: Design Engineering"))

        // 3. Compile BlockPage -> MindMapDocument preserves linkedBlockPageId provenance
        let compiledMap = BlockWorkspaceNoteBridge.compileToMindMap(activePage)
        XCTAssertEqual(compiledMap.rootNode?.title, "Q4 Launch Plan")
        XCTAssertEqual(compiledMap.rootNode?.linkedBlockPageId, activePage.id)
        XCTAssertGreaterThanOrEqual(compiledMap.nodes.count, 4)
    }

    // MARK: - 2. Multi-Column Extreme Drag Clamping & DatabaseV2Controller Shared Registry

    @MainActor
    func testExtremeColumnRatioClampingAndDatabaseV2DefaultSixViewTabs() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("M11Workspace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Extreme drag deltas (-10.0 and +10.0) must never produce negative, zero, or >1.0 column width ratios
        let lead = PageBlock.paragraph("Col 1")
        let initial = BlockTreeEngine.turnIntoColumns(
            blockId: lead.id,
            columnCount: 3,
            in: [lead]
        )
        let cols = try XCTUnwrap(initial.first?.columns)
        let slammedLeft = BlockTreeEngine.adjustColumnRatio(columns: cols, dividerIndex: 0, deltaRatio: -10.0)
        XCTAssertEqual(slammedLeft.reduce(0) { $0 + $1.widthRatio }, 1.0, accuracy: 1e-6)
        XCTAssertTrue(slammedLeft.allSatisfy { $0.widthRatio >= 0.10 })

        let slammedRight = BlockTreeEngine.adjustColumnRatio(columns: cols, dividerIndex: 1, deltaRatio: 10.0)
        XCTAssertEqual(slammedRight.reduce(0) { $0 + $1.widthRatio }, 1.0, accuracy: 1e-6)
        XCTAssertTrue(slammedRight.allSatisfy { $0.widthRatio >= 0.10 })

        // DatabaseV2Controller shared instance deduplication & default 6-view tabs
        let dbManager = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("ws_m11.sqlite"))
        let repo = WorkspaceRepository(database: dbManager)
        let store = WorkspaceStore(repository: repo)
        let c1 = DatabaseV2Controller.shared(for: store)
        let c2 = DatabaseV2Controller.shared(for: store)
        XCTAssertTrue(c1 === c2)

        let createdDB = try XCTUnwrap(store.createDatabase(title: "Roadmap V2", defaultView: .board))
        let cfg = c1.config(for: createdDB)
        XCTAssertEqual(cfg.viewTabs.count, 6, "Expected all 6 canonical database view tabs initialized")
        XCTAssertFalse(cfg.templates.isEmpty, "Expected starter row templates initialized")
    }
}
