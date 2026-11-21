import Foundation
import SwiftUI
import AexusCore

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
            sortableHeaderCell(title: "Title", icon: "textformat", key: .title, width: titleColWidth)
            cellDivider

            // Status / Column Header
            staticHeaderCell(title: "Status", icon: "circle.dashed", width: statusColWidth)
            cellDivider

            // Priority Header (Sortable)
            sortableHeaderCell(title: "Priority", icon: "exclamationmark.circle", key: .priority, width: priorityColWidth)
            cellDivider

            // Due Date Header (Sortable)
            sortableHeaderCell(title: "Due Date", icon: "calendar", key: .dueDate, width: dueDateColWidth)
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
                    Text("Property")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, 10)
                .frame(height: 32)
            }
            .buttonStyle(.plain)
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
            Button(schema.isVisibleInCard ? "Hide on Cards" : "Show on Cards") {
                var updated = schema
                updated.isVisibleInCard.toggle()
                store.updateProperty(databaseId: liveDatabase.id, property: updated)
            }
            Button("Hide in Table") {
                var updated = schema
                updated.isVisibleInTable = false
                store.updateProperty(databaseId: liveDatabase.id, property: updated)
            }
            Divider()
            Button("Delete Property", role: .destructive) {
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

                if isHovered {
                    Button {
                        store.openItemDetail(item)
                    } label: {
                        Text("OPEN")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: titleColWidth, height: compact ? 34 : 38, alignment: .leading)
            cellDivider

            // Status / Column Menu Picker
            Menu {
                ForEach(liveDatabase.sortedColumns) { col in
                    Button {
                        store.moveItemToColumn(itemId: item.id, columnId: col.id)
                    } label: {
                        HStack {
                            Text(col.name)
                            if col.id == item.columnId {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    let stageColor = Color(wsHex: column?.colorHex ?? "#8E8E93")
                    Circle()
                        .fill(stageColor)
                        .frame(width: 7, height: 7)
                    Text(column?.name ?? "Unassigned")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(stageColor)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(wsHex: column?.colorHex ?? "#8E8E93").opacity(0.12), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 8)
            .frame(width: statusColWidth, height: compact ? 34 : 38, alignment: .leading)
            cellDivider

            // Priority Menu Picker
            Menu {
                ForEach(TaskPriority.allCases, id: \.self) { level in
                    Button {
                        var updated = item
                        updated.priority = level
                        store.saveItem(updated)
                    } label: {
                        HStack {
                            Text(level.displayName)
                            if item.priority == level {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    if item.priority == .none {
                        Text("—")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    } else {
                        Text(item.priority.badgeText)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(item.priority.swiftUIColor)
                        Text(item.priority.displayName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(item.priority.swiftUIColor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 10)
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
            hoveredItemId = hovering ? item.id : (hoveredItemId == item.id ? nil : hoveredItemId)
        }
        .contextMenu {
            Button("Open Details") { store.openItemDetail(item) }
            Button(item.isCompleted ? "Mark Incomplete" : "Mark Completed") {
                store.toggleItemCompleted(id: item.id)
            }
            Button(item.isFlagged ? "Remove Flag" : "Flag Item") {
                var updated = item
                updated.isFlagged.toggle()
                store.saveItem(updated)
            }
            if let noteId = item.linkedNoteId {
                Button("Open Linked Note") {
                    store.onOpenLinkedNote?(noteId)
                }
            }
            Divider()
            Button("Delete Row", role: .destructive) {
                store.deleteItem(id: item.id)
            }
        }
    }

    // MARK: - Empty State & Bottom + New Row Creator

    private var emptyRowsPlaceholder: some View {
        HStack(spacing: 8) {
            Image(systemName: "tablecells")
                .foregroundStyle(.secondary)
            Text("No rows match the current filter.")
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

            TextField("New row title… (press Return to add)", text: $newRowTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit { addNewRow() }

            if !newRowTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Add") {
                    addNewRow()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(accentColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .buttonStyle(.plain)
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

    @State private var showPicker = false
    @State private var draftDate: Date = Date()
    @State private var draftHasTime: Bool = false

    var body: some View {
        Button {
            draftDate = item.dueDate ?? Date()
            draftHasTime = item.hasTime
            showPicker = true
        } label: {
            HStack(spacing: 4) {
                if let dueDate = item.dueDate {
                    let overdue = item.isOverdue()
                    Image(systemName: overdue ? "exclamationmark.circle.fill" : "calendar")
                        .font(.system(size: 10))
                        .foregroundStyle(overdue ? NotionSurfaceStyle.overdueColor : .secondary)
                    Text(NotionSurfaceStyle.shortDateText(dueDate, includeTime: item.hasTime))
                        .font(.system(size: 11.5, weight: overdue ? .semibold : .regular))
                        .foregroundStyle(overdue ? NotionSurfaceStyle.overdueColor : .primary)
                        .lineLimit(1)
                } else {
                    Text("Add date")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showPicker, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    quickDateButton("Today") {
                        applyDate(Calendar.current.startOfDay(for: Date()), hasTime: false)
                    }
                    quickDateButton("Tomorrow") {
                        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                        applyDate(tomorrow, hasTime: false)
                    }
                    quickDateButton("+7d") {
                        let nextWeek = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                        applyDate(nextWeek, hasTime: false)
                    }
                }

                DatePicker(
                    "Due Date",
                    selection: $draftDate,
                    displayedComponents: draftHasTime ? [.date, .hourAndMinute] : [.date]
                )
                .datePickerStyle(.graphical)
                .labelsHidden()

                Toggle("Include Time", isOn: $draftHasTime)
                    .font(.caption)

                HStack {
                    if item.dueDate != nil {
                        Button("Clear", role: .destructive) {
                            var updated = item
                            updated.dueDate = nil
                            updated.hasTime = false
                            store.saveItem(updated)
                            showPicker = false
                        }
                        .buttonStyle(.borderless)
                    }
                    Spacer()
                    Button("Apply") {
                        applyDate(draftDate, hasTime: draftHasTime)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                }
            }
            .padding(12)
            .frame(width: 260)
        }
    }

    private func quickDateButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .font(.caption.weight(.medium))
            .buttonStyle(.bordered)
            .controlSize(.small)
    }

    private func applyDate(_ date: Date, hasTime: Bool) {
        var updated = item
        updated.dueDate = date
        updated.hasTime = hasTime
        store.saveItem(updated)
        showPicker = false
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

    @State private var textDraft: String = ""
    @State private var didSyncDraft = false
    @State private var showDatePopover = false
    @State private var dateDraft: Date = Date()
    @State private var showMultiSelectPopover = false
    @State private var showURLPopover = false
    @State private var urlDraft: String = ""
    @FocusState private var isInputFocused: Bool
    @FocusState private var isURLFieldFocused: Bool

    private var currentValue: PropertyValue? {
        item.propertyValues[schema.id]
    }

    var body: some View {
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
            if !isInputFocused && !isURLFieldFocused {
                syncDrafts()
            }
        }
        .onChange(of: isInputFocused) { wasFocused, isFocused in
            if wasFocused && !isFocused {
                commitInlineInput()
            }
        }
        .onDisappear {
            commitInlineInput()
        }
    }

    private var textCell: some View {
        TextField("—", text: $textDraft)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .focused($isInputFocused)
            .onSubmit { commitText() }
    }

    private var numberCell: some View {
        TextField("—", text: $textDraft)
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .padding(.horizontal, 10)
            .focused($isInputFocused)
            .onSubmit { commitNumber() }
    }

    private var selectCell: some View {
        let selectedOptionId: UUID? = {
            if case .select(let id) = currentValue { return id }
            return nil
        }()
        let selectedOption = schema.options.first(where: { $0.id == selectedOptionId })

        return Menu {
            Button("Clear") {
                var updated = item
                updated.propertyValues[schema.id] = .select(nil)
                store.saveItem(updated)
            }
            Divider()
            ForEach(schema.options) { opt in
                Button {
                    var updated = item
                    updated.propertyValues[schema.id] = .select(opt.id)
                    store.saveItem(updated)
                } label: {
                    HStack {
                        Text(opt.label)
                        if opt.id == selectedOptionId {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack {
                if let opt = selectedOption {
                    Text(opt.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(wsHex: opt.colorHex))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color(wsHex: opt.colorHex).opacity(0.14), in: Capsule())
                        .lineLimit(1)
                } else {
                    Text("Select…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
        }
        .menuStyle(.borderlessButton)
        .padding(.horizontal, 8)
    }

    private var multiSelectCell: some View {
        let selectedIds: [UUID] = {
            if case .multiSelect(let ids) = currentValue { return ids }
            return []
        }()
        let selectedOptions = schema.options.filter { selectedIds.contains($0.id) }

        return Button {
            showMultiSelectPopover = true
        } label: {
            HStack(spacing: 4) {
                if selectedOptions.isEmpty {
                    Text("Add tags…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(selectedOptions.prefix(2)) { opt in
                        Text(opt.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color(wsHex: opt.colorHex))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(wsHex: opt.colorHex).opacity(0.14), in: Capsule())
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
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showMultiSelectPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(schema.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if schema.options.isEmpty {
                    Text("No options defined in schema.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(schema.options) { opt in
                        let isOn = selectedIds.contains(opt.id)
                        Button {
                            var next = selectedIds
                            if let idx = next.firstIndex(of: opt.id) {
                                next.remove(at: idx)
                            } else {
                                next.append(opt.id)
                            }
                            var updated = item
                            updated.propertyValues[schema.id] = .multiSelect(next)
                            store.saveItem(updated)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(isOn ? Color(wsHex: opt.colorHex) : .secondary)
                                Text(opt.label)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color(wsHex: opt.colorHex))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color(wsHex: opt.colorHex).opacity(0.14), in: Capsule())
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(10)
            .frame(width: 210)
        }
    }

    private var dateCell: some View {
        let existingDate: Date? = {
            if case .date(let d) = currentValue { return d }
            return nil
        }()

        return Button {
            dateDraft = existingDate ?? Date()
            showDatePopover = true
        } label: {
            HStack {
                if let d = existingDate {
                    Text(NotionSurfaceStyle.shortDateText(d))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                } else {
                    Text("Set date")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showDatePopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                DatePicker("Date", selection: $dateDraft, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                HStack {
                    if existingDate != nil {
                        Button("Clear", role: .destructive) {
                            var updated = item
                            updated.propertyValues[schema.id] = .date(nil)
                            store.saveItem(updated)
                            showDatePopover = false
                        }
                        .buttonStyle(.borderless)
                    }
                    Spacer()
                    Button("Set") {
                        var updated = item
                        updated.propertyValues[schema.id] = .date(dateDraft)
                        store.saveItem(updated)
                        showDatePopover = false
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                }
            }
            .padding(12)
            .frame(width: 250)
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

                Spacer(minLength: 2)

                Button {
                    urlDraft = rawURL
                    showURLPopover = true
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    urlDraft = rawURL
                    showURLPopover = true
                } label: {
                    HStack {
                        Text("Add URL…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .popover(isPresented: $showURLPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(schema.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("https://example.com", text: $urlDraft)
                    .textFieldStyle(.roundedBorder)
                    .focused($isURLFieldFocused)
                    .onSubmit { saveURL(closePopover: true) }
                    .onChange(of: isURLFieldFocused) { wasFocused, isFocused in
                        if wasFocused && !isFocused && showURLPopover {
                            saveURL(closePopover: false)
                        }
                    }
                HStack {
                    if !rawURL.isEmpty {
                        Button("Clear", role: .destructive) {
                            var updated = store.allItems.first(where: { $0.id == item.id }) ?? item
                            updated.propertyValues.removeValue(forKey: schema.id)
                            urlDraft = ""
                            store.saveItem(updated)
                            showURLPopover = false
                        }
                        .buttonStyle(.borderless)
                    }
                    Spacer()
                    Button("Save") { saveURL(closePopover: true) }
                        .buttonStyle(.borderedProminent)
                        .tint(accentColor)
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

    @State private var name: String = ""
    @State private var type: PropertyType = .text
    @State private var options: [PropertyOption] = []
    @State private var newOptionLabel: String = ""
    @State private var newOptionColorHex: String = "#007AFF"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Custom Property")
                .font(.headline)

            TextField("Property name (e.g. Owner, Effort, Status)", text: $name)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 6) {
                Text("Type")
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
                                Text(pt.displayName)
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
                    }
                }
            }

            if type == .select || type == .multiSelect {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Option Pills")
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
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color(wsHex: opt.colorHex).opacity(0.15), in: Capsule())
                                }
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        TextField("Add option label…", text: $newOptionLabel)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { appendOption() }
                        Button("Add") { appendOption() }
                            .buttonStyle(.bordered)
                            .disabled(newOptionLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("Create Property") {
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
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 300)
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
