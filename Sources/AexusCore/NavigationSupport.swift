import Foundation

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
