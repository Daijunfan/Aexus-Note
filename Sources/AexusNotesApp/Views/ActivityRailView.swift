import SwiftUI
import AexusCore

/// Minimalist VS Code-inspired left Activity Rail paired with the luminous macOS Light Paper palette.
/// Keeps only the 4 primary workspaces on top and 2 calm utilities at the bottom (overflow menu + Settings),
/// with generous 16.5pt glyphs and crisp breathing room.
public struct ActivityRailView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @Environment(\.openSettings) private var openSettings

    private static let primaryTabs: [SidebarActivityTab] = [
        .explorer,
        .search,
        .tasks,
        .graph
    ]

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var isSecondaryTabActive: Bool {
        let tab = sidebarStore.activeSidebarTab
        return sidebarStore.isSidebarPanelExpanded
            && (tab == .tagsAndSmart || tab == .attachments || tab == .trash)
    }

    public var body: some View {
        let accentColor = sidebarStore.accentColor
        let accentHex = sidebarStore.snapshot.accentHex
        let activeTab = sidebarStore.activeSidebarTab
        let isExpanded = sidebarStore.isSidebarPanelExpanded
        let trashCount = sidebarStore.snapshot.trashNotes.count
        let hasActiveTagFilter = !sidebarStore.selectedTags.isEmpty
        let scale = min(1.15, max(1.0, sidebarStore.uiZoomScale))
        let railWidth = round(50 * scale)
        let pillSize = round(36 * scale)
        let rowHeight = round(40 * scale)
        let iconSize = 18 * scale

        VStack(spacing: 0) {
            // 4 crisp, well-proportioned primary workspace icons
            VStack(spacing: 10 * scale) {
                ForEach(Self.primaryTabs) { tab in
                    ActivityRailTabButton(
                        tab: tab,
                        isActive: activeTab == tab && isExpanded,
                        isCollapsedSelection: activeTab == tab && !isExpanded,
                        showDotBadge: shouldShowDotBadge(for: tab),
                        accentColor: accentColor,
                        accentHex: accentHex,
                        scale: scale
                    ) {
                        appState.selectSidebarTab(tab)
                    }
                    .equatable()
                }
            }
            .padding(.top, 12)

            Spacer(minLength: 14)

            // 2 calm bottom utilities: More Views menu + Settings
            VStack(spacing: 8 * scale) {
                Menu {
                    Button {
                        appState.selectSidebarTab(.tagsAndSmart)
                    } label: {
                        Label("Tags & Smart Folders", systemImage: "tag")
                    }

                    Button {
                        appState.selectSidebarTab(.attachments)
                    } label: {
                        Label("Attachments", systemImage: "paperclip")
                    }

                    Button {
                        appState.selectSidebarTab(.trash)
                    } label: {
                        if trashCount > 0 {
                            Label("Recently Deleted (\(trashCount))", systemImage: "trash")
                        } else {
                            Label("Recently Deleted", systemImage: "trash")
                        }
                    }

                    Divider()

                    Button {
                        appState.isTemplatePickerPresented = true
                    } label: {
                        Label("New Note from Template…", systemImage: "doc.badge.plus")
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                            .fill(
                                isSecondaryTabActive
                                    ? AppleNotesTheme.railActivePillFill(accent: accentColor)
                                    : Color.clear
                            )
                            .frame(width: pillSize, height: pillSize)
                            .overlay(
                                Image(systemName: "ellipsis.circle")
                                    .font(.system(size: iconSize, weight: .medium))
                                    .foregroundStyle(isSecondaryTabActive ? accentColor : AppleNotesTheme.secondaryText)
                            )

                        if hasActiveTagFilter || trashCount > 0 {
                            Circle()
                                .fill(hasActiveTagFilter ? accentColor : AppleNotesTheme.tertiaryText)
                                .frame(width: 7, height: 7)
                                .offset(x: -4, y: 4)
                        }
                    }
                    .frame(width: railWidth, height: rowHeight)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More Views (Tags, Attachments, Trash, Templates)")
                .accessibilityLabel("More Views")

                ActivityRailUtilityButton(
                    systemImage: "gearshape",
                    tooltip: "Settings (⌘,)",
                    isHighlighted: false,
                    accentColor: accentColor,
                    accentHex: accentHex,
                    scale: scale
                ) {
                    openSettings()
                }
                .equatable()
            }
            .padding(.bottom, 12)
        }
        .frame(width: railWidth)
        .frame(maxHeight: .infinity)
        .background(AppleNotesTheme.activityRailBackground)
    }

    private func shouldShowDotBadge(for tab: SidebarActivityTab) -> Bool {
        switch tab {
        case .search:
            return sidebarStore.isSearchActive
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
    let accentColor: Color
    let accentHex: String
    let scale: CGFloat
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: ActivityRailTabButton, rhs: ActivityRailTabButton) -> Bool {
        lhs.tab == rhs.tab
            && lhs.isActive == rhs.isActive
            && lhs.isCollapsedSelection == rhs.isCollapsedSelection
            && lhs.showDotBadge == rhs.showDotBadge
            && lhs.accentHex == rhs.accentHex
            && lhs.scale == rhs.scale
    }

    private var iconName: String {
        switch tab {
        case .graph:
            return "rectangle.3.group"
        default:
            return tab.systemImage
        }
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
        let railWidth = round(50 * scale)
        let pillSize = round(36 * scale)
        let rowHeight = round(40 * scale)
        let iconSize = 18 * scale

        Button(action: action) {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(isActive ? accentColor : Color.clear)
                    .frame(width: 3, height: round(20 * scale))
                    .padding(.leading, 1.5)

                HStack {
                    Spacer(minLength: 0)
                    ZStack(alignment: .topTrailing) {
                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                            .fill(pillFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                    .stroke(
                                        isActive
                                            ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor).opacity(0.65)
                                            : Color.clear,
                                        lineWidth: 0.75
                                    )
                            )
                            .frame(width: pillSize, height: pillSize)
                            .overlay(
                                Image(systemName: iconName)
                                    .font(.system(size: iconSize, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(iconForeground)
                            )

                        if showDotBadge {
                            Circle()
                                .fill(accentColor)
                                .frame(width: 7.5, height: 7.5)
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
            .frame(width: railWidth, height: rowHeight)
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
    let scale: CGFloat
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: ActivityRailUtilityButton, rhs: ActivityRailUtilityButton) -> Bool {
        lhs.systemImage == rhs.systemImage
            && lhs.tooltip == rhs.tooltip
            && lhs.isHighlighted == rhs.isHighlighted
            && lhs.accentHex == rhs.accentHex
            && lhs.scale == rhs.scale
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
        let railWidth = round(50 * scale)
        let pillSize = round(36 * scale)
        let rowHeight = round(40 * scale)
        let iconSize = 18 * scale

        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .fill(
                        isHighlighted
                            ? AppleNotesTheme.railActivePillFill(accent: accentColor)
                            : (isHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                    )
                    .frame(width: pillSize, height: pillSize)

                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: isHighlighted ? .semibold : .medium))
                    .foregroundStyle(iconForeground)
            }
            .frame(width: railWidth, height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}
