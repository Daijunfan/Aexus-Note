import Foundation
import AexusCore

/// Main-actor indexes for the current item generation.
/// Group values are materialized only when requested.
@MainActor
final class WorkspaceDataIndex {
    private var itemRevision: UInt64?
    private var indexedItemCount = 0
    private var firstPositionByID: [UUID: Int] = [:]
    private var positionsByDatabase: [UUID: [Int]] = [:]
    private var groupedItems: [UUID: [WorkspaceItem]] = [:]
    private var dirtyDatabaseIDs: Set<UUID> = []
    private var databaseRevision: UInt64?
    private var databaseMap: [UUID: WorkspaceDatabase] = [:]

    func position(of id: UUID, in items: [WorkspaceItem], revision: UInt64) -> Int? {
        prepareItems(items, revision: revision)
        return firstPositionByID[id]
    }

    func item(id: UUID, in items: [WorkspaceItem], revision: UInt64) -> WorkspaceItem? {
        guard let position = position(of: id, in: items, revision: revision) else { return nil }
        return items[position]
    }

    func itemsByDatabase(_ items: [WorkspaceItem], revision: UInt64) -> [UUID: [WorkspaceItem]] {
        prepareItems(items, revision: revision)
        materializeDirtyGroups(from: items)
        return groupedItems
    }

    func databasesById(_ databases: [WorkspaceDatabase], revision: UInt64) -> [UUID: WorkspaceDatabase] {
        if databaseRevision != revision {
            var next: [UUID: WorkspaceDatabase] = [:]
            next.reserveCapacity(databases.count)
            for database in databases where next[database.id] == nil {
                next[database.id] = database
            }
            databaseMap = next
            databaseRevision = revision
        }
        return databaseMap
    }

    /// Records the first matching item's replacement after published writeback.
    func recordReplacement(
        at position: Int,
        oldItem: WorkspaceItem,
        newItem: WorkspaceItem,
        oldRevision: UInt64,
        newRevision: UInt64,
        oldCount: Int,
        newCount: Int
    ) {
        guard itemRevision == oldRevision,
              newRevision == (oldRevision &+ 1),
              indexedItemCount == oldCount,
              oldCount == newCount,
              position >= 0,
              position < oldCount,
              oldItem.id == newItem.id,
              firstPositionByID[oldItem.id] == position,
              positionsByDatabase[oldItem.databaseId] != nil else {
            invalidateItems()
            return
        }

        if oldItem.databaseId == newItem.databaseId {
            dirtyDatabaseIDs.insert(newItem.databaseId)
        } else {
            guard var sourcePositions = positionsByDatabase[oldItem.databaseId] else {
                invalidateItems()
                return
            }
            let sourceOffset = insertionIndex(of: position, in: sourcePositions)
            guard sourceOffset < sourcePositions.count,
                  sourcePositions[sourceOffset] == position else {
                invalidateItems()
                return
            }
            var targetPositions = positionsByDatabase[newItem.databaseId] ?? []
            let targetOffset = insertionIndex(of: position, in: targetPositions)
            guard targetOffset == targetPositions.count || targetPositions[targetOffset] != position else {
                invalidateItems()
                return
            }
            sourcePositions.remove(at: sourceOffset)
            targetPositions.insert(position, at: targetOffset)
            if sourcePositions.isEmpty {
                positionsByDatabase.removeValue(forKey: oldItem.databaseId)
                groupedItems.removeValue(forKey: oldItem.databaseId)
                dirtyDatabaseIDs.remove(oldItem.databaseId)
            } else {
                positionsByDatabase[oldItem.databaseId] = sourcePositions
                dirtyDatabaseIDs.insert(oldItem.databaseId)
            }
            positionsByDatabase[newItem.databaseId] = targetPositions
            dirtyDatabaseIDs.insert(newItem.databaseId)
        }
        indexedItemCount = newCount
        itemRevision = newRevision
    }

    /// Records an append after published writeback without replacing a prior ID match.
    func recordAppend(
        _ item: WorkspaceItem,
        oldRevision: UInt64,
        newRevision: UInt64,
        oldCount: Int,
        newCount: Int
    ) {
        guard itemRevision == oldRevision,
              newRevision == (oldRevision &+ 1),
              indexedItemCount == oldCount,
              oldCount >= 0,
              newCount > 0,
              newCount - 1 == oldCount else {
            invalidateItems()
            return
        }
        if let lastPosition = positionsByDatabase[item.databaseId]?.last, lastPosition >= oldCount {
            invalidateItems()
            return
        }
        if firstPositionByID[item.id] == nil {
            firstPositionByID[item.id] = oldCount
        }
        positionsByDatabase[item.databaseId, default: []].append(oldCount)
        dirtyDatabaseIDs.insert(item.databaseId)
        indexedItemCount = newCount
        itemRevision = newRevision
    }

    private func prepareItems(_ items: [WorkspaceItem], revision: UInt64) {
        guard itemRevision != revision || indexedItemCount != items.count else { return }
        var nextFirstPositions: [UUID: Int] = [:]
        var nextPositionsByDatabase: [UUID: [Int]] = [:]
        nextFirstPositions.reserveCapacity(items.count)
        for (position, item) in items.enumerated() {
            if nextFirstPositions[item.id] == nil {
                nextFirstPositions[item.id] = position
            }
            nextPositionsByDatabase[item.databaseId, default: []].append(position)
        }
        firstPositionByID = nextFirstPositions
        positionsByDatabase = nextPositionsByDatabase
        groupedItems = [:]
        dirtyDatabaseIDs = Set(nextPositionsByDatabase.keys)
        indexedItemCount = items.count
        itemRevision = revision
    }

    private func materializeDirtyGroups(from items: [WorkspaceItem]) {
        guard !dirtyDatabaseIDs.isEmpty else { return }
        for databaseID in dirtyDatabaseIDs {
            if let positions = positionsByDatabase[databaseID] {
                groupedItems[databaseID] = positions.map { items[$0] }
            } else {
                groupedItems.removeValue(forKey: databaseID)
            }
        }
        dirtyDatabaseIDs.removeAll(keepingCapacity: true)
    }

    private func insertionIndex(of position: Int, in positions: [Int]) -> Int {
        var lower = 0
        var upper = positions.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if positions[middle] < position {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }

    private func invalidateItems() {
        // Every item read checks the revision before exposing cached values.
        itemRevision = nil
    }
}
