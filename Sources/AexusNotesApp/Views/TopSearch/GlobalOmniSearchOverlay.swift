import SwiftUI
import AppKit
import AexusCore
import AexusWorkspace
import AexusStudy
import AexusGraph

// MARK: - Drop-In Host Overlay for MainWorkspaceView ZStack

/// Zero-boilerplate host view for `MainWorkspaceView`'s root `ZStack`.
/// Automatically installs `⌘K` (when no editor text is selected) / `⇧⌘F` shortcuts
/// and animates `GlobalOmniSearchOverlay` with smooth Apple Sequoia spring physics.
public struct GlobalOmniSearchHostOverlay: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var controller: GlobalOmniSearchController
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(
        appState: AppState,
        controller: GlobalOmniSearchController? = nil
    ) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._controller = ObservedObject(wrappedValue: controller ?? .shared)
    }

    private var isOverlayVisible: Bool {
        controller.isPresented || sidebarStore.isGlobalSearchPresented
    }

    public var body: some View {
        let _ = l10n.language
        ZStack {
            if isOverlayVisible {
                GlobalOmniSearchOverlay(
                    appState: appState,
                    controller: controller
                ) {
                    appState.dismissGlobalSearch()
                }
                .transition(
                    .asymmetric(
                        insertion: .scale(scale: 0.96, anchor: .top).combined(with: .opacity),
                        removal: .scale(scale: 0.975, anchor: .top).combined(with: .opacity)
                    )
                )
            }
        }
        .animation(AexusMotion.panelSpring, value: isOverlayVisible)
        .onAppear {
            controller.installShortcutMonitorIfNeeded(appState: appState)
        }
        .onChange(of: sidebarStore.isGlobalSearchPresented) { _, presented in
            if presented && !controller.isPresented {
                controller.present(appState: appState)
            } else if !presented && controller.isPresented {
                controller.dismiss()
            }
        }
    }
}

// MARK: - Unified Cross-Studio Omni-Search Item Models

private enum OmniQuickCommandAction: String, CaseIterable, Equatable, Sendable {
    case newNote
    case newFolder
    case openStudyStudio
    case openBlockWorkspace
    case openMindMapStudio
    case openDrawioStudio
    case openKnowledgeGraph
    case openGallery
    case openAttachments
    case toggleFocusMode
    case toggleInspector
    case openShortcutCheatSheet
    case openWelcomeOnboarding
    case zoomIn
    case zoomOut
    case resetZoom

    var systemImage: String {
        switch self {
        case .newNote: return "square.and.pencil"
        case .newFolder: return "folder.badge.plus"
        case .openStudyStudio: return "book.pages"
        case .openBlockWorkspace: return "square.grid.2x2"
        case .openMindMapStudio: return "arrow.triangle.branch"
        case .openDrawioStudio: return "flowchart"
        case .openKnowledgeGraph: return "point.3.connected.trianglepath.dotted"
        case .openGallery: return "square.grid.2x2"
        case .openAttachments: return "paperclip"
        case .toggleFocusMode: return "arrow.up.left.and.arrow.down.right"
        case .toggleInspector: return "sidebar.trailing"
        case .openShortcutCheatSheet: return "keyboard"
        case .openWelcomeOnboarding: return "sparkles"
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        case .resetZoom: return "1.magnifyingglass"
        }
    }

    func metadata(isFocusMode: Bool, isInspectorVisible: Bool) -> (title: String, subtitle: String, shortcut: String?, keywords: [String]) {
        switch self {
        case .newNote:
            return (
                L10n.t("新建笔记", "New Note"),
                L10n.t("在当前文件夹立即创建一篇空白笔记", "Create a blank note in the current folder"),
                "⌘N",
                ["create", "new", "note", "write", "新建", "笔记"]
            )
        case .newFolder:
            return (
                L10n.t("新建文件夹", "New Folder"),
                L10n.t("在左侧目录树新建分类文件夹", "Create a new folder in the sidebar tree"),
                "⇧⌘N",
                ["folder", "create", "新建文件夹", "文件夹"]
            )
        case .openStudyStudio:
            return (
                L10n.t("超级阅读器 (Reader)", "Super Reader (Reader)"),
                L10n.t("PDF / EPUB / 网页 HTML / Markdown / 文档沉浸阅读与划词导图", "Immersive PDF, EPUB, Web HTML, Markdown & doc reading with Mind Map excerpts"),
                "⌘6",
                ["study", "reader", "super reader", "marginnote", "pdf", "epub", "html", "web", "markdown", "rtf", "docx", "超级阅读器", "阅读", "阅读器", "精读", "文献", "摘录"]
            )
        case .openBlockWorkspace:
            return (
                L10n.t("多维块空间 (Workspace)", "Block Workspace"),
                L10n.t("多栏块级页面、同步块与 6 视图结构化数据库", "Multi-column block pages, synced blocks, and 6-view databases"),
                "⌘7",
                ["notion", "workspace", "block", "pages", "database", "空间", "块页面", "多维表"]
            )
        case .openMindMapStudio:
            return (
                L10n.t("Pad · 思维导图", "Pad · Mind Map"),
                L10n.t("120Hz 原生思维导图、7 大结构、大纲与演说视图", "120Hz native mind map with 7 layouts, outline & presentation view"),
                "⌘8",
                ["pad", "xmind", "mindmap", "mind map", "canvas", "思维导图", "脑图", "画板", "画布"]
            )
        case .openDrawioStudio:
            return (
                L10n.t("Pad · 节点流图", "Pad · Node Flow"),
                L10n.t("无边框节点流图画板，支持图形绑定笔记与双击跳转", "Borderless Node Flow canvas with shape-to-note binding & double-click jump"),
                "⌘5",
                ["pad", "node flow", "nodeflow", "drawio", "draw.io", "diagram", "flowchart", "canvas", "节点流图", "流程图", "架构图", "白板", "画板"]
            )
        case .openKnowledgeGraph:
            return (
                L10n.t("Pad · 笔记拓扑", "Pad · Note Topology"),
                L10n.t("探索全库双链星系与局部笔记拓扑网络", "Explore vault-wide backlink constellations and local note topology"),
                "⌘4",
                ["pad", "topology", "note topology", "graph", "knowledge graph", "network", "links", "笔记拓扑", "图谱", "双链"]
            )
        case .openGallery:
            return (
                L10n.t("卡片画廊视图", "Gallery View"),
                L10n.t("以视觉卡片网格浏览当前文件夹笔记", "Browse notes in the current folder as a visual card grid"),
                "⌘2",
                ["gallery", "cards", "grid", "画廊", "卡片"]
            )
        case .openAttachments:
            return (
                L10n.t("全库附件中心", "Attachments Browser"),
                L10n.t("浏览图片、PDF、手绘与录音并支持 OCR 检索", "Browse images, PDFs, sketches & audio with OCR search"),
                "⌘3",
                ["attachments", "files", "media", "附件"]
            )
        case .toggleFocusMode:
            return (
                isFocusMode ? L10n.t("退出专注写作模式", "Exit Focus Mode") : L10n.t("进入专注写作模式", "Enter Focus Mode"),
                L10n.t("隐藏侧栏享受纯净纸面沉浸写作", "Hide sidebars for distraction-free writing"),
                "⌥⌘D",
                ["focus", "zen", "专注"]
            )
        case .toggleInspector:
            return (
                isInspectorVisible ? L10n.t("收起右侧详情栏", "Hide Inspector") : L10n.t("展开右侧详情栏", "Show Inspector"),
                L10n.t("查看文档大纲、字数统计、双链与历史版本", "Inspect outline, word count, backlinks & version history"),
                "⌥⌘I",
                ["inspector", "outline", "backlinks", "大纲", "详情"]
            )
        case .openShortcutCheatSheet:
            return (
                L10n.t("全局快捷键速查表", "Keyboard Shortcuts"),
                L10n.t("查看全工作台高频键盘快捷键指南", "View keyboard shortcuts across Notes, Reader & Pad"),
                "⌘/",
                ["shortcut", "keys", "help", "cheatsheet", "快捷键"]
            )
        case .openWelcomeOnboarding:
            return (
                L10n.t("欢迎向导与示例工作区", "Welcome Guide & Sample Workspace"),
                L10n.t("打开新手引导流或一键体验完整示例数据", "Reopen the interactive tour or explore sample content"),
                nil,
                ["onboarding", "welcome", "guide", "sample", "引导", "示例"]
            )
        case .zoomIn:
            return (
                L10n.t("放大界面比例", "Zoom In"),
                L10n.t("调大编辑器或画板显示缩放", "Increase editor and canvas zoom scale"),
                "⌘+",
                ["zoom", "bigger", "放大"]
            )
        case .zoomOut:
            return (
                L10n.t("缩小界面比例", "Zoom Out"),
                L10n.t("调小编辑器或画板显示缩放", "Decrease editor and canvas zoom scale"),
                "⌘-",
                ["zoom", "smaller", "缩小"]
            )
        case .resetZoom:
            return (
                L10n.t("重置默认比例 (100%)", "Reset Zoom (100%)"),
                L10n.t("恢复 100% 标准阅读比例", "Restore default 100% reading scale"),
                "⌘0",
                ["zoom", "reset", "100", "重置"]
            )
        }
    }
}

private enum OmniSearchResultPayload: Equatable, Sendable {
    case note(SearchResult, folderName: String, folderColorHex: String?)
    case attachment(Attachment)
    case idleNote(NoteRowModel)
    case folder(UUID, icon: String, colorHex: String?)
    case studyDocument(UUID, formatRaw: String, progressPercent: Int)
    case studyExcerpt(documentId: UUID, excerptId: UUID, pageIndex: Int, colorHex: String)
    case blockPage(UUID, blockId: UUID?, icon: String)
    case database(UUID, icon: String, colorHex: String)
    case workspaceItem(UUID, icon: String, colorHex: String)
    case mindMap(UUID, icon: String)
    case mindMapNode(documentId: UUID, nodeId: UUID, colorHex: String?)
    case drawioDiagram(UUID, icon: String, colorHex: String)
    case drawioNode(diagramId: UUID, pageId: String, cellId: String, noteId: UUID?, colorHex: String)
    case command(OmniQuickCommandAction)
}

private struct OmniSearchHitItem: Identifiable, Equatable, Sendable {
    let id: String
    let category: OmniSearchCategory
    let title: String
    let highlightedTitle: String
    let highlightedSnippet: String
    let locationBreadcrumb: String
    let trailingBadge: String?
    let tags: [String]
    let updatedAt: Date
    let score: Double
    let payload: OmniSearchResultPayload
    var hidesInAll = false
}

private struct OmniSearchRequest: Equatable, Sendable {
    let query: String
    let filters: Set<SearchFilter>
    let restrictToFolder: Bool
    let folderId: UUID?
    let languageCode: String
}

private struct OmniSearchFolderSnapshot: Sendable {
    let folders: [Folder]
    let foldersById: [UUID: Folder]
    let noteCountsById: [UUID: Int]

    init(_ snapshot: SidebarSnapshot) {
        folders = snapshot.folders
        foldersById = snapshot.foldersById
        noteCountsById = snapshot.folderRowsById.mapValues { $0.noteCount }
    }
}

private struct OmniSearchSources: Sendable {
    let engine: SearchEngine?
    let sidebar: OmniSearchFolderSnapshot
    let studies: [StudyDocument]
    let excerpts: [StudyExcerpt]
    let pages: [BlockPage]
    let databases: [WorkspaceDatabase]
    let items: [WorkspaceItem]
    let maps: [MindMapDocument]
    let diagrams: [DrawioDiagram]
    let bindings: [DrawioNodeBinding]
    let drawioSearchIndex: CanvasSearch.DrawioIndex
    let readableNotesById: [UUID: ReadableNoteMetadata]
    let isFocusMode: Bool
    let isInspectorVisible: Bool
}

private struct OmniSearchEvaluation: Sendable {
    let notes: [SearchResult]?
    let hits: [OmniSearchHitItem]
    let counts: [OmniSearchCategory: Int]
}

// MARK: - Spotlight / Raycast-Grade Global Omni-Search Overlay (`GlobalOmniSearchOverlay`)

/// Centered frosted-glass global search overlay integrating <5ms FTS5 + OCR `<mark>` contextual snippets,
/// cross-studio live results (Notes, Study PDFs & Excerpts, Block Pages, Multi-View Databases, MindMaps & Topics,
/// Draw.io Diagrams & Bound Nodes), collapsible filter chips, folder scope switching, and IME-safe keyboard navigation.
///
/// Performance guarantee: search evaluation is cached in `@State` (`allRankedHits`, `idleHits`, `categoryCounts`)
/// and row hover state is isolated inside `Equatable` `OmniSearchResultRowView`, ensuring 0ms SQLite/string work
/// during 120Hz mouse hover or `↑/↓` keyboard navigation.
public struct GlobalOmniSearchOverlay: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var controller: GlobalOmniSearchController
    @ObservedObject private var l10n = AexusLocalization.shared
    private let externalPresentedBinding: Binding<Bool>?
    private let onDismissCallback: (() -> Void)?

    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var categoryPillNamespace
    @Namespace private var scopePillNamespace

    @FocusState private var isQueryFieldFocused: Bool
    @State private var queryText: String = ""
    @State private var isFiltersExpanded: Bool = false
    @State private var selectedIndex: Int = 0
    @State private var currentSearchRequest: OmniSearchRequest?
    @State private var queryTask: Task<Void, Never>?
    @State private var isQueryPending = false
    @State private var pendingActivationInNewWindow: Bool?

    // Cached search state (never recomputed on hover or arrow-key selection changes)
    @State private var studyExcerptLoadTask: Task<[StudyExcerpt], Never>?
    @State private var searchSessionID = UUID()
    @State private var allRankedHits: [OmniSearchHitItem] = []
    @State private var idleHits: [OmniSearchHitItem] = []
    @State private var categoryCounts: [OmniSearchCategory: Int] = [:]
    @StateObject private var keyboardBridge = OmniSearchKeyboardBridge()

    public init(
        appState: AppState,
        controller: GlobalOmniSearchController? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._controller = ObservedObject(wrappedValue: controller ?? .shared)
        self.externalPresentedBinding = nil
        self.onDismissCallback = onDismiss
    }

    public init(
        appState: AppState,
        isPresented: Binding<Bool>
    ) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._controller = ObservedObject(wrappedValue: GlobalOmniSearchController.shared)
        self.externalPresentedBinding = isPresented
        self.onDismissCallback = nil
    }

    private var activeFolder: Folder? {
        if case .folder(let folderId) = sidebarStore.selectedDestination {
            return sidebarStore.snapshot.foldersById[folderId]
        }
        return nil
    }

    private var trimmedQuery: String {
        queryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isCommandPrefixMode: Bool {
        trimmedQuery.hasPrefix(">")
    }

    private var effectiveCategory: OmniSearchCategory {
        isCommandPrefixMode ? .commands : controller.activeCategory
    }

    private var commandSearchQuery: String {
        guard isCommandPrefixMode else { return trimmedQuery }
        return String(trimmedQuery.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isActivelySearching: Bool {
        !trimmedQuery.isEmpty || !sidebarStore.activeSearchFilters.isEmpty
    }

    private var displayedItems: [OmniSearchHitItem] {
        let base = isActivelySearching ? allRankedHits : idleHits
        if effectiveCategory == .all {
            return Array(base.lazy.filter { !$0.hidesInAll }.prefix(isActivelySearching ? Self.visibleResultLimit : 12))
        }
        return Array(base.lazy.filter { $0.category == effectiveCategory }.prefix(Self.visibleResultLimit))
    }

    private nonisolated static let visibleResultLimit = 60

    private static var filterChipSpecs: [(filter: SearchFilter, label: String, icon: String)] {
        [
            (.checklists, L10n.t("待办清单", "Checklists"), "checklist"),
            (.math, L10n.t("数学公式", "Math"), "function"),
            (.tables, L10n.t("表格", "Tables"), "tablecells"),
            (.attachments, L10n.t("附件", "Attachments"), "paperclip"),
            (.drawings, L10n.t("手绘草图", "Sketches"), "scribble.variable"),
            (.links, L10n.t("双链引用", "Links"), "link"),
            (.pinned, L10n.t("已置顶", "Pinned"), "pin.fill"),
            (.locked, L10n.t("已加锁", "Locked"), "lock.fill")
        ]
    }

    // MARK: - Body

    public var body: some View {
        let _ = l10n.language
        let items = displayedItems
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let accentHex = sidebarStore.snapshot.accentHex
        let safeSelectedIdx = clampedSelectionIndex(count: items.count)
        let zoom = min(1.12, max(0.95, sidebarStore.uiZoomScale))
        let showingFilterStrip = !isCommandPrefixMode
            && effectiveCategory != .commands
            && (isFiltersExpanded || !sidebarStore.activeSearchFilters.isEmpty)

        GeometryReader { geo in
            let availableHeight = max(360, geo.size.height)
            let horizontalMargin: CGFloat = geo.size.width < 680 ? 24 : 40
            let panelWidth = min(round(696 * zoom), max(340, geo.size.width - horizontalMargin))
            let topOffset = max(18, min(52, round(availableHeight * 0.072)))
            let chromeAllowance: CGFloat = showingFilterStrip ? 246 : 202
            let listMaxHeight = max(180, min(430, availableHeight - topOffset - chromeAllowance))

            ZStack(alignment: .top) {
                // Soft ambient scrim (click outside to close)
                Color.black.opacity(colorScheme == .dark ? 0.38 : 0.17)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dismissOverlay()
                    }

                // Centered Floating Frosted-Glass Spotlight Panel
                VStack(spacing: 0) {
                    topInputBar(accentColor: accentColor, accessibleAccent: accessibleAccent, zoom: zoom)

                    HairlineDivider(axis: .horizontal)

                    categoryAndScopeStrip(
                        counts: categoryCounts,
                        accentColor: accentColor,
                        accessibleAccent: accessibleAccent
                    )

                    if showingFilterStrip {
                        HairlineDivider(axis: .horizontal)
                        collapsibleFilterChipsBar(accentColor: accentColor, accessibleAccent: accessibleAccent)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    HairlineDivider(axis: .horizontal)

                    if !isActivelySearching {
                        idleQuickAccessBody(
                            items: items,
                            selectedIdx: safeSelectedIdx,
                            maxListHeight: listMaxHeight,
                            accentColor: accentColor,
                            accessibleAccent: accessibleAccent,
                            accentHex: accentHex
                        )
                    } else if isQueryPending {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, minHeight: 112)
                            .accessibilityLabel(L10n.t("正在搜索", "Searching"))
                    } else if items.isEmpty {
                        emptySearchResultsState(
                            accentColor: accentColor,
                            accessibleAccent: accessibleAccent,
                            accentForeground: sidebarStore.accentForegroundColor
                        )
                    } else {
                        activeResultsList(
                            items: items,
                            selectedIdx: safeSelectedIdx,
                            maxListHeight: listMaxHeight,
                            accentColor: accentColor,
                            accessibleAccent: accessibleAccent,
                            accentHex: accentHex
                        )
                    }

                    HairlineDivider(axis: .horizontal)

                    keyboardFooterBar(
                        resultCount: items.count,
                        isSearching: isActivelySearching,
                        canDetachNote: !items.isEmpty && extractNoteId(from: items[safeSelectedIdx].payload) != nil
                    )
                }
                .frame(width: panelWidth)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.xl, style: .continuous)
                            .fill(.regularMaterial)
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.xl, style: .continuous)
                            .fill(AexusTokens.elevatedCard.opacity(colorScheme == .dark ? 0.88 : 0.94))
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.xl, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xl, style: .continuous)
                        .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.95)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.16), radius: 24, x: 0, y: 12)
                .padding(.top, topOffset)
                .padding(.horizontal, horizontalMargin / 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onAppear {
            appState.beginGlobalSearchQuery()
            bootstrapSearchState()
            installOverlayKeyboardMonitor()
        }
        .onDisappear {
            cancelPendingSearch()
            cancelStudyExcerptLoad()
            removeOverlayKeyboardMonitor()
            appState.endGlobalSearchQuery()
        }
        .onChange(of: controller.focusToken) { _, _ in
            if let seed = controller.initialSeedQuery {
                queryText = seed
                sidebarStore.searchQuery = seed
                controller.initialSeedQuery = nil
            } else if queryText != sidebarStore.searchQuery {
                queryText = sidebarStore.searchQuery
            }
            refreshSearchHits()
            DispatchQueue.main.async {
                isQueryFieldFocused = true
            }
        }
        .onChange(of: queryText) { _, newVal in
            selectedIndex = 0
            if sidebarStore.searchQuery != newVal {
                sidebarStore.searchQuery = newVal
            }
            refreshSearchHits()
        }
        .onChange(of: sidebarStore.activeSearchFilters) { _, _ in
            selectedIndex = 0
            refreshSearchHits()
        }
        .onChange(of: sidebarStore.searchInCurrentFolderOnly) { _, _ in
            selectedIndex = 0
            refreshSearchHits()
        }
        .onChange(of: sidebarStore.selectedDestination) { _, _ in
            if sidebarStore.searchInCurrentFolderOnly { refreshSearchHits() }
        }
        .onChange(of: controller.activeCategory) { _, _ in
            selectedIndex = 0
        }
        .onChange(of: l10n.language) { _, _ in
            idleHits = buildIdleDiscoveryItems()
            currentSearchRequest = nil
            refreshSearchHits()
        }
        .onChange(of: l10n.isEnglish) { _, _ in
            idleHits = buildIdleDiscoveryItems()
            currentSearchRequest = nil
            refreshSearchHits()
        }
    }

    // MARK: - 1. Top Search Input Header

    private func topInputBar(accentColor: Color, accessibleAccent: Color, zoom: CGFloat) -> some View {
        HStack(spacing: 11) {
            Image(systemName: isCommandPrefixMode ? "command" : "magnifyingglass")
                .font(.system(size: 17.5 * zoom, weight: .semibold))
                .foregroundStyle(isActivelySearching ? accessibleAccent : AexusTokens.secondaryInk)
                .animation(AexusMotion.microHover, value: isActivelySearching)

            TextField(L10n.t("搜索笔记、OCR、阅读器、多维表、Pad 画板，或输入 > 执行命令…", "Search notes, OCR, Reader, Workspace, Pad, or type > for commands…"), text: $queryText)
                .textFieldStyle(.plain)
                .font(.system(size: 16 * zoom, weight: .regular))
                .foregroundStyle(AexusTokens.primaryInk)
                .focused($isQueryFieldFocused)
                .onSubmit {
                    activateHighlightedItem(openInNewWindow: false)
                }

            if !queryText.isEmpty {
                OmniIconActionButton(
                    systemImage: "xmark.circle.fill",
                    tooltip: L10n.t("清空搜索关键词", "Clear search query")
                ) {
                    withAnimation(AexusMotion.snappySpring) {
                        queryText = ""
                        sidebarStore.searchQuery = ""
                    }
                }
            }

            if !isCommandPrefixMode && effectiveCategory != .commands {
                OmniFilterTogglePill(
                    isExpanded: isFiltersExpanded,
                    activeFilterCount: sidebarStore.activeSearchFilters.count,
                    accentColor: accentColor,
                    accessibleAccent: accessibleAccent
                ) {
                    withAnimation(AexusMotion.snappySpring) {
                        isFiltersExpanded.toggle()
                    }
                }
            }

            Button {
                dismissOverlay()
            } label: {
                AexusKbdBadge("Esc", fontSize: 10.5)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 5))
            .aexusPointingHand()
            .help(L10n.t("关闭全局搜索 (Esc)", "Close Global Search (Esc)"))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: - 2. Category Sliding Tabs & Folder Scope Switcher

    private func categoryAndScopeStrip(
        counts: [OmniSearchCategory: Int],
        accentColor: Color,
        accessibleAccent: Color
    ) -> some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(Array(OmniSearchCategory.allCases.enumerated()), id: \.element.id) { idx, category in
                        let isSelected = (effectiveCategory == category)
                        let count = counts[category] ?? 0
                        OmniCategoryTabButton(
                            category: category,
                            shortcutIndex: idx + 1,
                            count: isActivelySearching ? count : nil,
                            isSelected: isSelected,
                            accentColor: accentColor,
                            accessibleAccent: accessibleAccent,
                            namespace: categoryPillNamespace
                        ) {
                            selectCategory(category)
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            if !isCommandPrefixMode,
               let folder = activeFolder,
               (effectiveCategory == .all || effectiveCategory == .notes || effectiveCategory == .attachments) {
                HStack(spacing: 2) {
                    OmniScopeSegmentPill(
                        title: L10n.t("全空间", "All Spaces"),
                        dotColor: nil,
                        isSelected: !sidebarStore.searchInCurrentFolderOnly,
                        namespace: scopePillNamespace
                    ) {
                        withAnimation(AexusMotion.snappySpring) {
                            sidebarStore.searchInCurrentFolderOnly = false
                        }
                    }

                    OmniScopeSegmentPill(
                        title: folder.name,
                        dotColor: Color.fromHex(folder.colorHex) ?? accentColor,
                        isSelected: sidebarStore.searchInCurrentFolderOnly,
                        namespace: scopePillNamespace
                    ) {
                        withAnimation(AexusMotion.snappySpring) {
                            sidebarStore.searchInCurrentFolderOnly = true
                        }
                    }
                }
                .padding(2.5)
                .background(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                        .fill(AexusTokens.subtleControlFill)
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AexusTokens.sidebarSurface.opacity(0.45))
    }

    // MARK: - 3. Collapsible Filter Chips Bar

    private func collapsibleFilterChipsBar(accentColor: Color, accessibleAccent: Color) -> some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.filterChipSpecs, id: \.filter) { spec in
                        let isActive = sidebarStore.activeSearchFilters.contains(spec.filter)
                        OmniSearchFilterChip(
                            label: spec.label,
                            icon: spec.icon,
                            isActive: isActive,
                            accentColor: accentColor,
                            accessibleAccent: accessibleAccent
                        ) {
                            withAnimation(AexusMotion.snappySpring) {
                                appState.toggleSearchFilter(spec.filter)
                            }
                        }
                    }
                }
            }

            if !sidebarStore.activeSearchFilters.isEmpty {
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        sidebarStore.activeSearchFilters.removeAll()
                    }
                } label: {
                    Text(L10n.t("重置", "Reset"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(sidebarStore.accessibleAccentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
                .aexusPointingHand()
                .help(L10n.t("清除所有已启用筛选胶囊", "Clear all active filter chips"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(AexusTokens.sidebarSurface.opacity(0.32))
    }

    // MARK: - 4. Idle Discovery Body (Popular Tags + Cross-Studio Recent Access)

    private func idleQuickAccessBody(
        items: [OmniSearchHitItem],
        selectedIdx: Int,
        maxListHeight: CGFloat,
        accentColor: Color,
        accessibleAccent: Color,
        accentHex: String
    ) -> some View {
        let popularTags = Array(sidebarStore.snapshot.tagCounts.prefix(8))

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !popularTags.isEmpty && (effectiveCategory == .all || effectiveCategory == .notes) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(L10n.t("高频标签速筛", "POPULAR TAGS"))
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(AexusTokens.tertiaryInk)
                                .padding(.horizontal, 6)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(popularTags) { entry in
                                        OmniTagQuickPill(
                                            tag: entry.tag,
                                            count: entry.count,
                                            accentColor: accentColor
                                        ) {
                                            withAnimation(AexusMotion.snappySpring) {
                                                queryText = "#\(entry.tag)"
                                                sidebarStore.searchQuery = "#\(entry.tag)"
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 4)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(effectiveCategory == .commands ? L10n.t("工作台快捷命令", "QUICK COMMANDS") : L10n.t("置顶与跨工作台最近访问", "PINNED & RECENT"))
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(AexusTokens.tertiaryInk)
                            Spacer()
                            Text(effectiveCategory == .commands ? L10n.t("输入 > 或关键词快速执行动作", "Type > or keywords to run commands") : L10n.t("支持正文 · OCR · 文件夹 · 输入 > 执行命令", "Notes · OCR · Folders · Type > for commands"))
                                .font(.system(size: 11))
                                .foregroundStyle(AexusTokens.tertiaryInk)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 2)

                        if items.isEmpty {
                            Text(L10n.t("暂无最近内容，输入任意关键词即可开始全局检索", "No recent items yet. Type any keyword to search everything."))
                                .font(.system(size: 13))
                                .foregroundStyle(AexusTokens.secondaryInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 18)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                    OmniSearchResultRowView(
                                        item: item,
                                        isSelected: idx == selectedIdx,
                                        accentColor: accentColor,
                                        accessibleAccent: accessibleAccent,
                                        accentHex: accentHex
                                    ) {
                                        selectedIndex = idx
                                        activateItem(item, openInNewWindow: false)
                                    }
                                    .equatable()
                                    .id(item.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            .frame(maxHeight: maxListHeight)
            .onChange(of: selectedIndex) { _, newIdx in
                let safe = clampedSelectionIndex(count: items.count, explicit: newIdx)
                if safe < items.count {
                    withAnimation(AexusMotion.microHover) {
                        proxy.scrollTo(items[safe].id, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - 5. Active Ranked Results Stream

    private func activeResultsList(
        items: [OmniSearchHitItem],
        selectedIdx: Int,
        maxListHeight: CGFloat,
        accentColor: Color,
        accessibleAccent: Color,
        accentHex: String
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        OmniSearchResultRowView(
                            item: item,
                            isSelected: idx == selectedIdx,
                            accentColor: accentColor,
                            accessibleAccent: accessibleAccent,
                            accentHex: accentHex
                        ) {
                            selectedIndex = idx
                            activateItem(item, openInNewWindow: false)
                        }
                        .equatable()
                        .id(item.id)
                        .contextMenu {
                            Button {
                                activateItem(item, openInNewWindow: false)
                            } label: {
                                Label(L10n.t("打开并定位", "Open & Reveal"), systemImage: "arrow.up.right.square")
                            }

                            if let noteId = extractNoteId(from: item.payload) {
                                Button {
                                    dismissOverlay()
                                    openWindow(id: "detached-note", value: noteId)
                                } label: {
                                    Label(L10n.t("在独立窗口中打开", "Open in Detached Window"), systemImage: "macwindow.badge.plus")
                                }

                                Divider()

                                Button {
                                    appState.copyDeepLink(for: noteId)
                                } label: {
                                    Label(L10n.t("复制笔记深层链接", "Copy Deep Link"), systemImage: "link")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            .frame(maxHeight: maxListHeight)
            .onChange(of: selectedIndex) { _, newIdx in
                let safe = clampedSelectionIndex(count: items.count, explicit: newIdx)
                if safe < items.count {
                    withAnimation(AexusMotion.microHover) {
                        proxy.scrollTo(items[safe].id, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - 6. Zero-Match Empty State

    private func emptySearchResultsState(
        accentColor: Color,
        accessibleAccent: Color,
        accentForeground: Color
    ) -> some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.12))
                    .frame(width: 54, height: 54)
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accessibleAccent)
            }

            Text(
                trimmedQuery.isEmpty
                    ? L10n.t("没有符合当前筛选条件的内容", "No items match the active filters")
                    : L10n.t("未找到与“\(trimmedQuery)”匹配的结果", "No results for “\(trimmedQuery)”")
            )
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AexusTokens.primaryInk)

            Text(L10n.t("试试更换关键词、切换上方空间分类，或直接以该关键词新建一篇笔记。", "Try another keyword, switch categories above, or create a new note with this title."))
                .font(.system(size: 12.5))
                .foregroundStyle(AexusTokens.secondaryInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 10) {
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        queryText = ""
                        appState.clearSearch()
                        controller.activeCategory = .all
                    }
                } label: {
                    Text(L10n.t("清空搜索与筛选", "Clear Search & Filters"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(AexusTokens.subtleControlFill)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(AexusTokens.hairline, lineWidth: 0.8)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 14))
                .aexusPointingHand()

                if !trimmedQuery.isEmpty {
                    Button {
                        let newTitle = trimmedQuery
                        dismissOverlay()
                        _ = appState.createNewNote(initialTitle: newTitle)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 12, weight: .semibold))
                            Text(L10n.t("新建笔记“\(String(trimmedQuery.prefix(18)))”", "New Note “\(String(trimmedQuery.prefix(18)))”"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(accentForeground)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(accentColor)
                        )
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 14))
                    .aexusPointingHand()
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 42)
    }

    // MARK: - 7. Bottom Keyboard Ergonomics Footer

    private func keyboardFooterBar(resultCount: Int, isSearching: Bool, canDetachNote: Bool) -> some View {
        let summary = isCommandPrefixMode
            ? L10n.t("\(resultCount) 项命令 · > 命令模式", "\(resultCount) \(resultCount == 1 ? "command" : "commands") · > Command Mode")
            : (isSearching
                ? L10n.t("\(resultCount) 项匹配 · FTS5 + OCR + 模糊匹配", "\(resultCount) \(resultCount == 1 ? "match" : "matches") · FTS5 + OCR + Fuzzy")
                : L10n.t("输入 > 执行命令 · 跨工作台快速访问", "Type > for commands · Quick jump across workspace"))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                footerHint(keys: "↑↓", label: L10n.t("选择", "Select"))
                footerHint(keys: "↵", label: L10n.t("跳转", "Open"))
                footerHint(keys: "Tab", label: L10n.t("切换分类", "Category"))
                if canDetachNote {
                    footerHint(keys: "⌘↵", label: L10n.t("独立窗口", "New Window"))
                }

                Spacer(minLength: 8)

                Text(summary)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AexusTokens.tertiaryInk)
                    .monospacedDigit()
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                footerHint(keys: "↑↓", label: L10n.t("选择", "Select"))
                footerHint(keys: "↵", label: L10n.t("执行", "Run"))
                footerHint(keys: ">", label: L10n.t("命令", "Commands"))

                Spacer(minLength: 6)

                Text(L10n.t("\(resultCount) 项", "\(resultCount) \(resultCount == 1 ? "item" : "items")"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AexusTokens.tertiaryInk)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8.5)
        .background(AexusTokens.sidebarSurface.opacity(0.62))
    }

    private func footerHint(keys: String, label: String) -> some View {
        HStack(spacing: 4.5) {
            AexusKbdBadge(keys, fontSize: 10)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(AexusTokens.secondaryInk)
        }
    }

    // MARK: - Background Search Evaluation

    private func bootstrapSearchState() {
        cancelPendingSearch()
        appState.studyStore.bootstrapIfNeeded()
        appState.blockWorkspaceStore.bootstrapIfNeeded()
        appState.mindMapStore.bootstrapIfNeeded()
        appState.drawioStore.bootstrapIfNeeded()

        if let seed = controller.initialSeedQuery {
            queryText = seed
            sidebarStore.searchQuery = seed
            controller.initialSeedQuery = nil
        } else {
            queryText = sidebarStore.searchQuery
        }

        beginStudyExcerptLoad()
        idleHits = buildIdleDiscoveryItems()
        refreshSearchHits()
        selectedIndex = 0
        DispatchQueue.main.async {
            isQueryFieldFocused = true
        }
    }

    private func beginStudyExcerptLoad() {
        cancelStudyExcerptLoad()
        let repository = appState.studyStore.repository
        let fallback = appState.studyStore.excerpts
        studyExcerptLoadTask = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return fallback }
            return (try? repository?.fetchAllExcerpts()) ?? fallback
        }
    }

    private func cancelStudyExcerptLoad() {
        studyExcerptLoadTask?.cancel()
        studyExcerptLoadTask = nil
        searchSessionID = UUID()
    }

    private var overlayIsPresented: Bool {
        externalPresentedBinding?.wrappedValue ?? (controller.isPresented || sidebarStore.isGlobalSearchPresented)
    }

    private func cancelPendingSearch() {
        queryTask?.cancel()
        queryTask = nil
        currentSearchRequest = nil
        isQueryPending = false
        pendingActivationInNewWindow = nil
    }

    private func refreshSearchHits() {
        guard isActivelySearching else {
            cancelPendingSearch()
            allRankedHits = []
            categoryCounts = [:]
            if idleHits.isEmpty { idleHits = buildIdleDiscoveryItems() }
            return
        }
        let request = OmniSearchRequest(
            query: trimmedQuery,
            filters: sidebarStore.activeSearchFilters,
            restrictToFolder: sidebarStore.searchInCurrentFolderOnly,
            folderId: sidebarStore.searchInCurrentFolderOnly ? activeFolder?.id : nil,
            languageCode: l10n.effectiveLanguageCode
        )
        guard currentSearchRequest != request else { return }
        queryTask?.cancel()
        currentSearchRequest = request
        pendingActivationInNewWindow = nil
        allRankedHits = []
        categoryCounts = [:]
        isQueryPending = true
        let sessionID = searchSessionID
        let excerptLoadTask = studyExcerptLoadTask
        queryTask = Task {
            if !request.query.hasPrefix(">") {
                do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            }
            guard !Task.isCancelled, overlayIsPresented, currentSearchRequest == request, searchSessionID == sessionID else { return }
            let worker: Task<OmniSearchEvaluation?, Never>
            if request.query.hasPrefix(">") {
                let commandQuery = request.query
                let isFocusMode = appState.isFocusMode
                let isInspectorVisible = appState.isInspectorVisible
                worker = Task.detached(priority: .userInitiated) {
                    Self.evaluateCommands(
                        commandQuery,
                        isFocusMode: isFocusMode,
                        isInspectorVisible: isInspectorVisible
                    )
                }
            } else {
                let excerpts: [StudyExcerpt]
                if let excerptLoadTask {
                    excerpts = await excerptLoadTask.value
                } else {
                    excerpts = []
                }
                guard !Task.isCancelled, overlayIsPresented, currentSearchRequest == request, searchSessionID == sessionID else { return }
                let sources = OmniSearchSources(
                    engine: appState.searchEngine, sidebar: OmniSearchFolderSnapshot(sidebarStore.snapshot),
                    studies: appState.studyStore.documents, excerpts: excerpts, pages: appState.blockWorkspaceStore.pages,
                    databases: appState.workspaceStore.databases, items: appState.workspaceStore.allItems,
                    maps: appState.mindMapStore.documents, diagrams: appState.drawioStore.diagrams, bindings: appState.drawioStore.allBindings,
                    drawioSearchIndex: appState.drawioStore.canvasSearchIndex,
                    readableNotesById: snapshotReadableLinkedNotes(),
                    isFocusMode: appState.isFocusMode, isInspectorVisible: appState.isInspectorVisible
                )
                worker = Task.detached(priority: .userInitiated) { Self.evaluate(request, sources: sources) }
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, overlayIsPresented, currentSearchRequest == request, searchSessionID == sessionID, let result else { return }
            allRankedHits = result.hits
            categoryCounts = result.counts
            isQueryPending = false
            if let notes = result.notes {
                appState.receiveGlobalSearchNotes(notes, query: request.query, filters: request.filters, folderId: request.folderId)
            }
            if let inNewWindow = pendingActivationInNewWindow {
                pendingActivationInNewWindow = nil
                activateHighlightedItem(openInNewWindow: inNewWindow)
            }
        }
    }

    @MainActor
    private func snapshotReadableLinkedNotes() -> [UUID: ReadableNoteMetadata] {
        let summaries = appState.noteSummariesById
        var notes: [UUID: ReadableNoteMetadata] = [:]
        notes.reserveCapacity(summaries.count)
        for id in summaries.keys {
            if let note = appState.readableNoteMetadata(for: id), !note.isDeleted {
                notes[id] = note
            }
        }
        return notes
    }

    private nonisolated static func evaluateCommands(
        _ query: String,
        isFocusMode: Bool,
        isInspectorVisible: Bool
    ) -> OmniSearchEvaluation? {
        guard !Task.isCancelled else { return nil }
        let cmdQ = String(query.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        let cmdTerms = cmdQ.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !$0.isEmpty }

        var commandHits: [OmniSearchHitItem] = []
        for action in OmniQuickCommandAction.allCases {
            guard !Task.isCancelled else { return nil }
            let meta = action.metadata(
                isFocusMode: isFocusMode,
                isInspectorVisible: isInspectorVisible
            )
            if let fuzzy = QuickSwitcherMatcher.score(
                query: cmdQ,
                title: meta.title,
                subtitle: meta.subtitle,
                keywords: meta.keywords
            ) {
                commandHits.append(
                    OmniSearchHitItem(
                        id: "cmd-\(action.rawValue)",
                        category: .commands,
                        title: meta.title,
                        highlightedTitle: Self.highlightTerms(in: meta.title, terms: cmdTerms),
                        highlightedSnippet: Self.highlightTerms(in: meta.subtitle, terms: cmdTerms),
                        locationBreadcrumb: L10n.t("工作台命令", "Command"),
                        trailingBadge: meta.shortcut,
                        tags: [],
                        updatedAt: .distantPast,
                        score: Double(fuzzy) + 50.0,
                        payload: .command(action)
                    )
                )
            }
        }
        guard !Task.isCancelled else { return nil }
        commandHits.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score > rhs.score
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        return OmniSearchEvaluation(notes: nil, hits: commandHits,
                                    counts: [.all: commandHits.count, .commands: commandHits.count])
    }

    private nonisolated static func evaluate(_ request: OmniSearchRequest, sources: OmniSearchSources) -> OmniSearchEvaluation? {
        guard !Task.isCancelled else { return nil }
        let q = request.query
        if q.hasPrefix(">") {
            return evaluateCommands(
                q,
                isFocusMode: sources.isFocusMode,
                isInspectorVisible: sources.isInspectorVisible
            )
        }

        let queryTerms = q.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !$0.isEmpty }
        let cleanHighlightTerms = queryTerms
            .map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            .filter { !$0.isEmpty }

        let filters = request.filters
        let hasNoteOnlyFilter = filters.contains { filter in
            if case .tag = filter { return false }
            return true
        }
        let requiredTagFilters: [String] = filters.compactMap { filter in
            if case .tag(let raw) = filter {
                return raw.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased()
            }
            return nil
        }

        var hits: [OmniSearchHitItem] = []
        hits.reserveCapacity(64)

        guard !Task.isCancelled else { return nil }
        let noteResults = (try? sources.engine?.search(
            query: q, filters: filters, folderId: request.folderId
        )) ?? []
        guard !Task.isCancelled else { return nil }
        let attachmentResults = (try? sources.engine?.searchAttachments(
            query: q, filters: filters, folderId: request.folderId
        )) ?? []
        guard !Task.isCancelled else { return nil }
        let attachmentOnlyNotes = (try? sources.engine?.attachmentOnlyNoteIds(
            query: q, notes: noteResults, attachments: attachmentResults
        )) ?? []
        guard !Task.isCancelled else { return nil }
        let foldersById = sources.sidebar.foldersById
        for res in noteResults.prefix(42) {
            guard !Task.isCancelled else { return nil }
            let folder = foldersById[res.note.folderId]
            let folderName = folder?.name ?? L10n.t("笔记", "Notes")
            let titleText = res.note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? L10n.t("无标题笔记", "Untitled Note")
                : res.note.title
            hits.append(
                OmniSearchHitItem(
                    id: "note-\(res.note.id.uuidString)",
                    category: .notes,
                    title: titleText,
                    highlightedTitle: res.note.isLocked ? titleText : Self.highlightTerms(in: titleText, terms: cleanHighlightTerms),
                    highlightedSnippet: res.note.isLocked
                        ? L10n.t("已加锁保护笔记", "Locked Note")
                        : (res.highlightedSnippet.isEmpty ? res.note.snippet : res.highlightedSnippet),
                    locationBreadcrumb: L10n.t("笔记 · \(folderName)", "Notes · \(folderName)"),
                    trailingBadge: OmniSearchDateFormatter.relative(res.note.updatedAt),
                    tags: res.note.isLocked ? [] : Array(res.note.tags.prefix(3)),
                    updatedAt: res.note.updatedAt,
                    score: res.score + 12.0,
                    payload: .note(res, folderName: folderName, folderColorHex: folder?.colorHex),
                    hidesInAll: attachmentOnlyNotes.contains(res.id)
                )
            )
        }
        for result in attachmentResults {
            guard !Task.isCancelled else { return nil }
            let file = result.attachment
            let sourceTitle = result.noteTitle.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : result.noteTitle
            hits.append(OmniSearchHitItem(
                id: "attachment-\(file.id.uuidString)",
                category: .attachments,
                title: file.filename,
                highlightedTitle: Self.highlightTerms(in: file.filename, terms: [q]),
                highlightedSnippet: result.highlightedSnippet,
                locationBreadcrumb: L10n.t("附件 · \(sourceTitle)", "Attachment · \(sourceTitle)"),
                trailingBadge: nil,
                tags: [],
                updatedAt: file.createdAt,
                score: 12.0,
                payload: .attachment(file)
            ))
        }

        // Cross-studio entities participate whenever no note-exclusive structural filter is active
        var workspaceMatchesOutsideDisplay = 0
        if !hasNoteOnlyFilter && !request.restrictToFolder {
            // 1B. Folders (from Explorer tree)
            if requiredTagFilters.isEmpty && !q.isEmpty {
                for folder in sources.sidebar.folders {
                    guard !Task.isCancelled else { return nil }
                    let count = sources.sidebar.noteCountsById[folder.id] ?? 0
                    let folderSubtitle = L10n.t(
                        "文件夹 · \(count) 篇笔记",
                        "Folder · \(count) \(count == 1 ? "note" : "notes")"
                    )
                    if let folderScore = QuickSwitcherMatcher.score(
                        query: q,
                        title: folder.name,
                        subtitle: folderSubtitle,
                        keywords: ["folder", "directory", "文件夹"]
                    ) {
                        hits.append(
                            OmniSearchHitItem(
                                id: "folder-\(folder.id.uuidString)",
                                category: .notes,
                                title: folder.name,
                                highlightedTitle: Self.highlightTerms(in: folder.name, terms: cleanHighlightTerms),
                                highlightedSnippet: folderSubtitle,
                                locationBreadcrumb: L10n.t("笔记 · 文件夹", "Notes · Folder"),
                                trailingBadge: L10n.t("文件夹", "Folder"),
                                tags: [],
                                updatedAt: folder.createdAt,
                                score: Double(folderScore) * 0.02 + 8.5,
                                payload: .folder(folder.id, icon: folder.icon, colorHex: folder.colorHex)
                            )
                        )
                    }
                }
            }

            // 2A. Study Documents (Super Reader)
            let studyDocsById = Dictionary(uniqueKeysWithValues: sources.studies.map { ($0.id, $0) })
            for doc in sources.studies {
                guard !Task.isCancelled else { return nil }
                let docTags = doc.metadata.tags
                guard Self.matchesTags(entityTags: docTags, requiredLowerTags: requiredTagFilters) else { continue }
                let haystack = "\(doc.title) \(doc.format.rawValue) \(docTags.joined(separator: " "))"
                if let textScore = Self.matchScore(queryTerms: queryTerms, primary: doc.title, secondary: haystack) {
                    let pct = Int((doc.clampedProgress * 100.0).rounded())
                    hits.append(
                        OmniSearchHitItem(
                            id: "study-doc-\(doc.id.uuidString)",
                            category: .study,
                            title: doc.title,
                            highlightedTitle: Self.highlightTerms(in: doc.title, terms: cleanHighlightTerms),
                            highlightedSnippet: Self.highlightTerms(
                                in: L10n.t(
                                    "阅读进度 P.\(doc.currentPage + 1)/\(max(1, doc.pageCount)) (\(pct)%) · \(doc.format.rawValue.uppercased()) 文档",
                                    "Progress P.\(doc.currentPage + 1)/\(max(1, doc.pageCount)) (\(pct)%) · \(doc.format.rawValue.uppercased())"
                                ),
                                terms: cleanHighlightTerms
                            ),
                            locationBreadcrumb: L10n.t("超级阅读器 · 书架", "Super Reader · Library"),
                            trailingBadge: doc.format.rawValue.uppercased(),
                            tags: Array(docTags.prefix(3)),
                            updatedAt: doc.updatedAt,
                            score: textScore + 11.0,
                            payload: .studyDocument(doc.id, formatRaw: doc.format.rawValue, progressPercent: pct)
                        )
                    )
                }
            }

            // 2B. Study Excerpts (across all documents)
            if !queryTerms.isEmpty || !requiredTagFilters.isEmpty {
                for excerpt in sources.excerpts {
                    guard !Task.isCancelled else { return nil }
                    guard Self.matchesTags(entityTags: excerpt.tags, requiredLowerTags: requiredTagFilters) else { continue }
                    let docTitle = studyDocsById[excerpt.documentId]?.title ?? L10n.t("阅读文档", "Reader Document")
                    let rawTitle = excerpt.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? String(excerpt.quoteText.prefix(48))
                        : excerpt.cardTitle
                    let primaryTitle = rawTitle.isEmpty ? L10n.t("阅读摘录卡片", "Reader Excerpt") : rawTitle
                    let bodyText = [excerpt.quoteText, excerpt.commentText].filter { !$0.isEmpty }.joined(separator: " — ")
                    if let textScore = Self.matchScore(queryTerms: queryTerms, primary: primaryTitle, secondary: bodyText) {
                        hits.append(
                            OmniSearchHitItem(
                                id: "study-exc-\(excerpt.id.uuidString)",
                                category: .study,
                                title: primaryTitle,
                                highlightedTitle: Self.highlightTerms(in: primaryTitle, terms: cleanHighlightTerms),
                                highlightedSnippet: Self.contextualHighlightedSnippet(in: bodyText, terms: cleanHighlightTerms),
                                locationBreadcrumb: L10n.t("摘录卡片 · \(docTitle)", "Excerpt · \(docTitle)"),
                                trailingBadge: "P.\(excerpt.pageIndex + 1)",
                                tags: Array(excerpt.tags.prefix(3)),
                                updatedAt: excerpt.updatedAt,
                                score: textScore + 9.5,
                                payload: .studyExcerpt(
                                    documentId: excerpt.documentId,
                                    excerptId: excerpt.id,
                                    pageIndex: excerpt.pageIndex,
                                    colorHex: excerpt.colorHex
                                )
                            )
                        )
                    }
                }
            }

            // 3A. Notion Block Pages
            if requiredTagFilters.isEmpty {
                let pageTitles = Dictionary(uniqueKeysWithValues: sources.pages.map { ($0.id, $0.displayTitle) })
                for page in sources.pages where !page.isDeleted && !page.isTemplate && !page.isSyncedSource {
                    guard !Task.isCancelled else { return nil }
                    var matches = page.searchMatches(terms: cleanHighlightTerms, limit: visibleResultLimit).map {
                        (blockId: $0.blockId, snippet: $0.snippet, location: $0.location)
                    }
                    let titleScore = Self.matchScore(queryTerms: queryTerms, primary: page.displayTitle, secondary: "")
                    let parentTitle = page.parentPageId.flatMap { pageTitles[$0] }
                        ?? page.folderId.flatMap { foldersById[$0]?.name }
                    if matches.isEmpty, titleScore != nil {
                        matches.append((nil, page.snippet, nil))
                    }
                    for match in matches {
                        let blockId = match.blockId
                        let context = [parentTitle, match.location].compactMap { $0 }.joined(separator: " · ")
                        hits.append(
                            OmniSearchHitItem(
                                id: "block-page-\(page.id.uuidString)-\(blockId?.uuidString ?? "page")",
                                category: .workspace,
                                title: page.displayTitle,
                                highlightedTitle: Self.highlightTerms(in: page.displayTitle, terms: cleanHighlightTerms),
                                highlightedSnippet: Self.highlightTerms(in: match.snippet, terms: cleanHighlightTerms),
                                locationBreadcrumb: context.isEmpty ? L10n.t("多维空间 · 块级页面", "Workspace · Block Page") : context,
                                trailingBadge: blockId == nil ? OmniSearchDateFormatter.relative(page.updatedAt) : L10n.t("内容块", "Block"),
                                tags: [],
                                updatedAt: page.updatedAt,
                                score: 11.2 + (blockId == nil ? titleScore ?? 2 : Double(cleanHighlightTerms.count) * 2),
                                payload: .blockPage(page.id, blockId: blockId, icon: page.icon)
                            )
                        )
                    }
                }

                // 3B. Multi-View Databases & Records
                let dbsById = Dictionary(uniqueKeysWithValues: sources.databases.map { ($0.id, $0) })
                for db in sources.databases {
                    guard !Task.isCancelled else { return nil }
                    let viewName = Self.localizedDatabaseViewName(db.defaultViewType)
                    if let textScore = Self.matchScore(
                        queryTerms: queryTerms,
                        primary: db.title,
                        secondary: "\(db.defaultViewType.displayName) \(viewName)"
                    ) {
                        hits.append(
                            OmniSearchHitItem(
                                id: "db-\(db.id.uuidString)",
                                category: .workspace,
                                title: db.title,
                                highlightedTitle: Self.highlightTerms(in: db.title, terms: cleanHighlightTerms),
                                highlightedSnippet: L10n.t(
                                    "6 视图结构化数据库 · 默认视图 \(viewName)",
                                    "6-view database · Default: \(viewName)"
                                ),
                                locationBreadcrumb: L10n.t("多维空间 · 数据库", "Workspace · Database"),
                                trailingBadge: viewName,
                                tags: [],
                                updatedAt: db.updatedAt,
                                score: textScore + 10.8,
                                payload: .database(db.id, icon: db.icon, colorHex: db.colorHex)
                            )
                        )
                    }
                }

                if !queryTerms.isEmpty {
                    var rankedRecords: [(position: Int, score: Double)] = []
                    for (position, record) in sources.items.enumerated() {
                        guard !Task.isCancelled else { return nil }
                        guard let parentDb = dbsById[record.databaseId] else { continue }
                        let recTitle = record.title.isEmpty ? L10n.t("无标题记录", "Untitled Record") : record.title
                        if let score = Self.matchScore(
                            queryTerms: queryTerms, primary: recTitle, secondary: parentDb.title, additionalText: record.notes
                        ) {
                            rankedRecords.append((position, score))
                        }
                    }
                    rankedRecords.sort { lhs, rhs in
                        if abs(lhs.score - rhs.score) > 0.001 { return lhs.score > rhs.score }
                        return sources.items[lhs.position].updatedAt > sources.items[rhs.position].updatedAt
                    }
                    workspaceMatchesOutsideDisplay = max(0, rankedRecords.count - visibleResultLimit)
                    for (position, score) in rankedRecords.prefix(visibleResultLimit) {
                        guard !Task.isCancelled else { return nil }
                        let record = sources.items[position]
                        guard let parentDb = dbsById[record.databaseId] else { continue }
                        let title = record.title.isEmpty ? L10n.t("无标题记录", "Untitled Record") : record.title
                        let notes = record.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        let snippet = notes.isEmpty ? L10n.t("所属数据库：\(parentDb.title)", "Database: \(parentDb.title)") : notes
                        hits.append(OmniSearchHitItem(
                            id: "db-item-\(record.id.uuidString)",
                            category: .workspace,
                            title: title,
                            highlightedTitle: Self.highlightTerms(in: title, terms: cleanHighlightTerms),
                            highlightedSnippet: Self.contextualHighlightedSnippet(in: snippet, terms: cleanHighlightTerms),
                            locationBreadcrumb: L10n.t("数据库记录 · \(parentDb.title)", "Record · \(parentDb.title)"),
                            trailingBadge: L10n.t("记录", "Record"),
                            tags: [],
                            updatedAt: record.updatedAt,
                            score: score + 8.5,
                            payload: .workspaceItem(record.id, icon: parentDb.icon, colorHex: parentDb.colorHex)
                        ))
                    }
                }

                // 4A. Pad · Mind Maps & Topic Nodes
                func canvasScore(_ title: String, _ detail: String) -> Double? {
                    guard !Task.isCancelled else { return nil }
                    return Self.matchScore(queryTerms: queryTerms, primary: title, secondary: detail)
                }
                for mm in sources.maps {
                    guard !Task.isCancelled else { return nil }
                    let structureName = mm.structure.localizedName
                    if let docScore = Self.matchScore(queryTerms: queryTerms, primary: mm.title, secondary: "\(mm.structure.displayName) \(structureName)") {
                        hits.append(
                            OmniSearchHitItem(
                                id: "mindmap-\(mm.id.uuidString)",
                                category: .canvas,
                                title: mm.title,
                                highlightedTitle: Self.highlightTerms(in: mm.title, terms: cleanHighlightTerms),
                                highlightedSnippet: L10n.t(
                                    "\(mm.nodes.count) 个主题节点 · \(structureName) 布局",
                                    "\(mm.nodes.count) topics · \(structureName)"
                                ),
                                locationBreadcrumb: L10n.t("Pad · 思维导图", "Pad · Mind Map"),
                                trailingBadge: L10n.t("导图", "Mind Map"),
                                tags: [],
                                updatedAt: mm.updatedAt,
                                score: docScore + 11.0,
                                payload: .mindMap(mm.id, icon: mm.icon)
                            )
                        )
                    }

                    if !queryTerms.isEmpty {
                        for match in CanvasSearch.topics(in: mm, score: canvasScore) {
                            guard !Task.isCancelled else { return nil }
                            let node = match.topic
                            let nodeTitle = node.displayTitle
                            hits.append(
                                OmniSearchHitItem(
                                    id: "mm-node-\(mm.id.uuidString)-\(node.id.uuidString)",
                                    category: .canvas,
                                    title: nodeTitle,
                                    highlightedTitle: Self.highlightTerms(in: nodeTitle, terms: cleanHighlightTerms),
                                    highlightedSnippet: Self.contextualHighlightedSnippet(in: match.snippet, terms: cleanHighlightTerms),
                                    locationBreadcrumb: match.location,
                                    trailingBadge: L10n.t("主题", "Topic"),
                                    tags: Array(node.labels.prefix(2)),
                                    updatedAt: node.updatedAt,
                                    score: match.score + 8.8,
                                    payload: .mindMapNode(documentId: mm.id, nodeId: node.id, colorHex: node.colorHex)
                                )
                            )
                        }
                    }
                }

                // 4B. Pad · Node Flow diagrams and bound shapes
                let bindingsByDiagram = Dictionary(grouping: sources.bindings, by: \.diagramId)
                for diagram in sources.diagrams {
                    guard !Task.isCancelled else { return nil }
                    if let diagScore = Self.matchScore(queryTerms: queryTerms, primary: diagram.title, secondary: "pad node flow drawio diagram flowchart 节点流图") {
                        hits.append(
                            OmniSearchHitItem(
                                id: "drawio-\(diagram.id.uuidString)",
                                category: .canvas,
                                title: diagram.title,
                                highlightedTitle: Self.highlightTerms(in: diagram.title, terms: cleanHighlightTerms),
                                highlightedSnippet: L10n.t(
                                    "\(diagram.nodeCount) 个节点 · \(diagram.pageCount) 页画板",
                                    "\(diagram.nodeCount) \(diagram.nodeCount == 1 ? "node" : "nodes") · \(diagram.pageCount) \(diagram.pageCount == 1 ? "page" : "pages")"
                                ),
                                locationBreadcrumb: L10n.t("Pad · 节点流图", "Pad · Node Flow"),
                                trailingBadge: L10n.t("流图", "Node Flow"),
                                tags: [],
                                updatedAt: diagram.updatedAt,
                                score: diagScore + 11.0,
                                payload: .drawioDiagram(diagram.id, icon: diagram.icon, colorHex: diagram.accentHex)
                            )
                        )
                    }

                    if !queryTerms.isEmpty {
                        let boundNotes = CanvasSearch.drawioNoteIDsByPage(bindingsByDiagram[diagram.id] ?? [])
                        for shape in sources.drawioSearchIndex.shapes(in: diagram) {
                            guard !Task.isCancelled else { return nil }
                            let noteID = boundNotes[shape.pageId]?[shape.cellId] ?? shape.noteId
                            let readableNote = noteID.flatMap { sources.readableNotesById[$0] }
                            guard let match = shape.match(noteTitle: readableNote?.title, noteSnippet: readableNote?.snippet,
                                                          score: canvasScore) else { continue }
                            hits.append(
                                OmniSearchHitItem(
                                    id: shape.uri(diagramID: diagram.id).urlString,
                                    category: .canvas,
                                    title: match.title,
                                    highlightedTitle: Self.highlightTerms(in: match.title, terms: cleanHighlightTerms),
                                    highlightedSnippet: Self.contextualHighlightedSnippet(in: match.snippet, terms: cleanHighlightTerms),
                                    locationBreadcrumb: "\(shape.pageName) · \(diagram.title)",
                                    trailingBadge: L10n.t("节点", "Shape"),
                                    tags: [],
                                    updatedAt: diagram.updatedAt,
                                    score: match.score + 9.2,
                                    payload: .drawioNode(diagramId: diagram.id, pageId: shape.pageId, cellId: shape.cellId,
                                                         noteId: readableNote?.id, colorHex: diagram.accentHex)
                                )
                            )
                        }
                    }
                }
            }

            // 5. Workspace Commands (also reachable without '>' prefix via fuzzy/keyword search)
            if requiredTagFilters.isEmpty && !q.isEmpty {
                for action in OmniQuickCommandAction.allCases {
                    guard !Task.isCancelled else { return nil }
                    let meta = action.metadata(
                        isFocusMode: sources.isFocusMode,
                        isInspectorVisible: sources.isInspectorVisible
                    )
                    if let cmdScore = QuickSwitcherMatcher.score(
                        query: q,
                        title: meta.title,
                        subtitle: meta.subtitle,
                        keywords: meta.keywords
                    ) {
                        hits.append(
                            OmniSearchHitItem(
                                id: "cmd-\(action.rawValue)",
                                category: .commands,
                                title: meta.title,
                                highlightedTitle: Self.highlightTerms(in: meta.title, terms: cleanHighlightTerms),
                                highlightedSnippet: Self.highlightTerms(in: meta.subtitle, terms: cleanHighlightTerms),
                                locationBreadcrumb: L10n.t("工作台命令", "Command"),
                                trailingBadge: meta.shortcut,
                                tags: [],
                                updatedAt: .distantPast,
                                score: Double(cmdScore) * 0.018 + 6.0,
                                payload: .command(action)
                            )
                        )
                    }
                }
            }
        }

        guard !Task.isCancelled else { return nil }
        hits.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score > rhs.score
            }
            return lhs.updatedAt > rhs.updatedAt
        }

        var counts = Dictionary(uniqueKeysWithValues: OmniSearchCategory.allCases.map { ($0, 0) })
        for item in hits {
            guard !Task.isCancelled else { return nil }
            if !item.hidesInAll { counts[.all, default: 0] += 1 }
            if item.category != .all { counts[item.category, default: 0] += 1 }
        }
        counts[.all, default: 0] += workspaceMatchesOutsideDisplay
        counts[.workspace, default: 0] += workspaceMatchesOutsideDisplay

        return OmniSearchEvaluation(notes: noteResults, hits: hits, counts: counts)
    }

    private func buildIdleDiscoveryItems() -> [OmniSearchHitItem] {
        var list: [OmniSearchHitItem] = []
        let snap = sidebarStore.snapshot

        let candidateNotes = Array((snap.pinnedNotes.prefix(3) + snap.displayedNotes.prefix(5)).prefix(6))
        var seenNoteIds = Set<UUID>()
        for row in candidateNotes where seenNoteIds.insert(row.id).inserted && !row.isDeleted {
            let t = row.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : row.title
            list.append(
                OmniSearchHitItem(
                    id: "idle-note-\(row.id.uuidString)",
                    category: .notes,
                    title: t,
                    highlightedTitle: t,
                    highlightedSnippet: row.isRedactedLocked
                        ? L10n.t("已加锁保护笔记", "Locked Note")
                        : (row.snippet.isEmpty ? L10n.t("点击打开笔记编辑器", "Click to open in Notes editor") : row.snippet),
                    locationBreadcrumb: L10n.t("笔记 · \(row.folderName)", "Notes · \(row.folderName)"),
                    trailingBadge: row.formattedCompactDate,
                    tags: row.isRedactedLocked ? [] : Array(row.tags.prefix(2)),
                    updatedAt: row.updatedAt,
                    score: row.isPinned ? 90 : 75,
                    payload: .idleNote(row)
                )
            )
        }

        for doc in appState.studyStore.documents.prefix(2) {
            let pct = Int((doc.clampedProgress * 100.0).rounded())
            list.append(
                OmniSearchHitItem(
                    id: "idle-study-\(doc.id.uuidString)",
                    category: .study,
                    title: doc.title,
                    highlightedTitle: doc.title,
                    highlightedSnippet: L10n.t("阅读至 P.\(doc.currentPage + 1)/\(max(1, doc.pageCount)) · \(pct)%", "Reading P.\(doc.currentPage + 1)/\(max(1, doc.pageCount)) · \(pct)%"),
                    locationBreadcrumb: L10n.t("超级阅读器 · \(doc.format.rawValue.uppercased())", "Super Reader · \(doc.format.rawValue.uppercased())"),
                    trailingBadge: L10n.t("阅读器", "Reader"),
                    tags: [],
                    updatedAt: doc.updatedAt,
                    score: 72,
                    payload: .studyDocument(doc.id, formatRaw: doc.format.rawValue, progressPercent: pct)
                )
            )
        }

        for page in appState.blockWorkspaceStore.pages.lazy.filter({ !$0.isDeleted && !$0.isTemplate }).prefix(2) {
            list.append(
                OmniSearchHitItem(
                    id: "idle-page-\(page.id.uuidString)",
                    category: .workspace,
                    title: page.displayTitle,
                    highlightedTitle: page.displayTitle,
                    highlightedSnippet: L10n.t("\(page.blocks.count) 个内容块 · 多栏块级文档", "\(page.blocks.count) blocks · Multi-column page"),
                    locationBreadcrumb: L10n.t("多维空间 · 页面", "Workspace · Page"),
                    trailingBadge: L10n.t("空间", "Workspace"),
                    tags: [],
                    updatedAt: page.updatedAt,
                    score: 70,
                    payload: .blockPage(page.id, blockId: nil, icon: page.icon)
                )
            )
        }

        for mm in appState.mindMapStore.documents.prefix(2) {
            list.append(
                OmniSearchHitItem(
                    id: "idle-mm-\(mm.id.uuidString)",
                    category: .canvas,
                    title: mm.title,
                    highlightedTitle: mm.title,
                    highlightedSnippet: L10n.t("\(mm.nodes.count) 个分支主题 · \(mm.structure.localizedName)", "\(mm.nodes.count) topics · \(mm.structure.localizedName)"),
                    locationBreadcrumb: L10n.t("Pad · 思维导图", "Pad · Mind Map"),
                    trailingBadge: "⌘8",
                    tags: [],
                    updatedAt: mm.updatedAt,
                    score: 69,
                    payload: .mindMap(mm.id, icon: mm.icon)
                )
            )
        }

        for diag in appState.drawioStore.diagrams.prefix(2) {
            list.append(
                OmniSearchHitItem(
                    id: "idle-drawio-\(diag.id.uuidString)",
                    category: .canvas,
                    title: diag.title,
                    highlightedTitle: diag.title,
                    highlightedSnippet: L10n.t(
                        "\(diag.nodeCount) 个节点 · \(diag.pageCount) 页",
                        "\(diag.nodeCount) \(diag.nodeCount == 1 ? "node" : "nodes") · \(diag.pageCount) \(diag.pageCount == 1 ? "page" : "pages")"
                    ),
                    locationBreadcrumb: L10n.t("Pad · 节点流图", "Pad · Node Flow"),
                    trailingBadge: "⌘5",
                    tags: [],
                    updatedAt: diag.updatedAt,
                    score: 68,
                    payload: .drawioDiagram(diag.id, icon: diag.icon, colorHex: diag.accentHex)
                )
            )
        }

        for (idx, action) in OmniQuickCommandAction.allCases.enumerated() {
            let meta = action.metadata(
                isFocusMode: appState.isFocusMode,
                isInspectorVisible: appState.isInspectorVisible
            )
            list.append(
                OmniSearchHitItem(
                    id: "idle-cmd-\(action.rawValue)",
                    category: .commands,
                    title: meta.title,
                    highlightedTitle: meta.title,
                    highlightedSnippet: meta.subtitle,
                    locationBreadcrumb: L10n.t("工作台命令", "Command"),
                    trailingBadge: meta.shortcut,
                    tags: [],
                    updatedAt: .distantPast,
                    score: Double(60 - idx),
                    payload: .command(action)
                )
            )
        }

        return list
    }

    // MARK: - Keyboard Navigation & Activation

    private func installOverlayKeyboardMonitor() {
        keyboardBridge.onMoveSelection = { delta in
            moveSelection(delta: delta)
        }
        keyboardBridge.onCycleCategory = { reverse in
            cycleCategory(reverse: reverse)
        }
        keyboardBridge.onSelectCategoryIndex = { idx in
            let all = OmniSearchCategory.allCases
            guard idx >= 0 && idx < all.count else { return }
            selectCategory(all[idx])
        }
        keyboardBridge.onActivate = { openInNewWindow in
            activateHighlightedItem(openInNewWindow: openInNewWindow)
        }
        keyboardBridge.onDismiss = {
            dismissOverlay()
        }
        keyboardBridge.install()
    }

    private func removeOverlayKeyboardMonitor() {
        keyboardBridge.tearDown()
    }

    private func moveSelection(delta: Int) {
        let items = displayedItems
        guard !items.isEmpty else { return }
        let current = clampedSelectionIndex(count: items.count)
        selectedIndex = (current + delta + items.count) % items.count
    }

    private func selectCategory(_ category: OmniSearchCategory) {
        withAnimation(AexusMotion.snappySpring) {
            if isCommandPrefixMode && category != .commands {
                let stripped = commandSearchQuery
                queryText = stripped
                if sidebarStore.searchQuery != stripped {
                    sidebarStore.searchQuery = stripped
                }
            }
            controller.activeCategory = category
        }
    }

    private func cycleCategory(reverse: Bool) {
        let all = OmniSearchCategory.allCases
        guard let idx = all.firstIndex(of: effectiveCategory) else { return }
        let step = reverse ? -1 : 1
        let nextIdx = (idx + step + all.count) % all.count
        selectCategory(all[nextIdx])
    }

    private func clampedSelectionIndex(count: Int, explicit: Int? = nil) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, explicit ?? selectedIndex), count - 1)
    }

    private func extractNoteId(from payload: OmniSearchResultPayload) -> UUID? {
        switch payload {
        case .note(let res, _, _):
            return res.note.id
        case .idleNote(let row):
            return row.id
        default:
            return nil
        }
    }

    private func activateHighlightedItem(openInNewWindow: Bool) {
        if isQueryPending {
            pendingActivationInNewWindow = openInNewWindow
            return
        }
        let items = displayedItems
        guard !items.isEmpty else { return }
        let idx = clampedSelectionIndex(count: items.count)
        activateItem(items[idx], openInNewWindow: openInNewWindow)
    }

    private func activateItem(_ item: OmniSearchHitItem, openInNewWindow: Bool) {
        if openInNewWindow, let noteId = extractNoteId(from: item.payload) {
            dismissOverlay()
            openWindow(id: "detached-note", value: noteId)
            return
        }

        dismissOverlay()

        switch item.payload {
        case .attachment(let attachment):
            appState.openAttachmentSource(attachment)

        case .note(let res, _, _):
            if let paragraphId = res.note.document.paragraphId(
                matchingSearchSnippet: res.highlightedSnippet, terms: res.matchedTerms
            ) {
                appState.openEntityURI(AexusEntityURI(kind: .note, entityId: res.note.id, subId: paragraphId.uuidString))
            } else {
                appState.navigateToNote(id: res.note.id)
                Task { @MainActor in
                    appState.editorCommandController.send(.focusEditor)
                }
            }

        case .idleNote(let row):
            appState.navigateToNote(id: row.id)
            Task { @MainActor in
                appState.editorCommandController.send(.focusEditor)
            }

        case .folder(let folderId, _, _):
            appState.isFocusMode = false
            appState.openPageDestination(.folder(folderId))

        case .studyDocument(let docId, _, _):
            appState.openStudyStudio(documentId: docId)

        case .studyExcerpt(let docId, let excerptId, let pageIndex, _):
            appState.openStudyStudio(documentId: docId, excerptId: excerptId, pageIndex: pageIndex)

        case .blockPage(let pageId, let blockId, _):
            appState.openBlockWorkspace(pageId: pageId, blockId: blockId)

        case .database(let dbId, _, _):
            appState.openBlockWorkspace(databaseId: dbId)

        case .workspaceItem(let itemId, _, _):
            appState.navigateToCrossLinkEntity(kind: .workspaceItem, id: itemId)

        case .mindMap(let mapId, _):
            appState.openMindMapStudio(documentId: mapId)

        case .mindMapNode(let docId, let nodeId, _):
            appState.openMindMapStudio(documentId: docId, nodeId: nodeId)

        case .drawioDiagram(let diagId, _, _):
            appState.openDrawioStudio(diagramId: diagId)

        case .drawioNode(let diagId, let pageId, let cellId, let noteId, _):
            appState.openDrawioStudio(
                diagramId: diagId,
                pageId: pageId,
                cellId: cellId,
                spotlightNoteId: noteId
            )

        case .command(let action):
            switch action {
            case .newNote:
                if sidebarStore.activeSidebarTab == .explorer && sidebarStore.explorerScope != .tree {
                    _ = appState.createNewNote()
                } else {
                    let destination = sidebarStore.activeSidebarTab == .explorer && sidebarStore.explorerScope == .tree
                        ? appState.pageTreeCreationDestination : nil
                    _ = appState.createPage(.notes, in: destination)
                }
            case .newFolder:
                _ = appState.createFolderAndBeginInlineRename()
            case .openStudyStudio:
                appState.openStudyStudio()
            case .openBlockWorkspace:
                appState.openBlockWorkspace()
            case .openMindMapStudio:
                appState.openMindMapStudio()
            case .openDrawioStudio:
                appState.openDrawioStudio()
            case .openKnowledgeGraph:
                appState.openNoteTopologyStudio()
            case .openGallery:
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .gallery
            case .openAttachments:
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .attachments
            case .toggleFocusMode:
                appState.toggleFocusMode()
            case .toggleInspector:
                appState.toggleInspector()
            case .openShortcutCheatSheet:
                appState.toggleShortcutCheatSheet()
            case .openWelcomeOnboarding:
                appState.presentOnboarding()
            case .zoomIn:
                appState.zoomIn()
            case .zoomOut:
                appState.zoomOut()
            case .resetZoom:
                appState.resetZoom()
            }
        }
    }

    private func dismissOverlay() {
        cancelPendingSearch()
        if isCommandPrefixMode {
            queryText = ""
            if sidebarStore.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(">") {
                sidebarStore.searchQuery = ""
            }
        }
        if controller.activeCategory == .commands {
            controller.activeCategory = .all
        }
        if sidebarStore.isGlobalSearchPresented {
            withAnimation(AexusMotion.snappySpring) {
                sidebarStore.isGlobalSearchPresented = false
            }
        }
        if let onDismissCallback {
            onDismissCallback()
            return
        }
        if let externalPresentedBinding {
            withAnimation(AexusMotion.snappySpring) {
                externalPresentedBinding.wrappedValue = false
            }
            controller.dismiss()
            return
        }
        controller.dismiss()
    }

    // MARK: - Pure Scoring & `<mark>` Context Snippet Helpers

    private nonisolated static func localizedDatabaseViewName(_ viewType: DatabaseViewType) -> String {
        switch viewType {
        case .list: return L10n.t("列表", "List")
        case .board: return L10n.t("看板", "Board")
        case .table: return L10n.t("表格", "Table")
        case .calendar: return L10n.t("日历", "Calendar")
        case .gallery: return L10n.t("画廊", "Gallery")
        }
    }

    private nonisolated static func matchesTags(entityTags: [String], requiredLowerTags: [String]) -> Bool {
        guard !requiredLowerTags.isEmpty else { return true }
        for req in requiredLowerTags {
            let matched = entityTags.contains { raw in
                let lower = raw.lowercased()
                return lower == req || lower.hasPrefix(req + "/")
            }
            if !matched { return false }
        }
        return true
    }

    private nonisolated static func matchScore(
        queryTerms: [String], primary: String, secondary: String, additionalText: String? = nil
    ) -> Double? {
        guard !queryTerms.isEmpty else { return 1.0 }
        let pLower = primary.lowercased()
        let sLower = secondary.lowercased()
        var additionalLower: String?
        var score: Double = 0
        func additionalContains(_ term: String) -> Bool {
            guard let additionalText, !additionalText.isEmpty else { return false }
            if additionalLower == nil { additionalLower = additionalText.lowercased() }
            return additionalLower?.contains(term) == true
        }

        for term in queryTerms {
            let cleanTerm = term.hasPrefix("#") ? String(term.dropFirst()) : term
            guard !cleanTerm.isEmpty else { continue }
            if pLower == cleanTerm {
                score += 8.0
            } else if pLower.hasPrefix(cleanTerm) {
                score += 6.0
            } else if pLower.contains(cleanTerm) {
                score += 4.5
            } else if sLower.contains(cleanTerm) || additionalContains(cleanTerm) {
                score += 2.0
            } else if let fuzzy = QuickSwitcherMatcher.score(
                query: cleanTerm,
                title: primary,
                subtitle: secondary
            ) {
                score += max(1.0, Double(fuzzy) * 0.01)
            } else {
                return nil
            }
        }
        return score
    }

    private nonisolated static func contextualHighlightedSnippet(in text: String, terms: [String]) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return "" }
        guard !terms.isEmpty else { return String(collapsed.prefix(140)) }

        var windowText = String(collapsed.prefix(150))
        if let firstTerm = terms.first,
           let matchRange = collapsed.range(of: firstTerm, options: [.caseInsensitive]) {
            let matchOffset = collapsed.distance(from: collapsed.startIndex, to: matchRange.lowerBound)
            if matchOffset > 48 {
                let startOffset = max(0, matchOffset - 32)
                let startIdx = collapsed.index(collapsed.startIndex, offsetBy: startOffset)
                let slice = String(collapsed[startIdx...].prefix(145))
                windowText = "…" + slice
            }
        }
        return highlightTerms(in: windowText, terms: terms)
    }

    private nonisolated static func highlightTerms(in base: String, terms: [String]) -> String {
        guard !base.isEmpty, !terms.isEmpty else { return base }
        var rawRanges: [Range<String.Index>] = []
        for clean in terms where !clean.isEmpty {
            var searchStart = base.startIndex
            var hitsForTerm = 0
            while searchStart < base.endIndex,
                  hitsForTerm < 4,
                  let found = base.range(of: clean, options: [.caseInsensitive], range: searchStart..<base.endIndex) {
                if !found.isEmpty {
                    rawRanges.append(found)
                    hitsForTerm += 1
                    searchStart = found.upperBound
                } else {
                    searchStart = base.index(after: searchStart)
                }
            }
        }
        guard !rawRanges.isEmpty else { return base }

        rawRanges.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = []
        for candidate in rawRanges {
            if let last = merged.last, candidate.lowerBound <= last.upperBound {
                let upper = max(last.upperBound, candidate.upperBound)
                merged[merged.count - 1] = last.lowerBound..<upper
            } else {
                merged.append(candidate)
            }
        }

        var output = ""
        output.reserveCapacity(base.count + merged.count * 13)
        var cursor = base.startIndex
        for range in merged {
            if cursor < range.lowerBound {
                output.append(contentsOf: base[cursor..<range.lowerBound])
            }
            output.append("<mark>")
            output.append(contentsOf: base[range])
            output.append("</mark>")
            cursor = range.upperBound
        }
        if cursor < base.endIndex {
            output.append(contentsOf: base[cursor..<base.endIndex])
        }
        return output
    }
}

// MARK: - Subcomponents (100% `.buttonStyle`, `.onHover`, & `.aexusPointingHand` Compliant)

private struct OmniIconActionButton: View {
    let systemImage: String
    let tooltip: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(isHovered ? AexusTokens.primaryInk : AexusTokens.tertiaryInk)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6))
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .help(tooltip)
    }
}

private struct OmniFilterTogglePill: View {
    let isExpanded: Bool
    let activeFilterCount: Int
    let accentColor: Color
    let accessibleAccent: Color
    let action: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    private var isActive: Bool {
        isExpanded || activeFilterCount > 0
    }

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 12, weight: .semibold))
                Text(L10n.t("筛选", "Filters"))
                    .font(.system(size: 12, weight: .medium))
                if activeFilterCount > 0 {
                    Text("\(activeFilterCount)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(accentColor.opacity(0.22)))
                }
            }
            .foregroundStyle(isActive ? accessibleAccent : (isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                    .fill(
                        isActive
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                    .strokeBorder(
                        isActive ? AexusTokens.selectedBorder(accent: accentColor) : AexusTokens.hairline,
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: AexusTokens.Radius.xs))
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .help(L10n.t("展开或收起结构化筛选胶囊", "Show or hide structured filter chips"))
    }
}

private struct OmniCategoryTabButton: View {
    let category: OmniSearchCategory
    let shortcutIndex: Int
    let count: Int?
    let isSelected: Bool
    let accentColor: Color
    let accessibleAccent: Color
    let namespace: Namespace.ID
    let action: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: category.systemImage)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accessibleAccent : AexusTokens.secondaryInk)

                Text(category.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? AexusTokens.primaryInk : (isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk))

                if let count, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? accessibleAccent : AexusTokens.tertiaryInk)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? accentColor.opacity(0.16) : AexusTokens.subtleControlFill)
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                ZStack {
                    if isSelected {
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                            .fill(AexusTokens.selectedFill(accent: accentColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                                    .strokeBorder(AexusTokens.selectedBorder(accent: accentColor), lineWidth: 0.85)
                            )
                            .matchedGeometryEffect(id: "omniCategorySlidingPill", in: namespace)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                            .fill(AexusTokens.hoverFill)
                    }
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: AexusTokens.Radius.sm))
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .help(L10n.t("切换至「\(category.title)」范围 (⌘\(shortcutIndex) / Tab)", "Switch to \(category.title) scope (⌘\(shortcutIndex) / Tab)"))
    }
}

private struct OmniScopeSegmentPill: View {
    let title: String
    let dotColor: Color?
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                    .lineLimit(1)
                    .frame(maxWidth: 110)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                ZStack {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(AexusTokens.elevatedCard)
                            .shadow(color: Color.black.opacity(0.06), radius: 2, y: 1)
                            .matchedGeometryEffect(id: "omniScopeSlidingPill", in: namespace)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(AexusTokens.hoverFill)
                    }
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .aexusPointingHand()
    }
}

private struct OmniSearchFilterChip: View {
    let label: String
    let icon: String
    let isActive: Bool
    let accentColor: Color
    let accessibleAccent: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isActive ? accessibleAccent : AexusTokens.secondaryInk)
                Text(label)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
            }
            .padding(.horizontal, 9.5)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isActive
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isActive ? AexusTokens.selectedBorder(accent: accentColor) : AexusTokens.hairline,
                        lineWidth: isActive ? 1.0 : 0.65
                    )
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12))
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .aexusPointingHand()
    }
}

private struct OmniTagQuickPill: View {
    let tag: String
    let count: Int
    let accentColor: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("#\(tag)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isHovered ? accentColor : AexusTokens.primaryInk)
                Text("\(count)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(AexusTokens.tertiaryInk)
                    .monospacedDigit()
            }
            .padding(.horizontal, 9.5)
            .padding(.vertical, 4.5)
            .background(
                Capsule(style: .continuous)
                    .fill(isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isHovered ? accentColor.opacity(0.35) : AexusTokens.hairline, lineWidth: 0.7)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12))
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .aexusPointingHand()
    }
}

// MARK: - Pure `Equatable` Result Row View (Local Hover State -> Zero Parent Re-renders!)

private struct OmniSearchResultRowView: View, Equatable {
    let item: OmniSearchHitItem
    let isSelected: Bool
    let accentColor: Color
    let accessibleAccent: Color
    let accentHex: String
    let onSelect: () -> Void

    @State private var isHovered: Bool = false

    private var locationInk: Color {
        switch (item.category, item.payload) {
        case (.canvas, _), (_, .workspaceItem), (_, .blockPage(_, .some(_), _)):
            return AexusTokens.secondaryInk
        default: return AexusTokens.tertiaryInk
        }
    }

    static func == (lhs: OmniSearchResultRowView, rhs: OmniSearchResultRowView) -> Bool {
        lhs.item == rhs.item
            && lhs.isSelected == rhs.isSelected
            && lhs.accentHex == rhs.accentHex
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 11) {
                leadingBadge
                    .frame(width: 32, height: 32)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 6) {
                        MarkedTextLeaf(
                            raw: item.highlightedTitle,
                            accent: accentColor,
                            baseFontSize: 14,
                            baseWeight: isSelected ? .semibold : .medium,
                            baseColor: AexusTokens.primaryInk
                        )
                        .equatable()
                        .lineLimit(1)

                        Spacer(minLength: 6)

                        if let badge = item.trailingBadge, !badge.isEmpty {
                            Text(badge)
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(isSelected ? accessibleAccent : AexusTokens.tertiaryInk)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(isSelected ? accentColor.opacity(0.16) : AexusTokens.subtleControlFill)
                                )
                        }

                        if isSelected || isHovered {
                            Text("↵")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .foregroundStyle(isSelected ? accessibleAccent : AexusTokens.tertiaryInk)
                        }
                    }

                    if !item.highlightedSnippet.isEmpty {
                        MarkedTextLeaf(
                            raw: item.highlightedSnippet,
                            accent: accentColor,
                            baseFontSize: 12.5,
                            baseWeight: .regular,
                            baseColor: AexusTokens.secondaryInk
                        )
                        .equatable()
                        .font(.system(size: 12.5))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    }

                    HStack(spacing: 6) {
                        Text(item.locationBreadcrumb)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(locationInk)
                            .lineLimit(1)

                        if !item.tags.isEmpty {
                            Text("·")
                                .font(.system(size: 11))
                                .foregroundStyle(AexusTokens.tertiaryInk)
                            ForEach(item.tags, id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(accessibleAccent)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8.5)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .fill(
                        isSelected
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered ? AexusTokens.hoverFill : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? AexusTokens.selectedBorder(accent: accentColor)
                            : (isHovered ? AexusTokens.hairline : Color.clear),
                        lineWidth: isSelected ? 1.0 : 0.65
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.988, cornerRadius: AexusTokens.Radius.md))
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .aexusPointingHand()
    }

    @ViewBuilder
    private var leadingBadge: some View {
        switch item.payload {
        case .attachment:
            badgeBox(symbol: "paperclip", tint: accentColor)

        case .note(let res, _, let folderHex):
            let tint = Color.fromHex(folderHex) ?? accentColor
            badgeBox(
                symbol: res.note.isLocked ? "lock.fill" : (res.note.isPinned ? "pin.fill" : "doc.text.fill"),
                tint: tint
            )

        case .idleNote(let row):
            let tint = Color.fromHex(row.folderColorHex) ?? accentColor
            badgeBox(
                symbol: row.isLocked ? "lock.fill" : (row.isPinned ? "pin.fill" : "doc.text"),
                tint: tint
            )

        case .folder(_, let icon, let colorHex):
            let tint = Color.fromHex(colorHex) ?? accentColor
            badgeBox(symbol: icon.isEmpty ? "folder.fill" : icon, tint: tint)

        case .studyDocument:
            badgeBox(symbol: "book.pages.fill", tint: Color(hex: "#FF9500"))

        case .studyExcerpt(_, _, _, let colorHex):
            let tint = Color.fromHex(colorHex) ?? Color(hex: "#FFD60A")
            badgeBox(symbol: "highlighter", tint: tint)

        case .blockPage(_, _, let icon):
            let cleanIcon = (icon.isEmpty || icon.count <= 2) ? "doc.richtext.fill" : icon
            badgeBox(symbol: cleanIcon, tint: Color(hex: "#007AFF"))

        case .database(_, let icon, let colorHex), .workspaceItem(_, let icon, let colorHex):
            let tint = Color.fromHex(colorHex) ?? Color(hex: "#5856D6")
            badgeBox(symbol: icon.isEmpty ? "tablecells.fill" : icon, tint: tint)

        case .mindMap(_, let icon):
            badgeBox(symbol: icon.isEmpty ? "arrow.triangle.branch" : icon, tint: Color(hex: "#AF52DE"))

        case .mindMapNode(_, _, let colorHex):
            let tint = Color.fromHex(colorHex) ?? Color(hex: "#AF52DE")
            badgeBox(symbol: "point.3.connected.trianglepath.dotted", tint: tint)

        case .drawioDiagram(_, let icon, let colorHex):
            let tint = Color.fromHex(colorHex) ?? Color(hex: "#F08705")
            badgeBox(symbol: icon.isEmpty ? "flowchart.fill" : icon, tint: tint)

        case .drawioNode(_, _, _, _, let colorHex):
            let tint = Color.fromHex(colorHex) ?? Color(hex: "#F08705")
            badgeBox(symbol: "scope", tint: tint)

        case .command(let action):
            badgeBox(symbol: action.systemImage, tint: accentColor)
        }
    }

    private func badgeBox(symbol: String, tint: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(isSelected ? 0.20 : 0.12))
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(tint)
        }
    }

    private struct MarkedTextLeaf: View, Equatable {
        let raw: String
        let accent: Color
        let baseFontSize: CGFloat
        let baseWeight: Font.Weight
        let baseColor: Color

        var body: some View {
            Text(
                OmniSearchResultRowView.renderMarkedText(
                    raw,
                    accent: accent,
                    baseFontSize: baseFontSize,
                    baseWeight: baseWeight,
                    baseColor: baseColor
                )
            )
        }
    }

    private static func renderMarkedText(
        _ raw: String,
        accent: Color,
        baseFontSize: CGFloat,
        baseWeight: Font.Weight,
        baseColor: Color
    ) -> AttributedString {
        if !raw.contains("<mark>") {
            var plain = AttributedString(raw)
            plain.font = .system(size: baseFontSize, weight: baseWeight)
            plain.foregroundColor = baseColor
            return plain
        }
        var output = AttributedString()
        let parts = raw.components(separatedBy: "<mark>")
        for (index, part) in parts.enumerated() {
            if index == 0 {
                if !part.isEmpty {
                    var chunk = AttributedString(part)
                    chunk.font = .system(size: baseFontSize, weight: baseWeight)
                    chunk.foregroundColor = baseColor
                    output.append(chunk)
                }
            } else {
                let segments = part.components(separatedBy: "</mark>")
                if let matched = segments.first, !matched.isEmpty {
                    var highlighted = AttributedString(matched)
                    highlighted.font = .system(size: baseFontSize, weight: .bold)
                    highlighted.foregroundColor = AexusTokens.primaryInk
                    highlighted.backgroundColor = accent.opacity(0.25)
                    output.append(highlighted)
                }
                if segments.count > 1 {
                    let tail = segments.dropFirst().joined(separator: "</mark>")
                    if !tail.isEmpty {
                        var tailAttr = AttributedString(tail)
                        tailAttr.font = .system(size: baseFontSize, weight: baseWeight)
                        tailAttr.foregroundColor = baseColor
                        output.append(tailAttr)
                    }
                }
            }
        }
        return output
    }
}

// MARK: - Leak-Free Window Keyboard Monitor Bridge

@MainActor
private final class OmniSearchKeyboardBridge: ObservableObject {
    var onMoveSelection: ((Int) -> Void)?
    var onCycleCategory: ((Bool) -> Void)?
    var onSelectCategoryIndex: ((Int) -> Void)?
    var onActivate: ((Bool) -> Void)?
    var onDismiss: (() -> Void)?

    private var monitor: Any?

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func install() {
        tearDown()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // Protect CJK IME marked-text composition 100%
            if (NSApp.keyWindow?.firstResponder as? any NSTextInputClient)?.hasMarkedText() == true {
                return event
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

            if flags == [.command], let key = event.charactersIgnoringModifiers, let index = Int(key),
               (1...OmniSearchCategory.allCases.count).contains(index) {
                self.onSelectCategoryIndex?(index - 1)
                return nil
            }

            switch event.keyCode {
            case 125: // Down arrow
                self.onMoveSelection?(1)
                return nil
            case 126: // Up arrow
                self.onMoveSelection?(-1)
                return nil
            case 48: // Tab / Shift+Tab -> cycle category
                self.onCycleCategory?(flags.contains(.shift))
                return nil
            case 36, 76: // Return / Enter
                if flags.contains(.command) {
                    self.onActivate?(true)
                    return nil
                }
                if flags.isEmpty {
                    self.onActivate?(false)
                    return nil
                }
                return event
            case 53: // Escape
                self.onDismiss?()
                return nil
            default:
                return event
            }
        }
    }

    func tearDown() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

private enum OmniSearchDateFormatter {
    static func relative(_ date: Date) -> String {
        let cal = Calendar.current
        let locale = Locale(identifier: L10n.effectiveLanguageCode)
        if cal.isDateInToday(date) {
            return date.formatted(Date.FormatStyle(date: .none, time: .shortened).locale(locale))
        }
        if cal.isDateInYesterday(date) {
            return L10n.t("昨天", "Yesterday")
        }
        return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).locale(locale))
    }
}
