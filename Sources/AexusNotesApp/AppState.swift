import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace
import AexusStudy

// MARK: - Navigation & Workspace Enums

public enum SidebarDestination: Hashable, Identifiable {
    case allNotes
    case quickNotes
    case locked
    case folder(UUID)
    case smartFolder(UUID)
    case taskCategory(UUID)
    case recentlyDeleted

    public var id: String {
        switch self {
        case .allNotes: return "allNotes"
        case .quickNotes: return "quickNotes"
        case .locked: return "locked"
        case .folder(let id): return "folder:\(id.uuidString)"
        case .smartFolder(let id): return "smartFolder:\(id.uuidString)"
        case .taskCategory(let id): return "taskCategory:\(id.uuidString)"
        case .recentlyDeleted: return "recentlyDeleted"
        }
    }
}

public enum SidebarActivityTab: String, CaseIterable, Identifiable {
    case explorer
    case search
    case study
    case workspace
    case mindmap
    case tagsAndSmart
    case attachments
    case graph
    case drawio
    case trash

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .explorer: return "Files"
        case .search: return "Search"
        case .study: return "Study Studio"
        case .workspace: return "Pages & Databases"
        case .mindmap: return "Mind Maps"
        case .tagsAndSmart: return "Tags & Smart Folders"
        case .attachments: return "Attachments"
        case .graph: return "Knowledge Graph"
        case .drawio: return "Draw.io Studio"
        case .trash: return "Recently Deleted"
        }
    }

    public var systemImage: String {
        switch self {
        case .explorer: return "folder"
        case .search: return "magnifyingglass"
        case .study: return "book.pages"
        case .workspace: return "square.grid.2x2"
        case .mindmap: return "arrow.triangle.branch"
        case .tagsAndSmart: return "tag"
        case .attachments: return "paperclip"
        case .graph: return "point.3.connected.trianglepath.dotted"
        case .drawio: return "flowchart"
        case .trash: return "trash"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .explorer: return "⌃1"
        case .search: return "⌃2"
        case .study: return "⌘6"
        case .workspace: return "⌘7"
        case .mindmap: return "⌘8"
        case .tagsAndSmart: return "⌃3"
        case .attachments: return "⌃4"
        case .graph: return "⌃5"
        case .drawio: return "⌘5"
        case .trash: return "⌃6"
        }
    }
}

public enum ExplorerScope: String, CaseIterable, Identifiable {
    case tree
    case all
    case quick
    case locked

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tree: return "Tree"
        case .all: return "All"
        case .quick: return "Quick"
        case .locked: return "Locked"
        }
    }
}

public enum WorkspaceViewMode: String, CaseIterable, Identifiable {
    case list
    case gallery
    case attachments
    case graph

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .list: return "List"
        case .gallery: return "Gallery"
        case .attachments: return "Attachments"
        case .graph: return "Knowledge Graph"
        }
    }

    public var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .gallery: return "square.grid.2x2"
        case .attachments: return "paperclip"
        case .graph: return "point.3.connected.trianglepath.dotted"
        }
    }
}

public enum NoteExportFormat: String, CaseIterable, Identifiable {
    case markdown
    case html
    case pdf
    case rtf
    case plainText

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .markdown: return "Markdown (.md)"
        case .html: return "HTML (.html)"
        case .pdf: return "PDF (.pdf)"
        case .rtf: return "Rich Text (.rtf)"
        case .plainText: return "Plain Text (.txt)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .html: return "html"
        case .pdf: return "pdf"
        case .rtf: return "rtf"
        case .plainText: return "txt"
        }
    }

    public var utType: UTType {
        switch self {
        case .markdown: return UTType(filenameExtension: "md") ?? .plainText
        case .html: return .html
        case .pdf: return .pdf
        case .rtf: return .rtf
        case .plainText: return .plainText
        }
    }
}

public struct ToastItem: Identifiable, Equatable {
    public let id = UUID()
    public let message: String
    public let icon: String
    public let isError: Bool

    public init(message: String, icon: String = "checkmark.circle.fill", isError: Bool = false) {
        self.message = message
        self.icon = icon
        self.isError = isError
    }
}

public struct PasswordPromptRequest: Identifiable {
    public enum Action {
        case lockNote(UUID)
        case removeLock(UUID)
    }

    public let id = UUID()
    public let action: Action
    public let title: String
    public let subtitle: String
}

// MARK: - AppState

/// Main observable state container wiring all `AexusCore` services to the native macOS SwiftUI shell.
@MainActor
public final class AppState: ObservableObject {
    // MARK: Core Services
    public let database: DatabaseManager?
    public let attachmentStore: AttachmentStore
    public let cryptoService: NoteCryptoService
    public let repository: NoteRepository?
    public let searchEngine: SearchEngine?
    public let workspaceRepository: WorkspaceRepository
    public let workspaceStore: WorkspaceStore
    public let crossLinkRepository: CrossLinkRepository
    public let studyStore: StudyStore
    public let blockWorkspaceStore: BlockWorkspaceStore
    public let mindMapStore: MindMapStudioStore
    public let ocrService: OCRService
    public let importExportService: ImportExportService
    public let backupManager: BackupManager
    public let editorCommandController: EditorCommandController
    public let quickNoteCommandController: EditorCommandController

    // MARK: Decoupled High-Performance UI Stores
    public let sidebarStore = SidebarStore()
    public let editorStatsStore = EditorStatsStore()
    public let mapStore: XmindNodeStyleStore
    public let drawioStore: DrawioStudioStore

    private struct StorageUnavailableError: LocalizedError {
        var errorDescription: String? { "Local database storage is unavailable." }
    }

    private func requireRepository() throws -> NoteRepository {
        guard let repository else { throw StorageUnavailableError() }
        return repository
    }

    private struct LiveDraftMetadata: Equatable {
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
    @Published public var notes: [Note] = []
    @Published public var recentlyDeletedNotes: [Note] = []
    @Published public var smartFolders: [SmartFolder] = []
    @Published public var allAttachments: [Attachment] = []
    @Published public var allLinks: [NoteLink] = []
    @Published public var tagCounts: [(tag: String, count: Int)] = []
    @Published public var taskCategories: [TaskCategory] = []
    @Published public var indexedTasks: [IndexedNoteTask] = []
    @Published public var templates: [NoteTemplate] = []
    @Published public var settings: AppSettings = AppSettings()
    @Published public var hasMasterPassword: Bool = false

    // MARK: Forwarded SidebarStore Properties (Zero-Broadcast Decoupling)
    public var activeSidebarTab: SidebarActivityTab {
        get { sidebarStore.activeSidebarTab }
        set {
            if sidebarStore.activeSidebarTab != newValue {
                sidebarStore.activeSidebarTab = newValue
            }
        }
    }

    public var centerMode: WorkspaceCenterMode {
        get { sidebarStore.centerMode }
        set {
            if sidebarStore.centerMode != newValue {
                sidebarStore.centerMode = newValue
            }
        }
    }

    public var isSidebarPanelExpanded: Bool {
        get { sidebarStore.isSidebarPanelExpanded }
        set {
            if sidebarStore.isSidebarPanelExpanded != newValue {
                sidebarStore.isSidebarPanelExpanded = newValue
            }
        }
    }

    public var explorerScope: ExplorerScope {
        get { sidebarStore.explorerScope }
        set {
            if sidebarStore.explorerScope != newValue {
                sidebarStore.explorerScope = newValue
            }
        }
    }

    public var isSplitNotesListVisible: Bool {
        get { sidebarStore.isSplitNotesListVisible }
        set {
            if sidebarStore.isSplitNotesListVisible != newValue {
                sidebarStore.isSplitNotesListVisible = newValue
            }
        }
    }

    public var selectedAttachmentKindFilter: AttachmentKind? {
        get { sidebarStore.selectedAttachmentKindFilter }
        set {
            if sidebarStore.selectedAttachmentKindFilter != newValue {
                sidebarStore.selectedAttachmentKindFilter = newValue
            }
        }
    }

    public var selectedDestination: SidebarDestination {
        get { sidebarStore.selectedDestination }
        set {
            if sidebarStore.selectedDestination != newValue {
                sidebarStore.selectedDestination = newValue
            }
        }
    }

    public var viewMode: WorkspaceViewMode {
        get { sidebarStore.viewMode }
        set {
            if sidebarStore.viewMode != newValue {
                sidebarStore.viewMode = newValue
            }
        }
    }

    public var selectedTags: Set<String> {
        get { sidebarStore.selectedTags }
        set {
            if sidebarStore.selectedTags != newValue {
                sidebarStore.selectedTags = newValue
            }
        }
    }

    public var searchQuery: String {
        get { sidebarStore.searchQuery }
        set {
            if sidebarStore.searchQuery != newValue {
                sidebarStore.searchQuery = newValue
            }
        }
    }

    public var activeSearchFilters: Set<SearchFilter> {
        get { sidebarStore.activeSearchFilters }
        set {
            if sidebarStore.activeSearchFilters != newValue {
                sidebarStore.activeSearchFilters = newValue
            }
        }
    }

    public var searchInCurrentFolderOnly: Bool {
        get { sidebarStore.searchInCurrentFolderOnly }
        set {
            if sidebarStore.searchInCurrentFolderOnly != newValue {
                sidebarStore.searchInCurrentFolderOnly = newValue
            }
        }
    }

    public var searchResults: [SearchResult] {
        get { sidebarStore.searchResults }
        set {
            if sidebarStore.searchResults != newValue {
                sidebarStore.searchResults = newValue
            }
        }
    }

    public var searchFocusToken: UUID {
        get { sidebarStore.searchFocusToken }
        set {
            if sidebarStore.searchFocusToken != newValue {
                sidebarStore.searchFocusToken = newValue
            }
        }
    }

    public var shouldFocusSearchField: Bool {
        get { sidebarStore.shouldFocusSearchField }
        set {
            if sidebarStore.shouldFocusSearchField != newValue {
                sidebarStore.shouldFocusSearchField = newValue
            }
        }
    }

    public var selectedNoteId: UUID? {
        get { sidebarStore.selectedNoteId }
        set {
            if sidebarStore.selectedNoteId != newValue {
                sidebarStore.selectedNoteId = newValue
            }
        }
    }

    public var selectedNoteIds: Set<UUID> {
        get { sidebarStore.selectedNoteIds }
        set {
            if sidebarStore.selectedNoteIds != newValue {
                sidebarStore.selectedNoteIds = newValue
            }
        }
    }

    public var isTemplatePickerPresented: Bool {
        get { sidebarStore.isTemplatePickerPresented }
        set {
            if sidebarStore.isTemplatePickerPresented != newValue {
                sidebarStore.isTemplatePickerPresented = newValue
            }
        }
    }

    // MARK: Selection & Active Note Context
    @Published public var quickNoteId: UUID?
    @Published public var unlockedNoteCache: [UUID: Note] = [:]
    @Published public var activeBacklinks: [NoteLink] = []
    @Published public var activeOutgoingLinks: [NoteLink] = []
    @Published public var activeVersions: [NoteVersion] = []
    @Published public var activeDrawioBacklinks: [DrawioNoteBacklink] = []
    @Published public var activeCrossLinks: [ResolvedCrossLinkSummary] = []

    // MARK: Layout & UI Modals
    @Published public var columnVisibility: NavigationSplitViewVisibility = .all
    @Published public var isFocusMode: Bool = false
    @Published public var isInspectorVisible: Bool = false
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
    private var sessionMasterPassword: String?
    private var pendingLockAfterPasswordSetupNoteId: UUID?
    private var liveDraftDocuments: [UUID: NoteDocument] = [:]
    private var liveDraftMetadata: [UUID: LiveDraftMetadata] = [:]
    private var statsDebounceTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingSaveTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingSaveDocuments: [UUID: NoteDocument] = [:]
    private var cachedNotesById: [UUID: Note] = [:]
    private var lastObservedSelectedNoteId: UUID?
    private var navigationHistory = NoteNavigationHistory(maxEntries: 50)
    private var isNavigatingHistory: Bool = false
    private var isBatchingSidebarUpdates: Bool = false
    private var lastAppliedSortOption: NoteSortOption = .dateEdited
    private var lastAppliedSortDirection: SortDirection = .descending
    private var activeContextTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var lastAutoSnapshotDate: [UUID: Date] = [:]
    private var lastAutoSnapshotCharCount: [UUID: Int] = [:]
    private var lastActivityDate: Date = Date()
    private var autoLockTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    // MARK: Initialization

    public init(
        databaseURL: URL? = nil,
        attachmentsBaseURL: URL? = nil,
        mapDefaults: UserDefaults = .standard
    ) {
        self.mapStore = XmindNodeStyleStore(defaults: mapDefaults)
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
            initErrorMessage = "Primary database failed to open (\(error.localizedDescription)). Running in temporary storage."
            do {
                openedDB = try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:"))
            } catch let memoryError {
                let fallbackURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("aexus-notes-fallback-\(UUID().uuidString).sqlite")
                do {
                    openedDB = try DatabaseManager(databaseURL: fallbackURL)
                } catch let tempError {
                    initErrorMessage = "Storage initialization failed: \(error.localizedDescription) (memory: \(memoryError.localizedDescription), temp: \(tempError.localizedDescription))"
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
            self.searchEngine = SearchEngine(repository: repo, database: openedDB)
        } else {
            self.repository = nil
            self.searchEngine = nil
        }

        let workspaceDatabase = openedDB ?? (try! DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:")))
        let wsRepository = WorkspaceRepository(database: workspaceDatabase)
        self.workspaceRepository = wsRepository
        let wsStore = WorkspaceStore(repository: wsRepository)
        self.workspaceStore = wsStore
        self.crossLinkRepository = CrossLinkRepository(database: workspaceDatabase)
        self.studyStore = StudyStore(
            database: workspaceDatabase,
            storageRootURL: store.baseURL.appendingPathComponent("StudyLibrary", isDirectory: true),
            autoSeedSampleIfEmpty: true
        )
        self.blockWorkspaceStore = BlockWorkspaceStore(
            database: workspaceDatabase,
            workspaceStore: wsStore
        )
        self.mindMapStore = MindMapStudioStore(database: workspaceDatabase)
        self.drawioStore = DrawioStudioStore(database: workspaceDatabase)

        self.startupError = initErrorMessage
        self.drawioStore.appState = self

        self.workspaceStore.onOpenLinkedNote = { [weak self] noteId in
            self?.openNoteFromWorkspace(noteId: noteId)
        }
        wireIntegratedStudios()

        bootstrap()
        setupObservers()
        startAutoLockMonitor()
    }

    deinit {
        autoLockTask?.cancel()
        toastDismissTask?.cancel()
        activeContextTask?.cancel()
        searchTask?.cancel()
        for task in statsDebounceTasks.values {
            task.cancel()
        }
        for task in pendingSaveTasks.values {
            task.cancel()
        }
    }

    private func bootstrap() {
        if let startupError {
            showToast(startupError, icon: "exclamationmark.triangle.fill", isError: true)
        }
        guard let repository else { return }
        do {
            _ = try repository.purgeDeletedNotes(olderThanDays: 30)
            defaultFolderId = try repository.defaultNotesFolder().id
            var loadedSettings = try repository.loadSettings()
            let typographyMigrationKey = "aexus.typographyDefaultsMigration.v2"
            if !UserDefaults.standard.bool(forKey: typographyMigrationKey) {
                UserDefaults.standard.set(true, forKey: typographyMigrationKey)
                var didUpgrade = false
                if loadedSettings.defaultFontSize <= 16.0 {
                    loadedSettings.defaultFontSize = 18
                    didUpgrade = true
                }
                if loadedSettings.zoomScale < 1.0 {
                    loadedSettings.zoomScale = 1.0
                    didUpgrade = true
                }
                if didUpgrade {
                    try? repository.saveSettings(loadedSettings)
                }
            }
            let firstLineBodyMetaKey = "settings.first_line_body_migrated.v2"
            let firstLineBodyMigratedAtKey = "settings.first_line_body_migrated_at"
            if (try? database?.metadataValue(forKey: firstLineBodyMetaKey)) == nil {
                if loadedSettings.newNoteStartsWith == .title {
                    loadedSettings.newNoteStartsWith = .body
                    try? repository.saveSettings(loadedSettings)
                }
                try? repository.refreshBuiltInTemplatesToBodyDefault()
                if let existingNotes = try? repository.fetchAllNotes(includeDeleted: true) {
                    for var candidate in existingNotes where !candidate.isLocked {
                        if Self.normalizeLeadingTitleParagraphToBody(&candidate.document) {
                            _ = try? repository.saveNote(candidate, preserveUpdatedAt: true)
                        }
                    }
                }
                try? database?.setMetadataValue(Data("1".utf8), forKey: firstLineBodyMetaKey)
                let migratedTimestamp = String(Date().timeIntervalSince1970)
                try? database?.setMetadataValue(Data(migratedTimestamp.utf8), forKey: firstLineBodyMigratedAtKey)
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
                let firstId = displayedNotes.first?.id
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
            if let firstQuick = notes.first(where: { $0.isQuickNote && !$0.isDeleted && !$0.isLocked }) {
                quickNoteId = firstQuick.id
            }
        } catch {
            showToast("Failed to initialize workspace: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func setupObservers() {
        // Persist AppSettings changes automatically and keep sidebar sort/accent/zoom in sync.
        $settings
            .dropFirst()
            .sink { [weak self] newSettings in
                guard let self else { return }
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

        $settings
            .dropFirst()
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] newSettings in
                guard let self else { return }
                try? self.repository?.saveSettings(newSettings)
            }
            .store(in: &cancellables)

        // Instant note switching (< 5ms): update editor stats immediately, defer prior autosave,
        // and fetch backlinks/outgoing links/versions asynchronously off the main thread.
        sidebarStore.$selectedNoteId
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newId in
                guard let self else { return }
                guard newId != self.lastObservedSelectedNoteId else { return }
                let previousId = self.lastObservedSelectedNoteId
                self.lastObservedSelectedNoteId = newId
                if let newId, !self.isNavigatingHistory {
                    self.navigationHistory.visit(newId)
                    self.syncNavigationHistoryFlags()
                }
                if newId != nil && self.sidebarStore.centerMode == .databaseStudio {
                    self.sidebarStore.centerMode = .noteEditor
                }
                self.objectWillChange.send()
                self.syncEditorStats(forTargetNoteId: newId, preserveLinkCounts: false)
                self.recordUserActivity()

                if let previousId, self.pendingSaveDocuments[previousId] != nil {
                    Task { @MainActor [weak self] in
                        self?.commitDocumentSave(noteId: previousId)
                    }
                }
                self.refreshActiveNoteContext(forTargetNoteId: newId)
            }
            .store(in: &cancellables)

        sidebarStore.$selectedNoteIds
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        // Keep Activity Rail tab synchronized whenever viewMode changes (⌘1/⌘2/⌘3/⌘4, toolbar, etc.).
        sidebarStore.$viewMode
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] mode in
                guard let self else { return }
                if self.sidebarStore.centerMode != .noteEditor {
                    self.sidebarStore.centerMode = .noteEditor
                }
                self.objectWillChange.send()
                switch mode {
                case .attachments:
                    if self.sidebarStore.activeSidebarTab != .attachments {
                        self.sidebarStore.activeSidebarTab = .attachments
                    }
                case .graph:
                    if self.sidebarStore.activeSidebarTab != .graph {
                        self.sidebarStore.activeSidebarTab = .graph
                    }
                case .list, .gallery:
                    if self.sidebarStore.activeSidebarTab == .attachments
                        || self.sidebarStore.activeSidebarTab == .graph
                        || self.sidebarStore.activeSidebarTab == .drawio
                        || self.sidebarStore.activeSidebarTab == .study
                        || self.sidebarStore.activeSidebarTab == .workspace
                        || self.sidebarStore.activeSidebarTab == .mindmap {
                        self.sidebarStore.activeSidebarTab = .explorer
                    }
                }
            }
            .store(in: &cancellables)

        // Notify AppState observers only for shell-level chrome state that MainWorkspaceView / Menus read.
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
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        sidebarStore.$isSidebarPanelExpanded
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        sidebarStore.$isSplitNotesListVisible
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        sidebarStore.$isTemplatePickerPresented
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        sidebarStore.$selectedAttachmentKindFilter
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                if self.sidebarStore.viewMode == .attachments {
                    self.objectWillChange.send()
                }
            }
            .store(in: &cancellables)

        sidebarStore.$searchFocusToken
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                if self.sidebarStore.viewMode == .gallery || self.sidebarStore.isSplitNotesListVisible {
                    self.objectWillChange.send()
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
                if !self.sidebarStore.searchResults.isEmpty {
                    self.sidebarStore.searchResults = []
                }
                self.rebuildSidebarSnapshot(isSearchActiveOverride: false, searchResultsOverride: [])
            }
            if self.sidebarStore.viewMode == .gallery || self.sidebarStore.isSplitNotesListVisible {
                self.objectWillChange.send()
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
                destination: destination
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
            if self.sidebarStore.centerMode != .noteEditor {
                self.sidebarStore.centerMode = .noteEditor
            }
            guard !self.isBatchingSidebarUpdates else { return }
            self.rebuildSidebarSnapshot(
                selectedDestinationOverride: destination,
                selectedTagsOverride: tags
            )
            if self.sidebarStore.viewMode == .gallery || self.sidebarStore.isSplitNotesListVisible {
                self.objectWillChange.send()
            }
        }
        .store(in: &cancellables)
    }

    private func performBatchedSidebarUpdate(_ body: () -> Void) {
        let wasBatching = isBatchingSidebarUpdates
        isBatchingSidebarUpdates = true
        body()
        isBatchingSidebarUpdates = wasBatching
        if !wasBatching {
            rebuildSidebarSnapshot()
            if sidebarStore.viewMode == .gallery || sidebarStore.isSplitNotesListVisible {
                objectWillChange.send()
            }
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

    private static func areTagCountsEqual(_ lhs: [(tag: String, count: Int)], _ rhs: [(tag: String, count: Int)]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for idx in lhs.indices {
            if lhs[idx].tag != rhs[idx].tag || lhs[idx].count != rhs[idx].count {
                return false
            }
        }
        return true
    }

    private func rebuildNotesByIdCache() {
        var map: [UUID: Note] = [:]
        map.reserveCapacity(notes.count + recentlyDeletedNotes.count)
        for note in notes {
            map[note.id] = unlockedNoteCache[note.id] ?? note
        }
        for note in recentlyDeletedNotes {
            map[note.id] = unlockedNoteCache[note.id] ?? note
        }
        cachedNotesById = map
    }

    private func notesWithLiveMetadataOverlays() -> [Note] {
        guard !liveDraftMetadata.isEmpty else { return notes }
        return notes.map { note in
            guard let draftMeta = liveDraftMetadata[note.id] else { return note }
            var copy = note
            copy.title = draftMeta.title
            copy.snippet = copy.isLocked ? "" : draftMeta.snippet
            copy.plainText = copy.isLocked ? "" : draftMeta.plainText
            copy.tags = copy.isLocked ? [] : draftMeta.tags
            copy.hasChecklist = draftMeta.hasChecklist
            copy.hasAttachments = draftMeta.hasAttachments
            copy.hasTables = draftMeta.hasTables
            copy.hasSketches = draftMeta.hasSketches
            copy.hasLinks = draftMeta.hasLinks
            copy.hasMath = draftMeta.hasMath
            copy.wordCount = draftMeta.wordCount
            copy.characterCount = draftMeta.characterCount
            if copy.thumbnailAttachmentId == nil {
                copy.thumbnailAttachmentId = draftMeta.thumbnailAttachmentId
            }
            copy.updatedAt = draftMeta.updatedAt
            return copy
        }
    }

    private func rebuildSidebarSnapshot(
        selectedDestinationOverride: SidebarDestination? = nil,
        selectedTagsOverride: Set<String>? = nil,
        isSearchActiveOverride: Bool? = nil,
        searchResultsOverride: [SearchResult]? = nil,
        defaultSortOverride: NoteSortOption? = nil,
        sortDirectionOverride: SortDirection? = nil,
        accentHexOverride: String? = nil
    ) {
        let effectiveNotes = notesWithLiveMetadataOverlays()
        let next = SidebarStore.buildSnapshot(
            folders: folders,
            notes: effectiveNotes,
            recentlyDeletedNotes: recentlyDeletedNotes,
            smartFolders: smartFolders,
            allAttachments: allAttachments,
            allLinks: allLinks,
            tagCounts: tagCounts,
            taskCategories: taskCategories,
            indexedTasks: indexedTasks,
            unlockedNoteIds: Set(unlockedNoteCache.keys),
            selectedDestination: selectedDestinationOverride ?? sidebarStore.selectedDestination,
            selectedTags: selectedTagsOverride ?? sidebarStore.selectedTags,
            isSearchActive: isSearchActiveOverride ?? sidebarStore.isSearchActive,
            searchResults: searchResultsOverride ?? sidebarStore.searchResults,
            defaultSort: defaultSortOverride ?? settings.defaultSort,
            sortDirection: sortDirectionOverride ?? settings.sortDirection,
            accentHex: accentHexOverride ?? settings.accentColorHex,
            defaultFolderId: defaultFolderId
        )
        if sidebarStore.snapshot != next {
            sidebarStore.snapshot = next
        }
        let resolvedSort = activeSortOption
        if sidebarStore.activeSortOption != resolvedSort {
            sidebarStore.activeSortOption = resolvedSort
        }
        if sidebarStore.groupByDate != settings.groupByDate {
            sidebarStore.groupByDate = settings.groupByDate
        }
    }

    private func syncEditorStatsFromActiveNote() {
        syncEditorStats(forTargetNoteId: sidebarStore.selectedNoteId, preserveLinkCounts: true)
    }

    private func syncEditorStats(forTargetNoteId targetId: UUID?, preserveLinkCounts: Bool) {
        guard let targetId, let current = note(for: targetId) else {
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
        let backlinksCount = preserveLinkCounts ? activeBacklinks.count : 0
        let outgoingCount = preserveLinkCounts ? activeOutgoingLinks.count : 0

        if let draftMeta = liveDraftMetadata[targetId] {
            let visibleTags = (!current.isLocked || unlockedNoteCache[targetId] != nil) ? draftMeta.tags : []
            editorStatsStore.update(
                wordCount: draftMeta.wordCount,
                characterCount: draftMeta.characterCount,
                tags: visibleTags,
                backlinksCount: backlinksCount,
                outgoingLinksCount: outgoingCount,
                updatedAt: draftMeta.updatedAt,
                createdAt: current.createdAt
            )
        } else {
            editorStatsStore.update(
                wordCount: current.wordCount,
                characterCount: current.characterCount,
                tags: current.tags,
                backlinksCount: backlinksCount,
                outgoingLinksCount: outgoingCount,
                updatedAt: current.updatedAt,
                createdAt: current.createdAt
            )
        }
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

    public var notesById: [UUID: Note] {
        cachedNotesById
    }

    public var isSearchActive: Bool {
        sidebarStore.isSearchActive
    }

    public var searchResultsByNoteId: [UUID: SearchResult] {
        sidebarStore.searchResultsByNoteId
    }

    public var availableNoteSummaries: [NoteSummary] {
        let folderLookup = foldersById
        return notes
            .filter { !$0.isDeleted }
            .map { note in
                let title = liveDraftMetadata[note.id]?.title ?? note.title
                return NoteSummary(
                    id: note.id,
                    title: title.isEmpty ? "New Note" : title,
                    folderName: folderLookup[note.folderId]?.name ?? "Notes"
                )
            }
    }

    public var availableNoteTuples: [(id: UUID, title: String)] {
        notes
            .filter { !$0.isDeleted }
            .map { note in
                let title = liveDraftMetadata[note.id]?.title ?? note.title
                return (id: note.id, title: title.isEmpty ? "New Note" : title)
            }
    }

    public var availableTagNames: [String] {
        tagCounts.map(\.tag)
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

    public var displayedNotes: [Note] {
        sidebarStore.snapshot.displayedFullNotes
    }

    /// Returns active notes directly inside `folderId`, sorted by folder/default sort preference (pinned first).
    public func notes(inFolderDirect folderId: UUID) -> [Note] {
        guard let rows = sidebarStore.snapshot.directNotesByFolder[folderId] else { return [] }
        return rows.compactMap { cachedNotesById[$0.id] }
    }

    /// All active pinned notes sorted by default sort preference.
    public var pinnedActiveNotes: [Note] {
        sidebarStore.snapshot.pinnedNotes.compactMap { cachedNotesById[$0.id] }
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

    private func baseNote(for id: UUID) -> Note? {
        if let unlocked = unlockedNoteCache[id] {
            return unlocked
        }
        return cachedNotesById[id]
    }

    public func note(for id: UUID) -> Note? {
        guard var base = baseNote(for: id) else { return nil }
        if let draftDoc = liveDraftDocuments[id] {
            if !base.isLocked || unlockedNoteCache[id] != nil {
                base.document = draftDoc
            }
        }
        if let draftMeta = liveDraftMetadata[id] {
            base.title = draftMeta.title
            base.hasChecklist = draftMeta.hasChecklist
            base.hasAttachments = draftMeta.hasAttachments
            base.hasTables = draftMeta.hasTables
            base.hasSketches = draftMeta.hasSketches
            base.hasLinks = draftMeta.hasLinks
            base.hasMath = draftMeta.hasMath
            base.wordCount = draftMeta.wordCount
            base.characterCount = draftMeta.characterCount
            base.updatedAt = draftMeta.updatedAt
            if !base.isLocked || unlockedNoteCache[id] != nil {
                base.snippet = draftMeta.snippet
                base.plainText = draftMeta.plainText
                base.tags = draftMeta.tags
            }
        }
        return base
    }

    public func isNoteUnlocked(_ noteId: UUID) -> Bool {
        guard let target = baseNote(for: noteId) else { return false }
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

    public var unlockedActiveNotes: [Note] {
        notes.filter { !$0.isLocked && !$0.isDeleted }
    }

    /// All non-deleted notes whose content is currently readable in this session
    /// (unencrypted notes + session-unlocked encrypted notes, merged with any live unsaved editor drafts).
    public var readableActiveNotes: [Note] {
        notes.compactMap { raw in
            guard !raw.isDeleted, isNoteUnlocked(raw.id) else { return nil }
            return note(for: raw.id)
        }
    }

    /// Dictionary of all notes merged with decrypted session cache and live unsaved editor drafts.
    public var liveNotesById: [UUID: Note] {
        var map = cachedNotesById
        for id in liveDraftDocuments.keys {
            if let resolved = note(for: id) {
                map[id] = resolved
            }
        }
        return map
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
        return SmartFolderEvaluator.evaluate(smartFolder, notes: notes, attachments: allAttachments).count
    }

    public var passwordHint: String? {
        cryptoService.passwordHint()
    }

    // MARK: - Reload & Synchronization

    public func reloadAll() {
        flushPendingSaves(flushDrawioCanvas: false)
        guard let repository else { return }
        do {
            let fetchedFolders = try repository.fetchAllFolders()
            let fetchedDefaultFolderId = try repository.defaultNotesFolder().id
            let fetchedNotes = try repository.fetchAllNotes(includeDeleted: false)
            let fetchedDeleted = try repository.fetchRecentlyDeletedNotes()
            let fetchedSmartFolders = try repository.fetchAllSmartFolders()
            let fetchedAttachments = try repository.fetchAllAttachments()
            let fetchedLinks = try repository.fetchAllLinks()
            let fetchedTags = try repository.fetchAllTags()
            let fetchedTaskCategories = (try? repository.fetchTaskCategories()) ?? []
            let fetchedIndexedTasks = (try? repository.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true)) ?? []
            let fetchedTemplates = try repository.fetchAllTemplates()
            let fetchedHasPassword = cryptoService.hasMasterPassword()

            // Remove stale entries from unlockedNoteCache if notes were deleted/unlocked.
            let validLockedIds = Set((fetchedNotes + fetchedDeleted).filter(\.isLocked).map(\.id))
            let filteredUnlocked = unlockedNoteCache.filter { validLockedIds.contains($0.key) }

            if folders != fetchedFolders { folders = fetchedFolders }
            if defaultFolderId != fetchedDefaultFolderId { defaultFolderId = fetchedDefaultFolderId }
            if notes != fetchedNotes { notes = fetchedNotes }
            if recentlyDeletedNotes != fetchedDeleted { recentlyDeletedNotes = fetchedDeleted }
            if smartFolders != fetchedSmartFolders { smartFolders = fetchedSmartFolders }
            if allAttachments != fetchedAttachments { allAttachments = fetchedAttachments }
            if allLinks != fetchedLinks { allLinks = fetchedLinks }
            if !Self.areTagCountsEqual(tagCounts, fetchedTags) { tagCounts = fetchedTags }
            if taskCategories != fetchedTaskCategories { taskCategories = fetchedTaskCategories }
            if indexedTasks != fetchedIndexedTasks { indexedTasks = fetchedIndexedTasks }
            if templates != fetchedTemplates { templates = fetchedTemplates }
            if hasMasterPassword != fetchedHasPassword { hasMasterPassword = fetchedHasPassword }
            if unlockedNoteCache != filteredUnlocked { unlockedNoteCache = filteredUnlocked }

            rebuildNotesByIdCache()
            navigationHistory.prune(keeping: Set(cachedNotesById.keys))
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
            showToast("Refresh failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func refreshActiveNoteContext() {
        refreshActiveNoteContext(forTargetNoteId: sidebarStore.selectedNoteId)
    }

    public func refreshActiveNoteContext(forTargetNoteId targetNoteId: UUID?) {
        activeContextTask?.cancel()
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
        activeContextTask = Task { [weak self] in
            let fetched: ([NoteLink], [NoteLink], [NoteVersion], [DrawioNoteBacklink], [ResolvedCrossLinkSummary]) = await Task.detached(priority: .userInitiated) {
                let backlinks = (try? repo.fetchBacklinks(for: noteId)) ?? []
                let outgoing = (try? repo.fetchOutgoingLinks(for: noteId)) ?? []
                let versions = (try? repo.fetchVersions(for: noteId)) ?? []
                let drawioLinks = (try? drawioRepo?.fetchDiagramBacklinks(forNote: noteId)) ?? []
                let crossLinks = (try? crossRepo.resolvedBacklinks(for: .note, id: noteId, unlockedNoteIds: unlockedIds)) ?? []
                return (backlinks, outgoing, versions, drawioLinks, crossLinks)
            }.value

            guard !Task.isCancelled, let self, self.sidebarStore.selectedNoteId == noteId else { return }
            if self.activeBacklinks != fetched.0 { self.activeBacklinks = fetched.0 }
            if self.activeOutgoingLinks != fetched.1 { self.activeOutgoingLinks = fetched.1 }
            if self.activeVersions != fetched.2 { self.activeVersions = fetched.2 }
            if self.activeDrawioBacklinks != fetched.3 { self.activeDrawioBacklinks = fetched.3 }
            if self.activeCrossLinks != fetched.4 { self.activeCrossLinks = fetched.4 }
            self.editorStatsStore.backlinksCount = fetched.0.count
            self.editorStatsStore.outgoingLinksCount = fetched.1.count
        }
    }

    private func runSearchIfNeeded(
        query explicitQuery: String? = nil,
        filters explicitFilters: Set<SearchFilter>? = nil,
        inFolderOnly explicitInFolderOnly: Bool? = nil,
        destination explicitDestination: SidebarDestination? = nil
    ) {
        searchTask?.cancel()
        let query = explicitQuery ?? sidebarStore.searchQuery
        let filters = explicitFilters ?? sidebarStore.activeSearchFilters
        let inFolderOnly = explicitInFolderOnly ?? sidebarStore.searchInCurrentFolderOnly
        let destination = explicitDestination ?? sidebarStore.selectedDestination

        let wasActive = sidebarStore.isSearchActive
        let active = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !filters.isEmpty
        if wasActive != active {
            sidebarStore.isSearchActive = active
        }
        guard active, let searchEngine else {
            if wasActive || !sidebarStore.searchResults.isEmpty {
                if !sidebarStore.searchResults.isEmpty {
                    sidebarStore.searchResults = []
                }
                rebuildSidebarSnapshot(isSearchActiveOverride: false, searchResultsOverride: [])
            }
            return
        }

        let folderScope: UUID?
        if inFolderOnly, case .folder(let id) = destination {
            folderScope = id
        } else {
            folderScope = nil
        }

        let engine = searchEngine
        searchTask = Task { [weak self] in
            let results: [SearchResult] = await Task.detached(priority: .userInitiated) {
                (try? engine.search(query: query, filters: filters, folderId: folderScope)) ?? []
            }.value

            guard !Task.isCancelled, let self else { return }
            if self.sidebarStore.searchResults != results {
                self.sidebarStore.searchResults = results
            }
            self.rebuildSidebarSnapshot(isSearchActiveOverride: true, searchResultsOverride: results)
            if self.sidebarStore.viewMode == .gallery || self.sidebarStore.isSplitNotesListVisible {
                self.objectWillChange.send()
            }
        }
    }

    // MARK: - Document Editing, Keystroke-Isolated Drafts & Debounced 300ms Autosave

    public func documentBinding(for noteId: UUID) -> Binding<NoteDocument> {
        Binding(
            get: { [weak self] in
                guard let self else { return .empty() }
                if let draft = self.liveDraftDocuments[noteId] {
                    return draft
                }
                return self.baseNote(for: noteId)?.document ?? .empty(defaultParagraphStyle: self.settings.newNoteStartsWith)
            },
            set: { [weak self] newDocument in
                self?.updateNoteDocument(noteId: noteId, document: newDocument)
            }
        )
    }

    public var quickNoteBinding: Binding<Note?> {
        Binding(
            get: { [weak self] in
                guard let self, let id = self.quickNoteId else { return nil }
                return self.note(for: id)
            },
            set: { [weak self] updatedNote in
                guard let self, let updatedNote else { return }
                self.updateNoteDocument(noteId: updatedNote.id, document: updatedNote.document)
            }
        )
    }

    public func detachedNoteBinding(for noteId: UUID) -> Binding<Note?> {
        Binding(
            get: { [weak self] in
                self?.note(for: noteId)
            },
            set: { [weak self] updatedNote in
                guard let self, let updatedNote else { return }
                self.updateNoteDocument(noteId: updatedNote.id, document: updatedNote.document)
            }
        )
    }

    public func updateNoteDocument(noteId: UUID, document: NoteDocument) {
        if let existingDraft = liveDraftDocuments[noteId] {
            if existingDraft == document { return }
        } else if baseNote(for: noteId)?.document == document {
            return
        }
        recordUserActivity()
        if workspaceStore.isActiveUndoOwner {
            workspaceStore.clearActiveUndoOwner()
        }

        // Buffer keystrokes in non-@Published storage: ZERO AppState/SidebarStore blasts per keystroke.
        liveDraftDocuments[noteId] = document
        pendingSaveDocuments[noteId] = document

        statsDebounceTasks[noteId]?.cancel()
        statsDebounceTasks[noteId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000) // 80ms stats & sidebar-diff debounce
            guard !Task.isCancelled, let self else { return }
            self.processDebouncedDraftMetrics(for: noteId)
        }

        pendingSaveTasks[noteId]?.cancel()
        pendingSaveTasks[noteId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000) // 300ms SQLite autosave debounce
            guard !Task.isCancelled, let self else { return }
            self.commitDocumentSave(noteId: noteId)
        }
    }

    private func processDebouncedDraftMetrics(for noteId: UUID) {
        statsDebounceTasks.removeValue(forKey: noteId)
        guard let document = liveDraftDocuments[noteId], let base = baseNote(for: noteId) else { return }

        let noteAttachments = allAttachments.filter { $0.noteId == noteId }
        let metrics = LinkAndTagParser.analyze(document: document, attachments: noteAttachments)
        let now = Date()

        let previousSig = liveDraftMetadata[noteId]?.sidebarSignature(isLocked: base.isLocked) ?? LiveDraftMetadata.sidebarSignature(for: base)
        let nextMeta = LiveDraftMetadata(
            title: metrics.title,
            snippet: metrics.snippet,
            plainText: metrics.plainText,
            tags: metrics.tags,
            hasChecklist: metrics.hasChecklist,
            hasAttachments: metrics.hasAttachments,
            hasTables: metrics.hasTables,
            hasSketches: metrics.hasSketches,
            hasLinks: metrics.hasLinks,
            hasMath: metrics.hasMath,
            wordCount: metrics.wordCount,
            characterCount: metrics.characterCount,
            thumbnailAttachmentId: base.thumbnailAttachmentId ?? metrics.thumbnailAttachmentId,
            updatedAt: now
        )
        liveDraftMetadata[noteId] = nextMeta

        // Update keystroke-isolated EditorStatsStore (only re-renders the bottom status bar).
        if sidebarStore.selectedNoteId == noteId {
            editorStatsStore.update(
                wordCount: metrics.wordCount,
                characterCount: metrics.characterCount,
                tags: metrics.tags,
                backlinksCount: activeBacklinks.count,
                outgoingLinksCount: activeOutgoingLinks.count,
                updatedAt: now,
                createdAt: base.createdAt
            )
        }

        // Only refresh SidebarStore snapshot if title, tags (unlocked), or micro-badge flags actually changed.
        if previousSig != nextMeta.sidebarSignature(isLocked: base.isLocked) {
            rebuildSidebarSnapshot()
            if drawioStore.isBootstrapped {
                drawioStore.notifyNativeNoteTitleOrMetricsChanged(noteId: noteId, newTitle: metrics.title)
            }
        }
    }

    private func commitDocumentSave(noteId: UUID) {
        pendingSaveTasks[noteId]?.cancel()
        pendingSaveTasks.removeValue(forKey: noteId)
        statsDebounceTasks[noteId]?.cancel()
        statsDebounceTasks.removeValue(forKey: noteId)
        guard let document = pendingSaveDocuments[noteId] else { return }
        guard var target = note(for: noteId) else {
            pendingSaveDocuments.removeValue(forKey: noteId)
            liveDraftDocuments.removeValue(forKey: noteId)
            liveDraftMetadata.removeValue(forKey: noteId)
            return
        }
        if target.isLocked, sessionMasterPassword == nil {
            // Preserve pending document until session master password is available.
            return
        }
        guard let repository else { return }
        pendingSaveDocuments.removeValue(forKey: noteId)
        target.document = document

        do {
            if target.isLocked {
                guard let password = sessionMasterPassword else {
                    pendingSaveDocuments[noteId] = document
                    return
                }
                let savedLocked = try repository.saveLockedNote(target, password: password)
                if let idx = notes.firstIndex(where: { $0.id == noteId }), notes[idx] != savedLocked {
                    notes[idx] = savedLocked
                }
                let noteAttachments = allAttachments.filter { $0.noteId == noteId }
                let metrics = LinkAndTagParser.analyze(document: document, attachments: noteAttachments)
                var updatedUnlocked = target
                updatedUnlocked.document = document
                updatedUnlocked.title = savedLocked.title
                updatedUnlocked.snippet = metrics.snippet
                updatedUnlocked.plainText = metrics.plainText
                updatedUnlocked.tags = metrics.tags
                updatedUnlocked.hasChecklist = metrics.hasChecklist
                updatedUnlocked.hasAttachments = metrics.hasAttachments
                updatedUnlocked.hasTables = metrics.hasTables
                updatedUnlocked.hasSketches = metrics.hasSketches
                updatedUnlocked.hasLinks = metrics.hasLinks
                updatedUnlocked.hasMath = metrics.hasMath
                updatedUnlocked.wordCount = metrics.wordCount
                updatedUnlocked.characterCount = metrics.characterCount
                if updatedUnlocked.thumbnailAttachmentId == nil {
                    updatedUnlocked.thumbnailAttachmentId = metrics.thumbnailAttachmentId
                }
                updatedUnlocked.updatedAt = savedLocked.updatedAt
                unlockedNoteCache[noteId] = updatedUnlocked
                if pendingSaveDocuments[noteId] == nil {
                    liveDraftDocuments.removeValue(forKey: noteId)
                    liveDraftMetadata.removeValue(forKey: noteId)
                }
                rebuildNotesByIdCache()
                rebuildSidebarSnapshot()
                if noteId == sidebarStore.selectedNoteId {
                    syncEditorStatsFromActiveNote()
                }
                if drawioStore.isBootstrapped {
                    drawioStore.notifyNativeNoteTitleOrMetricsChanged(noteId: noteId, newTitle: savedLocked.title)
                }
            } else {
                let saved = try repository.saveNote(target)
                if let idx = notes.firstIndex(where: { $0.id == noteId }), notes[idx] != saved {
                    notes[idx] = saved
                } else if let idx = recentlyDeletedNotes.firstIndex(where: { $0.id == noteId }), recentlyDeletedNotes[idx] != saved {
                    recentlyDeletedNotes[idx] = saved
                }
                if pendingSaveDocuments[noteId] == nil {
                    liveDraftDocuments.removeValue(forKey: noteId)
                    liveDraftMetadata.removeValue(forKey: noteId)
                }
                rebuildNotesByIdCache()

                maybeCreateAutoVersionSnapshot(for: saved)
                if let fetchedLinks = try? repository.fetchAllLinks(), fetchedLinks != allLinks {
                    allLinks = fetchedLinks
                }
                if let fetchedTags = try? repository.fetchAllTags(),
                   !Self.areTagCountsEqual(tagCounts, fetchedTags) {
                    tagCounts = fetchedTags
                }
                if let fetchedTasks = try? repository.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true),
                   fetchedTasks != indexedTasks {
                    indexedTasks = fetchedTasks
                }
                rebuildSidebarSnapshot()
                if noteId == sidebarStore.selectedNoteId {
                    syncEditorStatsFromActiveNote()
                    refreshActiveNoteContext()
                }
                if isSearchActive {
                    runSearchIfNeeded()
                }
                if drawioStore.isBootstrapped {
                    drawioStore.notifyNativeNoteTitleOrMetricsChanged(noteId: noteId, newTitle: saved.title)
                }
            }
        } catch {
            showToast("Autosave failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func flushPendingSaves(flushDrawioCanvas: Bool = true) {
        let pendingIds = Array(pendingSaveDocuments.keys)
        for id in pendingIds {
            commitDocumentSave(noteId: id)
        }
        blockWorkspaceStore.flushPendingPageSaves()
        mindMapStore.commitInlineEditing()
        if flushDrawioCanvas && drawioStore.isBootstrapped {
            drawioStore.canvasController.flushSnapshotNow()
        }
        try? repository?.saveSettings(settings)
    }

    private func maybeCreateAutoVersionSnapshot(for note: Note) {
        guard !note.isLocked, !note.isDeleted, note.characterCount > 0, let repository else { return }
        let now = Date()
        let lastDate = lastAutoSnapshotDate[note.id]
        let lastChars = lastAutoSnapshotCharCount[note.id] ?? 0
        let timeElapsed = lastDate.map { now.timeIntervalSince($0) >= 600 } ?? true
        let charDelta = abs(note.characterCount - lastChars) >= 250

        if (lastDate == nil && note.characterCount >= 40) || timeElapsed || charDelta {
            if (try? repository.createVersionSnapshot(for: note.id, reason: "Auto Snapshot")) != nil {
                lastAutoSnapshotDate[note.id] = now
                lastAutoSnapshotCharCount[note.id] = note.characterCount
            }
        }
    }

    // MARK: - Note CRUD & Organization

    @discardableResult
    public func createNewNote(
        inFolder explicitFolderId: UUID? = nil,
        isQuickNote: Bool = false,
        initialTitle: String? = nil
    ) -> Note? {
        flushPendingSaves()
        let targetFolderId: UUID?
        if let explicitFolderId {
            targetFolderId = explicitFolderId
        } else if case .folder(let folderId) = selectedDestination {
            targetFolderId = folderId
        } else {
            targetFolderId = defaultFolderId
        }

        var initialDoc = NoteDocument.empty(defaultParagraphStyle: settings.newNoteStartsWith)
        if let trimmedTitle = initialTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedTitle.isEmpty,
           case .richText(let segId, var paragraphs)? = initialDoc.segments.first {
            if paragraphs.isEmpty {
                paragraphs = [
                    RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmedTitle)]),
                    RichParagraph(style: .body, runs: [TextRun(text: "")])
                ]
            } else {
                paragraphs[0].runs = [TextRun(text: trimmedTitle)]
                if paragraphs.count == 1 {
                    paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")]))
                }
            }
            initialDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }
        if !selectedTags.isEmpty, case .richText(let segId, var paragraphs)? = initialDoc.segments.first {
            let tagLine = selectedTags.sorted().map { "#\($0)" }.joined(separator: " ")
            paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: tagLine)]))
            initialDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }

        let effectiveIsQuickNote = isQuickNote || (explicitFolderId == nil && selectedDestination == .quickNotes)

        do {
            let created = try requireRepository().createNote(
                inFolder: targetFolderId,
                document: initialDoc,
                isPinned: false,
                isQuickNote: effectiveIsQuickNote
            )
            reloadAll()
            if selectedDestination == .recentlyDeleted || selectedDestination == .locked {
                selectedDestination = effectiveIsQuickNote ? .quickNotes : .allNotes
            }
            if !isQuickNote && activeSidebarTab == .trash {
                activeSidebarTab = .explorer
            }
            if effectiveIsQuickNote {
                quickNoteId = created.id
            }
            if !isQuickNote || selectedDestination == .quickNotes {
                sidebarStore.centerMode = .noteEditor
                selectedNoteId = created.id
                selectedNoteIds = [created.id]
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                DispatchQueue.main.async { [weak self] in
                    self?.editorCommandController.send(.focusEditor)
                }
            }
            return created
        } catch {
            showToast("Could not create note: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    public func ensureQuickNoteReady() {
        if let existingId = quickNoteId,
           let existing = note(for: existingId),
           !existing.isDeleted,
           !existing.isLocked {
            return
        }
        if let firstQuick = notes.first(where: { $0.isQuickNote && !$0.isDeleted && !$0.isLocked }) {
            quickNoteId = firstQuick.id
            return
        }
        createNewQuickNote()
    }

    public func createNewQuickNote() {
        _ = createNewNote(inFolder: defaultFolderId, isQuickNote: true)
        DispatchQueue.main.async { [weak self] in
            self?.quickNoteCommandController.send(.focusEditor)
        }
    }

    public func createNoteFromTemplate(_ template: NoteTemplate) {
        flushPendingSaves()
        let targetFolderId: UUID? = {
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()
        do {
            let created = try requireRepository().createNote(fromTemplate: template, inFolder: targetFolderId)
            isTemplatePickerPresented = false
            reloadAll()
            if selectedDestination == .recentlyDeleted || selectedDestination == .locked {
                selectedDestination = .allNotes
            }
            sidebarStore.centerMode = .noteEditor
            selectedNoteId = created.id
            selectedNoteIds = [created.id]
            viewMode = .list
            showToast("Created note from \"\(template.name)\"")
        } catch {
            showToast("Template error: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func createCustomTemplate(arg1: String, arg2: String, arg3: String) {
        let trimmedName = arg1.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? "Custom Template" : trimmedName

        // Gracefully tolerate either (name, icon, description) or (name, description, icon).
        let arg2IsSymbol = !arg2.isEmpty && NSImage(systemSymbolName: arg2, accessibilityDescription: nil) != nil
        let arg3IsSymbol = !arg3.isEmpty && NSImage(systemSymbolName: arg3, accessibilityDescription: nil) != nil
        let icon: String
        let description: String
        if arg3IsSymbol && !arg2IsSymbol {
            icon = arg3
            description = arg2
        } else {
            icon = arg2.isEmpty ? "doc.text" : arg2
            description = arg3
        }

        let sourceDoc: NoteDocument
        if let active = activeNote, isNoteUnlocked(active.id) {
            sourceDoc = active.document
        } else {
            sourceDoc = NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .body, runs: [TextRun(text: name)]),
                    RichParagraph(style: .body, runs: [TextRun(text: "")])
                ])
            ])
        }

        let template = NoteTemplate(
            name: name,
            icon: icon,
            description: description,
            document: sourceDoc,
            isBuiltIn: false
        )
        do {
            try requireRepository().saveTemplate(template)
            reloadAll()
            showToast("Saved template \"\(name)\"")
        } catch {
            showToast("Could not save template: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func togglePin(noteId: UUID) {
        do {
            let updated = try requireRepository().togglePin(id: noteId)
            reloadAll()
            showToast(updated.isPinned ? "Note pinned" : "Note unpinned", icon: updated.isPinned ? "pin.fill" : "pin.slash")
        } catch {
            showToast("Pin failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func duplicateNote(noteId: UUID) {
        flushPendingSaves()
        do {
            let copy = try requireRepository().duplicateNote(id: noteId)
            reloadAll()
            selectedNoteId = copy.id
            selectedNoteIds = [copy.id]
            showToast("Duplicated note", icon: "doc.on.doc")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func moveNote(noteId: UUID, toFolder folderId: UUID) {
        if let idx = notes.firstIndex(where: { $0.id == noteId }), notes[idx].folderId == folderId {
            return
        }
        do {
            let assignedSortOrder = try requireRepository().moveNote(id: noteId, toFolder: folderId)
            let now = Date()
            if let idx = notes.firstIndex(where: { $0.id == noteId }) {
                notes[idx].folderId = folderId
                notes[idx].sortOrder = assignedSortOrder
                notes[idx].updatedAt = now
                if var unlocked = unlockedNoteCache[noteId] {
                    unlocked.folderId = folderId
                    unlocked.sortOrder = assignedSortOrder
                    unlocked.updatedAt = now
                    unlockedNoteCache[noteId] = unlocked
                    cachedNotesById[noteId] = unlocked
                } else {
                    cachedNotesById[noteId] = notes[idx]
                }
                rebuildSidebarSnapshot()
            } else {
                reloadAll()
            }
            let isRoot = (folderId == defaultFolderId)
            let folderName = isRoot ? "Top Level" : (foldersById[folderId]?.name ?? "Folder")
            showToast("Moved note to \(folderName)", icon: isRoot ? "arrow.up.to.line" : "folder")
        } catch {
            showToast("Move failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    /// Reorders notes within `folderId` (and optionally moves `movingNoteIds` into `folderId` at exact positions)
    /// atomically in SQLite, persisting `.manual` sort preference on `folderId`.
    public func reorderNotes(
        inFolder folderId: UUID,
        orderedNoteIds: [UUID],
        movingNoteIds: Set<UUID> = []
    ) {
        guard !orderedNoteIds.isEmpty else { return }
        do {
            let assignedOrders = try requireRepository().reorderNotes(
                inFolder: folderId,
                orderedNoteIds: orderedNoteIds,
                movingNoteIds: movingNoteIds,
                setManualSortPreference: true
            )
            let now = Date()
            var movedCount = 0
            var missingInMemory = false

            for (noteId, newOrder) in assignedOrders {
                if let idx = notes.firstIndex(where: { $0.id == noteId }) {
                    let didMove = notes[idx].folderId != folderId
                    if didMove {
                        notes[idx].folderId = folderId
                        notes[idx].updatedAt = now
                        movedCount += 1
                    }
                    notes[idx].sortOrder = newOrder
                    if var unlocked = unlockedNoteCache[noteId] {
                        if didMove {
                            unlocked.folderId = folderId
                            unlocked.updatedAt = now
                        }
                        unlocked.sortOrder = newOrder
                        unlockedNoteCache[noteId] = unlocked
                        cachedNotesById[noteId] = unlocked
                    } else {
                        cachedNotesById[noteId] = notes[idx]
                    }
                } else {
                    missingInMemory = true
                }
            }

            if let fIdx = folders.firstIndex(where: { $0.id == folderId }) {
                folders[fIdx].sortPreference = .manual
                folders[fIdx].updatedAt = now
            }

            if missingInMemory {
                reloadAll()
            } else {
                rebuildSidebarSnapshot()
            }

            if movedCount > 0 {
                let isRoot = (folderId == defaultFolderId)
                let folderName = isRoot ? "Top Level" : (foldersById[folderId]?.name ?? "Folder")
                showToast(
                    movedCount == 1 ? "Moved note to \(folderName)" : "Moved \(movedCount) notes to \(folderName)",
                    icon: isRoot ? "arrow.up.to.line" : "folder"
                )
            }
        } catch {
            showToast("Reorder failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func moveSelectedNotes(toFolder folderId: UUID) {
        let targets = effectiveActionNoteIds()
        guard !targets.isEmpty else { return }
        do {
            let repo = try requireRepository()
            let now = Date()
            var movedCount = 0
            var hadMissingInMemory = false
            for id in targets {
                if let idx = notes.firstIndex(where: { $0.id == id }) {
                    guard notes[idx].folderId != folderId else { continue }
                    let assignedSortOrder = try repo.moveNote(id: id, toFolder: folderId)
                    notes[idx].folderId = folderId
                    notes[idx].sortOrder = assignedSortOrder
                    notes[idx].updatedAt = now
                    if var unlocked = unlockedNoteCache[id] {
                        unlocked.folderId = folderId
                        unlocked.sortOrder = assignedSortOrder
                        unlocked.updatedAt = now
                        unlockedNoteCache[id] = unlocked
                        cachedNotesById[id] = unlocked
                    } else {
                        cachedNotesById[id] = notes[idx]
                    }
                    movedCount += 1
                } else {
                    _ = try repo.moveNote(id: id, toFolder: folderId)
                    hadMissingInMemory = true
                    movedCount += 1
                }
            }
            guard movedCount > 0 else { return }
            if hadMissingInMemory {
                reloadAll()
            } else {
                rebuildSidebarSnapshot()
            }
            let isRoot = (folderId == defaultFolderId)
            let folderName = isRoot ? "Top Level" : (foldersById[folderId]?.name ?? "Folder")
            showToast("Moved \(movedCount) note\(movedCount == 1 ? "" : "s") to \(folderName)", icon: isRoot ? "arrow.up.to.line" : "folder")
        } catch {
            showToast("Move failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteNote(noteId: UUID) {
        flushPendingSaves()
        let isAlreadyDeleted = recentlyDeletedNotes.contains(where: { $0.id == noteId })
        do {
            let repo = try requireRepository()
            if isAlreadyDeleted {
                try repo.permanentlyDeleteNote(id: noteId)
                unlockedNoteCache.removeValue(forKey: noteId)
                drawioStore.handleNotesPermanentlyDeleted([noteId])
                showToast("Permanently deleted note", icon: "trash.fill")
            } else {
                try repo.softDeleteNote(id: noteId)
                unlockedNoteCache.removeValue(forKey: noteId)
                showToast("Moved to Recently Deleted", icon: "trash")
            }
            if selectedNoteId == noteId {
                selectedNoteId = nil
            }
            selectedNoteIds.remove(noteId)
            reloadAll()
            if selectedNoteId == nil {
                selectedNoteId = displayedNotes.first?.id
                if let first = selectedNoteId { selectedNoteIds = [first] }
            }
        } catch {
            showToast("Delete failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteSelectedNotes() {
        let targets = effectiveActionNoteIds()
        guard !targets.isEmpty else { return }
        flushPendingSaves()
        let deletedIds = Set(recentlyDeletedNotes.map(\.id))
        var permanentlyDeletedCount = 0
        var permanentlyDeletedIds: [UUID] = []
        var softDeletedCount = 0
        do {
            let repo = try requireRepository()
            for id in targets {
                if deletedIds.contains(id) {
                    try repo.permanentlyDeleteNote(id: id)
                    permanentlyDeletedCount += 1
                    permanentlyDeletedIds.append(id)
                } else {
                    try repo.softDeleteNote(id: id)
                    softDeletedCount += 1
                }
                unlockedNoteCache.removeValue(forKey: id)
            }
            if !permanentlyDeletedIds.isEmpty {
                drawioStore.handleNotesPermanentlyDeleted(permanentlyDeletedIds)
            }
            selectedNoteIds.removeAll()
            selectedNoteId = nil
            reloadAll()
            selectedNoteId = displayedNotes.first?.id
            if let first = selectedNoteId { selectedNoteIds = [first] }
            if permanentlyDeletedCount > 0 && softDeletedCount == 0 {
                showToast(
                    "Permanently deleted \(permanentlyDeletedCount) note\(permanentlyDeletedCount == 1 ? "" : "s")",
                    icon: "trash.fill"
                )
            } else if softDeletedCount > 0 && permanentlyDeletedCount == 0 {
                showToast(
                    "Moved \(softDeletedCount) note\(softDeletedCount == 1 ? "" : "s") to Recently Deleted",
                    icon: "trash"
                )
            } else {
                showToast(
                    "Deleted \(targets.count) notes (\(permanentlyDeletedCount) permanently)",
                    icon: "trash"
                )
            }
        } catch {
            showToast("Delete failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func restoreNote(noteId: UUID) {
        do {
            try requireRepository().restoreNote(id: noteId)
            reloadAll()
            showToast("Note restored", icon: "arrow.uturn.backward.circle.fill")
        } catch {
            showToast("Restore failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func restoreSelectedNotes() {
        let targets = effectiveActionNoteIds()
        guard !targets.isEmpty else { return }
        do {
            let repo = try requireRepository()
            for id in targets {
                try repo.restoreNote(id: id)
            }
            selectedNoteIds.removeAll()
            selectedNoteId = nil
            reloadAll()
            selectedNoteId = displayedNotes.first?.id
            showToast("Restored \(targets.count) note\(targets.count == 1 ? "" : "s")", icon: "arrow.uturn.backward.circle.fill")
        } catch {
            showToast("Restore failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func emptyRecentlyDeleted() {
        do {
            let repo = try requireRepository()
            let purgedIds = recentlyDeletedNotes.map(\.id)
            let count = purgedIds.count
            for note in recentlyDeletedNotes {
                try repo.permanentlyDeleteNote(id: note.id)
                unlockedNoteCache.removeValue(forKey: note.id)
            }
            if !purgedIds.isEmpty {
                drawioStore.handleNotesPermanentlyDeleted(purgedIds)
            }
            if selectedDestination == .recentlyDeleted {
                selectedNoteId = nil
                selectedNoteIds.removeAll()
            }
            reloadAll()
            showToast("Permanently deleted \(count) note\(count == 1 ? "" : "s")", icon: "trash.fill")
        } catch {
            showToast("Failed to empty Recently Deleted: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func batchTogglePinSelected() {
        let targets = effectiveActionNoteIds()
        guard !targets.isEmpty else { return }
        let selectedObjects = targets.compactMap { note(for: $0) }
        let shouldPin = selectedObjects.contains { !$0.isPinned }
        do {
            let repo = try requireRepository()
            for item in selectedObjects where item.isPinned != shouldPin {
                _ = try repo.togglePin(id: item.id)
            }
            reloadAll()
            showToast(shouldPin ? "Pinned \(targets.count) notes" : "Unpinned \(targets.count) notes", icon: "pin.fill")
        } catch {
            showToast("Pin failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func effectiveActionNoteIds() -> [UUID] {
        if !selectedNoteIds.isEmpty {
            return Array(selectedNoteIds)
        }
        if let selectedNoteId {
            return [selectedNoteId]
        }
        return []
    }

    // MARK: - Folders & Smart Folders

    @discardableResult
    public func createFolder(name: String = "New Folder", parentId: UUID? = nil, icon: String = "folder", colorHex: String? = nil) -> Folder? {
        do {
            let folder = try requireRepository().createFolder(name: name, parentId: parentId, icon: icon, colorHex: colorHex)
            reloadAll()
            selectedDestination = .folder(folder.id)
            showToast("Created folder \"\(folder.name)\"", icon: "folder.badge.plus")
            return folder
        } catch {
            showToast("Create folder failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    public func updateFolder(_ folder: Folder) {
        do {
            try requireRepository().updateFolder(folder)
            reloadAll()
        } catch {
            showToast("Update folder failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func renameFolder(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var folder = foldersById[id], folder.name != trimmed else { return }
        folder.name = trimmed
        updateFolder(folder)
    }

    public func setFolderSortPreference(folderId: UUID, sort: NoteSortOption?) {
        guard var folder = foldersById[folderId] else { return }
        folder.sortPreference = sort
        updateFolder(folder)
    }

    public func isFolder(_ candidateId: UUID, descendantOf ancestorId: UUID) -> Bool {
        if candidateId == ancestorId { return true }
        let lookup = foldersById
        var visited = Set<UUID>()
        var cursor: UUID? = candidateId
        while let currentId = cursor, visited.insert(currentId).inserted {
            if currentId == ancestorId { return true }
            cursor = lookup[currentId]?.parentId
        }
        return false
    }

    public func moveFolder(id: UUID, newParentId: UUID?) {
        if let targetId = newParentId {
            guard targetId != id, !isFolder(targetId, descendantOf: id) else { return }
        }
        if let idx = folders.firstIndex(where: { $0.id == id }), folders[idx].parentId == newParentId {
            return
        }
        do {
            try requireRepository().moveFolder(id: id, newParentId: newParentId)
            let now = Date()
            if let idx = folders.firstIndex(where: { $0.id == id }) {
                folders[idx].parentId = newParentId
                folders[idx].updatedAt = now
                rebuildSidebarSnapshot()
            } else {
                reloadAll()
            }
            showToast(newParentId == nil ? "Moved folder to Top Level" : "Moved folder", icon: newParentId == nil ? "arrow.up.to.line" : "folder")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteFolder(id: UUID) {
        do {
            try requireRepository().deleteFolder(id: id)
            if case .folder(let currentId) = selectedDestination, currentId == id {
                selectedDestination = .allNotes
            }
            reloadAll()
            showToast("Deleted folder (notes moved to Recently Deleted)", icon: "trash")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func openNewSmartFolderSheet() {
        editingSmartFolder = nil
        isSmartFolderEditorPresented = true
    }

    public func openEditSmartFolderSheet(_ folder: SmartFolder) {
        editingSmartFolder = folder
        isSmartFolderEditorPresented = true
    }

    public func saveSmartFolder(_ folder: SmartFolder) {
        do {
            try requireRepository().saveSmartFolder(folder)
            isSmartFolderEditorPresented = false
            editingSmartFolder = nil
            reloadAll()
            selectedDestination = .smartFolder(folder.id)
            showToast("Saved Smart Folder \"\(folder.name)\"", icon: "folder.badge.gearshape")
        } catch {
            showToast("Save Smart Folder failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteSmartFolder(id: UUID) {
        do {
            try requireRepository().deleteSmartFolder(id: id)
            if case .smartFolder(let currentId) = selectedDestination, currentId == id {
                selectedDestination = .allNotes
            }
            reloadAll()
            showToast("Deleted Smart Folder", icon: "trash")
        } catch {
            showToast("Delete Smart Folder failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func createSmartFolderFromTag(_ tag: String) {
        let folder = SmartFolder(
            name: "#\(tag)",
            icon: "number",
            matchMode: .all,
            rules: [.tag(tag)]
        )
        saveSmartFolder(folder)
    }

    // MARK: - Tags

    public func toggleTagFilter(_ tag: String) {
        if selectedTags.contains(tag) {
            selectedTags.remove(tag)
        } else {
            selectedTags.insert(tag)
        }
        if isSearchActive {
            clearSearch()
        }
        if case .smartFolder = selectedDestination {
            // Preserve active Smart Folder when refining with tag filters.
        } else if selectedDestination != .allNotes {
            selectedDestination = .allNotes
        }
        if viewMode == .attachments || viewMode == .graph {
            viewMode = .list
        }
    }

    public func selectSingleTag(_ tag: String) {
        let clean = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !clean.isEmpty else { return }
        if isSearchActive {
            clearSearch()
        }
        selectedTags = [clean]
        selectedDestination = .allNotes
        if isFocusMode {
            isFocusMode = false
        }
        viewMode = .list
        sidebarStore.centerMode = .noteEditor
        activeSidebarTab = .tagsAndSmart
        isSidebarPanelExpanded = true
    }

    public func selectTagFromEditor(_ tag: String) {
        selectSingleTag(tag)
        activeSidebarTab = .tagsAndSmart
        isSidebarPanelExpanded = true
        WindowManager.shared.bringMainWindowToFront()
    }

    public func clearTagFilters() {
        selectedTags.removeAll()
    }

    public func renameTag(from oldTag: String, to newTag: String) {
        flushPendingSaves()
        do {
            let count = try requireRepository().renameTag(from: oldTag, to: newTag)
            if selectedTags.remove(oldTag) != nil {
                selectedTags.insert(newTag.trimmingCharacters(in: CharacterSet(charactersIn: "#")))
            }
            reloadAll()
            showToast("Renamed #\(oldTag) in \(count) note\(count == 1 ? "" : "s")", icon: "tag.fill")
        } catch {
            showToast("Rename tag failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteTag(_ tag: String) {
        flushPendingSaves()
        do {
            let count = try requireRepository().deleteTag(tag)
            selectedTags.remove(tag)
            reloadAll()
            showToast("Removed #\(tag) from \(count) note\(count == 1 ? "" : "s")", icon: "tag.slash")
        } catch {
            showToast("Delete tag failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func addTagToNote(noteId: UUID, rawTag: String) {
        let clean = rawTag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !clean.isEmpty, var target = note(for: noteId), !target.isDeleted, isNoteUnlocked(noteId) else { return }
        if target.tags.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            return
        }
        let token = "#\(clean)"
        if let lastRichIdx = target.document.segments.lastIndex(where: {
            if case .richText = $0 { return true }
            return false
        }), case .richText(let segId, var paragraphs) = target.document.segments[lastRichIdx] {
            if var lastPara = paragraphs.last {
                let prefix = lastPara.plainText.isEmpty || lastPara.plainText.hasSuffix(" ") ? "" : " "
                lastPara.runs.append(TextRun(text: prefix + token, tagName: clean))
                paragraphs[paragraphs.count - 1] = lastPara
            } else {
                paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: token, tagName: clean)]))
            }
            target.document.segments[lastRichIdx] = .richText(id: segId, paragraphs: paragraphs)
        } else {
            target.document.segments.append(
                .richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: token, tagName: clean)])])
            )
        }
        updateNoteDocument(noteId: noteId, document: target.document)
        commitDocumentSave(noteId: noteId)
    }

    public func removeTagFromNote(noteId: UUID, tag: String) {
        let clean = tag.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !clean.isEmpty, var target = note(for: noteId), !target.isDeleted, isNoteUnlocked(noteId) else { return }
        let escaped = NSRegularExpression.escapedPattern(for: clean)
        let pattern = "(?<=^|[\\s(\\[{\"'“‘])#\(escaped)(?![A-Za-z0-9_\\-/\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}])"
        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])

        target.document.segments = target.document.segments.map { segment in
            guard case .richText(let segId, let paragraphs) = segment else { return segment }
            let updated = paragraphs.map { paragraph -> RichParagraph in
                var p = paragraph
                p.runs = paragraph.runs.map { run in
                    var r = run
                    if let tn = r.tagName, tn.caseInsensitiveCompare(clean) == .orderedSame {
                        r.tagName = nil
                    }
                    if let regex {
                        let ns = r.text as NSString
                        r.text = regex.stringByReplacingMatches(
                            in: r.text,
                            options: [],
                            range: NSRange(location: 0, length: ns.length),
                            withTemplate: ""
                        ).replacingOccurrences(of: "  ", with: " ")
                    }
                    return r
                }
                return p
            }
            return .richText(id: segId, paragraphs: updated)
        }
        updateNoteDocument(noteId: noteId, document: target.document)
        commitDocumentSave(noteId: noteId)
    }

    // MARK: - Links, Navigation, Deep Links & Versions

    public func navigateToNote(id: UUID) {
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        guard let target = note(for: id) else {
            showToast("Linked note not found", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        if target.isDeleted {
            selectedDestination = .recentlyDeleted
        } else if !displayedNotes.contains(where: { $0.id == id }) {
            selectedTags.removeAll()
            clearSearch()
            selectedDestination = .allNotes
        }
        if viewMode == .attachments || viewMode == .graph {
            viewMode = .list
        }
        if activeSidebarTab == .attachments
            || activeSidebarTab == .graph
            || activeSidebarTab == .drawio
            || activeSidebarTab == .study
            || activeSidebarTab == .workspace
            || activeSidebarTab == .mindmap {
            activeSidebarTab = .explorer
        }
        sidebarStore.centerMode = .noteEditor
        selectedNoteId = id
        selectedNoteIds = [id]
    }

    public func toggleQuickSwitcher() {
        sidebarStore.isQuickSwitcherPresented.toggle()
    }

    public func openQuickSwitcher() {
        sidebarStore.isQuickSwitcherPresented = true
    }

    public func navigateBack() {
        let validIds = Set(cachedNotesById.keys)
        guard let targetId = navigationHistory.goBack(validIds: validIds) else { return }
        isNavigatingHistory = true
        navigateToNote(id: targetId)
        isNavigatingHistory = false
        syncNavigationHistoryFlags()
    }

    public func navigateForward() {
        let validIds = Set(cachedNotesById.keys)
        guard let targetId = navigationHistory.goForward(validIds: validIds) else { return }
        isNavigatingHistory = true
        navigateToNote(id: targetId)
        isNavigatingHistory = false
        syncNavigationHistoryFlags()
    }

    private func syncNavigationHistoryFlags() {
        let validIds = Set(cachedNotesById.keys)
        let back = navigationHistory.canGoBack(validIds: validIds)
        let forward = navigationHistory.canGoForward(validIds: validIds)
        if sidebarStore.canNavigateBack != back {
            sidebarStore.canNavigateBack = back
        }
        if sidebarStore.canNavigateForward != forward {
            sidebarStore.canNavigateForward = forward
        }
    }

    public func openNoteInMainWindow(id: UUID) {
        navigateToNote(id: id)
        WindowManager.shared.bringMainWindowToFront()
    }

    public func openOrCreateNoteLink(title: String) -> UUID? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = notes.first(where: { $0.title.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing.id
        }
        let folderId: UUID? = {
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()
        if let created = try? repository?.createNote(inFolder: folderId, title: trimmed) {
            reloadAll()
            return created.id
        }
        return nil
    }

    /// Connects two notes directly from the Draw.io Flow Diagram by inserting a clickable inline note link into `sourceId`.
    public func connectNotes(sourceId: UUID, targetId: UUID) {
        guard sourceId != targetId else { return }
        guard let sourceNote = note(for: sourceId),
              let targetNote = note(for: targetId),
              !sourceNote.isDeleted,
              !targetNote.isDeleted else {
            return
        }
        guard isNoteUnlocked(sourceId) else {
            showToast("Unlock \"\(sourceNote.title)\" before adding connections", icon: "lock.fill", isError: true)
            return
        }

        if allLinks.contains(where: { $0.sourceNoteId == sourceId && $0.targetNoteId == targetId }) {
            showToast("Notes are already connected", icon: "link")
            return
        }

        let sourceTitle = sourceNote.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled Note"
            : sourceNote.title
        let targetTitle = targetNote.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled Note"
            : targetNote.title

        let currentDoc = liveDraftDocuments[sourceId] ?? sourceNote.document
        let updatedDoc = LinkAndTagParser.addingNoteLink(
            to: currentDoc,
            targetId: targetId,
            targetTitle: targetTitle
        )
        guard updatedDoc != currentDoc else {
            showToast("Notes are already connected", icon: "link")
            return
        }

        updateNoteDocument(noteId: sourceId, document: updatedDoc)
        commitDocumentSave(noteId: sourceId)
        if sidebarStore.selectedNoteId == sourceId {
            objectWillChange.send()
        }
        showToast("Connected \(sourceTitle) → \(targetTitle)", icon: "link")
    }

    /// Removes the directed connection from `sourceId` to `targetId` directly from the Draw.io Flow Diagram.
    public func disconnectNotes(sourceId: UUID, targetId: UUID) {
        guard let sourceNote = note(for: sourceId), !sourceNote.isDeleted else { return }
        guard isNoteUnlocked(sourceId) else {
            showToast("Unlock note before removing connections", icon: "lock.fill", isError: true)
            return
        }
        let targetTitle = note(for: targetId)?.title
            ?? allLinks.first(where: { $0.sourceNoteId == sourceId && $0.targetNoteId == targetId })?.targetTitle
            ?? ""

        let currentDoc = liveDraftDocuments[sourceId] ?? sourceNote.document
        let updatedDoc = LinkAndTagParser.removingNoteLink(
            from: currentDoc,
            targetId: targetId,
            targetTitle: targetTitle
        )
        guard updatedDoc != currentDoc else { return }

        updateNoteDocument(noteId: sourceId, document: updatedDoc)
        commitDocumentSave(noteId: sourceId)
        if sidebarStore.selectedNoteId == sourceId {
            objectWillChange.send()
        }
        showToast("Disconnected link", icon: "link.badge.plus")
    }

    /// Atomically applies a batch of link disconnections and connections from Xmind drag-reparenting or link reversal.
    public func applyDiagramLinkMutations(
        disconnect: [(UUID, UUID)],
        connect: [(UUID, UUID)],
        toastMessage: String? = nil,
        toastIcon: String = "arrow.triangle.branch"
    ) {
        guard !disconnect.isEmpty || !connect.isEmpty else { return }

        var affectedSources = Set<UUID>()
        var mutatedDocs: [UUID: NoteDocument] = [:]

        // Validate every source note is unlocked before mutating so partial states never happen
        let allSourceIds = Set(disconnect.map(\.0) + connect.map(\.0))
        for srcId in allSourceIds {
            guard let src = note(for: srcId), !src.isDeleted else { continue }
            guard isNoteUnlocked(srcId) else {
                showToast("Unlock \"\(src.title.isEmpty ? "Untitled Note" : src.title)\" before changing connections", icon: "lock.fill", isError: true)
                return
            }
        }

        for (srcId, dstId) in disconnect {
            guard srcId != dstId, let srcNote = note(for: srcId), !srcNote.isDeleted else { continue }
            let targetTitle = note(for: dstId)?.title
                ?? allLinks.first(where: { $0.sourceNoteId == srcId && $0.targetNoteId == dstId })?.targetTitle
                ?? ""
            let baseDoc = mutatedDocs[srcId] ?? liveDraftDocuments[srcId] ?? srcNote.document
            let updatedDoc = LinkAndTagParser.removingNoteLink(
                from: baseDoc,
                targetId: dstId,
                targetTitle: targetTitle
            )
            if updatedDoc != baseDoc {
                mutatedDocs[srcId] = updatedDoc
                affectedSources.insert(srcId)
            }
        }

        for (srcId, dstId) in connect {
            guard srcId != dstId,
                  let srcNote = note(for: srcId), !srcNote.isDeleted,
                  let dstNote = note(for: dstId), !dstNote.isDeleted else {
                continue
            }
            let targetTitle = dstNote.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Untitled Note"
                : dstNote.title
            let baseDoc = mutatedDocs[srcId] ?? liveDraftDocuments[srcId] ?? srcNote.document
            let updatedDoc = LinkAndTagParser.addingNoteLink(
                to: baseDoc,
                targetId: dstId,
                targetTitle: targetTitle
            )
            if updatedDoc != baseDoc {
                mutatedDocs[srcId] = updatedDoc
                affectedSources.insert(srcId)
            }
        }

        guard !affectedSources.isEmpty else { return }
        for srcId in affectedSources {
            if let doc = mutatedDocs[srcId] {
                updateNoteDocument(noteId: srcId, document: doc)
                commitDocumentSave(noteId: srcId)
            }
        }
        if let activeId = sidebarStore.selectedNoteId, affectedSources.contains(activeId) {
            objectWillChange.send()
        }
        if let toastMessage, !toastMessage.isEmpty {
            showToast(toastMessage, icon: toastIcon)
        }
    }

    /// Renames a note inline directly from the Xmind / Flow Diagram canvas without losing body paragraphs or links.
    public func renameNoteForDiagram(noteId: UUID, newTitle: String) {
        guard let target = note(for: noteId), !target.isDeleted else { return }
        guard isNoteUnlocked(noteId) else {
            showToast("Unlock note before renaming", icon: "lock.fill", isError: true)
            return
        }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        var doc = liveDraftDocuments[noteId] ?? target.document
        if let firstRichIdx = doc.segments.firstIndex(where: {
            if case .richText = $0 { return true }
            return false
        }), case .richText(let segId, var paragraphs) = doc.segments[firstRichIdx] {
            if paragraphs.isEmpty {
                paragraphs = [
                    RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmed)]),
                    RichParagraph(style: .body, runs: [TextRun(text: "")])
                ]
            } else {
                let existingLinkOnly = paragraphs[0].runs.contains(where: { $0.link != nil })
                if existingLinkOnly {
                    paragraphs.insert(RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmed)]), at: 0)
                } else {
                    paragraphs[0].runs = [TextRun(text: trimmed)]
                }
            }
            doc.segments[firstRichIdx] = .richText(id: segId, paragraphs: paragraphs)
        } else {
            doc.segments.insert(
                .richText(id: UUID(), paragraphs: [RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmed)])]),
                at: 0
            )
        }
        updateNoteDocument(noteId: noteId, document: doc)
        commitDocumentSave(noteId: noteId)
        if sidebarStore.selectedNoteId == noteId {
            objectWillChange.send()
        }
    }

    /// Creates a brand-new note node while keeping the user inside the Draw.io Flow Diagram canvas.
    @discardableResult
    public func createNoteForDiagram(title: String? = nil) -> UUID? {
        flushPendingSaves()
        let targetFolderId: UUID? = {
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var initialDoc = NoteDocument.empty(defaultParagraphStyle: settings.newNoteStartsWith)
        if !trimmed.isEmpty, case .richText(let segId, var paragraphs)? = initialDoc.segments.first {
            if paragraphs.isEmpty {
                paragraphs = [
                    RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmed)]),
                    RichParagraph(style: .body, runs: [TextRun(text: "")])
                ]
            } else {
                paragraphs[0].runs = [TextRun(text: trimmed)]
                if paragraphs.count == 1 {
                    paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")]))
                }
            }
            initialDoc.segments[0] = .richText(id: segId, paragraphs: paragraphs)
        }
        do {
            let created = try requireRepository().createNote(
                inFolder: targetFolderId,
                document: initialDoc,
                isPinned: false,
                isQuickNote: false
            )
            reloadAll()
            selectedNoteId = created.id
            selectedNoteIds = [created.id]
            showToast("Created node \"\(created.title.isEmpty ? "Untitled Note" : created.title)\"", icon: "plus.rectangle.on.rectangle")
            return created.id
        } catch {
            showToast("Could not create note: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    /// Imports a parsed `.xmind` or `.opml` workbook hierarchy as real linked Notes inside the active folder.
    /// Returns a mapping from imported `sourceId` to created `Note.id` so Xmind markers, labels, callouts,
    /// boundaries, summaries, and relationships attach automatically.
    @discardableResult
    public func importXmindWorkbook(_ workbook: XmindImportedWorkbook) -> [String: UUID] {
        flushPendingSaves()
        let targetFolderId: UUID? = {
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()
        var idMap: [String: UUID] = [:]
        var parentChildPairs: [(UUID, UUID)] = []

        func createRecursive(_ topic: XmindImportedTopic, parentId: UUID?) {
            let trimmedTitle = topic.title.trimmingCharacters(in: .whitespacesAndNewlines)
            var paragraphs: [RichParagraph] = [
                RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: trimmedTitle.isEmpty ? "Untitled Topic" : trimmedTitle)])
            ]
            let body = topic.noteText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                for line in body.components(separatedBy: .newlines) {
                    paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: line)]))
                }
            } else {
                paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")]))
            }
            let doc = NoteDocument(segments: [.richText(id: UUID(), paragraphs: paragraphs)])
            guard let created = try? requireRepository().createNote(
                inFolder: targetFolderId,
                document: doc,
                isPinned: false,
                isQuickNote: false
            ) else { return }

            idMap[topic.sourceId] = created.id
            if let parentId {
                parentChildPairs.append((parentId, created.id))
            }
            for child in topic.children {
                createRecursive(child, parentId: created.id)
            }
        }

        createRecursive(workbook.rootTopic, parentId: nil)
        reloadAll()
        for (parentId, childId) in parentChildPairs {
            connectNotes(sourceId: parentId, targetId: childId)
        }
        if let rootUUID = idMap[workbook.rootTopic.sourceId] {
            selectedNoteId = rootUUID
            selectedNoteIds = [rootUUID]
        }
        showToast("Imported \"\(workbook.sheetTitle)\" (\(idMap.count) topics)", icon: "square.and.arrow.down")
        return idMap
    }

    public func copyDeepLink(for noteId: UUID) {
        let urlString = "aexus-notes://note/\(noteId.uuidString)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlString, forType: .string)
        showToast("Copied link to clipboard", icon: "link")
    }

    public func handleOpenURL(_ url: URL) {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ext == "pdf" || ext == "epub" {
                studyStore.bootstrapIfNeeded()
                if let imported = try? studyStore.importDocument(from: url, copyToLibrary: true) {
                    openStudyStudio(documentId: imported.id)
                    WindowManager.shared.bringMainWindowToFront()
                    showToast("Imported \"\(imported.title)\" into Study Studio", icon: "book.pages")
                }
                return
            }
            if ext == "xmind" || ext == "opml" {
                mindMapStore.bootstrapIfNeeded()
                let baseName = url.deletingPathExtension().lastPathComponent
                if let data = try? Data(contentsOf: url) {
                    let parsed: MindMapDocument? = (ext == "xmind")
                        ? MindMapInteropCodec.importXmindData(data, fallbackTitle: baseName)
                        : MindMapInteropCodec.importOPML(String(data: data, encoding: .utf8) ?? "", fallbackTitle: baseName)
                    if let parsed,
                       let repo = mindMapStore.repository,
                       let saved = try? repo.saveDocument(parsed) {
                        mindMapStore.reloadDocuments()
                        openMindMapStudio(documentId: saved.id)
                        WindowManager.shared.bringMainWindowToFront()
                        showToast("Imported Mind Map \"\(saved.title)\"", icon: "arrow.triangle.branch")
                    }
                }
                return
            }
            if ext == "drawio" {
                let isDark = preferredColorScheme == .dark
                if let imported = drawioStore.importDrawioFile(
                    at: url,
                    autoBindVertices: false,
                    isDark: isDark,
                    selectImmediately: false
                ) {
                    drawioStore.reloadDiagramsAndBindings()
                    openDrawioStudio(diagramId: imported.id)
                    WindowManager.shared.bringMainWindowToFront()
                    showToast("Imported \"\(imported.title)\"", icon: "square.and.arrow.down")
                }
            }
            return
        }
        if let entityURI = AexusEntityURI.parse(url.absoluteString) {
            openEntityURI(entityURI)
            WindowManager.shared.bringMainWindowToFront()
            return
        }
        guard url.scheme?.lowercased() == "aexus-notes" else { return }
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "drawio":
            let candidate = url.pathComponents.last ?? ""
            let diagId = UUID(uuidString: candidate)
            openDrawioStudio(diagramId: diagId)
            WindowManager.shared.bringMainWindowToFront()
        case "note":
            let candidate = url.pathComponents.last ?? ""
            if let uuid = UUID(uuidString: candidate) {
                navigateToNote(id: uuid)
                WindowManager.shared.bringMainWindowToFront()
            }
        case "new":
            _ = createNewNote()
            WindowManager.shared.bringMainWindowToFront()
        case "quick-note":
            ensureQuickNoteReady()
            selectedDestination = .quickNotes
            if let qid = quickNoteId {
                selectedNoteId = qid
                selectedNoteIds = [qid]
            }
            WindowManager.shared.bringMainWindowToFront()
        default:
            break
        }
    }

    public func saveManualVersionSnapshot(for noteId: UUID) {
        guard let target = note(for: noteId), !target.isDeleted, !target.isLocked else { return }
        flushPendingSaves()
        do {
            _ = try requireRepository().createVersionSnapshot(for: noteId, reason: "Manual Snapshot")
            refreshActiveNoteContext()
            showToast("Saved version snapshot", icon: "clock.arrow.circlepath")
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func restoreVersion(_ version: NoteVersion) {
        guard let target = note(for: version.noteId), !target.isDeleted, !target.isLocked else { return }
        flushPendingSaves()
        do {
            _ = try requireRepository().restoreVersion(version)
            reloadAll()
            showToast("Restored version from \(version.createdAt.formatted(date: .abbreviated, time: .shortened))", icon: "clock.arrow.circlepath")
        } catch {
            showToast("Restore version failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    // MARK: - Attachments & Async Vision / PDF OCR

    public func handleAttachmentAdded(_ attachment: Attachment) {
        let isOwnerLocked = note(for: attachment.noteId)?.isLocked == true
        var sanitizedAttachment = attachment
        if isOwnerLocked {
            sanitizedAttachment.ocrText = nil
        }

        let repo: NoteRepository
        do {
            repo = try requireRepository()
            try repo.saveAttachment(sanitizedAttachment)
            reloadAll()
        } catch {
            showToast("Failed to save attachment: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }

        // Privacy guard: NEVER run Vision/PDF OCR or persist plaintext ocrText for locked notes.
        guard !isOwnerLocked else { return }

        // Run asynchronous Vision / PDFKit OCR and index extracted text into FTS5.
        let ocr = self.ocrService
        let store = self.attachmentStore
        Task { [weak self] in
            if let text = await ocr.extractText(for: sanitizedAttachment, store: store),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let lockedNow = await MainActor.run {
                    self?.note(for: sanitizedAttachment.noteId)?.isLocked == true
                }
                guard !lockedNow else { return }
                try? repo.updateAttachmentOCR(id: sanitizedAttachment.id, ocrText: text)
                await MainActor.run {
                    guard self?.note(for: sanitizedAttachment.noteId)?.isLocked != true else { return }
                    self?.reloadAll()
                    self?.showToast("Indexed OCR text from \(sanitizedAttachment.filename)", icon: "text.viewfinder")
                }
            }
        }
    }

    public func attachFilesFromPanelToActiveNote() {
        guard let active = activeNote, !active.isDeleted, isNoteUnlocked(active.id) else { return }
        let urls = WindowManager.shared.chooseAttachmentFiles()
        guard !urls.isEmpty else { return }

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
                showToast("Could not attach \(url.lastPathComponent)", icon: "exclamationmark.triangle.fill", isError: true)
            }
        }

        if !addedAttachments.isEmpty {
            updateNoteDocument(noteId: active.id, document: doc)
            commitDocumentSave(noteId: active.id)
            for attachment in addedAttachments {
                handleAttachmentAdded(attachment)
            }
            showToast("Attached \(addedAttachments.count) file\(addedAttachments.count == 1 ? "" : "s")", icon: "paperclip")
        }
    }

    public func deleteAttachment(id attachmentId: UUID) {
        flushPendingSaves()
        do {
            try requireRepository().deleteAttachment(id: attachmentId)
            reloadAll()
        } catch {
            showToast("Delete attachment failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteAttachment(_ attachment: Attachment) {
        flushPendingSaves()
        do {
            // Strip any matching attachment/audio segment or sketch preview reference from unlocked notes first.
            if var owner = note(for: attachment.noteId), isNoteUnlocked(owner.id) {
                owner.document.segments = owner.document.segments.compactMap { seg -> DocumentSegment? in
                    switch seg {
                    case .attachment(_, let attId, _) where attId == attachment.id:
                        return nil
                    case .audio(_, let attId, _, _) where attId == attachment.id:
                        return nil
                    case .sketch(let segId, var payload) where payload.previewAttachmentId == attachment.id:
                        payload.previewAttachmentId = nil
                        return .sketch(id: segId, sketchData: payload)
                    default:
                        return seg
                    }
                }
                updateNoteDocument(noteId: owner.id, document: owner.document)
                commitDocumentSave(noteId: owner.id)
            }
            try requireRepository().deleteAttachment(id: attachment.id)
            reloadAll()
            showToast("Deleted attachment", icon: "trash")
        } catch {
            showToast("Delete attachment failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    // MARK: - Encryption, Locking & Touch ID

    public func toggleLock(noteId: UUID) {
        guard let target = note(for: noteId) else { return }
        if target.isLocked {
            requestRemoveLock(noteId: noteId)
        } else {
            requestLockNote(noteId: noteId)
        }
    }

    public func requestLockNote(noteId: UUID) {
        flushPendingSaves()
        guard hasMasterPassword else {
            pendingLockAfterPasswordSetupNoteId = noteId
            isSetMasterPasswordPresented = true
            return
        }
        if let password = sessionMasterPassword {
            performLockNote(noteId: noteId, password: password)
        } else {
            passwordPromptRequest = PasswordPromptRequest(
                action: .lockNote(noteId),
                title: "Lock Note",
                subtitle: "Enter your master password to encrypt this note with AES-256."
            )
        }
    }

    public func requestRemoveLock(noteId: UUID) {
        flushPendingSaves()
        if let password = sessionMasterPassword {
            performRemoveLock(noteId: noteId, password: password)
        } else {
            passwordPromptRequest = PasswordPromptRequest(
                action: .removeLock(noteId),
                title: "Remove Lock",
                subtitle: "Enter your master password to permanently remove encryption from this note."
            )
        }
    }

    public func submitPasswordPrompt(password: String) -> Bool {
        guard let request = passwordPromptRequest else { return false }
        guard cryptoService.verifyMasterPassword(password) else {
            return false
        }
        sessionMasterPassword = password
        if settings.useBiometricsForLockedNotes {
            cryptoService.storeKeychainSecret(password)
        }
        passwordPromptRequest = nil
        switch request.action {
        case .lockNote(let noteId):
            performLockNote(noteId: noteId, password: password)
        case .removeLock(let noteId):
            performRemoveLock(noteId: noteId, password: password)
        }
        return true
    }

    private func performLockNote(noteId: UUID, password: String) {
        do {
            _ = try requireRepository().lockNote(id: noteId, password: password)
            unlockedNoteCache.removeValue(forKey: noteId)
            reloadAll()
            drawioStore.redactLockedNotesEverywhere([noteId])
            showToast("Note locked", icon: "lock.fill")
        } catch {
            showToast("Lock failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func performRemoveLock(noteId: UUID, password: String) {
        do {
            _ = try requireRepository().removeLock(id: noteId, password: password)
            unlockedNoteCache.removeValue(forKey: noteId)
            reloadAll()
            if drawioStore.isBootstrapped {
                drawioStore.pushAllNoteMetadataOverlays()
            }
            showToast("Removed lock from note", icon: "lock.open.fill")
        } catch {
            showToast("Remove lock failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func unlockNote(id: UUID, password: String) -> Bool {
        do {
            let repo = try requireRepository()
            var decrypted = try repo.unlockNote(id: id, password: password)
            if let migratedAtData = try? database?.metadataValue(forKey: "settings.first_line_body_migrated_at"),
               let migratedAtString = String(data: migratedAtData, encoding: .utf8),
               let migratedAt = Double(migratedAtString),
               decrypted.createdAt.timeIntervalSince1970 < migratedAt {
                if Self.normalizeLeadingTitleParagraphToBody(&decrypted.document) {
                    if let savedLocked = try? repo.saveLockedNote(decrypted, password: password) {
                        if let idx = notes.firstIndex(where: { $0.id == id }) {
                            notes[idx] = savedLocked
                        }
                    }
                }
            }
            unlockedNoteCache[id] = decrypted
            sessionMasterPassword = password
            recordUserActivity()
            if settings.useBiometricsForLockedNotes {
                cryptoService.storeKeychainSecret(password)
            }
            rebuildNotesByIdCache()
            navigationHistory.prune(keeping: Set(cachedNotesById.keys))
            syncNavigationHistoryFlags()
            rebuildSidebarSnapshot()
            syncEditorStatsFromActiveNote()
            refreshActiveNoteContext()
            if drawioStore.isBootstrapped {
                drawioStore.pushAllNoteMetadataOverlays()
            }
            showToast("Unlocked note", icon: "lock.open.fill")
            return true
        } catch {
            return false
        }
    }

    public func unlockNoteWithBiometrics(id: UUID) async -> Bool {
        guard settings.useBiometricsForLockedNotes else { return false }
        let authenticated = await cryptoService.authenticateWithBiometrics(
            reason: "Unlock your encrypted note in Aexus Notes"
        )
        guard authenticated else { return false }
        guard let storedPassword = sessionMasterPassword ?? cryptoService.loadKeychainSecret() else {
            showToast("Enter password once to enable Touch ID unlock", icon: "touchid", isError: true)
            return false
        }
        return unlockNote(id: id, password: storedPassword)
    }

    public func lockAllNotes(showToast shouldShowToast: Bool = true, reason: String = "Locked all protected notes") {
        // Flush edits to locked notes before discarding the session password!
        flushPendingSaves(flushDrawioCanvas: false)
        let lockedIds = Set(unlockedNoteCache.keys)
        let hadUnlocked = !unlockedNoteCache.isEmpty || sessionMasterPassword != nil
        unlockedNoteCache.removeAll()
        for id in lockedIds {
            liveDraftDocuments.removeValue(forKey: id)
            liveDraftMetadata.removeValue(forKey: id)
        }
        sessionMasterPassword = nil
        rebuildNotesByIdCache()
        rebuildSidebarSnapshot()
        syncEditorStatsFromActiveNote()
        let allCurrentlyLockedIds = Set((notes + recentlyDeletedNotes).filter(\.isLocked).map(\.id)).union(lockedIds)
        if !allCurrentlyLockedIds.isEmpty {
            drawioStore.redactLockedNotesEverywhere(Array(allCurrentlyLockedIds))
        } else if drawioStore.isBootstrapped {
            drawioStore.pushAllNoteMetadataOverlays()
        }
        if shouldShowToast && hadUnlocked {
            showToast(reason, icon: "lock.fill")
        }
    }

    public func setMasterPassword(_ password: String, hint: String?) throws {
        try cryptoService.setMasterPassword(password, hint: hint)
        hasMasterPassword = true
        sessionMasterPassword = password
        if settings.useBiometricsForLockedNotes {
            cryptoService.storeKeychainSecret(password)
        }
        isSetMasterPasswordPresented = false
        showToast("Master password configured", icon: "lock.shield.fill")

        if let pendingNoteId = pendingLockAfterPasswordSetupNoteId {
            pendingLockAfterPasswordSetupNoteId = nil
            performLockNote(noteId: pendingNoteId, password: password)
        }
    }

    public func changeMasterPassword(old: String, new: String, hint: String?) throws {
        flushPendingSaves()
        try requireRepository().changeMasterPasswordAndReencryptLockedNotes(old: old, new: new, hint: hint)
        sessionMasterPassword = new
        if settings.useBiometricsForLockedNotes {
            cryptoService.storeKeychainSecret(new)
        }
        isChangeMasterPasswordPresented = false
        reloadAll()
        showToast("Master password updated & locked notes re-encrypted", icon: "lock.shield.fill")
    }

    // MARK: - First-Line Body Normalization Helper

    @discardableResult
    public static func normalizeLeadingTitleParagraphToBody(_ document: inout NoteDocument) -> Bool {
        guard let firstRichIdx = document.segments.firstIndex(where: {
            if case .richText = $0 { return true }
            return false
        }), case .richText(let segId, var paragraphs) = document.segments[firstRichIdx],
              !paragraphs.isEmpty,
              paragraphs[0].style == .title else {
            return false
        }
        paragraphs[0].style = .body
        document.segments[firstRichIdx] = .richText(id: segId, paragraphs: paragraphs)
        return true
    }

    // MARK: - Task Categories & In-Page Tasks

    public func reloadTaskData() {
        guard let repository else { return }
        if let fetchedCategories = try? repository.fetchTaskCategories(), fetchedCategories != taskCategories {
            taskCategories = fetchedCategories
        }
        if let fetchedTasks = try? repository.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true),
           fetchedTasks != indexedTasks {
            indexedTasks = fetchedTasks
        }
        rebuildSidebarSnapshot()
    }

    @discardableResult
    public func createTaskCategory(
        name: String,
        icon: String = "folder.badge.gearshape",
        colorHex: String = "#007AFF"
    ) -> TaskCategory? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let created = try requireRepository().createTaskCategory(
                name: trimmed,
                icon: icon.isEmpty ? "folder.badge.gearshape" : icon,
                colorHex: colorHex.isEmpty ? "#007AFF" : colorHex
            )
            reloadTaskData()
            showToast("Created category \"\(created.name)\"", icon: created.icon)
            return created
        } catch {
            showToast("Could not create category: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    public func updateTaskCategory(_ category: TaskCategory) {
        do {
            try requireRepository().updateTaskCategory(category)
            reloadTaskData()
        } catch {
            showToast("Could not update category: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func reorderTaskCategories(_ orderedIds: [UUID]) {
        do {
            try requireRepository().reorderTaskCategories(orderedIds)
            reloadTaskData()
        } catch {
            showToast("Could not reorder categories: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func deleteTaskCategory(id: UUID) {
        do {
            try requireRepository().deleteTaskCategory(id: id)
            if sidebarStore.selectedDestination == .taskCategory(id) {
                sidebarStore.selectedDestination = .allNotes
            }
            reloadAll()
            showToast("Deleted category", icon: "trash")
        } catch {
            showToast("Could not delete category: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func selectTaskCategory(_ categoryId: UUID) {
        performBatchedSidebarUpdate {
            if sidebarStore.centerMode == .drawioStudio {
                drawioStore.canvasController.flushSnapshotNow()
            }
            sidebarStore.centerMode = .noteEditor
            sidebarStore.activeSidebarTab = .explorer
            if viewMode == .attachments || viewMode == .graph {
                viewMode = .list
            }
            if isSearchActive {
                clearSearch()
            }
            selectedDestination = .taskCategory(categoryId)
        }
        if let activeId = selectedNoteId,
           !displayedNotes.contains(where: { $0.id == activeId }),
           let firstId = displayedNotes.first?.id {
            selectedNoteId = firstId
            selectedNoteIds = [firstId]
        }
    }

    public func toggleIndexedTask(_ task: IndexedNoteTask) {
        guard let targetNote = note(for: task.noteId) ?? (try? repository?.fetchNote(id: task.noteId)),
              !targetNote.isDeleted else {
            return
        }
        guard !targetNote.isLocked || unlockedNoteCache[task.noteId] != nil else {
            showToast("Unlock note to update this task", icon: "lock.fill", isError: true)
            return
        }

        var doc = liveDraftDocuments[task.noteId] ?? targetNote.document
        var didChange = false
        let nextChecked = !task.isChecked
        for segIdx in doc.segments.indices {
            guard case .richText(let segId, var paragraphs) = doc.segments[segIdx] else { continue }
            var segmentMutated = false
            for pIdx in paragraphs.indices where paragraphs[pIdx].id == task.paragraphId {
                paragraphs[pIdx].isChecked = nextChecked
                var meta = paragraphs[pIdx].taskMeta ?? TaskMetadata()
                meta.completedAt = nextChecked ? Date() : nil
                paragraphs[pIdx].taskMeta = meta
                segmentMutated = true
                didChange = true
            }
            if segmentMutated {
                doc.segments[segIdx] = .richText(id: segId, paragraphs: paragraphs)
            }
        }

        guard didChange else { return }
        updateNoteDocument(noteId: task.noteId, document: doc)
        commitDocumentSave(noteId: task.noteId)
        if sidebarStore.selectedNoteId == task.noteId {
            objectWillChange.send()
        }
    }

    public func openTaskInNote(_ task: IndexedNoteTask) {
        guard note(for: task.noteId) != nil else {
            showToast("Task note not found", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        sidebarStore.centerMode = .noteEditor
        if viewMode == .attachments || viewMode == .graph {
            viewMode = .list
        }
        if activeSidebarTab == .attachments
            || activeSidebarTab == .graph
            || activeSidebarTab == .drawio
            || activeSidebarTab == .study
            || activeSidebarTab == .workspace
            || activeSidebarTab == .mindmap {
            activeSidebarTab = .explorer
        }
        selectedNoteId = task.noteId
        selectedNoteIds = [task.noteId]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.editorCommandController.send(.scrollToParagraph(task.paragraphId))
        }
    }

    public func moveDatabase(_ databaseId: UUID, toFolder folderId: UUID?) {
        workspaceStore.moveDatabase(databaseId, toFolder: folderId)
    }

    // MARK: - Workspace Studio & Inline Databases

    public func openWorkspaceStudio(
        databaseId: UUID? = nil,
        viewType: DatabaseViewType? = nil
    ) {
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        if isFocusMode {
            isFocusMode = false
        }
        if sidebarStore.explorerScope != .tree {
            setExplorerScope(.tree)
        }
        if case .folder = sidebarStore.selectedDestination {
            sidebarStore.selectedDestination = .allNotes
        }
        sidebarStore.activeSidebarTab = .explorer
        sidebarStore.centerMode = .databaseStudio
        sidebarStore.isSidebarPanelExpanded = true

        if let databaseId {
            workspaceStore.selectDatabase(databaseId, viewType: viewType)
        } else if let viewType {
            if let fallbackId = workspaceStore.selectedDatabase?.id
                ?? workspaceStore.databases.first?.id {
                workspaceStore.selectDatabase(fallbackId, viewType: viewType)
            }
        }
    }

    public func openNoteFromWorkspace(noteId: UUID) {
        guard note(for: noteId) != nil else {
            showToast("Linked note not found", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }
        navigateToNote(id: noteId)
        sidebarStore.centerMode = .noteEditor
    }

    public func insertInlineDatabaseBlock(
        into noteId: UUID,
        preferredViewType: DatabaseViewType?,
        databaseId: UUID? = nil,
        commandController: EditorCommandController? = nil
    ) {
        guard let targetNote = note(for: noteId), !targetNote.isDeleted, isNoteUnlocked(noteId) else { return }
        let resolvedDbId = databaseId
            ?? workspaceStore.selectedDatabase?.id
            ?? workspaceStore.databases.first?.id
            ?? workspaceStore.createDatabase(
                title: "Tasks & Databases",
                icon: "tablecells",
                colorHex: "#007AFF",
                defaultView: preferredViewType ?? .board
            )?.id
        guard let targetDbId = resolvedDbId else {
            showToast("No workspace database available", icon: "exclamationmark.triangle.fill", isError: true)
            return
        }

        var doc = liveDraftDocuments[noteId] ?? targetNote.document
        let block = DocumentSegment.database(
            id: UUID(),
            databaseId: targetDbId,
            preferredViewType: preferredViewType
        )

        let activeController = commandController ?? editorCommandController
        if let targetSegId = activeController.activeSegmentId,
           let segIdx = doc.segments.firstIndex(where: { $0.id == targetSegId }),
           case .richText(let existingId, let paragraphs) = doc.segments[segIdx] {
            let splitIndex = activeController.activeParagraphIndex ?? max(0, paragraphs.count - 1)
            let clamped = min(max(0, splitIndex), max(0, paragraphs.count - 1))

            let before = paragraphs.isEmpty ? [] : Array(paragraphs.prefix(clamped + 1))
            let after = (clamped + 1 < paragraphs.count) ? Array(paragraphs.suffix(from: clamped + 1)) : []

            var replacement: [DocumentSegment] = []
            if !before.isEmpty {
                replacement.append(.richText(id: existingId, paragraphs: before))
            }
            replacement.append(block)
            if !after.isEmpty {
                replacement.append(.richText(id: UUID(), paragraphs: after))
            } else {
                let hasFollowingRichText = (segIdx + 1 < doc.segments.count) && {
                    if case .richText = doc.segments[segIdx + 1] { return true }
                    return false
                }()
                if !hasFollowingRichText {
                    replacement.append(
                        .richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])])
                    )
                }
            }
            doc.segments.replaceSubrange(segIdx...segIdx, with: replacement)
        } else {
            let hasTrailingEmptyRichText: Bool = {
                guard doc.segments.count > 1,
                      case .richText(_, let paragraphs)? = doc.segments.last else {
                    return false
                }
                return paragraphs.allSatisfy { $0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }()

            if hasTrailingEmptyRichText {
                doc.segments.insert(block, at: doc.segments.count - 1)
            } else {
                doc.segments.append(block)
                doc.segments.append(
                    .richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])])
                )
            }
        }

        updateNoteDocument(noteId: noteId, document: doc)
        commitDocumentSave(noteId: noteId)
        if sidebarStore.selectedNoteId == noteId {
            objectWillChange.send()
        }
    }

    // MARK: - VS Code Sidebar Activity Rail & Panel State

    private func wireIntegratedStudios() {
        // 1. MarginNote Study Studio <-> Notes & MindMaps
        studyStore.onActivateStudyCenter = { [weak self] in
            self?.sidebarStore.centerMode = .studyStudio
        }
        studyStore.onOpenLinkedNote = { [weak self] noteId in
            self?.navigateToNote(id: noteId)
        }
        studyStore.onOpenLinkedMindMap = { [weak self] mapId in
            self?.openMindMapStudio(documentId: mapId)
        }
        studyStore.onSendExcerptToNote = { [weak self] excerpt in
            guard let self else { return }
            if let existingId = excerpt.linkedNoteId, self.note(for: existingId) != nil {
                self.navigateToNote(id: existingId)
                return
            }
            let titleText = excerpt.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(excerpt.quoteText.prefix(56)).trimmingCharacters(in: .whitespacesAndNewlines)
                : excerpt.cardTitle
            let resolvedTitle = titleText.isEmpty ? "Study Excerpt (P.\(excerpt.pageIndex + 1))" : titleText
            var md = "# \(resolvedTitle)\n\n"
            if !excerpt.quoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                md += "> \(excerpt.quoteText.replacingOccurrences(of: "\n", with: "\n> "))\n\n"
            }
            if !excerpt.commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                md += "\(excerpt.commentText)\n\n"
            }
            md += "_Source: Page \(excerpt.pageIndex + 1)_"
            let doc = self.importExportService.parseMarkdown(md)
            if let created = try? self.requireRepository().createNote(inFolder: self.defaultFolderId, title: resolvedTitle, document: doc) {
                self.studyStore.bindExcerptToNote(excerptId: excerpt.id, noteId: created.id)
                self.reloadAll()
                self.showToast("Sent excerpt to Note \"\(created.title)\"", icon: "doc.badge.plus")
            }
        }
        studyStore.onSendExcerptToMindMap = { [weak self] doc, excerpts in
            guard let self else { return }
            self.mindMapStore.bootstrapIfNeeded()
            let mapDoc = self.mindMapStore.appendExcerptsToMindMap(documentTitle: doc.title, excerpts: excerpts)
            self.studyStore.bindDocumentToMindMap(documentId: doc.id, mindMapId: mapDoc.id)
            self.openMindMapStudio(documentId: mapDoc.id)
            self.showToast("Pushed \(excerpts.count) study cards to Mind Map", icon: "arrow.triangle.branch")
        }

        // 2. Notion Block Workspace <-> Notes, Study & MindMaps
        blockWorkspaceStore.onOpenNote = { [weak self] noteId in
            self?.navigateToNote(id: noteId)
        }
        blockWorkspaceStore.onCreateOrUpdateNote = { [weak self] candidate in
            guard let self, let repo = self.repository else { return nil }
            let targetFolder = self.foldersById[candidate.folderId] != nil
                ? candidate.folderId
                : (self.defaultFolderId ?? candidate.folderId)
            var mutable = candidate
            mutable.folderId = targetFolder
            let saved: Note?
            if self.note(for: mutable.id) != nil {
                saved = try? repo.saveNote(mutable)
            } else {
                saved = (try? repo.createNote(inFolder: targetFolder, title: mutable.title, document: mutable.document))
            }
            self.reloadAll()
            return saved?.id
        }
        blockWorkspaceStore.onOpenMindMap = { [weak self] mapId in
            self?.openMindMapStudio(documentId: mapId)
        }
        blockWorkspaceStore.onCreateMindMapDocument = { [weak self] mapDoc in
            guard let self else { return }
            self.mindMapStore.bootstrapIfNeeded()
            self.mindMapStore.reloadDocuments()
            self.openMindMapStudio(documentId: mapDoc.id)
            self.showToast("Generated Mind Map \"\(mapDoc.title)\"", icon: "arrow.triangle.branch")
        }
        blockWorkspaceStore.onCreateMindMapFromPage = { [weak self] page in
            self?.blockWorkspaceStore.generateMindMap(from: page)
        }
        blockWorkspaceStore.onSendPageToStudy = { [weak self] page in
            guard let self else { return }
            self.studyStore.bootstrapIfNeeded()
            let md = self.blockWorkspaceStore.markdownText(for: page)
            let safeName = page.displayTitle.replacingOccurrences(of: "/", with: "-")
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(safeName.isEmpty ? "BlockPage" : safeName)-\(page.id.uuidString.prefix(6)).md")
            if (try? md.write(to: tmpURL, atomically: true, encoding: .utf8)) != nil,
               let studyDoc = try? self.studyStore.importDocument(from: tmpURL, copyToLibrary: true) {
                try? FileManager.default.removeItem(at: tmpURL)
                _ = try? self.crossLinkRepository.link(
                    sourceKind: .blockPage,
                    sourceId: page.id,
                    targetKind: .studyDocument,
                    targetId: studyDoc.id,
                    relation: .compiledTo
                )
                self.openStudyStudio(documentId: studyDoc.id)
                self.showToast("Opened \"\(page.displayTitle)\" in Study Studio", icon: "book.pages")
            }
        }
        blockWorkspaceStore.onOpenStudyExcerpt = { [weak self] excerptId, docId, pageIndex in
            self?.openStudyStudio(documentId: docId, excerptId: excerptId, pageIndex: pageIndex)
        }

        // 3. XMind MindMap Studio <-> Notes, Study & Block Workspace
        mindMapStore.onActivateStudio = { [weak self] in
            self?.sidebarStore.centerMode = .mindmapStudio
        }
        mindMapStore.onNavigateToNote = { [weak self] noteId in
            self?.navigateToNote(id: noteId)
        }
        mindMapStore.onNavigateToBlockPage = { [weak self] pageId in
            self?.openBlockWorkspace(pageId: pageId)
        }
        mindMapStore.onNavigateToStudyExcerpt = { [weak self] docId, excerptId, pageIndex in
            self?.openStudyStudio(documentId: docId, excerptId: excerptId, pageIndex: pageIndex)
        }
        mindMapStore.onBindOrCreateNoteForNode = { [weak self] mapDoc, node in
            guard let self, let repo = self.repository else { return nil }
            if let existingId = node.linkedNoteId, self.note(for: existingId) != nil {
                self.navigateToNote(id: existingId)
                return existingId
            }
            let title = node.displayTitle
            let md = node.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "# \(title)\n\n"
                : "# \(title)\n\n\(node.noteText)"
            let parsedDoc = self.importExportService.parseMarkdown(md)
            guard let created = try? repo.createNote(inFolder: self.defaultFolderId, title: title, document: parsedDoc) else {
                return nil
            }
            _ = try? self.crossLinkRepository.link(
                sourceKind: .mindMapNode,
                sourceId: mapDoc.id,
                sourceSubId: node.id.uuidString,
                targetKind: .note,
                targetId: created.id,
                relation: .reference
            )
            self.reloadAll()
            self.showToast("Bound topic to Note \"\(created.title)\"", icon: "link.badge.plus")
            return created.id
        }
        mindMapStore.onExportToNote = { [weak self] mapDoc, markdown in
            guard let self, let repo = self.repository else { return nil }
            let doc = self.importExportService.parseMarkdown(markdown)
            guard let created = try? repo.createNote(inFolder: self.defaultFolderId, title: mapDoc.title, document: doc) else {
                return nil
            }
            _ = try? self.crossLinkRepository.link(
                sourceKind: .mindMap,
                sourceId: mapDoc.id,
                targetKind: .note,
                targetId: created.id,
                relation: .compiledTo
            )
            self.reloadAll()
            self.showToast("Exported Mind Map to Note \"\(created.title)\"", icon: "doc.text")
            return created.id
        }
    }

    public func openStudyStudio(
        documentId: UUID? = nil,
        excerptId: UUID? = nil,
        pageIndex: Int? = nil,
        expandSidebar: Bool = true
    ) {
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        studyStore.bootstrapIfNeeded()
        if let documentId {
            studyStore.selectDocument(documentId)
        } else if let excerptId,
                  let foundDoc = (try? studyStore.repository?.fetchExcerpt(id: excerptId))?.documentId {
            studyStore.selectDocument(foundDoc)
        }
        isFocusMode = false
        performBatchedSidebarUpdate {
            activeSidebarTab = .study
            sidebarStore.centerMode = .studyStudio
            if expandSidebar {
                isSidebarPanelExpanded = true
            }
        }
        if let excerptId {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.studyStore.jumpToExcerpt(id: excerptId)
            }
        } else if let pageIndex {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.studyStore.scrollToPageAndHighlight(pageIndex: pageIndex, rect: nil)
            }
        }
    }

    public func openBlockWorkspace(
        pageId: UUID? = nil,
        databaseId: UUID? = nil,
        expandSidebar: Bool = true
    ) {
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        blockWorkspaceStore.bootstrapIfNeeded()
        if let pageId {
            blockWorkspaceStore.selectPage(pageId)
        } else if let databaseId {
            blockWorkspaceStore.selectDatabase(databaseId)
        }
        isFocusMode = false
        performBatchedSidebarUpdate {
            activeSidebarTab = .workspace
            sidebarStore.centerMode = .blockWorkspace
            if expandSidebar {
                isSidebarPanelExpanded = true
            }
        }
    }

    public func openMindMapStudio(
        documentId: UUID? = nil,
        nodeId: UUID? = nil,
        expandSidebar: Bool = true
    ) {
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        mindMapStore.bootstrapIfNeeded()
        if let documentId {
            mindMapStore.selectDocument(documentId)
        }
        if let nodeId {
            mindMapStore.selectNode(nodeId)
        }
        isFocusMode = false
        performBatchedSidebarUpdate {
            activeSidebarTab = .mindmap
            sidebarStore.centerMode = .mindmapStudio
            if expandSidebar {
                isSidebarPanelExpanded = true
            }
        }
    }

    public func generateMindMapFromNote(_ note: Note) {
        guard !note.isDeleted, isNoteUnlocked(note.id) else { return }
        flushPendingSaves(flushDrawioCanvas: false)
        let latest = self.note(for: note.id) ?? note
        mindMapStore.bootstrapIfNeeded()
        let mapDoc = mindMapStore.createMindMapFromNote(note: latest)
        _ = try? crossLinkRepository.link(
            sourceKind: .note,
            sourceId: latest.id,
            targetKind: .mindMap,
            targetId: mapDoc.id,
            relation: .compiledTo
        )
        refreshActiveNoteContext(forTargetNoteId: latest.id)
        openMindMapStudio(documentId: mapDoc.id)
        showToast("Generated Mind Map \"\(mapDoc.title)\"", icon: "arrow.triangle.branch")
    }

    public func convertNoteToBlockPage(_ note: Note) {
        guard !note.isDeleted, isNoteUnlocked(note.id) else { return }
        flushPendingSaves(flushDrawioCanvas: false)
        let latest = self.note(for: note.id) ?? note
        blockWorkspaceStore.bootstrapIfNeeded()
        let page = blockWorkspaceStore.importPageFromNote(latest, selectImmediately: true)
        refreshActiveNoteContext(forTargetNoteId: latest.id)
        openBlockWorkspace(pageId: page.id)
        showToast("Opened \"\(page.displayTitle)\" in Block Pages", icon: "square.grid.2x2")
    }

    public func sendNoteToStudyStudio(_ note: Note) {
        guard !note.isDeleted, isNoteUnlocked(note.id) else { return }
        flushPendingSaves(flushDrawioCanvas: false)
        let latest = self.note(for: note.id) ?? note
        studyStore.bootstrapIfNeeded()
        let md = importExportService.exportMarkdown(latest)
        let safeTitle = (latest.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled-Note" : latest.title)
            .replacingOccurrences(of: "/", with: "-")
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeTitle)-\(latest.id.uuidString.prefix(6)).md")
        do {
            try md.write(to: tmpURL, atomically: true, encoding: .utf8)
            var studyDoc = try studyStore.importDocument(from: tmpURL, copyToLibrary: true)
            try? FileManager.default.removeItem(at: tmpURL)
            studyDoc.linkedNoteId = latest.id
            if let saved = try? studyStore.repository?.saveDocument(studyDoc) {
                studyDoc = saved
                studyStore.reloadAll()
            }
            _ = try? crossLinkRepository.link(
                sourceKind: .note,
                sourceId: latest.id,
                targetKind: .studyDocument,
                targetId: studyDoc.id,
                relation: .compiledTo
            )
            refreshActiveNoteContext(forTargetNoteId: latest.id)
            openStudyStudio(documentId: studyDoc.id)
            showToast("Opened \"\(studyDoc.title)\" in Study Studio", icon: "book.pages")
        } catch {
            showToast("Failed to send note to Study Studio: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func openCrossLink(_ item: ResolvedCrossLinkSummary) {
        let ep = item.counterpart
        openEntityURI(AexusEntityURI(kind: ep.kind, entityId: ep.entityId, subId: ep.subId))
    }

    public func openEntityURI(_ uri: AexusEntityURI) {
        switch uri.kind {
        case .note:
            navigateToNote(id: uri.entityId)
            if let sub = uri.subId, let paraId = UUID(uuidString: sub) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                    self?.editorCommandController.scrollToParagraphId = paraId
                }
            }
        case .studyDocument:
            let excerptUUID = uri.subId.flatMap(UUID.init(uuidString:))
            openStudyStudio(documentId: uri.entityId, excerptId: excerptUUID, pageIndex: uri.pageIndex)
        case .studyExcerpt:
            openStudyStudio(documentId: nil, excerptId: uri.entityId, pageIndex: uri.pageIndex)
        case .studyFlashcard:
            studyStore.bootstrapIfNeeded()
            studyStore.rightPaneMode = .flashcardReview
            openStudyStudio()
        case .blockPage:
            openBlockWorkspace(pageId: uri.entityId)
        case .workspaceDatabase, .workspaceItem:
            openBlockWorkspace(databaseId: uri.entityId)
        case .mindMap:
            let nodeUUID = uri.subId.flatMap(UUID.init(uuidString:))
            openMindMapStudio(documentId: uri.entityId, nodeId: nodeUUID)
        case .mindMapNode:
            let nodeUUID = uri.subId.flatMap(UUID.init(uuidString:))
            openMindMapStudio(documentId: nodeUUID != nil ? uri.entityId : nil, nodeId: nodeUUID ?? uri.entityId)
        case .drawioDiagram:
            openDrawioStudio(diagramId: uri.entityId)
        }
    }

    public func selectSidebarTab(_ tab: SidebarActivityTab) {
        if sidebarStore.centerMode == .drawioStudio && tab != .drawio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        if isFocusMode {
            isFocusMode = false
            activeSidebarTab = tab
            isSidebarPanelExpanded = true
        } else if activeSidebarTab == tab && isSidebarPanelExpanded {
            if tab == .explorer && sidebarStore.centerMode != .noteEditor {
                sidebarStore.centerMode = .noteEditor
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                return
            }
            if tab == .study && sidebarStore.centerMode != .studyStudio {
                studyStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .studyStudio
                return
            }
            if tab == .workspace && sidebarStore.centerMode != .blockWorkspace {
                blockWorkspaceStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .blockWorkspace
                return
            }
            if tab == .mindmap && sidebarStore.centerMode != .mindmapStudio {
                mindMapStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .mindmapStudio
                return
            }
            if tab == .drawio && sidebarStore.centerMode != .drawioStudio {
                drawioStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .drawioStudio
                return
            }
            isSidebarPanelExpanded = false
            return
        } else {
            activeSidebarTab = tab
            isSidebarPanelExpanded = true
        }

        performBatchedSidebarUpdate {
            switch tab {
            case .study:
                studyStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .studyStudio
            case .workspace:
                blockWorkspaceStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .blockWorkspace
            case .mindmap:
                mindMapStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .mindmapStudio
            case .drawio:
                drawioStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .drawioStudio
            case .attachments:
                sidebarStore.centerMode = .noteEditor
                if viewMode != .attachments {
                    viewMode = .attachments
                }
            case .graph:
                sidebarStore.centerMode = .noteEditor
                if viewMode != .graph {
                    viewMode = .graph
                }
            case .explorer:
                sidebarStore.centerMode = .noteEditor
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                if selectedDestination == .recentlyDeleted {
                    switch explorerScope {
                    case .tree, .all:
                        selectedDestination = .allNotes
                    case .quick:
                        selectedDestination = .quickNotes
                    case .locked:
                        selectedDestination = .locked
                    }
                }
            case .search:
                sidebarStore.centerMode = .noteEditor
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                searchFocusToken = UUID()
                shouldFocusSearchField = true
            case .tagsAndSmart:
                sidebarStore.centerMode = .noteEditor
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                if case .smartFolder = selectedDestination {
                    // Keep active Smart Folder selected.
                } else {
                    selectedDestination = .allNotes
                }
                if isSearchActive {
                    clearSearch()
                }
            case .trash:
                sidebarStore.centerMode = .noteEditor
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                selectedTags.removeAll()
                selectedDestination = .recentlyDeleted
                let firstDeletedId = recentlyDeletedNotes.first?.id
                selectedNoteId = firstDeletedId
                selectedNoteIds = firstDeletedId.map { [$0] } ?? []
            }
        }
    }

    public func setExplorerScope(_ scope: ExplorerScope) {
        performBatchedSidebarUpdate {
            sidebarStore.centerMode = .noteEditor
            explorerScope = scope
            if viewMode == .attachments || viewMode == .graph {
                viewMode = .list
            }
            switch scope {
            case .tree:
                if selectedDestination == .recentlyDeleted {
                    selectedDestination = .allNotes
                }
            case .all:
                if isSearchActive {
                    clearSearch()
                }
                selectedDestination = .allNotes
            case .quick:
                if isSearchActive {
                    clearSearch()
                }
                selectedDestination = .quickNotes
            case .locked:
                if isSearchActive {
                    clearSearch()
                }
                selectedTags.removeAll()
                selectedDestination = .locked
            }
        }
    }

    public func toggleSidebarPanel() {
        columnVisibility = .all
        if isFocusMode {
            isFocusMode = false
            isSidebarPanelExpanded = true
            return
        }
        isSidebarPanelExpanded.toggle()
    }

    // MARK: - Search, View Chrome & Focus Mode

    public func focusSearch(allNotesScope: Bool = false) {
        performBatchedSidebarUpdate {
            sidebarStore.centerMode = .noteEditor
            if allNotesScope {
                searchInCurrentFolderOnly = false
                selectedDestination = .allNotes
            }
            if isFocusMode {
                isFocusMode = false
            }
            if viewMode == .attachments || viewMode == .graph {
                viewMode = .list
            }
            if columnVisibility == .detailOnly {
                columnVisibility = .all
            }
            activeSidebarTab = .search
            isSidebarPanelExpanded = true
            searchFocusToken = UUID()
            shouldFocusSearchField = true
        }
    }

    public func clearSearch() {
        searchTask?.cancel()
        searchQuery = ""
        activeSearchFilters.removeAll()
        searchResults = []
        sidebarStore.isSearchActive = false
        if !isBatchingSidebarUpdates {
            rebuildSidebarSnapshot(isSearchActiveOverride: false, searchResultsOverride: [])
        }
    }

    public func toggleSearchFilter(_ filter: SearchFilter) {
        if activeSearchFilters.contains(filter) {
            activeSearchFilters.remove(filter)
        } else {
            activeSearchFilters.insert(filter)
        }
    }

    public func toggleSidebar() {
        toggleSidebarPanel()
    }

    public func toggleInspector() {
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.isSplitStudioVisible.toggle()
            return
        }
        isInspectorVisible.toggle()
    }

    public func toggleFocusMode() {
        isFocusMode.toggle()
    }

    public func toggleFloatOnTop() {
        let isFloating = WindowManager.shared.toggleKeyWindowFloating()
        isMainWindowFloating = NSApp.mainWindow?.level == .floating
        showToast(
            isFloating ? "Window floating on top" : "Float on Top disabled",
            icon: isFloating ? "pin.fill" : "pin.slash"
        )
    }

    // MARK: - Import, Export & Backup

    public func exportNote(_ note: Note, format: NoteExportFormat) {
        guard isNoteUnlocked(note.id) else {
            showToast("Unlock note before exporting", icon: "lock.fill", isError: true)
            return
        }
        let safeTitle = note.title.isEmpty ? "Untitled" : note.title
        let defaultName = "\(safeTitle).\(format.fileExtension)"
        guard let url = WindowManager.shared.chooseSaveLocation(
            title: "Export Note as \(format.displayName)",
            defaultFilename: defaultName,
            allowedContentTypes: [format.utType]
        ) else { return }

        do {
            switch format {
            case .markdown:
                try importExportService.exportMarkdown(note).write(to: url, atomically: true, encoding: .utf8)
            case .html:
                try importExportService.exportHTML(note).write(to: url, atomically: true, encoding: .utf8)
            case .plainText:
                try importExportService.exportPlainText(note).write(to: url, atomically: true, encoding: .utf8)
            case .rtf:
                try importExportService.exportRTF(note).write(to: url, options: .atomic)
            case .pdf:
                try importExportService.exportPDF(note).write(to: url, options: .atomic)
            }
            showToast("Exported \(url.lastPathComponent)", icon: "square.and.arrow.up")
        } catch {
            showToast("Export failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func copyNoteAsMarkdown(_ note: Note) {
        guard isNoteUnlocked(note.id) else {
            showToast("Unlock note before copying", icon: "lock.fill", isError: true)
            return
        }
        let md = importExportService.exportMarkdown(note)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        showToast("Copied Markdown to clipboard", icon: "doc.on.clipboard")
    }

    public func printActiveNote(explicitNote: Note? = nil) {
        guard let target = explicitNote ?? activeNote else { return }
        guard isNoteUnlocked(target.id) else {
            showToast("Unlock note before printing", icon: "lock.fill", isError: true)
            return
        }
        WindowManager.shared.printNote(target, importExportService: importExportService)
    }

    public func exportFolderAsMarkdown(_ folder: Folder) {
        guard let destDir = WindowManager.shared.chooseDirectory(
            title: "Export \"\(folder.name)\" as Markdown",
            message: "Choose a destination folder.",
            prompt: "Export"
        ) else { return }

        let folderNotes = notes.filter { $0.folderId == folder.id && !$0.isLocked }
        do {
            let urls = try importExportService.exportFolder(folder, notes: folderNotes, to: destDir)
            showToast("Exported \(urls.count) note\(urls.count == 1 ? "" : "s") from \(folder.name)", icon: "folder.badge.gearshape")
        } catch {
            showToast("Export failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func exportAllMarkdown() {
        flushPendingSaves()
        guard let destDir = WindowManager.shared.chooseDirectory(
            title: "Export All Notes as Markdown",
            message: "Creates subfolders for each Aexus Notes folder.",
            prompt: "Export All"
        ) else { return }

        do {
            var total = 0
            for folder in folders {
                let folderNotes = notes.filter { $0.folderId == folder.id && !$0.isLocked }
                if !folderNotes.isEmpty {
                    let exported = try importExportService.exportFolder(folder, notes: folderNotes, to: destDir)
                    total += exported.count
                }
            }
            showToast("Exported \(total) note\(total == 1 ? "" : "s") to \(destDir.lastPathComponent)", icon: "square.and.arrow.up")
        } catch {
            showToast("Bulk export failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func importFiles() {
        let urls = WindowManager.shared.chooseFilesToImport()
        guard !urls.isEmpty else { return }
        let targetFolderId: UUID? = {
            if case .folder(let id) = selectedDestination { return id }
            return defaultFolderId
        }()

        var importedCount = 0
        var lastCreatedId: UUID?
        for url in urls {
            do {
                let parsed = try importExportService.importFile(at: url)
                let note = try requireRepository().createNote(inFolder: targetFolderId, title: parsed.title, document: parsed.document)
                importedCount += 1
                lastCreatedId = note.id
            } catch {
                showToast("Failed to import \(url.lastPathComponent): \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
            }
        }
        if importedCount > 0 {
            reloadAll()
            if let lastCreatedId {
                selectedNoteId = lastCreatedId
                selectedNoteIds = [lastCreatedId]
            }
            showToast("Imported \(importedCount) note\(importedCount == 1 ? "" : "s")", icon: "square.and.arrow.down")
        }
    }

    public func importFolder() {
        guard let sourceDir = WindowManager.shared.chooseDirectory(
            title: "Import Folder into Aexus Notes",
            message: "Subfolders and supported Markdown, Text, RTF, and HTML files will be imported.",
            prompt: "Import Folder"
        ) else { return }

        do {
            let result = try importExportService.importDirectory(at: sourceDir, into: try requireRepository())
            reloadAll()
            showToast(
                "Imported \(result.notesImported) note\(result.notesImported == 1 ? "" : "s") in \(result.foldersCreated) folder\(result.foldersCreated == 1 ? "" : "s")",
                icon: "folder.badge.plus"
            )
        } catch {
            showToast("Folder import failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func createBackup() {
        flushPendingSaves(flushDrawioCanvas: false)
        guard let destDir = WindowManager.shared.chooseDirectory(
            title: "Create Aexus Notes Backup",
            message: "Creates a portable .aexusbackup archive with all notes, folders, and attachments.",
            prompt: "Create Backup"
        ) else { return }

        let stamp = Self.backupTimestampFormatter.string(from: Date())
        let targetURL = destDir.appendingPathComponent("AexusNotes-\(stamp).aexusbackup", isDirectory: true)
        drawioStore.canvasController.flushSnapshotNow { [weak self] in
            guard let self else { return }
            do {
                let bundle = try self.backupManager.exportBackup(from: try self.requireRepository(), to: targetURL)
                self.showToast("Backup created: \(bundle.lastPathComponent)", icon: "externaldrive.badge.checkmark")
            } catch {
                self.showToast("Backup failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
            }
        }
    }

    public func restoreBackup() {
        guard let bundleURL = WindowManager.shared.chooseBackupToRestore() else { return }
        flushPendingSaves(flushDrawioCanvas: false)
        do {
            let repo = try requireRepository()
            try backupManager.restoreBackup(from: bundleURL, into: repo)
            unlockedNoteCache.removeAll()
            sessionMasterPassword = nil
            var restoredSettings = (try? repo.loadSettings()) ?? AppSettings()
            if restoredSettings.newNoteStartsWith == .title {
                restoredSettings.newNoteStartsWith = .body
                try? repo.saveSettings(restoredSettings)
            }
            settings = restoredSettings
            sidebarStore.zoomScale = settings.clampedZoomScale
            reloadAll()
            workspaceStore.reloadAll()
            studyStore.reloadAll()
            blockWorkspaceStore.reloadAll()
            mindMapStore.reloadDocuments()
            drawioStore.resetAfterBackupRestore(isDark: preferredColorScheme == .dark)
            selectedDestination = .allNotes
            selectedNoteId = displayedNotes.first?.id
            showToast("Restored backup from \(bundleURL.lastPathComponent)", icon: "arrow.clockwise.circle.fill")
        } catch {
            showToast("Restore failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    // MARK: - Native ⌘⌫ Command-Delete & Display / Per-Selection Text Zoom (⌘+ / ⌘- / ⌘0)

    /// Returns the active editable `AppleNotesTextView` ONLY when the user currently has a non-empty text selection.
    private func activeEditableTextViewWithSelection() -> AppleNotesTextView? {
        guard let tv = NSApp.keyWindow?.firstResponder as? AppleNotesTextView,
              tv.isEditable,
              tv.selectedRange().length > 0 else {
            return nil
        }
        return tv
    }

    public var canHandleCommandDelete: Bool {
        if let drawio = AexusDrawioWKWebView.focusedController {
            return !AexusDrawioWKWebView.isResponderComposingMarkedText && drawio.selectionCount > 0
        }
        if sidebarStore.centerMode != .noteEditor {
            return false
        }
        if shouldRouteZoomToDiagramCanvas {
            return selectedNoteId != nil || !notes.isEmpty
        }
        if sidebarStore.centerMode == .noteEditor && !effectiveActionNoteIds().isEmpty {
            return true
        }
        if case .folder(let folderId) = sidebarStore.selectedDestination,
           foldersById[folderId] != nil,
           folderId != defaultFolderId {
            return true
        }
        return false
    }

    public func handleCommandDelete() {
        if let drawio = AexusDrawioWKWebView.focusedController {
            guard !AexusDrawioWKWebView.isResponderComposingMarkedText else { return }
            drawio.performCommand("deleteOrDeleteLine")
            return
        }
        if sidebarStore.centerMode != .noteEditor {
            return
        }
        if shouldRouteZoomToDiagramCanvas {
            NotificationCenter.default.post(name: .aexusDiagramDeleteCommand, object: nil)
            return
        }
        if sidebarStore.centerMode == .noteEditor && !effectiveActionNoteIds().isEmpty {
            deleteSelectedNotes()
            return
        }
        if case .folder(let folderId) = sidebarStore.selectedDestination,
           foldersById[folderId] != nil,
           folderId != defaultFolderId {
            deleteFolder(id: folderId)
        }
    }

    private var shouldRouteZoomToDiagramCanvas: Bool {
        guard sidebarStore.centerMode == .noteEditor && sidebarStore.viewMode == .graph else {
            return false
        }
        // Only route to the main window's diagram when a Quick/Detached note window isn't key.
        if let keyWindow = NSApp.keyWindow {
            if keyWindow.identifier?.rawValue == "aexus.secondaryNoteWindow"
                || keyWindow.title.hasPrefix("Quick Note")
                || keyWindow.title != "Aexus Notes" {
                return false
            }
        }
        return true
    }

    public func zoomIn() {
        // When text is selected inside any note editor, ⌘+ enlarges ONLY the selected text!
        if let tv = activeEditableTextViewWithSelection() {
            if let newPt = tv.adjustSelectionFontSize(delta: AppleNotesTextView.selectionFontSizeStep) {
                showToast("Text Size \(Int(newPt.rounded())) pt", icon: "textformat.size.larger")
            } else {
                showToast("Maximum Text Size", icon: "textformat.size.larger")
            }
            return
        }
        if let drawio = AexusDrawioWKWebView.focusedController {
            drawio.performCommand("zoomIn")
            return
        }
        if sidebarStore.centerMode == .studyStudio {
            studyStore.readerController.zoomIn()
            return
        }
        if sidebarStore.centerMode == .mindmapStudio {
            mindMapStore.zoomBy(factor: 1.15)
            return
        }
        if shouldRouteZoomToDiagramCanvas {
            NotificationCenter.default.post(
                name: .aexusDiagramZoomCommand,
                object: DiagramZoomCommand.zoomIn.rawValue
            )
            return
        }
        let current = settings.clampedZoomScale
        var proposed = AppSettings.clampedZoomScale(current + AppSettings.zoomStep)
        if current < 1.0 && proposed > 1.0 {
            proposed = 1.0
        }
        guard proposed != current else {
            showToast("Maximum Zoom (\(settings.zoomPercentage)%)", icon: "plus.magnifyingglass")
            return
        }
        settings.zoomScale = proposed
        sidebarStore.zoomScale = proposed
        try? repository?.saveSettings(settings)
        let pct = Int((proposed * 100.0).rounded())
        if pct == 100 {
            showToast("Actual Size (100%)", icon: "magnifyingglass")
        } else {
            showToast("Zoom \(pct)% (⌘0 to reset)", icon: "plus.magnifyingglass")
        }
    }

    public func zoomOut() {
        // When text is selected inside any note editor, ⌘- shrinks ONLY the selected text!
        if let tv = activeEditableTextViewWithSelection() {
            if let newPt = tv.adjustSelectionFontSize(delta: -AppleNotesTextView.selectionFontSizeStep) {
                showToast("Text Size \(Int(newPt.rounded())) pt", icon: "textformat.size.smaller")
            } else {
                showToast("Minimum Text Size", icon: "textformat.size.smaller")
            }
            return
        }
        if let drawio = AexusDrawioWKWebView.focusedController {
            drawio.performCommand("zoomOut")
            return
        }
        if sidebarStore.centerMode == .studyStudio {
            studyStore.readerController.zoomOut()
            return
        }
        if sidebarStore.centerMode == .mindmapStudio {
            mindMapStore.zoomBy(factor: 1.0 / 1.15)
            return
        }
        if shouldRouteZoomToDiagramCanvas {
            NotificationCenter.default.post(
                name: .aexusDiagramZoomCommand,
                object: DiagramZoomCommand.zoomOut.rawValue
            )
            return
        }
        let current = settings.clampedZoomScale
        var proposed = AppSettings.clampedZoomScale(current - AppSettings.zoomStep)
        if current > 1.0 && proposed < 1.0 {
            proposed = 1.0
        }
        guard proposed != current else {
            showToast("Minimum Zoom (\(settings.zoomPercentage)%)", icon: "minus.magnifyingglass")
            return
        }
        settings.zoomScale = proposed
        sidebarStore.zoomScale = proposed
        try? repository?.saveSettings(settings)
        let pct = Int((proposed * 100.0).rounded())
        if pct == 100 {
            showToast("Actual Size (100%)", icon: "magnifyingglass")
        } else {
            showToast("Zoom \(pct)% (⌘0 to reset)", icon: "minus.magnifyingglass")
        }
    }

    public func resetZoom() {
        // When selected text has a custom font size delta, ⌘0 resets that selection back to default first!
        if let tv = activeEditableTextViewWithSelection(),
           tv.adjustSelectionFontSize(delta: 0, reset: true) != nil {
            showToast("Reset Selected Text Size", icon: "textformat.size")
            return
        }
        if let drawio = AexusDrawioWKWebView.focusedController {
            drawio.performCommand("resetZoom")
            return
        }
        if sidebarStore.centerMode == .studyStudio {
            studyStore.readerController.resetZoom()
            return
        }
        if sidebarStore.centerMode == .mindmapStudio {
            mindMapStore.resetZoom()
            return
        }
        if shouldRouteZoomToDiagramCanvas {
            NotificationCenter.default.post(
                name: .aexusDiagramZoomCommand,
                object: DiagramZoomCommand.reset.rawValue
            )
            return
        }
        settings.zoomScale = 1.0
        sidebarStore.zoomScale = 1.0
        try? repository?.saveSettings(settings)
        showToast("Actual Size (100%)", icon: "magnifyingglass")
    }

    // MARK: - Toast HUD

    public func showToast(_ message: String, icon: String = "checkmark.circle.fill", isError: Bool = false) {
        toastDismissTask?.cancel()
        toastItem = ToastItem(message: message, icon: icon, isError: isError)
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.toastItem = nil
            }
        }
    }

    private static let backupTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd-HHmm"
        return df
    }()

    // MARK: - Native Draw.io Studio & 1:1 Node-Note Organic Fusion Helpers

    public func resolvedCreationFolderId() -> UUID? {
        if case .folder(let folderId) = selectedDestination, foldersById[folderId] != nil {
            return folderId
        }
        return defaultFolderId
    }

    public func openDrawioStudio(
        diagramId: UUID? = nil,
        pageId: String? = nil,
        cellId: String? = nil,
        spotlightNoteId: UUID? = nil
    ) {
        flushPendingSaves()
        if isFocusMode {
            isFocusMode = false
        }
        drawioStore.bootstrapIfNeeded()
        sidebarStore.activeSidebarTab = .drawio
        sidebarStore.centerMode = .drawioStudio
        sidebarStore.isSidebarPanelExpanded = true

        let targetDiagramId = diagramId ?? drawioStore.activeDiagram?.id
        if let targetDiagramId {
            let spotlight: DrawioSpotlightTarget?
            if pageId != nil || cellId != nil || spotlightNoteId != nil {
                spotlight = DrawioSpotlightTarget(
                    diagramId: targetDiagramId,
                    pageId: pageId,
                    cellId: cellId,
                    noteId: spotlightNoteId
                )
            } else {
                spotlight = nil
            }
            let isDark = preferredColorScheme == .dark
                || (preferredColorScheme == nil && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            drawioStore.selectDiagram(id: targetDiagramId, isDark: isDark, spotlight: spotlight)
        }
    }

    @discardableResult
    public func createNoteWithExplicitId(
        id: UUID,
        title: String,
        bodyText: String = "",
        inFolder explicitFolderId: UUID? = nil
    ) -> UUID? {
        guard let repository else { return nil }
        let folderId = explicitFolderId ?? resolvedCreationFolderId() ?? (try? repository.defaultNotesFolder().id)
        guard let resolvedFolder = folderId else { return nil }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = trimmedTitle.isEmpty ? "Untitled Node" : trimmedTitle
        var paragraphs: [RichParagraph] = [
            RichParagraph(style: settings.newNoteStartsWith, runs: [TextRun(text: effectiveTitle)])
        ]
        let trimmedBody = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBody.isEmpty {
            for line in trimmedBody.components(separatedBy: .newlines) {
                paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: line)]))
            }
        } else {
            paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")]))
        }

        let doc = NoteDocument(
            schemaVersion: NoteDocument.currentSchemaVersion,
            segments: [.richText(id: UUID(), paragraphs: paragraphs)]
        )
        let now = Date()
        let note = Note(
            id: id,
            folderId: resolvedFolder,
            title: effectiveTitle,
            document: doc,
            createdAt: now,
            updatedAt: now
        )
        guard let saved = try? repository.saveNote(note, preserveUpdatedAt: true) else {
            return nil
        }
        return saved.id
    }

    @discardableResult
    public func createSynthesisNote(document: NoteDocument, inFolder explicitFolderId: UUID? = nil) -> Note? {
        flushPendingSaves()
        let targetFolder = explicitFolderId ?? resolvedCreationFolderId()
        guard let created = try? requireRepository().createNote(
            inFolder: targetFolder,
            document: document,
            isPinned: false,
            isQuickNote: false
        ) else {
            return nil
        }
        reloadAll()
        return created
    }

    public func connectNotesSilently(sourceId: UUID, targetId: UUID) {
        guard sourceId != targetId,
              let sourceNote = note(for: sourceId),
              let targetNote = note(for: targetId),
              !sourceNote.isDeleted,
              !targetNote.isDeleted,
              isNoteUnlocked(sourceId) else {
            return
        }
        if allLinks.contains(where: { $0.sourceNoteId == sourceId && $0.targetNoteId == targetId }) {
            return
        }
        let targetTitle = targetNote.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled Note"
            : targetNote.title
        let currentDoc = liveDraftDocuments[sourceId] ?? sourceNote.document
        let updatedDoc = LinkAndTagParser.addingNoteLink(
            to: currentDoc,
            targetId: targetId,
            targetTitle: targetTitle
        )
        guard updatedDoc != currentDoc else { return }
        updateNoteDocument(noteId: sourceId, document: updatedDoc)
        commitDocumentSave(noteId: sourceId)
    }

    public func disconnectNotesSilently(sourceId: UUID, targetId: UUID) {
        guard sourceId != targetId,
              let sourceNote = note(for: sourceId),
              !sourceNote.isDeleted,
              isNoteUnlocked(sourceId) else {
            return
        }
        guard allLinks.contains(where: { $0.sourceNoteId == sourceId && $0.targetNoteId == targetId }) else {
            return
        }
        let targetTitle = note(for: targetId)?.title ?? ""
        let currentDoc = liveDraftDocuments[sourceId] ?? sourceNote.document
        let updatedDoc = LinkAndTagParser.removingNoteLink(
            from: currentDoc,
            targetId: targetId,
            targetTitle: targetTitle
        )
        guard updatedDoc != currentDoc else { return }
        updateNoteDocument(noteId: sourceId, document: updatedDoc)
        commitDocumentSave(noteId: sourceId)
    }

    public func softDeleteNoteSilently(noteId: UUID) {
        try? repository?.softDeleteNote(id: noteId)
        unlockedNoteCache.removeValue(forKey: noteId)
    }

    public func restoreNoteSilently(noteId: UUID) {
        try? repository?.restoreNote(id: noteId)
    }

    public func insertInlineDrawioBlock(
        into noteId: UUID,
        diagramId: UUID? = nil,
        commandController: EditorCommandController? = nil
    ) {
        guard let targetNote = note(for: noteId), !targetNote.isDeleted, isNoteUnlocked(noteId) else { return }
        drawioStore.bootstrapIfNeeded()
        let resolvedDiagId = diagramId
            ?? drawioStore.activeDiagram?.id
            ?? drawioStore.diagrams.first?.id
            ?? drawioStore.createBlankDiagram(title: "\(targetNote.title.isEmpty ? "Note" : targetNote.title) Diagram")?.id
        guard let finalDiagramId = resolvedDiagId else { return }

        var doc = liveDraftDocuments[noteId] ?? targetNote.document
        let diagTitle = drawioStore.diagrams.first(where: { $0.id == finalDiagramId })?.title
        let block = DocumentSegment.drawioDiagram(id: UUID(), diagramId: finalDiagramId, caption: diagTitle)

        let activeController = commandController ?? editorCommandController
        if let targetSegId = activeController.activeSegmentId,
           let segIdx = doc.segments.firstIndex(where: { $0.id == targetSegId }),
           case .richText(let existingId, let paragraphs) = doc.segments[segIdx] {
            let splitIndex = activeController.activeParagraphIndex ?? max(0, paragraphs.count - 1)
            let clamped = min(max(0, splitIndex), max(0, paragraphs.count - 1))
            let before = paragraphs.isEmpty ? [] : Array(paragraphs.prefix(clamped + 1))
            let after = (clamped + 1 < paragraphs.count) ? Array(paragraphs.suffix(from: clamped + 1)) : []
            var replacement: [DocumentSegment] = []
            if !before.isEmpty {
                replacement.append(.richText(id: existingId, paragraphs: before))
            }
            replacement.append(block)
            if !after.isEmpty {
                replacement.append(.richText(id: UUID(), paragraphs: after))
            } else {
                replacement.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
            }
            doc.segments.replaceSubrange(segIdx...segIdx, with: replacement)
        } else {
            doc.segments.append(block)
            doc.segments.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])]))
        }

        updateNoteDocument(noteId: noteId, document: doc)
        commitDocumentSave(noteId: noteId)
        if sidebarStore.selectedNoteId == noteId {
            objectWillChange.send()
        }
    }
}
