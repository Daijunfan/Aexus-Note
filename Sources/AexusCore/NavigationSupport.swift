import Foundation
import CoreGraphics

// MARK: - Note Navigation History (Back / Forward Stack)

/// Pure value-type Back / Forward navigation stack for seamless note jumping (`⌥⌘←` / `⌥⌘→`).
/// Deduplicates consecutive visits, caps history length, and skips deleted/missing note IDs.
public struct NoteNavigationHistory: Equatable, Sendable {
    public private(set) var entries: [UUID] = []
    public private(set) var currentIndex: Int = -1
    public let maxEntries: Int

    public init(maxEntries: Int = 50) {
        self.maxEntries = max(2, maxEntries)
    }

    public var currentNoteId: UUID? {
        guard currentIndex >= 0 && currentIndex < entries.count else { return nil }
        return entries[currentIndex]
    }

    public var canGoBack: Bool {
        currentIndex > 0
    }

    public var canGoForward: Bool {
        currentIndex >= 0 && currentIndex < entries.count - 1
    }

    /// Checks whether a valid back destination exists among `validIds`.
    public func canGoBack(validIds: Set<UUID>) -> Bool {
        guard currentIndex > 0 else { return false }
        for idx in stride(from: currentIndex - 1, through: 0, by: -1) {
            if validIds.contains(entries[idx]) {
                return true
            }
        }
        return false
    }

    /// Checks whether a valid forward destination exists among `validIds`.
    public func canGoForward(validIds: Set<UUID>) -> Bool {
        guard currentIndex >= 0 && currentIndex < entries.count - 1 else { return false }
        for idx in (currentIndex + 1)..<entries.count {
            if validIds.contains(entries[idx]) {
                return true
            }
        }
        return false
    }

    /// Records a normal user navigation to `noteId`, truncating any forward branch.
    public mutating func visit(_ noteId: UUID) {
        if let current = currentNoteId, current == noteId {
            return
        }
        if currentIndex >= 0 && currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)..<entries.count)
        }
        entries.append(noteId)
        if entries.count > maxEntries {
            let overflow = entries.count - maxEntries
            entries.removeFirst(overflow)
        }
        currentIndex = entries.count - 1
    }

    /// Navigates backward to the most recent valid note ID in history, returning it if found.
    @discardableResult
    public mutating func goBack(validIds: Set<UUID>? = nil) -> UUID? {
        guard currentIndex > 0 else { return nil }
        var target = currentIndex - 1
        if let validIds {
            while target >= 0 && !validIds.contains(entries[target]) {
                target -= 1
            }
            guard target >= 0 else { return nil }
        }
        currentIndex = target
        return entries[currentIndex]
    }

    /// Navigates forward to the next valid note ID in history, returning it if found.
    @discardableResult
    public mutating func goForward(validIds: Set<UUID>? = nil) -> UUID? {
        guard currentIndex >= 0 && currentIndex < entries.count - 1 else { return nil }
        var target = currentIndex + 1
        if let validIds {
            while target < entries.count && !validIds.contains(entries[target]) {
                target += 1
            }
            guard target < entries.count else { return nil }
        }
        currentIndex = target
        return entries[currentIndex]
    }

    /// Removes entries that are no longer valid while preserving the current cursor cleanly.
    public mutating func prune(keeping validIds: Set<UUID>) {
        guard !entries.isEmpty else { return }
        var pruned: [UUID] = []
        pruned.reserveCapacity(entries.count)
        var newIndex = -1
        for (idx, id) in entries.enumerated() {
            guard validIds.contains(id) else { continue }
            if pruned.last == id {
                if idx <= currentIndex {
                    newIndex = pruned.count - 1
                }
                continue
            }
            pruned.append(id)
            if idx <= currentIndex {
                newIndex = pruned.count - 1
            }
        }
        entries = pruned
        if entries.isEmpty {
            currentIndex = -1
        } else {
            currentIndex = min(max(0, newIndex), entries.count - 1)
        }
    }
}

// MARK: - Rich Cross-Surface Return Context (Node Flow -> Note Multi-Hop Back Navigation)

/// Origin context captured when jumping from a Node Flow (Draw.io) shape to a bound Note.
public struct DiagramReturnTarget: Equatable, Hashable, Codable, Sendable {
    public let diagramId: UUID
    public let diagramTitle: String
    public let cellId: String
    public let shapeLabel: String
    public let pageId: String?

    public init(
        diagramId: UUID,
        diagramTitle: String,
        cellId: String,
        shapeLabel: String,
        pageId: String? = nil
    ) {
        self.diagramId = diagramId
        self.diagramTitle = diagramTitle
        self.cellId = cellId
        self.shapeLabel = shapeLabel
        self.pageId = pageId
    }

    /// Concise display label combining diagram title and shape label without redundant duplication.
    public var displayLabel: String {
        let title = diagramTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let shape = shapeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty && !shape.isEmpty && title != shape {
            return "\(title) / \(shape)"
        }
        if !title.isEmpty { return title }
        if !shape.isEmpty { return shape }
        return L10n.t("节点流图", "Node Flow")
    }
}

/// Single step in the cross-surface return stack (either a Node Flow shape origin or an intermediate Note hop).
public enum NavigationReturnTarget: Equatable, Hashable, Sendable {
    case diagram(DiagramReturnTarget)
    case note(noteId: UUID, title: String)

    public var diagramTarget: DiagramReturnTarget? {
        if case .diagram(let target) = self { return target }
        return nil
    }

    public var noteId: UUID? {
        if case .note(let id, _) = self { return id }
        return nil
    }

    public var displayTitle: String {
        switch self {
        case .diagram(let target):
            return target.displayLabel
        case .note(_, let title):
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : clean
        }
    }
}

/// Pure, immutable-friendly LIFO return stack supporting Node Flow -> Note jumps
/// and multi-hop Note -> Note navigation while preserving the origin Node Flow landing target.
public struct NavigationReturnStack: Equatable, Sendable {
    public private(set) var entries: [NavigationReturnTarget] = []
    public let maxEntries: Int

    public init(maxEntries: Int = 32) {
        self.maxEntries = max(2, maxEntries)
    }

    public var isEmpty: Bool {
        entries.isEmpty
    }

    public var count: Int {
        entries.count
    }

    /// Immediate next destination popped by Back (`⌘[`).
    public var top: NavigationReturnTarget? {
        entries.last
    }

    /// Most recent Node Flow origin target still present on the stack (even after further note hops).
    public var activeDiagramTarget: DiagramReturnTarget? {
        for entry in entries.reversed() {
            if case .diagram(let target) = entry {
                return target
            }
        }
        return nil
    }

    /// Number of intermediate note hops taken since the most recent Node Flow jump (`0` when directly on the landed note).
    public var hopsSinceDiagram: Int {
        var hops = 0
        for entry in entries.reversed() {
            switch entry {
            case .diagram:
                return hops
            case .note:
                hops += 1
            }
        }
        return 0
    }

    /// Pushes a Node Flow return target when jumping from a shape to a bound Note.
    public mutating func pushDiagram(_ target: DiagramReturnTarget) {
        let wrapped = NavigationReturnTarget.diagram(target)
        if entries.last == wrapped {
            return
        }
        entries.append(wrapped)
        trimToMaxEntries()
    }

    /// Records a note-to-note hop (e.g. clicking a wikilink after landing from Node Flow)
    /// so Back steps through intermediate notes and then returns cleanly to Node Flow.
    public mutating func pushNote(noteId: UUID, title: String) {
        if case .note(let existingId, _) = entries.last, existingId == noteId {
            entries[entries.count - 1] = .note(noteId: noteId, title: title)
            return
        }
        entries.append(.note(noteId: noteId, title: title))
        trimToMaxEntries()
    }

    /// Pops and returns the immediate top return destination.
    @discardableResult
    public mutating func pop() -> NavigationReturnTarget? {
        entries.popLast()
    }

    /// Pops the most recent valid destination, skipping deleted note entries while preserving diagram targets.
    @discardableResult
    public mutating func popValid(validNoteIds: Set<UUID>) -> NavigationReturnTarget? {
        while let last = entries.popLast() {
            switch last {
            case .diagram:
                return last
            case .note(let id, _):
                if validNoteIds.contains(id) {
                    return last
                }
            }
        }
        return nil
    }

    /// Pops all intermediate note hops down to and including the nearest Node Flow origin target.
    @discardableResult
    public mutating func popToNearestDiagram() -> DiagramReturnTarget? {
        guard let idx = entries.lastIndex(where: { $0.diagramTarget != nil }),
              let target = entries[idx].diagramTarget else {
            return nil
        }
        entries.removeSubrange(idx..<entries.count)
        return target
    }

    /// Removes deleted note hops while preserving diagram return targets and deduplicating consecutive duplicates.
    public mutating func prune(keepingNoteIds validNoteIds: Set<UUID>) {
        guard !entries.isEmpty else { return }
        var filtered: [NavigationReturnTarget] = []
        filtered.reserveCapacity(entries.count)
        for entry in entries {
            switch entry {
            case .diagram:
                if filtered.last != entry {
                    filtered.append(entry)
                }
            case .note(let id, _):
                guard validNoteIds.contains(id) else { continue }
                if case .note(let prevId, _) = filtered.last, prevId == id {
                    continue
                }
                filtered.append(entry)
            }
        }
        entries = filtered
    }

    /// Clears the entire return stack.
    public mutating func clear() {
        entries.removeAll(keepingCapacity: false)
    }

    private mutating func trimToMaxEntries() {
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }
}

// MARK: - Quick Switcher Fuzzy Matcher (`⌘O`)

/// Fast, deterministic fuzzy-ranking scorer for the `⌘O` Quick Switcher palette.
/// Rewards exact matches, prefixes, word-boundary hits, contiguous subsequences, and tag/folder hits.
public enum QuickSwitcherMatcher {
    /// Returns a positive relevance score if `query` matches the candidate, or `nil` if it does not match.
    /// When `query` is empty or whitespace-only, returns a baseline score (boosting pinned items).
    public static func score(
        query rawQuery: String,
        title: String,
        subtitle: String = "",
        tags: [String] = [],
        keywords: [String] = [],
        isPinned: Bool = false
    ) -> Int? {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty {
            return isPinned ? 120 : 100
        }

        let cleanQuery = query.hasPrefix("#") ? String(query.dropFirst()) : query
        guard !cleanQuery.isEmpty else {
            return isPinned ? 120 : 100
        }

        let lowerTitle = title.lowercased()
        let lowerSubtitle = subtitle.lowercased()
        let lowerTags = tags.map { $0.lowercased() }
        let lowerKeywords = keywords.map { $0.lowercased() }

        // Split multi-token queries so "budget math" matches title + tags/subtitle across tokens.
        let tokens = cleanQuery
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        guard !tokens.isEmpty else { return isPinned ? 120 : 100 }

        var totalScore = 0
        for token in tokens {
            guard let tokenScore = scoreSingleToken(
                token,
                rawTokenHadHash: query.hasPrefix("#") && tokens.count == 1,
                lowerTitle: lowerTitle,
                lowerSubtitle: lowerSubtitle,
                lowerTags: lowerTags,
                lowerKeywords: lowerKeywords
            ) else {
                return nil
            }
            totalScore += tokenScore
        }

        // Phrase bonus when the full query appears verbatim in the title
        if tokens.count > 1 && lowerTitle.contains(cleanQuery) {
            totalScore += 220
        }
        if isPinned {
            totalScore += 25
        }
        // Gentle preference for shorter, more exact titles on ties
        totalScore -= min(40, lowerTitle.count / 3)
        return max(1, totalScore)
    }

    private static func scoreSingleToken(
        _ token: String,
        rawTokenHadHash: Bool,
        lowerTitle: String,
        lowerSubtitle: String,
        lowerTags: [String],
        lowerKeywords: [String]
    ) -> Int? {
        var best = 0

        if rawTokenHadHash {
            for tag in lowerTags {
                if tag == token { best = max(best, 950) }
                else if tag.hasPrefix(token) { best = max(best, 680) }
                else if tag.contains(token) { best = max(best, 420) }
            }
            return best > 0 ? best : nil
        }

        // 1. Title matches (highest priority)
        if lowerTitle == token {
            best = max(best, 1000)
        } else if lowerTitle.hasPrefix(token) {
            best = max(best, 720)
        } else if hasWordBoundaryPrefix(token, in: lowerTitle) {
            best = max(best, 560)
        } else if lowerTitle.contains(token) {
            best = max(best, 400)
        } else if let fuzzy = fuzzySubsequenceScore(token, in: lowerTitle) {
            best = max(best, fuzzy)
        }

        // 2. Tag matches
        for tag in lowerTags {
            if tag == token { best = max(best, 520) }
            else if tag.hasPrefix(token) { best = max(best, 360) }
            else if tag.contains(token) { best = max(best, 220) }
        }

        // 3. Subtitle / folder / snippet matches
        if !lowerSubtitle.isEmpty {
            if lowerSubtitle == token {
                best = max(best, 320)
            } else if lowerSubtitle.hasPrefix(token) || hasWordBoundaryPrefix(token, in: lowerSubtitle) {
                best = max(best, 240)
            } else if lowerSubtitle.contains(token) {
                best = max(best, 170)
            }
        }

        // 4. Extra keywords (e.g. "kanban", "flow", "draw.io", "tasks")
        for kw in lowerKeywords {
            if kw == token { best = max(best, 460) }
            else if kw.hasPrefix(token) { best = max(best, 320) }
            else if kw.contains(token) { best = max(best, 180) }
        }

        return best > 0 ? best : nil
    }

    private static func hasWordBoundaryPrefix(_ needle: String, in haystack: String) -> Bool {
        let separators: Set<Character> = [" ", "-", "_", "/", ".", ":", "(", "[", "·"]
        var prevWasSep = true
        var idx = haystack.startIndex
        while idx < haystack.endIndex {
            let ch = haystack[idx]
            if prevWasSep && haystack[idx...].hasPrefix(needle) {
                return true
            }
            prevWasSep = separators.contains(ch)
            idx = haystack.index(after: idx)
        }
        return false
    }

    /// Scores an ordered character subsequence (e.g. "qsf" -> "Quick Switcher Filter").
    /// Requires at least 2 characters to avoid noisy 1-letter subsequence hits.
    private static func fuzzySubsequenceScore(_ needle: String, in haystack: String) -> Int? {
        guard needle.count >= 2 else { return nil }
        let nChars = Array(needle)
        let hChars = Array(haystack)
        guard nChars.count <= hChars.count else { return nil }

        var nIdx = 0
        var consecutive = 0
        var bonus = 0
        var prevMatchedIdx = -2
        let separators: Set<Character> = [" ", "-", "_", "/", "."]

        for (hIdx, ch) in hChars.enumerated() {
            if ch == nChars[nIdx] {
                if hIdx == prevMatchedIdx + 1 {
                    consecutive += 1
                    bonus += 18 * consecutive
                } else {
                    consecutive = 0
                }
                if hIdx == 0 || separators.contains(hChars[hIdx - 1]) {
                    bonus += 26
                }
                prevMatchedIdx = hIdx
                nIdx += 1
                if nIdx == nChars.count {
                    return 130 + min(220, bonus)
                }
            }
        }
        return nil
    }
}

// MARK: - Explorer Tree Direct Drag-and-Drop & Per-Folder Reorder Engine

public enum ExplorerDropEdge: String, Equatable, Hashable, Sendable {
    case top
    case bottom
}

public enum ExplorerTreeDragPayload: Equatable, Sendable {
    case note(id: UUID, title: String, sourceFolderId: UUID)
    case folder(id: UUID, name: String, sourceParentId: UUID?)
}

public enum ExplorerTreeDropTarget: Equatable, Sendable {
    case noteInsertion(targetNoteId: UUID, folderId: UUID, edge: ExplorerDropEdge)
    case folder(UUID)
    case workspaceRoot
}

public struct ExplorerNoteRowGeometry: Equatable, Sendable {
    public let noteId: UUID
    public let folderId: UUID
    public let frame: CGRect

    public init(noteId: UUID, folderId: UUID, frame: CGRect) {
        self.noteId = noteId
        self.folderId = folderId
        self.frame = frame
    }
}

/// Pure, deterministic geometry resolver for VS Code / Finder-style Explorer drag-and-drop:
/// - Dragging a note over sibling notes inside the same folder produces a crisp top/bottom `.noteInsertion` reorder target.
/// - Dragging a note over itself or micro-gaps inside a folder returns `nil` (NEVER accidentally ejects to Top Level).
/// - Moving out to Top Level (`.workspaceRoot`) ONLY activates when explicitly hovering the `FILES` header or the empty
///   trailing root zone below the tree (with a deliberate vertical entry margin).
public enum ExplorerTreeDragEngine {
    /// Computes the resulting ordered note IDs when placing `movingIds` before or after `targetNoteId`.
    public static func reorderedNoteIds(
        currentOrder: [UUID],
        movingIds: [UUID],
        targetNoteId: UUID,
        edge: ExplorerDropEdge
    ) -> [UUID] {
        guard !movingIds.isEmpty else { return currentOrder }
        let movingSet = Set(movingIds)
        // Preserve existing visual order for any moving IDs already in `currentOrder`, then append incoming IDs.
        var orderedMoving: [UUID] = currentOrder.filter { movingSet.contains($0) }
        var seenMoving = Set(orderedMoving)
        for id in movingIds where seenMoving.insert(id).inserted {
            orderedMoving.append(id)
        }

        var remaining = currentOrder.filter { !movingSet.contains($0) }
        if let targetIndex = remaining.firstIndex(of: targetNoteId) {
            let insertionIndex = (edge == .top) ? targetIndex : (targetIndex + 1)
            remaining.insert(contentsOf: orderedMoving, at: insertionIndex)
        } else {
            remaining.append(contentsOf: orderedMoving)
        }
        return remaining
    }

    public static func resolveDropTarget(
        at location: CGPoint,
        payload: ExplorerTreeDragPayload,
        treeBoundsSize: CGSize,
        rootFolderId: UUID?,
        folderRowFrames: [UUID: CGRect],
        noteRows: [ExplorerNoteRowGeometry],
        filesHeaderFrame: CGRect,
        emptyRootZoneFrame: CGRect,
        orderedNoteIdsByFolder: [UUID: [UUID]],
        movingNoteIds: [UUID]? = nil,
        isDescendantFolder: (_ candidateId: UUID, _ ancestorId: UUID) -> Bool
    ) -> ExplorerTreeDropTarget? {
        guard location.x >= -12,
              location.x <= max(treeBoundsSize.width + 12, 420),
              location.y >= -12,
              location.y <= max(treeBoundsSize.height + 24, 1200) else {
            return nil
        }

        let isOverFilesHeader = !filesHeaderFrame.isEmpty && filesHeaderFrame.contains(location)
        let isOverEmptyRootZone = !emptyRootZoneFrame.isEmpty
            && location.x >= emptyRootZoneFrame.minX - 12
            && location.x <= emptyRootZoneFrame.maxX + 12
            && location.y >= emptyRootZoneFrame.minY + 14
            && location.y <= emptyRootZoneFrame.maxY + 24

        switch payload {
        case .note(let draggedId, _, let sourceFolderId):
            let effectiveMovingIds = (movingNoteIds?.isEmpty == false) ? movingNoteIds! : [draggedId]
            let movingSet = Set(effectiveMovingIds)

            // 1. Direct hit (or ±3pt inter-row gap snap) on any visible non-pinned note row
            let hitNote: ExplorerNoteRowGeometry? = noteRows.first(where: { $0.frame.contains(location) })
                ?? noteRows
                    .filter {
                        location.x >= $0.frame.minX - 16
                            && location.x <= $0.frame.maxX + 16
                            && abs(location.y - $0.frame.midY) <= ($0.frame.height * 0.5 + 3.0)
                    }
                    .min(by: { abs(location.y - $0.frame.midY) < abs(location.y - $1.frame.midY) })

            if let hit = hitNote {
                if movingSet.contains(hit.noteId) {
                    return nil
                }
                let edge: ExplorerDropEdge = (location.y < hit.frame.midY) ? .top : .bottom
                if hit.folderId == sourceFolderId {
                    let currentOrder = orderedNoteIdsByFolder[hit.folderId] ?? []
                    let proposedOrder = reorderedNoteIds(
                        currentOrder: currentOrder,
                        movingIds: effectiveMovingIds,
                        targetNoteId: hit.noteId,
                        edge: edge
                    )
                    if proposedOrder == currentOrder {
                        return nil
                    }
                }
                return .noteInsertion(targetNoteId: hit.noteId, folderId: hit.folderId, edge: edge)
            }

            // 2. Direct hit on any visible folder row
            if let (folderId, rect) = folderRowFrames.first(where: { $0.value.contains(location) }) {
                if folderId == sourceFolderId {
                    // Hovering the bottom 35% of the note's own parent folder header inserts cleanly at position 0
                    if location.y >= rect.maxY - rect.height * 0.35,
                       let currentOrder = orderedNoteIdsByFolder[sourceFolderId],
                       let firstNoteId = currentOrder.first,
                       !movingSet.contains(firstNoteId) {
                        let proposed = reorderedNoteIds(
                            currentOrder: currentOrder,
                            movingIds: effectiveMovingIds,
                            targetNoteId: firstNoteId,
                            edge: .top
                        )
                        if proposed != currentOrder {
                            return .noteInsertion(targetNoteId: firstNoteId, folderId: sourceFolderId, edge: .top)
                        }
                    }
                    return nil
                }
                return .folder(folderId)
            }

            // 3. Explicit drop onto FILES header or empty space below the tree -> move out to Top Level
            if (isOverFilesHeader || isOverEmptyRootZone),
               let rootFolderId,
               sourceFolderId != rootFolderId {
                return .workspaceRoot
            }

            // 4. Anywhere else (margins, pinned section, gaps) = safe no-op
            return nil

        case .folder(let draggedId, _, let sourceParentId):
            // 1. Direct hit on any visible folder row
            if let (folderId, _) = folderRowFrames.first(where: { $0.value.contains(location) }) {
                if folderId == draggedId || folderId == sourceParentId || isDescendantFolder(folderId, draggedId) {
                    return nil
                }
                return .folder(folderId)
            }

            // 2. Never eject a folder to root when dragging over note rows
            if noteRows.contains(where: { $0.frame.contains(location) }) {
                return nil
            }

            // 3. Explicit drop onto FILES header or empty trailing root zone -> move to Top Level
            if (isOverFilesHeader || isOverEmptyRootZone),
               sourceParentId != nil && sourceParentId != rootFolderId {
                return .workspaceRoot
            }

            return nil
        }
    }
}
