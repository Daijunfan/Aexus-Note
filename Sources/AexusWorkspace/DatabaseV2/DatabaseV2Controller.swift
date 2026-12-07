import Combine
import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
import UniformTypeIdentifiers
#endif
import AexusCore

@MainActor
public final class DatabaseV2Controller: ObservableObject {
    private static var sharedRegistry: [ObjectIdentifier: WeakBox] = [:]
    private struct WeakBox { weak var value: DatabaseV2Controller? }

    public static func shared(for store: WorkspaceStore) -> DatabaseV2Controller {
        let key = ObjectIdentifier(store)
        if let existing = sharedRegistry[key]?.value { return existing }
        let created = DatabaseV2Controller(store: store)
        sharedRegistry[key] = WeakBox(value: created)
        return created
    }

    public let store: WorkspaceStore
    @Published public private(set) var configsByDatabaseId: [UUID: DatabaseAdvancedConfig] = [:] {
        didSet { invalidateChangedQueries(from: oldValue, to: configsByDatabaseId) }
    }
    @Published public var searchQueryByDatabaseId: [UUID: String] = [:] {
        didSet { invalidateChangedQueries(from: oldValue, to: searchQueryByDatabaseId) }
    }
    @Published public var timelineAnchorDateByDatabaseId: [UUID: Date] = [:]
    private let queryCache = WorkspaceQueryCache()

    public init(store: WorkspaceStore) {
        self.store = store
        reloadConfigs()
    }

    private func invalidateChangedQueries<Value: Equatable>(from previous: [UUID: Value], to current: [UUID: Value]) {
        for id in Set(previous.keys).union(current.keys) where previous[id] != current[id] { queryCache.invalidate(databaseId: id) }
    }

    private func commitConfig(_ config: DatabaseAdvancedConfig, for databaseId: UUID, persist: Bool = true) {
        var updated = config; updated.updatedAt = Date()
        configsByDatabaseId[databaseId] = updated
        if persist { try? store.repository.saveAdvancedConfig(updated, forDatabase: databaseId) }
    }

    private func syncLegacyViewType(_ viewType: DatabaseViewTypeV2, databaseId: UUID) {
        if let legacy = viewType.legacyViewType, store.selectedDatabase?.id == databaseId { store.activeViewType = legacy }
    }

    public func reloadConfigs() {
        var merged = (try? store.repository.fetchAllAdvancedConfigs()) ?? [:]
        for db in store.databases {
            var cfg = merged[db.id] ?? DatabaseAdvancedConfig(activeViewType: DatabaseViewTypeV2(db.defaultViewType))
            ensureDefaultTabsAndStarterTemplates(for: db, config: &cfg)
            merged[db.id] = cfg
        }
        if configsByDatabaseId != merged { configsByDatabaseId = merged }
    }

    public func config(for database: WorkspaceDatabase) -> DatabaseAdvancedConfig {
        if let existing = configsByDatabaseId[database.id] { return existing }
        var loaded = (try? store.repository.fetchAdvancedConfig(databaseId: database.id)) ?? DatabaseAdvancedConfig(activeViewType: DatabaseViewTypeV2(database.defaultViewType))
        ensureDefaultTabsAndStarterTemplates(for: database, config: &loaded)
        return loaded
    }

    public func config(forDatabaseId databaseId: UUID) -> DatabaseAdvancedConfig {
        if let existing = configsByDatabaseId[databaseId] { return existing }
        if let db = store.indexedDatabasesById[databaseId] { return config(for: db) }
        return (try? store.repository.fetchAdvancedConfig(databaseId: databaseId)) ?? DatabaseAdvancedConfig()
    }

    public func updateConfig(for databaseId: UUID, persist: Bool = true, _ mutate: (inout DatabaseAdvancedConfig) -> Void) {
        var current = config(forDatabaseId: databaseId)
        if let db = store.indexedDatabasesById[databaseId] { ensureDefaultTabsAndStarterTemplates(for: db, config: &current) }
        mutate(&current)
        current.synchronizeActiveViewTab()
        commitConfig(current, for: databaseId, persist: persist)
    }

    private func ensureDefaultTabsAndStarterTemplates(for database: WorkspaceDatabase, config: inout DatabaseAdvancedConfig) {
        config.ensureViewTabs(for: database)
        if config.templates.isEmpty { config.templates = Self.defaultStarterRowTemplates() }
    }

    public static func defaultStarterRowTemplates() -> [DatabaseRowTemplate] {
        [
            DatabaseRowTemplate(
                name: L10n.t("功能规格", "Feature Spec"), icon: "sparkles.rectangle.stack", colorHex: "#007AFF",
                defaultTitle: L10n.t("功能：", "Feature: "),
                defaultNotes: L10n.t("## 目标\n\n## 验收标准\n- ", "## Objective\n\n## Acceptance Criteria\n- "),
                defaultPriority: .medium, defaultTags: [L10n.t("功能", "feature")],
                defaultSubtasks: [L10n.t("设计 API 与数据模型", "Design API & data model"), L10n.t("实现界面与状态流转", "Implement UI & state"), L10n.t("验证核心路径", "Verify unit tests")],
                dueDateOffsetDays: 7, defaultDurationDays: 5
            ),
            DatabaseRowTemplate(
                name: L10n.t("缺陷排查", "Bug Triage"), icon: "ladybug.fill", colorHex: "#FF3B30",
                defaultTitle: L10n.t("修复：", "Fix: "),
                defaultNotes: L10n.t("## 复现步骤\n1. \n\n## 根因分析\n", "## Steps to Reproduce\n1. \n\n## Root Cause\n"),
                defaultPriority: .high, defaultIsFlagged: true, defaultTags: [L10n.t("缺陷", "bug")],
                defaultSubtasks: [L10n.t("复现并补充回归验证", "Reproduce & add regression test"), L10n.t("提交修复方案", "Land fix")],
                dueDateOffsetDays: 2, defaultDurationDays: 2
            ),
            DatabaseRowTemplate(
                name: L10n.t("研究阅读", "Research Reading"), icon: "book.pages", colorHex: "#AF52DE",
                defaultTitle: L10n.t("文献：", "Paper: "),
                defaultNotes: L10n.t("## 核心贡献\n\n## 关键要点\n", "## Core Contribution\n\n## Key Takeaways\n"),
                defaultPriority: .low, defaultTags: [L10n.t("研究", "research")],
                defaultSubtasks: [L10n.t("在笔记中批注核心论点", "Highlight key claims in notes"), L10n.t("整理结构化摘要", "Synthesize summary")],
                dueDateOffsetDays: 5, defaultDurationDays: 3
            )
        ]
    }

    public func searchBinding(for databaseId: UUID) -> Binding<String> {
        Binding(get: { self.searchQueryByDatabaseId[databaseId] ?? "" }, set: { newValue in
            self.searchQueryByDatabaseId[databaseId] = newValue
            if self.store.selectedDatabase?.id == databaseId, self.store.filterQuery != newValue { self.store.filterQuery = newValue }
        })
    }

    public func activeShowCompleted(for databaseId: UUID) -> Bool {
        let cfg = config(forDatabaseId: databaseId)
        return cfg.activeViewTabId.flatMap { id in cfg.viewTabs.first { $0.id == id }?.showCompleted } ?? true
    }

    public func setShowCompleted(_ show: Bool, for databaseId: UUID) {
        updateConfig(for: databaseId) { cfg in
            if let tabId = cfg.activeViewTabId, let idx = cfg.viewTabs.firstIndex(where: { $0.id == tabId }) { cfg.viewTabs[idx].showCompleted = show }
        }
        if store.selectedDatabase?.id == databaseId { store.showCompletedItems = show }
    }

    public func selectViewTab(databaseId: UUID, tabId: UUID) {
        var current = config(forDatabaseId: databaseId)
        guard let tab = current.viewTabs.first(where: { $0.id == tabId }) else { return }
        current.activateViewTab(tab)
        commitConfig(current, for: databaseId)
        syncLegacyViewType(tab.viewType, databaseId: databaseId)
    }

    public func selectViewType(databaseId: UUID, viewType: DatabaseViewTypeV2) {
        if let matchingTab = config(forDatabaseId: databaseId).viewTabs.first(where: { $0.viewType == viewType }) {
            selectViewTab(databaseId: databaseId, tabId: matchingTab.id); return
        }
        updateConfig(for: databaseId) { $0.activeViewType = viewType }
        syncLegacyViewType(viewType, databaseId: databaseId)
    }

    @discardableResult
    public func createViewTab(databaseId: UUID, name: String, viewType: DatabaseViewTypeV2) -> SavedDatabaseViewTab {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTab = SavedDatabaseViewTab(
            name: trimmed.isEmpty ? viewType.localizedDisplayName : trimmed, viewType: viewType,
            columnSummaries: viewType == .table ? ["builtin:title": .countAll, "builtin:isCompleted": .checkedPercent] : [:]
        )
        var current = config(forDatabaseId: databaseId)
        if let db = store.indexedDatabasesById[databaseId] { ensureDefaultTabsAndStarterTemplates(for: db, config: &current) }
        current.viewTabs.append(newTab)
        current.activateViewTab(newTab)
        commitConfig(current, for: databaseId)
        return newTab
    }

    public func renameViewTab(databaseId: UUID, tabId: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateConfig(for: databaseId) { if let idx = $0.viewTabs.firstIndex(where: { $0.id == tabId }) { $0.viewTabs[idx].name = trimmed } }
    }

    public func duplicateViewTab(databaseId: UUID, tabId: UUID) {
        var updated = config(forDatabaseId: databaseId)
        guard let source = updated.viewTabs.first(where: { $0.id == tabId }) else { return }
        var copy = source; copy.id = UUID()
        copy.name = L10n.t("\(source.localizedDisplayName) 副本", "\(source.localizedDisplayName) Copy")
        updated.viewTabs.append(copy); updated.activeViewTabId = copy.id; updated.activeViewType = copy.viewType
        commitConfig(updated, for: databaseId)
    }

    public func deleteViewTab(databaseId: UUID, tabId: UUID) {
        var current = config(forDatabaseId: databaseId)
        guard current.viewTabs.count > 1 else { return }
        current.viewTabs.removeAll { $0.id == tabId }
        if current.activeViewTabId == tabId, let next = current.viewTabs.first { current.activateViewTab(next) }
        commitConfig(current, for: databaseId)
    }

    public var allDatabasesById: [UUID: WorkspaceDatabase] { store.indexedDatabasesById }
    public var allItemsByDatabase: [UUID: [WorkspaceItem]] { store.indexedItemsByDatabase }
    public func queriedItems(for database: WorkspaceDatabase) -> [WorkspaceItem] { queriedItems(for: database, now: Date()) }

    internal func queriedItems(for database: WorkspaceDatabase, now: Date) -> [WorkspaceItem] {
        let cfg = config(for: database)
        return queriedItems(for: database, config: cfg, now: now, cacheKey: queryCacheKey(for: database, config: cfg, now: now))
    }

    private func queriedItems(for database: WorkspaceDatabase, config: DatabaseAdvancedConfig, now: Date, cacheKey: WorkspaceQueryCache.Key?) -> [WorkspaceItem] {
        if let cacheKey, let cached = queryCache.items(for: cacheKey) { return cached }
        let showDone = config.activeViewTabId.flatMap { id in config.viewTabs.first { $0.id == id }?.showCompleted } ?? true
        let itemMap = allItemsByDatabase
        let items = DatabaseV2QueryEngine.queryItems(
            items: itemMap[database.id] ?? [], database: database, config: config,
            searchQuery: searchQueryByDatabaseId[database.id] ?? "", showCompleted: showDone,
            allDatabasesById: allDatabasesById, allItemsByDatabase: itemMap, now: now
        )
        if let cacheKey { queryCache.store(items: items, for: cacheKey) }
        return items
    }

    public func groupedItems(for database: WorkspaceDatabase) -> [DatabaseItemGroup] { groupedItems(for: database, now: Date()) }

    internal func groupedItems(for database: WorkspaceDatabase, now: Date) -> [DatabaseItemGroup] {
        let cfg = config(for: database), key = queryCacheKey(for: database, config: cfg, now: now)
        if let key, let cached = queryCache.groups(for: key) { return cached }
        let groups = DatabaseV2QueryEngine.groupItems(queriedItems(for: database, config: cfg, now: now, cacheKey: key), spec: cfg.groupBy, database: database, now: now)
        if let key { queryCache.store(groups: groups, for: key) }
        return groups
    }

    private func queryCacheKey(for database: WorkspaceDatabase, config: DatabaseAdvancedConfig, now: Date) -> WorkspaceQueryCache.Key? {
        guard configsByDatabaseId[database.id] != nil, !WorkspaceQueryCache.requiresLiveClock(config) else { return nil }
        let calendar = Calendar.current
        return WorkspaceQueryCache.Key(
            database: database, itemsRevision: store.itemsRevision, databasesRevision: store.databasesRevision,
            calendar: calendar, locale: .current, day: calendar.startOfDay(for: now),
            language: L10n.currentLanguage.rawValue + ":" + L10n.effectiveLanguageCode
        )
    }

    public func setFilterConjunction(databaseId: UUID, conjunction: FilterConjunction) { updateConfig(for: databaseId) { $0.filterGroup.conjunction = conjunction } }
    public func addFilterRule(databaseId: UUID, rule: FilterRule? = nil) { updateConfig(for: databaseId) { $0.filterGroup.rules.append(rule ?? FilterRule(field: .title, op: .contains, value: "")) } }
    public func updateFilterRule(databaseId: UUID, rule: FilterRule) {
        updateConfig(for: databaseId) { if let idx = $0.filterGroup.rules.firstIndex(where: { $0.id == rule.id }) { $0.filterGroup.rules[idx] = rule } }
    }
    public func removeFilterRule(databaseId: UUID, ruleId: UUID) { updateConfig(for: databaseId) { $0.filterGroup.rules.removeAll { $0.id == ruleId } } }
    public func addFilterSubgroup(databaseId: UUID, conjunction: FilterConjunction = .or) {
        updateConfig(for: databaseId) { $0.filterGroup.subgroups.append(FilterGroup(conjunction: conjunction, rules: [FilterRule(field: .status, op: .equals, value: "")])) }
    }
    public func updateFilterSubgroup(databaseId: UUID, subgroup: FilterGroup) {
        updateConfig(for: databaseId) { if let idx = $0.filterGroup.subgroups.firstIndex(where: { $0.id == subgroup.id }) { $0.filterGroup.subgroups[idx] = subgroup } }
    }
    public func removeFilterSubgroup(databaseId: UUID, subgroupId: UUID) { updateConfig(for: databaseId) { $0.filterGroup.subgroups.removeAll { $0.id == subgroupId } } }

    public func clearAllFilters(databaseId: UUID) {
        searchQueryByDatabaseId[databaseId] = ""
        updateConfig(for: databaseId) { cfg in
            cfg.filterGroup = FilterGroup()
            if let tabId = cfg.activeViewTabId, let idx = cfg.viewTabs.firstIndex(where: { $0.id == tabId }) { cfg.viewTabs[idx].showCompleted = true }
        }
    }

    public func addSortRule(databaseId: UUID, field: FilterFieldTarget = .dueDate, ascending: Bool = true) {
        updateConfig(for: databaseId) { if !$0.sortRules.contains(where: { $0.field == field }) { $0.sortRules.append(SortRule(field: field, ascending: ascending)) } }
    }
    public func updateSortRule(databaseId: UUID, rule: SortRule) {
        updateConfig(for: databaseId) { if let idx = $0.sortRules.firstIndex(where: { $0.id == rule.id }) { $0.sortRules[idx] = rule } }
    }
    public func moveSortRule(databaseId: UUID, at index: Int, delta: Int) {
        updateConfig(for: databaseId) { cfg in
            let target = index + delta
            if cfg.sortRules.indices.contains(index), cfg.sortRules.indices.contains(target) { cfg.sortRules.swapAt(index, target) }
        }
    }
    public func removeSortRule(databaseId: UUID, ruleId: UUID) { updateConfig(for: databaseId) { $0.sortRules.removeAll { $0.id == ruleId } } }
    public func clearSorts(databaseId: UUID) { updateConfig(for: databaseId) { $0.sortRules.removeAll() } }
    public func setGroupByField(databaseId: UUID, field: GroupByField) { updateConfig(for: databaseId) { $0.groupBy.field = field; $0.groupBy.collapsedGroupKeys.removeAll() } }
    public func toggleGroupCollapsed(databaseId: UUID, groupKey: String) {
        updateConfig(for: databaseId) { cfg in
            if cfg.groupBy.collapsedGroupKeys.contains(groupKey) { cfg.groupBy.collapsedGroupKeys.remove(groupKey) }
            else { cfg.groupBy.collapsedGroupKeys.insert(groupKey) }
        }
    }

    public func addFormula(databaseId: UUID, name: String, expression: String, format: FormulaResultFormat = .automatic, isVisibleInCard: Bool = false) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let spec = FormulaPropertySpec(name: trimmed.isEmpty ? L10n.t("公式", "Formula") : trimmed, expression: expression, format: format, isVisibleInTable: true, isVisibleInCard: isVisibleInCard)
        updateConfig(for: databaseId) { $0.formulas.append(spec) }
    }
    public func updateFormula(databaseId: UUID, formula: FormulaPropertySpec) {
        updateConfig(for: databaseId) { if let idx = $0.formulas.firstIndex(where: { $0.id == formula.id }) { $0.formulas[idx] = formula } }
    }
    public func deleteFormula(databaseId: UUID, formulaId: UUID) {
        let removedField = FilterFieldTarget.formula(formulaId)
        updateConfig(for: databaseId) {
            $0.formulas.removeAll { $0.id == formulaId }; $0.sortRules.removeAll { $0.field == removedField }
            $0.filterGroup.rules.removeAll { $0.field == removedField }; $0.columnSummaries.removeValue(forKey: removedField.storageKey)
        }
    }
    public func addRelation(databaseId: UUID, spec: RelationPropertySpec) { updateConfig(for: databaseId) { $0.relations.append(spec) } }
    public func deleteRelation(databaseId: UUID, relationId: UUID) {
        let removedField = FilterFieldTarget.relation(relationId)
        updateConfig(for: databaseId) {
            $0.relations.removeAll { $0.id == relationId }; $0.rollups.removeAll { $0.relationPropertyId == relationId }
            $0.filterGroup.rules.removeAll { $0.field == removedField }
        }
    }
    public func toggleRelatedItem(databaseId: UUID, itemId: UUID, relation: RelationPropertySpec, targetItemId: UUID) {
        updateConfig(for: databaseId) { cfg in
            var current = cfg.relatedItemIds(forItem: itemId, relationPropertyId: relation.id)
            if let idx = current.firstIndex(of: targetItemId) { current.remove(at: idx) }
            else if !relation.allowMultiple { current = [targetItemId] } else { current.append(targetItemId) }
            cfg.setRelatedItemIds(current, forItem: itemId, relationPropertyId: relation.id)
        }
    }
    public func addRollup(databaseId: UUID, spec: RollupPropertySpec) { updateConfig(for: databaseId) { $0.rollups.append(spec) } }
    public func deleteRollup(databaseId: UUID, rollupId: UUID) {
        let removedField = FilterFieldTarget.rollup(rollupId)
        updateConfig(for: databaseId) {
            $0.rollups.removeAll { $0.id == rollupId }; $0.sortRules.removeAll { $0.field == removedField }
            $0.filterGroup.rules.removeAll { $0.field == removedField }
        }
    }

    public func updateTimelineSpan(database: WorkspaceDatabase, item: WorkspaceItem, startDate: Date, endDate: Date) {
        let cal = Calendar.current, normStart = cal.startOfDay(for: startDate), normEnd = max(normStart, cal.startOfDay(for: endDate))
        updateConfig(for: database.id) { $0.setTimelineSpan(TimelineScheduleSpan(startDate: normStart, endDate: normEnd), forItem: item.id) }
        let cfg = config(for: database)
        var updatedItem = item; updatedItem.dueDate = normEnd
        if let startPid = cfg.timelineStartPropertyId { updatedItem.propertyValues[startPid] = .date(normStart) }
        if let endPid = cfg.timelineEndPropertyId { updatedItem.propertyValues[endPid] = .date(normEnd) }
        store.saveItem(updatedItem)
    }

    @discardableResult
    public func addDependency(databaseId: UUID, fromItemId: UUID, toItemId: UUID) -> Bool {
        guard DatabaseV2QueryEngine.canAddDependency(from: fromItemId, to: toItemId, existing: config(forDatabaseId: databaseId).dependencies) else {
            store.showTransientBanner(L10n.t("无法创建循环任务依赖", "Cannot create circular task dependency"))
            return false
        }
        updateConfig(for: databaseId) { $0.dependencies.append(TimelineDependencyEdge(fromItemId: fromItemId, toItemId: toItemId)) }
        return true
    }

    public func removeDependency(databaseId: UUID, edgeId: UUID) { updateConfig(for: databaseId) { $0.dependencies.removeAll { $0.id == edgeId } } }

    @discardableResult
    public func instantiateTemplate(_ template: DatabaseRowTemplate, in database: WorkspaceDatabase, overrideTitle: String? = nil) -> WorkspaceItem? {
        let titleText = (overrideTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (template.defaultTitle.isEmpty ? template.name : template.defaultTitle)
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        let resolvedStart = template.dueDateOffsetDays.flatMap { cal.date(byAdding: .day, value: max(0, $0 - max(0, (template.defaultDurationDays ?? 1) - 1)), to: today) }
        let resolvedDue = template.dueDateOffsetDays.flatMap { cal.date(byAdding: .day, value: $0, to: today) }
        guard var created = store.createItem(
            inDatabase: database.id, title: titleText, columnId: template.defaultColumnId,
            dueDate: resolvedDue, hasTime: false, priority: template.defaultPriority, isFlagged: template.defaultIsFlagged
        ) else { return nil }
        created.notes = template.defaultNotes; created.tags = template.defaultTags
        created.subtasks = template.defaultSubtasks.enumerated().map { TaskSubtask(title: $1, isCompleted: false, sortOrder: $0) }
        for (propId, val) in template.defaultPropertyValues where database.properties.contains(where: { $0.id == propId }) { created.propertyValues[propId] = val }
        store.saveItem(created)
        if let s = resolvedStart, let e = resolvedDue { updateConfig(for: database.id) { $0.setTimelineSpan(TimelineScheduleSpan(startDate: s, endDate: e), forItem: created.id) } }
        store.showTransientBanner(L10n.t("已从模板「\(template.localizedDisplayName)」创建", "Created from template \"\(template.localizedDisplayName)\""))
        return created
    }

    public func saveTemplate(databaseId: UUID, template: DatabaseRowTemplate) {
        updateConfig(for: databaseId) {
            if let idx = $0.templates.firstIndex(where: { $0.id == template.id }) { $0.templates[idx] = template } else { $0.templates.append(template) }
        }
    }

    public func deleteTemplate(databaseId: UUID, templateId: UUID) {
        updateConfig(for: databaseId) { $0.templates.removeAll { $0.id == templateId }; if $0.defaultTemplateId == templateId { $0.defaultTemplateId = nil } }
    }

    @discardableResult
    public func createItemInGroup(title: String, group: DatabaseItemGroup, database: WorkspaceDatabase) -> WorkspaceItem? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var created = store.createItem(
            inDatabase: database.id, title: trimmed, columnId: group.stageColumnId,
            priority: group.groupPriority ?? .none, forceCompleted: group.key == "comp:done"
        ) else { return nil }
        var mutated = false
        if let assign = group.defaultPropertyAssignment { created.propertyValues[assign.propertyId] = assign.value; mutated = true }
        if group.key.hasPrefix("tag:"), group.key != "tag:_none" {
            let tag = String(group.key.dropFirst(4))
            if !tag.isEmpty && !created.tags.contains(tag) { created.tags.append(tag); mutated = true }
        }
        if group.key == "date:today" { created.dueDate = Calendar.current.startOfDay(for: Date()); mutated = true }
        else if group.key == "date:tomorrow" { created.dueDate = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())); mutated = true }
        if mutated { store.saveItem(created) }
        return created
    }

    public func copyMarkdownToClipboard(for database: WorkspaceDatabase) {
        let items = queriedItems(for: database)
        let md = DatabaseV2QueryEngine.exportMarkdown(database: database, items: items, config: config(for: database), allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase)
        #if canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        #endif
        store.showTransientBanner(L10n.t("已复制 Markdown 表格（\(items.count) 行）", "Copied Markdown table (\(items.count) rows)"))
    }

    public func exportDatabaseFile(for database: WorkspaceDatabase, asCSV: Bool) {
        let cfg = config(for: database), items = queriedItems(for: database)
        let content = asCSV
            ? DatabaseV2QueryEngine.exportCSV(database: database, items: items, config: cfg, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase)
            : DatabaseV2QueryEngine.exportMarkdown(database: database, items: items, config: cfg, allDatabasesById: allDatabasesById, allItemsByDatabase: allItemsByDatabase)
        #if canImport(AppKit)
        let panel = NSSavePanel()
        let safeTitle = database.title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = "\(safeTitle.isEmpty ? L10n.t("数据库", "Database") : safeTitle).\(asCSV ? "csv" : "md")"
        panel.canCreateDirectories = true
        if asCSV { panel.allowedContentTypes = [.commaSeparatedText] }
        else if let mdType = UTType(filenameExtension: "md") { panel.allowedContentTypes = [mdType, .plainText] }
        if panel.runModal() == .OK, let url = panel.url {
            try? content.write(to: url, atomically: true, encoding: .utf8)
            store.showTransientBanner(L10n.t("已导出 \(url.lastPathComponent)", "Exported \(url.lastPathComponent)"))
        }
        #endif
    }
}
