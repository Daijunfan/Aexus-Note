import Foundation

// MARK: - 7. Pure V2 Query, Grouping, Rollup, Summary & Export Engine

public enum DatabaseV2QueryEngine {

    /// One immutable set of query inputs shared by filtering and sorting.
    private struct PreparedQueryContext {
        let database: WorkspaceDatabase
        let config: DatabaseAdvancedConfig
        let allDatabasesById: [UUID: WorkspaceDatabase]
        let allItemsByDatabase: [UUID: [WorkspaceItem]]
        let now: Date
        let calendar: Calendar
        private let propertiesById: [UUID: DatabasePropertySchema]
        private let columnNamesById: [UUID: String]

        init(
            database: WorkspaceDatabase,
            config: DatabaseAdvancedConfig,
            allDatabasesById: [UUID: WorkspaceDatabase],
            allItemsByDatabase: [UUID: [WorkspaceItem]],
            now: Date
        ) {
            self.database = database
            self.config = config
            self.allDatabasesById = allDatabasesById
            self.allItemsByDatabase = allItemsByDatabase
            self.now = now
            self.calendar = .current

            var properties: [UUID: DatabasePropertySchema] = [:]
            properties.reserveCapacity(database.properties.count)
            for property in database.properties where properties[property.id] == nil {
                properties[property.id] = property
            }
            self.propertiesById = properties

            var columns: [UUID: String] = [:]
            columns.reserveCapacity(database.columns.count)
            for column in database.columns where columns[column.id] == nil {
                columns[column.id] = column.name
            }
            self.columnNamesById = columns
        }

        func value(for field: FilterFieldTarget, item: WorkspaceItem) -> FormulaResultValue {
            switch field {
            case .property(let id):
                return DatabaseV2QueryEngine.extractPropertyValue(
                    item.propertyValues[id], schema: propertiesById[id]
                )
            case .status:
                let name = columnNamesById[item.columnId] ?? ""
                return name.isEmpty ? .null : .text(name)
            default:
                return DatabaseV2QueryEngine.extractFieldValue(
                    field: field, item: item, database: database, config: config,
                    allDatabasesById: allDatabasesById,
                    allItemsByDatabase: allItemsByDatabase, now: now
                )
            }
        }
    }

    /// Prepared nodes belong to one query snapshot; lazy date parsing is never shared across queries.
    private struct PreparedFilterGroup {
        let conjunction: FilterConjunction
        let rules: [PreparedFilterRule]
        let subgroups: [PreparedFilterGroup]

        init(_ group: FilterGroup) {
            conjunction = group.conjunction
            rules = group.rules.filter(\.isActive).map(PreparedFilterRule.init)
            subgroups = group.subgroups.filter { !$0.isEmpty }.map(PreparedFilterGroup.init)
        }

        func matches(_ item: WorkspaceItem, context: PreparedQueryContext) -> Bool {
            guard !rules.isEmpty || !subgroups.isEmpty else { return true }
            switch conjunction {
            case .and:
                for rule in rules where !rule.matches(item, context: context) { return false }
                for group in subgroups where !group.matches(item, context: context) { return false }
                return true
            case .or:
                for rule in rules where rule.matches(item, context: context) { return true }
                for group in subgroups where group.matches(item, context: context) { return true }
                return false
            }
        }
    }

    private final class PreparedFilterRule {
        private enum ExpectedDay {
            case unresolved
            case resolved(Date?)
        }

        let rule: FilterRule
        let expectedRaw: String
        let expectedLower: String
        let expectedNumber: Double?
        let expectedBool: Bool
        private var expectedDay: ExpectedDay = .unresolved

        init(_ rule: FilterRule) {
            self.rule = rule
            let raw = rule.value.trimmingCharacters(in: .whitespacesAndNewlines)
            expectedRaw = raw
            expectedLower = raw.lowercased()
            expectedNumber = Double(raw)
            expectedBool = ["true", "1", "yes", "checked", "done"].contains(raw.lowercased())
        }

        private func dateOperand(in context: PreparedQueryContext) -> Date? {
            switch expectedDay {
            case .resolved(let date):
                return date
            case .unresolved:
                let date = DatabaseV2QueryEngine.resolveExpectedFilterDate(expectedRaw, now: context.now)
                    .map { context.calendar.startOfDay(for: $0) }
                expectedDay = .resolved(date)
                return date
            }
        }

        func matches(_ item: WorkspaceItem, context: PreparedQueryContext) -> Bool {
            guard rule.isEnabled else { return true }
            let extracted = context.value(for: rule.field, item: item)

            switch rule.op {
            case .isEmpty:
                return extracted.isEmptyValue
            case .isNotEmpty:
                return !extracted.isEmptyValue
            default:
                if expectedRaw.isEmpty { return true }
            }

            if case .date(let actualDate) = extracted, let expectedDate = dateOperand(in: context) {
                let actualDay = context.calendar.startOfDay(for: actualDate)
                switch rule.op {
                case .equals: return actualDay == expectedDate
                case .notEquals: return actualDay != expectedDate
                case .before, .lessThan: return actualDay < expectedDate
                case .after, .greaterThan: return actualDay > expectedDate
                case .onOrBefore, .lessThanOrEqual: return actualDay <= expectedDate
                case .onOrAfter, .greaterThanOrEqual: return actualDay >= expectedDate
                default: break
                }
            } else if extracted.isEmptyValue {
                switch rule.op {
                case .before, .after, .onOrBefore, .onOrAfter,
                     .greaterThan, .greaterThanOrEqual, .lessThan, .lessThanOrEqual:
                    return false
                default: break
                }
            }

            // A text value has numberValue exactly when its trimmed Double conversion succeeds.
            if let actualNumber = extracted.numberValue, let expectedNumber {
                switch rule.op {
                case .equals: return abs(actualNumber - expectedNumber) < 1e-9
                case .notEquals: return abs(actualNumber - expectedNumber) >= 1e-9
                case .greaterThan: return actualNumber > expectedNumber
                case .greaterThanOrEqual: return actualNumber >= expectedNumber
                case .lessThan: return actualNumber < expectedNumber
                case .lessThanOrEqual: return actualNumber <= expectedNumber
                default: break
                }
            }

            if case .boolean(let actual) = extracted {
                switch rule.op {
                case .equals: return actual == expectedBool
                case .notEquals: return actual != expectedBool
                default: break
                }
            }

            if case .list(let elements) = extracted {
                switch rule.op {
                case .equals:
                    return elements.contains { $0.displayText.lowercased() == expectedLower }
                case .notEquals:
                    return !elements.contains { $0.displayText.lowercased() == expectedLower }
                case .contains:
                    return elements.contains { $0.displayText.lowercased().contains(expectedLower) }
                case .notContains:
                    return !elements.contains { $0.displayText.lowercased().contains(expectedLower) }
                default: break
                }
            }

            let actualLower = extracted.displayText.lowercased()
            switch rule.op {
            case .equals: return actualLower == expectedLower
            case .notEquals: return actualLower != expectedLower
            case .contains: return actualLower.contains(expectedLower)
            case .notContains: return !actualLower.contains(expectedLower)
            case .startsWith: return actualLower.hasPrefix(expectedLower)
            case .endsWith: return actualLower.hasSuffix(expectedLower)
            default: return false
            }
        }
    }

    /// Typed values are resolved once per row/column; formatted text is only produced if compared.
    private final class PreparedSortValue {
        let isEmpty: Bool
        let date: Date?
        let number: Double?
        private let value: FormulaResultValue
        private var cachedText: String?

        init(_ value: FormulaResultValue) {
            self.value = value
            self.isEmpty = value.isEmptyValue
            self.number = value.numberValue
            if case .date(let date) = value { self.date = date } else { self.date = nil }
        }

        var text: String {
            if let cachedText { return cachedText }
            let result = value.displayText
            cachedText = result
            return result
        }
    }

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
        let context = PreparedQueryContext(
            database: database, config: config, allDatabasesById: allDatabasesById,
            allItemsByDatabase: allItemsByDatabase, now: now
        )
        return PreparedFilterGroup(group).matches(item, context: context)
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
        let context = PreparedQueryContext(
            database: database, config: config, allDatabasesById: allDatabasesById,
            allItemsByDatabase: allItemsByDatabase, now: now
        )
        return PreparedFilterRule(rule).matches(item, context: context)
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
            return extractPropertyValue(
                item.propertyValues[propId],
                schema: database.properties.first(where: { $0.id == propId })
            )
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

    private static func extractPropertyValue(
        _ rawValue: PropertyValue?, schema: DatabasePropertySchema?
    ) -> FormulaResultValue {
        if case .select(let optionId) = rawValue, let optionId {
            let label = schema?.options.first(where: { $0.id == optionId })?.label ?? optionId.uuidString
            return .text(label)
        }
        if case .multiSelect(let optionIds) = rawValue {
            if optionIds.isEmpty { return .null }
            let labels = optionIds.map { id in
                schema?.options.first(where: { $0.id == id })?.label ?? id.uuidString
            }
            return .list(labels.map { .text($0) })
        }
        return DatabaseFormulaEvaluator.formulaValue(from: rawValue, schema: schema)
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
        let context = PreparedQueryContext(
            database: database, config: config, allDatabasesById: allDatabasesById,
            allItemsByDatabase: allItemsByDatabase, now: now
        )
        let filter = config.filterGroup.isEmpty ? nil : PreparedFilterGroup(config.filterGroup)
        let search = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var filtered: [WorkspaceItem] = []
        filtered.reserveCapacity(items.count)

        for item in items {
            guard item.databaseId == database.id else { continue }
            if !showCompleted && item.isCompleted { continue }
            if !search.isEmpty && !matchesSearch(search, item: item, database: database) { continue }
            if let filter, !filter.matches(item, context: context) { continue }
            filtered.append(item)
        }
        return sortPreparedItems(filtered, rules: config.sortRules, context: context)
    }

    private static func matchesSearch(
        _ search: String, item: WorkspaceItem, database: WorkspaceDatabase
    ) -> Bool {
        if item.title.localizedCaseInsensitiveContains(search)
            || item.notes.localizedCaseInsensitiveContains(search)
            || item.tags.contains(where: { $0.localizedCaseInsensitiveContains(search) }) {
            return true
        }
        for schema in database.properties {
            if let value = item.propertyValues[schema.id],
               value.displayText(schema: schema).localizedCaseInsensitiveContains(search) {
                return true
            }
        }
        return false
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
        let context = PreparedQueryContext(
            database: database, config: config, allDatabasesById: allDatabasesById,
            allItemsByDatabase: allItemsByDatabase, now: now
        )
        return sortPreparedItems(items, rules: rules, context: context)
    }

    private static func sortPreparedItems(
        _ items: [WorkspaceItem], rules: [SortRule], context: PreparedQueryContext
    ) -> [WorkspaceItem] {
        guard !rules.isEmpty else {
            return items.sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
        }

        let colOrderById = Dictionary(
            uniqueKeysWithValues: context.database.sortedColumns.enumerated().map { ($0.element.id, $0.offset) }
        )
        // A secondary column is allocated/evaluated only when earlier keys tie.
        var columns: [[PreparedSortValue?]?] = Array(repeating: nil, count: rules.count)
        func resolvedValue(_ row: Int, rule: Int) -> PreparedSortValue {
            if let value = columns[rule]?[row] { return value }
            let value = PreparedSortValue(context.value(for: rules[rule].field, item: items[row]))
            if columns[rule] == nil {
                columns[rule] = Array(repeating: nil, count: items.count)
            }
            columns[rule]?[row] = value
            return value
        }

        return items.indices.sorted { left, right in
            let lhs = items[left]
            let rhs = items[right]
            for (index, rule) in rules.enumerated() {
                let comparison: Int
                switch rule.field {
                case .priority, .status, .isCompleted, .isFlagged, .dueDate:
                    comparison = compareItems(
                        lhs, rhs, by: rule.field, database: context.database,
                        colOrderById: colOrderById, config: context.config,
                        allDatabasesById: context.allDatabasesById,
                        allItemsByDatabase: context.allItemsByDatabase, now: context.now
                    )
                default:
                    comparison = comparePreparedSortValues(
                        resolvedValue(left, rule: index), resolvedValue(right, rule: index)
                    )
                }
                if comparison != 0 { return rule.ascending ? comparison < 0 : comparison > 0 }
            }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }.map { items[$0] }
    }

    private static func comparePreparedSortValues(_ lhs: PreparedSortValue, _ rhs: PreparedSortValue) -> Int {
        if lhs.isEmpty && rhs.isEmpty { return 0 }
        if lhs.isEmpty { return 1 }
        if rhs.isEmpty { return -1 }
        if let left = lhs.date, let right = rhs.date {
            return left == right ? 0 : (left < right ? -1 : 1)
        }
        if let left = lhs.number, let right = rhs.number {
            return abs(left - right) < 1e-9 ? 0 : (left < right ? -1 : 1)
        }
        switch lhs.text.localizedStandardCompare(rhs.text) {
        case .orderedAscending: return -1
        case .orderedDescending: return 1
        case .orderedSame: return 0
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
            return compareResolvedSortValues(lv, rv)
        }
    }

    @inline(__always)
    private static func compareResolvedSortValues(_ lv: FormulaResultValue, _ rv: FormulaResultValue) -> Int {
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
        switch lv.displayText.localizedStandardCompare(rv.displayText) {
        case .orderedAscending: return -1
        case .orderedDescending: return 1
        case .orderedSame: return 0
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

