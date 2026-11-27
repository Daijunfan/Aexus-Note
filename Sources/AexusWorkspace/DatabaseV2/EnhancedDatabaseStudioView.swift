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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.hasWorkspaceGlobalOverlays) private var hasWorkspaceGlobalOverlays

    @State private var showAddViewPopover = false
    @State private var newViewName = ""
    @State private var newViewType: DatabaseViewTypeV2 = .table
    @State private var renamingTabId: UUID? = nil
    @State private var renameTabDraft: String = ""
    @State private var showQuickNewItemPopover = false
    @State private var quickItemTitle = ""

    // Primary initializer (M5 Spec & Manager convention)
    public init(
        store: WorkspaceStore,
        databaseId: UUID? = nil,
        compact: Bool = false,
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#007AFF"),
        accentHex: String = "#007AFF",
        v2Controller: DatabaseV2Controller? = nil
    ) {
        self.store = store
        self._controller = ObservedObject(wrappedValue: v2Controller ?? DatabaseV2Controller.shared(for: store))
        self.explicitDatabaseId = databaseId
        self.compact = compact
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
    }

    // Convenience overload matching M6 (`workspaceStore:` & `isEmbedded:`)
    public init(
        databaseId: UUID? = nil,
        workspaceStore: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)] = [],
        isEmbedded: Bool = false,
        accentColor: Color = Color(wsHex: "#007AFF"),
        accentHex: String = "#007AFF",
        v2Controller: DatabaseV2Controller? = nil
    ) {
        self.init(
            store: workspaceStore,
            databaseId: databaseId,
            compact: isEmbedded,
            availableNotes: availableNotes,
            accentColor: accentColor,
            accentHex: accentHex,
            v2Controller: v2Controller
        )
    }

    private var resolvedDatabase: WorkspaceDatabase? {
        if let explicitDatabaseId {
            return store.databases.first(where: { $0.id == explicitDatabaseId })
        }
        return store.selectedDatabase ?? store.databases.first
    }

    public var body: some View {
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
        .onChange(of: store.databases.count) { _, _ in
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
        let total = store.allItems.filter { $0.databaseId == database.id }.count

        return VStack(spacing: 0) {
            if !compact {
                fullStudioIdentityHeader(database: database, visibleCount: queried.count, totalCount: total)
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

            activeViewCanvas(database: database, config: config)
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
                .font(WorkspaceDesignTokens.pageTitleFont())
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
                        Text("New")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: WorkspaceDesignTokens.controlHeight)
                    .background(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .popover(isPresented: $showQuickNewItemPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("New Record in \(database.title)")
                            .font(.system(size: 12.5, weight: .semibold))
                        TextField("Record title…", text: $quickItemTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                            .onSubmit {
                                createQuickRecord(in: database)
                            }
                        HStack {
                            Spacer()
                            Button("Create") {
                                createQuickRecord(in: database)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(12)
                }

                Menu {
                    let config = controller.config(for: database)
                    Button("Blank Record") {
                        _ = store.createItem(inDatabase: database.id, title: "Untitled")
                    }
                    if !config.templates.isEmpty {
                        Divider()
                        ForEach(config.templates) { tpl in
                            Button {
                                _ = controller.instantiateTemplate(tpl, in: database)
                            } label: {
                                Label(tpl.name, systemImage: tpl.icon)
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
                .fixedSize()
            }
            .clipShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
        }
        .padding(.horizontal, 18)
        .frame(height: WorkspaceDesignTokens.headerHeight)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private func createQuickRecord(in database: WorkspaceDatabase) {
        let trimmed = quickItemTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = store.createItem(inDatabase: database.id, title: trimmed.isEmpty ? "Untitled" : trimmed)
        quickItemTitle = ""
        showQuickNewItemPopover = false
    }

    // MARK: - Saved Multi-View Tabs Bar (Board, Table, Timeline, List, Calendar, Gallery + Custom Views)

    private func savedViewTabsBar(database: WorkspaceDatabase, config: DatabaseAdvancedConfig) -> some View {
        let tabs = config.viewTabs.isEmpty
            ? DatabaseAdvancedConfig.defaultSixViewTabs(defaultType: DatabaseViewTypeV2(database.defaultViewType))
            : config.viewTabs

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(tabs) { tab in
                    let isSelected = (config.activeViewTabId == tab.id) || (config.activeViewTabId == nil && config.activeViewType == tab.viewType)

                    if renamingTabId == tab.id {
                        TextField("View Name", text: $renameTabDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .frame(width: 110)
                            .onSubmit {
                                controller.renameViewTab(databaseId: database.id, tabId: tab.id, name: renameTabDraft)
                                renamingTabId = nil
                            }
                    } else {
                        Button {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                controller.selectViewTab(databaseId: database.id, tabId: tab.id)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab.viewType.systemImage)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                Text(tab.name)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? WorkspaceDesignTokens.cardBackground(colorScheme)
                                            : Color.clear
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? WorkspaceDesignTokens.border(colorScheme) : Color.clear,
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
                        .contextMenu {
                            Button("Rename View…") {
                                renameTabDraft = tab.name
                                renamingTabId = tab.id
                            }
                            Button("Duplicate View") {
                                controller.duplicateViewTab(databaseId: database.id, tabId: tab.id)
                            }
                            Menu("Switch Layout Type") {
                                ForEach(DatabaseViewTypeV2.allCases) { vt in
                                    Button {
                                        controller.selectViewTab(databaseId: database.id, tabId: tab.id)
                                        controller.updateConfig(for: database.id) { cfg in
                                            cfg.activeViewType = vt
                                        }
                                    } label: {
                                        Label(vt.displayName, systemImage: vt.systemImage)
                                    }
                                }
                            }
                            if tabs.count > 1 {
                                Divider()
                                Button("Delete View", role: .destructive) {
                                    controller.deleteViewTab(databaseId: database.id, tabId: tab.id)
                                }
                            }
                        }
                    }
                }

                // + Add Saved View Button
                Button {
                    newViewName = ""
                    newViewType = .timeline
                    showAddViewPopover = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("View")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .popover(isPresented: $showAddViewPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("New Saved Database View")
                            .font(.system(size: 13, weight: .semibold))
                        TextField("View Name (e.g. Sprint Timeline)", text: $newViewName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                        Picker("Layout", selection: $newViewType) {
                            ForEach(DatabaseViewTypeV2.allCases) { vt in
                                Label(vt.displayName, systemImage: vt.systemImage).tag(vt)
                            }
                        }
                        HStack {
                            Spacer()
                            Button("Create View") {
                                _ = controller.createViewTab(
                                    databaseId: database.id,
                                    name: newViewName.isEmpty ? newViewType.displayName : newViewName,
                                    viewType: newViewType
                                )
                                showAddViewPopover = false
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(14)
                    .frame(width: 280)
                }
            }
            .padding(.horizontal, compact ? 10 : 18)
            .padding(.vertical, 5)
        }
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    // MARK: - 6-View Canvas Router

    @ViewBuilder
    private func activeViewCanvas(database: WorkspaceDatabase, config: DatabaseAdvancedConfig) -> some View {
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
                accentColor: accentColor
            )

        case .board:
            KanbanBoardView(
                store: store,
                database: database,
                compact: compact,
                accentColor: accentColor
            )

        case .list:
            if config.groupBy.field.isEnabled || hasAdvancedQuery {
                DatabaseGroupedViewHost(
                    store: store,
                    controller: controller,
                    database: database,
                    layout: .list,
                    compact: compact,
                    accentColor: accentColor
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
                    accentColor: accentColor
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
                accentColor: accentColor
            )
        }
    }

    private var emptyDatabaseState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tablecells.badge.ellipsis")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Structured Database Selected")
                .font(.system(size: 16, weight: .semibold))
            Text("Create a multi-view database to organize tasks, research matrices, and timelines.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Button {
                if let created = store.createDatabase(title: "Project Tracker", icon: "tablecells", colorHex: "#007AFF", defaultView: .board) {
                    store.selectDatabase(created.id, viewType: .board)
                }
            } label: {
                Label("Create Database", systemImage: "plus")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
        }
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
                            Label("Full Page", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .workspacePointingHand()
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
                Text("Linked database not found")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(12)
            .background(WorkspaceDesignTokens.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}
