import Foundation
import SwiftUI
import AexusCore

// MARK: - Xmind Interactive Floating Mini-Map Navigator

/// Sleek translucent bottom-right Mini-Map navigator displaying all mind-map branches, topic silhouettes,
/// boundaries, and the live camera viewport rectangle. Click or drag anywhere inside to pan smoothly at 120Hz.
struct XmindMiniMapView: View {
    let graph: KnowledgeGraph
    let routedEdges: [RoutedDiagramEdge]
    let boundaries: [ResolvedXmindBoundary]
    let viewport: GraphViewportTransform
    let canvasSize: CGSize
    let fallbackCardSize: CGSize
    let theme: XmindColorTheme
    let branchColorMode: XmindBranchColorMode
    let palette: DiagramCanvasPalette
    let customColorByNodeId: [UUID: String]
    let onNavigateToWorldPoint: (CGPoint) -> Void

    private let mapSize = CGSize(width: 192, height: 118)
    private let mapPad: CGFloat = 10.0

    private var worldBounds: CGRect {
        guard !graph.nodes.isEmpty else {
            return CGRect(x: 0, y: 0, width: max(400, canvasSize.width), height: max(300, canvasSize.height))
        }
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for node in graph.nodes {
            guard node.position.x.isFinite && node.position.y.isFinite else { continue }
            let sz = node.resolvedSize(fallback: fallbackCardSize)
            minX = min(minX, node.position.x - sz.width * 0.5)
            maxX = max(maxX, node.position.x + sz.width * 0.5)
            minY = min(minY, node.position.y - sz.height * 0.5)
            maxY = max(maxY, node.position.y + sz.height * 0.5)
        }
        for b in boundaries {
            minX = min(minX, b.rect.minX)
            maxX = max(maxX, b.rect.maxX)
            minY = min(minY, b.rect.minY)
            maxY = max(maxY, b.rect.maxY)
        }
        // Also union current visible viewport so the viewport frame always remains legible
        let visTL = viewport.screenToWorld(.zero, viewportSize: canvasSize)
        let visBR = viewport.screenToWorld(CGPoint(x: canvasSize.width, y: canvasSize.height), viewportSize: canvasSize)
        minX = min(minX, visTL.x)
        maxX = max(maxX, visBR.x)
        minY = min(minY, visTL.y)
        maxY = max(maxY, visBR.y)

        let margin: CGFloat = 80.0
        return CGRect(
            x: minX - margin,
            y: minY - margin,
            width: max(200, (maxX - minX) + margin * 2),
            height: max(140, (maxY - minY) + margin * 2)
        )
    }

    private func computeProjection(bounds: CGRect) -> (scale: CGFloat, offsetX: CGFloat, offsetY: CGFloat) {
        let availW = mapSize.width - mapPad * 2
        let availH = mapSize.height - mapPad * 2
        let scale = min(availW / max(1, bounds.width), availH / max(1, bounds.height))
        let drawnW = bounds.width * scale
        let drawnH = bounds.height * scale
        let offsetX = (mapSize.width - drawnW) * 0.5 - bounds.minX * scale
        let offsetY = (mapSize.height - drawnH) * 0.5 - bounds.minY * scale
        return (scale, offsetX, offsetY)
    }

    private func resolvedHex(for node: GraphNode) -> String {
        if let custom = customColorByNodeId[node.id] { return custom }
        switch branchColorMode {
        case .rainbow:
            return (node.layerIndex == 0 && node.outDegree > 0)
                ? theme.centralTopicHex
                : theme.branchColorHex(at: node.branchColorIndex)
        case .folder:
            return node.folderColorHex
        case .monochrome:
            return theme.isDark ? "#94A3B8" : "#334155"
        }
    }

    var body: some View {
        let bounds = worldBounds
        let proj = computeProjection(bounds: bounds)
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })

        Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
            func toMini(_ pt: CGPoint) -> CGPoint {
                CGPoint(x: pt.x * proj.scale + proj.offsetX, y: pt.y * proj.scale + proj.offsetY)
            }

            // 1. Subtle Boundaries
            for resolved in boundaries {
                let tl = toMini(CGPoint(x: resolved.rect.minX, y: resolved.rect.minY))
                let br = toMini(CGPoint(x: resolved.rect.maxX, y: resolved.rect.maxY))
                let r = CGRect(x: tl.x, y: tl.y, width: max(4, br.x - tl.x), height: max(4, br.y - tl.y))
                let c = GraphTheme.swiftUIColor(hex: resolved.boundary.colorHex)
                context.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(c.opacity(0.12)))
                context.stroke(Path(roundedRect: r, cornerRadius: 3), with: .color(c.opacity(0.45)), lineWidth: 0.8)
            }

            // 2. Mini Branches
            for routed in routedEdges {
                let p0 = toMini(routed.sourcePort)
                let p1 = toMini(routed.targetPort)
                let colorHex = nodeById[routed.edge.targetId].map { resolvedHex(for: $0) } ?? theme.branchColorHex(at: 0)
                var path = Path()
                path.move(to: p0)
                path.addLine(to: p1)
                context.stroke(
                    path,
                    with: .color(GraphTheme.swiftUIColor(hex: colorHex).opacity(0.65)),
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
                )
            }

            // 3. Mini Topic Pills
            for node in graph.nodes {
                let sz = node.resolvedSize(fallback: fallbackCardSize)
                let center = toMini(node.position)
                let w = max(4.5, sz.width * proj.scale)
                let h = max(2.5, sz.height * proj.scale)
                let rect = CGRect(x: center.x - w * 0.5, y: center.y - h * 0.5, width: w, height: h)
                let c = GraphTheme.swiftUIColor(hex: resolvedHex(for: node))
                context.fill(Path(roundedRect: rect, cornerRadius: min(2.5, h * 0.45)), with: .color(c))
            }

            // 4. Live Translucent Camera Viewport Rectangle
            let visTL = toMini(viewport.screenToWorld(.zero, viewportSize: canvasSize))
            let visBR = toMini(viewport.screenToWorld(CGPoint(x: canvasSize.width, y: canvasSize.height), viewportSize: canvasSize))
            let vpRect = CGRect(
                x: min(visTL.x, visBR.x),
                y: min(visTL.y, visBR.y),
                width: max(10, abs(visBR.x - visTL.x)),
                height: max(8, abs(visBR.y - visTL.y))
            )
            let vpPath = Path(roundedRect: vpRect, cornerRadius: 3.5)
            context.fill(vpPath, with: .color(Color.accentColor.opacity(palette.isDark ? 0.16 : 0.11)))
            context.stroke(vpPath, with: .color(Color.accentColor.opacity(0.85)), lineWidth: 1.35)
        }
        .frame(width: mapSize.width, height: mapSize.height)
        .background(palette.hudBackground)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(palette.hudBorder, lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(palette.isDark ? 0.36 : 0.10), radius: 10, y: 3)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let worldPt = CGPoint(
                        x: (value.location.x - proj.offsetX) / max(0.0001, proj.scale),
                        y: (value.location.y - proj.offsetY) / max(0.0001, proj.scale)
                    )
                    if worldPt.x.isFinite && worldPt.y.isFinite {
                        onNavigateToWorldPoint(worldPt)
                    }
                }
        )
        .help("Mini-Map Navigator: Click or drag to pan across your mind map")
    }
}
