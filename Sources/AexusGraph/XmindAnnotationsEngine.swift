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
        hasMarker: Bool = false,
        hasSticker: Bool = false,
        hasHyperlink: Bool = false,
        hasCoverImage: Bool = false,
        numberingPrefix: String? = nil,
        labels: [String] = [],
        equation: String? = nil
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

        let fontSize: CGFloat = isCentralHero ? 17.0 : (isSubtopic ? 14.5 : 15.0)
        let fontWeight: CGFloat = isCentralHero ? 0.4 : (isSubtopic ? 0.0 : 0.23) // bold / medium / semibold
        let horizontalPad: CGFloat = {
            var pad: CGFloat = isCentralHero ? 48.0 : (isSubtopic ? 32.0 : 38.0)
            if hasMarker { pad += 22.0 }
            if hasSticker { pad += 30.0 }
            if node.isLocked || hasNoteBadge { pad += 22.0 }
            if effectiveShape == .diamond { pad += 38.0 }
            else if effectiveShape == .hexagon { pad += 26.0 }
            else if effectiveShape == .capsule { pad += 12.0 }
            return pad
        }()

        let minW: CGFloat = hasCoverImage ? 188.0 : (isCentralHero ? 148.0 : (isSubtopic ? 98.0 : 112.0))
        let maxW: CGFloat = isCentralHero ? 320.0 : (isSubtopic ? 286.0 : 296.0)

        let displayTitleWithNumber: String = {
            if let num = numberingPrefix, !num.isEmpty {
                return "\(num) \(node.displayTitle)"
            }
            return node.displayTitle
        }()
        let singleLineTextW = measureTextWidth(displayTitleWithNumber, fontSize: fontSize, weight: fontWeight)
        let trimmedEquation = equation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prettyEq = trimmedEquation.isEmpty ? "" : XmindLaTeXFormatter.prettyMath(trimmedEquation)
        let eqW: CGFloat = prettyEq.isEmpty ? 0 : (measureTextWidth(prettyEq, fontSize: 12.0, weight: 0.1) + 24.0)
        let labelsW: CGFloat = labels.isEmpty ? 0 : min(maxW, labels.prefix(3).reduce(0) { $0 + measureTextWidth($1, fontSize: 10.5, weight: 0.2) + 20.0 } + CGFloat(max(0, min(3, labels.count) - 1)) * 4.0)
        let linkW: CGFloat = hasHyperlink ? 118.0 : 0.0

        let naturalW = ceil(max(singleLineTextW, max(eqW, max(labelsW, linkW))) + horizontalPad)

        let finalW = max(minW, min(maxW, naturalW))
        let maxTextW = max(48.0, finalW - horizontalPad)
        let needsTwoLines = singleLineTextW > maxTextW + 2.0

        let baseH: CGFloat
        if isCentralHero {
            baseH = needsTwoLines ? 72.0 : 54.0
        } else if isSubtopic && effectiveShape == .underline {
            baseH = needsTwoLines ? 54.0 : 38.0
        } else {
            baseH = needsTwoLines ? 60.0 : 44.0
        }

        var extraH: CGFloat = 0
        if hasCoverImage { extraH += 74.0 }
        if hasSticker && baseH < 44.0 { extraH += 6.0 }
        if !prettyEq.isEmpty { extraH += 22.0 }
        if !labels.isEmpty { extraH += 20.0 }
        if hasHyperlink { extraH += 19.0 }
        let finalH: CGFloat = (effectiveShape == .diamond ? (baseH + 14.0) : baseH) + extraH
        return CGSize(width: round(finalW), height: round(finalH))
    }

    /// Computes exact per-node size dictionary for all nodes in a graph.
    public static func measureAll(
        in graph: KnowledgeGraph,
        nodeStyle: XmindNodeVisualStyle,
        isMiniMode: Bool,
        shapesByNodeId: [UUID: XmindTopicShape] = [:],
        markersByNodeId: [UUID: XmindTopicMarker] = [:],
        stickersByNodeId: [UUID: XmindSticker] = [:],
        hyperlinksByNodeId: [UUID: String] = [:],
        imagePathsByNodeId: [UUID: String] = [:],
        numbersByNodeId: [UUID: String] = [:],
        labelsByNodeId: [UUID: [String]] = [:],
        equationsByNodeId: [UUID: String] = [:]
    ) -> [UUID: CGSize] {
        var sizes: [UUID: CGSize] = [:]
        sizes.reserveCapacity(graph.nodes.count)
        for node in graph.nodes {
            sizes[node.id] = measureSize(
                for: node,
                nodeStyle: nodeStyle,
                isMiniMode: isMiniMode,
                shape: shapesByNodeId[node.id],
                hasMarker: markersByNodeId[node.id] != nil,
                hasSticker: stickersByNodeId[node.id] != nil,
                hasHyperlink: hyperlinksByNodeId[node.id] != nil,
                hasCoverImage: imagePathsByNodeId[node.id] != nil,
                numberingPrefix: numbersByNodeId[node.id],
                labels: labelsByNodeId[node.id] ?? [],
                equation: equationsByNodeId[node.id]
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
        // Include a small safety cushion so SwiftUI's PingFang SC / SF Pro layout never truncates trailing CJK glyphs.
        return ceil(size.width * 1.05 + 4.0)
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

    /// Resolves world-space speech-bubble callouts with automatic collision-avoidance (Above -> Below -> Outer Side)
    /// so a callout NEVER covers a neighboring sibling topic!
    public static func resolveCallouts(
        _ callouts: [XmindCallout],
        in graph: KnowledgeGraph,
        fallbackCardSize: CGSize
    ) -> [ResolvedXmindCallout] {
        guard !callouts.isEmpty, !graph.nodes.isEmpty else { return [] }
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        let allNodeRects: [(id: UUID, rect: CGRect)] = graph.nodes.map { n in
            let sz = n.resolvedSize(fallback: fallbackCardSize)
            return (
                n.id,
                CGRect(x: n.position.x - sz.width * 0.5, y: n.position.y - sz.height * 0.5, width: sz.width, height: sz.height)
            )
        }
        var results: [ResolvedXmindCallout] = []

        for callout in callouts {
            guard let node = nodeById[callout.nodeId] else { continue }
            let nodeSize = node.resolvedSize(fallback: fallbackCardSize)
            let trimmed = callout.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = trimmed.isEmpty ? "Callout" : trimmed
            let estW: CGFloat = {
                var w: CGFloat = 24.0
                for scalar in display.unicodeScalars {
                    w += scalar.value >= 0x2E80 ? 11.5 : 6.6
                }
                return min(210.0, max(78.0, ceil(w)))
            }()
            let bubbleH: CGFloat = 28.0
            let sideSign: CGFloat = node.branchSide < 0 ? -1.0 : 1.0
            let tailGap: CGFloat = 13.0

            // Candidate placements: 1. Above, 2. Below, 3. Outer side, 4. Shifted Above
            let candidates: [(anchor: CGPoint, rect: CGRect)] = [
                // Above
                (
                    CGPoint(x: node.position.x + sideSign * min(nodeSize.width * 0.20, 18.0), y: node.position.y - nodeSize.height * 0.5 - 2.0),
                    CGRect(
                        x: node.position.x + sideSign * min(nodeSize.width * 0.20, 18.0) - estW * 0.5,
                        y: node.position.y - nodeSize.height * 0.5 - 2.0 - tailGap - bubbleH,
                        width: estW,
                        height: bubbleH
                    )
                ),
                // Below
                (
                    CGPoint(x: node.position.x + sideSign * min(nodeSize.width * 0.20, 18.0), y: node.position.y + nodeSize.height * 0.5 + 2.0),
                    CGRect(
                        x: node.position.x + sideSign * min(nodeSize.width * 0.20, 18.0) - estW * 0.5,
                        y: node.position.y + nodeSize.height * 0.5 + 2.0 + tailGap,
                        width: estW,
                        height: bubbleH
                    )
                ),
                // Outer side
                (
                    CGPoint(x: node.position.x + sideSign * (nodeSize.width * 0.5 + 2.0), y: node.position.y),
                    CGRect(
                        x: sideSign > 0
                            ? (node.position.x + nodeSize.width * 0.5 + 2.0 + tailGap)
                            : (node.position.x - nodeSize.width * 0.5 - 2.0 - tailGap - estW),
                        y: node.position.y - bubbleH * 0.5,
                        width: estW,
                        height: bubbleH
                    )
                )
            ]

            func overlapArea(_ r: CGRect) -> CGFloat {
                let padded = r.insetBy(dx: -4, dy: -4)
                var total: CGFloat = 0
                for other in allNodeRects where other.id != node.id {
                    let inter = padded.intersection(other.rect)
                    if !inter.isNull && !inter.isEmpty {
                        total += inter.width * inter.height
                    }
                }
                return total
            }

            let chosen = candidates.min { overlapArea($0.rect) < overlapArea($1.rect) } ?? candidates[0]
            results.append(
                ResolvedXmindCallout(
                    callout: callout,
                    anchorPoint: chosen.anchor,
                    bubbleRect: chosen.rect
                )
            )
        }
        return results
    }

    /// Builds a crisp Xmind speech-bubble `CGPath` whose pointed tail automatically emerges from whichever edge faces `anchorPoint`
    /// (bottom edge when bubble is above, top edge when bubble is below, or left/right edge when bubble sits beside).
    public static func calloutBubblePath(bubbleRect r: CGRect, anchorPoint anchor: CGPoint) -> CGPath {
        let cr = min(10.0, min(r.width, r.height) * 0.42)
        let tailHalf: CGFloat = 5.5
        let p = CGMutablePath()

        let tailOnBottom = anchor.y >= r.maxY - 1.0
        let tailOnTop = !tailOnBottom && anchor.y <= r.minY + 1.0
        let tailOnLeft = !tailOnBottom && !tailOnTop && anchor.x <= r.minX + 1.0
        let tailOnRight = !tailOnBottom && !tailOnTop && !tailOnLeft

        let topTailX = max(r.minX + cr + 10.0, min(r.maxX - cr - 10.0, anchor.x))
        let botTailX = max(r.minX + cr + 10.0, min(r.maxX - cr - 10.0, anchor.x))
        let sideTailY = max(r.minY + cr + 6.0, min(r.maxY - cr - 6.0, anchor.y))

        // Top edge (left -> right)
        p.move(to: CGPoint(x: r.minX + cr, y: r.minY))
        if tailOnTop {
            p.addLine(to: CGPoint(x: topTailX - tailHalf, y: r.minY))
            p.addQuadCurve(to: anchor, control: CGPoint(x: topTailX - 2.0, y: (r.minY + anchor.y) * 0.55))
            p.addQuadCurve(to: CGPoint(x: topTailX + tailHalf, y: r.minY), control: CGPoint(x: topTailX + 3.0, y: (r.minY + anchor.y) * 0.52))
        }
        p.addLine(to: CGPoint(x: r.maxX - cr, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + cr), control: CGPoint(x: r.maxX, y: r.minY))

        // Right edge (top -> bottom)
        if tailOnRight {
            p.addLine(to: CGPoint(x: r.maxX, y: sideTailY - tailHalf))
            p.addQuadCurve(to: anchor, control: CGPoint(x: (r.maxX + anchor.x) * 0.55, y: sideTailY - 2.0))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: sideTailY + tailHalf), control: CGPoint(x: (r.maxX + anchor.x) * 0.52, y: sideTailY + 3.0))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - cr))
        p.addQuadCurve(to: CGPoint(x: r.maxX - cr, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))

        // Bottom edge (right -> left)
        if tailOnBottom {
            p.addLine(to: CGPoint(x: botTailX + tailHalf, y: r.maxY))
            p.addQuadCurve(to: anchor, control: CGPoint(x: botTailX + 2.0, y: (r.maxY + anchor.y) * 0.55))
            p.addQuadCurve(to: CGPoint(x: botTailX - tailHalf, y: r.maxY), control: CGPoint(x: botTailX - 3.0, y: (r.maxY + anchor.y) * 0.52))
        }
        p.addLine(to: CGPoint(x: r.minX + cr, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - cr), control: CGPoint(x: r.minX, y: r.maxY))

        // Left edge (bottom -> top)
        if tailOnLeft {
            p.addLine(to: CGPoint(x: r.minX, y: sideTailY + tailHalf))
            p.addQuadCurve(to: anchor, control: CGPoint(x: (r.minX + anchor.x) * 0.55, y: sideTailY + 2.0))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: sideTailY - tailHalf), control: CGPoint(x: (r.minX + anchor.x) * 0.52, y: sideTailY - 3.0))
        }
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + cr))
        p.addQuadCurve(to: CGPoint(x: r.minX + cr, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// World-space computed geometry for an Xmind Pro Callout speech bubble anchored to a topic.
public struct ResolvedXmindCallout: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let callout: XmindCallout
    public let anchorPoint: CGPoint
    public let bubbleRect: CGRect

    public init(callout: XmindCallout, anchorPoint: CGPoint, bubbleRect: CGRect) {
        self.id = callout.id
        self.callout = callout
        self.anchorPoint = anchorPoint
        self.bubbleRect = bubbleRect
    }
}

// MARK: - Xmind Pro Smart Hierarchical Numbering Engine (1.1.2 / I.A.1 / 1.a.i)

/// Computes deterministic hierarchical topic numbers across the entire mind map respecting custom sibling order.
public typealias XmindTopicNumbering = XmindNumberingEngine

public enum XmindNumberingEngine {
    public static func computeNumbers(
        in graph: KnowledgeGraph,
        style: XmindNumberingStyle,
        customOrder: [UUID: Int] = [:]
    ) -> [UUID: String] {
        guard style != .none, !graph.nodes.isEmpty else { return [:] }
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })

        var outMap: [UUID: [UUID]] = [:]
        var inCount: [UUID: Int] = [:]
        var connected = Set<UUID>()
        for edge in graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inCount[edge.targetId, default: 0] += 1
            connected.insert(edge.sourceId)
            connected.insert(edge.targetId)
        }
        for key in outMap.keys {
            outMap[key]?.sort { lhs, rhs in
                if let lOrd = customOrder[lhs], let rOrd = customOrder[rhs], lOrd != rOrd {
                    return lOrd < rOrd
                }
                return (nodeById[lhs]?.displayTitle ?? "").localizedCaseInsensitiveCompare(nodeById[rhs]?.displayTitle ?? "") == .orderedAscending
            }
        }

        var roots = graph.nodes
            .filter { connected.contains($0.id) && inCount[$0.id, default: 0] == 0 }
            .sorted { lhs, rhs in
                if lhs.outDegree != rhs.outDegree { return lhs.outDegree > rhs.outDegree }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
            .map(\.id)
        if roots.isEmpty, let first = graph.nodes.first(where: { connected.contains($0.id) }) {
            roots = [first.id]
        }

        var result: [UUID: String] = [:]
        var visited = Set<UUID>()

        func walk(_ id: UUID, path: [Int]) {
            guard visited.insert(id).inserted else { return }
            if !path.isEmpty {
                result[id] = format(path: path, style: style)
            }
            let kids = (outMap[id] ?? []).filter { !visited.contains($0) && nodeById[$0] != nil }
            for (idx, childId) in kids.enumerated() {
                walk(childId, path: path + [idx + 1])
            }
        }

        for r in roots {
            walk(r, path: [])
        }
        return result
    }

    public static func format(path: [Int], style: XmindNumberingStyle) -> String {
        guard !path.isEmpty else { return "" }
        switch style {
        case .none:
            return ""
        case .decimal:
            return path.map(String.init).joined(separator: ".") + (path.count == 1 ? "." : "")
        case .roman:
            let depth = path.count
            let last = path[depth - 1]
            switch depth {
            case 1: return "\(toRoman(last))."
            case 2: return "\(toAlpha(last, uppercase: true))."
            case 3: return "\(last)."
            default: return "\(toAlpha(last, uppercase: false)))"
            }
        case .legal:
            let depth = path.count
            let last = path[depth - 1]
            switch depth {
            case 1: return "\(last)."
            case 2: return "\(toAlpha(last, uppercase: false))."
            case 3: return "\(toRoman(last).lowercased())."
            default: return "(\(last))"
            }
        }
    }

    private static func toRoman(_ n: Int) -> String {
        let numerals: [(Int, String)] = [
            (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
            (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")
        ]
        var remaining = max(1, min(399, n))
        var out = ""
        for (value, symbol) in numerals {
            while remaining >= value {
                out += symbol
                remaining -= value
            }
        }
        return out
    }

    private static func toAlpha(_ n: Int, uppercase: Bool) -> String {
        let idx = max(0, (n - 1) % 26)
        let base: UInt32 = uppercase ? 65 : 97
        if let scalar = UnicodeScalar(base + UInt32(idx)) {
            return String(scalar)
        }
        return "\(n)"
    }
}

// MARK: - Xmind Pro Topic LaTeX Math Formatter (Zero-Dependency Editorial Typography)

/// Converts common LaTeX expressions (`\alpha`, `\sum_{i=1}^n`, `\frac{a}{b}`, `x^2`, `\sqrt{x}`)
/// into crisp publication Unicode typography for live topics, Pitch slides, and PNG/PDF/SVG exports.
public enum XmindLaTeXFormatter {
    private static let symbolMap: [(String, String)] = [
        ("\\Rightarrow", "⇒"), ("\\Leftarrow", "⇐"), ("\\Leftrightarrow", "⇔"),
        ("\\rightarrow", "→"), ("\\leftarrow", "←"), ("\\to", "→"),
        ("\\infty", "∞"), ("\\approx", "≈"), ("\\neq", "≠"), ("\\ne", "≠"),
        ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"),
        ("\\pm", "±"), ("\\mp", "∓"), ("\\times", "×"), ("\\div", "÷"), ("\\cdot", "·"),
        ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"), ("\\partial", "∂"), ("\\nabla", "∇"),
        ("\\forall", "∀"), ("\\exists", "∃"), ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"),
        ("\\cup", "∪"), ("\\cap", "∩"), ("\\emptyset", "∅"), ("\\angle", "∠"), ("\\degree", "°"),
        ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
        ("\\epsilon", "ε"), ("\\zeta", "ζ"), ("\\eta", "η"), ("\\theta", "θ"),
        ("\\lambda", "λ"), ("\\mu", "μ"), ("\\nu", "ν"), ("\\xi", "ξ"),
        ("\\pi", "π"), ("\\rho", "ρ"), ("\\sigma", "σ"), ("\\tau", "τ"),
        ("\\phi", "φ"), ("\\chi", "χ"), ("\\psi", "ψ"), ("\\omega", "ω"),
        ("\\Gamma", "Γ"), ("\\Delta", "Δ"), ("\\Theta", "Θ"), ("\\Lambda", "Λ"),
        ("\\Pi", "Π"), ("\\Sigma", "Σ"), ("\\Phi", "Φ"), ("\\Psi", "Ψ"), ("\\Omega", "Ω")
    ]

    private static let superMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "y": "ʸ", "k": "ᵏ", "t": "ᵗ", "T": "ᵀ",
        "α": "ᵅ", "β": "ᵝ", "γ": "ᵞ"
    ]

    private static let subMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ"
    ]

    public static func prettyMath(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("$$") && s.hasSuffix("$$") && s.count >= 4 {
            s = String(s.dropFirst(2).dropLast(2))
        } else if s.hasPrefix("$") && s.hasSuffix("$") && s.count >= 2 {
            s = String(s.dropFirst(1).dropLast(1))
        }
        // Strip sizing delimiters (\left, \right, \big, \Big) cleanly before symbol mapping so `\le` never collides with `\left`!
        for delimiterCmd in ["\\left", "\\right", "\\bigl", "\\bigr", "\\Bigl", "\\Bigr", "\\big", "\\Big"] {
            s = replaceControlWord(delimiterCmd, with: "", in: s)
        }
        for wrapper in ["\\text", "\\mathrm", "\\mathbf", "\\mathit", "\\operatorname"] {
            s = replaceUnaryMacro(wrapper, in: s) { $0 }
        }
        s = replaceBinaryMacro("\\frac", in: s) { num, den in
            let simpleNum = !num.contains(where: { "+- (".contains($0) })
            let simpleDen = !den.contains(where: { "+- (".contains($0) })
            let nStr = simpleNum ? num : "(\(num))"
            let dStr = simpleDen ? den : "(\(den))"
            return "\(nStr)/\(dStr)"
        }
        s = replaceUnaryMacro("\\sqrt", in: s) { inner in "√(\(inner))" }
        for (latex, glyph) in symbolMap {
            s = replaceControlWord(latex, with: glyph, in: s)
        }
        s = convertScripts(in: s, trigger: "^", map: superMap)
        s = convertScripts(in: s, trigger: "_", map: subMap)
        s = s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Replaces a LaTeX control word (`\le`, `\alpha`, `\left`, etc.) ONLY on a true word boundary
    /// (next character is NOT an ASCII letter), eliminating prefix collisions like `\le` matching inside `\left`.
    private static func replaceControlWord(_ cmd: String, with replacement: String, in input: String) -> String {
        var out = ""
        var searchStart = input.startIndex
        while let range = input.range(of: cmd, range: searchStart..<input.endIndex) {
            let after = range.upperBound
            let isBoundary: Bool
            if after < input.endIndex {
                let ch = input[after]
                isBoundary = !(ch.isASCII && ch.isLetter)
            } else {
                isBoundary = true
            }
            if isBoundary {
                out.append(contentsOf: input[searchStart..<range.lowerBound])
                out.append(contentsOf: replacement)
                searchStart = after
            } else {
                out.append(contentsOf: input[searchStart..<after])
                searchStart = after
            }
        }
        out.append(contentsOf: input[searchStart..<input.endIndex])
        return out
    }

    private static func replaceUnaryMacro(_ macro: String, in input: String, transform: (String) -> String) -> String {
        var text = input
        while let range = text.range(of: macro + "{") {
            let start = range.upperBound
            if let end = matchingBrace(in: text, from: start) {
                let inner = String(text[start..<end])
                text.replaceSubrange(range.lowerBound...end, with: transform(inner))
            } else {
                break
            }
        }
        return text
    }

    private static func replaceBinaryMacro(_ macro: String, in input: String, transform: (String, String) -> String) -> String {
        var text = input
        while let range = text.range(of: macro + "{") {
            let start1 = range.upperBound
            guard let end1 = matchingBrace(in: text, from: start1) else { break }
            let after1 = text.index(after: end1)
            guard after1 < text.endIndex, text[after1] == "{" else { break }
            let start2 = text.index(after: after1)
            guard let end2 = matchingBrace(in: text, from: start2) else { break }
            let first = String(text[start1..<end1])
            let second = String(text[start2..<end2])
            text.replaceSubrange(range.lowerBound...end2, with: transform(first, second))
        }
        return text
    }

    private static func matchingBrace(in text: String, from start: String.Index) -> String.Index? {
        var depth = 1
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 { return idx }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func convertScripts(in input: String, trigger: Character, map: [Character: Character]) -> String {
        var out = ""
        var idx = input.startIndex
        while idx < input.endIndex {
            let ch = input[idx]
            if ch == trigger {
                let next = input.index(after: idx)
                if next < input.endIndex {
                    if input[next] == "{" {
                        let contentStart = input.index(after: next)
                        if let close = matchingBrace(in: input, from: contentStart) {
                            let content = String(input[contentStart..<close])
                            let mapped = content.map { map[$0] ?? $0 }
                            out.append(contentsOf: mapped)
                            idx = input.index(after: close)
                            continue
                        }
                    } else {
                        let single = input[next]
                        out.append(map[single] ?? single)
                        idx = input.index(after: next)
                        continue
                    }
                }
            }
            out.append(ch)
            idx = input.index(after: idx)
        }
        return out
    }
}

// MARK: - Xmind Pro Hand-Drawn Sketch Path Engine (Zero-Flicker Deterministic Organic Strokes)

/// Transforms geometric rectangles, curves, and polylines into authentic Xmind Pro hand-drawn organic ink strokes.
/// Uses deterministic hash jitter keyed by element seed so 120Hz redraws NEVER shimmer or flicker!
public enum XmindSketchEngine {
    private static func jitter(seed: Int, step: Int, amplitude: CGFloat) -> CGFloat {
        // SplitMix-inspired deterministic wave in [-amplitude, +amplitude]
        let x = Double(seed &* 73856093 ^ step &* 19349663)
        let s = sin(x * 0.000173 + Double(step) * 1.6180339) * cos(x * 0.000091 - Double(step) * 0.73)
        return CGFloat(s) * amplitude
    }

    /// Generates an organic hand-sketched rounded rectangle path with subtle natural ink wobble.
    public static func sketchyRoundedRect(in rect: CGRect, cornerRadius: CGFloat, seed: Int, roughness: CGFloat = 1.6) -> CGPath {
        let cr = min(cornerRadius, min(rect.width, rect.height) * 0.45)
        let p = CGMutablePath()
        let topLeft = CGPoint(x: rect.minX + cr, y: rect.minY)
        let topRight = CGPoint(x: rect.maxX - cr, y: rect.minY)
        let rightTop = CGPoint(x: rect.maxX, y: rect.minY + cr)
        let rightBot = CGPoint(x: rect.maxX, y: rect.maxY - cr)
        let botRight = CGPoint(x: rect.maxX - cr, y: rect.maxY)
        let botLeft = CGPoint(x: rect.minX + cr, y: rect.maxY)
        let leftBot = CGPoint(x: rect.minX, y: rect.maxY - cr)
        let leftTop = CGPoint(x: rect.minX, y: rect.minY + cr)

        func wobble(_ pt: CGPoint, _ k: Int) -> CGPoint {
            CGPoint(
                x: pt.x + jitter(seed: seed, step: k * 2, amplitude: roughness * 0.65),
                y: pt.y + jitter(seed: seed, step: k * 2 + 1, amplitude: roughness * 0.65)
            )
        }

        func addSketchEdge(from a: CGPoint, to b: CGPoint, stepBase: Int) {
            let mid = CGPoint(
                x: (a.x + b.x) * 0.5 + jitter(seed: seed, step: stepBase, amplitude: roughness),
                y: (a.y + b.y) * 0.5 + jitter(seed: seed, step: stepBase + 1, amplitude: roughness)
            )
            p.addQuadCurve(to: b, control: mid)
        }

        p.move(to: wobble(topLeft, 1))
        addSketchEdge(from: wobble(topLeft, 1), to: wobble(topRight, 2), stepBase: 10)
        p.addQuadCurve(to: wobble(rightTop, 3), control: CGPoint(x: rect.maxX + jitter(seed: seed, step: 20, amplitude: roughness * 0.5), y: rect.minY))
        addSketchEdge(from: wobble(rightTop, 3), to: wobble(rightBot, 4), stepBase: 30)
        p.addQuadCurve(to: wobble(botRight, 5), control: CGPoint(x: rect.maxX, y: rect.maxY + jitter(seed: seed, step: 40, amplitude: roughness * 0.5)))
        addSketchEdge(from: wobble(botRight, 5), to: wobble(botLeft, 6), stepBase: 50)
        p.addQuadCurve(to: wobble(leftBot, 7), control: CGPoint(x: rect.minX + jitter(seed: seed, step: 60, amplitude: roughness * 0.5), y: rect.maxY))
        addSketchEdge(from: wobble(leftBot, 7), to: wobble(leftTop, 8), stepBase: 70)
        p.addQuadCurve(to: wobble(topLeft, 1), control: CGPoint(x: rect.minX, y: rect.minY + jitter(seed: seed, step: 80, amplitude: roughness * 0.5)))
        p.closeSubpath()
        return p
    }

    /// Generates an organic hand-sketched curve between `start` and `end` (perfect for Sketch Mode branches & underlines).
    public static func sketchyBranchPath(
        from start: CGPoint,
        to end: CGPoint,
        sourceSide: DiagramPortSide,
        targetSide: DiagramPortSide,
        seed: Int,
        roughness: CGFloat = 1.9
    ) -> CGPath {
        let dx = abs(end.x - start.x)
        let dy = abs(end.y - start.y)
        let handleH = min(130.0, max(24.0, dx * 0.46))
        let handleV = min(110.0, max(24.0, dy * 0.46))

        func offset(for side: DiagramPortSide) -> CGSize {
            switch side {
            case .right: return CGSize(width: handleH, height: 0)
            case .left: return CGSize(width: -handleH, height: 0)
            case .bottom: return CGSize(width: 0, height: handleV)
            case .top: return CGSize(width: 0, height: -handleV)
            }
        }

        let o1 = offset(for: sourceSide)
        let o2 = offset(for: targetSide)
        let c1 = CGPoint(
            x: start.x + o1.width + jitter(seed: seed, step: 3, amplitude: roughness * 1.4),
            y: start.y + o1.height + jitter(seed: seed, step: 4, amplitude: roughness * 1.8)
        )
        let c2 = CGPoint(
            x: end.x + o2.width + jitter(seed: seed, step: 5, amplitude: roughness * 1.4),
            y: end.y + o2.height + jitter(seed: seed, step: 6, amplitude: roughness * 1.8)
        )
        let p = CGMutablePath()
        p.move(to: start)
        p.addCurve(to: end, control1: c1, control2: c2)
        return p
    }
}
