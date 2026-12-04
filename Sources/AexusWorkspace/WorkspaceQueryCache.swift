import Foundation
import AexusCore

/// Main-actor result cache, bounded by entry count and estimated retained payload.
@MainActor
final class WorkspaceQueryCache {
    struct Key: Equatable {
        let database: WorkspaceDatabase
        let itemsRevision: UInt64
        let databasesRevision: UInt64
        let calendar: Calendar
        let locale: Locale
        let day: Date
        let language: String
    }

    private struct Entry<Value> {
        let key: Key
        let value: Value
    }

    private static let costLimit = 16 * 1024 * 1024
    private let itemCache = AexusLRUCache<UUID, Entry<[WorkspaceItem]>>(
        maxCount: 16, maxCostBytes: WorkspaceQueryCache.costLimit
    )
    private let groupCache = AexusLRUCache<UUID, Entry<[DatabaseItemGroup]>>(
        maxCount: 16, maxCostBytes: WorkspaceQueryCache.costLimit
    )

    func items(for key: Key) -> [WorkspaceItem]? {
        guard let entry = itemCache.value(forKey: key.database.id), entry.key == key else { return nil }
        return entry.value
    }

    func groups(for key: Key) -> [DatabaseItemGroup]? {
        guard let entry = groupCache.value(forKey: key.database.id), entry.key == key else { return nil }
        return entry.value
    }

    func store(items: [WorkspaceItem], for key: Key) {
        var cost = PayloadCost(limit: Self.costLimit)
        cost.add(database: key.database)
        for item in items {
            cost.add(item: item)
            if cost.exceedsLimit { break }
        }
        itemCache.insert(Entry(key: key, value: items), forKey: key.database.id, costBytes: cost.bytes)
    }

    func store(groups: [DatabaseItemGroup], for key: Key) {
        var cost = PayloadCost(limit: Self.costLimit)
        cost.add(database: key.database)
        for group in groups {
            cost.add(MemoryLayout<DatabaseItemGroup>.stride)
            cost.add(string: group.key)
            cost.add(string: group.title)
            cost.add(string: group.colorHex)
            cost.add(string: group.iconName)
            if let assignment = group.defaultPropertyAssignment {
                cost.add(property: assignment.value)
            }
            for item in group.items {
                cost.add(item: item)
                if cost.exceedsLimit { break }
            }
            if cost.exceedsLimit { break }
        }
        groupCache.insert(Entry(key: key, value: groups), forKey: key.database.id, costBytes: cost.bytes)
    }

    func invalidate(databaseId: UUID) {
        itemCache.removeValue(forKey: databaseId)
        groupCache.removeValue(forKey: databaseId)
    }

    static func requiresLiveClock(_ config: DatabaseAdvancedConfig) -> Bool {
        // Scan every formula: prop(...) can reference another formula dynamically.
        config.formulas.contains {
            $0.expression.range(of: #"\bnow\s*\("#, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    private struct PayloadCost {
        let limit: Int
        private(set) var bytes = 256
        var exceedsLimit: Bool { bytes > limit }

        mutating func add(_ amount: Int) {
            guard !exceedsLimit else { return }
            // Saturate before addition; a large payload is returned but never retained.
            bytes = amount > limit - bytes ? limit + 1 : bytes + amount
        }

        mutating func add(string: String?) {
            guard !exceedsLimit, let string else { return }
            add(32)
            add(string.utf8.count)
        }

        mutating func add(property: PropertyValue) {
            add(MemoryLayout<PropertyValue>.stride + 32)
            switch property {
            case .text(let text), .url(let text):
                add(string: text)
            case .multiSelect(let ids):
                for _ in ids {
                    add(MemoryLayout<UUID>.stride)
                    if exceedsLimit { break }
                }
            case .number, .select, .date, .checkbox:
                break
            }
        }

        mutating func add(item: WorkspaceItem) {
            guard !exceedsLimit else { return }
            add(MemoryLayout<WorkspaceItem>.stride)
            add(string: item.title)
            add(string: item.notes)
            add(string: item.coverColorHex)
            for tag in item.tags {
                add(string: tag)
                if exceedsLimit { return }
            }
            for subtask in item.subtasks {
                add(MemoryLayout<TaskSubtask>.stride)
                add(string: subtask.title)
                if exceedsLimit { return }
            }
            for value in item.propertyValues.values {
                add(MemoryLayout<UUID>.stride + 32)
                add(property: value)
                if exceedsLimit { return }
            }
        }

        mutating func add(database: WorkspaceDatabase) {
            add(MemoryLayout<WorkspaceDatabase>.stride)
            add(string: database.title)
            add(string: database.icon)
            add(string: database.colorHex)
            for column in database.columns {
                add(MemoryLayout<KanbanColumn>.stride)
                add(string: column.name)
                add(string: column.colorHex)
                if exceedsLimit { return }
            }
            for property in database.properties {
                add(MemoryLayout<DatabasePropertySchema>.stride)
                add(string: property.name)
                for option in property.options {
                    add(MemoryLayout<PropertyOption>.stride)
                    add(string: option.label)
                    add(string: option.colorHex)
                    if exceedsLimit { return }
                }
                if exceedsLimit { return }
            }
            for view in database.views {
                add(MemoryLayout<DatabaseViewConfig>.stride)
                add(string: view.name)
                add(string: view.filterValue)
                add(string: view.sortKey)
                if exceedsLimit { return }
            }
        }
    }
}
