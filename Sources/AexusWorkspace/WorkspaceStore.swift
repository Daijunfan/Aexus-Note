import Combine
import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

public enum WorkspaceSelectionMode: Hashable, Sendable {
    case none
    case database(UUID)
}

public enum WorkspaceSortKey: String, CaseIterable, Identifiable, Hashable, Sendable {
    case manual, dueDate, priority, title, createdAt
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .manual: return L10n.t("手动排序", "Manual")
        case .dueDate: return L10n.t("截止日期", "Due Date")
        case .priority: return L10n.t("优先级", "Priority")
        case .title: return L10n.t("标题", "Title")
        case .createdAt: return L10n.t("创建时间", "Date Created")
        }
    }
    internal var localizedDisplayName: String { displayName }
}

internal extension DatabaseViewType {
    var localizedDisplayName: String {
        switch self {
        case .list: return L10n.t("列表", "List")
        case .board: return L10n.t("看板", "Board")
        case .table: return L10n.t("表格", "Table")
        case .calendar: return L10n.t("日历", "Calendar")
        case .gallery: return L10n.t("画廊", "Gallery")
        }
    }
}

internal extension PropertyType {
    var localizedDisplayName: String {
        switch self {
        case .text: return L10n.t("文本", "Text")
        case .number: return L10n.t("数字", "Number")
        case .select: return L10n.t("单选", "Select")
        case .multiSelect: return L10n.t("多选", "Multi-Select")
        case .date: return L10n.t("日期", "Date")
        case .checkbox: return L10n.t("复选框", "Checkbox")
        case .url: return L10n.t("网址", "URL")
        }
    }
}

internal extension TaskPriority {
    var localizedDisplayName: String {
        switch self {
        case .none: return L10n.t("无", "None")
        case .low: return L10n.t("低", "Low")
        case .medium: return L10n.t("中", "Medium")
        case .high: return L10n.t("高", "High")
        }
    }
}

internal extension KanbanColumn {
    var localizedDisplayName: String {
        switch name {
        case "To Do": return L10n.t("待办", "To Do")
        case "In Progress": return L10n.t("进行中", "In Progress")
        case "Done": return L10n.t("已完成", "Done")
        default: return name
        }
    }
}

internal extension PropertyValue {
    func localizedDisplayText(schema: DatabasePropertySchema? = nil) -> String {
        if case .checkbox(let checked) = self { return checked ? L10n.t("是", "Yes") : L10n.t("否", "No") }
        return displayText(schema: schema)
    }
}

public struct WorkspaceUndoBanner: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let message: String
    public let canUndo: Bool
    public init(id: UUID = UUID(), message: String, canUndo: Bool = true) { self.id = id; self.message = message; self.canUndo = canUndo }
}

@MainActor
public final class WorkspaceStore: ObservableObject {
    private enum UndoActionEntry {
        case createItem(WorkspaceItem), deleteItem(WorkspaceItem)
        case updateItem(before: WorkspaceItem, after: WorkspaceItem)
        case batchUpdateItems(before: [WorkspaceItem], after: [WorkspaceItem])
        case clearCompleted([WorkspaceItem])
    }

    private static let maxUndoStackDepth = 30
    private static let undoBannerAutoDismissNanoseconds: UInt64 = 4_500_000_000
    private static let transientBannerAutoDismissNanoseconds: UInt64 = 3_500_000_000
    private static let truthyCheckboxTokens: Set<String> = ["yes", "true", "1", "checked", "是", "已勾选"]
    private static let falsyCheckboxTokens: Set<String> = ["no", "false", "0", "unchecked", "否", "未勾选"]

    public let repository: WorkspaceRepository
    @Published public private(set) var databases: [WorkspaceDatabase] = [] { didSet { databasesRevision &+= 1 } }
    @Published public private(set) var allItems: [WorkspaceItem] = [] { didSet { itemsRevision &+= 1 } }
    internal private(set) var databasesRevision: UInt64 = 0
    internal private(set) var itemsRevision: UInt64 = 0
    private let dataIndex = WorkspaceDataIndex()

    internal var indexedDatabasesById: [UUID: WorkspaceDatabase] { dataIndex.databasesById(databases, revision: databasesRevision) }
    internal var indexedItemsByDatabase: [UUID: [WorkspaceItem]] { dataIndex.itemsByDatabase(allItems, revision: itemsRevision) }
    private func itemInSnapshot(id: UUID) -> WorkspaceItem? { dataIndex.item(id: id, in: allItems, revision: itemsRevision) }
    private func resolveDatabase(_ id: UUID) -> WorkspaceDatabase? { indexedDatabasesById[id] ?? (try? repository.fetchDatabase(id: id)) }
    private func resolveItem(_ id: UUID) -> WorkspaceItem? { itemInSnapshot(id: id) ?? (try? repository.fetchItem(id: id)) }

    @Published public var selectedItemId: UUID?
    @Published public var lastQuickAddColumnByDatabase: [UUID: UUID] = [:]
    @Published public private(set) var activeUndoBanner: WorkspaceUndoBanner?
    @Published public private(set) var canUndo = false
    @Published public private(set) var canRedo = false
    @Published public private(set) var isActiveUndoOwner = false
    @Published public var quickAddFocusRequestToken = 0
    @Published public var searchFocusRequestToken = 0
    @Published public var selectionMode: WorkspaceSelectionMode = .none
    @Published public var activeViewType: DatabaseViewType = .list
    @Published public var filterQuery = ""
    @Published public var showCompletedItems = true
    @Published public var groupByStageInList = false
    @Published public var selectedFilterPropertyId: UUID?
    @Published public var selectedFilterValue: String?
    @Published public var sortKey: WorkspaceSortKey = .manual
    @Published public var sortAscending = true
    @Published public var inspectedItem: WorkspaceItem?

    private var undoStack: [UndoActionEntry] = []
    private var redoStack: [UndoActionEntry] = []
    private var undoBannerDismissTask: Task<Void, Never>?

    public var onItemCompletionSyncedToNote: ((UUID, UUID, Bool) -> Void)?
    public var onOpenLinkedNote: ((UUID) -> Void)?

    public init(repository: WorkspaceRepository) { self.repository = repository; reloadAll() }
    deinit { undoBannerDismissTask?.cancel() }

    public var selectedDatabase: WorkspaceDatabase? {
        guard case .database(let id) = selectionMode else { return nil }
        return indexedDatabasesById[id]
    }

    public func requestQuickAddFocus() { quickAddFocusRequestToken &+= 1 }
    public func requestSearchFocus() { searchFocusRequestToken &+= 1 }
    public func clearActiveUndoOwner() { if isActiveUndoOwner { isActiveUndoOwner = false } }
    public func clearActiveUndoOwnership() { clearActiveUndoOwner() }

    public func setDefaultColumn(databaseId: UUID, columnId: UUID?) {
        lastQuickAddColumnByDatabase.removeValue(forKey: databaseId)
        _ = try? repository.setDefaultNewItemColumn(databaseId: databaseId, columnId: columnId)
        reloadAll()
    }

    public func resolvedDefaultDatabase(explicit: WorkspaceDatabase? = nil) -> WorkspaceDatabase? {
        if let explicit { return indexedDatabasesById[explicit.id] ?? explicit }
        if case .database(let selectedId) = selectionMode, let selectedDb = indexedDatabasesById[selectedId] { return selectedDb }
        return databases.first
    }

    public func resolvedDefaultColumn(for database: WorkspaceDatabase) -> KanbanColumn? {
        let liveDb = indexedDatabasesById[database.id] ?? database, ordered = liveDb.sortedColumns
        if let stickyId = lastQuickAddColumnByDatabase[liveDb.id],
           let stickyCol = ordered.first(where: { $0.id == stickyId && !$0.isCompletedStage }) ?? ordered.first(where: { $0.id == stickyId }) { return stickyCol }
        return liveDb.explicitDefaultNewItemColumn ?? liveDb.defaultNewItemColumn
    }

    public func reloadAll() {
        let fetchedDatabases = (try? repository.fetchDatabases()) ?? [], fetchedItems = (try? repository.fetchAllItems()) ?? []
        if databases != fetchedDatabases { databases = fetchedDatabases }
        if allItems != fetchedItems { allItems = fetchedItems }
        switch selectionMode {
        case .database(let selectedId):
            if !fetchedDatabases.contains(where: { $0.id == selectedId }) {
                if let first = fetchedDatabases.first { selectionMode = .database(first.id); activeViewType = first.defaultViewType }
                else { selectionMode = .none; activeViewType = .list }
            }
        case .none:
            if let first = fetchedDatabases.first { selectionMode = .database(first.id); activeViewType = first.defaultViewType }
        }
        if let selId = selectedItemId, !fetchedItems.contains(where: { $0.id == selId }) { selectedItemId = nil }
        if !lastQuickAddColumnByDatabase.isEmpty {
            let dbMap = Dictionary(uniqueKeysWithValues: fetchedDatabases.map { ($0.id, $0) })
            for (dbId, colId) in lastQuickAddColumnByDatabase where !(dbMap[dbId]?.columns.contains(where: { $0.id == colId }) ?? false) {
                lastQuickAddColumnByDatabase.removeValue(forKey: dbId)
            }
        }
        if let cur = inspectedItem {
            if let refreshed = fetchedItems.first(where: { $0.id == cur.id }) { if refreshed != cur { inspectedItem = refreshed } }
            else { inspectedItem = nil }
        }
        if undoStack.isEmpty && redoStack.isEmpty && isActiveUndoOwner { isActiveUndoOwner = false }
    }

    public func selectDatabase(_ databaseId: UUID, viewType: DatabaseViewType? = nil) {
        selectionMode = .database(databaseId)
        let targetDb = indexedDatabasesById[databaseId]
        if let viewType { activeViewType = viewType } else if let targetDb { activeViewType = targetDb.defaultViewType }
        if let propId = selectedFilterPropertyId, let targetDb, !targetDb.properties.contains(where: { $0.id == propId }) {
            selectedFilterPropertyId = nil; selectedFilterValue = nil
        }
    }

    public func items(forDatabase databaseId: UUID, applyCurrentFilters: Bool = false) -> [WorkspaceItem] {
        var result = indexedItemsByDatabase[databaseId] ?? []
        let db = indexedDatabasesById[databaseId]
        if !applyCurrentFilters { return result.sorted { $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.createdAt < $1.createdAt } }
        if !showCompletedItems { result = result.filter { !$0.isCompleted } }
        let trimmedQuery = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty { result = result.filter { matchesSearchQuery(trimmedQuery, item: $0, database: db) } }
        if let propId = selectedFilterPropertyId, let rawVal = selectedFilterValue?.trimmingCharacters(in: .whitespacesAndNewlines), !rawVal.isEmpty {
            let schema = db?.properties.first { $0.id == propId }
            result = result.filter { matchesPropertyFilter(item: $0, propertyId: propId, filterValue: rawVal, schema: schema) }
        }
        return sortItems(result, by: sortKey, ascending: sortAscending)
    }

    public func visibleItemsForActiveDatabase() -> [WorkspaceItem] {
        guard case .database(let databaseId) = selectionMode else { return [] }
        return items(forDatabase: databaseId, applyCurrentFilters: true)
    }

    @discardableResult
    public func createDatabase(
        title: String, icon: String = "tray.full", colorHex: String = "#007AFF",
        defaultView: DatabaseViewType = .board, folderId: UUID? = nil, parentPageId: UUID? = nil
    ) -> WorkspaceDatabase? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let newDb = WorkspaceDatabase(
            title: trimmed.isEmpty ? L10n.t("未命名数据库", "Untitled Database") : trimmed,
            icon: icon, colorHex: colorHex, folderId: folderId, columns: WorkspaceDatabase.defaultColumns(),
            properties: [], views: WorkspaceDatabase.defaultViews(), defaultViewType: defaultView
        )
        guard let saved = try? repository.saveDatabase(newDb, parentPageId: parentPageId) else { return nil }
        reloadAll(); return saved
    }

    public func updateDatabase(_ database: WorkspaceDatabase) { _ = try? repository.saveDatabase(database); reloadAll() }
    public func moveDatabase(_ databaseId: UUID, toFolder folderId: UUID?) { _ = try? repository.moveDatabase(id: databaseId, toFolder: folderId); reloadAll() }

    @discardableResult
    public func createDatabase(
        title: String, icon: String = "tray.full", colorHex: String = "#007AFF",
        defaultViewType: DatabaseViewType, folderId: UUID? = nil
    ) -> WorkspaceDatabase {
        createDatabase(title: title, icon: icon, colorHex: colorHex, defaultView: defaultViewType, folderId: folderId)
            ?? WorkspaceDatabase(title: title, icon: icon, colorHex: colorHex, folderId: folderId, defaultViewType: defaultViewType)
    }

    public func deleteDatabase(id: UUID) { try? repository.deleteDatabase(id: id); reloadAll() }
    public func deleteDatabase(_ id: UUID) { deleteDatabase(id: id) }

    public func addColumn(
        databaseId: UUID, name: String, colorHex: String = "#007AFF",
        wipLimit: Int? = nil, isCompletedStage: Bool = false, isDefaultNewItemStage: Bool = false
    ) {
        guard let db = resolveDatabase(databaseId) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var updatedColumns = db.columns
        if isDefaultNewItemStage {
            lastQuickAddColumnByDatabase.removeValue(forKey: databaseId)
            for idx in updatedColumns.indices { updatedColumns[idx].isDefaultNewItemStage = false }
        }
        updatedColumns.append(KanbanColumn(
            name: trimmed.isEmpty ? L10n.t("新列", "New Column") : trimmed, colorHex: colorHex,
            sortOrder: (db.columns.map(\.sortOrder).max() ?? -1) + 1,
            wipLimit: wipLimit.flatMap { $0 > 0 ? $0 : nil }, isCompletedStage: isCompletedStage, isDefaultNewItemStage: isDefaultNewItemStage
        ))
        _ = try? repository.updateColumns(databaseId: databaseId, columns: updatedColumns); reloadAll()
    }

    public func updateColumn(databaseId: UUID, column: KanbanColumn) {
        guard let db = resolveDatabase(databaseId) else { return }
        var updatedColumns = db.columns
        guard let idx = updatedColumns.firstIndex(where: { $0.id == column.id }) else { return }
        let prevCompletion = Dictionary(uniqueKeysWithValues: allItems.filter { $0.databaseId == databaseId }.map { ($0.id, $0.isCompleted) })
        if updatedColumns[idx].isDefaultNewItemStage != column.isDefaultNewItemStage { lastQuickAddColumnByDatabase.removeValue(forKey: databaseId) }
        if column.isDefaultNewItemStage { for otherIdx in updatedColumns.indices where otherIdx != idx { updatedColumns[otherIdx].isDefaultNewItemStage = false } }
        updatedColumns[idx] = column
        guard let result = try? repository.updateColumnsSyncingItems(databaseId: databaseId, columns: updatedColumns) else { return }
        reloadAll()
        for item in result.updatedItems where prevCompletion[item.id].map({ $0 != item.isCompleted }) ?? true { notifyNoteCompletionSync(for: item) }
    }

    public func deleteColumn(databaseId: UUID, columnId: UUID) {
        guard let db = resolveDatabase(databaseId), db.columns.count > 1 else { return }
        let remaining = db.sortedColumns.filter { $0.id != columnId }.enumerated().map { idx, col -> KanbanColumn in var c = col; c.sortOrder = idx; return c }
        guard let fallback = remaining.first(where: { $0.isDefaultNewItemStage && !$0.isCompletedStage })
            ?? remaining.first(where: { !$0.isCompletedStage }) ?? remaining.first else { return }
        var notifications: [(UUID, UUID, Bool)] = []
        for item in (indexedItemsByDatabase[databaseId] ?? []).filter({ $0.columnId == columnId }) {
            if let moved = try? repository.moveItemToColumn(itemId: item.id, columnId: fallback.id),
               item.isCompleted != moved.isCompleted, let noteId = moved.linkedNoteId, let checklistId = moved.linkedChecklistItemId {
                notifications.append((noteId, checklistId, moved.isCompleted))
            }
        }
        _ = try? repository.updateColumns(databaseId: databaseId, columns: remaining); reloadAll()
        for (noteId, checklistId, done) in notifications { onItemCompletionSyncedToNote?(noteId, checklistId, done) }
    }

    public func addProperty(databaseId: UUID, name: String, type: PropertyType, options: [PropertyOption] = []) {
        guard let db = resolveDatabase(databaseId) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var props = db.properties
        props.append(DatabasePropertySchema(name: trimmed.isEmpty ? type.localizedDisplayName : trimmed, type: type, options: options, isVisibleInTable: true, isVisibleInCard: false))
        _ = try? repository.updateProperties(databaseId: databaseId, properties: props); reloadAll()
    }

    public func updateProperty(databaseId: UUID, property: DatabasePropertySchema) {
        guard let db = resolveDatabase(databaseId) else { return }
        var props = db.properties
        guard let idx = props.firstIndex(where: { $0.id == property.id }) else { return }
        props[idx] = property
        _ = try? repository.updateProperties(databaseId: databaseId, properties: props); reloadAll()
    }

    public func deleteProperty(databaseId: UUID, propertyId: UUID) {
        guard let db = resolveDatabase(databaseId) else { return }
        if selectedFilterPropertyId == propertyId { selectedFilterPropertyId = nil; selectedFilterValue = nil }
        _ = try? repository.updateProperties(databaseId: databaseId, properties: db.properties.filter { $0.id != propertyId }); reloadAll()
    }

    @discardableResult
    public func createItem(
        inDatabase databaseId: UUID, title: String, columnId: UUID? = nil, dueDate: Date? = nil,
        hasTime: Bool = false, priority: TaskPriority = .none, isFlagged: Bool = false,
        linkedNoteId: UUID? = nil, linkedChecklistItemId: UUID? = nil, forceCompleted: Bool = false,
        inheritActiveFilter: Bool = false, recordUndo: Bool = true
    ) -> WorkspaceItem? {
        guard let db = resolveDatabase(databaseId) else { return nil }
        let now = Date()
        var initialProps: [UUID: PropertyValue] = [:]
        if inheritActiveFilter, let propId = selectedFilterPropertyId,
           let rawVal = selectedFilterValue?.trimmingCharacters(in: .whitespacesAndNewlines), !rawVal.isEmpty {
            if let schema = db.properties.first(where: { $0.id == propId }), let val = Self.coercedPropertyValue(forFilter: rawVal, schema: schema) {
                initialProps[propId] = val
            } else { selectedFilterPropertyId = nil; selectedFilterValue = nil }
        }
        let explicitCol = columnId.flatMap { cid in db.columns.first { $0.id == cid } }
        let targetCol: KanbanColumn? = explicitCol ?? (forceCompleted ? (db.completedColumn ?? resolvedDefaultColumn(for: db) ?? db.defaultNewItemColumn) : (resolvedDefaultColumn(for: db) ?? db.defaultNewItemColumn))
        if let explicitCol, !forceCompleted && !explicitCol.isCompletedStage { lastQuickAddColumnByDatabase[databaseId] = explicitCol.id }
        guard let resolvedCol = targetCol else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextOrder = (allItems.filter { $0.databaseId == databaseId && $0.columnId == resolvedCol.id }.map(\.sortOrder).max() ?? -1) + 1
        let done = forceCompleted || resolvedCol.isCompletedStage
        let item = WorkspaceItem(
            databaseId: databaseId, title: trimmed.isEmpty ? L10n.t("未命名任务", "Untitled Task") : trimmed,
            columnId: resolvedCol.id, sortOrder: nextOrder, isCompleted: done, completedAt: done ? now : nil,
            dueDate: dueDate, hasTime: hasTime, priority: priority, isFlagged: isFlagged, propertyValues: initialProps,
            linkedNoteId: linkedNoteId, linkedChecklistItemId: linkedChecklistItemId, createdAt: now, updatedAt: now
        )
        if inheritActiveFilter {
            if done && !showCompletedItems { showCompletedItems = true }
            let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty && !matchesSearchQuery(q, item: item, database: db) { filterQuery = "" }
        }
        guard let saved = try? repository.saveItem(item) else { return nil }
        reloadAll(); if recordUndo { pushUndo(.createItem(saved)) }
        return saved
    }

    public func saveItem(_ item: WorkspaceItem) {
        let existing = resolveItem(item.id), prevDone = existing?.isCompleted
        guard let saved = try? repository.saveItem(item) else { return }
        applySavedItem(saved)
        if let existing { if Self.hasMeaningfulItemChange(existing, saved) { pushUndo(.updateItem(before: existing, after: saved)) } }
        else { pushUndo(.createItem(saved)) }
        if let prevDone, prevDone != saved.isCompleted { notifyNoteCompletionSync(for: saved) }
    }

    private func applySavedItem(_ saved: WorkspaceItem) {
        if let index = dataIndex.position(of: saved.id, in: allItems, revision: itemsRevision) {
            let prev = allItems[index]
            if prev != saved {
                let oldRev = itemsRevision, oldCount = allItems.count
                allItems[index] = saved
                dataIndex.recordReplacement(at: index, oldItem: prev, newItem: saved, oldRevision: oldRev, newRevision: itemsRevision, oldCount: oldCount, newCount: allItems.count)
            }
        } else {
            let oldRev = itemsRevision, oldCount = allItems.count
            allItems.append(saved)
            dataIndex.recordAppend(saved, oldRevision: oldRev, newRevision: itemsRevision, oldCount: oldCount, newCount: allItems.count)
        }
        if inspectedItem?.id == saved.id, inspectedItem != saved { inspectedItem = saved }
    }

    public func deleteItem(id: UUID) {
        let existing = resolveItem(id)
        deleteItemsById([id]); reloadAll()
        if let existing {
            pushUndo(.deleteItem(existing))
            let t = Self.truncatedBannerTitle(existing.title)
            presentUndoBanner(L10n.t("已删除「\(t)」", "Deleted \"\(t)\""))
        }
    }

    public func toggleItemCompleted(id: UUID) {
        guard let existing = resolveItem(id), let updated = try? repository.setItemCompleted(itemId: id, isCompleted: !existing.isCompleted) else { return }
        reloadAll(); if inspectedItem?.id == id { inspectedItem = updated }
        pushUndo(.updateItem(before: existing, after: updated))
        let t = Self.truncatedBannerTitle(updated.title)
        presentUndoBanner(updated.isCompleted ? L10n.t("已完成「\(t)」", "Completed \"\(t)\"") : L10n.t("已重新打开「\(t)」", "Reopened \"\(t)\""))
        notifyNoteCompletionSync(for: updated)
    }

    public func moveItemToColumn(itemId: UUID, columnId: UUID, sortOrder: Int? = nil) {
        let existing = resolveItem(itemId)
        guard let updated = try? repository.moveItemToColumn(itemId: itemId, columnId: columnId, sortOrder: sortOrder) else { return }
        reloadAll(); if inspectedItem?.id == itemId { inspectedItem = updated }
        if let existing, Self.hasMeaningfulItemChange(existing, updated) {
            pushUndo(.updateItem(before: existing, after: updated))
            if existing.columnId != updated.columnId, let colName = column(for: updated)?.localizedDisplayName {
                let t = Self.truncatedBannerTitle(updated.title)
                presentUndoBanner(L10n.t("已将「\(t)」移至\(colName)", "Moved \"\(t)\" to \(colName)"))
            }
        }
        if let prev = existing?.isCompleted, prev != updated.isCompleted { notifyNoteCompletionSync(for: updated) }
    }

    public func reorderItems(databaseId: UUID, columnId: UUID, orderedItemIds: [UUID]) {
        var beforeItems: [WorkspaceItem] = [], previousStates: [UUID: Bool] = [:]
        beforeItems.reserveCapacity(orderedItemIds.count); previousStates.reserveCapacity(orderedItemIds.count)
        for itemId in orderedItemIds { if let existing = resolveItem(itemId) { beforeItems.append(existing); previousStates[itemId] = existing.isCompleted } }
        try? repository.reorderItems(databaseId: databaseId, columnId: columnId, orderedItemIds: orderedItemIds); reloadAll()
        var afterItems: [WorkspaceItem] = [], didChangeAny = false
        afterItems.reserveCapacity(beforeItems.count)
        for before in beforeItems {
            if let updated = itemInSnapshot(id: before.id) { afterItems.append(updated); if Self.hasMeaningfulItemChange(before, updated) { didChangeAny = true } }
        }
        if didChangeAny && beforeItems.count == afterItems.count { pushUndo(.batchUpdateItems(before: beforeItems, after: afterItems)) }
        for itemId in orderedItemIds {
            if let prev = previousStates[itemId], let updated = itemInSnapshot(id: itemId), prev != updated.isCompleted { notifyNoteCompletionSync(for: updated) }
        }
    }

    public func reorderDatabaseItems(databaseId: UUID, orderedItemIds: [UUID]) {
        guard !orderedItemIds.isEmpty else { return }
        let beforeById = Dictionary(uniqueKeysWithValues: allItems.filter { $0.databaseId == databaseId }.map { ($0.id, $0) })
        try? repository.reorderDatabaseItemsPreservingColumns(databaseId: databaseId, orderedItemIds: orderedItemIds); reloadAll()
        var changedBefore: [WorkspaceItem] = [], changedAfter: [WorkspaceItem] = []
        for updated in allItems where updated.databaseId == databaseId {
            if let before = beforeById[updated.id], Self.hasMeaningfulItemChange(before, updated) { changedBefore.append(before); changedAfter.append(updated) }
        }
        if !changedBefore.isEmpty && changedBefore.count == changedAfter.count { pushUndo(.batchUpdateItems(before: changedBefore, after: changedAfter)) }
    }

    public func reorderItemsFlat(databaseId: UUID, orderedItemIds: [UUID]) { reorderDatabaseItems(databaseId: databaseId, orderedItemIds: orderedItemIds) }

    public func clearCompletedItems(inDatabase databaseId: UUID? = nil) {
        let targets = (databaseId.map { indexedItemsByDatabase[$0] ?? [] } ?? allItems).filter(\.isCompleted)
        guard !targets.isEmpty else { return }
        deleteItemsById(targets.map(\.id)); reloadAll(); pushUndo(.clearCompleted(targets))
        let count = targets.count
        presentUndoBanner(L10n.t("已清除 \(count) 项已完成任务", "Cleared \(count) completed item\(count == 1 ? "" : "s")"))
    }

    public func undoLastAction() {
        guard let entry = undoStack.popLast() else { return }
        applyHistoryEntry(entry, isUndo: true)
        redoStack.append(entry); if redoStack.count > Self.maxUndoStackDepth { redoStack.removeFirst(redoStack.count - Self.maxUndoStackDepth) }
        isActiveUndoOwner = true; syncUndoRedoFlags()
    }

    public func redoLastAction() {
        guard let entry = redoStack.popLast() else { return }
        applyHistoryEntry(entry, isUndo: false)
        undoStack.append(entry); if undoStack.count > Self.maxUndoStackDepth { undoStack.removeFirst(undoStack.count - Self.maxUndoStackDepth) }
        isActiveUndoOwner = true; syncUndoRedoFlags()
    }

    private func applyHistoryEntry(_ entry: UndoActionEntry, isUndo: Bool) {
        dismissUndoBanner()
        switch entry {
        case .createItem(let item):
            if isUndo { deleteItemsById([item.id]) } else { _ = try? repository.saveItem(item) }; reloadAll()
        case .deleteItem(let item):
            if isUndo { _ = try? repository.saveItem(item) } else { deleteItemsById([item.id]) }; reloadAll()
        case .updateItem(let before, let after):
            let target = isUndo ? before : after, counterpart = isUndo ? after : before
            if let saved = try? repository.saveItem(target) {
                reloadAll(); if inspectedItem?.id == saved.id { inspectedItem = saved }
                if counterpart.isCompleted != saved.isCompleted { notifyNoteCompletionSync(for: saved) }
            }
        case .batchUpdateItems(let beforeItems, let afterItems):
            let prevById = Dictionary(uniqueKeysWithValues: (isUndo ? afterItems : beforeItems).map { ($0.id, $0.isCompleted) })
            var callbacks: [(UUID, UUID, Bool)] = []
            for snapshot in (isUndo ? beforeItems : afterItems) {
                if let saved = try? repository.saveItem(snapshot), let prev = prevById[saved.id], prev != saved.isCompleted,
                   let noteId = saved.linkedNoteId, let checklistId = saved.linkedChecklistItemId { callbacks.append((noteId, checklistId, saved.isCompleted)) }
            }
            reloadAll()
            for (noteId, checklistId, completed) in callbacks { onItemCompletionSyncedToNote?(noteId, checklistId, completed) }
        case .clearCompleted(let clearedItems):
            if isUndo { clearedItems.forEach { _ = try? repository.saveItem($0) } } else { deleteItemsById(clearedItems.map(\.id)) }
            reloadAll()
        }
    }

    private func deleteItemsById(_ ids: [UUID]) {
        let idSet = Set(ids)
        ids.forEach { try? repository.deleteItem(id: $0) }
        if let cur = inspectedItem, idSet.contains(cur.id) { inspectedItem = nil }
        if let sel = selectedItemId, idSet.contains(sel) { selectedItemId = nil }
    }

    private func notifyNoteCompletionSync(for item: WorkspaceItem) {
        if let noteId = item.linkedNoteId, let checklistId = item.linkedChecklistItemId { onItemCompletionSyncedToNote?(noteId, checklistId, item.isCompleted) }
    }

    public func dismissUndoBanner() { undoBannerDismissTask?.cancel(); undoBannerDismissTask = nil; if activeUndoBanner != nil { activeUndoBanner = nil } }

    private func pushUndo(_ entry: UndoActionEntry) {
        undoStack.append(entry); if undoStack.count > Self.maxUndoStackDepth { undoStack.removeFirst(undoStack.count - Self.maxUndoStackDepth) }
        redoStack.removeAll(); isActiveUndoOwner = true; syncUndoRedoFlags()
    }

    private func syncUndoRedoFlags() {
        let u = !undoStack.isEmpty, r = !redoStack.isEmpty
        if canUndo != u { canUndo = u }; if canRedo != r { canRedo = r }
    }

    public func showTransientBanner(message: String, canUndo: Bool = false) { presentBanner(message: message, canUndo: canUndo, delayNs: Self.transientBannerAutoDismissNanoseconds) }
    public func showTransientBanner(_ message: String) { showTransientBanner(message: message, canUndo: false) }
    private func presentUndoBanner(_ message: String) { presentBanner(message: message, canUndo: true, delayNs: Self.undoBannerAutoDismissNanoseconds) }

    private func presentBanner(message: String, canUndo: Bool, delayNs: UInt64) {
        undoBannerDismissTask?.cancel()
        let banner = WorkspaceUndoBanner(message: message, canUndo: canUndo)
        activeUndoBanner = banner
        undoBannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.activeUndoBanner?.id == banner.id else { return }
            self.activeUndoBanner = nil
        }
    }

    private func performSubtaskMutation(itemId: UUID, mutate: () -> WorkspaceItem?, onChanged: ((WorkspaceItem) -> Void)? = nil) {
        let before = resolveItem(itemId)
        guard let updated = mutate() else { return }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) { pushUndo(.updateItem(before: before, after: updated)); onChanged?(before) }
    }

    public func addSubtask(itemId: UUID, title: String) { performSubtaskMutation(itemId: itemId) { try? repository.addSubtask(itemId: itemId, title: title) } }
    public func toggleSubtask(itemId: UUID, subtaskId: UUID) { performSubtaskMutation(itemId: itemId) { try? repository.toggleSubtask(itemId: itemId, subtaskId: subtaskId) } }
    public func updateSubtaskTitle(itemId: UUID, subtaskId: UUID, title: String) { performSubtaskMutation(itemId: itemId) { try? repository.updateSubtaskTitle(itemId: itemId, subtaskId: subtaskId, title: title) } }
    public func deleteSubtask(itemId: UUID, subtaskId: UUID) {
        performSubtaskMutation(itemId: itemId, mutate: { try? repository.deleteSubtask(itemId: itemId, subtaskId: subtaskId) }) { before in
            if let subTitle = before.subtasks.first(where: { $0.id == subtaskId })?.title {
                let t = Self.truncatedBannerTitle(subTitle)
                self.presentUndoBanner(L10n.t("已删除子任务「\(t)」", "Deleted subtask \"\(t)\""))
            }
        }
    }

    public func syncFromNoteChecklist(noteId: UUID, checklistItemId: UUID, isCompleted: Bool) {
        _ = try? repository.syncChecklistStateFromNote(noteId: noteId, checklistItemId: checklistItemId, isCompleted: isCompleted); reloadAll()
    }

    public func database(for item: WorkspaceItem) -> WorkspaceDatabase? { indexedDatabasesById[item.databaseId] }
    public func column(for item: WorkspaceItem) -> KanbanColumn? { database(for: item)?.columns.first { $0.id == item.columnId } }
    public func openItemDetail(_ item: WorkspaceItem) { inspectedItem = itemInSnapshot(id: item.id) ?? item }

    private static func truncatedBannerTitle(_ raw: String, maxLength: Int = 28) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > maxLength ? "\(trimmed.prefix(maxLength))…" : trimmed
    }

    private static func hasMeaningfulItemChange(_ lhs: WorkspaceItem, _ rhs: WorkspaceItem) -> Bool {
        var r = rhs; r.updatedAt = lhs.updatedAt; return lhs != r
    }

    private static func parseCheckboxFilter(_ text: String) -> Bool? {
        let lower = text.lowercased()
        if truthyCheckboxTokens.contains(lower) { return true }
        return falsyCheckboxTokens.contains(lower) ? false : nil
    }

    private static func resolveOptionId(_ text: String, in schema: DatabasePropertySchema) -> UUID? {
        if let uuid = UUID(uuidString: text), schema.options.contains(where: { $0.id == uuid }) { return uuid }
        return schema.options.first { $0.label.localizedCaseInsensitiveCompare(text) == .orderedSame || $0.id.uuidString.caseInsensitiveCompare(text) == .orderedSame }?.id
    }

    private static func coercedPropertyValue(forFilter rawFilter: String, schema: DatabasePropertySchema) -> PropertyValue? {
        let trimmed = rawFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch schema.type {
        case .text: return .text(trimmed)
        case .url: return .url(trimmed)
        case .number: return Double(trimmed).map(PropertyValue.number)
        case .checkbox: return parseCheckboxFilter(trimmed).map(PropertyValue.checkbox)
        case .select: return resolveOptionId(trimmed, in: schema).map(PropertyValue.select)
        case .multiSelect: return resolveOptionId(trimmed, in: schema).map { .multiSelect([$0]) }
        case .date: return ISO8601DateFormatter().date(from: trimmed).map(PropertyValue.date)
        }
    }

    private func matchesSearchQuery(_ query: String, item: WorkspaceItem, database: WorkspaceDatabase?) -> Bool {
        if item.title.localizedCaseInsensitiveContains(query) || item.notes.localizedCaseInsensitiveContains(query) { return true }
        if item.tags.contains(where: { $0.localizedCaseInsensitiveContains(query) }) || item.subtasks.contains(where: { $0.title.localizedCaseInsensitiveContains(query) }) { return true }
        if let db = database {
            if db.title.localizedCaseInsensitiveContains(query) { return true }
            if let col = db.columns.first(where: { $0.id == item.columnId }), col.name.localizedCaseInsensitiveContains(query) { return true }
            if db.properties.contains(where: { item.propertyValues[$0.id]?.displayText(schema: $0).localizedCaseInsensitiveContains(query) == true }) { return true }
        }
        return false
    }

    private func matchesPropertyFilter(item: WorkspaceItem, propertyId: UUID, filterValue: String, schema: DatabasePropertySchema?) -> Bool {
        let normalized = filterValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return true }
        let value = item.propertyValues[propertyId]
        let isCheckbox = schema?.type == .checkbox || { if case .checkbox = value { return true }; return false }()
        if isCheckbox {
            let checked = { if case .checkbox(let flag) = value { return flag }; return false }()
            if let expected = Self.parseCheckboxFilter(normalized) { return checked == expected }
            return (checked ? "Yes" : "No").localizedCaseInsensitiveCompare(normalized) == .orderedSame
        }
        guard let value else { return false }
        switch value {
        case .select(let optionId):
            guard let optionId else { return false }
            if let filterUUID = UUID(uuidString: normalized) { return optionId == filterUUID }
            if optionId.uuidString.caseInsensitiveCompare(normalized) == .orderedSame { return true }
            return schema?.options.first(where: { $0.id == optionId })?.label.localizedCaseInsensitiveCompare(normalized) == .orderedSame
        case .multiSelect(let optionIds):
            guard !optionIds.isEmpty else { return false }
            if let filterUUID = UUID(uuidString: normalized) { return optionIds.contains(filterUUID) }
            if optionIds.contains(where: { $0.uuidString.caseInsensitiveCompare(normalized) == .orderedSame }) { return true }
            return schema.map { s in optionIds.contains { id in s.options.first(where: { $0.id == id })?.label.localizedCaseInsensitiveCompare(normalized) == .orderedSame } } ?? false
        case .checkbox(let checked):
            if let expected = Self.parseCheckboxFilter(normalized) { return checked == expected }
            return (checked ? "Yes" : "No").localizedCaseInsensitiveCompare(normalized) == .orderedSame
        case .text, .number, .date, .url:
            return value.displayText(schema: schema).localizedCaseInsensitiveContains(normalized)
        }
    }

    private func sortItems(_ items: [WorkspaceItem], by key: WorkspaceSortKey, ascending: Bool) -> [WorkspaceItem] {
        items.sorted { lhs, rhs in
            let tie = { lhs.sortOrder != rhs.sortOrder ? lhs.sortOrder < rhs.sortOrder : (lhs.createdAt != rhs.createdAt ? lhs.createdAt < rhs.createdAt : lhs.id.uuidString < rhs.id.uuidString) }
            switch key {
            case .manual:
                if lhs.sortOrder != rhs.sortOrder { return ascending ? lhs.sortOrder < rhs.sortOrder : lhs.sortOrder > rhs.sortOrder }
                return lhs.createdAt != rhs.createdAt ? (ascending ? lhs.createdAt < rhs.createdAt : lhs.createdAt > rhs.createdAt) : lhs.id.uuidString < rhs.id.uuidString
            case .dueDate:
                switch (lhs.dueDate, rhs.dueDate) {
                case (let l?, let r?) where l != r: return ascending ? l < r : l > r
                case (_?, nil): return true
                case (nil, _?): return false
                default: return lhs.priority != rhs.priority ? lhs.priority > rhs.priority : tie()
                }
            case .priority: return lhs.priority != rhs.priority ? (ascending ? lhs.priority < rhs.priority : lhs.priority > rhs.priority) : tie()
            case .title:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame { return ascending ? cmp == .orderedAscending : cmp == .orderedDescending }
                return lhs.createdAt != rhs.createdAt ? lhs.createdAt < rhs.createdAt : lhs.id.uuidString < rhs.id.uuidString
            case .createdAt:
                if lhs.createdAt != rhs.createdAt { return ascending ? lhs.createdAt < rhs.createdAt : lhs.createdAt > rhs.createdAt }
                return lhs.sortOrder != rhs.sortOrder ? lhs.sortOrder < rhs.sortOrder : lhs.id.uuidString < rhs.id.uuidString
            }
        }
    }
}
