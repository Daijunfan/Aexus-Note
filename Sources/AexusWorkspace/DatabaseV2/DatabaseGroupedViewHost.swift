import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

/// Hosts V2 Enhanced Table (Formula, Relation, Rollup & Sticky Summary Footer), Grouped List, and Grouped Gallery views.
public struct DatabaseGroupedViewHost: View {
    public enum HostedLayout { case table, list, gallery }

    @ObservedObject public var store: WorkspaceStore
    @ObservedObject public var controller: DatabaseV2Controller
    public let database: WorkspaceDatabase, layout: HostedLayout, compact: Bool, accentColor: Color
    private let queriedItems: [WorkspaceItem]?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @State private var newRowTitleByGroupKey: [String: String] = [:]
    @State private var ungroupedNewRowTitle = ""
    @State private var hoveredItemId: UUID? = nil
    @FocusState private var focusedTableItemId: UUID?
    private let doneColWidth: CGFloat = 38, statusColWidth: CGFloat = 128, priorityColWidth: CGFloat = 100
    private let dueDateColWidth: CGFloat = 124, customColWidth: CGFloat = 148, formulaColWidth: CGFloat = 152, separatorWidth: CGFloat = 0.5
    private var titleColWidth: CGFloat { compact ? 205 : 258 }
    public init(store: WorkspaceStore, controller: DatabaseV2Controller, database: WorkspaceDatabase, layout: HostedLayout, compact: Bool = false, accentColor: Color = Color(wsHex: "#007AFF"), queriedItems: [WorkspaceItem]? = nil) {
        self.store = store; self.controller = controller; self.database = database; self.layout = layout; self.compact = compact; self.accentColor = accentColor; self.queriedItems = queriedItems
    }

    private var liveDatabase: WorkspaceDatabase { store.databases.first { $0.id == database.id } ?? database }
    private var config: DatabaseAdvancedConfig { controller.config(for: liveDatabase) }
    private var visibleProperties: [DatabasePropertySchema] { liveDatabase.properties.filter(\.isVisibleInTable) }
    private var visibleFormulas: [FormulaPropertySpec] { config.formulas.filter(\.isVisibleInTable) }
    private var visibleRelations: [RelationPropertySpec] { config.relations.filter(\.isVisibleInTable) }
    private var visibleRollups: [RollupPropertySpec] { config.rollups.filter(\.isVisibleInTable) }
    private var groupedItems: [DatabaseItemGroup] {
        DatabaseV2QueryEngine.groupItems(queriedItems ?? controller.queriedItems(for: liveDatabase), spec: config.groupBy, database: liveDatabase)
    }
    private var totalTableWidth: CGFloat {
        let extra = visibleFormulas.count + visibleRelations.count + visibleRollups.count
        return doneColWidth + titleColWidth + statusColWidth + priorityColWidth + dueDateColWidth
            + CGFloat(visibleProperties.count) * customColWidth + CGFloat(extra) * formulaColWidth
            + CGFloat(5 + visibleProperties.count + extra) * separatorWidth
    }

    public var body: some View {
        switch layout { case .table: enhancedTableView; case .list: groupedListView; case .gallery: groupedGalleryView }
    }

    // MARK: - 1. V2 Enhanced Spreadsheet Table

    private var enhancedTableView: some View {
        let allQueried = queriedItems ?? controller.queriedItems(for: liveDatabase)
        let isGrouped = config.groupBy.field.isEnabled
        let groups = isGrouped ? DatabaseV2QueryEngine.groupItems(allQueried, spec: config.groupBy, database: liveDatabase) : []
        return GeometryReader { viewport in
            let extraWidth = max(0, viewport.size.width - totalTableWidth)
            let resolvedTitleWidth = titleColWidth + extraWidth
            let resolvedTableWidth = totalTableWidth + extraWidth
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    tableHeaderRow(titleWidth: resolvedTitleWidth)
                    Divider()
                    if isGrouped {
                        ForEach(groups) { group in
                            Section {
                                if !group.isCollapsed {
                                    ForEach(group.items) { item in v2TableRow(for: item, titleWidth: resolvedTitleWidth); Divider().opacity(0.55) }
                                    groupQuickAddRow(group: group); Divider()
                                }
                            } header: { groupSectionHeader(group: group, fullWidth: resolvedTableWidth) }
                        }
                    } else {
                        if allQueried.isEmpty {
                            Text(L10n.t("暂无匹配的数据库记录。可在下方新建记录或调整筛选条件。", "No matching database records. Add a record below or adjust active filters."))
                                .font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.vertical, 22)
                        } else {
                            ForEach(allQueried) { item in v2TableRow(for: item, titleWidth: resolvedTitleWidth); Divider().opacity(0.55) }
                        }
                        ungroupedTableCreatorRow
                    }
                    Divider()
                    stickySummaryFooterRow(items: allQueried, titleWidth: resolvedTitleWidth)
                }
                .frame(width: resolvedTableWidth, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: viewport.size.width, minHeight: viewport.size.height, alignment: .topLeading)
            }
        }.background(WorkspaceDesignTokens.canvasBackground(colorScheme))
    }

    private func tableHeaderRow(titleWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Image(systemName: "checkmark.circle").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: doneColWidth, height: 32); vDivider
            columnHeader(L10n.t("标题", "Title"), icon: "text.alignleft", field: .title, width: titleWidth); vDivider
            columnHeader(L10n.t("状态", "Status"), icon: "circle.dashed", field: .status, width: statusColWidth); vDivider
            columnHeader(L10n.t("优先级", "Priority"), icon: "exclamationmark.circle", field: .priority, width: priorityColWidth); vDivider
            columnHeader(L10n.t("截止日期", "Due Date"), icon: "calendar", field: .dueDate, width: dueDateColWidth); vDivider
            ForEach(visibleProperties) { p in columnHeader(p.name, icon: p.type.iconName, field: .property(p.id), width: customColWidth); vDivider }
            ForEach(visibleFormulas) { f in columnHeader(f.name, icon: "function", field: .formula(f.id), width: formulaColWidth, tint: accentColor); vDivider }
            ForEach(visibleRelations) { r in columnHeader(r.name, icon: "arrow.up.right.square", field: nil, width: formulaColWidth, tint: accentColor); vDivider }
            ForEach(visibleRollups) { r in columnHeader(r.name, icon: "magnifyingglass.circle", field: .rollup(r.id), width: formulaColWidth, tint: .purple); vDivider }
        }.background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    @ViewBuilder
    private func columnHeader(_ title: String, icon: String, field: FilterFieldTarget?, width: CGFloat, tint: Color? = nil) -> some View {
        let sort = field.flatMap { f in config.sortRules.first { $0.field == f } }
        let label = HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint ?? .secondary)
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.primary.opacity(0.86)).lineLimit(1)
            Spacer(minLength: 2)
            if let sort { Image(systemName: sort.ascending ? "arrow.up" : "arrow.down").font(.system(size: 9.5, weight: .bold)).foregroundStyle(accentColor) }
        }.padding(.horizontal, 9).frame(width: width, height: 32).contentShape(Rectangle())
        if let field {
            Button {
                controller.updateConfig(for: liveDatabase.id) { cfg in
                    if let idx = cfg.sortRules.firstIndex(where: { $0.field == field }) {
                        if cfg.sortRules[idx].ascending { cfg.sortRules[idx].ascending = false } else { cfg.sortRules.remove(at: idx) }
                    } else { cfg.sortRules.insert(SortRule(field: field, ascending: true), at: 0) }
                }
            } label: { label }.buttonStyle(.plain).workspacePointingHand()
        } else { label }
    }

    private func v2TableRow(for item: WorkspaceItem, titleWidth: CGFloat) -> some View {
        let stage = liveDatabase.columns.first { $0.id == item.columnId }
        let isFocused = focusedTableItemId == item.id
        let toggle = { store.toggleItemCompleted(id: item.id) }
        return HStack(spacing: 0) {
            Button { withAnimation(WorkspaceDesignTokens.checkboxSpring) { toggle() } } label: {
                Image(systemName: item.isCompleted ? "checkmark.square.fill" : "square").font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(item.isCompleted ? WorkspaceDesignTokens.adaptiveCompletedColor(colorScheme) : Color.secondary.opacity(0.7))
                    .frame(width: doneColWidth, height: 36)
            }.buttonStyle(.plain).workspacePointingHand()
            .accessibilityLabel(item.isCompleted ? L10n.t("将「\(item.title)」标记为未完成", "Mark \(item.title) incomplete") : L10n.t("将「\(item.title)」标记为已完成", "Mark \(item.title) complete"))
            vDivider

            HStack(spacing: 6) {
                if item.isFlagged { Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(.orange) }
                Button { store.inspectedItem = item } label: {
                    Text(item.title).font(.system(size: 13, weight: .medium)).strikethrough(item.isCompleted, color: .secondary)
                        .foregroundStyle(item.isCompleted ? .secondary : .primary).lineLimit(config.wrapTableCells ? 3 : 1).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).workspacePointingHand()
            }.padding(.horizontal, 9).frame(width: titleWidth).frame(minHeight: 36)
            vDivider

            WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 150, trigger: { _ in
                HStack(spacing: 5) {
                    Circle().fill(Color(wsHex: stage?.colorHex ?? "#8E8E93")).frame(width: 7, height: 7)
                    Text(stage?.localizedDisplayName ?? L10n.t("阶段", "Stage")).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                }
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(Color(wsHex: stage?.colorHex ?? "#8E8E93").opacity(0.13), in: Capsule())
                .frame(width: statusColWidth - 14, alignment: .leading)
                .padding(.horizontal, 7).frame(width: statusColWidth, height: 36)
                .contentShape(Rectangle())
            }, content: { dismiss in
                ForEach(liveDatabase.sortedColumns) { col in
                    WorkspaceDropdownRow(
                        title: col.localizedDisplayName,
                        dotColor: Color(wsHex: col.colorHex),
                        isSelected: col.id == item.columnId,
                        accentColor: accentColor
                    ) {
                        dismiss()
                        store.moveItemToColumn(itemId: item.id, columnId: col.id)
                    }
                }
            })
            vDivider

            WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 132, trigger: { _ in
                Text(item.priority == .none ? "—" : item.priority.localizedDisplayName)
                    .font(.system(size: 11.5, weight: item.priority == .none ? .regular : .semibold))
                    .foregroundStyle(priorityColor(item.priority))
                    .frame(width: priorityColWidth - 14, alignment: .leading)
                    .padding(.horizontal, 7).frame(width: priorityColWidth, height: 36)
                    .contentShape(Rectangle())
            }, content: { dismiss in
                ForEach(TaskPriority.allCases, id: \.rawValue) { p in
                    WorkspaceDropdownRow(
                        title: p.localizedDisplayName,
                        dotColor: p == .none ? nil : priorityColor(p),
                        isSelected: p == item.priority,
                        accentColor: accentColor
                    ) {
                        dismiss()
                        var c = item; c.priority = p; store.saveItem(c)
                    }
                }
            })
            vDivider

            HStack {
                if let due = item.dueDate {
                    Text(WorkspaceDateFormatting.formattedDueDate(due, hasTime: item.hasTime)).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(item.isOverdue() ? WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme) : .secondary)
                } else { Text("—").font(.system(size: 11.5)).foregroundStyle(.tertiary) }
                Spacer(minLength: 0)
            }.padding(.horizontal, 9).frame(width: dueDateColWidth, height: 36).contentShape(Rectangle()).workspacePointingHand().onTapGesture { store.inspectedItem = item }
            vDivider

            ForEach(visibleProperties) { p in customPropertyCell(item: item, schema: p).frame(width: customColWidth, height: 36); vDivider }
            ForEach(visibleFormulas) { f in formulaCell(item: item, formula: f).frame(width: formulaColWidth, height: 36); vDivider }
            ForEach(visibleRelations) { r in relationCell(item: item, relation: r).frame(width: formulaColWidth, height: 36); vDivider }
            ForEach(visibleRollups) { r in rollupCell(item: item, rollup: r).frame(width: formulaColWidth, height: 36); vDivider }
        }
        .background(isFocused ? accentColor.opacity(0.12) : (hoveredItemId == item.id ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear))
        .onHover { h in if h { hoveredItemId = item.id } else if hoveredItemId == item.id { hoveredItemId = nil } }
        .accessibilityElement(children: .contain).accessibilityLabel(item.title)
        .accessibilityHint(L10n.t("按空格切换完成状态，按回车打开详情。", "Space changes completion. Return opens details."))
        .focusable().focused($focusedTableItemId, equals: item.id)
        .onKeyPress(keys: [.space, .return], phases: .down) { press in
            guard focusedTableItemId == item.id, press.modifiers.isEmpty else { return .ignored }
            if press.key == .space {
                focusedTableItemId = nil
                var tx = Transaction(); tx.disablesAnimations = true; withTransaction(tx, toggle)
                Task { @MainActor in await Task.yield(); if focusedTableItemId == nil { focusedTableItemId = item.id } }
            } else { store.inspectedItem = item }
            return .handled
        }
    }

    @ViewBuilder
    private func customPropertyCell(item: WorkspaceItem, schema: DatabasePropertySchema) -> some View {
        let val = item.propertyValues[schema.id]
        switch schema.type {
        case .checkbox:
            let checked = (val == .checkbox(true))
            Button { var c = item; c.propertyValues[schema.id] = .checkbox(!checked); store.saveItem(c) } label: {
                Image(systemName: checked ? "checkmark.square.fill" : "square").font(.system(size: 13))
                    .foregroundStyle(checked ? accentColor : .secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9)
            }.buttonStyle(.plain).workspacePointingHand()
        case .select:
            let opt: PropertyOption? = { if case .select(let id?) = val { return schema.options.first { $0.id == id } }; return nil }()
            Menu {
                Button(L10n.t("清除", "Clear")) { var c = item; c.propertyValues.removeValue(forKey: schema.id); store.saveItem(c) }
                Divider()
                ForEach(schema.options) { o in Button(o.label) { var c = item; c.propertyValues[schema.id] = .select(o.id); store.saveItem(c) } }
            } label: {
                if let opt {
                    Text(opt.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(wsHex: opt.colorHex))
                        .padding(.horizontal, 7).padding(.vertical, 2).background(Color(wsHex: opt.colorHex).opacity(0.14), in: Capsule())
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else { Text("—").font(.system(size: 11.5)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading) }
            }.menuStyle(.borderlessButton).padding(.horizontal, 8)
        case .url:
            let s = val?.localizedDisplayText(schema: schema) ?? ""
            HStack(spacing: 4) {
                Text(s.isEmpty ? "—" : s).font(.system(size: 11.5)).foregroundStyle(s.isEmpty ? Color.secondary.opacity(0.6) : accentColor).lineLimit(1)
                if !s.isEmpty, let url = URL(string: s.contains("://") ? s : "https://\(s)") {
                    Button { openURL(url) } label: { Image(systemName: "arrow.up.right.square").font(.system(size: 10.5)).foregroundStyle(accentColor) }.buttonStyle(.plain).workspacePointingHand()
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 9).contentShape(Rectangle()).workspacePointingHand().onTapGesture { store.inspectedItem = item }
        default:
            let text = val?.localizedDisplayText(schema: schema) ?? ""
            Text(text.isEmpty ? "—" : text).font(.system(size: 12)).foregroundStyle(text.isEmpty ? .tertiary : .primary).lineLimit(1)
                .padding(.horizontal, 9).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).workspacePointingHand().onTapGesture { store.inspectedItem = item }
        }
    }

    @ViewBuilder
    private func formulaCell(item: WorkspaceItem, formula: FormulaPropertySpec) -> some View {
        let ev = DatabaseFormulaEvaluator.evaluate(expression: formula.expression, item: item, database: liveDatabase, config: config, allItemsByDatabase: controller.allItemsByDatabase)
        if formula.format == .progressBar, let num = ev.numberValue {
            let pct = min(max(0, num <= 1.0 && num > 0 ? num * 100.0 : num), 100.0)
            HStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(WorkspaceDesignTokens.subtleFill(colorScheme))
                        Capsule().fill(accentColor).frame(width: geo.size.width * CGFloat(pct / 100.0))
                    }
                }.frame(height: 6)
                Text("\(Int(pct.rounded()))%").font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
            }.padding(.horizontal, 9)
        } else {
            let text = ev.formatted(using: formula.format)
            let isErr: Bool = { if case .error = ev { return true }; return false }()
            Text(text.isEmpty ? "—" : text).font(.system(size: 11.5, weight: .medium, design: ev.numberValue != nil ? .monospaced : .default))
                .foregroundStyle(isErr ? WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme) : .primary.opacity(0.88))
                .lineLimit(1).padding(.horizontal, 9).frame(maxWidth: .infinity, alignment: .leading).help(formula.expression)
        }
    }

    private func relationCell(item: WorkspaceItem, relation: RelationPropertySpec) -> some View {
        let linkedIds = Set(config.relatedItemIds(forItem: item.id, relationPropertyId: relation.id))
        let pool = controller.allItemsByDatabase[relation.targetDatabaseId] ?? []
        let titles = pool.filter { linkedIds.contains($0.id) }.map(\.title)
        return Menu {
            if pool.isEmpty { Text(L10n.t("目标数据库中暂无记录", "No items in target database")) }
            else {
                ForEach(pool) { cand in
                    Button { controller.toggleRelatedItem(databaseId: liveDatabase.id, itemId: item.id, relation: relation, targetItemId: cand.id) } label: {
                        Label(cand.title, systemImage: linkedIds.contains(cand.id) ? "checkmark.circle.fill" : "circle")
                    }
                }
            }
        } label: {
            if titles.isEmpty {
                Text(L10n.t("+ 关联", "+ Link")).font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "link").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(accentColor)
                    Text(titles.joined(separator: ", ")).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.menuStyle(.borderlessButton).padding(.horizontal, 8)
    }

    private func rollupCell(item: WorkspaceItem, rollup: RollupPropertySpec) -> some View {
        let sum = DatabaseV2QueryEngine.evaluateRollup(rollup, forItem: item, database: liveDatabase, config: config,
                                                       allDatabasesById: controller.allDatabasesById, allItemsByDatabase: controller.allItemsByDatabase)
        return Text(sum.formattedValue.isEmpty ? "—" : sum.formattedValue).font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary).padding(.horizontal, 9).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stickySummaryFooterRow(items: [WorkspaceItem], titleWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            summaryFooterCell(field: .isCompleted, defaultFn: .checkedPercent, items: items, width: doneColWidth); vDivider
            summaryFooterCell(field: .title, defaultFn: .countAll, items: items, width: titleWidth); vDivider
            summaryFooterCell(field: .status, defaultFn: .none, items: items, width: statusColWidth); vDivider
            summaryFooterCell(field: .priority, defaultFn: .none, items: items, width: priorityColWidth); vDivider
            summaryFooterCell(field: .dueDate, defaultFn: .countValues, items: items, width: dueDateColWidth); vDivider
            ForEach(visibleProperties) { p in summaryFooterCell(field: .property(p.id), defaultFn: p.type == .number ? .sum : .none, items: items, width: customColWidth); vDivider }
            ForEach(visibleFormulas) { f in summaryFooterCell(field: .formula(f.id), defaultFn: .average, items: items, width: formulaColWidth); vDivider }
            ForEach(visibleRelations) { r in summaryFooterCell(field: .relation(r.id), defaultFn: .countValues, items: items, width: formulaColWidth); vDivider }
            ForEach(visibleRollups) { r in summaryFooterCell(field: .rollup(r.id), defaultFn: .none, items: items, width: formulaColWidth); vDivider }
        }.background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private func summaryFooterCell(field: FilterFieldTarget, defaultFn: DatabaseSummaryFunction, items: [WorkspaceItem], width: CGFloat) -> some View {
        let fn = config.columnSummaries[field.storageKey] ?? defaultFn
        let comp = DatabaseV2QueryEngine.computeSummary(items: items, field: field, function: fn, database: liveDatabase, config: config,
                                                        allDatabasesById: controller.allDatabasesById, allItemsByDatabase: controller.allItemsByDatabase)
        let narrow = width == doneColWidth
        let label = fn == .none ? (narrow ? "—" : L10n.t("统计", "Calculate"))
            : (narrow ? comp.formattedValue : (L10n.isEnglish ? "\(fn.localizedShortLabel.uppercased()) \(comp.formattedValue)" : comp.localizedLabelAndValue))
        return WorkspacePopoverDropdown(
            arrowEdge: .top,
            minMenuWidth: 156,
            trigger: { _ in
                Text(label)
                    .font(.system(size: narrow ? 9 : 10.5, weight: fn == .none ? .regular : .semibold).monospacedDigit())
                    .foregroundStyle(fn == .none ? Color.secondary : Color.primary.opacity(0.85))
                    .lineLimit(1).minimumScaleFactor(0.70)
                    .padding(.horizontal, narrow ? 2 : 9)
                    .frame(width: width, height: 30, alignment: narrow ? .center : .leading)
                    .contentShape(Rectangle())
            },
            content: { dismiss in
                ForEach(DatabaseSummaryFunction.allCases) { cand in
                    WorkspaceDropdownRow(
                        title: cand.localizedDisplayName,
                        isSelected: cand == fn,
                        accentColor: accentColor
                    ) {
                        dismiss()
                        controller.updateConfig(for: liveDatabase.id) { $0.columnSummaries[field.storageKey] = cand }
                    }
                }
            }
        )
        .help(field.localizedDisplayName(in: liveDatabase, config: config))
    }

    // MARK: - 2. Grouped List & 3. Grouped Gallery

    private var groupedListView: some View {
        let groups = groupedItems, rowBg = WorkspaceDesignTokens.cardBackground(colorScheme)
        return ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { group in
                    Section {
                        if !group.isCollapsed {
                            ForEach(group.items) { item in groupedListRow(item: item).background(rowBg); Divider().opacity(0.5) }
                            groupQuickAddRow(group: group).background(rowBg).clipShape(.rect(bottomLeadingRadius: 10, bottomTrailingRadius: 10))
                        }
                    } header: {
                        groupSectionHeader(group: group, fullWidth: nil)
                            .clipShape(.rect(topLeadingRadius: 10, bottomLeadingRadius: group.isCollapsed ? 10 : 0, bottomTrailingRadius: group.isCollapsed ? 10 : 0, topTrailingRadius: 10))
                    } footer: { if group.id != groups.last?.id { Color.clear.frame(height: 12) } }
                }
            }.padding(compact ? 10 : 16)
        }.background(WorkspaceDesignTokens.canvasBackground(colorScheme))
    }

    private func groupedListRow(item: WorkspaceItem) -> some View {
        let stage = liveDatabase.columns.first { $0.id == item.columnId }
        return HStack(spacing: 10) {
            circleCompletionButton(item, size: 15)
            Button { store.inspectedItem = item } label: {
                Text(item.title).font(.system(size: 13.5, weight: .medium)).strikethrough(item.isCompleted, color: .secondary)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).workspacePointingHand()
            cardFormulaPills(for: item, fontSize: 11)
            if let stage { stageBadge(stage, fontSize: 11) }
            if let due = item.dueDate {
                Text(WorkspaceDateFormatting.formattedDueDate(due, hasTime: item.hasTime)).font(.system(size: 11.5))
                    .foregroundStyle(item.isOverdue() ? WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme) : .secondary)
            }
        }.padding(.horizontal, 12).frame(height: 38)
    }

    private var groupedGalleryView: some View {
        let cols = [GridItem(.adaptive(minimum: compact ? 205 : 245, maximum: 340), spacing: 12)]
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(groupedItems) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        groupSectionHeader(group: group, fullWidth: nil).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        if !group.isCollapsed { LazyVGrid(columns: cols, spacing: 12) { ForEach(group.items) { v2GalleryCard(item: $0) } } }
                    }
                }
            }.padding(compact ? 12 : 18)
        }.background(WorkspaceDesignTokens.canvasBackground(colorScheme))
    }

    private func v2GalleryCard(item: WorkspaceItem) -> some View {
        let stage = liveDatabase.columns.first { $0.id == item.columnId }
        let accentHex = item.coverColorHex ?? stage?.colorHex ?? liveDatabase.colorHex
        let hovered = hoveredItemId == item.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                circleCompletionButton(item, size: 14.5)
                Text(item.title).font(.system(size: 13.5, weight: .semibold)).strikethrough(item.isCompleted, color: .secondary)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !item.notes.isEmpty { Text(item.notes).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2) }
            HStack(spacing: 6) {
                if let stage { stageBadge(stage, fontSize: 10.5) }
                cardFormulaPills(for: item, fontSize: 10.5)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(WorkspaceDesignTokens.cardBackground(colorScheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .top) { UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10).fill(Color(wsHex: accentHex)).frame(height: 3) }
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hovered ? accentColor.opacity(0.45) : WorkspaceDesignTokens.border(colorScheme), lineWidth: hovered ? 1.15 : 0.75))
        .shadow(color: .black.opacity(hovered ? (colorScheme == .dark ? 0.28 : 0.08) : 0), radius: hovered ? 8 : 0, y: hovered ? 3 : 0)
        .scaleEffect(hovered ? 1.008 : 1.0).offset(y: hovered ? -1.5 : 0)
        .contentShape(Rectangle()).workspacePointingHand()
        .onHover { h in withAnimation(AexusMotion.microHover) { if h { hoveredItemId = item.id } else if hoveredItemId == item.id { hoveredItemId = nil } } }
        .onTapGesture { store.inspectedItem = item }
    }

    // MARK: - Shared Helpers

    private func circleCompletionButton(_ item: WorkspaceItem, size: CGFloat) -> some View {
        Button { withAnimation(WorkspaceDesignTokens.checkboxSpring) { store.toggleItemCompleted(id: item.id) } } label: {
            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle").font(.system(size: size, weight: .medium))
                .foregroundStyle(item.isCompleted ? WorkspaceDesignTokens.adaptiveCompletedColor(colorScheme) : Color.secondary.opacity(0.75))
        }.buttonStyle(.plain).workspacePointingHand()
    }

    private func stageBadge(_ stage: KanbanColumn, fontSize: CGFloat) -> some View {
        Text(stage.localizedDisplayName).font(.system(size: fontSize, weight: .semibold)).foregroundStyle(Color(wsHex: stage.colorHex))
            .padding(.horizontal, 6.5).padding(.vertical, 2).background(Color(wsHex: stage.colorHex).opacity(0.13), in: Capsule())
    }

    private func cardFormulaPills(for item: WorkspaceItem, fontSize: CGFloat) -> some View {
        ForEach(config.formulas.filter(\.isVisibleInCard).prefix(2)) { f in
            let txt = DatabaseFormulaEvaluator.evaluate(expression: f.expression, item: item, database: liveDatabase, config: config, allItemsByDatabase: controller.allItemsByDatabase).formatted(using: f.format)
            if !txt.isEmpty {
                Text("\(f.name): \(txt)").font(.system(size: fontSize, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(accentColor.opacity(0.11), in: Capsule()).foregroundStyle(accentColor)
            }
        }
    }

    private func groupSectionHeader(group: DatabaseItemGroup, fullWidth: CGFloat?) -> some View {
        let done = group.items.filter(\.isCompleted).count
        let pct = group.items.isEmpty ? 0 : Int((Double(done) / Double(group.items.count) * 100.0).rounded())
        return Button { withAnimation(WorkspaceDesignTokens.microSpring) { controller.toggleGroupCollapsed(databaseId: liveDatabase.id, groupKey: group.key) } } label: {
            HStack(spacing: 7) {
                Image(systemName: group.isCollapsed ? "chevron.right" : "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 12)
                Circle().fill(Color(wsHex: group.colorHex)).frame(width: 8, height: 8)
                Text(group.localizedTitle(in: liveDatabase)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.primary)
                Text("\(group.items.count)").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(Color(wsHex: group.colorHex))
                    .padding(.horizontal, 6.5).padding(.vertical, 1.5).background(Color(wsHex: group.colorHex).opacity(0.14), in: Capsule())
                if !group.items.isEmpty { Text(L10n.t("已完成 \(pct)%", "\(pct)% done")).font(.system(size: 11)).foregroundStyle(.tertiary) }
                Spacer()
            }.padding(.horizontal, 12).frame(width: fullWidth, height: 34, alignment: .leading).background(WorkspaceDesignTokens.columnBackground(colorScheme))
        }.buttonStyle(.plain).workspacePointingHand()
    }

    private func groupQuickAddRow(group: DatabaseItemGroup) -> some View {
        let binding = Binding(get: { newRowTitleByGroupKey[group.key] ?? "" }, set: { newRowTitleByGroupKey[group.key] = $0 })
        let title = group.localizedTitle(in: liveDatabase)
        return HStack(spacing: 7) {
            Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            TextField(L10n.t("在「\(title)」中新建…", "New in \(title)…"), text: binding).textFieldStyle(.plain).font(.system(size: 12.5)).onSubmit {
                if controller.createItemInGroup(title: binding.wrappedValue, group: group, database: liveDatabase) != nil { newRowTitleByGroupKey[group.key] = "" }
            }
            Spacer()
        }.padding(.horizontal, 12).frame(height: 32)
    }

    private var ungroupedTableCreatorRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accentColor)
            TextField(L10n.t("新建记录…", "New row…"), text: $ungroupedNewRowTitle).textFieldStyle(.plain).font(.system(size: 12.5)).onSubmit {
                let t = ungroupedNewRowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return }
                _ = store.createItem(inDatabase: liveDatabase.id, title: t); ungroupedNewRowTitle = ""
            }
            Spacer()
        }.padding(.horizontal, 12).frame(height: 34)
    }

    private var vDivider: some View { Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(width: separatorWidth) }

    private func priorityColor(_ priority: TaskPriority) -> Color {
        switch priority { case .high: return WorkspaceDesignTokens.overdueColor; case .medium: return .orange; case .low: return accentColor; case .none: return .secondary }
    }
}
