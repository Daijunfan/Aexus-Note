import Foundation

public enum CrossLinkRepositoryError: Error, LocalizedError, Sendable {
    case selfReferenceNotAllowed
    case invalidEntityKind(String)
    public var errorDescription: String? {
        switch self {
        case .selfReferenceNotAllowed: return "Cannot link an identical entity endpoint to itself."
        case .invalidEntityKind(let raw): return "Invalid cross-link entity kind: \(raw)"
        }
    }
}

/// Thread-safe SQLite repository powering bidirectional provenance & cross-links (`entity_cross_links` in Schema v6+).
public final class CrossLinkRepository: @unchecked Sendable {
    public let database: DatabaseManager
    public init(database: DatabaseManager, ensureSchema: Bool = true) {
        self.database = database
        _ = ensureSchema
    }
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
        CREATE INDEX IF NOT EXISTS idx_cross_links_source ON entity_cross_links(source_kind, source_id);
        CREATE INDEX IF NOT EXISTS idx_cross_links_target ON entity_cross_links(target_kind, target_id);
        """)
    }

    // MARK: - 1. Idempotent Link Creation
    @discardableResult public func link(
        sourceKind: CrossLinkEntityKind, sourceId: UUID, sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind, targetId: UUID, targetSubId: String? = nil,
        relationType: String = CrossLinkRelationType.reference.rawValue
    ) throws -> EntityCrossLink {
        let cleanSourceSub = CrossLinkIDCodec.cleanSubId(sourceSubId)
        let cleanTargetSub = CrossLinkIDCodec.cleanSubId(targetSubId)
        let trimmed = relationType.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRelation = trimmed.isEmpty ? CrossLinkRelationType.reference.rawValue : trimmed
        if sourceKind == targetKind && sourceId == targetId && cleanSourceSub == cleanTargetSub {
            throw CrossLinkRepositoryError.selfReferenceNotAllowed
        }
        let now = Date()
        return try database.inTransaction { conn in
            if let existing = try Self.findMatchingLink(
                on: conn, sourceKind: sourceKind, sourceId: sourceId, sourceSubId: cleanSourceSub,
                targetKind: targetKind, targetId: targetId, targetSubId: cleanTargetSub, relationType: cleanRelation
            ) { return existing }
            let created = EntityCrossLink(
                id: UUID(), sourceKind: sourceKind, sourceId: sourceId, sourceSubId: cleanSourceSub,
                targetKind: targetKind, targetId: targetId, targetSubId: cleanTargetSub,
                relationType: cleanRelation, createdAt: now
            )
            try Self.insert(created, on: conn)
            return created
        }
    }
    @discardableResult public func link(
        sourceKind: CrossLinkEntityKind, sourceId: UUID, sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind, targetId: UUID, targetSubId: String? = nil,
        relation: CrossLinkRelationType
    ) throws -> EntityCrossLink {
        try link(
            sourceKind: sourceKind, sourceId: sourceId, sourceSubId: sourceSubId,
            targetKind: targetKind, targetId: targetId, targetSubId: targetSubId,
            relationType: relation.rawValue
        )
    }
    @discardableResult public func link(from source: CrossLinkEndpoint, to target: CrossLinkEndpoint, relation: CrossLinkRelationType = .reference) throws -> EntityCrossLink {
        try link(
            sourceKind: source.kind, sourceId: source.entityId, sourceSubId: source.subId,
            targetKind: target.kind, targetId: target.entityId, targetSubId: target.subId,
            relationType: relation.rawValue
        )
    }
    @discardableResult public func createLink(_ candidate: EntityCrossLink) throws -> EntityCrossLink {
        let cleanSourceSub = CrossLinkIDCodec.cleanSubId(candidate.sourceSubId)
        let cleanTargetSub = CrossLinkIDCodec.cleanSubId(candidate.targetSubId)
        if candidate.sourceKind == candidate.targetKind && candidate.sourceId == candidate.targetId && cleanSourceSub == cleanTargetSub {
            throw CrossLinkRepositoryError.selfReferenceNotAllowed
        }
        return try database.inTransaction { conn in
            if let existing = try Self.findMatchingLink(
                on: conn, sourceKind: candidate.sourceKind, sourceId: candidate.sourceId, sourceSubId: cleanSourceSub,
                targetKind: candidate.targetKind, targetId: candidate.targetId, targetSubId: cleanTargetSub, relationType: candidate.relationType
            ) { return existing }
            if let byPrimaryKey = (try conn.queryOne(
                "SELECT \(Self.selectColumns) FROM entity_cross_links WHERE UPPER(id) = UPPER(?);",
                params: [.uuid(candidate.id)], map: Self.mapRowOrNil
            )) ?? nil { return byPrimaryKey }
            try Self.insert(candidate, on: conn)
            return candidate
        }
    }
    @discardableResult public func upsertLink(_ candidate: EntityCrossLink) throws -> EntityCrossLink { try createLink(candidate) }
    @discardableResult public func createLink(source: CrossLinkEndpoint, target: CrossLinkEndpoint, relationType: String) throws -> EntityCrossLink {
        try link(
            sourceKind: source.kind, sourceId: source.entityId, sourceSubId: source.subId,
            targetKind: target.kind, targetId: target.entityId, targetSubId: target.subId,
            relationType: relationType
        )
    }
    @discardableResult public func createLink(
        sourceKind: CrossLinkEntityKind, sourceId: UUID, sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind, targetId: UUID, targetSubId: String? = nil,
        relationType: String = CrossLinkRelationType.reference.rawValue
    ) throws -> EntityCrossLink {
        try link(
            sourceKind: sourceKind, sourceId: sourceId, sourceSubId: sourceSubId,
            targetKind: targetKind, targetId: targetId, targetSubId: targetSubId,
            relationType: relationType
        )
    }

    // MARK: - 2. Bidirectional & Scoped Queries
    public func links(for kind: CrossLinkEntityKind, id: UUID, subId: String? = nil) throws -> [EntityCrossLink] {
        let cleanSub = CrossLinkIDCodec.cleanSubId(subId)
        return try database.read { try Self.links(for: kind, id: id, cleanSub: cleanSub, on: $0) }
    }
    private static func links(for kind: CrossLinkEntityKind, id: UUID, cleanSub: String?, on conn: DatabaseConnection) throws -> [EntityCrossLink] {
        let srcFilter = cleanSub != nil ? "source_kind = ? AND UPPER(source_id) = UPPER(?) AND source_sub_id = ?" : "source_kind = ? AND UPPER(source_id) = UPPER(?)"
        let dstFilter = cleanSub != nil ? "target_kind = ? AND UPPER(target_id) = UPPER(?) AND target_sub_id = ?" : "target_kind = ? AND UPPER(target_id) = UPPER(?)"
        let side: [SQLiteValue] = cleanSub.map { [.text(kind.rawValue), .uuid(id), .text($0)] } ?? [.text(kind.rawValue), .uuid(id)]
        return try conn.query(
            "SELECT \(selectColumns) FROM entity_cross_links WHERE \(srcFilter) UNION SELECT \(selectColumns) FROM entity_cross_links WHERE \(dstFilter) ORDER BY created_at DESC, id ASC;",
            params: side + side, map: mapRowOrNil
        ).compactMap { $0 }
    }
    public func links(for kind: CrossLinkEntityKind, rawId: String, subId: String? = nil) throws -> [EntityCrossLink] {
        try links(for: kind, id: CrossLinkIDCodec.resolveUUID(rawId), subId: subId)
    }
    public func outgoingLinks(from kind: CrossLinkEntityKind, id: UUID, targetKind: CrossLinkEntityKind? = nil, relationType: String? = nil) throws -> [EntityCrossLink] {
        try directionalLinks(columnPrefix: "source", oppositePrefix: "target", kind: kind, id: id, otherKind: targetKind, relationType: relationType)
    }
    public func incomingLinks(to kind: CrossLinkEntityKind, id: UUID, sourceKind: CrossLinkEntityKind? = nil, relationType: String? = nil) throws -> [EntityCrossLink] {
        try directionalLinks(columnPrefix: "target", oppositePrefix: "source", kind: kind, id: id, otherKind: sourceKind, relationType: relationType)
    }
    private func directionalLinks(
        columnPrefix: String, oppositePrefix: String, kind: CrossLinkEntityKind, id: UUID,
        otherKind: CrossLinkEntityKind?, relationType: String?
    ) throws -> [EntityCrossLink] {
        try database.read { conn in
            var sql = "SELECT \(Self.selectColumns) FROM entity_cross_links WHERE \(columnPrefix)_kind = ? AND UPPER(\(columnPrefix)_id) = UPPER(?)"
            var params: [SQLiteValue] = [.text(kind.rawValue), .uuid(id)]
            if let otherKind { sql += " AND \(oppositePrefix)_kind = ?"; params.append(.text(otherKind.rawValue)) }
            if let relationType, !relationType.isEmpty { sql += " AND relation_type = ?"; params.append(.text(relationType)) }
            sql += " ORDER BY created_at DESC, id ASC;"
            return try conn.query(sql, params: params, map: Self.mapRowOrNil).compactMap { $0 }
        }
    }
    public func fetchAllLinks() throws -> [EntityCrossLink] {
        try database.read { conn in
            try conn.query("SELECT \(Self.selectColumns) FROM entity_cross_links ORDER BY created_at DESC, id ASC;", map: Self.mapRowOrNil).compactMap { $0 }
        }
    }
    public func graphLinks(scopedTo scope: CrossLinkEndpoint? = nil) throws -> [EntityCrossLink] {
        let isMindMapScope = scope.map { $0.kind == .mindMap || $0.kind == .mindMapNode } ?? false
        return try database.readTransaction { conn in
            let candidates: [EntityCrossLink] = if let scope, !isMindMapScope {
                try Self.links(for: scope.kind, id: scope.entityId, cleanSub: CrossLinkIDCodec.cleanSubId(scope.subId), on: conn)
            } else {
                try conn.query("SELECT \(Self.selectColumns) FROM entity_cross_links ORDER BY created_at DESC, id ASC;", map: Self.mapRowOrNil).compactMap { $0 }
            }
            var cache: [CrossLinkEndpoint: CrossLinkEndpoint?] = [:]
            var maps: [UUID: MindMapDocument?] = [:]
            func resolved(_ endpoint: CrossLinkEndpoint) throws -> CrossLinkEndpoint? {
                guard endpoint.kind == .mindMap || endpoint.kind == .mindMapNode else { return endpoint }
                if let cached = cache[endpoint] { return cached }
                let result = try MindMapRepository.resolveLinkTarget(endpoint, on: conn, documents: &maps).map {
                    CrossLinkEndpoint(kind: .mindMap, id: $0.document.id, subId: $0.topic?.id.uuidString)
                }
                cache.updateValue(result, forKey: endpoint)
                return result
            }
            let mindMapScope = try isMindMapScope ? scope.flatMap(resolved) : nil
            if isMindMapScope && mindMapScope == nil { return [] }
            let scopedTopicIds: Set<UUID> = mindMapScope.map { endpoint in
                if let topic = endpoint.subId.flatMap(UUID.init(uuidString:)) { return [topic] }
                return Set((maps[endpoint.entityId] ?? nil)?.nodes.map(\.id) ?? [])
            } ?? []
            func matches(_ ep: CrossLinkEndpoint, _ s: CrossLinkEndpoint) -> Bool {
                ep.kind == s.kind && ep.entityId == s.entityId && (s.subId == nil || ep.subId == s.subId)
            }
            func couldMatch(_ ep: CrossLinkEndpoint, _ s: CrossLinkEndpoint) -> Bool {
                guard ep.kind == .mindMap || ep.kind == .mindMapNode else { return false }
                return (ep.kind == .mindMapNode && ep.subId == nil) ? scopedTopicIds.contains(ep.entityId) : ep.entityId == s.entityId
            }
            return try candidates.compactMap { edge in
                if let mindMapScope, !couldMatch(edge.sourceEndpoint, mindMapScope), !couldMatch(edge.targetEndpoint, mindMapScope) { return nil }
                guard let source = try resolved(edge.sourceEndpoint), let target = try resolved(edge.targetEndpoint) else { return nil }
                if let mindMapScope, !matches(source, mindMapScope), !matches(target, mindMapScope) { return nil }
                var link = edge
                (link.sourceKind, link.sourceId, link.sourceSubId) = (source.kind, source.entityId, source.subId)
                (link.targetKind, link.targetId, link.targetSubId) = (target.kind, target.entityId, target.subId)
                return link
            }
        }
    }
    public func relatedEntities(for kind: CrossLinkEntityKind, id: UUID, filteringKind: CrossLinkEntityKind? = nil) throws -> [CrossLinkEndpoint] {
        var seen = Set<CrossLinkEndpoint>()
        return try links(for: kind, id: id).compactMap { edge in
            guard let counterpart = edge.counterpart(for: kind, id: id),
                  filteringKind == nil || counterpart.kind == filteringKind,
                  seen.insert(counterpart).inserted else { return nil }
            return counterpart
        }
    }
    public func resolvedBacklinks(for kind: CrossLinkEntityKind, id: UUID, unlockedNoteIds: Set<UUID> = []) throws -> [ResolvedCrossLinkSummary] {
        try AexusPerfMetrics.shared.measure(.crossLinkResolve) {
            try database.readTransaction { try Self.resolvedBacklinks(for: kind, id: id, unlockedNoteIds: unlockedNoteIds, on: $0) }
        }
    }
    internal static func resolvedBacklinks(
        for kind: CrossLinkEntityKind, id: UUID, unlockedNoteIds: Set<UUID> = [], on conn: DatabaseConnection
    ) throws -> [ResolvedCrossLinkSummary] {
        let edges = try Self.links(for: kind, id: id, cleanSub: nil, on: conn)
        guard !edges.isEmpty else { return [] }
        let endpoints = Set(edges.map { ($0.sourceKind == kind && $0.sourceId == id) ? $0.targetEndpoint : $0.sourceEndpoint })
        let scalarRows = try Self.prefetchScalarMetadata(for: endpoints, on: conn)
        var metadataCache: [CrossLinkEndpoint: (title: String, subtitle: String, iconName: String, isRedactedLocked: Bool)] = [:]
        var maps: [UUID: MindMapDocument?] = [:]
        var pages: [UUID: BlockPage?] = [:]
        metadataCache.reserveCapacity(edges.count)
        return try edges.map { edge in
            let isOutgoing = edge.sourceKind == kind && edge.sourceId == id
            let counterpart = isOutgoing ? edge.targetEndpoint : edge.sourceEndpoint
            let meta = try metadataCache[counterpart] ?? {
                let resolved = try Self.lookupCounterpartMetadata(
                    for: counterpart, unlockedNoteIds: unlockedNoteIds, on: conn,
                    scalarRows: scalarRows, maps: &maps, pages: &pages
                )
                metadataCache[counterpart] = resolved
                return resolved
            }()
            return ResolvedCrossLinkSummary(
                link: edge, direction: isOutgoing ? .outgoing : .incoming, counterpart: counterpart,
                title: meta.title, subtitle: meta.subtitle, iconName: meta.iconName, isRedactedLocked: meta.isRedactedLocked
            )
        }
    }
    public func displayTitles(for endpoints: Set<CrossLinkEndpoint>) throws -> [CrossLinkEndpoint: String] {
        guard !endpoints.isEmpty else { return [:] }
        return try database.readTransaction { conn in
            let scalarRows = try Self.prefetchScalarMetadata(for: endpoints, on: conn)
            var maps: [UUID: MindMapDocument?] = [:]
            var pages: [UUID: BlockPage?] = [:]
            return try endpoints.reduce(into: [:]) { titles, endpoint in
                titles[endpoint] = try Self.lookupCounterpartMetadata(
                    for: endpoint, unlockedNoteIds: [], on: conn, scalarRows: scalarRows, maps: &maps, pages: &pages
                ).title
            }
        }
    }

    // MARK: - 3. Atomic Outgoing Sync & Cascade Cleanup
    @discardableResult public func replaceOutgoingLinks(
        sourceKind: CrossLinkEntityKind, sourceId: UUID, sourceSubId: String? = nil,
        relationType: String = CrossLinkRelationType.reference.rawValue, targets: [CrossLinkEndpoint]
    ) throws -> [EntityCrossLink] {
        let cleanSourceSub = CrossLinkIDCodec.cleanSubId(sourceSubId)
        let trimmed = relationType.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRel = trimmed.isEmpty ? CrossLinkRelationType.reference.rawValue : trimmed
        let validTargets = targets.filter { !($0.kind == sourceKind && $0.entityId == sourceId && $0.subId == cleanSourceSub) }
        let now = Date()
        return try database.inTransaction { conn in
            let subClause = cleanSourceSub != nil ? "source_sub_id = ?" : "source_sub_id IS NULL"
            var params: [SQLiteValue] = [.text(sourceKind.rawValue), .uuid(sourceId)]
            if let cleanSourceSub { params.append(.text(cleanSourceSub)) }
            params.append(.text(cleanRel))
            let existing = try conn.query(
                "SELECT \(Self.selectColumns) FROM entity_cross_links WHERE source_kind = ? AND UPPER(source_id) = UPPER(?) AND \(subClause) AND relation_type = ?;",
                params: params, map: Self.mapRowOrNil
            ).compactMap { $0 }
            let existingByTarget = Dictionary(existing.map { ($0.targetEndpoint, $0) }, uniquingKeysWith: { first, _ in first })
            var desiredSet = Set<CrossLinkEndpoint>()
            var finalLinks: [EntityCrossLink] = []
            for target in validTargets where desiredSet.insert(target).inserted {
                if let kept = existingByTarget[target] {
                    finalLinks.append(kept)
                } else {
                    let created = EntityCrossLink(
                        id: UUID(), sourceKind: sourceKind, sourceId: sourceId, sourceSubId: cleanSourceSub,
                        targetKind: target.kind, targetId: target.entityId, targetSubId: target.subId,
                        relationType: cleanRel, createdAt: now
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
    @discardableResult public func deleteLink(id: UUID) throws -> Int {
        try database.inTransaction { try $0.run("DELETE FROM entity_cross_links WHERE UPPER(id) = UPPER(?);", params: [.uuid(id)]) }
    }
    @discardableResult public func unlink(
        sourceKind: CrossLinkEntityKind, sourceId: UUID, sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind, targetId: UUID, targetSubId: String? = nil,
        relationType: String? = nil
    ) throws -> Int {
        let cleanSourceSub = CrossLinkIDCodec.cleanSubId(sourceSubId)
        let cleanTargetSub = CrossLinkIDCodec.cleanSubId(targetSubId)
        return try database.inTransaction { conn in
            var sql = "DELETE FROM entity_cross_links WHERE source_kind = ? AND UPPER(source_id) = UPPER(?) AND target_kind = ? AND UPPER(target_id) = UPPER(?)"
            var params: [SQLiteValue] = [.text(sourceKind.rawValue), .uuid(sourceId), .text(targetKind.rawValue), .uuid(targetId)]
            Self.appendSubFilter(&sql, &params, column: "source_sub_id", value: cleanSourceSub)
            Self.appendSubFilter(&sql, &params, column: "target_sub_id", value: cleanTargetSub)
            if let relationType, !relationType.isEmpty { sql += " AND relation_type = ?"; params.append(.text(relationType)) }
            return try conn.run(sql + ";", params: params)
        }
    }
    @discardableResult public func deleteLinksForEntity(kind: CrossLinkEntityKind, id: UUID, subId: String? = nil) throws -> Int {
        let cleanSub = CrossLinkIDCodec.cleanSubId(subId)
        return try database.inTransaction { conn in
            let subSrc = cleanSub != nil ? " AND source_sub_id = ?" : ""
            let subDst = cleanSub != nil ? " AND target_sub_id = ?" : ""
            let side: [SQLiteValue] = cleanSub.map { [.text(kind.rawValue), .uuid(id), .text($0)] } ?? [.text(kind.rawValue), .uuid(id)]
            return try conn.run(
                "DELETE FROM entity_cross_links WHERE (source_kind = ? AND UPPER(source_id) = UPPER(?)\(subSrc)) OR (target_kind = ? AND UPPER(target_id) = UPPER(?)\(subDst));",
                params: side + side
            )
        }
    }
    @discardableResult public func deleteLinks(for kind: CrossLinkEntityKind, id: UUID, subId: String? = nil) throws -> Int {
        try deleteLinksForEntity(kind: kind, id: id, subId: subId)
    }
    public func fetchUnsupportedKindLinkIDs() throws -> [String] {
        try database.read { conn in
            let rows: [(String, String, String)] = try conn.query(
                "SELECT id, source_kind, target_kind FROM entity_cross_links ORDER BY created_at DESC, id ASC;"
            ) { ($0.string(0), $0.string(1), $0.string(2)) }
            return rows.compactMap { CrossLinkEntityKind.parse($0.1) == nil || CrossLinkEntityKind.parse($0.2) == nil ? $0.0 : nil }
        }
    }
    @discardableResult public func pruneOrphanedLinks() throws -> Int {
        try database.inTransaction { conn in
            let existingTables = Set(try conn.query("SELECT name FROM sqlite_master WHERE type = 'table';") { $0.string(0) })
            var totalDeleted = 0
            let rawRows: [(String, String, String)] = try conn.query("SELECT id, source_kind, target_kind FROM entity_cross_links;") {
                ($0.string(0), $0.string(1), $0.string(2))
            }
            for row in rawRows where CrossLinkEntityKind.parse(row.1) == nil || CrossLinkEntityKind.parse(row.2) == nil {
                totalDeleted += try conn.run("DELETE FROM entity_cross_links WHERE id = ?;", params: [.text(row.0)])
            }
            let tableChecks: [(CrossLinkEntityKind, String)] = [
                (.note, "notes"), (.blockPage, "block_pages"), (.workspaceDatabase, "workspace_databases"),
                (.workspaceItem, "workspace_items"), (.mindMap, "mindmap_documents"), (.drawioDiagram, "drawio_diagrams")
            ]
            for (kind, table) in tableChecks where existingTables.contains(table) {
                for side in ["source", "target"] {
                    totalDeleted += try conn.run(
                        "DELETE FROM entity_cross_links WHERE \(side)_kind = ? AND NOT EXISTS (SELECT 1 FROM \(table) t WHERE UPPER(t.id) = UPPER(entity_cross_links.\(side)_id));",
                        params: [.text(kind.rawValue)]
                    )
                }
            }
            return totalDeleted
        }
    }

    // MARK: - Internal SQL Helpers
    private static let selectColumns = "id, source_kind, source_id, source_sub_id, target_kind, target_id, target_sub_id, relation_type, created_at"
    private static func appendSubFilter(_ sql: inout String, _ params: inout [SQLiteValue], column: String, value: String?) {
        if let value { sql += " AND \(column) = ?"; params.append(.text(value)) }
        else { sql += " AND \(column) IS NULL" }
    }
    private static func findMatchingLink(
        on conn: DatabaseConnection, sourceKind: CrossLinkEntityKind, sourceId: UUID, sourceSubId: String?,
        targetKind: CrossLinkEntityKind, targetId: UUID, targetSubId: String?, relationType: String
    ) throws -> EntityCrossLink? {
        var sql = "SELECT \(selectColumns) FROM entity_cross_links WHERE source_kind = ? AND UPPER(source_id) = UPPER(?) AND target_kind = ? AND UPPER(target_id) = UPPER(?) AND relation_type = ?"
        var params: [SQLiteValue] = [.text(sourceKind.rawValue), .uuid(sourceId), .text(targetKind.rawValue), .uuid(targetId), .text(relationType)]
        appendSubFilter(&sql, &params, column: "source_sub_id", value: sourceSubId)
        appendSubFilter(&sql, &params, column: "target_sub_id", value: targetSubId)
        return (try conn.queryOne(sql + " LIMIT 1;", params: params, map: mapRowOrNil)) ?? nil
    }
    private static func insert(_ link: EntityCrossLink, on conn: DatabaseConnection) throws {
        try conn.run(
            "INSERT INTO entity_cross_links (id, source_kind, source_id, source_sub_id, target_kind, target_id, target_sub_id, relation_type, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);",
            params: [
                .uuid(link.id), .text(link.sourceKind.rawValue), .uuid(link.sourceId), .optionalText(link.sourceSubId),
                .text(link.targetKind.rawValue), .uuid(link.targetId), .optionalText(link.targetSubId),
                .text(link.relationType), .date(link.createdAt)
            ]
        )
    }
    private static func mapRowOrNil(_ row: SQLiteRow) -> EntityCrossLink? {
        guard let sourceKind = CrossLinkEntityKind.parse(row.string(1)),
              let targetKind = CrossLinkEntityKind.parse(row.string(4)) else { return nil }
        return EntityCrossLink(
            id: CrossLinkIDCodec.resolveUUID(row.string(0)), sourceKind: sourceKind,
            sourceId: CrossLinkIDCodec.resolveUUID(row.string(2)), sourceSubId: row.optionalString(3),
            targetKind: targetKind, targetId: CrossLinkIDCodec.resolveUUID(row.string(5)),
            targetSubId: row.optionalString(6), relationType: row.string(7), createdAt: row.date(8)
        )
    }
    private static func lookupCounterpartMetadata(
        for endpoint: CrossLinkEndpoint, unlockedNoteIds: Set<UUID>, on conn: DatabaseConnection,
        scalarRows: ScalarMetadataRows, maps: inout [UUID: MindMapDocument?], pages: inout [UUID: BlockPage?]
    ) throws -> (title: String, subtitle: String, iconName: String, isRedactedLocked: Bool) {
        switch endpoint.kind {
        case .note:
            guard let row = scalarRows.notes[endpoint.entityId] else { return ("Deleted Note", "", "doc.text", false) }
            if row.isLocked && !unlockedNoteIds.contains(endpoint.entityId) { return ("Locked Note", "Protected", "lock.fill", true) }
            let cleanTitle = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return (cleanTitle.isEmpty ? "Untitled Note" : cleanTitle, row.isDeleted ? "Recently Deleted" : row.snippet, "doc.text", false)
        case .blockPage:
            if let blockId = endpoint.subId.flatMap(UUID.init(uuidString:)) {
                let page: BlockPage?
                if let cached = pages[endpoint.entityId] {
                    page = cached
                } else {
                    let fetched = try BlockPageRepository.fetchPage(id: endpoint.entityId, on: conn)
                    pages.updateValue(fetched, forKey: endpoint.entityId)
                    page = fetched
                }
                if let page, let block = BlockTreeEngine.findBlock(id: blockId, in: page.blocks) {
                    let text = block.ownPlainText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    let name = text.isEmpty ? block.type.displayName : String(text.prefix(72))
                    return ("\(name) · \(page.displayTitle)", page.isDeleted ? "Trash" : block.type.displayName, block.type.systemImage, false)
                }
            }
            guard let row = scalarRows.blockPages[endpoint.entityId] else { return ("Workspace Page", "", "doc.richtext", false) }
            let cleanTitle = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return (cleanTitle.isEmpty ? "Untitled Page" : cleanTitle, row.isDeleted ? "Trash" : "Workspace Page", row.icon.isEmpty ? "doc.richtext" : row.icon, false)
        case .workspaceDatabase:
            guard let row = scalarRows.workspaceDatabases[endpoint.entityId] else { return ("Database", "", "tablecells", false) }
            return (row.title.isEmpty ? "Untitled Database" : row.title, "Structured Database", row.icon.isEmpty ? "tablecells" : row.icon, false)
        case .workspaceItem:
            guard let title = scalarRows.workspaceItems[endpoint.entityId] else { return ("Database Item", "", "checklist", false) }
            return (title.isEmpty ? "Untitled Item" : title, "Database Item", "checklist", false)
        case .mindMap, .mindMapNode:
            if let target = try MindMapRepository.resolveLinkTarget(endpoint, on: conn, documents: &maps) {
                let map = target.document
                return (
                    target.topic?.displayTitle ?? (map.title.isEmpty ? "Untitled Mind Map" : map.title),
                    target.topic == nil ? "\(map.nodeCount) topics" : map.title,
                    map.icon.isEmpty ? "arrow.triangle.branch" : map.icon, false
                )
            }
            let missing = endpoint.kind == .mindMapNode || endpoint.subId != nil ? "Missing Mind Map Topic" : "Missing Mind Map"
            return (missing, "", endpoint.kind.systemImage, false)
        case .drawioDiagram:
            guard let row = scalarRows.drawioDiagrams[endpoint.entityId] else { return ("Aexus Pad Diagram", "", "flowchart", false) }
            return (row.title.isEmpty ? "Untitled Diagram" : row.title, endpoint.subId ?? "Aexus Pad Diagram", row.icon.isEmpty ? "flowchart" : row.icon, false)
        }
    }
}
