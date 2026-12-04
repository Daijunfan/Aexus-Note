import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Compact View Tab Short Labels

internal extension DatabaseViewType {
    var compactLabel: String {
        switch self {
        case .list: return L10n.t("列表", "List")
        case .board: return L10n.t("看板", "Board")
        case .table: return L10n.t("表格", "Table")
        case .calendar: return L10n.t("日历", "Cal")
        case .gallery: return L10n.t("画廊", "Cards")
        }
    }
}

// MARK: - Reusable Studio Header Controls & Filter Chips

internal struct StudioViewTabButton: View {
    let viewType: DatabaseViewType
    let labelText: String?
    let isSelected: Bool
    let pillNamespace: Namespace.ID
    let pillId: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: viewType.iconName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                if let labelText {
                    Text(labelText)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                }
            }
            .fixedSize()
            .padding(.horizontal, labelText == nil ? 8 : 8.5)
            .frame(height: 23)
            .foregroundStyle(isSelected ? .primary : (isHovered ? .primary : .secondary))
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(WorkspaceDesignTokens.canvasBackground(colorScheme))
                        .shadow(
                            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08),
                            radius: 2,
                            x: 0,
                            y: 1
                        )
                        .matchedGeometryEffect(id: pillId, in: pillNamespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(WorkspaceDesignTokens.hoverFill(colorScheme))
                }
            }
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
        .help(viewType.localizedDisplayName)
    }
}

internal struct StudioHeaderIconButton: View {
    let systemName: String
    let tooltip: String
    let isActive: Bool
    let showDot: Bool
    let accentColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemName)
                    .font(.system(size: 13.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? accentColor : .primary)
                    .frame(width: 30, height: WorkspaceDesignTokens.controlHeight)

                if showDot {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: -4, y: 4)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .fill(
                        isActive
                            ? WorkspaceDesignTokens.selectedFill(colorScheme, accent: accentColor)
                            : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .stroke(
                        isActive ? accentColor.opacity(0.35) : WorkspaceDesignTokens.border(colorScheme),
                        lineWidth: 0.8
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
        .help(tooltip)
    }
}

internal struct StudioHeaderMenuPill<MenuContent: View>: View {
    let systemName: String
    let tooltip: String
    let isActive: Bool
    let showDot: Bool
    let accentColor: Color
    var minMenuWidth: CGFloat = 200
    var maxMenuWidth: CGFloat = 280
    @ViewBuilder let menuContent: (_ dismiss: @escaping () -> Void) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered = false

    var body: some View {
        let _ = l10n.language
        WorkspacePopoverDropdown(
            arrowEdge: .bottom,
            minMenuWidth: minMenuWidth,
            maxMenuWidth: maxMenuWidth,
            maxMenuHeight: 380
        ) { isOpen in
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemName)
                    .font(.system(size: 13.5, weight: (isActive || isOpen) ? .semibold : .medium))
                    .foregroundStyle((isActive || isOpen) ? accentColor : .primary)
                    .frame(width: 30, height: WorkspaceDesignTokens.controlHeight)

                if showDot {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: -4, y: 4)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .fill(
                        (isActive || isOpen)
                            ? WorkspaceDesignTokens.selectedFill(colorScheme, accent: accentColor)
                            : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .stroke(
                        (isActive || isOpen) ? accentColor.opacity(0.35) : WorkspaceDesignTokens.border(colorScheme),
                        lineWidth: 0.8
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
        } content: { dismiss in
            menuContent(dismiss)
        }
        .help(tooltip)
    }
}

internal struct DismissibleFilterChip: View {
    let icon: String
    let label: String
    let tint: Color
    var isNeutral: Bool = false
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered = false

    var body: some View {
        let _ = l10n.language
        Button(action: onDismiss) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                Text(label)
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .medium))
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .opacity(0.75)
            }
            .padding(.horizontal, 9)
            .frame(height: 22)
            .foregroundStyle(tint)
            .background(
                Capsule()
                    .fill(
                        isNeutral
                            ? (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.chipFill(colorScheme))
                            : tint.opacity(isHovered ? 0.19 : 0.12)
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
        .help(L10n.t("点击移除筛选", "Click to remove filter"))
    }
}
