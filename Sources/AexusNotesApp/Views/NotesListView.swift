import SwiftUI
import Combine
import AppKit
import AexusCore
import AexusWorkspace

/// Authentic macOS Apple Notes middle notes list column featuring Search (`⌥⌘F`) with filter chips,
/// Pinned + Date-grouped sections, per-folder Sort popover, thumbnails, lock badges, multi-select batch bar,
/// drag-and-drop, full context menus, and double-click to open in a detached window.
public struct NotesListView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var l10n = AexusLocalization.shared
    public let isEmbeddedInSidebar: Bool
    @Environment(\.openWindow) private var openWindow

    @FocusState private var isSearchFieldFocused: Bool
    @State private var isSortPopoverPresented: Bool = false
    @State private var isPinnedSectionExpanded: Bool = true

    public init(appState: AppState, isEmbeddedInSidebar: Bool = false) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self.isEmbeddedInSidebar = isEmbeddedInSidebar
    }

    private var surfaceBackground: Color {
        isEmbeddedInSidebar ? AppleNotesTheme.sidebarBackground : AppleNotesTheme.notesListBackground
    }

    private var notes: [NoteRowModel] {
        sidebarStore.snapshot.displayedNotes
    }

    private var isInFolderDestination: Bool {
        if case .folder = sidebarStore.selectedDestination { return true }
        return false
    }

    private var activeFolder: Folder? {
        if case .folder(let id) = sidebarStore.selectedDestination {
            return sidebarStore.snapshot.foldersById[id]
        }
        return nil
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            listHeader
            if !isEmbeddedInSidebar {
                searchAndFilterBar
            } else if !sidebarStore.selectedTags.isEmpty {
                embeddedTagFilterStrip
            }
            if sidebarStore.selectedNoteIds.count > 1 {
                multiSelectBatchBar
            }
            HairlineDivider(axis: .horizontal)
            notesScrollContent
        }
        .background(surfaceBackground)
        .onChange(of: sidebarStore.searchFocusToken) { _, _ in
            if !isEmbeddedInSidebar && sidebarStore.shouldFocusSearchField {
                isSearchFieldFocused = true
                sidebarStore.shouldFocusSearchField = false
            }
        }
    }

    // MARK: - Header + Sort Popover

    private var listHeader: some View {
        let z = sidebarStore.uiZoomScale
        return HStack(spacing: isEmbeddedInSidebar ? 8 : 10) {
            if isEmbeddedInSidebar {
                Text(sidebarStore.currentDestinationTitle)
                    .font(.system(size: 15 * z, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)

                Text("\(notes.count)")
                    .font(AppleNotesTheme.compactBadgeFont(scale: z))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(AppleNotesTheme.secondarySurface))

                Spacer(minLength: 4)

                if sidebarStore.isSearchActive {
                    Button(L10n.t("清除", "Clear")) {
                        appState.clearSearch()
                    }
                    .font(.system(size: 13 * z, weight: .semibold))
                    .foregroundStyle(sidebarStore.accessibleAccentColor)
                    .buttonStyle(.plain)
                }

                Button {
                    isSortPopoverPresented.toggle()
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 15.5 * z, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("排序与分组选项", "Sort & Grouping Options"))
                .popover(isPresented: $isSortPopoverPresented, arrowEdge: .bottom) {
                    SortOptionsPopover(appState: appState, folder: activeFolder)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sidebarStore.currentDestinationTitle)
                        .font(.system(size: 16.5 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                    Text(L10n.t("\(notes.count) 篇笔记", "\(notes.count) \(notes.count == 1 ? "Note" : "Notes")"))
                        .font(.system(size: 13 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }

                Spacer()

                Button {
                    isSortPopoverPresented.toggle()
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .font(.system(size: 18 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .help(L10n.t("排序与分组选项", "Sort & Grouping Options"))
                .popover(isPresented: $isSortPopoverPresented, arrowEdge: .bottom) {
                    SortOptionsPopover(appState: appState, folder: activeFolder)
                }
            }
        }
        .padding(.horizontal, isEmbeddedInSidebar ? 14 : 16)
        .padding(.top, isEmbeddedInSidebar ? 10 : 12)
        .padding(.bottom, isEmbeddedInSidebar ? 9 : 8)
    }

    private var embeddedTagFilterStrip: some View {
        let z = sidebarStore.uiZoomScale
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(sidebarStore.selectedTags.sorted(), id: \.self) { tag in
                    HStack(spacing: 4) {
                        Text("#\(tag)")
                            .font(.system(size: 13 * z, weight: .semibold))
                        Button {
                            appState.toggleTagFilter(tag)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10 * z, weight: .bold))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(sidebarStore.accentColor.opacity(0.16)))
                    .foregroundStyle(sidebarStore.accessibleAccentColor)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    // MARK: - Search Bar & Apple Notes Filter Chips

    private var searchAndFilterBar: some View {
        let z = sidebarStore.uiZoomScale
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14.5 * z))
                    .foregroundStyle(AppleNotesTheme.secondaryText)

                TextField(L10n.t("搜索", "Search"), text: $sidebarStore.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5 * z))
                    .focused($isSearchFieldFocused)

                if sidebarStore.isSearchActive {
                    Button {
                        appState.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14.5 * z))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8 * min(1.3, z))
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(AppleNotesTheme.secondarySurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .stroke(isSearchFieldFocused ? sidebarStore.accentColor.opacity(0.7) : Color.clear, lineWidth: 1.1)
            )

            // Search scope selector when searching inside a folder
            if sidebarStore.isSearchActive && isInFolderDestination, let folder = activeFolder {
                HStack(spacing: 6) {
                    scopePill(title: L10n.t("全部笔记", "All Notes"), selected: !sidebarStore.searchInCurrentFolderOnly, z: z) {
                        sidebarStore.searchInCurrentFolderOnly = false
                    }
                    scopePill(title: folder.name, selected: sidebarStore.searchInCurrentFolderOnly, z: z) {
                        sidebarStore.searchInCurrentFolderOnly = true
                    }
                    Spacer()
                }
            }

            // Apple Notes Filter Chips (shown when search is focused or filters active)
            if isSearchFieldFocused || sidebarStore.isSearchActive {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.quickFilterChips, id: \.filter) { chip in
                            let active = sidebarStore.activeSearchFilters.contains(chip.filter)
                            Button {
                                appState.toggleSearchFilter(chip.filter)
                            } label: {
                                Label(chip.label, systemImage: chip.icon)
                                    .font(.system(size: 13 * z, weight: active ? .semibold : .medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule()
                                            .fill(active ? sidebarStore.accentColor : AppleNotesTheme.secondarySurface)
                                    )
                                    .foregroundStyle(active ? sidebarStore.accentForegroundColor : AppleNotesTheme.primaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Active sidebar tag filters strip
            if !sidebarStore.selectedTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(sidebarStore.selectedTags.sorted(), id: \.self) { tag in
                            HStack(spacing: 4) {
                                Text("#\(tag)")
                                    .font(.system(size: 13 * z, weight: .semibold))
                                Button {
                                    appState.toggleTagFilter(tag)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10 * z, weight: .bold))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(sidebarStore.accentColor.opacity(0.18)))
                            .foregroundStyle(sidebarStore.accessibleAccentColor)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private func scopePill(title: String, selected: Bool, z: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5 * z, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(selected ? sidebarStore.accentColor.opacity(0.2) : AppleNotesTheme.secondarySurface)
                )
                .foregroundStyle(selected ? sidebarStore.accessibleAccentColor : AppleNotesTheme.secondaryText)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Multi-Select Batch Action Bar

    private var multiSelectBatchBar: some View {
        let z = sidebarStore.uiZoomScale
        return HStack(spacing: 10) {
            Text(L10n.t("已选 \(sidebarStore.selectedNoteIds.count) 项", "\(sidebarStore.selectedNoteIds.count) Selected"))
                .font(.system(size: 13.5 * z, weight: .semibold))
                .foregroundStyle(sidebarStore.accessibleAccentColor)

            Spacer()

            if sidebarStore.selectedDestination == .recentlyDeleted {
                Button {
                    appState.restoreSelectedNotes()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 14.5 * z))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help(L10n.t("恢复所选笔记", "Restore Selected Notes"))
            } else {
                Button {
                    appState.batchTogglePinSelected()
                } label: {
                    Image(systemName: "pin")
                        .font(.system(size: 14.5 * z))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help(L10n.t("置顶 / 取消置顶所选", "Pin / Unpin Selected"))

                WorkspacePopoverDropdown(
                    arrowEdge: .bottom,
                    minMenuWidth: 205
                ) { isOpen in
                    Image(systemName: "folder")
                        .font(.system(size: 14.5 * z))
                        .foregroundStyle(isOpen ? sidebarStore.accessibleAccentColor : AppleNotesTheme.primaryText)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isOpen ? sidebarStore.accentColor.opacity(0.16) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } content: { dismiss in
                    WorkspaceDropdownSectionHeader(L10n.t("将所选移动到", "Move Selected To"))
                    ForEach(sidebarStore.snapshot.folders) { folder in
                        WorkspaceDropdownRow(
                            title: folder.name,
                            systemImage: folder.icon.isEmpty ? "folder" : folder.icon,
                            accentColor: sidebarStore.accentColor
                        ) {
                            dismiss()
                            appState.moveSelectedNotes(toFolder: folder.id)
                        }
                    }
                }
                .help(L10n.t("将所选移动到文件夹", "Move Selected to Folder"))
            }

            Button(role: .destructive) {
                appState.deleteSelectedNotes()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14.5 * z))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .help(sidebarStore.selectedDestination == .recentlyDeleted ? L10n.t("永久删除", "Delete Permanently") : L10n.t("删除所选", "Delete Selected"))

            Button(L10n.t("完成", "Done")) {
                if let active = sidebarStore.selectedNoteId {
                    sidebarStore.selectedNoteIds = [active]
                } else {
                    sidebarStore.selectedNoteIds.removeAll()
                }
            }
            .font(.system(size: 13 * z, weight: .semibold))
            .buttonStyle(.plain)
            .workspacePointingHand()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(sidebarStore.accentColor.opacity(0.10))
    }

    // MARK: - Notes Scroll Content (Pinned + Date-Grouped Sections)

    @ViewBuilder
    private var notesScrollContent: some View {
        if notes.isEmpty {
            emptyStateView
        } else {
            let searchHitsByNoteId = sidebarStore.isSearchActive ? sidebarStore.searchResultsByNoteId : [:]
            let attachmentsById = Dictionary(
                sidebarStore.snapshot.attachments.visibleAttachments.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(groupedSections) { section in
                            Section {
                                if section.isPinnedSection && !isPinnedSectionExpanded {
                                    EmptyView()
                                } else {
                                    ForEach(section.notes) { note in
                                        noteRow(
                                            for: note,
                                            searchHit: searchHitsByNoteId[note.id],
                                            attachmentsById: attachmentsById
                                        )
                                    }
                                }
                            } header: {
                                sectionHeader(section)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: sidebarStore.selectedNoteId) { _, newId in
                    if let newId {
                        scrollProxy.scrollTo(newId, anchor: .center)
                    }
                }
            }
        }
    }

    private func sectionHeader(_ section: NoteListSection) -> some View {
        let z = sidebarStore.uiZoomScale
        return HStack(spacing: 6) {
            if section.isPinnedSection {
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        isPinnedSectionExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11 * z))
                            .foregroundStyle(sidebarStore.accentColor)
                        Text(section.title)
                            .font(.system(size: 12.5 * z, weight: .bold))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10 * z, weight: .bold))
                            .rotationEffect(.degrees(isPinnedSectionExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
            } else {
                Text(section.title)
                    .font(.system(size: 12.5 * z, weight: .bold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
            Spacer()
        }
        .padding(.horizontal, isEmbeddedInSidebar ? 14 : 16)
        .padding(.vertical, isEmbeddedInSidebar ? 6 : 7)
        .background(surfaceBackground.opacity(0.96))
    }

    private func noteRow(
        for note: NoteRowModel,
        searchHit: SearchResult?,
        attachmentsById: [UUID: Attachment]
    ) -> some View {
        let isSelected = sidebarStore.selectedNoteId == note.id || sidebarStore.selectedNoteIds.contains(note.id)
        let folderName: String? = {
            if case .folder = sidebarStore.selectedDestination, !sidebarStore.isSearchActive {
                return nil
            }
            return sidebarStore.snapshot.foldersById[note.folderId]?.name
        }()
        let thumbnailURL: URL? = {
            guard !note.isLocked,
                  let thumbId = note.thumbnailAttachmentId,
                  let thumb = attachmentsById[thumbId] else {
                return nil
            }
            return appState.attachmentStore.fileURL(for: thumb)
        }()

        return NoteListRowCard(
            note: note,
            isSelected: isSelected,
            accentColor: sidebarStore.accentColor,
            accessibleAccentColor: sidebarStore.accessibleAccentColor,
            accentHex: sidebarStore.snapshot.accentHex,
            folderName: folderName,
            searchResult: searchHit,
            thumbnailURL: thumbnailURL,
            sortOption: sidebarStore.activeSortOption,
            isCompact: isEmbeddedInSidebar,
            uiZoomScale: sidebarStore.uiZoomScale,
            isEnglish: l10n.isEnglish
        )
        .equatable()
        .padding(.horizontal, isEmbeddedInSidebar ? 6 : 8)
        .padding(.vertical, isEmbeddedInSidebar ? 1.5 : 2)
        .contentShape(Rectangle())
        .workspacePointingHand()
        .onTapGesture {
            selectNote(note, handleModifiers: true)
        }
        .draggable("note:\(note.id.uuidString)")
        .contextMenu {
            contextMenuItems(for: note)
        }
    }

    @ViewBuilder
    private func contextMenuItems(for note: NoteRowModel) -> some View {
        if note.isDeleted {
            Button {
                appState.restoreNote(noteId: note.id)
            } label: {
                Label(L10n.t("恢复笔记", "Restore Note"), systemImage: "arrow.uturn.backward")
            }
            Divider()
            Button(role: .destructive) {
                appState.deleteNote(noteId: note.id)
            } label: {
                Label(L10n.t("永久删除", "Delete Permanently"), systemImage: "trash.fill")
            }
        } else {
            Button {
                openWindow(id: "detached-note", value: note.id)
            } label: {
                Label(L10n.t("在新窗口中打开", "Open in New Window"), systemImage: "macwindow.badge.plus")
            }

            Divider()

            Button {
                appState.togglePin(noteId: note.id)
            } label: {
                Label(note.isPinned ? L10n.t("取消置顶", "Unpin Note") : L10n.t("置顶笔记", "Pin Note"), systemImage: note.isPinned ? "pin.slash" : "pin")
            }

            Button {
                appState.toggleLock(noteId: note.id)
            } label: {
                Label(note.isLocked ? L10n.t("移除锁定", "Remove Lock") : L10n.t("锁定笔记", "Lock Note"), systemImage: note.isLocked ? "lock.open" : "lock")
            }

            Button {
                appState.duplicateNote(noteId: note.id)
            } label: {
                Label(L10n.t("创建副本", "Duplicate Note"), systemImage: "doc.on.doc")
            }
            .disabled(note.isLocked)

            Menu {
                ForEach(sidebarStore.snapshot.folders) { folder in
                    Button {
                        appState.moveNote(noteId: note.id, toFolder: folder.id)
                    } label: {
                        Label(folder.name, systemImage: folder.icon)
                    }
                    .disabled(folder.id == note.folderId)
                }
            } label: {
                Label(L10n.t("移动到", "Move to"), systemImage: "folder")
            }

            Menu {
                ForEach(NoteExportFormat.allCases) { format in
                    Button(format.displayName) {
                        do {
                            if let resolved = try appState.hydrateNoteForAction(id: note.id) {
                                appState.exportNote(resolved, format: format)
                            }
                        } catch {
                            appState.showToast(L10n.t("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
                        }
                    }
                }
            } label: {
                Label(L10n.t("导出", "Export"), systemImage: "square.and.arrow.up")
            }
            .disabled(note.isLocked && !appState.isNoteUnlocked(note.id))

            Button {
                appState.copyDeepLink(for: note.id)
            } label: {
                Label(L10n.t("复制深度链接", "Copy Deep Link"), systemImage: "link")
            }

            Divider()

            Button(role: .destructive) {
                appState.deleteNote(noteId: note.id)
            } label: {
                Label(L10n.t("删除", "Delete"), systemImage: "trash")
            }
        }
    }

    // MARK: - Selection & Multi-Select Logic

    private func selectNote(_ note: NoteRowModel, handleModifiers: Bool) {
        let flags = handleModifiers ? NSEvent.modifierFlags : []
        if flags.contains(.command) {
            if sidebarStore.selectedNoteIds.contains(note.id) {
                sidebarStore.selectedNoteIds.remove(note.id)
                if sidebarStore.selectedNoteId == note.id {
                    sidebarStore.selectedNoteId = sidebarStore.selectedNoteIds.first
                }
            } else {
                sidebarStore.selectedNoteIds.insert(note.id)
                sidebarStore.selectedNoteId = note.id
            }
        } else if flags.contains(.shift), let anchorId = sidebarStore.selectedNoteId {
            let orderedIds = notes.map(\.id)
            if let start = orderedIds.firstIndex(of: anchorId),
               let end = orderedIds.firstIndex(of: note.id) {
                let range = min(start, end)...max(start, end)
                sidebarStore.selectedNoteIds = Set(orderedIds[range])
                sidebarStore.selectedNoteId = note.id
            } else {
                sidebarStore.selectedNoteId = note.id
                sidebarStore.selectedNoteIds = [note.id]
            }
        } else {
            sidebarStore.selectedNoteId = note.id
            sidebarStore.selectedNoteIds = [note.id]
        }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    // MARK: - Grouping Computation

    private var groupedSections: [NoteListSection] {
        let isEnglish = l10n.isEnglish
        if sidebarStore.isSearchActive {
            return [NoteListSection(id: "search", title: isEnglish ? "Top Hits" : "最佳匹配", notes: notes, isPinnedSection: false)]
        }

        let isDeleted = sidebarStore.selectedDestination == .recentlyDeleted
        let pinned = isDeleted ? [] : notes.filter(\.isPinned)
        let unpinned = isDeleted ? notes : notes.filter { !$0.isPinned }

        var sections: [NoteListSection] = []
        if !pinned.isEmpty {
            sections.append(NoteListSection(id: "pinned", title: isEnglish ? "Pinned" : "置顶", notes: pinned, isPinnedSection: true))
        }

        guard !unpinned.isEmpty else { return sections }

        let shouldGroupByDate = sidebarStore.groupByDate && sidebarStore.activeSortOption != .title && !isDeleted
        if !shouldGroupByDate {
            sections.append(NoteListSection(
                id: "notes",
                title: isDeleted ? (isEnglish ? "Deleted Notes" : "已删除笔记") : (isEnglish ? "Notes" : "笔记"),
                notes: unpinned,
                isPinnedSection: false
            ))
            return sections
        }

        let calendar = Calendar.current
        let now = Date()
        var buckets: [(id: String, title: String, notes: [NoteRowModel])] = []
        var bucketIndexById: [String: Int] = [:]

        for note in unpinned {
            let refDate = sidebarStore.activeSortOption == .dateCreated ? note.createdAt : note.updatedAt
            let (bucketId, bucketTitle) = dateBucket(for: refDate, calendar: calendar, now: now, isEnglish: isEnglish)
            if let idx = bucketIndexById[bucketId] {
                buckets[idx].notes.append(note)
            } else {
                bucketIndexById[bucketId] = buckets.count
                buckets.append((bucketId, bucketTitle, [note]))
            }
        }

        for bucket in buckets {
            sections.append(NoteListSection(id: bucket.id, title: bucket.title, notes: bucket.notes, isPinnedSection: false))
        }
        return sections
    }

    private func dateBucket(for date: Date, calendar: Calendar, now: Date, isEnglish: Bool) -> (String, String) {
        if calendar.isDateInToday(date) {
            return ("today", isEnglish ? "Today" : "今天")
        }
        if calendar.isDateInYesterday(date) {
            return ("yesterday", isEnglish ? "Yesterday" : "昨天")
        }
        if let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: now), date >= sevenDaysAgo {
            return ("prev7", isEnglish ? "Previous 7 Days" : "过去 7 天")
        }
        if let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now), date >= thirtyDaysAgo {
            return ("prev30", isEnglish ? "Previous 30 Days" : "过去 30 天")
        }
        let formatter = isEnglish ? Self.enMonthYearFormatter : Self.zhMonthYearFormatter
        let monthTitle = formatter.string(from: date)
        let comps = calendar.dateComponents([.year, .month], from: date)
        return ("month-\(comps.year ?? 0)-\(comps.month ?? 0)", monthTitle)
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        let z = sidebarStore.uiZoomScale
        let primaryInk = AppleNotesTheme.contrastingForeground(forAccentHex: sidebarStore.snapshot.accentHex)
        return VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle()
                    .fill(sidebarStore.accentColor.opacity(0.11))
                    .frame(width: 58 * z, height: 58 * z)
                Image(systemName: sidebarStore.isSearchActive ? "magnifyingglass" : "note.text")
                    .font(.system(size: 24 * z, weight: .light))
                    .foregroundStyle(sidebarStore.accentColor)
            }
            VStack(spacing: 4) {
                Text(sidebarStore.isSearchActive ? L10n.t("没有匹配的笔记", "No Matching Notes") : L10n.t("暂无笔记", "No Notes Yet"))
                    .font(.system(size: 15.5 * z, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                Text(
                    sidebarStore.isSearchActive
                        ? L10n.t("尝试放宽搜索关键词或清除当前筛选条件。", "Try broadening your search terms or clearing active filters.")
                        : L10n.t("记录想法、公式、表格与互联灵感。", "Capture thoughts, formulas, tables, and linked ideas.")
                )
                .font(.system(size: 12 * z))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 230)
            }
            if sidebarStore.isSearchActive || !sidebarStore.selectedTags.isEmpty {
                Button {
                    appState.clearSearch()
                    appState.clearTagFilters()
                } label: {
                    Text(L10n.t("清除搜索与筛选", "Clear Search & Filters"))
                        .font(.system(size: 12 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                                .strokeBorder(AexusTokens.hairline, lineWidth: 0.75)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.sm, showHoverBackground: true))
                .workspacePointingHand()
            } else if sidebarStore.selectedDestination != .recentlyDeleted {
                Button {
                    _ = appState.createNewNote()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 11.5 * z, weight: .semibold))
                        Text(L10n.t("新建笔记", "New Note"))
                            .font(.system(size: 12.5 * z, weight: .semibold))
                    }
                    .foregroundStyle(primaryInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(sidebarStore.accentColor, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.md))
                .workspacePointingHand()
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private static var quickFilterChips: [(filter: SearchFilter, label: String, icon: String)] {
        [
            (.locked, L10n.t("已锁定", "Locked"), "lock.fill"),
            (.checklists, L10n.t("待办清单", "Checklists"), "checklist"),
            (.attachments, L10n.t("附件", "Attachments"), "paperclip"),
            (.tables, L10n.t("表格", "Tables"), "tablecells"),
            (.drawings, L10n.t("手绘", "Drawings"), "scribble"),
            (.links, L10n.t("链接", "Links"), "link"),
            (.math, L10n.t("公式", "Math"), "function"),
            (.pinned, L10n.t("已置顶", "Pinned"), "pin.fill")
        ]
    }

    private static let zhMonthYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh-Hans")
        df.dateFormat = "yyyy年M月"
        return df
    }()

    private static let enMonthYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en")
        df.dateFormat = "MMMM yyyy"
        return df
    }()
}

// MARK: - Note List Section Model

private struct NoteListSection: Identifiable {
    let id: String
    let title: String
    let notes: [NoteRowModel]
    let isPinnedSection: Bool
}

// MARK: - Note List Row Card

private struct NoteListRowCard: View, Equatable {
    let note: NoteRowModel
    let isSelected: Bool
    let accentColor: Color
    let accessibleAccentColor: Color
    let accentHex: String
    let folderName: String?
    let searchResult: SearchResult?
    let thumbnailURL: URL?
    let sortOption: NoteSortOption
    var isCompact: Bool = false
    var uiZoomScale: CGFloat = 1.0
    let isEnglish: Bool

    @State private var isHovered: Bool = false

    static func == (lhs: NoteListRowCard, rhs: NoteListRowCard) -> Bool {
        lhs.note.id == rhs.note.id
            && lhs.note.title == rhs.note.title
            && lhs.note.snippet == rhs.note.snippet
            && lhs.note.updatedAt == rhs.note.updatedAt
            && lhs.note.createdAt == rhs.note.createdAt
            && lhs.note.isPinned == rhs.note.isPinned
            && lhs.note.isLocked == rhs.note.isLocked
            && lhs.note.isQuickNote == rhs.note.isQuickNote
            && lhs.note.isDeleted == rhs.note.isDeleted
            && lhs.note.deletedAt == rhs.note.deletedAt
            && lhs.note.tags == rhs.note.tags
            && lhs.note.hasChecklist == rhs.note.hasChecklist
            && lhs.note.hasTables == rhs.note.hasTables
            && lhs.note.hasMath == rhs.note.hasMath
            && lhs.note.hasLinks == rhs.note.hasLinks
            && lhs.note.hasAttachments == rhs.note.hasAttachments
            && lhs.note.hasSketches == rhs.note.hasSketches
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
            && lhs.folderName == rhs.folderName
            && lhs.searchResult == rhs.searchResult
            && lhs.thumbnailURL == rhs.thumbnailURL
            && lhs.sortOption == rhs.sortOption
            && lhs.isCompact == rhs.isCompact
            && lhs.uiZoomScale == rhs.uiZoomScale
            && lhs.isEnglish == rhs.isEnglish
    }

    private var titleFontSize: CGFloat {
        (isCompact ? 14.0 : 14.5) * uiZoomScale
    }

    private var metaFontSize: CGFloat {
        (isCompact ? 12.0 : 12.5) * uiZoomScale
    }

    private var badgeFontSize: CGFloat {
        (isCompact ? 11.0 : 11.5) * uiZoomScale
    }

    var body: some View {
        HStack(alignment: .top, spacing: isCompact ? 10 : 12) {
            VStack(alignment: .leading, spacing: isCompact ? 4 : 5) {
                // Title line
                HStack(spacing: 5) {
                    if note.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: (isCompact ? 12 : 12.5) * uiZoomScale, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                    Text(note.title.isEmpty ? (isEnglish ? "New Note" : "新建笔记") : note.title)
                        .font(.system(size: titleFontSize, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if note.isQuickNote {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: (isCompact ? 11 : 11.5) * uiZoomScale))
                            .foregroundStyle(accentColor.opacity(0.85))
                    }
                }

                // Date + Snippet / Highlighted Search Snippet
                HStack(spacing: 6) {
                    Text(compactDateString(for: sortOption == .dateCreated ? note.createdAt : note.updatedAt))
                        .font(.system(size: metaFontSize, weight: .regular))
                        .foregroundStyle(AppleNotesTheme.primaryText.opacity(0.75))
                        .fixedSize()

                    if note.isLocked {
                        Text(isEnglish ? "Locked" : "已锁定")
                            .font(.system(size: metaFontSize, weight: .regular).italic())
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    } else if let hit = searchResult, !hit.highlightedSnippet.isEmpty {
                        Text(attributedHighlight(hit.highlightedSnippet, accent: accentColor))
                            .font(.system(size: metaFontSize, weight: .regular))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    } else {
                        Text(note.snippet.isEmpty ? (isEnglish ? "No additional text" : "无其他文本") : note.snippet)
                            .font(.system(size: metaFontSize, weight: .regular))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    }
                }

                // Bottom metadata badges (folder / tags / deleted countdown / feature icons)
                if shouldShowMetadataRow {
                    HStack(spacing: isCompact ? 6 : 7) {
                        if let folderName {
                            HStack(spacing: 4) {
                                Image(systemName: "folder")
                                    .font(.system(size: (isCompact ? 11 : 11.5) * uiZoomScale))
                                Text(folderName)
                                    .font(.system(size: badgeFontSize))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                        }

                        if note.isDeleted, let deletedAt = note.deletedAt {
                            let elapsed = Calendar.current.dateComponents([.day], from: deletedAt, to: Date()).day ?? 0
                            let remaining = max(0, 30 - elapsed)
                            Text(isEnglish ? "\(remaining)d left" : "剩余 \(remaining) 天")
                                .font(.system(size: badgeFontSize, weight: .semibold))
                                .foregroundStyle(.orange)
                        }

                        if !note.isLocked {
                            ForEach(note.tags.prefix(isCompact ? 1 : 2), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.system(size: badgeFontSize, weight: .semibold))
                                    .foregroundStyle(accessibleAccentColor)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            HStack(spacing: isCompact ? 4 : 5) {
                                if note.hasChecklist {
                                    Image(systemName: "checklist")
                                }
                                if note.hasTables {
                                    Image(systemName: "tablecells")
                                }
                                if note.hasMath {
                                    Image(systemName: "function")
                                }
                                if note.hasLinks {
                                    Image(systemName: "link")
                                }
                                if note.hasAttachments || note.hasSketches {
                                    Image(systemName: "paperclip")
                                }
                            }
                            .font(.system(size: (isCompact ? 11 : 11.5) * uiZoomScale))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        }
                    }
                    .padding(.top, 1)
                }
            }

            if let thumbnailURL {
                NoteRowThumbnail(url: thumbnailURL, size: isCompact ? 42 : 50)
            }
        }
        .padding(.horizontal, isCompact ? 10 : 12)
        .padding(.vertical, (isCompact ? 9 : 10.5) * min(1.3, uiZoomScale))
        .background(
            RoundedRectangle(cornerRadius: isCompact ? 8.5 : 9.5, style: .continuous)
                .fill(
                    isSelected
                        ? (isCompact
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : AppleNotesTheme.noteSelectionFill(accent: accentColor, isFocused: true))
                        : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: isCompact ? 8.5 : 9.5, style: .continuous)
                .stroke(
                    isSelected
                        ? (isCompact
                            ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor)
                            : AppleNotesTheme.selectionBorder(accent: accentColor))
                        : Color.clear,
                    lineWidth: 1
                )
        )
        .onHover { isHovered = $0 }
    }

    private var shouldShowMetadataRow: Bool {
        folderName != nil
            || note.isDeleted
            || (!note.isLocked && (!note.tags.isEmpty || note.hasChecklist || note.hasTables || note.hasMath || note.hasLinks || note.hasAttachments || note.hasSketches))
    }

    private func compactDateString(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return (isEnglish ? Self.enTimeFormatter : Self.zhTimeFormatter).string(from: date)
        }
        if cal.isDateInYesterday(date) {
            return isEnglish ? "Yesterday" : "昨天"
        }
        if let weekAgo = cal.date(byAdding: .day, value: -7, to: Date()), date >= weekAgo {
            return (isEnglish ? Self.enWeekdayFormatter : Self.zhWeekdayFormatter).string(from: date)
        }
        return (isEnglish ? Self.enShortDateFormatter : Self.zhShortDateFormatter).string(from: date)
    }

    private func attributedHighlight(_ raw: String, accent: Color) -> AttributedString {
        var result = AttributedString()
        let parts = raw.components(separatedBy: "<mark>")
        for (idx, part) in parts.enumerated() {
            if idx == 0 {
                result.append(AttributedString(part))
            } else {
                let sub = part.components(separatedBy: "</mark>")
                if let matched = sub.first {
                    var highlighted = AttributedString(matched)
                    highlighted.foregroundColor = AppleNotesTheme.primaryText
                    highlighted.backgroundColor = accent.opacity(0.28)
                    highlighted.font = .system(size: metaFontSize, weight: .semibold)
                    result.append(highlighted)
                }
                if sub.count > 1 {
                    result.append(AttributedString(sub.dropFirst().joined(separator: "</mark>")))
                }
            }
        }
        return result
    }

    private static let zhTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh-Hans")
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    private static let enTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en")
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    private static let zhWeekdayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh-Hans")
        df.dateFormat = "EEEE"
        return df
    }()

    private static let enWeekdayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en")
        df.dateFormat = "EEEE"
        return df
    }()

    private static let zhShortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh-Hans")
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    private static let enShortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en")
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()
}

// MARK: - Thumbnail Loader

private struct NoteRowThumbnailTaskKey: Equatable {
    let url: URL
    let revision: UInt64
}

private struct NoteRowThumbnail: View {
    let url: URL
    var size: CGFloat = 44
    @State private var asyncImage: NSImage?
    @State private var thumbnailRevision: UInt64 = 0

    var body: some View {
        let request = NoteRowThumbnailTaskKey(url: url, revision: thumbnailRevision)
        let resolvedImage = asyncImage ?? AexusRenderCache.shared.peekThumbnail(for: url, maxPixelSize: 120)
        Group {
            if let resolvedImage {
                Image(nsImage: resolvedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    AppleNotesTheme.secondarySurface
                    Image(systemName: "photo")
                        .font(.system(size: size < 40 ? 11 : 14))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
        )
        .onReceive(NotificationCenter.default.publisher(
            for: AexusRenderCache.didInvalidateNotification, object: AexusRenderCache.shared
        )) { notification in
            guard let invalidation = notification.userInfo?[AexusRenderCache.invalidationUserInfoKey] as? AexusRenderCache.Invalidation,
                  invalidation.affects(url) else { return }
            thumbnailRevision &+= 1
        }
        .task(id: request) {
            guard !Task.isCancelled, thumbnailRevision == request.revision else { return }
            if let warm = AexusRenderCache.shared.cachedThumbnail(for: request.url, maxPixelSize: 120) {
                asyncImage = warm
                return
            }
            let loaded = await AexusRenderCache.shared.thumbnailAsync(for: request.url, maxPixelSize: 120)
            guard !Task.isCancelled, thumbnailRevision == request.revision else { return }
            asyncImage = loaded
        }
    }
}

// MARK: - Per-Folder Sort Popover

private struct SortOptionsPopover: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    let folder: Folder?
    @ObservedObject private var l10n = AexusLocalization.shared

    init(appState: AppState, folder: Folder?) {
        self.appState = appState
        self.folder = folder
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private func localizedSortName(_ option: NoteSortOption) -> String {
        switch option {
        case .manual: return L10n.t("手动排序", "Manual Order")
        case .dateEdited: return L10n.t("修改日期", "Date Edited")
        case .dateCreated: return L10n.t("创建日期", "Date Created")
        case .title: return L10n.t("标题", "Title")
        }
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 12) {
            Text(folder.map { L10n.t("排序“\($0.name)”", "Sort \"\($0.name)\"") } ?? L10n.t("笔记排序", "Sort Notes"))
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                if let folder {
                    let defaultName = localizedSortName(appState.settings.defaultSort)
                    sortRow(
                        title: L10n.t("默认（\(defaultName)）", "Default (\(defaultName))"),
                        isSelected: folder.sortPreference == nil
                    ) {
                        appState.setFolderSortPreference(folderId: folder.id, sort: nil)
                    }
                    Divider().padding(.vertical, 2)
                }

                ForEach(NoteSortOption.allCases, id: \.self) { option in
                    let isSelected: Bool = {
                        if let folder {
                            return folder.sortPreference == option
                        }
                        return appState.settings.defaultSort == option
                    }()
                    sortRow(title: localizedSortName(option), isSelected: isSelected) {
                        if let folder {
                            appState.setFolderSortPreference(folderId: folder.id, sort: option)
                        } else {
                            appState.settings.defaultSort = option
                        }
                    }
                }
            }

            if appState.activeSortOption != .manual {
                Divider()

                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.t("顺序", "Order"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 3) {
                        ForEach([SortDirection.ascending, SortDirection.descending], id: \.self) { direction in
                            let isChosen = appState.settings.sortDirection == direction
                            let label: String = {
                                if direction == .ascending {
                                    return appState.activeSortOption == .title ? "A → Z" : L10n.t("最早优先", "Oldest First")
                                }
                                return appState.activeSortOption == .title ? "Z → A" : L10n.t("最新优先", "Newest First")
                            }()
                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    appState.settings.sortDirection = direction
                                }
                            } label: {
                                Text(label)
                                    .font(.system(size: 12, weight: isChosen ? .semibold : .medium))
                                    .foregroundStyle(isChosen ? appState.accentForegroundColor : AppleNotesTheme.primaryText)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 4.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                            .fill(isChosen ? appState.accentColor : Color.clear)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 5.5, showHoverBackground: !isChosen))
                            .workspacePointingHand()
                        }
                    }
                    .padding(2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(AexusTokens.subtleControlFill)
                    )
                }
            }

            Divider()

            Toggle(L10n.t("按日期分组", "Group by Date"), isOn: $appState.settings.groupByDate)
                .font(.system(size: 12.5))
                .workspacePointingHand()
        }
        .padding(14)
        .frame(width: 240)
    }

    private func sortRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appState.accentColor)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                    .fill(isSelected ? appState.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !isSelected))
        .workspacePointingHand()
    }
}
