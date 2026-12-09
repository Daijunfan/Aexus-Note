import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

internal func resolvedAdaptiveTint(hex: String, colorScheme: ColorScheme) -> Color {
    let normalized = hex.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
    return normalized == "007AFF" ? WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme) : Color(wsHex: hex)
}

public struct DatabaseListView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase?; public let compact: Bool; public let accentColor: Color
    public let contextNoteId: UUID?; public let scopeToContextNote: Bool; public let availableNotes: [(id: UUID, title: String)]

    @Environment(\.colorScheme) private var colorScheme
    @State private var quickAddTitle = ""; @State private var quickAddTargetDatabaseId: UUID? = nil; @State private var quickAddColumnId: UUID? = nil
    @State private var quickAddCustomDueDate: Date? = nil; @State private var quickAddCustomHasTime = false; @State private var quickAddPriority: TaskPriority = .none
    @State private var quickAddFlagged = false; @State private var quickAddFocusToken = 0; @State private var isQuickAddFocused = false
    @State private var isHoveringQuickAddPlus = false; @State private var isHoveringQuickAddSubmit = false
    @State private var expandedSubtaskItemIds: Set<UUID> = []; @State private var subtaskFocusTokens: [UUID: Int] = [:]
    @State private var editingItemId: UUID? = nil; @State private var editingTitleDraft = ""; @State private var editingFocusToken = 0
    @State private var collapsedStageKeys: Set<String> = []; @State private var isCompletedSectionExpanded = true
    @State private var isHoveringCompletedHeader = false; @State private var isHoveringClearCompleted = false
    @State private var draggingItemId: UUID? = nil; @State private var dropTargetItemId: UUID? = nil; @State private var isDirectPointerRowSelect = false
    #if canImport(AppKit)
    @State private var hostWindow: NSWindow? = nil
    @StateObject private var keyMonitorController = DatabaseListKeyMonitorController()
    #endif

    public init(
        store: WorkspaceStore, database: WorkspaceDatabase?, compact: Bool = false, accentColor: Color,
        contextNoteId: UUID? = nil, scopeToContextNote: Bool = false, availableNotes: [(id: UUID, title: String)] = []
    ) {
        self.store = store; self.database = database; self.compact = compact; self.accentColor = accentColor
        self.contextNoteId = contextNoteId; self.scopeToContextNote = scopeToContextNote; self.availableNotes = availableNotes
    }

    private var liveDatabase: WorkspaceDatabase? { database.flatMap { d in store.databases.first(where: { $0.id == d.id }) ?? d } }
    private var effectiveTint: Color { liveDatabase.map { resolvedAdaptiveTint(hex: $0.colorHex, colorScheme: colorScheme) } ?? WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme) }
    private var resolvedQuickAddDatabase: WorkspaceDatabase? {
        liveDatabase ?? quickAddTargetDatabaseId.flatMap { id in store.databases.first(where: { $0.id == id }) } ?? store.resolvedDefaultDatabase(explicit: nil)
    }
    private func resolvedQuickAddColumn(for targetDb: WorkspaceDatabase) -> KanbanColumn? {
        quickAddColumnId.flatMap { id in targetDb.sortedColumns.first(where: { $0.id == id }) } ?? store.resolvedDefaultColumn(for: targetDb)
    }
    private var displayedItems: [WorkspaceItem] {
        guard let liveDatabase else { return [] }
        let base = store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact)
        return (scopeToContextNote && contextNoteId != nil) ? base.filter { $0.linkedNoteId == contextNoteId } : base
    }
    private var activeItems: [WorkspaceItem] { displayedItems.filter { !$0.isCompleted } }
    private var completedSectionItems: [WorkspaceItem] { liveDatabase == nil ? [] : displayedItems.filter(\.isCompleted) }
    private var isManualReorderEnabled: Bool { liveDatabase != nil && !compact && store.sortKey == .manual && store.sortAscending }
    private var isGroupingByStage: Bool { !compact && store.groupByStageInList }

    private struct StageSectionGroup: Identifiable { let id: String; let title: String; let colorHex: String; let columnId: UUID?; let items: [WorkspaceItem] }

    private var groupedActiveSections: [StageSectionGroup] {
        guard !activeItems.isEmpty else { return [] }
        if let db = liveDatabase {
            var assigned = Set<UUID>()
            var groups: [StageSectionGroup] = db.sortedColumns.compactMap { col in
                let matching = activeItems.filter { $0.columnId == col.id }; guard !matching.isEmpty else { return nil }
                matching.forEach { assigned.insert($0.id) }
                return StageSectionGroup(id: col.id.uuidString, title: col.localizedDisplayName, colorHex: col.colorHex, columnId: col.id, items: matching)
            }
            let unassigned = activeItems.filter { !assigned.contains($0.id) }
            if !unassigned.isEmpty { groups.append(StageSectionGroup(id: "unassigned", title: L10n.t("其他", "Other"), colorHex: "#8E8E93", columnId: nil, items: unassigned)) }
            return groups
        }
        let dbMap = Dictionary(uniqueKeysWithValues: store.databases.map { ($0.id, $0) })
        var keys: [String] = []; var buckets: [String: [WorkspaceItem]] = [:]; var meta: [String: (String, String)] = [:]
        for item in activeItems {
            let col = dbMap[item.databaseId]?.columns.first(where: { $0.id == item.columnId })
            let raw = col?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "other"
            let key = raw.isEmpty ? "other" : raw.lowercased()
            let title = col?.localizedDisplayName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if buckets[key] == nil { keys.append(key); meta[key] = (title.isEmpty ? L10n.t("其他", "Other") : title, col?.colorHex ?? "#8E8E93") }
            buckets[key, default: []].append(item)
        }
        return keys.compactMap { k in
            guard let items = buckets[k], !items.isEmpty, let m = meta[k] else { return nil }
            return StageSectionGroup(id: "smart-stage-\(k)", title: m.0, colorHex: m.1, columnId: nil, items: items)
        }
    }

    private var navigableItems: [WorkspaceItem] {
        var ordered = isGroupingByStage ? groupedActiveSections.filter { !collapsedStageKeys.contains($0.id) }.flatMap(\.items) : activeItems
        if liveDatabase != nil && isCompletedSectionExpanded { ordered.append(contentsOf: completedSectionItems) }
        return ordered
    }
    private var selectedVisibleItem: WorkspaceItem? {
        store.selectedItemId.flatMap { id in navigableItems.first(where: { $0.id == id }) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            quickAddBar.padding(.horizontal, compact ? 10 : 18).padding(.vertical, compact ? 8 : 11)
            Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(height: 1)
            if displayedItems.isEmpty { emptyStateView } else { listScrollContent }
        }
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
        #if canImport(AppKit)
        .background(DatabaseListWindowObserverRepresentable(controller: keyMonitorController, isMonitorEnabled: !compact,
            onKeyDown: { handleLocalKeyDown($0) }, onWindowChange: { if hostWindow !== $0 { hostWindow = $0 } }))
        #endif
        .onAppear {
            syncQuickAddDefaultsFromContext(resetTargetAndStage: true)
            #if canImport(AppKit)
            syncKeyboardMonitor()
            #endif
        }
        .onDisappear {
            commitInlineEditIfNeeded(); draggingItemId = nil; dropTargetItemId = nil
            #if canImport(AppKit)
            keyMonitorController.tearDown()
            #endif
        }
        .onChange(of: database?.id) { _, _ in
            commitInlineEditIfNeeded(); syncQuickAddDefaultsFromContext(resetTargetAndStage: true)
            #if canImport(AppKit)
            syncKeyboardMonitor()
            #endif
        }
        .onChange(of: resolvedQuickAddDatabase?.defaultNewItemColumn?.id) { _, _ in if trimmedQuickAddTitle.isEmpty { quickAddColumnId = nil } }
        .onChange(of: resolvedQuickAddDatabase?.explicitDefaultNewItemColumn?.id) { _, _ in if trimmedQuickAddTitle.isEmpty { quickAddColumnId = nil } }
        .onChange(of: store.quickAddFocusRequestToken) { _, _ in guard !compact else { return }; commitInlineEditIfNeeded(); refocusQuickAdd() }
        .onChange(of: store.searchFocusRequestToken) { _, _ in guard !compact else { return }; commitInlineEditIfNeeded() }
    }

    private var listScrollContent: some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if isGroupingByStage { ForEach(groupedActiveSections) { stageSectionView($0) } }
                    else { ForEach(activeItems) { listRowContainer(for: $0, hideStagePill: false) } }
                    if liveDatabase != nil && !completedSectionItems.isEmpty { completedSectionView }
                }.padding(.top, compact ? 2 : 6).padding(.bottom, !compact && store.activeUndoBanner != nil ? 64 : (compact ? 2 : 12))
            }
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { finishEditingAndBlur { if store.selectedItemId != nil { store.selectedItemId = nil } } })
            .onChange(of: store.selectedItemId) { _, selectedId in
                guard !compact, let selectedId else { isDirectPointerRowSelect = false; return }
                let wasPointerClick = isDirectPointerRowSelect; isDirectPointerRowSelect = false
                guard displayedItems.contains(where: { $0.id == selectedId }) else { return }
                if wasPointerClick { scrollProxy.scrollTo(selectedId) }
                else { withAnimation(WorkspaceDesignTokens.microSpring) { scrollProxy.scrollTo(selectedId, anchor: .center) } }
            }
        }
        .onContinuousHover { phase in
            if case .active = phase, draggingItemId != nil {
                #if canImport(AppKit)
                guard NSEvent.pressedMouseButtons == 0 else { return }
                #endif
                draggingItemId = nil; dropTargetItemId = nil
            }
        }
    }

    @ViewBuilder
    private func stageSectionView(_ section: StageSectionGroup) -> some View {
        let isCollapsed = collapsedStageKeys.contains(section.id)
        StageSectionHeaderRow(title: section.title, count: section.items.count, color: resolvedAdaptiveTint(hex: section.colorHex, colorScheme: colorScheme), isCollapsed: isCollapsed) {
            finishEditingAndBlur {
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    if collapsedStageKeys.contains(section.id) { collapsedStageKeys.remove(section.id) } else { collapsedStageKeys.insert(section.id) }
                }
            }
        }
        if !isCollapsed { ForEach(section.items) { listRowContainer(for: $0, hideStagePill: true) } }
    }

    private var completedSectionView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { finishEditingAndBlur { withAnimation(WorkspaceDesignTokens.microSpring) { isCompletedSectionExpanded.toggle() } } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: WorkspaceDesignTokens.sectionChevron, weight: .bold))
                            .foregroundStyle(.secondary).rotationEffect(.degrees(isCompletedSectionExpanded ? 90 : 0))
                        Circle().fill(WorkspaceDesignTokens.completedColor).frame(width: 7, height: 7)
                        Text(L10n.t("已完成", "Completed")).font(WorkspaceDesignTokens.sectionHeaderFont()).foregroundStyle(.secondary)
                        Text("\(completedSectionItems.count)").font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold)).monospacedDigit()
                            .foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 1.5).background(WorkspaceDesignTokens.chipFill(colorScheme), in: Capsule())
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(isHoveringCompletedHeader ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear, in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringCompletedHeader = h } }
                Spacer()
                if !compact, let db = liveDatabase {
                    Button { finishEditingAndBlur { withAnimation(WorkspaceDesignTokens.microSpring) { store.clearCompletedItems(inDatabase: db.id) } } } label: {
                        Text(L10n.t("清除已完成", "Clear Completed")).font(WorkspaceDesignTokens.pillBadgeFont(weight: .medium))
                            .foregroundStyle(isHoveringClearCompleted ? WorkspaceDesignTokens.overdueColor : .secondary).padding(.horizontal, 9).frame(height: WorkspaceDesignTokens.pillHeight)
                            .background(isHoveringClearCompleted ? WorkspaceDesignTokens.overdueColor.opacity(0.12) : WorkspaceDesignTokens.subtleFill(colorScheme), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringClearCompleted = h } }
                        .help(L10n.t("删除「\(db.title)」中的所有已完成项（可按 ⌘Z 撤销）", "Delete all completed items in \(db.title) (Undoable with ⌘Z)"))
                }
            }.padding(.horizontal, compact ? 10 : 14).padding(.top, 12).padding(.bottom, 4)
            if isCompletedSectionExpanded {
                ForEach(completedSectionItems) { item in
                    listRowContainer(for: item, hideStagePill: liveDatabase?.columns.first(where: { $0.id == item.columnId })?.isCompletedStage == true)
                }
            }
        }
    }

    private func dropIndicatorBar() -> some View {
        HStack(spacing: 0) { Circle().fill(effectiveTint).frame(width: 6, height: 6); Rectangle().fill(effectiveTint).frame(height: 2) }
            .padding(.horizontal, compact ? 10 : 18).transition(.opacity)
    }

    private func isDraggingDownward(onto item: WorkspaceItem, isDropTarget: Bool) -> Bool {
        guard isDropTarget, let dragId = draggingItemId, let dragged = activeItems.first(where: { $0.id == dragId }) else { return false }
        if isGroupingByStage && dragged.columnId != item.columnId { return false }
        let ids = isGroupingByStage ? activeItems.filter { $0.columnId == item.columnId }.map(\.id) : activeItems.map(\.id)
        guard let src = ids.firstIndex(of: dragId), let dst = ids.firstIndex(of: item.id) else { return false }
        return src < dst
    }

    private func listRowContainer(for item: WorkspaceItem, hideStagePill: Bool) -> some View {
        let itemDb = liveDatabase ?? store.database(for: item); let isEditing = editingItemId == item.id
        let canDragRow = isManualReorderEnabled && !item.isCompleted && !isEditing
        let isDropTarget = canDragRow && dropTargetItemId == item.id && draggingItemId != item.id
        let downward = isDraggingDownward(onto: item, isDropTarget: isDropTarget)

        return VStack(alignment: .leading, spacing: 0) {
            if isDropTarget && !downward { dropIndicatorBar() }
            DatabaseListRowView(
                store: store, item: item, database: itemDb, column: itemDb?.columns.first(where: { $0.id == item.columnId }),
                showDatabaseBadge: false, hideStagePill: hideStagePill, hideLinkedNoteBadge: scopeToContextNote && item.linkedNoteId == contextNoteId,
                linkedNoteTitle: item.linkedNoteId.flatMap { id in availableNotes.first(where: { $0.id == id })?.title },
                compact: compact, accentColor: effectiveTint, isSelected: !compact && store.selectedItemId == item.id, isEditingTitle: isEditing,
                editingTitleDraft: Binding(get: { editingItemId == item.id ? editingTitleDraft : item.title }, set: { if editingItemId == item.id { editingTitleDraft = $0 } }),
                editingFocusToken: editingItemId == item.id ? editingFocusToken : 0,
                isSubtasksExpanded: expandedSubtaskItemIds.contains(item.id), subtaskFocusToken: subtaskFocusTokens[item.id] ?? 0,
                onSelectRow: {
                    if editingItemId != nil && editingItemId != item.id { commitInlineEditIfNeeded() }
                    if editingItemId != item.id { resignActiveTextInputFocus() }
                    if store.selectedItemId != item.id { isDirectPointerRowSelect = true; store.selectedItemId = item.id }
                },
                onTitleTap: {
                    if compact { resignActiveTextInputFocus(); store.openItemDetail(item); return }
                    if store.selectedItemId == item.id { beginInlineEditing(item) } else { finishEditingAndBlur { isDirectPointerRowSelect = true; store.selectedItemId = item.id } }
                },
                onBlurInlineTitle: { commitInlineEditIfNeeded() }, onCommitInlineTitle: { finishEditingAndBlur {} },
                onCancelInlineTitle: { cancelInlineEdit(); resignActiveTextInputFocus() },
                onToggleComplete: { finishEditingAndBlur { handleToggleComplete(for: item) } },
                onInspect: { finishEditingAndBlur { isDirectPointerRowSelect = true; store.selectedItemId = item.id; store.openItemDetail(item) } },
                onToggleFlag: { mutateItem(item) { $0.isFlagged.toggle() } },
                onChangePriority: { p in mutateItem(item) { $0.priority = p } },
                onSetDueDate: { d in mutateItem(item) { $0.dueDate = d; if d == nil { $0.hasTime = false } } },
                onUpdateDueDateAndTime: { d, t in mutateItem(item) { $0.dueDate = d; $0.hasTime = (d != nil) ? t : false } },
                onMoveToColumn: { colId in finishEditingAndBlur { withAnimation(WorkspaceDesignTokens.microSpring) { store.moveItemToColumn(itemId: item.id, columnId: colId) } } },
                onToggleSubtaskDrawer: { focusInput in
                    commitInlineEditIfNeeded()
                    if !(focusInput || (!expandedSubtaskItemIds.contains(item.id) && item.subtasks.isEmpty)) { resignActiveTextInputFocus() }
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        if focusInput { expandedSubtaskItemIds.insert(item.id); subtaskFocusTokens[item.id, default: 0] &+= 1 }
                        else if expandedSubtaskItemIds.contains(item.id) { expandedSubtaskItemIds.remove(item.id) }
                        else { expandedSubtaskItemIds.insert(item.id); if item.subtasks.isEmpty { subtaskFocusTokens[item.id, default: 0] &+= 1 } }
                    }
                },
                onRequestSubtaskInputRefocus: { subtaskFocusTokens[item.id, default: 0] &+= 1 },
                onOpenDatabase: { dbId in finishEditingAndBlur { withAnimation(WorkspaceDesignTokens.microSpring) { store.selectDatabase(dbId, viewType: .list) } } },
                onOpenLinkedNote: { noteId in finishEditingAndBlur { store.onOpenLinkedNote?(noteId) } },
                onDelete: {
                    if editingItemId == item.id { editingItemId = nil } else { commitInlineEditIfNeeded() }
                    resignActiveTextInputFocus(); withAnimation(WorkspaceDesignTokens.microSpring) { store.deleteItem(id: item.id) }
                }
            ).modifier(OptionalListRowDragModifier(enabled: canDragRow, isGroupingByStage: isGroupingByStage, itemId: item.id, targetItem: item,
                databaseId: liveDatabase?.id, store: store, draggingItemId: $draggingItemId, dropTargetItemId: $dropTargetItemId))
            if isDropTarget && downward { dropIndicatorBar() }
            Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(height: 0.5).padding(.leading, compact ? 36 : 48)
        }.id(item.id)
    }

    private func finishEditingAndBlur(_ action: () -> Void) { commitInlineEditIfNeeded(); resignActiveTextInputFocus(); action() }
    private func mutateItem(_ item: WorkspaceItem, _ transform: (inout WorkspaceItem) -> Void) {
        finishEditingAndBlur {
            guard var updated = store.allItems.first(where: { $0.id == item.id }) else { return }
            transform(&updated)
            withAnimation(WorkspaceDesignTokens.microSpring) { store.saveItem(updated) }
        }
    }

    // MARK: - Quick Add Composer

    private var trimmedQuickAddTitle: String { quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var quickAddBar: some View {
        let targetDb = resolvedQuickAddDatabase; let activeStage = targetDb.flatMap { resolvedQuickAddColumn(for: $0) }
        let hasText = !trimmedQuickAddTitle.isEmpty; let corner: CGFloat = compact ? 8 : WorkspaceDesignTokens.cardCornerRadius
        return HStack(spacing: compact ? 8 : 10) {
            Button { hasText ? submitQuickAdd() : refocusQuickAdd() } label: {
                ZStack {
                    Circle().fill(isHoveringQuickAddPlus ? effectiveTint.opacity(0.14) : .clear).frame(width: compact ? 22 : 26, height: compact ? 22 : 26)
                    Image(systemName: "plus.circle.fill").font(.system(size: compact ? 16 : 18, weight: .semibold)).foregroundStyle(effectiveTint).scaleEffect(isHoveringQuickAddPlus ? 1.05 : 1.0)
                }
            }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringQuickAddPlus = h } }
                .help(hasText ? L10n.t("添加项目 (回车)", "Add item (Return)") : L10n.t("聚焦快速添加 (⌘N)", "Focus Quick Add (⌘N)"))

            Group {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $quickAddTitle, placeholder: quickAddPlaceholder,
                    font: .systemFont(ofSize: compact ? WorkspaceDesignTokens.compactRowTitle : WorkspaceDesignTokens.rowTitle, weight: .regular),
                    focusToken: quickAddFocusToken,
                    onFocusChange: { focused in isQuickAddFocused = focused; if focused && editingItemId != nil { commitInlineEditIfNeeded() } },
                    onMoveDown: { if !compact, trimmedQuickAddTitle.isEmpty, let first = navigableItems.first { resignActiveTextInputFocus(); store.selectedItemId = first.id } },
                    onCancel: { if !quickAddTitle.isEmpty { quickAddTitle = "" } else { resignActiveTextInputFocus() } }, onSubmit: submitQuickAdd
                ).frame(height: compact ? 20 : 22)
                #else
                TextField(quickAddPlaceholder, text: $quickAddTitle).textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .regular)).onSubmit(submitQuickAdd)
                #endif
            }.frame(maxWidth: .infinity, alignment: .leading)

            quickAddInlinePills(targetDb: targetDb, activeStage: activeStage)

            Button(action: submitQuickAdd) {
                Text(L10n.t("添加", "Add")).font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .foregroundStyle(hasText ? Color.white : Color.secondary.opacity(colorScheme == .dark ? 0.82 : 0.68))
                    .padding(.horizontal, 11).frame(height: WorkspaceDesignTokens.pillHeight)
                    .background(hasText ? (isHoveringQuickAddSubmit ? effectiveTint.opacity(0.88) : effectiveTint) : WorkspaceDesignTokens.chipFill(colorScheme), in: Capsule())
                    .overlay(Capsule().strokeBorder(hasText ? .clear : WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)).contentShape(Capsule())
            }.buttonStyle(.plain).disabled(!hasText).workspacePointingHand(hasText)
                .onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringQuickAddSubmit = h } }
                .animation(WorkspaceDesignTokens.microSpring, value: hasText).help(L10n.t("添加项目 (回车)", "Add item (Return)"))
        }
        .padding(.horizontal, compact ? 10 : 12).padding(.vertical, compact ? 6 : 7)
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(WorkspaceDesignTokens.cardBackground(colorScheme))
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous)).onTapGesture { refocusQuickAdd() })
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .stroke(isQuickAddFocused ? effectiveTint.opacity(0.55) : WorkspaceDesignTokens.border(colorScheme), lineWidth: 1).allowsHitTesting(false))
    }

    private var quickAddPlaceholder: String {
        if scopeToContextNote && contextNoteId != nil {
            return liveDatabase.map { L10n.t("在「\($0.title)」中为当前笔记添加项目…", "Add Item for This Note in \($0.title)…") } ?? L10n.t("为当前笔记添加项目…", "Add Item for This Note…")
        }
        return liveDatabase.map { L10n.t("在「\($0.title)」中新建项目…", "New Item in \($0.title)…") } ?? L10n.t("新建项目…", "New Item…")
    }

    private func quickAddInlinePills(targetDb: WorkspaceDatabase?, activeStage: KanbanColumn?) -> some View {
        HStack(spacing: compact ? 4.5 : 6) {
            if let targetDb, !targetDb.sortedColumns.isEmpty, let activeStage {
                let stageColor = resolvedAdaptiveTint(hex: activeStage.colorHex, colorScheme: colorScheme)
                let isDef = targetDb.explicitDefaultNewItemColumn?.id == activeStage.id
                QuickAddMenuPill(tint: stageColor, isHighlighted: true, helpText: L10n.t("目标阶段（可按列表分别设置）", "Target stage (configurable per list)"), minMenuWidth: 215, maxMenuWidth: 290) { isOpen in
                    HStack(spacing: 5) {
                        Circle().fill(stageColor).frame(width: 6.5, height: 6.5)
                        Text(activeStage.localizedDisplayName).font(WorkspaceDesignTokens.pillBadgeFont()).lineLimit(1).workspacePillMaxWidth(compact ? 96 : 116)
                        Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).rotationEffect(.degrees(isOpen ? 180 : 0)).opacity(0.72)
                    }
                } content: { dismiss in
                    WorkspaceDropdownSectionHeader(L10n.t("阶段", "Stage"))
                    ForEach(targetDb.sortedColumns) { col in
                        let isColDef = targetDb.explicitDefaultNewItemColumn?.id == col.id
                        WorkspaceDropdownRow(title: col.localizedDisplayName, dotColor: resolvedAdaptiveTint(hex: col.colorHex, colorScheme: colorScheme),
                            trailingBadge: isColDef ? "★" : (col.isCompletedStage ? L10n.t("完成", "Done") : nil),
                            trailingBadgeColor: isColDef ? Color(wsHex: "#FF9500") : WorkspaceDesignTokens.completedColor,
                            isSelected: col.id == activeStage.id, accentColor: effectiveTint) {
                            quickAddColumnId = col.id; if !col.isCompletedStage { store.lastQuickAddColumnByDatabase[targetDb.id] = col.id }
                            dismiss(); DispatchQueue.main.async { refocusQuickAdd() }
                        }
                    }
                    WorkspaceDropdownDivider()
                    WorkspaceDropdownRow(
                        title: isDef ? L10n.t("清除默认阶段", "Clear Default Stage") : L10n.t("将「\(activeStage.localizedDisplayName)」设为默认", "Set '\(activeStage.localizedDisplayName)' as Default"),
                        systemImage: isDef ? "star.slash" : "star", iconColor: Color(wsHex: "#FF9500"), accentColor: effectiveTint
                    ) { store.setDefaultColumn(databaseId: targetDb.id, columnId: isDef ? nil : activeStage.id); quickAddColumnId = nil; dismiss(); DispatchQueue.main.async { refocusQuickAdd() } }
                }
            }

            let dateLabel = quickAddCustomDueDate.map { WorkspaceDateFormatting.formattedDueDate($0, hasTime: quickAddCustomHasTime) } ?? L10n.t("日期", "Date")
            QuickAddMenuPill(tint: effectiveTint, isHighlighted: quickAddCustomDueDate != nil, helpText: L10n.t("新建项目的截止日期", "Due date for new item"), minMenuWidth: 268, maxMenuWidth: 268, maxMenuHeight: 540) { isOpen in
                HStack(spacing: 4) {
                    Image(systemName: quickAddCustomHasTime ? "clock" : "calendar").font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                    Text(dateLabel).font(WorkspaceDesignTokens.pillBadgeFont()).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).rotationEffect(.degrees(isOpen ? 180 : 0)).opacity(0.72)
                }
            } content: { dismiss in
                WorkspaceCustomDatePopover(
                    dueDate: Binding(get: { quickAddCustomDueDate }, set: { quickAddCustomDueDate = $0; if $0 == nil { quickAddCustomHasTime = false } }),
                    hasTime: $quickAddCustomHasTime, allowsTimeSelection: true, showsClearOption: true, accentColor: effectiveTint,
                    onDateAndTimeChange: { quickAddCustomDueDate = $0; quickAddCustomHasTime = ($0 != nil) ? $1 : false },
                    onDismiss: { dismiss(); DispatchQueue.main.async { refocusQuickAdd() } }
                )
            }

            QuickAddMenuPill(tint: quickAddPriority == .none ? .secondary : resolvedAdaptiveTint(hex: quickAddPriority.colorHex, colorScheme: colorScheme),
                             isHighlighted: quickAddPriority != .none, helpText: L10n.t("优先级", "Priority"), minMenuWidth: 168, maxMenuWidth: 210) { isOpen in
                HStack(spacing: 3.5) {
                    Image(systemName: quickAddPriority == .none ? "exclamationmark.circle" : quickAddPriority.symbolName).font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                    if quickAddPriority != .none { Text(quickAddPriority.localizedDisplayName).font(WorkspaceDesignTokens.pillBadgeFont()) }
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(isOpen ? 180 : 0)).opacity(0.68)
                }
            } content: { dismiss in
                WorkspaceDropdownSectionHeader(L10n.t("优先级", "Priority"))
                ForEach(TaskPriority.allCases, id: \.self) { level in
                    WorkspaceDropdownRow(title: level.localizedDisplayName, systemImage: level == .none ? "minus.circle" : level.symbolName,
                        iconColor: level == .none ? .secondary : resolvedAdaptiveTint(hex: level.colorHex, colorScheme: colorScheme),
                        trailingBadge: level.badgeText.isEmpty ? nil : level.badgeText, trailingBadgeColor: resolvedAdaptiveTint(hex: level.colorHex, colorScheme: colorScheme),
                        isSelected: quickAddPriority == level, accentColor: effectiveTint) { quickAddPriority = level; dismiss(); DispatchQueue.main.async { refocusQuickAdd() } }
                }
            }

            QuickAddIconPillButton(icon: quickAddFlagged ? "flag.fill" : "flag", tint: Color(wsHex: "#FF9500"), isActive: quickAddFlagged,
                helpText: quickAddFlagged ? L10n.t("已标旗（点击取消）", "Flagged (click to unflag)") : L10n.t("标旗新建项目", "Flag new item")) { quickAddFlagged.toggle(); refocusQuickAdd() }
        }.layoutPriority(1)
    }

    private func refocusQuickAdd() { quickAddFocusToken &+= 1 }
    private func resignActiveTextInputFocus() {
        #if canImport(AppKit)
        (hostWindow ?? keyMonitorController.hostWindow)?.makeFirstResponder(nil); NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }
    private func syncQuickAddDefaultsFromContext(resetTargetAndStage: Bool) {
        if resetTargetAndStage { quickAddTargetDatabaseId = nil; quickAddColumnId = nil }
        quickAddCustomDueDate = nil; quickAddCustomHasTime = false; quickAddPriority = .none; quickAddFlagged = false
    }

    private func submitQuickAdd() {
        let trimmed = trimmedQuickAddTitle
        guard !trimmed.isEmpty else { refocusQuickAdd(); return }
        guard let targetDb = resolvedQuickAddDatabase else { return }
        let chosenColumn = resolvedQuickAddColumn(for: targetDb); let dueDate = quickAddCustomDueDate; let forceCompleted = (chosenColumn?.isCompletedStage == true)
        if !compact {
            let activeQuery = store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !activeQuery.isEmpty && !trimmed.localizedCaseInsensitiveContains(activeQuery) { store.filterQuery = "" }
        }
        let created = withAnimation(WorkspaceDesignTokens.microSpring) {
            store.createItem(inDatabase: targetDb.id, title: trimmed, columnId: chosenColumn?.id, dueDate: dueDate, hasTime: (dueDate != nil) ? quickAddCustomHasTime : false,
                             priority: quickAddPriority, isFlagged: quickAddFlagged, linkedNoteId: contextNoteId, forceCompleted: forceCompleted, inheritActiveFilter: !compact)
        }
        if let created {
            store.selectedItemId = created.id; collapsedStageKeys.remove(created.columnId.uuidString)
            if created.isCompleted && !isCompletedSectionExpanded { isCompletedSectionExpanded = true }
        }
        if let chosenColumn, !forceCompleted, !chosenColumn.isCompletedStage { store.lastQuickAddColumnByDatabase[targetDb.id] = chosenColumn.id }
        quickAddColumnId = nil; quickAddTitle = ""; syncQuickAddDefaultsFromContext(resetTargetAndStage: false); refocusQuickAdd()
    }

    private func beginInlineEditing(_ item: WorkspaceItem) {
        if editingItemId != nil && editingItemId != item.id { commitInlineEditIfNeeded() }
        isDirectPointerRowSelect = true; store.selectedItemId = item.id; editingItemId = item.id; editingTitleDraft = item.title; editingFocusToken &+= 1
    }
    private func commitInlineEditIfNeeded() {
        guard let targetId = editingItemId else { return }
        let draft = editingTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines); editingItemId = nil
        guard !draft.isEmpty, var current = store.allItems.first(where: { $0.id == targetId }), current.title != draft else { return }
        current.title = draft; store.saveItem(current)
    }
    private func cancelInlineEdit() { editingItemId = nil; editingTitleDraft = "" }
    private func handleToggleComplete(for item: WorkspaceItem) { withAnimation(.snappy(duration: 0.24)) { store.toggleItemCompleted(id: item.id) } }

    #if canImport(AppKit)
    private func syncKeyboardMonitor() { keyMonitorController.update(handler: { handleLocalKeyDown($0) }, enabled: !compact) }
    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard !compact, let window = hostWindow ?? keyMonitorController.hostWindow, NSApp.keyWindow === window, window.isKeyWindow, window.attachedSheet == nil else { return event }
        if let activeTV = window.firstResponder as? NSTextView, activeTV.hasMarkedText() { return event }
        guard !(window.firstResponder is NSTextView),
              window.childWindows?.contains(where: { $0.isVisible && $0.level == .popUpMenu }) != true,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
        switch event.keyCode {
        case 126: moveRowSelection(delta: -1); return nil
        case 125: moveRowSelection(delta: 1); return nil
        case 49: if let sel = selectedVisibleItem { handleToggleComplete(for: sel); return nil }; return event
        case 36, 76: if let sel = selectedVisibleItem { beginInlineEditing(sel); return nil }; return event
        case 51, 117: if let sel = selectedVisibleItem { deleteSelectedItemKeepingContinuity(sel); return nil }; return event
        case 53: if store.selectedItemId != nil { store.selectedItemId = nil; return nil }; return event
        default: return event
        }
    }
    private func moveRowSelection(delta: Int) {
        let items = navigableItems; guard !items.isEmpty else { return }; isDirectPointerRowSelect = false
        if let id = store.selectedItemId, let idx = items.firstIndex(where: { $0.id == id }) { store.selectedItemId = items[max(0, min(items.count - 1, idx + delta))].id }
        else { store.selectedItemId = delta >= 0 ? items.first?.id : items.last?.id }
    }
    private func deleteSelectedItemKeepingContinuity(_ item: WorkspaceItem) {
        let items = navigableItems
        let neighborId = items.firstIndex(where: { $0.id == item.id }).flatMap { idx in idx + 1 < items.count ? items[idx + 1].id : (idx > 0 ? items[idx - 1].id : nil) }
        isDirectPointerRowSelect = false; withAnimation(WorkspaceDesignTokens.microSpring) { store.deleteItem(id: item.id); store.selectedItemId = neighborId }
    }
    #endif

    private var emptyStateView: some View {
        VStack(spacing: compact ? 6 : 10) {
            Image(systemName: liveDatabase?.icon ?? "list.bullet").font(.system(size: compact ? 22 : 30, weight: .light)).foregroundStyle(effectiveTint.opacity(0.65))
            Text(emptyTitle).font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .semibold)).foregroundStyle(.primary.opacity(0.84))
            Text(emptySubtitle).font(WorkspaceDesignTokens.bodySecondaryFont()).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 300)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, compact ? 22 : 48)
            .background(Color.clear).contentShape(Rectangle()).onTapGesture { finishEditingAndBlur {} }
    }
    private var emptyTitle: String {
        if scopeToContextNote && contextNoteId != nil { return L10n.t("暂无关联到此笔记的项目", "No items linked to this note") }
        if !store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compact { return L10n.t("没有匹配的项目", "No matching items") }
        return liveDatabase.map { L10n.t("「\($0.title)」中暂无项目", "No items in \($0.title)") } ?? L10n.t("此列表中暂无项目", "No items in this list")
    }
    private var emptySubtitle: String {
        (!store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compact)
            ? L10n.t("尝试清除搜索词或筛选条件以查看全部项目。", "Try clearing the search query or filters to see all items.")
            : L10n.t("在上方输入栏键入内容并按回车即可添加。", "Type in the bar above and press Return to add one.")
    }
}
