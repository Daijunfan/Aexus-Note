import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusWorkspace

// MARK: - High-Performance 120Hz Topology Map Canvas Studio

/// Lean 120Hz interactive Map workspace with local `@State` drag delta, batched dot grid,
/// single sleek connector handle, full-curve Bezier hit-testing, rich edge editor, 4-mode note binding, and Topology Code Studio.
public struct TopologyMapCanvasStudioView: View {
    public let appState: AppState
    @ObservedObject public var mapStore: TopologyMapStore
    @ObservedObject private var sidebarStore: SidebarStore
    private let previewCommandController: EditorCommandController?
    private let onPreviewNoteChanged: ((UUID?) -> Void)?

    @State private var panOffset: CGSize = .zero; @State private var zoomScale: CGFloat = 1.0
    @State private var basePanOffset: CGSize? = nil; @State private var baseZoomScale: CGFloat? = nil
    @State private var canvasViewportSize: CGSize = CGSize(width: 900, height: 640)
    @State private var draggingNodeId: UUID? = nil; @State private var liveNodeDragDelta: CGSize = .zero
    @State private var connectingFromNodeId: UUID? = nil; @State private var connectionCursorWorld: CGPoint = .zero
    @State private var hoveredConnectionTargetId: UUID? = nil; @State private var hoveredNodeId: UUID? = nil
    @State private var hoveredConnectorNodeId: UUID? = nil
    @State private var isCanvasHovered = false
    @State private var scrollMonitor: Any? = nil
    @State private var editingNodeTitleId: UUID? = nil; @State private var nodeTitleDraft = ""
    @State private var editingEdgeLabelId: UUID? = nil; @State private var edgeLabelDraft = ""; @State private var edgeLabelDirty = false
    @State private var suppressSingleTapUntil: CFAbsoluteTime = 0
    @State private var isBindPopoverPresented = false
    @State private var isColorPopoverPresented = false; @State private var isEdgeColorPopoverPresented = false
    @State private var pendingUnbindDetachedNode: TopologyNode? = nil
    @AppStorage("aexus.map.splitNoteWidth.v1") private var persistedSplitWidth: Double = 420
    @State private var liveSplitWidth: CGFloat? = nil
    @State private var splitDragStartWidth: CGFloat? = nil
    @State private var isSplitHandleHovered = false
    @State private var isSplitHandleDragging = false
    @FocusState private var isCanvasFocused: Bool
    @FocusState private var isNodeTitleFieldFocused: Bool; @FocusState private var isEdgeLabelFieldFocused: Bool
    private let nodeCardWidth: CGFloat = 176; private let nodeCardMinHeight: CGFloat = 52
    private static let colorPalette: [(name: String, hex: String)] = [
        ("Blue", "#007AFF"), ("Green", "#34C759"), ("Amber", "#E5A900"), ("Orange", "#FF9500"),
        ("Purple", "#AF52DE"), ("Pink", "#FF2D55"), ("Teal", "#30B0C7")
    ]

    public init(appState: AppState, mapStore: TopologyMapStore, previewCommandController: EditorCommandController? = nil, onPreviewNoteChanged: ((UUID?) -> Void)? = nil) {
        self.appState = appState; self.mapStore = mapStore
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self.previewCommandController = previewCommandController; self.onPreviewNoteChanged = onPreviewNoteChanged
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar; HairlineDivider(axis: .horizontal)
            if let activeMap = mapStore.activeMap {
                GeometryReader { outerGeo in
                    let maxSplit = max(280, min(680, min(outerGeo.size.width * 0.56, outerGeo.size.width - 320)))
                    let effectiveSplitWidth = min(maxSplit, max(280, liveSplitWidth ?? CGFloat(persistedSplitWidth)))
                    HStack(spacing: 0) {
                        canvasArea(map: activeMap).frame(maxWidth: .infinity, maxHeight: .infinity)
                        if let openNode = mapStore.openNoteNode, openNode.noteBinding.isBound {
                            splitResizeHandle(currentWidth: effectiveSplitWidth, maxWidth: maxSplit)
                            TopologyBoundNoteSplitPane(
                                appState: appState,
                                mapStore: mapStore,
                                node: openNode,
                                previewCommandController: previewCommandController,
                                onClose: {
                                    withAnimation(AexusMotion.panelSpring) {
                                        mapStore.closeNotePane()
                                    }
                                }
                            )
                            .frame(width: effectiveSplitWidth)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .animation(AexusMotion.panelSpring, value: mapStore.openNoteNodeId != nil)
                }
            } else { emptyMapState }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(AppleNotesTheme.editorBackground)
        .sheet(isPresented: $mapStore.isCodeDrawerPresented) { TopologyCodeStudioSheet(mapStore: mapStore) }
        .alert(
            L10n.t("解除绑定并删除独立 Map 笔记？", "Unbind & Delete Decoupled Map Note?"),
            isPresented: Binding(
                get: { pendingUnbindDetachedNode != nil },
                set: { if !$0 { pendingUnbindDetachedNode = nil } }
            ),
            presenting: pendingUnbindDetachedNode
        ) { node in
            Button(L10n.t("解除绑定并删除", "Unbind & Delete"), role: .destructive) {
                mapStore.unbindNote(fromNode: node.id, deleteDetachedIfOwned: true)
                pendingUnbindDetachedNode = nil
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {
                pendingUnbindDetachedNode = nil
            }
        } message: { node in
            Text(L10n.t(
                "节点「\(node.title)」绑定的笔记仅存于当前 Map，不会出现在 Notes 中。解除绑定后该笔记将成为无法访问的孤儿笔记，系统会自动将其永久删除。",
                "The note bound to \"\(node.title)\" exists only in this Map and does not appear in Notes. Unbinding will permanently delete it so no unreachable orphan note is left behind."
            ))
        }
        .onChange(of: mapStore.activeMapId) { _, _ in
            editingNodeTitleId = nil; editingEdgeLabelId = nil
            DispatchQueue.main.async { fitCanvasToContent() }
        }
        .onChange(of: mapStore.selectedNodeId) { _, _ in
            isBindPopoverPresented = false; isColorPopoverPresented = false
        }
        .onChange(of: mapStore.selectedEdgeId) { oldEdgeId, newEdgeId in
            isEdgeColorPopoverPresented = false
            if edgeLabelDirty, let oldEdgeId, let oldEdge = mapStore.activeMap?.edges.first(where: { $0.id == oldEdgeId }) {
                let trimmed = edgeLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed != oldEdge.label { mapStore.updateEdgeLabel(edgeId: oldEdgeId, label: trimmed) }
            }
            edgeLabelDirty = false
            if let newEdgeId, let edge = mapStore.activeMap?.edges.first(where: { $0.id == newEdgeId }) {
                edgeLabelDraft = edge.label
            } else { editingEdgeLabelId = nil; edgeLabelDraft = "" }
        }
        .onChange(of: mapStore.pendingZoomCommand?.id) { _, _ in
            guard let cmd = mapStore.pendingZoomCommand?.command else { return }
            let center = CGPoint(x: canvasViewportSize.width / 2, y: canvasViewportSize.height / 2)
            switch cmd {
            case .zoomIn: applyZoom(zoomScale + 0.15, around: center)
            case .zoomOut: applyZoom(zoomScale - 0.15, around: center)
            case .reset: fitCanvasToContent()
            }
        }
        .onChange(of: mapStore.openNoteNodeId) { _, _ in
            if let openNode = mapStore.openNoteNode, case .linkedNote(let noteId) = openNode.noteBinding { onPreviewNoteChanged?(noteId) }
            else { onPreviewNoteChanged?(nil) }
        }
        .onAppear {
            installScrollWheelMonitor()
            DispatchQueue.main.async { fitCanvasToContent() }
        }
        .onDisappear {
            removeScrollWheelMonitor()
            mapStore.flushPendingDetachedNoteSaves()
        }
    }

    // MARK: - Minimal Header Bar (42pt)

    private var headerBar: some View {
        let accent = sidebarStore.accessibleAccentColor, activeMap = mapStore.activeMap
        return HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 13, weight: .semibold)).foregroundStyle(accent)
            Text(activeMap?.title ?? L10n.t("图谱", "Map")).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
            if let activeMap {
                Text(L10n.t("\(activeMap.nodes.count) 节点 · \(activeMap.edges.count) 连线",
                            "\(activeMap.nodes.count) \(activeMap.nodes.count == 1 ? "node" : "nodes") · \(activeMap.edges.count) \(activeMap.edges.count == 1 ? "edge" : "edges")"))
                    .font(.system(size: 11.5)).foregroundStyle(AppleNotesTheme.tertiaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            if activeMap != nil {
                Button {
                    commitInlineEdits()
                    let center = viewportCenterWorldPoint()
                    let count = mapStore.activeMap?.nodes.count ?? 0
                    let offset = CGPoint(x: Double((count % 5) - 2) * 32, y: Double(((count / 5) % 3) - 1) * 26)
                    let pt = CGPoint(x: center.x + offset.x, y: center.y + offset.y)
                    if let created = mapStore.addNode(title: L10n.t("新节点", "New Node"), at: pt, binding: .unbound) {
                        beginNodeTitleRename(node: created)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 10.5, weight: .bold))
                        Text(L10n.t("新建节点", "New Node")).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(accent).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(accent.opacity(0.14), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12))
                .aexusPointingHand()
                .help(L10n.t("在画布中央快速新建节点（双击空白处也可新建）", "Create a new node on canvas (or double-click empty space)"))

                TopBarIconButton(systemImage: "rectangle.3.group", tooltip: L10n.t("自动整理布局", "Auto Layout")) {
                    mapStore.autoLayoutActiveMap()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { fitCanvasToContent() }
                }
                TopBarIconButton(systemImage: "arrow.up.left.and.down.right.magnifyingglass", tooltip: L10n.t("适应画布", "Fit to View")) { fitCanvasToContent() }

                Button { mapStore.isCodeDrawerPresented = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 11, weight: .semibold))
                        Text(L10n.t("代码", "Code")).font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(AppleNotesTheme.primaryText).padding(.horizontal, 9).padding(.vertical, 5)
                    .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75))
                }
                .buttonStyle(.plain).aexusPointingHand().help(L10n.t("导出拓扑代码或根据代码渲染图谱", "Export topology code or render map from code"))
            }
        }
        .padding(.horizontal, 12).frame(height: 42).background(AppleNotesTheme.editorBackground)
    }

    private var emptyMapState: some View {
        VStack(spacing: 14) {
            Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 36, weight: .light)).foregroundStyle(AppleNotesTheme.tertiaryText)
            Text(L10n.t("暂无图谱", "No Map Selected")).font(.system(size: 15, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText)
            Button { _ = mapStore.createMap(title: L10n.t("未命名图谱", "Untitled Map")) } label: {
                Label(L10n.t("新建图谱", "Create Map"), systemImage: "plus").font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 14).padding(.vertical, 7).background(sidebarStore.accentColor, in: Capsule()).foregroundStyle(Color.black.opacity(0.85))
            }
            .buttonStyle(.plain).aexusPointingHand()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func splitResizeHandle(currentWidth: CGFloat, maxWidth: CGFloat) -> some View {
        ZStack {
            Color.clear.frame(width: 7)
            Rectangle()
                .fill(isSplitHandleDragging ? sidebarStore.accentColor.opacity(0.6) : (isSplitHandleHovered ? AppleNotesTheme.hairlineDivider : AppleNotesTheme.hairlineDivider.opacity(0.65)))
                .frame(width: isSplitHandleDragging || isSplitHandleHovered ? 2 : 1)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !isSplitHandleHovered { NSCursor.resizeLeftRight.push() }
            else if !hovering && isSplitHandleHovered && !isSplitHandleDragging { NSCursor.pop() }
            isSplitHandleHovered = hovering
        }
        .onDisappear { if isSplitHandleHovered || isSplitHandleDragging { NSCursor.pop(); isSplitHandleHovered = false; isSplitHandleDragging = false } }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if splitDragStartWidth == nil { splitDragStartWidth = currentWidth; isSplitHandleDragging = true }
                    let proposed = (splitDragStartWidth ?? currentWidth) - value.translation.width
                    liveSplitWidth = min(maxWidth, max(280, proposed))
                }
                .onEnded { _ in
                    if let finalW = liveSplitWidth { persistedSplitWidth = Double(finalW) }
                    liveSplitWidth = nil; splitDragStartWidth = nil; isSplitHandleDragging = false
                    if !isSplitHandleHovered { NSCursor.pop() }
                }
        )
    }

    // MARK: - 120Hz Interactive Canvas Area

    private func effectiveWorldPos(for node: TopologyNode) -> CGPoint {
        guard draggingNodeId == node.id else { return CGPoint(x: node.x, y: node.y) }
        return CGPoint(x: node.x + Double(liveNodeDragDelta.width / max(0.01, zoomScale)),
                       y: node.y + Double(liveNodeDragDelta.height / max(0.01, zoomScale)))
    }

    private func canvasArea(map: TopologyMapDocument) -> some View {
        let nodesById = Dictionary(uniqueKeysWithValues: map.nodes.map { ($0.id, $0) })
        return GeometryReader { geo in
            let size = geo.size
            ZStack {
                Canvas { context, canvasSize in
                    drawBatchedDotGrid(context: &context, size: canvasSize)
                    drawEdges(context: &context, map: map, nodesById: nodesById)
                    drawLiveConnectionPreview(context: &context, nodesById: nodesById)
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).onEnded { value in
                    suppressSingleTapUntil = CFAbsoluteTimeGetCurrent() + 0.28
                    commitInlineEdits()
                    if let hitEdge = hitTestEdge(atScreenPoint: value.location, map: map, nodesById: nodesById) {
                        mapStore.selectedEdgeId = hitEdge.id; beginEdgeLabelRename(edge: hitEdge); return
                    }
                    if let created = mapStore.addNode(title: L10n.t("新节点", "New Node"), at: screenToWorld(value.location), binding: .unbound) {
                        beginNodeTitleRename(node: created)
                    }
                })
                .simultaneousGesture(SpatialTapGesture(count: 1).onEnded { value in
                    guard CFAbsoluteTimeGetCurrent() >= suppressSingleTapUntil else { return }
                    commitInlineEdits()
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    isCanvasFocused = true
                    if let hitEdge = hitTestEdge(atScreenPoint: value.location, map: map, nodesById: nodesById) {
                        mapStore.selectedEdgeId = hitEdge.id; return
                    }
                    mapStore.selectedNodeId = nil; mapStore.selectedEdgeId = nil
                })
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("mapCanvas"))
                    .onChanged { value in
                        if basePanOffset == nil { basePanOffset = panOffset }
                        let base = basePanOffset ?? .zero
                        panOffset = CGSize(width: base.width + value.translation.width, height: base.height + value.translation.height)
                    }
                    .onEnded { _ in basePanOffset = nil }
                )
                .gesture(MagnificationGesture()
                    .onChanged { value in
                        if baseZoomScale == nil { baseZoomScale = zoomScale }
                        let target = (baseZoomScale ?? 1.0) * value
                        applyZoom(target, around: CGPoint(x: size.width / 2, y: size.height / 2))
                    }
                    .onEnded { _ in baseZoomScale = nil }
                )

                ForEach(map.edges) { edge in
                    let hasLabel = !edge.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if (hasLabel || editingEdgeLabelId == edge.id), let src = nodesById[edge.sourceNodeId], let dst = nodesById[edge.targetNodeId] {
                        edgeLabelView(edge: edge, source: src, target: dst)
                    }
                }

                ForEach(map.nodes) { node in nodeCardView(node: node, map: map) }

                if map.nodes.isEmpty {
                    VStack(spacing: 6) {
                        Text(L10n.t("双击画布新建节点 · 点击节点右侧圆点拖拽连线", "Double-click canvas to add a node · Drag the right handle to connect"))
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(AppleNotesTheme.secondaryText)
                        Text(L10n.t("单击连线选中并修改样式 · 双击连线编辑标签", "Click any line to style or reverse · Double-click a line to label it"))
                            .font(.system(size: 12)).foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).allowsHitTesting(false)
                }

                VStack {
                    Spacer()
                    HStack(alignment: .center, spacing: 10) {
                        zoomControlsPill.fixedSize()
                        Spacer(minLength: 4)
                        if let selectedNode = mapStore.selectedNode { selectedNodeActionBar(node: selectedNode) }
                        else if let selectedEdge = mapStore.selectedEdge { selectedEdgeActionBar(edge: selectedEdge) }
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 14).padding(.bottom, 16)
                }
            }
            .coordinateSpace(name: "mapCanvas")
            .onHover { isCanvasHovered = $0 }
            .clipped().focusable().focused($isCanvasFocused).focusEffectDisabled()
            .contextMenu {
                Button(L10n.t("新建节点", "New Node"), systemImage: "plus") {
                    if let created = mapStore.addNode(title: L10n.t("新节点", "New Node"), at: viewportCenterWorldPoint(), binding: .unbound) {
                        beginNodeTitleRename(node: created)
                    }
                }
                Divider()
                Button(L10n.t("自动整理布局", "Auto Layout"), systemImage: "rectangle.3.group") {
                    mapStore.autoLayoutActiveMap()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { fitCanvasToContent() }
                }
                Button(L10n.t("适应画布", "Fit to View"), systemImage: "arrow.up.left.and.down.right.magnifyingglass") { fitCanvasToContent() }
                Divider()
                Button(L10n.t("拓扑代码…", "Topology Code…"), systemImage: "chevron.left.forwardslash.chevron.right") {
                    mapStore.isCodeDrawerPresented = true
                }
            }
            .onKeyPress(.escape) {
                if editingNodeTitleId != nil { cancelNodeTitleRename(); return .handled }
                if editingEdgeLabelId != nil { cancelEdgeLabelRename(); return .handled }
                if mapStore.openNoteNodeId != nil {
                    withAnimation(AexusMotion.panelSpring) { mapStore.closeNotePane() }
                    return .handled
                }
                if mapStore.selectedNodeId != nil || mapStore.selectedEdgeId != nil {
                    mapStore.selectedNodeId = nil; mapStore.selectedEdgeId = nil
                    return .handled
                }
                return .ignored
            }
            .onKeyPress(keys: [.delete, .deleteForward], phases: .down) { _ in
                guard editingNodeTitleId == nil && editingEdgeLabelId == nil else { return .ignored }
                if NSApp.keyWindow?.firstResponder is NSText { return .ignored }
                if let nodeId = mapStore.selectedNodeId { mapStore.deleteNode(nodeId: nodeId); return .handled }
                if let edgeId = mapStore.selectedEdgeId { mapStore.deleteEdge(edgeId: edgeId); return .handled }
                return .ignored
            }
            .onAppear { canvasViewportSize = size }
            .onChange(of: size) { _, newSize in canvasViewportSize = newSize }
        }
    }

    // MARK: - Coordinate, Zoom & Trackpad Scroll Helpers

    private func worldToScreen(_ pt: CGPoint) -> CGPoint { CGPoint(x: pt.x * zoomScale + panOffset.width, y: pt.y * zoomScale + panOffset.height) }
    private func screenToWorld(_ pt: CGPoint) -> CGPoint { CGPoint(x: (pt.x - panOffset.width) / max(0.01, zoomScale), y: (pt.y - panOffset.height) / max(0.01, zoomScale)) }
    private func viewportCenterWorldPoint() -> CGPoint { screenToWorld(CGPoint(x: canvasViewportSize.width / 2, y: canvasViewportSize.height / 2)) }

    private func applyZoom(_ proposed: CGFloat, around anchor: CGPoint) {
        let clamped = min(2.2, max(0.35, proposed))
        let ratio = clamped / max(0.01, zoomScale)
        guard abs(ratio - 1.0) > 0.0001 else { return }
        panOffset = CGSize(
            width: anchor.x - (anchor.x - panOffset.width) * ratio,
            height: anchor.y - (anchor.y - panOffset.height) * ratio
        )
        zoomScale = clamped
    }

    private func installScrollWheelMonitor() {
        removeScrollWheelMonitor()
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard isCanvasHovered,
                  NSApp.keyWindow?.attachedSheet == nil,
                  appState.sidebarStore.centerMode == .topologyStudio else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control])
            if flags.contains(.command) || flags.contains(.option) {
                let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.004 : event.scrollingDeltaY * 0.04
                if abs(delta) > 0.0001 {
                    let anchor = CGPoint(x: canvasViewportSize.width / 2, y: canvasViewportSize.height / 2)
                    applyZoom(zoomScale * (1.0 + delta), around: anchor)
                }
                return nil
            }
            let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 12
            let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12
            if abs(dx) > 0.01 || abs(dy) > 0.01 {
                panOffset = CGSize(width: panOffset.width + dx, height: panOffset.height + dy)
                return nil
            }
            return event
        }
    }

    private func removeScrollWheelMonitor() {
        if let monitor = scrollMonitor { NSEvent.removeMonitor(monitor); scrollMonitor = nil }
    }

    private func fitCanvasToContent() {
        guard let map = mapStore.activeMap, !map.nodes.isEmpty else { panOffset = .zero; zoomScale = 1.0; return }
        let minX = map.nodes.map(\.x).min() ?? 0, maxX = map.nodes.map(\.x).max() ?? 0
        let minY = map.nodes.map(\.y).min() ?? 0, maxY = map.nodes.map(\.y).max() ?? 0
        let contentW = max(240, (maxX - minX) + Double(nodeCardWidth) + 120), contentH = max(180, (maxY - minY) + 180)
        let targetScale = min(1.05, max(0.45, min(max(320, canvasViewportSize.width - 80) / contentW, max(260, canvasViewportSize.height - 100) / contentH)))
        zoomScale = targetScale
        panOffset = CGSize(width: canvasViewportSize.width / 2 - ((minX + maxX) / 2) * targetScale,
                           height: canvasViewportSize.height / 2 - ((minY + maxY) / 2) * targetScale)
    }

    // MARK: - 120Hz Batched Dot Grid & Bezier Curve Geometry

    private func drawBatchedDotGrid(context: inout GraphicsContext, size: CGSize) {
        let spacing = max(20, 28 * zoomScale)
        let ox = panOffset.width.truncatingRemainder(dividingBy: spacing), oy = panOffset.height.truncatingRemainder(dividingBy: spacing)
        var gridPath = Path()
        var x = ox < 0 ? ox + spacing : ox
        while x < size.width {
            var y = oy < 0 ? oy + spacing : oy
            while y < size.height { gridPath.addRect(CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8)); y += spacing }
            x += spacing
        }
        context.fill(gridPath, with: .color(Color.primary.opacity(0.095)))
    }

    private struct EdgeBezierGeometry {
        let p1: CGPoint; let c1: CGPoint; let c2: CGPoint; let p2: CGPoint
        func point(at t: CGFloat) -> CGPoint {
            let u = 1 - t, tt = t * t, uu = u * u
            return CGPoint(x: uu * u * p1.x + 3 * uu * t * c1.x + 3 * u * tt * c2.x + tt * t * p2.x,
                           y: uu * u * p1.y + 3 * uu * t * c1.y + 3 * u * tt * c2.y + tt * t * p2.y)
        }
        var midpoint: CGPoint { point(at: 0.5) }
    }

    private func bezierGeometry(from startCenter: CGPoint, to endCenter: CGPoint, clipEnd: Bool = true) -> EdgeBezierGeometry {
        let halfW = (nodeCardWidth * zoomScale) / 2.0 + 3, halfH = (nodeCardMinHeight * zoomScale) / 2.0 + 5
        let dx = endCenter.x - startCenter.x, dy = endCenter.y - startCenter.y
        func boundaryPoint(_ c: CGPoint, _ vx: CGFloat, _ vy: CGFloat) -> CGPoint {
            guard abs(vx) > 0.5 || abs(vy) > 0.5 else { return c }
            let t = min(abs(vx) > 0.001 ? halfW / abs(vx) : .greatestFiniteMagnitude, abs(vy) > 0.001 ? halfH / abs(vy) : .greatestFiniteMagnitude)
            return CGPoint(x: c.x + vx * t, y: c.y + vy * t)
        }
        let p1 = boundaryPoint(startCenter, dx, dy)
        let p2 = clipEnd ? boundaryPoint(endCenter, -dx, -dy) : endCenter
        let ctrl = min(90 * zoomScale, max(24 * zoomScale, hypot(p2.x - p1.x, p2.y - p1.y) * 0.28))
        if abs(p2.x - p1.x) >= abs(p2.y - p1.y) {
            let s: CGFloat = (p2.x - p1.x) >= 0 ? 1 : -1
            return EdgeBezierGeometry(p1: p1, c1: CGPoint(x: p1.x + s * ctrl, y: p1.y), c2: CGPoint(x: p2.x - s * ctrl, y: p2.y), p2: p2)
        }
        let s: CGFloat = (p2.y - p1.y) >= 0 ? 1 : -1
        return EdgeBezierGeometry(p1: p1, c1: CGPoint(x: p1.x, y: p1.y + s * ctrl), c2: CGPoint(x: p2.x, y: p2.y - s * ctrl), p2: p2)
    }

    private func hitTestEdge(atScreenPoint pt: CGPoint, map: TopologyMapDocument, nodesById: [UUID: TopologyNode]) -> TopologyEdge? {
        var bestEdge: TopologyEdge? = nil, bestDist: CGFloat = 13.0
        for edge in map.edges {
            guard let src = nodesById[edge.sourceNodeId], let dst = nodesById[edge.targetNodeId] else { continue }
            let g = bezierGeometry(from: worldToScreen(effectiveWorldPos(for: src)), to: worldToScreen(effectiveWorldPos(for: dst)))
            var prev = g.p1
            for step in 1...16 {
                let curr = g.point(at: CGFloat(step) / 16.0)
                let d = distanceFromPoint(pt, toSegmentStart: prev, end: curr)
                if d < bestDist { bestDist = d; bestEdge = edge }
                prev = curr
            }
        }
        return bestEdge
    }

    private func distanceFromPoint(_ p: CGPoint, toSegmentStart a: CGPoint, end b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, lenSq = dx * dx + dy * dy
        guard lenSq > 0.001 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private func drawEdges(context: inout GraphicsContext, map: TopologyMapDocument, nodesById: [UUID: TopologyNode]) {
        let accent = sidebarStore.accessibleAccentColor
        for edge in map.edges {
            guard let src = nodesById[edge.sourceNodeId], let dst = nodesById[edge.targetNodeId] else { continue }
            let isSelected = mapStore.selectedEdgeId == edge.id
            let g = bezierGeometry(from: worldToScreen(effectiveWorldPos(for: src)), to: worldToScreen(effectiveWorldPos(for: dst)))
            let color: Color = isSelected ? accent : (edge.colorHex.flatMap { $0.isEmpty ? nil : Color(hex: $0) } ?? Color.secondary.opacity(0.58))
            drawBezierEdge(context: &context, geometry: g, color: color, lineWidth: isSelected ? 2.5 : 1.7, dashed: edge.style == .dashed, arrowStyle: edge.arrowStyle)
        }
    }

    private func drawLiveConnectionPreview(context: inout GraphicsContext, nodesById: [UUID: TopologyNode]) {
        guard let srcId = connectingFromNodeId, let src = nodesById[srcId] else { return }
        let g = bezierGeometry(from: worldToScreen(effectiveWorldPos(for: src)), to: worldToScreen(connectionCursorWorld), clipEnd: false)
        drawBezierEdge(context: &context, geometry: g, color: sidebarStore.accessibleAccentColor, lineWidth: 2.2, dashed: true, arrowStyle: .directed)
    }

    private func drawBezierEdge(context: inout GraphicsContext, geometry g: EdgeBezierGeometry, color: Color, lineWidth: CGFloat, dashed: Bool, arrowStyle: TopologyEdgeArrowStyle) {
        guard hypot(g.p2.x - g.p1.x, g.p2.y - g.p1.y) > 6 else { return }
        var path = Path(); path.move(to: g.p1); path.addCurve(to: g.p2, control1: g.c1, control2: g.c2)
        context.stroke(path, with: .color(color), style: dashed ? StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [6, 4]) : StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        if arrowStyle == .directed || arrowStyle == .bidirectional { drawArrowHead(context: &context, tip: g.p2, from: g.c2, color: color) }
        if arrowStyle == .bidirectional { drawArrowHead(context: &context, tip: g.p1, from: g.c1, color: color) }
    }

    private func drawArrowHead(context: inout GraphicsContext, tip: CGPoint, from tail: CGPoint, color: Color) {
        let angle = atan2(tip.y - tail.y, tip.x - tail.x), len = max(8, 10 * zoomScale), spread: CGFloat = .pi / 6.5
        var arrow = Path(); arrow.move(to: tip)
        arrow.addLine(to: CGPoint(x: tip.x - len * cos(angle - spread), y: tip.y - len * sin(angle - spread)))
        arrow.addLine(to: CGPoint(x: tip.x - len * cos(angle + spread), y: tip.y - len * sin(angle + spread)))
        arrow.closeSubpath(); context.fill(arrow, with: .color(color))
    }

    // MARK: - Edge Midpoint Label & Lean Node Card

    private func edgeLabelView(edge: TopologyEdge, source: TopologyNode, target: TopologyNode) -> some View {
        let g = bezierGeometry(from: worldToScreen(effectiveWorldPos(for: source)), to: worldToScreen(effectiveWorldPos(for: target)))
        let isSelected = mapStore.selectedEdgeId == edge.id, accent = sidebarStore.accessibleAccentColor
        return Group {
            if editingEdgeLabelId == edge.id {
                TextField(L10n.t("输入连线标签…", "Edge label…"), text: $edgeLabelDraft)
                    .textFieldStyle(.plain).font(.system(size: max(11, 11.5 * zoomScale), weight: .medium)).frame(minWidth: 70, maxWidth: 160)
                    .focused($isEdgeLabelFieldFocused).onSubmit { commitEdgeLabelRename() }.onExitCommand { cancelEdgeLabelRename() }
                    .padding(.horizontal, 8).padding(.vertical, 3.5).background(AppleNotesTheme.editorBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(accent, lineWidth: 1.4))
            } else {
                Text(edge.label)
                    .font(.system(size: max(10, 11 * zoomScale), weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accent : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 8).padding(.vertical, 2.5).background(AppleNotesTheme.editorBackground.opacity(0.96), in: Capsule())
                    .overlay(Capsule().strokeBorder(isSelected ? accent : AppleNotesTheme.hairlineDivider, lineWidth: isSelected ? 1.2 : 0.75))
                    .aexusPointingHand()
                    .onTapGesture(count: 2) { mapStore.selectedEdgeId = edge.id; beginEdgeLabelRename(edge: edge) }
                    .onTapGesture(count: 1) { commitInlineEdits(); mapStore.selectedEdgeId = edge.id }
            }
        }
        .position(g.midpoint)
    }

    private func nodeCardView(node: TopologyNode, map: TopologyMapDocument) -> some View {
        let screenPos = worldToScreen(effectiveWorldPos(for: node))
        let isSelected = mapStore.selectedNodeId == node.id, isTargetHovered = hoveredConnectionTargetId == node.id
        let isEditingThis = editingNodeTitleId == node.id
        let showConnector = !isEditingThis && (hoveredNodeId == node.id || hoveredConnectorNodeId == node.id || isSelected || connectingFromNodeId == node.id)
        let accent = sidebarStore.accessibleAccentColor

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if let hex = node.colorHex { Circle().fill(Color(hex: hex)).frame(width: 8, height: 8) }
                if isEditingThis {
                    TextField("", text: $nodeTitleDraft).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold))
                        .focused($isNodeTitleFieldFocused)
                        .onSubmit { commitNodeTitleRename() }
                        .onExitCommand { cancelNodeTitleRename() }
                        .onChange(of: isNodeTitleFieldFocused) { _, focused in
                            if !focused && editingNodeTitleId == node.id { commitNodeTitleRename() }
                        }
                } else {
                    Text(node.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            if node.noteBinding.isBound { nodeBindingPill(node: node) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(width: nodeCardWidth, alignment: .leading).frame(minHeight: nodeCardMinHeight)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppleNotesTheme.editorBackground))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(
            isTargetHovered ? Color.green : (isSelected ? accent : AppleNotesTheme.hairlineDivider),
            lineWidth: (isSelected || isTargetHovered) ? 1.8 : 1
        ))
        .overlay(alignment: .trailing) { if showConnector { singleConnectorHandle(node: node, map: map).offset(x: 11) } }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(count: 2) {
            suppressSingleTapUntil = CFAbsoluteTimeGetCurrent() + 0.28
            beginNodeTitleRename(node: node)
        }
        .simultaneousGesture(TapGesture(count: 1).onEnded {
            guard CFAbsoluteTimeGetCurrent() >= suppressSingleTapUntil else { return }
            if editingNodeTitleId != nil && editingNodeTitleId != node.id { commitNodeTitleRename() }
            if editingEdgeLabelId != nil { commitEdgeLabelRename() }
            mapStore.selectedNodeId = node.id
            if editingNodeTitleId != node.id {
                NSApp.keyWindow?.makeFirstResponder(nil)
                isCanvasFocused = true
            }
        })
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("mapCanvas"))
            .onChanged { value in
                guard editingNodeTitleId != node.id else { return }
                if draggingNodeId != node.id { draggingNodeId = node.id; mapStore.selectedNodeId = node.id }
                liveNodeDragDelta = value.translation
            }
            .onEnded { value in
                guard editingNodeTitleId != node.id else { return }
                let finalX = node.x + Double(value.translation.width / max(0.01, zoomScale))
                let finalY = node.y + Double(value.translation.height / max(0.01, zoomScale))
                draggingNodeId = nil; liveNodeDragDelta = .zero
                mapStore.updateNodePosition(nodeId: node.id, x: finalX, y: finalY, commit: true)
            }
        )
        .contextMenu { nodeContextMenu(node: node) }
        .scaleEffect(zoomScale).position(screenPos)
        .onHover { hovering in
            if hovering { hoveredNodeId = node.id } else if hoveredNodeId == node.id { hoveredNodeId = nil }
        }
    }

    private func singleConnectorHandle(node: TopologyNode, map: TopologyMapDocument) -> some View {
        ZStack {
            Circle().fill(sidebarStore.accessibleAccentColor).frame(width: 18, height: 18)
            Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.white)
        }
        .padding(4)
        .contentShape(Circle())
        .onHover { hovering in
            if hovering { hoveredConnectorNodeId = node.id }
            else if hoveredConnectorNodeId == node.id { hoveredConnectorNodeId = nil }
        }
        .aexusPointingHand()
        .help(L10n.t("拖到其他节点连线，或拖到空白处新建连接节点", "Drag to connect to another node, or drop on canvas to spawn a connected node"))
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("mapCanvas"))
            .onChanged { value in
                if connectingFromNodeId == nil { connectingFromNodeId = node.id }
                let cursorWorld = screenToWorld(value.location)
                connectionCursorWorld = cursorWorld
                hoveredConnectionTargetId = hitTestNode(atWorldPoint: cursorWorld, in: map, excluding: node.id)?.id
            }
            .onEnded { value in
                if let srcId = connectingFromNodeId {
                    if let targetId = hoveredConnectionTargetId {
                        _ = mapStore.connectNodes(sourceId: srcId, targetId: targetId)
                    } else if hypot(value.translation.width, value.translation.height) > 48 {
                        var spawnPt = screenToWorld(value.location)
                        let dx = spawnPt.x - node.x, dy = spawnPt.y - node.y
                        let minDist = Double(nodeCardWidth) + 36
                        let dist = hypot(dx, dy)
                        if dist < minDist && dist > 1 {
                            spawnPt = CGPoint(x: node.x + dx / dist * minDist, y: node.y + dy / dist * minDist)
                        }
                        if let created = mapStore.addNode(title: L10n.t("新节点", "New Node"), at: spawnPt, binding: .unbound, connectFrom: srcId) {
                            beginNodeTitleRename(node: created)
                        }
                    }
                }
                connectingFromNodeId = nil; hoveredConnectionTargetId = nil; hoveredConnectorNodeId = nil
            }
        )
    }

    private func hitTestNode(atWorldPoint point: CGPoint, in map: TopologyMapDocument, excluding: UUID) -> TopologyNode? {
        let halfW = Double(nodeCardWidth) / 2.0 + 18, halfH = Double(nodeCardMinHeight) / 2.0 + 24
        return map.nodes.first { $0.id != excluding && abs(point.x - $0.x) <= halfW && abs(point.y - $0.y) <= halfH }
    }

    private func nodeBindingPill(node: TopologyNode) -> some View {
        let isOpen = mapStore.openNoteNodeId == node.id, isDetached = node.noteBinding.detachedMapNoteId != nil
        let tint: Color = isDetached ? Color.purple : sidebarStore.accessibleAccentColor
        let labelText: String = {
            switch node.noteBinding {
            case .none: return ""
            case .linkedNote(let noteId):
                let t = appState.persistedReferenceNoteSummary(for: noteId)?.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return (t?.isEmpty == false) ? t! : L10n.t("Notes 笔记", "Linked Note")
            case .detachedMapNote(let mapNoteId):
                let t = mapStore.detachedNote(for: mapNoteId)?.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return (t?.isEmpty == false) ? t! : L10n.t("独立笔记", "Map Note")
            }
        }()
        return Button {
            mapStore.selectedNodeId = node.id
            if isOpen { mapStore.closeNotePane() } else { mapStore.openBoundNote(forNode: node.id) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isDetached ? "doc.plaintext" : "doc.text").font(.system(size: 9.5, weight: .semibold))
                Text(labelText).font(.system(size: 10.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
            }
            .foregroundStyle(isOpen ? Color.white : tint).padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(isOpen ? tint : tint.opacity(0.12)))
        }
        .buttonStyle(.plain).aexusPointingHand()
    }

    private func requestUnbindNote(for node: TopologyNode) {
        if node.noteBinding.detachedMapNoteId != nil {
            pendingUnbindDetachedNode = node
        } else {
            mapStore.unbindNote(fromNode: node.id, deleteDetachedIfOwned: false)
        }
    }

    @ViewBuilder
    private func nodeContextMenu(node: TopologyNode) -> some View {
        Button(L10n.t("重命名节点", "Rename Node"), systemImage: "pencil") { beginNodeTitleRename(node: node) }
        if node.noteBinding.isBound {
            Button(L10n.t("打开绑定笔记", "Open Bound Note"), systemImage: "doc.text") { mapStore.openBoundNote(forNode: node.id) }
            Button(
                node.noteBinding.detachedMapNoteId != nil
                    ? L10n.t("解除绑定并删除 Map 笔记…", "Unbind & Delete Map Note…")
                    : L10n.t("解除笔记绑定", "Unbind Note"),
                systemImage: "link.badge.minus",
                role: node.noteBinding.detachedMapNoteId != nil ? .destructive : nil
            ) { requestUnbindNote(for: node) }
        } else {
            Button(L10n.t("创建独立 Map 笔记（与 Notes 解耦）", "Create Decoupled Map Note"), systemImage: "doc.plaintext") { mapStore.createAndBindDecoupledMapNote(forNode: node.id) }
            Button(L10n.t("在 Notes 中新建笔记并绑定", "Create & Bind Note in Notes"), systemImage: "doc.badge.plus") { mapStore.createAndBindNotesPageNote(forNode: node.id) }
            Button(L10n.t("绑定已有 Notes 笔记…", "Bind Existing Note…"), systemImage: "link") { mapStore.selectedNodeId = node.id; isBindPopoverPresented = true }
        }
        Divider()
        Button(L10n.t("删除节点", "Delete Node"), systemImage: "trash", role: .destructive) { mapStore.deleteNode(nodeId: node.id) }
    }

    // MARK: - Floating Selection Action Bars (Node & Rich Edge Editor)

    private func selectedNodeActionBar(node: TopologyNode) -> some View {
        let accent = sidebarStore.accessibleAccentColor
        return HStack(spacing: 8) {
            if node.noteBinding.isBound {
                Button {
                    if mapStore.openNoteNodeId == node.id { mapStore.closeNotePane() } else { mapStore.openBoundNote(forNode: node.id) }
                } label: {
                    Label(mapStore.openNoteNodeId == node.id ? L10n.t("收起笔记", "Close Note") : L10n.t("打开笔记", "Open Note"),
                          systemImage: node.noteBinding.detachedMapNoteId != nil ? "doc.plaintext" : "doc.text")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain).aexusPointingHand()
            }
            Button { isBindPopoverPresented = true } label: {
                Label(node.noteBinding.isBound ? L10n.t("更改绑定", "Binding") : L10n.t("绑定笔记", "Bind Note"), systemImage: "link")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(AppleNotesTheme.primaryText)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(AppleNotesTheme.secondarySurface, in: Capsule())
            }
            .buttonStyle(.plain).aexusPointingHand()
            .popover(isPresented: $isBindPopoverPresented, arrowEdge: .top) {
                BindNodeNotePopover(
                    appState: appState,
                    mapStore: mapStore,
                    node: node,
                    accentColor: accent,
                    onRequestUnbind: { targetNode in
                        isBindPopoverPresented = false
                        DispatchQueue.main.async { requestUnbindNote(for: targetNode) }
                    },
                    onDismiss: { isBindPopoverPresented = false }
                )
            }
            Button { isColorPopoverPresented = true } label: {
                Circle().fill(node.colorHex.map { Color(hex: $0) } ?? AppleNotesTheme.tertiaryText)
                    .frame(width: 14, height: 14).padding(5).background(AppleNotesTheme.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain).aexusPointingHand().help(L10n.t("节点颜色", "Node Color"))
            .popover(isPresented: $isColorPopoverPresented, arrowEdge: .top) {
                colorPickerDotsPopover { mapStore.updateNodeColor(nodeId: node.id, colorHex: $0); isColorPopoverPresented = false }
            }
            Button { beginNodeTitleRename(node: node) } label: {
                Image(systemName: "pencil").font(.system(size: 12, weight: .medium)).foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 26, height: 26).contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand().help(L10n.t("重命名", "Rename"))
            HairlineDivider(axis: .vertical).frame(height: 16)
            Button { mapStore.deleteNode(nodeId: node.id) } label: {
                Image(systemName: "trash").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.red.opacity(0.85))
                    .frame(width: 26, height: 26).contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand().help(L10n.t("删除节点", "Delete Node"))
        }
        .padding(.horizontal, 12).padding(.vertical, 7).background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75))
    }

    private func selectedEdgeActionBar(edge: TopologyEdge) -> some View {
        let arrowIcon = edge.arrowStyle == .directed ? "arrow.right" : (edge.arrowStyle == .bidirectional ? "arrow.left.and.right" : "minus")
        return HStack(spacing: 8) {
            TextField(L10n.t("输入连线说明…", "Edge label…"), text: Binding(get: { edgeLabelDraft }, set: { edgeLabelDraft = $0; edgeLabelDirty = true }))
                .textFieldStyle(.plain).font(.system(size: 12)).frame(width: 136)
                .onAppear { edgeLabelDraft = edge.label; edgeLabelDirty = false }
                .onChange(of: edge.label) { _, updated in
                    if !edgeLabelDirty || edgeLabelDraft != updated {
                        edgeLabelDraft = updated; edgeLabelDirty = false
                    }
                }
                .onSubmit {
                    let trimmed = edgeLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines); edgeLabelDirty = false
                    if trimmed != edge.label { mapStore.updateEdgeLabel(edgeId: edge.id, label: trimmed) }
                }
            HairlineDivider(axis: .vertical).frame(height: 16)
            edgeActionIcon("arrow.left.arrow.right", weight: .medium, help: L10n.t("反转连线方向", "Reverse Direction")) { mapStore.reverseEdge(edgeId: edge.id) }
            edgeActionIcon(arrowIcon, weight: .semibold, help: L10n.t("切换箭头样式（单向 / 双向 / 无箭头）", "Cycle arrow style (Directed / Bidirectional / Line)")) {
                let next: TopologyEdgeArrowStyle = edge.arrowStyle == .directed ? .bidirectional : (edge.arrowStyle == .bidirectional ? .undirected : .directed)
                mapStore.updateEdgeArrowStyle(edgeId: edge.id, arrowStyle: next)
            }
            Button { mapStore.updateEdgeStyle(edgeId: edge.id, style: edge.style == .solid ? .dashed : .solid) } label: {
                Text(edge.style == .solid ? L10n.t("实线", "Solid") : L10n.t("虚线", "Dashed"))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(AppleNotesTheme.primaryText)
                    .padding(.horizontal, 7).frame(height: 24).background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain).aexusPointingHand().help(L10n.t("切换实线 / 虚线", "Toggle Solid / Dashed"))
            Button { isEdgeColorPopoverPresented = true } label: {
                Circle().fill(edge.colorHex.map { Color(hex: $0) } ?? AppleNotesTheme.tertiaryText)
                    .frame(width: 13, height: 13).padding(5).background(AppleNotesTheme.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain).aexusPointingHand().help(L10n.t("连线颜色", "Edge Color"))
            .popover(isPresented: $isEdgeColorPopoverPresented, arrowEdge: .top) {
                colorPickerDotsPopover { mapStore.updateEdgeColor(edgeId: edge.id, colorHex: $0); isEdgeColorPopoverPresented = false }
            }
            HairlineDivider(axis: .vertical).frame(height: 16)
            Button { mapStore.deleteEdge(edgeId: edge.id) } label: {
                Image(systemName: "trash").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.red.opacity(0.85))
                    .frame(width: 26, height: 26).contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand().help(L10n.t("删除连线", "Delete Edge"))
        }
        .padding(.horizontal, 12).padding(.vertical, 7).background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75))
    }

    private func edgeActionIcon(_ icon: String, weight: Font.Weight, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11.5, weight: weight)).foregroundStyle(AppleNotesTheme.primaryText)
                .frame(width: 26, height: 24).background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain).aexusPointingHand().help(help)
    }

    private func colorPickerDotsPopover(onSelect: @escaping (String?) -> Void) -> some View {
        HStack(spacing: 6) {
            Button { onSelect(nil) } label: {
                Image(systemName: "circle.slash").font(.system(size: 14)).foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 24, height: 24).contentShape(Circle())
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 12, showHoverBackground: true)).aexusPointingHand()
            ForEach(Self.colorPalette, id: \.hex) { item in
                Button { onSelect(item.hex) } label: {
                    Circle().fill(Color(hex: item.hex)).frame(width: 16, height: 16)
                        .frame(width: 24, height: 24).contentShape(Circle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 12, showHoverBackground: true)).aexusPointingHand()
            }
        }
        .padding(8)
    }

    private var zoomControlsPill: some View {
        let center = CGPoint(x: canvasViewportSize.width / 2, y: canvasViewportSize.height / 2)
        return HStack(spacing: 2) {
            Button { applyZoom(zoomScale - 0.15, around: center) } label: {
                Image(systemName: "minus").font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 24, height: 24).contentShape(Circle())
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 12, showHoverBackground: true)).aexusPointingHand()
            Button { fitCanvasToContent() } label: {
                Text("\(Int((zoomScale * 100).rounded()))%").font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(AppleNotesTheme.secondaryText).frame(minWidth: 38, minHeight: 24).contentShape(Capsule())
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12, showHoverBackground: true)).aexusPointingHand()
            .help(L10n.t("点击适应画布", "Click to fit view"))
            Button { applyZoom(zoomScale + 0.15, around: center) } label: {
                Image(systemName: "plus").font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 24, height: 24).contentShape(Circle())
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 12, showHoverBackground: true)).aexusPointingHand()
        }
        .foregroundStyle(AppleNotesTheme.secondaryText).padding(.horizontal, 6).padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 0.75))
    }

    // MARK: - Inline Rename Helpers

    private func commitInlineEdits() { commitNodeTitleRename(); commitEdgeLabelRename() }
    private func beginNodeTitleRename(node: TopologyNode) {
        editingEdgeLabelId = nil; editingNodeTitleId = node.id; nodeTitleDraft = node.title; DispatchQueue.main.async { isNodeTitleFieldFocused = true }
    }
    private func commitNodeTitleRename() {
        guard let id = editingNodeTitleId else { return }; let d = nodeTitleDraft; editingNodeTitleId = nil; isNodeTitleFieldFocused = false
        mapStore.updateNodeTitle(nodeId: id, title: d)
    }
    private func cancelNodeTitleRename() { editingNodeTitleId = nil; isNodeTitleFieldFocused = false }
    private func beginEdgeLabelRename(edge: TopologyEdge) {
        editingNodeTitleId = nil; editingEdgeLabelId = edge.id; edgeLabelDraft = edge.label; DispatchQueue.main.async { isEdgeLabelFieldFocused = true }
    }
    private func commitEdgeLabelRename() {
        guard let id = editingEdgeLabelId else { return }; let d = edgeLabelDraft; editingEdgeLabelId = nil; isEdgeLabelFieldFocused = false
        mapStore.updateEdgeLabel(edgeId: id, label: d)
    }
    private func cancelEdgeLabelRename() { editingEdgeLabelId = nil; isEdgeLabelFieldFocused = false }
}

// MARK: - Shared Searchable Existing-Notes Picker List

private struct TopologyExistingNotePickerList: View {
    let notes: [AexusCore.NoteSummary]; let selectedId: UUID?; let accentColor: Color; let height: CGFloat
    let onSelect: (AexusCore.NoteSummary) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(notes) { note in
                    let isPicked = selectedId == note.id
                    Button { onSelect(note) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text").font(.system(size: 11)).foregroundStyle(isPicked ? accentColor : AppleNotesTheme.secondaryText)
                            Text(note.title.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : note.title)
                                .font(.system(size: 12, weight: isPicked ? .semibold : .regular)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
                            Spacer()
                            if isPicked { Image(systemName: "checkmark").font(.system(size: 10.5, weight: .bold)).foregroundStyle(accentColor) }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(isPicked ? accentColor.opacity(0.14) : Color.clear))
                    }
                    .buttonStyle(.plain).aexusPointingHand()
                }
            }
        }
        .frame(height: height).background(AppleNotesTheme.secondarySurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))
    }
}

// MARK: - Bind / Rebind Note Popover for Existing Node

private struct BindNodeNotePopover: View {
    let appState: AppState; let mapStore: TopologyMapStore; let node: TopologyNode; let accentColor: Color
    let onRequestUnbind: (TopologyNode) -> Void; let onDismiss: () -> Void
    @State private var search = ""

    private var filteredNotes: [AexusCore.NoteSummary] {
        let all = appState.activeNoteSummaries.filter { !$0.isDeleted }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return Array((q.isEmpty ? all : all.filter { $0.title.localizedStandardContains(q) }).prefix(25))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("节点笔记绑定", "Node Note Binding")).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText)
            VStack(spacing: 6) {
                actionCard(icon: "doc.plaintext", tint: .purple,
                           title: L10n.t("新建独立 Map 笔记（与 Notes 完全解耦）", "New Decoupled Map Note"),
                           subtitle: L10n.t("由当前 Map 管理，不影响 Notes 页面", "Managed by Map only, hidden from Notes")) {
                    mapStore.createAndBindDecoupledMapNote(forNode: node.id, openImmediately: true); onDismiss()
                }
                actionCard(icon: "doc.badge.plus", tint: accentColor,
                           title: L10n.t("在 Notes 中新建笔记并绑定", "Create & Bind Note in Notes"),
                           subtitle: L10n.t("在 Notes 页面生成新笔记并关联", "Creates a Note in Notes library")) {
                    mapStore.createAndBindNotesPageNote(forNode: node.id, openImmediately: true); onDismiss()
                }
            }
            HairlineDivider(axis: .horizontal)
            Text(L10n.t("或绑定已存在的 Notes 笔记", "Or Bind an Existing Note")).font(.system(size: 11, weight: .semibold)).foregroundStyle(AppleNotesTheme.secondaryText)
            TextField(L10n.t("搜索 Notes 笔记…", "Search Notes…"), text: $search).textFieldStyle(.roundedBorder).font(.system(size: 12))
            TopologyExistingNotePickerList(notes: filteredNotes, selectedId: node.noteBinding.linkedNoteId, accentColor: accentColor, height: 130) { note in
                mapStore.bindExistingNote(noteId: note.id, toNode: node.id, openImmediately: true); onDismiss()
            }
            if node.noteBinding.isBound {
                let isDetached = node.noteBinding.detachedMapNoteId != nil
                Button(role: .destructive) { onRequestUnbind(node) } label: {
                    Label(
                        isDetached
                            ? L10n.t("解除绑定并删除独立 Map 笔记…", "Unbind & Delete Map Note…")
                            : L10n.t("解除当前绑定", "Unbind Current Note"),
                        systemImage: isDetached ? "trash" : "xmark.circle"
                    )
                    .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain).foregroundStyle(Color.red.opacity(0.85)).aexusPointingHand()
            }
        }
        .padding(14).frame(width: 310)
    }

    private func actionCard(icon: String, tint: Color, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText)
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(AppleNotesTheme.secondaryText)
                }
                Spacer()
            }
            .padding(8).background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).aexusPointingHand()
    }
}

// MARK: - Right-Hand Split Note Editor Pane

private struct TopologyBoundNoteSplitPane: View {
    let appState: AppState; let mapStore: TopologyMapStore; let node: TopologyNode; let previewCommandController: EditorCommandController?
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            paneHeader; HairlineDivider(axis: .horizontal)
            switch node.noteBinding {
            case .none: EmptyView()
            case .linkedNote(let noteId):
                CanvasNotePreviewHostView(appState: appState, noteId: noteId, externalCommandController: previewCommandController,
                                          onSwitchPreviewNote: { appState.navigateToNote(id: $0) }, onClosePreview: onClose)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .detachedMapNote(let mapNoteId):
                NoteEditorView(
                    document: mapStore.detachedDocumentBinding(for: mapNoteId), noteId: mapNoteId, settings: appState.settings,
                    commandController: mapStore.detachedEditorCommandController, attachmentStore: appState.attachmentStore,
                    availableNotes: appState.availableNoteSummaries, availableTags: appState.availableTagNames,
                    onOpenNoteLink: { appState.navigateToNote(id: $0) }, onCreateNoteLink: { appState.openOrCreateNoteLink(title: $0) },
                    onSelectTag: { appState.selectSingleTag($0) }, onAttachmentAdded: { appState.handleAttachmentAdded($0) },
                    isReadOnly: false, onQuickLook: { WindowManager.shared.previewFile(at: $0) },
                    onAttachmentDeleted: { appState.deleteAttachment(id: $0) }
                )
                .id(mapNoteId).frame(maxWidth: .infinity, maxHeight: .infinity).background(AppleNotesTheme.editorBackground)
            }
        }
        .background(AppleNotesTheme.editorBackground)
    }

    private var paneHeader: some View {
        let isDetached = node.noteBinding.detachedMapNoteId != nil
        let badgeColor: Color = isDetached ? Color.purple : appState.sidebarStore.accessibleAccentColor
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: isDetached ? "doc.plaintext" : "doc.text").font(.system(size: 10.5, weight: .semibold))
                Text(isDetached ? L10n.t("Map 独立笔记", "Map Note") : L10n.t("Notes 笔记", "Linked Note")).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(badgeColor).padding(.horizontal, 7.5).padding(.vertical, 3).background(badgeColor.opacity(0.12), in: Capsule())
            Text(node.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
            Spacer(minLength: 4)
            if case .linkedNote(let noteId) = node.noteBinding {
                Button { appState.navigateToNote(id: noteId) } label: {
                    Image(systemName: "arrow.up.forward.square").font(.system(size: 12.5, weight: .medium)).foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 28, height: 28).contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: true))
                .aexusPointingHand().help(L10n.t("在 Notes 页面中打开", "Open in Notes"))
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 28, height: 28).contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand().help(L10n.t("关闭笔记面板 (Esc)", "Close Note Pane (Esc)"))
        }
        .padding(.horizontal, 12).frame(height: 38).background(AppleNotesTheme.sidebarBackground.opacity(0.6))
    }
}

// MARK: - Bidirectional Topology Code Studio Sheet

private struct TopologyCodeStudioSheet: View {
    let mapStore: TopologyMapStore
    @Environment(\.dismiss) private var dismiss
    @State private var codeText = ""; @State private var diagnostics: [TopologyCodeDiagnostic] = []; @State private var didCopy = false

    private static let sampleCode = "map \"架构示例\"\n\nnode client \"客户端\" [color: #007AFF]\nnode api \"API 网关\" [color: #34C759, map-note]\nnode auth \"认证服务\" [color: #AF52DE]\nnode db \"数据库\" [color: #FF9500]\n\nclient -> api : \"HTTPS\"\napi <-> auth : \"JWT 校验\"\napi -.-> db : \"异步读写\""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("拓扑代码 · 导出与渲染", "Topology Code · Export & Render")).font(.system(size: 14, weight: .semibold))
                    Text(L10n.t("支持单向 (->)、双向 (<->)、虚线 (-.->) 与节点绑定", "Supports directed (->), bidirectional (<->), dashed (-.->), and note bindings"))
                        .font(.system(size: 11.5)).foregroundStyle(AppleNotesTheme.secondaryText)
                }
                Spacer()
                Button(L10n.t("示例", "Sample")) { codeText = Self.sampleCode; diagnostics = [] }.buttonStyle(.bordered).controlSize(.small)
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(codeText, forType: .string)
                    didCopy = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { didCopy = false }
                } label: { Label(didCopy ? L10n.t("已复制", "Copied") : L10n.t("复制代码", "Copy"), systemImage: didCopy ? "checkmark" : "doc.on.doc") }
                .buttonStyle(.bordered).controlSize(.small)
                Button { exportCodeToFile() } label: { Label(L10n.t("导出文件", "Save File"), systemImage: "square.and.arrow.up") }
                    .buttonStyle(.bordered).controlSize(.small)
            }
            .padding(14)
            HairlineDivider(axis: .horizontal)
            TextEditor(text: $codeText).font(.system(size: 13, design: .monospaced)).padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(AppleNotesTheme.editorBackground)
                .onChange(of: codeText) { _, _ in if !diagnostics.isEmpty { diagnostics = [] } }
            if !diagnostics.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(diagnostics) { diag in
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.red)
                            Text("Line \(diag.line): \(diag.message)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Color.red)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 8).background(Color.red.opacity(0.08))
            }
            HairlineDivider(axis: .horizontal)
            HStack(spacing: 10) {
                Text(L10n.t("语法：A -> B : \"说明\"  |  A <-> B  |  A -.-> B", "Syntax: A -> B : \"label\"  |  A <-> B  |  A -.-> B"))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(AppleNotesTheme.tertiaryText).lineLimit(1)
                Spacer()
                Button(L10n.t("取消", "Cancel")) { dismiss() }.buttonStyle(.bordered)
                Button(L10n.t("渲染为新图谱", "Render as New Map")) {
                    switch mapStore.createMapFromCode(codeText, folderId: mapStore.activeMap?.folderId) {
                    case .success: dismiss(); case .failure(let error): diagnostics = error.diagnostics
                    }
                }
                .buttonStyle(.bordered)
                Button(L10n.t("渲染到当前图谱", "Render to Current Map")) {
                    switch mapStore.applyCodeToActiveMap(codeText) {
                    case .success: dismiss(); case .failure(let error): diagnostics = error.diagnostics
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
        }
        .frame(width: 700, height: 520).onAppear { codeText = mapStore.exportActiveMapCode() }
    }

    private func exportCodeToFile() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.plainText]
        let baseTitle = mapStore.activeMap?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? "topology"
        panel.nameFieldStringValue = "\(baseTitle).map.txt"
        if panel.runModal() == .OK, let url = panel.url { try? codeText.write(to: url, atomically: true, encoding: .utf8) }
    }
}
