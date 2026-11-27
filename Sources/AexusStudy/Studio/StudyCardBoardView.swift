import Foundation
import SwiftUI
import AppKit

// MARK: - MarginNote Spatial MindMap Card Board & Color Swimlane View

public enum StudyCardBoardPresentation: String, CaseIterable, Identifiable, Sendable {
    case treeCanvas
    case colorSwimlanes

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .treeCanvas: return "脑图树看板"
        case .colorSwimlanes: return "多色分组墙"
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

    public var onSelectNode: (UUID) -> Void
    public var onOpenInspector: (UUID) -> Void
    public var onJumpToSource: (UUID) -> Void
    public var onToggleCollapse: (UUID) -> Void
    public var onAddCard: (_ parentId: UUID?) -> Void
    public var onReparent: (_ draggedId: UUID, _ newParentId: UUID?) -> Void
    public var onChangeColor: (_ id: UUID, _ colorHex: String) -> Void
    public var onCreateFlashcard: (UUID) -> Void
    public var onSendAllToMindMap: (() -> Void)?

    @State private var presentation: StudyCardBoardPresentation = .treeCanvas
    @State private var zoomScale: CGFloat = 1.0
    @State private var dropTargetCardId: UUID? = nil
    @State private var dropTargetSwatchHex: String? = nil

    public init(
        nodes: [StudyTreeNodeInput],
        selectedNodeId: Binding<UUID?>,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        onSelectNode: @escaping (UUID) -> Void = { _ in },
        onOpenInspector: @escaping (UUID) -> Void = { _ in },
        onJumpToSource: @escaping (UUID) -> Void = { _ in },
        onToggleCollapse: @escaping (UUID) -> Void = { _ in },
        onAddCard: @escaping (_ parentId: UUID?) -> Void = { _ in },
        onReparent: @escaping (_ draggedId: UUID, _ newParentId: UUID?) -> Void = { _, _ in },
        onChangeColor: @escaping (_ id: UUID, _ colorHex: String) -> Void = { _, _ in },
        onCreateFlashcard: @escaping (UUID) -> Void = { _ in },
        onSendAllToMindMap: (() -> Void)? = nil
    ) {
        self.nodes = nodes
        self._selectedNodeId = selectedNodeId
        self.accentColor = accentColor
        self.onSelectNode = onSelectNode
        self.onOpenInspector = onOpenInspector
        self.onJumpToSource = onJumpToSource
        self.onToggleCollapse = onToggleCollapse
        self.onAddCard = onAddCard
        self.onReparent = onReparent
        self.onChangeColor = onChangeColor
        self.onCreateFlashcard = onCreateFlashcard
        self.onSendAllToMindMap = onSendAllToMindMap
    }

    private var boardLayout: StudyBoardLayoutResult {
        StudyBoardLayoutEngine.computeLayout(nodes: nodes)
    }

    public var body: some View {
        VStack(spacing: 0) {
            boardToolbar
            StudyHairlineDivider(axis: .horizontal)

            if nodes.isEmpty {
                emptyBoardState
            } else {
                switch presentation {
                case .treeCanvas:
                    spatialTreeCanvas
                case .colorSwimlanes:
                    colorSwimlanesBoard
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyDesignTokens.canvasBackground)
    }

    // MARK: - Toolbar

    private var boardToolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(StudyCardBoardPresentation.allCases) { mode in
                    let active = presentation == mode
                    Button {
                        withAnimation(StudyDesignTokens.microSpring) {
                            presentation = mode
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.systemImage)
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(mode.displayName)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            active ? StudyDesignTokens.cardBackground : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .foregroundStyle(active ? StudyDesignTokens.primaryText : StudyDesignTokens.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(2.5)
            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer()

            if presentation == .treeCanvas {
                HStack(spacing: 4) {
                    Button {
                        zoomScale = max(0.50, round((zoomScale - 0.15) * 100) / 100)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                            .font(.system(size: 12))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()

                    Button {
                        zoomScale = 1.0
                    } label: {
                        Text("\(Int(round(zoomScale * 100)))%")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .frame(minWidth: 40)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                    .help("点击重置 100% 缩放")

                    Button {
                        zoomScale = min(1.75, round((zoomScale + 0.15) * 100) / 100)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.system(size: 12))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            if let onSendAllToMindMap, !nodes.isEmpty {
                Button {
                    onSendAllToMindMap()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("同步至 XMind")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help("将当前文献全部精读卡片一键生成/同步到独立 XMind 思维导图工作台")
            }

            Button {
                onAddCard(selectedNodeId)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12.5, weight: .bold))
                    .frame(width: 28, height: 26)
                    .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .foregroundStyle(accentColor)
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help("新增脑图摘录卡")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(StudyDesignTokens.listBackground)
    }

    // MARK: - Mode 1: Spatial Tree-Branch Canvas

    private var spatialTreeCanvas: some View {
        let layout = boardLayout
        let scaledSize = CGSize(
            width: layout.canvasSize.width * zoomScale,
            height: layout.canvasSize.height * zoomScale
        )

        return ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                // Dot grid + Bezier branch connectors
                Canvas { context, size in
                    let gridStep: CGFloat = 24 * zoomScale
                    if gridStep >= 12 {
                        let dotColor = Color.secondary.opacity(0.14)
                        var x: CGFloat = gridStep
                        while x < size.width {
                            var y: CGFloat = gridStep
                            while y < size.height {
                                let rect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                                context.fill(Path(ellipseIn: rect), with: .color(dotColor))
                                y += gridStep
                            }
                            x += gridStep
                        }
                    }

                    for edge in layout.edges {
                        var path = Path()
                        let p0 = CGPoint(x: edge.start.x * zoomScale, y: edge.start.y * zoomScale)
                        let c1 = CGPoint(x: edge.control1.x * zoomScale, y: edge.control1.y * zoomScale)
                        let c2 = CGPoint(x: edge.control2.x * zoomScale, y: edge.control2.y * zoomScale)
                        let p1 = CGPoint(x: edge.end.x * zoomScale, y: edge.end.y * zoomScale)
                        path.move(to: p0)
                        path.addCurve(to: p1, control1: c1, control2: c2)
                        context.stroke(
                            path,
                            with: .color(Color(studyHex: edge.colorHex).opacity(0.68)),
                            style: StrokeStyle(lineWidth: max(1.5, 2.2 * zoomScale), lineCap: .round)
                        )
                    }
                }
                .frame(width: scaledSize.width, height: scaledSize.height)

                ForEach(layout.placements) { placement in
                    spatialCardNodeView(placement)
                        .frame(width: placement.frame.width, height: placement.frame.height)
                        .scaleEffect(zoomScale, anchor: .topLeading)
                        .position(
                            x: (placement.frame.minX + placement.frame.width * 0.5) * zoomScale,
                            y: (placement.frame.minY + placement.frame.height * 0.5) * zoomScale
                        )
                }
            }
            .frame(width: scaledSize.width, height: scaledSize.height)
        }
        .gesture(
            MagnificationGesture()
                .onEnded { factor in
                    zoomScale = min(1.75, max(0.50, zoomScale * factor))
                }
        )
    }

    private func spatialCardNodeView(_ placement: StudyBoardCardPlacement) -> some View {
        let item = placement.node
        let isSelected = selectedNodeId == item.id
        let isDropTarget = dropTargetCardId == item.id
        let colorHex = StudyDesignTokens.normalizedHighlightHex(item.colorHex)
        let barColor = Color(studyHex: colorHex)
        let titleText = item.title.isEmpty
            ? (item.quoteText.isEmpty ? "未命名卡片" : String(item.quoteText.prefix(40)))
            : item.title

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(barColor)
                    .frame(width: 8, height: 8)

                Text(titleText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    onSelectNode(item.id)
                    onJumpToSource(item.id)
                } label: {
                    Text("P.\(item.pageIndex + 1)")
                        .font(.system(size: 10.5, weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(barColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                if placement.childCount > 0 {
                    Button {
                        onToggleCollapse(item.id)
                    } label: {
                        Text(item.isCollapsed ? "+\(placement.childCount)" : "−")
                            .font(.system(size: 10.5, weight: .bold))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(StudyDesignTokens.secondarySurface, in: Capsule())
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }

            if let snapPath = item.snapshotImagePath,
               !snapPath.isEmpty,
               let nsImg = NSImage(contentsOfFile: snapPath) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 68)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            let bodySnippet = !item.quoteText.isEmpty ? item.quoteText : item.commentText
            if !bodySnippet.isEmpty {
                Text(bodySnippet)
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .lineLimit(item.hasSnapshot ? 2 : 3)
            }

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                ForEach(item.tags.prefix(2), id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                }
                Spacer()
                Button {
                    onAddCard(item.id)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help("添加子分支卡")

                Button {
                    selectedNodeId = item.id
                    onSelectNode(item.id)
                    onOpenInspector(item.id)
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help("编辑卡片批注")
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
                .shadow(color: Color.black.opacity(isSelected ? 0.14 : 0.05), radius: isSelected ? 8 : 3, y: 2)
        )
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(
                topLeadingRadius: 10,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 10,
                style: .continuous
            )
            .fill(barColor)
            .frame(height: 3.5)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    isDropTarget ? accentColor : (isSelected ? barColor : StudyDesignTokens.subtleBorder),
                    lineWidth: isDropTarget ? 2.0 : (isSelected ? 1.5 : 0.75)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(count: 2) {
            selectedNodeId = item.id
            onSelectNode(item.id)
            onOpenInspector(item.id)
        }
        .onTapGesture {
            selectedNodeId = item.id
            onSelectNode(item.id)
        }
        .draggable(item.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            dropTargetCardId = nil
            guard let raw = items.first, let draggedId = UUID(uuidString: raw), draggedId != item.id else {
                return false
            }
            onReparent(draggedId, item.id)
            return true
        } isTargeted: { targeted in
            dropTargetCardId = targeted ? item.id : (dropTargetCardId == item.id ? nil : dropTargetCardId)
        }
    }

    // MARK: - Mode 2: Highlight Color Swimlanes Board

    private var colorSwimlanesBoard: some View {
        let activeSwatches = StudyDesignTokens.highlightSwatches.filter { swatch in
            nodes.contains {
                StudyDesignTokens.normalizedHighlightHex($0.colorHex).caseInsensitiveCompare(swatch.hex) == .orderedSame
            }
        }
        let columns = activeSwatches.isEmpty ? Array(StudyDesignTokens.highlightSwatches.prefix(4)) : activeSwatches

        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(columns) { swatch in
                    let laneCards = nodes
                        .filter { StudyDesignTokens.normalizedHighlightHex($0.colorHex).caseInsensitiveCompare(swatch.hex) == .orderedSame }
                        .sorted { $0.pageIndex < $1.pageIndex }
                    let isTargeted = dropTargetSwatchHex == swatch.hex

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 9, height: 9)
                            Text(swatch.label)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(StudyDesignTokens.primaryText)
                            Text("\(laneCards.count)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(StudyDesignTokens.tertiaryText)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 10)

                        ScrollView(.vertical) {
                            LazyVStack(spacing: 8) {
                                ForEach(laneCards) { item in
                                    swimlaneCard(item, barColor: swatch.color)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.bottom, 10)
                        }
                    }
                    .frame(width: 248)
                    .frame(maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(StudyDesignTokens.sidebarBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isTargeted ? swatch.color : StudyDesignTokens.subtleBorder, lineWidth: isTargeted ? 1.8 : 0.7)
                    )
                    .dropDestination(for: String.self) { items, _ in
                        dropTargetSwatchHex = nil
                        guard let raw = items.first, let draggedId = UUID(uuidString: raw) else { return false }
                        onChangeColor(draggedId, swatch.hex)
                        return true
                    } isTargeted: { targeted in
                        dropTargetSwatchHex = targeted ? swatch.hex : (dropTargetSwatchHex == swatch.hex ? nil : dropTargetSwatchHex)
                    }
                }
            }
            .padding(12)
        }
    }

    private func swimlaneCard(_ item: StudyTreeNodeInput, barColor: Color) -> some View {
        let isSelected = selectedNodeId == item.id
        let titleText = item.title.isEmpty
            ? (item.quoteText.isEmpty ? "摘录卡片" : String(item.quoteText.prefix(40)))
            : item.title

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(titleText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button {
                    onJumpToSource(item.id)
                } label: {
                    Text("P.\(item.pageIndex + 1)")
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(barColor.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            if !item.quoteText.isEmpty && item.quoteText != titleText {
                Text(item.quoteText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .lineLimit(3)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .stroke(isSelected ? barColor : StudyDesignTokens.subtleBorder, lineWidth: isSelected ? 1.4 : 0.6)
        )
        .onTapGesture(count: 2) {
            selectedNodeId = item.id
            onSelectNode(item.id)
            onOpenInspector(item.id)
        }
        .onTapGesture {
            selectedNodeId = item.id
            onSelectNode(item.id)
        }
        .draggable(item.id.uuidString)
    }

    private var emptyBoardState: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.3.group")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(StudyDesignTokens.tertiaryText)
            Text("脑图看板暂无卡片")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)
            Text("在左侧阅读器划词摘录或框选截图后，卡片会自动在此形成空间脑图树。")
                .font(.system(size: 12))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
