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
        let z = sidebarStore.uiZoomScale

        VStack(spacing: 0) {
            panelHeader(attSnapshot: attSnapshot, z: z)
            HairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 16 * min(1.3, z)) {
                    categoryFilterList(attSnapshot: attSnapshot, z: z)

                    if !recent.isEmpty {
                        HairlineDivider(axis: .horizontal)
                            .padding(.horizontal, 4)
                        recentAttachmentsSection(recent: recent, z: z)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
    }

    private func panelHeader(attSnapshot: AttachmentsSidebarSnapshot, z: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text("ATTACHMENTS")
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer()

            if sidebarStore.selectedAttachmentKindFilter != nil {
                Button {
                    appState.selectedAttachmentKindFilter = nil
                } label: {
                    Text("Show All")
                        .font(.system(size: 13.5 * z, weight: .semibold))
                        .foregroundStyle(sidebarStore.accessibleAccentColor)
                }
                .buttonStyle(.plain)
            } else if attSnapshot.totalCount > 0 {
                Text(UtilityPanelFormatters.byteSize(attSnapshot.totalBytes))
                    .font(.system(size: 13 * z, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .frame(height: round(54 * min(1.3, z)))
    }

    private func categoryFilterList(attSnapshot: AttachmentsSidebarSnapshot, z: CGFloat) -> some View {
        let selectedKind = sidebarStore.selectedAttachmentKindFilter
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex

        return LazyVStack(spacing: 4) {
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
                    accentHex: accentHex,
                    uiZoomScale: z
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

    private func recentAttachmentsSection(recent: [Attachment], z: CGFloat) -> some View {
        let notesLookup = appState.notesById
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex

        return VStack(alignment: .leading, spacing: 6) {
            Text("RECENT")
                .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)

            LazyVStack(spacing: 4) {
                ForEach(recent) { attachment in
                    let rawTitle = notesLookup[attachment.noteId]?.title ?? "Untitled Note"
                    let noteTitle = rawTitle.isEmpty ? "Untitled Note" : rawTitle
                    RecentAttachmentMiniRow(
                        attachment: attachment,
                        noteTitle: noteTitle,
                        accentColor: accentColor,
                        accentHex: accentHex,
                        uiZoomScale: z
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
}

// MARK: - 2. Minimalist Diagram Notes Sidebar Panel

/// Calm, minimalist note navigator for the Flow Diagram canvas — zero KPI cards, zero progress bars,
/// zero promo banners. Click any note to focus it on the canvas, or double-click to edit.
public struct GraphSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    @State private var showAllUnlinked: Bool = false

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        let graph = sidebarStore.snapshot.graph
        let z = sidebarStore.uiZoomScale

        VStack(spacing: 0) {
            panelHeader(z: z)
            HairlineDivider(axis: .horizontal)

            if graph.totalNotes == 0 {
                emptyStateView(z: z)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14 * min(1.3, z)) {
                        // Clean single-line summary scaled for effortless readability
                        Text("\(graph.totalNotes) \(graph.totalNotes == 1 ? "note" : "notes") · \(graph.totalLinks) \(graph.totalLinks == 1 ? "link" : "links")")
                            .font(.system(size: 13.5 * z, weight: .medium))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .monospacedDigit()
                            .padding(.horizontal, 10)
                            .padding(.top, 4)

                        if !graph.hubs.isEmpty {
                            sectionList(
                                title: "CONNECTED",
                                items: graph.hubs.map { (id: $0.id, title: $0.title, colorHex: $0.folderColorHex, degree: $0.degree) },
                                z: z
                            )
                        }

                        if !graph.orphans.isEmpty {
                            let visible = showAllUnlinked ? graph.orphans : Array(graph.orphans.prefix(20))
                            sectionList(
                                title: graph.hubs.isEmpty ? nil : "UNLINKED",
                                items: visible.map { (id: $0.id, title: $0.title, colorHex: $0.folderColorHex, degree: 0) },
                                z: z
                            )

                            if graph.orphans.count > 20 {
                                Button {
                                    showAllUnlinked.toggle()
                                } label: {
                                    Text(showAllUnlinked ? "Show fewer" : "Show all \(graph.orphans.count)")
                                        .font(.system(size: 13.5 * z, weight: .semibold))
                                        .foregroundStyle(sidebarStore.accessibleAccentColor)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
    }

    private func panelHeader(z: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text("DIAGRAM")
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer()

            Button {
                if let createdId = appState.createNoteForDiagram(title: nil) {
                    appState.selectedNoteId = createdId
                    appState.selectedNoteIds = [createdId]
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 21 * min(1.3, z), weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New Note on Diagram")
        }
        .padding(.horizontal, 16)
        .frame(height: round(54 * min(1.3, z)))
    }

    @ViewBuilder
    private func sectionList(
        title: String?,
        items: [(id: UUID, title: String, colorHex: String, degree: Int)],
        z: CGFloat
    ) -> some View {
        let selectedId = sidebarStore.selectedNoteId
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex

        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                    .tracking(0.6)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 2)
            }

            LazyVStack(spacing: 4) {
                ForEach(items, id: \.id) { item in
                    GraphNoteHubRow(
                        noteId: item.id,
                        title: item.title,
                        folderColorHex: item.colorHex,
                        badgeText: item.degree > 0 ? "\(item.degree)" : nil,
                        badgeIcon: item.degree > 0 ? "link" : nil,
                        isSelected: selectedId == item.id,
                        accentColor: accentColor,
                        accentHex: accentHex,
                        uiZoomScale: z,
                        onSelect: {
                            selectInGraphOrOpen(item.id)
                        },
                        onOpenInEditor: {
                            appState.navigateToNote(id: item.id)
                        }
                    )
                    .equatable()
                }
            }
        }
    }

    private func emptyStateView(z: CGFloat) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text("No notes yet")
                .font(.system(size: 15 * z, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)
            Button("New Note") {
                if let createdId = appState.createNoteForDiagram(title: nil) {
                    appState.selectedNoteId = createdId
                    appState.selectedNoteIds = [createdId]
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
/// `sidebarStore.snapshot.trashNotes` (`[NoteRowModel]`), with safe confirmation for emptying trash
/// and 1-click Restore buttons.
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
        let z = sidebarStore.uiZoomScale

        VStack(spacing: 0) {
            panelHeader(isEmpty: notes.isEmpty, z: z)
            HairlineDivider(axis: .horizontal)

            if notes.isEmpty {
                emptyStateView(z: z)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Automatically removed after 30 days")
                            .font(.system(size: 13 * z, weight: .medium))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.top, 4)

                        LazyVStack(spacing: 5) {
                            ForEach(notes) { note in
                                TrashDeletedNoteRow(
                                    note: note,
                                    isSelected: selectedId == note.id,
                                    accentColor: accentColor,
                                    accentHex: accentHex,
                                    uiZoomScale: z,
                                    onSelect: {
                                        NSApp.keyWindow?.makeFirstResponder(nil)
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
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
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

    private func panelHeader(isEmpty: Bool, z: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text("RECENTLY DELETED")
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)

            Spacer()

            Button(role: .destructive) {
                showEmptyConfirmation = true
            } label: {
                Text("Empty")
                    .font(.system(size: 13 * z, weight: .semibold))
                    .foregroundStyle(
                        isEmpty
                            ? AppleNotesTheme.tertiaryText
                            : Color.red
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(
                                isEmpty
                                    ? Color.clear
                                    : Color.red.opacity(0.11)
                            )
                    )
            }
            .buttonStyle(.plain)
            .disabled(isEmpty)
            .help("Permanently delete all notes in Recently Deleted")
        }
        .padding(.horizontal, 16)
        .frame(height: round(54 * min(1.3, z)))
    }

    private func emptyStateView(z: CGFloat) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "trash")
                .font(.system(size: 38 * z, weight: .light))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
            Text("No Deleted Notes")
                .font(.system(size: 16 * z, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)
            Text("Deleted notes stay here for 30 days so you can restore them anytime.")
                .font(.system(size: 13.5 * z))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 22)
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
    let uiZoomScale: CGFloat
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: AttachmentCategoryRow, rhs: AttachmentCategoryRow) -> Bool {
        lhs.category == rhs.category
            && lhs.count == rhs.count
            && lhs.sizeLabel == rhs.sizeLabel
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    var body: some View {
        let z = uiZoomScale
        Button(action: onTap) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(category.tint.opacity(isSelected ? 0.22 : 0.12))
                        .frame(width: round(32 * z), height: round(32 * z))

                    Image(systemName: category.icon)
                        .font(.system(size: 15.5 * z, weight: .semibold))
                        .foregroundStyle(category.tint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(category.title)
                        .font(.system(size: 15 * z, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    if let sizeLabel {
                        Text(sizeLabel)
                            .font(.system(size: 12.5 * z))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .monospacedDigit()
                    }
                }

                Spacer(minLength: 6)

                Text("\(count)")
                    .font(AppleNotesTheme.compactBadgeFont(scale: z))
                    .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(isSelected ? accentColor.opacity(0.24) : AppleNotesTheme.secondarySurface)
                    )
                    .monospacedDigit()
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9 * min(1.3, z))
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
    let uiZoomScale: CGFloat
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: RecentAttachmentMiniRow, rhs: RecentAttachmentMiniRow) -> Bool {
        lhs.attachment == rhs.attachment
            && lhs.noteTitle == rhs.noteTitle
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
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
        let z = uiZoomScale
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: iconName)
                    .font(.system(size: 15 * z, weight: .medium))
                    .foregroundStyle(accentColor)
                    .frame(width: round(20 * z))

                VStack(alignment: .leading, spacing: 2) {
                    Text(attachment.filename)
                        .font(.system(size: 14 * z, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(noteTitle) · \(UtilityPanelFormatters.byteSize(attachment.byteSize))")
                        .font(.system(size: 12 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8 * min(1.3, z))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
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

private struct GraphNoteHubRow: View, Equatable {
    let noteId: UUID
    let title: String
    let folderColorHex: String
    let badgeText: String?
    let badgeIcon: String?
    let isSelected: Bool
    let accentColor: Color
    let accentHex: String
    let uiZoomScale: CGFloat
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
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    var body: some View {
        let z = uiZoomScale
        HStack(spacing: 10 * min(1.3, z)) {
            Circle()
                .fill(Color(hex: folderColorHex))
                .frame(width: round(10 * z), height: round(10 * z))

            Text(title.isEmpty ? "Untitled Note" : title)
                .font(.system(size: 15.5 * z, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            if isHovered {
                Button(action: onOpenInEditor) {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 15 * z, weight: .medium))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .help("Open note in editor")
            } else if let badgeText {
                HStack(spacing: 3.5) {
                    if let badgeIcon {
                        Image(systemName: badgeIcon)
                            .font(.system(size: 11 * z, weight: .semibold))
                    }
                    Text(badgeText)
                        .font(AppleNotesTheme.compactBadgeFont(scale: z))
                        .monospacedDigit()
                }
                .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(isSelected ? accentColor.opacity(0.24) : AppleNotesTheme.secondarySurface)
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9.5 * min(1.3, z))
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    isSelected
                        ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor)
                        : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(
                    isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : Color.clear,
                    lineWidth: 1.1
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

// MARK: - Private Pure Equatable Trash Panel Row

private struct TrashDeletedNoteRow: View, Equatable {
    let note: NoteRowModel
    let isSelected: Bool
    let accentColor: Color
    let accentHex: String
    let uiZoomScale: CGFloat
    let onSelect: () -> Void
    let onRestore: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: TrashDeletedNoteRow, rhs: TrashDeletedNoteRow) -> Bool {
        lhs.note == rhs.note
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
            && lhs.uiZoomScale == rhs.uiZoomScale
    }

    private var deletionDate: Date {
        note.deletedAt ?? note.updatedAt
    }

    private var daysRemaining: Int {
        let elapsed = Calendar.current.dateComponents([.day], from: deletionDate, to: Date()).day ?? 0
        return max(0, 30 - elapsed)
    }

    var body: some View {
        let z = uiZoomScale
        HStack(spacing: 10) {
            Image(systemName: note.isLocked ? "lock.fill" : "doc.text")
                .font(.system(size: 15.5 * z, weight: .medium))
                .foregroundStyle(isSelected ? accentColor : AppleNotesTheme.secondaryText)
                .frame(width: round(20 * z))

            VStack(alignment: .leading, spacing: 3) {
                Text(note.title.isEmpty ? "New Note" : note.title)
                    .font(.system(size: 15 * z, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text("Deleted \(UtilityPanelFormatters.shortDate(deletionDate))")
                        .font(.system(size: 12.5 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .lineLimit(1)

                    Text("·")
                        .font(.system(size: 12 * z))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)

                    Text("\(daysRemaining)d left")
                        .font(.system(size: 12.5 * z, weight: .semibold))
                        .foregroundStyle(daysRemaining <= 5 ? Color.red : Color.orange)
                        .fixedSize()
                }
            }

            Spacer(minLength: 6)

            Button(action: onRestore) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 13.5 * z, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: round(30 * z), height: round(30 * z))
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
        .padding(.horizontal, 11)
        .padding(.vertical, 9.5 * min(1.3, z))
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
