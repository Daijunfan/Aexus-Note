import Foundation
import CoreGraphics
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Content-Aware Xmind Topic Sizing (True CJK & Latin Editorial Proportions)

/// Measures authentic, tight Xmind 2024 topic dimensions so short titles ("Hello", "API") hug their text cleanly
/// while longer CJK / English titles expand smoothly up to 2 wrapped lines without ugly mid-word truncation.
public enum XmindTopicSizing {
    public static func measureSize(
        for node: GraphNode,
        nodeStyle: XmindNodeVisualStyle,
        isMiniMode: Bool,
        shape: XmindTopicShape? = nil,
        hasMarker: Bool = false
    ) -> CGSize {
        if isMiniMode {
            return DiagramCardMetrics.mini.cardSize
        }
        if nodeStyle == .card {
            return DiagramCardMetrics.full.cardSize
        }

        let isCentralHero = (node.layerIndex == 0 && node.outDegree > 0)
        let isSubtopic = (node.layerIndex >= 2)
        let hasNoteBadge = !node.isLocked && !node.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let effectiveShape: XmindTopicShape = shape ?? (isSubtopic ? .underline : .roundedRect)

        let fontSize: CGFloat = isCentralHero ? 15.5 : (isSubtopic ? 13.0 : 13.5)
        let fontWeight: CGFloat = isCentralHero ? 0.4 : (isSubtopic ? 0.0 : 0.23) // bold / medium / semibold
        let horizontalPad: CGFloat = {
            var pad: CGFloat = isCentralHero ? 38.0 : (isSubtopic ? 20.0 : 28.0)
            if hasMarker { pad += 20.0 }
            if node.isLocked || hasNoteBadge { pad += 16.0 }
            if effectiveShape == .diamond { pad += 34.0 }
            else if effectiveShape == .hexagon { pad += 24.0 }
            else if effectiveShape == .capsule { pad += 10.0 }
            return pad
        }()

        let minW: CGFloat = isCentralHero ? 132.0 : (isSubtopic ? 82.0 : 96.0)
        let maxW: CGFloat = isCentralHero ? 268.0 : (isSubtopic ? 236.0 : 244.0)

        let singleLineTextW = measureTextWidth(node.displayTitle, fontSize: fontSize, weight: fontWeight)
        let naturalW = ceil(singleLineTextW + horizontalPad)

        let finalW = max(minW, min(maxW, naturalW))
        let maxTextW = max(44.0, finalW - horizontalPad)
        let needsTwoLines = singleLineTextW > maxTextW + 2.0

        let baseH: CGFloat
        if isCentralHero {
            baseH = needsTwoLines ? 66.0 : 50.0
        } else if isSubtopic && effectiveShape == .underline {
            baseH = needsTwoLines ? 48.0 : 34.0
        } else {
            baseH = needsTwoLines ? 54.0 : 40.0
        }

        let finalH: CGFloat = (effectiveShape == .diamond) ? (baseH + 14.0) : baseH
        return CGSize(width: round(finalW), height: round(finalH))
    }

    /// Computes exact per-node size dictionary for all nodes in a graph.
    public static func measureAll(
        in graph: KnowledgeGraph,
        nodeStyle: XmindNodeVisualStyle,
        isMiniMode: Bool,
        shapesByNodeId: [UUID: XmindTopicShape] = [:],
        markersByNodeId: [UUID: XmindTopicMarker] = [:]
    ) -> [UUID: CGSize] {
        var sizes: [UUID: CGSize] = [:]
        sizes.reserveCapacity(graph.nodes.count)
        for node in graph.nodes {
            sizes[node.id] = measureSize(
                for: node,
                nodeStyle: nodeStyle,
                isMiniMode: isMiniMode,
                shape: shapesByNodeId[node.id],
                hasMarker: markersByNodeId[node.id] != nil
            )
        }
        return sizes
    }

    private static func measureTextWidth(_ text: String, fontSize: CGFloat, weight: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return fontSize * 2.0 }
        #if canImport(AppKit)
        let nsWeight: NSFont.Weight
        if weight >= 0.35 {
            nsWeight = .bold
        } else if weight >= 0.18 {
            nsWeight = .semibold
        } else {
            nsWeight = .medium
        }
        let font = NSFont.systemFont(ofSize: fontSize, weight: nsWeight)
        let size = (text as NSString).size(withAttributes: [.font: font])
        return ceil(size.width)
        #else
        var total: CGFloat = 0
        for scalar in text.unicodeScalars {
            // Wide CJK & emoji scalars occupy ~1.02em; Latin/digits occupy ~0.58em
            if scalar.value >= 0x2E80 {
                total += fontSize * 1.02
            } else {
                total += fontSize * 0.58
            }
        }
        return ceil(total)
        #endif
    }
}

// MARK: - Resolved Xmind Pro Structural Annotations Geometry

/// World-space computed geometry for a live Xmind Boundary enclosing a topic & all its visible descendants.
public struct ResolvedXmindBoundary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let boundary: XmindBoundary
    public let rect: CGRect
    public let memberNodeIds: Set<UUID>

    public init(boundary: XmindBoundary, rect: CGRect, memberNodeIds: Set<UUID>) {
        self.id = boundary.id
        self.boundary = boundary
        self.rect = rect
        self.memberNodeIds = memberNodeIds
    }
}

/// World-space computed geometry for an Xmind Summary curly brace `{` / `}` spanning a parent topic's visible children.
public struct ResolvedXmindSummary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let summary: XmindSummary
    /// Top anchor of the curly brace in world coordinates.
    public let braceStart: CGPoint
    /// Bottom anchor of the curly brace in world coordinates.
    public let braceEnd: CGPoint
    /// Tip point where the summary label pill connects (`+1` = right-pointing `}`, `-1` = left-pointing `{`).
    public let braceTip: CGPoint
    public let side: Int
    /// Center point for the summary callout pill in world coordinates.
    public let pillCenter: CGPoint
    public let pillSize: CGSize

    public init(
        summary: XmindSummary,
        braceStart: CGPoint,
        braceEnd: CGPoint,
        braceTip: CGPoint,
        side: Int,
        pillCenter: CGPoint,
        pillSize: CGSize
    ) {
        self.id = summary.id
        self.summary = summary
        self.braceStart = braceStart
        self.braceEnd = braceEnd
        self.braceTip = braceTip
        self.side = side
        self.pillCenter = pillCenter
        self.pillSize = pillSize
    }
}

/// World-space computed geometry for an Xmind Relationship free-form curved callout arrow between ANY two topics.
public struct ResolvedXmindRelationship: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let relationship: XmindRelationship
    public let startPoint: CGPoint
    public let endPoint: CGPoint
    public let controlPoint: CGPoint
    public let labelAnchor: CGPoint

    public init(
        relationship: XmindRelationship,
        startPoint: CGPoint,
        endPoint: CGPoint,
        controlPoint: CGPoint,
        labelAnchor: CGPoint
    ) {
        self.id = relationship.id
        self.relationship = relationship
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.controlPoint = controlPoint
        self.labelAnchor = labelAnchor
    }
}

/// Pure, unit-testable engine computing live world-space geometry for Boundaries, Summaries, and Relationships.
public enum XmindAnnotationsEngine {
    /// Collects `rootId` plus all visible explicit-link descendants reachable from `rootId` (cycle-safe BFS).
    public static func visibleSubtreeIds(rootId: UUID, in graph: KnowledgeGraph) -> Set<UUID> {
        guard graph.node(for: rootId) != nil else { return [] }
        var outMap: [UUID: [UUID]] = [:]
        for edge in graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
        }
        var visited: Set<UUID> = [rootId]
        var queue: [UUID] = [rootId]
        var head = 0
        while head < queue.count {
            let current = queue[head]
            head += 1
            for next in outMap[current] ?? [] where graph.node(for: next) != nil && visited.insert(next).inserted {
                queue.append(next)
            }
        }
        return visited
    }

    /// Resolves world-space bounding rectangles for all active Boundaries visible in `graph`.
    public static func resolveBoundaries(
        _ boundaries: [XmindBoundary],
        in graph: KnowledgeGraph,
        fallbackCardSize: CGSize
    ) -> [ResolvedXmindBoundary] {
        guard !boundaries.isEmpty, !graph.nodes.isEmpty else { return [] }
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        var results: [ResolvedXmindBoundary] = []

        for boundary in boundaries {
            guard nodeById[boundary.rootNodeId] != nil else { continue }
            let members = visibleSubtreeIds(rootId: boundary.rootNodeId, in: graph)
            guard !members.isEmpty else { continue }

            var minX = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude

            for id in members {
                guard let node = nodeById[id] else { continue }
                let size = node.resolvedSize(fallback: fallbackCardSize)
                minX = min(minX, node.position.x - size.width * 0.5)
                maxX = max(maxX, node.position.x + size.width * 0.5)
                minY = min(minY, node.position.y - size.height * 0.5)
                maxY = max(maxY, node.position.y + size.height * 0.5)
            }
            guard minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite else { continue }

            let padX: CGFloat = 18.0
            let padTop: CGFloat = 28.0 // Room for floating boundary header pill
            let padBottom: CGFloat = 18.0
            let rect = CGRect(
                x: minX - padX,
                y: minY - padTop,
                width: (maxX - minX) + padX * 2,
                height: (maxY - minY) + padTop + padBottom
            )
            results.append(ResolvedXmindBoundary(boundary: boundary, rect: rect, memberNodeIds: members))
        }
        return results
    }

    /// Resolves world-space curly braces & callout pills for all active Summaries visible in `graph`.
    public static func resolveSummaries(
        _ summaries: [XmindSummary],
        in graph: KnowledgeGraph,
        fallbackCardSize: CGSize
    ) -> [ResolvedXmindSummary] {
        guard !summaries.isEmpty, !graph.nodes.isEmpty else { return [] }
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        var results: [ResolvedXmindSummary] = []

        for summary in summaries {
            guard let parent = nodeById[summary.parentNodeId] else { continue }
            var descendants = visibleSubtreeIds(rootId: summary.parentNodeId, in: graph)
            descendants.remove(summary.parentNodeId)
            // If parent has no visible children (e.g. collapsed or leaf), span the parent itself cleanly
            let spanIds = descendants.isEmpty ? Set([summary.parentNodeId]) : descendants

            var minX = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude
            var avgCenterX: CGFloat = 0

            for id in spanIds {
                guard let node = nodeById[id] else { continue }
                let size = node.resolvedSize(fallback: fallbackCardSize)
                minX = min(minX, node.position.x - size.width * 0.5)
                maxX = max(maxX, node.position.x + size.width * 0.5)
                minY = min(minY, node.position.y - size.height * 0.5)
                maxY = max(maxY, node.position.y + size.height * 0.5)
                avgCenterX += node.position.x
            }
            guard minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite else { continue }
            avgCenterX /= CGFloat(max(1, spanIds.count))

            // Determine brace side: left branches place `{` on their outer left edge; right/neutral branches place `}` on outer right edge
            let side: Int = (parent.branchSide < 0 || (!descendants.isEmpty && avgCenterX < parent.position.x - 10)) ? -1 : 1
            // Leave generous 26pt clearance so curly braces sit cleanly outside any enclosing Boundary (padX = 18pt)!
            let braceGap: CGFloat = 26.0
            let braceDepth: CGFloat = 18.0
            let midY = (minY + maxY) * 0.5
            let spanMinY = min(minY + 4, midY - 12)
            let spanMaxY = max(maxY - 4, midY + 12)

            let braceX: CGFloat = side > 0 ? (maxX + braceGap) : (minX - braceGap)
            let tipX: CGFloat = braceX + CGFloat(side) * braceDepth
            let titleLen = max(4, summary.title.trimmingCharacters(in: .whitespacesAndNewlines).count)
            let pillW = min(190.0, max(88.0, CGFloat(titleLen) * 10.5 + 26.0))
            let pillH: CGFloat = 32.0
            let pillCenter = CGPoint(
                x: tipX + CGFloat(side) * (pillW * 0.5 + 10.0),
                y: midY
            )

            results.append(
                ResolvedXmindSummary(
                    summary: summary,
                    braceStart: CGPoint(x: braceX, y: spanMinY),
                    braceEnd: CGPoint(x: braceX, y: spanMaxY),
                    braceTip: CGPoint(x: tipX, y: midY),
                    side: side,
                    pillCenter: pillCenter,
                    pillSize: CGSize(width: pillW, height: pillH)
                )
            )
        }
        return results
    }

    /// Builds a crisp SVG/CoreGraphics curly brace path (`}` or `{`) connecting `start`, `tip`, and `end`.
    public static func summaryBracePath(start: CGPoint, tip: CGPoint, end: CGPoint) -> CGPath {
        let path = CGMutablePath()
        let midX = (start.x + tip.x) * 0.5
        let halfH = max(8.0, (end.y - start.y) * 0.5)
        let r = min(14.0, halfH * 0.35)

        path.move(to: start)
        // Upper curl from start -> midX -> tip
        path.addCurve(
            to: CGPoint(x: midX, y: start.y + r),
            control1: CGPoint(x: midX, y: start.y),
            control2: CGPoint(x: midX, y: start.y + r * 0.25)
        )
        path.addLine(to: CGPoint(x: midX, y: tip.y - r))
        path.addCurve(
            to: tip,
            control1: CGPoint(x: midX, y: tip.y - r * 0.25),
            control2: CGPoint(x: midX, y: tip.y)
        )
        // Lower curl from tip -> midX -> end
        path.addCurve(
            to: CGPoint(x: midX, y: tip.y + r),
            control1: CGPoint(x: midX, y: tip.y),
            control2: CGPoint(x: midX, y: tip.y + r * 0.25)
        )
        path.addLine(to: CGPoint(x: midX, y: end.y - r))
        path.addCurve(
            to: end,
            control1: CGPoint(x: midX, y: end.y - r * 0.25),
            control2: CGPoint(x: midX, y: end.y)
        )
        return path
    }

    /// Resolves world-space curved callout arrows for all active Relationships visible in `graph`.
    public static func resolveRelationships(
        _ relationships: [XmindRelationship],
        in graph: KnowledgeGraph,
        fallbackCardSize: CGSize
    ) -> [ResolvedXmindRelationship] {
        guard !relationships.isEmpty, !graph.nodes.isEmpty else { return [] }
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        var results: [ResolvedXmindRelationship] = []

        for rel in relationships {
            guard let src = nodeById[rel.sourceNodeId],
                  let dst = nodeById[rel.targetNodeId],
                  src.id != dst.id else { continue }

            let srcSize = src.resolvedSize(fallback: fallbackCardSize)
            let dstSize = dst.resolvedSize(fallback: fallbackCardSize)

            // Compute smooth boundary exit & entry points along the ray toward the curved control handle
            let mid = CGPoint(x: (src.position.x + dst.position.x) * 0.5, y: (src.position.y + dst.position.y) * 0.5)
            let dx = dst.position.x - src.position.x
            let dy = dst.position.y - src.position.y
            let dist = max(1.0, hypot(dx, dy))
            let autoArc = min(90.0, max(40.0, dist * 0.22))
            let bendX = abs(rel.bendOffsetX) > 0.1 || abs(rel.bendOffsetY) > 0.1 ? CGFloat(rel.bendOffsetX) : (-dy / dist) * autoArc * 0.45
            let bendY = abs(rel.bendOffsetX) > 0.1 || abs(rel.bendOffsetY) > 0.1 ? CGFloat(rel.bendOffsetY) : -autoArc
            let control = CGPoint(x: mid.x + bendX, y: mid.y + bendY)

            let startPt = rectEdgeIntersection(center: src.position, size: srcSize, toward: control)
            let endPt = rectEdgeIntersection(center: dst.position, size: dstSize, toward: control)
            // Quadratic Bézier midpoint at t = 0.5
            let labelPt = CGPoint(
                x: 0.25 * startPt.x + 0.5 * control.x + 0.25 * endPt.x,
                y: 0.25 * startPt.y + 0.5 * control.y + 0.25 * endPt.y
            )
            results.append(
                ResolvedXmindRelationship(
                    relationship: rel,
                    startPoint: startPt,
                    endPoint: endPt,
                    controlPoint: control,
                    labelAnchor: labelPt
                )
            )
        }
        return results
    }

    private static func rectEdgeIntersection(center: CGPoint, size: CGSize, toward target: CGPoint) -> CGPoint {
        let dx = target.x - center.x
        let dy = target.y - center.y
        let halfW = max(8.0, size.width * 0.5 + 3.0)
        let halfH = max(8.0, size.height * 0.5 + 3.0)
        if abs(dx) < 0.01 && abs(dy) < 0.01 {
            return CGPoint(x: center.x + halfW, y: center.y)
        }
        let scaleX = abs(dx) > 0.001 ? halfW / abs(dx) : CGFloat.greatestFiniteMagnitude
        let scaleY = abs(dy) > 0.001 ? halfH / abs(dy) : CGFloat.greatestFiniteMagnitude
        let t = min(scaleX, scaleY)
        return CGPoint(x: center.x + dx * t, y: center.y + dy * t)
    }
}
