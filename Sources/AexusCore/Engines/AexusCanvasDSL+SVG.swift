import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    private static let diagramPalette: [(fill: String, stroke: String, font: String)] = [
        ("#EFF6FF", "#2563EB", "#1E3A8A"),
        ("#ECFDF5", "#059669", "#064E3B"),
        ("#F5F3FF", "#7C3AED", "#4C1D95"),
        ("#FFF7ED", "#EA580C", "#7C2D12"),
        ("#F0FDFA", "#0D9488", "#134E4A"),
        ("#FDF2F8", "#DB2777", "#831843")
    ]

    private static let mindMapBranchPalette: [String] = [
        "#2563EB", "#059669", "#EA580C", "#7C3AED", "#DB2777", "#0D9488"
    ]

    // MARK: - 8. Pure-Swift SVG Renderer

    public static func renderSVG(_ doc: CanvasDSLDocument, isDark: Bool = false) -> String {
        if doc.kind == .mindmap {
            return renderMindMapSVG(doc, isDark: isDark)
        } else {
            return renderDiagramSVG(doc, isDark: isDark)
        }
    }

    private static func renderDiagramSVG(_ doc: CanvasDSLDocument, isDark: Bool) -> String {
        let laidOut = resolveDiagramLayout(doc)
        let firstPageId = laidOut.pages.first?.id ?? "page-1"
        let flatNodes = resolvedDiagramNodes(laidOut).filter { ($0.pageId ?? firstPageId) == firstPageId }
        let pageGroups = laidOut.groups.filter { ($0.pageId ?? firstPageId) == firstPageId }
        let pageEdges = laidOut.edges.filter { ($0.pageId ?? firstPageId) == firstPageId }

        let groupAbs = computeAbsoluteGroupRects(groups: pageGroups, nodes: flatNodes)
        var nodeAbs: [String: CanvasDSLRect] = [:]
        for node in flatNodes {
            let rel = node.frame ?? CanvasDSLRect(x: 80, y: 80, width: 180, height: 64)
            if let pid = node.parentId, let parentAbs = groupAbs[pid] {
                nodeAbs[node.id] = CanvasDSLRect(
                    x: parentAbs.x + rel.x,
                    y: parentAbs.y + rel.y,
                    width: rel.width,
                    height: rel.height
                )
            } else {
                nodeAbs[node.id] = rel
            }
        }

        let allRects = Array(groupAbs.values) + Array(nodeAbs.values)
        let minX = (allRects.map(\.x).min() ?? 0) - 32
        let minY = (allRects.map(\.y).min() ?? 0) - 32
        let maxX = (allRects.map { $0.x + $0.width }.max() ?? 400) + 32
        let maxY = (allRects.map { $0.y + $0.height }.max() ?? 240) + 32
        let vw = max(240, Int(ceil(maxX - minX)))
        let vh = max(140, Int(ceil(maxY - minY)))

        let surfaceFill = isDark ? "#18181B" : "#FFFFFF"
        let defaultEdgeStroke = isDark ? "#94A3B8" : "#475569"
        let labelColor = isDark ? "#E2E8F0" : "#334155"

        var parts: [String] = [
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(vw)\" height=\"\(vh)\" viewBox=\"\(Int(floor(minX))) \(Int(floor(minY))) \(vw) \(vh)\">",
            "<defs><marker id=\"aexusArrow\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"\(defaultEdgeStroke)\"/></marker></defs>",
            "<rect x=\"\(Int(floor(minX)))\" y=\"\(Int(floor(minY)))\" width=\"\(vw)\" height=\"\(vh)\" fill=\"\(surfaceFill)\"/>"
        ]

        // Render groups back-to-front in topological parent order
        for group in topologicalOrderGroups(pageGroups) {
            guard let r = groupAbs[group.id] else { continue }
            let fill = isDark ? "#20222A" : (group.fillHex ?? "#F8FAFC")
            let stroke = group.strokeHex ?? (isDark ? "#475569" : "#94A3B8")
            let textFill = isDark ? "#E2E8F0" : "#1E293B"
            parts.append(
                "<rect x=\"\(Int(r.x))\" y=\"\(Int(r.y))\" width=\"\(Int(r.width))\" height=\"\(Int(r.height))\" rx=\"10\" fill=\"\(escapeAttr(fill))\" stroke=\"\(escapeAttr(stroke))\" stroke-width=\"1.5\" stroke-dasharray=\"6 3\"/>"
            )
            parts.append(
                "<text x=\"\(Int(r.x + 12))\" y=\"\(Int(r.y + 20))\" fill=\"\(escapeAttr(textFill))\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"12\" font-weight=\"600\">\(escapeHTMLText(group.label))</text>"
            )
        }

        // Render edges
        for edge in pageEdges {
            guard let s = nodeAbs[edge.sourceId] ?? groupAbs[edge.sourceId],
                  let t = nodeAbs[edge.targetId] ?? groupAbs[edge.targetId] else { continue }
            let (sx, sy, tx, ty) = anchorPoints(from: s, to: t, direction: laidOut.direction)
            let stroke = edge.colorHex ?? defaultEdgeStroke
            let dashAttr = edge.isDashed ? " stroke-dasharray=\"6 4\"" : ""
            let markerAttr = (edge.arrow == "none") ? "" : " marker-end=\"url(#aexusArrow)\""
            let mx = (sx + tx) * 0.5
            let my = (sy + ty) * 0.5
            let pathD: String
            if laidOut.direction == .TB || laidOut.direction == .BT {
                pathD = "M \(Int(sx)) \(Int(sy)) C \(Int(sx)) \(Int(my)), \(Int(tx)) \(Int(my)), \(Int(tx)) \(Int(ty))"
            } else {
                pathD = "M \(Int(sx)) \(Int(sy)) C \(Int(mx)) \(Int(sy)), \(Int(mx)) \(Int(ty)), \(Int(tx)) \(Int(ty))"
            }
            parts.append("<path d=\"\(pathD)\" fill=\"none\" stroke=\"\(escapeAttr(stroke))\" stroke-width=\"2\"\(dashAttr)\(markerAttr)/>")
            if !edge.label.isEmpty {
                parts.append(
                    "<text x=\"\(Int(mx))\" y=\"\(Int(my - 6))\" text-anchor=\"middle\" fill=\"\(escapeAttr(labelColor))\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"11\">\(escapeHTMLText(edge.label))</text>"
                )
            }
        }

        // Render nodes
        for (idx, node) in flatNodes.enumerated() {
            guard let r = nodeAbs[node.id] else { continue }
            let swatch = diagramPalette[idx % diagramPalette.count]
            let fill = isDark ? "#27272A" : (node.fillHex ?? swatch.fill)
            let stroke = node.strokeHex ?? swatch.stroke
            let fontColor = isDark ? "#F4F4F5" : (node.fontColorHex ?? swatch.font)

            let rx: Int
            switch node.shape?.lowercased() {
            case "capsule", "ellipse": rx = Int(min(r.height / 2, 32))
            case "rect", "rectangle": rx = 2
            default: rx = 10
            }

            if node.shape?.lowercased() == "diamond" {
                let cx = Int(r.x + r.width / 2)
                let cy = Int(r.y + r.height / 2)
                let pts = "\(cx),\(Int(r.y)) \(Int(r.x + r.width)),\(cy) \(cx),\(Int(r.y + r.height)) \(Int(r.x)),\(cy)"
                parts.append("<polygon points=\"\(pts)\" fill=\"\(escapeAttr(fill))\" stroke=\"\(escapeAttr(stroke))\" stroke-width=\"2\"/>")
            } else {
                parts.append(
                    "<rect x=\"\(Int(r.x))\" y=\"\(Int(r.y))\" width=\"\(Int(r.width))\" height=\"\(Int(r.height))\" rx=\"\(rx)\" fill=\"\(escapeAttr(fill))\" stroke=\"\(escapeAttr(stroke))\" stroke-width=\"2\"/>"
                )
            }
            let cx = Int((r.x + r.width / 2).rounded())
            let cy = Int((r.y + r.height / 2 + 4).rounded())
            parts.append(
                "<text x=\"\(cx)\" y=\"\(cy)\" text-anchor=\"middle\" fill=\"\(escapeAttr(fontColor))\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"13\" font-weight=\"600\">\(escapeHTMLText(String(node.title.prefix(34))))</text>"
            )
        }

        parts.append("</svg>")
        return parts.joined()
    }

    private static func renderMindMapSVG(_ doc: CanvasDSLDocument, isDark: Bool) -> String {
        let flat = flattenNodesPreservingOrder(doc.nodes)
        guard !flat.isEmpty else {
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"240\" height=\"120\"><rect width=\"240\" height=\"120\" fill=\"\(isDark ? "#18181B" : "#FFFFFF")\"/></svg>"
        }

        let frames = layoutMindMapNodes(doc: doc, flatNodes: flat)
        let allRects = Array(frames.values)
        let minX = (allRects.map(\.x).min() ?? 0) - 48
        let minY = (allRects.map(\.y).min() ?? 0) - 48
        let maxX = (allRects.map { $0.x + $0.width }.max() ?? 400) + 48
        let maxY = (allRects.map { $0.y + $0.height }.max() ?? 240) + 48
        let vw = max(280, Int(ceil(maxX - minX)))
        let vh = max(160, Int(ceil(maxY - minY)))

        let surfaceFill = isDark ? "#18181B" : "#FAF9F6"
        let rootFill = isDark ? "#334155" : "#1E293B"
        let rootText = "#FFFFFF"

        var parts: [String] = [
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(vw)\" height=\"\(vh)\" viewBox=\"\(Int(floor(minX))) \(Int(floor(minY))) \(vw) \(vh)\">",
            "<rect x=\"\(Int(floor(minX)))\" y=\"\(Int(floor(minY)))\" width=\"\(vw)\" height=\"\(vh)\" fill=\"\(surfaceFill)\"/>"
        ]

        // Boundaries behind branches
        for boundary in doc.boundaries {
            let memberRects = boundary.nodeIds.compactMap { frames[$0] }
            guard !memberRects.isEmpty else { continue }
            let bx = (memberRects.map(\.x).min() ?? 0) - 12
            let by = (memberRects.map(\.y).min() ?? 0) - 22
            let bw = ((memberRects.map { $0.x + $0.width }.max() ?? 0) + 12) - bx
            let bh = ((memberRects.map { $0.y + $0.height }.max() ?? 0) + 12) - by
            let dash = boundary.isDashed ? " stroke-dasharray=\"6 4\"" : ""
            parts.append(
                "<rect x=\"\(Int(bx))\" y=\"\(Int(by))\" width=\"\(Int(bw))\" height=\"\(Int(bh))\" rx=\"12\" fill=\"\(escapeAttr(boundary.colorHex))18\" stroke=\"\(escapeAttr(boundary.colorHex))\" stroke-width=\"1.5\"\(dash)/>"
            )
            parts.append(
                "<text x=\"\(Int(bx + 10))\" y=\"\(Int(by + 15))\" fill=\"\(escapeAttr(boundary.colorHex))\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"11\" font-weight=\"600\">\(escapeHTMLText(boundary.title))</text>"
            )
        }

        // Branch curves
        let rootId = flat.first(where: { $0.parentId == nil && !$0.isFloating })?.id ?? flat[0].id
        for (idx, node) in flat.enumerated() {
            guard let pid = node.parentId,
                  let pr = frames[pid],
                  let cr = frames[node.id] else { continue }
            let branchColor = node.colorHex ?? mindMapBranchPalette[idx % mindMapBranchPalette.count]
            let isLeft = cr.x + cr.width * 0.5 < pr.x + pr.width * 0.5
            let sx = isLeft ? pr.x : pr.x + pr.width
            let sy = pr.y + pr.height * 0.5
            let tx = isLeft ? cr.x + cr.width : cr.x
            let ty = cr.y + cr.height * 0.5
            let mx = (sx + tx) * 0.5
            parts.append(
                "<path d=\"M \(Int(sx)) \(Int(sy)) C \(Int(mx)) \(Int(sy)), \(Int(mx)) \(Int(ty)), \(Int(tx)) \(Int(ty))\" fill=\"none\" stroke=\"\(escapeAttr(branchColor))\" stroke-width=\"2.2\" stroke-linecap=\"round\"/>"
            )
        }

        // Cross relationships
        for rel in doc.edges {
            guard let sr = frames[rel.sourceId], let tr = frames[rel.targetId] else { continue }
            let sx = sr.x + sr.width * 0.5
            let sy = sr.y + sr.height * 0.5
            let tx = tr.x + tr.width * 0.5
            let ty = tr.y + tr.height * 0.5
            let cx = (sx + tx) * 0.5 + (rel.bendX ?? 0)
            let cy = (sy + ty) * 0.5 + (rel.bendY ?? -40)
            let stroke = rel.colorHex ?? "#F97316"
            parts.append(
                "<path d=\"M \(Int(sx)) \(Int(sy)) Q \(Int(cx)) \(Int(cy)), \(Int(tx)) \(Int(ty))\" fill=\"none\" stroke=\"\(escapeAttr(stroke))\" stroke-width=\"1.8\" stroke-dasharray=\"5 4\"/>"
            )
            if !rel.label.isEmpty {
                parts.append(
                    "<text x=\"\(Int(cx))\" y=\"\(Int(cy - 4))\" text-anchor=\"middle\" fill=\"\(escapeAttr(stroke))\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"11\">\(escapeHTMLText(rel.label))</text>"
                )
            }
        }

        // Topic nodes
        for (idx, node) in flat.enumerated() {
            guard let r = frames[node.id] else { continue }
            let isRoot = node.id == rootId
            let accent = node.colorHex ?? mindMapBranchPalette[idx % mindMapBranchPalette.count]
            let fill = isRoot ? rootFill : (isDark ? "#27272A" : "#FFFFFF")
            let stroke = isRoot ? rootFill : accent
            let textColor = isRoot ? rootText : (isDark ? "#F4F4F5" : "#0F172A")
            let rx = isRoot ? 12 : 8
            parts.append(
                "<rect x=\"\(Int(r.x))\" y=\"\(Int(r.y))\" width=\"\(Int(r.width))\" height=\"\(Int(r.height))\" rx=\"\(rx)\" fill=\"\(escapeAttr(fill))\" stroke=\"\(escapeAttr(stroke))\" stroke-width=\"2\"/>"
            )
            parts.append(
                "<text x=\"\(Int(r.x + r.width * 0.5))\" y=\"\(Int(r.y + r.height * 0.5 + 4))\" text-anchor=\"middle\" fill=\"\(escapeAttr(textColor))\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"\(isRoot ? 14 : 12)\" font-weight=\"\(isRoot ? 700 : 500)\">\(escapeHTMLText(String(node.title.prefix(32))))</text>"
            )
        }

        parts.append("</svg>")
        return parts.joined()
    }

    private static func computeAbsoluteGroupRects(
        groups: [CanvasDSLGroup],
        nodes: [CanvasDSLNode]
    ) -> [String: CanvasDSLRect] {
        var result: [String: CanvasDSLRect] = [:]
        for g in topologicalOrderGroups(groups) {
            let rel = g.frame ?? CanvasDSLRect(x: 40, y: 40, width: 320, height: 200)
            if let pid = g.parentGroupId, let parentAbs = result[pid] {
                result[g.id] = CanvasDSLRect(
                    x: parentAbs.x + rel.x,
                    y: parentAbs.y + rel.y,
                    width: rel.width,
                    height: rel.height
                )
            } else {
                result[g.id] = rel
            }
        }
        return result
    }

    private static func layoutMindMapNodes(doc: CanvasDSLDocument, flatNodes: [CanvasDSLNode]) -> [String: CanvasDSLRect] {
        var frames: [String: CanvasDSLRect] = [:]
        let childrenByParent = Dictionary(grouping: flatNodes.filter { $0.parentId != nil }, by: { $0.parentId! })
        let root = flatNodes.first(where: { $0.parentId == nil && !$0.isFloating }) ?? flatNodes[0]

        func nodeSize(_ node: CanvasDSLNode, isRoot: Bool) -> (w: Double, h: Double) {
            let w = max(isRoot ? 150.0 : 120.0, min(240.0, Double(node.title.count) * 8.5 + (isRoot ? 54.0 : 40.0)))
            let h = isRoot ? 52.0 : 38.0
            return (w, h)
        }

        // Reuse dimensions within this render without changing sibling addition order.
        var subtreeHeights: [String: Double] = [:]
        func subtreeHeight(_ nodeId: String) -> Double {
            if let cached = subtreeHeights[nodeId] { return cached }
            let kids = childrenByParent[nodeId] ?? []
            let height = kids.isEmpty
                ? 54.0
                : max(54.0, kids.reduce(0.0) { $0 + subtreeHeight($1.id) })
            subtreeHeights[nodeId] = height
            return height
        }

        let isVertical = doc.structure == .orgChart || doc.direction == .TB || doc.direction == .BT
        if isVertical {
            var subtreeWidths: [String: Double] = [:]
            func subtreeWidth(_ nodeId: String) -> Double {
                if let cached = subtreeWidths[nodeId] { return cached }
                let kids = childrenByParent[nodeId] ?? []
                let width = kids.isEmpty
                    ? 180.0
                    : max(180.0, kids.reduce(0.0) { $0 + subtreeWidth($1.id) })
                subtreeWidths[nodeId] = width
                return width
            }

            func placeVertical(_ node: CanvasDSLNode, centerX: Double, y: Double, isRoot: Bool) {
                let sz = nodeSize(node, isRoot: isRoot)
                frames[node.id] = CanvasDSLRect(x: centerX - sz.w * 0.5, y: y, width: sz.w, height: sz.h)
                let kids = childrenByParent[node.id] ?? []
                guard !kids.isEmpty else { return }
                let totalW = kids.reduce(0.0) { $0 + subtreeWidth($1.id) }
                var curX = centerX - totalW * 0.5
                for kid in kids {
                    let kw = subtreeWidth(kid.id)
                    placeVertical(kid, centerX: curX + kw * 0.5, y: y + sz.h + 56.0, isRoot: false)
                    curX += kw
                }
            }
            placeVertical(root, centerX: 0, y: 0, isRoot: true)
        } else {
            func placeHorizontal(_ node: CanvasDSLNode, x: Double, centerY: Double, dir: Double, isRoot: Bool) {
                let sz = nodeSize(node, isRoot: isRoot)
                let originX = isRoot ? (x - sz.w * 0.5) : (dir > 0 ? x : x - sz.w)
                frames[node.id] = CanvasDSLRect(x: originX, y: centerY - sz.h * 0.5, width: sz.w, height: sz.h)
                let kids = childrenByParent[node.id] ?? []
                guard !kids.isEmpty else { return }

                if isRoot && doc.structure == .mindMap && kids.count > 1 {
                    let rightKids = kids.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
                    let leftKids = kids.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)

                    let rTotalH = rightKids.reduce(0.0) { $0 + subtreeHeight($1.id) }
                    var curRY = centerY - rTotalH * 0.5
                    for kid in rightKids {
                        let kh = subtreeHeight(kid.id)
                        placeHorizontal(kid, x: originX + sz.w + 68.0, centerY: curRY + kh * 0.5, dir: 1.0, isRoot: false)
                        curRY += kh
                    }

                    let lTotalH = leftKids.reduce(0.0) { $0 + subtreeHeight($1.id) }
                    var curLY = centerY - lTotalH * 0.5
                    for kid in leftKids {
                        let kh = subtreeHeight(kid.id)
                        placeHorizontal(kid, x: originX - 68.0, centerY: curLY + kh * 0.5, dir: -1.0, isRoot: false)
                        curLY += kh
                    }
                } else {
                    let totalH = kids.reduce(0.0) { $0 + subtreeHeight($1.id) }
                    var curY = centerY - totalH * 0.5
                    let nextX = dir > 0 ? (originX + sz.w + 64.0) : (originX - 64.0)
                    for kid in kids {
                        let kh = subtreeHeight(kid.id)
                        placeHorizontal(kid, x: nextX, centerY: curY + kh * 0.5, dir: dir, isRoot: false)
                        curY += kh
                    }
                }
            }
            let dir: Double = (doc.direction == .RL) ? -1.0 : 1.0
            placeHorizontal(root, x: 0, centerY: 0, dir: dir, isRoot: true)
        }

        // Place floating topics
        let floatings = flatNodes.filter { $0.parentId == nil && $0.isFloating }
        for (idx, fl) in floatings.enumerated() {
            let sz = nodeSize(fl, isRoot: false)
            let fx = fl.frame?.x ?? 260.0
            let fy = fl.frame?.y ?? (-180.0 - Double(idx) * 70.0)
            frames[fl.id] = CanvasDSLRect(x: fx, y: fy, width: sz.w, height: sz.h)
            for (cIdx, child) in (childrenByParent[fl.id] ?? []).enumerated() {
                let csz = nodeSize(child, isRoot: false)
                frames[child.id] = CanvasDSLRect(x: fx + sz.w + 48.0, y: fy + Double(cIdx) * 48.0, width: csz.w, height: csz.h)
            }
        }

        return frames
    }

    private static func anchorPoints(
        from s: CanvasDSLRect,
        to t: CanvasDSLRect,
        direction: CanvasDSLDirection
    ) -> (Double, Double, Double, Double) {
        switch direction {
        case .LR:
            return (s.x + s.width, s.y + s.height * 0.5, t.x, t.y + t.height * 0.5)
        case .RL:
            return (s.x, s.y + s.height * 0.5, t.x + t.width, t.y + t.height * 0.5)
        case .TB:
            return (s.x + s.width * 0.5, s.y + s.height, t.x + t.width * 0.5, t.y)
        case .BT:
            return (s.x + s.width * 0.5, s.y, t.x + t.width * 0.5, t.y + t.height)
        }
    }

    private static func escapeAttr(_ raw: String) -> String {
        escapeXMLAttribute(raw)
    }
}
