import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

/// Notion-style pill control bar for Database V2: Compound Filters, Multi-Sort, Group By,
/// Properties/Formulas/Relations/Rollups, Column Summaries, Row Templates & CSV/Markdown Export.
public struct DatabaseFilterSortGroupBar: View {
    @ObservedObject public var store: WorkspaceStore
    @ObservedObject public var controller: DatabaseV2Controller
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    @State private var showFilter = false
    @State private var showSort = false
    @State private var showGroup = false
    @State private var showSchema = false
    @State private var showSummary = false
    @State private var showTemplates = false
    @State private var showMoreTools = false

    public init(store: WorkspaceStore, controller: DatabaseV2Controller, database: WorkspaceDatabase, compact: Bool = false, accentColor: Color = Color(wsHex: "#007AFF")) {
        self.store = store; self.controller = controller; self.database = database; self.compact = compact; self.accentColor = accentColor
    }

    private var config: DatabaseAdvancedConfig { controller.config(for: database) }
    private var availableFilterFields: [FilterFieldTarget] {
        [.title, .status, .priority, .dueDate, .isCompleted, .isFlagged, .tags, .createdAt, .updatedAt]
            + database.properties.map { .property($0.id) } + config.formulas.map { .formula($0.id) }
            + config.relations.map { .relation($0.id) } + config.rollups.map { .rollup($0.id) }
    }

    public var body: some View {
        let activeFilters = config.filterGroup.activeRuleCount + (controller.activeShowCompleted(for: database.id) ? 0 : 1)
        let activeSorts = config.sortRules.count, isGrouped = config.groupBy.field.isEnabled
        let advPropCount = config.formulas.count + config.relations.count + config.rollups.count
        let activeSummaries = config.columnSummaries.values.filter { $0 != .none }.count

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                searchInputPill
                pillTrigger("line.3.horizontal.decrease", activeFilters > 0 ? L10n.t("筛选 · \(activeFilters)", "Filter · \(activeFilters)") : L10n.t("筛选", "Filter"), activeFilters > 0 || showFilter) { showFilter = true }
                    .help(L10n.t("按条件筛选数据库记录", "Filter database records by conditions"))
                    .popover(isPresented: $showFilter, arrowEdge: .bottom) { CompoundFilterBuilderPopover(store: store, controller: controller, database: database, availableFields: availableFilterFields, accentColor: accentColor) }
                pillTrigger("arrow.up.arrow.down", activeSorts > 0 ? L10n.t("排序 · \(activeSorts)", "Sort · \(activeSorts)") : L10n.t("排序", "Sort"), activeSorts > 0 || showSort) { showSort = true }
                    .help(L10n.t("配置多级排序规则", "Configure multi-level sort rules"))
                    .popover(isPresented: $showSort, arrowEdge: .bottom) { MultiSortEditorPopover(controller: controller, database: database, availableFields: availableFilterFields, accentColor: accentColor) }
                pillTrigger("rectangle.3.group", isGrouped ? L10n.t("分组：\(config.groupBy.field.localizedDisplayName(in: database))", "Group: \(config.groupBy.field.localizedDisplayName(in: database))") : L10n.t("分组", "Group"), isGrouped || showGroup) { showGroup = true }
                    .help(L10n.t("按字段对视图分组", "Group records in this view by a field"))
                    .popover(isPresented: $showGroup, arrowEdge: .bottom) { GroupByEditorPopover(controller: controller, database: database, accentColor: accentColor) }
                if advPropCount > 0 {
                    pillTrigger("function", L10n.t("公式 · \(advPropCount)", "Formulas · \(advPropCount)"), true) { showSchema = true }.help(L10n.t("管理公式、关联与汇总列", "Manage formula, relation, and rollup columns"))
                }
                if !compact && activeSummaries > 0 {
                    pillTrigger("sum", L10n.t("汇总 · \(activeSummaries)", "Summary · \(activeSummaries)"), true) { showSummary = true }.help(L10n.t("配置列底统计汇总", "Configure column footer summaries"))
                }
                moreToolsDropdown(advPropCount: advPropCount, activeSummaries: activeSummaries)
                if activeFilters > 0 || !(controller.searchQueryByDatabaseId[database.id] ?? "").isEmpty {
                    Button { withAnimation(AexusMotion.snappySpring) { controller.clearAllFilters(databaseId: database.id) } } label: {
                        Text(L10n.t("重置", "Reset")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)).padding(.horizontal, 8).frame(height: 26)
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5, showHoverBackground: true)).workspacePointingHand()
                }
            }.padding(.horizontal, compact ? 10 : 18).padding(.vertical, 6)
        }.background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private func moreToolsDropdown(advPropCount: Int, activeSummaries: Int) -> some View {
        WorkspacePopoverDropdown(isPresented: $showMoreTools, arrowEdge: .bottom, minMenuWidth: 228, maxMenuWidth: 268) { isOpen in
            pillLabel("ellipsis", compact ? "" : L10n.t("工具", "Tools"), isOpen || showSchema || showSummary || showTemplates)
        } content: { dismiss in
            WorkspaceDropdownSectionHeader(title: L10n.t("结构与自动化", "Schema & Automation"))
            WorkspaceDropdownRow(title: L10n.t("属性、公式与关联", "Properties, Formulas & Relations"), subtitle: advPropCount > 0 ? L10n.t("\(advPropCount) 个高级列", advPropCount == 1 ? "1 advanced column" : "\(advPropCount) advanced columns") : L10n.t("添加公式、关联与汇总", "Add Fx, Relations & Rollups"), systemImage: "function", trailingBadge: advPropCount > 0 ? "\(advPropCount)" : nil, accentColor: accentColor) { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { showSchema = true } }
            if !compact {
                WorkspaceDropdownRow(title: L10n.t("列底汇总", "Column Summaries"), subtitle: activeSummaries > 0 ? L10n.t("\(activeSummaries) 个已启用统计", activeSummaries == 1 ? "1 active footer" : "\(activeSummaries) active footers") : L10n.t("求和、均值、完成占比", "Sum, average, completion %"), systemImage: "sum", trailingBadge: activeSummaries > 0 ? "\(activeSummaries)" : nil, accentColor: accentColor) { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { showSummary = true } }
            }
            WorkspaceDropdownRow(title: L10n.t("行模板", "Row Templates"), subtitle: L10n.t("一键创建预设记录", "1-click preset records"), systemImage: "sparkles", trailingBadge: config.templates.isEmpty ? nil : "\(config.templates.count)", accentColor: accentColor) { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { showTemplates = true } }
            if !compact {
                WorkspaceDropdownDivider(); WorkspaceDropdownSectionHeader(title: L10n.t("导出视图", "Export View"))
                WorkspaceDropdownRow(title: L10n.t("复制为 Markdown 表格", "Copy as Markdown Table"), systemImage: "doc.on.clipboard", accentColor: accentColor) { dismiss(); controller.copyMarkdownToClipboard(for: database) }
                WorkspaceDropdownRow(title: L10n.t("导出 CSV (.csv)…", "Export CSV (.csv)…"), systemImage: "tablecells", accentColor: accentColor) { dismiss(); controller.exportDatabaseFile(for: database, asCSV: true) }
                WorkspaceDropdownRow(title: L10n.t("导出 Markdown (.md)…", "Export Markdown (.md)…"), systemImage: "doc.text", accentColor: accentColor) { dismiss(); controller.exportDatabaseFile(for: database, asCSV: false) }
            }
        }
        .popover(isPresented: $showSchema, arrowEdge: .bottom) { AdvancedPropertiesManagerPopover(store: store, controller: controller, database: database, accentColor: accentColor) }
        .popover(isPresented: $showSummary, arrowEdge: .bottom) { SummaryConfigPopover(controller: controller, database: database, availableFields: availableFilterFields, accentColor: accentColor) }
        .popover(isPresented: $showTemplates, arrowEdge: .bottom) { RowTemplatesPopover(store: store, controller: controller, database: database, accentColor: accentColor) { showTemplates = false } }
    }

    private var searchInputPill: some View {
        let binding = controller.searchBinding(for: database.id)
        return HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            TextField(L10n.t("搜索记录…", "Search rows…"), text: binding).textFieldStyle(.plain).font(.system(size: 12)).frame(width: compact ? 105 : 132)
            if !binding.wrappedValue.isEmpty { Button { binding.wrappedValue = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary) }.buttonStyle(.plain).workspacePointingHand() }
        }.padding(.horizontal, 8).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(WorkspaceDesignTokens.subtleFill(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75))
    }

    private func pillTrigger(_ icon: String, _ label: String, _ isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { pillLabel(icon, label, isActive) }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.965, cornerRadius: 7, showHoverBackground: true)).workspacePointingHand()
    }
    private func pillLabel(_ icon: String, _ label: String, _ isActive: Bool) -> some View {
        let tint = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        return HStack(spacing: label.isEmpty ? 0 : 4.5) {
            Image(systemName: icon).font(.system(size: 11, weight: isActive ? .semibold : .medium))
            if !label.isEmpty { Text(label).font(.system(size: 12, weight: isActive ? .semibold : .medium)).lineLimit(1) }
        }.foregroundStyle(isActive ? tint : .primary.opacity(0.84)).padding(.horizontal, label.isEmpty ? 8 : 9.5).frame(height: 27)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isActive ? tint.opacity(colorScheme == .dark ? 0.20 : 0.12) : WorkspaceDesignTokens.subtleFill(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(isActive ? tint.opacity(0.42) : WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75))
    }
}

private struct CompoundFilterBuilderPopover: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase, availableFields: [FilterFieldTarget], accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    private var config: DatabaseAdvancedConfig { controller.config(for: database) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L10n.t("复合筛选", "Compound Filters"), systemImage: "line.3.horizontal.decrease.circle.fill").font(.system(size: 13, weight: .semibold)); Spacer()
                Picker("", selection: Binding(get: { config.filterGroup.conjunction }, set: { controller.setFilterConjunction(databaseId: database.id, conjunction: $0) })) {
                    ForEach(FilterConjunction.allCases) { Text(L10n.t("匹配 \($0.localizedDisplayName)", "Match \($0.localizedDisplayName)")).tag($0) }
                }.pickerStyle(.segmented).frame(width: 150)
            }
            Toggle(L10n.t("包含已完成项目", "Include completed items"), isOn: Binding(get: { controller.activeShowCompleted(for: database.id) }, set: { controller.setShowCompleted($0, for: database.id) })).font(.system(size: 12)).toggleStyle(.switch).controlSize(.small)
            Divider()
            if config.filterGroup.rules.isEmpty && config.filterGroup.subgroups.isEmpty {
                Text(L10n.t("尚未配置筛选规则。添加条件或嵌套「且 / 或」规则组以筛选此视图。", "No filter rules configured yet. Add rules or nested AND/OR groups to slice this view.")).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 6)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(config.filterGroup.rules.enumerated()), id: \.element.id) { idx, rule in
                            FilterRuleRowEditor(prefixLabel: idx == 0 ? L10n.t("条件", "Where") : config.filterGroup.conjunction.localizedDisplayName, rule: rule, database: database, config: config, availableFields: availableFields, onUpdate: { controller.updateFilterRule(databaseId: database.id, rule: $0) }, onDelete: { controller.removeFilterRule(databaseId: database.id, ruleId: rule.id) })
                        }
                        ForEach(config.filterGroup.subgroups) { subgroupCard($0) }
                    }
                }.frame(maxHeight: 280)
            }
            Divider()
            HStack(spacing: 10) {
                Button { controller.addFilterRule(databaseId: database.id) } label: { Label(L10n.t("添加筛选条件", "Add Filter Rule"), systemImage: "plus").font(.system(size: 12, weight: .semibold)) }.buttonStyle(.plain).foregroundStyle(accentColor).workspacePointingHand()
                Button { controller.addFilterSubgroup(databaseId: database.id) } label: { Label(L10n.t("添加筛选组", "Add Filter Group"), systemImage: "rectangle.stack.badge.plus").font(.system(size: 12, weight: .medium)) }.buttonStyle(.plain).foregroundStyle(.secondary).workspacePointingHand()
                Spacer()
                if !config.filterGroup.isEmpty {
                    Button(L10n.t("清除全部", "Clear All")) { controller.clearAllFilters(databaseId: database.id) }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)).workspacePointingHand()
                }
            }
        }.padding(14).frame(width: 490).background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }

    private func subgroupCard(_ subgroup: FilterGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("\(config.filterGroup.conjunction.localizedDisplayName) 规则组", "\(config.filterGroup.conjunction.localizedDisplayName.uppercased()) GROUP")).font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary)
                Picker("", selection: Binding(get: { subgroup.conjunction }, set: { var c = subgroup; c.conjunction = $0; controller.updateFilterSubgroup(databaseId: database.id, subgroup: c) })) {
                    ForEach(FilterConjunction.allCases) { Text($0.localizedDisplayName).tag($0) }
                }.pickerStyle(.segmented).frame(width: 110)
                Spacer()
                Button { var c = subgroup; c.rules.append(FilterRule(field: .title, op: .contains, value: "")); controller.updateFilterSubgroup(databaseId: database.id, subgroup: c) } label: { Image(systemName: "plus.circle").font(.system(size: 12)) }.buttonStyle(.plain).workspacePointingHand().help(L10n.t("添加条件到规则组", "Add rule to group"))
                Button { controller.removeFilterSubgroup(databaseId: database.id, subgroupId: subgroup.id) } label: { Image(systemName: "trash").font(.system(size: 11.5)).foregroundStyle(.secondary) }.buttonStyle(.plain).workspacePointingHand().help(L10n.t("移除筛选组", "Remove filter group"))
            }
            ForEach(Array(subgroup.rules.enumerated()), id: \.element.id) { idx, subRule in
                FilterRuleRowEditor(
                    prefixLabel: idx == 0 ? L10n.t("条件", "Where") : subgroup.conjunction.localizedDisplayName, rule: subRule, database: database, config: config, availableFields: availableFields,
                    onUpdate: { u in var c = subgroup; if let i = c.rules.firstIndex(where: { $0.id == u.id }) { c.rules[i] = u }; controller.updateFilterSubgroup(databaseId: database.id, subgroup: c) },
                    onDelete: { var c = subgroup; c.rules.removeAll { $0.id == subRule.id }; if c.rules.isEmpty { controller.removeFilterSubgroup(databaseId: database.id, subgroupId: subgroup.id) } else { controller.updateFilterSubgroup(databaseId: database.id, subgroup: c) } }
                )
            }
        }.padding(9).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(WorkspaceDesignTokens.subtleFill(colorScheme))).overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75))
    }
}

private struct FilterRuleRowEditor: View {
    let prefixLabel: String, rule: FilterRule, database: WorkspaceDatabase, config: DatabaseAdvancedConfig, availableFields: [FilterFieldTarget]
    let onUpdate: (FilterRule) -> Void, onDelete: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(prefixLabel).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
            Menu { ForEach(availableFields) { f in Button { var u = rule; u.field = f; onUpdate(u) } label: { Label(f.localizedDisplayName(in: database, config: config), systemImage: f.iconName(in: database)) } } } label: { chipLabel(rule.field.localizedDisplayName(in: database, config: config), "chevron.up.chevron.down", bold: true) }.menuStyle(.borderlessButton).fixedSize()
            Menu { ForEach(DatabaseFilterOperator.allCases) { op in Button(op.localizedDisplayName) { var u = rule; u.op = op; onUpdate(u) } } } label: { chipLabel(rule.op.localizedDisplayName, "chevron.down", bold: false) }.menuStyle(.borderlessButton).fixedSize()
            if rule.op.requiresValueOperand { valueOperandControl } else { Spacer(minLength: 0) }
            Button(action: onDelete) { Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: 22, height: 22) }.buttonStyle(.plain).workspacePointingHand()
        }
    }

    @ViewBuilder
    private var valueOperandControl: some View {
        switch rule.field {
        case .status:
            let lbl = rule.value.isEmpty ? L10n.t("选择状态…", "Select status…") : (database.sortedColumns.first(where: { $0.name == rule.value })?.localizedDisplayName ?? rule.value)
            Menu { ForEach(database.sortedColumns) { col in Button(col.localizedDisplayName) { var c = rule; c.value = col.name; onUpdate(c) } } } label: { pillValue(lbl) }.menuStyle(.borderlessButton)
        case .priority:
            let tok: (TaskPriority) -> String = { switch $0 { case .none: "None"; case .low: "Low"; case .medium: "Medium"; case .high: "High" } }
            let lbl = rule.value.isEmpty ? L10n.t("选择优先级…", "Select priority…") : (TaskPriority.allCases.first(where: { tok($0).caseInsensitiveCompare(rule.value) == .orderedSame })?.localizedDisplayName ?? rule.value)
            Menu { ForEach(TaskPriority.allCases, id: \.rawValue) { p in Button(p.localizedDisplayName) { var c = rule; c.value = tok(p); onUpdate(c) } } } label: { pillValue(lbl) }.menuStyle(.borderlessButton)
        case .isCompleted, .isFlagged:
            let l = rule.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let lbl = l.isEmpty ? L10n.t("是 / 否", "Yes / No") : (["true", "1", "yes", "checked", "done"].contains(l) ? L10n.t("是", "Yes") : (["false", "0", "no", "unchecked"].contains(l) ? L10n.t("否", "No") : rule.value))
            Menu { Button(L10n.t("是", "Yes")) { var c = rule; c.value = "true"; onUpdate(c) }; Button(L10n.t("否", "No")) { var c = rule; c.value = "false"; onUpdate(c) } } label: { pillValue(lbl) }.menuStyle(.borderlessButton)
        case .property(let propId):
            if let s = database.properties.first(where: { $0.id == propId }), (s.type == .select || s.type == .multiSelect), !s.options.isEmpty {
                Menu { ForEach(s.options) { opt in Button(opt.label) { var c = rule; c.value = opt.label; onUpdate(c) } } } label: { pillValue(rule.value.isEmpty ? L10n.t("选择选项…", "Choose option…") : rule.value) }.menuStyle(.borderlessButton)
            } else { freeTextField }
        default: freeTextField
        }
    }

    private var freeTextField: some View {
        TextField(rule.field == .dueDate ? L10n.t("YYYY-MM-DD 或 today", "YYYY-MM-DD or today") : L10n.t("输入值…", "Value…"), text: Binding(get: { rule.value }, set: { var c = rule; c.value = $0; onUpdate(c) }))
            .textFieldStyle(.plain).font(.system(size: 12)).padding(.horizontal, 8).frame(height: 25).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    private func chipLabel(_ text: String, _ icon: String, bold: Bool) -> some View {
        HStack(spacing: 4) { Text(text).font(.system(size: 12, weight: bold ? .medium : .regular)).lineLimit(1); Image(systemName: icon).font(.system(size: 9)).foregroundStyle(.secondary) }
            .padding(.horizontal, 8).frame(height: 25).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    private func pillValue(_ text: String) -> some View {
        HStack(spacing: 4) { Text(text).font(.system(size: 12)).lineLimit(1); Spacer(minLength: 2); Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(.secondary) }
            .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 25).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct MultiSortEditorPopover: View {
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase, availableFields: [FilterFieldTarget], accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    private var config: DatabaseAdvancedConfig { controller.config(for: database) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L10n.t("多级排序", "Multi-Level Sort"), systemImage: "arrow.up.arrow.down").font(.system(size: 13, weight: .semibold)); Spacer()
                if !config.sortRules.isEmpty { Button(L10n.t("清除", "Clear")) { controller.clearSorts(databaseId: database.id) }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)).workspacePointingHand() }
            }
            if config.sortRules.isEmpty {
                Text(L10n.t("当前为手动排序。添加一个或多个排序层级以自动排列记录。", "Sorted manually. Add one or more sort levels to order records automatically.")).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 4)
            } else {
                ForEach(Array(config.sortRules.enumerated()), id: \.element.id) { idx, rule in
                    HStack(spacing: 6) {
                        Text("\(idx + 1).").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary).frame(width: 18)
                        Menu { ForEach(availableFields) { f in Button(f.localizedDisplayName(in: database, config: config)) { var u = rule; u.field = f; controller.updateSortRule(databaseId: database.id, rule: u) } } } label: {
                            HStack { Text(rule.field.localizedDisplayName(in: database, config: config)).font(.system(size: 12, weight: .medium)); Spacer(); Image(systemName: "chevron.down").font(.system(size: 9)) }
                                .padding(.horizontal, 8).frame(width: 150, height: 26).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }.menuStyle(.borderlessButton)
                        Picker("", selection: Binding(get: { rule.ascending }, set: { var u = rule; u.ascending = $0; controller.updateSortRule(databaseId: database.id, rule: u) })) {
                            Text(L10n.t("升序 ↑", "Asc ↑")).tag(true); Text(L10n.t("降序 ↓", "Desc ↓")).tag(false)
                        }.pickerStyle(.segmented).frame(width: 118)
                        Button { controller.moveSortRule(databaseId: database.id, at: idx, delta: -1) } label: { Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold)) }.buttonStyle(.plain).disabled(idx == 0)
                        Button { controller.moveSortRule(databaseId: database.id, at: idx, delta: 1) } label: { Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)) }.buttonStyle(.plain).disabled(idx == config.sortRules.count - 1)
                        Button { controller.removeSortRule(databaseId: database.id, ruleId: rule.id) } label: { Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary) }.buttonStyle(.plain)
                    }
                }
            }
            Divider()
            Menu { ForEach(availableFields) { f in Button { controller.addSortRule(databaseId: database.id, field: f, ascending: true) } label: { Label(f.localizedDisplayName(in: database, config: config), systemImage: f.iconName(in: database)) } } } label: {
                Label(L10n.t("添加排序层级", "Add Sort Level"), systemImage: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(accentColor)
            }.menuStyle(.borderlessButton)
        }.padding(14).frame(width: 390).background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}

private struct GroupByEditorPopover: View {
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase, accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    private var config: DatabaseAdvancedConfig { controller.config(for: database) }
    private var fields: [GroupByField] { [.none, .status, .priority, .isCompleted, .dueDate(.relative), .dueDate(.month), .tags] + database.properties.map { .property($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.t("记录分组方式", "Group Records By"), systemImage: "rectangle.3.group").font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 3) {
                ForEach(fields) { f in
                    let sel = config.groupBy.field == f
                    Button { controller.setGroupByField(databaseId: database.id, field: f) } label: {
                        HStack { Text(f.localizedDisplayName(in: database)).font(.system(size: 12.5, weight: sel ? .semibold : .regular)); Spacer(); if sel { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(accentColor) } }
                            .padding(.horizontal, 8).padding(.vertical, 5).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(sel ? accentColor.opacity(0.12) : Color.clear))
                    }.buttonStyle(.plain).workspacePointingHand()
                }
            }
            if config.groupBy.field.isEnabled {
                Divider()
                Toggle(L10n.t("隐藏空分组", "Hide empty groups"), isOn: Binding(get: { config.groupBy.hideEmptyGroups }, set: { v in controller.updateConfig(for: database.id) { $0.groupBy.hideEmptyGroups = v } })).font(.system(size: 12)).toggleStyle(.switch).controlSize(.small)
                Toggle(L10n.t("按分组升序排列", "Ascending group order"), isOn: Binding(get: { config.groupBy.ascending }, set: { v in controller.updateConfig(for: database.id) { $0.groupBy.ascending = v } })).font(.system(size: 12)).toggleStyle(.switch).controlSize(.small)
            }
        }.padding(14).frame(width: 265).background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}

private struct AdvancedPropertiesManagerPopover: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase, accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    @State private var section = 0
    @State private var formulaName = ""
    @State private var formulaExpr = ""
    @State private var formulaFmt = 0
    @State private var relationName = ""
    @State private var relationTargetDbId: UUID?
    @State private var rollupName = ""
    @State private var rollupSummaryFn: DatabaseSummaryFunction = .checkedPercent
    @State private var newPropName = ""
    @State private var newPropType: PropertyType = .select
    @State private var newPropOptionsCSV = L10n.t("高, 中, 低", "High, Medium, Low")

    private var config: DatabaseAdvancedConfig { controller.config(for: database) }
    private var resolvedFormat: FormulaResultFormat { switch formulaFmt { case 1: .percent; case 2: .progressBar; case 3: .currency(symbol: "$"); default: .automatic } }
    private var samplePreview: String {
        guard !formulaExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return L10n.t("输入公式表达式，支持 prop(\"Title\")、if()、round()、dateBetween() 等…", "Enter an expression using prop(\"Title\"), if(), round(), dateBetween()…") }
        let sample = controller.queriedItems(for: database).first ?? WorkspaceItem(databaseId: database.id, title: L10n.t("示例任务", "Sample Task"), columnId: database.sortedColumns.first?.id ?? UUID(), priority: .high)
        let out = DatabaseFormulaEvaluator.evaluate(expression: formulaExpr, item: sample, database: database, config: config, allItemsByDatabase: controller.allItemsByDatabase).formatted(using: resolvedFormat)
        return L10n.t("预览「\(sample.title)」：\(out)", "Preview on \"\(sample.title)\": \(out)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $section) {
                Text(L10n.t("公式 (\(config.formulas.count))", "Formulas (\(config.formulas.count))")).tag(0)
                Text(L10n.t("关联 (\(config.relations.count + config.rollups.count))", "Relations (\(config.relations.count + config.rollups.count))")).tag(1)
                Text(L10n.t("属性列 (\(database.properties.count))", "Columns (\(database.properties.count))")).tag(2)
            }.pickerStyle(.segmented)
            if section == 0 { formulasPanel } else if section == 1 { relationsPanel } else { columnsPanel }
        }.padding(14).frame(width: 440).background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }

    private var formulasPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !config.formulas.isEmpty {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(config.formulas) { f in
                            HStack {
                                Image(systemName: "function").font(.system(size: 11, weight: .semibold)).foregroundStyle(accentColor)
                                VStack(alignment: .leading, spacing: 1) { Text(f.name).font(.system(size: 12.5, weight: .semibold)); Text(f.expression).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1) }
                                Spacer()
                                Toggle(L10n.t("卡片", "Card"), isOn: Binding(get: { f.isVisibleInCard }, set: { var c = f; c.isVisibleInCard = $0; controller.updateFormula(databaseId: database.id, formula: c) })).toggleStyle(.checkbox).font(.system(size: 11))
                                Button { controller.deleteFormula(databaseId: database.id, formulaId: f.id) } label: { Image(systemName: "trash").font(.system(size: 11.5)).foregroundStyle(.secondary) }.buttonStyle(.plain)
                            }.padding(7).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }.frame(maxHeight: 130)
            }
            Divider()
            Text(L10n.t("新建公式列", "New Formula Column")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField(L10n.t("列名称（如 评分）", "Column Name (e.g. Score)"), text: $formulaName).textFieldStyle(.roundedBorder).font(.system(size: 12))
                Picker("", selection: $formulaFmt) { Text(FormulaResultFormat.automatic.localizedDisplayName).tag(0); Text(FormulaResultFormat.percent.localizedDisplayName).tag(1); Text(FormulaResultFormat.progressBar.localizedDisplayName).tag(2); Text(FormulaResultFormat.currency(symbol: "$").localizedDisplayName).tag(3) }.frame(width: 125)
            }
            TextField(L10n.t("例如：if(prop(\"Completed\"), 100, prop(\"Priority\") * 25)", "e.g. if(prop(\"Completed\"), 100, prop(\"Priority\") * 25)"), text: $formulaExpr).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
            HStack(spacing: 6) {
                Text(L10n.t("预设：", "Presets:")).font(.system(size: 11)).foregroundStyle(.secondary)
                presetChip(L10n.t("进度 %", "Progress %"), "if(prop(\"Completed\"), 100, prop(\"Priority\") * 25)", 2)
                presetChip(L10n.t("剩余天数", "Days Left"), "dateBetween(prop(\"Due Date\"), today(), \"days\")", 0)
                presetChip(L10n.t("徽章", "Badge"), "concat(prop(\"Status\"), \" · \", prop(\"Title\"))", 0)
            }
            Text(samplePreview).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                Spacer()
                accentBtn(L10n.t("添加公式", "Add Formula"), enabled: !formulaExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    controller.addFormula(databaseId: database.id, name: formulaName.isEmpty ? L10n.t("公式", "Formula") : formulaName, expression: formulaExpr, format: resolvedFormat, isVisibleInCard: true); formulaName = ""; formulaExpr = ""
                }
            }
        }
    }

    private func presetChip(_ label: String, _ expr: String, _ fmt: Int) -> some View {
        Button { if formulaName.isEmpty { formulaName = label }; formulaExpr = expr; formulaFmt = fmt } label: {
            Text(label).font(.system(size: 10.5, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2.5).background(accentColor.opacity(0.12), in: Capsule()).foregroundStyle(accentColor)
        }.buttonStyle(.plain).workspacePointingHand()
    }

    private var relationsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(config.relations) { rel in
                HStack {
                    Image(systemName: "arrow.up.right.square").foregroundStyle(accentColor)
                    Text("\(rel.name) → \(store.databases.first(where: { $0.id == rel.targetDatabaseId })?.title ?? L10n.t("数据库", "Database"))").font(.system(size: 12, weight: .medium)); Spacer()
                    Button { controller.deleteRelation(databaseId: database.id, relationId: rel.id) } label: { Image(systemName: "trash").font(.system(size: 11)) }.buttonStyle(.plain)
                }
            }
            ForEach(config.rollups) { roll in
                HStack {
                    Image(systemName: "magnifyingglass.circle").foregroundStyle(.purple)
                    Text("\(roll.name) (\(roll.aggregation.localizedDisplayName))").font(.system(size: 12, weight: .medium)); Spacer()
                    Button { controller.deleteRollup(databaseId: database.id, rollupId: roll.id) } label: { Image(systemName: "trash").font(.system(size: 11)) }.buttonStyle(.plain)
                }
            }
            Divider()
            Text(L10n.t("添加跨库关联", "Add Cross-Database Relation")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField(L10n.t("关联名称", "Relation Name"), text: $relationName).textFieldStyle(.roundedBorder).font(.system(size: 12))
                Picker(L10n.t("目标", "Target"), selection: Binding(get: { relationTargetDbId ?? database.id }, set: { relationTargetDbId = $0 })) { ForEach(store.databases) { Text($0.title).tag($0.id) } }.labelsHidden().frame(width: 145)
                accentBtn(L10n.t("添加", "Add"), enabled: true) {
                    controller.addRelation(databaseId: database.id, spec: RelationPropertySpec(name: relationName.isEmpty ? L10n.t("关联项目", "Related Items") : relationName, targetDatabaseId: relationTargetDbId ?? database.id, isVisibleInTable: true, isVisibleInCard: true)); relationName = ""
                }
            }
            if !config.relations.isEmpty {
                Divider()
                Text(L10n.t("基于关联添加汇总列", "Add Rollup Over Relation")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    TextField(L10n.t("汇总名称", "Rollup Name"), text: $rollupName).textFieldStyle(.roundedBorder).font(.system(size: 12))
                    Picker("", selection: $rollupSummaryFn) { ForEach([DatabaseSummaryFunction.countAll, .checkedPercent, .checkedCount], id: \.self) { Text($0.localizedDisplayName).tag($0) } }.labelsHidden().frame(width: 120)
                    Button {
                        guard let relId = config.relations.first?.id else { return }
                        controller.addRollup(databaseId: database.id, spec: RollupPropertySpec(name: rollupName.isEmpty ? L10n.t("汇总", "Rollup") : rollupName, relationPropertyId: relId, targetField: .isCompleted, aggregation: rollupSummaryFn, isVisibleInTable: true, isVisibleInCard: true)); rollupName = ""
                    } label: {
                        Text(L10n.t("添加", "Add")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.primary).padding(.horizontal, 11).padding(.vertical, 4.5).background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6)).aexusPointingHand()
                }
            }
        }
    }

    private var columnsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !database.properties.isEmpty {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(database.properties) { prop in
                            HStack {
                                Image(systemName: prop.type.iconName).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                Text(prop.name).font(.system(size: 12.5, weight: .medium)); Spacer()
                                Toggle(L10n.t("表格", "Table"), isOn: Binding(get: { prop.isVisibleInTable }, set: { var c = prop; c.isVisibleInTable = $0; store.updateProperty(databaseId: database.id, property: c) })).toggleStyle(.checkbox).font(.system(size: 11))
                                Toggle(L10n.t("卡片", "Card"), isOn: Binding(get: { prop.isVisibleInCard }, set: { var c = prop; c.isVisibleInCard = $0; store.updateProperty(databaseId: database.id, property: c) })).toggleStyle(.checkbox).font(.system(size: 11))
                                Button { store.deleteProperty(databaseId: database.id, propertyId: prop.id) } label: { Image(systemName: "trash").font(.system(size: 11)) }.buttonStyle(.plain)
                            }
                        }
                    }
                }.frame(maxHeight: 140)
            }
            Divider()
            Text(L10n.t("添加类型化属性列", "Add Typed Property Column")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField(L10n.t("属性名称", "Property Name"), text: $newPropName).textFieldStyle(.roundedBorder).font(.system(size: 12))
                Picker("", selection: $newPropType) { ForEach(PropertyType.allCases) { Text($0.localizedDisplayName).tag($0) } }.labelsHidden().frame(width: 120)
                accentBtn(L10n.t("添加", "Add"), enabled: true) {
                    let pal = ["#007AFF", "#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#00C7BE"]
                    let opts: [PropertyOption] = (newPropType == .select || newPropType == .multiSelect) ? newPropOptionsCSV.split(whereSeparator: { $0 == "," || $0 == "，" }).enumerated().compactMap { i, s in let l = s.trimmingCharacters(in: .whitespacesAndNewlines); return l.isEmpty ? nil : PropertyOption(label: l, colorHex: pal[i % pal.count]) } : []
                    store.addProperty(databaseId: database.id, name: newPropName.isEmpty ? newPropType.localizedDisplayName : newPropName, type: newPropType, options: opts); newPropName = ""
                }
            }
            if newPropType == .select || newPropType == .multiSelect {
                TextField(L10n.t("逗号分隔选项（如 P0, P1, P2）", "Comma-separated options (e.g. P0, P1, P2)"), text: $newPropOptionsCSV).textFieldStyle(.roundedBorder).font(.system(size: 11.5))
            }
        }
    }

    private func accentBtn(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(enabled ? Color.white : Color.secondary).padding(.horizontal, 11).padding(.vertical, 4.5)
                .background(enabled ? accentColor : WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6)).aexusPointingHand(enabled).disabled(!enabled)
    }
}

private struct SummaryConfigPopover: View {
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase, availableFields: [FilterFieldTarget], accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    private var config: DatabaseAdvancedConfig { controller.config(for: database) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L10n.t("列底统计汇总", "Column Footer Summaries"), systemImage: "sum").font(.system(size: 13, weight: .semibold))
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(availableFields.prefix(12)) { field in
                        let fn = config.summaryFunction(for: field)
                        HStack {
                            Label(field.localizedDisplayName(in: database, config: config), systemImage: field.iconName(in: database)).font(.system(size: 12)).lineLimit(1); Spacer()
                            Menu { ForEach(DatabaseSummaryFunction.allCases) { f in Button(f.localizedDisplayName) { controller.updateConfig(for: database.id) { $0.setSummaryFunction(f, for: field) } } } } label: {
                                Text(fn == .none ? L10n.t("无", "None") : fn.localizedDisplayName).font(.system(size: 11.5, weight: fn == .none ? .regular : .semibold))
                                    .foregroundStyle(fn == .none ? Color.secondary : accentColor).padding(.horizontal, 8).frame(height: 23).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }.menuStyle(.borderlessButton)
                        }
                    }
                }
            }.frame(maxHeight: 240)
        }.padding(14).frame(width: 310).background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}

private struct RowTemplatesPopover: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase, accentColor: Color, onDismiss: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var name = ""
    @State private var prefix = ""
    @State private var subtasks = L10n.t("调研, 起草, 验证", "Research, Draft, Verify")
    private var config: DatabaseAdvancedConfig { controller.config(for: database) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.t("从模板新建记录", "New Record from Template"), systemImage: "sparkles").font(.system(size: 13, weight: .semibold))
            ForEach(config.templates) { tpl in
                let n = tpl.defaultSubtasks.count, subLbl = L10n.t("\(n) 个子任务", n == 1 ? "1 subtask" : "\(n) subtasks")
                HStack(spacing: 8) {
                    Button { _ = controller.instantiateTemplate(tpl, in: database); onDismiss() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: tpl.icon).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color(wsHex: tpl.colorHex)).frame(width: 24, height: 24).background(Color(wsHex: tpl.colorHex).opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) { Text(tpl.localizedDisplayName).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.primary); Text("\(subLbl) · \(tpl.defaultPriority.localizedDisplayName)").font(.system(size: 10.5)).foregroundStyle(.secondary) }
                            Spacer(); Text(L10n.t("创建", "Create")).font(.system(size: 11, weight: .semibold)).foregroundStyle(accentColor)
                        }.padding(.horizontal, 8).padding(.vertical, 5).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }.buttonStyle(.plain).workspacePointingHand()
                    Button { controller.deleteTemplate(databaseId: database.id, templateId: tpl.id) } label: { Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(.tertiary) }.buttonStyle(.plain)
                }
            }
            Divider()
            Text(L10n.t("保存自定义行模板", "Save Custom Row Template")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField(L10n.t("模板名称", "Template Name"), text: $name).textFieldStyle(.roundedBorder).font(.system(size: 12))
                TextField(L10n.t("标题前缀", "Title Prefix"), text: $prefix).textFieldStyle(.roundedBorder).font(.system(size: 12))
            }
            HStack(spacing: 6) {
                TextField(L10n.t("子任务（逗号分隔）", "Subtasks (comma-separated)"), text: $subtasks).textFieldStyle(.roundedBorder).font(.system(size: 11.5))
                let canSave = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    let t = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }
                    let subs = subtasks.split(whereSeparator: { $0 == "," || $0 == "，" }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    controller.saveTemplate(databaseId: database.id, template: DatabaseRowTemplate(name: t, icon: "doc.badge.plus", colorHex: database.colorHex, defaultTitle: prefix.isEmpty ? "\(t): " : prefix, defaultPriority: .medium, defaultSubtasks: subs, dueDateOffsetDays: 3, defaultDurationDays: 3))
                    name = ""; prefix = ""
                } label: {
                    Text(L10n.t("保存", "Save")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(canSave ? Color.white : Color.secondary).padding(.horizontal, 11).padding(.vertical, 4.5)
                        .background(canSave ? accentColor : WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6)).aexusPointingHand(canSave).disabled(!canSave)
            }
        }.padding(14).frame(width: 350).background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}
