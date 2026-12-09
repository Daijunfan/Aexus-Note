import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

@MainActor
public final class BlockWorkspaceStore: ObservableObject {
    public let database: DatabaseManager?; public let pageRepository: BlockPageRepository?
    public let crossLinkRepository: CrossLinkRepository?; public let workspaceStore: WorkspaceStore

    @Published public private(set) var pages: [BlockPage] = [] { didSet { cachedPagesById = Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0) }) } }
    private var cachedPagesById: [UUID: BlockPage] = [:]; private var lastObservedDatabaseCount = 0
    @Published public private(set) var pageTree: [BlockPageTreeNode] = []; @Published public private(set) var favoritePages: [BlockPage] = []
    @Published public private(set) var templatePages: [BlockPage] = []; @Published public private(set) var deletedPages: [BlockPage] = []
    @Published public private(set) var workspaceTodos: [BlockWorkspaceTodoItem] = []

    @Published public var activeSurface: BlockWorkspaceActiveSurface = .home; @Published var pendingBlockReveal: UUID?
    public var pendingTitleFocusPageId: UUID?
    @Published public private(set) var navigationHistory = BlockWorkspaceNavigationHistory(initial: .home)
    @Published public var expandedPageIds: Set<UUID> = [] { didSet { scheduleUIStatePersist() } }
    @Published public private(set) var recentPageIds: [UUID] = []; @Published public private(set) var recentDatabaseIds: [UUID] = []
    @Published public private(set) var advancedConfigsByDatabaseId: [UUID: DatabaseAdvancedConfig] = [:]
    @Published public private(set) var parentPageIdByDatabaseId: [UUID: UUID] = [:]

    @Published public var isTemplateGalleryPresented = false; @Published public var templateTargetPageId: UUID?
    @Published public var isTrashSheetPresented = false; @Published public var sidebarFilterText = ""; @Published public var toastMessage: String?

    public var onOpenNote: ((UUID) -> Void)?; public var onSyncPageToNote: ((UUID, UUID) throws -> Note)?
    public var onOpenMindMap: ((UUID) -> Void)?; public var onCreateMindMapDocument: ((MindMapDocument) -> Void)?
    public var onOpenDrawioDiagram: ((UUID) -> Void)?; public var onLibraryChanged: (() -> Void)?
    public var onPageMetadataChanged: ((BlockPage) -> Void)?; public var onPageLifecycleChanged: (() -> Void)?
    public var onDuplicatePageTree: ((UUID) -> UUID?)?

    private var cancellables: Set<AnyCancellable> = []; private var hasBootstrapped = false
    private var saveDebounceTasks: [UUID: Task<Void, Never>] = [:]; private var toastDismissTask: Task<Void, Never>?
    private var uiStatePersistTask: Task<Void, Never>?; private var backlinksRevision: UInt64 = 0
    private var cachedBacklinksByPageId: [UUID: (revision: UInt64, notesCount: Int, isEnglish: Bool, entries: [(link: EntityCrossLink, counterpartKind: CrossLinkEntityKind, counterpartId: UUID, title: String)])] = [:]
    private var lastSyncedCrossLinkTargetsByPageId: [UUID: [CrossLinkEndpoint]] = [:]

    private static let expandedDefaultsKey = "aexus.blockWorkspace.expandedPageIds.v1"
    private static let recentPagesDefaultsKey = "aexus.blockWorkspace.recentPageIds.v1"
    private static let seededWorkspaceMetaKey = "aexus.blockWorkspace.seededInitial.v1"

    public init(database: DatabaseManager?, workspaceStore: WorkspaceStore) {
        self.database = database; self.workspaceStore = workspaceStore
        self.pageRepository = database.map(BlockPageRepository.init(database:))
        self.crossLinkRepository = database.map { CrossLinkRepository(database: $0) }
        restorePersistedUIState(); lastObservedDatabaseCount = workspaceStore.databases.count
        workspaceStore.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            let dbCount = self.workspaceStore.databases.count, dbCountChanged = dbCount != self.lastObservedDatabaseCount
            self.lastObservedDatabaseCount = dbCount
            if case .page = self.activeSurface, !dbCountChanged { return }
            self.objectWillChange.send()
        }.store(in: &cancellables)
    }

    public func bootstrapIfNeeded(seedSamplesIfEmpty: Bool = true) {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true; reloadAll()
        if seedSamplesIfEmpty && pages.isEmpty && shouldSeedInitialWorkspace() { seedStarterWorkspace() }
    }

    public func reloadAll() {
        if let repo = pageRepository {
            applyLoadedPages(active: (try? repo.fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)) ?? [],
                             templates: (try? repo.fetchTemplatePages()) ?? [], deleted: (try? repo.fetchDeletedPages()) ?? [])
        } else {
            applyLoadedPages(active: pages.filter { !$0.isDeleted && !$0.isTemplate && !$0.isSyncedSource }, templates: templatePages, deleted: deletedPages)
        }
        reloadDatabaseMetadata(); invalidateBacklinksCache(); onLibraryChanged?()
    }
    private func invalidateBacklinksCache() { backlinksRevision &+= 1; if cachedBacklinksByPageId.count > 24 { cachedBacklinksByPageId.removeAll(keepingCapacity: true) } }
    public func reloadDatabaseMetadata() {
        let wsRepo = workspaceStore.repository, configs = (try? wsRepo.fetchAllAdvancedConfigs()) ?? [:]
        var parentMap: [UUID: UUID] = [:]
        for db in workspaceStore.databases { if let pid = try? wsRepo.parentPageId(forDatabase: db.id) { parentMap[db.id] = pid } }
        for page in pages where !page.isDeleted {
            for entry in BlockTreeEngine.flattenBlocks(page.blocks) where entry.block.type == .inlineDatabase {
                if let dbId = entry.block.inlineDatabaseId, parentMap[dbId] == nil { parentMap[dbId] = page.id }
            }
        }
        advancedConfigsByDatabaseId = configs; parentPageIdByDatabaseId = parentMap
        navigationHistory.prune(validPageIds: Set(pages.map(\.id)), validDatabaseIds: Set(workspaceStore.databases.map(\.id)))
    }
    private func applyLoadedPages(active: [BlockPage], templates: [BlockPage], deleted: [BlockPage]) {
        pages = active; pageTree = BlockPageRepository.buildPageTree(from: active); favoritePages = active.filter(\.isFavorite)
        templatePages = templates; deletedPages = deleted; workspaceTodos = BlockWorkspaceNoteBridge.extractWorkspaceTodos(from: active)
        let validIds = Set(active.map(\.id)); recentPageIds = recentPageIds.filter { validIds.contains($0) }
        if case .page(let currentId) = activeSurface, !validIds.contains(currentId) { activeSurface = .home }
    }

    public var pagesById: [UUID: BlockPage] { cachedPagesById }
    public var activePage: BlockPage? { if case .page(let id) = activeSurface { return cachedPagesById[id] }; return nil }
    public var activeDatabase: WorkspaceDatabase? { if case .database(let id) = activeSurface { return workspaceStore.databases.first { $0.id == id } }; return nil }
    public var standaloneDatabases: [WorkspaceDatabase] { workspaceStore.databases.filter { parentPageIdByDatabaseId[$0.id] == nil } }
    public var allDatabases: [WorkspaceDatabase] { workspaceStore.databases }
    public func hostPage(forDatabase databaseId: UUID) -> BlockPage? { parentPageIdByDatabaseId[databaseId].flatMap { cachedPagesById[$0] } }
    public var canGoBack: Bool { navigationHistory.canGoBack }
    public var canGoForward: Bool { navigationHistory.canGoForward }
    public func navigateToHome() { pendingBlockReveal = nil; activeSurface = .home; navigationHistory.visit(.home) }
    public func goBack() { navigateHistory(to: navigationHistory.goBack()) }
    public func goForward() { navigateHistory(to: navigationHistory.goForward()) }
    public func toggleExpanded(_ pageId: UUID) { if expandedPageIds.contains(pageId) { expandedPageIds.remove(pageId) } else { expandedPageIds.insert(pageId) } }

    public var recentPages: [BlockPage] {
        var seen = Set<UUID>()
        var result: [BlockPage] = recentPageIds.compactMap { id in guard let p = cachedPagesById[id], seen.insert(id).inserted else { return nil }; return p }
        for p in pages.sorted(by: { $0.updatedAt > $1.updatedAt }) where seen.insert(p.id).inserted { result.append(p); if result.count >= 8 { break } }
        return Array(result.prefix(8))
    }

    public func breadcrumbs(for pageId: UUID) -> [BlockPage] {
        if let start = cachedPagesById[pageId] {
            var chain: [BlockPage] = [start], visited: Set<UUID> = [pageId], cursor = start.parentPageId
            while let pid = cursor, visited.insert(pid).inserted, let parent = cachedPagesById[pid] { chain.append(parent); cursor = parent.parentPageId }
            return chain.reversed()
        }
        return (try? pageRepository?.fetchBreadcrumbs(pageId: pageId)) ?? []
    }

    public func selectPage(_ pageId: UUID, blockId: UUID? = nil) {
        guard cachedPagesById[pageId] != nil else { return }
        if activeSurface == .page(pageId) && pendingBlockReveal == blockId { return }
        if pendingBlockReveal != blockId { pendingBlockReveal = blockId }
        if activeSurface != .page(pageId) { activeSurface = .page(pageId); navigationHistory.visit(.page(pageId)) }
        recordRecentPage(pageId)
        let missing = breadcrumbs(for: pageId).dropLast().map(\.id).filter { !expandedPageIds.contains($0) }
        if !missing.isEmpty { expandedPageIds.formUnion(missing) }
    }
    public func selectDatabase(_ databaseId: UUID) {
        guard workspaceStore.databases.contains(where: { $0.id == databaseId }) else { return }
        pendingBlockReveal = nil; workspaceStore.selectDatabase(databaseId); activeSurface = .database(databaseId); navigationHistory.visit(.database(databaseId))
        recentDatabaseIds.removeAll { $0 == databaseId }; recentDatabaseIds.insert(databaseId, at: 0)
        if recentDatabaseIds.count > 12 { recentDatabaseIds = Array(recentDatabaseIds.prefix(12)) }
    }
    private func navigateHistory(to surface: BlockWorkspaceActiveSurface?) {
        guard let surface else { return }
        pendingBlockReveal = nil; if case .database(let dbId) = surface { workspaceStore.selectDatabase(dbId) }; activeSurface = surface
    }

    @discardableResult
    public func createPage(
        title: String = L10n.t("无标题页面", "Untitled Page"), icon: String = "", coverStyle: String? = nil,
        parentPageId: UUID? = nil, isFullWidth: Bool = false, blocks: [PageBlock] = [.paragraph("")],
        properties: [String: String] = [:], selectImmediately: Bool = true
    ) -> BlockPage {
        let created: BlockPage
        if let saved = try? pageRepository?.createPage(title: title, icon: icon, coverStyle: coverStyle, parentPageId: parentPageId, isFullWidth: isFullWidth, blocks: blocks, properties: properties) {
            created = saved
        } else {
            created = BlockPage(parentPageId: parentPageId, title: title, icon: icon, coverStyle: coverStyle, isFullWidth: isFullWidth, blocks: blocks, properties: properties, sortOrder: pages.count)
            pages.append(created)
        }
        if let parentId = parentPageId {
            expandedPageIds.insert(parentId)
            if var parent = pages.first(where: { $0.id == parentId }),
               !BlockTreeEngine.flattenBlocks(parent.blocks).contains(where: { $0.block.type == .subpageLink && $0.block.targetPageId == created.id }) {
                parent.blocks.append(.subpageLink(created.id, title: created.localizedDisplayTitle)); _ = try? pageRepository?.savePage(parent)
            }
        }
        reloadAll(); if selectImmediately { if created.title.isEmpty { pendingTitleFocusPageId = created.id }; selectPage(created.id) }
        return created
    }

    public func bindingForPage(id: UUID) -> Binding<BlockPage>? {
        guard pages.contains(where: { $0.id == id }) else { return nil }
        return Binding<BlockPage>(
            get: { [weak self] in self?.pages.first(where: { $0.id == id }) ?? BlockPage(id: id, title: L10n.t("无标题页面", "Untitled")) },
            set: { [weak self] in self?.updatePageInMemoryAndScheduleSave($0) }
        )
    }
    public func updatePageInMemoryAndScheduleSave(_ updated: BlockPage, immediate: Bool = false) {
        guard let idx = pages.firstIndex(where: { $0.id == updated.id }) else { return }
        var copy = updated; copy.updatedAt = Date(); let prev = pages[idx]; pages[idx] = copy
        if prev.title != copy.title || prev.icon != copy.icon || prev.isFavorite != copy.isFavorite || prev.parentPageId != copy.parentPageId {
            pageTree = BlockPageRepository.buildPageTree(from: pages); favoritePages = pages.filter(\.isFavorite)
            if prev.title != copy.title || prev.icon != copy.icon { onPageMetadataChanged?(copy) }
        }
        saveDebounceTasks[copy.id]?.cancel()
        if immediate { persistPageNow(copy) } else {
            let pageSnapshot = copy
            saveDebounceTasks[copy.id] = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000); if !Task.isCancelled { self?.persistPageNow(pageSnapshot) }
            }
        }
    }
    public func flushPendingPageSaves() {
        let pendingIds = Set(saveDebounceTasks.keys); saveDebounceTasks.values.forEach { $0.cancel() }; saveDebounceTasks.removeAll()
        for page in pages where pendingIds.contains(page.id) { persistPageNow(page) }
    }
    private func persistPageNow(_ page: BlockPage) {
        saveDebounceTasks.removeValue(forKey: page.id)
        guard let repo = pageRepository, let saved = try? repo.savePage(page, duringEditing: true) else { return }
        if cachedPagesById[saved.id] != nil {
            let hadTodos = workspaceTodos.contains { $0.pageId == saved.id }
            let hasTodos = BlockTreeEngine.flattenBlocks(saved.blocks).contains { $0.block.type == .todo }
            if hadTodos || hasTodos {
                var updatedTodos = workspaceTodos.filter { $0.pageId != saved.id }
                if hasTodos { updatedTodos.append(contentsOf: BlockWorkspaceNoteBridge.extractWorkspaceTodos(from: [saved])) }
                workspaceTodos = updatedTodos
            }
        }
        syncCrossLinks(for: page)
    }

    public func renamePage(id: UUID, newTitle: String) {
        guard var page = pages.first(where: { $0.id == id }) else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        page.title = trimmed.isEmpty ? L10n.t("无标题页面", "Untitled Page") : trimmed
        updatePageInMemoryAndScheduleSave(page, immediate: true)
    }
    public func toggleFavorite(pageId: UUID) {
        if let updated = try? pageRepository?.toggleFavorite(id: pageId) {
            if let idx = pages.firstIndex(where: { $0.id == pageId }) { pages[idx] = updated }
            reloadAll(); showToast(updated.isFavorite ? L10n.t("已加入收藏夹", "Added to Favorites") : L10n.t("已取消收藏", "Removed from Favorites"))
        } else if var page = pages.first(where: { $0.id == pageId }) {
            page.isFavorite.toggle(); updatePageInMemoryAndScheduleSave(page, immediate: true)
        }
    }
    public func toggleFullWidth(pageId: UUID) {
        guard var page = pages.first(where: { $0.id == pageId }) else { return }
        page.isFullWidth.toggle(); updatePageInMemoryAndScheduleSave(page, immediate: true)
    }
    @discardableResult
    public func duplicatePage(id: UUID, includeSubpages: Bool = true) -> BlockPage? {
        if includeSubpages, let onDuplicatePageTree { return onDuplicatePageTree(id).flatMap { copyId in pages.first { $0.id == copyId } } }
        guard let repo = pageRepository else { return nil }
        flushPendingPageSaves()
        do {
            let duplicated = try repo.duplicatePage(id: id, includeSubpages: includeSubpages)
            if includeSubpages { workspaceStore.reloadAll(); onPageLifecycleChanged?() }
            reloadAll(); selectPage(duplicated.id)
            showToast(L10n.t("已复制页面「\(duplicated.localizedDisplayTitle)」", "Duplicated page \"\(duplicated.localizedDisplayTitle)\"")); return duplicated
        } catch { showToast(error.localizedDescription); return nil }
    }
    public func movePage(id: UUID, toParent parentPageId: UUID?) {
        guard let repo = pageRepository else { return }
        do { _ = try repo.movePage(id: id, toParent: parentPageId); if let parentPageId { expandedPageIds.insert(parentPageId) }; reloadAll() }
        catch { showToast(error.localizedDescription) }
    }
    public func trashPage(id: UUID) {
        flushPendingPageSaves()
        let title = pages.first(where: { $0.id == id })?.localizedDisplayTitle ?? L10n.t("页面", "Page")
        if let repo = pageRepository { do { try repo.trashPage(id: id) } catch { showToast(error.localizedDescription); return } }
        else { pages.removeAll { $0.id == id } }
        reloadAll(); onPageLifecycleChanged?(); showToast(L10n.t("已将「\(title)」移入回收站", "Moved \"\(title)\" to Trash"))
    }
    public func restorePage(id: UUID) {
        guard let restored = try? pageRepository?.restorePage(id: id) else { return }
        reloadAll(); onPageLifecycleChanged?(); selectPage(restored.id)
        showToast(L10n.t("已恢复页面「\(restored.localizedDisplayTitle)」", "Restored page \"\(restored.localizedDisplayTitle)\""))
    }
    public func permanentlyDeletePage(id: UUID) {
        _ = try? pageRepository?.permanentlyDeletePage(id: id); _ = try? crossLinkRepository?.deleteLinksForEntity(kind: .blockPage, id: id)
        reloadAll(); onPageLifecycleChanged?()
    }
    public func emptyPageTrash() {
        deletedPages.forEach { _ = try? pageRepository?.permanentlyDeletePage(id: $0.id); _ = try? crossLinkRepository?.deleteLinksForEntity(kind: .blockPage, id: $0.id) }
        reloadAll(); onPageLifecycleChanged?(); showToast(L10n.t("已清空页面回收站", "Emptied page trash"))
    }

    @discardableResult
    public func openOrCreateTodayDailyBrief() -> BlockPage {
        let todayPrefix = BlockWorkspaceTimeFormatter.todayDateKey()
        if let existing = pages.first(where: { !$0.isDeleted && $0.title.hasPrefix(todayPrefix) }) { selectPage(existing.id); return existing }
        let bp = Self.starterBlueprints.first { $0.id == "daily-brief" } ?? Self.starterBlueprints[0]
        let created = instantiateBlueprint(bp, titleOverride: BlockWorkspaceTimeFormatter.dailyBriefTitle(), selectImmediately: true)
        showToast(L10n.t("已为你打开今日情报与行动手记", "Opened today's Daily Brief")); return created
    }
    public func quickCaptureToDailyBrief(text: String, asTodo: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var latest = pages.first(where: { $0.id == openOrCreateTodayDailyBrief().id }) else { return }
        latest.blocks.append(asTodo ? .todo(trimmed, isChecked: false) : .bulletList(trimmed))
        updatePageInMemoryAndScheduleSave(latest, immediate: true)
        showToast(asTodo ? L10n.t("已添加待办至今日手记", "Added to-do to Daily Brief") : L10n.t("已记录灵感至今日手记", "Captured note to Daily Brief"))
    }
    public func toggleWorkspaceTodo(_ item: BlockWorkspaceTodoItem) {
        guard var page = pages.first(where: { $0.id == item.pageId }) else { return }
        page.blocks = BlockWorkspaceNoteBridge.toggleTodoBlock(blockId: item.blockId, in: page.blocks)
        updatePageInMemoryAndScheduleSave(page, immediate: true)
    }
    @discardableResult
    public func createStructuredDatabase(
        title: String = L10n.t("项目结构化数据库", "Structured Project Database"), icon: String = "tablecells",
        colorHex: String = "#007AFF", parentPageId: UUID? = nil, seedSampleItems: Bool = true, selectImmediately: Bool = true
    ) -> WorkspaceDatabase {
        let repository = pageRepository ?? BlockPageRepository(database: workspaceStore.repository.database)
        do {
            let db = try BlockWorkspaceBridge(pages: repository).createStructuredDatabase(title: title, icon: icon, colorHex: colorHex, parentPageId: parentPageId, seedSampleItems: seedSampleItems)
            workspaceStore.reloadAll(); reloadDatabaseMetadata(); if selectImmediately && parentPageId == nil { selectDatabase(db.id) }; return db
        } catch { showToast(error.localizedDescription); return WorkspaceDatabase(title: title, icon: icon, colorHex: colorHex) }
    }
    @discardableResult
    public func embedNewDatabaseInPage(pageId: UUID, title: String = L10n.t("内嵌任务看板", "Embedded Task Board")) -> WorkspaceDatabase? {
        guard let pageRepository else { return nil }
        flushPendingPageSaves()
        do {
            let db = try BlockWorkspaceBridge(pages: pageRepository).embedDatabase(pageId: pageId, title: title)
            workspaceStore.reloadAll(); reloadAll(); showToast(L10n.t("已在页面内嵌入多视图数据库「\(db.title)」", "Embedded multi-view database \"\(db.title)\"")); return db
        } catch { showToast(error.localizedDescription); return nil }
    }
    public func deleteDatabase(id: UUID) {
        workspaceStore.deleteDatabase(id: id); _ = try? crossLinkRepository?.deleteLinksForEntity(kind: .workspaceDatabase, id: id)
        reloadDatabaseMetadata(); if case .database(let currentId) = activeSurface, currentId == id { navigateToHome() }
    }
    public static let starterBlueprints = BlockWorkspaceBridge.starterBlueprints
    @discardableResult
    public func instantiateBlueprint(
        _ blueprint: BlockWorkspaceStarterBlueprint, titleOverride: String? = nil, parentPageId: UUID? = nil,
        applyToExistingPageId: UUID? = nil, selectImmediately: Bool = true
    ) -> BlockPage {
        let localized = blueprint.localizedForCurrentLanguage
        guard let pageRepository else { return BlockPage(title: titleOverride ?? localized.title, icon: localized.icon) }
        flushPendingPageSaves()
        do {
            let result = try BlockWorkspaceBridge(pages: pageRepository).applyTemplate(localized, title: titleOverride, parentPageId: parentPageId, targetPageId: applyToExistingPageId)
            workspaceStore.reloadAll(); reloadAll()
            switch result {
            case .page(let page):
                if selectImmediately { selectPage(page.id) }
                showToast(L10n.t("已套用模板「\(localized.title)」", "Applied template \"\(localized.title)\"")); return page
            case .database(let database):
                if selectImmediately { selectDatabase(database.id) }
                showToast(L10n.t("已创建多视图数据库「\(database.title)」", "Created multi-view database \"\(database.title)\""))
                return BlockPage(title: database.title, icon: database.icon)
            }
        } catch { showToast(error.localizedDescription); return BlockPage(title: titleOverride ?? localized.title, icon: localized.icon) }
    }
    @discardableResult
    public func importPageFromNote(_ note: Note, parentPageId: UUID? = nil, selectImmediately: Bool = true) -> BlockPage {
        let draft = BlockPage.fromNote(note, parentPageId: parentPageId)
        guard let pageRepository else { return draft }
        do {
            let saved = try BlockWorkspaceBridge(pages: pageRepository).importNote(note, parentPageId: parentPageId)
            reloadAll(); if selectImmediately { selectPage(saved.id) }
            let noteTitle = note.title.isEmpty ? L10n.t("无标题", "Untitled") : note.title
            showToast(L10n.t("已从笔记「\(noteTitle)」生成块级页面", "Created block page from note \"\(noteTitle)\"")); return saved
        } catch { showToast(error.localizedDescription); return draft }
    }
    public func syncOrExportPageToNote(_ page: BlockPage, fallbackFolderId: UUID = UUID()) {
        guard let onSyncPageToNote else { if let existing = page.linkedNoteId { onOpenNote?(existing) }; return }
        flushPendingPageSaves()
        do { _ = try onSyncPageToNote(page.id, fallbackFolderId); reloadAll(); showToast(L10n.t("已同步至传统笔记，点击顶部徽章可随时跳转", "Synced to Note — click the top badge to jump anytime")) }
        catch { showToast(error.localizedDescription) }
    }
    public func generateMindMap(from page: BlockPage) {
        guard let pageRepository else { return }
        flushPendingPageSaves()
        do {
            let map = try BlockWorkspaceBridge(pages: pageRepository).generateMindMap(pageId: page.id)
            reloadAll(); if let onCreateMindMapDocument { onCreateMindMapDocument(map) } else { onOpenMindMap?(map.id) }
            showToast(L10n.t("已从当前页面生成思维导图（\(map.nodeCount) 个节点）", "Generated mind map from page (\(map.nodeCount) nodes)"))
        } catch { showToast(error.localizedDescription) }
    }

    public func resolvedBacklinks(forPageId pageId: UUID, availableNotes: [(id: UUID, title: String)] = []) -> [(link: EntityCrossLink, counterpartKind: CrossLinkEntityKind, counterpartId: UUID, title: String)] {
        let currentIsEnglish = L10n.isEnglish
        if let c = cachedBacklinksByPageId[pageId], c.revision == backlinksRevision, c.notesCount == availableNotes.count, c.isEnglish == currentIsEnglish { return c.entries }
        guard let links = try? crossLinkRepository?.links(for: .blockPage, id: pageId), !links.isEmpty else {
            cachedBacklinksByPageId[pageId] = (backlinksRevision, availableNotes.count, currentIsEnglish, []); return []
        }
        let notesMap = Dictionary(uniqueKeysWithValues: availableNotes.map { ($0.id, $0.title) }), mmRepo = database.map(MindMapRepository.init(database:))
        let resolved: [(link: EntityCrossLink, counterpartKind: CrossLinkEntityKind, counterpartId: UUID, title: String)] = links.map { link in
            let out = link.sourceKind == .blockPage && link.sourceId == pageId, kind = out ? link.targetKind : link.sourceKind, tid = out ? link.targetId : link.sourceId
            let title: String = {
                switch kind {
                case .note: let r = notesMap[tid]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""; return r.isEmpty ? L10n.t("关联传统笔记", "Linked Note") : r
                case .blockPage: return cachedPagesById[tid]?.localizedDisplayTitle ?? L10n.t("关联块级页面", "Linked Block Page")
                case .workspaceDatabase, .workspaceItem: return workspaceStore.databases.first(where: { $0.id == tid })?.title ?? L10n.t("关联多视图数据库", "Linked Multi-View Database")
                case .mindMap, .mindMapNode: return (try? mmRepo?.fetchDocument(id: tid))?.title ?? L10n.t("关联思维导图", "Linked Mind Map")
                case .drawioDiagram: return L10n.t("节点流图", "Node Flow")
                }
            }()
            return (link, kind, tid, title)
        }
        cachedBacklinksByPageId[pageId] = (backlinksRevision, availableNotes.count, currentIsEnglish, resolved)
        return resolved
    }

    public func navigateToCounterpart(kind: CrossLinkEntityKind, id: UUID) {
        switch kind {
        case .note: onOpenNote?(id)
        case .blockPage: selectPage(id)
        case .workspaceDatabase, .workspaceItem: selectDatabase(id)
        case .mindMap, .mindMapNode: onOpenMindMap?(id)
        case .drawioDiagram: onOpenDrawioDiagram?(id)
        }
    }

    public func markdownText(for page: BlockPage) -> String {
        let dbsById = Dictionary(uniqueKeysWithValues: workspaceStore.databases.map { ($0.id, $0) })
        var itemsByDb: [UUID: [WorkspaceItem]] = [:]
        for entry in BlockTreeEngine.flattenBlocks(page.blocks) where entry.block.type == .inlineDatabase {
            if let dbId = entry.block.inlineDatabaseId { itemsByDb[dbId] = (try? workspaceStore.repository.fetchItems(databaseId: dbId)) ?? [] }
        }
        return BlockWorkspaceNoteBridge.exportRichMarkdown(page: page, databasesById: dbsById, itemsByDatabaseId: itemsByDb)
    }

    public func copyMarkdownToClipboard(page: BlockPage) {
        #if canImport(AppKit)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(markdownText(for: page), forType: .string)
        showToast(L10n.t("已复制 Markdown 到剪贴板", "Copied Markdown to clipboard"))
        #endif
    }
    public func exportMarkdownToDisk(page: BlockPage) {
        #if canImport(AppKit)
        let panel = NSSavePanel(); panel.title = L10n.t("导出页面为 Markdown", "Export Page as Markdown")
        panel.nameFieldStringValue = "\(page.localizedDisplayTitle.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            try? markdownText(for: page).write(to: url, atomically: true, encoding: .utf8)
            showToast(L10n.t("已导出 Markdown：\(url.lastPathComponent)", "Exported Markdown: \(url.lastPathComponent)"))
        }
        #endif
    }
    public func importMarkdownFromDisk() {
        #if canImport(AppKit)
        let panel = NSOpenPanel(); panel.title = L10n.t("导入 Markdown 为块级页面", "Import Markdown as Block Page")
        panel.allowsMultipleSelection = false; panel.canChooseDirectories = false; panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        if panel.runModal() == .OK, let url = panel.url, let content = try? String(contentsOf: url, encoding: .utf8) {
            let parsed = BlockWorkspaceNoteBridge.parseMarkdownIntoPage(markdown: content, fallbackTitle: url.deletingPathExtension().lastPathComponent)
            _ = createPage(title: parsed.title, icon: "doc.text.fill", coverStyle: parsed.coverStyle, blocks: parsed.blocks, selectImmediately: true)
            showToast(L10n.t("已导入「\(parsed.localizedDisplayTitle)」", "Imported \"\(parsed.localizedDisplayTitle)\""))
        }
        #endif
    }
    public func showToast(_ message: String) {
        toastDismissTask?.cancel(); withAnimation(.easeOut(duration: 0.18)) { toastMessage = message }
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { self?.toastMessage = nil } }
        }
    }
    private func shouldSeedInitialWorkspace() -> Bool { database.map { (try? $0.metadataValue(forKey: Self.seededWorkspaceMetaKey))?.isEmpty ?? true } ?? false }

    public func seedStarterWorkspace() {
        if let database { try? database.setMetadataValue(Data("1".utf8), forKey: Self.seededWorkspaceMetaKey) }
        let welcome = createPage(
            title: L10n.t("Aexus 块级知识与项目空间", "Aexus Block Knowledge & Project Space"), icon: "sparkles", coverStyle: BlockWorkspaceCoverPreset.paper.rawValue, isFullWidth: false,
            blocks: [
                .callout(L10n.t("欢迎使用原生块级工作台：支持 `/` 斜杠菜单、2/3 列并排布局、折叠块、跨页同步块以及内嵌 6 视图结构化数据库。", "Welcome to your native block workspace: `/` slash commands, 2/3-column layouts, toggles, cross-page synced blocks, and inline 6-view structured databases."), icon: "✨", tone: .yellow),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2(L10n.t("结构化块写作", "Structured Block Writing")),
                        .bulletList(L10n.t("输入 `/` 唤出块命令菜单，支持标题、待办、代码、LaTeX 公式", "Type `/` to open the slash command menu for headings, to-dos, code, and LaTeX")),
                        .bulletList(L10n.t("点击任意块左侧 `⋮⋮` 手柄一键拆分为 2 列或 3 列并排布局", "Click the `⋮⋮` handle on any block to split into 2 or 3 columns")),
                        .todo(L10n.t("体验在页面内勾选待办并在 Home 指挥台实时汇总", "Check off a to-do and see it aggregated live on the Home Deck"), isChecked: false)
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2(L10n.t("跨空间无缝联动", "Seamless Cross-Space Links")),
                        .bulletList(L10n.t("支持与原生笔记双向无损互转", "Convert losslessly between Block Pages and Notes")),
                        .bulletList(L10n.t("支持与 Pad 节点流图及 Map 笔记拓扑双向关联", "Connect structured pages with Pad Node Flow and Map Note Topology")),
                        .todo(L10n.t("点击右上角「模板库」体验 6 套精品工作流蓝图", "Open Templates in the top right to explore 6 curated workflow blueprints"), isChecked: false)
                    ])
                ]),
                .divider(), .quote(L10n.t("清晰的结构让复杂的研究与工程自然收敛。", "Clear structure lets complex research and engineering converge naturally."))
            ],
            properties: [L10n.t("工作区", "Workspace"): "Aexus Core", L10n.t("版本", "Edition"): L10n.t("原生 macOS", "Native macOS")],
            selectImmediately: false
        )
        _ = try? pageRepository?.toggleFavorite(id: welcome.id)
        _ = createPage(
            title: L10n.t("多列排版与同步块指南", "Multi-Column & Synced Blocks Guide"), icon: "rectangle.split.2x1", coverStyle: BlockWorkspaceCoverPreset.dusk.rawValue, parentPageId: welcome.id,
            blocks: [
                .heading2(L10n.t("多列并排与跨页同步", "Columns & Cross-Page Sync")),
                .paragraph(L10n.t("你可以自由拖拽分栏分隔条调节列宽比例，或将常用段落转为同步块在多篇文档间实时镜像同步。", "Drag column dividers to adjust width ratios freely, or turn reusable sections into Synced Blocks mirrored live across pages.")),
                .toggle(L10n.t("快捷键速查", "Markdown Shortcuts"), isExpanded: true, children: [
                    .bulletList(L10n.t("输入 `# `、`## `、`### ` 自动转为各级标题", "Type `# `, `## `, or `### ` for headings")),
                    .bulletList(L10n.t("输入 `[] ` 自动转为待办事项，输入 `> ` 转为引用块", "Type `[] ` for to-dos and `> ` for quotes"))
                ])
            ], selectImmediately: false
        )
        if let sprintBp = Self.starterBlueprints.first(where: { $0.id == "product-sprint" }) { _ = instantiateBlueprint(sprintBp, selectImmediately: false) }
        expandedPageIds.insert(welcome.id); reloadAll(); activeSurface = .home
    }

    private func syncCrossLinks(for page: BlockPage) {
        guard let crossRepo = crossLinkRepository else { return }
        var targets: [CrossLinkEndpoint] = page.linkedNoteId.map { [CrossLinkEndpoint(kind: .note, id: $0)] } ?? []
        for entry in BlockTreeEngine.flattenBlocks(page.blocks) {
            switch entry.block.type {
            case .inlineDatabase: if let id = entry.block.inlineDatabaseId { targets.append(CrossLinkEndpoint(kind: .workspaceDatabase, id: id)) }
            case .mindMapEmbed: if let id = entry.block.embeddedEntityId { targets.append(CrossLinkEndpoint(kind: .mindMap, id: id)) }
            case .subpageLink: if let id = entry.block.targetPageId { targets.append(CrossLinkEndpoint(kind: .blockPage, id: id)) }
            default: break
            }
        }
        guard lastSyncedCrossLinkTargetsByPageId[page.id] != targets else { return }
        lastSyncedCrossLinkTargetsByPageId[page.id] = targets
        targets.forEach { _ = try? crossRepo.link(from: CrossLinkEndpoint(kind: .blockPage, id: page.id), to: $0, relation: .reference) }
        invalidateBacklinksCache()
    }

    private func recordRecentPage(_ id: UUID) {
        if recentPageIds.first == id { return }
        recentPageIds.removeAll { $0 == id }; recentPageIds.insert(id, at: 0)
        if recentPageIds.count > 16 { recentPageIds = Array(recentPageIds.prefix(16)) }; scheduleUIStatePersist()
    }
    private func scheduleUIStatePersist() {
        uiStatePersistTask?.cancel()
        uiStatePersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            UserDefaults.standard.set(self.recentPageIds.map(\.uuidString), forKey: Self.recentPagesDefaultsKey)
            UserDefaults.standard.set(self.expandedPageIds.map(\.uuidString), forKey: Self.expandedDefaultsKey)
        }
    }
    private func restorePersistedUIState() {
        if let raw = UserDefaults.standard.stringArray(forKey: Self.expandedDefaultsKey) { expandedPageIds = Set(raw.compactMap(UUID.init(uuidString:))) }
        if let raw = UserDefaults.standard.stringArray(forKey: Self.recentPagesDefaultsKey) { recentPageIds = raw.compactMap(UUID.init(uuidString:)) }
    }
}
