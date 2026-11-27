import XCTest
@testable import AexusCore
@testable import AexusWorkspace

final class BlockWorkspaceIntegrationTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var pageRepo: BlockPageRepository!
    private var wsRepo: WorkspaceRepository!
    private var noteRepo: NoteRepository!
    private var crossRepo: CrossLinkRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BlockWorkspaceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("workspace_v6.sqlite"))
        pageRepo = BlockPageRepository(database: db)
        wsRepo = WorkspaceRepository(database: db)
        noteRepo = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: tempDir))
        crossRepo = CrossLinkRepository(database: db)
    }

    override func tearDownWithError() throws {
        crossRepo = nil
        noteRepo = nil
        wsRepo = nil
        pageRepo = nil
        db = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
    }

    // MARK: - 1. Hierarchical BlockPage CRUD, Breadcrumbs, Cycle Prevention & Trash/Restore

    func testBlockPageHierarchyBreadcrumbsCycleGuardAndTrashRestore() throws {
        let root = try pageRepo.createPage(
            title: "Engineering Hub",
            icon: "hammer.fill",
            coverStyle: BlockPageCoverPreset.ocean.rawValue,
            isFavorite: true,
            isFullWidth: true,
            blocks: [
                .heading1("Architecture"),
                .callout("Zero external dependencies", icon: "🚀", tone: .blue),
                .todo("Ship Notion Workspace", isChecked: false),
                .todo("Verify SQLite WAL", isChecked: true)
            ],
            properties: ["Owner": "Platform Team", "Quarter": "2026-Q4"]
        )
        let sub = try pageRepo.createPage(title: "Storage Spec", parentPageId: root.id)
        let leaf = try pageRepo.createPage(title: "FTS5 Index", parentPageId: sub.id)

        // Breadcrumbs & Ancestors
        let ancestors = try pageRepo.fetchAncestors(pageId: leaf.id)
        XCTAssertEqual(ancestors.map(\.id), [root.id, sub.id])

        let breadcrumbs = try pageRepo.fetchBreadcrumbs(pageId: leaf.id)
        XCTAssertEqual(breadcrumbs.map(\.title), ["Engineering Hub", "Storage Spec", "FTS5 Index"])

        // Cycle prevention on movePage
        XCTAssertThrowsError(try pageRepo.movePage(id: root.id, toParent: root.id)) { error in
            guard case BlockPageRepositoryError.cyclicParentHierarchy = error else {
                XCTFail("Expected cyclicParentHierarchy, got \(error)")
                return
            }
        }
        XCTAssertThrowsError(try pageRepo.movePage(id: root.id, toParent: leaf.id)) { error in
            guard case BlockPageRepositoryError.cyclicParentHierarchy = error else {
                XCTFail("Expected cyclicParentHierarchy, got \(error)")
                return
            }
        }

        // Page tree & search
        let tree = try pageRepo.fetchPageTree()
        XCTAssertEqual(tree.count, 1)
        XCTAssertEqual(tree[0].children.first?.children.first?.id, leaf.id)
        XCTAssertEqual(try pageRepo.searchPages(query: "Platform Team").map(\.id), [root.id])
        XCTAssertEqual(try pageRepo.fetchFavoritePages().map(\.id), [root.id])

        // Soft delete cascades to descendants & restore recovers subtree
        try pageRepo.trashPage(id: sub.id)
        XCTAssertEqual(try pageRepo.fetchAllPages().map(\.id), [root.id])
        XCTAssertEqual(Set(try pageRepo.fetchDeletedPages().map(\.id)), Set([sub.id, leaf.id]))

        _ = try pageRepo.restorePage(id: sub.id)
        XCTAssertEqual(Set(try pageRepo.fetchAllPages().map(\.id)), Set([root.id, sub.id, leaf.id]))
    }

    // MARK: - 2. Multi-Column (2 & 3 Columns) Layout Engine & Synced Blocks Live Propagation

    func testMultiColumnTurnUnwrapRatioAdjustmentAndCrossPageSyncedBlocks() throws {
        let b1 = PageBlock.paragraph("Left Column Lead")
        let b2 = PageBlock.codeBlock("let x = 42", language: "swift")
        var blocks: [PageBlock] = [b1, b2]

        // Turn b1 into 2 columns -> resize to 3 columns -> adjust ratio -> unwrap losslessly
        blocks = BlockTreeEngine.turnIntoColumns(blockId: b1.id, columnCount: 2, in: blocks)
        let colBlock = try XCTUnwrap(blocks.first)
        XCTAssertEqual(colBlock.type, .columnList)
        XCTAssertEqual(colBlock.columns.count, 2)
        XCTAssertEqual(colBlock.columns.reduce(0) { $0 + $1.widthRatio }, 1.0, accuracy: 1e-6)

        var threeColBlocks = BlockTreeEngine.turnIntoColumns(blockId: colBlock.id, columnCount: 3, in: blocks)
        threeColBlocks[0].columns[2].blocks = [.todo("Column 3 Action", isChecked: true)]
        let adjustedCols = BlockTreeEngine.adjustColumnRatio(columns: threeColBlocks[0].columns, dividerIndex: 0, deltaRatio: 0.12)
        XCTAssertEqual(adjustedCols.reduce(0) { $0 + $1.widthRatio }, 1.0, accuracy: 1e-6)
        XCTAssertGreaterThan(adjustedCols[0].widthRatio, adjustedCols[1].widthRatio)

        // Shrinking from 3 columns back to 2 columns preserves non-empty blocks from column 3!
        let shrunkToTwo = BlockTreeEngine.turnIntoColumns(blockId: colBlock.id, columnCount: 2, in: threeColBlocks)
        XCTAssertEqual(shrunkToTwo[0].columns.count, 2)
        let flatTexts = BlockTreeEngine.flattenBlocks(shrunkToTwo).map { $0.block.ownPlainText }
        XCTAssertTrue(flatTexts.contains("Left Column Lead"))
        XCTAssertTrue(flatTexts.contains("Column 3 Action"))

        let unwrapped = BlockTreeEngine.unwrapColumns(blockId: colBlock.id, in: shrunkToTwo)
        XCTAssertFalse(unwrapped.contains(where: { $0.type == .columnList }))
        XCTAssertTrue(unwrapped.map(\.ownPlainText).contains("Column 3 Action"))

        // Synced Block creation, cross-page linking, live propagation & unlinking
        let hostA = try pageRepo.createPage(
            title: "Page A",
            blocks: [.callout("Shared OKR: 120Hz Smoothness", icon: "🎯", tone: .amber), .paragraph("Local body")]
        )
        let hostB = try pageRepo.createPage(title: "Page B", blocks: [.paragraph("Page B Intro")])

        let targetBlockId = hostA.blocks[0].id
        let syncCreated = try pageRepo.createSyncedBlock(
            inPageId: hostA.id,
            fromBlockIds: [targetBlockId],
            title: "OKR Banner"
        )
        let sourceId = syncCreated.sourcePage.id

        _ = try pageRepo.linkSyncedBlock(sourceId: sourceId, intoPageId: hostB.id)
        let refs = try pageRepo.fetchSyncedBlockReferences(sourceId: sourceId)
        XCTAssertEqual(Set(refs.map(\.pageId)), Set([hostA.id, hostB.id]))

        // Mutating canonical synced content updates BOTH Page A and Page B atomically!
        let updatedPageIds = try pageRepo.updateSyncedContent(
            sourceId: sourceId,
            blocks: [.callout("Updated Shared OKR: Zero Regression", icon: "✅", tone: .green)]
        )
        XCTAssertEqual(Set(updatedPageIds), Set([hostA.id, hostB.id]))

        let reloadedA = try XCTUnwrap(try pageRepo.fetchPage(id: hostA.id))
        let reloadedB = try XCTUnwrap(try pageRepo.fetchPage(id: hostB.id))
        XCTAssertTrue(reloadedA.plainText.contains("Updated Shared OKR: Zero Regression"))
        XCTAssertTrue(reloadedB.plainText.contains("Updated Shared OKR: Zero Regression"))

        // Unlinking on Page B detaches into independent local blocks
        let syncedBlockOnB = try XCTUnwrap(reloadedB.blocks.first(where: { $0.type == .syncedBlock }))
        let unlinkedB = try pageRepo.unlinkSyncedBlock(inPageId: hostB.id, syncedBlockId: syncedBlockOnB.id)
        XCTAssertFalse(unlinkedB.blocks.contains(where: { $0.type == .syncedBlock }))
        XCTAssertTrue(unlinkedB.plainText.contains("Updated Shared OKR: Zero Regression"))
    }

    // MARK: - 3. DatabaseV2 Formula Evaluator, Compound Filters, Multi-Sort, Grouping & Rollup

    func testDatabaseV2FormulaCompoundFilterSortGroupingSummaryAndRollup() throws {
        let folder = try noteRepo.defaultNotesFolder()

        // Create Sprint Tasks database & Epics database for cross-DB Relation/Rollup testing
        let todoCol = KanbanColumn(name: "Todo", colorHex: "#8E8E93", sortOrder: 0, isDefaultNewItemStage: true)
        let doingCol = KanbanColumn(name: "In Progress", colorHex: "#007AFF", sortOrder: 1)
        let doneCol = KanbanColumn(name: "Done", colorHex: "#34C759", sortOrder: 2, isCompletedStage: true)

        let pointsProp = DatabasePropertySchema(name: "Story Points", type: .number)
        let hoursProp = DatabasePropertySchema(name: "Hours", type: .number)
        let teamOptCore = PropertyOption(label: "Core", colorHex: "#5856D6")
        let teamOptUI = PropertyOption(label: "UI", colorHex: "#FF9500")
        let teamProp = DatabasePropertySchema(name: "Team", type: .select, options: [teamOptCore, teamOptUI])

        let tasksDB = try wsRepo.saveDatabase(
            WorkspaceDatabase(
                title: "Sprint Backlog",
                icon: "tablecells",
                colorHex: "#007AFF",
                folderId: folder.id,
                columns: [todoCol, doingCol, doneCol],
                properties: [pointsProp, hoursProp, teamProp],
                defaultView: .table
            )
        )
        let epicsDB = try wsRepo.saveDatabase(
            WorkspaceDatabase(
                title: "Q4 Epics",
                icon: "flag.fill",
                colorHex: "#AF52DE",
                folderId: folder.id,
                columns: [todoCol, doneCol],
                properties: [],
                defaultView: .board
            )
        )

        let now = Date(timeIntervalSince1970: 1_764_200_000)
        let item1 = try wsRepo.saveItem(
            WorkspaceItem(
                databaseId: tasksDB.id,
                title: "PDF Coordinate Mapper",
                columnId: doneCol.id,
                sortOrder: 0,
                isCompleted: true,
                dueDate: now,
                priority: .high,
                isFlagged: true,
                tags: ["study", "pdf"],
                propertyValues: [
                    pointsProp.id: .number(8),
                    hoursProp.id: .number(16),
                    teamProp.id: .select(teamOptCore.id)
                ]
            )
        )
        let item2 = try wsRepo.saveItem(
            WorkspaceItem(
                databaseId: tasksDB.id,
                title: "Multi-Column Block Handle",
                columnId: doingCol.id,
                sortOrder: 1,
                isCompleted: false,
                dueDate: now.addingTimeInterval(86_400 * 2),
                priority: .high,
                isFlagged: false,
                tags: ["workspace", "ui"],
                propertyValues: [
                    pointsProp.id: .number(5),
                    hoursProp.id: .number(10),
                    teamProp.id: .select(teamOptUI.id)
                ]
            )
        )
        let item3 = try wsRepo.saveItem(
            WorkspaceItem(
                databaseId: tasksDB.id,
                title: "Legacy Cleanup",
                columnId: todoCol.id,
                sortOrder: 2,
                isCompleted: false,
                dueDate: nil,
                priority: .low,
                isFlagged: false,
                tags: ["chore"],
                propertyValues: [
                    pointsProp.id: .number(2),
                    hoursProp.id: .number(3),
                    teamProp.id: .select(teamOptCore.id)
                ]
            )
        )
        let epicItem = try wsRepo.saveItem(
            WorkspaceItem(
                databaseId: epicsDB.id,
                title: "Super Suite Integration",
                columnId: todoCol.id
            )
        )

        // 1. Formula evaluation (arithmetic, conditional `if`, prop lookup, division-by-zero safety, cycle protection)
        let velocityFormula = FormulaPropertySpec(
            name: "Efficiency",
            expression: "if(prop(\"Hours\") > 0, round(prop(\"Story Points\") / prop(\"Hours\") * 100), 0)",
            format: .number(decimals: 0)
        )
        let labelFormula = FormulaPropertySpec(
            name: "Badge",
            expression: "concat(upper(prop(\"Team\")), \" · \", prop(\"Efficiency\"))"
        )
        let cycleA = FormulaPropertySpec(id: UUID(), name: "CycleA", expression: "prop(\"CycleB\") + 1")
        let cycleB = FormulaPropertySpec(id: UUID(), name: "CycleB", expression: "prop(\"CycleA\") + 1")

        var tasksConfig = DatabaseAdvancedConfig(
            activeViewType: .timeline,
            viewTabs: DatabaseAdvancedConfig.defaultSixViewTabs(defaultType: .table),
            formulas: [velocityFormula, labelFormula, cycleA, cycleB]
        )

        let v1 = DatabaseFormulaEvaluator.evaluate(
            expression: velocityFormula.expression,
            item: item1,
            database: tasksDB,
            config: tasksConfig,
            now: now
        )
        XCTAssertEqual(v1, .number(50))

        let badge1 = DatabaseFormulaEvaluator.evaluate(
            expression: labelFormula.expression,
            item: item1,
            database: tasksDB,
            config: tasksConfig,
            now: now
        )
        XCTAssertEqual(badge1, .text("CORE · 50"))

        // Circular formula must gracefully return .error without infinite recursion
        let cycResult = DatabaseFormulaEvaluator.evaluate(
            expression: cycleA.expression,
            item: item1,
            database: tasksDB,
            config: tasksConfig,
            now: now
        )
        if case .error = cycResult {
            // Expected safe cycle error
        } else {
            XCTFail("Expected circular formula guard to return .error, got \(cycResult)")
        }

        // 2. Compound FilterGroup (Priority == High OR Team == Core) AND Story Points >= 5
        tasksConfig.filterGroup = FilterGroup(
            conjunction: .and,
            rules: [
                FilterRule(field: .property(pointsProp.id), op: .greaterThanOrEqual, value: "5")
            ],
            subgroups: [
                FilterGroup(
                    conjunction: .or,
                    rules: [
                        FilterRule(field: .priority, op: .equals, value: "High"),
                        FilterRule(field: .property(teamProp.id), op: .equals, value: "Core")
                    ]
                )
            ]
        )
        tasksConfig.sortRules = [
            SortRule(field: .property(pointsProp.id), ascending: false)
        ]

        // Persist & reload DatabaseAdvancedConfig + parentPageId via SQLite v6 columns
        let hostPage = try pageRepo.createPage(
            title: "Sprint Command Deck",
            blocks: [.inlineDatabase(tasksDB.id, title: "Sprint Backlog")]
        )
        try wsRepo.saveAdvancedConfig(tasksConfig, forDatabase: tasksDB.id)
        try wsRepo.setParentPageId(hostPage.id, forDatabase: tasksDB.id)

        let reloadedConfig = try wsRepo.fetchAdvancedConfig(databaseId: tasksDB.id)
        XCTAssertEqual(reloadedConfig.activeViewType, .timeline)
        XCTAssertEqual(reloadedConfig.formulas.count, 4)
        XCTAssertEqual(try wsRepo.parentPageId(forDatabase: tasksDB.id), hostPage.id)

        let allTaskItems = [item1, item2, item3]
        let queried = DatabaseV2QueryEngine.queryItems(
            items: allTaskItems,
            database: tasksDB,
            config: reloadedConfig,
            now: now
        )
        XCTAssertEqual(queried.map(\.id), [item1.id, item2.id])

        // 3. Grouping by Custom Select Property & Column Summaries
        let groups = DatabaseV2QueryEngine.groupItems(
            allTaskItems,
            spec: GroupBySpec(field: .property(teamProp.id), ascending: true, hideEmptyGroups: true),
            database: tasksDB,
            now: now
        )
        XCTAssertEqual(groups.map(\.title), ["Core", "UI"])
        XCTAssertEqual(groups[0].items.count, 2)
        XCTAssertEqual(groups[1].items.count, 1)

        let sumPoints = DatabaseV2QueryEngine.computeSummary(
            items: allTaskItems,
            field: .property(pointsProp.id),
            function: .sum,
            database: tasksDB
        )
        XCTAssertEqual(sumPoints.numericValue, 15)
        XCTAssertEqual(sumPoints.formattedValue, "15")

        let checkedPct = DatabaseV2QueryEngine.computeSummary(
            items: allTaskItems,
            field: .isCompleted,
            function: .checkedPercent,
            database: tasksDB
        )
        XCTAssertEqual(checkedPct.formattedValue, "33.3%")

        // 4. Cross-Database Relation & Rollup + Timeline Dependency Cycle Guard
        let relSpec = RelationPropertySpec(name: "Sprint Tasks", targetDatabaseId: tasksDB.id)
        let rollupPoints = RollupPropertySpec(
            name: "Total Points",
            relationPropertyId: relSpec.id,
            targetField: .property(pointsProp.id),
            aggregation: .sum
        )
        var epicsConfig = DatabaseAdvancedConfig(relations: [relSpec], rollups: [rollupPoints])
        epicsConfig.setRelatedItemIds([item1.id, item2.id, item3.id], forItem: epicItem.id, relationPropertyId: relSpec.id)

        let rollupVal = DatabaseV2QueryEngine.evaluateRollup(
            rollupPoints,
            forItem: epicItem,
            database: epicsDB,
            config: epicsConfig,
            allDatabasesById: [epicsDB.id: epicsDB, tasksDB.id: tasksDB],
            allItemsByDatabase: [epicsDB.id: [epicItem], tasksDB.id: allTaskItems],
            now: now
        )
        XCTAssertEqual(rollupVal.numericValue, 15)

        let dep1 = TimelineDependencyEdge(fromItemId: item1.id, toItemId: item2.id)
        let dep2 = TimelineDependencyEdge(fromItemId: item2.id, toItemId: item3.id)
        XCTAssertTrue(DatabaseV2QueryEngine.canAddDependency(from: item1.id, to: item3.id, existing: [dep1]))
        XCTAssertFalse(DatabaseV2QueryEngine.canAddDependency(from: item3.id, to: item1.id, existing: [dep1, dep2]))

        // 5. CSV & Rich Markdown Export + Note <-> BlockPage Conversion + CrossLink Integration
        let csv = DatabaseV2QueryEngine.exportCSV(database: tasksDB, items: queried, config: reloadedConfig)
        XCTAssertTrue(csv.contains("PDF Coordinate Mapper"))
        XCTAssertTrue(csv.contains("Multi-Column Block Handle"))

        let md = BlockWorkspaceNoteBridge.exportRichMarkdown(
            page: hostPage,
            databasesById: [tasksDB.id: tasksDB],
            itemsByDatabaseId: [tasksDB.id: queried]
        )
        XCTAssertTrue(md.contains("# Sprint Command Deck"))
        XCTAssertTrue(md.contains("Sprint Backlog"))
        XCTAssertTrue(md.contains("PDF Coordinate Mapper"))

        let convertedNote = hostPage.toNote(folderId: folder.id)
        let savedNote = try noteRepo.saveNote(convertedNote)
        _ = try crossRepo.link(sourceKind: .blockPage, sourceId: hostPage.id, targetKind: .note, targetId: savedNote.id, relation: .derivedFrom)
        XCTAssertEqual(try crossRepo.links(for: .blockPage, id: hostPage.id).count, 1)
    }
}
