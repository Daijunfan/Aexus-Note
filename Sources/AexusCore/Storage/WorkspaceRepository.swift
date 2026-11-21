import Foundation

/// Errors thrown by `WorkspaceRepository`.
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

/// Thread-safe SQLite repository powering unified Reminders, Trello Kanban Boards,
/// Notion-style multi-view Databases, Smart Lists, and bi-directional Note Checklist linkage.
public final class WorkspaceRepository: @unchecked Sendable {
    public let database: DatabaseManager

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

    // MARK: - Database CRUD

    /// Fetches all workspace databases, ordering the system Reminders database first, then by creation date.
    public func fetchDatabases() throws -> [WorkspaceDatabase] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT id, title, icon, color_hex, columns_json, properties_json, views_json,
                       default_view, is_system_reminders, created_at, updated_at
                FROM workspace_databases
                ORDER BY is_system_reminders DESC, created_at ASC;
                """,
                map: Self.mapDatabase
            )
        }
    }

    public func fetchDatabase(id: UUID) throws -> WorkspaceDatabase? {
        try database.perform { conn in
            try Self.fetchDatabase(id: id, on: conn)
        }
    }

    public func fetchSystemRemindersDatabase() throws -> WorkspaceDatabase? {
        try database.perform { conn in
            try conn.queryOne(
                """
                SELECT id, title, icon, color_hex, columns_json, properties_json, views_json,
                       default_view, is_system_reminders, created_at, updated_at
                FROM workspace_databases
                WHERE is_system_reminders = 1
                ORDER BY created_at ASC
                LIMIT 1;
                """,
                map: Self.mapDatabase
            )
        }
    }

    @discardableResult
    public func saveDatabase(_ workspaceDatabase: WorkspaceDatabase) throws -> WorkspaceDatabase {
        var updated = workspaceDatabase
        updated.updatedAt = Date()
        try database.inTransaction { conn in
            try Self.upsertDatabase(updated, on: conn)
        }
        return updated
    }

    public func deleteDatabase(id: UUID) throws {
        try database.inTransaction { conn in
            try conn.run(
                "DELETE FROM workspace_databases WHERE id = ?;",
                params: [.uuid(id)]
            )
        }
    }

    @discardableResult
    public func updateColumns(databaseId: UUID, columns: [KanbanColumn]) throws -> WorkspaceDatabase {
        try updateColumnsSyncingItems(databaseId: databaseId, columns: columns).database
    }

    /// Updates a database's Kanban columns and atomically synchronizes `isCompleted` / `completedAt`
    /// for items whose column completion stage changed (or disagrees with a completed stage).
    /// Returns both the updated database and every item whose completion state changed.
    @discardableResult
    public func updateColumnsSyncingItems(
        databaseId: UUID,
        columns: [KanbanColumn]
    ) throws -> (database: WorkspaceDatabase, updatedItems: [WorkspaceItem]) {
        let now = Date()
        return try database.inTransaction { conn in
            guard var db = try Self.fetchDatabase(id: databaseId, on: conn) else {
                throw WorkspaceRepositoryError.databaseNotFound(databaseId)
            }
            let oldColumnsById = Dictionary(db.columns.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            let newColumnsById = Dictionary(columns.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

            db.columns = columns
            db.updatedAt = now
            try Self.upsertDatabase(db, on: conn)

            let existingItems = try conn.query(
                """
                SELECT \(Self.itemSelectColumns)
                FROM workspace_items
                WHERE database_id = ?
                ORDER BY sort_order ASC, created_at ASC;
                """,
                params: [.uuid(databaseId)],
                map: Self.mapItem
            )

            var updatedItems: [WorkspaceItem] = []
            for var item in existingItems {
                guard let newCol = newColumnsById[item.columnId] else { continue }
                let oldCol = oldColumnsById[item.columnId]
                let stageChanged = oldCol == nil || oldCol?.isCompletedStage != newCol.isCompletedStage
                guard (stageChanged || newCol.isCompletedStage), item.isCompleted != newCol.isCompletedStage else {
                    continue
                }
                item.isCompleted = newCol.isCompletedStage
                item.completedAt = newCol.isCompletedStage ? (item.completedAt ?? now) : nil
                item.updatedAt = now
                try Self.upsertItem(item, on: conn)
                updatedItems.append(item)
            }

            return (database: db, updatedItems: updatedItems)
        }
    }

    @discardableResult
    public func updateProperties(databaseId: UUID, properties: [DatabasePropertySchema]) throws -> WorkspaceDatabase {
        try database.inTransaction { conn in
            guard var db = try Self.fetchDatabase(id: databaseId, on: conn) else {
                throw WorkspaceRepositoryError.databaseNotFound(databaseId)
            }
            db.properties = properties
            db.updatedAt = Date()
            try Self.upsertDatabase(db, on: conn)
            return db
        }
    }

    @discardableResult
    public func updateViews(databaseId: UUID, views: [DatabaseViewConfig]) throws -> WorkspaceDatabase {
        try database.inTransaction { conn in
            guard var db = try Self.fetchDatabase(id: databaseId, on: conn) else {
                throw WorkspaceRepositoryError.databaseNotFound(databaseId)
            }
            db.views = views
            db.updatedAt = Date()
            try Self.upsertDatabase(db, on: conn)
            return db
        }
    }

    // MARK: - Item CRUD

    public func fetchItems(databaseId: UUID) throws -> [WorkspaceItem] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT \(Self.itemSelectColumns)
                FROM workspace_items
                WHERE database_id = ?
                ORDER BY sort_order ASC, created_at ASC;
                """,
                params: [.uuid(databaseId)],
                map: Self.mapItem
            )
        }
    }

    public func fetchAllItems() throws -> [WorkspaceItem] {
        try database.perform { conn in
            try conn.query(
                """
                SELECT \(Self.itemSelectColumns)
                FROM workspace_items
                ORDER BY sort_order ASC, created_at ASC;
                """,
                map: Self.mapItem
            )
        }
    }

    public func fetchItem(id: UUID) throws -> WorkspaceItem? {
        try database.perform { conn in
            try Self.fetchItem(id: id, on: conn)
        }
    }

    @discardableResult
    public func saveItem(_ item: WorkspaceItem) throws -> WorkspaceItem {
        var updated = item
        updated.updatedAt = Date()
        try database.inTransaction { conn in
            let dbExists = try conn.scalarInt(
                "SELECT COUNT(*) FROM workspace_databases WHERE id = ?;",
                params: [.uuid(updated.databaseId)]
            ) > 0
            guard dbExists else {
                throw WorkspaceRepositoryError.databaseNotFound(updated.databaseId)
            }
            try Self.upsertItem(updated, on: conn)
        }
        return updated
    }

    public func deleteItem(id: UUID) throws {
        try database.inTransaction { conn in
            try conn.run(
                "DELETE FROM workspace_items WHERE id = ?;",
                params: [.uuid(id)]
            )
        }
    }

    /// Reorders items within a target column and synchronizes completion stage if any item changed columns.
    public func reorderItems(databaseId: UUID, columnId: UUID, orderedItemIds: [UUID]) throws {
        let now = Date()
        try database.inTransaction { conn in
            guard let db = try Self.fetchDatabase(id: databaseId, on: conn) else {
                throw WorkspaceRepositoryError.databaseNotFound(databaseId)
            }
            guard let targetColumn = db.columns.first(where: { $0.id == columnId }) else {
                throw WorkspaceRepositoryError.columnNotFound(columnId)
            }

            for (index, itemId) in orderedItemIds.enumerated() {
                guard var item = try Self.fetchItem(id: itemId, on: conn),
                      item.databaseId == databaseId else {
                    continue
                }
                let columnChanged = item.columnId != columnId
                item.columnId = columnId
                item.sortOrder = index
                if columnChanged || item.isCompleted != targetColumn.isCompletedStage {
                    item.isCompleted = targetColumn.isCompletedStage
                    item.completedAt = targetColumn.isCompletedStage ? (item.completedAt ?? now) : nil
                }
                item.updatedAt = now
                try Self.upsertItem(item, on: conn)
            }
        }
    }

    @discardableResult
    public func addSubtask(itemId: UUID, title: String) throws -> WorkspaceItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        return try database.inTransaction { conn in
            guard var item = try Self.fetchItem(id: itemId, on: conn) else {
                throw WorkspaceRepositoryError.itemNotFound(itemId)
            }
            let nextOrder = (item.subtasks.map(\.sortOrder).max() ?? -1) + 1
            let subtask = TaskSubtask(
                title: trimmed.isEmpty ? "Untitled Subtask" : trimmed,
                isCompleted: false,
                sortOrder: nextOrder
            )
            item.subtasks.append(subtask)
            item.updatedAt = now
            try Self.upsertItem(item, on: conn)
            return item
        }
    }

    @discardableResult
    public func toggleSubtask(itemId: UUID, subtaskId: UUID) throws -> WorkspaceItem {
        let now = Date()
        return try database.inTransaction { conn in
            guard var item = try Self.fetchItem(id: itemId, on: conn) else {
                throw WorkspaceRepositoryError.itemNotFound(itemId)
            }
            guard let idx = item.subtasks.firstIndex(where: { $0.id == subtaskId }) else {
                throw WorkspaceRepositoryError.subtaskNotFound(subtaskId)
            }
            item.subtasks[idx].isCompleted.toggle()
            item.updatedAt = now
            try Self.upsertItem(item, on: conn)
            return item
        }
    }

    @discardableResult
    public func deleteSubtask(itemId: UUID, subtaskId: UUID) throws -> WorkspaceItem {
        let now = Date()
        return try database.inTransaction { conn in
            guard var item = try Self.fetchItem(id: itemId, on: conn) else {
                throw WorkspaceRepositoryError.itemNotFound(itemId)
            }
            guard let idx = item.subtasks.firstIndex(where: { $0.id == subtaskId }) else {
                throw WorkspaceRepositoryError.subtaskNotFound(subtaskId)
            }
            item.subtasks.remove(at: idx)
            item.updatedAt = now
            try Self.upsertItem(item, on: conn)
            return item
        }
    }

    // MARK: - Trello <-> Reminders Bi-Directional Linkage

    /// Toggles completion state and synchronizes the item's Kanban column atomically:
    /// - Completing (`true`) sets `completedAt` and moves the item to the database's `isCompletedStage == true` column (if present).
    /// - Uncompleting (`false`) clears `completedAt` and, if the item is currently in a completed-stage column, moves it to the first non-completed column.
    @discardableResult
    public func setItemCompleted(itemId: UUID, isCompleted: Bool) throws -> WorkspaceItem {
        let now = Date()
        return try database.inTransaction { conn in
            guard let item = try Self.fetchItem(id: itemId, on: conn) else {
                throw WorkspaceRepositoryError.itemNotFound(itemId)
            }
            return try Self.applyCompletionState(
                to: item,
                isCompleted: isCompleted,
                now: now,
                on: conn
            )
        }
    }

    /// Moves an item to a target Kanban column and synchronizes `isCompleted` & `completedAt`
    /// according to `targetColumn.isCompletedStage`.
    @discardableResult
    public func moveItemToColumn(itemId: UUID, columnId: UUID, sortOrder: Int? = nil) throws -> WorkspaceItem {
        let now = Date()
        return try database.inTransaction { conn in
            guard var item = try Self.fetchItem(id: itemId, on: conn) else {
                throw WorkspaceRepositoryError.itemNotFound(itemId)
            }
            guard let db = try Self.fetchDatabase(id: item.databaseId, on: conn) else {
                throw WorkspaceRepositoryError.databaseNotFound(item.databaseId)
            }
            guard let targetColumn = db.columns.first(where: { $0.id == columnId }) else {
                throw WorkspaceRepositoryError.columnNotFound(columnId)
            }

            let targetSortOrder: Int
            if let sortOrder {
                targetSortOrder = sortOrder
            } else if item.columnId != targetColumn.id {
                targetSortOrder = try Self.nextSortOrder(
                    databaseId: item.databaseId,
                    columnId: targetColumn.id,
                    on: conn
                )
            } else {
                targetSortOrder = item.sortOrder
            }

            item.columnId = targetColumn.id
            item.sortOrder = targetSortOrder
            item.isCompleted = targetColumn.isCompletedStage
            item.completedAt = targetColumn.isCompletedStage ? (item.completedAt ?? now) : nil
            item.updatedAt = now
            try Self.upsertItem(item, on: conn)
            return item
        }
    }

    // MARK: - Smart Lists Filtering

    /// Fetches items matching an Apple Reminders-style Smart List across all databases.
    ///
    /// Filtering rules (evaluated relative to `referenceDate` in `calendar`):
    /// - `.today`: uncompleted items with a `dueDate` before the start of tomorrow (includes items due today AND overdue items, matching Apple Reminders).
    /// - `.scheduled`: uncompleted items with a non-nil `dueDate`.
    /// - `.flagged`: uncompleted items with `isFlagged == true`.
    /// - `.all`: all uncompleted items across databases.
    /// - `.completed`: all completed items (`isCompleted == true`) across databases.
    public func fetchSmartListItems(
        _ smartList: ReminderSmartList,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [WorkspaceItem] {
        let allItems = try fetchAllItems()
        let filtered = allItems.filter {
            Self.matchesSmartList($0, smartList: smartList, referenceDate: referenceDate, calendar: calendar)
        }
        return Self.sortSmartListItems(filtered, for: smartList)
    }

    /// Computes item counts for every `ReminderSmartList` in a single read pass using the exact same rules as `fetchSmartListItems`.
    public func smartListCounts(
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [ReminderSmartList: Int] {
        let allItems = try fetchAllItems()
        var counts: [ReminderSmartList: Int] = [:]
        for smartList in ReminderSmartList.allCases {
            counts[smartList] = allItems.reduce(into: 0) { partialResult, item in
                if Self.matchesSmartList(item, smartList: smartList, referenceDate: referenceDate, calendar: calendar) {
                    partialResult += 1
                }
            }
        }
        return counts
    }

    // MARK: - Note Checklist Linkage

    /// Finds workspace items linked to a specific note checklist item (optionally scoped to a specific note).
    public func findItems(linkedChecklistItemId: UUID, linkedNoteId: UUID? = nil) throws -> [WorkspaceItem] {
        try database.perform { conn in
            if let linkedNoteId {
                return try conn.query(
                    """
                    SELECT \(Self.itemSelectColumns)
                    FROM workspace_items
                    WHERE linked_checklist_item_id = ? AND linked_note_id = ?
                    ORDER BY created_at ASC;
                    """,
                    params: [.uuid(linkedChecklistItemId), .uuid(linkedNoteId)],
                    map: Self.mapItem
                )
            } else {
                return try conn.query(
                    """
                    SELECT \(Self.itemSelectColumns)
                    FROM workspace_items
                    WHERE linked_checklist_item_id = ?
                    ORDER BY created_at ASC;
                    """,
                    params: [.uuid(linkedChecklistItemId)],
                    map: Self.mapItem
                )
            }
        }
    }

    /// Idempotently creates or updates the workspace item linked to `(noteId, checklistItemId)`.
    /// If a linked item already exists, it is updated in place without creating a duplicate.
    @discardableResult
    public func createOrLinkItemFromChecklist(
        databaseId: UUID,
        checklistItemId: UUID,
        noteId: UUID,
        title: String,
        isCompleted: Bool
    ) throws -> WorkspaceItem {
        let now = Date()
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? "Untitled Task" : trimmedTitle

        return try database.inTransaction { conn in
            if var existing = try conn.queryOne(
                """
                SELECT \(Self.itemSelectColumns)
                FROM workspace_items
                WHERE linked_note_id = ? AND linked_checklist_item_id = ?
                ORDER BY created_at ASC
                LIMIT 1;
                """,
                params: [.uuid(noteId), .uuid(checklistItemId)],
                map: Self.mapItem
            ) {
                existing.title = resolvedTitle
                return try Self.applyCompletionState(
                    to: existing,
                    isCompleted: isCompleted,
                    now: now,
                    on: conn
                )
            }

            guard let db = try Self.fetchDatabase(id: databaseId, on: conn) else {
                throw WorkspaceRepositoryError.databaseNotFound(databaseId)
            }
            let targetColumn: KanbanColumn?
            if isCompleted {
                targetColumn = db.completedColumn ?? db.firstOpenColumn
            } else {
                targetColumn = db.firstOpenColumn
            }
            guard let column = targetColumn else {
                throw WorkspaceRepositoryError.columnNotFound(databaseId)
            }

            let nextOrder = try Self.nextSortOrder(databaseId: databaseId, columnId: column.id, on: conn)
            let created = WorkspaceItem(
                databaseId: databaseId,
                title: resolvedTitle,
                columnId: column.id,
                sortOrder: nextOrder,
                isCompleted: isCompleted,
                completedAt: isCompleted ? now : nil,
                linkedNoteId: noteId,
                linkedChecklistItemId: checklistItemId,
                createdAt: now,
                updatedAt: now
            )
            try Self.upsertItem(created, on: conn)
            return created
        }
    }

    /// Propagates a checklist checkbox toggle from a Note into all linked workspace items,
    /// applying the `setItemCompleted` rule so Kanban columns move in lockstep.
    @discardableResult
    public func syncChecklistStateFromNote(
        noteId: UUID,
        checklistItemId: UUID,
        isCompleted: Bool
    ) throws -> [WorkspaceItem] {
        let now = Date()
        return try database.inTransaction { conn in
            let matching = try conn.query(
                """
                SELECT \(Self.itemSelectColumns)
                FROM workspace_items
                WHERE linked_note_id = ? AND linked_checklist_item_id = ?
                ORDER BY created_at ASC;
                """,
                params: [.uuid(noteId), .uuid(checklistItemId)],
                map: Self.mapItem
            )
            var updatedItems: [WorkspaceItem] = []
            for item in matching {
                let updated = try Self.applyCompletionState(
                    to: item,
                    isCompleted: isCompleted,
                    now: now,
                    on: conn
                )
                updatedItems.append(updated)
            }
            return updatedItems
        }
    }

    // MARK: - Private Helpers

    private static let itemSelectColumns = """
        id, database_id, title, notes, column_id, sort_order,
        is_completed, completed_at, due_date, has_time, priority, is_flagged,
        tags_json, cover_color_hex, subtasks_json, property_values_json,
        linked_note_id, linked_checklist_item_id, created_at, updated_at
        """

    private static func matchesSmartList(
        _ item: WorkspaceItem,
        smartList: ReminderSmartList,
        referenceDate: Date,
        calendar: Calendar
    ) -> Bool {
        switch smartList {
        case .today:
            guard !item.isCompleted, let dueDate = item.dueDate else { return false }
            let startOfToday = calendar.startOfDay(for: referenceDate)
            let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday)
                ?? startOfToday.addingTimeInterval(86_400)
            return dueDate < startOfTomorrow
        case .scheduled:
            return !item.isCompleted && item.dueDate != nil
        case .flagged:
            return !item.isCompleted && item.isFlagged
        case .all:
            return !item.isCompleted
        case .completed:
            return item.isCompleted
        }
    }

    private static func sortSmartListItems(_ items: [WorkspaceItem], for smartList: ReminderSmartList) -> [WorkspaceItem] {
        switch smartList {
        case .completed:
            return items.sorted { lhs, rhs in
                let lDate = lhs.completedAt ?? lhs.updatedAt
                let rDate = rhs.completedAt ?? rhs.updatedAt
                if lDate != rDate { return lDate > rDate }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        case .today, .scheduled:
            return items.sorted { lhs, rhs in
                switch (lhs.dueDate, rhs.dueDate) {
                case (let l?, let r?) where l != r:
                    return l < r
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                    return lhs.sortOrder < rhs.sortOrder
                }
            }
        case .flagged, .all:
            return items.sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                switch (lhs.dueDate, rhs.dueDate) {
                case (let l?, let r?) where l != r:
                    return l < r
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.sortOrder < rhs.sortOrder
                }
            }
        }
    }

    private static func applyCompletionState(
        to existingItem: WorkspaceItem,
        isCompleted: Bool,
        now: Date,
        on conn: DatabaseConnection
    ) throws -> WorkspaceItem {
        var item = existingItem
        guard let db = try fetchDatabase(id: item.databaseId, on: conn) else {
            throw WorkspaceRepositoryError.databaseNotFound(item.databaseId)
        }

        item.isCompleted = isCompleted
        item.completedAt = isCompleted ? (item.completedAt ?? now) : nil

        if isCompleted {
            if let completedCol = db.completedColumn, item.columnId != completedCol.id {
                item.columnId = completedCol.id
                item.sortOrder = try nextSortOrder(databaseId: item.databaseId, columnId: completedCol.id, on: conn)
            }
        } else {
            let currentColIsCompleted = db.columns.first(where: { $0.id == item.columnId })?.isCompletedStage ?? false
            if currentColIsCompleted, let openCol = db.firstOpenColumn, openCol.id != item.columnId {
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
        try conn.queryOne(
            """
            SELECT id, title, icon, color_hex, columns_json, properties_json, views_json,
                   default_view, is_system_reminders, created_at, updated_at
            FROM workspace_databases
            WHERE id = ?;
            """,
            params: [.uuid(id)],
            map: mapDatabase
        )
    }

    private static func fetchItem(id: UUID, on conn: DatabaseConnection) throws -> WorkspaceItem? {
        try conn.queryOne(
            """
            SELECT \(itemSelectColumns)
            FROM workspace_items
            WHERE id = ?;
            """,
            params: [.uuid(id)],
            map: mapItem
        )
    }

    internal static func upsertDatabase(_ db: WorkspaceDatabase, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        let columnsJSON = try encodeJSONString(db.columns, encoder: encoder)
        let propertiesJSON = try encodeJSONString(db.properties, encoder: encoder)
        let viewsJSON = try encodeJSONString(db.views, encoder: encoder)

        try conn.run(
            """
            INSERT INTO workspace_databases (
                id, title, icon, color_hex, columns_json, properties_json, views_json,
                default_view, is_system_reminders, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title,
                icon = excluded.icon,
                color_hex = excluded.color_hex,
                columns_json = excluded.columns_json,
                properties_json = excluded.properties_json,
                views_json = excluded.views_json,
                default_view = excluded.default_view,
                is_system_reminders = excluded.is_system_reminders,
                updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(db.id),
                .text(db.title),
                .text(db.icon),
                .text(db.colorHex),
                .text(columnsJSON),
                .text(propertiesJSON),
                .text(viewsJSON),
                .text(db.defaultViewType.rawValue),
                .bool(db.isSystemRemindersList),
                .date(db.createdAt),
                .date(db.updatedAt)
            ]
        )
    }

    internal static func upsertItem(_ item: WorkspaceItem, on conn: DatabaseConnection) throws {
        let encoder = makeEncoder()
        let tagsJSON = try encodeJSONString(item.tags, encoder: encoder)
        let subtasksJSON = try encodeJSONString(item.subtasks, encoder: encoder)
        let propertyValuesJSON = try encodePropertyValues(item.propertyValues, encoder: encoder)

        try conn.run(
            """
            INSERT INTO workspace_items (
                id, database_id, title, notes, column_id, sort_order,
                is_completed, completed_at, due_date, has_time, priority, is_flagged,
                tags_json, cover_color_hex, subtasks_json, property_values_json,
                linked_note_id, linked_checklist_item_id, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                database_id = excluded.database_id,
                title = excluded.title,
                notes = excluded.notes,
                column_id = excluded.column_id,
                sort_order = excluded.sort_order,
                is_completed = excluded.is_completed,
                completed_at = excluded.completed_at,
                due_date = excluded.due_date,
                has_time = excluded.has_time,
                priority = excluded.priority,
                is_flagged = excluded.is_flagged,
                tags_json = excluded.tags_json,
                cover_color_hex = excluded.cover_color_hex,
                subtasks_json = excluded.subtasks_json,
                property_values_json = excluded.property_values_json,
                linked_note_id = excluded.linked_note_id,
                linked_checklist_item_id = excluded.linked_checklist_item_id,
                updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(item.id),
                .uuid(item.databaseId),
                .text(item.title),
                .text(item.notes),
                .uuid(item.columnId),
                .int(Int64(item.sortOrder)),
                .bool(item.isCompleted),
                .optionalDate(item.completedAt),
                .optionalDate(item.dueDate),
                .bool(item.hasTime),
                .int(Int64(item.priority.rawValue)),
                .bool(item.isFlagged),
                .text(tagsJSON),
                .optionalText(item.coverColorHex),
                .text(subtasksJSON),
                .text(propertyValuesJSON),
                .optionalUUID(item.linkedNoteId),
                .optionalUUID(item.linkedChecklistItemId),
                .date(item.createdAt),
                .date(item.updatedAt)
            ]
        )
    }

    private static func mapDatabase(_ row: SQLiteRow) throws -> WorkspaceDatabase {
        let decoder = makeDecoder()
        let id = try row.uuid(0)
        let title = row.string(1)
        let icon = row.string(2)
        let colorHex = row.string(3)
        let columns: [KanbanColumn] = try decodeJSONString(row.string(4), decoder: decoder)
        let properties: [DatabasePropertySchema] = try decodeJSONString(row.string(5), decoder: decoder)
        let views: [DatabaseViewConfig] = try decodeJSONString(row.string(6), decoder: decoder)
        let defaultView = DatabaseViewType(rawValue: row.string(7)) ?? .board
        let isSystemReminders = row.bool(8)
        let createdAt = row.date(9)
        let updatedAt = row.date(10)

        return WorkspaceDatabase(
            id: id,
            title: title,
            icon: icon,
            colorHex: colorHex,
            columns: columns,
            properties: properties,
            views: views,
            defaultViewType: defaultView,
            isSystemRemindersList: isSystemReminders,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    private static func mapItem(_ row: SQLiteRow) throws -> WorkspaceItem {
        let decoder = makeDecoder()
        let id = try row.uuid(0)
        let databaseId = try row.uuid(1)
        let title = row.string(2)
        let notes = row.string(3)
        let columnId = try row.uuid(4)
        let sortOrder = row.int(5)
        let isCompleted = row.bool(6)
        let completedAt = row.optionalDate(7)
        let dueDate = row.optionalDate(8)
        let hasTime = row.bool(9)
        let priority = TaskPriority(rawValue: row.int(10)) ?? .none
        let isFlagged = row.bool(11)
        let tags: [String] = try decodeJSONString(row.string(12), decoder: decoder)
        let coverColorHex = row.optionalString(13)
        let subtasks: [TaskSubtask] = try decodeJSONString(row.string(14), decoder: decoder)
        let propertyValues = try decodePropertyValues(row.string(15), decoder: decoder)
        let linkedNoteId = row.optionalUUID(16)
        let linkedChecklistItemId = row.optionalUUID(17)
        let createdAt = row.date(18)
        let updatedAt = row.date(19)

        return WorkspaceItem(
            id: id,
            databaseId: databaseId,
            title: title,
            notes: notes,
            columnId: columnId,
            sortOrder: sortOrder,
            isCompleted: isCompleted,
            completedAt: completedAt,
            dueDate: dueDate,
            hasTime: hasTime,
            priority: priority,
            isFlagged: isFlagged,
            tags: tags,
            coverColorHex: coverColorHex,
            subtasks: subtasks,
            propertyValues: propertyValues,
            linkedNoteId: linkedNoteId,
            linkedChecklistItemId: linkedChecklistItemId,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    private static func encodeJSONString<T: Encodable>(_ value: T, encoder: JSONEncoder) throws -> String {
        let data = try encoder.encode(value)
        guard let text = String(data: data, encoding: .utf8) else {
            throw WorkspaceRepositoryError.invalidData("Failed to encode UTF-8 JSON string.")
        }
        return text
    }

    private static func decodeJSONString<T: Decodable>(_ json: String, decoder: JSONDecoder) throws -> T {
        guard let data = json.data(using: .utf8) else {
            throw WorkspaceRepositoryError.invalidData("Invalid UTF-8 JSON string.")
        }
        return try decoder.decode(T.self, from: data)
    }

    private static func encodePropertyValues(_ values: [UUID: PropertyValue], encoder: JSONEncoder) throws -> String {
        var stringKeyed: [String: PropertyValue] = [:]
        stringKeyed.reserveCapacity(values.count)
        for (key, value) in values {
            stringKeyed[key.uuidString] = value
        }
        return try encodeJSONString(stringKeyed, encoder: encoder)
    }

    private static func decodePropertyValues(_ json: String, decoder: JSONDecoder) throws -> [UUID: PropertyValue] {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "{}" || trimmed == "[]" {
            return [:]
        }
        guard let data = trimmed.data(using: .utf8) else {
            throw WorkspaceRepositoryError.invalidData("Invalid UTF-8 property_values_json.")
        }
        if let stringKeyed = try? decoder.decode([String: PropertyValue].self, from: data) {
            var resolved: [UUID: PropertyValue] = [:]
            resolved.reserveCapacity(stringKeyed.count)
            for (rawKey, value) in stringKeyed {
                if let uuid = UUID(uuidString: rawKey) {
                    resolved[uuid] = value
                }
            }
            return resolved
        }
        return try decoder.decode([UUID: PropertyValue].self, from: data)
    }
}

/// Idempotent first-launch seeder creating starter Reminders & Product Roadmap Kanban databases.
public enum WorkspaceSeeder {
    @discardableResult
    public static func seedDefaultsIfNeeded(
        using repository: WorkspaceRepository,
        referenceDate: Date = Date()
    ) throws -> Bool {
        let existing = try repository.fetchDatabases()
        guard existing.isEmpty else {
            return false
        }

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let todayAfternoon = calendar.date(byAdding: .hour, value: 15, to: startOfToday) ?? referenceDate
        let tomorrowMorning = calendar.date(byAdding: .hour, value: 34, to: startOfToday) ?? referenceDate.addingTimeInterval(86_400)
        let nextWeek = calendar.date(byAdding: .day, value: 5, to: startOfToday) ?? referenceDate.addingTimeInterval(5 * 86_400)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? referenceDate.addingTimeInterval(-86_400)

        // 1. System "Tasks & Reminders" database
        let inboxCol = KanbanColumn(name: "Inbox", colorHex: "#8E8E93", sortOrder: 0, isCompletedStage: false)
        let todoCol = KanbanColumn(name: "To Do", colorHex: "#007AFF", sortOrder: 1, isCompletedStage: false)
        let doingCol = KanbanColumn(name: "In Progress", colorHex: "#FF9500", sortOrder: 2, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", colorHex: "#34C759", sortOrder: 3, isCompletedStage: true)

        let catWork = PropertyOption(label: "Work", colorHex: "#007AFF")
        let catPersonal = PropertyOption(label: "Personal", colorHex: "#34C759")
        let catPlanning = PropertyOption(label: "Planning", colorHex: "#AF52DE")
        let catErrands = PropertyOption(label: "Errands", colorHex: "#FF9500")

        let categoryProp = DatabasePropertySchema(
            name: "Category",
            type: .select,
            options: [catWork, catPersonal, catPlanning, catErrands],
            isVisibleInTable: true,
            isVisibleInCard: true
        )
        let estimateProp = DatabasePropertySchema(
            name: "Estimate (h)",
            type: .number,
            isVisibleInTable: true,
            isVisibleInCard: false
        )
        let verifiedProp = DatabasePropertySchema(
            name: "Verified",
            type: .checkbox,
            isVisibleInTable: true,
            isVisibleInCard: false
        )
        let referenceURLProp = DatabasePropertySchema(
            name: "Reference URL",
            type: .url,
            isVisibleInTable: true,
            isVisibleInCard: false
        )

        let remindersDB = WorkspaceDatabase(
            title: "Tasks & Reminders",
            icon: "checklist",
            colorHex: "#007AFF",
            columns: [inboxCol, todoCol, doingCol, doneCol],
            properties: [categoryProp, estimateProp, verifiedProp, referenceURLProp],
            views: WorkspaceDatabase.defaultViews(),
            defaultViewType: .reminders,
            isSystemRemindersList: true,
            createdAt: referenceDate,
            updatedAt: referenceDate
        )
        try repository.saveDatabase(remindersDB)

        let reminderItems: [WorkspaceItem] = [
            WorkspaceItem(
                databaseId: remindersDB.id,
                title: "Review Q4 release readiness checklist",
                notes: "Confirm build signing, backup restore tests, and changelog highlights before tagging.",
                columnId: doingCol.id,
                sortOrder: 0,
                isCompleted: false,
                dueDate: todayAfternoon,
                hasTime: true,
                priority: .high,
                isFlagged: true,
                tags: ["release", "work"],
                subtasks: [
                    TaskSubtask(title: "Verify SQLite WAL migration on v1 snapshot", isCompleted: true, sortOrder: 0),
                    TaskSubtask(title: "Run end-to-end export smoke test", isCompleted: false, sortOrder: 1)
                ],
                propertyValues: [
                    categoryProp.id: .select(catWork.id),
                    estimateProp.id: .number(2.0),
                    verifiedProp.id: .checkbox(false)
                ],
                createdAt: referenceDate,
                updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: remindersDB.id,
                title: "Prepare weekly engineering sync agenda",
                notes: "Collect updates across Core, Rich Editor, and Workspace views.",
                columnId: todoCol.id,
                sortOrder: 0,
                isCompleted: false,
                dueDate: startOfToday,
                hasTime: false,
                priority: .medium,
                isFlagged: false,
                tags: ["sync", "planning"],
                propertyValues: [
                    categoryProp.id: .select(catPlanning.id),
                    estimateProp.id: .number(0.5),
                    referenceURLProp.id: .url("https://developer.apple.com/design/human-interface-guidelines")
                ],
                createdAt: referenceDate,
                updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: remindersDB.id,
                title: "Renew macOS signing & notarization profile",
                notes: "Check developer portal expiry and update local keychain credentials.",
                columnId: todoCol.id,
                sortOrder: 1,
                isCompleted: false,
                dueDate: tomorrowMorning,
                hasTime: true,
                priority: .low,
                isFlagged: false,
                tags: ["ops"],
                propertyValues: [
                    categoryProp.id: .select(catWork.id),
                    estimateProp.id: .number(1.0)
                ],
                createdAt: referenceDate,
                updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: remindersDB.id,
                title: "Organize reading list & architecture snippets",
                notes: "Group bookmarked Swift concurrency articles under Knowledge Graph.",
                columnId: inboxCol.id,
                sortOrder: 0,
                isCompleted: false,
                dueDate: nil,
                hasTime: false,
                priority: .none,
                isFlagged: true,
                tags: ["personal", "reading"],
                propertyValues: [
                    categoryProp.id: .select(catPersonal.id),
                    estimateProp.id: .number(1.5)
                ],
                createdAt: referenceDate,
                updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: remindersDB.id,
                title: "Set up local SQLite WAL workspace storage",
                notes: "Verified WAL journaling and foreign-key cascades.",
                columnId: doneCol.id,
                sortOrder: 0,
                isCompleted: true,
                completedAt: yesterday,
                dueDate: yesterday,
                hasTime: false,
                priority: .medium,
                isFlagged: false,
                tags: ["core"],
                propertyValues: [
                    categoryProp.id: .select(catWork.id),
                    estimateProp.id: .number(3.0),
                    verifiedProp.id: .checkbox(true)
                ],
                createdAt: yesterday,
                updatedAt: yesterday
            )
        ]

        for item in reminderItems {
            try repository.saveItem(item)
        }

        // 2. "Product Roadmap Board" database
        let backlogCol = KanbanColumn(name: "Backlog", colorHex: "#8E8E93", sortOrder: 0, wipLimit: nil, isCompletedStage: false)
        let inProgressCol = KanbanColumn(name: "In Progress", colorHex: "#FF9500", sortOrder: 1, wipLimit: 3, isCompletedStage: false)
        let reviewCol = KanbanColumn(name: "Review", colorHex: "#AF52DE", sortOrder: 2, wipLimit: 2, isCompletedStage: false)
        let shippedCol = KanbanColumn(name: "Done", colorHex: "#34C759", sortOrder: 3, wipLimit: nil, isCompletedStage: true)

        let areaCore = PropertyOption(label: "Core", colorHex: "#5856D6")
        let areaEditor = PropertyOption(label: "Editor", colorHex: "#007AFF")
        let areaWorkspace = PropertyOption(label: "Workspace", colorHex: "#FF9500")
        let areaDesign = PropertyOption(label: "Design", colorHex: "#FF2D55")

        let labelUX = PropertyOption(label: "UX", colorHex: "#AF52DE")
        let labelPerf = PropertyOption(label: "Performance", colorHex: "#34C759")
        let labelData = PropertyOption(label: "Data", colorHex: "#00C7BE")

        let areaProp = DatabasePropertySchema(
            name: "Area",
            type: .select,
            options: [areaCore, areaEditor, areaWorkspace, areaDesign],
            isVisibleInTable: true,
            isVisibleInCard: true
        )
        let labelsProp = DatabasePropertySchema(
            name: "Labels",
            type: .multiSelect,
            options: [labelUX, labelPerf, labelData],
            isVisibleInTable: true,
            isVisibleInCard: true
        )
        let pointsProp = DatabasePropertySchema(
            name: "Points",
            type: .number,
            isVisibleInTable: true,
            isVisibleInCard: true
        )
        let specProp = DatabasePropertySchema(
            name: "Spec Link",
            type: .url,
            isVisibleInTable: true,
            isVisibleInCard: false
        )

        let roadmapDB = WorkspaceDatabase(
            title: "Product Roadmap Board",
            icon: "rectangle.split.3x1",
            colorHex: "#AF52DE",
            columns: [backlogCol, inProgressCol, reviewCol, shippedCol],
            properties: [areaProp, labelsProp, pointsProp, specProp],
            views: [
                DatabaseViewConfig(name: "Board", type: .board),
                DatabaseViewConfig(name: "Table", type: .table),
                DatabaseViewConfig(name: "Calendar", type: .calendar),
                DatabaseViewConfig(name: "Gallery", type: .gallery),
                DatabaseViewConfig(name: "Reminders", type: .reminders)
            ],
            defaultViewType: .board,
            isSystemRemindersList: false,
            createdAt: referenceDate.addingTimeInterval(1),
            updatedAt: referenceDate.addingTimeInterval(1)
        )
        try repository.saveDatabase(roadmapDB)

        let roadmapItems: [WorkspaceItem] = [
            WorkspaceItem(
                databaseId: roadmapDB.id,
                title: "Unified Multi-View Database Studio",
                notes: "Reminders, Kanban Board, Table, Calendar, and Gallery over one SQLite data model.",
                columnId: inProgressCol.id,
                sortOrder: 0,
                isCompleted: false,
                dueDate: nextWeek,
                hasTime: false,
                priority: .high,
                isFlagged: true,
                tags: ["roadmap", "workspace"],
                coverColorHex: "#AF52DE",
                subtasks: [
                    TaskSubtask(title: "SQLite v2 migration & WorkspaceRepository", isCompleted: true, sortOrder: 0),
                    TaskSubtask(title: "Kanban drag-and-drop & WIP limit badges", isCompleted: false, sortOrder: 1),
                    TaskSubtask(title: "Inline Note database embeds", isCompleted: false, sortOrder: 2)
                ],
                propertyValues: [
                    areaProp.id: .select(areaWorkspace.id),
                    labelsProp.id: .multiSelect([labelUX.id, labelData.id]),
                    pointsProp.id: .number(8)
                ],
                createdAt: referenceDate,
                updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: roadmapDB.id,
                title: "Rich Text Color Picker & Context Menu",
                notes: "Preset swatch palette, NSColorPanel integration, and undoable text color runs.",
                columnId: reviewCol.id,
                sortOrder: 0,
                isCompleted: false,
                dueDate: tomorrowMorning,
                hasTime: false,
                priority: .medium,
                isFlagged: false,
                tags: ["editor"],
                coverColorHex: "#007AFF",
                propertyValues: [
                    areaProp.id: .select(areaEditor.id),
                    labelsProp.id: .multiSelect([labelUX.id]),
                    pointsProp.id: .number(5)
                ],
                createdAt: referenceDate,
                updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: roadmapDB.id,
                title: "Calendar Week Timeline & Drag Reschedule",
                notes: "Allow dragging scheduled reminders across calendar day cells.",
                columnId: backlogCol.id,
                sortOrder: 0,
                isCompleted: false,
                dueDate: nextWeek,
                hasTime: false,
                priority: .low,
                isFlagged: false,
                tags: ["calendar"],
                coverColorHex: "#FF9500",
                propertyValues: [
                    areaProp.id: .select(areaDesign.id),
                    labelsProp.id: .multiSelect([labelUX.id]),
                    pointsProp.id: .number(3)
                ],
                createdAt: referenceDate,
                updatedAt: referenceDate
            ),
            WorkspaceItem(
                databaseId: roadmapDB.id,
                title: "Incremental FTS5 Live Search Indexing",
                notes: "Sub-millisecond sidebar filtering across notes, tags, and OCR text.",
                columnId: shippedCol.id,
                sortOrder: 0,
                isCompleted: true,
                completedAt: yesterday,
                dueDate: yesterday,
                hasTime: false,
                priority: .high,
                isFlagged: false,
                tags: ["search", "core"],
                coverColorHex: "#34C759",
                propertyValues: [
                    areaProp.id: .select(areaCore.id),
                    labelsProp.id: .multiSelect([labelPerf.id, labelData.id]),
                    pointsProp.id: .number(5),
                    specProp.id: .url("https://www.sqlite.org/fts5.html")
                ],
                createdAt: yesterday,
                updatedAt: yesterday
            )
        ]

        for item in roadmapItems {
            try repository.saveItem(item)
        }

        return true
    }
}
