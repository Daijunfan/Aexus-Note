import SwiftUI
import AexusCore
import AexusWorkspace
import AexusStudy

/// Minimalist VS Code-inspired left Activity Rail paired with the luminous macOS Light Paper palette.
/// Keeps only the 4 primary workspaces on top and 2 calm utilities at the bottom (overflow menu + Settings),
/// with generous 16.5pt glyphs and crisp breathing room.
public struct ActivityRailView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var studyStore: StudyStore
    @Environment(\.openSettings) private var openSettings
    @State private var isMoreViewsHovered: Bool = false

    public static let primaryTabs: [SidebarActivityTab] = [
        .explorer,
        .search,
        .study,
        .workspace,
        .mindmap,
        .graph,
        .drawio
    ]

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._studyStore = ObservedObject(wrappedValue: appState.studyStore)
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
        let effectivePrimaryTab: SidebarActivityTab = activeTab
        let isExpanded = sidebarStore.isSidebarPanelExpanded
        let trashCount = sidebarStore.snapshot.trashNotes.count
        let hasActiveTagFilter = !sidebarStore.selectedTags.isEmpty
        let scale = min(1.15, max(1.0, sidebarStore.uiZoomScale))
        let railWidth = round(50 * scale)
        let pillSize = round(36 * scale)
        let rowHeight = round(40 * scale)
        let iconSize = 18 * scale

        VStack(spacing: 0) {
            // 7 crisp, well-proportioned primary workspace icons
            VStack(spacing: 6 * scale) {
                ForEach(Self.primaryTabs) { tab in
                    ActivityRailTabButton(
                        tab: tab,
                        isActive: effectivePrimaryTab == tab && isExpanded,
                        isCollapsedSelection: effectivePrimaryTab == tab && !isExpanded,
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

            // 2 calm bottom utilities: More Views custom popover + Settings
            VStack(spacing: 8 * scale) {
                WorkspacePopoverDropdown(
                    arrowEdge: .trailing,
                    minMenuWidth: 220
                ) { isOpen in
                    ZStack(alignment: .topTrailing) {
                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                            .fill(
                                isSecondaryTabActive || isOpen
                                    ? AppleNotesTheme.railActivePillFill(accent: accentColor)
                                    : (isMoreViewsHovered ? AppleNotesTheme.hoverSurface : Color.clear)
                            )
                            .frame(width: pillSize, height: pillSize)
                            .overlay(
                                Image(systemName: "ellipsis.circle")
                                    .font(.system(size: iconSize, weight: (isSecondaryTabActive || isOpen) ? .semibold : .medium))
                                    .foregroundStyle(
                                        (isSecondaryTabActive || isOpen)
                                            ? accentColor
                                            : (isMoreViewsHovered ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                                    )
                            )

                        if hasActiveTagFilter || trashCount > 0 {
                            Circle()
                                .fill(hasActiveTagFilter ? accentColor : AppleNotesTheme.tertiaryText)
                                .frame(width: 7, height: 7)
                                .offset(x: -4, y: 4)
                        }
                    }
                    .frame(width: railWidth, height: rowHeight)
                    .animation(.easeOut(duration: 0.14), value: isMoreViewsHovered)
                    .animation(.easeOut(duration: 0.14), value: isOpen)
                    .contentShape(Rectangle())
                    .onHover { isMoreViewsHovered = $0 }
                } content: { dismiss in
                    WorkspaceDropdownRow(
                        title: "Tags & Smart Folders",
                        systemImage: "tag",
                        isSelected: isExpanded && activeTab == .tagsAndSmart,
                        accentColor: accentColor
                    ) {
                        dismiss()
                        appState.selectSidebarTab(.tagsAndSmart)
                    }

                    WorkspaceDropdownRow(
                        title: "Attachments",
                        systemImage: "paperclip",
                        isSelected: isExpanded && activeTab == .attachments,
                        accentColor: accentColor
                    ) {
                        dismiss()
                        appState.selectSidebarTab(.attachments)
                    }

                    WorkspaceDropdownRow(
                        title: "Recently Deleted",
                        systemImage: "trash",
                        trailingBadge: trashCount > 0 ? "\(trashCount)" : nil,
                        isSelected: isExpanded && activeTab == .trash,
                        accentColor: accentColor
                    ) {
                        dismiss()
                        appState.selectSidebarTab(.trash)
                    }

                    WorkspaceDropdownDivider()

                    WorkspaceDropdownRow(
                        title: "New Note from Template…",
                        systemImage: "doc.badge.plus",
                        accentColor: accentColor
                    ) {
                        dismiss()
                        appState.isTemplatePickerPresented = true
                    }
                }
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
        case .study:
            return studyStore.dueFlashcardCount > 0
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
        case .drawio:
            return "flowchart"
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

    private var resolvedTooltip: String {
        if tab == .explorer {
            return "Files (⌃1)"
        }
        return "\(tab.title) (\(tab.shortcutHint))"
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
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { isHovered = $0 }
        .help(resolvedTooltip)
        .accessibilityLabel(resolvedTooltip)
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
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}
