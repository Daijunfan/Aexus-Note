import SwiftUI
import AexusCore

// MARK: - Notion-Style Hierarchical Sidebar Panel (`BlockWorkspaceSidebarPanel`)

public struct BlockWorkspaceSidebarPanel: View {
    @ObservedObject public var store: BlockWorkspaceStore
    @ObservedObject private var workspaceStore: WorkspaceStore
    public let uiZoomScale: CGFloat
    public let accentColor: Color
    public let onEnsureWorkspaceActive: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isFavoritesExpanded: Bool = true
    @State private var isPagesExpanded: Bool = true
    @State private var isDatabasesExpanded: Bool = true
    @State private var showInlineDatabasesInList: Bool = false
    @State private var renamingPageId: UUID? = nil
    @State private var renameDraft: String = ""

    public init(
        store: BlockWorkspaceStore,
        uiZoomScale: CGFloat = 1.0,
        accentColor: Color = Color(wsHex: "#E5A900"),
        onEnsureWorkspaceActive: (() -> Void)? = nil
    ) {
        self.store = store
        self._workspaceStore = ObservedObject(wrappedValue: store.workspaceStore)
        self.uiZoomScale = uiZoomScale
        self.accentColor = accentColor
        self.onEnsureWorkspaceActive = onEnsureWorkspaceActive
    }

    private var z: CGFloat {
        min(1.4, max(0.8, uiZoomScale))
    }

    private var compactZ: CGFloat {
        min(1.2, max(0.85, uiZoomScale))
    }

    private var trimmedFilter: String {
        store.sidebarFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredSearchPages: [BlockPage] {
        guard !trimmedFilter.isEmpty else { return [] }
        return store.pages.filter { page in
            page.localizedDisplayTitle.lowercased().contains(trimmedFilter)
                || page.displayTitle.lowercased().contains(trimmedFilter)
                || page.plainText.lowercased().contains(trimmedFilter)
        }
    }

    private var displayedDatabases: [WorkspaceDatabase] {
        let base = showInlineDatabasesInList ? store.allDatabases : store.standaloneDatabases
        guard !trimmedFilter.isEmpty else { return base }
        return base.filter { $0.title.lowercased().contains(trimmedFilter) }
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            panelHeader
            BlockWorkspaceHairline(.horizontal)

            searchFilterBar
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 14 * min(1.2, z)) {
                    quickNavigationSection

                    if trimmedFilter.isEmpty {
                        if !store.favoritePages.isEmpty {
                            BlockWorkspaceHairline(.horizontal)
                                .padding(.horizontal, 4)
                            favoritesSection
                        }

                        BlockWorkspaceHairline(.horizontal)
                            .padding(.horizontal, 4)

                        workspacePagesTreeSection
                    } else {
                        BlockWorkspaceHairline(.horizontal)
                            .padding(.horizontal, 4)
                        filteredPagesFlatSection
                    }

                    BlockWorkspaceHairline(.horizontal)
                        .padding(.horizontal, 4)

                    structuredDatabasesSection
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }

            BlockWorkspaceHairline(.horizontal)
            bottomUtilityBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BlockWorkspaceTheme.sidebarSurface(colorScheme))
        .onAppear {
            store.bootstrapIfNeeded()
        }
    }

    // MARK: 1. Panel Header

    private var panelHeader: some View {
        HStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 13.5 * compactZ, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(L10n.t("页面与数据库", "Pages & Databases"))
                    .font(.system(size: 14 * compactZ, weight: .bold))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
            }

            Spacer(minLength: 4)

            Button {
                activateWorkspace()
                store.importMarkdownFromDisk()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 14 * min(1.15, z), weight: .medium))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("导入本地 Markdown (.md) 为块级页面", "Import Local Markdown (.md) as Block Page"))

            Button {
                activateWorkspace()
                store.templateTargetPageId = nil
                store.isTemplateGalleryPresented = true
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 14 * min(1.15, z), weight: .medium))
                    .foregroundStyle(Color(wsHex: "#E5A900"))
                    .frame(width: 28, height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("打开 Notion 模板中心", "Open Template Gallery"))

            Button {
                activateWorkspace()
                _ = store.createStructuredDatabase(title: L10n.t("新建结构化数据库", "New Structured Database"), selectImmediately: true)
            } label: {
                Image(systemName: "tablecells.badge.ellipsis")
                    .font(.system(size: 14 * min(1.15, z), weight: .medium))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("新建 6 视图结构化数据库", "New 6-View Structured Database"))

            Button {
                activateWorkspace()
                _ = store.createPage(title: L10n.t("无标题页面", "Untitled Page"), icon: "doc.richtext", coverStyle: BlockWorkspaceCoverPreset.paper.rawValue)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15.5 * min(1.15, z), weight: .semibold))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("新建空白块级页面", "New Blank Block Page"))
        }
        .padding(.horizontal, 14)
        .frame(height: round(54 * min(1.2, z)))
    }

    private var searchFilterBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12 * min(1.15, z)))
                .foregroundStyle(BlockWorkspaceTheme.secondaryText)
            TextField(L10n.t("快速检索页面、块内容或数据库…", "Search pages, blocks, or databases…"), text: $store.sidebarFilterText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5 * min(1.15, z)))
            if !store.sidebarFilterText.isEmpty {
                Button {
                    store.sidebarFilterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12 * compactZ))
                        .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("清空搜索", "Clear Search"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    // MARK: 2. Quick Navigation Rows (`Home`, `Today's Brief`)

    private var quickNavigationSection: some View {
        VStack(spacing: 3) {
            sidebarActionRow(
                title: L10n.t("Home 指挥台", "Home Deck"),
                systemImage: "house",
                tintHex: nil,
                isSelected: store.activeSurface == .home,
                trailingBadge: store.workspaceTodos.filter { !$0.isChecked }.count > 0
                    ? "\(store.workspaceTodos.filter { !$0.isChecked }.count)"
                    : nil
            ) {
                activateWorkspace()
                store.navigateToHome()
            }

            sidebarActionRow(
                title: L10n.t("今日情报与行动手记", "Daily Brief"),
                systemImage: "sun.max.fill",
                tintHex: "#FF9500",
                isSelected: false,
                trailingBadge: nil
            ) {
                activateWorkspace()
                _ = store.openOrCreateTodayDailyBrief()
            }
        }
    }

    // MARK: 3. Favorites Section

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            sectionHeader(title: L10n.t("收藏夹", "Favorites"), count: store.favoritePages.count, isExpanded: $isFavoritesExpanded)
            if isFavoritesExpanded {
                VStack(spacing: 2) {
                    ForEach(store.favoritePages) { fav in
                        SidebarPageTreeRow(
                            node: BlockPageTreeNode(page: fav, children: []),
                            depth: 0,
                            isFavoriteShortcut: true,
                            store: store,
                            accentColor: accentColor,
                            scale: z,
                            renamingPageId: $renamingPageId,
                            renameDraft: $renameDraft,
                            onActivateWorkspace: activateWorkspace
                        )
                    }
                }
            }
        }
    }

    // MARK: 4. Infinite-Depth Hierarchical Workspace Pages Tree

    private var workspacePagesTreeSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                sectionHeader(title: L10n.t("工作区页面", "Workspace Pages"), count: store.pages.count, isExpanded: $isPagesExpanded)
                Spacer()
                Button {
                    activateWorkspace()
                    _ = store.createPage(title: L10n.t("无标题页面", "Untitled Page"), icon: "doc.richtext", coverStyle: BlockWorkspaceCoverPreset.paper.rawValue)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5 * z, weight: .semibold))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("新建顶级页面", "New Top-Level Page"))
            }

            if isPagesExpanded {
                if store.pageTree.isEmpty {
                    Text(L10n.t("点击右侧 + 新建第一篇多列块级页面", "Click + to create your first multi-column block page"))
                        .font(.system(size: 12 * z))
                        .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 6)
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(store.pageTree) { rootNode in
                            RecursivePageTreeBranch(
                                node: rootNode,
                                depth: 0,
                                store: store,
                                accentColor: accentColor,
                                scale: z,
                                renamingPageId: $renamingPageId,
                                renameDraft: $renameDraft,
                                onActivateWorkspace: activateWorkspace
                            )
                        }
                    }
                }
            }
        }
    }

    private var filteredPagesFlatSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.t("匹配页面 (\(filteredSearchPages.count))", "Matching Pages (\(filteredSearchPages.count))"))
                .font(.system(size: 11.5 * z, weight: .bold))
                .foregroundStyle(BlockWorkspaceTheme.tertiaryText)

            if filteredSearchPages.isEmpty {
                Text(L10n.t("没有匹配的块级页面", "No matching pages"))
                    .font(.system(size: 12.5 * z))
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    .padding(.vertical, 6)
            } else {
                ForEach(filteredSearchPages) { page in
                    SidebarPageTreeRow(
                        node: BlockPageTreeNode(page: page, children: []),
                        depth: 0,
                        isFavoriteShortcut: true,
                        store: store,
                        accentColor: accentColor,
                        scale: z,
                        renamingPageId: $renamingPageId,
                        renameDraft: $renameDraft,
                        onActivateWorkspace: activateWorkspace
                    )
                }
            }
        }
    }

    // MARK: 5. Structured Databases Section

    private var structuredDatabasesSection: some View {
        let dbs = displayedDatabases
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                sectionHeader(title: L10n.t("结构化数据库", "Structured Databases"), count: dbs.count, isExpanded: $isDatabasesExpanded)
                Spacer()
                if store.allDatabases.count > store.standaloneDatabases.count {
                    Button {
                        showInlineDatabasesInList.toggle()
                    } label: {
                        Image(systemName: showInlineDatabasesInList ? "eye.fill" : "eye")
                            .font(.system(size: 11 * z))
                            .foregroundStyle(showInlineDatabasesInList ? accentColor : BlockWorkspaceTheme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .help(showInlineDatabasesInList ? L10n.t("隐藏内嵌数据库", "Hide Inline Databases") : L10n.t("同时显示页面内嵌数据库", "Show Inline Databases"))
                }
                Button {
                    activateWorkspace()
                    _ = store.createStructuredDatabase(title: L10n.t("新建结构化数据库", "New Structured Database"), selectImmediately: true)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5 * z, weight: .semibold))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("新建 6 视图结构化数据库", "New 6-View Structured Database"))
            }

            if isDatabasesExpanded {
                if dbs.isEmpty {
                    Text(L10n.t("暂无独立数据库，点击 + 创建多视图看板/表格", "No standalone databases yet. Click + to create a multi-view board/table."))
                        .font(.system(size: 12 * z))
                        .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 6)
                } else {
                    VStack(spacing: 2) {
                        ForEach(dbs) { db in
                            let isSelected = (store.activeSurface == .database(db.id))
                            Button {
                                activateWorkspace()
                                store.selectDatabase(db.id)
                            } label: {
                                HStack(spacing: 8) {
                                    BlockWorkspaceIconBadge(
                                        icon: db.icon,
                                        tintHex: db.colorHex,
                                        size: 22 * min(1.15, z),
                                        glyphSize: 11.5 * min(1.15, z),
                                        cornerRadius: 5.5
                                    )
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(db.title)
                                            .font(.system(size: 13.5 * min(1.15, z), weight: isSelected ? .semibold : .regular))
                                            .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                            .lineLimit(1)
                                        if let host = store.hostPage(forDatabase: db.id) {
                                            Text(L10n.t("内嵌于 \(host.localizedDisplayTitle)", "Embedded in \(host.localizedDisplayTitle)"))
                                                .font(.system(size: 10.5 * min(1.1, z)))
                                                .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                        .fill(isSelected ? BlockWorkspaceTheme.selectedRowFill(colorScheme, accent: accentColor) : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    activateWorkspace()
                                    store.selectDatabase(db.id)
                                } label: {
                                    Label(L10n.t("全屏打开多视图数据库", "Open Database Full Screen"), systemImage: "arrow.up.left.and.arrow.down.right")
                                }

                                if case .page(let activePageId) = store.activeSurface,
                                   var host = store.pages.first(where: { $0.id == activePageId }) {
                                    Button {
                                        host.blocks.append(.inlineDatabase(db.id, title: db.title))
                                        store.updatePageInMemoryAndScheduleSave(host, immediate: true)
                                    } label: {
                                        Label(L10n.t("嵌入到当前打开页面", "Embed in Current Page"), systemImage: "plus.rectangle.on.rectangle")
                                    }
                                }

                                Divider()

                                Button(role: .destructive) {
                                    store.deleteDatabase(id: db.id)
                                } label: {
                                    Label(L10n.t("删除数据库", "Delete Database"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: 6. Bottom Utility Bar (`Templates` & `Trash`)

    private var bottomUtilityBar: some View {
        HStack(spacing: 8) {
            Button {
                activateWorkspace()
                store.templateTargetPageId = store.activePage?.id
                store.isTemplateGalleryPresented = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12 * compactZ, weight: .semibold))
                        .foregroundStyle(Color(wsHex: "#E5A900"))
                    Text(L10n.t("模板中心", "Templates"))
                        .font(.system(size: 12 * compactZ, weight: .medium))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("打开页面模板库", "Open Template Gallery"))

            Spacer()

            Button {
                store.isTrashSheetPresented = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                        .font(.system(size: 12 * compactZ))
                    Text(L10n.t("回收站", "Trash"))
                        .font(.system(size: 12 * compactZ, weight: .medium))
                    if !store.deletedPages.isEmpty {
                        Text("\(store.deletedPages.count)")
                            .font(.system(size: 10.5 * compactZ, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: Capsule())
                    }
                }
                .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("查看已删除的块级页面", "View Deleted Pages"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: Helpers

    private func activateWorkspace() {
        onEnsureWorkspaceActive?()
    }

    private func sectionHeader(title: String, count: Int, isExpanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(AexusMotion.snappySpring) {
                isExpanded.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5 * z, weight: .bold))
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                    .frame(width: 11)
                Text(title)
                    .font(.system(size: 11.5 * z, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                Text("\(count)")
                    .font(.system(size: 11 * z, weight: .semibold))
                    .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
    }

    private func sidebarActionRow(
        title: String,
        systemImage: String,
        tintHex: String?,
        isSelected: Bool,
        trailingBadge: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                BlockWorkspaceIconBadge(
                    icon: systemImage,
                    tintHex: tintHex,
                    size: 22 * min(1.15, z),
                    glyphSize: 12 * min(1.15, z),
                    cornerRadius: 5.5
                )
                Text(title)
                    .font(.system(size: 13.5 * min(1.15, z), weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let trailingBadge {
                    Text(trailingBadge)
                        .font(.system(size: 11 * min(1.1, z), weight: .bold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(accentColor.opacity(0.14), in: Capsule())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(isSelected ? BlockWorkspaceTheme.selectedRowFill(colorScheme, accent: accentColor) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(isSelected ? BlockWorkspaceTheme.selectedRowBorder(accent: accentColor) : Color.clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 7.5, showHoverBackground: !isSelected))
        .aexusPointingHand()
    }
}

// MARK: - Recursive Tree Branch & Row

private struct RecursivePageTreeBranch: View {
    let node: BlockPageTreeNode
    let depth: Int
    @ObservedObject var store: BlockWorkspaceStore
    let accentColor: Color
    let scale: CGFloat
    @Binding var renamingPageId: UUID?
    @Binding var renameDraft: String
    let onActivateWorkspace: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SidebarPageTreeRow(
                node: node,
                depth: depth,
                isFavoriteShortcut: false,
                store: store,
                accentColor: accentColor,
                scale: scale,
                renamingPageId: $renamingPageId,
                renameDraft: $renameDraft,
                onActivateWorkspace: onActivateWorkspace
            )

            if !node.children.isEmpty && store.expandedPageIds.contains(node.page.id) {
                ForEach(node.children) { child in
                    RecursivePageTreeBranch(
                        node: child,
                        depth: depth + 1,
                        store: store,
                        accentColor: accentColor,
                        scale: scale,
                        renamingPageId: $renamingPageId,
                        renameDraft: $renameDraft,
                        onActivateWorkspace: onActivateWorkspace
                    )
                }
            }
        }
    }
}

private struct SidebarPageTreeRow: View {
    let node: BlockPageTreeNode
    let depth: Int
    let isFavoriteShortcut: Bool
    @ObservedObject var store: BlockWorkspaceStore
    let accentColor: Color
    let scale: CGFloat
    @Binding var renamingPageId: UUID?
    @Binding var renameDraft: String
    let onActivateWorkspace: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    private var isSelected: Bool {
        store.activeSurface == .page(node.page.id)
    }

    private var isExpanded: Bool {
        store.expandedPageIds.contains(node.page.id)
    }

    var body: some View {
        let _ = l10n.language
        let indent = CGFloat(min(depth, 7)) * 14.0
        HStack(spacing: 5) {
            if !isFavoriteShortcut {
                if !node.children.isEmpty {
                    Button {
                        withAnimation(.snappy(duration: 0.16)) {
                            store.toggleExpanded(node.page.id)
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                            .frame(width: 14, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 14, height: 20)
                }
            }

            BlockWorkspaceIconBadge(
                icon: node.page.icon,
                size: 20 * min(1.15, scale),
                glyphSize: 11.5 * min(1.15, scale),
                cornerRadius: 5
            )

            if renamingPageId == node.page.id {
                AexusStyledInlineRenameField(
                    initialText: renameDraft.isEmpty ? node.page.localizedDisplayTitle : renameDraft,
                    placeholder: L10n.t("页面标题", "Page title"),
                    fontSize: 13.5 * min(1.15, scale),
                    fontWeight: .semibold,
                    accentColor: accentColor,
                    fillColor: BlockWorkspaceTheme.editorCanvas(colorScheme),
                    height: 22,
                    onCommit: { newTitle, _ in
                        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            store.renamePage(id: node.page.id, newTitle: trimmed)
                        }
                        if renamingPageId == node.page.id {
                            renamingPageId = nil
                        }
                    },
                    onCancel: { _ in
                        if renamingPageId == node.page.id {
                            renamingPageId = nil
                        }
                    }
                )
            } else {
                Text(node.page.localizedDisplayTitle)
                    .font(.system(size: 13.5 * min(1.15, scale), weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(BlockWorkspaceTheme.primaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 2)

            if isHovered && renamingPageId != node.page.id {
                Button {
                    onActivateWorkspace()
                    _ = store.createPage(
                        title: L10n.t("无标题子页面", "Untitled Sub-page"),
                        icon: "doc.text",
                        parentPageId: node.page.id
                    )
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        .frame(width: 20, height: 20)
                        .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(L10n.t("在此页面下新建子页面", "Create Sub-page Inside"))
            } else if node.page.isFavorite && !isFavoriteShortcut {
                Image(systemName: "star.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color(wsHex: "#E5A900"))
            }
        }
        .padding(.leading, 6 + indent)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .fill(
                    isSelected
                        ? BlockWorkspaceTheme.selectedRowFill(colorScheme, accent: accentColor)
                        : (isHovered ? BlockWorkspaceTheme.hoverFill(colorScheme) : Color.clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                .stroke(isSelected ? BlockWorkspaceTheme.selectedRowBorder(accent: accentColor) : Color.clear, lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .aexusPointingHand()
        .onTapGesture {
            guard renamingPageId != node.page.id else { return }
            onActivateWorkspace()
            if !isFavoriteShortcut && !node.children.isEmpty {
                if isSelected {
                    withAnimation(.snappy(duration: 0.16)) {
                        store.toggleExpanded(node.page.id)
                    }
                    return
                } else if !isExpanded {
                    withAnimation(.snappy(duration: 0.16)) {
                        store.toggleExpanded(node.page.id)
                    }
                }
            }
            store.selectPage(node.page.id)
        }
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
        .draggable(node.page.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let first = items.first, let draggedId = UUID(uuidString: first), draggedId != node.page.id else {
                return false
            }
            store.movePage(id: draggedId, toParent: node.page.id)
            return true
        }
        .contextMenu {
            Button {
                onActivateWorkspace()
                _ = store.createPage(title: L10n.t("无标题子页面", "Untitled Sub-page"), icon: "doc.text", parentPageId: node.page.id)
            } label: {
                Label(L10n.t("新建子页面", "New Sub-page"), systemImage: "doc.badge.plus")
            }

            Button {
                renameDraft = node.page.localizedDisplayTitle
                renamingPageId = node.page.id
            } label: {
                Label(L10n.t("重命名页面…", "Rename Page…"), systemImage: "pencil")
            }

            Button {
                store.toggleFavorite(pageId: node.page.id)
            } label: {
                Label(node.page.isFavorite ? L10n.t("取消收藏", "Remove from Favorites") : L10n.t("加入收藏夹", "Add to Favorites"), systemImage: node.page.isFavorite ? "star.slash" : "star")
            }

            Button {
                _ = store.duplicatePage(id: node.page.id, includeSubpages: true)
            } label: {
                Label(L10n.t("创建副本（含子页面）", "Duplicate (with Sub-pages)"), systemImage: "plus.square.on.square")
            }

            if node.page.parentPageId != nil {
                Button {
                    store.movePage(id: node.page.id, toParent: nil)
                } label: {
                    Label(L10n.t("提升为顶级页面", "Move to Top Level"), systemImage: "arrow.up.to.line")
                }
            }

            Divider()

            Button {
                _ = store.embedNewDatabaseInPage(pageId: node.page.id)
            } label: {
                Label(L10n.t("嵌入新建多视图数据库", "Embed New Multi-View Database"), systemImage: "tablecells.badge.ellipsis")
            }

            Button {
                store.syncOrExportPageToNote(node.page)
            } label: {
                Label(L10n.t("同步 / 导出为传统笔记", "Sync / Export to Note"), systemImage: "note.text")
            }

            Button {
                store.generateMindMap(from: node.page)
            } label: {
                Label(L10n.t("一键编译为 XMind 思维导图", "Compile to XMind Mind Map"), systemImage: "arrow.triangle.branch")
            }

            if let onSendStudy = store.onSendPageToStudy {
                Button {
                    onSendStudy(node.page)
                } label: {
                    Label(L10n.t("推送至 Study 精读中心", "Send to Study Reader"), systemImage: "book.pages")
                }
            }

            Button {
                store.copyMarkdownToClipboard(page: node.page)
            } label: {
                Label(L10n.t("复制为 Markdown", "Copy as Markdown"), systemImage: "doc.on.doc")
            }

            Divider()

            Button(role: .destructive) {
                store.trashPage(id: node.page.id)
            } label: {
                Label(L10n.t("移入回收站", "Move to Trash"), systemImage: "trash")
            }
        }
    }
}
