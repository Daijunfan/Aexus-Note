import Foundation

/// Errors thrown by `BlockPageRepository`.
public enum BlockPageRepositoryError: Error, LocalizedError, Sendable {
    case pageNotFound(UUID)
    case syncedSourceNotFound(UUID)
    case cyclicParentHierarchy(pageId: UUID, targetParentId: UUID)
    case invalidSyncedSelection(String)

    public var errorDescription: String? {
        switch self {
        case .pageNotFound(let id):
            return "Block page not found: \(id.uuidString)"
        case .syncedSourceNotFound(let id):
            return "Synced block source not found: \(id.uuidString)"
        case .cyclicParentHierarchy:
            return "Cannot move a page inside itself or one of its subpages."
        case .invalidSyncedSelection(let msg):
            return msg
        }
    }
}

/// Thread-safe SQLite repository powering hierarchical Notion Block Pages, Breadcrumb Ancestor Chains,
/// Templates, Soft-Delete Trash/Restore, and Atomic Cross-Page Synced Blocks (`block_pages` table).
public final class BlockPageRepository: @unchecked Sendable {
    public let database: DatabaseManager

    private static let selectColumns = """
    id, parent_page_id, folder_id, title, icon, cover_style,
    is_favorite, is_template, is_full_width, is_deleted,
    blocks_json, properties_json, linked_note_id, sort_order,
    created_at, updated_at
    """

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    public init(database: DatabaseManager) {
        self.database = database
    }

    private static func ensureSchemaExists(on database: DatabaseManager) throws {
        try database.perform { conn in
            try conn.execute("""
            CREATE TABLE IF NOT EXISTS block_pages (
                id TEXT PRIMARY KEY,
                parent_page_id TEXT REFERENCES block_pages(id) ON DELETE SET NULL,
                folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
                title TEXT NOT NULL,
                icon TEXT NOT NULL DEFAULT 'doc.richtext',
                cover_style TEXT,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                is_template INTEGER NOT NULL DEFAULT 0,
                is_full_width INTEGER NOT NULL DEFAULT 0,
                is_deleted INTEGER NOT NULL DEFAULT 0,
                blocks_json TEXT NOT NULL DEFAULT '[]',
                properties_json TEXT NOT NULL DEFAULT '{}',
                linked_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL,
                sort_order INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_block_pages_parent
                ON block_pages(parent_page_id, is_deleted, sort_order ASC);
            """)
        }
    }

    // MARK: - Queries (Hierarchy, Breadcrumbs, Favorites, Templates, Search)

    /// Fetches block pages with granular filters for deleted trash, templates, and internal synced-block sources.
    public func fetchAllPages(
        includeDeleted: Bool = false,
        includeTemplates: Bool = false,
        includeSyncedSources: Bool = false
    ) throws -> [BlockPage] {
        try database.read { conn in
            let rows = try Self.queryAllRawPages(
                includeDeleted: includeDeleted,
                includeTemplates: includeTemplates,
                on: conn
            )
            if includeSyncedSources {
                return rows
            }
            return rows.filter { !$0.isSyncedSource }
        }
    }

    /// Fetches top-level user pages (`parentPageId == nil` or orphaned parent), ordered by `sortOrder` then `createdAt`.
    public func fetchRootPages(folderId: UUID? = nil) throws -> [BlockPage] {
        let activePages = try fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
        let activeIds = Set(activePages.map(\.id))
        return activePages.filter { page in
            if let folderId, page.folderId != folderId {
                return false
            }
            guard let parentId = page.parentPageId else { return true }
            return !activeIds.contains(parentId)
        }
    }

    /// Fetches direct non-deleted child subpages of `parentPageId`.
    public func fetchChildPages(parentPageId: UUID) throws -> [BlockPage] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            let rows = try conn.query(
                """
                SELECT \(Self.selectColumns)
                FROM block_pages
                WHERE parent_page_id = ? AND is_deleted = 0 AND is_template = 0
                ORDER BY sort_order ASC, created_at ASC;
                """,
                params: [.uuid(parentPageId)]
            ) { try Self.mapPage($0, decoder: decoder) }
            return rows.filter { !$0.isSyncedSource }
        }
    }

    /// Builds the complete cycle-safe hierarchical page tree for sidebar rendering.
    public func fetchPageTree() throws -> [BlockPageTreeNode] {
        let pages = try fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
        return Self.buildPageTree(from: pages)
    }

    /// Pure tree builder with cycle detection.
    public static func buildPageTree(from pages: [BlockPage]) -> [BlockPageTreeNode] {
        let sorted = pages.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.createdAt < rhs.createdAt
        }
        let validIds = Set(sorted.map(\.id))
        var childrenByParent: [UUID?: [BlockPage]] = [:]
        for page in sorted {
            let effectiveParent: UUID? = page.parentPageId.flatMap { validIds.contains($0) && $0 != page.id ? $0 : nil }
            childrenByParent[effectiveParent, default: []].append(page)
        }

        var visited: Set<UUID> = []
        func buildNode(_ page: BlockPage) -> BlockPageTreeNode? {
            guard visited.insert(page.id).inserted else { return nil }
            let kids = (childrenByParent[page.id] ?? []).compactMap(buildNode)
            return BlockPageTreeNode(page: page, children: kids)
        }

        return (childrenByParent[nil] ?? []).compactMap(buildNode)
    }

    public func fetchPage(id: UUID) throws -> BlockPage? {
        try database.read { conn in
            try Self.fetchPage(id: id, on: conn)
        }
    }

    public func fetchFavoritePages() throws -> [BlockPage] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            let rows = try conn.query(
                """
                SELECT \(Self.selectColumns)
                FROM block_pages
                WHERE is_favorite = 1 AND is_deleted = 0 AND is_template = 0
                ORDER BY sort_order ASC, updated_at DESC;
                """
            ) { try Self.mapPage($0, decoder: decoder) }
            return rows.filter { !$0.isSyncedSource }
        }
    }

    public func fetchTemplatePages() throws -> [BlockPage] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.query(
                """
                SELECT \(Self.selectColumns)
                FROM block_pages
                WHERE is_template = 1 AND is_deleted = 0
                ORDER BY sort_order ASC, created_at ASC;
                """
            ) { try Self.mapPage($0, decoder: decoder) }
        }
    }

    public func fetchDeletedPages() throws -> [BlockPage] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            let rows = try conn.query(
                """
                SELECT \(Self.selectColumns)
                FROM block_pages
                WHERE is_deleted = 1
                ORDER BY updated_at DESC;
                """
            ) { try Self.mapPage($0, decoder: decoder) }
            return rows.filter { !$0.isSyncedSource }
        }
    }

    /// Returns the ordered ancestor chain `[root, ..., immediateParent]` for breadcrumb navigation (excluding `pageId` itself).
    public func fetchAncestors(pageId: UUID) throws -> [BlockPage] {
        let trail = try fetchBreadcrumbs(pageId: pageId)
        guard trail.count > 1 else { return [] }
        return Array(trail.dropLast())
    }

    /// Returns the full breadcrumb trail `[root, ..., immediateParent, currentPage]` via a single recursive CTE query.
    public func fetchBreadcrumbs(pageId: UUID) throws -> [BlockPage] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            let rows = try conn.query(
                """
                WITH RECURSIVE lineage(
                    depth, id, parent_page_id, folder_id, title, icon, cover_style,
                    is_favorite, is_template, is_full_width, is_deleted,
                    blocks_json, properties_json, linked_note_id, sort_order,
                    created_at, updated_at
                ) AS (
                    SELECT 0, \(Self.selectColumns)
                    FROM block_pages
                    WHERE id = ?
                    UNION ALL
                    SELECT l.depth + 1,
                           p.id, p.parent_page_id, p.folder_id, p.title, p.icon, p.cover_style,
                           p.is_favorite, p.is_template, p.is_full_width, p.is_deleted,
                           p.blocks_json, p.properties_json, p.linked_note_id, p.sort_order,
                           p.created_at, p.updated_at
                    FROM block_pages p
                    INNER JOIN lineage l ON p.id = l.parent_page_id
                    WHERE l.depth < 64 AND p.is_deleted = 0 AND p.id != l.id
                )
                SELECT id, parent_page_id, folder_id, title, icon, cover_style,
                       is_favorite, is_template, is_full_width, is_deleted,
                       blocks_json, properties_json, linked_note_id, sort_order,
                       created_at, updated_at
                FROM lineage
                ORDER BY depth ASC;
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

    /// Returns all descendant page IDs strictly underneath `rootPageId` (cycle-safe).
    public func fetchDescendantIds(rootPageId: UUID) throws -> Set<UUID> {
        try database.read { conn in
            try Self.descendantIds(of: rootPageId, on: conn)
        }
    }

    /// Case-insensitive full-content search across page titles, properties, and nested block text.
    public func searchPages(query: String) throws -> [BlockPage] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let candidates = try fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
        guard !trimmed.isEmpty else { return candidates }

        return candidates.filter { page in
            if page.title.lowercased().contains(trimmed) { return true }
            if page.plainText.lowercased().contains(trimmed) { return true }
            return page.userVisibleProperties.contains {
                $0.key.lowercased().contains(trimmed) || $0.value.lowercased().contains(trimmed)
            }
        }
    }

    // MARK: - Create, Save, Move, Reorder, Duplicate, Trash & Restore

    @discardableResult
    public func createPage(
        title: String = "Untitled",
        icon: String = "",
        coverStyle: String? = nil,
        parentPageId: UUID? = nil,
        folderId: UUID? = nil,
        isFavorite: Bool = false,
        isTemplate: Bool = false,
        isFullWidth: Bool = false,
        blocks: [PageBlock] = [.paragraph("")],
        properties: [String: String] = [:],
        linkedNoteId: UUID? = nil,
        placement: PageTreeDestination? = nil
    ) throws -> BlockPage {
        try database.inTransaction { conn in
            let resolvedFolderId: UUID?
            if let folderId {
                resolvedFolderId = folderId
            } else if placement == nil, let parentPageId {
                resolvedFolderId = try conn.queryOne(
                    "SELECT folder_id FROM block_pages WHERE id = ?;",
                    params: [.uuid(parentPageId)]
                ) { $0.optionalUUID(0) } ?? nil
            } else {
                resolvedFolderId = nil
            }
            let nextSort = placement == nil ? try Self.nextSortOrder(forParent: parentPageId, on: conn) : 0
            let now = Date()
            var page = BlockPage(
                parentPageId: parentPageId,
                folderId: resolvedFolderId,
                title: title,
                icon: icon,
                coverStyle: coverStyle,
                isFavorite: isFavorite,
                isTemplate: isTemplate,
                isFullWidth: isFullWidth,
                isDeleted: false,
                blocks: blocks,
                properties: properties,
                linkedNoteId: linkedNoteId,
                sortOrder: nextSort,
                createdAt: now,
                updatedAt: now
            )
            try Self.upsertPage(page, on: conn)
            if let placement {
                let placed = try PageTreeRepository.placeNewLeaf(
                    .init(kind: .notion, id: page.id),
                    in: placement,
                    fallbackFolderId: folderId,
                    on: conn
                )
                page.parentPageId = placed.parent?.kind == .notion ? placed.parent?.id : nil
                if let placedFolder = placed.folderId {
                    page.folderId = placedFolder
                }
                page.sortOrder = placed.sortOrder
            }
            return page
        }
    }

    @discardableResult
    public func savePage(_ page: BlockPage, duringEditing: Bool = false) throws -> BlockPage {
        var updated = page
        updated.updatedAt = Date()
        try database.inTransaction { conn in
            if duringEditing {
                guard let location = try conn.queryOne("""
                    SELECT parent_page_id, folder_id, sort_order, is_deleted FROM block_pages WHERE id = ?;
                    """, params: [.uuid(updated.id)], map: { row in
                        (row.optionalUUID(0), row.optionalUUID(1), row.int(2), row.int(3) != 0)
                    }) else { throw BlockPageRepositoryError.pageNotFound(updated.id) }
                (updated.parentPageId, updated.folderId, updated.sortOrder, updated.isDeleted) = location
            } else if let parentId = updated.parentPageId {
                if parentId == updated.id {
                    throw BlockPageRepositoryError.cyclicParentHierarchy(pageId: updated.id, targetParentId: parentId)
                }
                let desc = try Self.descendantIds(of: updated.id, on: conn)
                if desc.contains(parentId) {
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

    @discardableResult
    public func updateBlocks(pageId: UUID, blocks: [PageBlock]) throws -> BlockPage {
        try database.inTransaction { conn in
            guard var page = try Self.fetchPage(id: pageId, on: conn) else {
                throw BlockPageRepositoryError.pageNotFound(pageId)
            }
            page.blocks = blocks.isEmpty ? [.paragraph("")] : blocks
            page.updatedAt = Date()
            try Self.upsertPage(page, on: conn)
            if page.isSyncedSource {
                _ = try Self.propagateSyncedMirrors(sourceId: page.id, blocks: page.blocks, excludingPageId: page.id, on: conn)
            }
            return page
        }
    }

    @discardableResult
    internal func updateWorkspacePage(id: UUID, _ update: (inout BlockPage) -> Void) throws -> BlockPage {
        try database.inTransaction { conn in
            guard var page = try Self.fetchPage(id: id, on: conn), !page.isDeleted else {
                throw BlockPageRepositoryError.pageNotFound(id)
            }
            update(&page)
            page.updatedAt = Date()
            try Self.upsertPage(page, on: conn)
            return page
        }
    }

    /// Moves a page under `parentPageId` (or to workspace root if `nil`), strictly rejecting self/descendant cycles.
    @discardableResult
    public func movePage(id: UUID, toParent parentPageId: UUID?, sortOrder: Int? = nil) throws -> BlockPage {
        let notes = NoteRepository(database: database)
        let destination: PageTreeDestination
        if let parentPageId {
            destination = .page(.init(kind: .notion, id: parentPageId))
        } else {
            guard let page = try fetchPage(id: id) else { throw BlockPageRepositoryError.pageNotFound(id) }
            destination = try .folder(page.folderId ?? notes.defaultNotesFolder().id)
        }
        try PageTreeRepository(notes: notes).move(.init(kind: .notion, id: id), to: destination, sortOrder: sortOrder)
        guard let updated = try fetchPage(id: id) else { throw BlockPageRepositoryError.pageNotFound(id) }
        return updated
    }

    /// Reorders sibling pages sharing `parentPageId` in a single atomic transaction.
    public func reorderPages(parentPageId: UUID?, orderedIds: [UUID]) throws {
        try database.inTransaction { conn in
            let now = Date()
            for (index, id) in orderedIds.enumerated() {
                try conn.run(
                    "UPDATE block_pages SET sort_order = ?, updated_at = ? WHERE id = ?;",
                    params: [.int(Int64(index)), .date(now), .uuid(id)]
                )
            }
        }
    }

    @discardableResult
    public func toggleFavorite(id: UUID) throws -> BlockPage {
        try database.inTransaction { conn in
            guard var page = try Self.fetchPage(id: id, on: conn) else {
                throw BlockPageRepositoryError.pageNotFound(id)
            }
            page.isFavorite.toggle()
            page.updatedAt = Date()
            try Self.upsertPage(page, on: conn)
            return page
        }
    }

    /// Duplicates a page (with fresh block UUIDs while keeping any `syncedSourceId` pointers intact).
    @discardableResult
    public func duplicatePage(id: UUID, includeSubpages: Bool = false) throws -> BlockPage {
        if includeSubpages {
            let copy = try PageTreeRepository(notes: NoteRepository(database: database))
                .duplicateSubtree(.init(kind: .notion, id: id))
            guard let page = try fetchPage(id: copy.id) else { throw BlockPageRepositoryError.pageNotFound(copy.id) }
            return page
        }
        return try database.inTransaction { conn in
            guard let original = try Self.fetchPage(id: id, on: conn) else {
                throw BlockPageRepositoryError.pageNotFound(id)
            }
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
        copy.id = id
        copy.title = title
        copy.isFavorite = false
        copy.isTemplate = false
        copy.isDeleted = false
        copy.linkedNoteId = nil
        copy.properties.removeValue(forKey: BlockPage.syncedSourcePropertyKey)
        copy.createdAt = now
        copy.updatedAt = now
        return copy
    }

    internal static func insertTreePageCopy(
        _ source: BlockPage, id: UUID, rootTitle: String?, folderId: UUID, sortOrder: Int, now: Date,
        references: PageTreeCopyReferences, on conn: DatabaseConnection
    ) throws {
        var copy = pageCopy(of: source, id: id, title: rootTitle ?? source.title, now: now)
        copy.parentPageId = nil
        copy.folderId = folderId
        copy.sortOrder = sortOrder
        copy.blocks = source.blocks.map(references.cloneBlock)
        try upsertPage(copy, on: conn)
    }

    /// Instantiates a new user page from a template page.
    @discardableResult
    public func instantiateTemplate(
        templateId: UUID,
        titleOverride: String? = nil,
        parentPageId: UUID? = nil
    ) throws -> BlockPage {
        try database.inTransaction { conn in
            guard let template = try Self.fetchPage(id: templateId, on: conn) else {
                throw BlockPageRepositoryError.pageNotFound(templateId)
            }
            let now = Date()
            let nextSort = try Self.nextSortOrder(forParent: parentPageId, on: conn)
            var cleanProps = template.properties
            cleanProps.removeValue(forKey: BlockPage.syncedSourcePropertyKey)

            let page = BlockPage(
                parentPageId: parentPageId,
                folderId: template.folderId,
                title: titleOverride ?? template.displayTitle,
                icon: template.icon,
                coverStyle: template.coverStyle,
                isFavorite: false,
                isTemplate: false,
                isFullWidth: template.isFullWidth,
                isDeleted: false,
                blocks: template.blocks.map(BlockTreeEngine.cloneWithFreshIDs),
                properties: cleanProps,
                linkedNoteId: nil,
                sortOrder: nextSort,
                createdAt: now,
                updatedAt: now
            )
            try Self.upsertPage(page, on: conn)
            return page
        }
    }

    /// Soft-deletes `id` and all of its nested subpages (`isDeleted = true`).
    public func trashPage(id: UUID) throws {
        try PageTreeRepository(notes: NoteRepository(database: database)).trash(.init(kind: .notion, id: id))
    }

    /// Restores a soft-deleted page (and its deleted descendants); promotes to root if its former parent is missing or still deleted.
    @discardableResult
    public func restorePage(id: UUID) throws -> BlockPage {
        try PageTreeRepository(notes: NoteRepository(database: database)).restore(.init(kind: .notion, id: id))
        guard let page = try fetchPage(id: id) else { throw BlockPageRepositoryError.pageNotFound(id) }
        return page
    }

    /// Permanently deletes `id` from SQLite (`ON DELETE SET NULL` detaches any remaining subpages).
    public func permanentlyDeletePage(id: UUID) throws {
        try database.inTransaction { conn in
            try conn.run("DELETE FROM block_pages WHERE id = ?;", params: [.uuid(id)])
        }
    }

    // MARK: - Synced Block Cross-Page Engine (`sync.create` / `sync.update` / `sync.link` / `sync.unlink`)

    /// Converts one or more blocks inside `pageId` into a shared Synced Block backed by a canonical source container.
    @discardableResult
    public func createSyncedBlock(
        inPageId pageId: UUID,
        fromBlockIds blockIds: [UUID],
        title: String? = nil
    ) throws -> (updatedPage: BlockPage, sourcePage: BlockPage, syncedBlockId: UUID) {
        guard let firstId = blockIds.first else {
            throw BlockPageRepositoryError.invalidSyncedSelection("Select at least one block to convert into a synced block.")
        }

        return try database.inTransaction { conn in
            guard var hostPage = try Self.fetchPage(id: pageId, on: conn) else {
                throw BlockPageRepositoryError.pageNotFound(pageId)
            }

            let selectedBlocks: [PageBlock] = blockIds.compactMap { BlockTreeEngine.findBlock(id: $0, in: hostPage.blocks) }
            guard !selectedBlocks.isEmpty else {
                throw BlockPageRepositoryError.invalidSyncedSelection("Target block not found on page.")
            }

            let canonicalBlocks = selectedBlocks.map(BlockTreeEngine.cloneWithFreshIDs)
            let inferredTitle = title
                ?? canonicalBlocks.first?.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? "Synced Block"
            let cleanTitle = inferredTitle.isEmpty ? "Synced Block" : String(inferredTitle.prefix(60))

            let now = Date()
            var sourcePage = BlockPage(
                title: cleanTitle,
                icon: "arrow.triangle.2.circlepath",
                isFullWidth: true,
                blocks: canonicalBlocks,
                createdAt: now,
                updatedAt: now
            )
            sourcePage.isSyncedSource = true
            try Self.upsertPage(sourcePage, on: conn)

            let syncedWrapper = PageBlock.syncedBlock(
                sourceId: sourcePage.id,
                blocks: canonicalBlocks,
                title: cleanTitle
            )
            var nextBlocks = BlockTreeEngine.insertBlock(syncedWrapper, relativeTo: firstId, position: .before, in: hostPage.blocks)
            for bid in blockIds {
                nextBlocks = BlockTreeEngine.deleteBlock(id: bid, in: nextBlocks)
            }
            hostPage.blocks = nextBlocks
            hostPage.updatedAt = now
            try Self.upsertPage(hostPage, on: conn)

            return (updatedPage: hostPage, sourcePage: sourcePage, syncedBlockId: syncedWrapper.id)
        }
    }

    /// Lists all active canonical Synced Block source containers.
    public func fetchSyncedSources() throws -> [BlockPage] {
        try database.read { conn in
            let all = try Self.queryAllRawPages(includeDeleted: false, on: conn)
            return all.filter(\.isSyncedSource)
        }
    }

    /// Lists every user page & block instance currently embedding `sourceId`.
    public func fetchSyncedBlockReferences(sourceId: UUID) throws -> [SyncedBlockReference] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            let needleLower = sourceId.uuidString.lowercased()
            let pages = try conn.query(
                """
                SELECT \(Self.selectColumns)
                FROM block_pages
                WHERE is_deleted = 0 AND instr(LOWER(blocks_json), ?) > 0
                ORDER BY sort_order ASC, created_at ASC;
                """,
                params: [.text(needleLower)]
            ) { try Self.mapPage($0, decoder: decoder) }

            var refs: [SyncedBlockReference] = []
            for page in pages where !page.isSyncedSource {
                for entry in BlockTreeEngine.flattenBlocks(page.blocks)
                    where entry.block.type == .syncedBlock && entry.block.syncedSourceId == sourceId {
                    refs.append(
                        SyncedBlockReference(
                            sourceId: sourceId,
                            pageId: page.id,
                            pageTitle: page.displayTitle,
                            pageIcon: page.icon,
                            blockId: entry.block.id
                        )
                    )
                }
            }
            return refs
        }
    }

    /// Updates a Synced Block's content and atomically propagates the updated blocks to EVERY referencing `BlockPage`!
    /// Returns the IDs of all user pages whose embedded mirror blocks were updated.
    @discardableResult
    public func updateSyncedContent(sourceId: UUID, blocks: [PageBlock]) throws -> [UUID] {
        try database.inTransaction { conn in
            guard var source = try Self.fetchPage(id: sourceId, on: conn), source.isSyncedSource else {
                throw BlockPageRepositoryError.syncedSourceNotFound(sourceId)
            }
            let normalized = blocks.isEmpty ? [.paragraph("")] : blocks
            source.blocks = normalized
            source.updatedAt = Date()
            try Self.upsertPage(source, on: conn)

            return try Self.propagateSyncedMirrors(
                sourceId: sourceId,
                blocks: normalized,
                excludingPageId: sourceId,
                on: conn
            )
        }
    }

    /// Inserts a linked `.syncedBlock` mirror of `sourceId` into `targetPageId`.
    @discardableResult
    public func linkSyncedBlock(
        sourceId: UUID,
        intoPageId targetPageId: UUID,
        afterBlockId: UUID? = nil
    ) throws -> BlockPage {
        try database.inTransaction { conn in
            guard let source = try Self.fetchPage(id: sourceId, on: conn), source.isSyncedSource else {
                throw BlockPageRepositoryError.syncedSourceNotFound(sourceId)
            }
            guard var targetPage = try Self.fetchPage(id: targetPageId, on: conn) else {
                throw BlockPageRepositoryError.pageNotFound(targetPageId)
            }
            let mirror = PageBlock.syncedBlock(
                sourceId: source.id,
                blocks: source.blocks,
                title: source.displayTitle
            )
            targetPage.blocks = BlockTreeEngine.insertBlock(
                mirror,
                relativeTo: afterBlockId,
                position: .after,
                in: targetPage.blocks
            )
            targetPage.updatedAt = Date()
            try Self.upsertPage(targetPage, on: conn)
            return targetPage
        }
    }

    /// Detaches a `.syncedBlock` on `pageId` into independent local blocks with fresh UUIDs.
    @discardableResult
    public func unlinkSyncedBlock(inPageId pageId: UUID, syncedBlockId: UUID) throws -> BlockPage {
        try database.inTransaction { conn in
            guard var page = try Self.fetchPage(id: pageId, on: conn) else {
                throw BlockPageRepositoryError.pageNotFound(pageId)
            }
            guard let syncedBlock = BlockTreeEngine.findBlock(id: syncedBlockId, in: page.blocks),
                  syncedBlock.type == .syncedBlock else {
                return page
            }

            let sourceBlocks: [PageBlock]
            if let srcId = syncedBlock.syncedSourceId,
               let srcPage = try Self.fetchPage(id: srcId, on: conn) {
                sourceBlocks = srcPage.blocks
            } else {
                sourceBlocks = syncedBlock.children
            }

            let independent = (sourceBlocks.isEmpty ? [.paragraph("")] : sourceBlocks)
                .map(BlockTreeEngine.cloneWithFreshIDs)

            var next = page.blocks
            var anchor = syncedBlockId
            for item in independent {
                next = BlockTreeEngine.insertBlock(item, relativeTo: anchor, position: .after, in: next)
                anchor = item.id
            }
            next = BlockTreeEngine.deleteBlock(id: syncedBlockId, in: next)
            page.blocks = next
            page.updatedAt = Date()
            try Self.upsertPage(page, on: conn)
            return page
        }
    }

    // MARK: - Internal SQLite Helpers

    private static func queryAllRawPages(
        includeDeleted: Bool,
        includeTemplates: Bool = true,
        on conn: DatabaseConnection
    ) throws -> [BlockPage] {
        let decoder = makeDecoder()
        var conditions: [String] = []
        if !includeDeleted {
            conditions.append("is_deleted = 0")
        }
        if !includeTemplates {
            conditions.append("is_template = 0")
        }
        let whereClause = conditions.isEmpty ? "" : "WHERE \(conditions.joined(separator: " AND "))"
        return try conn.query(
            """
            SELECT \(selectColumns)
            FROM block_pages
            \(whereClause)
            ORDER BY sort_order ASC, created_at ASC;
            """
        ) { try mapPage($0, decoder: decoder) }
    }

    private static func propagateSyncedMirrors(
        sourceId: UUID,
        blocks: [PageBlock],
        excludingPageId: UUID?,
        on conn: DatabaseConnection
    ) throws -> [UUID] {
        let decoder = makeDecoder()
        let needleLower = sourceId.uuidString.lowercased()
        let candidatePages = try conn.query(
            """
            SELECT \(selectColumns)
            FROM block_pages
            WHERE instr(LOWER(blocks_json), ?) > 0
            ORDER BY sort_order ASC, created_at ASC;
            """,
            params: [.text(needleLower)]
        ) { try mapPage($0, decoder: decoder) }

        var affectedIds: [UUID] = []
        let now = Date()

        for var candidate in candidatePages where candidate.id != excludingPageId && !candidate.isSyncedSource {
            let replaced = BlockTreeEngine.replacingSyncedMirrors(
                sourceId: sourceId,
                updatedBlocks: blocks,
                in: candidate.blocks
            )
            if replaced.didChange {
                candidate.blocks = replaced.blocks
                candidate.updatedAt = now
                try upsertPage(candidate, on: conn)
                affectedIds.append(candidate.id)
            }
        }
        return affectedIds
    }

    internal static func fetchPage(id: UUID, on conn: DatabaseConnection) throws -> BlockPage? {
        try conn.queryOne(
            """
            SELECT \(selectColumns)
            FROM block_pages
            WHERE id = ?;
            """,
            params: [.uuid(id)],
            map: mapPage
        )
    }

    private static func nextSortOrder(forParent parentId: UUID?, on conn: DatabaseConnection) throws -> Int {
        if let parentId {
            return try conn.scalarInt(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM block_pages WHERE parent_page_id = ?;",
                params: [.uuid(parentId)]
            )
        }
        return try conn.scalarInt(
            "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM block_pages WHERE parent_page_id IS NULL;"
        )
    }

    private static func descendantIds(
        of rootId: UUID, on conn: DatabaseConnection
    ) throws -> Set<UUID> {
        let pairs: [(id: UUID, parentId: UUID)] = try conn.query(
            "SELECT id, parent_page_id FROM block_pages WHERE parent_page_id IS NOT NULL;"
        ) { row in
            guard let pid = row.optionalUUID(1) else {
                throw DatabaseError.invalidData("Unexpected NULL parent_page_id")
            }
            return (try row.uuid(0), pid)
        }

        var childrenByParent: [UUID: [UUID]] = [:]
        for pair in pairs {
            childrenByParent[pair.parentId, default: []].append(pair.id)
        }

        var descendants: Set<UUID> = []
        var stack: [UUID] = childrenByParent[rootId] ?? []
        while let next = stack.popLast() {
            guard next != rootId, descendants.insert(next).inserted else { continue }
            if let grandkids = childrenByParent[next] {
                stack.append(contentsOf: grandkids)
            }
        }
        return descendants
    }

    private static func upsertPage(_ page: BlockPage, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        let blocksData = try encoder.encode(page.blocks)
        let blocksJSON = String(data: blocksData, encoding: .utf8) ?? "[]"
        let propsData = try encoder.encode(page.properties)
        let propsJSON = String(data: propsData, encoding: .utf8) ?? "{}"

        try conn.run(
            """
            INSERT INTO block_pages (
                id, parent_page_id, folder_id, title, icon, cover_style,
                is_favorite, is_template, is_full_width, is_deleted,
                blocks_json, properties_json, linked_note_id, sort_order,
                created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                parent_page_id = excluded.parent_page_id,
                parent_note_id = CASE WHEN excluded.parent_page_id IS NULL THEN block_pages.parent_note_id ELSE NULL END,
                folder_id = excluded.folder_id,
                title = excluded.title,
                icon = excluded.icon,
                cover_style = excluded.cover_style,
                is_favorite = excluded.is_favorite,
                is_template = excluded.is_template,
                is_full_width = excluded.is_full_width,
                is_deleted = excluded.is_deleted,
                blocks_json = excluded.blocks_json,
                properties_json = excluded.properties_json,
                linked_note_id = excluded.linked_note_id,
                sort_order = excluded.sort_order,
                updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(page.id),
                .optionalUUID(page.parentPageId),
                .optionalUUID(page.folderId),
                .text(page.title),
                .text(page.icon),
                .optionalText(page.coverStyle),
                .bool(page.isFavorite),
                .bool(page.isTemplate),
                .bool(page.isFullWidth),
                .bool(page.isDeleted),
                .text(blocksJSON),
                .text(propsJSON),
                .optionalUUID(page.linkedNoteId),
                .int(Int64(page.sortOrder)),
                .date(page.createdAt),
                .date(page.updatedAt)
            ]
        )
    }

    private static func mapPage(_ row: SQLiteRow) throws -> BlockPage {
        try mapPage(row, decoder: makeDecoder())
    }

    private static func mapPage(_ row: SQLiteRow, decoder: JSONDecoder) throws -> BlockPage {
        let blocksRaw = row.string(10)
        let blocks: [PageBlock]
        if let data = blocksRaw.data(using: .utf8),
           let decoded = try? decoder.decode([PageBlock].self, from: data),
           !decoded.isEmpty {
            blocks = decoded
        } else {
            blocks = [.paragraph("")]
        }

        let propsRaw = row.string(11)
        let properties: [String: String]
        if !propsRaw.isEmpty, propsRaw != "{}",
           let data = propsRaw.data(using: .utf8),
           let decoded = try? decoder.decode([String: String].self, from: data) {
            properties = decoded
        } else {
            properties = [:]
        }

        return BlockPage(
            id: try row.uuid(0),
            parentPageId: row.optionalUUID(1),
            folderId: row.optionalUUID(2),
            title: row.string(3),
            icon: row.string(4),
            coverStyle: row.optionalString(5),
            isFavorite: row.bool(6),
            isTemplate: row.bool(7),
            isFullWidth: row.bool(8),
            isDeleted: row.bool(9),
            blocks: blocks,
            properties: properties,
            linkedNoteId: row.optionalUUID(12),
            sortOrder: row.int(13),
            createdAt: row.date(14),
            updatedAt: row.date(15)
        )
    }
}
