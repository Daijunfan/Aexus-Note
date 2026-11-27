import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - 120Hz Interactive XMind Canvas (`MindMapCanvasView`)

public struct MindMapCanvasView: View {
    @ObservedObject public var store: MindMapStudioStore
    public var accentColor: Color
    @Environment(\.colorScheme) private var colorScheme

    @State private var panDragStartOffset: CGSize? = nil
    @State private var activeDraggingNodeId: UUID? = nil
    @State private var liveNodeDragDelta: CGSize = .zero
    @State private var liveDropTarget: MindMapDropTarget? = nil
    @State private var marqueeStartScreen: CGPoint? = nil
    @State private var marqueeCurrentScreen: CGPoint? = nil
    @State private var pinchStartScale: CGFloat? = nil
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

    public var body: some View {
        let doc = document
        let snapshot = store.activeLayout
        let searchMatches = store.searchMatchingNodeIds
        let isSearching = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        GeometryReader { geo in
            let viewportSize = geo.size

            ZStack(alignment: .bottomTrailing) {
                // 1. Background + Dot Grid + Vector Spines / Boundaries / Edges / Summaries / Relationships
                Canvas { context, size in
                    if doc.annotations.showDotGrid {
                        drawDotGrid(context: &context, size: size)
                    }

                    // Apply world -> screen camera transform around canvas center
                    var worldCtx = context
                    worldCtx.translateBy(x: size.width * 0.5 + store.canvasOffset.width, y: size.height * 0.5 + store.canvasOffset.height)
                    worldCtx.scaleBy(x: store.canvasScale, y: store.canvasScale)

                    drawBoundaries(context: &worldCtx, boundaries: snapshot.boundaries)
                    drawSpines(context: &worldCtx, spines: snapshot.spines)
                    drawEdges(context: &worldCtx, edges: snapshot.edges)
                    drawSummaries(context: &worldCtx, summaries: snapshot.summaries)
                    drawRelationships(context: &worldCtx, relationships: snapshot.relationships)
                }
                .background(themePreset.canvasColor(for: colorScheme))
                .contentShape(Rectangle())
                .gesture(canvasBackgroundGesture(in: viewportSize, snapshot: snapshot))
                .simultaneousGesture(canvasMagnificationGesture())
                .onTapGesture(count: 2) { location in
                    let worldPt = screenToWorld(location, in: viewportSize)
                    store.addFloatingTopic(at: worldPt)
                }
                .onTapGesture(count: 1) {
                    if store.editingNodeId != nil {
                        store.commitInlineEditing()
                    }
                    store.relationshipSourceNodeId = nil
                    isCanvasKeyFocused = true
                }

                // 2. Interactive Topic Node Cards Layer
                ZStack {
                    ForEach(doc.nodes) { node in
                        if !snapshot.hiddenNodeIds.contains(node.id),
                           let worldFrame = snapshot.nodeFrames[node.id] {
                            let isDragging = (activeDraggingNodeId == node.id)
                            let screenCenter = worldToScreen(
                                CGPoint(x: worldFrame.midX, y: worldFrame.midY),
                                in: viewportSize
                            )
                            let effectivePos = CGPoint(
                                x: screenCenter.x + (isDragging ? liveNodeDragDelta.width : 0),
                                y: screenCenter.y + (isDragging ? liveNodeDragDelta.height : 0)
                            )
                            let dropZoneForThis: MindMapDropZoneKind? = (liveDropTarget?.targetNodeId == node.id) ? liveDropTarget?.zone : nil

                            topicNodeView(
                                node: node,
                                doc: doc,
                                snapshot: snapshot,
                                frameSize: worldFrame.size,
                                isRoot: node.id == doc.rootNodeId,
                                isSelected: store.selectedNodeIds.contains(node.id) || store.focusedNodeId == node.id,
                                isEditing: store.editingNodeId == node.id,
                                isDragging: isDragging,
                                dropZone: dropZoneForThis,
                                isSearchMatch: searchMatches.contains(node.id),
                                isSearchDimmed: isSearching && !searchMatches.contains(node.id),
                                viewportSize: viewportSize
                            )
                            .scaleEffect(store.canvasScale)
                            .position(effectivePos)
                            .zIndex(isDragging ? 200 : (store.focusedNodeId == node.id ? 50 : 10))
                        }
                    }

                    // Summary label pills on canvas
                    ForEach(snapshot.summaries) { summary in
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
                            .scaleEffect(store.canvasScale)
                            .position(center)
                            .allowsHitTesting(false)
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
                    RoundedRectangle(cornerRadius: 4)
                        .fill(accentColor.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(accentColor.opacity(0.65), lineWidth: 1)
                        )
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }

                // 4. Bottom-Left Camera & Keyboard Hints HUD + Bottom-Right Interactive MiniMap
                HStack(alignment: .bottom) {
                    bottomLeftZoomBar(in: viewportSize)
                    Spacer()
                    if doc.annotations.showMiniMap {
                        miniMapOverlay(snapshot: snapshot, viewportSize: viewportSize)
                    }
                }
                .padding(14)
            }
            .background(
                MindMapTrackpadEventCatcher(
                    onScrollDelta: { dx, dy in
                        store.canvasOffset.width += dx
                        store.canvasOffset.height += dy
                    },
                    onMagnifyDelta: { magnification in
                        store.zoomBy(factor: 1.0 + magnification)
                    }
                )
            )
            .focusable()
            .focused($isCanvasKeyFocused)
            .focusEffectDisabled()
            .onKeyPress(.tab) {
                guard store.editingNodeId == nil else { return .ignored }
                store.addChildToFocused()
                return .handled
            }
            .onKeyPress(.return) {
                if store.editingNodeId != nil {
                    store.commitInlineEditing()
                    return .handled
                }
                store.addSiblingToFocused()
                return .handled
            }
            .onKeyPress(.space) {
                guard store.editingNodeId == nil else { return .ignored }
                store.beginInlineEditing()
                return .handled
            }
            .onKeyPress(.delete) {
                guard store.editingNodeId == nil else { return .ignored }
                store.deleteSelectedNodes()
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
            .onAppear {
                store.canvasViewportSize = viewportSize
                store.fitViewport(in: viewportSize)
                isCanvasKeyFocused = true
            }
            .onChange(of: viewportSize) { _, newSize in
                store.canvasViewportSize = newSize
            }
            .onChange(of: store.fitRequestToken) { _, _ in
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    store.fitViewport(in: viewportSize)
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

    // MARK: - Topic Node View & Drag-and-Drop Reparenting

    @ViewBuilder
    private func topicNodeView(
        node: MindMapNodeModel,
        doc: MindMapDocument,
        snapshot: MindMapLayoutSnapshot,
        frameSize: CGSize,
        isRoot: Bool,
        isSelected: Bool,
        isEditing: Bool,
        isDragging: Bool,
        dropZone: MindMapDropZoneKind?,
        isSearchMatch: Bool,
        isSearchDimmed: Bool,
        viewportSize: CGSize
    ) -> some View {
        let branchHex = snapshot.branchColorByNodeId[node.id] ?? "#E5A900"
        let branchColor = GraphTheme.swiftUIColor(hex: branchHex)
        let depth = snapshot.nodeDepths[node.id] ?? 0
        let hiddenCount = snapshot.hiddenDescendantCount[node.id] ?? 0
        let hasKids = !doc.children(of: node.id).isEmpty
        let numPrefix = snapshot.numberingByNodeId[node.id]
        let isDark = themePreset.isDarkCanvas(systemScheme: colorScheme)

        let cardFill: Color = {
            if isRoot {
                return GraphTheme.swiftUIColor(hex: themePreset.centralFillHex(for: colorScheme))
            }
            if let explicit = node.colorHex, depth == 1 {
                return GraphTheme.swiftUIColor(hex: explicit, opacity: isDark ? 0.24 : 0.13)
            }
            return isDark
                ? Color(red: 0.16, green: 0.17, blue: 0.19)
                : Color.white
        }()

        let titleInk: Color = {
            if isRoot {
                let cHex = themePreset.centralFillHex(for: colorScheme)
                let c = GraphTheme.parseHexColor(cHex)
                let lum = 0.2126 * c.red + 0.7152 * c.green + 0.0722 * c.blue
                return lum > 0.58 ? Color.black.opacity(0.88) : Color.white
            }
            return isDark ? Color.white.opacity(0.94) : Color.black.opacity(0.88)
        }()

        let cornerRadius: CGFloat = {
            switch node.resolvedShape {
            case .capsule: return frameSize.height * 0.5
            case .rectangle, .underline: return 6
            default: return isRoot ? 13 : 10
            }
        }()

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let stickerRaw = node.stickerRaw, let sticker = XmindSticker(rawValue: stickerRaw) {
                    Image(systemName: stickerSymbol(sticker))
                        .font(.system(size: isRoot ? 15 : 13, weight: .semibold))
                        .foregroundStyle(isRoot ? titleInk : branchColor)
                }

                if let marker = node.marker {
                    Text(marker.shortBadgeText)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(GraphTheme.swiftUIColor(hex: marker.badgeColorHex), in: Capsule())
                }

                if isEditing {
                    TextField("Topic", text: $store.inlineEditDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: isRoot ? 16.5 : (depth == 1 ? 14.5 : 13.5), weight: isRoot ? .bold : .semibold))
                        .foregroundStyle(titleInk)
                        .focused($isInlineFieldFocused)
                        .onAppear { isInlineFieldFocused = true }
                        .onSubmit { store.commitInlineEditing() }
                } else {
                    let fullTitle = (numPrefix != nil && !numPrefix!.isEmpty) ? "\(numPrefix!) \(node.displayTitle)" : node.displayTitle
                    Text(fullTitle)
                        .font(.system(size: isRoot ? 16.5 : (depth == 1 ? 14.5 : 13.5), weight: isRoot ? .bold : (depth == 1 ? .semibold : .medium)))
                        .foregroundStyle(titleInk)
                        .lineLimit(3)
                }

                Spacer(minLength: 0)

                if !node.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isRoot ? titleInk.opacity(0.8) : MindMapStudioPalette.secondaryInk)
                        .help(node.noteText)
                }

                // Provenance Jump Badges (Note / Study Excerpt / BlockPage)
                if let pageIdx = node.sourcePageIndex, let exId = node.linkedStudyExcerptId {
                    Button {
                        store.onNavigateToStudyExcerpt?(node.linkedStudyDocumentId ?? doc.linkedStudyDocId, exId, pageIdx)
                    } label: {
                        Text("P.\(pageIdx + 1)")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(branchColor.opacity(0.20), in: Capsule())
                            .foregroundStyle(isRoot ? titleInk : branchColor)
                    }
                    .buttonStyle(.plain)
                    .help("Jump to Study Document Page \(pageIdx + 1)")
                } else if let noteId = node.linkedNoteId {
                    Button {
                        store.onNavigateToNote?(noteId)
                    } label: {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(isRoot ? titleInk : branchColor)
                    }
                    .buttonStyle(.plain)
                    .help("Open Linked Note")
                } else if let bpId = node.linkedBlockPageId {
                    Button {
                        store.onNavigateToBlockPage?(bpId)
                    } label: {
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(isRoot ? titleInk : branchColor)
                    }
                    .buttonStyle(.plain)
                    .help("Open Linked Block Page")
                }

                // Fold / Unfold badge
                if hasKids && !isRoot {
                    Button {
                        store.mutateActiveDocument { draft in
                            draft.toggleCollapse(nodeId: node.id)
                        }
                    } label: {
                        Text(hiddenCount > 0 ? "\(hiddenCount)" : "−")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(hiddenCount > 0 ? .white : branchColor)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(hiddenCount > 0 ? branchColor : branchColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(hiddenCount > 0 ? "Expand \(hiddenCount) hidden topics" : "Collapse branch (⌘/)")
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

            if !node.labels.isEmpty || node.taskInfo != nil {
                HStack(spacing: 4) {
                    ForEach(node.labels.prefix(3), id: \.self) { label in
                        Text("#\(label)")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(branchColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(isRoot ? titleInk : branchColor)
                    }
                    if let task = node.taskInfo {
                        Text("\(task.progress)%")
                            .font(.system(size: 10, weight: .semibold))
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
                    color: Color.black.opacity(isDragging ? 0.20 : (isSelected ? 0.12 : 0.06)),
                    radius: isDragging ? 12 : (isSelected ? 6 : 3),
                    x: 0,
                    y: isDragging ? 6 : 2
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
                .stroke(
                    dropZone != nil
                        ? accentColor
                        : (isSelected ? accentColor : (isSearchMatch ? Color.orange : branchColor.opacity(isRoot ? 0 : 0.38))),
                    lineWidth: (dropZone != nil || isSelected || isSearchMatch) ? 2.2 : 1.0
                )
        )
        .overlay(alignment: dropZone == .before ? .top : (dropZone == .after ? .bottom : .trailing)) {
            if let dz = dropZone {
                dropZoneIndicator(dz)
            }
        }
        .opacity(isSearchDimmed ? 0.30 : (isDragging ? 0.88 : 1.0))
        .contentShape(Rectangle())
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
        .gesture(
            nodeDragGesture(for: node, doc: doc, snapshot: snapshot, in: viewportSize)
        )
        .contextMenu {
            Button("Edit Title (Space)") { store.beginInlineEditing(nodeId: node.id) }
            Button("Add Subtopic (Tab)") {
                store.selectNode(node.id)
                store.addChildToFocused()
            }
            if !isRoot {
                Button("Add Sibling Topic (Return)") {
                    store.selectNode(node.id)
                    store.addSiblingToFocused()
                }
            }
            if hasKids && !isRoot {
                Button(node.isCollapsed ? "Expand Subtree" : "Collapse Subtree") {
                    store.mutateActiveDocument { $0.toggleCollapse(nodeId: node.id) }
                }
            }
            Divider()
            Button(node.linkedNoteId == nil ? "Create / Bind Linked Note" : "Open Linked Note") {
                store.selectNode(node.id)
                store.bindOrCreateNoteForFocusedNode()
            }
            Button("Add Boundary") {
                store.selectNode(node.id)
                store.addBoundaryForSelection()
            }
            Button("Add Curly-Brace Summary") {
                store.selectNode(node.id)
                store.addSummaryForFocused()
            }
            Button("Connect Relationship…") {
                store.selectNode(node.id)
                store.beginRelationshipLinking()
            }
            Divider()
            Button("Copy Topic Style") {
                store.selectNode(node.id)
                store.copyFocusedStyle()
            }
            if store.styleClipboard != nil {
                Button("Paste Topic Style") {
                    store.selectNode(node.id)
                    store.pasteStyleToSelection()
                }
            }
            if !isRoot {
                Divider()
                Button("Detach as Floating Topic") {
                    let cur = snapshot.nodeCenters[node.id] ?? CGPoint(x: 280, y: -160)
                    store.detachOrMoveFloating(nodeId: node.id, to: CGPoint(x: cur.x + 60, y: cur.y - 40))
                }
                Button("Delete Subtree", role: .destructive) {
                    store.selectNode(node.id)
                    store.deleteSelectedNodes()
                }
            }
        }
    }

    @ViewBuilder
    private func dropZoneIndicator(_ zone: MindMapDropZoneKind) -> some View {
        switch zone {
        case .before, .after:
            Capsule()
                .fill(accentColor)
                .frame(height: 3.5)
                .padding(.horizontal, 6)
                .offset(y: zone == .before ? -5 : 5)
        case .child:
            Text("+ Child")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(accentColor, in: Capsule())
                .offset(x: 10)
        case .merge:
            Text("Merge")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.purple, in: Capsule())
        }
    }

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
                defer {
                    activeDraggingNodeId = nil
                    liveNodeDragDelta = .zero
                    liveDropTarget = nil
                }

                let originCenter = snapshot.nodeCenters[node.id] ?? .zero
                let worldCursor = CGPoint(
                    x: originCenter.x + value.translation.width / max(0.2, store.canvasScale),
                    y: originCenter.y + value.translation.height / max(0.2, store.canvasScale)
                )
                let optionHeld = NSEvent.modifierFlags.contains(.option)
                if optionHeld || (node.parentId == nil && liveDropTarget == nil) {
                    store.detachOrMoveFloating(nodeId: node.id, to: worldCursor)
                } else if let target = liveDropTarget {
                    store.applyDrop(draggedNodeId: node.id, onto: target)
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
                let base = pinchStartScale ?? 1.0
                store.canvasScale = min(2.4, max(0.30, base * mag))
            }
            .onEnded { _ in
                pinchStartScale = nil
            }
    }

    // MARK: - Vector Canvas Drawing Routines

    private func drawDotGrid(context: inout GraphicsContext, size: CGSize) {
        let step = max(16, 24 * store.canvasScale)
        let startX = (size.width * 0.5 + store.canvasOffset.width).truncatingRemainder(dividingBy: step)
        let startY = (size.height * 0.5 + store.canvasOffset.height).truncatingRemainder(dividingBy: step)
        let isDark = themePreset.isDarkCanvas(systemScheme: colorScheme)
        let dotColor = isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)

        var path = Path()
        var x = startX < 0 ? startX + step : startX
        while x < size.width {
            var y = startY < 0 ? startY + step : startY
            while y < size.height {
                path.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                y += step
            }
            x += step
        }
        context.fill(path, with: .color(dotColor))
    }

    private func drawBoundaries(context: inout GraphicsContext, boundaries: [MindMapResolvedBoundary]) {
        for b in boundaries {
            let color = GraphTheme.swiftUIColor(hex: b.colorHex)
            let rr = Path(roundedRect: b.rect, cornerRadius: 14, style: .continuous)
            context.fill(rr, with: .color(color.opacity(0.07)))
            let style = b.isDashed
                ? StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [6, 5])
                : StrokeStyle(lineWidth: 1.6, lineCap: .round)
            context.stroke(rr, with: .color(color.opacity(0.55)), style: style)

            if !b.title.isEmpty {
                let text = Text(b.title).font(.system(size: 11, weight: .bold)).foregroundColor(color)
                context.draw(text, at: CGPoint(x: b.rect.minX + 12, y: b.rect.minY + 10), anchor: .leading)
            }
        }
    }

    private func drawSpines(context: inout GraphicsContext, spines: [MindMapStructuralSpine]) {
        for spine in spines {
            let color = GraphTheme.swiftUIColor(hex: spine.colorHex)
            var path = Path()
            path.move(to: spine.start)
            path.addLine(to: spine.end)
            context.stroke(path, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
        }
    }

    private func drawEdges(context: inout GraphicsContext, edges: [MindMapRoutedEdge]) {
        for edge in edges {
            let color = GraphTheme.swiftUIColor(hex: edge.colorHex)
            switch edge.kind {
            case .taperedBezier:
                let normalStart = CGPoint(x: 0, y: edge.startWidth * 0.5)
                let normalEnd = CGPoint(x: 0, y: edge.endWidth * 0.5)
                var taper = Path()
                taper.move(to: CGPoint(x: edge.start.x, y: edge.start.y - normalStart.y))
                taper.addCurve(
                    to: CGPoint(x: edge.end.x, y: edge.end.y - normalEnd.y),
                    control1: CGPoint(x: edge.control1.x, y: edge.control1.y - normalStart.y * 0.6),
                    control2: CGPoint(x: edge.control2.x, y: edge.control2.y - normalEnd.y)
                )
                taper.addLine(to: CGPoint(x: edge.end.x, y: edge.end.y + normalEnd.y))
                taper.addCurve(
                    to: CGPoint(x: edge.start.x, y: edge.start.y + normalStart.y),
                    control1: CGPoint(x: edge.control2.x, y: edge.control2.y + normalEnd.y),
                    control2: CGPoint(x: edge.control1.x, y: edge.control1.y + normalStart.y * 0.6)
                )
                taper.closeSubpath()
                context.fill(taper, with: .color(color.opacity(0.88)))

            case .cubicBezier:
                var p = Path()
                p.move(to: edge.start)
                p.addCurve(to: edge.end, control1: edge.control1, control2: edge.control2)
                context.stroke(p, with: .color(color.opacity(0.86)), style: StrokeStyle(lineWidth: edge.endWidth, lineCap: .round))

            case .roundedElbow:
                var p = Path()
                p.move(to: edge.start)
                if let midX = edge.elbowMidX, edge.elbowMidY == nil {
                    p.addLine(to: CGPoint(x: midX, y: edge.start.y))
                    p.addLine(to: CGPoint(x: midX, y: edge.end.y))
                    p.addLine(to: edge.end)
                } else if let midY = edge.elbowMidY, edge.elbowMidX == nil {
                    p.addLine(to: CGPoint(x: edge.start.x, y: midY))
                    p.addLine(to: CGPoint(x: edge.end.x, y: midY))
                    p.addLine(to: edge.end)
                } else {
                    p.addLine(to: CGPoint(x: edge.elbowMidX ?? edge.start.x, y: edge.elbowMidY ?? edge.end.y))
                    p.addLine(to: edge.end)
                }
                context.stroke(p, with: .color(color.opacity(0.84)), style: StrokeStyle(lineWidth: edge.endWidth, lineCap: .round, lineJoin: .round))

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
                context.stroke(brace, with: .color(color), style: StrokeStyle(lineWidth: edge.startWidth, lineCap: .round, lineJoin: .round))

            case .fishboneRib, .straight:
                var p = Path()
                p.move(to: edge.start)
                p.addLine(to: edge.end)
                context.stroke(p, with: .color(color.opacity(0.88)), style: StrokeStyle(lineWidth: edge.startWidth, lineCap: .round))
            }
        }
    }

    private func drawSummaries(context: inout GraphicsContext, summaries: [MindMapResolvedSummary]) {
        for s in summaries {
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

    private func drawRelationships(context: inout GraphicsContext, relationships: [MindMapResolvedRelationship]) {
        for r in relationships {
            let color = GraphTheme.swiftUIColor(hex: r.colorHex)
            var p = Path()
            p.move(to: r.start)
            p.addCurve(to: r.end, control1: r.control1, control2: r.control2)
            let stroke = r.isDashed
                ? StrokeStyle(lineWidth: 2.0, lineCap: .round, dash: [6, 4])
                : StrokeStyle(lineWidth: 2.0, lineCap: .round)
            context.stroke(p, with: .color(color), style: stroke)

            if !r.label.isEmpty {
                let text = Text(r.label).font(.system(size: 11, weight: .semibold)).foregroundColor(color)
                context.draw(text, at: CGPoint(x: r.midPoint.x, y: r.midPoint.y - 10), anchor: .center)
            }
        }
    }

    // MARK: - Bottom HUD & Interactive Mini-Map

    private func bottomLeftZoomBar(in viewportSize: CGSize) -> some View {
        HStack(spacing: 6) {
            Button { store.zoomBy(factor: 0.85) } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)

            Text("\(Int(round(store.canvasScale * 100)))%")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .frame(minWidth: 44)

            Button { store.zoomBy(factor: 1.18) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)

            Divider().frame(height: 14)

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    store.fitViewport(in: viewportSize)
                }
            } label: {
                Image(systemName: "viewfinder")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("Fit Mind Map to Screen (⌘0)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(MindMapStudioPalette.hairline, lineWidth: 0.75))
    }

    private func miniMapOverlay(snapshot: MindMapLayoutSnapshot, viewportSize: CGSize) -> some View {
        let mapSize = CGSize(width: 176, height: 108)
        let bounds = snapshot.worldBounds
        let scale = min(
            (mapSize.width - 16) / max(100, bounds.width),
            (mapSize.height - 16) / max(80, bounds.height)
        )

        return Canvas { ctx, sz in
            let ox = sz.width * 0.5 - bounds.midX * scale
            let oy = sz.height * 0.5 - bounds.midY * scale

            for (_, nFrame) in snapshot.nodeFrames {
                let r = CGRect(
                    x: ox + nFrame.minX * scale,
                    y: oy + nFrame.minY * scale,
                    width: max(4, nFrame.width * scale),
                    height: max(2.5, nFrame.height * scale)
                )
                ctx.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(accentColor.opacity(0.65)))
            }

            // Visible viewport indicator rectangle
            let visTL = screenToWorld(.zero, in: viewportSize)
            let visBR = screenToWorld(CGPoint(x: viewportSize.width, y: viewportSize.height), in: viewportSize)
            let vRect = CGRect(
                x: ox + visTL.x * scale,
                y: oy + visTL.y * scale,
                width: max(12, (visBR.x - visTL.x) * scale),
                height: max(10, (visBR.y - visTL.y) * scale)
            )
            ctx.stroke(Path(roundedRect: vRect, cornerRadius: 3), with: .color(accentColor), lineWidth: 1.4)
        }
        .frame(width: mapSize.width, height: mapSize.height)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(MindMapStudioPalette.hairline, lineWidth: 0.8)
        )
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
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
    }

    private func stickerSymbol(_ sticker: XmindSticker) -> String {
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
                guard let self, let win = self.window, event.window === win else { return event }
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
                guard let self, let win = self.window, event.window === win else { return event }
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
