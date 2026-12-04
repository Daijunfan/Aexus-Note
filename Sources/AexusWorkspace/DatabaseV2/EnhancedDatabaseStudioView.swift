import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

/// Unified Notion-grade Multi-View Database V2 Studio hosting all 6 views
/// (`Board`, `Table`, `Timeline`, `List`, `Calendar`, `Gallery`), Saved Multi-View Tabs,
/// Compound Filter Tree, Multi-Level Sorts, Group-By Swimlanes, Formula 2.0 Columns,
/// Cross-Database Relations & Rollups, Row Templates, and CSV/Markdown Export.
public struct EnhancedDatabaseStudioView: View {
    @ObservedObject public var store: WorkspaceStore
    @ObservedObject private var controller: DatabaseV2Controller
    public let explicitDatabaseId: UUID?
    public let compact: Bool
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let accentHex: String
    public let uiZoomScale: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.hasWorkspaceGlobalOverlays) private var hasWorkspaceGlobalOverlays
    @ObservedObject private var l10n = AexusLocalization.shared
    @Namespace private var viewTabsNamespace

    @State private var showAddViewPopover = false
    @State private var newViewName = ""
    @State private var newViewType: DatabaseViewTypeV2 = .table
    @State private var renamingTabId: UUID? = nil
    @State private var renameTabDraft: String = ""
    @State private var showQuickNewItemPopover = false
    @State private var quickItemTitle = ""
    @State private var hoveredTabId: UUID? = nil

    // Primary initializer (M5 Spec & Manager convention)
    public init(
        store: WorkspaceStore,
        databaseId: UUID? = nil,
        compact: Bool = false,
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#007AFF"),
        accentHex: String = "#007AFF",
        uiZoomScale: CGFloat = 1.0,
        v2Controller: DatabaseV2Controller? = nil
    ) {
        self.store = store
        self._controller = ObservedObject(wrappedValue: v2Controller ?? DatabaseV2Controller.shared(for: store))
        self.explicitDatabaseId = databaseId
        self.compact = compact
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.uiZoomScale = min(1.4, max(0.8, uiZoomScale))
    }

    // Convenience overload matching M6 (`workspaceStore:` & `isEmbedded:`)
    public init(
        databaseId: UUID? = nil,
        workspaceStore: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)] = [],
        isEmbedded: Bool = false,
        accentColor: Color = Color(wsHex: "#007AFF"),
        accentHex: String = "#007AFF",
        uiZoomScale: CGFloat = 1.0,
        v2Controller: DatabaseV2Controller? = nil
    ) {
        self.init(
            store: workspaceStore,
            databaseId: databaseId,
            compact: isEmbedded,
            availableNotes: availableNotes,
            accentColor: accentColor,
            accentHex: accentHex,
            uiZoomScale: uiZoomScale,
            v2Controller: v2Controller
        )
    }

    private var z: CGFloat {
        min(1.4, max(0.8, uiZoomScale))
    }

    private var resolvedDatabase: WorkspaceDatabase? {
        if let explicitDatabaseId {
            return store.databases.first(where: { $0.id == explicitDatabaseId })
        }
        return store.selectedDatabase ?? store.databases.first
    }

    public var body: some View {
        let _ = l10n.language
        Group {
            if let database = resolvedDatabase {
                studioContent(for: database)
            } else {
                emptyDatabaseState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
        .onAppear {
            controller.reloadConfigs()
        }
        .onChange(of: explicitDatabaseId) { _, _ in
            controller.reloadConfigs()
        }
        .onChange(of: store.selectionMode) { _, _ in
            controller.reloadConfigs()
        }
        .onChange(of: store.databases) { _, _ in
            controller.reloadConfigs()
        }
        .sheet(
            item: Binding(
                get: { hasWorkspaceGlobalOverlays ? nil : store.inspectedItem },
                set: { if !hasWorkspaceGlobalOverlays { store.inspectedItem = $0 } }
            )
        ) { item in
            ItemDetailSheet(
                store: store,
                itemId: item.id,
                availableNotes: availableNotes,
                accentColor: accentColor
            )
        }
    }

    // MARK: - Main Database V2 Studio Content

    private func studioContent(for database: WorkspaceDatabase) -> some View {
        let config = controller.config(for: database)
        let queried = controller.queriedItems(for: database)

        return VStack(spacing: 0) {
            if !compact {
                fullStudioIdentityHeader(
                    database: database,
                    visibleCount: queried.count,
                    totalCount: store.allItems.lazy.filter { $0.databaseId == database.id }.count
                )
                hairline
            }

            savedViewTabsBar(database: database, config: config)
            hairline

            DatabaseFilterSortGroupBar(
                store: store,
                controller: controller,
                database: database,
                compact: compact,
                accentColor: accentColor
            )
            hairline

            activeViewCanvas(database: database, config: config, queried: queried)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Top Identity Header

    private func fullStudioIdentityHeader(
        database: WorkspaceDatabase,
        visibleCount: Int,
        totalCount: Int
    ) -> some View {
        let dbTint = Color(wsHex: database.colorHex)
        let countText = visibleCount == totalCount ? "\(totalCount)" : "\(visibleCount)/\(totalCount)"

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.pageBadgeCornerRadius, style: .continuous)
                    .fill(dbTint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                    .frame(width: WorkspaceDesignTokens.pageBadgeSize, height: WorkspaceDesignTokens.pageBadgeSize)
                Image(systemName: database.icon)
                    .font(.system(size: WorkspaceDesignTokens.pageBadgeSymbol, weight: .semibold))
                    .foregroundStyle(dbTint)
            }

            Text(database.title)
                .font(.system(size: round(17 * z), weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text(countText)
                .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(dbTint)
                .padding(.horizontal, 7.5)
                .frame(height: 22)
                .background(dbTint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())

            Spacer()

            // Primary + New Split Action Button
            HStack(spacing: 1) {
                Button {
                    let config = controller.config(for: database)
                    if let defaultTplId = config.defaultTemplateId,
                       let tpl = config.templates.first(where: { $0.id == defaultTplId }) {
                        _ = controller.instantiateTemplate(tpl, in: database)
                    } else {
                        showQuickNewItemPopover = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .bold))
                        Text(L10n.t("新建", "New"))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: WorkspaceDesignTokens.controlHeight)
                    .background(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .help(L10n.t("在「\(database.title)」中新建记录", "Create a new record in \"\(database.title)\""))
                .popover(isPresented: $showQuickNewItemPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("在「\(database.title)」中新建记录", "New Record in \(database.title)"))
                            .font(.system(size: 12.5, weight: .semibold))
                        TextField(L10n.t("记录标题…", "Record title…"), text: $quickItemTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                            .onSubmit {
                                createQuickRecord(in: database)
                            }
                        HStack {
                            Spacer()
                            Button {
                                createQuickRecord(in: database)
                            } label: {
                                Text(L10n.t("创建", "Create"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5))
                            .aexusPointingHand()
                        }
                    }
                    .padding(12)
                }

                Menu {
                    let config = controller.config(for: database)
                    Button(L10n.t("空白记录", "Blank Record")) {
                        _ = store.createItem(inDatabase: database.id, title: L10n.t("无标题", "Untitled"))
                    }
                    if !config.templates.isEmpty {
                        Divider()
                        ForEach(config.templates) { tpl in
                            Button {
                                _ = controller.instantiateTemplate(tpl, in: database)
                            } label: {
                                Label(tpl.localizedDisplayName, systemImage: tpl.icon)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: WorkspaceDesignTokens.controlHeight)
                        .background(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme).opacity(0.9))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .workspacePointingHand()
                .help(L10n.t("从模板或空白创建记录", "Create a blank record or from a template"))
            }
            .clipShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
        }
        .padding(.horizontal, 18)
        .frame(height: WorkspaceDesignTokens.headerHeight)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private func createQuickRecord(in database: WorkspaceDatabase) {
        let trimmed = quickItemTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = store.createItem(inDatabase: database.id, title: trimmed.isEmpty ? L10n.t("无标题", "Untitled") : trimmed)
        quickItemTitle = ""
        showQuickNewItemPopover = false
    }

    // MARK: - Saved Multi-View Tabs Bar (Board, Table, Timeline, List, Calendar, Gallery + Custom Views)

    private func savedViewTabsBar(database: WorkspaceDatabase, config: DatabaseAdvancedConfig) -> some View {
        let tabs = config.viewTabs.isEmpty
            ? DatabaseAdvancedConfig.defaultSixViewTabs(defaultType: DatabaseViewTypeV2(database.defaultViewType))
            : config.viewTabs
        let selectedTabID = config.activeViewTabId ?? tabs.first { $0.viewType == config.activeViewType }?.id

        return ScrollViewReader { proxy in
            savedViewTabsScrollView(database: database, tabs: tabs, selectedTabID: selectedTabID)
                .task(id: selectedTabID) {
                    await Task.yield()
                    if !Task.isCancelled, let selectedTabID { proxy.scrollTo(selectedTabID) }
                }
                .background {
                    GeometryReader { geometry in
                        Color.clear
                            .onChange(of: geometry.size.width) { previous, width in
                                if width < previous, let selectedTabID { proxy.scrollTo(selectedTabID) }
                            }
                    }
                }
        }
    }

    private func savedViewTabsScrollView(
        database: WorkspaceDatabase,
        tabs: [SavedDatabaseViewTab],
        selectedTabID: UUID?
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(tabs) { tab in
                    let isSelected = selectedTabID == tab.id
                    let isHovered = (hoveredTabId == tab.id)

                    if renamingTabId == tab.id {
                        HStack(spacing: 5.5) {
                            Image(systemName: tab.viewType.systemImage)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(accentColor)
                            AexusStyledInlineRenameField(
                                initialText: renameTabDraft.isEmpty ? tab.localizedDisplayName : renameTabDraft,
                                placeholder: L10n.t("视图名称", "View Name"),
                                fontSize: 12,
                                fontWeight: .medium,
                                accentColor: accentColor,
                                fillColor: WorkspaceDesignTokens.cardBackground(colorScheme),
                                height: 22,
                                onCommit: { newName, _ in
                                    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !trimmed.isEmpty {
                                        controller.renameViewTab(databaseId: database.id, tabId: tab.id, name: trimmed)
                                    }
                                    if renamingTabId == tab.id {
                                        renamingTabId = nil
                                    }
                                },
                                onCancel: { _ in
                                    if renamingTabId == tab.id {
                                        renamingTabId = nil
                                    }
                                }
                            )
                            .frame(width: 112)
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 29)
                        .id(tab.id)
                    } else {
                        Button {
                            withAnimation(AexusMotion.snappySpring) {
                                controller.selectViewTab(databaseId: database.id, tabId: tab.id)
                            }
                        } label: {
                            HStack(spacing: 5.5) {
                                Image(systemName: tab.viewType.systemImage)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? accentColor : (isHovered ? .primary : .secondary))
                                Text(tab.localizedDisplayName)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? .primary : (isHovered ? .primary : .secondary))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .frame(height: 29)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                        .fill(WorkspaceDesignTokens.cardBackground(colorScheme))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                                .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8)
                                        )
                                        .shadow(
                                            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06),
                                            radius: 3,
                                            y: 1
                                        )
                                        .matchedGeometryEffect(id: "dbSavedViewTabSlider", in: viewTabsNamespace)
                                } else if isHovered {
                                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                        .fill(WorkspaceDesignTokens.hoverFill(colorScheme))
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7.5))
                        .workspacePointingHand()
                        .onHover { hovering in
                            withAnimation(AexusMotion.microHover) {
                                if hovering { hoveredTabId = tab.id }
                                else if hoveredTabId == tab.id { hoveredTabId = nil }
                            }
                        }
                        .contextMenu {
                            Button(L10n.t("重命名视图…", "Rename View…")) {
                                renameTabDraft = tab.localizedDisplayName
                                renamingTabId = tab.id
                            }
                            Button(L10n.t("复制视图", "Duplicate View")) {
                                controller.duplicateViewTab(databaseId: database.id, tabId: tab.id)
                            }
                            Menu(L10n.t("切换布局类型", "Switch Layout Type")) {
                                ForEach(DatabaseViewTypeV2.allCases) { vt in
                                    Button {
                                        controller.selectViewTab(databaseId: database.id, tabId: tab.id)
                                        controller.updateConfig(for: database.id) { cfg in
                                            if let idx = cfg.viewTabs.firstIndex(where: { $0.id == tab.id }) {
                                                cfg.viewTabs[idx].viewType = vt
                                            }
                                            cfg.activeViewType = vt
                                        }
                                        if let legacy = vt.legacyViewType,
                                           store.selectedDatabase?.id == database.id {
                                            store.activeViewType = legacy
                                        }
                                    } label: {
                                        Label(vt.localizedDisplayName, systemImage: vt.systemImage)
                                    }
                                }
                            }
                            if tabs.count > 1 {
                                Divider()
                                Button(L10n.t("删除视图", "Delete View"), role: .destructive) {
                                    controller.deleteViewTab(databaseId: database.id, tabId: tab.id)
                                }
                            }
                        }
                        .id(tab.id)
                    }
                }

                // + Add Saved View Button
                Button {
                    newViewName = ""
                    newViewType = .timeline
                    showAddViewPopover = true
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(L10n.t("视图", "View"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7))
                .workspacePointingHand()
                .help(L10n.t("新建自定义数据库视图", "Create a new custom database view"))
                .popover(isPresented: $showAddViewPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.t("新建自定义数据库视图", "New Saved Database View"))
                            .font(.system(size: 13, weight: .semibold))
                        TextField(L10n.t("视图名称（如 迭代时间轴）", "View Name (e.g. Sprint Timeline)"), text: $newViewName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                        Picker(L10n.t("布局", "Layout"), selection: $newViewType) {
                            ForEach(DatabaseViewTypeV2.allCases) { vt in
                                Label(vt.localizedDisplayName, systemImage: vt.systemImage).tag(vt)
                            }
                        }
                        HStack {
                            Spacer()
                            Button {
                                _ = controller.createViewTab(
                                    databaseId: database.id,
                                    name: newViewName.isEmpty ? newViewType.localizedDisplayName : newViewName,
                                    viewType: newViewType
                                )
                                showAddViewPopover = false
                            } label: {
                                Text(L10n.t("创建视图", "Create View"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5))
                            .aexusPointingHand()
                        }
                    }
                    .padding(14)
                    .frame(width: 280)
                }
            }
            .padding(.horizontal, compact ? 10 : 18)
            .padding(.vertical, 6)
        }
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    // MARK: - 6-View Canvas Router

    @ViewBuilder
    private func activeViewCanvas(
        database: WorkspaceDatabase, config: DatabaseAdvancedConfig, queried: [WorkspaceItem]
    ) -> some View {
        let hasAdvancedQuery = !config.filterGroup.isEmpty
            || !config.sortRules.isEmpty
            || config.groupBy.field.isEnabled
            || !config.formulas.isEmpty
            || !config.relations.isEmpty
            || !config.rollups.isEmpty
            || !(controller.searchQueryByDatabaseId[database.id] ?? "").isEmpty

        switch config.activeViewType {
        case .timeline:
            DatabaseTimelineView(
                store: store,
                controller: controller,
                database: database,
                compact: compact,
                accentColor: accentColor
            )

        case .table:
            DatabaseGroupedViewHost(
                store: store,
                controller: controller,
                database: database,
                layout: .table,
                compact: compact,
                accentColor: accentColor,
                queriedItems: queried
            )

        case .board:
            KanbanBoardView(
                store: store,
                database: database,
                compact: compact,
                accentColor: accentColor,
                queriedItems: queried
            )

        case .list:
            if config.groupBy.field.isEnabled || hasAdvancedQuery {
                DatabaseGroupedViewHost(
                    store: store,
                    controller: controller,
                    database: database,
                    layout: .list,
                    compact: compact,
                    accentColor: accentColor,
                    queriedItems: queried
                )
            } else {
                DatabaseListView(
                    store: store,
                    database: database,
                    compact: compact,
                    accentColor: accentColor,
                    availableNotes: availableNotes
                )
            }

        case .gallery:
            if config.groupBy.field.isEnabled || hasAdvancedQuery {
                DatabaseGroupedViewHost(
                    store: store,
                    controller: controller,
                    database: database,
                    layout: .gallery,
                    compact: compact,
                    accentColor: accentColor,
                    queriedItems: queried
                )
            } else {
                DatabaseGalleryView(
                    store: store,
                    database: database,
                    compact: compact,
                    accentColor: accentColor
                )
            }

        case .calendar:
            DatabaseCalendarView(
                store: store,
                database: database,
                compact: compact,
                accentColor: accentColor,
                queriedItems: queried
            )
        }
    }

    private var emptyDatabaseState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.10))
                    .frame(width: 72, height: 72)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(accentColor.opacity(0.15))
                    .frame(width: 54, height: 54)
                Image(systemName: "tablecells.badge.ellipsis")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            VStack(spacing: 5) {
                Text(L10n.t("未选择结构化数据库", "No Structured Database Selected"))
                    .font(.system(size: 17 * z, weight: .bold))
                    .foregroundStyle(.primary)
                Text(L10n.t("创建一个支持看板、表格、时间轴、列表、日历与画廊的 6 视图数据库，高效组织项目与研究矩阵。", "Create a 6-view database supporting Board, Table, Timeline, List, Calendar, and Gallery views to organize projects and research matrices."))
                    .font(.system(size: 13 * z))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            Button {
                if let created = store.createDatabase(title: L10n.t("项目追踪", "Project Tracker"), icon: "tablecells", colorHex: "#007AFF", defaultView: .board) {
                    store.selectDatabase(created.id, viewType: .board)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 12 * z, weight: .bold))
                    Text(L10n.t("新建 6 视图数据库", "New 6-View Database"))
                        .font(.system(size: 13 * z, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8.5)
                .background(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme).opacity(0.26), radius: 8, y: 3)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 9))
            .aexusPointingHand()
            .padding(.top, 2)
        }
        .padding(36)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(WorkspaceDesignTokens.cardBackground(colorScheme))
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.06), radius: 16, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.85)
        )
        .padding(32)
    }

    private var hairline: some View {
        Rectangle()
            .fill(WorkspaceDesignTokens.hairline(colorScheme))
            .frame(height: 0.5)
    }
}

// MARK: - Inline Database Block Embed View (Drop-In Component for M4 `.inlineDatabase(UUID)`)

/// Compact, rounded card container embedding any `WorkspaceDatabase` with all 6 views
/// (`Board`, `Table`, `Timeline`, `List`, `Calendar`, `Gallery`) directly inside a Notion `BlockPage`.
public struct InlineDatabaseEmbedView: View {
    @ObservedObject public var store: WorkspaceStore
    public let databaseId: UUID
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let maxHeight: CGFloat
    public var onOpenFullScreen: ((UUID) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(
        store: WorkspaceStore,
        databaseId: UUID,
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#007AFF"),
        maxHeight: CGFloat = 440,
        onOpenFullScreen: ((UUID) -> Void)? = nil
    ) {
        self.store = store
        self.databaseId = databaseId
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.maxHeight = maxHeight
        self.onOpenFullScreen = onOpenFullScreen
    }

    private var database: WorkspaceDatabase? {
        store.databases.first(where: { $0.id == databaseId })
    }

    public var body: some View {
        let _ = l10n.language
        if let database {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: database.icon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color(wsHex: database.colorHex))
                    Text(database.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let onOpenFullScreen {
                        Button {
                            onOpenFullScreen(database.id)
                        } label: {
                            Label(L10n.t("全屏打开", "Open Full Screen"), systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .help(L10n.t("全屏打开此数据库", "Open this database in full screen"))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(WorkspaceDesignTokens.panelBackground(colorScheme))

                Rectangle()
                    .fill(WorkspaceDesignTokens.hairline(colorScheme))
                    .frame(height: 0.5)

                EnhancedDatabaseStudioView(
                    store: store,
                    databaseId: database.id,
                    compact: true,
                    availableNotes: availableNotes,
                    accentColor: accentColor
                )
                .frame(height: maxHeight)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.85)
            )
        } else {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Text(L10n.t("未找到关联数据库", "Linked Database Not Found"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(12)
            .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}
