import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusWorkspace

// MARK: - Topology Map Canvas Studio View

/// Clean, minimalist interactive Map workspace:
/// - Pan/zoom infinite canvas with double-click node creation and direct handle-to-handle edge connection.
/// - 4-mode note binding per node: Unbound, Existing Notes-page Note, New Notes-page Note, or Completely Decoupled Map-Owned Note.
/// - Integrated right-hand split rich NoteEditorView for both Notes-page notes and decoupled Map-owned notes.
/// - Bidirectional Topology Code Export & Render Studio.
public struct TopologyMapCanvasStudioView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject public var mapStore: TopologyMapStore
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var l10n = AexusLocalization.shared

    private let previewCommandController: EditorCommandController?
    private let onPreviewNoteChanged: ((UUID?) -> Void)?

    // Viewport state
    @State private var panOffset: CGSize = .zero
    @State private var zoomScale: CGFloat = 1.0
    @State private var basePanOffset: CGSize? = nil
    @State private var baseZoomScale: CGFloat? = nil
    @State private var canvasViewportSize: CGSize = CGSize(width: 900, height: 640)

    // Node drag & direct connection drag state
    @State private var draggingNodeId: UUID? = nil
    @State private var dragStartWorldPos: CGPoint? = nil
    @State private var connectingFromNodeId: UUID? = nil
    @State private var connectionDragStartWorld: CGPoint = .zero
    @State private var connectionCursorWorld: CGPoint = .zero
    @State private var hoveredConnectionTargetId: UUID? = nil

    // Inline editing & popovers
    @State private var editingNodeTitleId: UUID? = nil
    @State private var nodeTitleDraft: String = ""
    @State private var editingEdgeLabelDraft: String = ""
    @State private var isCreateNodePopoverPresented: Bool = false
    @State private var isBindPopoverPresented: Bool = false
    @State private var isColorPopoverPresented: Bool = false
    @State private var hoveredNodeId: UUID? = nil
    @FocusState private var isNodeTitleFieldFocused: Bool

    private let nodeCardWidth: CGFloat = 176
    private let nodeCardMinHeight: CGFloat = 56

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
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(AexusMotion.panelSpring, value: mapStore.openNoteNodeId)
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
            DispatchQueue.main.async {
                fitCanvasToContent()
            }
        }
        .onChange(of: mapStore.selectedEdgeId) { _, newEdgeId in
            if let newEdgeId, let edge = mapStore.activeMap?.edges.first(where: { $0.id == newEdgeId }) {
                editingEdgeLabelDraft = edge.label
            } else {
                editingEdgeLabelDraft = ""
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
                        let jitterX = Double((mapStore.activeMap?.nodes.count ?? 0) % 4) * 24
                        let jitterY = Double(((mapStore.activeMap?.nodes.count ?? 0) / 4) % 3) * 20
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
                    withAnimation(AexusMotion.snappySpring) {
                        mapStore.autoLayoutActiveMap()
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        fitCanvasToContent()
                    }
                }

                TopBarIconButton(
                    systemImage: "arrow.up.left.and.down.right.magnifyingglass",
                    tooltip: L10n.t("适应画布", "Fit to View")
                ) {
                    withAnimation(AexusMotion.snappySpring) {
                        fitCanvasToContent()
                    }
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

    // MARK: - Empty State (No Map Exists)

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

    // MARK: - Interactive Canvas Area

    private func canvasArea(map: TopologyMapDocument) -> some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                // 1. Dot Grid & Directed Edges Canvas Layer
                Canvas { context, canvasSize in
                    drawDotGrid(context: &context, size: canvasSize)
                    drawEdges(context: &context, map: map)
                    drawLiveConnectionPreview(context: &context, map: map)
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture(count: 2)
                        .onEnded { value in
                            commitNodeTitleRename()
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
                    TapGesture(count: 1)
                        .onEnded {
                            commitNodeTitleRename()
                            mapStore.selectedNodeId = nil
                            mapStore.selectedEdgeId = nil
                        }
                )
                .gesture(
                    DragGesture(minimumDistance: 4)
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

                // 2. Interactive Edge Hit Targets & Labels
                ForEach(map.edges) { edge in
                    if let src = map.nodes.first(where: { $0.id == edge.sourceNodeId }),
                       let dst = map.nodes.first(where: { $0.id == edge.targetNodeId }) {
                        edgeMidpointInteractivePill(edge: edge, source: src, target: dst)
                    }
                }

                // 3. Interactive Node Cards
                ForEach(map.nodes) { node in
                    nodeCardView(node: node, map: map)
                }

                // 4. Empty Canvas Hint
                if map.nodes.isEmpty {
                    VStack(spacing: 8) {
                        Text(L10n.t("双击画布创建节点，或点击右上角「新建节点」", "Double-click canvas to add a node, or click \"New Node\""))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                        Text(L10n.t("悬停节点边缘圆点并拖拽到另一节点即可连线", "Hover a node and drag any edge handle to another node to connect"))
                            .font(.system(size: 12))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .allowsHitTesting(false)
                }

                // 5. Floating Selection Action Bar (Bottom-Center)
                VStack {
                    Spacer()
                    if let selectedNode = mapStore.selectedNode {
                        selectedNodeActionBar(node: selectedNode)
                            .padding(.bottom, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if let selectedEdge = mapStore.selectedEdge {
                        selectedEdgeActionBar(edge: selectedEdge)
                            .padding(.bottom, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(AexusMotion.snappySpring, value: mapStore.selectedNodeId)
                .animation(AexusMotion.snappySpring, value: mapStore.selectedEdgeId)

                // 6. Subtle Zoom Controls (Top-Left when split pane is open, Bottom-Left otherwise so it never crowds action bar)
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
            .onAppear {
                canvasViewportSize = size
            }
            .onChange(of: size) { _, newSize in
                canvasViewportSize = newSize
            }
        }
    }

    // MARK: - Canvas Coordinate Conversion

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

    // MARK: - Canvas Drawing (Grid & Directed Bezier Arrows)

    private func drawDotGrid(context: inout GraphicsContext, size: CGSize) {
        let spacing = max(16, 28 * zoomScale)
        let offsetX = panOffset.width.truncatingRemainder(dividingBy: spacing)
        let offsetY = panOffset.height.truncatingRemainder(dividingBy: spacing)
        let dotColor = Color.primary.opacity(0.09)

        var x = offsetX < 0 ? offsetX + spacing : offsetX
        while x < size.width {
            var y = offsetY < 0 ? offsetY + spacing : offsetY
            while y < size.height {
                let rect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                context.fill(Path(ellipseIn: rect), with: .color(dotColor))
                y += spacing
            }
            x += spacing
        }
    }

    private func drawEdges(context: inout GraphicsContext, map: TopologyMapDocument) {
        let accent = sidebarStore.accessibleAccentColor
        for edge in map.edges {
            guard let src = map.nodes.first(where: { $0.id == edge.sourceNodeId }),
                  let dst = map.nodes.first(where: { $0.id == edge.targetNodeId }) else { continue }
            let isSelected = mapStore.selectedEdgeId == edge.id
            let start = worldToScreen(CGPoint(x: src.x, y: src.y))
            let end = worldToScreen(CGPoint(x: dst.x, y: dst.y))

            let clipped = clipLineToCardBoundaries(from: start, to: end)
            drawCurvedArrow(
                context: &context,
                from: clipped.start,
                to: clipped.end,
                color: isSelected ? accent : Color.secondary.opacity(0.55),
                lineWidth: isSelected ? 2.4 : 1.6,
                dashed: false
            )
        }
    }

    private func drawLiveConnectionPreview(context: inout GraphicsContext, map: TopologyMapDocument) {
        guard connectingFromNodeId != nil else { return }
        let start = worldToScreen(connectionDragStartWorld)
        let end = worldToScreen(connectionCursorWorld)
        drawCurvedArrow(
            context: &context,
            from: start,
            to: end,
            color: sidebarStore.accessibleAccentColor,
            lineWidth: 2.2,
            dashed: true
        )
    }

    private func clipLineToCardBoundaries(from start: CGPoint, to end: CGPoint) -> (start: CGPoint, end: CGPoint) {
        let halfW = (nodeCardWidth * zoomScale) / 2.0 + 4
        let halfH = (nodeCardMinHeight * zoomScale) / 2.0 + 6
        let dx = end.x - start.x
        let dy = end.y - start.y
        guard abs(dx) > 1 || abs(dy) > 1 else { return (start, end) }

        func edgePoint(center: CGPoint, vx: CGFloat, vy: CGFloat) -> CGPoint {
            let tx = abs(vx) > 0.001 ? halfW / abs(vx) : .greatestFiniteMagnitude
            let ty = abs(vy) > 0.001 ? halfH / abs(vy) : .greatestFiniteMagnitude
            let t = min(tx, ty)
            return CGPoint(x: center.x + vx * t, y: center.y + vy * t)
        }

        let p1 = edgePoint(center: start, vx: dx, vy: dy)
        let p2 = edgePoint(center: end, vx: -dx, vy: -dy)
        return (p1, p2)
    }

    private func drawCurvedArrow(
        context: inout GraphicsContext,
        from p1: CGPoint,
        to p2: CGPoint,
        color: Color,
        lineWidth: CGFloat,
        dashed: Bool
    ) {
        let dx = p2.x - p1.x
        let dy = p2.y - p1.y
        let dist = hypot(dx, dy)
        guard dist > 6 else { return }

        let controlOffset = min(90 * zoomScale, max(28 * zoomScale, dist * 0.28))
        let c1: CGPoint
        let c2: CGPoint
        if abs(dx) >= abs(dy) {
            let sign: CGFloat = dx >= 0 ? 1 : -1
            c1 = CGPoint(x: p1.x + sign * controlOffset, y: p1.y)
            c2 = CGPoint(x: p2.x - sign * controlOffset, y: p2.y)
        } else {
            let sign: CGFloat = dy >= 0 ? 1 : -1
            c1 = CGPoint(x: p1.x, y: p1.y + sign * controlOffset)
            c2 = CGPoint(x: p2.x, y: p2.y - sign * controlOffset)
        }

        var path = Path()
        path.move(to: p1)
        path.addCurve(to: p2, control1: c1, control2: c2)

        let style = dashed
            ? StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [6, 4])
            : StrokeStyle(lineWidth: lineWidth, lineCap: .round)
        context.stroke(path, with: .color(color), style: style)

        // Arrowhead tangent from c2 -> p2
        let angle = atan2(p2.y - c2.y, p2.x - c2.x)
        let arrowLen = max(8, 10 * zoomScale)
        let arrowAngle: CGFloat = .pi / 6.5
        let a1 = CGPoint(
            x: p2.x - arrowLen * cos(angle - arrowAngle),
            y: p2.y - arrowLen * sin(angle - arrowAngle)
        )
        let a2 = CGPoint(
            x: p2.x - arrowLen * cos(angle + arrowAngle),
            y: p2.y - arrowLen * sin(angle + arrowAngle)
        )
        var arrowPath = Path()
        arrowPath.move(to: p2)
        arrowPath.addLine(to: a1)
        arrowPath.addLine(to: a2)
        arrowPath.closeSubpath()
        context.fill(arrowPath, with: .color(color))
    }

    // MARK: - Edge Midpoint Interactive Pill

    private func edgeMidpointInteractivePill(edge: TopologyEdge, source: TopologyNode, target: TopologyNode) -> some View {
        let p1 = worldToScreen(CGPoint(x: source.x, y: source.y))
        let p2 = worldToScreen(CGPoint(x: target.x, y: target.y))
        let mid = CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2)
        let isSelected = mapStore.selectedEdgeId == edge.id
        let hasLabel = !edge.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return Button {
            commitNodeTitleRename()
            mapStore.selectedEdgeId = edge.id
            mapStore.selectedNodeId = nil
        } label: {
            if hasLabel {
                Text(edge.label)
                    .font(.system(size: max(10, 11 * zoomScale), weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? sidebarStore.accessibleAccentColor : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(AppleNotesTheme.editorBackground.opacity(0.95), in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(isSelected ? sidebarStore.accessibleAccentColor : AppleNotesTheme.hairlineDivider, lineWidth: isSelected ? 1.2 : 0.75)
                    )
            } else {
                Circle()
                    .fill(isSelected ? sidebarStore.accessibleAccentColor : Color.clear)
                    .frame(width: isSelected ? 10 : 18, height: isSelected ? 10 : 18)
                    .contentShape(Circle())
            }
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .position(mid)
    }

    // MARK: - Interactive Node Card View

    private func nodeCardView(node: TopologyNode, map: TopologyMapDocument) -> some View {
        let screenPos = worldToScreen(CGPoint(x: node.x, y: node.y))
        let isSelected = mapStore.selectedNodeId == node.id
        let isTargetHovered = hoveredConnectionTargetId == node.id
        let isHovered = hoveredNodeId == node.id
        let isEditingTitle = editingNodeTitleId == node.id
        let showHandles = isHovered || isSelected || connectingFromNodeId == node.id
        let accent = sidebarStore.accessibleAccentColor
        let dotColor = node.colorHex.map { Color(hex: $0) }

        return ZStack {
            VStack(alignment: .leading, spacing: 6) {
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

                // Bound Note Pill (click to open split NoteEditorView immediately)
                if node.noteBinding.isBound {
                    nodeBindingPill(node: node)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: nodeCardWidth, alignment: .leading)
            .frame(minHeight: nodeCardMinHeight)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(AppleNotesTheme.editorBackground)
                    .shadow(
                        color: Color.black.opacity(isSelected || isTargetHovered ? 0.14 : 0.07),
                        radius: isSelected || isTargetHovered ? 10 : 5,
                        x: 0,
                        y: 2
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isTargetHovered
                            ? Color.green
                            : (isSelected ? accent : AppleNotesTheme.hairlineDivider),
                        lineWidth: (isSelected || isTargetHovered) ? 2 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .onTapGesture(count: 2) {
                beginNodeTitleRename(node: node)
            }
            .onTapGesture(count: 1) {
                if editingNodeTitleId != nil && editingNodeTitleId != node.id {
                    commitNodeTitleRename()
                }
                mapStore.selectedNodeId = node.id
                mapStore.selectedEdgeId = nil
            }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { value in
                        if draggingNodeId == nil {
                            draggingNodeId = node.id
                            dragStartWorldPos = CGPoint(x: node.x, y: node.y)
                            mapStore.selectedNodeId = node.id
                            mapStore.selectedEdgeId = nil
                        }
                        guard let start = dragStartWorldPos else { return }
                        let newX = start.x + value.translation.width / max(0.01, zoomScale)
                        let newY = start.y + value.translation.height / max(0.01, zoomScale)
                        mapStore.updateNodePosition(nodeId: node.id, x: Double(newX), y: Double(newY), commit: false)
                    }
                    .onEnded { value in
                        if let start = dragStartWorldPos {
                            let newX = start.x + value.translation.width / max(0.01, zoomScale)
                            let newY = start.y + value.translation.height / max(0.01, zoomScale)
                            mapStore.updateNodePosition(nodeId: node.id, x: Double(newX), y: Double(newY), commit: true)
                        }
                        draggingNodeId = nil
                        dragStartWorldPos = nil
                    }
            )
            .contextMenu {
                nodeContextMenu(node: node)
            }
            // 4 Direct Connection Handles pixel-aligned to card edges regardless of card height
            .overlay(alignment: .trailing) {
                if showHandles {
                    connectionHandle(node: node, map: map, handleOffset: CGSize(width: nodeCardWidth / 2, height: 0))
                        .offset(x: 6)
                }
            }
            .overlay(alignment: .leading) {
                if showHandles {
                    connectionHandle(node: node, map: map, handleOffset: CGSize(width: -nodeCardWidth / 2, height: 0))
                        .offset(x: -6)
                }
            }
            .overlay(alignment: .top) {
                if showHandles {
                    connectionHandle(node: node, map: map, handleOffset: CGSize(width: 0, height: -(nodeCardMinHeight / 2)))
                        .offset(y: -6)
                }
            }
            .overlay(alignment: .bottom) {
                if showHandles {
                    connectionHandle(node: node, map: map, handleOffset: CGSize(width: 0, height: nodeCardMinHeight / 2))
                        .offset(y: 6)
                }
            }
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
            .background(
                Capsule().fill(isOpen ? tint : tint.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .help(isDetached ? L10n.t("打开独立 Map 笔记", "Open decoupled Map note") : L10n.t("打开关联的 Notes 笔记", "Open bound Notes note"))
    }

    private func connectionHandle(
        node: TopologyNode,
        map: TopologyMapDocument,
        handleOffset: CGSize
    ) -> some View {
        let accent = sidebarStore.accessibleAccentColor
        return Circle()
            .fill(AppleNotesTheme.editorBackground)
            .frame(width: 12, height: 12)
            .overlay(
                Circle()
                    .strokeBorder(accent, lineWidth: 2)
            )
            .shadow(color: Color.black.opacity(0.15), radius: 2, x: 0, y: 1)
            .aexusPointingHand()
            .help(L10n.t("拖拽到其他节点以连线", "Drag to another node to connect"))
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let handleWorld = CGPoint(
                            x: node.x + Double(handleOffset.width),
                            y: node.y + Double(handleOffset.height)
                        )
                        if connectingFromNodeId == nil {
                            connectingFromNodeId = node.id
                            connectionDragStartWorld = handleWorld
                        }
                        let cursorWorld = CGPoint(
                            x: handleWorld.x + Double(value.translation.width),
                            y: handleWorld.y + Double(value.translation.height)
                        )
                        connectionCursorWorld = cursorWorld
                        hoveredConnectionTargetId = hitTestNode(atWorldPoint: cursorWorld, in: map, excluding: node.id)?.id
                    }
                    .onEnded { _ in
                        if let srcId = connectingFromNodeId, let targetId = hoveredConnectionTargetId {
                            _ = mapStore.connectNodes(sourceId: srcId, targetId: targetId)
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

    @ViewBuilder
    private func nodeContextMenu(node: TopologyNode) -> some View {
        Button(L10n.t("重命名节点", "Rename Node"), systemImage: "pencil") {
            beginNodeTitleRename(node: node)
        }
        if node.noteBinding.isBound {
            Button(L10n.t("打开绑定笔记", "Open Bound Note"), systemImage: "doc.text") {
                mapStore.openBoundNote(forNode: node.id)
            }
            Button(L10n.t("解除笔记绑定", "Unbind Note"), systemImage: "link.badge.plus") {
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

    // MARK: - Floating Selection Action Bars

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
                HStack(spacing: 8) {
                    Button {
                        mapStore.updateNodeColor(nodeId: node.id, colorHex: nil)
                        isColorPopoverPresented = false
                    } label: {
                        Image(systemName: "circle.slash")
                            .font(.system(size: 14))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()

                    ForEach(Self.colorPalette, id: \.hex) { item in
                        Button {
                            mapStore.updateNodeColor(nodeId: node.id, colorHex: item.hex)
                            isColorPopoverPresented = false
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

            HairlineDivider(axis: .vertical)
                .frame(height: 16)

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
        .overlay(
            Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 10, x: 0, y: 4)
    }

    private func selectedEdgeActionBar(edge: TopologyEdge) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.secondaryText)

            TextField(L10n.t("连线说明（可选）…", "Edge label (optional)…"), text: $editingEdgeLabelDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .frame(width: 150)
                .onSubmit {
                    mapStore.updateEdgeLabel(edgeId: edge.id, label: editingEdgeLabelDraft)
                }
                .onChange(of: editingEdgeLabelDraft) { _, newValue in
                    mapStore.updateEdgeLabel(edgeId: edge.id, label: newValue)
                }

            HairlineDivider(axis: .vertical)
                .frame(height: 16)

            Button {
                mapStore.deleteEdge(edgeId: edge.id)
            } label: {
                Label(L10n.t("删除连线", "Delete Edge"), systemImage: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.red.opacity(0.85))
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 10, x: 0, y: 4)
    }

    private var zoomControlsPill: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(AexusMotion.snappySpring) {
                    zoomScale = max(0.35, zoomScale - 0.15)
                }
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
                    withAnimation(AexusMotion.snappySpring) {
                        fitCanvasToContent()
                    }
                }

            Button {
                withAnimation(AexusMotion.snappySpring) {
                    zoomScale = min(2.2, zoomScale + 0.15)
                }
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
        .overlay(
            Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75)
        )
    }

    // MARK: - Inline Node Rename Helpers

    private func beginNodeTitleRename(node: TopologyNode) {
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
}

// MARK: - Create Node Popover (Supports All 4 Binding Modes at Creation Time)

private struct CreateTopologyNodePopover: View {
    let appState: AppState
    let accentColor: Color
    let onCreate: (String, TopologyNodeCreationBinding, String?) -> Void
    let onCancel: () -> Void

    private enum ModeChoice: String, CaseIterable, Identifiable {
        case unbound
        case decoupledMapNote
        case newNotesPageNote
        case existingNote

        var id: String { rawValue }
    }

    @State private var title: String = ""
    @State private var mode: ModeChoice = .unbound
    @State private var selectedExistingNoteId: UUID? = nil
    @State private var noteSearch: String = ""
    @State private var selectedColorHex: String? = nil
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

                modeOptionRow(
                    choice: .unbound,
                    icon: "circle",
                    title: L10n.t("不绑定笔记", "No Note"),
                    subtitle: L10n.t("纯拓扑节点，稍后也可随时绑定", "Plain node, can bind later anytime")
                )

                modeOptionRow(
                    choice: .decoupledMapNote,
                    icon: "doc.plaintext",
                    title: L10n.t("新建独立 Map 笔记（完全解耦）", "New Decoupled Map Note"),
                    subtitle: L10n.t("由 Map 独立管理，不出现在 Notes 页面", "Owned by Map only, separate from Notes")
                )

                modeOptionRow(
                    choice: .newNotesPageNote,
                    icon: "doc.badge.plus",
                    title: L10n.t("在 Notes 页面新建笔记并绑定", "Create Note in Notes & Bind"),
                    subtitle: L10n.t("同步创建一篇 Notes 笔记并关联到此节点", "Creates a Note in Notes and links it")
                )

                modeOptionRow(
                    choice: .existingNote,
                    icon: "link",
                    title: L10n.t("绑定已存在的 Notes 笔记", "Bind Existing Note"),
                    subtitle: L10n.t("从现有 Notes 笔记库中选择", "Pick from your Notes library")
                )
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
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(isPicked ? accentColor.opacity(0.14) : Color.clear)
                                    )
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
                Button(L10n.t("创建节点", "Create Node")) {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(mode == .existingNote && selectedExistingNoteId == nil)
            }
        }
        .padding(14)
        .frame(width: 310)
        .onAppear {
            DispatchQueue.main.async {
                isTitleFocused = true
            }
        }
    }

    private func modeOptionRow(choice: ModeChoice, icon: String, title: String, subtitle: String) -> some View {
        let isSelected = mode == choice
        return Button {
            mode = choice
        } label: {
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
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? accentColor.opacity(0.13) : AppleNotesTheme.secondarySurface.opacity(0.5))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isSelected ? accentColor.opacity(0.4) : Color.clear, lineWidth: 0.85)
            )
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
    }

    private func submit() {
        let resolvedBinding: TopologyNodeCreationBinding
        switch mode {
        case .unbound:
            resolvedBinding = .unbound
        case .decoupledMapNote:
            resolvedBinding = .newDecoupledMapNote
        case .newNotesPageNote:
            resolvedBinding = .newNotesPageNote
        case .existingNote:
            guard let id = selectedExistingNoteId else { return }
            resolvedBinding = .existingNote(id)
        }
        onCreate(title, resolvedBinding, selectedColorHex)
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
                        Image(systemName: "doc.plaintext")
                            .foregroundStyle(Color.purple)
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
                        Image(systemName: "doc.badge.plus")
                            .foregroundStyle(accentColor)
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
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isCurrent ? accentColor.opacity(0.14) : Color.clear)
                            )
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

// MARK: - Right-Hand Split Note Editor Pane (Supports Both Linked Notes & Decoupled Map Notes)

private struct TopologyBoundNoteSplitPane: View {
    @ObservedObject var appState: AppState
    @ObservedObject var mapStore: TopologyMapStore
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
                    onOpenNoteLink: { targetId in
                        appState.navigateToNote(id: targetId)
                    },
                    onCreateNoteLink: { title in
                        appState.openOrCreateNoteLink(title: title)
                    },
                    onSelectTag: { tag in
                        appState.selectSingleTag(tag)
                    },
                    onAttachmentAdded: { attachment in
                        appState.handleAttachmentAdded(attachment)
                    },
                    isReadOnly: false,
                    onQuickLook: { url in
                        WindowManager.shared.previewFile(at: url)
                    },
                    onAttachmentDeleted: { attachmentId in
                        appState.deleteAttachment(id: attachmentId)
                    }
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

// MARK: - Bidirectional Topology Code Export & Render Sheet

private struct TopologyCodeStudioSheet: View {
    @ObservedObject var mapStore: TopologyMapStore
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
    api -> auth : "JWT 校验"
    api -> db : "读写"
    """

    var body: some View {
        VStack(spacing: 0) {
            // Sheet Header
            HStack(spacing: 10) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("拓扑代码 · 导出与渲染", "Topology Code · Export & Render"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(L10n.t("可复制复用当前拓扑代码，或粘贴/编辑代码直接渲染出图", "Copy reusable topology code, or edit/paste code to render a map"))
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
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        didCopy = false
                    }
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

            // Monospaced Code Editor
            TextEditor(text: $codeText)
                .font(.system(size: 13, design: .monospaced))
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppleNotesTheme.editorBackground)
                .onChange(of: codeText) { _, _ in
                    if !diagnostics.isEmpty {
                        diagnostics = []
                    }
                }

            if !diagnostics.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(diagnostics) { diag in
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.red)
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

            // Syntax Quick Reference + Action Footer
            HStack(spacing: 10) {
                Text(L10n.t("语法：node id \"标题\" @ (x, y) [map-note]  |  A -> B : \"关系\"", "Syntax: node id \"Title\" @ (x, y) [map-note]  |  A -> B : \"label\""))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .lineLimit(1)

                Spacer()

                Button(L10n.t("取消", "Cancel")) {
                    dismiss()
                }
                .buttonStyle(.bordered)

                Button(L10n.t("渲染为新图谱", "Render as New Map")) {
                    switch mapStore.createMapFromCode(codeText, folderId: mapStore.activeMap?.folderId) {
                    case .success:
                        dismiss()
                    case .failure(let error):
                        diagnostics = error.diagnostics
                    }
                }
                .buttonStyle(.bordered)

                Button(L10n.t("渲染到当前图谱", "Render to Current Map")) {
                    switch mapStore.applyCodeToActiveMap(codeText) {
                    case .success:
                        dismiss()
                    case .failure(let error):
                        diagnostics = error.diagnostics
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
        }
        .frame(width: 700, height: 520)
        .onAppear {
            codeText = mapStore.exportActiveMapCode()
        }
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
