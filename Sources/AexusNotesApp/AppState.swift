import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

// MARK: - AppState

/// Main observable state container wiring all `AexusCore` services to the native macOS SwiftUI shell.
@MainActor
public final class AppState: ObservableObject {
    // MARK: Core Services
    public let database: DatabaseManager?; public let attachmentStore: AttachmentStore
    public let cryptoService: NoteCryptoService; public let repository: NoteRepository?
    public let pageTreeRepository: PageTreeRepository?; public let searchEngine: SearchEngine?
    public let workspaceRepository: WorkspaceRepository; public let workspaceStore: WorkspaceStore
    public let crossLinkRepository: CrossLinkRepository; public let blockWorkspaceStore: BlockWorkspaceStore
    public let ocrService: OCRService; public let importExportService: ImportExportService
    public let backupManager: BackupManager
    public let editorCommandController: EditorCommandController; public let quickNoteCommandController: EditorCommandController

    // MARK: Decoupled High-Performance UI Stores
    public let sidebarStore = SidebarStore(); public let editorStatsStore = EditorStatsStore(); public let noteContextStore = NoteContextStore()
    let pageLibraryStore = PageLibraryStore(); let noteCatalogStore = NoteCatalogStore()
    let noteCatalogRuntime = NoteCatalogRuntime(); let nativePersistence = NativeNotePersistenceState()
    let noteBodyCache = NoteBodyCache(); var noteBodyPinCounts: [UUID: Int] = [:]
    var noteCatalogMutationEpoch = UUID(); var noteCatalogMutationGenerations: [UUID: UUID] = [:]
    var noteCatalogProjectionState: NoteCatalogProjectionState?
    var noteCatalogReloadTask: Task<Void, Never>?; var noteCatalogProjectionTask: Task<Void, Never>?
    public let drawioStore: DrawioStudioStore; public let topologyMapStore: TopologyMapStore

    private struct StorageUnavailableError: LocalizedError {
        var errorDescription: String? { L10n.t("本地数据库存储暂不可用。", "Local database storage is unavailable.") }
    }

    func requireRepository() throws -> NoteRepository {
        guard let repository else { throw StorageUnavailableError() }; return repository
    }

    struct LiveDraftMetadata: Equatable {
        struct SidebarSignature: Equatable {
            let title: String; let tags: [String]
            let hasChecklist: Bool, hasAttachments: Bool, hasTables: Bool, hasSketches: Bool, hasLinks: Bool, hasMath: Bool
        }
        var title: String, snippet: String, plainText: String, tags: [String]
        var hasChecklist: Bool, hasAttachments: Bool, hasTables: Bool, hasSketches: Bool, hasLinks: Bool, hasMath: Bool
        var wordCount: Int, characterCount: Int, thumbnailAttachmentId: UUID?, updatedAt: Date

        func sidebarSignature(isLocked: Bool) -> SidebarSignature {
            SidebarSignature(title: title, tags: isLocked ? [] : tags, hasChecklist: hasChecklist, hasAttachments: hasAttachments,
                             hasTables: hasTables, hasSketches: hasSketches, hasLinks: hasLinks, hasMath: hasMath)
        }
        static func sidebarSignature(for n: Note) -> SidebarSignature {
            SidebarSignature(title: n.title, tags: n.isLocked ? [] : n.tags, hasChecklist: n.hasChecklist, hasAttachments: n.hasAttachments,
                             hasTables: n.hasTables, hasSketches: n.hasSketches, hasLinks: n.hasLinks, hasMath: n.hasMath)
        }
    }

    // MARK: Persisted Domain Collections
    @Published public var folders: [Folder] = []; @Published public var defaultFolderId: UUID?
    public var pageTreeEntries: [PageTreeEntry] { pageLibraryStore.entries }
    public var pageLibraryFolderId: UUID? { pageLibraryStore.folderId }
    public var pageTreeCreationDestination: PageTreeDestination?
    @Published public var smartFolders: [SmartFolder] = []
    @Published public var allAttachments: [Attachment] = [] { didSet { attachmentsByNoteId = Dictionary(grouping: allAttachments, by: \.noteId) } }
    @Published public var allLinks: [NoteLink] = []; @Published public var cachedCrossLinks: [EntityCrossLink] = []
    @Published public var tagCounts: [(tag: String, count: Int)] = []; @Published public var taskCategories: [TaskCategory] = []
    @Published public var indexedTasks: [IndexedNoteTask] = []; @Published public var templates: [NoteTemplate] = []
    @Published public var settings: AppSettings = AppSettings(); @Published public var hasMasterPassword: Bool = false

    // MARK: Selection & Active Note Context
    @Published public var quickNoteId: UUID?
    @Published public var unlockedNoteCache: [UUID: Note] = [:] { didSet { synchronizeSessionCatalogMetadata(removing: Set(oldValue.keys)) } }
    public var activeBacklinks: [NoteLink] { get { noteContextStore.backlinks } set { if noteContextStore.backlinks != newValue { noteContextStore.backlinks = newValue } } }
    public var activeOutgoingLinks: [NoteLink] { get { noteContextStore.outgoingLinks } set { if noteContextStore.outgoingLinks != newValue { noteContextStore.outgoingLinks = newValue } } }
    public var activeVersions: [NoteVersion] { get { noteContextStore.versions } set { if noteContextStore.versions != newValue { noteContextStore.versions = newValue } } }
    public var activeDrawioBacklinks: [DrawioNoteBacklink] { get { noteContextStore.drawioBacklinks } set { if noteContextStore.drawioBacklinks != newValue { noteContextStore.drawioBacklinks = newValue } } }
    public var activeCrossLinks: [ResolvedCrossLinkSummary] { get { noteContextStore.crossLinks } set { if noteContextStore.crossLinks != newValue { noteContextStore.crossLinks = newValue } } }

    // MARK: Layout & UI Modals
    @Published public var columnVisibility: NavigationSplitViewVisibility = .all
    @Published public var isFocusMode: Bool = false; @Published public var isInspectorVisible: Bool = false
    var inspectorVisibleBeforeFocusMode: Bool = false
    @Published public var isFormattingPopoverPresented: Bool = false; @Published public var isAddLinkSheetPresented: Bool = false
    @Published public var editingSmartFolder: SmartFolder? = nil; @Published public var isSmartFolderEditorPresented: Bool = false
    @Published public var isSetMasterPasswordPresented: Bool = false; @Published public var isChangeMasterPasswordPresented: Bool = false
    @Published public var passwordPromptRequest: PasswordPromptRequest? = nil; @Published public var toastItem: ToastItem? = nil
    @Published public var isMainWindowFloating: Bool = false; @Published public var startupError: String? = nil

    // MARK: Private Session, Live Drafts & Caching
    var sessionMasterPassword: String?; var pendingLockAfterPasswordSetupNoteId: UUID?
    var liveDraftDocuments: [UUID: NoteDocument] = [:]; var liveDraftMetadata: [UUID: LiveDraftMetadata] = [:]
    var statsDebounceTasks: [UUID: Task<Void, Never>] = [:]; var pendingSaveTasks: [UUID: Task<Void, Never>] = [:]
    var pendingDocumentSaves = EditorDraftBuffer(); var attachmentsByNoteId: [UUID: [Attachment]] = [:]
    private var cachedAvailableNoteSummaries: [AexusEditor.NoteSummary]? = nil
    private var cachedAvailableNoteTuples: [(id: UUID, title: String)]? = nil
    var cachedAvailableTagNames: [String]? = nil; private var lastObservedSelectedNoteId: UUID?
    var lastPagesCenterMode: WorkspaceCenterMode = .noteEditor
    var navigationHistory = NoteNavigationHistory(maxEntries: 50); var returnStack = NavigationReturnStack(maxEntries: 32)
    var isNavigatingHistory = false; var isLandingFromNodeFlow = false; private var isSyncingLanguageFromLocalization = false
    private(set) var isBatchingSidebarUpdates = false; private var isPreservingCenterModeForSidebarMutation = false
    private var lastAppliedSortOption: NoteSortOption = .dateEdited; private var lastAppliedSortDirection: SortDirection = .descending
    private var activeContextTask: Task<Void, Never>?; var searchTask: Task<Void, Never>?
    var globalSearchOwnsQuery = false; var lastSidebarSearch: SidebarSearchRequest?; var pendingSidebarSearch: SidebarSearchRequest?

    struct SidebarSearchRequest: Equatable {
        let query: String; let filters: Set<SearchFilter>; let folderId: UUID?
        var isActive: Bool { !query.isEmpty || !filters.isEmpty }
    }
    private var pageLibraryMutationObserver: AnyCancellable?
    var lastAutoSnapshotDate: [UUID: Date] = [:]; var lastAutoSnapshotCharCount: [UUID: Int] = [:]
    private var lastActivityDate: Date = Date(); private var autoLockTask: Task<Void, Never>?
    var toastDismissTask: Task<Void, Never>?; private var cancellables: Set<AnyCancellable> = []

    // MARK: Initialization

    public init(databaseURL: URL? = nil, attachmentsBaseURL: URL? = nil) {
        let store = attachmentsBaseURL.map { AttachmentStore(baseURL: $0) } ?? AttachmentStore()
        self.attachmentStore = store; self.ocrService = OCRService()
        self.importExportService = ImportExportService(); self.backupManager = BackupManager()
        self.editorCommandController = EditorCommandController(); self.quickNoteCommandController = EditorCommandController()

        var openedDB: DatabaseManager?, initErrorMessage: String?
        do {
            openedDB = try databaseURL.map { try DatabaseManager(databaseURL: $0) } ?? DatabaseManager()
        } catch {
            initErrorMessage = L10n.t("主数据库打开失败（\(error.localizedDescription)），已切换至临时存储运行。",
                                      "Primary database failed to open (\(error.localizedDescription)). Running in temporary storage.")
            do { openedDB = try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:")) }
            catch let memErr {
                let fallbackURL = FileManager.default.temporaryDirectory.appendingPathComponent("aexus-notes-fallback-\(UUID().uuidString).sqlite")
                do { openedDB = try DatabaseManager(databaseURL: fallbackURL) }
                catch let tmpErr {
                    initErrorMessage = L10n.t("存储初始化失败：\(error.localizedDescription)（内存：\(memErr.localizedDescription)，临时目录：\(tmpErr.localizedDescription)）",
                                              "Storage initialization failed: \(error.localizedDescription) (memory: \(memErr.localizedDescription), temp: \(tmpErr.localizedDescription))")
                    openedDB = nil
                }
            }
        }
        self.database = openedDB
        let crypto = NoteCryptoService(database: openedDB); self.cryptoService = crypto
        if let openedDB {
            let repo = NoteRepository(database: openedDB, attachmentStore: store, cryptoService: crypto)
            self.repository = repo; self.pageTreeRepository = PageTreeRepository(notes: repo)
            self.searchEngine = SearchEngine(repository: repo, database: openedDB)
        } else { self.repository = nil; self.pageTreeRepository = nil; self.searchEngine = nil }

        let wsDB = openedDB ?? DatabaseManager.inMemoryOrUnavailable()
        let wsRepo = WorkspaceRepository(database: wsDB); self.workspaceRepository = wsRepo
        let wsStore = WorkspaceStore(repository: wsRepo); self.workspaceStore = wsStore
        self.crossLinkRepository = CrossLinkRepository(database: wsDB)
        self.blockWorkspaceStore = BlockWorkspaceStore(database: wsDB, workspaceStore: wsStore)
        self.drawioStore = DrawioStudioStore(database: wsDB); self.topologyMapStore = TopologyMapStore(database: wsDB)
        self.startupError = initErrorMessage; self.drawioStore.appState = self; self.topologyMapStore.appState = self
        self.workspaceStore.onOpenLinkedNote = { [weak self] in self?.openNoteFromWorkspace(noteId: $0) }
        wireIntegratedStudios()
        bootstrap(); setupObservers(); observePageLibraryMutations(); startAutoLockMonitor()
    }

    deinit {
        autoLockTask?.cancel(); toastDismissTask?.cancel(); activeContextTask?.cancel(); searchTask?.cancel()
        noteCatalogReloadTask?.cancel(); noteCatalogProjectionTask?.cancel()
        for t in statsDebounceTasks.values { t.cancel() }
        for t in pendingSaveTasks.values { t.cancel() }
    }

    private func resolveInitialOnboardingPresentation() {
        let env = ProcessInfo.processInfo.environment
        let isHeadless = env["AEXUS_AUDIT_DIR"]?.isEmpty == false || env["AEXUS_FUSION_AUDIT_DIR"]?.isEmpty == false
            || env["AEXUS_COMMERCIAL_AUDIT_DIR"]?.isEmpty == false || env["XCTestConfigurationFilePath"] != nil
            || env["AEXUS_SKIP_ONBOARDING"] != nil
        sidebarStore.isOnboardingPresented = !UserDefaults.standard.bool(forKey: WelcomeOnboardingOverlayView.completedStorageKey) && !isHeadless
    }

    private func bootstrap() {
        resolveInitialOnboardingPresentation()
        if let startupError { showToast(startupError, icon: "exclamationmark.triangle.fill", isError: true) }
        guard let repository else { return }
        do {
            _ = try repository.purgeDeletedNotes(olderThanDays: 30)
            defaultFolderId = try repository.defaultNotesFolder().id
            var loaded = try repository.loadSettings()
            let key = "aexus.typographyDefaultsMigration.v3"
            if !UserDefaults.standard.bool(forKey: key) {
                UserDefaults.standard.set(true, forKey: key)
                var upgraded = false
                if loaded.defaultFontSize == 18.0 || loaded.defaultFontSize <= 13.0 { loaded.defaultFontSize = 15.5; upgraded = true }
                if loaded.zoomScale < 0.7 || loaded.zoomScale > 2.0 { loaded.zoomScale = 1.0; upgraded = true }
                if upgraded { try? repository.saveSettings(loaded) }
            }
            if loaded.language != .system { AexusLocalization.shared.apply(from: loaded) }
            else if AexusLocalization.shared.language != .system { loaded.language = AexusLocalization.shared.language }
            settings = loaded; lastAppliedSortOption = settings.defaultSort; lastAppliedSortDirection = settings.sortDirection
            sidebarStore.zoomScale = settings.clampedZoomScale; sidebarStore.groupByDate = settings.groupByDate
            sidebarStore.activeSortOption = activeSortOption; hasMasterPassword = cryptoService.hasMasterPassword()
            reloadAll()
            if selectedNoteId == nil {
                let firstId = displayedNoteRows.first?.id
                if let firstId { pinNoteBody(firstId); _ = try hydrateNoteForAction(id: firstId) }
                sidebarStore.selectedNoteId = firstId
                if let firstId { sidebarStore.selectedNoteIds = [firstId]; navigationHistory.visit(firstId); syncNavigationHistoryFlags() }
                lastObservedSelectedNoteId = firstId
                syncEditorStats(forTargetNoteId: firstId, preserveLinkCounts: false)
                refreshActiveNoteContext(forTargetNoteId: firstId)
            }
            if let firstQuick = activeNoteSummaries.first(where: { $0.isQuickNote && !$0.isDeleted && !$0.isLocked }) { quickNoteId = firstQuick.id }
        } catch {
            showToast(L10n.t("初始化工作区失败：\(error.localizedDescription)", "Failed to initialize workspace: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func setupObservers() {
        $settings.dropFirst().sink { [weak self] s in
            guard let self else { return }
            if !self.isSyncingLanguageFromLocalization && AexusLocalization.shared.language != s.language { AexusLocalization.shared.setLanguage(s.language) }
            let zoom = s.clampedZoomScale
            if self.sidebarStore.zoomScale != zoom { self.sidebarStore.zoomScale = zoom }
            if self.sidebarStore.groupByDate != s.groupByDate { self.sidebarStore.groupByDate = s.groupByDate }
            if self.sidebarStore.snapshot.accentHex != s.accentColorHex || self.lastAppliedSortOption != s.defaultSort || self.lastAppliedSortDirection != s.sortDirection {
                self.lastAppliedSortOption = s.defaultSort; self.lastAppliedSortDirection = s.sortDirection
                self.rebuildSidebarSnapshot(defaultSortOverride: s.defaultSort, sortDirectionOverride: s.sortDirection, accentHexOverride: s.accentColorHex)
            }
            let resolvedSort = self.activeSortOption
            if self.sidebarStore.activeSortOption != resolvedSort { self.sidebarStore.activeSortOption = resolvedSort }
        }.store(in: &cancellables)

        AexusLocalization.shared.$language.dropFirst().removeDuplicates().sink { [weak self] lang in
            guard let self else { return }
            if self.settings.language != lang {
                self.isSyncingLanguageFromLocalization = true; self.settings.language = lang; self.isSyncingLanguageFromLocalization = false
            }
            self.cachedAvailableNoteSummaries = nil; self.cachedAvailableNoteTuples = nil
            self.rebuildSidebarSnapshot(); self.objectWillChange.send()
        }.store(in: &cancellables)

        $settings.dropFirst().debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] in try? self?.repository?.saveSettings($0) }.store(in: &cancellables)

        sidebarStore.$selectedNoteId.dropFirst().removeDuplicates().sink { [weak self] newId in
            guard let self, newId != self.lastObservedSelectedNoteId else { return }
            let prevId = self.lastObservedSelectedNoteId
            if let newId {
                self.pinNoteBody(newId)
                do { _ = try self.hydrateNoteForAction(id: newId) }
                catch { self.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true) }
            }
            if let prevId { self.unpinNoteBody(prevId) }
            self.lastObservedSelectedNoteId = newId
            Task { @MainActor [weak self] in self?.refreshNoteBodyPins() }
            if let newId, !self.isNavigatingHistory {
                if !self.isLandingFromNodeFlow, let prevId, prevId != newId, self.returnStack.activeDiagramTarget != nil {
                    self.returnStack.pushNote(noteId: prevId, title: self.liveNoteTitle(for: prevId) ?? "")
                }
                self.navigationHistory.visit(newId); self.syncNavigationHistoryFlags()
            }
            if newId != nil && self.sidebarStore.centerMode == .databaseStudio { self.sidebarStore.centerMode = .noteEditor }
            self.syncEditorStats(forTargetNoteId: newId, preserveLinkCounts: false); self.recordUserActivity()
            if let prevId, self.pendingDocumentSaves.currentIdentity(for: prevId) != nil {
                Task { @MainActor [weak self] in self?.commitDocumentSave(noteId: prevId) }
            }
            self.refreshActiveNoteContext(forTargetNoteId: newId)
        }.store(in: &cancellables)

        sidebarStore.$viewMode.dropFirst().removeDuplicates().sink { [weak self] mode in
            guard let self else { return }
            if mode == .graph {
                if self.sidebarStore.activeSidebarTab != .graph { self.sidebarStore.activeSidebarTab = .graph }
                if self.sidebarStore.centerMode != .topologyStudio { self.sidebarStore.centerMode = .topologyStudio }
                self.rebuildSidebarSnapshot(); return
            }
            if self.sidebarStore.centerMode != .noteEditor { self.sidebarStore.centerMode = .noteEditor }
            switch mode {
            case .attachments: if self.sidebarStore.activeSidebarTab != .attachments { self.sidebarStore.activeSidebarTab = .attachments }
            case .graph: break
            case .list, .gallery:
                if [.attachments, .graph, .drawio, .workspace].contains(self.sidebarStore.activeSidebarTab) { self.sidebarStore.activeSidebarTab = .explorer }
                if mode == .gallery && (!self.liveDraftDocuments.isEmpty || !self.liveDraftMetadata.isEmpty) { self.rebuildSidebarSnapshot() }
            }
        }.store(in: &cancellables)

        var lastCenterMode = sidebarStore.centerMode
        sidebarStore.$centerMode.dropFirst().removeDuplicates().sink { [weak self] next in
            guard let self else { return }
            let prev = lastCenterMode; lastCenterMode = next
            if prev == .drawioStudio && next != .drawioStudio && self.drawioStore.isBootstrapped { self.drawioStore.canvasController.flushSnapshotNow() }
        }.store(in: &cancellables)

        sidebarStore.$activeSidebarTab.dropFirst().removeDuplicates().sink { [weak self] tab in
            if tab == .graph { self?.rebuildSidebarSnapshot() }
        }.store(in: &cancellables)

        Publishers.CombineLatest(sidebarStore.$searchQuery, sidebarStore.$activeSearchFilters).sink { [weak self] query, filters in
            guard let self else { return }
            let wasActive = self.sidebarStore.isSearchActive
            let active = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !filters.isEmpty
            if wasActive != active { self.sidebarStore.isSearchActive = active }
            if !active && (wasActive || !self.sidebarStore.searchResults.isEmpty) {
                self.searchTask?.cancel(); self.lastSidebarSearch = nil; self.pendingSidebarSearch = nil
                if !self.sidebarStore.searchResults.isEmpty { self.sidebarStore.searchResults = [] }
                self.rebuildSidebarSnapshot(isSearchActiveOverride: false, searchResultsOverride: [])
            }
        }.store(in: &cancellables)

        Publishers.CombineLatest4(
            sidebarStore.$searchQuery.debounce(for: .milliseconds(140), scheduler: RunLoop.main),
            sidebarStore.$activeSearchFilters, sidebarStore.$searchInCurrentFolderOnly, sidebarStore.$selectedDestination
        ).sink { [weak self] q, f, folderOnly, dest in
            self?.runSearchIfNeeded(query: q, filters: f, inFolderOnly: folderOnly, destination: dest, forceRefresh: false)
        }.store(in: &cancellables)

        Publishers.CombineLatest(sidebarStore.$selectedDestination, sidebarStore.$selectedTags).dropFirst().sink { [weak self] dest, tags in
            guard let self else { return }
            if !self.isPreservingCenterModeForSidebarMutation && self.sidebarStore.centerMode != .noteEditor { self.sidebarStore.centerMode = .noteEditor }
            guard !self.isBatchingSidebarUpdates else { return }
            self.rebuildSidebarSnapshot(selectedDestinationOverride: dest, selectedTagsOverride: tags)
            if dest != .recentlyDeleted { self.ensureSelectedNoteMatchesNonTrashContext() }
        }.store(in: &cancellables)
    }

    func preservingCenterMode(_ body: () -> Void) {
        let prev = isPreservingCenterModeForSidebarMutation; isPreservingCenterModeForSidebarMutation = true
        body(); isPreservingCenterModeForSidebarMutation = prev
    }

    func performBatchedSidebarUpdate(rebuildWhenSelectionUnchanged: Bool = true, _ body: () -> Void) {
        let wasBatching = isBatchingSidebarUpdates, prevDest = selectedDestination, prevTags = selectedTags
        isBatchingSidebarUpdates = true; body(); isBatchingSidebarUpdates = wasBatching
        if !wasBatching, rebuildWhenSelectionUnchanged || prevDest != selectedDestination || prevTags != selectedTags { rebuildSidebarSnapshot() }
    }

    private func startAutoLockMonitor() {
        autoLockTask?.cancel()
        autoLockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled, let self else { break }
                self.checkAutoLockTimeout()
            }
        }
    }

    private func checkAutoLockTimeout() {
        guard !unlockedNoteCache.isEmpty, settings.autoLockMinutes > 0,
              Date().timeIntervalSince(lastActivityDate) >= TimeInterval(settings.autoLockMinutes * 60) else { return }
        lockAllNotes(showToast: true, reason: "Locked notes closed after inactivity")
    }

    public func recordUserActivity() { lastActivityDate = Date() }

    // MARK: - Snapshot & Cache Maintenance

    static func areTagCountsEqual(_ lhs: [(tag: String, count: Int)], _ rhs: [(tag: String, count: Int)]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.tag == $1.tag && $0.count == $1.count }
    }

    func invalidateDerivedNoteCaches() { cachedAvailableNoteSummaries = nil; cachedAvailableNoteTuples = nil }
    func rebuildNotesByIdCache() { refreshNoteBodyPins(); invalidateDerivedNoteCaches() }
    func syncEditorStatsFromActiveNote() { syncEditorStats(forTargetNoteId: sidebarStore.selectedNoteId, preserveLinkCounts: true) }

    func syncEditorStats(forTargetNoteId targetId: UUID?, preserveLinkCounts: Bool) {
        let reset = { self.editorStatsStore.update(wordCount: 0, characterCount: 0, tags: [], backlinksCount: 0, outgoingLinksCount: 0, updatedAt: Date(), createdAt: Date()) }
        guard let targetId else { reset(); return }
        let bl = preserveLinkCounts ? (isInspectorVisible ? activeBacklinks.count : editorStatsStore.backlinksCount) : 0
        let ol = preserveLinkCounts ? (isInspectorVisible ? activeOutgoingLinks.count : editorStatsStore.outgoingLinksCount) : 0
        let fullNote = note(for: targetId), summary = fullNote == nil ? referenceNoteSummary(for: targetId) : nil
        guard fullNote != nil || summary != nil else { reset(); return }
        let isLocked = fullNote?.isLocked ?? summary!.isLocked
        let createdAt = fullNote?.createdAt ?? summary!.createdAt
        let updatedAt = fullNote?.updatedAt ?? summary!.updatedAt
        let isRedacted = isLocked && unlockedNoteCache[targetId] == nil
        let wc: Int, cc: Int, tags: [String], finalUpdated: Date
        if let m = liveDraftMetadata[targetId] {
            wc = isRedacted ? 0 : m.wordCount; cc = isRedacted ? 0 : m.characterCount; tags = isRedacted ? [] : m.tags; finalUpdated = m.updatedAt
        } else if !isRedacted, let draftDoc = liveDraftDocuments[targetId] ?? pendingDocumentSaves.latestDocument(for: targetId) {
            let m = LinkAndTagParser.analyze(document: draftDoc, attachments: attachmentsByNoteId[targetId] ?? [])
            wc = m.wordCount; cc = m.characterCount; tags = m.tags; finalUpdated = updatedAt
        } else if !isRedacted, let cur = fullNote, cur.wordCount == 0, cur.characterCount == 0, !cur.document.segments.isEmpty {
            let m = LinkAndTagParser.analyze(document: cur.document, attachments: attachmentsByNoteId[targetId] ?? [])
            wc = m.wordCount; cc = m.characterCount; tags = cur.tags.isEmpty ? m.tags : cur.tags; finalUpdated = updatedAt
        } else {
            wc = isRedacted ? 0 : (fullNote?.wordCount ?? summary!.wordCount)
            cc = isRedacted ? 0 : (fullNote?.characterCount ?? summary!.characterCount)
            tags = isRedacted ? [] : (fullNote?.tags ?? summary!.tags); finalUpdated = updatedAt
        }
        editorStatsStore.update(wordCount: wc, characterCount: cc, tags: tags, backlinksCount: bl, outgoingLinksCount: ol, updatedAt: finalUpdated, createdAt: createdAt)
    }

    // MARK: - Computed Properties (O(1) Cached Lookups)

    public var accentColor: Color { Color(hex: settings.accentColorHex) }
    public var preferredColorScheme: ColorScheme? {
        switch settings.appearance { case .system: nil; case .light: .light; case .dark: .dark }
    }
    public var foldersById: [UUID: Folder] { sidebarStore.snapshot.foldersById }
    public var isSearchActive: Bool { sidebarStore.isSearchActive }
    public var searchResultsByNoteId: [UUID: SearchResult] { sidebarStore.searchResultsByNoteId }

    private func formattedDisplayTitle(for note: AexusCore.NoteSummary) -> String {
        let t = LaTeXDisplayFormatter.formatForDisplay(liveDraftMetadata[note.id]?.title ?? note.title)
        return t.isEmpty ? L10n.t("新建笔记", "New Note") : t
    }

    public var availableNoteSummaries: [AexusEditor.NoteSummary] {
        if let cached = cachedAvailableNoteSummaries { return cached }
        let lookup = foldersById
        let built = activeNoteSummaries.filter { !$0.isDeleted }.map {
            AexusEditor.NoteSummary(id: $0.id, title: formattedDisplayTitle(for: $0), folderName: lookup[$0.folderId]?.name ?? L10n.t("笔记", "Notes"))
        }
        cachedAvailableNoteSummaries = built; return built
    }

    public var availableNoteTuples: [(id: UUID, title: String)] {
        if let cached = cachedAvailableNoteTuples { return cached }
        let built = activeNoteSummaries.filter { !$0.isDeleted }.map { (id: $0.id, title: formattedDisplayTitle(for: $0)) }
        cachedAvailableNoteTuples = built; return built
    }

    public var availableTagNames: [String] {
        if let cached = cachedAvailableTagNames { return cached }
        let built = tagCounts.map(\.tag); cachedAvailableTagNames = built; return built
    }

    public var currentDestinationTitle: String { sidebarStore.currentDestinationTitle }
    public var activeSortOption: NoteSortOption {
        if case .folder(let id) = selectedDestination, let pref = foldersById[id]?.sortPreference { return pref }
        return settings.defaultSort
    }
    public var visibleAttachments: [Attachment] { sidebarStore.snapshot.attachments.visibleAttachments }
    public var totalAttachmentsBytes: Int64 { sidebarStore.snapshot.attachments.totalBytes }
    public func attachmentCount(for kind: AttachmentKind?) -> Int { sidebarStore.snapshot.attachments.count(for: kind) }
    public var activeNote: Note? { selectedNoteId.flatMap { note(for: $0) } }
    func baseNote(for id: UUID) -> Note? { cachedBaseNoteBody(for: id) }
    func pageLibraryNoteMetadata(for id: UUID) -> (title: String, isLocked: Bool)? {
        guard let m = noteSummary(for: id) else { return nil }; return (liveNoteTitle(for: id) ?? m.title, m.isLocked)
    }
    public func note(for id: UUID) -> Note? { cachedNoteBody(for: id) }
    public func isNoteUnlocked(_ noteId: UUID) -> Bool {
        guard let target = referenceNoteSummary(for: noteId) else { return false }
        return !target.isLocked || unlockedNoteCache[noteId] != nil
    }
    public func isNoteRedactedLocked(_ note: Note) -> Bool { note.isLocked && !isNoteUnlocked(note.id) }
    public var accentForegroundColor: Color { AppleNotesTheme.contrastingForeground(forAccentHex: settings.accentColorHex) }
    public var accentSecondaryForegroundColor: Color { AppleNotesTheme.contrastingSecondaryForeground(forAccentHex: settings.accentColorHex) }
    public var lockedNotesCount: Int { sidebarStore.snapshot.lockedNotesCount }
    public var quickNotesCount: Int { sidebarStore.snapshot.quickNotesCount }
    public func childFolders(of parentId: UUID?) -> [Folder] {
        sidebarStore.snapshot.childFoldersByParent[parentId]?.compactMap { sidebarStore.snapshot.foldersById[$0.id] } ?? []
    }
    public func noteCount(inFolder folderId: UUID) -> Int { sidebarStore.snapshot.folderRowsById[folderId]?.noteCount ?? 0 }

    public func matchCount(for smartFolder: SmartFolder) -> Int {
        if let row = sidebarStore.snapshot.smartFolderRows.first(where: { $0.id == smartFolder.id }) { return row.matchCount }
        do { return try evaluateSmartFolderMatchCount(smartFolder) }
        catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return sidebarStore.snapshot.smartFolderRows.first(where: { $0.id == smartFolder.id })?.matchCount ?? 0
        }
    }

    public var passwordHint: String? { cryptoService.passwordHint() }

    // MARK: - Reload & Synchronization

    public func reloadAll() {
        guard let repository else { return }
        markNoteCatalogMutation()
        do {
            let fetchedFolders = try repository.fetchAllFolders(), fetchedDefaultFolderId = try repository.defaultNotesFolder().id
            let fetchedSmartFolders = try repository.fetchAllSmartFolders(), fetchedAttachments = try repository.fetchAllAttachments()
            let fetchedLinks = try repository.fetchAllLinks()
            let fetchedTaskCategories = (try? repository.fetchTaskCategories()) ?? []
            let fetchedIndexedTasks = (try? repository.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true)) ?? []
            let fetchedTemplates = try repository.fetchAllTemplates(), fetchedHasPassword = cryptoService.hasMasterPassword()
            let fetchedCrossLinks = (try? crossLinkRepository.fetchAllLinks()) ?? []

            guard prepareNoteCatalogReload(attachments: fetchedAttachments) else { return }
            guard try reloadNoteCatalog(smartFolders: fetchedSmartFolders, attachments: fetchedAttachments) else { return }
            let fetchedTags = try repository.tagCounts(forActiveSummaries: activeNoteSummaries)
            let filteredUnlocked: [UUID: Note] = unlockedNoteCache.isEmpty ? [:] : {
                let valid = Set((activeNoteSummaries + recentlyDeletedNoteSummaries).filter(\.isLocked).map(\.id))
                return unlockedNoteCache.filter { valid.contains($0.key) }
            }()

            if folders != fetchedFolders { folders = fetchedFolders }
            if defaultFolderId != fetchedDefaultFolderId { defaultFolderId = fetchedDefaultFolderId }
            if smartFolders != fetchedSmartFolders { smartFolders = fetchedSmartFolders }
            if allAttachments != fetchedAttachments { allAttachments = fetchedAttachments }
            if allLinks != fetchedLinks { allLinks = fetchedLinks }
            if cachedCrossLinks != fetchedCrossLinks { cachedCrossLinks = fetchedCrossLinks }
            if !Self.areTagCountsEqual(tagCounts, fetchedTags) { tagCounts = fetchedTags; cachedAvailableTagNames = nil }
            if taskCategories != fetchedTaskCategories { taskCategories = fetchedTaskCategories }
            if indexedTasks != fetchedIndexedTasks { indexedTasks = fetchedIndexedTasks }
            if templates != fetchedTemplates { templates = fetchedTemplates }
            if hasMasterPassword != fetchedHasPassword { hasMasterPassword = fetchedHasPassword }
            if unlockedNoteCache != filteredUnlocked { unlockedNoteCache = filteredUnlocked }

            reloadPageTree(); rebuildNotesByIdCache()
            navigationHistory.prune(keeping: Set(noteSummariesById.keys)); syncNavigationHistoryFlags()
            rebuildSidebarSnapshot(); syncEditorStatsFromActiveNote()
            if isSearchActive { runSearchIfNeeded() }
            if drawioStore.isBootstrapped { drawioStore.reloadDiagramsAndBindings(); drawioStore.pushAllNoteMetadataOverlays() }
            refreshActiveNoteContext()
        } catch {
            showToast(L10n.t("刷新失败：\(error.localizedDescription)", "Refresh failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func reloadPageTree() {
        guard let entries = try? pageTreeRepository?.fetchLibrary(), pageLibraryStore.replaceEntries(entries) else { return }
        if sidebarStore.recentlyDeletedPageCount != pageLibraryStore.deletedCount { sidebarStore.recentlyDeletedPageCount = pageLibraryStore.deletedCount }
    }

    func pageTreeEntry(for reference: PageTreeReference) -> PageTreeEntry? { pageLibraryStore.entry(for: reference) }

    public func pageChildren(pageId: UUID) -> [BlockWorkspaceBreadcrumb] {
        pageChildren(for: .init(kind: .notion, id: pageId))
    }

    public func pageChildren(for reference: PageTreeReference) -> [BlockWorkspaceBreadcrumb] {
        pageLibraryStore.activeChildren(of: reference).map { entry in
            let childNote = entry.kind == .notes ? pageLibraryNoteMetadata(for: entry.reference.id) : nil
            let title = LaTeXDisplayFormatter.formatForDisplay(childNote?.title ?? entry.title)
            return .init(destination: .page(entry.reference), title: title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : title,
                         icon: childNote?.isLocked == true ? "lock.doc" : entry.icon)
        }
    }

    public func pageBreadcrumbs(pageId: UUID) -> [BlockWorkspaceBreadcrumb] { pageBreadcrumbs(for: .init(kind: .notion, id: pageId)) }

    func pageBreadcrumbs(for reference: PageTreeReference) -> [BlockWorkspaceBreadcrumb] {
        guard let current = pageLibraryStore.entry(for: reference) else { return [] }
        var crumbs: [BlockWorkspaceBreadcrumb] = [], cursor: PageTreeReference? = reference
        while let ref = cursor, let entry = pageLibraryStore.entry(for: ref) {
            let raw = ref.kind == .notes ? (pageLibraryNoteMetadata(for: ref.id)?.title ?? entry.title) : entry.title
            let title = LaTeXDisplayFormatter.formatForDisplay(raw)
            crumbs.append(.init(destination: .page(ref), title: title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : title, icon: entry.icon))
            cursor = entry.parent
        }
        var folderId: UUID? = current.folderId
        while let id = folderId, id != defaultFolderId, let folder = sidebarStore.snapshot.foldersById[id] {
            crumbs.append(.init(destination: .folder(id), title: folder.name, icon: folder.icon)); folderId = folder.parentId
        }
        return crumbs.reversed()
    }

    public var pageLibraryFolderContents: BlockWorkspaceFolderContents? {
        guard let id = pageLibraryFolderId, let folder = sidebarStore.snapshot.foldersById[id] else { return nil }
        return .init(title: folder.name, pages: pageTreeEntries.filter { $0.folderId == id && $0.parent == nil && !$0.isDeleted }, subfolders: childFolders(of: id))
    }

    public func openPageDestination(_ destination: PageTreeDestination) {
        switch destination {
        case .folder(let id): openBlockWorkspace(); pageLibraryStore.selectFolder(id); pageTreeCreationDestination = .folder(id)
        case .page(let reference): openPage(reference)
        }
    }

    private func observePageLibraryMutations() {
        guard let database else { return }
        let coordinator = DatabaseSyncCoordinator.shared
        let token = coordinator.observeMutations(forDatabasePath: database.databaseURL.path) { [weak self] entity, _ in
            guard ["page_tree", "note", "block_page", "folder", "backup_restore", "tag", "smart_folder", "template",
                   "settings", "workspace_database", "workspace_item"].contains(entity) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch entity {
                case "settings": if let u = try? self.repository?.loadSettings(), self.settings != u { self.settings = u }
                case "workspace_database": self.workspaceStore.reloadAll(); self.blockWorkspaceStore.reloadDatabaseMetadata()
                case "workspace_item": self.workspaceStore.reloadAll()
                default:
                    self.reloadAll()
                    if ["page_tree", "note", "block_page", "folder", "backup_restore"].contains(entity) { self.blockWorkspaceStore.reloadAll() }
                }
            }
        }
        pageLibraryMutationObserver = AnyCancellable { coordinator.removeObserver(token) }
    }

    public func openPage(_ reference: PageTreeReference) {
        switch reference.kind {
        case .notes:
            guard navigateToNoteReportingSuccess(id: reference.id) else { return }
            activeSidebarTab = .explorer; viewMode = .list
        case .notion: openBlockWorkspace(pageId: reference.id)
        }
    }

    @discardableResult
    public func createPage(_ kind: PageTreeKind, in destination: PageTreeDestination? = nil) -> PageTreeReference? {
        let dest = destination ?? defaultFolderId.map(PageTreeDestination.folder)
        if kind == .notes {
            guard let note = createNewNote(inFolder: defaultFolderId, placement: dest) else { return nil }
            let ref = PageTreeReference(kind: .notes, id: note.id); openPage(ref); return ref
        }
        guard let pageTreeRepository else { return nil }
        do {
            try flushPendingSavesForTransition()
            let ref = try pageTreeRepository.create(kind: .notion, in: dest)
            cancelSidebarFocusRetention()
            blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false); blockWorkspaceStore.reloadAll()
            blockWorkspaceStore.pendingTitleFocusPageId = ref.id
            openPage(ref)
            return ref
        } catch { showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true); return nil }
    }

    @discardableResult
    public func movePage(_ reference: PageTreeReference, to destination: PageTreeDestination) -> Bool {
        changePageTree { _ = try $0.move(reference, to: destination) }
    }

    @discardableResult
    public func duplicatePageTree(_ reference: PageTreeReference) -> PageTreeReference? {
        var copy: PageTreeReference?
        guard changePageTree({ copy = try $0.duplicateSubtree(reference); workspaceStore.reloadAll() }), let copy else { return nil }
        openPage(copy); showToast(L10n.t("已复制页面及子页", "Duplicated page and subpages"), icon: "plus.square.on.square")
        return copy
    }

    @discardableResult
    public func movePage(_ reference: PageTreeReference, beside sibling: PageTreeReference, position: PageTreeSiblingPosition) -> Bool {
        changePageTree { try $0.move(reference, beside: sibling, position: position) }
    }

    public func trashPage(_ reference: PageTreeReference) {
        let affectedNotes = Array(nativeNoteIDs(inPageSubtree: reference))
        if changePageTree({ try $0.trash(reference) }) {
            if !affectedNotes.isEmpty { topologyMapStore.handleNotesChanged(trashedIds: affectedNotes) }
            if let selectedNoteId,
               pageTreeEntries.contains(where: { $0.kind == .notes && $0.reference.id == selectedNoteId && $0.isDeleted }) {
                self.selectedNoteId = nil; selectedNoteIds = []
            }
        }
    }

    public func restorePage(_ reference: PageTreeReference) {
        let noteIDs = nativeNoteIDs(inPageSubtree: reference)
        if changePageTree(allowingPendingNoteIDs: noteIDs, { try $0.restore(reference) }) {
            for id in noteIDs { commitDocumentSave(noteId: id) }
        }
    }

    func permanentlyDeletePage(_ reference: PageTreeReference) {
        let noteIDs = nativeNoteIDs(inPageSubtree: reference)
        if changePageTree(allowingPendingNoteIDs: noteIDs, { repo in
            if try repo.fetchEntries(deleted: true).contains(where: { $0.reference == reference }) {
                switch reference.kind {
                case .notes: try permanentlyDeleteNoteAndDiscardDraft(id: reference.id, repository: repo.notes)
                case .notion: guard let database else { return }; try BlockPageRepository(database: database).permanentlyDeletePage(id: reference.id)
                }
            }
            for id in noteIDs where try repo.notes.fetchNote(id: id) == nil { try discardConfirmedNativeNoteDraft(noteId: id) }
        }), !noteIDs.isEmpty {
            let deletedIds = Array(noteIDs)
            drawioStore.handleNotesPermanentlyDeleted(deletedIds)
            topologyMapStore.handleNotesChanged(permanentlyDeletedIds: deletedIds)
        }
    }

    @discardableResult
    private func changePageTree(allowingPendingNoteIDs: Set<UUID>? = nil, _ change: (PageTreeRepository) throws -> Void) -> Bool {
        guard let pageTreeRepository else { return false }
        do {
            try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: allowingPendingNoteIDs ?? []) {
                markNoteCatalogMutation(); try change(pageTreeRepository); reloadAll(); blockWorkspaceStore.reloadAll()
            }
            return true
        } catch {
            reloadAll(); blockWorkspaceStore.reloadAll()
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true); return false
        }
    }

    private func nativeNoteIDs(inPageSubtree reference: PageTreeReference) -> Set<UUID> {
        var children: [PageTreeReference: [PageTreeReference]] = [:]
        for e in pageTreeEntries { if let p = e.parent { children[p, default: []].append(e.reference) } }
        var pending = [reference], visited = Set<PageTreeReference>(), noteIDs = Set<UUID>()
        while let cur = pending.popLast() {
            guard visited.insert(cur).inserted else { continue }
            if cur.kind == .notes { noteIDs.insert(cur.id) }
            pending.append(contentsOf: children[cur] ?? [])
        }
        return noteIDs
    }

    public func refreshActiveNoteContext() { refreshActiveNoteContext(forTargetNoteId: sidebarStore.selectedNoteId) }

    public func refreshActiveNoteContext(forTargetNoteId targetNoteId: UUID?) {
        activeContextTask?.cancel()
        let reqID = beginNativeActiveContextRequest()
        guard let noteId = targetNoteId, let repository else {
            if !activeBacklinks.isEmpty { activeBacklinks = [] }; if !activeOutgoingLinks.isEmpty { activeOutgoingLinks = [] }
            if !activeVersions.isEmpty { activeVersions = [] }; if !activeDrawioBacklinks.isEmpty { activeDrawioBacklinks = [] }
            if !activeCrossLinks.isEmpty { activeCrossLinks = [] }
            editorStatsStore.backlinksCount = 0; editorStatsStore.outgoingLinksCount = 0; return
        }
        let repo = repository, drawioRepo = drawioStore.repository, crossRepo = crossLinkRepository
        let unlockedIds = Set(unlockedNoteCache.keys), includeDetails = isInspectorVisible
        activeContextTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () throws -> ([NoteLink], [NoteLink], [NoteVersion]?, [DrawioNoteBacklink], [ResolvedCrossLinkSummary]) in
                try Task.checkCancellation(); let bl = (try? repo.fetchBacklinks(for: noteId)) ?? []
                try Task.checkCancellation(); let ol = (try? repo.fetchOutgoingLinks(for: noteId)) ?? []
                try Task.checkCancellation(); let v: [NoteVersion]? = includeDetails ? ((try? repo.fetchVersions(for: noteId)) ?? []) : nil
                try Task.checkCancellation(); let dl = (try? drawioRepo?.fetchDiagramBacklinks(forNote: noteId)) ?? []
                try Task.checkCancellation(); let cl = (try? crossRepo.resolvedBacklinks(for: .note, id: noteId, unlockedNoteIds: unlockedIds)) ?? []
                return (bl, ol, v, dl, cl)
            }
            let fetched = await withTaskCancellationHandler { try? await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self, let fetched, self.sidebarStore.selectedNoteId == noteId,
                  self.isCurrentNativeActiveContextRequest(reqID) else { return }
            self.editorStatsStore.backlinksCount = fetched.0.count; self.editorStatsStore.outgoingLinksCount = fetched.1.count
            if self.isInspectorVisible {
                self.activeBacklinks = fetched.0; self.activeOutgoingLinks = fetched.1
                if let versions = fetched.2 { self.activeVersions = versions }
            }
            self.activeDrawioBacklinks = fetched.3; self.activeCrossLinks = fetched.4
        }
    }

    // MARK: - Attachments & Async Vision / PDF OCR

    public func handleAttachmentAdded(_ attachment: Attachment) {
        let isOwnerLocked = noteSummary(for: attachment.noteId)?.isLocked == true
        var sanitized = attachment; if isOwnerLocked { sanitized.ocrText = nil }
        let repo: NoteRepository
        do {
            repo = try requireRepository(); markNoteCatalogMutation(for: sanitized.noteId)
            try repo.saveAttachment(sanitized); reloadAll()
        } catch {
            showToast(L10n.t("保存附件失败：\(error.localizedDescription)", "Failed to save attachment: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        guard !isOwnerLocked else { return }
        let ocr = self.ocrService
        Task { [weak self] in
            guard (try? await ocr.indexAttachment(sanitized, in: repo)) != nil,
                  let self, self.noteSummary(for: sanitized.noteId)?.isLocked != true else { return }
            self.reloadAll()
            self.showToast(L10n.t("已完成 \(sanitized.filename) 的 OCR 索引", "Indexed OCR text from \(sanitized.filename)"), icon: "text.viewfinder")
        }
    }

    public func attachFilesFromPanelToActiveNote() {
        guard let noteId = activeNote?.id, isNoteUnlocked(noteId) else { return }
        let urls = WindowManager.shared.chooseAttachmentFiles()
        guard !urls.isEmpty else { return }
        do {
            let addedCount = try withNativeWriteBarrier {
                guard let active = try hydrateNoteForAction(id: noteId), !active.isDeleted, isNoteUnlocked(noteId) else { return 0 }
                var doc = active.document, added: [Attachment] = []
                for url in urls {
                    do {
                        var att = try attachmentStore.importFile(from: url, noteId: active.id)
                        if active.isLocked { att.ocrText = nil }
                        doc.segments.append(.attachment(id: UUID(), attachmentId: att.id, displaySize: .large))
                        added.append(att)
                    } catch { showToast(L10n.t("无法添加附件 \(url.lastPathComponent)", "Could not attach \(url.lastPathComponent)"), icon: "exclamationmark.triangle.fill", isError: true) }
                }
                if !added.isEmpty { updateNoteDocument(note: active, document: doc); for a in added { handleAttachmentAdded(a) } }
                return added.count
            }
            if addedCount > 0 { showToast(L10n.t("已添加 \(addedCount) 个附件", "Attached \(addedCount) file\(addedCount == 1 ? "" : "s")"), icon: "paperclip") }
        } catch { showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true) }
    }

    public func deleteAttachment(id attachmentId: UUID) {
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation(for: allAttachments.first(where: { $0.id == attachmentId })?.noteId)
                try requireRepository().deleteAttachment(id: attachmentId); reloadAll()
            }
        } catch { showToast(L10n.t("删除附件失败：\(error.localizedDescription)", "Delete attachment failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true) }
    }

    public func deleteAttachment(_ attachment: Attachment) {
        do {
            try withNativeWriteBarrier {
                if var owner = try hydrateNoteForAction(id: attachment.noteId), isNoteUnlocked(owner.id) {
                    owner.document.removeAttachmentReferences(to: attachment.id)
                    updateNoteDocument(note: owner, document: owner.document); commitDocumentSave(noteId: owner.id)
                }
                try withNativeWriteBarrier {
                    markNoteCatalogMutation(for: attachment.noteId); try requireRepository().deleteAttachment(id: attachment.id)
                    _ = retireDurableNativeNoteOverlay(noteId: attachment.noteId); reloadAll()
                    showToast(L10n.t("已删除附件", "Deleted attachment"), icon: "trash")
                }
            }
        } catch { showToast(L10n.t("删除附件失败：\(error.localizedDescription)", "Delete attachment failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true) }
    }
}
