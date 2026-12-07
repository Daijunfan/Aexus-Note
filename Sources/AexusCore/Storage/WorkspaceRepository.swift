import Foundation

public enum WorkspaceRepositoryError: Error, LocalizedError, Sendable {
    case databaseNotFound(UUID)
    case itemNotFound(UUID)
    case columnNotFound(UUID)
    case subtaskNotFound(UUID)
    case invalidData(String)
    public var errorDescription: String? {
        switch self {
        case .databaseNotFound(let id): return "Workspace database not found: \(id)"
        case .itemNotFound(let id): return "Workspace item not found: \(id)"
        case .columnNotFound(let id): return "Kanban column not found: \(id)"
        case .subtaskNotFound(let id): return "Subtask not found: \(id)"
        case .invalidData(let message): return "Invalid workspace data: \(message)"
        }
    }
}

/// Thread-safe SQLite repository powering multi-view Workspace Databases (Board, Table, List, Calendar, Gallery).
public final class WorkspaceRepository: @unchecked Sendable {
    public let database: DatabaseManager
    private static let epochEncoderKey = "com.aexus.core.workspace.json.encoder.epoch"
    private static let epochDecoderKey = "com.aexus.core.workspace.json.decoder.epoch"
    private static let dbSelectColumns = "id, title, icon, color_hex, folder_id, columns_json, properties_json, views_json, default_view, created_at, updated_at"
    private static let itemSelectColumns = "id, database_id, title, notes, column_id, sort_order, is_completed, completed_at, due_date, has_time, priority, is_flagged, tags_json, cover_color_hex, subtasks_json, property_values_json, linked_note_id, linked_checklist_item_id, created_at, updated_at"
    private static func makeEncoder() -> JSONEncoder {
        let dict = Thread.current.threadDictionary
        if let cached = dict[epochEncoderKey] as? JSONEncoder { return cached }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        dict[epochEncoderKey] = encoder
        return encoder
    }
    private static func makeDecoder() -> JSONDecoder {
        let dict = Thread.current.threadDictionary
        if let cached = dict[epochDecoderKey] as? JSONDecoder { return cached }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        dict[epochDecoderKey] = decoder
        return decoder
    }
    public init(database: DatabaseManager) {
        self.database = database
    }
    @discardableResult public func setDefaultNewItemColumn(databaseId: UUID, columnId: UUID?) throws -> WorkspaceDatabase {
        try mutateDatabase(id: databaseId) { db in
            if let columnId, !db.columns.contains(where: { $0.id == columnId }) {
                throw WorkspaceRepositoryError.columnNotFound(columnId)
            }
            for idx in db.columns.indices { db.columns[idx].isDefaultNewItemStage = (db.columns[idx].id == columnId) }
        }
    }

    // MARK: - Database CRUD
    public func hasAnyDatabases() throws -> Bool {
        try database.read { try $0.queryOne("SELECT 1 FROM workspace_databases LIMIT 1;") { _ in true } ?? false }
    }
    public func fetchDatabases() throws -> [WorkspaceDatabase] {
        try database.read { conn in
            let decoder = Self.makeDecoder()
            return try conn.query("SELECT \(Self.dbSelectColumns) FROM workspace_databases ORDER BY created_at ASC;") {
                try Self.mapDatabase($0, decoder: decoder)
            }
        }
    }
    public func fetchDatabase(id: UUID) throws -> WorkspaceDatabase? {
        try database.read { try Self.fetchDatabase(id: id, on: $0) }
    }
    @discardableResult public func moveDatabase(id: UUID, toFolder folderId: UUID?) throws -> WorkspaceDatabase {
        try mutateDatabase(id: id) { $0.folderId = folderId }
    }
    @discardableResult public func saveDatabase(_ workspaceDatabase: WorkspaceDatabase) throws -> WorkspaceDatabase {
        try saveDatabase(workspaceDatabase, parentPageId: nil)
    }
    @discardableResult public func saveDatabase(_ workspaceDatabase: WorkspaceDatabase, parentPageId: UUID?) throws -> WorkspaceDatabase {
        var updated = workspaceDatabase
        updated.updatedAt = Date()
        try database.inTransaction { conn in
            try Self.upsertDatabase(updated, on: conn)
            if let parentPageId {
                try conn.run("UPDATE workspace_databases SET parent_page_id = ? WHERE id = ?;", params: [.uuid(parentPageId), .uuid(updated.id)])
            }
        }
        return updated
    }
    public func deleteDatabase(id: UUID) throws {
        try database.inTransaction { try $0.run("DELETE FROM workspace_databases WHERE id = ?;", params: [.uuid(id)]) }
    }
    @discardableResult public func updateColumns(databaseId: UUID, columns: [KanbanColumn]) throws -> WorkspaceDatabase {
        try updateColumnsSyncingItems(databaseId: databaseId, columns: columns).database
    }
    @discardableResult public func updateColumnsSyncingItems(databaseId: UUID, columns: [KanbanColumn]) throws -> (database: WorkspaceDatabase, updatedItems: [WorkspaceItem]) {
        let now = Date()
        return try database.inTransaction { conn in
            guard var db = try Self.fetchDatabase(id: databaseId, on: conn) else { throw WorkspaceRepositoryError.databaseNotFound(databaseId) }
            let oldColumnsById = Dictionary(db.columns.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            let newColumnsById = Dictionary(columns.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            db.columns = columns; db.updatedAt = now
            try Self.upsertDatabase(db, on: conn)
            let existingItems = try Self.fetchItems(databaseId: databaseId, on: conn)
            var updatedItems: [WorkspaceItem] = []
            for var item in existingItems {
                guard let newCol = newColumnsById[item.columnId] else { continue }
                let stageChanged = oldColumnsById[item.columnId]?.isCompletedStage != newCol.isCompletedStage
                guard (stageChanged || newCol.isCompletedStage), item.isCompleted != newCol.isCompletedStage else { continue }
                item.isCompleted = newCol.isCompletedStage
                item.completedAt = newCol.isCompletedStage ? (item.completedAt ?? now) : nil
                item.updatedAt = now
                try Self.upsertItem(item, on: conn)
                updatedItems.append(item)
            }
            return (database: db, updatedItems: updatedItems)
        }
    }
    @discardableResult public func updateProperties(databaseId: UUID, properties: [DatabasePropertySchema]) throws -> WorkspaceDatabase {
        try mutateDatabase(id: databaseId) { $0.properties = properties }
    }
    @discardableResult public func updateViews(databaseId: UUID, views: [DatabaseViewConfig]) throws -> WorkspaceDatabase {
        try mutateDatabase(id: databaseId) { $0.views = views }
    }

    // MARK: - Item CRUD
    public func fetchItems(databaseId: UUID) throws -> [WorkspaceItem] {
        try AexusPerfMetrics.shared.measure(.workspaceQuery) {
            try database.read { try Self.fetchItems(databaseId: databaseId, on: $0) }
        }
    }
    private static func fetchItems(databaseId: UUID, on conn: DatabaseConnection) throws -> [WorkspaceItem] {
        let decoder = makeDecoder()
        return try conn.query(
            "SELECT \(itemSelectColumns) FROM workspace_items WHERE database_id = ? ORDER BY sort_order ASC, created_at ASC;",
            params: [.uuid(databaseId)]
        ) { try mapItem($0, decoder: decoder) }
    }
    internal struct TreeDatabaseCopies {
        var sources: [(database: WorkspaceDatabase, owner: UUID, items: [WorkspaceItem])] = []
        var databaseIds: [UUID: UUID] = [:]
        var itemIds: [UUID: UUID] = [:]
    }
    internal static func prepareTreeDatabaseCopies(pages: [PageTreeReference: PageTreeReference], on conn: DatabaseConnection) throws -> TreeDatabaseCopies {
        var copies = TreeDatabaseCopies()
        guard pages.keys.contains(where: { $0.kind == .notion }) else { return copies }
        let ownership = try conn.query("SELECT id, parent_page_id FROM workspace_databases WHERE parent_page_id IS NOT NULL AND is_system_reminders = 0;") {
            (try $0.uuid(0), try $0.uuid(1))
        }
        for (id, owner) in ownership {
            guard let copyOfOwner = pages[.init(kind: .notion, id: owner)], let database = try fetchDatabase(id: id, on: conn) else { continue }
            let items = try fetchItems(databaseId: id, on: conn)
            copies.sources.append((database, copyOfOwner.id, items))
            copies.databaseIds[id] = UUID()
            for item in items { copies.itemIds[item.id] = UUID() }
        }
        return copies
    }
    internal static func insertTreeDatabaseCopies(_ copies: TreeDatabaseCopies, references: PageTreeCopyReferences, now: Date, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        for (source, owner, items) in copies.sources {
            var database = source
            database.id = copies.databaseIds[source.id]!; database.createdAt = now; database.updatedAt = now
            try upsertDatabase(database, on: conn)
            var config = try DatabaseAdvancedConfigRepository.fetchConfig(databaseId: source.id, on: conn)
            config.updatedAt = now
            for idx in config.relations.indices {
                let target = config.relations[idx].targetDatabaseId
                config.relations[idx].targetDatabaseId = copies.databaseIds[target] ?? target
            }
            let relations = config.itemRelationsByKey, spans = config.timelineSpansByKey
            config.itemRelationsByKey = [:]; config.timelineSpansByKey = [:]
            for var item in items {
                let oldId = item.id
                item.id = copies.itemIds[oldId]!; item.databaseId = database.id; item.createdAt = now; item.updatedAt = now
                if let noteId = item.linkedNoteId, let copy = references.pages[.init(kind: .notes, id: noteId)] {
                    item.linkedNoteId = copy.id
                } else {
                    item.linkedChecklistItemId = nil
                }
                item.propertyValues = item.propertyValues.mapValues(references.remap)
                for idx in item.subtasks.indices { item.subtasks[idx].id = UUID() }
                try upsertItem(item, on: conn)
                config.itemRelationsByKey[item.id.uuidString] = relations[oldId.uuidString]?.mapValues {
                    $0.map { target in UUID(uuidString: target).flatMap { copies.itemIds[$0] }?.uuidString ?? target }
                }
                config.timelineSpansByKey[item.id.uuidString] = spans[oldId.uuidString]
            }
            config.dependencies = config.dependencies.compactMap { edge in
                guard let from = copies.itemIds[edge.fromItemId], let to = copies.itemIds[edge.toItemId] else { return nil }
                var copy = edge; copy.id = UUID(); copy.fromItemId = from; copy.toItemId = to
                return copy
            }
            for idx in config.templates.indices {
                config.templates[idx].defaultPropertyValuesByKey = config.templates[idx].defaultPropertyValuesByKey.mapValues(references.remap)
            }
            try conn.run(
                "UPDATE workspace_databases SET parent_page_id = ?, advanced_config_json = ? WHERE id = ?;",
                params: [.uuid(owner), .text(try encodeJSONString(config, encoder: encoder)), .uuid(database.id)]
            )
        }
    }
    public func fetchAllItems() throws -> [WorkspaceItem] {
        try AexusPerfMetrics.shared.measure(.workspaceQuery) {
            try database.read { conn in
                let decoder = Self.makeDecoder()
                return try conn.query("SELECT \(Self.itemSelectColumns) FROM workspace_items ORDER BY sort_order ASC, created_at ASC;") {
                    try Self.mapItem($0, decoder: decoder)
                }
            }
        }
    }
    public func fetchItem(id: UUID) throws -> WorkspaceItem? {
        try database.read { try Self.fetchItem(id: id, on: $0) }
    }
    @discardableResult public func saveItem(_ item: WorkspaceItem, completion: Bool? = nil) throws -> WorkspaceItem {
        let now = Date()
        return try database.inTransaction { conn in
            if let completion { return try Self.applyCompletionState(to: item, isCompleted: completion, now: now, on: conn) }
            var updated = item; updated.updatedAt = now
            guard try conn.scalarInt("SELECT COUNT(*) FROM workspace_databases WHERE id = ?;", params: [.uuid(updated.databaseId)]) > 0 else {
                throw WorkspaceRepositoryError.databaseNotFound(updated.databaseId)
            }
            try Self.upsertItem(updated, on: conn)
            return updated
        }
    }
    public func deleteItem(id: UUID) throws {
        try database.inTransaction { try $0.run("DELETE FROM workspace_items WHERE id = ?;", params: [.uuid(id)]) }
    }
    public func reorderItems(databaseId: UUID, columnId: UUID, orderedItemIds: [UUID]) throws {
        let now = Date()
        try database.inTransaction { conn in
            guard let db = try Self.fetchDatabase(id: databaseId, on: conn) else { throw WorkspaceRepositoryError.databaseNotFound(databaseId) }
            guard let targetColumn = db.columns.first(where: { $0.id == columnId }) else { throw WorkspaceRepositoryError.columnNotFound(columnId) }
            guard !orderedItemIds.isEmpty else { return }
            let states: [(id: UUID, columnId: UUID, sortOrder: Int, isCompleted: Bool, completedAt: Date?)] = try conn.query(
                "SELECT id, column_id, sort_order, is_completed, completed_at FROM workspace_items WHERE database_id = ?;",
                params: [.uuid(databaseId)]
            ) { (try $0.uuid(0), try $0.uuid(1), $0.int(2), $0.bool(3), $0.optionalDate(4)) }
            var itemsById = Dictionary(uniqueKeysWithValues: states.map { ($0.id, $0) })
            for (index, itemId) in orderedItemIds.enumerated() {
                guard var item = itemsById[itemId] else { continue }
                let columnChanged = item.columnId != columnId
                item.columnId = columnId; item.sortOrder = index
                if columnChanged || item.isCompleted != targetColumn.isCompletedStage {
                    item.isCompleted = targetColumn.isCompletedStage
                    item.completedAt = targetColumn.isCompletedStage ? (item.completedAt ?? now) : nil
                }
                itemsById[itemId] = item
                try conn.run(
                    "UPDATE workspace_items SET column_id = ?, sort_order = ?, is_completed = ?, completed_at = ?, updated_at = ? WHERE id = ?;",
                    params: [.uuid(item.columnId), .int(Int64(item.sortOrder)), .bool(item.isCompleted), .optionalDate(item.completedAt), .date(now), .uuid(itemId)]
                )
            }
        }
    }
    public func reorderDatabaseItemsPreservingColumns(databaseId: UUID, orderedItemIds: [UUID]) throws {
        let now = Date()
        try database.inTransaction { conn in
            guard try conn.scalarInt("SELECT COUNT(*) FROM workspace_databases WHERE id = ?;", params: [.uuid(databaseId)]) > 0 else {
                throw WorkspaceRepositoryError.databaseNotFound(databaseId)
            }
            guard !orderedItemIds.isEmpty else { return }
            let allDbItems: [(id: UUID, sortOrder: Int, isCompleted: Bool)] = try conn.query(
                "SELECT id, sort_order, is_completed FROM workspace_items WHERE database_id = ? ORDER BY sort_order ASC, created_at ASC;",
                params: [.uuid(databaseId)]
            ) { (try $0.uuid(0), $0.int(1), $0.bool(2)) }
            let itemsById = Dictionary(uniqueKeysWithValues: allDbItems.map { ($0.id, $0) })
            var nextSortIndex = 0
            let explicitIdSet = Set(orderedItemIds)
            for itemId in orderedItemIds {
                guard let item = itemsById[itemId] else { continue }
                if item.sortOrder != nextSortIndex {
                    try conn.run("UPDATE workspace_items SET sort_order = ?, updated_at = ? WHERE id = ?;", params: [.int(Int64(nextSortIndex)), .date(now), .uuid(itemId)])
                }
                nextSortIndex += 1
            }
            if nextSortIndex > 0 {
                for remaining in allDbItems where !remaining.isCompleted && !explicitIdSet.contains(remaining.id) {
                    if remaining.sortOrder != nextSortIndex {
                        try conn.run("UPDATE workspace_items SET sort_order = ?, updated_at = ? WHERE id = ?;", params: [.int(Int64(nextSortIndex)), .date(now), .uuid(remaining.id)])
                    }
                    nextSortIndex += 1
                }
            }
        }
    }
    public func reorderItemsFlat(databaseId: UUID, orderedItemIds: [UUID]) throws {
        try reorderDatabaseItemsPreservingColumns(databaseId: databaseId, orderedItemIds: orderedItemIds)
    }
    @discardableResult public func addSubtask(itemId: UUID, title: String) throws -> WorkspaceItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return try mutateItem(id: itemId) { item in
            let nextOrder = (item.subtasks.map(\.sortOrder).max() ?? -1) + 1
            item.subtasks.append(TaskSubtask(title: trimmed.isEmpty ? "Untitled Subtask" : trimmed, isCompleted: false, sortOrder: nextOrder))
        }
    }
    @discardableResult public func toggleSubtask(itemId: UUID, subtaskId: UUID) throws -> WorkspaceItem {
        try updateSubtaskCompletion(itemId: itemId, subtaskId: subtaskId, completion: nil)
    }
    @discardableResult public func updateSubtaskCompletion(itemId: UUID, subtaskId: UUID, completion: Bool?) throws -> WorkspaceItem {
        try mutateSubtask(itemId: itemId, subtaskId: subtaskId) { subtasks, idx in
            subtasks[idx].isCompleted = completion ?? !subtasks[idx].isCompleted
        }
    }
    @discardableResult public func deleteSubtask(itemId: UUID, subtaskId: UUID) throws -> WorkspaceItem {
        try mutateSubtask(itemId: itemId, subtaskId: subtaskId) { $0.remove(at: $1) }
    }
    @discardableResult public func updateSubtaskTitle(itemId: UUID, subtaskId: UUID, title: String) throws -> WorkspaceItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return try mutateSubtask(itemId: itemId, subtaskId: subtaskId) { $0[$1].title = trimmed.isEmpty ? "Untitled Subtask" : trimmed }
    }

    // MARK: - Trello <-> Reminders Bi-Directional Linkage
    @discardableResult public func setItemCompleted(itemId: UUID, isCompleted: Bool) throws -> WorkspaceItem {
        let now = Date()
        return try database.inTransaction { conn in
            guard let item = try Self.fetchItem(id: itemId, on: conn) else { throw WorkspaceRepositoryError.itemNotFound(itemId) }
            return try Self.applyCompletionState(to: item, isCompleted: isCompleted, now: now, on: conn)
        }
    }
    @discardableResult public func moveItemToColumn(itemId: UUID, columnId: UUID, sortOrder: Int? = nil) throws -> WorkspaceItem {
        let now = Date()
        return try database.inTransaction { conn in
            guard var item = try Self.fetchItem(id: itemId, on: conn) else { throw WorkspaceRepositoryError.itemNotFound(itemId) }
            guard let db = try Self.fetchDatabase(id: item.databaseId, on: conn) else { throw WorkspaceRepositoryError.databaseNotFound(item.databaseId) }
            guard let targetColumn = db.columns.first(where: { $0.id == columnId }) else { throw WorkspaceRepositoryError.columnNotFound(columnId) }
            let targetSortOrder: Int = if let sortOrder { sortOrder }
            else if item.columnId != targetColumn.id { try Self.nextSortOrder(databaseId: item.databaseId, columnId: targetColumn.id, on: conn) }
            else { item.sortOrder }
            item.columnId = targetColumn.id; item.sortOrder = targetSortOrder
            item.isCompleted = targetColumn.isCompletedStage
            item.completedAt = targetColumn.isCompletedStage ? (item.completedAt ?? now) : nil
            item.updatedAt = now
            try Self.upsertItem(item, on: conn)
            return item
        }
    }

    // MARK: - Note Checklist Linkage
    public func findItems(linkedChecklistItemId: UUID, linkedNoteId: UUID? = nil) throws -> [WorkspaceItem] {
        try database.read { conn in
            let clause = linkedNoteId != nil ? "linked_checklist_item_id = ? AND linked_note_id = ?" : "linked_checklist_item_id = ?"
            let params: [SQLiteValue] = linkedNoteId.map { [.uuid(linkedChecklistItemId), .uuid($0)] } ?? [.uuid(linkedChecklistItemId)]
            return try conn.query("SELECT \(Self.itemSelectColumns) FROM workspace_items WHERE \(clause) ORDER BY created_at ASC;", params: params, map: Self.mapItem)
        }
    }
    @discardableResult public func createOrLinkItemFromChecklist(
        databaseId: UUID, checklistItemId: UUID, noteId: UUID, title: String, isCompleted: Bool,
        preferredColumnId: UUID? = nil, defaultDueDate: Date? = nil, defaultPriority: TaskPriority = .none, defaultFlagged: Bool = false
    ) throws -> WorkspaceItem {
        let now = Date()
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? "Untitled Task" : trimmed
        return try database.inTransaction { conn in
            if var existing = try conn.queryOne(
                "SELECT \(Self.itemSelectColumns) FROM workspace_items WHERE linked_note_id = ? AND linked_checklist_item_id = ? ORDER BY created_at ASC LIMIT 1;",
                params: [.uuid(noteId), .uuid(checklistItemId)], map: Self.mapItem
            ) {
                existing.title = resolvedTitle
                return try Self.applyCompletionState(to: existing, isCompleted: isCompleted, now: now, on: conn)
            }
            guard let db = try Self.fetchDatabase(id: databaseId, on: conn) else { throw WorkspaceRepositoryError.databaseNotFound(databaseId) }
            let preferredColumn = preferredColumnId.flatMap { cid in db.columns.first { $0.id == cid && !$0.isCompletedStage } ?? db.columns.first { $0.id == cid } }
            let targetColumn: KanbanColumn? = if isCompleted {
                db.completedColumn ?? preferredColumn ?? db.defaultNewItemColumn
            } else {
                preferredColumn.flatMap { !$0.isCompletedStage ? $0 : nil }
                    ?? db.defaultNewItemColumn.flatMap { !$0.isCompletedStage ? $0 : nil }
                    ?? db.firstOpenColumn ?? preferredColumn ?? db.defaultNewItemColumn
            }
            guard let column = targetColumn else { throw WorkspaceRepositoryError.columnNotFound(databaseId) }
            let created = WorkspaceItem(
                databaseId: databaseId, title: resolvedTitle, columnId: column.id,
                sortOrder: try Self.nextSortOrder(databaseId: databaseId, columnId: column.id, on: conn),
                isCompleted: isCompleted, completedAt: isCompleted ? now : nil, dueDate: defaultDueDate, hasTime: false,
                priority: defaultPriority, isFlagged: defaultFlagged, linkedNoteId: noteId, linkedChecklistItemId: checklistItemId,
                createdAt: now, updatedAt: now
            )
            try Self.upsertItem(created, on: conn)
            return created
        }
    }
    @discardableResult public func syncChecklistStateFromNote(noteId: UUID, checklistItemId: UUID, isCompleted: Bool) throws -> [WorkspaceItem] {
        let now = Date()
        return try database.inTransaction { conn in
            let matching = try conn.query(
                "SELECT \(Self.itemSelectColumns) FROM workspace_items WHERE linked_note_id = ? AND linked_checklist_item_id = ? ORDER BY created_at ASC;",
                params: [.uuid(noteId), .uuid(checklistItemId)], map: Self.mapItem
            )
            return try matching.map { try Self.applyCompletionState(to: $0, isCompleted: isCompleted, now: now, on: conn) }
        }
    }

    // MARK: - Private Helpers
    private func mutateDatabase(id: UUID, _ mutate: (inout WorkspaceDatabase) throws -> Void) throws -> WorkspaceDatabase {
        try database.inTransaction { conn in
            guard var db = try Self.fetchDatabase(id: id, on: conn) else { throw WorkspaceRepositoryError.databaseNotFound(id) }
            try mutate(&db)
            db.updatedAt = Date()
            try Self.upsertDatabase(db, on: conn)
            return db
        }
    }
    private func mutateItem(id: UUID, _ mutate: (inout WorkspaceItem) throws -> Void) throws -> WorkspaceItem {
        try database.inTransaction { conn in
            guard var item = try Self.fetchItem(id: id, on: conn) else { throw WorkspaceRepositoryError.itemNotFound(id) }
            try mutate(&item)
            item.updatedAt = Date()
            try Self.upsertItem(item, on: conn)
            return item
        }
    }
    private func mutateSubtask(itemId: UUID, subtaskId: UUID, _ mutate: (inout [TaskSubtask], Int) -> Void) throws -> WorkspaceItem {
        try mutateItem(id: itemId) { item in
            guard let idx = item.subtasks.firstIndex(where: { $0.id == subtaskId }) else { throw WorkspaceRepositoryError.subtaskNotFound(subtaskId) }
            mutate(&item.subtasks, idx)
        }
    }
    private static func applyCompletionState(to existingItem: WorkspaceItem, isCompleted: Bool, now: Date, on conn: DatabaseConnection) throws -> WorkspaceItem {
        var item = existingItem
        guard let db = try fetchDatabase(id: item.databaseId, on: conn) else { throw WorkspaceRepositoryError.databaseNotFound(item.databaseId) }
        item.isCompleted = isCompleted
        item.completedAt = isCompleted ? (item.completedAt ?? now) : nil
        if isCompleted {
            if let completedCol = db.completedColumn, item.columnId != completedCol.id {
                item.columnId = completedCol.id
                item.sortOrder = try nextSortOrder(databaseId: item.databaseId, columnId: completedCol.id, on: conn)
            }
        } else {
            let currentColIsCompleted = db.columns.first { $0.id == item.columnId }?.isCompletedStage ?? false
            let reopenTarget = db.explicitDefaultNewItemColumn.flatMap { !$0.isCompletedStage ? $0 : nil } ?? db.firstOpenColumn
            if currentColIsCompleted, let openCol = reopenTarget, openCol.id != item.columnId {
                item.columnId = openCol.id
                item.sortOrder = try nextSortOrder(databaseId: item.databaseId, columnId: openCol.id, on: conn)
            }
        }
        item.updatedAt = now
        try upsertItem(item, on: conn)
        return item
    }
    private static func nextSortOrder(databaseId: UUID, columnId: UUID, on conn: DatabaseConnection) throws -> Int {
        try conn.scalarInt(
            "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM workspace_items WHERE database_id = ? AND column_id = ?;",
            params: [.uuid(databaseId), .uuid(columnId)]
        )
    }
    private static func fetchDatabase(id: UUID, on conn: DatabaseConnection) throws -> WorkspaceDatabase? {
        try conn.queryOne("SELECT \(dbSelectColumns) FROM workspace_databases WHERE id = ?;", params: [.uuid(id)], map: mapDatabase)
    }
    private static func fetchItem(id: UUID, on conn: DatabaseConnection) throws -> WorkspaceItem? {
        try conn.queryOne("SELECT \(itemSelectColumns) FROM workspace_items WHERE id = ?;", params: [.uuid(id)], map: mapItem)
    }
    internal static func upsertDatabase(_ db: WorkspaceDatabase, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        try conn.run(
            """
            INSERT INTO workspace_databases (id, title, icon, color_hex, folder_id, columns_json, properties_json, views_json, default_view, is_system_reminders, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title, icon = excluded.icon, color_hex = excluded.color_hex, folder_id = excluded.folder_id,
                columns_json = excluded.columns_json, properties_json = excluded.properties_json, views_json = excluded.views_json,
                default_view = excluded.default_view, is_system_reminders = 0, updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(db.id), .text(db.title), .text(db.icon), .text(db.colorHex), .optionalUUID(db.folderId),
                .text(try encodeJSONString(db.columns, encoder: encoder)),
                .text(try encodeJSONString(db.properties, encoder: encoder)),
                .text(try encodeJSONString(db.views, encoder: encoder)),
                .text(db.defaultViewType.rawValue), .date(db.createdAt), .date(db.updatedAt)
            ]
        )
    }
    internal static func upsertItem(_ item: WorkspaceItem, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        try conn.run(
            """
            INSERT INTO workspace_items (\(itemSelectColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                database_id = excluded.database_id, title = excluded.title, notes = excluded.notes, column_id = excluded.column_id,
                sort_order = excluded.sort_order, is_completed = excluded.is_completed, completed_at = excluded.completed_at,
                due_date = excluded.due_date, has_time = excluded.has_time, priority = excluded.priority, is_flagged = excluded.is_flagged,
                tags_json = excluded.tags_json, cover_color_hex = excluded.cover_color_hex, subtasks_json = excluded.subtasks_json,
                property_values_json = excluded.property_values_json, linked_note_id = excluded.linked_note_id,
                linked_checklist_item_id = excluded.linked_checklist_item_id, updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(item.id), .uuid(item.databaseId), .text(item.title), .text(item.notes), .uuid(item.columnId),
                .int(Int64(item.sortOrder)), .bool(item.isCompleted), .optionalDate(item.completedAt), .optionalDate(item.dueDate),
                .bool(item.hasTime), .int(Int64(item.priority.rawValue)), .bool(item.isFlagged),
                .text(try encodeJSONString(item.tags, encoder: encoder)), .optionalText(item.coverColorHex),
                .text(try encodeJSONString(item.subtasks, encoder: encoder)),
                .text(try encodePropertyValues(item.propertyValues, encoder: encoder)),
                .optionalUUID(item.linkedNoteId), .optionalUUID(item.linkedChecklistItemId), .date(item.createdAt), .date(item.updatedAt)
            ]
        )
    }
    private static func mapDatabase(_ row: SQLiteRow) throws -> WorkspaceDatabase { try mapDatabase(row, decoder: makeDecoder()) }
    private static func mapDatabase(_ row: SQLiteRow, decoder: JSONDecoder) throws -> WorkspaceDatabase {
        WorkspaceDatabase(
            id: try row.uuid(0), title: row.string(1), icon: row.string(2), colorHex: row.string(3), folderId: row.optionalUUID(4),
            columns: try decodeJSONString(row.string(5), decoder: decoder),
            properties: try decodeJSONString(row.string(6), decoder: decoder),
            views: try decodeJSONString(row.string(7), decoder: decoder),
            defaultViewType: DatabaseViewType.fromStorageString(row.string(8)),
            createdAt: row.date(9), updatedAt: row.date(10)
        )
    }
    private static func mapItem(_ row: SQLiteRow) throws -> WorkspaceItem { try mapItem(row, decoder: makeDecoder()) }
    private static func mapItem(_ row: SQLiteRow, decoder: JSONDecoder) throws -> WorkspaceItem {
        WorkspaceItem(
            id: try row.uuid(0), databaseId: try row.uuid(1), title: row.string(2), notes: row.string(3),
            columnId: try row.uuid(4), sortOrder: row.int(5), isCompleted: row.bool(6), completedAt: row.optionalDate(7),
            dueDate: row.optionalDate(8), hasTime: row.bool(9), priority: TaskPriority(rawValue: row.int(10)) ?? .none,
            isFlagged: row.bool(11), tags: try decodeJSONString(row.string(12), decoder: decoder),
            coverColorHex: row.optionalString(13), subtasks: try decodeJSONString(row.string(14), decoder: decoder),
            propertyValues: try decodePropertyValues(row.string(15), decoder: decoder),
            linkedNoteId: row.optionalUUID(16), linkedChecklistItemId: row.optionalUUID(17),
            createdAt: row.date(18), updatedAt: row.date(19)
        )
    }
    private static func encodeJSONString<T: Encodable>(_ value: T, encoder: JSONEncoder) throws -> String {
        guard let text = String(data: try encoder.encode(value), encoding: .utf8) else {
            throw WorkspaceRepositoryError.invalidData("Failed to encode UTF-8 JSON string.")
        }
        return text
    }
    private static func decodeJSONString<T: Decodable>(_ json: String, decoder: JSONDecoder) throws -> T {
        guard let data = json.data(using: .utf8) else { throw WorkspaceRepositoryError.invalidData("Invalid UTF-8 JSON string.") }
        return try decoder.decode(T.self, from: data)
    }
    private static func encodePropertyValues(_ values: [UUID: PropertyValue], encoder: JSONEncoder) throws -> String {
        try encodeJSONString(Dictionary(uniqueKeysWithValues: values.map { ($0.key.uuidString, $0.value) }), encoder: encoder)
    }
    private static func decodePropertyValues(_ json: String, decoder: JSONDecoder) throws -> [UUID: PropertyValue] {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "{}" || trimmed == "[]" { return [:] }
        guard let data = trimmed.data(using: .utf8) else { throw WorkspaceRepositoryError.invalidData("Invalid UTF-8 property_values_json.") }
        if let stringKeyed = try? decoder.decode([String: PropertyValue].self, from: data) {
            return stringKeyed.reduce(into: [:]) { acc, pair in if let uuid = UUID(uuidString: pair.key) { acc[uuid] = pair.value } }
        }
        return try decoder.decode([UUID: PropertyValue].self, from: data)
    }
}

/// Idempotent first-launch seeder creating a starter Product Roadmap Kanban database.
public enum WorkspaceSeeder {
    @discardableResult public static func seedDefaultsIfNeeded(using repository: WorkspaceRepository, referenceDate: Date = Date()) throws -> Bool {
        guard try !repository.hasAnyDatabases() else { return false }
        let cal = Calendar.current, startOfToday = cal.startOfDay(for: referenceDate)
        let tomorrowMorning = cal.date(byAdding: .hour, value: 34, to: startOfToday) ?? referenceDate.addingTimeInterval(86_400)
        let nextWeek = cal.date(byAdding: .day, value: 5, to: startOfToday) ?? referenceDate.addingTimeInterval(5 * 86_400)
        let yesterday = cal.date(byAdding: .day, value: -1, to: startOfToday) ?? referenceDate.addingTimeInterval(-86_400)
        let backlogCol = KanbanColumn(name: "Backlog", colorHex: "#8E8E93", sortOrder: 0, wipLimit: nil, isCompletedStage: false)
        let inProgressCol = KanbanColumn(name: "In Progress", colorHex: "#FF9500", sortOrder: 1, wipLimit: 3, isCompletedStage: false)
        let reviewCol = KanbanColumn(name: "Review", colorHex: "#AF52DE", sortOrder: 2, wipLimit: 2, isCompletedStage: false)
        let shippedCol = KanbanColumn(name: "Done", colorHex: "#34C759", sortOrder: 3, wipLimit: nil, isCompletedStage: true)
        let areaCore = PropertyOption(label: "Core", colorHex: "#5856D6"), areaEditor = PropertyOption(label: "Editor", colorHex: "#007AFF")
        let areaWorkspace = PropertyOption(label: "Workspace", colorHex: "#FF9500"), areaDesign = PropertyOption(label: "Design", colorHex: "#FF2D55")
        let labelUX = PropertyOption(label: "UX", colorHex: "#AF52DE"), labelPerf = PropertyOption(label: "Performance", colorHex: "#34C759"), labelData = PropertyOption(label: "Data", colorHex: "#00C7BE")
        let areaProp = DatabasePropertySchema(name: "Area", type: .select, options: [areaCore, areaEditor, areaWorkspace, areaDesign], isVisibleInTable: true, isVisibleInCard: true)
        let labelsProp = DatabasePropertySchema(name: "Labels", type: .multiSelect, options: [labelUX, labelPerf, labelData], isVisibleInTable: true, isVisibleInCard: true)
        let pointsProp = DatabasePropertySchema(name: "Points", type: .number, isVisibleInTable: true, isVisibleInCard: true)
        let specProp = DatabasePropertySchema(name: "Spec Link", type: .url, isVisibleInTable: true, isVisibleInCard: false)
        let roadmapDB = WorkspaceDatabase(
            title: "Product Roadmap Board", icon: "rectangle.split.3x1", colorHex: "#AF52DE",
            columns: [backlogCol, inProgressCol, reviewCol, shippedCol], properties: [areaProp, labelsProp, pointsProp, specProp],
            views: [
                DatabaseViewConfig(name: "Board", type: .board), DatabaseViewConfig(name: "Table", type: .table),
                DatabaseViewConfig(name: "List", type: .list), DatabaseViewConfig(name: "Calendar", type: .calendar),
                DatabaseViewConfig(name: "Gallery", type: .gallery)
            ],
            defaultViewType: .board, createdAt: referenceDate, updatedAt: referenceDate
        )
        try repository.saveDatabase(roadmapDB)
        let roadmapItems: [WorkspaceItem] = [
            WorkspaceItem(
                databaseId: roadmapDB.id, title: "Unified Multi-View Database Studio",
                notes: "Board, Table, List, Calendar, and Gallery over one SQLite data model.",
                columnId: inProgressCol.id, sortOrder: 0, isCompleted: false, dueDate: nextWeek, hasTime: false,
                priority: .high, isFlagged: true, tags: ["roadmap", "workspace"], coverColorHex: "#AF52DE",
                subtasks: [
                    TaskSubtask(title: "SQLite v2 migration & WorkspaceRepository", isCompleted: true, sortOrder: 0),
                    TaskSubtask(title: "Kanban drag-and-drop & WIP limit badges", isCompleted: false, sortOrder: 1),
                    TaskSubtask(title: "Inline Note database embeds", isCompleted: false, sortOrder: 2)
                ],
                propertyValues: [areaProp.id: .select(areaWorkspace.id), labelsProp.id: .multiSelect([labelUX.id, labelData.id]), pointsProp.id: .number(8)],
                createdAt: referenceDate, updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: roadmapDB.id, title: "Rich Text Color Picker & Context Menu",
                notes: "Preset swatch palette, NSColorPanel integration, and undoable text color runs.",
                columnId: reviewCol.id, sortOrder: 0, isCompleted: false, dueDate: tomorrowMorning, hasTime: false,
                priority: .medium, isFlagged: false, tags: ["editor"], coverColorHex: "#007AFF",
                propertyValues: [areaProp.id: .select(areaEditor.id), labelsProp.id: .multiSelect([labelUX.id]), pointsProp.id: .number(5)],
                createdAt: referenceDate, updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: roadmapDB.id, title: "Calendar Week Timeline & Drag Reschedule",
                notes: "Allow dragging scheduled tasks across calendar day cells.",
                columnId: backlogCol.id, sortOrder: 0, isCompleted: false, dueDate: nextWeek, hasTime: false,
                priority: .low, isFlagged: false, tags: ["calendar"], coverColorHex: "#FF9500",
                propertyValues: [areaProp.id: .select(areaDesign.id), labelsProp.id: .multiSelect([labelUX.id]), pointsProp.id: .number(3)],
                createdAt: referenceDate, updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: roadmapDB.id, title: "Incremental FTS5 Live Search Indexing",
                notes: "Sub-millisecond sidebar filtering across notes, tags, and OCR text.",
                columnId: shippedCol.id, sortOrder: 0, isCompleted: true, completedAt: yesterday, dueDate: yesterday, hasTime: false,
                priority: .high, isFlagged: false, tags: ["search", "core"], coverColorHex: "#34C759",
                propertyValues: [areaProp.id: .select(areaCore.id), labelsProp.id: .multiSelect([labelPerf.id, labelData.id]), pointsProp.id: .number(5), specProp.id: .url("https://www.sqlite.org/fts5.html")],
                createdAt: yesterday, updatedAt: yesterday
            )
        ]
        for item in roadmapItems { try repository.saveItem(item) }
        return true
    }
}
