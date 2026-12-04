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
        case .title: return "doc.text"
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

    private enum CodingKeys: String, CodingKey { case id, field, op, value, isEnabled }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        field = try c.decode(FilterFieldTarget.self, forKey: .field)
        op = try c.decode(DatabaseFilterOperator.self, forKey: .op)
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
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

    private enum CodingKeys: String, CodingKey { case id, field, ascending }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        field = try c.decode(FilterFieldTarget.self, forKey: .field)
        ascending = try c.decodeIfPresent(Bool.self, forKey: .ascending) ?? true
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
        try database.readTransaction { try Self.fetchConfig(databaseId: databaseId, on: $0) }
    }

    internal static func fetchConfig(databaseId: UUID, on conn: DatabaseConnection) throws -> DatabaseAdvancedConfig {
        let decoder = Self.makeDecoder()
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

    public func saveConfig(_ config: DatabaseAdvancedConfig, forDatabase databaseId: UUID) throws {
        var mutable = config
        mutable.updatedAt = Date()
        let data = try Self.makeEncoder().encode(mutable)
        let jsonString = String(data: data, encoding: .utf8) ?? "{}"

        try database.inTransaction { conn in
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
        }
    }

    public func fetchAllConfigs() throws -> [UUID: DatabaseAdvancedConfig] {
        let decoder = Self.makeDecoder()
        return try database.read { conn in
            var map: [UUID: DatabaseAdvancedConfig] = [:]
            let rows: [(UUID, String)] = try conn.query(
                "SELECT id, advanced_config_json FROM workspace_databases;"
            ) { row in
                (try row.uuid(0), row.string(1))
            }
            for (id, json) in rows {
                let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, trimmed != "{}",
                   let data = trimmed.data(using: .utf8),
                   let decoded = try? decoder.decode(DatabaseAdvancedConfig.self, from: data) {
                    map[id] = decoded
                } else {
                    map[id] = DatabaseAdvancedConfig()
                }
            }
            return map
        }
    }

    public func parentPageId(forDatabase databaseId: UUID) throws -> UUID? {
        try database.read { conn in
            try conn.queryOne(
                "SELECT parent_page_id FROM workspace_databases WHERE id = ?;",
                params: [.uuid(databaseId)],
                map: { $0.optionalUUID(0) }
            ) ?? nil
        }
    }

    public func setParentPageId(_ pageId: UUID?, forDatabase databaseId: UUID) throws {
        try database.inTransaction { conn in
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

