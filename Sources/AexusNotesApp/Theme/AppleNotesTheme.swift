import SwiftUI
import AppKit

/// Authentic macOS Apple Notes (Sequoia) light & dark surface palette, accent colors, and typography.
public enum AppleNotesTheme {
    public static let defaultAccentHex = "#E5A900"
    public static let goldenYellow = Color(hex: defaultAccentHex)

    /// Curated macOS Apple Notes folder & accent color swatches.
    public static let folderColorSwatches: [(name: String, hex: String)] = [
        ("Apple Gold", "#E5A900"),
        ("Amber", "#FF9500"),
        ("Coral Red", "#FF3B30"),
        ("Rose Pink", "#FF2D55"),
        ("Royal Purple", "#AF52DE"),
        ("Ocean Blue", "#007AFF"),
        ("Teal Mint", "#00C7BE"),
        ("Forest Green", "#34C759"),
        ("Warm Graphite", "#8E8E93")
    ]

    /// Curated SF Symbols for customizing folders in the sidebar.
    public static let folderIconOptions: [String] = [
        "folder",
        "folder.fill",
        "briefcase.fill",
        "person.fill",
        "lightbulb.fill",
        "star.fill",
        "bookmark.fill",
        "book.closed.fill",
        "graduationcap.fill",
        "hammer.fill",
        "wrench.and.screwdriver.fill",
        "terminal.fill",
        "cpu.fill",
        "paintbrush.fill",
        "camera.fill",
        "music.note",
        "airplane",
        "house.fill",
        "cart.fill",
        "heart.fill",
        "dollarsign.circle.fill",
        "calendar",
        "checklist",
        "doc.text.fill"
    ]

    // MARK: - Dynamic Light / Dark Surfaces

    /// Main note editor paper canvas surface.
    public static let editorBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.122, alpha: 1.0) // #1E1E1F
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
    })

    /// Middle notes list column surface.
    public static let notesListBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(srgbRed: 0.137, green: 0.137, blue: 0.145, alpha: 1.0) // #232325
            : NSColor(srgbRed: 0.992, green: 0.992, blue: 0.984, alpha: 1.0) // #FDFDFB
    })

    /// Sidebar backing surface (airy Light Paper elevation).
    public static let sidebarBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.133, alpha: 1.0) // #202022
            : NSColor(srgbRed: 0.976, green: 0.973, blue: 0.961, alpha: 1.0) // #F9F8F5
    })

    /// Leading activity rail backing surface.
    public static let activityRailBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1.0) // #18181A
            : NSColor(srgbRed: 0.949, green: 0.945, blue: 0.929, alpha: 1.0) // #F2F1ED
    })

    /// Elevated subtle card / chip / search field surface.
    public static let secondarySurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(srgbRed: 0.173, green: 0.173, blue: 0.180, alpha: 1.0) // #2C2C2E
            : NSColor(srgbRed: 0.949, green: 0.949, blue: 0.961, alpha: 1.0) // #F2F2F5
    })

    /// Subtle hover surface for list rows and toolbar chips.
    public static let hoverSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(white: 1.0, alpha: 0.06)
            : NSColor(white: 0.0, alpha: 0.04)
    })

    /// Subtle 0.5pt hairline divider matching native macOS Notes chrome.
    public static let hairlineDivider = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(white: 1.0, alpha: 0.10)
            : NSColor(white: 0.0, alpha: 0.09)
    })

    /// Subtle vertical guide line for nested hierarchy trees.
    public static let treeGuideLine = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(white: 1.0, alpha: 0.10)
            : NSColor(white: 0.0, alpha: 0.08)
    })

    /// Soft warning/banner surface (e.g. Recently Deleted banner).
    public static let bannerBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(srgbRed: 0.24, green: 0.18, blue: 0.08, alpha: 0.85)
            : NSColor(srgbRed: 1.0, green: 0.96, blue: 0.85, alpha: 0.95)
    })

    /// Primary ink color.
    public static let primaryText = Color(nsColor: .labelColor)

    /// Secondary ink color for timestamps, snippets, and folder badges.
    public static let secondaryText = Color(nsColor: .secondaryLabelColor)

    /// Tertiary ink color for muted counts and separators.
    public static let tertiaryText = Color(nsColor: .tertiaryLabelColor)

    /// Apple Notes-style warm selection fill for selected list rows.
    public static func noteSelectionFill(accent: Color, isFocused: Bool = true) -> Color {
        if isFocused {
            return accent.opacity(0.24)
        }
        return Color.secondary.opacity(0.14)
    }

    /// High-contrast legible foreground ink for text and icons drawn over solid accent fills.
    /// Returns crisp dark ink (`Color.black.opacity(0.88)`) on Golden Yellow (`#E5A900`) and other bright accents.
    public static func contrastingForeground(forAccentHex hex: String) -> Color {
        guard let rgba = Color.parseHexRGBA(hex) else {
            return Color.black.opacity(0.88)
        }
        let luminance = 0.2126 * rgba.red + 0.7152 * rgba.green + 0.0722 * rgba.blue
        return luminance > 0.52 ? Color.black.opacity(0.88) : Color.white
    }

    /// Secondary contrasting ink (e.g. count badges, disclosure chevrons) drawn over solid accent fills.
    public static func contrastingSecondaryForeground(forAccentHex hex: String) -> Color {
        guard let rgba = Color.parseHexRGBA(hex) else {
            return Color.black.opacity(0.68)
        }
        let luminance = 0.2126 * rgba.red + 0.7152 * rgba.green + 0.0722 * rgba.blue
        return luminance > 0.52 ? Color.black.opacity(0.68) : Color.white.opacity(0.86)
    }

    /// WCAG-accessible amber/accent ink for small text links, badges, and highlights on light or dark paper.
    public static func accessibleAccentText(for accentHex: String) -> Color {
        guard let rgba = Color.parseHexRGBA(accentHex) else {
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.isDarkMode
                    ? NSColor(srgbRed: 0.961, green: 0.761, blue: 0.067, alpha: 1.0)
                    : NSColor(srgbRed: 0.561, green: 0.376, blue: 0.0, alpha: 1.0) // #8F6000 (~5.0:1 on #F9F8F5)
            })
        }
        let luminance = 0.2126 * rgba.red + 0.7152 * rgba.green + 0.0722 * rgba.blue
        if luminance > 0.45 {
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.isDarkMode
                    ? NSColor(
                        srgbRed: CGFloat(rgba.red),
                        green: CGFloat(rgba.green),
                        blue: CGFloat(rgba.blue),
                        alpha: 1.0
                    )
                    : NSColor(
                        srgbRed: CGFloat(max(0.0, rgba.red * 0.58)),
                        green: CGFloat(max(0.0, rgba.green * 0.54)),
                        blue: CGFloat(max(0.0, rgba.blue * 0.45)),
                        alpha: 1.0
                    )
            })
        }
        return Color(hex: accentHex)
    }

    /// Subtle accent border around selected cards or drop targets.
    public static func selectionBorder(accent: Color) -> Color {
        accent.opacity(0.55)
    }

    /// Subtle accent tint fill for selected sidebar rows.
    public static func sidebarSelectedFill(accent: Color) -> Color {
        accent.opacity(0.14)
    }

    /// Crisp accent border for selected sidebar rows.
    public static func sidebarSelectedBorder(accent: Color) -> Color {
        accent.opacity(0.32)
    }

    /// Soft accent pill fill for the active item in the activity rail.
    public static func railActivePillFill(accent: Color) -> Color {
        accent.opacity(0.15)
    }

    // MARK: - Typography

    public static let listTitleFont: Font = .system(size: 14.5, weight: .semibold)
    public static let listMetaFont: Font = .system(size: 12.5, weight: .regular)
    public static let listBadgeFont: Font = .system(size: 11.5, weight: .medium)
    public static let sidebarRowFont: Font = .system(size: 13.5, weight: .regular)
    public static let sidebarSectionFont: Font = .system(size: 11.5, weight: .bold)
    public static let detailTimestampFont: Font = .system(size: 12, weight: .medium)
    public static let statusStripFont: Font = .system(size: 11.5, weight: .regular)
    public static let panelHeaderFont: Font = .system(size: 14, weight: .semibold)
    public static let compactBadgeFont: Font = .system(size: 11.5, weight: .semibold)

    // MARK: - Zoom-Responsive Sidebar Typography Helpers

    public static func panelHeaderFont(scale: CGFloat) -> Font {
        .system(size: 14 * scale, weight: .semibold)
    }

    public static func sidebarSectionFont(scale: CGFloat) -> Font {
        .system(size: 11.5 * scale, weight: .bold)
    }

    public static func sidebarRowFont(scale: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: 13.5 * scale, weight: weight)
    }

    public static func sidebarSecondaryFont(scale: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: 12 * scale, weight: weight)
    }

    public static func compactBadgeFont(scale: CGFloat) -> Font {
        .system(size: 11.5 * scale, weight: .semibold)
    }

    // MARK: - Unified Spring Motion & Frosted Glass Chrome Tokens

    public static let microHover: Animation = .easeOut(duration: 0.12)
    public static let snappySpring: Animation = .spring(response: 0.24, dampingFraction: 0.82)
    public static let panelSpring: Animation = .spring(response: 0.30, dampingFraction: 0.86)

    /// Subtle frosted glass border for floating toolbars, search pills, and overlays.
    public static let glassBorder = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.isDarkMode
            ? NSColor(white: 1.0, alpha: 0.14)
            : NSColor(white: 0.0, alpha: 0.09)
    })
}

// MARK: - Hairline Divider View

/// Crisp 0.5pt hairline divider matching native macOS Apple Notes chrome.
public struct HairlineDivider: View {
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
                .fill(AppleNotesTheme.hairlineDivider)
                .frame(height: 0.5)
        case .vertical:
            Rectangle()
                .fill(AppleNotesTheme.hairlineDivider)
                .frame(width: 0.5)
        }
    }
}

// MARK: - Color Hex Helpers

extension Color {
    /// Parses a `#RGB`, `#RRGGBB`, or `#RRGGBBAA` hex string into a SwiftUI `Color`.
    /// Falls back to Apple Notes Golden Yellow (`#E5A900`) if the string is malformed.
    public init(hex: String) {
        let parsed = Color.parseHexRGBA(hex) ?? (0.898, 0.663, 0.0, 1.0)
        self.init(.sRGB, red: parsed.red, green: parsed.green, blue: parsed.blue, opacity: parsed.alpha)
    }

    /// Optional hex color parser returning `nil` for empty or invalid strings.
    public static func fromHex(_ hex: String?) -> Color? {
        guard let hex, let parsed = parseHexRGBA(hex) else { return nil }
        return Color(.sRGB, red: parsed.red, green: parsed.green, blue: parsed.blue, opacity: parsed.alpha)
    }

    internal static func parseHexRGBA(_ raw: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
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
    var isDarkMode: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
