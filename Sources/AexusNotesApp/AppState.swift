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
    public let database: DatabaseManager?
    public let attachmentStore: AttachmentStore
    public let cryptoService: NoteCryptoService
    public let repository: NoteRepository?
    public let pageTreeRepository: PageTreeRepository?
    public let searchEngine: SearchEngine?
    public let workspaceRepository: WorkspaceRepository
    public let workspaceStore: WorkspaceStore
    public let crossLinkRepository: CrossLinkRepository
    public let blockWorkspaceStore: BlockWorkspaceStore
    public let ocrService: OCRService
    public let importExportService: ImportExportService
    public let backupManager: BackupManager
    public let editorCommandController: EditorCommandController
    public let quickNoteCommandController: EditorCommandController

    // MARK: Decoupled High-Performance UI Stores
    public let sidebarStore = SidebarStore()
    public let editorStatsStore = EditorStatsStore()
    public let noteContextStore = NoteContextStore()
    let pageLibraryStore = PageLibraryStore()
    let noteCatalogStore = NoteCatalogStore()
    let noteCatalogRuntime = NoteCatalogRuntime()
    let nativePersistence = NativeNotePersistenceState()
    let noteBodyCache = NoteBodyCache()
    var noteBodyPinCounts: [UUID: Int] = [:]
    var noteCatalogMutationEpoch = UUID()
    var noteCatalogMutationGenerations: [UUID: UUID] = [:]
    var noteCatalogProjectionState: NoteCatalogProjectionState?
    var noteCatalogReloadTask: Task<Void, Never>?
    var noteCatalogProjectionTask: Task<Void, Never>?
    public let drawioStore: DrawioStudioStore
    public let topologyMapStore: TopologyMapStore
    public let knowledgeGraphSession = KnowledgeGraphSession()

    private struct StorageUnavailableError: LocalizedError {
        var errorDescription: String? { L10n.t("本地数据库存储暂不可用。", "Local database storage is unavailable.") }
    }

    func requireRepository() throws -> NoteRepository {
        guard let repository else { throw StorageUnavailableError() }
        return repository
    }

    struct LiveDraftMetadata: Equatable {
        struct SidebarSignature: Equatable {
            let title: String
            let tags: [String]
            let hasChecklist: Bool
            let hasAttachments: Bool
            let hasTables: Bool
            let hasSketches: Bool
            let hasLinks: Bool
            let hasMath: Bool
        }

        var title: String
        var snippet: String
        var plainText: String
        var tags: [String]
        var hasChecklist: Bool
        var hasAttachments: Bool
        var hasTables: Bool
        var hasSketches: Bool
        var hasLinks: Bool
        var hasMath: Bool
        var wordCount: Int
        var characterCount: Int
        var thumbnailAttachmentId: UUID?
        var updatedAt: Date

        func sidebarSignature(isLocked: Bool) -> SidebarSignature {
            SidebarSignature(
                title: title,
                tags: isLocked ? [] : tags,
                hasChecklist: hasChecklist,
                hasAttachments: hasAttachments,
                hasTables: hasTables,
                hasSketches: hasSketches,
                hasLinks: hasLinks,
                hasMath: hasMath
            )
        }

        static func sidebarSignature(for note: Note) -> SidebarSignature {
            SidebarSignature(
                title: note.title,
                tags: note.isLocked ? [] : note.tags,
                hasChecklist: note.hasChecklist,
                hasAttachments: note.hasAttachments,
                hasTables: note.hasTables,
                hasSketches: note.hasSketches,
                hasLinks: note.hasLinks,
                hasMath: note.hasMath
            )
        }
    }

    // MARK: Persisted Domain Collections
    @Published public var folders: [Folder] = []
    @Published public var defaultFolderId: UUID?
    public var pageTreeEntries: [PageTreeEntry] { pageLibraryStore.entries }
    public var pageLibraryFolderId: UUID? { pageLibraryStore.folderId }
    public var pageTreeCreationDestination: PageTreeDestination?
    @Published public var smartFolders: [SmartFolder] = []
    @Published public var allAttachments: [Attachment] = [] {
        didSet { attachmentsByNoteId = Dictionary(grouping: allAttachments, by: \.noteId) }
    }
    @Published public var allLinks: [NoteLink] = []
    @Published public var cachedCrossLinks: [EntityCrossLink] = []
    @Published public var tagCounts: [(tag: String, count: Int)] = []
    @Published public var taskCategories: [TaskCategory] = []
    @Published public var indexedTasks: [IndexedNoteTask] = []
    @Published public var templates: [NoteTemplate] = []
    @Published public var settings: AppSettings = AppSettings()
    @Published public var hasMasterPassword: Bool = false

    // MARK: Selection & Active Note Context
    @Published public var quickNoteId: UUID?
    @Published public var unlockedNoteCache: [UUID: Note] = [:] {
        didSet { synchronizeSessionCatalogMetadata(removing: Set(oldValue.keys)) }
    }
    public var activeBacklinks: [NoteLink] {
        get { noteContextStore.backlinks }
        set { if noteContextStore.backlinks != newValue { noteContextStore.backlinks = newValue } }
    }
    public var activeOutgoingLinks: [NoteLink] {
        get { noteContextStore.outgoingLinks }
        set { if noteContextStore.outgoingLinks != newValue { noteContextStore.outgoingLinks = newValue } }
    }
    public var activeVersions: [NoteVersion] {
        get { noteContextStore.versions }
        set { if noteContextStore.versions != newValue { noteContextStore.versions = newValue } }
    }
    public var activeDrawioBacklinks: [DrawioNoteBacklink] {
        get { noteContextStore.drawioBacklinks }
        set { if noteContextStore.drawioBacklinks != newValue { noteContextStore.drawioBacklinks = newValue } }
    }
    public var activeCrossLinks: [ResolvedCrossLinkSummary] {
        get { noteContextStore.crossLinks }
        set { if noteContextStore.crossLinks != newValue { noteContextStore.crossLinks = newValue } }
    }

    // MARK: Layout & UI Modals
    @Published public var columnVisibility: NavigationSplitViewVisibility = .all
    @Published public var isFocusMode: Bool = false
    @Published public var isInspectorVisible: Bool = false
    var inspectorVisibleBeforeFocusMode: Bool = false
    @Published public var isFormattingPopoverPresented: Bool = false
    @Published public var isAddLinkSheetPresented: Bool = false
    @Published public var editingSmartFolder: SmartFolder? = nil
    @Published public var isSmartFolderEditorPresented: Bool = false
    @Published public var isSetMasterPasswordPresented: Bool = false
    @Published public var isChangeMasterPasswordPresented: Bool = false
    @Published public var passwordPromptRequest: PasswordPromptRequest? = nil
    @Published public var toastItem: ToastItem? = nil
    @Published public var isMainWindowFloating: Bool = false
    @Published public var startupError: String? = nil

    // MARK: Private Session, Live Drafts & Caching
    var sessionMasterPassword: String?
    var pendingLockAfterPasswordSetupNoteId: UUID?
    var liveDraftDocuments: [UUID: NoteDocument] = [:]
    var liveDraftMetadata: [UUID: LiveDraftMetadata] = [:]
    var statsDebounceTasks: [UUID: Task<Void, Never>] = [:]
    var pendingSaveTasks: [UUID: Task<Void, Never>] = [:]
    var pendingDocumentSaves = EditorDraftBuffer()
    var attachmentsByNoteId: [UUID: [Attachment]] = [:]
    private var cachedAvailableNoteSummaries: [AexusEditor.NoteSummary]? = nil
    private var cachedAvailableNoteTuples: [(id: UUID, title: String)]? = nil
    var cachedAvailableTagNames: [String]? = nil
    private var lastObservedSelectedNoteId: UUID?
    var lastPagesCenterMode: WorkspaceCenterMode = .noteEditor
    var navigationHistory = NoteNavigationHistory(maxEntries: 50)
    var returnStack = NavigationReturnStack(maxEntries: 32)
    var isNavigatingHistory: Bool = false
    var isLandingFromNodeFlow: Bool = false
    private var isSyncingLanguageFromLocalization: Bool = false
    private(set) var isBatchingSidebarUpdates: Bool = false
    private var isPreservingCenterModeForSidebarMutation: Bool = false
    private var lastAppliedSortOption: NoteSortOption = .dateEdited
    private var lastAppliedSortDirection: SortDirection = .descending
    private var activeContextTask: Task<Void, Never>?
    var searchTask: Task<Void, Never>?
    var globalSearchOwnsQuery = false
    var lastSidebarSearch: SidebarSearchRequest?
    var pendingSidebarSearch: SidebarSearchRequest?

    struct SidebarSearchRequest: Equatable {
        let query: String
        let filters: Set<SearchFilter>
        let folderId: UUID?

        var isActive: Bool { !query.isEmpty || !filters.isEmpty }
    }
    private var pageLibraryMutationObserver: AnyCancellable?
    var lastAutoSnapshotDate: [UUID: Date] = [:]
    var lastAutoSnapshotCharCount: [UUID: Int] = [:]
    private var lastActivityDate: Date = Date()
    private var autoLockTask: Task<Void, Never>?
    var toastDismissTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    // MARK: Initialization

    public init(
        databaseURL: URL? = nil,
        attachmentsBaseURL: URL? = nil
    ) {
        let store = attachmentsBaseURL.map { AttachmentStore(baseURL: $0) } ?? AttachmentStore()
        self.attachmentStore = store
        self.ocrService = OCRService()
        self.importExportService = ImportExportService()
        self.backupManager = BackupManager()
        self.editorCommandController = EditorCommandController()
        self.quickNoteCommandController = EditorCommandController()

        var openedDB: DatabaseManager?
        var initErrorMessage: String?

        do {
            openedDB = try databaseURL.map { try DatabaseManager(databaseURL: $0) } ?? DatabaseManager()
        } catch {
            initErrorMessage = L10n.t(
                "主数据库打开失败（\(error.localizedDescription)），已切换至临时存储运行。",
                "Primary database failed to open (\(error.localizedDescription)). Running in temporary storage."
            )
            do {
                openedDB = try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:"))
            } catch let memoryError {
                let fallbackURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("aexus-notes-fallback-\(UUID().uuidString).sqlite")
                do {
                    openedDB = try DatabaseManager(databaseURL: fallbackURL)
                } catch let tempError {
                    initErrorMessage = L10n.t(
                        "存储初始化失败：\(error.localizedDescription)（内存：\(memoryError.localizedDescription)，临时目录：\(tempError.localizedDescription)）",
                        "Storage initialization failed: \(error.localizedDescription) (memory: \(memoryError.localizedDescription), temp: \(tempError.localizedDescription))"
                    )
                    openedDB = nil
                }
            }
        }

        self.database = openedDB
        let crypto = NoteCryptoService(database: openedDB)
        self.cryptoService = crypto
        if let openedDB {
            let repo = NoteRepository(database: openedDB, attachmentStore: store, cryptoService: crypto)
            self.repository = repo
            self.pageTreeRepository = PageTreeRepository(notes: repo)
            self.searchEngine = SearchEngine(repository: repo, database: openedDB)
        } else {
            self.repository = nil
            self.pageTreeRepository = nil
            self.searchEngine = nil
        }

        let workspaceDatabase = openedDB ?? DatabaseManager.inMemoryOrUnavailable()
        let wsRepository = WorkspaceRepository(database: workspaceDatabase)
        self.workspaceRepository = wsRepository
        let wsStore = WorkspaceStore(repository: wsRepository)
        self.workspaceStore = wsStore
        self.crossLinkRepository = CrossLinkRepository(database: workspaceDatabase)
        self.blockWorkspaceStore = BlockWorkspaceStore(
            database: workspaceDatabase,
            workspaceStore: wsStore
        )
        self.drawioStore = DrawioStudioStore(database: workspaceDatabase)
        self.topologyMapStore = TopologyMapStore(database: workspaceDatabase)

        self.startupError = initErrorMessage
        self.drawioStore.appState = self
        self.topologyMapStore.appState = self

        self.workspaceStore.onOpenLinkedNote = { [weak self] noteId in
            self?.openNoteFromWorkspace(noteId: noteId)
        }
        wireIntegratedStudios()

        bootstrap()
        setupObservers()
        observePageLibraryMutations()
        startAutoLockMonitor()
    }

    deinit {
        autoLockTask?.cancel()
        toastDismissTask?.cancel()
        activeContextTask?.cancel()
        searchTask?.cancel()
        noteCatalogReloadTask?.cancel()
        noteCatalogProjectionTask?.cancel()
        for task in statsDebounceTasks.values {
            task.cancel()
        }
        for task in pendingSaveTasks.values {
            task.cancel()
        }
    }

    private func resolveInitialOnboardingPresentation() {
        let env = ProcessInfo.processInfo.environment
        let isHeadlessAuditOrTest = (env["AEXUS_AUDIT_DIR"]?.isEmpty == false)
            || (env["AEXUS_FUSION_AUDIT_DIR"]?.isEmpty == false)
            || (env["AEXUS_COMMERCIAL_AUDIT_DIR"]?.isEmpty == false)
            || env["XCTestConfigurationFilePath"] != nil
            || env["AEXUS_SKIP_ONBOARDING"] != nil
        let completed = UserDefaults.standard.bool(forKey: WelcomeOnboardingOverlayView.completedStorageKey)
        if !completed && !isHeadlessAuditOrTest {
            sidebarStore.isOnboardingPresented = true
        } else {
            sidebarStore.isOnboardingPresented = false
        }
    }

    private func bootstrap() {
        resolveInitialOnboardingPresentation()
        if let startupError {
            showToast(startupError, icon: "exclamationmark.triangle.fill", isError: true)
        }
        guard let repository else { return }
        do {
            _ = try repository.purgeDeletedNotes(olderThanDays: 30)
            defaultFolderId = try repository.defaultNotesFolder().id
            var loadedSettings = try repository.loadSettings()
            let typographyMigrationKey = "aexus.typographyDefaultsMigration.v3"
            if !UserDefaults.standard.bool(forKey: typographyMigrationKey) {
                UserDefaults.standard.set(true, forKey: typographyMigrationKey)
                var didUpgrade = false
                if loadedSettings.defaultFontSize == 18.0 || loadedSettings.defaultFontSize <= 13.0 {
                    loadedSettings.defaultFontSize = 15.5
                    didUpgrade = true
                }
                if loadedSettings.zoomScale < 0.7 || loadedSettings.zoomScale > 2.0 {
                    loadedSettings.zoomScale = 1.0
                    didUpgrade = true
                }
                if didUpgrade {
                    try? repository.saveSettings(loadedSettings)
                }
            }
            if loadedSettings.language != .system {
                AexusLocalization.shared.apply(from: loadedSettings)
            } else if AexusLocalization.shared.language != .system {
                loadedSettings.language = AexusLocalization.shared.language
            }
            settings = loadedSettings
            lastAppliedSortOption = settings.defaultSort
            lastAppliedSortDirection = settings.sortDirection
            sidebarStore.zoomScale = settings.clampedZoomScale
            sidebarStore.groupByDate = settings.groupByDate
            sidebarStore.activeSortOption = activeSortOption
            hasMasterPassword = cryptoService.hasMasterPassword()
            reloadAll()
            if selectedNoteId == nil {
                let firstId = displayedNoteRows.first?.id
                if let firstId {
                    pinNoteBody(firstId)
                    _ = try hydrateNoteForAction(id: firstId)
                }
                sidebarStore.selectedNoteId = firstId
                if let firstId {
                    sidebarStore.selectedNoteIds = [firstId]
                    navigationHistory.visit(firstId)
                    syncNavigationHistoryFlags()
                }
                lastObservedSelectedNoteId = firstId
                syncEditorStats(forTargetNoteId: firstId, preserveLinkCounts: false)
                refreshActiveNoteContext(forTargetNoteId: firstId)
            }
            if let firstQuick = activeNoteSummaries.first(where: { $0.isQuickNote && !$0.isDeleted && !$0.isLocked }) {
                quickNoteId = firstQuick.id
            }
        } catch {
            showToast(L10n.t("初始化工作区失败：\(error.localizedDescription)", "Failed to initialize workspace: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func setupObservers() {
        // Persist AppSettings changes automatically and keep sidebar sort/accent/zoom/language in sync.
        $settings
            .dropFirst()
            .sink { [weak self] newSettings in
                guard let self else { return }
                if !self.isSyncingLanguageFromLocalization && AexusLocalization.shared.language != newSettings.language {
                    AexusLocalization.shared.setLanguage(newSettings.language)
                }
                let clampedZoom = newSettings.clampedZoomScale
                if self.sidebarStore.zoomScale != clampedZoom {
                    self.sidebarStore.zoomScale = clampedZoom
                }
                if self.sidebarStore.groupByDate != newSettings.groupByDate {
                    self.sidebarStore.groupByDate = newSettings.groupByDate
                }
                let sortOrAccentChanged = self.sidebarStore.snapshot.accentHex != newSettings.accentColorHex
                    || self.lastAppliedSortOption != newSettings.defaultSort
                    || self.lastAppliedSortDirection != newSettings.sortDirection
                if sortOrAccentChanged {
                    self.lastAppliedSortOption = newSettings.defaultSort
                    self.lastAppliedSortDirection = newSettings.sortDirection
                    self.rebuildSidebarSnapshot(
                        defaultSortOverride: newSettings.defaultSort,
                        sortDirectionOverride: newSettings.sortDirection,
                        accentHexOverride: newSettings.accentColorHex
                    )
                }
                let resolvedSort = self.activeSortOption
                if self.sidebarStore.activeSortOption != resolvedSort {
                    self.sidebarStore.activeSortOption = resolvedSort
                }
            }
            .store(in: &cancellables)

        // Keep AppSettings + precomputed sidebar strings synchronized when language changes from anywhere.
        AexusLocalization.shared.$language
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] nextLanguage in
                guard let self else { return }
                if self.settings.language != nextLanguage {
                    self.isSyncingLanguageFromLocalization = true
                    self.settings.language = nextLanguage
                    self.isSyncingLanguageFromLocalization = false
                }
                self.cachedAvailableNoteSummaries = nil
                self.cachedAvailableNoteTuples = nil
                self.rebuildSidebarSnapshot()
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        $settings
            .dropFirst()
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] newSettings in
                guard let self else { return }
                try? self.repository?.saveSettings(newSettings)
            }
            .store(in: &cancellables)

        // Hydrate only the selected body; keep metadata navigation independent of cache residency.
        // Backlinks, outgoing links, and versions are fetched asynchronously.
        sidebarStore.$selectedNoteId
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newId in
                guard let self else { return }
                guard newId != self.lastObservedSelectedNoteId else { return }
                let previousId = self.lastObservedSelectedNoteId
                if let newId {
                    self.pinNoteBody(newId)
                    do {
                        _ = try self.hydrateNoteForAction(id: newId)
                    } catch {
                        self.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
                    }
                }
                if let previousId { self.unpinNoteBody(previousId) }
                self.lastObservedSelectedNoteId = newId
                Task { @MainActor [weak self] in self?.refreshNoteBodyPins() }
                if let newId, !self.isNavigatingHistory {
                    if !self.isLandingFromNodeFlow,
                       let previousId,
                       previousId != newId,
                       self.returnStack.activeDiagramTarget != nil {
                        let prevTitle = self.liveNoteTitle(for: previousId) ?? ""
                        self.returnStack.pushNote(noteId: previousId, title: prevTitle)
                    }
                    self.navigationHistory.visit(newId)
                    self.syncNavigationHistoryFlags()
                }
                if newId != nil && self.sidebarStore.centerMode == .databaseStudio {
                    self.sidebarStore.centerMode = .noteEditor
                }
                self.syncEditorStats(forTargetNoteId: newId, preserveLinkCounts: false)
                self.recordUserActivity()

                if let previousId, self.pendingDocumentSaves.currentIdentity(for: previousId) != nil {
                    Task { @MainActor [weak self] in
                        self?.commitDocumentSave(noteId: previousId)
                    }
                }
                self.refreshActiveNoteContext(forTargetNoteId: newId)
            }
            .store(in: &cancellables)

        // Keep Activity Rail tab synchronized whenever viewMode changes (⌘1/⌘2/⌘3/⌘4, toolbar, etc.).
        sidebarStore.$viewMode
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] mode in
                guard let self else { return }
                if mode == .graph {
                    if self.sidebarStore.activeSidebarTab != .graph {
                        self.sidebarStore.activeSidebarTab = .graph
                    }
                    if self.sidebarStore.centerMode != .topologyStudio {
                        self.sidebarStore.centerMode = .topologyStudio
                    }
                    return
                }
                if self.sidebarStore.centerMode != .noteEditor {
                    self.sidebarStore.centerMode = .noteEditor
                }
                switch mode {
                case .attachments:
                    if self.sidebarStore.activeSidebarTab != .attachments {
                        self.sidebarStore.activeSidebarTab = .attachments
                    }
                case .graph:
                    break
                case .list, .gallery:
                    if self.sidebarStore.activeSidebarTab == .attachments
                        || self.sidebarStore.activeSidebarTab == .graph
                        || self.sidebarStore.activeSidebarTab == .drawio
                        || self.sidebarStore.activeSidebarTab == .workspace {
                        self.sidebarStore.activeSidebarTab = .explorer
                    }
                    if mode == .gallery && (!self.liveDraftDocuments.isEmpty || !self.liveDraftMetadata.isEmpty) {
                        self.rebuildSidebarSnapshot()
                    }
                }
            }
            .store(in: &cancellables)

        // Views and menu commands observe SidebarStore directly; only keep the transition side effect here.
        var lastObservedCenterMode = sidebarStore.centerMode
        sidebarStore.$centerMode
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] nextMode in
                guard let self else { return }
                let previous = lastObservedCenterMode
                lastObservedCenterMode = nextMode
                if previous == .drawioStudio && nextMode != .drawioStudio && self.drawioStore.isBootstrapped {
                    self.drawioStore.canvasController.flushSnapshotNow()
                }
            }
            .store(in: &cancellables)

        sidebarStore.$viewMode
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] nextViewMode in
                guard let self else { return }
                if nextViewMode == .graph {
                    self.rebuildSidebarSnapshot()
                }
            }
            .store(in: &cancellables)

        sidebarStore.$activeSidebarTab
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] nextTab in
                guard let self else { return }
                if nextTab == .graph {
                    self.rebuildSidebarSnapshot()
                }
            }
            .store(in: &cancellables)

        // Keep sidebarStore.isSearchActive updated immediately without debounce.
        Publishers.CombineLatest(
            sidebarStore.$searchQuery,
            sidebarStore.$activeSearchFilters
        )
        .sink { [weak self] query, filters in
            guard let self else { return }
            let wasActive = self.sidebarStore.isSearchActive
            let active = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !filters.isEmpty
            if wasActive != active {
                self.sidebarStore.isSearchActive = active
            }
            if !active && (wasActive || !self.sidebarStore.searchResults.isEmpty) {
                self.searchTask?.cancel()
                self.lastSidebarSearch = nil
                self.pendingSidebarSearch = nil
                if !self.sidebarStore.searchResults.isEmpty {
                    self.sidebarStore.searchResults = []
                }
                self.rebuildSidebarSnapshot(isSearchActiveOverride: false, searchResultsOverride: [])
            }
        }
        .store(in: &cancellables)

        // Re-run debounced search whenever query, filters, scope, or destination changes.
        Publishers.CombineLatest4(
            sidebarStore.$searchQuery.debounce(for: .milliseconds(140), scheduler: RunLoop.main),
            sidebarStore.$activeSearchFilters,
            sidebarStore.$searchInCurrentFolderOnly,
            sidebarStore.$selectedDestination
        )
        .sink { [weak self] query, filters, inFolderOnly, destination in
            self?.runSearchIfNeeded(
                query: query,
                filters: filters,
                inFolderOnly: inFolderOnly,
                destination: destination,
                forceRefresh: false
            )
        }
        .store(in: &cancellables)

        // Rebuild precomputed displayedNotes whenever destination or tag filters change.
        Publishers.CombineLatest(
            sidebarStore.$selectedDestination,
            sidebarStore.$selectedTags
        )
        .dropFirst()
        .sink { [weak self] destination, tags in
            guard let self else { return }
            if !self.isPreservingCenterModeForSidebarMutation && self.sidebarStore.centerMode != .noteEditor {
                self.sidebarStore.centerMode = .noteEditor
            }
            guard !self.isBatchingSidebarUpdates else { return }
            self.rebuildSidebarSnapshot(
                selectedDestinationOverride: destination,
                selectedTagsOverride: tags
            )
            if destination != .recentlyDeleted {
                self.ensureSelectedNoteMatchesNonTrashContext()
            }
        }
        .store(in: &cancellables)
    }

    func preservingCenterMode(_ body: () -> Void) {
        let previous = isPreservingCenterModeForSidebarMutation
        isPreservingCenterModeForSidebarMutation = true
        body()
        isPreservingCenterModeForSidebarMutation = previous
    }

    func performBatchedSidebarUpdate(
        rebuildWhenSelectionUnchanged: Bool = true, _ body: () -> Void
    ) {
        let wasBatching = isBatchingSidebarUpdates
        let previousDestination = selectedDestination
        let previousTags = selectedTags
        isBatchingSidebarUpdates = true
        body()
        isBatchingSidebarUpdates = wasBatching
        if !wasBatching, rebuildWhenSelectionUnchanged || previousDestination != selectedDestination || previousTags != selectedTags {
            rebuildSidebarSnapshot()
        }
    }

    private func startAutoLockMonitor() {
        autoLockTask?.cancel()
        autoLockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000) // Check every 20s
                guard !Task.isCancelled, let self else { break }
                self.checkAutoLockTimeout()
            }
        }
    }

    private func checkAutoLockTimeout() {
        guard !unlockedNoteCache.isEmpty, settings.autoLockMinutes > 0 else { return }
        let elapsed = Date().timeIntervalSince(lastActivityDate)
        if elapsed >= TimeInterval(settings.autoLockMinutes * 60) {
            lockAllNotes(showToast: true, reason: "Locked notes closed after inactivity")
        }
    }

    public func recordUserActivity() {
        lastActivityDate = Date()
    }

    // MARK: - Snapshot & Cache Maintenance

    static func areTagCountsEqual(_ lhs: [(tag: String, count: Int)], _ rhs: [(tag: String, count: Int)]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for idx in lhs.indices {
            if lhs[idx].tag != rhs[idx].tag || lhs[idx].count != rhs[idx].count {
                return false
            }
        }
        return true
    }

    func invalidateDerivedNoteCaches() {
        cachedAvailableNoteSummaries = nil
        cachedAvailableNoteTuples = nil
    }

    func rebuildNotesByIdCache() {
        refreshNoteBodyPins()
        invalidateDerivedNoteCaches()
    }



    func syncEditorStatsFromActiveNote() {
        syncEditorStats(forTargetNoteId: sidebarStore.selectedNoteId, preserveLinkCounts: true)
    }

    func syncEditorStats(forTargetNoteId targetId: UUID?, preserveLinkCounts: Bool) {
        guard let targetId else {
            editorStatsStore.update(
                wordCount: 0,
                characterCount: 0,
                tags: [],
                backlinksCount: 0,
                outgoingLinksCount: 0,
                updatedAt: Date(),
                createdAt: Date()
            )
            return
        }
        let backlinksCount: Int
        let outgoingCount: Int
        if preserveLinkCounts {
            backlinksCount = isInspectorVisible ? activeBacklinks.count : editorStatsStore.backlinksCount
            outgoingCount = isInspectorVisible ? activeOutgoingLinks.count : editorStatsStore.outgoingLinksCount
        } else {
            backlinksCount = 0
            outgoingCount = 0
        }

        if let current = note(for: targetId) {
            let isRedacted = current.isLocked && unlockedNoteCache[targetId] == nil
            if let draftMeta = liveDraftMetadata[targetId] {
                editorStatsStore.update(
                    wordCount: isRedacted ? 0 : draftMeta.wordCount,
                    characterCount: isRedacted ? 0 : draftMeta.characterCount,
                    tags: isRedacted ? [] : draftMeta.tags,
                    backlinksCount: backlinksCount,
                    outgoingLinksCount: outgoingCount,
                    updatedAt: draftMeta.updatedAt,
                    createdAt: current.createdAt
                )
            } else if !isRedacted,
                      let draftDoc = liveDraftDocuments[targetId] ?? pendingDocumentSaves.latestDocument(for: targetId) {
                let metrics = LinkAndTagParser.analyze(
                    document: draftDoc,
                    attachments: attachmentsByNoteId[targetId] ?? []
                )
                editorStatsStore.update(
                    wordCount: metrics.wordCount,
                    characterCount: metrics.characterCount,
                    tags: metrics.tags,
                    backlinksCount: backlinksCount,
                    outgoingLinksCount: outgoingCount,
                    updatedAt: current.updatedAt,
                    createdAt: current.createdAt
                )
            } else if !isRedacted,
                      current.wordCount == 0,
                      current.characterCount == 0,
                      !current.document.segments.isEmpty {
                let metrics = LinkAndTagParser.analyze(
                    document: current.document,
                    attachments: attachmentsByNoteId[targetId] ?? []
                )
                editorStatsStore.update(
                    wordCount: metrics.wordCount,
                    characterCount: metrics.characterCount,
                    tags: current.tags.isEmpty ? metrics.tags : current.tags,
                    backlinksCount: backlinksCount,
                    outgoingLinksCount: outgoingCount,
                    updatedAt: current.updatedAt,
                    createdAt: current.createdAt
                )
            } else {
                editorStatsStore.update(
                    wordCount: isRedacted ? 0 : current.wordCount,
                    characterCount: isRedacted ? 0 : current.characterCount,
                    tags: isRedacted ? [] : current.tags,
                    backlinksCount: backlinksCount,
                    outgoingLinksCount: outgoingCount,
                    updatedAt: current.updatedAt,
                    createdAt: current.createdAt
                )
            }
            return
        }

        if let summary = referenceNoteSummary(for: targetId) {
            let isRedacted = summary.isLocked && unlockedNoteCache[targetId] == nil
            if let draftMeta = liveDraftMetadata[targetId] {
                editorStatsStore.update(
                    wordCount: isRedacted ? 0 : draftMeta.wordCount,
                    characterCount: isRedacted ? 0 : draftMeta.characterCount,
                    tags: isRedacted ? [] : draftMeta.tags,
                    backlinksCount: backlinksCount,
                    outgoingLinksCount: outgoingCount,
                    updatedAt: draftMeta.updatedAt,
                    createdAt: summary.createdAt
                )
            } else if !isRedacted,
                      let draftDoc = liveDraftDocuments[targetId] ?? pendingDocumentSaves.latestDocument(for: targetId) {
                let metrics = LinkAndTagParser.analyze(
                    document: draftDoc,
                    attachments: attachmentsByNoteId[targetId] ?? []
                )
                editorStatsStore.update(
                    wordCount: metrics.wordCount,
                    characterCount: metrics.characterCount,
                    tags: metrics.tags,
                    backlinksCount: backlinksCount,
                    outgoingLinksCount: outgoingCount,
                    updatedAt: summary.updatedAt,
                    createdAt: summary.createdAt
                )
            } else {
                editorStatsStore.update(
                    wordCount: isRedacted ? 0 : summary.wordCount,
                    characterCount: isRedacted ? 0 : summary.characterCount,
                    tags: isRedacted ? [] : summary.tags,
                    backlinksCount: backlinksCount,
                    outgoingLinksCount: outgoingCount,
                    updatedAt: summary.updatedAt,
                    createdAt: summary.createdAt
                )
            }
            return
        }

        editorStatsStore.update(
            wordCount: 0,
            characterCount: 0,
            tags: [],
            backlinksCount: 0,
            outgoingLinksCount: 0,
            updatedAt: Date(),
            createdAt: Date()
        )
    }

    // MARK: - Computed Properties (O(1) Cached Lookups)

    public var accentColor: Color {
        Color(hex: settings.accentColorHex)
    }

    public var preferredColorScheme: ColorScheme? {
        switch settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var foldersById: [UUID: Folder] {
        sidebarStore.snapshot.foldersById
    }


    public var isSearchActive: Bool {
        sidebarStore.isSearchActive
    }

    public var searchResultsByNoteId: [UUID: SearchResult] {
        sidebarStore.searchResultsByNoteId
    }

    public var availableNoteSummaries: [AexusEditor.NoteSummary] {
        if let cached = cachedAvailableNoteSummaries {
            return cached
        }
        let folderLookup = foldersById
        let built = activeNoteSummaries
            .filter { !$0.isDeleted }
            .map { note in
                let rawTitle = liveDraftMetadata[note.id]?.title ?? note.title
                let displayTitle = LaTeXDisplayFormatter.formatForDisplay(rawTitle)
                return AexusEditor.NoteSummary(
                    id: note.id,
                    title: displayTitle.isEmpty ? L10n.t("新建笔记", "New Note") : displayTitle,
                    folderName: folderLookup[note.folderId]?.name ?? L10n.t("笔记", "Notes")
                )
            }
        cachedAvailableNoteSummaries = built
        return built
    }

    public var availableNoteTuples: [(id: UUID, title: String)] {
        if let cached = cachedAvailableNoteTuples {
            return cached
        }
        let built = activeNoteSummaries
            .filter { !$0.isDeleted }
            .map { note in
                let rawTitle = liveDraftMetadata[note.id]?.title ?? note.title
                let displayTitle = LaTeXDisplayFormatter.formatForDisplay(rawTitle)
                return (id: note.id, title: displayTitle.isEmpty ? L10n.t("新建笔记", "New Note") : displayTitle)
            }
        cachedAvailableNoteTuples = built
        return built
    }

    public var availableTagNames: [String] {
        if let cached = cachedAvailableTagNames {
            return cached
        }
        let built = tagCounts.map(\.tag)
        cachedAvailableTagNames = built
        return built
    }

    public var currentDestinationTitle: String {
        sidebarStore.currentDestinationTitle
    }

    public var activeSortOption: NoteSortOption {
        if case .folder(let folderId) = selectedDestination,
           let pref = foldersById[folderId]?.sortPreference {
            return pref
        }
        return settings.defaultSort
    }


    /// Attachments belonging to active, unlocked notes (matching `AttachmentBrowserView`'s privacy filter).
    public var visibleAttachments: [Attachment] {
        sidebarStore.snapshot.attachments.visibleAttachments
    }

    /// Total byte size across visible (active, unlocked-note) attachments.
    public var totalAttachmentsBytes: Int64 {
        sidebarStore.snapshot.attachments.totalBytes
    }

    /// Visible attachment count for a specific category (or total visible count when `kind == nil`).
    public func attachmentCount(for kind: AttachmentKind?) -> Int {
        sidebarStore.snapshot.attachments.count(for: kind)
    }

    /// Returns the selected note (decrypted if unlocked in session, otherwise metadata note).
    public var activeNote: Note? {
        guard let selectedNoteId else { return nil }
        return note(for: selectedNoteId)
    }

    func baseNote(for id: UUID) -> Note? {
        cachedBaseNoteBody(for: id)
    }

    func pageLibraryNoteMetadata(for id: UUID) -> (title: String, isLocked: Bool)? {
        guard let metadata = noteSummary(for: id) else { return nil }
        return (liveNoteTitle(for: id) ?? metadata.title, metadata.isLocked)
    }

    public func note(for id: UUID) -> Note? {
        cachedNoteBody(for: id)
    }

    public func isNoteUnlocked(_ noteId: UUID) -> Bool {
        guard let target = referenceNoteSummary(for: noteId) else { return false }
        if !target.isLocked { return true }
        return unlockedNoteCache[noteId] != nil
    }

    /// True when a note is locked on disk and has NOT been unlocked in the current session.
    public func isNoteRedactedLocked(_ note: Note) -> Bool {
        note.isLocked && !isNoteUnlocked(note.id)
    }

    /// High-contrast primary foreground ink over solid accent fills (dark ink on Golden Yellow `#E5A900`).
    public var accentForegroundColor: Color {
        AppleNotesTheme.contrastingForeground(forAccentHex: settings.accentColorHex)
    }

    /// High-contrast secondary foreground ink over solid accent fills.
    public var accentSecondaryForegroundColor: Color {
        AppleNotesTheme.contrastingSecondaryForeground(forAccentHex: settings.accentColorHex)
    }


    public var lockedNotesCount: Int {
        sidebarStore.snapshot.lockedNotesCount
    }

    public var quickNotesCount: Int {
        sidebarStore.snapshot.quickNotesCount
    }

    public func childFolders(of parentId: UUID?) -> [Folder] {
        guard let rows = sidebarStore.snapshot.childFoldersByParent[parentId] else { return [] }
        return rows.compactMap { sidebarStore.snapshot.foldersById[$0.id] }
    }

    public func noteCount(inFolder folderId: UUID) -> Int {
        sidebarStore.snapshot.folderRowsById[folderId]?.noteCount ?? 0
    }

    public func matchCount(for smartFolder: SmartFolder) -> Int {
        if let row = sidebarStore.snapshot.smartFolderRows.first(where: { $0.id == smartFolder.id }) {
            return row.matchCount
        }
        do {
            return try evaluateSmartFolderMatchCount(smartFolder)
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return sidebarStore.snapshot.smartFolderRows.first(where: { $0.id == smartFolder.id })?.matchCount ?? 0
        }
    }

    public var passwordHint: String? {
        cryptoService.passwordHint()
    }

    // MARK: - Reload & Synchronization

    public func reloadAll() {
        guard let repository else { return }
        markNoteCatalogMutation()
        do {
            let fetchedFolders = try repository.fetchAllFolders()
            let fetchedDefaultFolderId = try repository.defaultNotesFolder().id
            let fetchedSmartFolders = try repository.fetchAllSmartFolders()
            let fetchedAttachments = try repository.fetchAllAttachments()
            let fetchedLinks = try repository.fetchAllLinks()
            let fetchedTaskCategories = (try? repository.fetchTaskCategories()) ?? []
            let fetchedIndexedTasks = (try? repository.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true)) ?? []
            let fetchedTemplates = try repository.fetchAllTemplates()
            let fetchedHasPassword = cryptoService.hasMasterPassword()
            let fetchedCrossLinks = (try? crossLinkRepository.fetchAllLinks()) ?? []

            guard prepareNoteCatalogReload(attachments: fetchedAttachments) else { return }
            guard try reloadNoteCatalog(smartFolders: fetchedSmartFolders, attachments: fetchedAttachments) else { return }
            let fetchedTags = try repository.tagCounts(forActiveSummaries: activeNoteSummaries)
            let filteredUnlocked: [UUID: Note]
            if unlockedNoteCache.isEmpty {
                filteredUnlocked = [:]
            } else {
                let validLockedIds = Set((activeNoteSummaries + recentlyDeletedNoteSummaries).filter(\.isLocked).map(\.id))
                filteredUnlocked = unlockedNoteCache.filter { validLockedIds.contains($0.key) }
            }

            if folders != fetchedFolders { folders = fetchedFolders }
            if defaultFolderId != fetchedDefaultFolderId { defaultFolderId = fetchedDefaultFolderId }
            if smartFolders != fetchedSmartFolders { smartFolders = fetchedSmartFolders }
            if allAttachments != fetchedAttachments { allAttachments = fetchedAttachments }
            if allLinks != fetchedLinks { allLinks = fetchedLinks }
            if cachedCrossLinks != fetchedCrossLinks { cachedCrossLinks = fetchedCrossLinks }
            if !Self.areTagCountsEqual(tagCounts, fetchedTags) {
                tagCounts = fetchedTags
                cachedAvailableTagNames = nil
            }
            if taskCategories != fetchedTaskCategories { taskCategories = fetchedTaskCategories }
            if indexedTasks != fetchedIndexedTasks { indexedTasks = fetchedIndexedTasks }
            if templates != fetchedTemplates { templates = fetchedTemplates }
            if hasMasterPassword != fetchedHasPassword { hasMasterPassword = fetchedHasPassword }
            if unlockedNoteCache != filteredUnlocked { unlockedNoteCache = filteredUnlocked }

            reloadPageTree()
            rebuildNotesByIdCache()
            navigationHistory.prune(keeping: Set(noteSummariesById.keys))
            syncNavigationHistoryFlags()
            rebuildSidebarSnapshot()
            syncEditorStatsFromActiveNote()
            if isSearchActive {
                runSearchIfNeeded()
            }
            if drawioStore.isBootstrapped {
                drawioStore.reloadDiagramsAndBindings()
                drawioStore.pushAllNoteMetadataOverlays()
            }
            refreshActiveNoteContext()
        } catch {
            showToast(L10n.t("刷新失败：\(error.localizedDescription)", "Refresh failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func reloadPageTree() {
        guard let entries = try? pageTreeRepository?.fetchLibrary(),
              pageLibraryStore.replaceEntries(entries) else { return }
        let deletedCount = pageLibraryStore.deletedCount
        if sidebarStore.recentlyDeletedPageCount != deletedCount {
            sidebarStore.recentlyDeletedPageCount = deletedCount
        }
    }

    func pageTreeEntry(for reference: PageTreeReference) -> PageTreeEntry? {
        pageLibraryStore.entry(for: reference)
    }

    public func pageChildren(pageId: UUID) -> [BlockWorkspaceBreadcrumb] {
        pageLibraryStore.activeChildren(of: .init(kind: .notion, id: pageId)).map { entry in
            let childNote = entry.kind == .notes ? pageLibraryNoteMetadata(for: entry.reference.id) : nil
            let rawTitle = childNote?.title ?? entry.title
            let title = LaTeXDisplayFormatter.formatForDisplay(rawTitle)
            return .init(destination: .page(entry.reference), title: title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : title,
                         icon: childNote?.isLocked == true ? "lock.doc" : entry.icon)
        }
    }

    public func pageBreadcrumbs(pageId: UUID) -> [BlockWorkspaceBreadcrumb] {
        pageBreadcrumbs(for: .init(kind: .notion, id: pageId))
    }

    func pageBreadcrumbs(for reference: PageTreeReference) -> [BlockWorkspaceBreadcrumb] {
        guard let current = pageLibraryStore.entry(for: reference) else { return [] }
        var crumbs: [BlockWorkspaceBreadcrumb] = []
        var cursor: PageTreeReference? = reference
        while let reference = cursor, let entry = pageLibraryStore.entry(for: reference) {
            let rawTitle = reference.kind == .notes ? (pageLibraryNoteMetadata(for: reference.id)?.title ?? entry.title) : entry.title
            let title = LaTeXDisplayFormatter.formatForDisplay(rawTitle)
            crumbs.append(.init(destination: .page(reference), title: title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : title, icon: entry.icon))
            cursor = entry.parent
        }
        let folders = sidebarStore.snapshot.foldersById
        var folderId: UUID? = current.folderId
        while let id = folderId, id != defaultFolderId, let folder = folders[id] {
            crumbs.append(.init(destination: .folder(id), title: folder.name, icon: folder.icon))
            folderId = folder.parentId
        }
        return crumbs.reversed()
    }

    public var pageLibraryFolderContents: BlockWorkspaceFolderContents? {
        guard let id = pageLibraryFolderId, let folder = sidebarStore.snapshot.foldersById[id] else { return nil }
        let pages = pageTreeEntries.filter { $0.folderId == id && $0.parent == nil && !$0.isDeleted }
        return .init(title: folder.name, pages: pages, subfolders: childFolders(of: id))
    }

    public func openPageDestination(_ destination: PageTreeDestination) {
        switch destination {
        case .folder(let id):
            openBlockWorkspace()
            pageLibraryStore.selectFolder(id)
            pageTreeCreationDestination = .folder(id)
        case .page(let reference):
            openPage(reference)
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
                if entity == "settings" {
                    if let updated = try? self.repository?.loadSettings(), self.settings != updated {
                        self.settings = updated
                    }
                } else if entity == "workspace_database" {
                    self.workspaceStore.reloadAll()
                    self.blockWorkspaceStore.reloadDatabaseMetadata()
                } else if entity == "workspace_item" {
                    self.workspaceStore.reloadAll()
                } else {
                    self.reloadAll()
                    if ["page_tree", "note", "block_page", "folder", "backup_restore"].contains(entity) {
                        self.blockWorkspaceStore.reloadAll()
                    }
                }
            }
        }
        pageLibraryMutationObserver = AnyCancellable { coordinator.removeObserver(token) }
    }

    public func openPage(_ reference: PageTreeReference) {
        switch reference.kind {
        case .notes:
            guard navigateToNoteReportingSuccess(id: reference.id) else { return }
            activeSidebarTab = .explorer
            viewMode = .list
        case .notion:
            openBlockWorkspace(pageId: reference.id)
        }
    }

    @discardableResult
    public func createPage(_ kind: PageTreeKind, in destination: PageTreeDestination? = nil) -> PageTreeReference? {
        let destination = destination ?? defaultFolderId.map(PageTreeDestination.folder)
        if kind == .notes {
            guard let note = createNewNote(inFolder: defaultFolderId, placement: destination) else { return nil }
            let reference = PageTreeReference(kind: .notes, id: note.id)
            openPage(reference)
            return reference
        }
        guard let pageTreeRepository else { return nil }
        do {
            try flushPendingSavesForTransition()
            let reference = try pageTreeRepository.create(kind: .notion, in: destination)
            blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false)
            blockWorkspaceStore.reloadAll()
            openPage(reference)
            return reference
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    @discardableResult
    public func movePage(_ reference: PageTreeReference, to destination: PageTreeDestination) -> Bool {
        changePageTree { repository in
            _ = try repository.move(reference, to: destination)
        }
    }

    @discardableResult
    public func duplicatePageTree(_ reference: PageTreeReference) -> PageTreeReference? {
        var copy: PageTreeReference?
        guard changePageTree({ repository in
            copy = try repository.duplicateSubtree(reference)
            workspaceStore.reloadAll()
        }), let copy else { return nil }
        openPage(copy)
        showToast(L10n.t("已复制页面及子页", "Duplicated page and subpages"), icon: "plus.square.on.square")
        return copy
    }

    @discardableResult
    public func movePage(_ reference: PageTreeReference, beside sibling: PageTreeReference, position: PageTreeSiblingPosition) -> Bool {
        changePageTree { try $0.move(reference, beside: sibling, position: position) }
    }

    public func trashPage(_ reference: PageTreeReference) {
        let didTrash = changePageTree { repository in
            try repository.trash(reference)
        }
        if didTrash, let selectedNoteId, pageTreeEntries.contains(where: {
            $0.kind == .notes && $0.reference.id == selectedNoteId && $0.isDeleted
        }) {
            self.selectedNoteId = nil
            selectedNoteIds = []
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
        changePageTree(allowingPendingNoteIDs: noteIDs) { repository in
            if try repository.fetchEntries(deleted: true).contains(where: { $0.reference == reference }) {
                switch reference.kind {
                case .notes:
                    try permanentlyDeleteNoteAndDiscardDraft(id: reference.id, repository: repository.notes)
                case .notion:
                    guard let database else { return }
                    try BlockPageRepository(database: database).permanentlyDeletePage(id: reference.id)
                }
            }
            for id in noteIDs where try repository.notes.fetchNote(id: id) == nil {
                try discardConfirmedNativeNoteDraft(noteId: id)
            }
        }
    }

    @discardableResult
    private func changePageTree(
        allowingPendingNoteIDs: Set<UUID>? = nil,
        _ change: (PageTreeRepository) throws -> Void
    ) -> Bool {
        guard let pageTreeRepository else { return false }
        do {
            if let allowingPendingNoteIDs {
                try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: allowingPendingNoteIDs) {
                    markNoteCatalogMutation()
                    try change(pageTreeRepository)
                    reloadAll()
                    blockWorkspaceStore.reloadAll()
                }
            } else {
                try withNativeWriteBarrier {
                    markNoteCatalogMutation()
                    try change(pageTreeRepository)
                    reloadAll()
                    blockWorkspaceStore.reloadAll()
                }
            }
            return true
        } catch {
            reloadAll()
            blockWorkspaceStore.reloadAll()
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return false
        }
    }

    private func nativeNoteIDs(inPageSubtree reference: PageTreeReference) -> Set<UUID> {
        var children: [PageTreeReference: [PageTreeReference]] = [:]
        for entry in pageTreeEntries {
            if let parent = entry.parent {
                children[parent, default: []].append(entry.reference)
            }
        }
        var pending = [reference]
        var visited = Set<PageTreeReference>()
        var noteIDs = Set<UUID>()
        while let current = pending.popLast() {
            guard visited.insert(current).inserted else { continue }
            if current.kind == .notes { noteIDs.insert(current.id) }
            pending.append(contentsOf: children[current] ?? [])
        }
        return noteIDs
    }

    public func refreshActiveNoteContext() {
        refreshActiveNoteContext(forTargetNoteId: sidebarStore.selectedNoteId)
    }

    public func refreshActiveNoteContext(forTargetNoteId targetNoteId: UUID?) {
        activeContextTask?.cancel()
        let contextRequestID = beginNativeActiveContextRequest()
        guard let noteId = targetNoteId, let repository else {
            if !activeBacklinks.isEmpty { activeBacklinks = [] }
            if !activeOutgoingLinks.isEmpty { activeOutgoingLinks = [] }
            if !activeVersions.isEmpty { activeVersions = [] }
            if !activeDrawioBacklinks.isEmpty { activeDrawioBacklinks = [] }
            if !activeCrossLinks.isEmpty { activeCrossLinks = [] }
            editorStatsStore.backlinksCount = 0
            editorStatsStore.outgoingLinksCount = 0
            return
        }

        let repo = repository
        let drawioRepo = drawioStore.repository
        let crossRepo = crossLinkRepository
        let unlockedIds = Set(unlockedNoteCache.keys)
        let includeInspectorDetails = isInspectorVisible
        activeContextTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () throws -> ([NoteLink], [NoteLink], [NoteVersion]?, [DrawioNoteBacklink], [ResolvedCrossLinkSummary]) in
                try Task.checkCancellation()
                let backlinks = (try? repo.fetchBacklinks(for: noteId)) ?? []
                try Task.checkCancellation()
                let outgoing = (try? repo.fetchOutgoingLinks(for: noteId)) ?? []
                try Task.checkCancellation()
                let versions: [NoteVersion]? = includeInspectorDetails ? ((try? repo.fetchVersions(for: noteId)) ?? []) : nil
                try Task.checkCancellation()
                let drawioLinks = (try? drawioRepo?.fetchDiagramBacklinks(forNote: noteId)) ?? []
                try Task.checkCancellation()
                let crossLinks = (try? crossRepo.resolvedBacklinks(for: .note, id: noteId, unlockedNoteIds: unlockedIds)) ?? []
                return (backlinks, outgoing, versions, drawioLinks, crossLinks)
            }
            let fetched = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard !Task.isCancelled, let self, let fetched,
                  self.sidebarStore.selectedNoteId == noteId,
                  self.isCurrentNativeActiveContextRequest(contextRequestID) else { return }
            self.editorStatsStore.backlinksCount = fetched.0.count
            self.editorStatsStore.outgoingLinksCount = fetched.1.count
            if self.isInspectorVisible {
                self.activeBacklinks = fetched.0
                self.activeOutgoingLinks = fetched.1
                if let versions = fetched.2 { self.activeVersions = versions }
            }
            self.activeDrawioBacklinks = fetched.3
            self.activeCrossLinks = fetched.4
        }
    }

    // MARK: - Attachments & Async Vision / PDF OCR

    public func handleAttachmentAdded(_ attachment: Attachment) {
        let isOwnerLocked = noteSummary(for: attachment.noteId)?.isLocked == true
        var sanitizedAttachment = attachment
        if isOwnerLocked {
            sanitizedAttachment.ocrText = nil
        }

        let repo: NoteRepository
        do {
            repo = try requireRepository()
            markNoteCatalogMutation(for: sanitizedAttachment.noteId)
            try repo.saveAttachment(sanitizedAttachment)
            reloadAll()
        } catch {
            showToast(L10n.t("保存附件失败：\(error.localizedDescription)", "Failed to save attachment: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return
        }

        // Privacy guard: NEVER run Vision/PDF OCR or persist plaintext ocrText for locked notes.
        guard !isOwnerLocked else { return }

        let ocr = self.ocrService
        Task { [weak self] in
            guard (try? await ocr.indexAttachment(sanitizedAttachment, in: repo)) != nil,
                  let self, self.noteSummary(for: sanitizedAttachment.noteId)?.isLocked != true else { return }
            self.reloadAll()
            self.showToast(L10n.t("已完成 \(sanitizedAttachment.filename) 的 OCR 索引", "Indexed OCR text from \(sanitizedAttachment.filename)"), icon: "text.viewfinder")
        }
    }

    public func attachFilesFromPanelToActiveNote() {
        guard let noteId = activeNote?.id, isNoteUnlocked(noteId) else { return }
        let urls = WindowManager.shared.chooseAttachmentFiles()
        guard !urls.isEmpty else { return }

        do {
            let addedCount = try withNativeWriteBarrier {
                guard let active = try hydrateNoteForAction(id: noteId),
                      !active.isDeleted, isNoteUnlocked(noteId) else { return 0 }
                var doc = active.document
                var addedAttachments: [Attachment] = []
                for url in urls {
                    do {
                        var attachment = try attachmentStore.importFile(from: url, noteId: active.id)
                        if active.isLocked {
                            attachment.ocrText = nil
                        }
                        doc.segments.append(.attachment(id: UUID(), attachmentId: attachment.id, displaySize: .large))
                        addedAttachments.append(attachment)
                    } catch {
                        showToast(L10n.t("无法添加附件 \(url.lastPathComponent)", "Could not attach \(url.lastPathComponent)"), icon: "exclamationmark.triangle.fill", isError: true)
                    }
                }
                if !addedAttachments.isEmpty {
                    updateNoteDocument(note: active, document: doc)
                    for attachment in addedAttachments {
                        handleAttachmentAdded(attachment)
                    }
                }
                return addedAttachments.count
            }
            if addedCount > 0 {
                showToast(L10n.t("已添加 \(addedCount) 个附件", "Attached \(addedCount) file\(addedCount == 1 ? "" : "s")"), icon: "paperclip")
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteAttachment(id attachmentId: UUID) {
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation(for: allAttachments.first(where: { $0.id == attachmentId })?.noteId)
                try requireRepository().deleteAttachment(id: attachmentId)
                reloadAll()
            }
        } catch {
            showToast(L10n.t("删除附件失败：\(error.localizedDescription)", "Delete attachment failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteAttachment(_ attachment: Attachment) {
        do {
            try withNativeWriteBarrier {
                if var owner = try hydrateNoteForAction(id: attachment.noteId), isNoteUnlocked(owner.id) {
                    owner.document.removeAttachmentReferences(to: attachment.id)
                    updateNoteDocument(note: owner, document: owner.document)
                    commitDocumentSave(noteId: owner.id)
                }
                try withNativeWriteBarrier {
                    markNoteCatalogMutation(for: attachment.noteId)
                    try requireRepository().deleteAttachment(id: attachment.id)
                    _ = retireDurableNativeNoteOverlay(noteId: attachment.noteId)
                    reloadAll()
                    showToast(L10n.t("已删除附件", "Deleted attachment"), icon: "trash")
                }
            }
        } catch {
            showToast(L10n.t("删除附件失败：\(error.localizedDescription)", "Delete attachment failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

}
