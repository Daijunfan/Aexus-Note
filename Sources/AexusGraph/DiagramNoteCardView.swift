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
    let progressTrack: Color
    let hudBackground: Color
    let hudBorder: Color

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
                progressTrack: Color.white.opacity(0.09),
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
                progressTrack: Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.08),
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
        if isSnappedTarget { return 15.5 }
        if isHovered || isOriginPort { return 13.5 }
        if isValidDropTarget { return 12.5 }
        return 11.0
    }

    private var haloDiameter: CGFloat {
        if isSnappedTarget { return 26 }
        if isHovered || isOriginPort { return 22 }
        if isValidDropTarget { return 20 }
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
                    .font(.system(size: 6.5, weight: .black))
                    .foregroundStyle(.white)
            } else if role == .output {
                Circle()
                    .fill(isConnected || isCardActive ? accentColor : strokeColor)
                    .frame(width: 4, height: 4)
            } else if isConnected || isValidDropTarget {
                Circle()
                    .fill(isValidDropTarget ? highlightColor : accentColor.opacity(0.75))
                    .frame(width: 3.5, height: 3.5)
            }
        }
        .frame(width: 30, height: 30)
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
        .help(
            role == .output
                ? "Output Port (出口) — Drag to another note card to connect"
                : "Input Port (入口) — Drop a wire here or drag to an upstream note"
        )
    }
}

// MARK: - Structured Draw.io Note Card (Full Mode, 268 × 148 pt)

/// Multi-zone architectural note card inspired by structured orchestration canvases, adapted strictly to Notes.
struct DiagramNoteCardView: View, Equatable {
    let node: GraphNode
    let isFocused: Bool
    let isSelectedNote: Bool
    let isConnectedNeighbor: Bool
    let isDimmed: Bool
    let isHovered: Bool
    let isDragging: Bool
    let isWireSnapTarget: Bool
    let palette: DiagramCanvasPalette
    let onOpenNote: () -> Void

    static func == (lhs: DiagramNoteCardView, rhs: DiagramNoteCardView) -> Bool {
        lhs.node == rhs.node
            && lhs.isFocused == rhs.isFocused
            && lhs.isSelectedNote == rhs.isSelectedNote
            && lhs.isConnectedNeighbor == rhs.isConnectedNeighbor
            && lhs.isDimmed == rhs.isDimmed
            && lhs.isHovered == rhs.isHovered
            && lhs.isDragging == rhs.isDragging
            && lhs.isWireSnapTarget == rhs.isWireSnapTarget
            && lhs.palette.isDark == rhs.palette.isDark
    }

    private var accentColor: Color {
        GraphTheme.swiftUIColor(hex: node.folderColorHex)
    }

    private var roleBadgeText: String {
        if node.isLocked { return "Locked" }
        if node.isPinned { return "Pinned" }
        if node.degree >= 3 { return "Hub" }
        if node.inDegree == 0 && node.outDegree > 0 { return "Root" }
        if node.inDegree > 0 && node.outDegree == 0 { return "Leaf" }
        return "Note"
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

    private var snippetLine: String {
        if node.isLocked {
            return "Encrypted note — unlock to view"
        }
        let trimmed = node.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return "Click Open to edit this note"
    }

    private var progressRatio: Double {
        if node.checklistTotal > 0 {
            return min(1.0, max(0.0, Double(node.checklistCompleted) / Double(node.checklistTotal)))
        }
        let linkScore = Double(min(node.degree, 6)) / 8.0
        let wordScore = Double(min(node.wordCount, 600)) / 1200.0
        return min(1.0, max(0.14, linkScore + wordScore))
    }

    private var progressMetricLabel: String {
        if node.checklistTotal > 0 {
            let pct = Int((progressRatio * 100.0).rounded())
            return "\(node.checklistCompleted)/\(node.checklistTotal) tasks · \(pct)%"
        }
        if node.degree > 0 {
            return "\(node.outDegree) out · \(node.inDegree) in · \(node.wordCount)w"
        }
        return "\(node.wordCount) \(node.wordCount == 1 ? "word" : "words")"
    }

    private var headerRightPillText: String {
        if let firstTag = node.tags.first, !firstTag.isEmpty {
            return "#\(firstTag)"
        }
        return "L\(node.layerIndex + 1) · #\(node.orderInLayer + 1)/\(max(1, node.layerCountInRank))"
    }

    private var footerDateText: String {
        if node.updatedAt.timeIntervalSince1970 <= 1 {
            return node.isPinned ? "Pinned" : "Note"
        }
        return Self.compactDateString(for: node.updatedAt)
    }

    private var effectiveBorderColor: Color {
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
        if isWireSnapTarget { return 2.2 }
        if isFocused || isDragging { return 1.9 }
        if isConnectedNeighbor || isHovered { return 1.4 }
        return 1.0
    }

    private var glowRadius: CGFloat {
        if isWireSnapTarget { return palette.isDark ? 18 : 13 }
        if isFocused || isDragging { return palette.isDark ? 16 : 11 }
        if isConnectedNeighbor || isHovered { return palette.isDark ? 9 : 6 }
        return palette.isDark ? 4 : 5
    }

    private var glowColor: Color {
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
            // 1. Tinted diagonal-hatched top header bar
            headerStrip

            // 2. Recessed structured note content box
            insetContentBox
                .padding(.horizontal, 7)
                .padding(.top, 5)

            // 3. Slim colored progress/richness bar + right-aligned metric
            metricBarRow
                .padding(.horizontal, 9)
                .padding(.top, 5)

            Spacer(minLength: 2)

            // 4. Compact 2-column footer row
            footerStrip
                .padding(.horizontal, 9)
                .padding(.bottom, 6)
        }
        .frame(width: DiagramCardMetrics.full.cardSize.width, height: DiagramCardMetrics.full.cardSize.height)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.cardFill)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(effectiveBorderColor, lineWidth: effectiveBorderWidth)
        )
        .shadow(color: glowColor, radius: glowRadius, x: 0, y: isFocused ? 2 : 3)
        .opacity(isDimmed ? 0.34 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var headerStrip: some View {
        ZStack {
            accentColor.opacity(palette.isDark ? 0.16 : 0.11)

            DiagonalHeaderHatchView(
                color: accentColor.opacity(palette.isDark ? 0.16 : 0.14),
                spacing: 8
            )

            HStack(spacing: 5) {
                // Node code chip (N1, N2...)
                Text(node.nodeCode.isEmpty ? "N" : node.nodeCode)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(palette.isDark ? Color.black.opacity(0.32) : Color.white.opacity(0.82))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.45), lineWidth: 0.7)
                    )

                // Role chip (Hub / Root / Pinned / Note)
                Text(roleBadgeText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(palette.chipFill)
                    )

                Spacer(minLength: 4)

                // Right status / tag / rank pill
                HStack(spacing: 4) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5, height: 5)
                    Text(headerRightPillText)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.isDark ? accentColor.opacity(0.95) : palette.primaryText.opacity(0.82))
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(accentColor.opacity(palette.isDark ? 0.18 : 0.14))
                )
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 26)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(accentColor.opacity(palette.isDark ? 0.25 : 0.18))
                .frame(height: 0.75)
        }
    }

    private var insetContentBox: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(accentColor.opacity(palette.isDark ? 0.18 : 0.13))
                        .frame(width: 24, height: 24)
                    Image(systemName: contentSymbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(node.displayTitle)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 2)

                        if node.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(accentColor)
                        }
                    }

                    Text(snippetLine)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            // Bottom micro-bar inside inset card (tags/links + Open pill)
            HStack(spacing: 5) {
                if !node.tags.isEmpty {
                    HStack(spacing: 4) {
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
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "link")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(palette.tertiaryText)
                        Text(node.degree == 0 ? "Unlinked note" : "\(node.degree) \(node.degree == 1 ? "connection" : "connections")")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(palette.tertiaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Button(action: onOpenNote) {
                    HStack(spacing: 2.5) {
                        Text("Open")
                            .font(.system(size: 9.5, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(isFocused ? accentColor : palette.primaryText.opacity(0.86))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(isFocused ? accentColor.opacity(palette.isDark ? 0.22 : 0.14) : palette.chipFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(
                                isFocused ? accentColor.opacity(0.55) : palette.insetBorder,
                                lineWidth: 0.75
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("Open \"\(node.displayTitle)\" in Editor")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(palette.isDark ? Color.white.opacity(0.03) : Color.black.opacity(0.025))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .strokeBorder(palette.insetBorder, lineWidth: 0.6)
            )
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.insetFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(palette.insetBorder, lineWidth: 0.75)
        )
    }

    private var metricBarRow: some View {
        HStack(spacing: 8) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(palette.progressTrack)
                        .frame(height: 3)
                    Capsule()
                        .fill(accentColor.opacity(isFocused ? 0.95 : 0.75))
                        .frame(width: max(6, proxy.size.width * CGFloat(progressRatio)), height: 3)
                }
            }
            .frame(height: 3)

            Text(progressMetricLabel)
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(palette.tertiaryText)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var footerStrip: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(accentColor.opacity(0.9))
                Text(node.folderName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 4.5, height: 4.5)
                Text(footerDateText)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(palette.isDark ? palette.primaryText.opacity(0.88) : palette.secondaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(accentColor.opacity(palette.isDark ? 0.16 : 0.10))
            )
            .overlay(
                Capsule()
                    .strokeBorder(accentColor.opacity(palette.isDark ? 0.38 : 0.24), lineWidth: 0.65)
            )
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
                Text(node.nodeCode.isEmpty ? "N" : node.nodeCode)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(accentColor.opacity(palette.isDark ? 0.20 : 0.14))
                    )

                Text(node.folderName)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(palette.tertiaryText)
                    .lineLimit(1)

                Spacer(minLength: 2)

                if node.degree > 0 {
                    Text("\(node.degree)")
                        .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(palette.secondaryText)
                }
            }

            Text(node.displayTitle)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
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
