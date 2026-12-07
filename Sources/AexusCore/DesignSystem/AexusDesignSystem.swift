import SwiftUI
import AppKit
import os.lock

// MARK: - Aexus Unified Commercial Design Tokens (macOS Sequoia Light Paper & Dark Aqua)

public enum AexusTokens {
    public static let defaultAccentHex = "#E5A900"

    // MARK: Radii (Continuous Squircle Hierarchy)
    public enum Radius {
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 10
        public static let lg: CGFloat = 14
        public static let xl: CGFloat = 18
        public static let xxl: CGFloat = 22
    }

    // MARK: Spacing Scale
    public enum Space {
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 10
        public static let md: CGFloat = 14
        public static let lg: CGFloat = 20
        public static let xl: CGFloat = 28
    }

    // MARK: Adaptive Tonal Surfaces
    public static let canvasPaper = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.114, green: 0.114, blue: 0.120, alpha: 1.0) // #1D1D1F
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
    })

    public static let warmCanvasBackdrop = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.098, green: 0.098, blue: 0.106, alpha: 1.0) // #19191B
            : NSColor(srgbRed: 0.980, green: 0.976, blue: 0.965, alpha: 1.0) // #FAF9F6
    })

    public static let sidebarSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.133, alpha: 1.0) // #202022
            : NSColor(srgbRed: 0.976, green: 0.973, blue: 0.961, alpha: 1.0) // #F9F8F5
    })

    public static let railSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1.0) // #18181A
            : NSColor(srgbRed: 0.949, green: 0.945, blue: 0.929, alpha: 1.0) // #F2F1ED
    })

    public static let elevatedCard = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.165, green: 0.165, blue: 0.176, alpha: 1.0) // #2A2A2D
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
    })

    public static let subtleControlFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.180, green: 0.180, blue: 0.192, alpha: 1.0) // #2E2E31
            : NSColor(srgbRed: 0.945, green: 0.945, blue: 0.957, alpha: 1.0) // #F1F1F4
    })

    public static let hoverFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.075)
            : NSColor(white: 0.0, alpha: 0.048)
    })

    public static let pressedFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.12)
            : NSColor(white: 0.0, alpha: 0.085)
    })

    public static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.10)
            : NSColor(white: 0.0, alpha: 0.085)
    })

    public static let glassBorder = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.14)
            : NSColor(white: 0.0, alpha: 0.09)
    })

    public static let primaryInk = Color(nsColor: .labelColor)
    public static let secondaryInk = Color(nsColor: .secondaryLabelColor)
    public static let tertiaryInk = Color(nsColor: .tertiaryLabelColor)

    public static func selectedFill(accent: Color) -> Color {
        accent.opacity(0.15)
    }

    public static func selectedBorder(accent: Color) -> Color {
        accent.opacity(0.36)
    }
}

// MARK: - Aexus Unified 120fps Spring & Micro-Interaction Motion System

public enum AexusMotion {
    /// Crisp 120ms hover tint / border fade.
    public static let microHover: Animation = .easeOut(duration: 0.12)

    /// Tactile button press & release spring.
    public static let pressSpring: Animation = .spring(response: 0.18, dampingFraction: 0.78)

    /// Segmented pill indicator, active rail slider, and chip selection spring.
    public static let snappySpring: Animation = .spring(response: 0.24, dampingFraction: 0.82)

    /// Drawer, inspector, floating search overlay, and split-pane transition spring.
    public static let panelSpring: Animation = .spring(response: 0.30, dampingFraction: 0.86)

    /// Gentle showcase & onboarding card choreography.
    public static let showcaseSpring: Animation = .spring(response: 0.38, dampingFraction: 0.84)
}

// MARK: - Tactile Press & Hover Button Style

public struct AexusTactileButtonStyle: ButtonStyle {
    public var pressedScale: CGFloat
    public var cornerRadius: CGFloat
    public var showHoverBackground: Bool

    public init(
        pressedScale: CGFloat = 0.97,
        cornerRadius: CGFloat = AexusTokens.Radius.sm,
        showHoverBackground: Bool = false
    ) {
        self.pressedScale = pressedScale
        self.cornerRadius = cornerRadius
        self.showHoverBackground = showHoverBackground
    }

    public func makeBody(configuration: Configuration) -> some View {
        AexusTactileButtonBody(
            configuration: configuration,
            pressedScale: pressedScale,
            cornerRadius: cornerRadius,
            showHoverBackground: showHoverBackground
        )
    }

    private struct AexusTactileButtonBody: View {
        let configuration: Configuration
        let pressedScale: CGFloat
        let cornerRadius: CGFloat
        let showHoverBackground: Bool
        @State private var isHovered: Bool = false

        var body: some View {
            configuration.label
                .background(
                    Group {
                        if showHoverBackground {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(
                                    configuration.isPressed
                                        ? AexusTokens.pressedFill
                                        : (isHovered ? AexusTokens.hoverFill : Color.clear)
                                )
                        }
                    }
                )
                .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
                .animation(AexusMotion.pressSpring, value: configuration.isPressed)
                .animation(AexusMotion.microHover, value: isHovered)
                .onHover { hovering in
                    isHovered = hovering
                }
        }
    }
}

// MARK: - Leak-Free macOS Pointing Hand & Interactive Hover Modifiers

private struct AexusPointingHandModifier: ViewModifier {
    let isEnabled: Bool
    @State private var pushedCursor: Bool = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                guard isEnabled else {
                    if pushedCursor {
                        NSCursor.pop()
                        pushedCursor = false
                    }
                    return
                }
                if hovering && !pushedCursor {
                    NSCursor.pointingHand.push()
                    pushedCursor = true
                } else if !hovering && pushedCursor {
                    NSCursor.pop()
                    pushedCursor = false
                }
            }
            .onDisappear {
                if pushedCursor {
                    NSCursor.pop()
                    pushedCursor = false
                }
            }
    }
}

private struct AexusInteractiveHoverModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isSelected: Bool
    let accentColor: Color
    let hoverScale: CGFloat
    let enableCursor: Bool

    @State private var isHovered: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered ? AexusTokens.hoverFill : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? AexusTokens.selectedBorder(accent: accentColor)
                            : (isHovered ? AexusTokens.hairline : Color.clear),
                        lineWidth: 0.75
                    )
            )
            .scaleEffect(isHovered && hoverScale != 1.0 ? hoverScale : 1.0)
            .animation(AexusMotion.microHover, value: isHovered)
            .animation(AexusMotion.snappySpring, value: isSelected)
            .onHover { hovering in
                isHovered = hovering
            }
            .modifier(AexusPointingHandModifier(isEnabled: enableCursor))
    }
}

public extension View {
    /// Applies a leak-free native `NSCursor.pointingHand` on hover.
    func aexusPointingHand(_ isEnabled: Bool = true) -> some View {
        modifier(AexusPointingHandModifier(isEnabled: isEnabled))
    }

    /// Applies unified Sequoia hover tint, crisp hairline border, optional micro-scale, and pointing-hand cursor.
    func aexusInteractiveHover(
        cornerRadius: CGFloat = AexusTokens.Radius.sm,
        isSelected: Bool = false,
        accentColor: Color = .accentColor,
        hoverScale: CGFloat = 1.0,
        enableCursor: Bool = true
    ) -> some View {
        modifier(
            AexusInteractiveHoverModifier(
                cornerRadius: cornerRadius,
                isSelected: isSelected,
                accentColor: accentColor,
                hoverScale: hoverScale,
                enableCursor: enableCursor
            )
        )
    }
}

// MARK: - Reusable Commercial Glass & Keyboard Shortcut Primitives

/// Floating frosted-glass dock / capsule container (Apple Freeform & Craft aesthetic).
public struct AexusFloatingGlassBar<Content: View>: View {
    public let cornerRadius: CGFloat
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat
    @ViewBuilder public let content: () -> Content

    public init(
        cornerRadius: CGFloat = AexusTokens.Radius.lg,
        horizontalPadding: CGFloat = 10,
        verticalPadding: CGFloat = 6,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.content = content
    }

    public var body: some View {
        content()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
    }
}

/// Crisp keyboard shortcut keycap badge (`⌘K`, `⌘O`, `⇧⌘F`).
public struct AexusKbdBadge: View {
    public let keys: String
    public var fontSize: CGFloat

    public init(_ keys: String, fontSize: CGFloat = 10.5) {
        self.keys = keys
        self.fontSize = fontSize
    }

    public var body: some View {
        Text(keys)
            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
            .foregroundStyle(AexusTokens.secondaryInk)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(AexusTokens.subtleControlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(AexusTokens.hairline, lineWidth: 0.7)
            )
    }
}

// MARK: - Sidebar Deletion Auto-Advance Helper

/// Pure selection helper for rapid consecutive deletion (`⌘⌫`) in sidebar trees and note lists.
public enum SidebarDeletionSelection {
    /// Returns the next surviving item ID after deleting `removedIds` from `orderedIds`.
    /// Prefers the first surviving item strictly after `anchorId` (same visual slot);
    /// if deleting the trailing item(s), falls back to the closest surviving item before `anchorId`.
    public static func nextItemAfterDeleting<ID: Hashable>(
        orderedIds: [ID],
        deleting removedIds: Set<ID>,
        anchorId: ID?
    ) -> ID? {
        guard !orderedIds.isEmpty else { return nil }
        let anchorIndex: Int
        if let anchorId, let idx = orderedIds.firstIndex(of: anchorId) {
            anchorIndex = idx
        } else if let firstRemoved = orderedIds.firstIndex(where: { removedIds.contains($0) }) {
            anchorIndex = firstRemoved
        } else {
            return nil
        }

        if anchorIndex + 1 < orderedIds.count {
            for idx in (anchorIndex + 1)..<orderedIds.count {
                let candidate = orderedIds[idx]
                if !removedIds.contains(candidate) {
                    return candidate
                }
            }
        }
        if anchorIndex > 0 {
            for idx in stride(from: anchorIndex - 1, through: 0, by: -1) {
                let candidate = orderedIds[idx]
                if !removedIds.contains(candidate) {
                    return candidate
                }
            }
        }
        return nil
    }
}

// MARK: - Sidebar Tree Disclosure State Machine

/// Pure state machine for sidebar tree expand/collapse disclosure and external reveal semantics.
public enum SidebarTreeDisclosureEngine {
    /// Toggles `id` in `expanded` without affecting any reveal suppression state (used by explicit chevron clicks).
    public static func toggleExplicitly<ItemID: Hashable>(
        _ id: ItemID,
        expanded: inout Set<ItemID>
    ) {
        if expanded.contains(id) {
            expanded.remove(id)
        } else {
            expanded.insert(id)
        }
    }

    /// Applies a whole-row click/selection on `itemId`.
    /// When `toggleChildren && hasChildren`, toggles `itemId` in `expanded` and arms a one-shot
    /// self-expand suppression if the click will trigger an `openReference` change (`reveal`).
    public static func applyRowSelection<ItemID: Hashable>(
        itemId: ItemID,
        hasChildren: Bool,
        willChangeOpenSelection: Bool,
        toggleChildren: Bool = true,
        expanded: inout Set<ItemID>,
        suppressedSelfExpand: inout ItemID?
    ) {
        if toggleChildren && hasChildren {
            toggleExplicitly(itemId, expanded: &expanded)
            suppressedSelfExpand = willChangeOpenSelection ? itemId : nil
        } else {
            suppressedSelfExpand = nil
        }
    }

    /// Reveals `itemId` in the sidebar tree by always expanding every ancestor in `ancestorIds`.
    /// Auto-expands `itemId` itself when `hasChildren` unless suppressed by a preceding sidebar row click.
    /// Always consumes/clears `suppressedSelfExpand` as a one-shot guard.
    public static func applyReveal<ItemID: Hashable>(
        itemId: ItemID,
        hasChildren: Bool,
        ancestorIds: [ItemID],
        expanded: inout Set<ItemID>,
        suppressedSelfExpand: inout ItemID?
    ) {
        for ancestorId in ancestorIds {
            expanded.insert(ancestorId)
        }
        let shouldExpandSelf = (suppressedSelfExpand != itemId)
        suppressedSelfExpand = nil
        if shouldExpandSelf && hasChildren {
            expanded.insert(itemId)
        }
    }
}

// MARK: - Lock-Protected SF Symbol Validation Cache

/// O(1) process-wide cache for validating SF Symbol names so SwiftUI list/sidebar rows
/// never hit AppKit bundle lookups (`NSImage(systemSymbolName:)`) on every render pass.
public enum AexusSymbolCache {
    private static var lock = os_unfair_lock()
    private static var cache: [String: Bool] = [:]

    public static func isValid(_ symbolName: String) -> Bool {
        guard !symbolName.isEmpty else { return false }
        os_unfair_lock_lock(&lock)
        if let cached = cache[symbolName] {
            os_unfair_lock_unlock(&lock)
            return cached
        }
        os_unfair_lock_unlock(&lock)

        let valid = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil
        os_unfair_lock_lock(&lock)
        if cache.count >= 512 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[symbolName] = valid
        os_unfair_lock_unlock(&lock)
        return valid
    }
}
