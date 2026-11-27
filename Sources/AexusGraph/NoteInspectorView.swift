import Foundation
import SwiftUI
import AexusCore

// MARK: - NoteInspectorView

/// Sleek macOS Apple Notes-inspired right-hand Inspector (~265–290pt) featuring:
/// 1. Outline (TOC), 2. Stats & Progress, 3. Interactive Tags, 4. Links & Backlinks,
/// 5. Embedded Mini Local Graph, and 6. Version History with expandable Diff Preview & 1-click Restore.
public struct NoteInspectorView: View {
    public let note: Note
    public let backlinks: [NoteLink]
    public let outgoingLinks: [NoteLink]
    public let allNotes: [Note]
    public let allFolders: [Folder]
    public let versions: [NoteVersion]
    public let drawioBacklinks: [DrawioNoteBacklink]
    public let crossLinks: [ResolvedCrossLinkSummary]
    public let onSelectNote: (UUID) -> Void
    public let onSelectHeading: (UUID) -> Void
    public let onAddTag: (String) -> Void
    public let onRemoveTag: (String) -> Void
    public let onSaveVersionSnapshot: () -> Void
    public let onRestoreVersion: (NoteVersion) -> Void
    public let onOpenFullGraph: () -> Void
    public let onLocateInDrawio: ((DrawioNoteBacklink) -> Void)?
    public let onCompileNoteToDrawio: (() -> Void)?
    public let onOpenCrossLink: ((ResolvedCrossLinkSummary) -> Void)?
    public let onSendToStudyStudio: (() -> Void)?
    public let onConvertToBlockPage: (() -> Void)?
    public let onGenerateMindMap: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    // Collapsible section states
    @State private var isOutlineExpanded: Bool = true
    @State private var isStatsExpanded: Bool = true
    @State private var isTagsExpanded: Bool = true
    @State private var isLinksExpanded: Bool = true
    @State private var isConnectedStudiosExpanded: Bool = true
    @State private var isDrawioExpanded: Bool = true
    @State private var isMiniGraphExpanded: Bool = true
    @State private var isHistoryExpanded: Bool = true

    // Interactive state
    @State private var collapsedOutlineIds: Set<UUID> = []
    @State private var isAddingTag: Bool = false
    @State private var newTagDraft: String = ""
    @State private var expandedDiffVersionIds: Set<UUID> = []
    @State private var hoveredDrawioBacklinkId: String? = nil
    @State private var isCompileToDrawioHovered: Bool = false
    @FocusState private var isTagInputFocused: Bool

    public init(
        note: Note,
        backlinks: [NoteLink],
        outgoingLinks: [NoteLink],
        allNotes: [Note],
        allFolders: [Folder],
        versions: [NoteVersion],
        drawioBacklinks: [DrawioNoteBacklink] = [],
        crossLinks: [ResolvedCrossLinkSummary] = [],
        onSelectNote: @escaping (UUID) -> Void,
        onSelectHeading: @escaping (UUID) -> Void,
        onAddTag: @escaping (String) -> Void,
        onRemoveTag: @escaping (String) -> Void,
        onSaveVersionSnapshot: @escaping () -> Void,
        onRestoreVersion: @escaping (NoteVersion) -> Void,
        onOpenFullGraph: @escaping () -> Void,
        onLocateInDrawio: ((DrawioNoteBacklink) -> Void)? = nil,
        onCompileNoteToDrawio: (() -> Void)? = nil,
        onOpenCrossLink: ((ResolvedCrossLinkSummary) -> Void)? = nil,
        onSendToStudyStudio: (() -> Void)? = nil,
        onConvertToBlockPage: (() -> Void)? = nil,
        onGenerateMindMap: (() -> Void)? = nil
    ) {
        self.note = note
        self.backlinks = backlinks
        self.outgoingLinks = outgoingLinks
        self.allNotes = allNotes
        self.allFolders = allFolders
        self.versions = versions
        self.drawioBacklinks = drawioBacklinks
        self.crossLinks = crossLinks
        self.onSelectNote = onSelectNote
        self.onSelectHeading = onSelectHeading
        self.onAddTag = onAddTag
        self.onRemoveTag = onRemoveTag
        self.onSaveVersionSnapshot = onSaveVersionSnapshot
        self.onRestoreVersion = onRestoreVersion
        self.onOpenFullGraph = onOpenFullGraph
        self.onLocateInDrawio = onLocateInDrawio
        self.onCompileNoteToDrawio = onCompileNoteToDrawio
        self.onOpenCrossLink = onOpenCrossLink
        self.onSendToStudyStudio = onSendToStudyStudio
        self.onConvertToBlockPage = onConvertToBlockPage
        self.onGenerateMindMap = onGenerateMindMap
    }

    // MARK: - Derived Data

    private var notesById: [UUID: Note] {
        Dictionary(uniqueKeysWithValues: allNotes.map { ($0.id, $0) })
    }

    private var foldersById: [UUID: Folder] {
        Dictionary(uniqueKeysWithValues: allFolders.map { ($0.id, $0) })
    }

    private var outlineItems: [OutlineHeadingItem] {
        OutlineExtractor.extractHierarchy(from: note.document)
    }

    private var stats: NoteStatistics {
        OutlineExtractor.computeStatistics(for: note)
    }

    private var currentPlainText: String {
        note.plainText.isEmpty ? LinkAndTagParser.renderPlainText(from: note.document) : note.plainText
    }

    private var isLockedRedacted: Bool {
        note.isLocked && currentPlainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    nonisolated internal static func filterVisibleOutgoingLinks(_ links: [NoteLink], notesById: [UUID: Note]) -> [NoteLink] {
        links.filter { link in
            guard let target = notesById[link.targetNoteId], !target.isDeleted, !target.isLocked else {
                return false
            }
            return true
        }
    }

    nonisolated internal static func filterVisibleBacklinks(_ links: [NoteLink], notesById: [UUID: Note]) -> [NoteLink] {
        links.filter { link in
            guard let source = notesById[link.sourceNoteId], !source.isDeleted, !source.isLocked else {
                return false
            }
            return true
        }
    }

    private var visibleOutgoingLinks: [NoteLink] {
        Self.filterVisibleOutgoingLinks(outgoingLinks, notesById: notesById)
    }

    private var visibleBacklinks: [NoteLink] {
        Self.filterVisibleBacklinks(backlinks, notesById: notesById)
    }

    private var miniGraphLinks: [NoteLink] {
        var unique: [String: NoteLink] = [:]
        for link in visibleOutgoingLinks { unique[link.id] = link }
        for link in visibleBacklinks { unique[link.id] = link }
        return Array(unique.values)
    }

    private var sortedVersions: [NoteVersion] {
        versions.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - Body

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 12) {
                inspectorHeader

                // 1. Outline (TOC)
                InspectorSection(
                    title: "Outline",
                    systemImage: "list.bullet.indent",
                    badge: stats.headingCount > 0 ? "\(stats.headingCount)" : nil,
                    isExpanded: $isOutlineExpanded
                ) {
                    outlineContent
                }

                // 2. Stats & Progress
                InspectorSection(
                    title: "Stats & Progress",
                    systemImage: "chart.bar.doc.horizontal",
                    badge: nil,
                    isExpanded: $isStatsExpanded
                ) {
                    statsContent
                }

                // 3. Tags
                InspectorSection(
                    title: "Tags",
                    systemImage: "number",
                    badge: uniqueDisplayTags.isEmpty ? nil : "\(uniqueDisplayTags.count)",
                    isExpanded: $isTagsExpanded
                ) {
                    tagsContent
                }

                // 4. Links & Backlinks
                InspectorSection(
                    title: "Links & Backlinks",
                    systemImage: "link",
                    badge: (visibleOutgoingLinks.count + visibleBacklinks.count) > 0 ? "\(visibleOutgoingLinks.count + visibleBacklinks.count)" : nil,
                    isExpanded: $isLinksExpanded
                ) {
                    linksContent
                }

                // 4.2 Connected Studios (Study · Block Pages · Mind Maps)
                InspectorSection(
                    title: "Connected Studios",
                    systemImage: "sparkles.rectangle.stack",
                    badge: crossLinks.isEmpty ? nil : "\(crossLinks.count)",
                    isExpanded: $isConnectedStudiosExpanded
                ) {
                    connectedStudiosContent
                }

                // 4.5 Draw.io Diagrams Backlinks & Spotlight Jump
                InspectorSection(
                    title: "Draw.io Diagrams",
                    systemImage: "flowchart",
                    badge: drawioBacklinks.isEmpty ? nil : "\(drawioBacklinks.count)",
                    isExpanded: $isDrawioExpanded
                ) {
                    drawioBacklinksContent
                }

                // 5. Mini Local Graph
                InspectorSection(
                    title: "Local Graph",
                    systemImage: "circle.hexagongrid.fill",
                    badge: nil,
                    isExpanded: $isMiniGraphExpanded
                ) {
                    miniGraphContent
                }

                // 6. Version History
                InspectorSection(
                    title: "Version History",
                    systemImage: "clock.arrow.circlepath",
                    badge: versions.isEmpty ? nil : "\(versions.count)",
                    isExpanded: $isHistoryExpanded
                ) {
                    versionHistoryContent
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 265, idealWidth: 280, maxWidth: 300)
        .background(inspectorBackground)
        .onChange(of: note.id) { _, _ in
            isAddingTag = false
            newTagDraft = ""
            expandedDiffVersionIds.removeAll()
        }
    }

    // MARK: - Header

    private var inspectorHeader: some View {
        let folder = foldersById[note.folderId]
        let folderHex = GraphTheme.resolvedFolderColorHex(folderId: note.folderId, explicitHex: folder?.colorHex)

        return HStack(spacing: 8) {
            Circle()
                .fill(GraphTheme.swiftUIColor(hex: folderHex))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 1) {
                Text(note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Note" : note.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(folder?.name ?? "Notes")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if note.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(GraphTheme.accentYellow)
                    .help("Pinned Note")
            }
            if note.isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(GraphTheme.accentYellow)
                    .help("Locked Note")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardBorderColor, lineWidth: 1)
        )
    }

    // MARK: - 1. Outline (TOC)

    @ViewBuilder
    private var outlineContent: some View {
        if isLockedRedacted {
            emptyHint(icon: "lock.shield", text: "Unlock this note to browse its outline.")
        } else if outlineItems.isEmpty {
            emptyHint(icon: "text.alignleft", text: "Add Title, Heading, or Subheading styles to generate a table of contents.")
        } else {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(outlineItems) { item in
                    outlineRow(item, visualDepth: 0)
                }
            }
        }
    }

    private func outlineRow(_ item: OutlineHeadingItem, visualDepth: Int) -> AnyView {
        let isCollapsedHere = collapsedOutlineIds.contains(item.id)
        let hasChildren = !item.children.isEmpty

        return AnyView(
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if hasChildren {
                        Button {
                            if isCollapsedHere {
                                collapsedOutlineIds.remove(item.id)
                            } else {
                                collapsedOutlineIds.insert(item.id)
                            }
                        } label: {
                            Image(systemName: isCollapsedHere ? "chevron.right" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 14, height: 14)
                        }
                        .buttonStyle(.plain)
                        .drawioPointingHand()
                    } else {
                        Circle()
                            .fill(item.level == 0 ? GraphTheme.accentYellow : Color.secondary.opacity(0.45))
                            .frame(width: item.level == 0 ? 5 : 4, height: item.level == 0 ? 5 : 4)
                            .frame(width: 14, height: 14)
                    }

                    Button {
                        onSelectHeading(item.paragraphId)
                    } label: {
                        HStack(spacing: 4) {
                            Text(item.text)
                                .font(outlineFont(for: item.level))
                                .foregroundStyle(item.level == 0 ? Color.primary : Color.primary.opacity(0.88))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                            if item.isCollapsed {
                                Image(systemName: "arrow.right.to.line.compact")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.tertiary)
                                    .help("Section collapsed in editor")
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(InspectorHoverRowButtonStyle())
                    .drawioPointingHand()
                }
                .padding(.leading, CGFloat(visualDepth) * 12)

                if hasChildren && !isCollapsedHere {
                    ForEach(item.children) { child in
                        outlineRow(child, visualDepth: visualDepth + 1)
                    }
                }
            }
        )
    }

    private func outlineFont(for level: Int) -> Font {
        switch level {
        case 0: return .system(size: 12, weight: .semibold)
        case 1: return .system(size: 11.5, weight: .medium)
        default: return .system(size: 11, weight: .regular)
        }
    }

    // MARK: - 2. Stats & Progress

    private var statsContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLockedRedacted {
                emptyHint(icon: "lock.shield", text: "Unlock this note to view word count and checklist progress.")
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    statTile(title: "Words", value: "\(stats.wordCount)")
                    statTile(title: "Characters", value: "\(stats.characterCount)")
                    statTile(title: "Reading", value: stats.readingTimeLabel)
                    statTile(title: "Links", value: "\(visibleOutgoingLinks.count + visibleBacklinks.count)")
                }

                // Checklist Completion Bar
                let progress = stats.checklistProgress
                if progress.total > 0 {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Label("Checklist", systemImage: progress.isComplete ? "checkmark.circle.fill" : "checklist")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(progress.isComplete ? .green : .secondary)
                            Spacer()
                            Text("\(progress.completed)/\(progress.total) (\(progress.percentage)%)")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(progress.isComplete ? .green : GraphTheme.accentYellow)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.09))
                                Capsule()
                                    .fill(progress.isComplete ? Color.green : GraphTheme.accentYellow)
                                    .frame(width: max(progress.completed > 0 ? 6 : 0, geo.size.width * progress.ratio))
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(.top, 2)
                }
            }

            Divider()
                .opacity(0.6)

            // Created & Edited Timestamps
            VStack(alignment: .leading, spacing: 4) {
                timestampRow(label: "Edited", date: note.updatedAt)
                timestampRow(label: "Created", date: note.createdAt)
            }
        }
    }

    private func statTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
        )
    }

    private func timestampRow(label: String, date: Date) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(date.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.85))
        }
    }

    // MARK: - 3. Tags

    private var uniqueDisplayTags: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in note.tags {
            let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    @ViewBuilder
    private var tagsContent: some View {
        if isLockedRedacted {
            emptyHint(icon: "lock.shield", text: "Unlock this note to view or edit tags.")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                InspectorFlowLayout(spacing: 6) {
                    ForEach(uniqueDisplayTags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text("#\(tag)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(GraphTheme.accentYellow)
                            Button {
                                onRemoveTag(tag)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .drawioPointingHand()
                            .help("Remove #\(tag)")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(GraphTheme.accentYellow.opacity(colorScheme == .dark ? 0.16 : 0.14))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(GraphTheme.accentYellow.opacity(0.35), lineWidth: 0.8)
                        )
                    }

                    if !isAddingTag {
                        Button {
                            isAddingTag = true
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Add tag")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                            )
                        }
                        .buttonStyle(.plain)
                        .drawioPointingHand()
                    }
                }

                if isAddingTag {
                    HStack(spacing: 6) {
                        Text("#")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(GraphTheme.accentYellow)
                        TextField("tag-name", text: $newTagDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .focused($isTagInputFocused)
                            .onAppear {
                                DispatchQueue.main.async {
                                    isTagInputFocused = true
                                }
                            }
                            .onSubmit {
                                commitNewTag()
                            }
                        Button {
                            commitNewTag()
                        } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(GraphTheme.accentYellow)
                        }
                        .buttonStyle(.plain)
                        .drawioPointingHand(!sanitizedDraftTag.isEmpty)
                        .disabled(sanitizedDraftTag.isEmpty)

                        Button {
                            newTagDraft = ""
                            isAddingTag = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .drawioPointingHand()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(GraphTheme.accentYellow.opacity(0.65), lineWidth: 1)
                    )
                }
            }
        }
    }

    private var sanitizedDraftTag: String {
        newTagDraft
            .trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
            .replacingOccurrences(of: " ", with: "-")
    }

    private func commitNewTag() {
        let cleaned = sanitizedDraftTag
        guard !cleaned.isEmpty else {
            isAddingTag = false
            return
        }
        let exists = note.tags.contains { $0.caseInsensitiveCompare(cleaned) == .orderedSame }
        if !exists {
            onAddTag(cleaned)
        }
        newTagDraft = ""
        isAddingTag = false
    }

    // MARK: - 4. Links & Backlinks

    private var linksContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Outgoing links
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Label("Outgoing", systemImage: "arrow.up.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(visibleOutgoingLinks.count)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                if visibleOutgoingLinks.isEmpty {
                    Text("No outgoing links. Type [[Note Title]] to connect notes.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 2)
                } else {
                    ForEach(visibleOutgoingLinks) { link in
                        let targetNote = notesById[link.targetNoteId]
                        linkCard(
                            title: targetNote?.title ?? link.targetTitle,
                            folderId: targetNote?.folderId,
                            snippet: link.contextSnippet,
                            directionIcon: "arrow.up.right"
                        ) {
                            onSelectNote(link.targetNoteId)
                        }
                    }
                }
            }

            Divider()
                .opacity(0.55)

            // Incoming backlinks
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Label("Backlinks", systemImage: "arrow.down.left")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(visibleBacklinks.count)")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                if visibleBacklinks.isEmpty {
                    Text("No other notes link here yet.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 2)
                } else {
                    ForEach(visibleBacklinks) { link in
                        let sourceNote = notesById[link.sourceNoteId]
                        linkCard(
                            title: sourceNote?.title ?? "Untitled Note",
                            folderId: sourceNote?.folderId,
                            snippet: link.contextSnippet,
                            directionIcon: "arrow.down.left"
                        ) {
                            onSelectNote(link.sourceNoteId)
                        }
                    }
                }
            }
        }
    }

    private func linkCard(
        title: String,
        folderId: UUID?,
        snippet: String,
        directionIcon: String,
        action: @escaping () -> Void
    ) -> some View {
        let folder = folderId.flatMap { foldersById[$0] }
        let colorHex = folderId.map { GraphTheme.resolvedFolderColorHex(folderId: $0, explicitHex: folder?.colorHex) }
            ?? GraphTheme.accentYellowHex
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Note" : title
        let trimmedSnippet = snippet.trimmingCharacters(in: .whitespacesAndNewlines)

        return Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(GraphTheme.swiftUIColor(hex: colorHex))
                        .frame(width: 6.5, height: 6.5)
                    Text(displayTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: directionIcon)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(GraphTheme.accentYellow)
                }
                if !trimmedSnippet.isEmpty {
                    Text(trimmedSnippet)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .drawioPointingHand()
    }

    // MARK: - 5. Mini Local Graph

    private var miniGraphContent: some View {
        VStack(spacing: 8) {
            KnowledgeGraphView(
                notes: allNotes,
                folders: allFolders,
                links: miniGraphLinks,
                selectedNoteId: note.id,
                isMiniMode: true,
                onSelectNote: onSelectNote
            )
            .frame(height: 175)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black.opacity(0.24) : Color.primary.opacity(0.03))
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            Button(action: onOpenFullGraph) {
                HStack(spacing: 6) {
                    Image(systemName: "circle.hexagongrid.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Open Full Graph")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(GraphTheme.accentYellow)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(GraphTheme.accentYellow.opacity(colorScheme == .dark ? 0.16 : 0.13))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(GraphTheme.accentYellow.opacity(0.35), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .drawioPointingHand()
        }
    }

    // MARK: - 6. Version History

    @ViewBuilder
    private var versionHistoryContent: some View {
        if isLockedRedacted {
            emptyHint(icon: "lock.shield", text: "Unlock this note to save snapshots or restore version history.")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Button(action: onSaveVersionSnapshot) {
                    HStack(spacing: 5) {
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Save Snapshot")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .drawioPointingHand()

                if sortedVersions.isEmpty {
                    emptyHint(icon: "clock", text: "No snapshots saved yet. Save a snapshot before major edits.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(sortedVersions) { version in
                            versionRow(version)
                        }
                    }
                }
            }
        }
    }

    private func versionRow(_ version: NoteVersion) -> some View {
        let isDiffExpanded = expandedDiffVersionIds.contains(version.id)
        let expandedDiff: VersionDiffResult? = isDiffExpanded
            ? VersionDiffEngine.diff(snapshotText: version.plainText, currentText: currentPlainText)
            : nil
        let isExactMatch = version.plainText == currentPlainText
        let snapshotWordCount = version.plainText.split { $0.isWhitespace || $0.isNewline }.count
        let wordDelta = stats.wordCount - snapshotWordCount

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(version.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    HStack(spacing: 5) {
                        Text(version.reason.isEmpty ? "Snapshot" : version.reason)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let diff = expandedDiff {
                            if diff.hasChanges {
                                Text("+\(diff.addedCount)/-\(diff.removedCount)")
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(GraphTheme.accentYellow)
                            } else {
                                Text("Identical")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                        } else if isExactMatch {
                            Text("Identical")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                        } else if wordDelta != 0 {
                            Text(wordDelta > 0 ? "+\(wordDelta)w" : "\(wordDelta)w")
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(GraphTheme.accentYellow)
                        } else {
                            Text("Modified")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(GraphTheme.accentYellow)
                        }
                    }
                }

                Spacer(minLength: 4)

                // Expand/Collapse Diff Preview button
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isDiffExpanded {
                            expandedDiffVersionIds.remove(version.id)
                        } else {
                            expandedDiffVersionIds.insert(version.id)
                        }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text("Diff")
                        Image(systemName: isDiffExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .drawioPointingHand()
                .help("Compare snapshot against current note")

                // 1-click Restore button
                Button {
                    onRestoreVersion(version)
                } label: {
                    Text("Restore")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(GraphTheme.accentYellow)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(GraphTheme.accentYellow.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .drawioPointingHand()
                .help("Restore note to this snapshot")
            }

            if let diff = expandedDiff {
                versionDiffPreview(diff)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isDiffExpanded ? GraphTheme.accentYellow.opacity(0.45) : Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private func versionDiffPreview(_ diff: VersionDiffResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !diff.hasChanges {
                Text("Matches current note content.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(6)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        ForEach(diff.lines.prefix(60)) { line in
                            HStack(alignment: .top, spacing: 4) {
                                Text(diffPrefix(for: line.kind))
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(diffTextColor(for: line.kind))
                                    .frame(width: 10, alignment: .center)
                                Text(line.text.isEmpty ? " " : line.text)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(diffTextColor(for: line.kind))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(diffRowBackground(for: line.kind))
                        }
                    }
                }
                .frame(maxHeight: 135)
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(colorScheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
            }
        }
    }

    private func diffPrefix(for kind: VersionDiffLine.Kind) -> String {
        switch kind {
        case .added: return "+"
        case .removed: return "−"
        case .unchanged: return " "
        }
    }

    private func diffTextColor(for kind: VersionDiffLine.Kind) -> Color {
        switch kind {
        case .added: return .green
        case .removed: return .red
        case .unchanged: return .secondary
        }
    }

    private func diffRowBackground(for kind: VersionDiffLine.Kind) -> Color {
        switch kind {
        case .added: return Color.green.opacity(colorScheme == .dark ? 0.16 : 0.11)
        case .removed: return Color.red.opacity(colorScheme == .dark ? 0.16 : 0.11)
        case .unchanged: return Color.clear
        }
    }

    // MARK: - Shared Styling Helpers

    private func emptyHint(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    private var inspectorBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.125, green: 0.125, blue: 0.135)
            : Color(red: 0.968, green: 0.965, blue: 0.955)
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.045)
            : Color.white.opacity(0.82)
    }

    private var cardBorderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.07)
    }

    // MARK: - Connected Studios (MarginNote Study / Notion Block Pages / XMind Mind Maps)

    @ViewBuilder
    private var connectedStudiosContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !crossLinks.isEmpty {
                ForEach(crossLinks) { item in
                    Button {
                        onOpenCrossLink?(item)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: item.iconName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(GraphTheme.accentYellow)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if !item.subtitle.isEmpty {
                                    Text(item.subtitle)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .drawioPointingHand()
                }
            } else {
                emptyHint(icon: "sparkles.rectangle.stack", text: "Transform or link this note across Study Studio, Block Pages, or Mind Maps.")
            }

            if !isLockedRedacted {
                VStack(spacing: 5) {
                    if let onGenerateMindMap {
                        studioActionButton(title: "Generate Mind Map (⌘8)", icon: "arrow.triangle.branch", action: onGenerateMindMap)
                    }
                    if let onConvertToBlockPage {
                        studioActionButton(title: "Open in Block Pages (⌘7)", icon: "square.grid.2x2", action: onConvertToBlockPage)
                    }
                    if let onSendToStudyStudio {
                        studioActionButton(title: "Open in Study Studio (⌘6)", icon: "book.pages", action: onSendToStudyStudio)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func studioActionButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(GraphTheme.accentYellow)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(GraphTheme.accentYellow.opacity(colorScheme == .dark ? 0.12 : 0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(GraphTheme.accentYellow.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .drawioPointingHand()
    }

    // MARK: - Draw.io Reverse Backlinks & Vector Preview Cards

    @ViewBuilder
    private var drawioBacklinksContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if drawioBacklinks.isEmpty {
                emptyHint(icon: "flowchart", text: "This note is not yet bound to any Draw.io node.")
            } else {
                ForEach(drawioBacklinks) { item in
                    let isHovered = (hoveredDrawioBacklinkId == item.id)
                    let accent = GraphTheme.swiftUIColor(hex: item.diagramAccentHex)
                    Button {
                        onLocateInDrawio?(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            if let svg = item.svgPreview, !svg.isEmpty {
                                DrawioSVGThumbnailView(
                                    svgMarkup: svg,
                                    fallbackIcon: item.diagramIcon,
                                    accentColor: accent
                                )
                                .frame(height: 82)
                            }
                            HStack(spacing: 6) {
                                Image(systemName: item.diagramIcon)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.diagramTitle)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(item.pageName) · \(item.cellLabel.isEmpty ? "Node" : item.cellLabel)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 2)
                                Image(systemName: "scope")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .scaleEffect(isHovered ? 1.08 : 1.0)
                            }
                        }
                        .padding(7.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    isHovered
                                        ? accent.opacity(colorScheme == .dark ? 0.14 : 0.09)
                                        : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isHovered
                                        ? accent.opacity(colorScheme == .dark ? 0.45 : 0.35)
                                        : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06),
                                    lineWidth: 1
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .drawioPointingHand()
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.14)) {
                            if hovering {
                                hoveredDrawioBacklinkId = item.id
                            } else if hoveredDrawioBacklinkId == item.id {
                                hoveredDrawioBacklinkId = nil
                            }
                        }
                    }
                    .help("跳转至 Draw.io 画布并聚光灯聚焦此节点")
                }
            }

            if let onCompileNoteToDrawio, !isLockedRedacted {
                Button(action: onCompileNoteToDrawio) {
                    HStack(spacing: 5) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 11, weight: .semibold))
                        Text("将此笔记大纲生成 Draw.io 架构图")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(colorScheme == .dark ? Color(red: 0.98, green: 0.64, blue: 0.22) : Color(red: 0.82, green: 0.42, blue: 0.02))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.orange.opacity(isCompileToDrawioHovered ? (colorScheme == .dark ? 0.24 : 0.20) : (colorScheme == .dark ? 0.16 : 0.13)))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.orange.opacity(isCompileToDrawioHovered ? 0.45 : 0.28), lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .drawioPointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isCompileToDrawioHovered = hovering
                    }
                }
            }
        }
    }
}

// MARK: - Reusable Inspector Section Card

private struct InspectorSection<Content: View>: View {
    let title: String
    let systemImage: String
    let badge: String?
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(GraphTheme.accentYellow)
                        .frame(width: 15)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .drawioPointingHand()

            if isExpanded {
                Divider()
                    .opacity(0.55)
                    .padding(.horizontal, 8)
                content()
                    .padding(10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.045) : Color.white.opacity(0.84))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07),
                    lineWidth: 1
                )
        )
    }
}

// MARK: - Subtle Hover Button Style & Flow Layout

private struct InspectorHoverRowButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? GraphTheme.accentYellow.opacity(0.22)
                            : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                    )
            )
            .onHover { isHovered = $0 }
    }
}

/// Native macOS 14+ wrapping flow layout for interactive `#tag` pills.
private struct InspectorFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 250
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
