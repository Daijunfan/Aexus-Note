import Foundation
import AexusCore
import AexusGraph

private protocol SidebarSnapshotMetadata {
    var id: UUID { get }
    var folderId: UUID { get }
    var title: String { get }
    var snippet: String { get }
    var updatedAt: Date { get }
    var createdAt: Date { get }
    var isPinned: Bool { get }
    var isLocked: Bool { get }
    var isQuickNote: Bool { get }
    var isDeleted: Bool { get }
    var deletedAt: Date? { get }
    var hasChecklist: Bool { get }
    var hasTables: Bool { get }
    var hasSketches: Bool { get }
    var hasAttachments: Bool { get }
    var thumbnailAttachmentId: UUID? { get }
    var tags: [String] { get }
    var hasLinks: Bool { get }
    var hasMath: Bool { get }
    var sortOrder: Int { get }
}

extension Note: SidebarSnapshotMetadata {}
extension AexusCore.NoteSummary: SidebarSnapshotMetadata {}

/// Shares metadata-only sidebar projection between full notes and repository summaries.
@MainActor
enum SidebarSnapshotBuilder {
    private enum BuildError: Error {
        case missingSmartFolderMatches(UUID)
        case invalidSmartFolderIndex(UUID, Int)
        case incompleteDisplayedNotes
    }

    static func buildSnapshot(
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
        makeSnapshot(
            folders: folders,
            notes: notes,
            recentlyDeletedNotes: recentlyDeletedNotes,
            smartFolders: smartFolders,
            allAttachments: allAttachments,
            tagCounts: tagCounts,
            taskCategories: taskCategories,
            indexedTasks: indexedTasks,
            unlockedNoteIds: unlockedNoteIds,
            selectedDestination: selectedDestination,
            selectedTags: selectedTags,
            isSearchActive: isSearchActive,
            searchNotes: isSearchActive ? searchResults.map(\.note) : [],
            defaultSort: defaultSort,
            sortDirection: sortDirection,
            accentHex: accentHex,
            defaultFolderId: defaultFolderId,
            smartFolderMatches: { _, folder, activeNotes in
                stableRuleMatches[folder.id]
                    ?? SmartFolderEvaluator.evaluate(folder, notes: activeNotes, attachments: allAttachments)
            },
            graphMetrics: {
                guard includeGraphMetrics else { return reusedGraphSnapshot ?? .empty }
                return buildGraphSnapshot(notes: notes, folders: folders, allLinks: allLinks)
            },
            fullNotes: { $0 }
        )
    }

    static func buildSnapshot(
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
        let matches: [[AexusCore.NoteSummary]] = try smartFolders.map { folder in
            guard let indices = matchingIndicesBySmartFolder[folder.id] else {
                throw BuildError.missingSmartFolderMatches(folder.id)
            }
            return try indices.map { index in
                guard noteSummaries.indices.contains(index) else {
                    throw BuildError.invalidSmartFolderIndex(folder.id, index)
                }
                return noteSummaries[index]
            }
        }

        return try makeSnapshot(
            folders: folders,
            notes: noteSummaries,
            recentlyDeletedNotes: recentlyDeletedNoteSummaries,
            smartFolders: smartFolders,
            allAttachments: allAttachments,
            tagCounts: tagCounts,
            taskCategories: taskCategories,
            indexedTasks: indexedTasks,
            unlockedNoteIds: unlockedNoteIds,
            selectedDestination: selectedDestination,
            selectedTags: selectedTags,
            isSearchActive: isSearchActive,
            searchNotes: searchSummaries,
            defaultSort: defaultSort,
            sortDirection: sortDirection,
            accentHex: accentHex,
            defaultFolderId: defaultFolderId,
            smartFolderMatches: { index, _, _ in matches[index] },
            graphMetrics: { graphSnapshot },
            fullNotes: { displayedSummaries in
                guard let fullDisplayedNotes else { return nil }
                guard fullDisplayedNotes.count == displayedSummaries.count,
                      zip(fullDisplayedNotes, displayedSummaries).allSatisfy({ $0.0.id == $0.1.id }) else {
                    throw BuildError.incompleteDisplayedNotes
                }
                return fullDisplayedNotes
            }
        )
    }

    static func buildGraphSnapshot(
        noteSummaries: [AexusCore.NoteSummary],
        folders: [Folder],
        allLinks: [NoteLink]
    ) -> GraphSidebarSnapshot {
        buildGraphSnapshot(notes: noteSummaries, folders: folders, allLinks: allLinks)
    }

    private static func buildGraphSnapshot<Item: SidebarSnapshotMetadata>(
        notes: [Item], folders: [Folder], allLinks: [NoteLink]
    ) -> GraphSidebarSnapshot {
        let unlockedNotes = notes.filter { !$0.isDeleted && !$0.isLocked }
        var folderColors: [UUID: String] = [:]
        var folderCounts: [UUID: Int] = [:]
        for folder in folders {
            folderColors[folder.id] = GraphTheme.resolvedFolderColorHex(
                folderId: folder.id, explicitHex: folder.colorHex
            )
        }
        for note in unlockedNotes {
            folderCounts[note.folderId, default: 0] += 1
        }
        return makeGraphSnapshot(
            unlockedActiveNotes: unlockedNotes,
            folders: folders,
            allLinks: allLinks,
            resolvedFolderColorById: folderColors,
            unlockedCountByFolder: folderCounts
        )
    }

    private static func makeSnapshot<Item: SidebarSnapshotMetadata>(
        folders: [Folder],
        notes: [Item],
        recentlyDeletedNotes: [Item],
        smartFolders: [SmartFolder],
        allAttachments: [Attachment],
        tagCounts: [(tag: String, count: Int)],
        taskCategories: [TaskCategory],
        indexedTasks: [IndexedNoteTask],
        unlockedNoteIds: Set<UUID>,
        selectedDestination: SidebarDestination,
        selectedTags: Set<String>,
        isSearchActive: Bool,
        searchNotes: [Item],
        defaultSort: NoteSortOption,
        sortDirection: SortDirection,
        accentHex: String,
        defaultFolderId: UUID?,
        smartFolderMatches: (Int, SmartFolder, [Item]) -> [Item],
        graphMetrics: () -> GraphSidebarSnapshot,
        fullNotes: ([Item]) throws -> [Note]?
    ) rethrows -> SidebarSnapshot {
        let now = Date()
        let calendar = Calendar.current
        let compactDate = SidebarStore.makeSnapshotDateFormatter(calendar: calendar, now: now)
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
        var activeNotes: [Item] = []
        activeNotes.reserveCapacity(notes.count)
        var noteCountByFolder: [UUID: Int] = [:]
        var rawNotesByFolder: [UUID: [Item]] = [:]
        var pinnedFullNotes: [Item] = []
        var quickNotesCount = 0
        var lockedNotesCount = 0
        var visibleOwnerIds: Set<UUID> = []
        if !allAttachments.isEmpty { visibleOwnerIds.reserveCapacity(notes.count) }

        for note in notes where !note.isDeleted {
            activeNotes.append(note)
            noteCountByFolder[note.folderId, default: 0] += 1
            rawNotesByFolder[note.folderId, default: []].append(note)
            if note.isQuickNote { quickNotesCount += 1 }
            if note.isLocked {
                lockedNotesCount += 1
            } else if !allAttachments.isEmpty {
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
        func makeNoteRow(_ note: Item, referenceDate: Date? = nil) -> NoteRowModel {
            let folder = foldersById[note.folderId]
            let isRedacted = note.isLocked && !unlockedNoteIds.contains(note.id)
            let dateToFormat = referenceDate ?? note.updatedAt
            return NoteRowModel(
                id: note.id,
                folderId: note.folderId,
                title: LaTeXDisplayFormatter.formatForDisplay(note.title),
                snippet: note.isLocked ? "" : LaTeXDisplayFormatter.formatForDisplay(note.snippet),
                updatedAt: note.updatedAt,
                createdAt: note.createdAt,
                formattedCompactDate: compactDate(dateToFormat),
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
                folderName: folder?.name ?? L10n.t("笔记", "Notes"),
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
        var displayedFolder: (items: [Item], rows: [NoteRowModel])?
        for (folderId, folderNotes) in rawNotesByFolder {
            let sortOpt = foldersById[folderId]?.sortPreference ?? defaultSort
            let sorted = Self.sortNotes(
                folderNotes,
                by: sortOpt,
                ascending: ascending,
                pinnedFirst: sortOpt != .manual
            )
            let rows = sorted.map { note in
                let refDate = sortOpt == .dateCreated ? note.createdAt : note.updatedAt
                return makeNoteRow(note, referenceDate: refDate)
            }
            directNotesByFolder[folderId] = rows
            // A sole folder contains every active note in the original traversal order.
            let sameAllNotesOrder = selectedDestination == .allNotes && rawNotesByFolder.count == 1 && sortOpt == defaultSort
            if !isSearchActive, selectedTags.isEmpty, selectedDestination == .folder(folderId) || sameAllNotesOrder {
                displayedFolder = (sorted, rows)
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
        var evaluatedSmartFolderNotes: [UUID: [Item]] = [:]
        evaluatedSmartFolderNotes.reserveCapacity(smartFolders.count)
        let smartFolderRows: [SmartFolderRowModel] = smartFolders.enumerated().map { index, sf in
            let matched = smartFolderMatches(index, sf, activeNotes)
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

        // 9. Compute displayedItems & displayedNotes for current destination/search/tags
        var baseDisplayed: [Item]
        if isSearchActive {
            baseDisplayed = searchNotes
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

        let displayedItems: [Item]
        if let displayedFolder {
            displayedItems = displayedFolder.items
        } else if isSearchActive {
            displayedItems = baseDisplayed
        } else {
            let isDeletedView = selectedDestination == .recentlyDeleted
            displayedItems = Self.sortNotes(
                baseDisplayed,
                by: activeSortOpt,
                ascending: ascending,
                pinnedFirst: !isDeletedView && activeSortOpt != .manual
            )
        }

        let displayedRowModels = displayedFolder?.rows ?? displayedItems.map { note in
            let refDate = activeSortOpt == .dateCreated ? note.createdAt : note.updatedAt
            return makeNoteRow(note, referenceDate: refDate)
        }

        // 10. Tag count value models
        let tagItems = tagCounts.map { TagCountItem(tag: $0.tag, count: $0.count) }

        let displayedFullNotes = try fullNotes(displayedItems)

        return SidebarSnapshot(
            folders: folders,
            foldersById: foldersById,
            folderRowsById: folderRowsById,
            childFoldersByParent: childFoldersByParent,
            directNotesByFolder: directNotesByFolder,
            pinnedNotes: pinnedRows,
            displayedNotes: displayedRowModels,
            displayedFullNotes: displayedFullNotes ?? [],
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
            graph: graphMetrics(),
            accentHex: accentHex,
            defaultFolderId: defaultFolderId,
            displayedFullNotesAreComplete: displayedFullNotes != nil
        )
    }

    /// Matches NoteSortOption.sortNotes, including manual and title tie behavior.
    private static func sortNotes<Item: SidebarSnapshotMetadata>(
        _ items: [Item], by sortOpt: NoteSortOption, ascending: Bool, pinnedFirst: Bool
    ) -> [Item] {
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
            return L10n.t("全部笔记", "All notes")
        }
        if L10n.isEnglish {
            let ruleWord = count == 1 ? "rule" : "rules"
            let modeLabel = folder.matchMode == .all ? "Match All" : "Match Any"
            return "\(count) \(ruleWord) · \(modeLabel)"
        }
        let modeLabel = folder.matchMode == .all ? "满足全部" : "满足任一"
        return "\(count) 条规则 · \(modeLabel)"
    }

    private static func makeGraphSnapshot<Item: SidebarSnapshotMetadata>(
        unlockedActiveNotes: [Item],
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

        var hubCandidates: [(note: Item, degree: Int)] = []
        var orphanCandidates: [Item] = []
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
                title: entry.note.title.isEmpty
                    ? L10n.t("未命名笔记", "Untitled Note")
                    : LaTeXDisplayFormatter.formatForDisplay(entry.note.title),
                folderColorHex: resolvedFolderColorById[entry.note.folderId] ?? GraphTheme.accentYellowHex,
                degree: entry.degree,
                isPinned: entry.note.isPinned
            )
        }

        orphanCandidates.sort { $0.updatedAt > $1.updatedAt }
        let orphans: [GraphOrphanItem] = orphanCandidates.map { note in
            GraphOrphanItem(
                id: note.id,
                title: note.title.isEmpty
                    ? L10n.t("未命名笔记", "Untitled Note")
                    : LaTeXDisplayFormatter.formatForDisplay(note.title),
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
}
