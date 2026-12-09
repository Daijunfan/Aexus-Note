import Foundation

extension NoteRepository {
    /// Reads only metadata needed by note lists, without loading document or plaintext payloads.
    public func fetchNoteSummaries(includeDeleted: Bool = false) throws -> [NoteSummary] {
        try fetchNoteSummariesMatchingSQLWhere(
            whereClause: includeDeleted ? "1" : "n.is_deleted = 0",
            params: []
        )
    }

    public func fetchNoteSummaries(inFolder folderId: UUID, includeDeleted: Bool = false) throws -> [NoteSummary] {
        try fetchNoteSummariesMatchingSQLWhere(
            whereClause: includeDeleted ? "n.folder_id = ?" : "n.folder_id = ? AND n.is_deleted = 0",
            params: [.uuid(folderId)]
        )
    }

    /// Matches the existing full-note batch API's deduplication and ordering.
    public func fetchNoteSummaries(ids: [UUID], includeDeleted: Bool = false) throws -> [NoteSummary] {
        guard !ids.isEmpty else { return [] }
        var seen = Set<UUID>()
        let uniqueIds = ids.filter { seen.insert($0).inserted }

        return try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            try database.readTransaction { conn in
                var summaries: [NoteSummary] = []
                summaries.reserveCapacity(uniqueIds.count)
                var start = 0
                while start < uniqueIds.count {
                    let end = min(start + 450, uniqueIds.count)
                    let batch = uniqueIds[start..<end]
                    let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
                    let deletedFilter = includeDeleted ? "" : " AND n.is_deleted = 0"
                    let rows = try conn.query(
                        Self.noteSummarySelectionSQL + " WHERE n.id IN (\(placeholders))\(deletedFilter);",
                        params: batch.map { SQLiteValue.uuid($0) }
                    ) { try Self.mapNoteSummary($0) }
                    summaries.append(contentsOf: rows)
                    start = end
                }
                summaries.sort { lhs, rhs in
                    if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
                    return lhs.updatedAt > rhs.updatedAt
                }
                return summaries
            }
        }
    }

    public func fetchRecentlyDeletedNoteSummaries() throws -> [NoteSummary] {
        try database.read { conn in
            try conn.query(
                Self.noteSummarySelectionSQL + " WHERE n.is_deleted = 1 ORDER BY n.deleted_at DESC, n.updated_at DESC;"
            ) { try Self.mapNoteSummary($0) }
        }
    }

    public func fetchNoteSummary(id: UUID) throws -> NoteSummary? {
        try database.read { conn in
            try conn.queryOne(
                Self.noteSummarySelectionSQL + " WHERE n.id = ?;",
                params: [.uuid(id)]
            ) { try Self.mapNoteSummary($0) }
        }
    }

    internal func fetchNoteSummariesMatchingSQLWhere(
        whereClause: String,
        params: [SQLiteValue]
    ) throws -> [NoteSummary] {
        try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            try database.read { conn in
                try conn.query(
                    Self.noteSummarySelectionSQL + " WHERE \(whereClause) ORDER BY n.is_pinned DESC, n.updated_at DESC;",
                    params: params
                ) { try Self.mapNoteSummary($0) }
            }
        }
    }

    internal func fetchNoteSummaryRowsMatchingSQLWhere(
        whereClause: String, params: [SQLiteValue]
    ) throws -> [(rawID: String, summary: NoteSummary)] {
        try AexusPerfMetrics.shared.measure(.noteBatchFetch) {
            try database.read { conn in
                try Self.fetchNoteSummaryRows(whereClause: whereClause, params: params, on: conn)
            }
        }
    }

    internal static func fetchNoteSummaryRows(
        whereClause: String, params: [SQLiteValue], on conn: DatabaseConnection
    ) throws -> [(rawID: String, summary: NoteSummary)] {
        try conn.query(
            noteSummarySelectionSQL + " WHERE \(whereClause) ORDER BY n.is_pinned DESC, n.updated_at DESC;",
            params: params
        ) { (rawID: $0.string(0), summary: try mapNoteSummary($0)) }
    }

    internal static func fetchRecentlyDeletedNoteSummaryRows(
        on conn: DatabaseConnection
    ) throws -> [(rawID: String, summary: NoteSummary)] {
        try conn.query(
            noteSummarySelectionSQL + " WHERE n.is_deleted = 1 ORDER BY n.deleted_at DESC, n.updated_at DESC;"
        ) { (rawID: $0.string(0), summary: try mapNoteSummary($0)) }
    }

    internal static let noteSummaryColumnsSQL = """
    n.id, n.folder_id, n.title, n.snippet,
    n.is_pinned, n.is_locked, n.is_quick_note, n.is_deleted, n.deleted_at,
    n.created_at, n.updated_at, n.tags_json,
    n.has_checklist, n.has_attachments, n.has_tables, n.has_sketches,
    n.has_links, n.has_math, n.word_count, n.character_count, n.thumbnail_attachment_id,
    n.sort_order
    """
    private static let noteSummarySelectionSQL = "SELECT \(noteSummaryColumnsSQL) FROM notes n"

    internal static func mapNoteSummary(_ row: SQLiteRow, offset o: Int32 = 0) throws -> NoteSummary {
        let isLocked = row.bool(o + 5)
        let tags = isLocked ? [] : row.fastStringArray(o + 11)
        return NoteSummary(
            id: try row.uuid(o),
            folderId: try row.uuid(o + 1),
            title: row.string(o + 2),
            snippet: row.string(o + 3),
            isPinned: row.bool(o + 4),
            isLocked: isLocked,
            isQuickNote: row.bool(o + 6),
            isDeleted: row.bool(o + 7),
            deletedAt: row.optionalDate(o + 8),
            createdAt: row.date(o + 9),
            updatedAt: row.date(o + 10),
            tags: tags,
            hasChecklist: row.bool(o + 12),
            hasAttachments: row.bool(o + 13),
            hasTables: row.bool(o + 14),
            hasSketches: row.bool(o + 15),
            hasLinks: row.bool(o + 16),
            hasMath: row.bool(o + 17),
            wordCount: row.int(o + 18),
            characterCount: row.int(o + 19),
            thumbnailAttachmentId: row.optionalUUID(o + 20),
            sortOrder: row.int(o + 21)
        )
    }
}
