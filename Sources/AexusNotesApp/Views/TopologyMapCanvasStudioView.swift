import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusWorkspace

// MARK: - High-Performance 120Hz Topology Map Canvas Studio

/// Lean, zero-bloat interactive Map workspace:
/// - **120Hz silky-smooth drag & pan**: local `@State` drag delta (zero `@Published` store writes during drag) + single-path batched dot grid.
/// - **Single sleek connector dot** (zero 4-handle clutter): drag to any node to connect, or drop on empty canvas to spawn a connected node.
/// - **Full-curve Bezier edge hit-testing & rich edge editing**: click anywhere on a line to select, double-click anywhere on a line to edit label, reverse direction, toggle arrow/dashed style, recolor, or delete.
/// - **4-mode Note Binding** including completely decoupled Map-owned Notes.
/// - **Bidirectional Topology Code Export & Render Studio**.
public struct TopologyMapCanvasStudioView: View {
    /// Non-observed reference — avoids invalidating the canvas on unrelated `AppState` `@Published` mutations!
    public let appState: AppState
    @ObservedObject public var mapStore: TopologyMapStore
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var l10n = AexusLocalization.shared

    private let previewCommandController: EditorCommandController?
    private let onPreviewNoteChanged: ((UUID?) -> Void)?

    // Viewport state (local @State -> zero store churn!)
    @State private var panOffset: CGSize = .zero
    @State private var zoomScale: CGFloat = 1.0
    @State private var basePanOffset: CGSize? = nil
    @State private var baseZoomScale: CGFloat? = nil
    @State private var canvasViewportSize: CGSize = CGSize(width: 900, height: 640)

    // 120Hz Local Node Drag State (never mutates mapStore.maps until drag ends!)
    @State private var draggingNodeId: UUID? = nil
    @State private var liveNodeDragDelta: CGSize = .zero

    // Single-Handle Direct Connection Drag State
    @State private var connectingFromNodeId: UUID? = nil
    @State private var connectionCursorWorld: CGPoint = .zero
    @State private var hoveredConnectionTargetId: UUID? = nil

    // Inline Editing & Popovers
    @State private var editingNodeTitleId: UUID? = nil
    @State private var nodeTitleDraft: String = ""
    @State private var editingEdgeLabelId: UUID? = nil
    @State private var edgeLabelDraft: String = ""
    @State private var edgeLabelDirty: Bool = false
    @State private var isCreateNodePopoverPresented: Bool = false
    @State private var isBindPopoverPresented: Bool = false
    @State private var isColorPopoverPresented: Bool = false
    @State private var isEdgeColorPopoverPresented: Bool = false
    @State private var hoveredNodeId: UUID? = nil
    @FocusState private var isNodeTitleFieldFocused: Bool
    @FocusState private var isEdgeLabelFieldFocused: Bool

    private let nodeCardWidth: CGFloat = 176
    private let nodeCardMinHeight: CGFloat = 52

    private static let colorPalette: [(name: String, hex: String)] = [
        ("Blue", "#007AFF"),
        ("Green", "#34C759"),
        ("Amber", "#E5A900"),
        ("Orange", "#FF9500"),
        ("Purple", "#AF52DE"),
        ("Pink", "#FF2D55"),
        ("Teal", "#30B0C7")
    ]

    public init(
        appState: AppState,
        mapStore: TopologyMapStore,
        previewCommandController: EditorCommandController? = nil,
        onPreviewNoteChanged: ((UUID?) -> Void)? = nil
    ) {
        self.appState = appState
        self.mapStore = mapStore
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self.previewCommandController = previewCommandController
        self.onPreviewNoteChanged = onPreviewNoteChanged
    }

    public var body: some View {
        let _ = l10n.language

        VStack(spacing: 0) {
            headerBar
            HairlineDivider(axis: .horizontal)

            if let activeMap = mapStore.activeMap {
                HStack(spacing: 0) {
                    canvasArea(map: activeMap)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let openNode = mapStore.openNoteNode, openNode.noteBinding.isBound {
                        HairlineDivider(axis: .vertical)
                        TopologyBoundNoteSplitPane(
                            appState: appState,
                            mapStore: mapStore,
                            node: openNode,
                            previewCommandController: previewCommandController
                        )
                        .frame(minWidth: 340, idealWidth: 430, maxWidth: 520)
                    }
                }
            } else {
                emptyMapState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
        .sheet(isPresented: $mapStore.isCodeDrawerPresented) {
            TopologyCodeStudioSheet(mapStore: mapStore)
        }
        .onChange(of: mapStore.activeMapId) { _, _ in
            editingNodeTitleId = nil
            editingEdgeLabelId = nil
            DispatchQueue.main.async {
                fitCanvasToContent()
            }
        }
        .onChange(of: mapStore.selectedEdgeId) { oldEdgeId, newEdgeId in
            if edgeLabelDirty, let oldEdgeId,
               let oldEdge = mapStore.activeMap?.edges.first(where: { $0.id == oldEdgeId }) {
                let trimmed = edgeLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed != oldEdge.label {
                    mapStore.updateEdgeLabel(edgeId: oldEdgeId, label: trimmed)
                }
            }
            edgeLabelDirty = false
            if let newEdgeId, let edge = mapStore.activeMap?.edges.first(where: { $0.id == newEdgeId }) {
                edgeLabelDraft = edge.label
            } else {
                editingEdgeLabelId = nil
                edgeLabelDraft = ""
            }
        }
        .onChange(of: mapStore.openNoteNodeId) { _, _ in
            if let openNode = mapStore.openNoteNode, case .linkedNote(let noteId) = openNode.noteBinding {
                onPreviewNoteChanged?(noteId)
            } else {
                onPreviewNoteChanged?(nil)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                fitCanvasToContent()
            }
        }
        .onDisappear {
            mapStore.flushPendingDetachedNoteSaves()
        }
    }

    // MARK: - Minimal Header Bar (42pt)

    private var headerBar: some View {
        let accent = sidebarStore.accessibleAccentColor
        let activeMap = mapStore.activeMap

        return HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)

            Text(activeMap?.title ?? L10n.t("图谱", "Map"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)

            if let activeMap {
                Text(L10n.t(
                    "\(activeMap.nodes.count) 节点 · \(activeMap.edges.count) 连线",
                    "\(activeMap.nodes.count) \(activeMap.nodes.count == 1 ? "node" : "nodes") · \(activeMap.edges.count) \(activeMap.edges.count == 1 ? "edge" : "edges")"
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if activeMap != nil {
                Button {
                    isCreateNodePopoverPresented = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(L10n.t("新建节点", "New Node"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .popover(isPresented: $isCreateNodePopoverPresented, arrowEdge: .bottom) {
                    CreateTopologyNodePopover(
                        appState: appState,
                        accentColor: accent
                    ) { title, binding, colorHex in
                        let center = viewportCenterWorldPoint()
                        let count = mapStore.activeMap?.nodes.count ?? 0
                        let jitterX = Double(count % 4) * 24
                        let jitterY = Double((count / 4) % 3) * 20
                        _ = mapStore.addNode(
                            title: title,
                            at: CGPoint(x: center.x + jitterX, y: center.y + jitterY),
                            colorHex: colorHex,
                            binding: binding,
                            openNoteIfBound: true
                        )
                        isCreateNodePopoverPresented = false
                    } onCancel: {
                        isCreateNodePopoverPresented = false
                    }
                }
                .help(L10n.t("新建节点并选择笔记绑定方式", "Create node and choose note binding"))

                TopBarIconButton(
                    systemImage: "rectangle.3.group",
                    tooltip: L10n.t("自动整理布局", "Auto Layout")
                ) {
                    mapStore.autoLayoutActiveMap()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                        fitCanvasToContent()
                    }
                }

                TopBarIconButton(
                    systemImage: "arrow.up.left.and.down.right.magnifyingglass",
                    tooltip: L10n.t("适应画布", "Fit to View")
                ) {
                    fitCanvasToContent()
                }

                Button {
                    mapStore.isCodeDrawerPresented = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L10n.t("代码", "Code"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("导出拓扑代码或根据代码渲染图谱", "Export topology code or render map from code"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(AppleNotesTheme.editorBackground)
    }

    private var emptyMapState: some View {
        VStack(spacing: 14) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
            Text(L10n.t("暂无图谱", "No Map Selected"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.primaryText)
            Button {
                _ = mapStore.createMap(title: L10n.t("未命名图谱", "Untitled Map"))
            } label: {
                Label(L10n.t("新建图谱", "Create Map"), systemImage: "plus")
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(sidebarStore.accentColor, in: Capsule())
                    .foregroundStyle(Color.black.opacity(0.85))
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 120Hz Interactive Canvas Area

    private func effectiveWorldPos(for node: TopologyNode) -> CGPoint {
        if draggingNodeId == node.id {
            return CGPoint(
                x: node.x + Double(liveNodeDragDelta.width / max(0.01, zoomScale)),
                y: node.y + Double(liveNodeDragDelta.height / max(0.01, zoomScale))
            )
        }
        return CGPoint(x: node.x, y: node.y)
    }

    private func canvasArea(map: TopologyMapDocument) -> some View {
        let nodesById = Dictionary(uniqueKeysWithValues: map.nodes.map { ($0.id, $0) })

        return GeometryReader { geo in
            let size = geo.size
            ZStack {
                // 1. Batched Dot Grid + Directed Bezier Edges Layer (120Hz zero-allocation!)
                Canvas { context, canvasSize in
                    drawBatchedDotGrid(context: &context, size: canvasSize)
                    drawEdges(context: &context, map: map, nodesById: nodesById)
                    drawLiveConnectionPreview(context: &context, nodesById: nodesById)
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture(count: 2)
                        .onEnded { value in
                            commitInlineEdits()
                            // Double-click ANYWHERE on an edge -> edit its label inline!
                            if let hitEdge = hitTestEdge(atScreenPoint: value.location, map: map, nodesById: nodesById) {
                                mapStore.selectedEdgeId = hitEdge.id
                                beginEdgeLabelRename(edge: hitEdge)
                                return
                            }
                            // Double-click empty canvas -> create a new node right there!
                            let world = screenToWorld(value.location)
                            if let created = mapStore.addNode(
                                title: L10n.t("新节点", "New Node"),
                                at: world,
                                binding: .unbound
                            ) {
                                beginNodeTitleRename(node: created)
                            }
                        }
                )
                .simultaneousGesture(
                    SpatialTapGesture(count: 1)
                        .onEnded { value in
                            commitInlineEdits()
                            // Single-click ANYWHERE along an edge curve -> select edge!
                            if let hitEdge = hitTestEdge(atScreenPoint: value.location, map: map, nodesById: nodesById) {
                                mapStore.selectedEdgeId = hitEdge.id
                                return
                            }
                            mapStore.selectedNodeId = nil
                            mapStore.selectedEdgeId = nil
                        }
                )
                .gesture(
                    DragGesture(minimumDistance: 3)
                        .onChanged { value in
                            if basePanOffset == nil {
                                basePanOffset = panOffset
                            }
                            let base = basePanOffset ?? .zero
                            panOffset = CGSize(
                                width: base.width + value.translation.width,
                                height: base.height + value.translation.height
                            )
                        }
                        .onEnded { _ in
                            basePanOffset = nil
                        }
                )
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            if baseZoomScale == nil {
                                baseZoomScale = zoomScale
                            }
                            let base = baseZoomScale ?? 1.0
                            zoomScale = min(2.2, max(0.35, base * value))
                        }
                        .onEnded { _ in
                            baseZoomScale = nil
                        }
                )

                // 2. Edge Labels (Only rendered for labeled edges or edge currently being renamed inline!)
                ForEach(map.edges) { edge in
                    let hasLabel = !edge.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if (hasLabel || editingEdgeLabelId == edge.id),
                       let src = nodesById[edge.sourceNodeId],
                       let dst = nodesById[edge.targetNodeId] {
                        edgeLabelView(edge: edge, source: src, target: dst)
                    }
                }

                // 3. Lightweight Interactive Node Cards
                ForEach(map.nodes) { node in
                    nodeCardView(node: node, map: map)
                }

                // 4. Empty Canvas Hint
                if map.nodes.isEmpty {
                    VStack(spacing: 6) {
                        Text(L10n.t("双击画布新建节点 · 点击节点右侧圆点拖拽连线", "Double-click canvas to add a node · Drag the right handle to connect"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                        Text(L10n.t("单击连线选中并修改样式 · 双击连线编辑标签", "Click any line to style or reverse · Double-click a line to label it"))
                            .font(.system(size: 12))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .allowsHitTesting(false)
                }

                // 5. Floating Selection Action Bar (Bottom-Center)
                VStack {
                    Spacer()
                    if let selectedNode = mapStore.selectedNode {
                        selectedNodeActionBar(node: selectedNode)
                            .padding(.bottom, 16)
                    } else if let selectedEdge = mapStore.selectedEdge {
                        selectedEdgeActionBar(edge: selectedEdge)
                            .padding(.bottom, 16)
                    }
                }

                // 6. Subtle Zoom Controls
                VStack {
                    if mapStore.openNoteNodeId == nil {
                        Spacer()
                    }
                    HStack {
                        zoomControlsPill
                            .padding(.leading, 14)
                            .padding(.vertical, 14)
                        Spacer()
                    }
                    if mapStore.openNoteNodeId != nil {
                        Spacer()
                    }
                }
            }
            .clipped()
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.delete) {
                guard editingNodeTitleId == nil && editingEdgeLabelId == nil else { return .ignored }
                if let nodeId = mapStore.selectedNodeId {
                    mapStore.deleteNode(nodeId: nodeId)
                    return .handled
                }
                if let edgeId = mapStore.selectedEdgeId {
                    mapStore.deleteEdge(edgeId: edgeId)
                    return .handled
                }
                return .ignored
            }
            .onAppear {
                canvasViewportSize = size
            }
            .onChange(of: size) { _, newSize in
                canvasViewportSize = newSize
            }
        }
    }

    // MARK: - Coordinate Helpers

    private func worldToScreen(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: point.x * zoomScale + panOffset.width,
            y: point.y * zoomScale + panOffset.height
        )
    }

    private func screenToWorld(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: (point.x - panOffset.width) / max(0.01, zoomScale),
            y: (point.y - panOffset.height) / max(0.01, zoomScale)
        )
    }

    private func viewportCenterWorldPoint() -> CGPoint {
        screenToWorld(CGPoint(x: canvasViewportSize.width / 2, y: canvasViewportSize.height / 2))
    }

    private func fitCanvasToContent() {
        guard let map = mapStore.activeMap, !map.nodes.isEmpty else {
            panOffset = .zero
            zoomScale = 1.0
            return
        }
        let minX = map.nodes.map(\.x).min() ?? 0
        let maxX = map.nodes.map(\.x).max() ?? 0
        let minY = map.nodes.map(\.y).min() ?? 0
        let maxY = map.nodes.map(\.y).max() ?? 0

        let contentW = max(240, (maxX - minX) + Double(nodeCardWidth) + 120)
        let contentH = max(180, (maxY - minY) + 180)
        let availW = max(320, canvasViewportSize.width - 80)
        let availH = max(260, canvasViewportSize.height - 100)

        let targetScale = min(1.05, max(0.45, min(availW / contentW, availH / contentH)))
        let centerX = (minX + maxX) / 2.0
        let centerY = (minY + maxY) / 2.0

        zoomScale = targetScale
        panOffset = CGSize(
            width: canvasViewportSize.width / 2.0 - centerX * targetScale,
            height: canvasViewportSize.height / 2.0 - centerY * targetScale
        )
    }

    // MARK: - 120Hz Batched Dot Grid & Bezier Curve Geometry

    private func drawBatchedDotGrid(context: inout GraphicsContext, size: CGSize) {
        let spacing = max(20, 28 * zoomScale)
        let offsetX = panOffset.width.truncatingRemainder(dividingBy: spacing)
        let offsetY = panOffset.height.truncatingRemainder(dividingBy: spacing)
        let startX = offsetX < 0 ? offsetX + spacing : offsetX
        let startY = offsetY < 0 ? offsetY + spacing : offsetY

        // Single batched Path instead of 2,500 individual context.fill calls!
        var gridPath = Path()
        var x = startX
        while x < size.width {
            var y = startY
            while y < size.height {
                gridPath.addRect(CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
                y += spacing
            }
            x += spacing
        }
        context.fill(gridPath, with: .color(Color.primary.opacity(0.095)))
    }

    private struct EdgeBezierGeometry {
        let p1: CGPoint
        let c1: CGPoint
        let c2: CGPoint
        let p2: CGPoint

        func point(at t: CGFloat) -> CGPoint {
            let u = 1 - t
            let tt = t * t
            let uu = u * u
            let uuu = uu * u
            let ttt = tt * t
            let x = uuu * p1.x + 3 * uu * t * c1.x + 3 * u * tt * c2.x + ttt * p2.x
            let y = uuu * p1.y + 3 * uu * t * c1.y + 3 * u * tt * c2.y + ttt * p2.y
            return CGPoint(x: x, y: y)
        }

        var midpoint: CGPoint { point(at: 0.5) }
    }

    private func bezierGeometry(from startCenter: CGPoint, to endCenter: CGPoint, clipEnd: Bool = true) -> EdgeBezierGeometry {
        let halfW = (nodeCardWidth * zoomScale) / 2.0 + 3
        let halfH = (nodeCardMinHeight * zoomScale) / 2.0 + 5
        let dx = endCenter.x - startCenter.x
        let dy = endCenter.y - startCenter.y

        func boundaryPoint(center: CGPoint, vx: CGFloat, vy: CGFloat) -> CGPoint {
            guard abs(vx) > 0.5 || abs(vy) > 0.5 else { return center }
            let tx = abs(vx) > 0.001 ? halfW / abs(vx) : .greatestFiniteMagnitude
            let ty = abs(vy) > 0.001 ? halfH / abs(vy) : .greatestFiniteMagnitude
            let t = min(tx, ty)
            return CGPoint(x: center.x + vx * t, y: center.y + vy * t)
        }

        let p1 = boundaryPoint(center: startCenter, vx: dx, vy: dy)
        let p2 = clipEnd ? boundaryPoint(center: endCenter, vx: -dx, vy: -dy) : endCenter
        let dist = hypot(p2.x - p1.x, p2.y - p1.y)
        let ctrl = min(90 * zoomScale, max(24 * zoomScale, dist * 0.28))

        let c1: CGPoint
        let c2: CGPoint
        if abs(p2.x - p1.x) >= abs(p2.y - p1.y) {
            let sign: CGFloat = (p2.x - p1.x) >= 0 ? 1 : -1
            c1 = CGPoint(x: p1.x + sign * ctrl, y: p1.y)
            c2 = CGPoint(x: p2.x - sign * ctrl, y: p2.y)
        } else {
            let sign: CGFloat = (p2.y - p1.y) >= 0 ? 1 : -1
            c1 = CGPoint(x: p1.x, y: p1.y + sign * ctrl)
            c2 = CGPoint(x: p2.x, y: p2.y - sign * ctrl)
        }
        return EdgeBezierGeometry(p1: p1, c1: c1, c2: c2, p2: p2)
    }

    private func hitTestEdge(atScreenPoint pt: CGPoint, map: TopologyMapDocument, nodesById: [UUID: TopologyNode]) -> TopologyEdge? {
        let hitThreshold: CGFloat = 13.0
        var bestEdge: TopologyEdge? = nil
        var bestDist = hitThreshold

        for edge in map.edges {
            guard let src = nodesById[edge.sourceNodeId],
                  let dst = nodesById[edge.targetNodeId] else { continue }
            let g = bezierGeometry(
                from: worldToScreen(effectiveWorldPos(for: src)),
                to: worldToScreen(effectiveWorldPos(for: dst))
            )
            // Sample 16 segments along the cubic Bezier curve for exact full-curve hit-testing
            var prev = g.p1
            for step in 1...16 {
                let curr = g.point(at: CGFloat(step) / 16.0)
                let d = distanceFromPoint(pt, toSegmentStart: prev, end: curr)
                if d < bestDist {
                    bestDist = d
                    bestEdge = edge
                }
                prev = curr
            }
        }
        return bestEdge
    }

    private func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 0.001 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    private func drawEdges(context: inout GraphicsContext, map: TopologyMapDocument, nodesById: [UUID: TopologyNode]) {
        let accent = sidebarStore.accessibleAccentColor
        for edge in map.edges {
            guard let src = nodesById[edge.sourceNodeId],
                  let dst = nodesById[edge.targetNodeId] else { continue }
            let isSelected = mapStore.selectedEdgeId == edge.id
            let g = bezierGeometry(
                from: worldToScreen(effectiveWorldPos(for: src)),
                to: worldToScreen(effectiveWorldPos(for: dst))
            )
            let baseColor: Color = {
                if isSelected { return accent }
                if let hex = edge.colorHex, !hex.isEmpty { return Color(hex: hex) }
                return Color.secondary.opacity(0.58)
            }()

            drawBezierEdge(
                context: &context,
                geometry: g,
                color: baseColor,
                lineWidth: isSelected ? 2.5 : 1.7,
                dashed: edge.style == .dashed,
                arrowStyle: edge.arrowStyle
            )
        }
    }

    private func drawLiveConnectionPreview(context: inout GraphicsContext, nodesById: [UUID: TopologyNode]) {
        guard let srcId = connectingFromNodeId, let src = nodesById[srcId] else { return }
        let start = worldToScreen(effectiveWorldPos(for: src))
        let end = worldToScreen(connectionCursorWorld)
        let g = bezierGeometry(from: start, to: end, clipEnd: false)
        drawBezierEdge(
            context: &context,
            geometry: g,
            color: sidebarStore.accessibleAccentColor,
            lineWidth: 2.2,
            dashed: true,
            arrowStyle: .directed
        )
    }

    private func drawBezierEdge(
        context: inout GraphicsContext,
        geometry g: EdgeBezierGeometry,
        color: Color,
        lineWidth: CGFloat,
        dashed: Bool,
        arrowStyle: TopologyEdgeArrowStyle
    ) {
        guard hypot(g.p2.x - g.p1.x, g.p2.y - g.p1.y) > 6 else { return }
        var path = Path()
        path.move(to: g.p1)
        path.addCurve(to: g.p2, control1: g.c1, control2: g.c2)

        let stroke = dashed
            ? StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [6, 4])
            : StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        context.stroke(path, with: .color(color), style: stroke)

        if arrowStyle == .directed || arrowStyle == .bidirectional {
            drawArrowHead(context: &context, tip: g.p2, from: g.c2, color: color)
        }
        if arrowStyle == .bidirectional {
            drawArrowHead(context: &context, tip: g.p1, from: g.c1, color: color)
        }
    }

    private func drawArrowHead(context: inout GraphicsContext, tip: CGPoint, from tail: CGPoint, color: Color) {
        let angle = atan2(tip.y - tail.y, tip.x - tail.x)
        let len = max(8, 10 * zoomScale)
        let spread: CGFloat = .pi / 6.5
        var arrow = Path()
        arrow.move(to: tip)
        arrow.addLine(to: CGPoint(x: tip.x - len * cos(angle - spread), y: tip.y - len * sin(angle - spread)))
        arrow.addLine(to: CGPoint(x: tip.x - len * cos(angle + spread), y: tip.y - len * sin(angle + spread)))
        arrow.closeSubpath()
        context.fill(arrow, with: .color(color))
    }

    // MARK: - Edge Midpoint Label (Click to Select, Double-Click to Edit Inline)

    private func edgeLabelView(edge: TopologyEdge, source: TopologyNode, target: TopologyNode) -> some View {
        let g = bezierGeometry(
            from: worldToScreen(effectiveWorldPos(for: source)),
            to: worldToScreen(effectiveWorldPos(for: target))
        )
        let isSelected = mapStore.selectedEdgeId == edge.id
        let isEditing = editingEdgeLabelId == edge.id
        let accent = sidebarStore.accessibleAccentColor

        return Group {
            if isEditing {
                TextField(L10n.t("输入连线标签…", "Edge label…"), text: $edgeLabelDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: max(11, 11.5 * zoomScale), weight: .medium))
                    .frame(minWidth: 70, maxWidth: 160)
                    .focused($isEdgeLabelFieldFocused)
                    .onSubmit { commitEdgeLabelRename() }
                    .onExitCommand { cancelEdgeLabelRename() }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(AppleNotesTheme.editorBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(accent, lineWidth: 1.4))
            } else {
                Text(edge.label)
                    .font(.system(size: max(10, 11 * zoomScale), weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accent : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(AppleNotesTheme.editorBackground.opacity(0.96), in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(isSelected ? accent : AppleNotesTheme.hairlineDivider, lineWidth: isSelected ? 1.2 : 0.75)
                    )
                    .aexusPointingHand()
                    .onTapGesture(count: 2) {
                        mapStore.selectedEdgeId = edge.id
                        beginEdgeLabelRename(edge: edge)
                    }
                    .onTapGesture(count: 1) {
                        commitInlineEdits()
                        mapStore.selectedEdgeId = edge.id
                    }
            }
        }
        .position(g.midpoint)
    }

    // MARK: - Lean Interactive Node Card (Single Sleek Connector Dot!)

    private func nodeCardView(node: TopologyNode, map: TopologyMapDocument) -> some View {
        let screenPos = worldToScreen(effectiveWorldPos(for: node))
        let isSelected = mapStore.selectedNodeId == node.id
        let isTargetHovered = hoveredConnectionTargetId == node.id
        let isHovered = hoveredNodeId == node.id
        let isEditingTitle = editingNodeTitleId == node.id
        let showConnector = isHovered || isSelected || connectingFromNodeId == node.id
        let accent = sidebarStore.accessibleAccentColor
        let dotColor = node.colorHex.map { Color(hex: $0) }

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                }

                if isEditingTitle {
                    TextField("", text: $nodeTitleDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .focused($isNodeTitleFieldFocused)
                        .onSubmit { commitNodeTitleRename() }
                        .onExitCommand { cancelNodeTitleRename() }
                } else {
                    Text(node.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)
            }

            if node.noteBinding.isBound {
                nodeBindingPill(node: node)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: nodeCardWidth, alignment: .leading)
        .frame(minHeight: nodeCardMinHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppleNotesTheme.editorBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isTargetHovered
                        ? Color.green
                        : (isSelected ? accent : AppleNotesTheme.hairlineDivider),
                    lineWidth: (isSelected || isTargetHovered) ? 1.8 : 1
                )
        )
        // Single sleek connector button on right edge (ZERO 4-handle clutter!)
        .overlay(alignment: .trailing) {
            if showConnector {
                singleConnectorHandle(node: node, map: map)
                    .offset(x: 11)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(count: 2) {
            beginNodeTitleRename(node: node)
        }
        .onTapGesture(count: 1) {
            if editingNodeTitleId != nil && editingNodeTitleId != node.id {
                commitNodeTitleRename()
            }
            editingEdgeLabelId = nil
            mapStore.selectedNodeId = node.id
        }
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { value in
                    if draggingNodeId != node.id {
                        draggingNodeId = node.id
                        mapStore.selectedNodeId = node.id
                    }
                    // Pure local @State update -> 120Hz silky smooth, ZERO store mutations!
                    liveNodeDragDelta = value.translation
                }
                .onEnded { value in
                    let finalX = node.x + Double(value.translation.width / max(0.01, zoomScale))
                    let finalY = node.y + Double(value.translation.height / max(0.01, zoomScale))
                    draggingNodeId = nil
                    liveNodeDragDelta = .zero
                    mapStore.updateNodePosition(nodeId: node.id, x: finalX, y: finalY, commit: true)
                }
        )
        .contextMenu {
            nodeContextMenu(node: node)
        }
        .scaleEffect(zoomScale)
        .position(screenPos)
        .onHover { hovering in
            if hovering {
                hoveredNodeId = node.id
            } else if hoveredNodeId == node.id {
                hoveredNodeId = nil
            }
        }
    }

    /// Single clean connector handle: drag onto another node to connect, or drop on empty canvas to spawn a connected node!
    private func singleConnectorHandle(node: TopologyNode, map: TopologyMapDocument) -> some View {
        let accent = sidebarStore.accessibleAccentColor
        return ZStack {
            Circle()
                .fill(accent)
                .frame(width: 18, height: 18)
            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color.white)
        }
        .aexusPointingHand()
        .help(L10n.t("拖到其他节点连线，或拖到空白处新建连接节点", "Drag to connect to another node, or drop on canvas to spawn a connected node"))
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    let startWorld = CGPoint(x: node.x + Double(nodeCardWidth) / 2 + 11, y: node.y)
                    if connectingFromNodeId == nil {
                        connectingFromNodeId = node.id
                    }
                    let cursorWorld = CGPoint(
                        x: startWorld.x + Double(value.translation.width),
                        y: startWorld.y + Double(value.translation.height)
                    )
                    connectionCursorWorld = cursorWorld
                    hoveredConnectionTargetId = hitTestNode(atWorldPoint: cursorWorld, in: map, excluding: node.id)?.id
                }
                .onEnded { value in
                    if let srcId = connectingFromNodeId {
                        if let targetId = hoveredConnectionTargetId {
                            _ = mapStore.connectNodes(sourceId: srcId, targetId: targetId)
                        } else if hypot(value.translation.width, value.translation.height) > 54 {
                            // Dragged onto empty canvas -> spawn a new connected node right there!
                            if let created = mapStore.addNode(
                                title: L10n.t("新节点", "New Node"),
                                at: connectionCursorWorld,
                                binding: .unbound,
                                connectFrom: srcId
                            ) {
                                beginNodeTitleRename(node: created)
                            }
                        }
                    }
                    connectingFromNodeId = nil
                    hoveredConnectionTargetId = nil
                }
        )
    }

    private func hitTestNode(atWorldPoint point: CGPoint, in map: TopologyMapDocument, excluding: UUID) -> TopologyNode? {
        let halfW = Double(nodeCardWidth) / 2.0 + 18
        let halfH = Double(nodeCardMinHeight) / 2.0 + 24
        for candidate in map.nodes where candidate.id != excluding {
            if abs(point.x - candidate.x) <= halfW && abs(point.y - candidate.y) <= halfH {
                return candidate
            }
        }
        return nil
    }

    private func nodeBindingPill(node: TopologyNode) -> some View {
        let isOpen = mapStore.openNoteNodeId == node.id
        let isDetached = node.noteBinding.detachedMapNoteId != nil
        let tint: Color = isDetached ? Color.purple : sidebarStore.accessibleAccentColor

        let labelText: String = {
            switch node.noteBinding {
            case .none:
                return ""
            case .linkedNote(let noteId):
                let title = appState.persistedReferenceNoteSummary(for: noteId)?.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return (title?.isEmpty == false) ? title! : L10n.t("Notes 笔记", "Linked Note")
            case .detachedMapNote(let mapNoteId):
                let title = mapStore.detachedNote(for: mapNoteId)?.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return (title?.isEmpty == false) ? title! : L10n.t("独立笔记", "Map Note")
            }
        }()

        return Button {
            mapStore.selectedNodeId = node.id
            if isOpen {
                mapStore.closeNotePane()
            } else {
                mapStore.openBoundNote(forNode: node.id)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isDetached ? "doc.plaintext" : "doc.text")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(labelText)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(isOpen ? Color.white : tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(isOpen ? tint : tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
    }

    @ViewBuilder
    private func nodeContextMenu(node: TopologyNode) -> some View {
        Button(L10n.t("重命名节点", "Rename Node"), systemImage: "pencil") {
            beginNodeTitleRename(node: node)
        }
        if node.noteBinding.isBound {
            Button(L10n.t("打开绑定笔记", "Open Bound Note"), systemImage: "doc.text") {
                mapStore.openBoundNote(forNode: node.id)
            }
            Button(L10n.t("解除笔记绑定", "Unbind Note"), systemImage: "link.badge.minus") {
                mapStore.unbindNote(fromNode: node.id)
            }
        } else {
            Button(L10n.t("创建独立 Map 笔记（与 Notes 解耦）", "Create Decoupled Map Note"), systemImage: "doc.plaintext") {
                mapStore.createAndBindDecoupledMapNote(forNode: node.id)
            }
            Button(L10n.t("在 Notes 中新建笔记并绑定", "Create & Bind Note in Notes"), systemImage: "doc.badge.plus") {
                mapStore.createAndBindNotesPageNote(forNode: node.id)
            }
            Button(L10n.t("绑定已有 Notes 笔记…", "Bind Existing Note…"), systemImage: "link") {
                mapStore.selectedNodeId = node.id
                isBindPopoverPresented = true
            }
        }
        Divider()
        Button(L10n.t("删除节点", "Delete Node"), systemImage: "trash", role: .destructive) {
            mapStore.deleteNode(nodeId: node.id)
        }
    }

    // MARK: - Floating Selection Action Bars (Node & Rich Edge Editor)

    private func selectedNodeActionBar(node: TopologyNode) -> some View {
        let accent = sidebarStore.accessibleAccentColor
        return HStack(spacing: 8) {
            if node.noteBinding.isBound {
                Button {
                    if mapStore.openNoteNodeId == node.id {
                        mapStore.closeNotePane()
                    } else {
                        mapStore.openBoundNote(forNode: node.id)
                    }
                } label: {
                    Label(
                        mapStore.openNoteNodeId == node.id ? L10n.t("收起笔记", "Close Note") : L10n.t("打开笔记", "Open Note"),
                        systemImage: node.noteBinding.detachedMapNoteId != nil ? "doc.plaintext" : "doc.text"
                    )
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
            }

            Button {
                isBindPopoverPresented = true
            } label: {
                Label(
                    node.noteBinding.isBound ? L10n.t("更改绑定", "Binding") : L10n.t("绑定笔记", "Bind Note"),
                    systemImage: "link"
                )
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(AppleNotesTheme.secondarySurface, in: Capsule())
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .popover(isPresented: $isBindPopoverPresented, arrowEdge: .top) {
                BindNodeNotePopover(
                    appState: appState,
                    mapStore: mapStore,
                    node: node,
                    accentColor: accent,
                    onDismiss: { isBindPopoverPresented = false }
                )
            }

            Button {
                isColorPopoverPresented = true
            } label: {
                Circle()
                    .fill(node.colorHex.map { Color(hex: $0) } ?? AppleNotesTheme.tertiaryText)
                    .frame(width: 14, height: 14)
                    .padding(5)
                    .background(AppleNotesTheme.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("节点颜色", "Node Color"))
            .popover(isPresented: $isColorPopoverPresented, arrowEdge: .top) {
                colorPickerDotsPopover { hex in
                    mapStore.updateNodeColor(nodeId: node.id, colorHex: hex)
                    isColorPopoverPresented = false
                }
            }

            Button {
                beginNodeTitleRename(node: node)
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("重命名", "Rename"))

            HairlineDivider(axis: .vertical).frame(height: 16)

            Button {
                mapStore.deleteNode(nodeId: node.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.red.opacity(0.85))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("删除节点", "Delete Node"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75))
    }

    private func selectedEdgeActionBar(edge: TopologyEdge) -> some View {
        let arrowIcon: String = {
            switch edge.arrowStyle {
            case .directed: return "arrow.right"
            case .bidirectional: return "arrow.left.and.right"
            case .undirected: return "minus"
            }
        }()

        return HStack(spacing: 8) {
            TextField(
                L10n.t("输入连线说明…", "Edge label…"),
                text: Binding(
                    get: { edgeLabelDraft },
                    set: { newValue in
                        edgeLabelDraft = newValue
                        edgeLabelDirty = true
                    }
                )
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .frame(width: 136)
            .onAppear {
                edgeLabelDraft = edge.label
                edgeLabelDirty = false
            }
            .onSubmit {
                let trimmed = edgeLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                edgeLabelDirty = false
                if trimmed != edge.label {
                    mapStore.updateEdgeLabel(edgeId: edge.id, label: trimmed)
                }
            }

            HairlineDivider(axis: .vertical).frame(height: 16)

            // Reverse Direction
            Button {
                mapStore.reverseEdge(edgeId: edge.id)
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .frame(width: 26, height: 24)
                    .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("反转连线方向", "Reverse Direction"))

            // Cycle Arrow Style (Directed -> Bidirectional -> Undirected)
            Button {
                let next: TopologyEdgeArrowStyle = {
                    switch edge.arrowStyle {
                    case .directed: return .bidirectional
                    case .bidirectional: return .undirected
                    case .undirected: return .directed
                    }
                }()
                mapStore.updateEdgeArrowStyle(edgeId: edge.id, arrowStyle: next)
            } label: {
                Image(systemName: arrowIcon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .frame(width: 26, height: 24)
                    .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("切换箭头样式（单向 / 双向 / 无箭头）", "Cycle arrow style (Directed / Bidirectional / Line)"))

            // Toggle Solid / Dashed
            Button {
                mapStore.updateEdgeStyle(edgeId: edge.id, style: edge.style == .solid ? .dashed : .solid)
            } label: {
                Text(edge.style == .solid ? L10n.t("实线", "Solid") : L10n.t("虚线", "Dashed"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .padding(.horizontal, 7)
                    .frame(height: 24)
                    .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("切换实线 / 虚线", "Toggle Solid / Dashed"))

            // Edge Color
            Button {
                isEdgeColorPopoverPresented = true
            } label: {
                Circle()
                    .fill(edge.colorHex.map { Color(hex: $0) } ?? AppleNotesTheme.tertiaryText)
                    .frame(width: 13, height: 13)
                    .padding(5)
                    .background(AppleNotesTheme.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("连线颜色", "Edge Color"))
            .popover(isPresented: $isEdgeColorPopoverPresented, arrowEdge: .top) {
                colorPickerDotsPopover { hex in
                    mapStore.updateEdgeColor(edgeId: edge.id, colorHex: hex)
                    isEdgeColorPopoverPresented = false
                }
            }

            HairlineDivider(axis: .vertical).frame(height: 16)

            Button {
                mapStore.deleteEdge(edgeId: edge.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.red.opacity(0.85))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("删除连线", "Delete Edge"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75))
    }

    private func colorPickerDotsPopover(onSelect: @escaping (String?) -> Void) -> some View {
        HStack(spacing: 8) {
            Button {
                onSelect(nil)
            } label: {
                Image(systemName: "circle.slash")
                    .font(.system(size: 14))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
            .buttonStyle(.plain)
            .aexusPointingHand()

            ForEach(Self.colorPalette, id: \.hex) { item in
                Button {
                    onSelect(item.hex)
                } label: {
                    Circle()
                        .fill(Color(hex: item.hex))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
            }
        }
        .padding(10)
    }

    private var zoomControlsPill: some View {
        HStack(spacing: 2) {
            Button {
                zoomScale = max(0.35, zoomScale - 0.15)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .aexusPointingHand()

            Text("\(Int((zoomScale * 100).rounded()))%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .frame(minWidth: 38)
                .onTapGesture {
                    fitCanvasToContent()
                }

            Button {
                zoomScale = min(2.2, zoomScale + 0.15)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
        }
        .foregroundStyle(AppleNotesTheme.secondaryText)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75))
    }

    // MARK: - Inline Rename Helpers

    private func commitInlineEdits() {
        commitNodeTitleRename()
        commitEdgeLabelRename()
    }

    private func beginNodeTitleRename(node: TopologyNode) {
        editingEdgeLabelId = nil
        editingNodeTitleId = node.id
        nodeTitleDraft = node.title
        DispatchQueue.main.async {
            isNodeTitleFieldFocused = true
        }
    }

    private func commitNodeTitleRename() {
        guard let id = editingNodeTitleId else { return }
        let draft = nodeTitleDraft
        editingNodeTitleId = nil
        isNodeTitleFieldFocused = false
        mapStore.updateNodeTitle(nodeId: id, title: draft)
    }

    private func cancelNodeTitleRename() {
        editingNodeTitleId = nil
        isNodeTitleFieldFocused = false
    }

    private func beginEdgeLabelRename(edge: TopologyEdge) {
        editingNodeTitleId = nil
        editingEdgeLabelId = edge.id
        edgeLabelDraft = edge.label
        DispatchQueue.main.async {
            isEdgeLabelFieldFocused = true
        }
    }

    private func commitEdgeLabelRename() {
        guard let id = editingEdgeLabelId else { return }
        let draft = edgeLabelDraft
        editingEdgeLabelId = nil
        isEdgeLabelFieldFocused = false
        mapStore.updateEdgeLabel(edgeId: id, label: draft)
    }

    private func cancelEdgeLabelRename() {
        editingEdgeLabelId = nil
        isEdgeLabelFieldFocused = false
    }
}

// MARK: - Create Node Popover (4 Binding Modes)

private struct CreateTopologyNodePopover: View {
    let appState: AppState
    let accentColor: Color
    let onCreate: (String, TopologyNodeCreationBinding, String?) -> Void
    let onCancel: () -> Void

    private enum ModeChoice: String, CaseIterable, Identifiable {
        case unbound, decoupledMapNote, newNotesPageNote, existingNote
        var id: String { rawValue }
    }

    @State private var title: String = ""
    @State private var mode: ModeChoice = .unbound
    @State private var selectedExistingNoteId: UUID? = nil
    @State private var noteSearch: String = ""
    @FocusState private var isTitleFocused: Bool

    private var filteredNotes: [AexusCore.NoteSummary] {
        let all = appState.activeNoteSummaries.filter { !$0.isDeleted }
        let q = noteSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Array(all.prefix(30)) }
        return Array(all.filter { $0.title.localizedStandardContains(q) }.prefix(30))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.t("新建节点", "New Node"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.primaryText)

            TextField(L10n.t("节点标题…", "Node title…"), text: $title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($isTitleFocused)
                .onSubmit { submit() }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("笔记绑定方式", "Note Binding"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)

                modeOptionRow(.unbound, icon: "circle", title: L10n.t("不绑定笔记", "No Note"), subtitle: L10n.t("纯拓扑节点，稍后也可随时绑定", "Plain node, can bind later anytime"))
                modeOptionRow(.decoupledMapNote, icon: "doc.plaintext", title: L10n.t("新建独立 Map 笔记（完全解耦）", "New Decoupled Map Note"), subtitle: L10n.t("由 Map 独立管理，不出现在 Notes 页面", "Owned by Map only, separate from Notes"))
                modeOptionRow(.newNotesPageNote, icon: "doc.badge.plus", title: L10n.t("在 Notes 页面新建笔记并绑定", "Create Note in Notes & Bind"), subtitle: L10n.t("同步创建一篇 Notes 笔记并关联到此节点", "Creates a Note in Notes and links it"))
                modeOptionRow(.existingNote, icon: "link", title: L10n.t("绑定已存在的 Notes 笔记", "Bind Existing Note"), subtitle: L10n.t("从现有 Notes 笔记库中选择", "Pick from your Notes library"))
            }

            if mode == .existingNote {
                VStack(spacing: 6) {
                    TextField(L10n.t("搜索已有笔记…", "Search existing notes…"), text: $noteSearch)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))

                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(filteredNotes) { note in
                                let isPicked = selectedExistingNoteId == note.id
                                Button {
                                    selectedExistingNoteId = note.id
                                    if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        title = note.title
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "doc.text")
                                            .font(.system(size: 11))
                                            .foregroundStyle(isPicked ? accentColor : AppleNotesTheme.secondaryText)
                                        Text(note.title.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : note.title)
                                            .font(.system(size: 12, weight: isPicked ? .semibold : .regular))
                                            .foregroundStyle(AppleNotesTheme.primaryText)
                                            .lineLimit(1)
                                        Spacer()
                                        if isPicked {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundStyle(accentColor)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(isPicked ? accentColor.opacity(0.14) : Color.clear))
                                }
                                .buttonStyle(.plain)
                                .aexusPointingHand()
                            }
                        }
                    }
                    .frame(height: 110)
                    .background(AppleNotesTheme.secondarySurface.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
                }
            }

            HStack {
                Button(L10n.t("取消", "Cancel"), action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
                Button(L10n.t("创建节点", "Create Node")) { submit() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(mode == .existingNote && selectedExistingNoteId == nil)
            }
        }
        .padding(14)
        .frame(width: 310)
        .onAppear { DispatchQueue.main.async { isTitleFocused = true } }
    }

    private func modeOptionRow(_ choice: ModeChoice, icon: String, title: String, subtitle: String) -> some View {
        let isSelected = mode == choice
        return Button { mode = choice } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isSelected ? accentColor : AppleNotesTheme.secondaryText)
                    .frame(width: 16, height: 18)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(isSelected ? accentColor.opacity(0.13) : AppleNotesTheme.secondarySurface.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isSelected ? accentColor.opacity(0.4) : Color.clear, lineWidth: 0.85))
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
    }

    private func submit() {
        let binding: TopologyNodeCreationBinding
        switch mode {
        case .unbound: binding = .unbound
        case .decoupledMapNote: binding = .newDecoupledMapNote
        case .newNotesPageNote: binding = .newNotesPageNote
        case .existingNote:
            guard let id = selectedExistingNoteId else { return }
            binding = .existingNote(id)
        }
        onCreate(title, binding, nil)
    }
}

// MARK: - Bind / Rebind Note Popover for Existing Node

private struct BindNodeNotePopover: View {
    let appState: AppState
    let mapStore: TopologyMapStore
    let node: TopologyNode
    let accentColor: Color
    let onDismiss: () -> Void

    @State private var search: String = ""

    private var filteredNotes: [AexusCore.NoteSummary] {
        let all = appState.activeNoteSummaries.filter { !$0.isDeleted }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Array(all.prefix(25)) }
        return Array(all.filter { $0.title.localizedStandardContains(q) }.prefix(25))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("节点笔记绑定", "Node Note Binding"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.primaryText)

            VStack(spacing: 6) {
                Button {
                    mapStore.createAndBindDecoupledMapNote(forNode: node.id, openImmediately: true)
                    onDismiss()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.plaintext").foregroundStyle(Color.purple)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.t("新建独立 Map 笔记（与 Notes 完全解耦）", "New Decoupled Map Note"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppleNotesTheme.primaryText)
                            Text(L10n.t("由当前 Map 管理，不影响 Notes 页面", "Managed by Map only, hidden from Notes"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(AppleNotesTheme.secondaryText)
                        }
                        Spacer()
                    }
                    .padding(8)
                    .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .aexusPointingHand()

                Button {
                    mapStore.createAndBindNotesPageNote(forNode: node.id, openImmediately: true)
                    onDismiss()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.badge.plus").foregroundStyle(accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L10n.t("在 Notes 中新建笔记并绑定", "Create & Bind Note in Notes"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppleNotesTheme.primaryText)
                            Text(L10n.t("在 Notes 页面生成新笔记并关联", "Creates a Note in Notes library"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(AppleNotesTheme.secondaryText)
                        }
                        Spacer()
                    }
                    .padding(8)
                    .background(accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
            }

            HairlineDivider(axis: .horizontal)

            Text(L10n.t("或绑定已存在的 Notes 笔记", "Or Bind an Existing Note"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)

            TextField(L10n.t("搜索 Notes 笔记…", "Search Notes…"), text: $search)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filteredNotes) { note in
                        let isCurrent = node.noteBinding.linkedNoteId == note.id
                        Button {
                            mapStore.bindExistingNote(noteId: note.id, toNode: node.id, openImmediately: true)
                            onDismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 11))
                                    .foregroundStyle(isCurrent ? accentColor : AppleNotesTheme.secondaryText)
                                Text(note.title.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : note.title)
                                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                                    .foregroundStyle(AppleNotesTheme.primaryText)
                                    .lineLimit(1)
                                Spacer()
                                if isCurrent {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(accentColor)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(isCurrent ? accentColor.opacity(0.14) : Color.clear))
                        }
                        .buttonStyle(.plain)
                        .aexusPointingHand()
                    }
                }
            }
            .frame(height: 130)
            .background(AppleNotesTheme.secondarySurface.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))

            if node.noteBinding.isBound {
                Button(role: .destructive) {
                    mapStore.unbindNote(fromNode: node.id)
                    onDismiss()
                } label: {
                    Label(L10n.t("解除当前绑定", "Unbind Current Note"), systemImage: "xmark.circle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.red.opacity(0.85))
                .aexusPointingHand()
            }
        }
        .padding(14)
        .frame(width: 310)
    }
}

// MARK: - Right-Hand Split Note Editor Pane

private struct TopologyBoundNoteSplitPane: View {
    let appState: AppState
    let mapStore: TopologyMapStore
    let node: TopologyNode
    let previewCommandController: EditorCommandController?

    var body: some View {
        VStack(spacing: 0) {
            paneHeader
            HairlineDivider(axis: .horizontal)

            switch node.noteBinding {
            case .none:
                EmptyView()
            case .linkedNote(let noteId):
                CanvasNotePreviewHostView(
                    appState: appState,
                    noteId: noteId,
                    externalCommandController: previewCommandController,
                    onSwitchPreviewNote: { nextId in
                        appState.navigateToNote(id: nextId)
                    },
                    onClosePreview: {
                        mapStore.closeNotePane()
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .detachedMapNote(let mapNoteId):
                NoteEditorView(
                    document: mapStore.detachedDocumentBinding(for: mapNoteId),
                    noteId: mapNoteId,
                    settings: appState.settings,
                    commandController: mapStore.detachedEditorCommandController,
                    attachmentStore: appState.attachmentStore,
                    availableNotes: appState.availableNoteSummaries,
                    availableTags: appState.availableTagNames,
                    onOpenNoteLink: { targetId in appState.navigateToNote(id: targetId) },
                    onCreateNoteLink: { title in appState.openOrCreateNoteLink(title: title) },
                    onSelectTag: { tag in appState.selectSingleTag(tag) },
                    onAttachmentAdded: { attachment in appState.handleAttachmentAdded(attachment) },
                    isReadOnly: false,
                    onQuickLook: { url in WindowManager.shared.previewFile(at: url) },
                    onAttachmentDeleted: { attachmentId in appState.deleteAttachment(id: attachmentId) }
                )
                .id(mapNoteId)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppleNotesTheme.editorBackground)
            }
        }
        .background(AppleNotesTheme.editorBackground)
    }

    private var paneHeader: some View {
        let isDetached = node.noteBinding.detachedMapNoteId != nil
        let badgeColor: Color = isDetached ? Color.purple : appState.sidebarStore.accessibleAccentColor

        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: isDetached ? "doc.plaintext" : "doc.text")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(isDetached ? L10n.t("Map 独立笔记", "Map Note") : L10n.t("Notes 笔记", "Linked Note"))
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(badgeColor)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3)
            .background(badgeColor.opacity(0.12), in: Capsule())

            Text(node.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)

            Spacer(minLength: 4)

            if case .linkedNote(let noteId) = node.noteBinding {
                Button {
                    appState.navigateToNote(id: noteId)
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("在 Notes 页面中打开", "Open in Notes"))
            }

            Button {
                mapStore.closeNotePane()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .help(L10n.t("关闭笔记面板", "Close Note Pane"))
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(AppleNotesTheme.sidebarBackground.opacity(0.6))
    }
}

// MARK: - Bidirectional Topology Code Studio Sheet

private struct TopologyCodeStudioSheet: View {
    let mapStore: TopologyMapStore
    @Environment(\.dismiss) private var dismiss

    @State private var codeText: String = ""
    @State private var diagnostics: [TopologyCodeDiagnostic] = []
    @State private var didCopy: Bool = false

    private static let sampleCode = """
    map "架构示例"

    node client "客户端" [color: #007AFF]
    node api "API 网关" [color: #34C759, map-note]
    node auth "认证服务" [color: #AF52DE]
    node db "数据库" [color: #FF9500]

    client -> api : "HTTPS"
    api <-> auth : "JWT 校验"
    api -.-> db : "异步读写"
    """

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("拓扑代码 · 导出与渲染", "Topology Code · Export & Render"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(L10n.t("支持单向 (->)、双向 (<->)、虚线 (-.->) 与节点绑定", "Supports directed (->), bidirectional (<->), dashed (-.->), and note bindings"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                }

                Spacer()

                Button(L10n.t("示例", "Sample")) {
                    codeText = Self.sampleCode
                    diagnostics = []
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(codeText, forType: .string)
                    didCopy = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { didCopy = false }
                } label: {
                    Label(didCopy ? L10n.t("已复制", "Copied") : L10n.t("复制代码", "Copy"), systemImage: didCopy ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    exportCodeToFile()
                } label: {
                    Label(L10n.t("导出文件", "Save File"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(14)

            HairlineDivider(axis: .horizontal)

            TextEditor(text: $codeText)
                .font(.system(size: 13, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppleNotesTheme.editorBackground)
                .onChange(of: codeText) { _, _ in
                    if !diagnostics.isEmpty { diagnostics = [] }
                }

            if !diagnostics.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(diagnostics) { diag in
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.red)
                            Text("Line \(diag.line): \(diag.message)")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Color.red)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.08))
            }

            HairlineDivider(axis: .horizontal)

            HStack(spacing: 10) {
                Text(L10n.t("语法：A -> B : \"说明\"  |  A <-> B  |  A -.-> B", "Syntax: A -> B : \"label\"  |  A <-> B  |  A -.-> B"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .lineLimit(1)

                Spacer()

                Button(L10n.t("取消", "Cancel")) { dismiss() }
                    .buttonStyle(.bordered)

                Button(L10n.t("渲染为新图谱", "Render as New Map")) {
                    switch mapStore.createMapFromCode(codeText, folderId: mapStore.activeMap?.folderId) {
                    case .success: dismiss()
                    case .failure(let error): diagnostics = error.diagnostics
                    }
                }
                .buttonStyle(.bordered)

                Button(L10n.t("渲染到当前图谱", "Render to Current Map")) {
                    switch mapStore.applyCodeToActiveMap(codeText) {
                    case .success: dismiss()
                    case .failure(let error): diagnostics = error.diagnostics
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
        }
        .frame(width: 700, height: 520)
        .onAppear { codeText = mapStore.exportActiveMapCode() }
    }

    private func exportCodeToFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let baseTitle = mapStore.activeMap?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? "topology"
        panel.nameFieldStringValue = "\(baseTitle).map.txt"
        if panel.runModal() == .OK, let url = panel.url {
            try? codeText.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
