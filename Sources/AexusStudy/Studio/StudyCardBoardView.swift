import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - MarginNote High-Performance GPU Mind Map Board & Color Groups View

public enum StudyCardBoardPresentation: String, CaseIterable, Identifiable, Sendable {
    case treeCanvas
    case colorSwimlanes

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .treeCanvas: return L10n.t("思维导图", "Mind Map")
        case .colorSwimlanes: return L10n.t("色标分组", "Color Groups")
        }
    }

    public var systemImage: String {
        switch self {
        case .treeCanvas: return "point.3.connected.trianglepath.dotted"
        case .colorSwimlanes: return "rectangle.split.3x1"
        }
    }
}

public struct StudyCardBoardView: View {
    public let nodes: [StudyTreeNodeInput]
    @Binding public var selectedNodeId: UUID?
    public let accentColor: Color
    private let externalZoomScale: Binding<CGFloat>?

    public var onSelectNode: (UUID) -> Void
    public var onOpenInspector: (UUID) -> Void
    public var onJumpToSource: (UUID) -> Void
    public var onToggleCollapse: (UUID) -> Void
    public var onAddCard: (_ parentId: UUID?) -> Void
    public var onAddSibling: ((_ siblingOfId: UUID) -> Void)?
    public var onInlineEdit: ((_ id: UUID, _ newTitle: String, _ newComment: String) -> Void)?
    public var onReparent: (_ draggedId: UUID, _ newParentId: UUID?) -> Void
    public var onChangeColor: (_ id: UUID, _ colorHex: String) -> Void
    /// Retained for source compatibility only — not exposed in UI.
    public var onCreateFlashcard: (UUID) -> Void
    public var onSendToNote: ((UUID) -> Void)?
    public var onSendToMindMap: ((UUID) -> Void)?
    public var onDeleteNode: ((UUID) -> Void)?
    public var onSendAllToMindMap: (() -> Void)?

    @ObservedObject private var i18n = AexusLocalization.shared

    @State private var presentation: StudyCardBoardPresentation = .treeCanvas
    @State private var searchQuery: String = ""
    @State private var colorFilterHex: String? = nil
    @State private var isFilterPopoverPresented: Bool = false
    @State private var localZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var livePanDelta: CGSize = .zero
    @State private var liveMagnifyFactor: CGFloat = 1.0
    @State private var lastViewportSize: CGSize = CGSize(width: 720, height: 560)
    @State private var hasInitializedCamera: Bool = false
    @State private var hasUserInteractedWithCamera: Bool = false

    @State private var editingCardId: UUID? = nil
    @State private var dropTargetSwatchHex: String? = nil
    @State private var isCanvasRootDropTargeted: Bool = false

    @State private var layoutCache = StudyBoardSnapshotCache()

    private var baseZoomScale: CGFloat {
        externalZoomScale?.wrappedValue ?? localZoomScale
    }

    private var effectiveZoom: CGFloat {
        min(2.0, max(0.20, baseZoomScale * liveMagnifyFactor))
    }

    private var effectivePan: CGSize {
        CGSize(width: panOffset.width + livePanDelta.width, height: panOffset.height + livePanDelta.height)
    }

    private func setZoomScale(_ next: CGFloat) {
        let clamped = min(2.0, max(0.20, round(next * 100) / 100))
        if let externalZoomScale {
            externalZoomScale.wrappedValue = clamped
        } else {
            localZoomScale = clamped
        }
    }

    public init(
        nodes: [StudyTreeNodeInput],
        selectedNodeId: Binding<UUID?>,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        zoomScale: Binding<CGFloat>? = nil,
        onSelectNode: @escaping (UUID) -> Void = { _ in },
        onOpenInspector: @escaping (UUID) -> Void = { _ in },
        onJumpToSource: @escaping (UUID) -> Void = { _ in },
        onToggleCollapse: @escaping (UUID) -> Void = { _ in },
        onAddCard: @escaping (_ parentId: UUID?) -> Void = { _ in },
        onAddSibling: ((_ siblingOfId: UUID) -> Void)? = nil,
        onInlineEdit: ((_ id: UUID, _ newTitle: String, _ newComment: String) -> Void)? = nil,
        onReparent: @escaping (_ draggedId: UUID, _ newParentId: UUID?) -> Void = { _, _ in },
        onChangeColor: @escaping (_ id: UUID, _ colorHex: String) -> Void = { _, _ in },
        onCreateFlashcard: @escaping (UUID) -> Void = { _ in },
        onSendToNote: ((UUID) -> Void)? = nil,
        onSendToMindMap: ((UUID) -> Void)? = nil,
        onDeleteNode: ((UUID) -> Void)? = nil,
        onSendAllToMindMap: (() -> Void)? = nil
    ) {
        self.nodes = nodes
        self._selectedNodeId = selectedNodeId
        self.accentColor = accentColor
        self.externalZoomScale = zoomScale
        self.onSelectNode = onSelectNode
        self.onOpenInspector = onOpenInspector
        self.onJumpToSource = onJumpToSource
        self.onToggleCollapse = onToggleCollapse
        self.onAddCard = onAddCard
        self.onAddSibling = onAddSibling
        self.onInlineEdit = onInlineEdit
        self.onReparent = onReparent
        self.onChangeColor = onChangeColor
        self.onCreateFlashcard = onCreateFlashcard
        self.onSendToNote = onSendToNote
        self.onSendToMindMap = onSendToMindMap
        self.onDeleteNode = onDeleteNode
        self.onSendAllToMindMap = onSendAllToMindMap
    }

    // MARK: - Cached Layout Computation

    private var resolvedSnapshot: StudyBoardSnapshot {
        layoutCache.resolve(nodes: nodes, searchQuery: searchQuery, colorFilterHex: colorFilterHex)
    }

    // MARK: - Body (Single Calm Canvas — Zero Stacked Full-Width Toolbars!)

    public var body: some View {
        let _ = i18n.isEnglish
        let snapshot = resolvedSnapshot
        ZStack {
            StudyDesignTokens.canvasBackground

            if snapshot.filteredNodes.isEmpty {
                emptyBoardState
            } else {
                switch presentation {
                case .treeCanvas:
                    gpuMindMapViewport(snapshot: snapshot)
                case .colorSwimlanes:
                    colorSwimlanesBoard(filteredNodes: snapshot.filteredNodes)
                }
            }

            // Quiet Floating Controls (hidden completely on empty canvas for calm whitespace)
            if !nodes.isEmpty {
                VStack {
                    HStack {
                        nodeCountPill(count: snapshot.filteredNodes.count)
                        Spacer()
                        floatingTopRightControls
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                    Spacer()

                    // Floating Bottom-Right Zoom & Fit Capsule (Tree Canvas only)
                    if presentation == .treeCanvas && !snapshot.filteredNodes.isEmpty {
                        HStack {
                            Spacer()
                            floatingZoomControls
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 14)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onChange(of: nodes) { oldNodes, newNodes in
            let oldIds = Set(oldNodes.map(\.id))
            let newIds = Set(newNodes.map(\.id))
            let switchedDocument = !newIds.isEmpty && (oldIds.isEmpty || oldIds.isDisjoint(with: newIds))
            if switchedDocument {
                editingCardId = nil
                hasUserInteractedWithCamera = false
                fitAllNodesInViewport(viewport: lastViewportSize, animated: false)
            }
        }
    }

    // MARK: - Quiet Floating Glass Controls

    private var hasActiveFilter: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || colorFilterHex != nil
    }

    private func nodeCountPill(count: Int) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(accentColor)
            Text(L10n.t("\(count) 张导图卡片", "\(count) Cards"))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(StudyDesignTokens.secondaryText)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(AexusTokens.glassBorder, lineWidth: 0.7))
        .shadow(color: Color.black.opacity(0.05), radius: 5, y: 2)
    }

    private var floatingTopRightControls: some View {
        HStack(spacing: 4) {
            // Unified Keyword + Color Filter Button (avoids stacking a 2nd magnifying glass below Reader's Find icon)
            Button { isFilterPopoverPresented.toggle() } label: {
                Group {
                    if let activeHex = colorFilterHex {
                        Circle()
                            .fill(Color(studyHex: activeHex))
                            .frame(width: 10.5, height: 10.5)
                            .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.7))
                    } else {
                        Image(systemName: hasActiveFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(hasActiveFilter ? accentColor : StudyDesignTokens.secondaryText)
                    }
                }
                .frame(width: 24, height: 24)
                .background(hasActiveFilter ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear, in: Circle())
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 12, showHoverBackground: !hasActiveFilter))
            .help(L10n.t("按关键词或颜色筛选导图卡片", "Filter Cards by Keyword or Color"))
            .studyPointingHand()
            .popover(isPresented: $isFilterPopoverPresented, arrowEdge: .bottom) {
                boardFilterPopover
            }

            StudyHairlineDivider(axis: .vertical).frame(height: 14)

            // Map vs Color Groups toggle
            Button {
                withAnimation(StudyDesignTokens.microSpring) {
                    presentation = presentation == .treeCanvas ? .colorSwimlanes : .treeCanvas
                }
            } label: {
                Image(systemName: presentation == .treeCanvas ? "rectangle.split.3x1" : "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(presentation == .colorSwimlanes ? accentColor : StudyDesignTokens.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(presentation == .colorSwimlanes ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear, in: Circle())
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 12, showHoverBackground: true))
            .help(presentation == .treeCanvas ? L10n.t("切换为色标分组视图", "Switch to Color Groups") : L10n.t("切换为思维导图视图", "Switch to Mind Map"))
            .studyPointingHand()

            // Quick Add Card
            Button {
                withAnimation(StudyDesignTokens.microSpring) {
                    onAddCard(selectedNodeId)
                }
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .bold))
                    Text(L10n.t("新建", "New"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .fixedSize()
                }
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(accentColor.opacity(0.16), in: Capsule())
                .foregroundStyle(accentColor)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 12, showHoverBackground: false))
            .help(selectedNodeId != nil ? L10n.t("在选中卡片下新建子节点", "Add Child Card") : L10n.t("新建根卡片", "New Root Card"))
            .studyPointingHand()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(AexusTokens.glassBorder, lineWidth: 0.7))
        .shadow(color: Color.black.opacity(0.06), radius: 6, y: 2)
    }

    private var floatingZoomControls: some View {
        HStack(spacing: 2) {
            Button {
                hasUserInteractedWithCamera = true
                zoomAroundCenter(to: baseZoomScale - 0.15)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 12, showHoverBackground: true))
            .help(L10n.t("缩小画布", "Zoom Out"))
            .studyPointingHand()

            Button {
                hasUserInteractedWithCamera = true
                withAnimation(StudyDesignTokens.microSpring) {
                    setZoomScale(1.0)
                    panOffset = .zero
                }
            } label: {
                Text("\(Int(round(effectiveZoom * 100)))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .frame(minWidth: 38, minHeight: 24)
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 12, showHoverBackground: true))
            .help(L10n.t("重置为 100%", "Reset to 100%"))
            .studyPointingHand()

            Button {
                hasUserInteractedWithCamera = true
                zoomAroundCenter(to: baseZoomScale + 0.15)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 12, showHoverBackground: true))
            .help(L10n.t("放大画布", "Zoom In"))
            .studyPointingHand()

            StudyHairlineDivider(axis: .vertical).frame(height: 14).padding(.horizontal, 2)

            Button {
                hasUserInteractedWithCamera = false
                fitAllNodesInViewport(viewport: lastViewportSize, animated: true)
            } label: {
                Image(systemName: "viewfinder")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 26, height: 24)
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 12, showHoverBackground: true))
            .help(L10n.t("适应画布显示全部卡片", "Fit All Cards"))
            .studyPointingHand()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .foregroundStyle(StudyDesignTokens.secondaryText)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(AexusTokens.glassBorder, lineWidth: 0.7))
        .shadow(color: Color.black.opacity(0.06), radius: 6, y: 2)
    }

    private var boardFilterPopover: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(L10n.t("筛选导图卡片", "Filter Cards"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                Spacer()
                if hasActiveFilter {
                    Button {
                        searchQuery = ""
                        colorFilterHex = nil
                    } label: {
                        Text(L10n.t("清除全部", "Clear All"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                TextField(L10n.t("输入标题、引文或标签…", "Filter by title, quote, or tag…"), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 7) {
                Text(L10n.t("高亮颜色", "Highlight Color"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)

                HStack(spacing: 8) {
                    ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                        let isSelected = colorFilterHex?.caseInsensitiveCompare(swatch.hex) == .orderedSame
                        Button {
                            colorFilterHex = isSelected ? nil : swatch.hex
                        } label: {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? StudyDesignTokens.primaryText : Color.black.opacity(0.14), lineWidth: isSelected ? 2 : 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                        .help(swatch.localizedLabel)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 232)
    }

    // MARK: - Mode 1: Single-Pass Viewport-Culled GPU Mind Map Canvas

    private func gpuMindMapViewport(snapshot: StudyBoardSnapshot) -> some View {
        let layout = snapshot.layout
        let zoom = effectiveZoom
        let pan = effectivePan

        return GeometryReader { geo in
            let viewport = geo.size
            let cullMargin: CGFloat = 240
            let cullRect = CGRect(
                x: -cullMargin,
                y: -cullMargin,
                width: viewport.width + cullMargin * 2,
                height: viewport.height + cullMargin * 2
            )

            // Only mount SwiftUI views for cards intersecting the viewport + margin
            let visiblePlacements = layout.placements.filter { placement in
                let screenRect = CGRect(
                    x: placement.frame.minX * zoom + pan.width,
                    y: placement.frame.minY * zoom + pan.height,
                    width: placement.frame.width * zoom,
                    height: placement.frame.height * zoom
                )
                return screenRect.intersects(cullRect)
            }

            ZStack(alignment: .topLeading) {
                // Single-pass viewport-sized Canvas: O(viewport) dot grid + culled smooth cubic Bezier connectors
                Canvas(opaque: false, rendersAsynchronously: false) { context, size in
                    let rawStep = 24 * zoom
                    if rawStep >= 10 {
                        let startX = pan.width.truncatingRemainder(dividingBy: rawStep)
                        let startY = pan.height.truncatingRemainder(dividingBy: rawStep)
                        let ox = startX < 0 ? startX + rawStep : startX
                        let oy = startY < 0 ? startY + rawStep : startY
                        let dotRadius: CGFloat = max(0.75, min(1.15, 0.95 * zoom))
                        let dotDiameter = dotRadius * 2

                        var dotPath = Path()
                        var x = ox
                        while x < size.width {
                            var y = oy
                            while y < size.height {
                                dotPath.addEllipse(in: CGRect(x: x - dotRadius, y: y - dotRadius, width: dotDiameter, height: dotDiameter))
                                y += rawStep
                            }
                            x += rawStep
                        }
                        context.fill(dotPath, with: .color(Color.secondary.opacity(0.11)))
                    }

                    // Draw only edges intersecting viewport bounds
                    let edgeCull = CGRect(x: -90, y: -90, width: size.width + 180, height: size.height + 180)
                    let baseStrokeWidth = max(1.3, 1.85 * zoom)
                    let dotR = max(2.0, 2.6 * zoom)

                    for edge in layout.edges {
                        let p0 = CGPoint(x: edge.start.x * zoom + pan.width, y: edge.start.y * zoom + pan.height)
                        let p1 = CGPoint(x: edge.end.x * zoom + pan.width, y: edge.end.y * zoom + pan.height)
                        let minX = min(p0.x, p1.x)
                        let maxX = max(p0.x, p1.x)
                        let minY = min(p0.y, p1.y)
                        let maxY = max(p0.y, p1.y)
                        let edgeBox = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
                        guard edgeBox.intersects(edgeCull) else { continue }

                        let c1 = CGPoint(x: edge.control1.x * zoom + pan.width, y: edge.control1.y * zoom + pan.height)
                        let c2 = CGPoint(x: edge.control2.x * zoom + pan.width, y: edge.control2.y * zoom + pan.height)

                        var path = Path()
                        path.move(to: p0)
                        path.addCurve(to: p1, control1: c1, control2: c2)

                        let isHighlighted = selectedNodeId == edge.fromId || selectedNodeId == edge.toId
                        let curveColor = Color(studyHex: edge.colorHex).opacity(isHighlighted ? 0.85 : 0.44)
                        context.stroke(
                            path,
                            with: .color(curveColor),
                            style: StrokeStyle(lineWidth: isHighlighted ? baseStrokeWidth * 1.25 : baseStrokeWidth, lineCap: .round)
                        )

                        // Subtle endpoint anchor dots
                        context.fill(
                            Path(ellipseIn: CGRect(x: p0.x - dotR, y: p0.y - dotR, width: dotR * 2, height: dotR * 2)),
                            with: .color(curveColor)
                        )
                        context.fill(
                            Path(ellipseIn: CGRect(x: p1.x - dotR, y: p1.y - dotR, width: dotR * 2, height: dotR * 2)),
                            with: .color(curveColor)
                        )
                    }
                }
                .frame(width: viewport.width, height: viewport.height)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    TapGesture().onEnded {
                        editingCardId = nil
                        selectedNodeId = nil
                    }
                )
                .gesture(
                    DragGesture(minimumDistance: 3)
                        .onChanged { value in
                            hasUserInteractedWithCamera = true
                            livePanDelta = value.translation
                        }
                        .onEnded { value in
                            panOffset.width += value.translation.width
                            panOffset.height += value.translation.height
                            livePanDelta = .zero
                        }
                )
                .dropDestination(for: String.self) { items, _ in
                    isCanvasRootDropTargeted = false
                    guard let raw = items.first, let draggedId = UUID(uuidString: raw) else { return false }
                    // Dropping a card onto empty canvas promotes it to a root card
                    onReparent(draggedId, nil)
                    return true
                } isTargeted: { targeted in
                    isCanvasRootDropTargeted = targeted
                }

                // Viewport-culled isolated cards (hovering a card never triggers Canvas or sibling redraws!)
                ForEach(visiblePlacements) { placement in
                    let centerX = (placement.frame.minX + placement.frame.width * 0.5) * zoom + pan.width
                    let centerY = (placement.frame.minY + placement.frame.height * 0.5) * zoom + pan.height

                    StudyMindMapCardView(
                        placement: placement,
                        isSelected: selectedNodeId == placement.id,
                        isEditing: editingCardId == placement.id,
                        accentColor: accentColor,
                        onSelect: {
                            editingCardId = nil
                            selectedNodeId = placement.id
                            onSelectNode(placement.id)
                        },
                        onStartInlineEdit: {
                            selectedNodeId = placement.id
                            onSelectNode(placement.id)
                            editingCardId = placement.id
                        },
                        onCommitInlineEdit: { newTitle, newComment in
                            editingCardId = nil
                            onInlineEdit?(placement.id, newTitle, newComment)
                        },
                        onCancelInlineEdit: {
                            editingCardId = nil
                        },
                        onOpenInspector: {
                            editingCardId = nil
                            selectedNodeId = placement.id
                            onSelectNode(placement.id)
                            onOpenInspector(placement.id)
                        },
                        onJumpToSource: {
                            selectedNodeId = placement.id
                            onSelectNode(placement.id)
                            onJumpToSource(placement.id)
                        },
                        onToggleCollapse: {
                            withAnimation(StudyDesignTokens.microSpring) {
                                onToggleCollapse(placement.id)
                            }
                        },
                        onAddChild: {
                            onAddCard(placement.id)
                        },
                        onAddSibling: {
                            if let onAddSibling {
                                onAddSibling(placement.id)
                            } else {
                                onAddCard(placement.node.parentId)
                            }
                        },
                        onReparentHere: { draggedId in
                            onReparent(draggedId, placement.id)
                        },
                        onChangeColor: { hex in
                            onChangeColor(placement.id, hex)
                        },
                        onSendToNote: onSendToNote.map { cb in { cb(placement.id) } },
                        onSendToMindMap: onSendToMindMap.map { cb in { cb(placement.id) } },
                        onDelete: onDeleteNode.map { cb in { cb(placement.id) } }
                    )
                    .frame(width: placement.frame.width, height: placement.frame.height)
                    .scaleEffect(zoom, anchor: .center)
                    .position(x: centerX, y: centerY)
                }

                // Native macOS trackpad 2-finger pan + cursor-anchored pinch/option-wheel zoom interceptor
                StudyMindMapTrackpadBridge(
                    onPanDelta: { dx, dy in
                        hasUserInteractedWithCamera = true
                        panOffset.width += dx
                        panOffset.height += dy
                    },
                    onZoomDelta: { factor, cursorInView in
                        hasUserInteractedWithCamera = true
                        applyAnchoredZoom(factor: factor, anchor: cursorInView)
                    }
                )
                .allowsHitTesting(false)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isCanvasRootDropTargeted ? accentColor.opacity(0.45) : Color.clear, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(6)
                    .allowsHitTesting(false)
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { val in
                        hasUserInteractedWithCamera = true
                        liveMagnifyFactor = val
                    }
                    .onEnded { val in
                        let target = min(2.0, max(0.20, baseZoomScale * val))
                        liveMagnifyFactor = 1.0
                        zoomAroundCenter(to: target)
                    }
            )
            .onAppear {
                lastViewportSize = viewport
                if (!hasInitializedCamera || !hasUserInteractedWithCamera) && !layout.placements.isEmpty {
                    hasInitializedCamera = true
                    fitAllNodesInViewport(viewport: viewport, animated: false, snapshot: snapshot)
                }
            }
            .onChange(of: viewport) { oldSize, newSize in
                lastViewportSize = newSize
                let sizeChanged = abs(newSize.width - oldSize.width) > 12 || abs(newSize.height - oldSize.height) > 12
                if sizeChanged && !hasUserInteractedWithCamera && !layout.placements.isEmpty {
                    fitAllNodesInViewport(viewport: newSize, animated: false, snapshot: snapshot)
                }
            }
        }
    }

    private func zoomAroundCenter(to targetZoom: CGFloat) {
        let clamped = min(2.0, max(0.20, round(targetZoom * 100) / 100))
        let factor = clamped / max(0.01, baseZoomScale)
        let center = CGPoint(x: lastViewportSize.width * 0.5, y: lastViewportSize.height * 0.5)
        withAnimation(StudyDesignTokens.microSpring) {
            applyAnchoredZoom(factor: factor, anchor: center)
        }
    }

    private func applyAnchoredZoom(factor: CGFloat, anchor: CGPoint) {
        let oldZoom = baseZoomScale
        let newZoom = min(2.0, max(0.20, oldZoom * factor))
        let actualRatio = newZoom / max(0.01, oldZoom)
        panOffset.width = anchor.x - (anchor.x - panOffset.width) * actualRatio
        panOffset.height = anchor.y - (anchor.y - panOffset.height) * actualRatio
        setZoomScale(newZoom)
    }

    private func fitAllNodesInViewport(
        viewport: CGSize,
        animated: Bool,
        snapshot: StudyBoardSnapshot? = nil
    ) {
        guard let fit = (snapshot ?? resolvedSnapshot).fit(in: viewport) else { return }
        if animated {
            withAnimation(StudyDesignTokens.panelSpring) {
                setZoomScale(fit.zoom)
                panOffset = fit.pan
            }
        } else {
            setZoomScale(fit.zoom)
            panOffset = fit.pan
        }
    }

    // MARK: - Mode 2: Refined Highlight Color Swimlanes

    private func colorSwimlanesBoard(filteredNodes: [StudyTreeNodeInput]) -> some View {
        let activeSwatches = StudyDesignTokens.highlightSwatches.filter { swatch in
            filteredNodes.contains {
                StudyDesignTokens.normalizedHighlightHex($0.colorHex).caseInsensitiveCompare(swatch.hex) == .orderedSame
            }
        }
        let columns = activeSwatches.isEmpty ? Array(StudyDesignTokens.highlightSwatches.prefix(4)) : activeSwatches

        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(columns) { swatch in
                    let laneCards = filteredNodes
                        .filter { StudyDesignTokens.normalizedHighlightHex($0.colorHex).caseInsensitiveCompare(swatch.hex) == .orderedSame }
                        .sorted { $0.pageIndex < $1.pageIndex }
                    let isTargeted = dropTargetSwatchHex == swatch.hex

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 8.5, height: 8.5)
                            Text(swatch.localizedLabel)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(StudyDesignTokens.primaryText)
                            Text("\(laneCards.count)")
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(StudyDesignTokens.secondarySurface, in: Capsule())
                                .foregroundStyle(StudyDesignTokens.secondaryText)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 11)

                        ScrollView(.vertical) {
                            LazyVStack(spacing: 8) {
                                ForEach(laneCards) { item in
                                    StudySwimlaneCardView(
                                        item: item,
                                        barColor: swatch.color,
                                        isSelected: selectedNodeId == item.id,
                                        accentColor: accentColor,
                                        onSelect: {
                                            selectedNodeId = item.id
                                            onSelectNode(item.id)
                                        },
                                        onOpenInspector: {
                                            selectedNodeId = item.id
                                            onSelectNode(item.id)
                                            onOpenInspector(item.id)
                                        },
                                        onJumpToSource: {
                                            selectedNodeId = item.id
                                            onSelectNode(item.id)
                                            onJumpToSource(item.id)
                                        },
                                        onChangeColor: { hex in
                                            onChangeColor(item.id, hex)
                                        },
                                        onSendToNote: onSendToNote.map { cb in { cb(item.id) } },
                                        onSendToMindMap: onSendToMindMap.map { cb in { cb(item.id) } },
                                        onDelete: onDeleteNode.map { cb in { cb(item.id) } }
                                    )
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.bottom, 12)
                        }
                    }
                    .frame(width: 268)
                    .frame(maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                            .fill(StudyDesignTokens.sidebarBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                            .stroke(isTargeted ? swatch.color : StudyDesignTokens.subtleBorder, lineWidth: isTargeted ? 1.8 : 0.7)
                    )
                    .dropDestination(for: String.self) { items, _ in
                        dropTargetSwatchHex = nil
                        guard let raw = items.first, let draggedId = UUID(uuidString: raw) else { return false }
                        onChangeColor(draggedId, swatch.hex)
                        return true
                    } isTargeted: { targeted in
                        withAnimation(StudyDesignTokens.microSpring) {
                            dropTargetSwatchHex = targeted ? swatch.hex : (dropTargetSwatchHex == swatch.hex ? nil : dropTargetSwatchHex)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 52)
            .padding(.bottom, 14)
        }
    }

    // MARK: - Calm Empty State

    private var emptyBoardState: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.11))
                    .frame(width: 52, height: 52)
                Image(systemName: nodes.isEmpty ? "point.3.connected.trianglepath.dotted" : "magnifyingglass")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(accentColor)
            }

            Text(nodes.isEmpty
                 ? L10n.t("开始构建你的阅读思维导图", "Start Your Reading Mind Map")
                 : L10n.t("没有匹配的卡片", "No Matching Cards"))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            Text(nodes.isEmpty
                 ? L10n.t("在左侧阅读时划词高亮或框选图表，摘录将自动生成导图卡片并支持回跳原文。", "Highlight text or crop diagrams while reading to automatically create linked mind map cards.")
                 : L10n.t("清空搜索词或重置高亮颜色筛选即可恢复全部卡片。", "Clear search or color filters to show all cards."))
                .font(.system(size: 12))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .multilineTextAlignment(.center)
                .lineSpacing(2.5)
                .frame(maxWidth: 300)

            if nodes.isEmpty {
                Button { onAddCard(nil) } label: {
                    Label(L10n.t("新建首张导图卡片", "New Mind Map Card"), systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8, showHoverBackground: false))
                .studyPointingHand()
            } else {
                Button {
                    searchQuery = ""
                    colorFilterHex = nil
                } label: {
                    Text(L10n.t("清除筛选", "Clear Filters"))
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(StudyDesignTokens.secondarySurface, in: Capsule())
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

// MARK: - Isolated Card View (Zero Parent State Thrashing on Hover + Inline Editing)

private struct StudyMindMapCardView: View {
    let placement: StudyBoardCardPlacement
    let isSelected: Bool
    let isEditing: Bool
    let accentColor: Color

    let onSelect: () -> Void
    let onStartInlineEdit: () -> Void
    let onCommitInlineEdit: (String, String) -> Void
    let onCancelInlineEdit: () -> Void
    let onOpenInspector: () -> Void
    let onJumpToSource: () -> Void
    let onToggleCollapse: () -> Void
    let onAddChild: () -> Void
    let onAddSibling: () -> Void
    let onReparentHere: (UUID) -> Void
    let onChangeColor: (String) -> Void
    let onSendToNote: (() -> Void)?
    let onSendToMindMap: (() -> Void)?
    let onDelete: (() -> Void)?

    @ObservedObject private var i18n = AexusLocalization.shared
    @State private var isHovered: Bool = false
    @State private var isDropTargeted: Bool = false
    @State private var titleDraft: String = ""
    @State private var commentDraft: String = ""
    @FocusState private var isTitleFocused: Bool

    var body: some View {
        let _ = i18n.isEnglish
        let item = placement.node
        let colorHex = StudyDesignTokens.normalizedHighlightHex(item.colorHex)
        let barColor = Color(studyHex: colorHex)
        let displayTitle = item.title.isEmpty
            ? (item.quoteText.isEmpty ? L10n.t("未命名卡片", "Untitled Card") : String(item.quoteText.prefix(42)))
            : item.title

        HStack(alignment: .top, spacing: 10) {
            // Soft semantic left accent strip (Apple/Craft elegance — never garish neon boxes)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(barColor)
                .frame(width: 3.5)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                if isEditing {
                    inlineEditorContent(barColor: barColor)
                } else {
                    // Header row: Title + clickable Source anchor badge + Collapse pill
                    HStack(alignment: .center, spacing: 5) {
                        Text(displayTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(StudyDesignTokens.primaryText)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Button(action: onJumpToSource) {
                            HStack(spacing: 2.5) {
                                if isHovered || isSelected {
                                    Image(systemName: "arrow.up.backward")
                                        .font(.system(size: 8.5, weight: .bold))
                                }
                                Text("P.\(item.pageIndex + 1)")
                                    .font(.system(size: 10, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2)
                            .background(
                                (isHovered || isSelected ? barColor.opacity(0.16) : StudyDesignTokens.secondarySurface),
                                in: Capsule()
                            )
                            .foregroundStyle(isHovered || isSelected ? StudyDesignTokens.primaryText : StudyDesignTokens.tertiaryText)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.t("回跳至原文第 \(item.pageIndex + 1) 页", "Jump to Source Page \(item.pageIndex + 1)"))
                        .studyPointingHand()

                        if placement.childCount > 0 {
                            Button(action: onToggleCollapse) {
                                Text(item.isCollapsed ? "+\(placement.childCount)" : "−")
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1.5)
                                    .background(StudyDesignTokens.secondarySurface, in: Capsule())
                                    .foregroundStyle(StudyDesignTokens.secondaryText)
                            }
                            .buttonStyle(.plain)
                            .help(item.isCollapsed ? L10n.t("展开子节点", "Expand Branch") : L10n.t("折叠子节点", "Collapse Branch"))
                            .studyPointingHand()
                        }
                    }

                    // Async non-blocking snapshot thumbnail
                    if let snapPath = item.snapshotImagePath, !snapPath.isEmpty {
                        StudyAsyncSnapshotImageView(path: snapPath, height: 68, cornerRadius: 6)
                    }

                    // Quote / Note body snippet
                    let bodyText = !item.quoteText.isEmpty ? item.quoteText : item.commentText
                    if !bodyText.isEmpty {
                        Text(bodyText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                            .lineSpacing(1.6)
                            .lineLimit(item.hasSnapshot ? 2 : 3)
                    }

                    Spacer(minLength: 0)

                    // Quiet Footer: Clean Tags + Minimal Hover Quick Actions (NO Flashcard button!)
                    HStack(spacing: 4) {
                        ForEach(item.tags.prefix(2), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(barColor.opacity(0.10), in: Capsule())
                                .foregroundStyle(StudyDesignTokens.secondaryText)
                        }

                        Spacer(minLength: 2)

                        if isHovered || isSelected {
                            HStack(spacing: 3) {
                                microIconButton("plus", help: L10n.t("新建子卡片", "Add Child Card"), tint: accentColor, action: onAddChild)
                                microIconButton("arrow.turn.down.right", help: L10n.t("新建同级卡片", "Add Sibling Card"), action: onAddSibling)
                                microIconButton("pencil", help: L10n.t("双击行内编辑", "Inline Edit"), action: onStartInlineEdit)
                                microIconButton("slider.horizontal.3", help: L10n.t("卡片详情", "Card Details"), action: onOpenInspector)
                            }
                        }
                    }
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
                .shadow(color: Color.black.opacity(isSelected ? 0.09 : 0.045), radius: 2.5, x: 0, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                .stroke(
                    isDropTargeted ? accentColor : (isSelected ? barColor : (isHovered ? barColor.opacity(0.45) : StudyDesignTokens.subtleBorder)),
                    lineWidth: isDropTargeted ? 2.0 : (isSelected ? 1.4 : 0.75)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .studyPointingHand()
        .onTapGesture(count: 2) {
            onStartInlineEdit()
        }
        .onTapGesture {
            onSelect()
        }
        .onChange(of: isEditing) { _, active in
            if active {
                titleDraft = item.title
                commentDraft = item.commentText
                isTitleFocused = true
            }
        }
        .draggable(item.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            isDropTargeted = false
            guard let raw = items.first, let draggedId = UUID(uuidString: raw), draggedId != item.id else {
                return false
            }
            onReparentHere(draggedId)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .contextMenu {
            cardContextMenu(item: item)
        }
    }

    private func inlineEditorContent(barColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(L10n.t("卡片标题…", "Card title…"), text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .focused($isTitleFocused)
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)
                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .onSubmit {
                    onCommitInlineEdit(titleDraft, commentDraft)
                }
                .onExitCommand {
                    onCancelInlineEdit()
                }

            TextField(L10n.t("简短批注…", "Quick note…"), text: $commentDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)
                .background(StudyDesignTokens.secondarySurface.opacity(0.7), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .onSubmit {
                    onCommitInlineEdit(titleDraft, commentDraft)
                }
                .onExitCommand {
                    onCancelInlineEdit()
                }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Spacer()
                Button(L10n.t("取消", "Cancel")) {
                    onCancelInlineEdit()
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .buttonStyle(.plain)

                Button(L10n.t("保存", "Save")) {
                    onCommitInlineEdit(titleDraft, commentDraft)
                }
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(barColor.opacity(0.18), in: Capsule())
                .foregroundStyle(StudyDesignTokens.primaryText)
                .buttonStyle(.plain)
            }
        }
    }

    private func microIconButton(_ icon: String, help: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint ?? StudyDesignTokens.secondaryText)
                .frame(width: 20, height: 20)
                .background(StudyDesignTokens.secondarySurface, in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .studyPointingHand()
    }

    @ViewBuilder
    private func cardContextMenu(item: StudyTreeNodeInput) -> some View {
        Button(action: onStartInlineEdit) {
            Label(L10n.t("行内编辑标题与批注", "Inline Edit Title & Note"), systemImage: "pencil")
        }

        Button(action: onOpenInspector) {
            Label(L10n.t("打开卡片详情…", "Card Details…"), systemImage: "slider.horizontal.3")
        }

        Button(action: onJumpToSource) {
            Label(L10n.t("回跳原文 (P.\(item.pageIndex + 1))", "Jump to Source (P.\(item.pageIndex + 1))"), systemImage: "arrow.up.backward.square")
        }

        Divider()

        Button(action: onAddChild) {
            Label(L10n.t("新建子分支卡片", "Add Child Card"), systemImage: "plus")
        }

        Button(action: onAddSibling) {
            Label(L10n.t("新建同级卡片", "Add Sibling Card"), systemImage: "arrow.turn.down.right")
        }

        Divider()

        Menu(L10n.t("切换标记颜色", "Change Color")) {
            ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                Button(swatch.localizedLabel) {
                    onChangeColor(swatch.hex)
                }
            }
        }

        if let onSendToNote {
            Button(action: onSendToNote) {
                Label(L10n.t("发送到笔记", "Send to Note"), systemImage: "note.text.badge.plus")
            }
        }

        if let onSendToMindMap {
            Button(action: onSendToMindMap) {
                Label(L10n.t("推送到 Pad 思维导图", "Send to Pad Mind Map"), systemImage: "arrow.triangle.branch")
            }
        }

        if let onDelete {
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label(L10n.t("删除卡片", "Delete Card"), systemImage: "trash")
            }
        }
    }
}

// MARK: - Isolated Swimlane Card View

private struct StudySwimlaneCardView: View {
    let item: StudyTreeNodeInput
    let barColor: Color
    let isSelected: Bool
    let accentColor: Color
    let onSelect: () -> Void
    let onOpenInspector: () -> Void
    let onJumpToSource: () -> Void
    let onChangeColor: (String) -> Void
    let onSendToNote: (() -> Void)?
    let onSendToMindMap: (() -> Void)?
    let onDelete: (() -> Void)?

    @ObservedObject private var i18n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    var body: some View {
        let _ = i18n.isEnglish
        let titleText = item.title.isEmpty
            ? (item.quoteText.isEmpty ? L10n.t("摘录卡片", "Excerpt Card") : String(item.quoteText.prefix(40)))
            : item.title

        HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(barColor)
                .frame(width: 3)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(titleText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button(action: onJumpToSource) {
                        Text("P.\(item.pageIndex + 1)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2)
                            .background(isHovered || isSelected ? barColor.opacity(0.18) : StudyDesignTokens.secondarySurface, in: Capsule())
                            .foregroundStyle(isHovered || isSelected ? StudyDesignTokens.primaryText : StudyDesignTokens.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("回跳原文", "Jump to Source"))
                    .studyPointingHand()
                }

                if !item.quoteText.isEmpty && item.quoteText != titleText {
                    Text(item.quoteText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .lineSpacing(1.5)
                        .lineLimit(3)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
                .shadow(color: Color.black.opacity(0.035), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                .stroke(isSelected ? barColor : (isHovered ? barColor.opacity(0.45) : StudyDesignTokens.subtleBorder), lineWidth: isSelected ? 1.4 : 0.7)
        )
        .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous))
        .onHover { hovering in isHovered = hovering }
        .studyPointingHand()
        .onTapGesture(count: 2) { onOpenInspector() }
        .onTapGesture { onSelect() }
        .draggable(item.id.uuidString)
        .contextMenu {
            Button(action: onOpenInspector) {
                Label(L10n.t("卡片详情…", "Card Details…"), systemImage: "slider.horizontal.3")
            }
            Button(action: onJumpToSource) {
                Label(L10n.t("回跳原文 (P.\(item.pageIndex + 1))", "Jump to Source (P.\(item.pageIndex + 1))"), systemImage: "arrow.up.backward.square")
            }
            Divider()
            Menu(L10n.t("切换颜色", "Change Color")) {
                ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                    Button(swatch.localizedLabel) { onChangeColor(swatch.hex) }
                }
            }
            if let onSendToNote {
                Button(action: onSendToNote) { Label(L10n.t("发送到笔记", "Send to Note"), systemImage: "note.text.badge.plus") }
            }
            if let onSendToMindMap {
                Button(action: onSendToMindMap) { Label(L10n.t("推送到 Pad 思维导图", "Send to Pad Mind Map"), systemImage: "arrow.triangle.branch") }
            }
            if let onDelete {
                Divider()
                Button(role: .destructive, action: onDelete) { Label(L10n.t("删除卡片", "Delete Card"), systemImage: "trash") }
            }
        }
    }
}

// MARK: - Lightweight Local NSEvent Monitor for Smooth 120fps Trackpad Pan & Cursor-Anchored Zoom

private struct StudyMindMapTrackpadBridge: NSViewRepresentable {
    var onPanDelta: (CGFloat, CGFloat) -> Void
    var onZoomDelta: (CGFloat, CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> StudyTrackpadAnchorNSView {
        let view = StudyTrackpadAnchorNSView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: StudyTrackpadAnchorNSView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleNSView(_ nsView: StudyTrackpadAnchorNSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class StudyTrackpadAnchorNSView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    final class Coordinator {
        var parent: StudyMindMapTrackpadBridge
        weak var anchorView: StudyTrackpadAnchorNSView?
        private var scrollMonitor: Any?

        init(parent: StudyMindMapTrackpadBridge) {
            self.parent = parent
        }

        func attach(to view: StudyTrackpadAnchorNSView) {
            self.anchorView = view
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
                guard let self, let view = self.anchorView, let win = view.window, event.window === win else {
                    return event
                }
                let pt = view.convert(event.locationInWindow, from: nil)
                guard view.bounds.contains(pt) else { return event }

                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if mods.contains(.command) || mods.contains(.option) {
                    let delta = event.scrollingDeltaY
                    guard abs(delta) > 0.05 else { return nil }
                    let factor = CGFloat(exp(Double(delta) * (event.hasPreciseScrollingDeltas ? 0.004 : 0.04)))
                    self.parent.onZoomDelta(factor, pt)
                    return nil
                }

                let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 14
                let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 14
                if abs(dx) > 0.01 || abs(dy) > 0.01 {
                    self.parent.onPanDelta(dx, dy)
                    return nil
                }
                return event
            }
        }

        func detach() {
            if let monitor = scrollMonitor {
                NSEvent.removeMonitor(monitor)
                scrollMonitor = nil
            }
        }

        deinit {
            detach()
        }
    }
}
