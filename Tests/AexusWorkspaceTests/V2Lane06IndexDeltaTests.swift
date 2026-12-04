import Combine
import Foundation
import XCTest
@testable import AexusCore
@testable import AexusWorkspace

final class V2Lane06IndexDeltaTests: XCTestCase {
    private func makeItem(id: UUID = UUID(), databaseID: UUID, title: String) -> WorkspaceItem {
        WorkspaceItem(
            id: id, databaseId: databaseID, title: title, columnId: UUID(),
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1)
        )
    }

    @MainActor
    func testRepeatedReplacementsMaterializeLatestValuesAndPreserveOldSnapshot() {
        let databaseA = UUID(), databaseB = UUID()
        let first = makeItem(databaseID: databaseA, title: "First")
        let untouched = makeItem(databaseID: databaseB, title: "Untouched")
        let last = makeItem(databaseID: databaseA, title: "Last")
        var items = [first, untouched, last]
        var revision: UInt64 = 10
        let index = WorkspaceDataIndex()
        let oldSnapshot = index.itemsByDatabase(items, revision: revision)

        // No group query occurs between these replacements.
        for (position, title) in [(0, "First revision"), (2, "Last revision"), (0, "First final")] {
            let previous = items[position]
            let oldRevision = revision
            items[position].title = title
            revision &+= 1
            index.recordReplacement(
                at: position, oldItem: previous, newItem: items[position],
                oldRevision: oldRevision, newRevision: revision,
                oldCount: items.count, newCount: items.count
            )
            XCTAssertEqual(index.item(id: previous.id, in: items, revision: revision), items[position])
        }

        let current = index.itemsByDatabase(items, revision: revision)
        XCTAssertEqual(current[databaseA], [items[0], items[2]])
        XCTAssertEqual(current[databaseB], [untouched])
        XCTAssertEqual(current[databaseA]?.map(\.title), ["First final", "Last revision"])
        XCTAssertEqual(oldSnapshot[databaseA], [first, last])
        XCTAssertEqual(oldSnapshot[databaseB], [untouched])
    }

    @MainActor
    func testFirstDuplicateMovesIntoMiddleOfTargetWithoutLosingLaterOccurrence() {
        let sourceID = UUID(), targetID = UUID(), duplicateID = UUID()
        let before = makeItem(databaseID: targetID, title: "Before")
        let first = makeItem(id: duplicateID, databaseID: sourceID, title: "First occurrence")
        let after = makeItem(databaseID: targetID, title: "After")
        let duplicate = makeItem(id: duplicateID, databaseID: sourceID, title: "Later occurrence")
        var items = [before, first, after, duplicate]
        let index = WorkspaceDataIndex()
        let oldSnapshot = index.itemsByDatabase(items, revision: 20)

        var moved = first
        moved.databaseId = targetID
        moved.title = "Moved first occurrence"
        items[1] = moved
        index.recordReplacement(
            at: 1, oldItem: first, newItem: moved,
            oldRevision: 20, newRevision: 21, oldCount: 4, newCount: 4
        )

        XCTAssertEqual(index.position(of: duplicateID, in: items, revision: 21), 1)
        XCTAssertEqual(index.item(id: duplicateID, in: items, revision: 21), moved)
        let current = index.itemsByDatabase(items, revision: 21)
        XCTAssertEqual(current[targetID], [before, moved, after])
        XCTAssertEqual(current[sourceID], [duplicate])
        XCTAssertEqual(current.values.reduce(0) { $0 + $1.count }, 4)
        XCTAssertEqual(oldSnapshot[sourceID], [first, duplicate])
        XCTAssertEqual(oldSnapshot[targetID], [before, after])
    }

    @MainActor
    func testAppendingDuplicatePreservesFirstPositionAndKeepsBothOccurrences() {
        let sourceID = UUID(), targetID = UUID(), duplicateID = UUID()
        let first = makeItem(id: duplicateID, databaseID: sourceID, title: "Original")
        let targetItem = makeItem(databaseID: targetID, title: "Target item")
        var items = [first, targetItem]
        let index = WorkspaceDataIndex()
        let oldSnapshot = index.itemsByDatabase(items, revision: 30)

        let appended = makeItem(id: duplicateID, databaseID: targetID, title: "Appended duplicate")
        items.append(appended)
        index.recordAppend(appended, oldRevision: 30, newRevision: 31, oldCount: 2, newCount: 3)

        XCTAssertEqual(index.position(of: duplicateID, in: items, revision: 31), 0)
        XCTAssertEqual(index.item(id: duplicateID, in: items, revision: 31), first)
        let current = index.itemsByDatabase(items, revision: 31)
        XCTAssertEqual(current[sourceID], [first])
        XCTAssertEqual(current[targetID], [targetItem, appended])
        XCTAssertEqual(oldSnapshot[sourceID], [first])
        XCTAssertEqual(oldSnapshot[targetID], [targetItem])
    }

    @MainActor
    func testRevisionJumpAndShapeMismatchFallBackToActualSnapshot() {
        let databaseA = UUID(), databaseB = UUID()
        let first = makeItem(databaseID: databaseA, title: "First")
        let second = makeItem(databaseID: databaseB, title: "Second")
        let index = WorkspaceDataIndex()
        _ = index.itemsByDatabase([first, second], revision: 40)

        // A single replacement cannot describe the extra generation and reorder.
        var changedFirst = first
        changedFirst.title = "Changed after revision jump"
        let afterJump = [second, changedFirst]
        index.recordReplacement(
            at: 0, oldItem: first, newItem: changedFirst,
            oldRevision: 40, newRevision: 42, oldCount: 2, newCount: 2
        )
        XCTAssertEqual(index.position(of: first.id, in: afterJump, revision: 42), 1)
        XCTAssertEqual(index.position(of: second.id, in: afterJump, revision: 42), 0)
        XCTAssertEqual(
            index.itemsByDatabase(afterJump, revision: 42),
            Dictionary(grouping: afterJump, by: \.databaseId)
        )

        // A replacement cannot account for a changed item count.
        let inserted = makeItem(databaseID: databaseA, title: "Inserted")
        var changedAgain = changedFirst
        changedAgain.title = "Changed after reshape"
        let afterReplacementMismatch = [inserted, second, changedAgain]
        index.recordReplacement(
            at: 1, oldItem: changedFirst, newItem: changedAgain,
            oldRevision: 42, newRevision: 43, oldCount: 2, newCount: 3
        )
        XCTAssertEqual(index.position(of: first.id, in: afterReplacementMismatch, revision: 43), 2)
        XCTAssertEqual(index.position(of: inserted.id, in: afterReplacementMismatch, revision: 43), 0)
        XCTAssertEqual(
            index.itemsByDatabase(afterReplacementMismatch, revision: 43),
            Dictionary(grouping: afterReplacementMismatch, by: \.databaseId)
        )

        // An append cannot account for two new elements and shifted positions.
        let prefix = makeItem(databaseID: databaseB, title: "Prefix")
        let appended = makeItem(databaseID: databaseA, title: "Appended")
        let afterAppendMismatch = [prefix] + afterReplacementMismatch + [appended]
        index.recordAppend(appended, oldRevision: 43, newRevision: 44, oldCount: 3, newCount: 5)
        XCTAssertEqual(index.position(of: first.id, in: afterAppendMismatch, revision: 44), 3)
        XCTAssertEqual(index.position(of: prefix.id, in: afterAppendMismatch, revision: 44), 0)
        XCTAssertEqual(index.position(of: appended.id, in: afterAppendMismatch, revision: 44), 4)
        XCTAssertEqual(
            index.itemsByDatabase(afterAppendMismatch, revision: 44),
            Dictionary(grouping: afterAppendMismatch, by: \.databaseId)
        )
    }

    @MainActor
    func testReloadReorderAndDeletionPromoteRemainingDuplicateAndRebuildPositions() {
        let databaseA = UUID(), databaseB = UUID(), duplicateID = UUID()
        let first = makeItem(id: duplicateID, databaseID: databaseA, title: "First occurrence")
        let removed = makeItem(databaseID: databaseB, title: "Removed")
        let duplicate = makeItem(id: duplicateID, databaseID: databaseA, title: "Remaining occurrence")
        let kept = makeItem(databaseID: databaseB, title: "Kept")
        let index = WorkspaceDataIndex()
        _ = index.itemsByDatabase([first, removed, duplicate, kept], revision: 50)

        let reloaded = [kept, duplicate]
        XCTAssertEqual(index.position(of: duplicateID, in: reloaded, revision: 51), 1)
        XCTAssertEqual(index.item(id: duplicateID, in: reloaded, revision: 51), duplicate)
        XCTAssertEqual(index.position(of: kept.id, in: reloaded, revision: 51), 0)
        XCTAssertNil(index.position(of: removed.id, in: reloaded, revision: 51))
        let groups = index.itemsByDatabase(reloaded, revision: 51)
        XCTAssertEqual(groups[databaseA], [duplicate])
        XCTAssertEqual(groups[databaseB], [kept])
        XCTAssertTrue(index.itemsByDatabase([], revision: 52).isEmpty)
        XCTAssertNil(index.position(of: duplicateID, in: [], revision: 52))
    }

    @MainActor
    func testStoreCrossDatabaseSavePublishesOldGroupsThenExposesNewGroups() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane06IndexDeltaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let manager = try DatabaseManager(databaseURL: directory.appendingPathComponent("workspace.sqlite"))
        let repository = WorkspaceRepository(database: manager)
        let store = WorkspaceStore(repository: repository)
        let source = try XCTUnwrap(store.createDatabase(title: "Source", defaultView: .table))
        let target = try XCTUnwrap(store.createDatabase(title: "Target", defaultView: .table))
        let sourceColumn = try XCTUnwrap(source.columns.first)
        let targetColumn = try XCTUnwrap(target.columns.first)
        _ = try XCTUnwrap(store.createItem(
            inDatabase: target.id, title: "Target first", columnId: targetColumn.id, recordUndo: false
        ))
        let createdMoving = try XCTUnwrap(store.createItem(
            inDatabase: source.id, title: "Moving", columnId: sourceColumn.id, recordUndo: false
        ))
        _ = try XCTUnwrap(store.createItem(
            inDatabase: target.id, title: "Target last", columnId: targetColumn.id, recordUndo: false
        ))

        let beforeItems = store.allItems
        let moving = try XCTUnwrap(beforeItems.first(where: { $0.id == createdMoving.id }))
        let beforeGroups = store.indexedItemsByDatabase
        let oldRevision = store.itemsRevision
        var observedOldGroups: [[UUID: [WorkspaceItem]]] = []
        let subscription = store.objectWillChange.sink {
            guard store.itemsRevision == oldRevision else { return }
            observedOldGroups.append(store.indexedItemsByDatabase)
        }
        defer { subscription.cancel() }

        var changed = moving
        changed.databaseId = target.id
        changed.columnId = targetColumn.id
        changed.title = "Moved"
        store.saveItem(changed)

        XCTAssertFalse(observedOldGroups.isEmpty)
        for observed in observedOldGroups {
            XCTAssertEqual(observed, beforeGroups)
        }
        XCTAssertEqual(store.itemsRevision, oldRevision &+ 1)
        XCTAssertEqual(store.allItems.map(\.id), beforeItems.map(\.id))
        let saved = try XCTUnwrap(store.allItems.first(where: { $0.id == moving.id }))
        XCTAssertEqual(saved.databaseId, target.id)
        XCTAssertEqual(saved.columnId, targetColumn.id)
        XCTAssertEqual(saved.title, "Moved")

        let afterGroups = store.indexedItemsByDatabase
        XCTAssertNil(afterGroups[source.id])
        XCTAssertEqual(afterGroups[target.id], store.allItems.filter { $0.databaseId == target.id })
        XCTAssertEqual(afterGroups, Dictionary(grouping: store.allItems, by: \.databaseId))
        XCTAssertEqual(beforeGroups[source.id], [moving])
        XCTAssertEqual(beforeGroups[target.id], beforeItems.filter { $0.databaseId == target.id })
        XCTAssertEqual(beforeItems.first(where: { $0.id == moving.id }), moving)
    }
}
