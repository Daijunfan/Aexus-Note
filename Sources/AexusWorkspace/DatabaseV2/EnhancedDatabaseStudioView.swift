import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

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
    @Namespace private var viewTabsNamespace

    @State private var showAddViewPopover = false
    @State private var newViewName = ""
    @State private var newViewType: DatabaseViewTypeV2 = .table
    @State private var renamingTabId: UUID?
    @State private var renameTabDraft = ""
    @State private var showQuickNewItemPopover = false
    @State private var quickItemTitle = ""
    @State private var hoveredTabId: UUID?

    public init(
        store: WorkspaceStore, databaseId: UUID? = nil, compact: Bool = false,
        availableNotes: [(id: UUID, title: String)] = [], accentColor: Color = Color(wsHex: "#007AFF"),
        accentHex: String = "#007AFF", uiZoomScale: CGFloat = 1.0, v2Controller: DatabaseV2Controller? = nil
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

    public init(
        databaseId: UUID? = nil, workspaceStore: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)] = [], isEmbedded: Bool = false,
        accentColor: Color = Color(wsHex: "#007AFF"), accentHex: String = "#007AFF",
        uiZoomScale: CGFloat = 1.0, v2Controller: DatabaseV2Controller? = nil
    ) {
        self.init(store: workspaceStore, databaseId: databaseId, compact: isEmbedded, availableNotes: availableNotes,
                  accentColor: accentColor, accentHex: accentHex, uiZoomScale: uiZoomScale, v2Controller: v2Controller)
    }

    private var z: CGFloat { min(1.4, max(0.8, uiZoomScale)) }
    private var resolvedDatabase: WorkspaceDatabase? {
        explicitDatabaseId.flatMap { id in store.databases.first { $0.id == id } } ?? store.selectedDatabase ?? store.databases.first
    }

    public var body: some View {
        Group { if let database = resolvedDatabase { studioContent(for: database) } else { emptyDatabaseState } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
            .onAppear { controller.reloadConfigs() }
            .onChange(of: explicitDatabaseId) { _, _ in controller.reloadConfigs() }
            .onChange(of: store.selectionMode) { _, _ in controller.reloadConfigs() }
            .onChange(of: store.databases) { _, _ in controller.reloadConfigs() }
            .sheet(item: Binding(
                get: { hasWorkspaceGlobalOverlays ? nil : store.inspectedItem },
                set: { if !hasWorkspaceGlobalOverlays { store.inspectedItem = $0 } }
            )) { ItemDetailSheet(store: store, itemId: $0.id, availableNotes: availableNotes, accentColor: accentColor) }
    }

    private func studioContent(for database: WorkspaceDatabase) -> some View {
        let config = controller.config(for: database), queried = controller.queriedItems(for: database)
        return VStack(spacing: 0) {
            if !compact {
                fullStudioIdentityHeader(database: database, visibleCount: queried.count,
                                         totalCount: store.allItems.lazy.filter { $0.databaseId == database.id }.count)
                hairline
            }
            savedViewTabsBar(database: database, config: config)
            hairline
            DatabaseFilterSortGroupBar(store: store, controller: controller, database: database, compact: compact, accentColor: accentColor)
            hairline
            activeViewCanvas(database: database, config: config, queried: queried).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func fullStudioIdentityHeader(database: WorkspaceDatabase, visibleCount: Int, totalCount: Int) -> some View {
        let dbTint = Color(wsHex: database.colorHex)
        let accentBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.pageBadgeCornerRadius, style: .continuous)
                    .fill(dbTint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                    .frame(width: WorkspaceDesignTokens.pageBadgeSize, height: WorkspaceDesignTokens.pageBadgeSize)
                Image(systemName: database.icon).font(.system(size: WorkspaceDesignTokens.pageBadgeSymbol, weight: .semibold)).foregroundStyle(dbTint)
            }
            Text(database.title).font(.system(size: round(17 * z), weight: .bold)).foregroundStyle(.primary).lineLimit(1)
            Text(visibleCount == totalCount ? "\(totalCount)" : "\(visibleCount)/\(totalCount)")
                .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .semibold, design: .rounded))
                .monospacedDigit().foregroundStyle(dbTint).padding(.horizontal, 7.5).frame(height: 22)
                .background(dbTint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
            Spacer()
            HStack(spacing: 1) {
                Button {
                    let cfg = controller.config(for: database)
                    if let id = cfg.defaultTemplateId, let tpl = cfg.templates.first(where: { $0.id == id }) {
                        _ = controller.instantiateTemplate(tpl, in: database)
                    } else { showQuickNewItemPopover = true }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 11.5, weight: .bold))
                        Text(L10n.t("新建", "New")).font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white).padding(.horizontal, 11).frame(height: WorkspaceDesignTokens.controlHeight).background(accentBlue)
                }
                .buttonStyle(.plain).workspacePointingHand()
                .help(L10n.t("在「\(database.title)」中新建记录", "Create a new record in \"\(database.title)\""))
                .popover(isPresented: $showQuickNewItemPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("在「\(database.title)」中新建记录", "New Record in \(database.title)")).font(.system(size: 12.5, weight: .semibold))
                        TextField(L10n.t("记录标题…", "Record title…"), text: $quickItemTitle).textFieldStyle(.roundedBorder).frame(width: 240)
                            .onSubmit { createQuickRecord(in: database) }
                        HStack { Spacer(); primaryPopoverButton(L10n.t("创建", "Create")) { createQuickRecord(in: database) } }
                    }.padding(12)
                }
                WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 200, maxMenuWidth: 260) { isOpen in
                    Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .frame(width: 22, height: WorkspaceDesignTokens.controlHeight).background(accentBlue.opacity(0.9))
                } content: { dismiss in
                    let cfg = controller.config(for: database)
                    WorkspaceDropdownRow(title: L10n.t("空白记录", "Blank Record"), systemImage: "doc", accentColor: accentColor) {
                        _ = store.createItem(inDatabase: database.id, title: L10n.t("无标题", "Untitled"))
                        dismiss()
                    }
                    if !cfg.templates.isEmpty {
                        WorkspaceDropdownDivider()
                        WorkspaceDropdownSectionHeader(L10n.t("行模板", "Row Templates"))
                        ForEach(cfg.templates) { tpl in
                            WorkspaceDropdownRow(title: tpl.localizedDisplayName, systemImage: tpl.icon, accentColor: accentColor) {
                                _ = controller.instantiateTemplate(tpl, in: database)
                                dismiss()
                            }
                        }
                    }
                }
                .fixedSize()
                .help(L10n.t("从模板或空白创建记录", "Create a blank record or from a template"))
            }
            .clipShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
        }
        .padding(.horizontal, 18).frame(height: WorkspaceDesignTokens.headerHeight)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private func primaryPopoverButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 5)
                .background(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5)).aexusPointingHand()
    }

    private func createQuickRecord(in database: WorkspaceDatabase) {
        let trimmed = quickItemTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = store.createItem(inDatabase: database.id, title: trimmed.isEmpty ? L10n.t("无标题", "Untitled") : trimmed)
        quickItemTitle = ""; showQuickNewItemPopover = false
    }

    private func savedViewTabsBar(database: WorkspaceDatabase, config: DatabaseAdvancedConfig) -> some View {
        let tabs = config.viewTabs.isEmpty ? DatabaseAdvancedConfig.defaultSixViewTabs(defaultType: DatabaseViewTypeV2(database.defaultViewType)) : config.viewTabs
        let selectedTabID = config.activeViewTabId ?? tabs.first { $0.viewType == config.activeViewType }?.id
        return ScrollViewReader { proxy in
            savedViewTabsScrollView(database: database, tabs: tabs, selectedTabID: selectedTabID)
                .task(id: selectedTabID) { await Task.yield(); if !Task.isCancelled, let selectedTabID { proxy.scrollTo(selectedTabID) } }
                .background {
                    GeometryReader { geo in
                        Color.clear.onChange(of: geo.size.width) { prev, w in if w < prev, let selectedTabID { proxy.scrollTo(selectedTabID) } }
                    }
                }
        }
    }

    private func savedViewTabsScrollView(database: WorkspaceDatabase, tabs: [SavedDatabaseViewTab], selectedTabID: UUID?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(tabs) { savedViewTabItem(database: database, tab: $0, tabsCount: tabs.count, isSelected: selectedTabID == $0.id) }
                Button { newViewName = ""; newViewType = .timeline; showAddViewPopover = true } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "plus").font(.system(size: 10.5, weight: .bold))
                        Text(L10n.t("视图", "View")).font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary).padding(.horizontal, 9).frame(height: 27)
                    .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7)).workspacePointingHand()
                .help(L10n.t("新建自定义数据库视图", "Create a new custom database view"))
                .popover(isPresented: $showAddViewPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.t("新建自定义数据库视图", "New Saved Database View")).font(.system(size: 13, weight: .semibold))
                        TextField(L10n.t("视图名称（如 迭代时间轴）", "View Name (e.g. Sprint Timeline)"), text: $newViewName).textFieldStyle(.roundedBorder).font(.system(size: 12))
                        Picker(L10n.t("布局", "Layout"), selection: $newViewType) {
                            ForEach(DatabaseViewTypeV2.allCases) { Label($0.localizedDisplayName, systemImage: $0.systemImage).tag($0) }
                        }
                        HStack {
                            Spacer()
                            primaryPopoverButton(L10n.t("创建视图", "Create View")) {
                                _ = controller.createViewTab(databaseId: database.id, name: newViewName.isEmpty ? newViewType.localizedDisplayName : newViewName, viewType: newViewType)
                                showAddViewPopover = false
                            }
                        }
                    }.padding(14).frame(width: 280)
                }
            }
            .padding(.horizontal, compact ? 10 : 18).padding(.vertical, 6)
        }
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    @ViewBuilder
    private func savedViewTabItem(database: WorkspaceDatabase, tab: SavedDatabaseViewTab, tabsCount: Int, isSelected: Bool) -> some View {
        let isHovered = hoveredTabId == tab.id
        if renamingTabId == tab.id {
            HStack(spacing: 5.5) {
                Image(systemName: tab.viewType.systemImage).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accentColor)
                AexusStyledInlineRenameField(
                    initialText: renameTabDraft.isEmpty ? tab.localizedDisplayName : renameTabDraft, placeholder: L10n.t("视图名称", "View Name"),
                    fontSize: 12, fontWeight: .medium, accentColor: accentColor, fillColor: WorkspaceDesignTokens.cardBackground(colorScheme), height: 22,
                    onCommit: { newName, _ in
                        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { controller.renameViewTab(databaseId: database.id, tabId: tab.id, name: trimmed) }
                        if renamingTabId == tab.id { renamingTabId = nil }
                    },
                    onCancel: { _ in if renamingTabId == tab.id { renamingTabId = nil } }
                ).frame(width: 112)
            }.padding(.horizontal, 6).frame(height: 29).id(tab.id)
        } else {
            Button { withAnimation(AexusMotion.snappySpring) { controller.selectViewTab(databaseId: database.id, tabId: tab.id) } } label: {
                HStack(spacing: 5.5) {
                    Image(systemName: tab.viewType.systemImage).font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? accentColor : (isHovered ? .primary : .secondary))
                    Text(tab.localizedDisplayName).font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : (isHovered ? .primary : .secondary)).lineLimit(1)
                }
                .padding(.horizontal, 11).frame(height: 29)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(WorkspaceDesignTokens.cardBackground(colorScheme))
                            .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8))
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06), radius: 3, y: 1)
                            .matchedGeometryEffect(id: "dbSavedViewTabSlider", in: viewTabsNamespace)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(WorkspaceDesignTokens.hoverFill(colorScheme))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7.5)).workspacePointingHand()
            .onHover { hovering in withAnimation(AexusMotion.microHover) { if hovering { hoveredTabId = tab.id } else if hoveredTabId == tab.id { hoveredTabId = nil } } }
            .contextMenu {
                Button(L10n.t("重命名视图…", "Rename View…")) { renameTabDraft = tab.localizedDisplayName; renamingTabId = tab.id }
                Button(L10n.t("复制视图", "Duplicate View")) { controller.duplicateViewTab(databaseId: database.id, tabId: tab.id) }
                Menu(L10n.t("切换布局类型", "Switch Layout Type")) {
                    ForEach(DatabaseViewTypeV2.allCases) { vt in
                        Button {
                            controller.selectViewTab(databaseId: database.id, tabId: tab.id)
                            controller.updateConfig(for: database.id) { cfg in
                                if let idx = cfg.viewTabs.firstIndex(where: { $0.id == tab.id }) { cfg.viewTabs[idx].viewType = vt }
                                cfg.activeViewType = vt
                            }
                            if let legacy = vt.legacyViewType, store.selectedDatabase?.id == database.id { store.activeViewType = legacy }
                        } label: { Label(vt.localizedDisplayName, systemImage: vt.systemImage) }
                    }
                }
                if tabsCount > 1 {
                    Divider()
                    Button(L10n.t("删除视图", "Delete View"), role: .destructive) { controller.deleteViewTab(databaseId: database.id, tabId: tab.id) }
                }
            }
            .id(tab.id)
        }
    }

    @ViewBuilder
    private func activeViewCanvas(database: WorkspaceDatabase, config: DatabaseAdvancedConfig, queried: [WorkspaceItem]) -> some View {
        let hasAdvancedQuery = !config.filterGroup.isEmpty || !config.sortRules.isEmpty || config.groupBy.field.isEnabled
            || !config.formulas.isEmpty || !config.relations.isEmpty || !config.rollups.isEmpty
            || !(controller.searchQueryByDatabaseId[database.id] ?? "").isEmpty
        switch config.activeViewType {
        case .timeline: DatabaseTimelineView(store: store, controller: controller, database: database, compact: compact, accentColor: accentColor)
        case .table: DatabaseGroupedViewHost(store: store, controller: controller, database: database, layout: .table, compact: compact, accentColor: accentColor, queriedItems: queried)
        case .board: KanbanBoardView(store: store, database: database, compact: compact, accentColor: accentColor, queriedItems: queried)
        case .list:
            if config.groupBy.field.isEnabled || hasAdvancedQuery {
                DatabaseGroupedViewHost(store: store, controller: controller, database: database, layout: .list, compact: compact, accentColor: accentColor, queriedItems: queried)
            } else {
                DatabaseListView(store: store, database: database, compact: compact, accentColor: accentColor, availableNotes: availableNotes)
            }
        case .gallery:
            if config.groupBy.field.isEnabled || hasAdvancedQuery {
                DatabaseGroupedViewHost(store: store, controller: controller, database: database, layout: .gallery, compact: compact, accentColor: accentColor, queriedItems: queried)
            } else {
                DatabaseGalleryView(store: store, database: database, compact: compact, accentColor: accentColor)
            }
        case .calendar: DatabaseCalendarView(store: store, database: database, compact: compact, accentColor: accentColor, queriedItems: queried)
        }
    }

    private var emptyDatabaseState: some View {
        let accentBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        return VStack(spacing: 14) {
            ZStack {
                Circle().fill(accentColor.opacity(0.10)).frame(width: 72, height: 72)
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(accentColor.opacity(0.15)).frame(width: 54, height: 54)
                Image(systemName: "tablecells.badge.ellipsis").font(.system(size: 25, weight: .semibold)).foregroundStyle(accentColor)
            }
            VStack(spacing: 5) {
                Text(L10n.t("未选择结构化数据库", "No Structured Database Selected")).font(.system(size: 17 * z, weight: .bold)).foregroundStyle(.primary)
                Text(L10n.t("创建一个支持看板、表格、时间轴、列表、日历与画廊的 6 视图数据库，高效组织项目与研究矩阵。", "Create a 6-view database supporting Board, Table, Timeline, List, Calendar, and Gallery views to organize projects and research matrices."))
                    .font(.system(size: 13 * z)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            }
            Button {
                if let created = store.createDatabase(title: L10n.t("项目追踪", "Project Tracker"), icon: "tablecells", colorHex: "#007AFF", defaultView: .board) {
                    store.selectDatabase(created.id, viewType: .board)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 12 * z, weight: .bold))
                    Text(L10n.t("新建 6 视图数据库", "New 6-View Database")).font(.system(size: 13 * z, weight: .semibold))
                }
                .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 8.5)
                .background(accentBlue, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: accentBlue.opacity(0.26), radius: 8, y: 3)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 9)).aexusPointingHand().padding(.top, 2)
        }
        .padding(36)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(WorkspaceDesignTokens.cardBackground(colorScheme))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.06), radius: 16, y: 6))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.85))
        .padding(32)
    }

    private var hairline: some View { Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(height: 0.5) }
}

public struct InlineDatabaseEmbedView: View {
    @ObservedObject public var store: WorkspaceStore
    public let databaseId: UUID
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let maxHeight: CGFloat
    public let maxAvailableWidth: CGFloat?
    public var onOpenFullScreen: ((UUID) -> Void)?
    public var onDeleteBlock: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isEditingTitle = false
    @State private var titleDraft = ""
    @State private var isTitleHovered = false
    @State private var showQuickNewPopover = false
    @State private var quickNewTitle = ""
    @State private var isNewButtonHovered = false
    @State private var isMoreHovered = false
    @State private var isDeleteHovered = false
    @State private var showDeleteConfirmation = false
    @State private var persistedHeight: CGFloat
    @State private var persistedWidth: CGFloat?
    @State private var measuredContainerWidth: CGFloat = 920
    @State private var dragDeltaHeight: CGFloat = 0
    @State private var dragDeltaWidth: CGFloat = 0
    @State private var activeResizeAxis: InlineResizeAxis? = nil
    @State private var hoveredResizeAxis: InlineResizeAxis? = nil
    @State private var activeCursorKind: InlineResizeAxis? = nil

    private static let minInlineHeight: CGFloat = 240
    private static let maxInlineHeight: CGFloat = 920
    private static let minInlineWidth: CGFloat = 460

    public init(store: WorkspaceStore, databaseId: UUID, availableNotes: [(id: UUID, title: String)] = [],
                accentColor: Color = Color(wsHex: "#007AFF"), maxHeight: CGFloat = 440,
                maxAvailableWidth: CGFloat? = nil, onOpenFullScreen: ((UUID) -> Void)? = nil,
                onDeleteBlock: (() -> Void)? = nil) {
        self.store = store; self.databaseId = databaseId; self.availableNotes = availableNotes
        self.accentColor = accentColor; self.maxHeight = maxHeight; self.maxAvailableWidth = maxAvailableWidth
        self.onOpenFullScreen = onOpenFullScreen; self.onDeleteBlock = onDeleteBlock
        let fallback = Self.clampedHeight(maxHeight)
        let savedH = UserDefaults.standard.object(forKey: Self.heightDefaultsKey(for: databaseId)) as? Double
        _persistedHeight = State(initialValue: savedH.map { Self.clampedHeight(CGFloat($0)) } ?? fallback)
        let savedW = UserDefaults.standard.object(forKey: Self.widthDefaultsKey(for: databaseId)) as? Double
        _persistedWidth = State(initialValue: savedW.map { CGFloat($0) })
    }

    private static func heightDefaultsKey(for databaseId: UUID) -> String { "aexus.inlineDbHeight.\(databaseId.uuidString)" }
    private static func widthDefaultsKey(for databaseId: UUID) -> String { "aexus.inlineDbWidth.\(databaseId.uuidString)" }
    private static func clampedHeight(_ value: CGFloat) -> CGFloat { min(maxInlineHeight, max(minInlineHeight, value)) }

    private var upperWidthBound: CGFloat {
        let bound = maxAvailableWidth ?? measuredContainerWidth
        return max(Self.minInlineWidth, bound)
    }

    private func clampedWidth(_ value: CGFloat) -> CGFloat {
        min(upperWidthBound, max(Self.minInlineWidth, value))
    }

    private var defaultClampedHeight: CGFloat { Self.clampedHeight(maxHeight) }
    private var effectiveHeight: CGFloat { Self.clampedHeight(persistedHeight + dragDeltaHeight) }
    private var baseWidth: CGFloat { persistedWidth.map { clampedWidth($0) } ?? upperWidthBound }
    private var effectiveWidth: CGFloat { clampedWidth(baseWidth + dragDeltaWidth) }
    private var resolvedAccent: Color { WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme) }

    public var body: some View {
        Group {
            if let database = store.databases.first(where: { $0.id == databaseId }) {
                ZStack(alignment: .center) {
                    VStack(spacing: 0) {
                        embedHeader(for: database)
                        Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(height: 0.5)
                        EnhancedDatabaseStudioView(store: store, databaseId: database.id, compact: true, availableNotes: availableNotes, accentColor: accentColor)
                            .frame(height: effectiveHeight)
                        Rectangle().fill(WorkspaceDesignTokens.hairline(colorScheme)).frame(height: 0.5)
                        resizeHandleBar
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                activeResizeAxis != nil ? resolvedAccent.opacity(0.65) : WorkspaceDesignTokens.border(colorScheme),
                                lineWidth: activeResizeAxis != nil ? 1.25 : 0.85
                            )
                    )
                    .overlay(alignment: .leading) { horizontalEdgeHandle(isTrailing: false) }
                    .overlay(alignment: .trailing) { horizontalEdgeHandle(isTrailing: true) }
                    .overlay(alignment: .bottomTrailing) { bottomRightCornerHandle }
                    .frame(width: effectiveWidth)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { if geo.size.width > 100 { measuredContainerWidth = geo.size.width } }
                        .onChange(of: geo.size.width) { _, w in if w > 100 { measuredContainerWidth = w } }
                })
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                    Text(L10n.t("未找到关联数据库", "Linked Database Not Found")).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(12).background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .onChange(of: databaseId) { _, newId in
            isEditingTitle = false
            dragDeltaHeight = 0
            dragDeltaWidth = 0
            let savedH = UserDefaults.standard.object(forKey: Self.heightDefaultsKey(for: newId)) as? Double
            persistedHeight = savedH.map { Self.clampedHeight(CGFloat($0)) } ?? defaultClampedHeight
            let savedW = UserDefaults.standard.object(forKey: Self.widthDefaultsKey(for: newId)) as? Double
            persistedWidth = savedW.map { CGFloat($0) }
        }
        .onDisappear {
            releaseResizeCursor()
        }
        .alert(
            L10n.t("删除内嵌数据库？", "Delete Inline Database?"),
            isPresented: $showDeleteConfirmation
        ) {
            Button(L10n.t("删除", "Delete"), role: .destructive) {
                performDeleteBlock()
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: {
            let dbTitle = store.databases.first(where: { $0.id == databaseId })?.title ?? L10n.t("此数据库", "this database")
            let count = store.items(forDatabase: databaseId, applyCurrentFilters: false).count
            Text(L10n.t(
                "将从此页面中删除数据库「\(dbTitle)」（包含 \(count) 条记录），此操作无法撤销。",
                "This will delete \"\(dbTitle)\" (\(count) \(count == 1 ? "record" : "records")) from this page. This cannot be undone."
            ))
        }
    }

    private func embedHeader(for database: WorkspaceDatabase) -> some View {
        let dbTint = Color(wsHex: database.colorHex)
        let recordCount = store.items(forDatabase: database.id, applyCurrentFilters: false).count
        return HStack(spacing: 8) {
            Image(systemName: database.icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(dbTint)

            if isEditingTitle {
                AexusStyledInlineRenameField(
                    initialText: titleDraft.isEmpty ? database.title : titleDraft,
                    placeholder: L10n.t("数据库名称", "Database Title"),
                    fontSize: 13.5,
                    fontWeight: .semibold,
                    accentColor: resolvedAccent,
                    fillColor: WorkspaceDesignTokens.cardBackground(colorScheme),
                    height: 24,
                    onCommit: { newTitle, _ in
                        commitTitleRename(newTitle, for: database)
                    },
                    onCancel: { _ in
                        isEditingTitle = false
                    }
                )
                .frame(minWidth: 120, maxWidth: 260)
            } else {
                Button {
                    titleDraft = database.title
                    isEditingTitle = true
                } label: {
                    Text(database.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isTitleHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isTitleHovered = $0 }
                .workspacePointingHand()
                .help(L10n.t("点击重命名数据库", "Click to rename database"))
            }

            Text("\(recordCount)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(dbTint)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 1.5)
                .background(dbTint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())

            Spacer(minLength: 8)

            Button {
                quickNewTitle = ""
                showQuickNewPopover = true
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "plus").font(.system(size: 10.5, weight: .bold))
                    Text(L10n.t("新建", "New")).font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(
                    resolvedAccent.opacity(isNewButtonHovered ? 0.88 : 1.0),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
            .onHover { isNewButtonHovered = $0 }
            .workspacePointingHand()
            .help(L10n.t("在「\(database.title)」中新建记录", "Create a new record in \"\(database.title)\""))
            .popover(isPresented: $showQuickNewPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("在「\(database.title)」中新建记录", "New Record in \(database.title)"))
                        .font(.system(size: 12.5, weight: .semibold))
                    TextField(L10n.t("记录标题…", "Record title…"), text: $quickNewTitle)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                        .onSubmit { createQuickRecord(in: database) }
                    HStack {
                        Spacer()
                        Button { createQuickRecord(in: database) } label: {
                            Text(L10n.t("创建", "Create"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(resolvedAccent, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5))
                        .aexusPointingHand()
                    }
                }
                .padding(12)
            }

            WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 196, maxMenuWidth: 240) { isOpen in
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isOpen || isMoreHovered ? .primary : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill((isOpen || isMoreHovered) ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear)
                    )
                    .contentShape(Rectangle())
                    .onHover { isMoreHovered = $0 }
            } content: { dismiss in
                WorkspaceDropdownRow(
                    title: L10n.t("重命名数据库", "Rename Database"),
                    systemImage: "pencil",
                    accentColor: resolvedAccent
                ) {
                    dismiss()
                    titleDraft = database.title
                    isEditingTitle = true
                }
                WorkspaceDropdownRow(
                    title: L10n.t("重置尺寸", "Reset Size"),
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    accentColor: resolvedAccent
                ) {
                    dismiss()
                    resetSize()
                }
                if let onOpenFullScreen {
                    WorkspaceDropdownDivider()
                    WorkspaceDropdownRow(
                        title: L10n.t("全屏查看", "Open Full Screen"),
                        systemImage: "arrow.up.left.and.arrow.down.right",
                        accentColor: resolvedAccent
                    ) {
                        dismiss()
                        onOpenFullScreen(database.id)
                    }
                }
                if onDeleteBlock != nil {
                    WorkspaceDropdownDivider()
                    WorkspaceDropdownRow(
                        title: L10n.t("删除数据库", "Delete Database"),
                        systemImage: "trash",
                        isDestructive: true,
                        accentColor: resolvedAccent
                    ) {
                        dismiss()
                        requestDeleteBlock(recordCount: recordCount)
                    }
                }
            }
            .fixedSize()
            .help(L10n.t("更多操作", "More actions"))

            if onDeleteBlock != nil {
                Button {
                    requestDeleteBlock(recordCount: recordCount)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isDeleteHovered ? Color.red : Color.secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isDeleteHovered ? Color.red.opacity(colorScheme == .dark ? 0.16 : 0.10) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6))
                .aexusPointingHand()
                .onHover { isDeleteHovered = $0 }
                .help(L10n.t("删除此数据库", "Delete this database"))
                .accessibilityLabel(L10n.t("删除数据库", "Delete Database"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private var resizeHandleBar: some View {
        let isActive = hoveredResizeAxis == .vertical || activeResizeAxis == .vertical
        return HStack {
            Spacer()
            Capsule()
                .fill(isActive ? resolvedAccent.opacity(0.85) : Color.secondary.opacity(0.32))
                .frame(width: isActive ? 54 : 38, height: 4)
                .animation(AexusMotion.microHover, value: isActive)
            Spacer()
        }
        .frame(height: 14)
        .background(isActive ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.panelBackground(colorScheme))
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredResizeAxis = hovering ? .vertical : (hoveredResizeAxis == .vertical ? nil : hoveredResizeAxis)
            syncResizeCursor()
        }
        .onTapGesture(count: 2) { resetSize() }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    activeResizeAxis = .vertical
                    dragDeltaHeight = value.translation.height
                    syncResizeCursor()
                }
                .onEnded { value in
                    let finalHeight = Self.clampedHeight(persistedHeight + value.translation.height)
                    persistedHeight = finalHeight
                    dragDeltaHeight = 0
                    activeResizeAxis = nil
                    UserDefaults.standard.set(Double(finalHeight), forKey: Self.heightDefaultsKey(for: databaseId))
                    syncResizeCursor()
                }
        )
        .help(L10n.t("上下拖动调整高度，双击重置默认尺寸", "Drag vertically to resize height; double-click to reset"))
    }

    private func horizontalEdgeHandle(isTrailing: Bool) -> some View {
        let axis: InlineResizeAxis = .horizontal
        let isActive = activeResizeAxis == axis || hoveredResizeAxis == axis
        return ZStack {
            Color.clear
            Capsule()
                .fill(isActive ? resolvedAccent.opacity(0.85) : Color.clear)
                .frame(width: 3.5, height: isActive ? 44 : 26)
                .animation(AexusMotion.microHover, value: isActive)
        }
        .frame(width: 10)
        .padding(.vertical, 22)
        .contentShape(Rectangle())
        .offset(x: isTrailing ? 4 : -4)
        .onHover { hovering in
            hoveredResizeAxis = hovering ? axis : (hoveredResizeAxis == axis ? nil : hoveredResizeAxis)
            syncResizeCursor()
        }
        .onTapGesture(count: 2) { resetSize() }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    activeResizeAxis = axis
                    let signedDelta = isTrailing ? value.translation.width : -value.translation.width
                    dragDeltaWidth = signedDelta * 2
                    syncResizeCursor()
                }
                .onEnded { value in
                    let signedDelta = isTrailing ? value.translation.width : -value.translation.width
                    let finalWidth = clampedWidth(baseWidth + signedDelta * 2)
                    if finalWidth >= upperWidthBound - 6 {
                        persistedWidth = nil
                        UserDefaults.standard.removeObject(forKey: Self.widthDefaultsKey(for: databaseId))
                    } else {
                        persistedWidth = finalWidth
                        UserDefaults.standard.set(Double(finalWidth), forKey: Self.widthDefaultsKey(for: databaseId))
                    }
                    dragDeltaWidth = 0
                    activeResizeAxis = nil
                    syncResizeCursor()
                }
        )
        .help(L10n.t("左右拖动调整宽度，双击重置为铺满宽度", "Drag horizontally to resize width; double-click to reset"))
    }

    private var bottomRightCornerHandle: some View {
        let isActive = activeResizeAxis == .diagonal || hoveredResizeAxis == .diagonal
        return InlineDatabaseCornerGrip(isActive: isActive, accentColor: resolvedAccent)
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
            .onHover { hovering in
                hoveredResizeAxis = hovering ? .diagonal : (hoveredResizeAxis == .diagonal ? nil : hoveredResizeAxis)
                syncResizeCursor()
            }
            .onTapGesture(count: 2) { resetSize() }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        activeResizeAxis = .diagonal
                        dragDeltaWidth = value.translation.width * 2
                        dragDeltaHeight = value.translation.height
                        syncResizeCursor()
                    }
                    .onEnded { value in
                        let finalHeight = Self.clampedHeight(persistedHeight + value.translation.height)
                        let finalWidth = clampedWidth(baseWidth + value.translation.width * 2)
                        persistedHeight = finalHeight
                        UserDefaults.standard.set(Double(finalHeight), forKey: Self.heightDefaultsKey(for: databaseId))
                        if finalWidth >= upperWidthBound - 6 {
                            persistedWidth = nil
                            UserDefaults.standard.removeObject(forKey: Self.widthDefaultsKey(for: databaseId))
                        } else {
                            persistedWidth = finalWidth
                            UserDefaults.standard.set(Double(finalWidth), forKey: Self.widthDefaultsKey(for: databaseId))
                        }
                        dragDeltaWidth = 0
                        dragDeltaHeight = 0
                        activeResizeAxis = nil
                        syncResizeCursor()
                    }
            )
            .help(L10n.t("拖拽右下角同时调整宽度与高度，双击重置默认尺寸", "Drag corner to resize width & height together; double-click to reset"))
    }

    private func commitTitleRename(_ rawTitle: String, for database: WorkspaceDatabase) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != database.title {
            var updated = database
            updated.title = trimmed
            store.updateDatabase(updated)
        }
        isEditingTitle = false
    }

    private func createQuickRecord(in database: WorkspaceDatabase) {
        let trimmed = quickNewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = store.createItem(inDatabase: database.id, title: trimmed.isEmpty ? L10n.t("无标题", "Untitled") : trimmed)
        quickNewTitle = ""
        showQuickNewPopover = false
    }

    private func requestDeleteBlock(recordCount: Int) {
        if recordCount > 0 {
            showDeleteConfirmation = true
        } else {
            performDeleteBlock()
        }
    }

    private func performDeleteBlock() {
        UserDefaults.standard.removeObject(forKey: Self.heightDefaultsKey(for: databaseId))
        UserDefaults.standard.removeObject(forKey: Self.widthDefaultsKey(for: databaseId))
        onDeleteBlock?()
        store.deleteDatabase(id: databaseId)
    }

    private func resetSize() {
        withAnimation(AexusMotion.snappySpring) {
            persistedHeight = defaultClampedHeight
            persistedWidth = nil
            dragDeltaHeight = 0
            dragDeltaWidth = 0
        }
        UserDefaults.standard.removeObject(forKey: Self.heightDefaultsKey(for: databaseId))
        UserDefaults.standard.removeObject(forKey: Self.widthDefaultsKey(for: databaseId))
    }

    private func syncResizeCursor() {
        let target = activeResizeAxis ?? hoveredResizeAxis
        guard target != activeCursorKind else { return }
        #if canImport(AppKit)
        if activeCursorKind != nil { NSCursor.pop() }
        if let target {
            target.nsCursor.push()
        }
        activeCursorKind = target
        #endif
    }

    private func releaseResizeCursor() {
        #if canImport(AppKit)
        if activeCursorKind != nil {
            NSCursor.pop()
            activeCursorKind = nil
        }
        #endif
    }
}

// MARK: - Shared 2D Inline Database Resize Primitives

internal enum InlineResizeAxis: Equatable {
    case horizontal, vertical, diagonal

    #if canImport(AppKit)
    var nsCursor: NSCursor {
        switch self {
        case .horizontal: return .resizeLeftRight
        case .vertical: return .resizeUpDown
        case .diagonal: return Self.diagonalResizeCursor
        }
    }

    private static let diagonalResizeCursor: NSCursor = {
        if #available(macOS 15.0, *) {
            return NSCursor.frameResize(position: .bottomRight, directions: .all)
        }
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            let stroke = NSBezierPath()
            stroke.lineWidth = 2.0
            stroke.lineCapStyle = .round
            stroke.lineJoinStyle = .round
            // NW-SE diagonal double-arrow
            stroke.move(to: NSPoint(x: 4, y: 14))
            stroke.line(to: NSPoint(x: 14, y: 4))
            // Top-left arrowhead
            stroke.move(to: NSPoint(x: 4, y: 9.5))
            stroke.line(to: NSPoint(x: 4, y: 14))
            stroke.line(to: NSPoint(x: 8.5, y: 14))
            // Bottom-right arrowhead
            stroke.move(to: NSPoint(x: 14, y: 8.5))
            stroke.line(to: NSPoint(x: 14, y: 4))
            stroke.line(to: NSPoint(x: 9.5, y: 4))
            NSColor.white.setStroke()
            stroke.lineWidth = 3.4
            stroke.stroke()
            NSColor.black.setStroke()
            stroke.lineWidth = 1.6
            stroke.stroke()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: 9, y: 9))
    }()
    #endif
}

internal struct InlineDatabaseCornerGrip: View {
    let isActive: Bool
    let accentColor: Color

    var body: some View {
        Canvas { ctx, size in
            let color = isActive ? accentColor : Color.secondary.opacity(0.45)
            for offset in [4.0, 8.0, 12.0] {
                var p = Path()
                p.move(to: CGPoint(x: size.width - offset, y: size.height - 3))
                p.addLine(to: CGPoint(x: size.width - 3, y: size.height - offset))
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: isActive ? 1.5 : 1.15, lineCap: .round))
            }
        }
    }
}
