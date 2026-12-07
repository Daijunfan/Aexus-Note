import SwiftUI
import AppKit
import AexusCore

// MARK: - Commercial Glass & Tonal Surface Primitives (M2 Component Kit)

/// Elevated grouped surface card aligned with `AexusTokens` Light Paper (`#FFFFFF` on `#F9F8F5`)
/// and Dark Aqua (`#2A2A2D` on `#1D1D1F`), with continuous squircle geometry and whisper-soft depth.
public struct AexusGlassCard<Content: View>: View {
    public let cornerRadius: CGFloat
    public let padding: EdgeInsets
    public let useMaterial: Bool
    public let isHighlighted: Bool
    public let accentColor: Color
    @ViewBuilder public let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    public init(
        cornerRadius: CGFloat = AexusTokens.Radius.md + 2,
        padding: EdgeInsets = EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16),
        useMaterial: Bool = false,
        isHighlighted: Bool = false,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.useMaterial = useMaterial
        self.isHighlighted = isHighlighted
        self.accentColor = accentColor
        self.content = content
    }

    public init(
        cornerRadius: CGFloat = AexusTokens.Radius.md + 2,
        uniformPadding: CGFloat,
        useMaterial: Bool = false,
        isHighlighted: Bool = false,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            cornerRadius: cornerRadius,
            padding: EdgeInsets(
                top: uniformPadding,
                leading: uniformPadding,
                bottom: uniformPadding,
                trailing: uniformPadding
            ),
            useMaterial: useMaterial,
            isHighlighted: isHighlighted,
            accentColor: accentColor,
            content: content
        )
    }

    public var body: some View {
        content()
            .padding(padding)
            .background {
                if useMaterial {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.regularMaterial)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(AexusTokens.elevatedCard)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isHighlighted
                            ? AexusTokens.selectedBorder(accent: accentColor)
                            : AexusTokens.glassBorder,
                        lineWidth: isHighlighted ? 1.25 : 0.75
                    )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.045),
                radius: isHighlighted ? 12 : 6,
                x: 0,
                y: isHighlighted ? 5 : 2
            )
    }
}

// MARK: - Hero Squircle Icon Emblem

/// Luminous squircle icon badge with soft ambient radial aura for modal headers, lock gates, and empty states.
public struct AexusHeroIconBadge: View {
    public let systemImage: String
    public let accentColor: Color
    public let size: CGFloat
    public let iconSize: CGFloat
    public let showAmbientGlow: Bool

    public init(
        systemImage: String,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        size: CGFloat = 44,
        iconSize: CGFloat = 20,
        showAmbientGlow: Bool = false
    ) {
        self.systemImage = systemImage
        self.accentColor = accentColor
        self.size = size
        self.iconSize = iconSize
        self.showAmbientGlow = showAmbientGlow
    }

    public var body: some View {
        let cornerRadius = round(size * 0.28)

        ZStack {
            if showAmbientGlow {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [accentColor.opacity(0.08), accentColor.opacity(0.0)],
                            center: .center,
                            startRadius: 2,
                            endRadius: size * 0.68
                        )
                    )
                    .frame(width: size * 1.25, height: size * 1.25)
                    .allowsHitTesting(false)
            }

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            accentColor.opacity(0.22),
                            accentColor.opacity(0.10)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.34), lineWidth: 0.85)
                )

            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(accentColor)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Modal Sheet Header & Footer Bars

/// Standardized commercial sheet header with squircle icon badge, crisp title/subtitle hierarchy, and trailing controls.
public struct AexusModalHeaderBar<Trailing: View>: View {
    public let title: String
    public let subtitle: String?
    public let systemImage: String
    public let accentColor: Color
    @ViewBuilder public let trailing: () -> Trailing

    public init(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accentColor = accentColor
        self.trailing = trailing
    }

    public var body: some View {
        HStack(spacing: 13) {
            AexusHeroIconBadge(
                systemImage: systemImage,
                accentColor: accentColor,
                size: 38,
                iconSize: 17,
                showAmbientGlow: false
            )

            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(AexusTokens.primaryInk)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 12)

            trailing()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 15)
        .background(AexusTokens.sidebarSurface)
    }
}

public extension AexusModalHeaderBar where Trailing == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        accentColor: Color = AppleNotesTheme.goldenYellow
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            systemImage: systemImage,
            accentColor: accentColor
        ) {
            EmptyView()
        }
    }
}

/// Standardized frosted footer action strip for modal sheets.
public struct AexusModalFooterBar<Leading: View, Trailing: View>: View {
    @ViewBuilder public let leading: () -> Leading
    @ViewBuilder public let trailing: () -> Trailing

    public init(
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.leading = leading
        self.trailing = trailing
    }

    public var body: some View {
        VStack(spacing: 0) {
            HairlineDivider(axis: .horizontal)

            HStack(spacing: 10) {
                leading()
                Spacer(minLength: 12)
                trailing()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(AexusTokens.sidebarSurface)
        }
    }
}

public extension AexusModalFooterBar where Leading == EmptyView {
    init(@ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(leading: { EmptyView() }, trailing: trailing)
    }
}

// MARK: - Glass Search & Text Field Primitives

/// Tactile macOS Spotlight / Sequoia search pill with focus ring, hover highlight, clear button, and optional shortcut cap.
public struct AexusStyledInputField: View {
    public let placeholder: String
    @Binding public var text: String
    public var isSecure: Bool
    public var leadingIcon: String?
    public var accentColor: Color
    public var hasError: Bool
    public var onSubmit: (() -> Void)?

    @FocusState private var isFocused: Bool
    @State private var isHovered: Bool = false

    public init(
        _ placeholder: String,
        text: Binding<String>,
        isSecure: Bool = false,
        leadingIcon: String? = nil,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        hasError: Bool = false,
        onSubmit: (() -> Void)? = nil
    ) {
        self.placeholder = placeholder
        self._text = text
        self.isSecure = isSecure
        self.leadingIcon = leadingIcon
        self.accentColor = accentColor
        self.hasError = hasError
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let leadingIcon {
                Image(systemName: leadingIcon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isFocused ? accentColor : AexusTokens.secondaryInk)
                    .frame(width: 16)
            }

            Group {
                if isSecure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .foregroundStyle(AexusTokens.primaryInk)
            .focused($isFocused)
            .onSubmit {
                onSubmit?()
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.sm + 1, style: .continuous)
                .fill(isFocused ? AexusTokens.canvasPaper : AexusTokens.subtleControlFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.sm + 1, style: .continuous)
                .strokeBorder(
                    hasError
                        ? Color.red.opacity(0.75)
                        : (isFocused ? accentColor.opacity(0.68) : (isHovered ? AexusTokens.glassBorder : AexusTokens.hairline)),
                    lineWidth: (isFocused || hasError) ? 1.25 : 0.75
                )
        )
        .animation(AexusMotion.microHover, value: isHovered)
        .animation(AexusMotion.snappySpring, value: isFocused)
        .onHover { isHovered = $0 }
    }
}


// MARK: - Sculpted Floating Glass Toolbar & Keycap Sequence

/// Apple Freeform / Craft-inspired floating frosted-glass dock with top specular highlight and dual-layer shadow.
public struct AexusShortcutKeycaps: View {
    public let caps: [String]
    public var fontSize: CGFloat

    public init(_ caps: [String], fontSize: CGFloat = 10.5) {
        self.caps = caps
        self.fontSize = fontSize
    }

    public init(_ compactShortcut: String, fontSize: CGFloat = 10.5) {
        let modifiers: Set<Character> = ["⌘", "⇧", "⌥", "⌃"]
        var parsed: [String] = []
        var remainder = ""
        for ch in compactShortcut {
            if modifiers.contains(ch) {
                if !remainder.isEmpty {
                    parsed.append(remainder)
                    remainder = ""
                }
                parsed.append(String(ch))
            } else if ch != " " {
                remainder.append(ch)
            }
        }
        if !remainder.isEmpty {
            parsed.append(remainder)
        }
        self.caps = parsed.isEmpty ? [compactShortcut] : parsed
        self.fontSize = fontSize
    }

    public var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                Text(cap)
                    .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(AexusTokens.secondaryInk)
                    .frame(minWidth: fontSize + 7)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(AexusTokens.elevatedCard)
                            .shadow(color: Color.black.opacity(0.08), radius: 0.5, x: 0, y: 1)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.75)
                    )
            }
        }
    }
}
