import Foundation

public enum PageTreeKind: String, Codable, CaseIterable, Sendable {
    case notes
    case notion
}

public struct PageTreeReference: Codable, Hashable, Sendable, Identifiable {
    public let kind: PageTreeKind
    public let id: UUID

    public init(kind: PageTreeKind, id: UUID) {
        self.kind = kind
        self.id = id
    }

    private enum CodingKeys: String, CodingKey { case kind, id }
}

public enum PageTreeDestination: Hashable, Sendable {
    case folder(UUID)
    case page(PageTreeReference)
}

public enum PageTreeSiblingPosition: Hashable, Sendable {
    case before
    case after
}

public struct PageTreeEntry: Codable, Equatable, Sendable, Identifiable {
    public let reference: PageTreeReference
    public let parent: PageTreeReference?
    /// Stored parent of a deleted page, even while that parent remains active.
    public let originalParent: PageTreeReference?
    public let folderId: UUID
    public var title: String
    public var icon: String
    public let isDeleted: Bool
    public let sortOrder: Int

    public var id: PageTreeReference { reference }
    public var kind: PageTreeKind { reference.kind }
}

public struct PageTreePlacement: Codable, Sendable {
    public let reference: PageTreeReference
    public let parent: PageTreeReference?
    public let trashRootId: UUID?
}

public final class PageTreeRepository: Sendable {
    public let notes: NoteRepository
    private var database: DatabaseManager { notes.database }

    public init(notes: NoteRepository) {
        self.notes = notes
    }

    public func fetchEntries(deleted: Bool = false, folderId: UUID? = nil) throws -> [PageTreeEntry] {
        guard let folderId else {
            let defaultFolderId = try notes.defaultNotesFolder().id
            return try database.read { conn in
                // Active pages never have deleted visible parents, so push `is_deleted = 0` directly into SQL.
                // Deleted pages may inherit `folderId` from an active parent, so keep full records for Trash.
                let records = try Self.records(on: conn, activeOnly: !deleted)
                return Self.entries(from: records, defaultFolderId: defaultFolderId).filter { $0.isDeleted == deleted }
            }
        }
        let defaultFolderId = try notes.defaultNotesFolder().id
        return try database.read { conn in
            let records = try Self.records(on: conn, scopedTo: folderId, includeUnfiled: folderId == defaultFolderId)
            return Self.entries(from: records, defaultFolderId: defaultFolderId).filter {
                $0.folderId == folderId && $0.isDeleted == deleted
            }
        }
    }

    public func fetchLibrary() throws -> [PageTreeEntry] {
        let defaultFolderId = try notes.defaultNotesFolder().id
        return try database.read { conn in
            Self.entries(from: try Self.records(on: conn), defaultFolderId: defaultFolderId)
        }
    }

    /// Returns the ordered mixed-kind ancestor chain `[root, ..., immediateParent]` for `reference` (excluding `reference` itself)
    /// via a single lightweight recursive CTE without decoding `document_json` or `blocks_json`.
    public func fetchAncestors(of reference: PageTreeReference) throws -> [PageTreeEntry] {
        let defaultFolderId = try notes.defaultNotesFolder().id
        return try database.read { conn in
            let rows: [(depth: Int, record: Record)] = try conn.query(
                """
                WITH RECURSIVE lineage(depth, kind, id, parent_note_id, parent_page_id, folder_id, title, icon, is_deleted, sort_order, is_visible, trash_root_id) AS (
                    SELECT 0, 'notes', id, parent_note_id, parent_page_id, folder_id, title, 'note.text',
                           is_deleted, sort_order, 1, page_trash_root_id
                    FROM notes WHERE ?1 = 'notes' AND id = ?2
                    UNION ALL
                    SELECT 0, 'notion', id, parent_note_id, parent_page_id, folder_id, title, icon,
                           is_deleted, sort_order,
                           (is_template = 0 AND IFNULL(
                               CASE WHEN json_valid(properties_json) THEN json_extract(properties_json, '$._syncedSource') END, ''
                           ) != 'true'), page_trash_root_id
                    FROM block_pages WHERE ?1 = 'notion' AND id = ?2
                    UNION ALL
                    SELECT l.depth + 1, 'notes', n.id, n.parent_note_id, n.parent_page_id, n.folder_id, n.title, 'note.text',
                           n.is_deleted, n.sort_order, 1, n.page_trash_root_id
                    FROM lineage l JOIN notes n ON n.id = l.parent_note_id
                    WHERE l.depth < 64 AND l.parent_note_id IS NOT NULL
                    UNION ALL
                    SELECT l.depth + 1, 'notion', p.id, p.parent_note_id, p.parent_page_id, p.folder_id, p.title, p.icon,
                           p.is_deleted, p.sort_order,
                           (p.is_template = 0 AND IFNULL(
                               CASE WHEN json_valid(p.properties_json) THEN json_extract(p.properties_json, '$._syncedSource') END, ''
                           ) != 'true'), p.page_trash_root_id
                    FROM lineage l JOIN block_pages p ON p.id = l.parent_page_id
                    WHERE l.depth < 64 AND l.parent_note_id IS NULL AND l.parent_page_id IS NOT NULL
                )
                SELECT depth, kind, id, parent_note_id, parent_page_id, folder_id, title, icon, is_deleted, sort_order, is_visible, trash_root_id
                FROM lineage
                ORDER BY depth ASC;
                """,
                params: [.text(reference.kind.rawValue), .uuid(reference.id)]
            ) { row in
                let kind: PageTreeKind = row.string(1) == "notes" ? .notes : .notion
                let ref = PageTreeReference(kind: kind, id: try row.uuid(2))
                let parent = Self.parent(noteId: row.optionalUUID(3), pageId: row.optionalUUID(4))
                let rec = Record(
                    reference: ref,
                    parent: parent,
                    folderId: row.optionalUUID(5),
                    title: row.string(6),
                    icon: row.string(7),
                    isDeleted: row.int(8) != 0,
                    sortOrder: row.int(9),
                    isVisible: row.int(10) != 0,
                    trashRootId: row.optionalUUID(11)
                )
                return (row.int(0), rec)
            }

            guard let current = rows.first?.record else { return [] }
            var chain: [Record] = []
            var visited: Set<PageTreeReference> = [current.reference]
            for (_, rec) in rows.dropFirst() {
                guard rec.isVisible, rec.isDeleted == current.isDeleted, visited.insert(rec.reference).inserted else { break }
                chain.append(rec)
            }
            guard !chain.isEmpty else { return [] }
            let byRef = Dictionary(uniqueKeysWithValues: chain.map { ($0.reference, $0) })
            var folderCache: [PageTreeReference: UUID?] = [:]
            folderCache.reserveCapacity(chain.count)
            return chain.reversed().map { record in
                let resolvedFolder = Self.memoizedFolder(of: record, in: byRef, cache: &folderCache) ?? defaultFolderId
                return record.entry(parent: record.visibleParent(in: byRef), folderId: resolvedFolder)
            }
        }
    }

    private static func entries(from records: [Record], defaultFolderId: UUID) -> [PageTreeEntry] {
        let byRef = Dictionary(uniqueKeysWithValues: records.map { ($0.reference, $0) })
        var folderCache: [PageTreeReference: UUID?] = [:]
        folderCache.reserveCapacity(records.count)
        return records.compactMap { record in
            guard record.isVisible else { return nil }
            let resolvedFolder = memoizedFolder(of: record, in: byRef, cache: &folderCache) ?? defaultFolderId
            return record.entry(parent: record.visibleParent(in: byRef), folderId: resolvedFolder)
        }
    }

    private static func memoizedFolder(
        of record: Record,
        in byRef: [PageTreeReference: Record],
        cache: inout [PageTreeReference: UUID?]
    ) -> UUID? {
        if let cached = cache[record.reference] {
            return cached
        }
        var path: [Record] = []
        var current: Record? = record
        var visited: Set<PageTreeReference> = []
        var inherited: UUID? = nil

        while let node = current {
            if let cached = cache[node.reference] {
                inherited = cached
                break
            }
            guard visited.insert(node.reference).inserted else { break }
            path.append(node)
            current = node.parent.flatMap { byRef[$0] }
        }

        // Walk top-down so ancestor folder_id overrides descendant folder_id (identical to `folder(of:in:)`).
        var runningFolder = inherited
        for node in path.reversed() {
            if runningFolder == nil {
                runningFolder = node.folderId
            }
            cache[node.reference] = runningFolder
        }
        return cache[record.reference] ?? record.folderId
    }

    @discardableResult
    public func create(
        kind: PageTreeKind, title: String = "", body: String? = nil, in destination: PageTreeDestination? = nil
    ) throws -> PageTreeReference {
        let destination = try destination ?? .folder(notes.defaultNotesFolder().id)
        switch kind {
        case .notes:
            let document: NoteDocument?
            if let body {
                document = ImportExportService().parseMarkdown(title.isEmpty ? body : "# \(title)\n\n\(body)")
            } else if title.isEmpty {
                document = .empty(defaultParagraphStyle: try notes.loadSettings().newNoteStartsWith)
            } else {
                document = nil
            }
            let note = try notes.createNote(title: title, document: document, placement: destination)
            return .init(kind: .notes, id: note.id)
        case .notion:
            let repository = BlockPageRepository(database: database)
            let blocks = BlockTreeEngine.parseMarkdown(body ?? "")
            let page = try repository.createPage(
                title: title, folderId: notes.defaultNotesFolder().id, blocks: blocks, placement: destination
            )
            return .init(kind: .notion, id: page.id)
        }
    }

    /// Copies every active page in the mixed branch as one library mutation.
    @discardableResult
    public func duplicateSubtree(_ reference: PageTreeReference) throws -> PageTreeReference {
        let defaultFolderId = try notes.defaultNotesFolder().id
        var stagedNoteIds: [UUID] = []
        do {
            return try database.inTransaction { conn in
                let records = try Self.records(on: conn).filter { $0.isVisible && !$0.isDeleted }
                let byRef = Dictionary(uniqueKeysWithValues: records.map { ($0.reference, $0) })
                guard let root = byRef[reference] else { throw Self.missing(reference) }
                let children = Dictionary(grouping: records, by: \.parent)
                var branch: [(record: Record, siblingOrder: Int)] = []
                var copies: [PageTreeReference: PageTreeReference] = [:]
                var pending = [(root, 0)]
                while let (page, order) = pending.popLast() {
                    guard copies[page.reference] == nil else { continue }
                    copies[page.reference] = PageTreeReference(kind: page.reference.kind, id: UUID())
                    branch.append((page, order))
                    for (index, child) in children[page.reference, default: []].enumerated().reversed() {
                        pending.append((child, index))
                    }
                }

                var notionPages: [UUID: BlockPage] = [:]
                var blockIds: [UUID: UUID] = [:]
                for (record, _) in branch where record.reference.kind == .notion {
                    let id = record.reference.id
                    guard let page = try BlockPageRepository.fetchPage(id: id, on: conn) else {
                        throw Self.missing(record.reference)
                    }
                    notionPages[id] = page
                    for entry in BlockTreeEngine.flattenBlocks(page.blocks) {
                        blockIds[entry.block.id] = UUID()
                    }
                }
                let databases = try WorkspaceRepository.prepareTreeDatabaseCopies(pages: copies, on: conn)
                let references = PageTreeCopyReferences(
                    pages: copies, blockIds: blockIds, databaseIds: databases.databaseIds, itemIds: databases.itemIds
                )

                let folderId = Self.folder(of: root, in: byRef) ?? defaultFolderId
                let originalParent = root.visibleParent(in: byRef)
                let nextOrder = (records.lazy.filter {
                    $0.visibleParent(in: byRef) == originalParent
                        && (originalParent != nil || (Self.folder(of: $0, in: byRef) ?? defaultFolderId) == folderId)
                }.map(\.sortOrder).max() ?? -1) + 1
                let now = Date()
                var copiedNotes: [Note] = []
                for (record, siblingOrder) in branch {
                    let original = record.reference
                    let copy = copies[original]!
                    let isRoot = original == reference
                    let parent = isRoot ? originalParent : record.parent.flatMap { copies[$0] }
                    let sortOrder = isRoot ? nextOrder : siblingOrder
                    switch original.kind {
                    case .notes:
                        guard let note = try NoteRepository.fetchNote(id: original.id, on: conn) else {
                            throw Self.missing(original)
                        }
                        stagedNoteIds.append(copy.id)
                        let copied = try notes.duplicateTreeNote(
                            note, id: copy.id, rootTitle: isRoot ? "\(note.title) Copy" : nil,
                            folderId: folderId, sortOrder: sortOrder, now: now, references: references, on: conn
                        )
                        copiedNotes.append(copied)
                    case .notion:
                        let page = notionPages[original.id]!
                        try BlockPageRepository.insertTreePageCopy(
                            page, id: copy.id, rootTitle: isRoot ? "\(page.displayTitle) Copy" : nil,
                            folderId: folderId, sortOrder: sortOrder, now: now, references: references, on: conn
                        )
                    }
                    try Self.writeLocation(for: copy, parent: parent, folderId: folderId, sortOrder: sortOrder, on: conn)
                }
                try NoteRepository.indexOutgoingLinks(copiedNotes, on: conn)
                try WorkspaceRepository.insertTreeDatabaseCopies(databases, references: references, now: now, on: conn)
                return copies[reference]!
            }
        } catch {
            for id in stagedNoteIds { try? notes.attachmentStore.deleteNoteDirectory(noteId: id) }
            throw error
        }
    }

    @discardableResult
    public func move(_ reference: PageTreeReference, to destination: PageTreeDestination, sortOrder: Int? = nil) throws -> Int {
        try database.inTransaction { conn in
            try Self.place(reference, in: destination, sortOrder: sortOrder, on: conn)
        }
    }

    public func move(_ reference: PageTreeReference, beside sibling: PageTreeReference, position: PageTreeSiblingPosition) throws {
        guard reference != sibling else {
            throw RepositoryError.invalidOperation("Choose a different page as the sibling.")
        }
        let defaultFolderId = try notes.defaultNotesFolder().id
        try database.inTransaction { conn in
            let records = try Self.records(on: conn)
            let byRef = Dictionary(uniqueKeysWithValues: records.map { ($0.reference, $0) })
            guard let source = byRef[reference], source.isVisible, !source.isDeleted else { throw Self.missing(reference) }
            guard let target = byRef[sibling], target.isVisible, !target.isDeleted else { throw Self.missing(sibling) }
            let parent = target.visibleParent(in: byRef)
            let folderId = Self.folder(of: target, in: byRef) ?? defaultFolderId
            let destination = parent.map(PageTreeDestination.page) ?? .folder(folderId)
            var siblings = records.filter { record in
                guard record.isVisible, !record.isDeleted, record.reference != reference else { return false }
                return record.visibleParent(in: byRef) == parent
                    && (parent != nil || (Self.folder(of: record, in: byRef) ?? defaultFolderId) == folderId)
            }
            guard let targetIndex = siblings.firstIndex(where: { $0.reference == sibling }) else { throw Self.missing(sibling) }
            let positionIndex = targetIndex + (position == .after ? 1 : 0)
            siblings.insert(source, at: positionIndex)
            _ = try Self.place(reference, in: destination, sortOrder: positionIndex, records: records, byRef: byRef, on: conn)
            for (index, record) in siblings.enumerated() where record.reference != reference && record.sortOrder != index {
                try conn.run("UPDATE \(Self.table(for: record.reference.kind)) SET sort_order = ? WHERE id = ?;",
                             params: [.int(Int64(index)), .uuid(record.reference.id)])
            }
        }
    }

    public func trash(_ reference: PageTreeReference) throws {
        try database.inTransaction { conn in
            let records = try Self.records(on: conn)
            guard let root = records.first(where: { $0.reference == reference }) else {
                throw Self.missing(reference)
            }
            guard !root.isDeleted else { return }
            let children = Dictionary(grouping: records.compactMap { record in
                record.isDeleted ? nil : record.parent.map { (parent: $0, child: record) }
            }, by: \.parent)
            var pending = [root]
            let now = Date()
            while let record = pending.popLast() {
                try Self.setDeleted(true, for: record, trashRootId: reference.id, now: now, on: conn)
                pending.append(contentsOf: children[record.reference, default: []].map(\.child))
            }
        }
    }

    public func restore(_ reference: PageTreeReference) throws {
        let fallbackFolderId = try notes.defaultNotesFolder().id
        try database.inTransaction { conn in
            let records = try Self.records(on: conn)
            let byRef = Dictionary(uniqueKeysWithValues: records.map { ($0.reference, $0) })
            guard let root = byRef[reference] else { throw Self.missing(reference) }
            guard root.isDeleted else { return }
            let parent = root.parent.flatMap { byRef[$0] }
            if let parent, parent.isDeleted {
                let folderId = Self.folder(of: root, in: byRef) ?? fallbackFolderId
                try Self.writeLocation(for: reference, parent: nil, folderId: folderId, sortOrder: root.sortOrder, on: conn)
            }
            let children = Dictionary(grouping: records.compactMap { record in
                guard record.isDeleted,
                      record.trashRootId == root.trashRootId,
                      let parent = record.parent else { return nil as (parent: PageTreeReference, child: Record)? }
                return (parent: parent, child: record)
            }, by: \.parent)
            var pending = [root]
            let now = Date()
            while let record = pending.popLast() {
                try Self.setDeleted(false, for: record, trashRootId: nil, now: now, on: conn)
                // Before v7 only block pages cascaded through their own block-page descendants.
                if root.trashRootId != nil || reference.kind == .notion {
                    pending.append(contentsOf: children[record.reference, default: []].map(\.child))
                }
            }
        }
    }

    internal static func place(
        _ reference: PageTreeReference, in destination: PageTreeDestination, sortOrder: Int? = nil, on conn: DatabaseConnection
    ) throws -> Int {
        let records = try Self.records(on: conn)
        let byRef = Dictionary(uniqueKeysWithValues: records.map { ($0.reference, $0) })
        return try place(reference, in: destination, sortOrder: sortOrder, records: records, byRef: byRef, on: conn)
    }

    /// O(depth) indexed placement fast-path for newly created leaf pages (zero descendants, cycle-free)
    /// avoiding full-table `records(on:)` scans of `notes` + `block_pages`.
    internal static func placeNewLeaf(
        _ reference: PageTreeReference,
        in destination: PageTreeDestination,
        sortOrder: Int? = nil,
        fallbackFolderId: UUID? = nil,
        on conn: DatabaseConnection
    ) throws -> (parent: PageTreeReference?, folderId: UUID?, sortOrder: Int) {
        let parent: PageTreeReference?
        let resolvedFolderId: UUID?

        switch destination {
        case .folder(let id):
            guard try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(id)]) > 0 else {
                throw RepositoryError.folderNotFound(id)
            }
            parent = nil
            resolvedFolderId = id
        case .page(let target):
            guard target != reference else {
                if reference.kind == .notion, target.kind == .notion {
                    throw BlockPageRepositoryError.cyclicParentHierarchy(pageId: reference.id, targetParentId: target.id)
                }
                throw RepositoryError.invalidOperation("A page cannot be moved inside itself or one of its descendants.")
            }
            // Walk up ancestors via PK lookups to validate target and inherit top-most folder_id.
            var cursor: PageTreeReference? = target
            var visited: Set<PageTreeReference> = []
            var ancestorFolderId: UUID? = nil
            var isFirst = true
            while let current = cursor, visited.insert(current).inserted {
                let row: (parentNoteId: UUID?, parentPageId: UUID?, folderId: UUID?, isDeleted: Bool, isVisible: Bool)?
                switch current.kind {
                case .notes:
                    row = try conn.queryOne(
                        "SELECT parent_note_id, parent_page_id, folder_id, is_deleted, 1 FROM notes WHERE id = ?;",
                        params: [.uuid(current.id)]
                    ) { ($0.optionalUUID(0), $0.optionalUUID(1), $0.optionalUUID(2), $0.int(3) != 0, true) }
                case .notion:
                    row = try conn.queryOne(
                        """
                        SELECT parent_note_id, parent_page_id, folder_id, is_deleted,
                               (is_template = 0 AND IFNULL(
                                   CASE WHEN json_valid(properties_json) THEN json_extract(properties_json, '$._syncedSource') END, ''
                               ) != 'true')
                        FROM block_pages WHERE id = ?;
                        """,
                        params: [.uuid(current.id)]
                    ) { ($0.optionalUUID(0), $0.optionalUUID(1), $0.optionalUUID(2), $0.int(3) != 0, $0.int(4) != 0) }
                }
                guard let info = row else {
                    if isFirst { throw missing(target) }
                    break
                }
                if isFirst {
                    guard info.isVisible, !info.isDeleted else { throw missing(target) }
                    isFirst = false
                }
                if let f = info.folderId {
                    ancestorFolderId = f
                }
                cursor = Self.parent(noteId: info.parentNoteId, pageId: info.parentPageId)
            }
            parent = target
            resolvedFolderId = ancestorFolderId ?? fallbackFolderId
        }

        let order: Int
        if let sortOrder {
            order = sortOrder
        } else if let parent {
            let maxNotes: Int
            let maxPages: Int
            switch parent.kind {
            case .notes:
                maxNotes = try conn.scalarInt(
                    "SELECT COALESCE(MAX(sort_order), -1) FROM notes WHERE is_deleted = 0 AND id != ? AND parent_note_id = ?;",
                    params: [.uuid(reference.id), .uuid(parent.id)]
                )
                maxPages = try conn.scalarInt(
                    """
                    SELECT COALESCE(MAX(sort_order), -1) FROM block_pages
                    WHERE is_deleted = 0 AND is_template = 0 AND id != ? AND parent_note_id = ?;
                    """,
                    params: [.uuid(reference.id), .uuid(parent.id)]
                )
            case .notion:
                maxNotes = try conn.scalarInt(
                    "SELECT COALESCE(MAX(sort_order), -1) FROM notes WHERE is_deleted = 0 AND id != ? AND parent_note_id IS NULL AND parent_page_id = ?;",
                    params: [.uuid(reference.id), .uuid(parent.id)]
                )
                maxPages = try conn.scalarInt(
                    """
                    SELECT COALESCE(MAX(sort_order), -1) FROM block_pages
                    WHERE is_deleted = 0 AND is_template = 0 AND id != ? AND parent_note_id IS NULL AND parent_page_id = ?;
                    """,
                    params: [.uuid(reference.id), .uuid(parent.id)]
                )
            }
            order = max(maxNotes, maxPages) + 1
        } else if let resolvedFolderId {
            let maxNotes = try conn.scalarInt(
                """
                SELECT COALESCE(MAX(sort_order), -1) FROM notes
                WHERE is_deleted = 0 AND id != ? AND folder_id = ? AND parent_note_id IS NULL AND parent_page_id IS NULL;
                """,
                params: [.uuid(reference.id), .uuid(resolvedFolderId)]
            )
            let maxPages = try conn.scalarInt(
                """
                SELECT COALESCE(MAX(sort_order), -1) FROM block_pages
                WHERE is_deleted = 0 AND is_template = 0 AND id != ? AND folder_id = ? AND parent_note_id IS NULL AND parent_page_id IS NULL;
                """,
                params: [.uuid(reference.id), .uuid(resolvedFolderId)]
            )
            order = max(maxNotes, maxPages) + 1
        } else {
            order = 0
        }

        try writeLocation(for: reference, parent: parent, folderId: resolvedFolderId, sortOrder: order, on: conn)
        return (parent: parent, folderId: resolvedFolderId, sortOrder: order)
    }

    internal static func parent(of reference: PageTreeReference, on conn: DatabaseConnection) throws -> PageTreeReference? {
        try conn.queryOne(
            "SELECT parent_note_id, parent_page_id FROM \(table(for: reference.kind)) WHERE id = ?;",
            params: [.uuid(reference.id)]
        ) { row in
            Self.parent(noteId: row.optionalUUID(0), pageId: row.optionalUUID(1))
        } ?? nil
    }

    private static func parent(noteId: UUID?, pageId: UUID?) -> PageTreeReference? {
        noteId.map { PageTreeReference(kind: .notes, id: $0) }
            ?? pageId.map { PageTreeReference(kind: .notion, id: $0) }
    }

    private static func place(
        _ reference: PageTreeReference, in destination: PageTreeDestination, sortOrder: Int?,
        records: [Record], byRef: [PageTreeReference: Record], on conn: DatabaseConnection
    ) throws -> Int {
        guard let source = byRef[reference] else { throw missing(reference) }

        let parent: PageTreeReference?
        let folderId: UUID?
        switch destination {
        case .folder(let id):
            guard try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(id)]) > 0 else {
                throw RepositoryError.folderNotFound(id)
            }
            folderId = id
            parent = nil
        case .page(let target):
            guard let record = byRef[target], record.isVisible, !record.isDeleted else { throw missing(target) }
            var ancestor: PageTreeReference? = target
            var visited: Set<PageTreeReference> = []
            while let next = ancestor, visited.insert(next).inserted {
                guard next != reference else {
                    if reference.kind == .notion, target.kind == .notion {
                        throw BlockPageRepositoryError.cyclicParentHierarchy(pageId: reference.id, targetParentId: target.id)
                    }
                    throw RepositoryError.invalidOperation("A page cannot be moved inside itself or one of its descendants.")
                }
                ancestor = byRef[next]?.parent
            }
            folderId = folder(of: record, in: byRef) ?? source.folderId
            parent = target
        }

        let order = sortOrder ?? ((records.lazy.filter {
            !$0.isDeleted && $0.isVisible && $0.reference != reference && $0.parent == parent
                && (parent != nil || $0.folderId == folderId)
        }.map(\.sortOrder).max() ?? -1) + 1)
        try writeLocation(for: reference, parent: parent, folderId: folderId, sortOrder: order, on: conn)

        if let folderId {
            let children = Dictionary(grouping: records.compactMap { record in
                record.parent.map { (parent: $0, child: record) }
            }, by: \.parent)
            var pending = children[reference, default: []].map(\.child)
            while let descendant = pending.popLast() {
                if descendant.folderId != folderId {
                    try conn.run("UPDATE \(table(for: descendant.reference.kind)) SET folder_id = ? WHERE id = ?;",
                                 params: [.uuid(folderId), .uuid(descendant.reference.id)])
                }
                pending.append(contentsOf: children[descendant.reference, default: []].map(\.child))
            }
        }
        return order
    }

    internal func fetchPlacements() throws -> [PageTreePlacement] {
        try database.read { conn in
            try Self.records(on: conn).compactMap { record in
                guard record.parent?.kind == .notes || (record.reference.kind == .notes && record.parent != nil)
                        || record.trashRootId != nil else { return nil }
                return PageTreePlacement(reference: record.reference, parent: record.parent, trashRootId: record.trashRootId)
            }
        }
    }

    internal func restorePlacements(_ placements: [PageTreePlacement]) throws {
        try database.inTransaction { conn in
            for placement in placements {
                try conn.run("""
                    UPDATE \(Self.table(for: placement.reference.kind))
                    SET parent_note_id = ?, parent_page_id = ?, page_trash_root_id = ? WHERE id = ?;
                    """, params: [
                        .optionalUUID(placement.parent?.kind == .notes ? placement.parent?.id : nil),
                        .optionalUUID(placement.parent?.kind == .notion ? placement.parent?.id : nil),
                        .optionalUUID(placement.trashRootId),
                        .uuid(placement.reference.id)
                    ])
            }
        }
    }

    private struct Record {
        let reference: PageTreeReference
        let parent: PageTreeReference?
        let folderId: UUID?
        let title: String
        let icon: String
        let isDeleted: Bool
        let sortOrder: Int
        let isVisible: Bool
        let trashRootId: UUID?

        func visibleParent(in records: [PageTreeReference: Record]) -> PageTreeReference? {
            guard let parent, let record = records[parent], record.isVisible, record.isDeleted == isDeleted else { return nil }
            return parent
        }

        func entry(parent: PageTreeReference?, folderId: UUID) -> PageTreeEntry {
            .init(reference: reference, parent: parent, originalParent: isDeleted ? self.parent : nil,
                  folderId: folderId, title: title, icon: icon,
                  isDeleted: isDeleted, sortOrder: sortOrder)
        }
    }

    private static func records(
        on conn: DatabaseConnection, scopedTo folderId: UUID? = nil, includeUnfiled: Bool = false, activeOnly: Bool = false
    ) throws -> [Record] {
        let folderScope = folderId == nil ? "" : folderScopeSQL(includeUnfiled: includeUnfiled)
        let notesSource = folderId == nil ? "notes n" : "related r JOIN notes n ON r.kind = 'notes' AND n.id = r.id"
        let pagesSource = folderId == nil ? "block_pages p" : "related r JOIN block_pages p ON r.kind = 'notion' AND p.id = r.id"
        let notesWhere = (folderId == nil && activeOnly) ? " WHERE n.is_deleted = 0" : ""
        let pagesWhere = (folderId == nil && activeOnly) ? " WHERE p.is_deleted = 0 AND p.is_template = 0" : ""
        return try conn.query("""
            \(folderScope)
            SELECT 'notes', n.id, n.parent_note_id, n.parent_page_id, n.folder_id, n.title, 'note.text',
                   n.is_deleted, n.sort_order, n.created_at, 1, n.page_trash_root_id FROM \(notesSource)\(notesWhere)
            UNION ALL
            SELECT 'notion', p.id, p.parent_note_id, p.parent_page_id, p.folder_id, p.title, p.icon,
                   p.is_deleted, p.sort_order, p.created_at,
                   (p.is_template = 0 AND IFNULL(
                       CASE WHEN json_valid(p.properties_json) THEN json_extract(p.properties_json, '$._syncedSource') END, ''
                   ) != 'true'), p.page_trash_root_id FROM \(pagesSource)\(pagesWhere)
            ORDER BY 9, 10, 2, 1;
            """, params: folderId.map { [.uuid($0)] } ?? []) { row in
                let reference = PageTreeReference(kind: row.string(0) == "notes" ? .notes : .notion, id: try row.uuid(1))
                let parent = Self.parent(noteId: row.optionalUUID(2), pageId: row.optionalUUID(3))
                return Record(reference: reference, parent: parent, folderId: row.optionalUUID(4), title: row.string(5),
                              icon: row.string(6), isDeleted: row.int(7) != 0, sortOrder: row.int(8),
                              isVisible: row.int(10) != 0, trashRootId: row.optionalUUID(11))
            }
    }

    private static func folderScopeSQL(includeUnfiled: Bool) -> String {
        // Walk down from stored placements in the folder. Some descendants have no
        // stored folder, and some older rows have a folder superseded by an ancestor.
        // Read those ancestors as well so the shared inheritance rules resolve both cases.
        """
        WITH RECURSIVE descendants(kind, id) AS (
            SELECT 'notes', id FROM notes WHERE folder_id = ?1
            UNION SELECT 'notion', id FROM block_pages WHERE folder_id = ?1\(includeUnfiled ? " OR folder_id IS NULL" : "")
            UNION SELECT 'notes', n.id FROM descendants d JOIN notes n ON n.parent_note_id = d.id
                WHERE d.kind = 'notes'
            UNION SELECT 'notion', p.id FROM descendants d JOIN block_pages p ON p.parent_note_id = d.id
                WHERE d.kind = 'notes'
            UNION SELECT 'notes', n.id FROM descendants d JOIN notes n ON n.parent_page_id = d.id
                WHERE d.kind = 'notion' AND n.parent_note_id IS NULL
            UNION SELECT 'notion', p.id FROM descendants d JOIN block_pages p ON p.parent_page_id = d.id
                WHERE d.kind = 'notion' AND p.parent_note_id IS NULL
        ),
        related(kind, id) AS (
            SELECT kind, id FROM descendants
            UNION SELECT CASE WHEN n.parent_note_id IS NULL THEN 'notion' ELSE 'notes' END,
                         COALESCE(n.parent_note_id, n.parent_page_id)
                FROM related r JOIN notes n ON n.id = r.id
                WHERE r.kind = 'notes' AND (n.parent_note_id IS NOT NULL OR n.parent_page_id IS NOT NULL)
            UNION SELECT CASE WHEN p.parent_note_id IS NULL THEN 'notion' ELSE 'notes' END,
                         COALESCE(p.parent_note_id, p.parent_page_id)
                FROM related r JOIN block_pages p ON p.id = r.id
                WHERE r.kind = 'notion' AND (p.parent_note_id IS NOT NULL OR p.parent_page_id IS NOT NULL)
        )
        """
    }

    private static func folder(of record: Record, in byRef: [PageTreeReference: Record]) -> UUID? {
        var current: Record? = record
        var result = record.folderId
        var visited: Set<PageTreeReference> = []
        while let child = current, visited.insert(child.reference).inserted {
            result = child.folderId ?? result
            current = child.parent.flatMap { byRef[$0] }
        }
        return result
    }

    private static func writeLocation(
        for reference: PageTreeReference, parent: PageTreeReference?, folderId: UUID?, sortOrder: Int, on conn: DatabaseConnection
    ) throws {
        try conn.run("""
            UPDATE \(table(for: reference.kind))
            SET parent_note_id = ?, parent_page_id = ?, folder_id = COALESCE(?, folder_id), sort_order = ?, updated_at = ?
            WHERE id = ?;
            """, params: [
                .optionalUUID(parent?.kind == .notes ? parent?.id : nil),
                .optionalUUID(parent?.kind == .notion ? parent?.id : nil),
                .optionalUUID(folderId), .int(Int64(sortOrder)), .date(Date()), .uuid(reference.id)
            ])
    }

    private static func setDeleted(
        _ deleted: Bool, for record: Record, trashRootId: UUID?, now: Date, on conn: DatabaseConnection
    ) throws {
        switch record.reference.kind {
        case .notes:
            try NoteRepository.setPageTreeNoteDeleted(deleted, id: record.reference.id, trashRootId: trashRootId, now: now, on: conn)
        case .notion:
            try conn.run("UPDATE block_pages SET is_deleted = ?, page_trash_root_id = ?, updated_at = ? WHERE id = ?;",
                         params: [.bool(deleted), .optionalUUID(trashRootId), .date(now), .uuid(record.reference.id)])
        }
    }

    private static func table(for kind: PageTreeKind) -> String {
        kind == .notes ? "notes" : "block_pages"
    }

    private static func missing(_ reference: PageTreeReference) -> any Error {
        switch reference.kind {
        case .notes: RepositoryError.noteNotFound(reference.id)
        case .notion: BlockPageRepositoryError.pageNotFound(reference.id)
        }
    }
}

/// In-document references that point into the copied branch follow the new entity IDs.
internal struct PageTreeCopyReferences {
    private static let markdownLinkDestinations = try? NSRegularExpression(pattern: #"\]\(<?(aexus://[^\s)>]+)"#, options: .caseInsensitive)

    let pages: [PageTreeReference: PageTreeReference]
    let blockIds: [UUID: UUID]
    let databaseIds: [UUID: UUID]
    let itemIds: [UUID: UUID]

    func cloneBlock(_ block: PageBlock) -> PageBlock {
        BlockTreeEngine.cloneWithFreshIDs(block, blockIds: blockIds) { copy in
            if let target = copy.targetPageId, let mapped = pages[.init(kind: .notion, id: target)] {
                copy.targetPageId = mapped.id
            }
            if let database = copy.inlineDatabaseId, let mapped = databaseIds[database] {
                copy.inlineDatabaseId = mapped
            }
            remap(&copy.richRuns)
            if copy.type.supportsInlineText, copy.type != .codeBlock, copy.type != .equation {
                copy.text = remapMarkdownLinks(copy.text)
            }
            copy.bookmarkURL = copy.bookmarkURL.map(remapURL)
        }
    }

    func remap(_ value: PropertyValue) -> PropertyValue {
        if case .url(let url) = value { return .url(remapURL(url)) }
        return value
    }

    private func remapMarkdownLinks(_ text: String) -> String {
        guard text.contains("://"), let pattern = Self.markdownLinkDestinations else { return text }
        let result = NSMutableString(string: text)
        let range = NSRange(location: 0, length: result.length)
        for match in pattern.matches(in: text, range: range).reversed() {
            let destination = match.range(at: 1)
            let original = result.substring(with: destination)
            let mapped = remapURL(original)
            if mapped != original {
                result.replaceCharacters(in: destination, with: mapped)
            }
        }
        return result as String
    }

    func remap(_ document: inout NoteDocument) {
        for index in document.segments.indices {
            switch document.segments[index] {
            case .richText(let id, var paragraphs):
                for paragraph in paragraphs.indices {
                    remap(&paragraphs[paragraph].runs)
                }
                document.segments[index] = .richText(id: id, paragraphs: paragraphs)
            case .database(let id, let databaseId, let viewType):
                if let mapped = databaseIds[databaseId] {
                    document.segments[index] = .database(id: id, databaseId: mapped, preferredViewType: viewType)
                }
            default:
                break
            }
        }
    }

    private func remap(_ runs: inout [TextRun]) {
        for index in runs.indices {
            switch runs[index].link {
            case .note(let id, let title):
                if let mapped = pages[.init(kind: .notes, id: id)] {
                    runs[index].link = .note(noteId: mapped.id, title: title)
                }
            case .url(let url):
                runs[index].link = .url(remapURL(url))
            case nil:
                break
            }
        }
    }

    func remapURL(_ raw: String) -> String {
        guard var uri = AexusEntityURI.parse(raw) else { return raw }
        let mapped: UUID?
        switch uri.kind {
        case .note: mapped = pages[.init(kind: .notes, id: uri.entityId)]?.id
        case .blockPage: mapped = pages[.init(kind: .notion, id: uri.entityId)]?.id
        case .workspaceDatabase: mapped = databaseIds[uri.entityId]
        case .workspaceItem: mapped = itemIds[uri.entityId]
        default: mapped = nil
        }
        guard let mapped else { return raw }
        uri.entityId = mapped
        if uri.kind == .blockPage, let oldBlock = uri.subId.flatMap(UUID.init(uuidString:)),
           let newBlock = blockIds[oldBlock] {
            uri.subId = newBlock.uuidString
        }
        return uri.urlString
    }
}
