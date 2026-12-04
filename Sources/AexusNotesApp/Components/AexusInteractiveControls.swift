import SwiftUI
import AppKit
import AexusCore

// MARK: - Commercial Tactile Capsule Button

/// High-craft macOS Sequoia capsule / rounded button with hover lift, `0.97` spring press feedback,
/// luminance-aware foreground contrast, pointing-hand cursor, and optional shortcut badge.
public struct AexusCapsuleButton: View {
    public enum Variant: Equatable {
        case primary(accent: Color, accentHex: String)
        case secondary
        case tinted(accent: Color)
        case ghost
    }

    public let title: String
    public let systemImage: String?
    public let shortcutHint: String?
    public let variant: Variant
    public let isCompact: Bool
    public let isDisabled: Bool
    public let tooltip: String?
    public let action: () -> Void

    @State private var isHovered: Bool = false

    public init(
        _ title: String,
        systemImage: String? = nil,
        shortcutHint: String? = nil,
        variant: Variant = .secondary,
        isCompact: Bool = false,
        isDisabled: Bool = false,
        tooltip: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.shortcutHint = shortcutHint
        self.variant = variant
        self.isCompact = isCompact
        self.isDisabled = isDisabled
        self.tooltip = tooltip
        self.action = action
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary(_, let hex):
            return AppleNotesTheme.contrastingForeground(forAccentHex: hex)
        case .secondary:
            return AexusTokens.primaryInk
        case .tinted(let accent):
            return Self.legibleTintedForeground(for: accent)
        case .ghost:
            return isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk
        }
    }

    private static func legibleTintedForeground(for accent: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let resolved = NSColor(accent).usingColorSpace(.sRGB) ?? NSColor.controlAccentColor
            let r = resolved.redComponent
            let g = resolved.greenComponent
            let b = resolved.blueComponent
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if appearance.bestMatch(from: [.darkAqua, .aqua]) != .darkAqua && lum > 0.45 {
                return NSColor(
                    srgbRed: max(0.0, r * 0.58),
                    green: max(0.0, g * 0.54),
                    blue: max(0.0, b * 0.45),
                    alpha: 1.0
                )
            }
            return resolved
        })
    }

    @ViewBuilder
    private var backgroundFill: some View {
        let radius: CGFloat = isCompact ? AexusTokens.Radius.sm : (AexusTokens.Radius.sm + 1)
        switch variant {
        case .primary(let accent, _):
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(accent)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color.white.opacity(isHovered && !isDisabled ? 0.12 : 0.0))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.65)
                )
                .shadow(color: accent.opacity(isDisabled ? 0.0 : (isHovered ? 0.30 : 0.18)), radius: isHovered ? 8 : 4, x: 0, y: 2)

        case .secondary:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(isHovered && !isDisabled ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(isHovered && !isDisabled ? AexusTokens.glassBorder : AexusTokens.hairline, lineWidth: 0.8)
                )

        case .tinted(let accent):
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(accent.opacity(isHovered && !isDisabled ? 0.20 : 0.13))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(accent.opacity(isHovered && !isDisabled ? 0.44 : 0.28), lineWidth: 0.8)
                )

        case .ghost:
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(isHovered && !isDisabled ? AexusTokens.hoverFill : Color.clear)
        }
    }

    public var body: some View {
        let radius: CGFloat = isCompact ? AexusTokens.Radius.sm : (AexusTokens.Radius.sm + 1)

        Button {
            guard !isDisabled else { return }
            action()
        } label: {
            HStack(spacing: isCompact ? 5 : 6.5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
                }

                Text(title)
                    .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                    .lineLimit(1)

                if let shortcutHint, !shortcutHint.isEmpty {
                    Text(shortcutHint)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .opacity(0.72)
                        .padding(.leading, 1)
                }
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, isCompact ? 10 : 13)
            .padding(.vertical, isCompact ? 5 : 7)
            .background(backgroundFill)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: isDisabled ? 1.0 : 0.97, cornerRadius: radius))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .aexusPointingHand(!isDisabled)
        .onHover { hovering in
            isHovered = hovering
        }
        .animation(AexusMotion.microHover, value: isHovered)
        .help(tooltip ?? title)
    }
}

// MARK: - Tactile Icon / Glyph Toolbar Button

/// Replaces raw `.borderless` toolbar buttons with crisp hover tint, active state fill, `0.96` press spring, and pointing-hand cursor.
public struct AexusIconToolbarButton: View {
    public let systemImage: String?
    public let textLabel: String?
    public let tooltip: String
    public let isActive: Bool
    public let isDisabled: Bool
    public let accentColor: Color
    public let size: CGSize
    public let action: () -> Void

    @State private var isHovered: Bool = false

    public init(
        systemImage: String,
        tooltip: String,
        isActive: Bool = false,
        isDisabled: Bool = false,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        size: CGSize = CGSize(width: 28, height: 26),
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.textLabel = nil
        self.tooltip = tooltip
        self.isActive = isActive
        self.isDisabled = isDisabled
        self.accentColor = accentColor
        self.size = size
        self.action = action
    }

    public init(
        textLabel: String,
        tooltip: String,
        isActive: Bool = false,
        isDisabled: Bool = false,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        size: CGSize = CGSize(width: 30, height: 26),
        action: @escaping () -> Void
    ) {
        self.systemImage = nil
        self.textLabel = textLabel
        self.tooltip = tooltip
        self.isActive = isActive
        self.isDisabled = isDisabled
        self.accentColor = accentColor
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button {
            guard !isDisabled else { return }
            action()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: AexusTokens.Radius.xs + 1, style: .continuous)
                    .fill(
                        isActive
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered && !isDisabled ? AexusTokens.hoverFill : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.xs + 1, style: .continuous)
                            .strokeBorder(
                                isActive ? AexusTokens.selectedBorder(accent: accentColor) : Color.clear,
                                lineWidth: 0.75
                            )
                    )

                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(
                            isActive
                                ? accentColor
                                : (isHovered && !isDisabled ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                        )
                } else if let textLabel {
                    Text(textLabel)
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(
                            isActive
                                ? accentColor
                                : (isHovered && !isDisabled ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                        )
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs + 1, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: isDisabled ? 1.0 : 0.96, cornerRadius: AexusTokens.Radius.xs + 1))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.38 : 1.0)
        .aexusPointingHand(!isDisabled)
        .onHover { isHovered = $0 }
        .animation(AexusMotion.microHover, value: isHovered)
        .animation(AexusMotion.snappySpring, value: isActive)
        .help(tooltip)
    }
}

// MARK: - Smooth Matched-Geometry Segmented Capsule Control

public struct AexusSegmentOption<Value: Hashable>: Identifiable {
    public var id: Value { value }
    public let value: Value
    public let title: String
    public let systemImage: String?
    public let badgeCount: Int?

    public init(
        value: Value,
        title: String,
        systemImage: String? = nil,
        badgeCount: Int? = nil
    ) {
        self.value = value
        self.title = title
        self.systemImage = systemImage
        self.badgeCount = badgeCount
    }
}

/// Commercial segmented control with `matchedGeometryEffect` spring indicator, hover glow, and optional count pill.
public struct AexusSegmentedControl<Value: Hashable>: View {
    @Binding public var selection: Value
    public let options: [AexusSegmentOption<Value>]
    public let accentColor: Color
    public var isCompact: Bool
    public var fillsWidth: Bool

    @Namespace private var segmentNamespace
    @State private var hoveredValue: Value?

    public init(
        selection: Binding<Value>,
        options: [AexusSegmentOption<Value>],
        accentColor: Color = AppleNotesTheme.goldenYellow,
        isCompact: Bool = false,
        fillsWidth: Bool = false
    ) {
        self._selection = selection
        self.options = options
        self.accentColor = accentColor
        self.isCompact = isCompact
        self.fillsWidth = fillsWidth
    }

    public var body: some View {
        let outerRadius: CGFloat = isCompact ? AexusTokens.Radius.sm : (AexusTokens.Radius.sm + 2)
        let innerRadius: CGFloat = max(5, outerRadius - 2.5)

        HStack(spacing: 3) {
            ForEach(options) { option in
                let isSelected = (selection == option.value)
                let isHovered = (hoveredValue == option.value)

                Button {
                    guard selection != option.value else { return }
                    withAnimation(AexusMotion.snappySpring) {
                        selection = option.value
                    }
                } label: {
                    HStack(spacing: isCompact ? 4.5 : 6) {
                        if let icon = option.systemImage {
                            Image(systemName: icon)
                                .font(.system(size: isCompact ? 11 : 12.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? accentColor : (isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk))
                        }

                        Text(option.title)
                            .font(.system(size: isCompact ? 11.5 : 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? AexusTokens.primaryInk : (isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk))
                            .lineLimit(1)

                        if let count = option.badgeCount {
                            Text("\(count)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? accentColor : AexusTokens.tertiaryInk)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                                )
                        }
                    }
                    .padding(.horizontal, isCompact ? 9 : 12)
                    .padding(.vertical, isCompact ? 4.5 : 6)
                    .frame(maxWidth: fillsWidth ? .infinity : nil)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                                .fill(AexusTokens.elevatedCard)
                                .overlay(
                                    RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                                        .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.75)
                                )
                                .shadow(color: Color.black.opacity(0.08), radius: 3, x: 0, y: 1)
                                .matchedGeometryEffect(id: "AexusSegmentActivePill", in: segmentNamespace)
                        } else if isHovered {
                            RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                                .fill(AexusTokens.hoverFill)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .onHover { hovering in
                    if hovering {
                        hoveredValue = option.value
                    } else if hoveredValue == option.value {
                        hoveredValue = nil
                    }
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .fill(AexusTokens.subtleControlFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .strokeBorder(AexusTokens.hairline, lineWidth: 0.75)
        )
        .animation(AexusMotion.microHover, value: hoveredValue)
    }
}

// MARK: - Interactive Color Swatch Button

/// Tactile color dot with hover spring scale, halo ring when selected, and crisp contrast checkmark.
public struct AexusSwatchDotButton: View {
    public let name: String
    public let hex: String
    public let isSelected: Bool
    public var dotSize: CGFloat
    public let action: () -> Void

    @State private var isHovered: Bool = false

    public init(
        name: String,
        hex: String,
        isSelected: Bool,
        dotSize: CGFloat = 22,
        action: @escaping () -> Void
    ) {
        self.name = name
        self.hex = hex
        self.isSelected = isSelected
        self.dotSize = dotSize
        self.action = action
    }

    public var body: some View {
        let swatchColor = Color(hex: hex)

        Button {
            withAnimation(AexusMotion.snappySpring) {
                action()
            }
        } label: {
            ZStack {
                if isSelected {
                    Circle()
                        .strokeBorder(swatchColor.opacity(0.55), lineWidth: 2)
                        .frame(width: dotSize + 7, height: dotSize + 7)
                } else if isHovered {
                    Circle()
                        .strokeBorder(AexusTokens.glassBorder, lineWidth: 1.2)
                        .frame(width: dotSize + 6, height: dotSize + 6)
                }

                Circle()
                    .fill(swatchColor)
                    .frame(width: dotSize, height: dotSize)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.65)
                    )
                    .shadow(color: swatchColor.opacity(isHovered || isSelected ? 0.35 : 0.14), radius: 4, x: 0, y: 1.5)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: dotSize * 0.42, weight: .bold))
                        .foregroundStyle(AppleNotesTheme.contrastingForeground(forAccentHex: hex))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: dotSize + 8, height: dotSize + 8)
            .contentShape(Circle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: (dotSize + 8) * 0.5))
        .aexusPointingHand()
        .onHover { isHovered = $0 }
        .animation(AexusMotion.microHover, value: isHovered)
        .help(name)
    }
}

// MARK: - Animated SF Symbol Picker Grid

/// Reusable tactile SF Symbol grid selector used in Template Picker and Smart Folder Editor.
public struct AexusSymbolGridPicker: View {
    public let symbols: [String]
    @Binding public var selection: String
    public let accentColor: Color
    public let accentHex: String
    public var columnsCount: Int
    public var cellSize: CGFloat
    public var onPicked: (() -> Void)?

    @State private var hoveredSymbol: String?

    public init(
        symbols: [String],
        selection: Binding<String>,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        accentHex: String = AppleNotesTheme.defaultAccentHex,
        columnsCount: Int = 6,
        cellSize: CGFloat = 36,
        onPicked: (() -> Void)? = nil
    ) {
        self.symbols = symbols
        self._selection = selection
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.columnsCount = columnsCount
        self.cellSize = cellSize
        self.onPicked = onPicked
    }

    public var body: some View {
        let cols = Array(repeating: GridItem(.fixed(cellSize), spacing: 7), count: columnsCount)

        LazyVGrid(columns: cols, alignment: .leading, spacing: 7) {
            ForEach(symbols, id: \.self) { symbol in
                let isSelected = (selection == symbol)
                let isHovered = (hoveredSymbol == symbol)

                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        selection = symbol
                    }
                    onPicked?()
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: cellSize * 0.43, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(
                            isSelected
                                ? AppleNotesTheme.contrastingForeground(forAccentHex: accentHex)
                                : (isHovered ? AexusTokens.primaryInk : accentColor)
                        )
                        .frame(width: cellSize, height: cellSize)
                        .background(
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                                .fill(
                                    isSelected
                                        ? accentColor
                                        : (isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                                .strokeBorder(
                                    isSelected
                                        ? accentColor
                                        : (isHovered ? AexusTokens.glassBorder : AexusTokens.hairline),
                                    lineWidth: 0.75
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.93, cornerRadius: AexusTokens.Radius.sm))
                .aexusPointingHand()
                .onHover { hovering in
                    if hovering {
                        hoveredSymbol = symbol
                    } else if hoveredSymbol == symbol {
                        hoveredSymbol = nil
                    }
                }
                .help(symbol)
            }
        }
        .animation(AexusMotion.microHover, value: hoveredSymbol)
    }
}

// MARK: - Grouped Preference Row

/// Clean macOS System Settings-style preference row with squircle icon, title/subtitle stack, and trailing control.
public struct AexusSettingRow<Control: View>: View {
    public let title: String
    public let subtitle: String?
    public let systemImage: String?
    public let iconColor: Color
    @ViewBuilder public let control: () -> Control

    public init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        iconColor: Color = AppleNotesTheme.goldenYellow,
        @ViewBuilder control: @escaping () -> Control
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.iconColor = iconColor
        self.control = control
    }

    public var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(iconColor.opacity(0.15))
                        .frame(width: 28, height: 28)
                    Image(systemName: systemImage)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(AexusTokens.primaryInk)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 14)

            control()
        }
        .padding(.vertical, 3)
    }
}
