import SwiftUI
import AexusCore

// MARK: - Unified Notion Block Workspace & Multi-View Database Studio (`BlockWorkspaceStudioView`)

public struct BlockWorkspaceStudioView: View {
    @ObservedObject public var store: BlockWorkspaceStore
    @ObservedObject private var workspaceStore: WorkspaceStore
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let accentHex: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var isBacklinksPopoverPresented: Bool = false

    public init(
        store: BlockWorkspaceStore,
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#007AFF"),
        accentHex: String = "#007AFF"
    ) {
        self.store = store
        self._workspaceStore = ObservedObject(wrappedValue: store.workspaceStore)
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topBreadcrumbToolbar
                BlockWorkspaceHairline(.horizontal)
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
        .background(BlockWorkspaceTheme.editorCanvas(colorScheme))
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
                    store.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(store.canGoBack ? BlockWorkspaceTheme.primaryText : BlockWorkspaceTheme.tertiaryText)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!store.canGoBack)
                .help("后退")

                Button {
                    store.goForward()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(store.canGoForward ? BlockWorkspaceTheme.primaryText : BlockWorkspaceTheme.tertiaryText)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!store.canGoForward)
                .help("前进")
            }

            BlockWorkspaceHairline(.vertical)
                .frame(height: 16)

            breadcrumbTrail

            Spacer(minLength: 8)

            trailingActionsBar
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(BlockWorkspaceTheme.editorCanvas(colorScheme))
    }

    @ViewBuilder
    private var breadcrumbTrail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                Button {
                    store.navigateToHome()
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: "house")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Home")
                            .font(.system(size: 12.5, weight: store.activeSurface == .home ? .semibold : .medium))
                    }
                    .foregroundStyle(store.activeSurface == .home ? BlockWorkspaceTheme.primaryText : BlockWorkspaceTheme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(store.activeSurface == .home ? BlockWorkspaceTheme.secondaryChip(colorScheme) : Color.clear)
                    )
                }
                .buttonStyle(.plain)

                switch store.activeSurface {
                case .home:
                    EmptyView()

                case .page(let pageId):
                    let crumbs = store.breadcrumbs(for: pageId)
                    ForEach(crumbs) { item in
                        let isCurrent = (item.id == pageId)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(BlockWorkspaceTheme.tertiaryText)

                        Button {
                            store.selectPage(item.id)
                        } label: {
                            HStack(spacing: 5) {
                                BlockWorkspaceIconBadge(icon: item.icon, size: 18, glyphSize: 10, cornerRadius: 4.5)
                                Text(item.displayTitle)
                                    .font(.system(size: 12.5, weight: isCurrent ? .semibold : .medium))
                                    .foregroundStyle(isCurrent ? BlockWorkspaceTheme.primaryText : BlockWorkspaceTheme.secondaryText)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isCurrent ? BlockWorkspaceTheme.secondaryChip(colorScheme) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                case .database(let dbId):
                    if let hostPage = store.hostPage(forDatabase: dbId) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(BlockWorkspaceTheme.tertiaryText)

                        Button {
                            store.selectPage(hostPage.id)
                        } label: {
                            HStack(spacing: 5) {
                                BlockWorkspaceIconBadge(icon: hostPage.icon, size: 18, glyphSize: 10, cornerRadius: 4.5)
                                Text(hostPage.displayTitle)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                        }
                        .buttonStyle(.plain)
                    }

                    if let db = store.activeDatabase {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(BlockWorkspaceTheme.tertiaryText)

                        HStack(spacing: 5) {
                            BlockWorkspaceIconBadge(icon: db.icon, tintHex: db.colorHex, size: 18, glyphSize: 10, cornerRadius: 4.5)
                            Text(db.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(BlockWorkspaceTheme.primaryText)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var trailingActionsBar: some View {
        HStack(spacing: 6) {
            if let page = store.activePage {
                let stats = page.stats
                Text("\(stats.words) 词 · \(stats.blockCount) 块")
                    .font(.system(size: 11.5))
                    .foregroundStyle(BlockWorkspaceTheme.tertiaryText)
                    .monospacedDigit()
                    .padding(.trailing, 4)

                let backlinks = store.resolvedBacklinks(forPageId: page.id, availableNotes: availableNotes)
                if !backlinks.isEmpty {
                    Button {
                        isBacklinksPopoverPresented.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "link")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("\(backlinks.count) 关联")
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("查看并一键跳转与此页面双向关联的笔记、精读文献或思维导图")
                    .popover(isPresented: $isBacklinksPopoverPresented, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("跨空间双向关联 (\(backlinks.count))")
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
                                            Text(entry.title)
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

                // Linked Note Jump or Sync Button
                if let linkedNoteId = page.linkedNoteId {
                    Button {
                        store.onOpenNote?(linkedNoteId)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "note.text")
                                .font(.system(size: 11, weight: .semibold))
                            Text("打开关联笔记")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("跳转到关联的传统 Apple Note")
                } else {
                    Button {
                        store.syncOrExportPageToNote(page)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11, weight: .medium))
                            Text("转为笔记")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("将此块级页面无损导出并绑定为传统 Apple Note")
                }

                // Compile to Mind Map Button
                Button {
                    store.generateMindMap(from: page)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 11, weight: .medium))
                        Text("生成导图")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("从当前页面的标题层级与待办一键生成 XMind 思维导图")

                // Full-width layout toggle
                Button {
                    store.toggleFullWidth(pageId: page.id)
                } label: {
                    Image(systemName: page.isFullWidth ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.right.text.vertical")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(page.isFullWidth ? accentColor : BlockWorkspaceTheme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(page.isFullWidth ? accentColor.opacity(0.12) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help(page.isFullWidth ? "切换为标准阅读版心" : "切换为全宽多列版心")

                // Favorite Star Toggle
                Button {
                    store.toggleFavorite(pageId: page.id)
                } label: {
                    Image(systemName: page.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(page.isFavorite ? Color(wsHex: "#E5A900") : BlockWorkspaceTheme.secondaryText)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help(page.isFavorite ? "取消收藏" : "收藏此页面")

                // Export Markdown Menu
                Menu {
                    Button {
                        store.exportMarkdownToDisk(page: page)
                    } label: {
                        Label("导出为 Markdown (.md)…", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        store.copyMarkdownToClipboard(page: page)
                    } label: {
                        Label("复制 Markdown 到剪贴板", systemImage: "doc.on.doc")
                    }

                    Divider()

                    Button {
                        _ = store.embedNewDatabaseInPage(pageId: page.id)
                    } label: {
                        Label("在页面末尾嵌入新建 6 视图数据库", systemImage: "tablecells.badge.ellipsis")
                    }

                    Button {
                        _ = store.createPage(title: "无标题子页面", icon: "doc.text", parentPageId: page.id)
                    } label: {
                        Label("新建子页面", systemImage: "doc.badge.plus")
                    }

                    Button {
                        _ = store.duplicatePage(id: page.id, includeSubpages: true)
                    } label: {
                        Label("复制页面副本", systemImage: "plus.square.on.square")
                    }

                    if page.linkedNoteId != nil {
                        Button {
                            store.syncOrExportPageToNote(page)
                        } label: {
                            Label("重新同步内容至关联笔记", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }

                    if let onSendStudy = store.onSendPageToStudy {
                        Button {
                            onSendStudy(page)
                        } label: {
                            Label("推送至 Study 精读中心", systemImage: "book.pages")
                        }
                    }

                    Divider()

                    Button(role: .destructive) {
                        store.trashPage(id: page.id)
                    } label: {
                        Label("移入回收站", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(BlockWorkspaceTheme.secondaryText)
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            // Templates Gallery Button (Always available)
            Button {
                store.templateTargetPageId = store.activePage?.id
                store.isTemplateGalleryPresented = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(wsHex: "#E5A900"))
                    Text("模板库")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(BlockWorkspaceTheme.primaryText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(BlockWorkspaceTheme.secondaryChip(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Center Adaptive Canvas (`Home` / `BlockPageEditorView` / `EnhancedDatabaseStudioView`)

    @ViewBuilder
    private var centerSurfaceCanvas: some View {
        switch store.activeSurface {
        case .home:
            BlockWorkspaceHomeView(
                store: store,
                accentColor: accentColor
            )

        case .page(let pageId):
            if let pageBinding = store.bindingForPage(id: pageId) {
                BlockPageEditorView(
                    page: pageBinding,
                    repository: store.pageRepository,
                    workspaceStore: workspaceStore,
                    availablePages: store.pages,
                    availableNotes: availableNotes,
                    accentColor: accentColor,
                    onOpenSubpage: { subpageId in
                        store.selectPage(subpageId)
                    },
                    onCreateSubpage: { parentId in
                        store.createPage(
                            title: "无标题子页面",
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
                    onOpenStudyExcerpt: { excerptId, docId, pageIdx in
                        store.openStudyExcerpt(excerptId: excerptId, documentId: docId, pageIndex: pageIdx)
                    },
                    onOpenMindMap: { mapId in
                        store.onOpenMindMap?(mapId)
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
                .id(pageId)
            } else {
                BlockWorkspaceHomeView(store: store, accentColor: accentColor)
            }

        case .database(let databaseId):
            EnhancedDatabaseStudioView(
                store: workspaceStore,
                databaseId: databaseId,
                compact: false,
                availableNotes: availableNotes,
                accentColor: accentColor,
                accentHex: accentHex
            )
            .id(databaseId)
        }
    }
}
