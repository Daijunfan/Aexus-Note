import SwiftUI
import AppKit
import AexusCore
import AexusWorkspace

/// Authentic macOS Apple Notes middle notes list column featuring Search (`⌥⌘F`) with filter chips,
/// Pinned + Date-grouped sections, per-folder Sort popover, thumbnails, lock badges, multi-select batch bar,
/// drag-and-drop, full context menus, and double-click to open in a detached window.
public struct NotesListView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    public let isEmbeddedInSidebar: Bool
    @Environment(\.openWindow) private var openWindow

    @FocusState private var isSearchFieldFocused: Bool
    @State private var isSortPopoverPresented: Bool = false
    @State private var isPinnedSectionExpanded: Bool = true
    @State private var isCategoryTasksExpanded: Bool = true

    public init(appState: AppState, isEmbeddedInSidebar: Bool = false) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self.isEmbeddedInSidebar = isEmbeddedInSidebar
    }

    private var surfaceBackground: Color {
        isEmbeddedInSidebar ? AppleNotesTheme.sidebarBackground : AppleNotesTheme.notesListBackground
    }

    private var notes: [Note] {
        sidebarStore.snapshot.displayedFullNotes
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

    private var activeTaskCategory: TaskCategory? {
        if case .taskCategory(let id) = sidebarStore.selectedDestination {
            return sidebarStore.snapshot.taskCategories.first(where: { $0.id == id })
        }
        return nil
    }

    private var activeCategoryTasks: [IndexedNoteTask] {
        guard case .taskCategory(let id) = sidebarStore.selectedDestination else { return [] }
        return appState.indexedTasks
            .filter { $0.categoryId == id }
            .sorted { lhs, rhs in
                if lhs.isChecked != rhs.isChecked { return !lhs.isChecked && rhs.isChecked }
                if let ld = lhs.dueDate, let rd = rhs.dueDate, ld != rd { return ld < rd }
                if (lhs.dueDate != nil) != (rhs.dueDate != nil) { return lhs.dueDate != nil }
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                return lhs.sortOrder < rhs.sortOrder
            }
    }

    public var body: some View {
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
            if let category = activeTaskCategory {
                HairlineDivider(axis: .horizontal)
                categoryTasksQuickViewStrip(category: category, tasks: activeCategoryTasks)
            }
            HairlineDivider(axis: .horizontal)
            notesScrollContent
        }
        .background(surfaceBackground)
        .onChange(of: sidebarStore.searchFocusToken) { _, _ in
            guard !(sidebarStore.activeSidebarTab == .search && sidebarStore.isSidebarPanelExpanded) else { return }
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
                    Button("Clear") {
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
                .help("Sort & Grouping Options")
                .popover(isPresented: $isSortPopoverPresented, arrowEdge: .bottom) {
                    SortOptionsPopover(appState: appState, folder: activeFolder)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sidebarStore.currentDestinationTitle)
                        .font(.system(size: 16.5 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                    Text("\(notes.count) \(notes.count == 1 ? "Note" : "Notes")")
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
                .help("Sort & Grouping Options")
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

                TextField("Search", text: $sidebarStore.searchQuery)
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
                    scopePill(title: "All Notes", selected: !sidebarStore.searchInCurrentFolderOnly, z: z) {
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
            Text("\(sidebarStore.selectedNoteIds.count) Selected")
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
                .help("Restore Selected Notes")
            } else {
                Button {
                    appState.batchTogglePinSelected()
                } label: {
                    Image(systemName: "pin")
                        .font(.system(size: 14.5 * z))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help("Pin / Unpin Selected")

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
                    WorkspaceDropdownSectionHeader("Move Selected To")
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
                .help("Move Selected to Folder")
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
            .help(sidebarStore.selectedDestination == .recentlyDeleted ? "Delete Permanently" : "Delete Selected")

            Button("Done") {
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

    // MARK: - Category Tasks Quick-View Strip

    private func categoryTasksQuickViewStrip(category: TaskCategory, tasks: [IndexedNoteTask]) -> some View {
        let z = sidebarStore.uiZoomScale
        let catColor = Color(hex: category.colorHex)
        let incompleteCount = tasks.filter { !$0.isChecked }.count

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    isCategoryTasksExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10 * z, weight: .bold))
                        .rotationEffect(.degrees(isCategoryTasksExpanded ? 90 : 0))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .frame(width: 12)

                    Image(systemName: category.icon.isEmpty ? "folder.badge.gearshape" : category.icon)
                        .font(.system(size: 11.5 * z, weight: .semibold))
                        .foregroundStyle(catColor)

                    Text("Category Tasks")
                        .font(.system(size: 12 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)

                    Spacer(minLength: 4)

                    Text("\(incompleteCount)/\(tasks.count)")
                        .font(.system(size: 11 * z, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(catColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(catColor.opacity(0.14), in: Capsule(style: .continuous))
                }
                .padding(.horizontal, isEmbeddedInSidebar ? 12 : 14)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()

            if isCategoryTasksExpanded {
                if tasks.isEmpty {
                    Text("No tasks in \"\(category.name)\" yet.")
                        .font(.system(size: 12 * z))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(tasks) { task in
                                categoryTaskRow(task: task, categoryColor: catColor, z: z)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                    }
                    .frame(maxHeight: 220)
                }
            }
        }
        .background(AppleNotesTheme.secondarySurface.opacity(0.45))
    }

    private func categoryTaskRow(task: IndexedNoteTask, categoryColor: Color, z: CGFloat) -> some View {
        let now = Date()
        let startOfToday = Calendar.current.startOfDay(for: now)
        let isOverdue: Bool = {
            guard !task.isChecked, let due = task.dueDate else { return false }
            return task.hasTime ? (due < now) : (due < startOfToday)
        }()

        return HStack(alignment: .top, spacing: 8) {
            Button {
                appState.toggleIndexedTask(task)
            } label: {
                Image(systemName: task.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14 * z, weight: .medium))
                    .foregroundStyle(
                        task.isChecked
                            ? categoryColor
                            : (task.priority != .none ? Color(hex: task.priority.colorHex) : categoryColor.opacity(0.75))
                    )
                    .padding(.top, 1.5)
            }
            .buttonStyle(.plain)
            .workspacePointingHand()

            Button {
                appState.openTaskInNote(task)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(task.title.isEmpty ? "Untitled Task" : task.title)
                            .font(.system(size: 12.5 * z, weight: .medium))
                            .foregroundStyle(task.isChecked ? AppleNotesTheme.tertiaryText : AppleNotesTheme.primaryText)
                            .strikethrough(task.isChecked)
                            .lineLimit(2)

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

                    HStack(spacing: 6) {
                        Text(task.noteTitle.isEmpty ? "New Note" : task.noteTitle)
                            .font(.system(size: 11 * z))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .lineLimit(1)

                        if let due = task.dueDate {
                            Text(Self.formatTaskDueDate(due, hasTime: task.hasTime))
                                .font(.system(size: 10.5 * z, weight: .medium))
                                .foregroundStyle(isOverdue ? Color.red : AppleNotesTheme.secondaryText)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(AppleNotesTheme.notesListBackground.opacity(0.65))
        )
    }

    private static let taskDueDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    private static let taskDueDateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    private static func formatTaskDueDate(_ date: Date, hasTime: Bool) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            if hasTime {
                let tf = DateFormatter()
                tf.dateFormat = "HH:mm"
                return "Today \(tf.string(from: date))"
            }
            return "Today"
        }
        if cal.isDateInTomorrow(date) {
            return "Tomorrow"
        }
        return hasTime ? taskDueDateTimeFormatter.string(from: date) : taskDueDateFormatter.string(from: date)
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
                    isPinnedSectionExpanded.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11.5 * z))
                            .foregroundStyle(sidebarStore.accentColor)
                        Text(section.title)
                            .font(.system(size: 13 * z, weight: .bold))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5 * z, weight: .bold))
                            .rotationEffect(.degrees(isPinnedSectionExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text(section.title)
                    .font(.system(size: 13 * z, weight: .bold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
            Spacer()
        }
        .padding(.horizontal, isEmbeddedInSidebar ? 14 : 16)
        .padding(.vertical, isEmbeddedInSidebar ? 6 : 7)
        .background(surfaceBackground.opacity(0.96))
    }

    private func noteRow(
        for note: Note,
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
            uiZoomScale: sidebarStore.uiZoomScale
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
    private func contextMenuItems(for note: Note) -> some View {
        if note.isDeleted {
            Button {
                appState.restoreNote(noteId: note.id)
            } label: {
                Label("Restore Note", systemImage: "arrow.uturn.backward")
            }
            Divider()
            Button(role: .destructive) {
                appState.deleteNote(noteId: note.id)
            } label: {
                Label("Delete Permanently", systemImage: "trash.fill")
            }
        } else {
            Button {
                openWindow(id: "detached-note", value: note.id)
            } label: {
                Label("Open in New Window", systemImage: "macwindow.badge.plus")
            }

            Divider()

            Button {
                appState.togglePin(noteId: note.id)
            } label: {
                Label(note.isPinned ? "Unpin Note" : "Pin Note", systemImage: note.isPinned ? "pin.slash" : "pin")
            }

            Button {
                appState.toggleLock(noteId: note.id)
            } label: {
                Label(note.isLocked ? "Remove Lock" : "Lock Note", systemImage: note.isLocked ? "lock.open" : "lock")
            }

            Button {
                appState.duplicateNote(noteId: note.id)
            } label: {
                Label("Duplicate Note", systemImage: "doc.on.doc")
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
                Label("Move to", systemImage: "folder")
            }

            Menu {
                ForEach(NoteExportFormat.allCases) { format in
                    Button(format.displayName) {
                        if let resolved = appState.note(for: note.id) {
                            appState.exportNote(resolved, format: format)
                        }
                    }
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(note.isLocked && !appState.isNoteUnlocked(note.id))

            Button {
                appState.copyDeepLink(for: note.id)
            } label: {
                Label("Copy Deep Link", systemImage: "link")
            }

            Divider()

            Button(role: .destructive) {
                appState.deleteNote(noteId: note.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: - Selection & Multi-Select Logic

    private func selectNote(_ note: Note, handleModifiers: Bool) {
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
        if sidebarStore.isSearchActive {
            return [NoteListSection(id: "search", title: "Top Hits", notes: notes, isPinnedSection: false)]
        }

        let isDeleted = sidebarStore.selectedDestination == .recentlyDeleted
        let pinned = isDeleted ? [] : notes.filter(\.isPinned)
        let unpinned = isDeleted ? notes : notes.filter { !$0.isPinned }

        var sections: [NoteListSection] = []
        if !pinned.isEmpty {
            sections.append(NoteListSection(id: "pinned", title: "Pinned", notes: pinned, isPinnedSection: true))
        }

        guard !unpinned.isEmpty else { return sections }

        let shouldGroupByDate = sidebarStore.groupByDate && sidebarStore.activeSortOption != .title && !isDeleted
        if !shouldGroupByDate {
            sections.append(NoteListSection(
                id: "notes",
                title: isDeleted ? "Deleted Notes" : "Notes",
                notes: unpinned,
                isPinnedSection: false
            ))
            return sections
        }

        let calendar = Calendar.current
        let now = Date()
        var buckets: [(id: String, title: String, notes: [Note])] = []
        var bucketIndexById: [String: Int] = [:]

        for note in unpinned {
            let refDate = sidebarStore.activeSortOption == .dateCreated ? note.createdAt : note.updatedAt
            let (bucketId, bucketTitle) = dateBucket(for: refDate, calendar: calendar, now: now)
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

    private func dateBucket(for date: Date, calendar: Calendar, now: Date) -> (String, String) {
        if calendar.isDateInToday(date) {
            return ("today", "Today")
        }
        if calendar.isDateInYesterday(date) {
            return ("yesterday", "Yesterday")
        }
        if let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: now), date >= sevenDaysAgo {
            return ("prev7", "Previous 7 Days")
        }
        if let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now), date >= thirtyDaysAgo {
            return ("prev30", "Previous 30 Days")
        }
        let monthTitle = Self.monthYearFormatter.string(from: date)
        return ("month-\(monthTitle)", monthTitle)
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        let z = sidebarStore.uiZoomScale
        return VStack(spacing: 12) {
            Spacer()
            Image(systemName: sidebarStore.isSearchActive ? "magnifyingglass" : "note.text")
                .font(.system(size: 38 * z, weight: .light))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
            Text(sidebarStore.isSearchActive ? "No Matching Notes" : "No Notes")
                .font(.system(size: 16 * z, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)
            if sidebarStore.isSearchActive || !sidebarStore.selectedTags.isEmpty {
                Button("Clear Search & Filters") {
                    appState.clearSearch()
                    appState.clearTagFilters()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            } else if sidebarStore.selectedDestination != .recentlyDeleted {
                Button("New Note") {
                    _ = appState.createNewNote()
                }
                .buttonStyle(.borderedProminent)
                .tint(sidebarStore.accentColor)
                .controlSize(.regular)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private static let quickFilterChips: [(filter: SearchFilter, label: String, icon: String)] = [
        (.locked, "Locked", "lock.fill"),
        (.checklists, "Checklists", "checklist"),
        (.attachments, "Attachments", "paperclip"),
        (.tables, "Tables", "tablecells"),
        (.drawings, "Drawings", "scribble"),
        (.links, "Links", "link"),
        (.math, "Math", "function"),
        (.pinned, "Pinned", "pin.fill")
    ]

    private static let monthYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMMM yyyy"
        return df
    }()
}

// MARK: - Note List Section Model

private struct NoteListSection: Identifiable {
    let id: String
    let title: String
    let notes: [Note]
    let isPinnedSection: Bool
}

// MARK: - Note List Row Card

private struct NoteListRowCard: View, Equatable {
    let note: Note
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
    }

    private var titleFontSize: CGFloat {
        (isCompact ? 16.5 : 17.0) * uiZoomScale
    }

    private var metaFontSize: CGFloat {
        (isCompact ? 14.0 : 14.5) * uiZoomScale
    }

    private var badgeFontSize: CGFloat {
        (isCompact ? 13.0 : 13.5) * uiZoomScale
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
                    Text(note.title.isEmpty ? "New Note" : note.title)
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
                        Text("Locked")
                            .font(.system(size: metaFontSize, weight: .regular).italic())
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    } else if let hit = searchResult, !hit.highlightedSnippet.isEmpty {
                        Text(attributedHighlight(hit.highlightedSnippet, accent: accentColor))
                            .font(.system(size: metaFontSize, weight: .regular))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    } else {
                        Text(note.snippet.isEmpty ? "No additional text" : note.snippet)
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
                            Text("\(remaining)d left")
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
            return Self.timeFormatter.string(from: date)
        }
        if cal.isDateInYesterday(date) {
            return "Yesterday"
        }
        if let weekAgo = cal.date(byAdding: .day, value: -7, to: Date()), date >= weekAgo {
            return Self.weekdayFormatter.string(from: date)
        }
        return Self.shortDateFormatter.string(from: date)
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

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    private static let weekdayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "EEEE"
        return df
    }()

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()
}

// MARK: - Thumbnail Loader

private struct NoteRowThumbnail: View {
    let url: URL
    var size: CGFloat = 44
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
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
        .task(id: url) {
            let loaded = await Task.detached(priority: .utility) { () -> NSImage? in
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                return NSImage(contentsOf: url)
            }.value
            image = loaded
        }
    }
}

// MARK: - Per-Folder Sort Popover

private struct SortOptionsPopover: View {
    @ObservedObject var appState: AppState
    let folder: Folder?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(folder.map { "Sort \"\($0.name)\"" } ?? "Sort Notes")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                if let folder {
                    sortRow(
                        title: "Default (\(appState.settings.defaultSort.displayName))",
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
                    sortRow(title: option.displayName, isSelected: isSelected) {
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
                    Text("Order")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 3) {
                        ForEach([SortDirection.ascending, SortDirection.descending], id: \.self) { direction in
                            let isChosen = appState.settings.sortDirection == direction
                            let label: String = {
                                if direction == .ascending {
                                    return appState.activeSortOption == .title ? "A → Z" : "Oldest First"
                                }
                                return appState.activeSortOption == .title ? "Z → A" : "Newest First"
                            }()
                            Button {
                                withAnimation(.snappy(duration: 0.18)) {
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
                            .buttonStyle(.plain)
                            .workspacePointingHand()
                        }
                    }
                    .padding(2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(AppleNotesTheme.secondarySurface)
                    )
                }
            }

            Divider()

            Toggle("Group by Date", isOn: $appState.settings.groupByDate)
                .font(.system(size: 12.5))
        }
        .padding(14)
        .frame(width: 240)
    }

    private func sortRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appState.accentColor)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isSelected ? appState.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
    }
}
