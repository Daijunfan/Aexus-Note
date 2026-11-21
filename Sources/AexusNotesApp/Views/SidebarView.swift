import SwiftUI
import AppKit
import AexusCore

/// Authentic macOS Apple Notes left sidebar with smart views, hierarchical drag-and-drop folders,
/// Smart Folders with live match counts, multi-select Tag Browser, and Recently Deleted.
public struct SidebarView: View {
    @ObservedObject public var appState: AppState

    @State private var expandedFolderIds: Set<UUID> = []
    @State private var isFoldersSectionExpanded: Bool = true
    @State private var isSmartFoldersSectionExpanded: Bool = true
    @State private var isTagsSectionExpanded: Bool = true

    // Inline folder rename state
    @State private var renamingFolderId: UUID?
    @State private var renameDraft: String = ""

    // Folder customization popover state
    @State private var customizingFolderId: UUID?

    // Drag hover highlights
    @State private var isDropTargetedOnFoldersRoot: Bool = false

    // Tag management sheets/alerts
    @State private var tagToRename: String?
    @State private var newTagNameDraft: String = ""
    @State private var tagToDelete: String?
    @State private var showEmptyTrashConfirmation: Bool = false

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    smartOverviewSection
                    foldersSection
                    smartFoldersSection
                    tagsSection
                    recentlyDeletedSection
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .background(Color.clear)

            HairlineDivider(axis: .horizontal)
            bottomActionBar
        }
        .sheet(item: Binding(
            get: { tagToRename.map { RenameTagToken(tag: $0) } },
            set: { token in
                if token == nil { tagToRename = nil }
            }
        )) { token in
            RenameTagSheet(
                oldTag: token.tag,
                draft: $newTagNameDraft,
                onSave: { updated in
                    appState.renameTag(from: token.tag, to: updated)
                    tagToRename = nil
                },
                onCancel: {
                    tagToRename = nil
                }
            )
        }
        .alert(
            "Delete Tag \"#\(tagToDelete ?? "")\"?",
            isPresented: Binding(
                get: { tagToDelete != nil },
                set: { if !$0 { tagToDelete = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { tagToDelete = nil }
            Button("Delete Tag", role: .destructive) {
                if let tag = tagToDelete {
                    appState.deleteTag(tag)
                }
                tagToDelete = nil
            }
        } message: {
            Text("This removes #\(tagToDelete ?? "") from all unlocked notes containing it.")
        }
        .alert("Empty Recently Deleted?", isPresented: $showEmptyTrashConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete All Permanently", role: .destructive) {
                appState.emptyRecentlyDeleted()
            }
        } message: {
            Text("All \(appState.recentlyDeletedNotes.count) notes in Recently Deleted will be permanently erased. This cannot be undone.")
        }
        .onAppear {
            // Auto-expand root folders that have subfolders on initial load.
            for folder in appState.folders where folder.parentId != nil {
                if let parentId = folder.parentId {
                    expandedFolderIds.insert(parentId)
                }
            }
        }
    }

    // MARK: - Top Smart Views

    private var smartOverviewSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            SidebarPrimaryRow(
                title: "All Notes",
                systemImage: "note.text",
                iconColor: appState.accentColor,
                count: appState.notes.count,
                isSelected: appState.selectedDestination == .allNotes && appState.selectedTags.isEmpty,
                accentColor: appState.accentColor,
                accentForeground: appState.accentForegroundColor,
                accentSecondaryForeground: appState.accentSecondaryForegroundColor
            ) {
                selectDestination(.allNotes)
            }

            SidebarPrimaryRow(
                title: "Quick Notes",
                systemImage: "square.and.pencil",
                iconColor: appState.accentColor,
                count: appState.quickNotesCount,
                isSelected: appState.selectedDestination == .quickNotes,
                accentColor: appState.accentColor,
                accentForeground: appState.accentForegroundColor,
                accentSecondaryForeground: appState.accentSecondaryForegroundColor
            ) {
                selectDestination(.quickNotes)
            }

            SidebarPrimaryRow(
                title: "Locked",
                systemImage: "lock.fill",
                iconColor: appState.accentColor,
                count: appState.lockedNotesCount,
                isSelected: appState.selectedDestination == .locked,
                accentColor: appState.accentColor,
                accentForeground: appState.accentForegroundColor,
                accentSecondaryForeground: appState.accentSecondaryForegroundColor
            ) {
                selectDestination(.locked)
            }
        }
        .padding(.bottom, 8)
    }

    // MARK: - Hierarchical Folders Section

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isFoldersSectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(isFoldersSectionExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text("Folders")
                            .font(AppleNotesTheme.sidebarSectionFont)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    createAndBeginRenamingFolder(parentId: nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .help("New Folder (⇧⌘N)")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isDropTargetedOnFoldersRoot ? appState.accentColor.opacity(0.18) : Color.clear)
            )
            .dropDestination(for: String.self) { items, _ in
                handleDropOnFoldersRoot(items)
            } isTargeted: { targeted in
                isDropTargetedOnFoldersRoot = targeted
            }

            if isFoldersSectionExpanded {
                ForEach(appState.childFolders(of: nil)) { folder in
                    FolderTreeBranch(
                        folder: folder,
                        depth: 0,
                        appState: appState,
                        expandedFolderIds: $expandedFolderIds,
                        renamingFolderId: $renamingFolderId,
                        renameDraft: $renameDraft,
                        customizingFolderId: $customizingFolderId,
                        onSelectFolder: { id in selectDestination(.folder(id)) },
                        onCreateSubfolder: { parentId in
                            expandedFolderIds.insert(parentId)
                            createAndBeginRenamingFolder(parentId: parentId)
                        }
                    )
                }
            }
        }
        .padding(.bottom, 10)
    }

    // MARK: - Smart Folders Section

    private var smartFoldersSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isSmartFoldersSectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(isSmartFoldersSectionExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text("Smart Folders")
                            .font(AppleNotesTheme.sidebarSectionFont)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    appState.openNewSmartFolderSheet()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .help("New Smart Folder")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            if isSmartFoldersSectionExpanded {
                if appState.smartFolders.isEmpty {
                    Text("No Smart Folders")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                } else {
                    ForEach(appState.smartFolders) { smartFolder in
                        SidebarPrimaryRow(
                            title: smartFolder.name,
                            systemImage: smartFolder.icon.isEmpty ? "gearshape.fill" : smartFolder.icon,
                            iconColor: appState.accentColor,
                            count: appState.matchCount(for: smartFolder),
                            isSelected: appState.selectedDestination == .smartFolder(smartFolder.id),
                            accentColor: appState.accentColor,
                            accentForeground: appState.accentForegroundColor,
                            accentSecondaryForeground: appState.accentSecondaryForegroundColor,
                            showSmartBadge: true
                        ) {
                            selectDestination(.smartFolder(smartFolder.id))
                        }
                        .contextMenu {
                            Button("Edit Smart Folder…") {
                                appState.openEditSmartFolderSheet(smartFolder)
                            }
                            Divider()
                            Button("Delete Smart Folder", role: .destructive) {
                                appState.deleteSmartFolder(id: smartFolder.id)
                            }
                        }
                    }
                }
            }
        }
        .padding(.bottom, 10)
    }

    // MARK: - Tags Browser Section

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isTagsSectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(isTagsSectionExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text("Tags")
                            .font(AppleNotesTheme.sidebarSectionFont)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if !appState.selectedTags.isEmpty {
                    Button("Clear") {
                        appState.clearTagFilters()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(appState.accentColor)
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)

            if isTagsSectionExpanded {
                if appState.tagCounts.isEmpty {
                    Text("Type #tag in any note")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 2)
                } else {
                    TagPillFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                        // "All Tags" reset pill
                        Button {
                            appState.clearTagFilters()
                        } label: {
                            Text("All Tags")
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule()
                                        .fill(appState.selectedTags.isEmpty ? appState.accentColor : AppleNotesTheme.secondarySurface)
                                )
                                .foregroundStyle(appState.selectedTags.isEmpty ? appState.accentForegroundColor : AppleNotesTheme.primaryText)
                        }
                        .buttonStyle(.plain)

                        ForEach(appState.tagCounts, id: \.tag) { entry in
                            let isActive = appState.selectedTags.contains(entry.tag)
                            Button {
                                appState.toggleTagFilter(entry.tag)
                            } label: {
                                HStack(spacing: 3) {
                                    Text("#\(entry.tag)")
                                        .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                                    Text("\(entry.count)")
                                        .font(.system(size: 10, weight: .medium))
                                        .opacity(isActive ? 0.78 : 0.6)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule()
                                        .fill(isActive ? appState.accentColor : AppleNotesTheme.secondarySurface)
                                )
                                .foregroundStyle(isActive ? appState.accentForegroundColor : AppleNotesTheme.primaryText)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Rename Tag…") {
                                    newTagNameDraft = entry.tag
                                    tagToRename = entry.tag
                                }
                                Button("Create Smart Folder from #\(entry.tag)") {
                                    appState.createSmartFolderFromTag(entry.tag)
                                }
                                Divider()
                                Button("Delete Tag", role: .destructive) {
                                    tagToDelete = entry.tag
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
        }
        .padding(.bottom, 12)
    }

    // MARK: - Recently Deleted

    private var recentlyDeletedSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HairlineDivider(axis: .horizontal)
                .padding(.vertical, 6)
                .padding(.horizontal, 4)

            SidebarPrimaryRow(
                title: "Recently Deleted",
                systemImage: "trash",
                iconColor: appState.recentlyDeletedNotes.isEmpty ? AppleNotesTheme.secondaryText : .red.opacity(0.85),
                count: appState.recentlyDeletedNotes.count,
                isSelected: appState.selectedDestination == .recentlyDeleted,
                accentColor: appState.accentColor,
                accentForeground: appState.accentForegroundColor,
                accentSecondaryForeground: appState.accentSecondaryForegroundColor
            ) {
                selectDestination(.recentlyDeleted)
            }
            .contextMenu {
                Button("Empty Recently Deleted…", role: .destructive) {
                    showEmptyTrashConfirmation = true
                }
                .disabled(appState.recentlyDeletedNotes.isEmpty)
            }
        }
    }

    // MARK: - Bottom + New Folder Bar

    private var bottomActionBar: some View {
        HStack(spacing: 8) {
            Button {
                createAndBeginRenamingFolder(parentId: nil)
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                appState.openNewSmartFolderSheet()
            } label: {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
            .buttonStyle(.plain)
            .help("New Smart Folder")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Helpers

    private func selectDestination(_ destination: SidebarDestination) {
        appState.selectedDestination = destination
        if destination == .recentlyDeleted {
            appState.selectedTags.removeAll()
        }
        if appState.viewMode == .attachments || appState.viewMode == .graph {
            appState.viewMode = .list
        }
        if let selected = appState.selectedNoteId,
           !appState.displayedNotes.contains(where: { $0.id == selected }) {
            let next = appState.displayedNotes.first?.id
            appState.selectedNoteId = next
            appState.selectedNoteIds = next.map { [$0] } ?? []
        }
    }

    private func createAndBeginRenamingFolder(parentId: UUID?) {
        if let created = appState.createFolder(name: "New Folder", parentId: parentId) {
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

// MARK: - Sidebar Primary Row

private struct SidebarPrimaryRow: View {
    let title: String
    let systemImage: String
    let iconColor: Color
    let count: Int
    let isSelected: Bool
    let accentColor: Color
    let accentForeground: Color
    let accentSecondaryForeground: Color
    var showSmartBadge: Bool = false
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: systemImage)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isSelected ? accentForeground : iconColor)
                        .frame(width: 18, height: 18)

                    if showSmartBadge {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 7))
                            .foregroundStyle(isSelected ? accentSecondaryForeground : AppleNotesTheme.secondaryText)
                            .offset(x: 3, y: 2)
                    }
                }

                Text(title)
                    .font(AppleNotesTheme.sidebarRowFont)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? accentForeground : AppleNotesTheme.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? accentSecondaryForeground : AppleNotesTheme.tertiaryText)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(isSelected ? accentColor : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Recursive Hierarchical Folder Tree

private struct FolderTreeBranch: View {
    let folder: Folder
    let depth: Int
    @ObservedObject var appState: AppState
    @Binding var expandedFolderIds: Set<UUID>
    @Binding var renamingFolderId: UUID?
    @Binding var renameDraft: String
    @Binding var customizingFolderId: UUID?
    let onSelectFolder: (UUID) -> Void
    let onCreateSubfolder: (UUID) -> Void

    @State private var isHovered: Bool = false
    @State private var isDropTargeted: Bool = false
    @FocusState private var isRenameFocused: Bool

    private var children: [Folder] {
        appState.childFolders(of: folder.id)
    }

    private var isSelected: Bool {
        appState.selectedDestination == .folder(folder.id)
    }

    private var isExpanded: Bool {
        expandedFolderIds.contains(folder.id)
    }

    private var isDefaultFolder: Bool {
        folder.id == appState.defaultFolderId
    }

    private var folderIconColor: Color {
        Color.fromHex(folder.colorHex) ?? appState.accentColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            rowContent
                .padding(.leading, CGFloat(depth) * 14)

            if isExpanded && !children.isEmpty {
                ForEach(children) { child in
                    FolderTreeBranch(
                        folder: child,
                        depth: depth + 1,
                        appState: appState,
                        expandedFolderIds: $expandedFolderIds,
                        renamingFolderId: $renamingFolderId,
                        renameDraft: $renameDraft,
                        customizingFolderId: $customizingFolderId,
                        onSelectFolder: onSelectFolder,
                        onCreateSubfolder: onCreateSubfolder
                    )
                }
            }
        }
    }

    private var rowContent: some View {
        HStack(spacing: 5) {
            // Disclosure chevron
            if !children.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isExpanded {
                            expandedFolderIds.remove(folder.id)
                        } else {
                            expandedFolderIds.insert(folder.id)
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(isSelected ? appState.accentSecondaryForegroundColor : AppleNotesTheme.tertiaryText)
                        .frame(width: 12, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 12)
            }

            Image(systemName: folder.icon.isEmpty ? "folder" : folder.icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isSelected ? appState.accentForegroundColor : folderIconColor)
                .frame(width: 18, height: 18)

            if renamingFolderId == folder.id {
                TextField("Folder Name", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(AppleNotesTheme.sidebarRowFont)
                    .focused($isRenameFocused)
                    .onAppear {
                        isRenameFocused = true
                    }
                    .onSubmit {
                        commitRename()
                    }
                    .onChange(of: isRenameFocused) { _, focused in
                        if !focused && renamingFolderId == folder.id {
                            commitRename()
                        }
                    }
            } else {
                Text(folder.name)
                    .font(AppleNotesTheme.sidebarRowFont)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? appState.accentForegroundColor : AppleNotesTheme.primaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            let count = appState.noteCount(inFolder: folder.id)
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isSelected ? appState.accentSecondaryForegroundColor : AppleNotesTheme.tertiaryText)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(
                    isDropTargeted
                        ? appState.accentColor.opacity(0.28)
                        : (isSelected ? appState.accentColor : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .stroke(isDropTargeted ? appState.accentColor : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            beginRename()
        }
        .onTapGesture {
            onSelectFolder(folder.id)
        }
        .onHover { isHovered = $0 }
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
            FolderCustomizationPopover(
                folder: folder,
                onSave: { updated in
                    appState.updateFolder(updated)
                    customizingFolderId = nil
                }
            )
        }
        .contextMenu {
            Button("New Note in Folder") {
                _ = appState.createNewNote(inFolder: folder.id)
            }
            Button("New Subfolder") {
                onCreateSubfolder(folder.id)
            }
            Divider()
            Button("Rename") {
                beginRename()
            }
            Button("Customize Icon & Color…") {
                customizingFolderId = folder.id
            }
            if folder.parentId != nil {
                Button("Move to Top Level") {
                    appState.moveFolder(id: folder.id, newParentId: nil)
                }
            }
            Divider()
            Button("Export Folder as Markdown…") {
                appState.exportFolderAsMarkdown(folder)
            }
            Divider()
            Button("Delete Folder", role: .destructive) {
                appState.deleteFolder(id: folder.id)
            }
            .disabled(isDefaultFolder)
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

// MARK: - Folder Icon & Color Customization Popover

private struct FolderCustomizationPopover: View {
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
                                .foregroundStyle(isChosen ? AppleNotesTheme.contrastingForeground(forAccentHex: selectedColorHex) : Color(hex: selectedColorHex))
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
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

// MARK: - Tag Rename Sheet

private struct RenameTagToken: Identifiable {
    let id = UUID()
    let tag: String
}

private struct RenameTagSheet: View {
    let oldTag: String
    @Binding var draft: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Tag #\(oldTag)")
                .font(.headline)
            Text("All unlocked notes using #\(oldTag) will be updated.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("New tag name", text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    submitIfValid()
                }
            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Rename") {
                    submitIfValid()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 330)
    }

    private func submitIfValid() {
        let cleaned = draft.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !cleaned.isEmpty else { return }
        onSave(cleaned)
    }
}

// MARK: - Custom Flow Layout for Tag Pills

private struct TagPillFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 220
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX + size.width > bounds.maxX && currentX > bounds.minX {
                currentX = bounds.minX
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
