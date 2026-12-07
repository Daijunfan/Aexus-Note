import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

/// Notion-style relational spreadsheet table over a `WorkspaceDatabase`.
public struct DatabaseTableView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @State private var showAddPropertyPopover = false
    @State private var newRowTitle = ""
    @State private var hoveredItemId: UUID?
    @State private var compactSortKey: WorkspaceSortKey = .manual
    @State private var compactSortAscending = true
    private let doneColWidth: CGFloat = 38, statusColWidth: CGFloat = 132, priorityColWidth: CGFloat = 104, dueDateColWidth: CGFloat = 132, customColWidth: CGFloat = 152
    private var titleColWidth: CGFloat { compact ? 210 : 270 }
    private var rowHeight: CGFloat { compact ? 34 : 38 }
    public init(store: WorkspaceStore, database: WorkspaceDatabase, compact: Bool = false, accentColor: Color) {
        self.store = store; self.database = database; self.compact = compact; self.accentColor = accentColor
    }
    private var liveDatabase: WorkspaceDatabase { store.databases.first { $0.id == database.id } ?? database }
    private var visibleProperties: [DatabasePropertySchema] { liveDatabase.properties.filter(\.isVisibleInTable) }
    private var activeSortKey: WorkspaceSortKey { compact ? compactSortKey : store.sortKey }
    private var activeSortAscending: Bool { compact ? compactSortAscending : store.sortAscending }
    private var displayedItems: [WorkspaceItem] {
        guard compact else { return store.items(forDatabase: liveDatabase.id, applyCurrentFilters: true) }
        return Self.sortCompactItems(store.items(forDatabase: liveDatabase.id, applyCurrentFilters: false), by: compactSortKey, ascending: compactSortAscending)
    }
    private var totalTableWidth: CGFloat { doneColWidth + titleColWidth + statusColWidth + priorityColWidth + dueDateColWidth + CGFloat(visibleProperties.count) * customColWidth + 118 }

    public var body: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                headerRow
                Divider()
                if displayedItems.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "tablecells").foregroundStyle(.secondary)
                        Text(L10n.t("当前筛选条件下暂无记录。", "No rows match the current filter.")).font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal, 16).padding(.vertical, 18)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(displayedItems) { item in tableRow(for: item); Divider().opacity(0.6) }
                    }
                }
                newRowCreator
            }.frame(minWidth: totalTableWidth, alignment: .leading)
        }
        .background(NotionSurfaceStyle.canvasBackground(colorScheme))
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Image(systemName: "checkmark.circle").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: doneColWidth, height: 32)
            cellDivider
            headerCell(L10n.t("标题", "Title"), icon: "text.alignleft", width: titleColWidth, sortKey: .title); cellDivider
            headerCell(L10n.t("状态", "Status"), icon: "circle.dashed", width: statusColWidth); cellDivider
            headerCell(L10n.t("优先级", "Priority"), icon: "exclamationmark.circle", width: priorityColWidth, sortKey: .priority); cellDivider
            headerCell(L10n.t("截止日期", "Due Date"), icon: "calendar", width: dueDateColWidth, sortKey: .dueDate); cellDivider
            ForEach(visibleProperties) { schema in
                headerCell(schema.name, icon: schema.type.iconName, width: customColWidth).contextMenu {
                    Button(schema.isVisibleInCard ? L10n.t("在卡片中隐藏", "Hide on Cards") : L10n.t("在卡片中显示", "Show on Cards")) {
                        var u = schema; u.isVisibleInCard.toggle(); store.updateProperty(databaseId: liveDatabase.id, property: u)
                    }
                    Button(L10n.t("在表格中隐藏", "Hide in Table")) {
                        var u = schema; u.isVisibleInTable = false; store.updateProperty(databaseId: liveDatabase.id, property: u)
                    }
                    Divider()
                    Button(L10n.t("删除属性", "Delete Property"), role: .destructive) { store.deleteProperty(databaseId: liveDatabase.id, propertyId: schema.id) }
                }
                cellDivider
            }
            Button { showAddPropertyPopover = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                    Text(L10n.t("属性", "Property")).font(.system(size: 11, weight: .semibold))
                }.foregroundStyle(accentColor).padding(.horizontal, 10).frame(height: 32)
            }
            .buttonStyle(.plain).workspacePointingHand()
            .popover(isPresented: $showAddPropertyPopover, arrowEdge: .bottom) {
                TableAddPropertyPopover(store: store, databaseId: liveDatabase.id, accentColor: accentColor) { showAddPropertyPopover = false }
            }
            Spacer(minLength: 0)
        }.background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    @ViewBuilder
    private func headerCell(_ title: String, icon: String, width: CGFloat, sortKey: WorkspaceSortKey? = nil) -> some View {
        let isActive = sortKey != nil && activeSortKey == sortKey
        let content = HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(isActive ? accentColor : .secondary).lineLimit(1)
            Spacer(minLength: 2)
            if isActive { Image(systemName: activeSortAscending ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(accentColor) }
        }.padding(.horizontal, 10).frame(width: width, height: 32, alignment: .leading).contentShape(Rectangle())
        if let sortKey { Button { toggleSort(sortKey) } label: { content }.buttonStyle(.plain).workspacePointingHand() } else { content }
    }

    private func tableRow(for item: WorkspaceItem) -> some View {
        let isHovered = hoveredItemId == item.id
        let column = liveDatabase.columns.first { $0.id == item.columnId }
        let stageTint = NotionSurfaceStyle.adaptiveColor(forHex: column?.colorHex ?? "#8E8E93", scheme: colorScheme)
        let stageOptions = liveDatabase.sortedColumns.map {
            WorkspaceSelectOption(value: Optional($0.id), title: $0.localizedDisplayName,
                                  dotColor: NotionSurfaceStyle.adaptiveColor(forHex: $0.colorHex, scheme: colorScheme))
        }
        return HStack(spacing: 0) {
            Button { store.toggleItemCompleted(id: item.id) } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle").font(.system(size: 15))
                    .foregroundStyle(item.isCompleted ? Color(wsHex: "#34C759") : .secondary)
                    .frame(width: doneColWidth, height: rowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).workspacePointingHand()
            cellDivider

            HStack(spacing: 6) {
                Button { store.openItemDetail(item) } label: {
                    HStack(spacing: 6) {
                        Text(item.title).font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(item.isCompleted ? .secondary : .primary).strikethrough(item.isCompleted).lineLimit(1)
                        if item.isFlagged { Image(systemName: "flag.fill").font(.system(size: 9)).foregroundStyle(Color(wsHex: "#FF9500")) }
                        if !item.subtasks.isEmpty {
                            Text("\(item.completedSubtaskCount)/\(item.subtasks.count)").font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
                        }
                        if item.linkedNoteId != nil { Image(systemName: "doc.text").font(.system(size: 9)).foregroundStyle(accentColor) }
                        Spacer(minLength: 2)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).workspacePointingHand()
                if isHovered {
                    Button { store.openItemDetail(item) } label: {
                        Text(L10n.t("打开", "OPEN")).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 2).background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 4))
                    }.buttonStyle(.plain).workspacePointingHand()
                }
            }.padding(.horizontal, 10).frame(width: titleColWidth, height: rowHeight, alignment: .leading)
            cellDivider

            WorkspaceSelectDropdown(
                selection: Binding(get: { item.columnId }, set: { if let id = $0 { store.moveItemToColumn(itemId: item.id, columnId: id) } }),
                options: stageOptions, style: .pill(height: 24), placeholder: L10n.t("未分配", "Unassigned"),
                tintColor: stageTint, accentColor: accentColor, minMenuWidth: 176, maxMenuWidth: 240
            ).padding(.horizontal, 8).frame(width: statusColWidth, height: rowHeight, alignment: .leading)
            cellDivider

            WorkspacePopoverDropdown(minMenuWidth: 168, maxMenuWidth: 210) { isOpen in
                HStack(spacing: 4) {
                    if item.priority == .none {
                        Text("—").font(.system(size: 12)).foregroundStyle(.tertiary)
                    } else {
                        Text(item.priority.badgeText).font(.system(size: 11, weight: .bold)).foregroundStyle(item.priority.swiftUIColor)
                        Text(item.priority.localizedDisplayName).font(.system(size: 11.5, weight: .medium)).foregroundStyle(item.priority.swiftUIColor)
                    }
                    Spacer(minLength: 2)
                    if isHovered || isOpen {
                        Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(isOpen ? accentColor : .secondary)
                            .rotationEffect(.degrees(isOpen ? 180 : 0)).animation(WorkspaceDesignTokens.microSpring, value: isOpen)
                    }
                }.padding(.horizontal, 10).frame(width: priorityColWidth, height: rowHeight, alignment: .leading).contentShape(Rectangle())
            } content: { dismiss in
                ForEach(TaskPriority.allCases, id: \.self) { level in
                    WorkspaceDropdownRow(
                        title: level.localizedDisplayName, dotColor: level == .none ? Color.secondary.opacity(0.45) : level.swiftUIColor,
                        trailingBadge: level == .none ? nil : level.badgeText, trailingBadgeColor: level == .none ? nil : level.swiftUIColor,
                        isSelected: item.priority == level, accentColor: accentColor
                    ) {
                        var u = store.allItems.first { $0.id == item.id } ?? item; u.priority = level; store.saveItem(u); dismiss()
                    }
                }
            }.frame(width: priorityColWidth, height: rowHeight, alignment: .leading)
            cellDivider

            TableDueDateCell(store: store, item: item, accentColor: accentColor).frame(width: dueDateColWidth, height: rowHeight, alignment: .leading)
            cellDivider

            ForEach(visibleProperties) { schema in
                TableCustomPropertyCell(store: store, databaseId: liveDatabase.id, item: item, schema: schema, accentColor: accentColor, openURL: openURL)
                    .frame(width: customColWidth, height: rowHeight, alignment: .leading)
                cellDivider
            }
            Spacer(minLength: 0)
        }
        .background(isHovered ? NotionSurfaceStyle.hoverFill(colorScheme) : .clear)
        .onHover { h in withAnimation(.easeOut(duration: 0.14)) { hoveredItemId = h ? item.id : (hoveredItemId == item.id ? nil : hoveredItemId) } }
        .contextMenu {
            Button(L10n.t("打开详情", "Open Details")) { store.openItemDetail(item) }
            Button(item.isCompleted ? L10n.t("标记为未完成", "Mark Incomplete") : L10n.t("标记为已完成", "Mark Completed")) { store.toggleItemCompleted(id: item.id) }
            Button(item.isFlagged ? L10n.t("取消标旗", "Remove Flag") : L10n.t("标旗项目", "Flag Item")) { var u = item; u.isFlagged.toggle(); store.saveItem(u) }
            if let noteId = item.linkedNoteId { Button(L10n.t("打开关联笔记", "Open Linked Note")) { store.onOpenLinkedNote?(noteId) } }
            Divider()
            Button(L10n.t("删除行", "Delete Row"), role: .destructive) { store.deleteItem(id: item.id) }
        }
    }

    private var newRowCreator: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(accentColor).frame(width: 22)
            TableCommitInput(text: $newRowTitle, placeholder: L10n.t("输入新行标题…（按回车添加）", "New row title… (press Return to add)"),
                             fontSize: 12.5, height: 19, onCancel: { newRowTitle = "" }, onSubmit: addNewRow)
            if !newRowTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(L10n.t("添加", "Add"), action: addNewRow)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 3).background(accentColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .buttonStyle(.plain).workspacePointingHand()
            }
        }.padding(.horizontal, 10).frame(height: 36).background(NotionSurfaceStyle.panelBackground(colorScheme).opacity(0.65))
    }

    private var cellDivider: some View { Rectangle().fill(NotionSurfaceStyle.border(colorScheme)).frame(width: 1) }

    private func addNewRow() {
        let trimmed = newRowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = store.createItem(inDatabase: liveDatabase.id, title: trimmed); newRowTitle = ""
    }

    private func toggleSort(_ key: WorkspaceSortKey) {
        if compact { if compactSortKey == key { compactSortAscending.toggle() } else { compactSortKey = key; compactSortAscending = true } }
        else { if store.sortKey == key { store.sortAscending.toggle() } else { store.sortKey = key; store.sortAscending = true } }
    }
    internal static func sortCompactItems(_ items: [WorkspaceItem], by key: WorkspaceSortKey, ascending: Bool) -> [WorkspaceItem] {
        guard key != .manual else { return items }
        func tie(_ l: WorkspaceItem, _ r: WorkspaceItem) -> Bool {
            if l.sortOrder != r.sortOrder { return l.sortOrder < r.sortOrder }
            if l.createdAt != r.createdAt { return l.createdAt < r.createdAt }
            return l.id.uuidString < r.id.uuidString
        }
        return items.sorted { l, r in
            switch key {
            case .manual: return l.sortOrder != r.sortOrder ? (ascending ? l.sortOrder < r.sortOrder : l.sortOrder > r.sortOrder) : tie(l, r)
            case .title:
                let cmp = l.title.localizedCaseInsensitiveCompare(r.title)
                return cmp != .orderedSame ? (ascending ? cmp == .orderedAscending : cmp == .orderedDescending) : tie(l, r)
            case .priority: return l.priority != r.priority ? (ascending ? l.priority < r.priority : l.priority > r.priority) : tie(l, r)
            case .dueDate:
                switch (l.dueDate, r.dueDate) {
                case (let a?, let b?) where a != b: return ascending ? a < b : a > b
                case (_?, nil): return true
                case (nil, _?): return false
                default: return l.priority != r.priority ? l.priority > r.priority : tie(l, r)
                }
            case .createdAt: return l.createdAt != r.createdAt ? (ascending ? l.createdAt < r.createdAt : l.createdAt > r.createdAt) : tie(l, r)
            }
        }
    }
}

private struct TableCommitInput: View {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 12, monospaced = false, height: CGFloat = 18, focusToken = 0
    var onFocusChange: ((Bool) -> Void)? = nil, onCancel: (() -> Void)? = nil, onSubmit: () -> Void
    var body: some View {
        #if canImport(AppKit)
        WorkspaceCommitTextField(text: $text, placeholder: placeholder, font: monospaced ? .monospacedDigitSystemFont(ofSize: fontSize, weight: .regular) : .systemFont(ofSize: fontSize, weight: .regular),
                                 focusToken: focusToken, onFocusChange: onFocusChange, onCancel: onCancel, onSubmit: onSubmit).frame(height: height)
        #else
        TextField(placeholder, text: $text).textFieldStyle(.plain).font(.system(size: fontSize, design: monospaced ? .monospaced : .default)).onSubmit(onSubmit)
        #endif
    }
}

private struct TableDueDateCell: View {
    @ObservedObject var store: WorkspaceStore
    let item: WorkspaceItem, accentColor: Color
    @State private var showPicker = false
    private var liveItem: WorkspaceItem { store.allItems.first { $0.id == item.id } ?? item }
    private func saveDate(_ nextDate: Date?, _ nextHasTime: Bool) {
        var u = liveItem; let resolved = nextDate != nil ? nextHasTime : false
        guard u.dueDate != nextDate || u.hasTime != resolved else { return }
        u.dueDate = nextDate; u.hasTime = resolved; store.saveItem(u)
    }
    var body: some View {
        let cur = liveItem
        WorkspacePopoverDropdown(isPresented: $showPicker, arrowEdge: .bottom, minMenuWidth: 268, maxMenuWidth: 268, maxMenuHeight: 540) { _ in
            HStack(spacing: 4) {
                if let due = cur.dueDate {
                    let over = cur.isOverdue()
                    Image(systemName: over ? "exclamationmark.circle.fill" : "calendar").font(.system(size: 10)).foregroundStyle(over ? NotionSurfaceStyle.overdueColor : .secondary)
                    Text(NotionSurfaceStyle.shortDateText(due, includeTime: cur.hasTime)).font(.system(size: 11.5, weight: over ? .semibold : .regular)).foregroundStyle(over ? NotionSurfaceStyle.overdueColor : .primary).lineLimit(1)
                } else { Text(L10n.t("添加日期", "Add date")).font(.system(size: 11.5)).foregroundStyle(.tertiary) }
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        } content: { dismiss in
            WorkspaceCustomDatePopover(dueDate: Binding(get: { liveItem.dueDate }, set: { saveDate($0, liveItem.hasTime) }),
                                       hasTime: Binding(get: { liveItem.hasTime }, set: { saveDate(liveItem.dueDate, $0) }),
                                       allowsTimeSelection: true, accentColor: accentColor, onDateAndTimeChange: { saveDate($0, $1) }, onDismiss: dismiss)
        }
    }
}

private struct TableCustomPropertyCell: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID, item: WorkspaceItem, schema: DatabasePropertySchema, accentColor: Color, openURL: OpenURLAction
    @Environment(\.colorScheme) private var colorScheme
    @State private var textDraft = ""
    @State private var didSyncDraft = false
    @State private var showDatePopover = false
    @State private var showMultiSelectPopover = false
    @State private var showURLPopover = false
    @State private var urlDraft = ""
    @State private var isCellFieldFocused = false
    @State private var isURLInputFocused = false
    @State private var urlFocusToken = 0
    private var liveItem: WorkspaceItem { store.allItems.first { $0.id == item.id } ?? item }
    private var currentValue: PropertyValue? { item.propertyValues[schema.id] }
    private func setProperty(_ value: PropertyValue?) {
        var u = liveItem
        if let value { u.propertyValues[schema.id] = value } else { u.propertyValues.removeValue(forKey: schema.id) }
        store.saveItem(u)
    }
    var body: some View {
        Group {
            switch schema.type {
            case .text: inlineField(monospaced: false, onSubmit: commitText)
            case .number: inlineField(monospaced: true, onSubmit: commitNumber)
            case .select: selectCell
            case .multiSelect: multiSelectCell
            case .date: dateCell
            case .checkbox: checkboxCell
            case .url: urlCell
            }
        }
        .onAppear { syncDrafts(); didSyncDraft = true }
        .onChange(of: currentValue) { _, _ in if !isCellFieldFocused && !isURLInputFocused { syncDrafts() } }
        .onDisappear { commitInlineInput() }
    }
    private func inlineField(monospaced: Bool, onSubmit: @escaping () -> Void) -> some View {
        TableCommitInput(text: $textDraft, placeholder: "—", fontSize: 12, monospaced: monospaced, height: 18,
                         onFocusChange: { f in let was = isCellFieldFocused; isCellFieldFocused = f; if was && !f { commitInlineInput() } },
                         onCancel: { syncDrafts(); resignAppFocus() }, onSubmit: { onSubmit(); resignAppFocus() }).padding(.horizontal, 10)
    }
    private func resignAppFocus() {
        #if canImport(AppKit)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }

    private var selectCell: some View {
        let selectedId: UUID? = { if case .select(let id) = currentValue { return id }; return nil }()
        let selectedOpt = schema.options.first { $0.id == selectedId }
        return WorkspacePopoverDropdown(minMenuWidth: 184, maxMenuWidth: 250) { isOpen in
            HStack(spacing: 4) {
                if let opt = selectedOpt {
                    let c = NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme)
                    HStack(spacing: 4) {
                        Circle().fill(c).frame(width: 6, height: 6)
                        Text(opt.label).font(.system(size: 11, weight: .medium)).foregroundStyle(c).lineLimit(1)
                    }.padding(.horizontal, 7).padding(.vertical, 2.5).background(c.opacity(colorScheme == .dark ? 0.20 : 0.13), in: Capsule())
                } else {
                    Text(L10n.t("选择…", "Select…")).font(.system(size: 11.5)).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 2)
                if isOpen { Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(accentColor).rotationEffect(.degrees(180)) }
            }.padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
        } content: { dismiss in
            WorkspaceDropdownRow(title: L10n.t("无", "None"), systemImage: "minus.circle", iconColor: .secondary, isSelected: selectedId == nil, accentColor: accentColor) {
                setProperty(.select(nil)); dismiss()
            }
            if !schema.options.isEmpty {
                WorkspaceDropdownDivider()
                ForEach(schema.options) { opt in
                    WorkspaceDropdownRow(title: opt.label, dotColor: NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme),
                                         isSelected: opt.id == selectedId, accentColor: accentColor) { setProperty(.select(opt.id)); dismiss() }
                }
            }
        }
    }

    private var multiSelectCell: some View {
        let selectedIds: [UUID] = { if case .multiSelect(let ids) = currentValue { return ids }; return [] }()
        let selectedOpts = schema.options.filter { selectedIds.contains($0.id) }
        return WorkspacePopoverDropdown(isPresented: $showMultiSelectPopover, arrowEdge: .bottom, minMenuWidth: 204, maxMenuWidth: 260) { _ in
            HStack(spacing: 4) {
                if selectedOpts.isEmpty {
                    Text(L10n.t("添加标签…", "Add tags…")).font(.system(size: 11.5)).foregroundStyle(.tertiary)
                } else {
                    ForEach(selectedOpts.prefix(2)) { opt in
                        let c = NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme)
                        Text(opt.label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(c)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(c.opacity(colorScheme == .dark ? 0.20 : 0.14), in: Capsule()).lineLimit(1)
                    }
                    if selectedOpts.count > 2 { Text("+\(selectedOpts.count - 2)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        } content: { _ in
            WorkspaceDropdownSectionHeader(schema.name)
            if schema.options.isEmpty {
                Text(L10n.t("该属性尚未定义选项。", "No options defined in schema.")).font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 9).padding(.vertical, 8)
            } else {
                ForEach(schema.options) { opt in
                    WorkspaceDropdownRow(title: opt.label, dotColor: NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme),
                                         isSelected: selectedIds.contains(opt.id), accentColor: accentColor) {
                        var next = selectedIds
                        if let i = next.firstIndex(of: opt.id) { next.remove(at: i) } else { next.append(opt.id) }
                        setProperty(.multiSelect(next))
                    }
                }
            }
        }
    }

    private var dateCell: some View {
        let existingDate: Date? = { if case .date(let d) = currentValue { return d }; return nil }()
        let saveDate: (Date?) -> Void = { nextDate in
            if case .date(let old) = liveItem.propertyValues[schema.id], old == nextDate { return }
            setProperty(.date(nextDate))
        }
        return WorkspacePopoverDropdown(isPresented: $showDatePopover, arrowEdge: .bottom, minMenuWidth: 268, maxMenuWidth: 268, maxMenuHeight: 420) { _ in
            HStack {
                if let d = existingDate { Text(NotionSurfaceStyle.shortDateText(d)).font(.system(size: 11.5)).foregroundStyle(.primary).lineLimit(1) }
                else { Text(L10n.t("设置日期", "Set date")).font(.system(size: 11.5)).foregroundStyle(.tertiary) }
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        } content: { dismiss in
            WorkspaceCustomDatePopover(
                dueDate: Binding(get: { if case .date(let d) = liveItem.propertyValues[schema.id] { return d }; return nil }, set: saveDate),
                hasTime: .constant(false), allowsTimeSelection: false, accentColor: accentColor,
                onDateAndTimeChange: { d, _ in saveDate(d) }, onDismiss: dismiss
            )
        }
    }

    private var checkboxCell: some View {
        let checked: Bool = { if case .checkbox(let f) = currentValue { return f }; return false }()
        return Button { setProperty(.checkbox(!checked)) } label: {
            HStack {
                Image(systemName: checked ? "checkmark.square.fill" : "square").font(.system(size: 14)).foregroundStyle(checked ? accentColor : .secondary)
                Spacer(minLength: 0)
            }.padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).workspacePointingHand()
    }

    private var urlCell: some View {
        let rawURL: String = { if case .url(let v) = currentValue { return v }; return "" }()
        let openEditor = { urlDraft = rawURL; showURLPopover = true; urlFocusToken &+= 1 }
        return HStack(spacing: 4) {
            if let parsed = NotionSurfaceStyle.normalizedURL(from: rawURL) {
                Button { openURL(parsed) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
                        Text(parsed.host ?? rawURL).font(.system(size: 11.5)).lineLimit(1)
                    }.foregroundStyle(accentColor)
                }.buttonStyle(.plain).workspacePointingHand()
                Spacer(minLength: 2)
                Button(action: openEditor) { Image(systemName: "pencil").font(.system(size: 10)).foregroundStyle(.secondary) }.buttonStyle(.plain).workspacePointingHand()
            } else {
                Button(action: openEditor) {
                    HStack { Text(L10n.t("添加网址…", "Add URL…")).font(.system(size: 11.5)).foregroundStyle(.tertiary); Spacer(minLength: 0) }.contentShape(Rectangle())
                }.buttonStyle(.plain).workspacePointingHand()
            }
        }.padding(.horizontal, 10)
        .popover(isPresented: $showURLPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(schema.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TableCommitInput(
                    text: $urlDraft, placeholder: "https://example.com", fontSize: 12.5, height: 19, focusToken: urlFocusToken,
                    onFocusChange: { f in let was = isURLInputFocused; isURLInputFocused = f; if was && !f && showURLPopover { saveURL(closePopover: false) } },
                    onCancel: { showURLPopover = false }, onSubmit: { saveURL(closePopover: true) }
                )
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isURLInputFocused ? accentColor : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.8))
                HStack {
                    if !rawURL.isEmpty {
                        Button(L10n.t("清除", "Clear"), role: .destructive) { setProperty(nil); urlDraft = ""; showURLPopover = false }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.red).workspacePointingHand()
                    }
                    Spacer()
                    Button { saveURL(closePopover: true) } label: {
                        Text(L10n.t("保存", "Save")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 5).background(accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }.buttonStyle(.plain).workspacePointingHand()
                }
            }.padding(12).frame(width: 260)
        }
    }

    private func syncDrafts() {
        if case .text(let v) = currentValue, schema.type == .text { if textDraft != v { textDraft = v } }
        else if schema.type == .text, !textDraft.isEmpty { textDraft = "" }
        else if case .number(let n) = currentValue, schema.type == .number { let s = NotionSurfaceStyle.formatNumber(n); if textDraft != s { textDraft = s } }
        else if schema.type == .number, !textDraft.isEmpty { textDraft = "" }
        else if case .url(let v) = currentValue, schema.type == .url { if urlDraft != v { urlDraft = v } }
        else if schema.type == .url, !urlDraft.isEmpty { urlDraft = "" }
    }
    private func commitInlineInput() { if schema.type == .text { commitText() } else if schema.type == .number { commitNumber() } }
    private func commitText() {
        guard didSyncDraft else { return }
        let existing: String = { if case .text(let v) = liveItem.propertyValues[schema.id] { return v }; return "" }()
        if textDraft != existing { setProperty(textDraft.isEmpty ? nil : .text(textDraft)) }
    }
    private func commitNumber() {
        guard didSyncDraft else { return }
        let existing: Double? = { if case .number(let old) = liveItem.propertyValues[schema.id] { return old }; return nil }()
        let trimmed = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { if existing != nil { setProperty(nil) } }
        else if let num = Double(trimmed) {
            if existing == num { let fmt = NotionSurfaceStyle.formatNumber(num); if textDraft != fmt { textDraft = fmt }; return }
            setProperty(.number(num))
        } else { syncDrafts() }
    }
    private func saveURL(closePopover: Bool = true) {
        let existing: String = { if case .url(let v) = liveItem.propertyValues[schema.id] { return v }; return "" }()
        let trimmed = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != existing { setProperty(trimmed.isEmpty ? nil : .url(trimmed)) }
        if closePopover { showURLPopover = false }
    }
}

private struct TableAddPropertyPopover: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID, accentColor: Color, onDismiss: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var name = ""
    @State private var type: PropertyType = .text
    @State private var options: [PropertyOption] = []
    @State private var newOptionLabel = ""
    @State private var newOptionColorHex = "#007AFF"
    @State private var isNameFocused = false
    @State private var isOptionLabelFocused = false

    private func boxedField<Content: View>(focused: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        content().padding(.horizontal, 8).padding(.vertical, 5)
            .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(focused ? accentColor : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.8))
    }

    var body: some View {
        let canCreate = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let canAddOpt = !newOptionLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("添加自定义属性", "Add Custom Property")).font(.headline)
            boxedField(focused: isNameFocused) {
                TableCommitInput(text: $name, placeholder: L10n.t("属性名称（如负责人、工时、阶段）", "Property name (e.g. Owner, Effort, Status)"),
                                 fontSize: 12.5, height: 19, focusToken: 1, onFocusChange: { isNameFocused = $0 }, onCancel: onDismiss, onSubmit: createPropertyIfValid)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("类型", "Type")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(PropertyType.allCases) { pt in
                        Button { type = pt } label: {
                            HStack(spacing: 6) {
                                Image(systemName: pt.iconName).font(.system(size: 11))
                                Text(pt.localizedDisplayName).font(.system(size: 12, weight: type == pt ? .semibold : .regular))
                                Spacer()
                            }.padding(.horizontal, 8).padding(.vertical, 5).foregroundStyle(type == pt ? accentColor : .primary)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(type == pt ? accentColor.opacity(0.14) : Color.primary.opacity(0.04)))
                        }.buttonStyle(.plain).workspacePointingHand()
                    }
                }
            }
            if type == .select || type == .multiSelect {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("选项标签", "Option Pills")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if !options.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(options) { opt in
                                    HStack(spacing: 4) {
                                        Text(opt.label).font(.caption.weight(.medium)).foregroundStyle(Color(wsHex: opt.colorHex))
                                        Button { options.removeAll { $0.id == opt.id } } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Color(wsHex: opt.colorHex)) }.buttonStyle(.plain).workspacePointingHand()
                                    }.padding(.horizontal, 7).padding(.vertical, 3).background(Color(wsHex: opt.colorHex).opacity(0.15), in: Capsule())
                                }
                            }
                        }
                    }
                    HStack(spacing: 6) {
                        boxedField(focused: isOptionLabelFocused) {
                            TableCommitInput(text: $newOptionLabel, placeholder: L10n.t("添加选项名称…", "Add option label…"), fontSize: 12.5, height: 18,
                                             onFocusChange: { isOptionLabelFocused = $0 }, onCancel: { newOptionLabel = "" }, onSubmit: appendOption)
                        }
                        Button(action: appendOption) {
                            Text(L10n.t("添加", "Add")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(canAddOpt ? .white : .secondary)
                                .padding(.horizontal, 10).padding(.vertical, 5).background(canAddOpt ? accentColor : NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }.buttonStyle(.plain).disabled(!canAddOpt).workspacePointingHand(canAddOpt)
                    }
                    HStack(spacing: 5) {
                        ForEach(NotionSurfaceStyle.swatchHexes.prefix(8), id: \.self) { hex in
                            Button { newOptionColorHex = hex } label: {
                                Circle().fill(Color(wsHex: hex)).frame(width: 14, height: 14).overlay(Circle().stroke(Color.primary, lineWidth: newOptionColorHex == hex ? 1.8 : 0).padding(-2))
                            }.buttonStyle(.plain).workspacePointingHand()
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button(action: createPropertyIfValid) {
                    Text(L10n.t("创建属性", "Create Property")).font(.system(size: 12, weight: .semibold)).foregroundStyle(canCreate ? .white : .secondary)
                        .padding(.horizontal, 12).padding(.vertical, 6).background(canCreate ? accentColor : NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }.buttonStyle(.plain).disabled(!canCreate).workspacePointingHand(canCreate)
            }
        }.padding(14).frame(width: 300)
    }

    private func createPropertyIfValid() {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }
        store.addProperty(databaseId: databaseId, name: t, type: type, options: (type == .select || type == .multiSelect) ? options : []); onDismiss()
    }
    private func appendOption() {
        let t = newOptionLabel.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }
        options.append(PropertyOption(label: t, colorHex: newOptionColorHex)); newOptionLabel = ""
        if let i = NotionSurfaceStyle.swatchHexes.firstIndex(of: newOptionColorHex) { newOptionColorHex = NotionSurfaceStyle.swatchHexes[(i + 1) % NotionSurfaceStyle.swatchHexes.count] }
    }
}
