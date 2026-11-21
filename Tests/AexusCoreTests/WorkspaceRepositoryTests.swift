import Foundation
import SQLite3
import XCTest
@testable import AexusCore

final class WorkspaceRepositoryTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var repo: WorkspaceRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusWorkspaceCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let dbURL = tempDir.appendingPathComponent("workspace_core.sqlite")
        db = try DatabaseManager(databaseURL: dbURL)
        repo = WorkspaceRepository(database: db)
    }

    override func tearDownWithError() throws {
        repo = nil
        db = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - v1 -> v2 Migration

    func testV1ToV2MigrationPreservesExistingDataAndIsIdempotent() throws {
        let v1URL = tempDir.appendingPathComponent("legacy_v1.sqlite")
        let folderId = UUID()
        let noteId = UUID()
        let now = Date().timeIntervalSince1970

        // Construct a genuine v1 SQLite database (user_version = 1, no workspace tables) with existing note data.
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(v1URL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        let rawDB = try XCTUnwrap(handle)
        let v1SQL = """
        PRAGMA foreign_keys = ON;
        CREATE TABLE folders (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            parent_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
            icon TEXT NOT NULL DEFAULT 'folder',
            color_hex TEXT,
            sort_order INTEGER NOT NULL DEFAULT 0,
            sort_preference TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE TABLE notes (
            id TEXT PRIMARY KEY,
            folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE RESTRICT,
            title TEXT NOT NULL,
            snippet TEXT NOT NULL,
            document_json BLOB,
            plain_text TEXT NOT NULL DEFAULT '',
            encrypted_payload BLOB,
            salt BLOB,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            is_locked INTEGER NOT NULL DEFAULT 0,
            is_quick_note INTEGER NOT NULL DEFAULT 0,
            is_deleted INTEGER NOT NULL DEFAULT 0,
            deleted_at REAL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            tags_json TEXT NOT NULL DEFAULT '[]',
            has_checklist INTEGER NOT NULL DEFAULT 0,
            has_attachments INTEGER NOT NULL DEFAULT 0,
            has_tables INTEGER NOT NULL DEFAULT 0,
            has_sketches INTEGER NOT NULL DEFAULT 0,
            has_links INTEGER NOT NULL DEFAULT 0,
            has_math INTEGER NOT NULL DEFAULT 0,
            word_count INTEGER NOT NULL DEFAULT 0,
            character_count INTEGER NOT NULL DEFAULT 0,
            thumbnail_attachment_id TEXT
        );
        INSERT INTO folders (id, name, icon, sort_order, created_at, updated_at)
        VALUES ('\(folderId.uuidString)', 'Legacy Folder', 'folder', 0, \(now), \(now));
        INSERT INTO notes (id, folder_id, title, snippet, plain_text, created_at, updated_at)
        VALUES ('\(noteId.uuidString)', '\(folderId.uuidString)', 'Legacy Note', 'Still here', 'Still here', \(now), \(now));
        PRAGMA user_version = 1;
        """
        XCTAssertEqual(sqlite3_exec(rawDB, v1SQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(rawDB)

        // Open via DatabaseManager — should migrate v1 -> v2 cleanly without losing legacy rows.
        let migratedDB = try DatabaseManager(databaseURL: v1URL)
        XCTAssertEqual(try migratedDB.currentSchemaVersion(), 2)
        XCTAssertEqual(DatabaseManager.currentSchemaVersion, 2)

        let noteRepo = NoteRepository(database: migratedDB, attachmentStore: AttachmentStore(baseURL: tempDir))
        let preservedFolder = try noteRepo.fetchFolder(id: folderId)
        let preservedNote = try noteRepo.fetchNote(id: noteId)
        XCTAssertEqual(preservedFolder?.name, "Legacy Folder")
        XCTAssertEqual(preservedNote?.title, "Legacy Note")

        // Verify v2 tables and indexes exist.
        let tableNames: [String] = try migratedDB.perform { conn in
            try conn.query(
                "SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('workspace_databases', 'workspace_items');"
            ) { $0.string(0) }
        }
        XCTAssertEqual(Set(tableNames), ["workspace_databases", "workspace_items"])

        let indexNames: [String] = try migratedDB.perform { conn in
            try conn.query(
                "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'workspace_items';"
            ) { $0.string(0) }
        }
        XCTAssertTrue(indexNames.contains("idx_workspace_items_db_col_sort"))
        XCTAssertTrue(indexNames.contains("idx_workspace_items_due_date"))
        XCTAssertTrue(indexNames.contains("idx_workspace_items_linked_checklist"))
        XCTAssertTrue(indexNames.contains("idx_workspace_items_completed_flagged"))

        // Re-opening must be idempotent and retain data written after migration.
        let wsRepo = WorkspaceRepository(database: migratedDB)
        let createdDB = try wsRepo.saveDatabase(WorkspaceDatabase(title: "Post-Migration Board"))
        let reopenedDB = try DatabaseManager(databaseURL: v1URL)
        XCTAssertEqual(try reopenedDB.currentSchemaVersion(), 2)
        let reopenedWsRepo = WorkspaceRepository(database: reopenedDB)
        XCTAssertEqual(try reopenedWsRepo.fetchDatabase(id: createdDB.id)?.title, "Post-Migration Board")
    }

    // MARK: - Database CRUD & Schema Updates

    func testDatabaseCRUDAndCascadeDelete() throws {
        let todoCol = KanbanColumn(name: "To Do", colorHex: "#007AFF", sortOrder: 0, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", colorHex: "#34C759", sortOrder: 1, isCompletedStage: true)
        let workspaceDB = WorkspaceDatabase(
            title: "Sprint Board",
            icon: "tray.full",
            colorHex: "#5856D6",
            columns: [todoCol, doneCol],
            defaultViewType: .board,
            isSystemRemindersList: false
        )
        try repo.saveDatabase(workspaceDB)

        let fetched = try XCTUnwrap(try repo.fetchDatabase(id: workspaceDB.id))
        XCTAssertEqual(fetched.title, "Sprint Board")
        XCTAssertEqual(fetched.columns.count, 2)

        // Update columns, properties, and views
        let reviewCol = KanbanColumn(name: "Review", colorHex: "#AF52DE", sortOrder: 1, wipLimit: 2, isCompletedStage: false)
        var reorderedDone = doneCol
        reorderedDone.sortOrder = 2
        let updatedColsDB = try repo.updateColumns(databaseId: workspaceDB.id, columns: [todoCol, reviewCol, reorderedDone])
        XCTAssertEqual(updatedColsDB.columns.count, 3)
        XCTAssertEqual(updatedColsDB.columns[1].wipLimit, 2)

        let opt = PropertyOption(label: "High Impact", colorHex: "#FF3B30")
        let prop = DatabasePropertySchema(name: "Impact", type: .select, options: [opt], isVisibleInTable: true, isVisibleInCard: true)
        let updatedPropsDB = try repo.updateProperties(databaseId: workspaceDB.id, properties: [prop])
        XCTAssertEqual(updatedPropsDB.properties, [prop])

        let customView = DatabaseViewConfig(name: "Open Only", type: .table, sortKey: "dueDate", sortAscending: true, showCompleted: false)
        let updatedViewsDB = try repo.updateViews(databaseId: workspaceDB.id, views: [customView])
        XCTAssertEqual(updatedViewsDB.views, [customView])

        // Attach item and verify cascade deletion when parent database is deleted
        let item = try repo.saveItem(WorkspaceItem(databaseId: workspaceDB.id, title: "Child Task", columnId: todoCol.id))
        XCTAssertNotNil(try repo.fetchItem(id: item.id))

        try repo.deleteDatabase(id: workspaceDB.id)
        XCTAssertNil(try repo.fetchDatabase(id: workspaceDB.id))
        XCTAssertNil(try repo.fetchItem(id: item.id))
    }

    // MARK: - Item CRUD, Custom Properties & Subtasks

    func testItemCRUDPropertyValuesSubtasksAndReorder() throws {
        let todoCol = KanbanColumn(name: "To Do", sortOrder: 0, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", sortOrder: 1, isCompletedStage: true)
        let workspaceDB = try repo.saveDatabase(WorkspaceDatabase(title: "Engineering", columns: [todoCol, doneCol]))

        let textPropId = UUID()
        let numberPropId = UUID()
        let selectPropId = UUID()
        let multiPropId = UUID()
        let datePropId = UUID()
        let checkPropId = UUID()
        let urlPropId = UUID()
        let optA = UUID()
        let optB = UUID()
        let sampleDate = Date(timeIntervalSince1970: 1_735_689_600)

        let values: [UUID: PropertyValue] = [
            textPropId: .text("Owner: Core"),
            numberPropId: .number(42.5),
            selectPropId: .select(optA),
            multiPropId: .multiSelect([optA, optB]),
            datePropId: .date(sampleDate),
            checkPropId: .checkbox(true),
            urlPropId: .url("https://example.com/spec")
        ]

        let item1 = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Build SQLite Layer",
            notes: "Include WAL and indexes",
            columnId: todoCol.id,
            sortOrder: 0,
            priority: .high,
            isFlagged: true,
            tags: ["core", "sqlite"],
            coverColorHex: "#007AFF",
            propertyValues: values
        ))
        let item2 = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Write Unit Tests",
            columnId: todoCol.id,
            sortOrder: 1,
            propertyValues: [:]
        ))

        let reloaded1 = try XCTUnwrap(try repo.fetchItem(id: item1.id))
        XCTAssertEqual(reloaded1.propertyValues, values)
        XCTAssertEqual(reloaded1.tags, ["core", "sqlite"])
        XCTAssertEqual(reloaded1.coverColorHex, "#007AFF")

        let reloaded2 = try XCTUnwrap(try repo.fetchItem(id: item2.id))
        XCTAssertTrue(reloaded2.propertyValues.isEmpty)

        // Subtasks
        let withSub1 = try repo.addSubtask(itemId: item1.id, title: "Write DDL")
        let withSub2 = try repo.addSubtask(itemId: item1.id, title: "Add indexes")
        XCTAssertEqual(withSub2.subtasks.count, 2)
        XCTAssertEqual(withSub2.subtasks[0].sortOrder, 0)
        XCTAssertEqual(withSub2.subtasks[1].sortOrder, 1)

        let toggled = try repo.toggleSubtask(itemId: item1.id, subtaskId: withSub1.subtasks[0].id)
        XCTAssertTrue(toggled.subtasks[0].isCompleted)
        XCTAssertEqual(toggled.completedSubtaskCount, 1)

        // Reorder within column
        try repo.reorderItems(databaseId: workspaceDB.id, columnId: todoCol.id, orderedItemIds: [item2.id, item1.id])
        let ordered = try repo.fetchItems(databaseId: workspaceDB.id)
        XCTAssertEqual(ordered.map(\.id), [item2.id, item1.id])
        XCTAssertEqual(ordered[0].sortOrder, 0)
        XCTAssertEqual(ordered[1].sortOrder, 1)

        // Delete item
        try repo.deleteItem(id: item2.id)
        XCTAssertEqual(try repo.fetchItems(databaseId: workspaceDB.id).map(\.id), [item1.id])
    }

    // MARK: - Bi-Directional Trello <-> Reminders Linkage

    func testSetItemCompletedSyncsKanbanColumn() throws {
        let inboxCol = KanbanColumn(name: "Inbox", sortOrder: 0, isCompletedStage: false)
        let inProgressCol = KanbanColumn(name: "In Progress", sortOrder: 1, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", sortOrder: 2, isCompletedStage: true)
        let workspaceDB = try repo.saveDatabase(WorkspaceDatabase(
            title: "Tasks",
            columns: [inboxCol, inProgressCol, doneCol]
        ))

        let item = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Ship Wave 1",
            columnId: inProgressCol.id,
            isCompleted: false
        ))

        // Completing moves item to Done column and sets completedAt
        let completed = try repo.setItemCompleted(itemId: item.id, isCompleted: true)
        XCTAssertTrue(completed.isCompleted)
        XCTAssertNotNil(completed.completedAt)
        XCTAssertEqual(completed.columnId, doneCol.id)

        // Uncompleting from a completed column moves it to the first non-completed column (Inbox)
        let reopened = try repo.setItemCompleted(itemId: item.id, isCompleted: false)
        XCTAssertFalse(reopened.isCompleted)
        XCTAssertNil(reopened.completedAt)
        XCTAssertEqual(reopened.columnId, inboxCol.id)

        // Uncompleting an item already in In Progress leaves it in In Progress
        _ = try repo.moveItemToColumn(itemId: item.id, columnId: inProgressCol.id)
        let stayedOpen = try repo.setItemCompleted(itemId: item.id, isCompleted: false)
        XCTAssertEqual(stayedOpen.columnId, inProgressCol.id)
        XCTAssertFalse(stayedOpen.isCompleted)
    }

    func testMoveItemToColumnSyncsCompletionState() throws {
        let todoCol = KanbanColumn(name: "To Do", sortOrder: 0, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", sortOrder: 1, isCompletedStage: true)
        let workspaceDB = try repo.saveDatabase(WorkspaceDatabase(
            title: "Kanban",
            columns: [todoCol, doneCol]
        ))

        let item = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Drag me to Done",
            columnId: todoCol.id,
            isCompleted: false
        ))

        let movedDone = try repo.moveItemToColumn(itemId: item.id, columnId: doneCol.id, sortOrder: 0)
        XCTAssertEqual(movedDone.columnId, doneCol.id)
        XCTAssertTrue(movedDone.isCompleted)
        XCTAssertNotNil(movedDone.completedAt)

        let movedBack = try repo.moveItemToColumn(itemId: item.id, columnId: todoCol.id, sortOrder: 3)
        XCTAssertEqual(movedBack.columnId, todoCol.id)
        XCTAssertEqual(movedBack.sortOrder, 3)
        XCTAssertFalse(movedBack.isCompleted)
        XCTAssertNil(movedBack.completedAt)

        XCTAssertThrowsError(try repo.moveItemToColumn(itemId: item.id, columnId: UUID())) { error in
            guard case WorkspaceRepositoryError.columnNotFound = error else {
                XCTFail("Expected columnNotFound, got \(error)")
                return
            }
        }
    }

    // MARK: - Smart Lists Filtering & Counts

    func testSmartListsFilteringAndCounts() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let referenceDate = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12, minute: 0))!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: referenceDate)!
        let laterToday = calendar.date(byAdding: .hour, value: 5, to: referenceDate)!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: referenceDate)!

        let todoCol = KanbanColumn(name: "To Do", sortOrder: 0, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", sortOrder: 1, isCompletedStage: true)
        let workspaceDB = try repo.saveDatabase(WorkspaceDatabase(title: "Reminders", columns: [todoCol, doneCol]))

        let overdue = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Overdue Task",
            columnId: todoCol.id,
            isCompleted: false,
            dueDate: yesterday,
            priority: .high
        ))
        let dueToday = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Due Today Task",
            columnId: todoCol.id,
            isCompleted: false,
            dueDate: laterToday,
            hasTime: true,
            priority: .medium,
            isFlagged: true
        ))
        let dueTomorrow = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Future Task",
            columnId: todoCol.id,
            isCompleted: false,
            dueDate: tomorrow,
            priority: .low
        ))
        let flaggedUnscheduled = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Flagged Unscheduled",
            columnId: todoCol.id,
            isCompleted: false,
            dueDate: nil,
            isFlagged: true
        ))
        let completedTodayFlagged = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Already Done",
            columnId: doneCol.id,
            isCompleted: true,
            completedAt: referenceDate,
            dueDate: referenceDate,
            isFlagged: true
        ))

        let todayItems = try repo.fetchSmartListItems(.today, referenceDate: referenceDate, calendar: calendar)
        XCTAssertEqual(Set(todayItems.map(\.id)), [overdue.id, dueToday.id])

        let scheduledItems = try repo.fetchSmartListItems(.scheduled, referenceDate: referenceDate, calendar: calendar)
        XCTAssertEqual(scheduledItems.map(\.id), [overdue.id, dueToday.id, dueTomorrow.id])

        let flaggedItems = try repo.fetchSmartListItems(.flagged, referenceDate: referenceDate, calendar: calendar)
        XCTAssertEqual(Set(flaggedItems.map(\.id)), [dueToday.id, flaggedUnscheduled.id])

        let allItems = try repo.fetchSmartListItems(.all, referenceDate: referenceDate, calendar: calendar)
        XCTAssertEqual(Set(allItems.map(\.id)), [overdue.id, dueToday.id, dueTomorrow.id, flaggedUnscheduled.id])

        let completedItems = try repo.fetchSmartListItems(.completed, referenceDate: referenceDate, calendar: calendar)
        XCTAssertEqual(completedItems.map(\.id), [completedTodayFlagged.id])

        let counts = try repo.smartListCounts(referenceDate: referenceDate, calendar: calendar)
        XCTAssertEqual(counts[.today], 2)
        XCTAssertEqual(counts[.scheduled], 3)
        XCTAssertEqual(counts[.flagged], 2)
        XCTAssertEqual(counts[.all], 4)
        XCTAssertEqual(counts[.completed], 1)
    }

    // MARK: - Note Checklist Linkage

    func testChecklistLinkageIsIdempotentAndSyncsCompletionToKanbanColumn() throws {
        let todoCol = KanbanColumn(name: "To Do", sortOrder: 0, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", sortOrder: 1, isCompletedStage: true)
        let workspaceDB = try repo.saveDatabase(WorkspaceDatabase(
            title: "Tasks & Reminders",
            columns: [todoCol, doneCol],
            isSystemRemindersList: true
        ))

        let noteId = UUID()
        let checklistItemId = UUID()

        // First call creates linked item
        let first = try repo.createOrLinkItemFromChecklist(
            databaseId: workspaceDB.id,
            checklistItemId: checklistItemId,
            noteId: noteId,
            title: "Book flight tickets",
            isCompleted: false
        )
        XCTAssertEqual(first.columnId, todoCol.id)
        XCTAssertFalse(first.isCompleted)
        XCTAssertEqual(first.linkedNoteId, noteId)
        XCTAssertEqual(first.linkedChecklistItemId, checklistItemId)

        // Second call with same (noteId, checklistItemId) is idempotent (updates instead of duplicating)
        let second = try repo.createOrLinkItemFromChecklist(
            databaseId: workspaceDB.id,
            checklistItemId: checklistItemId,
            noteId: noteId,
            title: "Book round-trip flight tickets",
            isCompleted: false
        )
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(second.title, "Book round-trip flight tickets")
        XCTAssertEqual(try repo.fetchItems(databaseId: workspaceDB.id).count, 1)

        // Query by checklist linkage
        let found = try repo.findItems(linkedChecklistItemId: checklistItemId, linkedNoteId: noteId)
        XCTAssertEqual(found.map(\.id), [first.id])

        // Sync completed = true from note -> marks completed AND moves column to Done
        let syncedDone = try repo.syncChecklistStateFromNote(
            noteId: noteId,
            checklistItemId: checklistItemId,
            isCompleted: true
        )
        XCTAssertEqual(syncedDone.count, 1)
        XCTAssertTrue(syncedDone[0].isCompleted)
        XCTAssertNotNil(syncedDone[0].completedAt)
        XCTAssertEqual(syncedDone[0].columnId, doneCol.id)

        // Sync completed = false from note -> uncompletes AND moves column back to To Do
        let syncedOpen = try repo.syncChecklistStateFromNote(
            noteId: noteId,
            checklistItemId: checklistItemId,
            isCompleted: false
        )
        XCTAssertEqual(syncedOpen.count, 1)
        XCTAssertFalse(syncedOpen[0].isCompleted)
        XCTAssertNil(syncedOpen[0].completedAt)
        XCTAssertEqual(syncedOpen[0].columnId, todoCol.id)
    }

    // MARK: - DocumentSegment.database Codable & Engines

    func testDocumentSegmentDatabaseCodableRoundTripAndEngines() throws {
        let segId = UUID()
        let dbId = UUID()
        let doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Project Hub")]),
                RichParagraph(style: .body, runs: [TextRun(text: "Embedded sprint board below #workspace")])
            ]),
            .database(id: segId, databaseId: dbId, preferredViewType: .board),
            .database(id: UUID(), databaseId: dbId, preferredViewType: nil),
            .divider(id: UUID())
        ])

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let encoded = try encoder.encode(doc)
        let decoded = try decoder.decode(NoteDocument.self, from: encoded)
        XCTAssertEqual(decoded, doc)

        XCTAssertEqual(decoded.segments[1].id, segId)
        XCTAssertEqual(decoded.segments[1].plainText, "")
        if case .database(let id, let decodedDBId, let viewType) = decoded.segments[1] {
            XCTAssertEqual(id, segId)
            XCTAssertEqual(decodedDBId, dbId)
            XCTAssertEqual(viewType, .board)
        } else {
            XCTFail("Expected .database segment")
        }

        // Backward compatibility: decode a legacy NoteDocument without any .database segment
        let legacyDoc = NoteDocument.fromPlainText("Legacy Note\nStill decodes cleanly")
        let legacyData = try encoder.encode(legacyDoc)
        let decodedLegacy = try decoder.decode(NoteDocument.self, from: legacyData)
        XCTAssertEqual(decodedLegacy, legacyDoc)

        // LinkAndTagParser & ImportExportService handle .database cleanly
        let metrics = LinkAndTagParser.analyze(document: doc)
        XCTAssertEqual(metrics.title, "Project Hub")
        XCTAssertEqual(metrics.tags, ["workspace"])

        let note = Note(folderId: UUID(), title: metrics.title, document: doc, plainText: metrics.plainText)
        let exporter = ImportExportService()
        let md = exporter.exportMarkdown(note)
        XCTAssertTrue(md.contains(dbId.uuidString))
        let html = exporter.exportHTML(note)
        XCTAssertTrue(html.contains(dbId.uuidString))
        let pdfData = try exporter.exportPDF(note)
        XCTAssertGreaterThan(pdfData.count, 100)
    }

    // MARK: - WorkspaceSeeder Idempotency

    func testWorkspaceSeederIdempotencyAndDefaultContent() throws {
        let firstSeed = try WorkspaceSeeder.seedDefaultsIfNeeded(using: repo)
        XCTAssertTrue(firstSeed)

        let databases = try repo.fetchDatabases()
        XCTAssertEqual(databases.count, 2)

        let remindersDB = try XCTUnwrap(databases.first(where: \.isSystemRemindersList))
        XCTAssertEqual(remindersDB.title, "Tasks & Reminders")
        XCTAssertEqual(remindersDB.defaultViewType, .reminders)
        XCTAssertEqual(remindersDB.columns.map(\.name), ["Inbox", "To Do", "In Progress", "Done"])
        XCTAssertEqual(remindersDB.completedColumn?.name, "Done")
        XCTAssertGreaterThanOrEqual(remindersDB.properties.count, 4)

        let roadmapDB = try XCTUnwrap(databases.first(where: { !$0.isSystemRemindersList }))
        XCTAssertEqual(roadmapDB.title, "Product Roadmap Board")
        XCTAssertEqual(roadmapDB.defaultViewType, .board)
        XCTAssertEqual(roadmapDB.columns.first(where: { $0.name == "In Progress" })?.wipLimit, 3)

        let initialItemCount = try repo.fetchAllItems().count
        XCTAssertGreaterThanOrEqual(initialItemCount, 8)

        // Second seed call must be a complete no-op
        let secondSeed = try WorkspaceSeeder.seedDefaultsIfNeeded(using: repo)
        XCTAssertFalse(secondSeed)
        XCTAssertEqual(try repo.fetchDatabases().count, 2)
        XCTAssertEqual(try repo.fetchAllItems().count, initialItemCount)
    }
}
