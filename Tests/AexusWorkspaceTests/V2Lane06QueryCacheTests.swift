import Combine
import Foundation
import XCTest
@testable import AexusCore
@testable import AexusWorkspace

final class V2Lane06QueryCacheTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane06QueryCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @MainActor
    private func makeHarness() throws -> (WorkspaceRepository, WorkspaceStore) {
        let manager = try DatabaseManager(
            databaseURL: tempDir.appendingPathComponent("\(UUID().uuidString).sqlite")
        )
        let repository = WorkspaceRepository(database: manager)
        return (repository, WorkspaceStore(repository: repository))
    }

    @MainActor
    func testWillChangeReadCannotCacheOldItemsUnderNewRevision() throws {
        let (_, store) = try makeHarness()
        let database = try XCTUnwrap(store.createDatabase(title: "Reentrant", defaultView: .table))
        let item = try XCTUnwrap(store.createItem(inDatabase: database.id, title: "Before"))
        let controller = DatabaseV2Controller(store: store)
        controller.searchQueryByDatabaseId[database.id] = "Before"
        XCTAssertEqual(controller.queriedItems(for: database).map(\.id), [item.id])

        let startingRevision = store.itemsRevision
        var sawOldSnapshot = false
        let subscription = store.objectWillChange.sink {
            guard store.itemsRevision == startingRevision else { return }
            sawOldSnapshot = controller.queriedItems(for: database).map(\.id) == [item.id]
            _ = controller.groupedItems(for: database)
        }
        defer { subscription.cancel() }

        var updated = item
        updated.title = "After"
        store.saveItem(updated)

        XCTAssertTrue(sawOldSnapshot)
        XCTAssertTrue(controller.queriedItems(for: database).isEmpty)
        XCTAssertTrue(controller.groupedItems(for: database).flatMap(\.items).isEmpty)
    }

    @MainActor
    func testSearchWillChangeReadDoesNotPreservePreviousSearchResults() throws {
        let (_, store) = try makeHarness()
        let database = try XCTUnwrap(store.createDatabase(title: "Search", defaultView: .table))
        let alpha = try XCTUnwrap(store.createItem(inDatabase: database.id, title: "Alpha"))
        let beta = try XCTUnwrap(store.createItem(inDatabase: database.id, title: "Beta"))
        let controller = DatabaseV2Controller(store: store)
        controller.searchQueryByDatabaseId[database.id] = "Alpha"

        var observed: [UUID] = []
        let subscription = controller.objectWillChange.sink {
            observed = controller.queriedItems(for: database).map(\.id)
            _ = controller.groupedItems(for: database)
        }
        defer { subscription.cancel() }
        controller.searchQueryByDatabaseId[database.id] = "Beta"

        XCTAssertEqual(observed, [alpha.id])
        XCTAssertEqual(controller.queriedItems(for: database).map(\.id), [beta.id])
        XCTAssertEqual(controller.groupedItems(for: database).flatMap(\.items).map(\.id), [beta.id])
    }

    @MainActor
    func testRelationTargetMutationInvalidatesSourceQueryAndGroups() throws {
        let (_, store) = try makeHarness()
        let source = try XCTUnwrap(store.createDatabase(title: "Source", defaultView: .table))
        let target = try XCTUnwrap(store.createDatabase(title: "Target", defaultView: .table))
        let sourceItem = try XCTUnwrap(store.createItem(inDatabase: source.id, title: "Source row"))
        let targetItem = try XCTUnwrap(store.createItem(inDatabase: target.id, title: "Approved"))
        let controller = DatabaseV2Controller(store: store)
        let relation = RelationPropertySpec(name: "Dependency", targetDatabaseId: target.id)
        controller.updateConfig(for: source.id, persist: false) {
            $0.relations = [relation]
            $0.setRelatedItemIds([targetItem.id], forItem: sourceItem.id, relationPropertyId: relation.id)
            $0.filterGroup = FilterGroup(rules: [
                FilterRule(field: .relation(relation.id), op: .equals, value: "Approved")
            ])
        }
        XCTAssertEqual(controller.queriedItems(for: source).map(\.id), [sourceItem.id])
        XCTAssertEqual(controller.groupedItems(for: source).flatMap(\.items).map(\.id), [sourceItem.id])

        var changedTarget = targetItem
        changedTarget.title = "Rejected"
        store.saveItem(changedTarget)

        XCTAssertTrue(controller.queriedItems(for: source).isEmpty)
        XCTAssertTrue(controller.groupedItems(for: source).flatMap(\.items).isEmpty)
    }

    @MainActor
    func testSameDatabaseIDWithChangedColumnNameUsesIncomingSchema() throws {
        let (_, store) = try makeHarness()
        let database = try XCTUnwrap(store.createDatabase(title: "Schema", defaultView: .table))
        let column = try XCTUnwrap(database.columns.first)
        let item = try XCTUnwrap(store.createItem(
            inDatabase: database.id, title: "Row", columnId: column.id
        ))
        let controller = DatabaseV2Controller(store: store)
        controller.updateConfig(for: database.id, persist: false) {
            $0.filterGroup = FilterGroup(rules: [
                FilterRule(field: .status, op: .equals, value: column.name)
            ])
        }
        XCTAssertEqual(controller.queriedItems(for: database).map(\.id), [item.id])
        _ = controller.groupedItems(for: database)

        var changedSchema = database
        changedSchema.columns[0].name = "Renamed column"

        XCTAssertTrue(controller.queriedItems(for: changedSchema).isEmpty)
        XCTAssertTrue(controller.groupedItems(for: changedSchema).flatMap(\.items).isEmpty)
    }

    @MainActor
    func testIndirectNowFormulaRefreshesQueryAndGroupWithinSameDay() throws {
        let (_, store) = try makeHarness()
        let database = try XCTUnwrap(store.createDatabase(title: "Clock", defaultView: .table))
        let item = try XCTUnwrap(store.createItem(inDatabase: database.id, title: "Clock row"))
        let controller = DatabaseV2Controller(store: store)
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
            .addingTimeInterval(12 * 60 * 60)
        let later = first.addingTimeInterval(10)
        let clock = FormulaPropertySpec(name: "Clock", expression: "timestamp(NOW \n ())")
        let dependent = FormulaPropertySpec(name: "Dependent", expression: #"prop("Clock")"#)
        controller.updateConfig(for: database.id, persist: false) {
            $0.formulas = [clock, dependent]
            $0.filterGroup = FilterGroup(rules: [
                FilterRule(
                    field: .formula(dependent.id), op: .greaterThan,
                    value: String(first.timeIntervalSince1970 * 1000 + 5000)
                )
            ])
        }

        XCTAssertTrue(controller.queriedItems(for: database, now: first).isEmpty)
        XCTAssertTrue(controller.groupedItems(for: database, now: first).flatMap(\.items).isEmpty)
        XCTAssertEqual(controller.queriedItems(for: database, now: later).map(\.id), [item.id])
        XCTAssertEqual(
            controller.groupedItems(for: database, now: later).flatMap(\.items).map(\.id),
            [item.id]
        )
    }

    @MainActor
    func testRelativeDateFilterExpiresAcrossDayBoundaryWithoutDataMutation() throws {
        let (_, store) = try makeHarness()
        let database = try XCTUnwrap(store.createDatabase(title: "Calendar", defaultView: .table))
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
            .addingTimeInterval(12 * 60 * 60)
        let next = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: first))
        let item = try XCTUnwrap(store.createItem(
            inDatabase: database.id, title: "Due today", dueDate: first
        ))
        let controller = DatabaseV2Controller(store: store)
        controller.updateConfig(for: database.id, persist: false) {
            $0.filterGroup = FilterGroup(rules: [
                FilterRule(field: .dueDate, op: .equals, value: "today")
            ])
        }

        XCTAssertEqual(controller.queriedItems(for: database, now: first).map(\.id), [item.id])
        XCTAssertEqual(
            controller.groupedItems(for: database, now: first).flatMap(\.items).map(\.id),
            [item.id]
        )
        XCTAssertTrue(controller.queriedItems(for: database, now: next).isEmpty)
        XCTAssertTrue(controller.groupedItems(for: database, now: next).flatMap(\.items).isEmpty)
    }

    @MainActor
    func testUnloadedFallbackConfigIsReadAgainBeforeReusingResults() throws {
        let (repository, store) = try makeHarness()
        let controller = DatabaseV2Controller(store: store)
        let database = try XCTUnwrap(store.createDatabase(title: "Late database", defaultView: .table))
        let item = try XCTUnwrap(store.createItem(inDatabase: database.id, title: "Before"))
        XCTAssertNil(controller.configsByDatabaseId[database.id])

        var config = DatabaseAdvancedConfig(filterGroup: FilterGroup(rules: [
            FilterRule(field: .title, op: .equals, value: "Before")
        ]))
        try repository.saveAdvancedConfig(config, forDatabase: database.id)
        XCTAssertEqual(controller.queriedItems(for: database).map(\.id), [item.id])
        _ = controller.groupedItems(for: database)

        config.filterGroup = FilterGroup(rules: [
            FilterRule(field: .title, op: .equals, value: "After")
        ])
        try repository.saveAdvancedConfig(config, forDatabase: database.id)

        XCTAssertTrue(controller.queriedItems(for: database).isEmpty)
        XCTAssertTrue(controller.groupedItems(for: database).flatMap(\.items).isEmpty)
    }
}
