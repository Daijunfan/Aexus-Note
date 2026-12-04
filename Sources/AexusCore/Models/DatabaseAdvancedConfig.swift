import Foundation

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

    public mutating func ensureViewTabs(for database: WorkspaceDatabase) {
        if viewTabs.isEmpty {
            viewTabs = Self.defaultSixViewTabs(defaultType: DatabaseViewTypeV2(database.defaultViewType)).map { tab in
                var seeded = tab
                seeded.id = CrossLinkIDCodec.resolveUUID("database-view:\(database.id.uuidString):\(tab.viewType.rawValue)")
                return seeded
            }
            guard let first = viewTabs.first else { return }
            activeViewTabId = first.id
            activeViewType = first.viewType
            if columnSummaries.isEmpty { columnSummaries = first.columnSummaries }
            synchronizeActiveViewTab()
        } else if !viewTabs.contains(where: { $0.id == activeViewTabId }), let first = viewTabs.first {
            activateViewTab(first)
        }
    }

    public mutating func activateViewTab(_ tab: SavedDatabaseViewTab) {
        activeViewTabId = tab.id
        activeViewType = tab.viewType
        filterGroup = tab.filterGroup
        sortRules = tab.sortRules
        groupBy = tab.groupBy
        columnSummaries = tab.columnSummaries
        timelineScale = tab.timelineScale
        columnWidths = tab.columnWidths
    }

    public mutating func synchronizeActiveViewTab() {
        guard let index = viewTabs.firstIndex(where: { $0.id == activeViewTabId }) else { return }
        viewTabs[index].viewType = activeViewType
        viewTabs[index].filterGroup = filterGroup
        viewTabs[index].sortRules = sortRules
        viewTabs[index].groupBy = groupBy
        viewTabs[index].columnSummaries = columnSummaries
        viewTabs[index].timelineScale = timelineScale
        viewTabs[index].columnWidths = columnWidths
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

