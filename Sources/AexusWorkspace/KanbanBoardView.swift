import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

/// Trello-style Light Paper Kanban Board synced in real time with `WorkspaceStore`.
public struct KanbanBoardView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color
    private let queriedItems: [WorkspaceItem]?

    @Environment(\.colorScheme) private var colorScheme
    @State private var draggingItemId: UUID? = nil
    @State private var activeDropTargetCount = 0
    @State private var isAddingColumn = false
    @State private var newColumnName = ""
    @State private var newColumnColorHex = "#007AFF"
    @State private var newColumnIsCompleted = false
    @State private var addColumnFocusToken = 0
    @State private var isAddColumnInputFocused = false
    @State private var isHoveringAddColumn = false

    public init(store: WorkspaceStore, database: WorkspaceDatabase, compact: Bool = false, accentColor: Color, queriedItems: [WorkspaceItem]? = nil) {
        self.store = store; self.database = database; self.compact = compact; self.accentColor = accentColor; self.queriedItems = queriedItems
    }

    private var liveDatabase: WorkspaceDatabase { store.databases.first { $0.id == database.id } ?? database }
    private var sortedColumns: [KanbanColumn] { liveDatabase.sortedColumns }
    private var databaseItems: [WorkspaceItem] { queriedItems ?? store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact) }

    public var body: some View {
        let columns = sortedColumns
        let itemsByColumn = Dictionary(grouping: databaseItems, by: \.columnId)
        GeometryReader { viewport in
            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                HStack(alignment: .top, spacing: compact ? 10 : 14) {
                    ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                        KanbanColumnView(
                            store: store, database: liveDatabase, column: column, columnIndex: index, totalColumns: columns.count,
                            items: itemsByColumn[column.id, default: []], compact: compact, accentColor: accentColor,
                            draggingItemId: $draggingItemId, activeDropTargetCount: $activeDropTargetCount,
                            onMoveColumn: { moveColumn(at: index, delta: $0) }
                        )
                    }
                    addColumnSlot
                }
                .padding(.horizontal, compact ? 10 : 18).padding(.vertical, compact ? 10 : 16)
                .frame(minHeight: viewport.size.height, alignment: .topLeading)
            }
        }
        .background(WorkspaceSurfacePalette.canvas(colorScheme))
        .onDrop(of: [.plainText], delegate: KanbanBoardResetDropDelegate(draggingItemId: $draggingItemId, activeDropTargetCount: $activeDropTargetCount))
        .onContinuousHover { phase in
            if case .active = phase, draggingItemId != nil {
                #if canImport(AppKit)
                guard NSEvent.pressedMouseButtons == 0 else { return }
                #endif
                draggingItemId = nil; activeDropTargetCount = 0
            }
        }
        .onDisappear { draggingItemId = nil; activeDropTargetCount = 0 }
    }

    @ViewBuilder
    private var addColumnSlot: some View {
        if isAddingColumn {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("新建列", "New Column")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                KanbanCommitInput(text: $newColumnName, placeholder: L10n.t("列名称…", "Column name..."), fontSize: 13, height: 19,
                                  focusToken: addColumnFocusToken, onFocusChange: { isAddColumnInputFocused = $0 }, onCancel: resetAddColumn, onSubmit: commitAddColumn)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(isAddColumnInputFocused ? accentColor.opacity(0.6) : WorkspaceSurfacePalette.border(colorScheme), lineWidth: 1))
                KanbanColorSwatchRow(swatches: Array(WorkspaceSurfacePalette.stageColorSwatches.prefix(7)), selectedHex: newColumnColorHex, size: 16, adaptive: false) { newColumnColorHex = $0 }
                HStack(spacing: 8) {
                    WorkspaceCapsuleSwitch(label: L10n.t("设为已完成阶段", "Mark as Completed stage"), isOn: $newColumnIsCompleted, accentColor: accentColor)
                    Text(L10n.t("设为已完成阶段", "Mark as Completed stage")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button(L10n.t("添加列", "Add Column"), action: commitAddColumn).buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(accentColor, in: RoundedRectangle(cornerRadius: 6)).workspacePointingHand()
                    Button(L10n.t("取消", "Cancel"), action: resetAddColumn).buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary).workspacePointingHand()
                }
            }
            .padding(12).frame(width: compact ? 228 : 264).fixedSize(horizontal: false, vertical: true)
            .background(WorkspaceSurfacePalette.column(colorScheme), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(WorkspaceSurfacePalette.border(colorScheme), lineWidth: 1))
        } else {
            Button { isAddingColumn = true; addColumnFocusToken &+= 1 } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                    Text(L10n.t("添加列", "Add Column")).font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(isHoveringAddColumn ? .primary : .secondary).frame(width: compact ? 168 : 210, height: 40)
                .background(WorkspaceSurfacePalette.column(colorScheme).opacity(isHoveringAddColumn ? 0.95 : 0.75), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isHoveringAddColumn ? accentColor.opacity(0.45) : WorkspaceSurfacePalette.border(colorScheme), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringAddColumn = h } }
        }
    }

    private func commitAddColumn() {
        let trimmed = newColumnName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addColumn(databaseId: liveDatabase.id, name: trimmed, colorHex: newColumnColorHex, wipLimit: nil, isCompletedStage: newColumnIsCompleted)
        resetAddColumn()
    }

    private func resetAddColumn() { isAddingColumn = false; newColumnName = ""; newColumnColorHex = "#007AFF"; newColumnIsCompleted = false }

    private func moveColumn(at index: Int, delta: Int) {
        let target = index + delta; var ordered = sortedColumns
        guard ordered.indices.contains(index), ordered.indices.contains(target) else { return }
        ordered.swapAt(index, target)
        var updatedDb = liveDatabase
        updatedDb.columns = ordered.enumerated().map { idx, col in var c = col; c.sortOrder = idx; return c }
        store.updateDatabase(updatedDb)
    }
}

// MARK: - Shared Controls

private struct KanbanCommitInput: View {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 12.5, semibold = false, height: CGFloat = 18, focusToken = 0
    var onFocusChange: ((Bool) -> Void)? = nil, onCancel: (() -> Void)? = nil, onSubmit: () -> Void

    var body: some View {
        #if canImport(AppKit)
        WorkspaceCommitTextField(
            text: $text, placeholder: placeholder, font: .systemFont(ofSize: fontSize, weight: semibold ? .semibold : .regular),
            focusToken: focusToken, onFocusChange: onFocusChange, onCancel: onCancel, onSubmit: onSubmit
        ).frame(height: height)
        #else
        TextField(placeholder, text: $text).textFieldStyle(.plain).font(.system(size: fontSize, weight: semibold ? .semibold : .regular)).onSubmit(onSubmit)
        #endif
    }
}

private struct KanbanColorSwatchRow: View {
    let swatches: [(name: String, hex: String)], selectedHex: String, size: CGFloat, adaptive: Bool, onSelect: (String) -> Void
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        HStack(spacing: 6) {
            ForEach(swatches, id: \.hex) { s in
                let sel = selectedHex.caseInsensitiveCompare(s.hex) == .orderedSame
                let c = adaptive ? NotionSurfaceStyle.adaptiveColor(forHex: s.hex, scheme: colorScheme) : Color(wsHex: s.hex)
                Button { onSelect(s.hex) } label: {
                    Circle().fill(c).frame(width: size, height: size)
                        .overlay(Circle().strokeBorder(.white, lineWidth: sel ? 2 : 0))
                        .overlay(Circle().strokeBorder(c, lineWidth: sel ? 1 : 0).padding(-1.5))
                }.buttonStyle(.plain).workspacePointingHand().help(WorkspaceDesignTokens.localizedStageColorName(s.name))
            }
        }
    }
}

// MARK: - Kanban Column View

private struct KanbanColumnView: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase, column: KanbanColumn, columnIndex: Int, totalColumns: Int
    let items: [WorkspaceItem], compact: Bool, accentColor: Color
    @Binding var draggingItemId: UUID?
    @Binding var activeDropTargetCount: Int
    let onMoveColumn: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isDropTargeted = false
    @State private var isAddingCard = false
    @State private var newCardTitle = ""
    @State private var isRenamingColumn = false
    @State private var renameDraft = ""
    @State private var renameColumnFocusToken = 0
    @State private var addCardFocusToken = 0
    @State private var isAddCardInputFocused = false
    @State private var isHoveringAddCard = false

    private var isOverWipLimit: Bool { column.wipLimit.map { items.count > $0 } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            columnHeader.padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 9)
            Rectangle().fill(WorkspaceSurfacePalette.hairline(colorScheme)).frame(height: 1)
            LazyVStack(alignment: .leading, spacing: compact ? 7 : 9) {
                if items.isEmpty {
                    Text(isDropTargeted ? L10n.t("拖放卡片到此处", "Drop card here") : L10n.t("暂无卡片", "No cards"))
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(isDropTargeted ? accentColor : .secondary.opacity(0.75))
                        .frame(maxWidth: .infinity).frame(height: compact ? 52 : 68)
                        .background(isDropTargeted ? accentColor.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isDropTargeted ? accentColor.opacity(0.45) : WorkspaceSurfacePalette.hairline(colorScheme), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                } else {
                    ForEach(items) { item in
                        KanbanCardView(store: store, database: database, columnId: column.id, item: item, compact: compact,
                                       accentColor: accentColor, draggingItemId: $draggingItemId, activeDropTargetCount: $activeDropTargetCount)
                    }
                }
            }
            .padding(9).frame(maxWidth: .infinity, minHeight: compact ? 74 : 96, alignment: .top).contentShape(Rectangle())
            .onDrop(of: [.plainText], delegate: KanbanItemDropDelegate(
                isTargeted: $isDropTargeted, draggingItemId: $draggingItemId, activeDropTargetCount: $activeDropTargetCount,
                store: store, databaseId: database.id, columnId: column.id, insertBeforeItemId: nil, compact: compact
            ))
            addCardFooter.padding(.horizontal, 9).padding(.bottom, 9).padding(.top, 2)
        }
        .frame(width: compact ? 232 : 278).fixedSize(horizontal: false, vertical: true)
        .background(isDropTargeted ? accentColor.opacity(colorScheme == .dark ? 0.14 : 0.08) : WorkspaceSurfacePalette.column(colorScheme), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isDropTargeted ? accentColor.opacity(0.65) : (isOverWipLimit ? Color(wsHex: "#FF9500").opacity(0.65) : WorkspaceSurfacePalette.border(colorScheme)), lineWidth: isDropTargeted ? 1.5 : 1))
    }

    private var columnHeader: some View {
        HStack(spacing: 7) {
            Circle().fill(Color(wsHex: column.colorHex)).frame(width: 8, height: 8)
            if isRenamingColumn {
                KanbanCommitInput(text: $renameDraft, placeholder: L10n.t("列名称", "Column name"), fontSize: 13, semibold: true, height: 18,
                                  focusToken: renameColumnFocusToken, onFocusChange: { if !$0 { commitColumnRename() } },
                                  onCancel: { isRenamingColumn = false; renameDraft = column.name }, onSubmit: commitColumnRename)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(accentColor.opacity(0.6), lineWidth: 1))
                Button(action: commitColumnRename) { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(accentColor) }
                    .buttonStyle(.plain).workspacePointingHand()
            } else {
                Text(column.localizedDisplayName).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
            }
            HStack(spacing: 3) {
                if isOverWipLimit { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)) }
                Text(column.wipLimit.map { "\(items.count)/\($0)" } ?? "\(items.count)").font(.system(size: 10.5, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(isOverWipLimit ? Color(wsHex: "#FF3B30") : .secondary).padding(.horizontal, 6).padding(.vertical, 2)
            .background(isOverWipLimit ? Color(wsHex: "#FF3B30").opacity(0.13) : WorkspaceSurfacePalette.chipFill(colorScheme), in: Capsule())
            .help(isOverWipLimit ? L10n.t("已超出在制品上限", "WIP limit exceeded") : L10n.t("列内卡片数", "Cards in column"))

            if column.isCompletedStage {
                HStack(spacing: 2) {
                    Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold))
                    Text(L10n.t("完成", "Done")).font(.system(size: 10, weight: .semibold))
                }.foregroundStyle(Color(wsHex: "#34C759")).padding(.horizontal, 5.5).padding(.vertical, 2).background(Color(wsHex: "#34C759").opacity(0.12), in: Capsule())
            }
            Spacer(minLength: 4)

            WorkspacePopoverDropdown(minMenuWidth: 234, maxMenuWidth: 254, maxMenuHeight: 430) { isOpen in
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)).foregroundStyle(isOpen ? .primary : .secondary).frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isOpen ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear))
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } content: { dismiss in
                WorkspaceDropdownRow(title: L10n.t("重命名列", "Rename Column"), systemImage: "pencil", accentColor: accentColor) {
                    dismiss(); renameDraft = column.name; isRenamingColumn = true; renameColumnFocusToken &+= 1
                }
                WorkspaceDropdownRow(
                    title: column.isCompletedStage ? L10n.t("取消已完成阶段标记", "Unmark Completed Stage") : L10n.t("设为已完成阶段", "Mark as Completed Stage"),
                    systemImage: column.isCompletedStage ? "checkmark.circle.fill" : "checkmark.circle",
                    iconColor: column.isCompletedStage ? WorkspaceDesignTokens.completedColor : nil, isSelected: column.isCompletedStage, accentColor: accentColor
                ) { var u = column; u.isCompletedStage.toggle(); store.updateColumn(databaseId: database.id, column: u); dismiss() }
                WorkspaceDropdownDivider()
                WorkspaceDropdownSectionHeader(L10n.t("列颜色", "Column Color"))
                KanbanColorSwatchRow(swatches: WorkspaceSurfacePalette.stageColorSwatches, selectedHex: column.colorHex, size: 15, adaptive: true) { hex in
                    var u = column; u.colorHex = hex; store.updateColumn(databaseId: database.id, column: u)
                }.padding(.horizontal, 9).padding(.vertical, 5)
                WorkspaceDropdownSectionHeader(L10n.t("在制品上限 (WIP)", "WIP Limit"))
                HStack(spacing: 4) {
                    ForEach([(L10n.t("关闭", "Off"), nil as Int?), ("1", 1), ("2", 2), ("3", 3), ("5", 5), ("8", 8), ("10", 10)], id: \.0) { opt in
                        let chosen = column.wipLimit == opt.1
                        Button { var u = column; u.wipLimit = opt.1; store.updateColumn(databaseId: database.id, column: u) } label: {
                            Text(opt.0).font(.system(size: 10.5, weight: chosen ? .bold : .medium, design: .rounded))
                                .foregroundStyle(chosen ? .white : .secondary).padding(.horizontal, 6.5).frame(height: 22)
                                .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(chosen ? accentColor : WorkspaceDesignTokens.subtleFill(colorScheme)))
                                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                        }.buttonStyle(.plain).workspacePointingHand()
                    }
                }.padding(.horizontal, 9).padding(.vertical, 4)
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(title: L10n.t("向左移动", "Move Left"), systemImage: "arrow.left", isDisabled: columnIndex <= 0, accentColor: accentColor) { dismiss(); onMoveColumn(-1) }
                WorkspaceDropdownRow(title: L10n.t("向右移动", "Move Right"), systemImage: "arrow.right", isDisabled: columnIndex >= totalColumns - 1, accentColor: accentColor) { dismiss(); onMoveColumn(1) }
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(title: L10n.t("删除列", "Delete Column"), systemImage: "trash", isDestructive: true, isDisabled: totalColumns <= 1, accentColor: accentColor) {
                    dismiss(); store.deleteColumn(databaseId: database.id, columnId: column.id)
                }
            }
        }
    }

    @ViewBuilder
    private var addCardFooter: some View {
        if isAddingCard {
            VStack(alignment: .leading, spacing: 7) {
                KanbanCommitInput(text: $newCardTitle, placeholder: L10n.t("输入卡片标题…", "Enter a title for this card..."), fontSize: 12.5, height: 18,
                                  focusToken: addCardFocusToken, onFocusChange: { isAddCardInputFocused = $0 },
                                  onCancel: { isAddingCard = false; newCardTitle = ""; isAddCardInputFocused = false }, onSubmit: commitAddCard)
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(WorkspaceSurfacePalette.card(colorScheme), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(accentColor.opacity(isAddCardInputFocused ? 0.65 : 0.45), lineWidth: 1))
                HStack(spacing: 8) {
                    Button(L10n.t("添加卡片", "Add Card"), action: commitAddCard).buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 4).background(accentColor, in: RoundedRectangle(cornerRadius: 6)).workspacePointingHand()
                    Button(L10n.t("取消", "Cancel")) { isAddingCard = false; newCardTitle = ""; isAddCardInputFocused = false }
                        .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(.secondary).workspacePointingHand()
                }
            }
        } else {
            Button { isAddingCard = true; addCardFocusToken &+= 1 } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 11.5, weight: .semibold))
                    Text(L10n.t("添加卡片", "Add card")).font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(isHoveringAddCard ? .primary : .secondary).padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHoveringAddCard ? WorkspaceSurfacePalette.hover(colorScheme) : .clear))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringAddCard = h } }
        }
    }

    private func commitColumnRename() {
        guard isRenamingColumn else { return }
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != column.name { var u = column; u.name = trimmed; store.updateColumn(databaseId: database.id, column: u) }
        isRenamingColumn = false
    }

    private func commitAddCard() {
        let trimmed = newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.createItem(inDatabase: database.id, title: trimmed, columnId: column.id)
        newCardTitle = ""; addCardFocusToken &+= 1
    }
}

// MARK: - Kanban Card View

private struct KanbanCardView: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase, columnId: UUID, item: WorkspaceItem, compact: Bool, accentColor: Color
    @Binding var draggingItemId: UUID?
    @Binding var activeDropTargetCount: Int

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var isDropTargeted = false
    @State private var isMoveMenuOpen = false

    private var isOverdue: Bool { item.isOverdue() }
    private var hasFooterMetadata: Bool { item.priority != .none || item.dueDate != nil || !item.subtasks.isEmpty || item.linkedNoteId != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isDropTargeted { Capsule().fill(accentColor).frame(height: 3).padding(.bottom, 5) }
            VStack(alignment: .leading, spacing: 0) {
                if let hex = item.coverColorHex, !hex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Rectangle().fill(Color(wsHex: hex)).frame(height: 5)
                }
                VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                    cardHeader
                    let pills = renderedPropertyPills
                    if !pills.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(Array(pills.prefix(4))) { pill in
                                let tint = pill.colorHex.map { Color(wsHex: $0) }
                                Text(pill.text).font(.system(size: 10, weight: tint != nil ? .semibold : .medium))
                                    .foregroundStyle(tint ?? .secondary).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(tint?.opacity(0.13) ?? WorkspaceSurfacePalette.chipFill(colorScheme), in: Capsule())
                            }
                        }
                    }
                    if !item.tags.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(Array(item.tags.prefix(3)), id: \.self) { tag in
                                Text("#\(tag)").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 5.5).padding(.vertical, 2).background(WorkspaceSurfacePalette.chipFill(colorScheme), in: Capsule())
                            }
                        }
                    }
                    if !item.subtasks.isEmpty { subtaskProgressView }
                    if hasFooterMetadata { footerStrip }
                }.padding(compact ? 9 : 11)
            }
            .background(WorkspaceSurfacePalette.card(colorScheme))
            .clipShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10.5, style: .continuous).stroke(isHovering ? accentColor.opacity(0.45) : WorkspaceSurfacePalette.border(colorScheme), lineWidth: 1))
            .shadow(color: WorkspaceSurfacePalette.cardShadow(colorScheme).opacity(isHovering ? 1.65 : 1.0), radius: isHovering ? 7.5 : 2, x: 0, y: isHovering ? 3 : 1)
            .offset(y: (isHovering && draggingItemId == nil) ? -1.5 : 0)
            .scaleEffect((isHovering && draggingItemId == nil) ? 1.006 : 1.0)
            .opacity(draggingItemId == item.id ? 0.55 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous)).workspacePointingHand()
            .onTapGesture { store.openItemDetail(item) }
            .onHover { h in withAnimation(AexusMotion.microHover) { isHovering = h } }
            .onDrag { draggingItemId = item.id; return NSItemProvider(object: item.id.uuidString as NSString) }
            .onDrop(of: [.plainText], delegate: KanbanItemDropDelegate(
                isTargeted: $isDropTargeted, draggingItemId: $draggingItemId, activeDropTargetCount: $activeDropTargetCount,
                store: store, databaseId: database.id, columnId: columnId, insertBeforeItemId: item.id, compact: compact
            ))
            .contextMenu { cardContextMenu() }
        }
    }

    private var cardHeader: some View {
        HStack(alignment: .top, spacing: 8) {
            Button { store.toggleItemCompleted(id: item.id) } label: {
                ZStack {
                    Circle().strokeBorder(item.isCompleted ? accentColor : Color.secondary.opacity(0.45), lineWidth: 1.5).frame(width: 16, height: 16)
                    if item.isCompleted {
                        Circle().fill(accentColor).frame(width: 16, height: 16)
                        Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white)
                    }
                }.contentShape(Circle().inset(by: -4))
            }.buttonStyle(.plain).workspacePointingHand().padding(.top, 1.5)
            .help(item.isCompleted ? L10n.t("标记为未完成", "Mark as incomplete") : L10n.t("标记为已完成", "Mark as completed"))

            Text(item.title).font(.system(size: compact ? 12.5 : 13, weight: .medium))
                .foregroundStyle(item.isCompleted ? .secondary : .primary).strikethrough(item.isCompleted, color: .secondary)
                .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 3) {
                if item.isFlagged || isHovering {
                    Button { var u = item; u.isFlagged.toggle(); store.saveItem(u) } label: {
                        Image(systemName: item.isFlagged ? "flag.fill" : "flag").font(.system(size: 11)).foregroundStyle(item.isFlagged ? Color(wsHex: "#FF9500") : .secondary)
                    }.buttonStyle(.plain).workspacePointingHand().help(item.isFlagged ? L10n.t("取消标旗", "Remove flag") : L10n.t("标旗卡片", "Flag card"))
                }
                if isHovering || isMoveMenuOpen {
                    WorkspacePopoverDropdown(isPresented: $isMoveMenuOpen, minMenuWidth: 184, maxMenuWidth: 240) { isOpen in
                        Image(systemName: "arrow.right.circle").font(.system(size: 12)).foregroundStyle(isOpen ? accentColor : .secondary)
                    } content: { dismiss in
                        WorkspaceDropdownSectionHeader(L10n.t("移动到阶段", "Move to Stage"))
                        ForEach(database.sortedColumns) { col in
                            WorkspaceDropdownRow(title: col.localizedDisplayName, dotColor: NotionSurfaceStyle.adaptiveColor(forHex: col.colorHex, scheme: colorScheme),
                                                 isSelected: col.id == item.columnId, accentColor: accentColor) {
                                store.moveItemToColumn(itemId: item.id, columnId: col.id); dismiss()
                            }
                        }
                    }.help(L10n.t("移动到其他列", "Move to column"))
                }
            }
        }
    }

    private struct PillModel: Identifiable { let id: String; let text: String; let colorHex: String? }

    private var renderedPropertyPills: [PillModel] {
        var pills: [PillModel] = []
        for schema in database.properties where schema.isVisibleInCard {
            guard let value = item.propertyValues[schema.id] else { continue }
            switch value {
            case .select(let id):
                if let id, let opt = schema.options.first(where: { $0.id == id }) { pills.append(PillModel(id: "\(schema.id)-\(opt.id)", text: opt.label, colorHex: opt.colorHex)) }
            case .multiSelect(let ids):
                for id in ids.prefix(3) { if let opt = schema.options.first(where: { $0.id == id }) { pills.append(PillModel(id: "\(schema.id)-\(opt.id)", text: opt.label, colorHex: opt.colorHex)) } }
            case .number(let n):
                pills.append(PillModel(id: "\(schema.id)", text: "\(schema.name): \(n.rounded() == n ? String(Int(n)) : String(n))", colorHex: nil))
            case .text(let t):
                let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { pills.append(PillModel(id: "\(schema.id)", text: trimmed, colorHex: nil)) }
            case .checkbox(let checked):
                if checked { pills.append(PillModel(id: "\(schema.id)", text: "✓ \(schema.name)", colorHex: "#34C759")) }
            case .date(let d):
                if let d { pills.append(PillModel(id: "\(schema.id)", text: "\(schema.name): \(WorkspaceDateFormatting.formattedDueDate(d, hasTime: false))", colorHex: nil)) }
            case .url(let u):
                if !u.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pills.append(PillModel(id: "\(schema.id)", text: schema.name, colorHex: "#007AFF")) }
            }
        }
        return pills
    }

    private var subtaskProgressView: some View {
        let total = item.subtasks.count, done = item.completedSubtaskCount
        let progress = total > 0 ? CGFloat(done) / CGFloat(total) : 0, allDone = total > 0 && done == total
        return HStack(spacing: 6) {
            Image(systemName: "checklist").font(.system(size: 10)).foregroundStyle(allDone ? Color(wsHex: "#34C759") : .secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(WorkspaceSurfacePalette.chipFill(colorScheme))
                    Capsule().fill(allDone ? Color(wsHex: "#34C759") : accentColor).frame(width: max(0, geo.size.width * progress))
                }
            }.frame(height: 4)
            Text("\(done)/\(total)").font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(allDone ? Color(wsHex: "#34C759") : .secondary)
        }
    }

    private var footerStrip: some View {
        HStack(spacing: 6) {
            if item.priority != .none {
                Text(item.priority.badgeText).font(.system(size: 10.5, weight: .bold)).foregroundStyle(item.priority.swiftUIColor)
                    .padding(.horizontal, 5).padding(.vertical, 1.5).background(item.priority.swiftUIColor.opacity(0.12), in: Capsule())
            }
            if let dueDate = item.dueDate {
                HStack(spacing: 3) {
                    Image(systemName: item.hasTime ? "clock" : "calendar").font(.system(size: 9))
                    Text(WorkspaceDateFormatting.formattedDueDate(dueDate, hasTime: item.hasTime)).font(.system(size: 10.5, weight: isOverdue ? .semibold : .medium))
                }
                .foregroundStyle(isOverdue ? Color(wsHex: "#FF3B30") : .secondary).padding(.horizontal, 5.5).padding(.vertical, 2)
                .background(isOverdue ? Color(wsHex: "#FF3B30").opacity(0.11) : WorkspaceSurfacePalette.chipFill(colorScheme), in: Capsule())
            }
            Spacer(minLength: 2)
            if let noteId = item.linkedNoteId {
                Button { store.onOpenLinkedNote?(noteId) } label: {
                    HStack(spacing: 3) { Image(systemName: "doc.text").font(.system(size: 9.5)); Text(L10n.t("笔记", "Note")).font(.system(size: 10, weight: .medium)) }
                        .foregroundStyle(accentColor).padding(.horizontal, 6).padding(.vertical, 2).background(accentColor.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain).workspacePointingHand().help(L10n.t("打开关联笔记", "Open linked note"))
            }
        }
    }

    @ViewBuilder
    private func cardContextMenu() -> some View {
        Button { store.openItemDetail(item) } label: { Label(L10n.t("打开详情", "Open Details"), systemImage: "info.circle") }
        Button { store.toggleItemCompleted(id: item.id) } label: {
            Label(item.isCompleted ? L10n.t("标记为未完成", "Mark as Incomplete") : L10n.t("标记为已完成", "Mark as Completed"), systemImage: item.isCompleted ? "circle" : "checkmark.circle")
        }
        Button { var u = item; u.isFlagged.toggle(); store.saveItem(u) } label: {
            Label(item.isFlagged ? L10n.t("取消标旗", "Unflag") : L10n.t("标旗", "Flag"), systemImage: item.isFlagged ? "flag.slash" : "flag")
        }
        Menu(L10n.t("移动到…", "Move to…")) {
            ForEach(database.sortedColumns) { col in
                Button { store.moveItemToColumn(itemId: item.id, columnId: col.id) } label: {
                    if col.id == item.columnId { Label(col.localizedDisplayName, systemImage: "checkmark") } else { Text(col.localizedDisplayName) }
                }
            }
        }
        Menu(L10n.t("优先级", "Priority")) {
            ForEach(TaskPriority.allCases, id: \.self) { level in
                Button { var u = item; u.priority = level; store.saveItem(u) } label: {
                    if item.priority == level { Label(level.localizedDisplayName, systemImage: "checkmark") } else { Text(level.localizedDisplayName) }
                }
            }
        }
        if let noteId = item.linkedNoteId {
            Divider()
            Button { store.onOpenLinkedNote?(noteId) } label: { Label(L10n.t("打开关联笔记", "Open Linked Note"), systemImage: "doc.text") }
        }
        Divider()
        Button(role: .destructive) { store.deleteItem(id: item.id) } label: { Label(L10n.t("删除卡片", "Delete Card"), systemImage: "trash") }
    }
}

// MARK: - Drag & Drop Delegates

private struct KanbanBoardResetDropDelegate: DropDelegate {
    @Binding var draggingItemId: UUID?
    @Binding var activeDropTargetCount: Int
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropExited(info: DropInfo) {
        let countBinding = _activeDropTargetCount, dragBinding = _draggingItemId
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { if countBinding.wrappedValue == 0 { dragBinding.wrappedValue = nil } }
    }
    func performDrop(info: DropInfo) -> Bool { draggingItemId = nil; activeDropTargetCount = 0; return false }
}

private struct KanbanItemDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    @Binding var draggingItemId: UUID?
    @Binding var activeDropTargetCount: Int
    let store: WorkspaceStore, databaseId: UUID, columnId: UUID, insertBeforeItemId: UUID?, compact: Bool

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropEntered(info: DropInfo) { if !isTargeted { isTargeted = true; activeDropTargetCount += 1 } }
    func dropExited(info: DropInfo) { if isTargeted { isTargeted = false; activeDropTargetCount = max(0, activeDropTargetCount - 1) } }

    func performDrop(info: DropInfo) -> Bool {
        if isTargeted { isTargeted = false; activeDropTargetCount = max(0, activeDropTargetCount - 1) }
        let fallbackId = draggingItemId; draggingItemId = nil
        let (targetStore, dbId, colId, beforeId, isCompact) = (store, databaseId, columnId, insertBeforeItemId, compact)
        guard let provider = info.itemProviders(for: [.plainText]).first else {
            if let fallbackId { Task { @MainActor in Self.applyDrop(droppedId: fallbackId, store: targetStore, databaseId: dbId, columnId: colId, insertBeforeItemId: beforeId, compact: isCompact) }; return true }
            return false
        }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            let parsed = (object as? NSString).flatMap { UUID(uuidString: ($0 as String).trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard let resolvedId = parsed ?? fallbackId else { return }
            Task { @MainActor in Self.applyDrop(droppedId: resolvedId, store: targetStore, databaseId: dbId, columnId: colId, insertBeforeItemId: beforeId, compact: isCompact) }
        }
        return true
    }

    @MainActor
    private static func applyDrop(droppedId: UUID, store: WorkspaceStore, databaseId: UUID, columnId: UUID, insertBeforeItemId: UUID?, compact: Bool) {
        guard store.allItems.contains(where: { $0.id == droppedId && $0.databaseId == databaseId }) else { return }
        if let targetId = insertBeforeItemId {
            guard droppedId != targetId else { return }
            let visibleIds = store.items(forDatabase: databaseId, applyCurrentFilters: !compact).filter { $0.columnId == columnId }.map(\.id)
            let allIds = store.items(forDatabase: databaseId, applyCurrentFilters: false).filter { $0.columnId == columnId }.map(\.id)
            var orderedIds = visibleIds.filter { $0 != droppedId }
            for id in allIds where id != droppedId && !orderedIds.contains(id) { orderedIds.append(id) }
            if let idx = orderedIds.firstIndex(of: targetId) { orderedIds.insert(droppedId, at: idx) } else { orderedIds.append(droppedId) }
            if store.sortKey != .manual || !store.sortAscending { store.sortKey = .manual; store.sortAscending = true }
            DatabaseV2Controller.shared(for: store).clearSorts(databaseId: databaseId)
            store.reorderItems(databaseId: databaseId, columnId: columnId, orderedItemIds: orderedIds)
        } else {
            store.moveItemToColumn(itemId: droppedId, columnId: columnId)
        }
    }
}
