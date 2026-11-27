import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Study Studio Design Tokens (1:1 Aligned with AppleNotesTheme)

public struct StudyColorSwatch: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { hex }
    public let key: String
    public let label: String
    public let hex: String

    public init(key: String, label: String, hex: String) {
        self.key = key
        self.label = label
        self.hex = hex
    }

    public var color: Color {
        Color(studyHex: hex)
    }
}

public enum StudyDesignTokens {
    public static let defaultAccentHex: String = "#E5A900"

    /// Curated 8-color MarginNote & Apple Notes highlight palette.
    public static let highlightSwatches: [StudyColorSwatch] = [
        StudyColorSwatch(key: "yellow", label: "明黄", hex: "#FFD60A"),
        StudyColorSwatch(key: "green", label: "翠绿", hex: "#34C759"),
        StudyColorSwatch(key: "blue", label: "晴蓝", hex: "#007AFF"),
        StudyColorSwatch(key: "pink", label: "樱粉", hex: "#FF2D55"),
        StudyColorSwatch(key: "purple", label: "薰紫", hex: "#AF52DE"),
        StudyColorSwatch(key: "orange", label: "暖橙", hex: "#FF9500"),
        StudyColorSwatch(key: "red", label: "绯红", hex: "#FF3B30"),
        StudyColorSwatch(key: "teal", label: "青碧", hex: "#00C7BE")
    ]

    public static func normalizedHighlightHex(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return "#FFD60A"
        }
        if let byKey = highlightSwatches.first(where: { $0.key.caseInsensitiveCompare(raw) == .orderedSame }) {
            return byKey.hex
        }
        let withHash = raw.hasPrefix("#") ? raw.uppercased() : "#\(raw.uppercased())"
        if Color.parseStudyHexRGBA(withHash) != nil {
            return withHash
        }
        return "#FFD60A"
    }

    public static func swatchLabel(for hexOrKey: String) -> String {
        let normalized = normalizedHighlightHex(hexOrKey)
        if let match = highlightSwatches.first(where: { $0.hex.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return match.label
        }
        return normalized
    }

    // MARK: - Dynamic Light Paper & Dark Surfaces

    public static let editorBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.122, alpha: 1.0) // #1E1E1F
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
    })

    public static let canvasBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(srgbRed: 0.110, green: 0.112, blue: 0.118, alpha: 1.0) // #1C1C1E
            : NSColor(srgbRed: 0.984, green: 0.980, blue: 0.969, alpha: 1.0) // #FBF9F7
    })

    public static let listBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(srgbRed: 0.137, green: 0.137, blue: 0.145, alpha: 1.0) // #232325
            : NSColor(srgbRed: 0.992, green: 0.992, blue: 0.984, alpha: 1.0) // #FDFDFB
    })

    public static let sidebarBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.133, alpha: 1.0) // #202022
            : NSColor(srgbRed: 0.976, green: 0.973, blue: 0.961, alpha: 1.0) // #F9F8F5
    })

    public static let cardBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(srgbRed: 0.157, green: 0.157, blue: 0.169, alpha: 1.0) // #28282B
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
    })

    public static let secondarySurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(srgbRed: 0.173, green: 0.173, blue: 0.180, alpha: 1.0) // #2C2C2E
            : NSColor(srgbRed: 0.949, green: 0.949, blue: 0.961, alpha: 1.0) // #F2F2F5
    })

    public static let hoverSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(white: 1.0, alpha: 0.06)
            : NSColor(white: 0.0, alpha: 0.04)
    })

    public static let subtleBorder = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(white: 1.0, alpha: 0.11)
            : NSColor(white: 0.0, alpha: 0.08)
    })

    public static let hairlineDivider = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(white: 1.0, alpha: 0.10)
            : NSColor(white: 0.0, alpha: 0.09)
    })

    public static let treeGuideLine = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isStudyDarkMode
            ? NSColor(white: 1.0, alpha: 0.11)
            : NSColor(white: 0.0, alpha: 0.08)
    })

    public static let primaryText = Color(nsColor: .labelColor)
    public static let secondaryText = Color(nsColor: .secondaryLabelColor)
    public static let tertiaryText = Color(nsColor: .tertiaryLabelColor)

    // MARK: - Contrast & Selection Helpers

    public static func selectedFill(accent: Color) -> Color {
        accent.opacity(0.15)
    }

    public static func selectedBorder(accent: Color) -> Color {
        accent.opacity(0.38)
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

    // MARK: - Motion Springs

    public static let microSpring: Animation = .snappy(duration: 0.20)
    public static let panelSpring: Animation = .spring(response: 0.28, dampingFraction: 0.84)
    public static let cardFlySpring: Animation = .spring(response: 0.42, dampingFraction: 0.78)

    // MARK: - Typography

    public static func panelHeaderFont(scale: CGFloat = 1.0) -> Font {
        .system(size: 15.5 * scale, weight: .bold)
    }

    public static func sidebarSectionFont(scale: CGFloat = 1.0) -> Font {
        .system(size: 12.5 * scale, weight: .bold)
    }
}

// MARK: - Crisp 0.5pt Hairline Divider

public struct StudyHairlineDivider: View {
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
                .frame(height: 0.5)
        case .vertical:
            Rectangle()
                .fill(StudyDesignTokens.hairlineDivider)
                .frame(width: 0.5)
        }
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

    public static let quickCommands: [QuickInsertCommand] = [
        QuickInsertCommand(id: "todo", label: "待办", icon: "checkmark.square", snippet: "- [ ] "),
        QuickInsertCommand(id: "callout", label: "提示框", icon: "lightbulb", snippet: "> 💡 "),
        QuickInsertCommand(id: "heading", label: "小标题", icon: "number", snippet: "### "),
        QuickInsertCommand(id: "quote", label: "引用", icon: "text.quote", snippet: "> "),
        QuickInsertCommand(id: "cloze", label: "挖空", icon: "rectangle.dashed", snippet: "{{c1::核心概念}}"),
        QuickInsertCommand(id: "divider", label: "分割线", icon: "minus", snippet: "\n---\n")
    ]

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
