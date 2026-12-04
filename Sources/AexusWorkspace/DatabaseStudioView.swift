import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

private struct DatabaseStudioLocalSheetsModifier: ViewModifier {
    @ObservedObject var store: WorkspaceStore
    let enabled: Bool
    let availableNotes: [(id: UUID, title: String)]
    let accentColor: Color
    let accentHex: String

    func body(content: Content) -> some View {
        if enabled {
            content
                .sheet(item: $store.inspectedItem) { item in
                    ItemDetailSheet(
                        store: store,
                        itemId: item.id,
                        availableNotes: availableNotes,
                        accentColor: accentColor
                    )
                }
        } else {
            content
        }
    }
}

// MARK: - DatabaseStudioView

/// Full multi-view Workspace Database Studio hosting Notion-style Databases
/// across List, Board, Table, Calendar, and Gallery views.
public struct DatabaseStudioView: View {
    @ObservedObject public var store: WorkspaceStore
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let accentHex: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.hasWorkspaceGlobalOverlays) private var hasWorkspaceGlobalOverlays
    @ObservedObject private var l10n = AexusLocalization.shared
    @Namespace private var viewSwitcherNamespace

    @StateObject private var studioKeyMonitor = StudioKeyboardMonitorController()
    @State private var didRegisterLocalMount = false
    @State private var showRenamePopover = false
    @State private var showSchemaPopover = false
    @State private var showNewItemPopover = false
    @State private var isTitleButtonHovered = false
    @State private var isNewButtonHovered = false
    @State private var isSearchFieldFocused = false
    @State private var isSearchClearHovered = false
    @State private var isResetFiltersHovered = false

    public init(
        store: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        accentHex: String
    ) {
        self.store = store
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
    }

    private var trimmedFilterQuery: String {
        store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            switch store.selectionMode {
            case .none:
                missingDatabaseView
            case .database(let dbId):
                databaseContent(databaseId: dbId)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
        .background {
            #if canImport(AppKit)
            StudioWindowAnchorRepresentable { nsView in
                studioKeyMonitor.anchorView = nsView
            }
            .frame(width: 0, height: 0)
            #endif
        }
        .overlay(alignment: .bottom) {
            if !hasWorkspaceGlobalOverlays, let banner = store.activeUndoBanner {
                WorkspaceUndoToastOverlay(
                    banner: banner,
                    accentColor: accentColor,
                    onUndo: {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.undoLastAction()
                        }
                    },
                    onDismiss: {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.dismissUndoBanner()
                        }
                    }
                )
                .padding(.bottom, 16)
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(WorkspaceDesignTokens.microSpring, value: store.activeUndoBanner)
        .onAppear {
            if !hasWorkspaceGlobalOverlays && !didRegisterLocalMount {
                didRegisterLocalMount = true
                WorkspaceInlineSheetCoordinator.shared.studioMountCount += 1
            }
            studioKeyMonitor.isPopoverPresented = showRenamePopover || showSchemaPopover || showNewItemPopover
            studioKeyMonitor.install(store: store)
        }
        .onDisappear {
            studioKeyMonitor.tearDown()
            if didRegisterLocalMount {
                didRegisterLocalMount = false
                WorkspaceInlineSheetCoordinator.shared.studioMountCount = max(
                    0,
                    WorkspaceInlineSheetCoordinator.shared.studioMountCount - 1
                )
            }
        }
        .onChange(of: showRenamePopover) { _, _ in
            studioKeyMonitor.isPopoverPresented = showRenamePopover || showSchemaPopover || showNewItemPopover
        }
        .onChange(of: showSchemaPopover) { _, _ in
            studioKeyMonitor.isPopoverPresented = showRenamePopover || showSchemaPopover || showNewItemPopover
        }
        .onChange(of: showNewItemPopover) { _, _ in
            studioKeyMonitor.isPopoverPresented = showRenamePopover || showSchemaPopover || showNewItemPopover
        }
        .onChange(of: store.activeViewType) { _, newType in
            if newType == .list && showNewItemPopover {
                showNewItemPopover = false
            }
        }
        .modifier(
            DatabaseStudioLocalSheetsModifier(
                store: store,
                enabled: !hasWorkspaceGlobalOverlays,
                availableNotes: availableNotes,
                accentColor: accentColor,
                accentHex: accentHex
            )
        )
    }

    // MARK: - Hairline Helper (0.5pt pixel-aligned)

    private var studioHairline: some View {
        Rectangle()
            .fill(WorkspaceDesignTokens.hairline(colorScheme))
            .frame(height: 0.5)
    }

    // MARK: - Database Mode (Single Clean 54pt Header + Conditional 30pt Filter Strip)

    @ViewBuilder
    private func databaseContent(databaseId: UUID) -> some View {
        if let database = store.databases.first(where: { $0.id == databaseId }) ?? store.selectedDatabase {
            let visibleCount = store.items(forDatabase: database.id, applyCurrentFilters: true).count
            let totalCount = store.items(forDatabase: database.id, applyCurrentFilters: false).count
            let showFilterStrip = shouldShowDatabaseFilterStrip

            VStack(spacing: 0) {
                databaseHeader(database: database, visibleCount: visibleCount, totalCount: totalCount)
                studioHairline

                if showFilterStrip {
                    activeFilterStrip(database: database)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    studioHairline
                }

                activeDatabaseCanvas(database: database)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .animation(WorkspaceDesignTokens.microSpring, value: showFilterStrip)
        } else {
            missingDatabaseView
        }
    }

    private var shouldShowDatabaseFilterStrip: Bool {
        store.selectedFilterPropertyId != nil
            || !store.showCompletedItems
            || !trimmedFilterQuery.isEmpty
    }

    @ViewBuilder
    private func databaseHeader(database: WorkspaceDatabase, visibleCount: Int, totalCount: Int) -> some View {
        let dbColor = NotionSurfaceStyle.adaptiveColor(forHex: database.colorHex, scheme: colorScheme)
        let countLabel = visibleCount == totalCount ? "\(totalCount)" : "\(visibleCount)/\(totalCount)"

        HStack(spacing: 10) {
            // Left: Clickable Database Identity Trigger
            Button {
                showRenamePopover = true
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: WorkspaceDesignTokens.pageBadgeCornerRadius, style: .continuous)
                            .fill(dbColor.opacity(colorScheme == .dark ? 0.22 : 0.15))
                            .frame(
                                width: WorkspaceDesignTokens.pageBadgeSize,
                                height: WorkspaceDesignTokens.pageBadgeSize
                            )
                        Image(systemName: database.icon)
                            .font(.system(size: WorkspaceDesignTokens.pageBadgeSymbol, weight: .semibold))
                            .foregroundStyle(dbColor)
                    }

                    Text(database.title)
                        .font(WorkspaceDesignTokens.pageTitleFont())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(countLabel)
                        .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(dbColor)
                        .padding(.horizontal, 7.5)
                        .frame(height: 22)
                        .background(dbColor.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            showRenamePopover || isTitleButtonHovered
                                ? WorkspaceDesignTokens.hoverFill(colorScheme)
                                : Color.clear
                        )
                )
                .animation(.easeOut(duration: 0.14), value: isTitleButtonHovered)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isTitleButtonHovered = $0 }
            .workspacePointingHand()
            .help(L10n.t("数据库标识、默认视图与默认阶段", "Database Identity, Default View & Default Stage"))
            .layoutPriority(2)
            .popover(isPresented: $showRenamePopover, arrowEdge: .bottom) {
                DatabaseIdentityPopover(store: store, database: database, accentColor: accentColor)
            }

            Spacer(minLength: 6)

            // Center: Responsive 5-View Segmented Switcher (Shows labels cleanly at 1040pt / 1280px!)
            ViewThatFits(in: .horizontal) {
                databaseViewSwitcher(mode: .full, pillNamespaceId: "studioViewPillFull")
                databaseViewSwitcher(mode: .compact, pillNamespaceId: "studioViewPillCompact")
                databaseViewSwitcher(mode: .iconOnly, pillNamespaceId: "studioViewPillIcon")
            }
            .layoutPriority(1)

            Spacer(minLength: 6)

            // Right: Decluttered Search + Filter + Sort/Group + Schema (+ New in non-List views)
            HStack(spacing: 6) {
                studioSearchField(placeholder: L10n.t("筛选项目…", "Filter items…"))
                    .frame(minWidth: 115, idealWidth: 145, maxWidth: 168)

                databaseFilterMenu(database: database)

                databaseSortAndGroupMenu(database: database)

                StudioHeaderIconButton(
                    systemName: "slider.horizontal.3",
                    tooltip: L10n.t("管理阶段与自定义属性", "Manage Stages & Custom Properties"),
                    isActive: showSchemaPopover,
                    showDot: false,
                    accentColor: accentColor
                ) {
                    showSchemaPopover = true
                }
                .popover(isPresented: $showSchemaPopover, arrowEdge: .bottom) {
                    DatabaseSchemaManagerPopover(store: store, database: database, accentColor: accentColor)
                }

                // In .list view, Quick Add sits right below the header; show + New only in Board/Table/Calendar/Gallery
                if store.activeViewType != .list {
                    Button {
                        showNewItemPopover = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .bold))
                            Text(L10n.t("新建", "New"))
                                .font(.system(size: WorkspaceDesignTokens.bodySecondary, weight: .semibold))
                                .lineLimit(1)
                        }
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .frame(height: WorkspaceDesignTokens.controlHeight)
                        .foregroundStyle(Color.white)
                        .background(
                            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                                .fill(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme).opacity(isNewButtonHovered ? 0.88 : 1.0))
                        )
                        .animation(.easeOut(duration: 0.14), value: isNewButtonHovered)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isNewButtonHovered = $0 }
                    .workspacePointingHand()
                    .help(L10n.t("新建数据库项目", "New Database Item"))
                    .popover(isPresented: $showNewItemPopover, arrowEdge: .bottom) {
                        QuickNewItemPopover(store: store, database: database, accentColor: accentColor) {
                            showNewItemPopover = false
                        }
                    }
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 18)
        .frame(height: WorkspaceDesignTokens.headerHeight)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private enum ViewSwitcherDensity {
        case full
        case compact
        case iconOnly
    }

    @ViewBuilder
    private func databaseViewSwitcher(mode: ViewSwitcherDensity, pillNamespaceId: String) -> some View {
        HStack(spacing: 2) {
            ForEach(DatabaseViewType.allCases) { viewType in
                StudioViewTabButton(
                    viewType: viewType,
                    labelText: mode == .full ? viewType.localizedDisplayName : (mode == .compact ? viewType.compactLabel : nil),
                    isSelected: store.activeViewType == viewType,
                    pillNamespace: viewSwitcherNamespace,
                    pillId: pillNamespaceId
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.activeViewType = viewType
                    }
                }
            }
        }
        .padding(2.5)
        .frame(height: WorkspaceDesignTokens.controlHeight)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8)
        )
        .fixedSize(horizontal: true, vertical: true)
    }

    // MARK: - Database Filter & Sort Icon-Pill Menus

    @ViewBuilder
    private func databaseFilterMenu(database: WorkspaceDatabase) -> some View {
        let isFiltered = store.selectedFilterPropertyId != nil || !store.showCompletedItems
        StudioHeaderMenuPill(
            systemName: "line.3.horizontal.decrease",
            tooltip: isFiltered
                ? L10n.t("筛选已生效（点击调整）", "Filter Active (Click to adjust)")
                : L10n.t("筛选与已完成项可见性", "Filter & Completed Visibility"),
            isActive: isFiltered,
            showDot: isFiltered,
            accentColor: accentColor,
            minMenuWidth: 225,
            maxMenuWidth: 295
        ) { dismiss in
            WorkspaceDropdownSectionHeader(L10n.t("可见性", "Visibility"))
            WorkspaceDropdownRow(
                title: L10n.t("显示已完成项", "Show Completed Items"),
                systemImage: store.showCompletedItems ? "checkmark.circle.fill" : "circle",
                iconColor: store.showCompletedItems ? WorkspaceDesignTokens.completedColor : .secondary,
                isSelected: store.showCompletedItems,
                accentColor: accentColor
            ) {
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    store.showCompletedItems.toggle()
                }
                dismiss()
            }

            let filterableProps = database.properties.filter { prop in
                switch prop.type {
                case .select, .multiSelect:
                    return !prop.options.isEmpty
                case .checkbox:
                    return true
                default:
                    return false
                }
            }

            if !filterableProps.isEmpty {
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(
                    title: L10n.t("全部项目（不限属性）", "All Items (No Property Filter)"),
                    systemImage: "line.3.horizontal.decrease.circle",
                    isSelected: store.selectedFilterPropertyId == nil,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.selectedFilterPropertyId = nil
                        store.selectedFilterValue = nil
                    }
                    dismiss()
                }

                ForEach(filterableProps) { prop in
                    WorkspaceDropdownDivider()
                    WorkspaceDropdownSectionHeader(prop.name)
                    switch prop.type {
                    case .select, .multiSelect:
                        ForEach(prop.options) { opt in
                            WorkspaceDropdownRow(
                                title: opt.label,
                                dotColor: NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme),
                                isSelected: store.selectedFilterPropertyId == prop.id
                                    && store.selectedFilterValue == opt.id.uuidString,
                                accentColor: accentColor
                            ) {
                                withAnimation(WorkspaceDesignTokens.microSpring) {
                                    store.selectedFilterPropertyId = prop.id
                                    store.selectedFilterValue = opt.id.uuidString
                                }
                                dismiss()
                            }
                        }
                    case .checkbox:
                        WorkspaceDropdownRow(
                            title: L10n.t("已勾选（是）", "Checked (Yes)"),
                            systemImage: "checkmark.square.fill",
                            iconColor: WorkspaceDesignTokens.completedColor,
                            isSelected: store.selectedFilterPropertyId == prop.id
                                && store.selectedFilterValue == "Yes",
                            accentColor: accentColor
                        ) {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                store.selectedFilterPropertyId = prop.id
                                store.selectedFilterValue = "Yes"
                            }
                            dismiss()
                        }
                        WorkspaceDropdownRow(
                            title: L10n.t("未勾选（否）", "Unchecked (No)"),
                            systemImage: "square",
                            isSelected: store.selectedFilterPropertyId == prop.id
                                && store.selectedFilterValue == "No",
                            accentColor: accentColor
                        ) {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                store.selectedFilterPropertyId = prop.id
                                store.selectedFilterValue = "No"
                            }
                            dismiss()
                        }
                    default:
                        EmptyView()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func databaseSortAndGroupMenu(database: WorkspaceDatabase) -> some View {
        let isSortedOrGrouped = store.sortKey != .manual
            || !store.sortAscending
            || (store.activeViewType == .list && store.groupByStageInList)
        let completedInDbCount = store.allItems.filter { $0.databaseId == database.id && $0.isCompleted }.count

        StudioHeaderMenuPill(
            systemName: "arrow.up.arrow.down",
            tooltip: store.sortKey == .manual
                ? L10n.t("排序与分组", "Sort & Group")
                : L10n.t("排序方式：\(store.sortKey.displayName)", "Sorted by \(store.sortKey.displayName)"),
            isActive: isSortedOrGrouped,
            showDot: isSortedOrGrouped,
            accentColor: accentColor,
            minMenuWidth: 215,
            maxMenuWidth: 270
        ) { dismiss in
            WorkspaceDropdownSectionHeader(L10n.t("排序方式", "Sort By"))
            ForEach(WorkspaceSortKey.allCases) { key in
                let activeKey = (store.sortKey == key)
                WorkspaceDropdownRow(
                    title: key.displayName,
                    trailingBadge: activeKey ? (store.sortAscending ? "↑" : "↓") : nil,
                    trailingBadgeColor: accentColor,
                    isSelected: activeKey,
                    accentColor: accentColor
                ) {
                    if store.sortKey == key {
                        store.sortAscending.toggle()
                    } else {
                        store.sortKey = key
                        store.sortAscending = true
                    }
                    dismiss()
                }
            }

            WorkspaceDropdownRow(
                title: store.sortAscending ? L10n.t("降序排列", "Sort Descending") : L10n.t("升序排列", "Sort Ascending"),
                systemImage: store.sortAscending ? "arrow.down" : "arrow.up",
                accentColor: accentColor
            ) {
                store.sortAscending.toggle()
                dismiss()
            }

            if store.activeViewType == .list {
                WorkspaceDropdownDivider()

                WorkspaceDropdownRow(
                    title: L10n.t("按阶段分组", "Group by Stage"),
                    systemImage: "square.stack.3d.up",
                    isSelected: store.groupByStageInList,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.groupByStageInList.toggle()
                    }
                    dismiss()
                }
            }

            if completedInDbCount > 0 {
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(
                    title: L10n.t("清除已完成", "Clear Completed"),
                    systemImage: "trash",
                    trailingBadge: "\(completedInDbCount)",
                    trailingBadgeColor: WorkspaceDesignTokens.overdueColor,
                    isDestructive: true,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.clearCompletedItems(inDatabase: database.id)
                    }
                    dismiss()
                }
            }
        }
    }

    // MARK: - Conditional 30pt Active-Filter Strip (Strictly Genuine Filters Only)

    @ViewBuilder
    private func activeFilterStrip(database: WorkspaceDatabase?) -> some View {
        let query = trimmedFilterQuery
        let hasPropFilter = (database != nil && store.selectedFilterPropertyId != nil)
        let isHidingCompleted = (database != nil && !store.showCompletedItems)

        let activeChipCount = (query.isEmpty ? 0 : 1)
            + (hasPropFilter ? 1 : 0)
            + (isHidingCompleted ? 1 : 0)

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(accentColor)

                if !query.isEmpty {
                    DismissibleFilterChip(
                        icon: "magnifyingglass",
                        label: L10n.t("“\(query)”", "\"\(query)\""),
                        tint: accentColor
                    ) {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.filterQuery = ""
                        }
                    }
                }

                if let database, store.selectedFilterPropertyId != nil {
                    DismissibleFilterChip(
                        icon: "tag.fill",
                        label: activePropertyFilterLabel(database: database),
                        tint: accentColor
                    ) {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.selectedFilterPropertyId = nil
                            store.selectedFilterValue = nil
                        }
                    }
                }

                if isHidingCompleted {
                    DismissibleFilterChip(
                        icon: "eye.slash",
                        label: L10n.t("已隐藏已完成项", "Hiding Completed"),
                        tint: .secondary,
                        isNeutral: true
                    ) {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.showCompletedItems = true
                        }
                    }
                }

                if activeChipCount >= 2 {
                    Button {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.filterQuery = ""
                            store.selectedFilterPropertyId = nil
                            store.selectedFilterValue = nil
                            store.showCompletedItems = true
                        }
                    } label: {
                        Text(L10n.t("重置全部", "Reset All"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(isResetFiltersHovered ? .primary : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(isResetFiltersHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { isResetFiltersHovered = $0 }
                    .workspacePointingHand()
                }
            }
            .padding(.horizontal, 18)
        }
        .frame(height: WorkspaceDesignTokens.filterStripHeight)
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
    }

    private func activePropertyFilterLabel(database: WorkspaceDatabase) -> String {
        guard let propId = store.selectedFilterPropertyId,
              let prop = database.properties.first(where: { $0.id == propId }) else {
            return store.selectedFilterValue ?? L10n.t("已筛选", "Filtered")
        }
        guard let val = store.selectedFilterValue, !val.isEmpty else {
            return prop.name
        }
        switch prop.type {
        case .select, .multiSelect:
            if let optionUUID = UUID(uuidString: val),
               let opt = prop.options.first(where: { $0.id == optionUUID }) {
                return L10n.t("\(prop.name)：\(opt.label)", "\(prop.name): \(opt.label)")
            }
            return L10n.t("\(prop.name)：\(val)", "\(prop.name): \(val)")
        case .checkbox:
            let lower = val.lowercased()
            if ["yes", "true", "1", "checked"].contains(lower) {
                return L10n.t("\(prop.name)：已勾选", "\(prop.name): Checked")
            }
            if ["no", "false", "0", "unchecked"].contains(lower) {
                return L10n.t("\(prop.name)：未勾选", "\(prop.name): Unchecked")
            }
            return L10n.t("\(prop.name)：\(val)", "\(prop.name): \(val)")
        default:
            return L10n.t("\(prop.name)：\(val)", "\(prop.name): \(val)")
        }
    }

    // MARK: - IME-Safe 28pt Search Field (Focus Ring + Esc Blur + Return/↓ Select First Result)

    private func focusFirstVisibleResultFromSearch() {
        if let first = store.visibleItemsForActiveDatabase().first {
            store.selectedItemId = first.id
        }
        #if canImport(AppKit)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }

    @ViewBuilder
    private func studioSearchField(placeholder: String) -> some View {
        let searchBorderColor: Color = {
            if isSearchFieldFocused {
                return accentColor
            }
            if !trimmedFilterQuery.isEmpty {
                return accentColor.opacity(0.45)
            }
            return WorkspaceDesignTokens.border(colorScheme)
        }()

        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isSearchFieldFocused ? accentColor : .secondary)

            WorkspaceCommitTextField(
                text: $store.filterQuery,
                placeholder: placeholder,
                font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                focusToken: store.searchFocusRequestToken,
                onFocusChange: { focused in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isSearchFieldFocused = focused
                    }
                },
                onMoveDown: {
                    focusFirstVisibleResultFromSearch()
                },
                onCancel: {
                    if !store.filterQuery.isEmpty {
                        store.filterQuery = ""
                    } else {
                        #if canImport(AppKit)
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        #endif
                    }
                },
                onSubmit: {
                    focusFirstVisibleResultFromSearch()
                }
            )
            .frame(maxWidth: .infinity)

            if !store.filterQuery.isEmpty {
                Button {
                    store.filterQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isSearchClearHovered ? .primary : .secondary)
                }
                .buttonStyle(.plain)
                .onHover { isSearchClearHovered = $0 }
                .workspacePointingHand()
                .help(L10n.t("清除搜索", "Clear search"))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: WorkspaceDesignTokens.controlHeight)
        .background(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .stroke(searchBorderColor, lineWidth: isSearchFieldFocused ? 1.25 : 0.9)
        )
        .help(L10n.t("搜索与筛选", "Search & Filter"))
    }

    // MARK: - Active Database Canvas

    @ViewBuilder
    private func activeDatabaseCanvas(database: WorkspaceDatabase) -> some View {
        switch store.activeViewType {
        case .list:
            DatabaseListView(
                store: store,
                database: database,
                compact: false,
                accentColor: WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme),
                availableNotes: availableNotes
            )
        case .board:
            KanbanBoardView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .table:
            DatabaseTableView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .calendar:
            DatabaseCalendarView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .gallery:
            DatabaseGalleryView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        }
    }

    private var missingDatabaseView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text(L10n.t("未选择数据库", "No Database Selected"))
                .font(.system(size: WorkspaceDesignTokens.sheetTitle, weight: .semibold))
            Text(L10n.t("创建一个新的多视图数据库，或从左侧文件栏中选择一个数据库。", "Create a new multi-view database or select one from the Files sidebar."))
                .font(WorkspaceDesignTokens.bodySecondaryFont())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button {
                if let created = store.createDatabase(
                    title: L10n.t("新建项目数据库", "New Project Database"),
                    icon: "tablecells",
                    colorHex: "#007AFF",
                    defaultView: .table
                ) {
                    store.selectDatabase(created.id, viewType: created.defaultViewType)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text(L10n.t("新建数据库", "Create New Database"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 8.5))
            .workspacePointingHand()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}
