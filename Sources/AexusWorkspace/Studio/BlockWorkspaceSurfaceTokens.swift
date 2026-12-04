import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Cover Banner Presets & Visual Tokens for Notion Block Workspace

/// Curated Notion-style page cover presets harmonized with Sequoia Light Paper & Dark Mode.
public enum BlockWorkspaceCoverPreset: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case paper = "paper"
    case dusk = "dusk"
    case sage = "sage"
    case ocean = "ocean"
    case sunset = "sunset"
    case sand = "sand"
    case rose = "rose"
    case midnight = "midnight"
    case aurora = "aurora"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .paper: return L10n.t("暖纸", "Warm Paper")
        case .dusk: return L10n.t("暮色紫", "Royal Dusk")
        case .sage: return L10n.t("鼠尾草绿", "Botanical Sage")
        case .ocean: return L10n.t("深海蓝", "Deep Ocean")
        case .sunset: return L10n.t("琥珀日落", "Amber Sunset")
        case .sand: return L10n.t("流沙金", "Golden Sand")
        case .rose: return L10n.t("丝绒玫瑰", "Velvet Rose")
        case .midnight: return L10n.t("午夜墨蓝", "Midnight Ink")
        case .aurora: return L10n.t("北境极光", "Nordic Aurora")
        }
    }

    public var accentHex: String {
        switch self {
        case .paper: return "#AF845F"
        case .dusk: return "#7272CC"
        case .sage: return "#34C759"
        case .ocean: return "#007AFF"
        case .sunset: return "#FF9500"
        case .sand: return "#E5A900"
        case .rose: return "#FF2D55"
        case .midnight: return "#5856D6"
        case .aurora: return "#00C7BE"
        }
    }

    public func gradient(for scheme: ColorScheme) -> LinearGradient {
        let isDark = (scheme == .dark)
        let stops: [Color]
        switch self {
        case .paper:
            stops = isDark
                ? [Color(wsHex: "#2C2620"), Color(wsHex: "#1F1D1B"), Color(wsHex: "#29231C")]
                : [Color(wsHex: "#F6EFE4"), Color(wsHex: "#EDE2D0"), Color(wsHex: "#F9F5EE")]
        case .dusk:
            stops = isDark
                ? [Color(wsHex: "#2B2244"), Color(wsHex: "#1F2647"), Color(wsHex: "#35213E")]
                : [Color(wsHex: "#E5DEFA"), Color(wsHex: "#D6E4FF"), Color(wsHex: "#F3DFF7")]
        case .sage:
            stops = isDark
                ? [Color(wsHex: "#1C3127"), Color(wsHex: "#1B2924"), Color(wsHex: "#24382B")]
                : [Color(wsHex: "#DCF2E4"), Color(wsHex: "#E8F5EC"), Color(wsHex: "#D3EBDC")]
        case .ocean:
            stops = isDark
                ? [Color(wsHex: "#132B45"), Color(wsHex: "#183652"), Color(wsHex: "#102238")]
                : [Color(wsHex: "#D6EAFF"), Color(wsHex: "#E3F2FF"), Color(wsHex: "#C7E2FF")]
        case .sunset:
            stops = isDark
                ? [Color(wsHex: "#3E2419"), Color(wsHex: "#442D18"), Color(wsHex: "#2E1C24")]
                : [Color(wsHex: "#FFE4D1"), Color(wsHex: "#FFF0D6"), Color(wsHex: "#FFD8DC")]
        case .sand:
            stops = isDark
                ? [Color(wsHex: "#382E18"), Color(wsHex: "#2C2517"), Color(wsHex: "#3B311C")]
                : [Color(wsHex: "#FBF0D4"), Color(wsHex: "#F5E4B8"), Color(wsHex: "#FDF7E7")]
        case .rose:
            stops = isDark
                ? [Color(wsHex: "#3D1D2B"), Color(wsHex: "#2E1B29"), Color(wsHex: "#422129")]
                : [Color(wsHex: "#FFDCE6"), Color(wsHex: "#FCE8F1"), Color(wsHex: "#FFD4DC")]
        case .midnight:
            stops = isDark
                ? [Color(wsHex: "#15192B"), Color(wsHex: "#1F2542"), Color(wsHex: "#121521")]
                : [Color(wsHex: "#DCE1F7"), Color(wsHex: "#E7ECFC"), Color(wsHex: "#CFD7F2")]
        case .aurora:
            stops = isDark
                ? [Color(wsHex: "#143336"), Color(wsHex: "#1B2F44"), Color(wsHex: "#19382E")]
                : [Color(wsHex: "#D2F6F2"), Color(wsHex: "#DCF0FF"), Color(wsHex: "#D8F7E6")]
        }
        return LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    public static func resolve(_ raw: String?) -> BlockWorkspaceCoverPreset? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if let exact = BlockWorkspaceCoverPreset(rawValue: lower) {
            return exact
        }
        if lower.contains("blue") || lower.contains("ocean") { return .ocean }
        if lower.contains("purple") || lower.contains("dusk") { return .dusk }
        if lower.contains("green") || lower.contains("sage") { return .sage }
        if lower.contains("orange") || lower.contains("sunset") { return .sunset }
        if lower.contains("yellow") || lower.contains("sand") { return .sand }
        if lower.contains("pink") || lower.contains("rose") { return .rose }
        if lower.contains("teal") || lower.contains("aurora") { return .aurora }
        if lower.contains("dark") || lower.contains("midnight") { return .midnight }
        return .paper
    }
}

// MARK: - Unified Studio Theme Palette (Aligned 1:1 with AppleNotesTheme & WorkspaceDesignTokens)

public enum BlockWorkspaceTheme {
    public static let defaultGoldHex = "#E5A900"
    public static let defaultBlueHex = "#007AFF"

    public static func editorCanvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#1E1E1F") : Color(wsHex: "#FFFFFF")
    }

    public static func sidebarSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#202022") : Color(wsHex: "#F9F8F5")
    }

    public static func elevatedCard(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#262628") : Color(wsHex: "#FDFDFB")
    }

    public static func secondaryChip(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#2C2C2E") : Color(wsHex: "#F2F2F5")
    }

    public static func hoverFill(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.hoverFill(scheme)
    }

    public static func selectedRowFill(_ scheme: ColorScheme, accent: Color) -> Color {
        accent.opacity(scheme == .dark ? 0.20 : 0.13)
    }

    public static func selectedRowBorder(accent: Color) -> Color {
        accent.opacity(0.32)
    }

    public static func divider(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.085)
    }

    public static func treeGuide(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    public static let primaryText = Color(nsColor: .labelColor)
    public static let secondaryText = Color(nsColor: .secondaryLabelColor)
    public static let tertiaryText = Color(nsColor: .tertiaryLabelColor)
}

// MARK: - Reusable Studio Hairline & Icon Badge Views

public struct BlockWorkspaceHairline: View {
    public enum Axis {
        case horizontal
        case vertical
    }

    public let axis: Axis
    @Environment(\.colorScheme) private var colorScheme

    public init(_ axis: Axis = .horizontal) {
        self.axis = axis
    }

    public var body: some View {
        switch axis {
        case .horizontal:
            Rectangle()
                .fill(BlockWorkspaceTheme.divider(colorScheme))
                .frame(height: 0.5)
        case .vertical:
            Rectangle()
                .fill(BlockWorkspaceTheme.divider(colorScheme))
                .frame(width: 0.5)
        }
    }
}

/// Renders either an Emoji (`"🚀"`, `"📚"`) or an SF Symbol (`"doc.richtext"`, `"sparkles"`) cleanly inside a tonal badge.
public struct BlockWorkspaceIconBadge: View {
    public let icon: String
    public let tintHex: String?
    public let size: CGFloat
    public let glyphSize: CGFloat
    public let cornerRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    public init(
        icon: String,
        tintHex: String? = nil,
        size: CGFloat = 24,
        glyphSize: CGFloat = 13,
        cornerRadius: CGFloat = 6
    ) {
        self.icon = icon
        self.tintHex = tintHex
        self.size = size
        self.glyphSize = glyphSize
        self.cornerRadius = cornerRadius
    }

    public static func isEmojiIcon(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4 else { return false }
        return trimmed.unicodeScalars.contains { scalar in
            scalar.properties.isEmojiPresentation || scalar.value > 0x2000
        }
    }

    private var resolvedSymbol: String {
        let trimmed = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: String
        if trimmed.isEmpty {
            candidate = "doc.richtext"
        } else if trimmed.hasPrefix("icon:") {
            let parts = trimmed.split(separator: ":").map(String.init)
            if parts.count >= 2 {
                switch parts[1].lowercased() {
                case "sun", "cloudsun": candidate = "sun.max.fill"
                case "calendardays", "calendar": candidate = "calendar"
                case "target": candidate = "target"
                case "bookopen", "book": candidate = "book.pages"
                case "clipboardlist", "database": candidate = "tablecells"
                case "leaf", "sprout": candidate = "leaf.fill"
                case "microscope": candidate = "sparkles.rectangle.stack"
                case "graduationcap": candidate = "graduationcap.fill"
                case "compass": candidate = "safari"
                case "scale": candidate = "scalemass.fill"
                case "sparkles", "lightbulb": candidate = "lightbulb.fill"
                default: candidate = "doc.richtext"
                }
            } else {
                candidate = "doc.richtext"
            }
        } else {
            candidate = trimmed
        }
        #if canImport(AppKit)
        if !Self.isValidSystemSymbol(candidate) {
            return "doc.richtext"
        }
        #endif
        return candidate
    }

    #if canImport(AppKit)
    @MainActor
    private static var symbolValidityCache: [String: Bool] = [:]

    @MainActor
    private static func isValidSystemSymbol(_ name: String) -> Bool {
        if let cached = symbolValidityCache[name] {
            return cached
        }
        let valid = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        symbolValidityCache[name] = valid
        return valid
    }
    #endif

    public var body: some View {
        let accent = tintHex.map { Color(wsHex: $0) } ?? WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(tintHex != nil ? accent.opacity(colorScheme == .dark ? 0.22 : 0.13) : BlockWorkspaceTheme.secondaryChip(colorScheme))

            if Self.isEmojiIcon(icon) {
                Text(icon.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: glyphSize + 1))
            } else {
                Image(systemName: resolvedSymbol)
                    .font(.system(size: glyphSize, weight: .semibold))
                    .foregroundStyle(tintHex != nil ? accent : BlockWorkspaceTheme.secondaryText)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Crisp cover banner strip used in Home cards, Template Gallery previews, and fallback Page headers.
public struct BlockWorkspaceCoverBanner: View {
    public let coverStyle: String?
    public let height: CGFloat
    public let cornerRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    public init(coverStyle: String?, height: CGFloat = 68, cornerRadius: CGFloat = 0) {
        self.coverStyle = coverStyle
        self.height = height
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let preset = BlockWorkspaceCoverPreset.resolve(coverStyle) ?? .paper
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(preset.gradient(for: colorScheme))

            Circle()
                .fill(Color.white.opacity(colorScheme == .dark ? 0.05 : 0.30))
                .frame(width: height * 2.2, height: height * 2.2)
                .offset(x: height * 0.6, y: height * 0.9)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
