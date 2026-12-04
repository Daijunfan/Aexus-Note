import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

/// Trello-style Light Paper Kanban Board synced in real time with `WorkspaceStore`.
/// Supports native cross-column drag-and-drop, 1-click stage transitions, WIP limit alerts,
/// inline card/column creation, and lockstep completion toggling with linked Note checklists.
public struct KanbanBoardView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color
    private let queriedItems: [WorkspaceItem]?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var draggingItemId: UUID? = nil
    @State private var activeDropTargetCount: Int = 0
    @State private var isAddingColumn: Bool = false
    @State private var newColumnName: String = ""
    @State private var newColumnColorHex: String = "#007AFF"
    @State private var newColumnIsCompleted: Bool = false
    @State private var addColumnFocusToken: Int = 0
    @State private var isAddColumnInputFocused: Bool = false
    @State private var isHoveringAddColumn: Bool = false

    public init(
        store: WorkspaceStore,
        database: WorkspaceDatabase,
        compact: Bool = false,
        accentColor: Color,
        queriedItems: [WorkspaceItem]? = nil
    ) {
        self.store = store
        self.database = database
        self.compact = compact
        self.accentColor = accentColor
        self.queriedItems = queriedItems
    }

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    private var sortedColumns: [KanbanColumn] {
        liveDatabase.sortedColumns
    }

    private var databaseItems: [WorkspaceItem] {
        queriedItems ?? store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact)
    }

    public var body: some View {
        let _ = l10n.language
        let columns = sortedColumns
        let itemsByColumn = Dictionary(grouping: databaseItems, by: \.columnId)
        return GeometryReader { viewport in
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                HStack(alignment: .top, spacing: compact ? 10 : 14) {
                    ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                        KanbanColumnView(
                            store: store,
                            database: liveDatabase,
                            column: column,
                            columnIndex: index,
                            totalColumns: columns.count,
                            items: itemsByColumn[column.id, default: []],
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
                .frame(minHeight: viewport.size.height, alignment: .topLeading)
            }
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
                    Text(L10n.t("新建列", "New Column"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 0) {
                        #if canImport(AppKit)
                        WorkspaceCommitTextField(
                            text: $newColumnName,
                            placeholder: L10n.t("列名称…", "Column name..."),
                            font: .systemFont(ofSize: 13, weight: .regular),
                            focusToken: addColumnFocusToken,
                            onFocusChange: { isAddColumnInputFocused = $0 },
                            onCancel: { resetAddColumn() },
                            onSubmit: { commitAddColumn() }
                        )
                        .frame(height: 19)
                        #else
                        TextField(L10n.t("列名称…", "Column name..."), text: $newColumnName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .onSubmit { commitAddColumn() }
                        #endif
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(isAddColumnInputFocused ? accentColor.opacity(0.6) : WorkspaceSurfacePalette.border(colorScheme), lineWidth: 1)
                    )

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
                            .workspacePointingHand()
                            .help(WorkspaceDesignTokens.localizedStageColorName(swatch.name))
                        }
                    }

                    HStack(spacing: 8) {
                        WorkspaceCapsuleSwitch(
                            label: L10n.t("设为已完成阶段", "Mark as Completed stage"),
                            isOn: $newColumnIsCompleted,
                            accentColor: accentColor
                        )
                        Text(L10n.t("设为已完成阶段", "Mark as Completed stage"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        Button(L10n.t("添加列", "Add Column")) {
                            commitAddColumn()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6))
                        .workspacePointingHand()

                        Button(L10n.t("取消", "Cancel")) {
                            resetAddColumn()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .workspacePointingHand()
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
                    addColumnFocusToken &+= 1
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L10n.t("添加列", "Add Column"))
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(isHoveringAddColumn ? .primary : .secondary)
                    .frame(width: compact ? 168 : 210, height: 40)
                    .background(
                        WorkspaceSurfacePalette.column(colorScheme).opacity(isHoveringAddColumn ? 0.95 : 0.75),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(
                                isHoveringAddColumn ? accentColor.opacity(0.45) : WorkspaceSurfacePalette.border(colorScheme),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringAddColumn = hovering
                    }
                }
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
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isDropTargeted: Bool = false
    @State private var isAddingCard: Bool = false
    @State private var newCardTitle: String = ""
    @State private var isRenamingColumn: Bool = false
    @State private var renameDraft: String = ""
    @State private var renameColumnFocusToken: Int = 0
    @State private var addCardFocusToken: Int = 0
    @State private var isAddCardInputFocused: Bool = false
    @State private var isHoveringAddCard: Bool = false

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
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 0) {
            columnHeader
                .padding(.horizontal, 12)
                .padding(.top, 11)
                .padding(.bottom, 9)

            Rectangle()
                .fill(WorkspaceSurfacePalette.hairline(colorScheme))
                .frame(height: 1)

            LazyVStack(alignment: .leading, spacing: compact ? 7 : 9) {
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
                HStack(spacing: 0) {
                    #if canImport(AppKit)
                    WorkspaceCommitTextField(
                        text: $renameDraft,
                        placeholder: L10n.t("列名称", "Column name"),
                        font: .systemFont(ofSize: 13, weight: .semibold),
                        focusToken: renameColumnFocusToken,
                        onFocusChange: { focused in
                            if !focused {
                                commitColumnRename()
                            }
                        },
                        onCancel: {
                            isRenamingColumn = false
                            renameDraft = column.name
                        },
                        onSubmit: {
                            commitColumnRename()
                        }
                    )
                    .frame(height: 18)
                    #else
                    TextField(L10n.t("列名称", "Column name"), text: $renameDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .onSubmit { commitColumnRename() }
                    #endif
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 5))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(accentColor.opacity(0.6), lineWidth: 1)
                )

                Button {
                    commitColumnRename()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
            } else {
                Text(column.localizedDisplayName)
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
            .help(isOverWipLimit ? L10n.t("已超出在制品上限", "WIP limit exceeded") : L10n.t("列内卡片数", "Cards in column"))

            if column.isCompletedStage {
                HStack(spacing: 2) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                    Text(L10n.t("完成", "Done"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color(wsHex: "#34C759"))
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2)
                .background(Color(wsHex: "#34C759").opacity(0.12), in: Capsule())
            }

            Spacer(minLength: 4)

            WorkspacePopoverDropdown(
                minMenuWidth: 234,
                maxMenuWidth: 254,
                maxMenuHeight: 430
            ) { isOpen in
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isOpen ? .primary : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isOpen ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } content: { dismiss in
                WorkspaceDropdownRow(
                    title: L10n.t("重命名列", "Rename Column"),
                    systemImage: "pencil",
                    accentColor: accentColor
                ) {
                    dismiss()
                    renameDraft = column.name
                    isRenamingColumn = true
                    renameColumnFocusToken &+= 1
                }

                WorkspaceDropdownRow(
                    title: column.isCompletedStage ? L10n.t("取消已完成阶段标记", "Unmark Completed Stage") : L10n.t("设为已完成阶段", "Mark as Completed Stage"),
                    systemImage: column.isCompletedStage ? "checkmark.circle.fill" : "checkmark.circle",
                    iconColor: column.isCompletedStage ? WorkspaceDesignTokens.completedColor : nil,
                    isSelected: column.isCompletedStage,
                    accentColor: accentColor
                ) {
                    var updated = column
                    updated.isCompletedStage.toggle()
                    store.updateColumn(databaseId: database.id, column: updated)
                    dismiss()
                }

                WorkspaceDropdownDivider()
                WorkspaceDropdownSectionHeader(L10n.t("列颜色", "Column Color"))

                HStack(spacing: 6) {
                    ForEach(WorkspaceSurfacePalette.stageColorSwatches, id: \.hex) { swatch in
                        let isSelectedSwatch = column.colorHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                        let swatchColor = NotionSurfaceStyle.adaptiveColor(forHex: swatch.hex, scheme: colorScheme)
                        Button {
                            var updated = column
                            updated.colorHex = swatch.hex
                            store.updateColumn(databaseId: database.id, column: updated)
                        } label: {
                            Circle()
                                .fill(swatchColor)
                                .frame(width: 15, height: 15)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white, lineWidth: isSelectedSwatch ? 2 : 0)
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(swatchColor, lineWidth: isSelectedSwatch ? 1 : 0)
                                        .padding(-1.5)
                                )
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .help(WorkspaceDesignTokens.localizedStageColorName(swatch.name))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)

                WorkspaceDropdownSectionHeader(L10n.t("在制品上限 (WIP)", "WIP Limit"))

                HStack(spacing: 4) {
                    let wipOptions: [(label: String, limit: Int?)] = [
                        (L10n.t("关闭", "Off"), nil), ("1", 1), ("2", 2), ("3", 3), ("5", 5), ("8", 8), ("10", 10)
                    ]
                    ForEach(wipOptions, id: \.label) { opt in
                        let isChosen = column.wipLimit == opt.limit
                        Button {
                            var updated = column
                            updated.wipLimit = opt.limit
                            store.updateColumn(databaseId: database.id, column: updated)
                        } label: {
                            Text(opt.label)
                                .font(.system(size: 10.5, weight: isChosen ? .bold : .medium, design: .rounded))
                                .foregroundStyle(isChosen ? Color.white : .secondary)
                                .padding(.horizontal, 6.5)
                                .frame(height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                        .fill(isChosen ? accentColor : WorkspaceDesignTokens.subtleFill(colorScheme))
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)

                WorkspaceDropdownDivider()

                WorkspaceDropdownRow(
                    title: L10n.t("向左移动", "Move Left"),
                    systemImage: "arrow.left",
                    isDisabled: columnIndex <= 0,
                    accentColor: accentColor
                ) {
                    dismiss()
                    onMoveColumn(-1)
                }

                WorkspaceDropdownRow(
                    title: L10n.t("向右移动", "Move Right"),
                    systemImage: "arrow.right",
                    isDisabled: columnIndex >= totalColumns - 1,
                    accentColor: accentColor
                ) {
                    dismiss()
                    onMoveColumn(1)
                }

                WorkspaceDropdownDivider()

                WorkspaceDropdownRow(
                    title: L10n.t("删除列", "Delete Column"),
                    systemImage: "trash",
                    isDestructive: true,
                    isDisabled: totalColumns <= 1,
                    accentColor: accentColor
                ) {
                    dismiss()
                    store.deleteColumn(databaseId: database.id, columnId: column.id)
                }
            }
        }
    }

    private func commitColumnRename() {
        guard isRenamingColumn else { return }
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
            Text(isDropTargeted ? L10n.t("拖放卡片到此处", "Drop card here") : L10n.t("暂无卡片", "No cards"))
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
                    HStack(spacing: 0) {
                        #if canImport(AppKit)
                        WorkspaceCommitTextField(
                            text: $newCardTitle,
                            placeholder: L10n.t("输入卡片标题…", "Enter a title for this card..."),
                            font: .systemFont(ofSize: 12.5, weight: .regular),
                            focusToken: addCardFocusToken,
                            onFocusChange: { isAddCardInputFocused = $0 },
                            onCancel: {
                                isAddingCard = false
                                newCardTitle = ""
                                isAddCardInputFocused = false
                            },
                            onSubmit: {
                                commitAddCard()
                            }
                        )
                        .frame(height: 18)
                        #else
                        TextField(L10n.t("输入卡片标题…", "Enter a title for this card..."), text: $newCardTitle)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .onSubmit { commitAddCard() }
                        #endif
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isAddCardInputFocused ? accentColor.opacity(0.65) : accentColor.opacity(0.45), lineWidth: 1)
                    )

                    HStack(spacing: 8) {
                        Button(L10n.t("添加卡片", "Add Card")) {
                            commitAddCard()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 6))
                        .workspacePointingHand()

                        Button(L10n.t("取消", "Cancel")) {
                            isAddingCard = false
                            newCardTitle = ""
                            isAddCardInputFocused = false
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .workspacePointingHand()
                    }
                }
            } else {
                Button {
                    isAddingCard = true
                    addCardFocusToken &+= 1
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(L10n.t("添加卡片", "Add card"))
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(isHoveringAddCard ? .primary : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isHoveringAddCard ? WorkspaceSurfacePalette.hover(colorScheme) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringAddCard = hovering
                    }
                }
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
        addCardFocusToken &+= 1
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
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false
    @State private var isDropTargeted: Bool = false
    @State private var isMoveMenuOpen: Bool = false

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
        let _ = l10n.language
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
                        .workspacePointingHand()
                        .padding(.top, 1.5)
                        .help(item.isCompleted ? L10n.t("标记为未完成", "Mark as incomplete") : L10n.t("标记为已完成", "Mark as completed"))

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
                                .workspacePointingHand()
                                .help(item.isFlagged ? L10n.t("取消标旗", "Remove flag") : L10n.t("标旗卡片", "Flag card"))
                            }

                            if isHovering || isMoveMenuOpen {
                                WorkspacePopoverDropdown(
                                    isPresented: $isMoveMenuOpen,
                                    minMenuWidth: 184,
                                    maxMenuWidth: 240
                                ) { isOpen in
                                    Image(systemName: "arrow.right.circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(isOpen ? accentColor : .secondary)
                                } content: { dismiss in
                                    WorkspaceDropdownSectionHeader(L10n.t("移动到阶段", "Move to Stage"))
                                    ForEach(database.sortedColumns) { targetColumn in
                                        WorkspaceDropdownRow(
                                            title: targetColumn.localizedDisplayName,
                                            dotColor: NotionSurfaceStyle.adaptiveColor(
                                                forHex: targetColumn.colorHex,
                                                scheme: colorScheme
                                            ),
                                            isSelected: targetColumn.id == item.columnId,
                                            accentColor: accentColor
                                        ) {
                                            store.moveItemToColumn(itemId: item.id, columnId: targetColumn.id)
                                            dismiss()
                                        }
                                    }
                                }
                                .help(L10n.t("移动到其他列", "Move to column"))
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
            .clipShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                    .stroke(
                        isHovering
                            ? accentColor.opacity(0.45)
                            : WorkspaceSurfacePalette.border(colorScheme),
                        lineWidth: 1
                    )
            )
            .shadow(
                color: WorkspaceSurfacePalette.cardShadow(colorScheme).opacity(isHovering ? 1.65 : 1.0),
                radius: isHovering ? 7.5 : 2,
                x: 0,
                y: isHovering ? 3 : 1
            )
            .offset(y: (isHovering && draggingItemId == nil) ? -1.5 : 0)
            .scaleEffect((isHovering && draggingItemId == nil) ? 1.006 : 1.0)
            .opacity(draggingItemId == item.id ? 0.55 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
            .workspacePointingHand()
            .onTapGesture {
                store.openItemDetail(item)
            }
            .onHover { hovering in
                withAnimation(AexusMotion.microHover) {
                    isHovering = hovering
                }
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
                cardContextMenu()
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
                        Text(L10n.t("笔记", "Note"))
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help(L10n.t("打开关联笔记", "Open linked note"))
            }
        }
    }

    // MARK: - Card Context Menu

    @ViewBuilder
    private func cardContextMenu() -> some View {
        Button {
            store.openItemDetail(item)
        } label: {
            Label(L10n.t("打开详情", "Open Details"), systemImage: "info.circle")
        }

        Button {
            store.toggleItemCompleted(id: item.id)
        } label: {
            Label(
                item.isCompleted ? L10n.t("标记为未完成", "Mark as Incomplete") : L10n.t("标记为已完成", "Mark as Completed"),
                systemImage: item.isCompleted ? "circle" : "checkmark.circle"
            )
        }

        Button {
            var updated = item
            updated.isFlagged.toggle()
            store.saveItem(updated)
        } label: {
            Label(item.isFlagged ? L10n.t("取消标旗", "Unflag") : L10n.t("标旗", "Flag"), systemImage: item.isFlagged ? "flag.slash" : "flag")
        }

        Menu(L10n.t("移动到…", "Move to…")) {
            ForEach(database.sortedColumns) { targetColumn in
                Button {
                    store.moveItemToColumn(itemId: item.id, columnId: targetColumn.id)
                } label: {
                    if targetColumn.id == item.columnId {
                        Label(targetColumn.localizedDisplayName, systemImage: "checkmark")
                    } else {
                        Text(targetColumn.localizedDisplayName)
                    }
                }
            }
        }

        Menu(L10n.t("优先级", "Priority")) {
            ForEach(TaskPriority.allCases, id: \.self) { level in
                Button {
                    var updated = item
                    updated.priority = level
                    store.saveItem(updated)
                } label: {
                    if item.priority == level {
                        Label(level.localizedDisplayName, systemImage: "checkmark")
                    } else {
                        Text(level.localizedDisplayName)
                    }
                }
            }
        }

        if let noteId = item.linkedNoteId {
            Divider()
            Button {
                store.onOpenLinkedNote?(noteId)
            } label: {
                Label(L10n.t("打开关联笔记", "Open Linked Note"), systemImage: "doc.text")
            }
        }

        Divider()

        Button(role: .destructive) {
            store.deleteItem(id: item.id)
        } label: {
            Label(L10n.t("删除卡片", "Delete Card"), systemImage: "trash")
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
