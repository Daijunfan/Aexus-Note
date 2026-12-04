import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

// MARK: - Stage Section Header Row

internal struct StageSectionHeaderRow: View {
    let title: String
    let count: Int
    let color: Color
    let isCollapsed: Bool
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: onToggle) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.system(size: WorkspaceDesignTokens.sectionChevron, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))

                Circle()
                    .fill(color)
                    .frame(width: 7.5, height: 7.5)

                Text(title)
                    .font(WorkspaceDesignTokens.sectionHeaderFont())
                    .foregroundStyle(.primary.opacity(0.86))

                Text("\(count)")
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 1.5)
                    .background(color.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())

                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isHovering ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme),
                in: RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 3)
    }
}

// MARK: - Quick Add Reusable Pill Wrappers (Custom SwiftUI Popover — Zero AppKit NSMenu)

internal struct QuickAddMenuPill<TriggerLabel: View, MenuContent: View>: View {
    let tint: Color
    let isHighlighted: Bool
    let helpText: String
    var minMenuWidth: CGFloat = 180
    var maxMenuWidth: CGFloat = 280
    var maxMenuHeight: CGFloat = 320
    @ViewBuilder let label: (_ isOpen: Bool) -> TriggerLabel
    @ViewBuilder let content: (_ dismiss: @escaping () -> Void) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false

    var body: some View {
        let _ = l10n.language
        WorkspacePopoverDropdown(
            arrowEdge: .bottom,
            minMenuWidth: minMenuWidth,
            maxMenuWidth: maxMenuWidth,
            maxMenuHeight: maxMenuHeight,
            resignFirstResponderOnOpen: false
        ) { isOpen in
            label(isOpen)
                .foregroundStyle(isHighlighted ? tint : .secondary)
                .padding(.horizontal, 8.5)
                .frame(height: WorkspaceDesignTokens.pillHeight)
                .background(backgroundFill(isOpen: isOpen), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isHighlighted
                                ? tint.opacity(colorScheme == .dark ? 0.28 : 0.16)
                                : (isOpen ? tint.opacity(0.45) : Color.clear),
                            lineWidth: 0.75
                        )
                )
                .contentShape(Capsule())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHovering = hovering
                    }
                }
        } content: { dismiss in
            content(dismiss)
        }
        .help(helpText)
    }

    private func backgroundFill(isOpen: Bool) -> Color {
        let active = isHovering || isOpen
        if isHighlighted {
            return tint.opacity(
                colorScheme == .dark
                    ? (active ? 0.26 : 0.18)
                    : (active ? 0.20 : 0.12)
            )
        }
        return active
            ? WorkspaceDesignTokens.hoverFill(colorScheme)
            : WorkspaceDesignTokens.chipFill(colorScheme)
    }
}

internal struct QuickAddIconPillButton: View {
    let icon: String
    let tint: Color
    let isActive: Bool
    let helpText: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .medium))
                .foregroundStyle(isActive ? tint : .secondary)
                .frame(width: 26, height: WorkspaceDesignTokens.pillHeight)
                .background(
                    isActive
                        ? tint.opacity(colorScheme == .dark ? (isHovering ? 0.26 : 0.18) : (isHovering ? 0.22 : 0.14))
                        : (isHovering ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.chipFill(colorScheme)),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isActive ? tint.opacity(colorScheme == .dark ? 0.28 : 0.16) : Color.clear,
                            lineWidth: 0.75
                        )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .help(helpText)
    }
}
