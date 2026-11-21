import SwiftUI
import AexusCore

/// Dedicated VS Code-style Smart Folders & Tags Explorer sidebar panel with luminous Light Paper styling.
/// Reads exclusively from precomputed `SidebarStore` snapshots (zero `SmartFolderEvaluator` calls in `body`),
/// renders virtualized `LazyVStack` lists of pure `Equatable` rows, and toggles sections instantaneously.
public struct TagsAndSmartSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    @State private var isSmartFoldersExpanded: Bool = true
    @State private var isTagsExpanded: Bool = true
    @State private var isPreviewExpanded: Bool = true
    @State private var tagSearchQuery: String = ""

    // Tag rename sheet & delete alert
    @State private var renameToken: TagsPanelRenameToken?
    @State private var renameTagDraft: String = ""
    @State private var tagToDelete: String?

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var activeSmartFolder: SmartFolderRowModel? {
        if case .smartFolder(let id) = sidebarStore.selectedDestination {
            return sidebarStore.snapshot.smartFolderRows.first(where: { $0.id == id })
        }
        return nil
    }

    private var isFilterPreviewActive: Bool {
        activeSmartFolder != nil || !sidebarStore.selectedTags.isEmpty
    }

    private var filteredTagCounts: [TagCountItem] {
        let needle = tagSearchQuery
            .trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
            .lowercased()
        guard !needle.isEmpty else { return sidebarStore.snapshot.tagCounts }
        return sidebarStore.snapshot.tagCounts.filter { $0.tag.lowercased().contains(needle) }
    }

    private var maxTagCount: Int {
        max(1, sidebarStore.snapshot.tagCounts.map(\.count).max() ?? 1)
    }

    private var activeFilterHeadline: String {
        let sorted = sidebarStore.selectedTags.sorted()
        let suffix = sorted.count > 2 ? " +\(sorted.count - 2)" : ""
        if let sf = activeSmartFolder, !sorted.isEmpty {
            let tagLabel = sorted.prefix(2).map { "#\($0)" }.joined(separator: " ") + suffix
            return "\(sf.smartFolder.name) · \(tagLabel)"
        }
        if let sf = activeSmartFolder {
            return sf.smartFolder.name
        }
        if sorted.count == 1, let single = sorted.first {
            return "#\(single)"
        }
        return sorted.prefix(2).map { "#\($0)" }.joined(separator: " + ") + suffix
    }

    public var body: some View {
        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    smartFoldersSection
                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)
                    tagsExplorerSection
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isFilterPreviewActive {
                HairlineDivider(axis: .horizontal)
                filteredNotesPreviewSection
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .sheet(item: $renameToken) { token in
            TagsPanelRenameSheet(
                oldTag: token.tag,
                draft: $renameTagDraft,
                accentColor: sidebarStore.accentColor,
                onSave: { updated in
                    appState.renameTag(from: token.tag, to: updated)
                    renameToken = nil
                },
                onCancel: {
                    renameToken = nil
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
            Button("Cancel", role: .cancel) {
                tagToDelete = nil
            }
            Button("Delete Tag", role: .destructive) {
                if let tag = tagToDelete {
                    appState.deleteTag(tag)
                }
                tagToDelete = nil
            }
        } message: {
            Text("This removes #\(tagToDelete ?? "") from all unlocked notes containing it.")
        }
    }

    // MARK: - Panel Header

    private var panelHeader: some View {
        HStack(spacing: 6) {
            Text("SMART FOLDERS & TAGS")
                .font(AppleNotesTheme.panelHeaderFont)
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                appState.openNewSmartFolderSheet()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New Smart Folder")
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    // MARK: - Section 1: Smart Folders (Collapsible)

    private var smartFoldersSection: some View {
        let rows = sidebarStore.snapshot.smartFolderRows
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let accentHex = sidebarStore.snapshot.accentHex
        let destination = sidebarStore.selectedDestination

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Button {
                    isSmartFoldersExpanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isSmartFoldersExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text("SMART FOLDERS")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !rows.isEmpty {
                    Text("\(rows.count)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .monospacedDigit()
                }

                Spacer()

                if activeSmartFolder != nil {
                    Button("All Notes") {
                        if sidebarStore.isSearchActive {
                            appState.clearSearch()
                        }
                        appState.selectedDestination = .allNotes
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(accessibleAccent)
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)

            if isSmartFoldersExpanded {
                if rows.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Create dynamic folders powered by tags, dates, checklists, or attachments.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            appState.openNewSmartFolderSheet()
                        } label: {
                            Label("New Smart Folder", systemImage: "folder.badge.gearshape")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(accessibleAccent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppleNotesTheme.secondarySurface.opacity(0.65))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
                    )
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(rows) { row in
                            let isSelected = destination == .smartFolder(row.id)
                            SmartFolderSidebarRow(
                                row: row,
                                isSelected: isSelected,
                                accentColor: accentColor,
                                accentHex: accentHex
                            ) {
                                selectSmartFolder(row.smartFolder)
                            }
                            .equatable()
                            .contextMenu {
                                Button {
                                    appState.openEditSmartFolderSheet(row.smartFolder)
                                } label: {
                                    Label("Edit Smart Folder…", systemImage: "pencil")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    appState.deleteSmartFolder(id: row.id)
                                } label: {
                                    Label("Delete Smart Folder", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section 2: Tags Explorer (Collapsible)

    private var tagsExplorerSection: some View {
        let allTags = sidebarStore.snapshot.tagCounts
        let visibleTags = filteredTagCounts
        let maxCount = maxTagCount
        let selectedTags = sidebarStore.selectedTags
        let accentColor = sidebarStore.accentColor
        let accentForeground = sidebarStore.accentForegroundColor
        let accentHex = sidebarStore.snapshot.accentHex

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Button {
                    isTagsExpanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isTagsExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text("TAGS")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !allTags.isEmpty {
                    Text("\(allTags.count)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .monospacedDigit()
                }

                Spacer()

                if !selectedTags.isEmpty {
                    Button {
                        if sidebarStore.isSearchActive {
                            appState.clearSearch()
                        }
                        appState.clearTagFilters()
                    } label: {
                        Text("All Tags")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(accentForeground)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accentColor))
                    }
                    .buttonStyle(.plain)
                    .help("Clear active tag filters")
                }
            }
            .padding(.horizontal, 4)

            if isTagsExpanded {
                // Compact tag filter input
                if !allTags.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)

                        TextField("Filter tags…", text: $tagSearchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(AppleNotesTheme.primaryText)

                        if !tagSearchQuery.isEmpty {
                            Button {
                                tagSearchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(AppleNotesTheme.secondarySurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
                    )
                }

                // Active multi-tag chips summary
                if !selectedTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(selectedTags.sorted(), id: \.self) { selectedTag in
                                HStack(spacing: 3) {
                                    Text("#\(selectedTag)")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Button {
                                        toggleTag(selectedTag)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .foregroundStyle(AppleNotesTheme.primaryText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(AppleNotesTheme.sidebarSelectedFill(accent: accentColor))
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            AppleNotesTheme.sidebarSelectedBorder(accent: accentColor),
                                            lineWidth: 0.75
                                        )
                                )
                            }
                        }
                    }
                }

                if allTags.isEmpty {
                    Text("Type #tag in any note to see tags organized here.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                } else if visibleTags.isEmpty {
                    Text("No tags match \"\(tagSearchQuery)\"")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                } else {
                    LazyVStack(spacing: 3) {
                        ForEach(visibleTags) { entry in
                            let isSelected = selectedTags.contains(entry.tag)
                            let fraction = Double(entry.count) / Double(maxCount)

                            TagFrequencyRow(
                                item: entry,
                                frequencyFraction: fraction,
                                isSelected: isSelected,
                                accentColor: accentColor,
                                accentForeground: accentForeground,
                                accentHex: accentHex
                            ) {
                                toggleTag(entry.tag)
                            }
                            .equatable()
                            .contextMenu {
                                Button {
                                    renameTagDraft = entry.tag
                                    renameToken = TagsPanelRenameToken(tag: entry.tag)
                                } label: {
                                    Label("Rename Tag…", systemImage: "pencil")
                                }

                                Button {
                                    appState.createSmartFolderFromTag(entry.tag)
                                } label: {
                                    Label("Create Smart Folder from #\(entry.tag)", systemImage: "folder.badge.gearshape")
                                }

                                Divider()

                                Button(role: .destructive) {
                                    tagToDelete = entry.tag
                                } label: {
                                    Label("Delete Tag", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section 3: Filtered Notes Preview

    private var filteredNotesPreviewSection: some View {
        let notes = sidebarStore.snapshot.displayedNotes
        let selectedId = sidebarStore.selectedNoteId
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let accentHex = sidebarStore.snapshot.accentHex

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Button {
                    isPreviewExpanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(isPreviewExpanded ? 90 : 0))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text(activeFilterHeadline)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppleNotesTheme.primaryText)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Text("\(notes.count)")
                    .font(AppleNotesTheme.compactBadgeFont)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(AppleNotesTheme.secondarySurface))
                    .monospacedDigit()

                Spacer(minLength: 4)

                Button {
                    if sidebarStore.isSearchActive {
                        appState.clearSearch()
                    }
                    appState.clearTagFilters()
                    if case .smartFolder = sidebarStore.selectedDestination {
                        appState.selectedDestination = .allNotes
                    }
                } label: {
                    Text("Reset")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(accessibleAccent)
                }
                .buttonStyle(.plain)
                .help("Clear Smart Folder and Tag filters")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppleNotesTheme.secondarySurface.opacity(0.45))

            if isPreviewExpanded {
                HairlineDivider(axis: .horizontal)

                if notes.isEmpty {
                    VStack(spacing: 4) {
                        Text("No matching notes")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                        Text("Adjust selected tags or smart folder rules.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(notes) { note in
                                FilteredNotePreviewRow(
                                    note: note,
                                    isSelected: selectedId == note.id,
                                    accentColor: accentColor,
                                    accentHex: accentHex
                                ) {
                                    appState.navigateToNote(id: note.id)
                                }
                                .equatable()
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                    }
                    .frame(minHeight: 110, maxHeight: 225)
                }
            }
        }
    }

    // MARK: - Helpers

    private func selectSmartFolder(_ smartFolder: SmartFolder) {
        if sidebarStore.isSearchActive {
            appState.clearSearch()
        }
        if sidebarStore.selectedDestination == .smartFolder(smartFolder.id) {
            appState.selectedDestination = .allNotes
        } else {
            appState.selectedDestination = .smartFolder(smartFolder.id)
            if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
                appState.viewMode = .list
            }
            let matching = appState.displayedNotes
            if let selected = sidebarStore.selectedNoteId,
               !matching.contains(where: { $0.id == selected }) {
                let first = matching.first?.id
                appState.selectedNoteId = first
                appState.selectedNoteIds = first.map { [$0] } ?? []
            }
        }
    }

    private func toggleTag(_ tag: String) {
        if sidebarStore.isSearchActive {
            appState.clearSearch()
        }
        if case .smartFolder = sidebarStore.selectedDestination {
            // Keep active Smart Folder so tag filters compose within it.
        } else if sidebarStore.selectedDestination != .allNotes {
            appState.selectedDestination = .allNotes
        }
        appState.toggleTagFilter(tag)
    }
}

// MARK: - Private Pure Equatable Smart Folder Row

private struct SmartFolderSidebarRow: View, Equatable {
    let row: SmartFolderRowModel
    let isSelected: Bool
    let accentColor: Color
    let accentHex: String
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: SmartFolderSidebarRow, rhs: SmartFolderSidebarRow) -> Bool {
        lhs.row == rhs.row
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
    }

    var body: some View {
        let smartFolder = row.smartFolder
        return Button(action: onTap) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(
                            isSelected
                                ? accentColor.opacity(0.22)
                                : AppleNotesTheme.secondarySurface
                        )
                        .frame(width: 26, height: 26)

                    Image(systemName: smartFolder.icon.isEmpty ? "gearshape.fill" : smartFolder.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(smartFolder.name)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    Text(row.ruleSummary)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("\(row.matchCount)")
                    .font(AppleNotesTheme.compactBadgeFont)
                    .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(isSelected ? accentColor.opacity(0.24) : AppleNotesTheme.secondarySurface)
                    )
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6.5)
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
}

// MARK: - Private Pure Equatable Tag Frequency Row

private struct TagFrequencyRow: View, Equatable {
    let item: TagCountItem
    let frequencyFraction: Double
    let isSelected: Bool
    let accentColor: Color
    let accentForeground: Color
    let accentHex: String
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: TagFrequencyRow, rhs: TagFrequencyRow) -> Bool {
        lhs.item == rhs.item
            && lhs.frequencyFraction == rhs.frequencyFraction
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
    }

    private var clampedFraction: CGFloat {
        CGFloat(min(1.0, max(0.06, frequencyFraction)))
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "number")
                        .font(.system(size: isSelected ? 11.5 : 10.5, weight: .semibold))
                        .foregroundStyle(isSelected ? accentColor : accentColor.opacity(0.85))
                        .frame(width: 14)

                    Text("#\(item.tag)")
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    Text("\(item.count)")
                        .font(AppleNotesTheme.compactBadgeFont)
                        .foregroundStyle(isSelected ? accentForeground : AppleNotesTheme.secondaryText)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(isSelected ? accentColor : AppleNotesTheme.secondarySurface)
                        )
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.top, 5.5)
                .padding(.bottom, 4.5)

                // Sleek proportional golden frequency indicator beneath the row
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppleNotesTheme.hairlineDivider.opacity(0.45))
                            .frame(height: 2)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        accentColor.opacity(isSelected ? 0.85 : 0.45),
                                        accentColor.opacity(isSelected ? 0.95 : 0.65)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(6, proxy.size.width * clampedFraction), height: 2)
                    }
                }
                .frame(height: 2)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            }
            .background(
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(
                                isSelected
                                    ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                                    : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                            )

                        // Whisper-subtle proportional golden frequency wash behind the row
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(accentColor.opacity(isSelected ? 0.08 : 0.055))
                            .frame(width: proxy.size.width * clampedFraction)
                    }
                }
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

// MARK: - Private Pure Equatable Filtered Note Preview Row

private struct FilteredNotePreviewRow: View, Equatable {
    let note: NoteRowModel
    let isSelected: Bool
    let accentColor: Color
    let accentHex: String
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: FilteredNotePreviewRow, rhs: FilteredNotePreviewRow) -> Bool {
        lhs.note == rhs.note
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
    }

    private var folderColor: Color {
        Color.fromHex(note.folderColorHex) ?? accentColor
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 7) {
                Image(systemName: note.isLocked ? "lock.fill" : (note.isPinned ? "pin.fill" : "doc.text"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isSelected || note.isPinned ? accentColor : AppleNotesTheme.secondaryText)
                    .frame(width: 14)

                VStack(alignment: .leading, spacing: 1) {
                    Text(note.title.isEmpty ? "New Note" : note.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(folderColor)
                            .frame(width: 5.5, height: 5.5)
                        Text(note.folderName)
                            .font(.system(size: 10))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Text(note.formattedCompactDate)
                    .font(.system(size: 10))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .fixedSize()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(
                        isSelected
                            ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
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

// MARK: - Private Tag Rename Sheet

private struct TagsPanelRenameToken: Identifiable {
    var id: String { tag }
    let tag: String
}

private struct TagsPanelRenameSheet: View {
    let oldTag: String
    @Binding var draft: String
    let accentColor: Color
    let onSave: (String) -> Void
    let onCancel: () -> Void

    private var cleanedDraft: String {
        draft.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Tag #\(oldTag)")
                .font(.headline)

            Text("All unlocked notes using #\(oldTag) will be updated automatically.")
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
                .tint(accentColor)
                .disabled(cleanedDraft.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 330)
    }

    private func submitIfValid() {
        let cleaned = cleanedDraft
        guard !cleaned.isEmpty else { return }
        onSave(cleaned)
    }
}
