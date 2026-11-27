import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

/// Resolves `#007AFF` to Apple's Dark Mode vibrant `#0A84FF` (`WorkspaceDesignTokens.adaptiveAccentBlue`)
/// while preserving all other custom hex colors across Light and Dark modes.
fileprivate func resolvedAdaptiveTint(hex: String, colorScheme: ColorScheme) -> Color {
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
                        title: column.name,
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
                        title: "Other",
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
                let rawTitle = col?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Other"
                let title = rawTitle.isEmpty ? "Other" : rawTitle
                let normalizedKey = title.lowercased()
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

                        Text("Completed")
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
                        Text("Clear Completed")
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
                    .help("Delete all completed items in \(db.title) (Undoable with ⌘Z)")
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
        "Focus Quick Add (⌘N)"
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
            .help(hasText ? "Add item (Return)" : quickAddFocusTooltip)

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
                Text("Add")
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
            .help("Add item (Return)")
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
                return "Add Item for This Note in \(liveDatabase.title)…"
            }
            return "Add Item for This Note…"
        }
        if let liveDatabase {
            return "New Item in \(liveDatabase.title)…"
        }
        return "New Item…"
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
                    helpText: "Target stage (configurable per list)",
                    minMenuWidth: 215,
                    maxMenuWidth: 290
                ) { isOpen in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(stageColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(activeStage.name)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .lineLimit(1)
                            .workspacePillMaxWidth(compact ? 96 : 116)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .opacity(0.72)
                    }
                } content: { dismiss in
                    WorkspaceDropdownSectionHeader("Stage")
                    ForEach(selectableColumns) { col in
                        let colColor = resolvedAdaptiveTint(hex: col.colorHex, colorScheme: colorScheme)
                        let isDefaultCol = (targetDb.explicitDefaultNewItemColumn?.id == col.id)
                        WorkspaceDropdownRow(
                            title: col.name,
                            dotColor: colColor,
                            trailingBadge: isDefaultCol ? "★" : (col.isCompletedStage ? "Done" : nil),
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
                            ? "Clear Default Stage"
                            : "Set '\(activeStage.name)' as Default",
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
                return "Date"
            }()

            QuickAddMenuPill(
                tint: effectiveTint,
                isHighlighted: resolvedQuickAddDate != nil,
                helpText: "Due date for new item",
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
                helpText: "Priority",
                minMenuWidth: 168,
                maxMenuWidth: 210
            ) { isOpen in
                HStack(spacing: 3.5) {
                    Image(systemName: quickAddPriority == .none ? "exclamationmark.circle" : quickAddPriority.symbolName)
                        .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                    if quickAddPriority != .none {
                        Text(quickAddPriority.displayName)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .opacity(0.68)
                }
            } content: { dismiss in
                WorkspaceDropdownSectionHeader("Priority")
                ForEach(TaskPriority.allCases, id: \.self) { level in
                    WorkspaceDropdownRow(
                        title: level.displayName,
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
                helpText: quickAddFlagged ? "Flagged (click to unflag)" : "Flag new item"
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
        .contentShape(Rectangle())
        .onTapGesture {
            commitInlineEditIfNeeded()
            resignActiveTextInputFocus()
        }
    }

    private var emptyTitle: String {
        if scopeToContextNote && contextNoteId != nil {
            return "No items linked to this note"
        }
        if !store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compact {
            return "No matching items"
        }
        return "No items in \(liveDatabase?.title ?? "this list")"
    }

    private var emptySubtitle: String {
        if !store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !compact {
            return "Try clearing the search query or filters to see all items."
        }
        return "Type in the bar above and press Return to add one."
    }
}

// MARK: - Stage Section Header Row

private struct StageSectionHeaderRow: View {
    let title: String
    let count: Int
    let color: Color
    let isCollapsed: Bool
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering: Bool = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.system(size: WorkspaceDesignTokens.sectionChevron, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))

                Circle()
                    .fill(color)
                    .frame(width: 7.5, height: 7.5)

                Text(title)
                    .font(WorkspaceDesignTokens.sectionHeaderFont())
                    .foregroundStyle(.primary.opacity(0.86))

                Text("\(count)")
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(color.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())

                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isHovering ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme),
                in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 3)
    }
}

// MARK: - Quick Add Reusable Pill Wrappers (Custom SwiftUI Popover — Zero AppKit NSMenu)

private struct QuickAddMenuPill<TriggerLabel: View, MenuContent: View>: View {
    let tint: Color
    let isHighlighted: Bool
    let helpText: String
    var minMenuWidth: CGFloat = 180
    var maxMenuWidth: CGFloat = 280
    var maxMenuHeight: CGFloat = 320
    @ViewBuilder let label: (_ isOpen: Bool) -> TriggerLabel
    @ViewBuilder let content: (_ dismiss: @escaping () -> Void) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering: Bool = false

    var body: some View {
        WorkspacePopoverDropdown(
            arrowEdge: .bottom,
            minMenuWidth: minMenuWidth,
            maxMenuWidth: maxMenuWidth,
            maxMenuHeight: maxMenuHeight,
            resignFirstResponderOnOpen: false
        ) { isOpen in
            label(isOpen)
                .foregroundStyle(isHighlighted ? tint : .secondary)
                .padding(.horizontal, 8.5)
                .frame(height: WorkspaceDesignTokens.pillHeight)
                .background(backgroundFill(isOpen: isOpen), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isHighlighted
                                ? tint.opacity(colorScheme == .dark ? 0.28 : 0.16)
                                : (isOpen ? tint.opacity(0.45) : Color.clear),
                            lineWidth: 0.75
                        )
                )
                .contentShape(Capsule())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHovering = hovering
                    }
                }
        } content: { dismiss in
            content(dismiss)
        }
        .help(helpText)
    }

    private func backgroundFill(isOpen: Bool) -> Color {
        let active = isHovering || isOpen
        if isHighlighted {
            return tint.opacity(
                colorScheme == .dark
                    ? (active ? 0.26 : 0.18)
                    : (active ? 0.20 : 0.12)
            )
        }
        return active
            ? WorkspaceDesignTokens.hoverFill(colorScheme)
            : WorkspaceDesignTokens.chipFill(colorScheme)
    }
}

private struct QuickAddIconPillButton: View {
    let icon: String
    let tint: Color
    let isActive: Bool
    let helpText: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .medium))
                .foregroundStyle(isActive ? tint : .secondary)
                .frame(width: 26, height: WorkspaceDesignTokens.pillHeight)
                .background(
                    isActive
                        ? tint.opacity(colorScheme == .dark ? (isHovering ? 0.26 : 0.18) : (isHovering ? 0.22 : 0.14))
                        : (isHovering ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.chipFill(colorScheme)),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isActive ? tint.opacity(colorScheme == .dark ? 0.28 : 0.16) : Color.clear,
                            lineWidth: 0.75
                        )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(helpText)
    }
}

// MARK: - Database List Row View

private struct DatabaseListRowView: View {
    @ObservedObject var store: WorkspaceStore
    let item: WorkspaceItem
    let database: WorkspaceDatabase?
    let column: KanbanColumn?
    let showDatabaseBadge: Bool
    let hideStagePill: Bool
    let hideLinkedNoteBadge: Bool
    let linkedNoteTitle: String?
    let compact: Bool
    let accentColor: Color
    let isSelected: Bool
    let isEditingTitle: Bool
    @Binding var editingTitleDraft: String
    let editingFocusToken: Int
    let isSubtasksExpanded: Bool
    let subtaskFocusToken: Int

    let onSelectRow: () -> Void
    let onTitleTap: () -> Void
    let onBlurInlineTitle: () -> Void
    let onCommitInlineTitle: () -> Void
    let onCancelInlineTitle: () -> Void
    let onToggleComplete: () -> Void
    let onInspect: () -> Void
    let onToggleFlag: () -> Void
    let onChangePriority: (TaskPriority) -> Void
    let onSetDueDate: (Date?) -> Void
    let onUpdateDueDateAndTime: (Date?, Bool) -> Void
    let onMoveToColumn: (UUID) -> Void
    let onToggleSubtaskDrawer: (Bool) -> Void
    let onRequestSubtaskInputRefocus: () -> Void
    let onOpenDatabase: (UUID) -> Void
    let onOpenLinkedNote: (UUID) -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHoveringRow: Bool = false
    @State private var isHoveringCheckbox: Bool = false
    @State private var isHoveringSubtaskAddPlus: Bool = false
    @State private var isHoveringExtraTags: Bool = false
    @State private var isSubtaskInputFocused: Bool = false
    @State private var newSubtaskDraft: String = ""
    @State private var isDatePopoverOpen: Bool = false

    private var effectiveIsCompleted: Bool {
        item.isCompleted
    }

    private var isOverdue: Bool {
        !effectiveIsCompleted && item.isOverdue()
    }

    private var checkboxDiameter: CGFloat {
        compact ? WorkspaceDesignTokens.compactCheckboxSize : WorkspaceDesignTokens.checkboxSize
    }

    private var checkboxStrokeColor: Color {
        if effectiveIsCompleted {
            return accentColor
        }
        if isHoveringCheckbox {
            return accentColor
        }
        if item.priority == .high {
            return item.priority.swiftUIColor
        }
        return Color.secondary.opacity(0.50)
    }

    private var shouldShowDueDatePill: Bool {
        item.dueDate != nil
    }

    private var shouldShowStagePill: Bool {
        guard !hideStagePill, column != nil else { return false }
        return (database?.columns.count ?? 0) > 1
    }

    private var shouldShowLinkedNotePill: Bool {
        item.linkedNoteId != nil && !hideLinkedNoteBadge
    }

    private var hasMetadataRow: Bool {
        shouldShowDueDatePill
            || !item.subtasks.isEmpty
            || shouldShowStagePill
            || (showDatabaseBadge && database != nil)
            || shouldShowLinkedNotePill
            || (!compact && !item.tags.isEmpty)
    }

    private var inspectTooltipText: String {
        "Inspect details"
    }

    private var flagTooltipText: String {
        item.isFlagged ? "Remove flag" : "Flag item"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: compact ? 9 : 12) {
                // Crisp 18x18 (16x16 compact) circular checkbox with spring fill
                Button(action: onToggleComplete) {
                    ZStack {
                        Circle()
                            .strokeBorder(checkboxStrokeColor, lineWidth: 1.65)
                            .frame(width: checkboxDiameter, height: checkboxDiameter)

                        if isHoveringCheckbox && !effectiveIsCompleted {
                            Circle()
                                .fill(accentColor.opacity(0.12))
                                .frame(width: checkboxDiameter, height: checkboxDiameter)
                        }

                        if effectiveIsCompleted {
                            Circle()
                                .fill(accentColor)
                                .frame(width: checkboxDiameter, height: checkboxDiameter)
                                .transition(.scale(scale: 0.72).combined(with: .opacity))

                            Image(systemName: "checkmark")
                                .font(.system(size: compact ? 9 : 10, weight: .bold))
                                .foregroundStyle(.white)
                                .transition(.scale(scale: 0.45).combined(with: .opacity))
                        }
                    }
                    .frame(width: checkboxDiameter, height: checkboxDiameter)
                    .contentShape(Circle().inset(by: -5))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringCheckbox = hovering
                    }
                }
                .padding(.top, 2)
                .help(effectiveIsCompleted ? "Mark as incomplete" : "Mark as completed")

                // Title, optional notes preview, and interactive metadata pills
                VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                    titleRow

                    if !compact {
                        let trimmedNotes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedNotes.isEmpty {
                            Text(trimmedNotes)
                                .font(WorkspaceDesignTokens.bodySecondaryFont())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    if hasMetadataRow {
                        metadataStrip
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Right-side hover / selection action buttons (26x26 crisp rounded targets)
                hoverActionStrip
            }
            .padding(.horizontal, compact ? 10 : 18)
            .padding(.vertical, compact ? 7 : 9)
            .background(
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onSelectRow()
                    }
            )

            // Inline expandable subtasks drawer
            if isSubtasksExpanded {
                inlineSubtasksDrawer
                    .padding(.leading, compact ? 35 : 48)
                    .padding(.trailing, compact ? 10 : 18)
                    .padding(.bottom, 9)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(rowBackgroundFill)
        .animation(.easeOut(duration: 0.14), value: isHoveringRow)
        .animation(.easeOut(duration: 0.14), value: isSelected)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHoveringRow = hovering
            }
        }
        .contextMenu {
            rowContextMenu
        }
    }

    private var rowBackgroundFill: Color {
        if isSelected {
            return WorkspaceDesignTokens.selectedFill(colorScheme, accent: accentColor)
        }
        if isHoveringRow {
            return WorkspaceDesignTokens.hoverFill(colorScheme)
        }
        return Color.clear
    }

    // MARK: - Title Row & Inline Editor

    @ViewBuilder
    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if item.priority != .none {
                Text(item.priority.badgeText)
                    .font(.system(size: compact ? 12.5 : 13.5, weight: .bold))
                    .foregroundStyle(resolvedAdaptiveTint(hex: item.priority.colorHex, colorScheme: colorScheme))
            }

            if isEditingTitle {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $editingTitleDraft,
                    placeholder: "Item title",
                    font: .systemFont(
                        ofSize: compact ? WorkspaceDesignTokens.compactRowTitle : WorkspaceDesignTokens.rowTitle,
                        weight: .medium
                    ),
                    focusToken: editingFocusToken,
                    onFocusChange: { focused in
                        if !focused {
                            onBlurInlineTitle()
                        }
                    },
                    onCancel: {
                        onCancelInlineTitle()
                    },
                    onSubmit: {
                        onCommitInlineTitle()
                    }
                )
                .frame(height: compact ? 19 : 21)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                    WorkspaceDesignTokens.cardBackground(colorScheme),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(accentColor.opacity(0.6), lineWidth: 1)
                )
                #else
                TextField("Item title", text: $editingTitleDraft)
                    .textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .medium))
                    .onSubmit { onCommitInlineTitle() }
                #endif
            } else {
                Text(item.title)
                    .font(WorkspaceDesignTokens.rowTitleFont(compact: compact, weight: .medium))
                    .foregroundStyle(effectiveIsCompleted ? .secondary : .primary)
                    .strikethrough(effectiveIsCompleted, color: .secondary)
                    .lineLimit(compact ? 1 : 2)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onTitleTap()
                    }
            }
        }
    }

    // MARK: - Hover Action Strip

    @ViewBuilder
    private var hoverActionStrip: some View {
        let showActions = isHoveringRow || isSelected
        HStack(spacing: 3) {
            if item.isFlagged || showActions {
                RowHoverIconButton(
                    icon: item.isFlagged ? "flag.fill" : "flag",
                    tint: item.isFlagged ? Color(wsHex: "#FF9500") : .secondary,
                    compact: compact,
                    helpText: flagTooltipText,
                    action: onToggleFlag
                )
            }

            if showActions && !compact {
                RowHoverIconButton(
                    icon: "checklist",
                    tint: isSubtasksExpanded ? accentColor : .secondary,
                    compact: compact,
                    helpText: "Add or toggle subtasks",
                    action: { onToggleSubtaskDrawer(true) }
                )
            }

            if showActions {
                RowHoverIconButton(
                    icon: "info.circle",
                    tint: .secondary,
                    compact: compact,
                    helpText: inspectTooltipText,
                    action: onInspect
                )

                RowHoverIconButton(
                    icon: "trash",
                    tint: .secondary,
                    destructiveHover: true,
                    compact: compact,
                    helpText: "Delete item (⌫)",
                    action: onDelete
                )
            }
        }
        .animation(.easeOut(duration: 0.14), value: showActions)
    }

    // MARK: - Direct 1-Click Interactive Metadata Strip

    private var metadataStrip: some View {
        let pillHeight: CGFloat = compact ? 22 : WorkspaceDesignTokens.pillHeight
        let adaptiveBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        let adaptiveOverdue = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
        let adaptiveCompleted = WorkspaceDesignTokens.adaptiveCompletedColor(colorScheme)

        return HStack(spacing: 6) {
            // 1. Direct 1-Click Due Date Custom Popover Pill (preserves crisp Apple Red overdue styling!)
            if shouldShowDueDatePill, let dueDate = item.dueDate {
                let dueLabel = WorkspaceDateFormatting.formattedDueDate(dueDate, hasTime: item.hasTime)
                RowInteractiveMenuPill(
                    isPresented: $isDatePopoverOpen,
                    foreground: isOverdue ? adaptiveOverdue : .secondary,
                    fill: isOverdue
                        ? adaptiveOverdue.opacity(colorScheme == .dark ? 0.18 : 0.11)
                        : WorkspaceDesignTokens.chipFill(colorScheme),
                    hoverFill: isOverdue
                        ? adaptiveOverdue.opacity(colorScheme == .dark ? 0.26 : 0.18)
                        : WorkspaceDesignTokens.hoverFill(colorScheme),
                    strokeColor: isOverdue ? adaptiveOverdue.opacity(colorScheme == .dark ? 0.30 : 0.18) : .clear,
                    height: pillHeight,
                    helpText: "Change due date",
                    minMenuWidth: 268,
                    maxMenuWidth: 268,
                    maxMenuHeight: 540
                ) { isOpen in
                    HStack(spacing: 4) {
                        Image(systemName: item.hasTime ? "clock" : "calendar")
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text(dueLabel)
                            .font(WorkspaceDesignTokens.pillBadgeFont(weight: isOverdue ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .opacity(0.68)
                    }
                } menuItems: { dismiss in
                    WorkspaceCustomDatePopover(
                        dueDate: Binding<Date?>(
                            get: { item.dueDate },
                            set: { newDate in
                                onUpdateDueDateAndTime(newDate, newDate != nil ? item.hasTime : false)
                            }
                        ),
                        hasTime: Binding<Bool>(
                            get: { item.hasTime },
                            set: { enabled in
                                let cal = Calendar.current
                                if enabled {
                                    let base = item.dueDate ?? cal.startOfDay(for: Date())
                                    let comps = cal.dateComponents([.hour, .minute], from: base)
                                    let timed: Date
                                    if (comps.hour ?? 0) != 0 || (comps.minute ?? 0) != 0 {
                                        timed = base
                                    } else if cal.isDate(base, inSameDayAs: Date()) {
                                        let nextHour = min(max(cal.component(.hour, from: Date()) + 1, 9), 23)
                                        timed = cal.date(bySettingHour: nextHour, minute: 0, second: 0, of: cal.startOfDay(for: base)) ?? base
                                    } else {
                                        timed = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.startOfDay(for: base)) ?? base
                                    }
                                    onUpdateDueDateAndTime(timed, true)
                                } else if let existing = item.dueDate {
                                    onUpdateDueDateAndTime(cal.startOfDay(for: existing), false)
                                } else {
                                    onUpdateDueDateAndTime(nil, false)
                                }
                            }
                        ),
                        allowsTimeSelection: true,
                        showsClearOption: true,
                        accentColor: accentColor,
                        onDateAndTimeChange: { newDate, newHasTime in
                            onUpdateDueDateAndTime(newDate, (newDate != nil) ? newHasTime : false)
                        },
                        onDismiss: dismiss
                    )
                }
            }

            // 2. Direct 1-Click Subtasks Disclosure Pill
            if !item.subtasks.isEmpty {
                let allDone = item.completedSubtaskCount == item.subtasks.count
                RowInteractiveButtonPill(
                    foreground: allDone
                        ? adaptiveCompleted
                        : (isSubtasksExpanded ? accentColor : .secondary),
                    fill: allDone
                        ? adaptiveCompleted.opacity(colorScheme == .dark ? 0.18 : 0.12)
                        : (isSubtasksExpanded ? accentColor.opacity(colorScheme == .dark ? 0.20 : 0.13) : WorkspaceDesignTokens.chipFill(colorScheme)),
                    hoverFill: allDone
                        ? adaptiveCompleted.opacity(colorScheme == .dark ? 0.25 : 0.19)
                        : WorkspaceDesignTokens.hoverFill(colorScheme),
                    height: pillHeight,
                    helpText: isSubtasksExpanded ? "Hide subtasks" : "Show subtasks",
                    action: { onToggleSubtaskDrawer(false) }
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: "checklist")
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text("\(item.completedSubtaskCount)/\(item.subtasks.count)")
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .monospacedDigit()
                        Image(systemName: isSubtasksExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .opacity(0.75)
                    }
                }
            }

            // 3. Direct 1-Click Stage Custom Popover Pill (renders colored stage dot + trailing chevron cleanly!)
            if shouldShowStagePill, let column, let db = database {
                let colColor = resolvedAdaptiveTint(hex: column.colorHex, colorScheme: colorScheme)
                RowInteractiveMenuPill(
                    foreground: colColor,
                    fill: colColor.opacity(colorScheme == .dark ? 0.17 : 0.11),
                    hoverFill: colColor.opacity(colorScheme == .dark ? 0.25 : 0.20),
                    strokeColor: colColor.opacity(colorScheme == .dark ? 0.26 : 0.14),
                    height: pillHeight,
                    helpText: "Switch stage",
                    minMenuWidth: 188,
                    maxMenuWidth: 256
                ) { isOpen in
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(colColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(column.name)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .lineLimit(1)
                            .workspacePillMaxWidth(108)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .opacity(0.68)
                    }
                } menuItems: { dismiss in
                    WorkspaceDropdownSectionHeader("Switch Stage")
                    ForEach(db.sortedColumns) { targetCol in
                        let targetTint = resolvedAdaptiveTint(hex: targetCol.colorHex, colorScheme: colorScheme)
                        WorkspaceDropdownRow(
                            title: targetCol.name,
                            dotColor: targetTint,
                            trailingBadge: targetCol.isCompletedStage ? "Done" : nil,
                            trailingBadgeColor: adaptiveCompleted,
                            isSelected: targetCol.id == item.columnId,
                            accentColor: accentColor
                        ) {
                            dismiss()
                            onMoveToColumn(targetCol.id)
                        }
                    }
                }
            }

            // 4. Clickable Contextual List Badge (only when >1 database in Smart Lists)
            if showDatabaseBadge, let database {
                let dbColor = resolvedAdaptiveTint(hex: database.colorHex, colorScheme: colorScheme)
                RowInteractiveButtonPill(
                    foreground: dbColor,
                    fill: dbColor.opacity(colorScheme == .dark ? 0.18 : 0.11),
                    hoverFill: dbColor.opacity(colorScheme == .dark ? 0.26 : 0.19),
                    strokeColor: dbColor.opacity(colorScheme == .dark ? 0.28 : 0.14),
                    height: pillHeight,
                    helpText: "Open \(database.title)",
                    action: { onOpenDatabase(database.id) }
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: database.icon)
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text(database.title)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .lineLimit(1)
                            .workspacePillMaxWidth(128)
                    }
                }
            }

            // 5. Direct 1-Click Linked Note Pill (`WorkspaceDesignTokens.adaptiveAccentBlue`)
            if shouldShowLinkedNotePill, let noteId = item.linkedNoteId {
                let trimmedNoteTitle = (linkedNoteTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let notePillLabel = trimmedNoteTitle.isEmpty ? "Note" : trimmedNoteTitle
                RowInteractiveButtonPill(
                    foreground: adaptiveBlue,
                    fill: adaptiveBlue.opacity(colorScheme == .dark ? 0.18 : 0.11),
                    hoverFill: adaptiveBlue.opacity(colorScheme == .dark ? 0.26 : 0.19),
                    strokeColor: adaptiveBlue.opacity(colorScheme == .dark ? 0.28 : 0.14),
                    height: pillHeight,
                    helpText: trimmedNoteTitle.isEmpty ? "Open linked note" : "Open note: \(trimmedNoteTitle)",
                    action: { onOpenLinkedNote(noteId) }
                ) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.text")
                            .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                        Text(notePillLabel)
                            .font(WorkspaceDesignTokens.pillBadgeFont())
                            .lineLimit(1)
                            .workspacePillMaxWidth(130)
                    }
                }
            }

            // 6. Quiet `#tags` (subtle border & secondary text, capped at 2 + `+N` overflow badge)
            if !compact && !item.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(item.tags.prefix(2)), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Color.secondary.opacity(colorScheme == .dark ? 0.86 : 0.78))
                            .lineLimit(1)
                            .padding(.horizontal, 6.5)
                            .frame(height: pillHeight - 2)
                            .overlay(
                                Capsule()
                                    .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)
                            )
                    }

                    if item.tags.count > 2 {
                        let extraCount = item.tags.count - 2
                        let hiddenTagsSummary = item.tags.dropFirst(2).map { "#\($0)" }.joined(separator: ", ")
                        Button(action: onInspect) {
                            Text("+\(extraCount)")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(isHoveringExtraTags ? .primary : .secondary)
                                .padding(.horizontal, 6)
                                .frame(height: pillHeight - 2)
                                .background(
                                    isHoveringExtraTags
                                        ? WorkspaceDesignTokens.hoverFill(colorScheme)
                                        : WorkspaceDesignTokens.subtleFill(colorScheme),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.75)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.14)) {
                                isHoveringExtraTags = hovering
                            }
                        }
                        .help("More tags: \(hiddenTagsSummary)")
                    }
                }
            }
        }
        .padding(.top, 1)
    }

    // MARK: - Inline Expandable Subtasks Drawer

    private var inlineSubtasksDrawer: some View {
        let sortedSubtasks = item.subtasks.sorted { $0.sortOrder < $1.sortOrder }

        return VStack(alignment: .leading, spacing: 4) {
            ForEach(sortedSubtasks) { subtask in
                InlineSubtaskItemRow(
                    subtask: subtask,
                    accentColor: accentColor,
                    onToggle: {
                        #if canImport(AppKit)
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        #endif
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.toggleSubtask(itemId: item.id, subtaskId: subtask.id)
                        }
                    },
                    onRename: { newTitle in
                        store.updateSubtaskTitle(itemId: item.id, subtaskId: subtask.id, title: newTitle)
                    },
                    onDelete: {
                        #if canImport(AppKit)
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        #endif
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.deleteSubtask(itemId: item.id, subtaskId: subtask.id)
                        }
                    }
                )
            }

            // Rapid-fire inline "Add subtask…" composer with hover & focus feedback
            HStack(spacing: 7) {
                Button {
                    submitInlineSubtask()
                } label: {
                    ZStack {
                        Circle()
                            .fill(isHoveringSubtaskAddPlus ? accentColor.opacity(0.14) : Color.clear)
                            .frame(width: 22, height: 22)
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(accentColor)
                            .scaleEffect(isHoveringSubtaskAddPlus ? 1.08 : 1.0)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringSubtaskAddPlus = hovering
                    }
                }
                .help("Add subtask")

                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $newSubtaskDraft,
                    placeholder: "Add subtask…",
                    font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                    focusToken: subtaskFocusToken,
                    onFocusChange: { focused in
                        isSubtaskInputFocused = focused
                    },
                    onCancel: {
                        if !newSubtaskDraft.isEmpty {
                            newSubtaskDraft = ""
                        } else {
                            onToggleSubtaskDrawer(false)
                        }
                    },
                    onSubmit: {
                        submitInlineSubtask()
                    }
                )
                .frame(height: 19)
                #else
                TextField("Add subtask…", text: $newSubtaskDraft)
                    .textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.bodySecondaryFont())
                    .onSubmit { submitInlineSubtask() }
                #endif
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                WorkspaceDesignTokens.subtleFill(colorScheme),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(
                        isSubtaskInputFocused ? accentColor.opacity(0.55) : Color.clear,
                        lineWidth: 1
                    )
            )
        }
        .padding(7)
        .background(
            WorkspaceDesignTokens.panelBackground(colorScheme),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(WorkspaceDesignTokens.hairline(colorScheme), lineWidth: 1)
        )
    }

    private func submitInlineSubtask() {
        let trimmed = newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onRequestSubtaskInputRefocus()
            return
        }
        withAnimation(WorkspaceDesignTokens.microSpring) {
            store.addSubtask(itemId: item.id, title: trimmed)
        }
        newSubtaskDraft = ""
        onRequestSubtaskInputRefocus()
    }

    // MARK: - Row Context Menu

    @ViewBuilder
    private var rowContextMenu: some View {
        Button {
            onInspect()
        } label: {
            Label("Open Details", systemImage: "info.circle")
        }

        if !compact {
            Button {
                onTitleTap()
            } label: {
                Label("Rename Inline", systemImage: "pencil")
            }
        }

        Button {
            onToggleComplete()
        } label: {
            Label(
                effectiveIsCompleted ? "Mark as Incomplete" : "Mark as Completed",
                systemImage: effectiveIsCompleted ? "circle" : "checkmark.circle"
            )
        }

        Button {
            onToggleFlag()
        } label: {
            Label(item.isFlagged ? "Unflag" : "Flag", systemImage: item.isFlagged ? "flag.slash" : "flag")
        }

        Button {
            onToggleSubtaskDrawer(true)
        } label: {
            Label("Subtasks", systemImage: "checklist")
        }

        Menu("Priority") {
            ForEach(TaskPriority.allCases, id: \.self) { level in
                Button {
                    onChangePriority(level)
                } label: {
                    if item.priority == level {
                        Label(level.displayName, systemImage: "checkmark")
                    } else {
                        Text(level.displayName)
                    }
                }
            }
        }

        Menu("Due Date") {
            Button("Today") {
                onSetDueDate(Self.resolvedPresetDueDate(.today, for: item))
            }
            Button("Tomorrow") {
                onSetDueDate(Self.resolvedPresetDueDate(.tomorrow, for: item))
            }
            Button("Next Week") {
                onSetDueDate(Self.resolvedPresetDueDate(.nextWeek, for: item))
            }
            if item.dueDate != nil {
                Divider()
                Button("Clear Due Date") {
                    onSetDueDate(nil)
                }
            }
        }

        if let db = database, !db.sortedColumns.isEmpty {
            Menu("Move to Stage") {
                ForEach(db.sortedColumns) { targetColumn in
                    Button {
                        onMoveToColumn(targetColumn.id)
                    } label: {
                        if targetColumn.id == item.columnId {
                            Label(targetColumn.name, systemImage: "checkmark")
                        } else {
                            Text(targetColumn.name)
                        }
                    }
                }
            }
        }

        if let db = database, showDatabaseBadge {
            Button {
                onOpenDatabase(db.id)
            } label: {
                Label("Open \(db.title)", systemImage: db.icon)
            }
        }

        if let noteId = item.linkedNoteId {
            Divider()
            Button {
                onOpenLinkedNote(noteId)
            } label: {
                Label("Open Linked Note", systemImage: "doc.text")
            }
        }

        Divider()

        Button(role: .destructive, action: onDelete) {
            Label("Delete", systemImage: "trash")
        }
    }

    private enum QuickDuePreset {
        case today
        case tomorrow
        case nextWeek

        func resolvedDate(from now: Date, calendar: Calendar) -> Date? {
            let start = calendar.startOfDay(for: now)
            switch self {
            case .today: return start
            case .tomorrow: return calendar.date(byAdding: .day, value: 1, to: start)
            case .nextWeek: return calendar.date(byAdding: .day, value: 7, to: start)
            }
        }
    }

    private static func resolvedPresetDueDate(
        _ preset: QuickDuePreset,
        for item: WorkspaceItem,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date? {
        guard let targetDay = preset.resolvedDate(from: now, calendar: calendar) else {
            return nil
        }
        guard item.hasTime, let existingDue = item.dueDate else {
            return targetDay
        }
        let timeComps = calendar.dateComponents([.hour, .minute, .second], from: existingDue)
        return calendar.date(
            bySettingHour: timeComps.hour ?? 9,
            minute: timeComps.minute ?? 0,
            second: timeComps.second ?? 0,
            of: targetDay
        ) ?? targetDay
    }
}

// MARK: - Inline Subtask Row (Check/Uncheck, Inline Rename, Delete with Smooth Hover States)

private struct InlineSubtaskItemRow: View {
    let subtask: TaskSubtask
    let accentColor: Color
    let onToggle: () -> Void
    let onRename: (String) -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHoveringRow: Bool = false
    @State private var isHoveringCheck: Bool = false
    @State private var isHoveringDelete: Bool = false
    @State private var isEditing: Bool = false
    @State private var titleDraft: String = ""
    @State private var focusToken: Int = 0

    var body: some View {
        HStack(spacing: 7) {
            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .fill(isHoveringCheck ? accentColor.opacity(0.13) : Color.clear)
                        .frame(width: 20, height: 20)
                    Image(systemName: subtask.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(
                            subtask.isCompleted
                                ? WorkspaceDesignTokens.completedColor
                                : (isHoveringCheck ? accentColor : .secondary)
                        )
                        .scaleEffect(isHoveringCheck ? 1.07 : 1.0)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringCheck = hovering
                }
            }

            if isEditing {
                #if canImport(AppKit)
                WorkspaceCommitTextField(
                    text: $titleDraft,
                    placeholder: "Subtask title",
                    font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                    focusToken: focusToken,
                    onFocusChange: { focused in
                        if !focused {
                            commitRename()
                        }
                    },
                    onCancel: {
                        isEditing = false
                        titleDraft = subtask.title
                    },
                    onSubmit: {
                        commitRename()
                    }
                )
                .frame(height: 18)
                #else
                TextField("Subtask title", text: $titleDraft)
                    .textFieldStyle(.plain)
                    .font(WorkspaceDesignTokens.bodySecondaryFont())
                    .onSubmit { commitRename() }
                #endif
            } else {
                Text(subtask.title)
                    .font(WorkspaceDesignTokens.bodySecondaryFont())
                    .foregroundStyle(subtask.isCompleted ? .secondary : .primary)
                    .strikethrough(subtask.isCompleted, color: .secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        titleDraft = subtask.title
                        isEditing = true
                        focusToken &+= 1
                    }
            }

            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(isHoveringDelete ? WorkspaceDesignTokens.overdueColor : .secondary)
                    .frame(width: 20, height: 20)
                    .background(
                        isHoveringDelete
                            ? WorkspaceDesignTokens.overdueColor.opacity(0.14)
                            : WorkspaceDesignTokens.hoverFill(colorScheme),
                        in: Circle()
                    )
                    .scaleEffect(isHoveringDelete ? 1.06 : 1.0)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand(isHoveringRow || isHoveringDelete || isEditing)
            .opacity(isHoveringRow || isHoveringDelete || isEditing ? 1.0 : 0.0)
            .allowsHitTesting(isHoveringRow || isHoveringDelete || isEditing)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHoveringDelete = hovering
                }
            }
            .help("Delete subtask")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            isHoveringRow ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .animation(.easeOut(duration: 0.14), value: isHoveringRow)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHoveringRow = hovering
            }
        }
    }

    private func commitRename() {
        guard isEditing else { return }
        isEditing = false
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != subtask.title else { return }
        onRename(trimmed)
    }
}

// MARK: - Row Interactive Pill & Hover Button Primitives

private struct RowHoverIconButton: View {
    let icon: String
    let tint: Color
    var destructiveHover: Bool = false
    let compact: Bool
    let helpText: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering: Bool = false

    private var buttonSize: CGFloat {
        compact ? 22 : 26
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                .foregroundStyle(
                    isHovering
                        ? (destructiveHover ? WorkspaceDesignTokens.overdueColor : .primary)
                        : tint
                )
                .scaleEffect(isHovering ? 1.05 : 1.0)
                .frame(width: buttonSize, height: buttonSize)
                .background(
                    isHovering
                        ? (destructiveHover
                            ? WorkspaceDesignTokens.overdueColor.opacity(0.12)
                            : WorkspaceDesignTokens.hoverFill(colorScheme))
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(helpText)
    }
}

private struct RowInteractiveMenuPill<LabelContent: View, MenuItems: View>: View {
    var isPresented: Binding<Bool>? = nil
    let foreground: Color
    let fill: Color
    let hoverFill: Color
    var strokeColor: Color = .clear
    let height: CGFloat
    let helpText: String
    var minMenuWidth: CGFloat = 180
    var maxMenuWidth: CGFloat = 260
    var maxMenuHeight: CGFloat = 340
    @ViewBuilder let label: (_ isOpen: Bool) -> LabelContent
    @ViewBuilder let menuItems: (_ dismiss: @escaping () -> Void) -> MenuItems

    @State private var internalPresented: Bool = false
    @State private var isHovering: Bool = false

    private var activeBinding: Binding<Bool> {
        isPresented ?? $internalPresented
    }

    var body: some View {
        WorkspacePopoverDropdown(
            isPresented: activeBinding,
            arrowEdge: .bottom,
            minMenuWidth: minMenuWidth,
            maxMenuWidth: maxMenuWidth,
            maxMenuHeight: maxMenuHeight
        ) { isOpen in
            label(isOpen)
                .foregroundStyle(foreground)
                .padding(.horizontal, 8)
                .frame(height: height)
                .background((isHovering || isOpen) ? hoverFill : fill, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(strokeColor, lineWidth: strokeColor == .clear ? 0 : 0.75)
                )
                .contentShape(Capsule())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHovering = hovering
                    }
                }
        } content: { dismiss in
            menuItems(dismiss)
        }
        .help(helpText)
    }
}

private struct RowInteractiveButtonPill<Content: View>: View {
    let foreground: Color
    let fill: Color
    let hoverFill: Color
    var strokeColor: Color = .clear
    let height: CGFloat
    let helpText: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var isHovering: Bool = false

    var body: some View {
        Button(action: action) {
            content()
                .foregroundStyle(foreground)
                .padding(.horizontal, 8)
                .frame(height: height)
                .background(isHovering ? hoverFill : fill, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(strokeColor, lineWidth: strokeColor == .clear ? 0 : 0.75)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(helpText)
    }
}

// MARK: - Manual Drag-to-Reorder Support

private struct OptionalListRowDragModifier: ViewModifier {
    let enabled: Bool
    let isGroupingByStage: Bool
    let itemId: UUID
    let targetItem: WorkspaceItem
    let databaseId: UUID?
    let store: WorkspaceStore
    @Binding var draggingItemId: UUID?
    @Binding var dropTargetItemId: UUID?

    func body(content: Content) -> some View {
        if enabled, let databaseId {
            content
                .onDrag {
                    draggingItemId = itemId
                    return NSItemProvider(object: itemId.uuidString as NSString)
                }
                .onDrop(
                    of: [.plainText],
                    delegate: DatabaseListRowDropDelegate(
                        targetItem: targetItem,
                        databaseId: databaseId,
                        isGroupingByStage: isGroupingByStage,
                        store: store,
                        draggingItemId: $draggingItemId,
                        dropTargetItemId: $dropTargetItemId
                    )
                )
        } else {
            content
        }
    }
}

private struct DatabaseListRowDropDelegate: DropDelegate {
    let targetItem: WorkspaceItem
    let databaseId: UUID
    let isGroupingByStage: Bool
    let store: WorkspaceStore
    @Binding var draggingItemId: UUID?
    @Binding var dropTargetItemId: UUID?

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        if dropTargetItemId != targetItem.id {
            withAnimation(WorkspaceDesignTokens.microSpring) {
                dropTargetItemId = targetItem.id
            }
        }
    }

    func dropExited(info: DropInfo) {
        if dropTargetItemId == targetItem.id {
            withAnimation(WorkspaceDesignTokens.microSpring) {
                dropTargetItemId = nil
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        if dropTargetItemId == targetItem.id {
            dropTargetItemId = nil
        }
        let fallbackId = draggingItemId
        draggingItemId = nil

        let targetStore = store
        let targetDbId = databaseId
        let destinationItem = targetItem
        let groupedByStage = isGroupingByStage

        guard let provider = info.itemProviders(for: [.plainText]).first else {
            if let fallbackId {
                Task { @MainActor in
                    Self.applyReorder(
                        droppedId: fallbackId,
                        beforeItem: destinationItem,
                        databaseId: targetDbId,
                        isGroupingByStage: groupedByStage,
                        store: targetStore
                    )
                }
                return true
            }
            return false
        }

        provider.loadObject(ofClass: NSString.self) { object, _ in
            let parsedId: UUID?
            if let raw = object as? NSString {
                parsedId = UUID(uuidString: (raw as String).trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                parsedId = nil
            }
            guard let resolvedId = parsedId ?? fallbackId else { return }
            Task { @MainActor in
                Self.applyReorder(
                    droppedId: resolvedId,
                    beforeItem: destinationItem,
                    databaseId: targetDbId,
                    isGroupingByStage: groupedByStage,
                    store: targetStore
                )
            }
        }
        return true
    }

    @MainActor
    private static func applyReorder(
        droppedId: UUID,
        beforeItem: WorkspaceItem,
        databaseId: UUID,
        isGroupingByStage: Bool,
        store: WorkspaceStore
    ) {
        guard droppedId != beforeItem.id,
              store.allItems.contains(where: { $0.id == droppedId && $0.databaseId == databaseId }) else {
            return
        }

        if isGroupingByStage {
            let targetColumnId = beforeItem.columnId
            let visibleColumnIds = store.items(forDatabase: databaseId, applyCurrentFilters: true)
                .filter { $0.columnId == targetColumnId && !$0.isCompleted }
                .map(\.id)
            let allColumnIds = store.items(forDatabase: databaseId, applyCurrentFilters: false)
                .filter { $0.columnId == targetColumnId && !$0.isCompleted }
                .map(\.id)

            // Record positions BEFORE removing `droppedId` so downward same-column drags insert AFTER `beforeItem`.
            let sourceIdx = visibleColumnIds.firstIndex(of: droppedId)
            let destIdx = visibleColumnIds.firstIndex(of: beforeItem.id)
            let isMovingDownwardInSameColumn: Bool = {
                guard let sourceIdx, let destIdx else { return false }
                return sourceIdx < destIdx
            }()

            var orderedIds = visibleColumnIds.filter { $0 != droppedId }
            if let targetIdx = orderedIds.firstIndex(of: beforeItem.id) {
                let insertionIdx = isMovingDownwardInSameColumn
                    ? min(targetIdx + 1, orderedIds.count)
                    : targetIdx
                orderedIds.insert(droppedId, at: insertionIdx)
            } else {
                orderedIds.append(droppedId)
            }
            for id in allColumnIds where id != droppedId && !orderedIds.contains(id) {
                orderedIds.append(id)
            }

            withAnimation(WorkspaceDesignTokens.microSpring) {
                store.reorderItems(
                    databaseId: databaseId,
                    columnId: targetColumnId,
                    orderedItemIds: orderedIds
                )
            }
        } else {
            let visibleFlatIds = store.items(forDatabase: databaseId, applyCurrentFilters: true)
                .filter { !$0.isCompleted }
                .map(\.id)
            let allFlatIds = store.items(forDatabase: databaseId, applyCurrentFilters: false)
                .filter { !$0.isCompleted }
                .map(\.id)

            let sourceIdx = visibleFlatIds.firstIndex(of: droppedId) ?? allFlatIds.firstIndex(of: droppedId)
            let destIdx = visibleFlatIds.firstIndex(of: beforeItem.id) ?? allFlatIds.firstIndex(of: beforeItem.id)
            let isMovingDownward: Bool = {
                guard let sourceIdx, let destIdx else { return false }
                return sourceIdx < destIdx
            }()

            var orderedIds = visibleFlatIds.filter { $0 != droppedId }
            if let targetIdx = orderedIds.firstIndex(of: beforeItem.id) {
                let insertionIdx = isMovingDownward
                    ? min(targetIdx + 1, orderedIds.count)
                    : targetIdx
                orderedIds.insert(droppedId, at: insertionIdx)
            } else {
                orderedIds.append(droppedId)
            }
            for id in allFlatIds where id != droppedId && !orderedIds.contains(id) {
                orderedIds.append(id)
            }

            withAnimation(WorkspaceDesignTokens.microSpring) {
                store.reorderDatabaseItems(
                    databaseId: databaseId,
                    orderedItemIds: orderedIds
                )
            }
        }
    }
}

// MARK: - Live Keyboard Monitor Controller & Lightweight Zero-Hit Window Observer

#if canImport(AppKit)
@MainActor
private final class DatabaseListKeyMonitorController: ObservableObject {
    var handler: ((NSEvent) -> NSEvent?)?
    weak var hostWindow: NSWindow?
    nonisolated(unsafe) private var keyEventMonitor: Any?

    func update(handler: @escaping (NSEvent) -> NSEvent?, enabled: Bool) {
        guard enabled else {
            tearDown()
            return
        }
        self.handler = handler
        if keyEventMonitor == nil {
            keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handler?(event) ?? event
            }
        }
    }

    func tearDown() {
        handler = nil
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }
    }

    deinit {
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

private final class DatabaseListWindowObserverView: NSView {
    weak var controller: DatabaseListKeyMonitorController?
    var onWindowChange: ((NSWindow?) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let currentWindow = window
        onWindowChange?(currentWindow)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            onWindowChange?(nil)
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

private struct DatabaseListWindowObserverRepresentable: NSViewRepresentable {
    let controller: DatabaseListKeyMonitorController
    let isMonitorEnabled: Bool
    let onKeyDown: (NSEvent) -> NSEvent?
    let onWindowChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> DatabaseListWindowObserverView {
        let view = DatabaseListWindowObserverView(frame: .zero)
        view.controller = controller
        let targetController = controller
        let windowCallback = onWindowChange
        view.onWindowChange = { [weak targetController] newWindow in
            targetController?.hostWindow = newWindow
            DispatchQueue.main.async {
                windowCallback(newWindow)
            }
        }
        controller.hostWindow = view.window
        controller.update(handler: onKeyDown, enabled: isMonitorEnabled)
        return view
    }

    func updateNSView(_ nsView: DatabaseListWindowObserverView, context: Context) {
        nsView.controller = controller
        let targetController = controller
        let windowCallback = onWindowChange
        nsView.onWindowChange = { [weak targetController] newWindow in
            targetController?.hostWindow = newWindow
            DispatchQueue.main.async {
                windowCallback(newWindow)
            }
        }
        if let currentWindow = nsView.window {
            controller.hostWindow = currentWindow
        }
        controller.update(handler: onKeyDown, enabled: isMonitorEnabled)
    }

    static func dismantleNSView(_ nsView: DatabaseListWindowObserverView, coordinator: ()) {
        nsView.onWindowChange = nil
        nsView.controller?.tearDown()
        nsView.controller = nil
    }
}
#endif
