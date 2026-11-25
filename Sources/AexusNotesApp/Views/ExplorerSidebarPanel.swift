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

    // Inline folder rename & single mutually-exclusive VS Code-style tree selection state
    @State private var renamingFolderId: UUID?
    @State private var focusedFolderId: UUID?
    @State private var isTreeFocused: Bool = false
    @State private var isTreeSelectionCleared: Bool = false
    @State private var selectedNoteInPinnedSection: Bool = false
    @StateObject private var keyResponderBridge = ExplorerKeyResponderBridge()

    // Single panel-level folder customization popover
    @State private var customizingFolder: Folder?

    // Drag-and-drop state on root header & trailing root zone (plus 0ms 120Hz in-panel direct drag)
    @State private var isDropTargetedOnFoldersRoot: Bool = false
    @State private var isDropTargetedOnEmptyRootSpace: Bool = false
    @State private var activeDirectDrag: ExplorerTreeDragPayload? = nil
    @State private var directDragLocation: CGPoint = .zero
    @State private var activeDirectDropTarget: ExplorerTreeDropTarget? = nil
    @State private var folderRowFrames: [UUID: CGRect] = [:]
    @State private var noteRowFrames: [UUID: ExplorerNoteRowGeometry] = [:]
    @State private var filesHeaderFrame: CGRect = .zero
    @State private var emptyRootZoneFrame: CGRect = .zero
    @State private var treeBoundsSize: CGSize = .zero

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        VStack(spacing: 0) {
            explorerHeader
            if sidebarStore.explorerScope != .tree {
                activeScopeBanner
            }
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
                isTreeSelectionCleared = false
                if let newId, appState.notesById[newId]?.isPinned != true {
                    selectedNoteInPinnedSection = false
                }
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
                isTreeSelectionCleared = false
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

    // MARK: - Single Mutually-Exclusive Explorer Tree Selection

    /// Active folder selected in the Explorer tree. When non-nil, NO note row is highlighted.
    private var activeTreeSelectedFolderId: UUID? {
        if let renamingFolderId {
            return renamingFolderId
        }
        return focusedFolderId
    }

    /// Active note selected in the Explorer tree. Only non-nil when no folder is selected and selection wasn't cleared.
    private var activeTreeSelectedNoteId: UUID? {
        guard activeTreeSelectedFolderId == nil, !isTreeSelectionCleared else {
            return nil
        }
        return sidebarStore.selectedNoteId
    }

    /// Resolves the VS Code-style target folder for top-bar Add File / Add Folder actions.
    /// Returns `nil` for the transparent workspace root (top-level loose notes & top-level folders).
    private func resolveCreationTargetFolderId(snapshot: SidebarSnapshot) -> UUID? {
        let defaultId = snapshot.defaultFolderId
        if let folderId = activeTreeSelectedFolderId,
           folderId != defaultId,
           snapshot.folderRowsById[folderId] != nil {
            return folderId
        }
        if isTreeSelectionCleared {
            return nil
        }
        if let activeNoteId = sidebarStore.selectedNoteId,
           let activeNote = appState.notesById[activeNoteId],
           !activeNote.isDeleted,
           activeNote.folderId != defaultId,
           snapshot.folderRowsById[activeNote.folderId] != nil {
            return activeNote.folderId
        }
        return nil
    }

    // MARK: - VS Code-Style Explorer Header (54pt: New Note + New Folder + More)

    private var explorerHeader: some View {
        let accentColor = sidebarStore.accentColor
        let isSplitVisible = sidebarStore.isSplitNotesListVisible
        let isTreeScope = sidebarStore.explorerScope == .tree
        let snapshot = sidebarStore.snapshot
        let z = sidebarStore.uiZoomScale
        let targetFolderName: String? = resolveCreationTargetFolderId(snapshot: snapshot)
            .flatMap { snapshot.folderRowsById[$0]?.name }

        let newNoteTooltip = targetFolderName.map { "New Note in \"\($0)\" (⌘N)" } ?? "New Note (⌘N)"
        let newFolderTooltip = targetFolderName.map { "New Subfolder in \"\($0)\" (⇧⌘N)" } ?? "New Folder (⇧⌘N)"

        return HStack(spacing: 4) {
            Text("NOTES")
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            ExplorerHeaderIconButton(
                systemImage: "doc.badge.plus",
                tooltip: newNoteTooltip,
                isActive: false,
                accentColor: accentColor,
                uiZoomScale: z
            ) {
                createNoteInActiveContext()
            }

            ExplorerHeaderIconButton(
                systemImage: "folder.badge.plus",
                tooltip: newFolderTooltip,
                isActive: false,
                accentColor: accentColor,
                uiZoomScale: z
            ) {
                createFolderInActiveContext()
            }

            Menu {
                Section("View") {
                    ForEach(ExplorerScope.allCases) { scope in
                        let badge = scopeBadgeCount(for: scope, snapshot: snapshot)
                        Button {
                            appState.setExplorerScope(scope)
                        } label: {
                            let labelText = badge.map { "\(scope.title) (\($0))" } ?? scope.title
                            if sidebarStore.explorerScope == scope {
                                Label(labelText, systemImage: "checkmark")
                            } else {
                                Text(labelText)
                            }
                        }
                    }
                }

                Divider()

                Button {
                    if sidebarStore.explorerScope != .tree {
                        appState.setExplorerScope(.tree)
                    }
                    isFoldersSectionExpanded = true
                    createAndBeginRenamingFolder(parentId: nil)
                } label: {
                    Label("New Top-Level Folder", systemImage: "folder.badge.plus")
                }

                Button {
                    appState.isSplitNotesListVisible.toggle()
                    if appState.isSplitNotesListVisible && appState.viewMode != .list {
                        appState.viewMode = .list
                    }
                } label: {
                    Label(
                        isSplitVisible ? "Hide Split Notes List" : "Show Split Notes List",
                        systemImage: "rectangle.split.2x1"
                    )
                }

                if isTreeScope && !expandedFolderIds.isEmpty {
                    Button {
                        expandedFolderIds.removeAll()
                    } label: {
                        Label("Collapse All Folders", systemImage: "rectangle.compress.vertical")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 20.5 * min(1.3, z), weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Explorer View & Filter Options")
        }
        .padding(.horizontal, 16)
        .frame(height: round(58 * min(1.3, z)))
    }

    // Shown ONLY when an explicit filter scope (All / Quick / Locked) is active
    private var activeScopeBanner: some View {
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let currentScope = sidebarStore.explorerScope
        let count = scopeBadgeCount(for: currentScope, snapshot: sidebarStore.snapshot)
        let z = sidebarStore.uiZoomScale

        return HStack(spacing: 6) {
            Text(count.map { "\(currentScope.title) · \($0)" } ?? currentScope.title)
                .font(.system(size: 13.5 * z, weight: .semibold))
                .foregroundStyle(accessibleAccent)

            Spacer()

            Button {
                appState.setExplorerScope(.tree)
            } label: {
                HStack(spacing: 4) {
                    Text("Back to Tree")
                        .font(.system(size: 13 * z, weight: .medium))
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13 * z))
                }
                .foregroundStyle(AppleNotesTheme.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 9)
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
        let activeFolderId = activeTreeSelectedFolderId
        let activeNoteId = activeTreeSelectedNoteId
        let isRootDirectTargeted = (activeDirectDropTarget == .workspaceRoot)

        let pinnedItems = buildPinnedFlatItems(snapshot: snapshot)
        let workspaceTreeItems = buildFolderTreeFlatItems(snapshot: snapshot)

        return ZStack(alignment: .topLeading) {
            ScrollViewReader { scrollProxy in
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
                                        activeFolderId: activeFolderId,
                                        activeNoteId: activeNoteId
                                    )
                                }
                            }

                            Spacer()
                                .frame(height: 10)
                        }

                        foldersSectionHeader(accentColor: accentColor, isDirectRootTargeted: isRootDirectTargeted)
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: ExplorerFilesHeaderFrameKey.self,
                                        value: geo.frame(in: .named("explorerTreeSpace"))
                                    )
                                }
                            )

                        if isFoldersSectionExpanded {
                            if workspaceTreeItems.isEmpty {
                                let z = sidebarStore.uiZoomScale
                                VStack(spacing: 12) {
                                    Text("No notes yet")
                                        .font(.system(size: 14.5 * z, weight: .medium))
                                        .foregroundStyle(AppleNotesTheme.secondaryText)
                                    HStack(spacing: 10) {
                                        Button("New Note") {
                                            clearTreeSelection()
                                            createNoteInActiveContext()
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.regular)

                                        Button("New Folder") {
                                            createAndBeginRenamingFolder(parentId: nil)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.regular)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 22)
                            } else {
                                ForEach(workspaceTreeItems) { item in
                                    flatItemRow(
                                        item: item,
                                        accentColor: accentColor,
                                        accentHex: accentHex,
                                        activeFolderId: activeFolderId,
                                        activeNoteId: activeNoteId
                                    )
                                }
                            }
                        }

                        // VS Code-style empty root drop zone: click to deselect, or drop ANY note/folder here to move out to Top Level!
                        ZStack(alignment: .top) {
                            Color.clear
                                .frame(maxWidth: .infinity, minHeight: 180)

                            if isDropTargetedOnEmptyRootSpace || isRootDirectTargeted {
                                let z = sidebarStore.uiZoomScale
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.up.to.line")
                                        .font(.system(size: 13.5 * z, weight: .semibold))
                                    Text("Drop to move to Top Level")
                                        .font(.system(size: 13.5 * z, weight: .semibold))
                                }
                                .foregroundStyle(accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(AppleNotesTheme.sidebarSelectedFill(accent: accentColor))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(accentColor.opacity(0.85), style: StrokeStyle(lineWidth: 1.35, dash: [5, 3]))
                                )
                                .padding(.top, 10)
                                .padding(.horizontal, 4)
                            }
                        }
                        .contentShape(Rectangle())
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: ExplorerEmptyRootZoneFrameKey.self,
                                    value: geo.frame(in: .named("explorerTreeSpace"))
                                )
                            }
                        )
                        .onTapGesture {
                            clearTreeSelection()
                        }
                        .dropDestination(for: String.self) { items, _ in
                            handleDropOnFoldersRoot(items)
                        } isTargeted: { targeted in
                            isDropTargetedOnEmptyRootSpace = targeted
                        }
                        .contextMenu {
                            Button {
                                clearTreeSelection()
                                createNoteInActiveContext()
                            } label: {
                                Label("New Note", systemImage: "doc.badge.plus")
                            }
                            Button {
                                createAndBeginRenamingFolder(parentId: nil)
                            } label: {
                                Label("New Top-Level Folder", systemImage: "folder.badge.plus")
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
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

            // 120Hz zero-lag floating drag ghost pill tracking the cursor inside Explorer
            if let drag = activeDirectDrag {
                directDragGhostView(for: drag, accentColor: accentColor)
                    .position(
                        x: max(56, min(max(56, treeBoundsSize.width - 56), directDragLocation.x)),
                        y: max(18, min(max(18, treeBoundsSize.height - 18), directDragLocation.y - 16))
                    )
                    .allowsHitTesting(false)
                    .zIndex(100)
            }
        }
        .coordinateSpace(name: "explorerTreeSpace")
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { treeBoundsSize = geo.size }
                    .onChange(of: geo.size) { _, newSize in treeBoundsSize = newSize }
            }
        )
        .onPreferenceChange(ExplorerFolderFrameKey.self) { frames in
            folderRowFrames = frames
        }
        .onPreferenceChange(ExplorerNoteFrameKey.self) { frames in
            noteRowFrames = frames
        }
        .onPreferenceChange(ExplorerFilesHeaderFrameKey.self) { frame in
            filesHeaderFrame = frame
        }
        .onPreferenceChange(ExplorerEmptyRootZoneFrameKey.self) { frame in
            emptyRootZoneFrame = frame
        }
    }

    private func directDragGhostView(for payload: ExplorerTreeDragPayload, accentColor: Color) -> some View {
        let z = sidebarStore.uiZoomScale
        let icon: String
        let title: String
        switch payload {
        case .note(_, let noteTitle, _):
            icon = "doc.text"
            title = noteTitle.isEmpty ? "New Note" : noteTitle
        case .folder(_, let folderName, _):
            icon = "folder.fill"
            title = folderName
        }

        return HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14 * z, weight: .semibold))
                .foregroundStyle(accentColor)
            Text(title)
                .font(.system(size: 14 * z, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(AppleNotesTheme.editorBackground.opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(accentColor.opacity(0.75), lineWidth: 1.2)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 8, y: 3)
    }

    @ViewBuilder
    private func flatItemRow(
        item: ExplorerFlatItem,
        accentColor: Color,
        accentHex: String,
        activeFolderId: UUID?,
        activeNoteId: UUID?
    ) -> some View {
        let defaultId = sidebarStore.snapshot.defaultFolderId

        switch item {
        case .folder(let folder, let depth, let isExpanded):
            let isDirectDropTarget = (activeDirectDropTarget == .folder(folder.id))
            let isBeingDirectDragged: Bool = {
                if case .folder(let dragId, _, _) = activeDirectDrag { return dragId == folder.id }
                return false
            }()

            ExplorerFolderRowView(
                folder: folder,
                depth: depth,
                isExpanded: isExpanded,
                isSelected: activeFolderId == folder.id,
                isRenaming: renamingFolderId == folder.id,
                canMoveToTopLevel: folder.parentId != nil && folder.parentId != defaultId,
                isDirectDropTargeted: isDirectDropTarget,
                isBeingDragged: isBeingDirectDragged,
                accentColor: accentColor,
                accentHex: accentHex,
                uiZoomScale: sidebarStore.uiZoomScale,
                onSelect: {
                    selectFolderRow(folder)
                },
                onBeginRename: {
                    appState.selectedDestination = .folder(folder.id)
                    isTreeSelectionCleared = false
                    focusedFolderId = folder.id
                    isTreeFocused = true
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
                        isTreeSelectionCleared = false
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
                        isTreeSelectionCleared = false
                        DispatchQueue.main.async {
                            keyResponderBridge.focus()
                        }
                    }
                },
                onCreateNoteInFolder: {
                    createNote(inFolderId: folder.id)
                },
                onCreateSubfolder: {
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
                },
                onDirectDragChanged: { location in
                    handleDirectDragChanged(
                        payload: .folder(id: folder.id, name: folder.name, sourceParentId: folder.parentId),
                        location: location
                    )
                },
                onDirectDragEnded: { location in
                    handleDirectDragEnded(
                        payload: .folder(id: folder.id, name: folder.name, sourceParentId: folder.parentId),
                        location: location
                    )
                }
            )
            .equatable()
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: ExplorerFolderFrameKey.self,
                        value: [folder.id: geo.frame(in: .named("explorerTreeSpace"))]
                    )
                }
            )
            .id(item.id)

        case .note(let note, let depth, let isInPinned):
            let isRowSelected: Bool = (activeNoteId == note.id)
                && (isInPinned ? selectedNoteInPinnedSection : (!selectedNoteInPinnedSection || !note.isPinned))
            let isTopLevelNote: Bool = (defaultId != nil && note.folderId == defaultId)
            let isBeingDirectDragged: Bool = {
                if case .note(let dragId, _, _) = activeDirectDrag { return dragId == note.id }
                return false
            }()
            let dropInsertionEdge: ExplorerDropEdge? = {
                guard !isInPinned,
                      case .noteInsertion(let targetNoteId, _, let edge) = activeDirectDropTarget,
                      targetNoteId == note.id else {
                    return nil
                }
                return edge
            }()

            ExplorerInlineNoteRow(
                note: note,
                depth: depth,
                isSelected: isRowSelected,
                isInPinnedSection: isInPinned,
                isTopLevel: isTopLevelNote,
                isBeingDragged: isBeingDirectDragged,
                dropInsertionEdge: dropInsertionEdge,
                accentColor: accentColor,
                accentHex: accentHex,
                uiZoomScale: sidebarStore.uiZoomScale,
                onSelect: {
                    selectNoteRow(note, fromPinnedSection: isInPinned)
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
                    sidebarStore.snapshot.folders.filter { $0.id != defaultId }
                },
                onMoveToFolder: { targetFolderId in
                    appState.moveNote(noteId: note.id, toFolder: targetFolderId)
                },
                onMoveToTopLevel: {
                    if let rootId = sidebarStore.snapshot.defaultFolderId ?? appState.defaultFolderId {
                        appState.moveNote(noteId: note.id, toFolder: rootId)
                    }
                },
                onHandleDropToTopLevel: isTopLevelNote && !isInPinned ? { items in
                    handleDropOnFoldersRoot(items)
                } : nil,
                onDirectDragChanged: isInPinned ? nil : { location in
                    handleDirectDragChanged(
                        payload: .note(id: note.id, title: note.title, sourceFolderId: note.folderId),
                        location: location
                    )
                },
                onDirectDragEnded: isInPinned ? nil : { location in
                    handleDirectDragEnded(
                        payload: .note(id: note.id, title: note.title, sourceFolderId: note.folderId),
                        location: location
                    )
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
            .background(
                Group {
                    if !isInPinned {
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: ExplorerNoteFrameKey.self,
                                value: [
                                    note.id: ExplorerNoteRowGeometry(
                                        noteId: note.id,
                                        folderId: note.folderId,
                                        frame: geo.frame(in: .named("explorerTreeSpace"))
                                    )
                                ]
                            )
                        }
                    }
                }
            )
            .id(item.id)
        }
    }

    // MARK: - Section Headers

    private func pinnedSectionHeader(count: Int, accentColor: Color) -> some View {
        let z = sidebarStore.uiZoomScale
        return HStack(spacing: 6) {
            Button {
                isPinnedSectionExpanded.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11 * z, weight: .bold))
                        .rotationEffect(.degrees(isPinnedSectionExpanded ? 90 : 0))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .frame(width: round(12 * z))

                    Image(systemName: "pin.fill")
                        .font(.system(size: 12 * z, weight: .semibold))
                        .foregroundStyle(accentColor)

                    Text("PINNED")
                        .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                        .tracking(0.6)
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Text("\(count)")
                .font(AppleNotesTheme.compactBadgeFont(scale: z))
                .monospacedDigit()
                .foregroundStyle(AppleNotesTheme.secondaryText)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5 * min(1.3, z))
    }

    private func foldersSectionHeader(accentColor: Color, isDirectRootTargeted: Bool) -> some View {
        let isTargeted = isDropTargetedOnFoldersRoot || isDirectRootTargeted
        let z = sidebarStore.uiZoomScale
        return HStack(spacing: 6) {
            Button {
                isFoldersSectionExpanded.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11 * z, weight: .bold))
                        .rotationEffect(.degrees(isFoldersSectionExpanded ? 90 : 0))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .frame(width: round(12 * z))

                    Text("FILES")
                        .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                        .tracking(0.6)
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            if isTargeted {
                Text("Top Level")
                    .font(.system(size: 12 * z, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5 * min(1.3, z))
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isTargeted ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(isTargeted ? accentColor : Color.clear, lineWidth: 1.25)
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
        let defaultId = snapshot.defaultFolderId

        // Treat the system default "Notes" folder as the transparent VS Code / Obsidian workspace root:
        // top-level user folders (including any legacy children of defaultId) and loose standalone notes
        // live side-by-side at depth 0!
        var topLevelFolders: [FolderRowModel] = (snapshot.childFoldersByParent[nil] ?? [])
            .filter { !$0.isDefault && $0.id != defaultId }
        if let defaultId, let legacyChildren = snapshot.childFoldersByParent[defaultId] {
            topLevelFolders.append(contentsOf: legacyChildren)
        }
        let looseTopLevelNotes: [NoteRowModel] = defaultId.flatMap { snapshot.directNotesByFolder[$0] } ?? []

        guard !topLevelFolders.isEmpty || !looseTopLevelNotes.isEmpty else { return [] }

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

        for rootFolder in topLevelFolders {
            appendBranch(rootFolder, depth: 0)
        }
        for looseNote in looseTopLevelNotes {
            items.append(.note(looseNote, depth: 0, isInPinned: false))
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
        isTreeSelectionCleared = false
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
        isTreeSelectionCleared = false
        focusedFolderId = folderId
        isTreeFocused = true
        keyResponderBridge.focus()
    }

    private func clearTreeSelection() {
        focusedFolderId = nil
        isTreeFocused = false
        isTreeSelectionCleared = true
        if case .folder = sidebarStore.selectedDestination {
            appState.selectedDestination = .allNotes
        }
        keyResponderBridge.resignIfFocused()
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

        case .deleteFocused:
            guard let targetId = focusedFolderId,
                  let folder = snapshot.folderRowsById[targetId],
                  !folder.isDefault else {
                return
            }
            focusedFolderId = nil
            appState.deleteFolder(id: targetId)

        case .clearFocus:
            clearTreeSelection()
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

    private func selectNoteRow(_ note: NoteRowModel, fromPinnedSection: Bool = false) {
        focusedFolderId = nil
        isTreeFocused = false
        isTreeSelectionCleared = false
        selectedNoteInPinnedSection = fromPinnedSection
        keyResponderBridge.resignIfFocused()
        NSApp.keyWindow?.makeFirstResponder(nil)
        appState.selectedNoteId = note.id
        appState.selectedNoteIds = [note.id]
        appState.selectedDestination = .folder(note.folderId)
        if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
            appState.viewMode = .list
        }
    }

    private func createNote(inFolderId targetFolderId: UUID?) {
        if sidebarStore.explorerScope == .locked {
            appState.setExplorerScope(.tree)
        }
        if let created = appState.createNewNote(inFolder: targetFolderId, isQuickNote: false) {
            focusedFolderId = nil
            isTreeFocused = false
            isTreeSelectionCleared = false
            selectedNoteInPinnedSection = false
            keyResponderBridge.resignIfFocused()
            appState.selectedDestination = .folder(created.folderId)
            isFoldersSectionExpanded = true
            expandAncestorChain(for: created.folderId)
            Task { @MainActor in
                appState.editorCommandController.send(.focusEditor)
            }
        }
    }

    private func createNoteInActiveContext() {
        if sidebarStore.explorerScope == .quick || sidebarStore.selectedDestination == .quickNotes {
            if let created = appState.createNewNote(isQuickNote: true) {
                focusedFolderId = nil
                isTreeFocused = false
                isTreeSelectionCleared = false
                selectedNoteInPinnedSection = false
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

        let targetFolderId = resolveCreationTargetFolderId(snapshot: sidebarStore.snapshot)
        createNote(inFolderId: targetFolderId)
    }

    private func createFolderInActiveContext() {
        if sidebarStore.explorerScope != .tree {
            appState.setExplorerScope(.tree)
        }
        isFoldersSectionExpanded = true
        let parentId = resolveCreationTargetFolderId(snapshot: sidebarStore.snapshot)
        createAndBeginRenamingFolder(parentId: parentId)
    }

    private func createAndBeginRenamingFolder(parentId: UUID?) {
        if let created = appState.createFolder(name: "New Folder", parentId: parentId) {
            isFoldersSectionExpanded = true
            if let parentId {
                expandAncestorChain(for: parentId)
            }
            isTreeSelectionCleared = false
            appState.selectedDestination = .folder(created.id)
            focusedFolderId = created.id
            isTreeFocused = true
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

    private func handleDirectDragChanged(payload: ExplorerTreeDragPayload, location: CGPoint) {
        if activeDirectDrag == nil {
            NSCursor.closedHand.set()
        }
        activeDirectDrag = payload
        directDragLocation = location
        let target = resolveDirectDropTarget(at: location, for: payload)
        if activeDirectDropTarget != target {
            activeDirectDropTarget = target
        }
    }

    private func handleDirectDragEnded(payload: ExplorerTreeDragPayload, location: CGPoint) {
        let target = resolveDirectDropTarget(at: location, for: payload)
        activeDirectDrag = nil
        activeDirectDropTarget = nil
        NSCursor.arrow.set()

        guard let target else { return }
        let rootFolderId = sidebarStore.snapshot.defaultFolderId ?? appState.defaultFolderId

        switch (payload, target) {
        case (.note(let noteId, _, _), .noteInsertion(let targetNoteId, let targetFolderId, let edge)):
            let movingIds = resolvedMovingNoteIds(for: noteId)
            let currentOrder = (sidebarStore.snapshot.directNotesByFolder[targetFolderId] ?? []).map(\.id)
            let newOrder = ExplorerTreeDragEngine.reorderedNoteIds(
                currentOrder: currentOrder,
                movingIds: movingIds,
                targetNoteId: targetNoteId,
                edge: edge
            )
            let crossFolderMoving = Set(movingIds.filter { appState.notesById[$0]?.folderId != targetFolderId })
            guard !crossFolderMoving.isEmpty || newOrder != currentOrder else { return }
            appState.reorderNotes(
                inFolder: targetFolderId,
                orderedNoteIds: newOrder,
                movingNoteIds: crossFolderMoving
            )
            if targetFolderId != rootFolderId {
                expandedFolderIds.insert(targetFolderId)
            }

        case (.note(let noteId, _, let sourceFolderId), .folder(let targetFolderId)):
            guard sourceFolderId != targetFolderId else { return }
            let selectedIds = sidebarStore.selectedNoteIds
            if selectedIds.contains(noteId) && selectedIds.count > 1 {
                for multiId in selectedIds {
                    appState.moveNote(noteId: multiId, toFolder: targetFolderId)
                }
            } else {
                appState.moveNote(noteId: noteId, toFolder: targetFolderId)
            }
            expandedFolderIds.insert(targetFolderId)

        case (.note(let noteId, _, let sourceFolderId), .workspaceRoot):
            guard let rootFolderId, sourceFolderId != rootFolderId else { return }
            let selectedIds = sidebarStore.selectedNoteIds
            if selectedIds.contains(noteId) && selectedIds.count > 1 {
                for multiId in selectedIds {
                    if appState.notesById[multiId]?.folderId != rootFolderId {
                        appState.moveNote(noteId: multiId, toFolder: rootFolderId)
                    }
                }
            } else {
                appState.moveNote(noteId: noteId, toFolder: rootFolderId)
            }

        case (.folder(let draggedId, _, let sourceParentId), .folder(let targetFolderId)):
            guard draggedId != targetFolderId,
                  sourceParentId != targetFolderId,
                  !isFolder(targetFolderId, descendantOf: draggedId) else { return }
            appState.moveFolder(id: draggedId, newParentId: targetFolderId)
            expandedFolderIds.insert(targetFolderId)

        case (.folder(let draggedId, _, let sourceParentId), .workspaceRoot):
            guard sourceParentId != nil && sourceParentId != rootFolderId else { return }
            appState.moveFolder(id: draggedId, newParentId: nil)

        case (.folder, .noteInsertion):
            break
        }
    }

    private func resolvedMovingNoteIds(for primaryNoteId: UUID) -> [UUID] {
        let selectedIds = sidebarStore.selectedNoteIds
        guard selectedIds.contains(primaryNoteId) && selectedIds.count > 1 else {
            return [primaryNoteId]
        }
        // Preserve visual order of selected notes inside the tree
        var ordered: [UUID] = []
        let treeItems = buildFolderTreeFlatItems(snapshot: sidebarStore.snapshot)
        for item in treeItems {
            if case .note(let row, _, let isInPinned) = item, !isInPinned, selectedIds.contains(row.id) {
                ordered.append(row.id)
            }
        }
        for id in selectedIds where !ordered.contains(id) {
            ordered.append(id)
        }
        return ordered.isEmpty ? [primaryNoteId] : ordered
    }

    private func resolveDirectDropTarget(at location: CGPoint, for payload: ExplorerTreeDragPayload) -> ExplorerTreeDropTarget? {
        let snapshot = sidebarStore.snapshot
        let rootFolderId = snapshot.defaultFolderId ?? appState.defaultFolderId
        let orderedNoteIdsByFolder = snapshot.directNotesByFolder.mapValues { $0.map(\.id) }
        let validFolderIds = Set(snapshot.folderRowsById.keys)
        let activeFolderFrames = folderRowFrames.filter { validFolderIds.contains($0.key) }

        var validNoteIds = Set<UUID>()
        for ids in orderedNoteIdsByFolder.values {
            validNoteIds.formUnion(ids)
        }
        let activeNoteRows = noteRowFrames.values
            .filter { validNoteIds.contains($0.noteId) }
            .sorted { $0.frame.minY < $1.frame.minY }

        let movingIds: [UUID]?
        if case .note(let draggedId, _, _) = payload {
            movingIds = resolvedMovingNoteIds(for: draggedId)
        } else {
            movingIds = nil
        }

        return ExplorerTreeDragEngine.resolveDropTarget(
            at: location,
            payload: payload,
            treeBoundsSize: treeBoundsSize,
            rootFolderId: rootFolderId,
            folderRowFrames: activeFolderFrames,
            noteRows: activeNoteRows,
            filesHeaderFrame: filesHeaderFrame,
            emptyRootZoneFrame: emptyRootZoneFrame,
            orderedNoteIdsByFolder: orderedNoteIdsByFolder,
            movingNoteIds: movingIds,
            isDescendantFolder: { candidateId, ancestorId in
                isFolder(candidateId, descendantOf: ancestorId)
            }
        )
    }

    private func isFolder(_ candidateId: UUID, descendantOf ancestorId: UUID) -> Bool {
        let rows = sidebarStore.snapshot.folderRowsById
        var current = rows[candidateId]?.parentId
        var guardDepth = 0
        while let id = current, guardDepth < 32 {
            if id == ancestorId { return true }
            current = rows[id]?.parentId
            guardDepth += 1
        }
        return false
    }

    private func handleDropOnFoldersRoot(_ items: [String]) -> Bool {
        var handled = false
        let rootFolderId = sidebarStore.snapshot.defaultFolderId ?? appState.defaultFolderId

        for item in items {
            if item.hasPrefix("note:"),
               let noteId = UUID(uuidString: String(item.dropFirst("note:".count))),
               let rootFolderId {
                let selectedIds = sidebarStore.selectedNoteIds
                if selectedIds.contains(noteId) && selectedIds.count > 1 {
                    for multiId in selectedIds {
                        if appState.notesById[multiId]?.folderId != rootFolderId {
                            appState.moveNote(noteId: multiId, toFolder: rootFolderId)
                            handled = true
                        }
                    }
                } else if appState.notesById[noteId]?.folderId != rootFolderId {
                    appState.moveNote(noteId: noteId, toFolder: rootFolderId)
                    handled = true
                }
            } else if item.hasPrefix("folder:"),
                      let id = UUID(uuidString: String(item.dropFirst("folder:".count))) {
                let currentParent = sidebarStore.snapshot.folderRowsById[id]?.parentId
                if currentParent != nil {
                    appState.moveFolder(id: id, newParentId: nil)
                    handled = true
                }
            }
        }
        return handled
    }
}

// MARK: - 120Hz Direct In-Panel Frame PreferenceKeys

private struct ExplorerFolderFrameKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct ExplorerNoteFrameKey: PreferenceKey {
    static let defaultValue: [UUID: ExplorerNoteRowGeometry] = [:]
    static func reduce(value: inout [UUID: ExplorerNoteRowGeometry], nextValue: () -> [UUID: ExplorerNoteRowGeometry]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct ExplorerFilesHeaderFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }
}

private struct ExplorerEmptyRootZoneFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isEmpty { value = next }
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
    var uiZoomScale: CGFloat = 1.0
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 20.5 * min(1.3, uiZoomScale), weight: isActive ? .semibold : .medium))
                .foregroundStyle(
                    isDisabled
                        ? AppleNotesTheme.tertiaryText.opacity(0.45)
                        : (isActive ? accentColor : (isHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText))
                )
                .frame(width: 38, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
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
    static let baseLeading: CGFloat = 10
    static let indentStep: CGFloat = 16
    static let chevronWidth: CGFloat = 16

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
    let isRenaming: Bool
    let canMoveToTopLevel: Bool
    let isDirectDropTargeted: Bool
    let isBeingDragged: Bool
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
    let onDirectDragChanged: (CGPoint) -> Void
    let onDirectDragEnded: (CGPoint) -> Void

    @State private var isHovered: Bool = false
    @State private var isDropTargeted: Bool = false

    static func == (lhs: ExplorerFolderRowView, rhs: ExplorerFolderRowView) -> Bool {
        lhs.folder == rhs.folder
            && lhs.depth == rhs.depth
            && lhs.isExpanded == rhs.isExpanded
            && lhs.isSelected == rhs.isSelected
            && lhs.isRenaming == rhs.isRenaming
            && lhs.canMoveToTopLevel == rhs.canMoveToTopLevel
            && lhs.isDirectDropTargeted == rhs.isDirectDropTargeted
            && lhs.isBeingDragged == rhs.isBeingDragged
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    private var hasExpandableContent: Bool {
        folder.hasChildren || folder.noteCount > 0
    }

    private var folderIconColor: Color {
        Color.fromHex(folder.colorHex) ?? accentColor
    }

    private var effectiveDropTargeted: Bool {
        isDropTargeted || isDirectDropTargeted
    }

    private var rowBackgroundFill: Color {
        if effectiveDropTargeted {
            return accentColor.opacity(0.22)
        }
        if isSelected || isRenaming {
            return AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
        }
        if isHovered {
            return AppleNotesTheme.hoverSurface
        }
        return Color.clear
    }

    private var rowBorderStroke: Color {
        if effectiveDropTargeted {
            return accentColor
        }
        if isSelected && !isRenaming {
            return AppleNotesTheme.sidebarSelectedBorder(accent: accentColor)
        }
        return Color.clear
    }

    var body: some View {
        let chevronW = ExplorerTreeMetrics.chevronWidth * uiZoomScale
        let iconSize = 19 * uiZoomScale
        let iconBox = 25 * uiZoomScale

        HStack(spacing: 7 * min(1.3, uiZoomScale)) {
            // Instant disclosure chevron (plain indicator; whole row toggles expand/collapse like VS Code)
            if hasExpandableContent {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12.5 * uiZoomScale, weight: .bold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .frame(width: chevronW, height: 24 * uiZoomScale)
            } else {
                Spacer()
                    .frame(width: chevronW)
            }

            Image(systemName: folder.icon.isEmpty ? "folder" : folder.icon)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(folderIconColor)
                .frame(width: iconBox, height: iconBox)

            if isRenaming {
                ExplorerInlineRenameField(
                    initialText: folder.name,
                    fontSize: 17 * uiZoomScale,
                    onCommit: onCommitRename,
                    onCancel: onCancelRename
                )
                .frame(height: 26 * uiZoomScale)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(AppleNotesTheme.editorBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .stroke(accentColor, lineWidth: 1.25)
                )
            } else {
                Text(folder.name)
                    .font(.system(size: 17 * uiZoomScale, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if folder.noteCount > 0 {
                    Text("\(folder.noteCount)")
                        .font(.system(size: 14 * uiZoomScale, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? AppleNotesTheme.secondaryText : AppleNotesTheme.tertiaryText)
                        .padding(.leading, 2)
                }
            }
        }
        .padding(.leading, ExplorerTreeMetrics.baseLeading + CGFloat(depth) * ExplorerTreeMetrics.indentStep)
        .padding(.trailing, 12)
        .padding(.vertical, 10 * min(1.3, uiZoomScale))
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBackgroundFill)
                .padding(.vertical, 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(rowBorderStroke, lineWidth: effectiveDropTargeted ? 1.5 : 1.0)
                .padding(.vertical, 1)
        )
        .overlay(alignment: .leading) {
            TreeIndentGuidesOverlay(depth: depth)
        }
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isRenaming else { return }
            onSelect()
        }
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("explorerTreeSpace"))
                .onChanged { value in
                    guard !isRenaming else { return }
                    onDirectDragChanged(value.location)
                }
                .onEnded { value in
                    guard !isRenaming else { return }
                    onDirectDragEnded(value.location)
                }
        )
        .onHover { isHovered = $0 }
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

            if canMoveToTopLevel {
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
    let isTopLevel: Bool
    let isBeingDragged: Bool
    let dropInsertionEdge: ExplorerDropEdge?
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
    let onMoveToTopLevel: () -> Void
    let onHandleDropToTopLevel: (([String]) -> Bool)?
    let onDirectDragChanged: ((CGPoint) -> Void)?
    let onDirectDragEnded: ((CGPoint) -> Void)?
    let onCopyDeepLink: () -> Void
    let onExportMarkdown: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false
    @State private var isDropTargeted: Bool = false

    static func == (lhs: ExplorerInlineNoteRow, rhs: ExplorerInlineNoteRow) -> Bool {
        lhs.note == rhs.note
            && lhs.depth == rhs.depth
            && lhs.isSelected == rhs.isSelected
            && lhs.isInPinnedSection == rhs.isInPinnedSection
            && lhs.isTopLevel == rhs.isTopLevel
            && lhs.isBeingDragged == rhs.isBeingDragged
            && lhs.dropInsertionEdge == rhs.dropInsertionEdge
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

    private var noteLeadingPadding: CGFloat {
        if isInPinnedSection {
            return 12
        }
        // Align file icons cleanly with sibling folder icons (scaled chevronWidth + gap) at every depth & zoom
        return ExplorerTreeMetrics.baseLeading
            + CGFloat(depth) * ExplorerTreeMetrics.indentStep
            + ExplorerTreeMetrics.chevronWidth * uiZoomScale
            + 6.5 * min(1.3, uiZoomScale)
    }

    private var rowFill: Color {
        if isDropTargeted {
            return accentColor.opacity(0.20)
        }
        if isSelected {
            return AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
        }
        if isHovered {
            return AppleNotesTheme.hoverSurface
        }
        return Color.clear
    }

    private var rowStroke: Color {
        if isDropTargeted {
            return accentColor
        }
        if isSelected {
            return AppleNotesTheme.sidebarSelectedBorder(accent: accentColor)
        }
        return Color.clear
    }

    var body: some View {
        HStack(spacing: 10 * min(1.3, uiZoomScale)) {
            Image(systemName: leadingIconName)
                .font(.system(size: 18.5 * uiZoomScale, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(leadingIconColor)
                .frame(width: 24 * uiZoomScale, height: 24 * uiZoomScale)

            Text(note.title.isEmpty ? "New Note" : note.title)
                .font(.system(size: 17 * uiZoomScale, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            if !isInPinnedSection && note.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 13.5 * uiZoomScale, weight: .medium))
                    .foregroundStyle(accentColor.opacity(0.85))
            }
        }
        .padding(.leading, noteLeadingPadding)
        .padding(.trailing, 12)
        .padding(.vertical, 10 * min(1.3, uiZoomScale))
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(rowFill)
                .padding(.vertical, 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .stroke(rowStroke, lineWidth: isDropTargeted ? 1.5 : 1.0)
                .padding(.vertical, 1)
        )
        .overlay(alignment: .leading) {
            TreeIndentGuidesOverlay(depth: depth)
        }
        .overlay(alignment: dropInsertionEdge == .top ? .top : .bottom) {
            if dropInsertionEdge != nil {
                HStack(spacing: 0) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 7, height: 7)
                    Rectangle()
                        .fill(accentColor)
                        .frame(height: 2.2)
                }
                .padding(.leading, max(8, noteLeadingPadding - 4))
                .padding(.trailing, 8)
                .offset(y: dropInsertionEdge == .top ? -1.5 : 1.5)
                .allowsHitTesting(false)
            }
        }
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("explorerTreeSpace"))
                .onChanged { value in
                    onDirectDragChanged?(value.location)
                }
                .onEnded { value in
                    onDirectDragEnded?(value.location)
                }
        )
        .onHover { isHovered = $0 }
        .dropDestination(for: String.self) { items, _ in
            onHandleDropToTopLevel?(items) ?? false
        } isTargeted: { targeted in
            isDropTargeted = (onHandleDropToTopLevel != nil) && targeted
        }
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

            if !isTopLevel {
                Button(action: onMoveToTopLevel) {
                    Label("Move Out of Folder", systemImage: "arrow.up.to.line")
                }
            }

            Menu {
                Button(action: onMoveToTopLevel) {
                    Label("Top Level (No Folder)", systemImage: "arrow.up.to.line")
                }
                .disabled(isTopLevel)

                let targetFolders = availableMoveFolders()
                if !targetFolders.isEmpty {
                    Divider()
                    ForEach(targetFolders) { targetFolder in
                        Button {
                            onMoveToFolder(targetFolder.id)
                        } label: {
                            Label(targetFolder.name, systemImage: targetFolder.icon.isEmpty ? "folder" : targetFolder.icon)
                        }
                        .disabled(targetFolder.id == note.folderId)
                    }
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

internal enum ExplorerKeyAction {
    case beginRename
    case toggleExpand
    case collapseOrSelectParent
    case expandFocused
    case selectPreviousFolder
    case selectNextFolder
    case deleteFocused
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

internal final class ExplorerKeyResponderView: NSView {
    var canHandleExplorerKeys: (() -> Bool)?
    var onKeyAction: ((ExplorerKeyAction) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?

    /// Invoked when the user presses ⌘⌫ while the Explorer folder tree has first-responder focus.
    @discardableResult
    func triggerCommandDelete() -> Bool {
        guard canHandleExplorerKeys?() == true else { return false }
        onKeyAction?(.deleteFocused)
        return true
    }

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
        if activeModifiers == .command && (event.keyCode == 51 || event.keyCode == 117) {
            guard !event.isARepeat else { return }
            onKeyAction?(.deleteFocused)
            return
        }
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
    var fontSize: CGFloat = 17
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
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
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
        nsView.font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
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
