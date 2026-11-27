import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Starter Blueprint Model (6 Built-in Notion-Grade Page + Database Templates)

public struct BlockWorkspaceStarterBlueprint: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: BlockWorkspaceTemplateCategory
    public let icon: String
    public let tintHex: String
    public let coverPreset: BlockWorkspaceCoverPreset
    public let isFullWidth: Bool
    public let createsStandaloneDatabase: Bool
    public let embedsInlineDatabase: Bool
    public let previewBlocks: [PageBlock]
    public let defaultProperties: [String: String]

    public init(
        id: String,
        title: String,
        subtitle: String,
        category: BlockWorkspaceTemplateCategory,
        icon: String,
        tintHex: String,
        coverPreset: BlockWorkspaceCoverPreset,
        isFullWidth: Bool = false,
        createsStandaloneDatabase: Bool = false,
        embedsInlineDatabase: Bool = false,
        previewBlocks: [PageBlock],
        defaultProperties: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.icon = icon
        self.tintHex = tintHex
        self.coverPreset = coverPreset
        self.isFullWidth = isFullWidth
        self.createsStandaloneDatabase = createsStandaloneDatabase
        self.embedsInlineDatabase = embedsInlineDatabase
        self.previewBlocks = previewBlocks
        self.defaultProperties = defaultProperties
    }
}

// MARK: - BlockWorkspaceStore (Central Observable Coordinator for `.workspace` / `.blockWorkspace`)

@MainActor
public final class BlockWorkspaceStore: ObservableObject {
    // MARK: Core Dependencies
    public let database: DatabaseManager?
    public let pageRepository: BlockPageRepository?
    public let crossLinkRepository: CrossLinkRepository?
    public let workspaceStore: WorkspaceStore

    // MARK: Published State
    @Published public private(set) var pages: [BlockPage] = []
    @Published public private(set) var pageTree: [BlockPageTreeNode] = []
    @Published public private(set) var favoritePages: [BlockPage] = []
    @Published public private(set) var templatePages: [BlockPage] = []
    @Published public private(set) var deletedPages: [BlockPage] = []
    @Published public private(set) var workspaceTodos: [BlockWorkspaceTodoItem] = []

    @Published public var activeSurface: BlockWorkspaceActiveSurface = .home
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
    public var onCreateOrUpdateNote: ((Note) -> UUID?)?
    public var onOpenMindMap: ((UUID) -> Void)?
    public var onCreateMindMapFromPage: ((BlockPage) -> Void)?
    public var onCreateMindMapDocument: ((MindMapDocument) -> Void)?
    public var onSendPageToStudy: ((BlockPage) -> Void)?
    public var onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)?

    // MARK: Internal Bookkeeping
    private var cancellables: Set<AnyCancellable> = []
    private var hasBootstrapped: Bool = false
    private var saveDebounceTasks: [UUID: Task<Void, Never>] = [:]
    private var toastDismissTask: Task<Void, Never>?
    private var isGeneratingMindMap: Bool = false
    private var didCompileMindMapInReentrantCall: Bool = false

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

        workspaceStore.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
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
        Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0) })
    }

    public var activePage: BlockPage? {
        guard case .page(let id) = activeSurface else { return nil }
        return pages.first(where: { $0.id == id })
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
        return pages.first(where: { $0.id == pid })
    }

    public var recentPages: [BlockPage] {
        let byId = pagesById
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
        if let repo = pageRepository, let chain = try? repo.fetchBreadcrumbs(pageId: pageId), !chain.isEmpty {
            return chain
        }
        let byId = pagesById
        guard let start = byId[pageId] else { return [] }
        var chain: [BlockPage] = [start]
        var visited: Set<UUID> = [pageId]
        var cursor = start.parentPageId
        while let pid = cursor, visited.insert(pid).inserted, let parent = byId[pid] {
            chain.append(parent)
            cursor = parent.parentPageId
        }
        return chain.reversed()
    }

    // MARK: - Navigation

    public var canGoBack: Bool { navigationHistory.canGoBack }
    public var canGoForward: Bool { navigationHistory.canGoForward }

    public func navigateToHome() {
        activeSurface = .home
        navigationHistory.visit(.home)
    }

    public func selectPage(_ pageId: UUID) {
        guard pages.contains(where: { $0.id == pageId }) else { return }
        activeSurface = .page(pageId)
        navigationHistory.visit(.page(pageId))
        recordRecentPage(pageId)
        // Expand ancestors so the selected page is visible in the sidebar tree
        let crumbs = breadcrumbs(for: pageId)
        for ancestor in crumbs.dropLast() {
            expandedPageIds.insert(ancestor.id)
        }
    }

    public func selectDatabase(_ databaseId: UUID) {
        guard workspaceStore.databases.contains(where: { $0.id == databaseId }) else { return }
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
            if case .database(let dbId) = prev {
                workspaceStore.selectDatabase(dbId)
            }
            activeSurface = prev
        }
    }

    public func goForward() {
        if let next = navigationHistory.goForward() {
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
        title: String = "无标题页面",
        icon: String = "doc.richtext",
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
                    parent.blocks.append(.subpageLink(created.id, title: created.displayTitle))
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
                self?.pages.first(where: { $0.id == id }) ?? BlockPage(id: id, title: "Untitled")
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
        }
        workspaceTodos = BlockWorkspaceNoteBridge.extractWorkspaceTodos(from: pages)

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
        for (_, task) in saveDebounceTasks {
            task.cancel()
        }
        saveDebounceTasks.removeAll()
        guard let repo = pageRepository else { return }
        for page in pages {
            _ = try? repo.savePage(page)
        }
    }

    private func persistPageNow(_ page: BlockPage) {
        guard let repo = pageRepository else { return }
        _ = try? repo.savePage(page)
        syncCrossLinks(for: page)
    }

    public func renamePage(id: UUID, newTitle: String) {
        guard var page = pages.first(where: { $0.id == id }) else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        page.title = trimmed.isEmpty ? "无标题页面" : trimmed
        updatePageInMemoryAndScheduleSave(page, immediate: true)
    }

    public func toggleFavorite(pageId: UUID) {
        if let repo = pageRepository, let updated = try? repo.toggleFavorite(id: pageId) {
            if let idx = pages.firstIndex(where: { $0.id == pageId }) {
                pages[idx] = updated
            }
            reloadAll()
            showToast(updated.isFavorite ? "已加入收藏夹" : "已取消收藏")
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
        guard let repo = pageRepository,
              let duplicated = try? repo.duplicatePage(id: id, includeSubpages: includeSubpages) else {
            return nil
        }
        reloadAll()
        selectPage(duplicated.id)
        showToast("已复制页面「\(duplicated.displayTitle)」")
        return duplicated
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
        let title = pages.first(where: { $0.id == id })?.displayTitle ?? "页面"
        if let repo = pageRepository {
            try? repo.trashPage(id: id)
        } else {
            pages.removeAll { $0.id == id }
        }
        reloadAll()
        showToast("已将「\(title)」移入回收站")
    }

    public func restorePage(id: UUID) {
        guard let repo = pageRepository, let restored = try? repo.restorePage(id: id) else { return }
        reloadAll()
        selectPage(restored.id)
        showToast("已恢复页面「\(restored.displayTitle)」")
    }

    public func permanentlyDeletePage(id: UUID) {
        _ = try? pageRepository?.permanentlyDeletePage(id: id)
        _ = try? crossLinkRepository?.deleteLinksForEntity(kind: .blockPage, id: id)
        reloadAll()
    }

    public func emptyPageTrash() {
        for page in deletedPages {
            _ = try? pageRepository?.permanentlyDeletePage(id: page.id)
            _ = try? crossLinkRepository?.deleteLinksForEntity(kind: .blockPage, id: page.id)
        }
        reloadAll()
        showToast("已清空页面回收站")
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
        showToast("已为你打开今日情报与行动手记")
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
        showToast(asTodo ? "已添加待办至今日手记" : "已记录灵感至今日手记")
    }

    public func toggleWorkspaceTodo(_ item: BlockWorkspaceTodoItem) {
        guard var page = pages.first(where: { $0.id == item.pageId }) else { return }
        page.blocks = BlockWorkspaceNoteBridge.toggleTodoBlock(blockId: item.blockId, in: page.blocks)
        updatePageInMemoryAndScheduleSave(page, immediate: true)
    }

    // MARK: - Structured Database V2 Creation & Inline Embedding

    @discardableResult
    public func createStructuredDatabase(
        title: String = "项目结构化数据库",
        icon: String = "tablecells",
        colorHex: String = "#007AFF",
        parentPageId: UUID? = nil,
        seedSampleItems: Bool = true,
        selectImmediately: Bool = true
    ) -> WorkspaceDatabase {
        let modulePropId = UUID()
        let optCore = PropertyOption(label: "Core Engine", colorHex: "#007AFF")
        let optUI = PropertyOption(label: "Native UI", colorHex: "#AF52DE")
        let optQA = PropertyOption(label: "QA & Polish", colorHex: "#34C759")
        let pointsPropId = UUID()
        let specURLPropId = UUID()

        let db: WorkspaceDatabase = workspaceStore.createDatabase(
            title: title,
            icon: icon,
            colorHex: colorHex,
            defaultView: .board
        ) ?? WorkspaceDatabase(title: title, icon: icon, colorHex: colorHex, defaultViewType: .board)

        var enrichedProps = db.properties
        enrichedProps.append(
            DatabasePropertySchema(
                id: modulePropId,
                name: "Module",
                type: .select,
                options: [optCore, optUI, optQA],
                isVisibleInTable: true,
                isVisibleInCard: true
            )
        )
        enrichedProps.append(
            DatabasePropertySchema(
                id: pointsPropId,
                name: "Points",
                type: .number,
                isVisibleInTable: true,
                isVisibleInCard: true
            )
        )
        enrichedProps.append(
            DatabasePropertySchema(
                id: specURLPropId,
                name: "Spec Link",
                type: .url,
                isVisibleInTable: true,
                isVisibleInCard: false
            )
        )
        _ = try? workspaceStore.repository.updateProperties(databaseId: db.id, properties: enrichedProps)

        // Persist V2 6-view tabs + Formula column + summaries
        let tabs = DatabaseAdvancedConfig.defaultSixViewTabs(defaultType: .board)
        let scoreFormula = FormulaPropertySpec(
            name: "Weighted Score",
            expression: "if(prop(\"Completed\"), prop(\"Points\") * 10, prop(\"Points\") * 5)",
            format: .number(decimals: 0),
            isVisibleInTable: true
        )
        let config = DatabaseAdvancedConfig(
            activeViewTabId: tabs.first?.id,
            activeViewType: .board,
            viewTabs: tabs,
            columnSummaries: [
                FilterFieldTarget.title.storageKey: .countAll,
                FilterFieldTarget.isCompleted.storageKey: .checkedPercent,
                FilterFieldTarget.property(pointsPropId).storageKey: .sum
            ],
            formulas: [scoreFormula]
        )
        try? workspaceStore.repository.saveAdvancedConfig(config, forDatabase: db.id)
        if let parentPageId {
            try? workspaceStore.repository.setParentPageId(parentPageId, forDatabase: db.id)
        }

        if seedSampleItems, let latestDb = try? workspaceStore.repository.fetchDatabase(id: db.id) {
            let cols = latestDb.sortedColumns
            let todoCol = cols.first?.id ?? UUID()
            let doingCol = (cols.count > 1 ? cols[1].id : todoCol)
            let doneCol = cols.last?.id ?? todoCol
            let now = Date()

            let samples: [WorkspaceItem] = [
                WorkspaceItem(
                    databaseId: db.id,
                    title: "定义领域模型与 SQLite Schema 契约",
                    notes: "确保与既有数据 100% 无损兼容。",
                    columnId: doneCol,
                    sortOrder: 0,
                    isCompleted: true,
                    completedAt: now,
                    dueDate: Calendar.current.date(byAdding: .day, value: -1, to: now),
                    priority: .high,
                    tags: ["architecture"],
                    propertyValues: [
                        modulePropId: .select(optCore.id),
                        pointsPropId: .number(5)
                    ]
                ),
                WorkspaceItem(
                    databaseId: db.id,
                    title: "打磨多视图联动与 120Hz 交互动效",
                    notes: "支持 Table / Board / Timeline / Calendar / Gallery / List 无缝切换。",
                    columnId: doingCol,
                    sortOrder: 1,
                    isCompleted: false,
                    dueDate: Calendar.current.date(byAdding: .day, value: 2, to: now),
                    priority: .high,
                    isFlagged: true,
                    tags: ["ux", "macos"],
                    propertyValues: [
                        modulePropId: .select(optUI.id),
                        pointsPropId: .number(8)
                    ]
                ),
                WorkspaceItem(
                    databaseId: db.id,
                    title: "补充端到端回归单测与导出校验",
                    notes: "覆盖复合过滤、公式求值与 Markdown 导出。",
                    columnId: todoCol,
                    sortOrder: 2,
                    isCompleted: false,
                    dueDate: Calendar.current.date(byAdding: .day, value: 5, to: now),
                    priority: .medium,
                    tags: ["testing"],
                    propertyValues: [
                        modulePropId: .select(optQA.id),
                        pointsPropId: .number(3)
                    ]
                )
            ]
            for item in samples {
                _ = try? workspaceStore.repository.saveItem(item)
            }
        }

        workspaceStore.reloadAll()
        reloadDatabaseMetadata()

        let refreshed = workspaceStore.databases.first(where: { $0.id == db.id }) ?? db
        if selectImmediately && parentPageId == nil {
            selectDatabase(refreshed.id)
        }
        return refreshed
    }

    /// Creates a new multi-view `WorkspaceDatabase` and embeds it as an `.inlineDatabase` block inside `pageId`.
    @discardableResult
    public func embedNewDatabaseInPage(pageId: UUID, title: String = "内嵌任务看板") -> WorkspaceDatabase? {
        guard var page = pages.first(where: { $0.id == pageId }) else { return nil }
        let db = createStructuredDatabase(
            title: title,
            icon: "rectangle.split.3x1",
            colorHex: "#007AFF",
            parentPageId: pageId,
            seedSampleItems: true,
            selectImmediately: false
        )
        page.blocks.append(.inlineDatabase(db.id, title: db.title))
        updatePageInMemoryAndScheduleSave(page, immediate: true)
        reloadDatabaseMetadata()
        showToast("已在页面内嵌入多视图数据库「\(db.title)」")
        return db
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

    public static let starterBlueprints: [BlockWorkspaceStarterBlueprint] = [
        BlockWorkspaceStarterBlueprint(
            id: "daily-brief",
            title: "今日情报与行动手记",
            subtitle: "聚合每日三要事、跨模块精读摘录与快速复盘，让一天专注有序。",
            category: .essentials,
            icon: "sun.max.fill",
            tintHex: "#FF9500",
            coverPreset: .sand,
            isFullWidth: false,
            previewBlocks: [
                .callout("聚焦高价值信号：记录今日最关键的判断、待办与文献溯源。", icon: "☀️", tone: .orange),
                .heading2("今日关键三要事"),
                .todo("推进最核心的架构或研究突破", isChecked: false),
                .todo("审阅 MarginNote 精读摘录并沉淀结论", isChecked: false),
                .todo("晚间 10 分钟清空收件箱与明日排期", isChecked: false),
                .divider(),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading3("关键线索与灵感"),
                        .bulletList("记录随时浮现的设计直觉与证据链接")
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading3("决策与风险备忘"),
                        .bulletList("明确取舍依据与边界条件")
                    ])
                ]),
                .quote("少一点碎片忙碌，多一点可复利的深度产出。")
            ],
            defaultProperties: ["Type": "Daily Brief", "Status": "Active"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "product-sprint",
            title: "产品研发冲刺工作台",
            subtitle: "多列目标对齐 + 页面内直接嵌入 6 视图任务数据库（看板/表格/甘特时间线）。",
            category: .engineering,
            icon: "rocket.fill",
            tintHex: "#007AFF",
            coverPreset: .ocean,
            isFullWidth: true,
            embedsInlineDatabase: true,
            previewBlocks: [
                .callout("冲刺北极星：用一页统合产品目标、验收红线与实时多视图研发看板。", icon: "🚀", tone: .blue),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2("核心交付目标"),
                        .bulletList("端到端打通核心用户工作流"),
                        .bulletList("保持 120Hz 丝滑帧率与零数据回归")
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2("发布验收标准"),
                        .todo("核心模块单元测试 100% 绿灯", isChecked: true),
                        .todo("深浅色 Apple Notes 质感走查通过", isChecked: false)
                    ])
                ]),
                .divider(),
                .heading2("冲刺任务多视图数据库")
            ],
            defaultProperties: ["Cycle": "Sprint 1", "Owner": "Core Team"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "paper-deep-read",
            title: "学术论文精读与复现矩阵",
            subtitle: "结构化拆解研究问题、核心方法、双栏证据对照与可折叠假设验证清单。",
            category: .research,
            icon: "sparkles.rectangle.stack",
            tintHex: "#AF52DE",
            coverPreset: .dusk,
            isFullWidth: false,
            previewBlocks: [
                .callout("先用自己的话复述核心机制，再判断哪些假设值得动手实验验证。", icon: "🔬", tone: .purple),
                .heading2("1. 核心问题与核心贡献"),
                .bulletList("作者试图解决什么本质瓶颈？与既有范式的边界差异是什么？"),
                .heading2("2. 方法机制与证据对照"),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading3("关键算法 / 架构设计"),
                        .bulletList("输入表征与目标函数构造"),
                        .equation("\\mathcal{L}_{\\text{total}} = \\mathcal{L}_{\\text{task}} + \\lambda \\|\\theta\\|_2^2")
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading3("实验增益与适用边界"),
                        .bulletList("主实验消融增益与算力开销"),
                        .bulletList("潜在失效场景与极端条件")
                    ])
                ]),
                .toggle("展开：待复现实验与延伸 Idea", isExpanded: true, children: [
                    .todo("在本地跑通最小基线对比实验", isChecked: false),
                    .todo("将核心定理与批注推送至 Study 闪卡复习", isChecked: false)
                ])
            ],
            defaultProperties: ["Domain": "AI / Systems", "Venue": "2026", "Reading Status": "Deep Reading"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "engineering-rfc",
            title: "系统架构设计提案 (RFC)",
            subtitle: "含三列备选方案权衡分栏、代码接口契约、复杂度公式与上线检查单。",
            category: .engineering,
            icon: "cpu.fill",
            tintHex: "#5856D6",
            coverPreset: .midnight,
            isFullWidth: true,
            previewBlocks: [
                .callout("提案摘要：明确要解决的系统瓶颈、数据不变量与向后兼容迁移策略。", icon: "🧭", tone: .purple),
                .heading2("备选架构方案对比"),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.34, blocks: [
                        .heading3("方案 A · 保守演进"),
                        .bulletList("优点：改动面最小"),
                        .bulletList("局限：扩展性受限")
                    ]),
                    PageColumn(widthRatio: 0.33, blocks: [
                        .heading3("方案 B · 纯原生重构（推荐）"),
                        .bulletList("优点：零外部依赖、SQLite WAL 强一致"),
                        .bulletList("代价：需补齐迁移单测")
                    ]),
                    PageColumn(widthRatio: 0.33, blocks: [
                        .heading3("风险与回滚预案"),
                        .todo("验证老版本数据无损升级", isChecked: true),
                        .todo("压测千级节点渲染延迟 < 8ms", isChecked: false)
                    ])
                ]),
                .heading2("核心接口契约示例"),
                .codeBlock("public protocol WorkspaceBridgeProtocol: Sendable {\n    func syncCrossSpaceEntities() async throws\n}", language: "swift"),
                .divider(),
                .todo("完成跨团队架构评审并冻结签名", isChecked: false)
            ],
            defaultProperties: ["RFC": "RFC-001", "Status": "Draft"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "weekly-review",
            title: "每周复盘与能量手账",
            subtitle: "盘点本周高光成果、能量充放电对照与下周聚焦目标。",
            category: .reflection,
            icon: "leaf.fill",
            tintHex: "#34C759",
            coverPreset: .sage,
            isFullWidth: false,
            previewBlocks: [
                .callout("给过去一周清晰的收尾，为下一周腾出心流空间。", icon: "🌿", tone: .green),
                .heading2("本周三个高光收获"),
                .numberedList("完成了哪项最有价值的核心交付？"),
                .numberedList("验证了哪一个关键认知或方法？"),
                .numberedList("有哪些值得记录的协作瞬间？"),
                .heading2("精力与节奏审计"),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .callout("让我进入心流与充电的事", icon: "⚡", tone: .green),
                        .bulletList("大块无打扰的深度构建时间")
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .callout("消耗注意力且需精简的事", icon: "🧹", tone: .yellow),
                        .bulletList("碎片化上下文切换")
                    ])
                ]),
                .heading2("下周只抓三件事"),
                .todo("头号里程碑闭环", isChecked: false),
                .todo("保持深度阅读与闪卡巩固", isChecked: false),
                .todo("留出运动与恢复空间", isChecked: false)
            ],
            defaultProperties: ["Cadence": "Weekly", "Mood": "Focused"]
        ),
        BlockWorkspaceStarterBlueprint(
            id: "structured-project-db",
            title: "全屏 6 视图项目数据库",
            subtitle: "独立创建支持 Board 看板、Table 表格、Timeline 甘特图、Calendar 日历、Gallery 画廊与公式汇总的数据库。",
            category: .databases,
            icon: "tablecells.fill",
            tintHex: "#00C7BE",
            coverPreset: .aurora,
            isFullWidth: true,
            createsStandaloneDatabase: true,
            previewBlocks: [
                .callout("包含 6 种实时联动视图（Board / Table / Timeline / List / Calendar / Gallery）、自定义属性列与自动公式汇总。", icon: "📊", tone: .blue)
            ]
        )
    ]

    /// Instantiates a built-in `BlockWorkspaceStarterBlueprint` either as a new page/database or onto an existing target page.
    @discardableResult
    public func instantiateBlueprint(
        _ blueprint: BlockWorkspaceStarterBlueprint,
        titleOverride: String? = nil,
        parentPageId: UUID? = nil,
        applyToExistingPageId: UUID? = nil,
        selectImmediately: Bool = true
    ) -> BlockPage {
        if blueprint.createsStandaloneDatabase && applyToExistingPageId == nil {
            let db = createStructuredDatabase(
                title: titleOverride ?? blueprint.title,
                icon: blueprint.icon,
                colorHex: blueprint.tintHex,
                parentPageId: nil,
                seedSampleItems: true,
                selectImmediately: selectImmediately
            )
            showToast("已创建多视图数据库「\(db.title)」")
            return BlockPage(title: db.title, icon: db.icon)
        }

        var blocks = blueprint.previewBlocks.map(BlockTreeEngine.cloneWithFreshIDs)

        if let targetId = applyToExistingPageId, var existing = pages.first(where: { $0.id == targetId }) {
            if blueprint.embedsInlineDatabase {
                let db = createStructuredDatabase(
                    title: "\(titleOverride ?? blueprint.title) · 任务看板",
                    icon: "rectangle.split.3x1",
                    colorHex: blueprint.tintHex,
                    parentPageId: existing.id,
                    seedSampleItems: true,
                    selectImmediately: false
                )
                blocks.append(.inlineDatabase(db.id, title: db.title))
            }
            existing.title = titleOverride ?? blueprint.title
            existing.icon = blueprint.icon
            existing.coverStyle = blueprint.coverPreset.rawValue
            existing.isFullWidth = blueprint.isFullWidth
            existing.blocks = blocks
            for (k, v) in blueprint.defaultProperties {
                existing.properties[k] = v
            }
            updatePageInMemoryAndScheduleSave(existing, immediate: true)
            reloadDatabaseMetadata()
            if selectImmediately {
                selectPage(existing.id)
            }
            showToast("已套用模板「\(blueprint.title)」")
            return existing
        }

        let created = createPage(
            title: titleOverride ?? blueprint.title,
            icon: blueprint.icon,
            coverStyle: blueprint.coverPreset.rawValue,
            parentPageId: parentPageId,
            isFullWidth: blueprint.isFullWidth,
            blocks: blocks,
            properties: blueprint.defaultProperties,
            selectImmediately: false
        )

        if blueprint.embedsInlineDatabase, var mutableCreated = pages.first(where: { $0.id == created.id }) {
            let db = createStructuredDatabase(
                title: "\(mutableCreated.displayTitle) · 冲刺看板",
                icon: "rectangle.split.3x1",
                colorHex: blueprint.tintHex,
                parentPageId: mutableCreated.id,
                seedSampleItems: true,
                selectImmediately: false
            )
            mutableCreated.blocks.append(.inlineDatabase(db.id, title: db.title))
            updatePageInMemoryAndScheduleSave(mutableCreated, immediate: true)
            reloadDatabaseMetadata()
        }

        if selectImmediately {
            selectPage(created.id)
        }
        return pages.first(where: { $0.id == created.id }) ?? created
    }

    // MARK: - Bidirectional Note / MindMap / Markdown Interop

    /// Imports a traditional `Note` into a structured `BlockPage` and records bidirectional `entity_cross_links`.
    @discardableResult
    public func importPageFromNote(_ note: Note, parentPageId: UUID? = nil, selectImmediately: Bool = true) -> BlockPage {
        let converted = BlockWorkspaceNoteBridge.makeBlockPage(from: note, parentPageId: parentPageId)
        let saved: BlockPage
        if let repo = pageRepository,
           let persisted = try? repo.createPage(
               title: converted.title,
               icon: converted.icon,
               coverStyle: BlockWorkspaceCoverPreset.paper.rawValue,
               parentPageId: parentPageId,
               isFavorite: converted.isFavorite,
               blocks: converted.blocks,
               properties: converted.properties,
               linkedNoteId: note.id
           ) {
            saved = persisted
        } else {
            saved = converted
            pages.append(saved)
        }

        _ = try? crossLinkRepository?.link(
            sourceKind: .blockPage,
            sourceId: saved.id,
            targetKind: .note,
            targetId: note.id,
            relation: .derivedFrom
        )
        reloadAll()
        if selectImmediately {
            selectPage(saved.id)
        }
        showToast("已从笔记「\(note.title.isEmpty ? "Untitled" : note.title)」生成块级页面")
        return saved
    }

    /// Exports or syncs `page` into a traditional `Note` via `onCreateOrUpdateNote`, binding `linkedNoteId` & cross-link.
    public func syncOrExportPageToNote(_ page: BlockPage, fallbackFolderId: UUID = UUID()) {
        if let existingNoteId = page.linkedNoteId, onCreateOrUpdateNote == nil {
            onOpenNote?(existingNoteId)
            return
        }
        let noteDraft = BlockWorkspaceNoteBridge.makeNote(from: page, fallbackFolderId: fallbackFolderId)
        if let resultNoteId = onCreateOrUpdateNote?(noteDraft) {
            if var updatedPage = pages.first(where: { $0.id == page.id }) {
                updatedPage.linkedNoteId = resultNoteId
                updatePageInMemoryAndScheduleSave(updatedPage, immediate: true)
            }
            _ = try? crossLinkRepository?.link(
                sourceKind: .blockPage,
                sourceId: page.id,
                targetKind: .note,
                targetId: resultNoteId,
                relation: .synced
            )
            showToast("已同步至传统笔记，点击顶部徽章可随时跳转")
        } else if let existingId = page.linkedNoteId {
            onOpenNote?(existingId)
        }
    }

    /// Compiles `page` into a standalone XMind `MindMapDocument` and dispatches to MindMap Studio.
    /// Re-entrancy safe even when `AppState` wires `onCreateMindMapFromPage` back into `generateMindMap(from:)`.
    public func generateMindMap(from page: BlockPage) {
        if !isGeneratingMindMap, let customHandler = onCreateMindMapFromPage {
            isGeneratingMindMap = true
            didCompileMindMapInReentrantCall = false
            defer { isGeneratingMindMap = false }
            customHandler(page)
            if !didCompileMindMapInReentrantCall {
                showToast("已生成关联思维导图")
            }
            return
        }
        didCompileMindMapInReentrantCall = true
        let mapDoc = BlockWorkspaceNoteBridge.compileToMindMap(page)
        if let database {
            let mmRepo = MindMapRepository(database: database)
            _ = try? mmRepo.saveDocument(mapDoc)
            _ = try? crossLinkRepository?.link(
                sourceKind: .blockPage,
                sourceId: page.id,
                targetKind: .mindMap,
                targetId: mapDoc.id,
                relation: .compiledTo
            )
            // Embed a clickable `.mindMapEmbed` card at the bottom of the page if not already embedded
            if var latest = pages.first(where: { $0.id == page.id }) {
                let alreadyEmbedded = BlockTreeEngine.flattenBlocks(latest.blocks).contains {
                    $0.block.type == .mindMapEmbed && $0.block.embeddedEntityId == mapDoc.id
                }
                if !alreadyEmbedded {
                    latest.blocks.append(.mindMapEmbed(mindMapId: mapDoc.id, title: mapDoc.title, summary: "\(mapDoc.nodeCount) 个主题节点"))
                    updatePageInMemoryAndScheduleSave(latest, immediate: true)
                }
            }
        }
        if let onCreateDoc = onCreateMindMapDocument {
            onCreateDoc(mapDoc)
        } else {
            onOpenMindMap?(mapDoc.id)
        }
        showToast("已从当前页面生成 XMind 思维导图（\(mapDoc.nodeCount) 个节点）")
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
        guard let links = try? crossLinkRepository?.links(for: .blockPage, id: pageId), !links.isEmpty else {
            return []
        }
        let notesMap = Dictionary(uniqueKeysWithValues: availableNotes.map { ($0.id, $0.title) })
        let mmRepo = database.map { MindMapRepository(database: $0) }
        let studyRepo = database.map { StudyRepository(database: $0) }

        return links.map { link in
            let isOutgoing = (link.sourceKind == .blockPage && link.sourceId == pageId)
            let kind = isOutgoing ? link.targetKind : link.sourceKind
            let targetId = isOutgoing ? link.targetId : link.sourceId

            let title: String
            switch kind {
            case .note:
                let raw = notesMap[targetId]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                title = raw.isEmpty ? "关联传统笔记" : raw
            case .blockPage:
                title = pages.first(where: { $0.id == targetId })?.displayTitle ?? "关联块级页面"
            case .workspaceDatabase, .workspaceItem:
                title = workspaceStore.databases.first(where: { $0.id == targetId })?.title ?? "关联多视图数据库"
            case .mindMap, .mindMapNode:
                title = (try? mmRepo?.fetchDocument(id: targetId))?.title ?? "关联 XMind 思维导图"
            case .studyDocument:
                title = (try? studyRepo?.fetchDocument(id: targetId))?.title ?? "关联 Study 精读文献"
            case .studyExcerpt, .studyFlashcard:
                if let excerpt = try? studyRepo?.fetchExcerpt(id: targetId) {
                    let candidate = excerpt.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let quote = excerpt.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let base = !candidate.isEmpty ? candidate : quote
                    title = base.isEmpty ? "精读摘录卡片 (P.\(excerpt.pageIndex + 1))" : String(base.prefix(42))
                } else {
                    title = kind.displayName
                }
            case .drawioDiagram:
                title = "Draw.io 架构图表"
            }
            return (link, kind, targetId, title)
        }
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
        showToast("已复制 Markdown 到剪贴板")
        #endif
    }

    public func exportMarkdownToDisk(page: BlockPage) {
        #if canImport(AppKit)
        let panel = NSSavePanel()
        panel.title = "导出页面为 Markdown"
        let safeName = page.displayTitle
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(safeName).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            let md = markdownText(for: page)
            try? md.write(to: url, atomically: true, encoding: .utf8)
            showToast("已导出 Markdown：\(url.lastPathComponent)")
        }
        #endif
    }

    public func importMarkdownFromDisk() {
        #if canImport(AppKit)
        let panel = NSOpenPanel()
        panel.title = "导入 Markdown 为块级页面"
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
            showToast("已导入「\(parsed.displayTitle)」")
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
            title: "Aexus 块级知识与项目空间",
            icon: "sparkles",
            coverStyle: BlockWorkspaceCoverPreset.paper.rawValue,
            isFullWidth: false,
            blocks: [
                .callout("欢迎使用原生 Notion 级块工作台：支持 `/` 斜杠菜单、2/3 列并排布局、折叠块、跨页同步块以及内嵌 6 视图结构化数据库。", icon: "✨", tone: .yellow),
                .columnList(columns: [
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2("结构化块写作"),
                        .bulletList("输入 `/` 唤出块命令菜单，支持标题、待办、代码、LaTeX 公式"),
                        .bulletList("点击任意块左侧 `⋮⋮` 手柄一键拆分为 2 列或 3 列并排布局"),
                        .todo("体验在页面内勾选待办并在 Home 指挥台实时汇总", isChecked: false)
                    ]),
                    PageColumn(widthRatio: 0.5, blocks: [
                        .heading2("跨空间无缝联动"),
                        .bulletList("支持与传统 Apple Notes 双向无损互转"),
                        .bulletList("一键将结构化页面编译为 XMind 7 布局思维导图"),
                        .todo("点击右上角「模板库」体验 6 套精品工作流蓝图", isChecked: false)
                    ])
                ]),
                .divider(),
                .quote("清晰的结构让复杂的研究与工程自然收敛。")
            ],
            properties: ["Workspace": "Aexus Core", "Edition": "Native macOS"],
            selectImmediately: false
        )
        if let repo = pageRepository {
            _ = try? repo.toggleFavorite(id: welcome.id)
        }

        // Seed one child guide page under Welcome + one Sprint page with an inline multi-view database
        _ = createPage(
            title: "多列排版与同步块指南",
            icon: "rectangle.split.2x1",
            coverStyle: BlockWorkspaceCoverPreset.dusk.rawValue,
            parentPageId: welcome.id,
            blocks: [
                .heading2("多列并排与跨页同步"),
                .paragraph("你可以自由拖拽分栏分隔条调节列宽比例，或将常用段落转为 Synced Block 在多篇文档间实时镜像同步。"),
                .toggle("快捷键速查", isExpanded: true, children: [
                    .bulletList("输入 `# `、`## `、`### ` 自动转为各级标题"),
                    .bulletList("输入 `[] ` 自动转为待办事项，输入 `> ` 转为引用块")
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
        for target in targets {
            _ = try? crossRepo.link(
                from: CrossLinkEndpoint(kind: .blockPage, id: page.id),
                to: target,
                relation: .reference
            )
        }
    }

    private func recordRecentPage(_ id: UUID) {
        recentPageIds.removeAll { $0 == id }
        recentPageIds.insert(id, at: 0)
        if recentPageIds.count > 16 {
            recentPageIds = Array(recentPageIds.prefix(16))
        }
        UserDefaults.standard.set(recentPageIds.map(\.uuidString), forKey: Self.recentPagesDefaultsKey)
    }

    private func persistExpandedIds() {
        UserDefaults.standard.set(expandedPageIds.map(\.uuidString), forKey: Self.expandedDefaultsKey)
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
