import Foundation
import CoreGraphics

// MARK: - 1. Multi-View V2 Presentation Types (6 Views including Timeline)

public enum DatabaseViewTypeV2: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case list, board, table, calendar, gallery, timeline

    public var id: String { rawValue }
    public var displayName: String { meta.name }
    public var compactLabel: String { meta.compact }
    public var systemImage: String { meta.icon }
    public var legacyViewType: DatabaseViewType? { meta.legacy }

    private var meta: (name: String, compact: String, icon: String, legacy: DatabaseViewType?) {
        switch self {
        case .list: return ("List", "List", "list.bullet", .list)
        case .board: return ("Board", "Board", "rectangle.split.3x1", .board)
        case .table: return ("Table", "Table", "tablecells", .table)
        case .calendar: return ("Calendar", "Cal", "calendar", .calendar)
        case .gallery: return ("Gallery", "Cards", "square.grid.2x2", .gallery)
        case .timeline: return ("Timeline", "Gantt", "chart.bar.xaxis", nil)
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
}

// MARK: - 2. Field Targets, Compound Filters, Multi-Level Sorts & Grouping

public enum FilterConjunction: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case and, or
    public var id: String { rawValue }
    public var displayName: String { self == .and ? "And" : "Or" }
}

public enum DatabaseFilterOperator: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case equals = "is", notEquals = "is_not", contains = "contains", notContains = "not_contains"
    case startsWith = "starts_with", endsWith = "ends_with", isEmpty = "empty", isNotEmpty = "not_empty"
    case greaterThan = "gt", greaterThanOrEqual = "gte", lessThan = "lt", lessThanOrEqual = "lte"
    case before = "before", after = "after", onOrBefore = "on_or_before", onOrAfter = "on_or_after"

    public var id: String { rawValue }
    public var requiresValueOperand: Bool { self != .isEmpty && self != .isNotEmpty }

    public var displayName: String {
        switch self {
        case .equals: return "is"; case .notEquals: return "is not"
        case .contains: return "contains"; case .notContains: return "does not contain"
        case .startsWith: return "starts with"; case .endsWith: return "ends with"
        case .isEmpty: return "is empty"; case .isNotEmpty: return "is not empty"
        case .greaterThan: return ">"; case .greaterThanOrEqual: return "≥"
        case .lessThan: return "<"; case .lessThanOrEqual: return "≤"
        case .before: return "is before"; case .after: return "is after"
        case .onOrBefore: return "is on or before"; case .onOrAfter: return "is on or after"
        }
    }

    public static func supportedOperators(for propertyType: PropertyType?) -> [DatabaseFilterOperator] {
        guard let propertyType else { return Self.allCases }
        switch propertyType {
        case .text, .url: return [.contains, .notContains, .equals, .notEquals, .startsWith, .endsWith, .isEmpty, .isNotEmpty]
        case .number: return [.equals, .notEquals, .greaterThan, .greaterThanOrEqual, .lessThan, .lessThanOrEqual, .isEmpty, .isNotEmpty]
        case .select: return [.equals, .notEquals, .isEmpty, .isNotEmpty]
        case .multiSelect: return [.contains, .notContains, .isEmpty, .isNotEmpty]
        case .date: return [.equals, .before, .after, .onOrBefore, .onOrAfter, .isEmpty, .isNotEmpty]
        case .checkbox: return [.equals, .notEquals]
        }
    }
}

public typealias FilterOperatorV2 = DatabaseFilterOperator

public enum FilterFieldTarget: Codable, Hashable, Sendable, Identifiable {
    case title, status, priority, dueDate, isCompleted, isFlagged, tags, createdAt, updatedAt
    case property(UUID), formula(UUID), relation(UUID), rollup(UUID)

    public var id: String { storageKey }
    public static func customProperty(_ id: UUID) -> FilterFieldTarget { .property(id) }

    private var builtinMeta: (key: String, name: String, icon: String)? {
        switch self {
        case .title: return ("title", "Title", "doc.text")
        case .status: return ("status", "Status", "circle.dashed")
        case .priority: return ("priority", "Priority", "exclamationmark.circle")
        case .dueDate: return ("dueDate", "Due Date", "calendar")
        case .isCompleted: return ("isCompleted", "Completed", "checkmark.circle")
        case .isFlagged: return ("isFlagged", "Flagged", "flag")
        case .tags: return ("tags", "Tags", "tag")
        case .createdAt: return ("createdAt", "Created", "clock")
        case .updatedAt: return ("updatedAt", "Updated", "clock.arrow.circlepath")
        case .property, .formula, .relation, .rollup: return nil
        }
    }

    public var storageKey: String {
        if let m = builtinMeta { return "builtin:\(m.key)" }
        switch self {
        case .property(let id): return "prop:\(id.uuidString)"
        case .formula(let id): return "formula:\(id.uuidString)"
        case .relation(let id): return "relation:\(id.uuidString)"
        case .rollup(let id): return "rollup:\(id.uuidString)"
        default: return "builtin:title"
        }
    }

    public init(storageKey: String) {
        let bare = storageKey.hasPrefix("builtin:") ? String(storageKey.dropFirst(8)) : storageKey
        switch bare {
        case "title": self = .title; return
        case "status": self = .status; return
        case "priority": self = .priority; return
        case "dueDate": self = .dueDate; return
        case "isCompleted": self = .isCompleted; return
        case "isFlagged": self = .isFlagged; return
        case "tags": self = .tags; return
        case "createdAt": self = .createdAt; return
        case "updatedAt": self = .updatedAt; return
        default: break
        }
        if storageKey.hasPrefix("prop:"), let id = UUID(uuidString: String(storageKey.dropFirst(5))) { self = .property(id); return }
        if storageKey.hasPrefix("formula:"), let id = UUID(uuidString: String(storageKey.dropFirst(8))) { self = .formula(id); return }
        if storageKey.hasPrefix("relation:"), let id = UUID(uuidString: String(storageKey.dropFirst(9))) { self = .relation(id); return }
        if storageKey.hasPrefix("rollup:"), let id = UUID(uuidString: String(storageKey.dropFirst(7))) { self = .rollup(id); return }
        if let rawUUID = UUID(uuidString: storageKey) { self = .property(rawUUID); return }
        self = .title
    }

    public init(from decoder: Decoder) throws { self.init(storageKey: try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(storageKey) }

    public func displayName(in database: WorkspaceDatabase, config: DatabaseAdvancedConfig? = nil) -> String {
        if let m = builtinMeta { return m.name }
        switch self {
        case .property(let id): return database.properties.first(where: { $0.id == id })?.name ?? "Property"
        case .formula(let id): return config?.formulas.first(where: { $0.id == id })?.name ?? "Formula"
        case .relation(let id): return config?.relations.first(where: { $0.id == id })?.name ?? "Relation"
        case .rollup(let id): return config?.rollups.first(where: { $0.id == id })?.name ?? "Rollup"
        default: return "Title"
        }
    }

    public func iconName(in database: WorkspaceDatabase) -> String {
        if let m = builtinMeta { return m.icon }
        switch self {
        case .property(let id): return database.properties.first(where: { $0.id == id })?.type.iconName ?? "square.grid.2x2"
        case .formula: return "function"
        case .relation: return "arrow.up.right.square"
        case .rollup: return "magnifyingglass.circle"
        default: return "doc.text"
        }
    }
}

public struct FilterRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID, field: FilterFieldTarget, op: DatabaseFilterOperator, value: String, isEnabled: Bool

    public init(id: UUID = UUID(), field: FilterFieldTarget, op: DatabaseFilterOperator = .contains, value: String = "", isEnabled: Bool = true) {
        self.id = id; self.field = field; self.op = op; self.value = value; self.isEnabled = isEnabled
    }
    public init(id: UUID = UUID(), propertyId: UUID, op: DatabaseFilterOperator = .equals, value: String = "", isEnabled: Bool = true) {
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

    public var isActive: Bool { isEnabled && (!op.requiresValueOperand || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
}

public struct FilterGroup: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID, conjunction: FilterConjunction, rules: [FilterRule], subgroups: [FilterGroup]

    public init(id: UUID = UUID(), conjunction: FilterConjunction = .and, rules: [FilterRule] = [], subgroups: [FilterGroup] = []) {
        self.id = id; self.conjunction = conjunction; self.rules = rules; self.subgroups = subgroups
    }

    private enum CodingKeys: String, CodingKey { case id, conjunction, rules, subgroups }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        conjunction = try c.decodeIfPresent(FilterConjunction.self, forKey: .conjunction) ?? .and
        rules = try c.decodeIfPresent([FilterRule].self, forKey: .rules) ?? []
        subgroups = try c.decodeIfPresent([FilterGroup].self, forKey: .subgroups) ?? []
    }

    public var isEmpty: Bool { activeRuleCount == 0 }
    public var activeRuleCount: Int { rules.filter(\.isActive).count + subgroups.reduce(0) { $0 + $1.activeRuleCount } }
}

public struct SortRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID, field: FilterFieldTarget, ascending: Bool

    public init(id: UUID = UUID(), field: FilterFieldTarget, ascending: Bool = true) { self.id = id; self.field = field; self.ascending = ascending }
    public init(id: UUID = UUID(), propertyId: UUID, ascending: Bool = true) { self.init(id: id, field: .property(propertyId), ascending: ascending) }

    private enum CodingKeys: String, CodingKey { case id, field, ascending }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        field = try c.decode(FilterFieldTarget.self, forKey: .field)
        ascending = try c.decodeIfPresent(Bool.self, forKey: .ascending) ?? true
    }
}

public enum DateGroupGranularity: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case relative, day, week, month, year
    public var id: String { rawValue }
    public var displayName: String { rawValue.capitalized }
}

public enum GroupByField: Codable, Hashable, Sendable, Identifiable {
    case none, status, priority, isCompleted, dueDate(DateGroupGranularity), tags, property(UUID)

    public var id: String { storageKey }
    public var isEnabled: Bool { if case .none = self { return false }; return true }

    public var storageKey: String {
        switch self {
        case .none: return "none"; case .status: return "status"; case .priority: return "priority"
        case .isCompleted: return "isCompleted"; case .tags: return "tags"
        case .dueDate(let gran): return "dueDate:\(gran.rawValue)"
        case .property(let id): return "prop:\(id.uuidString)"
        }
    }

    public init(storageKey: String) {
        switch storageKey {
        case "", "none": self = .none; return
        case "status": self = .status; return
        case "priority": self = .priority; return
        case "isCompleted": self = .isCompleted; return
        case "tags": self = .tags; return
        case "dueDate": self = .dueDate(.relative); return
        default: break
        }
        if storageKey.hasPrefix("dueDate:") { self = .dueDate(DateGroupGranularity(rawValue: String(storageKey.dropFirst(8))) ?? .relative); return }
        if storageKey.hasPrefix("prop:"), let id = UUID(uuidString: String(storageKey.dropFirst(5))) { self = .property(id); return }
        if let id = UUID(uuidString: storageKey) { self = .property(id); return }
        self = .none
    }

    public init(from decoder: Decoder) throws { self.init(storageKey: try decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(storageKey) }

    public func displayName(in database: WorkspaceDatabase) -> String {
        switch self {
        case .none: return "None"; case .status: return "Status"; case .priority: return "Priority"
        case .isCompleted: return "Completion"; case .tags: return "Tags"
        case .dueDate(let g): return "Due Date (\(g.displayName))"
        case .property(let id): return database.properties.first(where: { $0.id == id })?.name ?? "Property"
        }
    }
}

public struct GroupBySpec: Codable, Hashable, Sendable {
    public var field: GroupByField, ascending: Bool, hideEmptyGroups: Bool, collapsedGroupKeys: Set<String>

    public init(field: GroupByField = .none, ascending: Bool = true, hideEmptyGroups: Bool = false, collapsedGroupKeys: Set<String> = []) {
        self.field = field; self.ascending = ascending; self.hideEmptyGroups = hideEmptyGroups; self.collapsedGroupKeys = collapsedGroupKeys
    }

    private enum CodingKeys: String, CodingKey { case field, ascending, hideEmptyGroups, collapsedGroupKeys }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        field = try c.decodeIfPresent(GroupByField.self, forKey: .field) ?? .none
        ascending = try c.decodeIfPresent(Bool.self, forKey: .ascending) ?? true
        hideEmptyGroups = try c.decodeIfPresent(Bool.self, forKey: .hideEmptyGroups) ?? false
        collapsedGroupKeys = try c.decodeIfPresent(Set<String>.self, forKey: .collapsedGroupKeys) ?? []
    }
}

public struct DatabaseItemGroup: Identifiable, Equatable, Sendable {
    public var id: String { key }
    public let key: String, title: String, colorHex: String, iconName: String?, items: [WorkspaceItem]
    public let isCollapsed: Bool, stageColumnId: UUID?, groupPriority: TaskPriority?
    public let defaultPropertyAssignment: (propertyId: UUID, value: PropertyValue)?

    public init(
        key: String, title: String, colorHex: String = "#8E8E93", iconName: String? = nil, items: [WorkspaceItem],
        isCollapsed: Bool = false, stageColumnId: UUID? = nil, groupPriority: TaskPriority? = nil,
        defaultPropertyAssignment: (propertyId: UUID, value: PropertyValue)? = nil
    ) {
        self.key = key; self.title = title; self.colorHex = colorHex; self.iconName = iconName; self.items = items
        self.isCollapsed = isCollapsed; self.stageColumnId = stageColumnId
        self.groupPriority = groupPriority; self.defaultPropertyAssignment = defaultPropertyAssignment
    }

    public static func == (lhs: DatabaseItemGroup, rhs: DatabaseItemGroup) -> Bool {
        lhs.key == rhs.key && lhs.title == rhs.title && lhs.colorHex == rhs.colorHex && lhs.iconName == rhs.iconName
            && lhs.items == rhs.items && lhs.isCollapsed == rhs.isCollapsed
            && lhs.stageColumnId == rhs.stageColumnId && lhs.groupPriority == rhs.groupPriority
    }
}

// MARK: - 3. Column Summary & Rollup Aggregation Specs

public enum DatabaseSummaryFunction: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case none, countAll = "count", countValues = "count_values", countUnique = "count_unique"
    case countEmpty = "empty", percentNotEmpty = "percent_filled", percentEmpty = "percent_empty"
    case checkedCount = "checked", uncheckedCount = "unchecked", checkedPercent = "checked_percent"
    case sum = "sum", average = "average", median = "median", min = "min", max = "max", range = "range"

    public var id: String { rawValue }
    public var displayName: String { meta.name }
    public var shortLabel: String { meta.short }

    private var meta: (name: String, short: String) {
        switch self {
        case .none: return ("None", ""); case .countAll: return ("Count all", "Count")
        case .countValues: return ("Count values", "Filled"); case .countUnique: return ("Count unique", "Unique")
        case .countEmpty: return ("Count empty", "Empty"); case .percentNotEmpty: return ("Percent not empty", "Filled")
        case .percentEmpty: return ("Percent empty", "Empty"); case .checkedCount: return ("Checked", "Done")
        case .uncheckedCount: return ("Unchecked", "Open"); case .checkedPercent: return ("Percent checked", "Done")
        case .sum: return ("Sum", "Sum"); case .average: return ("Average", "Avg")
        case .median: return ("Median", "Med"); case .min: return ("Min", "Min")
        case .max: return ("Max", "Max"); case .range: return ("Range", "Range")
        }
    }
}

public struct ColumnSummarySpec: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID, field: FilterFieldTarget, function: DatabaseSummaryFunction
    public init(id: UUID = UUID(), field: FilterFieldTarget, function: DatabaseSummaryFunction) {
        self.id = id; self.field = field; self.function = function
    }
}

public struct ColumnSummaryResult: Equatable, Sendable {
    public let field: FilterFieldTarget, function: DatabaseSummaryFunction, numericValue: Double?, formattedValue: String
    public var labelAndValue: String { function == .none ? "" : "\(function.shortLabel) \(formattedValue)" }
}

// MARK: - 8. SQLite `advanced_config_json` & `parent_page_id` Persistence Extensions

public struct DatabaseAdvancedConfigRepository: Sendable {
    public let database: DatabaseManager
    public init(database: DatabaseManager) { self.database = database }

    private static func makeEncoder() -> JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }
    private static func makeDecoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }
    private static func metadataFallbackKey(for databaseId: UUID) -> String { "workspace.db_v2_config.\(databaseId.uuidString)" }

    private static func decodeConfig(_ rawJSON: String, using decoder: JSONDecoder) -> DatabaseAdvancedConfig? {
        let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "{}", let data = trimmed.data(using: .utf8) else { return nil }
        return try? decoder.decode(DatabaseAdvancedConfig.self, from: data)
    }

    public func fetchConfig(databaseId: UUID) throws -> DatabaseAdvancedConfig {
        try database.readTransaction { try Self.fetchConfig(databaseId: databaseId, on: $0) }
    }

    internal static func fetchConfig(databaseId: UUID, on conn: DatabaseConnection) throws -> DatabaseAdvancedConfig {
        let decoder = Self.makeDecoder()
        if let rawJSON = try conn.queryOne("SELECT advanced_config_json FROM workspace_databases WHERE id = ?;", params: [.uuid(databaseId)], map: { $0.optionalString(0) }) ?? nil,
           let decoded = decodeConfig(rawJSON, using: decoder) { return decoded }
        if let blob = try conn.queryOne("SELECT value FROM metadata WHERE key = ?;", params: [.text(metadataFallbackKey(for: databaseId))], map: { $0.blob(0) }) ?? nil,
           let decoded = try? decoder.decode(DatabaseAdvancedConfig.self, from: blob) { return decoded }
        return DatabaseAdvancedConfig()
    }

    public func saveConfig(_ config: DatabaseAdvancedConfig, forDatabase databaseId: UUID) throws {
        var mutable = config; mutable.updatedAt = Date()
        let data = try Self.makeEncoder().encode(mutable), jsonString = String(data: data, encoding: .utf8) ?? "{}"
        try database.inTransaction { conn in
            let updated = try conn.run("UPDATE workspace_databases SET advanced_config_json = ?, updated_at = ? WHERE id = ?;", params: [.text(jsonString), .date(mutable.updatedAt), .uuid(databaseId)])
            if updated == 0 {
                try conn.run("INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;", params: [.text(Self.metadataFallbackKey(for: databaseId)), .blob(data)])
            }
        }
    }

    public func fetchAllConfigs() throws -> [UUID: DatabaseAdvancedConfig] {
        let decoder = Self.makeDecoder()
        return try database.read { conn in
            let rows: [(UUID, String)] = try conn.query("SELECT id, advanced_config_json FROM workspace_databases;") { (try $0.uuid(0), $0.string(1)) }
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.0, Self.decodeConfig($0.1, using: decoder) ?? DatabaseAdvancedConfig()) })
        }
    }

    public func parentPageId(forDatabase databaseId: UUID) throws -> UUID? {
        try database.read { try $0.queryOne("SELECT parent_page_id FROM workspace_databases WHERE id = ?;", params: [.uuid(databaseId)], map: { $0.optionalUUID(0) }) ?? nil }
    }

    public func setParentPageId(_ pageId: UUID?, forDatabase databaseId: UUID) throws {
        try database.inTransaction { try $0.run("UPDATE workspace_databases SET parent_page_id = ?, updated_at = ? WHERE id = ?;", params: [.optionalUUID(pageId), .date(Date()), .uuid(databaseId)]) }
    }
}

public extension WorkspaceRepository {
    func fetchAdvancedConfig(databaseId: UUID) throws -> DatabaseAdvancedConfig { try DatabaseAdvancedConfigRepository(database: database).fetchConfig(databaseId: databaseId) }
    func saveAdvancedConfig(_ config: DatabaseAdvancedConfig, forDatabase databaseId: UUID) throws { try DatabaseAdvancedConfigRepository(database: database).saveConfig(config, forDatabase: databaseId) }
    func fetchAllAdvancedConfigs() throws -> [UUID: DatabaseAdvancedConfig] { try DatabaseAdvancedConfigRepository(database: database).fetchAllConfigs() }
    func parentPageId(forDatabase databaseId: UUID) throws -> UUID? { try DatabaseAdvancedConfigRepository(database: database).parentPageId(forDatabase: databaseId) }
    func setParentPageId(_ pageId: UUID?, forDatabase databaseId: UUID) throws { try DatabaseAdvancedConfigRepository(database: database).setParentPageId(pageId, forDatabase: databaseId) }
}

public extension WorkspaceDatabase {
    init(
        id: UUID = UUID(), title: String, icon: String = "rectangle.split.3x1", colorHex: String = "#007AFF",
        folderId: UUID? = nil, columns: [KanbanColumn] = WorkspaceDatabase.defaultColumns(),
        properties: [DatabasePropertySchema] = [], views: [DatabaseViewConfig] = WorkspaceDatabase.defaultViews(),
        defaultView: DatabaseViewType, createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.init(id: id, title: title, icon: icon, colorHex: colorHex, folderId: folderId, columns: columns, properties: properties, views: views, defaultViewType: defaultView, createdAt: createdAt, updatedAt: updatedAt)
    }
}
