import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

/// Notion-style pill control bar for Database V2 providing rich interactive popovers for:
/// - Compound `FilterGroup` (AND / OR + nested subgroups + 16 operators)
/// - Multi-level `SortRule` stack
/// - `GroupBySpec` (Status, Priority, Completion, Due Date, Tags, Custom Select/Checkbox/Text)
/// - `Properties & Formulas` (Custom columns, Formula 2.0 editor with live preview, Cross-DB Relations & Rollups)
/// - `Summary` column footer metrics
/// - `Templates` 1-click row templates & CSV/Markdown export
public struct DatabaseFilterSortGroupBar: View {
    @ObservedObject public var store: WorkspaceStore
    @ObservedObject public var controller: DatabaseV2Controller
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var showFilterPopover = false
    @State private var showSortPopover = false
    @State private var showGroupPopover = false
    @State private var showFormulaSchemaPopover = false
    @State private var showSummaryPopover = false
    @State private var showTemplatesPopover = false
    @State private var showMoreToolsMenu = false

    public init(
        store: WorkspaceStore,
        controller: DatabaseV2Controller,
        database: WorkspaceDatabase,
        compact: Bool = false,
        accentColor: Color = Color(wsHex: "#007AFF")
    ) {
        self.store = store
        self.controller = controller
        self.database = database
        self.compact = compact
        self.accentColor = accentColor
    }

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    private var availableFilterFields: [FilterFieldTarget] {
        var list: [FilterFieldTarget] = [
            .title, .status, .priority, .dueDate, .isCompleted, .isFlagged, .tags, .createdAt, .updatedAt
        ]
        for prop in database.properties {
            list.append(.property(prop.id))
        }
        for formula in config.formulas {
            list.append(.formula(formula.id))
        }
        for relation in config.relations {
            list.append(.relation(relation.id))
        }
        for rollup in config.rollups {
            list.append(.rollup(rollup.id))
        }
        return list
    }

    public var body: some View {
        let _ = l10n.language
        let activeFilters = config.filterGroup.activeRuleCount + (controller.activeShowCompleted(for: database.id) ? 0 : 1)
        let activeSorts = config.sortRules.count
        let isGrouped = config.groupBy.field.isEnabled
        let advPropCount = config.formulas.count + config.relations.count + config.rollups.count
        let activeSummaries = config.columnSummaries.values.filter { $0 != .none }.count

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                // 1. Search Input Pill
                searchInputPill

                // 2. Filter Pill
                pillTrigger(
                    icon: "line.3.horizontal.decrease",
                    label: activeFilters > 0
                        ? L10n.t("筛选 · \(activeFilters)", "Filter · \(activeFilters)")
                        : L10n.t("筛选", "Filter"),
                    isActive: activeFilters > 0 || showFilterPopover
                ) {
                    showFilterPopover = true
                }
                .help(L10n.t("按条件筛选数据库记录", "Filter database records by conditions"))
                .popover(isPresented: $showFilterPopover, arrowEdge: .bottom) {
                    CompoundFilterBuilderPopover(
                        store: store,
                        controller: controller,
                        database: database,
                        availableFields: availableFilterFields,
                        accentColor: accentColor
                    )
                }

                // 3. Sort Pill
                pillTrigger(
                    icon: "arrow.up.arrow.down",
                    label: activeSorts > 0
                        ? L10n.t("排序 · \(activeSorts)", "Sort · \(activeSorts)")
                        : L10n.t("排序", "Sort"),
                    isActive: activeSorts > 0 || showSortPopover
                ) {
                    showSortPopover = true
                }
                .help(L10n.t("配置多级排序规则", "Configure multi-level sort rules"))
                .popover(isPresented: $showSortPopover, arrowEdge: .bottom) {
                    MultiSortEditorPopover(
                        controller: controller,
                        database: database,
                        availableFields: availableFilterFields,
                        accentColor: accentColor
                    )
                }

                // 4. Group Pill
                pillTrigger(
                    icon: "rectangle.3.group",
                    label: isGrouped
                        ? L10n.t(
                            "分组：\(config.groupBy.field.localizedDisplayName(in: database))",
                            "Group: \(config.groupBy.field.localizedDisplayName(in: database))"
                        )
                        : L10n.t("分组", "Group"),
                    isActive: isGrouped || showGroupPopover
                ) {
                    showGroupPopover = true
                }
                .help(L10n.t("按字段对视图分组", "Group records in this view by a field"))
                .popover(isPresented: $showGroupPopover, arrowEdge: .bottom) {
                    GroupByEditorPopover(
                        controller: controller,
                        database: database,
                        accentColor: accentColor
                    )
                }

                // 5. Active Advanced Schema / Summary Badges (shown inline ONLY when active, keeping toolbar clean!)
                if advPropCount > 0 {
                    pillTrigger(
                        icon: "function",
                        label: L10n.t("公式 · \(advPropCount)", "Formulas · \(advPropCount)"),
                        isActive: true
                    ) {
                        showFormulaSchemaPopover = true
                    }
                    .help(L10n.t("管理公式、关联与汇总列", "Manage formula, relation, and rollup columns"))
                }

                if !compact && activeSummaries > 0 {
                    pillTrigger(
                        icon: "sum",
                        label: L10n.t("汇总 · \(activeSummaries)", "Summary · \(activeSummaries)"),
                        isActive: true
                    ) {
                        showSummaryPopover = true
                    }
                    .help(L10n.t("配置列底统计汇总", "Configure column footer summaries"))
                }

                // 6. Decluttered More Tools (`⋯`) Popover Menu (Schema, Formulas, Summary, Templates & Export)
                WorkspacePopoverDropdown(
                    isPresented: $showMoreToolsMenu,
                    arrowEdge: .bottom,
                    minMenuWidth: 228,
                    maxMenuWidth: 268
                ) { isOpen in
                    pillLabelContent(
                        icon: "ellipsis",
                        label: compact ? "" : L10n.t("工具", "Tools"),
                        isActive: isOpen || showFormulaSchemaPopover || showSummaryPopover || showTemplatesPopover
                    )
                } content: { dismiss in
                    WorkspaceDropdownSectionHeader(title: L10n.t("结构与自动化", "Schema & Automation"))
                    WorkspaceDropdownRow(
                        title: L10n.t("属性、公式与关联", "Properties, Formulas & Relations"),
                        subtitle: advPropCount > 0
                            ? L10n.t(
                                "\(advPropCount) 个高级列",
                                advPropCount == 1 ? "1 advanced column" : "\(advPropCount) advanced columns"
                            )
                            : L10n.t("添加公式、关联与汇总", "Add Fx, Relations & Rollups"),
                        systemImage: "function",
                        trailingBadge: advPropCount > 0 ? "\(advPropCount)" : nil,
                        accentColor: accentColor
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            showFormulaSchemaPopover = true
                        }
                    }

                    if !compact {
                        WorkspaceDropdownRow(
                            title: L10n.t("列底汇总", "Column Summaries"),
                            subtitle: activeSummaries > 0
                                ? L10n.t(
                                    "\(activeSummaries) 个已启用统计",
                                    activeSummaries == 1 ? "1 active footer" : "\(activeSummaries) active footers"
                                )
                                : L10n.t("求和、均值、完成占比", "Sum, average, completion %"),
                            systemImage: "sum",
                            trailingBadge: activeSummaries > 0 ? "\(activeSummaries)" : nil,
                            accentColor: accentColor
                        ) {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                showSummaryPopover = true
                            }
                        }
                    }

                    WorkspaceDropdownRow(
                        title: L10n.t("行模板", "Row Templates"),
                        subtitle: L10n.t("一键创建预设记录", "1-click preset records"),
                        systemImage: "sparkles",
                        trailingBadge: config.templates.isEmpty ? nil : "\(config.templates.count)",
                        accentColor: accentColor
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            showTemplatesPopover = true
                        }
                    }

                    if !compact {
                        WorkspaceDropdownDivider()
                        WorkspaceDropdownSectionHeader(title: L10n.t("导出视图", "Export View"))
                        WorkspaceDropdownRow(
                            title: L10n.t("复制为 Markdown 表格", "Copy as Markdown Table"),
                            systemImage: "doc.on.clipboard",
                            accentColor: accentColor
                        ) {
                            dismiss()
                            controller.copyMarkdownToClipboard(for: database)
                        }
                        WorkspaceDropdownRow(
                            title: L10n.t("导出 CSV (.csv)…", "Export CSV (.csv)…"),
                            systemImage: "tablecells",
                            accentColor: accentColor
                        ) {
                            dismiss()
                            controller.exportDatabaseFile(for: database, asCSV: true)
                        }
                        WorkspaceDropdownRow(
                            title: L10n.t("导出 Markdown (.md)…", "Export Markdown (.md)…"),
                            systemImage: "doc.text",
                            accentColor: accentColor
                        ) {
                            dismiss()
                            controller.exportDatabaseFile(for: database, asCSV: false)
                        }
                    }
                }
                .popover(isPresented: $showFormulaSchemaPopover, arrowEdge: .bottom) {
                    AdvancedPropertiesManagerPopover(
                        store: store,
                        controller: controller,
                        database: database,
                        accentColor: accentColor
                    )
                }
                .popover(isPresented: $showSummaryPopover, arrowEdge: .bottom) {
                    SummaryConfigPopover(
                        controller: controller,
                        database: database,
                        availableFields: availableFilterFields,
                        accentColor: accentColor
                    )
                }
                .popover(isPresented: $showTemplatesPopover, arrowEdge: .bottom) {
                    RowTemplatesPopover(
                        store: store,
                        controller: controller,
                        database: database,
                        accentColor: accentColor
                    ) {
                        showTemplatesPopover = false
                    }
                }

                if activeFilters > 0 || !(controller.searchQueryByDatabaseId[database.id] ?? "").isEmpty {
                    Button {
                        withAnimation(AexusMotion.snappySpring) {
                            controller.clearAllFilters(databaseId: database.id)
                        }
                    } label: {
                        Text(L10n.t("重置", "Reset"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme))
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5, showHoverBackground: true))
                    .workspacePointingHand()
                }
            }
            .padding(.horizontal, compact ? 10 : 18)
            .padding(.vertical, 6)
        }
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    // MARK: - Subcomponents

    private var searchInputPill: some View {
        let binding = controller.searchBinding(for: database.id)
        return HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(L10n.t("搜索记录…", "Search rows…"), text: binding)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .frame(width: compact ? 105 : 132)
            if !binding.wrappedValue.isEmpty {
                Button {
                    binding.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)
        )
    }

    private func pillTrigger(
        icon: String,
        label: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            pillLabelContent(icon: icon, label: label, isActive: isActive)
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.965, cornerRadius: 7, showHoverBackground: true))
        .workspacePointingHand()
    }

    private func pillLabelContent(icon: String, label: String, isActive: Bool) -> some View {
        let activeTint = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        return HStack(spacing: label.isEmpty ? 0 : 4.5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(isActive ? activeTint : .primary.opacity(0.84))
        .padding(.horizontal, label.isEmpty ? 8 : 9.5)
        .frame(height: 27)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    isActive
                        ? activeTint.opacity(colorScheme == .dark ? 0.20 : 0.12)
                        : WorkspaceDesignTokens.subtleFill(colorScheme)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    isActive ? activeTint.opacity(0.42) : WorkspaceDesignTokens.border(colorScheme),
                    lineWidth: 0.75
                )
        )
    }
}

// MARK: - 1. Compound Filter Tree Popover (`AND` / `OR` + Subgroups)

private struct CompoundFilterBuilderPopover: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase
    let availableFields: [FilterFieldTarget]
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L10n.t("复合筛选", "Compound Filters"), systemImage: "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()

                Picker("", selection: Binding(
                    get: { config.filterGroup.conjunction },
                    set: { controller.setFilterConjunction(databaseId: database.id, conjunction: $0) }
                )) {
                    ForEach(FilterConjunction.allCases) { conj in
                        Text(L10n.t("匹配 \(conj.localizedDisplayName)", "Match \(conj.localizedDisplayName)")).tag(conj)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            Toggle(isOn: Binding(
                get: { controller.activeShowCompleted(for: database.id) },
                set: { controller.setShowCompleted($0, for: database.id) }
            )) {
                Text(L10n.t("包含已完成项目", "Include completed items"))
                    .font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider()

            if config.filterGroup.rules.isEmpty && config.filterGroup.subgroups.isEmpty {
                Text(L10n.t("尚未配置筛选规则。添加条件或嵌套「且 / 或」规则组以筛选此视图。", "No filter rules configured yet. Add rules or nested AND/OR groups to slice this view."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(config.filterGroup.rules.enumerated()), id: \.element.id) { idx, rule in
                            FilterRuleRowEditor(
                                prefixLabel: idx == 0 ? L10n.t("条件", "Where") : config.filterGroup.conjunction.localizedDisplayName,
                                rule: rule,
                                database: database,
                                config: config,
                                availableFields: availableFields,
                                onUpdate: { updated in
                                    controller.updateFilterRule(databaseId: database.id, rule: updated)
                                },
                                onDelete: {
                                    controller.removeFilterRule(databaseId: database.id, ruleId: rule.id)
                                }
                            )
                        }

                        ForEach(config.filterGroup.subgroups) { subgroup in
                            subgroupCard(subgroup)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }

            Divider()

            HStack(spacing: 10) {
                Button {
                    controller.addFilterRule(databaseId: database.id)
                } label: {
                    Label(L10n.t("添加筛选条件", "Add Filter Rule"), systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(accentColor)
                .workspacePointingHand()

                Button {
                    controller.addFilterSubgroup(databaseId: database.id)
                } label: {
                    Label(L10n.t("添加筛选组", "Add Filter Group"), systemImage: "rectangle.stack.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .workspacePointingHand()

                Spacer()

                if !config.filterGroup.isEmpty {
                    Button(L10n.t("清除全部", "Clear All")) {
                        controller.clearAllFilters(databaseId: database.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme))
                    .workspacePointingHand()
                }
            }
        }
        .padding(14)
        .frame(width: 490)
        .background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }

    private func subgroupCard(_ subgroup: FilterGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t(
                    "\(config.filterGroup.conjunction.localizedDisplayName) 规则组",
                    "\(config.filterGroup.conjunction.localizedDisplayName.uppercased()) GROUP"
                ))
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                Picker("", selection: Binding(
                    get: { subgroup.conjunction },
                    set: { newConj in
                        var copy = subgroup
                        copy.conjunction = newConj
                        controller.updateFilterSubgroup(databaseId: database.id, subgroup: copy)
                    }
                )) {
                    ForEach(FilterConjunction.allCases) { c in
                        Text(c.localizedDisplayName).tag(c)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 110)

                Spacer()

                Button {
                    var copy = subgroup
                    copy.rules.append(FilterRule(field: .title, op: .contains, value: ""))
                    controller.updateFilterSubgroup(databaseId: database.id, subgroup: copy)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help(L10n.t("添加条件到规则组", "Add rule to group"))

                Button {
                    controller.removeFilterSubgroup(databaseId: database.id, subgroupId: subgroup.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help(L10n.t("移除筛选组", "Remove filter group"))
            }

            ForEach(Array(subgroup.rules.enumerated()), id: \.element.id) { rIdx, subRule in
                FilterRuleRowEditor(
                    prefixLabel: rIdx == 0 ? L10n.t("条件", "Where") : subgroup.conjunction.localizedDisplayName,
                    rule: subRule,
                    database: database,
                    config: config,
                    availableFields: availableFields,
                    onUpdate: { updatedRule in
                        var copy = subgroup
                        if let i = copy.rules.firstIndex(where: { $0.id == updatedRule.id }) {
                            copy.rules[i] = updatedRule
                        }
                        controller.updateFilterSubgroup(databaseId: database.id, subgroup: copy)
                    },
                    onDelete: {
                        var copy = subgroup
                        copy.rules.removeAll { $0.id == subRule.id }
                        if copy.rules.isEmpty {
                            controller.removeFilterSubgroup(databaseId: database.id, subgroupId: subgroup.id)
                        } else {
                            controller.updateFilterSubgroup(databaseId: database.id, subgroup: copy)
                        }
                    }
                )
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)
        )
    }
}

private struct FilterRuleRowEditor: View {
    let prefixLabel: String
    let rule: FilterRule
    let database: WorkspaceDatabase
    let config: DatabaseAdvancedConfig
    let availableFields: [FilterFieldTarget]
    let onUpdate: (FilterRule) -> Void
    let onDelete: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared

    var body: some View {
        let _ = l10n.language
        HStack(spacing: 6) {
            Text(prefixLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .leading)

            Menu {
                ForEach(availableFields) { field in
                    Button {
                        var updated = rule
                        updated.field = field
                        onUpdate(updated)
                    } label: {
                        Label(field.localizedDisplayName(in: database, config: config), systemImage: field.iconName(in: database))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(rule.field.localizedDisplayName(in: database, config: config))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: 25)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Menu {
                ForEach(DatabaseFilterOperator.allCases) { op in
                    Button(op.localizedDisplayName) {
                        var updated = rule
                        updated.op = op
                        onUpdate(updated)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(rule.op.localizedDisplayName)
                        .font(.system(size: 12))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(height: 25)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if rule.op.requiresValueOperand {
                valueOperandControl
            } else {
                Spacer(minLength: 0)
            }

            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
        }
    }

    @ViewBuilder
    private var valueOperandControl: some View {
        switch rule.field {
        case .status:
            let selectedLabel: String = {
                guard !rule.value.isEmpty else { return L10n.t("选择状态…", "Select status…") }
                return database.sortedColumns.first(where: { $0.name == rule.value })?.localizedDisplayName ?? rule.value
            }()
            Menu {
                ForEach(database.sortedColumns) { col in
                    Button(col.localizedDisplayName) {
                        var copy = rule
                        copy.value = col.name
                        onUpdate(copy)
                    }
                }
            } label: {
                pillValueLabel(selectedLabel)
            }
            .menuStyle(.borderlessButton)

        case .priority:
            let selectedLabel: String = {
                guard !rule.value.isEmpty else { return L10n.t("选择优先级…", "Select priority…") }
                if let matched = TaskPriority.allCases.first(where: {
                    Self.priorityFilterToken($0).caseInsensitiveCompare(rule.value) == .orderedSame
                }) {
                    return matched.localizedDisplayName
                }
                return rule.value
            }()
            Menu {
                ForEach(TaskPriority.allCases, id: \.rawValue) { p in
                    Button(p.localizedDisplayName) {
                        var copy = rule
                        copy.value = Self.priorityFilterToken(p)
                        onUpdate(copy)
                    }
                }
            } label: {
                pillValueLabel(selectedLabel)
            }
            .menuStyle(.borderlessButton)

        case .isCompleted, .isFlagged:
            Menu {
                Button(L10n.t("是", "Yes")) {
                    var copy = rule; copy.value = "true"; onUpdate(copy)
                }
                Button(L10n.t("否", "No")) {
                    var copy = rule; copy.value = "false"; onUpdate(copy)
                }
            } label: {
                pillValueLabel(Self.localizedBooleanValueLabel(rule.value))
            }
            .menuStyle(.borderlessButton)

        case .property(let propId):
            if let schema = database.properties.first(where: { $0.id == propId }),
               (schema.type == .select || schema.type == .multiSelect),
               !schema.options.isEmpty {
                Menu {
                    ForEach(schema.options) { opt in
                        Button(opt.label) {
                            var copy = rule
                            copy.value = opt.label
                            onUpdate(copy)
                        }
                    }
                } label: {
                    pillValueLabel(rule.value.isEmpty ? L10n.t("选择选项…", "Choose option…") : rule.value)
                }
                .menuStyle(.borderlessButton)
            } else {
                freeTextOperandField
            }

        default:
            freeTextOperandField
        }
    }

    private static func priorityFilterToken(_ priority: TaskPriority) -> String {
        switch priority {
        case .none: return "None"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }

    private static func localizedBooleanValueLabel(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return L10n.t("是 / 否", "Yes / No") }
        if ["true", "1", "yes", "checked", "done"].contains(lower) {
            return L10n.t("是", "Yes")
        }
        if ["false", "0", "no", "unchecked"].contains(lower) {
            return L10n.t("否", "No")
        }
        return raw
    }

    private var freeTextOperandField: some View {
        TextField(
            rule.field == .dueDate ? L10n.t("YYYY-MM-DD 或 today", "YYYY-MM-DD or today") : L10n.t("输入值…", "Value…"),
            text: Binding(
                get: { rule.value },
                set: { newVal in
                    var copy = rule
                    copy.value = newVal
                    onUpdate(copy)
                }
            )
        )
        .textFieldStyle(.plain)
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .frame(height: 25)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func pillValueLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 12))
                .lineLimit(1)
            Spacer(minLength: 2)
            Image(systemName: "chevron.down")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: 25)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - 2. Multi-Level Sort Stack Popover

private struct MultiSortEditorPopover: View {
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase
    let availableFields: [FilterFieldTarget]
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L10n.t("多级排序", "Multi-Level Sort"), systemImage: "arrow.up.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !config.sortRules.isEmpty {
                    Button(L10n.t("清除", "Clear")) {
                        controller.clearSorts(databaseId: database.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme))
                    .workspacePointingHand()
                }
            }

            if config.sortRules.isEmpty {
                Text(L10n.t("当前为手动排序。添加一个或多个排序层级以自动排列记录。", "Sorted manually. Add one or more sort levels to order records automatically."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(Array(config.sortRules.enumerated()), id: \.element.id) { idx, sortRule in
                    HStack(spacing: 6) {
                        Text("\(idx + 1).")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 18)

                        Menu {
                            ForEach(availableFields) { field in
                                Button(field.localizedDisplayName(in: database, config: config)) {
                                    var updated = sortRule
                                    updated.field = field
                                    controller.updateSortRule(databaseId: database.id, rule: updated)
                                }
                            }
                        } label: {
                            HStack {
                                Text(sortRule.field.localizedDisplayName(in: database, config: config))
                                    .font(.system(size: 12, weight: .medium))
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9))
                            }
                            .padding(.horizontal, 8)
                            .frame(width: 150, height: 26)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .menuStyle(.borderlessButton)

                        Picker("", selection: Binding(
                            get: { sortRule.ascending },
                            set: { asc in
                                var updated = sortRule
                                updated.ascending = asc
                                controller.updateSortRule(databaseId: database.id, rule: updated)
                            }
                        )) {
                            Text(L10n.t("升序 ↑", "Asc ↑")).tag(true)
                            Text(L10n.t("降序 ↓", "Desc ↓")).tag(false)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 118)

                        Button {
                            controller.moveSortRule(databaseId: database.id, at: idx, delta: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .disabled(idx == 0)

                        Button {
                            controller.moveSortRule(databaseId: database.id, at: idx, delta: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .disabled(idx == config.sortRules.count - 1)

                        Button {
                            controller.removeSortRule(databaseId: database.id, ruleId: sortRule.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            Menu {
                ForEach(availableFields) { field in
                    Button {
                        controller.addSortRule(databaseId: database.id, field: field, ascending: true)
                    } label: {
                        Label(field.localizedDisplayName(in: database, config: config), systemImage: field.iconName(in: database))
                    }
                }
            } label: {
                Label(L10n.t("添加排序层级", "Add Sort Level"), systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
            .menuStyle(.borderlessButton)
        }
        .padding(14)
        .frame(width: 390)
        .background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}

// MARK: - 3. Group By Popover

private struct GroupByEditorPopover: View {
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    private var candidateGroupFields: [GroupByField] {
        var fields: [GroupByField] = [
            .none,
            .status,
            .priority,
            .isCompleted,
            .dueDate(.relative),
            .dueDate(.month),
            .tags
        ]
        for prop in database.properties {
            fields.append(.property(prop.id))
        }
        return fields
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.t("记录分组方式", "Group Records By"), systemImage: "rectangle.3.group")
                .font(.system(size: 13, weight: .semibold))

            VStack(alignment: .leading, spacing: 3) {
                ForEach(candidateGroupFields) { field in
                    let isSelected = (config.groupBy.field == field)
                    Button {
                        controller.setGroupByField(databaseId: database.id, field: field)
                    } label: {
                        HStack {
                            Text(field.localizedDisplayName(in: database))
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(accentColor)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? accentColor.opacity(0.12) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                }
            }

            if config.groupBy.field.isEnabled {
                Divider()
                Toggle(isOn: Binding(
                    get: { config.groupBy.hideEmptyGroups },
                    set: { hide in
                        controller.updateConfig(for: database.id) { $0.groupBy.hideEmptyGroups = hide }
                    }
                )) {
                    Text(L10n.t("隐藏空分组", "Hide empty groups"))
                        .font(.system(size: 12))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Toggle(isOn: Binding(
                    get: { config.groupBy.ascending },
                    set: { asc in
                        controller.updateConfig(for: database.id) { $0.groupBy.ascending = asc }
                    }
                )) {
                    Text(L10n.t("按分组升序排列", "Ascending group order"))
                        .font(.system(size: 12))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 265)
        .background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}

// MARK: - 4. Formula, Relation, Rollup & Custom Property Schema Popover

private struct AdvancedPropertiesManagerPopover: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var selectedSection: Int = 0 // 0: Formulas, 1: Relations & Rollups, 2: Columns
    @State private var formulaName: String = ""
    @State private var formulaExpr: String = ""
    @State private var formulaFormatKind: Int = 0 // 0 auto, 1 percent, 2 bar, 3 currency

    @State private var relationName: String = ""
    @State private var relationTargetDbId: UUID? = nil

    @State private var rollupName: String = ""
    @State private var rollupRelationId: UUID? = nil
    @State private var rollupSummaryFn: DatabaseSummaryFunction = .checkedPercent

    @State private var newPropName: String = ""
    @State private var newPropType: PropertyType = .select
    @State private var newPropOptionsCSV: String = L10n.t("高, 中, 低", "High, Medium, Low")

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    private var samplePreviewText: String {
        guard !formulaExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return L10n.t(
                "输入公式表达式，支持 prop(\"Title\")、if()、round()、dateBetween() 等…",
                "Enter an expression using prop(\"Title\"), if(), round(), dateBetween()…"
            )
        }
        let sampleItem = controller.queriedItems(for: database).first ?? WorkspaceItem(
            databaseId: database.id,
            title: L10n.t("示例任务", "Sample Task"),
            columnId: database.sortedColumns.first?.id ?? UUID(),
            priority: .high
        )
        let val = DatabaseFormulaEvaluator.evaluate(
            expression: formulaExpr,
            item: sampleItem,
            database: database,
            config: config,
            allItemsByDatabase: controller.allItemsByDatabase
        )
        let formatted = val.formatted(using: resolvedFormulaFormat)
        return L10n.t(
            "预览「\(sampleItem.title)」：\(formatted)",
            "Preview on \"\(sampleItem.title)\": \(formatted)"
        )
    }

    private var resolvedFormulaFormat: FormulaResultFormat {
        switch formulaFormatKind {
        case 1: return .percent
        case 2: return .progressBar
        case 3: return .currency(symbol: "$")
        default: return .automatic
        }
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $selectedSection) {
                Text(L10n.t("公式 (\(config.formulas.count))", "Formulas (\(config.formulas.count))")).tag(0)
                Text(L10n.t("关联 (\(config.relations.count + config.rollups.count))", "Relations (\(config.relations.count + config.rollups.count))")).tag(1)
                Text(L10n.t("属性列 (\(database.properties.count))", "Columns (\(database.properties.count))")).tag(2)
            }
            .pickerStyle(.segmented)

            if selectedSection == 0 {
                formulasPanel
            } else if selectedSection == 1 {
                relationsAndRollupsPanel
            } else {
                standardColumnsPanel
            }
        }
        .padding(14)
        .frame(width: 440)
        .background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }

    private var formulasPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !config.formulas.isEmpty {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(config.formulas) { f in
                            HStack {
                                Image(systemName: "function")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(accentColor)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(f.expression)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Toggle(L10n.t("卡片", "Card"), isOn: Binding(
                                    get: { f.isVisibleInCard },
                                    set: { vis in
                                        var copy = f
                                        copy.isVisibleInCard = vis
                                        controller.updateFormula(databaseId: database.id, formula: copy)
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11))

                                Button {
                                    controller.deleteFormula(databaseId: database.id, formulaId: f.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(7)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 130)
            }

            Divider()
            Text(L10n.t("新建公式列", "New Formula Column"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField(L10n.t("列名称（如 评分）", "Column Name (e.g. Score)"), text: $formulaName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Picker("", selection: $formulaFormatKind) {
                    Text(FormulaResultFormat.automatic.localizedDisplayName).tag(0)
                    Text(FormulaResultFormat.percent.localizedDisplayName).tag(1)
                    Text(FormulaResultFormat.progressBar.localizedDisplayName).tag(2)
                    Text(FormulaResultFormat.currency(symbol: "$").localizedDisplayName).tag(3)
                }
                .frame(width: 125)
            }

            TextField(L10n.t("例如：if(prop(\"Completed\"), 100, prop(\"Priority\") * 25)", "e.g. if(prop(\"Completed\"), 100, prop(\"Priority\") * 25)"), text: $formulaExpr)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))

            HStack(spacing: 6) {
                Text(L10n.t("预设：", "Presets:"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                formulaPresetChip(L10n.t("进度 %", "Progress %"), expr: "if(prop(\"Completed\"), 100, prop(\"Priority\") * 25)", fmt: 2)
                formulaPresetChip(L10n.t("剩余天数", "Days Left"), expr: "dateBetween(prop(\"Due Date\"), today(), \"days\")", fmt: 0)
                formulaPresetChip(L10n.t("徽章", "Badge"), expr: "concat(prop(\"Status\"), \" · \", prop(\"Title\"))", fmt: 0)
            }

            Text(samplePreviewText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack {
                Spacer()
                let canAddFormula = !formulaExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    guard canAddFormula else { return }
                    controller.addFormula(
                        databaseId: database.id,
                        name: formulaName.isEmpty ? L10n.t("公式", "Formula") : formulaName,
                        expression: formulaExpr,
                        format: resolvedFormulaFormat,
                        isVisibleInCard: true
                    )
                    formulaName = ""
                    formulaExpr = ""
                } label: {
                    Text(L10n.t("添加公式", "Add Formula"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(canAddFormula ? Color.white : Color.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            canAddFormula ? accentColor : WorkspaceDesignTokens.subtleFill(colorScheme),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                .aexusPointingHand(canAddFormula)
                .disabled(!canAddFormula)
            }
        }
    }

    private func formulaPresetChip(_ label: String, expr: String, fmt: Int) -> some View {
        Button {
            if formulaName.isEmpty { formulaName = label }
            formulaExpr = expr
            formulaFormatKind = fmt
        } label: {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(accentColor.opacity(0.12), in: Capsule())
                .foregroundStyle(accentColor)
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
    }

    private var relationsAndRollupsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(config.relations) { rel in
                let targetTitle = store.databases.first(where: { $0.id == rel.targetDatabaseId })?.title ?? L10n.t("数据库", "Database")
                HStack {
                    Image(systemName: "arrow.up.right.square")
                        .foregroundStyle(accentColor)
                    Text("\(rel.name) → \(targetTitle)")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button {
                        controller.deleteRelation(databaseId: database.id, relationId: rel.id)
                    } label: {
                        Image(systemName: "trash").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                }
            }
            ForEach(config.rollups) { roll in
                HStack {
                    Image(systemName: "magnifyingglass.circle")
                        .foregroundStyle(.purple)
                    Text("\(roll.name) (\(roll.aggregation.localizedDisplayName))")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button {
                        controller.deleteRollup(databaseId: database.id, rollupId: roll.id)
                    } label: {
                        Image(systemName: "trash").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()
            Text(L10n.t("添加跨库关联", "Add Cross-Database Relation"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField(L10n.t("关联名称", "Relation Name"), text: $relationName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Picker(L10n.t("目标", "Target"), selection: Binding(
                    get: { relationTargetDbId ?? database.id },
                    set: { relationTargetDbId = $0 }
                )) {
                    ForEach(store.databases) { db in
                        Text(db.title).tag(db.id)
                    }
                }
                .labelsHidden()
                .frame(width: 145)

                Button {
                    let targetId = relationTargetDbId ?? database.id
                    let spec = RelationPropertySpec(
                        name: relationName.isEmpty ? L10n.t("关联项目", "Related Items") : relationName,
                        targetDatabaseId: targetId,
                        isVisibleInTable: true,
                        isVisibleInCard: true
                    )
                    controller.addRelation(databaseId: database.id, spec: spec)
                    relationName = ""
                } label: {
                    Text(L10n.t("添加", "Add"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                .aexusPointingHand()
            }

            if !config.relations.isEmpty {
                Divider()
                Text(L10n.t("基于关联添加汇总列", "Add Rollup Over Relation"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    TextField(L10n.t("汇总名称", "Rollup Name"), text: $rollupName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    Picker("", selection: $rollupSummaryFn) {
                        Text(DatabaseSummaryFunction.countAll.localizedDisplayName).tag(DatabaseSummaryFunction.countAll)
                        Text(DatabaseSummaryFunction.checkedPercent.localizedDisplayName).tag(DatabaseSummaryFunction.checkedPercent)
                        Text(DatabaseSummaryFunction.checkedCount.localizedDisplayName).tag(DatabaseSummaryFunction.checkedCount)
                    }
                    .labelsHidden()
                    .frame(width: 120)

                    Button {
                        guard let relId = rollupRelationId ?? config.relations.first?.id else { return }
                        let spec = RollupPropertySpec(
                            name: rollupName.isEmpty ? L10n.t("汇总", "Rollup") : rollupName,
                            relationPropertyId: relId,
                            targetField: .isCompleted,
                            aggregation: rollupSummaryFn,
                            isVisibleInTable: true,
                            isVisibleInCard: true
                        )
                        controller.addRollup(databaseId: database.id, spec: spec)
                        rollupName = ""
                    } label: {
                        Text(L10n.t("添加", "Add"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4.5)
                            .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                    .aexusPointingHand()
                }
            }
        }
    }

    private var standardColumnsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !database.properties.isEmpty {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(database.properties) { prop in
                            HStack {
                                Image(systemName: prop.type.iconName)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Text(prop.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                Spacer()
                                Toggle(L10n.t("表格", "Table"), isOn: Binding(
                                    get: { prop.isVisibleInTable },
                                    set: { v in
                                        var copy = prop; copy.isVisibleInTable = v
                                        store.updateProperty(databaseId: database.id, property: copy)
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11))

                                Toggle(L10n.t("卡片", "Card"), isOn: Binding(
                                    get: { prop.isVisibleInCard },
                                    set: { v in
                                        var copy = prop; copy.isVisibleInCard = v
                                        store.updateProperty(databaseId: database.id, property: copy)
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11))

                                Button {
                                    store.deleteProperty(databaseId: database.id, propertyId: prop.id)
                                } label: {
                                    Image(systemName: "trash").font(.system(size: 11))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(maxHeight: 140)
            }

            Divider()
            Text(L10n.t("添加类型化属性列", "Add Typed Property Column"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField(L10n.t("属性名称", "Property Name"), text: $newPropName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Picker("", selection: $newPropType) {
                    ForEach(PropertyType.allCases) { t in
                        Text(t.localizedDisplayName).tag(t)
                    }
                }
                .labelsHidden()
                .frame(width: 120)

                Button {
                    let palette = ["#007AFF", "#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#00C7BE"]
                    let opts: [PropertyOption] = (newPropType == .select || newPropType == .multiSelect)
                        ? newPropOptionsCSV
                            .split(whereSeparator: { $0 == "," || $0 == "，" })
                            .enumerated()
                            .compactMap { idx, sub in
                                let label = sub.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !label.isEmpty else { return nil }
                                return PropertyOption(label: label, colorHex: palette[idx % palette.count])
                            }
                        : []
                    store.addProperty(
                        databaseId: database.id,
                        name: newPropName.isEmpty ? newPropType.localizedDisplayName : newPropName,
                        type: newPropType,
                        options: opts
                    )
                    newPropName = ""
                } label: {
                    Text(L10n.t("添加", "Add"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                .aexusPointingHand()
            }

            if newPropType == .select || newPropType == .multiSelect {
                TextField(L10n.t("逗号分隔选项（如 P0, P1, P2）", "Comma-separated options (e.g. P0, P1, P2)"), text: $newPropOptionsCSV)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
            }
        }
    }
}

// MARK: - 5. Column Summary Popover

private struct SummaryConfigPopover: View {
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase
    let availableFields: [FilterFieldTarget]
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 8) {
            Label(L10n.t("列底统计汇总", "Column Footer Summaries"), systemImage: "sum")
                .font(.system(size: 13, weight: .semibold))

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(availableFields.prefix(12)) { field in
                        let currentFn = config.summaryFunction(for: field)
                        HStack {
                            Label(field.localizedDisplayName(in: database, config: config), systemImage: field.iconName(in: database))
                                .font(.system(size: 12))
                                .lineLimit(1)
                            Spacer()
                            Menu {
                                ForEach(DatabaseSummaryFunction.allCases) { fn in
                                    Button(fn.localizedDisplayName) {
                                        controller.updateConfig(for: database.id) { cfg in
                                            cfg.setSummaryFunction(fn, for: field)
                                        }
                                    }
                                }
                            } label: {
                                Text(currentFn == .none ? L10n.t("无", "None") : currentFn.localizedDisplayName)
                                    .font(.system(size: 11.5, weight: currentFn == .none ? .regular : .semibold))
                                    .foregroundStyle(currentFn == .none ? Color.secondary : accentColor)
                                    .padding(.horizontal, 8)
                                    .frame(height: 23)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .menuStyle(.borderlessButton)
                        }
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(14)
        .frame(width: 310)
        .background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}

// MARK: - 6. Row Templates Popover

private struct RowTemplatesPopover: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var controller: DatabaseV2Controller
    let database: WorkspaceDatabase
    let accentColor: Color
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var newTemplateName: String = ""
    @State private var newTemplatePrefix: String = ""
    @State private var newTemplateSubtasks: String = L10n.t("调研, 起草, 验证", "Research, Draft, Verify")

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.t("从模板新建记录", "New Record from Template"), systemImage: "sparkles")
                .font(.system(size: 13, weight: .semibold))

            ForEach(config.templates) { tpl in
                let subtaskCount = tpl.defaultSubtasks.count
                let subtasksLabel = L10n.t(
                    "\(subtaskCount) 个子任务",
                    subtaskCount == 1 ? "1 subtask" : "\(subtaskCount) subtasks"
                )
                HStack(spacing: 8) {
                    Button {
                        _ = controller.instantiateTemplate(tpl, in: database)
                        onDismiss()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: tpl.icon)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Color(wsHex: tpl.colorHex))
                                .frame(width: 24, height: 24)
                                .background(Color(wsHex: tpl.colorHex).opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(tpl.localizedDisplayName)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                Text("\(subtasksLabel) · \(tpl.defaultPriority.localizedDisplayName)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(L10n.t("创建", "Create"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accentColor)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()

                    Button {
                        controller.deleteTemplate(databaseId: database.id, templateId: tpl.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()
            Text(L10n.t("保存自定义行模板", "Save Custom Row Template"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField(L10n.t("模板名称", "Template Name"), text: $newTemplateName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                TextField(L10n.t("标题前缀", "Title Prefix"), text: $newTemplatePrefix)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
            HStack(spacing: 6) {
                TextField(L10n.t("子任务（逗号分隔）", "Subtasks (comma-separated)"), text: $newTemplateSubtasks)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                let canSaveTpl = !newTemplateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    let trimmed = newTemplateName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let subs = newTemplateSubtasks
                        .split(whereSeparator: { $0 == "," || $0 == "，" })
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    let tpl = DatabaseRowTemplate(
                        name: trimmed,
                        icon: "doc.badge.plus",
                        colorHex: database.colorHex,
                        defaultTitle: newTemplatePrefix.isEmpty ? "\(trimmed): " : newTemplatePrefix,
                        defaultPriority: .medium,
                        defaultSubtasks: subs,
                        dueDateOffsetDays: 3,
                        defaultDurationDays: 3
                    )
                    controller.saveTemplate(databaseId: database.id, template: tpl)
                    newTemplateName = ""
                    newTemplatePrefix = ""
                } label: {
                    Text(L10n.t("保存", "Save"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(canSaveTpl ? Color.white : Color.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background(
                            canSaveTpl ? accentColor : WorkspaceDesignTokens.subtleFill(colorScheme),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                .aexusPointingHand(canSaveTpl)
                .disabled(!canSaveTpl)
            }
        }
        .padding(14)
        .frame(width: 350)
        .background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}
