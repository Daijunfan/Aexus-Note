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
                dotGridColor: Color.white.opacity(0.11),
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
                dotGridColor: Color.black.opacity(0.11),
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

/// Tactile circular socket straddling a note card edge, inspired by draw.io / Agent orchestration canvases.
/// Always visible so users immediately see each node's Input (入口) and Output (出口) and can drag to wire nodes.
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

    @State private var isHovered: Bool = false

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

    private var highlightColor: Color {
        if isSnappedTarget {
            return Color(red: 0.14, green: 0.77, blue: 0.45) // Vivid emerald snap feedback
        }
        return accentColor
    }

    private var dotDiameter: CGFloat {
        if isSnappedTarget { return 20.0 }
        if isHovered || isOriginPort { return 18.0 }
        if isValidDropTarget { return 16.5 }
        return 14.5
    }

    private var haloDiameter: CGFloat {
        if isSnappedTarget { return 32 }
        if isHovered || isOriginPort { return 28 }
        if isValidDropTarget { return 26 }
        return 0
    }

    private var strokeColor: Color {
        if isSnappedTarget || isHovered || isOriginPort || isValidDropTarget {
            return highlightColor
        }
        if isConnected || isCardActive {
            return accentColor.opacity(0.88)
        }
        return palette.isDark
            ? Color(red: 0.62, green: 0.72, blue: 0.85).opacity(0.68)
            : Color(red: 0.30, green: 0.38, blue: 0.48).opacity(0.55)
    }

    private var fillColor: Color {
        if isSnappedTarget || isOriginPort {
            return highlightColor
        }
        if isHovered {
            return role == .output ? highlightColor : palette.cardFill
        }
        if isConnected && role == .output {
            return accentColor.opacity(palette.isDark ? 0.30 : 0.16)
        }
        return palette.cardFill
    }

    var body: some View {
        ZStack {
            if haloDiameter > 0 {
                Circle()
                    .fill(highlightColor.opacity(isSnappedTarget ? 0.32 : (isValidDropTarget ? 0.18 : 0.22)))
                    .frame(width: haloDiameter, height: haloDiameter)
            }

            Circle()
                .fill(fillColor)
                .frame(width: dotDiameter, height: dotDiameter)
                .overlay(
                    Circle()
                        .strokeBorder(strokeColor, lineWidth: isSnappedTarget || isHovered || isOriginPort ? 2.1 : 1.6)
                )
                .shadow(color: Color.black.opacity(palette.isDark ? 0.42 : 0.14), radius: 2.5, x: 0, y: 1)

            // Crisp micro-indicator inside the socket so Output (出口) vs Input (入口) is unmistakable
            if isSnappedTarget || isOriginPort || (isHovered && role == .output) {
                Image(systemName: role == .output ? "plus" : "checkmark")
                    .font(.system(size: 8.5, weight: .black))
                    .foregroundStyle(.white)
            } else if role == .output {
                Circle()
                    .fill(isConnected || isCardActive ? accentColor : strokeColor)
                    .frame(width: 5.5, height: 5.5)
            } else if isConnected || isValidDropTarget {
                Circle()
                    .fill(isValidDropTarget ? highlightColor : accentColor.opacity(0.75))
                    .frame(width: 4.5, height: 4.5)
            }
        }
        .frame(width: 38, height: 38)
        .contentShape(Circle())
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
                ? "Output Port (出口) — Drag to another note card to connect"
                : "Input Port (入口) — Drop a wire here or drag to an upstream note"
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

// MARK: - Sleek Xmind Topic Capsule (Central Hero / Main Branch / Subtopic, 214 × 64 pt)

/// Authentic Xmind topic node with crisp visual hierarchy:
/// - Central Topic (Depth 0 root): rich dual-stop gradient hero capsule with bold white title.
/// - Main Branch (Depth 1): vibrant branch-tinted rounded pill with accent border & soft glow.
/// - Subtopic (Depth 2+ / floating): ultra-clean capsule with vivid branch-colored accent bar.
struct XmindTopicNodeView: View, Equatable {
    let node: GraphNode
    let theme: XmindColorTheme
    let accentHex: String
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

    static func == (lhs: XmindTopicNodeView, rhs: XmindTopicNodeView) -> Bool {
        lhs.node == rhs.node
            && lhs.theme == rhs.theme
            && lhs.accentHex == rhs.accentHex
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
        GraphTheme.swiftUIColor(hex: accentHex)
    }

    private var isCentralHero: Bool {
        node.layerIndex == 0 && node.outDegree > 0
    }

    private var isMainBranch: Bool {
        node.layerIndex == 1
    }

    private var reparentColor: Color {
        isReparentReverseTarget
            ? Color(red: 0.56, green: 0.34, blue: 0.96)
            : Color(red: 0.14, green: 0.77, blue: 0.45)
    }

    private var cornerRadius: CGFloat {
        isCentralHero ? 16 : (isMainBranch ? 12 : 10)
    }

    private var borderColor: Color {
        if isReparentDropTarget { return reparentColor }
        if isWireSnapTarget { return Color(red: 0.14, green: 0.77, blue: 0.45) }
        if isFocused || isDragging { return isCentralHero ? Color.white.opacity(0.92) : accentColor }
        if isHovered || isConnectedNeighbor { return accentColor.opacity(0.88) }
        if isCentralHero { return Color.white.opacity(0.18) }
        if isMainBranch { return accentColor.opacity(palette.isDark ? 0.62 : 0.48) }
        return accentColor.opacity(palette.isDark ? 0.34 : 0.28)
    }

    private var borderWidth: CGFloat {
        if isReparentDropTarget { return 2.8 }
        if isWireSnapTarget { return 2.3 }
        if isFocused || isDragging { return 2.1 }
        if isHovered { return 1.6 }
        return isMainBranch ? 1.35 : 1.1
    }

    private var shadowColor: Color {
        if isReparentDropTarget { return reparentColor.opacity(0.45) }
        if isWireSnapTarget { return Color(red: 0.14, green: 0.77, blue: 0.45).opacity(0.38) }
        if isCentralHero { return GraphTheme.swiftUIColor(hex: theme.centralTopicHex).opacity(palette.isDark ? 0.48 : 0.30) }
        if isFocused || isDragging { return accentColor.opacity(palette.isDark ? 0.46 : 0.28) }
        if isHovered { return accentColor.opacity(palette.isDark ? 0.30 : 0.18) }
        return Color.black.opacity(palette.isDark ? 0.32 : 0.07)
    }

    private var shadowRadius: CGFloat {
        if isReparentDropTarget { return 18 }
        if isFocused || isDragging { return 14 }
        if isCentralHero { return 12 }
        if isHovered { return 9 }
        return 4.5
    }

    var body: some View {
        let size = DiagramCardMetrics.topic.cardSize
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        HStack(spacing: 8) {
            if !isCentralHero {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(accentColor)
                    .frame(width: isMainBranch ? 4.5 : 3.5, height: isMainBranch ? 30 : 26)
            }

            if let marker {
                Image(systemName: marker.systemImage)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(isCentralHero ? Color.white : GraphTheme.swiftUIColor(hex: marker.colorHex))
            }

            VStack(alignment: .leading, spacing: 2.5) {
                Text(node.displayTitle)
                    .font(.system(
                        size: isCentralHero ? 15 : (isMainBranch ? 13.5 : 12.5),
                        weight: isCentralHero ? .bold : (isMainBranch ? .semibold : .medium)
                    ))
                    .foregroundStyle(isCentralHero ? Color.white : palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let subtitle = compactSubtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isCentralHero ? Color.white.opacity(0.78) : palette.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 2)

            if isHovered || isFocused {
                Button(action: onOpenNote) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isCentralHero ? Color.white : accentColor)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle().fill(
                                isCentralHero
                                    ? Color.white.opacity(0.20)
                                    : accentColor.opacity(palette.isDark ? 0.22 : 0.12)
                            )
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
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .padding(.horizontal, isCentralHero ? 16 : 12)
        .padding(.vertical, 8)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .background(
            Group {
                if isCentralHero {
                    shape.fill(
                        LinearGradient(
                            colors: [
                                GraphTheme.swiftUIColor(hex: theme.centralTopicHex),
                                GraphTheme.swiftUIColor(hex: theme.centralTopicSecondaryHex)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                } else if isMainBranch {
                    shape.fill(palette.cardFill)
                        .overlay(shape.fill(accentColor.opacity(palette.isDark ? 0.16 : 0.08)))
                } else {
                    shape.fill(palette.cardFill)
                }
            }
        )
        .overlay(
            shape
                .fill(isReparentDropTarget ? reparentColor.opacity(palette.isDark ? 0.18 : 0.11) : Color.clear)
                .allowsHitTesting(false)
        )
        .clipShape(shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: borderWidth))
        .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: isHovered || isDragging || isCentralHero ? 4 : 2)
        .scaleEffect(isDraggingOverDropTarget ? 0.94 : (isReparentDropTarget ? 1.035 : (isHovered && !isDragging ? 1.02 : 1.0)))
        .opacity(isDraggingOverDropTarget ? 0.84 : (isDimmed ? 0.30 : 1.0))
        .animation(.spring(response: 0.24, dampingFraction: 0.80), value: isHovered)
        .animation(.spring(response: 0.22, dampingFraction: 0.80), value: isReparentDropTarget)
        .animation(.spring(response: 0.22, dampingFraction: 0.80), value: isFocused)
        .animation(.easeOut(duration: 0.18), value: isDimmed)
        .contentShape(shape)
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

    private var compactSubtitle: String? {
        if node.isLocked { return "Locked" }
        let trimmed = node.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if node.checklistTotal > 0 { return "\(node.checklistCompleted)/\(node.checklistTotal) tasks" }
        if !node.tags.isEmpty { return node.tags.prefix(2).map { "#\($0)" }.joined(separator: " ") }
        return node.folderName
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
        .scaleEffect(isDraggingOverDropTarget ? 0.94 : (isReparentDropTarget ? 1.025 : (isHovered && !isDragging ? 1.015 : 1.0)))
        .opacity(isDraggingOverDropTarget ? 0.84 : (isDimmed ? 0.34 : 1.0))
        .animation(.spring(response: 0.24, dampingFraction: 0.80), value: isHovered)
        .animation(.spring(response: 0.22, dampingFraction: 0.80), value: isReparentDropTarget)
        .animation(.spring(response: 0.22, dampingFraction: 0.80), value: isFocused)
        .animation(.easeOut(duration: 0.18), value: isDimmed)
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
