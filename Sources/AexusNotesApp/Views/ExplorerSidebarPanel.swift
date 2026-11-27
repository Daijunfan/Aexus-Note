import SwiftUI
import AppKit
import AexusCore
import AexusWorkspace

/// High-performance VS Code-inspired Explorer sidebar panel styled in luminous macOS Light Paper.
/// Subscribes strictly to `SidebarStore` and `WorkspaceStore`, unifying Files, Databases, and Custom Categories into a single
/// virtualized `LazyVStack` of pure `Equatable` leaf rows with 0ms tap response and zero hover thrash.
public struct ExplorerSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var workspaceStore: WorkspaceStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    @AppStorage("aexus.explorer.categoriesExpanded") private var isCategoriesSectionExpanded: Bool = true
    @State private var expandedFolderIds: Set<UUID> = []
    @State private var hasPerformedInitialExpand: Bool = false
    @State private var isPinnedSectionExpanded: Bool = true
    @State private var isFoldersSectionExpanded: Bool = true

    // Databases & Task Categories rename/delete state + section hover states
    @State private var renameDatabaseTarget: WorkspaceDatabase? = nil
    @State private var renameDatabaseDraft: String = ""
    @State private var databasePendingDelete: WorkspaceDatabase? = nil
    @State private var isCategoriesHeaderHovered: Bool = false
    @State private var expandedCategoryIds: Set<UUID> = []
    @State private var isCreateCategoryPopoverPresented: Bool = false
    @State private var editingCategory: TaskCategory? = nil
    @State private var categoryPendingDelete: TaskCategory? = nil
    @State private var isPinnedHeaderHovered: Bool = false
    @State private var isFilesHeaderHovered: Bool = false
    @State private var isExplorerMoreHovered: Bool = false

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
        self._workspaceStore = ObservedObject(wrappedValue: appState.workspaceStore)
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
        .popover(item: $editingCategory, arrowEdge: .trailing) { category in
            ExplorerTaskCategoryEditorPopover(
                existing: category,
                onSave: { name, icon, colorHex in
                    var updated = category
                    updated.name = name
                    updated.icon = icon
                    updated.colorHex = colorHex
                    updated.updatedAt = Date()
                    appState.updateTaskCategory(updated)
                    editingCategory = nil
                },
                onCancel: {
                    editingCategory = nil
                }
            )
        }
        .alert(
            "Delete Category \"\(categoryPendingDelete?.name ?? "Category")\"?",
            isPresented: Binding(
                get: { categoryPendingDelete != nil },
                set: { if !$0 { categoryPendingDelete = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                categoryPendingDelete = nil
            }
            Button("Delete", role: .destructive) {
                if let cat = categoryPendingDelete {
                    appState.deleteTaskCategory(id: cat.id)
                }
                categoryPendingDelete = nil
            }
        } message: {
            Text("Tasks using this category will stay in their notes with no category assigned.")
        }
        .sheet(item: $renameDatabaseTarget) { target in
            ExplorerRenameDatabaseSheet(
                currentTitle: target.title,
                draft: $renameDatabaseDraft,
                accentColor: WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme),
                onSave: { newTitle in
                    var updated = target
                    updated.title = newTitle
                    workspaceStore.updateDatabase(updated)
                    renameDatabaseTarget = nil
                },
                onCancel: {
                    renameDatabaseTarget = nil
                }
            )
        }
        .alert(
            "Delete \"\(databasePendingDelete?.title ?? "Database")\"?",
            isPresented: Binding(
                get: { databasePendingDelete != nil },
                set: { if !$0 { databasePendingDelete = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) {
                databasePendingDelete = nil
            }
            Button("Delete", role: .destructive) {
                if let db = databasePendingDelete {
                    workspaceStore.deleteDatabase(id: db.id)
                    appState.showToast("Deleted \"\(db.title)\"", icon: "trash")
                }
                databasePendingDelete = nil
            }
        } message: {
            Text("All tasks, cards, and properties inside this database will be permanently deleted.")
        }
        .onAppear {
            performInitialExpandIfNeeded()
            if case .taskCategory(let catId) = sidebarStore.selectedDestination {
                expandedCategoryIds.insert(catId)
            }
        }
        .onChange(of: sidebarStore.selectedDestination) { _, nextDestination in
            if case .taskCategory(let catId) = nextDestination {
                expandedCategoryIds.insert(catId)
            }
        }
        .onDisappear {
            activeDirectDrag = nil
            activeDirectDropTarget = nil
            WorkspaceCursorTrackingView.pruneStaleHoverOwnersAndSyncCursor()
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
    /// Returns `nil` whenever `centerMode == .databaseStudio` so Smart Lists and Folders never co-highlight.
    private var activeTreeSelectedFolderId: UUID? {
        guard sidebarStore.centerMode != .databaseStudio else {
            return nil
        }
        if let renamingFolderId {
            return renamingFolderId
        }
        return focusedFolderId
    }

    /// Active note selected in the Explorer tree. Only non-nil when Studio is inactive, no folder is selected, and selection wasn't cleared.
    private var activeTreeSelectedNoteId: UUID? {
        guard sidebarStore.centerMode != .databaseStudio,
              activeTreeSelectedFolderId == nil,
              !isTreeSelectionCleared else {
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

            WorkspacePopoverDropdown(
                arrowEdge: .bottom,
                minMenuWidth: 215
            ) { isOpen in
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 20.5 * min(1.3, z), weight: isOpen ? .semibold : .medium))
                    .foregroundStyle(
                        isOpen
                            ? accentColor
                            : (isExplorerMoreHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    )
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .fill(
                                isOpen
                                    ? AppleNotesTheme.railActivePillFill(accent: accentColor)
                                    : (isExplorerMoreHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                            )
                    )
                    .animation(.easeOut(duration: 0.14), value: isExplorerMoreHovered)
                    .animation(.easeOut(duration: 0.14), value: isOpen)
                    .contentShape(Rectangle())
                    .onHover { isExplorerMoreHovered = $0 }
            } content: { dismiss in
                WorkspaceDropdownSectionHeader("View")

                ForEach(ExplorerScope.allCases) { scope in
                    let badge = scopeBadgeCount(for: scope, snapshot: snapshot)
                    WorkspaceDropdownRow(
                        title: scope.title,
                        systemImage: scopeIconName(for: scope),
                        trailingBadge: badge.map(String.init),
                        isSelected: sidebarStore.explorerScope == scope,
                        accentColor: accentColor
                    ) {
                        dismiss()
                        appState.setExplorerScope(scope)
                    }
                }

                WorkspaceDropdownDivider()

                WorkspaceDropdownRow(
                    title: "New Top-Level Folder",
                    systemImage: "folder.badge.plus",
                    accentColor: accentColor
                ) {
                    dismiss()
                    if sidebarStore.explorerScope != .tree {
                        appState.setExplorerScope(.tree)
                    }
                    isFoldersSectionExpanded = true
                    createAndBeginRenamingFolder(parentId: nil)
                }

                if isTreeScope && !expandedFolderIds.isEmpty {
                    WorkspaceDropdownRow(
                        title: "Collapse All Folders",
                        systemImage: "rectangle.compress.vertical",
                        accentColor: accentColor
                    ) {
                        dismiss()
                        expandedFolderIds.removeAll()
                    }
                }
            }
            .help("Explorer View & Filter Options")
            .accessibilityLabel("Explorer View & Filter Options")
        }
        .padding(.horizontal, 16)
        .frame(height: round(WorkspaceDesignTokens.headerHeight * min(1.25, z)))
    }

    private func scopeIconName(for scope: ExplorerScope) -> String {
        switch scope {
        case .tree:
            return "list.bullet.indent"
        case .all:
            return "tray.full"
        case .quick:
            return "bolt"
        case .locked:
            return "lock"
        }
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
            .workspacePointingHand()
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
        let accessibleAccent = sidebarStore.accessibleAccentColor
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
                                        .workspacePointingHand()

                                        Button("New Folder") {
                                            createAndBeginRenamingFolder(parentId: nil)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.regular)
                                        .workspacePointingHand()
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

                        HairlineDivider(axis: .horizontal)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 8)

                        categoriesSection(
                            snapshot: snapshot,
                            accentColor: accentColor,
                            accessibleAccent: accessibleAccent,
                            accentHex: accentHex,
                            z: sidebarStore.uiZoomScale
                        )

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
        .onContinuousHover { phase in
            if case .active = phase, activeDirectDrag != nil, NSEvent.pressedMouseButtons == 0 {
                cancelActiveDirectDragIfNeeded()
            }
        }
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
                onCompileDrawioDiagram: {
                    appState.drawioStore.bootstrapIfNeeded()
                    _ = appState.drawioStore.compileFolderSubgraphToDiagram(
                        folderId: folder.id,
                        isDark: appState.preferredColorScheme == .dark
                    )
                },
                onInsertIntoDrawioCanvas: {
                    appState.openDrawioStudio()
                    appState.drawioStore.insertFolderSubgraphOntoActiveCanvas(folderId: folder.id)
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
                taskSummary: sidebarStore.snapshot.taskStatsByNoteId[note.id],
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
                onCompileDrawioDiagram: {
                    if let resolved = appState.note(for: note.id) {
                        appState.drawioStore.bootstrapIfNeeded()
                        _ = appState.drawioStore.compileNoteToDiagram(
                            note: resolved,
                            isDark: appState.preferredColorScheme == .dark
                        )
                    }
                },
                onInsertIntoDrawioCanvas: {
                    appState.openDrawioStudio(spotlightNoteId: note.id)
                    appState.drawioStore.insertNoteOntoActiveCanvas(noteId: note.id)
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

        case .database(let db, let depth):
            let isStudioActive = (sidebarStore.centerMode == .databaseStudio)
            let isDbSelected = isStudioActive && workspaceStore.selectedDatabase?.id == db.id
            let openCount = workspaceStore.allItems.reduce(into: 0) { count, item in
                if item.databaseId == db.id && !item.isCompleted { count += 1 }
            }
            ExplorerTreeDatabaseRow(
                id: db.id,
                title: db.title,
                icon: db.icon,
                colorHex: db.colorHex,
                depth: depth,
                openCount: openCount,
                isSelected: isDbSelected,
                accentColor: accentColor,
                accessibleAccent: sidebarStore.accessibleAccentColor,
                accentHex: accentHex,
                uiZoomScale: sidebarStore.uiZoomScale,
                onSelect: {
                    clearTreeSelection()
                    appState.openWorkspaceStudio(databaseId: db.id)
                }
            )
            .equatable()
            .contextMenu {
                Button {
                    clearTreeSelection()
                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .list)
                } label: {
                    Label("Open as List", systemImage: DatabaseViewType.list.iconName)
                }

                Button {
                    clearTreeSelection()
                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .board)
                } label: {
                    Label("Open as Board", systemImage: DatabaseViewType.board.iconName)
                }

                Button {
                    clearTreeSelection()
                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .table)
                } label: {
                    Label("Open as Table", systemImage: DatabaseViewType.table.iconName)
                }

                Button {
                    clearTreeSelection()
                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .calendar)
                } label: {
                    Label("Open as Calendar", systemImage: DatabaseViewType.calendar.iconName)
                }

                Button {
                    clearTreeSelection()
                    appState.openWorkspaceStudio(databaseId: db.id, viewType: .gallery)
                } label: {
                    Label("Open as Gallery", systemImage: DatabaseViewType.gallery.iconName)
                }

                Divider()

                Menu {
                    Button {
                        appState.moveDatabase(db.id, toFolder: nil)
                    } label: {
                        Label("Top Level (Files Root)", systemImage: "arrow.up.to.line")
                    }
                    .disabled(db.folderId == nil)

                    let targetFolders = sidebarStore.snapshot.folders.filter { $0.id != defaultId }
                    if !targetFolders.isEmpty {
                        Divider()
                        ForEach(targetFolders) { folder in
                            Button {
                                appState.moveDatabase(db.id, toFolder: folder.id)
                            } label: {
                                Label(folder.name, systemImage: folder.icon)
                            }
                            .disabled(db.folderId == folder.id)
                        }
                    }
                } label: {
                    Label("Move to Folder", systemImage: "folder")
                }

                Button {
                    renameDatabaseDraft = db.title
                    renameDatabaseTarget = db
                } label: {
                    Label("Rename…", systemImage: "pencil")
                }

                Divider()

                Button(role: .destructive) {
                    databasePendingDelete = db
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            .id(item.id)
        }
    }

    // MARK: - Section Headers & Custom Task CATEGORIES Section

    @ViewBuilder
    private func categoriesSection(
        snapshot: SidebarSnapshot,
        accentColor: Color,
        accessibleAccent: Color,
        accentHex: String,
        z: CGFloat
    ) -> some View {
        let categories = snapshot.taskCategories
        let selectedCategoryId: UUID? = {
            if sidebarStore.centerMode == .noteEditor,
               case .taskCategory(let id) = sidebarStore.selectedDestination {
                return id
            }
            return nil
        }()

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        isCategoriesSectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11 * z, weight: .bold))
                            .rotationEffect(.degrees(isCategoriesSectionExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .frame(width: round(12 * z))

                        Text("CATEGORIES")
                            .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                            .tracking(0.6)
                            .foregroundStyle(isCategoriesHeaderHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isCategoriesHeaderHovered = hovering
                    }
                }

                Spacer(minLength: 4)

                Button {
                    isCreateCategoryPopoverPresented = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12 * min(1.2, z), weight: .semibold))
                        .foregroundStyle(isCreateCategoryPopoverPresented ? accentColor : AppleNotesTheme.secondaryText)
                        .frame(width: round(24 * min(1.2, z)), height: round(24 * min(1.2, z)))
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isCreateCategoryPopoverPresented ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help("New Task Category")
                .accessibilityLabel("New Task Category")
                .popover(isPresented: $isCreateCategoryPopoverPresented, arrowEdge: .trailing) {
                    ExplorerTaskCategoryEditorPopover(
                        existing: nil,
                        onSave: { name, icon, colorHex in
                            _ = appState.createTaskCategory(name: name, icon: icon, colorHex: colorHex)
                            isCreateCategoryPopoverPresented = false
                        },
                        onCancel: {
                            isCreateCategoryPopoverPresented = false
                        }
                    )
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: round(28 * min(1.2, z)))

            if isCategoriesSectionExpanded {
                if categories.isEmpty {
                    Button {
                        isCreateCategoryPopoverPresented = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 12 * z))
                            Text("Add Category")
                                .font(.system(size: 12.5 * z, weight: .medium))
                        }
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                } else {
                    ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                        let incompleteCount = snapshot.incompleteTaskCountByCategoryId[category.id, default: 0]
                        let isExpanded = expandedCategoryIds.contains(category.id)
                        let catTasks = sortedTasks(forCategory: category.id)

                        VStack(alignment: .leading, spacing: 2) {
                            ExplorerTaskCategoryRow(
                                category: category,
                                incompleteCount: incompleteCount,
                                isSelected: selectedCategoryId == category.id,
                                isExpanded: isExpanded,
                                accentColor: accentColor,
                                accessibleAccent: accessibleAccent,
                                accentHex: accentHex,
                                uiZoomScale: z,
                                onSelect: {
                                    clearTreeSelection()
                                    withAnimation(.snappy(duration: 0.2)) {
                                        if expandedCategoryIds.contains(category.id) {
                                            expandedCategoryIds.remove(category.id)
                                        } else {
                                            expandedCategoryIds.insert(category.id)
                                        }
                                    }
                                    appState.selectTaskCategory(category.id)
                                }
                            )
                            .equatable()
                            .contextMenu {
                                Button {
                                    editingCategory = category
                                } label: {
                                    Label("Rename / Edit Icon & Color…", systemImage: "pencil")
                                }

                                if index > 0 {
                                    Button {
                                        var ids = categories.map(\.id)
                                        ids.swapAt(index, index - 1)
                                        appState.reorderTaskCategories(ids)
                                    } label: {
                                        Label("Move Up", systemImage: "arrow.up")
                                    }
                                }

                                if index < categories.count - 1 {
                                    Button {
                                        var ids = categories.map(\.id)
                                        ids.swapAt(index, index + 1)
                                        appState.reorderTaskCategories(ids)
                                    } label: {
                                        Label("Move Down", systemImage: "arrow.down")
                                    }
                                }

                                Divider()

                                Button(role: .destructive) {
                                    categoryPendingDelete = category
                                } label: {
                                    Label("Delete Category", systemImage: "trash")
                                }
                            }

                            if isExpanded {
                                if catTasks.isEmpty {
                                    Text("No tasks yet")
                                        .font(.system(size: 11.5 * z))
                                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                                        .padding(.leading, 30)
                                        .padding(.vertical, 4)
                                } else {
                                    VStack(alignment: .leading, spacing: 1.5) {
                                        ForEach(catTasks) { task in
                                            ExplorerInlineCategoryTaskRow(
                                                task: task,
                                                categoryColorHex: category.colorHex,
                                                uiZoomScale: z,
                                                onToggle: {
                                                    appState.toggleIndexedTask(task)
                                                },
                                                onOpen: {
                                                    clearTreeSelection()
                                                    appState.openTaskInNote(task)
                                                }
                                            )
                                            .equatable()
                                        }
                                    }
                                    .padding(.leading, 18)
                                    .padding(.trailing, 4)
                                    .padding(.bottom, 4)
                                }
                            }
                        }
                    }
                    .onMove { source, destination in
                        var ids = categories.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        appState.reorderTaskCategories(ids)
                    }
                }
            }
        }
    }

    private func sortedTasks(forCategory categoryId: UUID) -> [IndexedNoteTask] {
        appState.indexedTasks
            .filter { $0.categoryId == categoryId }
            .sorted { lhs, rhs in
                if lhs.isChecked != rhs.isChecked { return !lhs.isChecked && rhs.isChecked }
                if let ld = lhs.dueDate, let rd = rhs.dueDate, ld != rd { return ld < rd }
                if (lhs.dueDate != nil) != (rhs.dueDate != nil) { return lhs.dueDate != nil }
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                return lhs.sortOrder < rhs.sortOrder
            }
    }

    private func createAndOpenWorkspaceDatabase(
        baseTitle: String,
        icon: String,
        colorHex: String,
        defaultView: DatabaseViewType
    ) {
        let existingTitles = Set(workspaceStore.databases.map { $0.title.lowercased() })
        var candidate = baseTitle
        var suffix = 2
        while existingTitles.contains(candidate.lowercased()) {
            candidate = "\(baseTitle) \(suffix)"
            suffix += 1
        }
        if let created = workspaceStore.createDatabase(
            title: candidate,
            icon: icon,
            colorHex: colorHex,
            defaultView: defaultView
        ) {
            clearTreeSelection()
            appState.openWorkspaceStudio(databaseId: created.id, viewType: defaultView)
            appState.showToast("Created \"\(created.title)\"", icon: icon)
        }
    }

    private func pinnedSectionHeader(count: Int, accentColor: Color) -> some View {
        let z = sidebarStore.uiZoomScale
        return HStack(spacing: 6) {
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    isPinnedSectionExpanded.toggle()
                }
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
                        .foregroundStyle(isPinnedHeaderHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isPinnedHeaderHovered = hovering
                }
            }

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
                withAnimation(.snappy(duration: 0.22)) {
                    isFoldersSectionExpanded.toggle()
                }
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
                        .foregroundStyle(isFilesHeaderHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isFilesHeaderHovered = hovering
                }
            }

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
        // top-level user folders (including any legacy children of defaultId), loose standalone notes,
        // and root-level WorkspaceDatabases live side-by-side at depth 0!
        var topLevelFolders: [FolderRowModel] = (snapshot.childFoldersByParent[nil] ?? [])
            .filter { !$0.isDefault && $0.id != defaultId }
        if let defaultId, let legacyChildren = snapshot.childFoldersByParent[defaultId] {
            topLevelFolders.append(contentsOf: legacyChildren)
        }
        let looseTopLevelNotes: [NoteRowModel] = defaultId.flatMap { snapshot.directNotesByFolder[$0] } ?? []

        var databasesByFolder: [UUID: [WorkspaceDatabase]] = [:]
        var rootDatabases: [WorkspaceDatabase] = []
        for db in workspaceStore.databases {
            if let fid = db.folderId, fid != defaultId, snapshot.folderRowsById[fid] != nil {
                databasesByFolder[fid, default: []].append(db)
            } else {
                rootDatabases.append(db)
            }
        }

        guard !topLevelFolders.isEmpty || !looseTopLevelNotes.isEmpty || !rootDatabases.isEmpty else { return [] }

        var items: [ExplorerFlatItem] = []
        items.reserveCapacity(snapshot.folders.count + snapshot.totalActiveNotesCount + workspaceStore.databases.count)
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
            if let folderDatabases = databasesByFolder[folder.id] {
                for db in folderDatabases {
                    items.append(.database(db, depth: depth + 1))
                }
            }
        }

        for rootFolder in topLevelFolders {
            appendBranch(rootFolder, depth: 0)
        }
        for looseNote in looseTopLevelNotes {
            items.append(.note(looseNote, depth: 0, isInPinned: false))
        }
        for rootDb in rootDatabases {
            items.append(.database(rootDb, depth: 0))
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
        if sidebarStore.centerMode != .noteEditor {
            sidebarStore.centerMode = .noteEditor
        }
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
        if sidebarStore.centerMode != .noteEditor {
            sidebarStore.centerMode = .noteEditor
        }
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
        if sidebarStore.centerMode != .noteEditor {
            sidebarStore.centerMode = .noteEditor
        }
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
        if sidebarStore.centerMode != .noteEditor {
            sidebarStore.centerMode = .noteEditor
        }
        if sidebarStore.explorerScope != .tree {
            appState.setExplorerScope(.tree)
        }
        isFoldersSectionExpanded = true
        let parentId = resolveCreationTargetFolderId(snapshot: sidebarStore.snapshot)
        createAndBeginRenamingFolder(parentId: parentId)
    }

    private func createAndBeginRenamingFolder(parentId: UUID?) {
        if sidebarStore.centerMode != .noteEditor {
            sidebarStore.centerMode = .noteEditor
        }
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
                      draggedFolderId != folderId,
                      !isFolder(folderId, descendantOf: draggedFolderId) {
                appState.moveFolder(id: draggedFolderId, newParentId: folderId)
                expandedFolderIds.insert(folderId)
                handled = true
            }
        }
        return handled
    }

    private func cancelActiveDirectDragIfNeeded() {
        let hadActiveDrag = (activeDirectDrag != nil || activeDirectDropTarget != nil)
        activeDirectDrag = nil
        activeDirectDropTarget = nil
        if hadActiveDrag {
            WorkspaceCursorTrackingView.pruneStaleHoverOwnersAndSyncCursor()
        }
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
        WorkspaceCursorTrackingView.pruneStaleHoverOwnersAndSyncCursor()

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
        if filesHeaderFrame != .zero && location.y < filesHeaderFrame.minY - 4 {
            return nil
        }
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
    case database(WorkspaceDatabase, depth: Int)

    var id: String {
        switch self {
        case .folder(let folder, _, _):
            return "folder-\(folder.id.uuidString)"
        case .note(let note, _, let isInPinned):
            return isInPinned ? "pinned-note-\(note.id.uuidString)" : "tree-note-\(note.id.uuidString)"
        case .database(let db, _):
            return "database-\(db.id.uuidString)"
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
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .workspacePointingHand(!isDisabled)
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

// MARK: - Explorer Database Tree Row & Custom Task Category Rows

private struct ExplorerTreeDatabaseRow: View, Equatable {
    let id: UUID
    let title: String
    let icon: String
    let colorHex: String
    let depth: Int
    let openCount: Int
    let isSelected: Bool
    let accentColor: Color
    let accessibleAccent: Color
    let accentHex: String
    let uiZoomScale: CGFloat
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    static func == (lhs: ExplorerTreeDatabaseRow, rhs: ExplorerTreeDatabaseRow) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.icon == rhs.icon
            && lhs.colorHex == rhs.colorHex
            && lhs.depth == rhs.depth
            && lhs.openCount == rhs.openCount
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    private var rowLeadingPadding: CGFloat {
        ExplorerTreeMetrics.baseLeading
            + CGFloat(depth) * ExplorerTreeMetrics.indentStep
            + ExplorerTreeMetrics.chevronWidth * uiZoomScale
            + 6 * min(1.25, uiZoomScale)
    }

    var body: some View {
        let iconColor: Color = colorHex.uppercased() == "#007AFF"
            ? WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
            : Color(hex: colorHex)
        let z = uiZoomScale

        HStack(spacing: 7 * min(1.25, z)) {
            Image(systemName: icon.isEmpty ? "tablecells" : icon)
                .font(.system(size: 14 * z, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? accentColor : iconColor)
                .frame(width: 20 * z, height: 20 * z)

            Text(title)
                .font(.system(size: 14 * z, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? accessibleAccent : AppleNotesTheme.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            if openCount > 0 {
                Text("\(openCount)")
                    .font(.system(size: 11.5 * z, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? accessibleAccent : AppleNotesTheme.secondaryText)
            }
        }
        .padding(.leading, rowLeadingPadding)
        .padding(.trailing, 10)
        .padding(.vertical, 6.5 * min(1.25, z))
        .background(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(
                    isSelected
                        ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                        : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                )
                .padding(.vertical, 0.5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .stroke(
                    isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : Color.clear,
                    lineWidth: 0.9
                )
                .padding(.vertical, 0.5)
        )
        .overlay(alignment: .leading) {
            TreeIndentGuidesOverlay(depth: depth)
        }
        .contentShape(Rectangle())
        .workspacePointingHand()
        .onTapGesture { onSelect() }
        .onHover { isHovered = $0 }
    }
}

private struct ExplorerTaskCategoryRow: View, Equatable {
    let category: TaskCategory
    let incompleteCount: Int
    let isSelected: Bool
    let isExpanded: Bool
    let accentColor: Color
    let accessibleAccent: Color
    let accentHex: String
    let uiZoomScale: CGFloat
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    static func == (lhs: ExplorerTaskCategoryRow, rhs: ExplorerTaskCategoryRow) -> Bool {
        lhs.category == rhs.category
            && lhs.incompleteCount == rhs.incompleteCount
            && lhs.isSelected == rhs.isSelected
            && lhs.isExpanded == rhs.isExpanded
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    var body: some View {
        let catColor = Color(hex: category.colorHex)
        let z = uiZoomScale
        let clampedZ = min(1.2, z)

        Button(action: onSelect) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5 * z, weight: .bold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .frame(width: round(11 * clampedZ))

                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(catColor.opacity(isSelected ? 0.24 : 0.14))
                        .frame(width: round(22 * clampedZ), height: round(22 * clampedZ))
                    Image(systemName: category.icon.isEmpty ? "folder.badge.gearshape" : category.icon)
                        .font(.system(size: 11 * clampedZ, weight: .semibold))
                        .foregroundStyle(catColor)
                }

                Text(category.name)
                    .font(.system(size: 13.5 * z, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accessibleAccent : AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if incompleteCount > 0 {
                    Text("\(incompleteCount)")
                        .font(.system(size: 12 * z, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? accessibleAccent : AppleNotesTheme.secondaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            isSelected
                                ? accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12)
                                : WorkspaceDesignTokens.subtleFill(colorScheme),
                            in: Capsule(style: .continuous)
                        )
                }
            }
            .padding(.horizontal, 8)
            .frame(height: round(30 * clampedZ))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(
                        isSelected
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .stroke(
                        isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : Color.clear,
                        lineWidth: 0.9
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { isHovered = $0 }
    }
}

private struct ExplorerInlineCategoryTaskRow: View, Equatable {
    let task: IndexedNoteTask
    let categoryColorHex: String
    let uiZoomScale: CGFloat
    let onToggle: () -> Void
    let onOpen: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    static func == (lhs: ExplorerInlineCategoryTaskRow, rhs: ExplorerInlineCategoryTaskRow) -> Bool {
        lhs.task == rhs.task
            && lhs.categoryColorHex == rhs.categoryColorHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private func formattedDue(_ date: Date, hasTime: Bool) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return hasTime ? "Today \(Self.timeFormatter.string(from: date))" : "Today"
        }
        if cal.isDateInTomorrow(date) {
            return "Tomorrow"
        }
        return Self.shortDateFormatter.string(from: date)
    }

    var body: some View {
        let catColor = Color(hex: categoryColorHex)
        let z = uiZoomScale
        let now = Date()
        let startOfToday = Calendar.current.startOfDay(for: now)
        let isOverdue: Bool = {
            guard !task.isChecked, let due = task.dueDate else { return false }
            return task.hasTime ? (due < now) : (due < startOfToday)
        }()

        HStack(alignment: .top, spacing: 6) {
            Button(action: onToggle) {
                Image(systemName: task.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13 * z, weight: .medium))
                    .foregroundStyle(
                        task.isChecked
                            ? catColor
                            : (task.priority != .none ? Color(hex: task.priority.colorHex) : catColor.opacity(0.75))
                    )
                    .padding(.top, 1.5)
            }
            .buttonStyle(.plain)
            .workspacePointingHand()

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 4) {
                        Text(task.title.isEmpty ? "Untitled Task" : task.title)
                            .font(.system(size: 12.5 * z, weight: .regular))
                            .foregroundStyle(task.isChecked ? AppleNotesTheme.tertiaryText : AppleNotesTheme.primaryText)
                            .strikethrough(task.isChecked)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let badge = task.priority.badgeSymbol {
                            Text(badge)
                                .font(.system(size: 10.5 * z, weight: .bold))
                                .foregroundStyle(Color(hex: task.priority.colorHex))
                        }

                        if task.isFlagged {
                            Image(systemName: "flag.fill")
                                .font(.system(size: 9.5 * z))
                                .foregroundStyle(.orange)
                        }
                    }

                    HStack(spacing: 5) {
                        Text(task.noteTitle.isEmpty ? "New Note" : task.noteTitle)
                            .font(.system(size: 10.5 * z))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .lineLimit(1)

                        if let due = task.dueDate {
                            Text(formattedDue(due, hasTime: task.hasTime))
                                .font(.system(size: 10.5 * z, weight: .medium))
                                .foregroundStyle(
                                    isOverdue
                                        ? WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
                                        : AppleNotesTheme.secondaryText
                                )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
        )
        .onHover { isHovered = $0 }
    }
}

private struct ExplorerTaskCategoryEditorPopover: View {
    let existing: TaskCategory?
    let onSave: (_ name: String, _ icon: String, _ colorHex: String) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var icon: String
    @State private var colorHex: String

    private static let symbolChoices: [String] = [
        "folder.badge.gearshape",
        "sparkles",
        "hammer.fill",
        "bolt.shield.fill",
        "star.fill",
        "flag.fill",
        "briefcase.fill",
        "lightbulb.fill",
        "wrench.and.screwdriver.fill",
        "cpu",
        "globe",
        "bookmark.fill",
        "flame.fill",
        "leaf.fill",
        "person.2.fill",
        "checkmark.seal.fill"
    ]

    init(
        existing: TaskCategory?,
        onSave: @escaping (_ name: String, _ icon: String, _ colorHex: String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existing = existing
        self.onSave = onSave
        self.onCancel = onCancel
        self._name = State(initialValue: existing?.name ?? "")
        self._icon = State(initialValue: existing?.icon ?? "folder.badge.gearshape")
        self._colorHex = State(initialValue: existing?.colorHex ?? "#007AFF")
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "New Category" : "Edit Category")
                .font(.system(size: 13.5, weight: .semibold))

            TextField("Category name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    if canSave {
                        onSave(name.trimmingCharacters(in: .whitespacesAndNewlines), icon, colorHex)
                    }
                }

            VStack(alignment: .leading, spacing: 6) {
                Text("Color")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(AppleNotesTheme.folderColorSwatches, id: \.hex) { swatch in
                        Button {
                            colorHex = swatch.hex
                        } label: {
                            Circle()
                                .fill(Color(hex: swatch.hex))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary.opacity(colorHex.caseInsensitiveCompare(swatch.hex) == .orderedSame ? 0.8 : 0), lineWidth: 2)
                                        .padding(-2)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(swatch.name)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Icon")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 8), spacing: 6) {
                    ForEach(Self.symbolChoices, id: \.self) { symbol in
                        let selected = (icon == symbol)
                        Button {
                            icon = symbol
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(selected ? Color(hex: colorHex) : .secondary)
                                .frame(width: 28, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(selected ? Color(hex: colorHex).opacity(0.16) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button(existing == nil ? "Create" : "Save") {
                    onSave(name.trimmingCharacters(in: .whitespacesAndNewlines), icon, colorHex)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}

private struct ExplorerRenameDatabaseSheet: View {
    let currentTitle: String
    @Binding var draft: String
    let accentColor: Color
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var focusToken: Int = 1
    @State private var isFieldFocused: Bool = false

    var body: some View {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSave = !trimmed.isEmpty && trimmed != currentTitle

        VStack(alignment: .leading, spacing: 14) {
            Text("Rename List")
                .font(.system(size: 16, weight: .semibold))

            WorkspaceCommitTextField(
                text: $draft,
                placeholder: "List title",
                font: .systemFont(ofSize: WorkspaceDesignTokens.rowTitle, weight: .regular),
                focusToken: focusToken,
                onFocusChange: { focused in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isFieldFocused = focused
                    }
                },
                onCancel: onCancel,
                onSubmit: {
                    let liveTrimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !liveTrimmed.isEmpty && liveTrimmed != currentTitle {
                        onSave(liveTrimmed)
                    }
                }
            )
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .fill(
                        isFieldFocused
                            ? WorkspaceDesignTokens.cardBackground(colorScheme)
                            : WorkspaceDesignTokens.subtleFill(colorScheme)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .stroke(
                        isFieldFocused ? accentColor.opacity(0.8) : WorkspaceDesignTokens.border(colorScheme),
                        lineWidth: isFieldFocused ? 1.25 : 0.9
                    )
            )

            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .workspacePointingHand()

                Spacer()

                Button("Save") {
                    let liveTrimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !liveTrimmed.isEmpty && liveTrimmed != currentTitle {
                        onSave(liveTrimmed)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(!canSave)
                .keyboardShortcut(.return, modifiers: .command)
                .workspacePointingHand(canSave)
            }
        }
        .padding(20)
        .frame(width: 330)
        .onAppear {
            focusToken &+= 1
        }
    }
}

// MARK: - Tree Vertical Indent Guides

private enum ExplorerTreeMetrics {
    static let baseLeading: CGFloat = 8
    static let indentStep: CGFloat = 12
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
    let onCompileDrawioDiagram: () -> Void
    let onInsertIntoDrawioCanvas: () -> Void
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
        let iconSize = 15 * uiZoomScale
        let iconBox = 20 * uiZoomScale

        HStack(spacing: 6 * min(1.25, uiZoomScale)) {
            // Instant disclosure chevron (plain indicator; whole row toggles expand/collapse like VS Code)
            if hasExpandableContent {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5 * uiZoomScale, weight: .bold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .frame(width: chevronW, height: 20 * uiZoomScale)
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
                    fontSize: 14 * uiZoomScale,
                    onCommit: onCommitRename,
                    onCancel: onCancelRename
                )
                .frame(height: 22 * uiZoomScale)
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
                    .font(.system(size: 14 * uiZoomScale, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if folder.noteCount > 0 {
                    Text("\(folder.noteCount)")
                        .font(.system(size: 12.5 * uiZoomScale, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? AppleNotesTheme.secondaryText : AppleNotesTheme.tertiaryText)
                        .padding(.leading, 2)
                }
            }
        }
        .padding(.leading, ExplorerTreeMetrics.baseLeading + CGFloat(depth) * ExplorerTreeMetrics.indentStep)
        .padding(.trailing, 10)
        .padding(.vertical, 6.5 * min(1.25, uiZoomScale))
        .background(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(rowBackgroundFill)
                .padding(.vertical, 0.5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .stroke(rowBorderStroke, lineWidth: effectiveDropTargeted ? 1.5 : 0.9)
                .padding(.vertical, 0.5)
        )
        .overlay(alignment: .leading) {
            TreeIndentGuidesOverlay(depth: depth)
        }
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .contentShape(Rectangle())
        .workspacePointingHand(!isRenaming)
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

            Button(action: onCompileDrawioDiagram) {
                Label("Compile Folder to Draw.io Diagram", systemImage: "wand.and.stars")
            }

            Button(action: onInsertIntoDrawioCanvas) {
                Label("Insert Folder Notes onto Draw.io Canvas", systemImage: "flowchart")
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
    let taskSummary: NoteTaskSummary?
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
    let onCompileDrawioDiagram: () -> Void
    let onInsertIntoDrawioCanvas: () -> Void
    let onCopyDeepLink: () -> Void
    let onExportMarkdown: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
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
            && lhs.taskSummary == rhs.taskSummary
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
            return 10
        }
        // Align file icons cleanly with sibling folder icons (scaled chevronWidth + gap) at every depth & zoom
        return ExplorerTreeMetrics.baseLeading
            + CGFloat(depth) * ExplorerTreeMetrics.indentStep
            + ExplorerTreeMetrics.chevronWidth * uiZoomScale
            + 6 * min(1.25, uiZoomScale)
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
        HStack(spacing: 7 * min(1.25, uiZoomScale)) {
            Image(systemName: leadingIconName)
                .font(.system(size: 15 * uiZoomScale, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(leadingIconColor)
                .frame(width: 20 * uiZoomScale, height: 20 * uiZoomScale)

            Text(note.title.isEmpty ? "New Note" : note.title)
                .font(.system(size: 14 * uiZoomScale, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            if !note.isRedactedLocked, let summary = taskSummary, summary.total > 0 {
                let isOverdue = summary.hasOverdue
                let overdueTint = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
                let badgeTint: Color = isSelected ? accentColor : AppleNotesTheme.secondaryText
                let badgeFill: Color = isSelected
                    ? accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11)
                    : WorkspaceDesignTokens.subtleFill(colorScheme)

                HStack(spacing: 4 * min(1.2, uiZoomScale)) {
                    if isOverdue {
                        Circle()
                            .fill(overdueTint)
                            .frame(width: 5, height: 5)
                    }
                    Text("\(summary.completed)/\(summary.total)")
                        .font(.system(size: 11 * uiZoomScale, weight: .medium, design: .rounded))
                        .monospacedDigit()
                }
                .foregroundStyle(badgeTint)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(badgeFill, in: Capsule(style: .continuous))
            }

            if !isInPinnedSection && note.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11.5 * uiZoomScale, weight: .medium))
                    .foregroundStyle(accentColor.opacity(0.85))
            }
        }
        .padding(.leading, noteLeadingPadding)
        .padding(.trailing, 10)
        .padding(.vertical, 6.5 * min(1.25, uiZoomScale))
        .background(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(rowFill)
                .padding(.vertical, 0.5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .stroke(rowStroke, lineWidth: isDropTargeted ? 1.5 : 0.9)
                .padding(.vertical, 0.5)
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
        .workspacePointingHand()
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

            Button(action: onCompileDrawioDiagram) {
                Label("Compile Outline to Draw.io Diagram", systemImage: "wand.and.stars")
            }
            .disabled(note.isRedactedLocked)

            Button(action: onInsertIntoDrawioCanvas) {
                Label("Insert onto Active Draw.io Canvas", systemImage: "flowchart")
            }
            .disabled(note.isRedactedLocked)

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
                        .workspacePointingHand()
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
                        .workspacePointingHand()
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
                .workspacePointingHand()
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
    var fontSize: CGFloat = 14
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
                guard !textView.hasMarkedText() else { return false }
                guard !didFinish else { return true }
                didFinish = true
                onCommit(control.stringValue, true)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !textView.hasMarkedText() else { return false }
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
