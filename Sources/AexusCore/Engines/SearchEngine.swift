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

public struct AttachmentSearchResult: Sendable {
    public let attachment: Attachment
    public let noteTitle: String
    public let highlightedSnippet: String
}

/// Ranks FTS5 and localized substring candidates using lightweight metadata projections.
/// Returned results retain complete Note payloads, hydrated only after ranking.
public final class SearchEngine: Sendable {
    private static let tagTrimCharacters = CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)

    private struct FTSMatch {
        let rowID: Int64
        let rank: Double
    }

    private let repository: NoteRepository
    private let database: DatabaseManager

    public init(repository: NoteRepository, database: DatabaseManager) {
        self.repository = repository
        self.database = database
    }

    public func searchAttachments(
        query: String,
        filters: Set<SearchFilter> = [],
        folderId: UUID? = nil,
        limit: Int = 50
    ) throws -> [AttachmentSearchResult] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, limit > 0, !filters.contains(.locked) else { return [] }
        let predicates = Self.buildSQLFilterPredicates(hasTextQuery: true, filters: filters, folderId: folderId)
        let tagFilters = Self.extractNormalizedTagFilters(from: filters)
        guard tagFilters.allSatisfy(\.isValid) else { return [] }

        return try repository.searchAttachments(
            matching: needle, ownerWhere: predicates.whereSQL, params: predicates.params,
            substringAnchors: Self.hanSearchAnchors(in: [needle]),
            matchesTags: tagFilters.isEmpty ? nil : { Self.matchesTags($0, filters: tagFilters) },
            limit: limit
        ).map { attachment, noteTitle in
            let source = attachment.ocrText.flatMap { $0.isEmpty ? nil : $0 } ?? attachment.mimeType
            let snippet: String
            if let match = source.range(of: needle, options: .caseInsensitive, locale: .current) {
                let start = source.index(match.lowerBound, offsetBy: -36, limitedBy: source.startIndex) ?? source.startIndex
                let end = source.index(match.upperBound, offsetBy: 90, limitedBy: source.endIndex) ?? source.endIndex
                snippet = (start == source.startIndex ? "" : "…") +
                    source[start..<match.lowerBound] + "<mark>" + source[match] + "</mark>" +
                    source[match.upperBound..<end] + (end == source.endIndex ? "" : "…")
            } else {
                snippet = String(source.prefix(140))
            }
            return AttachmentSearchResult(attachment: attachment, noteTitle: noteTitle, highlightedSnippet: snippet)
        }
    }

    /// Identifies aggregate OCR-only note hits when their matching attachments can be shown directly.
    public func attachmentOnlyNoteIds(
        query: String, notes: [SearchResult], attachments: [AttachmentSearchResult]
    ) throws -> Set<UUID> {
        let owners = Set(attachments.map(\.attachment.noteId))
        let overlapping = notes.filter { owners.contains($0.id) }
        guard !overlapping.isEmpty else { return [] }

        let chunks = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let terms = Self.tokenizeQuery(query)
        var bodyMatches: Set<UUID> = []
        if !terms.isEmpty {
            let ftsQuery = "{title plain_text tags}: (" + Self.prefixFTSQuery(terms) + ")"
            let ids = overlapping.map { $0.id.uuidString }
            let encodedIds = try AexusJSON.encodeString(ids)
            bodyMatches = try database.read { conn in
                Set(try conn.query(
                    """
                    SELECT note_id FROM notes_fts
                    WHERE notes_fts MATCH ? AND note_id IN (SELECT value FROM json_each(?));
                    """,
                    params: [.text(ftsQuery), .text(encodedIds)]
                ) { try $0.uuid(0) })
            }
        }

        let usesSubstringSearch = terms.isEmpty || query.unicodeScalars.contains { !$0.isASCII }
        return Set(overlapping.compactMap { result in
            if bodyMatches.contains(result.id) { return nil }
            let note = result.note
            if usesSubstringSearch, chunks.allSatisfy({ chunk in
                note.title.localizedCaseInsensitiveContains(chunk)
                    || note.plainText.localizedCaseInsensitiveContains(chunk)
                    || note.tags.contains { $0.localizedCaseInsensitiveContains(chunk) }
            }) { return nil }
            return result.id
        })
    }

    public func search(
        query: String,
        filters: Set<SearchFilter> = [],
        folderId: UUID? = nil,
        limit: Int = 100
    ) throws -> [SearchResult] {
        guard limit > 0 else { return [] }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasTextQuery = !trimmedQuery.isEmpty
        if filters.contains(.locked), hasTextQuery || filters.count > 1 {
            return []
        }

        let terms = Self.tokenizeQuery(trimmedQuery)
        let containsNonASCII = hasTextQuery && trimmedQuery.unicodeScalars.contains { !$0.isASCII }
        let needsSubstringCheck = hasTextQuery && (terms.isEmpty || containsNonASCII)
        let subsystem: AexusPerfSubsystem = needsSubstringCheck ? .substringSearch : .ftsSearch

        return try AexusPerfMetrics.shared.measure(subsystem) {
            try Task.checkCancellation()
            let displayTerms = !terms.isEmpty ? terms : (hasTextQuery ? [trimmedQuery] : [])
            let normalizedTagFilters = Self.extractNormalizedTagFilters(from: filters)
            struct StagedSearchPayload {
                let winners: [(rawID: String, id: UUID, score: Double, rowID: Int64?)]
                let rawRows: [(rawID: String, row: NoteRepository.RawNoteRow)]
                let slab: ByteSlab
                let snippets: [Int64: String]
            }
            // Release the WAL reader slot before CPU decoding of winning NoteDocument blobs.
            let payload: StagedSearchPayload? = try database.readTransaction { conn in
                try Task.checkCancellation()
                let sqlPredicates = Self.buildSQLFilterPredicates(
                    hasTextQuery: hasTextQuery, filters: filters, folderId: folderId
                )
                let ftsQuery = Self.prefixFTSQuery(terms)
                let ftsMatches: [UUID: FTSMatch]
                var inlineSnippets: [Int64: String]?
                let candidates: [(rawID: String, summary: NoteSummary)]

                if !terms.isEmpty && !needsSubstringCheck {
                    let candidateLimit = limit > Int.max / 2 ? Int.max : max(limit * 2, 100)
                    let joined = try queryFTSWithSummaries(
                        ftsQuery: ftsQuery,
                        noteWhereClause: sqlPredicates.whereSQL,
                        noteParams: sqlPredicates.params,
                        isGlobalSearch: filters.isEmpty && folderId == nil,
                        limit: candidateLimit,
                        on: conn
                    )
                    if joined.candidates.isEmpty { return nil }
                    ftsMatches = joined.matches
                    inlineSnippets = joined.snippets
                    candidates = joined.candidates
                } else {
                    if !terms.isEmpty {
                        let candidateLimit = limit > Int.max / 2 ? Int.max : max(limit * 2, 100)
                        ftsMatches = try queryFTS(
                            ftsQuery: ftsQuery,
                            noteWhereClause: sqlPredicates.whereSQL,
                            noteParams: sqlPredicates.params,
                            isGlobalSearch: filters.isEmpty && folderId == nil,
                            limit: candidateLimit
                        )
                        if ftsMatches.isEmpty && !needsSubstringCheck { return nil }
                    } else {
                        ftsMatches = [:]
                    }
                    if !hasTextQuery {
                        candidates = try repository.fetchNoteSummaryRowsMatchingSQLWhere(
                            whereClause: sqlPredicates.whereSQL, params: sqlPredicates.params
                        )
                    } else {
                        let queryChunks = trimmedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
                        let matchedIds = try findSubstringCandidateNoteIds(
                            queryChunks: queryChunks,
                            termsCount: terms.count,
                            ftsMatches: ftsMatches,
                            normalizedTagFilters: normalizedTagFilters,
                            whereClause: sqlPredicates.whereSQL,
                            params: sqlPredicates.params
                        )
                        if matchedIds.isEmpty { return nil }
                        candidates = try repository.fetchNoteSummaries(ids: matchedIds, includeDeleted: false)
                            .map { (rawID: $0.id.uuidString, summary: $0) }
                    }
                }
                guard !candidates.isEmpty else { return nil }

                let now = Date()
                var ranked: [(rawID: String, id: UUID, updatedAt: Date, score: Double)] = []
                ranked.reserveCapacity(candidates.count)
                for candidate in candidates {
                    try Task.checkCancellation()
                    let note = candidate.summary
                    if hasTextQuery && note.isLocked { continue }
                    guard Self.matchesTagAndResidualFilters(
                        note, filters: filters, normalizedTagFilters: normalizedTagFilters
                    ) else { continue }

                    let titleBoost: Double = displayTerms.contains(where: {
                        note.title.localizedCaseInsensitiveContains($0)
                    }) ? 5.0 : 0.0
                    let ftsScore = ftsMatches[note.id].map { max(0.1, -$0.rank) } ?? (hasTextQuery ? 1.0 : 0.0)
                    let recencyBoost = max(0, 1.0 / (1.0 + now.timeIntervalSince(note.updatedAt) / 86_400.0))
                    let totalScore = ftsScore + titleBoost + recencyBoost + (note.isPinned ? 0.5 : 0.0)
                    ranked.append((candidate.rawID, note.id, note.updatedAt, totalScore))
                }
                ranked.sort { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    return lhs.updatedAt > rhs.updatedAt
                }
                try Task.checkCancellation()
                let winnersSlice = ranked.prefix(limit)
                guard !winnersSlice.isEmpty else { return nil }
                let winners = winnersSlice.map { (rawID: $0.rawID, id: $0.id, score: $0.score, rowID: ftsMatches[$0.id]?.rowID) }
                let staged = try NoteRepository.fetchRawNotesByRawIDs(winners.map(\.rawID), on: conn, includeDeleted: false)
                let snippets: [Int64: String]
                if terms.isEmpty {
                    snippets = [:]
                } else if let inlineSnippets {
                    snippets = inlineSnippets
                } else {
                    snippets = try queryFTSSnippets(ftsQuery: ftsQuery, rowIDs: winners.compactMap(\.rowID))
                }
                return StagedSearchPayload(winners: winners, rawRows: staged.rows, slab: staged.slab, snippets: snippets)
            }
            guard let payload else { return [] }
            let notesByRawID = try NoteRepository.decodeRawNotesByRawIDs(payload.rawRows, slab: payload.slab)
            var results: [SearchResult] = []
            results.reserveCapacity(payload.winners.count)
            for winner in payload.winners {
                try Task.checkCancellation()
                guard let note = notesByRawID[winner.rawID] else { continue }
                let snippetText: String
                if let rowID = winner.rowID, let matchSnippet = payload.snippets[rowID], !matchSnippet.isEmpty {
                    snippetText = matchSnippet
                } else {
                    snippetText = Self.buildSnippet(for: note, terms: displayTerms)
                }
                results.append(SearchResult(
                    note: note, highlightedSnippet: snippetText,
                    matchedTerms: displayTerms, score: winner.score
                ))
            }
            return results
        }
    }

    // MARK: - SQLite FTS5 & Lightweight Substring Pre-Filtering

    private func queryFTSWithSummaries(
        ftsQuery: String,
        noteWhereClause: String,
        noteParams: [SQLiteValue],
        isGlobalSearch: Bool,
        limit: Int,
        on conn: DatabaseConnection
    ) throws -> (matches: [UUID: FTSMatch], snippets: [Int64: String], candidates: [(rawID: String, summary: NoteSummary)]) {
        try Task.checkCancellation()
        var allParams: [SQLiteValue] = [.text(ftsQuery)]
        allParams.append(contentsOf: noteParams)
        allParams.append(.int(Int64(limit)))
        let joinKeyword = isGlobalSearch ? "CROSS JOIN" : "JOIN"
        var matches: [UUID: FTSMatch] = [:]
        var snippets: [Int64: String] = [:]
        var indexById: [UUID: Int] = [:]
        var candidates: [(rawID: String, summary: NoteSummary)] = []
        let initialCap = min(limit, 256)
        matches.reserveCapacity(initialCap)
        snippets.reserveCapacity(initialCap)
        indexById.reserveCapacity(initialCap)
        candidates.reserveCapacity(initialCap)
        try conn.visitRows(
            """
            SELECT notes_fts.rowid, bm25(notes_fts), snippet(notes_fts, 2, '<mark>', '</mark>', '…', 18),
                   \(NoteRepository.noteSummaryColumnsSQL)
            FROM notes_fts
            \(joinKeyword) notes n ON n.id = notes_fts.note_id
            WHERE notes_fts MATCH ?
              AND n.is_deleted = 0
              AND \(noteWhereClause)
            ORDER BY bm25(notes_fts)
            LIMIT ?;
            """,
            params: allParams
        ) { row in
            try Task.checkCancellation()
            let rowID = row.int64(0)
            let rank = row.double(1)
            let snippet = row.string(2)
            let rawID = row.string(3)
            let summary = try NoteRepository.mapNoteSummary(row, offset: 3)
            // Duplicate index entries retain the last row's rank and snippet.
            matches[summary.id] = FTSMatch(rowID: rowID, rank: rank)
            snippets[rowID] = snippet
            if let existing = indexById[summary.id] {
                candidates[existing] = (rawID: rawID, summary: summary)
            } else {
                indexById[summary.id] = candidates.count
                candidates.append((rawID: rawID, summary: summary))
            }
            return true
        }
        return (matches, snippets, candidates)
    }

    private func queryFTS(
        ftsQuery: String,
        noteWhereClause: String,
        noteParams: [SQLiteValue],
        isGlobalSearch: Bool,
        limit: Int
    ) throws -> [UUID: FTSMatch] {
        try database.read { conn in
            try Task.checkCancellation()
            var allParams: [SQLiteValue] = [.text(ftsQuery)]
            allParams.append(contentsOf: noteParams)
            allParams.append(.int(Int64(limit)))

            // Global search probes the note primary key for each FTS hit. Explicit
            // filters can produce a small eligible set through their own indexes.
            let eligibleNotes = isGlobalSearch
                ? "EXISTS (SELECT 1 FROM notes n WHERE n.id = notes_fts.note_id AND \(noteWhereClause))"
                : "note_id IN (SELECT id FROM notes n WHERE \(noteWhereClause))"
            var lookup: [UUID: FTSMatch] = [:]
            try conn.visitRows(
                """
                SELECT rowid, note_id, bm25(notes_fts)
                FROM notes_fts
                WHERE notes_fts MATCH ?
                  AND \(eligibleNotes)
                ORDER BY bm25(notes_fts)
                LIMIT ?;
                """,
                params: allParams
            ) { row in
                try Task.checkCancellation()
                // Duplicate index entries retain the last row's rank and snippet.
                if let id = row.optionalUUID(1) {
                    lookup[id] = FTSMatch(rowID: row.int64(0), rank: row.double(2))
                }
                return true
            }
            return lookup
        }
    }

    private func queryFTSSnippets(ftsQuery: String, rowIDs: [Int64]) throws -> [Int64: String] {
        guard !rowIDs.isEmpty else { return [:] }
        let encodedIds = try AexusJSON.encodeString(rowIDs)
        return try database.read { conn in
            try Task.checkCancellation()
            var snippets: [Int64: String] = [:]
            snippets.reserveCapacity(rowIDs.count)
            try conn.visitRows(
                """
                SELECT rowid, snippet(notes_fts, 2, '<mark>', '</mark>', '…', 18)
                FROM notes_fts
                WHERE notes_fts MATCH ?
                  AND rowid IN (SELECT value FROM json_each(?));
                """,
                params: [.text(ftsQuery), .text(encodedIds)]
            ) { row in
                try Task.checkCancellation()
                snippets[row.int64(0)] = row.string(1)
                return true
            }
            return snippets
        }
    }

    private func findSubstringCandidateNoteIds(
        queryChunks: [String],
        termsCount: Int,
        ftsMatches: [UUID: FTSMatch],
        normalizedTagFilters: [(exact: String, prefixWithSlash: String, isValid: Bool)],
        whereClause: String,
        params: [SQLiteValue]
    ) throws -> [UUID] {
        // Reject fast if a `.tag("")` invalid filter was supplied.
        if normalizedTagFilters.contains(where: { !$0.isValid }) {
            return []
        }

        let anchors = Self.hanSearchAnchors(in: queryChunks)
        var candidateClause = ""
        var candidateParams = params
        if !anchors.isEmpty {
            // Han has no case, so SQLite can prefilter on a literal anchor before Swift
            // verifies the entire query with the original localized matching rules.
            let predicates = anchors.map { _ in
                """
                instr(n.title, ?) > 0 OR instr(n.plain_text, ?) > 0 OR instr(n.tags_json, ?) > 0
                  OR (n.has_attachments = 1 AND EXISTS (
                    SELECT 1 FROM attachments a WHERE a.note_id = n.id AND instr(a.ocr_text, ?) > 0
                  ))
                """
            }
            var alternatives = predicates
            for anchor in anchors { candidateParams.append(contentsOf: Array(repeating: .text(anchor), count: 4)) }
            // An older database can store a tag with JSON escape sequences.
            alternatives.append("n.tags_json GLOB ?")
            candidateParams.append(.text("*\\u*"))
            if termsCount == queryChunks.count, !ftsMatches.isEmpty {
                alternatives.append("n.id IN (SELECT value FROM json_each(?))")
                let encodedIds = try AexusJSON.encodeString(ftsMatches.keys.map(\.uuidString))
                candidateParams.append(.text(encodedIds))
            }
            candidateClause = "AND (\(alternatives.joined(separator: " OR ")))"
        }

        return try database.read { conn in
            try Task.checkCancellation()
            let decoder = AexusJSON.decoder
            let sql = """
            SELECT n.id,
                   n.title,
                   n.plain_text,
                   n.tags_json,
                   CASE WHEN n.has_attachments = 1 THEN COALESCE((
                       SELECT group_concat(a.ocr_text, char(10))
                       FROM attachments a
                       WHERE a.note_id = n.id AND a.ocr_text IS NOT NULL AND a.ocr_text != ''
                   ), '') ELSE '' END
            FROM notes n
            WHERE \(whereClause) \(candidateClause);
            """

            var matchedIds: [UUID] = []
            try conn.visitRows(sql, params: candidateParams) { row in
                try Task.checkCancellation()
                let noteId = try row.uuid(0)
                let tagsJSON = row.string(3)

                let tags: [String]
                if tagsJSON.isEmpty || tagsJSON == "[]" {
                    tags = []
                } else {
                    tags = (try? decoder.decode([String].self, from: Data(tagsJSON.utf8))) ?? []
                }

                guard Self.matchesTags(tags, filters: normalizedTagFilters) else { return true }

                let matchedByFTS = ftsMatches[noteId] != nil
                if matchedByFTS && termsCount == queryChunks.count && !queryChunks.isEmpty {
                    matchedIds.append(noteId)
                    return true
                }

                guard !queryChunks.isEmpty else { return true }
                let title = row.string(1)
                let plainText = row.string(2)
                let ocrText = row.string(4)
                let tagsJoined = tags.isEmpty ? "" : tags.joined(separator: " ")
                let matchedAllChunks = queryChunks.allSatisfy { chunk in
                    title.localizedCaseInsensitiveContains(chunk)
                        || plainText.localizedCaseInsensitiveContains(chunk)
                        || (!tagsJoined.isEmpty && tagsJoined.localizedCaseInsensitiveContains(chunk))
                        || (!ocrText.isEmpty && ocrText.localizedCaseInsensitiveContains(chunk))
                }
                if matchedAllChunks { matchedIds.append(noteId) }
                return true
            }
            return matchedIds
        }
    }

    private static let hanCanonicalAlternates: [UnicodeScalar: [String]] = {
        var result: [UnicodeScalar: [String]] = [:]
        for range in [0xF900...0xFAFF, 0x2F800...0x2FA1F] {
            for value in range {
                guard let scalar = UnicodeScalar(value) else { continue }
                let raw = String(scalar)
                let canonical = raw.precomposedStringWithCanonicalMapping
                if canonical.unicodeScalars.count == 1, let base = canonical.unicodeScalars.first, base != scalar {
                    result[base, default: [String(base)]].append(raw)
                }
            }
        }
        return result
    }()

    private static func hanSearchAnchors(in chunks: [String]) -> [String] {
        var longest = ""
        var alternate: [String] = []
        for chunk in chunks {
            var segment = String.UnicodeScalarView()
            for scalar in chunk.precomposedStringWithCanonicalMapping.unicodeScalars {
                switch scalar.value {
                case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0x20000...0x2EE5F, 0x30000...0x323AF:
                    if let forms = hanCanonicalAlternates[scalar] {
                        if alternate.isEmpty || forms.count < alternate.count { alternate = forms }
                        segment.removeAll(keepingCapacity: true)
                    } else {
                        segment.append(scalar)
                        if segment.count > longest.unicodeScalars.count { longest = String(segment) }
                    }
                default:
                    segment.removeAll(keepingCapacity: true)
                }
            }
        }
        return longest.isEmpty ? alternate : [longest]
    }

    private static func buildSQLFilterPredicates(
        hasTextQuery: Bool,
        filters: Set<SearchFilter>,
        folderId: UUID?
    ) -> (whereSQL: String, params: [SQLiteValue]) {
        var clauses: [String] = ["n.is_deleted = 0"]
        var params: [SQLiteValue] = []

        if let folderId {
            clauses.append("n.folder_id = ?")
            params.append(.uuid(folderId))
        }

        if hasTextQuery {
            clauses.append("n.is_locked = 0")
        } else if filters.contains(.locked) {
            clauses.append("n.is_locked = 1")
        } else if !filters.isEmpty {
            clauses.append("n.is_locked = 0")
        }

        for filter in filters {
            switch filter {
            case .locked:
                break // Handled above
            case .checklists:
                clauses.append("n.has_checklist = 1")
            case .attachments:
                clauses.append("n.has_attachments = 1")
            case .tables:
                clauses.append("n.has_tables = 1")
            case .drawings:
                clauses.append("n.has_sketches = 1")
            case .links:
                clauses.append("n.has_links = 1")
            case .math:
                clauses.append("n.has_math = 1")
            case .pinned:
                clauses.append("n.is_pinned = 1")
            case .tag:
                clauses.append("n.tags_json != '[]'")
            }
        }

        return (clauses.joined(separator: " AND "), params)
    }

    private static func extractNormalizedTagFilters(
        from filters: Set<SearchFilter>
    ) -> [(exact: String, prefixWithSlash: String, isValid: Bool)] {
        var out: [(exact: String, prefixWithSlash: String, isValid: Bool)] = []
        for filter in filters {
            if case .tag(let rawTag) = filter {
                let needle = rawTag.trimmingCharacters(in: tagTrimCharacters).lowercased()
                out.append((exact: needle, prefixWithSlash: needle + "/", isValid: !needle.isEmpty))
            }
        }
        return out
    }

    private static func matchesTagAndResidualFilters(
        _ note: NoteSummary,
        filters: Set<SearchFilter>,
        normalizedTagFilters: [(exact: String, prefixWithSlash: String, isValid: Bool)]
    ) -> Bool {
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
            case .tag:
                if note.isLocked { return false }
            }
        }
        return matchesTags(note.tags, filters: normalizedTagFilters)
    }

    private static func matchesTags(_ tags: [String], filters: [(exact: String, prefixWithSlash: String, isValid: Bool)]) -> Bool {
        filters.allSatisfy { filter in
            filter.isValid && tags.contains {
                let lower = $0.lowercased()
                return lower == filter.exact || lower.hasPrefix(filter.prefixWithSlash)
            }
        }
    }

    private static func prefixFTSQuery(_ terms: [String]) -> String {
        terms.map { term in
            let escaped = term.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\"*"
        }.joined(separator: " ")
    }

    private static func tokenizeQuery(_ query: String) -> [String] {
        guard !query.isEmpty else { return [] }
        return query
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func buildSnippet(for note: Note, terms: [String]) -> String {
        if note.isLocked {
            return "Locked Note"
        }
        let defaultBase = note.snippet.isEmpty ? note.plainText : note.snippet
        guard !terms.isEmpty else { return String(defaultBase.prefix(160)) }

        // Choose a 160-char window that actually contains the first matched term when the match occurs deeper in plainText.
        let windowSource: String
        let leadingPrefix = String(defaultBase.prefix(160))
        if terms.contains(where: { leadingPrefix.range(of: $0, options: [.caseInsensitive]) != nil }) {
            windowSource = leadingPrefix
        } else if let fullHit = terms.lazy.compactMap({ term in
            note.plainText.range(of: term, options: [.caseInsensitive])
        }).first {
            let fullText = note.plainText
            let startIdx = fullText.index(fullHit.lowerBound, offsetBy: -60, limitedBy: fullText.startIndex) ?? fullText.startIndex
            let endIdx = fullText.index(startIdx, offsetBy: 160, limitedBy: fullText.endIndex) ?? fullText.endIndex
            let rawSlice = fullText[startIdx..<endIdx]
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let prefixEllipsis = startIdx > fullText.startIndex ? "…" : ""
            let suffixEllipsis = endIdx < fullText.endIndex ? "…" : ""
            windowSource = prefixEllipsis + rawSlice + suffixEllipsis
        } else {
            windowSource = leadingPrefix
        }

        // Collect non-overlapping case-insensitive match ranges on the clean text before injecting <mark> tags,
        // preventing corrupted nested markup when search terms include 'm', 'a', 'r', 'k' or overlapping prefixes.
        var candidateRanges: [Range<String.Index>] = []
        let sortedTerms = terms.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        for term in sortedTerms {
            var searchStart = windowSource.startIndex
            while searchStart < windowSource.endIndex,
                  let found = windowSource.range(of: term, options: [.caseInsensitive], range: searchStart..<windowSource.endIndex) {
                let overlapsExisting = candidateRanges.contains { existing in
                    found.lowerBound < existing.upperBound && existing.lowerBound < found.upperBound
                }
                if !overlapsExisting {
                    candidateRanges.append(found)
                }
                searchStart = found.upperBound
            }
        }

        guard !candidateRanges.isEmpty else { return windowSource }
        candidateRanges.sort { $0.lowerBound < $1.lowerBound }

        var highlighted = windowSource
        for range in candidateRanges.reversed() {
            let matched = String(highlighted[range])
            highlighted.replaceSubrange(range, with: "<mark>\(matched)</mark>")
        }
        return highlighted
    }
}
