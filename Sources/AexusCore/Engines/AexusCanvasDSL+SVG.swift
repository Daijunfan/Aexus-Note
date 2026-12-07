import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    private static let diagramPalette: [(fill: String, stroke: String, font: String)] = [
        ("#EFF6FF", "#2563EB", "#1E3A8A"), ("#ECFDF5", "#059669", "#064E3B"), ("#F5F3FF", "#7C3AED", "#4C1D95"),
        ("#FFF7ED", "#EA580C", "#7C2D12"), ("#F0FDFA", "#0D9488", "#134E4A"), ("#FDF2F8", "#DB2777", "#831843")
    ]
    private static let mindMapBranchPalette = ["#2563EB", "#059669", "#EA580C", "#7C3AED", "#DB2777", "#0D9488"]
    private static let svgFont = "-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif"

    // MARK: - 8. Pure-Swift SVG Renderer

    public static func renderSVG(_ doc: CanvasDSLDocument, isDark: Bool = false) -> String {
        doc.kind == .mindmap ? renderMindMapSVG(doc, isDark: isDark) : renderDiagramSVG(doc, isDark: isDark)
    }

    private static func svgViewBox(_ rects: [CanvasDSLRect], pad: Double, minW: Int, minH: Int) -> (minX: Int, minY: Int, vw: Int, vh: Int) {
        let minX = (rects.map(\.x).min() ?? 0) - pad
        let minY = (rects.map(\.y).min() ?? 0) - pad
        let maxX = (rects.map { $0.x + $0.width }.max() ?? 400) + pad
        let maxY = (rects.map { $0.y + $0.height }.max() ?? 240) + pad
        return (Int(floor(minX)), Int(floor(minY)), max(minW, Int(ceil(maxX - minX))), max(minH, Int(ceil(maxY - minY))))
    }

    private static func svgHeader(_ vb: (minX: Int, minY: Int, vw: Int, vh: Int), surface: String, defs: String = "") -> [String] {
        var out = ["<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(vb.vw)\" height=\"\(vb.vh)\" viewBox=\"\(vb.minX) \(vb.minY) \(vb.vw) \(vb.vh)\">"]
        if !defs.isEmpty { out.append(defs) }
        out.append("<rect x=\"\(vb.minX)\" y=\"\(vb.minY)\" width=\"\(vb.vw)\" height=\"\(vb.vh)\" fill=\"\(surface)\"/>")
        return out
    }

    private static func svgRect(_ r: CanvasDSLRect, rx: Int, fill: String, stroke: String, strokeWidth: String = "2", extra: String = "") -> String {
        "<rect x=\"\(Int(r.x))\" y=\"\(Int(r.y))\" width=\"\(Int(r.width))\" height=\"\(Int(r.height))\" rx=\"\(rx)\" fill=\"\(escapeXMLAttribute(fill))\" stroke=\"\(escapeXMLAttribute(stroke))\" stroke-width=\"\(strokeWidth)\"\(extra)/>"
    }

    private static func svgText(x: Int, y: Int, _ text: String, fill: String, size: Int, weight: Int? = nil, centered: Bool = false) -> String {
        let anchor = centered ? " text-anchor=\"middle\"" : ""
        let wAttr = weight.map { " font-weight=\"\($0)\"" } ?? ""
        return "<text x=\"\(x)\" y=\"\(y)\"\(anchor) fill=\"\(escapeXMLAttribute(fill))\" font-family=\"\(svgFont)\" font-size=\"\(size)\"\(wAttr)>\(escapeHTMLText(text))</text>"
    }

    private static func renderDiagramSVG(_ doc: CanvasDSLDocument, isDark: Bool) -> String {
        let laidOut = resolveDiagramLayout(doc)
        let firstPageId = laidOut.pages.first?.id ?? "page-1"
        let flatNodes = resolvedDiagramNodes(laidOut).filter { ($0.pageId ?? firstPageId) == firstPageId }
        let pageGroups = laidOut.groups.filter { ($0.pageId ?? firstPageId) == firstPageId }
        let pageEdges = laidOut.edges.filter { ($0.pageId ?? firstPageId) == firstPageId }
        var groupAbs: [String: CanvasDSLRect] = [:]
        for g in topologicalOrderGroups(pageGroups) {
            let rel = g.frame ?? CanvasDSLRect(x: 40, y: 40, width: 320, height: 200)
            groupAbs[g.id] = g.parentGroupId.flatMap { groupAbs[$0] }.map { CanvasDSLRect(x: $0.x + rel.x, y: $0.y + rel.y, width: rel.width, height: rel.height) } ?? rel
        }
        var nodeAbs: [String: CanvasDSLRect] = [:]
        for node in flatNodes {
            let rel = node.frame ?? CanvasDSLRect(x: 80, y: 80, width: 180, height: 64)
            nodeAbs[node.id] = node.parentId.flatMap { groupAbs[$0] }.map { CanvasDSLRect(x: $0.x + rel.x, y: $0.y + rel.y, width: rel.width, height: rel.height) } ?? rel
        }

        let vb = svgViewBox(Array(groupAbs.values) + Array(nodeAbs.values), pad: 32, minW: 240, minH: 140)
        let defaultEdgeStroke = isDark ? "#94A3B8" : "#475569", labelColor = isDark ? "#E2E8F0" : "#334155"
        let defs = "<defs><marker id=\"aexusArrow\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"\(defaultEdgeStroke)\"/></marker></defs>"
        var parts = svgHeader(vb, surface: isDark ? "#18181B" : "#FFFFFF", defs: defs)

        for group in topologicalOrderGroups(pageGroups) {
            guard let r = groupAbs[group.id] else { continue }
            parts.append(svgRect(r, rx: 10, fill: isDark ? "#20222A" : (group.fillHex ?? "#F8FAFC"), stroke: group.strokeHex ?? (isDark ? "#475569" : "#94A3B8"), strokeWidth: "1.5", extra: " stroke-dasharray=\"6 3\""))
            parts.append(svgText(x: Int(r.x + 12), y: Int(r.y + 20), group.label, fill: isDark ? "#E2E8F0" : "#1E293B", size: 12, weight: 600))
        }

        for edge in pageEdges {
            guard let s = nodeAbs[edge.sourceId] ?? groupAbs[edge.sourceId],
                  let t = nodeAbs[edge.targetId] ?? groupAbs[edge.targetId] else { continue }
            let (sx, sy, tx, ty) = anchorPoints(from: s, to: t, direction: laidOut.direction)
            let mx = (sx + tx) * 0.5, my = (sy + ty) * 0.5
            let pathD = (laidOut.direction == .TB || laidOut.direction == .BT)
                ? "M \(Int(sx)) \(Int(sy)) C \(Int(sx)) \(Int(my)), \(Int(tx)) \(Int(my)), \(Int(tx)) \(Int(ty))"
                : "M \(Int(sx)) \(Int(sy)) C \(Int(mx)) \(Int(sy)), \(Int(mx)) \(Int(ty)), \(Int(tx)) \(Int(ty))"
            let dashAttr = edge.isDashed ? " stroke-dasharray=\"6 4\"" : ""
            let markerAttr = edge.arrow == "none" ? "" : " marker-end=\"url(#aexusArrow)\""
            parts.append("<path d=\"\(pathD)\" fill=\"none\" stroke=\"\(escapeXMLAttribute(edge.colorHex ?? defaultEdgeStroke))\" stroke-width=\"2\"\(dashAttr)\(markerAttr)/>")
            if !edge.label.isEmpty {
                parts.append(svgText(x: Int(mx), y: Int(my - 6), edge.label, fill: labelColor, size: 11, centered: true))
            }
        }

        for (idx, node) in flatNodes.enumerated() {
            guard let r = nodeAbs[node.id] else { continue }
            let swatch = diagramPalette[idx % diagramPalette.count]
            let fill = isDark ? "#27272A" : (node.fillHex ?? swatch.fill), stroke = node.strokeHex ?? swatch.stroke
            let fontColor = isDark ? "#F4F4F5" : (node.fontColorHex ?? swatch.font), shape = node.shape?.lowercased()
            if shape == "diamond" {
                let cx = Int(r.x + r.width / 2), cy = Int(r.y + r.height / 2)
                let pts = "\(cx),\(Int(r.y)) \(Int(r.x + r.width)),\(cy) \(cx),\(Int(r.y + r.height)) \(Int(r.x)),\(cy)"
                parts.append("<polygon points=\"\(pts)\" fill=\"\(escapeXMLAttribute(fill))\" stroke=\"\(escapeXMLAttribute(stroke))\" stroke-width=\"2\"/>")
            } else {
                let rx = (shape == "capsule" || shape == "ellipse") ? Int(min(r.height / 2, 32)) : (shape == "rect" || shape == "rectangle" ? 2 : 10)
                parts.append(svgRect(r, rx: rx, fill: fill, stroke: stroke))
            }
            parts.append(svgText(x: Int((r.x + r.width / 2).rounded()), y: Int((r.y + r.height / 2 + 4).rounded()), String(node.title.prefix(34)), fill: fontColor, size: 13, weight: 600, centered: true))
        }

        return (parts + ["</svg>"]).joined()
    }

    private static func renderMindMapSVG(_ doc: CanvasDSLDocument, isDark: Bool) -> String {
        let flat = flattenNodesPreservingOrder(doc.nodes)
        guard !flat.isEmpty else {
            return "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"240\" height=\"120\"><rect width=\"240\" height=\"120\" fill=\"\(isDark ? "#18181B" : "#FFFFFF")\"/></svg>"
        }

        let frames = layoutMindMapNodes(doc: doc, flatNodes: flat)
        let vb = svgViewBox(Array(frames.values), pad: 48, minW: 280, minH: 160)
        let rootFill = isDark ? "#334155" : "#1E293B"
        var parts = svgHeader(vb, surface: isDark ? "#18181B" : "#FAF9F6")

        for boundary in doc.boundaries {
            let rects = boundary.nodeIds.compactMap { frames[$0] }
            guard !rects.isEmpty else { continue }
            let bx = (rects.map(\.x).min() ?? 0) - 12, by = (rects.map(\.y).min() ?? 0) - 22
            let br = CanvasDSLRect(x: bx, y: by, width: ((rects.map { $0.x + $0.width }.max() ?? 0) + 12) - bx, height: ((rects.map { $0.y + $0.height }.max() ?? 0) + 12) - by)
            parts.append(svgRect(br, rx: 12, fill: "\(boundary.colorHex)18", stroke: boundary.colorHex, strokeWidth: "1.5", extra: boundary.isDashed ? " stroke-dasharray=\"6 4\"" : ""))
            parts.append(svgText(x: Int(bx + 10), y: Int(by + 15), boundary.title, fill: boundary.colorHex, size: 11, weight: 600))
        }

        let rootId = flat.first(where: { $0.parentId == nil && !$0.isFloating })?.id ?? flat[0].id
        for (idx, node) in flat.enumerated() {
            guard let pid = node.parentId, let pr = frames[pid], let cr = frames[node.id] else { continue }
            let isLeft = cr.x + cr.width * 0.5 < pr.x + pr.width * 0.5
            let sx = isLeft ? pr.x : pr.x + pr.width, sy = pr.y + pr.height * 0.5
            let tx = isLeft ? cr.x + cr.width : cr.x, ty = cr.y + cr.height * 0.5
            let mx = (sx + tx) * 0.5
            let color = node.colorHex ?? mindMapBranchPalette[idx % mindMapBranchPalette.count]
            parts.append("<path d=\"M \(Int(sx)) \(Int(sy)) C \(Int(mx)) \(Int(sy)), \(Int(mx)) \(Int(ty)), \(Int(tx)) \(Int(ty))\" fill=\"none\" stroke=\"\(escapeXMLAttribute(color))\" stroke-width=\"2.2\" stroke-linecap=\"round\"/>")
        }

        for rel in doc.edges {
            guard let sr = frames[rel.sourceId], let tr = frames[rel.targetId] else { continue }
            let sx = sr.x + sr.width * 0.5, sy = sr.y + sr.height * 0.5
            let tx = tr.x + tr.width * 0.5, ty = tr.y + tr.height * 0.5
            let cx = (sx + tx) * 0.5 + (rel.bendX ?? 0), cy = (sy + ty) * 0.5 + (rel.bendY ?? -40)
            let stroke = rel.colorHex ?? "#F97316"
            parts.append("<path d=\"M \(Int(sx)) \(Int(sy)) Q \(Int(cx)) \(Int(cy)), \(Int(tx)) \(Int(ty))\" fill=\"none\" stroke=\"\(escapeXMLAttribute(stroke))\" stroke-width=\"1.8\" stroke-dasharray=\"5 4\"/>")
            if !rel.label.isEmpty {
                parts.append(svgText(x: Int(cx), y: Int(cy - 4), rel.label, fill: stroke, size: 11, centered: true))
            }
        }

        for (idx, node) in flat.enumerated() {
            guard let r = frames[node.id] else { continue }
            let isRoot = node.id == rootId
            let accent = node.colorHex ?? mindMapBranchPalette[idx % mindMapBranchPalette.count]
            parts.append(svgRect(r, rx: isRoot ? 12 : 8, fill: isRoot ? rootFill : (isDark ? "#27272A" : "#FFFFFF"), stroke: isRoot ? rootFill : accent))
            parts.append(svgText(x: Int(r.x + r.width * 0.5), y: Int(r.y + r.height * 0.5 + 4), String(node.title.prefix(32)), fill: isRoot ? "#FFFFFF" : (isDark ? "#F4F4F5" : "#0F172A"), size: isRoot ? 14 : 12, weight: isRoot ? 700 : 500, centered: true))
        }

        return (parts + ["</svg>"]).joined()
    }

    private static func layoutMindMapNodes(doc: CanvasDSLDocument, flatNodes: [CanvasDSLNode]) -> [String: CanvasDSLRect] {
        var frames: [String: CanvasDSLRect] = [:]
        let childrenByParent = Dictionary(grouping: flatNodes.filter { $0.parentId != nil }, by: { $0.parentId! })
        let root = flatNodes.first(where: { $0.parentId == nil && !$0.isFloating }) ?? flatNodes[0]

        func nodeSize(_ node: CanvasDSLNode, isRoot: Bool) -> (w: Double, h: Double) {
            (max(isRoot ? 150.0 : 120.0, min(240.0, Double(node.title.count) * 8.5 + (isRoot ? 54.0 : 40.0))), isRoot ? 52.0 : 38.0)
        }

        var spanCache: [String: Double] = [:]
        func subtreeSpan(_ nodeId: String, minSpan: Double) -> Double {
            if let cached = spanCache[nodeId] { return cached }
            let kids = childrenByParent[nodeId] ?? []
            let span = kids.isEmpty ? minSpan : max(minSpan, kids.reduce(0.0) { $0 + subtreeSpan($1.id, minSpan: minSpan) })
            spanCache[nodeId] = span
            return span
        }

        if doc.structure == .orgChart || doc.direction == .TB || doc.direction == .BT {
            func placeVertical(_ node: CanvasDSLNode, centerX: Double, y: Double, isRoot: Bool) {
                let sz = nodeSize(node, isRoot: isRoot)
                frames[node.id] = CanvasDSLRect(x: centerX - sz.w * 0.5, y: y, width: sz.w, height: sz.h)
                let kids = childrenByParent[node.id] ?? []
                guard !kids.isEmpty else { return }
                var curX = centerX - kids.reduce(0.0) { $0 + subtreeSpan($1.id, minSpan: 180.0) } * 0.5
                for kid in kids {
                    let kw = subtreeSpan(kid.id, minSpan: 180.0)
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

                func placeColumn(_ list: [CanvasDSLNode], colX: Double, colDir: Double) {
                    var curY = centerY - list.reduce(0.0) { $0 + subtreeSpan($1.id, minSpan: 54.0) } * 0.5
                    for kid in list {
                        let kh = subtreeSpan(kid.id, minSpan: 54.0)
                        placeHorizontal(kid, x: colX, centerY: curY + kh * 0.5, dir: colDir, isRoot: false)
                        curY += kh
                    }
                }

                if isRoot && doc.structure == .mindMap && kids.count > 1 {
                    placeColumn(kids.enumerated().filter { $0.offset % 2 == 0 }.map(\.element), colX: originX + sz.w + 68.0, colDir: 1.0)
                    placeColumn(kids.enumerated().filter { $0.offset % 2 == 1 }.map(\.element), colX: originX - 68.0, colDir: -1.0)
                } else {
                    placeColumn(kids, colX: dir > 0 ? (originX + sz.w + 64.0) : (originX - 64.0), colDir: dir)
                }
            }
            placeHorizontal(root, x: 0, centerY: 0, dir: doc.direction == .RL ? -1.0 : 1.0, isRoot: true)
        }

        for (idx, fl) in flatNodes.filter({ $0.parentId == nil && $0.isFloating }).enumerated() {
            let sz = nodeSize(fl, isRoot: false)
            let fx = fl.frame?.x ?? 260.0, fy = fl.frame?.y ?? (-180.0 - Double(idx) * 70.0)
            frames[fl.id] = CanvasDSLRect(x: fx, y: fy, width: sz.w, height: sz.h)
            for (cIdx, child) in (childrenByParent[fl.id] ?? []).enumerated() {
                let csz = nodeSize(child, isRoot: false)
                frames[child.id] = CanvasDSLRect(x: fx + sz.w + 48.0, y: fy + Double(cIdx) * 48.0, width: csz.w, height: csz.h)
            }
        }
        return frames
    }

    private static func anchorPoints(from s: CanvasDSLRect, to t: CanvasDSLRect, direction: CanvasDSLDirection) -> (Double, Double, Double, Double) {
        switch direction {
        case .LR: return (s.x + s.width, s.y + s.height * 0.5, t.x, t.y + t.height * 0.5)
        case .RL: return (s.x, s.y + s.height * 0.5, t.x + t.width, t.y + t.height * 0.5)
        case .TB: return (s.x + s.width * 0.5, s.y + s.height, t.x + t.width * 0.5, t.y)
        case .BT: return (s.x + s.width * 0.5, s.y, t.x + t.width * 0.5, t.y + t.height)
        }
    }
}
