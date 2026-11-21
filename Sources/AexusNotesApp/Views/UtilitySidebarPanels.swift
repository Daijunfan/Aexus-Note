import SwiftUI
import AexusCore
import AexusGraph

// MARK: - 1. Attachments Sidebar Panel

/// Dedicated VS Code-style Attachments sidebar panel with luminous Light Paper storage summary,
/// proportional type breakdown bar, category filter rows bound to `appState.selectedAttachmentKindFilter`,
/// and quick-jump recent attachments.
public struct AttachmentsSidebarPanel: View {
    @ObservedObject public var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    private var totalItemCount: Int {
        appState.attachmentCount(for: nil)
    }

    private var formattedTotalSize: String {
        UtilityPanelFormatters.byteSize(appState.totalAttachmentsBytes)
    }

    private var accessibleAccent: Color {
        AppleNotesTheme.accessibleAccentText(for: appState.settings.accentColorHex)
    }

    private var recentVisibleAttachments: [Attachment] {
        appState.visibleAttachments
            .filter { attachment in
                if let activeKind = appState.selectedAttachmentKindFilter {
                    return attachment.kind == activeKind
                }
                return true
            }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(6)
            .map { $0 }
    }

    public var body: some View {
        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    storageSummaryCard
                    categoryFilterList

                    if !recentVisibleAttachments.isEmpty {
                        HairlineDivider(axis: .horizontal)
                            .padding(.horizontal, 4)
                        recentAttachmentsSection
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
    }

    private var panelHeader: some View {
        HStack(spacing: 6) {
            Text("ATTACHMENTS")
                .font(AppleNotesTheme.panelHeaderFont)
                .tracking(0.8)
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer()

            if appState.selectedAttachmentKindFilter != nil {
                Button {
                    appState.selectedAttachmentKindFilter = nil
                } label: {
                    Text("Show All")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accessibleAccent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private var storageSummaryCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor))
                        .frame(width: 28, height: 28)

                    Image(systemName: "externaldrive.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(appState.accentColor)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("Library Media")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)

                    Text("\(totalItemCount) \(totalItemCount == 1 ? "item" : "items") · \(formattedTotalSize)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .monospacedDigit()
                }

                Spacer(minLength: 0)
            }

            // Proportional storage breakdown bar across kinds
            if totalItemCount > 0 {
                let nonEmptyKinds = Self.typedCategories.filter { appState.attachmentCount(for: $0.kind) > 0 }
                GeometryReader { proxy in
                    let spacingTotal = CGFloat(max(0, nonEmptyKinds.count - 1)) * 1.5
                    let availableWidth = max(0, proxy.size.width - spacingTotal)
                    HStack(spacing: 1.5) {
                        ForEach(nonEmptyKinds) { category in
                            let count = appState.attachmentCount(for: category.kind)
                            let ratio = CGFloat(count) / CGFloat(max(1, totalItemCount))
                            Capsule()
                                .fill(category.tint)
                                .frame(width: max(4, availableWidth * ratio), height: 4.5)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                }
                .frame(height: 5)
            } else {
                Capsule()
                    .fill(AppleNotesTheme.hairlineDivider)
                    .frame(height: 4)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(AppleNotesTheme.secondarySurface.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
        )
    }

    private var categoryFilterList: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("CATEGORIES")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            ForEach(Self.allCategories) { category in
                let count = appState.attachmentCount(for: category.kind)
                let bytes = bytesForKind(category.kind)
                let isSelected = appState.selectedAttachmentKindFilter == category.kind

                AttachmentCategoryRow(
                    category: category,
                    count: count,
                    sizeLabel: count > 0 ? UtilityPanelFormatters.byteSize(bytes) : nil,
                    isSelected: isSelected,
                    accentColor: appState.accentColor
                ) {
                    appState.selectedAttachmentKindFilter = category.kind
                    if appState.viewMode != .attachments {
                        appState.viewMode = .attachments
                    }
                }
            }
        }
    }

    private var recentAttachmentsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("RECENT FILES")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            ForEach(recentVisibleAttachments) { attachment in
                let noteTitle = appState.notesById[attachment.noteId]?.title ?? "Untitled Note"
                RecentAttachmentMiniRow(
                    attachment: attachment,
                    noteTitle: noteTitle.isEmpty ? "Untitled Note" : noteTitle,
                    accentColor: appState.accentColor
                ) {
                    appState.navigateToNote(id: attachment.noteId)
                }
            }
        }
    }

    private func bytesForKind(_ kind: AttachmentKind?) -> Int64 {
        guard let kind else { return appState.totalAttachmentsBytes }
        return appState.visibleAttachments
            .filter { $0.kind == kind }
            .reduce(0) { $0 + max(0, $1.byteSize) }
    }

    private static let allCategories: [AttachmentCategoryItem] = [
        AttachmentCategoryItem(kind: nil, title: "All Attachments", icon: "square.grid.2x2", tint: AppleNotesTheme.goldenYellow),
        AttachmentCategoryItem(kind: .image, title: "Photos & Scans", icon: "photo.on.rectangle", tint: Color(hex: "#007AFF")),
        AttachmentCategoryItem(kind: .sketch, title: "Sketches", icon: "scribble.variable", tint: Color(hex: "#E5A900")),
        AttachmentCategoryItem(kind: .pdf, title: "PDFs & Documents", icon: "doc.richtext", tint: Color(hex: "#FF3B30")),
        AttachmentCategoryItem(kind: .audio, title: "Audio Recordings", icon: "waveform", tint: Color(hex: "#AF52DE")),
        AttachmentCategoryItem(kind: .file, title: "Other Files", icon: "doc.fill", tint: Color(hex: "#00C7BE"))
    ]

    private static let typedCategories: [AttachmentCategoryItem] = allCategories.filter { $0.kind != nil }
}

// MARK: - 2. Knowledge Graph Sidebar Panel

/// Dedicated VS Code-style Knowledge Graph sidebar panel displaying live network stats,
/// collapsible Top Connected Hubs, Unlinked / Orphan Notes, Folder Color Legend, and the
/// Phase 2 Obsidian Mindmap engine readiness indicator.
public struct GraphSidebarPanel: View {
    @ObservedObject public var appState: AppState

    @State private var isHubsExpanded: Bool = true
    @State private var isOrphansExpanded: Bool = true
    @State private var isLegendExpanded: Bool = true
    @State private var showAllOrphans: Bool = false

    public init(appState: AppState) {
        self.appState = appState
    }

    private var accessibleAccent: Color {
        AppleNotesTheme.accessibleAccentText(for: appState.settings.accentColorHex)
    }

    private var graphMetrics: GraphSidebarMetrics {
        GraphSidebarMetrics.compute(
            notes: appState.unlockedActiveNotes,
            links: appState.allLinks
        )
    }

    public var body: some View {
        let metrics = graphMetrics

        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statsCardsSection(metrics: metrics)
                    hubsSection(metrics: metrics)
                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)
                    orphansSection(metrics: metrics)
                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)
                    folderLegendSection
                    mindmapPhaseBadge
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
    }

    private var panelHeader: some View {
        HStack(spacing: 6) {
            Text("KNOWLEDGE GRAPH")
                .font(AppleNotesTheme.panelHeaderFont)
                .tracking(0.8)
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer()

            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(appState.accentColor)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private func statsCardsSection(metrics: GraphSidebarMetrics) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                GraphStatCard(
                    title: "Notes",
                    value: metrics.totalNotes,
                    icon: "doc.text.fill",
                    tint: appState.accentColor
                )
                GraphStatCard(
                    title: "Links",
                    value: metrics.totalLinks,
                    icon: "link",
                    tint: Color(hex: "#007AFF")
                )
                GraphStatCard(
                    title: "Connected",
                    value: metrics.connectedCount,
                    icon: "circle.hexagongrid.fill",
                    tint: Color(hex: "#34C759")
                )
            }

            // Connectivity micro-bar
            let ratio: Double = metrics.totalNotes > 0
                ? Double(metrics.connectedCount) / Double(metrics.totalNotes)
                : 0
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Graph Connectivity")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                    Spacer()
                    Text("\(Int((ratio * 100).rounded()))% linked")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .monospacedDigit()
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppleNotesTheme.hairlineDivider)
                            .frame(height: 4)
                        Capsule()
                            .fill(appState.accentColor)
                            .frame(width: max(ratio > 0 ? 6 : 0, proxy.size.width * CGFloat(ratio)), height: 4)
                    }
                }
                .frame(height: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppleNotesTheme.secondarySurface.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
            )
        }
    }

    private func hubsSection(metrics: GraphSidebarMetrics) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            collapsibleHeader(
                title: "TOP CONNECTED HUBS",
                count: metrics.topHubs.count,
                isExpanded: $isHubsExpanded
            )

            if isHubsExpanded {
                if metrics.topHubs.isEmpty {
                    Text("Connect notes with [[Note Title]] or ⌘K to grow knowledge hubs.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 2.5) {
                        ForEach(metrics.topHubs, id: \.note.id) { entry in
                            let folder = appState.foldersById[entry.note.folderId]
                            let dotHex = GraphTheme.resolvedFolderColorHex(
                                folderId: entry.note.folderId,
                                explicitHex: folder?.colorHex
                            )

                            GraphNoteHubRow(
                                note: entry.note,
                                folderColor: Color(hex: dotHex),
                                badgeText: "\(entry.degree)",
                                badgeIcon: "link",
                                isSelected: appState.selectedNoteId == entry.note.id,
                                accentColor: appState.accentColor,
                                onSelect: {
                                    selectInGraphOrOpen(entry.note.id)
                                },
                                onOpenInEditor: {
                                    appState.navigateToNote(id: entry.note.id)
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    private func orphansSection(metrics: GraphSidebarMetrics) -> some View {
        let visibleOrphans = showAllOrphans
            ? metrics.orphanNotes
            : Array(metrics.orphanNotes.prefix(8))

        return VStack(alignment: .leading, spacing: 5) {
            collapsibleHeader(
                title: "UNLINKED NOTES",
                count: metrics.orphanNotes.count,
                isExpanded: $isOrphansExpanded
            )

            if isOrphansExpanded {
                if metrics.orphanNotes.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color(hex: "#34C759"))
                        Text("Every active note is linked!")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                } else {
                    VStack(spacing: 2.5) {
                        ForEach(visibleOrphans) { note in
                            let folder = appState.foldersById[note.folderId]
                            let dotHex = GraphTheme.resolvedFolderColorHex(
                                folderId: note.folderId,
                                explicitHex: folder?.colorHex
                            )

                            GraphNoteHubRow(
                                note: note,
                                folderColor: Color(hex: dotHex),
                                badgeText: nil,
                                badgeIcon: nil,
                                isSelected: appState.selectedNoteId == note.id,
                                accentColor: appState.accentColor,
                                onSelect: {
                                    selectInGraphOrOpen(note.id)
                                },
                                onOpenInEditor: {
                                    appState.navigateToNote(id: note.id)
                                }
                            )
                        }

                        if metrics.orphanNotes.count > 8 {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    showAllOrphans.toggle()
                                }
                            } label: {
                                Text(showAllOrphans ? "Show fewer" : "Show all \(metrics.orphanNotes.count) unlinked notes")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(accessibleAccent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var folderLegendSection: some View {
        let countsByFolder = Dictionary(grouping: appState.unlockedActiveNotes, by: \.folderId)
            .mapValues(\.count)

        return VStack(alignment: .leading, spacing: 5) {
            collapsibleHeader(
                title: "FOLDER COLOR LEGEND",
                count: appState.folders.count,
                isExpanded: $isLegendExpanded
            )

            if isLegendExpanded {
                VStack(spacing: 3) {
                    ForEach(appState.folders) { folder in
                        let resolvedHex = GraphTheme.resolvedFolderColorHex(
                            folderId: folder.id,
                            explicitHex: folder.colorHex
                        )
                        GraphFolderLegendRow(
                            folderName: folder.name,
                            color: Color(hex: resolvedHex),
                            noteCount: countsByFolder[folder.id, default: 0]
                        )
                    }
                }
            }
        }
    }

    private var mindmapPhaseBadge: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(appState.accentColor.opacity(0.20))
                    .frame(width: 26, height: 26)

                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(appState.accentColor)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text("Phase 2 Mindmap Engine Ready")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                Text("Force · Radial · Mindmap layout protocols active")
                    .font(.system(size: 10))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(AppleNotesTheme.sidebarSelectedFill(accent: appState.accentColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(AppleNotesTheme.sidebarSelectedBorder(accent: appState.accentColor), lineWidth: 1)
        )
    }

    private func collapsibleHeader(title: String, count: Int, isExpanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func selectInGraphOrOpen(_ noteId: UUID) {
        if appState.viewMode == .graph {
            appState.selectedNoteId = noteId
            appState.selectedNoteIds = [noteId]
        } else {
            appState.navigateToNote(id: noteId)
        }
    }
}

// MARK: - 3. Recently Deleted (Trash) Sidebar Panel

/// Dedicated VS Code-style Recently Deleted sidebar panel with a clean 30-day retention banner,
/// safe confirmation for emptying trash, deletion timestamps, 1-click Restore buttons, and context menus.
public struct TrashSidebarPanel: View {
    @ObservedObject public var appState: AppState
    @State private var showEmptyConfirmation: Bool = false

    public init(appState: AppState) {
        self.appState = appState
    }

    private var sortedDeletedNotes: [Note] {
        appState.recentlyDeletedNotes.sorted { lhs, rhs in
            let leftDate = lhs.deletedAt ?? lhs.updatedAt
            let rightDate = rhs.deletedAt ?? rhs.updatedAt
            return leftDate > rightDate
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            retentionBanner
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)

            if sortedDeletedNotes.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(sortedDeletedNotes) { note in
                            TrashDeletedNoteRow(
                                note: note,
                                isSelected: appState.selectedNoteId == note.id,
                                accentColor: appState.accentColor,
                                onSelect: {
                                    appState.selectedDestination = .recentlyDeleted
                                    if appState.viewMode == .attachments || appState.viewMode == .graph {
                                        appState.viewMode = .list
                                    }
                                    appState.selectedNoteId = note.id
                                    appState.selectedNoteIds = [note.id]
                                },
                                onRestore: {
                                    restoreDeletedNote(note.id)
                                }
                            )
                            .contextMenu {
                                Button {
                                    restoreDeletedNote(note.id)
                                } label: {
                                    Label("Restore Note", systemImage: "arrow.uturn.backward")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    appState.deleteNote(noteId: note.id)
                                } label: {
                                    Label("Delete Permanently", systemImage: "trash.fill")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .alert("Empty Recently Deleted?", isPresented: $showEmptyConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete All Permanently", role: .destructive) {
                appState.emptyRecentlyDeleted()
            }
        } message: {
            let count = appState.recentlyDeletedNotes.count
            Text("All \(count) \(count == 1 ? "note" : "notes") in Recently Deleted will be permanently erased. This cannot be undone.")
        }
    }

    private var panelHeader: some View {
        HStack(spacing: 6) {
            Text("RECENTLY DELETED")
                .font(AppleNotesTheme.panelHeaderFont)
                .tracking(0.8)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)

            Spacer()

            Button(role: .destructive) {
                showEmptyConfirmation = true
            } label: {
                Text("Empty")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(
                        appState.recentlyDeletedNotes.isEmpty
                            ? AppleNotesTheme.tertiaryText
                            : Color.red
                    )
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(
                                appState.recentlyDeletedNotes.isEmpty
                                    ? Color.clear
                                    : Color.red.opacity(0.10)
                            )
                    )
            }
            .buttonStyle(.plain)
            .disabled(appState.recentlyDeletedNotes.isEmpty)
            .help("Permanently delete all notes in Recently Deleted")
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private var retentionBanner: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(appState.accentColor)
                .padding(.top, 1)

            Text("Notes are permanently removed after 30 days.")
                .font(.system(size: 11.5))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AppleNotesTheme.bannerBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
        )
    }

    private var emptyStateView: some View {
        VStack(spacing: 9) {
            Spacer()
            Image(systemName: "trash")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
            Text("No Deleted Notes")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)
            Text("Deleted notes stay here for 30 days so you can restore them anytime.")
                .font(.system(size: 11.5))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func restoreDeletedNote(_ noteId: UUID) {
        let wasSelected = appState.selectedNoteId == noteId
        appState.restoreNote(noteId: noteId)
        if wasSelected {
            let nextId = appState.recentlyDeletedNotes.first?.id
            appState.selectedNoteId = nextId
            appState.selectedNoteIds = nextId.map { [$0] } ?? []
        }
    }
}

// MARK: - Private Attachment Panel Helpers

private struct AttachmentCategoryItem: Identifiable {
    let kind: AttachmentKind?
    let title: String
    let icon: String
    let tint: Color

    var id: String { kind?.rawValue ?? "all" }
}

private struct AttachmentCategoryRow: View {
    let category: AttachmentCategoryItem
    let count: Int
    let sizeLabel: String?
    let isSelected: Bool
    let accentColor: Color
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(category.tint.opacity(isSelected ? 0.22 : 0.12))
                        .frame(width: 24, height: 24)

                    Image(systemName: category.icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(category.tint)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(category.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    if let sizeLabel {
                        Text(sizeLabel)
                            .font(.system(size: 10))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .monospacedDigit()
                    }
                }

                Spacer(minLength: 4)

                Text("\(count)")
                    .font(AppleNotesTheme.compactBadgeFont)
                    .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule()
                            .fill(isSelected ? accentColor.opacity(0.24) : AppleNotesTheme.secondarySurface)
                    )
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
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
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct RecentAttachmentMiniRow: View {
    let attachment: Attachment
    let noteTitle: String
    let accentColor: Color
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    private var iconName: String {
        switch attachment.kind {
        case .image: return "photo"
        case .sketch: return "scribble.variable"
        case .pdf: return "doc.richtext"
        case .audio: return "waveform"
        case .file: return "doc.fill"
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 7) {
                Image(systemName: iconName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(accentColor)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text(attachment.filename)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(noteTitle) · \(UtilityPanelFormatters.byteSize(attachment.byteSize))")
                        .font(.system(size: 10))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Jump to \"\(noteTitle)\"")
    }
}

// MARK: - Private Graph Panel Helpers

private struct GraphSidebarMetrics {
    struct HubEntry {
        let note: Note
        let degree: Int
    }

    let totalNotes: Int
    let totalLinks: Int
    let connectedCount: Int
    let topHubs: [HubEntry]
    let orphanNotes: [Note]

    static func compute(notes: [Note], links: [NoteLink]) -> GraphSidebarMetrics {
        let activeIds = Set(notes.map(\.id))
        var seenEdges = Set<String>()
        var degreeById: [UUID: Int] = [:]

        for link in links {
            guard link.sourceNoteId != link.targetNoteId,
                  activeIds.contains(link.sourceNoteId),
                  activeIds.contains(link.targetNoteId) else {
                continue
            }
            let key = "\(link.sourceNoteId.uuidString)->\(link.targetNoteId.uuidString)"
            guard seenEdges.insert(key).inserted else { continue }
            degreeById[link.sourceNoteId, default: 0] += 1
            degreeById[link.targetNoteId, default: 0] += 1
        }

        var connected = 0
        var hubs: [HubEntry] = []
        var orphans: [Note] = []

        for note in notes {
            let deg = degreeById[note.id, default: 0]
            if deg > 0 {
                connected += 1
                hubs.append(HubEntry(note: note, degree: deg))
            } else {
                orphans.append(note)
            }
        }

        hubs.sort { lhs, rhs in
            if lhs.degree != rhs.degree { return lhs.degree > rhs.degree }
            return lhs.note.updatedAt > rhs.note.updatedAt
        }
        orphans.sort { $0.updatedAt > $1.updatedAt }

        return GraphSidebarMetrics(
            totalNotes: notes.count,
            totalLinks: seenEdges.count,
            connectedCount: connected,
            topHubs: Array(hubs.prefix(6)),
            orphanNotes: orphans
        )
    }
}

private struct GraphStatCard: View {
    let title: String
    let value: Int
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)

            Text("\(value)")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .monospacedDigit()

            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(AppleNotesTheme.secondarySurface.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.5)
        )
    }
}

private struct GraphNoteHubRow: View {
    let note: Note
    let folderColor: Color
    let badgeText: String?
    let badgeIcon: String?
    let isSelected: Bool
    let accentColor: Color
    let onSelect: () -> Void
    let onOpenInEditor: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(folderColor)
                .frame(width: 7.5, height: 7.5)

            Text(note.title.isEmpty ? "Untitled Note" : note.title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            if isHovered {
                Button(action: onOpenInEditor) {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .help("Open note in editor")
            } else if let badgeText {
                HStack(spacing: 2.5) {
                    if let badgeIcon {
                        Image(systemName: badgeIcon)
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    Text(badgeText)
                        .font(AppleNotesTheme.compactBadgeFont)
                        .monospacedDigit()
                }
                .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    Capsule()
                        .fill(isSelected ? accentColor.opacity(0.24) : AppleNotesTheme.secondarySurface)
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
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
        .onTapGesture(count: 2) {
            onOpenInEditor()
        }
        .onTapGesture {
            onSelect()
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button {
                onSelect()
            } label: {
                Label("Highlight in Graph", systemImage: "scope")
            }
            Button {
                onOpenInEditor()
            } label: {
                Label("Open Note in Editor", systemImage: "doc.text")
            }
        }
    }
}

private struct GraphFolderLegendRow: View {
    let folderName: String
    let color: Color
    let noteCount: Int

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)

            Text(folderName)
                .font(.system(size: 12))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text("\(noteCount)")
                .font(AppleNotesTheme.compactBadgeFont)
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
    }
}

// MARK: - Private Trash Panel Row

private struct TrashDeletedNoteRow: View {
    let note: Note
    let isSelected: Bool
    let accentColor: Color
    let onSelect: () -> Void
    let onRestore: () -> Void

    @State private var isHovered: Bool = false

    private var deletionDate: Date {
        note.deletedAt ?? note.updatedAt
    }

    private var daysRemaining: Int {
        let elapsed = Calendar.current.dateComponents([.day], from: deletionDate, to: Date()).day ?? 0
        return max(0, 30 - elapsed)
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: note.isLocked ? "lock.fill" : "doc.text")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isSelected ? accentColor : AppleNotesTheme.secondaryText)
                .frame(width: 15)

            VStack(alignment: .leading, spacing: 2) {
                Text(note.title.isEmpty ? "New Note" : note.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text("Deleted \(UtilityPanelFormatters.shortDate(deletionDate))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .lineLimit(1)

                    Text("·")
                        .font(.system(size: 10))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)

                    Text("\(daysRemaining)d left")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(daysRemaining <= 5 ? Color.red : Color.orange)
                        .fixedSize()
                }
            }

            Spacer(minLength: 4)

            Button(action: onRestore) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(
                                isHovered
                                    ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                                    : AppleNotesTheme.secondarySurface.opacity(0.85)
                            )
                    )
            }
            .buttonStyle(.plain)
            .help("Restore Note")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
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
        .onTapGesture {
            onSelect()
        }
        .onHover { isHovered = $0 }
    }
}

// MARK: - Private Utility Panel Formatters

private enum UtilityPanelFormatters {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    static func byteSize(_ bytes: Int64) -> String {
        byteFormatter.string(fromByteCount: max(0, bytes))
    }

    static func shortDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return "Today"
        }
        if cal.isDateInYesterday(date) {
            return "Yesterday"
        }
        return dateFormatter.string(from: date)
    }
}
