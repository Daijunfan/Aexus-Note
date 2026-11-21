import SwiftUI
import AexusCore

/// Compact VS Code-style left Activity Rail paired with the luminous macOS Light Paper palette.
/// Subscribes strictly to `SidebarStore` so editor keystrokes never re-render rail buttons.
public struct ActivityRailView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @Environment(\.openSettings) private var openSettings

    private static let primaryTabs: [SidebarActivityTab] = [
        .explorer,
        .search,
        .tasks,
        .tagsAndSmart,
        .attachments,
        .graph
    ]

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex
        let activeTab = sidebarStore.activeSidebarTab
        let isExpanded = sidebarStore.isSidebarPanelExpanded
        let trashCount = sidebarStore.snapshot.trashNotes.count

        VStack(spacing: 0) {
            VStack(spacing: 6) {
                ForEach(Self.primaryTabs) { tab in
                    ActivityRailTabButton(
                        tab: tab,
                        isActive: activeTab == tab && isExpanded,
                        isCollapsedSelection: activeTab == tab && !isExpanded,
                        showDotBadge: shouldShowDotBadge(for: tab),
                        badgeCount: nil,
                        accentColor: accentColor,
                        accentHex: accentHex
                    ) {
                        appState.selectSidebarTab(tab)
                    }
                    .equatable()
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
                    isActive: activeTab == .trash && isExpanded,
                    isCollapsedSelection: activeTab == .trash && !isExpanded,
                    showDotBadge: false,
                    badgeCount: trashCount > 0 ? trashCount : nil,
                    accentColor: accentColor,
                    accentHex: accentHex
                ) {
                    appState.selectSidebarTab(.trash)
                }
                .equatable()

                ActivityRailUtilityButton(
                    systemImage: "doc.badge.plus",
                    tooltip: "New Note from Template…",
                    isHighlighted: sidebarStore.isTemplatePickerPresented,
                    accentColor: accentColor,
                    accentHex: accentHex
                ) {
                    appState.isTemplatePickerPresented = true
                }
                .equatable()

                ActivityRailUtilityButton(
                    systemImage: "gearshape",
                    tooltip: "Settings (⌘,)",
                    isHighlighted: false,
                    accentColor: accentColor,
                    accentHex: accentHex
                ) {
                    openSettings()
                }
                .equatable()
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
            return sidebarStore.isSearchActive
        case .tagsAndSmart:
            return !sidebarStore.selectedTags.isEmpty
        default:
            return false
        }
    }
}

// MARK: - Activity Rail Tab Button

private struct ActivityRailTabButton: View, Equatable {
    let tab: SidebarActivityTab
    let isActive: Bool
    let isCollapsedSelection: Bool
    let showDotBadge: Bool
    let badgeCount: Int?
    let accentColor: Color
    let accentHex: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: ActivityRailTabButton, rhs: ActivityRailTabButton) -> Bool {
        lhs.tab == rhs.tab
            && lhs.isActive == rhs.isActive
            && lhs.isCollapsedSelection == rhs.isCollapsedSelection
            && lhs.showDotBadge == rhs.showDotBadge
            && lhs.badgeCount == rhs.badgeCount
            && lhs.accentHex == rhs.accentHex
    }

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

private struct ActivityRailUtilityButton: View, Equatable {
    let systemImage: String
    let tooltip: String
    let isHighlighted: Bool
    let accentColor: Color
    let accentHex: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: ActivityRailUtilityButton, rhs: ActivityRailUtilityButton) -> Bool {
        lhs.systemImage == rhs.systemImage
            && lhs.tooltip == rhs.tooltip
            && lhs.isHighlighted == rhs.isHighlighted
            && lhs.accentHex == rhs.accentHex
    }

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
