import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - 120Hz Interactive XMind Canvas (`MindMapCanvasView`)

public struct MindMapCanvasView: View {
    @ObservedObject public var store: MindMapStudioStore
    public var accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var panDragStartOffset: CGSize? = nil
    @State private var activeDraggingNodeId: UUID? = nil
    @State private var liveNodeDragDelta: CGSize = .zero
    @State private var liveDropTarget: MindMapDropTarget? = nil
    @State private var marqueeStartScreen: CGPoint? = nil
    @State private var marqueeCurrentScreen: CGPoint? = nil
    @State private var pinchStartScale: CGFloat? = nil
    @State private var isMiniMapHovered: Bool = false
    @State private var isResetZoomHovered: Bool = false
    @State private var hasManualCameraTransform: Bool = false
    @FocusState private var isInlineFieldFocused: Bool
    @FocusState private var isCanvasKeyFocused: Bool

    public init(store: MindMapStudioStore, accentColor: Color) {
        self.store = store
        self.accentColor = accentColor
    }

    private var document: MindMapDocument {
        store.activeDocument ?? MindMapDocument(title: "Mind Map")
    }

    private var themePreset: MindMapThemePreset {
        MindMapThemePreset.resolve(document.themeId)
    }

    private func activeAncestorEdgeTargets(in doc: MindMapDocument) -> Set<UUID> {
        guard let anchorId = store.focusedNodeId else { return [] }
        var set = Set<UUID>()
        var cursor: UUID? = anchorId
        var guardDepth = 0
        while let current = cursor, guardDepth < 64 {
            set.insert(current)
            cursor = doc.node(id: current)?.parentId
            guardDepth += 1
        }
        return set
    }

    private func visibleWorldRect(in viewportSize: CGSize) -> CGRect {
        let p0 = screenToWorld(.zero, in: viewportSize)
        let p1 = screenToWorld(CGPoint(x: viewportSize.width, y: viewportSize.height), in: viewportSize)
        let minX = min(p0.x, p1.x)
        let minY = min(p0.y, p1.y)
        let width = max(1, abs(p1.x - p0.x))
        let height = max(1, abs(p1.y - p0.y))
        return CGRect(x: minX, y: minY, width: width, height: height).insetBy(dx: -180, dy: -120)
    }

    public var body: some View {
        let _ = l10n.language
        let doc = document
        let snapshot = store.activeLayout
        let searchMatches = store.searchMatchingNodeIds
        let isSearching = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let highlightedTargets = activeAncestorEdgeTargets(in: doc)

        GeometryReader { geo in
            let viewportSize = geo.size
            let cullRect = visibleWorldRect(in: viewportSize)

            ZStack(alignment: .bottomTrailing) {
                // 1. Background + Dot Grid + Vector Spines / Boundaries / Edges / Summaries / Relationships
                Canvas { context, size in
                    if doc.annotations.showDotGrid {
                        drawDotGrid(context: &context, size: size)
                    }

                    var worldCtx = context
                    worldCtx.translateBy(
                        x: size.width * 0.5 + store.canvasOffset.width,
                        y: size.height * 0.5 + store.canvasOffset.height
                    )
                    worldCtx.scaleBy(x: store.canvasScale, y: store.canvasScale)

                    drawBoundaries(context: &worldCtx, boundaries: snapshot.boundaries, visibleRect: cullRect)
                    drawSpines(context: &worldCtx, spines: snapshot.spines, visibleRect: cullRect)
                    drawEdges(context: &worldCtx, edges: snapshot.edges, highlightedTargets: highlightedTargets, visibleRect: cullRect)
                    drawSummaries(context: &worldCtx, summaries: snapshot.summaries, visibleRect: cullRect)
                    drawRelationships(context: &worldCtx, relationships: snapshot.relationships, visibleRect: cullRect)
                }
                .background(themePreset.canvasColor(for: colorScheme))
                .contentShape(Rectangle())
                .gesture(canvasBackgroundGesture(in: viewportSize, snapshot: snapshot))
                .simultaneousGesture(canvasMagnificationGesture())
                .onTapGesture(count: 2) { location in
                    let worldPt = screenToWorld(location, in: viewportSize)
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        store.addFloatingTopic(at: worldPt)
                    }
                }
                .onTapGesture(count: 1) {
                    if store.editingNodeId != nil {
                        store.commitInlineEditing()
                    }
                    store.relationshipSourceNodeId = nil
                    isCanvasKeyFocused = true
                }

                // 2. Interactive Topic Node Cards Layer (Viewport-Culled + Isolated Leaf Hover)
                ZStack {
                    ForEach(doc.nodes) { node in
                        if !snapshot.hiddenNodeIds.contains(node.id),
                           let worldFrame = snapshot.nodeFrames[node.id] {
                            let isDragging = (activeDraggingNodeId == node.id)
                            let isEditing = (store.editingNodeId == node.id)
                            if cullRect.intersects(worldFrame) || isDragging || isEditing {
                                let isSelected = store.selectedNodeIds.contains(node.id) || store.focusedNodeId == node.id
                                let screenCenter = worldToScreen(
                                    CGPoint(x: worldFrame.midX, y: worldFrame.midY),
                                    in: viewportSize
                                )
                                let effectivePos = CGPoint(
                                    x: screenCenter.x + (isDragging ? liveNodeDragDelta.width : 0),
                                    y: screenCenter.y + (isDragging ? liveNodeDragDelta.height : 0)
                                )
                                let dropZoneForThis: MindMapDropZoneKind? = (liveDropTarget?.targetNodeId == node.id) ? liveDropTarget?.zone : nil

                                let hasKids = snapshot.parentNodeIds.contains(node.id)
                                MindMapTopicNodeCardView(
                                    store: store,
                                    node: node,
                                    linkedStudyDocId: doc.linkedStudyDocId,
                                    hasKids: hasKids,
                                    snapshot: snapshot,
                                    frameSize: worldFrame.size,
                                    isRoot: node.id == doc.rootNodeId,
                                    isSelected: isSelected,
                                    isEditing: isEditing,
                                    isDragging: isDragging,
                                    dropZone: dropZoneForThis,
                                    isSearchMatch: searchMatches.contains(node.id),
                                    isSearchDimmed: isSearching && !searchMatches.contains(node.id),
                                    themePreset: themePreset,
                                    accentColor: accentColor,
                                    isInlineFieldFocused: $isInlineFieldFocused,
                                    isCanvasKeyFocused: $isCanvasKeyFocused
                                )
                                .gesture(
                                    nodeDragGesture(for: node, doc: doc, snapshot: snapshot, in: viewportSize)
                                )
                                .contextMenu {
                                    nodeContextMenu(node: node, isRoot: node.id == doc.rootNodeId, hasKids: hasKids, snapshot: snapshot)
                                }
                                .scaleEffect(store.canvasScale)
                                .position(effectivePos)
                                .zIndex(isDragging ? 200 : (isSelected ? 60 : 10))
                            }
                        }
                    }

                    // Summary label pills on canvas (culled to visible viewport)
                    ForEach(snapshot.summaries) { summary in
                        if cullRect.intersects(summary.labelRect) {
                            let center = worldToScreen(
                                CGPoint(x: summary.labelRect.midX, y: summary.labelRect.midY),
                                in: viewportSize
                            )
                            Text(summary.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(GraphTheme.swiftUIColor(hex: summary.colorHex), in: Capsule())
                                .shadow(color: Color.black.opacity(0.12), radius: 4, y: 2)
                                .scaleEffect(store.canvasScale)
                                .position(center)
                                .allowsHitTesting(false)
                        }
                    }
                }

                // 3. Rubber-band Marquee Selection Overlay
                if let start = marqueeStartScreen, let current = marqueeCurrentScreen {
                    let rect = CGRect(
                        x: min(start.x, current.x),
                        y: min(start.y, current.y),
                        width: abs(current.x - start.x),
                        height: abs(current.y - start.y)
                    )
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(accentColor.opacity(0.11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(accentColor.opacity(0.68), lineWidth: 1.2)
                        )
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }

                // 4. Bottom-Left Frosted Glass Camera & Shortcut HUD + Bottom-Right Interactive MiniMap
                HStack(alignment: .bottom, spacing: 10) {
                    bottomLeftCameraDock(doc: doc, in: viewportSize)

                    Spacer(minLength: 8)

                    if showsMiniMap(doc: doc, viewport: viewportSize) && viewportSize.width >= 320 {
                        miniMapOverlay(doc: doc, snapshot: snapshot, viewportSize: viewportSize)
                            .transition(.scale(scale: 0.92, anchor: .bottomTrailing).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
            .background(
                MindMapTrackpadEventCatcher(
                    onScrollDelta: { dx, dy in
                        hasManualCameraTransform = true
                        store.canvasOffset.width += dx
                        store.canvasOffset.height += dy
                    },
                    onMagnifyDelta: { magnification in
                        hasManualCameraTransform = true
                        store.zoomBy(factor: 1.0 + magnification)
                    }
                )
            )
            .focusable()
            .focused($isCanvasKeyFocused)
            .focusEffectDisabled()
            .onKeyPress(.tab) {
                guard store.editingNodeId == nil else { return .ignored }
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.addChildToFocused()
                }
                return .handled
            }
            .onKeyPress(.return) {
                if store.editingNodeId != nil {
                    store.commitInlineEditing()
                    return .handled
                }
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.addSiblingToFocused()
                }
                return .handled
            }
            .onKeyPress(.space) {
                guard store.editingNodeId == nil else { return .ignored }
                store.beginInlineEditing()
                return .handled
            }
            .onKeyPress(.delete) {
                guard store.editingNodeId == nil else { return .ignored }
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.deleteSelectedNodes()
                }
                return .handled
            }
            .onKeyPress(.escape) {
                if store.editingNodeId != nil {
                    store.cancelInlineEditing()
                    return .handled
                }
                if store.relationshipSourceNodeId != nil {
                    store.relationshipSourceNodeId = nil
                    return .handled
                }
                return .ignored
            }
            .onKeyPress(.upArrow) {
                guard store.editingNodeId == nil else { return .ignored }
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.navigateFocus(dx: 0, dy: -1)
                }
                return .handled
            }
            .onKeyPress(.downArrow) {
                guard store.editingNodeId == nil else { return .ignored }
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.navigateFocus(dx: 0, dy: 1)
                }
                return .handled
            }
            .onKeyPress(.leftArrow) {
                guard store.editingNodeId == nil else { return .ignored }
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.navigateFocus(dx: -1, dy: 0)
                }
                return .handled
            }
            .onKeyPress(.rightArrow) {
                guard store.editingNodeId == nil else { return .ignored }
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.navigateFocus(dx: 1, dy: 0)
                }
                return .handled
            }
            .onAppear {
                hasManualCameraTransform = false
                store.canvasViewportSize = viewportSize
                store.fitViewport(in: viewportSize, prioritizesTopicReadability: true)
                if store.revealRequestToken != nil {
                    store.centerOnFocusedNode()
                }
                isCanvasKeyFocused = true
            }
            .onChange(of: store.activeDocumentId) { _, _ in
                hasManualCameraTransform = false
                store.fitViewport(in: viewportSize, prioritizesTopicReadability: true)
            }
            .onChange(of: viewportSize) { oldSize, newSize in
                store.canvasViewportSize = newSize
                let widthDelta = abs(oldSize.width - newSize.width)
                let heightDelta = abs(oldSize.height - newSize.height)
                guard widthDelta > 2 || heightDelta > 2 else { return }
                if !hasManualCameraTransform {
                    store.fitViewport(in: newSize, prioritizesTopicReadability: store.prefersReadableFit)
                }
            }
            .onChange(of: store.fitRequestToken) { _, _ in
                hasManualCameraTransform = false
                withAnimation(MindMapStudioMotion.panelSpring) {
                    store.fitViewport(in: viewportSize, prioritizesTopicReadability: store.prefersReadableFit)
                }
            }
            .onChange(of: store.revealRequestToken) { _, token in
                guard token != nil else { return }
                withAnimation(MindMapStudioMotion.panelSpring) {
                    store.centerOnFocusedNode()
                }
            }
        }
        .clipped()
    }

    // MARK: - Coordinate Conversion

    private func worldToScreen(_ pt: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: size.width * 0.5 + store.canvasOffset.width + pt.x * store.canvasScale,
            y: size.height * 0.5 + store.canvasOffset.height + pt.y * store.canvasScale
        )
    }

    private func screenToWorld(_ pt: CGPoint, in size: CGSize) -> CGPoint {
        let s = max(0.1, store.canvasScale)
        return CGPoint(
            x: (pt.x - size.width * 0.5 - store.canvasOffset.width) / s,
            y: (pt.y - size.height * 0.5 - store.canvasOffset.height) / s
        )
    }

    // MARK: - Topic Node Context Menu

    @ViewBuilder
    private func nodeContextMenu(
        node: MindMapNodeModel,
        isRoot: Bool,
        hasKids: Bool,
        snapshot: MindMapLayoutSnapshot
    ) -> some View {
        Button(L10n.t("编辑主题名称 (Space)", "Edit Topic (Space)")) { store.beginInlineEditing(nodeId: node.id) }
        Button(L10n.t("添加子主题 (Tab)", "Add Subtopic (Tab)")) {
            store.selectNode(node.id)
            store.addChildToFocused()
        }
        if !isRoot {
            Button(L10n.t("添加同级主题 (Return)", "Add Sibling Topic (Return)")) {
                store.selectNode(node.id)
                store.addSiblingToFocused()
            }
        }
        if hasKids && !isRoot {
            Button(node.isCollapsed ? L10n.t("展开子分支 (⌘/)", "Expand Branch (⌘/)") : L10n.t("折叠子分支 (⌘/)", "Collapse Branch (⌘/)")) {
                store.mutateActiveDocument { $0.toggleCollapse(nodeId: node.id) }
            }
        }
        Divider()
        Button(node.linkedNoteId == nil ? L10n.t("生成 / 绑定关联笔记", "Create / Link Note") : L10n.t("打开关联笔记", "Open Linked Note")) {
            store.selectNode(node.id)
            store.bindOrCreateNoteForFocusedNode()
        }
        Button(L10n.t("添加外框边界", "Add Boundary")) {
            store.selectNode(node.id)
            store.addBoundaryForSelection()
        }
        Button(L10n.t("添加大括号概要", "Add Summary")) {
            store.selectNode(node.id)
            store.addSummaryForFocused()
        }
        Button(L10n.t("建立跨分支关联线…", "Add Relationship…")) {
            store.selectNode(node.id)
            store.beginRelationshipLinking()
        }
        Divider()
        Button(L10n.t("复制主题样式 (⌥⌘C)", "Copy Style (⌥⌘C)")) {
            store.selectNode(node.id)
            store.copyFocusedStyle()
        }
        if store.styleClipboard != nil {
            Button(L10n.t("粘贴主题样式 (⌥⌘V)", "Paste Style (⌥⌘V)")) {
                store.selectNode(node.id)
                store.pasteStyleToSelection()
            }
        }
        if !isRoot {
            Divider()
            Button(L10n.t("拆分为自由悬浮主题", "Detach as Floating Topic")) {
                let cur = snapshot.nodeCenters[node.id] ?? CGPoint(x: 280, y: -160)
                store.detachOrMoveFloating(nodeId: node.id, to: CGPoint(x: cur.x + 60, y: cur.y - 40))
            }
            Button(L10n.t("删除此分支", "Delete Branch"), role: .destructive) {
                store.selectNode(node.id)
                store.deleteSelectedNodes()
            }
        }
    }

    // MARK: - Drag Gesture Helpers

    private func nodeDragGesture(
        for node: MindMapNodeModel,
        doc: MindMapDocument,
        snapshot: MindMapLayoutSnapshot,
        in viewportSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("MindMapCanvasSpace"))
            .onChanged { value in
                guard node.id != doc.rootNodeId, store.editingNodeId == nil else { return }
                activeDraggingNodeId = node.id
                liveNodeDragDelta = value.translation

                let originCenter = snapshot.nodeCenters[node.id] ?? .zero
                let worldCursor = CGPoint(
                    x: originCenter.x + value.translation.width / max(0.2, store.canvasScale),
                    y: originCenter.y + value.translation.height / max(0.2, store.canvasScale)
                )
                let optionHeld = NSEvent.modifierFlags.contains(.option)
                if optionHeld {
                    liveDropTarget = nil
                    return
                }
                liveDropTarget = hitTestDropTarget(
                    worldPoint: worldCursor,
                    draggedNodeId: node.id,
                    doc: doc,
                    snapshot: snapshot
                )
            }
            .onEnded { value in
                guard activeDraggingNodeId == node.id else { return }
                let capturedDropTarget = liveDropTarget
                activeDraggingNodeId = nil
                liveNodeDragDelta = .zero
                liveDropTarget = nil

                let originCenter = snapshot.nodeCenters[node.id] ?? .zero
                let worldCursor = CGPoint(
                    x: originCenter.x + value.translation.width / max(0.2, store.canvasScale),
                    y: originCenter.y + value.translation.height / max(0.2, store.canvasScale)
                )
                let optionHeld = NSEvent.modifierFlags.contains(.option)
                withAnimation(MindMapStudioMotion.snappySpring) {
                    if optionHeld || (node.parentId == nil && capturedDropTarget == nil) {
                        store.detachOrMoveFloating(nodeId: node.id, to: worldCursor)
                    } else if let target = capturedDropTarget {
                        store.applyDrop(draggedNodeId: node.id, onto: target)
                    }
                }
            }
    }

    private func hitTestDropTarget(
        worldPoint: CGPoint,
        draggedNodeId: UUID,
        doc: MindMapDocument,
        snapshot: MindMapLayoutSnapshot
    ) -> MindMapDropTarget? {
        let forbidden = doc.descendantIds(of: draggedNodeId).union([draggedNodeId])
        for (candidateId, rect) in snapshot.nodeFrames where !forbidden.contains(candidateId) {
            let expanded = rect.insetBy(dx: -8, dy: -8)
            guard expanded.contains(worldPoint) else { continue }
            if candidateId == doc.rootNodeId {
                return MindMapDropTarget(targetNodeId: candidateId, zone: .child)
            }
            let relY = (worldPoint.y - rect.minY) / max(1, rect.height)
            if relY < 0.24 {
                return MindMapDropTarget(targetNodeId: candidateId, zone: .before)
            } else if relY > 0.76 {
                return MindMapDropTarget(targetNodeId: candidateId, zone: .after)
            } else if NSEvent.modifierFlags.contains(.shift) {
                return MindMapDropTarget(targetNodeId: candidateId, zone: .merge)
            } else {
                return MindMapDropTarget(targetNodeId: candidateId, zone: .child)
            }
        }
        return nil
    }

    // MARK: - Canvas Pan / Marquee / Pinch Gestures

    private func canvasBackgroundGesture(in viewportSize: CGSize, snapshot: MindMapLayoutSnapshot) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                let shiftHeld = NSEvent.modifierFlags.contains(.shift)
                if shiftHeld || marqueeStartScreen != nil {
                    if marqueeStartScreen == nil {
                        marqueeStartScreen = value.startLocation
                    }
                    marqueeCurrentScreen = value.location
                    return
                }
                if panDragStartOffset == nil {
                    panDragStartOffset = store.canvasOffset
                }
                hasManualCameraTransform = true
                let base = panDragStartOffset ?? .zero
                store.canvasOffset = CGSize(
                    width: base.width + value.translation.width,
                    height: base.height + value.translation.height
                )
            }
            .onEnded { _ in
                if let start = marqueeStartScreen, let end = marqueeCurrentScreen {
                    let screenRect = CGRect(
                        x: min(start.x, end.x),
                        y: min(start.y, end.y),
                        width: abs(end.x - start.x),
                        height: abs(end.y - start.y)
                    )
                    var hitIds = Set<UUID>()
                    for (id, wFrame) in snapshot.nodeFrames {
                        let sc = worldToScreen(CGPoint(x: wFrame.midX, y: wFrame.midY), in: viewportSize)
                        if screenRect.contains(sc) {
                            hitIds.insert(id)
                        }
                    }
                    if !hitIds.isEmpty {
                        store.selectedNodeIds = hitIds
                        store.focusedNodeId = hitIds.first
                    }
                }
                marqueeStartScreen = nil
                marqueeCurrentScreen = nil
                panDragStartOffset = nil
            }
    }

    private func canvasMagnificationGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { mag in
                if pinchStartScale == nil {
                    pinchStartScale = store.canvasScale
                }
                hasManualCameraTransform = true
                let base = pinchStartScale ?? 1.0
                store.canvasScale = min(2.4, max(0.30, base * mag))
            }
            .onEnded { _ in
                pinchStartScale = nil
            }
    }

    // MARK: - Vector Canvas Drawing Routines (120Hz Crisp Curvature & Anchor Polish)

    private func drawDotGrid(context: inout GraphicsContext, size: CGSize) {
        let step = max(16, 24 * store.canvasScale)
        let startX = (size.width * 0.5 + store.canvasOffset.width).truncatingRemainder(dividingBy: step)
        let startY = (size.height * 0.5 + store.canvasOffset.height).truncatingRemainder(dividingBy: step)
        let isDark = themePreset.isDarkCanvas(systemScheme: colorScheme)
        let dotColor = isDark ? Color.white.opacity(0.085) : Color.black.opacity(0.07)

        var path = Path()
        var x = startX < 0 ? startX + step : startX
        while x < size.width {
            var y = startY < 0 ? startY + step : startY
            while y < size.height {
                path.addEllipse(in: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
                y += step
            }
            x += step
        }
        context.fill(path, with: .color(dotColor))
    }

    private func drawBoundaries(context: inout GraphicsContext, boundaries: [MindMapResolvedBoundary], visibleRect: CGRect) {
        for b in boundaries {
            guard b.rect.insetBy(dx: -20, dy: -20).intersects(visibleRect) else { continue }
            let color = GraphTheme.swiftUIColor(hex: b.colorHex)
            let rr = Path(roundedRect: b.rect, cornerRadius: 16, style: .continuous)
            context.fill(rr, with: .color(color.opacity(0.065)))
            let style = b.isDashed
                ? StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [6, 5])
                : StrokeStyle(lineWidth: 1.6, lineCap: .round)
            context.stroke(rr, with: .color(color.opacity(0.52)), style: style)

            if !b.title.isEmpty {
                let pillWidth = max(44, CGFloat(b.title.count) * 8.5 + 18)
                let badgeRect = CGRect(x: b.rect.minX + 10, y: b.rect.minY - 10, width: pillWidth, height: 20)
                context.fill(Path(roundedRect: badgeRect, cornerRadius: 10, style: .continuous), with: .color(color))
                let text = Text(b.title).font(.system(size: 10.5, weight: .bold)).foregroundColor(.white)
                context.draw(text, at: CGPoint(x: badgeRect.midX, y: badgeRect.midY), anchor: .center)
            }
        }
    }

    private func drawSpines(context: inout GraphicsContext, spines: [MindMapStructuralSpine], visibleRect: CGRect) {
        for spine in spines {
            let spineRect = CGRect(
                x: min(spine.start.x, spine.end.x),
                y: min(spine.start.y, spine.end.y),
                width: max(1, abs(spine.end.x - spine.start.x)),
                height: max(1, abs(spine.end.y - spine.start.y))
            ).insetBy(dx: -12, dy: -12)
            guard spineRect.intersects(visibleRect) else { continue }
            let color = GraphTheme.swiftUIColor(hex: spine.colorHex)
            var path = Path()
            path.move(to: spine.start)
            path.addLine(to: spine.end)
            context.stroke(path, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
        }
    }

    private func drawEdges(
        context: inout GraphicsContext,
        edges: [MindMapRoutedEdge],
        highlightedTargets: Set<UUID>,
        visibleRect: CGRect
    ) {
        for edge in edges {
            let minX = min(edge.start.x, edge.end.x, edge.control1.x, edge.control2.x)
            let maxX = max(edge.start.x, edge.end.x, edge.control1.x, edge.control2.x)
            let minY = min(edge.start.y, edge.end.y, edge.control1.y, edge.control2.y)
            let maxY = max(edge.start.y, edge.end.y, edge.control1.y, edge.control2.y)
            let edgeBounds = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY)).insetBy(dx: -24, dy: -24)
            guard edgeBounds.intersects(visibleRect) else { continue }
            let color = GraphTheme.swiftUIColor(hex: edge.colorHex)
            let isPathHighlighted = highlightedTargets.contains(edge.targetId)
            let baseOpacity: Double = isPathHighlighted ? 1.0 : 0.84
            let widthBoost: CGFloat = isPathHighlighted ? 0.55 : 0.0

            switch edge.kind {
            case .taperedBezier:
                let normalStart = CGPoint(x: 0, y: (edge.startWidth + widthBoost) * 0.5)
                let normalEnd = CGPoint(x: 0, y: (edge.endWidth + widthBoost * 0.6) * 0.5)
                var taper = Path()
                taper.move(to: CGPoint(x: edge.start.x, y: edge.start.y - normalStart.y))
                taper.addCurve(
                    to: CGPoint(x: edge.end.x, y: edge.end.y - normalEnd.y),
                    control1: CGPoint(x: edge.control1.x, y: edge.control1.y - normalStart.y * 0.62),
                    control2: CGPoint(x: edge.control2.x, y: edge.control2.y - normalEnd.y)
                )
                taper.addLine(to: CGPoint(x: edge.end.x, y: edge.end.y + normalEnd.y))
                taper.addCurve(
                    to: CGPoint(x: edge.start.x, y: edge.start.y + normalStart.y),
                    control1: CGPoint(x: edge.control2.x, y: edge.control2.y + normalEnd.y),
                    control2: CGPoint(x: edge.control1.x, y: edge.control1.y + normalStart.y * 0.62)
                )
                taper.closeSubpath()
                context.fill(taper, with: .color(color.opacity(baseOpacity)))

            case .cubicBezier:
                var p = Path()
                p.move(to: edge.start)
                p.addCurve(to: edge.end, control1: edge.control1, control2: edge.control2)
                context.stroke(
                    p,
                    with: .color(color.opacity(baseOpacity)),
                    style: StrokeStyle(lineWidth: edge.endWidth + widthBoost, lineCap: .round)
                )

            case .roundedElbow:
                var p = Path()
                p.move(to: edge.start)
                if let midX = edge.elbowMidX, edge.elbowMidY == nil {
                    let dy = edge.end.y - edge.start.y
                    let dx1 = midX - edge.start.x
                    let dx2 = edge.end.x - midX
                    let r = min(10.0, abs(dy) * 0.45, abs(dx1) * 0.45, abs(dx2) * 0.45)
                    if r > 1.5 {
                        let sx = dx1 >= 0 ? 1.0 : -1.0
                        let sy = dy >= 0 ? 1.0 : -1.0
                        let sx2 = dx2 >= 0 ? 1.0 : -1.0
                        p.addLine(to: CGPoint(x: midX - sx * r, y: edge.start.y))
                        p.addQuadCurve(
                            to: CGPoint(x: midX, y: edge.start.y + sy * r),
                            control: CGPoint(x: midX, y: edge.start.y)
                        )
                        p.addLine(to: CGPoint(x: midX, y: edge.end.y - sy * r))
                        p.addQuadCurve(
                            to: CGPoint(x: midX + sx2 * r, y: edge.end.y),
                            control: CGPoint(x: midX, y: edge.end.y)
                        )
                        p.addLine(to: edge.end)
                    } else {
                        p.addLine(to: CGPoint(x: midX, y: edge.start.y))
                        p.addLine(to: CGPoint(x: midX, y: edge.end.y))
                        p.addLine(to: edge.end)
                    }
                } else if let midY = edge.elbowMidY, edge.elbowMidX == nil {
                    let dx = edge.end.x - edge.start.x
                    let dy1 = midY - edge.start.y
                    let dy2 = edge.end.y - midY
                    let r = min(10.0, abs(dx) * 0.45, abs(dy1) * 0.45, abs(dy2) * 0.45)
                    if r > 1.5 {
                        let sx = dx >= 0 ? 1.0 : -1.0
                        let sy = dy1 >= 0 ? 1.0 : -1.0
                        let sy2 = dy2 >= 0 ? 1.0 : -1.0
                        p.addLine(to: CGPoint(x: edge.start.x, y: midY - sy * r))
                        p.addQuadCurve(
                            to: CGPoint(x: edge.start.x + sx * r, y: midY),
                            control: CGPoint(x: edge.start.x, y: midY)
                        )
                        p.addLine(to: CGPoint(x: edge.end.x - sx * r, y: midY))
                        p.addQuadCurve(
                            to: CGPoint(x: edge.end.x, y: midY + sy2 * r),
                            control: CGPoint(x: edge.end.x, y: midY)
                        )
                        p.addLine(to: edge.end)
                    } else {
                        p.addLine(to: CGPoint(x: edge.start.x, y: midY))
                        p.addLine(to: CGPoint(x: edge.end.x, y: midY))
                        p.addLine(to: edge.end)
                    }
                } else {
                    p.addLine(to: CGPoint(x: edge.elbowMidX ?? edge.start.x, y: edge.elbowMidY ?? edge.end.y))
                    p.addLine(to: edge.end)
                }
                context.stroke(
                    p,
                    with: .color(color.opacity(baseOpacity)),
                    style: StrokeStyle(lineWidth: edge.endWidth + widthBoost, lineCap: .round, lineJoin: .round)
                )

            case .curlyBrace:
                let topY = edge.control1.y
                let botY = edge.control2.y
                let midY = (topY + botY) * 0.5
                let spineX = edge.elbowMidX ?? ((edge.start.x + edge.end.x) * 0.5)
                var brace = Path()
                brace.move(to: edge.start)
                brace.addLine(to: CGPoint(x: spineX - 6, y: midY))
                brace.move(to: CGPoint(x: spineX + 6, y: topY))
                brace.addQuadCurve(to: CGPoint(x: spineX, y: topY + 8), control: CGPoint(x: spineX, y: topY))
                brace.addLine(to: CGPoint(x: spineX, y: midY - 6))
                brace.addQuadCurve(to: CGPoint(x: spineX - 6, y: midY), control: CGPoint(x: spineX, y: midY))
                brace.addQuadCurve(to: CGPoint(x: spineX, y: midY + 6), control: CGPoint(x: spineX, y: midY))
                brace.addLine(to: CGPoint(x: spineX, y: botY - 8))
                brace.addQuadCurve(to: CGPoint(x: spineX + 6, y: botY), control: CGPoint(x: spineX, y: botY))
                context.stroke(
                    brace,
                    with: .color(color.opacity(baseOpacity)),
                    style: StrokeStyle(lineWidth: edge.startWidth + widthBoost, lineCap: .round, lineJoin: .round)
                )

            case .fishboneRib, .straight:
                var p = Path()
                p.move(to: edge.start)
                p.addLine(to: edge.end)
                context.stroke(
                    p,
                    with: .color(color.opacity(baseOpacity)),
                    style: StrokeStyle(lineWidth: edge.startWidth + widthBoost, lineCap: .round)
                )
            }

            if isPathHighlighted {
                let anchorRect = CGRect(x: edge.end.x - 3.2, y: edge.end.y - 3.2, width: 6.4, height: 6.4)
                context.fill(Path(ellipseIn: anchorRect), with: .color(color))
            }
        }
    }

    private func drawSummaries(context: inout GraphicsContext, summaries: [MindMapResolvedSummary], visibleRect: CGRect) {
        for s in summaries {
            let minX = min(s.braceTop.x, s.braceTip.x, s.braceBottom.x)
            let maxX = max(s.braceTop.x, s.braceTip.x, s.braceBottom.x)
            let minY = min(s.braceTop.y, s.braceTip.y, s.braceBottom.y)
            let maxY = max(s.braceTop.y, s.braceTip.y, s.braceBottom.y)
            let sumBounds = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY)).insetBy(dx: -16, dy: -16)
            guard sumBounds.intersects(visibleRect) else { continue }
            let color = GraphTheme.swiftUIColor(hex: s.colorHex)
            var p = Path()
            p.move(to: s.braceTop)
            p.addQuadCurve(
                to: s.braceTip,
                control: CGPoint(x: s.braceTip.x, y: (s.braceTop.y + s.braceTip.y) * 0.5)
            )
            p.addQuadCurve(
                to: s.braceBottom,
                control: CGPoint(x: s.braceTip.x, y: (s.braceBottom.y + s.braceTip.y) * 0.5)
            )
            context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }
    }

    private func drawRelationships(context: inout GraphicsContext, relationships: [MindMapResolvedRelationship], visibleRect: CGRect) {
        let isDark = themePreset.isDarkCanvas(systemScheme: colorScheme)
        for r in relationships {
            let minX = min(r.start.x, r.end.x, r.control1.x, r.control2.x)
            let maxX = max(r.start.x, r.end.x, r.control1.x, r.control2.x)
            let minY = min(r.start.y, r.end.y, r.control1.y, r.control2.y)
            let maxY = max(r.start.y, r.end.y, r.control1.y, r.control2.y)
            let relBounds = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY)).insetBy(dx: -40, dy: -24)
            guard relBounds.intersects(visibleRect) else { continue }
            let color = GraphTheme.swiftUIColor(hex: r.colorHex)
            var p = Path()
            p.move(to: r.start)
            p.addCurve(to: r.end, control1: r.control1, control2: r.control2)
            let stroke = r.isDashed
                ? StrokeStyle(lineWidth: 2.0, lineCap: .round, dash: [6, 4])
                : StrokeStyle(lineWidth: 2.0, lineCap: .round)
            context.stroke(p, with: .color(color), style: stroke)

            // Crisp directional arrowhead at `r.end`
            let angle = atan2(r.end.y - r.control2.y, r.end.x - r.control2.x)
            let arrowLen: CGFloat = 8.5
            let wingAngle: CGFloat = .pi / 6.2
            var arrow = Path()
            arrow.move(to: r.end)
            arrow.addLine(to: CGPoint(
                x: r.end.x - arrowLen * cos(angle - wingAngle),
                y: r.end.y - arrowLen * sin(angle - wingAngle)
            ))
            arrow.move(to: r.end)
            arrow.addLine(to: CGPoint(
                x: r.end.x - arrowLen * cos(angle + wingAngle),
                y: r.end.y - arrowLen * sin(angle + wingAngle)
            ))
            context.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))

            if !r.label.isEmpty {
                let pillW = max(42, CGFloat(r.label.count) * 8.2 + 16)
                let pillRect = CGRect(x: r.midPoint.x - pillW * 0.5, y: r.midPoint.y - 10, width: pillW, height: 20)
                let bg = isDark ? Color(red: 0.14, green: 0.14, blue: 0.16).opacity(0.92) : Color.white.opacity(0.94)
                context.fill(Path(roundedRect: pillRect, cornerRadius: 10, style: .continuous), with: .color(bg))
                context.stroke(Path(roundedRect: pillRect, cornerRadius: 10, style: .continuous), with: .color(color.opacity(0.55)), lineWidth: 1)
                let text = Text(r.label).font(.system(size: 10.5, weight: .semibold)).foregroundColor(color)
                context.draw(text, at: CGPoint(x: pillRect.midX, y: pillRect.midY), anchor: .center)
            }
        }
    }

    // MARK: - Bottom Frosted Glass HUD & Interactive Mini-Map

    private func bottomLeftCameraDock(doc: MindMapDocument, in viewportSize: CGSize) -> some View {
        HStack(spacing: 4) {
            MindMapToolbarIconButton(
                systemImage: "minus",
                tooltip: L10n.t("缩小画布 (⌘-)", "Zoom Out (⌘-)"),
                accentColor: accentColor,
                size: CGSize(width: 26, height: 24),
                iconSize: 11.5,
                cornerRadius: 6
            ) {
                hasManualCameraTransform = true
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.zoomBy(factor: 0.85)
                }
            }

            Button {
                hasManualCameraTransform = true
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.canvasScale = 1.0
                }
            } label: {
                Text("\(Int(round(store.canvasScale * 100)))%")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isResetZoomHovered ? accentColor : MindMapStudioPalette.primaryInk)
                    .frame(minWidth: 46, minHeight: 24)
                    .background(
                        isResetZoomHovered ? MindMapStudioPalette.hoverSurface : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isResetZoomHovered = $0 }
            .mindMapPointingHand()
            .help(L10n.t("点击重置为 100% 缩放", "Reset Zoom to 100%"))

            MindMapToolbarIconButton(
                systemImage: "plus",
                tooltip: L10n.t("放大画布 (⌘+)", "Zoom In (⌘+)"),
                accentColor: accentColor,
                size: CGSize(width: 26, height: 24),
                iconSize: 11.5,
                cornerRadius: 6
            ) {
                hasManualCameraTransform = true
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.zoomBy(factor: 1.18)
                }
            }

            Rectangle()
                .fill(MindMapStudioPalette.hairline)
                .frame(width: 1, height: 14)
                .padding(.horizontal, 2)

            MindMapToolbarIconButton(
                systemImage: "viewfinder",
                tooltip: L10n.t("自适应居中全图 (⌘0)", "Fit Mind Map to View (⌘0)"),
                accentColor: accentColor,
                size: CGSize(width: 26, height: 24),
                iconSize: 12,
                cornerRadius: 6
            ) {
                hasManualCameraTransform = false
                withAnimation(MindMapStudioMotion.panelSpring) {
                    store.fitViewport(in: viewportSize)
                }
            }

            MindMapToolbarIconButton(
                systemImage: "circle.grid.2x2",
                tooltip: doc.annotations.showDotGrid ? L10n.t("隐藏点阵网格", "Hide Dot Grid") : L10n.t("显示点阵网格", "Show Dot Grid"),
                isHighlighted: doc.annotations.showDotGrid,
                accentColor: accentColor,
                size: CGSize(width: 26, height: 24),
                iconSize: 11.5,
                cornerRadius: 6
            ) {
                store.mutateActiveDocument { $0.annotations.showDotGrid.toggle() }
            }

            MindMapToolbarIconButton(
                systemImage: "map",
                tooltip: showsMiniMap(doc: doc, viewport: viewportSize) ? L10n.t("收起小地图", "Hide Minimap") : L10n.t("展开小地图", "Show Minimap"),
                isHighlighted: showsMiniMap(doc: doc, viewport: viewportSize),
                accentColor: accentColor,
                size: CGSize(width: 26, height: 24),
                iconSize: 11.5,
                cornerRadius: 6
            ) {
                withAnimation(MindMapStudioMotion.snappySpring) {
                    store.isMiniMapVisible.toggle()
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(MindMapStudioPalette.hairline, lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.08), radius: 8, y: 3)
    }

    private func showsMiniMap(doc: MindMapDocument, viewport: CGSize) -> Bool {
        _ = doc
        _ = viewport
        return store.isMiniMapVisible
    }

    private func miniMapOverlay(doc: MindMapDocument, snapshot: MindMapLayoutSnapshot, viewportSize: CGSize) -> some View {
        let mapSize = viewportSize.width < 700 ? CGSize(width: 102, height: 64) : CGSize(width: 124, height: 76)
        let bounds = snapshot.worldBounds
        let scale = min(
            (mapSize.width - 18) / max(100, bounds.width),
            (mapSize.height - 16) / max(80, bounds.height)
        )

        return ZStack(alignment: .topTrailing) {
            Canvas { ctx, sz in
                let ox = sz.width * 0.5 - bounds.midX * scale
                let oy = sz.height * 0.5 - bounds.midY * scale

                for (nodeId, nFrame) in snapshot.nodeFrames {
                    let isRoot = (nodeId == doc.rootNodeId)
                    let hex = snapshot.branchColorByNodeId[nodeId] ?? "#E5A900"
                    let nodeColor = isRoot ? accentColor : GraphTheme.swiftUIColor(hex: hex)
                    let r = CGRect(
                        x: ox + nFrame.minX * scale,
                        y: oy + nFrame.minY * scale,
                        width: max(3.5, nFrame.width * scale),
                        height: max(2.5, nFrame.height * scale)
                    )
                    ctx.fill(
                        Path(roundedRect: r, cornerRadius: 1.5, style: .continuous),
                        with: .color(nodeColor.opacity(isRoot ? 0.90 : 0.65))
                    )
                }

                let visTL = screenToWorld(.zero, in: viewportSize)
                let visBR = screenToWorld(CGPoint(x: viewportSize.width, y: viewportSize.height), in: viewportSize)
                let rawRect = CGRect(
                    x: ox + visTL.x * scale,
                    y: oy + visTL.y * scale,
                    width: max(12, (visBR.x - visTL.x) * scale),
                    height: max(10, (visBR.y - visTL.y) * scale)
                )
                let safeBounds = CGRect(origin: .zero, size: sz).insetBy(dx: 3, dy: 3)
                let clampedRect = rawRect.intersection(safeBounds)
                if !clampedRect.isNull && clampedRect.width >= 4 && clampedRect.height >= 4 {
                    let lensPath = Path(roundedRect: clampedRect, cornerRadius: 3, style: .continuous)
                    ctx.fill(lensPath, with: .color(accentColor.opacity(0.08)))
                    ctx.stroke(lensPath, with: .color(accentColor.opacity(0.75)), lineWidth: 1.1)
                }
            }
            .frame(width: mapSize.width, height: mapSize.height)
            .contentShape(Rectangle())
            .mindMapPointingHand()
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        hasManualCameraTransform = true
                        let ox = mapSize.width * 0.5 - bounds.midX * scale
                        let oy = mapSize.height * 0.5 - bounds.midY * scale
                        let worldX = (value.location.x - ox) / max(0.001, scale)
                        let worldY = (value.location.y - oy) / max(0.001, scale)
                        store.canvasOffset = CGSize(
                            width: -worldX * store.canvasScale,
                            height: -worldY * store.canvasScale
                        )
                    }
            )

            if isMiniMapHovered {
                Button {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        store.isMiniMapVisible = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.secondaryInk)
                        .frame(width: 16, height: 16)
                        .background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .mindMapPointingHand()
                .help(L10n.t("关闭小地图", "Close Minimap"))
                .padding(4)
                .transition(.opacity)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isMiniMapHovered ? accentColor.opacity(0.45) : MindMapStudioPalette.hairline, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.07), radius: 6, y: 2)
        .animation(MindMapStudioMotion.microHover, value: isMiniMapHovered)
        .onHover { isMiniMapHovered = $0 }
    }

    fileprivate static func stickerSymbol(_ sticker: XmindSticker) -> String {
        switch sticker {
        case .rocket: return "paperplane.fill"
        case .target: return "target"
        case .trophy: return "trophy.fill"
        case .brain: return "brain.head.profile"
        case .chart: return "chart.line.uptrend.xyaxis"
        case .calendar: return "calendar"
        case .palette: return "paintpalette.fill"
        case .shield: return "checkmark.shield.fill"
        case .sparkles: return "sparkles"
        case .lightbulb: return "lightbulb.fill"
        case .crown: return "crown.fill"
        case .compass: return "safari.fill"
        default: return "star.circle.fill"
        }
    }
}

// MARK: - Isolated Leaf Topic Node Card (Zero Canvas-Wide Hover Invalidation & Zero GPU Blur)

private struct MindMapTopicNodeCardView: View {
    let store: MindMapStudioStore
    let node: MindMapNodeModel
    let linkedStudyDocId: UUID?
    let hasKids: Bool
    let snapshot: MindMapLayoutSnapshot
    let frameSize: CGSize
    let isRoot: Bool
    let isSelected: Bool
    let isEditing: Bool
    let isDragging: Bool
    let dropZone: MindMapDropZoneKind?
    let isSearchMatch: Bool
    let isSearchDimmed: Bool
    let themePreset: MindMapThemePreset
    let accentColor: Color
    @FocusState.Binding var isInlineFieldFocused: Bool
    @FocusState.Binding var isCanvasKeyFocused: Bool

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    var body: some View {
        let _ = l10n.language
        let branchHex = snapshot.branchColorByNodeId[node.id] ?? "#E5A900"
        let branchColor = GraphTheme.swiftUIColor(hex: branchHex)
        let depth = snapshot.nodeDepths[node.id] ?? 0
        let side = snapshot.nodeSides[node.id] ?? .right
        let hiddenCount = snapshot.hiddenDescendantCount[node.id] ?? 0
        let numPrefix = snapshot.numberingByNodeId[node.id]
        let isDark = themePreset.isDarkCanvas(systemScheme: colorScheme)

        let cardFill: Color = {
            if isRoot {
                return GraphTheme.swiftUIColor(hex: themePreset.centralFillHex(for: colorScheme))
            }
            if let explicit = node.colorHex, depth == 1 {
                return GraphTheme.swiftUIColor(hex: explicit, opacity: isDark ? 0.26 : 0.14)
            }
            if depth == 1 {
                return isDark
                    ? Color(red: 0.175, green: 0.180, blue: 0.198)
                    : Color.white
            }
            return isDark
                ? Color(red: 0.152, green: 0.156, blue: 0.172)
                : Color.white.opacity(0.98)
        }()

        let titleInk: Color = {
            if isRoot {
                let cHex = themePreset.centralFillHex(for: colorScheme)
                let c = GraphTheme.parseHexColor(cHex)
                let lum = 0.2126 * c.red + 0.7152 * c.green + 0.0722 * c.blue
                return lum > 0.58 ? Color.black.opacity(0.88) : Color.white
            }
            return isDark ? Color.white.opacity(0.95) : Color.black.opacity(0.88)
        }()
        let hasPageSource = node.sourcePageIndex != nil && node.linkedStudyExcerptId != nil
        let hasCompanionLink = hasPageSource && (node.linkedNoteId != nil || node.linkedBlockPageId != nil)
        let provenanceInk = isRoot || hasCompanionLink ? titleInk : branchColor
        let companionIconSize = hasCompanionLink ? MindMapTreeLayoutEngine.companionProvenanceIconSize : nil

        let cornerRadius: CGFloat = {
            switch node.resolvedShape {
            case .capsule: return frameSize.height * 0.5
            case .rectangle, .underline: return 7
            default: return isRoot ? 14 : 11
            }
        }()

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if let stickerRaw = node.stickerRaw, let sticker = XmindSticker(rawValue: stickerRaw) {
                    Image(systemName: MindMapCanvasView.stickerSymbol(sticker))
                        .font(.system(size: isRoot ? 15 : 13, weight: .semibold))
                        .foregroundStyle(isRoot ? titleInk : branchColor)
                }

                if let marker = node.marker {
                    Text(marker.shortBadgeText)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(GraphTheme.swiftUIColor(hex: marker.badgeColorHex), in: Capsule())
                        .fixedSize()
                }

                Group {
                    if isEditing {
                        TextField(L10n.t("输入主题名称…", "Enter topic title…"), text: Binding(
                            get: { store.inlineEditDraft },
                            set: { store.inlineEditDraft = $0 }
                        ))
                        .textFieldStyle(.plain)
                        .font(.system(size: isRoot ? 17.5 : (depth == 1 ? 15.5 : 15), weight: isRoot ? .bold : .semibold))
                        .foregroundStyle(titleInk)
                        .focused($isInlineFieldFocused)
                        .onAppear { isInlineFieldFocused = true }
                        .onSubmit { store.commitInlineEditing() }
                        .onExitCommand { store.cancelInlineEditing() }
                        .onChange(of: isInlineFieldFocused) { wasFocused, nowFocused in
                            if wasFocused && !nowFocused && isEditing {
                                store.commitInlineEditing()
                            }
                        }
                    } else {
                        let fullTitle: String = {
                            if let prefix = numPrefix, !prefix.isEmpty {
                                return "\(prefix) \(node.displayTitle)"
                            }
                            return node.displayTitle
                        }()
                        Text(fullTitle)
                            .font(.system(size: isRoot ? 17.5 : (depth == 1 ? 15.5 : 15), weight: isRoot ? .bold : (depth == 1 ? .semibold : .medium)))
                            .foregroundStyle(titleInk)
                            .lineLimit(4)
                            .multilineTextAlignment(.leading)
                            .help(fullTitle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !node.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isRoot ? titleInk.opacity(0.8) : MindMapStudioPalette.secondaryInk)
                        .help(node.noteText)
                }

                // Provenance Jump Badges (Note / Study Excerpt / BlockPage)
                if let pageIdx = node.sourcePageIndex, let exId = node.linkedStudyExcerptId {
                    Button {
                        store.onNavigateToStudyExcerpt?(node.linkedStudyDocumentId ?? linkedStudyDocId, exId, pageIdx)
                    } label: {
                        Text("P.\(pageIdx + 1)")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(branchColor.opacity(0.20), in: Capsule())
                            .foregroundStyle(provenanceInk)
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(L10n.t("定位至精读原文第 \(pageIdx + 1) 页", "Jump to Reader page \(pageIdx + 1)"))
                }
                if let noteId = node.linkedNoteId {
                    Button {
                        store.onNavigateToNote?(noteId)
                    } label: {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(provenanceInk)
                            .padding(3)
                            .frame(width: companionIconSize, height: companionIconSize)
                            .background(branchColor.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .accessibilityLabel(L10n.t("打开关联笔记", "Open Linked Note"))
                    .help(L10n.t("打开关联笔记", "Open Linked Note"))
                } else if let bpId = node.linkedBlockPageId {
                    Button {
                        store.onNavigateToBlockPage?(bpId)
                    } label: {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(provenanceInk)
                            .padding(3)
                            .frame(width: companionIconSize, height: companionIconSize)
                            .background(branchColor.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(L10n.t("打开关联块页面", "Open Linked Page"))
                }

                // Fold / Unfold badge
                if hasKids && !isRoot {
                    Button {
                        withAnimation(MindMapStudioMotion.snappySpring) {
                            store.mutateActiveDocument { draft in
                                draft.toggleCollapse(nodeId: node.id)
                            }
                        }
                    } label: {
                        Text(hiddenCount > 0 ? "\(hiddenCount)" : "−")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(
                                hiddenCount > 0
                                    ? Color.white
                                    : (isDark ? Color.white.opacity(0.88) : branchColor)
                            )
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(
                                hiddenCount > 0
                                    ? branchColor
                                    : (isDark ? Color.white.opacity(0.16) : branchColor.opacity(0.15)),
                                in: Capsule()
                            )
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(hiddenCount > 0
                          ? L10n.t("展开隐藏的 \(hiddenCount) 个子主题 (⌘/)", "Expand \(hiddenCount) hidden subtopics (⌘/)")
                          : L10n.t("折叠此分支 (⌘/)", "Collapse branch (⌘/)"))
                }
            }

            if let quote = node.quoteText, !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("“\(quote)”")
                    .font(.system(size: 11))
                    .italic()
                    .foregroundStyle(isRoot ? titleInk.opacity(0.82) : MindMapStudioPalette.secondaryInk)
                    .lineLimit(1)
            }

            if let eq = node.equationLatex, !eq.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(XmindLaTeXFormatter.prettyMath(eq))
                    .font(.system(size: 11.5, weight: .medium, design: .serif))
                    .foregroundStyle(isRoot ? titleInk : branchColor)
                    .lineLimit(1)
            }

            let showsTaskProgressInFooter = node.taskInfo != nil && node.marker?.impliedProgress == nil
            if !node.labels.isEmpty || showsTaskProgressInFooter {
                HStack(spacing: 4) {
                    ForEach(node.labels.prefix(3), id: \.self) { label in
                        Text("#\(label)")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(
                                isDark ? branchColor.opacity(0.26) : branchColor.opacity(0.14),
                                in: Capsule()
                            )
                            .foregroundStyle(
                                isRoot
                                    ? titleInk
                                    : (isDark ? Color.white.opacity(0.90) : branchColor)
                            )
                    }
                    if showsTaskProgressInFooter, let task = node.taskInfo {
                        Text("\(task.progress)%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(task.isOverdue ? Color.red : MindMapStudioPalette.secondaryInk)
                    }
                }
            }
        }
        .padding(.horizontal, isRoot ? 16 : 12)
        .padding(.vertical, isRoot ? 10 : 7)
        .frame(width: frameSize.width, height: frameSize.height)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(cardFill)
                .shadow(
                    color: Color.black.opacity(
                        isDragging ? 0.20 : (isSelected ? 0.14 : (isHovered ? 0.10 : 0.055))
                    ),
                    radius: isDragging ? 12 : (isSelected ? 7 : (isHovered ? 5 : 3)),
                    x: 0,
                    y: isDragging ? 6 : (isHovered ? 2.5 : 1.5)
                )
        )
        .overlay(alignment: .bottom) {
            if node.resolvedShape == .underline && !isRoot {
                Rectangle()
                    .fill(branchColor)
                    .frame(height: 2.2)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    dropZone != nil
                        ? accentColor
                        : (isSelected
                            ? accentColor
                            : (isSearchMatch
                                ? Color.orange
                                : (isHovered
                                    ? branchColor.opacity(isRoot ? 0.85 : 0.78)
                                    : branchColor.opacity(isRoot ? 0 : 0.34)))),
                    lineWidth: (dropZone != nil || isSelected || isSearchMatch)
                        ? 2.2
                        : (isHovered ? 1.5 : 1.0)
                )
        )
        // Quick + Subtopic Hover Micro-Pill
        .overlay(alignment: side == .left ? .leading : .trailing) {
            if isHovered && !isEditing && !isDragging && dropZone == nil {
                Button {
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        store.selectNode(node.id)
                        store.addChildToFocused()
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(branchColor, in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.2))
                        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .mindMapPointingHand()
                .help(L10n.t("添加子主题 (Tab)", "Add Subtopic (Tab)"))
                .offset(x: side == .left ? -10 : 10)
                .transition(.opacity)
            }
        }
        .overlay(alignment: dropZone == .before ? .top : (dropZone == .after ? .bottom : .trailing)) {
            if let dz = dropZone {
                dropZoneIndicator(dz)
            }
        }
        .opacity(isSearchDimmed ? 0.30 : (isDragging ? 0.90 : 1.0))
        .animation(MindMapStudioMotion.microHover, value: isHovered)
        .animation(MindMapStudioMotion.snappySpring, value: isSelected)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .mindMapPointingHand()
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                store.beginInlineEditing(nodeId: node.id)
            }
        )
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                let cmdHeld = NSEvent.modifierFlags.contains(.command)
                store.selectNode(node.id, additive: cmdHeld)
                isCanvasKeyFocused = true
            }
        )
    }

    @ViewBuilder
    private func dropZoneIndicator(_ zone: MindMapDropZoneKind) -> some View {
        switch zone {
        case .before, .after:
            Capsule()
                .fill(accentColor)
                .frame(height: 3.5)
                .padding(.horizontal, 6)
                .shadow(color: accentColor.opacity(0.45), radius: 3)
                .offset(y: zone == .before ? -5 : 5)
        case .child:
            Text(L10n.t("+ 子主题", "+ Subtopic"))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(accentColor, in: Capsule())
                .shadow(color: accentColor.opacity(0.35), radius: 4, y: 1)
                .offset(x: 10)
        case .merge:
            Text(L10n.t("合并", "Merge"))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2)
                .background(Color.purple, in: Capsule())
        }
    }
}

// MARK: - AppKit Trackpad Scroll & Pinch Bridge

private struct MindMapTrackpadEventCatcher: NSViewRepresentable {
    let onScrollDelta: (CGFloat, CGFloat) -> Void
    let onMagnifyDelta: (CGFloat) -> Void

    func makeNSView(context: Context) -> TrackpadPassthroughNSView {
        let v = TrackpadPassthroughNSView()
        v.onScrollDelta = onScrollDelta
        v.onMagnifyDelta = onMagnifyDelta
        return v
    }

    func updateNSView(_ nsView: TrackpadPassthroughNSView, context: Context) {
        nsView.onScrollDelta = onScrollDelta
        nsView.onMagnifyDelta = onMagnifyDelta
    }

    final class TrackpadPassthroughNSView: NSView {
        var onScrollDelta: ((CGFloat, CGFloat) -> Void)?
        var onMagnifyDelta: ((CGFloat) -> Void)?
        private var scrollMonitor: Any?
        private var magnifyMonitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            teardownMonitors()
            guard window != nil else { return }

            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, !self.isHiddenOrHasHiddenAncestor, self.alphaValue > 0.01,
                      let win = self.window, event.window === win else { return event }
                let loc = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(loc) else { return event }
                if event.modifierFlags.contains(.command) {
                    self.onMagnifyDelta?(event.scrollingDeltaY * 0.008)
                } else {
                    self.onScrollDelta?(event.scrollingDeltaX, event.scrollingDeltaY)
                }
                return event
            }

            magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                guard let self, !self.isHiddenOrHasHiddenAncestor, self.alphaValue > 0.01,
                      let win = self.window, event.window === win else { return event }
                let loc = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(loc) else { return event }
                self.onMagnifyDelta?(event.magnification)
                return event
            }
        }

        private func teardownMonitors() {
            if let m = scrollMonitor { NSEvent.removeMonitor(m); scrollMonitor = nil }
            if let m = magnifyMonitor { NSEvent.removeMonitor(m); magnifyMonitor = nil }
        }

        deinit {
            if let m = scrollMonitor { NSEvent.removeMonitor(m) }
            if let m = magnifyMonitor { NSEvent.removeMonitor(m) }
        }
    }
}
