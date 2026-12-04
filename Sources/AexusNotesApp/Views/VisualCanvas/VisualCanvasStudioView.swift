import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

// MARK: - Unified Pad Mode (`Mind Map` ⇄ `Node Flow` ⇄ `Note Topology`)

public enum VisualCanvasMode: String, CaseIterable, Identifiable, Hashable, Sendable {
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

// MARK: - Bidirectional Cross-Canvas Compilation Service (`MindMap <-> Node Flow` via `AexusCanvasDSL`)

@MainActor
public enum VisualCanvasBridgeService {

    /// Compiles a standalone `MindMapDocument` into a persisted `DrawioDiagram` using `AexusCanvasDSL`
    /// while preserving `EntityCrossLink` and `DrawioNodeBinding` 1:1 note links.
    @discardableResult
    public static func convertMindMapToDiagram(
        mindMap: MindMapDocument,
        appState: AppState,
        isDark: Bool
    ) -> DrawioDiagram? {
        let drawioStore = appState.drawioStore
        drawioStore.bootstrapIfNeeded()
        guard let repository = drawioStore.repository else { return nil }

        drawioStore.canvasController.flushSnapshotNow()

        let sourceDSL = AexusCanvasDSL.fromMindMapDocument(mindMap)
        let diagramDSL = AexusCanvasDSL.convert(sourceDSL, to: .diagram)
        let compiledXML = AexusCanvasDSL.toDrawioXML(diagramDSL)
        let previewSVG = AexusCanvasDSL.renderSVG(diagramDSL, isDark: isDark)

        let baseTitle = mindMap.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L10n.t("思维导图流图", "Mind Map Flow")
            : mindMap.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = L10n.t("节点流图", "Node Flow")
        let targetTitle = baseTitle.hasSuffix(suffix) ? baseTitle : "\(baseTitle) — \(suffix)"
        let folderId = mindMap.folderId ?? appState.resolvedCreationFolderId()

        do {
            let created = try repository.createDiagram(
                title: targetTitle,
                folderId: folderId,
                xmlContent: compiledXML,
                svgPreview: previewSVG,
                icon: "flowchart",
                accentHex: "#0284C7",
                autoBindNewNodes: false,
                syncEdgesToNoteLinks: true,
                indexBindings: true
            )
            _ = try appState.mindMapStore.crossLinkRepository?.link(
                sourceKind: .mindMap,
                sourceId: mindMap.id,
                targetKind: .drawioDiagram,
                targetId: created.id,
                relation: .compiledTo
            )
            drawioStore.reloadDiagramsAndBindings()
            appState.openDrawioStudio(diagramId: created.id)
            appState.showToast(L10n.t("已创建节点流图", "Created Node Flow"), icon: "flowchart")
            return created
        } catch {
            appState.showToast(
                L10n.t("导图转节点流图失败：\(error.localizedDescription)", "Failed to convert to Node Flow: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
            return nil
        }
    }

    /// Extracts a `DrawioDiagram` (flushing live edits if active) into a standalone 120Hz `MindMapDocument`
    /// via `AexusCanvasDSL` while preserving note bindings and `EntityCrossLink`.
    public static func convertDiagramToMindMap(
        diagramId: UUID,
        appState: AppState
    ) {
        let drawioStore = appState.drawioStore
        drawioStore.bootstrapIfNeeded()
        appState.mindMapStore.bootstrapIfNeeded()

        let performExtraction: @MainActor () -> Void = {
            do {
                guard let repository = drawioStore.repository,
                      let diagram = try repository.fetchDiagram(id: diagramId),
                      let mindMaps = appState.mindMapStore.repository else { return }
                let bindings = try repository.fetchBindings(forDiagram: diagramId)
                var canvas = try AexusCanvasDSL.parseDrawioXML(diagram.xmlContent, noteBindings: bindings)
                canvas.title = "\(diagram.title) — \(L10n.t("导图", "Mind Map"))"
                var map = AexusCanvasDSL.toMindMapDocument(canvas)
                map.folderId = diagram.folderId
                let saved = try mindMaps.saveDocument(map)
                _ = try appState.mindMapStore.crossLinkRepository?.link(
                    sourceKind: .mindMap,
                    sourceId: saved.id,
                    targetKind: .drawioDiagram,
                    targetId: diagram.id,
                    relation: .derivedFrom
                )
                appState.mindMapStore.reloadDocuments()
                appState.openMindMapStudio(documentId: saved.id)
                appState.showToast(L10n.t("已创建思维导图", "Created Mind Map"), icon: "arrow.triangle.branch")
            } catch {
                appState.showToast(
                    L10n.t("无法从节点流图创建思维导图：\(error.localizedDescription)", "Could not create Mind Map from Node Flow: \(error.localizedDescription)"),
                    icon: "exclamationmark.triangle",
                    isError: true
                )
            }
        }

        if drawioStore.canvasController.isEngineReady && drawioStore.canvasController.activeDiagramId == diagramId {
            drawioStore.canvasController.flushSnapshotNow {
                performExtraction()
            }
        } else {
            performExtraction()
        }
    }
}

// MARK: - Unified Single-Header Pad Studio Container (`VisualCanvasStudioView`)

/// Unified center studio for **Pad**, hosting:
/// 1. **思维导图 / Mind Map** (`MindMapStudioWorkspaceView`)
/// 2. **节点流图 / Node Flow** (`DrawioStudioWorkspaceView`, warm-mounted for 0ms switches)
/// 3. **笔记拓扑 / Note Topology** (`KnowledgeGraphView` with `showsTopControlsBar: false`)
/// under ONE calm 42pt header bar with zero stacked chrome.
public struct VisualCanvasStudioView: View {
    @ObservedObject public var appState: AppState
    public let isWorkspaceActive: Bool
    private let graphPreviewCommandController: EditorCommandController?
    private let onGraphPreviewNoteChanged: ((UUID?) -> Void)?

    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var mindMapStore: MindMapStudioStore
    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var drawioController: DrawioCanvasController
    @ObservedObject private var graphSession: KnowledgeGraphSession
    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    @Namespace private var headerModePillNamespace
    @State private var relatedCanvases: [ResolvedCrossLinkSummary] = []
    @FocusState private var titleFocused: Bool
    @State private var isEditingTitle: Bool = false
    @State private var titleDraft: String = ""

    // Live Bidirectional DSL Panel State
    @State private var dslText: String = ""
    @State private var dslDiagnostics: [CanvasDSLDiagnostic] = []
    @State private var isDSLDirty: Bool = false
    @State private var hasNewCanvasChangesChip: Bool = false
    @State private var dslParseTask: Task<Void, Never>? = nil

    public init(
        appState: AppState,
        isWorkspaceActive: Bool = true,
        graphSession: KnowledgeGraphSession? = nil,
        graphPreviewCommandController: EditorCommandController? = nil,
        onGraphPreviewNoteChanged: ((UUID?) -> Void)? = nil
    ) {
        self.appState = appState
        self.isWorkspaceActive = isWorkspaceActive
        self.graphPreviewCommandController = graphPreviewCommandController
        self.onGraphPreviewNoteChanged = onGraphPreviewNoteChanged
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._mindMapStore = ObservedObject(wrappedValue: appState.mindMapStore)
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
        self._drawioController = ObservedObject(wrappedValue: appState.drawioStore.canvasController)
        self._graphSession = ObservedObject(wrappedValue: graphSession ?? appState.knowledgeGraphSession)
    }

    private var isDarkAppearance: Bool {
        switch appState.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return colorScheme == .dark
        }
    }

    public var activeMode: VisualCanvasMode {
        if sidebarStore.centerMode == .topologyStudio {
            return .topology
        }
        if sidebarStore.centerMode == .drawioStudio {
            return .diagram
        }
        if sidebarStore.centerMode == .mindmapStudio {
            return .mindMap
        }
        switch sidebarStore.activeSidebarTab {
        case .graph: return .topology
        case .drawio: return .diagram
        default: return .mindMap
        }
    }

    private var activeTitle: String {
        switch activeMode {
        case .mindMap:
            return mindMapStore.activeDocument?.title ?? L10n.t("未命名思维导图", "Untitled Mind Map")
        case .diagram:
            return drawioStore.activeDiagram?.title ?? L10n.t("未命名节点流图", "Untitled Node Flow")
        case .topology:
            return L10n.t("笔记拓扑", "Note Topology")
        }
    }

    private var activeCanvasId: UUID? {
        switch activeMode {
        case .mindMap: return mindMapStore.activeDocumentId
        case .diagram: return drawioStore.activeDiagramId
        case .topology: return nil
        }
    }

    public var body: some View {
        let _ = l10n.language
        let mode = activeMode
        let isMindMapVisible = isWorkspaceActive && (mode == .mindMap)
        let isDiagramVisible = isWorkspaceActive && (mode == .diagram)
        let isTopologyVisible = isWorkspaceActive && (mode == .topology)

        VStack(spacing: 0) {
            if isWorkspaceActive && !(mode == .mindMap && mindMapStore.activeSubMode == .pitch) {
                unifiedStudioHeaderBar(mode: mode)
                HairlineDivider(axis: .horizontal)
            }

            GeometryReader { geo in
                let useInlineDSL = geo.size.width >= 560
                let showDSL = isWorkspaceActive
                    && mode != .topology
                    && sidebarStore.isVisualCanvasDSLPaneVisible
                    && !(mode == .mindMap && mindMapStore.activeSubMode == .pitch)

                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        ZStack {
                            // Keep Node Flow (Draw.io) WKWebView warm-mounted once visited so switching modes takes 0ms
                            if drawioStore.hasMountedWorkspace || isDiagramVisible {
                                DrawioStudioWorkspaceView(
                                    appState: appState,
                                    isWorkspaceActive: isDiagramVisible
                                )
                                .opacity(isDiagramVisible ? 1 : 0)
                                .allowsHitTesting(isDiagramVisible)
                                .accessibilityHidden(!isDiagramVisible)
                            }

                            if isMindMapVisible {
                                PreparedReadableNotesFeatureView(appState: appState) { featureNotes in
                                    MindMapStudioWorkspaceView(
                                        store: mindMapStore,
                                        availableNotes: featureNotes,
                                        accentColor: sidebarStore.accessibleAccentColor,
                                        accentHex: sidebarStore.snapshot.accentHex,
                                        showsTopHeader: false,
                                        hidesDocumentHeaderInToolbar: true
                                    )
                                }
                                .transition(.opacity)
                            }

                            if isTopologyVisible {
                                topologyGraphCanvas
                                    .transition(.opacity)
                            }
                        }
                        .frame(minWidth: showDSL && useInlineDSL ? 280 : 0, maxWidth: .infinity, maxHeight: .infinity)

                        if showDSL && useInlineDSL {
                            HairlineDivider(axis: .vertical)
                            liveDSLCodePanel(mode: mode)
                                .frame(minWidth: 260, idealWidth: 330, maxWidth: 460)
                                .frame(maxHeight: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }

                    if showDSL && !useInlineDSL {
                        Color.black.opacity(0.16)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(MindMapStudioMotion.panelSpring) {
                                    sidebarStore.isVisualCanvasDSLPaneVisible = false
                                }
                            }

                        let drawerWidth = geo.size.width >= 296
                            ? min(330, max(260, geo.size.width - 36))
                            : max(180, geo.size.width - 16)
                        HStack(spacing: 0) {
                            HairlineDivider(axis: .vertical)
                            liveDSLCodePanel(mode: mode)
                        }
                        .frame(width: drawerWidth)
                        .frame(minWidth: geo.size.width >= 296 ? 260 : 180, maxHeight: .infinity)
                        .shadow(color: Color.black.opacity(0.18), radius: 14, x: -4)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(MindMapStudioMotion.panelSpring, value: sidebarStore.isVisualCanvasDSLPaneVisible)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
        .onAppear {
            wireMindMapBridgeIfNeeded()
            if isWorkspaceActive {
                bootstrapActiveEngine(for: mode)
                if mode != .topology && sidebarStore.isVisualCanvasDSLPaneVisible && dslText.isEmpty {
                    refreshDSLFromActiveCanvas(force: true)
                }
            }
        }
        .onChange(of: mode) { _, nextMode in
            isEditingTitle = false
            if isWorkspaceActive {
                bootstrapActiveEngine(for: nextMode)
                refreshRelatedCanvases()
                if nextMode != .topology && sidebarStore.isVisualCanvasDSLPaneVisible {
                    refreshDSLFromActiveCanvas(force: true)
                }
            }
        }
        .onChange(of: isWorkspaceActive) { _, active in
            if active {
                wireMindMapBridgeIfNeeded()
                bootstrapActiveEngine(for: activeMode)
                refreshRelatedCanvases()
            }
        }
        .onChange(of: activeCanvasId, initial: true) { _, _ in
            refreshRelatedCanvases()
        }
        .onChange(of: sidebarStore.isVisualCanvasDSLPaneVisible) { _, open in
            if open && activeMode != .topology {
                refreshDSLFromActiveCanvas(force: true)
            }
        }
        .onChange(of: mindMapStore.activeDocument) { _, _ in
            guard activeMode == .mindMap, sidebarStore.isVisualCanvasDSLPaneVisible else { return }
            if !isDSLDirty {
                refreshDSLFromActiveCanvas(force: true)
            } else {
                hasNewCanvasChangesChip = true
            }
        }
        .onChange(of: drawioStore.diagrams) { _, _ in
            guard activeMode == .diagram, sidebarStore.isVisualCanvasDSLPaneVisible else { return }
            if !isDSLDirty {
                refreshDSLFromActiveCanvas(force: true)
            } else {
                hasNewCanvasChangesChip = true
            }
        }
        .onChange(of: drawioStore.activeDiagramId) { _, _ in
            guard activeMode == .diagram, sidebarStore.isVisualCanvasDSLPaneVisible else { return }
            refreshDSLFromActiveCanvas(force: true)
        }
        .onChange(of: mindMapStore.activeDocumentId) { _, _ in
            guard activeMode == .mindMap, sidebarStore.isVisualCanvasDSLPaneVisible else { return }
            refreshDSLFromActiveCanvas(force: true)
        }
    }

    // MARK: - Single Calm Unified Pad Header Bar

    private func unifiedStudioHeaderBar(mode: VisualCanvasMode) -> some View {
        HStack(spacing: 8) {
            // Show 3-Sub-Mode switcher in main header ONLY when Pad sidebar is collapsed
            // so users never see duplicate side-by-side 3-tab switchers.
            if !sidebarStore.isSidebarPanelExpanded {
                ViewThatFits(in: .horizontal) {
                    padHeaderModePill(activeMode: mode, showIcons: true)
                    padHeaderModePill(activeMode: mode, showIcons: false)
                    padHeaderModeMenu(activeMode: mode)
                }
                .fixedSize(horizontal: true, vertical: false)

                HairlineDivider(axis: .vertical)
                    .frame(height: 16)
            }

            if isEditingTitle && mode != .topology {
                AexusStyledInlineRenameField(
                    initialText: titleDraft.isEmpty ? activeTitle : titleDraft,
                    placeholder: L10n.t("画布名称", "Canvas Title"),
                    fontSize: 13,
                    fontWeight: .semibold,
                    accentColor: sidebarStore.accentColor,
                    fillColor: AppleNotesTheme.editorBackground,
                    height: 24,
                    onCommit: { newTitle, _ in
                        titleDraft = newTitle
                        commitHeaderRename(mode: mode)
                    },
                    onCancel: { _ in
                        isEditingTitle = false
                    }
                )
                .frame(maxWidth: 220)
            } else {
                Text(mode == .topology ? activeTitle : (activeCanvasId == nil ? mode.displayName : activeTitle))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture(count: 2) {
                        if mode != .topology { beginRename() }
                    }
                    .help(activeTitle)
            }

            Spacer(minLength: 4)

            if mode == .topology {
                modePrimaryControls(mode: mode)
            } else if activeCanvasId != nil {
                modePrimaryControls(mode: mode)
                if !relatedCanvases.isEmpty {
                    relatedCanvasesMenu
                }
                TopBarIconButton(
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    isActive: sidebarStore.isVisualCanvasDSLPaneVisible,
                    tooltip: L10n.t("画布代码 (DSL)", "Canvas Code (DSL)")
                ) {
                    withAnimation(MindMapStudioMotion.panelSpring) {
                        sidebarStore.isVisualCanvasDSLPaneVisible.toggle()
                    }
                }
                unifiedOverflowMenu(mode: mode)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(AppleNotesTheme.editorBackground)
    }

    private func padHeaderModePill(activeMode: VisualCanvasMode, showIcons: Bool) -> some View {
        let accent = sidebarStore.accessibleAccentColor
        return HStack(spacing: 2) {
            ForEach(VisualCanvasMode.allCases) { candidate in
                let isSelected = (candidate == activeMode)
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        switchMode(to: candidate)
                    }
                } label: {
                    HStack(spacing: 4) {
                        if showIcons {
                            Image(systemName: candidate.systemImage)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        }
                        Text(candidate.displayName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? accent : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, showIcons ? 8 : 7)
                    .padding(.vertical, 4.5)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(AppleNotesTheme.editorBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(accent.opacity(0.28), lineWidth: 0.75)
                                )
                                .shadow(color: Color.black.opacity(0.05), radius: 1.5, y: 1)
                                .matchedGeometryEffect(id: "padHeaderModeActive", in: headerModePillNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .mindMapPointingHand()
                .help("\(candidate.displayName) (\(candidate.shortcutHint))")
            }
        }
        .padding(2.5)
        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func padHeaderModeMenu(activeMode: VisualCanvasMode) -> some View {
        Menu {
            ForEach(VisualCanvasMode.allCases) { candidate in
                Button {
                    switchMode(to: candidate)
                } label: {
                    Label(
                        "\(candidate.displayName) (\(candidate.shortcutHint))",
                        systemImage: candidate == activeMode ? "checkmark" : candidate.systemImage
                    )
                }
            }
        } label: {
            Label(activeMode.displayName, systemImage: activeMode.systemImage)
                .font(.system(size: 12, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L10n.t("切换 Pad 视图模式", "Switch Pad Mode"))
    }

    @ViewBuilder
    private func modePrimaryControls(mode: VisualCanvasMode) -> some View {
        switch mode {
        case .mindMap:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    TopBarIconButton(
                        systemImage: "plus.rectangle.on.rectangle",
                        tooltip: L10n.t("添加子主题 (Tab)", "Add Subtopic (Tab)")
                    ) {
                        mindMapStore.addChildToFocused()
                    }
                    mindMapViewMenu(showTitle: true)
                    mindMapNoteButton
                    mindMapInspectorButton
                }
                HStack(spacing: 2) {
                    mindMapViewMenu(showTitle: false)
                    mindMapNoteButton
                    mindMapInspectorButton
                }
            }
            .fixedSize(horizontal: false, vertical: true)

        case .diagram:
            TopBarIconButton(
                systemImage: "sidebar.right",
                isActive: drawioStore.isSplitStudioVisible,
                tooltip: L10n.t("笔记分屏", "Split Note Pane")
            ) {
                withAnimation(MindMapStudioMotion.panelSpring) {
                    drawioStore.isSplitStudioVisible.toggle()
                }
            }

        case .topology:
            HStack(spacing: 4) {
                TopBarIconButton(
                    systemImage: "arrow.triangle.2.circlepath",
                    tooltip: L10n.t("重新布局物理拓扑", "Reheat Topology Layout")
                ) {
                    graphSession.reheat()
                }
                if !sidebarStore.isSidebarPanelExpanded {
                    TopBarIconButton(
                        systemImage: "plus",
                        tooltip: L10n.t("新建拓扑节点笔记", "New Note in Topology")
                    ) {
                        if let created = appState.createNoteForDiagram(title: nil) {
                            graphSession.focus(on: created, centerCamera: true)
                        }
                    }
                }
            }
        }
    }

    private func mindMapViewMenu(showTitle: Bool) -> some View {
        Menu {
            ForEach(MindMapStudioSubMode.allCases) { subMode in
                Button {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        mindMapStore.activeSubMode = subMode
                    }
                } label: {
                    Label(subMode.displayName, systemImage: subMode == mindMapStore.activeSubMode ? "checkmark" : subMode.systemImage)
                }
            }
        } label: {
            if showTitle {
                Label(mindMapStore.activeSubMode.displayName, systemImage: mindMapStore.activeSubMode.systemImage)
            } else {
                Image(systemName: mindMapStore.activeSubMode.systemImage)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L10n.t("切换导图、大纲、甘特图与演示视图", "Switch Mind Map, Outliner, Gantt, or Pitch view"))
    }

    private var mindMapNoteButton: some View {
        let noteId = mindMapStore.focusedNode?.linkedNoteId
        return TopBarIconButton(
            systemImage: noteId == nil ? "link.badge.plus" : "doc.text",
            tooltip: noteId == nil
                ? L10n.t("为主题关联笔记", "Bind Note to Topic")
                : L10n.t("打开主题关联笔记", "Open Linked Note")
        ) {
            if let noteId {
                appState.navigateToNote(id: noteId)
            } else {
                mindMapStore.openNoteInspector()
            }
        }
        .disabled(mindMapStore.focusedNode == nil)
    }

    private var mindMapInspectorButton: some View {
        TopBarIconButton(
            systemImage: "slider.horizontal.3",
            isActive: mindMapStore.isFormatInspectorVisible,
            tooltip: L10n.t("导图与主题设置", "Format Inspector")
        ) {
            withAnimation(MindMapStudioMotion.panelSpring) {
                mindMapStore.isFormatInspectorVisible.toggle()
            }
        }
    }

    private var relatedCanvasesMenu: some View {
        Menu {
            ForEach(relatedCanvases) { item in
                Button {
                    appState.navigateToCrossLinkEntity(kind: item.counterpart.kind, id: item.counterpart.entityId)
                } label: {
                    Label(item.title, systemImage: item.iconName)
                }
            }
        } label: {
            Image(systemName: "arrow.left.arrow.right")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L10n.t("来源与转换结果", "Related Canvases"))
        .accessibilityLabel(L10n.t("来源与转换结果", "Related Canvases"))
    }

    private func unifiedOverflowMenu(mode: VisualCanvasMode) -> some View {
        Menu {
            Button(L10n.t("重命名…", "Rename…")) { beginRename() }
            Button(
                mode == .mindMap
                    ? L10n.t("转换为节点流图", "Convert to Node Flow")
                    : L10n.t("转换为思维导图", "Convert to Mind Map")
            ) {
                triggerCrossCanvasConvert(mode: mode)
            }
            Divider()
            switch mode {
            case .mindMap:
                Button(L10n.t("添加子主题 (Tab)", "Add Subtopic (Tab)")) { mindMapStore.addChildToFocused() }
                Button(L10n.t("添加同级主题 (Return)", "Add Sibling Topic (Return)")) { mindMapStore.addSiblingToFocused() }
                Button(L10n.t("添加分组外框", "Add Boundary")) { mindMapStore.addBoundaryForSelection() }
                Button(L10n.t("添加概要", "Add Summary")) { mindMapStore.addSummaryForFocused() }
                Button(L10n.t("连接主题", "Link Topics")) { mindMapStore.beginRelationshipLinking() }
                Button(L10n.t("查找主题 (⌘F)", "Find Topic (⌘F)")) {
                    mindMapStore.isSearchBarVisible.toggle()
                    if !mindMapStore.isSearchBarVisible { mindMapStore.searchQuery = "" }
                }
                Divider()
                Button(L10n.t("撤销", "Undo")) { mindMapStore.undo() }.disabled(!mindMapStore.canUndo)
                Button(L10n.t("重做", "Redo")) { mindMapStore.redo() }.disabled(!mindMapStore.canRedo)
                Menu(L10n.t("导出", "Export")) {
                    ForEach(MindMapStudioStore.ExportKind.allCases) { kind in
                        Button("\(kind.title)…") { mindMapStore.presentExportPanel(kind: kind) }
                    }
                }
            case .diagram:
                Button(L10n.t("撤销", "Undo")) { drawioController.performCommand("undo") }
                Button(L10n.t("重做", "Redo")) { drawioController.performCommand("redo") }
                Divider()
                if let diagram = drawioStore.activeDiagram {
                    Button(
                        diagram.autoBindNewNodes
                            ? L10n.t("关闭自动创建笔记", "Disable Auto-Create Notes")
                            : L10n.t("开启自动创建笔记", "Enable Auto-Create Notes")
                    ) {
                        drawioStore.toggleAutoBindNewNodes(id: diagram.id)
                    }
                }
                Button(
                    drawioController.isHeatmapEnabled
                        ? L10n.t("隐藏节点状态", "Hide Node Status")
                        : L10n.t("显示节点状态", "Show Node Status")
                ) {
                    drawioController.isHeatmapEnabled.toggle()
                }
                Button(
                    drawioController.isWalkthroughActive
                        ? L10n.t("退出演示", "Exit Walkthrough")
                        : L10n.t("演示流程", "Start Walkthrough")
                ) {
                    if drawioController.isWalkthroughActive {
                        drawioController.stopWalkthrough()
                    } else {
                        drawioController.startWalkthrough { step in
                            if let id = step.noteId, drawioStore.containsActiveNote(id: id) {
                                drawioStore.splitStudioNoteId = id
                            }
                        }
                    }
                }
                Button(
                    drawioController.showCanvasGrid
                        ? L10n.t("隐藏网格", "Hide Grid")
                        : L10n.t("显示网格", "Show Grid")
                ) {
                    drawioController.toggleCanvasGrid()
                }
                Menu(L10n.t("导出", "Export")) {
                    Button(L10n.t("节点流图 (.drawio)…", "Node Flow (.drawio)…")) { drawioController.performCommand("exportDrawio") }
                    Button("SVG…") { drawioController.performCommand("exportSvg") }
                    Button("PDF…") { drawioController.performCommand("exportPdf") }
                    Button("PNG…") { drawioController.exportRetinaPNG(scale: 2, transparent: false) }
                    Button(L10n.t("生成综合笔记", "Synthesize to Note")) { drawioStore.requestSynthesizeDiagramToNote() }
                }
                Button(L10n.t("为未绑定形状创建笔记", "Create Notes for Unbound Shapes")) { drawioStore.batchBindUnboundNodesOnActiveCanvas() }
            case .topology:
                EmptyView()
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("更多画布操作", "More Canvas Actions"))
    }

    private func beginRename() {
        guard activeCanvasId != nil else { return }
        titleDraft = activeTitle
        isEditingTitle = true
    }

    private func refreshRelatedCanvases() {
        guard isWorkspaceActive, activeMode != .topology, let id = activeCanvasId else {
            relatedCanvases = []
            return
        }
        let kind: CrossLinkEntityKind = activeMode == .mindMap ? .mindMap : .drawioDiagram
        let otherKind: CrossLinkEntityKind = activeMode == .mindMap ? .drawioDiagram : .mindMap
        let links = (try? mindMapStore.crossLinkRepository?.resolvedBacklinks(for: kind, id: id)) ?? []
        relatedCanvases = links.filter { $0.counterpart.kind == otherKind }
    }

    // MARK: - Pad Note Topology Host (Merged Obsidian Knowledge Graph)

    @ViewBuilder
    private var topologyGraphCanvas: some View {
        PreparedReadableNotesFeatureView(appState: appState) { featureNotes in
            KnowledgeGraphView(
                notes: featureNotes,
                folders: sidebarStore.snapshot.folders,
                links: appState.allLinks,
                selectedNoteId: sidebarStore.selectedNoteId,
                isMiniMode: false,
                showsTopControlsBar: false,
                crossLinks: appState.cachedCrossLinks,
                externalFolderFilter: $sidebarStore.highlightedGraphFolderId,
                session: graphSession,
                crossLinkRepository: appState.crossLinkRepository,
                onSelectNote: { noteId in
                    appState.navigateToNote(id: noteId)
                },
                onConnectNotes: { sourceId, targetId in
                    appState.connectNotes(sourceId: sourceId, targetId: targetId)
                },
                onDisconnectNotes: { sourceId, targetId in
                    appState.disconnectNotes(sourceId: sourceId, targetId: targetId)
                },
                onCreateNote: { title in
                    appState.createNoteForDiagram(title: title)
                },
                onRenameNote: { noteId, newTitle in
                    appState.renameNoteForDiagram(noteId: noteId, newTitle: newTitle)
                },
                onDeleteNote: { noteId in
                    appState.deleteNote(noteId: noteId)
                },
                onMoveNoteToFolder: { noteId, folderId in
                    appState.moveNote(noteId: noteId, toFolder: folderId)
                },
                onOpenCrossLink: { endpoint in
                    appState.openEntityURI(AexusEntityURI(kind: endpoint.kind, entityId: endpoint.entityId, subId: endpoint.subId))
                },
                notePreviewBuilder: { noteId, onSwitchPreviewNote, onClosePreview in
                    AnyView(
                        CanvasNotePreviewHostView(
                            appState: appState,
                            noteId: noteId,
                            externalCommandController: graphPreviewCommandController,
                            onSwitchPreviewNote: { nextId in
                                onGraphPreviewNoteChanged?(nextId)
                                onSwitchPreviewNote(nextId)
                            },
                            onClosePreview: {
                                onGraphPreviewNoteChanged?(nil)
                                onClosePreview()
                            }
                        )
                        .onAppear { onGraphPreviewNoteChanged?(noteId) }
                        .onDisappear { onGraphPreviewNoteChanged?(nil) }
                    )
                },
                onDismissNotePreview: {
                    onGraphPreviewNoteChanged?(nil)
                    appState.flushPendingSaves()
                }
            )
        }
    }

    // MARK: - Live Bidirectional `AexusCanvasDSL` Code Panel

    private func liveDSLCodePanel(mode: VisualCanvasMode) -> some View {
        let accent: Color = (mode == .mindMap) ? sidebarStore.accessibleAccentColor : Color(hex: "#0284C7")
        let errorCount = dslDiagnostics.filter { $0.severity == .error }.count

        return VStack(spacing: 0) {
            // Header
            HStack(spacing: 5) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Canvas DSL")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if isDSLDirty {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .help(L10n.t("DSL 代码已修改，尚未应用到画布", "DSL modified, not yet applied"))
                }

                Spacer(minLength: 4)

                Menu {
                    ForEach(AexusCanvasDSL.availableTemplates()) { tpl in
                        Button {
                            loadDSLTemplate(tpl)
                        } label: {
                            let kindTag = tpl.kind == .mindmap ? L10n.t("导图", "Mind Map") : L10n.t("流图", "Node Flow")
                            Label("\(tpl.rawValue) (\(kindTag))", systemImage: tpl.kind == .mindmap ? "arrow.triangle.branch" : "flowchart")
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 10.5))
                        Text(L10n.t("模板 (9)", "Templates (9)"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .mindMapPointingHand()
                .help(L10n.t("载入 9 套内置 AexusCanvasDSL 模板", "Load built-in AexusCanvasDSL templates"))

                Button {
                    refreshDSLFromActiveCanvas(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .mindMapPointingHand()
                .help(L10n.t("从当前画布刷新 DSL", "Refresh DSL from active canvas"))

                Button {
                    withAnimation(MindMapStudioMotion.panelSpring) {
                        sidebarStore.isVisualCanvasDSLPaneVisible = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .mindMapPointingHand()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(AppleNotesTheme.sidebarBackground)

            HairlineDivider(axis: .horizontal)

            if hasNewCanvasChangesChip {
                HStack(spacing: 6) {
                    Text(L10n.t("画布有新更改", "Canvas has new changes"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.orange)
                    Spacer()
                    Button(L10n.t("点击刷新", "Refresh")) {
                        refreshDSLFromActiveCanvas(force: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.orange.opacity(0.10))
                HairlineDivider(axis: .horizontal)
            }

            // Code Editor
            TextEditor(text: Binding(
                get: { dslText },
                set: { next in
                    dslText = next
                    isDSLDirty = true
                    scheduleLiveDSLParse(next)
                }
            ))
            .font(.system(size: 11.5, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppleNotesTheme.editorBackground)

            // Diagnostics Strip
            if !dslDiagnostics.isEmpty {
                HairlineDivider(axis: .horizontal)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(dslDiagnostics.prefix(8).enumerated()), id: \.offset) { _, diag in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: diag.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(diag.severity == .error ? Color.red : Color.orange)
                                Text(L10n.t("第 \(diag.line):\(diag.column) 行: \(diag.message)", "Line \(diag.line):\(diag.column): \(diag.message)"))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(AppleNotesTheme.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 84)
                .background((errorCount > 0 ? Color.red : Color.orange).opacity(0.08))
            }

            HairlineDivider(axis: .horizontal)

            // Action Bar
            HStack(spacing: 6) {
                Button {
                    applyDSLToActiveCanvas(mode: mode)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10))
                        Text(L10n.t("应用到画布", "Apply to Canvas"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(errorCount > 0 ? Color.gray : accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(errorCount > 0)
                .mindMapPointingHand()

                Spacer(minLength: 4)

                Menu {
                    Button(L10n.t("复制 DSL 代码", "Copy DSL Code")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(dslText, forType: .string)
                        appState.showToast(L10n.t("已复制 AexusCanvasDSL 代码", "Copied AexusCanvasDSL"), icon: "doc.on.doc")
                    }
                    Button(L10n.t("复制渲染 SVG", "Copy Rendered SVG")) {
                        if case .success(let doc) = AexusCanvasDSL.parse(dslText) {
                            let svg = AexusCanvasDSL.renderSVG(doc, isDark: isDarkAppearance)
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(svg, forType: .string)
                            appState.showToast(L10n.t("已复制 DSL 矢量 SVG", "Copied Vector SVG"), icon: "photo.artframe")
                        }
                    }
                    Divider()
                    Button(L10n.t("导出 .aexuscanvas 文件…", "Export .aexuscanvas File…")) {
                        exportDSLPayload(ext: "aexuscanvas", content: dslText)
                    }
                    Button(L10n.t("导出 SVG 文件…", "Export SVG File…")) {
                        if case .success(let doc) = AexusCanvasDSL.parse(dslText) {
                            let svg = AexusCanvasDSL.renderSVG(doc, isDark: isDarkAppearance)
                            exportDSLPayload(ext: "svg", content: svg)
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 11))
                        Text(L10n.t("导出", "Export"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .mindMapPointingHand()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(AppleNotesTheme.sidebarBackground)
        }
        .background(AppleNotesTheme.sidebarBackground)
    }

    // MARK: - Actions & Lifecycle Helpers

    private func triggerCrossCanvasConvert(mode: VisualCanvasMode) {
        switch mode {
        case .mindMap:
            if let doc = mindMapStore.activeDocument {
                _ = VisualCanvasBridgeService.convertMindMapToDiagram(
                    mindMap: doc,
                    appState: appState,
                    isDark: isDarkAppearance
                )
            }
        case .diagram:
            if let diag = drawioStore.activeDiagram {
                VisualCanvasBridgeService.convertDiagramToMindMap(
                    diagramId: diag.id,
                    appState: appState
                )
            }
        case .topology:
            break
        }
    }

    private func refreshDSLFromActiveCanvas(force: Bool) {
        guard force || !isDSLDirty else { return }
        switch activeMode {
        case .mindMap:
            dslText = mindMapStore.exportDSL()
        case .diagram:
            dslText = drawioStore.exportDSL()
        case .topology:
            return
        }
        isDSLDirty = false
        hasNewCanvasChangesChip = false
        validateDSLTextImmediately(dslText)
    }

    private func loadDSLTemplate(_ tpl: CanvasDSLBuiltInTemplate) {
        if case .success(let source) = AexusCanvasDSL.templateSource(tpl.rawValue) {
            dslText = source
            isDSLDirty = true
            validateDSLTextImmediately(source)
        }
    }

    private func scheduleLiveDSLParse(_ text: String) {
        dslParseTask?.cancel()
        dslParseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            validateDSLTextImmediately(text)
        }
    }

    private func validateDSLTextImmediately(_ text: String) {
        switch AexusCanvasDSL.parse(text) {
        case .success:
            dslDiagnostics = []
        case .failure(let diags):
            dslDiagnostics = diags
        }
    }

    private func applyDSLToActiveCanvas(mode: VisualCanvasMode) {
        switch mode {
        case .mindMap:
            switch mindMapStore.applyDSL(dslText) {
            case .success:
                dslDiagnostics = []
                isDSLDirty = false
                hasNewCanvasChangesChip = false
            case .failure(let diags):
                dslDiagnostics = diags
            }
        case .diagram:
            switch drawioStore.applyDSL(dslText, isDark: isDarkAppearance) {
            case .success:
                dslDiagnostics = []
                isDSLDirty = false
                hasNewCanvasChangesChip = false
            case .failure(let diags):
                dslDiagnostics = diags
            }
        case .topology:
            break
        }
    }

    private func exportDSLPayload(ext: String, content: String) {
        let panel = NSSavePanel()
        let baseName = activeTitle.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(baseName.isEmpty ? "canvas" : baseName).\(ext)"
        if panel.runModal() == .OK, let url = panel.url {
            try? content.data(using: .utf8)?.write(to: url)
            appState.showToast(L10n.t("已导出 \(url.lastPathComponent)", "Exported \(url.lastPathComponent)"), icon: "square.and.arrow.up")
        }
    }

    private func switchMode(to target: VisualCanvasMode) {
        guard activeMode != target else { return }
        appState.switchVisualCanvasSubMode(target.subMode)
    }

    private func bootstrapActiveEngine(for mode: VisualCanvasMode) {
        switch mode {
        case .mindMap:
            mindMapStore.bootstrapIfNeeded()
        case .diagram:
            drawioStore.bootstrapIfNeeded()
        case .topology:
            break
        }
    }

    private func wireMindMapBridgeIfNeeded() {
        mindMapStore.onConvertMindMapToDiagram = { [weak appState] doc in
            guard let appState else { return }
            _ = VisualCanvasBridgeService.convertMindMapToDiagram(
                mindMap: doc,
                appState: appState,
                isDark: appState.resolvedIsDarkAppearance
            )
        }
    }

    private func commitHeaderRename(mode: VisualCanvasMode) {
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingTitle = false
        guard !trimmed.isEmpty else { return }
        switch mode {
        case .mindMap:
            if let doc = mindMapStore.activeDocument {
                mindMapStore.renameDocument(id: doc.id, newTitle: trimmed)
            }
        case .diagram:
            if let diag = drawioStore.activeDiagram {
                drawioStore.renameDiagram(id: diag.id, newTitle: trimmed)
            }
        case .topology:
            break
        }
    }
}

// MARK: - Convenience Host Wrapper (`VisualCanvasStudioHostView`)

public struct VisualCanvasStudioHostView: View {
    @ObservedObject public var appState: AppState
    public let isWorkspaceActive: Bool

    public init(appState: AppState, isWorkspaceActive: Bool = true) {
        self.appState = appState
        self.isWorkspaceActive = isWorkspaceActive
    }

    public var body: some View {
        VisualCanvasStudioView(appState: appState, isWorkspaceActive: isWorkspaceActive)
    }
}
