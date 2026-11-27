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
        defaultFolderId: UUID?
    ) {
        self.folders = folders
        self.foldersById = foldersById
        self.folderRowsById = folderRowsById
        self.childFoldersByParent = childFoldersByParent
        self.directNotesByFolder = directNotesByFolder
        self.pinnedNotes = pinnedNotes
        self.displayedNotes = displayedNotes
        self.displayedFullNotes = displayedFullNotes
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

/// Active center workspace mode controlling whether the Note Editor, Database Studio, or Draw.io Studio occupies the main canvas.
public enum WorkspaceCenterMode: String, Hashable, Sendable {
    case noteEditor
    case databaseStudio
    case drawioStudio
    case studyStudio
    case blockWorkspace
    case mindmapStudio
}

/// Dedicated observable store for all sidebar & workspace navigation chrome.
/// Isolates sidebar rendering from live editor keystroke updates and broad `AppState` mutations.
@MainActor
public final class SidebarStore: ObservableObject {
    @Published public var snapshot: SidebarSnapshot = .empty
    @Published public var activeSidebarTab: SidebarActivityTab = .explorer
    @Published public var centerMode: WorkspaceCenterMode = .noteEditor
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
    @Published public var selectedAttachmentKindFilter: AttachmentKind? = nil
    @Published public var isTemplatePickerPresented: Bool = false
    @Published public var isQuickSwitcherPresented: Bool = false
    @Published public var canNavigateBack: Bool = false
    @Published public var canNavigateForward: Bool = false
    @Published public var groupByDate: Bool = true
    @Published public var activeSortOption: NoteSortOption = .dateEdited
    @Published public var viewMode: WorkspaceViewMode = .list
    @Published public var zoomScale: CGFloat = 1.0

    /// Clamped UI chrome scale for sidebar & list typography/icons so rows scale harmoniously and never shrink below 100%.
    public var uiZoomScale: CGFloat {
        min(1.80, max(1.00, AppSettings.clampedZoomScale(zoomScale)))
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
            return "Search Results"
        }
        switch selectedDestination {
        case .allNotes:
            return "All Notes"
        case .quickNotes:
            return "Quick Notes"
        case .locked:
            return "Locked"
        case .folder(let id):
            return snapshot.foldersById[id]?.name ?? "Folder"
        case .smartFolder(let id):
            return snapshot.smartFolderRows.first(where: { $0.id == id })?.smartFolder.name ?? "Smart Folder"
        case .taskCategory(let id):
            return snapshot.taskCategories.first(where: { $0.id == id })?.name ?? "Category"
        case .recentlyDeleted:
            return "Recently Deleted"
        }
    }

    public var searchResultsByNoteId: [UUID: SearchResult] {
        Dictionary(uniqueKeysWithValues: searchResults.map { ($0.note.id, $0) })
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
        defaultFolderId: UUID?
    ) -> SidebarSnapshot {
        let now = Date()
        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: now)
        let ascending = sortDirection == .ascending

        // 1. Folder lookups & parent-child groupings (single pass)
        var foldersById: [UUID: Folder] = [:]
        foldersById.reserveCapacity(folders.count)
        var rawChildrenByParent: [UUID?: [Folder]] = [:]
        var resolvedFolderColorById: [UUID: String] = [:]
        resolvedFolderColorById.reserveCapacity(folders.count)

        for folder in folders {
            foldersById[folder.id] = folder
            rawChildrenByParent[folder.parentId, default: []].append(folder)
            resolvedFolderColorById[folder.id] = GraphTheme.resolvedFolderColorHex(
                folderId: folder.id,
                explicitHex: folder.colorHex
            )
        }

        // 2. Single pass over active + deleted notes for ownership & folder counts
        var activeNotes: [Note] = []
        activeNotes.reserveCapacity(notes.count)
        var unlockedActiveNotes: [Note] = []
        unlockedActiveNotes.reserveCapacity(notes.count)
        var noteCountByFolder: [UUID: Int] = [:]
        var unlockedCountByFolder: [UUID: Int] = [:]
        var rawNotesByFolder: [UUID: [Note]] = [:]
        var pinnedFullNotes: [Note] = []
        var quickNotesCount = 0
        var lockedNotesCount = 0
        var visibleOwnerIds: Set<UUID> = []
        visibleOwnerIds.reserveCapacity(notes.count)

        for note in notes where !note.isDeleted {
            activeNotes.append(note)
            noteCountByFolder[note.folderId, default: 0] += 1
            rawNotesByFolder[note.folderId, default: []].append(note)
            if note.isQuickNote { quickNotesCount += 1 }
            if note.isLocked {
                lockedNotesCount += 1
            } else {
                unlockedActiveNotes.append(note)
                unlockedCountByFolder[note.folderId, default: 0] += 1
                visibleOwnerIds.insert(note.id)
            }
            if note.isPinned {
                pinnedFullNotes.append(note)
            }
        }

        // 3. Single pass over attachments for visible breakdown & audio note flags
        var visibleAttachments: [Attachment] = []
        visibleAttachments.reserveCapacity(allAttachments.count)
        var totalVisibleBytes: Int64 = 0
        var countByKind: [AttachmentKind: Int] = [:]
        var bytesByKind: [AttachmentKind: Int64] = [:]
        var audioNoteIds: Set<UUID> = []

        for attachment in allAttachments {
            guard visibleOwnerIds.contains(attachment.noteId) else { continue }
            visibleAttachments.append(attachment)
            let clampedBytes = max(0, attachment.byteSize)
            totalVisibleBytes += clampedBytes
            countByKind[attachment.kind, default: 0] += 1
            bytesByKind[attachment.kind, default: 0] += clampedBytes
            if attachment.kind == .audio {
                audioNoteIds.insert(attachment.noteId)
            }
        }

        let attachmentsSnapshot = AttachmentsSidebarSnapshot(
            visibleAttachments: visibleAttachments,
            totalCount: visibleAttachments.count,
            totalBytes: totalVisibleBytes,
            countByKind: countByKind,
            bytesByKind: bytesByKind
        )

        // 4. Build FolderRowModel lookups & sorted child lists
        var folderRowsById: [UUID: FolderRowModel] = [:]
        folderRowsById.reserveCapacity(folders.count)
        var childFoldersByParent: [UUID?: [FolderRowModel]] = [:]

        for (parentId, rawChildren) in rawChildrenByParent {
            let sortedChildren = rawChildren.sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
            let rowModels = sortedChildren.map { folder -> FolderRowModel in
                let row = FolderRowModel(
                    id: folder.id,
                    parentId: folder.parentId,
                    name: folder.name,
                    icon: folder.icon,
                    colorHex: folder.colorHex,
                    resolvedColorHex: resolvedFolderColorById[folder.id] ?? AppleNotesTheme.defaultAccentHex,
                    noteCount: noteCountByFolder[folder.id, default: 0],
                    hasChildren: !(rawChildrenByParent[folder.id]?.isEmpty ?? true),
                    isDefault: folder.id == defaultFolderId,
                    sortOrder: folder.sortOrder,
                    createdAt: folder.createdAt
                )
                folderRowsById[folder.id] = row
                return row
            }
            childFoldersByParent[parentId] = rowModels
        }

        // Helper to build immutable NoteRowModel with cached compact date
        func makeNoteRow(_ note: Note, referenceDate: Date? = nil) -> NoteRowModel {
            let folder = foldersById[note.folderId]
            let isRedacted = note.isLocked && !unlockedNoteIds.contains(note.id)
            let dateToFormat = referenceDate ?? note.updatedAt
            return NoteRowModel(
                id: note.id,
                folderId: note.folderId,
                title: note.title,
                snippet: note.isLocked ? "" : note.snippet,
                updatedAt: note.updatedAt,
                createdAt: note.createdAt,
                formattedCompactDate: Self.compactDateString(
                    for: dateToFormat,
                    calendar: calendar,
                    currentYear: currentYear
                ),
                isPinned: note.isPinned,
                isLocked: note.isLocked,
                isRedactedLocked: isRedacted,
                isQuickNote: note.isQuickNote,
                isDeleted: note.isDeleted,
                deletedAt: note.deletedAt,
                hasChecklist: note.isLocked ? false : note.hasChecklist,
                hasTables: note.isLocked ? false : note.hasTables,
                hasSketches: note.isLocked ? false : note.hasSketches,
                hasAttachments: note.isLocked ? false : note.hasAttachments,
                hasAudio: note.isLocked ? false : audioNoteIds.contains(note.id),
                thumbnailAttachmentId: note.isLocked ? nil : note.thumbnailAttachmentId,
                folderName: folder?.name ?? "Notes",
                folderColorHex: folder?.colorHex,
                tags: note.isLocked ? [] : note.tags,
                hasLinks: note.isLocked ? false : note.hasLinks,
                hasMath: note.isLocked ? false : note.hasMath,
                sortOrder: note.sortOrder
            )
        }

        // 5. Build sorted direct notes per folder
        var directNotesByFolder: [UUID: [NoteRowModel]] = [:]
        directNotesByFolder.reserveCapacity(rawNotesByFolder.count)
        for (folderId, folderNotes) in rawNotesByFolder {
            let sortOpt = foldersById[folderId]?.sortPreference ?? defaultSort
            let sorted = Self.sortNotes(
                folderNotes,
                by: sortOpt,
                ascending: ascending,
                pinnedFirst: sortOpt != .manual
            )
            directNotesByFolder[folderId] = sorted.map { note in
                let refDate = sortOpt == .dateCreated ? note.createdAt : note.updatedAt
                return makeNoteRow(note, referenceDate: refDate)
            }
        }

        // 6. Build sorted pinned notes
        let sortedPinned = Self.sortNotes(pinnedFullNotes, by: defaultSort, ascending: ascending, pinnedFirst: false)
        let pinnedRows = sortedPinned.map { note in
            let refDate = defaultSort == .dateCreated ? note.createdAt : note.updatedAt
            return makeNoteRow(note, referenceDate: refDate)
        }

        // 7. Build trash rows
        let sortedTrash = recentlyDeletedNotes.sorted { lhs, rhs in
            let lhsDate = lhs.deletedAt ?? lhs.updatedAt
            let rhsDate = rhs.deletedAt ?? rhs.updatedAt
            return lhsDate > rhsDate
        }
        let trashRows = sortedTrash.map { note in
            makeNoteRow(note, referenceDate: note.deletedAt ?? note.updatedAt)
        }

        // 8. Evaluate Smart Folders once
        var evaluatedSmartFolderNotes: [UUID: [Note]] = [:]
        evaluatedSmartFolderNotes.reserveCapacity(smartFolders.count)
        let smartFolderRows: [SmartFolderRowModel] = smartFolders.map { sf in
            let matched = SmartFolderEvaluator.evaluate(sf, notes: activeNotes, attachments: allAttachments)
            evaluatedSmartFolderNotes[sf.id] = matched
            return SmartFolderRowModel(
                id: sf.id,
                smartFolder: sf,
                matchCount: matched.count,
                ruleSummary: Self.makeRuleSummary(for: sf)
            )
        }

        // 8b. Precompute per-note task summaries & per-category incomplete counts
        let startOfToday = calendar.startOfDay(for: now)
        var taskTotalsByNote: [UUID: (completed: Int, total: Int, hasOverdue: Bool)] = [:]
        var incompleteCountByCategory: [UUID: Int] = [:]
        var noteIdsByCategory: [UUID: Set<UUID>] = [:]

        for task in indexedTasks {
            var entry = taskTotalsByNote[task.noteId] ?? (completed: 0, total: 0, hasOverdue: false)
            entry.total += 1
            if task.isChecked {
                entry.completed += 1
            } else if let due = task.dueDate {
                let overdue = task.hasTime ? (due < now) : (due < startOfToday)
                if overdue {
                    entry.hasOverdue = true
                }
            }
            taskTotalsByNote[task.noteId] = entry

            if let catId = task.categoryId {
                noteIdsByCategory[catId, default: []].insert(task.noteId)
                if !task.isChecked {
                    incompleteCountByCategory[catId, default: 0] += 1
                }
            }
        }
        let taskStatsByNoteId = taskTotalsByNote.mapValues {
            NoteTaskSummary(completed: $0.completed, total: $0.total, hasOverdue: $0.hasOverdue)
        }

        // 9. Compute displayedFullNotes & displayedNotes for current destination/search/tags
        var baseDisplayed: [Note]
        if isSearchActive {
            baseDisplayed = searchResults.map(\.note)
        } else {
            switch selectedDestination {
            case .allNotes:
                baseDisplayed = activeNotes
            case .quickNotes:
                baseDisplayed = activeNotes.filter(\.isQuickNote)
            case .locked:
                baseDisplayed = activeNotes.filter(\.isLocked)
            case .folder(let folderId):
                baseDisplayed = rawNotesByFolder[folderId] ?? []
            case .smartFolder(let smartFolderId):
                baseDisplayed = evaluatedSmartFolderNotes[smartFolderId] ?? []
            case .taskCategory(let categoryId):
                let matchingNoteIds = noteIdsByCategory[categoryId] ?? []
                baseDisplayed = activeNotes.filter { matchingNoteIds.contains($0.id) }
            case .recentlyDeleted:
                baseDisplayed = recentlyDeletedNotes
            }
        }

        if !selectedTags.isEmpty {
            let needles = selectedTags.map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased()
            }
            baseDisplayed = baseDisplayed.filter { note in
                guard !note.isLocked else { return false }
                return needles.allSatisfy { needle in
                    note.tags.contains { tag in
                        let lower = tag.lowercased()
                        return lower == needle || lower.hasPrefix(needle + "/")
                    }
                }
            }
        }

        let activeSortOpt: NoteSortOption = {
            if case .folder(let folderId) = selectedDestination,
               let pref = foldersById[folderId]?.sortPreference {
                return pref
            }
            return defaultSort
        }()

        let displayedFullNotes: [Note]
        if isSearchActive {
            displayedFullNotes = baseDisplayed
        } else {
            let isDeletedView = selectedDestination == .recentlyDeleted
            displayedFullNotes = Self.sortNotes(
                baseDisplayed,
                by: activeSortOpt,
                ascending: ascending,
                pinnedFirst: !isDeletedView && activeSortOpt != .manual
            )
        }

        let displayedRowModels = displayedFullNotes.map { note in
            let refDate = activeSortOpt == .dateCreated ? note.createdAt : note.updatedAt
            return makeNoteRow(note, referenceDate: refDate)
        }

        // 10. Tag count value models
        let tagItems = tagCounts.map { TagCountItem(tag: $0.tag, count: $0.count) }

        // 11. Knowledge Graph sidebar metrics (single O(N + E) pass over unlocked active notes)
        let graphSnapshot = Self.buildGraphSnapshot(
            unlockedActiveNotes: unlockedActiveNotes,
            folders: folders,
            allLinks: allLinks,
            resolvedFolderColorById: resolvedFolderColorById,
            unlockedCountByFolder: unlockedCountByFolder
        )

        return SidebarSnapshot(
            folders: folders,
            foldersById: foldersById,
            folderRowsById: folderRowsById,
            childFoldersByParent: childFoldersByParent,
            directNotesByFolder: directNotesByFolder,
            pinnedNotes: pinnedRows,
            displayedNotes: displayedRowModels,
            displayedFullNotes: displayedFullNotes,
            trashNotes: trashRows,
            smartFolderRows: smartFolderRows,
            tagCounts: tagItems,
            taskCategories: taskCategories,
            taskStatsByNoteId: taskStatsByNoteId,
            incompleteTaskCountByCategoryId: incompleteCountByCategory,
            quickNotesCount: quickNotesCount,
            lockedNotesCount: lockedNotesCount,
            totalActiveNotesCount: activeNotes.count,
            attachments: attachmentsSnapshot,
            graph: graphSnapshot,
            accentHex: accentHex,
            defaultFolderId: defaultFolderId
        )
    }

    // MARK: - Pure Sorting, Formatting & Graph Helpers

    public static func sortNotes(
        _ items: [Note],
        by sortOpt: NoteSortOption,
        ascending: Bool,
        pinnedFirst: Bool
    ) -> [Note] {
        items.sorted { lhs, rhs in
            if pinnedFirst && lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            switch sortOpt {
            case .manual:
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            case .dateEdited:
                return ascending ? lhs.updatedAt < rhs.updatedAt : lhs.updatedAt > rhs.updatedAt
            case .dateCreated:
                return ascending ? lhs.createdAt < rhs.createdAt : lhs.createdAt > rhs.createdAt
            case .title:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp == .orderedSame {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            }
        }
    }

    private static func makeRuleSummary(for folder: SmartFolder) -> String {
        let count = folder.rules.count
        if count == 0 {
            return "All notes"
        }
        let ruleWord = count == 1 ? "rule" : "rules"
        let modeLabel = folder.matchMode == .all ? "Match All" : "Match Any"
        return "\(count) \(ruleWord) · \(modeLabel)"
    }

    private static func buildGraphSnapshot(
        unlockedActiveNotes: [Note],
        folders: [Folder],
        allLinks: [NoteLink],
        resolvedFolderColorById: [UUID: String],
        unlockedCountByFolder: [UUID: Int]
    ) -> GraphSidebarSnapshot {
        let validIds = Set(unlockedActiveNotes.map(\.id))
        var seenEdges: Set<String> = []
        var degreeByNoteId: [UUID: Int] = [:]

        for link in allLinks {
            guard link.sourceNoteId != link.targetNoteId,
                  validIds.contains(link.sourceNoteId),
                  validIds.contains(link.targetNoteId) else {
                continue
            }
            let edgeKey = "\(link.sourceNoteId.uuidString)->\(link.targetNoteId.uuidString)"
            if seenEdges.insert(edgeKey).inserted {
                degreeByNoteId[link.sourceNoteId, default: 0] += 1
                degreeByNoteId[link.targetNoteId, default: 0] += 1
            }
        }

        var hubCandidates: [(note: Note, degree: Int)] = []
        var orphanCandidates: [Note] = []
        var connectedCount = 0

        for note in unlockedActiveNotes {
            let deg = degreeByNoteId[note.id, default: 0]
            if deg > 0 {
                connectedCount += 1
                hubCandidates.append((note, deg))
            } else {
                orphanCandidates.append(note)
            }
        }

        hubCandidates.sort { lhs, rhs in
            if lhs.degree != rhs.degree { return lhs.degree > rhs.degree }
            if lhs.note.isPinned != rhs.note.isPinned { return lhs.note.isPinned }
            return lhs.note.updatedAt > rhs.note.updatedAt
        }

        let hubs: [GraphHubItem] = hubCandidates.prefix(6).map { entry in
            GraphHubItem(
                id: entry.note.id,
                title: entry.note.title.isEmpty ? "New Note" : entry.note.title,
                folderColorHex: resolvedFolderColorById[entry.note.folderId] ?? GraphTheme.accentYellowHex,
                degree: entry.degree,
                isPinned: entry.note.isPinned
            )
        }

        orphanCandidates.sort { $0.updatedAt > $1.updatedAt }
        let orphans: [GraphOrphanItem] = orphanCandidates.map { note in
            GraphOrphanItem(
                id: note.id,
                title: note.title.isEmpty ? "New Note" : note.title,
                folderColorHex: resolvedFolderColorById[note.folderId] ?? GraphTheme.accentYellowHex,
                updatedAt: note.updatedAt
            )
        }

        let legend: [GraphFolderLegendItem] = folders.map { folder in
            GraphFolderLegendItem(
                id: folder.id,
                name: folder.name,
                colorHex: resolvedFolderColorById[folder.id] ?? GraphTheme.accentYellowHex,
                noteCount: unlockedCountByFolder[folder.id, default: 0]
            )
        }

        return GraphSidebarSnapshot(
            totalNotes: unlockedActiveNotes.count,
            totalLinks: seenEdges.count,
            connectedNotes: connectedCount,
            hubs: hubs,
            orphans: orphans,
            legend: legend
        )
    }

    // MARK: - Cached Date Formatters (Never Instantiated in Row `body`)

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let monthDayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    private static let shortYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d, yy"
        return df
    }()

    public static func compactDateString(
        for date: Date,
        calendar: Calendar = .current,
        currentYear: Int? = nil
    ) -> String {
        if calendar.isDateInToday(date) {
            return timeFormatter.string(from: date)
        }
        let targetYear = currentYear ?? calendar.component(.year, from: Date())
        if calendar.component(.year, from: date) == targetYear {
            return monthDayFormatter.string(from: date)
        }
        return shortYearFormatter.string(from: date)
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
