import SwiftUI
import AexusCore

/// Dedicated VS Code-style Search sidebar panel paired with luminous macOS Light Paper styling.
/// Decoupled from `AppState` broad broadcasts via `SidebarStore`, with zero-lag `Button` selection,
/// pure `Equatable` rows, auto-focused FTS5 + OCR search, interactive filter chips, active-folder scope,
/// and high-contrast `<mark>` highlighted snippets.
public struct SearchSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @Environment(\.openWindow) private var openWindow
    @FocusState private var isSearchFieldFocused: Bool
    @State private var isFiltersExpanded: Bool = false
    @State private var keyboardResultIndex: Int = 0

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var activeFolder: Folder? {
        if case .folder(let folderId) = sidebarStore.selectedDestination {
            return sidebarStore.snapshot.foldersById[folderId]
        }
        return nil
    }

    private var pinnedSuggestions: [NoteRowModel] {
        Array(sidebarStore.snapshot.pinnedNotes.prefix(3))
    }

    private var recentSuggestions: [NoteRowModel] {
        let pinnedIds = Set(pinnedSuggestions.map(\.id))
        let primary = sidebarStore.snapshot.displayedNotes.filter { !$0.isDeleted && !pinnedIds.contains($0.id) }
        if !primary.isEmpty {
            return Array(primary.prefix(5))
        }
        return Array(
            sidebarStore.snapshot.directNotesByFolder.values
                .flatMap { $0 }
                .filter { !$0.isDeleted && !pinnedIds.contains($0.id) }
                .sorted { $0.updatedAt > $1.updatedAt }
                .prefix(5)
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            panelHeader
            searchControlsSection
            HairlineDivider(axis: .horizontal)
            resultsArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .onAppear {
            focusSearchFieldIfRequested()
        }
        .onChange(of: sidebarStore.searchFocusToken) { _, _ in
            focusSearchFieldIfRequested()
        }
        .onChange(of: sidebarStore.shouldFocusSearchField) { _, shouldFocus in
            if shouldFocus {
                focusSearchFieldIfRequested()
            }
        }
    }

    // MARK: - Header

    private var panelHeader: some View {
        let z = sidebarStore.uiZoomScale
        return HStack(spacing: 8) {
            Text("SEARCH")
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer()

            if sidebarStore.isSearchActive {
                Button {
                    appState.clearSearch()
                } label: {
                    Text("Clear")
                        .font(.system(size: 13 * z, weight: .semibold))
                        .foregroundStyle(sidebarStore.accessibleAccentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule()
                                .fill(AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor))
                        )
                }
                .buttonStyle(.plain)
                .help("Clear search query and active filters")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: round(58 * min(1.3, z)))
    }

    // MARK: - Search Input, Scope Toggle & Filter Chips

    private var searchControlsSection: some View {
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex
        let z = sidebarStore.uiZoomScale

        return VStack(alignment: .leading, spacing: 11) {
            // Rounded search field
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15 * z, weight: .medium))
                    .foregroundStyle(
                        isSearchFieldFocused || sidebarStore.isSearchActive
                            ? accentColor
                            : AppleNotesTheme.secondaryText
                    )

                TextField("Search notes, #tags, OCR…", text: $sidebarStore.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5 * z))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .focused($isSearchFieldFocused)
                    .onSubmit {
                        openHighlightedSearchResult()
                    }
                    .onKeyPress(.downArrow) {
                        moveSearchResultHighlight(delta: 1)
                    }
                    .onKeyPress(.upArrow) {
                        moveSearchResultHighlight(delta: -1)
                    }
                    .onKeyPress(.escape) {
                        if sidebarStore.isSearchActive {
                            appState.clearSearch()
                            return .handled
                        }
                        return .ignored
                    }

                if !sidebarStore.searchQuery.isEmpty {
                    Button {
                        sidebarStore.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15 * z))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .help("Clear query text")
                }

                // Compact filter chips disclosure button
                Button {
                    isFiltersExpanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 14 * z, weight: .semibold))
                        if !sidebarStore.activeSearchFilters.isEmpty {
                            Text("\(sidebarStore.activeSearchFilters.count)")
                                .font(.system(size: 12 * z, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        }
                    }
                    .foregroundStyle(
                        !sidebarStore.activeSearchFilters.isEmpty || isFiltersExpanded
                            ? accentColor
                            : AppleNotesTheme.secondaryText
                    )
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                !sidebarStore.activeSearchFilters.isEmpty || isFiltersExpanded
                                    ? accentColor.opacity(0.14)
                                    : Color.clear
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Toggle Search Filter Chips")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9.5 * min(1.3, z))
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AppleNotesTheme.secondarySurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isSearchFieldFocused
                            ? accentColor.opacity(0.75)
                            : AppleNotesTheme.hairlineDivider,
                        lineWidth: isSearchFieldFocused ? 1.35 : 0.8
                    )
            )

            // Active folder scope switcher (shown when searching or when filters are expanded)
            if let folder = activeFolder, (sidebarStore.isSearchActive || isFiltersExpanded) {
                HStack(spacing: 5) {
                    scopeButton(
                        title: "All Notes",
                        dotColor: nil,
                        isSelected: !sidebarStore.searchInCurrentFolderOnly,
                        accentColor: accentColor,
                        z: z
                    ) {
                        sidebarStore.searchInCurrentFolderOnly = false
                    }

                    scopeButton(
                        title: folder.name,
                        dotColor: Color.fromHex(folder.colorHex) ?? accentColor,
                        isSelected: sidebarStore.searchInCurrentFolderOnly,
                        accentColor: accentColor,
                        z: z
                    ) {
                        sidebarStore.searchInCurrentFolderOnly = true
                    }
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(AppleNotesTheme.secondarySurface.opacity(0.85))
                )
            }

            // Collapsible Search Filter Chips (calm when idle, auto-visible when any filter is active)
            if isFiltersExpanded || !sidebarStore.activeSearchFilters.isEmpty {
                SearchChipFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(Self.filterChips) { chip in
                        let isActive = sidebarStore.activeSearchFilters.contains(chip.filter)
                        SearchFilterChipButton(
                            chip: chip,
                            isActive: isActive,
                            accentColor: accentColor,
                            accentHex: accentHex,
                            uiZoomScale: z
                        ) {
                            appState.toggleSearchFilter(chip.filter)
                        }
                        .equatable()
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private func scopeButton(
        title: String,
        dotColor: Color?,
        isSelected: Bool,
        accentColor: Color,
        z: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7.5, height: 7.5)
                }
                Text(title)
                    .font(.system(size: 13 * z, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 9)
            .padding(.vertical, 6 * min(1.3, z))
            .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(isSelected ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .stroke(
                        isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : Color.clear,
                        lineWidth: 0.85
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Results / Idle Content

    @ViewBuilder
    private var resultsArea: some View {
        if !sidebarStore.isSearchActive {
            idleSearchContent
        } else {
            activeResultsContent
        }
    }

    private var idleSearchContent: some View {
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex
        let selectedId = sidebarStore.selectedNoteId
        let popularTags = Array(sidebarStore.snapshot.tagCounts.prefix(6))
        let pinned = pinnedSuggestions
        let recent = recentSuggestions
        let z = sidebarStore.uiZoomScale

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Friendly search tips card
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 14.5 * z, weight: .semibold))
                            .foregroundStyle(accentColor)
                        Text("Search Everything")
                            .font(.system(size: 14.5 * z, weight: .semibold))
                            .foregroundStyle(AppleNotesTheme.primaryText)
                    }

                    Text("Type keywords, #tags, or tap a filter chip above to search titles, rich content, and indexed OCR text.")
                        .font(.system(size: 13.5 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 6) {
                        searchTipLine(icon: "number", text: "Search #tag names or phrases", accentColor: accentColor, z: z)
                        searchTipLine(icon: "text.viewfinder", text: "Matches OCR text in images & PDFs", accentColor: accentColor, z: z)
                        searchTipLine(icon: "line.3.horizontal.decrease.circle", text: "Combine multiple filter chips", accentColor: accentColor, z: z)
                    }
                    .padding(.top, 2)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(AppleNotesTheme.secondarySurface.opacity(0.68))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.6)
                )

                // Quick clickable popular tag suggestions
                if !popularTags.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("POPULAR TAGS")
                            .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                            .tracking(0.6)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .padding(.horizontal, 2)

                        SearchChipFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(popularTags) { entry in
                                Button {
                                    sidebarStore.searchQuery = "#\(entry.tag)"
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("#\(entry.tag)")
                                            .font(.system(size: 13 * z, weight: .medium))
                                        Text("\(entry.count)")
                                            .font(.system(size: 11.5 * z, weight: .semibold))
                                            .foregroundStyle(AppleNotesTheme.secondaryText)
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(AppleNotesTheme.primaryText)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5.5)
                                    .background(
                                        Capsule()
                                            .fill(AppleNotesTheme.secondarySurface)
                                    )
                                    .overlay(
                                        Capsule()
                                            .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.6)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Quick clickable pinned notes
                if !pinned.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 11.5 * z))
                                .foregroundStyle(accentColor)
                            Text("PINNED")
                                .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                                .tracking(0.6)
                                .foregroundStyle(AppleNotesTheme.secondaryText)
                        }
                        .padding(.horizontal, 2)

                        LazyVStack(spacing: 4) {
                            ForEach(pinned) { note in
                                SearchSuggestionRow(
                                    note: note,
                                    isSelected: selectedId == note.id,
                                    accentColor: accentColor,
                                    accentHex: accentHex,
                                    uiZoomScale: z
                                ) {
                                    appState.navigateToNote(id: note.id)
                                }
                                .equatable()
                            }
                        }
                    }
                }

                // Quick clickable recent notes
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("RECENT NOTES")
                            .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                            .tracking(0.6)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .padding(.horizontal, 2)

                        LazyVStack(spacing: 4) {
                            ForEach(recent) { note in
                                SearchSuggestionRow(
                                    note: note,
                                    isSelected: selectedId == note.id,
                                    accentColor: accentColor,
                                    accentHex: accentHex,
                                    uiZoomScale: z
                                ) {
                                    appState.navigateToNote(id: note.id)
                                }
                                .equatable()
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private func searchTipLine(icon: String, text: String, accentColor: Color, z: CGFloat) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12.5 * z, weight: .semibold))
                .foregroundStyle(accentColor)
                .frame(width: round(17 * z))
            Text(text)
                .font(.system(size: 13 * z))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)
        }
    }

    private var activeResultsContent: some View {
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let accentForeground = sidebarStore.accentForegroundColor
        let accentHex = sidebarStore.snapshot.accentHex
        let foldersById = sidebarStore.snapshot.foldersById
        let selectedId = sidebarStore.selectedNoteId
        let results = sidebarStore.searchResults
        let z = sidebarStore.uiZoomScale

        return VStack(spacing: 0) {
            // Results count bar
            HStack(spacing: 6) {
                let count = results.count
                Text("\(count) \(count == 1 ? "result" : "results")")
                    .font(AppleNotesTheme.compactBadgeFont(scale: z))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .monospacedDigit()

                if !sidebarStore.activeSearchFilters.isEmpty {
                    Text("· \(sidebarStore.activeSearchFilters.count) \(sidebarStore.activeSearchFilters.count == 1 ? "filter" : "filters")")
                        .font(AppleNotesTheme.compactBadgeFont(scale: z))
                        .foregroundStyle(accessibleAccent)
                }

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            if results.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 34 * z, weight: .light))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                    Text("No Matching Notes")
                        .font(.system(size: 16 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                    Text("Try different keywords or adjust your active filter chips.")
                        .font(.system(size: 13.5 * z))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)

                    Button {
                        appState.clearSearch()
                    } label: {
                        Text("Clear Search")
                            .font(.system(size: 13.5 * z, weight: .semibold))
                            .foregroundStyle(accentForeground)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(accentColor))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            let safeHighlightIdx = results.isEmpty ? -1 : min(max(0, keyboardResultIndex), results.count - 1)
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                                let folder = foldersById[result.note.folderId]
                                SearchResultRowCard(
                                    result: result,
                                    folderName: folder?.name ?? "Notes",
                                    folderColorHex: folder?.colorHex,
                                    isSelected: selectedId == result.note.id || (isSearchFieldFocused && index == safeHighlightIdx),
                                    accentColor: accentColor,
                                    accessibleAccentColor: accessibleAccent,
                                    accentHex: accentHex,
                                    uiZoomScale: z
                                ) {
                                    keyboardResultIndex = index
                                    appState.navigateToNote(id: result.note.id)
                                }
                                .equatable()
                                .id(result.note.id)
                                .contextMenu {
                                    Button {
                                        appState.navigateToNote(id: result.note.id)
                                    } label: {
                                        Label("Open Note", systemImage: "doc.text")
                                    }
                                    Button {
                                        openWindow(id: "detached-note", value: result.note.id)
                                    } label: {
                                        Label("Open in New Window", systemImage: "macwindow.badge.plus")
                                    }
                                    Divider()
                                    Button {
                                        appState.copyDeepLink(for: result.note.id)
                                    } label: {
                                        Label("Copy Deep Link", systemImage: "link")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 14)
                    }
                    .onChange(of: keyboardResultIndex) { _, newIdx in
                        if !results.isEmpty {
                            let clamped = min(max(0, newIdx), results.count - 1)
                            scrollProxy.scrollTo(results[clamped].note.id, anchor: .center)
                        }
                    }
                    .onChange(of: results.count) { _, _ in
                        keyboardResultIndex = 0
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func moveSearchResultHighlight(delta: Int) -> KeyPress.Result {
        let count = sidebarStore.searchResults.count
        guard count > 0 else { return .ignored }
        let current = min(max(0, keyboardResultIndex), count - 1)
        keyboardResultIndex = (current + delta + count) % count
        return .handled
    }

    private func openHighlightedSearchResult() {
        let results = sidebarStore.searchResults
        guard !results.isEmpty else { return }
        let idx = min(max(0, keyboardResultIndex), results.count - 1)
        appState.navigateToNote(id: results[idx].note.id)
        Task { @MainActor in
            appState.editorCommandController.send(.focusEditor)
        }
    }

    private func focusSearchFieldIfRequested() {
        guard sidebarStore.shouldFocusSearchField else { return }
        DispatchQueue.main.async {
            isSearchFieldFocused = true
            sidebarStore.shouldFocusSearchField = false
        }
    }

    private static let filterChips: [SearchFilterChipDefinition] = [
        SearchFilterChipDefinition(filter: .locked, label: "Locked", icon: "lock.fill"),
        SearchFilterChipDefinition(filter: .checklists, label: "Checklists", icon: "checklist"),
        SearchFilterChipDefinition(filter: .attachments, label: "Attachments", icon: "paperclip"),
        SearchFilterChipDefinition(filter: .tables, label: "Tables", icon: "tablecells"),
        SearchFilterChipDefinition(filter: .drawings, label: "Sketches", icon: "scribble.variable"),
        SearchFilterChipDefinition(filter: .links, label: "Links", icon: "link"),
        SearchFilterChipDefinition(filter: .math, label: "Math", icon: "function"),
        SearchFilterChipDefinition(filter: .pinned, label: "Pinned", icon: "pin.fill")
    ]
}

// MARK: - Private Filter Chip Model & Pure Equatable Button

private struct SearchFilterChipDefinition: Identifiable, Equatable {
    let filter: SearchFilter
    let label: String
    let icon: String

    var id: String { label }
}

private struct SearchFilterChipButton: View, Equatable {
    let chip: SearchFilterChipDefinition
    let isActive: Bool
    let accentColor: Color
    let accentHex: String
    let uiZoomScale: CGFloat
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: SearchFilterChipButton, rhs: SearchFilterChipButton) -> Bool {
        lhs.chip == rhs.chip
            && lhs.isActive == rhs.isActive
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    var body: some View {
        let z = uiZoomScale
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: chip.icon)
                    .font(.system(size: 12 * z, weight: .semibold))
                    .foregroundStyle(isActive ? accentColor : AppleNotesTheme.secondaryText)
                Text(chip.label)
                    .font(.system(size: 13 * z, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
            }
            .padding(.horizontal, 10.5)
            .padding(.vertical, 6 * min(1.3, z))
            .background(
                Capsule()
                    .fill(
                        isActive
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : AppleNotesTheme.secondarySurface.opacity(0.85))
                    )
            )
            .overlay(
                Capsule()
                    .stroke(
                        isActive
                            ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor)
                            : AppleNotesTheme.hairlineDivider,
                        lineWidth: isActive ? 1.1 : 0.6
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Private Pure Equatable Search Result Row Card

private struct SearchResultRowCard: View, Equatable {
    let result: SearchResult
    let folderName: String
    let folderColorHex: String?
    let isSelected: Bool
    let accentColor: Color
    let accessibleAccentColor: Color
    let accentHex: String
    let uiZoomScale: CGFloat
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: SearchResultRowCard, rhs: SearchResultRowCard) -> Bool {
        lhs.result == rhs.result
            && lhs.folderName == rhs.folderName
            && lhs.folderColorHex == rhs.folderColorHex
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    private var note: Note { result.note }

    private var folderColor: Color {
        Color.fromHex(folderColorHex) ?? accentColor
    }

    var body: some View {
        let z = uiZoomScale
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 5) {
                // Title + relative date
                HStack(spacing: 6) {
                    if note.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 12.5 * z, weight: .semibold))
                            .foregroundStyle(accentColor)
                    } else if note.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 12 * z))
                            .foregroundStyle(accentColor)
                    }

                    Text(note.title.isEmpty ? "New Note" : note.title)
                        .font(.system(size: 16.5 * z, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(SearchDateFormatters.relativeDate(for: note.updatedAt))
                        .font(AppleNotesTheme.compactBadgeFont(scale: z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .fixedSize()
                }

                // Highlighted FTS5 snippet (respecting locked-note privacy)
                if note.isLocked {
                    Text("Locked note")
                        .font(.system(size: 14.5 * z).italic())
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .lineLimit(1)
                } else {
                    let snippetSource = result.highlightedSnippet.isEmpty ? note.snippet : result.highlightedSnippet
                    if !snippetSource.isEmpty {
                        Text(attributedSnippet(snippetSource, accent: accentColor, fontSize: 14.5 * z))
                            .font(.system(size: 14.5 * z))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    } else {
                        Text("No additional text")
                            .font(.system(size: 14.5 * z))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .lineLimit(1)
                    }
                }

                // Folder color dot + folder name + compact tags
                HStack(spacing: 6) {
                    Circle()
                        .fill(folderColor)
                        .frame(width: round(8 * z), height: round(8 * z))

                    Text(folderName)
                        .font(.system(size: 12.5 * z, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .lineLimit(1)

                    if !note.isLocked && !note.tags.isEmpty {
                        Text("·")
                            .font(.system(size: 12 * z))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        ForEach(note.tags.prefix(2), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.system(size: 12.5 * z, weight: .semibold))
                                .foregroundStyle(accessibleAccentColor)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.top, 1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10 * min(1.3, z))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .fill(
                        isSelected
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .stroke(
                        isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : Color.clear,
                        lineWidth: 1.1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private func attributedSnippet(_ raw: String, accent: Color, fontSize: CGFloat) -> AttributedString {
        var output = AttributedString()
        let parts = raw.components(separatedBy: "<mark>")
        for (index, part) in parts.enumerated() {
            if index == 0 {
                output.append(AttributedString(part))
            } else {
                let segments = part.components(separatedBy: "</mark>")
                if let matched = segments.first, !matched.isEmpty {
                    var highlighted = AttributedString(matched)
                    highlighted.font = .system(size: fontSize, weight: .bold)
                    highlighted.foregroundColor = AppleNotesTheme.primaryText
                    highlighted.backgroundColor = accent.opacity(0.26)
                    output.append(highlighted)
                }
                if segments.count > 1 {
                    output.append(AttributedString(segments.dropFirst().joined(separator: "</mark>")))
                }
            }
        }
        return output
    }
}

// MARK: - Private Pure Equatable Idle Suggestion Row

private struct SearchSuggestionRow: View, Equatable {
    let note: NoteRowModel
    let isSelected: Bool
    let accentColor: Color
    let accentHex: String
    let uiZoomScale: CGFloat
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: SearchSuggestionRow, rhs: SearchSuggestionRow) -> Bool {
        lhs.note == rhs.note
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    private var folderColor: Color {
        Color.fromHex(note.folderColorHex) ?? accentColor
    }

    var body: some View {
        let z = uiZoomScale
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: note.isLocked ? "lock.fill" : "doc.text")
                    .font(.system(size: 15 * z, weight: .medium))
                    .foregroundStyle(isSelected ? accentColor : AppleNotesTheme.secondaryText)
                    .frame(width: round(20 * z))

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(note.title.isEmpty ? "New Note" : note.title)
                        .font(.system(size: 16 * z, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(folderColor)
                            .frame(width: round(7.5 * z), height: round(7.5 * z))
                        Text(note.folderName)
                            .font(.system(size: 13.5 * z))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                Text(note.formattedCompactDate)
                    .font(.system(size: 12 * z))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8.5 * min(1.3, z))
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(
                        isSelected
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .stroke(
                        isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Private Flow Layout & Date Formatters

private struct SearchChipFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 5
    var verticalSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 200
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private enum SearchDateFormatters {
    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    private static let weekdayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "EEE"
        return df
    }()

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    static func relativeDate(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return timeFormatter.string(from: date)
        }
        if cal.isDateInYesterday(date) {
            return "Yesterday"
        }
        if let weekAgo = cal.date(byAdding: .day, value: -7, to: Date()), date >= weekAgo {
            return weekdayFormatter.string(from: date)
        }
        return shortDateFormatter.string(from: date)
    }
}
