import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Starter Blueprint Model (6 Built-in Notion-Grade Page + Database Templates)

// MARK: - BlockWorkspaceStore (Central Observable Coordinator for `.workspace` / `.blockWorkspace`)

@MainActor
public final class BlockWorkspaceStore: ObservableObject {
    // MARK: Core Dependencies
    public let database: DatabaseManager?
    public let pageRepository: BlockPageRepository?
    public let crossLinkRepository: CrossLinkRepository?
    public let workspaceStore: WorkspaceStore

    // MARK: Published State
    @Published public private(set) var pages: [BlockPage] = [] {
        didSet {
            var map: [UUID: BlockPage] = [:]
            map.reserveCapacity(pages.count)
            for page in pages {
                map[page.id] = page
            }
            cachedPagesById = map
        }
    }
    private var cachedPagesById: [UUID: BlockPage] = [:]
    private var lastObservedDatabaseCount: Int = 0
    @Published public private(set) var pageTree: [BlockPageTreeNode] = []
    @Published public private(set) var favoritePages: [BlockPage] = []
    @Published public private(set) var templatePages: [BlockPage] = []
    @Published public private(set) var deletedPages: [BlockPage] = []
    @Published public private(set) var workspaceTodos: [BlockWorkspaceTodoItem] = []

    @Published public var activeSurface: BlockWorkspaceActiveSurface = .home
    @Published var pendingBlockReveal: UUID?
    @Published public private(set) var navigationHistory = BlockWorkspaceNavigationHistory(initial: .home)
    @Published public var expandedPageIds: Set<UUID> = [] {
        didSet { persistExpandedIds() }
    }
    @Published public private(set) var recentPageIds: [UUID] = []
    @Published public private(set) var recentDatabaseIds: [UUID] = []

    /// V2 database configs & inline host page ownership (`workspace_databases.advanced_config_json` & `parent_page_id`).
    @Published public private(set) var advancedConfigsByDatabaseId: [UUID: DatabaseAdvancedConfig] = [:]
    @Published public private(set) var parentPageIdByDatabaseId: [UUID: UUID] = [:]

    /// Modal / Sheet Presentation State
    @Published public var isTemplateGalleryPresented: Bool = false
    @Published public var templateTargetPageId: UUID? = nil
    @Published public var isTrashSheetPresented: Bool = false
    @Published public var sidebarFilterText: String = ""
    @Published public var toastMessage: String? = nil

    // MARK: Cross-Module Callbacks (Wired by `AppState` in `AexusNotesApp`)
    public var onOpenNote: ((UUID) -> Void)?
    public var onSyncPageToNote: ((UUID, UUID) throws -> Note)?
    public var onOpenMindMap: ((UUID) -> Void)?
    public var onCreateMindMapDocument: ((MindMapDocument) -> Void)?
    public var onSendPageToStudy: ((BlockPage) -> Void)?
    public var onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)?
    public var onLibraryChanged: (() -> Void)?
    public var onPageMetadataChanged: ((BlockPage) -> Void)?
    public var onPageLifecycleChanged: (() -> Void)?
    public var onDuplicatePageTree: ((UUID) -> UUID?)?

    // MARK: Internal Bookkeeping
    private var cancellables: Set<AnyCancellable> = []
    private var hasBootstrapped: Bool = false
    private var saveDebounceTasks: [UUID: Task<Void, Never>] = [:]
    private var toastDismissTask: Task<Void, Never>?
    private var uiStatePersistTask: Task<Void, Never>?
    private var backlinksRevision: UInt64 = 0
    private var cachedBacklinksByPageId: [UUID: (revision: UInt64, notesCount: Int, isEnglish: Bool, entries: [(link: EntityCrossLink, counterpartKind: CrossLinkEntityKind, counterpartId: UUID, title: String)])] = [:]
    private var lastSyncedCrossLinkTargetsByPageId: [UUID: [CrossLinkEndpoint]] = [:]

    private static let expandedDefaultsKey = "aexus.blockWorkspace.expandedPageIds.v1"
    private static let recentPagesDefaultsKey = "aexus.blockWorkspace.recentPageIds.v1"
    private static let seededWorkspaceMetaKey = "aexus.blockWorkspace.seededInitial.v1"

    public init(
        database: DatabaseManager?,
        workspaceStore: WorkspaceStore
    ) {
        self.database = database
        self.workspaceStore = workspaceStore
        if let database {
            self.pageRepository = BlockPageRepository(database: database)
            self.crossLinkRepository = CrossLinkRepository(database: database)
        } else {
            self.pageRepository = nil
            self.crossLinkRepository = nil
        }

        restorePersistedUIState()

        lastObservedDatabaseCount = workspaceStore.databases.count
        workspaceStore.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let dbCount = self.workspaceStore.databases.count
                let dbCountChanged = (dbCount != self.lastObservedDatabaseCount)
                self.lastObservedDatabaseCount = dbCount
                // Avoid re-rendering the entire BlockPageEditor on unrelated WorkspaceStore ticks
                if case .page = self.activeSurface, !dbCountChanged {
                    return
                }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    // MARK: - Bootstrap & Refresh

    public func bootstrapIfNeeded(seedSamplesIfEmpty: Bool = true) {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        reloadAll()
        if seedSamplesIfEmpty && pages.isEmpty && shouldSeedInitialWorkspace() {
            seedStarterWorkspace()
        }
    }

    public func reloadAll() {
        if let repo = pageRepository {
            let active = (try? repo.fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)) ?? []
            let templates = (try? repo.fetchTemplatePages()) ?? []
            let deleted = (try? repo.fetchDeletedPages()) ?? []
            applyLoadedPages(active: active, templates: templates, deleted: deleted)
        } else {
            let active = pages.filter { !$0.isDeleted && !$0.isTemplate && !$0.isSyncedSource }
            applyLoadedPages(active: active, templates: templatePages, deleted: deletedPages)
        }
        reloadDatabaseMetadata()
        invalidateBacklinksCache()
        onLibraryChanged?()
    }

    private func invalidateBacklinksCache() {
        backlinksRevision &+= 1
        if cachedBacklinksByPageId.count > 24 {
            cachedBacklinksByPageId.removeAll(keepingCapacity: true)
        }
    }

    public func reloadDatabaseMetadata() {
        let wsRepo = workspaceStore.repository
        let configs = (try? wsRepo.fetchAllAdvancedConfigs()) ?? [:]
        var parentMap: [UUID: UUID] = [:]
        for db in workspaceStore.databases {
            if let pid = try? wsRepo.parentPageId(forDatabase: db.id) {
                parentMap[db.id] = pid
            }
        }
        // Also infer inline ownership from any `.inlineDatabase` block on active pages
        for page in pages where !page.isDeleted {
            for entry in BlockTreeEngine.flattenBlocks(page.blocks) where entry.block.type == .inlineDatabase {
                if let dbId = entry.block.inlineDatabaseId, parentMap[dbId] == nil {
                    parentMap[dbId] = page.id
                }
            }
        }
        self.advancedConfigsByDatabaseId = configs
        self.parentPageIdByDatabaseId = parentMap

        let validPageIds = Set(pages.map(\.id))
        let validDbIds = Set(workspaceStore.databases.map(\.id))
        navigationHistory.prune(validPageIds: validPageIds, validDatabaseIds: validDbIds)
    }

    private func applyLoadedPages(active: [BlockPage], templates: [BlockPage], deleted: [BlockPage]) {
        self.pages = active
        self.pageTree = BlockPageRepository.buildPageTree(from: active)
        self.favoritePages = active.filter(\.isFavorite)
        self.templatePages = templates
        self.deletedPages = deleted
        self.workspaceTodos = BlockWorkspaceNoteBridge.extractWorkspaceTodos(from: active)

        let validIds = Set(active.map(\.id))
        recentPageIds = recentPageIds.filter { validIds.contains($0) }

        if case .page(let currentId) = activeSurface, !validIds.contains(currentId) {
            activeSurface = .home
        }
    }

    // MARK: - Lookup & Computed Collections

    public var pagesById: [UUID: BlockPage] {
        cachedPagesById
    }

    public var activePage: BlockPage? {
        guard case .page(let id) = activeSurface else { return nil }
        return cachedPagesById[id]
    }

    public var activeDatabase: WorkspaceDatabase? {
        guard case .database(let id) = activeSurface else { return nil }
        return workspaceStore.databases.first(where: { $0.id == id })
    }

    /// Standalone structured databases shown in the sidebar `STRUCTURED DATABASES` section,
    /// plus inline databases annotated with their host page if desired.
    public var standaloneDatabases: [WorkspaceDatabase] {
        workspaceStore.databases.filter { parentPageIdByDatabaseId[$0.id] == nil }
    }

    public var allDatabases: [WorkspaceDatabase] {
        workspaceStore.databases
    }

    public func hostPage(forDatabase databaseId: UUID) -> BlockPage? {
        guard let pid = parentPageIdByDatabaseId[databaseId] else { return nil }
        return cachedPagesById[pid]
    }

    public var recentPages: [BlockPage] {
        let byId = cachedPagesById
        var seen = Set<UUID>()
        var result: [BlockPage] = []
        for id in recentPageIds {
            if let p = byId[id], seen.insert(id).inserted {
                result.append(p)
            }
        }
        let sortedByUpdated = pages.sorted { $0.updatedAt > $1.updatedAt }
        for p in sortedByUpdated where seen.insert(p.id).inserted {
            result.append(p)
            if result.count >= 8 { break }
        }
        return Array(result.prefix(8))
    }

    public func breadcrumbs(for pageId: UUID) -> [BlockPage] {
        let byId = cachedPagesById
        if let start = byId[pageId] {
            var chain: [BlockPage] = [start]
            var visited: Set<UUID> = [pageId]
            var cursor = start.parentPageId
            while let pid = cursor, visited.insert(pid).inserted, let parent = byId[pid] {
                chain.append(parent)
                cursor = parent.parentPageId
            }
            return chain.reversed()
        }
        if let repo = pageRepository, let chain = try? repo.fetchBreadcrumbs(pageId: pageId), !chain.isEmpty {
            return chain
        }
        return []
    }

    // MARK: - Navigation

    public var canGoBack: Bool { navigationHistory.canGoBack }
    public var canGoForward: Bool { navigationHistory.canGoForward }

    public func navigateToHome() {
        pendingBlockReveal = nil
        activeSurface = .home
        navigationHistory.visit(.home)
    }

    public func selectPage(_ pageId: UUID, blockId: UUID? = nil) {
        guard cachedPagesById[pageId] != nil else { return }
        if activeSurface == .page(pageId) && pendingBlockReveal == blockId {
            return
        }
        if pendingBlockReveal != blockId {
            pendingBlockReveal = blockId
        }
        if activeSurface != .page(pageId) {
            activeSurface = .page(pageId)
            navigationHistory.visit(.page(pageId))
        }
        recordRecentPage(pageId)
        // Expand ancestors in a single batched mutation so the selected page is visible in the sidebar tree
        let crumbs = breadcrumbs(for: pageId)
        let missingAncestors = crumbs.dropLast().map(\.id).filter { !expandedPageIds.contains($0) }
        if !missingAncestors.isEmpty {
            expandedPageIds.formUnion(missingAncestors)
        }
    }

    public func selectDatabase(_ databaseId: UUID) {
        guard workspaceStore.databases.contains(where: { $0.id == databaseId }) else { return }
        pendingBlockReveal = nil
        workspaceStore.selectDatabase(databaseId)
        activeSurface = .database(databaseId)
        navigationHistory.visit(.database(databaseId))
        recentDatabaseIds.removeAll { $0 == databaseId }
        recentDatabaseIds.insert(databaseId, at: 0)
        if recentDatabaseIds.count > 12 {
            recentDatabaseIds = Array(recentDatabaseIds.prefix(12))
        }
    }

    public func goBack() {
        if let prev = navigationHistory.goBack() {
            pendingBlockReveal = nil
            if case .database(let dbId) = prev {
                workspaceStore.selectDatabase(dbId)
            }
            activeSurface = prev
        }
    }

    public func goForward() {
        if let next = navigationHistory.goForward() {
            pendingBlockReveal = nil
            if case .database(let dbId) = next {
                workspaceStore.selectDatabase(dbId)
            }
            activeSurface = next
        }
    }

    public func toggleExpanded(_ pageId: UUID) {
        if expandedPageIds.contains(pageId) {
            expandedPageIds.remove(pageId)
        } else {
            expandedPageIds.insert(pageId)
        }
    }

    // MARK: - Page CRUD, Hierarchy & Trash

    @discardableResult
    public func createPage(
        title: String = L10n.t("无标题页面", "Untitled Page"),
        icon: String = "",
        coverStyle: String? = nil,
        parentPageId: UUID? = nil,
        isFullWidth: Bool = false,
        blocks: [PageBlock] = [.paragraph("")],
        properties: [String: String] = [:],
        selectImmediately: Bool = true
    ) -> BlockPage {
        let created: BlockPage
        if let repo = pageRepository,
           let saved = try? repo.createPage(
               title: title,
               icon: icon,
               coverStyle: coverStyle,
               parentPageId: parentPageId,
               isFullWidth: isFullWidth,
               blocks: blocks,
               properties: properties
           ) {
            created = saved
        } else {
            created = BlockPage(
                parentPageId: parentPageId,
                title: title,
                icon: icon,
                coverStyle: coverStyle,
                isFullWidth: isFullWidth,
                blocks: blocks,
                properties: properties,
                sortOrder: pages.count
            )
            pages.append(created)
        }

        // If created as a child subpage, also append a `.subpageLink` reference block onto the parent page if not already linked
        if let parentId = parentPageId {
            expandedPageIds.insert(parentId)
            if var parent = pages.first(where: { $0.id == parentId }) {
                let alreadyLinked = BlockTreeEngine.flattenBlocks(parent.blocks).contains {
                    $0.block.type == .subpageLink && $0.block.targetPageId == created.id
                }
                if !alreadyLinked {
                    parent.blocks.append(.subpageLink(created.id, title: created.localizedDisplayTitle))
                    _ = try? pageRepository?.savePage(parent)
                }
            }
        }

        reloadAll()
        if selectImmediately {
            selectPage(created.id)
        }
        return created
    }

    public func bindingForPage(id: UUID) -> Binding<BlockPage>? {
        guard pages.contains(where: { $0.id == id }) else { return nil }
        return Binding<BlockPage>(
            get: { [weak self] in
                self?.pages.first(where: { $0.id == id }) ?? BlockPage(id: id, title: L10n.t("无标题页面", "Untitled"))
            },
            set: { [weak self] updated in
                self?.updatePageInMemoryAndScheduleSave(updated)
            }
        )
    }

    public func updatePageInMemoryAndScheduleSave(_ updated: BlockPage, immediate: Bool = false) {
        guard let idx = pages.firstIndex(where: { $0.id == updated.id }) else { return }
        var copy = updated
        copy.updatedAt = Date()
        let previousTitle = pages[idx].title
        let previousIcon = pages[idx].icon
        let previousFav = pages[idx].isFavorite
        let previousParent = pages[idx].parentPageId

        pages[idx] = copy
        if previousTitle != copy.title || previousIcon != copy.icon || previousFav != copy.isFavorite || previousParent != copy.parentPageId {
            pageTree = BlockPageRepository.buildPageTree(from: pages)
            favoritePages = pages.filter(\.isFavorite)
            if previousTitle != copy.title || previousIcon != copy.icon { onPageMetadataChanged?(copy) }
        }
        saveDebounceTasks[copy.id]?.cancel()
        if immediate {
            persistPageNow(copy)
        } else {
            let pageSnapshot = copy
            saveDebounceTasks[copy.id] = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled else { return }
                self?.persistPageNow(pageSnapshot)
            }
        }
    }

    public func flushPendingPageSaves() {
        let pendingIds = Set(saveDebounceTasks.keys)
        for task in saveDebounceTasks.values {
            task.cancel()
        }
        saveDebounceTasks.removeAll()
        for page in pages where pendingIds.contains(page.id) {
            persistPageNow(page)
        }
    }

    private func persistPageNow(_ page: BlockPage) {
        saveDebounceTasks.removeValue(forKey: page.id)
        guard let repo = pageRepository else { return }
        guard let saved = try? repo.savePage(page, duringEditing: true) else { return }
        if cachedPagesById[saved.id] != nil {
            let hadTodos = workspaceTodos.contains(where: { $0.pageId == saved.id })
            let hasTodos = BlockTreeEngine.flattenBlocks(saved.blocks).contains(where: { $0.block.type == .todo })
            if hadTodos || hasTodos {
                workspaceTodos = BlockWorkspaceNoteBridge.extractWorkspaceTodos(from: pages)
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
        if let repo = pageRepository, let updated = try? repo.toggleFavorite(id: pageId) {
            if let idx = pages.firstIndex(where: { $0.id == pageId }) {
                pages[idx] = updated
            }
            reloadAll()
            showToast(updated.isFavorite ? L10n.t("已加入收藏夹", "Added to Favorites") : L10n.t("已取消收藏", "Removed from Favorites"))
        } else if var page = pages.first(where: { $0.id == pageId }) {
            page.isFavorite.toggle()
            updatePageInMemoryAndScheduleSave(page, immediate: true)
        }
    }

    public func toggleFullWidth(pageId: UUID) {
        guard var page = pages.first(where: { $0.id == pageId }) else { return }
        page.isFullWidth.toggle()
        updatePageInMemoryAndScheduleSave(page, immediate: true)
    }

    @discardableResult
    public func duplicatePage(id: UUID, includeSubpages: Bool = true) -> BlockPage? {
        if includeSubpages, let onDuplicatePageTree {
            guard let copyId = onDuplicatePageTree(id) else { return nil }
            return pages.first { $0.id == copyId }
        }
        guard let repo = pageRepository else { return nil }
        flushPendingPageSaves()
        do {
            let duplicated = try repo.duplicatePage(id: id, includeSubpages: includeSubpages)
            if includeSubpages {
                workspaceStore.reloadAll()
                onPageLifecycleChanged?()
            }
            reloadAll()
            selectPage(duplicated.id)
            showToast(L10n.t("已复制页面「\(duplicated.localizedDisplayTitle)」", "Duplicated page \"\(duplicated.localizedDisplayTitle)\""))
            return duplicated
        } catch {
            showToast(error.localizedDescription)
            return nil
        }
    }

    public func movePage(id: UUID, toParent parentPageId: UUID?) {
        guard let repo = pageRepository else { return }
        do {
            _ = try repo.movePage(id: id, toParent: parentPageId)
            if let parentPageId {
                expandedPageIds.insert(parentPageId)
            }
            reloadAll()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func trashPage(id: UUID) {
        flushPendingPageSaves()
        let title = pages.first(where: { $0.id == id })?.localizedDisplayTitle ?? L10n.t("页面", "Page")
        if let repo = pageRepository {
            do {
                try repo.trashPage(id: id)
            } catch {
                showToast(error.localizedDescription)
                return
            }
        } else {
            pages.removeAll { $0.id == id }
        }
        reloadAll()
        onPageLifecycleChanged?()
        showToast(L10n.t("已将「\(title)」移入回收站", "Moved \"\(title)\" to Trash"))
    }

    public func restorePage(id: UUID) {
        guard let repo = pageRepository, let restored = try? repo.restorePage(id: id) else { return }
        reloadAll()
        onPageLifecycleChanged?()
        selectPage(restored.id)
        showToast(L10n.t("已恢复页面「\(restored.localizedDisplayTitle)」", "Restored page \"\(restored.localizedDisplayTitle)\""))
    }

    public func permanentlyDeletePage(id: UUID) {
        _ = try? pageRepository?.permanentlyDeletePage(id: id)
        _ = try? crossLinkRepository?.deleteLinksForEntity(kind: .blockPage, id: id)
        reloadAll()
        onPageLifecycleChanged?()
    }

    public func emptyPageTrash() {
        for page in deletedPages {
            _ = try? pageRepository?.permanentlyDeletePage(id: page.id)
            _ = try? crossLinkRepository?.deleteLinksForEntity(kind: .blockPage, id: page.id)
        }
        reloadAll()
        onPageLifecycleChanged?()
        showToast(L10n.t("已清空页面回收站", "Emptied page trash"))
    }

    // MARK: - Home Command Deck Quick Actions (`Daily Brief`, `Quick Capture`, `Todo Toggle`)

    @discardableResult
    public func openOrCreateTodayDailyBrief() -> BlockPage {
        let todayPrefix = BlockWorkspaceTimeFormatter.todayDateKey()
        if let existing = pages.first(where: { !$0.isDeleted && $0.title.hasPrefix(todayPrefix) }) {
            selectPage(existing.id)
            return existing
        }
        let blueprint = Self.starterBlueprints.first(where: { $0.id == "daily-brief" }) ?? Self.starterBlueprints[0]
        let created = instantiateBlueprint(
            blueprint,
            titleOverride: BlockWorkspaceTimeFormatter.dailyBriefTitle(),
            selectImmediately: true
        )
        showToast(L10n.t("已为你打开今日情报与行动手记", "Opened today's Daily Brief"))
        return created
    }

    public func quickCaptureToDailyBrief(text: String, asTodo: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let brief = openOrCreateTodayDailyBrief()
        guard var latest = pages.first(where: { $0.id == brief.id }) else { return }
        let newBlock: PageBlock = asTodo ? .todo(trimmed, isChecked: false) : .bulletList(trimmed)
        latest.blocks.append(newBlock)
        updatePageInMemoryAndScheduleSave(latest, immediate: true)
        showToast(asTodo ? L10n.t("已添加待办至今日手记", "Added to-do to Daily Brief") : L10n.t("已记录灵感至今日手记", "Captured note to Daily Brief"))
    }

    public func toggleWorkspaceTodo(_ item: BlockWorkspaceTodoItem) {
        guard var page = pages.first(where: { $0.id == item.pageId }) else { return }
        page.blocks = BlockWorkspaceNoteBridge.toggleTodoBlock(blockId: item.blockId, in: page.blocks)
        updatePageInMemoryAndScheduleSave(page, immediate: true)
    }

    // MARK: - Structured Database V2 Creation & Inline Embedding

    @discardableResult
    public func createStructuredDatabase(
        title: String = L10n.t("项目结构化数据库", "Structured Project Database"),
        icon: String = "tablecells",
        colorHex: String = "#007AFF",
        parentPageId: UUID? = nil,
        seedSampleItems: Bool = true,
        selectImmediately: Bool = true
    ) -> WorkspaceDatabase {
        let repository = pageRepository ?? BlockPageRepository(database: workspaceStore.repository.database)
        do {
            let database = try BlockWorkspaceBridge(pages: repository).createStructuredDatabase(
                title: title, icon: icon, colorHex: colorHex, parentPageId: parentPageId,
                seedSampleItems: seedSampleItems
            )
            workspaceStore.reloadAll()
            reloadDatabaseMetadata()
            if selectImmediately && parentPageId == nil { selectDatabase(database.id) }
            return database
        } catch {
            showToast(error.localizedDescription)
            return WorkspaceDatabase(title: title, icon: icon, colorHex: colorHex)
        }
    }

    /// Creates a structured database and places a native database block on the page.
    @discardableResult
    public func embedNewDatabaseInPage(pageId: UUID, title: String = L10n.t("内嵌任务看板", "Embedded Task Board")) -> WorkspaceDatabase? {
        guard let pageRepository else { return nil }
        flushPendingPageSaves()
        do {
            let database = try BlockWorkspaceBridge(pages: pageRepository).embedDatabase(pageId: pageId, title: title)
            workspaceStore.reloadAll()
            reloadAll()
            showToast(L10n.t("已在页面内嵌入多视图数据库「\(database.title)」", "Embedded multi-view database \"\(database.title)\""))
            return database
        } catch {
            showToast(error.localizedDescription)
            return nil
        }
    }

    public func deleteDatabase(id: UUID) {
        workspaceStore.deleteDatabase(id: id)
        _ = try? crossLinkRepository?.deleteLinksForEntity(kind: .workspaceDatabase, id: id)
        reloadDatabaseMetadata()
        if case .database(let currentId) = activeSurface, currentId == id {
            navigateToHome()
        }
    }

    // MARK: - Built-In 6 Notion-Grade Templates & Instantiation

    public static let starterBlueprints = BlockWorkspaceBridge.starterBlueprints

    /// Instantiates a built-in `BlockWorkspaceStarterBlueprint` either as a new page/database or onto an existing target page.
    @discardableResult
    public func instantiateBlueprint(
        _ blueprint: BlockWorkspaceStarterBlueprint,
        titleOverride: String? = nil,
        parentPageId: UUID? = nil,
        applyToExistingPageId: UUID? = nil,
        selectImmediately: Bool = true
    ) -> BlockPage {
        let localized = blueprint.localizedForCurrentLanguage
        guard let pageRepository else {
            return BlockPage(title: titleOverride ?? localized.title, icon: localized.icon)
        }
        flushPendingPageSaves()
        do {
            let result = try BlockWorkspaceBridge(pages: pageRepository).applyTemplate(
                localized, title: titleOverride, parentPageId: parentPageId, targetPageId: applyToExistingPageId
            )
            workspaceStore.reloadAll()
            reloadAll()
            switch result {
            case .page(let page):
                if selectImmediately { selectPage(page.id) }
                showToast(L10n.t("已套用模板「\(localized.title)」", "Applied template \"\(localized.title)\""))
                return page
            case .database(let database):
                if selectImmediately { selectDatabase(database.id) }
                showToast(L10n.t("已创建多视图数据库「\(database.title)」", "Created multi-view database \"\(database.title)\""))
                return BlockPage(title: database.title, icon: database.icon)
            }
        } catch {
            showToast(error.localizedDescription)
            return BlockPage(title: titleOverride ?? localized.title, icon: localized.icon)
        }
    }

    // MARK: - Bidirectional Note / MindMap / Markdown Interop

    @discardableResult
    public func importPageFromNote(_ note: Note, parentPageId: UUID? = nil, selectImmediately: Bool = true) -> BlockPage {
        let draft = BlockPage.fromNote(note, parentPageId: parentPageId)
        guard let pageRepository else { return draft }
        do {
            let saved = try BlockWorkspaceBridge(pages: pageRepository).importNote(note, parentPageId: parentPageId)
            reloadAll()
            if selectImmediately { selectPage(saved.id) }
            let noteTitle = note.title.isEmpty ? L10n.t("无标题", "Untitled") : note.title
            showToast(L10n.t("已从笔记「\(noteTitle)」生成块级页面", "Created block page from note \"\(noteTitle)\""))
            return saved
        } catch {
            showToast(error.localizedDescription)
            return draft
        }
    }

    public func syncOrExportPageToNote(_ page: BlockPage, fallbackFolderId: UUID = UUID()) {
        guard let onSyncPageToNote else {
            if let existing = page.linkedNoteId { onOpenNote?(existing) }
            return
        }
        flushPendingPageSaves()
        do {
            _ = try onSyncPageToNote(page.id, fallbackFolderId)
            reloadAll()
            showToast(L10n.t("已同步至传统笔记，点击顶部徽章可随时跳转", "Synced to Note — click the top badge to jump anytime"))
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func generateMindMap(from page: BlockPage) {
        guard let pageRepository else { return }
        flushPendingPageSaves()
        do {
            let map = try BlockWorkspaceBridge(pages: pageRepository).generateMindMap(pageId: page.id)
            reloadAll()
            if let onCreateMindMapDocument { onCreateMindMapDocument(map) } else { onOpenMindMap?(map.id) }
            showToast(L10n.t("已从当前页面生成 XMind 思维导图（\(map.nodeCount) 个节点）", "Generated XMind mind map from page (\(map.nodeCount) nodes)"))
        } catch {
            showToast(error.localizedDescription)
        }
    }

    /// Resolves `documentId` from SQLite `study_excerpts` when absent and dispatches `(documentId, excerptId, pageIndex)` to `AppState`.
    public func openStudyExcerpt(excerptId: UUID, documentId: UUID?, pageIndex: Int?) {
        var resolvedDocumentId = documentId
        var resolvedPageIndex = pageIndex
        if resolvedDocumentId == nil, let database,
           let excerpt = try? StudyRepository(database: database).fetchExcerpt(id: excerptId) {
            resolvedDocumentId = excerpt.documentId
            if resolvedPageIndex == nil {
                resolvedPageIndex = excerpt.pageIndex
            }
        }
        onOpenStudyExcerpt?(resolvedDocumentId ?? excerptId, excerptId, resolvedPageIndex)
    }

    /// Resolves bidirectional `entity_cross_links` involving `pageId` into human-readable items for the Backlinks popover.
    public func resolvedBacklinks(
        forPageId pageId: UUID,
        availableNotes: [(id: UUID, title: String)] = []
    ) -> [(link: EntityCrossLink, counterpartKind: CrossLinkEntityKind, counterpartId: UUID, title: String)] {
        let currentIsEnglish = L10n.isEnglish
        if let cached = cachedBacklinksByPageId[pageId],
           cached.revision == backlinksRevision,
           cached.notesCount == availableNotes.count,
           cached.isEnglish == currentIsEnglish {
            return cached.entries
        }
        guard let links = try? crossLinkRepository?.links(for: .blockPage, id: pageId), !links.isEmpty else {
            cachedBacklinksByPageId[pageId] = (backlinksRevision, availableNotes.count, currentIsEnglish, [])
            return []
        }
        let notesMap = Dictionary(uniqueKeysWithValues: availableNotes.map { ($0.id, $0.title) })
        let mmRepo = database.map { MindMapRepository(database: $0) }
        let studyRepo = database.map { StudyRepository(database: $0) }

        let resolved: [(link: EntityCrossLink, counterpartKind: CrossLinkEntityKind, counterpartId: UUID, title: String)] = links.map { link in
            let isOutgoing = (link.sourceKind == .blockPage && link.sourceId == pageId)
            let kind = isOutgoing ? link.targetKind : link.sourceKind
            let targetId = isOutgoing ? link.targetId : link.sourceId

            let title: String
            switch kind {
            case .note:
                let raw = notesMap[targetId]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                title = raw.isEmpty ? L10n.t("关联传统笔记", "Linked Note") : raw
            case .blockPage:
                title = cachedPagesById[targetId]?.localizedDisplayTitle ?? L10n.t("关联块级页面", "Linked Block Page")
            case .workspaceDatabase, .workspaceItem:
                title = workspaceStore.databases.first(where: { $0.id == targetId })?.title ?? L10n.t("关联多视图数据库", "Linked Multi-View Database")
            case .mindMap, .mindMapNode:
                title = (try? mmRepo?.fetchDocument(id: targetId))?.title ?? L10n.t("关联 XMind 思维导图", "Linked XMind Mind Map")
            case .studyDocument:
                title = (try? studyRepo?.fetchDocument(id: targetId))?.title ?? L10n.t("关联 Study 精读文献", "Linked Study Document")
            case .studyExcerpt, .studyFlashcard:
                if let excerpt = try? studyRepo?.fetchExcerpt(id: targetId) {
                    let candidate = excerpt.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let quote = excerpt.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let base = !candidate.isEmpty ? candidate : quote
                    title = base.isEmpty ? L10n.t("精读摘录卡片 (第 \(excerpt.pageIndex + 1) 页)", "Study Excerpt Card (P.\(excerpt.pageIndex + 1))") : String(base.prefix(42))
                } else {
                    title = kind.displayName
                }
            case .drawioDiagram:
                title = L10n.t("节点流图", "Node Flow")
            }
            return (link, kind, targetId, title)
        }
        cachedBacklinksByPageId[pageId] = (backlinksRevision, availableNotes.count, currentIsEnglish, resolved)
        return resolved
    }

    public func navigateToCounterpart(kind: CrossLinkEntityKind, id: UUID) {
        switch kind {
        case .note:
            onOpenNote?(id)
        case .blockPage:
            selectPage(id)
        case .workspaceDatabase, .workspaceItem:
            selectDatabase(id)
        case .mindMap, .mindMapNode:
            onOpenMindMap?(id)
        case .studyDocument:
            onOpenStudyExcerpt?(id, nil, nil)
        case .studyExcerpt, .studyFlashcard:
            openStudyExcerpt(excerptId: id, documentId: nil, pageIndex: nil)
        case .drawioDiagram:
            break
        }
    }

    public func markdownText(for page: BlockPage) -> String {
        let dbsById = Dictionary(uniqueKeysWithValues: workspaceStore.databases.map { ($0.id, $0) })
        var itemsByDb: [UUID: [WorkspaceItem]] = [:]
        for entry in BlockTreeEngine.flattenBlocks(page.blocks) where entry.block.type == .inlineDatabase {
            if let dbId = entry.block.inlineDatabaseId {
                itemsByDb[dbId] = (try? workspaceStore.repository.fetchItems(databaseId: dbId)) ?? []
            }
        }
        return BlockWorkspaceNoteBridge.exportRichMarkdown(
            page: page,
            databasesById: dbsById,
            itemsByDatabaseId: itemsByDb
        )
    }

    public func copyMarkdownToClipboard(page: BlockPage) {
        #if canImport(AppKit)
        let md = markdownText(for: page)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        showToast(L10n.t("已复制 Markdown 到剪贴板", "Copied Markdown to clipboard"))
        #endif
    }

    public func exportMarkdownToDisk(page: BlockPage) {
        #if canImport(AppKit)
        let panel = NSSavePanel()
        panel.title = L10n.t("导出页面为 Markdown", "Export Page as Markdown")
        let safeName = page.localizedDisplayTitle
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(safeName).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            let md = markdownText(for: page)
            try? md.write(to: url, atomically: true, encoding: .utf8)
            showToast(L10n.t("已导出 Markdown：\(url.lastPathComponent)", "Exported Markdown: \(url.lastPathComponent)"))
        }
        #endif
    }

    public func importMarkdownFromDisk() {
        #if canImport(AppKit)
        let panel = NSOpenPanel()
        panel.title = L10n.t("导入 Markdown 为块级页面", "Import Markdown as Block Page")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        if panel.runModal() == .OK, let url = panel.url,
           let content = try? String(contentsOf: url, encoding: .utf8) {
            let fallback = url.deletingPathExtension().lastPathComponent
            let parsed = BlockWorkspaceNoteBridge.parseMarkdownIntoPage(markdown: content, fallbackTitle: fallback)
            _ = createPage(
                title: parsed.title,
                icon: "doc.text.fill",
                coverStyle: parsed.coverStyle,
                blocks: parsed.blocks,
                selectImmediately: true
            )
            showToast(L10n.t("已导入「\(parsed.localizedDisplayTitle)」", "Imported \"\(parsed.localizedDisplayTitle)\""))
        }
        #endif
    }

    // MARK: - Toast Feedback

    public func showToast(_ message: String) {
        toastDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            toastMessage = message
        }
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self?.toastMessage = nil
            }
        }
    }

    // MARK: - Initial Sample Workspace Seeding & Persistence Helpers

    private func shouldSeedInitialWorkspace() -> Bool {
        guard let database else { return false }
        if let existing = try? database.metadataValue(forKey: Self.seededWorkspaceMetaKey), !existing.isEmpty {
            return false
        }
        return true
    }

    public func seedStarterWorkspace() {
        if let database {
            try? database.setMetadataValue(Data("1".utf8), forKey: Self.seededWorkspaceMetaKey)
        }

        let welcome = createPage(
            title: L10n.t("Aexus 块级知识与项目空间", "Aexus Block Knowledge & Project Space"),
            icon: "sparkles",
            coverStyle: BlockWorkspaceCoverPreset.paper.rawValue,
            isFullWidth: false,
            blocks: [
                .callout(
                    L10n.t(
                        "欢迎使用原生 Notion 级块工作台：支持 `/` 斜杠菜单、2/3 列并排布局、折叠块、跨页同步块以及内嵌 6 视图结构化数据库。",
                        "Welcome to your native block workspace: `/` slash commands, 2/3-column layouts, toggles, cross-page synced blocks, and inline 6-view structured databases."
                    ),
                    icon: "✨",
                    tone: .yellow
                ),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2(L10n.t("结构化块写作", "Structured Block Writing")),
                        .bulletList(L10n.t("输入 `/` 唤出块命令菜单，支持标题、待办、代码、LaTeX 公式", "Type `/` to open the slash command menu for headings, to-dos, code, and LaTeX")),
                        .bulletList(L10n.t("点击任意块左侧 `⋮⋮` 手柄一键拆分为 2 列或 3 列并排布局", "Click the `⋮⋮` handle on any block to split into 2 or 3 columns")),
                        .todo(L10n.t("体验在页面内勾选待办并在 Home 指挥台实时汇总", "Check off a to-do and see it aggregated live on the Home Deck"), isChecked: false)
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2(L10n.t("跨空间无缝联动", "Seamless Cross-Space Links")),
                        .bulletList(L10n.t("支持与传统 Apple Notes 双向无损互转", "Convert losslessly between Block Pages and Notes")),
                        .bulletList(L10n.t("一键将结构化页面编译为 XMind 7 布局思维导图", "Compile structured pages into XMind 7-layout mind maps in one click")),
                        .todo(L10n.t("点击右上角「模板库」体验 6 套精品工作流蓝图", "Open Templates in the top right to explore 6 curated workflow blueprints"), isChecked: false)
                    ])
                ]),
                .divider(),
                .quote(L10n.t("清晰的结构让复杂的研究与工程自然收敛。", "Clear structure lets complex research and engineering converge naturally."))
            ],
            properties: [
                L10n.t("工作区", "Workspace"): "Aexus Core",
                L10n.t("版本", "Edition"): L10n.t("原生 macOS", "Native macOS")
            ],
            selectImmediately: false
        )
        if let repo = pageRepository {
            _ = try? repo.toggleFavorite(id: welcome.id)
        }

        // Seed one child guide page under Welcome + one Sprint page with an inline multi-view database
        _ = createPage(
            title: L10n.t("多列排版与同步块指南", "Multi-Column & Synced Blocks Guide"),
            icon: "rectangle.split.2x1",
            coverStyle: BlockWorkspaceCoverPreset.dusk.rawValue,
            parentPageId: welcome.id,
            blocks: [
                .heading2(L10n.t("多列并排与跨页同步", "Columns & Cross-Page Sync")),
                .paragraph(L10n.t("你可以自由拖拽分栏分隔条调节列宽比例，或将常用段落转为同步块在多篇文档间实时镜像同步。", "Drag column dividers to adjust width ratios freely, or turn reusable sections into Synced Blocks mirrored live across pages.")),
                .toggle(L10n.t("快捷键速查", "Markdown Shortcuts"), isExpanded: true, children: [
                    .bulletList(L10n.t("输入 `# `、`## `、`### ` 自动转为各级标题", "Type `# `, `## `, or `### ` for headings")),
                    .bulletList(L10n.t("输入 `[] ` 自动转为待办事项，输入 `> ` 转为引用块", "Type `[] ` for to-dos and `> ` for quotes"))
                ])
            ],
            selectImmediately: false
        )

        if let sprintBp = Self.starterBlueprints.first(where: { $0.id == "product-sprint" }) {
            _ = instantiateBlueprint(sprintBp, selectImmediately: false)
        }

        expandedPageIds.insert(welcome.id)
        reloadAll()
        activeSurface = .home
    }

    private func syncCrossLinks(for page: BlockPage) {
        guard let crossRepo = crossLinkRepository else { return }
        var targets: [CrossLinkEndpoint] = []
        if let noteId = page.linkedNoteId {
            targets.append(CrossLinkEndpoint(kind: .note, id: noteId))
        }
        for entry in BlockTreeEngine.flattenBlocks(page.blocks) {
            switch entry.block.type {
            case .inlineDatabase:
                if let dbId = entry.block.inlineDatabaseId {
                    targets.append(CrossLinkEndpoint(kind: .workspaceDatabase, id: dbId))
                }
            case .studyExcerptEmbed:
                if let exId = entry.block.embeddedEntityId {
                    targets.append(CrossLinkEndpoint(kind: .studyExcerpt, id: exId))
                }
            case .mindMapEmbed:
                if let mmId = entry.block.embeddedEntityId {
                    targets.append(CrossLinkEndpoint(kind: .mindMap, id: mmId))
                }
            case .subpageLink:
                if let subId = entry.block.targetPageId {
                    targets.append(CrossLinkEndpoint(kind: .blockPage, id: subId))
                }
            default:
                break
            }
        }
        guard lastSyncedCrossLinkTargetsByPageId[page.id] != targets else { return }
        lastSyncedCrossLinkTargetsByPageId[page.id] = targets
        for target in targets {
            _ = try? crossRepo.link(
                from: CrossLinkEndpoint(kind: .blockPage, id: page.id),
                to: target,
                relation: .reference
            )
        }
        invalidateBacklinksCache()
    }

    private func recordRecentPage(_ id: UUID) {
        if recentPageIds.first == id { return }
        recentPageIds.removeAll { $0 == id }
        recentPageIds.insert(id, at: 0)
        if recentPageIds.count > 16 {
            recentPageIds = Array(recentPageIds.prefix(16))
        }
        scheduleUIStatePersist()
    }

    private func persistExpandedIds() {
        scheduleUIStatePersist()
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
        if let rawExpanded = UserDefaults.standard.stringArray(forKey: Self.expandedDefaultsKey) {
            self.expandedPageIds = Set(rawExpanded.compactMap(UUID.init(uuidString:)))
        }
        if let rawRecent = UserDefaults.standard.stringArray(forKey: Self.recentPagesDefaultsKey) {
            self.recentPageIds = rawRecent.compactMap(UUID.init(uuidString:))
        }
    }
}
