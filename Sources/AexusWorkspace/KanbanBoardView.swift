import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

/// Trello-style Light Paper Kanban Board synced in real time with `WorkspaceStore`.
/// Supports native cross-column drag-and-drop, 1-click stage transitions, WIP limit alerts,
/// inline card/column creation, and lockstep completion toggling with Reminders and linked Note checklists.
public struct KanbanBoardView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @State private var draggingItemId: UUID? = nil
    @State private var activeDropTargetCount: Int = 0
    @State private var isAddingColumn: Bool = false
    @State private var newColumnName: String = ""
    @State private var newColumnColorHex: String = "#007AFF"
    @State private var newColumnIsCompleted: Bool = false
    @FocusState private var isAddColumnFocused: Bool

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

    private var sortedColumns: [KanbanColumn] {
        liveDatabase.sortedColumns
    }

    private var databaseItems: [WorkspaceItem] {
        store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact)
    }

    private func items(in column: KanbanColumn) -> [WorkspaceItem] {
        databaseItems.filter { $0.columnId == column.id }
    }

    public var body: some View {
        ScrollView([.horizontal, .vertical], showsIndicators: true) {
            HStack(alignment: .top, spacing: compact ? 10 : 14) {
                ForEach(Array(sortedColumns.enumerated()), id: \.element.id) { index, column in
                    KanbanColumnView(
                        store: store,
                        database: liveDatabase,
                        column: column,
                        columnIndex: index,
                        totalColumns: sortedColumns.count,
                        items: items(in: column),
                        compact: compact,
                        accentColor: accentColor,
                        draggingItemId: $draggingItemId,
                        activeDropTargetCount: $activeDropTargetCount,
                        onMoveColumn: { delta in
                            moveColumn(at: index, delta: delta)
                        }
                    )
                }

                addColumnSlot
            }
            .padding(.horizontal, compact ? 10 : 18)
            .padding(.vertical, compact ? 10 : 16)
        }
        .background(WorkspaceSurfacePalette.canvas(colorScheme))
        .onDrop(
            of: [.plainText],
            delegate: KanbanBoardResetDropDelegate(
                draggingItemId: $draggingItemId,
                activeDropTargetCount: $activeDropTargetCount
            )
        )
        .onContinuousHover { phase in
            if case .active = phase, draggingItemId != nil {
                #if canImport(AppKit)
                guard NSEvent.pressedMouseButtons == 0 else { return }
                #endif
                draggingItemId = nil
                activeDropTargetCount = 0
            }
        }
        .onDisappear {
            draggingItemId = nil
            activeDropTargetCount = 0
        }
    }

    // MARK: - Add Column Slot

    private var addColumnSlot: some View {
        Group {
            if isAddingColumn {
                VStack(alignment: .leading, spacing: 10) {
                    Text("New Column")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)

                    TextField("Column name...", text: $newColumnName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($isAddColumnFocused)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(isAddColumnFocused ? accentColor.opacity(0.6) : WorkspaceSurfacePalette.border(colorScheme), lineWidth: 1)
                        )
                        .onAppear {
                            DispatchQueue.main.async {
                                isAddColumnFocused = true
                            }
                        }
                        .onSubmit {
                            commitAddColumn()
                        }
                        .onExitCommand {
                            resetAddColumn()
                        }

                    // Swatch picker
                    HStack(spacing: 6) {
                        ForEach(Array(WorkspaceSurfacePalette.stageColorSwatches.prefix(7)), id: \.hex) { swatch in
                            Button {
                                newColumnColorHex = swatch.hex
                            } label: {
                                Circle()
                                    .fill(Color(wsHex: swatch.hex))
                                    .frame(width: 16, height: 16)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(.white, lineWidth: newColumnColorHex == swatch.hex ? 2 : 0)
                                    )
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                Color(wsHex: swatch.hex),
                                                lineWidth: newColumnColorHex == swatch.hex ? 1 : 0
                                            )
                                            .padding(-1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(swatch.name)
                        }
                    }

                    Toggle(isOn: $newColumnIsCompleted) {
                        Text("Mark as Completed stage")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .toggleStyle(.checkbox)

                    HStack(spacing: 8) {
                        Button("Add Column") {
                            commitAddColumn()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6))

                        Button("Cancel") {
                            resetAddColumn()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(width: compact ? 228 : 264)
                .fixedSize(horizontal: false, vertical: true)
                .background(WorkspaceSurfacePalette.column(colorScheme), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(WorkspaceSurfacePalette.border(colorScheme), lineWidth: 1)
                )
            } else {
                Button {
                    isAddingColumn = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Add Column")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .frame(width: compact ? 168 : 210, height: 40)
                    .background(WorkspaceSurfacePalette.column(colorScheme).opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(
                                WorkspaceSurfacePalette.border(colorScheme),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func commitAddColumn() {
        let trimmed = newColumnName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addColumn(
            databaseId: liveDatabase.id,
            name: trimmed,
            colorHex: newColumnColorHex,
            wipLimit: nil,
            isCompletedStage: newColumnIsCompleted
        )
        resetAddColumn()
    }

    private func resetAddColumn() {
        isAddingColumn = false
        newColumnName = ""
        newColumnColorHex = "#007AFF"
        newColumnIsCompleted = false
    }

    private func moveColumn(at index: Int, delta: Int) {
        let targetIndex = index + delta
        var ordered = sortedColumns
        guard index >= 0, index < ordered.count, targetIndex >= 0, targetIndex < ordered.count else {
            return
        }
        ordered.swapAt(index, targetIndex)
        var updatedDb = liveDatabase
        updatedDb.columns = ordered.enumerated().map { idx, col in
            var copy = col
            copy.sortOrder = idx
            return copy
        }
        store.updateDatabase(updatedDb)
    }
}

// MARK: - Kanban Column View

private struct KanbanColumnView: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let column: KanbanColumn
    let columnIndex: Int
    let totalColumns: Int
    let items: [WorkspaceItem]
    let compact: Bool
    let accentColor: Color
    @Binding var draggingItemId: UUID?
    @Binding var activeDropTargetCount: Int
    let onMoveColumn: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDropTargeted: Bool = false
    @State private var isAddingCard: Bool = false
    @State private var newCardTitle: String = ""
    @State private var isRenamingColumn: Bool = false
    @State private var renameDraft: String = ""
    @FocusState private var isAddCardFocused: Bool

    private var columnColor: Color {
        Color(wsHex: column.colorHex)
    }

    private var isOverWipLimit: Bool {
        guard let limit = column.wipLimit else { return false }
        return items.count > limit
    }

    private var columnWidth: CGFloat {
        compact ? 232 : 278
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            columnHeader
                .padding(.horizontal, 12)
                .padding(.top, 11)
                .padding(.bottom, 9)

            Rectangle()
                .fill(WorkspaceSurfacePalette.hairline(colorScheme))
                .frame(height: 1)

            // Cards vertical stream (eager VStack avoids nested-lazy stale column heights when adding/expanding cards)
            VStack(alignment: .leading, spacing: compact ? 7 : 9) {
                if items.isEmpty {
                    emptyColumnPlaceholder
                } else {
                    ForEach(items) { item in
                        KanbanCardView(
                            store: store,
                            database: database,
                            columnId: column.id,
                            item: item,
                            compact: compact,
                            accentColor: accentColor,
                            draggingItemId: $draggingItemId,
                            activeDropTargetCount: $activeDropTargetCount
                        )
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: compact ? 74 : 96, alignment: .top)
            .contentShape(Rectangle())
            .onDrop(
                of: [.plainText],
                delegate: KanbanItemDropDelegate(
                    isTargeted: $isDropTargeted,
                    draggingItemId: $draggingItemId,
                    activeDropTargetCount: $activeDropTargetCount,
                    store: store,
                    databaseId: database.id,
                    columnId: column.id,
                    insertBeforeItemId: nil,
                    compact: compact
                )
            )

            // Inline "+ Add card" composer
            addCardFooter
                .padding(.horizontal, 9)
                .padding(.bottom, 9)
                .padding(.top, 2)
        }
        .frame(width: columnWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            isDropTargeted
                ? accentColor.opacity(colorScheme == .dark ? 0.14 : 0.08)
                : WorkspaceSurfacePalette.column(colorScheme),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    isDropTargeted
                        ? accentColor.opacity(0.65)
                        : (isOverWipLimit ? Color(wsHex: "#FF9500").opacity(0.65) : WorkspaceSurfacePalette.border(colorScheme)),
                    lineWidth: isDropTargeted ? 1.5 : 1
                )
        )
    }

    // MARK: - Column Header

    private var columnHeader: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(columnColor)
                .frame(width: 8, height: 8)

            if isRenamingColumn {
                TextField("Column name", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(accentColor.opacity(0.6), lineWidth: 1)
                    )
                    .onSubmit {
                        commitColumnRename()
                    }

                Button {
                    commitColumnRename()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
            } else {
                Text(column.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            // Count + WIP Limit Badge
            HStack(spacing: 3) {
                if isOverWipLimit {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                }
                if let limit = column.wipLimit {
                    Text("\(items.count)/\(limit)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                } else {
                    Text("\(items.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(isOverWipLimit ? Color(wsHex: "#FF3B30") : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                isOverWipLimit
                    ? Color(wsHex: "#FF3B30").opacity(0.13)
                    : WorkspaceSurfacePalette.chipFill(colorScheme),
                in: Capsule()
            )
            .help(isOverWipLimit ? "WIP limit exceeded" : "Cards in column")

            if column.isCompletedStage {
                HStack(spacing: 2) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                    Text("Done")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color(wsHex: "#34C759"))
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2)
                .background(Color(wsHex: "#34C759").opacity(0.12), in: Capsule())
            }

            Spacer(minLength: 4)

            Menu {
                Button {
                    renameDraft = column.name
                    isRenamingColumn = true
                } label: {
                    Label("Rename Column", systemImage: "pencil")
                }

                Button {
                    var updated = column
                    updated.isCompletedStage.toggle()
                    store.updateColumn(databaseId: database.id, column: updated)
                } label: {
                    Label(
                        column.isCompletedStage ? "Unmark Completed Stage" : "Mark as Completed Stage",
                        systemImage: column.isCompletedStage ? "checkmark.circle.fill" : "checkmark.circle"
                    )
                }

                Menu("Column Color") {
                    ForEach(WorkspaceSurfacePalette.stageColorSwatches, id: \.hex) { swatch in
                        Button {
                            var updated = column
                            updated.colorHex = swatch.hex
                            store.updateColumn(databaseId: database.id, column: updated)
                        } label: {
                            if column.colorHex.caseInsensitiveCompare(swatch.hex) == .orderedSame {
                                Label(swatch.name, systemImage: "checkmark")
                            } else {
                                Text(swatch.name)
                            }
                        }
                    }
                }

                Menu("WIP Limit") {
                    Button {
                        var updated = column
                        updated.wipLimit = nil
                        store.updateColumn(databaseId: database.id, column: updated)
                    } label: {
                        if column.wipLimit == nil {
                            Label("No Limit", systemImage: "checkmark")
                        } else {
                            Text("No Limit")
                        }
                    }
                    Divider()
                    ForEach([1, 2, 3, 5, 8, 10], id: \.self) { limit in
                        Button {
                            var updated = column
                            updated.wipLimit = limit
                            store.updateColumn(databaseId: database.id, column: updated)
                        } label: {
                            if column.wipLimit == limit {
                                Label("Max \(limit) cards", systemImage: "checkmark")
                            } else {
                                Text("Max \(limit) cards")
                            }
                        }
                    }
                }

                Divider()

                Button {
                    onMoveColumn(-1)
                } label: {
                    Label("Move Left", systemImage: "arrow.left")
                }
                .disabled(columnIndex <= 0)

                Button {
                    onMoveColumn(1)
                } label: {
                    Label("Move Right", systemImage: "arrow.right")
                }
                .disabled(columnIndex >= totalColumns - 1)

                Divider()

                Button(role: .destructive) {
                    store.deleteColumn(databaseId: database.id, columnId: column.id)
                } label: {
                    Label("Delete Column", systemImage: "trash")
                }
                .disabled(totalColumns <= 1)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func commitColumnRename() {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != column.name {
            var updated = column
            updated.name = trimmed
            store.updateColumn(databaseId: database.id, column: updated)
        }
        isRenamingColumn = false
    }

    // MARK: - Empty Column Placeholder

    private var emptyColumnPlaceholder: some View {
        VStack(spacing: 4) {
            Text(isDropTargeted ? "Drop card here" : "No cards")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isDropTargeted ? accentColor : .secondary.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .frame(height: compact ? 52 : 68)
        .background(
            isDropTargeted
                ? accentColor.opacity(0.08)
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                    isDropTargeted ? accentColor.opacity(0.45) : WorkspaceSurfacePalette.hairline(colorScheme),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
        )
    }

    // MARK: - Inline Add Card Composer

    private var addCardFooter: some View {
        Group {
            if isAddingCard {
                VStack(alignment: .leading, spacing: 7) {
                    TextField("Enter a title for this card...", text: $newCardTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .focused($isAddCardFocused)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(accentColor.opacity(0.55), lineWidth: 1)
                        )
                        .onAppear {
                            DispatchQueue.main.async {
                                isAddCardFocused = true
                            }
                        }
                        .onSubmit {
                            commitAddCard()
                        }
                        .onExitCommand {
                            isAddingCard = false
                            newCardTitle = ""
                            isAddCardFocused = false
                        }

                    HStack(spacing: 8) {
                        Button("Add Card") {
                            commitAddCard()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6))

                        Button("Cancel") {
                            isAddingCard = false
                            newCardTitle = ""
                            isAddCardFocused = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    }
                }
            } else {
                Button {
                    isAddingCard = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Add card")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func commitAddCard() {
        let trimmed = newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.createItem(
            inDatabase: database.id,
            title: trimmed,
            columnId: column.id
        )
        newCardTitle = ""
        DispatchQueue.main.async {
            isAddCardFocused = true
        }
    }
}

// MARK: - Kanban Card View

private struct KanbanCardView: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let columnId: UUID
    let item: WorkspaceItem
    let compact: Bool
    let accentColor: Color
    @Binding var draggingItemId: UUID?
    @Binding var activeDropTargetCount: Int

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering: Bool = false
    @State private var isDropTargeted: Bool = false

    private var visibleCardProperties: [DatabasePropertySchema] {
        database.properties.filter(\.isVisibleInCard)
    }

    private var isOverdue: Bool {
        item.isOverdue()
    }

    private var hasFooterMetadata: Bool {
        item.priority != .none
            || item.dueDate != nil
            || !item.subtasks.isEmpty
            || item.linkedNoteId != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isDropTargeted {
                Capsule()
                    .fill(accentColor)
                    .frame(height: 3)
                    .padding(.bottom, 5)
            }

            VStack(alignment: .leading, spacing: 0) {
                // Optional top cover strip
                if let coverHex = item.coverColorHex,
                   !coverHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Rectangle()
                        .fill(Color(wsHex: coverHex))
                        .frame(height: 5)
                }

                VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                    // Header: Checkbox + Title + Flag + Quick Move
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            store.toggleItemCompleted(id: item.id)
                        } label: {
                            ZStack {
                                Circle()
                                    .strokeBorder(
                                        item.isCompleted ? accentColor : Color.secondary.opacity(0.45),
                                        lineWidth: 1.5
                                    )
                                    .frame(width: 16, height: 16)

                                if item.isCompleted {
                                    Circle()
                                        .fill(accentColor)
                                        .frame(width: 16, height: 16)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .contentShape(Circle().inset(by: -4))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 1.5)
                        .help(item.isCompleted ? "Mark as incomplete" : "Mark as completed")

                        Text(item.title)
                            .font(.system(size: compact ? 12.5 : 13, weight: .medium))
                            .foregroundStyle(item.isCompleted ? .secondary : .primary)
                            .strikethrough(item.isCompleted, color: .secondary)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 3) {
                            if item.isFlagged || isHovering {
                                Button {
                                    var updated = item
                                    updated.isFlagged.toggle()
                                    store.saveItem(updated)
                                } label: {
                                    Image(systemName: item.isFlagged ? "flag.fill" : "flag")
                                        .font(.system(size: 11))
                                        .foregroundStyle(item.isFlagged ? Color(wsHex: "#FF9500") : .secondary)
                                }
                                .buttonStyle(.plain)
                                .help(item.isFlagged ? "Remove flag" : "Flag card")
                            }

                            if isHovering {
                                Menu {
                                    ForEach(database.sortedColumns) { targetColumn in
                                        Button {
                                            store.moveItemToColumn(itemId: item.id, columnId: targetColumn.id)
                                        } label: {
                                            if targetColumn.id == item.columnId {
                                                Label(targetColumn.name, systemImage: "checkmark")
                                            } else {
                                                Text(targetColumn.name)
                                            }
                                        }
                                    }
                                } label: {
                                    Image(systemName: "arrow.right.circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                .help("Move to column")
                            }
                        }
                    }

                    // Card-visible custom property pills
                    let pills = renderedPropertyPills
                    if !pills.isEmpty {
                        KanbanFlowPillsView(pills: pills)
                    }

                    // Tags
                    if !item.tags.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(Array(item.tags.prefix(3)), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 2)
                                    .background(WorkspaceSurfacePalette.chipFill(colorScheme), in: Capsule())
                            }
                        }
                    }

                    // Subtask Progress Bar
                    if !item.subtasks.isEmpty {
                        subtaskProgressView
                    }

                    // Metadata Footer (Priority, Due Date, Linked Note)
                    if hasFooterMetadata {
                        footerStrip
                    }
                }
                .padding(compact ? 9 : 11)
            }
            .background(WorkspaceSurfacePalette.card(colorScheme))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        isHovering
                            ? accentColor.opacity(0.42)
                            : WorkspaceSurfacePalette.border(colorScheme),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: WorkspaceSurfacePalette.cardShadow(colorScheme).opacity(isHovering ? 1.55 : 1.0),
                radius: isHovering ? 6 : 2,
                x: 0,
                y: isHovering ? 2.5 : 1
            )
            .opacity(draggingItemId == item.id ? 0.55 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture {
                store.openItemDetail(item)
            }
            .onHover { hovering in
                isHovering = hovering
            }
            .onDrag {
                draggingItemId = item.id
                return NSItemProvider(object: item.id.uuidString as NSString)
            }
            .onDrop(
                of: [.plainText],
                delegate: KanbanItemDropDelegate(
                    isTargeted: $isDropTargeted,
                    draggingItemId: $draggingItemId,
                    activeDropTargetCount: $activeDropTargetCount,
                    store: store,
                    databaseId: database.id,
                    columnId: columnId,
                    insertBeforeItemId: item.id,
                    compact: compact
                )
            )
            .contextMenu {
                cardContextMenu
            }
        }
    }

    // MARK: - Custom Property Pills

    private var renderedPropertyPills: [KanbanPillModel] {
        var pills: [KanbanPillModel] = []
        for schema in visibleCardProperties {
            guard let value = item.propertyValues[schema.id] else { continue }
            switch value {
            case .select(let optionId):
                guard let optionId,
                      let opt = schema.options.first(where: { $0.id == optionId }) else { continue }
                pills.append(KanbanPillModel(id: "\(schema.id)-\(opt.id)", text: opt.label, colorHex: opt.colorHex))
            case .multiSelect(let optionIds):
                for optId in optionIds.prefix(3) {
                    if let opt = schema.options.first(where: { $0.id == optId }) {
                        pills.append(KanbanPillModel(id: "\(schema.id)-\(opt.id)", text: opt.label, colorHex: opt.colorHex))
                    }
                }
            case .number(let number):
                let formatted = number.rounded() == number ? String(Int(number)) : String(number)
                pills.append(KanbanPillModel(id: "\(schema.id)", text: "\(schema.name): \(formatted)", colorHex: nil))
            case .text(let text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    pills.append(KanbanPillModel(id: "\(schema.id)", text: trimmed, colorHex: nil))
                }
            case .checkbox(let checked):
                if checked {
                    pills.append(KanbanPillModel(id: "\(schema.id)", text: "✓ \(schema.name)", colorHex: "#34C759"))
                }
            case .date(let date):
                if let date {
                    let label = WorkspaceDateFormatting.formattedDueDate(date, hasTime: false)
                    pills.append(KanbanPillModel(id: "\(schema.id)", text: "\(schema.name): \(label)", colorHex: nil))
                }
            case .url(let url):
                let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    pills.append(KanbanPillModel(id: "\(schema.id)", text: schema.name, colorHex: "#007AFF"))
                }
            }
        }
        return pills
    }

    // MARK: - Subtask Progress Bar

    private var subtaskProgressView: some View {
        let total = item.subtasks.count
        let done = item.completedSubtaskCount
        let progress = total > 0 ? CGFloat(done) / CGFloat(total) : 0
        let allDone = total > 0 && done == total

        return HStack(spacing: 6) {
            Image(systemName: "checklist")
                .font(.system(size: 10))
                .foregroundStyle(allDone ? Color(wsHex: "#34C759") : .secondary)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(WorkspaceSurfacePalette.chipFill(colorScheme))
                    Capsule()
                        .fill(allDone ? Color(wsHex: "#34C759") : accentColor)
                        .frame(width: max(0, geo.size.width * progress))
                }
            }
            .frame(height: 4)

            Text("\(done)/\(total)")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(allDone ? Color(wsHex: "#34C759") : .secondary)
        }
    }

    // MARK: - Card Footer Strip

    private var footerStrip: some View {
        HStack(spacing: 6) {
            if item.priority != .none {
                Text(item.priority.badgeText)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(item.priority.swiftUIColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(item.priority.swiftUIColor.opacity(0.12), in: Capsule())
            }

            if let dueDate = item.dueDate {
                let dueLabel = WorkspaceDateFormatting.formattedDueDate(dueDate, hasTime: item.hasTime)
                HStack(spacing: 3) {
                    Image(systemName: item.hasTime ? "clock" : "calendar")
                        .font(.system(size: 9))
                    Text(dueLabel)
                        .font(.system(size: 10.5, weight: isOverdue ? .semibold : .medium))
                }
                .foregroundStyle(isOverdue ? Color(wsHex: "#FF3B30") : .secondary)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2)
                .background(
                    isOverdue
                        ? Color(wsHex: "#FF3B30").opacity(0.11)
                        : WorkspaceSurfacePalette.chipFill(colorScheme),
                    in: Capsule()
                )
            }

            Spacer(minLength: 2)

            if let noteId = item.linkedNoteId {
                Button {
                    store.onOpenLinkedNote?(noteId)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 9.5))
                        Text("Note")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Open linked note")
            }
        }
    }

    // MARK: - Card Context Menu

    @ViewBuilder
    private var cardContextMenu: some View {
        Button {
            store.openItemDetail(item)
        } label: {
            Label("Open Details", systemImage: "info.circle")
        }

        Button {
            store.toggleItemCompleted(id: item.id)
        } label: {
            Label(
                item.isCompleted ? "Mark as Incomplete" : "Mark as Completed",
                systemImage: item.isCompleted ? "circle" : "checkmark.circle"
            )
        }

        Button {
            var updated = item
            updated.isFlagged.toggle()
            store.saveItem(updated)
        } label: {
            Label(item.isFlagged ? "Unflag" : "Flag", systemImage: item.isFlagged ? "flag.slash" : "flag")
        }

        Menu("Move to…") {
            ForEach(database.sortedColumns) { targetColumn in
                Button {
                    store.moveItemToColumn(itemId: item.id, columnId: targetColumn.id)
                } label: {
                    if targetColumn.id == item.columnId {
                        Label(targetColumn.name, systemImage: "checkmark")
                    } else {
                        Text(targetColumn.name)
                    }
                }
            }
        }

        Menu("Priority") {
            ForEach(TaskPriority.allCases, id: \.self) { level in
                Button {
                    var updated = item
                    updated.priority = level
                    store.saveItem(updated)
                } label: {
                    if item.priority == level {
                        Label(level.displayName, systemImage: "checkmark")
                    } else {
                        Text(level.displayName)
                    }
                }
            }
        }

        if let noteId = item.linkedNoteId {
            Divider()
            Button {
                store.onOpenLinkedNote?(noteId)
            } label: {
                Label("Open Linked Note", systemImage: "doc.text")
            }
        }

        Divider()

        Button(role: .destructive) {
            store.deleteItem(id: item.id)
        } label: {
            Label("Delete Card", systemImage: "trash")
        }
    }
}

// MARK: - Property Pill Display Helpers

private struct KanbanPillModel: Identifiable {
    let id: String
    let text: String
    let colorHex: String?
}

private struct KanbanFlowPillsView: View {
    let pills: [KanbanPillModel]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(pills.prefix(4))) { pill in
                if let hex = pill.colorHex {
                    let tint = Color(wsHex: hex)
                    Text(pill.text)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tint.opacity(0.13), in: Capsule())
                } else {
                    Text(pill.text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(WorkspaceSurfacePalette.chipFill(colorScheme), in: Capsule())
                }
            }
        }
    }
}

// MARK: - Drag & Drop Delegate

private struct KanbanBoardResetDropDelegate: DropDelegate {
    @Binding var draggingItemId: UUID?
    @Binding var activeDropTargetCount: Int

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.plainText])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        let activeCountBinding = _activeDropTargetCount
        let draggingBinding = _draggingItemId
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            if activeCountBinding.wrappedValue == 0 {
                draggingBinding.wrappedValue = nil
            }
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingItemId = nil
        activeDropTargetCount = 0
        return false
    }
}

private struct KanbanItemDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    @Binding var draggingItemId: UUID?
    @Binding var activeDropTargetCount: Int
    let store: WorkspaceStore
    let databaseId: UUID
    let columnId: UUID
    let insertBeforeItemId: UUID?
    let compact: Bool

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        if !isTargeted {
            isTargeted = true
            activeDropTargetCount += 1
        }
    }

    func dropExited(info: DropInfo) {
        if isTargeted {
            isTargeted = false
            activeDropTargetCount = max(0, activeDropTargetCount - 1)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        if isTargeted {
            isTargeted = false
            activeDropTargetCount = max(0, activeDropTargetCount - 1)
        }
        let fallbackId = draggingItemId
        draggingItemId = nil

        let targetStore = store
        let targetDatabaseId = databaseId
        let targetColumnId = columnId
        let targetBeforeItemId = insertBeforeItemId
        let isCompact = compact

        guard let provider = info.itemProviders(for: [.plainText]).first else {
            if let fallbackId {
                Task { @MainActor in
                    Self.applyDrop(
                        droppedId: fallbackId,
                        store: targetStore,
                        databaseId: targetDatabaseId,
                        columnId: targetColumnId,
                        insertBeforeItemId: targetBeforeItemId,
                        compact: isCompact
                    )
                }
                return true
            }
            return false
        }

        provider.loadObject(ofClass: NSString.self) { object, _ in
            let parsedId: UUID?
            if let raw = object as? NSString {
                let text = (raw as String).trimmingCharacters(in: .whitespacesAndNewlines)
                parsedId = UUID(uuidString: text)
            } else {
                parsedId = nil
            }
            guard let resolvedId = parsedId ?? fallbackId else { return }
            Task { @MainActor in
                Self.applyDrop(
                    droppedId: resolvedId,
                    store: targetStore,
                    databaseId: targetDatabaseId,
                    columnId: targetColumnId,
                    insertBeforeItemId: targetBeforeItemId,
                    compact: isCompact
                )
            }
        }
        return true
    }

    @MainActor
    private static func applyDrop(
        droppedId: UUID,
        store: WorkspaceStore,
        databaseId: UUID,
        columnId: UUID,
        insertBeforeItemId: UUID?,
        compact: Bool
    ) {
        guard store.allItems.contains(where: { $0.id == droppedId && $0.databaseId == databaseId }) else {
            return
        }

        if let targetId = insertBeforeItemId {
            guard droppedId != targetId else { return }

            let visibleColumnIds = store.items(forDatabase: databaseId, applyCurrentFilters: !compact)
                .filter { $0.columnId == columnId }
                .map(\.id)
            let allColumnIds = store.items(forDatabase: databaseId, applyCurrentFilters: false)
                .filter { $0.columnId == columnId }
                .map(\.id)

            var orderedIds = visibleColumnIds.filter { $0 != droppedId }
            for id in allColumnIds where id != droppedId && !orderedIds.contains(id) {
                orderedIds.append(id)
            }

            if let targetIndex = orderedIds.firstIndex(of: targetId) {
                orderedIds.insert(droppedId, at: targetIndex)
            } else {
                orderedIds.append(droppedId)
            }

            if store.sortKey != .manual || !store.sortAscending {
                store.sortKey = .manual
                store.sortAscending = true
            }

            store.reorderItems(databaseId: databaseId, columnId: columnId, orderedItemIds: orderedIds)
        } else {
            store.moveItemToColumn(itemId: droppedId, columnId: columnId)
        }
    }
}
