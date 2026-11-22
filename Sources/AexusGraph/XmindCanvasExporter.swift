import Foundation
import CoreGraphics
import AexusCore
#if canImport(AppKit)
import AppKit
import UniformTypeIdentifiers
#endif

// MARK: - Xmind Pro Headless High-DPI Export Engine (2x PNG, Vector PDF, Pure Vector SVG, Markdown Outline)

/// Supported Xmind Pro export formats.
public enum XmindExportFormat: String, CaseIterable, Identifiable, Sendable {
    case png
    case pdf
    case svg
    case markdown

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .png: return "PNG (2x)"
        case .pdf: return "PDF"
        case .svg: return "SVG"
        case .markdown: return "Markdown"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .pdf: return "pdf"
        case .svg: return "svg"
        case .markdown: return "md"
        }
    }
}

/// Complete immutable snapshot of an Xmind canvas ready for deterministic headless rendering & export.
public struct XmindExportSnapshot: Sendable {
    public let graph: KnowledgeGraph
    public let routedEdges: [RoutedDiagramEdge]
    public let structuralGuide: DiagramStructuralGuide?
    public let direction: DiagramFlowDirection
    public let theme: XmindColorTheme
    public let nodeVisualStyle: XmindNodeVisualStyle
    public let branchColorMode: XmindBranchColorMode
    public let lineStyle: XmindLineStyle
    public let fallbackCardSize: CGSize
    public let customColorByNodeId: [UUID: String]
    public let markerByNodeId: [UUID: XmindTopicMarker]
    public let shapeByNodeId: [UUID: XmindTopicShape]
    public let boundaries: [ResolvedXmindBoundary]
    public let summaries: [ResolvedXmindSummary]
    public let relationships: [ResolvedXmindRelationship]
    public let showDotGrid: Bool

    public init(
        graph: KnowledgeGraph,
        routedEdges: [RoutedDiagramEdge],
        structuralGuide: DiagramStructuralGuide? = nil,
        direction: DiagramFlowDirection,
        theme: XmindColorTheme,
        nodeVisualStyle: XmindNodeVisualStyle = .topic,
        branchColorMode: XmindBranchColorMode = .rainbow,
        lineStyle: XmindLineStyle = .automatic,
        fallbackCardSize: CGSize = DiagramCardMetrics.topic.cardSize,
        customColorByNodeId: [UUID: String] = [:],
        markerByNodeId: [UUID: XmindTopicMarker] = [:],
        shapeByNodeId: [UUID: XmindTopicShape] = [:],
        boundaries: [ResolvedXmindBoundary] = [],
        summaries: [ResolvedXmindSummary] = [],
        relationships: [ResolvedXmindRelationship] = [],
        showDotGrid: Bool = false
    ) {
        self.graph = graph
        self.routedEdges = routedEdges
        self.structuralGuide = structuralGuide
        self.direction = direction
        self.theme = theme
        self.nodeVisualStyle = nodeVisualStyle
        self.branchColorMode = branchColorMode
        self.lineStyle = lineStyle
        self.fallbackCardSize = fallbackCardSize
        self.customColorByNodeId = customColorByNodeId
        self.markerByNodeId = markerByNodeId
        self.shapeByNodeId = shapeByNodeId
        self.boundaries = boundaries
        self.summaries = summaries
        self.relationships = relationships
        self.showDotGrid = showDotGrid
    }
}

/// Pure CoreGraphics / Vector headless exporter for Xmind canvases (requires ZERO GUI windows).
public enum XmindCanvasExporter {

    // MARK: - World Bounds Calculation

    public static func contentBounds(for snapshot: XmindExportSnapshot, padding: CGFloat = 56.0) -> CGRect {
        guard !snapshot.graph.nodes.isEmpty else {
            return CGRect(x: 0, y: 0, width: 640, height: 420)
        }
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for node in snapshot.graph.nodes {
            let sz = node.resolvedSize(fallback: snapshot.fallbackCardSize)
            minX = min(minX, node.position.x - sz.width * 0.5)
            maxX = max(maxX, node.position.x + sz.width * 0.5)
            minY = min(minY, node.position.y - sz.height * 0.5)
            maxY = max(maxY, node.position.y + sz.height * 0.5)
        }
        for b in snapshot.boundaries {
            minX = min(minX, b.rect.minX)
            maxX = max(maxX, b.rect.maxX)
            minY = min(minY, b.rect.minY)
            maxY = max(maxY, b.rect.maxY)
        }
        for s in snapshot.summaries {
            minX = min(minX, s.braceStart.x, s.pillCenter.x - s.pillSize.width * 0.5)
            maxX = max(maxX, s.braceStart.x, s.pillCenter.x + s.pillSize.width * 0.5)
            minY = min(minY, s.braceStart.y, s.pillCenter.y - s.pillSize.height * 0.5)
            maxY = max(maxY, s.braceEnd.y, s.pillCenter.y + s.pillSize.height * 0.5)
        }
        for r in snapshot.relationships {
            minX = min(minX, r.startPoint.x, r.endPoint.x, r.controlPoint.x, r.labelAnchor.x - 50)
            maxX = max(maxX, r.startPoint.x, r.endPoint.x, r.controlPoint.x, r.labelAnchor.x + 50)
            minY = min(minY, r.startPoint.y, r.endPoint.y, r.controlPoint.y, r.labelAnchor.y - 20)
            maxY = max(maxY, r.startPoint.y, r.endPoint.y, r.controlPoint.y, r.labelAnchor.y + 20)
        }
        if let guide = snapshot.structuralGuide {
            minX = min(minX, guide.startPoint.x, guide.endPoint.x)
            maxX = max(maxX, guide.startPoint.x, guide.endPoint.x)
            minY = min(minY, guide.startPoint.y, guide.endPoint.y)
            maxY = max(maxY, guide.startPoint.y, guide.endPoint.y)
        }

        return CGRect(
            x: floor(minX - padding),
            y: floor(minY - padding),
            width: ceil(max(360, (maxX - minX) + padding * 2)),
            height: ceil(max(240, (maxY - minY) + padding * 2))
        )
    }

    // MARK: - 1. High-DPI Retina PNG Export (Pure CoreGraphics, Zero GUI Window)

    public static func renderPNG(snapshot: XmindExportSnapshot, scale: CGFloat = 2.0) -> Data? {
        #if canImport(AppKit)
        let bounds = contentBounds(for: snapshot)
        let safeScale = max(1.0, min(3.0, scale))
        let pixelW = max(1, Int(ceil(bounds.width * safeScale)))
        let pixelH = max(1, Int(ceil(bounds.height * safeScale)))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = bounds.size

        guard let baseCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let cg = baseCtx.cgContext
        // Flip into top-left origin coordinate space AND wrap in a flipped NSGraphicsContext so AppKit text draws right-side-up!
        cg.saveGState()
        cg.translateBy(x: 0, y: bounds.height)
        cg.scaleBy(x: 1, y: -1)
        let flippedNS = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flippedNS
        drawScene(snapshot, in: cg, bounds: bounds)
        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()

        return rep.representation(using: .png, properties: [:])
        #else
        return nil
        #endif
    }

    // MARK: - 2. Crisp Vector PDF Export (Infinite Zoom Fidelity)

    public static func renderPDF(snapshot: XmindExportSnapshot) -> Data? {
        #if canImport(AppKit)
        let bounds = contentBounds(for: snapshot)
        let pdfData = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: bounds.size)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let cg = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return nil
        }

        cg.beginPDFPage(nil)
        cg.saveGState()
        cg.translateBy(x: 0, y: bounds.height)
        cg.scaleBy(x: 1, y: -1)
        let nsCtx = NSGraphicsContext(cgContext: cg, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        drawScene(snapshot, in: cg, bounds: bounds)
        NSGraphicsContext.restoreGraphicsState()
        cg.restoreGState()
        cg.endPDFPage()
        cg.closePDF()
        return pdfData as Data
        #else
        return nil
        #endif
    }

    // MARK: - 3. Pure Vector SVG Export

    public static func renderSVG(snapshot: XmindExportSnapshot) -> String {
        let bounds = contentBounds(for: snapshot)
        let ox = bounds.minX
        let oy = bounds.minY
        let w = bounds.width
        let h = bounds.height
        let nodeById = Dictionary(uniqueKeysWithValues: snapshot.graph.nodes.map { ($0.id, $0) })

        func fmt(_ v: CGFloat) -> String { String(format: "%.2f", v) }
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        func accentHex(for node: GraphNode) -> String {
            resolvedAccentHex(for: node, snapshot: snapshot)
        }

        var lines: [String] = []
        lines.append(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        lines.append(#"<svg xmlns="http://www.w3.org/2000/svg" width="\#(fmt(w))" height="\#(fmt(h))" viewBox="0 0 \#(fmt(w)) \#(fmt(h))">"#)
        lines.append(#"  <rect x="0" y="0" width="\#(fmt(w))" height="\#(fmt(h))" fill="\#(snapshot.theme.canvasBackgroundHex)"/>"#)

        // Boundaries
        for b in snapshot.boundaries {
            let rx = b.rect.minX - ox
            let ry = b.rect.minY - oy
            let dashAttr = b.boundary.isDashed ? #" stroke-dasharray="6 4""# : ""
            lines.append(#"  <rect x="\#(fmt(rx))" y="\#(fmt(ry))" width="\#(fmt(b.rect.width))" height="\#(fmt(b.rect.height))" rx="14" fill="\#(b.boundary.colorHex)" fill-opacity="0.09" stroke="\#(b.boundary.colorHex)" stroke-width="1.6"\#(dashAttr)/>"#)
            if !b.boundary.title.isEmpty {
                lines.append(#"  <text x="\#(fmt(rx + 12))" y="\#(fmt(ry + 17))" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="11" font-weight="600" fill="\#(b.boundary.colorHex)">\#(esc(b.boundary.title))</text>"#)
            }
        }

        // Branches
        for routed in snapshot.routedEdges {
            let srcNode = nodeById[routed.edge.sourceId]
            let dstNode = nodeById[routed.edge.targetId]
            let hex = dstNode.map { accentHex(for: $0) } ?? snapshot.theme.branchColorHex(at: 0)
            let p0 = CGPoint(x: routed.sourcePort.x - ox, y: routed.sourcePort.y - oy)
            let p1 = CGPoint(x: routed.targetPort.x - ox, y: routed.targetPort.y - oy)
            let strokeW: CGFloat = (srcNode?.layerIndex == 0) ? 3.2 : 2.0
            let dashAttr = routed.isDashed ? #" stroke-dasharray="6 4""# : ""
            if snapshot.lineStyle == .straight {
                lines.append(#"  <line x1="\#(fmt(p0.x))" y1="\#(fmt(p0.y))" x2="\#(fmt(p1.x))" y2="\#(fmt(p1.y))" stroke="\#(hex)" stroke-width="\#(fmt(strokeW))" stroke-linecap="round"\#(dashAttr)/>"#)
            } else if routed.curveStyle == .smoothBezier || snapshot.lineStyle == .curved || snapshot.lineStyle == .tapered {
                let dx = abs(p1.x - p0.x)
                let handle = min(130, max(26, dx * 0.48))
                let c1x = routed.sourceSide == .right ? p0.x + handle : (routed.sourceSide == .left ? p0.x - handle : p0.x)
                let c2x = routed.targetSide == .left ? p1.x - handle : (routed.targetSide == .right ? p1.x + handle : p1.x)
                lines.append(#"  <path d="M \#(fmt(p0.x)) \#(fmt(p0.y)) C \#(fmt(c1x)) \#(fmt(p0.y)), \#(fmt(c2x)) \#(fmt(p1.y)), \#(fmt(p1.x)) \#(fmt(p1.y))" fill="none" stroke="\#(hex)" stroke-width="\#(fmt(strokeW))" stroke-linecap="round"\#(dashAttr)/>"#)
            } else {
                let pts = routed.waypoints.map { "\(fmt($0.x - ox)),\(fmt($0.y - oy))" }.joined(separator: " ")
                lines.append(#"  <polyline points="\#(pts)" fill="none" stroke="\#(hex)" stroke-width="\#(fmt(strokeW))" stroke-linecap="round" stroke-linejoin="round"\#(dashAttr)/>"#)
            }
        }

        // Summaries
        for s in snapshot.summaries {
            let st = CGPoint(x: s.braceStart.x - ox, y: s.braceStart.y - oy)
            let tp = CGPoint(x: s.braceTip.x - ox, y: s.braceTip.y - oy)
            let en = CGPoint(x: s.braceEnd.x - ox, y: s.braceEnd.y - oy)
            let mx = (st.x + tp.x) * 0.5
            lines.append(#"  <path d="M \#(fmt(st.x)) \#(fmt(st.y)) Q \#(fmt(mx)) \#(fmt(st.y)), \#(fmt(mx)) \#(fmt(tp.y)) L \#(fmt(tp.x)) \#(fmt(tp.y)) M \#(fmt(mx)) \#(fmt(tp.y)) Q \#(fmt(mx)) \#(fmt(en.y)), \#(fmt(en.x)) \#(fmt(en.y))" fill="none" stroke="\#(s.summary.colorHex)" stroke-width="2" stroke-linecap="round"/>"#)
            let px = s.pillCenter.x - ox - s.pillSize.width * 0.5
            let py = s.pillCenter.y - oy - s.pillSize.height * 0.5
            lines.append(#"  <rect x="\#(fmt(px))" y="\#(fmt(py))" width="\#(fmt(s.pillSize.width))" height="\#(fmt(s.pillSize.height))" rx="8" fill="\#(s.summary.colorHex)" fill-opacity="0.14" stroke="\#(s.summary.colorHex)" stroke-width="1.3"/>"#)
            lines.append(#"  <text x="\#(fmt(s.pillCenter.x - ox))" y="\#(fmt(s.pillCenter.y - oy + 4))" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="12" font-weight="600" fill="\#(s.summary.colorHex)">\#(esc(s.summary.title))</text>"#)
        }

        // Relationships
        for r in snapshot.relationships {
            let sp = CGPoint(x: r.startPoint.x - ox, y: r.startPoint.y - oy)
            let cp = CGPoint(x: r.controlPoint.x - ox, y: r.controlPoint.y - oy)
            let ep = CGPoint(x: r.endPoint.x - ox, y: r.endPoint.y - oy)
            lines.append(#"  <path d="M \#(fmt(sp.x)) \#(fmt(sp.y)) Q \#(fmt(cp.x)) \#(fmt(cp.y)), \#(fmt(ep.x)) \#(fmt(ep.y))" fill="none" stroke="\#(r.relationship.colorHex)" stroke-width="1.9" stroke-dasharray="6 4" stroke-linecap="round"/>"#)
            if !r.relationship.label.isEmpty {
                let lx = r.labelAnchor.x - ox
                let ly = r.labelAnchor.y - oy
                lines.append(#"  <text x="\#(fmt(lx))" y="\#(fmt(ly - 6))" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="11" font-weight="600" fill="\#(r.relationship.colorHex)">\#(esc(r.relationship.label))</text>"#)
            }
        }

        // Topics
        let textLightHex = snapshot.theme.isDark ? "#F1F5F9" : "#1E293B"
        for node in snapshot.graph.nodes {
            let sz = node.resolvedSize(fallback: snapshot.fallbackCardSize)
            let nx = node.position.x - ox - sz.width * 0.5
            let ny = node.position.y - oy - sz.height * 0.5
            let isCentral = node.layerIndex == 0 && node.outDegree > 0
            let isMain = node.layerIndex == 1
            let isSub = node.layerIndex >= 2
            let shape = snapshot.shapeByNodeId[node.id] ?? (isSub ? .underline : .roundedRect)
            let hex = accentHex(for: node)

            if shape == .underline {
                let lineY = ny + sz.height - 2
                lines.append(#"  <line x1="\#(fmt(nx))" y1="\#(fmt(lineY))" x2="\#(fmt(nx + sz.width))" y2="\#(fmt(lineY))" stroke="\#(hex)" stroke-width="2.2" stroke-linecap="round"/>"#)
                lines.append(#"  <text x="\#(fmt(nx + 10))" y="\#(fmt(ny + sz.height * 0.5 + 3))" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="13" font-weight="500" fill="\#(textLightHex)">\#(esc(node.displayTitle))</text>"#)
            } else {
                let fillHex = isCentral ? snapshot.theme.centralTopicHex : ((isMain && snapshot.theme != .minimalMono) ? hex : snapshot.theme.cardFillHex)
                let labelFill = (isCentral || (isMain && snapshot.theme != .minimalMono)) ? "#FFFFFF" : textLightHex
                let rx: CGFloat = (shape == .capsule) ? sz.height * 0.5 : (shape == .rectangle ? 4 : (isCentral ? 14 : 10))
                lines.append(#"  <rect x="\#(fmt(nx))" y="\#(fmt(ny))" width="\#(fmt(sz.width))" height="\#(fmt(sz.height))" rx="\#(fmt(rx))" fill="\#(fillHex)" stroke="\#(hex)" stroke-opacity="0.25" stroke-width="1.1"/>"#)
                lines.append(#"  <text x="\#(fmt(nx + sz.width * 0.5))" y="\#(fmt(ny + sz.height * 0.5 + 5))" text-anchor="middle" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="\#(isCentral ? "15" : "13")" font-weight="\#(isCentral ? "700" : "600")" fill="\#(labelFill)">\#(esc(node.displayTitle))</text>"#)
            }
        }

        lines.append("</svg>")
        return lines.joined(separator: "\n")
    }

    // MARK: - 4. Structured Indented Markdown Outline Export

    public static func renderMarkdownOutline(snapshot: XmindExportSnapshot) -> String {
        let graph = snapshot.graph
        guard !graph.nodes.isEmpty else { return "" }
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        let summaryByParent = Dictionary(uniqueKeysWithValues: snapshot.summaries.map { ($0.summary.parentNodeId, $0.summary) })
        let boundaryByRoot = Dictionary(uniqueKeysWithValues: snapshot.boundaries.map { ($0.boundary.rootNodeId, $0.boundary) })

        var outMap: [UUID: [UUID]] = [:]
        var inCount: [UUID: Int] = [:]
        var connected = Set<UUID>()
        for edge in graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inCount[edge.targetId, default: 0] += 1
            connected.insert(edge.sourceId)
            connected.insert(edge.targetId)
        }

        var roots = graph.nodes
            .filter { connected.contains($0.id) && inCount[$0.id, default: 0] == 0 }
            .sorted { $0.outDegree > $1.outDegree }
            .map(\.id)
        if roots.isEmpty, let first = graph.nodes.first(where: { connected.contains($0.id) }) {
            roots = [first.id]
        }

        var visited = Set<UUID>()
        var mdLines: [String] = []

        func walk(_ id: UUID, depth: Int) {
            guard visited.insert(id).inserted, let node = nodeById[id] else { return }
            let markerPrefix: String = snapshot.markerByNodeId[id].map { "[\($0.shortBadgeText)] " } ?? ""
            let boundaryTag: String = boundaryByRoot[id].map { " _(\($0.title))_" } ?? ""
            if depth == 0 {
                mdLines.append("# \(markerPrefix)\(node.displayTitle)\(boundaryTag)")
            } else {
                let indent = String(repeating: "  ", count: depth - 1)
                mdLines.append("\(indent)- \(markerPrefix)\(node.displayTitle)\(boundaryTag)")
            }
            for childId in outMap[id] ?? [] where !visited.contains(childId) {
                walk(childId, depth: depth + 1)
            }
            if let summary = summaryByParent[id] {
                let indent = String(repeating: "  ", count: max(0, depth))
                mdLines.append("\(indent)> **Summary:** \(summary.title)")
            }
        }

        for r in roots { walk(r, depth: 0) }
        let orphans = graph.nodes.filter { !visited.contains($0.id) }
        if !orphans.isEmpty {
            if !mdLines.isEmpty { mdLines.append("") }
            mdLines.append("## Floating Topics")
            for orphan in orphans {
                let markerPrefix: String = snapshot.markerByNodeId[orphan.id].map { "[\($0.shortBadgeText)] " } ?? ""
                mdLines.append("- \(markerPrefix)\(orphan.displayTitle)")
            }
        }
        if !snapshot.relationships.isEmpty {
            mdLines.append("")
            mdLines.append("## Relationships")
            for rel in snapshot.relationships {
                let src = nodeById[rel.relationship.sourceNodeId]?.displayTitle ?? "Topic"
                let dst = nodeById[rel.relationship.targetNodeId]?.displayTitle ?? "Topic"
                mdLines.append("- \(src) ⇢ *\(rel.relationship.label)* ⇢ \(dst)")
            }
        }
        return mdLines.joined(separator: "\n") + "\n"
    }

    // MARK: - Native AppKit Save Panel Bridge

    #if canImport(AppKit)
    @MainActor
    public static func presentSavePanel(format: XmindExportFormat, snapshot: XmindExportSnapshot, defaultName: String = "Aexus Mind Map") {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(defaultName).\(format.fileExtension)"
        switch format {
        case .png: panel.allowedContentTypes = [.png]
        case .pdf: panel.allowedContentTypes = [.pdf]
        case .svg: panel.allowedContentTypes = [.svg]
        case .markdown: panel.allowedContentTypes = [.plainText]
        }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            switch format {
            case .png:
                if let data = renderPNG(snapshot: snapshot, scale: 2.0) {
                    try? data.write(to: url, options: .atomic)
                }
            case .pdf:
                if let data = renderPDF(snapshot: snapshot) {
                    try? data.write(to: url, options: .atomic)
                }
            case .svg:
                let svg = renderSVG(snapshot: snapshot)
                try? svg.data(using: .utf8)?.write(to: url, options: .atomic)
            case .markdown:
                let md = renderMarkdownOutline(snapshot: snapshot)
                try? md.data(using: .utf8)?.write(to: url, options: .atomic)
            }
        }
    }
    #endif

    // MARK: - CoreGraphics Shared Vector Scene Renderer (Powers Both 2x PNG & Vector PDF)

    #if canImport(AppKit)
    private static func cgColor(hex: String, alpha: CGFloat = 1.0) -> CGColor {
        let c = GraphTheme.parseHexColor(hex)
        return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha * alpha).cgColor
    }

    private static func nsColor(hex: String, alpha: CGFloat = 1.0) -> NSColor {
        let c = GraphTheme.parseHexColor(hex)
        return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha * alpha)
    }

    private static func resolvedAccentHex(for node: GraphNode, snapshot: XmindExportSnapshot) -> String {
        if let custom = snapshot.customColorByNodeId[node.id] { return custom }
        switch snapshot.branchColorMode {
        case .rainbow:
            if node.layerIndex == 0 && node.outDegree > 0 { return snapshot.theme.centralTopicHex }
            return snapshot.theme.branchColorHex(at: node.branchColorIndex)
        case .folder:
            return node.folderColorHex
        case .monochrome:
            return snapshot.theme.isDark ? "#94A3B8" : "#334155"
        }
    }

    private static func drawScene(_ snapshot: XmindExportSnapshot, in cg: CGContext, bounds: CGRect) {
        let ox = bounds.minX
        let oy = bounds.minY
        let nodeById = Dictionary(uniqueKeysWithValues: snapshot.graph.nodes.map { ($0.id, $0) })

        // 1. Background Fill + Optional Subtle Editorial Dot Grid
        cg.setFillColor(cgColor(hex: snapshot.theme.canvasBackgroundHex))
        cg.fill(CGRect(origin: .zero, size: bounds.size))

        if snapshot.showDotGrid {
            cg.setFillColor(snapshot.theme.isDark ? NSColor.white.withAlphaComponent(0.07).cgColor : NSColor.black.withAlphaComponent(0.065).cgColor)
            let step: CGFloat = 28.0
            var x: CGFloat = step * 0.5
            while x < bounds.width {
                var y: CGFloat = step * 0.5
                while y < bounds.height {
                    cg.fillEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                    y += step
                }
                x += step
            }
        }

        // 2. Structural Guide (Fishbone Spine / Timeline Rail)
        if let guide = snapshot.structuralGuide {
            let s = CGPoint(x: guide.startPoint.x - ox, y: guide.startPoint.y - oy)
            let e = CGPoint(x: guide.endPoint.x - ox, y: guide.endPoint.y - oy)
            cg.saveGState()
            cg.setStrokeColor(snapshot.theme.isDark ? NSColor.white.withAlphaComponent(0.36).cgColor : NSColor.black.withAlphaComponent(0.28).cgColor)
            cg.setLineWidth(2.8)
            cg.setLineCap(.round)
            cg.move(to: s)
            cg.addLine(to: e)
            cg.strokePath()
            // Arrowhead into Fish Head or Timeline end
            let gdx = e.x - s.x
            let gdy = e.y - s.y
            let glen = hypot(gdx, gdy)
            if glen > 16 {
                let ux = gdx / glen
                let uy = gdy / glen
                let arrowLen: CGFloat = 10.5
                let arrowHalfW: CGFloat = 5.0
                let base = CGPoint(x: e.x - ux * arrowLen, y: e.y - uy * arrowLen)
                let left = CGPoint(x: base.x - uy * arrowHalfW, y: base.y + ux * arrowHalfW)
                let right = CGPoint(x: base.x + uy * arrowHalfW, y: base.y - ux * arrowHalfW)
                cg.setFillColor(snapshot.theme.isDark ? NSColor.white.withAlphaComponent(0.36).cgColor : NSColor.black.withAlphaComponent(0.28).cgColor)
                cg.move(to: e)
                cg.addLine(to: left)
                cg.addLine(to: right)
                cg.closePath()
                cg.fillPath()
            }
            for anchor in guide.anchorPoints {
                let p = CGPoint(x: anchor.x - ox, y: anchor.y - oy)
                // Match each spine joint ring color to the rib emanating from that anchor!
                let matchedHex: String = {
                    if let edge = snapshot.routedEdges.first(where: { hypot($0.sourcePort.x - anchor.x, $0.sourcePort.y - anchor.y) < 6.0 }),
                       let dst = nodeById[edge.edge.targetId] {
                        return resolvedAccentHex(for: dst, snapshot: snapshot)
                    }
                    return snapshot.theme.branchColorHex(at: 0)
                }()
                cg.setFillColor(cgColor(hex: snapshot.theme.cardFillHex))
                cg.fillEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                cg.setStrokeColor(cgColor(hex: matchedHex))
                cg.setLineWidth(1.8)
                cg.strokeEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
            }
            cg.restoreGState()
        }

        // 3. Boundaries (Layer behind branches!)
        for resolved in snapshot.boundaries {
            let r = CGRect(
                x: resolved.rect.minX - ox,
                y: resolved.rect.minY - oy,
                width: resolved.rect.width,
                height: resolved.rect.height
            )
            let path = CGPath(roundedRect: r, cornerWidth: 14, cornerHeight: 14, transform: nil)
            cg.saveGState()
            cg.setFillColor(cgColor(hex: resolved.boundary.colorHex, alpha: snapshot.theme.isDark ? 0.14 : 0.08))
            cg.addPath(path)
            cg.fillPath()
            cg.setStrokeColor(cgColor(hex: resolved.boundary.colorHex, alpha: 0.72))
            cg.setLineWidth(1.6)
            if resolved.boundary.isDashed {
                cg.setLineDash(phase: 0, lengths: [6, 4])
            }
            cg.addPath(path)
            cg.strokePath()
            cg.restoreGState()

            let title = resolved.boundary.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                let font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
                let textSz = (title as NSString).size(withAttributes: attrs)
                let badgeRect = CGRect(x: r.minX + 10, y: r.minY - 9, width: textSz.width + 16, height: 19)
                let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 9.5, cornerHeight: 9.5, transform: nil)
                cg.setFillColor(cgColor(hex: resolved.boundary.colorHex))
                cg.addPath(badgePath)
                cg.fillPath()
                (title as NSString).draw(
                    at: CGPoint(x: badgeRect.minX + 8, y: badgeRect.midY - textSz.height * 0.5),
                    withAttributes: attrs
                )
            }
        }

        // 4. Branches (Organic Tapered / Curved / Curly Brace / Elbow / Straight)
        let isOrganicMindMap = snapshot.direction == .mindMap
        for routed in snapshot.routedEdges {
            let srcNode = nodeById[routed.edge.sourceId]
            let dstNode = nodeById[routed.edge.targetId]
            let isRoot = srcNode?.layerIndex == 0
            let hex = routed.edge.kind == .sharedTag ? "#AF52DE" : (routed.isBackEdge ? "#8B5CF6" : (dstNode.map { resolvedAccentHex(for: $0, snapshot: snapshot) } ?? snapshot.theme.branchColorHex(at: 0)))

            var srcPt = CGPoint(x: routed.sourcePort.x - ox, y: routed.sourcePort.y - oy)
            var dstPt = CGPoint(x: routed.targetPort.x - ox, y: routed.targetPort.y - oy)
            if isOrganicMindMap && snapshot.nodeVisualStyle == .topic && !routed.isBackEdge && !routed.isDashed {
                if let srcNode {
                    let sh = snapshot.shapeByNodeId[srcNode.id] ?? (srcNode.layerIndex >= 2 ? .underline : .roundedRect)
                    if sh == .underline && (routed.sourceSide == .left || routed.sourceSide == .right) {
                        srcPt.y += srcNode.resolvedSize(fallback: snapshot.fallbackCardSize).height * 0.5 - 1.5
                    }
                }
                if let dstNode {
                    let sh = snapshot.shapeByNodeId[dstNode.id] ?? (dstNode.layerIndex >= 2 ? .underline : .roundedRect)
                    if sh == .underline && (routed.targetSide == .left || routed.targetSide == .right) {
                        dstPt.y += dstNode.resolvedSize(fallback: snapshot.fallbackCardSize).height * 0.5 - 1.5
                    }
                }
            }

            let useTapered = !routed.isDashed && !routed.isBackEdge
                && (snapshot.lineStyle == .tapered || (snapshot.lineStyle == .automatic && routed.curveStyle == .smoothBezier && isRoot))
            cg.saveGState()
            if useTapered {
                let tapered = DiagramEdgeRouter.taperedBezierPolygonPath(
                    from: srcPt,
                    to: dstPt,
                    sourceSide: routed.sourceSide,
                    targetSide: routed.targetSide,
                    startWidth: isRoot ? 7.2 : 4.4,
                    endWidth: 2.1
                )
                cg.setFillColor(cgColor(hex: hex, alpha: 0.88))
                cg.addPath(tapered)
                cg.fillPath()
            } else {
                let path: CGPath
                if snapshot.lineStyle == .straight && !routed.isBackEdge {
                    let p = CGMutablePath()
                    p.move(to: srcPt)
                    p.addLine(to: dstPt)
                    path = p
                } else if snapshot.lineStyle == .curved && !routed.isBackEdge {
                    path = DiagramEdgeRouter.smoothBezierPath(from: srcPt, to: dstPt, sourceSide: routed.sourceSide, targetSide: routed.targetSide)
                } else if snapshot.lineStyle == .orthogonal && !routed.isBackEdge {
                    let pts = routed.waypoints.map { CGPoint(x: $0.x - ox, y: $0.y - oy) }
                    path = DiagramEdgeRouter.roundedOrthogonalPath(points: pts, cornerRadius: 10)
                } else {
                    switch routed.curveStyle {
                    case .smoothBezier:
                        path = DiagramEdgeRouter.smoothBezierPath(from: srcPt, to: dstPt, sourceSide: routed.sourceSide, targetSide: routed.targetSide)
                    case .curlyBrace:
                        path = DiagramEdgeRouter.curlyBracePath(from: srcPt, to: dstPt)
                    case .polyline:
                        let pts = routed.waypoints.map { CGPoint(x: $0.x - ox, y: $0.y - oy) }
                        path = DiagramEdgeRouter.roundedOrthogonalPath(points: pts, cornerRadius: 0)
                    case .orthogonal:
                        let pts = routed.waypoints.map { CGPoint(x: $0.x - ox, y: $0.y - oy) }
                        path = DiagramEdgeRouter.roundedOrthogonalPath(points: pts, cornerRadius: 10)
                    }
                }
                cg.setStrokeColor(cgColor(hex: hex, alpha: 0.85))
                cg.setLineWidth(isRoot ? 2.5 : 1.9)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                if routed.isDashed { cg.setLineDash(phase: 0, lengths: [6, 4]) }
                cg.addPath(path)
                cg.strokePath()
            }
            cg.restoreGState()
        }

        // 5. Summaries (Curly Brace + Summary Callout Pill)
        for resolved in snapshot.summaries {
            let st = CGPoint(x: resolved.braceStart.x - ox, y: resolved.braceStart.y - oy)
            let tp = CGPoint(x: resolved.braceTip.x - ox, y: resolved.braceTip.y - oy)
            let en = CGPoint(x: resolved.braceEnd.x - ox, y: resolved.braceEnd.y - oy)
            let brace = XmindAnnotationsEngine.summaryBracePath(start: st, tip: tp, end: en)

            cg.saveGState()
            cg.setStrokeColor(cgColor(hex: resolved.summary.colorHex, alpha: 0.90))
            cg.setLineWidth(2.2)
            cg.setLineCap(.round)
            cg.addPath(brace)
            cg.strokePath()
            cg.restoreGState()

            let pillRect = CGRect(
                x: resolved.pillCenter.x - ox - resolved.pillSize.width * 0.5,
                y: resolved.pillCenter.y - oy - resolved.pillSize.height * 0.5,
                width: resolved.pillSize.width,
                height: resolved.pillSize.height
            )
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
            cg.saveGState()
            cg.setFillColor(cgColor(hex: resolved.summary.colorHex, alpha: snapshot.theme.isDark ? 0.24 : 0.13))
            cg.addPath(pillPath)
            cg.fillPath()
            cg.setStrokeColor(cgColor(hex: resolved.summary.colorHex, alpha: 0.80))
            cg.setLineWidth(1.25)
            cg.addPath(pillPath)
            cg.strokePath()
            cg.restoreGState()

            let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let color = nsColor(hex: resolved.summary.colorHex)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let textSz = (resolved.summary.title as NSString).size(withAttributes: attrs)
            (resolved.summary.title as NSString).draw(
                at: CGPoint(x: pillRect.midX - textSz.width * 0.5, y: pillRect.midY - textSz.height * 0.5),
                withAttributes: attrs
            )
        }

        // 6. Topics (Dynamic Editorial Sizing + All 6 Shapes + Markers + 2-Line CJK/Latin Typography)
        let primaryNSColor = snapshot.theme.isDark
            ? NSColor(srgbRed: 0.95, green: 0.97, blue: 1.0, alpha: 1.0)
            : NSColor(srgbRed: 0.08, green: 0.10, blue: 0.16, alpha: 1.0)

        for node in snapshot.graph.nodes {
            let sz = node.resolvedSize(fallback: snapshot.fallbackCardSize)
            let rect = CGRect(
                x: node.position.x - ox - sz.width * 0.5,
                y: node.position.y - oy - sz.height * 0.5,
                width: sz.width,
                height: sz.height
            )
            let isCentral = node.layerIndex == 0 && node.outDegree > 0
            let isMain = node.layerIndex == 1
            let isSub = node.layerIndex >= 2
            let shape = snapshot.shapeByNodeId[node.id] ?? (isSub ? .underline : .roundedRect)
            let hex = resolvedAccentHex(for: node, snapshot: snapshot)
            let useSolidFill = (isMain || (snapshot.shapeByNodeId[node.id] != nil && isSub)) && snapshot.theme != .minimalMono

            if shape == .underline {
                // Editorial borderless text on signature Xmind underline!
                let barRect = CGRect(x: rect.minX, y: rect.maxY - 2.4, width: rect.width, height: 2.4)
                let barPath = CGPath(roundedRect: barRect, cornerWidth: 1.2, cornerHeight: 1.2, transform: nil)
                cg.setFillColor(cgColor(hex: hex, alpha: 0.90))
                cg.addPath(barPath)
                cg.fillPath()
                drawTopicText(
                    node: node,
                    marker: snapshot.markerByNodeId[node.id],
                    in: rect.insetBy(dx: 8, dy: 4),
                    fontSize: 13.0,
                    weight: .medium,
                    textColor: primaryNSColor,
                    centered: false,
                    onSolidBackground: false
                )
            } else {
                let cgShape = topicCGPath(shape: shape, in: rect, isCentral: isCentral, isMain: isMain)
                cg.saveGState()
                cg.setShadow(
                    offset: CGSize(width: 0, height: isCentral ? -4 : -2),
                    blur: isCentral ? 12 : 5,
                    color: cgColor(hex: isCentral ? snapshot.theme.centralTopicHex : hex, alpha: isCentral ? 0.28 : 0.16)
                )
                if isCentral {
                    cg.addPath(cgShape)
                    cg.clip()
                    let colors = [cgColor(hex: snapshot.theme.centralTopicHex), cgColor(hex: snapshot.theme.centralTopicSecondaryHex)] as CFArray
                    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                        cg.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
                    }
                } else {
                    cg.setFillColor(useSolidFill ? cgColor(hex: hex, alpha: 0.95) : cgColor(hex: snapshot.theme.cardFillHex))
                    cg.addPath(cgShape)
                    cg.fillPath()
                }
                cg.restoreGState()

                cg.saveGState()
                cg.setStrokeColor(isCentral || useSolidFill ? NSColor.white.withAlphaComponent(0.16).cgColor : (snapshot.theme.isDark ? NSColor.white.withAlphaComponent(0.18).cgColor : NSColor.black.withAlphaComponent(0.12).cgColor))
                cg.setLineWidth(1.0)
                cg.addPath(cgShape)
                cg.strokePath()
                cg.restoreGState()

                let insetX: CGFloat = (shape == .diamond) ? 22 : (shape == .hexagon ? 18 : (isCentral ? 16 : 12))
                drawTopicText(
                    node: node,
                    marker: snapshot.markerByNodeId[node.id],
                    in: rect.insetBy(dx: insetX, dy: 4),
                    fontSize: isCentral ? 15.5 : 13.5,
                    weight: isCentral ? .bold : .semibold,
                    textColor: (isCentral || useSolidFill) ? .white : primaryNSColor,
                    centered: isCentral || shape == .diamond,
                    onSolidBackground: isCentral || useSolidFill
                )
            }
        }

        // 7. Relationships (Labeled Curved Dashed Callout Arrows on Top!)
        for resolved in snapshot.relationships {
            let sp = CGPoint(x: resolved.startPoint.x - ox, y: resolved.startPoint.y - oy)
            let cp = CGPoint(x: resolved.controlPoint.x - ox, y: resolved.controlPoint.y - oy)
            let ep = CGPoint(x: resolved.endPoint.x - ox, y: resolved.endPoint.y - oy)
            let relColor = cgColor(hex: resolved.relationship.colorHex)

            cg.saveGState()
            cg.setStrokeColor(relColor)
            cg.setLineWidth(2.0)
            cg.setLineCap(.round)
            cg.setLineDash(phase: 0, lengths: [6, 4])
            cg.move(to: sp)
            cg.addQuadCurve(to: ep, control: cp)
            cg.strokePath()
            cg.restoreGState()

            // Crisp directional arrowhead at endpoint aligned to quadratic tangent (ep - cp)
            let dx = ep.x - cp.x
            let dy = ep.y - cp.y
            let dist = hypot(dx, dy)
            if dist > 4 {
                let ux = dx / dist
                let uy = dy / dist
                let len: CGFloat = 9.0
                let hw: CGFloat = 4.5
                let base = CGPoint(x: ep.x - ux * len, y: ep.y - uy * len)
                cg.setFillColor(relColor)
                cg.move(to: ep)
                cg.addLine(to: CGPoint(x: base.x - uy * hw, y: base.y + ux * hw))
                cg.addLine(to: CGPoint(x: base.x + uy * hw, y: base.y - ux * hw))
                cg.closePath()
                cg.fillPath()
            }

            let label = resolved.relationship.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty {
                let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: nsColor(hex: resolved.relationship.colorHex)]
                let textSz = (label as NSString).size(withAttributes: attrs)
                let anchor = CGPoint(x: resolved.labelAnchor.x - ox, y: resolved.labelAnchor.y - oy)
                let pillRect = CGRect(
                    x: anchor.x - textSz.width * 0.5 - 8,
                    y: anchor.y - textSz.height * 0.5 - 3,
                    width: textSz.width + 16,
                    height: textSz.height + 6
                )
                let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillRect.height * 0.5, cornerHeight: pillRect.height * 0.5, transform: nil)
                cg.setFillColor(cgColor(hex: snapshot.theme.cardFillHex))
                cg.addPath(pillPath)
                cg.fillPath()
                cg.setStrokeColor(relColor)
                cg.setLineWidth(1.1)
                cg.addPath(pillPath)
                cg.strokePath()
                (label as NSString).draw(
                    at: CGPoint(x: pillRect.minX + 8, y: pillRect.midY - textSz.height * 0.5),
                    withAttributes: attrs
                )
            }
        }
    }

    private static func topicCGPath(shape: XmindTopicShape, in rect: CGRect, isCentral: Bool, isMain: Bool) -> CGPath {
        switch shape {
        case .diamond:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            p.closeSubpath()
            return p
        case .hexagon:
            let cut = min(16.0, rect.width * 0.16)
            let p = CGMutablePath()
            p.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            p.closeSubpath()
            return p
        case .capsule:
            let r = min(rect.width, rect.height) * 0.5
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        case .rectangle:
            return CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        default:
            let r: CGFloat = isCentral ? 14 : (isMain ? 10 : 8)
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }
    }

    private static func drawTopicText(
        node: GraphNode,
        marker: XmindTopicMarker?,
        in rect: CGRect,
        fontSize: CGFloat,
        weight: NSFont.Weight,
        textColor: NSColor,
        centered: Bool,
        onSolidBackground: Bool
    ) {
        let paraStyle = NSMutableParagraphStyle()
        paraStyle.alignment = centered ? .center : .left
        paraStyle.lineBreakMode = .byTruncatingTail
        let font = NSFont.systemFont(ofSize: fontSize, weight: weight)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paraStyle
        ]

        var textRect = rect
        // Draw crisp compact 15pt vector marker badge matching live SwiftUI SF Symbol proportions (zero title truncation!)
        if let marker, let cg = NSGraphicsContext.current?.cgContext {
            let iconDiameter: CGFloat = 15.0
            let iconGap: CGFloat = 5.5
            let titleWidth = (node.displayTitle as NSString).size(withAttributes: [.font: font]).width
            let totalClusterW = min(rect.width, iconDiameter + iconGap + titleWidth)
            let startX = centered ? (rect.midX - totalClusterW * 0.5) : rect.minX
            let badgeRect = CGRect(x: startX, y: rect.midY - iconDiameter * 0.5, width: iconDiameter, height: iconDiameter)

            cg.saveGState()
            let badgeFill = onSolidBackground ? NSColor.white.withAlphaComponent(0.24).cgColor : cgColor(hex: marker.colorHex)
            cg.setFillColor(badgeFill)
            cg.fillEllipse(in: badgeRect)
            if onSolidBackground {
                cg.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
                cg.setLineWidth(1.0)
                cg.strokeEllipse(in: badgeRect)
            }
            let glyph: String = {
                switch marker {
                case .priority1: return "1"
                case .priority2: return "2"
                case .priority3: return "3"
                case .priority4: return "4"
                case .priority5: return "5"
                case .task0: return "○"
                case .task25: return "◔"
                case .task50: return "◑"
                case .task75: return "◕"
                case .task100, .check: return "✓"
                case .star: return "★"
                case .flag: return "⚑"
                case .idea: return "!"
                case .fire: return "✦"
                case .heart: return "♥"
                case .question: return "?"
                case .warning: return "!"
                }
            }()
            let glyphFont = NSFont.systemFont(ofSize: 9.5, weight: .bold)
            let glyphAttrs: [NSAttributedString.Key: Any] = [.font: glyphFont, .foregroundColor: NSColor.white]
            let gSz = (glyph as NSString).size(withAttributes: glyphAttrs)
            (glyph as NSString).draw(
                at: CGPoint(x: badgeRect.midX - gSz.width * 0.5, y: badgeRect.midY - gSz.height * 0.5),
                withAttributes: glyphAttrs
            )
            cg.restoreGState()

            let shift = iconDiameter + iconGap
            textRect = CGRect(x: startX + shift, y: rect.minY, width: max(18, rect.maxX - (startX + shift)), height: rect.height)
            paraStyle.alignment = .left
        }

        let fullTitle = node.displayTitle
        let bounding = (fullTitle as NSString).boundingRect(
            with: CGSize(width: max(20, textRect.width), height: textRect.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let drawY = textRect.midY - min(textRect.height, bounding.height) * 0.5
        let drawRect = CGRect(x: textRect.minX, y: drawY, width: textRect.width, height: min(textRect.height, ceil(bounding.height) + 2))
        (fullTitle as NSString).draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
    }
    #endif
}
