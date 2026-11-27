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

    @State private var showFilterPopover = false
    @State private var showSortPopover = false
    @State private var showGroupPopover = false
    @State private var showFormulaSchemaPopover = false
    @State private var showSummaryPopover = false
    @State private var showTemplatesPopover = false
    @State private var showExportPopover = false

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
                    label: activeFilters > 0 ? "Filter · \(activeFilters)" : "Filter",
                    isActive: activeFilters > 0 || showFilterPopover
                ) {
                    showFilterPopover = true
                }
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
                    label: activeSorts > 0 ? "Sort · \(activeSorts)" : "Sort",
                    isActive: activeSorts > 0 || showSortPopover
                ) {
                    showSortPopover = true
                }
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
                    label: isGrouped ? "Group: \(config.groupBy.field.displayName(in: database))" : "Group",
                    isActive: isGrouped || showGroupPopover
                ) {
                    showGroupPopover = true
                }
                .popover(isPresented: $showGroupPopover, arrowEdge: .bottom) {
                    GroupByEditorPopover(
                        controller: controller,
                        database: database,
                        accentColor: accentColor
                    )
                }

                // 5. Formulas, Relations & Rollups Pill
                pillTrigger(
                    icon: "function",
                    label: advPropCount > 0 ? "Fx & Relations · \(advPropCount)" : "Fx & Schema",
                    isActive: advPropCount > 0 || showFormulaSchemaPopover
                ) {
                    showFormulaSchemaPopover = true
                }
                .popover(isPresented: $showFormulaSchemaPopover, arrowEdge: .bottom) {
                    AdvancedPropertiesManagerPopover(
                        store: store,
                        controller: controller,
                        database: database,
                        accentColor: accentColor
                    )
                }

                if !compact {
                    // 6. Summary Pill
                    pillTrigger(
                        icon: "sum",
                        label: activeSummaries > 0 ? "Summary · \(activeSummaries)" : "Summary",
                        isActive: activeSummaries > 0 || showSummaryPopover
                    ) {
                        showSummaryPopover = true
                    }
                    .popover(isPresented: $showSummaryPopover, arrowEdge: .bottom) {
                        SummaryConfigPopover(
                            controller: controller,
                            database: database,
                            availableFields: availableFilterFields,
                            accentColor: accentColor
                        )
                    }
                }

                // 7. Templates Pill
                pillTrigger(
                    icon: "sparkles",
                    label: "Templates",
                    isActive: showTemplatesPopover
                ) {
                    showTemplatesPopover = true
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

                if !compact {
                    // 8. Export Pill
                    WorkspacePopoverDropdown(
                        isPresented: $showExportPopover,
                        arrowEdge: .bottom,
                        minMenuWidth: 210,
                        maxMenuWidth: 250
                    ) { isOpen in
                        pillLabelContent(
                            icon: "square.and.arrow.up",
                            label: "Export",
                            isActive: isOpen
                        )
                    } content: { dismiss in
                        WorkspaceDropdownSectionHeader(title: "Export View")
                        WorkspaceDropdownRow(
                            title: "Copy as Markdown Table",
                            systemImage: "doc.on.clipboard",
                            accentColor: accentColor
                        ) {
                            dismiss()
                            controller.copyMarkdownToClipboard(for: database)
                        }
                        WorkspaceDropdownRow(
                            title: "Export CSV (.csv)…",
                            systemImage: "tablecells",
                            accentColor: accentColor
                        ) {
                            dismiss()
                            controller.exportDatabaseFile(for: database, asCSV: true)
                        }
                        WorkspaceDropdownRow(
                            title: "Export Markdown (.md)…",
                            systemImage: "doc.text",
                            accentColor: accentColor
                        ) {
                            dismiss()
                            controller.exportDatabaseFile(for: database, asCSV: false)
                        }
                    }
                }

                if activeFilters > 0 || !(controller.searchQueryByDatabaseId[database.id] ?? "").isEmpty {
                    Button {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            controller.clearAllFilters(databaseId: database.id)
                        }
                    } label: {
                        Text("Reset")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme))
                            .padding(.horizontal, 7)
                            .frame(height: 25)
                    }
                    .buttonStyle(.plain)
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
            TextField("Search rows…", text: binding)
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
        .buttonStyle(.plain)
        .workspacePointingHand()
    }

    private func pillLabelContent(icon: String, label: String, isActive: Bool) -> some View {
        let activeTint = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        return HStack(spacing: 4.5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
            Text(label)
                .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                .lineLimit(1)
        }
        .foregroundStyle(isActive ? activeTint : .primary.opacity(0.82))
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(
                    isActive
                        ? activeTint.opacity(colorScheme == .dark ? 0.20 : 0.12)
                        : WorkspaceDesignTokens.subtleFill(colorScheme)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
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

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Compound Filters", systemImage: "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()

                Picker("", selection: Binding(
                    get: { config.filterGroup.conjunction },
                    set: { controller.setFilterConjunction(databaseId: database.id, conjunction: $0) }
                )) {
                    ForEach(FilterConjunction.allCases) { conj in
                        Text("Match \(conj.displayName)").tag(conj)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }

            Toggle(isOn: Binding(
                get: { controller.activeShowCompleted(for: database.id) },
                set: { controller.setShowCompleted($0, for: database.id) }
            )) {
                Text("Include completed items")
                    .font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider()

            if config.filterGroup.rules.isEmpty && config.filterGroup.subgroups.isEmpty {
                Text("No filter rules configured yet. Add rules or nested AND/OR groups to slice this view.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(config.filterGroup.rules.enumerated()), id: \.element.id) { idx, rule in
                            FilterRuleRowEditor(
                                prefixLabel: idx == 0 ? "Where" : config.filterGroup.conjunction.displayName,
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
                    Label("Add Filter Rule", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(accentColor)
                .workspacePointingHand()

                Button {
                    controller.addFilterSubgroup(databaseId: database.id)
                } label: {
                    Label("Add Filter Group", systemImage: "rectangle.stack.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .workspacePointingHand()

                Spacer()

                if !config.filterGroup.isEmpty {
                    Button("Clear All") {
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
                Text("\(config.filterGroup.conjunction.displayName.uppercased()) GROUP")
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
                        Text(c.displayName).tag(c)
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

                Button {
                    controller.removeFilterSubgroup(databaseId: database.id, subgroupId: subgroup.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
            }

            ForEach(Array(subgroup.rules.enumerated()), id: \.element.id) { rIdx, subRule in
                FilterRuleRowEditor(
                    prefixLabel: rIdx == 0 ? "Where" : subgroup.conjunction.displayName,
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

    var body: some View {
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
                        Label(field.displayName(in: database, config: config), systemImage: field.iconName(in: database))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(rule.field.displayName(in: database, config: config))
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
                    Button(op.displayName) {
                        var updated = rule
                        updated.op = op
                        onUpdate(updated)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(rule.op.displayName)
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
            Menu {
                ForEach(database.sortedColumns) { col in
                    Button(col.name) {
                        var copy = rule
                        copy.value = col.name
                        onUpdate(copy)
                    }
                }
            } label: {
                pillValueLabel(rule.value.isEmpty ? "Select status…" : rule.value)
            }
            .menuStyle(.borderlessButton)

        case .priority:
            Menu {
                ForEach(TaskPriority.allCases, id: \.rawValue) { p in
                    Button(p.displayName) {
                        var copy = rule
                        copy.value = p.displayName
                        onUpdate(copy)
                    }
                }
            } label: {
                pillValueLabel(rule.value.isEmpty ? "Select priority…" : rule.value)
            }
            .menuStyle(.borderlessButton)

        case .isCompleted, .isFlagged:
            Menu {
                Button("true") {
                    var copy = rule; copy.value = "true"; onUpdate(copy)
                }
                Button("false") {
                    var copy = rule; copy.value = "false"; onUpdate(copy)
                }
            } label: {
                pillValueLabel(rule.value.isEmpty ? "true / false" : rule.value)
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
                    pillValueLabel(rule.value.isEmpty ? "Choose option…" : rule.value)
                }
                .menuStyle(.borderlessButton)
            } else {
                freeTextOperandField
            }

        default:
            freeTextOperandField
        }
    }

    private var freeTextOperandField: some View {
        TextField(
            rule.field == .dueDate ? "YYYY-MM-DD or today" : "Value…",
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

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Multi-Level Sort", systemImage: "arrow.up.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !config.sortRules.isEmpty {
                    Button("Clear") {
                        controller.clearSorts(databaseId: database.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme))
                    .workspacePointingHand()
                }
            }

            if config.sortRules.isEmpty {
                Text("Sorted manually. Add one or more sort levels to order records automatically.")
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
                                Button(field.displayName(in: database, config: config)) {
                                    var updated = sortRule
                                    updated.field = field
                                    controller.updateSortRule(databaseId: database.id, rule: updated)
                                }
                            }
                        } label: {
                            HStack {
                                Text(sortRule.field.displayName(in: database, config: config))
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
                            Text("Asc ↑").tag(true)
                            Text("Desc ↓").tag(false)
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
                        Label(field.displayName(in: database, config: config), systemImage: field.iconName(in: database))
                    }
                }
            } label: {
                Label("Add Sort Level", systemImage: "plus")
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
        VStack(alignment: .leading, spacing: 10) {
            Label("Group Records By", systemImage: "rectangle.3.group")
                .font(.system(size: 13, weight: .semibold))

            VStack(alignment: .leading, spacing: 3) {
                ForEach(candidateGroupFields) { field in
                    let isSelected = (config.groupBy.field == field)
                    Button {
                        controller.setGroupByField(databaseId: database.id, field: field)
                    } label: {
                        HStack {
                            Text(field.displayName(in: database))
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
                    Text("Hide empty groups")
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
                    Text("Ascending group order")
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
    @State private var newPropOptionsCSV: String = "High, Medium, Low"

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    private var samplePreviewText: String {
        guard !formulaExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Enter an expression using prop(\"Title\"), if(), round(), dateBetween()…"
        }
        let sampleItem = controller.queriedItems(for: database).first ?? WorkspaceItem(
            databaseId: database.id,
            title: "Sample Task",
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
        return "Preview on \"\(sampleItem.title)\": \(val.formatted(using: resolvedFormulaFormat))"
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
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $selectedSection) {
                Text("Formulas (\(config.formulas.count))").tag(0)
                Text("Relations (\(config.relations.count + config.rollups.count))").tag(1)
                Text("Columns (\(database.properties.count))").tag(2)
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
                                Toggle("Card", isOn: Binding(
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
            Text("New Formula Column")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField("Column Name (e.g. Score)", text: $formulaName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Picker("", selection: $formulaFormatKind) {
                    Text("Auto").tag(0)
                    Text("Percent").tag(1)
                    Text("Progress Bar").tag(2)
                    Text("Currency $").tag(3)
                }
                .frame(width: 125)
            }

            TextField("e.g. if(prop(\"Completed\"), 100, prop(\"Priority\") * 25)", text: $formulaExpr)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))

            HStack(spacing: 6) {
                Text("Presets:")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                formulaPresetChip("Progress %", expr: "if(prop(\"Completed\"), 100, prop(\"Priority\") * 25)", fmt: 2)
                formulaPresetChip("Days Left", expr: "dateBetween(prop(\"Due Date\"), today(), \"days\")", fmt: 0)
                formulaPresetChip("Badge", expr: "concat(prop(\"Status\"), \" · \", prop(\"Title\"))", fmt: 0)
            }

            Text(samplePreviewText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack {
                Spacer()
                Button("Add Formula") {
                    guard !formulaExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    controller.addFormula(
                        databaseId: database.id,
                        name: formulaName.isEmpty ? "Formula" : formulaName,
                        expression: formulaExpr,
                        format: resolvedFormulaFormat,
                        isVisibleInCard: true
                    )
                    formulaName = ""
                    formulaExpr = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(formulaExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                let targetTitle = store.databases.first(where: { $0.id == rel.targetDatabaseId })?.title ?? "Database"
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
                    Text("\(roll.name) (\(roll.aggregation.displayName))")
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
            Text("Add Cross-Database Relation")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField("Relation Name", text: $relationName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Picker("Target", selection: Binding(
                    get: { relationTargetDbId ?? database.id },
                    set: { relationTargetDbId = $0 }
                )) {
                    ForEach(store.databases) { db in
                        Text(db.title).tag(db.id)
                    }
                }
                .labelsHidden()
                .frame(width: 145)

                Button("Add") {
                    let targetId = relationTargetDbId ?? database.id
                    let spec = RelationPropertySpec(
                        name: relationName.isEmpty ? "Related Items" : relationName,
                        targetDatabaseId: targetId,
                        isVisibleInTable: true,
                        isVisibleInCard: true
                    )
                    controller.addRelation(databaseId: database.id, spec: spec)
                    relationName = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if !config.relations.isEmpty {
                Divider()
                Text("Add Rollup Over Relation")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    TextField("Rollup Name", text: $rollupName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    Picker("", selection: $rollupSummaryFn) {
                        Text("Count all").tag(DatabaseSummaryFunction.countAll)
                        Text("Checked %").tag(DatabaseSummaryFunction.checkedPercent)
                        Text("Checked").tag(DatabaseSummaryFunction.checkedCount)
                    }
                    .labelsHidden()
                    .frame(width: 120)

                    Button("Add") {
                        guard let relId = rollupRelationId ?? config.relations.first?.id else { return }
                        let spec = RollupPropertySpec(
                            name: rollupName.isEmpty ? "Rollup" : rollupName,
                            relationPropertyId: relId,
                            targetField: .isCompleted,
                            aggregation: rollupSummaryFn,
                            isVisibleInTable: true,
                            isVisibleInCard: true
                        )
                        controller.addRollup(databaseId: database.id, spec: spec)
                        rollupName = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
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
                                Toggle("Table", isOn: Binding(
                                    get: { prop.isVisibleInTable },
                                    set: { v in
                                        var copy = prop; copy.isVisibleInTable = v
                                        store.updateProperty(databaseId: database.id, property: copy)
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11))

                                Toggle("Card", isOn: Binding(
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
            Text("Add Typed Property Column")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField("Property Name", text: $newPropName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Picker("", selection: $newPropType) {
                    ForEach(PropertyType.allCases) { t in
                        Text(t.displayName).tag(t)
                    }
                }
                .labelsHidden()
                .frame(width: 120)

                Button("Add") {
                    let palette = ["#007AFF", "#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#00C7BE"]
                    let opts: [PropertyOption] = (newPropType == .select || newPropType == .multiSelect)
                        ? newPropOptionsCSV
                            .split(separator: ",")
                            .enumerated()
                            .compactMap { idx, sub in
                                let label = sub.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !label.isEmpty else { return nil }
                                return PropertyOption(label: label, colorHex: palette[idx % palette.count])
                            }
                        : []
                    store.addProperty(
                        databaseId: database.id,
                        name: newPropName.isEmpty ? newPropType.displayName : newPropName,
                        type: newPropType,
                        options: opts
                    )
                    newPropName = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if newPropType == .select || newPropType == .multiSelect {
                TextField("Comma-separated options (e.g. P0, P1, P2)", text: $newPropOptionsCSV)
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

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Column Footer Summaries", systemImage: "sum")
                .font(.system(size: 13, weight: .semibold))

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(availableFields.prefix(12)) { field in
                        let currentFn = config.summaryFunction(for: field)
                        HStack {
                            Label(field.displayName(in: database, config: config), systemImage: field.iconName(in: database))
                                .font(.system(size: 12))
                                .lineLimit(1)
                            Spacer()
                            Menu {
                                ForEach(DatabaseSummaryFunction.allCases) { fn in
                                    Button(fn.displayName) {
                                        controller.updateConfig(for: database.id) { cfg in
                                            cfg.setSummaryFunction(fn, for: field)
                                        }
                                    }
                                }
                            } label: {
                                Text(currentFn == .none ? "None" : currentFn.displayName)
                                    .font(.system(size: 11.5, weight: currentFn == .none ? .regular : .semibold))
                                    .foregroundStyle(currentFn == .none ? .secondary : accentColor)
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

    @State private var newTemplateName: String = ""
    @State private var newTemplatePrefix: String = ""
    @State private var newTemplateSubtasks: String = "Research, Draft, Verify"

    private var config: DatabaseAdvancedConfig {
        controller.config(for: database)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("New Record from Template", systemImage: "sparkles")
                .font(.system(size: 13, weight: .semibold))

            ForEach(config.templates) { tpl in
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
                                Text(tpl.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                Text("\(tpl.defaultSubtasks.count) subtasks · \(tpl.defaultPriority.displayName)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("Create")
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
            Text("Save Custom Row Template")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField("Template Name", text: $newTemplateName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                TextField("Title Prefix", text: $newTemplatePrefix)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
            HStack(spacing: 6) {
                TextField("Subtasks (comma-separated)", text: $newTemplateSubtasks)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                Button("Save") {
                    let trimmed = newTemplateName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let subs = newTemplateSubtasks
                        .split(separator: ",")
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
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newTemplateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 350)
        .background(WorkspaceDesignTokens.cardBackground(colorScheme))
    }
}
