import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

/// Priority level for a task or reminder item.
public enum TaskPriority: Int, Codable, CaseIterable, Hashable, Sendable, Comparable {
    case none = 0
    case low = 1
    case medium = 2
    case high = 3

    public static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }

    /// Compact exclamation-mark badge matching Apple Reminders styling.
    public var badgeText: String {
        switch self {
        case .none: return ""
        case .low: return "!"
        case .medium: return "!!"
        case .high: return "!!!"
        }
    }

    public var symbolName: String {
        switch self {
        case .none: return "minus"
        case .low: return "exclamationmark"
        case .medium: return "exclamationmark.2"
        case .high: return "exclamationmark.3"
        }
    }

    public var colorHex: String {
        switch self {
        case .none: return "#8E8E93"
        case .low: return "#007AFF"
        case .medium: return "#FF9500"
        case .high: return "#FF3B30"
        }
    }

    public var rgbComponents: (red: Double, green: Double, blue: Double) {
        switch self {
        case .none: return (0.557, 0.557, 0.576)
        case .low: return (0.0, 0.478, 1.0)
        case .medium: return (1.0, 0.584, 0.0)
        case .high: return (1.0, 0.231, 0.188)
        }
    }

    #if canImport(SwiftUI)
    public var swiftUIColor: Color {
        let c = rgbComponents
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1.0)
    }
    #endif
}

/// Built-in Apple Reminders-style smart list filters across all workspace databases.
public enum ReminderSmartList: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case today
    case scheduled
    case flagged
    case all
    case completed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .today: return "Today"
        case .scheduled: return "Scheduled"
        case .flagged: return "Flagged"
        case .all: return "All"
        case .completed: return "Completed"
        }
    }

    public var iconName: String {
        switch self {
        case .today: return "calendar"
        case .scheduled: return "calendar.badge.clock"
        case .flagged: return "flag.fill"
        case .all: return "tray.fill"
        case .completed: return "checkmark.circle.fill"
        }
    }

    public var colorHex: String {
        switch self {
        case .today: return "#007AFF"
        case .scheduled: return "#FF3B30"
        case .flagged: return "#FF9500"
        case .all: return "#5856D6"
        case .completed: return "#34C759"
        }
    }
}

/// Supported visual presentations for a `WorkspaceDatabase`.
public enum DatabaseViewType: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case reminders
    case board
    case table
    case calendar
    case gallery

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .reminders: return "Reminders"
        case .board: return "Board"
        case .table: return "Table"
        case .calendar: return "Calendar"
        case .gallery: return "Gallery"
        }
    }

    public var iconName: String {
        switch self {
        case .reminders: return "checklist"
        case .board: return "rectangle.split.3x1"
        case .table: return "tablecells"
        case .calendar: return "calendar"
        case .gallery: return "square.grid.2x2"
        }
    }
}

/// Kanban column / workflow stage within a `WorkspaceDatabase`.
public struct KanbanColumn: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var colorHex: String
    public var sortOrder: Int
    public var wipLimit: Int?
    public var isCompletedStage: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = "#8E8E93",
        sortOrder: Int = 0,
        wipLimit: Int? = nil,
        isCompletedStage: Bool = false
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.wipLimit = wipLimit
        self.isCompletedStage = isCompletedStage
    }
}

/// Custom database property field types (Notion-style typed columns).
public enum PropertyType: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case text
    case number
    case select
    case multiSelect
    case date
    case checkbox
    case url

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .text: return "Text"
        case .number: return "Number"
        case .select: return "Select"
        case .multiSelect: return "Multi-Select"
        case .date: return "Date"
        case .checkbox: return "Checkbox"
        case .url: return "URL"
        }
    }

    public var iconName: String {
        switch self {
        case .text: return "text.alignleft"
        case .number: return "number"
        case .select: return "chevron.down.circle"
        case .multiSelect: return "tag"
        case .date: return "calendar"
        case .checkbox: return "checkmark.square"
        case .url: return "link"
        }
    }
}

/// Selectable option pill for `.select` and `.multiSelect` properties.
public struct PropertyOption: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var label: String
    public var colorHex: String

    public init(
        id: UUID = UUID(),
        label: String,
        colorHex: String = "#007AFF"
    ) {
        self.id = id
        self.label = label
        self.colorHex = colorHex
    }
}

/// Schema definition for a user-defined property column on a `WorkspaceDatabase`.
public struct DatabasePropertySchema: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var type: PropertyType
    public var options: [PropertyOption]
    public var isVisibleInTable: Bool
    public var isVisibleInCard: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        type: PropertyType,
        options: [PropertyOption] = [],
        isVisibleInTable: Bool = true,
        isVisibleInCard: Bool = false
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.options = options
        self.isVisibleInTable = isVisibleInTable
        self.isVisibleInCard = isVisibleInCard
    }
}

/// Typed value stored per custom property on a `WorkspaceItem`.
public enum PropertyValue: Codable, Hashable, Sendable {
    case text(String)
    case number(Double)
    case select(UUID?)
    case multiSelect([UUID])
    case date(Date?)
    case checkbox(Bool)
    case url(String)

    public var propertyType: PropertyType {
        switch self {
        case .text: return .text
        case .number: return .number
        case .select: return .select
        case .multiSelect: return .multiSelect
        case .date: return .date
        case .checkbox: return .checkbox
        case .url: return .url
        }
    }

    /// Plain-text representation useful for sorting, filtering, and search previews.
    public func displayText(schema: DatabasePropertySchema? = nil) -> String {
        switch self {
        case .text(let value):
            return value
        case .number(let value):
            if value.rounded() == value {
                return String(Int(value))
            }
            return String(value)
        case .select(let optionId):
            guard let optionId else { return "" }
            return schema?.options.first(where: { $0.id == optionId })?.label ?? optionId.uuidString
        case .multiSelect(let optionIds):
            let labels = optionIds.map { optId in
                schema?.options.first(where: { $0.id == optId })?.label ?? optId.uuidString
            }
            return labels.joined(separator: ", ")
        case .date(let date):
            guard let date else { return "" }
            return ISO8601DateFormatter().string(from: date)
        case .checkbox(let checked):
            return checked ? "Yes" : "No"
        case .url(let value):
            return value
        }
    }
}

/// Saved view tab configuration for a `WorkspaceDatabase`.
public struct DatabaseViewConfig: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var type: DatabaseViewType
    public var filterPropertyId: UUID?
    public var filterValue: String?
    public var sortKey: String?
    public var sortAscending: Bool
    public var showCompleted: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        type: DatabaseViewType,
        filterPropertyId: UUID? = nil,
        filterValue: String? = nil,
        sortKey: String? = nil,
        sortAscending: Bool = true,
        showCompleted: Bool = true
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.filterPropertyId = filterPropertyId
        self.filterValue = filterValue
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.showCompleted = showCompleted
    }
}

/// Sub-item checklist entry inside a `WorkspaceItem`.
public struct TaskSubtask: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var isCompleted: Bool
    public var sortOrder: Int

    public init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.sortOrder = sortOrder
    }
}

/// Multi-view workspace database backing Reminders, Kanban Boards, Tables, Calendars, and Galleries.
public struct WorkspaceDatabase: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var icon: String
    public var colorHex: String
    public var columns: [KanbanColumn]
    public var properties: [DatabasePropertySchema]
    public var views: [DatabaseViewConfig]
    public var defaultViewType: DatabaseViewType
    public var isSystemRemindersList: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        icon: String = "checklist",
        colorHex: String = "#007AFF",
        columns: [KanbanColumn] = WorkspaceDatabase.defaultColumns(),
        properties: [DatabasePropertySchema] = [],
        views: [DatabaseViewConfig] = WorkspaceDatabase.defaultViews(),
        defaultViewType: DatabaseViewType = .board,
        isSystemRemindersList: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.colorHex = colorHex
        self.columns = columns
        self.properties = properties
        self.views = views
        self.defaultViewType = defaultViewType
        self.isSystemRemindersList = isSystemRemindersList
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var sortedColumns: [KanbanColumn] {
        columns.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// First column marked as a completed stage (`isCompletedStage == true`).
    public var completedColumn: KanbanColumn? {
        sortedColumns.first(where: \.isCompletedStage)
    }

    /// First non-completed column ordered by `sortOrder` (falling back to first column if all are completed).
    public var firstOpenColumn: KanbanColumn? {
        let ordered = sortedColumns
        return ordered.first(where: { !$0.isCompletedStage }) ?? ordered.first
    }

    public static func defaultColumns() -> [KanbanColumn] {
        [
            KanbanColumn(name: "To Do", colorHex: "#007AFF", sortOrder: 0, isCompletedStage: false),
            KanbanColumn(name: "In Progress", colorHex: "#FF9500", sortOrder: 1, isCompletedStage: false),
            KanbanColumn(name: "Done", colorHex: "#34C759", sortOrder: 2, isCompletedStage: true)
        ]
    }

    public static func defaultViews() -> [DatabaseViewConfig] {
        [
            DatabaseViewConfig(name: "Reminders", type: .reminders),
            DatabaseViewConfig(name: "Board", type: .board),
            DatabaseViewConfig(name: "Table", type: .table),
            DatabaseViewConfig(name: "Calendar", type: .calendar),
            DatabaseViewConfig(name: "Gallery", type: .gallery)
        ]
    }
}

/// Unified task, reminder, card, or database row inside a `WorkspaceDatabase`.
public struct WorkspaceItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var databaseId: UUID
    public var title: String
    public var notes: String
    public var columnId: UUID
    public var sortOrder: Int
    public var isCompleted: Bool
    public var completedAt: Date?
    public var dueDate: Date?
    public var hasTime: Bool
    public var priority: TaskPriority
    public var isFlagged: Bool
    public var tags: [String]
    public var coverColorHex: String?
    public var subtasks: [TaskSubtask]
    public var propertyValues: [UUID: PropertyValue]
    public var linkedNoteId: UUID?
    public var linkedChecklistItemId: UUID?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        databaseId: UUID,
        title: String,
        notes: String = "",
        columnId: UUID,
        sortOrder: Int = 0,
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        dueDate: Date? = nil,
        hasTime: Bool = false,
        priority: TaskPriority = .none,
        isFlagged: Bool = false,
        tags: [String] = [],
        coverColorHex: String? = nil,
        subtasks: [TaskSubtask] = [],
        propertyValues: [UUID: PropertyValue] = [:],
        linkedNoteId: UUID? = nil,
        linkedChecklistItemId: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.databaseId = databaseId
        self.title = title
        self.notes = notes
        self.columnId = columnId
        self.sortOrder = sortOrder
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.dueDate = dueDate
        self.hasTime = hasTime
        self.priority = priority
        self.isFlagged = isFlagged
        self.tags = tags
        self.coverColorHex = coverColorHex
        self.subtasks = subtasks
        self.propertyValues = propertyValues
        self.linkedNoteId = linkedNoteId
        self.linkedChecklistItemId = linkedChecklistItemId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var completedSubtaskCount: Int {
        subtasks.filter(\.isCompleted).count
    }

    public func isOverdue(relativeTo referenceDate: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !isCompleted, let dueDate else { return false }
        if hasTime {
            return dueDate < referenceDate
        }
        return dueDate < calendar.startOfDay(for: referenceDate)
    }
}
