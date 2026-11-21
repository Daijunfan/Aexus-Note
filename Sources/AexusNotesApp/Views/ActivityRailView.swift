import SwiftUI
import AexusCore

/// Compact VS Code-style left Activity Rail paired with the luminous macOS Light Paper palette.
/// Hosts primary workspace navigation tabs on top and Trash, Templates, and Settings utilities at the bottom.
public struct ActivityRailView: View {
    @ObservedObject public var appState: AppState
    @Environment(\.openSettings) private var openSettings

    private static let primaryTabs: [SidebarActivityTab] = [
        .explorer,
        .search,
        .tagsAndSmart,
        .attachments,
        .graph
    ]

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                ForEach(Self.primaryTabs) { tab in
                    ActivityRailTabButton(
                        tab: tab,
                        isActive: appState.activeSidebarTab == tab && appState.isSidebarPanelExpanded,
                        isCollapsedSelection: appState.activeSidebarTab == tab && !appState.isSidebarPanelExpanded,
                        showDotBadge: shouldShowDotBadge(for: tab),
                        badgeCount: nil,
                        accentColor: appState.accentColor
                    ) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            appState.selectSidebarTab(tab)
                        }
                    }
                }
            }
            .padding(.top, 10)

            Spacer(minLength: 12)

            Rectangle()
                .fill(AppleNotesTheme.hairlineDivider)
                .frame(width: 22, height: 0.5)
                .padding(.bottom, 8)

            VStack(spacing: 6) {
                ActivityRailTabButton(
                    tab: .trash,
                    isActive: appState.activeSidebarTab == .trash && appState.isSidebarPanelExpanded,
                    isCollapsedSelection: appState.activeSidebarTab == .trash && !appState.isSidebarPanelExpanded,
                    showDotBadge: false,
                    badgeCount: appState.recentlyDeletedNotes.isEmpty ? nil : appState.recentlyDeletedNotes.count,
                    accentColor: appState.accentColor
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        appState.selectSidebarTab(.trash)
                    }
                }

                ActivityRailUtilityButton(
                    systemImage: "doc.badge.plus",
                    tooltip: "New Note from Template…",
                    isHighlighted: appState.isTemplatePickerPresented,
                    accentColor: appState.accentColor
                ) {
                    appState.isTemplatePickerPresented = true
                }

                ActivityRailUtilityButton(
                    systemImage: "gearshape",
                    tooltip: "Settings (⌘,)",
                    isHighlighted: false,
                    accentColor: appState.accentColor
                ) {
                    openSettings()
                }
            }
            .padding(.bottom, 10)
        }
        .frame(width: 48)
        .frame(maxHeight: .infinity)
        .background(AppleNotesTheme.activityRailBackground)
    }

    private func shouldShowDotBadge(for tab: SidebarActivityTab) -> Bool {
        switch tab {
        case .search:
            return appState.isSearchActive
        case .tagsAndSmart:
            return !appState.selectedTags.isEmpty
        default:
            return false
        }
    }
}

// MARK: - Activity Rail Tab Button

private struct ActivityRailTabButton: View {
    let tab: SidebarActivityTab
    let isActive: Bool
    let isCollapsedSelection: Bool
    let showDotBadge: Bool
    let badgeCount: Int?
    let accentColor: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    private var iconForeground: Color {
        if isActive {
            return accentColor
        }
        if isHovered || isCollapsedSelection {
            return AppleNotesTheme.primaryText
        }
        return AppleNotesTheme.secondaryText
    }

    private var pillFill: Color {
        if isActive {
            return AppleNotesTheme.railActivePillFill(accent: accentColor)
        }
        if isHovered {
            return AppleNotesTheme.hoverSurface
        }
        return Color.clear
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .leading) {
                // Crisp left-edge golden active indicator bar
                Capsule()
                    .fill(isActive ? accentColor : Color.clear)
                    .frame(width: 2.5, height: 18)
                    .padding(.leading, 1)
                    .animation(.easeInOut(duration: 0.16), value: isActive)

                // Centered 34x34 rounded square icon pill
                HStack {
                    Spacer(minLength: 0)
                    ZStack(alignment: .topTrailing) {
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .fill(pillFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .stroke(
                                        isActive
                                            ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor).opacity(0.65)
                                            : Color.clear,
                                        lineWidth: 0.75
                                    )
                            )
                            .frame(width: 34, height: 34)
                            .overlay(
                                Image(systemName: tab.systemImage)
                                    .font(.system(size: 15.5, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(iconForeground)
                            )

                        if let badgeCount, badgeCount > 0 {
                            Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                                .font(.system(size: 8.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, badgeCount > 9 ? 3.5 : 4)
                                .frame(minWidth: 14, minHeight: 14)
                                .background(
                                    Capsule()
                                        .fill(Color.red.opacity(0.86))
                                        .overlay(
                                            Capsule()
                                                .stroke(AppleNotesTheme.activityRailBackground, lineWidth: 1.5)
                                        )
                                )
                                .offset(x: 4, y: -3)
                        } else if showDotBadge {
                            Circle()
                                .fill(accentColor)
                                .frame(width: 7, height: 7)
                                .overlay(
                                    Circle()
                                        .stroke(AppleNotesTheme.activityRailBackground, lineWidth: 1.5)
                                )
                                .offset(x: 1, y: -1)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(width: 48, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("\(tab.title) (\(tab.shortcutHint))")
        .accessibilityLabel("\(tab.title) (\(tab.shortcutHint))")
    }
}

// MARK: - Activity Rail Utility Button

private struct ActivityRailUtilityButton: View {
    let systemImage: String
    let tooltip: String
    let isHighlighted: Bool
    let accentColor: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    private var iconForeground: Color {
        if isHighlighted {
            return accentColor
        }
        if isHovered {
            return AppleNotesTheme.primaryText
        }
        return AppleNotesTheme.secondaryText
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(
                        isHighlighted
                            ? AppleNotesTheme.railActivePillFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
                    .frame(width: 34, height: 34)

                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: isHighlighted ? .semibold : .medium))
                    .foregroundStyle(iconForeground)
            }
            .frame(width: 48, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}
