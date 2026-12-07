import Foundation
import CoreGraphics
import AexusCore
#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Theme & Color Helpers

/// Visual theme constants and deterministic color utilities for Aexus Knowledge Graph & Inspector.
public enum GraphTheme {
    /// Apple Notes signature Golden Yellow (`#E5A900`).
    public static let accentYellowHex: String = "#E5A900"

    /// Fallback folder color palette (Apple system accents) used when a folder has no explicit `colorHex`.
    public static let fallbackFolderPalette: [String] = [
        "#E5A900", // Golden Yellow
        "#007AFF", // Blue
        "#34C759", // Green
        "#AF52DE", // Purple
        "#FF9500", // Orange
        "#FF2D55", // Pink
        "#30B0C7", // Teal
        "#5856D6"  // Indigo
    ]

    /// Deterministic RGB components parsed from `#RGB`, `#RRGGBB`, or `#RRGGBBAA`.
    public struct RGBAComponents: Equatable, Hashable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
        public let alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }
    }

    public static func parseHexColor(_ hex: String?) -> RGBAComponents {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return RGBAComponents(red: 0.898, green: 0.663, blue: 0.0, alpha: 1.0)
        }
        let cleaned = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else {
            return RGBAComponents(red: 0.898, green: 0.663, blue: 0.0, alpha: 1.0)
        }

        switch cleaned.count {
        case 3:
            let r = Double((value & 0xF00) >> 8) / 15.0
            let g = Double((value & 0x0F0) >> 4) / 15.0
            let b = Double(value & 0x00F) / 15.0
            return RGBAComponents(red: r, green: g, blue: b, alpha: 1.0)
        case 6:
            let r = Double((value & 0xFF0000) >> 16) / 255.0
            let g = Double((value & 0x00FF00) >> 8) / 255.0
            let b = Double(value & 0x0000FF) / 255.0
            return RGBAComponents(red: r, green: g, blue: b, alpha: 1.0)
        case 8:
            let r = Double((value & 0xFF000000) >> 24) / 255.0
            let g = Double((value & 0x00FF0000) >> 16) / 255.0
            let b = Double((value & 0x0000FF00) >> 8) / 255.0
            let a = Double(value & 0x000000FF) / 255.0
            return RGBAComponents(red: r, green: g, blue: b, alpha: a)
        default:
            return RGBAComponents(red: 0.898, green: 0.663, blue: 0.0, alpha: 1.0)
        }
    }

    /// Deterministically resolves a folder's hex color using FNV-1a hashing when `colorHex` is absent.
    public static func resolvedFolderColorHex(folderId: UUID, explicitHex: String?) -> String {
        if let explicitHex = explicitHex?.trimmingCharacters(in: .whitespacesAndNewlines), !explicitHex.isEmpty {
            return explicitHex
        }
        let hash = DeterministicHash.fnv1a64(folderId.uuidString)
        let index = Int(hash % UInt64(fallbackFolderPalette.count))
        return fallbackFolderPalette[index]
    }

    #if canImport(SwiftUI)
    public static var accentYellow: Color {
        swiftUIColor(hex: accentYellowHex)
    }

    /// High-contrast amber ink for text and icons: warm Golden Yellow in Dark Mode,
    /// accessible deep amber (~5.2:1 on white) in Light Mode.
    public static func accessibleAccentInk(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? accentYellow
            : Color(.sRGB, red: 0.58, green: 0.39, blue: 0.02, opacity: 1.0)
    }

    public static func swiftUIColor(hex: String?, opacity: Double = 1.0) -> Color {
        let c = parseHexColor(hex)
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha * opacity)
    }
    #endif
}

/// Process-independent deterministic hash helpers so layout initialization is 100% reproducible.
public enum DeterministicHash {
    public static func fnv1a64(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    /// Deterministic unit value in `[0, 1)`.
    public static func unitDouble(seed: String) -> Double {
        let h = fnv1a64(seed)
        return Double(h & 0x001F_FFFF_FFFF_FFFF) / Double(0x0020_0000_0000_0000)
    }
}

// MARK: - Visualization Modes & Layout Protocol

/// Topology visualization modes for the Knowledge Graph.
public enum GraphVisualizationMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case forceGraph
    case radialLocal
    case mindmapReady

    public var id: String { rawValue }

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

    public var badgeText: String? {
        nil
    }
}

/// Common protocol for pluggable graph & Phase 2 mindmap layout engines.
public protocol GraphLayoutStrategy: Sendable {
    var mode: GraphVisualizationMode { get }
    var bounds: CGSize { get set }

    /// Initializes or updates target positions for a freshly built or resized graph.
    mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize)

    /// Advances the layout by `iterations` deterministic steps and returns residual kinetic energy.
    @discardableResult
    mutating func step(graph: inout KnowledgeGraph, iterations: Int) -> Double

    /// Re-energizes an interactive simulation (for example after dragging a node or pressing Re-heat).
    mutating func reheat(alpha: Double)

    /// Returns true once the layout has converged smoothly below its settle threshold.
    func isSettled(energy: Double) -> Bool
}

// MARK: - Core Graph Entities

/// Relationship type between two note nodes in the knowledge graph.
public enum GraphEdgeKind: String, Codable, Hashable, Sendable {
    case explicitLink
    case sharedTag
}

/// Visual and structural representation of a Note inside the Notes Flow Diagram & Knowledge Graph.
public struct GraphNode: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var folderId: UUID
    public var folderName: String
    public var folderColorHex: String
    public var degree: Int
    public var inDegree: Int
    public var outDegree: Int
    public var isLocked: Bool
    public var isPinned: Bool
    public var tags: [String]
    public var position: CGPoint
    public var velocity: CGVector
    public var isFixed: Bool
    /// Optional hop distance or tree depth populated by local subgraph, flow, radial, and mindmap layouts.
    public var hierarchyDepth: Int?
    /// Rich note preview & structured diagram card metadata (strictly redacted for locked notes).
    public var snippet: String
    public var wordCount: Int
    public var updatedAt: Date
    public var checklistTotal: Int
    public var checklistCompleted: Int
    public var hasTables: Bool
    public var hasAttachments: Bool
    public var hasSketches: Bool
    public var hasMath: Bool
    public var nodeCode: String
    public var layerIndex: Int
    public var orderInLayer: Int
    public var layerCountInRank: Int
    /// Branch orientation relative to central root/spine: `-1` = left/top, `0` = center/neutral, `+1` = right/bottom.
    public var branchSide: Int
    /// Deterministic main-branch color slot (`0...N`) inherited down each subtree for Xmind rainbow branch coloring.
    public var branchColorIndex: Int
    /// Measured content-aware node size in world points (`.zero` falls back to uniform `DiagramCardMetrics.cardSize`).
    public var visualSize: CGSize

    public init(
        id: UUID,
        title: String,
        folderId: UUID,
        folderName: String = "Notes",
        folderColorHex: String = GraphTheme.accentYellowHex,
        degree: Int = 0,
        inDegree: Int = 0,
        outDegree: Int = 0,
        isLocked: Bool = false,
        isPinned: Bool = false,
        tags: [String] = [],
        position: CGPoint = .zero,
        velocity: CGVector = .zero,
        isFixed: Bool = false,
        hierarchyDepth: Int? = nil,
        snippet: String = "",
        wordCount: Int = 0,
        updatedAt: Date = Date(timeIntervalSince1970: 0),
        checklistTotal: Int = 0,
        checklistCompleted: Int = 0,
        hasTables: Bool = false,
        hasAttachments: Bool = false,
        hasSketches: Bool = false,
        hasMath: Bool = false,
        nodeCode: String = "",
        layerIndex: Int = 0,
        orderInLayer: Int = 0,
        layerCountInRank: Int = 1,
        branchSide: Int = 0,
        branchColorIndex: Int = 0,
        visualSize: CGSize = .zero
    ) {
        self.id = id
        self.title = title
        self.folderId = folderId
        self.folderName = folderName
        self.folderColorHex = folderColorHex
        self.degree = degree
        self.inDegree = inDegree
        self.outDegree = outDegree
        self.isLocked = isLocked
        self.isPinned = isPinned
        self.tags = tags
        self.position = position
        self.velocity = velocity
        self.isFixed = isFixed
        self.hierarchyDepth = hierarchyDepth
        self.snippet = snippet
        self.wordCount = wordCount
        self.updatedAt = updatedAt
        self.checklistTotal = checklistTotal
        self.checklistCompleted = checklistCompleted
        self.hasTables = hasTables
        self.hasAttachments = hasAttachments
        self.hasSketches = hasSketches
        self.hasMath = hasMath
        self.nodeCode = nodeCode
        self.layerIndex = layerIndex
        self.orderInLayer = orderInLayer
        self.layerCountInRank = layerCountInRank
        self.branchSide = branchSide
        self.branchColorIndex = branchColorIndex
        self.visualSize = visualSize
    }

    /// Resolves this node's effective world-space bounding size, falling back cleanly when `visualSize` is unset.
    public func resolvedSize(fallback: CGSize) -> CGSize {
        if visualSize.width > 12 && visualSize.height > 12 && visualSize.width.isFinite && visualSize.height.isFinite {
            return visualSize
        }
        return fallback
    }

    /// Display-friendly title falling back when a note title is blank, formatting LaTeX for presentation only.
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return L10n.t("未命名笔记", "Untitled Note") }
        let formatted = LaTeXDisplayFormatter.formatForDisplay(trimmed)
        return formatted.isEmpty ? trimmed : formatted
    }

    /// Degree-weighted node radius in world points (clamped for visual balance).
    public var radius: CGFloat {
        let base: Double = isPinned ? 10.5 : 8.5
        let scaled = base + min(13.5, sqrt(Double(max(0, degree))) * 3.2)
        return CGFloat(min(24.0, max(8.0, scaled)))
    }

    public static func == (lhs: GraphNode, rhs: GraphNode) -> Bool {
        lhs.id == rhs.id &&
        lhs.title == rhs.title &&
        lhs.folderId == rhs.folderId &&
        lhs.folderName == rhs.folderName &&
        lhs.folderColorHex == rhs.folderColorHex &&
        lhs.degree == rhs.degree &&
        lhs.inDegree == rhs.inDegree &&
        lhs.outDegree == rhs.outDegree &&
        lhs.isLocked == rhs.isLocked &&
        lhs.isPinned == rhs.isPinned &&
        lhs.tags == rhs.tags &&
        lhs.position.x == rhs.position.x &&
        lhs.position.y == rhs.position.y &&
        lhs.velocity.dx == rhs.velocity.dx &&
        lhs.velocity.dy == rhs.velocity.dy &&
        lhs.isFixed == rhs.isFixed &&
        lhs.hierarchyDepth == rhs.hierarchyDepth &&
        lhs.snippet == rhs.snippet &&
        lhs.wordCount == rhs.wordCount &&
        lhs.updatedAt == rhs.updatedAt &&
        lhs.checklistTotal == rhs.checklistTotal &&
        lhs.checklistCompleted == rhs.checklistCompleted &&
        lhs.hasTables == rhs.hasTables &&
        lhs.hasAttachments == rhs.hasAttachments &&
        lhs.hasSketches == rhs.hasSketches &&
        lhs.hasMath == rhs.hasMath &&
        lhs.nodeCode == rhs.nodeCode &&
        lhs.layerIndex == rhs.layerIndex &&
        lhs.orderInLayer == rhs.orderInLayer &&
        lhs.layerCountInRank == rhs.layerCountInRank &&
        lhs.branchSide == rhs.branchSide &&
        lhs.branchColorIndex == rhs.branchColorIndex &&
        lhs.visualSize.width == rhs.visualSize.width &&
        lhs.visualSize.height == rhs.visualSize.height
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(title)
        hasher.combine(folderId)
        hasher.combine(degree)
        hasher.combine(isLocked)
        hasher.combine(isPinned)
        hasher.combine(tags)
        hasher.combine(position.x)
        hasher.combine(position.y)
        hasher.combine(isFixed)
        hasher.combine(hierarchyDepth)
        hasher.combine(snippet)
        hasher.combine(wordCount)
        hasher.combine(checklistTotal)
        hasher.combine(checklistCompleted)
        hasher.combine(nodeCode)
        hasher.combine(layerIndex)
        hasher.combine(orderInLayer)
        hasher.combine(layerCountInRank)
        hasher.combine(branchSide)
        hasher.combine(branchColorIndex)
        hasher.combine(visualSize.width)
        hasher.combine(visualSize.height)
    }
}

/// Directed explicit wiki-link edge or undirected subtle shared-tag edge between two notes.
public struct GraphEdge: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let sourceId: UUID
    public let targetId: UUID
    public let kind: GraphEdgeKind
    public var weight: Double
    public var sharedTags: [String]
    public var contextSnippet: String

    public var isDirected: Bool {
        kind == .explicitLink
    }

    public init(
        id: String? = nil,
        sourceId: UUID,
        targetId: UUID,
        kind: GraphEdgeKind,
        weight: Double = 1.0,
        sharedTags: [String] = [],
        contextSnippet: String = ""
    ) {
        if let id {
            self.id = id
        } else {
            switch kind {
            case .explicitLink:
                self.id = "link:\(sourceId.uuidString)->\(targetId.uuidString)"
            case .sharedTag:
                let a = sourceId.uuidString
                let b = targetId.uuidString
                self.id = a <= b ? "tag:\(a)<->\(b)" : "tag:\(b)<->\(a)"
            }
        }
        self.sourceId = sourceId
        self.targetId = targetId
        self.kind = kind
        self.weight = weight
        self.sharedTags = sharedTags
        self.contextSnippet = contextSnippet
    }
}

/// Complete knowledge graph data structure supporting global build and local k-hop extraction.
public struct KnowledgeGraph: Equatable, Sendable {
    public var nodes: [GraphNode]
    public var edges: [GraphEdge]

    public init(nodes: [GraphNode] = [], edges: [GraphEdge] = []) {
        self.nodes = nodes
        self.edges = edges
    }

    public var isEmpty: Bool {
        nodes.isEmpty
    }

    public var explicitEdgeCount: Int {
        edges.reduce(into: 0) { count, edge in
            if edge.kind == .explicitLink { count += 1 }
        }
    }

    public var sharedTagEdgeCount: Int {
        edges.reduce(into: 0) { count, edge in
            if edge.kind == .sharedTag { count += 1 }
        }
    }

    public func node(for id: UUID) -> GraphNode? {
        nodes.first(where: { $0.id == id })
    }

    public func indexOfNode(_ id: UUID) -> Int? {
        nodes.firstIndex(where: { $0.id == id })
    }

    /// Returns all directly connected neighbor node IDs (undirected across explicit & tag edges).
    public func neighbors(of id: UUID) -> Set<UUID> {
        var result = Set<UUID>()
        for edge in edges {
            if edge.sourceId == id {
                result.insert(edge.targetId)
            } else if edge.targetId == id {
                result.insert(edge.sourceId)
            }
        }
        return result
    }

    /// Returns all edges connected to a given node ID.
    public func incidentEdges(of id: UUID) -> [GraphEdge] {
        edges.filter { $0.sourceId == id || $0.targetId == id }
    }

    /// Projects the same node and edge set for the canvas and CLI. Local scope is measured
    /// before searching so a text filter cannot change a note's hop distance.
    public func projected(
        local: Bool,
        focusNoteId: UUID?,
        depth: Int,
        folderId: UUID?,
        searchQuery: String
    ) -> (graph: KnowledgeGraph, focusNoteId: UUID?) {
        let available = folderId.map { folder in inducedSubgraph(nodes.filter { $0.folderId == folder }) } ?? self
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ node: GraphNode) -> Bool {
            query.isEmpty
                || node.title.localizedStandardContains(query)
                || node.displayTitle.localizedStandardContains(query)
                || node.folderName.localizedStandardContains(query)
                || node.tags.contains { $0.localizedStandardContains(query) }
        }

        let focus = focusNoteId.flatMap { available.node(for: $0)?.id }
            ?? available.nodes.lazy.filter(matches).max { lhs, rhs in
                lhs.degree == rhs.degree ? lhs.id > rhs.id : lhs.degree < rhs.degree
            }?.id

        let scope = local ? focus.map { available.extractLocalSubgraph(centerNoteId: $0, depth: depth) } ?? KnowledgeGraph() : available
        let result = query.isEmpty ? scope : scope.inducedSubgraph(scope.nodes.filter(matches))
        return (result, focus)
    }

    /// Builds a deterministic graph from notes, folders, and links with optional shared-tag edges and filters.
    public static func build(
        notes: [Note],
        folders: [Folder],
        links: [NoteLink],
        includeSharedTagEdges: Bool = false,
        includeDeletedNotes: Bool = false,
        folderFilterId: UUID? = nil,
        searchQuery: String = "",
        maxSharedTagCliqueSize: Int = 40
    ) -> KnowledgeGraph {
        let foldersById: [UUID: Folder] = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. Filter and deterministically sort active notes.
        let filteredNotes = notes
            .filter { note in
                if !includeDeletedNotes && note.isDeleted {
                    return false
                }
                if let folderFilterId, note.folderId != folderFilterId {
                    return false
                }
                if !trimmedQuery.isEmpty {
                    let titleMatch = note.title.lowercased().contains(trimmedQuery)
                        || LaTeXDisplayFormatter.formatForDisplay(note.title).lowercased().contains(trimmedQuery)
                    let tagMatch = !note.isLocked && note.tags.contains { $0.lowercased().contains(trimmedQuery) }
                    let folderMatch = (foldersById[note.folderId]?.name.lowercased().contains(trimmedQuery) ?? false)
                    if !(titleMatch || tagMatch || folderMatch) {
                        return false
                    }
                }
                return true
            }
            .sorted { $0.id < $1.id }

        let activeIds = Set(filteredNotes.map(\.id))

        // 2. Build explicit directed edges (deduplicated, no self-loops, no dangling endpoints).
        var explicitByKey: [String: GraphEdge] = [:]
        for link in links {
            guard link.sourceNoteId != link.targetNoteId,
                  activeIds.contains(link.sourceNoteId),
                  activeIds.contains(link.targetNoteId) else {
                continue
            }
            let key = "link:\(link.sourceNoteId.uuidString)->\(link.targetNoteId.uuidString)"
            if explicitByKey[key] == nil {
                explicitByKey[key] = GraphEdge(
                    id: key,
                    sourceId: link.sourceNoteId,
                    targetId: link.targetNoteId,
                    kind: .explicitLink,
                    weight: 1.0,
                    sharedTags: [],
                    contextSnippet: link.contextSnippet
                )
            }
        }

        // 3. Optionally build subtle undirected shared-tag edges.
        var sharedTagEdges: [GraphEdge] = []
        if includeSharedTagEdges && filteredNotes.count > 1 {
            var notesByTag: [String: [UUID]] = [:]
            for note in filteredNotes where !note.isLocked {
                var seenForNote = Set<String>()
                for rawTag in note.tags {
                    let normalized = rawTag
                        .trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
                        .lowercased()
                    guard !normalized.isEmpty, seenForNote.insert(normalized).inserted else { continue }
                    notesByTag[normalized, default: []].append(note.id)
                }
            }

            struct UnorderedPair: Hashable {
                let first: UUID
                let second: UUID
                init(_ a: UUID, _ b: UUID) {
                    if a <= b {
                        self.first = a
                        self.second = b
                    } else {
                        self.first = b
                        self.second = a
                    }
                }
            }

            var sharedTagsByPair: [UnorderedPair: [String]] = [:]
            for tag in notesByTag.keys.sorted() {
                guard let group = notesByTag[tag], group.count >= 2 else { continue }
                // Filtered notes are already in UUID order.
                let orderedGroup = group
                if orderedGroup.count <= maxSharedTagCliqueSize {
                    for i in 0..<(orderedGroup.count - 1) {
                        for j in (i + 1)..<orderedGroup.count {
                            let pair = UnorderedPair(orderedGroup[i], orderedGroup[j])
                            sharedTagsByPair[pair, default: []].append(tag)
                        }
                    }
                } else {
                    // Guard against quadratic blowup on ubiquitous tags by connecting each node to its 2 nearest deterministic neighbors.
                    for i in 0..<orderedGroup.count {
                        let next1 = orderedGroup[(i + 1) % orderedGroup.count]
                        let next2 = orderedGroup[(i + 2) % orderedGroup.count]
                        sharedTagsByPair[UnorderedPair(orderedGroup[i], next1), default: []].append(tag)
                        if next2 != orderedGroup[i] {
                            sharedTagsByPair[UnorderedPair(orderedGroup[i], next2), default: []].append(tag)
                        }
                    }
                }
            }

            sharedTagEdges = sharedTagsByPair.map { pair, tags in
                let uniqueSortedTags = Array(Set(tags)).sorted()
                let weight = min(1.0, 0.35 * Double(uniqueSortedTags.count))
                return GraphEdge(
                    sourceId: pair.first,
                    targetId: pair.second,
                    kind: .sharedTag,
                    weight: weight,
                    sharedTags: uniqueSortedTags,
                    contextSnippet: uniqueSortedTags.map { "#\($0)" }.joined(separator: " ")
                )
            }
            .sorted { $0.id < $1.id }
        }

        let explicitEdges = explicitByKey.values.sorted { $0.id < $1.id }
        let allEdges = explicitEdges + sharedTagEdges

        // 4. Compute degrees cleanly.
        var degreeMap: [UUID: Int] = [:]
        var inDegreeMap: [UUID: Int] = [:]
        var outDegreeMap: [UUID: Int] = [:]
        for edge in allEdges {
            degreeMap[edge.sourceId, default: 0] += 1
            degreeMap[edge.targetId, default: 0] += 1
            if edge.kind == .explicitLink {
                outDegreeMap[edge.sourceId, default: 0] += 1
                inDegreeMap[edge.targetId, default: 0] += 1
            }
        }

        // 5. Build GraphNode instances with resolved folder & redacted note metadata.
        let builtNodes: [GraphNode] = filteredNotes.map { note in
            let folder = foldersById[note.folderId]
            let folderName = folder?.name ?? "Notes"
            let folderColorHex = GraphTheme.resolvedFolderColorHex(
                folderId: note.folderId,
                explicitHex: folder?.colorHex
            )
            let isLocked = note.isLocked
            let checklistProgress: ChecklistProgress = (!isLocked && note.hasChecklist)
                ? OutlineExtractor.checklistProgress(from: note.document)
                : ChecklistProgress(total: 0, completed: 0)
            let safeSnippet: String
            if isLocked {
                safeSnippet = ""
            } else {
                // Filter out auto-generated diagram link footer lines ("→ NoteA · NoteB") so topic pills show real content only.
                let cleanedLines = note.snippet
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && !$0.hasPrefix("→ ") && $0 != "→" }
                let raw = cleanedLines.joined(separator: " ")
                let formatted = LaTeXDisplayFormatter.formatForDisplay(raw)
                safeSnippet = formatted.count > 120 ? String(formatted.prefix(119)) + "…" : formatted
            }

            return GraphNode(
                id: note.id,
                title: note.title,
                folderId: note.folderId,
                folderName: folderName,
                folderColorHex: folderColorHex,
                degree: degreeMap[note.id, default: 0],
                inDegree: inDegreeMap[note.id, default: 0],
                outDegree: outDegreeMap[note.id, default: 0],
                isLocked: isLocked,
                isPinned: note.isPinned,
                tags: isLocked ? [] : note.tags,
                position: .zero,
                velocity: .zero,
                isFixed: false,
                hierarchyDepth: nil,
                snippet: safeSnippet,
                wordCount: isLocked ? 0 : max(0, note.wordCount),
                updatedAt: note.updatedAt,
                checklistTotal: checklistProgress.total,
                checklistCompleted: checklistProgress.completed,
                hasTables: isLocked ? false : note.hasTables,
                hasAttachments: isLocked ? false : note.hasAttachments,
                hasSketches: isLocked ? false : note.hasSketches,
                hasMath: isLocked ? false : note.hasMath
            )
        }

        return KnowledgeGraph(nodes: builtNodes, edges: allEdges)
    }

    /// Extracts the induced k-hop local neighborhood around `centerNoteId` (typically 1-hop or 2-hop).
    public func extractLocalSubgraph(centerNoteId: UUID, depth: Int = 1) -> KnowledgeGraph {
        let clampedDepth = max(0, min(depth, 6))
        guard node(for: centerNoteId) != nil else {
            return KnowledgeGraph(nodes: [], edges: [])
        }

        var adjacency: [UUID: [UUID]] = [:]
        for edge in edges {
            adjacency[edge.sourceId, default: []].append(edge.targetId)
            adjacency[edge.targetId, default: []].append(edge.sourceId)
        }

        var distances: [UUID: Int] = [centerNoteId: 0]
        var queue: [UUID] = [centerNoteId]
        var head = 0

        while head < queue.count {
            let current = queue[head]
            head += 1
            let currentDepth = distances[current] ?? 0
            guard currentDepth < clampedDepth else { continue }

            for neighbor in adjacency[current] ?? [] where distances[neighbor] == nil {
                distances[neighbor] = currentDepth + 1
                queue.append(neighbor)
            }
        }

        let included = nodes.compactMap { node -> GraphNode? in
            guard let distance = distances[node.id] else { return nil }
            var copy = node
            copy.hierarchyDepth = distance
            return copy
        }
        return inducedSubgraph(included)
    }

    private func inducedSubgraph(_ included: [GraphNode]) -> KnowledgeGraph {
        let includedIds = Set(included.map(\.id))
        let subEdges = edges.filter { includedIds.contains($0.sourceId) && includedIds.contains($0.targetId) }

        var degreeMap: [UUID: Int] = [:]
        var inDegreeMap: [UUID: Int] = [:]
        var outDegreeMap: [UUID: Int] = [:]
        for edge in subEdges {
            degreeMap[edge.sourceId, default: 0] += 1
            degreeMap[edge.targetId, default: 0] += 1
            if edge.kind == .explicitLink {
                outDegreeMap[edge.sourceId, default: 0] += 1
                inDegreeMap[edge.targetId, default: 0] += 1
            }
        }

        let subNodes = included.map { node in
            var copy = node
            copy.degree = degreeMap[node.id, default: 0]
            copy.inDegree = inDegreeMap[node.id, default: 0]
            copy.outDegree = outDegreeMap[node.id, default: 0]
            return copy
        }

        return KnowledgeGraph(nodes: subNodes, edges: subEdges)
    }
}

// MARK: - Deterministic Force-Directed Layout Engine

/// Tunable physics parameters for `ForceDirectedGraphLayout`.
public struct ForceLayoutConfiguration: Equatable, Sendable {
    public var repulsionStrength: Double
    public var springStrength: Double
    public var idealEdgeLength: Double
    public var sharedTagEdgeLengthMultiplier: Double
    public var sharedTagSpringMultiplier: Double
    public var centerGravity: Double
    public var damping: Double
    public var timeStep: Double
    public var maxVelocity: Double
    public var minDistance: Double
    public var collisionPadding: Double
    public var boundaryMargin: Double
    public var settleThreshold: Double

    public init(
        repulsionStrength: Double = 18500.0,
        springStrength: Double = 0.044,
        idealEdgeLength: Double = 192.0,
        sharedTagEdgeLengthMultiplier: Double = 1.35,
        sharedTagSpringMultiplier: Double = 0.35,
        centerGravity: Double = 0.012,
        damping: Double = 0.84,
        timeStep: Double = 0.85,
        maxVelocity: Double = 26.0,
        minDistance: Double = 12.0,
        collisionPadding: Double = 24.0,
        boundaryMargin: Double = 44.0,
        settleThreshold: Double = 0.14
    ) {
        self.repulsionStrength = repulsionStrength
        self.springStrength = springStrength
        self.idealEdgeLength = idealEdgeLength
        self.sharedTagEdgeLengthMultiplier = sharedTagEdgeLengthMultiplier
        self.sharedTagSpringMultiplier = sharedTagSpringMultiplier
        self.centerGravity = centerGravity
        self.damping = damping
        self.timeStep = timeStep
        self.maxVelocity = maxVelocity
        self.minDistance = minDistance
        self.collisionPadding = collisionPadding
        self.boundaryMargin = boundaryMargin
        self.settleThreshold = settleThreshold
    }

    /// Compact preset calibrated for the Inspector's Mini Local Graph (~260×180pt).
    public static let mini = ForceLayoutConfiguration(
        repulsionStrength: 2200.0,
        springStrength: 0.065,
        idealEdgeLength: 58.0,
        sharedTagEdgeLengthMultiplier: 1.25,
        sharedTagSpringMultiplier: 0.35,
        centerGravity: 0.055,
        damping: 0.82,
        timeStep: 0.85,
        maxVelocity: 18.0,
        minDistance: 10.0,
        collisionPadding: 8.0,
        boundaryMargin: 20.0,
        settleThreshold: 0.12
    )
}

/// Deterministic Coulomb-Hooke force-directed layout engine.
/// Guaranteed zero NaNs/Infinities, bounded coordinates, and reproducible seeding.
public struct ForceDirectedGraphLayout: GraphLayoutStrategy, Sendable {
    public let mode: GraphVisualizationMode = .forceGraph
    public var bounds: CGSize
    public var configuration: ForceLayoutConfiguration
    public private(set) var alpha: Double = 1.0
    public var alphaDecay: Double = 0.988
    public var alphaMin: Double = 0.04

    private struct EdgeEndpoints: Sendable {
        let sourceId: UUID
        let targetId: UUID
    }

    private struct ResolvedEdge: Sendable {
        let source: Int
        let target: Int
        let edgeIndex: Int
    }

    private struct Position: Sendable {
        let x: Double
        let y: Double
    }

    private var topologyNodeIDs: [UUID] = []
    private var topologyEndpoints: [EdgeEndpoints] = []
    private var topologyIndexByID: [UUID: Int] = [:]
    private var topologyResolvedEdges: [ResolvedEdge] = []
    private var scratchForcesX: [Double] = []
    private var scratchForcesY: [Double] = []
    private var scratchPositions: [Position] = []
    private var scratchRadii: [CGFloat] = []

    public init(
        bounds: CGSize = CGSize(width: 800, height: 600),
        configuration: ForceLayoutConfiguration = ForceLayoutConfiguration()
    ) {
        self.bounds = Self.sanitizedSize(bounds)
        self.configuration = configuration
    }

    public mutating func reheat(alpha: Double = 0.9) {
        self.alpha = max(alphaMin, min(1.0, alpha.isFinite ? alpha : 0.9))
    }

    public func isSettled(energy: Double) -> Bool {
        guard energy.isFinite else { return true }
        return energy < configuration.settleThreshold && alpha <= alphaMin + 0.02
    }

    /// Deterministically seeds node positions in a golden-angle spiral within `size`.
    public mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize) {
        prepare(graph: &graph, centerNoteId: centerNoteId, in: size, preserveExistingPositions: false)
    }

    public mutating func prepare(
        graph: inout KnowledgeGraph,
        centerNoteId: UUID?,
        in size: CGSize,
        preserveExistingPositions: Bool
    ) {
        bounds = Self.sanitizedSize(size)
        alpha = 1.0
        if graph.nodes.count <= 1 { resetWorkingStorage() }
        guard !graph.nodes.isEmpty else { return }

        let center = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        let worldBounds = effectiveBoundsRect(nodeCount: graph.nodes.count)
        let usableRadius = max(24.0, min(worldBounds.width, worldBounds.height) * 0.36)
        let goldenAngle = 2.399963229728653 // pi * (3 - sqrt(5))

        let orderedIndices: [Int] = graph.nodes.indices.sorted { lhs, rhs in
            let leftIsCenter = graph.nodes[lhs].id == centerNoteId
            let rightIsCenter = graph.nodes[rhs].id == centerNoteId
            if leftIsCenter != rightIsCenter { return leftIsCenter }
            return graph.nodes[lhs].id < graph.nodes[rhs].id
        }

        let countDouble = Double(max(1, graph.nodes.count))
        for (rank, idx) in orderedIndices.enumerated() {
            let existing = graph.nodes[idx].position
            let hasValidExisting = preserveExistingPositions &&
                existing.x.isFinite &&
                existing.y.isFinite &&
                (abs(existing.x) > 0.001 || abs(existing.y) > 0.001)

            if !hasValidExisting {
                if rank == 0 && (graph.nodes.count == 1 || graph.nodes[idx].id == centerNoteId) {
                    graph.nodes[idx].position = center
                } else {
                    let jitter = DeterministicHash.unitDouble(seed: graph.nodes[idx].id.uuidString) * 0.15
                    let normalizedRadius = sqrt(Double(rank + 1) / countDouble)
                    let r = usableRadius * normalizedRadius * (0.9 + jitter)
                    let angle = Double(rank) * goldenAngle
                    let x = center.x + CGFloat(cos(angle) * r)
                    let y = center.y + CGFloat(sin(angle) * r)
                    graph.nodes[idx].position = clampToBounds(CGPoint(x: x, y: y), in: worldBounds)
                }
            } else {
                graph.nodes[idx].position = clampToBounds(existing, in: worldBounds)
            }
            graph.nodes[idx].velocity = .zero
        }
    }

    /// Synchronously advances the force-directed physics simulation by `iterations` steps.
    /// Returns mean kinetic displacement per node (guaranteed finite).
    @discardableResult
    public mutating func step(graph: inout KnowledgeGraph, iterations: Int = 1) -> Double {
        let count = graph.nodes.count
        if count <= 1 { resetWorkingStorage() }
        guard count > 0, iterations > 0 else { return 0.0 }

        if count == 1 {
            if !graph.nodes[0].isFixed {
                let center = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
                let curX = graph.nodes[0].position.x.isFinite ? graph.nodes[0].position.x : center.x
                let curY = graph.nodes[0].position.y.isFinite ? graph.nodes[0].position.y : center.y
                let dx = (center.x - curX) * 0.25
                let dy = (center.y - curY) * 0.25
                graph.nodes[0].position = clampToBounds(
                    CGPoint(x: curX + dx, y: curY + dy),
                    in: effectiveBoundsRect(nodeCount: 1)
                )
                graph.nodes[0].velocity = .zero
            }
            alpha = alphaMin
            return 0.0
        }

        for i in 0..<count {
            if !graph.nodes[i].position.x.isFinite || !graph.nodes[i].position.y.isFinite {
                graph.nodes[i].position = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
            }
            if !graph.nodes[i].velocity.dx.isFinite || !graph.nodes[i].velocity.dy.isFinite {
                graph.nodes[i].velocity = .zero
            }
        }

        refreshTopology(for: graph)

        // Move reusable buffers into local storage so mutation does not create COW aliases.
        var forcesX: [Double] = []
        var forcesY: [Double] = []
        var positions: [Position] = []
        var radii: [CGFloat] = []
        swap(&forcesX, &scratchForcesX)
        swap(&forcesY, &scratchForcesY)
        swap(&positions, &scratchPositions)
        swap(&radii, &scratchRadii)
        defer {
            swap(&forcesX, &scratchForcesX)
            swap(&forcesY, &scratchForcesY)
            swap(&positions, &scratchPositions)
            swap(&radii, &scratchRadii)
        }

        if forcesX.count != count { forcesX = Array(repeating: 0.0, count: count) }
        if forcesY.count != count { forcesY = Array(repeating: 0.0, count: count) }
        if positions.count != count {
            positions = Array(repeating: Position(x: 0.0, y: 0.0), count: count)
        }
        if radii.count != count { radii = Array(repeating: 0.0, count: count) }

        let centerX = Double(bounds.width) * 0.5
        let centerY = Double(bounds.height) * 0.5
        let minDist = max(1.0, configuration.minDistance)
        let minDistSq = minDist * minDist
        let repulsion = configuration.repulsionStrength
        let damping = max(0.1, min(0.99, configuration.damping))
        let dt = max(0.05, min(2.0, configuration.timeStep))
        let maxVel = max(1.0, configuration.maxVelocity)
        let worldBounds = effectiveBoundsRect(nodeCount: count)
        for i in 0..<count { radii[i] = graph.nodes[i].radius }
        let exactRepulsion = count <= 192
        let halfCount = (count - 1) / 2
        let repulsionSampleCount = min(48, halfCount)
        let sampleWeight = exactRepulsion ? 1.0 : Double(halfCount) / Double(repulsionSampleCount)

        var lastMeanSpeed = 0.0

        for _ in 0..<iterations {
            for i in 0..<count {
                forcesX[i] = 0.0
                forcesY[i] = 0.0
            }

            // Sample a rotating, evenly spaced set of pairs on large graphs. Smaller graphs keep exact forces.
            for i in 0..<count {
                positions[i] = Position(
                    x: Double(graph.nodes[i].position.x),
                    y: Double(graph.nodes[i].position.y)
                )
            }
            let phase = exactRepulsion ? 0 : Int((1 - alpha) * 1000) % halfCount
            for i in 0..<count {
                let xi = positions[i].x
                let yi = positions[i].y
                let ri = Double(radii[i])
                let samples = exactRepulsion ? count - i - 1 : repulsionSampleCount

                for sample in 0..<samples {
                    let j = exactRepulsion ? i + 1 + sample : (i + 1 + (sample * halfCount / samples + phase) % halfCount) % count
                    var dx = positions[j].x - xi
                    var dy = positions[j].y - yi
                    var distSq = dx * dx + dy * dy

                    if distSq < 1e-6 {
                        let angle = Double((i * 31 + j * 17) % 360) * (.pi / 180.0)
                        dx = cos(angle) * 0.5
                        dy = sin(angle) * 0.5
                        distSq = 0.25
                    }

                    let clampedDistSq = max(distSq, minDistSq)
                    let dist = sqrt(distSq)
                    let safeDist = max(dist, 0.001)
                    let ux = dx / safeDist
                    let uy = dy / safeDist

                    var forceMag = repulsion / clampedDistSq * sampleWeight
                    let minAllowed = ri + Double(radii[j]) + configuration.collisionPadding
                    if dist < minAllowed {
                        forceMag += (minAllowed - dist) * 0.9
                    }

                    let fx = ux * forceMag
                    let fy = uy * forceMag
                    forcesX[i] -= fx
                    forcesY[i] -= fy
                    forcesX[j] += fx
                    forcesY[j] += fy
                }
            }

            // 2. Hooke spring attraction along edges.
            for resolved in topologyResolvedEdges {
                let s = resolved.source
                let t = resolved.target
                let edge = graph.edges[resolved.edgeIndex]
                let dx = Double(graph.nodes[t].position.x - graph.nodes[s].position.x)
                let dy = Double(graph.nodes[t].position.y - graph.nodes[s].position.y)
                let dist = max(sqrt(dx * dx + dy * dy), 0.001)

                let restLength: Double
                let springK: Double
                switch edge.kind {
                case .explicitLink:
                    restLength = configuration.idealEdgeLength
                    springK = configuration.springStrength * max(0.5, edge.weight)
                case .sharedTag:
                    restLength = configuration.idealEdgeLength * configuration.sharedTagEdgeLengthMultiplier
                    springK = configuration.springStrength * configuration.sharedTagSpringMultiplier * max(0.25, edge.weight)
                }

                let displacement = dist - restLength
                let forceMag = springK * displacement
                let fx = (dx / dist) * forceMag
                let fy = (dy / dist) * forceMag

                forcesX[s] += fx
                forcesY[s] += fy
                forcesX[t] -= fx
                forcesY[t] -= fy
            }

            // 3. Center gravity + semi-implicit Euler integration with damping and clamping.
            var totalSpeed = 0.0
            let effectiveScale = max(alphaMin, alpha)

            for i in 0..<count {
                if graph.nodes[i].isFixed {
                    graph.nodes[i].velocity = .zero
                    continue
                }

                let x = Double(graph.nodes[i].position.x)
                let y = Double(graph.nodes[i].position.y)

                let gravityBoost = graph.nodes[i].degree == 0 ? 1.35 : 1.0
                forcesX[i] += (centerX - x) * configuration.centerGravity * gravityBoost
                forcesY[i] += (centerY - y) * configuration.centerGravity * gravityBoost

                var vx = (Double(graph.nodes[i].velocity.dx) + forcesX[i] * dt * effectiveScale) * damping
                var vy = (Double(graph.nodes[i].velocity.dy) + forcesY[i] * dt * effectiveScale) * damping

                if !vx.isFinite { vx = 0.0 }
                if !vy.isFinite { vy = 0.0 }

                let speed = sqrt(vx * vx + vy * vy)
                if speed > maxVel {
                    let scale = maxVel / speed
                    vx *= scale
                    vy *= scale
                }

                let nextPoint = clampToBounds(
                    CGPoint(x: x + vx * dt, y: y + vy * dt),
                    in: worldBounds
                )
                graph.nodes[i].position = nextPoint
                graph.nodes[i].velocity = CGVector(dx: vx, dy: vy)
                totalSpeed += min(speed, maxVel)
            }

            alpha = max(alphaMin, alpha * alphaDecay)
            lastMeanSpeed = totalSpeed / Double(count)
        }

        return lastMeanSpeed.isFinite ? lastMeanSpeed : 0.0
    }

    private mutating func resetWorkingStorage() {
        topologyNodeIDs = []
        topologyEndpoints = []
        topologyIndexByID = [:]
        topologyResolvedEdges = []
        scratchForcesX = []
        scratchForcesY = []
        scratchPositions = []
        scratchRadii = []
    }

    private mutating func refreshTopology(for graph: KnowledgeGraph) {
        var nodesMatch = topologyNodeIDs.count == graph.nodes.count
        if nodesMatch {
            for i in graph.nodes.indices {
                if topologyNodeIDs[i] != graph.nodes[i].id {
                    nodesMatch = false
                    break
                }
            }
        }

        var edgesMatch = nodesMatch && topologyEndpoints.count == graph.edges.count
        if edgesMatch {
            for i in graph.edges.indices {
                let edge = graph.edges[i]
                let endpoints = topologyEndpoints[i]
                if endpoints.sourceId != edge.sourceId || endpoints.targetId != edge.targetId {
                    edgesMatch = false
                    break
                }
            }
        }
        guard !nodesMatch || !edgesMatch else { return }

        if !nodesMatch {
            var nodeIDs: [UUID] = []
            var indices: [UUID: Int] = [:]
            nodeIDs.reserveCapacity(graph.nodes.count)
            indices.reserveCapacity(graph.nodes.count)
            for i in graph.nodes.indices {
                let id = graph.nodes[i].id
                nodeIDs.append(id)
                indices[id] = i
            }
            topologyNodeIDs = nodeIDs
            topologyIndexByID = indices
        }

        var endpoints: [EdgeEndpoints] = []
        var resolved: [ResolvedEdge] = []
        endpoints.reserveCapacity(graph.edges.count)
        resolved.reserveCapacity(graph.edges.count)
        for (edgeIndex, edge) in graph.edges.enumerated() {
            endpoints.append(EdgeEndpoints(sourceId: edge.sourceId, targetId: edge.targetId))
            guard let source = topologyIndexByID[edge.sourceId],
                  let target = topologyIndexByID[edge.targetId],
                  source != target else { continue }
            resolved.append(ResolvedEdge(source: source, target: target, edgeIndex: edgeIndex))
        }
        topologyEndpoints = endpoints
        topologyResolvedEdges = resolved
    }

    /// Computes dynamic finite layout bounds expanding gracefully for large graphs while staying strictly bounded.
    public func effectiveBoundsRect(nodeCount: Int) -> CGRect {
        let baseW = max(120.0, Double(bounds.width))
        let baseH = max(120.0, Double(bounds.height))
        let margin = min(configuration.boundaryMargin, min(baseW, baseH) * 0.14)

        let expansionFactor: Double
        if nodeCount <= 24 {
            expansionFactor = 1.0
        } else {
            expansionFactor = min(3.2, 1.0 + sqrt(Double(nodeCount - 24)) * 0.22)
        }

        let worldW = baseW * expansionFactor
        let worldH = baseH * expansionFactor
        let minX = (baseW - worldW) * 0.5 + margin
        let minY = (baseH - worldH) * 0.5 + margin
        let maxX = (baseW + worldW) * 0.5 - margin
        let maxY = (baseH + worldH) * 0.5 - margin

        return CGRect(
            x: minX,
            y: minY,
            width: max(10.0, maxX - minX),
            height: max(10.0, maxY - minY)
        )
    }

    private func clampToBounds(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        let rawX = point.x.isFinite ? point.x : rect.midX
        let rawY = point.y.isFinite ? point.y : rect.midY
        return CGPoint(
            x: min(rect.maxX, max(rect.minX, rawX)),
            y: min(rect.maxY, max(rect.minY, rawY))
        )
    }

    private static func sanitizedSize(_ size: CGSize) -> CGSize {
        let w = (size.width.isFinite && size.width > 40) ? size.width : 800
        let h = (size.height.isFinite && size.height > 40) ? size.height : 600
        return CGSize(width: w, height: h)
    }
}

// MARK: - Radial Local Layout (Concentric Hops)

/// Concentric radial layout placing a focus note at the origin with 1-hop, 2-hop, and outer rings.
public struct RadialLocalGraphLayout: GraphLayoutStrategy, Sendable {
    public let mode: GraphVisualizationMode = .radialLocal
    public var bounds: CGSize
    public private(set) var alpha: Double = 1.0
    public var alphaDecay: Double = 0.90
    public var alphaMin: Double = 0.02
    public var ringSpacing: CGFloat { max(56, min(bounds.width, bounds.height) * 0.19) }
    private var targets: [UUID: CGPoint] = [:]
    private var pendingJitterAlpha: Double = 0.0
    private var reheatGeneration: UInt64 = 0

    public init(bounds: CGSize = CGSize(width: 800, height: 600)) {
        self.bounds = bounds
    }

    /// Injects deterministic kinetic energy so radial rings spring outward and smoothly re-settle.
    public mutating func reheat(alpha: Double = 1.0) {
        let clamped = max(0.05, min(1.0, alpha.isFinite ? alpha : 1.0))
        reheatGeneration &+= 1
        self.alpha = max(self.alpha, clamped)
        pendingJitterAlpha = max(pendingJitterAlpha, clamped)
    }

    public func isSettled(energy: Double) -> Bool {
        guard energy.isFinite else { return true }
        return pendingJitterAlpha <= 0.0 && energy < 0.25 && alpha <= 0.25
    }

    public mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize) {
        bounds = CGSize(
            width: (size.width.isFinite && size.width > 40) ? size.width : 800,
            height: (size.height.isFinite && size.height > 40) ? size.height : 600
        )
        targets.removeAll()
        alpha = 1.0
        pendingJitterAlpha = 0.0
        guard !graph.nodes.isEmpty else { return }

        let center = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        let rootId = centerNoteId.flatMap { id in graph.node(for: id)?.id }
            ?? graph.nodes.max(by: { lhs, rhs in
                if lhs.degree != rhs.degree { return lhs.degree < rhs.degree }
                return lhs.id > rhs.id
            })?.id
            ?? graph.nodes[0].id

        var depthById: [UUID: Int] = [:]
        let hasProjectedDepths = graph.nodes.allSatisfy { $0.hierarchyDepth != nil }
        if hasProjectedDepths {
            depthById = Dictionary(uniqueKeysWithValues: graph.nodes.compactMap { node in
                node.hierarchyDepth.map { (node.id, $0) }
            })
        } else {
            var adjacency: [UUID: [UUID]] = [:]
            for edge in graph.edges {
                adjacency[edge.sourceId, default: []].append(edge.targetId)
                adjacency[edge.targetId, default: []].append(edge.sourceId)
            }
            depthById[rootId] = 0
            var queue = [rootId]
            var head = 0
            while head < queue.count {
                let cur = queue[head]
                head += 1
                let d = depthById[cur] ?? 0
                for neighbor in adjacency[cur] ?? [] where depthById[neighbor] == nil {
                    depthById[neighbor] = d + 1
                    queue.append(neighbor)
                }
            }
        }

        let maxConnectedDepth = depthById.values.max() ?? 0
        var rings: [Int: [UUID]] = [:]
        for idx in graph.nodes.indices {
            let id = graph.nodes[idx].id
            let ring = depthById[id] ?? (maxConnectedDepth + 1)
            graph.nodes[idx].hierarchyDepth = ring
            rings[ring, default: []].append(id)
        }

        for (ring, ids) in rings {
            let sortedIds = ids.sorted()
            if ring == 0 {
                for id in sortedIds {
                    targets[id] = center
                }
                continue
            }
            let radius = ringSpacing * CGFloat(ring)
            let count = max(1, sortedIds.count)
            let phase = Double(ring) * 0.35
            for (index, id) in sortedIds.enumerated() {
                let angle = phase + (Double(index) / Double(count)) * (.pi * 2.0)
                targets[id] = CGPoint(
                    x: center.x + CGFloat(cos(angle) * radius),
                    y: center.y + CGFloat(sin(angle) * radius)
                )
            }
        }
    }

    @discardableResult
    public mutating func step(graph: inout KnowledgeGraph, iterations: Int = 1) -> Double {
        guard !graph.nodes.isEmpty, iterations > 0 else { return 0.0 }
        let springStiffness: Double = 0.28
        let velocityDamping: Double = 0.62
        let centerX = Double(bounds.width) * 0.5
        let centerY = Double(bounds.height) * 0.5
        var meanEnergy = 0.0

        for _ in 0..<iterations {
            let jitterAlpha = pendingJitterAlpha
            pendingJitterAlpha = 0.0

            var total = 0.0
            for i in graph.nodes.indices {
                if graph.nodes[i].isFixed {
                    graph.nodes[i].velocity = .zero
                    continue
                }
                let id = graph.nodes[i].id
                guard let target = targets[id] else { continue }

                var x = graph.nodes[i].position.x.isFinite ? Double(graph.nodes[i].position.x) : centerX
                var y = graph.nodes[i].position.y.isFinite ? Double(graph.nodes[i].position.y) : centerY
                var vx = graph.nodes[i].velocity.dx.isFinite ? Double(graph.nodes[i].velocity.dx) : 0.0
                var vy = graph.nodes[i].velocity.dy.isFinite ? Double(graph.nodes[i].velocity.dy) : 0.0

                if jitterAlpha > 0.0 {
                    let seed = "\(id.uuidString)#radial#\(reheatGeneration)"
                    let angle = DeterministicHash.unitDouble(seed: seed) * (.pi * 2.0)
                    let mag = (18.0 + DeterministicHash.unitDouble(seed: seed + "#m") * 16.0) * jitterAlpha
                    vx += cos(angle) * mag
                    vy += sin(angle) * mag
                }

                let dx = Double(target.x) - x
                let dy = Double(target.y) - y
                vx = (vx + dx * springStiffness) * velocityDamping
                vy = (vy + dy * springStiffness) * velocityDamping
                if !vx.isFinite { vx = 0.0 }
                if !vy.isFinite { vy = 0.0 }

                x += vx
                y += vy
                graph.nodes[i].position = CGPoint(x: x, y: y)
                graph.nodes[i].velocity = CGVector(dx: vx, dy: vy)

                let residualDist = hypot(Double(target.x) - x, Double(target.y) - y)
                let speed = hypot(vx, vy)
                total += residualDist + speed
            }
            alpha = max(alphaMin, alpha * alphaDecay)
            meanEnergy = total / Double(graph.nodes.count)
        }
        return meanEnergy.isFinite ? meanEnergy : 0.0
    }
}

// MARK: - Phase 2 Mindmap Preview Layout

/// Hierarchical horizontal branched layout serving as the Phase 2 Obsidian Mindmap foundation.
public struct MindmapPreviewLayout: GraphLayoutStrategy, Sendable {
    public let mode: GraphVisualizationMode = .mindmapReady
    public var bounds: CGSize
    public var horizontalSpacing: CGFloat = 190
    public var verticalSpacing: CGFloat = 56
    public private(set) var alpha: Double = 1.0
    public var alphaDecay: Double = 0.90
    public var alphaMin: Double = 0.02
    private var targets: [UUID: CGPoint] = [:]
    private var pendingJitterAlpha: Double = 0.0
    private var reheatGeneration: UInt64 = 0
    /// Spanning-tree parent pointers used by Canvas to draw crisp mindmap Bezier branches.
    public private(set) var parentByNodeId: [UUID: UUID] = [:]

    public init(bounds: CGSize = CGSize(width: 800, height: 600)) {
        self.bounds = bounds
    }

    /// Injects deterministic kinetic energy so mindmap branches pulse and smoothly re-settle.
    public mutating func reheat(alpha: Double = 1.0) {
        let clamped = max(0.05, min(1.0, alpha.isFinite ? alpha : 1.0))
        reheatGeneration &+= 1
        self.alpha = max(self.alpha, clamped)
        pendingJitterAlpha = max(pendingJitterAlpha, clamped)
    }

    public func isSettled(energy: Double) -> Bool {
        guard energy.isFinite else { return true }
        return pendingJitterAlpha <= 0.0 && energy < 0.25 && alpha <= 0.25
    }

    public mutating func prepare(graph: inout KnowledgeGraph, centerNoteId: UUID?, in size: CGSize) {
        bounds = CGSize(
            width: (size.width.isFinite && size.width > 40) ? size.width : 800,
            height: (size.height.isFinite && size.height > 40) ? size.height : 600
        )
        targets.removeAll()
        parentByNodeId.removeAll()
        alpha = 1.0
        pendingJitterAlpha = 0.0
        guard !graph.nodes.isEmpty else { return }

        let center = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)

        var adjacency: [UUID: [UUID]] = [:]
        let prioritizedEdges = graph.edges.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .explicitLink }
            return lhs.id < rhs.id
        }
        for edge in prioritizedEdges {
            adjacency[edge.sourceId, default: []].append(edge.targetId)
            adjacency[edge.targetId, default: []].append(edge.sourceId)
        }

        let orderedNodes = graph.nodes.sorted { lhs, rhs in
            if lhs.id == centerNoteId { return true }
            if rhs.id == centerNoteId { return false }
            if lhs.degree != rhs.degree { return lhs.degree > rhs.degree }
            return lhs.id < rhs.id
        }

        var visited = Set<UUID>()
        var childrenByParent: [UUID: [UUID]] = [:]
        var depthById: [UUID: Int] = [:]
        var roots: [UUID] = []

        for candidate in orderedNodes where !visited.contains(candidate.id) {
            roots.append(candidate.id)
            visited.insert(candidate.id)
            depthById[candidate.id] = 0
            var queue: [UUID] = [candidate.id]
            var head = 0
            while head < queue.count {
                let current = queue[head]
                head += 1
                let currentDepth = depthById[current] ?? 0
                for neighbor in (adjacency[current] ?? []) where !visited.contains(neighbor) {
                    visited.insert(neighbor)
                    depthById[neighbor] = currentDepth + 1
                    parentByNodeId[neighbor] = current
                    childrenByParent[current, default: []].append(neighbor)
                    queue.append(neighbor)
                }
            }
        }

        for idx in graph.nodes.indices {
            graph.nodes[idx].hierarchyDepth = depthById[graph.nodes[idx].id] ?? 0
        }

        func subtreeLeafSpan(_ id: UUID) -> Int {
            let children = childrenByParent[id] ?? []
            if children.isEmpty { return 1 }
            return children.reduce(0) { $0 + subtreeLeafSpan($1) }
        }

        func placeSubtree(nodeId: UUID, originX: CGFloat, topY: CGFloat, direction: CGFloat) -> CGFloat {
            let children = childrenByParent[nodeId] ?? []
            if children.isEmpty {
                let y = topY + verticalSpacing * 0.5
                targets[nodeId] = CGPoint(x: originX, y: y)
                return verticalSpacing
            }
            var cursorY = topY
            var childYs: [CGFloat] = []
            for child in children {
                let usedHeight = placeSubtree(
                    nodeId: child,
                    originX: originX + direction * horizontalSpacing,
                    topY: cursorY,
                    direction: direction
                )
                if let childPos = targets[child] {
                    childYs.append(childPos.y)
                }
                cursorY += usedHeight
            }
            let midY = ((childYs.first ?? topY) + (childYs.last ?? topY)) * 0.5
            targets[nodeId] = CGPoint(x: originX, y: midY)
            return max(verticalSpacing, cursorY - topY)
        }

        func subtreeMaxDepth(_ id: UUID) -> Int {
            let children = childrenByParent[id] ?? []
            if children.isEmpty { return 0 }
            return 1 + (children.map { subtreeMaxDepth($0) }.max() ?? 0)
        }

        let connectedRoots = roots.filter { !(childrenByParent[$0]?.isEmpty ?? true) }
        let orphanRoots = roots.filter { (childrenByParent[$0]?.isEmpty ?? true) }

        if let primaryRoot = connectedRoots.first {
            let primaryChildren = childrenByParent[primaryRoot] ?? []
            var rightChildren: [UUID] = []
            var leftChildren: [UUID] = []
            var rightLoad = 0
            var leftLoad = 0
            for child in primaryChildren {
                let weight = subtreeLeafSpan(child)
                if rightLoad <= leftLoad {
                    rightChildren.append(child)
                    rightLoad += weight
                } else {
                    leftChildren.append(child)
                    leftLoad += weight
                }
            }

            targets[primaryRoot] = center

            let rightTotalHeight = CGFloat(max(1, rightLoad)) * verticalSpacing
            var rightCursor = center.y - rightTotalHeight * 0.5
            for child in rightChildren {
                rightCursor += placeSubtree(
                    nodeId: child,
                    originX: center.x + horizontalSpacing,
                    topY: rightCursor,
                    direction: 1.0
                )
            }

            let leftTotalHeight = CGFloat(max(1, leftLoad)) * verticalSpacing
            var leftCursor = center.y - leftTotalHeight * 0.5
            for child in leftChildren {
                leftCursor += placeSubtree(
                    nodeId: child,
                    originX: center.x - horizontalSpacing,
                    topY: leftCursor,
                    direction: -1.0
                )
            }

            // Lay out additional connected trees in tidy horizontal rows below the primary tree.
            let extraConnected = Array(connectedRoots.dropFirst())
            if !extraConnected.isEmpty {
                let maxPrimaryY = targets.values.map(\.y).max() ?? center.y
                let rowMaxWidth = max(bounds.width * 0.88, horizontalSpacing * 3.4)
                let treeGapX: CGFloat = horizontalSpacing * 0.85
                let treeGapY: CGFloat = verticalSpacing * 0.9

                struct TreeBlock {
                    let rootId: UUID
                    let width: CGFloat
                    let height: CGFloat
                }

                let blocks: [TreeBlock] = extraConnected.map { rootId in
                    let depthSpan = CGFloat(max(1, subtreeMaxDepth(rootId)))
                    let width = depthSpan * horizontalSpacing + 120
                    let height = CGFloat(max(1, subtreeLeafSpan(rootId))) * verticalSpacing
                    return TreeBlock(rootId: rootId, width: width, height: height)
                }

                var rows: [[TreeBlock]] = []
                var currentRow: [TreeBlock] = []
                var currentRowWidth: CGFloat = 0
                for block in blocks {
                    let candidateWidth = currentRow.isEmpty ? block.width : currentRowWidth + treeGapX + block.width
                    if !currentRow.isEmpty && candidateWidth > rowMaxWidth {
                        rows.append(currentRow)
                        currentRow = [block]
                        currentRowWidth = block.width
                    } else {
                        currentRow.append(block)
                        currentRowWidth = candidateWidth
                    }
                }
                if !currentRow.isEmpty {
                    rows.append(currentRow)
                }

                var rowCursorY = maxPrimaryY + verticalSpacing * 1.5
                for row in rows {
                    let totalWidth = row.reduce(CGFloat(0)) { $0 + $1.width } + treeGapX * CGFloat(max(0, row.count - 1))
                    var cursorX = center.x - totalWidth * 0.5
                    var maxRowHeight: CGFloat = verticalSpacing
                    for block in row {
                        let used = placeSubtree(
                            nodeId: block.rootId,
                            originX: cursorX,
                            topY: rowCursorY,
                            direction: 1.0
                        )
                        maxRowHeight = max(maxRowHeight, used)
                        cursorX += block.width + treeGapX
                    }
                    rowCursorY += maxRowHeight + treeGapY
                }
            }

            // Place unlinked/orphan notes in a balanced, compact multi-column grid below connected trees.
            if !orphanRoots.isEmpty {
                let gridColSpacing: CGFloat = min(horizontalSpacing, 156)
                let gridRowSpacing: CGFloat = max(verticalSpacing, 60)
                let aspect = max(1.0, min(2.2, bounds.width / max(240, bounds.height)))
                let idealCols = Int(ceil(sqrt(Double(orphanRoots.count) * Double(aspect))))
                let maxColsForWidth = max(2, Int((max(bounds.width, 640) - 80) / gridColSpacing))
                let cols: Int
                if orphanRoots.count <= 3 {
                    cols = orphanRoots.count
                } else {
                    cols = max(2, min(orphanRoots.count, min(maxColsForWidth, max(3, idealCols))))
                }

                let maxTreeY = targets.values.map(\.y).max() ?? center.y
                let gridStartY = maxTreeY + verticalSpacing * 1.5
                let totalGridWidth = CGFloat(max(0, cols - 1)) * gridColSpacing
                let gridStartX = center.x - totalGridWidth * 0.5

                for (idx, orphanId) in orphanRoots.enumerated() {
                    let row = idx / cols
                    let col = idx % cols
                    targets[orphanId] = CGPoint(
                        x: gridStartX + CGFloat(col) * gridColSpacing,
                        y: gridStartY + CGFloat(row) * gridRowSpacing
                    )
                }
            }
        } else if !orphanRoots.isEmpty {
            // All notes are unlinked: arrange them in a centered, balanced multi-column grid.
            let gridColSpacing: CGFloat = min(horizontalSpacing, 156)
            let gridRowSpacing: CGFloat = max(verticalSpacing, 60)
            let aspect = max(1.0, min(2.2, bounds.width / max(240, bounds.height)))
            let idealCols = Int(ceil(sqrt(Double(orphanRoots.count) * Double(aspect))))
            let maxColsForWidth = max(2, Int((max(bounds.width, 640) - 80) / gridColSpacing))
            let cols: Int
            if orphanRoots.count <= 3 {
                cols = orphanRoots.count
            } else {
                cols = max(2, min(orphanRoots.count, min(maxColsForWidth, max(3, idealCols))))
            }
            let rowCount = Int(ceil(Double(orphanRoots.count) / Double(cols)))
            let totalGridWidth = CGFloat(max(0, cols - 1)) * gridColSpacing
            let totalGridHeight = CGFloat(max(0, rowCount - 1)) * gridRowSpacing
            let gridStartX = center.x - totalGridWidth * 0.5
            let gridStartY = center.y - totalGridHeight * 0.5

            for (idx, orphanId) in orphanRoots.enumerated() {
                let row = idx / cols
                let col = idx % cols
                targets[orphanId] = CGPoint(
                    x: gridStartX + CGFloat(col) * gridColSpacing,
                    y: gridStartY + CGFloat(row) * gridRowSpacing
                )
            }
        }
    }

    @discardableResult
    public mutating func step(graph: inout KnowledgeGraph, iterations: Int = 1) -> Double {
        guard !graph.nodes.isEmpty, iterations > 0 else { return 0.0 }
        let springStiffness: Double = 0.28
        let velocityDamping: Double = 0.62
        let centerX = Double(bounds.width) * 0.5
        let centerY = Double(bounds.height) * 0.5
        var meanEnergy = 0.0

        for _ in 0..<iterations {
            let jitterAlpha = pendingJitterAlpha
            pendingJitterAlpha = 0.0

            var total = 0.0
            for i in graph.nodes.indices {
                if graph.nodes[i].isFixed {
                    graph.nodes[i].velocity = .zero
                    continue
                }
                let id = graph.nodes[i].id
                guard let target = targets[id] else { continue }

                var x = graph.nodes[i].position.x.isFinite ? Double(graph.nodes[i].position.x) : centerX
                var y = graph.nodes[i].position.y.isFinite ? Double(graph.nodes[i].position.y) : centerY
                var vx = graph.nodes[i].velocity.dx.isFinite ? Double(graph.nodes[i].velocity.dx) : 0.0
                var vy = graph.nodes[i].velocity.dy.isFinite ? Double(graph.nodes[i].velocity.dy) : 0.0

                if jitterAlpha > 0.0 {
                    let seed = "\(id.uuidString)#mindmap#\(reheatGeneration)"
                    let jitterX = (DeterministicHash.unitDouble(seed: seed + "#x") - 0.5) * 32.0 * jitterAlpha
                    let jitterY = (DeterministicHash.unitDouble(seed: seed + "#y") - 0.5) * 36.0 * jitterAlpha
                    vx += jitterX
                    vy += jitterY
                }

                let dx = Double(target.x) - x
                let dy = Double(target.y) - y
                vx = (vx + dx * springStiffness) * velocityDamping
                vy = (vy + dy * springStiffness) * velocityDamping
                if !vx.isFinite { vx = 0.0 }
                if !vy.isFinite { vy = 0.0 }

                x += vx
                y += vy
                graph.nodes[i].position = CGPoint(x: x, y: y)
                graph.nodes[i].velocity = CGVector(dx: vx, dy: vy)

                let residualDist = hypot(Double(target.x) - x, Double(target.y) - y)
                let speed = hypot(vx, vy)
                total += residualDist + speed
            }
            alpha = max(alphaMin, alpha * alphaDecay)
            meanEnergy = total / Double(graph.nodes.count)
        }
        return meanEnergy.isFinite ? meanEnergy : 0.0
    }
}

// MARK: - Viewport Transform & Hit Testing Helpers

/// Pure camera coordinate transform for zooming, panning, and node hit-testing on the graph canvas.
public struct GraphViewportTransform: Equatable, Sendable {
    public static let minZoom: CGFloat = 0.25
    public static let maxZoom: CGFloat = 3.0

    public var panOffset: CGSize
    public var zoomScale: CGFloat

    public init(panOffset: CGSize = .zero, zoomScale: CGFloat = 1.0) {
        self.panOffset = panOffset
        self.zoomScale = Self.clampedZoom(zoomScale)
    }

    public static func clampedZoom(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return 1.0 }
        return min(maxZoom, max(minZoom, scale))
    }

    public func worldToScreen(_ worldPoint: CGPoint, viewportSize: CGSize) -> CGPoint {
        let cx = viewportSize.width * 0.5
        let cy = viewportSize.height * 0.5
        return CGPoint(
            x: (worldPoint.x - cx) * zoomScale + cx + panOffset.width,
            y: (worldPoint.y - cy) * zoomScale + cy + panOffset.height
        )
    }

    public func screenToWorld(_ screenPoint: CGPoint, viewportSize: CGSize) -> CGPoint {
        let cx = viewportSize.width * 0.5
        let cy = viewportSize.height * 0.5
        let safeZoom = max(Self.minZoom, zoomScale)
        return CGPoint(
            x: (screenPoint.x - cx - panOffset.width) / safeZoom + cx,
            y: (screenPoint.y - cy - panOffset.height) / safeZoom + cy
        )
    }

    /// Zooms smoothly while keeping the world point beneath `anchor` pinned on screen.
    public mutating func zoom(by factor: CGFloat, around anchor: CGPoint, viewportSize: CGSize) {
        let worldBefore = screenToWorld(anchor, viewportSize: viewportSize)
        zoomScale = Self.clampedZoom(zoomScale * factor)
        let screenAfter = worldToScreen(worldBefore, viewportSize: viewportSize)
        panOffset.width += anchor.x - screenAfter.x
        panOffset.height += anchor.y - screenAfter.y
    }

    /// Estimates a node's rendered label pill width in points (capped at 222pt matching `GraphLabelMetrics`).
    public static func estimatedLabelWidth(for title: String) -> CGFloat {
        guard !title.isEmpty else { return 64 }
        var units: CGFloat = 0
        for scalar in title.unicodeScalars {
            // CJK / full-width characters are wider (~11pt) than Latin (~6.6pt) at 11pt system font.
            if scalar.value >= 0x2E80 {
                units += 11.2
            } else {
                units += 6.6
            }
        }
        return min(222, max(48, ceil(units) + 16))
    }

    /// Computes a camera transform that cleanly frames all nodes inside `viewportSize`.
    public static func fit(
        nodes: [GraphNode],
        in viewportSize: CGSize,
        padding: CGFloat = 44,
        maxFitZoom: CGFloat = 1.45
    ) -> GraphViewportTransform {
        fit(
            nodes: nodes,
            in: viewportSize,
            topInset: padding,
            bottomInset: padding,
            horizontalInset: padding,
            maxFitZoom: maxFitZoom,
            includeLabelFootprint: true
        )
    }

    /// Computes a camera transform that cleanly frames all nodes and their label pills inside `viewportSize`
    /// with asymmetric safe viewport insets (e.g. clearing top chrome and the bottom-right zoom pill).
    public static func fit(
        nodes: [GraphNode],
        in viewportSize: CGSize,
        topInset: CGFloat,
        bottomInset: CGFloat,
        horizontalInset: CGFloat,
        maxFitZoom: CGFloat = 1.15,
        includeLabelFootprint: Bool = true
    ) -> GraphViewportTransform {
        guard !nodes.isEmpty, viewportSize.width > 20, viewportSize.height > 20 else {
            return GraphViewportTransform()
        }
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for node in nodes {
            guard node.position.x.isFinite, node.position.y.isFinite else { continue }
            let halfW: CGFloat
            let topExtent: CGFloat
            let bottomExtent: CGFloat
            if includeLabelFootprint {
                let labelW = estimatedLabelWidth(for: node.displayTitle)
                halfW = max(node.radius + 14, min(140, max(60, labelW * 0.5 + 16)))
                topExtent = max(node.radius + 16, 36)
                bottomExtent = max(node.radius + 26, 46)
            } else {
                let r = node.radius + 14
                halfW = r
                topExtent = r
                bottomExtent = r
            }
            minX = min(minX, node.position.x - halfW)
            maxX = max(maxX, node.position.x + halfW)
            minY = min(minY, node.position.y - topExtent)
            maxY = max(maxY, node.position.y + bottomExtent)
        }
        guard minX <= maxX, minY <= maxY else {
            return GraphViewportTransform()
        }

        let safeHInset = min(horizontalInset, viewportSize.width * 0.25)
        let safeTop = min(topInset, viewportSize.height * 0.28)
        let safeBottom = min(bottomInset, viewportSize.height * 0.30)

        let contentW = max(60, maxX - minX)
        let contentH = max(60, maxY - minY)
        let availW = max(40, viewportSize.width - safeHInset * 2)
        let availH = max(40, viewportSize.height - safeTop - safeBottom)

        let rawScale = min(availW / contentW, availH / contentH)
        let scale = clampedZoom(min(maxFitZoom, rawScale))

        let contentCenterX = (minX + maxX) * 0.5
        let contentCenterY = (minY + maxY) * 0.5
        let safeCenterY = safeTop + availH * 0.5
        let viewCenterX = viewportSize.width * 0.5
        let viewCenterY = viewportSize.height * 0.5

        let pan = CGSize(
            width: (viewCenterX - contentCenterX) * scale,
            height: (safeCenterY - viewCenterY) + (viewCenterY - contentCenterY) * scale
        )
        return GraphViewportTransform(panOffset: pan, zoomScale: scale)
    }

    /// Computes a camera transform framing full rectangular diagram cards cleanly inside `viewportSize`.
    public static func fit(
        nodes: [GraphNode],
        in viewportSize: CGSize,
        padding: CGFloat = 56,
        cardSize: CGSize
    ) -> GraphViewportTransform {
        guard !nodes.isEmpty, viewportSize.width > 20, viewportSize.height > 20 else {
            return GraphViewportTransform()
        }
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for node in nodes {
            guard node.position.x.isFinite, node.position.y.isFinite else { continue }
            let sz = node.resolvedSize(fallback: cardSize)
            let nw = max(12, sz.width * 0.5)
            let nh = max(12, sz.height * 0.5)
            minX = min(minX, node.position.x - nw)
            maxX = max(maxX, node.position.x + nw)
            minY = min(minY, node.position.y - nh)
            maxY = max(maxY, node.position.y + nh)
        }
        guard minX <= maxX, minY <= maxY else {
            return GraphViewportTransform()
        }

        let contentW = max(80, maxX - minX)
        let contentH = max(60, maxY - minY)
        let availW = max(40, viewportSize.width - padding * 2)
        let availH = max(40, viewportSize.height - padding * 2)

        let rawScale = min(availW / contentW, availH / contentH)
        let scale = clampedZoom(min(1.08, rawScale))

        let contentCenterX = (minX + maxX) * 0.5
        let contentCenterY = (minY + maxY) * 0.5
        let viewCenterX = viewportSize.width * 0.5
        let viewCenterY = viewportSize.height * 0.5

        let pan = CGSize(
            width: (viewCenterX - contentCenterX) * scale,
            height: (viewCenterY - contentCenterY) * scale
        )
        return GraphViewportTransform(panOffset: pan, zoomScale: scale)
    }

    /// Finds the topmost rectangular diagram card hit by a screen-space pointer location.
    public func hitTestCard(
        at screenPoint: CGPoint,
        nodes: [GraphNode],
        viewportSize: CGSize,
        cardSize: CGSize,
        extraHitPadding: CGFloat = 4.0
    ) -> GraphNode? {
        let halfW = cardSize.width * 0.5 * zoomScale + extraHitPadding
        let halfH = cardSize.height * 0.5 * zoomScale + extraHitPadding
        for node in nodes.reversed() {
            let center = worldToScreen(node.position, viewportSize: viewportSize)
            if abs(screenPoint.x - center.x) <= halfW && abs(screenPoint.y - center.y) <= halfH {
                return node
            }
        }
        return nil
    }

    /// Finds the topmost node hit by a screen-space pointer location.
    public func hitTestNode(
        at screenPoint: CGPoint,
        nodes: [GraphNode],
        viewportSize: CGSize,
        mode: GraphVisualizationMode = .forceGraph,
        extraHitPadding: CGFloat = 6.0
    ) -> GraphNode? {
        for node in nodes.reversed() {
            let center = worldToScreen(node.position, viewportSize: viewportSize)
            if mode == .mindmapReady {
                let halfW = max(56, min(110, CGFloat(node.displayTitle.count) * 4.2 + 24)) * min(1.35, max(0.65, zoomScale))
                let halfH = 16.0 * min(1.35, max(0.65, zoomScale)) + extraHitPadding
                if abs(screenPoint.x - center.x) <= halfW && abs(screenPoint.y - center.y) <= halfH {
                    return node
                }
            } else {
                let screenRadius = max(11.0, node.radius * zoomScale) + extraHitPadding
                let dx = screenPoint.x - center.x
                let dy = screenPoint.y - center.y
                if dx * dx + dy * dy <= screenRadius * screenRadius {
                    return node
                }
            }
        }
        return nil
    }
}

// MARK: - Outline (TOC), Stats, & Version Diff Helpers

/// Hierarchical Table-of-Contents entry extracted from a `NoteDocument`.
public struct OutlineHeadingItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let paragraphId: UUID
    public let style: ParagraphStyle
    /// 0 = `.title`, 1 = `.heading`, 2 = `.subheading`
    public let level: Int
    public let text: String
    public let isCollapsed: Bool
    public var children: [OutlineHeadingItem]

    public init(
        paragraphId: UUID,
        style: ParagraphStyle,
        level: Int,
        text: String,
        isCollapsed: Bool = false,
        children: [OutlineHeadingItem] = []
    ) {
        self.id = paragraphId
        self.paragraphId = paragraphId
        self.style = style
        self.level = level
        self.text = text
        self.isCollapsed = isCollapsed
        self.children = children
    }
}

/// Checklist completion summary extracted from a `NoteDocument`.
public struct ChecklistProgress: Equatable, Hashable, Sendable {
    public let total: Int
    public let completed: Int

    public init(total: Int, completed: Int) {
        self.total = max(0, total)
        self.completed = max(0, min(completed, max(0, total)))
    }

    public var ratio: Double {
        guard total > 0 else { return 0.0 }
        return Double(completed) / Double(total)
    }

    public var percentage: Int {
        Int((ratio * 100.0).rounded())
    }

    public var isComplete: Bool {
        total > 0 && completed == total
    }
}

/// Aggregated inspector statistics for a single note.
public struct NoteStatistics: Equatable, Hashable, Sendable {
    public let wordCount: Int
    public let characterCount: Int
    public let readingTimeMinutes: Int
    public let checklistProgress: ChecklistProgress
    public let headingCount: Int
    public let paragraphCount: Int

    public var readingTimeLabel: String {
        if wordCount == 0 {
            return "0 min"
        }
        if readingTimeMinutes < 1 {
            return "< 1 min"
        }
        return "\(readingTimeMinutes) min"
    }

    public var localizedReadingTimeLabel: String {
        if wordCount == 0 {
            return L10n.t("0 分钟", "0 min")
        }
        if readingTimeMinutes < 1 {
            return L10n.t("< 1 分钟", "< 1 min")
        }
        return L10n.t("\(readingTimeMinutes) 分钟", "\(readingTimeMinutes) min")
    }
}

/// Pure extractor for hierarchical note outlines, checklist progress, and statistics.
public enum OutlineExtractor {
    /// Extracts a flat ordered list of heading paragraphs (`.title`, `.heading`, `.subheading`).
    public static func extractFlat(from document: NoteDocument) -> [OutlineHeadingItem] {
        var items: [OutlineHeadingItem] = []
        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs {
                guard let level = headingLevel(for: paragraph.style) else { continue }
                let trimmed = paragraph.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                items.append(
                    OutlineHeadingItem(
                        paragraphId: paragraph.id,
                        style: paragraph.style,
                        level: level,
                        text: trimmed,
                        isCollapsed: paragraph.isCollapsed,
                        children: []
                    )
                )
            }
        }
        return items
    }

    /// Builds a nested hierarchical Table of Contents tree from `.title` -> `.heading` -> `.subheading`.
    public static func extractHierarchy(from document: NoteDocument) -> [OutlineHeadingItem] {
        let flat = extractFlat(from: document)
        guard !flat.isEmpty else { return [] }

        var roots: [OutlineHeadingItem] = []
        var stack: [OutlineHeadingItem] = []

        func flushTop() {
            guard let finished = stack.popLast() else { return }
            if stack.isEmpty {
                roots.append(finished)
            } else {
                stack[stack.count - 1].children.append(finished)
            }
        }

        for item in flat {
            while let last = stack.last, last.level >= item.level {
                flushTop()
            }
            stack.append(item)
        }

        while !stack.isEmpty {
            flushTop()
        }

        return roots
    }

    /// Counts checklist completion across all rich text segments in a `NoteDocument`.
    public static func checklistProgress(from document: NoteDocument) -> ChecklistProgress {
        var total = 0
        var completed = 0
        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs where paragraph.style == .checklist {
                let text = paragraph.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty || paragraph.isChecked {
                    total += 1
                    if paragraph.isChecked {
                        completed += 1
                    }
                }
            }
        }
        return ChecklistProgress(total: total, completed: completed)
    }

    /// Computes live inspector metrics for a note.
    public static func computeStatistics(for note: Note) -> NoteStatistics {
        let plainText = note.plainText.isEmpty ? LinkAndTagParser.renderPlainText(from: note.document) : note.plainText
        let computedWords = plainText.split { $0.isWhitespace || $0.isNewline }.count
        let words = note.wordCount > 0 ? note.wordCount : computedWords
        let chars = note.characterCount > 0 ? note.characterCount : plainText.count
        let readingMinutes = words == 0 ? 0 : max(0, Int(floor(Double(words) / 200.0)))

        var paragraphCount = 0
        var headingCount = 0
        for segment in note.document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for p in paragraphs {
                if !p.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    paragraphCount += 1
                }
                if headingLevel(for: p.style) != nil && !p.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    headingCount += 1
                }
            }
        }

        return NoteStatistics(
            wordCount: words,
            characterCount: chars,
            readingTimeMinutes: readingMinutes,
            checklistProgress: checklistProgress(from: note.document),
            headingCount: headingCount,
            paragraphCount: paragraphCount
        )
    }

    public static func headingLevel(for style: ParagraphStyle) -> Int? {
        switch style {
        case .title: return 0
        case .heading: return 1
        case .subheading: return 2
        default: return nil
        }
    }
}

// MARK: - Version History Line Diff Engine

/// A single line entry in a snapshot-vs-current diff preview.
public struct VersionDiffLine: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: String, Equatable, Hashable, Sendable {
        case unchanged
        case added
        case removed
    }

    public let id: Int
    public let kind: Kind
    public let text: String

    public init(id: Int, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

/// Summary and line entries produced by comparing a historical version against the current note.
public struct VersionDiffResult: Equatable, Sendable {
    public let lines: [VersionDiffLine]
    public let addedCount: Int
    public let removedCount: Int

    public var hasChanges: Bool {
        addedCount > 0 || removedCount > 0
    }
}

/// Lightweight deterministic LCS line-diff engine for Version History previews.
public enum VersionDiffEngine {
    public static func diff(snapshotText: String, currentText: String, maxLines: Int = 240) -> VersionDiffResult {
        let oldLines = splitLines(snapshotText, limit: maxLines)
        let newLines = splitLines(currentText, limit: maxLines)

        let m = oldLines.count
        let n = newLines.count

        if oldLines == newLines {
            let unchanged = oldLines.enumerated().map { VersionDiffLine(id: $0.offset, kind: .unchanged, text: $0.element) }
            return VersionDiffResult(lines: unchanged, addedCount: 0, removedCount: 0)
        }

        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    if oldLines[i] == newLines[j] {
                        dp[i][j] = dp[i + 1][j + 1] + 1
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
        }

        var result: [VersionDiffLine] = []
        var added = 0
        var removed = 0
        var i = 0
        var j = 0
        var nextId = 0

        while i < m && j < n {
            if oldLines[i] == newLines[j] {
                result.append(VersionDiffLine(id: nextId, kind: .unchanged, text: oldLines[i]))
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                result.append(VersionDiffLine(id: nextId, kind: .removed, text: oldLines[i]))
                removed += 1
                i += 1
            } else {
                result.append(VersionDiffLine(id: nextId, kind: .added, text: newLines[j]))
                added += 1
                j += 1
            }
            nextId += 1
        }

        while i < m {
            result.append(VersionDiffLine(id: nextId, kind: .removed, text: oldLines[i]))
            removed += 1
            i += 1
            nextId += 1
        }

        while j < n {
            result.append(VersionDiffLine(id: nextId, kind: .added, text: newLines[j]))
            added += 1
            j += 1
            nextId += 1
        }

        return VersionDiffResult(lines: result, addedCount: added, removedCount: removed)
    }

    private static func splitLines(_ text: String, limit: Int) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard !normalized.isEmpty else { return [] }
        let parts = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if parts.count > limit {
            return Array(parts.prefix(limit))
        }
        return parts
    }
}
