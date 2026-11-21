import Foundation

/// Quick filter chips available in the search bar.
public enum SearchFilter: Hashable, Sendable {
    case locked
    case checklists
    case attachments
    case tables
    case drawings
    case links
    case math
    case pinned
    case tag(String)
}

/// Ranked search result returned by `SearchEngine`.
public struct SearchResult: Identifiable, Hashable, Sendable {
    public var id: UUID { note.id }
    public let note: Note
    public let highlightedSnippet: String
    public let matchedTerms: [String]
    public let score: Double

    public init(note: Note, highlightedSnippet: String, matchedTerms: [String], score: Double) {
        self.note = note
        self.highlightedSnippet = highlightedSnippet
        self.matchedTerms = matchedTerms
        self.score = score
    }
}

/// Combines SQLite FTS5 prefix search with structured `SearchFilter` predicates.
public final class SearchEngine: Sendable {
    private let repository: NoteRepository
    private let database: DatabaseManager

    public init(repository: NoteRepository, database: DatabaseManager) {
        self.repository = repository
        self.database = database
    }

    public func search(
        query: String,
        filters: Set<SearchFilter> = [],
        folderId: UUID? = nil,
        limit: Int = 100
    ) throws -> [SearchResult] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTextQuery = !trimmedQuery.isEmpty
        let terms = Self.tokenizeQuery(trimmedQuery)
        let containsNonASCII = trimmedQuery.unicodeScalars.contains { !$0.isASCII }
        let needsSubstringCheck = hasTextQuery && (terms.isEmpty || containsNonASCII)

        let ftsMatches: [UUID: (snippet: String, rank: Double)]
        if !terms.isEmpty {
            let ftsQuery = terms.map { term in
                let escaped = term.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\"*"
            }.joined(separator: " ")
            ftsMatches = try queryFTS(ftsQuery: ftsQuery, limit: max(limit * 2, 100))
            if ftsMatches.isEmpty && !needsSubstringCheck {
                return []
            }
        } else {
            ftsMatches = [:]
        }

        let candidates: [Note]
        if let folderId {
            candidates = try repository.fetchNotes(inFolder: folderId, includeDeleted: false)
        } else {
            candidates = try repository.fetchAllNotes(includeDeleted: false)
        }

        let ocrByNote: [UUID: String]
        if needsSubstringCheck {
            let allAttachments = try repository.fetchAllAttachments()
            var grouped: [UUID: [String]] = [:]
            for att in allAttachments {
                if let ocr = att.ocrText, !ocr.isEmpty {
                    grouped[att.noteId, default: []].append(ocr)
                }
            }
            ocrByNote = grouped.mapValues { $0.joined(separator: "\n") }
        } else {
            ocrByNote = [:]
        }

        let displayTerms = !terms.isEmpty ? terms : (hasTextQuery ? [trimmedQuery] : [])
        let queryChunks = trimmedQuery.split(whereSeparator: \.isWhitespace).map(String.init)

        var results: [SearchResult] = []
        for note in candidates {
            if hasTextQuery && note.isLocked {
                // Defensive privacy guard: locked notes never match text search queries.
                continue
            }

            if hasTextQuery {
                let matchedByFTS = ftsMatches[note.id] != nil
                if needsSubstringCheck {
                    let ocrText = ocrByNote[note.id] ?? ""
                    let haystack = [note.title, note.plainText, note.tags.joined(separator: " "), ocrText].joined(separator: "\n")
                    let matchedAllChunks = !queryChunks.isEmpty && queryChunks.allSatisfy {
                        haystack.localizedCaseInsensitiveContains($0)
                    }
                    if !matchedAllChunks && !(matchedByFTS && terms.count == queryChunks.count) {
                        continue
                    }
                } else if !matchedByFTS {
                    continue
                }
            }

            guard matchesFilters(note, filters: filters) else { continue }

            let matchInfo = ftsMatches[note.id]
            let titleBoost: Double = displayTerms.contains(where: { note.title.localizedCaseInsensitiveContains($0) }) ? 5.0 : 0.0
            let ftsScore = matchInfo.map { max(0.1, -$0.rank) } ?? (hasTextQuery ? 1.0 : 0.0)
            let recencyBoost = max(0, 1.0 / (1.0 + Date().timeIntervalSince(note.updatedAt) / 86_400.0))
            let totalScore = ftsScore + titleBoost + recencyBoost + (note.isPinned ? 0.5 : 0.0)

            let snippetText: String
            if let matchSnippet = matchInfo?.snippet, !matchSnippet.isEmpty {
                snippetText = matchSnippet
            } else {
                snippetText = Self.buildSnippet(for: note, terms: displayTerms)
            }

            results.append(SearchResult(
                note: note,
                highlightedSnippet: snippetText,
                matchedTerms: displayTerms,
                score: totalScore
            ))
        }

        results.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.note.updatedAt > rhs.note.updatedAt
        }
        return Array(results.prefix(limit))
    }

    private func queryFTS(ftsQuery: String, limit: Int) throws -> [UUID: (snippet: String, rank: Double)] {
        try database.perform { conn in
            let rows = try conn.query(
                """
                SELECT note_id, snippet(notes_fts, 2, '<mark>', '</mark>', '…', 18), bm25(notes_fts)
                FROM notes_fts
                WHERE notes_fts MATCH ?
                ORDER BY bm25(notes_fts)
                LIMIT ?;
                """,
                params: [.text(ftsQuery), .int(Int64(limit))]
            ) { row -> (UUID?, String, Double) in
                (UUID(uuidString: row.string(0)), row.string(1), row.double(2))
            }

            var lookup: [UUID: (snippet: String, rank: Double)] = [:]
            for (id, snippet, rank) in rows {
                if let id {
                    lookup[id] = (snippet, rank)
                }
            }
            return lookup
        }
    }

    private func matchesFilters(_ note: Note, filters: Set<SearchFilter>) -> Bool {
        for filter in filters {
            switch filter {
            case .locked:
                if !note.isLocked { return false }
            case .checklists:
                if note.isLocked || !note.hasChecklist { return false }
            case .attachments:
                if note.isLocked || !note.hasAttachments { return false }
            case .tables:
                if note.isLocked || !note.hasTables { return false }
            case .drawings:
                if note.isLocked || !note.hasSketches { return false }
            case .links:
                if note.isLocked || !note.hasLinks { return false }
            case .math:
                if note.isLocked || !note.hasMath { return false }
            case .pinned:
                if note.isLocked || !note.isPinned { return false }
            case .tag(let rawTag):
                if note.isLocked { return false }
                let needle = rawTag.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased()
                let hasTag = note.tags.contains {
                    let lower = $0.lowercased()
                    return lower == needle || lower.hasPrefix(needle + "/")
                }
                if !hasTag { return false }
            }
        }
        return true
    }

    private static func tokenizeQuery(_ query: String) -> [String] {
        query
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func buildSnippet(for note: Note, terms: [String]) -> String {
        if note.isLocked {
            return "Locked Note"
        }
        let base = note.snippet.isEmpty ? note.plainText : note.snippet
        guard !terms.isEmpty else { return String(base.prefix(160)) }
        var highlighted = String(base.prefix(160))
        for term in terms {
            if let range = highlighted.range(of: term, options: [.caseInsensitive]) {
                let matched = String(highlighted[range])
                highlighted.replaceSubrange(range, with: "<mark>\(matched)</mark>")
            }
        }
        return highlighted
    }
}
