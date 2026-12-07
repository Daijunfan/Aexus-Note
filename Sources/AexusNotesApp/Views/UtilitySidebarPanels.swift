import SwiftUI
import AppKit
import AexusCore
import AexusGraph

// MARK: - 1. Attachments Sidebar Panel

/// Dedicated VS Code-style Attachments sidebar panel with luminous Light Paper storage summary,
/// proportional type breakdown bar, category filter rows bound to `sidebarStore.selectedAttachmentKindFilter`,
/// and quick-jump recent attachments — all read from precomputed `AttachmentsSidebarSnapshot`.
public struct AttachmentsSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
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
            .prefix(6)
            .map { $0 }
    }

    public var body: some View {
        let _ = l10n.language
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
            Text(L10n.t("附件中心", "Attachments"))
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            if sidebarStore.selectedAttachmentKindFilter != nil {
                Button {
                    appState.selectedAttachmentKindFilter = nil
                } label: {
                    Text(L10n.t("显示全部", "Show All"))
                        .font(.system(size: 12 * z, weight: .semibold))
                        .foregroundStyle(sidebarStore.accessibleAccentColor)
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
            } else if attSnapshot.totalCount > 0 {
                Text(UtilityPanelFormatters.byteSize(attSnapshot.totalBytes))
                    .font(.system(size: 12 * z, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 58)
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
        let notesLookup = appState.persistedReferenceNoteSummariesById
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex

        return VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("最近使用", "Recent"))
                .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)

            LazyVStack(spacing: 4) {
                ForEach(recent) { attachment in
                    let rawTitle = notesLookup[attachment.noteId]?.title ?? L10n.t("未命名笔记", "Untitled Note")
                    let noteTitle = rawTitle.isEmpty
                        ? L10n.t("未命名笔记", "Untitled Note")
                        : LaTeXDisplayFormatter.formatForDisplay(rawTitle)
                    RecentAttachmentMiniRow(
                        attachment: attachment,
                        noteTitle: noteTitle,
                        accentColor: accentColor,
                        accentHex: accentHex,
                        uiZoomScale: z
                    ) {
                        sidebarStore.attachmentBrowserQuery = ""
                        sidebarStore.attachmentBrowserSelection = attachment.id
                        appState.viewMode = .attachments
                    }
                    .equatable()
                }
            }
        }
    }

    private static var allCategories: [AttachmentCategoryItem] {
        [
            AttachmentCategoryItem(kind: nil, title: L10n.t("全部附件", "All Attachments"), icon: "square.grid.2x2", tintHex: AppleNotesTheme.defaultAccentHex),
            AttachmentCategoryItem(kind: .image, title: L10n.t("图片与扫描件", "Photos & Scans"), icon: "photo.on.rectangle", tintHex: "#007AFF"),
            AttachmentCategoryItem(kind: .sketch, title: L10n.t("手绘", "Sketches"), icon: "scribble.variable", tintHex: "#E5A900"),
            AttachmentCategoryItem(kind: .pdf, title: "PDF", icon: "doc.richtext", tintHex: "#FF3B30"),
            AttachmentCategoryItem(kind: .audio, title: L10n.t("录音", "Audio"), icon: "waveform", tintHex: "#AF52DE"),
            AttachmentCategoryItem(kind: .file, title: L10n.t("其他文件", "Files"), icon: "doc.fill", tintHex: "#00C7BE")
        ]
    }
}

// MARK: - 2. Independent Multi-Map Workspace Sidebar Panel

/// Dedicated Left Sidebar for the pure Link-Topology Knowledge Graph view:
/// Reads precomputed `sidebarStore.snapshot.graph` (`totalNotes`, `totalLinks`, `connectedNotes`,
/// Top Hubs, Orphan Notes, and Folder Legend).
public struct GraphSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var graphSession: KnowledgeGraphSession
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var isHubsExpanded: Bool = true
    @State private var isOrphansExpanded: Bool = true
    @State private var isLegendExpanded: Bool = true

    public init(appState: AppState, graphSession: KnowledgeGraphSession) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._graphSession = ObservedObject(wrappedValue: graphSession)
    }

    public var body: some View {
        let _ = l10n.language
        let z = sidebarStore.uiZoomScale
        let graphSnap = sidebarStore.snapshot.graph
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex
        let selectedId = graphSession.focusNoteId

        return VStack(spacing: 0) {
            panelHeader(z: z)
            HairlineDivider(axis: .horizontal)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14 * min(1.3, z)) {
                    summaryMetricsStrip(graphSnap: graphSnap, z: z)

                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)

                    legendSection(
                        legend: graphSnap.legend,
                        accentColor: accentColor,
                        z: z
                    )

                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)

                    hubsSection(
                        hubs: graphSnap.hubs,
                        selectedId: selectedId,
                        accentColor: accentColor,
                        accentHex: accentHex,
                        z: z
                    )

                    if !graphSnap.orphans.isEmpty {
                        HairlineDivider(axis: .horizontal)
                            .padding(.horizontal, 4)
                        orphansSection(
                            orphans: graphSnap.orphans,
                            selectedId: selectedId,
                            accentColor: accentColor,
                            accentHex: accentHex,
                            z: z
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
    }

    private func panelHeader(z: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(L10n.t("笔记拓扑", "Note Topology"))
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .tracking(0.6)
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer()

            Button {
                ensureGraphViewVisible()
                if let id = appState.createNoteForDiagram(title: nil) {
                    graphSession.focus(on: id, centerCamera: true)
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16 * min(1.25, z), weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 30, height: 30)
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 8, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("在笔记拓扑中新建笔记", "New note in Note Topology"))
        }
        .padding(.horizontal, 16)
        .frame(height: round(54 * min(1.3, z)))
    }

    private func summaryMetricsStrip(graphSnap: GraphSidebarSnapshot, z: CGFloat) -> some View {
        HStack(spacing: 0) {
            metric(value: graphSnap.totalNotes, label: L10n.t("笔记", "Notes"), z: z)
            HairlineDivider(axis: .vertical)
            metric(value: graphSnap.totalLinks, label: L10n.t("链接", "Links"), z: z)
            HairlineDivider(axis: .vertical)
            metric(value: graphSnap.connectedNotes, label: L10n.t("已连接", "Linked"), z: z)
        }
        .padding(.vertical, 9)
        .fixedSize(horizontal: false, vertical: true)
        .background(AppleNotesTheme.secondarySurface.opacity(0.72), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func metric(value: Int, label: String, z: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number)
                .font(.system(size: 16 * min(1.2, z), weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppleNotesTheme.primaryText)
            Text(label)
                .font(.system(size: 11 * min(1.15, z), weight: .medium))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }

    private func hubsSection(
        hubs: [GraphHubItem],
        selectedId: UUID?,
        accentColor: Color,
        accentHex: String,
        z: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionToggleHeader(title: L10n.t("核心节点", "Top Hubs"), count: hubs.count, isExpanded: $isHubsExpanded, z: z)

            if isHubsExpanded {
                if hubs.isEmpty {
                    emptyHint(L10n.t("在笔记中添加 [[双链]]，关联较多的节点会显示在这里。", "Add [[WikiLinks]] in notes to see highly connected hubs here."), z: z)
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(hubs) { hub in
                            GraphNoteHubRow(
                                noteId: hub.id,
                                title: hub.title,
                                folderColorHex: hub.folderColorHex,
                                badgeText: "\(hub.degree)",
                                badgeIcon: "link",
                                isSelected: selectedId == hub.id,
                                accentColor: accentColor,
                                accentHex: accentHex,
                                uiZoomScale: z,
                                isEnglish: l10n.isEnglish,
                                onSelect: { selectInGraph(hub.id) },
                                onOpenInEditor: { appState.navigateToNote(id: hub.id) }
                            )
                            .equatable()
                        }
                    }
                }
            }
        }
    }

    private func orphansSection(
        orphans: [GraphOrphanItem],
        selectedId: UUID?,
        accentColor: Color,
        accentHex: String,
        z: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionToggleHeader(title: L10n.t("未连接的笔记", "Unlinked Notes"), count: orphans.count, isExpanded: $isOrphansExpanded, z: z)

            if isOrphansExpanded {
                LazyVStack(spacing: 4) {
                    ForEach(orphans.prefix(30)) { orphan in
                        GraphNoteHubRow(
                            noteId: orphan.id,
                            title: orphan.title,
                            folderColorHex: orphan.folderColorHex,
                            badgeText: nil,
                            badgeIcon: nil,
                            isSelected: selectedId == orphan.id,
                            accentColor: accentColor,
                            accentHex: accentHex,
                            uiZoomScale: z,
                            isEnglish: l10n.isEnglish,
                            onSelect: { selectInGraph(orphan.id) },
                            onOpenInEditor: { appState.navigateToNote(id: orphan.id) }
                        )
                        .equatable()
                    }
                }
            }
        }
    }

    private func legendSection(
        legend: [GraphFolderLegendItem],
        accentColor: Color,
        z: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionToggleHeader(title: L10n.t("按文件夹筛选", "Filter by Folder"), count: legend.count, isExpanded: $isLegendExpanded, z: z)
                if sidebarStore.highlightedGraphFolderId != nil {
                    Button(L10n.t("全部", "All")) {
                        sidebarStore.highlightedGraphFolderId = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5 * z, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .aexusPointingHand()
                }
            }

            if isLegendExpanded {
                LazyVStack(spacing: 4) {
                    ForEach(legend) { item in
                        GraphFolderLegendRow(
                            item: item,
                            isSelected: sidebarStore.highlightedGraphFolderId == item.id,
                            accentColor: accentColor,
                            uiZoomScale: z,
                            isEnglish: l10n.isEnglish
                        ) {
                            ensureGraphViewVisible()
                            if sidebarStore.highlightedGraphFolderId == item.id {
                                sidebarStore.highlightedGraphFolderId = nil
                            } else {
                                sidebarStore.highlightedGraphFolderId = item.id
                            }
                        }
                        .equatable()
                    }
                }
            }
        }
    }

    private func sectionToggleHeader(title: String, count: Int, isExpanded: Binding<Bool>, z: CGFloat) -> some View {
        Button {
            withAnimation(AexusMotion.snappySpring) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5 * z, weight: .bold))
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                Text(title)
                    .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                    .tracking(0.6)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                Text("\(count)")
                    .font(.system(size: 11.5 * z, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .monospacedDigit()
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .padding(.horizontal, 6)
    }

    private func emptyHint(_ text: String, z: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 12 * z))
            .foregroundStyle(AppleNotesTheme.tertiaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
    }

    private func ensureGraphViewVisible() {
        if sidebarStore.centerMode != .topologyStudio {
            appState.openNoteTopologyStudio()
        }
    }

    private func selectInGraph(_ noteId: UUID) {
        ensureGraphViewVisible()
        if let folder = sidebarStore.highlightedGraphFolderId, appState.referenceNoteSummary(for: noteId)?.folderId != folder {
            sidebarStore.highlightedGraphFolderId = nil
        }
        graphSession.focus(on: noteId, centerCamera: true)
    }
}

// MARK: - Recently Deleted

public struct TrashSidebarPanel: View {
    @ObservedObject private var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var pageLibraryStore: PageLibraryStore
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._pageLibraryStore = ObservedObject(wrappedValue: appState.pageLibraryStore)
    }

    public var body: some View {
        let _ = l10n.language
        let deleted = appState.pageTreeEntries.filter(\.isDeleted)
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.t("最近删除", "Recently Deleted"))
                .font(AppleNotesTheme.panelHeaderFont(scale: sidebarStore.uiZoomScale))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .frame(height: 58)
            HairlineDivider(axis: .horizontal)
            VStack(spacing: 3) {
                filterRow(L10n.t("全部", "All"), icon: "trash", kind: nil, count: deleted.count)
                filterRow(L10n.t("笔记", "Notes"), icon: "note.text", kind: .notes, count: deleted.filter { $0.kind == .notes }.count)
                filterRow(L10n.t("块页面", "Block Pages"), icon: "doc", kind: .notion, count: deleted.filter { $0.kind == .notion }.count)
            }
            .padding(12)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppleNotesTheme.sidebarBackground)
    }

    private func filterRow(_ title: String, icon: String, kind: PageTreeKind?, count: Int) -> some View {
        let selected = sidebarStore.recentlyDeletedKind == kind
        return Button {
            sidebarStore.recentlyDeletedKind = kind
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .frame(width: 18)
                Text(title)
                Spacer()
                Text(count.formatted())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(selected ? AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor) : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 7, showHoverBackground: true))
        .aexusPointingHand()
        .accessibilityLabel(title)
        .accessibilityValue(count.formatted())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct RecentlyDeletedWorkspaceView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var pageLibraryStore: PageLibraryStore
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var pendingDelete: PageTreeEntry?
    @State private var isEmptyConfirmationPresented = false
    @State private var lastRestored: PageTreeEntry?

    init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._pageLibraryStore = ObservedObject(wrappedValue: appState.pageLibraryStore)
    }

    var body: some View {
        let _ = l10n.language
        let all = appState.pageTreeEntries.filter(\.isDeleted)
        let visible = all.filter { sidebarStore.recentlyDeletedKind == nil || $0.kind == sidebarStore.recentlyDeletedKind }
        let folders = sidebarStore.snapshot.foldersById
        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        sidebarStore.recentlyDeletedKind.map {
                            $0 == .notes
                                ? L10n.t("已删除的笔记", "Deleted Notes")
                                : L10n.t("已删除的块页面", "Deleted Block Pages")
                        } ?? L10n.t("最近删除", "Recently Deleted")
                    )
                    .font(.title3.weight(.semibold))
                    Text(L10n.t("\(visible.count) 项", "\(visible.count) \(visible.count == 1 ? "item" : "items")"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                let emptyLabel: String = {
                    switch sidebarStore.recentlyDeletedKind {
                    case .notes: return L10n.t("清空笔记…", "Empty Notes…")
                    case .notion: return L10n.t("清空块页面…", "Empty Block Pages…")
                    case nil: return L10n.t("清倒废纸篓…", "Empty Trash…")
                    }
                }()
                let isTrashEmpty = visible.isEmpty
                let destructiveInk = Color(nsColor: .systemRed)
                Button {
                    isEmptyConfirmationPresented = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(emptyLabel)
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(isTrashEmpty ? AppleNotesTheme.secondaryText : destructiveInk)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(
                        isTrashEmpty ? AppleNotesTheme.secondarySurface : destructiveInk.opacity(0.10),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                isTrashEmpty ? AppleNotesTheme.hairlineDivider : destructiveInk.opacity(0.28),
                                lineWidth: 0.75
                            )
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 14))
                .aexusPointingHand(!isTrashEmpty)
                .disabled(isTrashEmpty)
                .opacity(isTrashEmpty ? 0.55 : 1.0)
            }
            .padding(.horizontal, 24)
            .frame(height: 58)
            HairlineDivider(axis: .horizontal)

            if let restored = lastRestored {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(sidebarStore.accessibleAccentColor)
                    Text(L10n.t("已恢复“\(displayTitle(restored))”", "Restored \"\(displayTitle(restored))\""))
                        .lineLimit(1)
                    Spacer()
                    Button(L10n.t("打开页面", "Open Page")) {
                        appState.openPage(restored.reference)
                    }
                    .buttonStyle(.borderless)
                }
                .font(.subheadline)
                .padding(.horizontal, 24)
                .padding(.vertical, 9)
                .background(AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor))
            }

            if visible.isEmpty {
                ContentUnavailableView(L10n.t("没有已删除的页面", "No Recently Deleted Pages"), systemImage: "trash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(PageTreeKind.allCases, id: \.self) { kind in
                            let entries = visible.filter { $0.kind == kind }
                            if !entries.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        Text(kind == .notes ? L10n.t("笔记", "Notes") : L10n.t("块页面", "Block Pages"))
                                            .font(.headline)
                                        if kind == .notes {
                                            Text(L10n.t("保留 30 天", "Kept for 30 days"))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 4)
                                    ForEach(entries) { entry in
                                        let parent = (entry.originalParent ?? entry.parent).flatMap { appState.pageTreeEntry(for: $0) }
                                        pageRow(entry, originalLocation: parent.map(displayTitle) ?? folders[entry.folderId]?.name)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 740)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.top)
            }
        }
        .background(AppleNotesTheme.notesListBackground)
        .alert(L10n.t("永久删除页面？", "Delete Page Permanently?"), isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { entry in
            Button(L10n.t("永久删除", "Delete Permanently"), role: .destructive) { appState.permanentlyDeletePage(entry.reference) }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: { entry in
            Text(L10n.t("将永久删除“\(displayTitle(entry))”。", "\"\(displayTitle(entry))\" will be permanently deleted."))
        }
        .alert(
            sidebarStore.recentlyDeletedKind == .notes
                ? L10n.t("清空已删除的笔记？", "Empty Deleted Notes?")
                : (sidebarStore.recentlyDeletedKind == .notion
                   ? L10n.t("清空已删除的块页面？", "Empty Deleted Block Pages?")
                   : L10n.t("清空最近删除？", "Empty Recently Deleted?")),
            isPresented: $isEmptyConfirmationPresented
        ) {
            Button(L10n.t("永久删除", "Delete Permanently"), role: .destructive) {
                switch sidebarStore.recentlyDeletedKind {
                case .notes:
                    appState.emptyRecentlyDeleted()
                case .notion:
                    appState.blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false)
                    appState.blockWorkspaceStore.emptyPageTrash()
                case nil:
                    if !appState.recentlyDeletedNoteSummaries.isEmpty {
                        appState.emptyRecentlyDeleted()
                    }
                    appState.blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false)
                    if !appState.blockWorkspaceStore.deletedPages.isEmpty {
                        appState.blockWorkspaceStore.emptyPageTrash()
                    }
                }
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(
                sidebarStore.recentlyDeletedKind == .notes
                    ? L10n.t("将永久删除最近删除中的所有笔记，此操作无法撤销。", "All deleted Notes in Recently Deleted will be permanently removed.")
                    : (sidebarStore.recentlyDeletedKind == .notion
                       ? L10n.t("将永久删除最近删除中的所有块页面，此操作无法撤销。", "All deleted Block Pages in Recently Deleted will be permanently removed.")
                       : L10n.t("将永久删除最近删除中的所有笔记和块页面，此操作无法撤销。", "All deleted Notes and Block Pages in Recently Deleted will be permanently removed."))
            )
        }
    }

    private func pageRow(_ entry: PageTreeEntry, originalLocation: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: entry.kind == .notes ? "note.text" : (entry.icon.isEmpty ? "doc" : entry.icon))
                .foregroundStyle(sidebarStore.accessibleAccentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(displayTitle(entry))
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if let originalLocation, !originalLocation.isEmpty {
                    Text(originalLocation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button {
                appState.restorePage(entry.reference)
                if appState.pageTreeEntries.contains(where: { $0.reference == entry.reference && !$0.isDeleted }) {
                    lastRestored = entry
                }
            } label: {
                Label(L10n.t("恢复", "Restore"), systemImage: "arrow.uturn.backward")
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("恢复 \(displayTitle(entry))", "Restore \(displayTitle(entry))"))
            .accessibilityLabel(L10n.t("恢复 \(displayTitle(entry))", "Restore \(displayTitle(entry))"))
            Menu {
                Button(L10n.t("永久删除…", "Delete Permanently…"), role: .destructive) { pendingDelete = entry }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(AppleNotesTheme.secondaryText)
            .fixedSize()
            .accessibilityLabel(L10n.t("页面操作：\(displayTitle(entry))", "Page Actions: \(displayTitle(entry))"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.secondarySurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }

    private func displayTitle(_ entry: PageTreeEntry) -> String {
        entry.title.isEmpty
            ? L10n.t("未命名", "Untitled")
            : LaTeXDisplayFormatter.formatForDisplay(entry.title)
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
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(category.tint.opacity(isSelected ? 0.22 : 0.12))
                        .frame(width: round(26 * z), height: round(26 * z))

                    Image(systemName: category.icon)
                        .font(.system(size: 13 * z, weight: .semibold))
                        .foregroundStyle(category.tint)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(category.title)
                        .font(.system(size: 13 * z, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    if let sizeLabel {
                        Text(sizeLabel)
                            .font(.system(size: 11 * z))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Text("\(count)")
                    .font(.system(size: 11 * z, weight: .medium, design: .rounded))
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
            .padding(.vertical, 6 * min(1.25, z))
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
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 7.5))
        .aexusPointingHand()
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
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
            HStack(spacing: 9) {
                Image(systemName: iconName)
                    .font(.system(size: 13 * z, weight: .medium))
                    .foregroundStyle(accentColor)
                    .frame(width: round(18 * z))

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(attachment.filename)
                        .font(.system(size: 12.5 * z, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("\(noteTitle) · \(UtilityPanelFormatters.byteSize(attachment.byteSize))")
                        .font(.system(size: 11 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6 * min(1.25, z))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 8))
        .aexusPointingHand()
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
        .help(L10n.t("选择附件", "Select Attachment"))
        .accessibilityLabel(attachment.filename)
    }
}

// MARK: - Private Pure Equatable Graph Panel Helpers

private struct GraphFolderLegendRow: View, Equatable {
    let item: GraphFolderLegendItem
    let isSelected: Bool
    let accentColor: Color
    let uiZoomScale: CGFloat
    let isEnglish: Bool
    let onSelect: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: GraphFolderLegendRow, rhs: GraphFolderLegendRow) -> Bool {
        lhs.item == rhs.item
            && lhs.isSelected == rhs.isSelected
            && lhs.accentColor == rhs.accentColor
            && lhs.uiZoomScale == rhs.uiZoomScale
            && lhs.isEnglish == rhs.isEnglish
    }

    var body: some View {
        let z = uiZoomScale
        let folderColor = Color(hex: item.colorHex)
        Button(action: onSelect) {
            HStack(spacing: 10 * min(1.3, z)) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(folderColor)
                    .frame(width: round(12 * z), height: round(12 * z))

                Text(item.name)
                    .font(.system(size: 14.5 * z, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                Text("\(item.noteCount)")
                    .font(AppleNotesTheme.compactBadgeFont(scale: z))
                    .foregroundStyle(isSelected ? accentColor : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(isSelected ? accentColor.opacity(0.18) : AppleNotesTheme.secondarySurface)
                    )
                    .monospacedDigit()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8 * min(1.3, z))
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
                        lineWidth: 1.0
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(isSelected ? L10n.t("清除文件夹筛选", "Clear folder filter") : L10n.t("筛选 \(item.name)", "Filter \(item.name)"))
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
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
    let uiZoomScale: CGFloat
    let isEnglish: Bool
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
            && lhs.isEnglish == rhs.isEnglish
    }

    var body: some View {
        let z = uiZoomScale
        let displayTitle = title.isEmpty
            ? L10n.t("未命名笔记", "Untitled Note")
            : LaTeXDisplayFormatter.formatForDisplay(title)
        HStack(spacing: 5) {
            Button(action: onSelect) {
                HStack(spacing: 10 * min(1.3, z)) {
                    Circle()
                        .fill(Color(hex: folderColorHex))
                        .frame(width: round(11 * z), height: round(11 * z))

                    Text(displayTitle)
                        .font(.system(size: 15 * z, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .simultaneousGesture(TapGesture(count: 2).onEnded { onOpenInEditor() })

            ZStack(alignment: .trailing) {
                if let badgeText {
                    HStack(spacing: 3.5) {
                        if let badgeIcon {
                            Image(systemName: badgeIcon)
                                .font(.system(size: 10.5 * z, weight: .semibold))
                        }
                        Text(badgeText)
                            .font(AppleNotesTheme.compactBadgeFont(scale: z))
                            .monospacedDigit()
                    }
                    .foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isSelected ? accentColor.opacity(0.18) : AppleNotesTheme.secondarySurface, in: Capsule())
                    .opacity(isHovered ? 0 : 1)
                    .accessibilityHidden(true)
                }
                Button(action: onOpenInEditor) {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 13 * z, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 24 * z, height: 22 * z)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .opacity(isHovered ? 1 : 0)
                .accessibilityLabel(L10n.t("在编辑器中打开 \(displayTitle)", "Open \(displayTitle) in Editor"))
                .help(L10n.t("在编辑器中打开笔记", "Open note in editor"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8.5 * min(1.3, z))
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
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button {
                onSelect()
            } label: {
                Label(L10n.t("在拓扑中聚焦", "Focus in Topology"), systemImage: "scope")
            }
            Button {
                onOpenInEditor()
            } label: {
                Label(L10n.t("在编辑器中打开", "Open in Editor"), systemImage: "doc.text")
            }
        }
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
            return L10n.t("今天", "Today")
        }
        if cal.isDateInYesterday(date) {
            return L10n.t("昨天", "Yesterday")
        }
        return dateFormatter.string(from: date)
    }
}
