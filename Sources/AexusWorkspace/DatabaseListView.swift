import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

/// Resolves `#007AFF` to Apple's Dark Mode vibrant `#0A84FF` (`WorkspaceDesignTokens.adaptiveAccentBlue`)
/// while preserving all other custom hex colors across Light and Dark modes.
internal func resolvedAdaptiveTint(hex: String, colorScheme: ColorScheme) -> Color {
    let normalized = hex
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        .uppercased()
    if normalized == "007AFF" {
        return WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
    }
    return Color(wsHex: hex)
}

/// Clean Light Paper / Dark Mode `.list` view for structured `WorkspaceDatabase` items,
/// supporting both full Studio and compact inline Note block modes.
public struct DatabaseListView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase?
    public let compact: Bool
    public let accentColor: Color
    public let contextNoteId: UUID?
    public let scopeToContextNote: Bool
    public let availableNotes: [(id: UUID, title: String)]

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    // MARK: - Quick Add Composer State

    @State private var quickAddTitle: String = ""
    @State private var quickAddTargetDatabaseId: UUID? = nil
    @State private var quickAddColumnId: UUID? = nil
    @State private var quickAddCustomDueDate: Date? = nil
    @State private var quickAddCustomHasTime: Bool = false
    @State private var quickAddPriority: TaskPriority = .none
    @State private var quickAddFlagged: Bool = false
    @State private var quickAddFocusToken: Int = 0
    @State private var isQuickAddFocused: Bool = false
    @State private var isHoveringQuickAddPlus: Bool = false
    @State private var isHoveringQuickAddSubmit: Bool = false

    // MARK: - Row Interaction, Disclosure & Drag State

    @State private var expandedSubtaskItemIds: Set<UUID> = []
    @State private var subtaskFocusTokens: [UUID: Int] = [:]

    @State private var editingItemId: UUID? = nil
    @State private var editingTitleDraft: String = ""
    @State private var editingFocusToken: Int = 0

    @State private var collapsedStageKeys: Set<String> = []
    @State private var isCompletedSectionExpanded: Bool = true
    @State private var isHoveringCompletedHeader: Bool = false
    @State private var isHoveringClearCompleted: Bool = false

    @State private var draggingItemId: UUID? = nil
    @State private var dropTargetItemId: UUID? = nil
    @State private var isDirectPointerRowSelect: Bool = false

    #if canImport(AppKit)
    @State private var hostWindow: NSWindow? = nil
    @StateObject private var keyMonitorController = DatabaseListKeyMonitorController()
    #endif

    public init(
        store: WorkspaceStore,
        database: WorkspaceDatabase?,
        compact: Bool = false,
        accentColor: Color,
        contextNoteId: UUID? = nil,
        scopeToContextNote: Bool = false,
        availableNotes: [(id: UUID, title: String)] = []
    ) {
        self.store = store
        self.database = database
        self.compact = compact
        self.accentColor = accentColor
        self.contextNoteId = contextNoteId
        self.scopeToContextNote = scopeToContextNote
        self.availableNotes = availableNotes
    }

    // MARK: - Resolved Context & Collections

    private var liveDatabase: WorkspaceDatabase? {
        guard let database else { return nil }
        return store.databases.first(where: { $0.id == database.id }) ?? database
    }

    private var effectiveTint: Color {
        if let liveDatabase {
            return resolvedAdaptiveTint(hex: liveDatabase.colorHex, colorScheme: colorScheme)
        }
        return WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
    }

    private var resolvedQuickAddDatabase: WorkspaceDatabase? {
        if let liveDatabase {
            return liveDatabase
        }
        if let explicitId = quickAddTargetDatabaseId,
           let matched = store.databases.first(where: { $0.id == explicitId }) {
            return matched
        }
        return store.resolvedDefaultDatabase(explicit: nil)
    }

    private func resolvedQuickAddColumn(for targetDb: WorkspaceDatabase) -> KanbanColumn? {
        if let explicitColId = quickAddColumnId,
           let col = targetDb.sortedColumns.first(where: { $0.id == explicitColId }) {
            return col
        }
        return store.resolvedDefaultColumn(for: targetDb)
    }

    private var displayedItems: [WorkspaceItem] {
        guard let liveDatabase else { return [] }
        let base = store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact)
        if scopeToContextNote, let contextNoteId {
            return base.filter { $0.linkedNoteId == contextNoteId }
        }
        return base
    }

    private var activeItems: [WorkspaceItem] {
        displayedItems.filter { !$0.isCompleted }
    }

    private var completedSectionItems: [WorkspaceItem] {
        guard liveDatabase != nil else { return [] }
        return displayedItems.filter(\.isCompleted)
    }

    private var isManualReorderEnabled: Bool {
        liveDatabase != nil && !compact && store.sortKey == .manual && store.sortAscending
    }

    private var isGroupingByStage: Bool {
        !compact && store.groupByStageInList
    }

    private struct StageSectionGroup: Identifiable {
        let id: String
        let title: String
        let colorHex: String
        let columnId: UUID?
        let items: [WorkspaceItem]
    }

    private var groupedActiveSections: [StageSectionGroup] {
        guard !activeItems.isEmpty else { return [] }

        if let db = liveDatabase {
            var groups: [StageSectionGroup] = []
            var assignedIds = Set<UUID>()

            for column in db.sortedColumns {
                let matching = activeItems.filter { $0.columnId == column.id }
                guard !matching.isEmpty else { continue }
                for item in matching {
                    assignedIds.insert(item.id)
                }
                groups.append(
                    StageSectionGroup(
                        id: column.id.uuidString,
                        title: column.localizedDisplayName,
                        colorHex: column.colorHex,
                        columnId: column.id,
                        items: matching
                    )
                )
            }

            let unassigned = activeItems.filter { !assignedIds.contains($0.id) }
            if !unassigned.isEmpty {
                groups.append(
                    StageSectionGroup(
                        id: "unassigned",
                        title: L10n.t("其他", "Other"),
                        colorHex: "#8E8E93",
                        columnId: nil,
                        items: unassigned
                    )
                )
            }
            return groups
        } else {
            let dbMap = Dictionary(uniqueKeysWithValues: store.databases.map { ($0.id, $0) })
            var orderedKeys: [String] = []
            var bucketItems: [String: [WorkspaceItem]] = [:]
            var bucketMeta: [String: (title: String, colorHex: String)] = [:]

            for item in activeItems {
                let col = dbMap[item.databaseId]?.columns.first(where: { $0.id == item.columnId })
                let rawKey = col?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "other"
                let normalizedKey = rawKey.isEmpty ? "other" : rawKey.lowercased()
                let localizedTitle = col?.localizedDisplayName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = localizedTitle.isEmpty ? L10n.t("其他", "Other") : localizedTitle
                if bucketItems[normalizedKey] == nil {
                    orderedKeys.append(normalizedKey)
                    bucketMeta[normalizedKey] = (title: title, colorHex: col?.colorHex ?? "#8E8E93")
                }
                bucketItems[normalizedKey, default: []].append(item)
            }

            return orderedKeys.compactMap { key in
                guard let items = bucketItems[key], !items.isEmpty,
                      let meta = bucketMeta[key] else {
                    return nil
                }
                return StageSectionGroup(
                    id: "smart-stage-\(key)",
                    title: meta.title,
                    colorHex: meta.colorHex,
                    columnId: nil,
                    items: items
                )
            }
        }
    }

    /// Ordered items reachable via `↑` / `↓` keyboard navigation in the current visual layout.
    private var navigableItems: [WorkspaceItem] {
        var ordered: [WorkspaceItem] = []
        if isGroupingByStage {
            for section in groupedActiveSections where !collapsedStageKeys.contains(section.id) {
                ordered.append(contentsOf: section.items)
            }
        } else {
            ordered.append(contentsOf: activeItems)
        }
        if liveDatabase != nil && isCompletedSectionExpanded {
            ordered.append(contentsOf: completedSectionItems)
        }
        return ordered
    }

    private var selectedVisibleItem: WorkspaceItem? {
        guard let selectedId = store.selectedItemId else { return nil }
        return navigableItems.first(where: { $0.id == selectedId })
            ?? displayedItems.first(where: { $0.id == selectedId })
    }

    // MARK: - Body

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            quickAddBar
                .padding(.horizontal, compact ? 10 : 18)
                .padding(.vertical, compact ? 8 : 11)

            Rectangle()
                .fill(WorkspaceDesignTokens.hairline(colorScheme))
                .frame(height: 1)

            if displayedItems.isEmpty {
                emptyStateView
            } else {
                listScrollContent
            }
        }
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
        #if canImport(AppKit)
        .background(
            DatabaseListWindowObserverRepresentable(
                controller: keyMonitorController,
                isMonitorEnabled: !compact,
                onKeyDown: { event in
                    handleLocalKeyDown(event)
                },
                onWindowChange: { window in
                    if hostWindow !== window {
                        hostWindow = window
                    }
                }
            )
        )
        #endif
        .onAppear {
            syncQuickAddDefaultsFromContext(resetTargetAndStage: true)
            #if canImport(AppKit)
            syncKeyboardMonitor()
            #endif
        }
        .onDisappear {
            commitInlineEditIfNeeded()
            draggingItemId = nil
            dropTargetItemId = nil
            #if canImport(AppKit)
            keyMonitorController.tearDown()
            #endif
        }
        .onChange(of: database?.id) { _, _ in
            commitInlineEditIfNeeded()
            syncQuickAddDefaultsFromContext(resetTargetAndStage: true)
            #if canImport(AppKit)
            syncKeyboardMonitor()
            #endif
        }
        .onChange(of: resolvedQuickAddDatabase?.defaultNewItemColumn?.id) { _, _ in
            if trimmedQuickAddTitle.isEmpty {
                quickAddColumnId = nil
            }
        }
        .onChange(of: resolvedQuickAddDatabase?.explicitDefaultNewItemColumn?.id) { _, _ in
            if trimmedQuickAddTitle.isEmpty {
                quickAddColumnId = nil
            }
        }
        .onChange(of: store.quickAddFocusRequestToken) { _, _ in
            guard !compact else { return }
            commitInlineEditIfNeeded()
            refocusQuickAdd()
        }
        .onChange(of: store.searchFocusRequestToken) { _, _ in
            guard !compact else { return }
            commitInlineEditIfNeeded()
        }
    }

    // MARK: - List Scroll Content (`ScrollViewReader` Auto-Scroll)

    private var listScrollContent: some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if isGroupingByStage {
                        ForEach(groupedActiveSections) { section in
                            stageSectionView(section)
                        }
                    } else {
                        ForEach(activeItems) { item in
                            listRowContainer(for: item, hideStagePill: false)
                        }
                    }

                    if liveDatabase != nil && !completedSectionItems.isEmpty {
                        completedSectionView
                    }
                }
                .padding(.top, compact ? 2 : 6)
                .padding(.bottom, !compact && store.activeUndoBanner != nil ? 64 : (compact ? 2 : 12))
            }
            .frame(minHeight: compact ? min(CGFloat(displayedItems.count) * 46 + 12, 240) : 0)
            .background(
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        commitInlineEditIfNeeded()
                        resignActiveTextInputFocus()
                        if store.selectedItemId != nil {
                            store.selectedItemId = nil
                        }
                    }
            )
            .onChange(of: store.selectedItemId) { _, selectedId in
                guard !compact, let selectedId else {
                    isDirectPointerRowSelect = false
                    return
                }
                let wasPointerClick = isDirectPointerRowSelect
                isDirectPointerRowSelect = false
                guard displayedItems.contains(where: { $0.id == selectedId }) else { return }

                if wasPointerClick {
                    scrollProxy.scrollTo(selectedId)
                } else {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        scrollProxy.scrollTo(selectedId, anchor: .center)
                    }
                }
            }
        }
        .onContinuousHover { phase in
            if case .active = phase, draggingItemId != nil {
                #if canImport(AppKit)
                guard NSEvent.pressedMouseButtons == 0 else { return }
                #endif
                draggingItemId = nil
                dropTargetItemId = nil
            }
        }
    }

    @ViewBuilder
    private func stageSectionView(_ section: StageSectionGroup) -> some View {
        let isCollapsed = collapsedStageKeys.contains(section.id)
        let stageColor = resolvedAdaptiveTint(hex: section.colorHex, colorScheme: colorScheme)

        StageSectionHeaderRow(
            title: section.title,
            count: section.items.count,
            color: stageColor,
            isCollapsed: isCollapsed
        ) {
            commitInlineEditIfNeeded()
            resignActiveTextInputFocus()
            withAnimation(WorkspaceDesignTokens.microSpring) {
                if collapsedStageKeys.contains(section.id) {
                    collapsedStageKeys.remove(section.id)
                } else {
                    collapsedStageKeys.insert(section.id)
                }
            }
        }

        if !isCollapsed {
            ForEach(section.items) { item in
                listRowContainer(for: item, hideStagePill: true)
            }
        }
    }

    @ViewBuilder
    private var completedSectionView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        isCompletedSectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: WorkspaceDesignTokens.sectionChevron, weight: .bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isCompletedSectionExpanded ? 90 : 0))

                        Circle()
                            .fill(WorkspaceDesignTokens.completedColor)
                            .frame(width: 7, height: 7)

                        Text(L10n.t("已完成", "Completed"))
                            .font(WorkspaceDesignTokens.sectionHeaderFont())
                            .foregroundStyle(.secondary)

                        Text("\(completedSectionItems.count)")
                            .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(WorkspaceDesignTokens.chipFill(colorScheme), in: Capsule())
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        isHoveringCompletedHeader ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear,
                        in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringCompletedHeader = hovering
                    }
                }

                Spacer()

                if !compact, let db = liveDatabase {
                    Button {
                        commitInlineEditIfNeeded()
                        resignActiveTextInputFocus()
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.clearCompletedItems(inDatabase: db.id)
                        }
                    } label: {
                        Text(L10n.t("清除已完成", "Clear Completed"))
                            .font(WorkspaceDesignTokens.pillBadgeFont(weight: .medium))
                            .foregroundStyle(isHoveringClearCompleted ? WorkspaceDesignTokens.overdueColor : .secondary)
                            .padding(.horizontal, 9)
                            .frame(height: WorkspaceDesignTokens.pillHeight)
                            .background(
                                isHoveringClearCompleted
                                    ? WorkspaceDesignTokens.overdueColor.opacity(0.12)
                                    : WorkspaceDesignTokens.subtleFill(colorScheme),
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.14)) {
                            isHoveringClearCompleted = hovering
                        }
                    }
                    .help(L10n.t("删除「\(db.title)」中的所有已完成项（可按 ⌘Z 撤销）", "Delete all completed items in \(db.title) (Undoable with ⌘Z)"))
                }
            }
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.top, 12)
            .padding(.bottom, 4)

            if isCompletedSectionExpanded {
                ForEach(completedSectionItems) { item in
                    let isCompletedStage = liveDatabase?.columns.first(where: { $0.id == item.columnId })?.isCompletedStage == true
                    listRowContainer(for: item, hideStagePill: isCompletedStage)
                }
            }
        }
    }

    @ViewBuilder
    private func dropIndicatorBar() -> some View {
        HStack(spacing: 0) {
            Circle()
                .fill(effectiveTint)
                .frame(width: 6, height: 6)
            Rectangle()
                .fill(effectiveTint)
                .frame(height: 2)
        }
        .padding(.leading, compact ? 10 : 18)
        .padding(.trailing, compact ? 10 : 18)
        .transition(.opacity)
    }

    @ViewBuilder
    private func listRowContainer(for item: WorkspaceItem, hideStagePill: Bool) -> some View {
        let itemDb = liveDatabase ?? store.database(for: item)
        let itemColumn = itemDb?.columns.first(where: { $0.id == item.columnId })
        let isSelected = !compact && store.selectedItemId == item.id
        let isEditing = editingItemId == item.id
        let isExpanded = expandedSubtaskItemIds.contains(item.id)
        let canDragRow = isManualReorderEnabled && !item.isCompleted && !isEditing
        let isDropTarget = canDragRow && dropTargetItemId == item.id && draggingItemId != item.id

        let isDraggingDownwardInList: Bool = {
            guard isDropTarget,
                  let dragId = draggingItemId,
                  let draggedItem = activeItems.first(where: { $0.id == dragId }) else {
                return false
            }
            if isGroupingByStage {
                guard draggedItem.columnId == item.columnId else {
                    return false
                }
                let sameColIds = activeItems.filter { $0.columnId == item.columnId }.map(\.id)
                guard let srcIdx = sameColIds.firstIndex(of: dragId),
                      let dstIdx = sameColIds.firstIndex(of: item.id) else {
                    return false
                }
                return srcIdx < dstIdx
            } else {
                let flatIds = activeItems.map(\.id)
                guard let srcIdx = flatIds.firstIndex(of: dragId),
                      let dstIdx = flatIds.firstIndex(of: item.id) else {
                    return false
                }
                return srcIdx < dstIdx
            }
        }()

        VStack(alignment: .leading, spacing: 0) {
            if isDropTarget && !isDraggingDownwardInList {
                dropIndicatorBar()
            }

            DatabaseListRowView(
                store: store,
                item: item,
                database: itemDb,
                column: itemColumn,
                showDatabaseBadge: false,
                hideStagePill: hideStagePill,
                hideLinkedNoteBadge: scopeToContextNote && item.linkedNoteId == contextNoteId,
                linkedNoteTitle: item.linkedNoteId.flatMap { id in availableNotes.first(where: { $0.id == id })?.title },
                compact: compact,
                accentColor: effectiveTint,
                isSelected: isSelected,
                isEditingTitle: isEditing,
                editingTitleDraft: Binding(
                    get: { editingItemId == item.id ? editingTitleDraft : item.title },
                    set: { newVal in
                        if editingItemId == item.id {
                            editingTitleDraft = newVal
                        }
                    }
                ),
                editingFocusToken: editingItemId == item.id ? editingFocusToken : 0,
                isSubtasksExpanded: isExpanded,
                subtaskFocusToken: subtaskFocusTokens[item.id] ?? 0,
                onSelectRow: {
                    if editingItemId != nil && editingItemId != item.id {
                        commitInlineEditIfNeeded()
                    }
                    if editingItemId != item.id {
                        resignActiveTextInputFocus()
                    }
                    if store.selectedItemId != item.id {
                        isDirectPointerRowSelect = true
                        store.selectedItemId = item.id
                    }
                },
                onTitleTap: {
                    if compact {
                        resignActiveTextInputFocus()
                        store.openItemDetail(item)
                        return
                    }
                    if store.selectedItemId == item.id {
                        beginInlineEditing(item)
                    } else {
                        commitInlineEditIfNeeded()
                        resignActiveTextInputFocus()
                        isDirectPointerRowSelect = true
                        store.selectedItemId = item.id
                    }
                },
                onBlurInlineTitle: {
                    commitInlineEditIfNeeded()
                },
                onCommitInlineTitle: {
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                },
                onCancelInlineTitle: {
                    cancelInlineEdit()
                    resignActiveTextInputFocus()
                },
                onToggleComplete: {
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    handleToggleComplete(for: item)
                },
                onInspect: {
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    isDirectPointerRowSelect = true
                    store.selectedItemId = item.id
                    store.openItemDetail(item)
                },
                onToggleFlag: {
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    var updated = item
                    updated.isFlagged.toggle()
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.saveItem(updated)
                    }
                },
                onChangePriority: { newPriority in
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    var updated = item
                    updated.priority = newPriority
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.saveItem(updated)
                    }
                },
                onSetDueDate: { newDate in
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    var updated = item
                    updated.dueDate = newDate
                    if newDate == nil {
                        updated.hasTime = false
                    }
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.saveItem(updated)
                    }
                },
                onUpdateDueDateAndTime: { newDate, newHasTime in
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    var updated = item
                    updated.dueDate = newDate
                    updated.hasTime = (newDate != nil) ? newHasTime : false
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.saveItem(updated)
                    }
                },
                onMoveToColumn: { targetColumnId in
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.moveItemToColumn(itemId: item.id, columnId: targetColumnId)
                    }
                },
                onToggleSubtaskDrawer: { focusInput in
                    commitInlineEditIfNeeded()
                    let willFocusSubtaskField = focusInput
                        || (!expandedSubtaskItemIds.contains(item.id) && item.subtasks.isEmpty)
                    if !willFocusSubtaskField {
                        resignActiveTextInputFocus()
                    }
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        if focusInput {
                            expandedSubtaskItemIds.insert(item.id)
                            subtaskFocusTokens[item.id, default: 0] &+= 1
                        } else if expandedSubtaskItemIds.contains(item.id) {
                            expandedSubtaskItemIds.remove(item.id)
                        } else {
                            expandedSubtaskItemIds.insert(item.id)
                            if item.subtasks.isEmpty {
                                subtaskFocusTokens[item.id, default: 0] &+= 1
                            }
                        }
                    }
                },
                onRequestSubtaskInputRefocus: {
                    subtaskFocusTokens[item.id, default: 0] &+= 1
                },
                onOpenDatabase: { targetDbId in
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.selectDatabase(targetDbId, viewType: .list)
                    }
                },
                onOpenLinkedNote: { noteId in
                    commitInlineEditIfNeeded()
                    resignActiveTextInputFocus()
                    store.onOpenLinkedNote?(noteId)
                },
                onDelete: {
                    if editingItemId == item.id {
                        editingItemId = nil
                    } else {
                        commitInlineEditIfNeeded()
                    }
                    resignActiveTextInputFocus()
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.deleteItem(id: item.id)
                    }
                }
            )
            .modifier(
                OptionalListRowDragModifier(
                    enabled: canDragRow,
                    isGroupingByStage: isGroupingByStage,
                    itemId: item.id,
                    targetItem: item,
                    databaseId: liveDatabase?.id,
                    store: store,
                    draggingItemId: $draggingItemId,
                    dropTargetItemId: $dropTargetItemId
                )
            )

            if isDropTarget && isDraggingDownwardInList {
                dropIndicatorBar()
            }

            Rectangle()
                .fill(WorkspaceDesignTokens.hairline(colorScheme))
                .frame(height: 0.5)
                .padding(.leading, compact ? 36 : 48)
        }
        .id(item.id)
    }

    // MARK: - Rock-Solid Quick Add Composer

    private var trimmedQuickAddTitle: String {
        quickAddTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var quickAddFocusTooltip: String {
        L10n.t("聚焦快速添加 (⌘N)", "Focus Quick Add (⌘N)")
    }

    private var quickAddBar: some View {
        let targetDb = resolvedQuickAddDatabase
        let activeStage = targetDb.flatMap { resolvedQuickAddColumn(for: $0) }
        let hasText = !trimmedQuickAddTitle.isEmpty

        return HStack(spacing: compact ? 8 : 10) {
            // Leading interactive `+` button (submits when text is non-empty, focuses composer when empty)
            Button {
                if hasText {
                    submitQuickAdd()
                } else {
                    refocusQuickAdd()
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(isHoveringQuickAddPlus ? effectiveTint.opacity(0.14) : Color.clear)
                        .frame(width: compact ? 22 : 26, height: compact ? 22 : 26)
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: compact ? 16 : 18, weight: .semibold))
                        .foregroundStyle(effectiveTint)
                        .scaleEffect(isHoveringQuickAddPlus ? 1.05 : 1.0)
                }
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringQuickAddPlus = hovering
                }
            }
            .help(hasText ? L10n.t("添加项目 (回车)", "Add item (Return)") : quickAddFocusTooltip)

            // IME-safe single-line text field (retains native I-beam cursor)
            Group {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $quickAddTitle,
                    placeholder: quickAddPlaceholder,
                    font: .systemFont(
                        ofSize: compact ? WorkspaceDesignTokens.compactRowTitle : WorkspaceDesignTokens.rowTitle,
                        weight: .regular
                    ),
                    focusToken: quickAddFocusToken,
                    onFocusChange: { focused in
                        isQuickAddFocused = focused
                        if focused && editingItemId != nil {
                            commitInlineEditIfNeeded()
                        }
                    },
                    onMoveDown: {
                        if !compact, trimmedQuickAddTitle.isEmpty, let first = navigableItems.first {
                            resignActiveTextInputFocus()
                            store.selectedItemId = first.id
                        }
                    },
                    onCancel: {
                        if !quickAddTitle.isEmpty {
                            quickAddTitle = ""
                        } else {
                            resignActiveTextInputFocus()
                        }
                    },
                    onSubmit: {
                        submitQuickAdd()
                    }
                )
                .frame(height: compact ? 20 : 22)
                #else
                TextField(quickAddPlaceholder, text: $quickAddTitle)
                    .textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .regular))
                    .onSubmit { submitQuickAdd() }
                #endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            quickAddInlinePills(targetDb: targetDb, activeStage: activeStage)

            // Layout-stable trailing Add button (crisp legibility in both Light & Dark modes)
            Button {
                submitQuickAdd()
            } label: {
                Text(L10n.t("添加", "Add"))
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .foregroundStyle(
                        hasText
                            ? Color.white
                            : Color.secondary.opacity(colorScheme == .dark ? 0.82 : 0.68)
                    )
                    .padding(.horizontal, 11)
                    .frame(height: WorkspaceDesignTokens.pillHeight)
                    .background(
                        hasText
                            ? (isHoveringQuickAddSubmit ? effectiveTint.opacity(0.88) : effectiveTint)
                            : WorkspaceDesignTokens.chipFill(colorScheme),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                hasText ? Color.clear : WorkspaceDesignTokens.border(colorScheme),
                                lineWidth: 0.75
                            )
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!hasText)
            .workspacePointingHand(hasText)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringQuickAddSubmit = hovering
                }
            }
            .animation(WorkspaceDesignTokens.microSpring, value: hasText)
            .help(L10n.t("添加项目 (回车)", "Add item (Return)"))
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 6 : 7)
        .background(
            RoundedRectangle(cornerRadius: compact ? 8 : WorkspaceDesignTokens.cardCornerRadius, style: .continuous)
                .fill(WorkspaceDesignTokens.cardBackground(colorScheme))
                .contentShape(RoundedRectangle(cornerRadius: compact ? 8 : WorkspaceDesignTokens.cardCornerRadius, style: .continuous))
                .onTapGesture {
                    refocusQuickAdd()
                }
        )
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 8 : WorkspaceDesignTokens.cardCornerRadius, style: .continuous)
                .stroke(
                    isQuickAddFocused
                        ? effectiveTint.opacity(0.55)
                        : WorkspaceDesignTokens.border(colorScheme),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
    }

    private var quickAddPlaceholder: String {
        if scopeToContextNote && contextNoteId != nil {
            if let liveDatabase {
                return L10n.t("在「\(liveDatabase.title)」中为当前笔记添加项目…", "Add Item for This Note in \(liveDatabase.title)…")
            }
            return L10n.t("为当前笔记添加项目…", "Add Item for This Note…")
        }
        if let liveDatabase {
            return L10n.t("在「\(liveDatabase.title)」中新建项目…", "New Item in \(liveDatabase.title)…")
        }
        return L10n.t("新建项目…", "New Item…")
    }

    @ViewBuilder
    private func quickAddInlinePills(targetDb: WorkspaceDatabase?, activeStage: KanbanColumn?) -> some View {
        HStack(spacing: compact ? 4.5 : 6) {
            // 1. Stage selector pill (Custom Popover Dropdown — never hardcoded to To Do!)
            if let targetDb, !targetDb.sortedColumns.isEmpty, let activeStage {
                let selectableColumns = targetDb.sortedColumns
                let stageColor = resolvedAdaptiveTint(hex: activeStage.colorHex, colorScheme: colorScheme)
                let isExplicitDefault = targetDb.explicitDefaultNewItemColumn?.id == activeStage.id

                QuickAddMenuPill(
                    tint: stageColor,
                    isHighlighted: true,
                    helpText: L10n.t("目标阶段（可按列表分别设置）", "Target stage (configurable per list)"),
                    minMenuWidth: 215,
                    maxMenuWidth: 290
                ) { isOpen in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(stageColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(activeStage.localizedDisplayName)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .lineLimit(1)
                            .workspacePillMaxWidth(compact ? 96 : 116)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .opacity(0.72)
                    }
                } content: { dismiss in
                    WorkspaceDropdownSectionHeader(L10n.t("阶段", "Stage"))
                    ForEach(selectableColumns) { col in
                        let colColor = resolvedAdaptiveTint(hex: col.colorHex, colorScheme: colorScheme)
                        let isDefaultCol = (targetDb.explicitDefaultNewItemColumn?.id == col.id)
                        WorkspaceDropdownRow(
                            title: col.localizedDisplayName,
                            dotColor: colColor,
                            trailingBadge: isDefaultCol ? "★" : (col.isCompletedStage ? L10n.t("完成", "Done") : nil),
                            trailingBadgeColor: isDefaultCol ? Color(wsHex: "#FF9500") : WorkspaceDesignTokens.completedColor,
                            isSelected: col.id == activeStage.id,
                            accentColor: effectiveTint
                        ) {
                            quickAddColumnId = col.id
                            if !col.isCompletedStage {
                                store.lastQuickAddColumnByDatabase[targetDb.id] = col.id
                            }
                            dismiss()
                            DispatchQueue.main.async {
                                refocusQuickAdd()
                            }
                        }
                    }

                    WorkspaceDropdownDivider()

                    WorkspaceDropdownRow(
                        title: isExplicitDefault
                            ? L10n.t("清除默认阶段", "Clear Default Stage")
                            : L10n.t("将「\(activeStage.localizedDisplayName)」设为默认", "Set '\(activeStage.localizedDisplayName)' as Default"),
                        systemImage: isExplicitDefault ? "star.slash" : "star",
                        iconColor: Color(wsHex: "#FF9500"),
                        accentColor: effectiveTint
                    ) {
                        store.setDefaultColumn(
                            databaseId: targetDb.id,
                            columnId: isExplicitDefault ? nil : activeStage.id
                        )
                        quickAddColumnId = nil
                        dismiss()
                        DispatchQueue.main.async {
                            refocusQuickAdd()
                        }
                    }
                }
            }

            // 2. Due Date custom popover pill (`WorkspaceCustomDatePopover` — Quick Pick + Graphical Calendar + Smart Time)
            let resolvedQuickAddDate: Date? = quickAddCustomDueDate
            let quickAddDateLabel: String = {
                if let custom = quickAddCustomDueDate {
                    return WorkspaceDateFormatting.formattedDueDate(custom, hasTime: quickAddCustomHasTime)
                }
                return L10n.t("日期", "Date")
            }()

            QuickAddMenuPill(
                tint: effectiveTint,
                isHighlighted: resolvedQuickAddDate != nil,
                helpText: L10n.t("新建项目的截止日期", "Due date for new item"),
                minMenuWidth: 268,
                maxMenuWidth: 268,
                maxMenuHeight: 540
            ) { isOpen in
                HStack(spacing: 4) {
                    Image(systemName: quickAddCustomHasTime ? "clock" : "calendar")
                        .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                    Text(quickAddDateLabel)
                        .font(WorkspaceDesignTokens.pillBadgeFont())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .opacity(0.72)
                }
            } content: { dismiss in
                WorkspaceCustomDatePopover(
                    dueDate: Binding<Date?>(
                        get: { quickAddCustomDueDate },
                        set: { picked in
                            quickAddCustomDueDate = picked
                            if picked == nil {
                                quickAddCustomHasTime = false
                            }
                        }
                    ),
                    hasTime: $quickAddCustomHasTime,
                    allowsTimeSelection: true,
                    showsClearOption: true,
                    accentColor: effectiveTint,
                    onDateAndTimeChange: { picked, nextHasTime in
                        quickAddCustomDueDate = picked
                        quickAddCustomHasTime = (picked != nil) ? nextHasTime : false
                    },
                    onDismiss: {
                        dismiss()
                        DispatchQueue.main.async {
                            refocusQuickAdd()
                        }
                    }
                )
            }

            // 3. Priority custom popover pill
            QuickAddMenuPill(
                tint: quickAddPriority == .none ? .secondary : resolvedAdaptiveTint(hex: quickAddPriority.colorHex, colorScheme: colorScheme),
                isHighlighted: quickAddPriority != .none,
                helpText: L10n.t("优先级", "Priority"),
                minMenuWidth: 168,
                maxMenuWidth: 210
            ) { isOpen in
                HStack(spacing: 3.5) {
                    Image(systemName: quickAddPriority == .none ? "exclamationmark.circle" : quickAddPriority.symbolName)
                        .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                    if quickAddPriority != .none {
                        Text(quickAddPriority.localizedDisplayName)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .opacity(0.68)
                }
            } content: { dismiss in
                WorkspaceDropdownSectionHeader(L10n.t("优先级", "Priority"))
                ForEach(TaskPriority.allCases, id: \.self) { level in
                    WorkspaceDropdownRow(
                        title: level.localizedDisplayName,
                        systemImage: level == .none ? "minus.circle" : level.symbolName,
                        iconColor: level == .none
                            ? .secondary
                            : resolvedAdaptiveTint(hex: level.colorHex, colorScheme: colorScheme),
                        trailingBadge: level.badgeText.isEmpty ? nil : level.badgeText,
                        trailingBadgeColor: resolvedAdaptiveTint(hex: level.colorHex, colorScheme: colorScheme),
                        isSelected: quickAddPriority == level,
                        accentColor: effectiveTint
                    ) {
                        quickAddPriority = level
                        dismiss()
                        DispatchQueue.main.async {
                            refocusQuickAdd()
                        }
                    }
                }
            }

            // 4. Flag toggle pill
            QuickAddIconPillButton(
                icon: quickAddFlagged ? "flag.fill" : "flag",
                tint: Color(wsHex: "#FF9500"),
                isActive: quickAddFlagged,
                helpText: quickAddFlagged ? L10n.t("已标旗（点击取消）", "Flagged (click to unflag)") : L10n.t("标旗新建项目", "Flag new item")
            ) {
                quickAddFlagged.toggle()
                refocusQuickAdd()
            }
        }
        .layoutPriority(1)
    }

    private func refocusQuickAdd() {
        quickAddFocusToken &+= 1
    }

    private func resignActiveTextInputFocus() {
        #if canImport(AppKit)
        if let targetWindow = hostWindow ?? keyMonitorController.hostWindow {
            targetWindow.makeFirstResponder(nil)
        }
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }

    private func syncQuickAddDefaultsFromContext(resetTargetAndStage: Bool) {
        if resetTargetAndStage {
            quickAddTargetDatabaseId = nil
            quickAddColumnId = nil
        }

        quickAddCustomDueDate = nil
        quickAddCustomHasTime = false
        quickAddPriority = .none
        quickAddFlagged = false
    }

    private func submitQuickAdd() {
        let trimmed = trimmedQuickAddTitle
        guard !trimmed.isEmpty else {
            refocusQuickAdd()
            return
        }

        guard let targetDb = resolvedQuickAddDatabase else {
            return
        }

        let chosenColumn = resolvedQuickAddColumn(for: targetDb)
        let dueDate = quickAddCustomDueDate
        let hasTime = (dueDate != nil) ? quickAddCustomHasTime : false
        let forceCompleted = (chosenColumn?.isCompletedStage == true)

        // Ensure newly added item never vanishes behind an incompatible text search query
        if !compact {
            let activeQuery = store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !activeQuery.isEmpty && !trimmed.localizedCaseInsensitiveContains(activeQuery) {
                store.filterQuery = ""
            }
        }

        let created = withAnimation(WorkspaceDesignTokens.microSpring) {
            store.createItem(
                inDatabase: targetDb.id,
                title: trimmed,
                columnId: chosenColumn?.id,
                dueDate: dueDate,
                hasTime: hasTime,
                priority: quickAddPriority,
                isFlagged: quickAddFlagged,
                linkedNoteId: contextNoteId,
                forceCompleted: forceCompleted,
                inheritActiveFilter: !compact
            )
        }

        if let created {
            store.selectedItemId = created.id
            collapsedStageKeys.remove(created.columnId.uuidString)
            if created.isCompleted && !isCompletedSectionExpanded {
                isCompletedSectionExpanded = true
            }
        }

        if let chosenColumn,
           !forceCompleted,
           !chosenColumn.isCompletedStage {
            store.lastQuickAddColumnByDatabase[targetDb.id] = chosenColumn.id
        }
        quickAddColumnId = nil

        quickAddTitle = ""
        syncQuickAddDefaultsFromContext(resetTargetAndStage: false)
        refocusQuickAdd()
    }

    // MARK: - Inline Editing & Completion Helpers

    private func beginInlineEditing(_ item: WorkspaceItem) {
        if editingItemId != nil && editingItemId != item.id {
            commitInlineEditIfNeeded()
        }
        isDirectPointerRowSelect = true
        store.selectedItemId = item.id
        editingItemId = item.id
        editingTitleDraft = item.title
        editingFocusToken &+= 1
    }

    private func commitInlineEditIfNeeded() {
        guard let targetId = editingItemId else { return }
        let draft = editingTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingItemId = nil
        guard !draft.isEmpty,
              var current = store.allItems.first(where: { $0.id == targetId }),
              current.title != draft else {
            return
        }
        current.title = draft
        store.saveItem(current)
    }

    private func cancelInlineEdit() {
        editingItemId = nil
        editingTitleDraft = ""
    }

    private func handleToggleComplete(for item: WorkspaceItem) {
        withAnimation(.snappy(duration: 0.24)) {
            store.toggleItemCompleted(id: item.id)
        }
    }

    // MARK: - Item-Level Local Keyboard Monitor (Studio-Wide Shortcuts Owned by `DatabaseStudioView`)

    #if canImport(AppKit)
    private func syncKeyboardMonitor() {
        keyMonitorController.update(
            handler: { event in
                handleLocalKeyDown(event)
            },
            enabled: !compact
        )
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard !compact else { return event }
        guard let window = hostWindow ?? keyMonitorController.hostWindow,
              NSApp.keyWindow === window,
              window.isKeyWindow,
              window.attachedSheet == nil else {
            return event
        }

        // Never intercept while active NSTextView is composing CJK IME marked candidates.
        if let activeTextView = window.firstResponder as? NSTextView,
           activeTextView.hasMarkedText() {
            return event
        }

        let isTextInputActive = (window.firstResponder is NSTextView)

        // Single-key list navigation when no text editor/field is firstResponder
        guard !isTextInputActive else {
            return event
        }

        let relevantMods = event.modifierFlags.intersection([.command, .control, .option])
        guard relevantMods.isEmpty else {
            return event
        }

        switch event.keyCode {
        case 126: // Up arrow
            moveRowSelection(delta: -1)
            return nil

        case 125: // Down arrow
            moveRowSelection(delta: 1)
            return nil

        case 49: // Space -> toggle complete
            if let selected = selectedVisibleItem {
                handleToggleComplete(for: selected)
                return nil
            }
            return event

        case 36, 76: // Return / Enter -> inline edit selected row
            if let selected = selectedVisibleItem {
                beginInlineEditing(selected)
                return nil
            }
            return event

        case 51, 117: // Delete / Forward Delete -> delete selected row with neighbor selection
            if let selected = selectedVisibleItem {
                deleteSelectedItemKeepingContinuity(selected)
                return nil
            }
            return event

        case 53: // Escape -> clear selection
            if store.selectedItemId != nil {
                store.selectedItemId = nil
                return nil
            }
            return event

        default:
            return event
        }
    }

    private func moveRowSelection(delta: Int) {
        let items = navigableItems
        guard !items.isEmpty else { return }
        isDirectPointerRowSelect = false
        if let currentId = store.selectedItemId,
           let currentIndex = items.firstIndex(where: { $0.id == currentId }) {
            let nextIndex = max(0, min(items.count - 1, currentIndex + delta))
            store.selectedItemId = items[nextIndex].id
        } else {
            store.selectedItemId = delta >= 0 ? items.first?.id : items.last?.id
        }
    }

    private func deleteSelectedItemKeepingContinuity(_ item: WorkspaceItem) {
        let items = navigableItems
        let neighborId: UUID?
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            if idx + 1 < items.count {
                neighborId = items[idx + 1].id
            } else if idx > 0 {
                neighborId = items[idx - 1].id
            } else {
                neighborId = nil
            }
        } else {
            neighborId = nil
        }

        isDirectPointerRowSelect = false
        withAnimation(WorkspaceDesignTokens.microSpring) {
            store.deleteItem(id: item.id)
            store.selectedItemId = neighborId
        }
    }
    #endif

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: compact ? 6 : 10) {
            Image(systemName: liveDatabase?.icon ?? "list.bullet")
                .font(.system(size: compact ? 22 : 30, weight: .light))
                .foregroundStyle(effectiveTint.opacity(0.65))

            Text(emptyTitle)
                .font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.84))

            Text(emptySubtitle)
                .font(WorkspaceDesignTokens.bodySecondaryFont())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, compact ? 22 : 48)
        .background(Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            commitInlineEditIfNeeded()
            resignActiveTextInputFocus()
        }
    }

    private var emptyTitle: String {
        if scopeToContextNote && contextNoteId != nil {
            return L10n.t("暂无关联到此笔记的项目", "No items linked to this note")
        }
        if !store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compact {
            return L10n.t("没有匹配的项目", "No matching items")
        }
        if let title = liveDatabase?.title {
            return L10n.t("「\(title)」中暂无项目", "No items in \(title)")
        }
        return L10n.t("此列表中暂无项目", "No items in this list")
    }

    private var emptySubtitle: String {
        if !store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compact {
            return L10n.t("尝试清除搜索词或筛选条件以查看全部项目。", "Try clearing the search query or filters to see all items.")
        }
        return L10n.t("在上方输入栏键入内容并按回车即可添加。", "Type in the bar above and press Return to add one.")
    }
}
