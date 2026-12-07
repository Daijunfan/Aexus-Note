import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Diagram Zoom Notification Bridge (⌘+ / ⌘- / ⌘0)

/// Keyboard zoom action routed to the active Knowledge Graph when Graph view is focused.
public enum DiagramZoomCommand: String, Sendable {
    case zoomIn
    case zoomOut
    case reset
}

public extension Notification.Name {
    static let aexusDiagramZoomCommand = Notification.Name("com.aexus.notes.diagramZoomCommand")
    static let aexusDiagramDeleteCommand = Notification.Name("com.aexus.notes.diagramDeleteCommand")
}

// MARK: - In-Canvas Floating Preview Geometry Metrics

/// Computes floating in-canvas preview sheet dimensions guaranteeing generous breathable air on all 4 sides.
public enum GraphNotePreviewLayout {
    public static func cardSize(for canvasSize: CGSize) -> CGSize {
        let horizontalAirPerSide = max(56.0, canvasSize.width * 0.14)
        let verticalAirPerSide = max(36.0, canvasSize.height * 0.10)
        let maxW = max(280.0, canvasSize.width - horizontalAirPerSide * 2.0)
        let maxH = max(240.0, canvasSize.height - verticalAirPerSide * 2.0)
        let hardMaxW = max(1.0, canvasSize.width - 16.0)
        let hardMaxH = max(1.0, canvasSize.height - 16.0)
        return CGSize(
            width: min(hardMaxW, min(740.0, maxW)),
            height: min(hardMaxH, min(760.0, maxH))
        )
    }
}

// MARK: - Cross-Space Satellite Node Representation

private struct CrossLinkSatellite: Identifiable, Equatable {
    let id: String
    let endpoint: CrossLinkEndpoint
    let anchorNoteId: UUID
    let offset: CGSize
    let accentHex: String
}

/// Retains the full graph's controls, layout and camera while other workspaces are open.
@MainActor
public final class KnowledgeGraphSession: ObservableObject {
    @Published public var mode: GraphVisualizationMode = .forceGraph
    @Published public var depth = 1
    @Published public var includeSharedTags = false
    @Published public var showCrossLinks = true
    @Published public var folderId: UUID?
    @Published public var search = ""
    @Published public private(set) var focusNoteId: UUID?
    @Published public private(set) var nodeCount: Int = 0
    @Published public private(set) var edgeCount: Int = 0
    @Published public private(set) var explicitEdgeCount: Int = 0
    @Published public private(set) var sharedTagEdgeCount: Int = 0
    @Published fileprivate var crossLinkTitles: [CrossLinkEndpoint: String] = [:]
    fileprivate let controller: KnowledgeGraphController

    public convenience init() { self.init(isMiniMode: false) }

    fileprivate init(isMiniMode: Bool) {
        controller = KnowledgeGraphController(isMiniMode: isMiniMode)
    }

    public var zoomScale: CGFloat {
        controller.viewport.zoomScale
    }

    public func focus(on noteId: UUID?, centerCamera: Bool = false) {
        if focusNoteId != noteId { focusNoteId = noteId }
        if centerCamera, mode == .forceGraph, let noteId { controller.centerCamera(on: noteId) }
    }

    public func reheat() {
        controller.resetAndReheat(centerNoteId: controller.lastCenterNoteId ?? focusNoteId)
    }

    public func fitToScreen() {
        controller.fitToScreen()
    }

    public func zoomIn() {
        controller.zoom(by: 1.18, around: controller.canvasCenter)
    }

    public func zoomOut() {
        controller.zoom(by: 0.85, around: controller.canvasCenter)
    }

    public func resetZoom() {
        controller.resetZoomTo100()
    }

    fileprivate func syncMetrics(from graph: KnowledgeGraph) {
        let nextNodes = graph.nodes.count
        let nextEdges = graph.edges.count
        let nextExplicit = graph.explicitEdgeCount
        let nextTag = graph.sharedTagEdgeCount
        if nodeCount != nextNodes { nodeCount = nextNodes }
        if edgeCount != nextEdges { edgeCount = nextEdges }
        if explicitEdgeCount != nextExplicit { explicitEdgeCount = nextExplicit }
        if sharedTagEdgeCount != nextTag { sharedTagEdgeCount = nextTag }
    }
}

// MARK: - Pure Link-Topology Knowledge Graph Controller

@MainActor
final class KnowledgeGraphController: ObservableObject {
    private struct Filters: Equatable {
        let folderId: UUID?
        let search: String
        let sharedTags: Bool
    }

    private struct ForceOverview {
        let graph: KnowledgeGraph
        let projection: KnowledgeGraph
        let viewport: GraphViewportTransform
        let centerId: UUID?
        let remainingSteps: Int
    }

    private(set) var graph: KnowledgeGraph = KnowledgeGraph()
    private var suppressViewportPublish: Bool = false

    var viewport: GraphViewportTransform = GraphViewportTransform() {
        willSet {
            if !suppressViewportPublish {
                objectWillChange.send()
            }
        }
    }

    @Published var isSimulating: Bool = false
    @Published var hoveredNodeId: UUID?
    @Published var draggingNodeId: UUID?
    @Published var activeVisualizationMode: GraphVisualizationMode = .forceGraph

    private var forceLayout: ForceDirectedGraphLayout
    private var radialLayout: RadialLocalGraphLayout
    private var hierarchyLayout: MindmapPreviewLayout
    private var simulationTask: Task<Void, Never>?
    private var remainingSimulationSteps = 0
    private var currentCanvasSize: CGSize = CGSize(width: 960, height: 640)
    private(set) var lastCenterNoteId: UUID?
    private let isMiniMode: Bool
    private var hasDoneInitialFit: Bool = false
    private var hasUserAdjustedCamera: Bool = false
    private var pendingPostSettleFit: Bool = false
    var showsTopControlsBar: Bool = false
    private var sourceNotes: [Note] = []
    private var sourceFolders: [Folder] = []
    private var sourceLinks: [NoteLink] = []
    private var explicitGraph: KnowledgeGraph?
    private var taggedGraph: KnowledgeGraph?
    private var projectedGraph: KnowledgeGraph?
    private var forceFilters: Filters?
    private var forceOverview: ForceOverview?

    private func fitTransform(for nodes: [GraphNode]) -> GraphViewportTransform {
        if isMiniMode {
            return GraphViewportTransform.fit(
                nodes: nodes,
                in: currentCanvasSize,
                topInset: 20,
                bottomInset: 28,
                horizontalInset: 24,
                maxFitZoom: 1.45,
                includeLabelFootprint: false
            )
        }
        let topInset: CGFloat = showsTopControlsBar ? 68 : 44
        let bottomInset: CGFloat = 68
        let horizontalInset: CGFloat = currentCanvasSize.width < 600 ? 36 : 42
        return GraphViewportTransform.fit(
            nodes: nodes,
            in: currentCanvasSize,
            topInset: topInset,
            bottomInset: bottomInset,
            horizontalInset: horizontalInset,
            maxFitZoom: 1.15,
            includeLabelFootprint: true
        )
    }

    var radialRings: (center: CGPoint, spacing: CGFloat, count: Int) {
        let bounds = radialLayout.bounds
        return (CGPoint(x: bounds.width / 2, y: bounds.height / 2), radialLayout.ringSpacing,
                graph.nodes.lazy.compactMap(\.hierarchyDepth).max() ?? 0)
    }

    init(isMiniMode: Bool = false) {
        self.isMiniMode = isMiniMode
        let initialBounds = isMiniMode ? CGSize(width: 260, height: 180) : CGSize(width: 960, height: 640)
        self.forceLayout = ForceDirectedGraphLayout(
            bounds: initialBounds,
            configuration: isMiniMode ? .mini : ForceLayoutConfiguration()
        )
        self.radialLayout = RadialLocalGraphLayout(bounds: initialBounds)
        self.hierarchyLayout = MindmapPreviewLayout(bounds: initialBounds)
    }

    deinit {
        simulationTask?.cancel()
    }

    func updateCanvasSize(_ size: CGSize) {
        guard size.width > 20, size.height > 20 else { return }
        let previousSize = currentCanvasSize
        guard abs(size.width - previousSize.width) > 0.5 || abs(size.height - previousSize.height) > 0.5 else { return }
        currentCanvasSize = size
        forceLayout.bounds = size
        forceOverview = nil
        forceFilters = nil
        if hasDoneInitialFit && !graph.isEmpty {
            if !hasUserAdjustedCamera {
                fitToScreen()
            } else {
                viewport.panOffset = CGSize(
                    width: viewport.panOffset.width + (size.width - previousSize.width) * viewport.zoomScale / 2,
                    height: viewport.panOffset.height + (size.height - previousSize.height) * viewport.zoomScale / 2
                )
            }
        }
    }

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
        fitCamera: Bool = false,
        animateTransition: Bool = false
    ) {
        _ = animateTransition
        let resolvedMode = visualizationMode
        let modeChanged = (resolvedMode != activeVisualizationMode)
        let sourceChanged = notes != sourceNotes || folders != sourceFolders || links != sourceLinks
        let filters = Filters(folderId: folderFilterId, search: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines),
                              sharedTags: includeSharedTagEdges)
        let isForceOverview = !isMiniMode && !isLocalScope && resolvedMode == .forceGraph
        if sourceChanged || forceFilters != filters {
            forceOverview = nil
            forceFilters = nil
        }
        if sourceChanged {
            sourceNotes = notes
            sourceFolders = folders
            sourceLinks = links
            explicitGraph = nil
            taggedGraph = nil
        }
        if modeChanged, preservePositions, isForceOverview, let saved = forceOverview {
            forceOverview = nil
            activeVisualizationMode = .forceGraph
            projectedGraph = saved.projection
            lastCenterNoteId = selectedNoteId.flatMap { saved.graph.node(for: $0)?.id } ?? saved.centerId
            if let hoveredNodeId, saved.graph.node(for: hoveredNodeId) == nil { self.hoveredNodeId = nil }
            graph = saved.graph
            viewport = saved.viewport
            startAnimationLoop(steps: saved.remainingSteps, delayFirstStep: true)
            return
        }
        if modeChanged, activeVisualizationMode == .forceGraph, forceFilters == filters, draggingNodeId == nil,
           !graph.isEmpty, let projectedGraph {
            forceOverview = ForceOverview(graph: graph, projection: projectedGraph, viewport: viewport,
                                          centerId: lastCenterNoteId, remainingSteps: remainingSimulationSteps)
        } else if isForceOverview {
            forceOverview = nil
        }

        func sourceGraph(withTags: Bool) -> KnowledgeGraph {
            if let cached = withTags ? taggedGraph : explicitGraph { return cached }
            let built = KnowledgeGraph.build(notes: notes, folders: folders, links: links, includeSharedTagEdges: withTags)
            if withTags { taggedGraph = built } else { explicitGraph = built }
            return built
        }

        let base = sourceGraph(withTags: includeSharedTagEdges)
        var (workingGraph, centerId) = base.projected(
            local: isLocalScope || resolvedMode == .radialLocal || isMiniMode,
            focusNoteId: selectedNoteId,
            depth: isMiniMode ? 1 : localDepth,
            folderId: folderFilterId,
            searchQuery: searchQuery
        )
        if isMiniMode {
            centerId = selectedNoteId
            workingGraph = selectedNoteId.map { base.extractLocalSubgraph(centerNoteId: $0) } ?? KnowledgeGraph()
            if let selectedNoteId, !workingGraph.isEmpty, workingGraph.edges.isEmpty, !includeSharedTagEdges {
                workingGraph = sourceGraph(withTags: true).extractLocalSubgraph(centerNoteId: selectedNoteId)
            }
        }
        if !modeChanged, centerId == lastCenterNoteId, projectedGraph == workingGraph {
            if fitCamera { fitToScreen() }
            return
        }
        projectedGraph = workingGraph
        activeVisualizationMode = resolvedMode
        lastCenterNoteId = centerId
        if isForceOverview { forceFilters = filters }

        let previousById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        let effectivePreserve = preservePositions
        if effectivePreserve {
            for idx in workingGraph.nodes.indices {
                if let prev = previousById[workingGraph.nodes[idx].id] {
                    workingGraph.nodes[idx].position = prev.position
                    workingGraph.nodes[idx].velocity = prev.velocity
                    workingGraph.nodes[idx].isFixed = !modeChanged && prev.isFixed
                }
            }
        }

        let effectiveSize = currentCanvasSize
        let preStepSettled: Bool
        switch resolvedMode {
        case .radialLocal:
            radialLayout.prepare(graph: &workingGraph, centerNoteId: centerId, in: effectiveSize)
            let energy = radialLayout.step(graph: &workingGraph, iterations: previousById.isEmpty ? 20 : 12)
            preStepSettled = radialLayout.isSettled(energy: energy)
        case .mindmapReady:
            hierarchyLayout.prepare(graph: &workingGraph, centerNoteId: centerId, in: effectiveSize)
            let energy = hierarchyLayout.step(graph: &workingGraph, iterations: previousById.isEmpty ? 20 : 12)
            preStepSettled = hierarchyLayout.isSettled(energy: energy)
        case .forceGraph:
            forceLayout.prepare(
                graph: &workingGraph,
                centerNoteId: centerId,
                in: effectiveSize,
                preserveExistingPositions: effectivePreserve && !modeChanged && !previousById.isEmpty
            )
            let preSteps = isMiniMode ? 48 : (workingGraph.nodes.count <= 64 ? 72 : (workingGraph.nodes.count > 192 ? 4 : 24))
            let energy = forceLayout.step(graph: &workingGraph, iterations: preSteps)
            preStepSettled = forceLayout.isSettled(energy: energy)
        }

        let targetViewport: GraphViewportTransform
        if fitCamera || isMiniMode || !hasDoneInitialFit || modeChanged {
            targetViewport = fitTransform(for: workingGraph.nodes)
            if !workingGraph.isEmpty {
                hasDoneInitialFit = true
                hasUserAdjustedCamera = false
                pendingPostSettleFit = !preStepSettled
            }
        } else {
            targetViewport = viewport
        }

        if let hovered = hoveredNodeId, workingGraph.node(for: hovered) == nil {
            hoveredNodeId = nil
        }
        objectWillChange.send()
        graph = workingGraph
        suppressViewportPublish = true
        viewport = targetViewport
        suppressViewportPublish = false

        if preStepSettled && draggingNodeId == nil {
            stopSimulation()
        } else {
            startAnimationLoop()
        }
    }

    func centerCamera(on nodeId: UUID) {
        guard let node = graph.node(for: nodeId),
              node.position.x.isFinite,
              node.position.y.isFinite,
              currentCanvasSize.width > 20,
              currentCanvasSize.height > 20 else { return }
        let cx = currentCanvasSize.width * 0.5
        let cy = currentCanvasSize.height * 0.5
        let targetPan = CGSize(
            width: (cx - node.position.x) * viewport.zoomScale,
            height: (cy - node.position.y) * viewport.zoomScale
        )
        objectWillChange.send()
        suppressViewportPublish = true
        viewport.panOffset = targetPan
        suppressViewportPublish = false
    }

    func fitToScreen() {
        guard !graph.isEmpty, currentCanvasSize.width > 20, currentCanvasSize.height > 20 else { return }
        let target = fitTransform(for: graph.nodes)
        hasUserAdjustedCamera = false
        objectWillChange.send()
        suppressViewportPublish = true
        viewport = target
        suppressViewportPublish = false
    }

    func beginDraggingNode(_ nodeId: UUID) {
        guard let idx = graph.indexOfNode(nodeId) else { return }
        draggingNodeId = nodeId
        hasUserAdjustedCamera = true
        pendingPostSettleFit = false
        graph.nodes[idx].isFixed = true
        graph.nodes[idx].velocity = .zero
        reheatLayout(alpha: 0.45)
    }

    func updateDraggingNode(_ nodeId: UUID, toScreenPoint screenPoint: CGPoint) {
        guard let idx = graph.indexOfNode(nodeId) else { return }
        let worldPt = viewport.screenToWorld(screenPoint, viewportSize: currentCanvasSize)
        guard worldPt.x.isFinite, worldPt.y.isFinite else { return }
        objectWillChange.send()
        graph.nodes[idx].position = worldPt
        graph.nodes[idx].velocity = .zero
        graph.nodes[idx].isFixed = true
    }

    func endDraggingNode(_ nodeId: UUID, keepPinned: Bool = true) {
        if let idx = graph.indexOfNode(nodeId) {
            graph.nodes[idx].isFixed = keepPinned
            graph.nodes[idx].velocity = .zero
        }
        if draggingNodeId == nodeId {
            draggingNodeId = nil
        }
        reheatLayout(alpha: 0.35)
    }

    func resetAndReheat(centerNoteId: UUID?) {
        lastCenterNoteId = centerNoteId
        for idx in graph.nodes.indices {
            graph.nodes[idx].isFixed = false
        }
        switch activeVisualizationMode {
        case .radialLocal:
            radialLayout.prepare(graph: &graph, centerNoteId: centerNoteId, in: currentCanvasSize)
            radialLayout.reheat(alpha: 0.95)
            _ = radialLayout.step(graph: &graph, iterations: 12)
        case .mindmapReady:
            hierarchyLayout.prepare(graph: &graph, centerNoteId: centerNoteId, in: currentCanvasSize)
            hierarchyLayout.reheat(alpha: 0.95)
            _ = hierarchyLayout.step(graph: &graph, iterations: 12)
        case .forceGraph:
            forceLayout.prepare(graph: &graph, centerNoteId: centerNoteId, in: currentCanvasSize, preserveExistingPositions: false)
            forceLayout.reheat(alpha: 0.95)
            _ = forceLayout.step(graph: &graph, iterations: graph.nodes.count > 192 ? 4 : 16)
        }
        fitToScreen()
        pendingPostSettleFit = true
        startAnimationLoop()
    }

    func clearSelection() {
        hoveredNodeId = nil
        draggingNodeId = nil
    }

    var canvasCenter: CGPoint {
        CGPoint(x: currentCanvasSize.width * 0.5, y: currentCanvasSize.height * 0.5)
    }

    func pan(by delta: CGSize) {
        guard delta.width.isFinite, delta.height.isFinite else { return }
        hasUserAdjustedCamera = true
        pendingPostSettleFit = false
        objectWillChange.send()
        suppressViewportPublish = true
        viewport.panOffset = CGSize(
            width: viewport.panOffset.width + delta.width,
            height: viewport.panOffset.height + delta.height
        )
        suppressViewportPublish = false
    }

    func resetZoomTo100() {
        hasUserAdjustedCamera = true
        pendingPostSettleFit = false
        objectWillChange.send()
        suppressViewportPublish = true
        viewport.zoomScale = 1.0
        viewport.panOffset = .zero
        suppressViewportPublish = false
    }

    func zoom(by factor: CGFloat, around anchor: CGPoint) {
        hasUserAdjustedCamera = true
        pendingPostSettleFit = false
        objectWillChange.send()
        suppressViewportPublish = true
        viewport.zoom(by: factor, around: anchor, viewportSize: currentCanvasSize)
        suppressViewportPublish = false
    }

    func stopSimulation() {
        simulationTask?.cancel()
        simulationTask = nil
        remainingSimulationSteps = 0
        isSimulating = false
    }

    private func reheatLayout(alpha: Double) {
        switch activeVisualizationMode {
        case .radialLocal:
            radialLayout.reheat(alpha: alpha)
        case .mindmapReady:
            hierarchyLayout.reheat(alpha: alpha)
        case .forceGraph:
            forceLayout.reheat(alpha: alpha)
        }
        startAnimationLoop()
    }

    private func startAnimationLoop(steps: Int = 140, delayFirstStep: Bool = false) {
        simulationTask?.cancel()
        remainingSimulationSteps = steps
        guard !graph.isEmpty, steps > 0 else {
            remainingSimulationSteps = 0
            isSimulating = false
            return
        }
        isSimulating = true
        simulationTask = Task { @MainActor [weak self] in
            if delayFirstStep { try? await Task.sleep(for: .milliseconds(32)) }
            while !Task.isCancelled {
                guard let self, self.remainingSimulationSteps > 0 else { break }
                self.remainingSimulationSteps -= 1
                let energy: Double
                let settled: Bool
                self.objectWillChange.send()
                switch self.activeVisualizationMode {
                case .radialLocal:
                    energy = self.radialLayout.step(graph: &self.graph, iterations: 1)
                    settled = self.radialLayout.isSettled(energy: energy)
                case .mindmapReady:
                    energy = self.hierarchyLayout.step(graph: &self.graph, iterations: 1)
                    settled = self.hierarchyLayout.isSettled(energy: energy)
                case .forceGraph:
                    energy = self.forceLayout.step(graph: &self.graph, iterations: 1)
                    settled = self.forceLayout.isSettled(energy: energy)
                }
                if settled && self.draggingNodeId == nil {
                    break
                }
                let frameDelay: Duration = self.graph.nodes.count > 384
                    ? .milliseconds(24)
                    : (self.graph.nodes.count > 192 ? .milliseconds(12) : .milliseconds(8))
                try? await Task.sleep(for: frameDelay)
            }
            if !Task.isCancelled {
                self?.remainingSimulationSteps = 0
                self?.isSimulating = false
                if let self, self.pendingPostSettleFit && !self.hasUserAdjustedCamera && self.draggingNodeId == nil {
                    self.pendingPostSettleFit = false
                    self.fitToScreen()
                }
            }
        }
    }
}

// MARK: - Pure Link-Topology Knowledge Graph View

/// Restrained, high-performance link-topology Knowledge Graph visualizing `note_links` (`[[WikiLinks]]`),
/// optional `#sharedTag` edges, and `entity_cross_links` across Notes, Workspace pages, and Draw.io diagrams.
/// MindMaps, and Draw.io diagrams.
@MainActor
public struct KnowledgeGraphView: View {
    public let notes: [Note]
    public let folders: [Folder]
    public let links: [NoteLink]
    public let selectedNoteId: UUID?
    public let isMiniMode: Bool
    public let showsTopControlsBar: Bool
    public let crossLinks: [EntityCrossLink]
    public let highlightedFolderId: UUID?
    public let onSelectNote: (UUID) -> Void
    public let onConnectNotes: ((UUID, UUID) -> Void)?
    public let onDisconnectNotes: ((UUID, UUID) -> Void)?
    public let onCreateNote: ((String?) -> UUID?)?
    public let onRenameNote: ((UUID, String) -> Void)?
    public let onDeleteNote: ((UUID) -> Void)?
    public let onMoveNoteToFolder: ((UUID, UUID) -> Void)?
    public let onSelectCrossLinkTarget: ((CrossLinkEntityKind, UUID) -> Void)?
    public let onOpenCrossLink: ((CrossLinkEndpoint) -> Void)?
    public let notePreviewBuilder: ((UUID, @escaping (UUID) -> Void, @escaping () -> Void) -> AnyView)?
    public let onDismissNotePreview: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var l10n = AexusLocalization.shared
    @StateObject private var session: KnowledgeGraphSession
    @StateObject private var controller: KnowledgeGraphController

    private let externalFolderFilter: Binding<UUID?>?
    private let crossLinkRepository: CrossLinkRepository?
    private var topologyMode: GraphVisualizationMode { session.mode }
    private var localDepth: Int { session.depth }
    private var includeSharedTagEdges: Bool { session.includeSharedTags }
    private var showCrossSpaceLinks: Bool { session.showCrossLinks }
    private var folderFilterId: UUID? {
        if let externalFolderFilter { return externalFolderFilter.wrappedValue }
        return session.folderId
    }
    private var searchQuery: String { session.search }
    @State private var searchTask: Task<Void, Never>?
    @State private var satellitesByAnchor: [UUID: [CrossLinkSatellite]] = [:]
    @State private var selectedEdgeId: String? = nil
    @State private var previewingNodeId: UUID? = nil
    @State private var canvasSize: CGSize = CGSize(width: 960, height: 640)
    @State private var panStartOffset: CGSize? = nil
    @State private var magnificationStartZoom: CGFloat? = nil
    @State private var isNewNodePopoverPresented: Bool = false
    @State private var newNodeTitleDraft: String = ""
    @State private var connectSourceNoteId: UUID? = nil

    public init(
        notes: [Note],
        folders: [Folder],
        links: [NoteLink],
        selectedNoteId: UUID?,
        isMiniMode: Bool = false,
        showsTopControlsBar: Bool = true,
        crossLinks: [EntityCrossLink] = [],
        highlightedFolderId: UUID? = nil,
        externalFolderFilter: Binding<UUID?>? = nil,
        session: KnowledgeGraphSession? = nil,
        crossLinkRepository: CrossLinkRepository? = nil,
        onSelectNote: @escaping (UUID) -> Void,
        onConnectNotes: ((UUID, UUID) -> Void)? = nil,
        onDisconnectNotes: ((UUID, UUID) -> Void)? = nil,
        onCreateNote: ((String?) -> UUID?)? = nil,
        onRenameNote: ((UUID, String) -> Void)? = nil,
        onDeleteNote: ((UUID) -> Void)? = nil,
        onMoveNoteToFolder: ((UUID, UUID) -> Void)? = nil,
        onSelectCrossLinkTarget: ((CrossLinkEntityKind, UUID) -> Void)? = nil,
        onOpenCrossLink: ((CrossLinkEndpoint) -> Void)? = nil,
        notePreviewBuilder: ((UUID, @escaping (UUID) -> Void, @escaping () -> Void) -> AnyView)? = nil,
        onDismissNotePreview: (() -> Void)? = nil
    ) {
        self.notes = notes
        self.folders = folders
        self.links = links
        self.selectedNoteId = selectedNoteId
        self.isMiniMode = isMiniMode
        self.showsTopControlsBar = showsTopControlsBar
        self.crossLinks = crossLinks
        self.highlightedFolderId = highlightedFolderId
        self.externalFolderFilter = externalFolderFilter
        self.crossLinkRepository = crossLinkRepository
        self.onSelectNote = onSelectNote
        self.onConnectNotes = onConnectNotes
        self.onDisconnectNotes = onDisconnectNotes
        self.onCreateNote = onCreateNote
        self.onRenameNote = onRenameNote
        self.onDeleteNote = onDeleteNote
        self.onMoveNoteToFolder = onMoveNoteToFolder
        self.onSelectCrossLinkTarget = onSelectCrossLinkTarget
        self.onOpenCrossLink = onOpenCrossLink
        self.notePreviewBuilder = notePreviewBuilder
        self.onDismissNotePreview = onDismissNotePreview
        let graphSession = session ?? KnowledgeGraphSession(isMiniMode: isMiniMode)
        _session = StateObject(wrappedValue: graphSession)
        _controller = StateObject(wrappedValue: graphSession.controller)
    }

    private var canvasBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.11, green: 0.11, blue: 0.12)
            : Color(red: 0.985, green: 0.983, blue: 0.976)
    }

    private var surfaceFill: Color {
        topologySurface(isDark: colorScheme == .dark)
    }

    private var hairlineStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
    }

    private func indexCrossSatellites(_ links: [EntityCrossLink]) {
        guard !isMiniMode else { return }
        var seenKey: Set<String> = []
        var result: [UUID: [CrossLinkSatellite]] = [:]

        for link in links {
            let noteId: UUID
            let endpoint: CrossLinkEndpoint

            if link.sourceKind == .note, link.targetKind != .note {
                noteId = link.sourceId
                endpoint = link.targetEndpoint
            } else if link.targetKind == .note, link.sourceKind != .note {
                noteId = link.targetId
                endpoint = link.sourceEndpoint
            } else {
                continue
            }

            let dedupKey = "\(noteId.uuidString)->\(endpoint.id)"
            guard seenKey.insert(dedupKey).inserted else { continue }
            let idx = result[noteId, default: []].count
            let angle = -Double.pi / 2 + Double(idx % 8) * Double.pi / 4
            let orbitRadius: CGFloat = 76 + CGFloat(idx / 8) * 56

            result[noteId, default: []].append(
                CrossLinkSatellite(
                    id: dedupKey,
                    endpoint: endpoint,
                    anchorNoteId: noteId,
                    offset: CGSize(width: cos(angle) * orbitRadius, height: sin(angle) * orbitRadius),
                    accentHex: Self.colorHex(for: endpoint.kind)
                )
            )
        }
        satellitesByAnchor = result
    }

    private static func colorHex(for kind: CrossLinkEntityKind) -> String {
        switch kind {
        case .note: return GraphTheme.accentYellowHex
        case .blockPage, .workspaceDatabase, .workspaceItem: return "#007AFF"
        case .mindMap, .mindMapNode: return "#F97316"
        case .drawioDiagram: return "#0284C7"
        }
    }

    public var body: some View {
        let _ = l10n.language
        GeometryReader { geo in
            ZStack {
                topologyCanvas(size: geo.size)
                    .clipped()

                if !isMiniMode {
                    VStack(spacing: 0) {
                        if showsTopControlsBar {
                            responsiveTopControlsBar(availableWidth: geo.size.width)
                                .padding(.horizontal, 12)
                                .padding(.top, 10)
                        }
                        Spacer()
                        bottomZoomAndLegendBar(availableWidth: geo.size.width)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 12)
                    }
                }

                if controller.graph.isEmpty && !isMiniMode {
                    emptyTopologyOverlay
                }

                if let previewId = previewingNodeId, let previewBuilder = notePreviewBuilder {
                    floatingNotePreviewOverlay(noteId: previewId, canvasSize: geo.size, builder: previewBuilder)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvasBackground)
            .clipped()
            .onAppear {
                controller.showsTopControlsBar = showsTopControlsBar
                if geo.size.width > 20, geo.size.height > 20,
                   abs(geo.size.width - canvasSize.width) > 0.5 || abs(geo.size.height - canvasSize.height) > 0.5 {
                    canvasSize = geo.size
                    controller.updateCanvasSize(geo.size)
                }
                if externalFolderFilter == nil, let highlightedFolderId { session.folderId = highlightedFolderId }
                triggerRebuild(fitCamera: false)
            }
            .onChange(of: geo.size) { _, newSize in
                guard newSize.width > 20, newSize.height > 20 else { return }
                guard abs(newSize.width - canvasSize.width) > 0.5 || abs(newSize.height - canvasSize.height) > 0.5 else { return }
                canvasSize = newSize
                controller.updateCanvasSize(newSize)
            }
            .onChange(of: notes) { _, _ in triggerRebuild(fitCamera: false) }
            .onChange(of: links) { _, _ in triggerRebuild(fitCamera: false) }
            .onChange(of: folders) { _, _ in triggerRebuild(fitCamera: false) }
            .onChange(of: selectedNoteId) { _, _ in
                if isMiniMode { triggerRebuild(fitCamera: true) }
            }
            .onChange(of: highlightedFolderId) { _, nextFolder in
                if externalFolderFilter == nil { session.folderId = nextFolder }
            }
            .onChange(of: crossLinks, initial: true) { _, links in
                if crossLinkRepository == nil { indexCrossSatellites(links) }
            }
            .task(id: showCrossSpaceLinks ? crossLinks : []) {
                guard showCrossSpaceLinks, let crossLinkRepository, !isMiniMode else { return }
                let snapshot = await Task.detached(priority: .utility) { () -> (links: [EntityCrossLink], titles: [CrossLinkEndpoint: String])? in
                    guard let links = try? crossLinkRepository.graphLinks() else { return nil }
                    let endpoints = Set(links.compactMap { link -> CrossLinkEndpoint? in
                        if link.sourceKind == .note, link.targetKind != .note { return link.targetEndpoint }
                        if link.targetKind == .note, link.sourceKind != .note { return link.sourceEndpoint }
                        return nil
                    })
                    return (links, (try? crossLinkRepository.displayTitles(for: endpoints)) ?? [:])
                }.value
                guard !Task.isCancelled, let snapshot else { return }
                indexCrossSatellites(snapshot.links)
                if session.crossLinkTitles != snapshot.titles { session.crossLinkTitles = snapshot.titles }
            }
            .onChange(of: folderFilterId) { _, _ in triggerRebuild(fitCamera: true) }
            .onChange(of: topologyMode) { _, _ in triggerRebuild(fitCamera: true) }
            .onChange(of: localDepth) { _, _ in triggerRebuild(fitCamera: true) }
            .onChange(of: session.focusNoteId) { _, _ in
                if topologyMode != .forceGraph { triggerRebuild(fitCamera: true) }
            }
            .onChange(of: includeSharedTagEdges) { _, _ in triggerRebuild(fitCamera: false) }
            .onChange(of: searchQuery) { _, query in
                searchTask?.cancel()
                if query.isEmpty {
                    triggerRebuild(fitCamera: true)
                } else {
                    searchTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(120))
                        guard !Task.isCancelled else { return }
                        triggerRebuild(fitCamera: true)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .aexusDiagramZoomCommand)) { note in
                guard !isMiniMode, let raw = note.object as? String, let cmd = DiagramZoomCommand(rawValue: raw) else { return }
                let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                switch cmd {
                case .zoomIn:
                    controller.zoom(by: 1.18, around: center)
                case .zoomOut:
                    controller.zoom(by: 0.85, around: center)
                case .reset:
                    controller.resetZoomTo100()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .aexusDiagramDeleteCommand)) { _ in
                guard !isMiniMode else { return }
                deleteSelectedEdgeIfAny()
            }
            .onDisappear {
                searchTask?.cancel()
                controller.stopSimulation()
            }
        }
    }

    // MARK: - Topology Canvas (Edges + Nodes + Cross-Links)

    private func topologyCanvas(size: CGSize) -> some View {
        let graph = controller.graph
        let viewport = controller.viewport
        let screenNodes = Dictionary(uniqueKeysWithValues: graph.nodes.map { node in
            (node.id, (point: viewport.worldToScreen(node.position, viewportSize: size),
                       diameter: topologyNodeDiameter(node, zoom: viewport.zoomScale), folderColorHex: node.folderColorHex))
        })
        let isDark = colorScheme == .dark
        let folderInks = Dictionary(uniqueKeysWithValues: Set(graph.nodes.map(\.folderColorHex)).map {
            ($0, topologyInk(hex: $0, isDark: isDark))
        })
        let folderStrokes = folderInks.mapValues { (regular: $0.opacity(isDark ? 0.58 : 0.50), dimmed: $0.opacity(isDark ? 0.28 : 0.24)) }
        let isRadial = !isMiniMode && topologyMode == .radialLocal
        let focusedId = isMiniMode ? selectedNoteId : session.focusNoteId.flatMap { id in screenNodes[id] == nil ? nil : id }
        let tracksHoverEdges = !isMiniMode && (isRadial || graph.nodes.count <= 240)
        let hoveredId = tracksHoverEdges ? controller.hoveredNodeId : nil
        let activeSpotlightId = hoveredId ?? focusedId
        let spotlightNeighbors: Set<UUID> = activeSpotlightId.map { graph.neighbors(of: $0).union([$0]) } ?? []
        let satellites = (showCrossSpaceLinks && !isMiniMode)
            ? graph.nodes.flatMap { satellitesByAnchor[$0.id] ?? [] } : []
        let visibleRect = CGRect(origin: .zero, size: size).insetBy(dx: -96, dy: -48)
        let menuState = GraphNodeMenuState(connectionOrigin: connectSourceNoteId, canPreview: notePreviewBuilder != nil,
                                          canConnect: onConnectNotes != nil, canDelete: onDeleteNote != nil)
        let showsOverviewTitles = !isMiniMode && (viewport.zoomScale >= 1.05 || (graph.nodes.count < 100 && viewport.zoomScale >= 0.56))
        let batchesOverviewDots = !isMiniMode && controller.activeVisualizationMode == .forceGraph
            && graph.nodes.count > 384 && !showsOverviewTitles
        let draggingId = controller.draggingNodeId
        func drawsDotInCanvas(_ node: GraphNode) -> Bool {
            batchesOverviewDots && node.id != focusedId && node.id != menuState.connectionOrigin && node.id != draggingId
                && (screenNodes[node.id]?.diameter ?? 20) < 20
        }
        let titleOffsets: [UUID: CGSize] = {
            if isRadial {
                return radialTitleOffsets(
                    nodes: graph.nodes, positions: screenNodes.mapValues { $0.point }, size: size, zoom: viewport.zoomScale,
                    focused: focusedId, hovered: hoveredId, showOverview: graph.nodes.count <= 100 || showsOverviewTitles
                )
            } else if !isMiniMode && topologyMode == .mindmapReady && showsOverviewTitles {
                return treeTitleOffsets(
                    nodes: graph.nodes,
                    screenNodes: screenNodes,
                    size: size
                )
            } else if !isMiniMode && showsOverviewTitles && graph.nodes.count <= 80 {
                return forceTitleOffsets(
                    nodes: graph.nodes,
                    edges: graph.edges,
                    screenNodes: screenNodes,
                    size: size,
                    focused: focusedId,
                    hovered: hoveredId
                )
            }
            return [:]
        }()
        let satelliteCenters = Dictionary(uniqueKeysWithValues: satellites.compactMap { satellite -> (String, CGPoint)? in
            guard let anchor = screenNodes[satellite.anchorNoteId]?.point else { return nil }
            let scale = max(0.62, viewport.zoomScale)
            let point = CGPoint(x: anchor.x + satellite.offset.width * scale, y: anchor.y + satellite.offset.height * scale)
            return visibleRect.contains(point) ? (satellite.id, point) : nil
        })

        return ZStack {
            Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, canvasRectSize in
                if !isMiniMode {
                    drawSubtleDotGrid(in: &context, size: canvasRectSize, viewport: viewport)
                }
                if topologyMode == .radialLocal {
                    let rings = controller.radialRings
                    let center = viewport.worldToScreen(rings.center, viewportSize: canvasRectSize)
                    for hop in 0..<rings.count {
                        let radius = rings.spacing * CGFloat(hop + 1) * viewport.zoomScale
                        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                        context.stroke(Path(ellipseIn: rect), with: .color(.secondary.opacity(0.22)),
                                       style: StrokeStyle(lineWidth: 0.8, dash: [3, 5]))
                    }
                }

                // 1. Draw cross-space satellite connectors behind note edges
                for sat in satellites {
                    guard let p1 = screenNodes[sat.anchorNoteId]?.point, let p2 = satelliteCenters[sat.id] else { continue }
                    var path = Path()
                    path.move(to: p1)
                    path.addLine(to: p2)
                    let satColor = topologyInk(hex: sat.accentHex, isDark: isDark)
                    let isActive = (focusedId == sat.anchorNoteId)
                    context.stroke(
                        path,
                        with: .color(satColor.opacity(isActive ? 0.82 : 0.58)),
                        style: StrokeStyle(lineWidth: isActive ? 1.4 : 1.15, lineCap: .round, dash: [4, 4])
                    )
                }

                // 2. Draw all Note topology edges directly from `graph.edges` (force + radial + mini)
                let isActive: (GraphEdge) -> Bool = { edge in
                    edge.id == selectedEdgeId || edge.sourceId == activeSpotlightId || edge.targetId == activeSpotlightId
                }
                let orderedEdges = activeSpotlightId == nil && selectedEdgeId == nil ? graph.edges
                    : graph.edges.filter { !isActive($0) } + graph.edges.filter(isActive)
                let normalStroke = StrokeStyle(lineWidth: 1.35, lineCap: .round)
                let spotlightStroke = StrokeStyle(lineWidth: 2.1, lineCap: .round)
                let spotlightArrowStroke = StrokeStyle(lineWidth: 2.0, lineCap: .round)
                let standardTagStroke = StrokeStyle(lineWidth: 1.0, lineCap: .round, dash: [4, 4])
                let spotlightTagStroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 4])
                let wingCos = cos(CGFloat.pi / 6.2)
                let wingSin = sin(CGFloat.pi / 6.2)

                for edge in orderedEdges {
                    guard let src = screenNodes[edge.sourceId], let dst = screenNodes[edge.targetId],
                          visibleRect.intersects(edgeDrawingBounds(from: src.point, to: dst.point)),
                          var geometry = edgeGeometry(from: src.point, to: dst.point, sourceRadius: src.diameter / 2,
                                                      targetRadius: dst.diameter / 2, kind: edge.kind) else { continue }

                    let isEdgeSelected = (edge.id == selectedEdgeId)
                    let isSpotlight = activeSpotlightId != nil && (edge.sourceId == activeSpotlightId || edge.targetId == activeSpotlightId)
                    let isEmphasized = isEdgeSelected || isSpotlight
                    let isDimmed = (activeSpotlightId != nil || selectedEdgeId != nil) && !isEdgeSelected && !isSpotlight

                    let edgeColor: Color
                    if isEdgeSelected {
                        edgeColor = Color.orange
                    } else if edge.kind == .sharedTag {
                        edgeColor = Color.primary.opacity(isSpotlight ? 0.68 : (isDimmed ? 0.47 : 0.57))
                    } else if isSpotlight {
                        edgeColor = folderInks[src.folderColorHex] ?? Color.primary
                    } else {
                        let strokes = folderStrokes[src.folderColorHex]
                        edgeColor = (isDimmed ? strokes?.dimmed : strokes?.regular) ?? Color.primary
                    }

                    let strokeStyle: StrokeStyle = edge.kind == .sharedTag
                        ? (isSpotlight ? spotlightTagStroke : standardTagStroke)
                        : (isEmphasized ? spotlightStroke : normalStroke)

                    if edge.isDirected, geometry.distance > 26 {
                        if isEmphasized {
                            // Highlighted wings have a different width from their edge.
                            context.stroke(geometry.path, with: .color(edgeColor), style: strokeStyle)
                            var arrow = Path()
                            addArrow(to: &arrow, end: geometry.end, tangent: geometry.tangent,
                                     length: 7.5, wingCos: wingCos, wingSin: wingSin)
                            context.stroke(arrow, with: .color(edgeColor), style: spotlightArrowStroke)
                            continue
                        }
                        addArrow(to: &geometry.path, end: geometry.end, tangent: geometry.tangent,
                                 length: 6, wingCos: wingCos, wingSin: wingSin)
                    }
                    context.stroke(geometry.path, with: .color(edgeColor), style: strokeStyle)
                }

                if batchesOverviewDots {
                    var surfaces = Path()
                    var dots: [GraphDotStyle: GraphDotPaths] = [:]
                    for node in graph.nodes where drawsDotInCanvas(node) {
                        guard let screen = screenNodes[node.id], visibleRect.contains(screen.point) else { continue }
                        let point = screen.point
                        let style = GraphDotStyle(folderColorHex: node.folderColorHex,
                                                  distant: focusedId != nil && !spotlightNeighbors.contains(node.id))
                        let diameter = screen.diameter
                        let circle = CGRect(x: point.x - diameter / 2, y: point.y - diameter / 2,
                                            width: diameter, height: diameter)
                        let dot = max(3, diameter * 0.34)
                        surfaces.addEllipse(in: circle)
                        dots[style, default: GraphDotPaths()].outline.addEllipse(in: circle.insetBy(dx: 0.6, dy: 0.6))
                        dots[style, default: GraphDotPaths()].center.addEllipse(in: CGRect(
                            x: point.x - dot / 2, y: point.y - dot / 2, width: dot, height: dot
                        ))
                    }
                    context.fill(surfaces, with: .color(topologySurface(isDark: isDark)))
                    for (style, paths) in dots {
                        let ink = folderInks[style.folderColorHex] ?? Color.primary
                        context.stroke(paths.outline, with: .color(ink.opacity(style.distant ? 0.62 : 0.77)), lineWidth: 1.2)
                        context.fill(paths.center, with: .color(ink.opacity(style.distant ? 0.62 : 0.86)))
                    }
                }
            }
            .background(Color.clear)
            .contentShape(Rectangle())
            .onTapGesture { location in
                if previewingNodeId != nil {
                    dismissNotePreview()
                    return
                }
                if let hitEdge = hitTestEdge(at: location, in: size, graph: graph, viewport: viewport) {
                    selectedEdgeId = (selectedEdgeId == hitEdge.id) ? nil : hitEdge.id
                    return
                }
                selectedEdgeId = nil
                connectSourceNoteId = nil
                if !isMiniMode && topologyMode != .radialLocal { session.focus(on: nil) }
            }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        if panStartOffset == nil {
                            panStartOffset = controller.viewport.panOffset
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
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        if magnificationStartZoom == nil {
                            magnificationStartZoom = controller.viewport.zoomScale
                        }
                        if let startZoom = magnificationStartZoom {
                            controller.viewport.zoomScale = GraphViewportTransform.clampedZoom(startZoom * value)
                        }
                    }
                    .onEnded { _ in
                        magnificationStartZoom = nil
                    }
            )

            // Cross-space entity satellite chips
            ForEach(satellites) { sat in
                if let screenPos = satelliteCenters[sat.id] {
                    let rawTitle = session.crossLinkTitles[sat.endpoint] ?? sat.endpoint.kind.displayName
                    let title = LaTeXDisplayFormatter.formatForDisplay(rawTitle)
                    GraphCrossLinkSatelliteChip(
                        title: title,
                        systemImage: sat.endpoint.kind.systemImage,
                        accentHex: sat.accentHex,
                        showLabel: viewport.zoomScale >= 0.72 || focusedId == sat.anchorNoteId,
                        isDimmed: focusedId != nil && focusedId != sat.anchorNoteId
                    ) {
                        if let onOpenCrossLink { onOpenCrossLink(sat.endpoint) }
                        else { onSelectCrossLinkTarget?(sat.endpoint.kind, sat.endpoint.entityId) }
                    }
                    .position(screenPos)
                }
            }

            // Note Topology Nodes (isolated leaf hover state)
            ForEach(graph.nodes) { node in
                if let screenPos = screenNodes[node.id]?.point, visibleRect.contains(screenPos) {
                    let noteId = node.id
                    let isSelected = noteId == focusedId
                    let isDimmed = !isMiniMode && activeSpotlightId != nil && !spotlightNeighbors.contains(noteId)

                    GraphTopologyNodeView(
                        node: node,
                        zoomScale: viewport.zoomScale,
                        isMiniMode: isMiniMode,
                        isSelected: isSelected,
                        isDimmed: isDimmed,
                        drawsDotInCanvas: drawsDotInCanvas(node),
                        showsTitle: isRadial ? titleOffsets[noteId] != nil : showsOverviewTitles,
                        titleOffset: titleOffsets[noteId],
                        isDark: colorScheme == .dark,
                        isEnglish: l10n.isEnglish,
                        menuState: menuState,
                        onPrimaryTap: {
                            handleNodeTap(noteId)
                        },
                        onDoubleTap: {
                            if !isMiniMode { session.focus(on: noteId) }
                            onSelectNote(noteId)
                        },
                        onDragChanged: { translationPoint in
                            if controller.draggingNodeId != noteId {
                                controller.beginDraggingNode(noteId)
                            }
                            controller.updateDraggingNode(noteId, toScreenPoint: translationPoint)
                        },
                        onDragEnded: {
                            controller.endDraggingNode(noteId, keepPinned: true)
                        },
                        onHoverChange: tracksHoverEdges ? { hovering in
                            if hovering { controller.hoveredNodeId = noteId }
                            else if controller.hoveredNodeId == noteId { controller.hoveredNodeId = nil }
                        } : nil,
                        menuItems: { nodeContextMenu(noteId) }
                    )
                    .equatable()
                    .position(screenPos)
                    .zIndex(hoveredId == noteId ? 50 : (isSelected ? 40 : 10))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .coordinateSpace(name: "knowledgeGraphCanvasSpace")
#if canImport(AppKit)
        .background(
            GraphTrackpadEventCatcher(
                isEnabled: !isMiniMode && previewingNodeId == nil,
                onScrollDelta: { dx, dy in
                    controller.pan(by: CGSize(width: dx, height: dy))
                },
                onZoomDelta: { factor, anchor in
                    controller.zoom(by: factor, around: anchor)
                }
            )
        )
#endif
    }

    private func radialTitleOffsets(
        nodes: [GraphNode], positions: [UUID: CGPoint], size: CGSize, zoom: CGFloat,
        focused: UUID?, hovered: UUID?, showOverview: Bool
    ) -> [UUID: CGSize] {
        let canvas = CGRect(origin: .zero, size: size)
        let topInset: CGFloat = showsTopControlsBar ? 60 : 24
        let bottomInset: CGFloat = 58
        let textBounds = CGRect(
            x: 14,
            y: topInset,
            width: max(0, size.width - 28),
            height: max(0, size.height - topInset - bottomInset)
        )
        let visible = nodes.compactMap { node -> (node: GraphNode, point: CGPoint, diameter: CGFloat)? in
            guard let point = positions[node.id], canvas.contains(point) else { return nil }
            return (node, point, topologyNodeDiameter(node, zoom: zoom))
        }
        var markers = GraphLabelGrid()
        var labels = GraphLabelGrid()
        for (_, point, diameter) in visible {
            let radius = diameter / 2 + 2
            markers.insert(CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
        }

        var offsets: [UUID: CGSize] = [:]
        func place(_ node: GraphNode, at point: CGPoint, diameter: CGFloat, priority: Bool) {
            let width = GraphLabelMetrics.width(for: node.displayTitle)
            let height = GraphLabelMetrics.height
            let vertical = (height + diameter) / 2 + 5
            let horizontal = (width + diameter) / 2 + 5
            let outward = point.x < canvas.midX ? -horizontal : horizontal
            let nearBottomEdge = (point.y + vertical + height * 0.5) > (textBounds.maxY - 12)
            let nearTopEdge = (point.y - vertical - height * 0.5) < (textBounds.minY + 12)
            let candidates: [CGSize]
            if nearBottomEdge && !nearTopEdge {
                candidates = [
                    CGSize(width: 0, height: -vertical), CGSize(width: 0, height: vertical),
                    CGSize(width: outward, height: 0), CGSize(width: -outward, height: 0)
                ]
            } else {
                candidates = [
                    CGSize(width: 0, height: vertical), CGSize(width: 0, height: -vertical),
                    CGSize(width: outward, height: 0), CGSize(width: -outward, height: 0)
                ]
            }
            let rectangles = candidates.map { offset in
                CGRect(x: point.x + offset.width - width / 2, y: point.y + offset.height - height / 2,
                       width: width, height: height).insetBy(dx: -2, dy: -2)
            }
            let available = rectangles.filter { textBounds.contains($0) && !labels.intersects($0) }
            guard let rect = available.first(where: { !markers.intersects($0) }) ?? (priority ? available.first : nil) else { return }
            labels.insert(rect)
            offsets[node.id] = CGSize(width: rect.midX - point.x, height: rect.midY - point.y - (diameter - height) / 2)
        }

        // Give the focus and then the hovered title room before placing the ordinary labels.
        for id in [focused, hovered].compactMap({ $0 }) where offsets[id] == nil {
            if let (node, point, diameter) = visible.first(where: { $0.node.id == id }) {
                place(node, at: point, diameter: diameter, priority: true)
            }
        }
        if showOverview {
            for (node, point, diameter) in visible where node.id != focused && node.id != hovered {
                place(node, at: point, diameter: diameter, priority: false)
            }
        }
        return offsets
    }

    /// Places ALL labels in Tree (`.mindmapReady`) mode consistently BELOW each node dot,
    /// clamping only horizontally if needed so labels never flip upward on Row 1 or clip horizontally.
    private func treeTitleOffsets(
        nodes: [GraphNode],
        screenNodes: [UUID: (point: CGPoint, diameter: CGFloat, folderColorHex: String)],
        size: CGSize
    ) -> [UUID: CGSize] {
        let canvas = CGRect(origin: .zero, size: size)
        let horizontalInset: CGFloat = 14
        let minCenterXBound = horizontalInset
        let maxCenterXBound = max(horizontalInset, size.width - horizontalInset)
        let height = GraphLabelMetrics.height
        var offsets: [UUID: CGSize] = [:]

        for node in nodes {
            guard let entry = screenNodes[node.id], canvas.contains(entry.point) else { continue }
            let point = entry.point
            let diameter = entry.diameter
            let width = GraphLabelMetrics.width(for: node.displayTitle)
            let vertical = (height + diameter) * 0.5 + 6
            let targetCenterY = point.y + vertical
            let clampedCenterX: CGFloat
            if maxCenterXBound - minCenterXBound > width {
                clampedCenterX = min(maxCenterXBound - width * 0.5, max(minCenterXBound + width * 0.5, point.x))
            } else {
                clampedCenterX = point.x
            }
            offsets[node.id] = CGSize(
                width: clampedCenterX - point.x,
                height: targetCenterY - point.y - (diameter - height) * 0.5
            )
        }
        return offsets
    }

    /// Places node labels on small/medium force-directed graphs to avoid overlapping edges, markers, and sibling labels.
    private func forceTitleOffsets(
        nodes: [GraphNode],
        edges: [GraphEdge],
        screenNodes: [UUID: (point: CGPoint, diameter: CGFloat, folderColorHex: String)],
        size: CGSize,
        focused: UUID?,
        hovered: UUID?
    ) -> [UUID: CGSize] {
        let canvas = CGRect(origin: .zero, size: size)
        let topInset: CGFloat = showsTopControlsBar ? 60 : 24
        let bottomInset: CGFloat = 58
        let textBounds = CGRect(
            x: 14,
            y: topInset,
            width: max(0, size.width - 28),
            height: max(0, size.height - topInset - bottomInset)
        )
        let visible = nodes.compactMap { node -> (node: GraphNode, point: CGPoint, diameter: CGFloat)? in
            guard let entry = screenNodes[node.id], canvas.contains(entry.point) else { return nil }
            return (node, entry.point, entry.diameter)
        }
        guard !visible.isEmpty else { return [:] }

        let centroidX = visible.reduce(CGFloat(0)) { $0 + $1.point.x } / CGFloat(visible.count)
        let centroidY = visible.reduce(CGFloat(0)) { $0 + $1.point.y } / CGFloat(visible.count)

        var markers = GraphLabelGrid()
        var labels = GraphLabelGrid()
        for (_, point, diameter) in visible {
            let radius = diameter / 2 + 3
            markers.insert(CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
        }

        // Approximate each rendered edge (including explicit-link quadratic bow) as 1 or 2 line segments.
        var edgeSegments: [(CGPoint, CGPoint)] = []
        edgeSegments.reserveCapacity(edges.count * 2)
        for edge in edges {
            guard let src = screenNodes[edge.sourceId], let dst = screenNodes[edge.targetId] else { continue }
            let dx = dst.point.x - src.point.x
            let dy = dst.point.y - src.point.y
            let distance = hypot(dx, dy)
            guard distance > 2 else { continue }
            let ux = dx / distance
            let uy = dy / distance
            let startInset = min(distance * 0.45, src.diameter * 0.5 + 1)
            let endInset = min(distance * 0.45, dst.diameter * 0.5 + 1)
            let start = CGPoint(x: src.point.x + ux * startInset, y: src.point.y + uy * startInset)
            let end = CGPoint(x: dst.point.x - ux * endInset, y: dst.point.y - uy * endInset)
            if edge.kind == .explicitLink {
                let curve = min(22, distance * 0.08)
                let ctrl = CGPoint(
                    x: (start.x + end.x) * 0.5 - uy * curve,
                    y: (start.y + end.y) * 0.5 + ux * curve
                )
                let apex = CGPoint(
                    x: 0.25 * start.x + 0.5 * ctrl.x + 0.25 * end.x,
                    y: 0.25 * start.y + 0.5 * ctrl.y + 0.25 * end.y
                )
                edgeSegments.append((start, apex))
                edgeSegments.append((apex, end))
            } else {
                edgeSegments.append((start, end))
            }
        }

        var offsets: [UUID: CGSize] = [:]
        func place(_ node: GraphNode, at point: CGPoint, diameter: CGFloat) {
            let width = GraphLabelMetrics.width(for: node.displayTitle)
            let height = GraphLabelMetrics.height
            let vertical = (height + diameter) / 2 + 7
            let horizontal = (width + diameter) / 2 + 9
            let outwardX: CGFloat = point.x < centroidX ? -horizontal : horizontal
            let topClearance = point.y - (vertical + height * 0.5)
            let bottomClearance = textBounds.maxY - (point.y + vertical + height * 0.5)
            let preferBelow: Bool
            if topClearance < textBounds.minY + 18 {
                preferBelow = true
            } else if bottomClearance < 18 {
                preferBelow = false
            } else {
                preferBelow = point.y >= centroidY
            }
            let outwardY: CGFloat = preferBelow ? vertical : -vertical
            let candidates: [(offset: CGSize, prefCost: Int)] = [
                (CGSize(width: 0, height: outwardY), 0),
                (CGSize(width: 0, height: -outwardY), 1),
                (CGSize(width: outwardX, height: 0), 2),
                (CGSize(width: -outwardX, height: 0), 3),
                (CGSize(width: outwardX * 0.65, height: outwardY), 4),
                (CGSize(width: outwardX * 0.65, height: -outwardY), 5)
            ]

            var bestRect: CGRect?
            var bestScore = Int.max
            for candidate in candidates {
                let rect = CGRect(
                    x: point.x + candidate.offset.width - width * 0.5,
                    y: point.y + candidate.offset.height - height * 0.5,
                    width: width,
                    height: height
                )
                let padded = rect.insetBy(dx: -3, dy: -3)
                var score = candidate.prefCost
                if !textBounds.contains(rect) { score += 400 }
                if labels.intersects(padded) { score += 65 }
                if markers.intersects(padded) { score += 45 }
                let edgeCheckRect = rect.insetBy(dx: -4, dy: -4)
                for (p1, p2) in edgeSegments {
                    if Self.segmentIntersectsRect(p1, p2, edgeCheckRect) {
                        score += 18
                    }
                }
                if score < bestScore {
                    bestScore = score
                    bestRect = rect
                    if score == 0 { break }
                }
            }

            if var rect = bestRect {
                if textBounds.width >= width {
                    rect.origin.x = min(textBounds.maxX - width, max(textBounds.minX, rect.origin.x))
                }
                if textBounds.height >= height {
                    rect.origin.y = min(textBounds.maxY - height, max(textBounds.minY, rect.origin.y))
                }
                labels.insert(rect.insetBy(dx: -2, dy: -2))
                offsets[node.id] = CGSize(
                    width: rect.midX - point.x,
                    height: rect.midY - point.y - (diameter - height) * 0.5
                )
            }
        }

        // Priority: focused, hovered, then highest-degree nodes first so hubs claim clean spots.
        let ordered = visible.sorted { lhs, rhs in
            let lPri = (lhs.node.id == focused ? 2 : 0) + (lhs.node.id == hovered ? 1 : 0)
            let rPri = (rhs.node.id == focused ? 2 : 0) + (rhs.node.id == hovered ? 1 : 0)
            if lPri != rPri { return lPri > rPri }
            if lhs.node.degree != rhs.node.degree { return lhs.node.degree > rhs.node.degree }
            return lhs.node.id < rhs.node.id
        }
        for (node, point, diameter) in ordered {
            place(node, at: point, diameter: diameter)
        }
        return offsets
    }

    private static func segmentIntersectsRect(_ p1: CGPoint, _ p2: CGPoint, _ rect: CGRect) -> Bool {
        if max(p1.x, p2.x) < rect.minX || min(p1.x, p2.x) > rect.maxX ||
           max(p1.y, p2.y) < rect.minY || min(p1.y, p2.y) > rect.maxY {
            return false
        }
        if rect.contains(p1) || rect.contains(p2) { return true }
        let dx = p2.x - p1.x
        let dy = p2.y - p1.y
        var t0: CGFloat = 0
        var t1: CGFloat = 1
        let tests: [(CGFloat, CGFloat)] = [
            (-dx, p1.x - rect.minX),
            (dx, rect.maxX - p1.x),
            (-dy, p1.y - rect.minY),
            (dy, rect.maxY - p1.y)
        ]
        for (p, q) in tests {
            if abs(p) < 1e-6 {
                if q < 0 { return false }
            } else {
                let r = q / p
                if p < 0 {
                    if r > t1 { return false }
                    if r > t0 { t0 = r }
                } else {
                    if r < t0 { return false }
                    if r < t1 { t1 = r }
                }
            }
        }
        return t0 <= t1
    }

    @ViewBuilder
    private func nodeContextMenu(_ noteId: UUID) -> some View {
        if !isMiniMode {
            Button(L10n.t("打开笔记", "Open Note")) {
                session.focus(on: noteId)
                onSelectNote(noteId)
            }
            if notePreviewBuilder != nil {
                Button(L10n.t("悬浮预览笔记", "Quick Preview Note")) {
                    session.focus(on: noteId)
                    previewingNodeId = noteId
                }
            }
            if onConnectNotes != nil {
                Button(connectSourceNoteId == noteId ? L10n.t("取消连线起点", "Cancel Link Origin") : L10n.t("设为连线起点…", "Set as Link Origin…")) {
                    connectSourceNoteId = connectSourceNoteId == noteId ? nil : noteId
                }
                if let srcId = connectSourceNoteId, srcId != noteId {
                    Button(L10n.t("连接到此节点", "Connect to This Node")) {
                        onConnectNotes?(srcId, noteId)
                        connectSourceNoteId = nil
                    }
                }
            }
            Button(L10n.t("聚焦局部子图", "Focus Local Subgraph")) {
                session.focus(on: noteId)
                session.mode = .radialLocal
            }
            if let onDeleteNote {
                Divider()
                Button(L10n.t("移至废纸篓", "Move to Trash"), role: .destructive) {
                    onDeleteNote(noteId)
                }
            }
        }
    }

    // MARK: - Responsive Top Controls Bar (`ViewThatFits`)

    private func responsiveTopControlsBar(availableWidth: CGFloat) -> some View {
        ViewThatFits(in: .horizontal) {
            // Wide tier (>= 680pt)
            HStack(spacing: 8) {
                topologyModeCapsule(compact: false)
                if topologyMode == .radialLocal {
                    hopSelectorPill
                }
                searchFilterChip(width: 170)
                Spacer(minLength: 6)
                sharedTagToggleChip(showLabel: true)
                crossLinkToggleChip(showLabel: true)
                reheatButton(showLabel: true)
                overflowActionsMenu
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(hairlineStroke, lineWidth: 0.8))

            // Compact tier (460–679pt)
            HStack(spacing: 6) {
                layoutMenu
                if topologyMode == .radialLocal {
                    hopSelectorPill
                }
                searchFilterChip(width: 128)
                Spacer(minLength: 4)
                reheatButton(showLabel: false)
                overflowActionsMenu
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(hairlineStroke, lineWidth: 0.8))

            // Narrow tier (< 460pt, e.g. 860x540 with sidebar)
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    layoutMenu
                    Spacer(minLength: 4)
                    reheatButton(showLabel: false)
                    overflowActionsMenu
                }
                HStack(spacing: 6) {
                    searchFilterChip(width: nil)
                    if topologyMode == .radialLocal { hopSelectorPill }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hairlineStroke, lineWidth: 0.8))
        }
        .frame(maxWidth: max(220, availableWidth - 24))
    }

    private func topologyModeCapsule(compact: Bool) -> some View {
        HStack(spacing: 3) {
            modePillButton(.forceGraph, title: compact ? L10n.t("全局", "Global") : L10n.t("全局拓扑", "Global Topology"), icon: "circle.hexagongrid.fill")
            modePillButton(.radialLocal, title: L10n.t("局部", "Local"), icon: "target")
            modePillButton(.mindmapReady, title: L10n.t("层级", "Tree"), icon: "point.3.connected.trianglepath.dotted")
        }
        .padding(2)
        .background(surfaceFill.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var layoutMenu: some View {
        Menu {
            Picker(L10n.t("图谱布局", "Graph Layout"), selection: $session.mode) {
                Label(L10n.t("全局拓扑", "Global Topology"), systemImage: GraphVisualizationMode.forceGraph.systemImage).tag(GraphVisualizationMode.forceGraph)
                Label(L10n.t("局部", "Local"), systemImage: GraphVisualizationMode.radialLocal.systemImage).tag(GraphVisualizationMode.radialLocal)
                Label(L10n.t("层级", "Tree"), systemImage: GraphVisualizationMode.mindmapReady.systemImage).tag(GraphVisualizationMode.mindmapReady)
            }
        } label: {
            Label(L10n.t("布局", "Layout"), systemImage: topologyMode.systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.primary)
        }
        .menuStyle(.borderlessButton)
        .tint(.primary)
        .fixedSize()
        .aexusPointingHand()
        .help(L10n.t("切换图谱布局", "Switch topology layout"))
    }

    private func modePillButton(_ mode: GraphVisualizationMode, title: String, icon: String) -> some View {
        let isSelected = (topologyMode == mode)
        let accentInk = GraphTheme.accessibleAccentInk(for: colorScheme)
        return Button {
            session.mode = mode
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? accentInk : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(isSelected ? GraphTheme.accentYellow.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(reduceMotion ? nil : AexusMotion.microHover, value: isSelected)
    }

    private var hopSelectorPill: some View {
        let accentInk = GraphTheme.accessibleAccentInk(for: colorScheme)
        return HStack(spacing: 2) {
            ForEach([1, 2, 3], id: \.self) { hop in
                let active = (localDepth == hop)
                Button {
                    session.depth = hop
                } label: {
                    Text("\(hop)H")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(active ? accentInk : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(active ? GraphTheme.accentYellow.opacity(0.15) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("显示 \(hop) 跳内的节点", "Show nodes within \(hop) \(hop == 1 ? "hop" : "hops")"))
            }
        }
        .padding(2)
        .background(surfaceFill.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func searchFilterChip(width: CGFloat?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
            TextField(L10n.t("筛选节点…", "Filter nodes…"), text: $session.search)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
            if !searchQuery.isEmpty {
                Button {
                    session.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("清空筛选", "Clear filter"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .frame(width: width)
        .background(surfaceFill.opacity(0.8), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(hairlineStroke, lineWidth: 0.7))
    }

    private func sharedTagToggleChip(showLabel: Bool) -> some View {
        Button {
            session.includeSharedTags.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "number")
                    .font(.system(size: 11, weight: .semibold))
                if showLabel {
                    Text(L10n.t("标签关联", "Tag Links"))
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(includeSharedTagEdges ? GraphTheme.accessibleAccentInk(for: colorScheme) : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(includeSharedTagEdges ? GraphTheme.accentYellow.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .help(L10n.t("显示同标签笔记间的隐式关联边", "Show implicit edges between notes sharing tags"))
    }

    private func crossLinkToggleChip(showLabel: Bool) -> some View {
        Button {
            session.showCrossLinks.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 11, weight: .semibold))
                if showLabel {
                    Text(L10n.t("跨模块关联", "Cross-Links"))
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(showCrossSpaceLinks ? Color.blue : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(showCrossSpaceLinks ? Color.blue.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .help(L10n.t("显示笔记与块页面、节点流图间的双向关联", "Show cross-module links across Pages and Node Flow"))
    }

    private func reheatButton(showLabel: Bool) -> some View {
        Button {
            controller.resetAndReheat(centerNoteId: controller.lastCenterNoteId)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                if showLabel {
                    Text(L10n.t("重排", "Relayout"))
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(surfaceFill.opacity(0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .help(L10n.t("重排当前布局并适配窗口", "Re-run layout and fit to view"))
    }

    private var overflowActionsMenu: some View {
        Menu {
            Button {
                session.includeSharedTags.toggle()
            } label: {
                Label(
                    includeSharedTagEdges ? L10n.t("隐藏标签隐式边", "Hide Shared-Tag Edges") : L10n.t("显示标签隐式边", "Show Shared-Tag Edges"),
                    systemImage: "number"
                )
            }
            Button {
                session.showCrossLinks.toggle()
            } label: {
                Label(
                    showCrossSpaceLinks ? L10n.t("隐藏跨模块链接", "Hide Cross-Module Links") : L10n.t("显示跨模块链接", "Show Cross-Module Links"),
                    systemImage: "link"
                )
            }
            if folderFilterId != nil {
                Button(L10n.t("清除文件夹筛选", "Clear Folder Filter")) {
                    setFolderFilter(nil)
                }
            }
            if !folders.isEmpty {
                Menu(L10n.t("按文件夹筛选", "Filter by Folder")) {
                    Button(L10n.t("全部文件夹", "All Folders")) {
                        setFolderFilter(nil)
                    }
                    ForEach(folders) { folder in
                        Button(folder.name) {
                            setFolderFilter(folder.id)
                        }
                    }
                }
            }
            if onCreateNote != nil {
                Divider()
                Button {
                    newNodeTitleDraft = ""
                    isNewNodePopoverPresented = true
                } label: {
                    Label(L10n.t("新建笔记节点…", "New Note Node…"), systemImage: "plus")
                }
            }
            if selectedEdgeId != nil && onDisconnectNotes != nil {
                Divider()
                Button(L10n.t("断开选中连线", "Disconnect Selected Link"), role: .destructive) {
                    deleteSelectedEdgeIfAny()
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color.secondary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .tint(.secondary)
        .fixedSize()
        .aexusPointingHand()
        .help(L10n.t("更多图谱操作", "More topology actions"))
        .popover(isPresented: $isNewNodePopoverPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("新建知识节点", "New Note Node"))
                    .font(.system(size: 13, weight: .semibold))
                TextField(L10n.t("输入笔记标题…", "Enter note title…"), text: $newNodeTitleDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .onSubmit {
                        commitCreateNote()
                    }
                HStack {
                    Spacer()
                    Button(L10n.t("取消", "Cancel")) {
                        isNewNodePopoverPresented = false
                    }
                    .buttonStyle(.plain)
                    Button(L10n.t("创建", "Create")) {
                        commitCreateNote()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(GraphTheme.accessibleAccentInk(for: colorScheme))
                }
            }
            .padding(14)
        }
    }

    // MARK: - Bottom Zoom & Stats Pill

    private func bottomZoomAndLegendBar(availableWidth: CGFloat) -> some View {
        let zoomPct = Int((controller.viewport.zoomScale * 100).rounded())
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                if showsTopControlsBar {
                    statsSummaryPill
                }
                Spacer(minLength: 8)
                if let connectSrc = connectSourceNoteId,
                   let srcTitle = controller.graph.node(for: connectSrc)?.displayTitle {
                    HStack(spacing: 6) {
                        Text(L10n.t("连线起点: \(srcTitle) · 点击目标节点完成连线", "Linking from \(srcTitle) · Click a target node to connect"))
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        Button(L10n.t("取消", "Cancel")) { connectSourceNoteId = nil }
                            .buttonStyle(.plain)
                            .foregroundStyle(GraphTheme.accessibleAccentInk(for: colorScheme))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                }
                zoomPill(zoomPct: zoomPct)
            }

            HStack(spacing: 8) {
                if showsTopControlsBar {
                    statsSummaryPill
                }
                Spacer(minLength: 4)
                zoomPill(zoomPct: zoomPct)
            }
        }
        .frame(maxWidth: max(220, availableWidth - 24))
    }

    private var statsSummaryPill: some View {
        let nodeCount = controller.graph.nodes.count
        let edgeCount = controller.graph.edges.count
        return HStack(spacing: 6) {
            Circle()
                .fill(GraphTheme.accentYellow)
                .frame(width: 6, height: 6)
            Text(L10n.t(
                "\(nodeCount) 节点 · \(edgeCount) 链接",
                "\(nodeCount) \(nodeCount == 1 ? "Node" : "Nodes") · \(edgeCount) \(edgeCount == 1 ? "Link" : "Links")"
            ))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(hairlineStroke, lineWidth: 0.7))
    }

    private func zoomPill(zoomPct: Int) -> some View {
        let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
        return HStack(spacing: 4) {
            Button {
                controller.zoom(by: 0.85, around: center)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10.5, weight: .bold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("缩小图谱 (⌘-)", "Zoom Out (⌘-)"))

            Button {
                controller.resetZoomTo100()
            } label: {
                Text("\(zoomPct)%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .frame(minWidth: 38)
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("重置为 100% 缩放 (⌘0)", "Reset Zoom to 100% (⌘0)"))

            Button {
                controller.zoom(by: 1.18, around: center)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .bold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("放大图谱 (⌘+)", "Zoom In (⌘+)"))

            Button {
                controller.fitToScreen()
            } label: {
                Image(systemName: "viewfinder")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("适配全图到视图", "Fit Graph to View"))
        }
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(hairlineStroke, lineWidth: 0.7))
    }

    private var emptyTopologyOverlay: some View {
        let isFiltered = !searchQuery.isEmpty || folderFilterId != nil
        return VStack(spacing: 8) {
            Image(systemName: "circle.hexagongrid")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Color.secondary)
            Text(isFiltered ? L10n.t("没有匹配的节点", "No matching nodes") : L10n.t("暂无笔记拓扑节点", "No topology nodes yet"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.primary)
            if isFiltered {
                Button(L10n.t("清除筛选", "Clear Filter")) {
                    session.search = ""
                    setFolderFilter(nil)
                }
                .buttonStyle(.link)
                .aexusPointingHand()
            } else if onCreateNote != nil {
                Button(L10n.t("新建笔记", "New Note")) { isNewNodePopoverPresented = true }
                    .buttonStyle(.link)
                    .aexusPointingHand()
            }
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(hairlineStroke, lineWidth: 0.8))
    }

    private func floatingNotePreviewOverlay(
        noteId: UUID,
        canvasSize: CGSize,
        builder: (UUID, @escaping (UUID) -> Void, @escaping () -> Void) -> AnyView
    ) -> some View {
        let cardDim = GraphNotePreviewLayout.cardSize(for: canvasSize)
        return ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture(perform: dismissNotePreview)

            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Spacer()
                    Button {
                        session.focus(on: noteId)
                        dismissNotePreview()
                        onSelectNote(noteId)
                    } label: {
                        Label(L10n.t("打开原笔记", "Open Note"), systemImage: "doc.text")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                    }
                    .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
                    .aexusPointingHand()
                    .accessibilityLabel(L10n.t("打开原笔记", "Open Note"))
                    .help(L10n.t("在笔记中打开原笔记", "Open in Notes"))

                    Button(role: .cancel, action: dismissNotePreview) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 30, height: 26)
                    }
                    .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
                    .aexusPointingHand()
                    .accessibilityLabel(L10n.t("关闭预览", "Close Preview"))
                    .help(L10n.t("关闭预览 (Esc)", "Close Preview (Esc)"))
                    .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 8)
                .frame(height: 34)
                .background(surfaceFill)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(hairlineStroke).frame(height: 1)
                }

                builder(noteId, { nextId in previewingNodeId = nextId }, dismissNotePreview)
            }
            .frame(width: cardDim.width, height: cardDim.height)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(hairlineStroke, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.22), radius: 20, y: 8)
        }
    }

    private func dismissNotePreview() {
        guard previewingNodeId != nil else { return }
        previewingNodeId = nil
        onDismissNotePreview?()
    }

    // MARK: - Helpers & Drawing

    private func handleNodeTap(_ noteId: UUID) {
        if let srcId = connectSourceNoteId, srcId != noteId {
            onConnectNotes?(srcId, noteId)
            connectSourceNoteId = nil
            return
        }
        selectedEdgeId = nil
        if isMiniMode {
            onSelectNote(noteId)
        } else if let _ = notePreviewBuilder {
            session.focus(on: noteId)
            previewingNodeId = noteId
        } else {
            session.focus(on: noteId)
            onSelectNote(noteId)
        }
    }

    private func commitCreateNote() {
        let title = newNodeTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isNewNodePopoverPresented = false
        newNodeTitleDraft = ""
        if let createdId = onCreateNote?(title.isEmpty ? nil : title) {
            session.focus(on: createdId, centerCamera: true)
        }
    }

    private func deleteSelectedEdgeIfAny() {
        guard let edgeId = selectedEdgeId,
              let edge = controller.graph.edges.first(where: { $0.id == edgeId }),
              edge.kind == .explicitLink else { return }
        onDisconnectNotes?(edge.sourceId, edge.targetId)
        selectedEdgeId = nil
    }

    private func triggerRebuild(fitCamera: Bool) {
        controller.showsTopControlsBar = showsTopControlsBar
        controller.rebuild(
            notes: notes,
            folders: folders,
            links: links,
            selectedNoteId: isMiniMode ? selectedNoteId : session.focusNoteId,
            isLocalScope: topologyMode == .radialLocal,
            localDepth: localDepth,
            includeSharedTagEdges: includeSharedTagEdges,
            folderFilterId: folderFilterId,
            searchQuery: searchQuery,
            visualizationMode: topologyMode,
            preservePositions: true,
            fitCamera: fitCamera
        )
        if !isMiniMode, topologyMode == .radialLocal {
            session.focus(on: controller.lastCenterNoteId)
        }
        session.syncMetrics(from: controller.graph)
    }

    private func setFolderFilter(_ id: UUID?) {
        if let externalFolderFilter { externalFolderFilter.wrappedValue = id }
        else { session.folderId = id }
    }

    private func hitTestEdge(
        at screenPoint: CGPoint,
        in size: CGSize,
        graph: KnowledgeGraph,
        viewport: GraphViewportTransform
    ) -> GraphEdge? {
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        for edge in graph.edges where edge.kind == .explicitLink {
            guard let src = nodeById[edge.sourceId], let dst = nodeById[edge.targetId] else { continue }
            let a = viewport.worldToScreen(src.position, viewportSize: size)
            let b = viewport.worldToScreen(dst.position, viewportSize: size)
            guard edgeDrawingBounds(from: a, to: b).contains(screenPoint) else { continue }
            if let geometry = edgeGeometry(from: a, to: b, sourceRadius: topologyNodeDiameter(src, zoom: viewport.zoomScale) / 2,
                                           targetRadius: topologyNodeDiameter(dst, zoom: viewport.zoomScale) / 2, kind: edge.kind),
               geometry.path.strokedPath(StrokeStyle(lineWidth: 14, lineCap: .round)).contains(screenPoint) {
                return edge
            }
        }
        return nil
    }

    private func edgeDrawingBounds(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            .insetBy(dx: -22, dy: -22)
    }

    private func edgeGeometry(
        from a: CGPoint, to b: CGPoint, sourceRadius: CGFloat, targetRadius: CGFloat, kind: GraphEdgeKind
    ) -> (path: Path, end: CGPoint, tangent: CGVector, distance: CGFloat)? {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let distance = hypot(dx, dy)
        guard distance > 1 else { return nil }
        let ux = dx / distance
        let uy = dy / distance
        let startInset = min(distance * 0.45, sourceRadius + 1)
        let endInset = min(distance * 0.45, targetRadius + 1)
        let start = CGPoint(x: a.x + ux * startInset, y: a.y + uy * startInset)
        let end = CGPoint(x: b.x - ux * endInset, y: b.y - uy * endInset)
        let midX = (start.x + end.x) / 2
        var path = Path()
        path.move(to: start)
        var lastControl = start
        if topologyMode == .mindmapReady {
            lastControl = CGPoint(x: midX, y: end.y)
            path.addCurve(to: end, control1: CGPoint(x: midX, y: start.y), control2: lastControl)
        } else if kind == .explicitLink {
            let curve = min(22, distance * 0.08)
            lastControl = CGPoint(x: midX - uy * curve, y: (start.y + end.y) / 2 + ux * curve)
            path.addQuadCurve(to: end, control: lastControl)
        } else {
            path.addLine(to: end)
        }
        return (path, end, CGVector(dx: end.x - lastControl.x, dy: end.y - lastControl.y), distance)
    }

    private func addArrow(to path: inout Path, end: CGPoint, tangent: CGVector, length: CGFloat, wingCos: CGFloat, wingSin: CGFloat) {
        let magnitude = hypot(tangent.dx, tangent.dy)
        let ux = magnitude == 0 ? 1 : tangent.dx / magnitude
        let uy = magnitude == 0 ? 0 : tangent.dy / magnitude
        let back = CGPoint(x: end.x - length * ux * wingCos, y: end.y - length * uy * wingCos)
        let wing = CGVector(dx: length * uy * wingSin, dy: -length * ux * wingSin)
        path.move(to: end)
        path.addLine(to: CGPoint(x: back.x + wing.dx, y: back.y + wing.dy))
        path.move(to: end)
        path.addLine(to: CGPoint(x: back.x - wing.dx, y: back.y - wing.dy))
    }

    private func drawSubtleDotGrid(in context: inout GraphicsContext, size: CGSize, viewport: GraphViewportTransform) {
        let step = max(18.0, 26.0 * min(1.5, max(0.6, viewport.zoomScale)))
        let startX = (size.width * 0.5 + viewport.panOffset.width).truncatingRemainder(dividingBy: step)
        let startY = (size.height * 0.5 + viewport.panOffset.height).truncatingRemainder(dividingBy: step)
        let dotColor = colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)

        var path = Path()
        var x = startX < 0 ? startX + step : startX
        while x < size.width {
            var y = startY < 0 ? startY + step : startY
            while y < size.height {
                path.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6))
                y += step
            }
            x += step
        }
        context.fill(path, with: .color(dotColor))
    }
}

private func topologyNodeDiameter(_ node: GraphNode, zoom: CGFloat) -> CGFloat {
    let base: Double = node.isPinned ? 6.5 : 5.5
    let degreeBoost = min(5.5, sqrt(Double(max(0, node.degree))) * 2.0)
    let clampedZoom = min(1.35, max(0.65, zoom))
    return max(9, min(25, CGFloat((base + degreeBoost) * 2.0) * clampedZoom))
}

private func topologySurface(isDark: Bool) -> Color {
    isDark ? Color(red: 0.16, green: 0.16, blue: 0.18) : .white
}

private func topologyCanvasBackground(isDark: Bool) -> Color {
    isDark
        ? Color(red: 0.11, green: 0.11, blue: 0.12)
        : Color(red: 0.985, green: 0.983, blue: 0.976)
}

private func topologyInk(hex: String, isDark: Bool) -> Color {
    let color = GraphTheme.parseHexColor(hex)
    let tone = 0.21 * color.red + 0.72 * color.green + 0.07 * color.blue
    let blend = isDark ? max(0.18, (0.61 - tone) / max(0.01, 1 - tone)) : max(0.20, (tone - 0.37) / max(0.01, tone))
    let neutral = isDark ? blend : 0
    return Color(.sRGB, red: color.red * (1 - blend) + neutral,
                 green: color.green * (1 - blend) + neutral,
                 blue: color.blue * (1 - blend) + neutral)
}

private enum GraphLabelMetrics {
    static let height: CGFloat = 20
    private static let widths = AexusLRUCache<String, CGFloat>(maxCount: 1_024)

    static func width(for title: String) -> CGFloat {
        widths.getOrInsert(forKey: title) {
            let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            return min(210, ceil((title as NSString).size(withAttributes: [.font: font]).width) + 2) + 12
        } ?? 222
    }
}

/// Screen-space label and glyph bounds are queried only in the buckets they share.
private struct GraphLabelGrid {
    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }
    private var cells: [Cell: [CGRect]] = [:]

    private func rows(for rect: CGRect) -> ClosedRange<Int> {
        Int(floor(rect.minY / 32))...Int(floor(rect.maxY / 32))
    }

    private func columns(for rect: CGRect) -> ClosedRange<Int> {
        Int(floor(rect.minX / 48))...Int(floor(rect.maxX / 48))
    }

    mutating func insert(_ rect: CGRect) {
        for y in rows(for: rect) {
            for x in columns(for: rect) { cells[Cell(x: x, y: y), default: []].append(rect) }
        }
    }

    func intersects(_ rect: CGRect) -> Bool {
        for y in rows(for: rect) {
            for x in columns(for: rect) where cells[Cell(x: x, y: y)]?.contains(where: rect.intersects) == true {
                return true
            }
        }
        return false
    }
}

// MARK: - Isolated Leaf Topology Node View (Zero Root Hover Invalidation)

private struct GraphNodeMenuState: Equatable {
    let connectionOrigin: UUID?
    let canPreview: Bool
    let canConnect: Bool
    let canDelete: Bool
}

private struct GraphDotStyle: Hashable {
    let folderColorHex: String
    let distant: Bool
}

private struct GraphDotPaths {
    var outline = Path()
    var center = Path()
}

private struct GraphTopologyNodeView<MenuItems: View>: View, Equatable {
    let node: GraphNode
    let zoomScale: CGFloat
    let isMiniMode: Bool
    let isSelected: Bool
    let isDimmed: Bool
    let drawsDotInCanvas: Bool
    let showsTitle: Bool
    let titleOffset: CGSize?
    let isDark: Bool
    let isEnglish: Bool
    let menuState: GraphNodeMenuState
    let onPrimaryTap: () -> Void
    let onDoubleTap: () -> Void
    let onDragChanged: (CGPoint) -> Void
    let onDragEnded: () -> Void
    let onHoverChange: ((Bool) -> Void)?
    let menuItems: () -> MenuItems

    @State private var isHovered: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (lhs: GraphTopologyNodeView, rhs: GraphTopologyNodeView) -> Bool {
        lhs.node.id == rhs.node.id &&
        lhs.node.title == rhs.node.title &&
        lhs.node.degree == rhs.node.degree &&
        lhs.node.folderColorHex == rhs.node.folderColorHex &&
        lhs.node.isPinned == rhs.node.isPinned &&
        lhs.zoomScale == rhs.zoomScale &&
        lhs.isMiniMode == rhs.isMiniMode &&
        lhs.isSelected == rhs.isSelected &&
        lhs.menuState == rhs.menuState &&
        lhs.isDimmed == rhs.isDimmed &&
        lhs.drawsDotInCanvas == rhs.drawsDotInCanvas &&
        lhs.showsTitle == rhs.showsTitle &&
        lhs.titleOffset == rhs.titleOffset &&
        (lhs.onHoverChange == nil) == (rhs.onHoverChange == nil) &&
        lhs.isDark == rhs.isDark &&
        lhs.isEnglish == rhs.isEnglish
    }

    var body: some View {
        let usesNativeMarker = !drawsDotInCanvas || isHovered
        let outline = usesNativeMarker ? topologyInk(hex: node.folderColorHex, isDark: isDark) : Color.clear
        let isDistant = isDimmed && !isHovered
        let isConnectOrigin = menuState.connectionOrigin == node.id
        let effectiveDiameter = topologyNodeDiameter(node, zoom: zoomScale)
        let fillSurface = topologySurface(isDark: isDark)
        let canvasHalo = topologyCanvasBackground(isDark: isDark)
        let nodeTooltip = L10n.t(
            "\(node.displayTitle) · \(node.degree) 条关联",
            "\(node.displayTitle) · \(node.degree) \(node.degree == 1 ? "connection" : "connections")"
        )

        Group {
            if usesNativeMarker {
                ZStack {
                    Circle()
                        .fill(fillSurface)
                        .frame(width: effectiveDiameter, height: effectiveDiameter)
                        .overlay {
                            Circle()
                                .fill(
                                    GraphTheme.swiftUIColor(
                                        hex: node.folderColorHex,
                                        opacity: isSelected || isConnectOrigin
                                            ? (isDark ? 0.30 : 0.22)
                                            : (isHovered ? (isDark ? 0.24 : 0.18) : (isDistant ? 0.08 : (isDark ? 0.16 : 0.12)))
                                    )
                                )
                        }
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isConnectOrigin
                                        ? Color.orange
                                        : (isSelected
                                            ? outline
                                            : outline.opacity(isHovered ? 0.92 : (isDistant ? 0.38 : 0.62))),
                                    lineWidth: (isSelected || isConnectOrigin) ? 2.0 : (isHovered ? 1.6 : 1.15)
                                )
                        )
                        .shadow(
                            color: (isHovered || isSelected ? outline.opacity(isDark ? 0.36 : 0.22) : Color.black.opacity(isDark ? 0.22 : 0.06)),
                            radius: isHovered || isSelected ? 7 : 2.5,
                            y: 1
                        )

                    Circle()
                        .fill(outline.opacity(isDistant ? 0.48 : 0.92))
                        .frame(
                            width: max(4.5, effectiveDiameter * (isSelected || isHovered ? 0.50 : 0.46)),
                            height: max(4.5, effectiveDiameter * (isSelected || isHovered ? 0.50 : 0.46))
                        )
                }
            } else {
                // The native view still owns hit testing, gestures, menus and accessibility.
                Color.clear.frame(width: effectiveDiameter, height: effectiveDiameter)
            }
        }
        .scaleEffect(isHovered ? 1.14 : 1)
        .overlay(alignment: .bottom) {
            if showsTitle || isSelected || isHovered {
                Text(node.displayTitle)
                    .font(.system(size: isMiniMode ? 10 : 11, weight: isSelected || isHovered ? .semibold : .medium))
                    .foregroundStyle(Color.primary.opacity(isDistant ? 0.64 : 0.96))
                    .lineLimit(1)
                    .frame(maxWidth: isMiniMode ? 104 : 210)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .frame(height: titleOffset == nil ? nil : GraphLabelMetrics.height)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(canvasHalo.opacity(isHovered || isSelected ? 0.98 : 0.95))
                            .shadow(color: canvasHalo.opacity(0.96), radius: 5, x: 0, y: 0)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                isSelected
                                    ? outline.opacity(0.56)
                                    : (isHovered ? Color.primary.opacity(0.18) : Color.primary.opacity(isDark ? 0.08 : 0.05)),
                                lineWidth: 0.7
                            )
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .offset(titleOffset ?? CGSize(width: 0, height: effectiveDiameter * 0.5 + 15))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .help(isMiniMode ? node.displayTitle : nodeTooltip)
        .onHover(perform: updateHover)
        .onDisappear { updateHover(false) }
        .animation(reduceMotion ? nil : AexusMotion.microHover, value: isHovered)
        .animation(reduceMotion ? nil : AexusMotion.microHover, value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.displayTitle)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { onPrimaryTap() }
        .accessibilityAction(named: Text(L10n.t("打开笔记", "Open Note"))) { onDoubleTap() }
        .contextMenu { menuItems() }
        .onTapGesture(count: 2) { onDoubleTap() }
        .onTapGesture(count: 1) { onPrimaryTap() }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("knowledgeGraphCanvasSpace"))
                .onChanged { value in
                    onDragChanged(value.location)
                }
                .onEnded { _ in
                    onDragEnded()
                }
        )
    }

    private func updateHover(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        onHoverChange?(hovered)
#if canImport(AppKit)
        if hovered { NSCursor.pointingHand.push() }
        else { NSCursor.pop() }
#endif
    }
}

private struct GraphCrossLinkSatelliteChip: View {
    let title: String
    let systemImage: String
    let accentHex: String
    let showLabel: Bool
    let isDimmed: Bool
    let action: () -> Void

    @State private var isHovered: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    var body: some View {
        let _ = l10n.language
        let tint = GraphTheme.swiftUIColor(hex: accentHex)
        let isDark = colorScheme == .dark
        let ink = topologyInk(hex: accentHex, isDark: isDark)
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .semibold))
                if showLabel || isHovered {
                    Text(title)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: 112)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(topologySurface(isDark: isDark))
                    .overlay {
                        Capsule().fill(tint.opacity(isHovered ? 0.20 : (isDimmed ? 0.08 : 0.13)))
                    }
            )
            .overlay(
                Capsule()
                    .strokeBorder(ink.opacity(isHovered ? 0.62 : (isDimmed ? 0.26 : 0.42)), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : AexusMotion.microHover, value: isHovered)
        .accessibilityLabel(title)
        .help(L10n.t("打开关联的\(title)", "Open linked \(title)"))
    }
}

#if canImport(AppKit)
// MARK: - AppKit Trackpad Pan & Pinch/Scroll-Zoom Bridge (120Hz Smooth Camera)

private struct GraphTrackpadEventCatcher: NSViewRepresentable {
    let isEnabled: Bool
    let onScrollDelta: (CGFloat, CGFloat) -> Void
    let onZoomDelta: (CGFloat, CGPoint) -> Void

    func makeNSView(context: Context) -> GraphTrackpadNSView {
        let view = GraphTrackpadNSView()
        view.isEnabled = isEnabled
        view.onScrollDelta = onScrollDelta
        view.onZoomDelta = onZoomDelta
        return view
    }

    func updateNSView(_ nsView: GraphTrackpadNSView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onScrollDelta = onScrollDelta
        nsView.onZoomDelta = onZoomDelta
    }

    final class GraphTrackpadNSView: NSView {
        var isEnabled: Bool = true
        var onScrollDelta: ((CGFloat, CGFloat) -> Void)?
        var onZoomDelta: ((CGFloat, CGPoint) -> Void)?
        private var scrollMonitor: Any?
        private var magnifyMonitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            teardownMonitors()
            guard window != nil else { return }

            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.isEnabled, !self.isHiddenOrHasHiddenAncestor, self.alphaValue > 0.01,
                      let win = self.window, event.window === win else { return event }
                let loc = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(loc) else { return event }
                let swiftUIAnchor = CGPoint(x: loc.x, y: self.bounds.height - loc.y)
                if event.modifierFlags.contains(.command) {
                    let factor = max(0.72, min(1.38, 1.0 + event.scrollingDeltaY * 0.008))
                    self.onZoomDelta?(factor, swiftUIAnchor)
                    return nil
                } else if event.hasPreciseScrollingDeltas {
                    self.onScrollDelta?(event.scrollingDeltaX, event.scrollingDeltaY)
                    return nil
                } else if abs(event.scrollingDeltaY) > 0.01 {
                    let factor = max(0.80, min(1.25, 1.0 + event.scrollingDeltaY * 0.06))
                    self.onZoomDelta?(factor, swiftUIAnchor)
                    return nil
                }
                return event
            }

            magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                guard let self, self.isEnabled, !self.isHiddenOrHasHiddenAncestor, self.alphaValue > 0.01,
                      let win = self.window, event.window === win else { return event }
                let loc = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(loc) else { return event }
                let swiftUIAnchor = CGPoint(x: loc.x, y: self.bounds.height - loc.y)
                let factor = max(0.72, min(1.38, 1.0 + event.magnification))
                self.onZoomDelta?(factor, swiftUIAnchor)
                return event
            }
        }

        private func teardownMonitors() {
            if let monitor = scrollMonitor { NSEvent.removeMonitor(monitor); scrollMonitor = nil }
            if let monitor = magnifyMonitor { NSEvent.removeMonitor(monitor); magnifyMonitor = nil }
        }

        deinit {
            if let monitor = scrollMonitor { NSEvent.removeMonitor(monitor) }
            if let monitor = magnifyMonitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
#endif
