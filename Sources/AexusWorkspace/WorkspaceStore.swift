import Combine
import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

// MARK: - Selection, Sort & Undo Banner Models

/// Active selection state inside `WorkspaceStore`: either no database selected or a specific `WorkspaceDatabase`.
public enum WorkspaceSelectionMode: Hashable, Sendable {
    case none
    case database(UUID)
}

/// Sorting criterion for database views (`List`, `Table`, `Gallery`, etc.).
public enum WorkspaceSortKey: String, CaseIterable, Identifiable, Hashable, Sendable {
    case manual
    case dueDate
    case priority
    case title
    case createdAt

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

// MARK: - Core Workspace Enum Bilingual Display Helpers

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
        switch self {
        case .checkbox(let checked):
            return checked ? L10n.t("是", "Yes") : L10n.t("否", "No")
        default:
            return displayText(schema: schema)
        }
    }
}

/// Ephemeral toast banner surfaced after destructive or completion actions with 1-click Undo.
public struct WorkspaceUndoBanner: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let message: String
    public let canUndo: Bool

    public init(id: UUID = UUID(), message: String, canUndo: Bool = true) {
        self.id = id
        self.message = message
        self.canUndo = canUndo
    }
}

// MARK: - WorkspaceStore

/// Central `@MainActor` observable store driving Kanban Boards,
/// Multi-View Databases, Undo/Redo, and bi-directional Note Checklist sync.
@MainActor
public final class WorkspaceStore: ObservableObject {
    private enum UndoActionEntry {
        case createItem(WorkspaceItem)
        case deleteItem(WorkspaceItem)
        case updateItem(before: WorkspaceItem, after: WorkspaceItem)
        case batchUpdateItems(before: [WorkspaceItem], after: [WorkspaceItem])
        case clearCompleted([WorkspaceItem])
    }

    private static let maxUndoStackDepth = 30
    private static let undoBannerAutoDismissNanoseconds: UInt64 = 4_500_000_000
    private static let transientBannerAutoDismissNanoseconds: UInt64 = 3_500_000_000

    public let repository: WorkspaceRepository

    @Published public private(set) var databases: [WorkspaceDatabase] = [] {
        didSet { databasesRevision &+= 1 }
    }
    @Published public private(set) var allItems: [WorkspaceItem] = [] {
        didSet { itemsRevision &+= 1 }
    }

    // Advancing after assignment keeps synchronous willChange readers on the old generation.
    internal private(set) var databasesRevision: UInt64 = 0
    internal private(set) var itemsRevision: UInt64 = 0
    private let dataIndex = WorkspaceDataIndex()

    internal var indexedDatabasesById: [UUID: WorkspaceDatabase] {
        dataIndex.databasesById(databases, revision: databasesRevision)
    }

    internal var indexedItemsByDatabase: [UUID: [WorkspaceItem]] {
        dataIndex.itemsByDatabase(allItems, revision: itemsRevision)
    }

    private func itemInSnapshot(id: UUID) -> WorkspaceItem? {
        dataIndex.item(id: id, in: allItems, revision: itemsRevision)
    }
    @Published public var selectedItemId: UUID? = nil
    @Published public var lastQuickAddColumnByDatabase: [UUID: UUID] = [:]

    @Published public private(set) var activeUndoBanner: WorkspaceUndoBanner? = nil
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false
    @Published public private(set) var isActiveUndoOwner: Bool = false

    @Published public var quickAddFocusRequestToken: Int = 0
    @Published public var searchFocusRequestToken: Int = 0

    @Published public var selectionMode: WorkspaceSelectionMode = .none
    @Published public var activeViewType: DatabaseViewType = .list
    @Published public var filterQuery: String = ""
    @Published public var showCompletedItems: Bool = true
    @Published public var groupByStageInList: Bool = false
    @Published public var selectedFilterPropertyId: UUID? = nil
    @Published public var selectedFilterValue: String? = nil
    @Published public var sortKey: WorkspaceSortKey = .manual
    @Published public var sortAscending: Bool = true
    @Published public var inspectedItem: WorkspaceItem? = nil

    private var undoStack: [UndoActionEntry] = []
    private var redoStack: [UndoActionEntry] = []
    private var undoBannerDismissTask: Task<Void, Never>? = nil

    /// Invoked whenever a linked workspace item's completion state flips (`noteId`, `checklistItemId`, `isCompleted`).
    public var onItemCompletionSyncedToNote: ((UUID, UUID, Bool) -> Void)?

    /// Invoked when the user clicks a linked note chip to jump directly to that note.
    public var onOpenLinkedNote: ((UUID) -> Void)?

    public init(repository: WorkspaceRepository) {
        self.repository = repository
        reloadAll()
    }

    deinit {
        undoBannerDismissTask?.cancel()
    }

    // MARK: - Computed Properties

    public var selectedDatabase: WorkspaceDatabase? {
        guard case .database(let id) = selectionMode else { return nil }
        return indexedDatabasesById[id]
    }

    // MARK: - Focus Request Triggers

    public func requestQuickAddFocus() {
        quickAddFocusRequestToken &+= 1
    }

    public func requestSearchFocus() {
        searchFocusRequestToken &+= 1
    }

    /// Relinquishes Workspace Undo/Redo responder priority when prose/text editing takes over.
    public func clearActiveUndoOwner() {
        if isActiveUndoOwner {
            isActiveUndoOwner = false
        }
    }

    public func clearActiveUndoOwnership() {
        clearActiveUndoOwner()
    }

    // MARK: - Default Stage Resolution

    public func setDefaultColumn(databaseId: UUID, columnId: UUID?) {
        lastQuickAddColumnByDatabase.removeValue(forKey: databaseId)
        _ = try? repository.setDefaultNewItemColumn(databaseId: databaseId, columnId: columnId)
        reloadAll()
    }

    /// Resolves the target database for new items:
    /// `explicit` -> active `.database` selection -> `databases.first`.
    public func resolvedDefaultDatabase(explicit: WorkspaceDatabase? = nil) -> WorkspaceDatabase? {
        if let explicit {
            return indexedDatabasesById[explicit.id] ?? explicit
        }
        if case .database(let selectedId) = selectionMode,
           let selectedDb = indexedDatabasesById[selectedId] {
            return selectedDb
        }
        return databases.first
    }

    /// Resolves the default stage for new items in `database` following strict priority order:
    /// 1. Sticky session column (`lastQuickAddColumnByDatabase`)
    /// 2. Explicit per-database default stage (`isDefaultNewItemStage` via `explicitDefaultNewItemColumn`)
    /// 3. `database.defaultNewItemColumn` (`firstOpenColumn` -> `sortedColumns.first`)
    public func resolvedDefaultColumn(for database: WorkspaceDatabase) -> KanbanColumn? {
        let liveDb = indexedDatabasesById[database.id] ?? database
        let ordered = liveDb.sortedColumns

        // 1. Sticky session Quick-Add stage
        if let stickyId = lastQuickAddColumnByDatabase[liveDb.id],
           let stickyCol = ordered.first(where: { $0.id == stickyId && !$0.isCompletedStage })
                ?? ordered.first(where: { $0.id == stickyId }) {
            return stickyCol
        }

        // 2. Explicit per-database default stage (`isDefaultNewItemStage == true`)
        if let explicitDefault = liveDb.explicitDefaultNewItemColumn {
            return explicitDefault
        }

        // 3. First open column (or first column)
        return liveDb.defaultNewItemColumn
    }

    // MARK: - Loading & Selection

    public func reloadAll() {
        let fetchedDatabases = (try? repository.fetchDatabases()) ?? []
        let fetchedItems = (try? repository.fetchAllItems()) ?? []

        if databases != fetchedDatabases {
            databases = fetchedDatabases
        }
        if allItems != fetchedItems {
            allItems = fetchedItems
        }

        switch selectionMode {
        case .database(let selectedId):
            if !fetchedDatabases.contains(where: { $0.id == selectedId }) {
                if let first = fetchedDatabases.first {
                    selectionMode = .database(first.id)
                    activeViewType = first.defaultViewType
                } else {
                    selectionMode = .none
                    activeViewType = .list
                }
            }
        case .none:
            if let first = fetchedDatabases.first {
                selectionMode = .database(first.id)
                activeViewType = first.defaultViewType
            }
        }

        if let selId = selectedItemId,
           !fetchedItems.contains(where: { $0.id == selId }) {
            selectedItemId = nil
        }

        // Prune stale column IDs from session map if a database or column was deleted.
        if !lastQuickAddColumnByDatabase.isEmpty {
            let dbMap = Dictionary(uniqueKeysWithValues: fetchedDatabases.map { ($0.id, $0) })
            for (dbId, colId) in lastQuickAddColumnByDatabase {
                guard let db = dbMap[dbId],
                      db.columns.contains(where: { $0.id == colId }) else {
                    lastQuickAddColumnByDatabase.removeValue(forKey: dbId)
                    continue
                }
            }
        }

        if let currentInspected = inspectedItem {
            if let refreshed = fetchedItems.first(where: { $0.id == currentInspected.id }) {
                if refreshed != currentInspected {
                    inspectedItem = refreshed
                }
            } else {
                inspectedItem = nil
            }
        }

        if undoStack.isEmpty && redoStack.isEmpty && isActiveUndoOwner {
            isActiveUndoOwner = false
        }
    }

    public func selectDatabase(_ databaseId: UUID, viewType: DatabaseViewType? = nil) {
        selectionMode = .database(databaseId)
        let targetDb = indexedDatabasesById[databaseId]
        if let viewType {
            activeViewType = viewType
        } else if let targetDb {
            activeViewType = targetDb.defaultViewType
        }

        if let propId = selectedFilterPropertyId,
           let targetDb,
           !targetDb.properties.contains(where: { $0.id == propId }) {
            selectedFilterPropertyId = nil
            selectedFilterValue = nil
        }
    }

    // MARK: - Querying & Filtering

    public func items(forDatabase databaseId: UUID, applyCurrentFilters: Bool = false) -> [WorkspaceItem] {
        var result = indexedItemsByDatabase[databaseId] ?? []
        let db = indexedDatabasesById[databaseId]

        if !applyCurrentFilters {
            return result.sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
        }

        if !showCompletedItems {
            result = result.filter { !$0.isCompleted }
        }

        let trimmedQuery = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            result = result.filter { item in
                matchesSearchQuery(trimmedQuery, item: item, database: db)
            }
        }

        if let propId = selectedFilterPropertyId,
           let rawVal = selectedFilterValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawVal.isEmpty {
            let schema = db?.properties.first(where: { $0.id == propId })
            result = result.filter { item in
                matchesPropertyFilter(item: item, propertyId: propId, filterValue: rawVal, schema: schema)
            }
        }

        return sortItems(result, by: sortKey, ascending: sortAscending)
    }

    public func visibleItemsForActiveDatabase() -> [WorkspaceItem] {
        switch selectionMode {
        case .none:
            return []
        case .database(let databaseId):
            return items(forDatabase: databaseId, applyCurrentFilters: true)
        }
    }

    // MARK: - Database CRUD

    @discardableResult
    public func createDatabase(
        title: String,
        icon: String = "tray.full",
        colorHex: String = "#007AFF",
        defaultView: DatabaseViewType = .board,
        folderId: UUID? = nil,
        parentPageId: UUID? = nil
    ) -> WorkspaceDatabase? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? L10n.t("未命名数据库", "Untitled Database") : trimmed
        let newDatabase = WorkspaceDatabase(
            title: resolvedTitle,
            icon: icon,
            colorHex: colorHex,
            folderId: folderId,
            columns: WorkspaceDatabase.defaultColumns(),
            properties: [],
            views: WorkspaceDatabase.defaultViews(),
            defaultViewType: defaultView
        )

        guard let saved = try? repository.saveDatabase(newDatabase, parentPageId: parentPageId) else {
            return nil
        }
        reloadAll()
        return saved
    }

    public func updateDatabase(_ database: WorkspaceDatabase) {
        _ = try? repository.saveDatabase(database)
        reloadAll()
    }

    public func moveDatabase(_ databaseId: UUID, toFolder folderId: UUID?) {
        _ = try? repository.moveDatabase(id: databaseId, toFolder: folderId)
        reloadAll()
    }

    @discardableResult
    public func createDatabase(
        title: String,
        icon: String = "tray.full",
        colorHex: String = "#007AFF",
        defaultViewType: DatabaseViewType,
        folderId: UUID? = nil
    ) -> WorkspaceDatabase {
        if let created = createDatabase(title: title, icon: icon, colorHex: colorHex, defaultView: defaultViewType, folderId: folderId) {
            return created
        }
        return WorkspaceDatabase(title: title, icon: icon, colorHex: colorHex, folderId: folderId, defaultViewType: defaultViewType)
    }

    public func deleteDatabase(id: UUID) {
        try? repository.deleteDatabase(id: id)
        reloadAll()
    }

    public func deleteDatabase(_ id: UUID) {
        deleteDatabase(id: id)
    }

    // MARK: - Column CRUD

    public func addColumn(
        databaseId: UUID,
        name: String,
        colorHex: String = "#007AFF",
        wipLimit: Int? = nil,
        isCompletedStage: Bool = false,
        isDefaultNewItemStage: Bool = false
    ) {
        guard let db = indexedDatabasesById[databaseId]
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? L10n.t("新列", "New Column") : trimmed
        let nextOrder = (db.columns.map(\.sortOrder).max() ?? -1) + 1
        let normalizedWip = wipLimit.flatMap { $0 > 0 ? $0 : nil }

        var updatedColumns = db.columns
        if isDefaultNewItemStage {
            lastQuickAddColumnByDatabase.removeValue(forKey: databaseId)
            for idx in updatedColumns.indices {
                updatedColumns[idx].isDefaultNewItemStage = false
            }
        }
        updatedColumns.append(
            KanbanColumn(
                name: resolvedName,
                colorHex: colorHex,
                sortOrder: nextOrder,
                wipLimit: normalizedWip,
                isCompletedStage: isCompletedStage,
                isDefaultNewItemStage: isDefaultNewItemStage
            )
        )

        _ = try? repository.updateColumns(databaseId: databaseId, columns: updatedColumns)
        reloadAll()
    }

    public func updateColumn(databaseId: UUID, column: KanbanColumn) {
        guard let db = indexedDatabasesById[databaseId]
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        var updatedColumns = db.columns
        guard let idx = updatedColumns.firstIndex(where: { $0.id == column.id }) else {
            return
        }

        let previousCompletionById = Dictionary(
            uniqueKeysWithValues: allItems
                .filter { $0.databaseId == databaseId }
                .map { ($0.id, $0.isCompleted) }
        )

        if updatedColumns[idx].isDefaultNewItemStage != column.isDefaultNewItemStage {
            lastQuickAddColumnByDatabase.removeValue(forKey: databaseId)
        }
        if column.isDefaultNewItemStage {
            for otherIdx in updatedColumns.indices where otherIdx != idx {
                updatedColumns[otherIdx].isDefaultNewItemStage = false
            }
        }
        updatedColumns[idx] = column
        guard let result = try? repository.updateColumnsSyncingItems(
            databaseId: databaseId,
            columns: updatedColumns
        ) else {
            return
        }

        reloadAll()

        for item in result.updatedItems {
            let didFlip = previousCompletionById[item.id].map { $0 != item.isCompleted } ?? true
            if didFlip,
               let noteId = item.linkedNoteId,
               let checklistId = item.linkedChecklistItemId {
                onItemCompletionSyncedToNote?(noteId, checklistId, item.isCompleted)
            }
        }
    }

    public func deleteColumn(databaseId: UUID, columnId: UUID) {
        guard let db = indexedDatabasesById[databaseId]
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }
        guard db.columns.count > 1 else {
            return
        }

        let remaining = db.sortedColumns
            .filter { $0.id != columnId }
            .enumerated()
            .map { idx, col -> KanbanColumn in
                var copy = col
                copy.sortOrder = idx
                return copy
            }

        guard let fallbackColumn = remaining.first(where: { $0.isDefaultNewItemStage && !$0.isCompletedStage })
                ?? remaining.first(where: { !$0.isCompletedStage })
                ?? remaining.first else {
            return
        }

        // Reassign any items residing in the deleted column before removing it so no cards are orphaned.
        let orphanedItems = (indexedItemsByDatabase[databaseId] ?? []).filter { $0.columnId == columnId }
        var completionNotifications: [(UUID, UUID, Bool)] = []
        for item in orphanedItems {
            let previousCompleted = item.isCompleted
            if let moved = try? repository.moveItemToColumn(itemId: item.id, columnId: fallbackColumn.id),
               previousCompleted != moved.isCompleted,
               let noteId = moved.linkedNoteId,
               let checklistId = moved.linkedChecklistItemId {
                completionNotifications.append((noteId, checklistId, moved.isCompleted))
            }
        }

        _ = try? repository.updateColumns(databaseId: databaseId, columns: remaining)
        reloadAll()

        for (noteId, checklistId, isCompleted) in completionNotifications {
            onItemCompletionSyncedToNote?(noteId, checklistId, isCompleted)
        }
    }

    // MARK: - Property CRUD

    public func addProperty(
        databaseId: UUID,
        name: String,
        type: PropertyType,
        options: [PropertyOption] = []
    ) {
        guard let db = indexedDatabasesById[databaseId]
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? type.localizedDisplayName : trimmed
        var updatedProperties = db.properties
        updatedProperties.append(
            DatabasePropertySchema(
                name: resolvedName,
                type: type,
                options: options,
                isVisibleInTable: true,
                isVisibleInCard: false
            )
        )

        _ = try? repository.updateProperties(databaseId: databaseId, properties: updatedProperties)
        reloadAll()
    }

    public func updateProperty(databaseId: UUID, property: DatabasePropertySchema) {
        guard let db = indexedDatabasesById[databaseId]
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        var updatedProperties = db.properties
        guard let idx = updatedProperties.firstIndex(where: { $0.id == property.id }) else {
            return
        }
        updatedProperties[idx] = property
        _ = try? repository.updateProperties(databaseId: databaseId, properties: updatedProperties)
        reloadAll()
    }

    public func deleteProperty(databaseId: UUID, propertyId: UUID) {
        guard let db = indexedDatabasesById[databaseId]
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        let updatedProperties = db.properties.filter { $0.id != propertyId }
        if selectedFilterPropertyId == propertyId {
            selectedFilterPropertyId = nil
            selectedFilterValue = nil
        }

        _ = try? repository.updateProperties(databaseId: databaseId, properties: updatedProperties)
        reloadAll()
    }

    // MARK: - Item CRUD, Completion Sync & Undo/Redo

    @discardableResult
    public func createItem(
        inDatabase databaseId: UUID,
        title: String,
        columnId: UUID? = nil,
        dueDate: Date? = nil,
        hasTime: Bool = false,
        priority: TaskPriority = .none,
        isFlagged: Bool = false,
        linkedNoteId: UUID? = nil,
        linkedChecklistItemId: UUID? = nil,
        forceCompleted: Bool = false,
        inheritActiveFilter: Bool = false,
        recordUndo: Bool = true
    ) -> WorkspaceItem? {
        guard let db = indexedDatabasesById[databaseId]
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return nil
        }

        let now = Date()
        let effectiveForceCompleted = forceCompleted
        let resolvedDueDate = dueDate
        let resolvedIsFlagged = isFlagged
        var initialPropertyValues: [UUID: PropertyValue] = [:]

        if inheritActiveFilter {
            if let propId = selectedFilterPropertyId,
               let rawVal = selectedFilterValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawVal.isEmpty {
                if let schema = db.properties.first(where: { $0.id == propId }),
                   let inheritedValue = Self.coercedPropertyValue(forFilter: rawVal, schema: schema) {
                    initialPropertyValues[propId] = inheritedValue
                } else {
                    selectedFilterPropertyId = nil
                    selectedFilterValue = nil
                }
            }
        }

        let explicitColumn = columnId.flatMap { cid in db.columns.first(where: { $0.id == cid }) }
        let targetColumn: KanbanColumn?
        if let explicitColumn {
            targetColumn = explicitColumn
            if !effectiveForceCompleted && !explicitColumn.isCompletedStage {
                lastQuickAddColumnByDatabase[databaseId] = explicitColumn.id
            }
        } else if effectiveForceCompleted {
            targetColumn = db.completedColumn
                ?? resolvedDefaultColumn(for: db)
                ?? db.defaultNewItemColumn
        } else {
            targetColumn = resolvedDefaultColumn(for: db)
                ?? db.defaultNewItemColumn
        }

        guard let resolvedColumn = targetColumn else {
            return nil
        }

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? L10n.t("未命名任务", "Untitled Task") : trimmed
        let nextOrder = (allItems
            .filter { $0.databaseId == databaseId && $0.columnId == resolvedColumn.id }
            .map(\.sortOrder)
            .max() ?? -1) + 1

        let resolvedIsCompleted = effectiveForceCompleted || resolvedColumn.isCompletedStage
        let resolvedCompletedAt = resolvedIsCompleted ? now : nil

        let item = WorkspaceItem(
            databaseId: databaseId,
            title: resolvedTitle,
            columnId: resolvedColumn.id,
            sortOrder: nextOrder,
            isCompleted: resolvedIsCompleted,
            completedAt: resolvedCompletedAt,
            dueDate: resolvedDueDate,
            hasTime: hasTime,
            priority: priority,
            isFlagged: resolvedIsFlagged,
            propertyValues: initialPropertyValues,
            linkedNoteId: linkedNoteId,
            linkedChecklistItemId: linkedChecklistItemId,
            createdAt: now,
            updatedAt: now
        )

        if inheritActiveFilter {
            if resolvedIsCompleted && !showCompletedItems {
                showCompletedItems = true
            }
            let trimmedQuery = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedQuery.isEmpty && !matchesSearchQuery(trimmedQuery, item: item, database: db) {
                filterQuery = ""
            }
        }

        guard let saved = try? repository.saveItem(item) else {
            return nil
        }
        reloadAll()

        if recordUndo {
            pushUndo(.createItem(saved))
        }
        return saved
    }

    public func saveItem(_ item: WorkspaceItem) {
        let existing = itemInSnapshot(id: item.id)
            ?? (try? repository.fetchItem(id: item.id))
        let previousIsCompleted = existing?.isCompleted
        guard let saved = try? repository.saveItem(item) else {
            return
        }
        applySavedItem(saved)

        if let existing {
            if Self.hasMeaningfulItemChange(existing, saved) {
                pushUndo(.updateItem(before: existing, after: saved))
            }
        } else {
            pushUndo(.createItem(saved))
        }

        if let previousIsCompleted,
           previousIsCompleted != saved.isCompleted,
           let noteId = saved.linkedNoteId,
           let checklistId = saved.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, saved.isCompleted)
        }
    }

    private func applySavedItem(_ saved: WorkspaceItem) {
        if let index = dataIndex.position(of: saved.id, in: allItems, revision: itemsRevision) {
            let previous = allItems[index]
            if previous != saved {
                let oldRevision = itemsRevision
                let oldCount = allItems.count
                allItems[index] = saved
                dataIndex.recordReplacement(
                    at: index, oldItem: previous, newItem: saved,
                    oldRevision: oldRevision, newRevision: itemsRevision,
                    oldCount: oldCount, newCount: allItems.count
                )
            }
        } else {
            let oldRevision = itemsRevision
            let oldCount = allItems.count
            allItems.append(saved)
            dataIndex.recordAppend(
                saved, oldRevision: oldRevision, newRevision: itemsRevision,
                oldCount: oldCount, newCount: allItems.count
            )
        }

        if inspectedItem?.id == saved.id, inspectedItem != saved {
            inspectedItem = saved
        }
    }

    public func deleteItem(id: UUID) {
        let existing = itemInSnapshot(id: id)
            ?? (try? repository.fetchItem(id: id))
        try? repository.deleteItem(id: id)
        if inspectedItem?.id == id {
            inspectedItem = nil
        }
        if selectedItemId == id {
            selectedItemId = nil
        }
        reloadAll()

        if let existing {
            pushUndo(.deleteItem(existing))
            let truncated = Self.truncatedBannerTitle(existing.title)
            presentUndoBanner(L10n.t("已删除「\(truncated)」", "Deleted \"\(truncated)\""))
        }
    }

    public func toggleItemCompleted(id: UUID) {
        guard let existing = itemInSnapshot(id: id)
                ?? (try? repository.fetchItem(id: id)) else {
            return
        }

        let targetCompleted = !existing.isCompleted
        guard let updated = try? repository.setItemCompleted(itemId: id, isCompleted: targetCompleted) else {
            return
        }

        reloadAll()
        if inspectedItem?.id == id {
            inspectedItem = updated
        }

        pushUndo(.updateItem(before: existing, after: updated))
        let truncated = Self.truncatedBannerTitle(updated.title)
        let message = updated.isCompleted
            ? L10n.t("已完成「\(truncated)」", "Completed \"\(truncated)\"")
            : L10n.t("已重新打开「\(truncated)」", "Reopened \"\(truncated)\"")
        presentUndoBanner(message)

        if let noteId = updated.linkedNoteId,
           let checklistId = updated.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    public func moveItemToColumn(itemId: UUID, columnId: UUID, sortOrder: Int? = nil) {
        let existing = itemInSnapshot(id: itemId)
            ?? (try? repository.fetchItem(id: itemId))
        let previousIsCompleted = existing?.isCompleted

        guard let updated = try? repository.moveItemToColumn(
            itemId: itemId,
            columnId: columnId,
            sortOrder: sortOrder
        ) else {
            return
        }

        reloadAll()
        if inspectedItem?.id == itemId {
            inspectedItem = updated
        }

        if let existing, Self.hasMeaningfulItemChange(existing, updated) {
            pushUndo(.updateItem(before: existing, after: updated))
            if existing.columnId != updated.columnId,
               let colName = column(for: updated)?.localizedDisplayName {
                let truncated = Self.truncatedBannerTitle(updated.title)
                presentUndoBanner(L10n.t("已将「\(truncated)」移至\(colName)", "Moved \"\(truncated)\" to \(colName)"))
            }
        }

        if let previousIsCompleted,
           previousIsCompleted != updated.isCompleted,
           let noteId = updated.linkedNoteId,
           let checklistId = updated.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    public func reorderItems(databaseId: UUID, columnId: UUID, orderedItemIds: [UUID]) {
        var beforeItems: [WorkspaceItem] = []
        beforeItems.reserveCapacity(orderedItemIds.count)
        var previousStates: [UUID: Bool] = [:]
        previousStates.reserveCapacity(orderedItemIds.count)
        for itemId in orderedItemIds {
            if let existing = itemInSnapshot(id: itemId) {
                beforeItems.append(existing)
                previousStates[itemId] = existing.isCompleted
            } else if let fetched = try? repository.fetchItem(id: itemId) {
                beforeItems.append(fetched)
                previousStates[itemId] = fetched.isCompleted
            }
        }

        try? repository.reorderItems(
            databaseId: databaseId,
            columnId: columnId,
            orderedItemIds: orderedItemIds
        )
        reloadAll()

        var afterItems: [WorkspaceItem] = []
        afterItems.reserveCapacity(beforeItems.count)
        var didChangeAny = false
        for before in beforeItems {
            if let updated = itemInSnapshot(id: before.id) {
                afterItems.append(updated)
                if Self.hasMeaningfulItemChange(before, updated) {
                    didChangeAny = true
                }
            }
        }
        if didChangeAny && beforeItems.count == afterItems.count {
            pushUndo(.batchUpdateItems(before: beforeItems, after: afterItems))
        }

        for itemId in orderedItemIds {
            guard let prevCompleted = previousStates[itemId],
                  let updated = itemInSnapshot(id: itemId),
                  prevCompleted != updated.isCompleted,
                  let noteId = updated.linkedNoteId,
                  let checklistId = updated.linkedChecklistItemId else {
                continue
            }
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    /// Reorders items in a flat ungrouped database list by assigning monotonic `sortOrder` values
    /// while preserving each item's existing Kanban stage (`columnId`) and completion state (`isCompleted`).
    public func reorderDatabaseItems(databaseId: UUID, orderedItemIds: [UUID]) {
        guard !orderedItemIds.isEmpty else { return }
        let beforeById = Dictionary(
            uniqueKeysWithValues: allItems
                .filter { $0.databaseId == databaseId }
                .map { ($0.id, $0) }
        )

        try? repository.reorderDatabaseItemsPreservingColumns(
            databaseId: databaseId,
            orderedItemIds: orderedItemIds
        )
        reloadAll()

        var changedBefore: [WorkspaceItem] = []
        var changedAfter: [WorkspaceItem] = []
        for updated in allItems where updated.databaseId == databaseId {
            if let before = beforeById[updated.id],
               Self.hasMeaningfulItemChange(before, updated) {
                changedBefore.append(before)
                changedAfter.append(updated)
            }
        }
        if !changedBefore.isEmpty && changedBefore.count == changedAfter.count {
            pushUndo(.batchUpdateItems(before: changedBefore, after: changedAfter))
        }
    }

    public func reorderItemsFlat(databaseId: UUID, orderedItemIds: [UUID]) {
        reorderDatabaseItems(databaseId: databaseId, orderedItemIds: orderedItemIds)
    }

    public func clearCompletedItems(inDatabase databaseId: UUID? = nil) {
        let targets: [WorkspaceItem]
        if let databaseId {
            targets = (indexedItemsByDatabase[databaseId] ?? []).filter(\.isCompleted)
        } else {
            targets = allItems.filter(\.isCompleted)
        }
        guard !targets.isEmpty else { return }

        let targetIds = Set(targets.map(\.id))
        for item in targets {
            try? repository.deleteItem(id: item.id)
        }

        if let currentInspected = inspectedItem, targetIds.contains(currentInspected.id) {
            inspectedItem = nil
        }
        if let selId = selectedItemId, targetIds.contains(selId) {
            selectedItemId = nil
        }

        reloadAll()
        pushUndo(.clearCompleted(targets))
        let count = targets.count
        presentUndoBanner(L10n.t("已清除 \(count) 项已完成任务", "Cleared \(count) completed item\(count == 1 ? "" : "s")"))
    }

    // MARK: - Undo / Redo Stack Controls

    public func undoLastAction() {
        guard let entry = undoStack.popLast() else { return }
        dismissUndoBanner()

        switch entry {
        case .createItem(let created):
            try? repository.deleteItem(id: created.id)
            if inspectedItem?.id == created.id { inspectedItem = nil }
            if selectedItemId == created.id { selectedItemId = nil }
            reloadAll()

        case .deleteItem(let deleted):
            _ = try? repository.saveItem(deleted)
            reloadAll()

        case .updateItem(let before, let after):
            if let restored = try? repository.saveItem(before) {
                reloadAll()
                if inspectedItem?.id == restored.id {
                    inspectedItem = restored
                }
                if after.isCompleted != restored.isCompleted,
                   let noteId = restored.linkedNoteId,
                   let checklistId = restored.linkedChecklistItemId {
                    onItemCompletionSyncedToNote?(noteId, checklistId, restored.isCompleted)
                }
            }

        case .batchUpdateItems(let beforeItems, let afterItems):
            let afterCompletionById = Dictionary(uniqueKeysWithValues: afterItems.map { ($0.id, $0.isCompleted) })
            var completionCallbacks: [(UUID, UUID, Bool)] = []
            for snapshot in beforeItems {
                if let restored = try? repository.saveItem(snapshot) {
                    if let prevCompleted = afterCompletionById[restored.id],
                       prevCompleted != restored.isCompleted,
                       let noteId = restored.linkedNoteId,
                       let checklistId = restored.linkedChecklistItemId {
                        completionCallbacks.append((noteId, checklistId, restored.isCompleted))
                    }
                }
            }
            reloadAll()
            for (noteId, checklistId, completed) in completionCallbacks {
                onItemCompletionSyncedToNote?(noteId, checklistId, completed)
            }

        case .clearCompleted(let clearedItems):
            for item in clearedItems {
                _ = try? repository.saveItem(item)
            }
            reloadAll()
        }

        redoStack.append(entry)
        if redoStack.count > Self.maxUndoStackDepth {
            redoStack.removeFirst(redoStack.count - Self.maxUndoStackDepth)
        }
        isActiveUndoOwner = true
        syncUndoRedoFlags()
    }

    public func redoLastAction() {
        guard let entry = redoStack.popLast() else { return }
        dismissUndoBanner()

        switch entry {
        case .createItem(let created):
            _ = try? repository.saveItem(created)
            reloadAll()

        case .deleteItem(let deleted):
            try? repository.deleteItem(id: deleted.id)
            if inspectedItem?.id == deleted.id { inspectedItem = nil }
            if selectedItemId == deleted.id { selectedItemId = nil }
            reloadAll()

        case .updateItem(let before, let after):
            if let reapplied = try? repository.saveItem(after) {
                reloadAll()
                if inspectedItem?.id == reapplied.id {
                    inspectedItem = reapplied
                }
                if before.isCompleted != reapplied.isCompleted,
                   let noteId = reapplied.linkedNoteId,
                   let checklistId = reapplied.linkedChecklistItemId {
                    onItemCompletionSyncedToNote?(noteId, checklistId, reapplied.isCompleted)
                }
            }

        case .batchUpdateItems(let beforeItems, let afterItems):
            let beforeCompletionById = Dictionary(uniqueKeysWithValues: beforeItems.map { ($0.id, $0.isCompleted) })
            var completionCallbacks: [(UUID, UUID, Bool)] = []
            for snapshot in afterItems {
                if let reapplied = try? repository.saveItem(snapshot) {
                    if let prevCompleted = beforeCompletionById[reapplied.id],
                       prevCompleted != reapplied.isCompleted,
                       let noteId = reapplied.linkedNoteId,
                       let checklistId = reapplied.linkedChecklistItemId {
                        completionCallbacks.append((noteId, checklistId, reapplied.isCompleted))
                    }
                }
            }
            reloadAll()
            for (noteId, checklistId, completed) in completionCallbacks {
                onItemCompletionSyncedToNote?(noteId, checklistId, completed)
            }

        case .clearCompleted(let clearedItems):
            let ids = Set(clearedItems.map(\.id))
            for item in clearedItems {
                try? repository.deleteItem(id: item.id)
            }
            if let currentInspected = inspectedItem, ids.contains(currentInspected.id) {
                inspectedItem = nil
            }
            if let selId = selectedItemId, ids.contains(selId) {
                selectedItemId = nil
            }
            reloadAll()
        }

        undoStack.append(entry)
        if undoStack.count > Self.maxUndoStackDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoStackDepth)
        }
        isActiveUndoOwner = true
        syncUndoRedoFlags()
    }

    public func dismissUndoBanner() {
        undoBannerDismissTask?.cancel()
        undoBannerDismissTask = nil
        if activeUndoBanner != nil {
            activeUndoBanner = nil
        }
    }

    private func pushUndo(_ entry: UndoActionEntry) {
        undoStack.append(entry)
        if undoStack.count > Self.maxUndoStackDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoStackDepth)
        }
        redoStack.removeAll()
        isActiveUndoOwner = true
        syncUndoRedoFlags()
    }

    private func syncUndoRedoFlags() {
        let nextCanUndo = !undoStack.isEmpty
        let nextCanRedo = !redoStack.isEmpty
        if canUndo != nextCanUndo { canUndo = nextCanUndo }
        if canRedo != nextCanRedo { canRedo = nextCanRedo }
    }

    /// Displays an informational or undoable bottom banner for 3.5 seconds without modifying `undoStack`.
    public func showTransientBanner(message: String, canUndo: Bool = false) {
        undoBannerDismissTask?.cancel()
        let banner = WorkspaceUndoBanner(message: message, canUndo: canUndo)
        activeUndoBanner = banner
        let delayNs = Self.transientBannerAutoDismissNanoseconds
        undoBannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.activeUndoBanner?.id == banner.id else { return }
            self.activeUndoBanner = nil
        }
    }

    public func showTransientBanner(_ message: String) {
        showTransientBanner(message: message, canUndo: false)
    }

    private func presentUndoBanner(_ message: String) {
        undoBannerDismissTask?.cancel()
        let banner = WorkspaceUndoBanner(message: message, canUndo: true)
        activeUndoBanner = banner
        let delayNs = Self.undoBannerAutoDismissNanoseconds
        undoBannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.activeUndoBanner?.id == banner.id else { return }
            self.activeUndoBanner = nil
        }
    }

    // MARK: - Subtask Helpers

    public func addSubtask(itemId: UUID, title: String) {
        let before = itemInSnapshot(id: itemId)
            ?? (try? repository.fetchItem(id: itemId))
        guard let updated = try? repository.addSubtask(itemId: itemId, title: title) else {
            return
        }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) {
            pushUndo(.updateItem(before: before, after: updated))
        }
    }

    public func toggleSubtask(itemId: UUID, subtaskId: UUID) {
        let before = itemInSnapshot(id: itemId)
            ?? (try? repository.fetchItem(id: itemId))
        guard let updated = try? repository.toggleSubtask(itemId: itemId, subtaskId: subtaskId) else {
            return
        }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) {
            pushUndo(.updateItem(before: before, after: updated))
        }
    }

    public func updateSubtaskTitle(itemId: UUID, subtaskId: UUID, title: String) {
        let before = itemInSnapshot(id: itemId)
            ?? (try? repository.fetchItem(id: itemId))
        guard let updated = try? repository.updateSubtaskTitle(
            itemId: itemId,
            subtaskId: subtaskId,
            title: title
        ) else {
            return
        }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) {
            pushUndo(.updateItem(before: before, after: updated))
        }
    }

    public func deleteSubtask(itemId: UUID, subtaskId: UUID) {
        let before = itemInSnapshot(id: itemId)
            ?? (try? repository.fetchItem(id: itemId))
        let deletedSubtaskTitle = before?.subtasks.first(where: { $0.id == subtaskId })?.title
        guard let updated = try? repository.deleteSubtask(itemId: itemId, subtaskId: subtaskId) else {
            return
        }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) {
            pushUndo(.updateItem(before: before, after: updated))
            if let subTitle = deletedSubtaskTitle {
                let truncated = Self.truncatedBannerTitle(subTitle)
                presentUndoBanner(L10n.t("已删除子任务「\(truncated)」", "Deleted subtask \"\(truncated)\""))
            }
        }
    }

    // MARK: - Bi-Directional Note Checklist Sync

    public func syncFromNoteChecklist(noteId: UUID, checklistItemId: UUID, isCompleted: Bool) {
        _ = try? repository.syncChecklistStateFromNote(
            noteId: noteId,
            checklistItemId: checklistItemId,
            isCompleted: isCompleted
        )
        reloadAll()
    }

    // MARK: - Lookup & Inspection Helpers

    public func database(for item: WorkspaceItem) -> WorkspaceDatabase? {
        indexedDatabasesById[item.databaseId]
    }

    public func column(for item: WorkspaceItem) -> KanbanColumn? {
        database(for: item)?.columns.first(where: { $0.id == item.columnId })
    }

    public func openItemDetail(_ item: WorkspaceItem) {
        inspectedItem = itemInSnapshot(id: item.id) ?? item
    }

    // MARK: - Private Filtering, Coercion & Sorting Helpers

    private static func truncatedBannerTitle(_ raw: String, maxLength: Int = 28) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxLength else { return trimmed }
        let prefix = trimmed.prefix(maxLength)
        return "\(prefix)…"
    }

    private static func hasMeaningfulItemChange(_ lhs: WorkspaceItem, _ rhs: WorkspaceItem) -> Bool {
        var normalizedRhs = rhs
        normalizedRhs.updatedAt = lhs.updatedAt
        return lhs != normalizedRhs
    }

    private static func coercedPropertyValue(
        forFilter rawFilter: String,
        schema: DatabasePropertySchema
    ) -> PropertyValue? {
        let trimmed = rawFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        switch schema.type {
        case .text:
            return .text(trimmed)

        case .url:
            return .url(trimmed)

        case .number:
            guard let parsed = Double(trimmed) else { return nil }
            return .number(parsed)

        case .checkbox:
            let lower = trimmed.lowercased()
            if ["yes", "true", "1", "checked", "是", "已勾选"].contains(lower) {
                return .checkbox(true)
            }
            if ["no", "false", "0", "unchecked", "否", "未勾选"].contains(lower) {
                return .checkbox(false)
            }
            return nil

        case .select:
            if let uuid = UUID(uuidString: trimmed),
               schema.options.contains(where: { $0.id == uuid }) {
                return .select(uuid)
            }
            if let option = schema.options.first(where: {
                $0.label.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                    || $0.id.uuidString.caseInsensitiveCompare(trimmed) == .orderedSame
            }) {
                return .select(option.id)
            }
            return nil

        case .multiSelect:
            if let uuid = UUID(uuidString: trimmed),
               schema.options.contains(where: { $0.id == uuid }) {
                return .multiSelect([uuid])
            }
            if let option = schema.options.first(where: {
                $0.label.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                    || $0.id.uuidString.caseInsensitiveCompare(trimmed) == .orderedSame
            }) {
                return .multiSelect([option.id])
            }
            return nil

        case .date:
            let formatter = ISO8601DateFormatter()
            if let parsed = formatter.date(from: trimmed) {
                return .date(parsed)
            }
            return nil
        }
    }

    private func matchesSearchQuery(_ query: String, item: WorkspaceItem, database: WorkspaceDatabase?) -> Bool {
        if item.title.localizedCaseInsensitiveContains(query) { return true }
        if item.notes.localizedCaseInsensitiveContains(query) { return true }
        if item.tags.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
        if item.subtasks.contains(where: { $0.title.localizedCaseInsensitiveContains(query) }) { return true }
        if let db = database {
            if db.title.localizedCaseInsensitiveContains(query) { return true }
            if let col = db.columns.first(where: { $0.id == item.columnId }),
               col.name.localizedCaseInsensitiveContains(query) {
                return true
            }
            for schema in db.properties {
                if let val = item.propertyValues[schema.id],
                   val.displayText(schema: schema).localizedCaseInsensitiveContains(query) {
                    return true
                }
            }
        }
        return false
    }

    private func matchesPropertyFilter(
        item: WorkspaceItem,
        propertyId: UUID,
        filterValue: String,
        schema: DatabasePropertySchema?
    ) -> Bool {
        let normalizedFilter = filterValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedFilter.isEmpty else { return true }

        let value = item.propertyValues[propertyId]

        let isCheckboxProperty: Bool = {
            if schema?.type == .checkbox { return true }
            if case .checkbox = value { return true }
            return false
        }()

        if isCheckboxProperty {
            let checked: Bool
            if case .checkbox(let flag) = value {
                checked = flag
            } else {
                checked = false
            }
            let lower = normalizedFilter.lowercased()
            if ["yes", "true", "1", "checked", "是", "已勾选"].contains(lower) {
                return checked
            }
            if ["no", "false", "0", "unchecked", "否", "未勾选"].contains(lower) {
                return !checked
            }
            return (checked ? "Yes" : "No").localizedCaseInsensitiveCompare(normalizedFilter) == .orderedSame
        }

        guard let value else {
            return false
        }

        switch value {
        case .select(let optionId):
            guard let optionId else { return false }
            if let filterUUID = UUID(uuidString: normalizedFilter) {
                return optionId == filterUUID
            }
            if optionId.uuidString.caseInsensitiveCompare(normalizedFilter) == .orderedSame {
                return true
            }
            guard let option = schema?.options.first(where: { $0.id == optionId }) else {
                return false
            }
            return option.label.localizedCaseInsensitiveCompare(normalizedFilter) == .orderedSame

        case .multiSelect(let optionIds):
            guard !optionIds.isEmpty else { return false }
            if let filterUUID = UUID(uuidString: normalizedFilter) {
                return optionIds.contains(filterUUID)
            }
            if optionIds.contains(where: { $0.uuidString.caseInsensitiveCompare(normalizedFilter) == .orderedSame }) {
                return true
            }
            guard let schema else { return false }
            return optionIds.contains { optId in
                guard let opt = schema.options.first(where: { $0.id == optId }) else { return false }
                return opt.label.localizedCaseInsensitiveCompare(normalizedFilter) == .orderedSame
            }

        case .checkbox(let checked):
            let lower = normalizedFilter.lowercased()
            if ["yes", "true", "1", "checked", "是", "已勾选"].contains(lower) {
                return checked
            }
            if ["no", "false", "0", "unchecked", "否", "未勾选"].contains(lower) {
                return !checked
            }
            return (checked ? "Yes" : "No").localizedCaseInsensitiveCompare(normalizedFilter) == .orderedSame

        case .text, .number, .date, .url:
            return value.displayText(schema: schema).localizedCaseInsensitiveContains(normalizedFilter)
        }
    }

    private func sortItems(
        _ items: [WorkspaceItem],
        by key: WorkspaceSortKey,
        ascending: Bool
    ) -> [WorkspaceItem] {
        items.sorted { lhs, rhs in
            switch key {
            case .manual:
                if lhs.sortOrder != rhs.sortOrder {
                    return ascending ? (lhs.sortOrder < rhs.sortOrder) : (lhs.sortOrder > rhs.sortOrder)
                }
                if lhs.createdAt != rhs.createdAt {
                    return ascending ? (lhs.createdAt < rhs.createdAt) : (lhs.createdAt > rhs.createdAt)
                }
                return lhs.id.uuidString < rhs.id.uuidString

            case .dueDate:
                switch (lhs.dueDate, rhs.dueDate) {
                case (let l?, let r?) where l != r:
                    return ascending ? (l < r) : (l > r)
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                    if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                    if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                    return lhs.id.uuidString < rhs.id.uuidString
                }

            case .priority:
                if lhs.priority != rhs.priority {
                    return ascending ? (lhs.priority < rhs.priority) : (lhs.priority > rhs.priority)
                }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString

            case .title:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame {
                    return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
                }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString

            case .createdAt:
                if lhs.createdAt != rhs.createdAt {
                    return ascending ? (lhs.createdAt < rhs.createdAt) : (lhs.createdAt > rhs.createdAt)
                }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }
    }
}
