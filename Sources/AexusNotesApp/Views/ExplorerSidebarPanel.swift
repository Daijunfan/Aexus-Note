import SwiftUI
import AppKit
import AexusCore

/// High-performance VS Code-inspired Explorer sidebar panel styled in luminous macOS Light Paper.
/// Subscribes strictly to `SidebarStore`, flattens the folder/note hierarchy into a single
/// virtualized `LazyVStack` of pure `Equatable` leaf rows with 0ms tap response and zero hover thrash.
public struct ExplorerSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @Environment(\.openWindow) private var openWindow

    @State private var expandedFolderIds: Set<UUID> = []
    @State private var hasPerformedInitialExpand: Bool = false
    @State private var isPinnedSectionExpanded: Bool = true
    @State private var isFoldersSectionExpanded: Bool = true

    // Inline folder rename & VS Code-style keyboard focus state
    @State private var renamingFolderId: UUID?
    @State private var focusedFolderId: UUID?
    @State private var isTreeFocused: Bool = false
    @StateObject private var keyResponderBridge = ExplorerKeyResponderBridge()

    // Single panel-level folder customization popover
    @State private var customizingFolder: Folder?

    // Drag-and-drop state on root header
    @State private var isDropTargetedOnFoldersRoot: Bool = false

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        VStack(spacing: 0) {
            explorerHeader
            scopePillBar
            HairlineDivider(axis: .horizontal)

            if sidebarStore.explorerScope == .tree {
                treeExplorerBody
            } else {
                NotesListView(appState: appState, isEmbeddedInSidebar: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .background(
            ExplorerKeyResponderHost(
                bridge: keyResponderBridge,
                canHandleExplorerKeys: {
                    renamingFolderId == nil
                        && customizingFolder == nil
                        && focusedFolderId != nil
                        && sidebarStore.activeSidebarTab == .explorer
                        && sidebarStore.explorerScope == .tree
                        && sidebarStore.centerMode == .noteEditor
                        && !appState.isFocusMode
                        && (keyResponderBridge.responderView?.window?.attachedSheet == nil)
                },
                onKeyAction: { action in
                    handleExplorerKeyAction(action)
                },
                onFocusChanged: { focused in
                    if isTreeFocused != focused {
                        isTreeFocused = focused
                    }
                }
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
        )
        .popover(item: $customizingFolder, arrowEdge: .trailing) { folder in
            ExplorerFolderCustomizationPopover(
                folder: folder,
                onSave: { updated in
                    appState.updateFolder(updated)
                    customizingFolder = nil
                }
            )
        }
        .onAppear {
            performInitialExpandIfNeeded()
        }
        .onChange(of: sidebarStore.snapshot.folders.count) { _, _ in
            performInitialExpandIfNeeded()
            if let focusedId = focusedFolderId,
               sidebarStore.snapshot.folderRowsById[focusedId] == nil {
                focusedFolderId = nil
                isTreeFocused = false
                keyResponderBridge.resignIfFocused()
            }
        }
        .onChange(of: sidebarStore.selectedNoteId) { _, newId in
            if renamingFolderId == nil {
                focusedFolderId = nil
                isTreeFocused = false
                keyResponderBridge.resignIfFocused()
            }
            if let newId, let note = appState.notesById[newId], !note.isDeleted {
                expandAncestorChain(for: note.folderId)
            }
        }
        .onChange(of: sidebarStore.explorerScope) { _, newScope in
            if newScope != .tree {
                renamingFolderId = nil
                focusedFolderId = nil
                isTreeFocused = false
                keyResponderBridge.resignIfFocused()
            }
        }
        .onChange(of: sidebarStore.centerMode) { _, newMode in
            if newMode != .noteEditor {
                renamingFolderId = nil
                focusedFolderId = nil
                isTreeFocused = false
                keyResponderBridge.resignIfFocused()
            }
        }
    }

    // MARK: - Explorer Header (~38pt)

    private var explorerHeader: some View {
        let accentColor = sidebarStore.accentColor
        let isSplitVisible = sidebarStore.isSplitNotesListVisible
        let isTreeScope = sidebarStore.explorerScope == .tree

        return HStack(spacing: 4) {
            Text("EXPLORER")
                .font(AppleNotesTheme.panelHeaderFont)
                .tracking(0.8)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            ExplorerHeaderIconButton(
                systemImage: "square.and.pencil",
                tooltip: "New Note (⌘N)",
                isActive: false,
                accentColor: accentColor
            ) {
                createNoteInActiveContext()
            }

            ExplorerHeaderIconButton(
                systemImage: "folder.badge.plus",
                tooltip: "New Folder (⇧⌘N)",
                isActive: false,
                accentColor: accentColor
            ) {
                if sidebarStore.explorerScope != .tree {
                    appState.setExplorerScope(.tree)
                }
                isFoldersSectionExpanded = true
                createAndBeginRenamingFolder(parentId: nil)
            }

            ExplorerHeaderIconButton(
                systemImage: "rectangle.split.2x1",
                tooltip: isSplitVisible ? "Hide Split Notes List" : "Show Split Notes List",
                isActive: isSplitVisible,
                accentColor: accentColor
            ) {
                appState.isSplitNotesListVisible.toggle()
                if appState.isSplitNotesListVisible && appState.viewMode != .list {
                    appState.viewMode = .list
                }
            }

            ExplorerHeaderIconButton(
                systemImage: "rectangle.compress.vertical",
                tooltip: "Collapse All Folders",
                isActive: false,
                isDisabled: !isTreeScope || expandedFolderIds.isEmpty,
                accentColor: accentColor
            ) {
                expandedFolderIds.removeAll()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    // MARK: - Compact 1-Row Scope Pill Bar

    private var scopePillBar: some View {
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let currentScope = sidebarStore.explorerScope
        let snapshot = sidebarStore.snapshot

        return HStack(spacing: 2) {
            ForEach(ExplorerScope.allCases) { scope in
                let isSelected = currentScope == scope
                let badgeCount = scopeBadgeCount(for: scope, snapshot: snapshot)

                Button {
                    appState.setExplorerScope(scope)
                } label: {
                    HStack(spacing: 3) {
                        Text(scope.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        if let badgeCount, badgeCount > 0 {
                            Text("\(badgeCount)")
                                .font(.system(size: 9.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(
                                    isSelected
                                        ? accessibleAccent
                                        : AppleNotesTheme.tertiaryText
                                )
                        }
                    }
                    .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                isSelected
                                    ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                                    : Color.clear
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(
                                isSelected
                                    ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor)
                                    : Color.clear,
                                lineWidth: 0.75
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppleNotesTheme.hoverSurface)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func scopeBadgeCount(for scope: ExplorerScope, snapshot: SidebarSnapshot) -> Int? {
        switch scope {
        case .quick:
            return snapshot.quickNotesCount > 0 ? snapshot.quickNotesCount : nil
        case .locked:
            return snapshot.lockedNotesCount > 0 ? snapshot.lockedNotesCount : nil
        case .tree, .all:
            return nil
        }
    }

    // MARK: - Virtualized Flat Tree Explorer Body

    private var treeExplorerBody: some View {
        let snapshot = sidebarStore.snapshot
        let accentColor = sidebarStore.accentColor
        let accentHex = snapshot.accentHex
        let selectedNoteId = sidebarStore.selectedNoteId
        let selectedDestination = sidebarStore.selectedDestination
        let isSplitVisible = sidebarStore.isSplitNotesListVisible
        let selectedNoteFolderId: UUID? = selectedNoteId.flatMap { appState.notesById[$0]?.folderId }

        let pinnedItems = buildPinnedFlatItems(snapshot: snapshot)
        let folderTreeItems = buildFolderTreeFlatItems(snapshot: snapshot)
        let hasRootFolders = !(snapshot.childFoldersByParent[nil]?.isEmpty ?? true)

        return ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !snapshot.pinnedNotes.isEmpty {
                        pinnedSectionHeader(count: snapshot.pinnedNotes.count, accentColor: accentColor)

                        if isPinnedSectionExpanded {
                            ForEach(pinnedItems) { item in
                                flatItemRow(
                                    item: item,
                                    accentColor: accentColor,
                                    accentHex: accentHex,
                                    selectedNoteId: selectedNoteId,
                                    selectedNoteFolderId: selectedNoteFolderId,
                                    selectedDestination: selectedDestination,
                                    isSplitVisible: isSplitVisible
                                )
                            }
                        }

                        Spacer()
                            .frame(height: 10)
                    }

                    foldersSectionHeader(accentColor: accentColor)

                    if isFoldersSectionExpanded {
                        if !hasRootFolders {
                            VStack(spacing: 6) {
                                Text("No folders yet")
                                    .font(.system(size: 12))
                                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                                Button("Create Folder") {
                                    createAndBeginRenamingFolder(parentId: nil)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                        } else {
                            ForEach(folderTreeItems) { item in
                                flatItemRow(
                                    item: item,
                                    accentColor: accentColor,
                                    accentHex: accentHex,
                                    selectedNoteId: selectedNoteId,
                                    selectedNoteFolderId: selectedNoteFolderId,
                                    selectedDestination: selectedDestination,
                                    isSplitVisible: isSplitVisible
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
            .onChange(of: sidebarStore.selectedNoteId) { _, newId in
                if let newId {
                    scrollProxy.scrollTo("tree-note-\(newId.uuidString)", anchor: .center)
                }
            }
            .onChange(of: focusedFolderId) { _, newFolderId in
                if let newFolderId, isTreeFocused {
                    scrollProxy.scrollTo("folder-\(newFolderId.uuidString)", anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func flatItemRow(
        item: ExplorerFlatItem,
        accentColor: Color,
        accentHex: String,
        selectedNoteId: UUID?,
        selectedNoteFolderId: UUID?,
        selectedDestination: SidebarDestination,
        isSplitVisible: Bool
    ) -> some View {
        switch item {
        case .folder(let folder, let depth, let isExpanded):
            ExplorerFolderRowView(
                folder: folder,
                depth: depth,
                isExpanded: isExpanded,
                isSelected: selectedDestination == .folder(folder.id),
                isFocusedFolder: isTreeFocused && focusedFolderId == folder.id,
                hasSelectedDirectNote: selectedNoteFolderId == folder.id,
                isSplitNotesListVisible: isSplitVisible,
                isRenaming: renamingFolderId == folder.id,
                accentColor: accentColor,
                accentHex: accentHex,
                uiZoomScale: sidebarStore.uiZoomScale,
                onSelect: {
                    selectFolderRow(folder)
                },
                onBeginRename: {
                    appState.selectedDestination = .folder(folder.id)
                    focusedFolderId = folder.id
                    renamingFolderId = folder.id
                },
                onCommitRename: { newName, shouldRestoreTreeFocus in
                    appState.renameFolder(id: folder.id, newName: newName)
                    if renamingFolderId == folder.id {
                        renamingFolderId = nil
                    }
                    if shouldRestoreTreeFocus {
                        focusedFolderId = folder.id
                        isTreeFocused = true
                        DispatchQueue.main.async {
                            keyResponderBridge.focus()
                        }
                    }
                },
                onCancelRename: { shouldRestoreTreeFocus in
                    if renamingFolderId == folder.id {
                        renamingFolderId = nil
                    }
                    if shouldRestoreTreeFocus {
                        focusedFolderId = folder.id
                        isTreeFocused = true
                        DispatchQueue.main.async {
                            keyResponderBridge.focus()
                        }
                    }
                },
                onCreateNoteInFolder: {
                    expandedFolderIds.insert(folder.id)
                    _ = appState.createNewNote(inFolder: folder.id, isQuickNote: false)
                },
                onCreateSubfolder: {
                    expandedFolderIds.insert(folder.id)
                    createAndBeginRenamingFolder(parentId: folder.id)
                },
                onCustomize: {
                    if let fullFolder = sidebarStore.snapshot.foldersById[folder.id] {
                        customizingFolder = fullFolder
                    }
                },
                onMoveToTopLevel: {
                    appState.moveFolder(id: folder.id, newParentId: nil)
                },
                onExportMarkdown: {
                    if let fullFolder = sidebarStore.snapshot.foldersById[folder.id] {
                        appState.exportFolderAsMarkdown(fullFolder)
                    }
                },
                onDelete: {
                    appState.deleteFolder(id: folder.id)
                },
                onHandleDrop: { items in
                    handleDrop(items, ontoFolderId: folder.id)
                }
            )
            .equatable()
            .id(item.id)

        case .note(let note, let depth, let isInPinned):
            ExplorerInlineNoteRow(
                note: note,
                depth: depth,
                isSelected: selectedNoteId == note.id,
                isInPinnedSection: isInPinned,
                accentColor: accentColor,
                accentHex: accentHex,
                uiZoomScale: sidebarStore.uiZoomScale,
                onSelect: {
                    selectNoteRow(note)
                },
                onOpenDetached: {
                    openWindow(id: "detached-note", value: note.id)
                },
                onTogglePin: {
                    appState.togglePin(noteId: note.id)
                },
                onDuplicate: {
                    appState.duplicateNote(noteId: note.id)
                },
                onToggleLock: {
                    appState.toggleLock(noteId: note.id)
                },
                availableMoveFolders: {
                    sidebarStore.snapshot.folders
                },
                onMoveToFolder: { targetFolderId in
                    appState.moveNote(noteId: note.id, toFolder: targetFolderId)
                },
                onCopyDeepLink: {
                    appState.copyDeepLink(for: note.id)
                },
                onExportMarkdown: {
                    if let resolved = appState.note(for: note.id) {
                        appState.exportNote(resolved, format: .markdown)
                    }
                },
                onDelete: {
                    appState.deleteNote(noteId: note.id)
                }
            )
            .equatable()
            .id(item.id)
        }
    }

    // MARK: - Section Headers

    private func pinnedSectionHeader(count: Int, accentColor: Color) -> some View {
        HStack(spacing: 5) {
            Button {
                isPinnedSectionExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .rotationEffect(.degrees(isPinnedSectionExpanded ? 90 : 0))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .frame(width: 10)

                    Image(systemName: "pin.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accentColor)

                    Text("PINNED")
                        .font(AppleNotesTheme.panelHeaderFont)
                        .tracking(0.6)
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Text("\(count)")
                .font(AppleNotesTheme.compactBadgeFont)
                .monospacedDigit()
                .foregroundStyle(AppleNotesTheme.tertiaryText)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
    }

    private func foldersSectionHeader(accentColor: Color) -> some View {
        HStack(spacing: 5) {
            Button {
                isFoldersSectionExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .rotationEffect(.degrees(isFoldersSectionExpanded ? 90 : 0))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .frame(width: 10)

                    Text("FOLDERS")
                        .font(AppleNotesTheme.panelHeaderFont)
                        .tracking(0.6)
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                isFoldersSectionExpanded = true
                createAndBeginRenamingFolder(parentId: nil)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New Top-Level Folder")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isDropTargetedOnFoldersRoot ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(isDropTargetedOnFoldersRoot ? accentColor : Color.clear, lineWidth: 1.25)
        )
        .dropDestination(for: String.self) { items, _ in
            handleDropOnFoldersRoot(items)
        } isTargeted: { targeted in
            isDropTargetedOnFoldersRoot = targeted
        }
    }

    // MARK: - Flat Tree Builder

    private func buildPinnedFlatItems(snapshot: SidebarSnapshot) -> [ExplorerFlatItem] {
        guard isPinnedSectionExpanded, !snapshot.pinnedNotes.isEmpty else { return [] }
        return snapshot.pinnedNotes.map { .note($0, depth: 0, isInPinned: true) }
    }

    private func buildFolderTreeFlatItems(snapshot: SidebarSnapshot) -> [ExplorerFlatItem] {
        guard isFoldersSectionExpanded else { return [] }
        let rootFolders = snapshot.childFoldersByParent[nil] ?? []
        guard !rootFolders.isEmpty else { return [] }

        var items: [ExplorerFlatItem] = []
        items.reserveCapacity(snapshot.folders.count + snapshot.totalActiveNotesCount)
        var visitedFolders: Set<UUID> = []

        func appendBranch(_ folder: FolderRowModel, depth: Int) {
            guard visitedFolders.insert(folder.id).inserted else { return }
            let isExpanded = expandedFolderIds.contains(folder.id)
            items.append(.folder(folder, depth: depth, isExpanded: isExpanded))

            guard isExpanded else { return }
            if let children = snapshot.childFoldersByParent[folder.id] {
                for child in children {
                    appendBranch(child, depth: depth + 1)
                }
            }
            if let notes = snapshot.directNotesByFolder[folder.id] {
                for note in notes {
                    items.append(.note(note, depth: depth + 1, isInPinned: false))
                }
            }
        }

        for root in rootFolders {
            appendBranch(root, depth: 0)
        }
        return items
    }

    // MARK: - Actions & Helpers

    private func performInitialExpandIfNeeded() {
        let snapshot = sidebarStore.snapshot
        guard !hasPerformedInitialExpand, !snapshot.folders.isEmpty else { return }
        hasPerformedInitialExpand = true

        for folder in snapshot.folders {
            let row = snapshot.folderRowsById[folder.id]
            let isRoot = folder.parentId == nil
            let hasSubfolders = !(snapshot.childFoldersByParent[folder.id]?.isEmpty ?? true)
            let hasNotes = (row?.noteCount ?? 0) > 0
            if isRoot || hasSubfolders || hasNotes {
                expandedFolderIds.insert(folder.id)
            }
        }

        if let activeNoteId = sidebarStore.selectedNoteId,
           let activeNote = appState.notesById[activeNoteId],
           !activeNote.isDeleted {
            expandAncestorChain(for: activeNote.folderId)
        }
    }

    private func expandAncestorChain(for folderId: UUID) {
        var current: UUID? = folderId
        var guardDepth = 0
        while let id = current, guardDepth < 32 {
            expandedFolderIds.insert(id)
            current = sidebarStore.snapshot.folderRowsById[id]?.parentId
            guardDepth += 1
        }
    }

    private func toggleFolderExpanded(_ folderId: UUID) {
        if expandedFolderIds.contains(folderId) {
            expandedFolderIds.remove(folderId)
        } else {
            expandedFolderIds.insert(folderId)
        }
    }

    private func selectFolderRow(_ folder: FolderRowModel) {
        if sidebarStore.centerMode != .noteEditor {
            sidebarStore.centerMode = .noteEditor
        }
        appState.selectedDestination = .folder(folder.id)
        if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
            appState.viewMode = .list
        }
        focusedFolderId = folder.id
        isTreeFocused = true
        keyResponderBridge.focus()
        if folder.hasChildren || folder.noteCount > 0 {
            toggleFolderExpanded(folder.id)
        }
    }

    private func focusFolderWithoutToggling(_ folderId: UUID) {
        if sidebarStore.centerMode != .noteEditor {
            sidebarStore.centerMode = .noteEditor
        }
        appState.selectedDestination = .folder(folderId)
        if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
            appState.viewMode = .list
        }
        focusedFolderId = folderId
        isTreeFocused = true
        keyResponderBridge.focus()
    }

    private func handleExplorerKeyAction(_ action: ExplorerKeyAction) {
        guard renamingFolderId == nil else { return }
        let snapshot = sidebarStore.snapshot

        switch action {
        case .beginRename:
            guard let targetId = focusedFolderId,
                  snapshot.folderRowsById[targetId] != nil else {
                return
            }
            renamingFolderId = targetId

        case .toggleExpand:
            guard let targetId = focusedFolderId,
                  let folder = snapshot.folderRowsById[targetId] else {
                return
            }
            if folder.hasChildren || folder.noteCount > 0 {
                toggleFolderExpanded(targetId)
            }

        case .collapseOrSelectParent:
            guard let targetId = focusedFolderId,
                  let folder = snapshot.folderRowsById[targetId] else {
                return
            }
            if expandedFolderIds.contains(targetId) && (folder.hasChildren || folder.noteCount > 0) {
                expandedFolderIds.remove(targetId)
            } else if let parentId = folder.parentId,
                      snapshot.folderRowsById[parentId] != nil {
                focusFolderWithoutToggling(parentId)
            }

        case .expandFocused:
            guard let targetId = focusedFolderId,
                  let folder = snapshot.folderRowsById[targetId] else {
                return
            }
            if (folder.hasChildren || folder.noteCount > 0) && !expandedFolderIds.contains(targetId) {
                expandedFolderIds.insert(targetId)
            }

        case .selectPreviousFolder:
            moveFolderFocus(delta: -1, snapshot: snapshot)

        case .selectNextFolder:
            moveFolderFocus(delta: 1, snapshot: snapshot)

        case .clearFocus:
            focusedFolderId = nil
            isTreeFocused = false
            keyResponderBridge.resignIfFocused()
        }
    }

    private func moveFolderFocus(delta: Int, snapshot: SidebarSnapshot) {
        let visibleFolders: [FolderRowModel] = buildFolderTreeFlatItems(snapshot: snapshot).compactMap { item in
            if case .folder(let folder, _, _) = item {
                return folder
            }
            return nil
        }
        guard !visibleFolders.isEmpty else { return }
        guard let currentId = focusedFolderId,
              let currentIdx = visibleFolders.firstIndex(where: { $0.id == currentId }) else {
            focusFolderWithoutToggling(visibleFolders[0].id)
            return
        }
        let targetIdx = min(max(currentIdx + delta, 0), visibleFolders.count - 1)
        if targetIdx != currentIdx {
            focusFolderWithoutToggling(visibleFolders[targetIdx].id)
        }
    }

    private func selectNoteRow(_ note: NoteRowModel) {
        focusedFolderId = nil
        isTreeFocused = false
        keyResponderBridge.resignIfFocused()
        appState.selectedNoteId = note.id
        appState.selectedNoteIds = [note.id]
        if sidebarStore.selectedDestination == .recentlyDeleted {
            appState.selectedDestination = .folder(note.folderId)
        }
        if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
            appState.viewMode = .list
        }
    }

    private func createNoteInActiveContext() {
        if sidebarStore.explorerScope == .quick || sidebarStore.selectedDestination == .quickNotes {
            if let created = appState.createNewNote(isQuickNote: true) {
                appState.selectedNoteId = created.id
                appState.selectedNoteIds = [created.id]
                if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
                    appState.viewMode = .list
                }
                expandAncestorChain(for: created.folderId)
                Task { @MainActor in
                    appState.editorCommandController.send(.focusEditor)
                }
            }
            return
        }

        if sidebarStore.explorerScope == .locked {
            appState.setExplorerScope(.all)
        }

        let explicitFolder: UUID? = {
            if case .folder(let id) = sidebarStore.selectedDestination {
                return id
            }
            if let activeId = sidebarStore.selectedNoteId,
               let activeNote = appState.notesById[activeId],
               !activeNote.isDeleted {
                return activeNote.folderId
            }
            return nil
        }()
        if let created = appState.createNewNote(inFolder: explicitFolder, isQuickNote: false) {
            expandAncestorChain(for: created.folderId)
        }
    }

    private func createAndBeginRenamingFolder(parentId: UUID?) {
        if let created = appState.createFolder(name: "New Folder", parentId: parentId) {
            if let parentId {
                expandedFolderIds.insert(parentId)
            }
            focusedFolderId = created.id
            renamingFolderId = created.id
        }
    }

    private func handleDrop(_ items: [String], ontoFolderId folderId: UUID) -> Bool {
        var handled = false
        for payload in items {
            if payload.hasPrefix("note:"),
               let noteId = UUID(uuidString: String(payload.dropFirst("note:".count))) {
                let selectedIds = sidebarStore.selectedNoteIds
                if selectedIds.contains(noteId) && selectedIds.count > 1 {
                    for multiId in selectedIds {
                        appState.moveNote(noteId: multiId, toFolder: folderId)
                    }
                } else {
                    appState.moveNote(noteId: noteId, toFolder: folderId)
                }
                expandedFolderIds.insert(folderId)
                handled = true
            } else if payload.hasPrefix("folder:"),
                      let draggedFolderId = UUID(uuidString: String(payload.dropFirst("folder:".count))),
                      draggedFolderId != folderId {
                appState.moveFolder(id: draggedFolderId, newParentId: folderId)
                expandedFolderIds.insert(folderId)
                handled = true
            }
        }
        return handled
    }

    private func handleDropOnFoldersRoot(_ items: [String]) -> Bool {
        var handled = false
        for item in items {
            if item.hasPrefix("folder:"),
               let id = UUID(uuidString: String(item.dropFirst("folder:".count))) {
                appState.moveFolder(id: id, newParentId: nil)
                handled = true
            }
        }
        return handled
    }
}

// MARK: - Flattened Virtualized Tree Item

private enum ExplorerFlatItem: Identifiable, Equatable {
    case folder(FolderRowModel, depth: Int, isExpanded: Bool)
    case note(NoteRowModel, depth: Int, isInPinned: Bool)

    var id: String {
        switch self {
        case .folder(let folder, _, _):
            return "folder-\(folder.id.uuidString)"
        case .note(let note, _, let isInPinned):
            return isInPinned ? "pinned-note-\(note.id.uuidString)" : "tree-note-\(note.id.uuidString)"
        }
    }
}

// MARK: - Explorer Header Micro-Icon Button

private struct ExplorerHeaderIconButton: View {
    let systemImage: String
    let tooltip: String
    let isActive: Bool
    var isDisabled: Bool = false
    let accentColor: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                .foregroundStyle(
                    isDisabled
                        ? AppleNotesTheme.tertiaryText.opacity(0.45)
                        : (isActive ? accentColor : (isHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText))
                )
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isActive
                                ? AppleNotesTheme.railActivePillFill(accent: accentColor)
                                : (isHovered && !isDisabled ? AppleNotesTheme.hoverSurface : Color.clear)
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

// MARK: - Tree Vertical Indent Guides

private enum ExplorerTreeMetrics {
    static let baseLeading: CGFloat = 8
    static let indentStep: CGFloat = 14
    static let chevronWidth: CGFloat = 14

    /// Horizontal center of a folder's chevron at a given depth.
    static func guideX(forLevel level: Int) -> CGFloat {
        baseLeading + CGFloat(level) * indentStep + (chevronWidth / 2)
    }
}

private struct TreeIndentGuidesOverlay: View {
    let depth: Int

    var body: some View {
        if depth > 0 {
            ZStack(alignment: .leading) {
                ForEach(0..<depth, id: \.self) { level in
                    Rectangle()
                        .fill(AppleNotesTheme.treeGuideLine)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                        .offset(x: ExplorerTreeMetrics.guideX(forLevel: level))
                }
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Pure Equatable Folder Row View

private struct ExplorerFolderRowView: View, Equatable {
    let folder: FolderRowModel
    let depth: Int
    let isExpanded: Bool
    let isSelected: Bool
    let isFocusedFolder: Bool
    let hasSelectedDirectNote: Bool
    let isSplitNotesListVisible: Bool
    let isRenaming: Bool
    let accentColor: Color
    let accentHex: String
    let uiZoomScale: CGFloat

    let onSelect: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: (String, Bool) -> Void
    let onCancelRename: (Bool) -> Void
    let onCreateNoteInFolder: () -> Void
    let onCreateSubfolder: () -> Void
    let onCustomize: () -> Void
    let onMoveToTopLevel: () -> Void
    let onExportMarkdown: () -> Void
    let onDelete: () -> Void
    let onHandleDrop: ([String]) -> Bool

    @State private var isHovered: Bool = false
    @State private var isDropTargeted: Bool = false

    static func == (lhs: ExplorerFolderRowView, rhs: ExplorerFolderRowView) -> Bool {
        lhs.folder == rhs.folder
            && lhs.depth == rhs.depth
            && lhs.isExpanded == rhs.isExpanded
            && lhs.isSelected == rhs.isSelected
            && lhs.isFocusedFolder == rhs.isFocusedFolder
            && lhs.hasSelectedDirectNote == rhs.hasSelectedDirectNote
            && lhs.isSplitNotesListVisible == rhs.isSplitNotesListVisible
            && lhs.isRenaming == rhs.isRenaming
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    private var hasExpandableContent: Bool {
        folder.hasChildren || folder.noteCount > 0
    }

    private var folderIconColor: Color {
        Color.fromHex(folder.colorHex) ?? accentColor
    }

    private var rowBackgroundFill: Color {
        if isDropTargeted {
            return accentColor.opacity(0.22)
        }
        if isFocusedFolder || isRenaming {
            return AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
        }
        if isSelected {
            return hasSelectedDirectNote && !isSplitNotesListVisible
                ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor).opacity(0.45)
                : AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
        }
        if isHovered {
            return AppleNotesTheme.hoverSurface
        }
        return Color.clear
    }

    private var rowBorderStroke: Color {
        if isDropTargeted {
            return accentColor
        }
        if isFocusedFolder && !isRenaming {
            return accentColor.opacity(0.55)
        }
        if isSelected && (!hasSelectedDirectNote || isSplitNotesListVisible) {
            return AppleNotesTheme.sidebarSelectedBorder(accent: accentColor)
        }
        return Color.clear
    }

    var body: some View {
        HStack(spacing: 4) {
            // Instant disclosure chevron (plain indicator; whole row toggles expand/collapse like VS Code)
            if hasExpandableContent {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .frame(width: ExplorerTreeMetrics.chevronWidth, height: 18)
            } else {
                Spacer()
                    .frame(width: ExplorerTreeMetrics.chevronWidth)
            }

            Image(systemName: folder.icon.isEmpty ? "folder" : folder.icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(folderIconColor)
                .frame(width: 17, height: 17)

            if isRenaming {
                ExplorerInlineRenameField(
                    initialText: folder.name,
                    onCommit: onCommitRename,
                    onCancel: onCancelRename
                )
                .frame(height: 18)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(AppleNotesTheme.editorBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .stroke(accentColor, lineWidth: 1.25)
                )
            } else {
                Text(folder.name)
                    .font(.system(size: 13 * uiZoomScale, weight: isSelected || isFocusedFolder ? .semibold : .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                // Fixed-width trailing hover action slot prevents layout thrash on hover
                HStack(spacing: 2) {
                    Button(action: onCreateNoteInFolder) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .frame(width: 18, height: 18)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(AppleNotesTheme.hoverSurface)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("New Note in \(folder.name)")

                    Button(action: onCreateSubfolder) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .frame(width: 18, height: 18)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(AppleNotesTheme.hoverSurface)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("New Subfolder in \(folder.name)")
                }
                .frame(width: 38, alignment: .trailing)
                .opacity(isHovered ? 1 : 0)
                .allowsHitTesting(isHovered)

                if folder.noteCount > 0 {
                    Text("\(folder.noteCount)")
                        .font(AppleNotesTheme.compactBadgeFont)
                        .monospacedDigit()
                        .foregroundStyle(isSelected || isFocusedFolder ? AppleNotesTheme.secondaryText : AppleNotesTheme.tertiaryText)
                        .padding(.leading, 2)
                }
            }
        }
        .padding(.leading, ExplorerTreeMetrics.baseLeading + CGFloat(depth) * ExplorerTreeMetrics.indentStep)
        .padding(.trailing, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(rowBackgroundFill)
                .padding(.vertical, 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .stroke(rowBorderStroke, lineWidth: isDropTargeted ? 1.5 : (isFocusedFolder && !isRenaming ? 1.0 : 0.75))
                .padding(.vertical, 1)
        )
        .overlay(alignment: .leading) {
            TreeIndentGuidesOverlay(depth: depth)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isRenaming else { return }
            onSelect()
        }
        .onHover { isHovered = $0 }
        .draggable("folder:\(folder.id.uuidString)")
        .dropDestination(for: String.self) { items, _ in
            onHandleDrop(items)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .contextMenu {
            Button(action: onCreateNoteInFolder) {
                Label("New Note in Folder", systemImage: "square.and.pencil")
            }

            Button(action: onCreateSubfolder) {
                Label("New Subfolder", systemImage: "folder.badge.plus")
            }

            Divider()

            Button(action: onBeginRename) {
                Label("Rename", systemImage: "pencil")
            }

            Button(action: onCustomize) {
                Label("Customize Icon & Color…", systemImage: "paintbrush")
            }

            if folder.parentId != nil {
                Button(action: onMoveToTopLevel) {
                    Label("Move to Top Level", systemImage: "arrow.up.to.line")
                }
            }

            Divider()

            Button(action: onExportMarkdown) {
                Label("Export Folder as Markdown…", systemImage: "square.and.arrow.up")
            }

            Divider()

            Button(role: .destructive, action: onDelete) {
                Label("Delete Folder", systemImage: "trash")
            }
            .disabled(folder.isDefault)
        }
    }
}

// MARK: - Pure Equatable Inline Note Row

private struct ExplorerInlineNoteRow: View, Equatable {
    let note: NoteRowModel
    let depth: Int
    let isSelected: Bool
    let isInPinnedSection: Bool
    let accentColor: Color
    let accentHex: String
    let uiZoomScale: CGFloat

    let onSelect: () -> Void
    let onOpenDetached: () -> Void
    let onTogglePin: () -> Void
    let onDuplicate: () -> Void
    let onToggleLock: () -> Void
    let availableMoveFolders: () -> [Folder]
    let onMoveToFolder: (UUID) -> Void
    let onCopyDeepLink: () -> Void
    let onExportMarkdown: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: ExplorerInlineNoteRow, rhs: ExplorerInlineNoteRow) -> Bool {
        lhs.note == rhs.note
            && lhs.depth == rhs.depth
            && lhs.isSelected == rhs.isSelected
            && lhs.isInPinnedSection == rhs.isInPinnedSection
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    private var leadingIconName: String {
        note.isLocked ? "lock.fill" : "doc.text"
    }

    private var leadingIconColor: Color {
        if isSelected {
            return accentColor
        }
        if note.isLocked {
            return accentColor.opacity(0.85)
        }
        return AppleNotesTheme.secondaryText
    }

    private var microBadges: [(symbol: String, color: Color)] {
        var result: [(String, Color)] = []

        if isInPinnedSection || note.isPinned {
            result.append(("pin.fill", accentColor))
        }

        if !note.isRedactedLocked {
            if note.hasChecklist {
                result.append(("checklist", AppleNotesTheme.tertiaryText))
            }
            if note.hasTables {
                result.append(("tablecells", AppleNotesTheme.tertiaryText))
            }
            if note.hasSketches {
                result.append(("scribble", AppleNotesTheme.tertiaryText))
            }
            if note.hasAudio {
                result.append(("waveform", AppleNotesTheme.tertiaryText))
            }
            if note.hasAttachments {
                result.append(("paperclip", AppleNotesTheme.tertiaryText))
            }
        }

        return Array(result.prefix(3))
    }

    private var noteLeadingPadding: CGFloat {
        if isInPinnedSection {
            return 10
        }
        return ExplorerTreeMetrics.baseLeading + CGFloat(depth) * ExplorerTreeMetrics.indentStep + 4
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: leadingIconName)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(leadingIconColor)
                .frame(width: 15, height: 15)

            Text(note.title.isEmpty ? "New Note" : note.title)
                .font(.system(size: 12.5 * uiZoomScale, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if !microBadges.isEmpty {
                HStack(spacing: 3) {
                    ForEach(Array(microBadges.enumerated()), id: \.offset) { _, badge in
                        Image(systemName: badge.symbol)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(badge.color)
                    }
                }
            }

            Text(note.formattedCompactDate)
                .font(AppleNotesTheme.compactBadgeFont)
                .monospacedDigit()
                .foregroundStyle(isSelected ? AppleNotesTheme.secondaryText : AppleNotesTheme.tertiaryText)
                .fixedSize()
        }
        .padding(.leading, noteLeadingPadding)
        .padding(.trailing, 8)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(
                    isSelected
                        ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                        : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                )
                .padding(.vertical, 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .stroke(
                    isSelected
                        ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor)
                        : Color.clear,
                    lineWidth: 1
                )
                .padding(.vertical, 1)
        )
        .overlay(alignment: .leading) {
            TreeIndentGuidesOverlay(depth: depth)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if NSApp.currentEvent?.clickCount == 2 {
                onSelect()
                onOpenDetached()
            } else {
                onSelect()
            }
        }
        .onHover { isHovered = $0 }
        .draggable("note:\(note.id.uuidString)")
        .contextMenu {
            Button(action: onOpenDetached) {
                Label("Open in New Window", systemImage: "macwindow.badge.plus")
            }

            Divider()

            Button(action: onTogglePin) {
                Label(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin")
            }

            Button(action: onDuplicate) {
                Label("Duplicate", systemImage: "doc.on.doc")
            }
            .disabled(note.isLocked)

            Button(action: onToggleLock) {
                Label(note.isLocked ? "Remove Lock" : "Lock", systemImage: note.isLocked ? "lock.open" : "lock")
            }

            Menu {
                ForEach(availableMoveFolders()) { targetFolder in
                    Button {
                        onMoveToFolder(targetFolder.id)
                    } label: {
                        Label(targetFolder.name, systemImage: targetFolder.icon.isEmpty ? "folder" : targetFolder.icon)
                    }
                    .disabled(targetFolder.id == note.folderId)
                }
            } label: {
                Label("Move to Folder", systemImage: "folder")
            }

            Divider()

            Button(action: onCopyDeepLink) {
                Label("Copy Deep Link", systemImage: "link")
            }

            Button(action: onExportMarkdown) {
                Label("Export as Markdown", systemImage: "square.and.arrow.up")
            }
            .disabled(note.isRedactedLocked)

            Divider()

            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

// MARK: - Folder Icon & Color Customization Popover

private struct ExplorerFolderCustomizationPopover: View {
    let folder: Folder
    let onSave: (Folder) -> Void

    @State private var selectedIcon: String
    @State private var selectedColorHex: String

    init(folder: Folder, onSave: @escaping (Folder) -> Void) {
        self.folder = folder
        self.onSave = onSave
        self._selectedIcon = State(initialValue: folder.icon.isEmpty ? "folder" : folder.icon)
        self._selectedColorHex = State(initialValue: folder.colorHex ?? AppleNotesTheme.defaultAccentHex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: selectedIcon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(hex: selectedColorHex))
                Text("Customize \"\(folder.name)\"")
                    .font(.headline)
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Color")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(AppleNotesTheme.folderColorSwatches, id: \.hex) { swatch in
                        let isChosen = selectedColorHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                        Button {
                            selectedColorHex = swatch.hex
                        } label: {
                            Circle()
                                .fill(Color(hex: swatch.hex))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary, lineWidth: isChosen ? 2 : 0)
                                        .padding(-2)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(swatch.name)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("SF Symbol")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 6), spacing: 6) {
                    ForEach(AppleNotesTheme.folderIconOptions, id: \.self) { symbol in
                        let isChosen = selectedIcon == symbol
                        Button {
                            selectedIcon = symbol
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 14))
                                .frame(width: 30, height: 30)
                                .foregroundStyle(
                                    isChosen
                                        ? AppleNotesTheme.contrastingForeground(forAccentHex: selectedColorHex)
                                        : Color(hex: selectedColorHex)
                                )
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isChosen ? Color(hex: selectedColorHex) : AppleNotesTheme.secondarySurface)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Apply") {
                    var updated = folder
                    updated.icon = selectedIcon
                    updated.colorHex = selectedColorHex
                    onSave(updated)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: selectedColorHex))
            }
        }
        .padding(14)
        .frame(width: 266)
    }
}

// MARK: - VS Code-Style Explorer Keyboard Responder (AppKit First Responder)

private enum ExplorerKeyAction {
    case beginRename
    case toggleExpand
    case collapseOrSelectParent
    case expandFocused
    case selectPreviousFolder
    case selectNextFolder
    case clearFocus
}

@MainActor
private final class ExplorerKeyResponderBridge: ObservableObject {
    weak var responderView: ExplorerKeyResponderView?

    func focus() {
        guard let view = responderView, let window = view.window else { return }
        if window.firstResponder !== view {
            window.makeFirstResponder(view)
        }
    }

    func resignIfFocused() {
        guard let view = responderView, let window = view.window else { return }
        if window.firstResponder === view {
            window.makeFirstResponder(nil)
        }
    }
}

private final class ExplorerKeyResponderView: NSView {
    var canHandleExplorerKeys: (() -> Bool)?
    var onKeyAction: ((ExplorerKeyAction) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            notifyFocusChangeAsync()
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            notifyFocusChangeAsync()
        }
        return resigned
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, window?.firstResponder === self {
            let callback = onFocusChanged
            DispatchQueue.main.async {
                callback?(false)
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func notifyFocusChangeAsync() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let isFocused = (self.window?.firstResponder === self)
            self.onFocusChanged?(isFocused)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard canHandleExplorerKeys?() == true else {
            super.keyDown(with: event)
            return
        }
        let activeModifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard activeModifiers.isEmpty else {
            super.keyDown(with: event)
            return
        }

        switch event.keyCode {
        case 36, 76: // Return / Numpad Enter
            guard !event.isARepeat else { return }
            onKeyAction?(.beginRename)
        case 49: // Space
            guard !event.isARepeat else { return }
            onKeyAction?(.toggleExpand)
        case 123: // Left Arrow
            onKeyAction?(.collapseOrSelectParent)
        case 124: // Right Arrow
            onKeyAction?(.expandFocused)
        case 125: // Down Arrow
            onKeyAction?(.selectNextFolder)
        case 126: // Up Arrow
            onKeyAction?(.selectPreviousFolder)
        case 53: // Escape
            guard !event.isARepeat else { return }
            onKeyAction?(.clearFocus)
        default:
            super.keyDown(with: event)
        }
    }
}

private struct ExplorerKeyResponderHost: NSViewRepresentable {
    let bridge: ExplorerKeyResponderBridge
    let canHandleExplorerKeys: () -> Bool
    let onKeyAction: (ExplorerKeyAction) -> Void
    let onFocusChanged: (Bool) -> Void

    func makeNSView(context: Context) -> ExplorerKeyResponderView {
        let view = ExplorerKeyResponderView(frame: .zero)
        view.canHandleExplorerKeys = canHandleExplorerKeys
        view.onKeyAction = onKeyAction
        view.onFocusChanged = onFocusChanged
        bridge.responderView = view
        return view
    }

    func updateNSView(_ nsView: ExplorerKeyResponderView, context: Context) {
        nsView.canHandleExplorerKeys = canHandleExplorerKeys
        nsView.onKeyAction = onKeyAction
        nsView.onFocusChanged = onFocusChanged
        bridge.responderView = nsView
    }
}

// MARK: - Native AppKit Inline Rename Field (Auto Select-All + Full IME Support)

private struct ExplorerInlineRenameField: NSViewRepresentable {
    let initialText: String
    let onCommit: (String, Bool) -> Void
    let onCancel: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCommit: onCommit, onCancel: onCancel)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: initialText)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        field.textColor = NSColor.labelColor
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderString = "Folder Name"
        field.delegate = context.coordinator

        context.coordinator.textField = field
        DispatchQueue.main.async { [weak coordinator = context.coordinator] in
            coordinator?.focusAndSelectAllIfNeeded()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak coordinator = context.coordinator] in
            coordinator?.focusAndSelectAllIfNeeded()
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
        context.coordinator.textField = nsView
        if !context.coordinator.hasFocusedOnce {
            DispatchQueue.main.async { [weak coordinator = context.coordinator] in
                coordinator?.focusAndSelectAllIfNeeded()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var textField: NSTextField?
        var onCommit: (String, Bool) -> Void
        var onCancel: (Bool) -> Void
        var hasFocusedOnce: Bool = false
        private var didFinish: Bool = false

        init(
            onCommit: @escaping (String, Bool) -> Void,
            onCancel: @escaping (Bool) -> Void
        ) {
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func focusAndSelectAllIfNeeded() {
            guard !didFinish, !hasFocusedOnce, let field = textField, let window = field.window else { return }
            if window.makeFirstResponder(field) {
                hasFocusedOnce = true
                field.currentEditor()?.selectAll(nil)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:))
                || commandSelector == #selector(NSResponder.insertLineBreak(_:)) {
                guard !didFinish else { return true }
                didFinish = true
                onCommit(control.stringValue, true)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !didFinish else { return true }
                didFinish = true
                onCancel(true)
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard !didFinish else { return }
            didFinish = true
            let value = textField?.stringValue ?? ""
            onCommit(value, false)
        }
    }
}
