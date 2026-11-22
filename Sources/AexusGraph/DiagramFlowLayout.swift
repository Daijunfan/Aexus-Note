import Foundation
import CoreGraphics
import AexusCore

// MARK: - Xmind & Draw.io Flow Diagram Structures, Ports & Card Metrics

/// Supported Xmind & draw.io diagram structures for the Notes Canvas (all 10 Xmind structures).
public enum DiagramFlowDirection: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case mindMap
    case leftToRight
    case rightToLeft
    case topToBottom
    case bottomToTop
    case braceMap
    case treeChart
    case fishbone
    case timeline
    case matrix

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mindMap: return "Mind Map"
        case .leftToRight: return "Logic Chart (L → R)"
        case .rightToLeft: return "Logic Chart (R → L)"
        case .topToBottom: return "Org Chart (Down)"
        case .bottomToTop: return "Org Chart (Up)"
        case .braceMap: return "Brace Map"
        case .treeChart: return "Tree Chart"
        case .fishbone: return "Fishbone"
        case .timeline: return "Timeline"
        case .matrix: return "Matrix Grid"
        }
    }

    public var compactMenuLabel: String {
        switch self {
        case .mindMap: return "Mind Map"
        case .leftToRight: return "Logic (L → R)"
        case .rightToLeft: return "Logic (R → L)"
        case .topToBottom: return "Org (Down)"
        case .bottomToTop: return "Org (Up)"
        case .braceMap: return "Brace Map"
        case .treeChart: return "Tree Chart"
        case .fishbone: return "Fishbone"
        case .timeline: return "Timeline"
        case .matrix: return "Matrix"
        }
    }

    public var shortLabel: String {
        switch self {
        case .mindMap: return "Map"
        case .leftToRight: return "LR"
        case .rightToLeft: return "RL"
        case .topToBottom: return "Org ↓"
        case .bottomToTop: return "Org ↑"
        case .braceMap: return "Brace"
        case .treeChart: return "Tree"
        case .fishbone: return "Fishbone"
        case .timeline: return "Timeline"
        case .matrix: return "Matrix"
        }
    }

    public var systemImage: String {
        switch self {
        case .mindMap: return "point.3.connected.trianglepath.dotted"
        case .leftToRight: return "arrow.right.square"
        case .rightToLeft: return "arrow.left.square"
        case .topToBottom: return "arrow.down.square"
        case .bottomToTop: return "arrow.up.square"
        case .braceMap: return "curlybraces"
        case .treeChart: return "list.bullet.indent"
        case .fishbone: return "arrow.triangle.branch"
        case .timeline: return "timeline.selection"
        case .matrix: return "square.grid.2x2"
        }
    }

    public var visualizationMode: GraphVisualizationMode {
        switch self {
        case .mindMap: return .flowMindMap
        case .leftToRight: return .flowLeftToRight
        case .rightToLeft: return .flowRightToLeft
        case .topToBottom: return .flowTopToBottom
        case .bottomToTop: return .flowBottomToTop
        case .braceMap: return .flowBraceMap
        case .treeChart: return .flowTreeChart
        case .fishbone: return .flowFishbone
        case .timeline: return .flowTimeline
        case .matrix: return .flowMatrix
        }
    }
}

/// Cardinal attachment side of a rectangular diagram card port.
public enum DiagramPortSide: String, Codable, Hashable, Sendable {
    case left
    case right
    case top
    case bottom
}

/// Connector stroke geometry style used when rendering routed edges.
public enum DiagramConnectorCurveStyle: String, Codable, Hashable, Sendable {
    /// Crisp rounded-elbow orthogonal Manhattan polyline (Logic, Org, Tree, Timeline).
    case orthogonal
    /// Signature Xmind organic cubic Bézier branch curve (Mind Map).
    case smoothBezier
    /// Xmind curly-brace `{` connector (Brace Map).
    case curlyBrace
    /// Direct angled rib polyline (Fishbone).
    case polyline
}

/// Structural guide geometry drawn behind cards (Fishbone central spine or Timeline rail).
public struct DiagramStructuralGuide: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case fishboneSpine
        case timelineRail
    }

    public let kind: Kind
    public let startPoint: CGPoint
    public let endPoint: CGPoint
    public let anchorPoints: [CGPoint]

    public init(kind: Kind, startPoint: CGPoint, endPoint: CGPoint, anchorPoints: [CGPoint] = []) {
        self.kind = kind
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.anchorPoints = anchorPoints
    }
}

/// Geometry constants for full canvas cards and compact inspector cards.
public struct DiagramCardMetrics: Equatable, Sendable {
    public let cardSize: CGSize
    public let layerGap: CGFloat
    public let siblingGap: CGFloat
    public let gridSnapStep: CGFloat

    public init(
        cardSize: CGSize,
        layerGap: CGFloat,
        siblingGap: CGFloat,
        gridSnapStep: CGFloat
    ) {
        self.cardSize = cardSize
        self.layerGap = layerGap
        self.siblingGap = siblingGap
        self.gridSnapStep = gridSnapStep
    }

    public static let full = DiagramCardMetrics(
        cardSize: CGSize(width: 268, height: 138),
        layerGap: 116,
        siblingGap: 34,
        gridSnapStep: 16
    )

    /// Sleek compact Xmind Topic capsule metrics (crisp, balanced, zero wasted empty box space).
    public static let topic = DiagramCardMetrics(
        cardSize: CGSize(width: 176, height: 48),
        layerGap: 88,
        siblingGap: 22,
        gridSnapStep: 16
    )

    public static let mini = DiagramCardMetrics(
        cardSize: CGSize(width: 148, height: 60),
        layerGap: 52,
        siblingGap: 18,
        gridSnapStep: 8
    )

    public static func metrics(for isMiniMode: Bool, nodeStyle: XmindNodeVisualStyle = .card) -> DiagramCardMetrics {
        if isMiniMode { return .mini }
        return nodeStyle == .topic ? .topic : .full
    }
}

// MARK: - Xmind Drag-Drop Reparenting, Reversal & Branch Folding Engine

/// Directed link pair between two notes.
public struct DiagramEdgePair: Equatable, Hashable, Sendable {
    public let sourceId: UUID
    public let targetId: UUID

    public init(sourceId: UUID, targetId: UUID) {
        self.sourceId = sourceId
        self.targetId = targetId
    }
}

/// Deterministic atomic mutation plan for Xmind drag-onto-node reparenting or father-onto-son relationship reversal.
public struct DiagramReparentPlan: Equatable, Sendable {
    public let draggedId: UUID
    public let targetId: UUID
    public let isReversal: Bool
    public let edgesToDisconnect: [DiagramEdgePair]
    public let edgesToConnect: [DiagramEdgePair]

    public init(
        draggedId: UUID,
        targetId: UUID,
        isReversal: Bool,
        edgesToDisconnect: [DiagramEdgePair],
        edgesToConnect: [DiagramEdgePair]
    ) {
        self.draggedId = draggedId
        self.targetId = targetId
        self.isReversal = isReversal
        self.edgesToDisconnect = edgesToDisconnect
        self.edgesToConnect = edgesToConnect
    }

    public var isNoOp: Bool {
        edgesToDisconnect.isEmpty && edgesToConnect.isEmpty
    }
}

/// Pure, unit-testable engine powering Xmind drag-onto-node reparenting, parent→child reversal,
/// single-edge flipping, and subtree branch collapsing.
public enum DiagramReparentEngine {
    /// Computes the exact cycle-free mutation plan when the user drags `draggedId` and drops it onto `targetId`.
    /// - Normal drop (independent node or sibling/other branch): detaches `draggedId` from old parent(s)
    ///   and connects `targetId → draggedId`.
    /// - Father dragged onto Son (or Ancestor dragged onto Descendant): reverses the hierarchy cleanly so
    ///   `targetId → draggedId`, promoting `targetId` into `draggedId`'s previous parent slot(s) and breaking
    ///   the ancestor→target path link so zero cycles are formed.
    public static func planReparent(
        draggedId: UUID,
        targetId: UUID,
        graph: KnowledgeGraph,
        preserveExistingParents: Bool = false
    ) -> DiagramReparentPlan {
        guard draggedId != targetId,
              graph.node(for: draggedId) != nil,
              graph.node(for: targetId) != nil else {
            return DiagramReparentPlan(
                draggedId: draggedId,
                targetId: targetId,
                isReversal: false,
                edgesToDisconnect: [],
                edgesToConnect: []
            )
        }

        let explicitEdges = graph.edges.filter { $0.kind == .explicitLink && $0.sourceId != $0.targetId }
        var outMap: [UUID: [UUID]] = [:]
        var inMap: [UUID: [UUID]] = [:]
        var existingPairs = Set<DiagramEdgePair>()

        for edge in explicitEdges {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inMap[edge.targetId, default: []].append(edge.sourceId)
            existingPairs.insert(DiagramEdgePair(sourceId: edge.sourceId, targetId: edge.targetId))
        }
        for key in outMap.keys {
            outMap[key]?.sort { $0.uuidString < $1.uuidString }
        }
        for key in inMap.keys {
            inMap[key]?.sort { $0.uuidString < $1.uuidString }
        }

        // BFS from draggedId to see if targetId is a direct child or deeper descendant of draggedId.
        var predecessor: [UUID: UUID] = [:]
        var queue: [UUID] = [draggedId]
        var visited: Set<UUID> = [draggedId]
        var head = 0
        var foundDescendantPath = false

        while head < queue.count {
            let current = queue[head]
            head += 1
            if current == targetId {
                foundDescendantPath = true
                break
            }
            for next in outMap[current] ?? [] where visited.insert(next).inserted {
                predecessor[next] = current
                queue.append(next)
            }
        }

        var disconnectList: [DiagramEdgePair] = []
        var connectList: [DiagramEdgePair] = []
        var disconnectSet = Set<DiagramEdgePair>()
        var connectSet = Set<DiagramEdgePair>()

        func scheduleDisconnect(_ src: UUID, _ dst: UUID) {
            let pair = DiagramEdgePair(sourceId: src, targetId: dst)
            if existingPairs.contains(pair), disconnectSet.insert(pair).inserted {
                disconnectList.append(pair)
            }
        }

        func scheduleConnect(_ src: UUID, _ dst: UUID) {
            guard src != dst else { return }
            let pair = DiagramEdgePair(sourceId: src, targetId: dst)
            if (!existingPairs.contains(pair) || disconnectSet.contains(pair)), connectSet.insert(pair).inserted {
                connectList.append(pair)
            }
        }

        if foundDescendantPath {
            // Father/Ancestor dragged onto Son/Descendant -> reverse relationship cleanly!
            // 1. Break the edge entering targetId along the ancestor path (for Father->Son this IS dragged->target).
            if let parentOfTarget = predecessor[targetId] {
                scheduleDisconnect(parentOfTarget, targetId)
            }
            // Also break any direct edge dragged -> target if different from shortest path edge.
            scheduleDisconnect(draggedId, targetId)

            // 2. Promote targetId to inherit draggedId's incoming parent(s) (excluding targetId itself).
            for grandParent in inMap[draggedId] ?? [] where grandParent != targetId {
                scheduleDisconnect(grandParent, draggedId)
                scheduleConnect(grandParent, targetId)
            }

            // 3. Connect targetId -> draggedId (reversing parent-child direction!).
            scheduleConnect(targetId, draggedId)

            return DiagramReparentPlan(
                draggedId: draggedId,
                targetId: targetId,
                isReversal: true,
                edgesToDisconnect: disconnectList,
                edgesToConnect: connectList
            )
        } else {
            // Standard Xmind drag-onto-node reparenting: targetId becomes the parent of draggedId (targetId -> draggedId).
            // When preserveExistingParents == true (Option-drag), adds an additional parent link without detaching prior parents.
            let existingParents = inMap[draggedId] ?? []
            if preserveExistingParents {
                if existingParents.contains(targetId) {
                    return DiagramReparentPlan(
                        draggedId: draggedId,
                        targetId: targetId,
                        isReversal: false,
                        edgesToDisconnect: [],
                        edgesToConnect: []
                    )
                }
                scheduleConnect(targetId, draggedId)
                return DiagramReparentPlan(
                    draggedId: draggedId,
                    targetId: targetId,
                    isReversal: false,
                    edgesToDisconnect: [],
                    edgesToConnect: connectList
                )
            }

            if existingParents == [targetId] {
                return DiagramReparentPlan(
                    draggedId: draggedId,
                    targetId: targetId,
                    isReversal: false,
                    edgesToDisconnect: [],
                    edgesToConnect: []
                )
            }

            for oldParent in existingParents where oldParent != targetId {
                scheduleDisconnect(oldParent, draggedId)
            }
            scheduleConnect(targetId, draggedId)

            return DiagramReparentPlan(
                draggedId: draggedId,
                targetId: targetId,
                isReversal: false,
                edgesToDisconnect: disconnectList,
                edgesToConnect: connectList
            )
        }
    }

    /// Computes a clean 1-click reversal for an existing directed edge `sourceId → targetId` into `targetId → sourceId`.
    public static func planReverseEdge(
        sourceId: UUID,
        targetId: UUID,
        graph: KnowledgeGraph
    ) -> DiagramReparentPlan {
        guard sourceId != targetId else {
            return DiagramReparentPlan(
                draggedId: sourceId,
                targetId: targetId,
                isReversal: true,
                edgesToDisconnect: [],
                edgesToConnect: []
            )
        }
        let hasForward = graph.edges.contains { $0.kind == .explicitLink && $0.sourceId == sourceId && $0.targetId == targetId }
        let hasReverse = graph.edges.contains { $0.kind == .explicitLink && $0.sourceId == targetId && $0.targetId == sourceId }
        let disconnect = hasForward ? [DiagramEdgePair(sourceId: sourceId, targetId: targetId)] : []
        let connect = hasReverse ? [] : [DiagramEdgePair(sourceId: targetId, targetId: sourceId)]
        return DiagramReparentPlan(
            draggedId: sourceId,
            targetId: targetId,
            isReversal: true,
            edgesToDisconnect: disconnect,
            edgesToConnect: connect
        )
    }

    /// Computes which descendant nodes are hidden by Xmind branch collapsing, along with badge counts per collapsed parent.
    /// A node is hidden only if all paths to it from uncollapsed roots are blocked (for tree/DAG branches, all descendants
    /// reachable solely via collapsed parents' outgoing edges are folded cleanly).
    public static func hiddenDescendants(
        collapsedNodeIds: Set<UUID>,
        in graph: KnowledgeGraph
    ) -> (hiddenNodeIds: Set<UUID>, hiddenCountByParent: [UUID: Int]) {
        guard !collapsedNodeIds.isEmpty, !graph.nodes.isEmpty else {
            return ([], [:])
        }

        var outMap: [UUID: [UUID]] = [:]
        var inCount: [UUID: Int] = [:]
        for edge in graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inCount[edge.targetId, default: 0] += 1
        }

        // First compute which nodes are reachable from any root without crossing through a collapsed node's outgoing edges.
        let roots = graph.nodes.filter { inCount[$0.id, default: 0] == 0 }.map(\.id)
        var visible = Set<UUID>()
        var queue = roots
        for r in roots { visible.insert(r) }
        var head = 0
        while head < queue.count {
            let u = queue[head]
            head += 1
            if collapsedNodeIds.contains(u) { continue }
            for v in outMap[u] ?? [] where visible.insert(v).inserted {
                queue.append(v)
            }
        }
        // Any collapsed node itself that isn't hidden inside an outer collapsed ancestor remains visible.
        // For cyclic components without inDeg==0 roots, keep nodes not exclusively behind a collapsed node visible.
        var descendantsByCollapsed: [UUID: Set<UUID>] = [:]
        for collapsedId in collapsedNodeIds where graph.node(for: collapsedId) != nil {
            var desc = Set<UUID>()
            var q: [UUID] = outMap[collapsedId] ?? []
            var h = 0
            while h < q.count {
                let curr = q[h]
                h += 1
                if curr == collapsedId { continue }
                if desc.insert(curr).inserted {
                    for next in outMap[curr] ?? [] where next != collapsedId && !desc.contains(next) {
                        q.append(next)
                    }
                }
            }
            descendantsByCollapsed[collapsedId] = desc
        }

        var hidden = Set<UUID>()
        var counts: [UUID: Int] = [:]
        for (collapsedId, desc) in descendantsByCollapsed {
            let actuallyHidden = desc.filter { !visible.contains($0) && $0 != collapsedId }
            if !actuallyHidden.isEmpty {
                counts[collapsedId] = actuallyHidden.count
                hidden.formUnion(actuallyHidden)
            } else if !desc.isEmpty && roots.isEmpty {
                // Pure cycle fallback: fold descendants of collapsedId cleanly
                counts[collapsedId] = desc.count
                hidden.formUnion(desc)
            }
        }
        return (hidden, counts)
    }
}

// MARK: - Deterministic Xmind & Draw.io Multi-Structure Layout Engine

/// Deterministic layout engine supporting all 7 Xmind & draw.io structures:
/// Mind Map (Balanced Left/Right), Logic Chart (LR & RL), Org Chart (TB), Tree Chart, Fishbone, and Timeline.
/// Handles cycles gracefully via back-edge detection, minimizes crossings, and guarantees strictly non-overlapping cards.
public struct DiagramFlowLayout: GraphLayoutStrategy, Sendable {
    public var direction: DiagramFlowDirection
    public var bounds: CGSize
    public var metrics: DiagramCardMetrics

    /// Directed edges that close cycles and are routed via clean outer bypass channels.
    public private(set) var backEdgeIds: Set<String> = []
    /// Total number of placed layers (columns/rows).
    public private(set) var layerCount: Int = 0
    /// Optional canvas guide rail (Fishbone central spine or Timeline horizontal bar).
    public private(set) var structuralGuide: DiagramStructuralGuide? = nil

    private var targets: [UUID: CGPoint] = [:]
    private var branchSides: [UUID: Int] = [:]
    private var branchColorIndices: [UUID: Int] = [:]

    public var mode: GraphVisualizationMode {
        direction.visualizationMode
    }

    public init(
        direction: DiagramFlowDirection = .leftToRight,
        bounds: CGSize = CGSize(width: 1000, height: 700),
        metrics: DiagramCardMetrics = .full
    ) {
        self.direction = direction
        self.bounds = Self.sanitizedSize(bounds)
        self.metrics = metrics
    }

    public mutating func reheat(alpha: Double = 1.0) {
        // Structured Xmind & draw.io layouts settle immediately with deterministic coordinates.
    }

    public func isSettled(energy: Double) -> Bool {
        true
    }

    public static func snapPoint(_ point: CGPoint, step: CGFloat) -> CGPoint {
        guard step > 0, point.x.isFinite, point.y.isFinite else { return point }
        return CGPoint(
            x: (point.x / step).rounded() * step,
            y: (point.y / step).rounded() * step
        )
    }

    public mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize) {
        prepare(graph: &graph, centerNoteId: centerNoteId, in: size, preserveFixedPositions: false)
    }

    public mutating func prepare(
        graph: inout KnowledgeGraph,
        centerNoteId: UUID?,
        in size: CGSize,
        preserveFixedPositions: Bool
    ) {
        bounds = Self.sanitizedSize(size)
        targets.removeAll()
        branchSides.removeAll()
        branchColorIndices.removeAll()
        backEdgeIds.removeAll()
        layerCount = 0
        structuralGuide = nil
        guard !graph.nodes.isEmpty else { return }

        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })

        // 1. Build directed adjacency (prefer explicit wiki links; orient tag-only components deterministically).
        var explicitIncident = Set<UUID>()
        var directedEdges: [(id: String, source: UUID, target: UUID)] = []

        let sortedExplicit = graph.edges
            .filter { $0.kind == .explicitLink && $0.sourceId != $0.targetId }
            .sorted { $0.id < $1.id }
        for edge in sortedExplicit {
            explicitIncident.insert(edge.sourceId)
            explicitIncident.insert(edge.targetId)
            directedEdges.append((edge.id, edge.sourceId, edge.targetId))
        }

        let sortedTagEdges = graph.edges
            .filter { $0.kind == .sharedTag && $0.sourceId != $0.targetId }
            .sorted { $0.id < $1.id }
        var tagConnected = Set<UUID>()
        for edge in sortedTagEdges {
            tagConnected.insert(edge.sourceId)
            tagConnected.insert(edge.targetId)
            if !explicitIncident.contains(edge.sourceId) || !explicitIncident.contains(edge.targetId) {
                let a = nodeById[edge.sourceId]
                let b = nodeById[edge.targetId]
                let aFirst = Self.canonicalSortBefore(a, b, centerNoteId: centerNoteId)
                let src = aFirst ? edge.sourceId : edge.targetId
                let dst = aFirst ? edge.targetId : edge.sourceId
                directedEdges.append((edge.id, src, dst))
            }
        }

        let connectedIds = explicitIncident.union(tagConnected)
        let connectedNodes = graph.nodes.filter { connectedIds.contains($0.id) }
        let orphanNodes = graph.nodes.filter { !connectedIds.contains($0.id) }

        // 2. Cycle breaking via deterministic DFS so layering and spanning forest are guaranteed acyclic.
        var rawOut: [UUID: [(id: String, target: UUID)]] = [:]
        var rawInCount: [UUID: Int] = [:]
        for edge in directedEdges {
            rawOut[edge.source, default: []].append((edge.id, edge.target))
            rawInCount[edge.target, default: 0] += 1
        }
        for key in rawOut.keys {
            rawOut[key]?.sort { lhs, rhs in
                Self.canonicalSortBefore(nodeById[lhs.target], nodeById[rhs.target], centerNoteId: centerNoteId)
            }
        }

        let dfsOrder: [UUID] = connectedNodes
            .sorted { lhs, rhs in
                let lIn = rawInCount[lhs.id, default: 0]
                let rIn = rawInCount[rhs.id, default: 0]
                if (lIn == 0) != (rIn == 0) { return lIn == 0 }
                if lhs.id == centerNoteId { return true }
                if rhs.id == centerNoteId { return false }
                if lhs.outDegree != rhs.outDegree { return lhs.outDegree > rhs.outDegree }
                return Self.canonicalSortBefore(lhs, rhs, centerNoteId: centerNoteId)
            }
            .map(\.id)

        var visitState: [UUID: Int] = [:] // 0 = unvisited, 1 = visiting, 2 = visited
        var dagOut: [UUID: [UUID]] = [:]
        var dagIn: [UUID: [UUID]] = [:]

        func dfs(_ u: UUID) {
            visitState[u] = 1
            for (edgeId, v) in rawOut[u] ?? [] {
                let state = visitState[v] ?? 0
                if state == 1 {
                    backEdgeIds.insert(edgeId)
                } else {
                    dagOut[u, default: []].append(v)
                    dagIn[v, default: []].append(u)
                    if state == 0 {
                        dfs(v)
                    }
                }
            }
            visitState[u] = 2
        }

        for id in dfsOrder where (visitState[id] ?? 0) == 0 {
            dfs(id)
        }

        let sortedOrphans = orphanNodes.sorted { lhs, rhs in
            let folderCmp = lhs.folderName.localizedCaseInsensitiveCompare(rhs.folderName)
            if folderCmp != .orderedSame { return folderCmp == .orderedAscending }
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            let titleCmp = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
            if titleCmp != .orderedSame { return titleCmp == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        // Compute deterministic spanning forest & rainbow branch color propagation for all structures!
        let forest = buildSpanningForest(
            connectedNodes: connectedNodes,
            dfsOrder: dfsOrder,
            dagOut: dagOut,
            dagIn: dagIn,
            nodeById: nodeById,
            centerNoteId: centerNoteId
        )
        assignBranchColorIndices(roots: forest.roots, children: forest.children, sortedOrphans: sortedOrphans)

        // 3. Dispatch to the active Xmind / draw.io structure layout algorithm.
        var rankInfoById: [UUID: (layer: Int, order: Int, count: Int, code: String)] = [:]

        switch direction {
        case .leftToRight, .rightToLeft, .topToBottom, .bottomToTop:
            rankInfoById = computeLayeredSugiyama(
                connectedNodes: connectedNodes,
                sortedOrphans: sortedOrphans,
                dfsOrder: dfsOrder,
                dagOut: dagOut,
                dagIn: dagIn,
                nodeById: nodeById,
                centerNoteId: centerNoteId
            )

        case .mindMap:
            rankInfoById = computeBalancedMindMap(
                roots: forest.roots,
                children: forest.children,
                sortedOrphans: sortedOrphans
            )

        case .braceMap:
            rankInfoById = computeBraceMap(
                roots: forest.roots,
                children: forest.children,
                sortedOrphans: sortedOrphans
            )

        case .treeChart:
            rankInfoById = computeTreeChart(
                roots: forest.roots,
                children: forest.children,
                sortedOrphans: sortedOrphans
            )

        case .fishbone:
            rankInfoById = computeFishbone(
                roots: forest.roots,
                children: forest.children,
                sortedOrphans: sortedOrphans
            )

        case .timeline:
            rankInfoById = computeTimeline(
                roots: forest.roots,
                children: forest.children,
                sortedOrphans: sortedOrphans
            )

        case .matrix:
            rankInfoById = computeMatrixGrid(
                roots: forest.roots,
                children: forest.children,
                sortedOrphans: sortedOrphans
            )
        }

        // 4. Apply positions, branch sides, rainbow color indices & structural metadata to nodes.
        for idx in graph.nodes.indices {
            let id = graph.nodes[idx].id
            if let info = rankInfoById[id] {
                graph.nodes[idx].hierarchyDepth = info.layer
                graph.nodes[idx].layerIndex = info.layer
                graph.nodes[idx].orderInLayer = info.order
                graph.nodes[idx].layerCountInRank = info.count
                graph.nodes[idx].nodeCode = info.code
            }
            graph.nodes[idx].branchSide = branchSides[id] ?? 0
            graph.nodes[idx].branchColorIndex = branchColorIndices[id] ?? 0

            let existing = graph.nodes[idx].position
            let keepFixed = preserveFixedPositions
                && graph.nodes[idx].isFixed
                && existing.x.isFinite
                && existing.y.isFinite
                && (abs(existing.x) > 0.001 || abs(existing.y) > 0.001)
            if !keepFixed, let target = targets[id] {
                graph.nodes[idx].position = target
            }
            graph.nodes[idx].velocity = .zero
        }
    }

    @discardableResult
    public mutating func step(graph: inout KnowledgeGraph, iterations: Int = 1) -> Double {
        guard !graph.nodes.isEmpty else { return 0.0 }
        for idx in graph.nodes.indices {
            if graph.nodes[idx].isFixed {
                graph.nodes[idx].velocity = .zero
                continue
            }
            if let target = targets[graph.nodes[idx].id] {
                graph.nodes[idx].position = target
            }
            graph.nodes[idx].velocity = .zero
        }
        return 0.0
    }

    // MARK: - Spanning Forest Helper (Guarantees Each Node Placed Exactly Once)

    private func buildSpanningForest(
        connectedNodes: [GraphNode],
        dfsOrder: [UUID],
        dagOut: [UUID: [UUID]],
        dagIn: [UUID: [UUID]],
        nodeById: [UUID: GraphNode],
        centerNoteId: UUID?
    ) -> (roots: [UUID], children: [UUID: [UUID]]) {
        guard !connectedNodes.isEmpty else { return ([], [:]) }

        var candidateRoots = dfsOrder.filter { (dagIn[$0]?.isEmpty ?? true) }
        if candidateRoots.isEmpty, let first = dfsOrder.first {
            candidateRoots = [first]
        }

        // Prefer highest subtree-richness / outDegree / centerNoteId first
        candidateRoots.sort { lhs, rhs in
            let lOut = dagOut[lhs]?.count ?? 0
            let rOut = dagOut[rhs]?.count ?? 0
            if lOut != rOut { return lOut > rOut }
            return Self.canonicalSortBefore(nodeById[lhs], nodeById[rhs], centerNoteId: centerNoteId)
        }

        var visited = Set<UUID>()
        var roots: [UUID] = []
        var treeChildren: [UUID: [UUID]] = [:]

        func bfsFrom(_ root: UUID) {
            guard visited.insert(root).inserted else { return }
            roots.append(root)
            var q: [UUID] = [root]
            var h = 0
            while h < q.count {
                let u = q[h]
                h += 1
                let nextList = (dagOut[u] ?? []).sorted {
                    Self.canonicalSortBefore(nodeById[$0], nodeById[$1], centerNoteId: centerNoteId)
                }
                for v in nextList where visited.insert(v).inserted {
                    treeChildren[u, default: []].append(v)
                    q.append(v)
                }
            }
        }

        for r in candidateRoots {
            bfsFrom(r)
        }
        for id in dfsOrder where !visited.contains(id) {
            bfsFrom(id)
        }

        return (roots, treeChildren)
    }

    // MARK: - Structure 1, 2, 3: Sugiyama Layered Flow (LR, RL, TB)

    private mutating func computeLayeredSugiyama(
        connectedNodes: [GraphNode],
        sortedOrphans: [GraphNode],
        dfsOrder: [UUID],
        dagOut: [UUID: [UUID]],
        dagIn: [UUID: [UUID]],
        nodeById: [UUID: GraphNode],
        centerNoteId: UUID?
    ) -> [UUID: (layer: Int, order: Int, count: Int, code: String)] {
        var inDeg: [UUID: Int] = [:]
        for node in connectedNodes {
            inDeg[node.id] = dagIn[node.id]?.count ?? 0
        }
        var layerById: [UUID: Int] = [:]
        var queue = dfsOrder.filter { inDeg[$0, default: 0] == 0 }
        var head = 0
        for id in queue { layerById[id] = 0 }

        while head < queue.count {
            let u = queue[head]
            head += 1
            let uLayer = layerById[u] ?? 0
            for v in dagOut[u] ?? [] {
                layerById[v] = max(layerById[v] ?? 0, uLayer + 1)
                let remaining = (inDeg[v] ?? 1) - 1
                inDeg[v] = remaining
                if remaining == 0 {
                    queue.append(v)
                }
            }
        }

        for node in connectedNodes where layerById[node.id] == nil {
            layerById[node.id] = 0
        }

        var layers: [[UUID]] = []
        if !connectedNodes.isEmpty {
            let maxConnectedLayer = layerById.values.max() ?? 0
            layers = Array(repeating: [], count: maxConnectedLayer + 1)
            for node in connectedNodes {
                layers[layerById[node.id] ?? 0].append(node.id)
            }
            for r in layers.indices {
                layers[r].sort { Self.canonicalSortBefore(nodeById[$0], nodeById[$1], centerNoteId: centerNoteId) }
            }

            if layers.count > 1 {
                for sweep in 0..<4 {
                    if sweep % 2 == 0 {
                        for r in 1..<layers.count {
                            let prevRank = Dictionary(uniqueKeysWithValues: layers[r - 1].enumerated().map { ($0.element, Double($0.offset)) })
                            layers[r] = Self.sortLayerByBarycenter(
                                layers[r],
                                neighborProvider: { dagIn[$0] ?? [] },
                                referenceRanks: prevRank,
                                nodeById: nodeById,
                                centerNoteId: centerNoteId
                            )
                        }
                    } else {
                        for r in stride(from: layers.count - 2, through: 0, by: -1) {
                            let nextRank = Dictionary(uniqueKeysWithValues: layers[r + 1].enumerated().map { ($0.element, Double($0.offset)) })
                            layers[r] = Self.sortLayerByBarycenter(
                                layers[r],
                                neighborProvider: { dagOut[$0] ?? [] },
                                referenceRanks: nextRank,
                                nodeById: nodeById,
                                centerNoteId: centerNoteId
                            )
                        }
                    }
                }
            }
        }

        if !sortedOrphans.isEmpty {
            let maxPerSlice = 4
            var chunkStart = 0
            while chunkStart < sortedOrphans.count {
                let chunkEnd = min(sortedOrphans.count, chunkStart + maxPerSlice)
                layers.append(sortedOrphans[chunkStart..<chunkEnd].map(\.id))
                chunkStart = chunkEnd
            }
        }

        layerCount = layers.count

        let centerX = bounds.width * 0.5
        let centerY = bounds.height * 0.5
        let cardW = metrics.cardSize.width
        let cardH = metrics.cardSize.height

        var rankInfoById: [UUID: (layer: Int, order: Int, count: Int, code: String)] = [:]
        var runningCode = 1

        switch direction {
        case .leftToRight:
            let stepX = cardW + metrics.layerGap
            let stepY = cardH + metrics.siblingGap
            let totalW = CGFloat(max(0, layers.count - 1)) * stepX
            let startX = centerX - totalW * 0.5

            for (layerIdx, layerIds) in layers.enumerated() {
                let x = startX + CGFloat(layerIdx) * stepX
                let totalH = CGFloat(max(0, layerIds.count - 1)) * stepY
                let startY = centerY - totalH * 0.5
                for (orderIdx, id) in layerIds.enumerated() {
                    targets[id] = CGPoint(x: x, y: startY + CGFloat(orderIdx) * stepY)
                    branchSides[id] = layerIdx == 0 ? 0 : 1
                    rankInfoById[id] = (layerIdx, orderIdx, layerIds.count, "N\(runningCode)")
                    runningCode += 1
                }
            }

        case .rightToLeft:
            let stepX = cardW + metrics.layerGap
            let stepY = cardH + metrics.siblingGap
            let totalW = CGFloat(max(0, layers.count - 1)) * stepX
            let startX = centerX + totalW * 0.5

            for (layerIdx, layerIds) in layers.enumerated() {
                let x = startX - CGFloat(layerIdx) * stepX
                let totalH = CGFloat(max(0, layerIds.count - 1)) * stepY
                let startY = centerY - totalH * 0.5
                for (orderIdx, id) in layerIds.enumerated() {
                    targets[id] = CGPoint(x: x, y: startY + CGFloat(orderIdx) * stepY)
                    branchSides[id] = layerIdx == 0 ? 0 : -1
                    rankInfoById[id] = (layerIdx, orderIdx, layerIds.count, "N\(runningCode)")
                    runningCode += 1
                }
            }

        case .topToBottom:
            let stepY = cardH + metrics.layerGap
            let stepX = cardW + metrics.siblingGap
            let totalH = CGFloat(max(0, layers.count - 1)) * stepY
            let startY = centerY - totalH * 0.5

            for (layerIdx, layerIds) in layers.enumerated() {
                let y = startY + CGFloat(layerIdx) * stepY
                let totalW = CGFloat(max(0, layerIds.count - 1)) * stepX
                let startX = centerX - totalW * 0.5
                for (orderIdx, id) in layerIds.enumerated() {
                    targets[id] = CGPoint(x: startX + CGFloat(orderIdx) * stepX, y: y)
                    branchSides[id] = 0
                    rankInfoById[id] = (layerIdx, orderIdx, layerIds.count, "N\(runningCode)")
                    runningCode += 1
                }
            }

        case .bottomToTop:
            let stepY = cardH + metrics.layerGap
            let stepX = cardW + metrics.siblingGap
            let totalH = CGFloat(max(0, layers.count - 1)) * stepY
            let startY = centerY + totalH * 0.5

            for (layerIdx, layerIds) in layers.enumerated() {
                let y = startY - CGFloat(layerIdx) * stepY
                let totalW = CGFloat(max(0, layerIds.count - 1)) * stepX
                let startX = centerX - totalW * 0.5
                for (orderIdx, id) in layerIds.enumerated() {
                    targets[id] = CGPoint(x: startX + CGFloat(orderIdx) * stepX, y: y)
                    branchSides[id] = layerIdx == 0 ? 0 : -1
                    rankInfoById[id] = (layerIdx, orderIdx, layerIds.count, "N\(runningCode)")
                    runningCode += 1
                }
            }

        default:
            break
        }

        return rankInfoById
    }

    // MARK: - Rainbow Branch Color Index Propagation

    private mutating func assignBranchColorIndices(
        roots: [UUID],
        children: [UUID: [UUID]],
        sortedOrphans: [GraphNode]
    ) {
        var nextBranchSlot = 0
        func propagate(_ id: UUID, slot: Int) {
            branchColorIndices[id] = slot
            for child in children[id] ?? [] {
                propagate(child, slot: slot)
            }
        }
        for (rootIdx, rootId) in roots.enumerated() {
            branchColorIndices[rootId] = rootIdx
            for child in children[rootId] ?? [] {
                propagate(child, slot: nextBranchSlot)
                nextBranchSlot += 1
            }
        }
        for orphan in sortedOrphans {
            branchColorIndices[orphan.id] = nextBranchSlot
            nextBranchSlot += 1
        }
    }

    // MARK: - Structure 8: Xmind Brace Map (Curly-Brace `{` Hierarchical Expansion)

    private mutating func computeBraceMap(
        roots: [UUID],
        children: [UUID: [UUID]],
        sortedOrphans: [GraphNode]
    ) -> [UUID: (layer: Int, order: Int, count: Int, code: String)] {
        let stepX = metrics.cardSize.width + metrics.layerGap
        let stepY = metrics.cardSize.height + metrics.siblingGap
        let centerX = bounds.width * 0.5
        let centerY = bounds.height * 0.5

        var unitCache: [UUID: Int] = [:]
        func subtreeUnits(_ id: UUID) -> Int {
            if let cached = unitCache[id] { return cached }
            let kids = children[id] ?? []
            let total = kids.isEmpty ? 1 : kids.reduce(0) { $0 + subtreeUnits($1) }
            unitCache[id] = total
            return total
        }

        var rankInfoById: [UUID: (layer: Int, order: Int, count: Int, code: String)] = [:]
        var runningCode = 1
        var maxDepthSeen = 0

        let totalRootUnits = roots.reduce(0) { $0 + subtreeUnits($1) }
        var maxUsedY: CGFloat = centerY - CGFloat(max(1, totalRootUnits)) * stepY * 0.5
        let startX = centerX - stepX * 0.6

        func placeBraceSubtree(_ id: UUID, x: CGFloat, topY: CGFloat, depth: Int, order: Int, siblingCount: Int) {
            maxDepthSeen = max(maxDepthSeen, depth)
            let units = subtreeUnits(id)
            let spanH = CGFloat(units) * stepY
            let nodeY = topY + spanH * 0.5
            targets[id] = CGPoint(x: x, y: nodeY)
            branchSides[id] = depth == 0 ? 0 : 1
            rankInfoById[id] = (depth, order, siblingCount, "N\(runningCode)")
            runningCode += 1
            maxUsedY = max(maxUsedY, nodeY + metrics.cardSize.height * 0.5)

            let kids = children[id] ?? []
            var cursorY = topY
            for (idx, childId) in kids.enumerated() {
                let u = subtreeUnits(childId)
                placeBraceSubtree(childId, x: x + stepX, topY: cursorY, depth: depth + 1, order: idx, siblingCount: kids.count)
                cursorY += CGFloat(u) * stepY
            }
        }

        var cursorRootY = centerY - CGFloat(max(1, totalRootUnits)) * stepY * 0.5
        for (rIdx, rootId) in roots.enumerated() {
            let u = subtreeUnits(rootId)
            placeBraceSubtree(rootId, x: startX, topY: cursorRootY, depth: 0, order: rIdx, siblingCount: roots.count)
            cursorRootY += CGFloat(u) * stepY + metrics.siblingGap
        }

        if !sortedOrphans.isEmpty {
            placeTrailingGrid(
                nodeIds: sortedOrphans.map(\.id),
                belowY: roots.isEmpty ? (centerY - metrics.cardSize.height * 0.5) : (maxUsedY + metrics.siblingGap + 36),
                centerX: centerX,
                rankInfoById: &rankInfoById,
                runningCode: &runningCode
            )
        }

        layerCount = max(1, maxDepthSeen + 1)
        return rankInfoById
    }

    // MARK: - Structure 9: Xmind Matrix Grid (Structured Branch Columns)

    private mutating func computeMatrixGrid(
        roots: [UUID],
        children: [UUID: [UUID]],
        sortedOrphans: [GraphNode]
    ) -> [UUID: (layer: Int, order: Int, count: Int, code: String)] {
        let cardW = metrics.cardSize.width
        let cardH = metrics.cardSize.height
        let colStepX = cardW + 48.0
        let rowStepY = cardH + metrics.siblingGap
        let centerX = bounds.width * 0.5
        let centerY = bounds.height * 0.5

        // Build clean matrix columns: root header row + branch columns below!
        var columns: [[(id: UUID, depth: Int)]] = []

        func collectFlat(_ root: UUID, depth: Int) -> [(UUID, Int)] {
            var res: [(UUID, Int)] = [(root, depth)]
            for c in children[root] ?? [] {
                res.append(contentsOf: collectFlat(c, depth: depth + 1))
            }
            return res
        }

        var rankInfoById: [UUID: (layer: Int, order: Int, count: Int, code: String)] = [:]
        var runningCode = 1

        if let primaryRoot = roots.first, let kids = children[primaryRoot], !kids.isEmpty {
            for kid in kids {
                columns.append(collectFlat(kid, depth: 1))
            }
            for extraRoot in roots.dropFirst() {
                columns.append(collectFlat(extraRoot, depth: 0))
            }
            if !sortedOrphans.isEmpty {
                columns.append(sortedOrphans.map { ($0.id, 0) })
            }

            let totalW = CGFloat(max(0, columns.count - 1)) * colStepX
            let startX = centerX - totalW * 0.5
            let maxRows = columns.map(\.count).max() ?? 1
            let totalH = CGFloat(maxRows) * rowStepY
            let rootY = centerY - totalH * 0.5

            targets[primaryRoot] = CGPoint(x: centerX, y: rootY)
            branchSides[primaryRoot] = 0
            rankInfoById[primaryRoot] = (0, 0, 1, "N\(runningCode)")
            runningCode += 1

            for (colIdx, colItems) in columns.enumerated() {
                let x = startX + CGFloat(colIdx) * colStepX
                for (rowIdx, item) in colItems.enumerated() {
                    let y = rootY + CGFloat(rowIdx + 1) * rowStepY + 18.0
                    targets[item.id] = CGPoint(x: x, y: y)
                    branchSides[item.id] = 0
                    rankInfoById[item.id] = (item.depth, rowIdx, colItems.count, "N\(runningCode)")
                    runningCode += 1
                }
            }
            layerCount = max(1, maxRows + 1)
        } else {
            let allIds = roots + sortedOrphans.map(\.id)
            placeTrailingGrid(
                nodeIds: allIds,
                belowY: centerY - cardH * 0.5,
                centerX: centerX,
                rankInfoById: &rankInfoById,
                runningCode: &runningCode
            )
            layerCount = 1
        }
        return rankInfoById
    }

    // MARK: - Structure 4: Xmind Balanced Mind Map (Central Root + Left & Right Branches)

    private mutating func computeBalancedMindMap(
        roots: [UUID],
        children: [UUID: [UUID]],
        sortedOrphans: [GraphNode]
    ) -> [UUID: (layer: Int, order: Int, count: Int, code: String)] {
        let centerX = bounds.width * 0.5
        let centerY = bounds.height * 0.5
        let stepX = metrics.cardSize.width + metrics.layerGap
        let stepY = metrics.cardSize.height + metrics.siblingGap

        var unitCache: [UUID: Int] = [:]
        func subtreeUnits(_ id: UUID) -> Int {
            if let cached = unitCache[id] { return cached }
            let kids = children[id] ?? []
            let total = kids.isEmpty ? 1 : kids.reduce(0) { $0 + subtreeUnits($1) }
            unitCache[id] = total
            return total
        }

        var rankInfoById: [UUID: (layer: Int, order: Int, count: Int, code: String)] = [:]
        var runningCode = 1
        var maxDepthSeen = 0
        var maxUsedY: CGFloat = centerY + metrics.cardSize.height * 0.5

        func placeSubtree(_ id: UUID, x: CGFloat, topY: CGFloat, depth: Int, order: Int, siblingCount: Int, side: Int) {
            maxDepthSeen = max(maxDepthSeen, depth)
            let units = subtreeUnits(id)
            let spanH = CGFloat(units) * stepY
            let nodeY = topY + spanH * 0.5
            targets[id] = CGPoint(x: x, y: nodeY)
            branchSides[id] = side
            rankInfoById[id] = (depth, order, siblingCount, "N\(runningCode)")
            runningCode += 1
            maxUsedY = max(maxUsedY, nodeY + metrics.cardSize.height * 0.5)

            let kids = children[id] ?? []
            var cursorY = topY
            for (idx, childId) in kids.enumerated() {
                let childUnits = subtreeUnits(childId)
                placeSubtree(
                    childId,
                    x: x + CGFloat(side) * stepX,
                    topY: cursorY,
                    depth: depth + 1,
                    order: idx,
                    siblingCount: kids.count,
                    side: side
                )
                cursorY += CGFloat(childUnits) * stepY
            }
        }

        if let primaryRoot = roots.first {
            targets[primaryRoot] = CGPoint(x: centerX, y: centerY)
            branchSides[primaryRoot] = 0
            rankInfoById[primaryRoot] = (0, 0, 1, "N\(runningCode)")
            runningCode += 1

            let directKids = children[primaryRoot] ?? []
            var rightKids: [UUID] = []
            var leftKids: [UUID] = []
            var rightLoad = 0
            var leftLoad = 0

            for childId in directKids {
                let weight = subtreeUnits(childId)
                if rightLoad <= leftLoad {
                    rightKids.append(childId)
                    rightLoad += weight
                } else {
                    leftKids.append(childId)
                    leftLoad += weight
                }
            }

            if !rightKids.isEmpty {
                let totalH = CGFloat(rightLoad) * stepY
                var cursorY = centerY - totalH * 0.5
                for (idx, childId) in rightKids.enumerated() {
                    let u = subtreeUnits(childId)
                    placeSubtree(childId, x: centerX + stepX, topY: cursorY, depth: 1, order: idx, siblingCount: rightKids.count, side: 1)
                    cursorY += CGFloat(u) * stepY
                }
            }

            if !leftKids.isEmpty {
                let totalH = CGFloat(leftLoad) * stepY
                var cursorY = centerY - totalH * 0.5
                for (idx, childId) in leftKids.enumerated() {
                    let u = subtreeUnits(childId)
                    placeSubtree(childId, x: centerX - stepX, topY: cursorY, depth: 1, order: idx, siblingCount: leftKids.count, side: -1)
                    cursorY += CGFloat(u) * stepY
                }
            }

            // Secondary disconnected trees sit neatly below the primary mind map
            for extraRoot in roots.dropFirst() {
                let units = subtreeUnits(extraRoot)
                let startTopY = maxUsedY + metrics.siblingGap + 36
                placeSubtree(extraRoot, x: centerX, topY: startTopY, depth: 0, order: 0, siblingCount: 1, side: 1)
                maxUsedY = max(maxUsedY, startTopY + CGFloat(units) * stepY)
            }
        }

        // Pack unlinked orphans neatly below (or centered in balanced rows if no connected nodes exist)
        if !sortedOrphans.isEmpty {
            let perRow = max(2, min(4, Int(ceil(sqrt(Double(sortedOrphans.count))))))
            let baseY = roots.isEmpty ? centerY : (maxUsedY + metrics.cardSize.height * 0.5 + metrics.siblingGap + 40)
            let rowCount = Int(ceil(Double(sortedOrphans.count) / Double(perRow)))
            let orphanStartY = roots.isEmpty ? (baseY - CGFloat(max(0, rowCount - 1)) * stepY * 0.5) : baseY

            for (idx, orphan) in sortedOrphans.enumerated() {
                let row = idx / perRow
                let col = idx % perRow
                let itemsInRow = min(perRow, sortedOrphans.count - row * perRow)
                let rowW = CGFloat(max(0, itemsInRow - 1)) * stepX
                let x = centerX - rowW * 0.5 + CGFloat(col) * stepX
                let y = orphanStartY + CGFloat(row) * stepY
                targets[orphan.id] = CGPoint(x: x, y: y)
                branchSides[orphan.id] = x >= centerX ? 1 : -1
                rankInfoById[orphan.id] = (0, idx, sortedOrphans.count, "N\(runningCode)")
                runningCode += 1
            }
        }

        layerCount = max(1, maxDepthSeen + 1)
        return rankInfoById
    }

    // MARK: - Structure 5: Xmind Tree Chart (Indented Vertical Trunk)

    private mutating func computeTreeChart(
        roots: [UUID],
        children: [UUID: [UUID]],
        sortedOrphans: [GraphNode]
    ) -> [UUID: (layer: Int, order: Int, count: Int, code: String)] {
        let cardW = metrics.cardSize.width
        let stepY = metrics.cardSize.height + metrics.siblingGap
        let indentX = round(cardW * 0.44 + 28)

        var entries: [(id: UUID, depth: Int, row: Int, order: Int, siblingCount: Int)] = []
        var nextRow = 0

        func traverse(_ id: UUID, depth: Int, order: Int, siblingCount: Int) {
            entries.append((id, depth, nextRow, order, siblingCount))
            nextRow += 1
            let kids = children[id] ?? []
            for (idx, childId) in kids.enumerated() {
                traverse(childId, depth: depth + 1, order: idx, siblingCount: kids.count)
            }
        }

        for (rIdx, rootId) in roots.enumerated() {
            traverse(rootId, depth: 0, order: rIdx, siblingCount: roots.count)
        }
        for (oIdx, orphan) in sortedOrphans.enumerated() {
            entries.append((orphan.id, 0, nextRow, oIdx, sortedOrphans.count))
            nextRow += 1
        }

        let maxDepth = entries.map(\.depth).max() ?? 0
        let totalRows = max(1, nextRow)
        let totalW = CGFloat(maxDepth) * indentX
        let totalH = CGFloat(totalRows - 1) * stepY
        let startX = bounds.width * 0.5 - totalW * 0.5
        let startY = bounds.height * 0.5 - totalH * 0.5

        var rankInfoById: [UUID: (layer: Int, order: Int, count: Int, code: String)] = [:]
        var runningCode = 1

        for entry in entries {
            let x = startX + CGFloat(entry.depth) * indentX
            let y = startY + CGFloat(entry.row) * stepY
            targets[entry.id] = CGPoint(x: x, y: y)
            branchSides[entry.id] = entry.depth == 0 ? 0 : 1
            rankInfoById[entry.id] = (entry.depth, entry.order, entry.siblingCount, "N\(runningCode)")
            runningCode += 1
        }

        layerCount = max(1, maxDepth + 1)
        return rankInfoById
    }

    // MARK: - Structure 6: Xmind Fishbone (Ishikawa) Diagram

    private mutating func computeFishbone(
        roots: [UUID],
        children: [UUID: [UUID]],
        sortedOrphans: [GraphNode]
    ) -> [UUID: (layer: Int, order: Int, count: Int, code: String)] {
        let cardW = metrics.cardSize.width
        let cardH = metrics.cardSize.height
        let stepY = cardH + metrics.siblingGap
        let ribSlant: CGFloat = 34.0
        let spineClearance: CGFloat = cardH * 0.5 + 74.0
        let ribGapX: CGFloat = 68.0
        let spineY = bounds.height * 0.5

        var rankInfoById: [UUID: (layer: Int, order: Int, count: Int, code: String)] = [:]
        var runningCode = 1

        // Helper: collect all nodes in a rib's subtree in pre-order DFS
        func collectSubtree(_ root: UUID) -> [(id: UUID, depth: Int)] {
            var list: [(UUID, Int)] = []
            func dfs(_ u: UUID, d: Int) {
                list.append((u, d))
                for c in children[u] ?? [] {
                    dfs(c, d: d + 1)
                }
            }
            dfs(root, d: 1)
            return list
        }

        var maxBottomY = spineY + cardH * 0.5
        var minSpineX = bounds.width * 0.5 - cardW
        var headLeftX = bounds.width * 0.5

        if let headId = roots.first {
            let ribs = children[headId] ?? []
            var topRibs: [[(id: UUID, depth: Int)]] = []
            var bottomRibs: [[(id: UUID, depth: Int)]] = []
            for (idx, ribRoot) in ribs.enumerated() {
                let items = collectSubtree(ribRoot)
                if idx % 2 == 0 {
                    topRibs.append(items)
                } else {
                    bottomRibs.append(items)
                }
            }

            // Compute rib anchor X coordinates leftward from the Fish Head with guaranteed disjoint X spans per half
            let headX = bounds.width * 0.72
            headLeftX = headX - cardW * 0.5
            targets[headId] = CGPoint(x: headX, y: spineY)
            branchSides[headId] = 0
            rankInfoById[headId] = (0, 0, 1, "N\(runningCode)")
            runningCode += 1

            var spineAnchors: [CGPoint] = []
            var topCursorRightEdge = headLeftX - 76.0
            var bottomCursorRightEdge = headLeftX - 136.0

            for (rIdx, ribItems) in topRibs.enumerated() {
                let ribBaseX = topCursorRightEdge - cardW * 0.5
                let ribSpineAnchorX = min(headLeftX - 24.0, ribBaseX + cardW * 0.35 + 24.0)
                spineAnchors.append(CGPoint(x: ribSpineAnchorX, y: spineY))

                var leftmostEdge = ribBaseX - cardW * 0.5
                for (k, item) in ribItems.enumerated() {
                    let x = ribBaseX - CGFloat(k) * ribSlant
                    let y = spineY - spineClearance - CGFloat(k) * stepY
                    targets[item.id] = CGPoint(x: x, y: y)
                    branchSides[item.id] = -1
                    rankInfoById[item.id] = (item.depth, rIdx, topRibs.count, "N\(runningCode)")
                    runningCode += 1
                    leftmostEdge = min(leftmostEdge, x - cardW * 0.5)
                }
                minSpineX = min(minSpineX, leftmostEdge - 36.0)
                topCursorRightEdge = leftmostEdge - ribGapX
            }

            for (rIdx, ribItems) in bottomRibs.enumerated() {
                let ribBaseX = bottomCursorRightEdge - cardW * 0.5
                let ribSpineAnchorX = min(headLeftX - 24.0, ribBaseX + cardW * 0.35 + 24.0)
                spineAnchors.append(CGPoint(x: ribSpineAnchorX, y: spineY))

                var leftmostEdge = ribBaseX - cardW * 0.5
                for (k, item) in ribItems.enumerated() {
                    let x = ribBaseX - CGFloat(k) * ribSlant
                    let y = spineY + spineClearance + CGFloat(k) * stepY
                    targets[item.id] = CGPoint(x: x, y: y)
                    branchSides[item.id] = 1
                    rankInfoById[item.id] = (item.depth, rIdx, bottomRibs.count, "N\(runningCode)")
                    runningCode += 1
                    leftmostEdge = min(leftmostEdge, x - cardW * 0.5)
                    maxBottomY = max(maxBottomY, y + cardH * 0.5)
                }
                minSpineX = min(minSpineX, leftmostEdge - 36.0)
                bottomCursorRightEdge = leftmostEdge - ribGapX
            }

            let spineStart = CGPoint(x: min(minSpineX, headLeftX - 180.0), y: spineY)
            let spineEnd = CGPoint(x: headLeftX, y: spineY)
            structuralGuide = DiagramStructuralGuide(
                kind: .fishboneSpine,
                startPoint: spineStart,
                endPoint: spineEnd,
                anchorPoints: spineAnchors.sorted { $0.x < $1.x }
            )

            // Secondary disconnected trees sit cleanly below the fishbone
            var trailingNodes: [UUID] = []
            for extraRoot in roots.dropFirst() {
                trailingNodes.append(contentsOf: collectSubtree(extraRoot).map(\.id))
            }
            trailingNodes.append(contentsOf: sortedOrphans.map(\.id))
            placeTrailingGrid(
                nodeIds: trailingNodes,
                belowY: maxBottomY + metrics.siblingGap + 48,
                centerX: (spineStart.x + headX) * 0.5,
                rankInfoById: &rankInfoById,
                runningCode: &runningCode
            )
        } else {
            placeTrailingGrid(
                nodeIds: sortedOrphans.map(\.id),
                belowY: spineY - cardH * 0.5,
                centerX: bounds.width * 0.5,
                rankInfoById: &rankInfoById,
                runningCode: &runningCode
            )
        }

        layerCount = max(1, (rankInfoById.values.map(\.layer).max() ?? 0) + 1)
        return rankInfoById
    }

    // MARK: - Structure 7: Xmind Horizontal Timeline

    private mutating func computeTimeline(
        roots: [UUID],
        children: [UUID: [UUID]],
        sortedOrphans: [GraphNode]
    ) -> [UUID: (layer: Int, order: Int, count: Int, code: String)] {
        let cardW = metrics.cardSize.width
        let cardH = metrics.cardSize.height
        let stepX = cardW + 64.0
        let stepY = cardH + metrics.siblingGap
        let axisY = bounds.height * 0.5
        let axisOffset = cardH * 0.5 + 64.0

        // Build ordered timeline milestones: if a single root fans out to children (like Root -> A, B, C),
        // treat [Root, A, B, C] or longest chain cleanly so every connected node gets a clear milestone or sub-card!
        struct MilestoneColumn {
            let mainId: UUID
            let depth: Int
            let subItems: [(id: UUID, depth: Int)]
        }

        var columns: [MilestoneColumn] = []
        var placed = Set<UUID>()

        func collectDesc(_ u: UUID, baseDepth: Int) -> [(UUID, Int)] {
            var list: [(UUID, Int)] = []
            func dfs(_ curr: UUID, d: Int) {
                for c in children[curr] ?? [] where placed.insert(c).inserted {
                    list.append((c, d))
                    dfs(c, d: d + 1)
                }
            }
            dfs(u, d: baseDepth)
            return list
        }

        for rootId in roots where placed.insert(rootId).inserted {
            let directKids = children[rootId] ?? []
            if directKids.count >= 2 {
                // Root acts as timeline start milestone; each direct child becomes a subsequent milestone with its own sub-stack
                columns.append(MilestoneColumn(mainId: rootId, depth: 0, subItems: []))
                for childId in directKids where placed.insert(childId).inserted {
                    let subs = collectDesc(childId, baseDepth: 2)
                    columns.append(MilestoneColumn(mainId: childId, depth: 1, subItems: subs))
                }
            } else {
                // Linear or branching chain: follow primary spine horizontally, stacking side branches vertically
                var curr: UUID? = rootId
                var depth = 0
                while let u = curr {
                    let kids = (children[u] ?? []).filter { !placed.contains($0) }
                    let nextOnSpine = kids.first
                    var sideSubs: [(UUID, Int)] = []
                    for extra in kids.dropFirst() where placed.insert(extra).inserted {
                        sideSubs.append((extra, depth + 1))
                        sideSubs.append(contentsOf: collectDesc(extra, baseDepth: depth + 2))
                    }
                    columns.append(MilestoneColumn(mainId: u, depth: depth, subItems: sideSubs))
                    if let nextOnSpine, placed.insert(nextOnSpine).inserted {
                        curr = nextOnSpine
                        depth += 1
                    } else {
                        curr = nil
                    }
                }
            }
        }

        for orphan in sortedOrphans where placed.insert(orphan.id).inserted {
            columns.append(MilestoneColumn(mainId: orphan.id, depth: 0, subItems: []))
        }

        let totalW = CGFloat(max(0, columns.count - 1)) * stepX
        let startX = bounds.width * 0.5 - totalW * 0.5

        var rankInfoById: [UUID: (layer: Int, order: Int, count: Int, code: String)] = [:]
        var runningCode = 1
        var railAnchors: [CGPoint] = []

        for (colIdx, col) in columns.enumerated() {
            let x = startX + CGFloat(colIdx) * stepX
            let side = (colIdx % 2 == 0) ? -1 : 1
            let mainY = axisY + CGFloat(side) * axisOffset
            targets[col.mainId] = CGPoint(x: x, y: mainY)
            branchSides[col.mainId] = side
            rankInfoById[col.mainId] = (col.depth, colIdx, columns.count, "N\(runningCode)")
            runningCode += 1
            railAnchors.append(CGPoint(x: x, y: axisY))

            for (subIdx, sub) in col.subItems.enumerated() {
                let subY = mainY + CGFloat(side) * CGFloat(subIdx + 1) * stepY
                targets[sub.id] = CGPoint(x: x, y: subY)
                branchSides[sub.id] = side
                rankInfoById[sub.id] = (sub.depth, subIdx, col.subItems.count, "N\(runningCode)")
                runningCode += 1
            }
        }

        if !columns.isEmpty {
            let railStart = CGPoint(x: startX - cardW * 0.45, y: axisY)
            let railEnd = CGPoint(x: startX + totalW + cardW * 0.45, y: axisY)
            structuralGuide = DiagramStructuralGuide(
                kind: .timelineRail,
                startPoint: railStart,
                endPoint: railEnd,
                anchorPoints: railAnchors
            )
        }

        layerCount = max(1, columns.count)
        return rankInfoById
    }

    private mutating func placeTrailingGrid(
        nodeIds: [UUID],
        belowY: CGFloat,
        centerX: CGFloat,
        rankInfoById: inout [UUID: (layer: Int, order: Int, count: Int, code: String)],
        runningCode: inout Int
    ) {
        guard !nodeIds.isEmpty else { return }
        let stepX = metrics.cardSize.width + metrics.layerGap * 0.65
        let stepY = metrics.cardSize.height + metrics.siblingGap
        let perRow = max(2, min(4, Int(ceil(sqrt(Double(nodeIds.count))))))

        for (idx, id) in nodeIds.enumerated() {
            let row = idx / perRow
            let col = idx % perRow
            let itemsInRow = min(perRow, nodeIds.count - row * perRow)
            let rowW = CGFloat(max(0, itemsInRow - 1)) * stepX
            let x = centerX - rowW * 0.5 + CGFloat(col) * stepX
            let y = belowY + metrics.cardSize.height * 0.5 + CGFloat(row) * stepY
            targets[id] = CGPoint(x: x, y: y)
            branchSides[id] = 0
            rankInfoById[id] = (0, idx, nodeIds.count, "N\(runningCode)")
            runningCode += 1
        }
    }

    private static func sortLayerByBarycenter(
        _ ids: [UUID],
        neighborProvider: (UUID) -> [UUID],
        referenceRanks: [UUID: Double],
        nodeById: [UUID: GraphNode],
        centerNoteId: UUID?
    ) -> [UUID] {
        var scoreById: [UUID: Double] = [:]
        scoreById.reserveCapacity(ids.count)
        for (currentIdx, id) in ids.enumerated() {
            let ranks = neighborProvider(id).compactMap { referenceRanks[$0] }
            if !ranks.isEmpty {
                scoreById[id] = ranks.reduce(0, +) / Double(ranks.count)
            } else {
                scoreById[id] = Double(currentIdx) + 0.0001
            }
        }
        return ids.sorted { lhs, rhs in
            let lScore = scoreById[lhs] ?? 0
            let rScore = scoreById[rhs] ?? 0
            if abs(lScore - rScore) > 1e-6 {
                return lScore < rScore
            }
            return canonicalSortBefore(nodeById[lhs], nodeById[rhs], centerNoteId: centerNoteId)
        }
    }

    private static func canonicalSortBefore(
        _ lhs: GraphNode?,
        _ rhs: GraphNode?,
        centerNoteId: UUID?
    ) -> Bool {
        guard let lhs, let rhs else { return lhs != nil }
        if lhs.id == centerNoteId && rhs.id != centerNoteId { return true }
        if rhs.id == centerNoteId && lhs.id != centerNoteId { return false }
        let folderCmp = lhs.folderName.localizedCaseInsensitiveCompare(rhs.folderName)
        if folderCmp != .orderedSame { return folderCmp == .orderedAscending }
        if lhs.degree != rhs.degree { return lhs.degree > rhs.degree }
        let titleCmp = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
        if titleCmp != .orderedSame { return titleCmp == .orderedAscending }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func sanitizedSize(_ size: CGSize) -> CGSize {
        let w = (size.width.isFinite && size.width > 40) ? size.width : 1000
        let h = (size.height.isFinite && size.height > 40) ? size.height : 700
        return CGSize(width: w, height: h)
    }
}

// MARK: - Multi-Structure Connector Router (Orthogonal, Xmind Smooth Bézier, Fishbone Ribs, Timeline Stems)

/// Fully routed diagram connector ready for Canvas drawing & port rendering.
public struct RoutedDiagramEdge: Identifiable, Equatable, Sendable {
    public let id: String
    public let edge: GraphEdge
    public let sourcePort: CGPoint
    public let targetPort: CGPoint
    public let sourceSide: DiagramPortSide
    public let targetSide: DiagramPortSide
    public let waypoints: [CGPoint]
    public let labelAnchor: CGPoint
    public let labelText: String
    public let isBackEdge: Bool
    public let isDashed: Bool
    public let curveStyle: DiagramConnectorCurveStyle

    public init(
        id: String,
        edge: GraphEdge,
        sourcePort: CGPoint,
        targetPort: CGPoint,
        sourceSide: DiagramPortSide,
        targetSide: DiagramPortSide,
        waypoints: [CGPoint],
        labelAnchor: CGPoint,
        labelText: String,
        isBackEdge: Bool,
        isDashed: Bool,
        curveStyle: DiagramConnectorCurveStyle = .orthogonal
    ) {
        self.id = id
        self.edge = edge
        self.sourcePort = sourcePort
        self.targetPort = targetPort
        self.sourceSide = sourceSide
        self.targetSide = targetSide
        self.waypoints = waypoints
        self.labelAnchor = labelAnchor
        self.labelText = labelText
        self.isBackEdge = isBackEdge
        self.isDashed = isDashed
        self.curveStyle = curveStyle
    }
}

/// Computes crisp Manhattan orthogonal polylines, Xmind smooth organic Bézier branches, Fishbone ribs, and Timeline stems.
public enum DiagramEdgeRouter {
    public static func routeEdges(
        graph: KnowledgeGraph,
        direction: DiagramFlowDirection,
        cardSize: CGSize,
        backEdgeIds: Set<String> = []
    ) -> [RoutedDiagramEdge] {
        guard !graph.edges.isEmpty, !graph.nodes.isEmpty else { return [] }

        let halfW = cardSize.width * 0.5
        let halfH = cardSize.height * 0.5
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })

        func cardRect(for node: GraphNode) -> CGRect {
            CGRect(
                x: node.position.x - halfW,
                y: node.position.y - halfH,
                width: cardSize.width,
                height: cardSize.height
            )
        }

        struct EdgeSlotInfo {
            let edge: GraphEdge
            let source: GraphNode
            let target: GraphNode
            let srcRect: CGRect
            let dstRect: CGRect
            let isForward: Bool
            let isBackEdge: Bool
        }

        var classified: [EdgeSlotInfo] = []
        classified.reserveCapacity(graph.edges.count)

        for edge in graph.edges {
            guard let source = nodeById[edge.sourceId],
                  let target = nodeById[edge.targetId],
                  source.id != target.id else {
                continue
            }
            let srcRect = cardRect(for: source)
            let dstRect = cardRect(for: target)
            let markedBack = backEdgeIds.contains(edge.id)
            let isForward: Bool
            switch direction {
            case .leftToRight:
                isForward = !markedBack && (srcRect.maxX + 18.0 < dstRect.minX)
            case .rightToLeft:
                isForward = !markedBack && (dstRect.maxX + 18.0 < srcRect.minX)
            case .topToBottom, .matrix:
                isForward = !markedBack && (srcRect.maxY + 18.0 < dstRect.minY)
            case .bottomToTop:
                isForward = !markedBack && (dstRect.maxY + 18.0 < srcRect.minY)
            case .mindMap:
                // In Mind Map, every non-cycle edge flows smoothly via organic Bézier regardless of angle
                isForward = !markedBack
            case .braceMap:
                isForward = !markedBack && (srcRect.maxX + 12.0 < dstRect.minX)
            case .treeChart:
                isForward = !markedBack && (dstRect.midY > srcRect.maxY + 6.0 && dstRect.minX > srcRect.minX + 16.0)
            case .fishbone:
                isForward = !markedBack
            case .timeline:
                isForward = !markedBack
            }
            classified.append(
                EdgeSlotInfo(
                    edge: edge,
                    source: source,
                    target: target,
                    srcRect: srcRect,
                    dstRect: dstRect,
                    isForward: isForward,
                    isBackEdge: markedBack || !isForward
                )
            )
        }

        // Group outgoing forward edges per node so multi-branch orthogonal elbows stagger cleanly.
        var forwardOutOrder: [UUID: [String]] = [:]
        for item in classified where item.isForward {
            forwardOutOrder[item.source.id, default: []].append(item.edge.id)
        }

        let slotByEdgeId = Dictionary(uniqueKeysWithValues: classified.map { ($0.edge.id, $0) })
        for (srcId, edgeIds) in forwardOutOrder {
            forwardOutOrder[srcId] = edgeIds.sorted { lhs, rhs in
                guard let a = slotByEdgeId[lhs], let b = slotByEdgeId[rhs] else { return lhs < rhs }
                switch direction {
                case .leftToRight, .rightToLeft, .mindMap, .braceMap, .treeChart:
                    if abs(a.target.position.y - b.target.position.y) > 0.5 {
                        return a.target.position.y < b.target.position.y
                    }
                case .topToBottom, .bottomToTop, .fishbone, .timeline, .matrix:
                    if abs(a.target.position.x - b.target.position.x) > 0.5 {
                        return a.target.position.x < b.target.position.x
                    }
                }
                return lhs < rhs
            }
        }

        let globalMaxY = graph.nodes.map { $0.position.y + halfH }.max() ?? halfH
        let globalMaxX = graph.nodes.map { $0.position.x + halfW }.max() ?? halfW

        var routed: [RoutedDiagramEdge] = []
        routed.reserveCapacity(classified.count)
        var bypassLaneCounter = 0

        for item in classified {
            let edge = item.edge
            let srcRect = item.srcRect
            let dstRect = item.dstRect

            let sourceSide: DiagramPortSide
            let targetSide: DiagramPortSide
            let sourcePort: CGPoint
            let targetPort: CGPoint
            let rawWaypoints: [CGPoint]
            let labelAnchor: CGPoint
            var curveStyle: DiagramConnectorCurveStyle = .orthogonal

            if item.isForward {
                let outList = forwardOutOrder[item.source.id] ?? [edge.id]
                let outIdx = outList.firstIndex(of: edge.id) ?? 0
                let outCount = max(1, outList.count)

                switch direction {
                case .leftToRight:
                    sourceSide = .right
                    targetSide = .left
                    sourcePort = CGPoint(x: srcRect.maxX, y: srcRect.midY)
                    targetPort = CGPoint(x: dstRect.minX, y: dstRect.midY)
                    let gapX = targetPort.x - sourcePort.x
                    let laneShift = Self.staggerOffset(index: outIdx, count: outCount, maxSpread: min(18.0, gapX * 0.22))
                    let midX = sourcePort.x + gapX * 0.5 + laneShift
                    if abs(sourcePort.y - targetPort.y) < 1.0 {
                        rawWaypoints = [sourcePort, targetPort]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: sourcePort.y)
                    } else {
                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: midX, y: sourcePort.y),
                            CGPoint(x: midX, y: targetPort.y),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: midX, y: (sourcePort.y + targetPort.y) * 0.5)
                    }

                case .rightToLeft:
                    sourceSide = .left
                    targetSide = .right
                    sourcePort = CGPoint(x: srcRect.minX, y: srcRect.midY)
                    targetPort = CGPoint(x: dstRect.maxX, y: dstRect.midY)
                    let gapX = sourcePort.x - targetPort.x
                    let laneShift = Self.staggerOffset(index: outIdx, count: outCount, maxSpread: min(18.0, gapX * 0.22))
                    let midX = sourcePort.x - gapX * 0.5 - laneShift
                    if abs(sourcePort.y - targetPort.y) < 1.0 {
                        rawWaypoints = [sourcePort, targetPort]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: sourcePort.y)
                    } else {
                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: midX, y: sourcePort.y),
                            CGPoint(x: midX, y: targetPort.y),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: midX, y: (sourcePort.y + targetPort.y) * 0.5)
                    }

                case .topToBottom, .matrix:
                    sourceSide = .bottom
                    targetSide = .top
                    sourcePort = CGPoint(x: srcRect.midX, y: srcRect.maxY)
                    targetPort = CGPoint(x: dstRect.midX, y: dstRect.minY)
                    let gapY = targetPort.y - sourcePort.y
                    let laneShift = Self.staggerOffset(index: outIdx, count: outCount, maxSpread: min(16.0, gapY * 0.22))
                    let midY = sourcePort.y + gapY * 0.5 + laneShift
                    if abs(sourcePort.x - targetPort.x) < 1.0 {
                        rawWaypoints = [sourcePort, targetPort]
                        labelAnchor = CGPoint(x: sourcePort.x, y: (sourcePort.y + targetPort.y) * 0.5)
                    } else {
                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: sourcePort.x, y: midY),
                            CGPoint(x: targetPort.x, y: midY),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: midY)
                    }

                case .bottomToTop:
                    sourceSide = .top
                    targetSide = .bottom
                    sourcePort = CGPoint(x: srcRect.midX, y: srcRect.minY)
                    targetPort = CGPoint(x: dstRect.midX, y: dstRect.maxY)
                    let gapY = sourcePort.y - targetPort.y
                    let laneShift = Self.staggerOffset(index: outIdx, count: outCount, maxSpread: min(16.0, gapY * 0.22))
                    let midY = sourcePort.y - gapY * 0.5 - laneShift
                    if abs(sourcePort.x - targetPort.x) < 1.0 {
                        rawWaypoints = [sourcePort, targetPort]
                        labelAnchor = CGPoint(x: sourcePort.x, y: (sourcePort.y + targetPort.y) * 0.5)
                    } else {
                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: sourcePort.x, y: midY),
                            CGPoint(x: targetPort.x, y: midY),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: midY)
                    }

                case .braceMap:
                    curveStyle = .curlyBrace
                    sourceSide = .right
                    targetSide = .left
                    sourcePort = CGPoint(x: srcRect.maxX, y: srcRect.midY)
                    targetPort = CGPoint(x: dstRect.minX, y: dstRect.midY)
                    let braceX = sourcePort.x + (targetPort.x - sourcePort.x) * 0.45
                    if abs(sourcePort.y - targetPort.y) < 1.0 {
                        rawWaypoints = [sourcePort, targetPort]
                        labelAnchor = CGPoint(x: braceX, y: sourcePort.y)
                    } else {
                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: braceX, y: sourcePort.y),
                            CGPoint(x: braceX, y: targetPort.y),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: braceX, y: (sourcePort.y + targetPort.y) * 0.5)
                    }

                case .mindMap:
                    curveStyle = .smoothBezier
                    let horizontalGapRight = dstRect.minX - srcRect.maxX
                    let horizontalGapLeft = srcRect.minX - dstRect.maxX
                    if horizontalGapRight >= 16.0 {
                        sourceSide = .right
                        targetSide = .left
                        sourcePort = CGPoint(x: srcRect.maxX, y: srcRect.midY)
                        targetPort = CGPoint(x: dstRect.minX, y: dstRect.midY)
                        let midX = (sourcePort.x + targetPort.x) * 0.5
                        if abs(sourcePort.y - targetPort.y) < 1.0 {
                            rawWaypoints = [sourcePort, targetPort]
                            labelAnchor = CGPoint(x: midX, y: sourcePort.y)
                        } else {
                            rawWaypoints = [
                                sourcePort,
                                CGPoint(x: midX, y: sourcePort.y),
                                CGPoint(x: midX, y: targetPort.y),
                                targetPort
                            ]
                            labelAnchor = CGPoint(x: midX, y: (sourcePort.y + targetPort.y) * 0.5)
                        }
                    } else if horizontalGapLeft >= 16.0 {
                        sourceSide = .left
                        targetSide = .right
                        sourcePort = CGPoint(x: srcRect.minX, y: srcRect.midY)
                        targetPort = CGPoint(x: dstRect.maxX, y: dstRect.midY)
                        let midX = (sourcePort.x + targetPort.x) * 0.5
                        if abs(sourcePort.y - targetPort.y) < 1.0 {
                            rawWaypoints = [sourcePort, targetPort]
                            labelAnchor = CGPoint(x: midX, y: sourcePort.y)
                        } else {
                            rawWaypoints = [
                                sourcePort,
                                CGPoint(x: midX, y: sourcePort.y),
                                CGPoint(x: midX, y: targetPort.y),
                                targetPort
                            ]
                            labelAnchor = CGPoint(x: midX, y: (sourcePort.y + targetPort.y) * 0.5)
                        }
                    } else {
                        // Cards are vertically stacked (e.g. during manual drag): route smoothly top↔bottom with zero ugly S-kink!
                        let targetBelow = item.target.position.y >= item.source.position.y
                        sourceSide = targetBelow ? .bottom : .top
                        targetSide = targetBelow ? .top : .bottom
                        sourcePort = CGPoint(x: srcRect.midX, y: targetBelow ? srcRect.maxY : srcRect.minY)
                        targetPort = CGPoint(x: dstRect.midX, y: targetBelow ? dstRect.minY : dstRect.maxY)
                        let midY = (sourcePort.y + targetPort.y) * 0.5
                        if abs(sourcePort.x - targetPort.x) < 1.0 {
                            rawWaypoints = [sourcePort, targetPort]
                            labelAnchor = CGPoint(x: sourcePort.x, y: midY)
                        } else {
                            rawWaypoints = [
                                sourcePort,
                                CGPoint(x: sourcePort.x, y: midY),
                                CGPoint(x: targetPort.x, y: midY),
                                targetPort
                            ]
                            labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: midY)
                        }
                    }

                case .treeChart:
                    sourceSide = .bottom
                    targetSide = .left
                    let trunkX = min(dstRect.minX - 18.0, srcRect.minX + 26.0)
                    sourcePort = CGPoint(x: max(srcRect.minX + 16.0, trunkX), y: srcRect.maxY)
                    targetPort = CGPoint(x: dstRect.minX, y: dstRect.midY)
                    rawWaypoints = [
                        sourcePort,
                        CGPoint(x: sourcePort.x, y: targetPort.y),
                        targetPort
                    ]
                    labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: targetPort.y)

                case .fishbone:
                    curveStyle = .polyline
                    let isFromHead = item.source.layerIndex == 0 && item.source.branchSide == 0
                    if isFromHead {
                        let isTopRib = item.target.position.y <= item.source.position.y
                        sourceSide = .left
                        targetSide = isTopRib ? .bottom : .top
                        let spineY = item.source.position.y
                        let anchorX = min(srcRect.minX - 24.0, item.target.position.x + cardSize.width * 0.35 + 24.0)
                        sourcePort = CGPoint(x: anchorX, y: spineY)
                        targetPort = CGPoint(x: dstRect.midX, y: isTopRib ? dstRect.maxY : dstRect.minY)
                        rawWaypoints = [sourcePort, targetPort]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: (sourcePort.y + targetPort.y) * 0.5)
                    } else {
                        let targetAbove = item.target.position.y < item.source.position.y
                        sourceSide = targetAbove ? .top : .bottom
                        targetSide = targetAbove ? .bottom : .top
                        sourcePort = CGPoint(x: srcRect.midX, y: targetAbove ? srcRect.minY : srcRect.maxY)
                        targetPort = CGPoint(x: dstRect.midX, y: targetAbove ? dstRect.maxY : dstRect.minY)
                        rawWaypoints = [sourcePort, targetPort]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: (sourcePort.y + targetPort.y) * 0.5)
                    }

                case .timeline:
                    if abs(item.source.position.x - item.target.position.x) < cardSize.width * 0.35 {
                        // Vertical sub-branch off a timeline milestone
                        let targetBelow = item.target.position.y >= item.source.position.y
                        sourceSide = targetBelow ? .bottom : .top
                        targetSide = targetBelow ? .top : .bottom
                        sourcePort = CGPoint(x: srcRect.midX, y: targetBelow ? srcRect.maxY : srcRect.minY)
                        targetPort = CGPoint(x: dstRect.midX, y: targetBelow ? dstRect.minY : dstRect.maxY)
                        rawWaypoints = [sourcePort, targetPort]
                        labelAnchor = CGPoint(x: sourcePort.x, y: (sourcePort.y + targetPort.y) * 0.5)
                    } else {
                        // Milestone-to-milestone routed cleanly along the central timeline axis
                        let avgAxisY = (srcRect.midY + dstRect.midY) * 0.5
                        let srcAbove = srcRect.midY <= avgAxisY
                        let dstAbove = dstRect.midY <= avgAxisY
                        sourceSide = srcAbove ? .bottom : .top
                        targetSide = dstAbove ? .bottom : .top
                        sourcePort = CGPoint(x: srcRect.midX, y: srcAbove ? srcRect.maxY : srcRect.minY)
                        targetPort = CGPoint(x: dstRect.midX, y: dstAbove ? dstRect.maxY : dstRect.minY)
                        let railY: CGFloat = (srcAbove != dstAbove)
                            ? avgAxisY
                            : (srcAbove ? max(srcRect.maxY, dstRect.maxY) + 34.0 : min(srcRect.minY, dstRect.minY) - 34.0)
                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: sourcePort.x, y: railY),
                            CGPoint(x: targetPort.x, y: railY),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: railY)
                    }
                }
            } else {
                // Bypass channel routing for back-edges, same-layer peers, or manually reversed dragged cards.
                let lane = bypassLaneCounter
                bypassLaneCounter += 1

                switch direction {
                case .leftToRight, .rightToLeft, .mindMap, .braceMap, .treeChart, .fishbone, .timeline:
                    let sameColumn = abs(item.source.position.x - item.target.position.x) < cardSize.width * 0.45
                    if sameColumn {
                        sourceSide = .right
                        targetSide = .right
                        sourcePort = CGPoint(x: srcRect.maxX, y: srcRect.midY)
                        targetPort = CGPoint(x: dstRect.maxX, y: dstRect.midY)
                        let channelX = max(srcRect.maxX, dstRect.maxX) + 28.0 + CGFloat(lane % 4) * 16.0
                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: channelX, y: sourcePort.y),
                            CGPoint(x: channelX, y: targetPort.y),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: channelX, y: (sourcePort.y + targetPort.y) * 0.5)
                    } else {
                        sourceSide = .bottom
                        targetSide = .bottom
                        let portJitter = CGFloat((lane % 3) - 1) * 18.0
                        sourcePort = CGPoint(x: srcRect.midX + portJitter, y: srcRect.maxY)
                        targetPort = CGPoint(x: dstRect.midX - portJitter, y: dstRect.maxY)

                        let spanMinX = min(srcRect.minX, dstRect.minX) - 12
                        let spanMaxX = max(srcRect.maxX, dstRect.maxX) + 12
                        let spannedMaxY = graph.nodes
                            .filter { $0.position.x + halfW >= spanMinX && $0.position.x - halfW <= spanMaxX }
                            .map { $0.position.y + halfH }
                            .max() ?? globalMaxY
                        let channelY = max(spannedMaxY, max(srcRect.maxY, dstRect.maxY)) + 30.0 + CGFloat(lane) * 18.0

                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: sourcePort.x, y: channelY),
                            CGPoint(x: targetPort.x, y: channelY),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: channelY)
                    }

                case .topToBottom, .bottomToTop, .matrix:
                    let sameRow = abs(item.source.position.y - item.target.position.y) < cardSize.height * 0.45
                    if sameRow {
                        sourceSide = .bottom
                        targetSide = .bottom
                        sourcePort = CGPoint(x: srcRect.midX, y: srcRect.maxY)
                        targetPort = CGPoint(x: dstRect.midX, y: dstRect.maxY)
                        let channelY = max(srcRect.maxY, dstRect.maxY) + 26.0 + CGFloat(lane % 4) * 16.0
                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: sourcePort.x, y: channelY),
                            CGPoint(x: targetPort.x, y: channelY),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: (sourcePort.x + targetPort.x) * 0.5, y: channelY)
                    } else {
                        sourceSide = .right
                        targetSide = .right
                        let portJitter = CGFloat((lane % 3) - 1) * 16.0
                        sourcePort = CGPoint(x: srcRect.maxX, y: srcRect.midY + portJitter)
                        targetPort = CGPoint(x: dstRect.maxX, y: dstRect.midY - portJitter)

                        let spanMinY = min(srcRect.minY, dstRect.minY) - 12
                        let spanMaxY = max(srcRect.maxY, dstRect.maxY) + 12
                        let spannedMaxX = graph.nodes
                            .filter { $0.position.y + halfH >= spanMinY && $0.position.y - halfH <= spanMaxY }
                            .map { $0.position.x + halfW }
                            .max() ?? globalMaxX
                        let channelX = max(spannedMaxX, max(srcRect.maxX, dstRect.maxX)) + 34.0 + CGFloat(lane) * 20.0

                        rawWaypoints = [
                            sourcePort,
                            CGPoint(x: channelX, y: sourcePort.y),
                            CGPoint(x: channelX, y: targetPort.y),
                            targetPort
                        ]
                        labelAnchor = CGPoint(x: channelX, y: (sourcePort.y + targetPort.y) * 0.5)
                    }
                }
            }

            let cleanedWaypoints = Self.deduplicatedOrthogonalWaypoints(rawWaypoints)
            let label = Self.compactLabel(for: edge, isBackEdge: item.isBackEdge)

            routed.append(
                RoutedDiagramEdge(
                    id: edge.id,
                    edge: edge,
                    sourcePort: sourcePort,
                    targetPort: targetPort,
                    sourceSide: sourceSide,
                    targetSide: targetSide,
                    waypoints: cleanedWaypoints,
                    labelAnchor: labelAnchor,
                    labelText: label,
                    isBackEdge: item.isBackEdge,
                    isDashed: edge.kind == .sharedTag || item.isBackEdge,
                    curveStyle: curveStyle
                )
            )
        }

        return routed
    }

    /// Builds an organic Xmind cubic Bézier connector between `start` and `end`.
    public static func smoothBezierPath(
        from start: CGPoint,
        to end: CGPoint,
        sourceSide: DiagramPortSide,
        targetSide: DiagramPortSide
    ) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        let dx = abs(end.x - start.x)
        let dy = abs(end.y - start.y)
        let handleH = min(130.0, max(26.0, dx * 0.48))
        let handleV = min(110.0, max(26.0, dy * 0.48))

        func controlOffset(for side: DiagramPortSide) -> CGSize {
            switch side {
            case .right: return CGSize(width: handleH, height: 0)
            case .left: return CGSize(width: -handleH, height: 0)
            case .bottom: return CGSize(width: 0, height: handleV)
            case .top: return CGSize(width: 0, height: -handleV)
            }
        }

        let c1Off = controlOffset(for: sourceSide)
        let c2Off = controlOffset(for: targetSide)
        let c1 = CGPoint(x: start.x + c1Off.width, y: start.y + c1Off.height)
        let c2 = CGPoint(x: end.x + c2Off.width, y: end.y + c2Off.height)
        path.addCurve(to: end, control1: c1, control2: c2)
        return path
    }

    /// Builds a crisp Xmind curly-brace `{` arm curving out from parent midpoint to child target.
    public static func curlyBracePath(from start: CGPoint, to end: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        let dx = end.x - start.x
        let dy = end.y - start.y
        if abs(dy) < 2.0 {
            path.addLine(to: end)
            return path
        }
        let midX = start.x + dx * 0.48
        let c1 = CGPoint(x: start.x + dx * 0.36, y: start.y)
        let c2 = CGPoint(x: midX - dx * 0.14, y: start.y + dy * 0.22)
        let knee = CGPoint(x: midX, y: start.y + dy * 0.5)
        let c3 = CGPoint(x: midX + dx * 0.04, y: end.y - dy * 0.14)
        let c4 = CGPoint(x: end.x - dx * 0.32, y: end.y)
        path.addCurve(to: knee, control1: c1, control2: c2)
        path.addCurve(to: end, control1: c3, control2: c4)
        return path
    }

    /// Builds a genuine Xmind tapered organic branch polygon (thick & grounded at parent, smoothly tapering to child).
    public static func taperedBezierPolygonPath(
        from start: CGPoint,
        to end: CGPoint,
        sourceSide: DiagramPortSide,
        targetSide: DiagramPortSide,
        startWidth: CGFloat,
        endWidth: CGFloat,
        steps: Int = 18
    ) -> CGPath {
        let dx = abs(end.x - start.x)
        let dy = abs(end.y - start.y)
        let handleH = min(130.0, max(26.0, dx * 0.48))
        let handleV = min(110.0, max(26.0, dy * 0.48))

        func controlOffset(for side: DiagramPortSide) -> CGSize {
            switch side {
            case .right: return CGSize(width: handleH, height: 0)
            case .left: return CGSize(width: -handleH, height: 0)
            case .bottom: return CGSize(width: 0, height: handleV)
            case .top: return CGSize(width: 0, height: -handleV)
            }
        }

        let c1Off = controlOffset(for: sourceSide)
        let c2Off = controlOffset(for: targetSide)
        let p0 = start
        let p1 = CGPoint(x: start.x + c1Off.width, y: start.y + c1Off.height)
        let p2 = CGPoint(x: end.x + c2Off.width, y: end.y + c2Off.height)
        let p3 = end

        func cubicPoint(_ t: CGFloat) -> CGPoint {
            let mt = 1 - t
            let a = mt * mt * mt
            let b = 3 * mt * mt * t
            let c = 3 * mt * t * t
            let d = t * t * t
            return CGPoint(
                x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
                y: a * p0.y + b * p1.y + c * p2.y + d * p3.y
            )
        }

        func cubicTangent(_ t: CGFloat) -> CGVector {
            let mt = 1 - t
            let tx = 3 * mt * mt * (p1.x - p0.x) + 6 * mt * t * (p2.x - p1.x) + 3 * t * t * (p3.x - p2.x)
            let ty = 3 * mt * mt * (p1.y - p0.y) + 6 * mt * t * (p2.y - p1.y) + 3 * t * t * (p3.y - p2.y)
            return CGVector(dx: tx, dy: ty)
        }

        let count = max(6, steps)
        var upper: [CGPoint] = []
        var lower: [CGPoint] = []
        upper.reserveCapacity(count + 1)
        lower.reserveCapacity(count + 1)

        for i in 0...count {
            let t = CGFloat(i) / CGFloat(count)
            let pt = cubicPoint(t)
            let tan = cubicTangent(t)
            let mag = max(0.001, hypot(tan.dx, tan.dy))
            let nx = -tan.dy / mag
            let ny = tan.dx / mag
            // Smooth cubic ease taper from root to leaf
            let ease = pow(1 - t, 1.35)
            let halfW = (endWidth + (startWidth - endWidth) * ease) * 0.5
            upper.append(CGPoint(x: pt.x + nx * halfW, y: pt.y + ny * halfW))
            lower.append(CGPoint(x: pt.x - nx * halfW, y: pt.y - ny * halfW))
        }

        let path = CGMutablePath()
        guard let first = upper.first else { return path }
        path.move(to: first)
        for pt in upper.dropFirst() { path.addLine(to: pt) }
        for pt in lower.reversed() { path.addLine(to: pt) }
        path.closeSubpath()
        return path
    }

    /// Converts an orthogonal polyline into a smooth draw.io rounded-corner CGPath.
    public static func roundedOrthogonalPath(
        points: [CGPoint],
        cornerRadius: CGFloat = 10.0
    ) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count >= 2 else { return path }
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }

        let safeRadius = max(0, cornerRadius)
        for i in 1..<(points.count - 1) {
            let prev = points[i - 1]
            let curr = points[i]
            let next = points[i + 1]

            let dx1 = curr.x - prev.x
            let dy1 = curr.y - prev.y
            let len1 = hypot(dx1, dy1)

            let dx2 = next.x - curr.x
            let dy2 = next.y - curr.y
            let len2 = hypot(dx2, dy2)

            if len1 < 0.5 || len2 < 0.5 || safeRadius <= 0.1 {
                path.addLine(to: curr)
                continue
            }

            let r = min(safeRadius, len1 * 0.48, len2 * 0.48)
            let entry = CGPoint(x: curr.x - (dx1 / len1) * r, y: curr.y - (dy1 / len1) * r)
            let exit = CGPoint(x: curr.x + (dx2 / len2) * r, y: curr.y + (dy2 / len2) * r)
            path.addLine(to: entry)
            path.addQuadCurve(to: exit, control: curr)
        }

        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    private static func staggerOffset(index: Int, count: Int, maxSpread: CGFloat) -> CGFloat {
        guard count > 1 else { return 0 }
        let normalized = (CGFloat(index) / CGFloat(count - 1)) * 2.0 - 1.0
        return normalized * maxSpread
    }

    private static func deduplicatedOrthogonalWaypoints(_ points: [CGPoint]) -> [CGPoint] {
        var result: [CGPoint] = []
        result.reserveCapacity(points.count)
        for pt in points {
            if let last = result.last, abs(last.x - pt.x) < 0.01 && abs(last.y - pt.y) < 0.01 {
                continue
            }
            result.append(pt)
        }
        return result
    }

    private static func compactLabel(for edge: GraphEdge, isBackEdge: Bool) -> String {
        switch edge.kind {
        case .sharedTag:
            if let first = edge.sharedTags.first {
                let extra = edge.sharedTags.count > 1 ? " +\(edge.sharedTags.count - 1)" : ""
                return "#\(first)\(extra)"
            }
            return "#tag"
        case .explicitLink:
            // Pure Xmind branches stay sculptural and clutter-free: never stamp ugly "[→]" or "[link]" boxes on branches!
            return ""
        }
    }
}
