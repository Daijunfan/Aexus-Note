import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Canvas Theme Mode & Palette (Light Paper Default + Dark Blueprint)

/// Canvas appearance mode for the draw.io-style Notes Flow Diagram.
public enum DiagramCanvasThemeMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case auto
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var systemImage: String {
        switch self {
        case .auto: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon.stars"
        }
    }

    public func resolvesDark(for systemScheme: ColorScheme) -> Bool {
        switch self {
        case .auto: return systemScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }
}

/// Architectural draw.io / blueprint color tokens supporting both luminous Light Paper and deep Obsidian Blueprint.
struct DiagramCanvasPalette: Equatable {
    let isDark: Bool
    let canvasBackground: Color
    let dotGridColor: Color
    let toolbarBackground: Color
    let cardFill: Color
    let insetFill: Color
    let insetBorder: Color
    let idleCardBorder: Color
    let chipFill: Color
    let primaryText: Color
    let secondaryText: Color
    let tertiaryText: Color
    let idleEdgeColor: Color
    let edgeLabelFill: Color
    let edgeLabelBorder: Color
    let edgeLabelText: Color
    let hudBackground: Color
    let hudBorder: Color

    static func from(theme: XmindColorTheme) -> DiagramCanvasPalette {
        let isDark = theme.isDark
        let bg = GraphTheme.swiftUIColor(hex: theme.canvasBackgroundHex)
        let toolbar = GraphTheme.swiftUIColor(hex: theme.toolbarBackgroundHex)
        let card = GraphTheme.swiftUIColor(hex: theme.cardFillHex)
        if isDark {
            return DiagramCanvasPalette(
                isDark: true,
                canvasBackground: bg,
                dotGridColor: Color.white.opacity(0.068),
                toolbarBackground: toolbar,
                cardFill: card,
                insetFill: Color.black.opacity(0.22),
                insetBorder: Color.white.opacity(0.10),
                idleCardBorder: Color.white.opacity(0.16),
                chipFill: Color.white.opacity(0.09),
                primaryText: Color(red: 0.95, green: 0.97, blue: 1.0),
                secondaryText: Color(red: 0.68, green: 0.74, blue: 0.84),
                tertiaryText: Color(red: 0.48, green: 0.55, blue: 0.66),
                idleEdgeColor: Color.white.opacity(0.32),
                edgeLabelFill: card,
                edgeLabelBorder: Color.white.opacity(0.18),
                edgeLabelText: Color(red: 0.88, green: 0.92, blue: 0.98),
                hudBackground: toolbar.opacity(0.94),
                hudBorder: Color.white.opacity(0.14)
            )
        } else {
            return DiagramCanvasPalette(
                isDark: false,
                canvasBackground: bg,
                dotGridColor: Color.black.opacity(0.065),
                toolbarBackground: toolbar,
                cardFill: card,
                insetFill: bg.opacity(0.72),
                insetBorder: Color.black.opacity(0.07),
                idleCardBorder: Color.black.opacity(0.12),
                chipFill: Color.black.opacity(0.055),
                primaryText: Color(red: 0.08, green: 0.10, blue: 0.16),
                secondaryText: Color(red: 0.31, green: 0.37, blue: 0.46),
                tertiaryText: Color(red: 0.47, green: 0.53, blue: 0.62),
                idleEdgeColor: Color.black.opacity(0.26),
                edgeLabelFill: card,
                edgeLabelBorder: Color.black.opacity(0.13),
                edgeLabelText: Color(red: 0.22, green: 0.28, blue: 0.36),
                hudBackground: toolbar.opacity(0.95),
                hudBorder: Color.black.opacity(0.09)
            )
        }
    }

    static func palette(isDark: Bool) -> DiagramCanvasPalette {
        if isDark {
            return DiagramCanvasPalette(
                isDark: true,
                canvasBackground: Color(red: 0.055, green: 0.075, blue: 0.106),     // #0E131B
                dotGridColor: Color(red: 0.21, green: 0.28, blue: 0.36).opacity(0.62),
                toolbarBackground: Color(red: 0.075, green: 0.098, blue: 0.135),    // #131922
                cardFill: Color(red: 0.082, green: 0.106, blue: 0.145),             // #151B25
                insetFill: Color(red: 0.059, green: 0.082, blue: 0.118),            // #0F151E
                insetBorder: Color.white.opacity(0.10),
                idleCardBorder: Color(red: 0.52, green: 0.62, blue: 0.75).opacity(0.24),
                chipFill: Color.white.opacity(0.08),
                primaryText: Color(red: 0.94, green: 0.96, blue: 0.99),
                secondaryText: Color(red: 0.62, green: 0.69, blue: 0.78),
                tertiaryText: Color(red: 0.45, green: 0.52, blue: 0.62),
                idleEdgeColor: Color(red: 0.56, green: 0.64, blue: 0.76).opacity(0.32),
                edgeLabelFill: Color(red: 0.09, green: 0.125, blue: 0.175),
                edgeLabelBorder: Color(red: 0.55, green: 0.64, blue: 0.78).opacity(0.30),
                edgeLabelText: Color(red: 0.84, green: 0.89, blue: 0.96),
                hudBackground: Color(red: 0.09, green: 0.12, blue: 0.165).opacity(0.92),
                hudBorder: Color.white.opacity(0.12)
            )
        } else {
            return DiagramCanvasPalette(
                isDark: false,
                canvasBackground: Color(red: 0.964, green: 0.971, blue: 0.980),     // #F6F8FA
                dotGridColor: Color(red: 0.38, green: 0.45, blue: 0.54).opacity(0.24),
                toolbarBackground: Color(red: 0.978, green: 0.980, blue: 0.986),    // #F9FAFB
                cardFill: Color.white,
                insetFill: Color(red: 0.972, green: 0.978, blue: 0.988),            // #F8FAFC
                insetBorder: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.08),
                idleCardBorder: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.14),
                chipFill: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.055),
                primaryText: Color(red: 0.07, green: 0.09, blue: 0.15),
                secondaryText: Color(red: 0.30, green: 0.36, blue: 0.44),
                tertiaryText: Color(red: 0.45, green: 0.51, blue: 0.60),
                idleEdgeColor: Color(red: 0.28, green: 0.35, blue: 0.45).opacity(0.32),
                edgeLabelFill: Color.white,
                edgeLabelBorder: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.15),
                edgeLabelText: Color(red: 0.22, green: 0.28, blue: 0.36),
                hudBackground: Color.white.opacity(0.93),
                hudBorder: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.10)
            )
        }
    }
}

// MARK: - Diagonal-Hatched Header Texture (Signature Reference Aesthetic)

private struct DiagonalHeaderHatchView: View {
    let color: Color
    let spacing: CGFloat

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            var path = Path()
            let h = size.height
            var x: CGFloat = -h
            while x < size.width + h {
                path.move(to: CGPoint(x: x, y: h))
                path.addLine(to: CGPoint(x: x + h, y: 0))
                x += spacing
            }
            context.stroke(path, with: .color(color), lineWidth: 1.0)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Interactive Connection Port Handle (Input 入口 / Output 出口)

/// Role of a visible interactive connection port on a draw.io diagram note card.
enum DiagramPortRole: Hashable, Sendable {
    case input
    case output
}

/// Sleek Xmind-native hover branch handle: completely invisible on idle nodes so the canvas stays pure and uncluttered,
/// and fades cleanly in on hover / wire-drag. Click `+` to add a child topic immediately, or drag to wire to ANY node.
struct DiagramConnectionPortHandle: View, Equatable {
    let role: DiagramPortRole
    let accentColor: Color
    let palette: DiagramCanvasPalette
    let isConnected: Bool
    let isCardActive: Bool
    let isWireDragging: Bool
    let isValidDropTarget: Bool
    let isSnappedTarget: Bool
    let isOriginPort: Bool
    let onTapAddChild: (() -> Void)?

    @State private var isHovered: Bool = false

    init(
        role: DiagramPortRole,
        accentColor: Color,
        palette: DiagramCanvasPalette,
        isConnected: Bool,
        isCardActive: Bool,
        isWireDragging: Bool,
        isValidDropTarget: Bool,
        isSnappedTarget: Bool,
        isOriginPort: Bool,
        onTapAddChild: (() -> Void)? = nil
    ) {
        self.role = role
        self.accentColor = accentColor
        self.palette = palette
        self.isConnected = isConnected
        self.isCardActive = isCardActive
        self.isWireDragging = isWireDragging
        self.isValidDropTarget = isValidDropTarget
        self.isSnappedTarget = isSnappedTarget
        self.isOriginPort = isOriginPort
        self.onTapAddChild = onTapAddChild
    }

    static func == (lhs: DiagramConnectionPortHandle, rhs: DiagramConnectionPortHandle) -> Bool {
        lhs.role == rhs.role
            && lhs.palette.isDark == rhs.palette.isDark
            && lhs.isConnected == rhs.isConnected
            && lhs.isCardActive == rhs.isCardActive
            && lhs.isWireDragging == rhs.isWireDragging
            && lhs.isValidDropTarget == rhs.isValidDropTarget
            && lhs.isSnappedTarget == rhs.isSnappedTarget
            && lhs.isOriginPort == rhs.isOriginPort
    }

    private var shouldShowHandle: Bool {
        isCardActive || isHovered || isOriginPort || isSnappedTarget || isValidDropTarget
    }

    private var highlightColor: Color {
        if isSnappedTarget {
            return Color(red: 0.14, green: 0.77, blue: 0.45)
        }
        return accentColor
    }

    private var dotDiameter: CGFloat {
        if isSnappedTarget { return 22.0 }
        if isHovered || isOriginPort { return 20.0 }
        if isValidDropTarget { return 16.0 }
        return 17.5
    }

    var body: some View {
        ZStack {
            if isSnappedTarget || isOriginPort {
                Circle()
                    .fill(highlightColor.opacity(0.26))
                    .frame(width: 30, height: 30)
            }

            Circle()
                .fill(isSnappedTarget || isOriginPort || isHovered || role == .output ? highlightColor : palette.cardFill)
                .frame(width: dotDiameter, height: dotDiameter)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isSnappedTarget || isOriginPort || isHovered || role == .output
                                ? palette.cardFill.opacity(0.9)
                                : highlightColor.opacity(0.85),
                            lineWidth: 1.5
                        )
                )
                .shadow(color: Color.black.opacity(palette.isDark ? 0.36 : 0.14), radius: 3, x: 0, y: 1.5)

            if isSnappedTarget {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(.white)
            } else if role == .output {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                Circle()
                    .fill(highlightColor)
                    .frame(width: 5, height: 5)
            }
        }
        .opacity(shouldShowHandle ? 1.0 : 0.001)
        .scaleEffect(shouldShowHandle ? 1.0 : 0.65)
        .frame(width: 32, height: 32)
        .contentShape(Circle())
        .onTapGesture {
            if role == .output, let onTapAddChild {
                onTapAddChild()
            }
        }
        .onHover { hovering in
            isHovered = hovering
            #if canImport(AppKit)
            if !isWireDragging {
                if hovering {
                    NSCursor.crosshair.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            #endif
        }
        .onChange(of: isWireDragging) { _, dragging in
            if !dragging {
                isHovered = false
            }
        }
        .help(
            role == .output
                ? "Click to add a child topic, or drag onto any node to connect"
                : "Drop a wire here to connect into this topic"
        )
    }
}

// MARK: - Xmind Subtree Collapse / Expand Pill

/// Compact tactile Xmind branch-folding pill anchored on the outgoing side of parent cards.
/// Displays `−` on hover when expanded and `+N` (hidden descendant count) when collapsed.
struct DiagramBranchCollapsePill: View, Equatable {
    let isCollapsed: Bool
    let hiddenCount: Int
    let accentColor: Color
    let palette: DiagramCanvasPalette
    let isVisible: Bool
    let onToggle: () -> Void

    static func == (lhs: DiagramBranchCollapsePill, rhs: DiagramBranchCollapsePill) -> Bool {
        lhs.isCollapsed == rhs.isCollapsed
            && lhs.hiddenCount == rhs.hiddenCount
            && lhs.palette.isDark == rhs.palette.isDark
            && lhs.isVisible == rhs.isVisible
    }

    var body: some View {
        if isVisible || isCollapsed {
            Button(action: onToggle) {
                HStack(spacing: 2) {
                    if isCollapsed {
                        Text("+\(max(1, hiddenCount))")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                    } else {
                        Image(systemName: "minus")
                            .font(.system(size: 8.5, weight: .black))
                    }
                }
                .foregroundStyle(isCollapsed ? Color.white : palette.secondaryText)
                .padding(.horizontal, isCollapsed ? 6.5 : 5.5)
                .frame(minWidth: 20, minHeight: 20)
                .background(
                    Capsule(style: .continuous)
                        .fill(isCollapsed ? accentColor : palette.cardFill)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            isCollapsed ? accentColor : accentColor.opacity(0.65),
                            lineWidth: 1.25
                        )
                )
                .shadow(color: Color.black.opacity(palette.isDark ? 0.42 : 0.14), radius: 3, y: 1)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                #if canImport(AppKit)
                if hovering {
                    NSCursor.pointingHand.set()
                } else {
                    NSCursor.arrow.set()
                }
                #endif
            }
            .help(isCollapsed ? "Expand \(hiddenCount) hidden branch node\(hiddenCount == 1 ? "" : "s") (⌘/)" : "Collapse child branch (⌘/)")
        }
    }
}

// MARK: - Custom Vector Topic Shapes (Diamond & Hexagon)

private struct XmindDiamondShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> XmindDiamondShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.closeSubpath()
        return p
    }
}

private struct XmindHexagonShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> XmindHexagonShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let cut = min(16.0, r.width * 0.16)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Editorial Xmind 2024 Topic Node (Dynamic Content-Aware Width + All 6 Shapes + Full Markers)

/// Authentic Xmind 2024 topic design with content-aware dynamic sizing, 6 topic shapes, 18 markers & zero toy clutter:
/// - Tier 0 (Central Topic): Sculpted gradient hero capsule hugging the title tightly (up to 2 lines).
/// - Tier 1 (Main Branch): Vibrant solid-accent Xmind rounded pill with crisp typography.
/// - Tier 2+ (Subtopic): Signature Xmind borderless text resting on a branch-colored underline.
/// - Floating Topic: Clean subtle rounded pill ready to drag onto any branch.
/// - Zero animations while dragging so 120Hz cursor tracking has 0ms lag.
struct XmindTopicNodeView: View, Equatable {
    let node: GraphNode
    let theme: XmindColorTheme
    let accentHex: String
    let marker: XmindTopicMarker?
    let sticker: XmindSticker?
    let hyperlink: String?
    let imagePath: String?
    let customShape: XmindTopicShape?
    let fontFamily: XmindFontFamily
    let numberingPrefix: String?
    let labels: [String]
    let equation: String?
    let taskInfo: XmindTaskInfo?
    let handDrawnStyle: Bool
    let isMultiSelected: Bool
    let draggedSubtreeCount: Int
    let isFocused: Bool
    let isSelectedNote: Bool
    let isConnectedNeighbor: Bool
    let isDimmed: Bool
    let isHovered: Bool
    let isDragging: Bool
    let isWireSnapTarget: Bool
    let isReparentDropTarget: Bool
    let isReparentReverseTarget: Bool
    let isDraggingOverDropTarget: Bool
    let isRelationshipOrigin: Bool
    let palette: DiagramCanvasPalette
    let onOpenNote: () -> Void

    init(
        node: GraphNode,
        theme: XmindColorTheme,
        accentHex: String,
        marker: XmindTopicMarker?,
        sticker: XmindSticker? = nil,
        hyperlink: String? = nil,
        imagePath: String? = nil,
        customShape: XmindTopicShape? = nil,
        fontFamily: XmindFontFamily = .system,
        numberingPrefix: String? = nil,
        labels: [String] = [],
        equation: String? = nil,
        taskInfo: XmindTaskInfo? = nil,
        handDrawnStyle: Bool = false,
        isMultiSelected: Bool = false,
        draggedSubtreeCount: Int = 0,
        isFocused: Bool,
        isSelectedNote: Bool,
        isConnectedNeighbor: Bool,
        isDimmed: Bool,
        isHovered: Bool,
        isDragging: Bool,
        isWireSnapTarget: Bool,
        isReparentDropTarget: Bool,
        isReparentReverseTarget: Bool,
        isDraggingOverDropTarget: Bool,
        isRelationshipOrigin: Bool = false,
        palette: DiagramCanvasPalette,
        onOpenNote: @escaping () -> Void
    ) {
        self.node = node
        self.theme = theme
        self.accentHex = accentHex
        self.marker = marker
        self.sticker = sticker
        self.hyperlink = hyperlink
        self.imagePath = imagePath
        self.customShape = customShape
        self.fontFamily = fontFamily
        self.numberingPrefix = numberingPrefix
        self.labels = labels
        self.equation = equation
        self.taskInfo = taskInfo
        self.handDrawnStyle = handDrawnStyle
        self.isMultiSelected = isMultiSelected
        self.draggedSubtreeCount = draggedSubtreeCount
        self.isFocused = isFocused
        self.isSelectedNote = isSelectedNote
        self.isConnectedNeighbor = isConnectedNeighbor
        self.isDimmed = isDimmed
        self.isHovered = isHovered
        self.isDragging = isDragging
        self.isWireSnapTarget = isWireSnapTarget
        self.isReparentDropTarget = isReparentDropTarget
        self.isReparentReverseTarget = isReparentReverseTarget
        self.isDraggingOverDropTarget = isDraggingOverDropTarget
        self.isRelationshipOrigin = isRelationshipOrigin
        self.palette = palette
        self.onOpenNote = onOpenNote
    }

    static func == (lhs: XmindTopicNodeView, rhs: XmindTopicNodeView) -> Bool {
        lhs.node == rhs.node
            && lhs.theme == rhs.theme
            && lhs.accentHex == rhs.accentHex
            && lhs.marker == rhs.marker
            && lhs.sticker == rhs.sticker
            && lhs.hyperlink == rhs.hyperlink
            && lhs.imagePath == rhs.imagePath
            && lhs.customShape == rhs.customShape
            && lhs.fontFamily == rhs.fontFamily
            && lhs.numberingPrefix == rhs.numberingPrefix
            && lhs.labels == rhs.labels
            && lhs.equation == rhs.equation
            && lhs.taskInfo == rhs.taskInfo
            && lhs.handDrawnStyle == rhs.handDrawnStyle
            && lhs.isMultiSelected == rhs.isMultiSelected
            && lhs.draggedSubtreeCount == rhs.draggedSubtreeCount
            && lhs.isFocused == rhs.isFocused
            && lhs.isSelectedNote == rhs.isSelectedNote
            && lhs.isConnectedNeighbor == rhs.isConnectedNeighbor
            && lhs.isDimmed == rhs.isDimmed
            && lhs.isHovered == rhs.isHovered
            && lhs.isDragging == rhs.isDragging
            && lhs.isWireSnapTarget == rhs.isWireSnapTarget
            && lhs.isReparentDropTarget == rhs.isReparentDropTarget
            && lhs.isReparentReverseTarget == rhs.isReparentReverseTarget
            && lhs.isDraggingOverDropTarget == rhs.isDraggingOverDropTarget
            && lhs.isRelationshipOrigin == rhs.isRelationshipOrigin
            && lhs.palette.isDark == rhs.palette.isDark
    }

    private var accentColor: Color {
        GraphTheme.swiftUIColor(hex: accentHex)
    }

    private var isCentralHero: Bool {
        node.layerIndex == 0 && node.outDegree > 0
    }

    private var isMainBranch: Bool {
        node.layerIndex == 1
    }

    private var isSubtopic: Bool {
        node.layerIndex >= 2
    }

    private var effectiveShape: XmindTopicShape {
        if let customShape { return customShape }
        return isSubtopic ? .underline : .roundedRect
    }

    private var hasRealNoteBody: Bool {
        !node.isLocked && !node.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var reparentColor: Color {
        isReparentReverseTarget
            ? Color(red: 0.56, green: 0.34, blue: 0.96)
            : Color(red: 0.14, green: 0.77, blue: 0.45)
    }

    private var cornerRadius: CGFloat {
        switch effectiveShape {
        case .capsule: return 999
        case .rectangle: return 3.5
        default: return isCentralHero ? 14 : (isMainBranch ? 10 : 8)
        }
    }

    var body: some View {
        let size = node.resolvedSize(fallback: DiagramCardMetrics.topic.cardSize)
        ZStack(alignment: .topTrailing) {
            Group {
                if effectiveShape == .underline {
                    subtopicBody(size: size)
                } else {
                    shapedTopicBody(size: size)
                }
            }

            // Subtree count pill when dragging a parent branch across the canvas (authentic Xmind feedback!)
            if isDragging && draggedSubtreeCount > 0 {
                Text("+\(draggedSubtreeCount)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(accentColor))
                    .shadow(color: Color.black.opacity(0.22), radius: 4, y: 1)
                    .offset(x: 8, y: -8)
            } else if isMultiSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .background(Circle().fill(Color.white).padding(2))
                    .offset(x: 7, y: -7)
            }
        }
        .overlay {
            if isMultiSelected {
                RoundedRectangle(cornerRadius: effectiveShape == .underline ? 8 : cornerRadius + 3, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.2, dash: [5, 3]))
                    .padding(-3)
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(
            isDraggingOverDropTarget ? 0.94
                : (isReparentDropTarget ? 1.04
                   : (isDragging ? 1.03 : 1.0))
        )
        .opacity(isDraggingOverDropTarget ? 0.84 : (isDimmed ? 0.28 : 1.0))
        .onHover { hovering in
            #if canImport(AppKit)
            if !isDragging {
                if hovering {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            #endif
        }
    }

    /// Central Hero (Tier 0), Main Branch Pill (Tier 1), Floating Topic, or custom-shaped topic (Rounded / Capsule / Box / Diamond / Hexagon).
    private func shapedTopicBody(size: CGSize) -> some View {
        let useSolidBranchFill = (isMainBranch || (customShape != nil && isSubtopic)) && theme != .minimalMono
        let titleColor: Color = {
            if isCentralHero { return .white }
            if useSolidBranchFill { return .white }
            return palette.primaryText
        }()
        let borderColor: Color = {
            if isRelationshipOrigin { return Color(red: 0.98, green: 0.45, blue: 0.09) }
            if isReparentDropTarget { return reparentColor }
            if isWireSnapTarget { return Color(red: 0.14, green: 0.77, blue: 0.45) }
            if isFocused || isDragging { return isCentralHero || useSolidBranchFill ? Color.white.opacity(0.92) : accentColor }
            if isHovered { return useSolidBranchFill ? Color.white.opacity(0.55) : accentColor.opacity(0.85) }
            if isCentralHero || useSolidBranchFill { return Color.white.opacity(0.14) }
            return palette.idleCardBorder
        }()
        let borderWidth: CGFloat = {
            if isRelationshipOrigin { return 2.4 }
            if isReparentDropTarget { return 2.8 }
            if isWireSnapTarget { return 2.2 }
            if isFocused || isDragging { return 2.0 }
            if isHovered { return 1.5 }
            return 1.0
        }()
        let shadowColor: Color = {
            if isReparentDropTarget { return reparentColor.opacity(0.45) }
            if isDragging { return Color.black.opacity(palette.isDark ? 0.55 : 0.22) }
            if isCentralHero { return GraphTheme.swiftUIColor(hex: theme.centralTopicHex).opacity(palette.isDark ? 0.50 : 0.28) }
            if useSolidBranchFill { return accentColor.opacity(palette.isDark ? 0.34 : 0.22) }
            if isHovered || isFocused { return accentColor.opacity(0.22) }
            return Color.black.opacity(palette.isDark ? 0.28 : 0.06)
        }()
        let shadowRadius: CGFloat = isDragging ? 18 : (isReparentDropTarget ? 16 : (isCentralHero ? 12 : (isHovered ? 8 : 4)))
        let hPad: CGFloat = (effectiveShape == .diamond) ? 26 : ((effectiveShape == .hexagon) ? 20 : (isCentralHero ? 18 : 13))

        let prettyEquation: String? = equation.flatMap { raw in
            let p = XmindLaTeXFormatter.prettyMath(raw)
            return p.isEmpty ? nil : p
        }
        let isSolidFill = isCentralHero || useSolidBranchFill

        let content = VStack(alignment: isCentralHero || effectiveShape == .diamond ? .center : .leading, spacing: 3) {
            #if canImport(AppKit)
            if let path = imagePath, let nsImg = NSImage(contentsOfFile: path) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: max(80, size.width - hPad * 1.4), maxHeight: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    .padding(.bottom, 2)
            }
            #endif

            HStack(spacing: 5.5) {
                if let sticker {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(colors: [GraphTheme.swiftUIColor(hex: sticker.primaryHex), GraphTheme.swiftUIColor(hex: sticker.secondaryHex)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
                        Image(systemName: sticker.systemImage)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                if let marker {
                    Image(systemName: marker.systemImage)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(isSolidFill ? Color.white.opacity(0.96) : GraphTheme.swiftUIColor(hex: marker.colorHex))
                }
                if let num = numberingPrefix, !num.isEmpty {
                    Text(num)
                        .font(.system(size: isCentralHero ? 15.5 : 13.5, weight: .bold, design: .rounded))
                        .foregroundStyle(isSolidFill ? Color.white.opacity(0.86) : accentColor)
                }

                Text(node.displayTitle)
                    .font(.system(
                        size: isCentralHero ? 17.0 : 15.0,
                        weight: isCentralHero ? .bold : .semibold,
                        design: fontFamily.swiftUIDesign
                    ))
                    .foregroundStyle(titleColor)
                    .lineLimit(2)
                    .multilineTextAlignment(isCentralHero || effectiveShape == .diamond ? .center : .leading)
                    .truncationMode(.tail)

                if node.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(titleColor.opacity(0.75))
                } else if hasRealNoteBody {
                    Image(systemName: "doc.text")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(titleColor.opacity(0.68))
                        .help("Click topic to preview note")
                }
            }

            if let eq = prettyEquation {
                Text(eq)
                    .font(.system(size: 11.5, weight: .medium, design: .serif))
                    .foregroundStyle(isSolidFill ? Color.white.opacity(0.92) : accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(isSolidFill ? Color.white.opacity(0.16) : accentColor.opacity(0.11)))
                    .lineLimit(1)
            }

            if let rawLink = hyperlink, let url = URL(string: rawLink) {
                Button {
                    #if canImport(AppKit)
                    NSWorkspace.shared.open(url)
                    #endif
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "link")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(url.host ?? rawLink)
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSolidFill ? Color.white.opacity(0.92) : Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(isSolidFill ? Color.white.opacity(0.18) : Color.accentColor.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("Open \(rawLink)")
            }

            if !labels.isEmpty {
                HStack(spacing: 4) {
                    ForEach(labels.prefix(3), id: \.self) { label in
                        Text(label)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isSolidFill ? Color.white.opacity(0.95) : accentColor)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(isSolidFill ? Color.black.opacity(0.20) : accentColor.opacity(0.12)))
                            .lineLimit(1)
                    }
                }
            }

            if let task = taskInfo {
                HStack(spacing: 4) {
                    if task.isMilestone {
                        Image(systemName: "diamond.fill")
                            .font(.system(size: 7.5))
                            .foregroundStyle(isSolidFill ? Color.white : accentColor)
                    } else {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(isSolidFill ? Color.white.opacity(0.26) : accentColor.opacity(0.18))
                                Capsule()
                                    .fill(task.isOverdue ? Color.red : (isSolidFill ? Color.white : accentColor))
                                    .frame(width: max(3, geo.size.width * CGFloat(task.progress) / 100.0))
                            }
                        }
                        .frame(width: 44, height: 3.5)
                    }
                    Text("\(task.progress)%")
                        .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(isSolidFill ? Color.white.opacity(0.85) : palette.secondaryText)
                }
            }
        }
        .padding(.horizontal, hPad)
        .frame(width: size.width, height: size.height, alignment: isCentralHero || effectiveShape == .diamond ? .center : .leading)

        let fillStyle: AnyShapeStyle = {
            if isCentralHero {
                return AnyShapeStyle(
                    LinearGradient(
                        colors: [
                            GraphTheme.swiftUIColor(hex: theme.centralTopicHex),
                            GraphTheme.swiftUIColor(hex: theme.centralTopicSecondaryHex)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            } else if useSolidBranchFill {
                return AnyShapeStyle(accentColor.opacity(palette.isDark ? 0.90 : 0.95))
            } else {
                return AnyShapeStyle(palette.cardFill)
            }
        }()

        return Group {
            switch effectiveShape {
            case .diamond:
                content
                    .background(XmindDiamondShape().fill(fillStyle))
                    .overlay(XmindDiamondShape().fill(isReparentDropTarget ? reparentColor.opacity(0.18) : Color.clear).allowsHitTesting(false))
                    .clipShape(XmindDiamondShape())
                    .overlay(XmindDiamondShape().strokeBorder(borderColor, lineWidth: borderWidth))
                    .contentShape(XmindDiamondShape())
            case .hexagon:
                content
                    .background(XmindHexagonShape().fill(fillStyle))
                    .overlay(XmindHexagonShape().fill(isReparentDropTarget ? reparentColor.opacity(0.18) : Color.clear).allowsHitTesting(false))
                    .clipShape(XmindHexagonShape())
                    .overlay(XmindHexagonShape().strokeBorder(borderColor, lineWidth: borderWidth))
                    .contentShape(XmindHexagonShape())
            default:
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                content
                    .background(shape.fill(fillStyle))
                    .overlay(shape.fill(isReparentDropTarget ? reparentColor.opacity(0.18) : Color.clear).allowsHitTesting(false))
                    .clipShape(shape)
                    .overlay {
                        if handDrawnStyle {
                            Canvas(opaque: false, rendersAsynchronously: false) { ctx, sz in
                                let seed = node.id.hashValue
                                let r = CGRect(origin: .zero, size: sz).insetBy(dx: 1.2, dy: 1.2)
                                let p1 = Path(XmindSketchEngine.sketchyRoundedRect(in: r, cornerRadius: min(cornerRadius, sz.height * 0.45), seed: seed, roughness: 1.5))
                                let p2 = Path(XmindSketchEngine.sketchyRoundedRect(in: r, cornerRadius: min(cornerRadius, sz.height * 0.45), seed: seed ^ 0x5A5A, roughness: 1.1))
                                let inkColor = isSolidFill ? Color.white.opacity(0.55) : (isFocused ? accentColor : palette.primaryText.opacity(0.75))
                                ctx.stroke(p1, with: .color(inkColor), style: StrokeStyle(lineWidth: max(1.4, borderWidth), lineCap: .round, lineJoin: .round))
                                ctx.stroke(p2, with: .color(inkColor.opacity(0.45)), style: StrokeStyle(lineWidth: 0.85, lineCap: .round, lineJoin: .round))
                            }
                            .allowsHitTesting(false)
                        } else {
                            shape.strokeBorder(borderColor, lineWidth: borderWidth)
                        }
                    }
                    .contentShape(shape)
            }
        }
        .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: isDragging ? 8 : (isCentralHero ? 4 : 2))
    }

    /// Signature Xmind Tier 2+ Subtopic: crisp editorial text anchored cleanly on a branch-colored bottom line.
    private func subtopicBody(size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7.5, style: .continuous)
        let showSurface = isHovered || isFocused || isDragging || isReparentDropTarget || isWireSnapTarget || isRelationshipOrigin
        let activeHighlight = isRelationshipOrigin
            ? Color(red: 0.98, green: 0.45, blue: 0.09)
            : (isReparentDropTarget ? reparentColor : (isWireSnapTarget ? Color(red: 0.14, green: 0.77, blue: 0.45) : accentColor))
        let prettyEquation: String? = equation.flatMap { raw in
            let p = XmindLaTeXFormatter.prettyMath(raw)
            return p.isEmpty ? nil : p
        }

        return VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: 0)
            #if canImport(AppKit)
            if let path = imagePath, let nsImg = NSImage(contentsOfFile: path) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: max(76, size.width - 18), maxHeight: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(.horizontal, 9)
                    .padding(.bottom, 2)
            }
            #endif
            HStack(spacing: 5.5) {
                if let sticker {
                    ZStack {
                        Circle()
                            .fill(LinearGradient(colors: [GraphTheme.swiftUIColor(hex: sticker.primaryHex), GraphTheme.swiftUIColor(hex: sticker.secondaryHex)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 20, height: 20)
                        Image(systemName: sticker.systemImage)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                if let marker {
                    Image(systemName: marker.systemImage)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(GraphTheme.swiftUIColor(hex: marker.colorHex))
                }
                if let num = numberingPrefix, !num.isEmpty {
                    Text(num)
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                }
                Text(node.displayTitle)
                    .font(.system(size: 14.5, weight: isFocused || isHovered ? .semibold : .medium, design: fontFamily.swiftUIDesign))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .truncationMode(.tail)
                Spacer(minLength: 2)
                if hasRealNoteBody {
                    Image(systemName: "doc.text")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.tertiaryText)
                }
            }
            .padding(.horizontal, 9)

            if let eq = prettyEquation {
                Text(eq)
                    .font(.system(size: 11, weight: .medium, design: .serif))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 9)
                    .lineLimit(1)
            }

            if let rawLink = hyperlink, let url = URL(string: rawLink) {
                Button {
                    #if canImport(AppKit)
                    NSWorkspace.shared.open(url)
                    #endif
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "link")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(url.host ?? rawLink)
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 9)
            }

            if !labels.isEmpty {
                HStack(spacing: 4) {
                    ForEach(labels.prefix(3), id: \.self) { label in
                        Text(label)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(accentColor.opacity(0.12)))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 9)
            }

            // Signature Xmind branch-colored underline continuing the organic curve!
            Capsule(style: .continuous)
                .fill(activeHighlight.opacity(showSurface ? 1.0 : 0.86))
                .frame(height: showSurface ? 2.6 : (handDrawnStyle ? 2.4 : 2.0))
                .padding(.top, 2)
        }
        .frame(width: size.width, height: size.height)
        .background(
            shape.fill(
                isReparentDropTarget
                    ? reparentColor.opacity(palette.isDark ? 0.22 : 0.12)
                    : (showSurface ? palette.cardFill.opacity(palette.isDark ? 0.92 : 0.96) : Color.clear)
            )
        )
        .overlay(
            shape.strokeBorder(
                isRelationshipOrigin
                    ? Color(red: 0.98, green: 0.45, blue: 0.09)
                    : (isReparentDropTarget ? reparentColor : (isFocused || isDragging ? accentColor.opacity(0.8) : Color.clear)),
                lineWidth: isReparentDropTarget || isRelationshipOrigin ? 2.2 : 1.2
            )
        )
        .shadow(
            color: isDragging ? Color.black.opacity(0.24) : (showSurface ? Color.black.opacity(0.08) : .clear),
            radius: isDragging ? 14 : 6,
            y: isDragging ? 6 : 2
        )
        .contentShape(Rectangle())
    }
}

// MARK: - Architectural Xmind & Draw.io Note Card (Full Mode, 268 × 138 pt)

/// Clean architectural draw.io / Xmind note card — retains the crisp hatched header, recessed surface,
/// tactile focus border, hand-grab cursor, drop-to-reparent highlight, theme accent colors, markers, and ports.
struct DiagramNoteCardView: View, Equatable {
    let node: GraphNode
    let overrideAccentHex: String?
    let marker: XmindTopicMarker?
    let isFocused: Bool
    let isSelectedNote: Bool
    let isConnectedNeighbor: Bool
    let isDimmed: Bool
    let isHovered: Bool
    let isDragging: Bool
    let isWireSnapTarget: Bool
    let isReparentDropTarget: Bool
    let isReparentReverseTarget: Bool
    let isDraggingOverDropTarget: Bool
    let palette: DiagramCanvasPalette
    let onOpenNote: () -> Void

    init(
        node: GraphNode,
        overrideAccentHex: String? = nil,
        marker: XmindTopicMarker? = nil,
        isFocused: Bool,
        isSelectedNote: Bool,
        isConnectedNeighbor: Bool,
        isDimmed: Bool,
        isHovered: Bool,
        isDragging: Bool,
        isWireSnapTarget: Bool,
        isReparentDropTarget: Bool = false,
        isReparentReverseTarget: Bool = false,
        isDraggingOverDropTarget: Bool = false,
        palette: DiagramCanvasPalette,
        onOpenNote: @escaping () -> Void
    ) {
        self.node = node
        self.overrideAccentHex = overrideAccentHex
        self.marker = marker
        self.isFocused = isFocused
        self.isSelectedNote = isSelectedNote
        self.isConnectedNeighbor = isConnectedNeighbor
        self.isDimmed = isDimmed
        self.isHovered = isHovered
        self.isDragging = isDragging
        self.isWireSnapTarget = isWireSnapTarget
        self.isReparentDropTarget = isReparentDropTarget
        self.isReparentReverseTarget = isReparentReverseTarget
        self.isDraggingOverDropTarget = isDraggingOverDropTarget
        self.palette = palette
        self.onOpenNote = onOpenNote
    }

    static func == (lhs: DiagramNoteCardView, rhs: DiagramNoteCardView) -> Bool {
        lhs.node == rhs.node
            && lhs.overrideAccentHex == rhs.overrideAccentHex
            && lhs.marker == rhs.marker
            && lhs.isFocused == rhs.isFocused
            && lhs.isSelectedNote == rhs.isSelectedNote
            && lhs.isConnectedNeighbor == rhs.isConnectedNeighbor
            && lhs.isDimmed == rhs.isDimmed
            && lhs.isHovered == rhs.isHovered
            && lhs.isDragging == rhs.isDragging
            && lhs.isWireSnapTarget == rhs.isWireSnapTarget
            && lhs.isReparentDropTarget == rhs.isReparentDropTarget
            && lhs.isReparentReverseTarget == rhs.isReparentReverseTarget
            && lhs.isDraggingOverDropTarget == rhs.isDraggingOverDropTarget
            && lhs.palette.isDark == rhs.palette.isDark
    }

    private var accentColor: Color {
        GraphTheme.swiftUIColor(hex: overrideAccentHex ?? node.folderColorHex)
    }

    private var contentSymbolName: String {
        if node.isLocked { return "lock.fill" }
        if node.checklistTotal > 0 { return "checklist" }
        if node.hasTables { return "tablecells" }
        if node.hasMath { return "function" }
        if node.hasSketches { return "scribble" }
        if node.hasAttachments { return "paperclip" }
        return "doc.text.fill"
    }

    private var snippetDisplay: (text: String, isPlaceholder: Bool) {
        if node.isLocked {
            return ("Locked note", true)
        }
        let trimmed = node.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return (trimmed, false)
        }
        return ("Empty note", true)
    }

    private var footerDateText: String {
        if node.updatedAt.timeIntervalSince1970 <= 1 {
            return ""
        }
        return Self.compactDateString(for: node.updatedAt)
    }

    private var showOpenButton: Bool {
        isHovered || isFocused
    }

    private var reparentHighlightColor: Color {
        isReparentReverseTarget
            ? Color(red: 0.56, green: 0.34, blue: 0.96) // Vivid violet for Father⇄Son reversal
            : Color(red: 0.14, green: 0.77, blue: 0.45) // Vivid emerald for Target→Dragged attach
    }

    private var effectiveBorderColor: Color {
        if isReparentDropTarget {
            return reparentHighlightColor
        }
        if isWireSnapTarget {
            return Color(red: 0.14, green: 0.77, blue: 0.45)
        }
        if isFocused || isDragging {
            return accentColor.opacity(0.96)
        }
        if isConnectedNeighbor || isHovered {
            return accentColor.opacity(palette.isDark ? 0.78 : 0.70)
        }
        if isSelectedNote {
            return accentColor.opacity(0.62)
        }
        return palette.idleCardBorder
    }

    private var effectiveBorderWidth: CGFloat {
        if isReparentDropTarget { return 2.6 }
        if isWireSnapTarget { return 2.2 }
        if isFocused || isDragging { return 1.9 }
        if isConnectedNeighbor || isHovered { return 1.4 }
        return 1.0
    }

    private var glowRadius: CGFloat {
        if isReparentDropTarget { return palette.isDark ? 22 : 16 }
        if isWireSnapTarget { return palette.isDark ? 18 : 13 }
        if isFocused || isDragging { return palette.isDark ? 16 : 11 }
        if isConnectedNeighbor || isHovered { return palette.isDark ? 9 : 6 }
        return palette.isDark ? 4 : 5
    }

    private var glowColor: Color {
        if isReparentDropTarget {
            return reparentHighlightColor.opacity(palette.isDark ? 0.55 : 0.36)
        }
        if isWireSnapTarget {
            return Color(red: 0.14, green: 0.77, blue: 0.45).opacity(palette.isDark ? 0.46 : 0.30)
        }
        if isFocused || isDragging {
            return accentColor.opacity(palette.isDark ? 0.44 : 0.28)
        }
        if isConnectedNeighbor || isHovered {
            return accentColor.opacity(palette.isDark ? 0.24 : 0.16)
        }
        return Color.black.opacity(palette.isDark ? 0.32 : 0.06)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 1. Subtle diagonal-hatched folder header bar (with hover/focus Open action)
            headerStrip

            // 2. Recessed note content preview (title + 2-line excerpt)
            insetContentBox
                .padding(.horizontal, 7)
                .padding(.top, 6)

            Spacer(minLength: 4)

            // 3. Quiet grounded metadata footer (tags / checklist / links + date)
            footerStrip
                .padding(.horizontal, 10)
                .padding(.bottom, 7)
        }
        .frame(width: DiagramCardMetrics.full.cardSize.width, height: DiagramCardMetrics.full.cardSize.height)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isReparentDropTarget ? reparentHighlightColor.opacity(palette.isDark ? 0.14 : 0.08) : Color.clear)
                .allowsHitTesting(false)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(effectiveBorderColor, lineWidth: effectiveBorderWidth)
        )
        .shadow(color: glowColor, radius: glowRadius, x: 0, y: isFocused || isDragging ? 4 : 3)
        .scaleEffect(isDraggingOverDropTarget ? 0.94 : (isReparentDropTarget ? 1.025 : (isDragging ? 1.02 : 1.0)))
        .opacity(isDraggingOverDropTarget ? 0.84 : (isDimmed ? 0.34 : 1.0))
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onHover { hovering in
            #if canImport(AppKit)
            if !isDragging {
                if hovering {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            #endif
        }
    }

    private var headerStrip: some View {
        ZStack {
            accentColor.opacity(palette.isDark ? 0.15 : 0.10)

            DiagonalHeaderHatchView(
                color: accentColor.opacity(palette.isDark ? 0.14 : 0.12),
                spacing: 8
            )

            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accentColor)

                Text(node.folderName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.primaryText.opacity(palette.isDark ? 0.90 : 0.80))
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let marker {
                    Image(systemName: marker.systemImage)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(GraphTheme.swiftUIColor(hex: marker.colorHex))
                }

                if node.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(accentColor)
                }

                if node.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                }

                Spacer(minLength: 4)

                if showOpenButton {
                    Button(action: onOpenNote) {
                        HStack(spacing: 3.5) {
                            Text("Open")
                                .font(.system(size: 11, weight: .semibold))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(palette.isDark ? accentColor : palette.primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(palette.isDark ? Color.black.opacity(0.36) : Color.white.opacity(0.90))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.55), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        #if canImport(AppKit)
                        if hovering {
                            NSCursor.pointingHand.set()
                        } else if !isDragging {
                            NSCursor.openHand.set()
                        }
                        #endif
                    }
                    .help("Open \"\(node.displayTitle)\" in Editor")
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 30)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(accentColor.opacity(palette.isDark ? 0.24 : 0.16))
                .frame(height: 0.75)
        }
    }

    private var insetContentBox: some View {
        let excerpt = snippetDisplay

        return HStack(alignment: .top, spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(accentColor.opacity(palette.isDark ? 0.18 : 0.13))
                    .frame(width: 26, height: 26)
                Image(systemName: contentSymbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(node.displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(excerpt.text)
                    .font(.system(size: 11))
                    .foregroundStyle(excerpt.isPlaceholder ? palette.tertiaryText : palette.secondaryText)
                    .lineLimit(2)
                    .lineSpacing(1.5)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.insetFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.insetBorder, lineWidth: 0.75)
        )
    }

    private var footerStrip: some View {
        HStack(spacing: 6) {
            // Left: Show ONLY real note metadata when present (never fake progress bars or filler)
            HStack(spacing: 5) {
                if !node.tags.isEmpty {
                    ForEach(node.tags.prefix(2), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(palette.chipFill)
                            )
                    }
                }

                if node.checklistTotal > 0 {
                    HStack(spacing: 2.5) {
                        Image(systemName: node.checklistCompleted == node.checklistTotal ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(node.checklistCompleted == node.checklistTotal ? accentColor : palette.tertiaryText)
                        Text("\(node.checklistCompleted)/\(node.checklistTotal)")
                            .font(.system(size: 9, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.secondaryText)
                    }
                }

                if node.degree > 0 {
                    HStack(spacing: 2.5) {
                        Image(systemName: "link")
                            .font(.system(size: 8.5, weight: .medium))
                        Text("\(node.degree)")
                            .font(.system(size: 9, weight: .medium).monospacedDigit())
                    }
                    .foregroundStyle(palette.tertiaryText)
                }

                if node.tags.isEmpty && node.checklistTotal == 0 && node.wordCount > 0 {
                    Text("\(node.wordCount) \(node.wordCount == 1 ? "word" : "words")")
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(palette.tertiaryText)
                }
            }
            .lineLimit(1)

            Spacer(minLength: 4)

            if !footerDateText.isEmpty {
                Text(footerDateText)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(palette.tertiaryText)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    private static func compactDateString(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return shortDateFormatter.string(from: date)
    }
}

// MARK: - Compact Mini Note Card (Inspector Preview, 148 × 60 pt)

struct DiagramMiniNoteCardView: View, Equatable {
    let node: GraphNode
    let isSelected: Bool
    let isHovered: Bool
    let palette: DiagramCanvasPalette

    static func == (lhs: DiagramMiniNoteCardView, rhs: DiagramMiniNoteCardView) -> Bool {
        lhs.node == rhs.node
            && lhs.isSelected == rhs.isSelected
            && lhs.isHovered == rhs.isHovered
            && lhs.palette.isDark == rhs.palette.isDark
    }

    private var accentColor: Color {
        GraphTheme.swiftUIColor(hex: node.folderColorHex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 5, height: 5)

                Text(node.folderName)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(palette.tertiaryText)
                    .lineLimit(1)

                Spacer(minLength: 2)

                if node.degree > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "link")
                            .font(.system(size: 7.5, weight: .medium))
                        Text("\(node.degree)")
                            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(palette.secondaryText)
                }
            }

            Text(node.displayTitle)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(width: DiagramCardMetrics.mini.cardSize.width, height: DiagramCardMetrics.mini.cardSize.height, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.cardFill)
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accentColor)
                .frame(width: 3)
                .padding(.vertical, 7)
                .padding(.leading, 2.5)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    (isSelected || isHovered) ? accentColor.opacity(0.9) : palette.idleCardBorder,
                    lineWidth: (isSelected || isHovered) ? 1.5 : 0.9
                )
        )
        .shadow(
            color: isSelected ? accentColor.opacity(0.24) : Color.black.opacity(palette.isDark ? 0.25 : 0.06),
            radius: isSelected ? 6 : 3,
            y: 1.5
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
