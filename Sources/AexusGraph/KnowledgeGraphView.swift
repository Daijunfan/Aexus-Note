import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Diagram Zoom Notification Bridge (⌘+ / ⌘- / ⌘0)

/// Keyboard zoom action routed to the active Draw.io Flow Diagram when Graph view is focused.
public enum DiagramZoomCommand: String, Sendable {
    case zoomIn
    case zoomOut
    case reset
}

public extension Notification.Name {
    static let aexusDiagramZoomCommand = Notification.Name("com.aexus.notes.diagramZoomCommand")
}

// MARK: - Graph & Draw.io Diagram Controller

/// Drives graph construction, deterministic draw.io layered layout (LR & TB), orthogonal edge routing,
/// and legacy physics strategies for backwards compatibility.
@MainActor
final class KnowledgeGraphController: ObservableObject {
    @Published var graph: KnowledgeGraph = KnowledgeGraph()
    @Published var routedEdges: [RoutedDiagramEdge] = []
    @Published var viewport: GraphViewportTransform = GraphViewportTransform()
    @Published var isSimulating: Bool = false
    @Published var hoveredNodeId: UUID?
    @Published var draggingNodeId: UUID?
    @Published var focusedNodeId: UUID?
    @Published var activeVisualizationMode: GraphVisualizationMode = .flowLeftToRight
    @Published var mindmapParentByNodeId: [UUID: UUID] = [:]
    @Published var diagramBackEdgeIds: Set<String> = []
    @Published var snapToGrid: Bool = true

    private var flowLayout: DiagramFlowLayout
    private var forceLayout: ForceDirectedGraphLayout
    private var radialLayout: RadialLocalGraphLayout
    private var mindmapLayout: MindmapPreviewLayout
    private var simulationTask: Task<Void, Never>?
    private var currentCanvasSize: CGSize = CGSize(width: 960, height: 640)
    private var lastCenterNoteId: UUID?
    private var isMiniMode: Bool = false
    private var hasDoneInitialFit: Bool = false
    private var lastFlowDirection: DiagramFlowDirection = .leftToRight

    init(isMiniMode: Bool = false) {
        self.isMiniMode = isMiniMode
        let initialBounds = isMiniMode ? CGSize(width: 260, height: 180) : CGSize(width: 960, height: 640)
        self.flowLayout = DiagramFlowLayout(
            direction: .leftToRight,
            bounds: initialBounds,
            metrics: DiagramCardMetrics.metrics(for: isMiniMode)
        )
        self.forceLayout = ForceDirectedGraphLayout(
            bounds: initialBounds,
            configuration: isMiniMode ? .mini : ForceLayoutConfiguration()
        )
        self.radialLayout = RadialLocalGraphLayout(bounds: initialBounds)
        self.mindmapLayout = MindmapPreviewLayout(bounds: initialBounds)
    }

    deinit {
        simulationTask?.cancel()
    }

    var activeCardMetrics: DiagramCardMetrics {
        DiagramCardMetrics.metrics(for: isMiniMode)
    }

    func stopSimulation() {
        simulationTask?.cancel()
        simulationTask = nil
        isSimulating = false
    }

    func updateCanvasSize(_ newSize: CGSize) {
        guard newSize.width > 40, newSize.height > 40 else { return }
        let deltaW = abs(newSize.width - currentCanvasSize.width)
        let deltaH = abs(newSize.height - currentCanvasSize.height)
        guard deltaW > 4 || deltaH > 4 else { return }
        currentCanvasSize = newSize
        flowLayout.bounds = newSize
        forceLayout.bounds = newSize
        radialLayout.bounds = newSize
        mindmapLayout.bounds = newSize
        if !graph.isEmpty && (isMiniMode || !hasDoneInitialFit) {
            fitToViewport(padding: isMiniMode ? 20 : 64)
            hasDoneInitialFit = true
        }
    }

    /// Rebuilds the graph with current filters and executes deterministic draw.io layout & orthogonal routing.
    func rebuild(
        notes: [Note],
        folders: [Folder],
        links: [NoteLink],
        selectedNoteId: UUID?,
        isLocalScope: Bool,
        localDepth: Int,
        includeSharedTagEdges: Bool,
        folderFilterId: UUID?,
        searchQuery: String,
        visualizationMode: GraphVisualizationMode,
        preservePositions: Bool = true,
        fitCamera: Bool = true
    ) {
        let directionChanged = visualizationMode.flowDirection != nil && visualizationMode.flowDirection != lastFlowDirection
        let effectivePreserve = preservePositions && !directionChanged

        let previousById: [UUID: (position: CGPoint, isFixed: Bool)] = effectivePreserve
            ? Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, ($0.position, $0.isFixed)) })
            : [:]

        activeVisualizationMode = visualizationMode
        if let dir = visualizationMode.flowDirection {
            lastFlowDirection = dir
        }
        lastCenterNoteId = selectedNoteId

        let fullGraph = KnowledgeGraph.build(
            notes: notes,
            folders: folders,
            links: links,
            includeSharedTagEdges: includeSharedTagEdges,
            includeDeletedNotes: false,
            folderFilterId: isMiniMode ? nil : folderFilterId,
            searchQuery: isMiniMode ? "" : searchQuery
        )

        var workingGraph: KnowledgeGraph
        if isMiniMode {
            if let centerId = selectedNoteId, fullGraph.node(for: centerId) != nil {
                var extracted = fullGraph.extractLocalSubgraph(centerNoteId: centerId, depth: 1)
                if extracted.nodes.count <= 1 && !includeSharedTagEdges {
                    let tagEnriched = KnowledgeGraph.build(
                        notes: notes,
                        folders: folders,
                        links: links,
                        includeSharedTagEdges: true,
                        includeDeletedNotes: false
                    )
                    let tagLocal = tagEnriched.extractLocalSubgraph(centerNoteId: centerId, depth: 1)
                    if tagLocal.nodes.count > 1 {
                        extracted = tagLocal
                    }
                }
                workingGraph = extracted
            } else {
                workingGraph = KnowledgeGraph()
            }
        } else if isLocalScope {
            if let centerId = selectedNoteId, fullGraph.node(for: centerId) != nil {
                workingGraph = fullGraph.extractLocalSubgraph(centerNoteId: centerId, depth: localDepth)
            } else if let fallbackHub = fullGraph.nodes.max(by: { $0.degree < $1.degree }) {
                workingGraph = fullGraph.extractLocalSubgraph(centerNoteId: fallbackHub.id, depth: localDepth)
            } else {
                workingGraph = KnowledgeGraph()
            }
        } else {
            workingGraph = fullGraph
        }

        if effectivePreserve && !previousById.isEmpty {
            for idx in workingGraph.nodes.indices {
                if let prev = previousById[workingGraph.nodes[idx].id] {
                    workingGraph.nodes[idx].position = prev.position
                    workingGraph.nodes[idx].isFixed = prev.isFixed
                }
            }
        }

        let effectiveSize = currentCanvasSize
        switch visualizationMode {
        case .flowLeftToRight, .flowTopToBottom:
            stopSimulation()
            mindmapParentByNodeId = [:]
            let dir = visualizationMode.flowDirection ?? .leftToRight
            flowLayout.direction = dir
            flowLayout.metrics = activeCardMetrics
            flowLayout.prepare(
                graph: &workingGraph,
                centerNoteId: selectedNoteId,
                in: effectiveSize,
                preserveFixedPositions: effectivePreserve
            )
            _ = flowLayout.step(graph: &workingGraph, iterations: 1)
            diagramBackEdgeIds = flowLayout.backEdgeIds
            routedEdges = DiagramEdgeRouter.routeEdges(
                graph: workingGraph,
                direction: dir,
                cardSize: activeCardMetrics.cardSize,
                backEdgeIds: diagramBackEdgeIds
            )

        case .forceGraph:
            mindmapParentByNodeId = [:]
            diagramBackEdgeIds = []
            routedEdges = []
            forceLayout.prepare(
                graph: &workingGraph,
                centerNoteId: selectedNoteId,
                in: effectiveSize,
                preserveExistingPositions: effectivePreserve && !previousById.isEmpty
            )
            let preSteps = effectivePreserve && !previousById.isEmpty ? 12 : (isMiniMode ? 55 : 65)
            _ = forceLayout.step(graph: &workingGraph, iterations: preSteps)

        case .radialLocal:
            mindmapParentByNodeId = [:]
            diagramBackEdgeIds = []
            routedEdges = []
            forceLayout.prepare(
                graph: &workingGraph,
                centerNoteId: selectedNoteId,
                in: effectiveSize,
                preserveExistingPositions: true
            )
            radialLayout.prepare(graph: &workingGraph, centerNoteId: selectedNoteId, in: effectiveSize)
            _ = radialLayout.step(graph: &workingGraph, iterations: effectivePreserve ? 3 : 22)

        case .mindmapReady:
            diagramBackEdgeIds = []
            routedEdges = []
            forceLayout.prepare(
                graph: &workingGraph,
                centerNoteId: selectedNoteId,
                in: effectiveSize,
                preserveExistingPositions: true
            )
            mindmapLayout.prepare(graph: &workingGraph, centerNoteId: selectedNoteId, in: effectiveSize)
            mindmapParentByNodeId = mindmapLayout.parentByNodeId
            _ = mindmapLayout.step(graph: &workingGraph, iterations: effectivePreserve ? 3 : 24)
        }

        graph = workingGraph
        if let hovered = hoveredNodeId, graph.node(for: hovered) == nil {
            hoveredNodeId = nil
        }
        if let focused = focusedNodeId, graph.node(for: focused) == nil {
            focusedNodeId = nil
        }
        if fitCamera || isMiniMode || !hasDoneInitialFit {
            fitToViewport(padding: isMiniMode ? 20 : 64)
            if !workingGraph.isEmpty {
                hasDoneInitialFit = true
            }
        }
        if !visualizationMode.isDiagramFlowMode {
            startAnimationLoop()
        }
    }

    /// Re-runs pristine auto-layout (clearing any manually dragged card overrides) and fits the viewport.
    func resetAndReheat(centerNoteId: UUID?) {
        guard !graph.isEmpty else { return }
        for i in graph.nodes.indices {
            graph.nodes[i].isFixed = false
            graph.nodes[i].position = .zero
            graph.nodes[i].velocity = .zero
        }
        switch activeVisualizationMode {
        case .flowLeftToRight, .flowTopToBottom:
            stopSimulation()
            let dir = activeVisualizationMode.flowDirection ?? .leftToRight
            flowLayout.direction = dir
            flowLayout.metrics = activeCardMetrics
            flowLayout.prepare(
                graph: &graph,
                centerNoteId: centerNoteId ?? lastCenterNoteId,
                in: currentCanvasSize,
                preserveFixedPositions: false
            )
            _ = flowLayout.step(graph: &graph, iterations: 1)
            diagramBackEdgeIds = flowLayout.backEdgeIds
            recomputeDiagramRoutes()
            fitToViewport(padding: isMiniMode ? 20 : 64)

        case .forceGraph:
            forceLayout.prepare(
                graph: &graph,
                centerNoteId: centerNoteId ?? lastCenterNoteId,
                in: currentCanvasSize,
                preserveExistingPositions: false
            )
            _ = forceLayout.step(graph: &graph, iterations: 28)
            forceLayout.reheat(alpha: 0.95)
            fitToViewport(padding: isMiniMode ? 24 : 56)
            startAnimationLoop()

        case .radialLocal:
            radialLayout.prepare(graph: &graph, centerNoteId: centerNoteId ?? lastCenterNoteId, in: currentCanvasSize)
            radialLayout.reheat(alpha: 0.95)
            _ = radialLayout.step(graph: &graph, iterations: 4)
            fitToViewport(padding: isMiniMode ? 24 : 56)
            startAnimationLoop()

        case .mindmapReady:
            mindmapLayout.prepare(graph: &graph, centerNoteId: centerNoteId ?? lastCenterNoteId, in: currentCanvasSize)
            mindmapParentByNodeId = mindmapLayout.parentByNodeId
            mindmapLayout.reheat(alpha: 0.95)
            _ = mindmapLayout.step(graph: &graph, iterations: 4)
            fitToViewport(padding: isMiniMode ? 24 : 56)
            startAnimationLoop()
        }
    }

    func resetSingleCardPosition(_ nodeId: UUID) {
        guard let idx = graph.indexOfNode(nodeId), activeVisualizationMode.isDiagramFlowMode else { return }
        graph.nodes[idx].isFixed = false
        let dir = activeVisualizationMode.flowDirection ?? .leftToRight
        flowLayout.direction = dir
        flowLayout.metrics = activeCardMetrics
        flowLayout.prepare(
            graph: &graph,
            centerNoteId: lastCenterNoteId,
            in: currentCanvasSize,
            preserveFixedPositions: true
        )
        _ = flowLayout.step(graph: &graph, iterations: 1)
        diagramBackEdgeIds = flowLayout.backEdgeIds
        recomputeDiagramRoutes()
    }

    func fitToViewport(padding: CGFloat = 60) {
        if activeVisualizationMode.isDiagramFlowMode {
            viewport = GraphViewportTransform.fit(
                nodes: graph.nodes,
                in: currentCanvasSize,
                padding: padding,
                cardSize: activeCardMetrics.cardSize
            )
        } else {
            viewport = GraphViewportTransform.fit(nodes: graph.nodes, in: currentCanvasSize, padding: padding)
        }
    }

    func centerCamera(on nodeId: UUID) {
        guard let node = graph.node(for: nodeId) else { return }
        let viewCenterX = currentCanvasSize.width * 0.5
        let viewCenterY = currentCanvasSize.height * 0.5
        let targetZoom: CGFloat
        if activeVisualizationMode.isDiagramFlowMode {
            targetZoom = max(viewport.zoomScale, isMiniMode ? 0.85 : 0.95)
        } else {
            targetZoom = max(viewport.zoomScale, isMiniMode ? 1.0 : 1.15)
        }
        viewport.zoomScale = GraphViewportTransform.clampedZoom(targetZoom)
        viewport.panOffset = CGSize(
            width: (viewCenterX - node.position.x) * viewport.zoomScale,
            height: (viewCenterY - node.position.y) * viewport.zoomScale
        )
    }

    func applyKeyboardZoom(_ command: DiagramZoomCommand) {
        guard !graph.isEmpty else { return }
        let center = CGPoint(x: currentCanvasSize.width * 0.5, y: currentCanvasSize.height * 0.5)
        switch command {
        case .zoomIn:
            viewport.zoom(by: 1.18, around: center, viewportSize: currentCanvasSize)
        case .zoomOut:
            viewport.zoom(by: 1.0 / 1.18, around: center, viewportSize: currentCanvasSize)
        case .reset:
            fitToViewport(padding: isMiniMode ? 20 : 64)
        }
    }

    func beginDraggingNode(_ nodeId: UUID) {
        guard let idx = graph.indexOfNode(nodeId) else { return }
        draggingNodeId = nodeId
        graph.nodes[idx].isFixed = true
        graph.nodes[idx].velocity = .zero
        if activeVisualizationMode == .forceGraph {
            forceLayout.reheat(alpha: 0.45)
            startAnimationLoop()
        }
    }

    func updateDraggingNode(_ nodeId: UUID, toScreenPoint screenPoint: CGPoint) {
        guard let idx = graph.indexOfNode(nodeId) else { return }
        let worldPoint = viewport.screenToWorld(screenPoint, viewportSize: currentCanvasSize)
        if worldPoint.x.isFinite && worldPoint.y.isFinite {
            let finalPoint = (activeVisualizationMode.isDiagramFlowMode && snapToGrid)
                ? DiagramFlowLayout.snapPoint(worldPoint, step: activeCardMetrics.gridSnapStep)
                : worldPoint
            graph.nodes[idx].position = finalPoint
            graph.nodes[idx].velocity = .zero
            if activeVisualizationMode.isDiagramFlowMode {
                recomputeDiagramRoutes()
            }
        }
        if activeVisualizationMode == .forceGraph && !isSimulating {
            forceLayout.reheat(alpha: 0.35)
            startAnimationLoop()
        }
    }

    func updateDraggingCard(_ nodeId: UUID, fromWorldStart startWorld: CGPoint, screenTranslation: CGSize) {
        guard let idx = graph.indexOfNode(nodeId) else { return }
        let safeZoom = max(GraphViewportTransform.minZoom, viewport.zoomScale)
        let rawWorld = CGPoint(
            x: startWorld.x + screenTranslation.width / safeZoom,
            y: startWorld.y + screenTranslation.height / safeZoom
        )
        guard rawWorld.x.isFinite && rawWorld.y.isFinite else { return }
        let finalPoint = snapToGrid
            ? DiagramFlowLayout.snapPoint(rawWorld, step: activeCardMetrics.gridSnapStep)
            : rawWorld
        graph.nodes[idx].position = finalPoint
        graph.nodes[idx].velocity = .zero
        recomputeDiagramRoutes()
    }

    func endDraggingNode(_ nodeId: UUID, keepPinned: Bool = false) {
        if let idx = graph.indexOfNode(nodeId) {
            graph.nodes[idx].isFixed = activeVisualizationMode.isDiagramFlowMode ? true : keepPinned
        }
        draggingNodeId = nil
        if activeVisualizationMode.isDiagramFlowMode {
            recomputeDiagramRoutes()
        } else if activeVisualizationMode == .forceGraph {
            forceLayout.reheat(alpha: 0.30)
            startAnimationLoop()
        }
    }

    private func recomputeDiagramRoutes() {
        guard let dir = activeVisualizationMode.flowDirection else { return }
        routedEdges = DiagramEdgeRouter.routeEdges(
            graph: graph,
            direction: dir,
            cardSize: activeCardMetrics.cardSize,
            backEdgeIds: diagramBackEdgeIds
        )
    }

    func startAnimationLoop() {
        simulationTask?.cancel()
        guard !graph.isEmpty, !activeVisualizationMode.isDiagramFlowMode else {
            isSimulating = false
            return
        }
        isSimulating = true

        simulationTask = Task { [weak self] in
            var frames = 0
            let maxFrames = 320
            while !Task.isCancelled && frames < maxFrames {
                guard let self else { return }
                let energy = self.stepSingleFrame()
                frames += 1

                let settled: Bool
                switch self.activeVisualizationMode {
                case .flowLeftToRight, .flowTopToBottom:
                    settled = true
                case .forceGraph:
                    settled = self.forceLayout.isSettled(energy: energy) && self.draggingNodeId == nil
                case .radialLocal:
                    settled = self.radialLayout.isSettled(energy: energy)
                case .mindmapReady:
                    settled = self.mindmapLayout.isSettled(energy: energy)
                }

                if settled { break }
                do {
                    try await Task.sleep(nanoseconds: 16_666_667)
                } catch {
                    break
                }
            }
            if let self, !Task.isCancelled {
                self.isSimulating = false
            }
        }
    }

    private func stepSingleFrame() -> Double {
        var nextGraph = graph
        let energy: Double
        switch activeVisualizationMode {
        case .flowLeftToRight, .flowTopToBottom:
            energy = 0.0
        case .forceGraph:
            energy = forceLayout.step(graph: &nextGraph, iterations: 1)
        case .radialLocal:
            energy = radialLayout.step(graph: &nextGraph, iterations: 1)
        case .mindmapReady:
            energy = mindmapLayout.step(graph: &nextGraph, iterations: 1)
        }
        graph = nextGraph
        return energy
    }
}

// MARK: - KnowledgeGraphView (Draw.io-Style Notes Flow Diagram Canvas)

/// Interactive draw.io-style Notes Flow Diagram canvas supporting Left → Right and Top → Down layouts,
/// structured note cards with spotlight focus, orthogonal Manhattan connectors, edge pill labels, and live card dragging.
public struct KnowledgeGraphView: View {
    public let notes: [Note]
    public let folders: [Folder]
    public let links: [NoteLink]
    public let selectedNoteId: UUID?
    public let isMiniMode: Bool
    public let onSelectNote: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var controller: KnowledgeGraphController

    // Draw.io toolbar controls
    @State private var flowDirection: DiagramFlowDirection = .leftToRight
    @State private var isLocalScope: Bool = false
    @State private var localDepth: Int = 1
    @State private var includeSharedTagEdges: Bool = false
    @State private var folderFilterId: UUID? = nil
    @State private var searchQuery: String = ""
    @AppStorage("aexus.diagramCanvasTheme") private var canvasThemeRaw: String = DiagramCanvasThemeMode.auto.rawValue

    // Gesture scratch state
    @State private var canvasSize: CGSize = CGSize(width: 960, height: 640)
    @State private var panStartOffset: CGSize?
    @State private var magnificationStartZoom: CGFloat?
    @State private var activeCardDragStartWorld: CGPoint?
    @State private var isHoveringMiniCanvas: Bool = false

    public init(
        notes: [Note],
        folders: [Folder],
        links: [NoteLink],
        selectedNoteId: UUID?,
        isMiniMode: Bool = false,
        onSelectNote: @escaping (UUID) -> Void
    ) {
        self.notes = notes
        self.folders = folders
        self.links = links
        self.selectedNoteId = selectedNoteId
        self.isMiniMode = isMiniMode
        self.onSelectNote = onSelectNote
        _controller = StateObject(wrappedValue: KnowledgeGraphController(isMiniMode: isMiniMode))
    }

    private var canvasThemeMode: DiagramCanvasThemeMode {
        DiagramCanvasThemeMode(rawValue: canvasThemeRaw) ?? .auto
    }

    private var resolvedPalette: DiagramCanvasPalette {
        if isMiniMode {
            return DiagramCanvasPalette.palette(isDark: colorScheme == .dark)
        }
        return DiagramCanvasPalette.palette(isDark: canvasThemeMode.resolvesDark(for: colorScheme))
    }

    private var dataSignature: Int {
        var hasher = Hasher()
        hasher.combine(notes.count)
        for note in notes {
            hasher.combine(note.id)
            hasher.combine(note.title)
            hasher.combine(note.snippet)
            hasher.combine(note.wordCount)
            hasher.combine(note.folderId)
            hasher.combine(note.isDeleted)
            hasher.combine(note.isLocked)
            hasher.combine(note.isPinned)
            hasher.combine(note.tags)
            hasher.combine(note.hasChecklist)
        }
        hasher.combine(links.count)
        for link in links {
            hasher.combine(link.sourceNoteId)
            hasher.combine(link.targetNoteId)
            hasher.combine(link.targetTitle)
            hasher.combine(link.contextSnippet)
        }
        hasher.combine(folders.count)
        for folder in folders {
            hasher.combine(folder.id)
            hasher.combine(folder.colorHex)
            hasher.combine(folder.name)
        }
        return hasher.finalize()
    }

    private var scopeAndFilterSignature: Int {
        var hasher = Hasher()
        hasher.combine(flowDirection)
        hasher.combine(isLocalScope)
        hasher.combine(localDepth)
        hasher.combine(includeSharedTagEdges)
        hasher.combine(folderFilterId)
        hasher.combine(searchQuery)
        return hasher.finalize()
    }

    public var body: some View {
        let palette = resolvedPalette

        VStack(spacing: 0) {
            if !isMiniMode {
                fullModeToolbar(palette: palette)
                Rectangle()
                    .fill(palette.hudBorder)
                    .frame(height: 0.75)
            }

            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    if !isMiniMode {
                        palette.canvasBackground
                    }

                    if controller.graph.isEmpty {
                        emptyGraphOverlay(palette: palette)
                    } else {
                        interactiveDiagramCanvas(size: size, palette: palette)
                    }

                    if !isMiniMode {
                        fullModeHUD(size: size, palette: palette)
                    } else {
                        miniModeHUD(palette: palette)
                    }
                }
                .clipped()
                .onAppear {
                    canvasSize = size
                    controller.updateCanvasSize(size)
                    triggerRebuild(preservePositions: false, fitCamera: true)
                }
                .onChange(of: size) { _, newSize in
                    canvasSize = newSize
                    controller.updateCanvasSize(newSize)
                }
                .onChange(of: dataSignature) { _, _ in
                    triggerRebuild(preservePositions: true, fitCamera: isMiniMode)
                }
                .onChange(of: scopeAndFilterSignature) { _, _ in
                    triggerRebuild(preservePositions: true, fitCamera: true)
                }
                .onChange(of: selectedNoteId) { _, newId in
                    if isMiniMode || isLocalScope {
                        triggerRebuild(preservePositions: true, fitCamera: true)
                    } else if let newId, controller.graph.node(for: newId) != nil {
                        controller.focusedNodeId = newId
                        controller.centerCamera(on: newId)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .aexusDiagramZoomCommand)) { notification in
                    guard !isMiniMode,
                          let raw = notification.object as? String,
                          let cmd = DiagramZoomCommand(rawValue: raw) else {
                        return
                    }
                    controller.applyKeyboardZoom(cmd)
                }
                .onDisappear {
                    controller.stopSimulation()
                }
                .background {
                    if !isMiniMode {
                        GraphScrollWheelMonitor { deltaX, deltaY, isPreciseTrackpad, isCommandPressed, localPoint in
                            guard !controller.graph.isEmpty else { return }
                            if isPreciseTrackpad && !isCommandPressed {
                                // Smooth Figma / draw.io 2-finger trackpad panning with native macOS inertia
                                controller.viewport.panOffset.width += deltaX
                                controller.viewport.panOffset.height += deltaY
                            } else if isPreciseTrackpad && isCommandPressed {
                                // Smooth cursor-anchored ⌘+scroll zoom
                                let factor = max(0.86, min(1.16, exp(deltaY * 0.0085)))
                                controller.viewport.zoom(by: factor, around: localPoint, viewportSize: size)
                            } else {
                                // Classic discrete mouse wheel cursor-anchored zoom
                                let factor: CGFloat = deltaY > 0 ? 1.10 : 0.91
                                controller.viewport.zoom(by: factor, around: localPoint, viewportSize: size)
                            }
                        }
                    }
                }
            }
        }
        .background(isMiniMode ? Color.clear : palette.canvasBackground)
    }

    // MARK: - Full Mode Draw.io Toolbar (4 Clean, Airy Control Groups)

    private var hasActiveDiagramFilterOrOption: Bool {
        isLocalScope || folderFilterId != nil || includeSharedTagEdges
    }

    private func fullModeToolbar(palette: DiagramCanvasPalette) -> some View {
        HStack(spacing: 12) {
            // 1. Primary Orientation Switch: Left → Right (LR) | Top → Down (TB)
            HStack(spacing: 3) {
                ForEach(DiagramFlowDirection.allCases) { dir in
                    let isSelected = flowDirection == dir
                    Button {
                        flowDirection = dir
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: dir.systemImage)
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(dir.displayName)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(palette.isDark ? 0.24 : 0.16) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.accentColor.opacity(0.75) : Color.clear,
                                    lineWidth: 1
                                )
                        )
                        .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(dir == .leftToRight ? "Horizontal Left-to-Right flow diagram" : "Vertical Top-to-Bottom flow diagram")
                }
            }
            .padding(2.5)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(palette.chipFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(palette.hudBorder, lineWidth: 0.75)
            )

            // 2. Clean Search Filter Input
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.tertiaryText)
                TextField("Filter cards…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.primaryText)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.tertiaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .frame(minWidth: 130, maxWidth: 210)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(palette.chipFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(
                        searchQuery.isEmpty ? palette.hudBorder : Color.accentColor.opacity(0.75),
                        lineWidth: 0.9
                    )
            )

            // Compact active scope/folder pill for instant 1-click clearing
            if let activeFolder = folders.first(where: { $0.id == folderFilterId }) {
                Button {
                    folderFilterId = nil
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(GraphTheme.swiftUIColor(hex: GraphTheme.resolvedFolderColorHex(folderId: activeFolder.id, explicitHex: activeFolder.colorHex)))
                            .frame(width: 7, height: 7)
                        Text(activeFolder.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.tertiaryText)
                    }
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help("Clear folder filter")
            }

            if isLocalScope {
                Button {
                    isLocalScope = false
                } label: {
                    HStack(spacing: 4) {
                        Text("Local \(localDepth)-Hop")
                            .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.tertiaryText)
                    }
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help("Return to All Notes scope")
            }

            Spacer(minLength: 8)

            // 3. Unified Filter & Canvas Options Menu
            Menu {
                Section("Scope") {
                    Button {
                        isLocalScope = false
                    } label: {
                        if !isLocalScope {
                            Label("All Notes", systemImage: "checkmark")
                        } else {
                            Text("All Notes")
                        }
                    }
                    Button {
                        isLocalScope = true
                        localDepth = 1
                    } label: {
                        if isLocalScope && localDepth == 1 {
                            Label("Local Neighborhood (1-Hop)", systemImage: "checkmark")
                        } else {
                            Text("Local Neighborhood (1-Hop)")
                        }
                    }
                    Button {
                        isLocalScope = true
                        localDepth = 2
                    } label: {
                        if isLocalScope && localDepth == 2 {
                            Label("Local Neighborhood (2-Hop)", systemImage: "checkmark")
                        } else {
                            Text("Local Neighborhood (2-Hop)")
                        }
                    }
                }

                Menu("Filter by Folder") {
                    Button {
                        folderFilterId = nil
                    } label: {
                        if folderFilterId == nil {
                            Label("All Folders", systemImage: "checkmark")
                        } else {
                            Text("All Folders")
                        }
                    }
                    Divider()
                    ForEach(folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                        Button {
                            folderFilterId = folder.id
                        } label: {
                            if folderFilterId == folder.id {
                                Label(folder.name, systemImage: "checkmark")
                            } else {
                                Label(folder.name, systemImage: folder.icon)
                            }
                        }
                    }
                }

                Divider()

                Button {
                    includeSharedTagEdges.toggle()
                } label: {
                    Label(
                        "Show #Tag Links",
                        systemImage: includeSharedTagEdges ? "checkmark.circle.fill" : "number"
                    )
                }

                Button {
                    controller.snapToGrid.toggle()
                } label: {
                    Label(
                        "Snap Cards to Grid",
                        systemImage: controller.snapToGrid ? "checkmark.circle.fill" : "grid"
                    )
                }

                Menu("Canvas Theme (\(canvasThemeMode.displayName))") {
                    ForEach(DiagramCanvasThemeMode.allCases) { theme in
                        Button {
                            canvasThemeRaw = theme.rawValue
                        } label: {
                            if canvasThemeMode == theme {
                                Label(theme.displayName, systemImage: "checkmark")
                            } else {
                                Label(theme.displayName, systemImage: theme.systemImage)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                    Text("Options")
                        .font(.system(size: 12, weight: .medium))
                    if hasActiveDiagramFilterOrOption {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                    }
                }
                .foregroundStyle(palette.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hasActiveDiagramFilterOrOption ? Color.accentColor.opacity(0.14) : palette.chipFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(palette.hudBorder, lineWidth: 0.75)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Scope, Folder Filter, #Tag Links, Snap to Grid, and Canvas Theme")

            // 4. Clean Auto Layout Reset
            Button {
                controller.resetAndReheat(centerNoteId: selectedNoteId)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Auto Layout")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(palette.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.chipFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(palette.hudBorder, lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Re-align all cards into clean \(flowDirection.displayName) layers and fit view")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(palette.toolbarBackground)
    }

    // MARK: - Hybrid GPU-Smooth Interactive Draw.io Canvas

    private func interactiveDiagramCanvas(size: CGSize, palette: DiagramCanvasPalette) -> some View {
        let graph = controller.graph
        let viewport = controller.viewport
        let routedEdges = controller.routedEdges
        let focusedId = isMiniMode ? nil : (controller.draggingNodeId ?? controller.focusedNodeId)
        let hoveredId = controller.hoveredNodeId
        let spotlightId = focusedId ?? (isMiniMode ? nil : hoveredId)
        let spotlightNeighbors: Set<UUID> = spotlightId.map { graph.neighbors(of: $0).union([$0]) } ?? []
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })

        let drawOrder = graph.nodes.sorted { lhs, rhs in
            let lPrio = cardZPriority(lhs.id, focusedId: focusedId, hoveredId: hoveredId, neighbors: spotlightNeighbors)
            let rPrio = cardZPriority(rhs.id, focusedId: focusedId, hoveredId: hoveredId, neighbors: spotlightNeighbors)
            if lPrio != rPrio { return lPrio < rPrio }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        return ZStack {
            // Layer 1 & 2: Screen-space crisp Dot-Grid + Orthogonal Rounded Connectors + Ports + Edge Pills
            Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, canvasRectSize in
                if !isMiniMode {
                    drawBackgroundDotGrid(
                        in: &context,
                        size: canvasRectSize,
                        viewport: viewport,
                        palette: palette
                    )
                }

                // Draw idle edges first, highlighted spotlight edges last on top
                let orderedEdges = routedEdges.sorted { lhs, rhs in
                    let lActive = isEdgeSpotlightActive(lhs.edge, spotlightId: spotlightId)
                    let rActive = isEdgeSpotlightActive(rhs.edge, spotlightId: spotlightId)
                    if lActive != rActive { return !lActive && rActive }
                    return lhs.id < rhs.id
                }

                for routed in orderedEdges {
                    let isActive = isEdgeSpotlightActive(routed.edge, spotlightId: spotlightId)
                    let isDimmed = (spotlightId != nil) && !isActive
                    let sourceNode = nodeById[routed.edge.sourceId]
                    let targetNode = nodeById[routed.edge.targetId]

                    drawRoutedConnector(
                        routed,
                        sourceNode: sourceNode,
                        targetNode: targetNode,
                        in: &context,
                        viewport: viewport,
                        canvasSize: canvasRectSize,
                        palette: palette,
                        isHighlighted: isActive,
                        isDimmed: isDimmed
                    )
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard !isMiniMode else { return }
                #if canImport(AppKit)
                let clickCount = NSApp.currentEvent?.clickCount ?? 1
                #else
                let clickCount = 1
                #endif
                if clickCount == 2 {
                    controller.fitToViewport(padding: 64)
                } else {
                    controller.focusedNodeId = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if panStartOffset == nil {
                            panStartOffset = controller.viewport.panOffset
                            #if canImport(AppKit)
                            NSCursor.closedHand.set()
                            #endif
                        }
                        if let start = panStartOffset {
                            controller.viewport.panOffset = CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height
                            )
                        }
                    }
                    .onEnded { _ in
                        panStartOffset = nil
                        #if canImport(AppKit)
                        NSCursor.arrow.set()
                        #endif
                    }
            )

            // Layer 3: Crisp Structured Note Cards (GPU-scaled, .equatable(), native drag & spotlight)
            ForEach(drawOrder) { node in
                let screenCenter = viewport.worldToScreen(node.position, viewportSize: size)
                let isFocused = (node.id == focusedId)
                let isNeighbor = (spotlightId != nil) && spotlightNeighbors.contains(node.id) && (node.id != spotlightId)
                let isDimmed = (focusedId != nil) && !spotlightNeighbors.contains(node.id)
                let isHovered = (node.id == hoveredId)
                let isDragging = (node.id == controller.draggingNodeId)

                cardOverlay(
                    for: node,
                    isFocused: isFocused,
                    isNeighbor: isNeighbor,
                    isDimmed: isDimmed,
                    isHovered: isHovered,
                    isDragging: isDragging,
                    palette: palette
                )
                .scaleEffect(viewport.zoomScale)
                .position(screenCenter)
                .onHover { hovering in
                    if controller.draggingNodeId == nil {
                        if hovering {
                            controller.hoveredNodeId = node.id
                        } else if controller.hoveredNodeId == node.id {
                            controller.hoveredNodeId = nil
                        }
                    }
                }
                .onTapGesture {
                    #if canImport(AppKit)
                    let clickCount = NSApp.currentEvent?.clickCount ?? 1
                    #else
                    let clickCount = 1
                    #endif
                    if isMiniMode {
                        onSelectNote(node.id)
                    } else if clickCount == 2 {
                        onSelectNote(node.id)
                    } else {
                        if controller.focusedNodeId == node.id {
                            controller.focusedNodeId = nil
                        } else {
                            controller.focusedNodeId = node.id
                        }
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named("diagramCanvasSpace"))
                        .onChanged { value in
                            if controller.draggingNodeId != node.id {
                                controller.beginDraggingNode(node.id)
                                activeCardDragStartWorld = controller.graph.node(for: node.id)?.position ?? node.position
                                #if canImport(AppKit)
                                NSCursor.closedHand.set()
                                #endif
                            }
                            if let startWorld = activeCardDragStartWorld {
                                controller.updateDraggingCard(
                                    node.id,
                                    fromWorldStart: startWorld,
                                    screenTranslation: value.translation
                                )
                            }
                        }
                        .onEnded { _ in
                            activeCardDragStartWorld = nil
                            controller.endDraggingNode(node.id, keepPinned: true)
                            #if canImport(AppKit)
                            NSCursor.arrow.set()
                            #endif
                        }
                )
                .contextMenu {
                    Button {
                        onSelectNote(node.id)
                    } label: {
                        Label("Open Note in Editor", systemImage: "arrow.up.right.square")
                    }

                    if !isMiniMode {
                        Button {
                            controller.focusedNodeId = node.id
                            controller.centerCamera(on: node.id)
                        } label: {
                            Label("Spotlight Connections", systemImage: "scope")
                        }

                        Button {
                            controller.centerCamera(on: node.id)
                        } label: {
                            Label("Center View on Card", systemImage: "viewfinder")
                        }

                        if node.isFixed {
                            Divider()
                            Button {
                                controller.resetSingleCardPosition(node.id)
                            } label: {
                                Label("Reset Card Position", systemImage: "arrow.uturn.backward")
                            }
                        }

                        Divider()

                        Button {
                            controller.resetAndReheat(centerNoteId: selectedNoteId)
                        } label: {
                            Label("Auto Layout All Cards", systemImage: "wand.and.stars")
                        }
                    }
                }
            }
        }
        .coordinateSpace(name: "diagramCanvasSpace")
        .onHover { hovering in
            isHoveringMiniCanvas = hovering
        }
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if magnificationStartZoom == nil {
                        magnificationStartZoom = controller.viewport.zoomScale
                    }
                    guard let baseZoom = magnificationStartZoom else { return }
                    let targetZoom = GraphViewportTransform.clampedZoom(baseZoom * value.magnification)
                    let anchor = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let deltaFactor = targetZoom / max(GraphViewportTransform.minZoom, controller.viewport.zoomScale)
                    controller.viewport.zoom(by: deltaFactor, around: anchor, viewportSize: size)
                }
                .onEnded { _ in
                    magnificationStartZoom = nil
                }
        )
    }

    @ViewBuilder
    private func cardOverlay(
        for node: GraphNode,
        isFocused: Bool,
        isNeighbor: Bool,
        isDimmed: Bool,
        isHovered: Bool,
        isDragging: Bool,
        palette: DiagramCanvasPalette
    ) -> some View {
        if isMiniMode {
            DiagramMiniNoteCardView(
                node: node,
                isSelected: node.id == selectedNoteId,
                isHovered: isHovered,
                palette: palette
            )
            .equatable()
        } else {
            DiagramNoteCardView(
                node: node,
                isFocused: isFocused,
                isSelectedNote: node.id == selectedNoteId,
                isConnectedNeighbor: isNeighbor,
                isDimmed: isDimmed,
                isHovered: isHovered,
                isDragging: isDragging,
                palette: palette,
                onOpenNote: {
                    onSelectNote(node.id)
                }
            )
            .equatable()
        }
    }

    // MARK: - Canvas Drawing (Dot-Grid, Orthogonal Rounded Connectors, Ports, Arrowheads, Pills)

    private func drawBackgroundDotGrid(
        in context: inout GraphicsContext,
        size: CGSize,
        viewport: GraphViewportTransform,
        palette: DiagramCanvasPalette
    ) {
        let baseSpacing: CGFloat = 32.0
        let scaledSpacing = baseSpacing * viewport.zoomScale
        guard scaledSpacing >= 10.0 else { return }

        let offsetX = (size.width * 0.5 + viewport.panOffset.width).truncatingRemainder(dividingBy: scaledSpacing)
        let offsetY = (size.height * 0.5 + viewport.panOffset.height).truncatingRemainder(dividingBy: scaledSpacing)
        let startX = offsetX < 0 ? offsetX + scaledSpacing : offsetX
        let startY = offsetY < 0 ? offsetY + scaledSpacing : offsetY

        var path = Path()
        let dotRadius: CGFloat = max(0.9, min(2.0, 1.35 * sqrt(viewport.zoomScale)))
        var x = startX
        while x < size.width {
            var y = startY
            while y < size.height {
                path.addEllipse(in: CGRect(x: x - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                y += scaledSpacing
            }
            x += scaledSpacing
        }
        context.fill(path, with: .color(palette.dotGridColor))
    }

    private func drawRoutedConnector(
        _ routed: RoutedDiagramEdge,
        sourceNode: GraphNode?,
        targetNode: GraphNode?,
        in context: inout GraphicsContext,
        viewport: GraphViewportTransform,
        canvasSize: CGSize,
        palette: DiagramCanvasPalette,
        isHighlighted: Bool,
        isDimmed: Bool
    ) {
        let screenPoints = routed.waypoints.map { viewport.worldToScreen($0, viewportSize: canvasSize) }
        guard screenPoints.count >= 2 else { return }

        let cornerRadius = max(4.0, min(14.0, 10.0 * viewport.zoomScale))
        let cgPath = DiagramEdgeRouter.roundedOrthogonalPath(points: screenPoints, cornerRadius: cornerRadius)
        let swiftUIPath = Path(cgPath)

        // Choose vivid edge color matching reference style (source/target accent on focus; cyan/emerald/violet feel)
        let activeAccent: Color = {
            if routed.edge.kind == .sharedTag {
                return GraphTheme.swiftUIColor(hex: "#AF52DE")
            }
            if routed.isBackEdge {
                return GraphTheme.swiftUIColor(hex: "#8B5CF6")
            }
            if let targetNode {
                return GraphTheme.swiftUIColor(hex: targetNode.folderColorHex)
            }
            if let sourceNode {
                return GraphTheme.swiftUIColor(hex: sourceNode.folderColorHex)
            }
            return Color.accentColor
        }()

        let strokeColor: Color
        if isHighlighted {
            strokeColor = activeAccent.opacity(0.95)
        } else if isDimmed {
            strokeColor = palette.idleEdgeColor.opacity(0.28)
        } else {
            strokeColor = palette.idleEdgeColor
        }

        let baseLineWidth: CGFloat = isMiniMode ? 1.15 : max(1.15, min(2.4, 1.45 * viewport.zoomScale))
        let lineWidth: CGFloat = isHighlighted ? baseLineWidth * 1.45 : baseLineWidth
        let dashPattern: [CGFloat] = routed.isDashed
            ? [max(4, 6 * viewport.zoomScale), max(3, 4.5 * viewport.zoomScale)]
            : []

        // Luminous soft glow under highlighted active connectors
        if isHighlighted && !isMiniMode {
            context.stroke(
                swiftUIPath,
                with: .color(activeAccent.opacity(palette.isDark ? 0.30 : 0.22)),
                style: StrokeStyle(lineWidth: lineWidth + 4.5, lineCap: .round, lineJoin: .round, dash: dashPattern)
            )
        }

        context.stroke(
            swiftUIPath,
            with: .color(strokeColor),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dashPattern)
        )

        // Directional arrowhead aligned cleanly with final orthogonal segment
        if routed.edge.isDirected && !isDimmed && screenPoints.count >= 2 && viewport.zoomScale >= 0.38 {
            let pPrev = screenPoints[screenPoints.count - 2]
            let pTip = screenPoints[screenPoints.count - 1]
            let dx = pTip.x - pPrev.x
            let dy = pTip.y - pPrev.y
            let dist = hypot(dx, dy)
            if dist > 6.0 {
                let ux = dx / dist
                let uy = dy / dist
                let portInset: CGFloat = isMiniMode ? 2.5 : 4.2 * min(1.2, viewport.zoomScale)
                let tip = CGPoint(x: pTip.x - ux * portInset, y: pTip.y - uy * portInset)
                let arrowLen: CGFloat = (isHighlighted ? 8.0 : 6.5) * min(1.25, max(0.7, viewport.zoomScale))
                let arrowHalfW: CGFloat = (isHighlighted ? 4.0 : 3.2) * min(1.25, max(0.7, viewport.zoomScale))
                let base = CGPoint(x: tip.x - ux * arrowLen, y: tip.y - uy * arrowLen)
                let left = CGPoint(x: base.x - uy * arrowHalfW, y: base.y + ux * arrowHalfW)
                let right = CGPoint(x: base.x + uy * arrowHalfW, y: base.y - ux * arrowHalfW)

                var arrow = Path()
                arrow.move(to: tip)
                arrow.addLine(to: left)
                arrow.addLine(to: right)
                arrow.closeSubpath()
                context.fill(arrow, with: .color(strokeColor))
            }
        }

        // Circular connection port dots anchored on card boundaries (glowing on focused flow!)
        if !isMiniMode && viewport.zoomScale >= 0.42 {
            let srcScreen = viewport.worldToScreen(routed.sourcePort, viewportSize: canvasSize)
            let dstScreen = viewport.worldToScreen(routed.targetPort, viewportSize: canvasSize)
            let portR: CGFloat = (isHighlighted ? 4.3 : 3.0) * min(1.25, max(0.7, viewport.zoomScale))

            for portPt in [srcScreen, dstScreen] {
                let rect = CGRect(x: portPt.x - portR, y: portPt.y - portR, width: portR * 2, height: portR * 2)
                if isHighlighted {
                    let halo = rect.insetBy(dx: -2.8, dy: -2.8)
                    context.fill(Path(ellipseIn: halo), with: .color(activeAccent.opacity(0.32)))
                    context.fill(Path(ellipseIn: rect), with: .color(activeAccent))
                    context.stroke(Path(ellipseIn: rect), with: .color(palette.cardFill), lineWidth: 1.2)
                } else if !isDimmed {
                    context.fill(Path(ellipseIn: rect), with: .color(palette.cardFill))
                    context.stroke(Path(ellipseIn: rect), with: .color(palette.idleEdgeColor.opacity(1.35)), lineWidth: 1.1)
                }
            }
        }

        // Compact rounded pill label on orthogonal segment midpoint (like `audit`, `sec`, `perf` in reference!)
        if !isMiniMode && !isDimmed && !routed.labelText.isEmpty && (isHighlighted || viewport.zoomScale >= 0.62) {
            let anchorScreen = viewport.worldToScreen(routed.labelAnchor, viewportSize: canvasSize)
            let fontSize: CGFloat = max(8.5, min(11.0, 9.8 * sqrt(viewport.zoomScale)))
            let resolved = context.resolve(
                Text(routed.labelText)
                    .font(.system(size: fontSize, weight: isHighlighted ? .semibold : .medium))
                    .foregroundColor(isHighlighted ? activeAccent : palette.edgeLabelText)
            )
            let textSize = resolved.measure(in: CGSize(width: 110, height: 22))
            let pillRect = CGRect(
                x: anchorScreen.x - textSize.width * 0.5 - 6,
                y: anchorScreen.y - textSize.height * 0.5 - 2.5,
                width: textSize.width + 12,
                height: textSize.height + 5
            )
            let pillPath = Path(roundedRect: pillRect, cornerRadius: 5)
            context.fill(pillPath, with: .color(palette.edgeLabelFill.opacity(0.95)))
            context.stroke(
                pillPath,
                with: .color(isHighlighted ? activeAccent.opacity(0.78) : palette.edgeLabelBorder),
                lineWidth: isHighlighted ? 1.15 : 0.75
            )
            context.draw(resolved, at: anchorScreen, anchor: .center)
        }
    }

    private func isEdgeSpotlightActive(_ edge: GraphEdge, spotlightId: UUID?) -> Bool {
        guard let spotlightId else { return false }
        return edge.sourceId == spotlightId || edge.targetId == spotlightId
    }

    private func cardZPriority(
        _ id: UUID,
        focusedId: UUID?,
        hoveredId: UUID?,
        neighbors: Set<UUID>
    ) -> Int {
        if id == controller.draggingNodeId { return 5 }
        if id == focusedId { return 4 }
        if id == hoveredId { return 3 }
        if neighbors.contains(id) { return 2 }
        if id == selectedNoteId { return 1 }
        return 0
    }

    // MARK: - HUD Overlays

    private func fullModeHUD(size: CGSize, palette: DiagramCanvasPalette) -> some View {
        ZStack {
            // Top-left Spotlight Context Banner (inspired by the reference top-left node callout)
            if let focusId = controller.focusedNodeId,
               let focused = controller.graph.node(for: focusId) {
                VStack {
                    HStack {
                        spotlightContextBanner(for: focused, palette: palette)
                        Spacer()
                    }
                    Spacer()
                }
                .padding(12)
            }

            // Bottom stats capsule + Zoom controls
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    HStack(spacing: 8) {
                        Label("\(controller.graph.nodes.count) notes", systemImage: "doc.text")
                        Text("·").foregroundStyle(palette.tertiaryText)
                        Label("\(controller.graph.explicitEdgeCount) links", systemImage: "link")
                        if controller.graph.sharedTagEdgeCount > 0 {
                            Text("·").foregroundStyle(palette.tertiaryText)
                            Label("\(controller.graph.sharedTagEdgeCount) tag", systemImage: "number")
                        }
                        Text("·").foregroundStyle(palette.tertiaryText)
                        Text(flowDirection.displayName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(palette.hudBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.hudBorder, lineWidth: 0.85))
                    .shadow(color: .black.opacity(palette.isDark ? 0.25 : 0.06), radius: 6, y: 2)

                    Spacer()

                    // Zoom & Fit Controls (also controlled by ⌘+ / ⌘- / ⌘0)
                    HStack(spacing: 2) {
                        Button {
                            controller.applyKeyboardZoom(.zoomOut)
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Zoom Out (⌘-)")

                        Text("\(Int((controller.viewport.zoomScale * 100).rounded()))%")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .frame(minWidth: 42)
                            .foregroundStyle(palette.secondaryText)

                        Button {
                            controller.applyKeyboardZoom(.zoomIn)
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Zoom In (⌘+)")

                        Divider()
                            .frame(height: 14)
                            .padding(.horizontal, 2)

                        Button {
                            controller.fitToViewport(padding: 64)
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10.5))
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Fit Diagram to View (⌘0)")
                    }
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(palette.hudBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.hudBorder, lineWidth: 0.85))
                    .shadow(color: .black.opacity(palette.isDark ? 0.25 : 0.06), radius: 6, y: 2)
                }
                .padding(12)
            }
        }
    }

    private func spotlightContextBanner(for node: GraphNode, palette: DiagramCanvasPalette) -> some View {
        let accent = GraphTheme.swiftUIColor(hex: node.folderColorHex)
        let summary: String = {
            if node.degree == 0 {
                return "Unlinked note — open and type [[Note Title]] to connect in flow"
            }
            return "\(node.inDegree) upstream · \(node.outDegree) downstream · \(node.folderName)"
        }()

        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accent)
                .frame(width: 3, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.nodeCode.isEmpty ? "N" : node.nodeCode)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(accent)
                    Text(node.displayTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                }
                Text(summary)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }

            Button {
                onSelectNote(node.id)
            } label: {
                HStack(spacing: 3) {
                    Text("Open Note")
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accent))
            }
            .buttonStyle(.plain)

            Button {
                controller.focusedNodeId = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(palette.chipFill))
            }
            .buttonStyle(.plain)
            .help("Clear spotlight focus")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(palette.hudBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(accent.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.10), radius: 10, y: 4)
    }

    private func miniModeHUD(palette: DiagramCanvasPalette) -> some View {
        ZStack {
            if controller.graph.nodes.count == 1 {
                VStack {
                    Spacer()
                    Text("Link with [[Note Title]] to grow flow")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.hudBackground, in: Capsule())
                        .padding(.bottom, 6)
                }
                .allowsHitTesting(false)
            }

            if isHoveringMiniCanvas && !controller.graph.isEmpty {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            controller.resetAndReheat(centerNoteId: selectedNoteId)
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                                .padding(5)
                                .background(palette.hudBackground, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Re-fit Mini Flow")
                    }
                    Spacer()
                }
                .padding(6)
            }
        }
    }

    private func emptyGraphOverlay(palette: DiagramCanvasPalette) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "rectangle.3.group")
                .font(.system(size: isMiniMode ? 22 : 34, weight: .light))
                .foregroundStyle(palette.tertiaryText)
            Text(isMiniMode ? "No connected notes" : "No Notes Match Flow Filters")
                .font(.system(size: isMiniMode ? 11.5 : 14, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
            if !isMiniMode && (folderFilterId != nil || !searchQuery.isEmpty || isLocalScope) {
                Button("Reset Filters") {
                    folderFilterId = nil
                    searchQuery = ""
                    isLocalScope = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding()
    }

    // MARK: - Helpers

    private func triggerRebuild(preservePositions: Bool, fitCamera: Bool) {
        let mode: GraphVisualizationMode = isMiniMode ? .flowLeftToRight : flowDirection.visualizationMode
        controller.rebuild(
            notes: notes,
            folders: folders,
            links: links,
            selectedNoteId: selectedNoteId,
            isLocalScope: isLocalScope,
            localDepth: localDepth,
            includeSharedTagEdges: includeSharedTagEdges,
            folderFilterId: folderFilterId,
            searchQuery: searchQuery,
            visualizationMode: mode,
            preservePositions: preservePositions,
            fitCamera: fitCamera
        )
    }
}

// MARK: - Non-Blocking AppKit Trackpad Pan & Cursor-Anchored Zoom Monitor

#if canImport(AppKit)
private struct GraphScrollWheelMonitor: NSViewRepresentable {
    /// Callback: `(deltaX, deltaY, isPreciseTrackpad, isCommandPressed, localSwiftUIPoint)`.
    let onScroll: (CGFloat, CGFloat, Bool, Bool, CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScroll: onScroll)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onScroll = onScroll
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator {
        var onScroll: (CGFloat, CGFloat, Bool, Bool, CGPoint) -> Void
        private weak var targetView: NSView?
        private var monitor: Any?

        init(onScroll: @escaping (CGFloat, CGFloat, Bool, Bool, CGPoint) -> Void) {
            self.onScroll = onScroll
        }

        deinit {
            detach()
        }

        func attach(to view: NSView) {
            targetView = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self,
                      let view = self.targetView,
                      let window = view.window,
                      event.window === window else {
                    return event
                }
                let pointInView = view.convert(event.locationInWindow, from: nil)
                guard view.bounds.contains(pointInView) else {
                    return event
                }
                let deltaX = event.scrollingDeltaX
                let deltaY = event.scrollingDeltaY
                if abs(deltaX) > 0.01 || abs(deltaY) > 0.01 {
                    let swiftUIPoint = CGPoint(x: pointInView.x, y: view.bounds.height - pointInView.y)
                    let isPrecise = event.hasPreciseScrollingDeltas
                    let isCmd = event.modifierFlags.contains(.command)
                    self.onScroll(deltaX, deltaY, isPrecise, isCmd, swiftUIPoint)
                    return nil
                }
                return event
            }
        }

        func detach() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            targetView = nil
        }
    }
}
#else
private struct GraphScrollWheelMonitor: View {
    let onScroll: (CGFloat, CGFloat, Bool, Bool, CGPoint) -> Void
    var body: some View { Color.clear }
}
#endif
