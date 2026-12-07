import Foundation
import CoreGraphics
import AexusCore
#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Theme & Color Helpers

public enum GraphTheme {
    public static let accentYellowHex: String = "#E5A900"
    public static let fallbackFolderPalette: [String] = [
        "#E5A900", "#007AFF", "#34C759", "#AF52DE", "#FF9500", "#FF2D55", "#30B0C7", "#5856D6"
    ]

    public struct RGBAComponents: Equatable, Hashable, Sendable {
        public let red: Double, green: Double, blue: Double, alpha: Double
        public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
            self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
        }
    }

    private static let fallbackRGBA = RGBAComponents(red: 0.898, green: 0.663, blue: 0.0, alpha: 1.0)

    public static func parseHexColor(_ hex: String?) -> RGBAComponents {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return fallbackRGBA }
        let cleaned = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        var v: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&v) else { return fallbackRGBA }
        switch cleaned.count {
        case 3: return RGBAComponents(red: Double((v & 0xF00) >> 8) / 15.0, green: Double((v & 0x0F0) >> 4) / 15.0, blue: Double(v & 0x00F) / 15.0)
        case 6: return RGBAComponents(red: Double((v & 0xFF0000) >> 16) / 255.0, green: Double((v & 0x00FF00) >> 8) / 255.0, blue: Double(v & 0x0000FF) / 255.0)
        case 8: return RGBAComponents(red: Double((v & 0xFF000000) >> 24) / 255.0, green: Double((v & 0x00FF0000) >> 16) / 255.0, blue: Double((v & 0x0000FF00) >> 8) / 255.0, alpha: Double(v & 0x000000FF) / 255.0)
        default: return fallbackRGBA
        }
    }

    public static func resolvedFolderColorHex(folderId: UUID, explicitHex: String?) -> String {
        if let hex = explicitHex?.trimmingCharacters(in: .whitespacesAndNewlines), !hex.isEmpty { return hex }
        return fallbackFolderPalette[Int(DeterministicHash.fnv1a64(folderId.uuidString) % UInt64(fallbackFolderPalette.count))]
    }

    #if canImport(SwiftUI)
    public static var accentYellow: Color { swiftUIColor(hex: accentYellowHex) }
    public static func accessibleAccentInk(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? accentYellow : Color(.sRGB, red: 0.58, green: 0.39, blue: 0.02, opacity: 1.0)
    }
    public static func swiftUIColor(hex: String?, opacity: Double = 1.0) -> Color {
        let c = parseHexColor(hex)
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha * opacity)
    }
    #endif
}

public enum DeterministicHash {
    public static func fnv1a64(_ string: String) -> UInt64 {
        string.utf8.reduce(0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
    }
    public static func unitDouble(seed: String) -> Double {
        Double(fnv1a64(seed) & 0x001F_FFFF_FFFF_FFFF) / Double(0x0020_0000_0000_0000)
    }
}

// MARK: - Visualization Modes & Layout Protocol

public enum GraphVisualizationMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case forceGraph, radialLocal, mindmapReady
    public var id: String { rawValue }
    public var badgeText: String? { nil }
    public var displayName: String {
        switch self {
        case .forceGraph: return L10n.t("全局拓扑", "Global Topology")
        case .radialLocal: return L10n.t("局部", "Local")
        case .mindmapReady: return L10n.t("层级", "Tree")
        }
    }
    public var systemImage: String {
        switch self {
        case .forceGraph: return "circle.hexagongrid.fill"
        case .radialLocal: return "target"
        case .mindmapReady: return "point.3.connected.trianglepath.dotted"
        }
    }
}

public protocol GraphLayoutStrategy: Sendable {
    var mode: GraphVisualizationMode { get }
    var bounds: CGSize { get set }
    mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize)
    @discardableResult mutating func step(graph: inout KnowledgeGraph, iterations: Int) -> Double
    mutating func reheat(alpha: Double)
    func isSettled(energy: Double) -> Bool
}

// MARK: - Core Graph Entities

public enum GraphEdgeKind: String, Codable, Hashable, Sendable { case explicitLink, sharedTag }

public struct GraphNode: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var title: String, folderId: UUID, folderName: String, folderColorHex: String
    public var degree: Int, inDegree: Int, outDegree: Int
    public var isLocked: Bool, isPinned: Bool, tags: [String]
    public var position: CGPoint, velocity: CGVector, isFixed: Bool, hierarchyDepth: Int?
    public var snippet: String, wordCount: Int, updatedAt: Date
    public var checklistTotal: Int, checklistCompleted: Int
    public var hasTables: Bool, hasAttachments: Bool, hasSketches: Bool, hasMath: Bool
    public var nodeCode: String, layerIndex: Int, orderInLayer: Int, layerCountInRank: Int
    public var branchSide: Int, branchColorIndex: Int, visualSize: CGSize

    public init(
        id: UUID, title: String, folderId: UUID, folderName: String = "Notes",
        folderColorHex: String = GraphTheme.accentYellowHex, degree: Int = 0, inDegree: Int = 0, outDegree: Int = 0,
        isLocked: Bool = false, isPinned: Bool = false, tags: [String] = [],
        position: CGPoint = .zero, velocity: CGVector = .zero, isFixed: Bool = false, hierarchyDepth: Int? = nil,
        snippet: String = "", wordCount: Int = 0, updatedAt: Date = Date(timeIntervalSince1970: 0),
        checklistTotal: Int = 0, checklistCompleted: Int = 0,
        hasTables: Bool = false, hasAttachments: Bool = false, hasSketches: Bool = false, hasMath: Bool = false,
        nodeCode: String = "", layerIndex: Int = 0, orderInLayer: Int = 0, layerCountInRank: Int = 1,
        branchSide: Int = 0, branchColorIndex: Int = 0, visualSize: CGSize = .zero
    ) {
        self.id = id; self.title = title; self.folderId = folderId; self.folderName = folderName
        self.folderColorHex = folderColorHex; self.degree = degree; self.inDegree = inDegree; self.outDegree = outDegree
        self.isLocked = isLocked; self.isPinned = isPinned; self.tags = tags; self.position = position
        self.velocity = velocity; self.isFixed = isFixed; self.hierarchyDepth = hierarchyDepth; self.snippet = snippet
        self.wordCount = wordCount; self.updatedAt = updatedAt; self.checklistTotal = checklistTotal
        self.checklistCompleted = checklistCompleted; self.hasTables = hasTables; self.hasAttachments = hasAttachments
        self.hasSketches = hasSketches; self.hasMath = hasMath; self.nodeCode = nodeCode; self.layerIndex = layerIndex
        self.orderInLayer = orderInLayer; self.layerCountInRank = layerCountInRank
        self.branchSide = branchSide; self.branchColorIndex = branchColorIndex; self.visualSize = visualSize
    }

    public func resolvedSize(fallback: CGSize) -> CGSize {
        (visualSize.width > 12 && visualSize.height > 12 && visualSize.width.isFinite && visualSize.height.isFinite) ? visualSize : fallback
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return L10n.t("未命名笔记", "Untitled Note") }
        let formatted = LaTeXDisplayFormatter.formatForDisplay(trimmed)
        return formatted.isEmpty ? trimmed : formatted
    }

    public var radius: CGFloat {
        CGFloat(min(24.0, max(8.0, (isPinned ? 10.5 : 8.5) + min(13.5, sqrt(Double(max(0, degree))) * 3.2))))
    }

    public static func == (lhs: GraphNode, rhs: GraphNode) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.folderId == rhs.folderId &&
        lhs.folderName == rhs.folderName && lhs.folderColorHex == rhs.folderColorHex &&
        lhs.degree == rhs.degree && lhs.inDegree == rhs.inDegree && lhs.outDegree == rhs.outDegree &&
        lhs.isLocked == rhs.isLocked && lhs.isPinned == rhs.isPinned && lhs.tags == rhs.tags &&
        lhs.position == rhs.position && lhs.velocity == rhs.velocity && lhs.isFixed == rhs.isFixed &&
        lhs.hierarchyDepth == rhs.hierarchyDepth && lhs.snippet == rhs.snippet &&
        lhs.wordCount == rhs.wordCount && lhs.updatedAt == rhs.updatedAt &&
        lhs.checklistTotal == rhs.checklistTotal && lhs.checklistCompleted == rhs.checklistCompleted &&
        lhs.hasTables == rhs.hasTables && lhs.hasAttachments == rhs.hasAttachments &&
        lhs.hasSketches == rhs.hasSketches && lhs.hasMath == rhs.hasMath &&
        lhs.nodeCode == rhs.nodeCode && lhs.layerIndex == rhs.layerIndex &&
        lhs.orderInLayer == rhs.orderInLayer && lhs.layerCountInRank == rhs.layerCountInRank &&
        lhs.branchSide == rhs.branchSide && lhs.branchColorIndex == rhs.branchColorIndex && lhs.visualSize == rhs.visualSize
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id); hasher.combine(title); hasher.combine(folderId); hasher.combine(degree)
        hasher.combine(isLocked); hasher.combine(isPinned); hasher.combine(tags)
        hasher.combine(position.x); hasher.combine(position.y); hasher.combine(isFixed)
        hasher.combine(hierarchyDepth); hasher.combine(snippet); hasher.combine(wordCount)
        hasher.combine(checklistTotal); hasher.combine(checklistCompleted); hasher.combine(nodeCode)
        hasher.combine(layerIndex); hasher.combine(orderInLayer); hasher.combine(layerCountInRank)
        hasher.combine(branchSide); hasher.combine(branchColorIndex); hasher.combine(visualSize.width); hasher.combine(visualSize.height)
    }
}

public struct GraphEdge: Identifiable, Equatable, Hashable, Sendable {
    public let id: String, sourceId: UUID, targetId: UUID, kind: GraphEdgeKind
    public var weight: Double, sharedTags: [String], contextSnippet: String
    public var isDirected: Bool { kind == .explicitLink }

    public init(id: String? = nil, sourceId: UUID, targetId: UUID, kind: GraphEdgeKind,
                weight: Double = 1.0, sharedTags: [String] = [], contextSnippet: String = "") {
        if let id { self.id = id }
        else if kind == .explicitLink { self.id = "link:\(sourceId.uuidString)->\(targetId.uuidString)" }
        else { let a = sourceId.uuidString, b = targetId.uuidString; self.id = a <= b ? "tag:\(a)<->\(b)" : "tag:\(b)<->\(a)" }
        self.sourceId = sourceId; self.targetId = targetId; self.kind = kind
        self.weight = weight; self.sharedTags = sharedTags; self.contextSnippet = contextSnippet
    }
}

public struct KnowledgeGraph: Equatable, Sendable {
    public var nodes: [GraphNode], edges: [GraphEdge]
    public init(nodes: [GraphNode] = [], edges: [GraphEdge] = []) { self.nodes = nodes; self.edges = edges }
    public var isEmpty: Bool { nodes.isEmpty }
    public var explicitEdgeCount: Int { edges.reduce(0) { $0 + ($1.kind == .explicitLink ? 1 : 0) } }
    public var sharedTagEdgeCount: Int { edges.reduce(0) { $0 + ($1.kind == .sharedTag ? 1 : 0) } }
    public func node(for id: UUID) -> GraphNode? { nodes.first { $0.id == id } }
    public func indexOfNode(_ id: UUID) -> Int? { nodes.firstIndex { $0.id == id } }
    public func incidentEdges(of id: UUID) -> [GraphEdge] { edges.filter { $0.sourceId == id || $0.targetId == id } }

    public func neighbors(of id: UUID) -> Set<UUID> {
        var result = Set<UUID>()
        for edge in edges {
            if edge.sourceId == id { result.insert(edge.targetId) }
            else if edge.targetId == id { result.insert(edge.sourceId) }
        }
        return result
    }

    public func projected(local: Bool, focusNoteId: UUID?, depth: Int, folderId: UUID?, searchQuery: String) -> (graph: KnowledgeGraph, focusNoteId: UUID?) {
        let available = folderId.map { folder in inducedSubgraph(nodes.filter { $0.folderId == folder }) } ?? self
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ n: GraphNode) -> Bool {
            query.isEmpty || n.title.localizedStandardContains(query) || n.displayTitle.localizedStandardContains(query)
                || n.folderName.localizedStandardContains(query) || n.tags.contains { $0.localizedStandardContains(query) }
        }
        let focus = focusNoteId.flatMap { available.node(for: $0)?.id }
            ?? available.nodes.lazy.filter(matches).max { $0.degree == $1.degree ? $0.id > $1.id : $0.degree < $1.degree }?.id
        let scope = local ? focus.map { available.extractLocalSubgraph(centerNoteId: $0, depth: depth) } ?? KnowledgeGraph() : available
        return (query.isEmpty ? scope : scope.inducedSubgraph(scope.nodes.filter(matches)), focus)
    }

    public static func build(
        notes: [Note], folders: [Folder], links: [NoteLink],
        includeSharedTagEdges: Bool = false, includeDeletedNotes: Bool = false,
        folderFilterId: UUID? = nil, searchQuery: String = "", maxSharedTagCliqueSize: Int = 40
    ) -> KnowledgeGraph {
        let foldersById = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredNotes = notes.filter { note in
            if !includeDeletedNotes && note.isDeleted { return false }
            if let folderFilterId, note.folderId != folderFilterId { return false }
            guard !trimmedQuery.isEmpty else { return true }
            return note.title.lowercased().contains(trimmedQuery)
                || LaTeXDisplayFormatter.formatForDisplay(note.title).lowercased().contains(trimmedQuery)
                || (!note.isLocked && note.tags.contains { $0.lowercased().contains(trimmedQuery) })
                || (foldersById[note.folderId]?.name.lowercased().contains(trimmedQuery) ?? false)
        }.sorted { $0.id < $1.id }

        let activeIds = Set(filteredNotes.map(\.id))
        var explicitByKey: [String: GraphEdge] = [:]
        for link in links where link.sourceNoteId != link.targetNoteId && activeIds.contains(link.sourceNoteId) && activeIds.contains(link.targetNoteId) {
            let key = "link:\(link.sourceNoteId.uuidString)->\(link.targetNoteId.uuidString)"
            if explicitByKey[key] == nil {
                explicitByKey[key] = GraphEdge(id: key, sourceId: link.sourceNoteId, targetId: link.targetNoteId, kind: .explicitLink, contextSnippet: link.contextSnippet)
            }
        }

        var sharedTagEdges: [GraphEdge] = []
        if includeSharedTagEdges && filteredNotes.count > 1 {
            var notesByTag: [String: [UUID]] = [:]
            let tagTrimSet = CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)
            for note in filteredNotes where !note.isLocked {
                var seen = Set<String>()
                for rawTag in note.tags {
                    let norm = rawTag.trimmingCharacters(in: tagTrimSet).lowercased()
                    if !norm.isEmpty, seen.insert(norm).inserted { notesByTag[norm, default: []].append(note.id) }
                }
            }
            struct UnorderedPair: Hashable {
                let first: UUID, second: UUID
                init(_ a: UUID, _ b: UUID) { (first, second) = a <= b ? (a, b) : (b, a) }
            }
            var sharedTagsByPair: [UnorderedPair: [String]] = [:]
            for tag in notesByTag.keys.sorted() {
                guard let group = notesByTag[tag], group.count >= 2 else { continue }
                if group.count <= maxSharedTagCliqueSize {
                    for i in 0..<(group.count - 1) {
                        for j in (i + 1)..<group.count { sharedTagsByPair[UnorderedPair(group[i], group[j]), default: []].append(tag) }
                    }
                } else {
                    for i in 0..<group.count {
                        let n1 = group[(i + 1) % group.count], n2 = group[(i + 2) % group.count]
                        sharedTagsByPair[UnorderedPair(group[i], n1), default: []].append(tag)
                        if n2 != group[i] { sharedTagsByPair[UnorderedPair(group[i], n2), default: []].append(tag) }
                    }
                }
            }
            sharedTagEdges = sharedTagsByPair.map { pair, tags in
                let unique = Array(Set(tags)).sorted()
                return GraphEdge(sourceId: pair.first, targetId: pair.second, kind: .sharedTag,
                                 weight: min(1.0, 0.35 * Double(unique.count)), sharedTags: unique,
                                 contextSnippet: unique.map { "#\($0)" }.joined(separator: " "))
            }.sorted { $0.id < $1.id }
        }

        let allEdges = explicitByKey.values.sorted { $0.id < $1.id } + sharedTagEdges
        let (deg, inDeg, outDeg) = Self.computeDegrees(for: allEdges)
        let builtNodes: [GraphNode] = filteredNotes.map { note in
            let folder = foldersById[note.folderId], locked = note.isLocked
            let checklist = (!locked && note.hasChecklist) ? OutlineExtractor.checklistProgress(from: note.document) : ChecklistProgress(total: 0, completed: 0)
            let safeSnippet: String = {
                guard !locked else { return "" }
                let raw = note.snippet.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("→ ") && $0 != "→" }.joined(separator: " ")
                let fmt = LaTeXDisplayFormatter.formatForDisplay(raw)
                return fmt.count > 120 ? String(fmt.prefix(119)) + "…" : fmt
            }()
            return GraphNode(
                id: note.id, title: note.title, folderId: note.folderId, folderName: folder?.name ?? "Notes",
                folderColorHex: GraphTheme.resolvedFolderColorHex(folderId: note.folderId, explicitHex: folder?.colorHex),
                degree: deg[note.id, default: 0], inDegree: inDeg[note.id, default: 0], outDegree: outDeg[note.id, default: 0],
                isLocked: locked, isPinned: note.isPinned, tags: locked ? [] : note.tags, snippet: safeSnippet,
                wordCount: locked ? 0 : max(0, note.wordCount), updatedAt: note.updatedAt,
                checklistTotal: checklist.total, checklistCompleted: checklist.completed,
                hasTables: !locked && note.hasTables, hasAttachments: !locked && note.hasAttachments,
                hasSketches: !locked && note.hasSketches, hasMath: !locked && note.hasMath
            )
        }
        return KnowledgeGraph(nodes: builtNodes, edges: allEdges)
    }

    public func extractLocalSubgraph(centerNoteId: UUID, depth: Int = 1) -> KnowledgeGraph {
        let clampedDepth = max(0, min(depth, 6))
        guard node(for: centerNoteId) != nil else { return KnowledgeGraph() }
        let adjacency = buildUndirectedAdjacency(edges: edges)
        var distances: [UUID: Int] = [centerNoteId: 0], queue = [centerNoteId], head = 0
        while head < queue.count {
            let cur = queue[head]; head += 1
            let d = distances[cur] ?? 0
            guard d < clampedDepth else { continue }
            for nb in adjacency[cur] ?? [] where distances[nb] == nil { distances[nb] = d + 1; queue.append(nb) }
        }
        return inducedSubgraph(nodes.compactMap { n in
            guard let dist = distances[n.id] else { return nil }
            var copy = n; copy.hierarchyDepth = dist; return copy
        })
    }

    private func inducedSubgraph(_ included: [GraphNode]) -> KnowledgeGraph {
        let ids = Set(included.map(\.id))
        let subEdges = edges.filter { ids.contains($0.sourceId) && ids.contains($0.targetId) }
        let (deg, inDeg, outDeg) = Self.computeDegrees(for: subEdges)
        return KnowledgeGraph(nodes: included.map {
            var c = $0; c.degree = deg[$0.id, default: 0]; c.inDegree = inDeg[$0.id, default: 0]; c.outDegree = outDeg[$0.id, default: 0]; return c
        }, edges: subEdges)
    }

    private static func computeDegrees(for edges: [GraphEdge]) -> ([UUID: Int], [UUID: Int], [UUID: Int]) {
        var deg: [UUID: Int] = [:], inDeg: [UUID: Int] = [:], outDeg: [UUID: Int] = [:]
        for e in edges {
            deg[e.sourceId, default: 0] += 1; deg[e.targetId, default: 0] += 1
            if e.kind == .explicitLink { outDeg[e.sourceId, default: 0] += 1; inDeg[e.targetId, default: 0] += 1 }
        }
        return (deg, inDeg, outDeg)
    }
}

// MARK: - Private Shared Layout Helpers

private func sanitizeLayoutSize(_ size: CGSize) -> CGSize {
    CGSize(width: (size.width.isFinite && size.width > 40) ? size.width : 800,
           height: (size.height.isFinite && size.height > 40) ? size.height : 600)
}

private func buildUndirectedAdjacency(edges: [GraphEdge]) -> [UUID: [UUID]] {
    var adj: [UUID: [UUID]] = [:]
    for e in edges { adj[e.sourceId, default: []].append(e.targetId); adj[e.targetId, default: []].append(e.sourceId) }
    return adj
}

private func stepTargetSprings(
    graph: inout KnowledgeGraph, targets: [UUID: CGPoint], bounds: CGSize, iterations: Int,
    alpha: inout Double, alphaMin: Double, alphaDecay: Double, pendingJitterAlpha: inout Double,
    jitter: (UUID, Double) -> (Double, Double)
) -> Double {
    guard !graph.nodes.isEmpty, iterations > 0 else { return 0.0 }
    let cx = Double(bounds.width) * 0.5, cy = Double(bounds.height) * 0.5
    var meanEnergy = 0.0
    for _ in 0..<iterations {
        let jAlpha = pendingJitterAlpha; pendingJitterAlpha = 0.0
        var total = 0.0
        for i in graph.nodes.indices {
            if graph.nodes[i].isFixed { graph.nodes[i].velocity = .zero; continue }
            let id = graph.nodes[i].id
            guard let target = targets[id] else { continue }
            var x = graph.nodes[i].position.x.isFinite ? Double(graph.nodes[i].position.x) : cx
            var y = graph.nodes[i].position.y.isFinite ? Double(graph.nodes[i].position.y) : cy
            var vx = graph.nodes[i].velocity.dx.isFinite ? Double(graph.nodes[i].velocity.dx) : 0.0
            var vy = graph.nodes[i].velocity.dy.isFinite ? Double(graph.nodes[i].velocity.dy) : 0.0
            if jAlpha > 0.0 { let (jx, jy) = jitter(id, jAlpha); vx += jx; vy += jy }
            vx = (vx + (Double(target.x) - x) * 0.28) * 0.62
            vy = (vy + (Double(target.y) - y) * 0.28) * 0.62
            if !vx.isFinite { vx = 0.0 }; if !vy.isFinite { vy = 0.0 }
            x += vx; y += vy
            graph.nodes[i].position = CGPoint(x: x, y: y); graph.nodes[i].velocity = CGVector(dx: vx, dy: vy)
            total += hypot(Double(target.x) - x, Double(target.y) - y) + hypot(vx, vy)
        }
        alpha = max(alphaMin, alpha * alphaDecay)
        meanEnergy = total / Double(graph.nodes.count)
    }
    return meanEnergy.isFinite ? meanEnergy : 0.0
}

// MARK: - Deterministic Force-Directed Layout Engine

public struct ForceLayoutConfiguration: Equatable, Sendable {
    public var repulsionStrength: Double, springStrength: Double, idealEdgeLength: Double
    public var sharedTagEdgeLengthMultiplier: Double, sharedTagSpringMultiplier: Double
    public var centerGravity: Double, damping: Double, timeStep: Double, maxVelocity: Double
    public var minDistance: Double, collisionPadding: Double, boundaryMargin: Double, settleThreshold: Double

    public init(
        repulsionStrength: Double = 18500.0, springStrength: Double = 0.044, idealEdgeLength: Double = 192.0,
        sharedTagEdgeLengthMultiplier: Double = 1.35, sharedTagSpringMultiplier: Double = 0.35,
        centerGravity: Double = 0.012, damping: Double = 0.84, timeStep: Double = 0.85, maxVelocity: Double = 26.0,
        minDistance: Double = 12.0, collisionPadding: Double = 24.0, boundaryMargin: Double = 44.0, settleThreshold: Double = 0.14
    ) {
        self.repulsionStrength = repulsionStrength; self.springStrength = springStrength
        self.idealEdgeLength = idealEdgeLength; self.sharedTagEdgeLengthMultiplier = sharedTagEdgeLengthMultiplier
        self.sharedTagSpringMultiplier = sharedTagSpringMultiplier; self.centerGravity = centerGravity
        self.damping = damping; self.timeStep = timeStep; self.maxVelocity = maxVelocity
        self.minDistance = minDistance; self.collisionPadding = collisionPadding
        self.boundaryMargin = boundaryMargin; self.settleThreshold = settleThreshold
    }

    public static let mini = ForceLayoutConfiguration(
        repulsionStrength: 2200.0, springStrength: 0.065, idealEdgeLength: 58.0,
        sharedTagEdgeLengthMultiplier: 1.25, sharedTagSpringMultiplier: 0.35,
        centerGravity: 0.055, damping: 0.82, timeStep: 0.85, maxVelocity: 18.0,
        minDistance: 10.0, collisionPadding: 8.0, boundaryMargin: 20.0, settleThreshold: 0.12
    )
}

public struct ForceDirectedGraphLayout: GraphLayoutStrategy, Sendable {
    public let mode: GraphVisualizationMode = .forceGraph
    public var bounds: CGSize, configuration: ForceLayoutConfiguration
    public private(set) var alpha: Double = 1.0
    public var alphaDecay: Double = 0.988, alphaMin: Double = 0.04

    private struct EdgeEndpoints: Sendable { let sourceId: UUID, targetId: UUID }
    private struct ResolvedEdge: Sendable { let source: Int, target: Int, edgeIndex: Int }
    private struct Position: Sendable { let x: Double, y: Double }

    private var topologyNodeIDs: [UUID] = [], topologyEndpoints: [EdgeEndpoints] = []
    private var topologyIndexByID: [UUID: Int] = [:], topologyResolvedEdges: [ResolvedEdge] = []
    private var scratchForcesX: [Double] = [], scratchForcesY: [Double] = []
    private var scratchPositions: [Position] = [], scratchRadii: [CGFloat] = []

    public init(bounds: CGSize = CGSize(width: 800, height: 600), configuration: ForceLayoutConfiguration = ForceLayoutConfiguration()) {
        self.bounds = sanitizeLayoutSize(bounds); self.configuration = configuration
    }

    public mutating func reheat(alpha: Double = 0.9) { self.alpha = max(alphaMin, min(1.0, alpha.isFinite ? alpha : 0.9)) }
    public func isSettled(energy: Double) -> Bool { !energy.isFinite || (energy < configuration.settleThreshold && alpha <= alphaMin + 0.02) }
    public mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize) {
        prepare(graph: &graph, centerNoteId: centerNoteId, in: size, preserveExistingPositions: false)
    }

    public mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize, preserveExistingPositions: Bool) {
        bounds = sanitizeLayoutSize(size); alpha = 1.0
        if graph.nodes.count <= 1 { resetWorkingStorage() }
        guard !graph.nodes.isEmpty else { return }

        let center = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        let worldBounds = effectiveBoundsRect(nodeCount: graph.nodes.count)
        let usableRadius = max(24.0, min(worldBounds.width, worldBounds.height) * 0.36)
        let ordered = graph.nodes.indices.sorted { lhs, rhs in
            let lC = graph.nodes[lhs].id == centerNoteId, rC = graph.nodes[rhs].id == centerNoteId
            return lC != rC ? lC : graph.nodes[lhs].id < graph.nodes[rhs].id
        }
        let countDouble = Double(max(1, graph.nodes.count))
        for (rank, idx) in ordered.enumerated() {
            let existing = graph.nodes[idx].position
            if preserveExistingPositions && existing.x.isFinite && existing.y.isFinite && (abs(existing.x) > 0.001 || abs(existing.y) > 0.001) {
                graph.nodes[idx].position = clampToBounds(existing, in: worldBounds)
            } else if rank == 0 && (graph.nodes.count == 1 || graph.nodes[idx].id == centerNoteId) {
                graph.nodes[idx].position = center
            } else {
                let r = usableRadius * sqrt(Double(rank + 1) / countDouble) * (0.9 + DeterministicHash.unitDouble(seed: graph.nodes[idx].id.uuidString) * 0.15)
                let angle = Double(rank) * 2.399963229728653
                graph.nodes[idx].position = clampToBounds(CGPoint(x: center.x + CGFloat(cos(angle) * r), y: center.y + CGFloat(sin(angle) * r)), in: worldBounds)
            }
            graph.nodes[idx].velocity = .zero
        }
    }

    @discardableResult
    public mutating func step(graph: inout KnowledgeGraph, iterations: Int = 1) -> Double {
        let count = graph.nodes.count
        if count <= 1 { resetWorkingStorage() }
        guard count > 0, iterations > 0 else { return 0.0 }
        let centerPt = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        if count == 1 {
            if !graph.nodes[0].isFixed {
                let cx = graph.nodes[0].position.x.isFinite ? graph.nodes[0].position.x : centerPt.x
                let cy = graph.nodes[0].position.y.isFinite ? graph.nodes[0].position.y : centerPt.y
                graph.nodes[0].position = clampToBounds(CGPoint(x: cx + (centerPt.x - cx) * 0.25, y: cy + (centerPt.y - cy) * 0.25), in: effectiveBoundsRect(nodeCount: 1))
                graph.nodes[0].velocity = .zero
            }
            alpha = alphaMin; return 0.0
        }
        for i in 0..<count {
            if !graph.nodes[i].position.x.isFinite || !graph.nodes[i].position.y.isFinite { graph.nodes[i].position = centerPt }
            if !graph.nodes[i].velocity.dx.isFinite || !graph.nodes[i].velocity.dy.isFinite { graph.nodes[i].velocity = .zero }
        }
        refreshTopology(for: graph)
        var forcesX: [Double] = [], forcesY: [Double] = [], positions: [Position] = [], radii: [CGFloat] = []
        swap(&forcesX, &scratchForcesX); swap(&forcesY, &scratchForcesY); swap(&positions, &scratchPositions); swap(&radii, &scratchRadii)
        defer { swap(&forcesX, &scratchForcesX); swap(&forcesY, &scratchForcesY); swap(&positions, &scratchPositions); swap(&radii, &scratchRadii) }
        if forcesX.count != count { forcesX = Array(repeating: 0.0, count: count) }
        if forcesY.count != count { forcesY = Array(repeating: 0.0, count: count) }
        if positions.count != count { positions = Array(repeating: Position(x: 0.0, y: 0.0), count: count) }
        if radii.count != count { radii = Array(repeating: 0.0, count: count) }

        let centerX = Double(centerPt.x), centerY = Double(centerPt.y)
        let minDist = max(1.0, configuration.minDistance), minDistSq = minDist * minDist
        let repulsion = configuration.repulsionStrength, damping = max(0.1, min(0.99, configuration.damping))
        let dt = max(0.05, min(2.0, configuration.timeStep)), maxVel = max(1.0, configuration.maxVelocity)
        let worldBounds = effectiveBoundsRect(nodeCount: count)
        for i in 0..<count { radii[i] = graph.nodes[i].radius }
        let exact = count <= 192, halfCount = (count - 1) / 2, sampleCount = min(48, halfCount)
        let sampleWeight = exact ? 1.0 : Double(halfCount) / Double(sampleCount)
        var lastMeanSpeed = 0.0

        for _ in 0..<iterations {
            for i in 0..<count {
                forcesX[i] = 0.0; forcesY[i] = 0.0
                positions[i] = Position(x: Double(graph.nodes[i].position.x), y: Double(graph.nodes[i].position.y))
            }
            let phase = exact ? 0 : Int((1 - alpha) * 1000) % halfCount
            for i in 0..<count {
                let xi = positions[i].x, yi = positions[i].y, ri = Double(radii[i])
                let samples = exact ? count - i - 1 : sampleCount
                for sample in 0..<samples {
                    let j = exact ? i + 1 + sample : (i + 1 + (sample * halfCount / samples + phase) % halfCount) % count
                    var dx = positions[j].x - xi, dy = positions[j].y - yi, distSq = dx * dx + dy * dy
                    if distSq < 1e-6 {
                        let angle = Double((i * 31 + j * 17) % 360) * (.pi / 180.0)
                        dx = cos(angle) * 0.5; dy = sin(angle) * 0.5; distSq = 0.25
                    }
                    let dist = sqrt(distSq), safeDist = max(dist, 0.001)
                    var forceMag = repulsion / max(distSq, minDistSq) * sampleWeight
                    let minAllowed = ri + Double(radii[j]) + configuration.collisionPadding
                    if dist < minAllowed { forceMag += (minAllowed - dist) * 0.9 }
                    let fx = (dx / safeDist) * forceMag, fy = (dy / safeDist) * forceMag
                    forcesX[i] -= fx; forcesY[i] -= fy; forcesX[j] += fx; forcesY[j] += fy
                }
            }
            for resolved in topologyResolvedEdges {
                let s = resolved.source, t = resolved.target, edge = graph.edges[resolved.edgeIndex]
                let dx = Double(graph.nodes[t].position.x - graph.nodes[s].position.x)
                let dy = Double(graph.nodes[t].position.y - graph.nodes[s].position.y)
                let dist = max(sqrt(dx * dx + dy * dy), 0.001)
                let (rest, k): (Double, Double) = edge.kind == .explicitLink
                    ? (configuration.idealEdgeLength, configuration.springStrength * max(0.5, edge.weight))
                    : (configuration.idealEdgeLength * configuration.sharedTagEdgeLengthMultiplier,
                       configuration.springStrength * configuration.sharedTagSpringMultiplier * max(0.25, edge.weight))
                let f = k * (dist - rest), fx = (dx / dist) * f, fy = (dy / dist) * f
                forcesX[s] += fx; forcesY[s] += fy; forcesX[t] -= fx; forcesY[t] -= fy
            }
            var totalSpeed = 0.0
            let effScale = max(alphaMin, alpha)
            for i in 0..<count {
                if graph.nodes[i].isFixed { graph.nodes[i].velocity = .zero; continue }
                let x = Double(graph.nodes[i].position.x), y = Double(graph.nodes[i].position.y)
                let grav = configuration.centerGravity * (graph.nodes[i].degree == 0 ? 1.35 : 1.0)
                forcesX[i] += (centerX - x) * grav; forcesY[i] += (centerY - y) * grav
                var vx = (Double(graph.nodes[i].velocity.dx) + forcesX[i] * dt * effScale) * damping
                var vy = (Double(graph.nodes[i].velocity.dy) + forcesY[i] * dt * effScale) * damping
                if !vx.isFinite { vx = 0.0 }; if !vy.isFinite { vy = 0.0 }
                let speed = sqrt(vx * vx + vy * vy)
                if speed > maxVel { let sc = maxVel / speed; vx *= sc; vy *= sc }
                graph.nodes[i].position = clampToBounds(CGPoint(x: x + vx * dt, y: y + vy * dt), in: worldBounds)
                graph.nodes[i].velocity = CGVector(dx: vx, dy: vy)
                totalSpeed += min(speed, maxVel)
            }
            alpha = max(alphaMin, alpha * alphaDecay)
            lastMeanSpeed = totalSpeed / Double(count)
        }
        return lastMeanSpeed.isFinite ? lastMeanSpeed : 0.0
    }

    private mutating func resetWorkingStorage() {
        topologyNodeIDs = []; topologyEndpoints = []; topologyIndexByID = [:]; topologyResolvedEdges = []
        scratchForcesX = []; scratchForcesY = []; scratchPositions = []; scratchRadii = []
    }

    private mutating func refreshTopology(for graph: KnowledgeGraph) {
        let nodesMatch = topologyNodeIDs.count == graph.nodes.count && graph.nodes.indices.allSatisfy { topologyNodeIDs[$0] == graph.nodes[$0].id }
        let edgesMatch = nodesMatch && topologyEndpoints.count == graph.edges.count && graph.edges.indices.allSatisfy {
            topologyEndpoints[$0].sourceId == graph.edges[$0].sourceId && topologyEndpoints[$0].targetId == graph.edges[$0].targetId
        }
        guard !nodesMatch || !edgesMatch else { return }
        if !nodesMatch {
            topologyNodeIDs = graph.nodes.map(\.id)
            topologyIndexByID = Dictionary(graph.nodes.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { _, latest in latest })
        }
        var endpoints: [EdgeEndpoints] = [], resolved: [ResolvedEdge] = []
        endpoints.reserveCapacity(graph.edges.count); resolved.reserveCapacity(graph.edges.count)
        for (edgeIndex, edge) in graph.edges.enumerated() {
            endpoints.append(EdgeEndpoints(sourceId: edge.sourceId, targetId: edge.targetId))
            if let s = topologyIndexByID[edge.sourceId], let t = topologyIndexByID[edge.targetId], s != t {
                resolved.append(ResolvedEdge(source: s, target: t, edgeIndex: edgeIndex))
            }
        }
        topologyEndpoints = endpoints; topologyResolvedEdges = resolved
    }

    public func effectiveBoundsRect(nodeCount: Int) -> CGRect {
        let baseW = max(120.0, Double(bounds.width)), baseH = max(120.0, Double(bounds.height))
        let margin = min(configuration.boundaryMargin, min(baseW, baseH) * 0.14)
        let exp = nodeCount <= 24 ? 1.0 : min(3.2, 1.0 + sqrt(Double(nodeCount - 24)) * 0.22)
        let w = baseW * exp, h = baseH * exp
        let minX = (baseW - w) * 0.5 + margin, minY = (baseH - h) * 0.5 + margin
        return CGRect(x: minX, y: minY, width: max(10.0, (baseW + w) * 0.5 - margin - minX), height: max(10.0, (baseH + h) * 0.5 - margin - minY))
    }

    private func clampToBounds(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: min(rect.maxX, max(rect.minX, point.x.isFinite ? point.x : rect.midX)),
                y: min(rect.maxY, max(rect.minY, point.y.isFinite ? point.y : rect.midY)))
    }
}

// MARK: - Radial Local Layout (Concentric Hops)

public struct RadialLocalGraphLayout: GraphLayoutStrategy, Sendable {
    public let mode: GraphVisualizationMode = .radialLocal
    public var bounds: CGSize
    public private(set) var alpha: Double = 1.0
    public var alphaDecay: Double = 0.90, alphaMin: Double = 0.02
    public var ringSpacing: CGFloat { max(56, min(bounds.width, bounds.height) * 0.19) }
    private var targets: [UUID: CGPoint] = [:], pendingJitterAlpha: Double = 0.0, reheatGeneration: UInt64 = 0

    public init(bounds: CGSize = CGSize(width: 800, height: 600)) { self.bounds = bounds }

    public mutating func reheat(alpha: Double = 1.0) {
        let clamped = max(0.05, min(1.0, alpha.isFinite ? alpha : 1.0))
        reheatGeneration &+= 1; self.alpha = max(self.alpha, clamped); pendingJitterAlpha = max(pendingJitterAlpha, clamped)
    }

    public func isSettled(energy: Double) -> Bool { !energy.isFinite || (pendingJitterAlpha <= 0.0 && energy < 0.25 && alpha <= 0.25) }

    public mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize) {
        bounds = sanitizeLayoutSize(size); targets.removeAll(); alpha = 1.0; pendingJitterAlpha = 0.0
        guard !graph.nodes.isEmpty else { return }
        let center = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        let rootId = centerNoteId.flatMap { graph.node(for: $0)?.id }
            ?? graph.nodes.max { $0.degree != $1.degree ? $0.degree < $1.degree : $0.id > $1.id }?.id ?? graph.nodes[0].id
        var depthById: [UUID: Int] = [:]
        if graph.nodes.allSatisfy({ $0.hierarchyDepth != nil }) {
            depthById = Dictionary(graph.nodes.compactMap { n in n.hierarchyDepth.map { (n.id, $0) } }, uniquingKeysWith: { _, latest in latest })
        } else {
            let adj = buildUndirectedAdjacency(edges: graph.edges)
            depthById[rootId] = 0; var queue = [rootId], head = 0
            while head < queue.count {
                let cur = queue[head]; head += 1; let d = depthById[cur] ?? 0
                for nb in adj[cur] ?? [] where depthById[nb] == nil { depthById[nb] = d + 1; queue.append(nb) }
            }
        }
        let maxDepth = depthById.values.max() ?? 0
        var rings: [Int: [UUID]] = [:]
        for idx in graph.nodes.indices {
            let id = graph.nodes[idx].id, ring = depthById[id] ?? (maxDepth + 1)
            graph.nodes[idx].hierarchyDepth = ring; rings[ring, default: []].append(id)
        }
        for (ring, ids) in rings {
            let sortedIds = ids.sorted()
            if ring == 0 { sortedIds.forEach { targets[$0] = center }; continue }
            let radius = ringSpacing * CGFloat(ring), count = max(1, sortedIds.count), phase = Double(ring) * 0.35
            for (index, id) in sortedIds.enumerated() {
                let angle = phase + (Double(index) / Double(count)) * (.pi * 2.0)
                targets[id] = CGPoint(x: center.x + CGFloat(cos(angle) * radius), y: center.y + CGFloat(sin(angle) * radius))
            }
        }
    }

    @discardableResult
    public mutating func step(graph: inout KnowledgeGraph, iterations: Int = 1) -> Double {
        let gen = reheatGeneration
        return stepTargetSprings(graph: &graph, targets: targets, bounds: bounds, iterations: iterations,
                                 alpha: &alpha, alphaMin: alphaMin, alphaDecay: alphaDecay, pendingJitterAlpha: &pendingJitterAlpha) { id, j in
            let seed = "\(id.uuidString)#radial#\(gen)"
            let angle = DeterministicHash.unitDouble(seed: seed) * (.pi * 2.0)
            let mag = (18.0 + DeterministicHash.unitDouble(seed: seed + "#m") * 16.0) * j
            return (cos(angle) * mag, sin(angle) * mag)
        }
    }
}

// MARK: - Phase 2 Mindmap Preview Layout

public struct MindmapPreviewLayout: GraphLayoutStrategy, Sendable {
    public let mode: GraphVisualizationMode = .mindmapReady
    public var bounds: CGSize, horizontalSpacing: CGFloat = 190, verticalSpacing: CGFloat = 56
    public private(set) var alpha: Double = 1.0
    public var alphaDecay: Double = 0.90, alphaMin: Double = 0.02
    private var targets: [UUID: CGPoint] = [:], pendingJitterAlpha: Double = 0.0, reheatGeneration: UInt64 = 0
    public private(set) var parentByNodeId: [UUID: UUID] = [:]

    public init(bounds: CGSize = CGSize(width: 800, height: 600)) { self.bounds = bounds }

    public mutating func reheat(alpha: Double = 1.0) {
        let clamped = max(0.05, min(1.0, alpha.isFinite ? alpha : 1.0))
        reheatGeneration &+= 1; self.alpha = max(self.alpha, clamped); pendingJitterAlpha = max(pendingJitterAlpha, clamped)
    }

    public func isSettled(energy: Double) -> Bool { !energy.isFinite || (pendingJitterAlpha <= 0.0 && energy < 0.25 && alpha <= 0.25) }

    public mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize) {
        bounds = sanitizeLayoutSize(size); targets.removeAll(); parentByNodeId.removeAll(); alpha = 1.0; pendingJitterAlpha = 0.0
        guard !graph.nodes.isEmpty else { return }
        let center = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        let adj = buildUndirectedAdjacency(edges: graph.edges.sorted { $0.kind != $1.kind ? $0.kind == .explicitLink : $0.id < $1.id })
        let orderedNodes = graph.nodes.sorted { l, r in
            if l.id == centerNoteId { return true }; if r.id == centerNoteId { return false }
            return l.degree != r.degree ? l.degree > r.degree : l.id < r.id
        }
        var visited = Set<UUID>(), childrenByParent: [UUID: [UUID]] = [:], depthById: [UUID: Int] = [:], roots: [UUID] = []
        for candidate in orderedNodes where visited.insert(candidate.id).inserted {
            roots.append(candidate.id); depthById[candidate.id] = 0
            var queue = [candidate.id], head = 0
            while head < queue.count {
                let cur = queue[head]; head += 1; let d = depthById[cur] ?? 0
                for nb in (adj[cur] ?? []) where visited.insert(nb).inserted {
                    depthById[nb] = d + 1; parentByNodeId[nb] = cur; childrenByParent[cur, default: []].append(nb); queue.append(nb)
                }
            }
        }
        for idx in graph.nodes.indices { graph.nodes[idx].hierarchyDepth = depthById[graph.nodes[idx].id] ?? 0 }

        func leafSpan(_ id: UUID) -> Int { let c = childrenByParent[id] ?? []; return c.isEmpty ? 1 : c.reduce(0) { $0 + leafSpan($1) } }
        func maxDepth(_ id: UUID) -> Int { let c = childrenByParent[id] ?? []; return c.isEmpty ? 0 : 1 + (c.map(maxDepth).max() ?? 0) }
        func placeSubtree(_ nodeId: UUID, x: CGFloat, topY: CGFloat, dir: CGFloat) -> CGFloat {
            let children = childrenByParent[nodeId] ?? []
            if children.isEmpty { targets[nodeId] = CGPoint(x: x, y: topY + verticalSpacing * 0.5); return verticalSpacing }
            var cursorY = topY, childYs: [CGFloat] = []
            for child in children {
                cursorY += placeSubtree(child, x: x + dir * horizontalSpacing, topY: cursorY, dir: dir)
                if let p = targets[child] { childYs.append(p.y) }
            }
            targets[nodeId] = CGPoint(x: x, y: ((childYs.first ?? topY) + (childYs.last ?? topY)) * 0.5)
            return max(verticalSpacing, cursorY - topY)
        }
        func placeOrphanGrid(_ orphans: [UUID], centered: Bool) {
            guard !orphans.isEmpty else { return }
            let colS = min(horizontalSpacing, 156), rowS = max(verticalSpacing, 60)
            let ideal = Int(ceil(sqrt(Double(orphans.count) * Double(max(1.0, min(2.2, bounds.width / max(240, bounds.height)))))))
            let maxC = max(2, Int((max(bounds.width, 640) - 80) / colS))
            let cols = orphans.count <= 3 ? orphans.count : max(2, min(orphans.count, min(maxC, max(3, ideal))))
            let startX = center.x - CGFloat(max(0, cols - 1)) * colS * 0.5
            let startY: CGFloat = centered
                ? center.y - CGFloat(max(0, Int(ceil(Double(orphans.count) / Double(cols))) - 1)) * rowS * 0.5
                : (targets.values.map(\.y).max() ?? center.y) + verticalSpacing * 1.5
            for (idx, oid) in orphans.enumerated() { targets[oid] = CGPoint(x: startX + CGFloat(idx % cols) * colS, y: startY + CGFloat(idx / cols) * rowS) }
        }

        let connectedRoots = roots.filter { !(childrenByParent[$0]?.isEmpty ?? true) }
        let orphanRoots = roots.filter { childrenByParent[$0]?.isEmpty ?? true }
        guard let primaryRoot = connectedRoots.first else { placeOrphanGrid(orphanRoots, centered: true); return }

        var rightC: [UUID] = [], leftC: [UUID] = [], rightLoad = 0, leftLoad = 0
        for child in childrenByParent[primaryRoot] ?? [] {
            let w = leafSpan(child)
            if rightLoad <= leftLoad { rightC.append(child); rightLoad += w } else { leftC.append(child); leftLoad += w }
        }
        targets[primaryRoot] = center
        var rCur = center.y - CGFloat(max(1, rightLoad)) * verticalSpacing * 0.5
        for c in rightC { rCur += placeSubtree(c, x: center.x + horizontalSpacing, topY: rCur, dir: 1.0) }
        var lCur = center.y - CGFloat(max(1, leftLoad)) * verticalSpacing * 0.5
        for c in leftC { lCur += placeSubtree(c, x: center.x - horizontalSpacing, topY: lCur, dir: -1.0) }

        let extra = Array(connectedRoots.dropFirst())
        if !extra.isEmpty {
            let rowMaxW = max(bounds.width * 0.88, horizontalSpacing * 3.4), gapX = horizontalSpacing * 0.85, gapY = verticalSpacing * 0.9
            let blocks = extra.map { (id: $0, width: CGFloat(max(1, maxDepth($0))) * horizontalSpacing + 120) }
            var rows: [[(id: UUID, width: CGFloat)]] = [], curRow: [(id: UUID, width: CGFloat)] = [], curW: CGFloat = 0
            for b in blocks {
                let cand = curRow.isEmpty ? b.width : curW + gapX + b.width
                if !curRow.isEmpty && cand > rowMaxW { rows.append(curRow); curRow = [b]; curW = b.width }
                else { curRow.append(b); curW = cand }
            }
            if !curRow.isEmpty { rows.append(curRow) }
            var rowY = (targets.values.map(\.y).max() ?? center.y) + verticalSpacing * 1.5
            for row in rows {
                let totalW = row.reduce(CGFloat(0)) { $0 + $1.width } + gapX * CGFloat(max(0, row.count - 1))
                var x = center.x - totalW * 0.5, maxH = verticalSpacing
                for b in row { maxH = max(maxH, placeSubtree(b.id, x: x, topY: rowY, dir: 1.0)); x += b.width + gapX }
                rowY += maxH + gapY
            }
        }
        placeOrphanGrid(orphanRoots, centered: false)
    }

    @discardableResult
    public mutating func step(graph: inout KnowledgeGraph, iterations: Int = 1) -> Double {
        let gen = reheatGeneration
        return stepTargetSprings(graph: &graph, targets: targets, bounds: bounds, iterations: iterations,
                                 alpha: &alpha, alphaMin: alphaMin, alphaDecay: alphaDecay, pendingJitterAlpha: &pendingJitterAlpha) { id, j in
            let seed = "\(id.uuidString)#mindmap#\(gen)"
            return ((DeterministicHash.unitDouble(seed: seed + "#x") - 0.5) * 32.0 * j,
                    (DeterministicHash.unitDouble(seed: seed + "#y") - 0.5) * 36.0 * j)
        }
    }
}

// MARK: - Viewport Transform & Hit Testing Helpers

public struct GraphViewportTransform: Equatable, Sendable {
    public static let minZoom: CGFloat = 0.25, maxZoom: CGFloat = 3.0
    public var panOffset: CGSize, zoomScale: CGFloat

    public init(panOffset: CGSize = .zero, zoomScale: CGFloat = 1.0) {
        self.panOffset = panOffset; self.zoomScale = Self.clampedZoom(zoomScale)
    }
    public static func clampedZoom(_ scale: CGFloat) -> CGFloat { scale.isFinite ? min(maxZoom, max(minZoom, scale)) : 1.0 }

    public func worldToScreen(_ worldPoint: CGPoint, viewportSize: CGSize) -> CGPoint {
        let cx = viewportSize.width * 0.5, cy = viewportSize.height * 0.5
        return CGPoint(x: (worldPoint.x - cx) * zoomScale + cx + panOffset.width, y: (worldPoint.y - cy) * zoomScale + cy + panOffset.height)
    }

    public func screenToWorld(_ screenPoint: CGPoint, viewportSize: CGSize) -> CGPoint {
        let cx = viewportSize.width * 0.5, cy = viewportSize.height * 0.5, z = max(Self.minZoom, zoomScale)
        return CGPoint(x: (screenPoint.x - cx - panOffset.width) / z + cx, y: (screenPoint.y - cy - panOffset.height) / z + cy)
    }

    public mutating func zoom(by factor: CGFloat, around anchor: CGPoint, viewportSize: CGSize) {
        let worldBefore = screenToWorld(anchor, viewportSize: viewportSize)
        zoomScale = Self.clampedZoom(zoomScale * factor)
        let screenAfter = worldToScreen(worldBefore, viewportSize: viewportSize)
        panOffset.width += anchor.x - screenAfter.x; panOffset.height += anchor.y - screenAfter.y
    }

    public static func estimatedLabelWidth(for title: String) -> CGFloat {
        guard !title.isEmpty else { return 64 }
        return min(222, max(48, ceil(title.unicodeScalars.reduce(CGFloat(0)) { $0 + ($1.value >= 0x2E80 ? 11.2 : 6.6) }) + 16))
    }

    public static func fit(nodes: [GraphNode], in viewportSize: CGSize, padding: CGFloat = 44, maxFitZoom: CGFloat = 1.45) -> GraphViewportTransform {
        fit(nodes: nodes, in: viewportSize, topInset: padding, bottomInset: padding, horizontalInset: padding, maxFitZoom: maxFitZoom, includeLabelFootprint: true)
    }

    public static func fit(
        nodes: [GraphNode], in viewportSize: CGSize, topInset: CGFloat, bottomInset: CGFloat,
        horizontalInset: CGFloat, maxFitZoom: CGFloat = 1.15, includeLabelFootprint: Bool = true
    ) -> GraphViewportTransform {
        guard !nodes.isEmpty, viewportSize.width > 20, viewportSize.height > 20 else { return GraphViewportTransform() }
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for n in nodes where n.position.x.isFinite && n.position.y.isFinite {
            let (hw, topE, botE): (CGFloat, CGFloat, CGFloat) = includeLabelFootprint
                ? (max(n.radius + 14, min(140, max(60, estimatedLabelWidth(for: n.displayTitle) * 0.5 + 16))), max(n.radius + 16, 36), max(n.radius + 26, 46))
                : (n.radius + 14, n.radius + 14, n.radius + 14)
            minX = min(minX, n.position.x - hw); maxX = max(maxX, n.position.x + hw)
            minY = min(minY, n.position.y - topE); maxY = max(maxY, n.position.y + botE)
        }
        guard minX <= maxX, minY <= maxY else { return GraphViewportTransform() }
        let safeH = min(horizontalInset, viewportSize.width * 0.25), safeT = min(topInset, viewportSize.height * 0.28), safeB = min(bottomInset, viewportSize.height * 0.30)
        let availW = max(40, viewportSize.width - safeH * 2), availH = max(40, viewportSize.height - safeT - safeB)
        let scale = clampedZoom(min(maxFitZoom, min(availW / max(60, maxX - minX), availH / max(60, maxY - minY))))
        let vCX = viewportSize.width * 0.5, vCY = viewportSize.height * 0.5
        return GraphViewportTransform(panOffset: CGSize(width: (vCX - (minX + maxX) * 0.5) * scale, height: (safeT + availH * 0.5 - vCY) + (vCY - (minY + maxY) * 0.5) * scale), zoomScale: scale)
    }

    public static func fit(nodes: [GraphNode], in viewportSize: CGSize, padding: CGFloat = 56, cardSize: CGSize) -> GraphViewportTransform {
        guard !nodes.isEmpty, viewportSize.width > 20, viewportSize.height > 20 else { return GraphViewportTransform() }
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for n in nodes where n.position.x.isFinite && n.position.y.isFinite {
            let sz = n.resolvedSize(fallback: cardSize), nw = max(12, sz.width * 0.5), nh = max(12, sz.height * 0.5)
            minX = min(minX, n.position.x - nw); maxX = max(maxX, n.position.x + nw)
            minY = min(minY, n.position.y - nh); maxY = max(maxY, n.position.y + nh)
        }
        guard minX <= maxX, minY <= maxY else { return GraphViewportTransform() }
        let scale = clampedZoom(min(1.08, min(max(40, viewportSize.width - padding * 2) / max(80, maxX - minX), max(40, viewportSize.height - padding * 2) / max(60, maxY - minY))))
        return GraphViewportTransform(panOffset: CGSize(width: (viewportSize.width * 0.5 - (minX + maxX) * 0.5) * scale, height: (viewportSize.height * 0.5 - (minY + maxY) * 0.5) * scale), zoomScale: scale)
    }

    public func hitTestCard(at screenPoint: CGPoint, nodes: [GraphNode], viewportSize: CGSize, cardSize: CGSize, extraHitPadding: CGFloat = 4.0) -> GraphNode? {
        let hw = cardSize.width * 0.5 * zoomScale + extraHitPadding, hh = cardSize.height * 0.5 * zoomScale + extraHitPadding
        return nodes.reversed().first {
            let c = worldToScreen($0.position, viewportSize: viewportSize)
            return abs(screenPoint.x - c.x) <= hw && abs(screenPoint.y - c.y) <= hh
        }
    }

    public func hitTestNode(at screenPoint: CGPoint, nodes: [GraphNode], viewportSize: CGSize, mode: GraphVisualizationMode = .forceGraph, extraHitPadding: CGFloat = 6.0) -> GraphNode? {
        nodes.reversed().first { node in
            let c = worldToScreen(node.position, viewportSize: viewportSize)
            if mode == .mindmapReady {
                let cl = min(1.35, max(0.65, zoomScale))
                return abs(screenPoint.x - c.x) <= max(56, min(110, CGFloat(node.displayTitle.count) * 4.2 + 24)) * cl
                    && abs(screenPoint.y - c.y) <= 16.0 * cl + extraHitPadding
            }
            let r = max(11.0, node.radius * zoomScale) + extraHitPadding
            let dx = screenPoint.x - c.x, dy = screenPoint.y - c.y
            return dx * dx + dy * dy <= r * r
        }
    }
}

// MARK: - Outline (TOC), Stats, & Version Diff Helpers

public struct OutlineHeadingItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID, paragraphId: UUID, style: ParagraphStyle, level: Int, text: String, isCollapsed: Bool
    public var children: [OutlineHeadingItem]
    public init(paragraphId: UUID, style: ParagraphStyle, level: Int, text: String, isCollapsed: Bool = false, children: [OutlineHeadingItem] = []) {
        self.id = paragraphId; self.paragraphId = paragraphId; self.style = style
        self.level = level; self.text = text; self.isCollapsed = isCollapsed; self.children = children
    }
}

public struct ChecklistProgress: Equatable, Hashable, Sendable {
    public let total: Int, completed: Int
    public init(total: Int, completed: Int) { self.total = max(0, total); self.completed = max(0, min(completed, max(0, total))) }
    public var ratio: Double { total > 0 ? Double(completed) / Double(total) : 0.0 }
    public var percentage: Int { Int((ratio * 100.0).rounded()) }
    public var isComplete: Bool { total > 0 && completed == total }
}

public struct NoteStatistics: Equatable, Hashable, Sendable {
    public let wordCount: Int, characterCount: Int, readingTimeMinutes: Int
    public let checklistProgress: ChecklistProgress, headingCount: Int, paragraphCount: Int
    public var readingTimeLabel: String { wordCount == 0 ? "0 min" : (readingTimeMinutes < 1 ? "< 1 min" : "\(readingTimeMinutes) min") }
    public var localizedReadingTimeLabel: String {
        wordCount == 0 ? L10n.t("0 分钟", "0 min") : (readingTimeMinutes < 1 ? L10n.t("< 1 分钟", "< 1 min") : L10n.t("\(readingTimeMinutes) 分钟", "\(readingTimeMinutes) min"))
    }
}

public enum OutlineExtractor {
    public static func extractFlat(from document: NoteDocument) -> [OutlineHeadingItem] {
        var items: [OutlineHeadingItem] = []
        for seg in document.segments {
            guard case .richText(_, let paragraphs) = seg else { continue }
            for p in paragraphs {
                guard let level = headingLevel(for: p.style) else { continue }
                let trimmed = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { items.append(OutlineHeadingItem(paragraphId: p.id, style: p.style, level: level, text: trimmed, isCollapsed: p.isCollapsed)) }
            }
        }
        return items
    }

    public static func extractHierarchy(from document: NoteDocument) -> [OutlineHeadingItem] {
        let flat = extractFlat(from: document)
        guard !flat.isEmpty else { return [] }
        var roots: [OutlineHeadingItem] = [], stack: [OutlineHeadingItem] = []
        func flushTop() {
            guard let finished = stack.popLast() else { return }
            if stack.isEmpty { roots.append(finished) } else { stack[stack.count - 1].children.append(finished) }
        }
        for item in flat {
            while let last = stack.last, last.level >= item.level { flushTop() }
            stack.append(item)
        }
        while !stack.isEmpty { flushTop() }
        return roots
    }

    public static func checklistProgress(from document: NoteDocument) -> ChecklistProgress {
        var total = 0, completed = 0
        for seg in document.segments {
            guard case .richText(_, let paragraphs) = seg else { continue }
            for p in paragraphs where p.style == .checklist && (!p.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || p.isChecked) {
                total += 1; if p.isChecked { completed += 1 }
            }
        }
        return ChecklistProgress(total: total, completed: completed)
    }

    public static func computeStatistics(for note: Note) -> NoteStatistics {
        let plainText = note.plainText.isEmpty ? LinkAndTagParser.renderPlainText(from: note.document) : note.plainText
        let words = note.wordCount > 0 ? note.wordCount : plainText.split { $0.isWhitespace || $0.isNewline }.count
        let chars = note.characterCount > 0 ? note.characterCount : plainText.count
        var paragraphCount = 0, headingCount = 0
        for seg in note.document.segments {
            guard case .richText(_, let paragraphs) = seg else { continue }
            for p in paragraphs where !p.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                paragraphCount += 1; if headingLevel(for: p.style) != nil { headingCount += 1 }
            }
        }
        return NoteStatistics(wordCount: words, characterCount: chars, readingTimeMinutes: words == 0 ? 0 : max(0, Int(floor(Double(words) / 200.0))),
                              checklistProgress: checklistProgress(from: note.document), headingCount: headingCount, paragraphCount: paragraphCount)
    }

    public static func headingLevel(for style: ParagraphStyle) -> Int? {
        switch style { case .title: return 0; case .heading: return 1; case .subheading: return 2; default: return nil }
    }
}

// MARK: - Version History Line Diff Engine

public struct VersionDiffLine: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: String, Equatable, Hashable, Sendable { case unchanged, added, removed }
    public let id: Int, kind: Kind, text: String
    public init(id: Int, kind: Kind, text: String) { self.id = id; self.kind = kind; self.text = text }
}

public struct VersionDiffResult: Equatable, Sendable {
    public let lines: [VersionDiffLine], addedCount: Int, removedCount: Int
    public var hasChanges: Bool { addedCount > 0 || removedCount > 0 }
}

public enum VersionDiffEngine {
    public static func diff(snapshotText: String, currentText: String, maxLines: Int = 240) -> VersionDiffResult {
        let oldLines = splitLines(snapshotText, limit: maxLines), newLines = splitLines(currentText, limit: maxLines)
        let m = oldLines.count, n = newLines.count
        if oldLines == newLines {
            return VersionDiffResult(lines: oldLines.enumerated().map { VersionDiffLine(id: $0.offset, kind: .unchanged, text: $0.element) }, addedCount: 0, removedCount: 0)
        }
        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    dp[i][j] = oldLines[i] == newLines[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }
        var result: [VersionDiffLine] = [], added = 0, removed = 0, i = 0, j = 0, nextId = 0
        while i < m && j < n {
            if oldLines[i] == newLines[j] { result.append(VersionDiffLine(id: nextId, kind: .unchanged, text: oldLines[i])); i += 1; j += 1 }
            else if dp[i + 1][j] >= dp[i][j + 1] { result.append(VersionDiffLine(id: nextId, kind: .removed, text: oldLines[i])); removed += 1; i += 1 }
            else { result.append(VersionDiffLine(id: nextId, kind: .added, text: newLines[j])); added += 1; j += 1 }
            nextId += 1
        }
        while i < m { result.append(VersionDiffLine(id: nextId, kind: .removed, text: oldLines[i])); removed += 1; i += 1; nextId += 1 }
        while j < n { result.append(VersionDiffLine(id: nextId, kind: .added, text: newLines[j])); added += 1; j += 1; nextId += 1 }
        return VersionDiffResult(lines: result, addedCount: added, removedCount: removed)
    }

    private static func splitLines(_ text: String, limit: Int) -> [String] {
        let norm = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard !norm.isEmpty else { return [] }
        let parts = norm.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return parts.count > limit ? Array(parts.prefix(limit)) : parts
    }
}
