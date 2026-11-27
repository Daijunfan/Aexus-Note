import Foundation

/// Supported visual presentations for a `WorkspaceDatabase`.
public enum DatabaseViewType: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case list
    case board
    case table
    case calendar
    case gallery

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .list: return "List"
        case .board: return "Board"
        case .table: return "Table"
        case .calendar: return "Calendar"
        case .gallery: return "Gallery"
        }
    }

    public var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .board: return "rectangle.split.3x1"
        case .table: return "tablecells"
        case .calendar: return "calendar"
        case .gallery: return "square.grid.2x2"
        }
    }

    public var iconName: String {
        systemImage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == "reminders" {
            self = .list
        } else if let parsed = DatabaseViewType(rawValue: raw) {
            self = parsed
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown DatabaseViewType raw value: \(raw)"
            )
        }
    }

    public static func fromStorageString(_ raw: String) -> DatabaseViewType {
        if raw == "reminders" {
            return .list
        }
        return DatabaseViewType(rawValue: raw) ?? .board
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
    public var isDefaultNewItemStage: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case colorHex
        case sortOrder
        case wipLimit
        case isCompletedStage
        case isDefaultNewItemStage
    }

    public init(
        id: UUID = UUID(),
        name: String,
        colorHex: String = "#8E8E93",
        sortOrder: Int = 0,
        wipLimit: Int? = nil,
        isCompletedStage: Bool = false,
        isDefaultNewItemStage: Bool = false
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.wipLimit = wipLimit
        self.isCompletedStage = isCompletedStage
        self.isDefaultNewItemStage = isDefaultNewItemStage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#8E8E93"
        self.sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        self.wipLimit = try container.decodeIfPresent(Int.self, forKey: .wipLimit)
        self.isCompletedStage = try container.decodeIfPresent(Bool.self, forKey: .isCompletedStage) ?? false
        self.isDefaultNewItemStage = try container.decodeIfPresent(Bool.self, forKey: .isDefaultNewItemStage) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(colorHex, forKey: .colorHex)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encodeIfPresent(wipLimit, forKey: .wipLimit)
        try container.encode(isCompletedStage, forKey: .isCompletedStage)
        try container.encode(isDefaultNewItemStage, forKey: .isDefaultNewItemStage)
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
            return date.formatted(.iso8601)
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

/// Multi-view workspace database backing Lists, Kanban Boards, Tables, Calendars, and Galleries.
public struct WorkspaceDatabase: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var icon: String
    public var colorHex: String
    public var folderId: UUID?
    public var columns: [KanbanColumn]
    public var properties: [DatabasePropertySchema]
    public var views: [DatabaseViewConfig]
    public var defaultViewType: DatabaseViewType
    public var createdAt: Date
    public var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case icon
        case colorHex
        case folderId
        case columns
        case properties
        case views
        case defaultViewType
        case createdAt
        case updatedAt
    }

    public init(
        id: UUID = UUID(),
        title: String,
        icon: String = "rectangle.split.3x1",
        colorHex: String = "#007AFF",
        folderId: UUID? = nil,
        columns: [KanbanColumn] = WorkspaceDatabase.defaultColumns(),
        properties: [DatabasePropertySchema] = [],
        views: [DatabaseViewConfig] = WorkspaceDatabase.defaultViews(),
        defaultViewType: DatabaseViewType = .board,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.colorHex = colorHex
        self.folderId = folderId
        self.columns = columns
        self.properties = properties
        self.views = views
        self.defaultViewType = defaultViewType
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? "rectangle.split.3x1"
        self.colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#007AFF"
        self.folderId = try container.decodeIfPresent(UUID.self, forKey: .folderId)
        self.columns = try container.decodeIfPresent([KanbanColumn].self, forKey: .columns) ?? Self.defaultColumns()
        self.properties = try container.decodeIfPresent([DatabasePropertySchema].self, forKey: .properties) ?? []
        self.views = try container.decodeIfPresent([DatabaseViewConfig].self, forKey: .views) ?? Self.defaultViews()
        self.defaultViewType = try container.decodeIfPresent(DatabaseViewType.self, forKey: .defaultViewType) ?? .board
        self.createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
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

    /// Explicit column marked `isDefaultNewItemStage == true`, preferring non-completed stages.
    public var explicitDefaultNewItemColumn: KanbanColumn? {
        let ordered = sortedColumns
        return ordered.first(where: { $0.isDefaultNewItemStage && !$0.isCompletedStage })
            ?? ordered.first(where: \.isDefaultNewItemStage)
    }

    /// Default column for newly created uncompleted items (`isDefaultNewItemStage` -> `firstOpenColumn` -> first column).
    public var defaultNewItemColumn: KanbanColumn? {
        explicitDefaultNewItemColumn ?? firstOpenColumn ?? sortedColumns.first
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
            DatabaseViewConfig(name: "Board", type: .board),
            DatabaseViewConfig(name: "Table", type: .table),
            DatabaseViewConfig(name: "List", type: .list),
            DatabaseViewConfig(name: "Calendar", type: .calendar),
            DatabaseViewConfig(name: "Gallery", type: .gallery)
        ]
    }
}

/// Unified task, card, or database row inside a `WorkspaceDatabase`.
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
