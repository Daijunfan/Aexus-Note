import Foundation

// MARK: - Pure V2 Query, Grouping, Rollup, Summary & Export Engine

public enum DatabaseV2QueryEngine {

    private struct PreparedQueryContext {
        let database: WorkspaceDatabase, config: DatabaseAdvancedConfig
        let allDatabasesById: [UUID: WorkspaceDatabase], allItemsByDatabase: [UUID: [WorkspaceItem]]
        let now: Date, calendar = Calendar.current
        let propertiesById: [UUID: DatabasePropertySchema]
        private let columnNamesById: [UUID: String]
        private let optionLabelsByPropId: [UUID: [UUID: String]]
        private let itemTitlesByDbId: [UUID: [UUID: String]]

        init(database: WorkspaceDatabase, config: DatabaseAdvancedConfig, allDatabasesById: [UUID: WorkspaceDatabase], allItemsByDatabase: [UUID: [WorkspaceItem]], now: Date) {
            self.database = database; self.config = config
            self.allDatabasesById = allDatabasesById; self.allItemsByDatabase = allItemsByDatabase; self.now = now
            self.propertiesById = Dictionary(database.properties.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.columnNamesById = Dictionary(database.columns.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            var optLabels: [UUID: [UUID: String]] = [:]
            for (id, prop) in self.propertiesById where !prop.options.isEmpty {
                optLabels[id] = Dictionary(prop.options.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
            }
            self.optionLabelsByPropId = optLabels
            if config.relations.isEmpty {
                self.itemTitlesByDbId = [:]
            } else {
                var titles: [UUID: [UUID: String]] = [:]
                for (dbId, dbItems) in allItemsByDatabase {
                    titles[dbId] = Dictionary(dbItems.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
                }
                self.itemTitlesByDbId = titles
            }
        }

        func value(for field: FilterFieldTarget, item: WorkspaceItem) -> FormulaResultValue {
            switch field {
            case .property(let id):
                let rawValue = item.propertyValues[id]
                if case .select(let optionId?) = rawValue {
                    return .text(optionLabelsByPropId[id]?[optionId] ?? optionId.uuidString)
                }
                if case .multiSelect(let optionIds) = rawValue {
                    guard !optionIds.isEmpty else { return .null }
                    let labels = optionLabelsByPropId[id]
                    return .list(optionIds.map { .text(labels?[$0] ?? $0.uuidString) })
                }
                return DatabaseFormulaEvaluator.formulaValue(from: rawValue, schema: propertiesById[id])
            case .status:
                let name = columnNamesById[item.columnId] ?? ""
                return name.isEmpty ? .null : .text(name)
            case .relation(let relId):
                let targetIds = config.relatedItemIds(forItem: item.id, relationPropertyId: relId)
                guard !targetIds.isEmpty else { return .null }
                let targetDbId = config.relations.first { $0.id == relId }?.targetDatabaseId ?? database.id
                let lookup = itemTitlesByDbId[targetDbId]
                return .list(targetIds.map { .text(lookup?[$0] ?? $0.uuidString) })
            default:
                return DatabaseV2QueryEngine.extractFieldValue(field: field, item: item, database: database, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase, now: now)
            }
        }
    }

    private struct PreparedFilterGroup {
        let conjunction: FilterConjunction
        let rules: [PreparedFilterRule], subgroups: [PreparedFilterGroup]

        init(_ group: FilterGroup) {
            conjunction = group.conjunction
            rules = group.rules.filter(\.isActive).map(PreparedFilterRule.init)
            subgroups = group.subgroups.filter { !$0.isEmpty }.map(PreparedFilterGroup.init)
        }

        func matches(_ item: WorkspaceItem, context: PreparedQueryContext) -> Bool {
            guard !rules.isEmpty || !subgroups.isEmpty else { return true }
            return conjunction == .and
                ? rules.allSatisfy { $0.matches(item, context: context) } && subgroups.allSatisfy { $0.matches(item, context: context) }
                : rules.contains { $0.matches(item, context: context) } || subgroups.contains { $0.matches(item, context: context) }
        }
    }

    private final class PreparedFilterRule {
        let rule: FilterRule
        let expectedRaw: String, expectedLower: String
        let expectedNumber: Double?, expectedBool: Bool
        private var expectedDay: Date??

        init(_ rule: FilterRule) {
            self.rule = rule
            let raw = rule.value.trimmingCharacters(in: .whitespacesAndNewlines)
            expectedRaw = raw; expectedLower = raw.lowercased()
            expectedNumber = Double(raw)
            expectedBool = ["true", "1", "yes", "checked", "done"].contains(expectedLower)
        }

        private func dateOperand(in context: PreparedQueryContext) -> Date? {
            if let resolved = expectedDay { return resolved }
            let date = DatabaseV2QueryEngine.resolveExpectedFilterDate(expectedRaw, now: context.now).map { context.calendar.startOfDay(for: $0) }
            expectedDay = .some(date)
            return date
        }

        func matches(_ item: WorkspaceItem, context: PreparedQueryContext) -> Bool {
            guard rule.isEnabled else { return true }
            if case .property(let propId) = rule.field, let expected = expectedNumber,
               case .number(let actual)? = item.propertyValues[propId] {
                switch rule.op {
                case .equals: return abs(actual - expected) < 1e-9
                case .notEquals: return abs(actual - expected) >= 1e-9
                case .greaterThan: return actual > expected
                case .greaterThanOrEqual: return actual >= expected
                case .lessThan: return actual < expected
                case .lessThanOrEqual: return actual <= expected
                default: break
                }
            }
            let extracted = context.value(for: rule.field, item: item)
            switch rule.op {
            case .isEmpty: return extracted.isEmptyValue
            case .isNotEmpty: return !extracted.isEmptyValue
            default: if expectedRaw.isEmpty { return true }
            }

            if case .date(let actualDate) = extracted, let expectedDate = dateOperand(in: context) {
                let d = context.calendar.startOfDay(for: actualDate)
                switch rule.op {
                case .equals: return d == expectedDate
                case .notEquals: return d != expectedDate
                case .before, .lessThan: return d < expectedDate
                case .after, .greaterThan: return d > expectedDate
                case .onOrBefore, .lessThanOrEqual: return d <= expectedDate
                case .onOrAfter, .greaterThanOrEqual: return d >= expectedDate
                default: break
                }
            } else if extracted.isEmptyValue {
                switch rule.op {
                case .before, .after, .onOrBefore, .onOrAfter, .greaterThan, .greaterThanOrEqual, .lessThan, .lessThanOrEqual: return false
                default: break
                }
            }

            if let actual = extracted.numberValue, let expected = expectedNumber {
                switch rule.op {
                case .equals: return abs(actual - expected) < 1e-9
                case .notEquals: return abs(actual - expected) >= 1e-9
                case .greaterThan: return actual > expected
                case .greaterThanOrEqual: return actual >= expected
                case .lessThan: return actual < expected
                case .lessThanOrEqual: return actual <= expected
                default: break
                }
            }

            if case .boolean(let actual) = extracted {
                if rule.op == .equals { return actual == expectedBool }
                if rule.op == .notEquals { return actual != expectedBool }
            }

            if case .list(let els) = extracted {
                switch rule.op {
                case .equals: return els.contains { $0.displayText.lowercased() == expectedLower }
                case .notEquals: return !els.contains { $0.displayText.lowercased() == expectedLower }
                case .contains: return els.contains { $0.displayText.lowercased().contains(expectedLower) }
                case .notContains: return !els.contains { $0.displayText.lowercased().contains(expectedLower) }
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

    private enum PreparedSortColumn {
        case priority
        case status([UUID: Int])
        case isCompleted
        case isFlagged
        case dueDate
        case numbers([Double]) // NaN sentinel represents empty values
        case values([PreparedSortValue])
    }

    private enum PreparedSortValue {
        case empty
        case date(Date)
        case number(Double)
        case text(String)

        init(_ value: FormulaResultValue) {
            if value.isEmptyValue { self = .empty; return }
            if case .date(let d) = value { self = .date(d); return }
            if let n = value.numberValue { self = .number(n); return }
            self = .text(value.displayText)
        }
    }

    // MARK: Compound Filter Matching

    public static func matchesFilterGroup(
        item: WorkspaceItem, group: FilterGroup, database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:], allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> Bool {
        PreparedFilterGroup(group).matches(item, context: PreparedQueryContext(database: database, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase, now: now))
    }

    public static func matchesFilterRule(
        item: WorkspaceItem, rule: FilterRule, database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:], allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> Bool {
        guard rule.isEnabled else { return true }
        return PreparedFilterRule(rule).matches(item, context: PreparedQueryContext(database: database, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase, now: now))
    }

    private static func resolveExpectedFilterDate(_ raw: String, now: Date) -> Date? {
        let cal = Calendar.current
        switch raw.lowercased() {
        case "today": return cal.startOfDay(for: now)
        case "tomorrow": return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))
        case "yesterday": return cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))
        default: return DatabaseFormulaEvaluator.parseFlexibleDate(raw)
        }
    }

    // MARK: Unified Field Extraction

    public static func extractFieldValue(
        field: FilterFieldTarget, item: WorkspaceItem, database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:], allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> FormulaResultValue {
        switch field {
        case .title: return item.title.isEmpty ? .null : .text(item.title)
        case .status:
            let colName = database.columns.first { $0.id == item.columnId }?.name ?? ""
            return colName.isEmpty ? .null : .text(colName)
        case .priority: return item.priority == .none ? .null : .text(item.priority.displayName)
        case .dueDate: return item.dueDate.map { .date($0) } ?? .null
        case .isCompleted: return .boolean(item.isCompleted)
        case .isFlagged: return .boolean(item.isFlagged)
        case .tags: return item.tags.isEmpty ? .null : .list(item.tags.map { .text($0) })
        case .createdAt: return .date(item.createdAt)
        case .updatedAt: return .date(item.updatedAt)
        case .property(let propId):
            return extractPropertyValue(item.propertyValues[propId], schema: database.properties.first { $0.id == propId })
        case .formula(let formulaId):
            guard let spec = config.formulas.first(where: { $0.id == formulaId }) else { return .null }
            return DatabaseFormulaEvaluator.evaluate(expression: spec.expression, item: item, database: database, config: config, allItemsByDatabase: allItemsByDatabase, now: now, visitingFormulaIds: [formulaId])
        case .relation(let relId):
            let targetIds = config.relatedItemIds(forItem: item.id, relationPropertyId: relId)
            guard !targetIds.isEmpty else { return .null }
            let targetDbId = config.relations.first { $0.id == relId }?.targetDatabaseId ?? database.id
            let pool = allItemsByDatabase[targetDbId] ?? []
            return .list(targetIds.map { tid in .text(pool.first { $0.id == tid }?.title ?? tid.uuidString) })
        case .rollup(let rollupId):
            guard let spec = config.rollups.first(where: { $0.id == rollupId }) else { return .null }
            let res = evaluateRollup(spec, forItem: item, database: database, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase, now: now)
            if let num = res.numericValue { return .number(num) }
            return res.formattedValue.isEmpty ? .null : .text(res.formattedValue)
        }
    }

    private static func extractPropertyValue(_ rawValue: PropertyValue?, schema: DatabasePropertySchema?) -> FormulaResultValue {
        if case .select(let optionId?) = rawValue {
            return .text(schema?.options.first { $0.id == optionId }?.label ?? optionId.uuidString)
        }
        if case .multiSelect(let optionIds) = rawValue {
            guard !optionIds.isEmpty else { return .null }
            return .list(optionIds.map { id in .text(schema?.options.first { $0.id == id }?.label ?? id.uuidString) })
        }
        return DatabaseFormulaEvaluator.formulaValue(from: rawValue, schema: schema)
    }

    // MARK: Query Pipeline & Multi-Level Sorting

    public static func queryItems(
        items: [WorkspaceItem], database: WorkspaceDatabase, config: DatabaseAdvancedConfig,
        searchQuery: String = "", showCompleted: Bool = true,
        allDatabasesById: [UUID: WorkspaceDatabase] = [:], allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> [WorkspaceItem] {
        let context = PreparedQueryContext(database: database, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase, now: now)
        let filter = config.filterGroup.isEmpty ? nil : PreparedFilterGroup(config.filterGroup)
        let search = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var matchingIndices: [Int] = []
        matchingIndices.reserveCapacity(items.count)
        let dbId = database.id
        for idx in items.indices {
            let item = items[idx]
            if item.databaseId == dbId
                && (showCompleted || !item.isCompleted)
                && (search.isEmpty || matchesSearch(search, item: item, database: database))
                && (filter?.matches(item, context: context) ?? true) {
                matchingIndices.append(idx)
            }
        }
        return sortPreparedItems(items, indices: &matchingIndices, rules: config.sortRules, context: context)
    }

    private static func matchesSearch(_ search: String, item: WorkspaceItem, database: WorkspaceDatabase) -> Bool {
        item.title.localizedCaseInsensitiveContains(search)
            || item.notes.localizedCaseInsensitiveContains(search)
            || item.tags.contains { $0.localizedCaseInsensitiveContains(search) }
            || database.properties.contains { item.propertyValues[$0.id]?.displayText(schema: $0).localizedCaseInsensitiveContains(search) == true }
    }

    public static func sortItems(
        _ items: [WorkspaceItem], rules: [SortRule], database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:], allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> [WorkspaceItem] {
        var indices = Array(items.indices)
        return sortPreparedItems(items, indices: &indices, rules: rules, context: PreparedQueryContext(database: database, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase, now: now))
    }

    private static func sortPreparedItems(_ items: [WorkspaceItem], indices: inout [Int], rules: [SortRule], context: PreparedQueryContext) -> [WorkspaceItem] {
        guard indices.count > 1 else { return indices.map { items[$0] } }
        guard !rules.isEmpty else {
            indices.sort { l, r in
                let lhs = items[l], rhs = items[r]
                return lhs.sortOrder != rhs.sortOrder ? lhs.sortOrder < rhs.sortOrder : lhs.createdAt < rhs.createdAt
            }
            return indices.map { items[$0] }
        }
        if rules.count == 1, case .property(let propId) = rules[0].field, context.propertiesById[propId]?.type == .number {
            var pairs: [(idx: Int, value: Double)] = []
            pairs.reserveCapacity(indices.count)
            var allPureNumbersOrNil = true
            for idx in indices {
                switch items[idx].propertyValues[propId] {
                case .number(let n)?: pairs.append((idx, n))
                case nil: pairs.append((idx, .nan))
                default: allPureNumbersOrNil = false
                }
                if !allPureNumbersOrNil { break }
            }
            if allPureNumbersOrNil {
                let ascending = rules[0].ascending
                pairs.sort { left, right in
                    let l = left.value, r = right.value
                    let lEmpty = l.isNaN, rEmpty = r.isNaN
                    let c: Int
                    if lEmpty || rEmpty { c = lEmpty == rEmpty ? 0 : (lEmpty ? 1 : -1) }
                    else { c = abs(l - r) < 1e-9 ? 0 : (l < r ? -1 : 1) }
                    if c != 0 { return ascending ? c < 0 : c > 0 }
                    let lhs = items[left.idx], rhs = items[right.idx]
                    return lhs.sortOrder != rhs.sortOrder ? lhs.sortOrder < rhs.sortOrder : lhs.createdAt < rhs.createdAt
                }
                return pairs.map { items[$0.idx] }
            }
        }
        let filtered = indices.map { items[$0] }
        let colOrderById = Dictionary(uniqueKeysWithValues: context.database.sortedColumns.enumerated().map { ($0.element.id, $0.offset) })
        let preparedColumns: [(column: PreparedSortColumn, ascending: Bool)] = rules.map { rule in
            let col: PreparedSortColumn
            switch rule.field {
            case .priority: col = .priority
            case .status: col = .status(colOrderById)
            case .isCompleted: col = .isCompleted
            case .isFlagged: col = .isFlagged
            case .dueDate: col = .dueDate
            case .property(let propId) where context.propertiesById[propId]?.type == .number:
                var nums: [Double] = []
                nums.reserveCapacity(filtered.count)
                var allPure = true
                for item in filtered {
                    switch item.propertyValues[propId] {
                    case .number(let n)?: nums.append(n)
                    case nil: nums.append(.nan)
                    default: allPure = false
                    }
                    if !allPure { break }
                }
                col = allPure ? .numbers(nums) : .values(filtered.map { PreparedSortValue(context.value(for: rule.field, item: $0)) })
            default:
                col = .values(filtered.map { PreparedSortValue(context.value(for: rule.field, item: $0)) })
            }
            return (col, rule.ascending)
        }
        return filtered.indices.sorted { left, right in
            let lhs = filtered[left], rhs = filtered[right]
            for entry in preparedColumns {
                let c: Int
                switch entry.column {
                case .priority: c = cmp(lhs.priority, rhs.priority)
                case .status(let order): c = cmp(order[lhs.columnId] ?? .max, order[rhs.columnId] ?? .max)
                case .isCompleted: c = lhs.isCompleted == rhs.isCompleted ? 0 : (lhs.isCompleted ? 1 : -1)
                case .isFlagged: c = lhs.isFlagged == rhs.isFlagged ? 0 : (lhs.isFlagged ? 1 : -1)
                case .dueDate:
                    if let l = lhs.dueDate, let r = rhs.dueDate { c = cmp(l, r) }
                    else { c = lhs.dueDate == nil && rhs.dueDate == nil ? 0 : (lhs.dueDate == nil ? 1 : -1) }
                case .numbers(let nums):
                    let l = nums[left], r = nums[right]
                    let lEmpty = l.isNaN, rEmpty = r.isNaN
                    if lEmpty || rEmpty { c = lEmpty == rEmpty ? 0 : (lEmpty ? 1 : -1) }
                    else { c = abs(l - r) < 1e-9 ? 0 : (l < r ? -1 : 1) }
                case .values(let vals):
                    c = comparePreparedSortValues(vals[left], vals[right])
                }
                if c != 0 { return entry.ascending ? c < 0 : c > 0 }
            }
            return lhs.sortOrder != rhs.sortOrder ? lhs.sortOrder < rhs.sortOrder : lhs.createdAt < rhs.createdAt
        }.map { filtered[$0] }
    }

    @inline(__always)
    private static func cmp<T: Comparable>(_ a: T, _ b: T) -> Int { a == b ? 0 : (a < b ? -1 : 1) }

    private static func comparePreparedSortValues(_ lhs: PreparedSortValue, _ rhs: PreparedSortValue) -> Int {
        switch (lhs, rhs) {
        case (.empty, .empty): return 0
        case (.empty, _): return 1
        case (_, .empty): return -1
        case (.date(let l), .date(let r)): return cmp(l, r)
        case (.number(let l), .number(let r)): return abs(l - r) < 1e-9 ? 0 : (l < r ? -1 : 1)
        case (.text(let l), .text(let r)):
            let order = l.localizedStandardCompare(r)
            return order == .orderedSame ? 0 : (order == .orderedAscending ? -1 : 1)
        default:
            let lt = sortFallbackText(lhs), rt = sortFallbackText(rhs)
            let order = lt.localizedStandardCompare(rt)
            return order == .orderedSame ? 0 : (order == .orderedAscending ? -1 : 1)
        }
    }

    private static func sortFallbackText(_ value: PreparedSortValue) -> String {
        switch value {
        case .empty: return ""
        case .date(let d): return FormulaResultValue.date(d).displayText
        case .number(let n): return FormulaResultValue.number(n).displayText
        case .text(let s): return s
        }
    }

    // MARK: Grouping Engine

    private static func makeGroup(
        _ key: String, _ title: String, color: String, icon: String, items: [WorkspaceItem], spec: GroupBySpec,
        stageColumnId: UUID? = nil, groupPriority: TaskPriority? = nil, defaultPropertyAssignment: (UUID, PropertyValue)? = nil
    ) -> DatabaseItemGroup {
        DatabaseItemGroup(
            key: key, title: title, colorHex: color, iconName: icon, items: items,
            isCollapsed: spec.collapsedGroupKeys.contains(key),
            stageColumnId: stageColumnId, groupPriority: groupPriority, defaultPropertyAssignment: defaultPropertyAssignment
        )
    }

    public static func groupItems(
        _ items: [WorkspaceItem], spec: GroupBySpec, database: WorkspaceDatabase, now: Date = Date()
    ) -> [DatabaseItemGroup] {
        switch spec.field {
        case .none:
            return [DatabaseItemGroup(key: "all", title: "All Items", colorHex: database.colorHex, items: items, isCollapsed: false)]
        case .status:
            let cols = spec.ascending ? database.sortedColumns : Array(database.sortedColumns.reversed())
            let buckets = Dictionary(grouping: items, by: \.columnId)
            return cols.compactMap { col in
                let colItems = buckets[col.id] ?? []
                return spec.hideEmptyGroups && colItems.isEmpty ? nil : makeGroup(
                    "status:\(col.id.uuidString)", col.name, color: col.colorHex,
                    icon: col.isCompletedStage ? "checkmark.circle.fill" : "circle.dotted",
                    items: colItems, spec: spec, stageColumnId: col.id
                )
            }
        case .priority:
            let levels: [TaskPriority] = spec.ascending ? [.high, .medium, .low, .none] : [.none, .low, .medium, .high]
            let colors: [TaskPriority: String] = [.high: "#FF3B30", .medium: "#FF9500", .low: "#007AFF", .none: "#8E8E93"]
            let buckets = Dictionary(grouping: items, by: \.priority)
            return levels.compactMap { level in
                let pItems = buckets[level] ?? []
                return spec.hideEmptyGroups && pItems.isEmpty ? nil : makeGroup(
                    "priority:\(level.rawValue)", level == .none ? "No Priority" : "\(level.displayName) Priority",
                    color: colors[level] ?? "#8E8E93", icon: level.symbolName, items: pItems, spec: spec, groupPriority: level
                )
            }
        case .isCompleted:
            let defs: [(String, String, String, String, [WorkspaceItem])] = [
                ("comp:open", "In Progress", "#007AFF", "circle", items.filter { !$0.isCompleted }),
                ("comp:done", "Completed", "#34C759", "checkmark.circle.fill", items.filter(\.isCompleted))
            ]
            return (spec.ascending ? defs : Array(defs.reversed())).compactMap { k, t, c, i, list in
                spec.hideEmptyGroups && list.isEmpty ? nil : makeGroup(k, t, color: c, icon: i, items: list, spec: spec)
            }
        case .dueDate(let granularity):
            return groupByDueDate(items: items, granularity: granularity, spec: spec, now: now)
        case .tags:
            var tagMap: [String: [WorkspaceItem]] = [:], untagged: [WorkspaceItem] = []
            for item in items {
                if item.tags.isEmpty { untagged.append(item) }
                else { for tag in item.tags { tagMap[tag, default: []].append(item) } }
            }
            let sortedTags = spec.ascending ? tagMap.keys.sorted() : tagMap.keys.sorted(by: >)
            var groups = sortedTags.map { makeGroup("tag:\($0)", "#\($0)", color: "#5856D6", icon: "tag.fill", items: tagMap[$0] ?? [], spec: spec) }
            if !untagged.isEmpty {
                groups.append(makeGroup("tag:_none", "No Tags", color: "#8E8E93", icon: "tag.slash", items: untagged, spec: spec))
            }
            return groups
        case .property(let propId):
            guard let schema = database.properties.first(where: { $0.id == propId }) else {
                return [DatabaseItemGroup(key: "all", title: "All Items", items: items)]
            }
            return groupByCustomProperty(items: items, schema: schema, spec: spec)
        }
    }

    private static func groupByDueDate(items: [WorkspaceItem], granularity: DateGroupGranularity, spec: GroupBySpec, now: Date) -> [DatabaseItemGroup] {
        let cal = Calendar.current, startOfToday = cal.startOfDay(for: now)
        if granularity == .relative {
            let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? startOfToday
            let endOfNext7 = cal.date(byAdding: .day, value: 8, to: startOfToday) ?? startOfToday
            var overdue: [WorkspaceItem] = [], today: [WorkspaceItem] = [], tomorrow: [WorkspaceItem] = []
            var upcoming: [WorkspaceItem] = [], later: [WorkspaceItem] = [], unscheduled: [WorkspaceItem] = []
            for item in items {
                guard let due = item.dueDate else { unscheduled.append(item); continue }
                let day = cal.startOfDay(for: due)
                if day < startOfToday && !item.isCompleted { overdue.append(item) }
                else if day == startOfToday { today.append(item) }
                else if day == startOfTomorrow { tomorrow.append(item) }
                else if day < endOfNext7 { upcoming.append(item) }
                else { later.append(item) }
            }
            let defs: [(String, String, String, [WorkspaceItem])] = [
                ("date:overdue", "Overdue", "#FF3B30", overdue), ("date:today", "Today", "#E5A900", today),
                ("date:tomorrow", "Tomorrow", "#FF9500", tomorrow), ("date:next7", "Next 7 Days", "#007AFF", upcoming),
                ("date:later", "Later", "#34C759", later), ("date:none", "No Date", "#8E8E93", unscheduled)
            ]
            return (spec.ascending ? defs : Array(defs.reversed())).compactMap { k, t, c, b in
                spec.hideEmptyGroups && b.isEmpty ? nil : makeGroup(k, t, color: c, icon: "calendar", items: b, spec: spec)
            }
        }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = granularity == .week ? "YYYY-'W'ww" : (granularity == .month ? "yyyy-MM" : (granularity == .year ? "yyyy" : "yyyy-MM-dd"))
        var keyed: [String: [WorkspaceItem]] = [:], noDate: [WorkspaceItem] = []
        for item in items {
            if let due = item.dueDate { keyed[df.string(from: due), default: []].append(item) } else { noDate.append(item) }
        }
        let sortedKeys = spec.ascending ? keyed.keys.sorted() : keyed.keys.sorted(by: >)
        var groups = sortedKeys.map { makeGroup("date:\($0)", $0, color: "#007AFF", icon: "calendar", items: keyed[$0] ?? [], spec: spec) }
        if !noDate.isEmpty {
            groups.append(makeGroup("date:none", "No Date", color: "#8E8E93", icon: "calendar.badge.exclamationmark", items: noDate, spec: spec))
        }
        return groups
    }

    private static func groupByCustomProperty(items: [WorkspaceItem], schema: DatabasePropertySchema, spec: GroupBySpec) -> [DatabaseItemGroup] {
        switch schema.type {
        case .select, .multiSelect:
            let opts = spec.ascending ? schema.options : Array(schema.options.reversed())
            var byOpt: [UUID: [WorkspaceItem]] = [:], unassigned: [WorkspaceItem] = []
            for item in items {
                switch item.propertyValues[schema.id] {
                case .select(let optId?): byOpt[optId, default: []].append(item)
                case .multiSelect(let optIds) where !optIds.isEmpty:
                    for oid in optIds { byOpt[oid, default: []].append(item) }
                default: unassigned.append(item)
                }
            }
            var groups: [DatabaseItemGroup] = opts.compactMap { opt in
                let bucket = byOpt[opt.id] ?? []
                if spec.hideEmptyGroups && bucket.isEmpty { return nil }
                let val: PropertyValue = schema.type == .select ? .select(opt.id) : .multiSelect([opt.id])
                return makeGroup("prop:\(schema.id.uuidString):\(opt.id.uuidString)", opt.label, color: opt.colorHex, icon: schema.type.iconName, items: bucket, spec: spec, defaultPropertyAssignment: (schema.id, val))
            }
            if !unassigned.isEmpty || !spec.hideEmptyGroups {
                groups.append(makeGroup("prop:\(schema.id.uuidString):_empty", "No \(schema.name)", color: "#8E8E93", icon: schema.type.iconName, items: unassigned, spec: spec))
            }
            return groups
        case .checkbox:
            var checked: [WorkspaceItem] = [], unchecked: [WorkspaceItem] = []
            for item in items {
                if case .checkbox(true) = item.propertyValues[schema.id] { checked.append(item) } else { unchecked.append(item) }
            }
            let defs: [(String, String, String, Bool, [WorkspaceItem])] = [
                ("prop:\(schema.id.uuidString):true", "\(schema.name): Yes", "#34C759", true, checked),
                ("prop:\(schema.id.uuidString):false", "\(schema.name): No", "#8E8E93", false, unchecked)
            ]
            return (spec.ascending ? defs : Array(defs.reversed())).compactMap { k, t, c, flag, b in
                spec.hideEmptyGroups && b.isEmpty ? nil : makeGroup(k, t, color: c, icon: flag ? "checkmark.square.fill" : "square", items: b, spec: spec, defaultPropertyAssignment: (schema.id, .checkbox(flag)))
            }
        default:
            var byText: [String: [WorkspaceItem]] = [:], emptyBucket: [WorkspaceItem] = []
            for item in items {
                let text = item.propertyValues[schema.id]?.displayText(schema: schema).trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if text.isEmpty { emptyBucket.append(item) } else { byText[text, default: []].append(item) }
            }
            let sortedKeys = spec.ascending ? byText.keys.sorted() : byText.keys.sorted(by: >)
            var groups = sortedKeys.map { makeGroup("prop:\(schema.id.uuidString):\($0)", $0, color: "#007AFF", icon: schema.type.iconName, items: byText[$0] ?? [], spec: spec) }
            if !emptyBucket.isEmpty {
                groups.append(makeGroup("prop:\(schema.id.uuidString):_empty", "Empty", color: "#8E8E93", icon: schema.type.iconName, items: emptyBucket, spec: spec))
            }
            return groups
        }
    }

    // MARK: Column Summary & Rollup Aggregation

    public static func computeSummary(
        items: [WorkspaceItem], field: FilterFieldTarget, function: DatabaseSummaryFunction,
        database: WorkspaceDatabase, config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allDatabasesById: [UUID: WorkspaceDatabase] = [:], allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date()
    ) -> ColumnSummaryResult {
        func res(_ num: Double?, _ text: String) -> ColumnSummaryResult {
            ColumnSummaryResult(field: field, function: function, numericValue: num, formattedValue: text)
        }
        if function == .none { return res(nil, "") }
        let total = items.count
        let extracted = items.map {
            extractFieldValue(field: field, item: $0, database: database, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase, now: now)
        }
        func countRes(_ n: Int) -> ColumnSummaryResult { res(Double(n), "\(n)") }
        func pctRes(_ count: Int) -> ColumnSummaryResult {
            guard total > 0 else { return res(0, "0%") }
            let pct = Double(count) / Double(total) * 100.0
            return res(pct, formatPercent(pct))
        }
        func checkedCount() -> Int {
            items.indices.filter { field == .isCompleted ? items[$0].isCompleted : extracted[$0].boolValue }.count
        }
        switch function {
        case .none: return res(nil, "")
        case .countAll: return countRes(total)
        case .countValues: return countRes(extracted.filter { !$0.isEmptyValue }.count)
        case .countEmpty: return countRes(extracted.filter(\.isEmptyValue).count)
        case .countUnique:
            var uniques = Set<String>()
            for v in extracted where !v.isEmptyValue {
                if case .list(let arr) = v {
                    for el in arr where !el.isEmptyValue { uniques.insert(el.displayText.lowercased()) }
                } else { uniques.insert(v.displayText.lowercased()) }
            }
            return countRes(uniques.count)
        case .percentNotEmpty: return pctRes(extracted.filter { !$0.isEmptyValue }.count)
        case .percentEmpty: return pctRes(extracted.filter(\.isEmptyValue).count)
        case .checkedCount: return countRes(checkedCount())
        case .uncheckedCount: return countRes(total - checkedCount())
        case .checkedPercent: return pctRes(checkedCount())
        case .sum, .average, .median, .min, .max, .range:
            let nums = extracted.compactMap { v -> Double? in
                guard !v.isEmptyValue else { return nil }
                if case .number(let n) = v { return n }; return v.numberValue
            }
            guard !nums.isEmpty else { return res(0, "0") }
            let val: Double = switch function {
            case .sum: nums.reduce(0, +)
            case .average: nums.reduce(0, +) / Double(nums.count)
            case .median: { let s = nums.sorted(), m = s.count / 2; return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2.0 }()
            case .min: nums.min() ?? 0
            case .max: nums.max() ?? 0
            case .range: (nums.max() ?? 0) - (nums.min() ?? 0)
            default: 0
            }
            return res(val, FormulaResultValue.number(val).formatted(using: .automatic))
        }
    }

    public static func evaluateRollup(
        _ rollup: RollupPropertySpec, forItem item: WorkspaceItem, database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig, allDatabasesById: [UUID: WorkspaceDatabase],
        allItemsByDatabase: [UUID: [WorkspaceItem]], now: Date = Date()
    ) -> ColumnSummaryResult {
        guard let relation = config.relations.first(where: { $0.id == rollup.relationPropertyId }) else {
            return ColumnSummaryResult(field: rollup.targetField, function: rollup.aggregation, numericValue: nil, formattedValue: "")
        }
        let targetIds = Set(config.relatedItemIds(forItem: item.id, relationPropertyId: relation.id))
        let targetDb = allDatabasesById[relation.targetDatabaseId] ?? database
        let relatedItems = (allItemsByDatabase[relation.targetDatabaseId] ?? []).filter { targetIds.contains($0.id) }
        return computeSummary(
            items: relatedItems, field: rollup.targetField, function: rollup.aggregation, database: targetDb,
            config: DatabaseAdvancedConfig(), allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase, now: now
        )
    }

    // MARK: Timeline Schedule Resolution & Cycle-Safe Dependency Validation

    public static func resolvedTimelineSpan(
        for item: WorkspaceItem, database: WorkspaceDatabase, config: DatabaseAdvancedConfig
    ) -> TimelineScheduleSpan? {
        if let explicit = config.timelineSpan(forItem: item.id) { return explicit }
        let dateProp: (UUID?) -> Date? = { pid in
            guard let pid, case .date(let d?) = item.propertyValues[pid] else { return nil }
            return d
        }
        let startPropDate = dateProp(config.timelineStartPropertyId), endPropDate = dateProp(config.timelineEndPropertyId)
        if let s = startPropDate { return TimelineScheduleSpan(startDate: s, endDate: endPropDate ?? item.dueDate ?? s) }
        if let due = item.dueDate { return TimelineScheduleSpan(startDate: due, endDate: endPropDate ?? due) }
        return nil
    }

    public static func canAddDependency(from sourceId: UUID, to targetId: UUID, existing: [TimelineDependencyEdge]) -> Bool {
        guard sourceId != targetId else { return false }
        var adjacency: [UUID: Set<UUID>] = [:]
        for edge in existing { adjacency[edge.fromItemId, default: []].insert(edge.toItemId) }
        if adjacency[sourceId]?.contains(targetId) == true { return false }
        var visited = Set<UUID>(), stack = [targetId]
        while let curr = stack.popLast() {
            if curr == sourceId { return false }
            if visited.insert(curr).inserted, let nexts = adjacency[curr] { stack.append(contentsOf: nexts) }
        }
        return true
    }

    // MARK: CSV & Markdown Table Exporter

    private static func exportTable(
        database: WorkspaceDatabase, items: [WorkspaceItem], config: DatabaseAdvancedConfig,
        allDatabasesById: [UUID: WorkspaceDatabase], allItemsByDatabase: [UUID: [WorkspaceItem]],
        baseHeaders: [String], emptyPlaceholder: String, baseCells: (WorkspaceItem, String) -> [String]
    ) -> (headers: [String], rows: [[String]]) {
        let props = database.properties.filter(\.isVisibleInTable)
        let formulas = config.formulas.filter(\.isVisibleInTable)
        let rollups = config.rollups.filter(\.isVisibleInTable)
        let headers = baseHeaders + props.map(\.name) + formulas.map(\.name) + rollups.map(\.name)
        let statusById = Dictionary(database.columns.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func norm(_ text: String) -> String { text.isEmpty ? emptyPlaceholder : text }
        let rows = items.map { item -> [String] in
            var row = baseCells(item, statusById[item.columnId] ?? "")
            for prop in props { row.append(norm(item.propertyValues[prop.id]?.displayText(schema: prop) ?? "")) }
            for formula in formulas {
                let v = DatabaseFormulaEvaluator.evaluate(expression: formula.expression, item: item, database: database, config: config, allItemsByDatabase: allItemsByDatabase)
                row.append(norm(v.formatted(using: formula.format)))
            }
            for rollup in rollups {
                let r = evaluateRollup(rollup, forItem: item, database: database, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase)
                row.append(norm(r.formattedValue))
            }
            return row
        }
        return (headers, rows)
    }

    public static func exportCSV(
        database: WorkspaceDatabase, items: [WorkspaceItem], config: DatabaseAdvancedConfig,
        allDatabasesById: [UUID: WorkspaceDatabase] = [:], allItemsByDatabase: [UUID: [WorkspaceItem]] = [:]
    ) -> String {
        let df = ISO8601DateFormatter()
        let table = exportTable(
            database: database, items: items, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase,
            baseHeaders: ["Title", "Status", "Priority", "Completed", "Due Date", "Tags"], emptyPlaceholder: ""
        ) { item, status in
            [item.title, status, item.priority.displayName, item.isCompleted ? "true" : "false", item.dueDate.map { df.string(from: $0) } ?? "", item.tags.joined(separator: "; ")]
        }
        return ([table.headers] + table.rows).map { $0.map(escapeCSVField).joined(separator: ",") }.joined(separator: "\n")
    }

    public static func exportMarkdown(
        database: WorkspaceDatabase, items: [WorkspaceItem], config: DatabaseAdvancedConfig,
        allDatabasesById: [UUID: WorkspaceDatabase] = [:], allItemsByDatabase: [UUID: [WorkspaceItem]] = [:]
    ) -> String {
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy-MM-dd"
        let table = exportTable(
            database: database, items: items, config: config, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase,
            baseHeaders: ["Done", "Title", "Status", "Priority", "Due Date"], emptyPlaceholder: "-"
        ) { item, status in
            [item.isCompleted ? "[x]" : "[ ]", item.title, status, item.priority == .none ? "-" : item.priority.displayName, item.dueDate.map { df.string(from: $0) } ?? "-"]
        }
        let headerRow = "| " + table.headers.map(escapeMarkdownCell).joined(separator: " | ") + " |"
        let sepRow = "| " + table.headers.map { _ in "---" }.joined(separator: " | ") + " |"
        let dataRows = table.rows.map { "| " + $0.map(escapeMarkdownCell).joined(separator: " | ") + " |" }
        return (["# \(database.title)", "", headerRow, sepRow] + dataRows).joined(separator: "\n")
    }

    private static func escapeCSVField(_ raw: String) -> String { (raw.contains(",") || raw.contains("\"") || raw.contains("\n")) ? "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : raw }
    private static func escapeMarkdownCell(_ raw: String) -> String { raw.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
    private static func formatPercent(_ pct: Double) -> String { abs(pct.rounded() - pct) < 0.05 ? "\(Int(pct.rounded()))%" : String(format: "%.1f%%", pct) }
}
