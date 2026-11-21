import Foundation
import CoreGraphics
import AexusCore

// MARK: - Draw.io Flow Diagram Direction, Ports & Card Metrics

/// Primary orientation for structured draw.io-style note flow diagrams.
public enum DiagramFlowDirection: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case leftToRight
    case topToBottom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .leftToRight: return "Left → Right"
        case .topToBottom: return "Top → Down"
        }
    }

    public var shortLabel: String {
        switch self {
        case .leftToRight: return "LR"
        case .topToBottom: return "TB"
        }
    }

    public var systemImage: String {
        switch self {
        case .leftToRight: return "arrow.right.square"
        case .topToBottom: return "arrow.down.square"
        }
    }

    public var visualizationMode: GraphVisualizationMode {
        switch self {
        case .leftToRight: return .flowLeftToRight
        case .topToBottom: return .flowTopToBottom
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
        cardSize: CGSize(width: 268, height: 148),
        layerGap: 116,
        siblingGap: 36,
        gridSnapStep: 16
    )

    public static let mini = DiagramCardMetrics(
        cardSize: CGSize(width: 148, height: 60),
        layerGap: 52,
        siblingGap: 18,
        gridSnapStep: 8
    )

    public static func metrics(for isMiniMode: Bool) -> DiagramCardMetrics {
        isMiniMode ? .mini : .full
    }
}

// MARK: - Deterministic Layered Sugiyama Flow Layout (LR & TB)

/// Deterministic draw.io-grade layered DAG layout supporting both Left-to-Right (`LR`) and Top-to-Bottom (`TB`).
/// Handles cycles gracefully via back-edge detection, minimizes edge crossings with barycenter sweeps,
/// and packs isolated unlinked notes neatly by folder into balanced trailing columns/rows.
public struct DiagramFlowLayout: GraphLayoutStrategy, Sendable {
    public var direction: DiagramFlowDirection
    public var bounds: CGSize
    public var metrics: DiagramCardMetrics

    /// Directed edges that close cycles and are routed via clean outer bypass channels.
    public private(set) var backEdgeIds: Set<String> = []
    /// Total number of placed layers (columns in LR, rows in TB).
    public private(set) var layerCount: Int = 0

    private var targets: [UUID: CGPoint] = [:]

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
        // Structured draw.io layouts settle immediately with deterministic coordinates.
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
        backEdgeIds.removeAll()
        layerCount = 0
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

        // For notes linked solely via shared tags, orient tag edges deterministically so they still flow cleanly.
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

        // 2. Cycle breaking via deterministic DFS so longest-path layering is guaranteed acyclic.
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

        // 3. Longest-path topological layering (Kahn's algorithm on the acyclic subgraph).
        var inDeg: [UUID: Int] = [:]
        for node in connectedNodes {
            inDeg[node.id] = dagIn[node.id]?.count ?? 0
        }
        var layerById: [UUID: Int] = [:]
        var queue = dfsOrder.filter { inDeg[$0, default: 0] == 0 }
        var head = 0
        for id in queue {
            layerById[id] = 0
        }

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

        // Safety fallback for any residual node
        for node in connectedNodes where layerById[node.id] == nil {
            layerById[node.id] = 0
        }

        var layers: [[UUID]] = []
        if !connectedNodes.isEmpty {
            let maxConnectedLayer = layerById.values.max() ?? 0
            layers = Array(repeating: [], count: maxConnectedLayer + 1)
            for node in connectedNodes {
                let r = layerById[node.id] ?? 0
                layers[r].append(node.id)
            }
            for r in layers.indices {
                layers[r].sort { lhs, rhs in
                    Self.canonicalSortBefore(nodeById[lhs], nodeById[rhs], centerNoteId: centerNoteId)
                }
            }

            // 4. Crossing minimization: 4 alternating barycenter sweeps.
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

        // 5. Pack unlinked orphan notes cleanly into balanced trailing layers (max 4 cards per column/row).
        if !orphanNodes.isEmpty {
            let sortedOrphans = orphanNodes.sorted { lhs, rhs in
                let folderCmp = lhs.folderName.localizedCaseInsensitiveCompare(rhs.folderName)
                if folderCmp != .orderedSame { return folderCmp == .orderedAscending }
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                let titleCmp = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
                if titleCmp != .orderedSame { return titleCmp == .orderedAscending }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            let maxPerSlice = 4
            var chunkStart = 0
            while chunkStart < sortedOrphans.count {
                let chunkEnd = min(sortedOrphans.count, chunkStart + maxPerSlice)
                let sliceIds = sortedOrphans[chunkStart..<chunkEnd].map(\.id)
                layers.append(sliceIds)
                chunkStart = chunkEnd
            }
        }

        layerCount = layers.count

        // 6. Compute balanced centered world coordinates for LR or TB.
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
                    let y = startY + CGFloat(orderIdx) * stepY
                    targets[id] = CGPoint(x: x, y: y)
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
                    let x = startX + CGFloat(orderIdx) * stepX
                    targets[id] = CGPoint(x: x, y: y)
                    rankInfoById[id] = (layerIdx, orderIdx, layerIds.count, "N\(runningCode)")
                    runningCode += 1
                }
            }
        }

        // 7. Apply positions & structural metadata to nodes.
        for idx in graph.nodes.indices {
            let id = graph.nodes[idx].id
            if let info = rankInfoById[id] {
                graph.nodes[idx].hierarchyDepth = info.layer
                graph.nodes[idx].layerIndex = info.layer
                graph.nodes[idx].orderInLayer = info.order
                graph.nodes[idx].layerCountInRank = info.count
                graph.nodes[idx].nodeCode = info.code
            }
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

// MARK: - Orthogonal Manhattan Edge Router (Draw.io Connectors)

/// Fully routed orthogonal connector ready for Canvas drawing & port rendering.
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
        isDashed: Bool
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
    }
}

/// Computes crisp Manhattan orthogonal polylines, port anchor points, bypass channels, and rounded-elbow CGPaths.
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

        // Pre-classify each edge as forward vs bypass (back-edge / same-rank / reversed) so ports stagger cleanly.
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
            case .topToBottom:
                isForward = !markedBack && (srcRect.maxY + 18.0 < dstRect.minY)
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

        // Group outgoing and incoming forward edges per node to fan ports slightly without overlap.
        var forwardOutOrder: [UUID: [String]] = [:]
        var forwardInOrder: [UUID: [String]] = [:]
        for item in classified where item.isForward {
            forwardOutOrder[item.source.id, default: []].append(item.edge.id)
            forwardInOrder[item.target.id, default: []].append(item.edge.id)
        }

        let slotByEdgeId = Dictionary(uniqueKeysWithValues: classified.map { ($0.edge.id, $0) })
        for (srcId, edgeIds) in forwardOutOrder {
            forwardOutOrder[srcId] = edgeIds.sorted { lhs, rhs in
                guard let a = slotByEdgeId[lhs], let b = slotByEdgeId[rhs] else { return lhs < rhs }
                switch direction {
                case .leftToRight:
                    if abs(a.target.position.y - b.target.position.y) > 0.5 {
                        return a.target.position.y < b.target.position.y
                    }
                case .topToBottom:
                    if abs(a.target.position.x - b.target.position.x) > 0.5 {
                        return a.target.position.x < b.target.position.x
                    }
                }
                return lhs < rhs
            }
        }
        for (dstId, edgeIds) in forwardInOrder {
            forwardInOrder[dstId] = edgeIds.sorted { lhs, rhs in
                guard let a = slotByEdgeId[lhs], let b = slotByEdgeId[rhs] else { return lhs < rhs }
                switch direction {
                case .leftToRight:
                    if abs(a.source.position.y - b.source.position.y) > 0.5 {
                        return a.source.position.y < b.source.position.y
                    }
                case .topToBottom:
                    if abs(a.source.position.x - b.source.position.x) > 0.5 {
                        return a.source.position.x < b.source.position.x
                    }
                }
                return lhs < rhs
            }
        }

        // Compute global diagram outer bounds for clean bypass channels.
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

            if item.isForward {
                let outList = forwardOutOrder[item.source.id] ?? [edge.id]
                let inList = forwardInOrder[item.target.id] ?? [edge.id]
                let outIdx = outList.firstIndex(of: edge.id) ?? 0
                let inIdx = inList.firstIndex(of: edge.id) ?? 0
                let outCount = max(1, outList.count)
                let inCount = max(1, inList.count)

                switch direction {
                case .leftToRight:
                    sourceSide = .right
                    targetSide = .left
                    let maxOffset = min(28.0, cardSize.height * 0.24)
                    let outOffset = Self.staggerOffset(index: outIdx, count: outCount, maxSpread: maxOffset)
                    let inOffset = Self.staggerOffset(index: inIdx, count: inCount, maxSpread: maxOffset)
                    sourcePort = CGPoint(x: srcRect.maxX, y: srcRect.midY + outOffset)
                    targetPort = CGPoint(x: dstRect.minX, y: dstRect.midY + inOffset)

                    let gapX = targetPort.x - sourcePort.x
                    let laneShift = Self.staggerOffset(index: outIdx, count: outCount, maxSpread: min(16.0, gapX * 0.18))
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

                case .topToBottom:
                    sourceSide = .bottom
                    targetSide = .top
                    let maxOffset = min(46.0, cardSize.width * 0.24)
                    let outOffset = Self.staggerOffset(index: outIdx, count: outCount, maxSpread: maxOffset)
                    let inOffset = Self.staggerOffset(index: inIdx, count: inCount, maxSpread: maxOffset)
                    sourcePort = CGPoint(x: srcRect.midX + outOffset, y: srcRect.maxY)
                    targetPort = CGPoint(x: dstRect.midX + inOffset, y: dstRect.minY)

                    let gapY = targetPort.y - sourcePort.y
                    let laneShift = Self.staggerOffset(index: outIdx, count: outCount, maxSpread: min(14.0, gapY * 0.18))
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
                }
            } else {
                // Bypass channel routing for back-edges, same-layer peers, or dragged reversed cards.
                let lane = bypassLaneCounter
                bypassLaneCounter += 1

                switch direction {
                case .leftToRight:
                    let sameColumn = abs(item.source.position.x - item.target.position.x) < cardSize.width * 0.45
                    if sameColumn {
                        // Clean side-loop connector on the right edge for same-column links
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
                        // Outer bottom bypass channel (mirrors the sleek bottom dashed route in draw.io/reference UI)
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

                case .topToBottom:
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
                    isDashed: edge.kind == .sharedTag || item.isBackEdge
                )
            )
        }

        return routed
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
            let raw = edge.contextSnippet
                .replacingOccurrences(of: "[[", with: "")
                .replacingOccurrences(of: "]]", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty {
                return isBackEdge ? "backlink" : "link"
            }
            // Extract concise leading keyword/phrase (<= 12 chars) for crisp pill readability
            let words = raw.split(whereSeparator: { $0.isWhitespace })
            if let firstWord = words.first {
                let token = String(firstWord)
                if token.count <= 12 {
                    return token
                }
                return String(token.prefix(11)) + "…"
            }
            return isBackEdge ? "backlink" : "link"
        }
    }
}
