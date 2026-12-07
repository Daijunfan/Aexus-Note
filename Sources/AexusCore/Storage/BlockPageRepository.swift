import Foundation

public enum BlockPageRepositoryError: Error, LocalizedError, Sendable {
    case pageNotFound(UUID), syncedSourceNotFound(UUID), cyclicParentHierarchy(pageId: UUID, targetParentId: UUID), invalidSyncedSelection(String)
    public var errorDescription: String? {
        switch self {
        case .pageNotFound(let id): return "Block page not found: \(id.uuidString)"
        case .syncedSourceNotFound(let id): return "Synced block source not found: \(id.uuidString)"
        case .cyclicParentHierarchy: return "Cannot move a page inside itself or one of its subpages."
        case .invalidSyncedSelection(let msg): return msg
        }
    }
}

/// Thread-safe SQLite repository powering hierarchical Block Pages, Templates, Trash/Restore, and Synced Blocks (`block_pages`).
public final class BlockPageRepository: @unchecked Sendable {
    public let database: DatabaseManager
    private static let selectColumns = "id, parent_page_id, folder_id, title, icon, cover_style, is_favorite, is_template, is_full_width, is_deleted, blocks_json, properties_json, linked_note_id, sort_order, created_at, updated_at"
    private static let epochEncoderKey = "com.aexus.core.blockpage.json.encoder.epoch"
    private static let epochDecoderKey = "com.aexus.core.blockpage.json.decoder.epoch"
    private static func makeEncoder() -> JSONEncoder {
        if let cached = Thread.current.threadDictionary[epochEncoderKey] as? JSONEncoder { return cached }
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; Thread.current.threadDictionary[epochEncoderKey] = e; return e
    }
    private static func makeDecoder() -> JSONDecoder {
        if let cached = Thread.current.threadDictionary[epochDecoderKey] as? JSONDecoder { return cached }
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; Thread.current.threadDictionary[epochDecoderKey] = d; return d
    }
    public init(database: DatabaseManager) { self.database = database }

    // MARK: - Queries (Hierarchy, Breadcrumbs, Favorites, Templates, Search)
    public func fetchAllPages(includeDeleted: Bool = false, includeTemplates: Bool = false, includeSyncedSources: Bool = false) throws -> [BlockPage] {
        try database.read { conn in
            let rows = try Self.queryAllRawPages(includeDeleted: includeDeleted, includeTemplates: includeTemplates, on: conn)
            return includeSyncedSources ? rows : rows.filter { !$0.isSyncedSource }
        }
    }
    public func fetchRootPages(folderId: UUID? = nil) throws -> [BlockPage] {
        let activePages = try fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
        let activeIds = Set(activePages.map(\.id))
        return activePages.filter { page in
            if let folderId, page.folderId != folderId { return false }
            return page.parentPageId.map { !activeIds.contains($0) } ?? true
        }
    }
    public func fetchChildPages(parentPageId: UUID) throws -> [BlockPage] { try queryPages("WHERE parent_page_id = ? AND is_deleted = 0 AND is_template = 0 ORDER BY sort_order ASC, created_at ASC;", params: [.uuid(parentPageId)], excludeSyncedSources: true) }
    public func fetchPageTree() throws -> [BlockPageTreeNode] { Self.buildPageTree(from: try fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)) }
    public static func buildPageTree(from pages: [BlockPage]) -> [BlockPageTreeNode] {
        let sorted = pages.sorted { $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.createdAt < $1.createdAt }
        let validIds = Set(sorted.map(\.id))
        var childrenByParent: [UUID?: [BlockPage]] = [:]
        for page in sorted {
            let effectiveParent: UUID? = page.parentPageId.flatMap { validIds.contains($0) && $0 != page.id ? $0 : nil }
            childrenByParent[effectiveParent, default: []].append(page)
        }
        var visited: Set<UUID> = []
        func buildNode(_ page: BlockPage) -> BlockPageTreeNode? {
            guard visited.insert(page.id).inserted else { return nil }
            return BlockPageTreeNode(page: page, children: (childrenByParent[page.id] ?? []).compactMap(buildNode))
        }
        return (childrenByParent[nil] ?? []).compactMap(buildNode)
    }
    public func fetchPage(id: UUID) throws -> BlockPage? { try database.read { try Self.fetchPage(id: id, on: $0) } }
    public func fetchFavoritePages() throws -> [BlockPage] { try queryPages("WHERE is_favorite = 1 AND is_deleted = 0 AND is_template = 0 ORDER BY sort_order ASC, updated_at DESC;", excludeSyncedSources: true) }
    public func fetchTemplatePages() throws -> [BlockPage] { try queryPages("WHERE is_template = 1 AND is_deleted = 0 ORDER BY sort_order ASC, created_at ASC;", excludeSyncedSources: false) }
    public func fetchDeletedPages() throws -> [BlockPage] { try queryPages("WHERE is_deleted = 1 ORDER BY updated_at DESC;", excludeSyncedSources: true) }
    public func fetchAncestors(pageId: UUID) throws -> [BlockPage] { let trail = try fetchBreadcrumbs(pageId: pageId); return trail.count > 1 ? Array(trail.dropLast()) : [] }
    public func fetchBreadcrumbs(pageId: UUID) throws -> [BlockPage] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            let rows = try conn.query(
                """
                WITH RECURSIVE lineage(depth, \(Self.selectColumns)) AS (
                    SELECT 0, \(Self.selectColumns) FROM block_pages WHERE id = ?
                    UNION ALL
                    SELECT l.depth + 1, p.id, p.parent_page_id, p.folder_id, p.title, p.icon, p.cover_style,
                           p.is_favorite, p.is_template, p.is_full_width, p.is_deleted,
                           p.blocks_json, p.properties_json, p.linked_note_id, p.sort_order, p.created_at, p.updated_at
                    FROM block_pages p INNER JOIN lineage l ON p.id = l.parent_page_id
                    WHERE l.depth < 64 AND p.is_deleted = 0 AND p.id != l.id
                )
                SELECT \(Self.selectColumns) FROM lineage ORDER BY depth ASC;
                """,
                params: [.uuid(pageId)]
            ) { try Self.mapPage($0, decoder: decoder) }
            guard let current = rows.first else { return [] }
            var chain: [BlockPage] = [current]
            var visited: Set<UUID> = [current.id]
            for ancestor in rows.dropFirst() {
                guard visited.insert(ancestor.id).inserted else { break }
                chain.append(ancestor)
            }
            return chain.reversed()
        }
    }
    public func fetchDescendantIds(rootPageId: UUID) throws -> Set<UUID> { try database.read { try Self.descendantIds(of: rootPageId, on: $0) } }
    public func searchPages(query: String) throws -> [BlockPage] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let candidates = try fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
        guard !trimmed.isEmpty else { return candidates }
        return candidates.filter { page in
            page.title.lowercased().contains(trimmed)
                || page.plainText.lowercased().contains(trimmed)
                || page.userVisibleProperties.contains { $0.key.lowercased().contains(trimmed) || $0.value.lowercased().contains(trimmed) }
        }
    }

    // MARK: - Create, Save, Move, Reorder, Duplicate, Trash & Restore
    @discardableResult public func createPage(
        title: String = "Untitled", icon: String = "", coverStyle: String? = nil,
        parentPageId: UUID? = nil, folderId: UUID? = nil,
        isFavorite: Bool = false, isTemplate: Bool = false, isFullWidth: Bool = false,
        blocks: [PageBlock] = [.paragraph("")], properties: [String: String] = [:],
        linkedNoteId: UUID? = nil, placement: PageTreeDestination? = nil
    ) throws -> BlockPage {
        try database.inTransaction { conn in
            let resolvedFolderId: UUID? = if let folderId {
                folderId
            } else if placement == nil, let parentPageId {
                try conn.queryOne("SELECT folder_id FROM block_pages WHERE id = ?;", params: [.uuid(parentPageId)]) { $0.optionalUUID(0) } ?? nil
            } else { nil }
            let nextSort = placement == nil ? try Self.nextSortOrder(forParent: parentPageId, on: conn) : 0
            let now = Date()
            var page = BlockPage(
                parentPageId: parentPageId, folderId: resolvedFolderId, title: title, icon: icon,
                coverStyle: coverStyle, isFavorite: isFavorite, isTemplate: isTemplate, isFullWidth: isFullWidth,
                isDeleted: false, blocks: blocks, properties: properties, linkedNoteId: linkedNoteId,
                sortOrder: nextSort, createdAt: now, updatedAt: now
            )
            try Self.upsertPage(page, on: conn)
            if let placement {
                let placed = try PageTreeRepository.placeNewLeaf(.init(kind: .notion, id: page.id), in: placement, fallbackFolderId: folderId, on: conn)
                page.parentPageId = placed.parent?.kind == .notion ? placed.parent?.id : nil
                if let placedFolder = placed.folderId { page.folderId = placedFolder }
                page.sortOrder = placed.sortOrder
            }
            return page
        }
    }
    @discardableResult public func savePage(_ page: BlockPage, duringEditing: Bool = false) throws -> BlockPage {
        var updated = page
        updated.updatedAt = Date()
        try database.inTransaction { conn in
            if duringEditing {
                guard let location = try conn.queryOne(
                    "SELECT parent_page_id, folder_id, sort_order, is_deleted FROM block_pages WHERE id = ?;",
                    params: [.uuid(updated.id)],
                    map: { ($0.optionalUUID(0), $0.optionalUUID(1), $0.int(2), $0.int(3) != 0) }
                ) else { throw BlockPageRepositoryError.pageNotFound(updated.id) }
                (updated.parentPageId, updated.folderId, updated.sortOrder, updated.isDeleted) = location
            } else if let parentId = updated.parentPageId {
                if parentId == updated.id {
                    throw BlockPageRepositoryError.cyclicParentHierarchy(pageId: updated.id, targetParentId: parentId)
                }
                if try Self.descendantIds(of: updated.id, on: conn).contains(parentId) {
                    throw BlockPageRepositoryError.cyclicParentHierarchy(pageId: updated.id, targetParentId: parentId)
                }
            }
            try Self.upsertPage(updated, on: conn)
            if updated.isSyncedSource {
                _ = try Self.propagateSyncedMirrors(sourceId: updated.id, blocks: updated.blocks, excludingPageId: updated.id, on: conn)
            }
        }
        return updated
    }
    @discardableResult public func updateBlocks(pageId: UUID, blocks: [PageBlock]) throws -> BlockPage {
        try database.inTransaction { conn in
            guard var page = try Self.fetchPage(id: pageId, on: conn) else { throw BlockPageRepositoryError.pageNotFound(pageId) }
            page.blocks = blocks.isEmpty ? [.paragraph("")] : blocks
            page.updatedAt = Date()
            try Self.upsertPage(page, on: conn)
            if page.isSyncedSource {
                _ = try Self.propagateSyncedMirrors(sourceId: page.id, blocks: page.blocks, excludingPageId: page.id, on: conn)
            }
            return page
        }
    }
    @discardableResult internal func updateWorkspacePage(id: UUID, _ update: (inout BlockPage) -> Void) throws -> BlockPage {
        try database.inTransaction { conn in
            guard var page = try Self.fetchPage(id: id, on: conn), !page.isDeleted else { throw BlockPageRepositoryError.pageNotFound(id) }
            update(&page)
            page.updatedAt = Date()
            try Self.upsertPage(page, on: conn)
            return page
        }
    }
    @discardableResult public func movePage(id: UUID, toParent parentPageId: UUID?, sortOrder: Int? = nil) throws -> BlockPage {
        let notes = NoteRepository(database: database)
        let destination: PageTreeDestination = if let parentPageId {
            .page(.init(kind: .notion, id: parentPageId))
        } else {
            try {
                guard let page = try fetchPage(id: id) else { throw BlockPageRepositoryError.pageNotFound(id) }
                return try .folder(page.folderId ?? notes.defaultNotesFolder().id)
            }()
        }
        try PageTreeRepository(notes: notes).move(.init(kind: .notion, id: id), to: destination, sortOrder: sortOrder)
        guard let updated = try fetchPage(id: id) else { throw BlockPageRepositoryError.pageNotFound(id) }
        return updated
    }
    public func reorderPages(parentPageId: UUID?, orderedIds: [UUID]) throws {
        try database.inTransaction { conn in
            let now = Date()
            for (index, id) in orderedIds.enumerated() {
                try conn.run("UPDATE block_pages SET sort_order = ?, updated_at = ? WHERE id = ?;", params: [.int(Int64(index)), .date(now), .uuid(id)])
            }
        }
    }
    @discardableResult public func toggleFavorite(id: UUID) throws -> BlockPage {
        try database.inTransaction { conn in
            guard var page = try Self.fetchPage(id: id, on: conn) else { throw BlockPageRepositoryError.pageNotFound(id) }
            page.isFavorite.toggle()
            page.updatedAt = Date()
            try Self.upsertPage(page, on: conn)
            return page
        }
    }
    @discardableResult public func duplicatePage(id: UUID, includeSubpages: Bool = false) throws -> BlockPage {
        if includeSubpages {
            let copy = try PageTreeRepository(notes: NoteRepository(database: database)).duplicateSubtree(.init(kind: .notion, id: id))
            guard let page = try fetchPage(id: copy.id) else { throw BlockPageRepositoryError.pageNotFound(copy.id) }
            return page
        }
        return try database.inTransaction { conn in
            guard let original = try Self.fetchPage(id: id, on: conn) else { throw BlockPageRepositoryError.pageNotFound(id) }
            var duplicated = Self.pageCopy(of: original, id: UUID(), title: "\(original.displayTitle) Copy", now: Date())
            duplicated.sortOrder = try Self.nextSortOrder(forParent: original.parentPageId, on: conn)
            duplicated.blocks = original.blocks.map(BlockTreeEngine.cloneWithFreshIDs)
            try Self.upsertPage(duplicated, on: conn)
            let parent = try PageTreeRepository.parent(of: .init(kind: .notion, id: original.id), on: conn)
            if let placement = parent.map(PageTreeDestination.page) ?? original.folderId.map(PageTreeDestination.folder) {
                _ = try PageTreeRepository.place(.init(kind: .notion, id: duplicated.id), in: placement, on: conn)
                return try Self.fetchPage(id: duplicated.id, on: conn) ?? duplicated
            }
            return duplicated
        }
    }
    private static func pageCopy(of original: BlockPage, id: UUID, title: String, now: Date) -> BlockPage {
        var copy = original
        copy.id = id; copy.title = title; copy.isFavorite = false; copy.isTemplate = false
        copy.isDeleted = false; copy.linkedNoteId = nil
        copy.properties.removeValue(forKey: BlockPage.syncedSourcePropertyKey)
        copy.createdAt = now; copy.updatedAt = now
        return copy
    }
    internal static func insertTreePageCopy(
        _ source: BlockPage, id: UUID, rootTitle: String?, folderId: UUID, sortOrder: Int, now: Date,
        references: PageTreeCopyReferences, on conn: DatabaseConnection
    ) throws {
        var copy = pageCopy(of: source, id: id, title: rootTitle ?? source.title, now: now)
        copy.parentPageId = nil; copy.folderId = folderId; copy.sortOrder = sortOrder
        copy.blocks = source.blocks.map(references.cloneBlock)
        try upsertPage(copy, on: conn)
    }
    @discardableResult public func instantiateTemplate(templateId: UUID, titleOverride: String? = nil, parentPageId: UUID? = nil) throws -> BlockPage {
        try database.inTransaction { conn in
            guard let template = try Self.fetchPage(id: templateId, on: conn) else { throw BlockPageRepositoryError.pageNotFound(templateId) }
            let now = Date()
            var cleanProps = template.properties
            cleanProps.removeValue(forKey: BlockPage.syncedSourcePropertyKey)
            let page = BlockPage(
                parentPageId: parentPageId, folderId: template.folderId, title: titleOverride ?? template.displayTitle,
                icon: template.icon, coverStyle: template.coverStyle, isFavorite: false, isTemplate: false,
                isFullWidth: template.isFullWidth, isDeleted: false,
                blocks: template.blocks.map(BlockTreeEngine.cloneWithFreshIDs), properties: cleanProps,
                linkedNoteId: nil, sortOrder: try Self.nextSortOrder(forParent: parentPageId, on: conn),
                createdAt: now, updatedAt: now
            )
            try Self.upsertPage(page, on: conn)
            return page
        }
    }
    public func trashPage(id: UUID) throws {
        try PageTreeRepository(notes: NoteRepository(database: database)).trash(.init(kind: .notion, id: id))
    }
    @discardableResult public func restorePage(id: UUID) throws -> BlockPage {
        try PageTreeRepository(notes: NoteRepository(database: database)).restore(.init(kind: .notion, id: id))
        guard let page = try fetchPage(id: id) else { throw BlockPageRepositoryError.pageNotFound(id) }
        return page
    }
    public func permanentlyDeletePage(id: UUID) throws {
        try database.inTransaction { try $0.run("DELETE FROM block_pages WHERE id = ?;", params: [.uuid(id)]) }
    }

    // MARK: - Synced Block Cross-Page Engine
    @discardableResult public func createSyncedBlock(
        inPageId pageId: UUID, fromBlockIds blockIds: [UUID], title: String? = nil
    ) throws -> (updatedPage: BlockPage, sourcePage: BlockPage, syncedBlockId: UUID) {
        guard let firstId = blockIds.first else {
            throw BlockPageRepositoryError.invalidSyncedSelection("Select at least one block to convert into a synced block.")
        }
        return try database.inTransaction { conn in
            guard var hostPage = try Self.fetchPage(id: pageId, on: conn) else { throw BlockPageRepositoryError.pageNotFound(pageId) }
            let selectedBlocks = blockIds.compactMap { BlockTreeEngine.findBlock(id: $0, in: hostPage.blocks) }
            guard !selectedBlocks.isEmpty else { throw BlockPageRepositoryError.invalidSyncedSelection("Target block not found on page.") }
            let canonicalBlocks = selectedBlocks.map(BlockTreeEngine.cloneWithFreshIDs)
            let inferred = title ?? canonicalBlocks.first?.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Synced Block"
            let cleanTitle = inferred.isEmpty ? "Synced Block" : String(inferred.prefix(60))
            let now = Date()
            var sourcePage = BlockPage(title: cleanTitle, icon: "arrow.triangle.2.circlepath", isFullWidth: true, blocks: canonicalBlocks, createdAt: now, updatedAt: now)
            sourcePage.isSyncedSource = true
            try Self.upsertPage(sourcePage, on: conn)
            let syncedWrapper = PageBlock.syncedBlock(sourceId: sourcePage.id, blocks: canonicalBlocks, title: cleanTitle)
            var nextBlocks = BlockTreeEngine.insertBlock(syncedWrapper, relativeTo: firstId, position: .before, in: hostPage.blocks)
            for bid in blockIds { nextBlocks = BlockTreeEngine.deleteBlock(id: bid, in: nextBlocks) }
            hostPage.blocks = nextBlocks; hostPage.updatedAt = now
            try Self.upsertPage(hostPage, on: conn)
            return (updatedPage: hostPage, sourcePage: sourcePage, syncedBlockId: syncedWrapper.id)
        }
    }
    public func fetchSyncedSources() throws -> [BlockPage] {
        try database.read { try Self.queryAllRawPages(includeDeleted: false, on: $0).filter(\.isSyncedSource) }
    }
    public func fetchSyncedBlockReferences(sourceId: UUID) throws -> [SyncedBlockReference] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            let pages = try conn.query(
                "SELECT \(Self.selectColumns) FROM block_pages WHERE is_deleted = 0 AND instr(LOWER(blocks_json), ?) > 0 ORDER BY sort_order ASC, created_at ASC;",
                params: [.text(sourceId.uuidString.lowercased())]
            ) { try Self.mapPage($0, decoder: decoder) }
            return pages.filter { !$0.isSyncedSource }.flatMap { page in
                BlockTreeEngine.flattenBlocks(page.blocks).compactMap { entry in
                    guard entry.block.type == .syncedBlock && entry.block.syncedSourceId == sourceId else { return nil }
                    return SyncedBlockReference(sourceId: sourceId, pageId: page.id, pageTitle: page.displayTitle, pageIcon: page.icon, blockId: entry.block.id)
                }
            }
        }
    }
    @discardableResult public func updateSyncedContent(sourceId: UUID, blocks: [PageBlock]) throws -> [UUID] {
        try database.inTransaction { conn in
            guard var source = try Self.fetchPage(id: sourceId, on: conn), source.isSyncedSource else {
                throw BlockPageRepositoryError.syncedSourceNotFound(sourceId)
            }
            let normalized = blocks.isEmpty ? [.paragraph("")] : blocks
            source.blocks = normalized; source.updatedAt = Date()
            try Self.upsertPage(source, on: conn)
            return try Self.propagateSyncedMirrors(sourceId: sourceId, blocks: normalized, excludingPageId: sourceId, on: conn)
        }
    }
    @discardableResult public func linkSyncedBlock(sourceId: UUID, intoPageId targetPageId: UUID, afterBlockId: UUID? = nil) throws -> BlockPage {
        try database.inTransaction { conn in
            guard let source = try Self.fetchPage(id: sourceId, on: conn), source.isSyncedSource else {
                throw BlockPageRepositoryError.syncedSourceNotFound(sourceId)
            }
            guard var targetPage = try Self.fetchPage(id: targetPageId, on: conn) else { throw BlockPageRepositoryError.pageNotFound(targetPageId) }
            let mirror = PageBlock.syncedBlock(sourceId: source.id, blocks: source.blocks, title: source.displayTitle)
            targetPage.blocks = BlockTreeEngine.insertBlock(mirror, relativeTo: afterBlockId, position: .after, in: targetPage.blocks)
            targetPage.updatedAt = Date()
            try Self.upsertPage(targetPage, on: conn)
            return targetPage
        }
    }
    @discardableResult public func unlinkSyncedBlock(inPageId pageId: UUID, syncedBlockId: UUID) throws -> BlockPage {
        try database.inTransaction { conn in
            guard var page = try Self.fetchPage(id: pageId, on: conn) else { throw BlockPageRepositoryError.pageNotFound(pageId) }
            guard let syncedBlock = BlockTreeEngine.findBlock(id: syncedBlockId, in: page.blocks), syncedBlock.type == .syncedBlock else { return page }
            let sourceBlocks: [PageBlock] = if let srcId = syncedBlock.syncedSourceId, let srcPage = try Self.fetchPage(id: srcId, on: conn) {
                srcPage.blocks
            } else { syncedBlock.children }
            let independent = (sourceBlocks.isEmpty ? [.paragraph("")] : sourceBlocks).map(BlockTreeEngine.cloneWithFreshIDs)
            var next = page.blocks
            var anchor = syncedBlockId
            for item in independent {
                next = BlockTreeEngine.insertBlock(item, relativeTo: anchor, position: .after, in: next)
                anchor = item.id
            }
            page.blocks = BlockTreeEngine.deleteBlock(id: syncedBlockId, in: next)
            page.updatedAt = Date()
            try Self.upsertPage(page, on: conn)
            return page
        }
    }

    // MARK: - Internal SQLite Helpers
    private func queryPages(_ tailSQL: String, params: [SQLiteValue] = [], excludeSyncedSources: Bool) throws -> [BlockPage] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            let rows = try conn.query("SELECT \(Self.selectColumns) FROM block_pages \(tailSQL)", params: params) {
                try Self.mapPage($0, decoder: decoder)
            }
            return excludeSyncedSources ? rows.filter { !$0.isSyncedSource } : rows
        }
    }
    private static func queryAllRawPages(includeDeleted: Bool, includeTemplates: Bool = true, on conn: DatabaseConnection) throws -> [BlockPage] {
        let decoder = makeDecoder()
        let conditions = [!includeDeleted ? "is_deleted = 0" : nil, !includeTemplates ? "is_template = 0" : nil].compactMap { $0 }
        let whereClause = conditions.isEmpty ? "" : "WHERE \(conditions.joined(separator: " AND "))"
        return try conn.query("SELECT \(selectColumns) FROM block_pages \(whereClause) ORDER BY sort_order ASC, created_at ASC;") {
            try mapPage($0, decoder: decoder)
        }
    }
    private static func propagateSyncedMirrors(sourceId: UUID, blocks: [PageBlock], excludingPageId: UUID?, on conn: DatabaseConnection) throws -> [UUID] {
        let decoder = makeDecoder()
        let candidatePages = try conn.query(
            "SELECT \(selectColumns) FROM block_pages WHERE instr(LOWER(blocks_json), ?) > 0 ORDER BY sort_order ASC, created_at ASC;",
            params: [.text(sourceId.uuidString.lowercased())]
        ) { try mapPage($0, decoder: decoder) }
        var affectedIds: [UUID] = []
        let now = Date()
        for var candidate in candidatePages where candidate.id != excludingPageId && !candidate.isSyncedSource {
            let replaced = BlockTreeEngine.replacingSyncedMirrors(sourceId: sourceId, updatedBlocks: blocks, in: candidate.blocks)
            if replaced.didChange {
                candidate.blocks = replaced.blocks; candidate.updatedAt = now
                try upsertPage(candidate, on: conn)
                affectedIds.append(candidate.id)
            }
        }
        return affectedIds
    }
    internal static func fetchPage(id: UUID, on conn: DatabaseConnection) throws -> BlockPage? {
        try conn.queryOne("SELECT \(selectColumns) FROM block_pages WHERE id = ?;", params: [.uuid(id)], map: mapPage)
    }
    private static func nextSortOrder(forParent parentId: UUID?, on conn: DatabaseConnection) throws -> Int {
        if let parentId {
            return try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM block_pages WHERE parent_page_id = ?;", params: [.uuid(parentId)])
        }
        return try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM block_pages WHERE parent_page_id IS NULL;")
    }
    private static func descendantIds(of rootId: UUID, on conn: DatabaseConnection) throws -> Set<UUID> {
        let pairs: [(UUID, UUID)] = try conn.query("SELECT id, parent_page_id FROM block_pages WHERE parent_page_id IS NOT NULL;") { row in
            guard let pid = row.optionalUUID(1) else { throw DatabaseError.invalidData("Unexpected NULL parent_page_id") }
            return (try row.uuid(0), pid)
        }
        var childrenByParent: [UUID: [UUID]] = [:]
        for (id, parentId) in pairs { childrenByParent[parentId, default: []].append(id) }
        var descendants: Set<UUID> = []
        var stack = childrenByParent[rootId] ?? []
        while let next = stack.popLast() {
            guard next != rootId, descendants.insert(next).inserted else { continue }
            if let grandkids = childrenByParent[next] { stack.append(contentsOf: grandkids) }
        }
        return descendants
    }
    private static func upsertPage(_ page: BlockPage, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        let blocksJSON = String(data: try encoder.encode(page.blocks), encoding: .utf8) ?? "[]"
        let propsJSON = String(data: try encoder.encode(page.properties), encoding: .utf8) ?? "{}"
        try conn.run(
            """
            INSERT INTO block_pages (\(selectColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                parent_page_id = excluded.parent_page_id,
                parent_note_id = CASE WHEN excluded.parent_page_id IS NULL THEN block_pages.parent_note_id ELSE NULL END,
                folder_id = excluded.folder_id, title = excluded.title, icon = excluded.icon,
                cover_style = excluded.cover_style, is_favorite = excluded.is_favorite, is_template = excluded.is_template,
                is_full_width = excluded.is_full_width, is_deleted = excluded.is_deleted, blocks_json = excluded.blocks_json,
                properties_json = excluded.properties_json, linked_note_id = excluded.linked_note_id,
                sort_order = excluded.sort_order, updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(page.id), .optionalUUID(page.parentPageId), .optionalUUID(page.folderId),
                .text(page.title), .text(page.icon), .optionalText(page.coverStyle),
                .bool(page.isFavorite), .bool(page.isTemplate), .bool(page.isFullWidth), .bool(page.isDeleted),
                .text(blocksJSON), .text(propsJSON), .optionalUUID(page.linkedNoteId),
                .int(Int64(page.sortOrder)), .date(page.createdAt), .date(page.updatedAt)
            ]
        )
    }
    private static func mapPage(_ row: SQLiteRow) throws -> BlockPage { try mapPage(row, decoder: makeDecoder()) }
    private static func mapPage(_ row: SQLiteRow, decoder: JSONDecoder) throws -> BlockPage {
        let blocks: [PageBlock] = (row.string(10).data(using: .utf8).flatMap { try? decoder.decode([PageBlock].self, from: $0) }).flatMap { $0.isEmpty ? nil : $0 } ?? [.paragraph("")]
        let propsRaw = row.string(11)
        let properties: [String: String] = (!propsRaw.isEmpty && propsRaw != "{}" ? propsRaw.data(using: .utf8).flatMap { try? decoder.decode([String: String].self, from: $0) } : nil) ?? [:]
        return BlockPage(
            id: try row.uuid(0), parentPageId: row.optionalUUID(1), folderId: row.optionalUUID(2),
            title: row.string(3), icon: row.string(4), coverStyle: row.optionalString(5),
            isFavorite: row.bool(6), isTemplate: row.bool(7), isFullWidth: row.bool(8), isDeleted: row.bool(9),
            blocks: blocks, properties: properties, linkedNoteId: row.optionalUUID(12),
            sortOrder: row.int(13), createdAt: row.date(14), updatedAt: row.date(15)
        )
    }
}
