import SwiftUI
import AexusCore

/// Dedicated VS Code-style Search sidebar panel paired with luminous macOS Light Paper styling.
/// Provides auto-focused FTS5 + OCR search, interactive filter chips, active-folder scope switching,
/// warm-gold `<mark>` highlighted snippets, and helpful idle discovery suggestions.
public struct SearchSidebarPanel: View {
    @ObservedObject public var appState: AppState
    @Environment(\.openWindow) private var openWindow
    @FocusState private var isSearchFieldFocused: Bool

    public init(appState: AppState) {
        self.appState = appState
    }

    private var activeFolder: Folder? {
        if case .folder(let folderId) = appState.selectedDestination {
            return appState.foldersById[folderId]
        }
        return nil
    }

    private var accentForeground: Color {
        AppleNotesTheme.contrastingForeground(forAccentHex: appState.settings.accentColorHex)
    }

    private var accessibleAccent: Color {
        AppleNotesTheme.accessibleAccentText(for: appState.settings.accentColorHex)
    }

    private var pinnedSuggestions: [Note] {
        appState.notes
            .filter { $0.isPinned && !$0.isDeleted }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(3)
            .map { $0 }
    }

    private var recentSuggestions: [Note] {
        let pinnedIds = Set(pinnedSuggestions.map(\.id))
        return appState.notes
            .filter { !$0.isDeleted && !pinnedIds.contains($0.id) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(5)
            .map { $0 }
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
        .onChange(of: appState.searchFocusToken) { _, _ in
            focusSearchFieldIfRequested()
        }
        .onChange(of: appState.shouldFocusSearchField) { _, shouldFocus in
            if shouldFocus {
                focusSearchFieldIfRequested()
            }
        }
    }

    // MARK: - Header

    private var panelHeader: some View {
        HStack(spacing: 6) {
            Text("SEARCH")
                .font(AppleNotesTheme.panelHeaderFont)
                .tracking(0.8)
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer()

            if appState.isSearchActive {
                Button {
                    appState.clearSearch()
                } label: {
                    Text("Clear")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(accessibleAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor))
                        )
                }
                .buttonStyle(.plain)
                .help("Clear search query and active filters")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    // MARK: - Search Input, Scope Toggle & Filter Chips

    private var searchControlsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Rounded search field
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(
                        isSearchFieldFocused || appState.isSearchActive
                            ? appState.accentColor
                            : AppleNotesTheme.secondaryText
                    )

                TextField("Search notes, #tags, OCR…", text: $appState.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .focused($isSearchFieldFocused)

                if !appState.searchQuery.isEmpty {
                    Button {
                        appState.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .help("Clear query text")
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppleNotesTheme.secondarySurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        isSearchFieldFocused
                            ? appState.accentColor.opacity(0.75)
                            : AppleNotesTheme.hairlineDivider,
                        lineWidth: isSearchFieldFocused ? 1.25 : 0.75
                    )
            )

            // Active folder scope switcher
            if let folder = activeFolder {
                HStack(spacing: 4) {
                    scopeButton(
                        title: "All Notes",
                        dotColor: nil,
                        isSelected: !appState.searchInCurrentFolderOnly
                    ) {
                        appState.searchInCurrentFolderOnly = false
                    }

                    scopeButton(
                        title: folder.name,
                        dotColor: Color.fromHex(folder.colorHex) ?? appState.accentColor,
                        isSelected: appState.searchInCurrentFolderOnly
                    ) {
                        appState.searchInCurrentFolderOnly = true
                    }
                }
                .padding(2.5)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(AppleNotesTheme.secondarySurface.opacity(0.85))
                )
            }

            // Interactive Search Filter Chips (wrapped cleanly)
            SearchChipFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(Self.filterChips) { chip in
                    let isActive = appState.activeSearchFilters.contains(chip.filter)
                    SearchFilterChipButton(
                        chip: chip,
                        isActive: isActive,
                        accentColor: appState.accentColor
                    ) {
                        appState.toggleSearchFilter(chip.filter)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func scopeButton(
        title: String,
        dotColor: Color?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(isSelected ? AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .stroke(
                        isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: appState.accentColor) : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Results / Idle Content

    @ViewBuilder
    private var resultsArea: some View {
        if !appState.isSearchActive {
            idleSearchContent
        } else {
            activeResultsContent
        }
    }

    private var idleSearchContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Friendly search tips card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(appState.accentColor)
                        Text("Search Everything")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AppleNotesTheme.primaryText)
                    }

                    Text("Type keywords, #tags, or tap a filter chip above to search titles, rich content, and indexed OCR text.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 4) {
                        searchTipLine(icon: "number", text: "Search #tag names or phrases")
                        searchTipLine(icon: "text.viewfinder", text: "Matches OCR text in images & PDFs")
                        searchTipLine(icon: "line.3.horizontal.decrease.circle", text: "Combine multiple filter chips")
                    }
                    .padding(.top, 2)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(AppleNotesTheme.secondarySurface.opacity(0.68))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
                )

                // Quick clickable popular tag suggestions
                if !appState.tagCounts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("POPULAR TAGS")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .padding(.horizontal, 2)

                        SearchChipFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                            ForEach(Array(appState.tagCounts.prefix(6)), id: \.tag) { entry in
                                Button {
                                    appState.searchQuery = "#\(entry.tag)"
                                } label: {
                                    HStack(spacing: 3) {
                                        Text("#\(entry.tag)")
                                            .font(.system(size: 11, weight: .medium))
                                        Text("\(entry.count)")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                                            .monospacedDigit()
                                    }
                                    .foregroundStyle(AppleNotesTheme.primaryText)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        Capsule()
                                            .fill(AppleNotesTheme.secondarySurface)
                                    )
                                    .overlay(
                                        Capsule()
                                            .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Quick clickable pinned notes
                if !pinnedSuggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(appState.accentColor)
                            Text("PINNED")
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(AppleNotesTheme.tertiaryText)
                        }
                        .padding(.horizontal, 2)
                        .padding(.bottom, 2)

                        ForEach(pinnedSuggestions) { note in
                            SearchSuggestionRow(
                                note: note,
                                folder: appState.foldersById[note.folderId],
                                isSelected: appState.selectedNoteId == note.id,
                                accentColor: appState.accentColor
                            ) {
                                appState.navigateToNote(id: note.id)
                            }
                        }
                    }
                }

                // Quick clickable recent notes
                if !recentSuggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("RECENT NOTES")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .padding(.horizontal, 2)
                            .padding(.bottom, 2)

                        ForEach(recentSuggestions) { note in
                            SearchSuggestionRow(
                                note: note,
                                folder: appState.foldersById[note.folderId],
                                isSelected: appState.selectedNoteId == note.id,
                                accentColor: appState.accentColor
                            ) {
                                appState.navigateToNote(id: note.id)
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func searchTipLine(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(appState.accentColor)
                .frame(width: 14)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)
        }
    }

    private var activeResultsContent: some View {
        VStack(spacing: 0) {
            // Results count bar
            HStack(spacing: 6) {
                let count = appState.searchResults.count
                Text("\(count) \(count == 1 ? "result" : "results")")
                    .font(AppleNotesTheme.compactBadgeFont)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .monospacedDigit()

                if !appState.activeSearchFilters.isEmpty {
                    Text("· \(appState.activeSearchFilters.count) \(appState.activeSearchFilters.count == 1 ? "filter" : "filters")")
                        .font(AppleNotesTheme.compactBadgeFont)
                        .foregroundStyle(accessibleAccent)
                }

                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            if appState.searchResults.isEmpty {
                VStack(spacing: 9) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                    Text("No Matching Notes")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                    Text("Try different keywords or adjust your active filter chips.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)

                    Button {
                        appState.clearSearch()
                    } label: {
                        Text("Clear Search")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(accentForeground)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(appState.accentColor))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(appState.searchResults) { result in
                            let folder = appState.foldersById[result.note.folderId]
                            SearchResultRowCard(
                                result: result,
                                folder: folder,
                                isSelected: appState.selectedNoteId == result.note.id,
                                accentColor: appState.accentColor,
                                accessibleAccentColor: accessibleAccent
                            ) {
                                appState.navigateToNote(id: result.note.id)
                            }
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
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    // MARK: - Helpers

    private func focusSearchFieldIfRequested() {
        guard appState.shouldFocusSearchField else { return }
        DispatchQueue.main.async {
            isSearchFieldFocused = true
            appState.shouldFocusSearchField = false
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

// MARK: - Private Filter Chip Model & Button

private struct SearchFilterChipDefinition: Identifiable {
    let filter: SearchFilter
    let label: String
    let icon: String

    var id: String { label }
}

private struct SearchFilterChipButton: View {
    let chip: SearchFilterChipDefinition
    let isActive: Bool
    let accentColor: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: chip.icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isActive ? accentColor : AppleNotesTheme.secondaryText)
                Text(chip.label)
                    .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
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
                        lineWidth: isActive ? 1 : 0.5
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Private Search Result Row Card

private struct SearchResultRowCard: View {
    let result: SearchResult
    let folder: Folder?
    let isSelected: Bool
    let accentColor: Color
    let accessibleAccentColor: Color
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    private var note: Note { result.note }

    private var folderColor: Color {
        Color.fromHex(folder?.colorHex) ?? accentColor
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                // Title + relative date
                HStack(spacing: 5) {
                    if note.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accentColor)
                    } else if note.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(accentColor)
                    }

                    Text(note.title.isEmpty ? "New Note" : note.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(SearchDateFormatters.relativeDate(for: note.updatedAt))
                        .font(AppleNotesTheme.compactBadgeFont)
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .fixedSize()
                }

                // Highlighted FTS5 snippet (respecting locked-note privacy)
                if note.isLocked {
                    Text("Locked note")
                        .font(.system(size: 11.5).italic())
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .lineLimit(1)
                } else {
                    let snippetSource = result.highlightedSnippet.isEmpty ? note.snippet : result.highlightedSnippet
                    if !snippetSource.isEmpty {
                        Text(attributedSnippet(snippetSource, accent: accentColor))
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    } else {
                        Text("No additional text")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .lineLimit(1)
                    }
                }

                // Folder color dot + folder name + compact tags
                HStack(spacing: 5) {
                    Circle()
                        .fill(folderColor)
                        .frame(width: 6.5, height: 6.5)

                    Text(folder?.name ?? "Notes")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .lineLimit(1)

                    if !note.isLocked && !note.tags.isEmpty {
                        Text("·")
                            .font(.system(size: 10))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        ForEach(note.tags.prefix(2), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(accessibleAccentColor)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.top, 1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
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

    private func attributedSnippet(_ raw: String, accent: Color) -> AttributedString {
        var output = AttributedString()
        let parts = raw.components(separatedBy: "<mark>")
        for (index, part) in parts.enumerated() {
            if index == 0 {
                output.append(AttributedString(part))
            } else {
                let segments = part.components(separatedBy: "</mark>")
                if let matched = segments.first, !matched.isEmpty {
                    var highlighted = AttributedString(matched)
                    highlighted.font = .system(size: 11.5, weight: .bold)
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

// MARK: - Private Idle Suggestion Row

private struct SearchSuggestionRow: View {
    let note: Note
    let folder: Folder?
    let isSelected: Bool
    let accentColor: Color
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    private var folderColor: Color {
        Color.fromHex(folder?.colorHex) ?? accentColor
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 7) {
                Image(systemName: note.isLocked ? "lock.fill" : "doc.text")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isSelected ? accentColor : AppleNotesTheme.secondaryText)
                    .frame(width: 15)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(note.title.isEmpty ? "New Note" : note.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(folderColor)
                            .frame(width: 5.5, height: 5.5)
                        Text(folder?.name ?? "Notes")
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Text(SearchDateFormatters.relativeDate(for: note.updatedAt))
                    .font(.system(size: 10))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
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
