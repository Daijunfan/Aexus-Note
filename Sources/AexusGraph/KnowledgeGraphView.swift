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
    static let aexusDiagramDeleteCommand = Notification.Name("com.aexus.notes.diagramDeleteCommand")
}

// MARK: - Graph & Draw.io Diagram Controller

/// Drives graph construction, deterministic draw.io layered layout (LR & TB), orthogonal edge routing,
/// and legacy physics strategies for backwards compatibility.
@MainActor
final class KnowledgeGraphController: ObservableObject {
    /// Atomic canvas state updated behind a single `objectWillChange.send()` per frame for locked 120Hz drag & morph performance.
    private(set) var graph: KnowledgeGraph = KnowledgeGraph()
    private(set) var routedEdges: [RoutedDiagramEdge] = []
    private(set) var structuralGuide: DiagramStructuralGuide? = nil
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
    @Published var focusedNodeId: UUID?
    @Published var activeVisualizationMode: GraphVisualizationMode = .flowLeftToRight
    @Published var mindmapParentByNodeId: [UUID: UUID] = [:]
    @Published var diagramBackEdgeIds: Set<String> = []
    /// Default false so card dragging glides at native sub-pixel 120Hz (optional snap-on-drop when toggled on).
    @Published var snapToGrid: Bool = false
    @Published var collapsedNodeIds: Set<UUID> = []
    @Published var hiddenCountByParent: [UUID: Int] = [:]
    @Published var nodeVisualStyle: XmindNodeVisualStyle = .card

    private var fullUnfoldedGraph: KnowledgeGraph = KnowledgeGraph()

    var unfoldedGraphSnapshot: KnowledgeGraph {
        fullUnfoldedGraph.isEmpty ? graph : fullUnfoldedGraph
    }

    private var flowLayout: DiagramFlowLayout
    private var forceLayout: ForceDirectedGraphLayout
    private var radialLayout: RadialLocalGraphLayout
    private var mindmapLayout: MindmapPreviewLayout
    private var simulationTask: Task<Void, Never>?
    private var transitionTask: Task<Void, Never>?
    private var currentCanvasSize: CGSize = CGSize(width: 960, height: 640)
    private var lastCenterNoteId: UUID?
    private var isMiniMode: Bool = false
    private var hasDoneInitialFit: Bool = false
    private var lastFlowDirection: DiagramFlowDirection = .leftToRight
    private var lastVisualStyle: XmindNodeVisualStyle = .card
    private var pendingSpawnPositions: [UUID: CGPoint] = [:]

    /// Latest right-click location in SwiftUI canvas coordinates (non-published to avoid re-rendering during menu open).
    var lastRightClickScreenPoint: CGPoint?

    init(isMiniMode: Bool = false) {
        self.isMiniMode = isMiniMode
        let initialBounds = isMiniMode ? CGSize(width: 260, height: 180) : CGSize(width: 960, height: 640)
        self.flowLayout = DiagramFlowLayout(
            direction: .leftToRight,
            bounds: initialBounds,
            metrics: DiagramCardMetrics.metrics(for: isMiniMode, nodeStyle: .card)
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
        transitionTask?.cancel()
    }

    var activeCardMetrics: DiagramCardMetrics {
        DiagramCardMetrics.metrics(for: isMiniMode, nodeStyle: nodeVisualStyle)
    }

    func cancelSmoothTransition() {
        transitionTask?.cancel()
        transitionTask = nil
    }

    func stopSimulation() {
        cancelSmoothTransition()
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

    /// Rebuilds the graph with current filters and executes deterministic Xmind/draw.io layout & connector routing,
    /// optionally running a silky 120Hz spring layout + camera morph in lockstep.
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
        fitCamera: Bool = true,
        animateTransition: Bool = false,
        siblingOrderByNodeId: [UUID: Int] = [:],
        shapesByNodeId: [UUID: XmindTopicShape] = [:],
        markersByNodeId: [UUID: XmindTopicMarker] = [:],
        stickersByNodeId: [UUID: XmindSticker] = [:],
        hyperlinksByNodeId: [UUID: String] = [:],
        imagePathsByNodeId: [UUID: String] = [:],
        numbersByNodeId: [UUID: String] = [:],
        labelsByNodeId: [UUID: [String]] = [:],
        equationsByNodeId: [UUID: String] = [:],
        branchStructureByNodeId: [UUID: DiagramFlowDirection] = [:],
        drillDownRootId: UUID? = nil,
        savedPositionsByNodeId: [UUID: CGPoint] = [:]
    ) {
        cancelSmoothTransition()
        let directionChanged = visualizationMode.flowDirection != nil && visualizationMode.flowDirection != lastFlowDirection
        let styleChanged = nodeVisualStyle != lastVisualStyle
        let effectivePreserve = preservePositions && !directionChanged && !styleChanged

        let previousPositionsAll: [UUID: CGPoint] = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.position) })
        let previousViewport = viewport
        let hadPriorNodes = !graph.isEmpty

        let previousById: [UUID: (position: CGPoint, isFixed: Bool)] = effectivePreserve
            ? Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, ($0.position, $0.isFixed)) })
            : [:]

        activeVisualizationMode = visualizationMode
        if let dir = visualizationMode.flowDirection {
            lastFlowDirection = dir
        }
        lastVisualStyle = nodeVisualStyle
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

        fullUnfoldedGraph = workingGraph

        // Xmind Pro "Show Branch Only" (Drill-Down Focus): isolate selected subtree cleanly!
        if !isMiniMode, let drillId = drillDownRootId, workingGraph.node(for: drillId) != nil {
            let subtreeIds = XmindAnnotationsEngine.visibleSubtreeIds(rootId: drillId, in: workingGraph)
            if !subtreeIds.isEmpty {
                let subNodes = workingGraph.nodes.filter { subtreeIds.contains($0.id) }
                let subEdges = workingGraph.edges.filter { subtreeIds.contains($0.sourceId) && subtreeIds.contains($0.targetId) }
                workingGraph = KnowledgeGraph(nodes: subNodes, edges: subEdges)
            }
        }

        // Apply Xmind branch folding cleanly (hiding descendants of collapsed nodes without mutating SQLite).
        if !isMiniMode && !collapsedNodeIds.isEmpty {
            let fold = DiagramReparentEngine.hiddenDescendants(collapsedNodeIds: collapsedNodeIds, in: workingGraph)
            hiddenCountByParent = fold.hiddenCountByParent
            if !fold.hiddenNodeIds.isEmpty {
                let visibleNodes = workingGraph.nodes.filter { !fold.hiddenNodeIds.contains($0.id) }
                let visibleIds = Set(visibleNodes.map(\.id))
                let visibleEdges = workingGraph.edges.filter { visibleIds.contains($0.sourceId) && visibleIds.contains($0.targetId) }
                workingGraph = KnowledgeGraph(nodes: visibleNodes, edges: visibleEdges)
            }
        } else {
            hiddenCountByParent = [:]
        }

        var appliedSavedPositions = false
        if effectivePreserve && !previousById.isEmpty {
            for idx in workingGraph.nodes.indices {
                if let prev = previousById[workingGraph.nodes[idx].id] {
                    workingGraph.nodes[idx].position = prev.position
                    workingGraph.nodes[idx].isFixed = prev.isFixed
                }
            }
        } else if !savedPositionsByNodeId.isEmpty {
            for idx in workingGraph.nodes.indices {
                if let saved = savedPositionsByNodeId[workingGraph.nodes[idx].id], saved.x.isFinite && saved.y.isFinite {
                    workingGraph.nodes[idx].position = saved
                    workingGraph.nodes[idx].isFixed = true
                    appliedSavedPositions = true
                }
            }
        }

        var appliedPendingSpawns: [UUID: CGPoint] = [:]
        if !pendingSpawnPositions.isEmpty {
            for idx in workingGraph.nodes.indices {
                let id = workingGraph.nodes[idx].id
                if let spawnPos = pendingSpawnPositions.removeValue(forKey: id) {
                    workingGraph.nodes[idx].position = spawnPos
                    workingGraph.nodes[idx].isFixed = true
                    appliedPendingSpawns[id] = spawnPos
                }
            }
        }

        let effectiveSize = currentCanvasSize
        if let dir = visualizationMode.flowDirection {
            stopSimulation()
            mindmapParentByNodeId = [:]
            flowLayout.direction = dir
            flowLayout.metrics = activeCardMetrics
            flowLayout.siblingOrderByNodeId = siblingOrderByNodeId
            flowLayout.shapesByNodeId = shapesByNodeId
            flowLayout.markersByNodeId = markersByNodeId
            flowLayout.stickersByNodeId = stickersByNodeId
            flowLayout.hyperlinksByNodeId = hyperlinksByNodeId
            flowLayout.imagePathsByNodeId = imagePathsByNodeId
            flowLayout.numbersByNodeId = numbersByNodeId
            flowLayout.labelsByNodeId = labelsByNodeId
            flowLayout.equationsByNodeId = equationsByNodeId
            flowLayout.branchStructureByNodeId = branchStructureByNodeId
            flowLayout.prepare(
                graph: &workingGraph,
                centerNoteId: drillDownRootId ?? selectedNoteId,
                in: effectiveSize,
                preserveFixedPositions: effectivePreserve || appliedSavedPositions || !appliedPendingSpawns.isEmpty
            )
            _ = flowLayout.step(graph: &workingGraph, iterations: 1)
            if !appliedPendingSpawns.isEmpty {
                for idx in workingGraph.nodes.indices {
                    if let exactPos = appliedPendingSpawns[workingGraph.nodes[idx].id] {
                        workingGraph.nodes[idx].position = exactPos
                        workingGraph.nodes[idx].isFixed = true
                        workingGraph.nodes[idx].velocity = .zero
                    }
                }
            }
            diagramBackEdgeIds = flowLayout.backEdgeIds
            let nextGuide = flowLayout.structuralGuide
            let nextRoutes = DiagramEdgeRouter.routeEdges(
                graph: workingGraph,
                direction: dir,
                cardSize: activeCardMetrics.cardSize,
                backEdgeIds: diagramBackEdgeIds
            )
            let targetViewport: GraphViewportTransform
            let shouldFit = fitCamera || isMiniMode || !hasDoneInitialFit
            if shouldFit {
                targetViewport = GraphViewportTransform.fit(
                    nodes: workingGraph.nodes,
                    in: currentCanvasSize,
                    padding: isMiniMode ? 20 : 64,
                    cardSize: activeCardMetrics.cardSize
                )
                if !workingGraph.isEmpty {
                    hasDoneInitialFit = true
                }
            } else {
                targetViewport = previousViewport
            }

            if let hovered = hoveredNodeId, workingGraph.node(for: hovered) == nil {
                hoveredNodeId = nil
            }
            if let focused = focusedNodeId, workingGraph.node(for: focused) == nil {
                focusedNodeId = nil
            }

            let shouldMorph = animateTransition
                && !isMiniMode
                && hadPriorNodes
                && !workingGraph.isEmpty

            if shouldMorph {
                structuralGuide = nextGuide
                startSmoothLayoutTransition(
                    fromPositions: previousPositionsAll,
                    toGraph: workingGraph,
                    fromViewport: previousViewport,
                    toViewport: targetViewport,
                    duration: directionChanged || styleChanged ? 0.40 : 0.28
                )
            } else {
                commitCanvasBatch(
                    graph: workingGraph,
                    routedEdges: nextRoutes,
                    structuralGuide: nextGuide,
                    viewport: targetViewport
                )
            }
            return
        } else {
            structuralGuide = nil
            switch visualizationMode {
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

            default:
                break
            }
        }

        let targetViewport: GraphViewportTransform
        let shouldFit = fitCamera || isMiniMode || !hasDoneInitialFit
        if shouldFit {
            targetViewport = GraphViewportTransform.fit(
                nodes: workingGraph.nodes,
                in: currentCanvasSize,
                padding: isMiniMode ? 20 : 64
            )
            if !workingGraph.isEmpty {
                hasDoneInitialFit = true
            }
        } else {
            targetViewport = previousViewport
        }

        if let hovered = hoveredNodeId, workingGraph.node(for: hovered) == nil {
            hoveredNodeId = nil
        }
        if let focused = focusedNodeId, workingGraph.node(for: focused) == nil {
            focusedNodeId = nil
        }

        commitCanvasBatch(
            graph: workingGraph,
            routedEdges: [],
            structuralGuide: nil,
            viewport: targetViewport
        )

        if !visualizationMode.isDiagramFlowMode {
            startAnimationLoop()
        }
    }

    /// Commits graph, routed connectors, structural guide, and viewport behind ONE single `objectWillChange.send()`.
    private func commitCanvasBatch(
        graph nextGraph: KnowledgeGraph,
        routedEdges nextRoutes: [RoutedDiagramEdge],
        structuralGuide nextGuide: DiagramStructuralGuide? = nil,
        keepExistingGuide: Bool = false,
        viewport nextViewport: GraphViewportTransform? = nil
    ) {
        objectWillChange.send()
        graph = nextGraph
        routedEdges = nextRoutes
        if !keepExistingGuide {
            structuralGuide = nextGuide
        }
        if let nextViewport {
            suppressViewportPublish = true
            viewport = nextViewport
            suppressViewportPublish = false
        }
    }

    /// Re-runs pristine auto-layout (clearing any manually dragged card overrides) and smoothly morphs cards & camera.
    func resetAndReheat(centerNoteId: UUID?, animated: Bool = false) {
        guard !graph.isEmpty else { return }
        cancelSmoothTransition()
        let priorPositions = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.position) })
        let priorViewport = viewport

        var targetGraph = graph
        for i in targetGraph.nodes.indices {
            targetGraph.nodes[i].isFixed = false
            targetGraph.nodes[i].position = .zero
            targetGraph.nodes[i].velocity = .zero
        }
        if let dir = activeVisualizationMode.flowDirection {
            stopSimulation()
            flowLayout.direction = dir
            flowLayout.metrics = activeCardMetrics
            flowLayout.prepare(
                graph: &targetGraph,
                centerNoteId: centerNoteId ?? lastCenterNoteId,
                in: currentCanvasSize,
                preserveFixedPositions: false
            )
            _ = flowLayout.step(graph: &targetGraph, iterations: 1)
            diagramBackEdgeIds = flowLayout.backEdgeIds
            let nextGuide = flowLayout.structuralGuide
            let targetViewport = GraphViewportTransform.fit(
                nodes: targetGraph.nodes,
                in: currentCanvasSize,
                padding: isMiniMode ? 20 : 64,
                cardSize: activeCardMetrics.cardSize
            )
            if animated && !isMiniMode {
                structuralGuide = nextGuide
                startSmoothLayoutTransition(
                    fromPositions: priorPositions,
                    toGraph: targetGraph,
                    fromViewport: priorViewport,
                    toViewport: targetViewport,
                    duration: 0.38
                )
            } else {
                let nextRoutes = DiagramEdgeRouter.routeEdges(
                    graph: targetGraph,
                    direction: dir,
                    cardSize: activeCardMetrics.cardSize,
                    backEdgeIds: diagramBackEdgeIds
                )
                commitCanvasBatch(
                    graph: targetGraph,
                    routedEdges: nextRoutes,
                    structuralGuide: nextGuide,
                    viewport: targetViewport
                )
            }
        } else {
            commitCanvasBatch(graph: targetGraph, routedEdges: [], structuralGuide: nil)
            switch activeVisualizationMode {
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

            default:
                break
            }
        }
    }

    func resetSingleCardPosition(_ nodeId: UUID) {
        guard let idx = graph.indexOfNode(nodeId), activeVisualizationMode.isDiagramFlowMode else { return }
        var nextGraph = graph
        nextGraph.nodes[idx].isFixed = false
        let dir = activeVisualizationMode.flowDirection ?? .leftToRight
        flowLayout.direction = dir
        flowLayout.metrics = activeCardMetrics
        flowLayout.prepare(
            graph: &nextGraph,
            centerNoteId: lastCenterNoteId,
            in: currentCanvasSize,
            preserveFixedPositions: true
        )
        _ = flowLayout.step(graph: &nextGraph, iterations: 1)
        diagramBackEdgeIds = flowLayout.backEdgeIds
        let nextRoutes = DiagramEdgeRouter.routeEdges(
            graph: nextGraph,
            direction: dir,
            cardSize: activeCardMetrics.cardSize,
            backEdgeIds: diagramBackEdgeIds
        )
        commitCanvasBatch(graph: nextGraph, routedEdges: nextRoutes, structuralGuide: flowLayout.structuralGuide)
    }

    func fitToViewport(padding: CGFloat = 60, animated: Bool = false) {
        let target: GraphViewportTransform
        if activeVisualizationMode.isDiagramFlowMode {
            target = GraphViewportTransform.fit(
                nodes: graph.nodes,
                in: currentCanvasSize,
                padding: padding,
                cardSize: activeCardMetrics.cardSize
            )
        } else {
            target = GraphViewportTransform.fit(nodes: graph.nodes, in: currentCanvasSize, padding: padding)
        }
        if animated && !isMiniMode {
            animateViewport(to: target, duration: 0.30)
        } else {
            cancelSmoothTransition()
            viewport = target
        }
    }

    func centerCamera(on nodeId: UUID, animated: Bool = false) {
        guard let node = graph.node(for: nodeId) else { return }
        let viewCenterX = currentCanvasSize.width * 0.5
        let viewCenterY = currentCanvasSize.height * 0.5
        let targetZoom: CGFloat
        if activeVisualizationMode.isDiagramFlowMode {
            targetZoom = max(viewport.zoomScale, isMiniMode ? 0.85 : 0.95)
        } else {
            targetZoom = max(viewport.zoomScale, isMiniMode ? 1.0 : 1.15)
        }
        let clamped = GraphViewportTransform.clampedZoom(targetZoom)
        let target = GraphViewportTransform(
            panOffset: CGSize(
                width: (viewCenterX - node.position.x) * clamped,
                height: (viewCenterY - node.position.y) * clamped
            ),
            zoomScale: clamped
        )
        if animated && !isMiniMode {
            animateViewport(to: target, duration: 0.30)
        } else {
            cancelSmoothTransition()
            viewport = target
        }
    }

    /// Instantly or smoothly centers the viewport on an arbitrary world coordinate (powers the Mini-Map Navigator).
    func centerCamera(onWorldPoint worldPoint: CGPoint, animated: Bool = false) {
        guard worldPoint.x.isFinite && worldPoint.y.isFinite else { return }
        let viewCenterX = currentCanvasSize.width * 0.5
        let viewCenterY = currentCanvasSize.height * 0.5
        let clamped = GraphViewportTransform.clampedZoom(viewport.zoomScale)
        let target = GraphViewportTransform(
            panOffset: CGSize(
                width: (viewCenterX - worldPoint.x) * clamped,
                height: (viewCenterY - worldPoint.y) * clamped
            ),
            zoomScale: clamped
        )
        if animated && !isMiniMode {
            animateViewport(to: target, duration: 0.24)
        } else {
            cancelSmoothTransition()
            viewport = target
        }
    }

    /// Returns ordered sibling node IDs sharing the same explicit parent as `nodeId` (for Xmind sibling reordering).
    func orderedSiblingIds(for nodeId: UUID, customOrder: [UUID: Int]) -> [UUID] {
        guard let parentId = firstExplicitParentId(of: nodeId) else { return [] }
        let nodeById = Dictionary(uniqueKeysWithValues: fullUnfoldedGraph.nodes.map { ($0.id, $0) })
        let children = fullUnfoldedGraph.edges
            .filter { $0.kind == .explicitLink && $0.sourceId == parentId }
            .map(\.targetId)
        let unique = Array(Set(children))
        return unique.sorted { lhs, rhs in
            if let lOrd = customOrder[lhs], let rOrd = customOrder[rhs], lOrd != rOrd {
                return lOrd < rOrd
            }
            let lNode = nodeById[lhs]
            let rNode = nodeById[rhs]
            let lTitle = lNode?.displayTitle ?? ""
            let rTitle = rNode?.displayTitle ?? ""
            let cmp = lTitle.localizedCaseInsensitiveCompare(rTitle)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.uuidString < rhs.uuidString
        }
    }

    /// Counts visible explicit descendants beneath `nodeId` (for live Xmind subtree drag badge `+N`).
    func visibleDescendantCount(of nodeId: UUID) -> Int {
        let subtree = XmindAnnotationsEngine.visibleSubtreeIds(rootId: nodeId, in: graph)
        return max(0, subtree.count - 1)
    }

    func applyKeyboardZoom(_ command: DiagramZoomCommand, animated: Bool = false) {
        guard !graph.isEmpty else { return }
        let center = CGPoint(x: currentCanvasSize.width * 0.5, y: currentCanvasSize.height * 0.5)
        switch command {
        case .zoomIn:
            var target = viewport
            target.zoom(by: 1.18, around: center, viewportSize: currentCanvasSize)
            if animated && !isMiniMode {
                animateViewport(to: target, duration: 0.20)
            } else {
                cancelSmoothTransition()
                viewport = target
            }
        case .zoomOut:
            var target = viewport
            target.zoom(by: 1.0 / 1.18, around: center, viewportSize: currentCanvasSize)
            if animated && !isMiniMode {
                animateViewport(to: target, duration: 0.20)
            } else {
                cancelSmoothTransition()
                viewport = target
            }
        case .reset:
            fitToViewport(padding: isMiniMode ? 20 : 64, animated: animated)
        }
    }

    func resetZoomTo100(animated: Bool = false) {
        let center = CGPoint(x: currentCanvasSize.width * 0.5, y: currentCanvasSize.height * 0.5)
        var target = viewport
        let factor = 1.0 / max(GraphViewportTransform.minZoom, target.zoomScale)
        target.zoom(by: factor, around: center, viewportSize: currentCanvasSize)
        if animated && !isMiniMode {
            animateViewport(to: target, duration: 0.24)
        } else {
            cancelSmoothTransition()
            viewport = target
        }
    }

    /// 120Hz silky ease-out spring morph keeping cards, routed connectors, and camera in exact lockstep.
    func startSmoothLayoutTransition(
        fromPositions: [UUID: CGPoint],
        toGraph targetGraph: KnowledgeGraph,
        fromViewport: GraphViewportTransform,
        toViewport targetViewport: GraphViewportTransform,
        duration: TimeInterval = 0.38
    ) {
        cancelSmoothTransition()

        // Newly revealed nodes bloom cleanly from their parent's prior position!
        var parentByChild: [UUID: UUID] = [:]
        for edge in targetGraph.edges where edge.kind == .explicitLink {
            if parentByChild[edge.targetId] == nil {
                parentByChild[edge.targetId] = edge.sourceId
            }
        }
        var startPosById: [UUID: CGPoint] = [:]
        var hasAnyMovement = abs(fromViewport.panOffset.width - targetViewport.panOffset.width) > 0.5
            || abs(fromViewport.panOffset.height - targetViewport.panOffset.height) > 0.5
            || abs(fromViewport.zoomScale - targetViewport.zoomScale) > 0.002

        for node in targetGraph.nodes {
            let startPt: CGPoint
            if let prior = fromPositions[node.id] {
                startPt = prior
            } else if let parentId = parentByChild[node.id],
                      let parentPrior = fromPositions[parentId] ?? targetGraph.node(for: parentId)?.position {
                startPt = parentPrior
            } else {
                startPt = node.position
            }
            startPosById[node.id] = startPt
            if hypot(startPt.x - node.position.x, startPt.y - node.position.y) > 0.5 {
                hasAnyMovement = true
            }
        }

        guard hasAnyMovement, duration > 0.02 else {
            let finalRoutes = computeDiagramRoutes(for: targetGraph)
            commitCanvasBatch(
                graph: targetGraph,
                routedEdges: finalRoutes,
                keepExistingGuide: true,
                viewport: targetViewport
            )
            return
        }

        let targetPosById = Dictionary(uniqueKeysWithValues: targetGraph.nodes.map { ($0.id, $0.position) })
        let startTime = CFAbsoluteTimeGetCurrent()
        let safeDuration = max(0.12, duration)

        // Immediately set frame 0 behind ONE atomic publish (keeps new topology metadata while starting smoothly at old coordinates)
        var initialGraph = targetGraph
        for idx in initialGraph.nodes.indices {
            if let s = startPosById[initialGraph.nodes[idx].id] {
                initialGraph.nodes[idx].position = s
            }
        }
        commitCanvasBatch(
            graph: initialGraph,
            routedEdges: computeDiagramRoutes(for: initialGraph),
            keepExistingGuide: true,
            viewport: fromViewport
        )

        transitionTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 8_333_333) // ~120Hz silky frame step
                } catch {
                    break
                }
                guard let self, !Task.isCancelled else { return }
                let elapsed = CFAbsoluteTimeGetCurrent() - startTime
                let rawT = min(1.0, max(0.0, elapsed / safeDuration))
                // Critically-damped smooth ease-out (zero jitter, buttery Xmind settle)
                let eased = CGFloat(1.0 - pow(1.0 - rawT, 3.6))

                if rawT >= 1.0 {
                    self.commitCanvasBatch(
                        graph: targetGraph,
                        routedEdges: self.computeDiagramRoutes(for: targetGraph),
                        keepExistingGuide: true,
                        viewport: targetViewport
                    )
                    self.transitionTask = nil
                    return
                }

                var frameGraph = targetGraph
                for idx in frameGraph.nodes.indices {
                    let id = frameGraph.nodes[idx].id
                    if let s = startPosById[id], let e = targetPosById[id] {
                        frameGraph.nodes[idx].position = CGPoint(
                            x: s.x + (e.x - s.x) * eased,
                            y: s.y + (e.y - s.y) * eased
                        )
                    }
                }
                let frameViewport = GraphViewportTransform(
                    panOffset: CGSize(
                        width: fromViewport.panOffset.width + (targetViewport.panOffset.width - fromViewport.panOffset.width) * eased,
                        height: fromViewport.panOffset.height + (targetViewport.panOffset.height - fromViewport.panOffset.height) * eased
                    ),
                    zoomScale: fromViewport.zoomScale + (targetViewport.zoomScale - fromViewport.zoomScale) * eased
                )
                self.commitCanvasBatch(
                    graph: frameGraph,
                    routedEdges: self.computeDiagramRoutes(for: frameGraph),
                    keepExistingGuide: true,
                    viewport: frameViewport
                )
            }
        }
    }

    func animateViewport(to targetViewport: GraphViewportTransform, duration: TimeInterval = 0.26) {
        let fromViewport = viewport
        let deltaPan = hypot(
            targetViewport.panOffset.width - fromViewport.panOffset.width,
            targetViewport.panOffset.height - fromViewport.panOffset.height
        )
        let deltaZoom = abs(targetViewport.zoomScale - fromViewport.zoomScale)
        guard deltaPan > 0.5 || deltaZoom > 0.002 else {
            viewport = targetViewport
            return
        }
        cancelSmoothTransition()
        let startTime = CFAbsoluteTimeGetCurrent()
        let safeDuration = max(0.10, duration)

        transitionTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 8_333_333)
                } catch {
                    break
                }
                guard let self, !Task.isCancelled else { return }
                let rawT = min(1.0, max(0.0, (CFAbsoluteTimeGetCurrent() - startTime) / safeDuration))
                let eased = CGFloat(1.0 - pow(1.0 - rawT, 3.4))
                if rawT >= 1.0 {
                    self.viewport = targetViewport
                    self.transitionTask = nil
                    return
                }
                self.viewport = GraphViewportTransform(
                    panOffset: CGSize(
                        width: fromViewport.panOffset.width + (targetViewport.panOffset.width - fromViewport.panOffset.width) * eased,
                        height: fromViewport.panOffset.height + (targetViewport.panOffset.height - fromViewport.panOffset.height) * eased
                    ),
                    zoomScale: fromViewport.zoomScale + (targetViewport.zoomScale - fromViewport.zoomScale) * eased
                )
            }
        }
    }

    func clearSelection() {
        focusedNodeId = nil
        hoveredNodeId = nil
        draggingNodeId = nil
    }

    func unpinNodeForAutoPlacement(_ nodeId: UUID) {
        if let idx = graph.indexOfNode(nodeId) {
            graph.nodes[idx].isFixed = false
        }
        pendingSpawnPositions.removeValue(forKey: nodeId)
    }

    /// Releases stale manual drag pins so newly connected or reparented branches spring cleanly into balanced Xmind geometry.
    func unpinAllNodesForCleanReflow() {
        for idx in graph.nodes.indices {
            graph.nodes[idx].isFixed = false
        }
        pendingSpawnPositions.removeAll()
    }

    func hasExplicitChildren(_ nodeId: UUID) -> Bool {
        fullUnfoldedGraph.edges.contains { $0.kind == .explicitLink && $0.sourceId == nodeId }
    }

    func firstExplicitParentId(of nodeId: UUID) -> UUID? {
        fullUnfoldedGraph.edges.first(where: { $0.kind == .explicitLink && $0.targetId == nodeId })?.sourceId
    }

    func toggleCollapseBranch(_ nodeId: UUID) {
        if collapsedNodeIds.contains(nodeId) {
            collapsedNodeIds.remove(nodeId)
        } else if hasExplicitChildren(nodeId) {
            collapsedNodeIds.insert(nodeId)
        }
    }

    func expandAllBranches() {
        collapsedNodeIds.removeAll()
        hiddenCountByParent.removeAll()
    }

    /// Xmind Pro "Fold to Level": collapses all branches at or deeper than `maxVisibleDepth` (1 = main branches only, 2 = up to subtopics, etc.).
    func foldToLevel(_ maxVisibleDepth: Int) {
        if maxVisibleDepth >= 99 {
            expandAllBranches()
            return
        }
        var nextCollapsed = Set<UUID>()
        for node in fullUnfoldedGraph.nodes {
            if node.layerIndex >= maxVisibleDepth && hasExplicitChildren(node.id) {
                nextCollapsed.insert(node.id)
            }
        }
        collapsedNodeIds = nextCollapsed
    }

    /// Spatial arrow-key navigation (Xmind-style ↑↓←→ focus traversal between visible cards).
    func nearestNode(from nodeId: UUID, direction: CGVector) -> UUID? {
        guard let origin = graph.node(for: nodeId) else { return nil }
        let len = hypot(direction.dx, direction.dy)
        guard len > 0.01 else { return nil }
        let ux = direction.dx / len
        let uy = direction.dy / len

        var bestId: UUID?
        var bestScore = CGFloat.greatestFiniteMagnitude

        for candidate in graph.nodes where candidate.id != nodeId {
            let dx = candidate.position.x - origin.position.x
            let dy = candidate.position.y - origin.position.y
            let dist = hypot(dx, dy)
            guard dist > 1.0 else { continue }
            let proj = dx * ux + dy * uy
            guard proj > 12.0 else { continue }
            let cosAngle = proj / dist
            guard cosAngle >= 0.35 else { continue }
            let perp = abs(dx * (-uy) + dy * ux)
            let score = proj + perp * 2.1
            if score < bestScore {
                bestScore = score
                bestId = candidate.id
            }
        }
        return bestId
    }

    /// Pins a newly created diagram node at a chosen world coordinate (e.g. from canvas right-click -> New Node)
    /// while optionally keeping existing cards stationary so the canvas never jumps unexpectedly.
    func registerPendingSpawnPosition(_ worldPoint: CGPoint, for nodeId: UUID, pinExistingNodes: Bool = true) {
        guard worldPoint.x.isFinite && worldPoint.y.isFinite else { return }
        let finalPoint = (activeVisualizationMode.isDiagramFlowMode && snapToGrid)
            ? DiagramFlowLayout.snapPoint(worldPoint, step: activeCardMetrics.gridSnapStep)
            : worldPoint

        if pinExistingNodes && activeVisualizationMode.isDiagramFlowMode {
            for idx in graph.nodes.indices where graph.nodes[idx].id != nodeId {
                let pos = graph.nodes[idx].position
                if pos.x.isFinite && pos.y.isFinite && (abs(pos.x) > 0.001 || abs(pos.y) > 0.001) {
                    graph.nodes[idx].isFixed = true
                }
            }
        }

        if let idx = graph.indexOfNode(nodeId) {
            var nextGraph = graph
            nextGraph.nodes[idx].position = finalPoint
            nextGraph.nodes[idx].isFixed = true
            nextGraph.nodes[idx].velocity = .zero
            let nextRoutes = activeVisualizationMode.isDiagramFlowMode ? computeDiagramRoutes(for: nextGraph) : routedEdges
            commitCanvasBatch(graph: nextGraph, routedEdges: nextRoutes, keepExistingGuide: true)
            pendingSpawnPositions.removeValue(forKey: nodeId)
        } else {
            pendingSpawnPositions[nodeId] = finalPoint
        }
    }

    func beginDraggingNode(_ nodeId: UUID) {
        cancelSmoothTransition()
        guard let idx = graph.indexOfNode(nodeId) else { return }
        graph.nodes[idx].isFixed = true
        graph.nodes[idx].velocity = .zero
        draggingNodeId = nodeId
        if activeVisualizationMode == .forceGraph {
            forceLayout.reheat(alpha: 0.45)
            startAnimationLoop()
        }
    }

    func updateDraggingNode(_ nodeId: UUID, toScreenPoint screenPoint: CGPoint) {
        guard let idx = graph.indexOfNode(nodeId) else { return }
        let worldPoint = viewport.screenToWorld(screenPoint, viewportSize: currentCanvasSize)
        if worldPoint.x.isFinite && worldPoint.y.isFinite {
            // Never quantize to grid during live drag (100% raw 120Hz cursor fidelity; optional snap happens on drop).
            objectWillChange.send()
            graph.nodes[idx].position = worldPoint
            graph.nodes[idx].velocity = .zero
            if activeVisualizationMode.isDiagramFlowMode {
                routedEdges = computeDiagramRoutes(for: graph)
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
        // Single atomic publish at 100% raw sub-pixel coordinates for buttery 120Hz Xmind dragging!
        objectWillChange.send()
        graph.nodes[idx].position = rawWorld
        graph.nodes[idx].velocity = .zero
        routedEdges = computeDiagramRoutes(for: graph)
    }

    func endDraggingNode(_ nodeId: UUID, keepPinned: Bool = false) {
        if let idx = graph.indexOfNode(nodeId) {
            if activeVisualizationMode.isDiagramFlowMode && snapToGrid {
                graph.nodes[idx].position = DiagramFlowLayout.snapPoint(
                    graph.nodes[idx].position,
                    step: activeCardMetrics.gridSnapStep
                )
            }
            graph.nodes[idx].isFixed = activeVisualizationMode.isDiagramFlowMode ? true : keepPinned
        }
        if activeVisualizationMode.isDiagramFlowMode {
            routedEdges = computeDiagramRoutes(for: graph)
        }
        draggingNodeId = nil
        if activeVisualizationMode == .forceGraph {
            forceLayout.reheat(alpha: 0.30)
            startAnimationLoop()
        }
    }

    /// Starts a 120Hz group drag across multiple selected topics, returning each node's starting world position.
    func beginMultiDrag(_ nodeIds: Set<UUID>) -> [UUID: CGPoint] {
        cancelSmoothTransition()
        var starts: [UUID: CGPoint] = [:]
        for idx in graph.nodes.indices where nodeIds.contains(graph.nodes[idx].id) {
            graph.nodes[idx].isFixed = true
            graph.nodes[idx].velocity = .zero
            starts[graph.nodes[idx].id] = graph.nodes[idx].position
        }
        return starts
    }

    /// Translates all selected topics atomically behind a single `objectWillChange.send()` for locked 120Hz multi-node drag.
    func translateNodes(_ nodeIds: Set<UUID>, fromStarts starts: [UUID: CGPoint], screenTranslation: CGSize) {
        let safeZoom = max(GraphViewportTransform.minZoom, viewport.zoomScale)
        let dx = screenTranslation.width / safeZoom
        let dy = screenTranslation.height / safeZoom
        guard dx.isFinite && dy.isFinite else { return }
        objectWillChange.send()
        for idx in graph.nodes.indices {
            let id = graph.nodes[idx].id
            if nodeIds.contains(id), let start = starts[id] {
                graph.nodes[idx].position = CGPoint(x: start.x + dx, y: start.y + dy)
                graph.nodes[idx].velocity = .zero
            }
        }
        if activeVisualizationMode.isDiagramFlowMode {
            routedEdges = computeDiagramRoutes(for: graph)
        }
    }

    func endMultiDrag(_ nodeIds: Set<UUID>) {
        if activeVisualizationMode.isDiagramFlowMode && snapToGrid {
            objectWillChange.send()
            for idx in graph.nodes.indices where nodeIds.contains(graph.nodes[idx].id) {
                graph.nodes[idx].position = DiagramFlowLayout.snapPoint(
                    graph.nodes[idx].position,
                    step: activeCardMetrics.gridSnapStep
                )
            }
        }
        if activeVisualizationMode.isDiagramFlowMode {
            routedEdges = computeDiagramRoutes(for: graph)
        }
        draggingNodeId = nil
    }

    /// SVIP Precision Alignment & Distribution for Multi-Selected Topics (Left, Center, Top, Distribute H / V).
    func alignNodes(_ nodeIds: Set<UUID>, axis: XmindAlignAxis) {
        let indices = graph.nodes.indices.filter { nodeIds.contains(graph.nodes[$0].id) }
        guard indices.count >= 2 else { return }
        cancelSmoothTransition()
        let fallback = activeCardMetrics.cardSize
        var nextGraph = graph

        switch axis {
        case .alignLeft:
            let minLeft = indices.map { idx -> CGFloat in
                let sz = nextGraph.nodes[idx].resolvedSize(fallback: fallback)
                return nextGraph.nodes[idx].position.x - sz.width * 0.5
            }.min() ?? 0
            for idx in indices {
                let sz = nextGraph.nodes[idx].resolvedSize(fallback: fallback)
                nextGraph.nodes[idx].position.x = minLeft + sz.width * 0.5
                nextGraph.nodes[idx].isFixed = true
            }

        case .alignCenterX:
            let avgX = indices.map { nextGraph.nodes[$0].position.x }.reduce(0, +) / CGFloat(indices.count)
            for idx in indices {
                nextGraph.nodes[idx].position.x = avgX
                nextGraph.nodes[idx].isFixed = true
            }

        case .alignTop:
            let minTop = indices.map { idx -> CGFloat in
                let sz = nextGraph.nodes[idx].resolvedSize(fallback: fallback)
                return nextGraph.nodes[idx].position.y - sz.height * 0.5
            }.min() ?? 0
            for idx in indices {
                let sz = nextGraph.nodes[idx].resolvedSize(fallback: fallback)
                nextGraph.nodes[idx].position.y = minTop + sz.height * 0.5
                nextGraph.nodes[idx].isFixed = true
            }

        case .distributeHorizontal:
            guard indices.count >= 3 else { break }
            let sorted = indices.sorted { nextGraph.nodes[$0].position.x < nextGraph.nodes[$1].position.x }
            let firstX = nextGraph.nodes[sorted.first!].position.x
            let lastX = nextGraph.nodes[sorted.last!].position.x
            let step = (lastX - firstX) / CGFloat(sorted.count - 1)
            for (rank, idx) in sorted.enumerated() {
                nextGraph.nodes[idx].position.x = firstX + step * CGFloat(rank)
                nextGraph.nodes[idx].isFixed = true
            }

        case .distributeVertical:
            guard indices.count >= 3 else { break }
            let sorted = indices.sorted { nextGraph.nodes[$0].position.y < nextGraph.nodes[$1].position.y }
            let firstY = nextGraph.nodes[sorted.first!].position.y
            let lastY = nextGraph.nodes[sorted.last!].position.y
            let step = (lastY - firstY) / CGFloat(sorted.count - 1)
            for (rank, idx) in sorted.enumerated() {
                nextGraph.nodes[idx].position.y = firstY + step * CGFloat(rank)
                nextGraph.nodes[idx].isFixed = true
            }
        }

        let nextRoutes = activeVisualizationMode.isDiagramFlowMode ? computeDiagramRoutes(for: nextGraph) : routedEdges
        commitCanvasBatch(graph: nextGraph, routedEdges: nextRoutes, keepExistingGuide: true)
    }

    private func computeDiagramRoutes(for targetGraph: KnowledgeGraph) -> [RoutedDiagramEdge] {
        guard let dir = activeVisualizationMode.flowDirection else { return [] }
        return DiagramEdgeRouter.routeEdges(
            graph: targetGraph,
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
                if self.activeVisualizationMode.isDiagramFlowMode {
                    settled = true
                } else {
                    switch self.activeVisualizationMode {
                    case .forceGraph:
                        settled = self.forceLayout.isSettled(energy: energy) && self.draggingNodeId == nil
                    case .radialLocal:
                        settled = self.radialLayout.isSettled(energy: energy)
                    case .mindmapReady:
                        settled = self.mindmapLayout.isSettled(energy: energy)
                    default:
                        settled = true
                    }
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
        if activeVisualizationMode.isDiagramFlowMode {
            energy = 0.0
        } else {
            switch activeVisualizationMode {
            case .forceGraph:
                energy = forceLayout.step(graph: &nextGraph, iterations: 1)
            case .radialLocal:
                energy = radialLayout.step(graph: &nextGraph, iterations: 1)
            case .mindmapReady:
                energy = mindmapLayout.step(graph: &nextGraph, iterations: 1)
            default:
                energy = 0.0
            }
        }
        objectWillChange.send()
        graph = nextGraph
        return energy
    }
}

// MARK: - KnowledgeGraphView (Draw.io-Style Notes Flow Diagram Canvas)

/// Interactive draw.io-style Notes Flow Diagram canvas supporting Left → Right and Top → Down layouts,
/// structured note cards with visible Input/Output connection ports, live drag-to-connect wiring,
/// spotlight focus, orthogonal Manhattan connectors, edge pill labels, and live card dragging.
public struct KnowledgeGraphView: View {
    public let notes: [Note]
    public let folders: [Folder]
    public let links: [NoteLink]
    public let selectedNoteId: UUID?
    public let isMiniMode: Bool
    public let onSelectNote: (UUID) -> Void
    public let onConnectNotes: ((UUID, UUID) -> Void)?
    public let onDisconnectNotes: ((UUID, UUID) -> Void)?
    public let onCreateNote: ((String?) -> UUID?)?
    public let onReparentNotes: ((DiagramReparentPlan) -> Void)?
    public let onRenameNote: ((UUID, String) -> Void)?
    public let onDeleteNote: ((UUID) -> Void)?
    public let onMoveNoteToFolder: ((UUID, UUID) -> Void)?
    /// Optional rich in-canvas preview builder `(noteId, switchPreviewNote, closePreview) -> AnyView`.
    public let notePreviewBuilder: ((UUID, @escaping (UUID) -> Void, @escaping () -> Void) -> AnyView)?
    /// Optional hook invoked right when the in-canvas floating preview closes (e.g. flush pending saves).
    public let onDismissNotePreview: (() -> Void)?
    /// Optional hook invoked when user imports an `.xmind` or `.opml` workbook; returns mapping `[importedSourceId: createdNoteUUID]`.
    public let onImportWorkbook: ((XmindImportedWorkbook) -> [String: UUID])?

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var controller: KnowledgeGraphController
    @StateObject private var styleStore: XmindNodeStyleStore

    // Xmind Pro views, structures, color themes, typography, numbering, sketch & export settings (all persisted!)
    @AppStorage("aexus.diagramViewMode") private var viewModeRaw: String = XmindCanvasViewMode.map.rawValue
    @AppStorage("aexus.diagramFlowDirection") private var flowDirectionRaw: String = DiagramFlowDirection.mindMap.rawValue
    @AppStorage("aexus.xmindColorTheme") private var xmindThemeRaw: String = XmindColorTheme.rainbow.rawValue
    @AppStorage("aexus.xmindNodeStyle") private var nodeVisualStyleRaw: String = XmindNodeVisualStyle.topic.rawValue
    @AppStorage("aexus.xmindBranchColorMode") private var branchColorModeRaw: String = XmindBranchColorMode.rainbow.rawValue
    @AppStorage("aexus.xmindLineStyle") private var lineStyleRaw: String = XmindLineStyle.automatic.rawValue
    @AppStorage("aexus.xmindFontFamily") private var fontFamilyRaw: String = XmindFontFamily.system.rawValue
    @AppStorage("aexus.xmindNumberingStyle") private var numberingStyleRaw: String = XmindNumberingStyle.none.rawValue
    @AppStorage("aexus.xmindBranchWeight") private var branchWeightRaw: String = XmindBranchWeight.regular.rawValue
    @AppStorage("aexus.xmindHandDrawnStyle") private var handDrawnStyle: Bool = false
    @AppStorage("aexus.xmindExportScale") private var exportScale: Double = 2.0
    @AppStorage("aexus.xmindExportTransparentPNG") private var exportTransparentPNG: Bool = false
    @AppStorage("aexus.xmindShowDotGrid") private var showDotGrid: Bool = true
    @AppStorage("aexus.xmindShowMiniMap") private var showMiniMap: Bool = false
    @State private var isLocalScope: Bool = false
    @State private var localDepth: Int = 1
    @State private var includeSharedTagEdges: Bool = false
    @State private var folderFilterId: UUID? = nil
    @State private var searchQuery: String = ""
    @State private var isFormatInspectorVisible: Bool = false
    @State private var inspectorTab: XmindFormatInspectorView.InspectorTab = .map

    // Xmind Pro flagship modes: Pitch Presentation, ZEN Distraction-Free Mode, Show Branch Only Drill-Down & Smart Filter
    @State private var isPitchModePresented: Bool = false
    @State private var isZenMode: Bool = false
    @State private var zenElapsedSeconds: Int = 0
    @State private var zenPomodoroActive: Bool = false
    @State private var drillDownRootId: UUID? = nil
    @State private var activeSmartFilter: XmindSmartFilter = .none

    // Xmind SVIP flagship studio overlays, multi-select marquee & live relationship bend state
    @State private var isTemplateGalleryPresented: Bool = false
    @State private var isInsightsPresented: Bool = false
    @State private var isCommandPalettePresented: Bool = false
    @State private var multiSelectedNodeIds: Set<UUID> = []
    @State private var marqueeStartScreen: CGPoint? = nil
    @State private var marqueeCurrentScreen: CGPoint? = nil
    @State private var multiDragStartPositions: [UUID: CGPoint] = [:]
    @State private var draggingRelationshipId: UUID? = nil
    @State private var draggingRelationshipStartBend: CGSize = .zero
    @State private var isApplyingSheetState: Bool = false
    @State private var lastBuiltSheetId: UUID? = nil

    // Xmind Pro structural annotations editing state (Relationships, Boundaries, Summaries & Callouts)
    private enum EditingAnnotationKind: Equatable {
        case boundary(UUID)
        case summary(UUID)
        case relationship(UUID)
        case callout(UUID)
    }

    @State private var relationshipOriginNodeId: UUID? = nil
    @State private var editingAnnotation: EditingAnnotationKind? = nil
    @State private var editingAnnotationDraft: String = ""
    @FocusState private var isAnnotationDraftFocused: Bool

    // Interactive wiring, drag-reparenting, inline rename, edge selection & node creation state
    private struct PendingWireDrag: Equatable {
        let originNodeId: UUID
        let originRole: DiagramPortRole
        let originOffsetOverride: CGPoint?
        var cursorScreenPoint: CGPoint
        var snappedTargetNodeId: UUID?
    }

    @State private var pendingWire: PendingWireDrag? = nil
    @State private var pendingReparentPlan: DiagramReparentPlan? = nil
    @State private var lastDragHitTargetId: UUID? = nil
    @State private var lastDragOptionPressed: Bool = false
    @State private var selectedEdgeId: String? = nil
    @State private var isNewNodePopoverPresented: Bool = false
    @State private var isAddExistingNotePopoverPresented: Bool = false
    @State private var newNodeTitleDraft: String = ""
    @State private var pendingNewNodeSpawnWorld: CGPoint? = nil
    @State private var pendingExistingNodeSpawnWorld: CGPoint? = nil
    @State private var renamingNodeId: UUID? = nil
    @State private var renamingDraft: String = ""
    @FocusState private var isInlineRenameFocused: Bool
    @State private var previewingNodeId: UUID? = nil
    @State private var suppressNextSelectionFocus: Bool = false
    @State private var suppressNextSelectionFocusNoteId: UUID? = nil
    @FocusState private var isNewNodeTitleFocused: Bool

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
        styleStore: XmindNodeStyleStore? = nil,
        onSelectNote: @escaping (UUID) -> Void,
        onConnectNotes: ((UUID, UUID) -> Void)? = nil,
        onDisconnectNotes: ((UUID, UUID) -> Void)? = nil,
        onCreateNote: ((String?) -> UUID?)? = nil,
        onReparentNotes: ((DiagramReparentPlan) -> Void)? = nil,
        onRenameNote: ((UUID, String) -> Void)? = nil,
        onDeleteNote: ((UUID) -> Void)? = nil,
        onMoveNoteToFolder: ((UUID, UUID) -> Void)? = nil,
        notePreviewBuilder: ((UUID, @escaping (UUID) -> Void, @escaping () -> Void) -> AnyView)? = nil,
        onDismissNotePreview: (() -> Void)? = nil,
        onImportWorkbook: ((XmindImportedWorkbook) -> [String: UUID])? = nil
    ) {
        self.notes = notes
        self.folders = folders
        self.links = links
        self.selectedNoteId = selectedNoteId
        self.isMiniMode = isMiniMode
        self.onSelectNote = onSelectNote
        self.onConnectNotes = onConnectNotes
        self.onDisconnectNotes = onDisconnectNotes
        self.onCreateNote = onCreateNote
        self.onReparentNotes = onReparentNotes
        self.onRenameNote = onRenameNote
        self.onDeleteNote = onDeleteNote
        self.onMoveNoteToFolder = onMoveNoteToFolder
        self.notePreviewBuilder = notePreviewBuilder
        self.onDismissNotePreview = onDismissNotePreview
        self.onImportWorkbook = onImportWorkbook
        _controller = StateObject(wrappedValue: KnowledgeGraphController(isMiniMode: isMiniMode))
        _styleStore = StateObject(wrappedValue: styleStore ?? XmindNodeStyleStore())
    }

    private var activeViewMode: XmindCanvasViewMode {
        XmindCanvasViewMode(rawValue: viewModeRaw) ?? .map
    }

    private var flowDirection: DiagramFlowDirection {
        DiagramFlowDirection(rawValue: flowDirectionRaw) ?? .mindMap
    }

    private func setFlowDirection(_ next: DiagramFlowDirection) {
        flowDirectionRaw = next.rawValue
    }

    private var activeTheme: XmindColorTheme {
        XmindColorTheme(rawValue: xmindThemeRaw) ?? .rainbow
    }

    private var nodeVisualStyle: XmindNodeVisualStyle {
        XmindNodeVisualStyle(rawValue: nodeVisualStyleRaw) ?? .topic
    }

    private var branchColorMode: XmindBranchColorMode {
        XmindBranchColorMode(rawValue: branchColorModeRaw) ?? .rainbow
    }

    private var activeLineStyle: XmindLineStyle {
        XmindLineStyle(rawValue: lineStyleRaw) ?? .automatic
    }

    private var activeFontFamily: XmindFontFamily {
        XmindFontFamily(rawValue: fontFamilyRaw) ?? .system
    }

    private var activeNumberingStyle: XmindNumberingStyle {
        XmindNumberingStyle(rawValue: numberingStyleRaw) ?? .none
    }

    private var activeBranchWeight: XmindBranchWeight {
        XmindBranchWeight(rawValue: branchWeightRaw) ?? .regular
    }

    private var currentNumbersByNodeId: [UUID: String] {
        guard !isMiniMode, activeNumberingStyle != .none else { return [:] }
        return XmindNumberingEngine.computeNumbers(
            in: controller.graph,
            style: activeNumberingStyle,
            customOrder: styleStore.siblingOrderByNodeId
        )
    }

    private var resolvedPalette: DiagramCanvasPalette {
        if isMiniMode {
            return DiagramCanvasPalette.palette(isDark: colorScheme == .dark)
        }
        return DiagramCanvasPalette.from(theme: activeTheme)
    }

    private var activeMapSheet: XmindCanvasSheet {
        styleStore.activeSheet
    }

    private var effectiveNotes: [Note] {
        if isMiniMode { return notes }
        return styleStore.resolvedNotes(from: notes, forSheet: styleStore.activeSheetId)
    }

    private var effectiveLinks: [NoteLink] {
        if isMiniMode { return links }
        return styleStore.resolvedLinks(from: effectiveNotes, forSheet: styleStore.activeSheetId)
    }

    private var dataSignature: Int {
        var hasher = Hasher()
        if !isMiniMode {
            let sheet = activeMapSheet
            hasher.combine(sheet.id)
            hasher.combine(sheet.nodeIds)
            hasher.combine(sheet.edges)
        }
        let scopedNotes = effectiveNotes
        let scopedLinks = effectiveLinks
        hasher.combine(scopedNotes.count)
        for note in scopedNotes {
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
        hasher.combine(scopedLinks.count)
        for link in scopedLinks {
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
        hasher.combine(nodeVisualStyle)
        hasher.combine(isLocalScope)
        hasher.combine(localDepth)
        hasher.combine(includeSharedTagEdges)
        hasher.combine(folderFilterId)
        hasher.combine(searchQuery)
        hasher.combine(drillDownRootId)
        hasher.combine(activeNumberingStyle)
        return hasher.finalize()
    }

    private var styleLayoutSignature: Int {
        var hasher = Hasher()
        for key in styleStore.siblingOrderByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.siblingOrderByNodeId[key])
        }
        for key in styleStore.shapeByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.shapeByNodeId[key])
        }
        for key in styleStore.markerByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.markerByNodeId[key])
        }
        for key in styleStore.labelsByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.labelsByNodeId[key])
        }
        for key in styleStore.equationByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.equationByNodeId[key])
        }
        for key in styleStore.branchStructureByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.branchStructureByNodeId[key])
        }
        for key in styleStore.stickerByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.stickerByNodeId[key])
        }
        for key in styleStore.hyperlinkByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.hyperlinkByNodeId[key])
        }
        for key in styleStore.imagePathByNodeId.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            hasher.combine(key)
            hasher.combine(styleStore.imagePathByNodeId[key])
        }
        return hasher.finalize()
    }

    private var focusedTopicSnapshot: XmindFocusedTopicSnapshot? {
        guard let focusId = controller.focusedNodeId,
              let node = controller.unfoldedGraphSnapshot.node(for: focusId) else {
            return nil
        }
        let siblings = controller.orderedSiblingIds(for: focusId, customOrder: styleStore.siblingOrderByNodeId)
        let idx = siblings.firstIndex(of: focusId)
        let canEarlier = (idx ?? 0) > 0
        let canLater = idx.map { $0 < siblings.count - 1 } ?? false
        return XmindFocusedTopicSnapshot(
            id: node.id,
            title: node.displayTitle,
            accentHex: styleStore.resolvedAccentHex(for: node, theme: activeTheme, branchColorMode: branchColorMode),
            hasChildren: controller.hasExplicitChildren(node.id),
            isCollapsed: controller.collapsedNodeIds.contains(node.id),
            canMoveEarlier: canEarlier,
            canMoveLater: canLater
        )
    }

    public var body: some View {
        let palette = resolvedPalette

        VStack(spacing: 0) {
            if !isMiniMode && !isZenMode {
                fullModeToolbar(palette: palette)
                Rectangle()
                    .fill(palette.hudBorder)
                    .frame(height: 0.75)
            }

            HStack(spacing: 0) {
                GeometryReader { proxy in
                    let size = proxy.size
                    ZStack {
                        if !isMiniMode && activeViewMode == .outline {
                            XmindOutlinerView(
                                graph: controller.unfoldedGraphSnapshot,
                                folders: folders,
                                theme: activeTheme,
                                branchColorMode: branchColorMode,
                                palette: palette,
                                fontFamily: activeFontFamily,
                                numberingStyle: activeNumberingStyle,
                                styleStore: styleStore,
                                collapsedNodeIds: $controller.collapsedNodeIds,
                                focusedNodeId: $controller.focusedNodeId,
                                onSelectNote: onSelectNote,
                                onPreviewNote: { noteId in
                                    openNodePreview(noteId)
                                },
                                onAddChild: onCreateNote != nil ? { parentId in
                                    addChildNode(under: parentId, startRename: false)
                                } : nil,
                                onAddSibling: onCreateNote != nil ? { nodeId in
                                    addSiblingNode(nextTo: nodeId, startRename: false)
                                } : nil,
                                onRenameNote: onRenameNote,
                                onDisconnectNotes: { src, dst in
                                    disconnectInActiveMap(src, dst)
                                },
                                onDeleteNote: onDeleteNote != nil ? { noteId in
                                    removeNodesFromActiveMap([noteId])
                                    onDeleteNote?(noteId)
                                } : nil
                            )
                            .transition(.opacity)
                            .onAppear {
                                controller.nodeVisualStyle = nodeVisualStyle
                                bootstrapActiveMapIfNeeded()
                                syncActiveSheetSettings(styleStore.activeSheet, animate: false)
                                if controller.graph.isEmpty && !effectiveNotes.isEmpty {
                                    triggerRebuild(preservePositions: false, fitCamera: true, animate: false)
                                }
                            }
                            .onChange(of: dataSignature) { _, _ in
                                triggerRebuild(preservePositions: true, fitCamera: false, animate: false)
                            }
                            .onChange(of: scopeAndFilterSignature) { _, _ in
                                guard !isApplyingSheetState else { return }
                                controller.nodeVisualStyle = nodeVisualStyle
                                triggerRebuild(preservePositions: true, fitCamera: false, animate: false)
                            }
                        } else if !isMiniMode && activeViewMode == .gantt {
                            XmindGanttView(
                                graph: controller.unfoldedGraphSnapshot,
                                theme: activeTheme,
                                branchColorMode: branchColorMode,
                                palette: palette,
                                fontFamily: activeFontFamily,
                                numberingStyle: activeNumberingStyle,
                                styleStore: styleStore,
                                collapsedNodeIds: $controller.collapsedNodeIds,
                                focusedNodeId: $controller.focusedNodeId,
                                onSelectNote: onSelectNote,
                                onPreviewNote: { noteId in
                                    openNodePreview(noteId)
                                }
                            )
                            .transition(.opacity)
                            .onAppear {
                                controller.nodeVisualStyle = nodeVisualStyle
                                bootstrapActiveMapIfNeeded()
                                syncActiveSheetSettings(styleStore.activeSheet, animate: false)
                                if controller.graph.isEmpty && !effectiveNotes.isEmpty {
                                    triggerRebuild(preservePositions: false, fitCamera: true, animate: false)
                                }
                            }
                            .onChange(of: dataSignature) { _, _ in
                                triggerRebuild(preservePositions: true, fitCamera: false, animate: false)
                            }
                        } else {
                            ZStack {
                                if !isMiniMode {
                                    palette.canvasBackground
                                        .animation(.easeInOut(duration: 0.25), value: activeTheme)
                                }

                                if controller.graph.isEmpty {
                                    emptyGraphOverlay(palette: palette)
                                } else {
                                    interactiveDiagramCanvas(size: size, palette: palette)
                                }

                                if !isMiniMode {
                                    fullModeHUD(size: size, palette: palette)
                                    if isZenMode {
                                        // Persistent top-center popover anchor when the toolbar is hidden in ZEN mode
                                        VStack {
                                            HStack(spacing: 8) {
                                                Color.clear
                                                    .frame(width: 1, height: 1)
                                                    .popover(isPresented: $isAddExistingNotePopoverPresented, arrowEdge: .bottom) {
                                                        mapNotePickerPopover(onDismiss: { isAddExistingNotePopoverPresented = false })
                                                    }
                                                if onCreateNote != nil {
                                                    Color.clear
                                                        .frame(width: 1, height: 1)
                                                        .popover(isPresented: $isNewNodePopoverPresented, arrowEdge: .bottom) {
                                                            newNodePopoverContent(isPresented: $isNewNodePopoverPresented)
                                                        }
                                                }
                                            }
                                            Spacer()
                                        }
                                        .padding(.top, 12)
                                        .allowsHitTesting(false)
                                    }
                                } else {
                                    miniModeHUD(palette: palette)
                                }
                            }
                            .clipped()
                            .transition(.opacity)
                            .onAppear {
                                canvasSize = size
                                controller.nodeVisualStyle = isMiniMode ? .card : nodeVisualStyle
                                controller.updateCanvasSize(size)
                                if !isMiniMode {
                                    bootstrapActiveMapIfNeeded()
                                    syncActiveSheetSettings(styleStore.activeSheet, animate: false)
                                }
                                triggerRebuild(preservePositions: false, fitCamera: true, animate: false)
                            }
                            .onChange(of: size) { _, newSize in
                                canvasSize = newSize
                                controller.updateCanvasSize(newSize)
                            }
                            .onChange(of: dataSignature) { _, _ in
                                triggerRebuild(preservePositions: true, fitCamera: isMiniMode, animate: !isMiniMode)
                            }
                            .onChange(of: scopeAndFilterSignature) { _, _ in
                                guard !isApplyingSheetState else { return }
                                controller.nodeVisualStyle = isMiniMode ? .card : nodeVisualStyle
                                triggerRebuild(preservePositions: true, fitCamera: true, animate: !isMiniMode)
                            }
                            .onChange(of: styleLayoutSignature) { _, _ in
                                guard !isMiniMode else { return }
                                triggerRebuild(preservePositions: false, fitCamera: false, animate: true)
                            }
                            .onChange(of: selectedNoteId) { _, newId in
                                if isMiniMode || isLocalScope {
                                    triggerRebuild(preservePositions: true, fitCamera: true, animate: !isMiniMode)
                                } else if let newId {
                                    if suppressNextSelectionFocus || suppressNextSelectionFocusNoteId == newId {
                                        suppressNextSelectionFocus = false
                                        suppressNextSelectionFocusNoteId = nil
                                    } else if controller.graph.node(for: newId) != nil {
                                        controller.focusedNodeId = newId
                                        controller.centerCamera(on: newId, animated: true)
                                    }
                                }
                            }
                            .onReceive(NotificationCenter.default.publisher(for: .aexusDiagramZoomCommand)) { notification in
                                guard !isMiniMode, previewingNodeId == nil,
                                      let raw = notification.object as? String,
                                      let cmd = DiagramZoomCommand(rawValue: raw) else {
                                    return
                                }
                                controller.applyKeyboardZoom(cmd, animated: true)
                            }
                            .onDisappear {
                                if previewingNodeId != nil {
                                    onDismissNotePreview?()
                                    previewingNodeId = nil
                                }
                                controller.stopSimulation()
                            }
                        }

                        // In-Canvas Floating Note Peek Preview with generous breathable air around all 4 sides!
                        if !isMiniMode, let previewId = previewingNodeId {
                            inCanvasNotePreviewOverlay(noteId: previewId, canvasSize: size, palette: palette)
                                .zIndex(100)
                        }

                        // Xmind Pro ZEN Mode Floating Focus Capsule (Hides chrome + Pomodoro/Stopwatch Timer!)
                        if !isMiniMode && isZenMode && !isPitchModePresented {
                            zenModeFloatingBar(palette: palette)
                                .zIndex(110)
                        }

                        // Xmind SVIP Executive Template Gallery Overlay
                        if !isMiniMode && isTemplateGalleryPresented && !isPitchModePresented {
                            ZStack {
                                Color.black.opacity(palette.isDark ? 0.40 : 0.16)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation(.easeInOut(duration: 0.18)) { isTemplateGalleryPresented = false }
                                    }
                                XmindTemplateGalleryView(
                                    palette: palette,
                                    onSelectTemplate: { tpl in
                                        applySVIPTemplate(tpl)
                                    },
                                    onClose: {
                                        withAnimation(.easeInOut(duration: 0.18)) { isTemplateGalleryPresented = false }
                                    }
                                )
                            }
                            .transition(.opacity)
                            .zIndex(126)
                        }

                        // Xmind SVIP Mind Map Health & Insights Dashboard Overlay
                        if !isMiniMode && isInsightsPresented && !isPitchModePresented {
                            ZStack {
                                Color.black.opacity(palette.isDark ? 0.40 : 0.16)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation(.easeInOut(duration: 0.18)) { isInsightsPresented = false }
                                    }
                                XmindMapInsightsView(
                                    graph: controller.unfoldedGraphSnapshot,
                                    palette: palette,
                                    styleStore: styleStore,
                                    onFocusTopic: { nodeId in
                                        controller.focusedNodeId = nodeId
                                        controller.centerCamera(on: nodeId, animated: true)
                                    },
                                    onClose: {
                                        withAnimation(.easeInOut(duration: 0.18)) { isInsightsPresented = false }
                                    }
                                )
                            }
                            .transition(.opacity)
                            .zIndex(127)
                        }

                        // Xmind SVIP Spotlight Command Palette (⌘⇧P)
                        if !isMiniMode && isCommandPalettePresented && !isPitchModePresented {
                            ZStack {
                                Color.black.opacity(palette.isDark ? 0.42 : 0.18)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation(.easeInOut(duration: 0.16)) { isCommandPalettePresented = false }
                                    }
                                VStack {
                                    XmindCommandPaletteView(
                                        commands: buildPaletteCommands(),
                                        palette: palette,
                                        onClose: {
                                            withAnimation(.easeInOut(duration: 0.16)) { isCommandPalettePresented = false }
                                        }
                                    )
                                    .padding(.top, 56)
                                    Spacer()
                                }
                            }
                            .transition(.opacity)
                            .zIndex(135)
                        }

                        // Xmind Pro Full-Canvas Pitch Mode Presentation Deck (Zero external windows!)
                        if !isMiniMode && isPitchModePresented {
                            XmindPitchModeView(
                                graph: controller.graph,
                                routedEdges: controller.routedEdges,
                                theme: activeTheme,
                                branchColorMode: branchColorMode,
                                fontFamily: activeFontFamily,
                                numberingStyle: activeNumberingStyle == .none ? .decimal : activeNumberingStyle,
                                styleStore: styleStore,
                                onOpenNote: onSelectNote,
                                onDismiss: {
                                    withAnimation(.easeInOut(duration: 0.22)) {
                                        isPitchModePresented = false
                                    }
                                }
                            )
                            .transition(.opacity)
                            .zIndex(150)
                        }
                    }
                    .background {
                        if !isMiniMode {
                            GraphCanvasEventMonitor(
                                isPreviewOpen: previewingNodeId != nil
                                    || isPitchModePresented
                                    || isTemplateGalleryPresented
                                    || isInsightsPresented
                                    || isCommandPalettePresented,
                                onScroll: { deltaX, deltaY, isPreciseTrackpad, isCommandPressed, localPoint in
                                    guard activeViewMode == .map, !controller.graph.isEmpty else { return }
                                    controller.cancelSmoothTransition()
                                    if isPreciseTrackpad && !isCommandPressed {
                                        controller.viewport.panOffset.width += deltaX
                                        controller.viewport.panOffset.height += deltaY
                                    } else if isPreciseTrackpad && isCommandPressed {
                                        let factor = max(0.86, min(1.16, exp(deltaY * 0.0085)))
                                        controller.viewport.zoom(by: factor, around: localPoint, viewportSize: size)
                                    } else {
                                        let factor: CGFloat = deltaY > 0 ? 1.10 : 0.91
                                        controller.viewport.zoom(by: factor, around: localPoint, viewportSize: size)
                                    }
                                },
                                onRightClick: { localPoint in
                                    controller.lastRightClickScreenPoint = localPoint
                                },
                                onKeyAction: { action in
                                    handleCanvasKeyAction(action)
                                }
                            )
                        }
                    }
                }

                // Sleek Right-Edge Sliding Xmind Pro Format Inspector (Map | Topic Tabs, zero popovers covering nodes!)
                if !isMiniMode && isFormatInspectorVisible && !isPitchModePresented {
                    XmindFormatInspectorView(
                        folders: folders,
                        palette: palette,
                        focusedTopic: focusedTopicSnapshot,
                        styleStore: styleStore,
                        activeTab: $inspectorTab,
                        flowDirectionRaw: $flowDirectionRaw,
                        xmindThemeRaw: $xmindThemeRaw,
                        nodeVisualStyleRaw: $nodeVisualStyleRaw,
                        branchColorModeRaw: $branchColorModeRaw,
                        lineStyleRaw: $lineStyleRaw,
                        fontFamilyRaw: $fontFamilyRaw,
                        numberingStyleRaw: $numberingStyleRaw,
                        branchWeightRaw: $branchWeightRaw,
                        handDrawnStyle: $handDrawnStyle,
                        exportScale: $exportScale,
                        exportTransparentPNG: $exportTransparentPNG,
                        showDotGrid: $showDotGrid,
                        showMiniMap: $showMiniMap,
                        isLocalScope: $isLocalScope,
                        localDepth: $localDepth,
                        folderFilterId: $folderFilterId,
                        includeSharedTagEdges: $includeSharedTagEdges,
                        snapToGrid: $controller.snapToGrid,
                        onStartRelationship: { originId in
                            startRelationshipMode(from: originId)
                        },
                        onReorderSibling: { nodeId, delta in
                            reorderSiblingBranch(nodeId, delta: delta)
                        },
                        onToggleCollapse: { nodeId in
                            controller.toggleCollapseBranch(nodeId)
                            triggerRebuild(preservePositions: true, fitCamera: false, animate: true)
                        },
                        onDrillDownBranch: { nodeId in
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                                drillDownRootId = nodeId
                            }
                        },
                        onSaveSnapshot: { name in
                            _ = styleStore.createMapSnapshot(
                                name: name,
                                structureRaw: flowDirectionRaw,
                                themeRaw: xmindThemeRaw,
                                topicCount: controller.graph.nodes.count
                            )
                        },
                        onRestoreSnapshot: { snap in
                            if let restored = styleStore.restoreMapSnapshot(id: snap.id) {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                    flowDirectionRaw = restored.structureRaw
                                    xmindThemeRaw = restored.themeRaw
                                }
                                triggerRebuild(preservePositions: false, fitCamera: true, animate: true)
                            }
                        },
                        onExport: { format in
                            exportCurrentMindMap(format: format)
                        },
                        onImportWorkbook: onImportWorkbook != nil ? {
                            presentWorkbookImport()
                        } : nil,
                        onClose: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isFormatInspectorVisible = false
                            }
                        }
                    )
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }

            // Xmind SVIP Multi-Sheet Bottom Workspace Tab Bar (Independent Maps — synced live with Left Sidebar!)
            if !isMiniMode && !isZenMode && !isPitchModePresented {
                XmindMultiSheetBarView(
                    styleStore: styleStore,
                    validNoteIds: Set(notes.filter { !$0.isDeleted && !$0.isLocked }.map(\.id)),
                    palette: palette,
                    onSelectSheet: { sheet in
                        applyCanvasSheet(sheet)
                    },
                    onAddSheet: {
                        // Brand-new Map always starts 100% BLANK (zero notes, zero links, zero cross-contamination!)
                        let created = styleStore.addSheet(
                            flowDirectionRaw: flowDirectionRaw,
                            themeRaw: xmindThemeRaw,
                            folderFilterId: nil,
                            drillDownRootId: nil,
                            handDrawnStyle: handDrawnStyle,
                            nodeIds: [],
                            edges: []
                        )
                        applyCanvasSheet(created)
                    }
                )
            }
        }
        .background(isMiniMode ? Color.clear : palette.canvasBackground)
        .animation(.easeInOut(duration: 0.22), value: activeViewMode)
        .animation(.easeInOut(duration: 0.24), value: activeTheme)
        .onChange(of: styleStore.activeSheetId) { _, nextId in
            guard !isMiniMode else { return }
            if lastBuiltSheetId != nextId {
                syncActiveSheetSettings(styleStore.activeSheet, animate: true)
                triggerRebuild(preservePositions: false, fitCamera: true, animate: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .aexusDiagramDeleteCommand)) { _ in
            guard !isMiniMode, previewingNodeId == nil, !isPitchModePresented, let onDeleteNote else {
                return
            }
            // Strictly scope ⌘⌫ to notes that actually live on the currently active Map (never delete a note from another Map).
            let activeIds = Set(effectiveNotes.map(\.id))
            let scopedMulti = multiSelectedNodeIds.filter { activeIds.contains($0) }
            if !scopedMulti.isEmpty {
                removeNodesFromActiveMap(scopedMulti)
                for id in scopedMulti {
                    onDeleteNote(id)
                }
            } else if let focusId = controller.focusedNodeId, activeIds.contains(focusId) {
                removeNodesFromActiveMap([focusId])
                onDeleteNote(focusId)
            } else if let selId = selectedNoteId, activeIds.contains(selId) {
                removeNodesFromActiveMap([selId])
                onDeleteNote(selId)
            }
        }
        .onChange(of: controller.collapsedNodeIds) { _, next in
            guard !isMiniMode, !isApplyingSheetState else { return }
            styleStore.setCollapsedNodeIds(next, forSheet: styleStore.activeSheetId)
        }
        .onChange(of: flowDirectionRaw) { _, next in
            guard !isMiniMode, !isApplyingSheetState else { return }
            styleStore.updateActiveSheet(flowDirectionRaw: next)
        }
        .onChange(of: xmindThemeRaw) { _, next in
            guard !isMiniMode, !isApplyingSheetState else { return }
            styleStore.updateActiveSheet(themeRaw: next)
        }
        .onChange(of: folderFilterId) { _, next in
            guard !isMiniMode, !isApplyingSheetState else { return }
            styleStore.updateActiveSheet(folderFilterId: .some(next))
        }
        .onChange(of: drillDownRootId) { _, next in
            guard !isMiniMode, !isApplyingSheetState else { return }
            styleStore.updateActiveSheet(drillDownRootId: .some(next))
        }
        .onChange(of: handDrawnStyle) { _, next in
            guard !isMiniMode, !isApplyingSheetState else { return }
            styleStore.updateActiveSheet(handDrawnStyle: next)
        }
    }

    // MARK: - Full Mode Minimalist Xmind Toolbar

    private var hasActiveDiagramFilterOrOption: Bool {
        isLocalScope || folderFilterId != nil || includeSharedTagEdges || !controller.collapsedNodeIds.isEmpty
    }

    private func fullModeToolbar(palette: DiagramCanvasPalette) -> some View {
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    // 1. Sleek Xmind View Switch: Map | Outliner | Gantt (locked single-line, never wraps)
                    HStack(spacing: 2) {
                        ForEach(XmindCanvasViewMode.allCases) { mode in
                            let isSelected = activeViewMode == mode
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    viewModeRaw = mode.rawValue
                                }
                            } label: {
                                HStack(spacing: 4.5) {
                                    Image(systemName: mode.systemImage)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(mode.displayName)
                                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .fixedSize()
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(isSelected ? palette.cardFill : Color.clear)
                                        .shadow(color: isSelected ? Color.black.opacity(palette.isDark ? 0.25 : 0.08) : .clear, radius: 2, y: 1)
                                )
                                .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .fixedSize()
                    .padding(2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .fill(palette.chipFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .strokeBorder(palette.hudBorder, lineWidth: 0.75)
                    )

                    // 2. All 10 Xmind Structures Picker (visible in Map mode)
                    if activeViewMode == .map {
                        Menu {
                            ForEach(DiagramFlowDirection.allCases) { dir in
                                Button {
                                    setFlowDirection(dir)
                                } label: {
                                    if flowDirection == dir {
                                        Label(dir.displayName, systemImage: "checkmark")
                                    } else {
                                        Label(dir.displayName, systemImage: dir.systemImage)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: flowDirection.systemImage)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(GraphTheme.swiftUIColor(hex: activeTheme.branchColorHex(at: 0)))
                                Text(flowDirection.compactMenuLabel)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(palette.tertiaryText)
                            }
                            .fixedSize()
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6.5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(palette.chipFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(palette.hudBorder, lineWidth: 0.75)
                            )
                            .contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Switch Xmind structure (10 structures: Mind Map, Logic, Org, Brace Map, Tree, Fishbone, Timeline, Matrix)")
                    }

                    // 3. Clean Search Filter Input
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12.5))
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
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(palette.tertiaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6.5)
                    .frame(minWidth: 110, idealWidth: 135, maxWidth: 180)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(palette.chipFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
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
                            .fixedSize()
                            .foregroundStyle(palette.primaryText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Clear folder filter")
                    }

                    if isLocalScope {
                        Button {
                            isLocalScope = false
                        } label: {
                            HStack(spacing: 4) {
                                Text("Local \(localDepth)-Hop")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(palette.tertiaryText)
                            }
                            .fixedSize()
                            .foregroundStyle(palette.primaryText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Return to All Notes scope")
                    }

                    Spacer(minLength: 8)

                    // 4. + Add Existing Notes & + New Note Node directly onto THIS Map
                    Button {
                        pendingExistingNodeSpawnWorld = nil
                        isAddExistingNotePopoverPresented = true
                    } label: {
                        HStack(spacing: 5.5) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("Add Note")
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .fixedSize()
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(palette.chipFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(palette.hudBorder, lineWidth: 0.85)
                        )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Add existing notes from your library as nodes on \"\(activeMapSheet.title)\"")
                    .popover(isPresented: $isAddExistingNotePopoverPresented, arrowEdge: .bottom) {
                        mapNotePickerPopover(onDismiss: { isAddExistingNotePopoverPresented = false })
                    }

                    if onCreateNote != nil {
                        Button {
                            pendingNewNodeSpawnWorld = nil
                            newNodeTitleDraft = ""
                            isNewNodePopoverPresented = true
                        } label: {
                            HStack(spacing: 5.5) {
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .bold))
                                Text("New Note")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .fixedSize()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6.5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.accentColor)
                            )
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Create a brand-new note and add it directly to \"\(activeMapSheet.title)\"")
                        .popover(isPresented: $isNewNodePopoverPresented, arrowEdge: .bottom) {
                            newNodePopoverContent(isPresented: $isNewNodePopoverPresented)
                        }
                    }

                    // 5. Right-Edge Sliding Xmind Format Inspector Toggle
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            isFormatInspectorVisible.toggle()
                        }
                    } label: {
                        HStack(spacing: 5.5) {
                            Image(systemName: "paintbrush.pointed")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isFormatInspectorVisible ? Color.accentColor : palette.secondaryText)
                            Text("Format")
                                .font(.system(size: 12.5, weight: isFormatInspectorVisible ? .semibold : .medium))
                                .lineLimit(1)
                            if hasActiveDiagramFilterOrOption {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .fixedSize()
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isFormatInspectorVisible || hasActiveDiagramFilterOrOption ? Color.accentColor.opacity(0.14) : palette.chipFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isFormatInspectorVisible ? Color.accentColor.opacity(0.65) : palette.hudBorder, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Toggle Xmind Format Inspector (10 Structures, 8 Themes, Topic & Branch Styles, Filters)")

                    // 6. Pitch Mode Play Button (⌥⌘P)
                    if !controller.graph.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.24)) {
                                isPitchModePresented = true
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text("Pitch")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .fixedSize()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10.5)
                            .padding(.vertical, 6.5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(LinearGradient(colors: [Color(red: 0.35, green: 0.34, blue: 0.92), Color(red: 0.56, green: 0.27, blue: 0.93)], startPoint: .leading, endPoint: .trailing))
                            )
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Launch Xmind Pro Pitch Presentation Mode (⌥⌘P)")
                    }

                    // 7. Auto Layout Reset
                    if activeViewMode == .map {
                        Button {
                            styleStore.saveNodePositions([:], forSheet: styleStore.activeSheetId)
                            controller.resetAndReheat(centerNoteId: drillDownRootId ?? selectedNoteId, animated: true)
                        } label: {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                                .frame(width: 30, height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(palette.hudBorder, lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Auto Layout: cleanly re-align all topics into \(flowDirection.displayName) and fit view")
                    }

                    // 8. Export / Import Menu
                    if !controller.graph.isEmpty || onImportWorkbook != nil {
                        Menu {
                            if !controller.graph.isEmpty {
                                ForEach(XmindExportFormat.allCases) { fmt in
                                    Button {
                                        exportCurrentMindMap(format: fmt)
                                    } label: {
                                        Label("Export as \(fmt.displayName)", systemImage: fmt.systemImage)
                                    }
                                }
                            }
                            if onImportWorkbook != nil {
                                Divider()
                                Button {
                                    presentWorkbookImport()
                                } label: {
                                    Label("Import .xmind / .opml…", systemImage: "square.and.arrow.down")
                                }
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                                .frame(width: 30, height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(palette.hudBorder, lineWidth: 0.75)
                                )
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Export (PNG 2x/3x, Vector PDF, SVG, .xmind, OPML, Markdown) or Import .xmind/.opml")
                    }

                    // 9. Compact More Tools Menu (Smart Filter, Fold to Level, Insights, ZEN Mode, Templates, Command Palette)
                    Menu {
                        if !controller.graph.isEmpty {
                            Menu {
                                Button {
                                    activeSmartFilter = .none
                                } label: {
                                    if activeSmartFilter == .none { Label("Show All Topics", systemImage: "checkmark") }
                                    else { Text("Show All Topics") }
                                }
                                Divider()
                                Menu("By Priority") {
                                    ForEach(XmindTopicMarker.markers(in: .priority)) { p in
                                        Button {
                                            activeSmartFilter = .priority(p)
                                        } label: {
                                            Label(p.displayName, systemImage: p.systemImage)
                                        }
                                    }
                                }
                                Menu("By Task Status") {
                                    Button("Active Tasks") { activeSmartFilter = .incompleteTasks }
                                    Button("Completed Tasks (100%)") { activeSmartFilter = .completedTasks }
                                    Button("Overdue Tasks") { activeSmartFilter = .overdueTasks }
                                }
                                if !styleStore.allUniqueLabels.isEmpty {
                                    Menu("By Label") {
                                        ForEach(styleStore.allUniqueLabels, id: \.self) { lbl in
                                            Button("#\(lbl)") { activeSmartFilter = .label(lbl) }
                                        }
                                    }
                                }
                                Button {
                                    activeSmartFilter = .hasAnnotations
                                } label: {
                                    Label("Has Callout / Equation / Boundary", systemImage: "sparkles")
                                }
                            } label: {
                                Label(
                                    activeSmartFilter == .none ? "Smart Filter" : "Filter: \(activeSmartFilter.displayLabel)",
                                    systemImage: "line.3.horizontal.decrease.circle"
                                )
                            }

                            Menu {
                                Button("Level 1 (Main Branches)") {
                                    controller.foldToLevel(1)
                                    triggerRebuild(preservePositions: false, fitCamera: true, animate: true)
                                }
                                Button("Level 2 (Subtopics)") {
                                    controller.foldToLevel(2)
                                    triggerRebuild(preservePositions: false, fitCamera: true, animate: true)
                                }
                                Button("Level 3") {
                                    controller.foldToLevel(3)
                                    triggerRebuild(preservePositions: false, fitCamera: true, animate: true)
                                }
                                Divider()
                                Button("Expand All") {
                                    controller.expandAllBranches()
                                    triggerRebuild(preservePositions: false, fitCamera: true, animate: true)
                                }
                            } label: {
                                Label("Fold to Level", systemImage: "rectangle.compress.vertical")
                            }

                            Divider()

                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    isInsightsPresented.toggle()
                                }
                            } label: {
                                Label("Map Health & Insights", systemImage: "chart.xyaxis.line")
                            }

                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    isZenMode.toggle()
                                    if isZenMode { isFormatInspectorVisible = false }
                                }
                            } label: {
                                Label("ZEN Focus Mode (⇧⌘F)", systemImage: "sparkles.rectangle.stack")
                            }
                        }

                        if onImportWorkbook != nil || onCreateNote != nil {
                            Divider()
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    isTemplateGalleryPresented.toggle()
                                }
                            } label: {
                                Label("Templates Gallery", systemImage: "rectangle.3.group.fill")
                            }
                        }

                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                isCommandPalettePresented.toggle()
                            }
                        } label: {
                            Label("Command Palette (⌘⇧P)", systemImage: "command")
                        }
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(
                                    activeSmartFilter != .none || isInsightsPresented || isTemplateGalleryPresented || isCommandPalettePresented
                                        ? Color.accentColor
                                        : palette.primaryText
                                )
                                .frame(width: 30, height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(activeSmartFilter != .none ? Color.accentColor.opacity(0.14) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(activeSmartFilter != .none ? Color.accentColor.opacity(0.6) : palette.hudBorder, lineWidth: 0.75)
                                )
                            if activeSmartFilter != .none {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 6.5, height: 6.5)
                                    .offset(x: -3, y: 3)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("More Map Tools (Smart Filter, Fold to Level, Insights, ZEN Mode, Templates, Command Palette)")
                }
                .padding(.horizontal, 14)
                .frame(minWidth: geo.size.width, minHeight: 50, alignment: .leading)
            }
        }
        .frame(height: 50)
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
        let fallbackSize = controller.activeCardMetrics.cardSize

        // Live world-space structural annotations scoped strictly to the active Map
        let activeSheetId = styleStore.activeSheetId
        let resolvedBoundaries: [ResolvedXmindBoundary] = isMiniMode
            ? []
            : XmindAnnotationsEngine.resolveBoundaries(styleStore.boundaries(forSheet: activeSheetId), in: graph, fallbackCardSize: fallbackSize)
        let resolvedSummaries: [ResolvedXmindSummary] = isMiniMode
            ? []
            : XmindAnnotationsEngine.resolveSummaries(styleStore.summaries(forSheet: activeSheetId), in: graph, fallbackCardSize: fallbackSize)
        let resolvedRelationships: [ResolvedXmindRelationship] = isMiniMode
            ? []
            : XmindAnnotationsEngine.resolveRelationships(styleStore.relationships(forSheet: activeSheetId), in: graph, fallbackCardSize: fallbackSize)
        let resolvedCallouts: [ResolvedXmindCallout] = isMiniMode
            ? []
            : XmindAnnotationsEngine.resolveCallouts(styleStore.callouts(forSheet: activeSheetId), in: graph, fallbackCardSize: fallbackSize)
        let numbersMap: [UUID: String] = currentNumbersByNodeId

        return ZStack {
            // Layer 1 & 2: Dot-Grid + Boundaries + Structural Guides + Connectors + Summary Braces + Relationship Curves
            Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, canvasRectSize in
                if !isMiniMode {
                    if showDotGrid {
                        drawBackgroundDotGrid(
                            in: &context,
                            size: canvasRectSize,
                            viewport: viewport,
                            palette: palette
                        )
                    }

                    // 1. Xmind Boundaries (tinted rounded enclosures behind branches)
                    for resolved in resolvedBoundaries {
                        drawBoundary(resolved, in: &context, viewport: viewport, canvasSize: canvasRectSize, palette: palette)
                    }

                    if let guide = controller.structuralGuide {
                        drawStructuralGuide(
                            guide,
                            in: &context,
                            viewport: viewport,
                            canvasSize: canvasRectSize,
                            palette: palette
                        )
                    }
                }

                // 2. Draw idle edges first, highlighted spotlight edges last on top
                let orderedEdges = routedEdges.sorted { lhs, rhs in
                    let lActive = isEdgeSpotlightActive(lhs.edge, spotlightId: spotlightId)
                    let rActive = isEdgeSpotlightActive(rhs.edge, spotlightId: spotlightId)
                    if lActive != rActive { return !lActive && rActive }
                    return lhs.id < rhs.id
                }

                for routed in orderedEdges {
                    let isEdgeSelected = (routed.id == selectedEdgeId)
                    let isActive = isEdgeSelected || isEdgeSpotlightActive(routed.edge, spotlightId: spotlightId)
                    let isDimmed = ((spotlightId != nil) || (selectedEdgeId != nil)) && !isActive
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

                // 3. Xmind Summary Curly Braces (`}` / `{`)
                for resolved in resolvedSummaries {
                    drawSummaryBrace(resolved, in: &context, viewport: viewport, canvasSize: canvasRectSize)
                }

                // 4. Xmind Free-Form Curved Dashed Relationship Arrows
                for resolved in resolvedRelationships {
                    drawRelationshipCurve(resolved, in: &context, viewport: viewport, canvasSize: canvasRectSize)
                }

                // 5. Xmind Pro Callout Speech Bubbles (with curved pointer tails!)
                for resolved in resolvedCallouts {
                    drawCalloutBubble(resolved, in: &context, viewport: viewport, canvasSize: canvasRectSize)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .named("diagramCanvasSpace")) { tapPoint in
                guard !isMiniMode else { return }
                commitInlineRenameIfNeeded()
                commitAnnotationEditIfNeeded()
                if relationshipOriginNodeId != nil {
                    relationshipOriginNodeId = nil
                    return
                }
                #if canImport(AppKit)
                let clickCount = NSApp.currentEvent?.clickCount ?? 1
                #else
                let clickCount = 1
                #endif
                if let hitEdge = hitTestExplicitEdge(atScreenPoint: tapPoint, routedEdges: routedEdges, viewport: viewport, canvasSize: size) {
                    selectedEdgeId = (selectedEdgeId == hitEdge.id) ? nil : hitEdge.id
                    controller.focusedNodeId = nil
                    controller.hoveredNodeId = nil
                } else if clickCount == 2 {
                    if let onCreateNote {
                        // Xmind Pro muscle-memory: Double-click empty canvas spawns an instant Floating Topic right there!
                        let worldPt = viewport.screenToWorld(tapPoint, viewportSize: size)
                        if let newId = onCreateNote("Floating Topic") {
                            controller.registerPendingSpawnPosition(worldPt, for: newId, pinExistingNodes: true)
                            suppressNextSelectionFocus = true
                            suppressNextSelectionFocusNoteId = newId
                            controller.focusedNodeId = newId
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                startInlineRename(for: newId)
                            }
                        }
                    } else {
                        clearCanvasSelection()
                        controller.fitToViewport(padding: 64, animated: true)
                    }
                } else {
                    clearCanvasSelection()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .named("diagramCanvasSpace"))
                    .onChanged { value in
                        if panStartOffset == nil && marqueeStartScreen == nil {
                            controller.cancelSmoothTransition()
                            controller.hoveredNodeId = nil
                            #if canImport(AppKit)
                            let isShift = !isMiniMode && NSEvent.modifierFlags.contains(.shift)
                            #else
                            let isShift = false
                            #endif
                            if isShift {
                                marqueeStartScreen = value.startLocation
                                marqueeCurrentScreen = value.location
                                #if canImport(AppKit)
                                NSCursor.crosshair.set()
                                #endif
                            } else {
                                panStartOffset = controller.viewport.panOffset
                                #if canImport(AppKit)
                                NSCursor.closedHand.set()
                                #endif
                            }
                        }
                        if let mStart = marqueeStartScreen {
                            marqueeCurrentScreen = value.location
                            let rect = CGRect(
                                x: min(mStart.x, value.location.x),
                                y: min(mStart.y, value.location.y),
                                width: abs(value.location.x - mStart.x),
                                height: abs(value.location.y - mStart.y)
                            )
                            var hits = Set<UUID>()
                            for node in controller.graph.nodes {
                                let pt = controller.viewport.worldToScreen(node.position, viewportSize: size)
                                if rect.contains(pt) {
                                    hits.insert(node.id)
                                }
                            }
                            multiSelectedNodeIds = hits
                        } else if let start = panStartOffset {
                            controller.viewport.panOffset = CGSize(
                                width: start.width + value.translation.width,
                                height: start.height + value.translation.height
                            )
                        }
                    }
                    .onEnded { _ in
                        panStartOffset = nil
                        marqueeStartScreen = nil
                        marqueeCurrentScreen = nil
                        #if canImport(AppKit)
                        NSCursor.arrow.set()
                        #endif
                    }
            )
            .conditionalContextMenu(!isMiniMode) {
                canvasContextMenu(palette: palette)
            }

            // Layer 2.5: Interactive Boundary Header Badges & Summary Callout Pills (click to edit / right-click to delete)
            if !isMiniMode {
                ForEach(resolvedBoundaries) { resolved in
                    let badgePos = viewport.worldToScreen(
                        CGPoint(x: resolved.rect.minX + 12, y: resolved.rect.minY),
                        viewportSize: size
                    )
                    boundaryBadgeOverlay(resolved: resolved, palette: palette)
                        .scaleEffect(viewport.zoomScale, anchor: .leading)
                        .position(x: badgePos.x + 36 * viewport.zoomScale, y: badgePos.y)
                        .zIndex(1)
                }

                ForEach(resolvedSummaries) { resolved in
                    let pillPos = viewport.worldToScreen(resolved.pillCenter, viewportSize: size)
                    summaryPillOverlay(resolved: resolved, palette: palette)
                        .scaleEffect(viewport.zoomScale)
                        .position(pillPos)
                        .zIndex(2)
                }
            }

            // Layer 3: Dynamic-Width Xmind Topics + Drag Reparent / Multi-Parent + Branch Folding + Hover '+' Handles
            ForEach(graph.nodes) { node in
                let screenCenter = viewport.worldToScreen(node.position, viewportSize: size)
                let isFocused = (node.id == focusedId)
                let isNeighbor = (spotlightId != nil) && spotlightNeighbors.contains(node.id) && (node.id != spotlightId)
                let matchesSmart = nodeMatchesSmartFilter(node.id)
                let isDimmed = ((focusedId != nil) && !spotlightNeighbors.contains(node.id)) || (activeSmartFilter != .none && !matchesSmart)
                let isHovered = (node.id == hoveredId)
                let isDragging = (node.id == controller.draggingNodeId)
                let isWireSnapTarget = pendingWire?.snappedTargetNodeId == node.id
                let isReparentTarget = pendingReparentPlan?.targetId == node.id
                let isReparentReverse = isReparentTarget && (pendingReparentPlan?.isReversal == true)
                let isDraggingOverTarget = isDragging && pendingReparentPlan != nil
                let isCollapsed = controller.collapsedNodeIds.contains(node.id)
                let hiddenCount = controller.hiddenCountByParent[node.id] ?? 0
                let hasChildren = controller.hasExplicitChildren(node.id)
                let zPriority = cardZPriority(node.id, focusedId: focusedId, hoveredId: hoveredId, neighbors: spotlightNeighbors)
                let isCentralMindMapHub = (flowDirection == .mindMap && node.layerIndex == 0 && node.inDegree == 0)
                let nodeSz = node.resolvedSize(fallback: fallbackSize)
                let halfW = nodeSz.width * 0.5
                let draggedSubtreeCount = isDragging ? controller.visibleDescendantCount(of: node.id) : 0

                ZStack {
                    cardOverlay(
                        for: node,
                        numberingPrefix: numbersMap[node.id],
                        draggedSubtreeCount: draggedSubtreeCount,
                        isMultiSelected: multiSelectedNodeIds.contains(node.id),
                        isFocused: isFocused,
                        isNeighbor: isNeighbor,
                        isDimmed: isDimmed,
                        isHovered: isHovered,
                        isDragging: isDragging,
                        isWireSnapTarget: isWireSnapTarget,
                        isReparentDropTarget: isReparentTarget,
                        isReparentReverseTarget: isReparentReverse,
                        isDraggingOverDropTarget: isDraggingOverTarget,
                        isRelationshipOrigin: relationshipOriginNodeId == node.id,
                        palette: palette
                    )
                    .onTapGesture {
                        if renamingNodeId != nil && renamingNodeId != node.id {
                            commitInlineRenameIfNeeded()
                        }
                        commitAnnotationEditIfNeeded()
                        selectedEdgeId = nil

                        // Active Xmind Relationship Creation Mode: clicking any target draws the curved callout arrow!
                        if let relOrigin = relationshipOriginNodeId {
                            if relOrigin != node.id {
                                let relColor = styleStore.resolvedAccentHex(for: node, theme: activeTheme, branchColorMode: branchColorMode)
                                if let created = styleStore.addRelationship(from: relOrigin, to: node.id, label: "Related", colorHex: relColor, sheetId: styleStore.activeSheetId) {
                                    beginEditingAnnotation(.relationship(created.id), currentText: created.label)
                                }
                            }
                            relationshipOriginNodeId = nil
                            return
                        }

                        if isMiniMode {
                            onSelectNote(node.id)
                        } else {
                            #if canImport(AppKit)
                            let mods = NSEvent.modifierFlags
                            if mods.contains(.shift) {
                                // Shift-Click toggles topic in SVIP Multi-Selection!
                                if multiSelectedNodeIds.contains(node.id) {
                                    multiSelectedNodeIds.remove(node.id)
                                } else {
                                    if let priorFocus = controller.focusedNodeId, multiSelectedNodeIds.isEmpty, priorFocus != node.id {
                                        multiSelectedNodeIds.insert(priorFocus)
                                    }
                                    multiSelectedNodeIds.insert(node.id)
                                }
                                controller.focusedNodeId = node.id
                                return
                            }
                            if mods.contains(.command) || mods.contains(.option) {
                                // ⌘-Click / ⌥-Click focuses topic in-place for keyboard Tab/Return/Space or Topic Format styling!
                                multiSelectedNodeIds.removeAll()
                                controller.focusedNodeId = node.id
                                if isFormatInspectorVisible {
                                    inspectorTab = .topic
                                }
                                return
                            }
                            #endif
                            multiSelectedNodeIds.removeAll()
                            openNodePreview(node.id)
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 3, coordinateSpace: .named("diagramCanvasSpace"))
                            .onChanged { value in
                                guard pendingWire == nil, renamingNodeId == nil else { return }
                                let isGroupDrag = !isMiniMode && multiSelectedNodeIds.count >= 2 && multiSelectedNodeIds.contains(node.id)
                                if isGroupDrag {
                                    if multiDragStartPositions.isEmpty {
                                        selectedEdgeId = nil
                                        controller.hoveredNodeId = nil
                                        controller.draggingNodeId = node.id
                                        multiDragStartPositions = controller.beginMultiDrag(multiSelectedNodeIds)
                                        #if canImport(AppKit)
                                        NSCursor.closedHand.set()
                                        #endif
                                    }
                                    controller.translateNodes(
                                        multiSelectedNodeIds,
                                        fromStarts: multiDragStartPositions,
                                        screenTranslation: value.translation
                                    )
                                    return
                                }
                                if controller.draggingNodeId != node.id {
                                    selectedEdgeId = nil
                                    controller.hoveredNodeId = nil
                                    lastDragHitTargetId = nil
                                    lastDragOptionPressed = false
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
                                // Xmind Drag-Onto-Node Reparenting, Option-Drag Multi-Parent & Father→Son Reversal!
                                if !isMiniMode && (onReparentNotes != nil || onConnectNotes != nil) {
                                    #if canImport(AppKit)
                                    let isOptionPressed = NSEvent.modifierFlags.contains(.option)
                                    #else
                                    let isOptionPressed = false
                                    #endif
                                    let hitTargetId = findReparentDropTargetNodeId(
                                        draggedNodeId: node.id,
                                        cursorScreenPoint: value.location,
                                        viewport: viewport,
                                        canvasSize: size
                                    )
                                    if hitTargetId != lastDragHitTargetId || isOptionPressed != lastDragOptionPressed {
                                        lastDragHitTargetId = hitTargetId
                                        lastDragOptionPressed = isOptionPressed
                                        if let hitTargetId {
                                            let plan = DiagramReparentEngine.planReparent(
                                                draggedId: node.id,
                                                targetId: hitTargetId,
                                                graph: controller.graph,
                                                preserveExistingParents: isOptionPressed
                                            )
                                            pendingReparentPlan = plan.isNoOp ? nil : plan
                                        } else {
                                            pendingReparentPlan = nil
                                        }
                                    }
                                }
                            }
                            .onEnded { _ in
                                if !multiDragStartPositions.isEmpty {
                                    controller.endMultiDrag(multiSelectedNodeIds)
                                    persistActiveMapPositions()
                                    multiDragStartPositions.removeAll()
                                    #if canImport(AppKit)
                                    NSCursor.arrow.set()
                                    #endif
                                    return
                                }
                                let dropPlan = pendingReparentPlan
                                pendingReparentPlan = nil
                                lastDragHitTargetId = nil
                                lastDragOptionPressed = false
                                activeCardDragStartWorld = nil
                                #if canImport(AppKit)
                                NSCursor.arrow.set()
                                #endif
                                if let plan = dropPlan, !plan.isNoOp {
                                    controller.draggingNodeId = nil
                                    controller.unpinAllNodesForCleanReflow()
                                    clearCanvasSelection()
                                    executeReparentPlan(plan)
                                } else {
                                    controller.endDraggingNode(node.id, keepPinned: true)
                                    persistActiveMapPositions()
                                }
                            }
                    )

                    // Inline Xmind Quick-Rename Overlay (triggered via Space or Right-Click -> Rename)
                    if !isMiniMode && renamingNodeId == node.id {
                        inlineRenameOverlay(for: node, palette: palette)
                    }

                    // Sleek Hover-Only '+' Branch Handles (Click '+' = instant child; Drag '+' = wire to ANY node!)
                    if !isMiniMode && onConnectNotes != nil && renamingNodeId != node.id {
                        if isCentralMindMapHub {
                            cardPortOverlay(
                                for: node,
                                role: .output,
                                offsetOverride: CGPoint(x: halfW, y: 0),
                                isCardActive: isFocused || isHovered || isDragging,
                                viewport: viewport,
                                canvasSize: size,
                                palette: palette
                            )
                            cardPortOverlay(
                                for: node,
                                role: .output,
                                offsetOverride: CGPoint(x: -halfW, y: 0),
                                isCardActive: isFocused || isHovered || isDragging,
                                viewport: viewport,
                                canvasSize: size,
                                palette: palette
                            )
                            if pendingWire != nil && pendingWire?.originNodeId != node.id {
                                cardPortOverlay(
                                    for: node,
                                    role: .input,
                                    offsetOverride: nil,
                                    isCardActive: true,
                                    viewport: viewport,
                                    canvasSize: size,
                                    palette: palette
                                )
                            }
                        } else {
                            cardPortOverlay(
                                for: node,
                                role: .output,
                                offsetOverride: nil,
                                isCardActive: isFocused || isHovered || isDragging,
                                viewport: viewport,
                                canvasSize: size,
                                palette: palette
                            )
                            if pendingWire != nil && pendingWire?.originNodeId != node.id {
                                cardPortOverlay(
                                    for: node,
                                    role: .input,
                                    offsetOverride: nil,
                                    isCardActive: true,
                                    viewport: viewport,
                                    canvasSize: size,
                                    palette: palette
                                )
                            }
                        }
                    }

                    // Xmind Subtree Collapse / Expand Pill (− / +N)
                    if !isMiniMode && hasChildren && renamingNodeId != node.id {
                        let collapseOffset = branchCollapsePillOffset(for: node)
                        let resolvedHex = styleStore.resolvedAccentHex(for: node, theme: activeTheme, branchColorMode: branchColorMode)
                        DiagramBranchCollapsePill(
                            isCollapsed: isCollapsed,
                            hiddenCount: hiddenCount,
                            accentColor: GraphTheme.swiftUIColor(hex: resolvedHex),
                            palette: palette,
                            isVisible: isHovered || isFocused || isCollapsed,
                            onToggle: {
                                controller.toggleCollapseBranch(node.id)
                                triggerRebuild(preservePositions: true, fitCamera: false, animate: true)
                            }
                        )
                        .equatable()
                        .offset(x: collapseOffset.x, y: collapseOffset.y)
                    }
                }
                .onHover { hovering in
                    if hovering {
                        if controller.draggingNodeId == nil && pendingWire == nil {
                            controller.hoveredNodeId = node.id
                        }
                    } else if controller.hoveredNodeId == node.id {
                        controller.hoveredNodeId = nil
                    }
                }
                .contextMenu {
                    cardContextMenu(
                        for: node,
                        graph: graph,
                        nodeById: nodeById,
                        hasChildren: hasChildren,
                        isCollapsed: isCollapsed
                    )
                }
                .scaleEffect(viewport.zoomScale)
                .position(screenCenter)
                .zIndex(Double(zPriority + 4))
            }

            // Layer 3.5: Interactive Relationship Label Pills (drag pill to sculpt curve live!) & Callout Text Overlays
            if !isMiniMode {
                ForEach(resolvedRelationships) { resolved in
                    let labelPos = viewport.worldToScreen(resolved.labelAnchor, viewportSize: size)
                    relationshipLabelOverlay(resolved: resolved, viewport: viewport, palette: palette)
                        .scaleEffect(viewport.zoomScale)
                        .position(labelPos)
                        .zIndex(16)
                }

                ForEach(resolvedCallouts) { resolved in
                    let center = CGPoint(x: resolved.bubbleRect.midX, y: resolved.bubbleRect.midY)
                    let pos = viewport.worldToScreen(center, viewportSize: size)
                    calloutTextOverlay(resolved: resolved)
                        .scaleEffect(viewport.zoomScale)
                        .position(pos)
                        .zIndex(17)
                }
            }

            // Layer 3.8: SVIP Shift-Drag Marquee Box Selection Overlay
            if !isMiniMode, let mStart = marqueeStartScreen, let mCurr = marqueeCurrentScreen {
                let mRect = CGRect(
                    x: min(mStart.x, mCurr.x),
                    y: min(mStart.y, mCurr.y),
                    width: abs(mCurr.x - mStart.x),
                    height: abs(mCurr.y - mStart.y)
                )
                Rectangle()
                    .fill(Color.accentColor.opacity(0.12))
                    .overlay(
                        Rectangle()
                            .strokeBorder(Color.accentColor.opacity(0.75), style: StrokeStyle(lineWidth: 1.25, dash: [5, 3]))
                    )
                    .frame(width: max(2, mRect.width), height: max(2, mRect.height))
                    .position(x: mRect.midX, y: mRect.midY)
                    .allowsHitTesting(false)
                    .zIndex(19)
            }

            // Layer 4: Live Drag-to-Connect Preview Wire (120Hz crisp rubber-band!)
            if !isMiniMode, let wire = pendingWire, let originNode = nodeById[wire.originNodeId] {
                liveWirePreviewOverlay(
                    wire: wire,
                    originNode: originNode,
                    targetNode: wire.snappedTargetNodeId.flatMap { nodeById[$0] },
                    viewport: viewport,
                    canvasSize: size,
                    palette: palette
                )
                .zIndex(20)
            }

            // Layer 5: Live Xmind Curved Drop-Preview Branch (Attach / Option Multi-Parent / Reversal)
            if !isMiniMode,
               let plan = pendingReparentPlan,
               let targetNode = nodeById[plan.targetId],
               let draggedNode = nodeById[plan.draggedId] {
                liveReparentPreviewOverlay(
                    plan: plan,
                    targetNode: targetNode,
                    draggedNode: draggedNode,
                    viewport: viewport,
                    canvasSize: size
                )
                .zIndex(25)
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
                        controller.cancelSmoothTransition()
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
        numberingPrefix: String? = nil,
        draggedSubtreeCount: Int = 0,
        isMultiSelected: Bool = false,
        isFocused: Bool,
        isNeighbor: Bool,
        isDimmed: Bool,
        isHovered: Bool,
        isDragging: Bool,
        isWireSnapTarget: Bool,
        isReparentDropTarget: Bool,
        isReparentReverseTarget: Bool,
        isDraggingOverDropTarget: Bool,
        isRelationshipOrigin: Bool = false,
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
            let accentHex = styleStore.resolvedAccentHex(
                for: node,
                theme: activeTheme,
                branchColorMode: branchColorMode
            )
            let marker = styleStore.markerByNodeId[node.id]
            let customShape = styleStore.shapeByNodeId[node.id]
            if nodeVisualStyle == .topic {
                XmindTopicNodeView(
                    node: node,
                    theme: activeTheme,
                    accentHex: accentHex,
                    marker: marker,
                    sticker: styleStore.stickerByNodeId[node.id],
                    hyperlink: styleStore.hyperlinkByNodeId[node.id],
                    imagePath: styleStore.imagePathByNodeId[node.id],
                    customShape: customShape,
                    fontFamily: activeFontFamily,
                    numberingPrefix: numberingPrefix,
                    labels: styleStore.labels(for: node.id),
                    equation: styleStore.equation(for: node.id),
                    taskInfo: styleStore.task(for: node.id),
                    handDrawnStyle: handDrawnStyle,
                    isMultiSelected: isMultiSelected,
                    draggedSubtreeCount: draggedSubtreeCount,
                    isFocused: isFocused,
                    isSelectedNote: node.id == selectedNoteId,
                    isConnectedNeighbor: isNeighbor,
                    isDimmed: isDimmed,
                    isHovered: isHovered,
                    isDragging: isDragging,
                    isWireSnapTarget: isWireSnapTarget,
                    isReparentDropTarget: isReparentDropTarget,
                    isReparentReverseTarget: isReparentReverseTarget,
                    isDraggingOverDropTarget: isDraggingOverDropTarget,
                    isRelationshipOrigin: isRelationshipOrigin,
                    palette: palette,
                    onOpenNote: {
                        onSelectNote(node.id)
                    }
                )
                .equatable()
            } else {
                DiagramNoteCardView(
                    node: node,
                    overrideAccentHex: accentHex,
                    marker: marker,
                    isFocused: isFocused,
                    isSelectedNote: node.id == selectedNoteId,
                    isConnectedNeighbor: isNeighbor,
                    isDimmed: isDimmed,
                    isHovered: isHovered,
                    isDragging: isDragging,
                    isWireSnapTarget: isWireSnapTarget,
                    isReparentDropTarget: isReparentDropTarget,
                    isReparentReverseTarget: isReparentReverseTarget,
                    isDraggingOverDropTarget: isDraggingOverDropTarget,
                    palette: palette,
                    onOpenNote: {
                        onSelectNote(node.id)
                    }
                )
                .equatable()
            }
        }
    }

    // MARK: - Xmind Inline Rename, Reparent Drop & Adaptive Ports

    private func inlineRenameOverlay(for node: GraphNode, palette: DiagramCanvasPalette) -> some View {
        let cardSize = controller.activeCardMetrics.cardSize
        let resolvedHex = styleStore.resolvedAccentHex(for: node, theme: activeTheme, branchColorMode: branchColorMode)
        let accent = GraphTheme.swiftUIColor(hex: resolvedHex)
        return VStack(spacing: 6) {
            TextField("Topic title…", text: $renamingDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, weight: .semibold))
                .focused($isInlineRenameFocused)
                .onAppear {
                    DispatchQueue.main.async {
                        isInlineRenameFocused = true
                    }
                }
                .onSubmit {
                    commitInlineRenameIfNeeded()
                }

            HStack(spacing: 8) {
                Button("Cancel") {
                    renamingNodeId = nil
                    renamingDraft = ""
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(palette.secondaryText)

                Spacer()

                Button("Save") {
                    commitInlineRenameIfNeeded()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: max(cardSize.width, 224), height: max(cardSize.height, 74))
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(accent, lineWidth: 2)
        )
        .shadow(color: accent.opacity(0.28), radius: 12, y: 3)
    }

    private func startInlineRename(for nodeId: UUID) {
        guard onRenameNote != nil, let node = controller.graph.node(for: nodeId) else { return }
        selectedEdgeId = nil
        renamingNodeId = nodeId
        renamingDraft = node.title
        DispatchQueue.main.async {
            isInlineRenameFocused = true
        }
    }

    private func commitInlineRenameIfNeeded() {
        guard let id = renamingNodeId else { return }
        let draft = renamingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingNodeId = nil
        renamingDraft = ""
        if !draft.isEmpty {
            onRenameNote?(id, draft)
        }
    }

    private func portOffsets(for node: GraphNode, role: DiagramPortRole) -> CGPoint {
        let sz = node.resolvedSize(fallback: controller.activeCardMetrics.cardSize)
        let halfW = sz.width * 0.5
        let halfH = sz.height * 0.5
        switch flowDirection {
        case .leftToRight, .braceMap, .timeline:
            return role == .input ? CGPoint(x: -halfW, y: 0) : CGPoint(x: halfW, y: 0)
        case .rightToLeft:
            return role == .input ? CGPoint(x: halfW, y: 0) : CGPoint(x: -halfW, y: 0)
        case .topToBottom, .matrix:
            return role == .input ? CGPoint(x: 0, y: -halfH) : CGPoint(x: 0, y: halfH)
        case .bottomToTop:
            return role == .input ? CGPoint(x: 0, y: halfH) : CGPoint(x: 0, y: -halfH)
        case .treeChart:
            return role == .input ? CGPoint(x: -halfW, y: 0) : CGPoint(x: -halfW + 26, y: halfH)
        case .mindMap:
            if node.branchSide < 0 {
                return role == .input ? CGPoint(x: halfW, y: 0) : CGPoint(x: -halfW, y: 0)
            } else {
                return role == .input ? CGPoint(x: -halfW, y: 0) : CGPoint(x: halfW, y: 0)
            }
        case .fishbone:
            if node.branchSide < 0 {
                return role == .input ? CGPoint(x: 0, y: halfH) : CGPoint(x: 0, y: -halfH)
            } else if node.branchSide > 0 {
                return role == .input ? CGPoint(x: 0, y: -halfH) : CGPoint(x: 0, y: halfH)
            } else {
                return role == .input ? CGPoint(x: -halfW, y: 0) : CGPoint(x: halfW, y: 0)
            }
        }
    }

    private func branchCollapsePillOffset(for node: GraphNode) -> CGPoint {
        let sz = node.resolvedSize(fallback: controller.activeCardMetrics.cardSize)
        let halfW = sz.width * 0.5
        let halfH = sz.height * 0.5
        switch flowDirection {
        case .leftToRight, .braceMap, .timeline:
            return CGPoint(x: halfW + 22, y: -halfH + 10)
        case .rightToLeft:
            return CGPoint(x: -halfW - 22, y: -halfH + 10)
        case .topToBottom, .matrix:
            return CGPoint(x: 24, y: halfH + 14)
        case .bottomToTop:
            return CGPoint(x: 24, y: -halfH - 14)
        case .treeChart:
            return CGPoint(x: -halfW + 52, y: halfH + 14)
        case .mindMap:
            return node.branchSide < 0
                ? CGPoint(x: -halfW - 22, y: -halfH + 10)
                : CGPoint(x: halfW + 22, y: -halfH + 10)
        case .fishbone:
            if node.branchSide < 0 {
                return CGPoint(x: 24, y: -halfH - 14)
            } else if node.branchSide > 0 {
                return CGPoint(x: 24, y: halfH + 14)
            } else {
                return CGPoint(x: -halfW - 22, y: -halfH + 10)
            }
        }
    }

    @ViewBuilder
    private func cardContextMenu(
        for node: GraphNode,
        graph: KnowledgeGraph,
        nodeById: [UUID: GraphNode],
        hasChildren: Bool,
        isCollapsed: Bool
    ) -> some View {
        if !isMiniMode {
            Button {
                openNodePreview(node.id)
            } label: {
                Label("Quick Preview Here", systemImage: "eye")
            }
        }

        Button {
            onSelectNote(node.id)
        } label: {
            Label("Open Note in Editor", systemImage: "arrow.up.right.square")
        }

        if !isMiniMode {
            if onRenameNote != nil {
                Button {
                    startInlineRename(for: node.id)
                } label: {
                    Label("Rename Node", systemImage: "pencil")
                }
            }

            if onCreateNote != nil && onConnectNotes != nil {
                Divider()

                Button {
                    addChildNode(under: node.id)
                } label: {
                    Label("Add Child Node (Tab)", systemImage: "plus.rectangle.on.rectangle")
                }

                Button {
                    addSiblingNode(nextTo: node.id)
                } label: {
                    Label("Add Sibling Node (Return)", systemImage: "rectangle.stack.badge.plus")
                }
            }

            if hasChildren {
                Button {
                    controller.toggleCollapseBranch(node.id)
                    triggerRebuild(preservePositions: true, fitCamera: false, animate: true)
                } label: {
                    Label(
                        isCollapsed ? "Expand Branch" : "Collapse Branch",
                        systemImage: isCollapsed ? "plus.circle" : "minus.circle"
                    )
                }
            }

            Divider()

            Menu {
                ForEach(XmindTopicShape.allCases) { shape in
                    Button {
                        styleStore.setShape(shape, for: node.id)
                    } label: {
                        if styleStore.shapeByNodeId[node.id] == shape {
                            Label(shape.displayName, systemImage: "checkmark")
                        } else {
                            Label(shape.displayName, systemImage: shape.systemImage)
                        }
                    }
                }
                if styleStore.shapeByNodeId[node.id] != nil {
                    Divider()
                    Button("Auto Shape") {
                        styleStore.setShape(nil, for: node.id)
                    }
                }
            } label: {
                Label("Topic Shape", systemImage: "rectangle.roundedtop")
            }

            let activeSheetId = styleStore.activeSheetId
            let accentHex = styleStore.resolvedAccentHex(for: node, theme: activeTheme, branchColorMode: branchColorMode)
            let hasBoundary = styleStore.boundary(for: node.id, inSheet: activeSheetId) != nil
            let hasSummary = styleStore.summary(for: node.id, inSheet: activeSheetId) != nil
            let hasCallout = styleStore.callout(for: node.id, inSheet: activeSheetId) != nil
            let hasTask = styleStore.task(for: node.id) != nil

            Button {
                styleStore.toggleBoundary(for: node.id, defaultTitle: node.displayTitle, colorHex: accentHex, sheetId: activeSheetId)
            } label: {
                Label(hasBoundary ? "Remove Boundary" : "Add Boundary (外框)", systemImage: "rectangle.dashed")
            }

            Button {
                styleStore.toggleSummary(for: node.id, defaultTitle: "Summary", colorHex: accentHex, sheetId: activeSheetId)
            } label: {
                Label(hasSummary ? "Remove Summary" : "Add Summary (概要)", systemImage: "curlybraces")
            }

            Button {
                styleStore.toggleCallout(for: node.id, defaultText: "Key note", colorHex: accentHex, sheetId: activeSheetId)
            } label: {
                Label(hasCallout ? "Remove Callout" : "Add Callout (标注气泡)", systemImage: "bubble.left.and.text.bubble.right")
            }

            Button {
                startRelationshipMode(from: node.id)
            } label: {
                Label("Draw Relationship (关联线)", systemImage: "arrow.triangle.swap")
            }

            Button {
                if hasTask {
                    styleStore.setTask(nil, for: node.id)
                } else {
                    _ = styleStore.ensureDefaultTask(for: node.id)
                }
            } label: {
                Label(hasTask ? "Remove from Gantt" : "Schedule in Gantt (甘特排期)", systemImage: "chart.bar.xaxis")
            }

            if hasChildren {
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                        drillDownRootId = node.id
                    }
                } label: {
                    Label("Show Branch Only (专注此分支)", systemImage: "scope")
                }
            }

            Divider()

            Button {
                styleStore.copyStyle(from: node.id)
            } label: {
                Label("Copy Topic Style (⌥⌘C)", systemImage: "paintbrush")
            }

            if styleStore.styleClipboard != nil {
                Button {
                    _ = styleStore.pasteStyle(to: node.id)
                } label: {
                    Label("Paste Topic Style (⌥⌘V)", systemImage: "doc.on.clipboard")
                }
            }

            Button {
                controller.focusedNodeId = node.id
                inspectorTab = .topic
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    isFormatInspectorVisible = true
                }
            } label: {
                Label("Format Topic…", systemImage: "paintbrush.pointed")
            }

            Menu {
                ForEach(XmindSticker.allCases) { st in
                    Button {
                        styleStore.setSticker(st, for: node.id)
                    } label: {
                        Label(st.displayName, systemImage: st.systemImage)
                    }
                }
                if styleStore.stickerByNodeId[node.id] != nil {
                    Divider()
                    Button("Remove Sticker") {
                        styleStore.setSticker(nil, for: node.id)
                    }
                }
            } label: {
                Label("Sticker (SVIP)", systemImage: "face.smiling")
            }

            Divider()

            Menu {
                ForEach(XmindColorTheme.customColorSwatches, id: \.hex) { swatch in
                    Button {
                        withAnimation(.easeInOut(duration: 0.20)) {
                            styleStore.setCustomColor(swatch.hex, for: node.id)
                        }
                    } label: {
                        if styleStore.customColorByNodeId[node.id] == swatch.hex {
                            Label(swatch.name, systemImage: "checkmark")
                        } else {
                            Label(swatch.name, systemImage: "circle.fill")
                        }
                    }
                }
                if styleStore.customColorByNodeId[node.id] != nil {
                    Divider()
                    Button("Reset to Theme Color") {
                        withAnimation(.easeInOut(duration: 0.20)) {
                            styleStore.setCustomColor(nil, for: node.id)
                        }
                    }
                }
            } label: {
                Label("Topic Color", systemImage: "paintpalette")
            }

            Menu {
                ForEach(XmindTopicMarker.allCases) { marker in
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                            styleStore.setMarker(marker, for: node.id)
                        }
                    } label: {
                        Label(marker.displayName, systemImage: marker.systemImage)
                    }
                }
                if styleStore.markerByNodeId[node.id] != nil {
                    Divider()
                    Button("Clear Marker") {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                            styleStore.setMarker(nil, for: node.id)
                        }
                    }
                }
            } label: {
                Label("Marker", systemImage: "star.circle")
            }

            Divider()

            if !isMiniMode || onConnectNotes != nil {
                let existingOutTargets = Set(
                    graph.edges
                        .filter { $0.kind == .explicitLink && $0.sourceId == node.id }
                        .map(\.targetId)
                )
                let candidates = graph.nodes
                    .filter { $0.id != node.id && !existingOutTargets.contains($0.id) }
                    .sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
                if !candidates.isEmpty {
                    Menu {
                        ForEach(candidates) { target in
                            Button {
                                controller.unpinAllNodesForCleanReflow()
                                clearCanvasSelection()
                                connectInActiveMap(node.id, target.id)
                            } label: {
                                Text(target.displayTitle)
                            }
                        }
                    } label: {
                        Label("Connect Output → Note", systemImage: "arrow.right.circle")
                    }
                }
            }

            let incidentExplicit = graph.edges.filter {
                $0.kind == .explicitLink && ($0.sourceId == node.id || $0.targetId == node.id)
            }
            if !incidentExplicit.isEmpty {
                Menu {
                    ForEach(incidentExplicit) { edge in
                        let isOut = edge.sourceId == node.id
                        let peerId = isOut ? edge.targetId : edge.sourceId
                        let peerTitle = nodeById[peerId]?.displayTitle ?? "Note"
                        Button {
                            let plan = DiagramReparentEngine.planReverseEdge(
                                sourceId: edge.sourceId,
                                targetId: edge.targetId,
                                graph: graph
                            )
                            clearCanvasSelection()
                            executeReparentPlan(plan)
                        } label: {
                            Text(isOut ? "⇄ Reverse → \(peerTitle)" : "⇄ Reverse ← \(peerTitle)")
                        }
                    }
                } label: {
                    Label("Reverse Link Direction", systemImage: "arrow.triangle.2.circlepath")
                }

                if !isMiniMode || onDisconnectNotes != nil {
                    Menu {
                        ForEach(incidentExplicit) { edge in
                            let isOut = edge.sourceId == node.id
                            let peerId = isOut ? edge.targetId : edge.sourceId
                            let peerTitle = nodeById[peerId]?.displayTitle ?? "Note"
                            Button(role: .destructive) {
                                clearCanvasSelection()
                                disconnectInActiveMap(edge.sourceId, edge.targetId)
                            } label: {
                                Text(isOut ? "→ \(peerTitle)" : "← \(peerTitle)")
                            }
                        }
                    } label: {
                        Label("Disconnect Link", systemImage: "link.badge.minus")
                    }
                }
            }

            if let onMoveNoteToFolder, folders.count > 1 {
                Menu {
                    ForEach(folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                        Button {
                            onMoveNoteToFolder(node.id, folder.id)
                        } label: {
                            if folder.id == node.folderId {
                                Label(folder.name, systemImage: "checkmark")
                            } else {
                                Label(folder.name, systemImage: folder.icon)
                            }
                        }
                    }
                } label: {
                    Label("Move to Folder", systemImage: "folder")
                }
            }

            Divider()

            Button {
                selectedEdgeId = nil
                controller.focusedNodeId = node.id
                controller.centerCamera(on: node.id, animated: true)
            } label: {
                Label("Spotlight Connections", systemImage: "scope")
            }

            Button {
                controller.centerCamera(on: node.id, animated: true)
            } label: {
                Label("Center View on Card", systemImage: "viewfinder")
            }

            if node.isFixed {
                Button {
                    controller.resetSingleCardPosition(node.id)
                    persistActiveMapPositions()
                } label: {
                    Label("Reset Card Position", systemImage: "arrow.uturn.backward")
                }
            }

            Button {
                clearCanvasSelection()
                controller.resetAndReheat(centerNoteId: selectedNoteId, animated: true)
                styleStore.saveNodePositions([:], forSheet: styleStore.activeSheetId)
            } label: {
                Label("Auto Layout All Cards", systemImage: "wand.and.stars")
            }

            Divider()

            Button {
                removeNodesFromActiveMap([node.id])
            } label: {
                Label("Remove from This Map", systemImage: "minus.circle")
            }

            if let onDeleteNote {
                Button(role: .destructive) {
                    removeNodesFromActiveMap([node.id])
                    onDeleteNote(node.id)
                } label: {
                    Label("Move Note to Trash", systemImage: "trash")
                }
            }
        }
    }

    private func cardPortOverlay(
        for node: GraphNode,
        role: DiagramPortRole,
        offsetOverride: CGPoint? = nil,
        isCardActive: Bool,
        viewport: GraphViewportTransform,
        canvasSize: CGSize,
        palette: DiagramCanvasPalette
    ) -> some View {
        let portOffset = offsetOverride ?? portOffsets(for: node, role: role)
        let offsetX = portOffset.x
        let offsetY = portOffset.y

        let isOrigin = pendingWire?.originNodeId == node.id
            && pendingWire?.originRole == role
            && pendingWire?.originOffsetOverride == offsetOverride
        let expectedTargetRole: DiagramPortRole? = pendingWire.map { $0.originRole == .output ? .input : .output }
        let isValidDropTarget = pendingWire != nil
            && pendingWire?.originNodeId != node.id
            && expectedTargetRole == role
        let isSnapped = isValidDropTarget && pendingWire?.snappedTargetNodeId == node.id
        let isConnected = role == .input ? node.inDegree > 0 : node.outDegree > 0
        let resolvedHex = styleStore.resolvedAccentHex(for: node, theme: activeTheme, branchColorMode: branchColorMode)
        let accent = GraphTheme.swiftUIColor(hex: resolvedHex)

        return DiagramConnectionPortHandle(
            role: role,
            accentColor: accent,
            palette: palette,
            isConnected: isConnected,
            isCardActive: isCardActive,
            isWireDragging: pendingWire != nil,
            isValidDropTarget: isValidDropTarget,
            isSnappedTarget: isSnapped,
            isOriginPort: isOrigin,
            onTapAddChild: (role == .output && onCreateNote != nil) ? {
                addChildNode(under: node.id, startRename: true)
            } : nil
        )
        .equatable()
        .offset(x: offsetX, y: offsetY)
        .highPriorityGesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .named("diagramCanvasSpace"))
                .onChanged { value in
                    selectedEdgeId = nil
                    controller.hoveredNodeId = nil
                    let cursor = value.location
                    let snapped = findSnapTargetNodeId(
                        nearScreenPoint: cursor,
                        originNodeId: node.id,
                        originRole: role,
                        viewport: viewport,
                        canvasSize: canvasSize
                    )
                    pendingWire = PendingWireDrag(
                        originNodeId: node.id,
                        originRole: role,
                        originOffsetOverride: offsetOverride,
                        cursorScreenPoint: cursor,
                        snappedTargetNodeId: snapped
                    )
                    #if canImport(AppKit)
                    NSCursor.crosshair.set()
                    #endif
                }
                .onEnded { value in
                    let finalCursor = value.location
                    let resolvedTarget = pendingWire?.snappedTargetNodeId ?? findSnapTargetNodeId(
                        nearScreenPoint: finalCursor,
                        originNodeId: node.id,
                        originRole: role,
                        viewport: viewport,
                        canvasSize: canvasSize
                    )
                    pendingWire = nil
                    #if canImport(AppKit)
                    NSCursor.arrow.set()
                    #endif
                    if let targetId = resolvedTarget, targetId != node.id {
                        controller.unpinAllNodesForCleanReflow()
                        clearCanvasSelection()
                        if role == .output {
                            connectInActiveMap(node.id, targetId)
                        } else {
                            connectInActiveMap(targetId, node.id)
                        }
                    } else {
                        controller.hoveredNodeId = nil
                    }
                }
        )
    }

    private func portWorldPoint(for node: GraphNode, role: DiagramPortRole, offsetOverride: CGPoint? = nil) -> CGPoint {
        let offset = offsetOverride ?? portOffsets(for: node, role: role)
        return CGPoint(x: node.position.x + offset.x, y: node.position.y + offset.y)
    }

    private func findReparentDropTargetNodeId(
        draggedNodeId: UUID,
        cursorScreenPoint cursor: CGPoint,
        viewport: GraphViewportTransform,
        canvasSize: CGSize
    ) -> UUID? {
        let fallback = controller.activeCardMetrics.cardSize
        let cushion: CGFloat = 10.0

        var bestId: UUID?
        var bestDist = CGFloat.greatestFiniteMagnitude

        for candidate in controller.graph.nodes where candidate.id != draggedNodeId {
            let sz = candidate.resolvedSize(fallback: fallback)
            let scaledHalfW = sz.width * 0.5 * viewport.zoomScale
            let scaledHalfH = sz.height * 0.5 * viewport.zoomScale
            let center = viewport.worldToScreen(candidate.position, viewportSize: canvasSize)
            let rect = CGRect(
                x: center.x - scaledHalfW - cushion,
                y: center.y - scaledHalfH - cushion,
                width: (scaledHalfW + cushion) * 2,
                height: (scaledHalfH + cushion) * 2
            )
            if rect.contains(cursor) {
                let d = hypot(cursor.x - center.x, cursor.y - center.y)
                if d < bestDist {
                    bestDist = d
                    bestId = candidate.id
                }
            }
        }
        return bestId
    }

    private func liveReparentPreviewOverlay(
        plan: DiagramReparentPlan,
        targetNode: GraphNode,
        draggedNode: GraphNode,
        viewport: GraphViewportTransform,
        canvasSize: CGSize
    ) -> some View {
        let targetScreen = viewport.worldToScreen(targetNode.position, viewportSize: canvasSize)
        let draggedScreen = viewport.worldToScreen(draggedNode.position, viewportSize: canvasSize)
        let targetSz = targetNode.resolvedSize(fallback: controller.activeCardMetrics.cardSize)
        let scaledHalfH = targetSz.height * 0.5 * viewport.zoomScale
        let isMultiParentAdd = !plan.isReversal && plan.edgesToDisconnect.isEmpty && draggedNode.inDegree > 0
        let badgeColor: Color = {
            if plan.isReversal { return Color(red: 0.56, green: 0.34, blue: 0.96) }
            if isMultiParentAdd { return Color(red: 0.16, green: 0.48, blue: 0.98) }
            return Color(red: 0.14, green: 0.77, blue: 0.45)
        }()
        let badgeIcon = plan.isReversal
            ? "arrow.triangle.2.circlepath"
            : (isMultiParentAdd ? "plus.circle.fill" : "arrow.turn.down.right")
        let badgeText: String = {
            if plan.isReversal {
                return "Reverse: \(targetNode.displayTitle) → \(draggedNode.displayTitle)"
            } else if isMultiParentAdd {
                return "Add Link (⌥): \(targetNode.displayTitle) → \(draggedNode.displayTitle)"
            }
            return "Attach: \(targetNode.displayTitle) → \(draggedNode.displayTitle)"
        }()

        return ZStack {
            Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
                // Authentic Xmind curved Bézier drop preview branch!
                let goingRight = draggedScreen.x >= targetScreen.x
                let cgPath = DiagramEdgeRouter.smoothBezierPath(
                    from: targetScreen,
                    to: draggedScreen,
                    sourceSide: goingRight ? .right : .left,
                    targetSide: goingRight ? .left : .right
                )
                context.stroke(
                    Path(cgPath),
                    with: .color(badgeColor.opacity(0.26)),
                    style: StrokeStyle(lineWidth: 7.0, lineCap: .round)
                )
                context.stroke(
                    Path(cgPath),
                    with: .color(badgeColor.opacity(0.90)),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 4])
                )
            }

            HStack(spacing: 5) {
                Image(systemName: badgeIcon)
                    .font(.system(size: 10.5, weight: .bold))
                Text(badgeText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Capsule().fill(badgeColor))
            .shadow(color: Color.black.opacity(0.24), radius: 7, y: 2)
            .position(x: targetScreen.x, y: max(26, targetScreen.y - scaledHalfH - 22))
        }
        .allowsHitTesting(false)
    }

    private func connectInActiveMap(_ sourceId: UUID, _ targetId: UUID) {
        if isMiniMode {
            onConnectNotes?(sourceId, targetId)
        } else {
            styleStore.connectNodes(sourceId: sourceId, targetId: targetId, inSheet: styleStore.activeSheetId)
            styleStore.saveNodePositions([:], forSheet: styleStore.activeSheetId)
        }
    }

    private func disconnectInActiveMap(_ sourceId: UUID, _ targetId: UUID) {
        if isMiniMode {
            onDisconnectNotes?(sourceId, targetId)
        } else {
            styleStore.disconnectNodes(sourceId: sourceId, targetId: targetId, inSheet: styleStore.activeSheetId)
        }
    }

    private func removeNodesFromActiveMap(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        clearCanvasSelection()
        styleStore.removeNodes(ids, fromSheet: styleStore.activeSheetId)
    }

    private func executeReparentPlan(_ plan: DiagramReparentPlan) {
        guard !plan.isNoOp else { return }
        if !isMiniMode {
            styleStore.applyEdgeMutations(
                disconnect: plan.edgesToDisconnect.map { ($0.sourceId, $0.targetId) },
                connect: plan.edgesToConnect.map { ($0.sourceId, $0.targetId) },
                inSheet: styleStore.activeSheetId
            )
            styleStore.saveNodePositions([:], forSheet: styleStore.activeSheetId)
        } else if let onReparentNotes {
            onReparentNotes(plan)
        } else {
            for edge in plan.edgesToDisconnect {
                onDisconnectNotes?(edge.sourceId, edge.targetId)
            }
            for edge in plan.edgesToConnect {
                onConnectNotes?(edge.sourceId, edge.targetId)
            }
        }
    }

    private func addChildNode(under parentId: UUID, startRename: Bool = true) {
        guard onCreateNote != nil else { return }
        if controller.collapsedNodeIds.contains(parentId) {
            controller.collapsedNodeIds.remove(parentId)
        }
        controller.unpinAllNodesForCleanReflow()
        suppressNextSelectionFocus = true
        if let childId = onCreateNote?(nil) {
            suppressNextSelectionFocusNoteId = childId
            if !isMiniMode {
                styleStore.addNodes([childId], toSheet: styleStore.activeSheetId)
            }
            connectInActiveMap(parentId, childId)
            clearCanvasSelection()
            if startRename && onRenameNote != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    startInlineRename(for: childId)
                }
            }
        } else {
            suppressNextSelectionFocus = false
        }
    }

    private func addSiblingNode(nextTo nodeId: UUID, startRename: Bool = true) {
        guard onCreateNote != nil else { return }
        let parentId = controller.firstExplicitParentId(of: nodeId)
        controller.unpinAllNodesForCleanReflow()
        suppressNextSelectionFocus = true
        if let siblingId = onCreateNote?(nil) {
            suppressNextSelectionFocusNoteId = siblingId
            if !isMiniMode {
                styleStore.addNodes([siblingId], toSheet: styleStore.activeSheetId)
            }
            if let parentId {
                connectInActiveMap(parentId, siblingId)
            }
            clearCanvasSelection()
            if startRename && onRenameNote != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    startInlineRename(for: siblingId)
                }
            }
        } else {
            suppressNextSelectionFocus = false
        }
    }

    private func openNodePreview(_ nodeId: UUID) {
        guard !isMiniMode else {
            onSelectNote(nodeId)
            return
        }
        commitInlineRenameIfNeeded()
        selectedEdgeId = nil
        controller.hoveredNodeId = nil
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            previewingNodeId = nodeId
            controller.focusedNodeId = nodeId
        }
    }

    private func dismissNodePreview() {
        guard previewingNodeId != nil else { return }
        onDismissNotePreview?()
        #if canImport(AppKit)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
        withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
            previewingNodeId = nil
        }
        clearCanvasSelection()
    }

    /// Floating in-canvas note preview sheet with generous breathable air on all 4 sides.
    /// Click anywhere on the surrounding canvas air (or press Esc) to smoothly glide back to the mind map!
    private func inCanvasNotePreviewOverlay(
        noteId: UUID,
        canvasSize: CGSize,
        palette: DiagramCanvasPalette
    ) -> some View {
        let cardDim = XmindNotePreviewLayout.cardSize(for: canvasSize)
        let fullGraph = controller.unfoldedGraphSnapshot
        let graphNode = fullGraph.node(for: noteId)
        let noteModel = notes.first(where: { $0.id == noteId })
        let titleText: String = {
            let t = noteModel?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? graphNode?.title ?? ""
            return t.isEmpty ? "Untitled Note" : t
        }()
        let folderName = graphNode?.folderName
            ?? folders.first(where: { $0.id == noteModel?.folderId })?.name
            ?? "Notes"
        let accentHex: String = {
            if let graphNode {
                return styleStore.resolvedAccentHex(for: graphNode, theme: activeTheme, branchColorMode: branchColorMode)
            }
            return activeTheme.branchColorHex(at: 0)
        }()
        let accent = GraphTheme.swiftUIColor(hex: accentHex)

        // Upstream & downstream connected notes for 1-click hopping inside the preview
        let upstreamNodes: [GraphNode] = fullGraph.edges
            .filter { $0.kind == .explicitLink && $0.targetId == noteId }
            .compactMap { fullGraph.node(for: $0.sourceId) }
        let downstreamNodes: [GraphNode] = fullGraph.edges
            .filter { $0.kind == .explicitLink && $0.sourceId == noteId }
            .compactMap { fullGraph.node(for: $0.targetId) }

        return ZStack {
            // Generous surrounding canvas "air" — click anywhere here to return directly to the canvas!
            Rectangle()
                .fill(Color.black.opacity(palette.isDark ? 0.42 : 0.16))
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissNodePreview()
                }
                .onHover { hovering in
                    #if canImport(AppKit)
                    if hovering {
                        NSCursor.arrow.set()
                    }
                    #endif
                }
                .transition(.opacity)

            // Floating In-Canvas Note Preview Card
            VStack(spacing: 0) {
                // 1. Clean Minimalist Preview Header
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(accent)
                        .frame(width: 4, height: 22)

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 7) {
                            Text(titleText)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)

                            Text(folderName)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(accent.opacity(palette.isDark ? 0.20 : 0.12)))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    Button {
                        let target = noteId
                        dismissNodePreview()
                        onSelectNote(target)
                    } label: {
                        HStack(spacing: 4) {
                            Text("Full Editor")
                                .font(.system(size: 11.5, weight: .semibold))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.chipFill))
                    }
                    .buttonStyle(.plain)
                    .help("Open in full editor pane")

                    Button {
                        dismissNodePreview()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(palette.chipFill))
                    }
                    .buttonStyle(.plain)
                    .help("Return to canvas (Esc or click surrounding area)")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(palette.toolbarBackground)

                // 2. Quiet Connected-Node Quick-Hop Strip (only when linked neighbors exist)
                if !upstreamNodes.isEmpty || !downstreamNodes.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(upstreamNodes) { peer in
                                Button {
                                    onDismissNotePreview?()
                                    openNodePreview(peer.id)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.left")
                                            .font(.system(size: 9, weight: .bold))
                                        Text(peer.displayTitle)
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(palette.secondaryText)
                                    .padding(.horizontal, 8.5)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(palette.chipFill))
                                }
                                .buttonStyle(.plain)
                                .help("Jump to parent topic \"\(peer.displayTitle)\"")
                            }

                            ForEach(downstreamNodes) { peer in
                                let peerAccent = GraphTheme.swiftUIColor(
                                    hex: styleStore.resolvedAccentHex(for: peer, theme: activeTheme, branchColorMode: branchColorMode)
                                )
                                Button {
                                    onDismissNotePreview?()
                                    openNodePreview(peer.id)
                                } label: {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(peerAccent)
                                            .frame(width: 6, height: 6)
                                        Text(peer.displayTitle)
                                            .font(.system(size: 11, weight: .medium))
                                            .lineLimit(1)
                                        Image(systemName: "arrow.right")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .foregroundStyle(palette.primaryText)
                                    .padding(.horizontal, 8.5)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(peerAccent.opacity(palette.isDark ? 0.18 : 0.10)))
                                }
                                .buttonStyle(.plain)
                                .help("Jump to child topic \"\(peer.displayTitle)\"")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    }
                    .background(palette.toolbarBackground.opacity(0.92))
                }

                Rectangle()
                    .fill(palette.hudBorder)
                    .frame(height: 0.75)

                // 3. Full Interactive Note Editor (or Fallback Rich Note Preview)
                if let notePreviewBuilder {
                    notePreviewBuilder(
                        noteId,
                        { nextId in
                            openNodePreview(nextId)
                        },
                        {
                            dismissNodePreview()
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let noteModel {
                    fallbackRichNotePreview(note: noteModel, palette: palette)
                }
            }
            .frame(width: cardDim.width, height: cardDim.height)
            .background(palette.cardFill)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.hudBorder.opacity(1.2), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(palette.isDark ? 0.55 : 0.22), radius: 32, x: 0, y: 14)
            .transition(.scale(scale: 0.93).combined(with: .opacity))
        }
    }

    /// Clean built-in rich document preview used when `KnowledgeGraphView` is hosted standalone without `notePreviewBuilder`.
    private func fallbackRichNotePreview(note: Note, palette: DiagramCanvasPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(note.document.segments.enumerated()), id: \.offset) { _, segment in
                    if case .richText(_, let paragraphs) = segment {
                        ForEach(paragraphs) { para in
                            let text = para.plainText
                            if !text.isEmpty {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    if para.style == .checklist {
                                        Image(systemName: para.isChecked ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(para.isChecked ? Color.accentColor : palette.tertiaryText)
                                    } else if para.style == .bulletList {
                                        Text("•").foregroundStyle(palette.secondaryText)
                                    }
                                    Text(text)
                                        .font(
                                            para.style == .title ? .system(size: 22, weight: .bold)
                                                : (para.style == .heading ? .system(size: 17, weight: .semibold)
                                                   : (para.style == .subheading ? .system(size: 15, weight: .semibold)
                                                      : .system(size: 14)))
                                        )
                                        .foregroundStyle(para.isChecked ? palette.tertiaryText : palette.primaryText)
                                        .strikethrough(para.isChecked)
                                }
                            }
                        }
                    }
                }
                if note.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Empty note")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.tertiaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .background(palette.cardFill)
    }

    private func handleCanvasKeyAction(_ action: DiagramCanvasKeyAction) -> Bool {
        if previewingNodeId != nil {
            if case .escape = action {
                dismissNodePreview()
                return true
            }
            return false
        }
        if isNewNodePopoverPresented {
            if case .escape = action {
                isNewNodePopoverPresented = false
                return true
            }
            return false
        }
        if renamingNodeId != nil {
            if case .escape = action {
                renamingNodeId = nil
                renamingDraft = ""
                return true
            }
            return false
        }

        if editingAnnotation != nil {
            if case .escape = action {
                editingAnnotation = nil
                editingAnnotationDraft = ""
                return true
            }
            return false
        }

        if isCommandPalettePresented {
            if case .escape = action {
                withAnimation(.easeInOut(duration: 0.16)) { isCommandPalettePresented = false }
                return true
            }
            return false
        }
        if isTemplateGalleryPresented {
            if case .escape = action {
                withAnimation(.easeInOut(duration: 0.18)) { isTemplateGalleryPresented = false }
                return true
            }
            return false
        }
        if isInsightsPresented {
            if case .escape = action {
                withAnimation(.easeInOut(duration: 0.18)) { isInsightsPresented = false }
                return true
            }
            return false
        }

        switch action {
        case .escape:
            if relationshipOriginNodeId != nil {
                relationshipOriginNodeId = nil
                return true
            }
            if !multiSelectedNodeIds.isEmpty {
                multiSelectedNodeIds.removeAll()
                return true
            }
            let hasActive = selectedEdgeId != nil
                || controller.focusedNodeId != nil
                || controller.hoveredNodeId != nil
                || pendingWire != nil
                || pendingReparentPlan != nil
            guard hasActive else { return false }
            pendingReparentPlan = nil
            clearCanvasSelection()
            return true

        case .addChild:
            guard let focusId = controller.focusedNodeId, controller.graph.node(for: focusId) != nil else { return false }
            addChildNode(under: focusId)
            return true

        case .addSibling:
            guard let focusId = controller.focusedNodeId, controller.graph.node(for: focusId) != nil else { return false }
            addSiblingNode(nextTo: focusId)
            return true

        case .rename:
            guard let focusId = controller.focusedNodeId, controller.graph.node(for: focusId) != nil, onRenameNote != nil else { return false }
            startInlineRename(for: focusId)
            return true

        case .deleteSelected:
            if let selEdgeId = selectedEdgeId,
               let routed = controller.routedEdges.first(where: { $0.id == selEdgeId }) {
                selectedEdgeId = nil
                disconnectInActiveMap(routed.edge.sourceId, routed.edge.targetId)
                return true
            }
            if !isMiniMode {
                let activeIds = Set(effectiveNotes.map(\.id))
                let scopedMulti = multiSelectedNodeIds.filter { activeIds.contains($0) }
                if !scopedMulti.isEmpty {
                    removeNodesFromActiveMap(scopedMulti)
                    return true
                }
                if let focusId = controller.focusedNodeId, activeIds.contains(focusId) {
                    removeNodesFromActiveMap([focusId])
                    return true
                }
            }
            return false

        case .toggleCollapse:
            guard let focusId = controller.focusedNodeId, controller.graph.node(for: focusId) != nil, controller.hasExplicitChildren(focusId) else { return false }
            controller.toggleCollapseBranch(focusId)
            triggerRebuild(preservePositions: true, fitCamera: false, animate: true)
            return true

        case .toggleBoundary:
            guard let focusId = controller.focusedNodeId, let node = controller.graph.node(for: focusId) else { return false }
            let hex = styleStore.resolvedAccentHex(for: node, theme: activeTheme, branchColorMode: branchColorMode)
            styleStore.toggleBoundary(for: focusId, defaultTitle: node.displayTitle, colorHex: hex, sheetId: styleStore.activeSheetId)
            return true

        case .startRelationship:
            guard let focusId = controller.focusedNodeId, controller.graph.node(for: focusId) != nil else { return false }
            startRelationshipMode(from: focusId)
            return true

        case .reorderSibling(let delta):
            guard let focusId = controller.focusedNodeId, controller.graph.node(for: focusId) != nil else { return false }
            reorderSiblingBranch(focusId, delta: delta)
            return true

        case .undoStyle:
            guard styleStore.canUndo else { return false }
            styleStore.undo()
            return true

        case .redoStyle:
            guard styleStore.canRedo else { return false }
            styleStore.redo()
            return true

        case .resetZoom100:
            controller.resetZoomTo100(animated: true)
            return true

        case .togglePitchMode:
            guard !controller.graph.isEmpty else { return false }
            withAnimation(.easeInOut(duration: 0.24)) { isPitchModePresented.toggle() }
            return true

        case .toggleZenMode:
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                isZenMode.toggle()
                if isZenMode { isFormatInspectorVisible = false }
            }
            return true

        case .drillDownFocused:
            if drillDownRootId != nil && controller.focusedNodeId == nil {
                drillDownRootId = nil
                return true
            }
            guard let focusId = controller.focusedNodeId else { return false }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                drillDownRootId = (drillDownRootId == focusId) ? nil : focusId
            }
            return true

        case .toggleCallout:
            guard let focusId = controller.focusedNodeId, let node = controller.graph.node(for: focusId) else { return false }
            let hex = styleStore.resolvedAccentHex(for: node, theme: activeTheme, branchColorMode: branchColorMode)
            styleStore.toggleCallout(for: focusId, defaultText: "Key note", colorHex: hex, sheetId: styleStore.activeSheetId)
            return true

        case .copyTopicStyle:
            guard let focusId = controller.focusedNodeId else { return false }
            styleStore.copyStyle(from: focusId)
            return true

        case .pasteTopicStyle:
            guard let focusId = controller.focusedNodeId else { return false }
            return styleStore.pasteStyle(to: focusId)

        case .foldLevel(let depth):
            controller.foldToLevel(depth)
            triggerRebuild(preservePositions: false, fitCamera: true, animate: true)
            return true

        case .openCommandPalette:
            withAnimation(.easeInOut(duration: 0.16)) { isCommandPalettePresented.toggle() }
            return true

        case .navigate(let dx, let dy):
            guard let focusId = controller.focusedNodeId else {
                if let first = controller.graph.nodes.first {
                    controller.focusedNodeId = first.id
                    return true
                }
                return false
            }
            if let nextId = controller.nearestNode(from: focusId, direction: CGVector(dx: dx, dy: dy)) {
                selectedEdgeId = nil
                controller.focusedNodeId = nextId
                return true
            }
            return false
        }
    }

    private func findSnapTargetNodeId(
        nearScreenPoint cursor: CGPoint,
        originNodeId: UUID,
        originRole: DiagramPortRole,
        viewport: GraphViewportTransform,
        canvasSize: CGSize
    ) -> UUID? {
        let receivingRole: DiagramPortRole = originRole == .output ? .input : .output
        let portSnapRadius = max(28.0, 38.0 * viewport.zoomScale)
        let fallback = controller.activeCardMetrics.cardSize

        var bestNodeId: UUID?
        var bestDistance = CGFloat.greatestFiniteMagnitude

        // 1. Prefer snapping to the closest receiving port within magnetic radius
        for candidate in controller.graph.nodes where candidate.id != originNodeId {
            let portScreen = viewport.worldToScreen(portWorldPoint(for: candidate, role: receivingRole), viewportSize: canvasSize)
            let dist = hypot(cursor.x - portScreen.x, cursor.y - portScreen.y)
            if dist <= portSnapRadius && dist < bestDistance {
                bestDistance = dist
                bestNodeId = candidate.id
            }
        }
        if let bestNodeId {
            return bestNodeId
        }

        // 2. Fallback: dropping anywhere over another card's body (with 18pt generous cushion) connects cleanly
        for candidate in controller.graph.nodes where candidate.id != originNodeId {
            let sz = candidate.resolvedSize(fallback: fallback)
            let scaledHalfW = sz.width * 0.5 * viewport.zoomScale
            let scaledHalfH = sz.height * 0.5 * viewport.zoomScale
            let center = viewport.worldToScreen(candidate.position, viewportSize: canvasSize)
            let rect = CGRect(
                x: center.x - scaledHalfW - 18,
                y: center.y - scaledHalfH - 18,
                width: (scaledHalfW + 18) * 2,
                height: (scaledHalfH + 18) * 2
            )
            if rect.contains(cursor) {
                return candidate.id
            }
        }
        return nil
    }

    private func liveWirePreviewOverlay(
        wire: PendingWireDrag,
        originNode: GraphNode,
        targetNode: GraphNode?,
        viewport: GraphViewportTransform,
        canvasSize: CGSize,
        palette: DiagramCanvasPalette
    ) -> some View {
        let startScreen = viewport.worldToScreen(
            portWorldPoint(for: originNode, role: wire.originRole, offsetOverride: wire.originOffsetOverride),
            viewportSize: canvasSize
        )
        let receivingRole: DiagramPortRole = wire.originRole == .output ? .input : .output
        let endScreen: CGPoint = targetNode.map { target in
            if flowDirection == .mindMap {
                let halfW = target.resolvedSize(fallback: controller.activeCardMetrics.cardSize).width * 0.5
                let offset = target.position.x >= originNode.position.x
                    ? CGPoint(x: -halfW, y: 0)
                    : CGPoint(x: halfW, y: 0)
                return viewport.worldToScreen(portWorldPoint(for: target, role: receivingRole, offsetOverride: offset), viewportSize: canvasSize)
            }
            return viewport.worldToScreen(portWorldPoint(for: target, role: receivingRole), viewportSize: canvasSize)
        } ?? wire.cursorScreenPoint

        let isSnapped = targetNode != nil
        let resolvedHex = styleStore.resolvedAccentHex(for: originNode, theme: activeTheme, branchColorMode: branchColorMode)
        let wireColor = isSnapped
            ? Color(red: 0.14, green: 0.77, blue: 0.45)
            : GraphTheme.swiftUIColor(hex: resolvedHex)

        let points: [CGPoint] = {
            switch flowDirection {
            case .leftToRight, .rightToLeft, .mindMap, .braceMap, .treeChart, .timeline:
                let midX = (startScreen.x + endScreen.x) * 0.5
                if abs(startScreen.y - endScreen.y) < 3 {
                    return [startScreen, endScreen]
                }
                return [
                    startScreen,
                    CGPoint(x: midX, y: startScreen.y),
                    CGPoint(x: midX, y: endScreen.y),
                    endScreen
                ]
            case .topToBottom, .bottomToTop, .fishbone, .matrix:
                let midY = (startScreen.y + endScreen.y) * 0.5
                if abs(startScreen.x - endScreen.x) < 3 {
                    return [startScreen, endScreen]
                }
                return [
                    startScreen,
                    CGPoint(x: startScreen.x, y: midY),
                    CGPoint(x: endScreen.x, y: midY),
                    endScreen
                ]
            }
        }()

        return ZStack {
            Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
                let cgPath: CGPath
                if flowDirection == .mindMap {
                    let goingRight = endScreen.x >= startScreen.x
                    cgPath = DiagramEdgeRouter.smoothBezierPath(
                        from: startScreen,
                        to: endScreen,
                        sourceSide: goingRight ? .right : .left,
                        targetSide: goingRight ? .left : .right
                    )
                } else {
                    cgPath = DiagramEdgeRouter.roundedOrthogonalPath(points: points, cornerRadius: 12)
                }
                let path = Path(cgPath)
                let dash: [CGFloat] = isSnapped ? [] : [7, 5]

                // Soft glow
                context.stroke(
                    path,
                    with: .color(wireColor.opacity(0.28)),
                    style: StrokeStyle(lineWidth: 7.5, lineCap: .round, lineJoin: .round, dash: dash)
                )
                // Main crisp wire
                context.stroke(
                    path,
                    with: .color(wireColor),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: dash)
                )

                // Directional arrowhead at wire end
                if points.count >= 2 {
                    let prev = points[points.count - 2]
                    let tip = points[points.count - 1]
                    let dx = tip.x - prev.x
                    let dy = tip.y - prev.y
                    let dist = hypot(dx, dy)
                    if dist > 6 {
                        let ux = dx / dist
                        let uy = dy / dist
                        let arrowLen: CGFloat = 9.0
                        let arrowHalfW: CGFloat = 4.6
                        let base = CGPoint(x: tip.x - ux * arrowLen, y: tip.y - uy * arrowLen)
                        let left = CGPoint(x: base.x - uy * arrowHalfW, y: base.y + ux * arrowHalfW)
                        let right = CGPoint(x: base.x + uy * arrowHalfW, y: base.y - ux * arrowHalfW)
                        var arrow = Path()
                        arrow.move(to: tip)
                        arrow.addLine(to: left)
                        arrow.addLine(to: right)
                        arrow.closeSubpath()
                        context.fill(arrow, with: .color(wireColor))
                    }
                }
            }

            if let targetNode {
                let labelText = wire.originRole == .output
                    ? "Connect → \(targetNode.displayTitle)"
                    : "Connect \(targetNode.displayTitle) →"
                Text(labelText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(wireColor))
                    .shadow(color: Color.black.opacity(0.22), radius: 6, y: 2)
                    .position(x: endScreen.x, y: max(22, endScreen.y - 26))
            }
        }
        .allowsHitTesting(false)
    }

    private func hitTestExplicitEdge(
        atScreenPoint point: CGPoint,
        routedEdges: [RoutedDiagramEdge],
        viewport: GraphViewportTransform,
        canvasSize: CGSize
    ) -> RoutedDiagramEdge? {
        let tolerance: CGFloat = 11.0
        var bestEdge: RoutedDiagramEdge?
        var bestDist = tolerance

        for routed in routedEdges where routed.edge.kind == .explicitLink {
            let screenPts = routed.waypoints.map { viewport.worldToScreen($0, viewportSize: canvasSize) }
            guard screenPts.count >= 2 else { continue }
            for i in 0..<(screenPts.count - 1) {
                let d = Self.distanceFromPoint(point, toSegmentStart: screenPts[i], end: screenPts[i + 1])
                if d < bestDist {
                    bestDist = d
                    bestEdge = routed
                }
            }
        }
        return bestEdge
    }

    private static func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let vx = b.x - a.x
        let vy = b.y - a.y
        let wx = p.x - a.x
        let wy = p.y - a.y
        let lenSq = vx * vx + vy * vy
        guard lenSq > 0.0001 else { return hypot(wx, wy) }
        let t = max(0, min(1, (wx * vx + wy * vy) / lenSq))
        let projX = a.x + t * vx
        let projY = a.y + t * vy
        return hypot(p.x - projX, p.y - projY)
    }

    private func clearCanvasSelection() {
        selectedEdgeId = nil
        pendingWire = nil
        multiSelectedNodeIds.removeAll()
        controller.clearSelection()
    }

    private func createDiagramNode(title: String?, atWorldPoint spawnWorld: CGPoint?) {
        suppressNextSelectionFocus = true
        let createdId = onCreateNote?(title)
        if let createdId {
            suppressNextSelectionFocusNoteId = createdId
            if !isMiniMode {
                styleStore.addNodes([createdId], toSheet: styleStore.activeSheetId)
            }
            if let spawnWorld {
                controller.registerPendingSpawnPosition(spawnWorld, for: createdId, pinExistingNodes: true)
            }
            clearCanvasSelection()
        } else {
            suppressNextSelectionFocus = false
            suppressNextSelectionFocusNoteId = nil
        }
    }

    private func createDiagramNoteFromDraft() {
        let trimmed = newNodeTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let spawnWorld = pendingNewNodeSpawnWorld
        isNewNodePopoverPresented = false
        newNodeTitleDraft = ""
        pendingNewNodeSpawnWorld = nil
        createDiagramNode(title: trimmed.isEmpty ? nil : trimmed, atWorldPoint: spawnWorld)
    }

    @ViewBuilder
    private func newNodePopoverContent(isPresented: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Note on \"\(activeMapSheet.title)\"")
                .font(.system(size: 13.5, weight: .semibold))
            TextField("Note title…", text: $newNodeTitleDraft)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .focused($isNewNodeTitleFocused)
                .onAppear {
                    DispatchQueue.main.async {
                        isNewNodeTitleFocused = true
                    }
                }
                .onSubmit {
                    createDiagramNoteFromDraft()
                }
            HStack {
                Button("Cancel") {
                    isPresented.wrappedValue = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                Spacer()
                Button("Create & Add Node") {
                    createDiagramNoteFromDraft()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .padding(16)
    }

    private func mapNotePickerPopover(onDismiss: @escaping () -> Void) -> some View {
        let sheet = activeMapSheet
        let accent = GraphTheme.swiftUIColor(hex: sheet.accentHex)
        return XmindMapNotePickerPopover(
            mapTitle: sheet.title,
            allNotes: notes,
            folders: folders,
            existingNodeIds: Set(sheet.nodeIds),
            accentColor: accent,
            onToggleNote: { noteId in
                let currentSheetId = styleStore.activeSheetId
                if styleStore.sheet(for: currentSheetId)?.nodeIds.contains(noteId) == true {
                    styleStore.removeNodes([noteId], fromSheet: currentSheetId)
                } else {
                    if let spawnWorld = pendingExistingNodeSpawnWorld {
                        controller.registerPendingSpawnPosition(spawnWorld, for: noteId, pinExistingNodes: true)
                    }
                    styleStore.addNodes([noteId], toSheet: currentSheetId)
                }
            },
            onAddBatch: { ids in
                styleStore.addNodes(ids, toSheet: styleStore.activeSheetId)
            },
            onCreateNewNoteAndAdd: onCreateNote != nil ? { rawTitle in
                let spawnWorld = pendingExistingNodeSpawnWorld
                createDiagramNode(title: rawTitle, atWorldPoint: spawnWorld)
            } : nil,
            onDismiss: {
                pendingExistingNodeSpawnWorld = nil
                onDismiss()
            }
        )
    }

    @ViewBuilder
    private func canvasContextMenu(palette: DiagramCanvasPalette) -> some View {
        Button {
            let screenPoint = controller.lastRightClickScreenPoint
                ?? CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
            pendingExistingNodeSpawnWorld = controller.viewport.screenToWorld(screenPoint, viewportSize: canvasSize)
            isAddExistingNotePopoverPresented = true
        } label: {
            Label("Add Existing Notes to Map…", systemImage: "doc.badge.plus")
        }

        if onCreateNote != nil {
            Button {
                let screenPoint = controller.lastRightClickScreenPoint
                    ?? CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                let worldPoint = controller.viewport.screenToWorld(screenPoint, viewportSize: canvasSize)
                createDiagramNode(title: nil, atWorldPoint: worldPoint)
            } label: {
                Label("New Note Node Here", systemImage: "plus.rectangle.on.rectangle")
            }

            Button {
                let screenPoint = controller.lastRightClickScreenPoint
                    ?? CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                pendingNewNodeSpawnWorld = controller.viewport.screenToWorld(screenPoint, viewportSize: canvasSize)
                newNodeTitleDraft = ""
                isNewNodePopoverPresented = true
            } label: {
                Label("New Note Node with Title…", systemImage: "square.and.pencil")
            }
        }

        if !controller.graph.isEmpty {
            if onCreateNote != nil {
                Divider()
            }

            Menu {
                ForEach(DiagramFlowDirection.allCases) { dir in
                    Button {
                        setFlowDirection(dir)
                    } label: {
                        if flowDirection == dir {
                            Label(dir.displayName, systemImage: "checkmark")
                        } else {
                            Label(dir.displayName, systemImage: dir.systemImage)
                        }
                    }
                }
            } label: {
                Label("Structure", systemImage: flowDirection.systemImage)
            }

            Menu {
                ForEach(XmindColorTheme.allCases) { themeOption in
                    Button {
                        withAnimation(.easeInOut(duration: 0.24)) {
                            xmindThemeRaw = themeOption.rawValue
                        }
                    } label: {
                        if activeTheme == themeOption {
                            Label(themeOption.displayName, systemImage: "checkmark")
                        } else {
                            Label(themeOption.displayName, systemImage: "paintpalette")
                        }
                    }
                }
            } label: {
                Label("Color Theme", systemImage: "paintpalette")
            }

            Button {
                clearCanvasSelection()
                controller.resetAndReheat(centerNoteId: selectedNoteId, animated: true)
            } label: {
                Label("Auto Layout", systemImage: "wand.and.stars")
            }

            Button {
                controller.fitToViewport(padding: 64, animated: true)
            } label: {
                Label("Fit to View", systemImage: "arrow.up.left.and.arrow.down.right")
            }

            Button {
                controller.resetZoomTo100(animated: true)
            } label: {
                Label("Reset Zoom (100%)", systemImage: "1.magnifyingglass")
            }

            if !controller.collapsedNodeIds.isEmpty {
                Button {
                    controller.expandAllBranches()
                    triggerRebuild(preservePositions: true, fitCamera: false, animate: true)
                } label: {
                    Label("Expand All Branches", systemImage: "arrow.up.left.and.down.right.magnifyingglass")
                }
            }

            Divider()

            Button {
                controller.snapToGrid.toggle()
            } label: {
                Label(
                    "Snap to Grid",
                    systemImage: controller.snapToGrid ? "checkmark" : "grid"
                )
            }

            if selectedEdgeId != nil || controller.focusedNodeId != nil {
                Divider()
                Button {
                    clearCanvasSelection()
                } label: {
                    Label("Clear Selection", systemImage: "xmark.circle")
                }
            }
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

    private func drawStructuralGuide(
        _ guide: DiagramStructuralGuide,
        in context: inout GraphicsContext,
        viewport: GraphViewportTransform,
        canvasSize: CGSize,
        palette: DiagramCanvasPalette
    ) {
        let start = viewport.worldToScreen(guide.startPoint, viewportSize: canvasSize)
        let end = viewport.worldToScreen(guide.endPoint, viewportSize: canvasSize)
        let spineColor = palette.idleEdgeColor.opacity(palette.isDark ? 1.5 : 1.35)
        let strokeWidth = max(2.0, min(4.2, 2.8 * viewport.zoomScale))

        var spine = Path()
        spine.move(to: start)
        spine.addLine(to: end)
        context.stroke(
            spine,
            with: .color(spineColor),
            style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
        )

        // Arrowhead into Fish Head or Timeline end
        let dx = end.x - start.x
        let dy = end.y - start.y
        let len = hypot(dx, dy)
        if len > 16 {
            let ux = dx / len
            let uy = dy / len
            let arrowLen = 10.5 * min(1.25, max(0.7, viewport.zoomScale))
            let arrowHalfW = 5.2 * min(1.25, max(0.7, viewport.zoomScale))
            let base = CGPoint(x: end.x - ux * arrowLen, y: end.y - uy * arrowLen)
            let left = CGPoint(x: base.x - uy * arrowHalfW, y: base.y + ux * arrowHalfW)
            let right = CGPoint(x: base.x + uy * arrowHalfW, y: base.y - ux * arrowHalfW)
            var arrow = Path()
            arrow.move(to: end)
            arrow.addLine(to: left)
            arrow.addLine(to: right)
            arrow.closeSubpath()
            context.fill(arrow, with: .color(spineColor))
        }

        // Milestone / rib junction nodes along the spine/rail (color-matched to each emanating rib!)
        let dotR = max(3.2, min(5.5, 4.2 * viewport.zoomScale))
        for ptWorld in guide.anchorPoints {
            let pt = viewport.worldToScreen(ptWorld, viewportSize: canvasSize)
            let rect = CGRect(x: pt.x - dotR, y: pt.y - dotR, width: dotR * 2, height: dotR * 2)
            let ringColor: Color = {
                if let edge = controller.routedEdges.first(where: { hypot($0.sourcePort.x - ptWorld.x, $0.sourcePort.y - ptWorld.y) < 6.0 }),
                   let dst = controller.graph.node(for: edge.edge.targetId) {
                    let hex = styleStore.resolvedAccentHex(for: dst, theme: activeTheme, branchColorMode: branchColorMode)
                    return GraphTheme.swiftUIColor(hex: hex)
                }
                return Color.accentColor.opacity(0.85)
            }()
            context.fill(Path(ellipseIn: rect), with: .color(palette.cardFill))
            context.stroke(Path(ellipseIn: rect), with: .color(ringColor), lineWidth: 1.8)
        }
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

        let isOrganicMindMapBranch = !isMiniMode
            && flowDirection == .mindMap
            && !routed.isBackEdge
            && !routed.isDashed

        var srcScreen = viewport.worldToScreen(routed.sourcePort, viewportSize: canvasSize)
        var dstScreen = viewport.worldToScreen(routed.targetPort, viewportSize: canvasSize)
        // In authentic Xmind Topic mode, underlined topics rest on a branch-colored bottom line:
        // align horizontal branch attachment cleanly to each topic's exact dynamic underline baseline!
        if isOrganicMindMapBranch && nodeVisualStyle == .topic {
            let fallback = controller.activeCardMetrics.cardSize
            if let sourceNode {
                let srcShape = styleStore.shapeByNodeId[sourceNode.id] ?? (sourceNode.layerIndex >= 2 ? .underline : .roundedRect)
                if srcShape == .underline && (routed.sourceSide == .left || routed.sourceSide == .right) {
                    let h = sourceNode.resolvedSize(fallback: fallback).height
                    srcScreen.y += (h * 0.5 - 1.5) * viewport.zoomScale
                }
            }
            if let targetNode {
                let dstShape = styleStore.shapeByNodeId[targetNode.id] ?? (targetNode.layerIndex >= 2 ? .underline : .roundedRect)
                if dstShape == .underline && (routed.targetSide == .left || routed.targetSide == .right) {
                    let h = targetNode.resolvedSize(fallback: fallback).height
                    dstScreen.y += (h * 0.5 - 1.5) * viewport.zoomScale
                }
            }
        }
        let cornerRadius = max(4.0, min(14.0, 10.0 * viewport.zoomScale))

        // Resolve branch accent color from active Xmind theme / custom node color
        let activeAccent: Color = {
            if routed.edge.kind == .sharedTag {
                return GraphTheme.swiftUIColor(hex: "#AF52DE")
            }
            if routed.isBackEdge {
                return GraphTheme.swiftUIColor(hex: "#8B5CF6")
            }
            if let targetNode {
                let hex = styleStore.resolvedAccentHex(for: targetNode, theme: activeTheme, branchColorMode: branchColorMode)
                return GraphTheme.swiftUIColor(hex: hex)
            }
            if let sourceNode {
                let hex = styleStore.resolvedAccentHex(for: sourceNode, theme: activeTheme, branchColorMode: branchColorMode)
                return GraphTheme.swiftUIColor(hex: hex)
            }
            return Color.accentColor
        }()

        let isVibrantColored = !isMiniMode && branchColorMode != .monochrome
        let strokeColor: Color
        if isHighlighted {
            strokeColor = activeAccent.opacity(0.98)
        } else if isDimmed {
            strokeColor = (isVibrantColored ? activeAccent : palette.idleEdgeColor).opacity(0.20)
        } else if isVibrantColored {
            strokeColor = activeAccent.opacity(palette.isDark ? 0.86 : 0.82)
        } else {
            strokeColor = palette.idleEdgeColor
        }

        let isRootBranch = (sourceNode?.layerIndex == 0)
        let depthBoost: CGFloat = isRootBranch ? 1.35 : 1.0
        let weightScale: CGFloat = isMiniMode ? 1.0 : activeBranchWeight.scaleFactor
        let baseLineWidth: CGFloat = isMiniMode ? 1.15 : max(1.4, min(3.4, 1.85 * viewport.zoomScale)) * depthBoost * weightScale
        let lineWidth: CGFloat = isHighlighted ? baseLineWidth * 1.35 : baseLineWidth
        let dashPattern: [CGFloat] = routed.isDashed
            ? [max(4, 6 * viewport.zoomScale), max(3, 4.5 * viewport.zoomScale)]
            : []

        // Determine effective curve style (respecting user Line Style override & Hand-Drawn Sketch Mode)
        let useHandDrawn = !isMiniMode && handDrawnStyle && !routed.isBackEdge && routed.curveStyle != .orthogonal
        let useTaperedPolygon: Bool = !isMiniMode
            && !useHandDrawn
            && !routed.isDashed
            && !routed.isBackEdge
            && (activeLineStyle == .tapered || (activeLineStyle == .automatic && routed.curveStyle == .smoothBezier && isRootBranch))

        let cgPath: CGPath
        if useHandDrawn {
            cgPath = XmindSketchEngine.sketchyBranchPath(
                from: srcScreen,
                to: dstScreen,
                sourceSide: routed.sourceSide,
                targetSide: routed.targetSide,
                seed: routed.id.hashValue,
                roughness: 2.0 * min(1.3, max(0.6, viewport.zoomScale))
            )
        } else if activeLineStyle == .straight && !routed.isBackEdge {
            let p = CGMutablePath()
            p.move(to: srcScreen)
            p.addLine(to: dstScreen)
            cgPath = p
        } else if activeLineStyle == .curved && !routed.isBackEdge {
            cgPath = DiagramEdgeRouter.smoothBezierPath(
                from: srcScreen,
                to: dstScreen,
                sourceSide: routed.sourceSide,
                targetSide: routed.targetSide
            )
        } else if activeLineStyle == .orthogonal && !routed.isBackEdge {
            cgPath = DiagramEdgeRouter.roundedOrthogonalPath(points: screenPoints, cornerRadius: cornerRadius)
        } else {
            switch routed.curveStyle {
            case .smoothBezier:
                cgPath = DiagramEdgeRouter.smoothBezierPath(
                    from: srcScreen,
                    to: dstScreen,
                    sourceSide: routed.sourceSide,
                    targetSide: routed.targetSide
                )
            case .curlyBrace:
                cgPath = DiagramEdgeRouter.curlyBracePath(from: srcScreen, to: dstScreen)
            case .polyline:
                cgPath = DiagramEdgeRouter.roundedOrthogonalPath(points: screenPoints, cornerRadius: 0)
            case .orthogonal:
                cgPath = DiagramEdgeRouter.roundedOrthogonalPath(points: screenPoints, cornerRadius: cornerRadius)
            }
        }
        let swiftUIPath = Path(cgPath)

        // Luminous soft glow under highlighted active connectors
        if isHighlighted && !isMiniMode {
            context.stroke(
                swiftUIPath,
                with: .color(activeAccent.opacity(palette.isDark ? 0.34 : 0.24)),
                style: StrokeStyle(lineWidth: lineWidth + 5.5, lineCap: .round, lineJoin: .round, dash: dashPattern)
            )
        }

        if useTaperedPolygon {
            let startW = max(3.8, min(9.8, (isRootBranch ? 7.2 : 4.6) * weightScale * viewport.zoomScale))
            let endW = max(1.6, min(3.8, 2.2 * weightScale * viewport.zoomScale))
            let taperedCG = DiagramEdgeRouter.taperedBezierPolygonPath(
                from: srcScreen,
                to: dstScreen,
                sourceSide: routed.sourceSide,
                targetSide: routed.targetSide,
                startWidth: isHighlighted ? startW * 1.18 : startW,
                endWidth: isHighlighted ? endW * 1.18 : endW
            )
            context.fill(Path(taperedCG), with: .color(strokeColor))
        } else {
            context.stroke(
                swiftUIPath,
                with: .color(strokeColor),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dashPattern)
            )
            if useHandDrawn {
                let secondPass = Path(XmindSketchEngine.sketchyBranchPath(
                    from: srcScreen,
                    to: dstScreen,
                    sourceSide: routed.sourceSide,
                    targetSide: routed.targetSide,
                    seed: routed.id.hashValue ^ 0x4D4D,
                    roughness: 1.4 * min(1.3, max(0.6, viewport.zoomScale))
                ))
                context.stroke(
                    secondPass,
                    with: .color(strokeColor.opacity(0.36)),
                    style: StrokeStyle(lineWidth: max(0.8, lineWidth * 0.52), lineCap: .round, lineJoin: .round, dash: dashPattern)
                )
            }
        }

        // Directional arrowhead for flowchart / org / tree / fishbone / timeline / back-edges
        // (Omitted on organic Mind Map branches so tapered Xmind curves flow seamlessly into topics!)
        let shouldDrawArrowhead = routed.edge.isDirected
            && !isDimmed
            && screenPoints.count >= 2
            && viewport.zoomScale >= 0.38
            && (!isOrganicMindMapBranch || isHighlighted)
        if shouldDrawArrowhead {
            let pPrev = screenPoints[screenPoints.count - 2]
            let pTip = screenPoints[screenPoints.count - 1]
            let dx = pTip.x - pPrev.x
            let dy = pTip.y - pPrev.y
            let dist = hypot(dx, dy)
            if dist > 6.0 {
                let ux = dx / dist
                let uy = dy / dist
                let portInset: CGFloat = isMiniMode ? 2.5 : (isOrganicMindMapBranch ? 1.5 : 4.2 * min(1.2, viewport.zoomScale))
                let tip = CGPoint(x: pTip.x - ux * portInset, y: pTip.y - uy * portInset)
                let arrowLen: CGFloat = (isHighlighted ? 7.5 : 6.2) * min(1.25, max(0.7, viewport.zoomScale))
                let arrowHalfW: CGFloat = (isHighlighted ? 3.8 : 3.0) * min(1.25, max(0.7, viewport.zoomScale))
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

        // Subtle boundary junction dots ONLY in structured Card/Diagram mode (never cluttering Xmind Topic silhouettes!)
        if !isMiniMode && nodeVisualStyle == .card && !isOrganicMindMapBranch && viewport.zoomScale >= 0.48 {
            let portR: CGFloat = (isHighlighted ? 4.0 : 2.6) * min(1.2, max(0.7, viewport.zoomScale))
            for portPt in [srcScreen, dstScreen] {
                let rect = CGRect(x: portPt.x - portR, y: portPt.y - portR, width: portR * 2, height: portR * 2)
                if isHighlighted {
                    let halo = rect.insetBy(dx: -2.4, dy: -2.4)
                    context.fill(Path(ellipseIn: halo), with: .color(activeAccent.opacity(0.28)))
                    context.fill(Path(ellipseIn: rect), with: .color(activeAccent))
                    context.stroke(Path(ellipseIn: rect), with: .color(palette.cardFill), lineWidth: 1.1)
                } else if !isDimmed {
                    context.fill(Path(ellipseIn: rect), with: .color(palette.cardFill))
                    context.stroke(Path(ellipseIn: rect), with: .color(palette.idleEdgeColor.opacity(1.2)), lineWidth: 1.0)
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

    // MARK: - Xmind Structural Annotations Drawing & Interactive Overlays (Boundaries, Summaries & Relationships)

    private func drawBoundary(
        _ resolved: ResolvedXmindBoundary,
        in context: inout GraphicsContext,
        viewport: GraphViewportTransform,
        canvasSize: CGSize,
        palette: DiagramCanvasPalette
    ) {
        let tl = viewport.worldToScreen(CGPoint(x: resolved.rect.minX, y: resolved.rect.minY), viewportSize: canvasSize)
        let br = viewport.worldToScreen(CGPoint(x: resolved.rect.maxX, y: resolved.rect.maxY), viewportSize: canvasSize)
        let screenRect = CGRect(x: tl.x, y: tl.y, width: max(8, br.x - tl.x), height: max(8, br.y - tl.y))
        let radius = max(6, min(18, 14 * viewport.zoomScale))
        let path = Path(roundedRect: screenRect, cornerRadius: radius)
        let accent = GraphTheme.swiftUIColor(hex: resolved.boundary.colorHex)

        context.fill(path, with: .color(accent.opacity(palette.isDark ? 0.13 : 0.075)))
        let dash: [CGFloat] = resolved.boundary.isDashed
            ? [max(4, 6 * viewport.zoomScale), max(3, 4 * viewport.zoomScale)]
            : []
        context.stroke(
            path,
            with: .color(accent.opacity(palette.isDark ? 0.72 : 0.65)),
            style: StrokeStyle(lineWidth: max(1.1, min(2.4, 1.6 * viewport.zoomScale)), lineCap: .round, dash: dash)
        )
    }

    private func drawSummaryBrace(
        _ resolved: ResolvedXmindSummary,
        in context: inout GraphicsContext,
        viewport: GraphViewportTransform,
        canvasSize: CGSize
    ) {
        let st = viewport.worldToScreen(resolved.braceStart, viewportSize: canvasSize)
        let tp = viewport.worldToScreen(resolved.braceTip, viewportSize: canvasSize)
        let en = viewport.worldToScreen(resolved.braceEnd, viewportSize: canvasSize)
        let brace = XmindAnnotationsEngine.summaryBracePath(start: st, tip: tp, end: en)
        let accent = GraphTheme.swiftUIColor(hex: resolved.summary.colorHex)

        context.stroke(
            Path(brace),
            with: .color(accent.opacity(0.90)),
            style: StrokeStyle(lineWidth: max(1.5, min(3.0, 2.2 * viewport.zoomScale)), lineCap: .round, lineJoin: .round)
        )
    }

    private func drawRelationshipCurve(
        _ resolved: ResolvedXmindRelationship,
        in context: inout GraphicsContext,
        viewport: GraphViewportTransform,
        canvasSize: CGSize
    ) {
        let sp = viewport.worldToScreen(resolved.startPoint, viewportSize: canvasSize)
        let cp = viewport.worldToScreen(resolved.controlPoint, viewportSize: canvasSize)
        let ep = viewport.worldToScreen(resolved.endPoint, viewportSize: canvasSize)
        let accent = GraphTheme.swiftUIColor(hex: resolved.relationship.colorHex)

        var curve = Path()
        curve.move(to: sp)
        curve.addQuadCurve(to: ep, control: cp)

        let dash: [CGFloat] = [max(4, 6.5 * viewport.zoomScale), max(3, 4.5 * viewport.zoomScale)]
        context.stroke(
            curve,
            with: .color(accent.opacity(0.92)),
            style: StrokeStyle(lineWidth: max(1.4, min(2.8, 2.0 * viewport.zoomScale)), lineCap: .round, dash: dash)
        )

        let dx = ep.x - cp.x
        let dy = ep.y - cp.y
        let dist = hypot(dx, dy)
        if dist > 4 {
            let ux = dx / dist
            let uy = dy / dist
            let len = 9.0 * min(1.2, max(0.7, viewport.zoomScale))
            let hw = 4.6 * min(1.2, max(0.7, viewport.zoomScale))
            let base = CGPoint(x: ep.x - ux * len, y: ep.y - uy * len)
            var arrow = Path()
            arrow.move(to: ep)
            arrow.addLine(to: CGPoint(x: base.x - uy * hw, y: base.y + ux * hw))
            arrow.addLine(to: CGPoint(x: base.x + uy * hw, y: base.y - ux * hw))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(accent))
        }
    }

    @ViewBuilder
    private func boundaryBadgeOverlay(resolved: ResolvedXmindBoundary, palette: DiagramCanvasPalette) -> some View {
        let accent = GraphTheme.swiftUIColor(hex: resolved.boundary.colorHex)
        let isEditing = (editingAnnotation == .boundary(resolved.id))
        Group {
            if isEditing {
                TextField("Boundary…", text: $editingAnnotationDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 116)
                    .focused($isAnnotationDraftFocused)
                    .onSubmit { commitAnnotationEditIfNeeded() }
            } else {
                Text(resolved.boundary.title.isEmpty ? "Group" : resolved.boundary.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(accent))
                    .shadow(color: Color.black.opacity(0.14), radius: 3, y: 1)
                    .onTapGesture {
                        beginEditingAnnotation(.boundary(resolved.id), currentText: resolved.boundary.title)
                    }
            }
        }
        .contextMenu {
            Button("Rename Boundary") {
                beginEditingAnnotation(.boundary(resolved.id), currentText: resolved.boundary.title)
            }
            Button(resolved.boundary.isDashed ? "Solid Border" : "Dashed Border") {
                styleStore.updateBoundary(id: resolved.id, isDashed: !resolved.boundary.isDashed)
            }
            Divider()
            Button(role: .destructive) {
                styleStore.removeBoundary(id: resolved.id)
            } label: {
                Label("Remove Boundary", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func summaryPillOverlay(resolved: ResolvedXmindSummary, palette: DiagramCanvasPalette) -> some View {
        let accent = GraphTheme.swiftUIColor(hex: resolved.summary.colorHex)
        let isEditing = (editingAnnotation == .summary(resolved.id))
        Group {
            if isEditing {
                TextField("Summary…", text: $editingAnnotationDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 132)
                    .focused($isAnnotationDraftFocused)
                    .onSubmit { commitAnnotationEditIfNeeded() }
            } else {
                Text(resolved.summary.title.isEmpty ? "Summary" : resolved.summary.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accent.opacity(palette.isDark ? 0.22 : 0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(accent.opacity(0.80), lineWidth: 1.25)
                    )
                    .onTapGesture {
                        beginEditingAnnotation(.summary(resolved.id), currentText: resolved.summary.title)
                    }
            }
        }
        .contextMenu {
            Button("Rename Summary") {
                beginEditingAnnotation(.summary(resolved.id), currentText: resolved.summary.title)
            }
            Divider()
            Button(role: .destructive) {
                styleStore.removeSummary(id: resolved.id)
            } label: {
                Label("Remove Summary", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func relationshipLabelOverlay(
        resolved: ResolvedXmindRelationship,
        viewport: GraphViewportTransform,
        palette: DiagramCanvasPalette
    ) -> some View {
        let accent = GraphTheme.swiftUIColor(hex: resolved.relationship.colorHex)
        let isEditing = (editingAnnotation == .relationship(resolved.id))
        let isBending = (draggingRelationshipId == resolved.id)
        Group {
            if isEditing {
                TextField("Relationship…", text: $editingAnnotationDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 124)
                    .focused($isAnnotationDraftFocused)
                    .onSubmit { commitAnnotationEditIfNeeded() }
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(accent.opacity(0.65))
                    Text(resolved.relationship.label.isEmpty ? "Related" : resolved.relationship.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(palette.cardFill))
                .overlay(Capsule().strokeBorder(accent.opacity(isBending ? 1.0 : 0.85), lineWidth: isBending ? 1.8 : 1.15))
                .shadow(color: Color.black.opacity(palette.isDark ? 0.30 : 0.08), radius: isBending ? 7 : 4, y: 1)
                .help("Click to rename · Drag to sculpt Relationship curve")
                .onTapGesture {
                    beginEditingAnnotation(.relationship(resolved.id), currentText: resolved.relationship.label)
                }
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named("diagramCanvasSpace"))
                        .onChanged { value in
                            let isFirst = (draggingRelationshipId != resolved.id)
                            if isFirst {
                                draggingRelationshipId = resolved.id
                                draggingRelationshipStartBend = resolved.relationship.bendOffset
                            }
                            let safeZoom = max(GraphViewportTransform.minZoom, viewport.zoomScale)
                            // Quadratic Bézier midpoint shifts by 0.5 * controlPointDelta, so scale by 2.0 for 1:1 cursor tracking!
                            let nextBend = CGSize(
                                width: draggingRelationshipStartBend.width + (value.translation.width / safeZoom) * 2.0,
                                height: draggingRelationshipStartBend.height + (value.translation.height / safeZoom) * 2.0
                            )
                            styleStore.setRelationshipBendLive(id: resolved.id, bendOffset: nextBend, recordUndo: isFirst, persist: false)
                        }
                        .onEnded { value in
                            let safeZoom = max(GraphViewportTransform.minZoom, viewport.zoomScale)
                            let finalBend = CGSize(
                                width: draggingRelationshipStartBend.width + (value.translation.width / safeZoom) * 2.0,
                                height: draggingRelationshipStartBend.height + (value.translation.height / safeZoom) * 2.0
                            )
                            styleStore.setRelationshipBendLive(id: resolved.id, bendOffset: finalBend, recordUndo: false, persist: true)
                            draggingRelationshipId = nil
                        }
                )
            }
        }
        .contextMenu {
            Button("Edit Label") {
                beginEditingAnnotation(.relationship(resolved.id), currentText: resolved.relationship.label)
            }
            if resolved.relationship.bendOffset != .zero {
                Button("Reset Curve Bend") {
                    styleStore.updateRelationship(id: resolved.id, bendOffset: .zero)
                }
            }
            Divider()
            Button(role: .destructive) {
                styleStore.removeRelationship(id: resolved.id)
            } label: {
                Label("Delete Relationship", systemImage: "trash")
            }
        }
    }

    private func drawCalloutBubble(
        _ resolved: ResolvedXmindCallout,
        in context: inout GraphicsContext,
        viewport: GraphViewportTransform,
        canvasSize: CGSize
    ) {
        let topLeft = viewport.worldToScreen(resolved.bubbleRect.origin, viewportSize: canvasSize)
        let scaledRect = CGRect(
            x: topLeft.x,
            y: topLeft.y,
            width: resolved.bubbleRect.width * viewport.zoomScale,
            height: resolved.bubbleRect.height * viewport.zoomScale
        )
        let anchor = viewport.worldToScreen(resolved.anchorPoint, viewportSize: canvasSize)
        let path = Path(XmindAnnotationsEngine.calloutBubblePath(bubbleRect: scaledRect, anchorPoint: anchor))
        let color = GraphTheme.swiftUIColor(hex: resolved.callout.colorHex)
        context.fill(path, with: .color(color))
    }

    @ViewBuilder
    private func calloutTextOverlay(resolved: ResolvedXmindCallout) -> some View {
        let isEditing = (editingAnnotation == .callout(resolved.id))
        Group {
            if isEditing {
                TextField("Callout…", text: $editingAnnotationDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: max(110, resolved.bubbleRect.width))
                    .focused($isAnnotationDraftFocused)
                    .onSubmit { commitAnnotationEditIfNeeded() }
            } else {
                Text(resolved.callout.text.isEmpty ? "Callout" : resolved.callout.text)
                    .font(.system(size: 11, weight: .semibold, design: activeFontFamily.swiftUIDesign))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(width: max(60, resolved.bubbleRect.width - 14), height: resolved.bubbleRect.height)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        beginEditingAnnotation(.callout(resolved.id), currentText: resolved.callout.text)
                    }
            }
        }
        .contextMenu {
            Button("Edit Callout") {
                beginEditingAnnotation(.callout(resolved.id), currentText: resolved.callout.text)
            }
            Divider()
            Button(role: .destructive) {
                styleStore.removeCallout(id: resolved.id)
            } label: {
                Label("Remove Callout", systemImage: "trash")
            }
        }
    }

    private func beginEditingAnnotation(_ kind: EditingAnnotationKind, currentText: String) {
        editingAnnotation = kind
        editingAnnotationDraft = currentText
        DispatchQueue.main.async {
            isAnnotationDraftFocused = true
        }
    }

    private func commitAnnotationEditIfNeeded() {
        guard let kind = editingAnnotation else { return }
        let trimmed = editingAnnotationDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingAnnotation = nil
        editingAnnotationDraft = ""
        switch kind {
        case .boundary(let id):
            styleStore.updateBoundary(id: id, title: trimmed.isEmpty ? "Group" : trimmed)
        case .summary(let id):
            styleStore.updateSummary(id: id, title: trimmed.isEmpty ? "Summary" : trimmed)
        case .relationship(let id):
            styleStore.updateRelationship(id: id, label: trimmed.isEmpty ? "Related" : trimmed)
        case .callout(let id):
            styleStore.updateCallout(id: id, text: trimmed.isEmpty ? "Key note" : trimmed)
        }
    }

    private func startRelationshipMode(from originId: UUID) {
        commitInlineRenameIfNeeded()
        commitAnnotationEditIfNeeded()
        selectedEdgeId = nil
        pendingWire = nil
        relationshipOriginNodeId = originId
        controller.focusedNodeId = originId
    }

    private func reorderSiblingBranch(_ nodeId: UUID, delta: Int) {
        let siblings = controller.orderedSiblingIds(for: nodeId, customOrder: styleStore.siblingOrderByNodeId)
        if styleStore.reorderSibling(nodeId, among: siblings, delta: delta) {
            controller.unpinAllNodesForCleanReflow()
            triggerRebuild(preservePositions: false, fitCamera: false, animate: true)
        }
    }

    private func exportCurrentMindMap(format: XmindExportFormat) {
        #if canImport(AppKit)
        let fallback = controller.activeCardMetrics.cardSize
        let snapshot = XmindExportSnapshot(
            graph: controller.graph,
            routedEdges: controller.routedEdges,
            structuralGuide: controller.structuralGuide,
            direction: flowDirection,
            theme: activeTheme,
            nodeVisualStyle: nodeVisualStyle,
            branchColorMode: branchColorMode,
            lineStyle: activeLineStyle,
            fallbackCardSize: fallback,
            customColorByNodeId: styleStore.customColorByNodeId,
            markerByNodeId: styleStore.markerByNodeId,
            shapeByNodeId: styleStore.shapeByNodeId,
            stickerByNodeId: styleStore.stickerByNodeId,
            hyperlinkByNodeId: styleStore.hyperlinkByNodeId,
            imagePathByNodeId: styleStore.imagePathByNodeId,
            boundaries: XmindAnnotationsEngine.resolveBoundaries(styleStore.boundaries(forSheet: styleStore.activeSheetId), in: controller.graph, fallbackCardSize: fallback),
            summaries: XmindAnnotationsEngine.resolveSummaries(styleStore.summaries(forSheet: styleStore.activeSheetId), in: controller.graph, fallbackCardSize: fallback),
            relationships: XmindAnnotationsEngine.resolveRelationships(styleStore.relationships(forSheet: styleStore.activeSheetId), in: controller.graph, fallbackCardSize: fallback),
            callouts: XmindAnnotationsEngine.resolveCallouts(styleStore.callouts(forSheet: styleStore.activeSheetId), in: controller.graph, fallbackCardSize: fallback),
            numbersByNodeId: currentNumbersByNodeId,
            labelsByNodeId: styleStore.labelsByNodeId,
            equationByNodeId: styleStore.equationByNodeId,
            fontFamily: activeFontFamily,
            branchWeight: activeBranchWeight,
            handDrawnStyle: handDrawnStyle,
            showDotGrid: showDotGrid,
            transparentBackground: format == .png ? exportTransparentPNG : false
        )
        let rootTitle = activeMapSheet.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (controller.graph.nodes.first(where: { $0.layerIndex == 0 })?.displayTitle ?? "Aexus Mind Map")
            : activeMapSheet.title
        XmindCanvasExporter.presentSavePanel(
            format: format,
            snapshot: snapshot,
            scale: CGFloat(exportScale),
            defaultName: rootTitle
        )
        #endif
    }

    private func collectImportedStructure(
        from rootTopic: XmindImportedTopic,
        idMap: [String: UUID]
    ) -> (nodeIds: [UUID], edges: [XmindMapEdge]) {
        var collectedNodes: [UUID] = []
        var collectedEdges: [XmindMapEdge] = []
        func walk(_ topic: XmindImportedTopic, parentId: UUID?) {
            guard let uid = idMap[topic.sourceId] else { return }
            collectedNodes.append(uid)
            if let parentId {
                collectedEdges.append(XmindMapEdge(sourceId: parentId, targetId: uid))
            }
            for child in topic.children {
                walk(child, parentId: uid)
            }
        }
        walk(rootTopic, parentId: nil)
        return (collectedNodes, collectedEdges)
    }

    private func presentWorkbookImport() {
        #if canImport(AppKit)
        guard let onImportWorkbook else { return }
        XmindCanvasExporter.presentImportPanel { workbook in
            let idMap = onImportWorkbook(workbook)
            let structure = collectImportedStructure(from: workbook.rootTopic, idMap: idMap)
            let targetSheet: XmindCanvasSheet
            if styleStore.activeSheet.nodeIds.isEmpty {
                let current = styleStore.activeSheet
                styleStore.populateSheet(
                    id: current.id,
                    title: workbook.sheetTitle.isEmpty ? current.title : workbook.sheetTitle,
                    nodeIds: structure.nodeIds,
                    edges: structure.edges
                )
                targetSheet = styleStore.sheet(for: current.id) ?? current
            } else {
                targetSheet = styleStore.addSheet(
                    title: workbook.sheetTitle.isEmpty ? nil : workbook.sheetTitle,
                    flowDirectionRaw: flowDirectionRaw,
                    themeRaw: xmindThemeRaw,
                    handDrawnStyle: handDrawnStyle,
                    nodeIds: structure.nodeIds,
                    edges: structure.edges
                )
            }
            @MainActor func applyImportedMetadata(_ topic: XmindImportedTopic) {
                if let createdId = idMap[topic.sourceId] {
                    if let marker = topic.marker {
                        styleStore.setMarker(marker, for: createdId)
                    }
                    if !topic.labels.isEmpty {
                        styleStore.setLabels(topic.labels, for: createdId)
                    }
                    if let callout = topic.calloutText, !callout.isEmpty {
                        styleStore.toggleCallout(for: createdId, defaultText: callout, colorHex: activeTheme.branchColorHex(at: 1), sheetId: targetSheet.id)
                    }
                    if let bTitle = topic.boundaryTitle, !bTitle.isEmpty {
                        styleStore.toggleBoundary(for: createdId, defaultTitle: bTitle, colorHex: activeTheme.branchColorHex(at: 0), sheetId: targetSheet.id)
                    }
                    if let sTitle = topic.summaryTitle, !sTitle.isEmpty {
                        styleStore.toggleSummary(for: createdId, defaultTitle: sTitle, colorHex: activeTheme.branchColorHex(at: 3), sheetId: targetSheet.id)
                    }
                }
                for child in topic.children {
                    applyImportedMetadata(child)
                }
            }
            applyImportedMetadata(workbook.rootTopic)
            for rel in workbook.relationships {
                if let src = idMap[rel.sourceTopicId], let dst = idMap[rel.targetTopicId] {
                    _ = styleStore.addRelationship(from: src, to: dst, label: rel.title, colorHex: activeTheme.branchColorHex(at: 1), sheetId: targetSheet.id)
                }
            }
            applyCanvasSheet(targetSheet)
        }
        #endif
    }

    // MARK: - Xmind SVIP Multi-Sheet, Templates & Command Palette Handlers

    private func bootstrapActiveMapIfNeeded() {
        guard !isMiniMode else { return }
        if styleStore.activeSheet.needsLegacyBootstrap {
            let activeIds = notes.filter { !$0.isDeleted }.map(\.id)
            _ = styleStore.bootstrapLegacySheetIfNeeded(
                sheetId: styleStore.activeSheetId,
                noteIds: activeIds,
                links: links
            )
        }
    }

    private func persistActiveMapPositions() {
        guard !isMiniMode else { return }
        var fixed: [UUID: CGPoint] = [:]
        for node in controller.graph.nodes where node.isFixed {
            fixed[node.id] = node.position
        }
        styleStore.saveNodePositions(fixed, forSheet: styleStore.activeSheetId)
    }

    private func syncActiveSheetSettings(_ sheet: XmindCanvasSheet, animate: Bool) {
        isApplyingSheetState = true
        if previewingNodeId != nil {
            onDismissNotePreview?()
            previewingNodeId = nil
        }
        controller.clearSelection()
        multiSelectedNodeIds.removeAll()
        selectedEdgeId = nil
        pendingWire = nil
        pendingReparentPlan = nil
        renamingNodeId = nil
        editingAnnotation = nil
        relationshipOriginNodeId = nil
        controller.collapsedNodeIds = Set(sheet.collapsedNodeIds)
        let apply = {
            flowDirectionRaw = sheet.flowDirectionRaw
            xmindThemeRaw = sheet.themeRaw
            folderFilterId = sheet.folderFilterId
            drillDownRootId = sheet.drillDownRootId
            handDrawnStyle = sheet.handDrawnStyle
        }
        if animate {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                apply()
            }
        } else {
            apply()
        }
        DispatchQueue.main.async {
            isApplyingSheetState = false
        }
    }

    private func applyCanvasSheet(_ sheet: XmindCanvasSheet) {
        styleStore.selectSheet(id: sheet.id)
        syncActiveSheetSettings(sheet, animate: true)
    }

    private func applySVIPTemplate(_ template: XmindSVIPTemplate) {
        let workbook = template.buildWorkbook()
        var idMap: [String: UUID] = [:]

        if let onImportWorkbook {
            idMap = onImportWorkbook(workbook)
        } else if let onCreateNote {
            func instantiate(_ topic: XmindImportedTopic, parentId: UUID?) {
                suppressNextSelectionFocus = true
                if let created = onCreateNote(topic.title) {
                    suppressNextSelectionFocusNoteId = created
                    idMap[topic.sourceId] = created
                    for child in topic.children {
                        instantiate(child, parentId: created)
                    }
                }
            }
            instantiate(workbook.rootTopic, parentId: nil)
        }

        let structure = collectImportedStructure(from: workbook.rootTopic, idMap: idMap)
        guard !structure.nodeIds.isEmpty else { return }

        let targetSheet: XmindCanvasSheet
        if styleStore.activeSheet.nodeIds.isEmpty {
            let current = styleStore.activeSheet
            styleStore.populateSheet(
                id: current.id,
                title: template.title,
                flowDirectionRaw: template.recommendedDirection.rawValue,
                themeRaw: template.recommendedTheme.rawValue,
                handDrawnStyle: template.recommendedTheme == .paperSketch,
                nodeIds: structure.nodeIds,
                edges: structure.edges
            )
            targetSheet = styleStore.sheet(for: current.id) ?? current
        } else {
            targetSheet = styleStore.addSheet(
                title: template.title,
                flowDirectionRaw: template.recommendedDirection.rawValue,
                themeRaw: template.recommendedTheme.rawValue,
                folderFilterId: nil,
                drillDownRootId: nil,
                handDrawnStyle: template.recommendedTheme == .paperSketch,
                nodeIds: structure.nodeIds,
                edges: structure.edges
            )
        }

        func applyMetadata(_ topic: XmindImportedTopic) {
            if let createdId = idMap[topic.sourceId] {
                if let marker = topic.marker {
                    styleStore.setMarker(marker, for: createdId)
                }
                if !topic.labels.isEmpty {
                    styleStore.setLabels(topic.labels, for: createdId)
                }
                if let callout = topic.calloutText, !callout.isEmpty {
                    styleStore.toggleCallout(for: createdId, defaultText: callout, colorHex: template.recommendedTheme.branchColorHex(at: 1), sheetId: targetSheet.id)
                }
                if let bTitle = topic.boundaryTitle, !bTitle.isEmpty {
                    styleStore.toggleBoundary(for: createdId, defaultTitle: bTitle, colorHex: template.recommendedTheme.branchColorHex(at: 0), sheetId: targetSheet.id)
                }
                if let sTitle = topic.summaryTitle, !sTitle.isEmpty {
                    styleStore.toggleSummary(for: createdId, defaultTitle: sTitle, colorHex: template.recommendedTheme.branchColorHex(at: 3), sheetId: targetSheet.id)
                }
            }
            for child in topic.children {
                applyMetadata(child)
            }
        }
        applyMetadata(workbook.rootTopic)
        if let rootCreatedId = idMap[workbook.rootTopic.sourceId] {
            styleStore.setSticker(template.sticker, for: rootCreatedId)
            for rel in workbook.relationships {
                if let src = idMap[rel.sourceTopicId], let dst = idMap[rel.targetTopicId] {
                    _ = styleStore.addRelationship(from: src, to: dst, label: rel.title, colorHex: template.recommendedTheme.branchColorHex(at: 1), sheetId: targetSheet.id)
                }
            }
        }
        applyCanvasSheet(targetSheet)
    }

    private func buildPaletteCommands() -> [XmindPaletteCommand] {
        var cmds: [XmindPaletteCommand] = [
            XmindPaletteCommand(id: "svip.templates", title: "Open Executive Template Gallery (8 Templates)", category: "SVIP Studio", systemImage: "rectangle.3.group.fill", shortcutHint: "") {
                withAnimation(.easeInOut(duration: 0.18)) { isTemplateGalleryPresented = true }
            },
            XmindPaletteCommand(id: "svip.insights", title: "Open Mind Map Health & Insights Dashboard", category: "SVIP Analytics", systemImage: "chart.xyaxis.line", shortcutHint: "") {
                withAnimation(.easeInOut(duration: 0.18)) { isInsightsPresented = true }
            },
            XmindPaletteCommand(id: "svip.snapshot", title: "Save Version Snapshot (Time-Machine)", category: "SVIP History", systemImage: "clock.arrow.circlepath", shortcutHint: "") {
                _ = styleStore.createMapSnapshot(
                    name: "Checkpoint \(styleStore.savedSnapshots.count + 1)",
                    structureRaw: flowDirectionRaw,
                    themeRaw: xmindThemeRaw,
                    topicCount: controller.graph.nodes.count
                )
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    isFormatInspectorVisible = true
                    inspectorTab = .map
                }
            },
            XmindPaletteCommand(id: "svip.newsheet", title: "Add New Multi-Sheet Canvas Tab", category: "SVIP Workspace", systemImage: "plus.square.on.square", shortcutHint: "") {
                let created = styleStore.addSheet(flowDirectionRaw: flowDirectionRaw, themeRaw: xmindThemeRaw)
                applyCanvasSheet(created)
            },
            XmindPaletteCommand(id: "pro.pitch", title: "Launch Pitch Presentation Mode", category: "Views", systemImage: "play.fill", shortcutHint: "⌥⌘P") {
                withAnimation(.easeInOut(duration: 0.24)) { isPitchModePresented = true }
            },
            XmindPaletteCommand(id: "pro.zen", title: "Toggle Distraction-Free ZEN Mode", category: "Views", systemImage: "sparkles.rectangle.stack", shortcutHint: "⇧⌘F") {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { isZenMode.toggle() }
            },
            XmindPaletteCommand(id: "pro.map", title: "Switch to Map Canvas View", category: "Views", systemImage: "point.3.connected.trianglepath.dotted", shortcutHint: "") {
                viewModeRaw = XmindCanvasViewMode.map.rawValue
            },
            XmindPaletteCommand(id: "pro.outline", title: "Switch to Outliner View", category: "Views", systemImage: "list.bullet.indent", shortcutHint: "") {
                viewModeRaw = XmindCanvasViewMode.outline.rawValue
            },
            XmindPaletteCommand(id: "pro.gantt", title: "Switch to Gantt Timeline & Critical Path View", category: "Views", systemImage: "chart.bar.xaxis", shortcutHint: "") {
                viewModeRaw = XmindCanvasViewMode.gantt.rawValue
            },
            XmindPaletteCommand(id: "pro.sketch", title: "Toggle Hand-Drawn Sketch Style", category: "Style", systemImage: "pencil.and.scribble", shortcutHint: "") {
                handDrawnStyle.toggle()
            },
            XmindPaletteCommand(id: "pro.autolayout", title: "Auto Layout & Fit Mind Map", category: "Canvas", systemImage: "wand.and.stars", shortcutHint: "⌘0") {
                controller.resetAndReheat(centerNoteId: drillDownRootId ?? selectedNoteId, animated: true)
            },
            XmindPaletteCommand(id: "pro.inspector", title: "Toggle Right-Edge Format Inspector", category: "Style", systemImage: "paintbrush.pointed", shortcutHint: "") {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) { isFormatInspectorVisible.toggle() }
            },
            XmindPaletteCommand(id: "pro.minimap", title: "Toggle Mini-Map Navigator", category: "Canvas", systemImage: "map", shortcutHint: "") {
                showMiniMap.toggle()
            },
            XmindPaletteCommand(id: "pro.fold1", title: "Fold Branches to Level 1", category: "Outline", systemImage: "arrow.up.and.down.text.horizontal", shortcutHint: "⌥⌘1") {
                controller.foldToLevel(1)
                triggerRebuild(preservePositions: false, fitCamera: true, animate: true)
            },
            XmindPaletteCommand(id: "pro.expand", title: "Expand All Branches", category: "Outline", systemImage: "arrow.up.left.and.down.right.magnifyingglass", shortcutHint: "⌥⌘4") {
                controller.expandAllBranches()
                triggerRebuild(preservePositions: false, fitCamera: true, animate: true)
            }
        ]
        for dir in DiagramFlowDirection.allCases {
            cmds.append(XmindPaletteCommand(id: "struct.\(dir.rawValue)", title: "Structure: \(dir.displayName)", category: "Structures (10)", systemImage: dir.systemImage, shortcutHint: "") {
                viewModeRaw = XmindCanvasViewMode.map.rawValue
                setFlowDirection(dir)
            })
        }
        for theme in XmindColorTheme.allCases {
            cmds.append(XmindPaletteCommand(id: "theme.\(theme.rawValue)", title: "Theme: \(theme.displayName)", category: "Color Themes (10)", systemImage: "paintpalette", shortcutHint: "") {
                xmindThemeRaw = theme.rawValue
            })
        }
        for fmt in XmindExportFormat.allCases {
            cmds.append(XmindPaletteCommand(id: "export.\(fmt.rawValue)", title: "Export as \(fmt.displayName)", category: "Export (7 Formats)", systemImage: fmt.systemImage, shortcutHint: "") {
                exportCurrentMindMap(format: fmt)
            })
        }
        return cmds
    }

    private func nodeMatchesSmartFilter(_ nodeId: UUID) -> Bool {
        switch activeSmartFilter {
        case .none:
            return true
        case .priority(let target):
            return styleStore.markerByNodeId[nodeId] == target
        case .incompleteTasks:
            if let t = styleStore.task(for: nodeId) { return t.progress < 100 }
            if let m = styleStore.markerByNodeId[nodeId], m.category == .progress { return m != .task100 }
            return false
        case .completedTasks:
            if let t = styleStore.task(for: nodeId) { return t.progress >= 100 }
            return styleStore.markerByNodeId[nodeId] == .task100 || styleStore.markerByNodeId[nodeId] == .check
        case .overdueTasks:
            return styleStore.task(for: nodeId)?.isOverdue == true
        case .label(let lbl):
            return styleStore.labels(for: nodeId).contains { $0.caseInsensitiveCompare(lbl) == .orderedSame }
        case .hasAnnotations:
            let sid = styleStore.activeSheetId
            return styleStore.callout(for: nodeId, inSheet: sid) != nil
                || styleStore.equation(for: nodeId) != nil
                || styleStore.boundary(for: nodeId, inSheet: sid) != nil
                || styleStore.summary(for: nodeId, inSheet: sid) != nil
        }
    }

    private func zenModeFloatingBar(palette: DiagramCanvasPalette) -> some View {
        let formattedTimer: String = {
            if zenPomodoroActive {
                let remaining = max(0, 25 * 60 - zenElapsedSeconds)
                return String(format: "%02d:%02d", remaining / 60, remaining % 60)
            }
            return String(format: "%02d:%02d", zenElapsedSeconds / 60, zenElapsedSeconds % 60)
        }()
        let topicCount = controller.graph.nodes.count
        let taskCount = styleStore.taskByNodeId.count

        return VStack {
            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                    Text("ZEN")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(palette.primaryText)
                }

                Button {
                    zenPomodoroActive.toggle()
                    zenElapsedSeconds = 0
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: zenPomodoroActive ? "timer" : "stopwatch")
                            .font(.system(size: 11, weight: .semibold))
                        Text(formattedTimer)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(palette.chipFill))
                }
                .buttonStyle(.plain)
                .help("Click to toggle 25-min Pomodoro / Stopwatch")

                Text(taskCount > 0 ? "\(topicCount) Topics · \(taskCount) Tasks" : "\(topicCount) Topics")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondaryText)

                Divider().frame(height: 14)

                Button {
                    withAnimation(.easeInOut(duration: 0.24)) { isPitchModePresented = true }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Launch Pitch Mode (⌥⌘P)")

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        isFormatInspectorVisible.toggle()
                    }
                } label: {
                    Image(systemName: "paintbrush.pointed")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Toggle Format Inspector")

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        isZenMode = false
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 10, weight: .bold))
                        Text("Exit Zen")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .help("Exit ZEN Mode (⇧⌘F)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(palette.hudBackground))
            .overlay(Capsule().strokeBorder(palette.hudBorder, lineWidth: 0.9))
            .shadow(color: Color.black.opacity(palette.isDark ? 0.38 : 0.12), radius: 14, y: 4)
            .padding(.top, 14)

            Spacer()
        }
        .task(id: isZenMode) {
            zenElapsedSeconds = 0
            while isZenMode && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                zenElapsedSeconds += 1
            }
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
            // Top-left "Show Branch Only" Drill-Down Breadcrumb Bar
            if previewingNodeId == nil, let drillId = drillDownRootId {
                let branchTitle = controller.unfoldedGraphSnapshot.node(for: drillId)?.displayTitle ?? "Branch"
                VStack {
                    HStack {
                        HStack(spacing: 6) {
                            Button {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                                    drillDownRootId = nil
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 10.5, weight: .bold))
                                    Text("All Map")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(palette.tertiaryText)

                            Image(systemName: "scope")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)

                            Text(branchTitle)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(palette.hudBackground))
                        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.0))
                        .shadow(color: Color.black.opacity(palette.isDark ? 0.35 : 0.10), radius: 8, y: 2)
                        .padding(.leading, 16)
                        .padding(.top, isZenMode ? 60 : 14)
                        Spacer()
                    }
                    Spacer()
                }
            }

            // Top-center Relationship Creation Banner when user is picking a target topic
            if previewingNodeId == nil, let relOriginId = relationshipOriginNodeId {
                let originTitle = controller.graph.node(for: relOriginId)?.displayTitle ?? "Topic"
                VStack {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.swap")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.white)
                        Text("Click any topic to draw a Relationship from \"\(originTitle)\"")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Button("Cancel") {
                            relationshipOriginNodeId = nil
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.20)))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color(red: 0.96, green: 0.44, blue: 0.12)))
                    .shadow(color: Color.black.opacity(0.24), radius: 10, y: 3)
                    .padding(.top, 12)
                    Spacer()
                }
            } else if previewingNodeId == nil,
                      let selEdgeId = selectedEdgeId,
                      let routed = controller.routedEdges.first(where: { $0.id == selEdgeId }) {
                VStack {
                    HStack {
                        selectedEdgeBanner(for: routed, palette: palette)
                        Spacer()
                    }
                    Spacer()
                }
                .padding(12)
            } else if previewingNodeId == nil,
                      let focusId = controller.focusedNodeId,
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

            // SVIP Multi-Select Floating Batch Styling & Alignment Bar (Shift-Click or Shift-Drag Marquee!)
            if previewingNodeId == nil && multiSelectedNodeIds.count >= 2 {
                VStack {
                    Spacer()
                    XmindMultiSelectBatchBarView(
                        selectedIds: multiSelectedNodeIds,
                        palette: palette,
                        styleStore: styleStore,
                        onAlign: { axis in
                            controller.alignNodes(multiSelectedNodeIds, axis: axis)
                        },
                        onClearSelection: {
                            multiSelectedNodeIds.removeAll()
                        }
                    )
                    .padding(.bottom, 64)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Bottom stats capsule + Floating Interactive Mini-Map Navigator + Zoom controls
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
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(palette.hudBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.hudBorder, lineWidth: 0.85))
                    .shadow(color: .black.opacity(palette.isDark ? 0.25 : 0.06), radius: 6, y: 2)

                    Spacer()

                    VStack(alignment: .trailing, spacing: 10) {
                        if showMiniMap && !controller.graph.isEmpty {
                            let miniBoundaries = XmindAnnotationsEngine.resolveBoundaries(
                                styleStore.boundaries(forSheet: styleStore.activeSheetId),
                                in: controller.graph,
                                fallbackCardSize: controller.activeCardMetrics.cardSize
                            )
                            XmindMiniMapView(
                                graph: controller.graph,
                                routedEdges: controller.routedEdges,
                                boundaries: miniBoundaries,
                                viewport: controller.viewport,
                                canvasSize: size,
                                fallbackCardSize: controller.activeCardMetrics.cardSize,
                                theme: activeTheme,
                                branchColorMode: branchColorMode,
                                palette: palette,
                                customColorByNodeId: styleStore.customColorByNodeId,
                                onNavigateToWorldPoint: { worldPt in
                                    controller.centerCamera(onWorldPoint: worldPt, animated: false)
                                }
                            )
                            .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
                        }

                        // Zoom, Fit & Mini-Map Controls (silky animated + also controlled by ⌘+ / ⌘- / ⌘0 / ⌘1)
                        HStack(spacing: 3) {
                            Button {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                    showMiniMap.toggle()
                                }
                            } label: {
                                Image(systemName: showMiniMap ? "map.fill" : "map")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(showMiniMap ? Color.accentColor : palette.primaryText)
                                    .frame(width: 32, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(showMiniMap ? "Hide Mini-Map Navigator" : "Show Mini-Map Navigator")

                            Divider()
                                .frame(height: 16)
                                .padding(.horizontal, 2)

                            Button {
                                controller.applyKeyboardZoom(.zoomOut, animated: true)
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .frame(width: 32, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Zoom Out (⌘-)")

                            Button {
                                controller.resetZoomTo100(animated: true)
                            } label: {
                                Text("\(Int((controller.viewport.zoomScale * 100).rounded()))%")
                                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                                    .frame(minWidth: 48, minHeight: 30)
                                    .foregroundStyle(palette.secondaryText)
                            }
                            .buttonStyle(.plain)
                            .help("Reset Zoom to 100% (⌘1)")

                            Button {
                                controller.applyKeyboardZoom(.zoomIn, animated: true)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .frame(width: 32, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Zoom In (⌘+)")

                            Divider()
                                .frame(height: 16)
                                .padding(.horizontal, 2)

                            Button {
                                controller.fitToViewport(padding: 64, animated: true)
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .frame(width: 32, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Fit Diagram to View (⌘0)")
                        }
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(palette.hudBackground, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.hudBorder, lineWidth: 0.85))
                        .shadow(color: .black.opacity(palette.isDark ? 0.25 : 0.06), radius: 6, y: 2)
                    }
                }
                .padding(14)
            }
        }
    }

    private func selectedEdgeBanner(for routed: RoutedDiagramEdge, palette: DiagramCanvasPalette) -> some View {
        let srcTitle = controller.graph.node(for: routed.edge.sourceId)?.displayTitle ?? "Note"
        let dstTitle = controller.graph.node(for: routed.edge.targetId)?.displayTitle ?? "Note"

        return HStack(spacing: 10) {
            Image(systemName: "link")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            HStack(spacing: 5) {
                Text(srcTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(palette.tertiaryText)
                Text(dstTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
            }

            if onReparentNotes != nil || (onConnectNotes != nil && onDisconnectNotes != nil) {
                Button {
                    let plan = DiagramReparentEngine.planReverseEdge(
                        sourceId: routed.edge.sourceId,
                        targetId: routed.edge.targetId,
                        graph: controller.graph
                    )
                    clearCanvasSelection()
                    executeReparentPlan(plan)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Reverse")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.chipFill))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(palette.hudBorder, lineWidth: 0.85)
                    )
                }
                .buttonStyle(.plain)
                .help("Reverse the direction of this link (\(dstTitle) → \(srcTitle))")
            }

            if !isMiniMode || onDisconnectNotes != nil {
                Button {
                    let src = routed.edge.sourceId
                    let dst = routed.edge.targetId
                    selectedEdgeId = nil
                    disconnectInActiveMap(src, dst)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "scissors")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Disconnect")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.red.opacity(0.88)))
                }
                .buttonStyle(.plain)
                .help("Remove this connection between notes")
            }

            Button {
                clearCanvasSelection()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(palette.chipFill))
            }
            .buttonStyle(.plain)
            .help("Deselect connection")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(palette.hudBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.10), radius: 10, y: 4)
    }

    private func spotlightContextBanner(for node: GraphNode, palette: DiagramCanvasPalette) -> some View {
        let accent = GraphTheme.swiftUIColor(hex: node.folderColorHex)
        let summary: String = {
            if node.degree == 0 {
                return "Drag from this card's Output port to another card's Input port to connect"
            }
            return "\(node.inDegree) upstream · \(node.outDegree) downstream · \(node.folderName)"
        }()

        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accent)
                .frame(width: 3.5, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Text(node.folderName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.chipFill))
                        .lineLimit(1)
                }
                Text(summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }

            Button {
                onSelectNote(node.id)
            } label: {
                HStack(spacing: 4) {
                    Text("Open Note")
                        .font(.system(size: 12.5, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent))
            }
            .buttonStyle(.plain)

            Button {
                clearCanvasSelection()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(palette.chipFill))
            }
            .buttonStyle(.plain)
            .help("Clear spotlight focus")
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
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
        let isFiltered = !isMiniMode && (folderFilterId != nil || !searchQuery.isEmpty || isLocalScope)
        let mapAccent = GraphTheme.swiftUIColor(hex: activeMapSheet.accentHex)

        return ZStack {
            if !isMiniMode && showDotGrid {
                Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, canvasRectSize in
                    drawBackgroundDotGrid(
                        in: &context,
                        size: canvasRectSize,
                        viewport: controller.viewport,
                        palette: palette
                    )
                }
                .allowsHitTesting(false)
            }

            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(mapAccent.opacity(0.12))
                        .frame(width: isMiniMode ? 42 : 64, height: isMiniMode ? 42 : 64)
                    Image(systemName: isMiniMode ? "rectangle.3.group" : (activeMapSheet.icon.isEmpty ? "rectangle.3.group" : activeMapSheet.icon))
                        .font(.system(size: isMiniMode ? 20 : 30, weight: .medium))
                        .foregroundStyle(isMiniMode ? palette.tertiaryText : mapAccent)
                }

                Text(
                    isMiniMode
                        ? "No connected notes"
                        : (isFiltered ? "No Nodes Match Filters" : "\"\(activeMapSheet.title)\" is Empty")
                )
                .font(.system(size: isMiniMode ? 12 : 18, weight: .bold))
                .foregroundStyle(palette.primaryText)

                if !isMiniMode && !isFiltered {
                    Text("This map is completely independent. Add existing notes from your library as nodes, or create a brand-new note directly into this map.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(palette.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)

                    HStack(spacing: 10) {
                        Button {
                            pendingExistingNodeSpawnWorld = nil
                            isAddExistingNotePopoverPresented = true
                        } label: {
                            Label("Add Existing Notes", systemImage: "doc.badge.plus")
                                .font(.system(size: 13.5, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(mapAccent)

                        if onCreateNote != nil {
                            Button {
                                pendingNewNodeSpawnWorld = nil
                                newNodeTitleDraft = ""
                                isNewNodePopoverPresented = true
                            } label: {
                                Label("New Note Node", systemImage: "plus")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                        }

                        if onImportWorkbook != nil || onCreateNote != nil {
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    isTemplateGalleryPresented = true
                                }
                            } label: {
                                Label("Templates", systemImage: "rectangle.3.group.fill")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.top, 4)
                } else if isFiltered {
                    Button("Reset Filters") {
                        folderFilterId = nil
                        searchQuery = ""
                        isLocalScope = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .conditionalContextMenu(!isMiniMode) {
            canvasContextMenu(palette: palette)
        }
    }

    // MARK: - Helpers

    private func triggerRebuild(preservePositions: Bool, fitCamera: Bool, animate: Bool = false) {
        var effectivePreserve = preservePositions
        var effectiveFit = fitCamera
        var effectiveAnimate = animate
        let sheetSwitched: Bool
        if !isMiniMode {
            let activeId = styleStore.activeSheetId
            if lastBuiltSheetId != nil && lastBuiltSheetId != activeId {
                sheetSwitched = true
                syncActiveSheetSettings(styleStore.activeSheet, animate: false)
                effectivePreserve = false
                effectiveFit = true
                effectiveAnimate = false
            } else {
                sheetSwitched = false
            }
            lastBuiltSheetId = activeId
        } else {
            sheetSwitched = false
        }

        let currentSheet = activeMapSheet
        let effectiveFlowDirection: DiagramFlowDirection = (sheetSwitched && !isMiniMode)
            ? (DiagramFlowDirection(rawValue: currentSheet.flowDirectionRaw) ?? flowDirection)
            : flowDirection
        let effectiveFolderFilterId: UUID? = (sheetSwitched && !isMiniMode) ? currentSheet.folderFilterId : folderFilterId
        let effectiveDrillDownRootId: UUID? = isMiniMode ? nil : (sheetSwitched ? currentSheet.drillDownRootId : drillDownRootId)

        let mode: GraphVisualizationMode = isMiniMode ? .flowLeftToRight : effectiveFlowDirection.visualizationMode
        let scopedNotes = effectiveNotes
        let scopedLinks = effectiveLinks
        let savedPositions: [UUID: CGPoint] = isMiniMode
            ? [:]
            : Dictionary(uniqueKeysWithValues: currentSheet.nodePositions.map { ($0.key, $0.value.cgPoint) })
        let preNumbers: [UUID: String] = {
            guard !isMiniMode, activeNumberingStyle != .none else { return [:] }
            let previewGraph = KnowledgeGraph.build(
                notes: scopedNotes,
                folders: folders,
                links: scopedLinks,
                includeSharedTagEdges: includeSharedTagEdges,
                includeDeletedNotes: false,
                folderFilterId: effectiveFolderFilterId,
                searchQuery: searchQuery
            )
            return XmindNumberingEngine.computeNumbers(
                in: previewGraph,
                style: activeNumberingStyle,
                customOrder: styleStore.siblingOrderByNodeId
            )
        }()
        controller.rebuild(
            notes: scopedNotes,
            folders: folders,
            links: scopedLinks,
            selectedNoteId: selectedNoteId,
            isLocalScope: isLocalScope,
            localDepth: localDepth,
            includeSharedTagEdges: includeSharedTagEdges,
            folderFilterId: effectiveFolderFilterId,
            searchQuery: searchQuery,
            visualizationMode: mode,
            preservePositions: effectivePreserve,
            fitCamera: effectiveFit,
            animateTransition: effectiveAnimate,
            siblingOrderByNodeId: isMiniMode ? [:] : styleStore.siblingOrderByNodeId,
            shapesByNodeId: isMiniMode ? [:] : styleStore.shapeByNodeId,
            markersByNodeId: isMiniMode ? [:] : styleStore.markerByNodeId,
            stickersByNodeId: isMiniMode ? [:] : styleStore.stickerByNodeId,
            hyperlinksByNodeId: isMiniMode ? [:] : styleStore.hyperlinkByNodeId,
            imagePathsByNodeId: isMiniMode ? [:] : styleStore.imagePathByNodeId,
            numbersByNodeId: preNumbers,
            labelsByNodeId: isMiniMode ? [:] : styleStore.labelsByNodeId,
            equationsByNodeId: isMiniMode ? [:] : styleStore.equationByNodeId,
            branchStructureByNodeId: isMiniMode ? [:] : styleStore.branchStructureByNodeId,
            drillDownRootId: effectiveDrillDownRootId,
            savedPositionsByNodeId: savedPositions
        )
    }
}

private extension View {
    @ViewBuilder
    func conditionalContextMenu<MenuItems: View>(
        _ enabled: Bool,
        @ViewBuilder menuItems: () -> MenuItems
    ) -> some View {
        if enabled {
            self.contextMenu(menuItems: menuItems)
        } else {
            self
        }
    }
}

// MARK: - In-Canvas Floating Preview Geometry Metrics

/// Computes floating in-canvas preview sheet dimensions guaranteeing generous breathable air on all 4 sides.
public enum XmindNotePreviewLayout {
    public static func cardSize(for canvasSize: CGSize) -> CGSize {
        let horizontalAirPerSide = max(56.0, canvasSize.width * 0.14)
        let verticalAirPerSide = max(36.0, canvasSize.height * 0.10)
        let maxW = max(280.0, canvasSize.width - horizontalAirPerSide * 2.0)
        let maxH = max(240.0, canvasSize.height - verticalAirPerSide * 2.0)
        return CGSize(
            width: min(740.0, maxW),
            height: min(760.0, maxH)
        )
    }
}

// MARK: - Xmind Canvas Keyboard Actions & Non-Blocking AppKit Event Monitor

private enum DiagramCanvasKeyAction {
    case escape
    case addChild
    case addSibling
    case rename
    case deleteSelected
    case toggleCollapse
    case toggleBoundary
    case startRelationship
    case reorderSibling(Int)
    case undoStyle
    case redoStyle
    case resetZoom100
    case togglePitchMode
    case toggleZenMode
    case drillDownFocused
    case toggleCallout
    case copyTopicStyle
    case pasteTopicStyle
    case foldLevel(Int)
    case openCommandPalette
    case navigate(CGFloat, CGFloat)
}

#if canImport(AppKit)
private struct GraphCanvasEventMonitor: NSViewRepresentable {
    /// When true, scroll & typing events pass straight through to the embedded floating note preview; Esc dismisses it.
    let isPreviewOpen: Bool
    /// Scroll callback: `(deltaX, deltaY, isPreciseTrackpad, isCommandPressed, localSwiftUIPoint)`.
    let onScroll: (CGFloat, CGFloat, Bool, Bool, CGPoint) -> Void
    /// Right-click location callback in SwiftUI canvas coordinates (event is never consumed).
    let onRightClick: (CGPoint) -> Void
    /// Xmind keyboard shortcut callback; returns true if handled.
    let onKeyAction: (DiagramCanvasKeyAction) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isPreviewOpen: isPreviewOpen, onScroll: onScroll, onRightClick: onRightClick, onKeyAction: onKeyAction)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isPreviewOpen = isPreviewOpen
        context.coordinator.onScroll = onScroll
        context.coordinator.onRightClick = onRightClick
        context.coordinator.onKeyAction = onKeyAction
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator {
        var isPreviewOpen: Bool
        var onScroll: (CGFloat, CGFloat, Bool, Bool, CGPoint) -> Void
        var onRightClick: (CGPoint) -> Void
        var onKeyAction: (DiagramCanvasKeyAction) -> Bool
        private weak var targetView: NSView?
        private var monitor: Any?

        init(
            isPreviewOpen: Bool,
            onScroll: @escaping (CGFloat, CGFloat, Bool, Bool, CGPoint) -> Void,
            onRightClick: @escaping (CGPoint) -> Void,
            onKeyAction: @escaping (DiagramCanvasKeyAction) -> Bool
        ) {
            self.isPreviewOpen = isPreviewOpen
            self.onScroll = onScroll
            self.onRightClick = onRightClick
            self.onKeyAction = onKeyAction
        }

        deinit {
            detach()
        }

        func attach(to view: NSView) {
            targetView = view
            guard monitor == nil else { return }
            let mask: NSEvent.EventTypeMask = [.scrollWheel, .rightMouseDown, .leftMouseDown, .keyDown]
            monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                guard let self,
                      let view = self.targetView,
                      let window = view.window,
                      event.window === window else {
                    return event
                }

                switch event.type {
                case .scrollWheel:
                    guard !self.isPreviewOpen else { return event }
                    let pointInView = view.convert(event.locationInWindow, from: nil)
                    guard view.bounds.contains(pointInView) else { return event }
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

                case .rightMouseDown:
                    guard !self.isPreviewOpen else { return event }
                    let pointInView = view.convert(event.locationInWindow, from: nil)
                    if view.bounds.contains(pointInView) {
                        let swiftUIPoint = CGPoint(x: pointInView.x, y: view.bounds.height - pointInView.y)
                        self.onRightClick(swiftUIPoint)
                    }
                    return event

                case .leftMouseDown:
                    guard !self.isPreviewOpen else { return event }
                    if event.modifierFlags.contains(.control) {
                        let pointInView = view.convert(event.locationInWindow, from: nil)
                        if view.bounds.contains(pointInView) {
                            let swiftUIPoint = CGPoint(x: pointInView.x, y: view.bounds.height - pointInView.y)
                            self.onRightClick(swiftUIPoint)
                        }
                    }
                    return event

                case .keyDown:
                    if event.keyCode == 53 { // Escape (always dismisses preview or cancels canvas selection)
                        if self.onKeyAction(.escape) { return nil }
                        return event
                    }
                    guard !self.isPreviewOpen else { return event }
                    let isEditingText = (window.firstResponder is NSTextView)
                    guard !isEditingText else { return event }

                    let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                    if mods == .command {
                        switch event.keyCode {
                        case 44: // ⌘/ -> Collapse/Expand Branch
                            if self.onKeyAction(.toggleCollapse) { return nil }
                        case 11: // ⌘B -> Toggle Boundary
                            if self.onKeyAction(.toggleBoundary) { return nil }
                        case 37: // ⌘L -> Start Relationship
                            if self.onKeyAction(.startRelationship) { return nil }
                        case 6: // ⌘Z -> Undo style / annotation
                            if self.onKeyAction(.undoStyle) { return nil }
                        case 18: // ⌘1 -> Reset zoom to 100%
                            if self.onKeyAction(.resetZoom100) { return nil }
                        default:
                            break
                        }
                        return event
                    }
                    if mods == [.command, .shift] {
                        switch event.keyCode {
                        case 6: // ⇧⌘Z -> Redo style / annotation
                            if self.onKeyAction(.redoStyle) { return nil }
                        case 3: // ⇧⌘F -> Toggle ZEN Mode
                            if self.onKeyAction(.toggleZenMode) { return nil }
                        case 8: // ⇧⌘C -> Toggle Callout
                            if self.onKeyAction(.toggleCallout) { return nil }
                        case 35: // ⇧⌘P -> SVIP Command Palette
                            if self.onKeyAction(.openCommandPalette) { return nil }
                        default:
                            break
                        }
                        return event
                    }
                    if mods == [.command, .option] {
                        switch event.keyCode {
                        case 35: // ⌥⌘P -> Pitch Mode
                            if self.onKeyAction(.togglePitchMode) { return nil }
                        case 3: // ⌥⌘F -> Show Branch Only (Drill-Down)
                            if self.onKeyAction(.drillDownFocused) { return nil }
                        case 8: // ⌥⌘C -> Copy Topic Style
                            if self.onKeyAction(.copyTopicStyle) { return nil }
                        case 9: // ⌥⌘V -> Paste Topic Style
                            if self.onKeyAction(.pasteTopicStyle) { return nil }
                        case 18: // ⌥⌘1 -> Fold Level 1
                            if self.onKeyAction(.foldLevel(1)) { return nil }
                        case 19: // ⌥⌘2 -> Fold Level 2
                            if self.onKeyAction(.foldLevel(2)) { return nil }
                        case 20: // ⌥⌘3 -> Fold Level 3
                            if self.onKeyAction(.foldLevel(3)) { return nil }
                        case 21: // ⌥⌘4 -> Expand All
                            if self.onKeyAction(.foldLevel(99)) { return nil }
                        default:
                            break
                        }
                        return event
                    }
                    if mods == .option {
                        if event.keyCode == 126 { // ⌥↑ -> Reorder sibling earlier
                            if self.onKeyAction(.reorderSibling(-1)) { return nil }
                            return event
                        }
                        if event.keyCode == 125 { // ⌥↓ -> Reorder sibling later
                            if self.onKeyAction(.reorderSibling(1)) { return nil }
                            return event
                        }
                    }
                    guard mods.isEmpty else { return event }

                    switch event.keyCode {
                    case 48: // Tab -> Add Child Node
                        if self.onKeyAction(.addChild) { return nil }
                    case 36, 76: // Return / Enter -> Add Sibling Node
                        if self.onKeyAction(.addSibling) { return nil }
                    case 49: // Space -> Inline Rename Node
                        if self.onKeyAction(.rename) { return nil }
                    case 51, 117: // Backspace / Forward Delete -> Disconnect selected edge
                        if self.onKeyAction(.deleteSelected) { return nil }
                    case 123: // Left Arrow
                        if self.onKeyAction(.navigate(-1, 0)) { return nil }
                    case 124: // Right Arrow
                        if self.onKeyAction(.navigate(1, 0)) { return nil }
                    case 125: // Down Arrow
                        if self.onKeyAction(.navigate(0, 1)) { return nil }
                    case 126: // Up Arrow
                        if self.onKeyAction(.navigate(0, -1)) { return nil }
                    default:
                        break
                    }
                    return event

                default:
                    return event
                }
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
private struct GraphCanvasEventMonitor: View {
    let isPreviewOpen: Bool
    let onScroll: (CGFloat, CGFloat, Bool, Bool, CGPoint) -> Void
    let onRightClick: (CGPoint) -> Void
    let onKeyAction: (DiagramCanvasKeyAction) -> Bool
    var body: some View { Color.clear }
}
#endif
