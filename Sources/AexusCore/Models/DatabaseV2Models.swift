import Foundation
import CoreGraphics

// MARK: - 1. Multi-View V2 Presentation Types (6 Views including Timeline)

/// Extended visual presentation modes for `WorkspaceDatabase` in V2 Studio,
/// seamlessly bridging all 5 legacy `DatabaseViewType` cases plus the 6th `.timeline` Gantt view.
public enum DatabaseViewTypeV2: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case list
    case board
    case table
    case calendar
    case gallery
    case timeline

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .list: return "List"
        case .board: return "Board"
        case .table: return "Table"
        case .calendar: return "Calendar"
        case .gallery: return "Gallery"
        case .timeline: return "Timeline"
        }
    }

    public var compactLabel: String {
        switch self {
        case .list: return "List"
        case .board: return "Board"
        case .table: return "Table"
        case .calendar: return "Cal"
        case .gallery: return "Cards"
        case .timeline: return "Gantt"
        }
    }

    public var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .board: return "rectangle.split.3x1"
        case .table: return "tablecells"
        case .calendar: return "calendar"
        case .gallery: return "square.grid.2x2"
        case .timeline: return "chart.bar.xaxis"
        }
    }

    public init(_ legacy: DatabaseViewType) {
        switch legacy {
        case .list: self = .list
        case .board: self = .board
        case .table: self = .table
        case .calendar: self = .calendar
        case .gallery: self = .gallery
        }
    }

    /// Maps back to legacy `DatabaseViewType` when not `.timeline`.
    public var legacyViewType: DatabaseViewType? {
        switch self {
        case .list: return .list
        case .board: return .board
        case .table: return .table
        case .calendar: return .calendar
        case .gallery: return .gallery
        case .timeline: return nil
        }
    }
}

// MARK: - 2. Field Targets, Compound Filters, Multi-Level Sorts & Grouping

/// Logical combinator for compound `FilterGroup` evaluation.
public enum FilterConjunction: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case and
    case or

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .and: return "And"
        case .or: return "Or"
        }
    }
}

/// Rich Notion-grade filter comparison operators across text, numbers, booleans, options, dates, and relations.
public enum DatabaseFilterOperator: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case equals = "is"
    case notEquals = "is_not"
    case contains = "contains"
    case notContains = "not_contains"
    case startsWith = "starts_with"
    case endsWith = "ends_with"
    case isEmpty = "empty"
    case isNotEmpty = "not_empty"
    case greaterThan = "gt"
    case greaterThanOrEqual = "gte"
    case lessThan = "lt"
    case lessThanOrEqual = "lte"
    case before = "before"
    case after = "after"
    case onOrBefore = "on_or_before"
    case onOrAfter = "on_or_after"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .equals: return "is"
        case .notEquals: return "is not"
        case .contains: return "contains"
        case .notContains: return "does not contain"
        case .startsWith: return "starts with"
        case .endsWith: return "ends with"
        case .isEmpty: return "is empty"
        case .isNotEmpty: return "is not empty"
        case .greaterThan: return ">"
        case .greaterThanOrEqual: return "≥"
        case .lessThan: return "<"
        case .lessThanOrEqual: return "≤"
        case .before: return "is before"
        case .after: return "is after"
        case .onOrBefore: return "is on or before"
        case .onOrAfter: return "is on or after"
        }
    }

    public var requiresValueOperand: Bool {
        switch self {
        case .isEmpty, .isNotEmpty:
            return false
        default:
            return true
        }
    }

    public static func supportedOperators(for propertyType: PropertyType?) -> [DatabaseFilterOperator] {
        guard let propertyType else {
            return Self.allCases
        }
        switch propertyType {
        case .text, .url:
            return [.contains, .notContains, .equals, .notEquals, .startsWith, .endsWith, .isEmpty, .isNotEmpty]
        case .number:
            return [.equals, .notEquals, .greaterThan, .greaterThanOrEqual, .lessThan, .lessThanOrEqual, .isEmpty, .isNotEmpty]
        case .select:
            return [.equals, .notEquals, .isEmpty, .isNotEmpty]
        case .multiSelect:
            return [.contains, .notContains, .isEmpty, .isNotEmpty]
        case .date:
            return [.equals, .before, .after, .onOrBefore, .onOrAfter, .isEmpty, .isNotEmpty]
        case .checkbox:
            return [.equals, .notEquals]
        }
    }
}

public typealias FilterOperatorV2 = DatabaseFilterOperator

/// Unified field reference addressing built-in `WorkspaceItem` attributes, custom properties, formulas, relations, or rollups.
public enum FilterFieldTarget: Codable, Hashable, Sendable, Identifiable {
    case title
    case status
    case priority
    case dueDate
    case isCompleted
    case isFlagged
    case tags
    case createdAt
    case updatedAt
    case property(UUID)
    case formula(UUID)
    case relation(UUID)
    case rollup(UUID)

    public var id: String { storageKey }

    public static func customProperty(_ id: UUID) -> FilterFieldTarget {
        .property(id)
    }

    public var storageKey: String {
        switch self {
        case .title: return "builtin:title"
        case .status: return "builtin:status"
        case .priority: return "builtin:priority"
        case .dueDate: return "builtin:dueDate"
        case .isCompleted: return "builtin:isCompleted"
        case .isFlagged: return "builtin:isFlagged"
        case .tags: return "builtin:tags"
        case .createdAt: return "builtin:createdAt"
        case .updatedAt: return "builtin:updatedAt"
        case .property(let id): return "prop:\(id.uuidString)"
        case .formula(let id): return "formula:\(id.uuidString)"
        case .relation(let id): return "relation:\(id.uuidString)"
        case .rollup(let id): return "rollup:\(id.uuidString)"
        }
    }

    public init(storageKey: String) {
        if storageKey == "builtin:title" || storageKey == "title" { self = .title; return }
        if storageKey == "builtin:status" || storageKey == "status" { self = .status; return }
        if storageKey == "builtin:priority" || storageKey == "priority" { self = .priority; return }
        if storageKey == "builtin:dueDate" || storageKey == "dueDate" { self = .dueDate; return }
        if storageKey == "builtin:isCompleted" || storageKey == "isCompleted" { self = .isCompleted; return }
        if storageKey == "builtin:isFlagged" || storageKey == "isFlagged" { self = .isFlagged; return }
        if storageKey == "builtin:tags" || storageKey == "tags" { self = .tags; return }
        if storageKey == "builtin:createdAt" || storageKey == "createdAt" { self = .createdAt; return }
        if storageKey == "builtin:updatedAt" || storageKey == "updatedAt" { self = .updatedAt; return }

        if storageKey.hasPrefix("prop:"), let id = UUID(uuidString: String(storageKey.dropFirst(5))) {
            self = .property(id); return
        }
        if storageKey.hasPrefix("formula:"), let id = UUID(uuidString: String(storageKey.dropFirst(8))) {
            self = .formula(id); return
        }
        if storageKey.hasPrefix("relation:"), let id = UUID(uuidString: String(storageKey.dropFirst(9))) {
            self = .relation(id); return
        }
        if storageKey.hasPrefix("rollup:"), let id = UUID(uuidString: String(storageKey.dropFirst(7))) {
            self = .rollup(id); return
        }
        if let rawUUID = UUID(uuidString: storageKey) {
            self = .property(rawUUID); return
        }
        self = .title
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self.init(storageKey: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageKey)
    }

    public func displayName(in database: WorkspaceDatabase, config: DatabaseAdvancedConfig? = nil) -> String {
        switch self {
        case .title: return "Title"
        case .status: return "Status"
        case .priority: return "Priority"
        case .dueDate: return "Due Date"
        case .isCompleted: return "Completed"
        case .isFlagged: return "Flagged"
        case .tags: return "Tags"
        case .createdAt: return "Created"
        case .updatedAt: return "Updated"
        case .property(let id):
            return database.properties.first(where: { $0.id == id })?.name ?? "Property"
        case .formula(let id):
            return config?.formulas.first(where: { $0.id == id })?.name ?? "Formula"
        case .relation(let id):
            return config?.relations.first(where: { $0.id == id })?.name ?? "Relation"
        case .rollup(let id):
            return config?.rollups.first(where: { $0.id == id })?.name ?? "Rollup"
        }
    }

    public func iconName(in database: WorkspaceDatabase) -> String {
        switch self {
        case .title: return "textformat"
        case .status: return "circle.dashed"
        case .priority: return "exclamationmark.circle"
        case .dueDate: return "calendar"
        case .isCompleted: return "checkmark.circle"
        case .isFlagged: return "flag"
        case .tags: return "tag"
        case .createdAt: return "clock"
        case .updatedAt: return "clock.arrow.circlepath"
        case .property(let id):
            return database.properties.first(where: { $0.id == id })?.type.iconName ?? "square.grid.2x2"
        case .formula:
            return "function"
        case .relation:
            return "arrow.up.right.square"
        case .rollup:
            return "magnifyingglass.circle"
        }
    }
}

/// Atomic predicate inside a `FilterGroup`.
public struct FilterRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var field: FilterFieldTarget
    public var op: DatabaseFilterOperator
    public var value: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        field: FilterFieldTarget,
        op: DatabaseFilterOperator = .contains,
        value: String = "",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.field = field
        self.op = op
        self.value = value
        self.isEnabled = isEnabled
    }

    public init(
        id: UUID = UUID(),
        propertyId: UUID,
        op: DatabaseFilterOperator = .equals,
        value: String = "",
        isEnabled: Bool = true
    ) {
        self.init(id: id, field: .property(propertyId), op: op, value: value, isEnabled: isEnabled)
    }

    /// True when the rule is enabled and has a non-empty operand (or uses `empty` / `not_empty`).
    public var isActive: Bool {
        guard isEnabled else { return false }
        if !op.requiresValueOperand { return true }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Recursive compound filter tree supporting nested `AND` / `OR` subgroups (Notion Advanced Filter parity).
public struct FilterGroup: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var conjunction: FilterConjunction
    public var rules: [FilterRule]
    public var subgroups: [FilterGroup]

    public init(
        id: UUID = UUID(),
        conjunction: FilterConjunction = .and,
        rules: [FilterRule] = [],
        subgroups: [FilterGroup] = []
    ) {
        self.id = id
        self.conjunction = conjunction
        self.rules = rules
        self.subgroups = subgroups
    }

    private enum CodingKeys: String, CodingKey {
        case id, conjunction, rules, subgroups
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.conjunction = try c.decodeIfPresent(FilterConjunction.self, forKey: .conjunction) ?? .and
        self.rules = try c.decodeIfPresent([FilterRule].self, forKey: .rules) ?? []
        self.subgroups = try c.decodeIfPresent([FilterGroup].self, forKey: .subgroups) ?? []
    }

    public var isEmpty: Bool {
        activeRuleCount == 0
    }

    public var activeRuleCount: Int {
        rules.filter(\.isActive).count + subgroups.reduce(0) { $0 + $1.activeRuleCount }
    }
}

/// Single level in a multi-key sort stack.
public struct SortRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var field: FilterFieldTarget
    public var ascending: Bool

    public init(
        id: UUID = UUID(),
        field: FilterFieldTarget,
        ascending: Bool = true
    ) {
        self.id = id
        self.field = field
        self.ascending = ascending
    }

    public init(
        id: UUID = UUID(),
        propertyId: UUID,
        ascending: Bool = true
    ) {
        self.init(id: id, field: .property(propertyId), ascending: ascending)
    }
}

/// Granularity when grouping database items by Date.
public enum DateGroupGranularity: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case relative
    case day
    case week
    case month
    case year

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .relative: return "Relative"
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
        }
    }
}

/// Dimension along which database rows are bucketed in grouped Table, List, Gallery, or Timeline views.
public enum GroupByField: Codable, Hashable, Sendable, Identifiable {
    case none
    case status
    case priority
    case isCompleted
    case dueDate(DateGroupGranularity)
    case tags
    case property(UUID)

    public var id: String { storageKey }

    public var isEnabled: Bool {
        if case .none = self { return false }
        return true
    }

    public var storageKey: String {
        switch self {
        case .none: return "none"
        case .status: return "status"
        case .priority: return "priority"
        case .isCompleted: return "isCompleted"
        case .dueDate(let gran): return "dueDate:\(gran.rawValue)"
        case .tags: return "tags"
        case .property(let id): return "prop:\(id.uuidString)"
        }
    }

    public init(storageKey: String) {
        if storageKey == "none" || storageKey.isEmpty { self = .none; return }
        if storageKey == "status" { self = .status; return }
        if storageKey == "priority" { self = .priority; return }
        if storageKey == "isCompleted" { self = .isCompleted; return }
        if storageKey == "tags" { self = .tags; return }
        if storageKey.hasPrefix("dueDate:") {
            let rawGran = String(storageKey.dropFirst(8))
            self = .dueDate(DateGroupGranularity(rawValue: rawGran) ?? .relative)
            return
        }
        if storageKey == "dueDate" {
            self = .dueDate(.relative)
            return
        }
        if storageKey.hasPrefix("prop:"), let id = UUID(uuidString: String(storageKey.dropFirst(5))) {
            self = .property(id)
            return
        }
        if let id = UUID(uuidString: storageKey) {
            self = .property(id)
            return
        }
        self = .none
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self.init(storageKey: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storageKey)
    }

    public func displayName(in database: WorkspaceDatabase) -> String {
        switch self {
        case .none: return "None"
        case .status: return "Status"
        case .priority: return "Priority"
        case .isCompleted: return "Completion"
        case .dueDate(let g): return "Due Date (\(g.displayName))"
        case .tags: return "Tags"
        case .property(let id):
            return database.properties.first(where: { $0.id == id })?.name ?? "Property"
        }
    }
}

/// Grouping configuration with per-group collapse state and empty-group visibility.
public struct GroupBySpec: Codable, Hashable, Sendable {
    public var field: GroupByField
    public var ascending: Bool
    public var hideEmptyGroups: Bool
    public var collapsedGroupKeys: Set<String>

    public init(
        field: GroupByField = .none,
        ascending: Bool = true,
        hideEmptyGroups: Bool = false,
        collapsedGroupKeys: Set<String> = []
    ) {
        self.field = field
        self.ascending = ascending
        self.hideEmptyGroups = hideEmptyGroups
        self.collapsedGroupKeys = collapsedGroupKeys
    }

    private enum CodingKeys: String, CodingKey {
        case field, ascending, hideEmptyGroups, collapsedGroupKeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.field = try c.decodeIfPresent(GroupByField.self, forKey: .field) ?? .none
        self.ascending = try c.decodeIfPresent(Bool.self, forKey: .ascending) ?? true
        self.hideEmptyGroups = try c.decodeIfPresent(Bool.self, forKey: .hideEmptyGroups) ?? false
        self.collapsedGroupKeys = try c.decodeIfPresent(Set<String>.self, forKey: .collapsedGroupKeys) ?? []
    }
}

/// Materialized group section produced by `DatabaseV2QueryEngine.groupItems(...)`.
public struct DatabaseItemGroup: Identifiable, Equatable, Sendable {
    public var id: String { key }
    public let key: String
    public let title: String
    public let colorHex: String
    public let iconName: String?
    public let items: [WorkspaceItem]
    public let isCollapsed: Bool
    /// Optional stage column when grouped by `.status` for 1-click group item creation.
    public let stageColumnId: UUID?
    /// Optional priority when grouped by `.priority`.
    public let groupPriority: TaskPriority?
    /// Optional property assignment when grouped by `.property(UUID)`.
    public let defaultPropertyAssignment: (propertyId: UUID, value: PropertyValue)?

    public init(
        key: String,
        title: String,
        colorHex: String = "#8E8E93",
        iconName: String? = nil,
        items: [WorkspaceItem],
        isCollapsed: Bool = false,
        stageColumnId: UUID? = nil,
        groupPriority: TaskPriority? = nil,
        defaultPropertyAssignment: (propertyId: UUID, value: PropertyValue)? = nil
    ) {
        self.key = key
        self.title = title
        self.colorHex = colorHex
        self.iconName = iconName
        self.items = items
        self.isCollapsed = isCollapsed
        self.stageColumnId = stageColumnId
        self.groupPriority = groupPriority
        self.defaultPropertyAssignment = defaultPropertyAssignment
    }

    public static func == (lhs: DatabaseItemGroup, rhs: DatabaseItemGroup) -> Bool {
        lhs.key == rhs.key
            && lhs.title == rhs.title
            && lhs.colorHex == rhs.colorHex
            && lhs.iconName == rhs.iconName
            && lhs.items == rhs.items
            && lhs.isCollapsed == rhs.isCollapsed
            && lhs.stageColumnId == rhs.stageColumnId
            && lhs.groupPriority == rhs.groupPriority
    }
}

// MARK: - 3. Column Summary & Rollup Aggregation Specs

/// Notion-style column footer & rollup aggregation functions.
public enum DatabaseSummaryFunction: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case none
    case countAll = "count"
    case countValues = "count_values"
    case countUnique = "count_unique"
    case countEmpty = "empty"
    case percentNotEmpty = "percent_filled"
    case percentEmpty = "percent_empty"
    case checkedCount = "checked"
    case uncheckedCount = "unchecked"
    case checkedPercent = "checked_percent"
    case sum = "sum"
    case average = "average"
    case median = "median"
    case min = "min"
    case max = "max"
    case range = "range"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .countAll: return "Count all"
        case .countValues: return "Count values"
        case .countUnique: return "Count unique"
        case .countEmpty: return "Count empty"
        case .percentNotEmpty: return "Percent not empty"
        case .percentEmpty: return "Percent empty"
        case .checkedCount: return "Checked"
        case .uncheckedCount: return "Unchecked"
        case .checkedPercent: return "Percent checked"
        case .sum: return "Sum"
        case .average: return "Average"
        case .median: return "Median"
        case .min: return "Min"
        case .max: return "Max"
        case .range: return "Range"
        }
    }

    public var shortLabel: String {
        switch self {
        case .none: return ""
        case .countAll: return "Count"
        case .countValues: return "Filled"
        case .countUnique: return "Unique"
        case .countEmpty: return "Empty"
        case .percentNotEmpty: return "Filled"
        case .percentEmpty: return "Empty"
        case .checkedCount: return "Done"
        case .uncheckedCount: return "Open"
        case .checkedPercent: return "Done"
        case .sum: return "Sum"
        case .average: return "Avg"
        case .median: return "Med"
        case .min: return "Min"
        case .max: return "Max"
        case .range: return "Range"
        }
    }
}

/// Column footer summary configuration binding a field target to an aggregation function.
public struct ColumnSummarySpec: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var field: FilterFieldTarget
    public var function: DatabaseSummaryFunction

    public init(
        id: UUID = UUID(),
        field: FilterFieldTarget,
        function: DatabaseSummaryFunction
    ) {
        self.id = id
        self.field = field
        self.function = function
    }
}

/// Computed summary output for a table footer or group header badge.
public struct ColumnSummaryResult: Equatable, Sendable {
    public let field: FilterFieldTarget
    public let function: DatabaseSummaryFunction
    public let numericValue: Double?
    public let formattedValue: String

    public var labelAndValue: String {
        guard function != .none else { return "" }
        return "\(function.shortLabel) \(formattedValue)"
    }
}

// MARK: - 4. Formula, Relation, Rollup, Timeline & Row Template Specs

/// Formatting options for computed `FormulaPropertySpec` values.
public enum FormulaResultFormat: Codable, Hashable, Sendable, Identifiable {
    case automatic
    case number(decimals: Int)
    case currency(symbol: String)
    case percent
    case progressBar
    case plainText
    case isoDate

    public var id: String {
        switch self {
        case .automatic: return "auto"
        case .number(let d): return "num:\(d)"
        case .currency(let s): return "cur:\(s)"
        case .percent: return "pct"
        case .progressBar: return "bar"
        case .plainText: return "text"
        case .isoDate: return "date"
        }
    }

    public var displayName: String {
        switch self {
        case .automatic: return "Auto"
        case .number(let d): return "Number (\(d)dp)"
        case .currency(let s): return "Currency (\(s))"
        case .percent: return "Percent"
        case .progressBar: return "Progress Bar"
        case .plainText: return "Text"
        case .isoDate: return "ISO Date"
        }
    }
}

/// Computed Notion-style formula column specification.
public struct FormulaPropertySpec: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var expression: String
    public var format: FormulaResultFormat
    public var isVisibleInTable: Bool
    public var isVisibleInCard: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        expression: String,
        format: FormulaResultFormat = .automatic,
        isVisibleInTable: Bool = true,
        isVisibleInCard: Bool = false
    ) {
        self.id = id
        self.name = name
        self.expression = expression
        self.format = format
        self.isVisibleInTable = isVisibleInTable
        self.isVisibleInCard = isVisibleInCard
    }
}

/// Cross-database (or self-referential) Relation column specification.
public struct RelationPropertySpec: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var targetDatabaseId: UUID
    public var allowMultiple: Bool
    public var isBidirectional: Bool
    public var reversePropertyName: String?
    public var isVisibleInTable: Bool
    public var isVisibleInCard: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        targetDatabaseId: UUID,
        allowMultiple: Bool = true,
        isBidirectional: Bool = false,
        reversePropertyName: String? = nil,
        isVisibleInTable: Bool = true,
        isVisibleInCard: Bool = false
    ) {
        self.id = id
        self.name = name
        self.targetDatabaseId = targetDatabaseId
        self.allowMultiple = allowMultiple
        self.isBidirectional = isBidirectional
        self.reversePropertyName = reversePropertyName
        self.isVisibleInTable = isVisibleInTable
        self.isVisibleInCard = isVisibleInCard
    }
}

/// Cross-database Rollup column aggregating values across a `RelationPropertySpec`.
public struct RollupPropertySpec: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var relationPropertyId: UUID
    public var targetField: FilterFieldTarget
    public var aggregation: DatabaseSummaryFunction
    public var isVisibleInTable: Bool
    public var isVisibleInCard: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        relationPropertyId: UUID,
        targetField: FilterFieldTarget = .isCompleted,
        aggregation: DatabaseSummaryFunction = .checkedPercent,
        isVisibleInTable: Bool = true,
        isVisibleInCard: Bool = false
    ) {
        self.id = id
        self.name = name
        self.relationPropertyId = relationPropertyId
        self.targetField = targetField
        self.aggregation = aggregation
        self.isVisibleInTable = isVisibleInTable
        self.isVisibleInCard = isVisibleInCard
    }
}

/// Horizontal zoom granularity for `DatabaseTimelineView` (Gantt chart).
public enum TimelineZoomScale: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case day
    case week
    case month
    case quarter

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        case .quarter: return "Quarter"
        }
    }

    public var dayColumnWidth: CGFloat {
        switch self {
        case .day: return 56
        case .week: return 36
        case .month: return 24
        case .quarter: return 11
        }
    }

    public var visibleDayCount: Int {
        switch self {
        case .day: return 21
        case .week: return 35
        case .month: return 62
        case .quarter: return 120
        }
    }
}

/// Multi-day start/end schedule span for an item in `DatabaseTimelineView`.
public struct TimelineScheduleSpan: Codable, Hashable, Sendable {
    public var startDate: Date
    public var endDate: Date

    public init(startDate: Date, endDate: Date) {
        if endDate < startDate {
            self.startDate = startDate
            self.endDate = startDate
        } else {
            self.startDate = startDate
            self.endDate = endDate
        }
    }

    public func durationDays(calendar: Calendar = .current) -> Int {
        let s = calendar.startOfDay(for: startDate)
        let e = calendar.startOfDay(for: endDate)
        let diff = calendar.dateComponents([.day], from: s, to: e).day ?? 0
        return max(1, diff + 1)
    }
}

/// Directed finish-to-start dependency edge between two items on the Timeline view.
public struct TimelineDependencyEdge: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var fromItemId: UUID
    public var toItemId: UUID
    public var label: String?

    public init(
        id: UUID = UUID(),
        fromItemId: UUID,
        toItemId: UUID,
        label: String? = nil
    ) {
        self.id = id
        self.fromItemId = fromItemId
        self.toItemId = toItemId
        self.label = label
    }
}

/// Reusable Notion-style database record template for 1-click pre-populated item creation.
public struct DatabaseRowTemplate: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var colorHex: String
    public var defaultTitle: String
    public var defaultNotes: String
    public var defaultColumnId: UUID?
    public var defaultPriority: TaskPriority
    public var defaultIsFlagged: Bool
    public var defaultTags: [String]
    public var defaultSubtasks: [String]
    /// Keyed by `propertyId.uuidString` for clean JSON object serialization.
    public var defaultPropertyValuesByKey: [String: PropertyValue]
    public var dueDateOffsetDays: Int?
    public var defaultDurationDays: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "doc.badge.plus",
        colorHex: String = "#007AFF",
        defaultTitle: String = "",
        defaultNotes: String = "",
        defaultColumnId: UUID? = nil,
        defaultPriority: TaskPriority = .none,
        defaultIsFlagged: Bool = false,
        defaultTags: [String] = [],
        defaultSubtasks: [String] = [],
        defaultPropertyValues: [UUID: PropertyValue] = [:],
        dueDateOffsetDays: Int? = nil,
        defaultDurationDays: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.defaultTitle = defaultTitle
        self.defaultNotes = defaultNotes
        self.defaultColumnId = defaultColumnId
        self.defaultPriority = defaultPriority
        self.defaultIsFlagged = defaultIsFlagged
        self.defaultTags = defaultTags
        self.defaultSubtasks = defaultSubtasks
        self.defaultPropertyValuesByKey = Dictionary(
            uniqueKeysWithValues: defaultPropertyValues.map { ($0.key.uuidString, $0.value) }
        )
        self.dueDateOffsetDays = dueDateOffsetDays
        self.defaultDurationDays = defaultDurationDays
    }

    public var defaultPropertyValues: [UUID: PropertyValue] {
        var resolved: [UUID: PropertyValue] = [:]
        for (k, v) in defaultPropertyValuesByKey {
            if let uuid = UUID(uuidString: k) {
                resolved[uuid] = v
            }
        }
        return resolved
    }
}

/// Named, independently persisted multi-view tab (each view tab remembers its own layout, filter, sort, group & summary).
public struct SavedDatabaseViewTab: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var viewType: DatabaseViewTypeV2
    public var filterGroup: FilterGroup
    public var sortRules: [SortRule]
    public var groupBy: GroupBySpec
    public var columnSummaries: [String: DatabaseSummaryFunction]
    public var timelineScale: TimelineZoomScale
    public var showCompleted: Bool
    public var hiddenPropertyKeys: Set<String>
    public var columnWidths: [String: Double]

    public init(
        id: UUID = UUID(),
        name: String,
        viewType: DatabaseViewTypeV2,
        filterGroup: FilterGroup = FilterGroup(),
        sortRules: [SortRule] = [],
        groupBy: GroupBySpec = GroupBySpec(),
        columnSummaries: [String: DatabaseSummaryFunction] = [:],
        timelineScale: TimelineZoomScale = .month,
        showCompleted: Bool = true,
        hiddenPropertyKeys: Set<String> = [],
        columnWidths: [String: Double] = [:]
    ) {
        self.id = id
        self.name = name
        self.viewType = viewType
        self.filterGroup = filterGroup
        self.sortRules = sortRules
        self.groupBy = groupBy
        self.columnSummaries = columnSummaries
        self.timelineScale = timelineScale
        self.showCompleted = showCompleted
        self.hiddenPropertyKeys = hiddenPropertyKeys
        self.columnWidths = columnWidths
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, viewType, filterGroup, sortRules, groupBy
        case columnSummaries, timelineScale, showCompleted, hiddenPropertyKeys, columnWidths
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedType = try c.decodeIfPresent(DatabaseViewTypeV2.self, forKey: .viewType) ?? .table
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? decodedType.displayName
        self.viewType = decodedType
        self.filterGroup = try c.decodeIfPresent(FilterGroup.self, forKey: .filterGroup) ?? FilterGroup()
        self.sortRules = try c.decodeIfPresent([SortRule].self, forKey: .sortRules) ?? []
        self.groupBy = try c.decodeIfPresent(GroupBySpec.self, forKey: .groupBy) ?? GroupBySpec()
        self.columnSummaries = try c.decodeIfPresent([String: DatabaseSummaryFunction].self, forKey: .columnSummaries) ?? [:]
        self.timelineScale = try c.decodeIfPresent(TimelineZoomScale.self, forKey: .timelineScale) ?? .month
        self.showCompleted = try c.decodeIfPresent(Bool.self, forKey: .showCompleted) ?? true
        self.hiddenPropertyKeys = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenPropertyKeys) ?? []
        self.columnWidths = try c.decodeIfPresent([String: Double].self, forKey: .columnWidths) ?? [:]
    }
}

// MARK: - 5. Top-Level DatabaseAdvancedConfig (Lossless SQLite `advanced_config_json` Payload)

/// Complete V2 configuration payload stored in `workspace_databases.advanced_config_json`.
/// Losslessly decodes from empty `{}` JSON on migrated v4/v5 databases.
public struct DatabaseAdvancedConfig: Codable, Hashable, Sendable {
    public var activeViewTabId: UUID?
    public var activeViewType: DatabaseViewTypeV2
    public var viewTabs: [SavedDatabaseViewTab]
    public var filterGroup: FilterGroup
    public var sortRules: [SortRule]
    public var groupBy: GroupBySpec
    /// Keyed by `FilterFieldTarget.storageKey` (e.g. `"builtin:title"`, `"prop:<UUID>"`, `"formula:<UUID>"`).
    public var columnSummaries: [String: DatabaseSummaryFunction]
    public var formulas: [FormulaPropertySpec]
    public var relations: [RelationPropertySpec]
    public var rollups: [RollupPropertySpec]
    /// `[itemId.uuidString: [relationPropertyId.uuidString: [targetItemId.uuidString]]]`
    public var itemRelationsByKey: [String: [String: [String]]]
    public var timelineScale: TimelineZoomScale
    public var timelineStartPropertyId: UUID?
    public var timelineEndPropertyId: UUID?
    /// `[itemId.uuidString: TimelineScheduleSpan]`
    public var timelineSpansByKey: [String: TimelineScheduleSpan]
    public var dependencies: [TimelineDependencyEdge]
    public var templates: [DatabaseRowTemplate]
    public var defaultTemplateId: UUID?
    public var columnWidths: [String: Double]
    public var wrapTableCells: Bool
    public var updatedAt: Date

    public init(
        activeViewTabId: UUID? = nil,
        activeViewType: DatabaseViewTypeV2 = .table,
        viewTabs: [SavedDatabaseViewTab] = [],
        filterGroup: FilterGroup = FilterGroup(),
        sortRules: [SortRule] = [],
        groupBy: GroupBySpec = GroupBySpec(),
        columnSummaries: [String: DatabaseSummaryFunction] = [:],
        formulas: [FormulaPropertySpec] = [],
        relations: [RelationPropertySpec] = [],
        rollups: [RollupPropertySpec] = [],
        itemRelationsByKey: [String: [String: [String]]] = [:],
        timelineScale: TimelineZoomScale = .month,
        timelineStartPropertyId: UUID? = nil,
        timelineEndPropertyId: UUID? = nil,
        timelineSpansByKey: [String: TimelineScheduleSpan] = [:],
        dependencies: [TimelineDependencyEdge] = [],
        templates: [DatabaseRowTemplate] = [],
        defaultTemplateId: UUID? = nil,
        columnWidths: [String: Double] = [:],
        wrapTableCells: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.activeViewTabId = activeViewTabId
        self.activeViewType = activeViewType
        self.viewTabs = viewTabs
        self.filterGroup = filterGroup
        self.sortRules = sortRules
        self.groupBy = groupBy
        self.columnSummaries = columnSummaries
        self.formulas = formulas
        self.relations = relations
        self.rollups = rollups
        self.itemRelationsByKey = itemRelationsByKey
        self.timelineScale = timelineScale
        self.timelineStartPropertyId = timelineStartPropertyId
        self.timelineEndPropertyId = timelineEndPropertyId
        self.timelineSpansByKey = timelineSpansByKey
        self.dependencies = dependencies
        self.templates = templates
        self.defaultTemplateId = defaultTemplateId
        self.columnWidths = columnWidths
        self.wrapTableCells = wrapTableCells
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case activeViewTabId, activeViewType, viewTabs, filterGroup, sortRules, groupBy
        case columnSummaries, formulas, relations, rollups, itemRelationsByKey
        case timelineScale, timelineStartPropertyId, timelineEndPropertyId, timelineSpansByKey
        case dependencies, templates, defaultTemplateId, columnWidths, wrapTableCells, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.activeViewTabId = try c.decodeIfPresent(UUID.self, forKey: .activeViewTabId)
        self.activeViewType = try c.decodeIfPresent(DatabaseViewTypeV2.self, forKey: .activeViewType) ?? .table
        self.viewTabs = try c.decodeIfPresent([SavedDatabaseViewTab].self, forKey: .viewTabs) ?? []
        self.filterGroup = try c.decodeIfPresent(FilterGroup.self, forKey: .filterGroup) ?? FilterGroup()
        self.sortRules = try c.decodeIfPresent([SortRule].self, forKey: .sortRules) ?? []
        self.groupBy = try c.decodeIfPresent(GroupBySpec.self, forKey: .groupBy) ?? GroupBySpec()
        self.columnSummaries = try c.decodeIfPresent([String: DatabaseSummaryFunction].self, forKey: .columnSummaries) ?? [:]
        self.formulas = try c.decodeIfPresent([FormulaPropertySpec].self, forKey: .formulas) ?? []
        self.relations = try c.decodeIfPresent([RelationPropertySpec].self, forKey: .relations) ?? []
        self.rollups = try c.decodeIfPresent([RollupPropertySpec].self, forKey: .rollups) ?? []
        self.itemRelationsByKey = try c.decodeIfPresent([String: [String: [String]]].self, forKey: .itemRelationsByKey) ?? [:]
        self.timelineScale = try c.decodeIfPresent(TimelineZoomScale.self, forKey: .timelineScale) ?? .month
        self.timelineStartPropertyId = try c.decodeIfPresent(UUID.self, forKey: .timelineStartPropertyId)
        self.timelineEndPropertyId = try c.decodeIfPresent(UUID.self, forKey: .timelineEndPropertyId)
        self.timelineSpansByKey = try c.decodeIfPresent([String: TimelineScheduleSpan].self, forKey: .timelineSpansByKey) ?? [:]
        self.dependencies = try c.decodeIfPresent([TimelineDependencyEdge].self, forKey: .dependencies) ?? []
        self.templates = try c.decodeIfPresent([DatabaseRowTemplate].self, forKey: .templates) ?? []
        self.defaultTemplateId = try c.decodeIfPresent(UUID.self, forKey: .defaultTemplateId)
        self.columnWidths = try c.decodeIfPresent([String: Double].self, forKey: .columnWidths) ?? [:]
        self.wrapTableCells = try c.decodeIfPresent(Bool.self, forKey: .wrapTableCells) ?? false
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
    }

    // MARK: Typed Accessors for Relations, Summaries & Timeline Spans

    public func relatedItemIds(forItem itemId: UUID, relationPropertyId: UUID) -> [UUID] {
        let rawList = itemRelationsByKey[itemId.uuidString]?[relationPropertyId.uuidString] ?? []
        return rawList.compactMap(UUID.init(uuidString:))
    }

    public mutating func setRelatedItemIds(
        _ targetIds: [UUID],
        forItem itemId: UUID,
        relationPropertyId: UUID
    ) {
        var seen = Set<UUID>()
        let deduped = targetIds.filter { seen.insert($0).inserted }.map(\.uuidString)
        var propMap = itemRelationsByKey[itemId.uuidString] ?? [:]
        if deduped.isEmpty {
            propMap.removeValue(forKey: relationPropertyId.uuidString)
        } else {
            propMap[relationPropertyId.uuidString] = deduped
        }
        if propMap.isEmpty {
            itemRelationsByKey.removeValue(forKey: itemId.uuidString)
        } else {
            itemRelationsByKey[itemId.uuidString] = propMap
        }
    }

    public func timelineSpan(forItem itemId: UUID) -> TimelineScheduleSpan? {
        timelineSpansByKey[itemId.uuidString]
    }

    public mutating func setTimelineSpan(_ span: TimelineScheduleSpan?, forItem itemId: UUID) {
        if let span {
            timelineSpansByKey[itemId.uuidString] = span
        } else {
            timelineSpansByKey.removeValue(forKey: itemId.uuidString)
        }
    }

    public func summaryFunction(for field: FilterFieldTarget) -> DatabaseSummaryFunction {
        columnSummaries[field.storageKey] ?? .none
    }

    public mutating func setSummaryFunction(_ fn: DatabaseSummaryFunction, for field: FilterFieldTarget) {
        if fn == .none {
            columnSummaries.removeValue(forKey: field.storageKey)
        } else {
            columnSummaries[field.storageKey] = fn
        }
    }

    /// Default 6-view tabs seeded when initializing a rich Notion V2 database view bar.
    public static func defaultSixViewTabs(defaultType: DatabaseViewTypeV2 = .board) -> [SavedDatabaseViewTab] {
        var tabs: [SavedDatabaseViewTab] = [
            SavedDatabaseViewTab(name: "Board", viewType: .board),
            SavedDatabaseViewTab(name: "Table", viewType: .table, columnSummaries: ["builtin:title": .countAll, "builtin:isCompleted": .checkedPercent]),
            SavedDatabaseViewTab(name: "Timeline", viewType: .timeline, timelineScale: .month),
            SavedDatabaseViewTab(name: "List", viewType: .list),
            SavedDatabaseViewTab(name: "Calendar", viewType: .calendar),
            SavedDatabaseViewTab(name: "Gallery", viewType: .gallery)
        ]
        if let idx = tabs.firstIndex(where: { $0.viewType == defaultType }), idx > 0 {
            let picked = tabs.remove(at: idx)
            tabs.insert(picked, at: 0)
        }
        return tabs
    }
}

// MARK: - 6. Pure Swift Safe Expression Lexer, AST Parser & Formula Evaluator

/// Typed runtime value produced by `DatabaseFormulaEvaluator`.
public enum FormulaResultValue: Equatable, Hashable, Sendable {
    case null
    case boolean(Bool)
    case number(Double)
    case text(String)
    case date(Date)
    case list([FormulaResultValue])
    case error(String)

    public var isEmptyValue: Bool {
        switch self {
        case .null: return true
        case .text(let s): return s.isEmpty
        case .list(let arr): return arr.isEmpty
        case .error: return true
        default: return false
        }
    }

    public var boolValue: Bool {
        switch self {
        case .null: return false
        case .boolean(let b): return b
        case .number(let n): return n != 0 && !n.isNaN
        case .text(let s): return !s.isEmpty && s.lowercased() != "false" && s != "0"
        case .date: return true
        case .list(let arr): return !arr.isEmpty
        case .error: return false
        }
    }

    public var numberValue: Double? {
        switch self {
        case .number(let n): return n.isFinite ? n : nil
        case .boolean(let b): return b ? 1.0 : 0.0
        case .text(let s):
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(cleaned)
        case .date(let d):
            return d.timeIntervalSince1970
        default:
            return nil
        }
    }

    public var dateValue: Date? {
        switch self {
        case .date(let d):
            return d
        case .text(let s):
            return DatabaseFormulaEvaluator.parseFlexibleDate(s)
        case .number(let n):
            guard n.isFinite else { return nil }
            // Auto-detect milliseconds vs seconds epoch
            return n > 100_000_000_000 ? Date(timeIntervalSince1970: n / 1000.0) : Date(timeIntervalSince1970: n)
        default:
            return nil
        }
    }

    public func formatted(using format: FormulaResultFormat = .automatic) -> String {
        switch self {
        case .null:
            return ""
        case .error(let msg):
            return "#ERROR: \(msg)"
        case .boolean(let b):
            return b ? "true" : "false"
        case .text(let s):
            return s
        case .date(let d):
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd"
            return df.string(from: d)
        case .list(let items):
            return items.map { $0.formatted(using: .automatic) }.filter { !$0.isEmpty }.joined(separator: ", ")
        case .number(let n):
            guard n.isFinite else { return "0" }
            switch format {
            case .automatic, .plainText:
                if n.rounded() == n && abs(n) < Double(Int64.max) {
                    return String(Int64(n))
                }
                return String(format: "%.2f", n)
                    .replacingOccurrences(of: #"(\.\d*?[1-9])0+$"#, with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: #"\.0+$"#, with: "", options: .regularExpression)
            case .number(let decimals):
                let clamped = min(max(0, decimals), 6)
                return String(format: "%.\(clamped)f", n)
            case .currency(let symbol):
                return "\(symbol)\(String(format: "%.2f", n))"
            case .percent, .progressBar:
                let scaled = (abs(n) <= 1.0 && n != 0 && n != 1.0) ? (n * 100.0) : (abs(n) <= 1.0 ? n * 100.0 : n)
                if scaled.rounded() == scaled {
                    return "\(Int(scaled.rounded()))%"
                }
                return String(format: "%.1f%%", scaled)
            case .isoDate:
                let d = Date(timeIntervalSince1970: n)
                return FormulaResultValue.date(d).formatted(using: .automatic)
            }
        }
    }

    public var displayText: String {
        formatted(using: .automatic)
    }
}

/// Pure Swift, crash-safe recursive-descent Notion Formula 2.0 Evaluator with AST caching and cycle detection.
public enum DatabaseFormulaEvaluator {
    // MARK: AST & Lexer Types

    fileprivate enum Token: Equatable, Sendable {
        case number(Double)
        case string(String)
        case identifier(String)
        case op(String)
        case lparen
        case rparen
        case lbracket
        case rbracket
        case comma
        case question
        case colon
        case eof
    }

    fileprivate indirect enum ExprNode: Sendable {
        case literal(FormulaResultValue)
        case identifier(String)
        case list([ExprNode])
        case unary(String, ExprNode)
        case binary(String, ExprNode, ExprNode)
        case ternary(ExprNode, ExprNode, ExprNode)
        case call(String, [ExprNode])
    }

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var astCache: [String: Result<ExprNode, FormulaSyntaxError>] = [:]

    fileprivate struct FormulaSyntaxError: Error, Sendable {
        let message: String
    }

    // MARK: Public Entry Points

    /// Standalone expression evaluation against an arbitrary named property map (ideal for unit tests & previews).
    public static func evaluate(
        _ expression: String,
        properties: [String: FormulaResultValue] = [:],
        now: Date = Date()
    ) -> FormulaResultValue {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .null }

        switch parsedAST(for: trimmed) {
        case .failure(let err):
            return .error(err.message)
        case .success(let ast):
            let normalizedMap = Dictionary(
                properties.map { ($0.key.lowercased(), $0.value) },
                uniquingKeysWith: { _, latest in latest }
            )
            return evalNode(
                ast,
                lookupProperty: { rawName in
                    properties[rawName] ?? normalizedMap[rawName.lowercased()] ?? .null
                },
                now: now
            )
        }
    }

    /// Evaluates a formula expression for a specific `WorkspaceItem` inside a `WorkspaceDatabase`,
    /// resolving built-in fields, custom properties, sibling formulas (with cycle protection), and rollups.
    public static func evaluate(
        expression: String,
        item: WorkspaceItem,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date(),
        visitingFormulaIds: Set<UUID> = []
    ) -> FormulaResultValue {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .null }

        switch parsedAST(for: trimmed) {
        case .failure(let err):
            return .error(err.message)
        case .success(let ast):
            return evalNode(
                ast,
                lookupProperty: { propName in
                    resolveItemPropertyValue(
                        named: propName,
                        item: item,
                        database: database,
                        config: config,
                        allItemsByDatabase: allItemsByDatabase,
                        now: now,
                        visitingFormulaIds: visitingFormulaIds
                    )
                },
                now: now
            )
        }
    }

    // MARK: Property Lookup Bridge

    public static func resolveItemPropertyValue(
        named rawName: String,
        item: WorkspaceItem,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig,
        allItemsByDatabase: [UUID: [WorkspaceItem]],
        now: Date,
        visitingFormulaIds: Set<UUID> = []
    ) -> FormulaResultValue {
        let key = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = key.lowercased()

        // 1. Custom property exact or case-insensitive match
        if let schema = database.properties.first(where: { $0.name == key })
            ?? database.properties.first(where: { $0.name.lowercased() == lower }) {
            return formulaValue(from: item.propertyValues[schema.id], schema: schema)
        }

        // 2. Sibling formula column (with cycle guard)
        if let formulaSpec = config.formulas.first(where: { $0.name == key })
            ?? config.formulas.first(where: { $0.name.lowercased() == lower }) {
            guard !visitingFormulaIds.contains(formulaSpec.id) else {
                return .error("Circular formula")
            }
            var nextVisiting = visitingFormulaIds
            nextVisiting.insert(formulaSpec.id)
            return evaluate(
                expression: formulaSpec.expression,
                item: item,
                database: database,
                config: config,
                allItemsByDatabase: allItemsByDatabase,
                now: now,
                visitingFormulaIds: nextVisiting
            )
        }

        // 3. Rollup column
        if let rollupSpec = config.rollups.first(where: { $0.name == key })
            ?? config.rollups.first(where: { $0.name.lowercased() == lower }) {
            let rollupRes = DatabaseV2QueryEngine.evaluateRollup(
                rollupSpec,
                forItem: item,
                database: database,
                config: config,
                allDatabasesById: [database.id: database],
                allItemsByDatabase: allItemsByDatabase,
                now: now
            )
            if let num = rollupRes.numericValue {
                return .number(num)
            }
            return .text(rollupRes.formattedValue)
        }

        // 4. Built-in fields
        switch lower {
        case "title", "name", "标题", "名称":
            return .text(item.title)
        case "notes", "description", "备注":
            return .text(item.notes)
        case "status", "stage", "column", "状态", "阶段":
            let colName = database.columns.first(where: { $0.id == item.columnId })?.name ?? ""
            return .text(colName)
        case "priority", "优先级":
            return .number(Double(item.priority.rawValue))
        case "priorityname", "priority label":
            return .text(item.priority.displayName)
        case "completed", "done", "iscompleted", "已完成", "完成":
            return .boolean(item.isCompleted)
        case "flagged", "isflagged", "星标", "旗标":
            return .boolean(item.isFlagged)
        case "duedate", "due date", "due", "截止日期", "日期":
            if let due = item.dueDate {
                return .date(due)
            }
            return .null
        case "created", "createdat", "created time", "创建时间":
            return .date(item.createdAt)
        case "updated", "updatedat", "edited time", "更新时间":
            return .date(item.updatedAt)
        case "tags", "标签":
            return .list(item.tags.map { .text($0) })
        case "subtasks", "subtaskcount":
            return .number(Double(item.subtasks.count))
        case "completedsubtasks":
            return .number(Double(item.completedSubtaskCount))
        default:
            return .null
        }
    }

    public static func formulaValue(from propVal: PropertyValue?, schema: DatabasePropertySchema?) -> FormulaResultValue {
        guard let propVal else { return .null }
        switch propVal {
        case .text(let s), .url(let s):
            return s.isEmpty ? .null : .text(s)
        case .number(let n):
            return .number(n)
        case .checkbox(let b):
            return .boolean(b)
        case .date(let d):
            return d.map { .date($0) } ?? .null
        case .select(let optId):
            guard let optId else { return .null }
            let label = schema?.options.first(where: { $0.id == optId })?.label ?? optId.uuidString
            return .text(label)
        case .multiSelect(let optIds):
            let labels = optIds.map { id in
                schema?.options.first(where: { $0.id == id })?.label ?? id.uuidString
            }
            return .list(labels.map { .text($0) })
        }
    }

    // MARK: AST Cache & Tokenization

    private static func parsedAST(for expression: String) -> Result<ExprNode, FormulaSyntaxError> {
        cacheLock.lock()
        if let cached = astCache[expression] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let result: Result<ExprNode, FormulaSyntaxError>
        do {
            let tokens = try tokenize(expression)
            var parser = Parser(tokens: tokens)
            let node = try parser.parseExpression()
            if parser.peek() != .eof {
                throw FormulaSyntaxError(message: "Unexpected token near end of formula")
            }
            result = .success(node)
        } catch let err as FormulaSyntaxError {
            result = .failure(err)
        } catch {
            result = .failure(FormulaSyntaxError(message: "Syntax error"))
        }

        cacheLock.lock()
        if astCache.count >= 256 {
            astCache.removeAll(keepingCapacity: true)
        }
        astCache[expression] = result
        cacheLock.unlock()
        return result
    }

    private static func tokenize(_ source: String) throws -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        var i = 0
        let n = chars.count

        while i < n {
            let ch = chars[i]
            if ch.isWhitespace {
                i += 1
                continue
            }

            if ch == "(" { tokens.append(.lparen); i += 1; continue }
            if ch == ")" { tokens.append(.rparen); i += 1; continue }
            if ch == "[" { tokens.append(.lbracket); i += 1; continue }
            if ch == "]" { tokens.append(.rbracket); i += 1; continue }
            if ch == "," { tokens.append(.comma); i += 1; continue }
            if ch == "?" { tokens.append(.question); i += 1; continue }
            if ch == ":" { tokens.append(.colon); i += 1; continue }

            // String literal ('...' or "...")
            if ch == "\"" || ch == "'" {
                let quote = ch
                i += 1
                var str = ""
                var closed = false
                while i < n {
                    let c = chars[i]
                    if c == "\\" && i + 1 < n {
                        let next = chars[i + 1]
                        switch next {
                        case "n": str.append("\n")
                        case "t": str.append("\t")
                        case "r": str.append("\r")
                        case "\"": str.append("\"")
                        case "'": str.append("'")
                        case "\\": str.append("\\")
                        default: str.append(next)
                        }
                        i += 2
                        continue
                    }
                    if c == quote {
                        closed = true
                        i += 1
                        break
                    }
                    str.append(c)
                    i += 1
                }
                if !closed {
                    throw FormulaSyntaxError(message: "Unterminated string literal")
                }
                tokens.append(.string(str))
                continue
            }

            // Number literal
            if ch.isNumber || (ch == "." && i + 1 < n && chars[i + 1].isNumber) {
                var numStr = ""
                var hasDot = false
                while i < n {
                    let c = chars[i]
                    if c.isNumber {
                        numStr.append(c)
                        i += 1
                    } else if c == "." && !hasDot {
                        hasDot = true
                        numStr.append(c)
                        i += 1
                    } else {
                        break
                    }
                }
                guard let val = Double(numStr) else {
                    throw FormulaSyntaxError(message: "Invalid number '\(numStr)'")
                }
                tokens.append(.number(val))
                continue
            }

            // Multi-char operators
            if i + 1 < n {
                let two = String([ch, chars[i + 1]])
                if ["==", "!=", "<=", ">=", "&&", "||", "<>"].contains(two) {
                    tokens.append(.op(two == "<>" ? "!=" : two))
                    i += 2
                    continue
                }
            }

            // Single-char operators
            if ["+", "-", "*", "/", "%", "^", "<", ">", "=", "!"].contains(String(ch)) {
                let s = String(ch)
                tokens.append(.op(s == "=" ? "==" : s))
                i += 1
                continue
            }

            // Identifier / keyword (`and`, `or`, `not`, `true`, `false`, `null`, function names)
            if ch.isLetter || ch == "_" || ch == "$" {
                var ident = ""
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "$") {
                    ident.append(chars[i])
                    i += 1
                }
                let lower = ident.lowercased()
                if lower == "and" {
                    tokens.append(.op("&&"))
                } else if lower == "or" {
                    tokens.append(.op("||"))
                } else if lower == "not" && (i >= n || chars[i] != "(") {
                    tokens.append(.op("!"))
                } else {
                    tokens.append(.identifier(ident))
                }
                continue
            }

            throw FormulaSyntaxError(message: "Unexpected character '\(ch)'")
        }

        tokens.append(.eof)
        return tokens
    }

    // MARK: Recursive-Descent Parser

    private struct Parser {
        let tokens: [Token]
        var pos: Int = 0

        func peek(offset: Int = 0) -> Token {
            let idx = pos + offset
            return idx < tokens.count ? tokens[idx] : .eof
        }

        @discardableResult
        mutating func advance() -> Token {
            let current = peek()
            if pos < tokens.count { pos += 1 }
            return current
        }

        mutating func parseExpression() throws -> ExprNode {
            try parseTernary()
        }

        mutating func parseTernary() throws -> ExprNode {
            let cond = try parseLogicalOr()
            if peek() == .question {
                advance()
                let trueBranch = try parseExpression()
                guard peek() == .colon else {
                    throw FormulaSyntaxError(message: "Expected ':' in conditional expression")
                }
                advance()
                let falseBranch = try parseExpression()
                return .ternary(cond, trueBranch, falseBranch)
            }
            return cond
        }

        mutating func parseLogicalOr() throws -> ExprNode {
            var left = try parseLogicalAnd()
            while peek() == .op("||") {
                advance()
                let right = try parseLogicalAnd()
                left = .binary("||", left, right)
            }
            return left
        }

        mutating func parseLogicalAnd() throws -> ExprNode {
            var left = try parseEquality()
            while peek() == .op("&&") {
                advance()
                let right = try parseEquality()
                left = .binary("&&", left, right)
            }
            return left
        }

        mutating func parseEquality() throws -> ExprNode {
            var left = try parseComparison()
            while case .op(let op) = peek(), op == "==" || op == "!=" {
                advance()
                let right = try parseComparison()
                left = .binary(op, left, right)
            }
            return left
        }

        mutating func parseComparison() throws -> ExprNode {
            var left = try parseAdditive()
            while case .op(let op) = peek(), ["<", "<=", ">", ">="].contains(op) {
                advance()
                let right = try parseAdditive()
                left = .binary(op, left, right)
            }
            return left
        }

        mutating func parseAdditive() throws -> ExprNode {
            var left = try parseMultiplicative()
            while case .op(let op) = peek(), op == "+" || op == "-" {
                advance()
                let right = try parseMultiplicative()
                left = .binary(op, left, right)
            }
            return left
        }

        mutating func parseMultiplicative() throws -> ExprNode {
            var left = try parsePower()
            while case .op(let op) = peek(), op == "*" || op == "/" || op == "%" {
                advance()
                let right = try parsePower()
                left = .binary(op, left, right)
            }
            return left
        }

        mutating func parsePower() throws -> ExprNode {
            let base = try parseUnary()
            if peek() == .op("^") {
                advance()
                let exp = try parsePower()
                return .binary("^", base, exp)
            }
            return base
        }

        mutating func parseUnary() throws -> ExprNode {
            if case .op(let op) = peek(), op == "-" || op == "+" || op == "!" {
                advance()
                let operand = try parseUnary()
                return op == "+" ? operand : .unary(op, operand)
            }
            return try parsePrimary()
        }

        mutating func parsePrimary() throws -> ExprNode {
            switch peek() {
            case .number(let n):
                advance()
                return .literal(.number(n))

            case .string(let s):
                advance()
                return .literal(.text(s))

            case .lparen:
                advance()
                let inner = try parseExpression()
                guard peek() == .rparen else {
                    throw FormulaSyntaxError(message: "Expected closing ')'")
                }
                advance()
                return inner

            case .lbracket:
                advance()
                var items: [ExprNode] = []
                if peek() != .rbracket {
                    while true {
                        items.append(try parseExpression())
                        if peek() == .comma {
                            advance()
                        } else {
                            break
                        }
                    }
                }
                guard peek() == .rbracket else {
                    throw FormulaSyntaxError(message: "Expected closing ']'")
                }
                advance()
                return .list(items)

            case .identifier(let ident):
                advance()
                if peek() == .lparen {
                    advance()
                    var args: [ExprNode] = []
                    if peek() != .rparen {
                        while true {
                            args.append(try parseExpression())
                            if peek() == .comma {
                                advance()
                            } else {
                                break
                            }
                        }
                    }
                    guard peek() == .rparen else {
                        throw FormulaSyntaxError(message: "Expected ')' after arguments to \(ident)")
                    }
                    advance()
                    return .call(ident, args)
                }
                let lower = ident.lowercased()
                if lower == "true" { return .literal(.boolean(true)) }
                if lower == "false" { return .literal(.boolean(false)) }
                if lower == "null" || lower == "nil" { return .literal(.null) }
                if lower == "pi" { return .literal(.number(Double.pi)) }
                if lower == "e" { return .literal(.number(M_E)) }
                return .identifier(ident)

            default:
                throw FormulaSyntaxError(message: "Unexpected token in formula")
            }
        }
    }

    // MARK: AST Evaluator

    private static func evalNode(
        _ node: ExprNode,
        lookupProperty: (String) -> FormulaResultValue,
        now: Date
    ) -> FormulaResultValue {
        switch node {
        case .literal(let v):
            return v

        case .identifier(let name):
            return lookupProperty(name)

        case .list(let elements):
            var evaluated: [FormulaResultValue] = []
            for el in elements {
                let v = evalNode(el, lookupProperty: lookupProperty, now: now)
                if case .error = v { return v }
                evaluated.append(v)
            }
            return .list(evaluated)

        case .unary(let op, let sub):
            let v = evalNode(sub, lookupProperty: lookupProperty, now: now)
            if case .error = v { return v }
            if op == "!" {
                return .boolean(!v.boolValue)
            }
            if op == "-" {
                guard let num = v.numberValue else {
                    return .error("Unary '-' expects a number")
                }
                return .number(-num)
            }
            return v

        case .ternary(let condNode, let tNode, let fNode):
            let cond = evalNode(condNode, lookupProperty: lookupProperty, now: now)
            if case .error = cond { return cond }
            return cond.boolValue
                ? evalNode(tNode, lookupProperty: lookupProperty, now: now)
                : evalNode(fNode, lookupProperty: lookupProperty, now: now)

        case .binary(let op, let lhsNode, let rhsNode):
            if op == "&&" {
                let l = evalNode(lhsNode, lookupProperty: lookupProperty, now: now)
                if case .error = l { return l }
                if !l.boolValue { return .boolean(false) }
                let r = evalNode(rhsNode, lookupProperty: lookupProperty, now: now)
                if case .error = r { return r }
                return .boolean(r.boolValue)
            }
            if op == "||" {
                let l = evalNode(lhsNode, lookupProperty: lookupProperty, now: now)
                if case .error = l { return l }
                if l.boolValue { return .boolean(true) }
                let r = evalNode(rhsNode, lookupProperty: lookupProperty, now: now)
                if case .error = r { return r }
                return .boolean(r.boolValue)
            }

            let l = evalNode(lhsNode, lookupProperty: lookupProperty, now: now)
            if case .error = l { return l }
            let r = evalNode(rhsNode, lookupProperty: lookupProperty, now: now)
            if case .error = r { return r }

            return evalBinary(op: op, lhs: l, rhs: r)

        case .call(let rawFn, let args):
            return evalFunctionCall(
                name: rawFn,
                args: args,
                lookupProperty: lookupProperty,
                now: now
            )
        }
    }

    private static func evalBinary(op: String, lhs: FormulaResultValue, rhs: FormulaResultValue) -> FormulaResultValue {
        switch op {
        case "==":
            return .boolean(valuesEqual(lhs, rhs))
        case "!=":
            return .boolean(!valuesEqual(lhs, rhs))
        case "<", "<=", ">", ">=":
            guard let cmp = compareValues(lhs, rhs) else {
                return .boolean(false)
            }
            switch op {
            case "<": return .boolean(cmp < 0)
            case "<=": return .boolean(cmp <= 0)
            case ">": return .boolean(cmp > 0)
            case ">=": return .boolean(cmp >= 0)
            default: return .boolean(false)
            }
        case "+":
            if case .text = lhs {
                return .text(lhs.displayText + rhs.displayText)
            }
            if case .text = rhs {
                return .text(lhs.displayText + rhs.displayText)
            }
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            return .number(ln + rn)
        case "-":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            return .number(ln - rn)
        case "*":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            return .number(ln * rn)
        case "/":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            guard rn != 0 else { return .error("Division by zero") }
            return .number(ln / rn)
        case "%":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            guard rn != 0 else { return .error("Modulo by zero") }
            return .number(ln.truncatingRemainder(dividingBy: rn))
        case "^":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            let p = Foundation.pow(ln, rn)
            return p.isFinite ? .number(p) : .error("Invalid power")
        default:
            return .error("Unsupported operator '\(op)'")
        }
    }

    private static func valuesEqual(_ a: FormulaResultValue, _ b: FormulaResultValue) -> Bool {
        if case .number(let an) = a, case .number(let bn) = b {
            return abs(an - bn) < 1e-9
        }
        if case .date(let ad) = a, case .date(let bd) = b {
            return abs(ad.timeIntervalSince1970 - bd.timeIntervalSince1970) < 0.001
        }
        if a.isEmptyValue && b.isEmptyValue {
            return true
        }
        return a == b
    }

    private static func compareValues(_ a: FormulaResultValue, _ b: FormulaResultValue) -> Int? {
        if case .date(let ad) = a, let bd = b.dateValue {
            if ad < bd { return -1 }
            if ad > bd { return 1 }
            return 0
        }
        if let an = a.numberValue, let bn = b.numberValue,
           !(isPureText(a) && isPureText(b)) {
            if an < bn { return -1 }
            if an > bn { return 1 }
            return 0
        }
        let cmp = a.displayText.localizedStandardCompare(b.displayText)
        switch cmp {
        case .orderedAscending: return -1
        case .orderedDescending: return 1
        case .orderedSame: return 0
        }
    }

    private static func isPureText(_ v: FormulaResultValue) -> Bool {
        if case .text(let s) = v {
            return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) == nil
        }
        return false
    }

    private static func evalFunctionCall(
        name rawName: String,
        args: [ExprNode],
        lookupProperty: (String) -> FormulaResultValue,
        now: Date
    ) -> FormulaResultValue {
        let fn = rawName.lowercased()

        // Lazy / short-circuiting special forms
        if fn == "if" {
            guard args.count >= 2 else { return .error("if() expects 2 or 3 arguments") }
            let cond = evalNode(args[0], lookupProperty: lookupProperty, now: now)
            if case .error = cond { return cond }
            if cond.boolValue {
                return evalNode(args[1], lookupProperty: lookupProperty, now: now)
            } else if args.count >= 3 {
                return evalNode(args[2], lookupProperty: lookupProperty, now: now)
            }
            return .null
        }

        if fn == "ifs" {
            guard !args.isEmpty else { return .null }
            var idx = 0
            while idx + 1 < args.count {
                let cond = evalNode(args[idx], lookupProperty: lookupProperty, now: now)
                if case .error = cond { return cond }
                if cond.boolValue {
                    return evalNode(args[idx + 1], lookupProperty: lookupProperty, now: now)
                }
                idx += 2
            }
            if idx < args.count {
                return evalNode(args[idx], lookupProperty: lookupProperty, now: now)
            }
            return .null
        }

        // Eagerly evaluate remaining arguments
        var vals: [FormulaResultValue] = []
        vals.reserveCapacity(args.count)
        for arg in args {
            let v = evalNode(arg, lookupProperty: lookupProperty, now: now)
            if case .error = v { return v }
            vals.append(v)
        }

        switch fn {
        case "prop":
            guard let first = vals.first else { return .null }
            return lookupProperty(first.displayText)

        case "empty":
            guard let first = vals.first else { return .boolean(true) }
            return .boolean(first.isEmptyValue)

        case "not":
            guard let first = vals.first else { return .boolean(true) }
            return .boolean(!first.boolValue)

        case "and":
            return .boolean(vals.allSatisfy(\.boolValue))

        case "or":
            return .boolean(vals.contains(where: \.boolValue))

        case "equal":
            guard vals.count >= 2 else { return .boolean(false) }
            return .boolean(valuesEqual(vals[0], vals[1]))

        case "unequal":
            guard vals.count >= 2 else { return .boolean(false) }
            return .boolean(!valuesEqual(vals[0], vals[1]))

        // Math
        case "add":
            guard vals.count >= 2 else { return .number(0) }
            return evalBinary(op: "+", lhs: vals[0], rhs: vals[1])

        case "subtract":
            guard vals.count >= 2 else { return .number(0) }
            return evalBinary(op: "-", lhs: vals[0], rhs: vals[1])

        case "multiply":
            guard vals.count >= 2 else { return .number(0) }
            return evalBinary(op: "*", lhs: vals[0], rhs: vals[1])

        case "divide":
            guard vals.count >= 2 else { return .error("divide() requires 2 args") }
            return evalBinary(op: "/", lhs: vals[0], rhs: vals[1])

        case "mod":
            guard vals.count >= 2 else { return .error("mod() requires 2 args") }
            return evalBinary(op: "%", lhs: vals[0], rhs: vals[1])

        case "pow":
            guard vals.count >= 2 else { return .error("pow() requires 2 args") }
            return evalBinary(op: "^", lhs: vals[0], rhs: vals[1])

        case "abs":
            return .number(Swift.abs(vals.first?.numberValue ?? 0))

        case "floor":
            return .number(Foundation.floor(vals.first?.numberValue ?? 0))

        case "ceil":
            return .number(Foundation.ceil(vals.first?.numberValue ?? 0))

        case "round":
            let x = vals.first?.numberValue ?? 0
            let places = vals.count >= 2 ? Int(vals[1].numberValue ?? 0) : 0
            let factor = Foundation.pow(10.0, Double(min(max(0, places), 8)))
            return .number((x * factor).rounded() / factor)

        case "sqrt":
            let x = vals.first?.numberValue ?? 0
            guard x >= 0 else { return .error("sqrt() of negative number") }
            return .number(Foundation.sqrt(x))

        case "cbrt":
            let x = vals.first?.numberValue ?? 0
            return .number(Foundation.cbrt(x))

        case "exp":
            return .number(Foundation.exp(vals.first?.numberValue ?? 0))

        case "ln":
            let x = vals.first?.numberValue ?? 0
            guard x > 0 else { return .error("ln() requires positive number") }
            return .number(Foundation.log(x))

        case "log10":
            let x = vals.first?.numberValue ?? 0
            guard x > 0 else { return .error("log10() requires positive number") }
            return .number(Foundation.log10(x))

        case "log2":
            let x = vals.first?.numberValue ?? 0
            guard x > 0 else { return .error("log2() requires positive number") }
            return .number(Foundation.log2(x))

        case "sign":
            let x = vals.first?.numberValue ?? 0
            return .number(x > 0 ? 1 : (x < 0 ? -1 : 0))

        case "pi":
            return .number(Double.pi)

        case "e":
            return .number(M_E)

        case "tonumber":
            return .number(vals.first?.numberValue ?? 0)

        case "min", "max", "sum", "avg", "mean", "median":
            let numbers = flattenNumbers(vals)
            guard !numbers.isEmpty else { return .number(0) }
            switch fn {
            case "min": return .number(numbers.min() ?? 0)
            case "max": return .number(numbers.max() ?? 0)
            case "sum": return .number(numbers.reduce(0, +))
            case "avg", "mean": return .number(numbers.reduce(0, +) / Double(numbers.count))
            case "median":
                let sorted = numbers.sorted()
                let mid = sorted.count / 2
                if sorted.count % 2 == 1 {
                    return .number(sorted[mid])
                }
                return .number((sorted[mid - 1] + sorted[mid]) / 2.0)
            default:
                return .number(0)
            }

        // Strings
        case "format", "tostring":
            return .text(vals.first?.displayText ?? "")

        case "concat", "join":
            if fn == "join", vals.count >= 2, case .list(let arr) = vals[0] {
                let sep = vals[1].displayText
                return .text(arr.map(\.displayText).joined(separator: sep))
            }
            return .text(vals.map(\.displayText).joined())

        case "length":
            if let first = vals.first {
                if case .list(let arr) = first { return .number(Double(arr.count)) }
                return .number(Double(first.displayText.count))
            }
            return .number(0)

        case "lower":
            return .text((vals.first?.displayText ?? "").lowercased())

        case "upper":
            return .text((vals.first?.displayText ?? "").uppercased())

        case "trim":
            return .text((vals.first?.displayText ?? "").trimmingCharacters(in: .whitespacesAndNewlines))

        case "contains":
            guard vals.count >= 2 else { return .boolean(false) }
            if case .list(let arr) = vals[0] {
                let needle = vals[1].displayText.lowercased()
                return .boolean(arr.contains { $0.displayText.lowercased() == needle })
            }
            return .boolean(vals[0].displayText.localizedCaseInsensitiveContains(vals[1].displayText))

        case "startswith":
            guard vals.count >= 2 else { return .boolean(false) }
            return .boolean(vals[0].displayText.lowercased().hasPrefix(vals[1].displayText.lowercased()))

        case "endswith":
            guard vals.count >= 2 else { return .boolean(false) }
            return .boolean(vals[0].displayText.lowercased().hasSuffix(vals[1].displayText.lowercased()))

        case "replace", "replaceall":
            guard vals.count >= 3 else { return .text(vals.first?.displayText ?? "") }
            let src = vals[0].displayText
            let target = vals[1].displayText
            let replacement = vals[2].displayText
            guard !target.isEmpty else { return .text(src) }
            if fn == "replace" {
                if let r = src.range(of: target) {
                    return .text(src.replacingCharacters(in: r, with: replacement))
                }
                return .text(src)
            }
            return .text(src.replacingOccurrences(of: target, with: replacement))

        case "substring", "slice":
            guard let first = vals.first else { return .text("") }
            let chars = Array(first.displayText)
            let start = max(0, min(chars.count, Int(vals.count >= 2 ? (vals[1].numberValue ?? 0) : 0)))
            let end: Int
            if vals.count >= 3 {
                if fn == "substring" {
                    end = max(start, min(chars.count, Int(vals[2].numberValue ?? Double(chars.count))))
                } else {
                    let rawEnd = Int(vals[2].numberValue ?? Double(chars.count))
                    end = max(start, min(chars.count, rawEnd < 0 ? chars.count + rawEnd : rawEnd))
                }
            } else {
                end = chars.count
            }
            return .text(String(chars[start..<end]))

        case "repeat":
            guard vals.count >= 2 else { return .text("") }
            let count = max(0, min(500, Int(vals[1].numberValue ?? 0)))
            return .text(String(repeating: vals[0].displayText, count: count))

        case "split":
            guard vals.count >= 2 else {
                return .list([.text(vals.first?.displayText ?? "")])
            }
            let src = vals[0].displayText
            let sep = vals[1].displayText
            if sep.isEmpty {
                return .list(src.map { .text(String($0)) })
            }
            return .list(src.components(separatedBy: sep).map { .text($0) })

        case "test":
            guard vals.count >= 2 else { return .boolean(false) }
            let hay = vals[0].displayText
            let pat = vals[1].displayText
            guard let regex = try? NSRegularExpression(pattern: pat) else { return .boolean(false) }
            let range = NSRange(hay.startIndex..<hay.endIndex, in: hay)
            return .boolean(regex.firstMatch(in: hay, range: range) != nil)

        case "at":
            guard vals.count >= 2, case .list(let arr) = vals[0], !arr.isEmpty else { return .null }
            let rawIdx = Int(vals[1].numberValue ?? 0)
            let resolved = rawIdx < 0 ? arr.count + rawIdx : rawIdx
            guard arr.indices.contains(resolved) else { return .null }
            return arr[resolved]

        case "first":
            if let firstVal = vals.first, case .list(let arr) = firstVal {
                return arr.first ?? .null
            }
            return vals.first ?? .null

        case "last":
            if let firstVal = vals.first, case .list(let arr) = firstVal {
                return arr.last ?? .null
            }
            return vals.last ?? .null

        case "reverse":
            if let firstVal = vals.first, case .list(let arr) = firstVal {
                return .list(Array(arr.reversed()))
            }
            return .text(String((vals.first?.displayText ?? "").reversed()))

        case "unique":
            guard let firstVal = vals.first, case .list(let arr) = firstVal else { return .list([]) }
            var seen = Set<FormulaResultValue>()
            return .list(arr.filter { seen.insert($0).inserted })

        case "includes":
            guard vals.count >= 2, case .list(let arr) = vals[0] else { return .boolean(false) }
            return .boolean(arr.contains { valuesEqual($0, vals[1]) })

        // Dates
        case "now":
            return .date(now)

        case "today":
            return .date(Calendar.current.startOfDay(for: now))

        case "parsedate":
            guard let first = vals.first, let d = first.dateValue else { return .null }
            return .date(d)

        case "dateadd", "datesubtract":
            guard vals.count >= 3, let baseDate = vals[0].dateValue else { return .null }
            let rawAmount = Int(vals[1].numberValue ?? 0)
            let amount = (fn == "datesubtract") ? -rawAmount : rawAmount
            let unit = vals[2].displayText.lowercased()
            let cal = Calendar.current
            let comp: Calendar.Component
            var multiplier = 1
            switch unit {
            case "year", "years": comp = .year
            case "quarter", "quarters": comp = .month; multiplier = 3
            case "month", "months": comp = .month
            case "week", "weeks": comp = .day; multiplier = 7
            case "hour", "hours": comp = .hour
            case "minute", "minutes": comp = .minute
            default: comp = .day
            }
            if let shifted = cal.date(byAdding: comp, value: amount * multiplier, to: baseDate) {
                return .date(shifted)
            }
            return .date(baseDate)

        case "datebetween":
            guard vals.count >= 3,
                  let d1 = vals[0].dateValue,
                  let d2 = vals[1].dateValue else {
                return .number(0)
            }
            let unit = vals[2].displayText.lowercased()
            let cal = Calendar.current
            switch unit {
            case "year", "years":
                return .number(Double(cal.dateComponents([.year], from: d2, to: d1).year ?? 0))
            case "month", "months":
                return .number(Double(cal.dateComponents([.month], from: d2, to: d1).month ?? 0))
            case "week", "weeks":
                let days = cal.dateComponents([.day], from: cal.startOfDay(for: d2), to: cal.startOfDay(for: d1)).day ?? 0
                return .number(Double(days / 7))
            case "hour", "hours":
                return .number(Foundation.trunc((d1.timeIntervalSince1970 - d2.timeIntervalSince1970) / 3600.0))
            case "minute", "minutes":
                return .number(Foundation.trunc((d1.timeIntervalSince1970 - d2.timeIntervalSince1970) / 60.0))
            default:
                let days = cal.dateComponents([.day], from: cal.startOfDay(for: d2), to: cal.startOfDay(for: d1)).day ?? 0
                return .number(Double(days))
            }

        case "formatdate":
            guard let d = vals.first?.dateValue else { return .text("") }
            let pattern = vals.count >= 2 ? vals[1].displayText : "YYYY-MM-DD"
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = pattern
                .replacingOccurrences(of: "YYYY", with: "yyyy")
                .replacingOccurrences(of: "DD", with: "dd")
            return .text(df.string(from: d))

        case "year":
            guard let d = vals.first?.dateValue else { return .number(0) }
            return .number(Double(Calendar.current.component(.year, from: d)))

        case "month":
            guard let d = vals.first?.dateValue else { return .number(0) }
            return .number(Double(Calendar.current.component(.month, from: d)))

        case "day", "date":
            guard let d = vals.first?.dateValue else { return .number(0) }
            return .number(Double(Calendar.current.component(.day, from: d)))

        case "timestamp":
            guard let d = vals.first?.dateValue else { return .number(0) }
            return .number(Foundation.floor(d.timeIntervalSince1970 * 1000.0))

        case "fromtimestamp":
            guard let ms = vals.first?.numberValue else { return .null }
            return .date(Date(timeIntervalSince1970: ms / 1000.0))

        default:
            return .error("Unknown function '\(rawName)'")
        }
    }

    private static func flattenNumbers(_ values: [FormulaResultValue]) -> [Double] {
        var out: [Double] = []
        for v in values {
            if case .list(let arr) = v {
                out.append(contentsOf: flattenNumbers(arr))
            } else if let n = v.numberValue {
                out.append(n)
            }
        }
        return out
    }

    public static func parseFlexibleDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let iso = ISO8601DateFormatter()
        if let parsed = iso.date(from: trimmed) {
            return parsed
        }

        let patterns = ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy-MM-dd HH:mm", "MMM d, yyyy"]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for pat in patterns {
            df.dateFormat = pat
            if let parsed = df.date(from: trimmed) {
                return parsed
            }
        }
        return nil
    }
}

// MARK: - 7. Pure V2 Query, Grouping, Rollup, Summary & Export Engine

public enum DatabaseV2QueryEngine {

    // MARK: Compound Filter Matching

    public static func matchesFilterGroup(
        item: WorkspaceItem,
        group: FilterGroup,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:],
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> Bool {
        let activeRules = group.rules.filter(\.isActive)
        let activeSubgroups = group.subgroups.filter { !$0.isEmpty }
        if activeRules.isEmpty && activeSubgroups.isEmpty {
            return true
        }

        switch group.conjunction {
        case .and:
            for rule in activeRules {
                if !matchesFilterRule(
                    item: item,
                    rule: rule,
                    database: database,
                    config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase,
                    now: now
                ) {
                    return false
                }
            }
            for sub in activeSubgroups {
                if !matchesFilterGroup(
                    item: item,
                    group: sub,
                    database: database,
                    config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase,
                    now: now
                ) {
                    return false
                }
            }
            return true

        case .or:
            for rule in activeRules {
                if matchesFilterRule(
                    item: item,
                    rule: rule,
                    database: database,
                    config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase,
                    now: now
                ) {
                    return true
                }
            }
            for sub in activeSubgroups {
                if matchesFilterGroup(
                    item: item,
                    group: sub,
                    database: database,
                    config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase,
                    now: now
                ) {
                    return true
                }
            }
            return false
        }
    }

    public static func matchesFilterRule(
        item: WorkspaceItem,
        rule: FilterRule,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:],
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> Bool {
        guard rule.isEnabled else { return true }
        let extracted = extractFieldValue(
            field: rule.field,
            item: item,
            database: database,
            config: config,
            allDatabasesById: allDatabasesById,
            allItemsByDatabase: allItemsByDatabase,
            now: now
        )
        let expectedRaw = rule.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedLower = expectedRaw.lowercased()

        switch rule.op {
        case .isEmpty:
            return extracted.isEmptyValue
        case .isNotEmpty:
            return !extracted.isEmptyValue
        default:
            if expectedRaw.isEmpty { return true }
        }

        // Date-aware comparisons
        if case .date(let actualDate) = extracted,
           let expectedDate = resolveExpectedFilterDate(expectedRaw, now: now) {
            let cal = Calendar.current
            let aDay = cal.startOfDay(for: actualDate)
            let eDay = cal.startOfDay(for: expectedDate)
            switch rule.op {
            case .equals: return aDay == eDay
            case .notEquals: return aDay != eDay
            case .before, .lessThan: return aDay < eDay
            case .after, .greaterThan: return aDay > eDay
            case .onOrBefore, .lessThanOrEqual: return aDay <= eDay
            case .onOrAfter, .greaterThanOrEqual: return aDay >= eDay
            default: break
            }
        } else if extracted.isEmptyValue && [.before, .after, .onOrBefore, .onOrAfter, .greaterThan, .greaterThanOrEqual, .lessThan, .lessThanOrEqual].contains(rule.op) {
            return false
        }

        // Numeric comparisons
        if let actualNum = extracted.numberValue,
           let expectedNum = Double(expectedRaw),
           !(isNonNumericText(extracted)) {
            switch rule.op {
            case .equals: return abs(actualNum - expectedNum) < 1e-9
            case .notEquals: return abs(actualNum - expectedNum) >= 1e-9
            case .greaterThan: return actualNum > expectedNum
            case .greaterThanOrEqual: return actualNum >= expectedNum
            case .lessThan: return actualNum < expectedNum
            case .lessThanOrEqual: return actualNum <= expectedNum
            default: break
            }
        }

        // Boolean comparisons
        if case .boolean(let b) = extracted {
            let expectedBool = ["true", "1", "yes", "checked", "done"].contains(expectedLower)
            switch rule.op {
            case .equals: return b == expectedBool
            case .notEquals: return b != expectedBool
            default: break
            }
        }

        // List / Multi-select / Tags / Relations
        if case .list(let elements) = extracted {
            let texts = elements.map { $0.displayText.lowercased() }
            switch rule.op {
            case .equals:
                return texts.contains(expectedLower)
            case .notEquals:
                return !texts.contains(expectedLower)
            case .contains:
                return texts.contains { $0.contains(expectedLower) }
            case .notContains:
                return !texts.contains { $0.contains(expectedLower) }
            default:
                break
            }
        }

        let actualLower = extracted.displayText.lowercased()
        switch rule.op {
        case .equals:
            return actualLower == expectedLower
        case .notEquals:
            return actualLower != expectedLower
        case .contains:
            return actualLower.contains(expectedLower)
        case .notContains:
            return !actualLower.contains(expectedLower)
        case .startsWith:
            return actualLower.hasPrefix(expectedLower)
        case .endsWith:
            return actualLower.hasSuffix(expectedLower)
        default:
            return false
        }
    }

    private static func isNonNumericText(_ v: FormulaResultValue) -> Bool {
        if case .text(let s) = v {
            return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) == nil
        }
        return false
    }

    private static func resolveExpectedFilterDate(_ raw: String, now: Date) -> Date? {
        let lower = raw.lowercased()
        let cal = Calendar.current
        if lower == "today" { return cal.startOfDay(for: now) }
        if lower == "tomorrow" { return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) }
        if lower == "yesterday" { return cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now)) }
        return DatabaseFormulaEvaluator.parseFlexibleDate(raw)
    }

    // MARK: Unified Field Extraction

    public static func extractFieldValue(
        field: FilterFieldTarget,
        item: WorkspaceItem,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:],
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> FormulaResultValue {
        switch field {
        case .title:
            return item.title.isEmpty ? .null : .text(item.title)
        case .status:
            let colName = database.columns.first(where: { $0.id == item.columnId })?.name ?? ""
            return colName.isEmpty ? .null : .text(colName)
        case .priority:
            return item.priority == .none ? .null : .text(item.priority.displayName)
        case .dueDate:
            return item.dueDate.map { .date($0) } ?? .null
        case .isCompleted:
            return .boolean(item.isCompleted)
        case .isFlagged:
            return .boolean(item.isFlagged)
        case .tags:
            return item.tags.isEmpty ? .null : .list(item.tags.map { .text($0) })
        case .createdAt:
            return .date(item.createdAt)
        case .updatedAt:
            return .date(item.updatedAt)
        case .property(let propId):
            let schema = database.properties.first(where: { $0.id == propId })
            let rawVal = item.propertyValues[propId]
            // Support matching select by either option label or option UUID
            if case .select(let optId) = rawVal, let optId {
                let label = schema?.options.first(where: { $0.id == optId })?.label ?? optId.uuidString
                return .text(label)
            }
            if case .multiSelect(let optIds) = rawVal {
                if optIds.isEmpty { return .null }
                let labels = optIds.map { id in
                    schema?.options.first(where: { $0.id == id })?.label ?? id.uuidString
                }
                return .list(labels.map { .text($0) })
            }
            return DatabaseFormulaEvaluator.formulaValue(from: rawVal, schema: schema)
        case .formula(let formulaId):
            guard let spec = config.formulas.first(where: { $0.id == formulaId }) else {
                return .null
            }
            return DatabaseFormulaEvaluator.evaluate(
                expression: spec.expression,
                item: item,
                database: database,
                config: config,
                allItemsByDatabase: allItemsByDatabase,
                now: now,
                visitingFormulaIds: [formulaId]
            )
        case .relation(let relId):
            let targetIds = config.relatedItemIds(forItem: item.id, relationPropertyId: relId)
            guard !targetIds.isEmpty else { return .null }
            let targetDbId = config.relations.first(where: { $0.id == relId })?.targetDatabaseId ?? database.id
            let pool = allItemsByDatabase[targetDbId] ?? []
            let titles = targetIds.compactMap { tid in
                pool.first(where: { $0.id == tid })?.title ?? tid.uuidString
            }
            return .list(titles.map { .text($0) })
        case .rollup(let rollupId):
            guard let spec = config.rollups.first(where: { $0.id == rollupId }) else {
                return .null
            }
            let res = evaluateRollup(
                spec,
                forItem: item,
                database: database,
                config: config,
                allDatabasesById: allDatabasesById,
                allItemsByDatabase: allItemsByDatabase,
                now: now
            )
            if let num = res.numericValue {
                return .number(num)
            }
            return res.formattedValue.isEmpty ? .null : .text(res.formattedValue)
        }
    }

    // MARK: Query Pipeline (Search + ShowCompleted + Compound Filter + Multi-Sort)

    public static func queryItems(
        items: [WorkspaceItem],
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig,
        searchQuery: String = "",
        showCompleted: Bool = true,
        allDatabasesById: [UUID: WorkspaceDatabase] = [:],
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> [WorkspaceItem] {
        var filtered = items.filter { $0.databaseId == database.id }

        if !showCompleted {
            filtered = filtered.filter { !$0.isCompleted }
        }

        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            filtered = filtered.filter { item in
                if item.title.localizedCaseInsensitiveContains(trimmedSearch)
                    || item.notes.localizedCaseInsensitiveContains(trimmedSearch)
                    || item.tags.contains(where: { $0.localizedCaseInsensitiveContains(trimmedSearch) }) {
                    return true
                }
                for schema in database.properties {
                    if let val = item.propertyValues[schema.id],
                       val.displayText(schema: schema).localizedCaseInsensitiveContains(trimmedSearch) {
                        return true
                    }
                }
                return false
            }
        }

        if !config.filterGroup.isEmpty {
            filtered = filtered.filter { item in
                matchesFilterGroup(
                    item: item,
                    group: config.filterGroup,
                    database: database,
                    config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase,
                    now: now
                )
            }
        }

        return sortItems(
            filtered,
            rules: config.sortRules,
            database: database,
            config: config,
            allDatabasesById: allDatabasesById,
            allItemsByDatabase: allItemsByDatabase,
            now: now
        )
    }

    // MARK: Multi-Level Sorting

    public static func sortItems(
        _ items: [WorkspaceItem],
        rules: [SortRule],
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:],
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> [WorkspaceItem] {
        guard !rules.isEmpty else {
            return items.sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
        }

        let colOrderById = Dictionary(uniqueKeysWithValues: database.sortedColumns.enumerated().map { ($0.element.id, $0.offset) })

        return items.sorted { lhs, rhs in
            for rule in rules {
                let cmp = compareItems(
                    lhs,
                    rhs,
                    by: rule.field,
                    database: database,
                    colOrderById: colOrderById,
                    config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase,
                    now: now
                )
                if cmp != 0 {
                    // Always push nil/empty dates & numbers cleanly when sorting
                    return rule.ascending ? (cmp < 0) : (cmp > 0)
                }
            }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private static func compareItems(
        _ lhs: WorkspaceItem,
        _ rhs: WorkspaceItem,
        by field: FilterFieldTarget,
        database: WorkspaceDatabase,
        colOrderById: [UUID: Int],
        config: DatabaseAdvancedConfig,
        allDatabasesById: [UUID: WorkspaceDatabase],
        allItemsByDatabase: [UUID: [WorkspaceItem]],
        now: Date
    ) -> Int {
        switch field {
        case .priority:
            if lhs.priority == rhs.priority { return 0 }
            return lhs.priority < rhs.priority ? -1 : 1
        case .status:
            let lo = colOrderById[lhs.columnId] ?? Int.max
            let ro = colOrderById[rhs.columnId] ?? Int.max
            return lo == ro ? 0 : (lo < ro ? -1 : 1)
        case .isCompleted:
            if lhs.isCompleted == rhs.isCompleted { return 0 }
            return lhs.isCompleted ? 1 : -1
        case .isFlagged:
            if lhs.isFlagged == rhs.isFlagged { return 0 }
            return lhs.isFlagged ? 1 : -1
        case .dueDate:
            switch (lhs.dueDate, rhs.dueDate) {
            case (nil, nil): return 0
            case (nil, _?): return 1
            case (_?, nil): return -1
            case (let l?, let r?):
                return l == r ? 0 : (l < r ? -1 : 1)
            }
        default:
            let lv = extractFieldValue(
                field: field,
                item: lhs,
                database: database,
                config: config,
                allDatabasesById: allDatabasesById,
                allItemsByDatabase: allItemsByDatabase,
                now: now
            )
            let rv = extractFieldValue(
                field: field,
                item: rhs,
                database: database,
                config: config,
                allDatabasesById: allDatabasesById,
                allItemsByDatabase: allItemsByDatabase,
                now: now
            )
            if lv.isEmptyValue && rv.isEmptyValue { return 0 }
            if lv.isEmptyValue { return 1 }
            if rv.isEmptyValue { return -1 }

            if case .date(let ld) = lv, case .date(let rd) = rv {
                return ld == rd ? 0 : (ld < rd ? -1 : 1)
            }
            if let ln = lv.numberValue, let rn = rv.numberValue,
               !(isNonNumericText(lv) && isNonNumericText(rv)) {
                return abs(ln - rn) < 1e-9 ? 0 : (ln < rn ? -1 : 1)
            }
            let res = lv.displayText.localizedStandardCompare(rv.displayText)
            switch res {
            case .orderedAscending: return -1
            case .orderedDescending: return 1
            case .orderedSame: return 0
            }
        }
    }

    // MARK: Grouping Engine

    public static func groupItems(
        _ items: [WorkspaceItem],
        spec: GroupBySpec,
        database: WorkspaceDatabase,
        now: Date = Date()
    ) -> [DatabaseItemGroup] {
        switch spec.field {
        case .none:
            return [
                DatabaseItemGroup(
                    key: "all",
                    title: "All Items",
                    colorHex: database.colorHex,
                    items: items,
                    isCollapsed: false
                )
            ]

        case .status:
            let cols = spec.ascending ? database.sortedColumns : Array(database.sortedColumns.reversed())
            var buckets: [UUID: [WorkspaceItem]] = [:]
            for item in items {
                buckets[item.columnId, default: []].append(item)
            }
            var groups: [DatabaseItemGroup] = []
            for col in cols {
                let colItems = buckets[col.id] ?? []
                if spec.hideEmptyGroups && colItems.isEmpty { continue }
                let key = "status:\(col.id.uuidString)"
                groups.append(
                    DatabaseItemGroup(
                        key: key,
                        title: col.name,
                        colorHex: col.colorHex,
                        iconName: col.isCompletedStage ? "checkmark.circle.fill" : "circle.dotted",
                        items: colItems,
                        isCollapsed: spec.collapsedGroupKeys.contains(key),
                        stageColumnId: col.id
                    )
                )
            }
            return groups

        case .priority:
            let levels: [TaskPriority] = spec.ascending
                ? [.high, .medium, .low, .none]
                : [.none, .low, .medium, .high]
            let colors: [TaskPriority: String] = [
                .high: "#FF3B30",
                .medium: "#FF9500",
                .low: "#007AFF",
                .none: "#8E8E93"
            ]
            var buckets: [TaskPriority: [WorkspaceItem]] = [:]
            for item in items {
                buckets[item.priority, default: []].append(item)
            }
            var groups: [DatabaseItemGroup] = []
            for level in levels {
                let pItems = buckets[level] ?? []
                if spec.hideEmptyGroups && pItems.isEmpty { continue }
                let key = "priority:\(level.rawValue)"
                groups.append(
                    DatabaseItemGroup(
                        key: key,
                        title: level == .none ? "No Priority" : "\(level.displayName) Priority",
                        colorHex: colors[level] ?? "#8E8E93",
                        iconName: level.symbolName,
                        items: pItems,
                        isCollapsed: spec.collapsedGroupKeys.contains(key),
                        groupPriority: level
                    )
                )
            }
            return groups

        case .isCompleted:
            let openItems = items.filter { !$0.isCompleted }
            let doneItems = items.filter(\.isCompleted)
            let pairs: [(key: String, title: String, color: String, icon: String, list: [WorkspaceItem])] = spec.ascending
                ? [
                    ("comp:open", "In Progress", "#007AFF", "circle", openItems),
                    ("comp:done", "Completed", "#34C759", "checkmark.circle.fill", doneItems)
                ]
                : [
                    ("comp:done", "Completed", "#34C759", "checkmark.circle.fill", doneItems),
                    ("comp:open", "In Progress", "#007AFF", "circle", openItems)
                ]
            return pairs.compactMap { entry in
                if spec.hideEmptyGroups && entry.list.isEmpty { return nil }
                return DatabaseItemGroup(
                    key: entry.key,
                    title: entry.title,
                    colorHex: entry.color,
                    iconName: entry.icon,
                    items: entry.list,
                    isCollapsed: spec.collapsedGroupKeys.contains(entry.key)
                )
            }

        case .dueDate(let granularity):
            return groupByDueDate(items: items, granularity: granularity, spec: spec, now: now)

        case .tags:
            var tagMap: [String: [WorkspaceItem]] = [:]
            var untagged: [WorkspaceItem] = []
            for item in items {
                if item.tags.isEmpty {
                    untagged.append(item)
                } else {
                    for tag in item.tags {
                        tagMap[tag, default: []].append(item)
                    }
                }
            }
            let sortedTags = spec.ascending ? tagMap.keys.sorted() : tagMap.keys.sorted(by: >)
            var groups: [DatabaseItemGroup] = sortedTags.map { tag in
                let key = "tag:\(tag)"
                return DatabaseItemGroup(
                    key: key,
                    title: "#\(tag)",
                    colorHex: "#5856D6",
                    iconName: "tag.fill",
                    items: tagMap[tag] ?? [],
                    isCollapsed: spec.collapsedGroupKeys.contains(key)
                )
            }
            if !untagged.isEmpty || !spec.hideEmptyGroups {
                let key = "tag:_none"
                if !untagged.isEmpty {
                    groups.append(
                        DatabaseItemGroup(
                            key: key,
                            title: "No Tags",
                            colorHex: "#8E8E93",
                            iconName: "tag.slash",
                            items: untagged,
                            isCollapsed: spec.collapsedGroupKeys.contains(key)
                        )
                    )
                }
            }
            return groups

        case .property(let propId):
            guard let schema = database.properties.first(where: { $0.id == propId }) else {
                return [DatabaseItemGroup(key: "all", title: "All Items", items: items)]
            }
            return groupByCustomProperty(items: items, schema: schema, spec: spec)
        }
    }

    private static func groupByDueDate(
        items: [WorkspaceItem],
        granularity: DateGroupGranularity,
        spec: GroupBySpec,
        now: Date
    ) -> [DatabaseItemGroup] {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)

        if granularity == .relative {
            let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? startOfToday
            let endOfNext7 = cal.date(byAdding: .day, value: 8, to: startOfToday) ?? startOfToday
            var overdue: [WorkspaceItem] = []
            var today: [WorkspaceItem] = []
            var tomorrow: [WorkspaceItem] = []
            var upcoming: [WorkspaceItem] = []
            var later: [WorkspaceItem] = []
            var unscheduled: [WorkspaceItem] = []

            for item in items {
                guard let due = item.dueDate else {
                    unscheduled.append(item)
                    continue
                }
                let day = cal.startOfDay(for: due)
                if day < startOfToday && !item.isCompleted {
                    overdue.append(item)
                } else if day == startOfToday {
                    today.append(item)
                } else if day == startOfTomorrow {
                    tomorrow.append(item)
                } else if day < endOfNext7 {
                    upcoming.append(item)
                } else {
                    later.append(item)
                }
            }

            let defs: [(String, String, String, [WorkspaceItem])] = [
                ("date:overdue", "Overdue", "#FF3B30", overdue),
                ("date:today", "Today", "#E5A900", today),
                ("date:tomorrow", "Tomorrow", "#FF9500", tomorrow),
                ("date:next7", "Next 7 Days", "#007AFF", upcoming),
                ("date:later", "Later", "#34C759", later),
                ("date:none", "No Date", "#8E8E93", unscheduled)
            ]
            let ordered = spec.ascending ? defs : Array(defs.reversed())
            return ordered.compactMap { key, title, color, bucket in
                if spec.hideEmptyGroups && bucket.isEmpty { return nil }
                return DatabaseItemGroup(
                    key: key,
                    title: title,
                    colorHex: color,
                    iconName: "calendar",
                    items: bucket,
                    isCollapsed: spec.collapsedGroupKeys.contains(key)
                )
            }
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        switch granularity {
        case .day: df.dateFormat = "yyyy-MM-dd"
        case .week: df.dateFormat = "YYYY-'W'ww"
        case .month: df.dateFormat = "yyyy-MM"
        case .year: df.dateFormat = "yyyy"
        case .relative: df.dateFormat = "yyyy-MM-dd"
        }

        var keyed: [String: [WorkspaceItem]] = [:]
        var noDate: [WorkspaceItem] = []
        for item in items {
            if let due = item.dueDate {
                keyed[df.string(from: due), default: []].append(item)
            } else {
                noDate.append(item)
            }
        }
        let sortedKeys = spec.ascending ? keyed.keys.sorted() : keyed.keys.sorted(by: >)
        var groups: [DatabaseItemGroup] = sortedKeys.map { k in
            let gKey = "date:\(k)"
            return DatabaseItemGroup(
                key: gKey,
                title: k,
                colorHex: "#007AFF",
                iconName: "calendar",
                items: keyed[k] ?? [],
                isCollapsed: spec.collapsedGroupKeys.contains(gKey)
            )
        }
        if !noDate.isEmpty {
            let gKey = "date:none"
            groups.append(
                DatabaseItemGroup(
                    key: gKey,
                    title: "No Date",
                    colorHex: "#8E8E93",
                    iconName: "calendar.badge.exclamationmark",
                    items: noDate,
                    isCollapsed: spec.collapsedGroupKeys.contains(gKey)
                )
            )
        }
        return groups
    }

    private static func groupByCustomProperty(
        items: [WorkspaceItem],
        schema: DatabasePropertySchema,
        spec: GroupBySpec
    ) -> [DatabaseItemGroup] {
        switch schema.type {
        case .select, .multiSelect:
            let opts = spec.ascending ? schema.options : Array(schema.options.reversed())
            var byOpt: [UUID: [WorkspaceItem]] = [:]
            var unassigned: [WorkspaceItem] = []
            for item in items {
                switch item.propertyValues[schema.id] {
                case .select(let optId?):
                    byOpt[optId, default: []].append(item)
                case .multiSelect(let optIds) where !optIds.isEmpty:
                    for oid in optIds {
                        byOpt[oid, default: []].append(item)
                    }
                default:
                    unassigned.append(item)
                }
            }
            var groups: [DatabaseItemGroup] = []
            for opt in opts {
                let bucket = byOpt[opt.id] ?? []
                if spec.hideEmptyGroups && bucket.isEmpty { continue }
                let gKey = "prop:\(schema.id.uuidString):\(opt.id.uuidString)"
                let assignVal: PropertyValue = schema.type == .select ? .select(opt.id) : .multiSelect([opt.id])
                groups.append(
                    DatabaseItemGroup(
                        key: gKey,
                        title: opt.label,
                        colorHex: opt.colorHex,
                        iconName: schema.type.iconName,
                        items: bucket,
                        isCollapsed: spec.collapsedGroupKeys.contains(gKey),
                        defaultPropertyAssignment: (schema.id, assignVal)
                    )
                )
            }
            if !unassigned.isEmpty || !spec.hideEmptyGroups {
                if !(spec.hideEmptyGroups && unassigned.isEmpty) {
                    let gKey = "prop:\(schema.id.uuidString):_empty"
                    groups.append(
                        DatabaseItemGroup(
                            key: gKey,
                            title: "No \(schema.name)",
                            colorHex: "#8E8E93",
                            iconName: schema.type.iconName,
                            items: unassigned,
                            isCollapsed: spec.collapsedGroupKeys.contains(gKey)
                        )
                    )
                }
            }
            return groups

        case .checkbox:
            var checked: [WorkspaceItem] = []
            var unchecked: [WorkspaceItem] = []
            for item in items {
                if case .checkbox(true) = item.propertyValues[schema.id] {
                    checked.append(item)
                } else {
                    unchecked.append(item)
                }
            }
            let defs: [(String, String, String, Bool, [WorkspaceItem])] = spec.ascending
                ? [
                    ("prop:\(schema.id.uuidString):true", "\(schema.name): Yes", "#34C759", true, checked),
                    ("prop:\(schema.id.uuidString):false", "\(schema.name): No", "#8E8E93", false, unchecked)
                ]
                : [
                    ("prop:\(schema.id.uuidString):false", "\(schema.name): No", "#8E8E93", false, unchecked),
                    ("prop:\(schema.id.uuidString):true", "\(schema.name): Yes", "#34C759", true, checked)
                ]
            return defs.compactMap { key, title, color, flag, bucket in
                if spec.hideEmptyGroups && bucket.isEmpty { return nil }
                return DatabaseItemGroup(
                    key: key,
                    title: title,
                    colorHex: color,
                    iconName: flag ? "checkmark.square.fill" : "square",
                    items: bucket,
                    isCollapsed: spec.collapsedGroupKeys.contains(key),
                    defaultPropertyAssignment: (schema.id, .checkbox(flag))
                )
            }

        default:
            var byText: [String: [WorkspaceItem]] = [:]
            var emptyBucket: [WorkspaceItem] = []
            for item in items {
                let text = item.propertyValues[schema.id]?.displayText(schema: schema).trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if text.isEmpty {
                    emptyBucket.append(item)
                } else {
                    byText[text, default: []].append(item)
                }
            }
            let sortedKeys = spec.ascending ? byText.keys.sorted() : byText.keys.sorted(by: >)
            var groups: [DatabaseItemGroup] = sortedKeys.map { k in
                let gKey = "prop:\(schema.id.uuidString):\(k)"
                return DatabaseItemGroup(
                    key: gKey,
                    title: k,
                    colorHex: "#007AFF",
                    iconName: schema.type.iconName,
                    items: byText[k] ?? [],
                    isCollapsed: spec.collapsedGroupKeys.contains(gKey)
                )
            }
            if !emptyBucket.isEmpty {
                let gKey = "prop:\(schema.id.uuidString):_empty"
                groups.append(
                    DatabaseItemGroup(
                        key: gKey,
                        title: "Empty",
                        colorHex: "#8E8E93",
                        iconName: schema.type.iconName,
                        items: emptyBucket,
                        isCollapsed: spec.collapsedGroupKeys.contains(gKey)
                    )
                )
            }
            return groups
        }
    }

    // MARK: Column Summary & Rollup Aggregation

    public static func computeSummary(
        items: [WorkspaceItem],
        field: FilterFieldTarget,
        function: DatabaseSummaryFunction,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:],
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> ColumnSummaryResult {
        if function == .none {
            return ColumnSummaryResult(field: field, function: .none, numericValue: nil, formattedValue: "")
        }

        let total = items.count
        let extracted = items.map {
            extractFieldValue(
                field: field,
                item: $0,
                database: database,
                config: config,
                allDatabasesById: allDatabasesById,
                allItemsByDatabase: allItemsByDatabase,
                now: now
            )
        }

        switch function {
        case .none:
            return ColumnSummaryResult(field: field, function: .none, numericValue: nil, formattedValue: "")

        case .countAll:
            return ColumnSummaryResult(field: field, function: function, numericValue: Double(total), formattedValue: "\(total)")

        case .countValues:
            let filled = extracted.filter { !$0.isEmptyValue }.count
            return ColumnSummaryResult(field: field, function: function, numericValue: Double(filled), formattedValue: "\(filled)")

        case .countEmpty:
            let empty = extracted.filter(\.isEmptyValue).count
            return ColumnSummaryResult(field: field, function: function, numericValue: Double(empty), formattedValue: "\(empty)")

        case .countUnique:
            var uniques = Set<String>()
            for v in extracted where !v.isEmptyValue {
                if case .list(let arr) = v {
                    for el in arr where !el.isEmptyValue {
                        uniques.insert(el.displayText.lowercased())
                    }
                } else {
                    uniques.insert(v.displayText.lowercased())
                }
            }
            return ColumnSummaryResult(field: field, function: function, numericValue: Double(uniques.count), formattedValue: "\(uniques.count)")

        case .percentNotEmpty:
            guard total > 0 else {
                return ColumnSummaryResult(field: field, function: function, numericValue: 0, formattedValue: "0%")
            }
            let pct = Double(extracted.filter { !$0.isEmptyValue }.count) / Double(total) * 100.0
            return ColumnSummaryResult(field: field, function: function, numericValue: pct, formattedValue: formatPercent(pct))

        case .percentEmpty:
            guard total > 0 else {
                return ColumnSummaryResult(field: field, function: function, numericValue: 0, formattedValue: "0%")
            }
            let pct = Double(extracted.filter(\.isEmptyValue).count) / Double(total) * 100.0
            return ColumnSummaryResult(field: field, function: function, numericValue: pct, formattedValue: formatPercent(pct))

        case .checkedCount:
            let count = items.enumerated().filter { idx, item in
                if field == .isCompleted { return item.isCompleted }
                return extracted[idx].boolValue
            }.count
            return ColumnSummaryResult(field: field, function: function, numericValue: Double(count), formattedValue: "\(count)")

        case .uncheckedCount:
            let count = items.enumerated().filter { idx, item in
                if field == .isCompleted { return !item.isCompleted }
                return !extracted[idx].boolValue
            }.count
            return ColumnSummaryResult(field: field, function: function, numericValue: Double(count), formattedValue: "\(count)")

        case .checkedPercent:
            guard total > 0 else {
                return ColumnSummaryResult(field: field, function: function, numericValue: 0, formattedValue: "0%")
            }
            let checked = items.enumerated().filter { idx, item in
                if field == .isCompleted { return item.isCompleted }
                return extracted[idx].boolValue
            }.count
            let pct = Double(checked) / Double(total) * 100.0
            return ColumnSummaryResult(field: field, function: function, numericValue: pct, formattedValue: formatPercent(pct))

        case .sum, .average, .median, .min, .max, .range:
            let nums = extracted.compactMap { v -> Double? in
                guard !v.isEmptyValue, case .number(let n) = v else {
                    return v.isEmptyValue ? nil : v.numberValue
                }
                return n
            }
            guard !nums.isEmpty else {
                return ColumnSummaryResult(field: field, function: function, numericValue: 0, formattedValue: "0")
            }
            let val: Double
            switch function {
            case .sum:
                val = nums.reduce(0, +)
            case .average:
                val = nums.reduce(0, +) / Double(nums.count)
            case .median:
                let sorted = nums.sorted()
                let mid = sorted.count / 2
                val = (sorted.count % 2 == 1) ? sorted[mid] : ((sorted[mid - 1] + sorted[mid]) / 2.0)
            case .min:
                val = nums.min() ?? 0
            case .max:
                val = nums.max() ?? 0
            case .range:
                val = (nums.max() ?? 0) - (nums.min() ?? 0)
            default:
                val = 0
            }
            let formatted = FormulaResultValue.number(val).formatted(using: .automatic)
            return ColumnSummaryResult(field: field, function: function, numericValue: val, formattedValue: formatted)
        }
    }

    public static func evaluateRollup(
        _ rollup: RollupPropertySpec,
        forItem item: WorkspaceItem,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig,
        allDatabasesById: [UUID: WorkspaceDatabase],
        allItemsByDatabase: [UUID: [WorkspaceItem]],
        now: Date = Date()
    ) -> ColumnSummaryResult {
        guard let relation = config.relations.first(where: { $0.id == rollup.relationPropertyId }) else {
            return ColumnSummaryResult(field: rollup.targetField, function: rollup.aggregation, numericValue: nil, formattedValue: "")
        }
        let targetIds = Set(config.relatedItemIds(forItem: item.id, relationPropertyId: relation.id))
        let targetDb = allDatabasesById[relation.targetDatabaseId] ?? database
        let candidatePool = allItemsByDatabase[relation.targetDatabaseId] ?? []
        let relatedItems = candidatePool.filter { targetIds.contains($0.id) }

        return computeSummary(
            items: relatedItems,
            field: rollup.targetField,
            function: rollup.aggregation,
            database: targetDb,
            config: DatabaseAdvancedConfig(),
            allDatabasesById: allDatabasesById,
            allItemsByDatabase: allItemsByDatabase,
            now: now
        )
    }

    // MARK: Timeline Schedule Resolution & Cycle-Safe Dependency Validation

    public static func resolvedTimelineSpan(
        for item: WorkspaceItem,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig
    ) -> TimelineScheduleSpan? {
        if let explicit = config.timelineSpan(forItem: item.id) {
            return explicit
        }
        let startPropDate: Date? = config.timelineStartPropertyId.flatMap { pid in
            if case .date(let d?) = item.propertyValues[pid] { return d }
            return nil
        }
        let endPropDate: Date? = config.timelineEndPropertyId.flatMap { pid in
            if case .date(let d?) = item.propertyValues[pid] { return d }
            return nil
        }
        if let s = startPropDate {
            return TimelineScheduleSpan(startDate: s, endDate: endPropDate ?? item.dueDate ?? s)
        }
        if let due = item.dueDate {
            return TimelineScheduleSpan(startDate: due, endDate: endPropDate ?? due)
        }
        return nil
    }

    /// Topological cycle check ensuring `fromItemId -> toItemId` does not introduce a dependency cycle.
    public static func canAddDependency(
        from sourceId: UUID,
        to targetId: UUID,
        existing: [TimelineDependencyEdge]
    ) -> Bool {
        guard sourceId != targetId else { return false }
        var adjacency: [UUID: Set<UUID>] = [:]
        for edge in existing {
            adjacency[edge.fromItemId, default: []].insert(edge.toItemId)
        }
        if adjacency[sourceId]?.contains(targetId) == true {
            return false
        }
        // Check if `sourceId` is already reachable from `targetId`
        var visited = Set<UUID>()
        var stack: [UUID] = [targetId]
        while let curr = stack.popLast() {
            if curr == sourceId { return false }
            if visited.insert(curr).inserted {
                if let nexts = adjacency[curr] {
                    stack.append(contentsOf: nexts)
                }
            }
        }
        return true
    }

    // MARK: CSV & Markdown Table Exporter

    public static func exportCSV(
        database: WorkspaceDatabase,
        items: [WorkspaceItem],
        config: DatabaseAdvancedConfig,
        allDatabasesById: [UUID: WorkspaceDatabase] = [:],
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:]
    ) -> String {
        let visibleProps = database.properties.filter(\.isVisibleInTable)
        let visibleFormulas = config.formulas.filter(\.isVisibleInTable)
        let visibleRollups = config.rollups.filter(\.isVisibleInTable)

        var headers = ["Title", "Status", "Priority", "Completed", "Due Date", "Tags"]
        headers.append(contentsOf: visibleProps.map(\.name))
        headers.append(contentsOf: visibleFormulas.map(\.name))
        headers.append(contentsOf: visibleRollups.map(\.name))

        var lines: [String] = [headers.map(escapeCSVField).joined(separator: ",")]
        let df = ISO8601DateFormatter()

        for item in items {
            let statusName = database.columns.first(where: { $0.id == item.columnId })?.name ?? ""
            var row: [String] = [
                item.title,
                statusName,
                item.priority.displayName,
                item.isCompleted ? "true" : "false",
                item.dueDate.map { df.string(from: $0) } ?? "",
                item.tags.joined(separator: "; ")
            ]
            for prop in visibleProps {
                row.append(item.propertyValues[prop.id]?.displayText(schema: prop) ?? "")
            }
            for formula in visibleFormulas {
                let v = DatabaseFormulaEvaluator.evaluate(
                    expression: formula.expression,
                    item: item,
                    database: database,
                    config: config,
                    allItemsByDatabase: allItemsByDatabase
                )
                row.append(v.formatted(using: formula.format))
            }
            for rollup in visibleRollups {
                let r = evaluateRollup(
                    rollup,
                    forItem: item,
                    database: database,
                    config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase
                )
                row.append(r.formattedValue)
            }
            lines.append(row.map(escapeCSVField).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    public static func exportMarkdown(
        database: WorkspaceDatabase,
        items: [WorkspaceItem],
        config: DatabaseAdvancedConfig,
        allDatabasesById: [UUID: WorkspaceDatabase] = [:],
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:]
    ) -> String {
        let visibleProps = database.properties.filter(\.isVisibleInTable)
        let visibleFormulas = config.formulas.filter(\.isVisibleInTable)
        let visibleRollups = config.rollups.filter(\.isVisibleInTable)

        var headers = ["Done", "Title", "Status", "Priority", "Due Date"]
        headers.append(contentsOf: visibleProps.map(\.name))
        headers.append(contentsOf: visibleFormulas.map(\.name))
        headers.append(contentsOf: visibleRollups.map(\.name))

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"

        var out: [String] = [
            "# \(database.title)",
            "",
            "| " + headers.map(escapeMarkdownCell).joined(separator: " | ") + " |",
            "| " + headers.map { _ in "---" }.joined(separator: " | ") + " |"
        ]

        for item in items {
            let statusName = database.columns.first(where: { $0.id == item.columnId })?.name ?? ""
            var cells: [String] = [
                item.isCompleted ? "[x]" : "[ ]",
                item.title,
                statusName,
                item.priority == .none ? "-" : item.priority.displayName,
                item.dueDate.map { df.string(from: $0) } ?? "-"
            ]
            for prop in visibleProps {
                let text = item.propertyValues[prop.id]?.displayText(schema: prop) ?? ""
                cells.append(text.isEmpty ? "-" : text)
            }
            for formula in visibleFormulas {
                let v = DatabaseFormulaEvaluator.evaluate(
                    expression: formula.expression,
                    item: item,
                    database: database,
                    config: config,
                    allItemsByDatabase: allItemsByDatabase
                )
                let text = v.formatted(using: formula.format)
                cells.append(text.isEmpty ? "-" : text)
            }
            for rollup in visibleRollups {
                let r = evaluateRollup(
                    rollup,
                    forItem: item,
                    database: database,
                    config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase
                )
                cells.append(r.formattedValue.isEmpty ? "-" : r.formattedValue)
            }
            out.append("| " + cells.map(escapeMarkdownCell).joined(separator: " | ") + " |")
        }

        return out.joined(separator: "\n")
    }

    private static func escapeCSVField(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return raw
    }

    private static func escapeMarkdownCell(_ raw: String) -> String {
        raw.replacingOccurrences(of: "|", with: "\\|")
           .replacingOccurrences(of: "\n", with: " ")
    }

    private static func formatPercent(_ pct: Double) -> String {
        if abs(pct.rounded() - pct) < 0.05 {
            return "\(Int(pct.rounded()))%"
        }
        return String(format: "%.1f%%", pct)
    }
}

// MARK: - 8. SQLite `advanced_config_json` & `parent_page_id` Persistence Extensions

/// Dedicated thread-safe persistence helper reading and writing `DatabaseAdvancedConfig`
/// into `workspace_databases.advanced_config_json` (with graceful `metadata` fallback if needed).
public struct DatabaseAdvancedConfigRepository: Sendable {
    public let database: DatabaseManager

    public init(database: DatabaseManager) {
        self.database = database
    }

    private static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        return enc
    }

    private static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return dec
    }

    private static func metadataFallbackKey(for databaseId: UUID) -> String {
        "workspace.db_v2_config.\(databaseId.uuidString)"
    }

    public func fetchConfig(databaseId: UUID) throws -> DatabaseAdvancedConfig {
        let decoder = Self.makeDecoder()
        return try database.perform { conn in
            let cols = try conn.query("PRAGMA table_info(workspace_databases);") { $0.string(1) }
            if cols.contains("advanced_config_json") {
                if let rawJSON = try conn.queryOne(
                    "SELECT advanced_config_json FROM workspace_databases WHERE id = ?;",
                    params: [.uuid(databaseId)],
                    map: { $0.optionalString(0) }
                ) ?? nil {
                    let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, trimmed != "{}",
                       let data = trimmed.data(using: .utf8),
                       let decoded = try? decoder.decode(DatabaseAdvancedConfig.self, from: data) {
                        return decoded
                    }
                }
            }
            if let fallbackBlob = try conn.queryOne(
                "SELECT value FROM metadata WHERE key = ?;",
                params: [.text(Self.metadataFallbackKey(for: databaseId))],
                map: { $0.blob(0) }
            ) ?? nil,
               let decoded = try? decoder.decode(DatabaseAdvancedConfig.self, from: fallbackBlob) {
                return decoded
            }
            return DatabaseAdvancedConfig()
        }
    }

    public func saveConfig(_ config: DatabaseAdvancedConfig, forDatabase databaseId: UUID) throws {
        var mutable = config
        mutable.updatedAt = Date()
        let data = try Self.makeEncoder().encode(mutable)
        let jsonString = String(data: data, encoding: .utf8) ?? "{}"

        try database.inTransaction { conn in
            let cols = try conn.query("PRAGMA table_info(workspace_databases);") { $0.string(1) }
            if cols.contains("advanced_config_json") {
                let updated = try conn.run(
                    "UPDATE workspace_databases SET advanced_config_json = ?, updated_at = ? WHERE id = ?;",
                    params: [.text(jsonString), .date(mutable.updatedAt), .uuid(databaseId)]
                )
                if updated == 0 {
                    try conn.run(
                        "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                        params: [.text(Self.metadataFallbackKey(for: databaseId)), .blob(data)]
                    )
                }
            } else {
                try conn.run(
                    "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                    params: [.text(Self.metadataFallbackKey(for: databaseId)), .blob(data)]
                )
            }
        }
    }

    public func fetchAllConfigs() throws -> [UUID: DatabaseAdvancedConfig] {
        let decoder = Self.makeDecoder()
        return try database.perform { conn in
            var map: [UUID: DatabaseAdvancedConfig] = [:]
            let cols = try conn.query("PRAGMA table_info(workspace_databases);") { $0.string(1) }
            if cols.contains("advanced_config_json") {
                let rows: [(UUID, String)] = try conn.query(
                    "SELECT id, advanced_config_json FROM workspace_databases;"
                ) { row in
                    (try row.uuid(0), row.string(1))
                }
                for (id, json) in rows {
                    let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty,
                       let data = trimmed.data(using: .utf8),
                       let decoded = try? decoder.decode(DatabaseAdvancedConfig.self, from: data) {
                        map[id] = decoded
                    } else {
                        map[id] = DatabaseAdvancedConfig()
                    }
                }
            }
            return map
        }
    }

    public func parentPageId(forDatabase databaseId: UUID) throws -> UUID? {
        try database.perform { conn in
            let cols = try conn.query("PRAGMA table_info(workspace_databases);") { $0.string(1) }
            guard cols.contains("parent_page_id") else { return nil }
            return try conn.queryOne(
                "SELECT parent_page_id FROM workspace_databases WHERE id = ?;",
                params: [.uuid(databaseId)],
                map: { $0.optionalUUID(0) }
            ) ?? nil
        }
    }

    public func setParentPageId(_ pageId: UUID?, forDatabase databaseId: UUID) throws {
        try database.inTransaction { conn in
            let cols = try conn.query("PRAGMA table_info(workspace_databases);") { $0.string(1) }
            guard cols.contains("parent_page_id") else { return }
            try conn.run(
                "UPDATE workspace_databases SET parent_page_id = ?, updated_at = ? WHERE id = ?;",
                params: [.optionalUUID(pageId), .date(Date()), .uuid(databaseId)]
            )
        }
    }
}

public extension WorkspaceRepository {
    func fetchAdvancedConfig(databaseId: UUID) throws -> DatabaseAdvancedConfig {
        try DatabaseAdvancedConfigRepository(database: database).fetchConfig(databaseId: databaseId)
    }

    func saveAdvancedConfig(_ config: DatabaseAdvancedConfig, forDatabase databaseId: UUID) throws {
        try DatabaseAdvancedConfigRepository(database: database).saveConfig(config, forDatabase: databaseId)
    }

    func fetchAllAdvancedConfigs() throws -> [UUID: DatabaseAdvancedConfig] {
        try DatabaseAdvancedConfigRepository(database: database).fetchAllConfigs()
    }

    func parentPageId(forDatabase databaseId: UUID) throws -> UUID? {
        try DatabaseAdvancedConfigRepository(database: database).parentPageId(forDatabase: databaseId)
    }

    func setParentPageId(_ pageId: UUID?, forDatabase databaseId: UUID) throws {
        try DatabaseAdvancedConfigRepository(database: database).setParentPageId(pageId, forDatabase: databaseId)
    }
}

public extension WorkspaceDatabase {
    /// Convenience initializer accepting `defaultView:` alias alongside `defaultViewType:`.
    init(
        id: UUID = UUID(),
        title: String,
        icon: String = "rectangle.split.3x1",
        colorHex: String = "#007AFF",
        folderId: UUID? = nil,
        columns: [KanbanColumn] = WorkspaceDatabase.defaultColumns(),
        properties: [DatabasePropertySchema] = [],
        views: [DatabaseViewConfig] = WorkspaceDatabase.defaultViews(),
        defaultView: DatabaseViewType,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.init(
            id: id,
            title: title,
            icon: icon,
            colorHex: colorHex,
            folderId: folderId,
            columns: columns,
            properties: properties,
            views: views,
            defaultViewType: defaultView,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

