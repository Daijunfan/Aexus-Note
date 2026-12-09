import Foundation
import AexusCore
import AexusGraph

private protocol SidebarSnapshotMetadata {
    var id: UUID { get }; var folderId: UUID { get }; var title: String { get }; var snippet: String { get }
    var updatedAt: Date { get }; var createdAt: Date { get }; var isPinned: Bool { get }; var isLocked: Bool { get }
    var isQuickNote: Bool { get }; var isDeleted: Bool { get }; var deletedAt: Date? { get }
    var hasChecklist: Bool { get }; var hasTables: Bool { get }; var hasSketches: Bool { get }
    var hasAttachments: Bool { get }; var thumbnailAttachmentId: UUID? { get }; var tags: [String] { get }
    var hasLinks: Bool { get }; var hasMath: Bool { get }; var sortOrder: Int { get }
}

extension Note: SidebarSnapshotMetadata {}
extension AexusCore.NoteSummary: SidebarSnapshotMetadata {}

@MainActor
enum SidebarSnapshotBuilder {
    private enum BuildError: Error { case missingSmartFolderMatches(UUID), invalidSmartFolderIndex(UUID, Int), incompleteDisplayedNotes }

    static func buildSnapshot(
        folders: [Folder], notes: [Note], recentlyDeletedNotes: [Note], smartFolders: [SmartFolder],
        allAttachments: [Attachment], allLinks: [NoteLink], tagCounts: [(tag: String, count: Int)],
        taskCategories: [TaskCategory] = [], indexedTasks: [IndexedNoteTask] = [],
        unlockedNoteIds: Set<UUID>, selectedDestination: SidebarDestination, selectedTags: Set<String>,
        isSearchActive: Bool, searchResults: [SearchResult], defaultSort: NoteSortOption,
        sortDirection: SortDirection, accentHex: String, defaultFolderId: UUID?,
        stableRuleMatches: [UUID: [Note]] = [:], includeGraphMetrics: Bool = true,
        reusedGraphSnapshot: GraphSidebarSnapshot? = nil
    ) -> SidebarSnapshot {
        makeSnapshot(
            folders: folders, notes: notes, recentlyDeletedNotes: recentlyDeletedNotes, smartFolders: smartFolders,
            allAttachments: allAttachments, tagCounts: tagCounts, taskCategories: taskCategories, indexedTasks: indexedTasks,
            unlockedNoteIds: unlockedNoteIds, selectedDestination: selectedDestination, selectedTags: selectedTags,
            isSearchActive: isSearchActive, searchNotes: isSearchActive ? searchResults.map(\.note) : [],
            defaultSort: defaultSort, sortDirection: sortDirection, accentHex: accentHex, defaultFolderId: defaultFolderId,
            smartFolderMatches: { _, folder, active in stableRuleMatches[folder.id] ?? SmartFolderEvaluator.evaluate(folder, notes: active, attachments: allAttachments) },
            graphMetrics: { includeGraphMetrics ? buildGraphSnapshot(notes: notes, folders: folders, allLinks: allLinks) : (reusedGraphSnapshot ?? .empty) },
            fullNotes: { $0 }
        )
    }

    static func buildSnapshot(
        folders: [Folder], noteSummaries: [AexusCore.NoteSummary],
        recentlyDeletedNoteSummaries: [AexusCore.NoteSummary], smartFolders: [SmartFolder],
        matchingIndicesBySmartFolder: [UUID: [Int]], allAttachments: [Attachment],
        tagCounts: [(tag: String, count: Int)], taskCategories: [TaskCategory] = [],
        indexedTasks: [IndexedNoteTask] = [], unlockedNoteIds: Set<UUID>,
        selectedDestination: SidebarDestination, selectedTags: Set<String>,
        isSearchActive: Bool, searchSummaries: [AexusCore.NoteSummary], defaultSort: NoteSortOption,
        sortDirection: SortDirection, accentHex: String, defaultFolderId: UUID?,
        graphSnapshot: GraphSidebarSnapshot, fullDisplayedNotes: [Note]? = nil
    ) throws -> SidebarSnapshot {
        let matches: [[AexusCore.NoteSummary]] = try smartFolders.map { folder in
            guard let indices = matchingIndicesBySmartFolder[folder.id] else { throw BuildError.missingSmartFolderMatches(folder.id) }
            return try indices.map { idx in
                guard noteSummaries.indices.contains(idx) else { throw BuildError.invalidSmartFolderIndex(folder.id, idx) }
                return noteSummaries[idx]
            }
        }
        return try makeSnapshot(
            folders: folders, notes: noteSummaries, recentlyDeletedNotes: recentlyDeletedNoteSummaries, smartFolders: smartFolders,
            allAttachments: allAttachments, tagCounts: tagCounts, taskCategories: taskCategories, indexedTasks: indexedTasks,
            unlockedNoteIds: unlockedNoteIds, selectedDestination: selectedDestination, selectedTags: selectedTags,
            isSearchActive: isSearchActive, searchNotes: searchSummaries, defaultSort: defaultSort,
            sortDirection: sortDirection, accentHex: accentHex, defaultFolderId: defaultFolderId,
            smartFolderMatches: { idx, _, _ in matches[idx] }, graphMetrics: { graphSnapshot },
            fullNotes: { displayed in
                guard let fullDisplayedNotes else { return nil }
                guard fullDisplayedNotes.count == displayed.count, zip(fullDisplayedNotes, displayed).allSatisfy({ $0.0.id == $0.1.id }) else {
                    throw BuildError.incompleteDisplayedNotes
                }
                return fullDisplayedNotes
            }
        )
    }

    static func buildGraphSnapshot(noteSummaries: [AexusCore.NoteSummary], folders: [Folder], allLinks: [NoteLink]) -> GraphSidebarSnapshot {
        buildGraphSnapshot(notes: noteSummaries, folders: folders, allLinks: allLinks)
    }

    private static func buildGraphSnapshot<Item: SidebarSnapshotMetadata>(notes: [Item], folders: [Folder], allLinks: [NoteLink]) -> GraphSidebarSnapshot {
        let unlockedNotes = notes.filter { !$0.isDeleted && !$0.isLocked }
        var folderColors: [UUID: String] = [:], folderCounts: [UUID: Int] = [:]
        for folder in folders { folderColors[folder.id] = GraphTheme.resolvedFolderColorHex(folderId: folder.id, explicitHex: folder.colorHex) }
        for note in unlockedNotes { folderCounts[note.folderId, default: 0] += 1 }
        return makeGraphSnapshot(unlockedActiveNotes: unlockedNotes, folders: folders, allLinks: allLinks, resolvedFolderColorById: folderColors, unlockedCountByFolder: folderCounts)
    }

    private static func makeSnapshot<Item: SidebarSnapshotMetadata>(
        folders: [Folder], notes: [Item], recentlyDeletedNotes: [Item], smartFolders: [SmartFolder],
        allAttachments: [Attachment], tagCounts: [(tag: String, count: Int)], taskCategories: [TaskCategory],
        indexedTasks: [IndexedNoteTask], unlockedNoteIds: Set<UUID>, selectedDestination: SidebarDestination,
        selectedTags: Set<String>, isSearchActive: Bool, searchNotes: [Item], defaultSort: NoteSortOption,
        sortDirection: SortDirection, accentHex: String, defaultFolderId: UUID?,
        smartFolderMatches: (Int, SmartFolder, [Item]) -> [Item],
        graphMetrics: () -> GraphSidebarSnapshot, fullNotes: ([Item]) throws -> [Note]?
    ) rethrows -> SidebarSnapshot {
        let now = Date(), calendar = Calendar.current, ascending = sortDirection == .ascending
        let compactDate = SidebarStore.makeSnapshotDateFormatter(calendar: calendar, now: now)

        var foldersById: [UUID: Folder] = [:], rawChildrenByParent: [UUID?: [Folder]] = [:], resolvedFolderColorById: [UUID: String] = [:]
        foldersById.reserveCapacity(folders.count); resolvedFolderColorById.reserveCapacity(folders.count)
        for folder in folders {
            foldersById[folder.id] = folder
            rawChildrenByParent[folder.parentId, default: []].append(folder)
            resolvedFolderColorById[folder.id] = GraphTheme.resolvedFolderColorHex(folderId: folder.id, explicitHex: folder.colorHex)
        }

        var activeNotes: [Item] = [], noteCountByFolder: [UUID: Int] = [:], rawNotesByFolder: [UUID: [Item]] = [:]
        var pinnedFullNotes: [Item] = [], quickNotesCount = 0, lockedNotesCount = 0, visibleOwnerIds: Set<UUID> = []
        activeNotes.reserveCapacity(notes.count)
        if !allAttachments.isEmpty { visibleOwnerIds.reserveCapacity(notes.count) }
        for note in notes where !note.isDeleted {
            activeNotes.append(note); noteCountByFolder[note.folderId, default: 0] += 1
            rawNotesByFolder[note.folderId, default: []].append(note)
            if note.isQuickNote { quickNotesCount += 1 }
            if note.isLocked { lockedNotesCount += 1 } else if !allAttachments.isEmpty { visibleOwnerIds.insert(note.id) }
            if note.isPinned { pinnedFullNotes.append(note) }
        }

        var visibleAttachments: [Attachment] = [], totalVisibleBytes: Int64 = 0
        var countByKind: [AttachmentKind: Int] = [:], bytesByKind: [AttachmentKind: Int64] = [:], audioNoteIds: Set<UUID> = []
        visibleAttachments.reserveCapacity(allAttachments.count)
        for attachment in allAttachments where visibleOwnerIds.contains(attachment.noteId) {
            visibleAttachments.append(attachment)
            let bytes = max(0, attachment.byteSize); totalVisibleBytes += bytes
            countByKind[attachment.kind, default: 0] += 1; bytesByKind[attachment.kind, default: 0] += bytes
            if attachment.kind == .audio { audioNoteIds.insert(attachment.noteId) }
        }
        let attachmentsSnapshot = AttachmentsSidebarSnapshot(visibleAttachments: visibleAttachments, totalCount: visibleAttachments.count, totalBytes: totalVisibleBytes, countByKind: countByKind, bytesByKind: bytesByKind)

        var folderRowsById: [UUID: FolderRowModel] = [:], childFoldersByParent: [UUID?: [FolderRowModel]] = [:]
        folderRowsById.reserveCapacity(folders.count)
        for (parentId, rawChildren) in rawChildrenByParent {
            let sorted = rawChildren.sorted { $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.createdAt < $1.createdAt }
            childFoldersByParent[parentId] = sorted.map { folder in
                let row = FolderRowModel(
                    id: folder.id, parentId: folder.parentId, name: folder.name, icon: folder.icon, colorHex: folder.colorHex,
                    resolvedColorHex: resolvedFolderColorById[folder.id] ?? AppleNotesTheme.defaultAccentHex,
                    noteCount: noteCountByFolder[folder.id, default: 0], hasChildren: !(rawChildrenByParent[folder.id]?.isEmpty ?? true),
                    isDefault: folder.id == defaultFolderId, sortOrder: folder.sortOrder, createdAt: folder.createdAt
                )
                folderRowsById[folder.id] = row; return row
            }
        }

        func makeNoteRow(_ note: Item, referenceDate: Date? = nil) -> NoteRowModel {
            let folder = foldersById[note.folderId], locked = note.isLocked
            return NoteRowModel(
                id: note.id, folderId: note.folderId, title: LaTeXDisplayFormatter.formatForDisplay(note.title),
                snippet: locked ? "" : LaTeXDisplayFormatter.formatForDisplay(note.snippet),
                updatedAt: note.updatedAt, createdAt: note.createdAt, formattedCompactDate: compactDate(referenceDate ?? note.updatedAt),
                isPinned: note.isPinned, isLocked: locked, isRedactedLocked: locked && !unlockedNoteIds.contains(note.id),
                isQuickNote: note.isQuickNote, isDeleted: note.isDeleted, deletedAt: note.deletedAt,
                hasChecklist: !locked && note.hasChecklist, hasTables: !locked && note.hasTables,
                hasSketches: !locked && note.hasSketches, hasAttachments: !locked && note.hasAttachments,
                hasAudio: !locked && audioNoteIds.contains(note.id), thumbnailAttachmentId: locked ? nil : note.thumbnailAttachmentId,
                folderName: folder?.name ?? L10n.t("笔记", "Notes"), folderColorHex: folder?.colorHex,
                tags: locked ? [] : note.tags, hasLinks: !locked && note.hasLinks, hasMath: !locked && note.hasMath, sortOrder: note.sortOrder
            )
        }

        var directNotesByFolder: [UUID: [NoteRowModel]] = [:]
        directNotesByFolder.reserveCapacity(rawNotesByFolder.count)
        var displayedFolder: (items: [Item], rows: [NoteRowModel])?
        for (folderId, folderNotes) in rawNotesByFolder {
            let sortOpt = foldersById[folderId]?.sortPreference ?? defaultSort
            let sorted = Self.sortNotes(folderNotes, by: sortOpt, ascending: ascending, pinnedFirst: sortOpt != .manual)
            let rows = sorted.map { makeNoteRow($0, referenceDate: sortOpt == .dateCreated ? $0.createdAt : $0.updatedAt) }
            directNotesByFolder[folderId] = rows
            let sameAllNotesOrder = selectedDestination == .allNotes && rawNotesByFolder.count == 1 && sortOpt == defaultSort
            if !isSearchActive, selectedTags.isEmpty, selectedDestination == .folder(folderId) || sameAllNotesOrder { displayedFolder = (sorted, rows) }
        }

        let pinnedRows = Self.sortNotes(pinnedFullNotes, by: defaultSort, ascending: ascending, pinnedFirst: false)
            .map { makeNoteRow($0, referenceDate: defaultSort == .dateCreated ? $0.createdAt : $0.updatedAt) }
        let trashRows = recentlyDeletedNotes.sorted { ($0.deletedAt ?? $0.updatedAt) > ($1.deletedAt ?? $1.updatedAt) }
            .map { makeNoteRow($0, referenceDate: $0.deletedAt ?? $0.updatedAt) }

        var evaluatedSmartFolderNotes: [UUID: [Item]] = [:]
        evaluatedSmartFolderNotes.reserveCapacity(smartFolders.count)
        let smartFolderRows = smartFolders.enumerated().map { index, sf -> SmartFolderRowModel in
            let matched = smartFolderMatches(index, sf, activeNotes)
            evaluatedSmartFolderNotes[sf.id] = matched
            return SmartFolderRowModel(id: sf.id, smartFolder: sf, matchCount: matched.count, ruleSummary: Self.makeRuleSummary(for: sf))
        }

        let startOfToday = calendar.startOfDay(for: now)
        var taskTotalsByNote: [UUID: (completed: Int, total: Int, hasOverdue: Bool)] = [:]
        var incompleteCountByCategory: [UUID: Int] = [:], noteIdsByCategory: [UUID: Set<UUID>] = [:]
        for task in indexedTasks {
            var entry = taskTotalsByNote[task.noteId] ?? (0, 0, false); entry.total += 1
            if task.isChecked { entry.completed += 1 }
            else if let due = task.dueDate, (task.hasTime ? due < now : due < startOfToday) { entry.hasOverdue = true }
            taskTotalsByNote[task.noteId] = entry
            if let catId = task.categoryId {
                noteIdsByCategory[catId, default: []].insert(task.noteId)
                if !task.isChecked { incompleteCountByCategory[catId, default: 0] += 1 }
            }
        }
        let taskStatsByNoteId = taskTotalsByNote.mapValues { NoteTaskSummary(completed: $0.completed, total: $0.total, hasOverdue: $0.hasOverdue) }

        var baseDisplayed: [Item]
        if isSearchActive { baseDisplayed = searchNotes }
        else {
            switch selectedDestination {
            case .allNotes: baseDisplayed = activeNotes
            case .quickNotes: baseDisplayed = activeNotes.filter(\.isQuickNote)
            case .locked: baseDisplayed = activeNotes.filter(\.isLocked)
            case .folder(let id): baseDisplayed = rawNotesByFolder[id] ?? []
            case .smartFolder(let id): baseDisplayed = evaluatedSmartFolderNotes[id] ?? []
            case .taskCategory(let id): let ids = noteIdsByCategory[id] ?? []; baseDisplayed = activeNotes.filter { ids.contains($0.id) }
            case .recentlyDeleted: baseDisplayed = recentlyDeletedNotes
            }
        }
        if !selectedTags.isEmpty {
            let needles = selectedTags.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased() }
            baseDisplayed = baseDisplayed.filter { note in
                !note.isLocked && needles.allSatisfy { needle in note.tags.contains { let l = $0.lowercased(); return l == needle || l.hasPrefix(needle + "/") } }
            }
        }
        let activeSortOpt: NoteSortOption = { if case .folder(let id) = selectedDestination, let pref = foldersById[id]?.sortPreference { return pref }; return defaultSort }()
        let displayedItems = displayedFolder?.items ?? (isSearchActive ? baseDisplayed : Self.sortNotes(baseDisplayed, by: activeSortOpt, ascending: ascending, pinnedFirst: selectedDestination != .recentlyDeleted && activeSortOpt != .manual))
        let displayedRowModels = displayedFolder?.rows ?? displayedItems.map { makeNoteRow($0, referenceDate: activeSortOpt == .dateCreated ? $0.createdAt : $0.updatedAt) }
        let displayedFullNotes = try fullNotes(displayedItems)

        return SidebarSnapshot(
            folders: folders, foldersById: foldersById, folderRowsById: folderRowsById, childFoldersByParent: childFoldersByParent,
            directNotesByFolder: directNotesByFolder, pinnedNotes: pinnedRows, displayedNotes: displayedRowModels,
            displayedFullNotes: displayedFullNotes ?? [], trashNotes: trashRows, smartFolderRows: smartFolderRows,
            tagCounts: tagCounts.map { TagCountItem(tag: $0.tag, count: $0.count) }, taskCategories: taskCategories,
            taskStatsByNoteId: taskStatsByNoteId, incompleteTaskCountByCategoryId: incompleteCountByCategory,
            quickNotesCount: quickNotesCount, lockedNotesCount: lockedNotesCount, totalActiveNotesCount: activeNotes.count,
            attachments: attachmentsSnapshot, graph: graphMetrics(), accentHex: accentHex, defaultFolderId: defaultFolderId,
            displayedFullNotesAreComplete: displayedFullNotes != nil
        )
    }

    private static func sortNotes<Item: SidebarSnapshotMetadata>(_ items: [Item], by sortOpt: NoteSortOption, ascending: Bool, pinnedFirst: Bool) -> [Item] {
        items.sorted { lhs, rhs in
            if pinnedFirst && lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            switch sortOpt {
            case .manual:
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.id.uuidString < rhs.id.uuidString
            case .dateEdited: return ascending ? lhs.updatedAt < rhs.updatedAt : lhs.updatedAt > rhs.updatedAt
            case .dateCreated: return ascending ? lhs.createdAt < rhs.createdAt : lhs.createdAt > rhs.createdAt
            case .title:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                return cmp == .orderedSame ? lhs.updatedAt > rhs.updatedAt : (ascending ? cmp == .orderedAscending : cmp == .orderedDescending)
            }
        }
    }

    private static func makeRuleSummary(for folder: SmartFolder) -> String {
        let count = folder.rules.count
        if count == 0 { return L10n.t("全部笔记", "All notes") }
        if L10n.isEnglish { return "\(count) \(count == 1 ? "rule" : "rules") · \(folder.matchMode == .all ? "Match All" : "Match Any")" }
        return "\(count) 条规则 · \(folder.matchMode == .all ? "满足全部" : "满足任一")"
    }

    private struct EdgeKey: Hashable { let source: UUID; let target: UUID }

    private static func makeGraphSnapshot<Item: SidebarSnapshotMetadata>(
        unlockedActiveNotes: [Item], folders: [Folder], allLinks: [NoteLink],
        resolvedFolderColorById: [UUID: String], unlockedCountByFolder: [UUID: Int]
    ) -> GraphSidebarSnapshot {
        let validIds = Set(unlockedActiveNotes.map(\.id))
        var seenEdges: Set<EdgeKey> = [], degreeByNoteId: [UUID: Int] = [:]
        seenEdges.reserveCapacity(allLinks.count)
        for link in allLinks where link.sourceNoteId != link.targetNoteId && validIds.contains(link.sourceNoteId) && validIds.contains(link.targetNoteId) {
            if seenEdges.insert(EdgeKey(source: link.sourceNoteId, target: link.targetNoteId)).inserted {
                degreeByNoteId[link.sourceNoteId, default: 0] += 1; degreeByNoteId[link.targetNoteId, default: 0] += 1
            }
        }
        var hubCandidates: [(note: Item, degree: Int)] = [], orphanCandidates: [Item] = [], connectedCount = 0
        for note in unlockedActiveNotes {
            let deg = degreeByNoteId[note.id, default: 0]
            if deg > 0 { connectedCount += 1; hubCandidates.append((note, deg)) } else { orphanCandidates.append(note) }
        }
        hubCandidates.sort {
            if $0.degree != $1.degree { return $0.degree > $1.degree }
            if $0.note.isPinned != $1.note.isPinned { return $0.note.isPinned }
            return $0.note.updatedAt > $1.note.updatedAt
        }
        func displayTitle(_ raw: String) -> String { raw.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : LaTeXDisplayFormatter.formatForDisplay(raw) }
        return GraphSidebarSnapshot(
            totalNotes: unlockedActiveNotes.count, totalLinks: seenEdges.count, connectedNotes: connectedCount,
            hubs: hubCandidates.prefix(6).map { GraphHubItem(id: $0.note.id, title: displayTitle($0.note.title), folderColorHex: resolvedFolderColorById[$0.note.folderId] ?? GraphTheme.accentYellowHex, degree: $0.degree, isPinned: $0.note.isPinned) },
            orphans: orphanCandidates.sorted { $0.updatedAt > $1.updatedAt }.map { GraphOrphanItem(id: $0.id, title: displayTitle($0.title), folderColorHex: resolvedFolderColorById[$0.folderId] ?? GraphTheme.accentYellowHex, updatedAt: $0.updatedAt) },
            legend: folders.map { GraphFolderLegendItem(id: $0.id, name: $0.name, colorHex: resolvedFolderColorById[$0.id] ?? GraphTheme.accentYellowHex, noteCount: unlockedCountByFolder[$0.id, default: 0]) }
        )
    }
}
