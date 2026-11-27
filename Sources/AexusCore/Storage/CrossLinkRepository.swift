import Foundation

/// Errors thrown by `CrossLinkRepository`.
public enum CrossLinkRepositoryError: Error, LocalizedError, Sendable {
    case selfReferenceNotAllowed
    case invalidEntityKind(String)

    public var errorDescription: String? {
        switch self {
        case .selfReferenceNotAllowed:
            return "Cannot link an identical entity endpoint to itself."
        case .invalidEntityKind(let raw):
            return "Invalid cross-link entity kind: \(raw)"
        }
    }
}

/// Thread-safe SQLite repository powering bidirectional provenance & cross-links across
/// Notes, Study Studio (Documents / Excerpts / Flashcards), Block Workspace (Pages / Databases / Items),
/// MindMap Studio (Workbooks / Nodes), and Draw.io Diagrams (`entity_cross_links` in Schema v6).
public final class CrossLinkRepository: @unchecked Sendable {
    public let database: DatabaseManager

    public init(database: DatabaseManager, ensureSchema: Bool = true) {
        self.database = database
        if ensureSchema {
            try? database.perform { conn in
                try Self.ensureSchemaOnConnection(conn)
            }
        }
    }

    /// Idempotently ensures `entity_cross_links` and its indexes exist without altering `PRAGMA user_version`.
    public static func ensureSchemaOnConnection(_ conn: DatabaseConnection) throws {
        try conn.execute("""
        CREATE TABLE IF NOT EXISTS entity_cross_links (
            id TEXT PRIMARY KEY,
            source_kind TEXT NOT NULL,
            source_id TEXT NOT NULL,
            source_sub_id TEXT,
            target_kind TEXT NOT NULL,
            target_id TEXT NOT NULL,
            target_sub_id TEXT,
            relation_type TEXT NOT NULL DEFAULT 'reference',
            created_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_cross_links_source
            ON entity_cross_links(source_kind, source_id);
        CREATE INDEX IF NOT EXISTS idx_cross_links_target
            ON entity_cross_links(target_kind, target_id);
        """)
    }

    // MARK: - 1. Idempotent Link Creation

    /// Idempotently creates or returns an existing directed cross-link between two endpoints.
    /// Rejects exact self-loops `(sourceKind == targetKind && sourceId == targetId && sourceSubId == targetSubId)`.
    @discardableResult
    public func link(
        sourceKind: CrossLinkEntityKind,
        sourceId: UUID,
        sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind,
        targetId: UUID,
        targetSubId: String? = nil,
        relationType: String = CrossLinkRelationType.reference.rawValue
    ) throws -> EntityCrossLink {
        let cleanSourceSub = CrossLinkIDCodec.cleanSubId(sourceSubId)
        let cleanTargetSub = CrossLinkIDCodec.cleanSubId(targetSubId)
        let cleanRelation = {
            let trimmed = relationType.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? CrossLinkRelationType.reference.rawValue : trimmed
        }()

        if sourceKind == targetKind && sourceId == targetId && cleanSourceSub == cleanTargetSub {
            throw CrossLinkRepositoryError.selfReferenceNotAllowed
        }

        let now = Date()
        return try database.inTransaction { conn in
            if let existing = try Self.findMatchingLink(
                on: conn,
                sourceKind: sourceKind,
                sourceId: sourceId,
                sourceSubId: cleanSourceSub,
                targetKind: targetKind,
                targetId: targetId,
                targetSubId: cleanTargetSub,
                relationType: cleanRelation
            ) {
                return existing
            }

            let created = EntityCrossLink(
                id: UUID(),
                sourceKind: sourceKind,
                sourceId: sourceId,
                sourceSubId: cleanSourceSub,
                targetKind: targetKind,
                targetId: targetId,
                targetSubId: cleanTargetSub,
                relationType: cleanRelation,
                createdAt: now
            )
            try Self.insert(created, on: conn)
            return created
        }
    }

    /// Typed `CrossLinkRelationType` convenience overload for `link(...)`.
    @discardableResult
    public func link(
        sourceKind: CrossLinkEntityKind,
        sourceId: UUID,
        sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind,
        targetId: UUID,
        targetSubId: String? = nil,
        relation: CrossLinkRelationType
    ) throws -> EntityCrossLink {
        try link(
            sourceKind: sourceKind,
            sourceId: sourceId,
            sourceSubId: sourceSubId,
            targetKind: targetKind,
            targetId: targetId,
            targetSubId: targetSubId,
            relationType: relation.rawValue
        )
    }

    /// Endpoint-based convenience overload for `link(...)`.
    @discardableResult
    public func link(
        from source: CrossLinkEndpoint,
        to target: CrossLinkEndpoint,
        relation: CrossLinkRelationType = .reference
    ) throws -> EntityCrossLink {
        try link(
            sourceKind: source.kind,
            sourceId: source.entityId,
            sourceSubId: source.subId,
            targetKind: target.kind,
            targetId: target.entityId,
            targetSubId: target.subId,
            relationType: relation.rawValue
        )
    }

    /// Alias for `link(...)` supporting pre-constructed `EntityCrossLink` values idempotently.
    @discardableResult
    public func createLink(_ candidate: EntityCrossLink) throws -> EntityCrossLink {
        let cleanSourceSub = CrossLinkIDCodec.cleanSubId(candidate.sourceSubId)
        let cleanTargetSub = CrossLinkIDCodec.cleanSubId(candidate.targetSubId)
        if candidate.sourceKind == candidate.targetKind
            && candidate.sourceId == candidate.targetId
            && cleanSourceSub == cleanTargetSub {
            throw CrossLinkRepositoryError.selfReferenceNotAllowed
        }

        return try database.inTransaction { conn in
            if let existing = try Self.findMatchingLink(
                on: conn,
                sourceKind: candidate.sourceKind,
                sourceId: candidate.sourceId,
                sourceSubId: cleanSourceSub,
                targetKind: candidate.targetKind,
                targetId: candidate.targetId,
                targetSubId: cleanTargetSub,
                relationType: candidate.relationType
            ) {
                return existing
            }
            if let byPrimaryKey = try conn.queryOne(
                "SELECT \(Self.selectColumns) FROM entity_cross_links WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(candidate.id)],
                map: Self.mapRow
            ) {
                return byPrimaryKey
            }
            try Self.insert(candidate, on: conn)
            return candidate
        }
    }

    /// Alias matching `upsertLink(_:)` naming across repositories.
    @discardableResult
    public func upsertLink(_ candidate: EntityCrossLink) throws -> EntityCrossLink {
        try createLink(candidate)
    }

    /// Endpoint-based raw-relation convenience overload for `createLink(source:target:relationType:)`.
    @discardableResult
    public func createLink(
        source: CrossLinkEndpoint,
        target: CrossLinkEndpoint,
        relationType: String
    ) throws -> EntityCrossLink {
        try link(
            sourceKind: source.kind,
            sourceId: source.entityId,
            sourceSubId: source.subId,
            targetKind: target.kind,
            targetId: target.entityId,
            targetSubId: target.subId,
            relationType: relationType
        )
    }

    /// Parameterized convenience overload for `createLink(sourceKind:sourceId:...)`.
    @discardableResult
    public func createLink(
        sourceKind: CrossLinkEntityKind,
        sourceId: UUID,
        sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind,
        targetId: UUID,
        targetSubId: String? = nil,
        relationType: String = CrossLinkRelationType.reference.rawValue
    ) throws -> EntityCrossLink {
        try link(
            sourceKind: sourceKind,
            sourceId: sourceId,
            sourceSubId: sourceSubId,
            targetKind: targetKind,
            targetId: targetId,
            targetSubId: targetSubId,
            relationType: relationType
        )
    }

    // MARK: - 2. Bidirectional & Scoped Queries

    /// Fetches all cross-links (both incoming and outgoing) involving `(kind, id)` (and optional `subId`),
    /// ordered from newest to oldest with deterministic tie-breaking.
    public func links(
        for kind: CrossLinkEntityKind,
        id: UUID,
        subId: String? = nil
    ) throws -> [EntityCrossLink] {
        let cleanSub = CrossLinkIDCodec.cleanSubId(subId)
        return try database.perform { conn in
            if let cleanSub {
                return try conn.query(
                    """
                    SELECT \(Self.selectColumns)
                    FROM entity_cross_links
                    WHERE (source_kind = ? AND UPPER(source_id) = UPPER(?) AND source_sub_id = ?)
                       OR (target_kind = ? AND UPPER(target_id) = UPPER(?) AND target_sub_id = ?)
                    ORDER BY created_at DESC, id ASC;
                    """,
                    params: [
                        .text(kind.rawValue), .uuid(id), .text(cleanSub),
                        .text(kind.rawValue), .uuid(id), .text(cleanSub)
                    ],
                    map: Self.mapRow
                )
            }
            return try conn.query(
                """
                SELECT \(Self.selectColumns)
                FROM entity_cross_links
                WHERE (source_kind = ? AND UPPER(source_id) = UPPER(?))
                   OR (target_kind = ? AND UPPER(target_id) = UPPER(?))
                ORDER BY created_at DESC, id ASC;
                """,
                params: [
                    .text(kind.rawValue), .uuid(id),
                    .text(kind.rawValue), .uuid(id)
                ],
                map: Self.mapRow
            )
        }
    }

    /// String-ID convenience overload for `links(for:id:subId:)`.
    public func links(
        for kind: CrossLinkEntityKind,
        rawId: String,
        subId: String? = nil
    ) throws -> [EntityCrossLink] {
        try links(for: kind, id: CrossLinkIDCodec.resolveUUID(rawId), subId: subId)
    }

    /// Fetches outgoing links originating from `(kind, id)` with optional target kind or relation filter.
    public func outgoingLinks(
        from kind: CrossLinkEntityKind,
        id: UUID,
        targetKind: CrossLinkEntityKind? = nil,
        relationType: String? = nil
    ) throws -> [EntityCrossLink] {
        try database.perform { conn in
            var sql = """
            SELECT \(Self.selectColumns)
            FROM entity_cross_links
            WHERE source_kind = ? AND UPPER(source_id) = UPPER(?)
            """
            var params: [SQLiteValue] = [.text(kind.rawValue), .uuid(id)]
            if let targetKind {
                sql += " AND target_kind = ?"
                params.append(.text(targetKind.rawValue))
            }
            if let relationType, !relationType.isEmpty {
                sql += " AND relation_type = ?"
                params.append(.text(relationType))
            }
            sql += " ORDER BY created_at DESC, id ASC;"
            return try conn.query(sql, params: params, map: Self.mapRow)
        }
    }

    /// Fetches incoming backlinks pointing to `(kind, id)` with optional source kind or relation filter.
    public func incomingLinks(
        to kind: CrossLinkEntityKind,
        id: UUID,
        sourceKind: CrossLinkEntityKind? = nil,
        relationType: String? = nil
    ) throws -> [EntityCrossLink] {
        try database.perform { conn in
            var sql = """
            SELECT \(Self.selectColumns)
            FROM entity_cross_links
            WHERE target_kind = ? AND UPPER(target_id) = UPPER(?)
            """
            var params: [SQLiteValue] = [.text(kind.rawValue), .uuid(id)]
            if let sourceKind {
                sql += " AND source_kind = ?"
                params.append(.text(sourceKind.rawValue))
            }
            if let relationType, !relationType.isEmpty {
                sql += " AND relation_type = ?"
                params.append(.text(relationType))
            }
            sql += " ORDER BY created_at DESC, id ASC;"
            return try conn.query(sql, params: params, map: Self.mapRow)
        }
    }

    /// Fetches all cross-links stored in the database.
    public func fetchAllLinks() throws -> [EntityCrossLink] {
        try database.perform { conn in
            try conn.query(
                "SELECT \(Self.selectColumns) FROM entity_cross_links ORDER BY created_at DESC, id ASC;",
                map: Self.mapRow
            )
        }
    }

    /// Deduplicated counterpart endpoints linked to `(kind, id)` in either direction.
    public func relatedEntities(
        for kind: CrossLinkEntityKind,
        id: UUID,
        filteringKind: CrossLinkEntityKind? = nil
    ) throws -> [CrossLinkEndpoint] {
        let all = try links(for: kind, id: id)
        var seen = Set<CrossLinkEndpoint>()
        var result: [CrossLinkEndpoint] = []
        for edge in all {
            guard let counterpart = edge.counterpart(for: kind, id: id) else { continue }
            if let filteringKind, counterpart.kind != filteringKind { continue }
            if seen.insert(counterpart).inserted {
                result.append(counterpart)
            }
        }
        return result
    }

    /// Resolves rich, privacy-aware backlink summaries (`title`, `subtitle`, `iconName`, `isRedactedLocked`)
    /// across all v6 SQLite tables so inspectors and Provenance Pills can render without cross-target coupling.
    public func resolvedBacklinks(
        for kind: CrossLinkEntityKind,
        id: UUID,
        unlockedNoteIds: Set<UUID> = []
    ) throws -> [ResolvedCrossLinkSummary] {
        try database.perform { conn in
            let edges = try conn.query(
                """
                SELECT \(Self.selectColumns)
                FROM entity_cross_links
                WHERE (source_kind = ? AND UPPER(source_id) = UPPER(?))
                   OR (target_kind = ? AND UPPER(target_id) = UPPER(?))
                ORDER BY created_at DESC, id ASC;
                """,
                params: [
                    .text(kind.rawValue), .uuid(id),
                    .text(kind.rawValue), .uuid(id)
                ],
                map: Self.mapRow
            )

            return try edges.compactMap { edge in
                let isOutgoing = (edge.sourceKind == kind && edge.sourceId == id)
                let direction: CrossLinkDirection = isOutgoing ? .outgoing : .incoming
                let counterpart = isOutgoing ? edge.targetEndpoint : edge.sourceEndpoint
                let meta = try Self.lookupCounterpartMetadata(
                    for: counterpart,
                    unlockedNoteIds: unlockedNoteIds,
                    on: conn
                )
                return ResolvedCrossLinkSummary(
                    link: edge,
                    direction: direction,
                    counterpart: counterpart,
                    title: meta.title,
                    subtitle: meta.subtitle,
                    iconName: meta.iconName,
                    isRedactedLocked: meta.isRedactedLocked
                )
            }
        }
    }

    // MARK: - 3. Atomic Outgoing Sync & Cascade Cleanup

    /// Atomically synchronizes outgoing links of a given `relationType` from `(sourceKind, sourceId, sourceSubId)`
    /// to match `targets` (preserving `id` and `createdAt` for unchanged links, inserting new ones, deleting stale ones).
    @discardableResult
    public func replaceOutgoingLinks(
        sourceKind: CrossLinkEntityKind,
        sourceId: UUID,
        sourceSubId: String? = nil,
        relationType: String = CrossLinkRelationType.reference.rawValue,
        targets: [CrossLinkEndpoint]
    ) throws -> [EntityCrossLink] {
        let cleanSourceSub = CrossLinkIDCodec.cleanSubId(sourceSubId)
        let cleanRel = {
            let trimmed = relationType.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? CrossLinkRelationType.reference.rawValue : trimmed
        }()
        let validTargets = targets.filter { target in
            !(target.kind == sourceKind && target.entityId == sourceId && target.subId == cleanSourceSub)
        }

        let now = Date()
        return try database.inTransaction { conn in
            let existing: [EntityCrossLink]
            if let cleanSourceSub {
                existing = try conn.query(
                    """
                    SELECT \(Self.selectColumns)
                    FROM entity_cross_links
                    WHERE source_kind = ? AND UPPER(source_id) = UPPER(?)
                      AND source_sub_id = ? AND relation_type = ?;
                    """,
                    params: [.text(sourceKind.rawValue), .uuid(sourceId), .text(cleanSourceSub), .text(cleanRel)],
                    map: Self.mapRow
                )
            } else {
                existing = try conn.query(
                    """
                    SELECT \(Self.selectColumns)
                    FROM entity_cross_links
                    WHERE source_kind = ? AND UPPER(source_id) = UPPER(?)
                      AND source_sub_id IS NULL AND relation_type = ?;
                    """,
                    params: [.text(sourceKind.rawValue), .uuid(sourceId), .text(cleanRel)],
                    map: Self.mapRow
                )
            }

            let existingByTarget = Dictionary(
                existing.map { ($0.targetEndpoint, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            var desiredSet = Set<CrossLinkEndpoint>()
            var finalLinks: [EntityCrossLink] = []

            for target in validTargets where desiredSet.insert(target).inserted {
                if let kept = existingByTarget[target] {
                    finalLinks.append(kept)
                } else {
                    let created = EntityCrossLink(
                        id: UUID(),
                        sourceKind: sourceKind,
                        sourceId: sourceId,
                        sourceSubId: cleanSourceSub,
                        targetKind: target.kind,
                        targetId: target.entityId,
                        targetSubId: target.subId,
                        relationType: cleanRel,
                        createdAt: now
                    )
                    try Self.insert(created, on: conn)
                    finalLinks.append(created)
                }
            }

            for old in existing where !desiredSet.contains(old.targetEndpoint) {
                try conn.run("DELETE FROM entity_cross_links WHERE id = ?;", params: [.uuid(old.id)])
            }

            return finalLinks
        }
    }

    /// Deletes a single cross-link by its primary key.
    @discardableResult
    public func deleteLink(id: UUID) throws -> Int {
        try database.inTransaction { conn in
            try conn.run("DELETE FROM entity_cross_links WHERE UPPER(id) = UPPER(?);", params: [.uuid(id)])
        }
    }

    /// Removes a specific directed cross-link matching the supplied endpoints and optional relation type.
    @discardableResult
    public func unlink(
        sourceKind: CrossLinkEntityKind,
        sourceId: UUID,
        sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind,
        targetId: UUID,
        targetSubId: String? = nil,
        relationType: String? = nil
    ) throws -> Int {
        let cleanSourceSub = CrossLinkIDCodec.cleanSubId(sourceSubId)
        let cleanTargetSub = CrossLinkIDCodec.cleanSubId(targetSubId)
        return try database.inTransaction { conn in
            var sql = """
            DELETE FROM entity_cross_links
            WHERE source_kind = ? AND UPPER(source_id) = UPPER(?)
              AND target_kind = ? AND UPPER(target_id) = UPPER(?)
            """
            var params: [SQLiteValue] = [
                .text(sourceKind.rawValue), .uuid(sourceId),
                .text(targetKind.rawValue), .uuid(targetId)
            ]
            if let cleanSourceSub {
                sql += " AND source_sub_id = ?"
                params.append(.text(cleanSourceSub))
            } else {
                sql += " AND source_sub_id IS NULL"
            }
            if let cleanTargetSub {
                sql += " AND target_sub_id = ?"
                params.append(.text(cleanTargetSub))
            } else {
                sql += " AND target_sub_id IS NULL"
            }
            if let relationType, !relationType.isEmpty {
                sql += " AND relation_type = ?"
                params.append(.text(relationType))
            }
            sql += ";"
            return try conn.run(sql, params: params)
        }
    }

    /// Cascade-cleans all incoming and outgoing cross-links referencing `(kind, id)` (and optional `subId`).
    @discardableResult
    public func deleteLinksForEntity(
        kind: CrossLinkEntityKind,
        id: UUID,
        subId: String? = nil
    ) throws -> Int {
        let cleanSub = CrossLinkIDCodec.cleanSubId(subId)
        return try database.inTransaction { conn in
            if let cleanSub {
                return try conn.run(
                    """
                    DELETE FROM entity_cross_links
                    WHERE (source_kind = ? AND UPPER(source_id) = UPPER(?) AND source_sub_id = ?)
                       OR (target_kind = ? AND UPPER(target_id) = UPPER(?) AND target_sub_id = ?);
                    """,
                    params: [
                        .text(kind.rawValue), .uuid(id), .text(cleanSub),
                        .text(kind.rawValue), .uuid(id), .text(cleanSub)
                    ]
                )
            }
            return try conn.run(
                """
                DELETE FROM entity_cross_links
                WHERE (source_kind = ? AND UPPER(source_id) = UPPER(?))
                   OR (target_kind = ? AND UPPER(target_id) = UPPER(?));
                """,
                params: [
                    .text(kind.rawValue), .uuid(id),
                    .text(kind.rawValue), .uuid(id)
                ]
            )
        }
    }

    /// Alias for `deleteLinksForEntity(kind:id:subId:)`.
    @discardableResult
    public func deleteLinks(
        for kind: CrossLinkEntityKind,
        id: UUID,
        subId: String? = nil
    ) throws -> Int {
        try deleteLinksForEntity(kind: kind, id: id, subId: subId)
    }

    /// Scans all persisted cross-links and deletes any link whose primary table-backed source or target entity
    /// has been permanently deleted (e.g. purged notes, deleted study documents/excerpts/flashcards, deleted block pages,
    /// deleted mind maps, deleted workspace databases/items, or deleted Draw.io diagrams).
    @discardableResult
    public func pruneOrphanedLinks() throws -> Int {
        try database.inTransaction { conn in
            let existingTables = Set(
                try conn.query("SELECT name FROM sqlite_master WHERE type = 'table';") { $0.string(0) }
            )
            var totalDeleted = 0

            let tableChecks: [(kind: CrossLinkEntityKind, table: String, extraFilter: String)] = [
                (.note, "notes", ""),
                (.studyDocument, "study_documents", ""),
                (.studyExcerpt, "study_excerpts", ""),
                (.studyFlashcard, "study_flashcards", ""),
                (.blockPage, "block_pages", ""),
                (.workspaceDatabase, "workspace_databases", ""),
                (.workspaceItem, "workspace_items", ""),
                (.mindMap, "mindmap_documents", ""),
                (.drawioDiagram, "drawio_diagrams", "")
            ]

            for check in tableChecks where existingTables.contains(check.table) {
                let deletedSource = try conn.run(
                    """
                    DELETE FROM entity_cross_links
                    WHERE source_kind = ?
                      AND NOT EXISTS (
                          SELECT 1 FROM \(check.table) t
                          WHERE UPPER(t.id) = UPPER(entity_cross_links.source_id)\(check.extraFilter)
                      );
                    """,
                    params: [.text(check.kind.rawValue)]
                )
                let deletedTarget = try conn.run(
                    """
                    DELETE FROM entity_cross_links
                    WHERE target_kind = ?
                      AND NOT EXISTS (
                          SELECT 1 FROM \(check.table) t
                          WHERE UPPER(t.id) = UPPER(entity_cross_links.target_id)\(check.extraFilter)
                      );
                    """,
                    params: [.text(check.kind.rawValue)]
                )
                totalDeleted += deletedSource + deletedTarget
            }

            return totalDeleted
        }
    }

    // MARK: - Internal SQL Helpers

    private static let selectColumns = """
    id, source_kind, source_id, source_sub_id, target_kind, target_id, target_sub_id, relation_type, created_at
    """

    private static func findMatchingLink(
        on conn: DatabaseConnection,
        sourceKind: CrossLinkEntityKind,
        sourceId: UUID,
        sourceSubId: String?,
        targetKind: CrossLinkEntityKind,
        targetId: UUID,
        targetSubId: String?,
        relationType: String
    ) throws -> EntityCrossLink? {
        var sql = """
        SELECT \(selectColumns)
        FROM entity_cross_links
        WHERE source_kind = ? AND UPPER(source_id) = UPPER(?)
          AND target_kind = ? AND UPPER(target_id) = UPPER(?)
          AND relation_type = ?
        """
        var params: [SQLiteValue] = [
            .text(sourceKind.rawValue), .uuid(sourceId),
            .text(targetKind.rawValue), .uuid(targetId),
            .text(relationType)
        ]
        if let sourceSubId {
            sql += " AND source_sub_id = ?"
            params.append(.text(sourceSubId))
        } else {
            sql += " AND source_sub_id IS NULL"
        }
        if let targetSubId {
            sql += " AND target_sub_id = ?"
            params.append(.text(targetSubId))
        } else {
            sql += " AND target_sub_id IS NULL"
        }
        sql += " LIMIT 1;"
        return try conn.queryOne(sql, params: params, map: mapRow)
    }

    private static func insert(_ link: EntityCrossLink, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO entity_cross_links (
                id, source_kind, source_id, source_sub_id,
                target_kind, target_id, target_sub_id,
                relation_type, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            params: [
                .uuid(link.id),
                .text(link.sourceKind.rawValue),
                .uuid(link.sourceId),
                .optionalText(link.sourceSubId),
                .text(link.targetKind.rawValue),
                .uuid(link.targetId),
                .optionalText(link.targetSubId),
                .text(link.relationType),
                .date(link.createdAt)
            ]
        )
    }

    private static func mapRow(_ row: SQLiteRow) throws -> EntityCrossLink {
        let id = CrossLinkIDCodec.resolveUUID(row.string(0))
        let rawSourceKind = row.string(1)
        guard let sourceKind = CrossLinkEntityKind.parse(rawSourceKind) else {
            throw CrossLinkRepositoryError.invalidEntityKind(rawSourceKind)
        }
        let sourceId = CrossLinkIDCodec.resolveUUID(row.string(2))
        let sourceSubId = row.optionalString(3)
        let rawTargetKind = row.string(4)
        guard let targetKind = CrossLinkEntityKind.parse(rawTargetKind) else {
            throw CrossLinkRepositoryError.invalidEntityKind(rawTargetKind)
        }
        let targetId = CrossLinkIDCodec.resolveUUID(row.string(5))
        let targetSubId = row.optionalString(6)
        let relationType = row.string(7)
        let createdAt = row.date(8)

        return EntityCrossLink(
            id: id,
            sourceKind: sourceKind,
            sourceId: sourceId,
            sourceSubId: sourceSubId,
            targetKind: targetKind,
            targetId: targetId,
            targetSubId: targetSubId,
            relationType: relationType,
            createdAt: createdAt
        )
    }

    private static func lookupCounterpartMetadata(
        for endpoint: CrossLinkEndpoint,
        unlockedNoteIds: Set<UUID>,
        on conn: DatabaseConnection
    ) throws -> (title: String, subtitle: String, iconName: String, isRedactedLocked: Bool) {
        switch endpoint.kind {
        case .note:
            if let row: (title: String, snippet: String, isLocked: Bool, isDeleted: Bool) = try conn.queryOne(
                "SELECT title, snippet, is_locked, is_deleted FROM notes WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { ($0.string(0), $0.string(1), $0.bool(2), $0.bool(3)) }
            ) {
                let redacted = row.isLocked && !unlockedNoteIds.contains(endpoint.entityId)
                if redacted {
                    return ("Locked Note", "Protected", "lock.fill", true)
                }
                let cleanTitle = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let sub = row.isDeleted ? "Recently Deleted" : row.snippet
                return (cleanTitle.isEmpty ? "Untitled Note" : cleanTitle, sub, "doc.text", false)
            }
            return ("Deleted Note", "", "doc.text", false)

        case .studyDocument:
            if let row: (title: String, format: String, pageCount: Int) = try conn.queryOne(
                "SELECT title, format, page_count FROM study_documents WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { ($0.string(0), $0.string(1), $0.int(2)) }
            ) {
                return (
                    row.title.isEmpty ? "Study Document" : row.title,
                    "\(row.format.uppercased()) · \(row.pageCount)p",
                    "book.pages",
                    false
                )
            }
            return ("Study Document", "", "book.pages", false)

        case .studyExcerpt:
            if let row: (cardTitle: String, quoteText: String, pageIndex: Int) = try conn.queryOne(
                "SELECT card_title, quote_text, page_index FROM study_excerpts WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { ($0.string(0), $0.string(1), $0.int(2)) }
            ) {
                let headline = row.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = String(row.quoteText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
                let resolvedTitle = !headline.isEmpty ? headline : (!fallback.isEmpty ? fallback : "Study Excerpt")
                return (resolvedTitle, "P.\(row.pageIndex + 1)", "highlighter", false)
            }
            return ("Study Excerpt", "", "highlighter", false)

        case .studyFlashcard:
            if let row: (front: String, deck: String) = try conn.queryOne(
                "SELECT front, deck_name FROM study_flashcards WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { ($0.string(0), $0.string(1)) }
            ) {
                let cleanFront = String(row.front.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
                return (cleanFront.isEmpty ? "Flashcard" : cleanFront, row.deck, "rectangle.on.rectangle.angled", false)
            }
            return ("Flashcard", "", "rectangle.on.rectangle.angled", false)

        case .blockPage:
            if let row: (title: String, icon: String, isDeleted: Bool) = try conn.queryOne(
                "SELECT title, icon, is_deleted FROM block_pages WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { ($0.string(0), $0.string(1), $0.bool(2)) }
            ) {
                let cleanTitle = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let icon = row.icon.isEmpty ? "doc.richtext" : row.icon
                return (
                    cleanTitle.isEmpty ? "Untitled Page" : cleanTitle,
                    row.isDeleted ? "Trash" : "Workspace Page",
                    icon,
                    false
                )
            }
            return ("Workspace Page", "", "doc.richtext", false)

        case .workspaceDatabase:
            if let row: (title: String, icon: String) = try conn.queryOne(
                "SELECT title, icon FROM workspace_databases WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { ($0.string(0), $0.string(1)) }
            ) {
                return (
                    row.title.isEmpty ? "Untitled Database" : row.title,
                    "Structured Database",
                    row.icon.isEmpty ? "tablecells" : row.icon,
                    false
                )
            }
            return ("Database", "", "tablecells", false)

        case .workspaceItem:
            if let title = try conn.queryOne(
                "SELECT title FROM workspace_items WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { $0.string(0) }
            ) {
                return (title.isEmpty ? "Untitled Item" : title, "Database Item", "checklist", false)
            }
            return ("Database Item", "", "checklist", false)

        case .mindMap, .mindMapNode:
            if let row: (title: String, icon: String, nodeCount: Int) = try conn.queryOne(
                "SELECT title, icon, node_count FROM mindmap_documents WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { ($0.string(0), $0.string(1), $0.int(2)) }
            ) {
                let sub = endpoint.kind == .mindMapNode
                    ? (endpoint.subId.map { "Topic · \($0)" } ?? "Mind Map Topic")
                    : "\(row.nodeCount) topics"
                return (
                    row.title.isEmpty ? "Untitled Mind Map" : row.title,
                    sub,
                    row.icon.isEmpty ? "arrow.triangle.branch" : row.icon,
                    false
                )
            }
            return (endpoint.kind.displayName, endpoint.subId ?? "", endpoint.kind.systemImage, false)

        case .drawioDiagram:
            if let row: (title: String, icon: String) = try conn.queryOne(
                "SELECT title, icon FROM drawio_diagrams WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(endpoint.entityId)],
                map: { ($0.string(0), $0.string(1)) }
            ) {
                return (
                    row.title.isEmpty ? "Untitled Diagram" : row.title,
                    endpoint.subId ?? "Draw.io Diagram",
                    row.icon.isEmpty ? "flowchart" : row.icon,
                    false
                )
            }
            return ("Draw.io Diagram", "", "flowchart", false)
        }
    }
}
