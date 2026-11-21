import Combine
import Foundation
import SwiftUI
import AexusCore

// MARK: - Selection & Sort Modes

/// Active selection state inside `WorkspaceStore`: either a cross-database Smart List or a specific `WorkspaceDatabase`.
public enum WorkspaceSelectionMode: Hashable, Sendable {
    case smartList(ReminderSmartList)
    case database(UUID)
}

/// Sorting criterion for database views (`Reminders`, `Table`, `Gallery`, etc.).
public enum WorkspaceSortKey: String, CaseIterable, Identifiable, Hashable, Sendable {
    case manual
    case dueDate
    case priority
    case title
    case createdAt

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .manual: return "Manual"
        case .dueDate: return "Due Date"
        case .priority: return "Priority"
        case .title: return "Title"
        case .createdAt: return "Date Created"
        }
    }
}

// MARK: - Internal Light Paper & Color Helpers

extension Color {
    /// Parses `#RGB`, `#RRGGBB`, or `#RRGGBBAA` hex strings into a SwiftUI `Color`,
    /// safely falling back to Apple Blue (`#007AFF`) for invalid inputs.
    internal init(wsHex: String) {
        let trimmed = wsHex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))

        if let value = UInt64(trimmed, radix: 16) {
            switch trimmed.count {
            case 3:
                let r = Double((value >> 8) & 0xF) / 15.0
                let g = Double((value >> 4) & 0xF) / 15.0
                let b = Double(value & 0xF) / 15.0
                self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
                return
            case 6:
                let r = Double((value >> 16) & 0xFF) / 255.0
                let g = Double((value >> 8) & 0xFF) / 255.0
                let b = Double(value & 0xFF) / 255.0
                self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
                return
            case 8:
                let r = Double((value >> 24) & 0xFF) / 255.0
                let g = Double((value >> 16) & 0xFF) / 255.0
                let b = Double((value >> 8) & 0xFF) / 255.0
                let a = Double(value & 0xFF) / 255.0
                self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
                return
            default:
                break
            }
        }

        // Safe fallback to Apple Blue (#007AFF)
        self.init(.sRGB, red: 0.0, green: 0.478, blue: 1.0, opacity: 1.0)
    }
}

/// Internal Light Paper / Dark Mode surface palette scoped to `AexusWorkspace`.
internal enum WorkspaceSurfacePalette {
    static func canvas(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(wsHex: "#1E1E1E") : Color(wsHex: "#FFFFFF")
    }

    static func card(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(wsHex: "#262626") : Color(wsHex: "#FDFDFB")
    }

    static func panel(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(wsHex: "#232325") : Color(wsHex: "#F9F8F5")
    }

    static func column(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(wsHex: "#222224") : Color(wsHex: "#F7F6F2")
    }

    static func chipFill(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
    }

    static func hover(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035)
    }

    static func border(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    static func hairline(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    static func cardShadow(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.045)
    }

    static let stageColorSwatches: [(name: String, hex: String)] = [
        ("Graphite", "#8E8E93"),
        ("Ocean Blue", "#007AFF"),
        ("Amber", "#FF9500"),
        ("Royal Purple", "#AF52DE"),
        ("Forest Green", "#34C759"),
        ("Coral Red", "#FF3B30"),
        ("Rose Pink", "#FF2D55"),
        ("Teal Mint", "#00C7BE"),
        ("Indigo", "#5856D6"),
        ("Apple Gold", "#E5A900")
    ]
}

/// Shared date formatting helpers for workspace views (cached formatters, MainActor-isolated).
@MainActor
internal enum WorkspaceDateFormatting {
    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let shortDateYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    static func formattedDueDate(
        _ date: Date,
        hasTime: Bool,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let dayLabel: String
        if calendar.isDateInToday(date) {
            dayLabel = "Today"
        } else if calendar.isDateInTomorrow(date) {
            dayLabel = "Tomorrow"
        } else if calendar.isDateInYesterday(date) {
            dayLabel = "Yesterday"
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: referenceDate) {
            dayLabel = shortDateFormatter.string(from: date)
        } else {
            dayLabel = shortDateYearFormatter.string(from: date)
        }

        if hasTime {
            return "\(dayLabel), \(timeFormatter.string(from: date))"
        }
        return dayLabel
    }
}

// MARK: - WorkspaceStore

/// Central `@MainActor` observable store driving unified Reminders, Kanban Boards,
/// Multi-View Databases, Smart Lists, and bi-directional Note Checklist synchronization.
@MainActor
public final class WorkspaceStore: ObservableObject {
    public let repository: WorkspaceRepository

    @Published public private(set) var databases: [WorkspaceDatabase] = []
    @Published public private(set) var allItems: [WorkspaceItem] = []
    @Published public private(set) var smartListCounts: [ReminderSmartList: Int] = [:]

    @Published public var selectionMode: WorkspaceSelectionMode = .smartList(.today)
    @Published public var activeViewType: DatabaseViewType = .reminders
    @Published public var filterQuery: String = ""
    @Published public var showCompletedItems: Bool = true
    @Published public var selectedFilterPropertyId: UUID? = nil
    @Published public var selectedFilterValue: String? = nil
    @Published public var sortKey: WorkspaceSortKey = .manual
    @Published public var sortAscending: Bool = true
    @Published public var inspectedItem: WorkspaceItem? = nil

    /// Invoked whenever a linked workspace item's completion state flips (`noteId`, `checklistItemId`, `isCompleted`).
    public var onItemCompletionSyncedToNote: ((UUID, UUID, Bool) -> Void)?

    /// Invoked when the user clicks a linked note chip to jump directly to that note.
    public var onOpenLinkedNote: ((UUID) -> Void)?

    public init(repository: WorkspaceRepository) {
        self.repository = repository
        reloadAll()
    }

    // MARK: - Computed Properties

    public var selectedDatabase: WorkspaceDatabase? {
        guard case .database(let id) = selectionMode else { return nil }
        return databases.first(where: { $0.id == id })
    }

    public var systemRemindersDatabase: WorkspaceDatabase? {
        databases.first(where: \.isSystemRemindersList)
    }

    public var isShowingSmartList: Bool {
        if case .smartList = selectionMode {
            return true
        }
        return false
    }

    public var currentSmartList: ReminderSmartList? {
        guard case .smartList(let list) = selectionMode else { return nil }
        return list
    }

    // MARK: - Loading & Selection

    public func reloadAll() {
        let fetchedDatabases = (try? repository.fetchDatabases()) ?? []
        let fetchedItems = (try? repository.fetchAllItems()) ?? []
        let computedCounts = Self.computeSmartListCounts(from: fetchedItems)

        if databases != fetchedDatabases {
            databases = fetchedDatabases
        }
        if allItems != fetchedItems {
            allItems = fetchedItems
        }
        if smartListCounts != computedCounts {
            smartListCounts = computedCounts
        }

        if case .database(let selectedId) = selectionMode,
           !fetchedDatabases.contains(where: { $0.id == selectedId }) {
            selectionMode = .smartList(.today)
            activeViewType = .reminders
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
    }

    public func selectSmartList(_ list: ReminderSmartList) {
        selectionMode = .smartList(list)
        activeViewType = .reminders
    }

    public func selectDatabase(_ databaseId: UUID, viewType: DatabaseViewType? = nil) {
        selectionMode = .database(databaseId)
        let targetDb = databases.first(where: { $0.id == databaseId })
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
        var result = allItems.filter { $0.databaseId == databaseId }
        let db = databases.first(where: { $0.id == databaseId })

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

    public func items(forSmartList smartList: ReminderSmartList) -> [WorkspaceItem] {
        let referenceDate = Date()
        let calendar = Calendar.current
        var filtered = allItems.filter {
            Self.matchesSmartList($0, smartList: smartList, referenceDate: referenceDate, calendar: calendar)
        }

        let trimmedQuery = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            let dbMap = Dictionary(uniqueKeysWithValues: databases.map { ($0.id, $0) })
            filtered = filtered.filter { item in
                matchesSearchQuery(trimmedQuery, item: item, database: dbMap[item.databaseId])
            }
        }

        return Self.sortSmartListItems(filtered, for: smartList)
    }

    public func visibleItemsForActiveDatabase() -> [WorkspaceItem] {
        switch selectionMode {
        case .smartList(let list):
            return items(forSmartList: list)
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
        defaultView: DatabaseViewType = .board
    ) -> WorkspaceDatabase? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? "Untitled Database" : trimmed
        let newDatabase = WorkspaceDatabase(
            title: resolvedTitle,
            icon: icon,
            colorHex: colorHex,
            columns: WorkspaceDatabase.defaultColumns(),
            properties: [],
            views: WorkspaceDatabase.defaultViews(),
            defaultViewType: defaultView,
            isSystemRemindersList: false
        )

        guard let saved = try? repository.saveDatabase(newDatabase) else {
            return nil
        }
        reloadAll()
        return saved
    }

    public func updateDatabase(_ database: WorkspaceDatabase) {
        _ = try? repository.saveDatabase(database)
        reloadAll()
    }

    public func deleteDatabase(id: UUID) {
        try? repository.deleteDatabase(id: id)
        reloadAll()
    }

    // MARK: - Column CRUD

    public func addColumn(
        databaseId: UUID,
        name: String,
        colorHex: String = "#007AFF",
        wipLimit: Int? = nil,
        isCompletedStage: Bool = false
    ) {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? "New Column" : trimmed
        let nextOrder = (db.columns.map(\.sortOrder).max() ?? -1) + 1
        let normalizedWip = wipLimit.flatMap { $0 > 0 ? $0 : nil }

        var updatedColumns = db.columns
        updatedColumns.append(
            KanbanColumn(
                name: resolvedName,
                colorHex: colorHex,
                sortOrder: nextOrder,
                wipLimit: normalizedWip,
                isCompletedStage: isCompletedStage
            )
        )

        _ = try? repository.updateColumns(databaseId: databaseId, columns: updatedColumns)
        reloadAll()
    }

    public func updateColumn(databaseId: UUID, column: KanbanColumn) {
        guard let db = databases.first(where: { $0.id == databaseId })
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
        guard let db = databases.first(where: { $0.id == databaseId })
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

        guard let fallbackColumn = remaining.first(where: { !$0.isCompletedStage }) ?? remaining.first else {
            return
        }

        // Reassign any items residing in the deleted column before removing it so no cards are orphaned.
        let orphanedItems = allItems.filter { $0.databaseId == databaseId && $0.columnId == columnId }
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
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? type.displayName : trimmed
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
        guard let db = databases.first(where: { $0.id == databaseId })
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
        guard let db = databases.first(where: { $0.id == databaseId })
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

    // MARK: - Item CRUD & Completion Sync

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
        linkedChecklistItemId: UUID? = nil
    ) -> WorkspaceItem? {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return nil
        }

        let targetColumn = columnId.flatMap { cid in db.columns.first(where: { $0.id == cid }) }
            ?? db.firstOpenColumn
            ?? db.sortedColumns.first

        guard let resolvedColumn = targetColumn else {
            return nil
        }

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? "Untitled Task" : trimmed
        let nextOrder = (allItems
            .filter { $0.databaseId == databaseId && $0.columnId == resolvedColumn.id }
            .map(\.sortOrder)
            .max() ?? -1) + 1
        let now = Date()

        let item = WorkspaceItem(
            databaseId: databaseId,
            title: resolvedTitle,
            columnId: resolvedColumn.id,
            sortOrder: nextOrder,
            isCompleted: resolvedColumn.isCompletedStage,
            completedAt: resolvedColumn.isCompletedStage ? now : nil,
            dueDate: dueDate,
            hasTime: hasTime,
            priority: priority,
            isFlagged: isFlagged,
            linkedNoteId: linkedNoteId,
            linkedChecklistItemId: linkedChecklistItemId,
            createdAt: now,
            updatedAt: now
        )

        guard let saved = try? repository.saveItem(item) else {
            return nil
        }
        reloadAll()
        return saved
    }

    public func saveItem(_ item: WorkspaceItem) {
        let previousIsCompleted = allItems.first(where: { $0.id == item.id })?.isCompleted
        guard let saved = try? repository.saveItem(item) else {
            return
        }
        applySavedItem(saved)

        if let previousIsCompleted,
           previousIsCompleted != saved.isCompleted,
           let noteId = saved.linkedNoteId,
           let checklistId = saved.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, saved.isCompleted)
        }
    }

    private func applySavedItem(_ saved: WorkspaceItem) {
        if let index = allItems.firstIndex(where: { $0.id == saved.id }) {
            if allItems[index] != saved {
                allItems[index] = saved
            }
        } else {
            allItems.append(saved)
        }

        let computedCounts = Self.computeSmartListCounts(from: allItems)
        if smartListCounts != computedCounts {
            smartListCounts = computedCounts
        }

        if inspectedItem?.id == saved.id, inspectedItem != saved {
            inspectedItem = saved
        }
    }

    public func deleteItem(id: UUID) {
        try? repository.deleteItem(id: id)
        if inspectedItem?.id == id {
            inspectedItem = nil
        }
        reloadAll()
    }

    public func toggleItemCompleted(id: UUID) {
        guard let existing = allItems.first(where: { $0.id == id })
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

        if let noteId = updated.linkedNoteId,
           let checklistId = updated.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    public func moveItemToColumn(itemId: UUID, columnId: UUID, sortOrder: Int? = nil) {
        let previousIsCompleted = allItems.first(where: { $0.id == itemId })?.isCompleted
            ?? (try? repository.fetchItem(id: itemId))?.isCompleted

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

        if let previousIsCompleted,
           previousIsCompleted != updated.isCompleted,
           let noteId = updated.linkedNoteId,
           let checklistId = updated.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    public func reorderItems(databaseId: UUID, columnId: UUID, orderedItemIds: [UUID]) {
        var previousStates: [UUID: Bool] = [:]
        previousStates.reserveCapacity(orderedItemIds.count)
        for itemId in orderedItemIds {
            if let existing = allItems.first(where: { $0.id == itemId }) {
                previousStates[itemId] = existing.isCompleted
            } else if let fetched = try? repository.fetchItem(id: itemId) {
                previousStates[itemId] = fetched.isCompleted
            }
        }

        try? repository.reorderItems(
            databaseId: databaseId,
            columnId: columnId,
            orderedItemIds: orderedItemIds
        )
        reloadAll()

        for itemId in orderedItemIds {
            guard let prevCompleted = previousStates[itemId],
                  let updated = allItems.first(where: { $0.id == itemId }),
                  prevCompleted != updated.isCompleted,
                  let noteId = updated.linkedNoteId,
                  let checklistId = updated.linkedChecklistItemId else {
                continue
            }
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    // MARK: - Subtask Helpers

    public func addSubtask(itemId: UUID, title: String) {
        _ = try? repository.addSubtask(itemId: itemId, title: title)
        reloadAll()
    }

    public func toggleSubtask(itemId: UUID, subtaskId: UUID) {
        _ = try? repository.toggleSubtask(itemId: itemId, subtaskId: subtaskId)
        reloadAll()
    }

    public func deleteSubtask(itemId: UUID, subtaskId: UUID) {
        _ = try? repository.deleteSubtask(itemId: itemId, subtaskId: subtaskId)
        reloadAll()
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

    /// Lazily ensures an empty system Reminders database exists when the user adds their first reminder
    /// or sends a note checklist item to Reminders on a clean-slate workspace.
    @discardableResult
    public func ensureDefaultRemindersDatabase() -> WorkspaceDatabase? {
        if let existing = systemRemindersDatabase ?? databases.first {
            return existing
        }
        let todoCol = KanbanColumn(name: "To Do", colorHex: "#007AFF", sortOrder: 0, isCompletedStage: false)
        let doingCol = KanbanColumn(name: "In Progress", colorHex: "#FF9500", sortOrder: 1, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", colorHex: "#34C759", sortOrder: 2, isCompletedStage: true)
        let remindersDB = WorkspaceDatabase(
            title: "Reminders",
            icon: "checklist",
            colorHex: "#007AFF",
            columns: [todoCol, doingCol, doneCol],
            properties: [],
            views: WorkspaceDatabase.defaultViews(),
            defaultViewType: .reminders,
            isSystemRemindersList: true
        )
        do {
            try repository.saveDatabase(remindersDB)
            reloadAll()
            return databases.first(where: { $0.id == remindersDB.id }) ?? remindersDB
        } catch {
            return nil
        }
    }

    @discardableResult
    public func sendNoteChecklistToReminders(
        noteId: UUID,
        checklistItemId: UUID,
        title: String,
        isCompleted: Bool,
        targetDatabaseId: UUID? = nil
    ) -> WorkspaceItem? {
        guard let resolvedDatabaseId = targetDatabaseId
                ?? systemRemindersDatabase?.id
                ?? databases.first?.id
                ?? ensureDefaultRemindersDatabase()?.id else {
            return nil
        }

        let item = try? repository.createOrLinkItemFromChecklist(
            databaseId: resolvedDatabaseId,
            checklistItemId: checklistItemId,
            noteId: noteId,
            title: title,
            isCompleted: isCompleted
        )
        reloadAll()
        return item
    }

    // MARK: - Lookup & Inspection Helpers

    public func database(for item: WorkspaceItem) -> WorkspaceDatabase? {
        databases.first(where: { $0.id == item.databaseId })
    }

    public func column(for item: WorkspaceItem) -> KanbanColumn? {
        database(for: item)?.columns.first(where: { $0.id == item.columnId })
    }

    public func openItemDetail(_ item: WorkspaceItem) {
        inspectedItem = allItems.first(where: { $0.id == item.id }) ?? item
    }

    // MARK: - Private Filtering & Sorting Helpers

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
            if ["yes", "true", "1", "checked"].contains(lower) {
                return checked
            }
            if ["no", "false", "0", "unchecked"].contains(lower) {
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
            if ["yes", "true", "1", "checked"].contains(lower) {
                return checked
            }
            if ["no", "false", "0", "unchecked"].contains(lower) {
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

    private static func computeSmartListCounts(
        from items: [WorkspaceItem],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [ReminderSmartList: Int] {
        var counts: [ReminderSmartList: Int] = [:]
        for list in ReminderSmartList.allCases {
            counts[list] = items.reduce(into: 0) { partial, item in
                if matchesSmartList(item, smartList: list, referenceDate: referenceDate, calendar: calendar) {
                    partial += 1
                }
            }
        }
        return counts
    }

    private static func matchesSmartList(
        _ item: WorkspaceItem,
        smartList: ReminderSmartList,
        referenceDate: Date,
        calendar: Calendar
    ) -> Bool {
        switch smartList {
        case .today:
            guard !item.isCompleted, let dueDate = item.dueDate else { return false }
            let startOfToday = calendar.startOfDay(for: referenceDate)
            let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday)
                ?? startOfToday.addingTimeInterval(86_400)
            return dueDate < startOfTomorrow
        case .scheduled:
            return !item.isCompleted && item.dueDate != nil
        case .flagged:
            return !item.isCompleted && item.isFlagged
        case .all:
            return !item.isCompleted
        case .completed:
            return item.isCompleted
        }
    }

    private static func sortSmartListItems(
        _ items: [WorkspaceItem],
        for smartList: ReminderSmartList
    ) -> [WorkspaceItem] {
        switch smartList {
        case .completed:
            return items.sorted { lhs, rhs in
                let lDate = lhs.completedAt ?? lhs.updatedAt
                let rDate = rhs.completedAt ?? rhs.updatedAt
                if lDate != rDate { return lDate > rDate }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        case .today, .scheduled:
            return items.sorted { lhs, rhs in
                switch (lhs.dueDate, rhs.dueDate) {
                case (let l?, let r?) where l != r:
                    return l < r
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                    return lhs.sortOrder < rhs.sortOrder
                }
            }
        case .flagged, .all:
            return items.sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                switch (lhs.dueDate, rhs.dueDate) {
                case (let l?, let r?) where l != r:
                    return l < r
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.sortOrder < rhs.sortOrder
                }
            }
        }
    }
}
