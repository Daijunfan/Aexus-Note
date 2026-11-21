import SwiftUI
import AppKit
import AexusCore

// MARK: - 1. Attachments Sidebar Panel

/// Dedicated VS Code-style Attachments sidebar panel with luminous Light Paper storage summary,
/// proportional type breakdown bar, category filter rows bound to `sidebarStore.selectedAttachmentKindFilter`,
/// and quick-jump recent attachments — all read from precomputed `AttachmentsSidebarSnapshot`.
public struct AttachmentsSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var attachmentsSnapshot: AttachmentsSidebarSnapshot {
        sidebarStore.snapshot.attachments
    }

    private var recentVisibleAttachments: [Attachment] {
        let activeKind = sidebarStore.selectedAttachmentKindFilter
        return attachmentsSnapshot.visibleAttachments
            .filter { attachment in
                guard let activeKind else { return true }
                return attachment.kind == activeKind
            }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(6)
            .map { $0 }
    }

    public var body: some View {
        let attSnapshot = attachmentsSnapshot
        let recent = recentVisibleAttachments

        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    storageSummaryCard(attSnapshot: attSnapshot)
                    categoryFilterList(attSnapshot: attSnapshot)

                    if !recent.isEmpty {
                        HairlineDivider(axis: .horizontal)
                            .padding(.horizontal, 4)
                        recentAttachmentsSection(recent: recent)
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

            if sidebarStore.selectedAttachmentKindFilter != nil {
                Button {
                    appState.selectedAttachmentKindFilter = nil
                } label: {
                    Text("Show All")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(sidebarStore.accessibleAccentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private func storageSummaryCard(attSnapshot: AttachmentsSidebarSnapshot) -> some View {
        let totalCount = attSnapshot.totalCount
        let formattedTotalSize = UtilityPanelFormatters.byteSize(attSnapshot.totalBytes)
        let accentColor = sidebarStore.accentColor

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(AppleNotesTheme.sidebarSelectedFill(accent: accentColor))
                        .frame(width: 28, height: 28)

                    Image(systemName: "externaldrive.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("Library Media")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)

                    Text("\(totalCount) \(totalCount == 1 ? "item" : "items") · \(formattedTotalSize)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .monospacedDigit()
                }

                Spacer(minLength: 0)
            }

            // Proportional storage breakdown bar across kinds
            if totalCount > 0 {
                let nonEmptyKinds = Self.typedCategories.filter { attSnapshot.count(for: $0.kind) > 0 }
                GeometryReader { proxy in
                    let spacingTotal = CGFloat(max(0, nonEmptyKinds.count - 1)) * 1.5
                    let availableWidth = max(0, proxy.size.width - spacingTotal)
                    HStack(spacing: 1.5) {
                        ForEach(nonEmptyKinds) { category in
                            let count = attSnapshot.count(for: category.kind)
                            let ratio = CGFloat(count) / CGFloat(max(1, totalCount))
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

    private func categoryFilterList(attSnapshot: AttachmentsSidebarSnapshot) -> some View {
        let selectedKind = sidebarStore.selectedAttachmentKindFilter
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex

        return VStack(alignment: .leading, spacing: 3) {
            Text("CATEGORIES")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            LazyVStack(spacing: 3) {
                ForEach(Self.allCategories) { category in
                    let count = attSnapshot.count(for: category.kind)
                    let bytes = attSnapshot.bytes(for: category.kind)
                    let isSelected = selectedKind == category.kind

                    AttachmentCategoryRow(
                        category: category,
                        count: count,
                        sizeLabel: count > 0 ? UtilityPanelFormatters.byteSize(bytes) : nil,
                        isSelected: isSelected,
                        accentColor: accentColor,
                        accentHex: accentHex
                    ) {
                        appState.selectedAttachmentKindFilter = category.kind
                        if sidebarStore.viewMode != .attachments {
                            appState.viewMode = .attachments
                        }
                    }
                    .equatable()
                }
            }
        }
    }

    private func recentAttachmentsSection(recent: [Attachment]) -> some View {
        let notesLookup = appState.notesById
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex

        return VStack(alignment: .leading, spacing: 4) {
            Text("RECENT FILES")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)

            LazyVStack(spacing: 3) {
                ForEach(recent) { attachment in
                    let rawTitle = notesLookup[attachment.noteId]?.title ?? "Untitled Note"
                    let noteTitle = rawTitle.isEmpty ? "Untitled Note" : rawTitle
                    RecentAttachmentMiniRow(
                        attachment: attachment,
                        noteTitle: noteTitle,
                        accentColor: accentColor,
                        accentHex: accentHex
                    ) {
                        appState.navigateToNote(id: attachment.noteId)
                    }
                    .equatable()
                }
            }
        }
    }

    private static let allCategories: [AttachmentCategoryItem] = [
        AttachmentCategoryItem(kind: nil, title: "All Attachments", icon: "square.grid.2x2", tintHex: AppleNotesTheme.defaultAccentHex),
        AttachmentCategoryItem(kind: .image, title: "Photos & Scans", icon: "photo.on.rectangle", tintHex: "#007AFF"),
        AttachmentCategoryItem(kind: .sketch, title: "Sketches", icon: "scribble.variable", tintHex: "#E5A900"),
        AttachmentCategoryItem(kind: .pdf, title: "PDFs & Documents", icon: "doc.richtext", tintHex: "#FF3B30"),
        AttachmentCategoryItem(kind: .audio, title: "Audio Recordings", icon: "waveform", tintHex: "#AF52DE"),
        AttachmentCategoryItem(kind: .file, title: "Other Files", icon: "doc.fill", tintHex: "#00C7BE")
    ]

    private static let typedCategories: [AttachmentCategoryItem] = allCategories.filter { $0.kind != nil }
}

// MARK: - 2. Knowledge Graph Sidebar Panel

/// Dedicated VS Code-style Knowledge Graph sidebar panel reading strictly from precomputed
/// `GraphSidebarSnapshot` (zero O(N+E) graph metrics computation in `body`), with instant section toggles
/// and zero-delay click / double-click detection via `NSApp.currentEvent?.clickCount`.
public struct GraphSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    @State private var isHubsExpanded: Bool = true
    @State private var isOrphansExpanded: Bool = true
    @State private var isLegendExpanded: Bool = true
    @State private var showAllOrphans: Bool = false

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        let graph = sidebarStore.snapshot.graph

        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statsCardsSection(graph: graph)
                    hubsSection(graph: graph)
                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)
                    orphansSection(graph: graph)
                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)
                    folderLegendSection(graph: graph)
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
                .foregroundStyle(sidebarStore.accentColor)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private func statsCardsSection(graph: GraphSidebarSnapshot) -> some View {
        let accentColor = sidebarStore.accentColor
        let ratio: Double = graph.totalNotes > 0
            ? Double(graph.connectedNotes) / Double(graph.totalNotes)
            : 0

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                GraphStatCard(
                    title: "Notes",
                    value: graph.totalNotes,
                    icon: "doc.text.fill",
                    tintHex: sidebarStore.snapshot.accentHex
                )
                .equatable()

                GraphStatCard(
                    title: "Links",
                    value: graph.totalLinks,
                    icon: "link",
                    tintHex: "#007AFF"
                )
                .equatable()

                GraphStatCard(
                    title: "Connected",
                    value: graph.connectedNotes,
                    icon: "circle.hexagongrid.fill",
                    tintHex: "#34C759"
                )
                .equatable()
            }

            // Connectivity micro-bar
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
                            .fill(accentColor)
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

    private func hubsSection(graph: GraphSidebarSnapshot) -> some View {
        let selectedId = sidebarStore.selectedNoteId
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex

        return VStack(alignment: .leading, spacing: 5) {
            collapsibleHeader(
                title: "TOP CONNECTED HUBS",
                count: graph.hubs.count,
                isExpanded: $isHubsExpanded
            )

            if isHubsExpanded {
                if graph.hubs.isEmpty {
                    Text("Connect notes with [[Note Title]] or ⌘K to grow knowledge hubs.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                } else {
                    LazyVStack(spacing: 2.5) {
                        ForEach(graph.hubs) { hub in
                            GraphNoteHubRow(
                                noteId: hub.id,
                                title: hub.title,
                                folderColorHex: hub.folderColorHex,
                                badgeText: "\(hub.degree)",
                                badgeIcon: "link",
                                isSelected: selectedId == hub.id,
                                accentColor: accentColor,
                                accentHex: accentHex,
                                onSelect: {
                                    selectInGraphOrOpen(hub.id)
                                },
                                onOpenInEditor: {
                                    appState.navigateToNote(id: hub.id)
                                }
                            )
                            .equatable()
                        }
                    }
                }
            }
        }
    }

    private func orphansSection(graph: GraphSidebarSnapshot) -> some View {
        let visibleOrphans = showAllOrphans
            ? graph.orphans
            : Array(graph.orphans.prefix(8))
        let selectedId = sidebarStore.selectedNoteId
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let accentHex = sidebarStore.snapshot.accentHex

        return VStack(alignment: .leading, spacing: 5) {
            collapsibleHeader(
                title: "UNLINKED NOTES",
                count: graph.orphans.count,
                isExpanded: $isOrphansExpanded
            )

            if isOrphansExpanded {
                if graph.orphans.isEmpty {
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
                    LazyVStack(spacing: 2.5) {
                        ForEach(visibleOrphans) { orphan in
                            GraphNoteHubRow(
                                noteId: orphan.id,
                                title: orphan.title,
                                folderColorHex: orphan.folderColorHex,
                                badgeText: nil,
                                badgeIcon: nil,
                                isSelected: selectedId == orphan.id,
                                accentColor: accentColor,
                                accentHex: accentHex,
                                onSelect: {
                                    selectInGraphOrOpen(orphan.id)
                                },
                                onOpenInEditor: {
                                    appState.navigateToNote(id: orphan.id)
                                }
                            )
                            .equatable()
                        }

                        if graph.orphans.count > 8 {
                            Button {
                                showAllOrphans.toggle()
                            } label: {
                                Text(showAllOrphans ? "Show fewer" : "Show all \(graph.orphans.count) unlinked notes")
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

    private func folderLegendSection(graph: GraphSidebarSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            collapsibleHeader(
                title: "FOLDER COLOR LEGEND",
                count: graph.legend.count,
                isExpanded: $isLegendExpanded
            )

            if isLegendExpanded {
                LazyVStack(spacing: 3) {
                    ForEach(graph.legend) { item in
                        GraphFolderLegendRow(item: item)
                            .equatable()
                    }
                }
            }
        }
    }

    private var mindmapPhaseBadge: some View {
        let accentColor = sidebarStore.accentColor

        return HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(accentColor.opacity(0.20))
                    .frame(width: 26, height: 26)

                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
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
                .fill(AppleNotesTheme.sidebarSelectedFill(accent: accentColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(AppleNotesTheme.sidebarSelectedBorder(accent: accentColor), lineWidth: 1)
        )
    }

    private func collapsibleHeader(title: String, count: Int, isExpanded: Binding<Bool>) -> some View {
        Button {
            isExpanded.wrappedValue.toggle()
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
        if sidebarStore.viewMode == .graph {
            appState.selectedNoteId = noteId
            appState.selectedNoteIds = [noteId]
        } else {
            appState.navigateToNote(id: noteId)
        }
    }
}

// MARK: - 3. Recently Deleted (Trash) Sidebar Panel

/// Dedicated VS Code-style Recently Deleted sidebar panel reading strictly from
/// `sidebarStore.snapshot.trashNotes` (`[NoteRowModel]`), with a clean 30-day retention banner,
/// safe confirmation for emptying trash, 1-click Restore buttons, and pure `Equatable` rows.
public struct TrashSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @State private var showEmptyConfirmation: Bool = false

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var trashNotes: [NoteRowModel] {
        sidebarStore.snapshot.trashNotes
    }

    public var body: some View {
        let notes = trashNotes
        let selectedId = sidebarStore.selectedNoteId
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex

        VStack(spacing: 0) {
            panelHeader(isEmpty: notes.isEmpty)
            HairlineDivider(axis: .horizontal)

            retentionBanner
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 8)

            if notes.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(notes) { note in
                            TrashDeletedNoteRow(
                                note: note,
                                isSelected: selectedId == note.id,
                                accentColor: accentColor,
                                accentHex: accentHex,
                                onSelect: {
                                    appState.selectedDestination = .recentlyDeleted
                                    if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
                                        appState.viewMode = .list
                                    }
                                    appState.selectedNoteId = note.id
                                    appState.selectedNoteIds = [note.id]
                                },
                                onRestore: {
                                    restoreDeletedNote(note.id)
                                }
                            )
                            .equatable()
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
            let count = trashNotes.count
            Text("All \(count) \(count == 1 ? "note" : "notes") in Recently Deleted will be permanently erased. This cannot be undone.")
        }
    }

    private func panelHeader(isEmpty: Bool) -> some View {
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
                        isEmpty
                            ? AppleNotesTheme.tertiaryText
                            : Color.red
                    )
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(
                                isEmpty
                                    ? Color.clear
                                    : Color.red.opacity(0.10)
                            )
                    )
            }
            .buttonStyle(.plain)
            .disabled(isEmpty)
            .help("Permanently delete all notes in Recently Deleted")
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private var retentionBanner: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(sidebarStore.accentColor)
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
        let wasSelected = sidebarStore.selectedNoteId == noteId
        appState.restoreNote(noteId: noteId)
        if wasSelected {
            let nextId = appState.recentlyDeletedNotes.first?.id
            appState.selectedNoteId = nextId
            appState.selectedNoteIds = nextId.map { [$0] } ?? []
        }
    }
}

// MARK: - Private Pure Equatable Attachment Panel Helpers

private struct AttachmentCategoryItem: Identifiable, Equatable {
    let kind: AttachmentKind?
    let title: String
    let icon: String
    let tintHex: String

    var id: String { kind?.rawValue ?? "all" }
    var tint: Color { Color(hex: tintHex) }
}

private struct AttachmentCategoryRow: View, Equatable {
    let category: AttachmentCategoryItem
    let count: Int
    let sizeLabel: String?
    let isSelected: Bool
    let accentColor: Color
    let accentHex: String
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: AttachmentCategoryRow, rhs: AttachmentCategoryRow) -> Bool {
        lhs.category == rhs.category
            && lhs.count == rhs.count
            && lhs.sizeLabel == rhs.sizeLabel
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
    }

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

private struct RecentAttachmentMiniRow: View, Equatable {
    let attachment: Attachment
    let noteTitle: String
    let accentColor: Color
    let accentHex: String
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: RecentAttachmentMiniRow, rhs: RecentAttachmentMiniRow) -> Bool {
        lhs.attachment == rhs.attachment
            && lhs.noteTitle == rhs.noteTitle
            && lhs.accentHex == rhs.accentHex
    }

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

// MARK: - Private Pure Equatable Graph Panel Helpers

private struct GraphStatCard: View, Equatable {
    let title: String
    let value: Int
    let icon: String
    let tintHex: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(hex: tintHex))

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

private struct GraphNoteHubRow: View, Equatable {
    let noteId: UUID
    let title: String
    let folderColorHex: String
    let badgeText: String?
    let badgeIcon: String?
    let isSelected: Bool
    let accentColor: Color
    let accentHex: String
    let onSelect: () -> Void
    let onOpenInEditor: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: GraphNoteHubRow, rhs: GraphNoteHubRow) -> Bool {
        lhs.noteId == rhs.noteId
            && lhs.title == rhs.title
            && lhs.folderColorHex == rhs.folderColorHex
            && lhs.badgeText == rhs.badgeText
            && lhs.badgeIcon == rhs.badgeIcon
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Color(hex: folderColorHex))
                .frame(width: 7.5, height: 7.5)

            Text(title.isEmpty ? "Untitled Note" : title)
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
        .onTapGesture {
            if NSApp.currentEvent?.clickCount == 2 {
                onOpenInEditor()
            } else {
                onSelect()
            }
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

private struct GraphFolderLegendRow: View, Equatable {
    let item: GraphFolderLegendItem

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Color(hex: item.colorHex))
                .frame(width: 8, height: 8)

            Text(item.name)
                .font(.system(size: 12))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            Text("\(item.noteCount)")
                .font(AppleNotesTheme.compactBadgeFont)
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
    }
}

// MARK: - Private Pure Equatable Trash Panel Row

private struct TrashDeletedNoteRow: View, Equatable {
    let note: NoteRowModel
    let isSelected: Bool
    let accentColor: Color
    let accentHex: String
    let onSelect: () -> Void
    let onRestore: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: TrashDeletedNoteRow, rhs: TrashDeletedNoteRow) -> Bool {
        lhs.note == rhs.note
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
    }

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
