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
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var showAddPropertyPopover = false
    @State private var newRowTitle = ""
    @State private var hoveredItemId: UUID?
    @State private var compactSortKey: WorkspaceSortKey = .manual
    @State private var compactSortAscending: Bool = true

    // Fixed column widths for clean spreadsheet alignment
    private let doneColWidth: CGFloat = 38
    private var titleColWidth: CGFloat { compact ? 210 : 270 }
    private let statusColWidth: CGFloat = 132
    private let priorityColWidth: CGFloat = 104
    private let dueDateColWidth: CGFloat = 132
    private let customColWidth: CGFloat = 152

    public init(
        store: WorkspaceStore,
        database: WorkspaceDatabase,
        compact: Bool = false,
        accentColor: Color
    ) {
        self.store = store
        self.database = database
        self.compact = compact
        self.accentColor = accentColor
    }

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    private var visibleProperties: [DatabasePropertySchema] {
        liveDatabase.properties.filter(\.isVisibleInTable)
    }

    private var displayedItems: [WorkspaceItem] {
        if !compact {
            return store.items(forDatabase: liveDatabase.id, applyCurrentFilters: true)
        }
        let base = store.items(forDatabase: liveDatabase.id, applyCurrentFilters: false)
        return sortCompactItems(base)
    }

    private var activeSortKey: WorkspaceSortKey {
        compact ? compactSortKey : store.sortKey
    }

    private var activeSortAscending: Bool {
        compact ? compactSortAscending : store.sortAscending
    }

    public var body: some View {
        let _ = l10n.language
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                headerRow
                Divider()

                if displayedItems.isEmpty {
                    emptyRowsPlaceholder
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(displayedItems) { item in
                            tableRow(for: item)
                            Divider()
                                .opacity(0.6)
                        }
                    }
                }

                newRowCreator
            }
            .frame(minWidth: totalTableWidth, alignment: .leading)
        }
        .background(NotionSurfaceStyle.canvasBackground(colorScheme))
    }

    private var totalTableWidth: CGFloat {
        doneColWidth
            + titleColWidth
            + statusColWidth
            + priorityColWidth
            + dueDateColWidth
            + CGFloat(visibleProperties.count) * customColWidth
            + 118
    }

    // MARK: - Header Row

    private var headerRow: some View {
        HStack(spacing: 0) {
            // Done Header
            Image(systemName: "checkmark.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: doneColWidth, height: 32)
            cellDivider

            // Title Header (Sortable)
            sortableHeaderCell(title: L10n.t("标题", "Title"), icon: "text.alignleft", key: .title, width: titleColWidth)
            cellDivider

            // Status / Column Header
            staticHeaderCell(title: L10n.t("状态", "Status"), icon: "circle.dashed", width: statusColWidth)
            cellDivider

            // Priority Header (Sortable)
            sortableHeaderCell(title: L10n.t("优先级", "Priority"), icon: "exclamationmark.circle", key: .priority, width: priorityColWidth)
            cellDivider

            // Due Date Header (Sortable)
            sortableHeaderCell(title: L10n.t("截止日期", "Due Date"), icon: "calendar", key: .dueDate, width: dueDateColWidth)
            cellDivider

            // Custom Visible Properties
            ForEach(visibleProperties) { schema in
                customPropertyHeaderCell(schema: schema)
                cellDivider
            }

            // + Property Button
            Button {
                showAddPropertyPopover = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text(L10n.t("属性", "Property"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, 10)
                .frame(height: 32)
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .popover(isPresented: $showAddPropertyPopover, arrowEdge: .bottom) {
                TableAddPropertyPopover(
                    store: store,
                    databaseId: liveDatabase.id,
                    accentColor: accentColor
                ) {
                    showAddPropertyPopover = false
                }
            }

            Spacer(minLength: 0)
        }
        .background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    private func sortableHeaderCell(title: String, icon: String, key: WorkspaceSortKey, width: CGFloat) -> some View {
        Button {
            toggleSort(key)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(activeSortKey == key ? accentColor : .secondary)
                Spacer(minLength: 2)
                if activeSortKey == key {
                    Image(systemName: activeSortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(accentColor)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 32, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
    }

    private func staticHeaderCell(title: String, icon: String, width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: 32, alignment: .leading)
    }

    private func customPropertyHeaderCell(schema: DatabasePropertySchema) -> some View {
        HStack(spacing: 5) {
            Image(systemName: schema.type.iconName)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(schema.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(width: customColWidth, height: 32, alignment: .leading)
        .contextMenu {
            Button(schema.isVisibleInCard ? L10n.t("在卡片中隐藏", "Hide on Cards") : L10n.t("在卡片中显示", "Show on Cards")) {
                var updated = schema
                updated.isVisibleInCard.toggle()
                store.updateProperty(databaseId: liveDatabase.id, property: updated)
            }
            Button(L10n.t("在表格中隐藏", "Hide in Table")) {
                var updated = schema
                updated.isVisibleInTable = false
                store.updateProperty(databaseId: liveDatabase.id, property: updated)
            }
            Divider()
            Button(L10n.t("删除属性", "Delete Property"), role: .destructive) {
                store.deleteProperty(databaseId: liveDatabase.id, propertyId: schema.id)
            }
        }
    }

    // MARK: - Data Row

    @ViewBuilder
    private func tableRow(for item: WorkspaceItem) -> some View {
        let isHovered = hoveredItemId == item.id
        let column = liveDatabase.columns.first(where: { $0.id == item.columnId })

        HStack(spacing: 0) {
            // Done Checkbox Cell
            Button {
                store.toggleItemCompleted(id: item.id)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(item.isCompleted ? Color(wsHex: "#34C759") : .secondary)
                    .frame(width: doneColWidth, height: compact ? 34 : 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            cellDivider

            // Title Cell (Click -> Open Item Detail)
            HStack(spacing: 6) {
                Button {
                    store.openItemDetail(item)
                } label: {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(item.isCompleted ? .secondary : .primary)
                            .strikethrough(item.isCompleted)
                            .lineLimit(1)

                        if item.isFlagged {
                            Image(systemName: "flag.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Color(wsHex: "#FF9500"))
                        }

                        if !item.subtasks.isEmpty {
                            Text("\(item.completedSubtaskCount)/\(item.subtasks.count)")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
                        }

                        if item.linkedNoteId != nil {
                            Image(systemName: "doc.text")
                                .font(.system(size: 9))
                                .foregroundStyle(accentColor)
                        }

                        Spacer(minLength: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()

                if isHovered {
                    Button {
                        store.openItemDetail(item)
                    } label: {
                        Text(L10n.t("打开", "OPEN"))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                }
            }
            .padding(.horizontal, 10)
            .frame(width: titleColWidth, height: compact ? 34 : 38, alignment: .leading)
            cellDivider

            // Status / Column Custom Popover Dropdown
            let stageTint = NotionSurfaceStyle.adaptiveColor(
                forHex: column?.colorHex ?? "#8E8E93",
                scheme: colorScheme
            )
            let stageOptions: [WorkspaceSelectOption<UUID?>] = liveDatabase.sortedColumns.map { col in
                WorkspaceSelectOption(
                    value: Optional(col.id),
                    title: col.localizedDisplayName,
                    dotColor: NotionSurfaceStyle.adaptiveColor(forHex: col.colorHex, scheme: colorScheme)
                )
            }
            WorkspaceSelectDropdown(
                selection: Binding<UUID?>(
                    get: { item.columnId },
                    set: { nextColId in
                        guard let nextColId else { return }
                        store.moveItemToColumn(itemId: item.id, columnId: nextColId)
                    }
                ),
                options: stageOptions,
                style: .pill(height: 24),
                placeholder: L10n.t("未分配", "Unassigned"),
                tintColor: stageTint,
                accentColor: accentColor,
                minMenuWidth: 176,
                maxMenuWidth: 240
            )
            .padding(.horizontal, 8)
            .frame(width: statusColWidth, height: compact ? 34 : 38, alignment: .leading)
            cellDivider

            // Priority Custom Popover Dropdown
            WorkspacePopoverDropdown(
                minMenuWidth: 168,
                maxMenuWidth: 210
            ) { isOpen in
                HStack(spacing: 4) {
                    if item.priority == .none {
                        Text("—")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    } else {
                        Text(item.priority.badgeText)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(item.priority.swiftUIColor)
                        Text(item.priority.localizedDisplayName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(item.priority.swiftUIColor)
                    }
                    Spacer(minLength: 2)
                    if isHovered || isOpen {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(isOpen ? accentColor : .secondary)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .animation(WorkspaceDesignTokens.microSpring, value: isOpen)
                    }
                }
                .padding(.horizontal, 10)
                .frame(width: priorityColWidth, height: compact ? 34 : 38, alignment: .leading)
                .contentShape(Rectangle())
            } content: { dismiss in
                ForEach(TaskPriority.allCases, id: \.self) { level in
                    WorkspaceDropdownRow(
                        title: level.localizedDisplayName,
                        dotColor: level == .none ? Color.secondary.opacity(0.45) : level.swiftUIColor,
                        trailingBadge: level == .none ? nil : level.badgeText,
                        trailingBadgeColor: level == .none ? nil : level.swiftUIColor,
                        isSelected: item.priority == level,
                        accentColor: accentColor
                    ) {
                        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                        updated.priority = level
                        store.saveItem(updated)
                        dismiss()
                    }
                }
            }
            .frame(width: priorityColWidth, height: compact ? 34 : 38, alignment: .leading)
            cellDivider

            // Due Date Popover Cell
            TableDueDateCell(store: store, item: item, accentColor: accentColor)
                .frame(width: dueDateColWidth, height: compact ? 34 : 38, alignment: .leading)
            cellDivider

            // Custom Property Cells
            ForEach(visibleProperties) { schema in
                TableCustomPropertyCell(
                    store: store,
                    databaseId: liveDatabase.id,
                    item: item,
                    schema: schema,
                    accentColor: accentColor,
                    openURL: openURL
                )
                .frame(width: customColWidth, height: compact ? 34 : 38, alignment: .leading)
                cellDivider
            }

            Spacer(minLength: 0)
        }
        .background(isHovered ? NotionSurfaceStyle.hoverFill(colorScheme) : Color.clear)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredItemId = hovering ? item.id : (hoveredItemId == item.id ? nil : hoveredItemId)
            }
        }
        .contextMenu {
            Button(L10n.t("打开详情", "Open Details")) { store.openItemDetail(item) }
            Button(item.isCompleted ? L10n.t("标记为未完成", "Mark Incomplete") : L10n.t("标记为已完成", "Mark Completed")) {
                store.toggleItemCompleted(id: item.id)
            }
            Button(item.isFlagged ? L10n.t("取消标旗", "Remove Flag") : L10n.t("标旗项目", "Flag Item")) {
                var updated = item
                updated.isFlagged.toggle()
                store.saveItem(updated)
            }
            if let noteId = item.linkedNoteId {
                Button(L10n.t("打开关联笔记", "Open Linked Note")) {
                    store.onOpenLinkedNote?(noteId)
                }
            }
            Divider()
            Button(L10n.t("删除行", "Delete Row"), role: .destructive) {
                store.deleteItem(id: item.id)
            }
        }
    }

    // MARK: - Empty State & Bottom + New Row Creator

    private var emptyRowsPlaceholder: some View {
        HStack(spacing: 8) {
            Image(systemName: "tablecells")
                .foregroundStyle(.secondary)
            Text(L10n.t("当前筛选条件下暂无记录。", "No rows match the current filter."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
    }

    private var newRowCreator: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(accentColor)
                .frame(width: 22)

            #if canImport(AppKit)
            WorkspaceCommitTextField(
                text: $newRowTitle,
                placeholder: L10n.t("输入新行标题…（按回车添加）", "New row title… (press Return to add)"),
                font: .systemFont(ofSize: 12.5, weight: .regular),
                onCancel: { newRowTitle = "" },
                onSubmit: { addNewRow() }
            )
            .frame(height: 19)
            #else
            TextField(L10n.t("输入新行标题…（按回车添加）", "New row title… (press Return to add)"), text: $newRowTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit { addNewRow() }
            #endif

            if !newRowTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(L10n.t("添加", "Add")) {
                    addNewRow()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(accentColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .buttonStyle(.plain)
                .workspacePointingHand()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(NotionSurfaceStyle.panelBackground(colorScheme).opacity(0.65))
    }

    private var cellDivider: some View {
        Rectangle()
            .fill(NotionSurfaceStyle.border(colorScheme))
            .frame(width: 1)
    }

    // MARK: - Actions & Sorting

    private func addNewRow() {
        let trimmed = newRowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = store.createItem(inDatabase: liveDatabase.id, title: trimmed)
        newRowTitle = ""
    }

    private func toggleSort(_ key: WorkspaceSortKey) {
        if compact {
            if compactSortKey == key {
                compactSortAscending.toggle()
            } else {
                compactSortKey = key
                compactSortAscending = true
            }
        } else {
            if store.sortKey == key {
                store.sortAscending.toggle()
            } else {
                store.sortKey = key
                store.sortAscending = true
            }
        }
    }

    private func sortCompactItems(_ items: [WorkspaceItem]) -> [WorkspaceItem] {
        Self.sortCompactItems(items, by: compactSortKey, ascending: compactSortAscending)
    }

    internal static func sortCompactItems(
        _ items: [WorkspaceItem],
        by key: WorkspaceSortKey,
        ascending: Bool
    ) -> [WorkspaceItem] {
        guard key != .manual else { return items }
        return items.sorted { lhs, rhs in
            switch key {
            case .manual:
                if lhs.sortOrder != rhs.sortOrder {
                    return ascending ? (lhs.sortOrder < rhs.sortOrder) : (lhs.sortOrder > rhs.sortOrder)
                }
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString

            case .title:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame {
                    return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
                }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString

            case .priority:
                if lhs.priority != rhs.priority {
                    return ascending ? (lhs.priority < rhs.priority) : (lhs.priority > rhs.priority)
                }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString

            case .dueDate:
                switch (lhs.dueDate, rhs.dueDate) {
                case (let l?, let r?) where l != r:
                    return ascending ? (l < r) : (l > r)
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                    if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                    if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                    return lhs.id.uuidString < rhs.id.uuidString
                }

            case .createdAt:
                if lhs.createdAt != rhs.createdAt {
                    return ascending ? (lhs.createdAt < rhs.createdAt) : (lhs.createdAt > rhs.createdAt)
                }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }
    }
}

// MARK: - Due Date Inline Popover Cell

private struct TableDueDateCell: View {
    @ObservedObject var store: WorkspaceStore
    let item: WorkspaceItem
    let accentColor: Color

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var showPicker = false

    private var liveItem: WorkspaceItem {
        store.allItems.first(where: { $0.id == item.id }) ?? item
    }

    var body: some View {
        let _ = l10n.language
        let current = liveItem
        WorkspacePopoverDropdown(
            isPresented: $showPicker,
            arrowEdge: .bottom,
            minMenuWidth: 268,
            maxMenuWidth: 268,
            maxMenuHeight: 540
        ) { _ in
            HStack(spacing: 4) {
                if let dueDate = current.dueDate {
                    let overdue = current.isOverdue()
                    Image(systemName: overdue ? "exclamationmark.circle.fill" : "calendar")
                        .font(.system(size: 10))
                        .foregroundStyle(overdue ? NotionSurfaceStyle.overdueColor : .secondary)
                    Text(NotionSurfaceStyle.shortDateText(dueDate, includeTime: current.hasTime))
                        .font(.system(size: 11.5, weight: overdue ? .semibold : .regular))
                        .foregroundStyle(overdue ? NotionSurfaceStyle.overdueColor : .primary)
                        .lineLimit(1)
                } else {
                    Text(L10n.t("添加日期", "Add date"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        } content: { dismiss in
            WorkspaceCustomDatePopover(
                dueDate: Binding<Date?>(
                    get: { liveItem.dueDate },
                    set: { nextDate in
                        var updated = liveItem
                        let nextHasTime = nextDate != nil ? updated.hasTime : false
                        guard updated.dueDate != nextDate || updated.hasTime != nextHasTime else { return }
                        updated.dueDate = nextDate
                        updated.hasTime = nextHasTime
                        store.saveItem(updated)
                    }
                ),
                hasTime: Binding<Bool>(
                    get: { liveItem.hasTime },
                    set: { nextHasTime in
                        var updated = liveItem
                        let resolvedHasTime = updated.dueDate != nil ? nextHasTime : false
                        guard updated.hasTime != resolvedHasTime else { return }
                        updated.hasTime = resolvedHasTime
                        store.saveItem(updated)
                    }
                ),
                allowsTimeSelection: true,
                accentColor: accentColor,
                onDateAndTimeChange: { nextDate, nextHasTime in
                    var updated = liveItem
                    let resolvedHasTime = (nextDate != nil) ? nextHasTime : false
                    guard updated.dueDate != nextDate || updated.hasTime != resolvedHasTime else { return }
                    updated.dueDate = nextDate
                    updated.hasTime = resolvedHasTime
                    store.saveItem(updated)
                },
                onDismiss: dismiss
            )
        }
    }
}

// MARK: - Custom Property Inline Editor Cell

private struct TableCustomPropertyCell: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID
    let item: WorkspaceItem
    let schema: DatabasePropertySchema
    let accentColor: Color
    let openURL: OpenURLAction

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var textDraft: String = ""
    @State private var didSyncDraft = false
    @State private var showDatePopover = false
    @State private var showMultiSelectPopover = false
    @State private var showURLPopover = false
    @State private var urlDraft: String = ""
    @State private var isCellFieldFocused: Bool = false
    @State private var isURLInputFocused: Bool = false
    @State private var urlFocusToken: Int = 0

    private var currentValue: PropertyValue? {
        item.propertyValues[schema.id]
    }

    var body: some View {
        let _ = l10n.language
        Group {
            switch schema.type {
            case .text:
                textCell
            case .number:
                numberCell
            case .select:
                selectCell
            case .multiSelect:
                multiSelectCell
            case .date:
                dateCell
            case .checkbox:
                checkboxCell
            case .url:
                urlCell
            }
        }
        .onAppear {
            syncDrafts()
            didSyncDraft = true
        }
        .onChange(of: currentValue) { _, _ in
            if !isCellFieldFocused && !isURLInputFocused {
                syncDrafts()
            }
        }
        .onDisappear {
            commitInlineInput()
        }
    }

    private var textCell: some View {
        HStack(spacing: 0) {
            #if canImport(AppKit)
            WorkspaceCommitTextField(
                text: $textDraft,
                placeholder: "—",
                font: .systemFont(ofSize: 12, weight: .regular),
                onFocusChange: { focused in
                    let wasFocused = isCellFieldFocused
                    isCellFieldFocused = focused
                    if wasFocused && !focused {
                        commitInlineInput()
                    }
                },
                onCancel: {
                    syncDrafts()
                    NSApp.keyWindow?.makeFirstResponder(nil)
                },
                onSubmit: {
                    commitText()
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            )
            .frame(height: 18)
            #else
            TextField("—", text: $textDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .onSubmit { commitText() }
            #endif
        }
        .padding(.horizontal, 10)
    }

    private var numberCell: some View {
        HStack(spacing: 0) {
            #if canImport(AppKit)
            WorkspaceCommitTextField(
                text: $textDraft,
                placeholder: "—",
                font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                onFocusChange: { focused in
                    let wasFocused = isCellFieldFocused
                    isCellFieldFocused = focused
                    if wasFocused && !focused {
                        commitInlineInput()
                    }
                },
                onCancel: {
                    syncDrafts()
                    NSApp.keyWindow?.makeFirstResponder(nil)
                },
                onSubmit: {
                    commitNumber()
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            )
            .frame(height: 18)
            #else
            TextField("—", text: $textDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .onSubmit { commitNumber() }
            #endif
        }
        .padding(.horizontal, 10)
    }

    private var selectCell: some View {
        let selectedOptionId: UUID? = {
            if case .select(let id) = currentValue { return id }
            return nil
        }()
        let selectedOption = schema.options.first(where: { $0.id == selectedOptionId })

        return WorkspacePopoverDropdown(
            minMenuWidth: 184,
            maxMenuWidth: 250
        ) { isOpen in
            HStack(spacing: 4) {
                if let opt = selectedOption {
                    let optColor = NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(optColor)
                            .frame(width: 6, height: 6)
                        Text(opt.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(optColor)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(optColor.opacity(colorScheme == .dark ? 0.20 : 0.13), in: Capsule())
                } else {
                    Text(L10n.t("选择…", "Select…"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 2)
                if isOpen {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .rotationEffect(.degrees(180))
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        } content: { dismiss in
            WorkspaceDropdownRow(
                title: L10n.t("无", "None"),
                systemImage: "minus.circle",
                iconColor: .secondary,
                isSelected: selectedOptionId == nil,
                accentColor: accentColor
            ) {
                var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                updated.propertyValues[schema.id] = .select(nil)
                store.saveItem(updated)
                dismiss()
            }

            if !schema.options.isEmpty {
                WorkspaceDropdownDivider()
                ForEach(schema.options) { opt in
                    WorkspaceDropdownRow(
                        title: opt.label,
                        dotColor: NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme),
                        isSelected: opt.id == selectedOptionId,
                        accentColor: accentColor
                    ) {
                        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                        updated.propertyValues[schema.id] = .select(opt.id)
                        store.saveItem(updated)
                        dismiss()
                    }
                }
            }
        }
    }

    private var multiSelectCell: some View {
        let selectedIds: [UUID] = {
            if case .multiSelect(let ids) = currentValue { return ids }
            return []
        }()
        let selectedOptions = schema.options.filter { selectedIds.contains($0.id) }

        return WorkspacePopoverDropdown(
            isPresented: $showMultiSelectPopover,
            arrowEdge: .bottom,
            minMenuWidth: 204,
            maxMenuWidth: 260
        ) { _ in
            HStack(spacing: 4) {
                if selectedOptions.isEmpty {
                    Text(L10n.t("添加标签…", "Add tags…"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(selectedOptions.prefix(2)) { opt in
                        let optColor = NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme)
                        Text(opt.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(optColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(optColor.opacity(colorScheme == .dark ? 0.20 : 0.14), in: Capsule())
                            .lineLimit(1)
                    }
                    if selectedOptions.count > 2 {
                        Text("+\(selectedOptions.count - 2)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        } content: { _ in
            WorkspaceDropdownSectionHeader(schema.name)
            if schema.options.isEmpty {
                Text(L10n.t("该属性尚未定义选项。", "No options defined in schema."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
            } else {
                ForEach(schema.options) { opt in
                    let isOn = selectedIds.contains(opt.id)
                    WorkspaceDropdownRow(
                        title: opt.label,
                        dotColor: NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme),
                        isSelected: isOn,
                        accentColor: accentColor
                    ) {
                        var next = selectedIds
                        if let idx = next.firstIndex(of: opt.id) {
                            next.remove(at: idx)
                        } else {
                            next.append(opt.id)
                        }
                        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                        updated.propertyValues[schema.id] = .multiSelect(next)
                        store.saveItem(updated)
                    }
                }
            }
        }
    }

    private var dateCell: some View {
        let existingDate: Date? = {
            if case .date(let d) = currentValue { return d }
            return nil
        }()

        return WorkspacePopoverDropdown(
            isPresented: $showDatePopover,
            arrowEdge: .bottom,
            minMenuWidth: 268,
            maxMenuWidth: 268,
            maxMenuHeight: 420
        ) { _ in
            HStack {
                if let d = existingDate {
                    Text(NotionSurfaceStyle.shortDateText(d))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                } else {
                    Text(L10n.t("设置日期", "Set date"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        } content: { dismiss in
            WorkspaceCustomDatePopover(
                dueDate: Binding<Date?>(
                    get: {
                        let live = store.allItems.first(where: { $0.id == item.id }) ?? item
                        if case .date(let d) = live.propertyValues[schema.id] { return d }
                        return nil
                    },
                    set: { nextDate in
                        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                        if case .date(let old) = updated.propertyValues[schema.id], old == nextDate { return }
                        updated.propertyValues[schema.id] = .date(nextDate)
                        store.saveItem(updated)
                    }
                ),
                hasTime: .constant(false),
                allowsTimeSelection: false,
                accentColor: accentColor,
                onDateAndTimeChange: { nextDate, _ in
                    var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                    if case .date(let old) = updated.propertyValues[schema.id], old == nextDate { return }
                    updated.propertyValues[schema.id] = .date(nextDate)
                    store.saveItem(updated)
                },
                onDismiss: dismiss
            )
        }
    }

    private var checkboxCell: some View {
        let checked: Bool = {
            if case .checkbox(let flag) = currentValue { return flag }
            return false
        }()

        return Button {
            var updated = item
            updated.propertyValues[schema.id] = .checkbox(!checked)
            store.saveItem(updated)
        } label: {
            HStack {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(checked ? accentColor : .secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
    }

    private var urlCell: some View {
        let rawURL: String = {
            if case .url(let val) = currentValue { return val }
            return ""
        }()

        return HStack(spacing: 4) {
            if let parsed = NotionSurfaceStyle.normalizedURL(from: rawURL) {
                Button {
                    openURL(parsed)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                        Text(parsed.host ?? rawURL)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                    }
                    .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .workspacePointingHand()

                Spacer(minLength: 2)

                Button {
                    urlDraft = rawURL
                    showURLPopover = true
                    urlFocusToken &+= 1
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
            } else {
                Button {
                    urlDraft = rawURL
                    showURLPopover = true
                    urlFocusToken &+= 1
                } label: {
                    HStack {
                        Text(L10n.t("添加网址…", "Add URL…"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
            }
        }
        .padding(.horizontal, 10)
        .popover(isPresented: $showURLPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(schema.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 0) {
                    #if canImport(AppKit)
                    WorkspaceCommitTextField(
                        text: $urlDraft,
                        placeholder: "https://example.com",
                        font: .systemFont(ofSize: 12.5, weight: .regular),
                        focusToken: urlFocusToken,
                        onFocusChange: { focused in
                            let wasFocused = isURLInputFocused
                            isURLInputFocused = focused
                            if wasFocused && !focused && showURLPopover {
                                saveURL(closePopover: false)
                            }
                        },
                        onCancel: {
                            showURLPopover = false
                        },
                        onSubmit: {
                            saveURL(closePopover: true)
                        }
                    )
                    .frame(height: 19)
                    #else
                    TextField("https://example.com", text: $urlDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .onSubmit { saveURL(closePopover: true) }
                    #endif
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isURLInputFocused ? accentColor : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.8)
                )

                HStack {
                    if !rawURL.isEmpty {
                        Button(L10n.t("清除", "Clear"), role: .destructive) {
                            var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                            updated.propertyValues.removeValue(forKey: schema.id)
                            urlDraft = ""
                            store.saveItem(updated)
                            showURLPopover = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.red)
                        .workspacePointingHand()
                    }
                    Spacer()
                    Button {
                        saveURL(closePopover: true)
                    } label: {
                        Text(L10n.t("保存", "Save"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                }
            }
            .padding(12)
            .frame(width: 260)
        }
    }

    private func syncDrafts() {
        switch schema.type {
        case .text:
            if case .text(let val) = currentValue {
                if textDraft != val { textDraft = val }
            } else if !textDraft.isEmpty {
                textDraft = ""
            }
        case .number:
            if case .number(let num) = currentValue {
                let formatted = NotionSurfaceStyle.formatNumber(num)
                if textDraft != formatted { textDraft = formatted }
            } else if !textDraft.isEmpty {
                textDraft = ""
            }
        case .url:
            if case .url(let val) = currentValue {
                if urlDraft != val { urlDraft = val }
            } else if !urlDraft.isEmpty {
                urlDraft = ""
            }
        default:
            break
        }
    }

    private func commitInlineInput() {
        switch schema.type {
        case .text:
            commitText()
        case .number:
            commitNumber()
        default:
            break
        }
    }

    private func commitText() {
        guard didSyncDraft else { return }
        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
        let existing: String
        if case .text(let val) = updated.propertyValues[schema.id] { existing = val } else { existing = "" }
        guard textDraft != existing else { return }
        if textDraft.isEmpty {
            updated.propertyValues.removeValue(forKey: schema.id)
        } else {
            updated.propertyValues[schema.id] = .text(textDraft)
        }
        store.saveItem(updated)
    }

    private func commitNumber() {
        guard didSyncDraft else { return }
        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
        let existing: Double?
        if case .number(let old) = updated.propertyValues[schema.id] { existing = old } else { existing = nil }
        let trimmed = textDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            guard existing != nil else { return }
            updated.propertyValues.removeValue(forKey: schema.id)
            store.saveItem(updated)
        } else if let num = Double(trimmed) {
            guard existing != num else {
                let formatted = NotionSurfaceStyle.formatNumber(num)
                if textDraft != formatted { textDraft = formatted }
                return
            }
            updated.propertyValues[schema.id] = .number(num)
            store.saveItem(updated)
        } else {
            syncDrafts()
        }
    }

    private func saveURL(closePopover: Bool = true) {
        var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
        let existing: String
        if case .url(let val) = updated.propertyValues[schema.id] { existing = val } else { existing = "" }
        let trimmed = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != existing {
            if trimmed.isEmpty {
                updated.propertyValues.removeValue(forKey: schema.id)
            } else {
                updated.propertyValues[schema.id] = .url(trimmed)
            }
            store.saveItem(updated)
        }
        if closePopover {
            showURLPopover = false
        }
    }
}

// MARK: - Add Custom Property Popover

private struct TableAddPropertyPopover: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID
    let accentColor: Color
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var name: String = ""
    @State private var type: PropertyType = .text
    @State private var options: [PropertyOption] = []
    @State private var newOptionLabel: String = ""
    @State private var newOptionColorHex: String = "#007AFF"
    @State private var isNameFocused: Bool = false
    @State private var isOptionLabelFocused: Bool = false

    var body: some View {
        let _ = l10n.language
        let canCreate = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let canAddOption = !newOptionLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("添加自定义属性", "Add Custom Property"))
                .font(.headline)

            HStack(spacing: 0) {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $name,
                    placeholder: L10n.t("属性名称（如负责人、工时、阶段）", "Property name (e.g. Owner, Effort, Status)"),
                    font: .systemFont(ofSize: 12.5, weight: .regular),
                    focusToken: 1,
                    onFocusChange: { isNameFocused = $0 },
                    onCancel: { onDismiss() },
                    onSubmit: {
                        createPropertyIfValid()
                    }
                )
                .frame(height: 19)
                #else
                TextField(L10n.t("属性名称（如负责人、工时、阶段）", "Property name (e.g. Owner, Effort, Status)"), text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onSubmit { createPropertyIfValid() }
                #endif
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isNameFocused ? accentColor : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.8)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("类型", "Type"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(PropertyType.allCases) { pt in
                        Button {
                            type = pt
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: pt.iconName)
                                    .font(.system(size: 11))
                                Text(pt.localizedDisplayName)
                                    .font(.system(size: 12, weight: type == pt ? .semibold : .regular))
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .foregroundStyle(type == pt ? accentColor : .primary)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(type == pt ? accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                            )
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                    }
                }
            }

            if type == .select || type == .multiSelect {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("选项标签", "Option Pills"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if !options.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(options) { opt in
                                    HStack(spacing: 4) {
                                        Text(opt.label)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(Color(wsHex: opt.colorHex))
                                        Button {
                                            options.removeAll { $0.id == opt.id }
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundStyle(Color(wsHex: opt.colorHex))
                                        }
                                        .buttonStyle(.plain)
                                        .workspacePointingHand()
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color(wsHex: opt.colorHex).opacity(0.15), in: Capsule())
                                }
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        HStack(spacing: 0) {
                            #if canImport(AppKit)
                            WorkspaceCommitTextField(
                                text: $newOptionLabel,
                                placeholder: L10n.t("添加选项名称…", "Add option label…"),
                                font: .systemFont(ofSize: 12.5, weight: .regular),
                                onFocusChange: { isOptionLabelFocused = $0 },
                                onCancel: { newOptionLabel = "" },
                                onSubmit: { appendOption() }
                            )
                            .frame(height: 18)
                            #else
                            TextField(L10n.t("添加选项名称…", "Add option label…"), text: $newOptionLabel)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .onSubmit { appendOption() }
                            #endif
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(isOptionLabelFocused ? accentColor : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.8)
                        )

                        Button {
                            appendOption()
                        } label: {
                            Text(L10n.t("添加", "Add"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(canAddOption ? Color.white : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    canAddOption ? accentColor : NotionSurfaceStyle.subtleFill(colorScheme),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAddOption)
                        .workspacePointingHand(canAddOption)
                    }

                    HStack(spacing: 5) {
                        ForEach(NotionSurfaceStyle.swatchHexes.prefix(8), id: \.self) { hex in
                            Button {
                                newOptionColorHex = hex
                            } label: {
                                Circle()
                                    .fill(Color(wsHex: hex))
                                    .frame(width: 14, height: 14)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.primary, lineWidth: newOptionColorHex == hex ? 1.8 : 0)
                                            .padding(-2)
                                    )
                            }
                            .buttonStyle(.plain)
                            .workspacePointingHand()
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button {
                    createPropertyIfValid()
                } label: {
                    Text(L10n.t("创建属性", "Create Property"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canCreate ? Color.white : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            canCreate ? accentColor : NotionSurfaceStyle.subtleFill(colorScheme),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canCreate)
                .workspacePointingHand(canCreate)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func createPropertyIfValid() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let finalOptions = (type == .select || type == .multiSelect) ? options : []
        store.addProperty(
            databaseId: databaseId,
            name: trimmed,
            type: type,
            options: finalOptions
        )
        onDismiss()
    }

    private func appendOption() {
        let trimmed = newOptionLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        options.append(PropertyOption(label: trimmed, colorHex: newOptionColorHex))
        newOptionLabel = ""
        if let idx = NotionSurfaceStyle.swatchHexes.firstIndex(of: newOptionColorHex) {
            newOptionColorHex = NotionSurfaceStyle.swatchHexes[(idx + 1) % NotionSurfaceStyle.swatchHexes.count]
        }
    }
}
