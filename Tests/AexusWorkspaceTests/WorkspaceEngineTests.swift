import Foundation
import SwiftUI
import XCTest
@testable import AexusCore
@testable import AexusWorkspace

final class WorkspaceEngineTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusWorkspaceEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @MainActor
    private func makeHarness(seed: Bool = false) throws -> (DatabaseManager, WorkspaceRepository, WorkspaceStore) {
        let dbURL = tempDir.appendingPathComponent("\(UUID().uuidString).sqlite")
        let db = try DatabaseManager(databaseURL: dbURL)
        let repo = WorkspaceRepository(database: db)
        if seed {
            _ = try WorkspaceSeeder.seedDefaultsIfNeeded(using: repo)
        }
        let store = WorkspaceStore(repository: repo)
        return (db, repo, store)
    }

    // MARK: - Store Initialization & Smart List Counts

    @MainActor
    func testStoreInitializationAndSeededSmartListCountsAccuracy() throws {
        let (_, _, store) = try makeHarness(seed: true)

        XCTAssertEqual(store.databases.count, 2)
        XCTAssertNotNil(store.systemRemindersDatabase)
        XCTAssertEqual(store.systemRemindersDatabase?.title, "Tasks & Reminders")
        XCTAssertGreaterThanOrEqual(store.allItems.count, 8)
        XCTAssertTrue(store.isShowingSmartList)
        XCTAssertEqual(store.currentSmartList, .today)

        // Every ReminderSmartList case should have an exact count matching items(forSmartList:)
        for list in ReminderSmartList.allCases {
            XCTAssertNotNil(store.smartListCounts[list], "Missing count for \(list)")
            XCTAssertEqual(
                store.smartListCounts[list],
                store.items(forSmartList: list).count,
                "Count mismatch for Smart List \(list)"
            )
        }

        // Verify deterministic Smart List boundary conditions (yesterday, today, start of tomorrow, unscheduled, completed)
        let (_, _, customStore) = try makeHarness(seed: false)
        let db = try XCTUnwrap(customStore.createDatabase(title: "Boundary Checks", defaultView: .reminders))
        let doneCol = try XCTUnwrap(db.completedColumn)
        let openCol = try XCTUnwrap(db.firstOpenColumn)

        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding: .day, value: -1, to: startOfToday)!
        let todayNoon = cal.date(byAdding: .hour, value: 12, to: startOfToday)!
        let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday)!

        _ = customStore.createItem(inDatabase: db.id, title: "Overdue Task", columnId: openCol.id, dueDate: yesterday, priority: .high)
        _ = customStore.createItem(inDatabase: db.id, title: "Due Today Flagged", columnId: openCol.id, dueDate: todayNoon, hasTime: true, priority: .medium, isFlagged: true)
        _ = customStore.createItem(inDatabase: db.id, title: "Due Start of Tomorrow", columnId: openCol.id, dueDate: startOfTomorrow, priority: .low)
        _ = customStore.createItem(inDatabase: db.id, title: "Flagged Unscheduled", columnId: openCol.id, dueDate: nil, isFlagged: true)
        _ = customStore.createItem(inDatabase: db.id, title: "Completed Today", columnId: doneCol.id, dueDate: startOfToday, isFlagged: true)

        XCTAssertEqual(customStore.smartListCounts[.today], 2)       // Overdue + Due Today (tomorrow excluded!)
        XCTAssertEqual(customStore.smartListCounts[.scheduled], 3)   // Overdue + Today + Tomorrow (completed excluded!)
        XCTAssertEqual(customStore.smartListCounts[.flagged], 2)     // Due Today + Flagged Unscheduled (completed excluded!)
        XCTAssertEqual(customStore.smartListCounts[.all], 4)         // All uncompleted items
        XCTAssertEqual(customStore.smartListCounts[.completed], 1)   // Completed Today
    }

    // MARK: - toggleItemCompleted Bi-Directional Sync

    @MainActor
    func testToggleItemCompletedSyncsKanbanColumnSmartCountsAndNoteCallback() throws {
        let (_, _, store) = try makeHarness(seed: false)
        let db = try XCTUnwrap(store.createDatabase(title: "Sync Board", defaultView: .board))
        let todoCol = try XCTUnwrap(db.sortedColumns.first(where: { $0.name == "To Do" }))
        let inProgressCol = try XCTUnwrap(db.sortedColumns.first(where: { $0.name == "In Progress" }))
        let doneCol = try XCTUnwrap(db.completedColumn)

        let noteId = UUID()
        let checklistItemId = UUID()
        let linkedItem = try XCTUnwrap(store.createItem(
            inDatabase: db.id,
            title: "Ship Wave 2",
            columnId: inProgressCol.id,
            dueDate: Calendar.current.startOfDay(for: Date()),
            isFlagged: true,
            linkedNoteId: noteId,
            linkedChecklistItemId: checklistItemId
        ))

        // Partial linkage (only noteId, no checklistItemId) must NOT fire checklist callback
        let partialLinkedItem = try XCTUnwrap(store.createItem(
            inDatabase: db.id,
            title: "Note-Only Reference",
            columnId: todoCol.id,
            linkedNoteId: noteId,
            linkedChecklistItemId: nil
        ))

        store.openItemDetail(linkedItem)
        XCTAssertEqual(store.inspectedItem?.id, linkedItem.id)

        var syncedEvents: [(UUID, UUID, Bool)] = []
        store.onItemCompletionSyncedToNote = { nId, cId, completed in
            syncedEvents.append((nId, cId, completed))
        }

        XCTAssertEqual(store.smartListCounts[.today], 1)
        XCTAssertEqual(store.smartListCounts[.completed], 0)

        // Toggle false -> true
        store.toggleItemCompleted(id: linkedItem.id)

        let afterComplete = try XCTUnwrap(store.allItems.first(where: { $0.id == linkedItem.id }))
        XCTAssertTrue(afterComplete.isCompleted)
        XCTAssertNotNil(afterComplete.completedAt)
        XCTAssertEqual(afterComplete.columnId, doneCol.id)
        XCTAssertEqual(store.inspectedItem?.isCompleted, true)
        XCTAssertEqual(store.inspectedItem?.columnId, doneCol.id)
        XCTAssertEqual(store.smartListCounts[.today], 0)
        XCTAssertEqual(store.smartListCounts[.completed], 1)

        XCTAssertEqual(syncedEvents.count, 1)
        XCTAssertEqual(syncedEvents[0].0, noteId)
        XCTAssertEqual(syncedEvents[0].1, checklistItemId)
        XCTAssertEqual(syncedEvents[0].2, true)

        // Toggle true -> false (moves back to first non-completed column: To Do)
        store.toggleItemCompleted(id: linkedItem.id)

        let afterReopen = try XCTUnwrap(store.allItems.first(where: { $0.id == linkedItem.id }))
        XCTAssertFalse(afterReopen.isCompleted)
        XCTAssertNil(afterReopen.completedAt)
        XCTAssertEqual(afterReopen.columnId, todoCol.id)
        XCTAssertEqual(store.inspectedItem?.isCompleted, false)
        XCTAssertEqual(store.smartListCounts[.today], 1)
        XCTAssertEqual(store.smartListCounts[.completed], 0)

        XCTAssertEqual(syncedEvents.count, 2)
        XCTAssertEqual(syncedEvents[1].0, noteId)
        XCTAssertEqual(syncedEvents[1].1, checklistItemId)
        XCTAssertEqual(syncedEvents[1].2, false)

        // Partial-linked item toggles completion cleanly without firing callback
        store.toggleItemCompleted(id: partialLinkedItem.id)
        XCTAssertEqual(syncedEvents.count, 2)
        XCTAssertEqual(store.allItems.first(where: { $0.id == partialLinkedItem.id })?.isCompleted, true)
    }

    // MARK: - moveItemToColumn Sync

    @MainActor
    func testMoveItemToColumnToAndFromDoneFlipsCompletionAndFiresCallback() throws {
        let (_, _, store) = try makeHarness(seed: false)
        let db = try XCTUnwrap(store.createDatabase(title: "Kanban Sync", defaultView: .board))
        let todoCol = try XCTUnwrap(db.sortedColumns.first(where: { $0.name == "To Do" }))
        let inProgressCol = try XCTUnwrap(db.sortedColumns.first(where: { $0.name == "In Progress" }))
        let doneCol = try XCTUnwrap(db.completedColumn)

        let noteId = UUID()
        let checklistId = UUID()
        let item = try XCTUnwrap(store.createItem(
            inDatabase: db.id,
            title: "Drag Card Across Stages",
            columnId: todoCol.id,
            linkedNoteId: noteId,
            linkedChecklistItemId: checklistId
        ))

        var syncedEvents: [(UUID, UUID, Bool)] = []
        store.onItemCompletionSyncedToNote = { nId, cId, completed in
            syncedEvents.append((nId, cId, completed))
        }

        // Moving between two open columns (To Do -> In Progress) does NOT change completion or fire callback
        store.moveItemToColumn(itemId: item.id, columnId: inProgressCol.id)
        let inProgressItem = try XCTUnwrap(store.allItems.first(where: { $0.id == item.id }))
        XCTAssertEqual(inProgressItem.columnId, inProgressCol.id)
        XCTAssertFalse(inProgressItem.isCompleted)
        XCTAssertTrue(syncedEvents.isEmpty)

        // Moving into Done flips isCompleted = true and fires callback
        store.moveItemToColumn(itemId: item.id, columnId: doneCol.id)
        let doneItem = try XCTUnwrap(store.allItems.first(where: { $0.id == item.id }))
        XCTAssertEqual(doneItem.columnId, doneCol.id)
        XCTAssertTrue(doneItem.isCompleted)
        XCTAssertNotNil(doneItem.completedAt)
        XCTAssertEqual(syncedEvents.count, 1)
        XCTAssertEqual(syncedEvents[0].0, noteId)
        XCTAssertEqual(syncedEvents[0].1, checklistId)
        XCTAssertEqual(syncedEvents[0].2, true)

        // Moving out of Done back to To Do flips isCompleted = false and fires callback
        store.moveItemToColumn(itemId: item.id, columnId: todoCol.id, sortOrder: 0)
        let reopenedItem = try XCTUnwrap(store.allItems.first(where: { $0.id == item.id }))
        XCTAssertEqual(reopenedItem.columnId, todoCol.id)
        XCTAssertEqual(reopenedItem.sortOrder, 0)
        XCTAssertFalse(reopenedItem.isCompleted)
        XCTAssertNil(reopenedItem.completedAt)
        XCTAssertEqual(syncedEvents.count, 2)
        XCTAssertEqual(syncedEvents[1].2, false)
    }

    // MARK: - sendNoteChecklistToReminders Idempotency & syncFromNoteChecklist

    @MainActor
    func testSendNoteChecklistToRemindersIsIdempotentAndSyncsFromNote() throws {
        let (_, _, store) = try makeHarness(seed: true)
        let remindersDB = try XCTUnwrap(store.systemRemindersDatabase)
        let initialTotal = store.allItems.count

        let noteId = UUID()
        let checklistItemId = UUID()

        let first = try XCTUnwrap(store.sendNoteChecklistToReminders(
            noteId: noteId,
            checklistItemId: checklistItemId,
            title: "Book dentist appointment",
            isCompleted: false
        ))
        XCTAssertEqual(first.databaseId, remindersDB.id)
        XCTAssertEqual(first.linkedNoteId, noteId)
        XCTAssertEqual(first.linkedChecklistItemId, checklistItemId)
        XCTAssertFalse(first.isCompleted)
        XCTAssertEqual(store.allItems.count, initialTotal + 1)

        // Invoking a second time for the exact same (noteId, checklistItemId) returns the existing item without duplicating
        let second = try XCTUnwrap(store.sendNoteChecklistToReminders(
            noteId: noteId,
            checklistItemId: checklistItemId,
            title: "Book dentist appointment (updated)",
            isCompleted: false
        ))
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(second.title, "Book dentist appointment (updated)")
        XCTAssertEqual(store.allItems.count, initialTotal + 1)

        // Syncing completion from note updates item & moves to Done column
        store.syncFromNoteChecklist(noteId: noteId, checklistItemId: checklistItemId, isCompleted: true)
        let synced = try XCTUnwrap(store.allItems.first(where: { $0.id == first.id }))
        XCTAssertTrue(synced.isCompleted)
        XCTAssertEqual(synced.columnId, remindersDB.completedColumn?.id)

        // Syncing incomplete from note moves back to open column
        store.syncFromNoteChecklist(noteId: noteId, checklistItemId: checklistItemId, isCompleted: false)
        let reopened = try XCTUnwrap(store.allItems.first(where: { $0.id == first.id }))
        XCTAssertFalse(reopened.isCompleted)
        XCTAssertEqual(reopened.columnId, remindersDB.firstOpenColumn?.id)
    }

    // MARK: - Custom Properties & Filtering / Sorting

    @MainActor
    func testAddPropertyAndCustomPropertyValuePersistenceAcrossReloadAndFilters() throws {
        let (_, _, store) = try makeHarness(seed: false)
        let db = try XCTUnwrap(store.createDatabase(title: "CRM Table", icon: "tablecells", defaultView: .table))

        let optAlpha = PropertyOption(label: "Alpha", colorHex: "#007AFF")
        let optBeta = PropertyOption(label: "Beta", colorHex: "#34C759")
        let tagIOS = PropertyOption(label: "macOS", colorHex: "#AF52DE")
        let tagPerf = PropertyOption(label: "Perf", colorHex: "#FF9500")

        store.addProperty(databaseId: db.id, name: "Owner", type: .text)
        store.addProperty(databaseId: db.id, name: "Effort", type: .number)
        store.addProperty(databaseId: db.id, name: "Track", type: .select, options: [optAlpha, optBeta])
        store.addProperty(databaseId: db.id, name: "Labels", type: .multiSelect, options: [tagIOS, tagPerf])
        store.addProperty(databaseId: db.id, name: "Launch", type: .date)
        store.addProperty(databaseId: db.id, name: "Approved", type: .checkbox)
        store.addProperty(databaseId: db.id, name: "Spec", type: .url)

        let updatedDB = try XCTUnwrap(store.databases.first(where: { $0.id == db.id }))
        XCTAssertEqual(updatedDB.properties.count, 7)

        let ownerProp = try XCTUnwrap(updatedDB.properties.first(where: { $0.name == "Owner" }))
        let effortProp = try XCTUnwrap(updatedDB.properties.first(where: { $0.name == "Effort" }))
        let trackProp = try XCTUnwrap(updatedDB.properties.first(where: { $0.name == "Track" }))
        let labelsProp = try XCTUnwrap(updatedDB.properties.first(where: { $0.name == "Labels" }))
        let launchProp = try XCTUnwrap(updatedDB.properties.first(where: { $0.name == "Launch" }))
        let approvedProp = try XCTUnwrap(updatedDB.properties.first(where: { $0.name == "Approved" }))
        let specProp = try XCTUnwrap(updatedDB.properties.first(where: { $0.name == "Spec" }))

        let launchDate = Date(timeIntervalSince1970: 1_760_000_000)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let nextWeek = Calendar.current.date(byAdding: .day, value: 7, to: Date())!

        var itemA = try XCTUnwrap(store.createItem(
            inDatabase: db.id,
            title: "Zebra Spec",
            dueDate: nextWeek,
            priority: .low
        ))
        itemA.propertyValues = [
            ownerProp.id: .text("Alice"),
            effortProp.id: .number(3.5),
            trackProp.id: .select(optAlpha.id),
            labelsProp.id: .multiSelect([tagIOS.id, tagPerf.id]),
            launchProp.id: .date(launchDate),
            approvedProp.id: .checkbox(true),
            specProp.id: .url("https://aexus.example/spec-a")
        ]
        store.saveItem(itemA)

        var itemB = try XCTUnwrap(store.createItem(
            inDatabase: db.id,
            title: "Anchor Migration",
            dueDate: tomorrow,
            priority: .high
        ))
        itemB.propertyValues = [
            ownerProp.id: .text("Bob"),
            trackProp.id: .select(optBeta.id),
            approvedProp.id: .checkbox(false)
        ]
        store.saveItem(itemB)

        let doneCol = try XCTUnwrap(updatedDB.completedColumn)
        let itemC = try XCTUnwrap(store.createItem(
            inDatabase: db.id,
            title: "Completed Archive",
            columnId: doneCol.id,
            priority: .medium
        ))

        // Persist and reload from SQLite
        store.reloadAll()

        let reloadedA = try XCTUnwrap(store.allItems.first(where: { $0.id == itemA.id }))
        XCTAssertEqual(reloadedA.propertyValues[ownerProp.id], .text("Alice"))
        XCTAssertEqual(reloadedA.propertyValues[effortProp.id], .number(3.5))
        XCTAssertEqual(reloadedA.propertyValues[trackProp.id], .select(optAlpha.id))
        XCTAssertEqual(reloadedA.propertyValues[labelsProp.id], .multiSelect([tagIOS.id, tagPerf.id]))
        XCTAssertEqual(reloadedA.propertyValues[launchProp.id], .date(launchDate))
        XCTAssertEqual(reloadedA.propertyValues[approvedProp.id], .checkbox(true))
        XCTAssertEqual(reloadedA.propertyValues[specProp.id], .url("https://aexus.example/spec-a"))

        // Filter: showCompletedItems == false
        store.selectDatabase(db.id, viewType: .table)
        store.showCompletedItems = false
        let openOnly = store.items(forDatabase: db.id, applyCurrentFilters: true)
        XCTAssertEqual(Set(openOnly.map(\.id)), [itemA.id, itemB.id])
        XCTAssertFalse(openOnly.contains(where: { $0.id == itemC.id }))

        // Filter: search query matching custom text property ("Alice")
        store.showCompletedItems = true
        store.filterQuery = "Alice"
        let searchMatched = store.items(forDatabase: db.id, applyCurrentFilters: true)
        XCTAssertEqual(searchMatched.map(\.id), [itemA.id])

        // Filter: custom property filter (select option label & checkbox "No" including unset rows)
        store.filterQuery = ""
        store.selectedFilterPropertyId = trackProp.id
        store.selectedFilterValue = "Alpha"
        XCTAssertEqual(store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id), [itemA.id])

        store.selectedFilterPropertyId = approvedProp.id
        store.selectedFilterValue = "No"
        XCTAssertEqual(Set(store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id)), [itemB.id, itemC.id])

        // Clear property filter and verify sorting by title, priority, and dueDate
        store.selectedFilterPropertyId = nil
        store.selectedFilterValue = nil

        store.sortKey = .title
        store.sortAscending = true
        XCTAssertEqual(
            store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.title),
            ["Anchor Migration", "Completed Archive", "Zebra Spec"]
        )

        store.sortKey = .title
        store.sortAscending = false
        XCTAssertEqual(
            store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.title),
            ["Zebra Spec", "Completed Archive", "Anchor Migration"]
        )

        store.sortKey = .priority
        store.sortAscending = false
        XCTAssertEqual(
            store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id),
            [itemB.id, itemC.id, itemA.id]
        )

        store.sortKey = .dueDate
        store.sortAscending = true
        let byDueDate = store.items(forDatabase: db.id, applyCurrentFilters: true)
        XCTAssertEqual(byDueDate.map(\.id), [itemB.id, itemA.id, itemC.id])
    }

    // MARK: - Columns, Subtasks & Reorder

    @MainActor
    func testAddColumnsSubtasksAndToggleSubtasksPersistCleanly() throws {
        let (_, _, store) = try makeHarness(seed: false)
        let db = try XCTUnwrap(store.createDatabase(title: "Engineering", defaultView: .board))
        let initialColCount = db.columns.count

        // Add custom QA column with WIP limit
        store.addColumn(databaseId: db.id, name: "QA Review", colorHex: "#AF52DE", wipLimit: 2, isCompletedStage: false)
        let dbAfterAdd = try XCTUnwrap(store.databases.first(where: { $0.id == db.id }))
        XCTAssertEqual(dbAfterAdd.columns.count, initialColCount + 1)
        let qaCol = try XCTUnwrap(dbAfterAdd.columns.first(where: { $0.name == "QA Review" }))
        XCTAssertEqual(qaCol.wipLimit, 2)
        XCTAssertFalse(qaCol.isCompletedStage)

        // Create item inside QA Review and add/toggle/delete subtasks
        let task = try XCTUnwrap(store.createItem(inDatabase: db.id, title: "Verify Migrations", columnId: qaCol.id))
        store.addSubtask(itemId: task.id, title: "Check v1 snapshot")
        store.addSubtask(itemId: task.id, title: "Check foreign key cascades")

        let withSubs = try XCTUnwrap(store.allItems.first(where: { $0.id == task.id }))
        XCTAssertEqual(withSubs.subtasks.count, 2)
        XCTAssertEqual(withSubs.completedSubtaskCount, 0)

        let firstSubId = withSubs.subtasks[0].id
        let secondSubId = withSubs.subtasks[1].id

        store.toggleSubtask(itemId: task.id, subtaskId: firstSubId)
        let afterToggle = try XCTUnwrap(store.allItems.first(where: { $0.id == task.id }))
        XCTAssertTrue(afterToggle.subtasks[0].isCompleted)
        XCTAssertEqual(afterToggle.completedSubtaskCount, 1)

        store.deleteSubtask(itemId: task.id, subtaskId: secondSubId)
        let afterDeleteSub = try XCTUnwrap(store.allItems.first(where: { $0.id == task.id }))
        XCTAssertEqual(afterDeleteSub.subtasks.count, 1)
        XCTAssertEqual(afterDeleteSub.subtasks[0].id, firstSubId)

        // Deleting a column reassigns its items to a fallback open column instead of orphaning them
        store.deleteColumn(databaseId: db.id, columnId: qaCol.id)
        let dbAfterDelete = try XCTUnwrap(store.databases.first(where: { $0.id == db.id }))
        XCTAssertFalse(dbAfterDelete.columns.contains(where: { $0.id == qaCol.id }))
        let reassignedTask = try XCTUnwrap(store.allItems.first(where: { $0.id == task.id }))
        XCTAssertTrue(dbAfterDelete.columns.contains(where: { $0.id == reassignedTask.columnId }))
    }

    // MARK: - Multi-View SwiftUI Smoke Construction

    @MainActor
    func testAllWorkspaceViewsConstructCleanlyWithExpectedAPIContracts() throws {
        let (_, _, store) = try makeHarness(seed: true)
        let db = try XCTUnwrap(store.databases.first)
        let item = try XCTUnwrap(store.allItems.first)
        let noteTuple = (id: UUID(), title: "Architecture Spec")

        let studio = DatabaseStudioView(
            store: store,
            availableNotes: [noteTuple],
            accentColor: .accentColor,
            accentHex: "#007AFF"
        )
        XCTAssertEqual(studio.accentHex, "#007AFF")
        XCTAssertEqual(studio.availableNotes.count, 1)

        let inlineBlock = InlineDatabaseBlockView(
            store: store,
            databaseId: db.id,
            preferredViewType: .table,
            availableNotes: [noteTuple],
            accentColor: .accentColor,
            onOpenFullStudio: { _, _ in },
            onUpdateBlock: { _, _ in }
        )
        XCTAssertEqual(inlineBlock.databaseId, db.id)
        XCTAssertEqual(inlineBlock.preferredViewType, .table)

        let tableView = DatabaseTableView(store: store, database: db, compact: false, accentColor: .accentColor)
        XCTAssertEqual(tableView.database.id, db.id)

        let calendarView = DatabaseCalendarView(store: store, database: db, compact: true, accentColor: .accentColor)
        XCTAssertTrue(calendarView.compact)

        let galleryView = DatabaseGalleryView(store: store, database: db, compact: false, accentColor: .accentColor)
        XCTAssertEqual(galleryView.database.id, db.id)

        let detailSheet = ItemDetailSheet(store: store, itemId: item.id, availableNotes: [noteTuple], accentColor: .accentColor)
        XCTAssertEqual(detailSheet.itemId, item.id)
    }

    // MARK: - Regression Tests (CRITICAL-1, HIGH-3, MEDIUM-1)

    @MainActor
    func testCompactTableDescendingSortStrictWeakOrderingWithEqualFields() throws {
        let dbId = UUID()
        let colId = UUID()
        let sharedDate = Date(timeIntervalSince1970: 1_760_000_000)

        let equalItems: [WorkspaceItem] = (0..<5).map { _ in
            WorkspaceItem(
                id: UUID(),
                databaseId: dbId,
                title: "Identical Task",
                columnId: colId,
                sortOrder: 0,
                dueDate: sharedDate,
                priority: .medium,
                createdAt: sharedDate,
                updatedAt: sharedDate
            )
        }

        let undatedEqualItems: [WorkspaceItem] = (0..<5).map { _ in
            WorkspaceItem(
                id: UUID(),
                databaseId: dbId,
                title: "Identical Undated",
                columnId: colId,
                sortOrder: 0,
                dueDate: nil,
                priority: .none,
                createdAt: sharedDate,
                updatedAt: sharedDate
            )
        }

        for key in WorkspaceSortKey.allCases {
            let descEqual = DatabaseTableView.sortCompactItems(equalItems, by: key, ascending: false)
            let descEqualAgain = DatabaseTableView.sortCompactItems(equalItems, by: key, ascending: false)
            XCTAssertEqual(descEqual.count, 5)
            XCTAssertEqual(Set(descEqual.map(\.id)), Set(equalItems.map(\.id)))
            XCTAssertEqual(descEqual.map(\.id), descEqualAgain.map(\.id))

            let ascEqual = DatabaseTableView.sortCompactItems(equalItems, by: key, ascending: true)
            XCTAssertEqual(ascEqual.count, 5)
            XCTAssertEqual(Set(ascEqual.map(\.id)), Set(equalItems.map(\.id)))

            let descUndated = DatabaseTableView.sortCompactItems(undatedEqualItems, by: key, ascending: false)
            XCTAssertEqual(descUndated.count, 5)
            XCTAssertEqual(Set(descUndated.map(\.id)), Set(undatedEqualItems.map(\.id)))
        }

        // Mixed dated (with ties) + undated descending: dated items precede undated, newer before older.
        let earlier = sharedDate.addingTimeInterval(-86_400)
        let later = sharedDate.addingTimeInterval(86_400)
        let mixed: [WorkspaceItem] = [
            WorkspaceItem(databaseId: dbId, title: "Undated 1", columnId: colId, sortOrder: 0, dueDate: nil, createdAt: sharedDate, updatedAt: sharedDate),
            WorkspaceItem(databaseId: dbId, title: "Earlier", columnId: colId, sortOrder: 1, dueDate: earlier, createdAt: sharedDate, updatedAt: sharedDate),
            WorkspaceItem(databaseId: dbId, title: "Later A", columnId: colId, sortOrder: 2, dueDate: later, createdAt: sharedDate, updatedAt: sharedDate),
            WorkspaceItem(databaseId: dbId, title: "Later B", columnId: colId, sortOrder: 3, dueDate: later, createdAt: sharedDate, updatedAt: sharedDate),
            WorkspaceItem(databaseId: dbId, title: "Undated 2", columnId: colId, sortOrder: 4, dueDate: nil, createdAt: sharedDate, updatedAt: sharedDate)
        ]
        let sortedMixed = DatabaseTableView.sortCompactItems(mixed, by: .dueDate, ascending: false)
        XCTAssertEqual(sortedMixed.map(\.title), ["Later A", "Later B", "Earlier", "Undated 1", "Undated 2"])
    }

    @MainActor
    func testUpdateColumnTogglingIsCompletedStageSyncsItemsAndFiresNoteCallback() throws {
        let (_, _, store) = try makeHarness(seed: false)
        let db = try XCTUnwrap(store.createDatabase(title: "Release Pipeline", defaultView: .board))
        store.addColumn(databaseId: db.id, name: "QA Signoff", colorHex: "#AF52DE", isCompletedStage: false)

        let updatedDb = try XCTUnwrap(store.databases.first(where: { $0.id == db.id }))
        var qaCol = try XCTUnwrap(updatedDb.columns.first(where: { $0.name == "QA Signoff" }))

        let noteId = UUID()
        let checklistId = UUID()
        let linkedItem = try XCTUnwrap(store.createItem(
            inDatabase: db.id,
            title: "Verify Checklist Sync",
            columnId: qaCol.id,
            linkedNoteId: noteId,
            linkedChecklistItemId: checklistId
        ))
        let plainItem = try XCTUnwrap(store.createItem(
            inDatabase: db.id,
            title: "Unlinked QA Task",
            columnId: qaCol.id
        ))
        XCTAssertFalse(linkedItem.isCompleted)
        XCTAssertFalse(plainItem.isCompleted)

        var syncedEvents: [(UUID, UUID, Bool)] = []
        store.onItemCompletionSyncedToNote = { nId, cId, completed in
            syncedEvents.append((nId, cId, completed))
        }

        // Mark QA Signoff as a completed stage -> both items flip to completed and note callback fires once
        qaCol.isCompletedStage = true
        store.updateColumn(databaseId: db.id, column: qaCol)

        let completedLinked = try XCTUnwrap(store.allItems.first(where: { $0.id == linkedItem.id }))
        let completedPlain = try XCTUnwrap(store.allItems.first(where: { $0.id == plainItem.id }))
        XCTAssertTrue(completedLinked.isCompleted)
        XCTAssertNotNil(completedLinked.completedAt)
        XCTAssertTrue(completedPlain.isCompleted)
        XCTAssertEqual(store.smartListCounts[.completed], 2)
        XCTAssertEqual(syncedEvents.count, 1)
        XCTAssertEqual(syncedEvents[0].0, noteId)
        XCTAssertEqual(syncedEvents[0].1, checklistId)
        XCTAssertEqual(syncedEvents[0].2, true)

        // Unmark QA Signoff as completed stage -> both items reopen and note callback fires false
        qaCol.isCompletedStage = false
        store.updateColumn(databaseId: db.id, column: qaCol)

        let reopenedLinked = try XCTUnwrap(store.allItems.first(where: { $0.id == linkedItem.id }))
        let reopenedPlain = try XCTUnwrap(store.allItems.first(where: { $0.id == plainItem.id }))
        XCTAssertFalse(reopenedLinked.isCompleted)
        XCTAssertNil(reopenedLinked.completedAt)
        XCTAssertFalse(reopenedPlain.isCompleted)
        XCTAssertEqual(store.smartListCounts[.completed], 0)
        XCTAssertEqual(syncedEvents.count, 2)
        XCTAssertEqual(syncedEvents[1].0, noteId)
        XCTAssertEqual(syncedEvents[1].1, checklistId)
        XCTAssertEqual(syncedEvents[1].2, false)
    }

    @MainActor
    func testPropertyFiltersCheckboxFalseMatchesUnsetAndSelectUsesExactOptionMatch() throws {
        let (_, _, store) = try makeHarness(seed: false)
        let db = try XCTUnwrap(store.createDatabase(title: "Filter Precision", defaultView: .table))

        let optWork = PropertyOption(label: "Work", colorHex: "#007AFF")
        let optWorkshop = PropertyOption(label: "Workshop", colorHex: "#FF9500")

        store.addProperty(databaseId: db.id, name: "Approved", type: .checkbox)
        store.addProperty(databaseId: db.id, name: "Category", type: .select, options: [optWork, optWorkshop])
        store.addProperty(databaseId: db.id, name: "Tracks", type: .multiSelect, options: [optWork, optWorkshop])

        let schemaDb = try XCTUnwrap(store.databases.first(where: { $0.id == db.id }))
        let approvedProp = try XCTUnwrap(schemaDb.properties.first(where: { $0.name == "Approved" }))
        let categoryProp = try XCTUnwrap(schemaDb.properties.first(where: { $0.name == "Category" }))
        let tracksProp = try XCTUnwrap(schemaDb.properties.first(where: { $0.name == "Tracks" }))

        var workItem = try XCTUnwrap(store.createItem(inDatabase: db.id, title: "Work Task"))
        workItem.propertyValues = [
            approvedProp.id: .checkbox(true),
            categoryProp.id: .select(optWork.id),
            tracksProp.id: .multiSelect([optWork.id])
        ]
        store.saveItem(workItem)

        var workshopItem = try XCTUnwrap(store.createItem(inDatabase: db.id, title: "Workshop Task"))
        workshopItem.propertyValues = [
            approvedProp.id: .checkbox(false),
            categoryProp.id: .select(optWorkshop.id),
            tracksProp.id: .multiSelect([optWorkshop.id])
        ]
        store.saveItem(workshopItem)

        let unsetItem = try XCTUnwrap(store.createItem(inDatabase: db.id, title: "Unset Task"))

        store.selectDatabase(db.id, viewType: .table)
        store.showCompletedItems = true

        // Checkbox "false" / "No" / "Unchecked" must match BOTH explicit false AND unset (nil) rows
        store.selectedFilterPropertyId = approvedProp.id
        for falsyFilter in ["false", "No", "Unchecked"] {
            store.selectedFilterValue = falsyFilter
            let matchedIds = Set(store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id))
            XCTAssertEqual(matchedIds, [workshopItem.id, unsetItem.id], "Expected false+nil rows for filter '\(falsyFilter)'")
        }

        store.selectedFilterValue = "true"
        XCTAssertEqual(store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id), [workItem.id])

        // Select filter by exact Option UUID matches ONLY "Work" (never "Workshop")
        store.selectedFilterPropertyId = categoryProp.id
        store.selectedFilterValue = optWork.id.uuidString
        XCTAssertEqual(store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id), [workItem.id])

        // Select label fallback uses exact match (NO substring false positive: "Work" must not match "Workshop")
        store.selectedFilterValue = "Work"
        XCTAssertEqual(store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id), [workItem.id])

        // MultiSelect filter by exact Option UUID and exact label (no "Work"/"Workshop" substring false positive)
        store.selectedFilterPropertyId = tracksProp.id
        store.selectedFilterValue = optWork.id.uuidString
        XCTAssertEqual(store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id), [workItem.id])

        store.selectedFilterValue = "Work"
        XCTAssertEqual(store.items(forDatabase: db.id, applyCurrentFilters: true).map(\.id), [workItem.id])
    }
}
