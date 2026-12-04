import Foundation
import AppKit
import CoreGraphics
import AexusCore

// MARK: - Deterministic 7-Structure XMind Layout Engine (`MindMapTreeLayoutEngine`)

public enum MindMapLayoutSide: String, Codable, Equatable, Hashable, Sendable {
    case center
    case left
    case right
    case top
    case bottom
}

/// Routed tree connector edge ready for 120Hz SwiftUI `Canvas` & vector SVG/PDF export.
public struct MindMapRoutedEdge: Identifiable, Equatable, Sendable {
    public enum CurveKind: String, Equatable, Sendable {
        case taperedBezier
        case cubicBezier
        case roundedElbow
        case curlyBrace
        case fishboneRib
        case straight
    }

    public let id: String
    public let sourceId: UUID
    public let targetId: UUID
    public let start: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let end: CGPoint
    public let elbowMidX: CGFloat?
    public let elbowMidY: CGFloat?
    public let startWidth: CGFloat
    public let endWidth: CGFloat
    public let depth: Int
    public let colorHex: String
    public let kind: CurveKind
}

/// Structural backbone line (e.g. Fishbone horizontal spine + head arrow, or Timeline main axis).
public struct MindMapStructuralSpine: Identifiable, Equatable, Sendable {
    public enum SpineKind: String, Equatable, Sendable {
        case fishbone
        case timeline
    }

    public let id: String
    public let kind: SpineKind
    public let start: CGPoint
    public let end: CGPoint
    public let colorHex: String
}

/// Resolved world-space boundary container enclosing a topic subtree.
public struct MindMapResolvedBoundary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let rootNodeId: UUID
    public let rect: CGRect
    public let title: String
    public let colorHex: String
    public let isDashed: Bool
}

/// Resolved world-space curly-brace summary spanning a parent's children.
public struct MindMapResolvedSummary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let parentNodeId: UUID
    public let braceTop: CGPoint
    public let braceTip: CGPoint
    public let braceBottom: CGPoint
    public let labelRect: CGRect
    public let side: MindMapLayoutSide
    public let title: String
    public let colorHex: String
}

/// Resolved world-space cross-branch cubic bezier relationship.
public struct MindMapResolvedRelationship: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceNodeId: UUID
    public let targetNodeId: UUID
    public let start: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let end: CGPoint
    public let midPoint: CGPoint
    public let label: String
    public let colorHex: String
    public let isDashed: Bool
}

/// Complete immutable geometry snapshot produced by `MindMapTreeLayoutEngine`.
public struct MindMapLayoutSnapshot: Equatable, Sendable {
    public let structure: MindMapStructure
    public let nodeFrames: [UUID: CGRect]
    public let nodeCenters: [UUID: CGPoint]
    public let nodeDepths: [UUID: Int]
    public let nodeSides: [UUID: MindMapLayoutSide]
    public let branchColorByNodeId: [UUID: String]
    public let numberingByNodeId: [UUID: String]
    public let hiddenDescendantCount: [UUID: Int]
    public let hiddenNodeIds: Set<UUID>
    public let parentNodeIds: Set<UUID>
    public let edges: [MindMapRoutedEdge]
    public let spines: [MindMapStructuralSpine]
    public let boundaries: [MindMapResolvedBoundary]
    public let summaries: [MindMapResolvedSummary]
    public let relationships: [MindMapResolvedRelationship]
    public let worldBounds: CGRect

    public init(
        structure: MindMapStructure,
        nodeFrames: [UUID: CGRect],
        nodeCenters: [UUID: CGPoint],
        nodeDepths: [UUID: Int],
        nodeSides: [UUID: MindMapLayoutSide],
        branchColorByNodeId: [UUID: String],
        numberingByNodeId: [UUID: String],
        hiddenDescendantCount: [UUID: Int],
        hiddenNodeIds: Set<UUID>,
        parentNodeIds: Set<UUID> = [],
        edges: [MindMapRoutedEdge],
        spines: [MindMapStructuralSpine],
        boundaries: [MindMapResolvedBoundary],
        summaries: [MindMapResolvedSummary],
        relationships: [MindMapResolvedRelationship],
        worldBounds: CGRect
    ) {
        self.structure = structure
        self.nodeFrames = nodeFrames
        self.nodeCenters = nodeCenters
        self.nodeDepths = nodeDepths
        self.nodeSides = nodeSides
        self.branchColorByNodeId = branchColorByNodeId
        self.numberingByNodeId = numberingByNodeId
        self.hiddenDescendantCount = hiddenDescendantCount
        self.hiddenNodeIds = hiddenNodeIds
        self.parentNodeIds = parentNodeIds
        self.edges = edges
        self.spines = spines
        self.boundaries = boundaries
        self.summaries = summaries
        self.relationships = relationships
        self.worldBounds = worldBounds
    }
}

/// Pure, thread-safe O(N) layout engine supporting all 7 classic XMind structures:
/// `mindMap`, `logicChart`, `braceMap`, `orgChart`, `treeChart`, `timeline`, and `fishbone`.
public enum MindMapTreeLayoutEngine {

    // MARK: - Public Layout Entrypoint

    public static func layout(
        document: MindMapDocument,
        structureOverride: MindMapStructure? = nil,
        canvasSize: CGSize = CGSize(width: 1280, height: 800)
    ) -> MindMapLayoutSnapshot {
        var doc = document
        doc.normalizeTreeInvariants()

        let activeStructure = structureOverride ?? doc.structure
        let preset = MindMapThemePreset.resolve(doc.themeId)
        let palette = preset.branchHexes.isEmpty ? MindMapStudioPalette.quickSwatchHexes : preset.branchHexes
        let numberingStyle = XmindNumberingStyle(rawValue: doc.annotations.numberingStyleRaw) ?? .none
        let branchWeight = XmindBranchWeight(rawValue: doc.annotations.branchWeightRaw) ?? .regular
        let lineStyle = doc.annotations.lineStyleRaw
        let floatingTopics = doc.floatingTopics

        // Build O(N) adjacency lookup
        let nodeById = Dictionary(uniqueKeysWithValues: doc.nodes.map { ($0.id, $0) })
        var childrenMap: [UUID: [MindMapNodeModel]] = [:]
        for n in doc.nodes {
            if let pid = n.parentId {
                childrenMap[pid, default: []].append(n)
            }
        }
        for pid in childrenMap.keys {
            childrenMap[pid]?.sort { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
        }

        // Compute depths, visibility, hidden descendant counts & hierarchical numbering in O(N)
        var depths: [UUID: Int] = [:]
        var hiddenNodeIds = Set<UUID>()
        var hiddenDescendantCount: [UUID: Int] = [:]
        var numberingByNodeId: [UUID: String] = [:]
        var totalDescendantsMemo: [UUID: Int] = [:]

        func countAllDescendants(_ id: UUID, stack: inout Set<UUID>) -> Int {
            if let cached = totalDescendantsMemo[id] { return cached }
            guard stack.insert(id).inserted else { return 0 }
            let kids = childrenMap[id] ?? []
            var sum = kids.count
            for k in kids {
                sum += countAllDescendants(k.id, stack: &stack)
            }
            stack.remove(id)
            totalDescendantsMemo[id] = sum
            return sum
        }

        var countStack = Set<UUID>()

        var walkVisited = Set<UUID>()
        func walkTree(_ node: MindMapNodeModel, depth: Int, path: [Int], ancestorCollapsed: Bool) {
            guard walkVisited.insert(node.id).inserted else { return }
            depths[node.id] = depth
            if !path.isEmpty && numberingStyle != .none {
                numberingByNodeId[node.id] = Self.formatTopicNumber(path: path, style: numberingStyle)
            }
            if ancestorCollapsed {
                hiddenNodeIds.insert(node.id)
            }
            let kids = childrenMap[node.id] ?? []
            if node.isCollapsed && !kids.isEmpty {
                hiddenDescendantCount[node.id] = countAllDescendants(node.id, stack: &countStack)
            }
            let nextCollapsed = ancestorCollapsed || node.isCollapsed
            for (idx, child) in kids.enumerated() {
                let childPath = numberingStyle == .none ? [] : path + [idx + 1]
                walkTree(child, depth: depth + 1, path: childPath, ancestorCollapsed: nextCollapsed)
            }
        }

        if let root = nodeById[doc.rootNodeId] {
            walkTree(root, depth: 0, path: [], ancestorCollapsed: false)
        }
        for floating in floatingTopics {
            walkTree(floating, depth: 0, path: [], ancestorCollapsed: false)
        }
        for orphan in doc.nodes where !walkVisited.contains(orphan.id) {
            walkTree(orphan, depth: 0, path: [], ancestorCollapsed: false)
        }

        // Branch color propagation (cascading from level-1 main branches)
        var branchColorByNodeId: [UUID: String] = [:]
        let isMono = (doc.annotations.branchColorModeRaw == "monochrome")
        func assignColors(_ node: MindMapNodeModel, inheritedHex: String, branchIdx: Int?) {
            let resolvedHex: String
            if let explicit = node.colorHex, !explicit.isEmpty {
                resolvedHex = explicit
            } else if node.id == doc.rootNodeId {
                resolvedHex = palette[0]
            } else if isMono {
                resolvedHex = palette[0]
            } else if let bIdx = branchIdx {
                resolvedHex = palette[abs(bIdx) % palette.count]
            } else {
                resolvedHex = inheritedHex
            }
            branchColorByNodeId[node.id] = resolvedHex
            let kids = childrenMap[node.id] ?? []
            for (idx, child) in kids.enumerated() {
                let nextBranchIdx = (node.id == doc.rootNodeId) ? idx : nil
                assignColors(child, inheritedHex: resolvedHex, branchIdx: nextBranchIdx)
            }
        }
        if let root = nodeById[doc.rootNodeId] {
            assignColors(root, inheritedHex: palette[0], branchIdx: nil)
        }
        for (idx, floating) in floatingTopics.enumerated() {
            assignColors(floating, inheritedHex: palette[(idx + 1) % palette.count], branchIdx: idx + 1)
        }

        // Measure visible node sizes accurately
        var sizes: [UUID: CGSize] = [:]
        for n in doc.nodes where !hiddenNodeIds.contains(n.id) {
            let depth = depths[n.id] ?? 0
            sizes[n.id] = measureNodeSize(
                node: n,
                isRoot: n.id == doc.rootNodeId,
                depth: depth,
                numberingPrefix: numberingByNodeId[n.id],
                hiddenCount: hiddenDescendantCount[n.id] ?? 0,
                hasChildren: childrenMap[n.id]?.isEmpty == false
            )
        }

        var visibleChildrenByParent: [UUID: [MindMapNodeModel]] = [:]
        visibleChildrenByParent.reserveCapacity(childrenMap.count)
        for (id, children) in childrenMap {
            guard let parent = nodeById[id], !parent.isCollapsed else { continue }
            visibleChildrenByParent[id] = children.filter { !hiddenNodeIds.contains($0.id) }
        }
        func visibleChildren(of id: UUID) -> [MindMapNodeModel] {
            visibleChildrenByParent[id] ?? []
        }

        var centers: [UUID: CGPoint] = [:]
        var sides: [UUID: MindMapLayoutSide] = [:]
        var spines: [MindMapStructuralSpine] = []

        // Execute structure-specific deterministic placement
        if let root = nodeById[doc.rootNodeId] {
            switch activeStructure {
            case .mindMap:
                placeBalancedMindMap(
                    root: root,
                    sizes: sizes,
                    visibleChildren: visibleChildren,
                    centers: &centers,
                    sides: &sides
                )
            case .logicChart:
                placeHorizontalTree(
                    root: root,
                    hGap: 68,
                    vGap: 20,
                    sizes: sizes,
                    visibleChildren: visibleChildren,
                    centers: &centers,
                    sides: &sides
                )
            case .braceMap:
                placeHorizontalTree(
                    root: root,
                    hGap: 84,
                    vGap: 18,
                    sizes: sizes,
                    visibleChildren: visibleChildren,
                    centers: &centers,
                    sides: &sides
                )
            case .orgChart:
                placeOrgChart(
                    root: root,
                    sizes: sizes,
                    depths: depths,
                    visibleChildren: visibleChildren,
                    centers: &centers,
                    sides: &sides
                )
            case .treeChart:
                placeIndentedTree(
                    root: root,
                    sizes: sizes,
                    visibleChildren: visibleChildren,
                    centers: &centers,
                    sides: &sides
                )
            case .timeline:
                placeTimeline(
                    root: root,
                    sizes: sizes,
                    visibleChildren: visibleChildren,
                    spineHex: palette[0],
                    centers: &centers,
                    sides: &sides,
                    spines: &spines
                )
            case .fishbone:
                placeFishbone(
                    root: root,
                    sizes: sizes,
                    visibleChildren: visibleChildren,
                    spineHex: palette[0],
                    centers: &centers,
                    sides: &sides,
                    spines: &spines
                )
            }
        }

        // Place detached floating topics (+ subtrees) cleanly outside or at explicit `floatingPosition`
        var mainBounds = computeBounds(centers: centers, sizes: sizes)
        for (fIdx, floating) in floatingTopics.enumerated() where !hiddenNodeIds.contains(floating.id) {
            let defaultAnchor = CGPoint(
                x: mainBounds.maxX + 180,
                y: mainBounds.minY + CGFloat(fIdx) * 140
            )
            let anchor = floating.floatingPosition?.cgPoint ?? defaultAnchor
            var subCenters: [UUID: CGPoint] = [:]
            var subSides: [UUID: MindMapLayoutSide] = [:]
            placeHorizontalTree(
                root: floating,
                hGap: 56,
                vGap: 16,
                sizes: sizes,
                visibleChildren: visibleChildren,
                centers: &subCenters,
                sides: &subSides
            )
            let rootOffset = CGPoint(
                x: anchor.x - (subCenters[floating.id]?.x ?? 0),
                y: anchor.y - (subCenters[floating.id]?.y ?? 0)
            )
            for (k, pt) in subCenters {
                centers[k] = CGPoint(x: pt.x + rootOffset.x, y: pt.y + rootOffset.y)
            }
            for (k, sd) in subSides {
                sides[k] = sd
            }
            mainBounds = computeBounds(centers: centers, sizes: sizes)
        }

        // Sanitize finite coordinates & resolve any residual bounding-box overlap
        sanitizeAndSeparateCollisions(
            orderedIds: doc.nodes.map(\.id).filter { !hiddenNodeIds.contains($0) },
            rootId: doc.rootNodeId,
            sizes: sizes,
            centers: &centers
        )

        var frames: [UUID: CGRect] = [:]
        for (id, center) in centers {
            let sz = sizes[id] ?? CGSize(width: 160, height: 48)
            frames[id] = CGRect(
                x: center.x - sz.width * 0.5,
                y: center.y - sz.height * 0.5,
                width: sz.width,
                height: sz.height
            )
        }

        // Route edges
        let edges = buildRoutedEdges(
            document: doc,
            structure: activeStructure,
            lineStyle: lineStyle,
            branchWeight: branchWeight,
            frames: frames,
            depths: depths,
            sides: sides,
            branchColors: branchColorByNodeId,
            hiddenNodeIds: hiddenNodeIds,
            visibleChildren: visibleChildren
        )

        // Resolve Boundaries, Summaries, Relationships
        let boundaries = resolveBoundaries(
            document: doc,
            frames: frames,
            hiddenNodeIds: hiddenNodeIds
        )
        let summaries = resolveSummaries(
            document: doc,
            structure: activeStructure,
            frames: frames,
            sides: sides,
            visibleChildren: visibleChildren
        )
        let relationships = resolveRelationships(
            document: doc,
            frames: frames,
            hiddenNodeIds: hiddenNodeIds
        )

        var worldBounds = computeBounds(centers: centers, sizes: sizes)
        for b in boundaries {
            worldBounds = worldBounds.union(b.rect)
        }
        for s in summaries {
            worldBounds = worldBounds.union(s.labelRect)
        }
        worldBounds = worldBounds.insetBy(dx: -120, dy: -100)
        if !worldBounds.width.isFinite || !worldBounds.height.isFinite || worldBounds.isEmpty {
            worldBounds = CGRect(x: -canvasSize.width * 0.5, y: -canvasSize.height * 0.5, width: canvasSize.width, height: canvasSize.height)
        }

        return MindMapLayoutSnapshot(
            structure: activeStructure,
            nodeFrames: frames,
            nodeCenters: centers,
            nodeDepths: depths,
            nodeSides: sides,
            branchColorByNodeId: branchColorByNodeId,
            numberingByNodeId: numberingByNodeId,
            hiddenDescendantCount: hiddenDescendantCount,
            hiddenNodeIds: hiddenNodeIds,
            parentNodeIds: Set(childrenMap.keys),
            edges: edges,
            spines: spines,
            boundaries: boundaries,
            summaries: summaries,
            relationships: relationships,
            worldBounds: worldBounds
        )
    }

    // MARK: - Bridge to Legacy `KnowledgeGraph` (for Gantt / Pitch / Exporter Interop)

    public static func toKnowledgeGraph(
        document: MindMapDocument,
        snapshot: MindMapLayoutSnapshot
    ) -> KnowledgeGraph {
        var gNodes: [GraphNode] = []
        var gEdges: [GraphEdge] = []
        let fallbackFolderId = document.folderId ?? UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        var childCountByParent: [UUID: Int] = [:]
        for node in document.nodes {
            if let parentId = node.parentId {
                childCountByParent[parentId, default: 0] += 1
            }
        }

        for node in document.nodes where !snapshot.hiddenNodeIds.contains(node.id) {
            let center = snapshot.nodeCenters[node.id] ?? .zero
            let frame = snapshot.nodeFrames[node.id] ?? CGRect(x: center.x - 80, y: center.y - 24, width: 160, height: 48)
            let depth = snapshot.nodeDepths[node.id] ?? 0
            let childrenCount = childCountByParent[node.id] ?? 0
            let gNode = GraphNode(
                id: node.id,
                title: node.displayTitle,
                folderId: fallbackFolderId,
                folderName: document.title,
                folderColorHex: snapshot.branchColorByNodeId[node.id] ?? "#E5A900",
                degree: (node.parentId == nil ? 0 : 1) + childrenCount,
                inDegree: node.parentId == nil ? 0 : 1,
                outDegree: childrenCount,
                isLocked: false,
                isPinned: node.id == document.rootNodeId,
                tags: node.labels,
                position: center,
                hierarchyDepth: depth,
                snippet: node.noteText,
                wordCount: node.noteText.split(whereSeparator: \.isWhitespace).count,
                updatedAt: node.updatedAt,
                layerIndex: depth,
                visualSize: frame.size
            )
            gNodes.append(gNode)

            if let pid = node.parentId, !snapshot.hiddenNodeIds.contains(pid) {
                gEdges.append(GraphEdge(sourceId: pid, targetId: node.id, kind: .explicitLink, weight: 1.0))
            }
        }
        return KnowledgeGraph(nodes: gNodes, edges: gEdges)
    }

    // MARK: - Node Content Measurement

    private struct TitleMetricKey: Hashable, Sendable {
        let tier: UInt8
        let maxTextWidth: Int
        let text: String
    }

    private struct TitleMetricResult: Sendable {
        let width: CGFloat
        let height: CGFloat
    }

    private static let titleSingleLineCache = AexusLRUCache<TitleMetricKey, TitleMetricResult>(maxCount: 2_048)
    private static let titleWrappedCache = AexusLRUCache<TitleMetricKey, CGFloat>(maxCount: 2_048)

    private static func titleAttributes(tier: UInt8) -> [NSAttributedString.Key: Any] {
        let font: NSFont
        switch tier {
        case 0: font = NSFont.systemFont(ofSize: 17.5, weight: .bold)
        case 1: font = NSFont.systemFont(ofSize: 15.5, weight: .semibold)
        default: font = NSFont.systemFont(ofSize: 15.0, weight: .medium)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        return [.font: font, .paragraphStyle: style]
    }

    private static func measureSingleLineTitle(_ text: String, tier: UInt8) -> TitleMetricResult {
        let key = TitleMetricKey(tier: tier, maxTextWidth: 0, text: text)
        return titleSingleLineCache.getOrInsert(forKey: key) {
            let attrs = titleAttributes(tier: tier)
            let rect = (text as NSString).boundingRect(
                with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs,
                context: nil
            )
            return TitleMetricResult(width: ceil(rect.width), height: ceil(rect.height))
        } ?? TitleMetricResult(width: CGFloat(text.count) * 14, height: 22)
    }

    private static func measureWrappedTitleHeight(_ text: String, tier: UInt8, columnWidth: CGFloat, singleLineHeight: CGFloat) -> CGFloat {
        let bucketWidth = max(60, Int(floor(columnWidth)))
        let key = TitleMetricKey(tier: tier, maxTextWidth: bucketWidth, text: text)
        return titleWrappedCache.getOrInsert(forKey: key) {
            let attrs = titleAttributes(tier: tier)
            // Reserve 2pt safety slack so SwiftUI's line-breaker never spills onto an extra unmeasured line.
            let measureWidth = max(56, CGFloat(bucketWidth) - 2)
            let rect = (text as NSString).boundingRect(
                with: CGSize(width: measureWidth, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs,
                context: nil
            )
            let maxHeight = max(singleLineHeight, 18) * 4
            return min(maxHeight, ceil(rect.height))
        } ?? singleLineHeight
    }

    public static func measureNodeSize(
        node: MindMapNodeModel,
        isRoot: Bool,
        depth: Int,
        numberingPrefix: String?,
        hiddenCount: Int,
        hasChildren: Bool = false
    ) -> CGSize {
        let fullTitle: String = {
            if let num = numberingPrefix, !num.isEmpty {
                return "\(num) \(node.displayTitle)"
            }
            return node.displayTitle
        }()

        let tier: UInt8 = isRoot ? 0 : (depth == 1 ? 1 : 2)
        let singleLine = measureSingleLineTitle(fullTitle, tier: tier)

        // Exact horizontal chrome matching MindMapTopicNodeCardView padding + 5pt HStack spacings + slack.
        var horizontalExtras: CGFloat = isRoot ? 44 : (depth == 1 ? 36 : 34)
        if let marker = node.marker { horizontalExtras += (markerBadgeWidths[marker] ?? 26) + 5 }
        if node.stickerRaw != nil { horizontalExtras += isRoot ? 24 : 22 }
        if !node.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { horizontalExtras += 18 }
        let hasPageSource = node.sourcePageIndex != nil && node.linkedStudyExcerptId != nil
        if hasPageSource {
            horizontalExtras += 38
        }
        if node.linkedNoteId != nil || node.linkedBlockPageId != nil {
            horizontalExtras += hasPageSource ? (companionProvenanceIconSize + 5) : 26
        }
        if hiddenCount > 0 { horizontalExtras += 30 }
        else if !isRoot && hasChildren { horizontalExtras += expandedFoldBadgeWidth }
        if node.resolvedShape == .diamond { horizontalExtras += 34 }
        else if node.resolvedShape == .hexagon { horizontalExtras += 22 }

        let minW: CGFloat = isRoot ? 156 : (depth == 1 ? 128 : 112)
        let maxW: CGFloat = isRoot ? 360 : (depth == 1 ? 336 : 344)
        let rawW = singleLine.width + horizontalExtras
        let width = max(minW, min(maxW, ceil(rawW)))

        let textColumnW = max(64, width - horizontalExtras)
        let measuredTitleH: CGFloat
        if singleLine.width <= textColumnW - 2 {
            measuredTitleH = singleLine.height
        } else {
            measuredTitleH = measureWrappedTitleHeight(
                fullTitle,
                tier: tier,
                columnWidth: textColumnW,
                singleLineHeight: singleLine.height
            )
        }

        let verticalPadding: CGFloat = isRoot ? 24 : 18
        let minCardHeight: CGFloat = isRoot ? 52 : (depth == 1 ? 42 : 38)
        var height: CGFloat = max(minCardHeight, measuredTitleH + verticalPadding)
        if let quote = node.quoteText, !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            height += 22
        }
        let showsTaskProgressInFooter = node.taskInfo != nil && node.marker?.impliedProgress == nil
        if !node.labels.isEmpty || showsTaskProgressInFooter {
            height += 23
        }
        if let eq = node.equationLatex, !eq.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            height += 20
        }

        return CGSize(width: width, height: ceil(height))
    }

    static let companionProvenanceIconSize: CGFloat = 18

    private static let markerBadgeWidths: [MindMapMarker: CGFloat] = {
        let font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        return Dictionary(uniqueKeysWithValues: MindMapMarker.allCases.map { marker in
            let labelWidth = (marker.shortBadgeText as NSString).size(withAttributes: [.font: font]).width
            return (marker, max(26, ceil(labelWidth + 12)))
        })
    }()

    private static let expandedFoldBadgeWidth: CGFloat = {
        let font = NSFont.systemFont(ofSize: 10, weight: .bold)
        let labelWidth = ("−" as NSString).size(withAttributes: [.font: font]).width
        return ceil(labelWidth + 12 + 5)
    }()

    // MARK: - 1. Balanced Mind Map (Center Radial Left/Right)

    private static func placeBalancedMindMap(
        root: MindMapNodeModel,
        sizes: [UUID: CGSize],
        visibleChildren: (UUID) -> [MindMapNodeModel],
        centers: inout [UUID: CGPoint],
        sides: inout [UUID: MindMapLayoutSide]
    ) {
        let hGap: CGFloat = 68
        let vGap: CGFloat = 18
        var subtreeSpanMemo: [UUID: CGFloat] = [:]

        func subtreeSpan(_ id: UUID) -> CGFloat {
            if let cached = subtreeSpanMemo[id] { return cached }
            let ownH = sizes[id]?.height ?? 42
            let kids = visibleChildren(id)
            guard !kids.isEmpty else {
                subtreeSpanMemo[id] = ownH
                return ownH
            }
            let childrenTotal = kids.reduce(CGFloat(0)) { $0 + subtreeSpan($1.id) } + CGFloat(max(0, kids.count - 1)) * vGap
            let result = max(ownH, childrenTotal)
            subtreeSpanMemo[id] = result
            return result
        }

        _ = subtreeSpan(root.id)
        centers[root.id] = .zero
        sides[root.id] = .center
        let rootSize = sizes[root.id] ?? CGSize(width: 164, height: 52)

        let topBranches = visibleChildren(root.id)
        var rightBranches: [MindMapNodeModel] = []
        var leftBranches: [MindMapNodeModel] = []
        var rightAcc: CGFloat = 0
        var leftAcc: CGFloat = 0

        for branch in topBranches {
            let span = subtreeSpan(branch.id)
            switch branch.preferredSide {
            case .right:
                rightBranches.append(branch)
                rightAcc += span + vGap
            case .left:
                leftBranches.append(branch)
                leftAcc += span + vGap
            case .auto:
                if rightAcc <= leftAcc {
                    rightBranches.append(branch)
                    rightAcc += span + vGap
                } else {
                    leftBranches.append(branch)
                    leftAcc += span + vGap
                }
            }
        }

        func layoutSideSubtree(node: MindMapNodeModel, anchorEdgeX: CGFloat, centerY: CGFloat, dir: CGFloat) {
            let sz = sizes[node.id] ?? CGSize(width: 132, height: 42)
            let cx = anchorEdgeX + dir * (sz.width * 0.5)
            centers[node.id] = CGPoint(x: cx, y: centerY)
            sides[node.id] = dir > 0 ? .right : .left

            let kids = visibleChildren(node.id)
            guard !kids.isEmpty else { return }
            let totalKidsSpan = kids.reduce(CGFloat(0)) { $0 + subtreeSpan($1.id) } + CGFloat(max(0, kids.count - 1)) * vGap
            var cursorY = centerY - totalKidsSpan * 0.5
            let nextAnchorX = cx + dir * (sz.width * 0.5 + hGap)
            for kid in kids {
                let kSpan = subtreeSpan(kid.id)
                let kCenterY = cursorY + kSpan * 0.5
                layoutSideSubtree(node: kid, anchorEdgeX: nextAnchorX, centerY: kCenterY, dir: dir)
                cursorY += kSpan + vGap
            }
        }

        if !rightBranches.isEmpty {
            let totalR = rightBranches.reduce(CGFloat(0)) { $0 + subtreeSpan($1.id) } + CGFloat(max(0, rightBranches.count - 1)) * (vGap + 8)
            var curY = -totalR * 0.5
            let startX = rootSize.width * 0.5 + hGap
            for b in rightBranches {
                let bSpan = subtreeSpan(b.id)
                layoutSideSubtree(node: b, anchorEdgeX: startX, centerY: curY + bSpan * 0.5, dir: 1)
                curY += bSpan + vGap + 8
            }
        }

        if !leftBranches.isEmpty {
            let totalL = leftBranches.reduce(CGFloat(0)) { $0 + subtreeSpan($1.id) } + CGFloat(max(0, leftBranches.count - 1)) * (vGap + 8)
            var curY = -totalL * 0.5
            let startX = -(rootSize.width * 0.5 + hGap)
            for b in leftBranches {
                let bSpan = subtreeSpan(b.id)
                layoutSideSubtree(node: b, anchorEdgeX: startX, centerY: curY + bSpan * 0.5, dir: -1)
                curY += bSpan + vGap + 8
            }
        }
    }

    // MARK: - 2 & 3. Horizontal Tree (`logicChart` & `braceMap`)

    private static func placeHorizontalTree(
        root: MindMapNodeModel,
        hGap: CGFloat,
        vGap: CGFloat,
        sizes: [UUID: CGSize],
        visibleChildren: (UUID) -> [MindMapNodeModel],
        centers: inout [UUID: CGPoint],
        sides: inout [UUID: MindMapLayoutSide]
    ) {
        var spanMemo: [UUID: CGFloat] = [:]
        func span(_ id: UUID) -> CGFloat {
            if let cached = spanMemo[id] { return cached }
            let ownH = sizes[id]?.height ?? 42
            let kids = visibleChildren(id)
            guard !kids.isEmpty else {
                spanMemo[id] = ownH
                return ownH
            }
            let sum = kids.reduce(CGFloat(0)) { $0 + span($1.id) } + CGFloat(max(0, kids.count - 1)) * vGap
            let res = max(ownH, sum)
            spanMemo[id] = res
            return res
        }
        _ = span(root.id)

        func place(node: MindMapNodeModel, leftEdgeX: CGFloat, centerY: CGFloat, isRootNode: Bool) {
            let sz = sizes[node.id] ?? CGSize(width: 132, height: 42)
            let cx = isRootNode ? 0 : (leftEdgeX + sz.width * 0.5)
            centers[node.id] = CGPoint(x: cx, y: centerY)
            sides[node.id] = isRootNode ? .center : .right

            let kids = visibleChildren(node.id)
            guard !kids.isEmpty else { return }
            let totalKids = kids.reduce(CGFloat(0)) { $0 + span($1.id) } + CGFloat(max(0, kids.count - 1)) * vGap
            var curY = centerY - totalKids * 0.5
            let nextLeftX = cx + sz.width * 0.5 + hGap
            for kid in kids {
                let kSpan = span(kid.id)
                place(node: kid, leftEdgeX: nextLeftX, centerY: curY + kSpan * 0.5, isRootNode: false)
                curY += kSpan + vGap
            }
        }

        place(node: root, leftEdgeX: 0, centerY: 0, isRootNode: true)
    }

    // MARK: - 4. Org Chart (Top-Down Vertical Hierarchy)

    private static func placeOrgChart(
        root: MindMapNodeModel,
        sizes: [UUID: CGSize],
        depths: [UUID: Int],
        visibleChildren: (UUID) -> [MindMapNodeModel],
        centers: inout [UUID: CGPoint],
        sides: inout [UUID: MindMapLayoutSide]
    ) {
        let hGap: CGFloat = 32
        let vGap: CGFloat = 68

        var maxHeightByDepth: [Int: CGFloat] = [:]
        for (id, sz) in sizes {
            let d = depths[id] ?? 0
            maxHeightByDepth[d] = max(maxHeightByDepth[d] ?? 48, sz.height)
        }
        let maxD = maxHeightByDepth.keys.max() ?? 0
        var centerYByDepth: [Int: CGFloat] = [:]
        var yAcc: CGFloat = 0
        for d in 0...maxD {
            let rowH = maxHeightByDepth[d] ?? 48
            if d == 0 {
                centerYByDepth[0] = 0
                yAcc = rowH * 0.5
            } else {
                yAcc += vGap + rowH * 0.5
                centerYByDepth[d] = yAcc
                yAcc += rowH * 0.5
            }
        }

        var leafCursorX: CGFloat = 0
        @discardableResult
        func placeOrg(_ node: MindMapNodeModel, depth: Int) -> CGFloat {
            let sz = sizes[node.id] ?? CGSize(width: 140, height: 44)
            let kids = visibleChildren(node.id)
            let cx: CGFloat
            if kids.isEmpty {
                cx = leafCursorX + sz.width * 0.5
                leafCursorX += sz.width + hGap
            } else {
                let childXs = kids.map { placeOrg($0, depth: depth + 1) }
                let mid = ((childXs.first ?? 0) + (childXs.last ?? 0)) * 0.5
                cx = mid
                leafCursorX = max(leafCursorX, cx + sz.width * 0.5 + hGap)
            }
            centers[node.id] = CGPoint(x: cx, y: centerYByDepth[depth] ?? CGFloat(depth) * 116)
            sides[node.id] = depth == 0 ? .center : .bottom
            return cx
        }

        let rootX = placeOrg(root, depth: 0)
        // Recenter tree so root sits cleanly at x = 0
        for id in centers.keys {
            centers[id]?.x -= rootX
        }
    }

    // MARK: - 5. Indented Tree Chart (`treeChart`)

    private static func placeIndentedTree(
        root: MindMapNodeModel,
        sizes: [UUID: CGSize],
        visibleChildren: (UUID) -> [MindMapNodeModel],
        centers: inout [UUID: CGPoint],
        sides: inout [UUID: MindMapLayoutSide]
    ) {
        let indentStep: CGFloat = 54
        let rowGap: CGFloat = 18
        var cursorY: CGFloat = 0

        func placeRow(_ node: MindMapNodeModel, depth: Int) {
            let sz = sizes[node.id] ?? CGSize(width: 148, height: 42)
            let leftX = CGFloat(depth) * indentStep
            let cy = cursorY + sz.height * 0.5
            centers[node.id] = CGPoint(x: leftX + sz.width * 0.5, y: cy)
            sides[node.id] = depth == 0 ? .center : .right
            cursorY += sz.height + rowGap

            for kid in visibleChildren(node.id) {
                placeRow(kid, depth: depth + 1)
            }
        }

        placeRow(root, depth: 0)
        if let rootPt = centers[root.id] {
            for id in centers.keys {
                centers[id]?.x -= rootPt.x
                centers[id]?.y -= rootPt.y
            }
        }
    }

    // MARK: - 6. Horizontal Chronological Timeline (`timeline`)

    private static func placeTimeline(
        root: MindMapNodeModel,
        sizes: [UUID: CGSize],
        visibleChildren: (UUID) -> [MindMapNodeModel],
        spineHex: String,
        centers: inout [UUID: CGPoint],
        sides: inout [UUID: MindMapLayoutSide],
        spines: inout [MindMapStructuralSpine]
    ) {
        let rootSize = sizes[root.id] ?? CGSize(width: 164, height: 52)
        centers[root.id] = .zero
        sides[root.id] = .center

        let milestones = visibleChildren(root.id)
        var cursorX: CGFloat = rootSize.width * 0.5 + 84
        let verticalOffset: CGFloat = 92
        let subVGap: CGFloat = 16

        func placeSubStack(_ parent: MindMapNodeModel, baseLeftX: CGFloat, startY: CGFloat, dirY: CGFloat) -> CGFloat {
            var curY = startY
            var maxRightX = baseLeftX
            func walkStack(_ n: MindMapNodeModel, indent: Int) {
                for child in visibleChildren(n.id) {
                    let sz = sizes[child.id] ?? CGSize(width: 132, height: 38)
                    let lx = baseLeftX + CGFloat(indent) * 28
                    let cy = curY + dirY * (sz.height * 0.5 + subVGap)
                    centers[child.id] = CGPoint(x: lx + sz.width * 0.5, y: cy)
                    sides[child.id] = dirY < 0 ? .top : .bottom
                    curY = cy + dirY * (sz.height * 0.5)
                    maxRightX = max(maxRightX, lx + sz.width)
                    walkStack(child, indent: indent + 1)
                }
            }
            walkStack(parent, indent: 1)
            return maxRightX
        }

        for (idx, milestone) in milestones.enumerated() {
            let dirY: CGFloat = (idx % 2 == 0) ? -1 : 1
            let sz = sizes[milestone.id] ?? CGSize(width: 148, height: 44)
            let leftX = cursorX
            let cx = leftX + sz.width * 0.5
            let cy = dirY * verticalOffset
            centers[milestone.id] = CGPoint(x: cx, y: cy)
            sides[milestone.id] = dirY < 0 ? .top : .bottom

            let stackStartY = cy + dirY * (sz.height * 0.5)
            let maxSubRightX = placeSubStack(milestone, baseLeftX: leftX, startY: stackStartY, dirY: dirY)
            cursorX = max(leftX + sz.width, maxSubRightX) + 56
        }

        let spineEndX = max(rootSize.width * 0.5 + 120, cursorX - 20)
        spines.append(MindMapStructuralSpine(
            id: "timeline-axis-\(root.id.uuidString)",
            kind: .timeline,
            start: CGPoint(x: rootSize.width * 0.5, y: 0),
            end: CGPoint(x: spineEndX, y: 0),
            colorHex: spineHex
        ))
    }

    // MARK: - 7. Ishikawa Cause-and-Effect Fishbone (`fishbone`)

    private static func placeFishbone(
        root: MindMapNodeModel,
        sizes: [UUID: CGSize],
        visibleChildren: (UUID) -> [MindMapNodeModel],
        spineHex: String,
        centers: inout [UUID: CGPoint],
        sides: inout [UUID: MindMapLayoutSide],
        spines: inout [MindMapStructuralSpine]
    ) {
        // Root ("Effect" fish head) sits at origin (0, 0), causal spine extends leftward (negative X)
        let rootSize = sizes[root.id] ?? CGSize(width: 172, height: 54)
        centers[root.id] = .zero
        sides[root.id] = .center

        let categories = visibleChildren(root.id)
        var spineCursorX: CGFloat = -(rootSize.width * 0.5 + 96)
        let boneVerticalBase: CGFloat = 104
        let leafGapY: CGFloat = 16

        for (idx, cat) in categories.enumerated() {
            let dirY: CGFloat = (idx % 2 == 0) ? -1 : 1
            let catSize = sizes[cat.id] ?? CGSize(width: 144, height: 42)

            // Measure sub-causes first so we know horizontal clearance leftward
            var flattenedLeaves: [(node: MindMapNodeModel, depthOffset: Int)] = []
            func collectBoneLeaves(_ n: MindMapNodeModel, depthOff: Int) {
                for k in visibleChildren(n.id) {
                    flattenedLeaves.append((k, depthOff))
                    collectBoneLeaves(k, depthOff: depthOff + 1)
                }
            }
            collectBoneLeaves(cat, depthOff: 0)

            let catCenterY = dirY * (boneVerticalBase + CGFloat(flattenedLeaves.count) * 26)
            let catCenterX = spineCursorX - 42 - catSize.width * 0.5
            centers[cat.id] = CGPoint(x: catCenterX, y: catCenterY)
            sides[cat.id] = dirY < 0 ? .top : .bottom

            var minBoneX = catCenterX - catSize.width * 0.5
            var curY = catCenterY - dirY * (catSize.height * 0.5 + leafGapY)
            if abs(curY) < 42 {
                // Keep leaves safely away from the central spine
                curY = catCenterY + dirY * (catSize.height * 0.5 + leafGapY)
            }

            // Stack sub-causes neatly outward away from the central spine so zero overlap occurs
            var outwardY = catCenterY + dirY * (catSize.height * 0.5 + leafGapY)
            for (leaf, depthOff) in flattenedLeaves {
                let lSz = sizes[leaf.id] ?? CGSize(width: 132, height: 38)
                let lx = catCenterX - CGFloat(depthOff + 1) * 24
                let ly = outwardY + dirY * (lSz.height * 0.5)
                centers[leaf.id] = CGPoint(x: lx, y: ly)
                sides[leaf.id] = .left
                outwardY = ly + dirY * (lSz.height * 0.5 + leafGapY)
                minBoneX = min(minBoneX, lx - lSz.width * 0.5)
            }

            // Advance leftward on even/odd pair completion
            if idx % 2 == 1 {
                spineCursorX = min(spineCursorX - 180, minBoneX - 64)
            } else {
                spineCursorX = min(spineCursorX, minBoneX + 40)
            }
        }

        let tailX = min(-(rootSize.width * 0.5 + 160), spineCursorX - 80)
        spines.append(MindMapStructuralSpine(
            id: "fishbone-spine-\(root.id.uuidString)",
            kind: .fishbone,
            start: CGPoint(x: tailX, y: 0),
            end: CGPoint(x: -rootSize.width * 0.5, y: 0),
            colorHex: spineHex
        ))
    }

    // MARK: - Collision Separation & Coordinate Sanitization

    private static func sanitizeAndSeparateCollisions(
        orderedIds: [UUID],
        rootId: UUID,
        sizes: [UUID: CGSize],
        centers: inout [UUID: CGPoint]
    ) {
        for id in orderedIds {
            let pt = centers[id] ?? .zero
            centers[id] = CGPoint(
                x: pt.x.isFinite ? pt.x : 0,
                y: pt.y.isFinite ? pt.y : 0
            )
        }

        let pad: CGFloat = 10
        guard orderedIds.count > 1 else { return }

        // Resolve UUID lookups once; retain the original sweep and pair update order.
        var indexById: [UUID: Int] = [:]
        var nodeIds: [UUID] = []
        var nodeCenters: [CGPoint] = []
        var nodeSizes: [CGSize] = []
        var orderedIndices: [Int] = []
        indexById.reserveCapacity(orderedIds.count)
        nodeIds.reserveCapacity(orderedIds.count)
        nodeCenters.reserveCapacity(orderedIds.count)
        nodeSizes.reserveCapacity(orderedIds.count)
        orderedIndices.reserveCapacity(orderedIds.count)
        for id in orderedIds {
            if let index = indexById[id] {
                orderedIndices.append(index)
                continue
            }
            let index = nodeIds.count
            indexById[id] = index
            nodeIds.append(id)
            nodeCenters.append(centers[id] ?? .zero)
            nodeSizes.append(sizes[id] ?? CGSize(width: 132, height: 42))
            orderedIndices.append(index)
        }

        for _ in 0..<6 {
            let sortedByMinX = orderedIndices.sorted { lhs, rhs in
                let lx = nodeCenters[lhs].x - nodeSizes[lhs].width * 0.5
                let rx = nodeCenters[rhs].x - nodeSizes[rhs].width * 0.5
                return lx < rx
            }
            var movedAny = false
            for i in 0..<sortedByMinX.count {
                let indexA = sortedByMinX[i]
                let idA = nodeIds[indexA]
                let cA = nodeCenters[indexA]
                let sA = nodeSizes[indexA]
                let maxXA = cA.x + sA.width * 0.5 + pad

                // The outer snapshot stays fixed while pair updates accumulate.
                for j in (i + 1)..<sortedByMinX.count {
                    let indexB = sortedByMinX[j]
                    let idB = nodeIds[indexB]
                    let cB = nodeCenters[indexB]
                    let sB = nodeSizes[indexB]
                    let minXB = cB.x - sB.width * 0.5
                    if minXB >= maxXA {
                        break
                    }

                    let minDistX = (sA.width + sB.width) * 0.5 + pad
                    let minDistY = (sA.height + sB.height) * 0.5 + pad
                    let dx = cB.x - cA.x
                    let dy = cB.y - cA.y

                    if abs(dx) < minDistX && abs(dy) < minDistY {
                        let overlapX = minDistX - abs(dx)
                        let overlapY = minDistY - abs(dy)
                        if overlapY <= overlapX {
                            let signY: CGFloat = dy >= 0 ? 1 : -1
                            if idA == rootId {
                                nodeCenters[indexB].y += signY * overlapY
                            } else if idB == rootId {
                                nodeCenters[indexA].y -= signY * overlapY
                            } else {
                                nodeCenters[indexA].y -= signY * overlapY * 0.5
                                nodeCenters[indexB].y += signY * overlapY * 0.5
                            }
                        } else {
                            let signX: CGFloat = dx >= 0 ? 1 : -1
                            if idA == rootId {
                                nodeCenters[indexB].x += signX * overlapX
                            } else if idB == rootId {
                                nodeCenters[indexA].x -= signX * overlapX
                            } else {
                                nodeCenters[indexA].x -= signX * overlapX * 0.5
                                nodeCenters[indexB].x += signX * overlapX * 0.5
                            }
                        }
                        movedAny = true
                    }
                }
            }
            if !movedAny { break }
        }

        for index in nodeIds.indices {
            centers[nodeIds[index]] = nodeCenters[index]
        }
    }

    private static func computeBounds(centers: [UUID: CGPoint], sizes: [UUID: CGSize]) -> CGRect {
        guard !centers.isEmpty else {
            return CGRect(x: -200, y: -150, width: 400, height: 300)
        }
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for (id, c) in centers where c.x.isFinite && c.y.isFinite {
            let sz = sizes[id] ?? CGSize(width: 140, height: 44)
            minX = min(minX, c.x - sz.width * 0.5)
            maxX = max(maxX, c.x + sz.width * 0.5)
            minY = min(minY, c.y - sz.height * 0.5)
            maxY = max(maxY, c.y + sz.height * 0.5)
        }
        guard minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite else {
            return CGRect(x: -200, y: -150, width: 400, height: 300)
        }
        return CGRect(x: minX, y: minY, width: max(120, maxX - minX), height: max(80, maxY - minY))
    }

    // MARK: - Connector Routing

    private static func buildRoutedEdges(
        document: MindMapDocument,
        structure: MindMapStructure,
        lineStyle: String,
        branchWeight: XmindBranchWeight,
        frames: [UUID: CGRect],
        depths: [UUID: Int],
        sides: [UUID: MindMapLayoutSide],
        branchColors: [UUID: String],
        hiddenNodeIds: Set<UUID>,
        visibleChildren: (UUID) -> [MindMapNodeModel]
    ) -> [MindMapRoutedEdge] {
        var out: [MindMapRoutedEdge] = []
        let wScale = branchWeight.scaleFactor

        //BraceMap draws one shared curly brace per parent spanning its visible children
        if structure == .braceMap {
            for parent in document.nodes where !hiddenNodeIds.contains(parent.id) {
                let kids = visibleChildren(parent.id)
                guard !kids.isEmpty, let pRect = frames[parent.id] else { continue }
                let kidRects = kids.compactMap { frames[$0.id] }
                guard let topY = kidRects.map(\.midY).min(),
                      let botY = kidRects.map(\.midY).max(),
                      let minChildX = kidRects.map(\.minX).min() else { continue }
                let startPt = CGPoint(x: pRect.maxX + 6, y: pRect.midY)
                let tipX = (pRect.maxX + minChildX) * 0.5
                let color = branchColors[kids[0].id] ?? "#E5A900"
                out.append(MindMapRoutedEdge(
                    id: "brace-\(parent.id.uuidString)",
                    sourceId: parent.id,
                    targetId: kids[0].id,
                    start: startPt,
                    control1: CGPoint(x: tipX, y: topY),
                    control2: CGPoint(x: tipX, y: botY),
                    end: CGPoint(x: minChildX - 4, y: (topY + botY) * 0.5),
                    elbowMidX: tipX,
                    elbowMidY: nil,
                    startWidth: 2.2 * wScale,
                    endWidth: 1.8 * wScale,
                    depth: depths[parent.id] ?? 0,
                    colorHex: color,
                    kind: .curlyBrace
                ))
            }
            return out
        }

        for child in document.nodes where !hiddenNodeIds.contains(child.id) {
            guard let pid = child.parentId,
                  !hiddenNodeIds.contains(pid),
                  let fromRect = frames[pid],
                  let toRect = frames[child.id] else { continue }

            let depth = depths[child.id] ?? 1
            let color = branchColors[child.id] ?? "#E5A900"
            let startW = (depth <= 1 ? 4.2 : 2.3) * wScale
            let endW = (depth <= 1 ? 1.8 : 1.5) * wScale

            switch structure {
            case .orgChart:
                let p1 = CGPoint(x: fromRect.midX, y: fromRect.maxY)
                let p2 = CGPoint(x: toRect.midX, y: toRect.minY)
                let midY = (p1.y + p2.y) * 0.5
                let kind: MindMapRoutedEdge.CurveKind = lineStyle == "straight"
                    ? .straight
                    : (lineStyle == "orthogonal" ? .roundedElbow : .cubicBezier)
                out.append(MindMapRoutedEdge(
                    id: "\(pid.uuidString)->\(child.id.uuidString)",
                    sourceId: pid,
                    targetId: child.id,
                    start: p1,
                    control1: CGPoint(x: p1.x, y: midY),
                    control2: CGPoint(x: p2.x, y: midY),
                    end: p2,
                    elbowMidX: nil,
                    elbowMidY: midY,
                    startWidth: 2.4 * wScale,
                    endWidth: 2.0 * wScale,
                    depth: depth,
                    colorHex: color,
                    kind: kind
                ))

            case .treeChart:
                let trunkX = fromRect.minX + 20
                let p1 = CGPoint(x: trunkX, y: fromRect.maxY)
                let p2 = CGPoint(x: toRect.minX, y: toRect.midY)
                out.append(MindMapRoutedEdge(
                    id: "\(pid.uuidString)->\(child.id.uuidString)",
                    sourceId: pid,
                    targetId: child.id,
                    start: p1,
                    control1: CGPoint(x: trunkX, y: p2.y),
                    control2: CGPoint(x: trunkX, y: p2.y),
                    end: p2,
                    elbowMidX: trunkX,
                    elbowMidY: p2.y,
                    startWidth: 2.0 * wScale,
                    endWidth: 1.8 * wScale,
                    depth: depth,
                    colorHex: color,
                    kind: .roundedElbow
                ))

            case .timeline:
                if pid == document.rootNodeId {
                    // Connect vertical tick from timeline axis (y = 0) to milestone top/bottom edge
                    let p1 = CGPoint(x: toRect.midX, y: 0)
                    let p2 = CGPoint(x: toRect.midX, y: toRect.midY < 0 ? toRect.maxY : toRect.minY)
                    out.append(MindMapRoutedEdge(
                        id: "\(pid.uuidString)->\(child.id.uuidString)",
                        sourceId: pid,
                        targetId: child.id,
                        start: p1,
                        control1: p1,
                        control2: p2,
                        end: p2,
                        elbowMidX: nil,
                        elbowMidY: nil,
                        startWidth: 2.5 * wScale,
                        endWidth: 2.2 * wScale,
                        depth: depth,
                        colorHex: color,
                        kind: .straight
                    ))
                } else {
                    let trunkX = fromRect.minX + 18
                    let fromY = toRect.midY < fromRect.midY ? fromRect.minY : fromRect.maxY
                    let p1 = CGPoint(x: trunkX, y: fromY)
                    let p2 = CGPoint(x: toRect.minX, y: toRect.midY)
                    out.append(MindMapRoutedEdge(
                        id: "\(pid.uuidString)->\(child.id.uuidString)",
                        sourceId: pid,
                        targetId: child.id,
                        start: p1,
                        control1: CGPoint(x: trunkX, y: p2.y),
                        control2: CGPoint(x: trunkX, y: p2.y),
                        end: p2,
                        elbowMidX: trunkX,
                        elbowMidY: p2.y,
                        startWidth: 1.8 * wScale,
                        endWidth: 1.6 * wScale,
                        depth: depth,
                        colorHex: color,
                        kind: .roundedElbow
                    ))
                }

            case .fishbone:
                if pid == document.rootNodeId {
                    // Angled 60-degree rib from spine (y = 0) into category bone
                    let targetPt = CGPoint(x: toRect.maxX, y: toRect.midY)
                    let spineConnectX = targetPt.x + abs(targetPt.y) * 0.45
                    let startPt = CGPoint(x: spineConnectX, y: 0)
                    out.append(MindMapRoutedEdge(
                        id: "\(pid.uuidString)->\(child.id.uuidString)",
                        sourceId: pid,
                        targetId: child.id,
                        start: startPt,
                        control1: startPt,
                        control2: targetPt,
                        end: targetPt,
                        elbowMidX: nil,
                        elbowMidY: nil,
                        startWidth: 3.0 * wScale,
                        endWidth: 2.2 * wScale,
                        depth: depth,
                        colorHex: color,
                        kind: .fishboneRib
                    ))
                } else {
                    let p1 = CGPoint(x: fromRect.midX, y: toRect.midY < fromRect.midY ? fromRect.minY : fromRect.maxY)
                    let p2 = CGPoint(x: toRect.maxX, y: toRect.midY)
                    out.append(MindMapRoutedEdge(
                        id: "\(pid.uuidString)->\(child.id.uuidString)",
                        sourceId: pid,
                        targetId: child.id,
                        start: p1,
                        control1: CGPoint(x: p1.x, y: p2.y),
                        control2: CGPoint(x: p1.x, y: p2.y),
                        end: p2,
                        elbowMidX: p1.x,
                        elbowMidY: p2.y,
                        startWidth: 1.8 * wScale,
                        endWidth: 1.6 * wScale,
                        depth: depth,
                        colorHex: color,
                        kind: .roundedElbow
                    ))
                }

            case .mindMap, .logicChart, .braceMap:
                let isRight = toRect.midX >= fromRect.midX
                let p1 = CGPoint(x: isRight ? fromRect.maxX : fromRect.minX, y: fromRect.midY)
                let p2 = CGPoint(x: isRight ? toRect.minX : toRect.maxX, y: toRect.midY)
                let dx = p2.x - p1.x
                let c1 = CGPoint(x: p1.x + dx * 0.46, y: p1.y)
                let c2 = CGPoint(x: p2.x - dx * 0.44, y: p2.y)
                let midX = (p1.x + p2.x) * 0.5
                let resolvedKind: MindMapRoutedEdge.CurveKind = {
                    switch lineStyle {
                    case "straight": return .straight
                    case "orthogonal": return .roundedElbow
                    case "curved": return .cubicBezier
                    default: return depth <= 1 ? .taperedBezier : .cubicBezier
                    }
                }()
                out.append(MindMapRoutedEdge(
                    id: "\(pid.uuidString)->\(child.id.uuidString)",
                    sourceId: pid,
                    targetId: child.id,
                    start: p1,
                    control1: c1,
                    control2: c2,
                    end: p2,
                    elbowMidX: midX,
                    elbowMidY: nil,
                    startWidth: startW,
                    endWidth: endW,
                    depth: depth,
                    colorHex: color,
                    kind: resolvedKind
                ))
            }
        }
        return out
    }

    // MARK: - Structural Annotations Resolution

    private static func resolveBoundaries(
        document: MindMapDocument,
        frames: [UUID: CGRect],
        hiddenNodeIds: Set<UUID>
    ) -> [MindMapResolvedBoundary] {
        var resolved: [MindMapResolvedBoundary] = []
        for b in document.annotations.boundaries {
            var memberIds = Set<UUID>()
            if !b.nodeIds.isEmpty {
                memberIds.formUnion(b.nodeIds)
            } else {
                memberIds.insert(b.rootNodeId)
                memberIds.formUnion(document.descendantIds(of: b.rootNodeId))
            }
            let rects = memberIds.filter { !hiddenNodeIds.contains($0) }.compactMap { frames[$0] }
            guard let first = rects.first else { continue }
            var unionRect = rects.dropFirst().reduce(first) { $0.union($1) }
            unionRect = unionRect.insetBy(dx: -16, dy: -16)
            unionRect.origin.y -= 10
            unionRect.size.height += 10
            resolved.append(MindMapResolvedBoundary(
                id: b.id,
                rootNodeId: b.rootNodeId,
                rect: unionRect,
                title: b.title,
                colorHex: b.colorHex,
                isDashed: b.isDashed
            ))
        }
        return resolved
    }

    private static func resolveSummaries(
        document: MindMapDocument,
        structure: MindMapStructure,
        frames: [UUID: CGRect],
        sides: [UUID: MindMapLayoutSide],
        visibleChildren: (UUID) -> [MindMapNodeModel]
    ) -> [MindMapResolvedSummary] {
        var resolved: [MindMapResolvedSummary] = []
        for s in document.annotations.summaries {
            let allKids = visibleChildren(s.parentNodeId)
            let targets: [MindMapNodeModel]
            if !s.targetNodeIds.isEmpty {
                let targetSet = Set(s.targetNodeIds)
                targets = allKids.filter { targetSet.contains($0.id) }
            } else {
                targets = allKids
            }
            guard !targets.isEmpty else { continue }
            var spanRects: [CGRect] = []
            for t in targets {
                if let r = frames[t.id] { spanRects.append(r) }
                for descId in document.descendantIds(of: t.id) {
                    if let dr = frames[descId] { spanRects.append(dr) }
                }
            }
            guard let first = spanRects.first else { continue }
            let box = spanRects.dropFirst().reduce(first) { $0.union($1) }
            let primarySide = sides[targets[0].id] ?? .right
            let isLeft = (primarySide == .left && structure == .mindMap)

            let braceX = isLeft ? (box.minX - 18) : (box.maxX + 18)
            let tipX = isLeft ? (braceX - 14) : (braceX + 14)
            let midY = box.midY
            let summaryFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
            let summaryTitleW = ceil((s.title as NSString).size(withAttributes: [.font: summaryFont]).width)
            let pillW = max(92, min(220, summaryTitleW + 28))
            let pillH: CGFloat = 30
            let pillX = isLeft ? (tipX - 8 - pillW) : (tipX + 8)

            resolved.append(MindMapResolvedSummary(
                id: s.id,
                parentNodeId: s.parentNodeId,
                braceTop: CGPoint(x: braceX, y: box.minY + 4),
                braceTip: CGPoint(x: tipX, y: midY),
                braceBottom: CGPoint(x: braceX, y: box.maxY - 4),
                labelRect: CGRect(x: pillX, y: midY - pillH * 0.5, width: pillW, height: pillH),
                side: isLeft ? .left : .right,
                title: s.title,
                colorHex: s.colorHex
            ))
        }
        return resolved
    }

    private static func resolveRelationships(
        document: MindMapDocument,
        frames: [UUID: CGRect],
        hiddenNodeIds: Set<UUID>
    ) -> [MindMapResolvedRelationship] {
        var resolved: [MindMapResolvedRelationship] = []
        for r in document.annotations.relationships {
            guard !hiddenNodeIds.contains(r.sourceNodeId),
                  !hiddenNodeIds.contains(r.targetNodeId),
                  let f1 = frames[r.sourceNodeId],
                  let f2 = frames[r.targetNodeId] else { continue }

            let c1Center = CGPoint(x: f1.midX, y: f1.midY)
            let c2Center = CGPoint(x: f2.midX, y: f2.midY)
            let start = borderPoint(on: f1, toward: c2Center)
            let end = borderPoint(on: f2, toward: c1Center)
            let linearMid = CGPoint(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5)
            let apex = CGPoint(
                x: linearMid.x + CGFloat(r.bendOffset.x),
                y: linearMid.y + CGFloat(r.bendOffset.y)
            )
            let ctrl1 = CGPoint(x: (start.x + apex.x) * 0.5, y: apex.y)
            let ctrl2 = CGPoint(x: (end.x + apex.x) * 0.5, y: apex.y)
            let bezierMid = cubicBezierPoint(t: 0.5, p0: start, p1: ctrl1, p2: ctrl2, p3: end)

            resolved.append(MindMapResolvedRelationship(
                id: r.id,
                sourceNodeId: r.sourceNodeId,
                targetNodeId: r.targetNodeId,
                start: start,
                control1: ctrl1,
                control2: ctrl2,
                end: end,
                midPoint: bezierMid,
                label: r.label,
                colorHex: r.colorHex,
                isDashed: r.isDashed
            ))
        }
        return resolved
    }

    private static func borderPoint(on rect: CGRect, toward target: CGPoint) -> CGPoint {
        let cx = rect.midX
        let cy = rect.midY
        let dx = target.x - cx
        let dy = target.y - cy
        guard abs(dx) > 0.001 || abs(dy) > 0.001 else { return CGPoint(x: cx, y: rect.minY) }
        let hw = max(1, rect.width * 0.5)
        let hh = max(1, rect.height * 0.5)
        let scale = 1.0 / max(abs(dx) / hw, abs(dy) / hh)
        return CGPoint(x: cx + dx * scale, y: cy + dy * scale)
    }

    public static func cubicBezierPoint(t: CGFloat, p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint) -> CGPoint {
        let u = 1.0 - t
        let tt = t * t
        let uu = u * u
        let uuu = uu * u
        let ttt = tt * t
        let x = uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x
        let y = uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y
        return CGPoint(x: x, y: y)
    }

    public static func formatTopicNumber(path: [Int], style: XmindNumberingStyle) -> String {
        guard !path.isEmpty else { return "" }
        switch style {
        case .none:
            return ""
        case .decimal:
            return path.map(String.init).joined(separator: ".")
        case .roman, .legal:
            return XmindNumberingEngine.format(path: path, style: style)
        }
    }
}
