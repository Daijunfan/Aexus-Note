import SwiftUI
import AppKit
import AexusCore

/// VS Code-inspired Explorer sidebar panel styled in luminous macOS Light Paper.
/// Combines a compact scope switcher (`Tree`, `All`, `Quick`, `Locked`) with a collapsible
/// `PINNED` section and recursive `FOLDERS` tree displaying crisp vertical indent guide lines
/// and inline note rows with full drag-and-drop, inline rename, customization, and context menus.
public struct ExplorerSidebarPanel: View {
    @ObservedObject public var appState: AppState

    @State private var expandedFolderIds: Set<UUID> = []
    @State private var hasPerformedInitialExpand: Bool = false
    @State private var isPinnedSectionExpanded: Bool = true
    @State private var isFoldersSectionExpanded: Bool = true

    // Inline folder rename state
    @State private var renamingFolderId: UUID?
    @State private var renameDraft: String = ""

    // Folder customization popover state
    @State private var customizingFolderId: UUID?

    // Drag-and-drop state
    @State private var isDropTargetedOnFoldersRoot: Bool = false

    public init(appState: AppState) {
        self.appState = appState
    }

    private var audioNoteIds: Set<UUID> {
        Set(appState.allAttachments.filter { $0.kind == .audio }.map(\.noteId))
    }

    public var body: some View {
        VStack(spacing: 0) {
            explorerHeader
            scopePillBar
            HairlineDivider(axis: .horizontal)

            if appState.explorerScope == .tree {
                treeExplorerBody
            } else {
                NotesListView(appState: appState, isEmbeddedInSidebar: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .onAppear {
            performInitialExpandIfNeeded()
        }
        .onChange(of: appState.folders.count) { _, _ in
            performInitialExpandIfNeeded()
        }
        .onChange(of: appState.selectedNoteId) { _, newId in
            if let newId, let note = appState.note(for: newId), !note.isDeleted {
                expandAncestorChain(for: note.folderId)
            }
        }
    }

    // MARK: - Explorer Header (~38pt)

    private var explorerHeader: some View {
        HStack(spacing: 4) {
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
                accentColor: appState.accentColor
            ) {
                createNoteInActiveContext()
            }

            ExplorerHeaderIconButton(
                systemImage: "folder.badge.plus",
                tooltip: "New Folder (⇧⌘N)",
                isActive: false,
                accentColor: appState.accentColor
            ) {
                if appState.explorerScope != .tree {
                    appState.setExplorerScope(.tree)
                }
                isFoldersSectionExpanded = true
                createAndBeginRenamingFolder(parentId: nil)
            }

            ExplorerHeaderIconButton(
                systemImage: "rectangle.split.2x1",
                tooltip: appState.isSplitNotesListVisible ? "Hide Split Notes List" : "Show Split Notes List",
                isActive: appState.isSplitNotesListVisible,
                accentColor: appState.accentColor
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    appState.isSplitNotesListVisible.toggle()
                    if appState.isSplitNotesListVisible && appState.viewMode != .list {
                        appState.viewMode = .list
                    }
                }
            }

            ExplorerHeaderIconButton(
                systemImage: "rectangle.compress.vertical",
                tooltip: "Collapse All Folders",
                isActive: false,
                isDisabled: appState.explorerScope != .tree || expandedFolderIds.isEmpty,
                accentColor: appState.accentColor
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    expandedFolderIds.removeAll()
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    // MARK: - Compact 1-Row Scope Pill Bar

    private var scopePillBar: some View {
        HStack(spacing: 2) {
            ForEach(ExplorerScope.allCases) { scope in
                let isSelected = appState.explorerScope == scope
                let badgeCount = scopeBadgeCount(for: scope)

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        appState.setExplorerScope(scope)
                    }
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
                                        ? AppleNotesTheme.accessibleAccentText(for: appState.settings.accentColorHex)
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
                                    ? AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor)
                                    : Color.clear
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(
                                isSelected
                                    ? AppleNotesTheme.sidebarSelectedBorder(accent: appState.accentColor)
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

    private func scopeBadgeCount(for scope: ExplorerScope) -> Int? {
        switch scope {
        case .quick:
            return appState.quickNotesCount > 0 ? appState.quickNotesCount : nil
        case .locked:
            return appState.lockedNotesCount > 0 ? appState.lockedNotesCount : nil
        case .tree, .all:
            return nil
        }
    }

    // MARK: - Tree Explorer Body

    private var treeExplorerBody: some View {
        let pinnedNotes = appState.pinnedActiveNotes
        let audioIds = audioNoteIds

        return ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !pinnedNotes.isEmpty {
                        pinnedSection(notes: pinnedNotes, audioIds: audioIds)
                            .padding(.bottom, 10)
                    }

                    foldersTreeSection(audioIds: audioIds)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
            .onChange(of: appState.selectedNoteId) { _, newId in
                if let newId {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        scrollProxy.scrollTo("tree-note-\(newId.uuidString)", anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - Collapsible PINNED Section

    private func pinnedSection(notes: [Note], audioIds: Set<UUID>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isPinnedSectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isPinnedSectionExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .frame(width: 10)

                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(appState.accentColor)

                        Text("PINNED")
                            .font(AppleNotesTheme.panelHeaderFont)
                            .tracking(0.6)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Text("\(notes.count)")
                    .font(AppleNotesTheme.compactBadgeFont)
                    .monospacedDigit()
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)

            if isPinnedSectionExpanded {
                ForEach(notes) { note in
                    ExplorerInlineNoteRow(
                        note: note,
                        depth: 0,
                        appState: appState,
                        hasAudio: audioIds.contains(note.id),
                        isInPinnedSection: true
                    )
                    .id("pinned-note-\(note.id.uuidString)")
                }
            }
        }
    }

    // MARK: - Hierarchical FOLDERS Section

    private func foldersTreeSection(audioIds: Set<UUID>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isFoldersSectionExpanded.toggle()
                    }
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
                    .fill(isDropTargetedOnFoldersRoot ? AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isDropTargetedOnFoldersRoot ? appState.accentColor : Color.clear, lineWidth: 1.25)
            )
            .dropDestination(for: String.self) { items, _ in
                handleDropOnFoldersRoot(items)
            } isTargeted: { targeted in
                isDropTargetedOnFoldersRoot = targeted
            }

            if isFoldersSectionExpanded {
                let rootFolders = appState.childFolders(of: nil)
                if rootFolders.isEmpty {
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
                    ForEach(rootFolders) { folder in
                        ExplorerFolderNodeView(
                            folder: folder,
                            depth: 0,
                            appState: appState,
                            audioNoteIds: audioIds,
                            expandedFolderIds: $expandedFolderIds,
                            renamingFolderId: $renamingFolderId,
                            renameDraft: $renameDraft,
                            customizingFolderId: $customizingFolderId,
                            onCreateNoteInFolder: { folderId in
                                expandedFolderIds.insert(folderId)
                                _ = appState.createNewNote(inFolder: folderId, isQuickNote: false)
                            },
                            onCreateSubfolder: { parentId in
                                expandedFolderIds.insert(parentId)
                                createAndBeginRenamingFolder(parentId: parentId)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func performInitialExpandIfNeeded() {
        guard !hasPerformedInitialExpand, !appState.folders.isEmpty else { return }
        hasPerformedInitialExpand = true

        for folder in appState.folders {
            let isRoot = folder.parentId == nil
            let hasSubfolders = !appState.childFolders(of: folder.id).isEmpty
            let hasNotes = appState.noteCount(inFolder: folder.id) > 0
            if isRoot || hasSubfolders || hasNotes {
                expandedFolderIds.insert(folder.id)
            }
        }

        if let activeNoteId = appState.selectedNoteId,
           let activeNote = appState.note(for: activeNoteId),
           !activeNote.isDeleted {
            expandAncestorChain(for: activeNote.folderId)
        }
    }

    private func expandAncestorChain(for folderId: UUID) {
        var current: UUID? = folderId
        var guardDepth = 0
        while let id = current, guardDepth < 32 {
            expandedFolderIds.insert(id)
            current = appState.foldersById[id]?.parentId
            guardDepth += 1
        }
    }

    private func createNoteInActiveContext() {
        if appState.explorerScope == .quick || appState.selectedDestination == .quickNotes {
            if let created = appState.createNewNote(isQuickNote: true) {
                appState.selectedNoteId = created.id
                appState.selectedNoteIds = [created.id]
                if appState.viewMode == .attachments || appState.viewMode == .graph {
                    appState.viewMode = .list
                }
                expandAncestorChain(for: created.folderId)
                Task { @MainActor in
                    appState.editorCommandController.send(.focusEditor)
                }
            }
            return
        }

        if appState.explorerScope == .locked {
            appState.setExplorerScope(.all)
        }

        let explicitFolder: UUID? = {
            if case .folder(let id) = appState.selectedDestination {
                return id
            }
            if let activeId = appState.selectedNoteId,
               let activeNote = appState.note(for: activeId),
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
            renameDraft = created.name
            renamingFolderId = created.id
        }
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
    /// Horizontal center of a folder's chevron at a given depth: `baseLeading + depth * indentStep + chevronWidth / 2`.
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

// MARK: - Recursive Hierarchical Folder Node View

private struct ExplorerFolderNodeView: View {
    let folder: Folder
    let depth: Int
    @ObservedObject var appState: AppState
    let audioNoteIds: Set<UUID>
    @Binding var expandedFolderIds: Set<UUID>
    @Binding var renamingFolderId: UUID?
    @Binding var renameDraft: String
    @Binding var customizingFolderId: UUID?
    let onCreateNoteInFolder: (UUID) -> Void
    let onCreateSubfolder: (UUID) -> Void

    @State private var isHovered: Bool = false
    @State private var isDropTargeted: Bool = false
    @FocusState private var isRenameFocused: Bool

    private var childFolders: [Folder] {
        appState.childFolders(of: folder.id)
    }

    private var directNotes: [Note] {
        appState.notes(inFolderDirect: folder.id)
    }

    private var hasExpandableContent: Bool {
        !childFolders.isEmpty || !directNotes.isEmpty
    }

    private var isExpanded: Bool {
        expandedFolderIds.contains(folder.id)
    }

    private var isSelected: Bool {
        appState.selectedDestination == .folder(folder.id)
    }

    private var isDefaultFolder: Bool {
        folder.id == appState.defaultFolderId
    }

    private var folderIconColor: Color {
        Color.fromHex(folder.colorHex) ?? appState.accentColor
    }

    private var hasSelectedDirectNote: Bool {
        guard let activeId = appState.selectedNoteId else { return false }
        return directNotes.contains(where: { $0.id == activeId })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            folderRow

            if isExpanded && hasExpandableContent {
                ForEach(childFolders) { child in
                    ExplorerFolderNodeView(
                        folder: child,
                        depth: depth + 1,
                        appState: appState,
                        audioNoteIds: audioNoteIds,
                        expandedFolderIds: $expandedFolderIds,
                        renamingFolderId: $renamingFolderId,
                        renameDraft: $renameDraft,
                        customizingFolderId: $customizingFolderId,
                        onCreateNoteInFolder: onCreateNoteInFolder,
                        onCreateSubfolder: onCreateSubfolder
                    )
                }

                ForEach(directNotes) { note in
                    ExplorerInlineNoteRow(
                        note: note,
                        depth: depth + 1,
                        appState: appState,
                        hasAudio: audioNoteIds.contains(note.id),
                        isInPinnedSection: false
                    )
                    .id("tree-note-\(note.id.uuidString)")
                }
            }
        }
    }

    private var folderRow: some View {
        HStack(spacing: 4) {
            // Smooth disclosure chevron
            if hasExpandableContent {
                Button {
                    toggleExpanded()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .frame(width: ExplorerTreeMetrics.chevronWidth, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Spacer()
                    .frame(width: ExplorerTreeMetrics.chevronWidth)
            }

            Image(systemName: folder.icon.isEmpty ? "folder" : folder.icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(folderIconColor)
                .frame(width: 17, height: 17)

            if renamingFolderId == folder.id {
                TextField("Folder Name", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(AppleNotesTheme.sidebarRowFont)
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .focused($isRenameFocused)
                    .onAppear {
                        isRenameFocused = true
                    }
                    .onSubmit {
                        commitRename()
                    }
                    .onExitCommand {
                        renamingFolderId = nil
                    }
                    .onChange(of: isRenameFocused) { _, focused in
                        if !focused && renamingFolderId == folder.id {
                            commitRename()
                        }
                    }
            } else {
                Text(folder.name)
                    .font(AppleNotesTheme.sidebarRowFont)
                    .fontWeight(isSelected ? .semibold : .medium)
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if isHovered && renamingFolderId != folder.id {
                HStack(spacing: 2) {
                    Button {
                        onCreateNoteInFolder(folder.id)
                    } label: {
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

                    Button {
                        onCreateSubfolder(folder.id)
                    } label: {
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
                .transition(.opacity)
            }

            let count = appState.noteCount(inFolder: folder.id)
            if count > 0 {
                Text("\(count)")
                    .font(AppleNotesTheme.compactBadgeFont)
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? AppleNotesTheme.secondaryText : AppleNotesTheme.tertiaryText)
                    .padding(.leading, 2)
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
                .stroke(rowBorderStroke, lineWidth: isDropTargeted ? 1.5 : 0.75)
                .padding(.vertical, 1)
        )
        .overlay(alignment: .leading) {
            TreeIndentGuidesOverlay(depth: depth)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            beginRename()
        }
        .onTapGesture {
            selectFolderRow()
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .draggable("folder:\(folder.id.uuidString)")
        .dropDestination(for: String.self) { items, _ in
            handleDrop(items)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .popover(
            isPresented: Binding(
                get: { customizingFolderId == folder.id },
                set: { if !$0 { customizingFolderId = nil } }
            ),
            arrowEdge: .trailing
        ) {
            ExplorerFolderCustomizationPopover(
                folder: folder,
                onSave: { updated in
                    appState.updateFolder(updated)
                    customizingFolderId = nil
                }
            )
        }
        .contextMenu {
            Button {
                onCreateNoteInFolder(folder.id)
            } label: {
                Label("New Note in Folder", systemImage: "square.and.pencil")
            }

            Button {
                onCreateSubfolder(folder.id)
            } label: {
                Label("New Subfolder", systemImage: "folder.badge.plus")
            }

            Divider()

            Button {
                beginRename()
            } label: {
                Label("Rename", systemImage: "pencil")
            }

            Button {
                customizingFolderId = folder.id
            } label: {
                Label("Customize Icon & Color…", systemImage: "paintbrush")
            }

            if folder.parentId != nil {
                Button {
                    appState.moveFolder(id: folder.id, newParentId: nil)
                } label: {
                    Label("Move to Top Level", systemImage: "arrow.up.to.line")
                }
            }

            Divider()

            Button {
                appState.exportFolderAsMarkdown(folder)
            } label: {
                Label("Export Folder as Markdown…", systemImage: "square.and.arrow.up")
            }

            Divider()

            Button(role: .destructive) {
                appState.deleteFolder(id: folder.id)
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
            .disabled(isDefaultFolder)
        }
    }

    private var rowBackgroundFill: Color {
        if isDropTargeted {
            return appState.accentColor.opacity(0.22)
        }
        if isSelected {
            return hasSelectedDirectNote && !appState.isSplitNotesListVisible
                ? AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor).opacity(0.45)
                : AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor)
        }
        if isHovered {
            return AppleNotesTheme.hoverSurface
        }
        return Color.clear
    }

    private var rowBorderStroke: Color {
        if isDropTargeted {
            return appState.accentColor
        }
        if isSelected && (!hasSelectedDirectNote || appState.isSplitNotesListVisible) {
            return AppleNotesTheme.sidebarSelectedBorder(accent: appState.accentColor)
        }
        return Color.clear
    }

    private func toggleExpanded() {
        withAnimation(.easeInOut(duration: 0.16)) {
            if isExpanded {
                expandedFolderIds.remove(folder.id)
            } else {
                expandedFolderIds.insert(folder.id)
            }
        }
    }

    private func selectFolderRow() {
        appState.selectedDestination = .folder(folder.id)
        if appState.viewMode == .attachments || appState.viewMode == .graph {
            appState.viewMode = .list
        }
        if hasExpandableContent {
            toggleExpanded()
        }
    }

    private func beginRename() {
        renameDraft = folder.name
        renamingFolderId = folder.id
    }

    private func commitRename() {
        appState.renameFolder(id: folder.id, newName: renameDraft)
        renamingFolderId = nil
    }

    private func handleDrop(_ items: [String]) -> Bool {
        var handled = false
        for payload in items {
            if payload.hasPrefix("note:"),
               let noteId = UUID(uuidString: String(payload.dropFirst("note:".count))) {
                if appState.selectedNoteIds.contains(noteId) && appState.selectedNoteIds.count > 1 {
                    for multiId in appState.selectedNoteIds {
                        appState.moveNote(noteId: multiId, toFolder: folder.id)
                    }
                } else {
                    appState.moveNote(noteId: noteId, toFolder: folder.id)
                }
                expandedFolderIds.insert(folder.id)
                handled = true
            } else if payload.hasPrefix("folder:"),
                      let draggedFolderId = UUID(uuidString: String(payload.dropFirst("folder:".count))),
                      draggedFolderId != folder.id {
                appState.moveFolder(id: draggedFolderId, newParentId: folder.id)
                expandedFolderIds.insert(folder.id)
                handled = true
            }
        }
        return handled
    }
}

// MARK: - Inline Note Tree Row

private struct ExplorerInlineNoteRow: View {
    let note: Note
    let depth: Int
    @ObservedObject var appState: AppState
    let hasAudio: Bool
    let isInPinnedSection: Bool

    @Environment(\.openWindow) private var openWindow
    @State private var isHovered: Bool = false

    private var isSelected: Bool {
        appState.selectedNoteId == note.id
    }

    private var isRedactedLocked: Bool {
        appState.isNoteRedactedLocked(note)
    }

    private var leadingIconName: String {
        note.isLocked ? "lock.fill" : "doc.text"
    }

    private var leadingIconColor: Color {
        if isSelected {
            return appState.accentColor
        }
        if note.isLocked {
            return appState.accentColor.opacity(0.85)
        }
        return AppleNotesTheme.secondaryText
    }

    private var microBadges: [(symbol: String, color: Color)] {
        var result: [(String, Color)] = []

        if isInPinnedSection || note.isPinned {
            result.append(("pin.fill", appState.accentColor))
        }

        if !isRedactedLocked {
            if note.hasChecklist {
                result.append(("checklist", AppleNotesTheme.tertiaryText))
            }
            if note.hasTables {
                result.append(("tablecells", AppleNotesTheme.tertiaryText))
            }
            if note.hasSketches {
                result.append(("scribble", AppleNotesTheme.tertiaryText))
            }
            if hasAudio {
                result.append(("waveform", AppleNotesTheme.tertiaryText))
            }
            if note.hasAttachments {
                result.append(("paperclip", AppleNotesTheme.tertiaryText))
            }
        }

        return Array(result.prefix(3))
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: leadingIconName)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(leadingIconColor)
                .frame(width: 15, height: 15)

            Text(note.title.isEmpty ? "New Note" : note.title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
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

            Text(Self.compactRelativeTimestamp(for: note.updatedAt))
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
                        ? AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor)
                        : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                )
                .padding(.vertical, 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .stroke(
                    isSelected
                        ? AppleNotesTheme.sidebarSelectedBorder(accent: appState.accentColor)
                        : Color.clear,
                    lineWidth: 1
                )
                .padding(.vertical, 1)
        )
        .overlay(alignment: .leading) {
            TreeIndentGuidesOverlay(depth: depth)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            selectNote()
            openWindow(id: "detached-note", value: note.id)
        }
        .onTapGesture {
            selectNote()
        }
        .onHover { isHovered = $0 }
        .draggable("note:\(note.id.uuidString)")
        .contextMenu {
            Button {
                openWindow(id: "detached-note", value: note.id)
            } label: {
                Label("Open in New Window", systemImage: "macwindow.badge.plus")
            }

            Divider()

            Button {
                appState.togglePin(noteId: note.id)
            } label: {
                Label(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin")
            }

            Button {
                appState.duplicateNote(noteId: note.id)
            } label: {
                Label("Duplicate", systemImage: "doc.on.doc")
            }
            .disabled(note.isLocked)

            Button {
                appState.toggleLock(noteId: note.id)
            } label: {
                Label(note.isLocked ? "Remove Lock" : "Lock", systemImage: note.isLocked ? "lock.open" : "lock")
            }

            Menu {
                ForEach(appState.folders) { targetFolder in
                    Button {
                        appState.moveNote(noteId: note.id, toFolder: targetFolder.id)
                    } label: {
                        Label(targetFolder.name, systemImage: targetFolder.icon.isEmpty ? "folder" : targetFolder.icon)
                    }
                    .disabled(targetFolder.id == note.folderId)
                }
            } label: {
                Label("Move to Folder", systemImage: "folder")
            }

            Divider()

            Button {
                appState.copyDeepLink(for: note.id)
            } label: {
                Label("Copy Deep Link", systemImage: "link")
            }

            Button {
                if let resolved = appState.note(for: note.id) {
                    appState.exportNote(resolved, format: .markdown)
                }
            } label: {
                Label("Export as Markdown", systemImage: "square.and.arrow.up")
            }
            .disabled(isRedactedLocked)

            Divider()

            Button(role: .destructive) {
                appState.deleteNote(noteId: note.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private var noteLeadingPadding: CGFloat {
        if isInPinnedSection {
            return 10
        }
        return ExplorerTreeMetrics.baseLeading + CGFloat(depth) * ExplorerTreeMetrics.indentStep + 4
    }

    private func selectNote() {
        appState.selectedNoteId = note.id
        appState.selectedNoteIds = [note.id]
        if appState.selectedDestination == .recentlyDeleted {
            appState.selectedDestination = .folder(note.folderId)
        }
        if appState.viewMode == .attachments || appState.viewMode == .graph {
            appState.viewMode = .list
        }
    }

    // MARK: - Compact Timestamp Formatting

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let monthDayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    private static let shortYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d, yy"
        return df
    }()

    private static func compactRelativeTimestamp(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return timeFormatter.string(from: date)
        }
        if cal.component(.year, from: date) == cal.component(.year, from: Date()) {
            return monthDayFormatter.string(from: date)
        }
        return shortYearFormatter.string(from: date)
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
