import SwiftUI
import AppKit
import AexusCore
import AexusWorkspace
import AexusStudy

/// Calm 3-pillar Activity Rail for Notes, Reader, and unified Pad (Mind Map + Node Flow + Note Topology).
public struct ActivityRailView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.openSettings) private var openSettings

    @Namespace private var railSelectionNamespace
    @State private var isMoreViewsHovered: Bool = false
    @State private var isMoreViewsPresented = false

    /// Canonical 3 primary destinations: Notes, Reader, Pad.
    public static let primaryTabs: [SidebarActivityTab] = [
        .explorer,
        .study,
        .mindmap
    ]

    /// Single source of truth for left Activity Rail width across rail, sidebar, and inspector docking math.
    public static func width(forZoomScale zoomScale: CGFloat) -> CGFloat {
        let scale = min(1.18, max(0.88, zoomScale))
        return round(62 * scale)
    }

    fileprivate enum RailPrimaryEntry: String, CaseIterable, Identifiable {
        case notes
        case reader
        case pad

        var id: String { rawValue }

        var label: String {
            switch self {
            case .notes: return "Notes"
            case .reader: return "Reader"
            case .pad: return "Pad"
            }
        }

        static func from(activeTab: SidebarActivityTab) -> RailPrimaryEntry? {
            switch activeTab {
            case .explorer, .workspace:
                return .notes
            case .study:
                return .reader
            case .mindmap, .drawio, .graph:
                return .pad
            case .tagsAndSmart, .attachments, .trash:
                return nil
            }
        }
    }

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var isSecondaryTabActive: Bool {
        let tab = sidebarStore.activeSidebarTab
        return sidebarStore.isSidebarPanelExpanded
            && (tab == .tagsAndSmart || tab == .attachments || tab == .trash)
    }

    private var preferredPadTab: SidebarActivityTab {
        switch sidebarStore.visualCanvasSubMode {
        case .mindmap: return .mindmap
        case .diagram: return .drawio
        case .topology: return .graph
        }
    }

    public var body: some View {
        let _ = l10n.language
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let accentHex = sidebarStore.snapshot.accentHex
        let activeTab = sidebarStore.activeSidebarTab
        let activeEntry = RailPrimaryEntry.from(activeTab: activeTab)
        let isExpanded = sidebarStore.isSidebarPanelExpanded
        let hasActiveTagFilter = !sidebarStore.selectedTags.isEmpty
        let scale = min(1.18, max(0.88, sidebarStore.uiZoomScale))
        let railWidth = Self.width(forZoomScale: sidebarStore.uiZoomScale)
        let utilityPillSize = round(38 * scale)
        let utilityRowHeight = round(42 * scale)
        let iconSize = 17.0 * scale

        VStack(spacing: 0) {
            VStack(spacing: 8 * scale) {
                ForEach(RailPrimaryEntry.allCases) { entry in
                    let isEntrySelected = (activeEntry == entry)
                    ActivityRailEntryButton(
                        entry: entry,
                        activeTab: activeTab,
                        preferredPadSubMode: sidebarStore.visualCanvasSubMode,
                        isActive: isEntrySelected && isExpanded,
                        isCollapsedSelection: isEntrySelected && !isExpanded,
                        accentColor: accentColor,
                        accessibleAccent: accessibleAccent,
                        scale: scale,
                        railWidth: railWidth,
                        selectionNamespace: railSelectionNamespace
                    ) {
                        handleSelectPrimaryEntry(entry, currentTab: activeTab)
                    }
                    .contextMenu {
                        if entry == .pad {
                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    appState.openMindMapStudio()
                                }
                            } label: {
                                Label(
                                    "\(L10n.t("思维导图", "Mind Map"))  ⌘8",
                                    systemImage: "arrow.triangle.branch"
                                )
                            }

                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    appState.openDrawioStudio()
                                }
                            } label: {
                                Label(
                                    "\(L10n.t("节点流图", "Node Flow"))  ⌘5",
                                    systemImage: "flowchart"
                                )
                            }

                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    appState.openNoteTopologyStudio()
                                }
                            } label: {
                                Label(
                                    "\(L10n.t("笔记拓扑", "Note Topology"))  ⌘4",
                                    systemImage: "point.3.connected.trianglepath.dotted"
                                )
                            }
                        }
                    }
                }
            }
            .padding(.top, 12)
            .animation(AexusMotion.snappySpring, value: activeEntry)
            .animation(AexusMotion.snappySpring, value: isExpanded)

            Spacer(minLength: 14)

            // 2 calm bottom utilities: More Views (+ Quick Language Switch) popover + Settings
            VStack(spacing: 8 * scale) {
                moreViewsDropdown(
                    accentColor: accentColor,
                    hasActiveTagFilter: hasActiveTagFilter,
                    railWidth: railWidth,
                    rowHeight: utilityRowHeight,
                    pillSize: utilityPillSize,
                    iconSize: iconSize
                )

                ActivityRailUtilityButton(
                    systemImage: "gearshape",
                    tooltip: L10n.t("偏好设置 (⌘,)", "Settings (⌘,)"),
                    rotatesOnHover: true,
                    isHighlighted: false,
                    accentColor: accentColor,
                    accentHex: accentHex,
                    railWidth: railWidth,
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
        .background(AexusTokens.railSurface)
    }

    private func handleSelectPrimaryEntry(_ entry: RailPrimaryEntry, currentTab: SidebarActivityTab) {
        withAnimation(AexusMotion.snappySpring) {
            switch entry {
            case .notes:
                appState.selectSidebarTab(.explorer)
            case .reader:
                appState.selectSidebarTab(.study)
            case .pad:
                if currentTab == .mindmap || currentTab == .drawio || currentTab == .graph {
                    appState.selectSidebarTab(currentTab)
                } else {
                    appState.selectSidebarTab(preferredPadTab)
                }
            }
        }
    }

    @ViewBuilder
    private func moreViewsDropdown(
        accentColor: Color,
        hasActiveTagFilter: Bool,
        railWidth: CGFloat,
        rowHeight: CGFloat,
        pillSize: CGFloat,
        iconSize: CGFloat
    ) -> some View {
        WorkspacePopoverDropdown(
            isPresented: $isMoreViewsPresented,
            arrowEdge: .trailing,
            minMenuWidth: 244
        ) { isOpen in
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .fill(
                        isSecondaryTabActive || isOpen
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isMoreViewsHovered ? AexusTokens.hoverFill : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                            .strokeBorder(
                                (isSecondaryTabActive || isOpen)
                                    ? AexusTokens.selectedBorder(accent: accentColor)
                                    : (isMoreViewsHovered ? AexusTokens.hairline : Color.clear),
                                lineWidth: 0.75
                            )
                    )
                    .frame(width: pillSize, height: pillSize)
                    .overlay(
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: iconSize, weight: (isSecondaryTabActive || isOpen) ? .semibold : .medium))
                            .foregroundStyle(
                                (isSecondaryTabActive || isOpen)
                                    ? sidebarStore.accessibleAccentColor
                                    : (isMoreViewsHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                            )
                    )

                if hasActiveTagFilter {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 7.5, height: 7.5)
                        .overlay(
                            Circle()
                                .stroke(AexusTokens.railSurface, lineWidth: 1.5)
                        )
                        .offset(x: -9, y: 4)
                }
            }
            .frame(width: railWidth, height: rowHeight)
            .animation(AexusMotion.microHover, value: isMoreViewsHovered)
            .animation(AexusMotion.snappySpring, value: isOpen)
            .contentShape(Rectangle())
            .onHover { isMoreViewsHovered = $0 }
            .aexusPointingHand()
        } content: { dismiss in
            moreUtilityRows(dismiss: dismiss)
        }
        .help(L10n.t("更多视图、模板与语言切换", "More Views, Templates & Language"))
        .accessibilityLabel(L10n.t("更多视图", "More Views"))
        .accessibilityValue(isMoreViewsPresented ? L10n.t("已展开", "Expanded") : L10n.t("已收起", "Collapsed"))
    }

    @ViewBuilder
    func moreUtilityRows(dismiss: @escaping () -> Void) -> some View {
        let activeTab = sidebarStore.activeSidebarTab
        let isExpanded = sidebarStore.isSidebarPanelExpanded
        let accentColor = sidebarStore.accentColor
        let trashCount = sidebarStore.recentlyDeletedPageCount

        WorkspaceDropdownRow(
            title: L10n.t("标签与智能文件夹", "Tags & Smart Folders"),
            systemImage: "tag",
            trailingBadge: "⌃3",
            isSelected: isExpanded && activeTab == .tagsAndSmart,
            accentColor: accentColor
        ) {
            dismiss()
            openUtilityTab(.tagsAndSmart)
        }

        WorkspaceDropdownRow(
            title: L10n.t("附件中心", "Attachments"),
            systemImage: "paperclip",
            trailingBadge: "⌃4",
            isSelected: isExpanded && activeTab == .attachments,
            accentColor: accentColor
        ) {
            dismiss()
            openUtilityTab(.attachments)
        }

        WorkspaceDropdownRow(
            title: L10n.t("最近删除", "Recently Deleted"),
            systemImage: "trash",
            trailingBadge: trashCount > 0 ? "\(trashCount)" : "⌃6",
            isSelected: isExpanded && activeTab == .trash,
            accentColor: accentColor
        ) {
            dismiss()
            openUtilityTab(.trash)
        }

        WorkspaceDropdownDivider()

        WorkspaceDropdownRow(
            title: L10n.t("从模板新建笔记…", "New Note from Template…"),
            systemImage: "doc.badge.plus",
            accentColor: accentColor
        ) {
            dismiss()
            appState.isTemplatePickerPresented = true
        }

        WorkspaceDropdownDivider()
        WorkspaceDropdownSectionHeader(L10n.t("语言 / Language", "Language / 语言"))

        ForEach(AppLanguage.allCases) { lang in
            WorkspaceDropdownRow(
                title: lang.displayName,
                systemImage: "globe",
                isSelected: l10n.language == lang,
                accentColor: accentColor
            ) {
                dismiss()
                l10n.setLanguage(lang)
            }
        }
    }

    private func openUtilityTab(_ tab: SidebarActivityTab) {
        guard sidebarStore.activeSidebarTab != tab || !sidebarStore.isSidebarPanelExpanded else { return }
        withAnimation(AexusMotion.snappySpring) {
            appState.selectSidebarTab(tab)
        }
    }
}

// MARK: - Activity Rail Primary Entry Button

private struct ActivityRailEntryButton: View {
    let entry: ActivityRailView.RailPrimaryEntry
    let activeTab: SidebarActivityTab
    let preferredPadSubMode: VisualCanvasSubMode
    let isActive: Bool
    let isCollapsedSelection: Bool
    let accentColor: Color
    let accessibleAccent: Color
    let scale: CGFloat
    let railWidth: CGFloat
    let selectionNamespace: Namespace.ID
    let action: () -> Void

    @State private var isHovered: Bool = false

    private var iconName: String {
        switch entry {
        case .notes:
            return isActive ? "doc.on.doc.fill" : "doc.on.doc"
        case .reader:
            return isActive ? "book.pages.fill" : "book.pages"
        case .pad:
            if activeTab == .drawio {
                return "flowchart"
            }
            if activeTab == .graph {
                return "point.3.connected.trianglepath.dotted"
            }
            if activeTab == .mindmap {
                return "arrow.triangle.branch"
            }
            switch preferredPadSubMode {
            case .mindmap: return "arrow.triangle.branch"
            case .diagram: return "flowchart"
            case .topology: return "point.3.connected.trianglepath.dotted"
            }
        }
    }

    private var resolvedTooltip: String {
        switch entry {
        case .notes:
            return L10n.t("Notes · 笔记与页面 (⌃1)", "Notes & Pages (⌃1)")
        case .reader:
            return L10n.t("Reader · 超级阅读器与思维导图 (⌘6)", "Super Reader & Mind Map (⌘6)")
        case .pad:
            return L10n.t(
                "Pad · 思维导图 ⌘8 / 节点流图 ⌘5 / 笔记拓扑 ⌘4（右键快速切换）",
                "Pad · Mind Map ⌘8 / Node Flow ⌘5 / Note Topology ⌘4 (Right-click)"
            )
        }
    }

    private var iconForeground: Color {
        if isActive {
            return accessibleAccent
        }
        if isHovered || isCollapsedSelection {
            return AexusTokens.primaryInk
        }
        return AexusTokens.secondaryInk
    }

    private var labelForeground: Color {
        if isActive {
            return accessibleAccent
        }
        if isHovered || isCollapsedSelection {
            return AexusTokens.primaryInk
        }
        return AexusTokens.secondaryInk.opacity(0.92)
    }

    var body: some View {
        let pillWidth = round(50 * scale)
        let pillHeight = round(48 * scale)
        let rowHeight = round(52 * scale)
        let iconSize = 17.0 * scale
        let labelSize = max(10.0, min(12.0, round(10.5 * scale * 2) / 2))

        Button(action: action) {
            ZStack(alignment: .leading) {
                // Smooth sliding 3pt leading indicator capsule
                if isActive {
                    Capsule(style: .continuous)
                        .fill(accessibleAccent)
                        .frame(width: 3, height: round(24 * scale))
                        .padding(.leading, 1.5)
                        .matchedGeometryEffect(id: "railActiveLeadingBar", in: selectionNamespace)
                } else if isCollapsedSelection {
                    Capsule(style: .continuous)
                        .fill(accessibleAccent.opacity(0.55))
                        .frame(width: 2.5, height: round(14 * scale))
                        .padding(.leading, 1.5)
                }

                HStack {
                    Spacer(minLength: 0)

                    ZStack {
                        if isActive {
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                                .fill(AexusTokens.selectedFill(accent: accentColor))
                                .overlay(
                                    RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                                        .strokeBorder(
                                            AexusTokens.selectedBorder(accent: accentColor),
                                            lineWidth: 0.85
                                        )
                                )
                                .matchedGeometryEffect(id: "railActivePillBackdrop", in: selectionNamespace)
                        } else if isHovered || isCollapsedSelection {
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                                .fill(isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill.opacity(0.55))
                                .overlay(
                                    RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                                        .strokeBorder(
                                            isHovered ? AexusTokens.hairline : Color.clear,
                                            lineWidth: 0.7
                                        )
                                )
                        }

                        VStack(spacing: 3 * scale) {
                            Image(systemName: iconName)
                                .font(.system(size: iconSize, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(iconForeground)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(height: round(20 * scale))

                            Text(entry.label)
                                .font(.system(size: labelSize, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(labelForeground)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 2)
                    }
                    .frame(width: pillWidth, height: pillHeight)

                    Spacer(minLength: 0)
                }
            }
            .frame(width: railWidth, height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.md))
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .help(resolvedTooltip)
        .accessibilityLabel("\(entry.label) — \(resolvedTooltip)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Activity Rail Utility Button

private struct ActivityRailUtilityButton: View, Equatable {
    let systemImage: String
    let tooltip: String
    let rotatesOnHover: Bool
    let isHighlighted: Bool
    let accentColor: Color
    let accentHex: String
    let railWidth: CGFloat
    let scale: CGFloat
    let action: () -> Void

    @State private var isHovered: Bool = false

    static func == (lhs: ActivityRailUtilityButton, rhs: ActivityRailUtilityButton) -> Bool {
        lhs.systemImage == rhs.systemImage
            && lhs.tooltip == rhs.tooltip
            && lhs.rotatesOnHover == rhs.rotatesOnHover
            && lhs.isHighlighted == rhs.isHighlighted
            && lhs.accentHex == rhs.accentHex
            && lhs.railWidth == rhs.railWidth
            && lhs.scale == rhs.scale
    }

    private var iconForeground: Color {
        if isHighlighted {
            return accentColor
        }
        if isHovered {
            return AexusTokens.primaryInk
        }
        return AexusTokens.secondaryInk
    }

    var body: some View {
        let pillSize = round(38 * scale)
        let rowHeight = round(42 * scale)
        let iconSize = 17.0 * scale

        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .fill(
                        isHighlighted
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered ? AexusTokens.hoverFill : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                            .strokeBorder(
                                isHighlighted
                                    ? AexusTokens.selectedBorder(accent: accentColor)
                                    : (isHovered ? AexusTokens.hairline : Color.clear),
                                lineWidth: 0.75
                            )
                    )
                    .frame(width: pillSize, height: pillSize)

                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: isHighlighted ? .semibold : .medium))
                    .foregroundStyle(iconForeground)
            }
            .frame(width: railWidth, height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.md))
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}
