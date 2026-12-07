import SwiftUI
import AexusCore

public struct BlockWorkspaceBreadcrumb: Identifiable {
    public let destination: PageTreeDestination
    public let title: String
    public let icon: String
    public var id: PageTreeDestination { destination }

    public init(destination: PageTreeDestination, title: String, icon: String) {
        self.destination = destination
        self.title = title
        self.icon = icon
    }
}

// MARK: - Unified Notion Block Workspace & Multi-View Database Studio (`BlockWorkspaceStudioView`)

public struct BlockWorkspaceStudioView: View {
    @ObservedObject public var store: BlockWorkspaceStore
    @ObservedObject private var workspaceStore: WorkspaceStore
    public let availableNotes: [(id: UUID, title: String)]
    public let recentNotes: () -> [(id: UUID, title: String, updatedAt: Date)]
    public let folder: BlockWorkspaceFolderContents?
    public let breadcrumbs: ((UUID) -> [BlockWorkspaceBreadcrumb])?
    public let childPages: ((UUID) -> [BlockWorkspaceBreadcrumb])?
    public let openDestination: ((PageTreeDestination) -> Void)?
    public let openHome: (() -> Void)?
    public let accentColor: Color
    public let accentHex: String
    public let uiZoomScale: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isBacklinksPopoverPresented: Bool = false

    public init(
        store: BlockWorkspaceStore,
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#007AFF"),
        accentHex: String = "#007AFF",
        uiZoomScale: CGFloat = 1.0,
        recentNotes: @escaping () -> [(id: UUID, title: String, updatedAt: Date)] = { [] },
        folder: BlockWorkspaceFolderContents? = nil,
        breadcrumbs: ((UUID) -> [BlockWorkspaceBreadcrumb])? = nil,
        childPages: ((UUID) -> [BlockWorkspaceBreadcrumb])? = nil,
        openDestination: ((PageTreeDestination) -> Void)? = nil,
        openHome: (() -> Void)? = nil
    ) {
        self.store = store
        self._workspaceStore = ObservedObject(wrappedValue: store.workspaceStore)
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.uiZoomScale = min(1.4, max(0.8, uiZoomScale))
        self.recentNotes = recentNotes
        self.folder = folder
        self.breadcrumbs = breadcrumbs
        self.childPages = childPages
        self.openDestination = openDestination
        self.openHome = openHome
    }

    public var body: some View {
        let _ = l10n.language
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if store.activeSurface != .home {
                    topBreadcrumbToolbar
                    BlockWorkspaceHairline(.horizontal)
                }
                centerSurfaceCanvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = store.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text(toast)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(BlockWorkspaceTheme.primaryText)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                .padding(.bottom, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BlockEditorTheme.pageCanvas(colorScheme))
        .tint(BlockEditorTheme.notionBlue)
        .onAppear {
            store.bootstrapIfNeeded()
        }
        .sheet(isPresented: $store.isTemplateGalleryPresented) {
            BlockWorkspaceTemplateGallerySheet(
                store: store,
                targetPageId: store.templateTargetPageId,
                accentColor: accentColor
            ) {
                store.isTemplateGalleryPresented = false
                store.templateTargetPageId = nil
            }
        }
        .sheet(isPresented: $store.isTrashSheetPresented) {
            BlockWorkspaceTrashSheet(
                store: store,
                accentColor: accentColor
            ) {
                store.isTrashSheetPresented = false
            }
        }
    }

    // MARK: - Top Breadcrumb & Cross-Space Action Bar

    private var topBreadcrumbToolbar: some View {
        HStack(spacing: 8) {
            // Back / Forward History
            HStack(spacing: 2) {
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        store.goBack()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(store.canGoBack ? BlockWorkspaceTheme.primaryText : BlockWorkspaceTheme.tertiaryText)
                        .frame(width: 28, height: 28)
                        .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6.5, showHoverBackground: store.canGoBack))
                .aexusPointingHand(store.canGoBack)
                .disabled(!store.canGoBack)
                .help(L10n.t("后退", "Back"))

                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        store.goForward()
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(store.canGoForward ? BlockWorkspaceTheme.primaryText : BlockWorkspaceTheme.tertiaryText)
                        .frame(width: 28, height: 28)
                        .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6.5, showHoverBackground: store.canGoForward))
                .aexusPointingHand(store.canGoForward)
                .disabled(!store.canGoForward)
                .help(L10n.t("前进", "Forward"))
            }

            BlockWorkspaceHairline(.vertical)
                .frame(height: 16)

            breadcrumbTrail.layoutPriority(1)

            Spacer(minLength: 8)

            trailingActionsBar
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(BlockEditorTheme.pageCanvas(colorScheme))
    }

    private var breadcrumbTrail: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(AexusMotion.snappySpring) {
                    if let openHome { openHome() } else { store.navigateToHome() }
                }
            } label: {
                Image(systemName: "house")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 4, showHoverBackground: true))
            .aexusPointingHand()
            .help(L10n.t("页面主页", "Pages Home"))
            .accessibilityLabel(L10n.t("页面主页", "Pages Home"))

            switch store.activeSurface {
            case .home:
                EmptyView()
            case .page(let pageId):
                let current = PageTreeDestination.page(.init(kind: .notion, id: pageId))
                let crumbs = breadcrumbs?(pageId) ?? store.breadcrumbs(for: pageId).map { page in
                    BlockWorkspaceBreadcrumb(destination: .page(.init(kind: .notion, id: page.id)),
                                             title: page.localizedDisplayTitle, icon: page.icon)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        ForEach(crumbs) { item in
                            breadcrumbSlash
                            breadcrumbButton(item, isCurrent: item.id == current)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    HStack(spacing: 4) {
                        if crumbs.count > 1 {
                            breadcrumbSlash
                            Menu {
                                ForEach(crumbs.dropLast()) { item in
                                    Button(LaTeXDisplayFormatter.formatForDisplay(item.title)) { navigate(from: item.destination) }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help(L10n.t("上级页面和文件夹", "Parent Pages & Folders"))
                        }
                        if let last = crumbs.last {
                            breadcrumbSlash
                            breadcrumbButton(last, isCurrent: true)
                        }
                    }
                }
            case .database:
                if let db = store.activeDatabase {
                    if let hostPage = store.hostPage(forDatabase: db.id) {
                        breadcrumbSlash
                        breadcrumbButton(
                            .init(destination: .page(.init(kind: .notion, id: hostPage.id)),
                                  title: hostPage.localizedDisplayTitle, icon: hostPage.icon),
                            isCurrent: false
                        )
                    }
                    breadcrumbSlash
                    HStack(spacing: 5) {
                        BlockWorkspaceIconBadge(icon: db.icon, tintHex: db.colorHex, size: 17, glyphSize: 10, cornerRadius: 4)
                        Text(db.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(BlockEditorTheme.notionInk(colorScheme))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private var breadcrumbSlash: some View {
        Text("/")
            .font(.system(size: 12.5, weight: .regular))
            .foregroundStyle(BlockEditorTheme.notionInk(colorScheme).opacity(0.28))
            .padding(.horizontal, 1)
    }

    private func breadcrumbButton(_ item: BlockWorkspaceBreadcrumb, isCurrent: Bool) -> some View {
        let displayTitle = LaTeXDisplayFormatter.formatForDisplay(item.title)
        return Button {
            navigate(from: item.destination)
        } label: {
            HStack(spacing: 5) {
                if BlockPageIconBadge.hasExplicitHeroIcon(item.icon) {
                    BlockPageIconBadge(icon: item.icon, size: 14, accentColor: BlockEditorTheme.notionSecondaryInk(colorScheme))
                }
                Text(displayTitle)
                    .font(.system(size: 13, weight: isCurrent ? .medium : .regular))
                    .foregroundStyle(isCurrent ? BlockEditorTheme.notionInk(colorScheme) : BlockEditorTheme.notionSecondaryInk(colorScheme))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3.5)
            .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 4, showHoverBackground: !isCurrent))
        .aexusPointingHand(!isCurrent)
        .help(displayTitle)
        .disabled(isCurrent)
    }

    private func navigate(from destination: PageTreeDestination) {
        withAnimation(AexusMotion.snappySpring) {
            if let openDestination {
                openDestination(destination)
            } else if case .page(let reference) = destination {
                store.selectPage(reference.id)
            }
        }
    }

    @ViewBuilder
    private var trailingActionsBar: some View {
        let activePage = store.activePage
        let activeStats = activePage?.stats
        let activeBacklinks = activePage.map {
            store.resolvedBacklinks(forPageId: $0.id, availableNotes: availableNotes)
        } ?? []

        ViewThatFits(in: .horizontal) {
            trailingActionsContent(density: .full, page: activePage, stats: activeStats, backlinks: activeBacklinks)
            trailingActionsContent(density: .compact, page: activePage, stats: activeStats, backlinks: activeBacklinks)
            trailingActionsContent(density: .minimal, page: activePage, stats: activeStats, backlinks: activeBacklinks)
        }
    }

    private enum TrailingBarDensity {
        case full
        case compact
        case minimal
    }

    @ViewBuilder
    private func trailingActionsContent(
        density: TrailingBarDensity,
        page: BlockPage?,
        stats: BlockPageStats?,
        backlinks: [(link: EntityCrossLink, counterpartKind: CrossLinkEntityKind, counterpartId: UUID, title: String)]
    ) -> some View {
        HStack(spacing: density == .minimal ? 4 : 6) {
            if let page {
                if density == .full, let stats, stats.words > 0 {
                    Text(L10n.t("\(stats.words) 词", "\(stats.words) \(stats.words == 1 ? "word" : "words")"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(BlockEditorTheme.notionInk(colorScheme).opacity(0.45))
                        .monospacedDigit()
                        .fixedSize()
                        .padding(.trailing, 4)
                }

                if !backlinks.isEmpty {
                    Button {
                        isBacklinksPopoverPresented.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "link")
                                .font(.system(size: 10.5, weight: .semibold))
                            if density != .minimal {
                                Text(L10n.t("\(backlinks.count) 关联", "\(backlinks.count) \(backlinks.count == 1 ? "link" : "links")"))
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .fixedSize()
                            } else {
                                Text("\(backlinks.count)")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .fixedSize()
                            }
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, density == .minimal ? 6.5 : 8)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("查看并一键跳转与此页面双向关联的笔记、数据库或节点流图", "View and jump to notes, databases, or Node Flow diagrams linked to this page"))
                    .popover(isPresented: $isBacklinksPopoverPresented, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("关联实体 (\(backlinks.count))", "Connected Entities (\(backlinks.count))"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.top, 4)

                            ForEach(backlinks, id: \.link.id) { entry in
                                Button {
                                    isBacklinksPopoverPresented = false
                                    store.navigateToCounterpart(kind: entry.counterpartKind, id: entry.counterpartId)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: entry.counterpartKind.systemImage)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(accentColor)
                                            .frame(width: 18)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(LaTeXDisplayFormatter.formatForDisplay(entry.title))
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(entry.counterpartKind.displayName)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 8)
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(8)
                        .frame(minWidth: 250, maxWidth: 320)
                    }
                }

                // Native Notion serene top-right controls: subtle stats + backlinks + ★ + ⋯
                // (Secondary actions live cleanly in ⋯ just like native Notion!)

                // Favorite Star Toggle
                // Page Lock Toggle (Notion-style lock against accidental edits)
                let isPageLocked = page.properties["isLocked"] == "1"
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        var updated = page
                        updated.properties["isLocked"] = isPageLocked ? "0" : "1"
                        store.updatePageInMemoryAndScheduleSave(updated, immediate: true)
                    }
                } label: {
                    Image(systemName: isPageLocked ? "lock.fill" : "lock.open")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(isPageLocked ? Color(wsHex: "#E5A900") : BlockEditorTheme.notionInk(colorScheme).opacity(0.68))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 4, showHoverBackground: true))
                .aexusPointingHand()
                .help(isPageLocked ? L10n.t("解锁页面以编辑", "Unlock page to edit") : L10n.t("锁定页面（防止误改）", "Lock page (read-only)"))

                // Favorite Star Toggle
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        store.toggleFavorite(pageId: page.id)
                    }
                } label: {
                    Image(systemName: page.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(page.isFavorite ? Color(wsHex: "#E5A900") : BlockEditorTheme.notionInk(colorScheme).opacity(0.75))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 4, showHoverBackground: true))
                .aexusPointingHand()
                .help(page.isFavorite ? L10n.t("取消收藏", "Remove from Favorites") : L10n.t("收藏此页面", "Add to Favorites"))

                // Export, Typography & Overflow Actions Menu (Native Notion style)
                Menu {
                    Section(L10n.t("页面排版", "Typography & Layout")) {
                        Menu(L10n.t("字体风格", "Font Style")) {
                            ForEach(BlockPageFontStyle.allCases) { style in
                                Button {
                                    var updated = page
                                    updated.fontStyle = style
                                    store.updatePageInMemoryAndScheduleSave(updated, immediate: true)
                                } label: {
                                    if page.fontStyle == style {
                                        Label(style.localizedDisplayName, systemImage: "checkmark")
                                    } else {
                                        Text(style.localizedDisplayName)
                                    }
                                }
                            }
                        }

                        Button {
                            var updated = page
                            updated.isSmallText.toggle()
                            store.updatePageInMemoryAndScheduleSave(updated, immediate: true)
                        } label: {
                            Label(page.isSmallText ? L10n.t("恢复常规字号", "Standard Text Size") : L10n.t("较小字号", "Small Text"), systemImage: "arrow.up.and.down.text.horizontal")
                        }

                        Button {
                            withAnimation(AexusMotion.snappySpring) {
                                store.toggleFullWidth(pageId: page.id)
                            }
                        } label: {
                            Label(page.isFullWidth ? L10n.t("标准阅读版心", "Standard Width") : L10n.t("全宽页面", "Full Width"), systemImage: "arrow.left.and.right")
                        }
                    }

                    Divider()

                    if let linkedNoteId = page.linkedNoteId {
                        Button {
                            store.onOpenNote?(linkedNoteId)
                        } label: {
                            Label(L10n.t("打开关联笔记", "Open Linked Note"), systemImage: "note.text")
                        }
                        Button {
                            store.syncOrExportPageToNote(page)
                        } label: {
                            Label(L10n.t("重新同步内容至关联笔记", "Re-sync Content to Linked Note"), systemImage: "arrow.triangle.2.circlepath")
                        }
                    } else {
                        Button {
                            store.syncOrExportPageToNote(page)
                        } label: {
                            Label(L10n.t("转为传统笔记", "Convert to Note"), systemImage: "arrow.triangle.2.circlepath")
                        }
                    }

                    Button {
                        store.templateTargetPageId = store.activePage?.id
                        store.isTemplateGalleryPresented = true
                    } label: {
                        Label(L10n.t("从模板库套用…", "Apply Template…"), systemImage: "sparkles")
                    }

                    Divider()

                    Button {
                        store.exportMarkdownToDisk(page: page)
                    } label: {
                        Label(L10n.t("导出为 Markdown (.md)…", "Export as Markdown (.md)…"), systemImage: "square.and.arrow.up")
                    }

                    Button {
                        store.copyMarkdownToClipboard(page: page)
                    } label: {
                        Label(L10n.t("复制 Markdown 到剪贴板", "Copy Markdown to Clipboard"), systemImage: "doc.on.doc")
                    }

                    Divider()

                    Button {
                        _ = store.embedNewDatabaseInPage(pageId: page.id)
                    } label: {
                        Label(L10n.t("嵌入新建 6 视图数据库", "Embed New 6-View Database"), systemImage: "tablecells.badge.ellipsis")
                    }

                    Button {
                        _ = store.createPage(title: L10n.t("无标题子页面", "Untitled Sub-page"), icon: "doc.text", parentPageId: page.id)
                    } label: {
                        Label(L10n.t("新建子页面", "New Sub-page"), systemImage: "doc.badge.plus")
                    }

                    Button {
                        _ = store.duplicatePage(id: page.id, includeSubpages: true)
                    } label: {
                        Label(L10n.t("复制页面及子页", "Duplicate with Sub-pages"), systemImage: "plus.square.on.square")
                    }

                    Divider()

                    Button(role: .destructive) {
                        store.trashPage(id: page.id)
                    } label: {
                        Label(L10n.t("移入回收站", "Move to Trash"), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(BlockEditorTheme.notionInk(colorScheme).opacity(0.75))
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(BlockEditorTheme.notionInk(colorScheme).opacity(0.75))
                .fixedSize()
                .aexusPointingHand()
                .help(L10n.t("页面样式与更多操作", "Page Style & More Actions"))
            } else {
                // Templates Gallery Button when no page is open (e.g. database view)
                Button {
                    store.templateTargetPageId = nil
                    store.isTemplateGalleryPresented = true
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color(wsHex: "#E5A900"))
                        if density == .full {
                            Text(L10n.t("模板库", "Templates"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, density == .full ? 9.5 : 7.5)
                    .padding(.vertical, 5)
                    .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .strokeBorder(BlockWorkspaceTheme.divider(colorScheme), lineWidth: 0.75)
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7.5))
                .aexusPointingHand()
                .help(L10n.t("打开模板库", "Open Templates"))
            }
        }
    }

    // MARK: - Center Adaptive Canvas (`Home` / `BlockPageEditorView` / `EnhancedDatabaseStudioView`)

    @ViewBuilder
    private var centerSurfaceCanvas: some View {
        switch store.activeSurface {
        case .home:
            BlockWorkspaceHomeView(
                store: store,
                accentColor: accentColor,
                uiZoomScale: uiZoomScale,
                recentNotes: recentNotes(),
                folder: folder,
                openFolder: { openDestination?(.folder($0)) }
            )

        case .page(let pageId):
            if let pageBinding = store.bindingForPage(id: pageId) {
                BlockPageEditorView(
                    page: pageBinding,
                    repository: store.pageRepository,
                    workspaceStore: workspaceStore,
                    availablePages: store.pages,
                    childPages: childPages?(pageId),
                    availableNotes: availableNotes,
                    accentColor: accentColor,
                    uiZoomScale: uiZoomScale,
                    isReadOnly: pageBinding.wrappedValue.properties["isLocked"] == "1",
                    onOpenSubpage: { subpageId in
                        store.selectPage(subpageId)
                    },
                    onCreateSubpage: { parentId in
                        store.createPage(
                            title: L10n.t("无标题子页面", "Untitled Sub-page"),
                            icon: "doc.text",
                            parentPageId: parentId,
                            selectImmediately: false
                        )
                    },
                    onOpenDatabaseFullScreen: { dbId in
                        store.selectDatabase(dbId)
                    },
                    onOpenLinkedNote: { noteId in
                        store.onOpenNote?(noteId)
                    },
                    onOpenMindMap: { mapId in
                        store.onOpenMindMap?(mapId)
                    },
                    onOpenTemplates: {
                        store.templateTargetPageId = pageId
                        store.isTemplateGalleryPresented = true
                    },
                    inlineDatabaseBuilder: { dbId in
                        AnyView(
                            InlineDatabaseEmbedView(
                                store: workspaceStore,
                                databaseId: dbId,
                                availableNotes: availableNotes,
                                accentColor: accentColor,
                                maxHeight: 440,
                                onOpenFullScreen: { targetDbId in
                                    store.selectDatabase(targetDbId)
                                }
                            )
                        )
                    }
                )
                .revealingBlock($store.pendingBlockReveal)
                .id(pageId)
            } else {
                BlockWorkspaceHomeView(
                    store: store, accentColor: accentColor, uiZoomScale: uiZoomScale, recentNotes: recentNotes(),
                    folder: folder, openFolder: { openDestination?(.folder($0)) }
                )
            }

        case .database(let databaseId):
            EnhancedDatabaseStudioView(
                store: workspaceStore,
                databaseId: databaseId,
                compact: false,
                availableNotes: availableNotes,
                accentColor: accentColor,
                accentHex: accentHex,
                uiZoomScale: uiZoomScale
            )
            .id(databaseId)
        }
    }
}
