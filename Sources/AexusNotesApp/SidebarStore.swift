import Foundation
import SwiftUI
import AexusCore
import AexusGraph

// MARK: - Lightweight Immutable Sidebar Value Models

/// Value-type tag count entry used by `SidebarSnapshot` and `Equatable` tag rows.
public struct TagCountItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { tag }
    public let tag: String
    public let count: Int

    public init(tag: String, count: Int) {
        self.tag = tag
        self.count = count
    }
}

/// Precomputed per-note in-page task completion summary for Explorer rows.
public struct NoteTaskSummary: Equatable, Hashable, Sendable {
    public let completed: Int
    public let total: Int
    public let hasOverdue: Bool

    public var incomplete: Int { max(0, total - completed) }

    public init(completed: Int, total: Int, hasOverdue: Bool) {
        self.completed = completed
        self.total = total
        self.hasOverdue = hasOverdue
    }
}

/// Lightweight, AST-free row representation of a `Note` for zero-cost SwiftUI `Equatable` diffing.
public struct NoteRowModel: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let folderId: UUID
    public let title: String
    public let snippet: String
    public let updatedAt: Date
    public let createdAt: Date
    public let formattedCompactDate: String
    public let isPinned: Bool
    public let isLocked: Bool
    public let isRedactedLocked: Bool
    public let isQuickNote: Bool
    public let isDeleted: Bool
    public let deletedAt: Date?
    public let hasChecklist: Bool
    public let hasTables: Bool
    public let hasSketches: Bool
    public let hasAttachments: Bool
    public let hasAudio: Bool
    public let thumbnailAttachmentId: UUID?
    public let folderName: String
    public let folderColorHex: String?
    public let tags: [String]
    public let hasLinks: Bool
    public let hasMath: Bool
    public let sortOrder: Int

    public init(
        id: UUID,
        folderId: UUID,
        title: String,
        snippet: String,
        updatedAt: Date,
        createdAt: Date,
        formattedCompactDate: String,
        isPinned: Bool,
        isLocked: Bool,
        isRedactedLocked: Bool,
        isQuickNote: Bool,
        isDeleted: Bool,
        deletedAt: Date?,
        hasChecklist: Bool,
        hasTables: Bool,
        hasSketches: Bool,
        hasAttachments: Bool,
        hasAudio: Bool,
        thumbnailAttachmentId: UUID?,
        folderName: String,
        folderColorHex: String?,
        tags: [String],
        hasLinks: Bool = false,
        hasMath: Bool = false,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.folderId = folderId
        self.title = title
        self.snippet = snippet
        self.updatedAt = updatedAt
        self.createdAt = createdAt
        self.formattedCompactDate = formattedCompactDate
        self.isPinned = isPinned
        self.isLocked = isLocked
        self.isRedactedLocked = isRedactedLocked
        self.isQuickNote = isQuickNote
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.hasChecklist = hasChecklist
        self.hasTables = hasTables
        self.hasSketches = hasSketches
        self.hasAttachments = hasAttachments
        self.hasAudio = hasAudio
        self.thumbnailAttachmentId = thumbnailAttachmentId
        self.folderName = folderName
        self.folderColorHex = folderColorHex
        self.tags = tags
        self.hasLinks = hasLinks
        self.hasMath = hasMath
        self.sortOrder = sortOrder
    }
}

/// Lightweight folder row representation for virtualized Explorer tree rendering.
public struct FolderRowModel: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let parentId: UUID?
    public let name: String
    public let icon: String
    public let colorHex: String?
    public let resolvedColorHex: String
    public let noteCount: Int
    public let hasChildren: Bool
    public let isDefault: Bool
    public let sortOrder: Int
    public let createdAt: Date

    public init(
        id: UUID,
        parentId: UUID?,
        name: String,
        icon: String,
        colorHex: String?,
        resolvedColorHex: String,
        noteCount: Int,
        hasChildren: Bool,
        isDefault: Bool,
        sortOrder: Int,
        createdAt: Date
    ) {
        self.id = id
        self.parentId = parentId
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.resolvedColorHex = resolvedColorHex
        self.noteCount = noteCount
        self.hasChildren = hasChildren
        self.isDefault = isDefault
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

/// Pre-evaluated Smart Folder row representation (avoids running `SmartFolderEvaluator` inside view `body`).
public struct SmartFolderRowModel: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let smartFolder: SmartFolder
    public let matchCount: Int
    public let ruleSummary: String

    public init(
        id: UUID,
        smartFolder: SmartFolder,
        matchCount: Int,
        ruleSummary: String
    ) {
        self.id = id
        self.smartFolder = smartFolder
        self.matchCount = matchCount
        self.ruleSummary = ruleSummary
    }
}

/// Precomputed attachments sidebar counts and byte sizes strictly over visible (active, unlocked) notes.
public struct AttachmentsSidebarSnapshot: Equatable, Sendable {
    public let visibleAttachments: [Attachment]
    public let totalCount: Int
    public let totalBytes: Int64
    public let countByKind: [AttachmentKind: Int]
    public let bytesByKind: [AttachmentKind: Int64]

    public static let empty = AttachmentsSidebarSnapshot(
        visibleAttachments: [],
        totalCount: 0,
        totalBytes: 0,
        countByKind: [:],
        bytesByKind: [:]
    )

    public init(
        visibleAttachments: [Attachment],
        totalCount: Int,
        totalBytes: Int64,
        countByKind: [AttachmentKind: Int],
        bytesByKind: [AttachmentKind: Int64]
    ) {
        self.visibleAttachments = visibleAttachments
        self.totalCount = totalCount
        self.totalBytes = totalBytes
        self.countByKind = countByKind
        self.bytesByKind = bytesByKind
    }

    public func count(for kind: AttachmentKind?) -> Int {
        guard let kind else { return totalCount }
        return countByKind[kind, default: 0]
    }

    public func bytes(for kind: AttachmentKind?) -> Int64 {
        guard let kind else { return totalBytes }
        return bytesByKind[kind, default: 0]
    }
}

/// Top connected note hub item for `GraphSidebarPanel`.
public struct GraphHubItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let folderColorHex: String
    public let degree: Int
    public let isPinned: Bool

    public init(
        id: UUID,
        title: String,
        folderColorHex: String,
        degree: Int,
        isPinned: Bool
    ) {
        self.id = id
        self.title = title
        self.folderColorHex = folderColorHex
        self.degree = degree
        self.isPinned = isPinned
    }
}

/// Unlinked / orphan note item for `GraphSidebarPanel`.
public struct GraphOrphanItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let folderColorHex: String
    public let updatedAt: Date

    public init(
        id: UUID,
        title: String,
        folderColorHex: String,
        updatedAt: Date
    ) {
        self.id = id
        self.title = title
        self.folderColorHex = folderColorHex
        self.updatedAt = updatedAt
    }
}

/// Folder color legend row for `GraphSidebarPanel`.
public struct GraphFolderLegendItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let colorHex: String
    public let noteCount: Int

    public init(
        id: UUID,
        name: String,
        colorHex: String,
        noteCount: Int
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.noteCount = noteCount
    }
}

/// Precomputed knowledge graph sidebar metrics (zero graph computation in view `body`).
public struct GraphSidebarSnapshot: Equatable, Sendable {
    public let totalNotes: Int
    public let totalLinks: Int
    public let connectedNotes: Int
    public let hubs: [GraphHubItem]
    public let orphans: [GraphOrphanItem]
    public let legend: [GraphFolderLegendItem]

    public static let empty = GraphSidebarSnapshot(
        totalNotes: 0,
        totalLinks: 0,
        connectedNotes: 0,
        hubs: [],
        orphans: [],
        legend: []
    )

    public init(
        totalNotes: Int,
        totalLinks: Int,
        connectedNotes: Int,
        hubs: [GraphHubItem],
        orphans: [GraphOrphanItem],
        legend: [GraphFolderLegendItem]
    ) {
        self.totalNotes = totalNotes
        self.totalLinks = totalLinks
        self.connectedNotes = connectedNotes
        self.hubs = hubs
        self.orphans = orphans
        self.legend = legend
    }
}

/// Immutable, precomputed snapshot of all sidebar state built in a single O(N log N) pass.
public struct SidebarSnapshot: Equatable, Sendable {
    public let folders: [Folder]
    public let foldersById: [UUID: Folder]
    public let folderRowsById: [UUID: FolderRowModel]
    public let childFoldersByParent: [UUID?: [FolderRowModel]]
    public let directNotesByFolder: [UUID: [NoteRowModel]]
    public let pinnedNotes: [NoteRowModel]
    public let displayedNotes: [NoteRowModel]
    public let displayedFullNotes: [Note]
    public let displayedFullNotesAreComplete: Bool

    /// Nil distinguishes unloaded bodies from a completely hydrated empty list.
    public var completeDisplayedFullNotes: [Note]? {
        displayedFullNotesAreComplete ? displayedFullNotes : nil
    }

    public let trashNotes: [NoteRowModel]
    public let smartFolderRows: [SmartFolderRowModel]
    public let tagCounts: [TagCountItem]
    public let taskCategories: [TaskCategory]
    public let taskStatsByNoteId: [UUID: NoteTaskSummary]
    public let incompleteTaskCountByCategoryId: [UUID: Int]
    public let quickNotesCount: Int
    public let lockedNotesCount: Int
    public let totalActiveNotesCount: Int
    public let attachments: AttachmentsSidebarSnapshot
    public let graph: GraphSidebarSnapshot
    public let accentHex: String
    public let defaultFolderId: UUID?

    public static let empty = SidebarSnapshot(
        folders: [],
        foldersById: [:],
        folderRowsById: [:],
        childFoldersByParent: [:],
        directNotesByFolder: [:],
        pinnedNotes: [],
        displayedNotes: [],
        displayedFullNotes: [],
        trashNotes: [],
        smartFolderRows: [],
        tagCounts: [],
        taskCategories: [],
        taskStatsByNoteId: [:],
        incompleteTaskCountByCategoryId: [:],
        quickNotesCount: 0,
        lockedNotesCount: 0,
        totalActiveNotesCount: 0,
        attachments: .empty,
        graph: .empty,
        accentHex: AppleNotesTheme.defaultAccentHex,
        defaultFolderId: nil
    )

    public init(
        folders: [Folder],
        foldersById: [UUID: Folder],
        folderRowsById: [UUID: FolderRowModel],
        childFoldersByParent: [UUID?: [FolderRowModel]],
        directNotesByFolder: [UUID: [NoteRowModel]],
        pinnedNotes: [NoteRowModel],
        displayedNotes: [NoteRowModel],
        displayedFullNotes: [Note],
        trashNotes: [NoteRowModel],
        smartFolderRows: [SmartFolderRowModel],
        tagCounts: [TagCountItem],
        taskCategories: [TaskCategory] = [],
        taskStatsByNoteId: [UUID: NoteTaskSummary] = [:],
        incompleteTaskCountByCategoryId: [UUID: Int] = [:],
        quickNotesCount: Int,
        lockedNotesCount: Int,
        totalActiveNotesCount: Int,
        attachments: AttachmentsSidebarSnapshot,
        graph: GraphSidebarSnapshot,
        accentHex: String,
        defaultFolderId: UUID?,
        displayedFullNotesAreComplete: Bool = true
    ) {
        self.folders = folders
        self.foldersById = foldersById
        self.folderRowsById = folderRowsById
        self.childFoldersByParent = childFoldersByParent
        self.directNotesByFolder = directNotesByFolder
        self.pinnedNotes = pinnedNotes
        self.displayedNotes = displayedNotes
        self.displayedFullNotes = displayedFullNotes
        self.displayedFullNotesAreComplete = displayedFullNotesAreComplete
        self.trashNotes = trashNotes
        self.smartFolderRows = smartFolderRows
        self.tagCounts = tagCounts
        self.taskCategories = taskCategories
        self.taskStatsByNoteId = taskStatsByNoteId
        self.incompleteTaskCountByCategoryId = incompleteTaskCountByCategoryId
        self.quickNotesCount = quickNotesCount
        self.lockedNotesCount = lockedNotesCount
        self.totalActiveNotesCount = totalActiveNotesCount
        self.attachments = attachments
        self.graph = graph
        self.accentHex = accentHex
        self.defaultFolderId = defaultFolderId
    }
}

// MARK: - SidebarStore (Decoupled Sidebar Observable State)

/// Sub-mode inside the unified Pad studio (`.mindmap` Mind Map, `.diagram` Node Flow, `.topology` Note Topology).
public enum VisualCanvasSubMode: String, CaseIterable, Identifiable, Sendable {
    case mindmap
    case diagram
    case topology

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mindmap: return L10n.t("思维导图", "Mind Map")
        case .diagram: return L10n.t("节点流图", "Node Flow")
        case .topology: return L10n.t("笔记拓扑", "Note Topology")
        }
    }

    public var systemImage: String {
        switch self {
        case .mindmap: return "arrow.triangle.branch"
        case .diagram: return "flowchart"
        case .topology: return "point.3.connected.trianglepath.dotted"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .mindmap: return "⌘8"
        case .diagram: return "⌘5"
        case .topology: return "⌘4"
        }
    }
}

/// Active center workspace mode controlling which primary studio occupies the main canvas.
public enum WorkspaceCenterMode: String, Hashable, Sendable {
    case noteEditor
    case databaseStudio
    case drawioStudio
    case studyStudio
    case blockWorkspace
    case mindmapStudio
    case topologyStudio
}

/// Dedicated observable store for all sidebar & workspace navigation chrome.
/// Isolates sidebar rendering from live editor keystroke updates and broad `AppState` mutations.
@MainActor
public final class SidebarStore: ObservableObject {
    @Published public var snapshot: SidebarSnapshot = .empty
    @Published public var activeSidebarTab: SidebarActivityTab = .explorer
    @Published public var centerMode: WorkspaceCenterMode = .noteEditor
    @Published public var visualCanvasSubMode: VisualCanvasSubMode = .mindmap
    @Published public var isSidebarPanelExpanded: Bool = true
    @Published public var explorerScope: ExplorerScope = .tree
    @Published public var isSplitNotesListVisible: Bool = false
    @Published public var selectedDestination: SidebarDestination = .allNotes
    @Published public var selectedNoteId: UUID? = nil
    @Published public var selectedNoteIds: Set<UUID> = []
    @Published public var selectedTags: Set<String> = []
    @Published public var searchQuery: String = ""
    @Published public var activeSearchFilters: Set<SearchFilter> = []
    @Published public var searchInCurrentFolderOnly: Bool = false
    @Published public var searchResults: [SearchResult] = []
    @Published public var isSearchActive: Bool = false
    @Published public var searchFocusToken: UUID = UUID()
    @Published public var shouldFocusSearchField: Bool = false
    @Published public var isGlobalSearchPresented: Bool = false
    @Published public var selectedAttachmentKindFilter: AttachmentKind? = nil
    @Published var attachmentBrowserSelection: UUID?
    @Published var attachmentBrowserQuery = ""
    @Published var recentlyDeletedKind: PageTreeKind?
    @Published var recentlyDeletedPageCount = 0
    @Published public var isTemplatePickerPresented: Bool = false
    @Published public var isOnboardingPresented: Bool = false
    @Published public var isShortcutCheatSheetPresented: Bool = false
    @Published public var canNavigateBack: Bool = false
    @Published public var canNavigateForward: Bool = false
    @Published public var activeReturnTarget: NavigationReturnTarget? = nil
    @Published public var activeDiagramReturnTarget: DiagramReturnTarget? = nil
    @Published public var returnHopsSinceDiagram: Int = 0
    @Published public var groupByDate: Bool = true
    @Published public var activeSortOption: NoteSortOption = .dateEdited
    @Published public var viewMode: WorkspaceViewMode = .list
    @Published public var zoomScale: CGFloat = 1.0
    @Published public var highlightedGraphFolderId: UUID? = nil
    @Published public var isVisualCanvasDSLPaneVisible: Bool = false

    /// Active `PageLibrarySidebarPanel` command-delete hooks for `⌘⌫` (supports Notes, Notion pages, Folders, and auto-advance).
    public var canHandlePageLibraryCommandDelete: (() -> Bool)? = nil
    public var pageLibraryCommandDeleteHandler: (() -> Bool)? = nil
    /// Requests the active sidebar tree to focus, scroll to, and begin inline renaming the given newly created folder.
    @Published public var pendingFolderRenameId: UUID? = nil

    private let smartFolderCache = SidebarSmartFolderCache()

    /// Clamped UI chrome scale for sidebar & list typography/icons so rows scale harmoniously across 80%–150%.
    public var uiZoomScale: CGFloat {
        min(1.50, max(0.80, AppSettings.clampedZoomScale(zoomScale)))
    }

    public init() {}

    // MARK: - Theme Helpers

    public var accentColor: Color {
        Color(hex: snapshot.accentHex)
    }

    public var accessibleAccentColor: Color {
        AppleNotesTheme.accessibleAccentText(for: snapshot.accentHex)
    }

    public var accentForegroundColor: Color {
        AppleNotesTheme.contrastingForeground(forAccentHex: snapshot.accentHex)
    }

    public var accentSecondaryForegroundColor: Color {
        AppleNotesTheme.contrastingSecondaryForeground(forAccentHex: snapshot.accentHex)
    }

    public var currentDestinationTitle: String {
        if isSearchActive {
            return L10n.t("搜索结果", "Search Results")
        }
        switch selectedDestination {
        case .allNotes:
            return L10n.t("全部笔记", "All Notes")
        case .quickNotes:
            return L10n.t("快速笔记", "Quick Notes")
        case .locked:
            return L10n.t("已锁定", "Locked")
        case .folder(let id):
            return snapshot.foldersById[id]?.name ?? L10n.t("文件夹", "Folder")
        case .smartFolder(let id):
            return snapshot.smartFolderRows.first(where: { $0.id == id })?.smartFolder.name ?? L10n.t("智能文件夹", "Smart Folder")
        case .taskCategory(let id):
            return snapshot.taskCategories.first(where: { $0.id == id })?.name ?? L10n.t("分类", "Category")
        case .recentlyDeleted:
            return L10n.t("最近删除", "Recently Deleted")
        }
    }

    public var searchResultsByNoteId: [UUID: SearchResult] {
        Dictionary(uniqueKeysWithValues: searchResults.map { ($0.note.id, $0) })
    }

    func evaluateStableSmartFolders(
        _ folders: [SmartFolder], notes: [Note], attachments: [Attachment]
    ) -> [UUID: [Note]] {
        smartFolderCache.evaluate(folders, notes: notes, attachments: attachments)
    }

    static func usesCurrentTime(_ folder: SmartFolder) -> Bool {
        SidebarSmartFolderCache.usesCurrentTime(folder)
    }

    // MARK: - Pure O(N log N) Snapshot Builder

    public static func buildSnapshot(
        folders: [Folder],
        notes: [Note],
        recentlyDeletedNotes: [Note],
        smartFolders: [SmartFolder],
        allAttachments: [Attachment],
        allLinks: [NoteLink],
        tagCounts: [(tag: String, count: Int)],
        taskCategories: [TaskCategory] = [],
        indexedTasks: [IndexedNoteTask] = [],
        unlockedNoteIds: Set<UUID>,
        selectedDestination: SidebarDestination,
        selectedTags: Set<String>,
        isSearchActive: Bool,
        searchResults: [SearchResult],
        defaultSort: NoteSortOption,
        sortDirection: SortDirection,
        accentHex: String,
        defaultFolderId: UUID?,
        stableRuleMatches: [UUID: [Note]] = [:],
        includeGraphMetrics: Bool = true,
        reusedGraphSnapshot: GraphSidebarSnapshot? = nil
    ) -> SidebarSnapshot {
        SidebarSnapshotBuilder.buildSnapshot(
            folders: folders,
            notes: notes,
            recentlyDeletedNotes: recentlyDeletedNotes,
            smartFolders: smartFolders,
            allAttachments: allAttachments,
            allLinks: allLinks,
            tagCounts: tagCounts,
            taskCategories: taskCategories,
            indexedTasks: indexedTasks,
            unlockedNoteIds: unlockedNoteIds,
            selectedDestination: selectedDestination,
            selectedTags: selectedTags,
            isSearchActive: isSearchActive,
            searchResults: searchResults,
            defaultSort: defaultSort,
            sortDirection: sortDirection,
            accentHex: accentHex,
            defaultFolderId: defaultFolderId,
            stableRuleMatches: stableRuleMatches,
            includeGraphMetrics: includeGraphMetrics,
            reusedGraphSnapshot: reusedGraphSnapshot
        )
    }

    /// Builds rows without loading bodies. Smart-folder indices address the original summary array.
    /// Supply complete ordered bodies only when a body consumer has explicitly hydrated them.
    public static func buildSnapshot(
        folders: [Folder],
        noteSummaries: [AexusCore.NoteSummary],
        recentlyDeletedNoteSummaries: [AexusCore.NoteSummary],
        smartFolders: [SmartFolder],
        matchingIndicesBySmartFolder: [UUID: [Int]],
        allAttachments: [Attachment],
        tagCounts: [(tag: String, count: Int)],
        taskCategories: [TaskCategory] = [],
        indexedTasks: [IndexedNoteTask] = [],
        unlockedNoteIds: Set<UUID>,
        selectedDestination: SidebarDestination,
        selectedTags: Set<String>,
        isSearchActive: Bool,
        searchSummaries: [AexusCore.NoteSummary],
        defaultSort: NoteSortOption,
        sortDirection: SortDirection,
        accentHex: String,
        defaultFolderId: UUID?,
        graphSnapshot: GraphSidebarSnapshot,
        fullDisplayedNotes: [Note]? = nil
    ) throws -> SidebarSnapshot {
        try SidebarSnapshotBuilder.buildSnapshot(
            folders: folders,
            noteSummaries: noteSummaries,
            recentlyDeletedNoteSummaries: recentlyDeletedNoteSummaries,
            smartFolders: smartFolders,
            matchingIndicesBySmartFolder: matchingIndicesBySmartFolder,
            allAttachments: allAttachments,
            tagCounts: tagCounts,
            taskCategories: taskCategories,
            indexedTasks: indexedTasks,
            unlockedNoteIds: unlockedNoteIds,
            selectedDestination: selectedDestination,
            selectedTags: selectedTags,
            isSearchActive: isSearchActive,
            searchSummaries: searchSummaries,
            defaultSort: defaultSort,
            sortDirection: sortDirection,
            accentHex: accentHex,
            defaultFolderId: defaultFolderId,
            graphSnapshot: graphSnapshot,
            fullDisplayedNotes: fullDisplayedNotes
        )
    }

    /// Sidebar degree, hub, orphan, and folder metrics require metadata and links only.
    public static func buildGraphSnapshot(
        noteSummaries: [AexusCore.NoteSummary],
        folders: [Folder],
        allLinks: [NoteLink]
    ) -> GraphSidebarSnapshot {
        SidebarSnapshotBuilder.buildGraphSnapshot(
            noteSummaries: noteSummaries,
            folders: folders,
            allLinks: allLinks
        )
    }

    // MARK: - Pure Sorting, Formatting & Graph Helpers

    public static func sortNotes(
        _ items: [Note],
        by sortOpt: NoteSortOption,
        ascending: Bool,
        pinnedFirst: Bool
    ) -> [Note] {
        sortOpt.sortNotes(items, ascending: ascending, pinnedFirst: pinnedFirst)
    }

    // MARK: - Cached Date Formatters (Never Instantiated in Row `body`)

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let monthDayFormatterEN: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM d"
        return df
    }()

    private static let shortYearFormatterEN: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM d, yy"
        return df
    }()

    private static let monthDayFormatterZH: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans_CN")
        df.dateFormat = "M月d日"
        return df
    }()

    private static let shortYearFormatterZH: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans_CN")
        df.dateFormat = "yy/M/d"
        return df
    }()

    /// Adjacent sorted notes often share a display date. Scope reuse to one snapshot
    /// so language, day boundaries and calendar changes are picked up on its next build.
    static func makeSnapshotDateFormatter(calendar: Calendar, now: Date) -> (Date) -> String {
        let year = calendar.component(.year, from: now)
        let today = calendar.dateInterval(of: .day, for: now)
        let monthDay = L10n.isEnglish ? monthDayFormatterEN : monthDayFormatterZH
        let shortYear = L10n.isEnglish ? shortYearFormatterEN : shortYearFormatterZH
        var lastInterval: DateInterval?
        var lastLabel = ""
        return { date in
            if let interval = lastInterval, date >= interval.start && date < interval.end {
                return lastLabel
            }
            let isToday = today.map { date >= $0.start && date < $0.end } ?? calendar.isDateInToday(date)
            let formatter = isToday ? timeFormatter
                : (calendar.component(.year, from: date) == year ? monthDay : shortYear)
            lastLabel = formatter.string(from: date)
            lastInterval = formatter.timeZone == calendar.timeZone
                ? calendar.dateInterval(of: isToday ? .minute : .day, for: date) : nil
            return lastLabel
        }
    }

    public static func compactDateString(
        for date: Date,
        calendar: Calendar = .current,
        currentYear: Int? = nil
    ) -> String {
        if calendar.isDateInToday(date) {
            return timeFormatter.string(from: date)
        }
        let isEn = L10n.isEnglish
        let targetYear = currentYear ?? calendar.component(.year, from: Date())
        if calendar.component(.year, from: date) == targetYear {
            return (isEn ? monthDayFormatterEN : monthDayFormatterZH).string(from: date)
        }
        return (isEn ? shortYearFormatterEN : shortYearFormatterZH).string(from: date)
    }
}

// MARK: - EditorStatsStore (Keystroke-Isolated Bottom Strip State)

/// Lightweight observable store updated at 80ms debounce during typing so live word/char/tag
/// counts re-render ONLY the bottom status strip instead of `MainWorkspaceView` or sidebars.
@MainActor
public final class EditorStatsStore: ObservableObject {
    @Published public var wordCount: Int = 0
    @Published public var characterCount: Int = 0
    @Published public var tags: [String] = []
    @Published public var backlinksCount: Int = 0
    @Published public var outgoingLinksCount: Int = 0
    @Published public var updatedAt: Date = Date()
    @Published public var createdAt: Date = Date()

    public init() {}

    public func update(
        wordCount: Int,
        characterCount: Int,
        tags: [String],
        backlinksCount: Int,
        outgoingLinksCount: Int,
        updatedAt: Date,
        createdAt: Date
    ) {
        if self.wordCount != wordCount { self.wordCount = wordCount }
        if self.characterCount != characterCount { self.characterCount = characterCount }
        if self.tags != tags { self.tags = tags }
        if self.backlinksCount != backlinksCount { self.backlinksCount = backlinksCount }
        if self.outgoingLinksCount != outgoingLinksCount { self.outgoingLinksCount = outgoingLinksCount }
        if self.updatedAt != updatedAt { self.updatedAt = updatedAt }
        if self.createdAt != createdAt { self.createdAt = createdAt }
    }
}
