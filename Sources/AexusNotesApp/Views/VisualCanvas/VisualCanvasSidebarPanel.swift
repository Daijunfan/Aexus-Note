import Foundation
import SwiftUI
import AppKit
import AexusCore
import AexusGraph
import AexusWorkspace

// MARK: - Unified Pad Sidebar Filter & Artwork Row Model

public enum VisualCanvasLibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case mindMap
    case diagram
    case topology

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mindMap: return L10n.t("思维导图", "Mind Map")
        case .diagram: return L10n.t("节点流图", "Node Flow")
        case .topology: return L10n.t("笔记拓扑", "Note Topology")
        }
    }

    public var systemImage: String {
        switch self {
        case .mindMap: return "arrow.triangle.branch"
        case .diagram: return "flowchart"
        case .topology: return "point.3.connected.trianglepath.dotted"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .mindMap: return "⌘8"
        case .diagram: return "⌘5"
        case .topology: return "⌘4"
        }
    }

    var subMode: VisualCanvasSubMode {
        switch self {
        case .mindMap: return .mindmap
        case .diagram: return .diagram
        case .topology: return .topology
        }
    }
}

private enum VisualCanvasWorkPayload: Equatable {
    case mindMap(MindMapDocument)
    case diagram(DrawioDiagram)
}

private struct VisualCanvasWorkItem: Identifiable, Equatable {
    let id: String
    let rawUUID: UUID
    let title: String
    let subtitle: String
    let systemImage: String
    let badgeHex: String
    let isStarred: Bool
    let updatedAt: Date
    let mode: VisualCanvasMode
    let payload: VisualCanvasWorkPayload
}

// MARK: - Unified Pad Sidebar Panel (`VisualCanvasSidebarPanel`)

/// Unified left sidebar for **Pad**, housing all 3 visual thinking sub-modes in exact order:
/// 1. `思维导图 / Mind Map`
/// 2. `节点流图 / Node Flow`
/// 3. `笔记拓扑 / Note Topology` (overview metrics, layout controls, folder legend, hubs & orphans)
public struct VisualCanvasSidebarPanel: View {
    public let appState: AppState

    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var mindMapStore: MindMapStudioStore
    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var graphSession: KnowledgeGraphSession
    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    @Namespace private var filterPillNamespace
    @State private var hoveredFilter: VisualCanvasLibraryFilter? = nil
    @State private var searchText: String = ""
    @State private var cachedAllItems: [VisualCanvasWorkItem] = []
    @State private var renamingItemId: String? = nil
    @State private var renameDraft: String = ""
    @State private var isNewMenuHovered: Bool = false
    @State private var isImportMenuHovered: Bool = false
    @State private var isHubsExpanded: Bool = true
    @State private var isOrphansExpanded: Bool = true
    @State private var isLegendExpanded: Bool = true

    public init(appState: AppState, graphSession: KnowledgeGraphSession? = nil) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._mindMapStore = ObservedObject(wrappedValue: appState.mindMapStore)
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
        self._graphSession = ObservedObject(wrappedValue: graphSession ?? appState.knowledgeGraphSession)
    }

    private var isDarkAppearance: Bool {
        switch appState.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return colorScheme == .dark
        }
    }

    private var z: CGFloat {
        min(1.22, max(0.92, sidebarStore.uiZoomScale))
    }

    private func rebuildCachedItems() {
        var combined: [VisualCanvasWorkItem] = []

        for doc in mindMapStore.documents {
            let structureLabel = doc.structure.localizedName
            combined.append(VisualCanvasWorkItem(
                id: "mm:\(doc.id.uuidString)",
                rawUUID: doc.id,
                title: doc.title.isEmpty ? L10n.t("未命名导图", "Untitled Mind Map") : doc.title,
                subtitle: L10n.t("导图 · \(structureLabel)", "Mind Map · \(structureLabel)"),
                systemImage: doc.structure.systemImage,
                badgeHex: isDarkAppearance ? "#F59E0B" : "#B45309",
                isStarred: doc.isFavorite,
                updatedAt: doc.updatedAt,
                mode: .mindMap,
                payload: .mindMap(doc)
            ))
        }

        for diag in drawioStore.diagrams {
            let subtitle = L10n.t(
                "节点流图 · \(diag.nodeCount) 节点 · \(diag.edgeCount) 连线",
                "Node Flow · \(diag.nodeCount) nodes · \(diag.edgeCount) edges"
            )
            combined.append(VisualCanvasWorkItem(
                id: "dio:\(diag.id.uuidString)",
                rawUUID: diag.id,
                title: diag.title.isEmpty ? L10n.t("未命名节点流图", "Untitled Node Flow") : diag.title,
                subtitle: subtitle,
                systemImage: diag.icon.isEmpty ? "flowchart" : diag.icon,
                badgeHex: diag.accentHex.isEmpty ? "#0284C7" : diag.accentHex,
                isStarred: diag.isPinned,
                updatedAt: diag.updatedAt,
                mode: .diagram,
                payload: .diagram(diag)
            ))
        }

        cachedAllItems = combined.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.title < rhs.title
        }
    }

    private var activeFilter: VisualCanvasLibraryFilter {
        switch sidebarStore.visualCanvasSubMode {
        case .mindmap: return .mindMap
        case .diagram: return .diagram
        case .topology: return .topology
        }
    }

    private var filteredItems: [VisualCanvasWorkItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return cachedAllItems.filter { item in
            switch activeFilter {
            case .mindMap: if item.mode != .mindMap { return false }
            case .diagram: if item.mode != .diagram { return false }
            case .topology: return false
            }
            guard !q.isEmpty else { return true }
            if item.title.lowercased().contains(q) || item.subtitle.lowercased().contains(q) {
                return true
            }
            if case .mindMap(let doc) = item.payload {
                return doc.nodes.contains(where: { $0.title.lowercased().contains(q) })
            }
            return false
        }
    }

    private var starredItems: [VisualCanvasWorkItem] {
        filteredItems.filter(\.isStarred)
    }

    private var regularItems: [VisualCanvasWorkItem] {
        filteredItems.filter { !$0.isStarred }
    }

    public var body: some View {
        let _ = l10n.language

        VStack(spacing: 0) {
            panelHeader
            HairlineDivider(axis: .horizontal)

            VStack(spacing: 8) {
                filterCapsuleStrip
                if activeFilter == .topology {
                    topologySearchField
                } else {
                    searchFilterField
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)

            HairlineDivider(axis: .horizontal)

            if activeFilter == .topology {
                topologySidebarContent
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if filteredItems.isEmpty {
                            emptyLibraryCard
                        } else {
                            if !starredItems.isEmpty {
                                artworkSection(title: L10n.t("已加星标", "Starred"), items: starredItems)
                            }
                            if !regularItems.isEmpty {
                                artworkSection(
                                    title: starredItems.isEmpty ? nil : L10n.t("画布", "Canvases"),
                                    items: regularItems
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .onAppear {
            mindMapStore.bootstrapIfNeeded()
            drawioStore.bootstrapIfNeeded()
            rebuildCachedItems()
        }
        .onChange(of: mindMapStore.documents) { _, _ in
            rebuildCachedItems()
        }
        .onChange(of: drawioStore.diagrams) { _, _ in
            rebuildCachedItems()
        }
        .onChange(of: colorScheme) { _, _ in
            rebuildCachedItems()
        }
        .onChange(of: l10n.language) { _, _ in
            rebuildCachedItems()
        }
    }

    // MARK: - Header & Unified Creation Menu

    private var panelHeader: some View {
        let accent = sidebarStore.accessibleAccentColor

        return HStack(spacing: 6) {
            Image(systemName: activeFilter.systemImage)
                .font(.system(size: 13.5 * z, weight: .semibold))
                .foregroundStyle(accent)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 16)

            Text(L10n.t("画板", "Pad"))
                .font(AppleNotesTheme.panelHeaderFont(scale: z))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
                .fixedSize()

            Spacer()

            if activeFilter == .topology {
                Button {
                    if let id = appState.createNoteForDiagram(title: nil) {
                        graphSession.focus(on: id, centerCamera: true)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text(L10n.t("新建笔记", "New Note"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 5)
                    .background(
                        isNewMenuHovered ? accent.opacity(0.24) : accent.opacity(0.15),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .onHover { isNewMenuHovered = $0 }
                .mindMapPointingHand()
                .help(L10n.t("在笔记拓扑中新建笔记", "Create a new note in Note Topology"))
            } else {
                // Quick Import Menu
                Menu {
                    Button {
                        mindMapStore.presentImportPanel()
                        activateCanvasMode(.mindMap)
                    } label: {
                        Label(
                            L10n.t("导入思维导图 (.xmind / .opml / .md)…", "Import Mind Map (.xmind / .opml / .md)…"),
                            systemImage: "arrow.triangle.branch"
                        )
                    }

                    Button {
                        activateCanvasMode(.diagram)
                        drawioStore.importDrawioFilesFromDisk(isDark: isDarkAppearance)
                    } label: {
                        Label(
                            L10n.t("导入节点流图 (.drawio / .xml)…", "Import Node Flow (.drawio / .xml)…"),
                            systemImage: "flowchart"
                        )
                    }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 12.5 * z, weight: .medium))
                        .foregroundStyle(isImportMenuHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(
                            isImportMenuHovered ? AppleNotesTheme.hoverSurface : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 26)
                .onHover { isImportMenuHovered = $0 }
                .mindMapPointingHand()
                .help(L10n.t("导入本地 .xmind / .opml / .drawio 文件", "Import local .xmind / .opml / .drawio files"))

                // Unified `+ 新建` Menu
                Menu {
                    Section(L10n.t("新建空白画布", "New Blank Canvas")) {
                        Button {
                            _ = mindMapStore.createNewDocument(folderId: appState.resolvedCreationFolderId())
                            activateCanvasMode(.mindMap)
                        } label: {
                            Label(L10n.t("新建思维导图 (⌘8)", "New Mind Map (⌘8)"), systemImage: "arrow.triangle.branch")
                        }

                        Button {
                            _ = drawioStore.createBlankDiagram(
                                title: L10n.t("未命名节点流图", "Untitled Node Flow"),
                                folderId: appState.resolvedCreationFolderId(),
                                isDark: isDarkAppearance
                            )
                            activateCanvasMode(.diagram)
                        } label: {
                            Label(L10n.t("新建节点流图 (⌘5)", "New Node Flow (⌘5)"), systemImage: "flowchart")
                        }
                    }

                    Section(L10n.t("从精选模板新建", "From Templates")) {
                        Menu(L10n.t("思维导图模板", "Mind Map Templates")) {
                            ForEach(MindMapBuiltInTemplate.allCases) { tpl in
                                Button {
                                    _ = mindMapStore.createFromTemplate(tpl, folderId: appState.resolvedCreationFolderId())
                                    activateCanvasMode(.mindMap)
                                } label: {
                                    Label(tpl.title, systemImage: tpl.icon)
                                }
                            }
                        }

                        Menu(L10n.t("节点流图模板", "Node Flow Templates")) {
                            ForEach(DrawioBuiltInTemplate.allCases.filter { $0 != .blankCanvas }) { tpl in
                                Button {
                                    _ = drawioStore.createDiagramFromTemplate(tpl, createLinkedNotes: true, isDark: isDarkAppearance)
                                    activateCanvasMode(.diagram)
                                } label: {
                                    Label(tpl.title, systemImage: tpl.icon)
                                }
                            }
                        }
                    }

                    if let activeNote = appState.activeNote, !activeNote.isDeleted, !appState.isNoteRedactedLocked(activeNote) {
                        let noteTitle = activeNote.title.isEmpty ? L10n.t("当前笔记", "Current Note") : activeNote.title
                        Section(L10n.t("从当前笔记编译", "Compile from Current Note")) {
                            Button {
                                _ = mindMapStore.createMindMapFromNote(note: activeNote)
                                activateCanvasMode(.mindMap)
                            } label: {
                                Label(
                                    L10n.t("将「\(noteTitle)」转为思维导图", "Convert \"\(noteTitle)\" to Mind Map"),
                                    systemImage: "wand.and.stars"
                                )
                            }

                            Button {
                                _ = drawioStore.compileNoteToDiagram(note: activeNote, direction: .leftToRight, isDark: isDarkAppearance)
                                activateCanvasMode(.diagram)
                            } label: {
                                Label(
                                    L10n.t("将「\(noteTitle)」转为节点流图", "Convert \"\(noteTitle)\" to Node Flow"),
                                    systemImage: "flowchart"
                                )
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text(L10n.t("新建", "New"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 5)
                    .background(
                        isNewMenuHovered ? accent.opacity(0.24) : accent.opacity(0.15),
                        in: Capsule()
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .onHover { isNewMenuHovered = $0 }
                .mindMapPointingHand()
                .help(L10n.t("新建思维导图、节点流图或从模板创建", "Create a Mind Map, Node Flow, or from template"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - 3-Sub-Button Segmented Switcher (`思维导图` / `节点流图` / `笔记拓扑`)

    private var filterCapsuleStrip: some View {
        let accent = sidebarStore.accessibleAccentColor

        return HStack(spacing: 3) {
            ForEach(VisualCanvasLibraryFilter.allCases) { f in
                let isSelected = (activeFilter == f)
                let isHovered = (hoveredFilter == f)
                Button {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        appState.switchVisualCanvasSubMode(f.subMode)
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: f.systemImage)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        Text(f.displayName)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .foregroundStyle(
                        isSelected
                            ? accent
                            : (isHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 6)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(AppleNotesTheme.editorBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(accent.opacity(0.30), lineWidth: 0.75)
                                )
                                .shadow(color: Color.black.opacity(0.05), radius: 2, y: 1)
                                .matchedGeometryEffect(id: "visualCanvasFilterActive", in: filterPillNamespace)
                        } else if isHovered {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(AppleNotesTheme.hoverSurface)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hoveredFilter = inside ? f : (hoveredFilter == f ? nil : hoveredFilter)
                }
                .mindMapPointingHand()
                .help("\(f.displayName) (\(f.shortcutHint))")
                .accessibilityLabel(f.displayName)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var searchFilterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppleNotesTheme.tertiaryText)

            TextField(L10n.t("搜索画布…", "Search Pad…"), text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5 * z))

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
                .buttonStyle(.plain)
                .mindMapPointingHand()
                .help(L10n.t("清空搜索词", "Clear search"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var topologySearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppleNotesTheme.tertiaryText)

            TextField(L10n.t("筛选拓扑节点…", "Filter topology nodes…"), text: $graphSession.search)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5 * z))

            if !graphSession.search.isEmpty {
                Button {
                    graphSession.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
                .buttonStyle(.plain)
                .mindMapPointingHand()
                .help(L10n.t("清空筛选", "Clear filter"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Note Topology Overview & Controls Panel (Pad Sub-Mode #3)

    private var topologySidebarContent: some View {
        let graphSnap = sidebarStore.snapshot.graph
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let selectedId = graphSession.focusNoteId

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                // Compact Metrics Strip
                HStack(spacing: 0) {
                    topologyMetric(value: graphSnap.totalNotes, label: L10n.t("笔记", "Notes"))
                    HairlineDivider(axis: .vertical)
                    topologyMetric(value: graphSnap.totalLinks, label: L10n.t("链接", "Links"))
                    HairlineDivider(axis: .vertical)
                    topologyMetric(value: graphSnap.connectedNotes, label: L10n.t("已连接", "Linked"))
                }
                .padding(.vertical, 8)
                .fixedSize(horizontal: false, vertical: true)
                .background(AppleNotesTheme.secondarySurface.opacity(0.75), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                // Layout & Display Controls Card
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("布局与显示", "Layout & Display"))
                        .font(.system(size: 11 * z, weight: .bold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .padding(.horizontal, 4)

                    HStack(spacing: 3) {
                        topologyLayoutChip(.forceGraph, title: L10n.t("全局", "Global"), icon: "circle.hexagongrid.fill", accent: accessibleAccent)
                        topologyLayoutChip(.radialLocal, title: L10n.t("局部", "Local"), icon: "target", accent: accessibleAccent)
                        topologyLayoutChip(.mindmapReady, title: L10n.t("层级", "Tree"), icon: "point.3.connected.trianglepath.dotted", accent: accessibleAccent)
                    }
                    .padding(2.5)
                    .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    if graphSession.mode == .radialLocal {
                        HStack(spacing: 6) {
                            Text(L10n.t("关联层级", "Depth"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(AppleNotesTheme.secondaryText)
                            Spacer()
                            HStack(spacing: 3) {
                                ForEach(1...3, id: \.self) { hop in
                                    let active = graphSession.depth == hop
                                    Button("\(hop)") {
                                        graphSession.depth = hop
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11, weight: active ? .bold : .medium).monospacedDigit())
                                    .foregroundStyle(active ? accessibleAccent : AppleNotesTheme.secondaryText)
                                    .frame(width: 24, height: 22)
                                    .background(
                                        active ? accentColor.opacity(0.16) : AppleNotesTheme.secondarySurface,
                                        in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    )
                                    .mindMapPointingHand()
                                }
                            }
                        }
                        .padding(.horizontal, 4)
                    }

                    HStack(spacing: 6) {
                        topologyOptionToggle(
                            title: L10n.t("共享标签", "Tags"),
                            icon: "number",
                            isOn: $graphSession.includeSharedTags,
                            accent: accessibleAccent
                        )
                        topologyOptionToggle(
                            title: L10n.t("跨空间关联", "Cross-Links"),
                            icon: "sparkles",
                            isOn: $graphSession.showCrossLinks,
                            accent: accessibleAccent
                        )
                    }
                }

                HairlineDivider(axis: .horizontal)

                // Folder Color Filter Legend
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        topologySectionToggle(title: L10n.t("按文件夹筛选", "Filter by Folder"), count: graphSnap.legend.count, isExpanded: $isLegendExpanded)
                        if sidebarStore.highlightedGraphFolderId != nil {
                            Button(L10n.t("全部", "All")) {
                                sidebarStore.highlightedGraphFolderId = nil
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accessibleAccent)
                            .mindMapPointingHand()
                        }
                    }

                    if isLegendExpanded {
                        ForEach(graphSnap.legend) { item in
                            let isSelected = sidebarStore.highlightedGraphFolderId == item.id
                            Button {
                                sidebarStore.highlightedGraphFolderId = isSelected ? nil : item.id
                            } label: {
                                HStack(spacing: 8) {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(Color(hex: item.colorHex))
                                        .frame(width: 10, height: 10)
                                    Text(item.name)
                                        .font(.system(size: 12.5 * z, weight: isSelected ? .semibold : .regular))
                                        .foregroundStyle(AppleNotesTheme.primaryText)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(item.noteCount)")
                                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(isSelected ? accessibleAccent : AppleNotesTheme.secondaryText)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            Capsule().fill(isSelected ? accentColor.opacity(0.18) : AppleNotesTheme.secondarySurface)
                                        )
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .mindMapPointingHand()
                        }
                    }
                }

                HairlineDivider(axis: .horizontal)

                // Core Hubs
                VStack(alignment: .leading, spacing: 5) {
                    topologySectionToggle(title: L10n.t("核心节点", "Top Hubs"), count: graphSnap.hubs.count, isExpanded: $isHubsExpanded)

                    if isHubsExpanded {
                        if graphSnap.hubs.isEmpty {
                            Text(L10n.t("在笔记中使用 [[双链]]，高关联节点会出现在这里。", "Add [[WikiLinks]] in notes to see connected hubs here."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(AppleNotesTheme.tertiaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                        } else {
                            ForEach(graphSnap.hubs) { hub in
                                topologyNoteRow(
                                    noteId: hub.id,
                                    title: hub.title,
                                    folderColorHex: hub.folderColorHex,
                                    degree: hub.degree,
                                    isSelected: selectedId == hub.id,
                                    accentColor: accentColor
                                )
                            }
                        }
                    }
                }

                if !graphSnap.orphans.isEmpty {
                    HairlineDivider(axis: .horizontal)

                    VStack(alignment: .leading, spacing: 5) {
                        topologySectionToggle(title: L10n.t("未连接的笔记", "Unlinked Notes"), count: graphSnap.orphans.count, isExpanded: $isOrphansExpanded)

                        if isOrphansExpanded {
                            ForEach(graphSnap.orphans.prefix(30)) { orphan in
                                topologyNoteRow(
                                    noteId: orphan.id,
                                    title: orphan.title,
                                    folderColorHex: orphan.folderColorHex,
                                    degree: nil,
                                    isSelected: selectedId == orphan.id,
                                    accentColor: accentColor
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
    }

    private func topologyMetric(value: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(value, format: .number)
                .font(.system(size: 14.5 * z, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AppleNotesTheme.primaryText)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
    }

    private func topologyLayoutChip(_ mode: GraphVisualizationMode, title: String, icon: String, accent: Color) -> some View {
        let isSelected = graphSession.mode == mode
        return Button {
            withAnimation(AexusMotion.snappySpring) {
                graphSession.mode = mode
            }
        } label: {
            HStack(spacing: 3.5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(isSelected ? accent : AppleNotesTheme.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? AppleNotesTheme.editorBackground : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .mindMapPointingHand()
    }

    private func topologyOptionToggle(title: String, icon: String, isOn: Binding<Bool>, accent: Color) -> some View {
        let active = isOn.wrappedValue
        return Button {
            withAnimation(AexusMotion.snappySpring) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(active ? accent : AppleNotesTheme.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 7)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(active ? accent.opacity(0.14) : AppleNotesTheme.secondarySurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(active ? accent.opacity(0.32) : Color.clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .mindMapPointingHand()
    }

    private func topologySectionToggle(title: String, count: Int, isExpanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(AexusMotion.snappySpring) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                Text(title)
                    .font(.system(size: 11 * z, weight: .bold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                Text("\(count)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .mindMapPointingHand()
        .padding(.horizontal, 4)
    }

    private func topologyNoteRow(
        noteId: UUID,
        title: String,
        folderColorHex: String,
        degree: Int?,
        isSelected: Bool,
        accentColor: Color
    ) -> some View {
        HStack(spacing: 6) {
            Button {
                if let folder = sidebarStore.highlightedGraphFolderId, appState.referenceNoteSummary(for: noteId)?.folderId != folder {
                    sidebarStore.highlightedGraphFolderId = nil
                }
                graphSession.focus(on: noteId, centerCamera: true)
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(hex: folderColorHex))
                        .frame(width: 9, height: 9)
                    Text(title.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : title)
                        .font(.system(size: 12.5 * z, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .mindMapPointingHand()
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                appState.navigateToNote(id: noteId)
            })

            if let degree {
                Text("\(degree)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(AppleNotesTheme.secondarySurface, in: Capsule())
            }

            Button {
                appState.navigateToNote(id: noteId)
            } label: {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
            .buttonStyle(.plain)
            .mindMapPointingHand()
            .help(L10n.t("在编辑器中打开笔记", "Open note in editor"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(isSelected ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor) : Color.clear)
        )
        .contextMenu {
            Button {
                graphSession.focus(on: noteId, centerCamera: true)
            } label: {
                Label(L10n.t("在拓扑中聚焦", "Focus in Topology"), systemImage: "scope")
            }
            Button {
                appState.navigateToNote(id: noteId)
            } label: {
                Label(L10n.t("在编辑器中打开", "Open in Editor"), systemImage: "doc.text")
            }
        }
    }

    // MARK: - Unified Artwork Sections & Rows (Mind Map & Node Flow)

    private func artworkSection(title: String?, items: [VisualCanvasWorkItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title)
                    .font(.system(size: 11 * z, weight: .bold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 6)
            }

            ForEach(items) { item in
                VisualCanvasWorkRowView(
                    item: item,
                    isSelected: isItemActive(item),
                    isRenaming: renamingItemId == item.id,
                    renameDraft: $renameDraft,
                    uiZoomScale: z,
                    onOpen: { openItem(item) },
                    onToggleStar: { toggleStar(item) },
                    onConvertCrossCanvas: { convertCrossCanvas(item) },
                    onBeginRename: {
                        renameDraft = item.title
                        renamingItemId = item.id
                    },
                    onCommitRename: { newTitle in
                        renameDraft = newTitle
                        commitRowRename(item)
                    },
                    onCancelRename: {
                        if renamingItemId == item.id {
                            renamingItemId = nil
                        }
                    },
                    onDuplicate: { duplicateItem(item) },
                    onDelete: { deleteItem(item) }
                )
            }
        }
    }

    private func isItemActive(_ item: VisualCanvasWorkItem) -> Bool {
        switch item.payload {
        case .mindMap(let doc):
            let inMindMapMode = (sidebarStore.centerMode == .mindmapStudio)
                || (sidebarStore.centerMode != .drawioStudio && sidebarStore.centerMode != .topologyStudio && sidebarStore.activeSidebarTab == .mindmap)
            return inMindMapMode && (mindMapStore.activeDocument?.id == doc.id)
        case .diagram(let diag):
            let inDiagramMode = (sidebarStore.centerMode == .drawioStudio)
                || (sidebarStore.centerMode != .mindmapStudio && sidebarStore.centerMode != .topologyStudio && sidebarStore.activeSidebarTab == .drawio)
            return inDiagramMode && (drawioStore.activeDiagram?.id == diag.id)
        }
    }

    private var emptyLibraryCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(
                searchText.isEmpty
                    ? L10n.t("暂无\(activeFilter.displayName)", "No \(activeFilter.displayName) yet")
                    : L10n.t("没有匹配的画布", "No matching items")
            )
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(AppleNotesTheme.secondaryText)
            if !searchText.isEmpty {
                Button(L10n.t("清除搜索", "Clear Search")) { searchText = "" }
                    .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
    }

    // MARK: - Item Dispatch Helpers

    private func activateCanvasMode(_ mode: VisualCanvasMode) {
        switch mode {
        case .mindMap: appState.switchVisualCanvasSubMode(.mindmap)
        case .diagram: appState.switchVisualCanvasSubMode(.diagram)
        case .topology: appState.switchVisualCanvasSubMode(.topology)
        }
    }

    private func openItem(_ item: VisualCanvasWorkItem) {
        switch item.payload {
        case .mindMap(let doc):
            appState.openMindMapStudio(documentId: doc.id)
        case .diagram(let diagram):
            appState.openDrawioStudio(diagramId: diagram.id)
        }
    }

    private func toggleStar(_ item: VisualCanvasWorkItem) {
        switch item.payload {
        case .mindMap(let doc):
            mindMapStore.toggleFavorite(id: doc.id)
        case .diagram(let diag):
            drawioStore.togglePinDiagram(id: diag.id)
        }
    }

    private func commitRowRename(_ item: VisualCanvasWorkItem) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingItemId = nil
        guard !trimmed.isEmpty else { return }
        switch item.payload {
        case .mindMap(let doc):
            mindMapStore.renameDocument(id: doc.id, newTitle: trimmed)
        case .diagram(let diag):
            drawioStore.renameDiagram(id: diag.id, newTitle: trimmed)
        }
    }

    private func duplicateItem(_ item: VisualCanvasWorkItem) {
        switch item.payload {
        case .mindMap(let doc):
            mindMapStore.duplicateDocument(id: doc.id)
            activateCanvasMode(.mindMap)
        case .diagram(let diag):
            activateCanvasMode(.diagram)
            drawioStore.duplicateDiagram(id: diag.id, isDark: isDarkAppearance)
        }
    }

    private func deleteItem(_ item: VisualCanvasWorkItem) {
        switch item.payload {
        case .mindMap(let doc):
            mindMapStore.deleteDocument(id: doc.id)
        case .diagram(let diag):
            drawioStore.deleteDiagram(id: diag.id, isDark: isDarkAppearance)
        }
    }

    private func convertCrossCanvas(_ item: VisualCanvasWorkItem) {
        switch item.payload {
        case .mindMap(let doc):
            _ = VisualCanvasBridgeService.convertMindMapToDiagram(
                mindMap: doc,
                appState: appState,
                isDark: isDarkAppearance
            )
        case .diagram(let diag):
            VisualCanvasBridgeService.convertDiagramToMindMap(
                diagramId: diag.id,
                appState: appState
            )
        }
    }
}

// MARK: - Isolated Leaf Row View (Zero Sidebar-Wide Hover Invalidation)

private struct VisualCanvasWorkRowView: View {
    let item: VisualCanvasWorkItem
    let isSelected: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    let uiZoomScale: CGFloat
    let onOpen: () -> Void
    let onToggleStar: () -> Void
    let onConvertCrossCanvas: () -> Void
    let onBeginRename: () -> Void
    let onCommitRename: (String) -> Void
    let onCancelRename: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        let z = uiZoomScale
        let itemTint = Color(hex: item.badgeHex)

        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(isSelected ? itemTint.opacity(0.18) : itemTint.opacity(0.11))
                    .frame(width: 26, height: 26)
                Image(systemName: item.systemImage)
                    .font(.system(size: 12.5 * z, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(itemTint)
            }

            if isRenaming {
                AexusStyledInlineRenameField(
                    initialText: renameDraft.isEmpty ? item.title : renameDraft,
                    placeholder: L10n.t("画布标题", "Title"),
                    fontSize: 13 * z,
                    fontWeight: .medium,
                    accentColor: itemTint,
                    fillColor: AppleNotesTheme.editorBackground,
                    height: 22,
                    onCommit: { newTitle, _ in
                        onCommitRename(newTitle)
                    },
                    onCancel: { _ in
                        onCancelRename()
                    }
                )
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(item.title)
                            .font(.system(size: 13 * z, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(AppleNotesTheme.primaryText)
                            .lineLimit(1)

                        if item.isStarred {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.orange)
                        }
                    }

                    Text(item.subtitle)
                        .font(.system(size: 11.5 * z))
                        .foregroundStyle(AppleNotesTheme.primaryText.opacity(0.76))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if isHovered && !isRenaming {
                quickIconButton(
                    icon: item.isStarred ? "star.fill" : "star",
                    tint: item.isStarred ? .orange : AppleNotesTheme.secondaryText,
                    tooltip: item.isStarred ? L10n.t("取消星标", "Unstar") : L10n.t("添加星标", "Star"),
                    action: onToggleStar
                )
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(
                    isSelected
                        ? AppleNotesTheme.sidebarSelectedFill(accent: itemTint)
                        : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(
                    isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: itemTint) : Color.clear,
                    lineWidth: 0.85
                )
        )
        .animation(MindMapStudioMotion.microHover, value: isHovered)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .mindMapPointingHand()
        .onTapGesture {
            guard !isRenaming else { return }
            onOpen()
        }
        .contextMenu {
            Button(item.isStarred ? L10n.t("取消星标置顶", "Remove Star") : L10n.t("星标置顶", "Star & Pin")) { onToggleStar() }
            Button(L10n.t("重命名…", "Rename…")) { onBeginRename() }
            Button(L10n.t("复制副本", "Duplicate")) { onDuplicate() }
            Divider()
            Button {
                onConvertCrossCanvas()
            } label: {
                Label(
                    item.mode == .mindMap
                        ? L10n.t("转换为节点流图", "Convert to Node Flow")
                        : L10n.t("转换为思维导图", "Convert to Mind Map"),
                    systemImage: item.mode == .mindMap ? "flowchart" : "arrow.triangle.branch"
                )
            }
            Divider()
            Button(L10n.t("删除画布", "Delete"), role: .destructive) { onDelete() }
        }
    }

    private func quickIconButton(
        icon: String,
        tint: Color,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 21, height: 21)
                .background(AppleNotesTheme.secondarySurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .mindMapPointingHand()
        .help(tooltip)
    }
}
