import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Study Studio Design Tokens (Aligned with AexusDesignSystem & AppleNotesTheme)

public typealias StudyL10n = AexusCore.L10n

public struct StudyColorSwatch: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { hex }
    public let key: String
    public let label: String
    public let englishLabel: String
    public let hex: String

    public init(key: String, label: String, englishLabel: String? = nil, hex: String) {
        self.key = key
        self.label = label
        self.englishLabel = englishLabel ?? key.capitalized
        self.hex = hex
    }

    public var localizedLabel: String {
        L10n.t(label, englishLabel)
    }

    public var color: Color {
        Color(studyHex: hex)
    }
}

public enum StudyDesignTokens {
    public static let defaultAccentHex: String = AexusTokens.defaultAccentHex

    /// Curated 8-color MarginNote & Apple Notes highlight palette.
    public static let highlightSwatches: [StudyColorSwatch] = [
        StudyColorSwatch(key: "yellow", label: "明黄", englishLabel: "Yellow", hex: "#FFD60A"),
        StudyColorSwatch(key: "green", label: "翠绿", englishLabel: "Green", hex: "#34C759"),
        StudyColorSwatch(key: "blue", label: "晴蓝", englishLabel: "Blue", hex: "#007AFF"),
        StudyColorSwatch(key: "pink", label: "樱粉", englishLabel: "Pink", hex: "#FF2D55"),
        StudyColorSwatch(key: "purple", label: "薰紫", englishLabel: "Purple", hex: "#AF52DE"),
        StudyColorSwatch(key: "orange", label: "暖橙", englishLabel: "Orange", hex: "#FF9500"),
        StudyColorSwatch(key: "red", label: "绯红", englishLabel: "Red", hex: "#FF3B30"),
        StudyColorSwatch(key: "teal", label: "青碧", englishLabel: "Teal", hex: "#00C7BE")
    ]

    public static func normalizedHighlightHex(_ raw: String?) -> String {
        StudyHighlightPalette.normalizedOutlineHex(raw)
    }

    public static func swatchLabel(for hexOrKey: String) -> String {
        let normalized = normalizedHighlightHex(hexOrKey)
        if let match = highlightSwatches.first(where: { $0.hex.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return match.localizedLabel
        }
        return normalized
    }

    /// Subtle semantic tint color per document format for clean sidebar/header iconography.
    public static func formatTint(for format: StudyDocumentFormat) -> Color {
        switch format {
        case .pdf: return Color(studyHex: "#E05252")
        case .epub: return Color(studyHex: "#6C5CE7")
        case .web: return Color(studyHex: "#007AFF")
        case .html: return Color(studyHex: "#0A84FF")
        case .markdown: return Color(studyHex: "#5E6AD2")
        case .plainText: return Color(studyHex: "#6E7681")
        case .richText: return Color(studyHex: "#00A39A")
        case .image: return Color(studyHex: "#E59800")
        }
    }

    // MARK: - Dynamic Light Paper & Dark Surfaces (1:1 Harmonized with AexusTokens)

    public static let editorBackground = AexusTokens.canvasPaper
    public static let canvasBackground = AexusTokens.warmCanvasBackdrop

    public static let listBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(srgbRed: 0.137, green: 0.137, blue: 0.145, alpha: 1.0) // #232325
            : NSColor(srgbRed: 0.992, green: 0.992, blue: 0.984, alpha: 1.0) // #FDFDFB
    })

    public static let sidebarBackground = AexusTokens.sidebarSurface
    public static let cardBackground = AexusTokens.elevatedCard
    public static let secondarySurface = AexusTokens.subtleControlFill
    public static let hoverSurface = AexusTokens.hoverFill
    public static let subtleBorder = AexusTokens.hairline
    public static let hairlineDivider = AexusTokens.hairline

    public static let treeGuideLine = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(white: 1.0, alpha: 0.10)
            : NSColor(white: 0.0, alpha: 0.07)
    })

    public static let primaryText = AexusTokens.primaryInk
    public static let secondaryText = AexusTokens.secondaryInk
    public static let tertiaryText = AexusTokens.tertiaryInk

    // MARK: - Contrast & Selection Helpers

    public static func selectedFill(accent: Color) -> Color {
        AexusTokens.selectedFill(accent: accent)
    }

    public static func selectedBorder(accent: Color) -> Color {
        AexusTokens.selectedBorder(accent: accent)
    }

    public static func contrastingForeground(forHex hex: String) -> Color {
        guard let rgba = Color.parseStudyHexRGBA(hex) else {
            return Color.black.opacity(0.88)
        }
        let luminance = 0.2126 * rgba.red + 0.7152 * rgba.green + 0.0722 * rgba.blue
        return luminance > 0.52 ? Color.black.opacity(0.88) : Color.white
    }

    public static func accessibleAccentText(for accentHex: String) -> Color {
        guard let rgba = Color.parseStudyHexRGBA(accentHex) else {
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.isStudyDarkMode
                    ? NSColor(srgbRed: 0.961, green: 0.761, blue: 0.067, alpha: 1.0)
                    : NSColor(srgbRed: 0.561, green: 0.376, blue: 0.0, alpha: 1.0)
            })
        }
        let luminance = 0.2126 * rgba.red + 0.7152 * rgba.green + 0.0722 * rgba.blue
        if luminance > 0.45 {
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.isStudyDarkMode
                    ? NSColor(srgbRed: CGFloat(rgba.red), green: CGFloat(rgba.green), blue: CGFloat(rgba.blue), alpha: 1.0)
                    : NSColor(
                        srgbRed: CGFloat(max(0.0, rgba.red * 0.58)),
                        green: CGFloat(max(0.0, rgba.green * 0.54)),
                        blue: CGFloat(max(0.0, rgba.blue * 0.45)),
                        alpha: 1.0
                    )
            })
        }
        return Color(studyHex: accentHex)
    }

    // MARK: - Motion Springs (Aligned with AexusMotion)

    public static let hoverAnimation: Animation = AexusMotion.microHover
    public static let microSpring: Animation = AexusMotion.snappySpring
    public static let panelSpring: Animation = AexusMotion.panelSpring
    public static let cardFlySpring: Animation = AexusMotion.showcaseSpring

    // MARK: - Typography

    public static func panelHeaderFont(scale: CGFloat = 1.0) -> Font {
        .system(size: 14.5 * scale, weight: .bold)
    }

    public static func sidebarSectionFont(scale: CGFloat = 1.0) -> Font {
        .system(size: 12.0 * scale, weight: .semibold)
    }
}

// MARK: - Crisp 0.5pt Hairline Divider

public struct StudyHairlineDivider: View {
    static let thickness: CGFloat = 0.5
    public enum Axis {
        case horizontal
        case vertical
    }

    public let axis: Axis

    public init(axis: Axis = .horizontal) {
        self.axis = axis
    }

    public var body: some View {
        switch axis {
        case .horizontal:
            Rectangle()
                .fill(StudyDesignTokens.hairlineDivider)
                .frame(height: Self.thickness)
        case .vertical:
            Rectangle()
                .fill(StudyDesignTokens.hairlineDivider)
                .frame(width: Self.thickness)
        }
    }
}

// MARK: - Miniature Circular Reading Progress Ring

public struct StudyCircularProgressRing: View {
    public let progress: Double
    public let size: CGFloat
    public let lineWidth: CGFloat
    public let accentColor: Color

    public init(
        progress: Double,
        size: CGFloat = 18,
        lineWidth: CGFloat = 2.2,
        accentColor: Color
    ) {
        self.progress = min(1.0, max(0.0, progress))
        self.size = size
        self.lineWidth = lineWidth
        self.accentColor = accentColor
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(StudyDesignTokens.secondarySurface, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: CGFloat(progress))
                .stroke(
                    accentColor,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.22), value: progress)

            if progress >= 0.995 {
                Image(systemName: "checkmark")
                    .font(.system(size: max(6.5, size * 0.42), weight: .bold))
                    .foregroundStyle(accentColor)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Reusable Tactile Hover Micro-Action Capsule

public struct StudyMicroActionCapsule: View {
    public let title: String?
    public let systemImage: String
    public let tintColor: Color?
    public let isEnabled: Bool
    public let tooltip: String
    public let action: () -> Void

    @State private var isHovered: Bool = false

    public init(
        title: String? = nil,
        systemImage: String,
        tintColor: Color? = nil,
        isEnabled: Bool = true,
        tooltip: String = "",
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tintColor = tintColor
        self.isEnabled = isEnabled
        self.tooltip = tooltip
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, title == nil ? 6 : 7.5)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isHovered && isEnabled
                            ? (tintColor?.opacity(0.20) ?? StudyDesignTokens.hoverSurface)
                            : (tintColor?.opacity(0.12) ?? StudyDesignTokens.secondarySurface.opacity(0.88))
                    )
            )
            .foregroundStyle(
                !isEnabled
                    ? StudyDesignTokens.tertiaryText.opacity(0.45)
                    : (tintColor ?? StudyDesignTokens.primaryText.opacity(0.86))
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 10, showHoverBackground: false))
        .disabled(!isEnabled)
        .onHover { hovering in
            withAnimation(StudyDesignTokens.hoverAnimation) {
                isHovered = hovering
            }
        }
        .studyPointingHand(isEnabled)
        .help(tooltip)
    }
}

// MARK: - Pointing Hand Cursor Modifier

private struct StudyPointingHandModifier: ViewModifier {
    let isEnabled: Bool
    @State private var isHovering: Bool = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                guard isEnabled else {
                    if isHovering {
                        NSCursor.pop()
                        isHovering = false
                    }
                    return
                }
                if hovering && !isHovering {
                    NSCursor.pointingHand.push()
                    isHovering = true
                } else if !hovering && isHovering {
                    NSCursor.pop()
                    isHovering = false
                }
            }
            .onDisappear {
                if isHovering {
                    NSCursor.pop()
                    isHovering = false
                }
            }
    }
}

public extension View {
    func studyPointingHand(_ isEnabled: Bool = true) -> some View {
        modifier(StudyPointingHandModifier(isEnabled: isEnabled))
    }
}

// MARK: - In-Memory Async Snapshot Image Cache (Eliminates Main-Thread Disk I/O in SwiftUI body)

/// Non-blocking snapshot thumbnail view that never performs synchronous disk I/O inside SwiftUI body.
public struct StudyAsyncSnapshotImageView: View {
    public let path: String
    public let height: CGFloat
    public let cornerRadius: CGFloat

    public init(path: String, height: CGFloat = 64, cornerRadius: CGFloat = 6) {
        self.path = path
        self.height = height
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        StudySnapshotImageContentView(
            source: StudySnapshotImageCache.shared.source(forPath: path),
            height: height,
            cornerRadius: cornerRadius
        )
    }
}

private struct StudySnapshotImageContentView: View {
    @ObservedObject var source: StudySnapshotImageSource
    let height: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let cache = StudySnapshotImageCache.shared
        Group {
            if let nsImg = source.image {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFill()
                    .frame(height: height)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(StudyDesignTokens.secondarySurface)
                    .frame(height: height)
                    .frame(maxWidth: .infinity)
                    .overlay(
                        Image(systemName: "photo")
                            .font(.system(size: 14, weight: .light))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                    )
                    .onAppear {
                        cache.preloadIfNeeded(atPath: source.path)
                    }
            }
        }
        .onChange(of: source.path) { _, newPath in
            if source.image == nil {
                cache.preloadIfNeeded(atPath: newPath)
            }
        }
    }
}

// MARK: - Hex Color Parsing

public extension Color {
    init(studyHex: String) {
        let parsed = Color.parseStudyHexRGBA(studyHex) ?? (0.898, 0.663, 0.0, 1.0)
        self.init(.sRGB, red: parsed.red, green: parsed.green, blue: parsed.blue, opacity: parsed.alpha)
    }

    internal static func parseStudyHexRGBA(_ raw: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        guard !trimmed.isEmpty, Scanner(string: trimmed).scanHexInt64(&value) else {
            return nil
        }
        switch trimmed.count {
        case 3:
            let r = Double((value >> 8) & 0xF) / 15.0
            let g = Double((value >> 4) & 0xF) / 15.0
            let b = Double(value & 0xF) / 15.0
            return (r, g, b, 1.0)
        case 6:
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return (r, g, b, 1.0)
        case 8:
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            return (r, g, b, a)
        default:
            return nil
        }
    }
}

private extension NSAppearance {
    var isStudyDarkMode: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

// MARK: - MarginNote Rich Comment Note Block Helper (Ported from studyHelpers.ts)

public enum StudyCommentBlock: Identifiable, Equatable, Sendable {
    case heading(lineIndex: Int, level: Int, text: String)
    case todo(lineIndex: Int, isChecked: Bool, text: String)
    case callout(lineIndex: Int, text: String)
    case divider(lineIndex: Int)
    case paragraph(lineIndex: Int, text: String)

    public var id: Int {
        switch self {
        case .heading(let idx, _, _),
             .todo(let idx, _, _),
             .callout(let idx, _),
             .divider(let idx),
             .paragraph(let idx, _):
            return idx
        }
    }
}

public struct ParsedStudyComment: Equatable, Sendable {
    public let blocks: [StudyCommentBlock]
    public let completedTodos: Int
    public let totalTodos: Int
    public let firstCallout: String
    public let plainPreview: String

    public static let empty = ParsedStudyComment(
        blocks: [],
        completedTodos: 0,
        totalTodos: 0,
        firstCallout: "",
        plainPreview: ""
    )
}

public enum StudyCommentNoteHelper {
    public struct QuickInsertCommand: Identifiable, Sendable {
        public let id: String
        public let label: String
        public let icon: String
        public let snippet: String
    }

    public static var quickCommands: [QuickInsertCommand] {
        [
            QuickInsertCommand(id: "todo", label: L10n.t("待办", "To-Do"), icon: "checkmark.square", snippet: "- [ ] "),
            QuickInsertCommand(id: "callout", label: L10n.t("提示框", "Callout"), icon: "lightbulb", snippet: "> 💡 "),
            QuickInsertCommand(id: "heading", label: L10n.t("小标题", "Heading"), icon: "number", snippet: "### "),
            QuickInsertCommand(id: "quote", label: L10n.t("引用", "Quote"), icon: "text.quote", snippet: "> "),
            QuickInsertCommand(id: "divider", label: L10n.t("分割线", "Divider"), icon: "minus", snippet: "\n---\n")
        ]
    }

    public static func parse(_ raw: String) -> ParsedStudyComment {
        let trimmedAll = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else { return .empty }

        let lines = raw.components(separatedBy: .newlines)
        var blocks: [StudyCommentBlock] = []
        var completed = 0
        var total = 0
        var firstCallout = ""
        var previews: [String] = []

        for (index, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                let text = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                total += 1
                blocks.append(.todo(lineIndex: index, isChecked: false, text: text))
                continue
            }
            if trimmed.lowercased().hasPrefix("- [x] ") || trimmed.lowercased().hasPrefix("* [x] ") {
                let text = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                total += 1
                completed += 1
                blocks.append(.todo(lineIndex: index, isChecked: true, text: text))
                continue
            }
            if trimmed == "---" || trimmed == "----" {
                blocks.append(.divider(lineIndex: index))
                continue
            }
            if trimmed.hasPrefix("### ") {
                let text = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                blocks.append(.heading(lineIndex: index, level: 3, text: text))
                previews.append(text)
                continue
            }
            if trimmed.hasPrefix("## ") {
                let text = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                blocks.append(.heading(lineIndex: index, level: 2, text: text))
                previews.append(text)
                continue
            }
            if trimmed.hasPrefix("# ") {
                let text = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                blocks.append(.heading(lineIndex: index, level: 1, text: text))
                previews.append(text)
                continue
            }
            if trimmed.hasPrefix(">") {
                let text = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    if firstCallout.isEmpty { firstCallout = text }
                    blocks.append(.callout(lineIndex: index, text: text))
                }
                continue
            }
            blocks.append(.paragraph(lineIndex: index, text: trimmed))
            previews.append(trimmed)
        }

        return ParsedStudyComment(
            blocks: blocks,
            completedTodos: completed,
            totalTodos: total,
            firstCallout: firstCallout,
            plainPreview: previews.joined(separator: " · ")
        )
    }

    public static func toggleChecklistLine(in raw: String, lineIndex: Int) -> String {
        var lines = raw.components(separatedBy: "\n")
        guard lineIndex >= 0, lineIndex < lines.count else { return raw }
        let line = lines[lineIndex]
        if let range = line.range(of: "[ ]") {
            lines[lineIndex].replaceSubrange(range, with: "[x]")
        } else if let range = line.range(of: "[x]") {
            lines[lineIndex].replaceSubrange(range, with: "[ ]")
        } else if let range = line.range(of: "[X]") {
            lines[lineIndex].replaceSubrange(range, with: "[ ]")
        }
        return lines.joined(separator: "\n")
    }
}
