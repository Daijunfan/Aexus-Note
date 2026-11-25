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

        // Open via DatabaseManager — should migrate v1 -> current schema cleanly without losing legacy rows.
        let migratedDB = try DatabaseManager(databaseURL: v1URL)
        XCTAssertEqual(try migratedDB.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)
        XCTAssertGreaterThanOrEqual(DatabaseManager.currentSchemaVersion, 3)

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
        XCTAssertEqual(try reopenedDB.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)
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

    // MARK: - PropertyValue Date Formatting

    func testPropertyValueDateDisplayTextUsesISO8601() {
        let sampleDate = Date(timeIntervalSince1970: 1_735_689_600) // 2025-01-01T00:00:00Z
        XCTAssertEqual(PropertyValue.date(sampleDate).displayText(), "2025-01-01T00:00:00Z")
        XCTAssertEqual(PropertyValue.date(nil).displayText(), "")
    }

    // MARK: - Column Completion Stage Sync

    func testUpdateColumnsSyncingItemsFlipsCompletionAndReportsChangedItems() throws {
        let todoCol = KanbanColumn(name: "To Do", sortOrder: 0, isCompletedStage: false)
        let reviewCol = KanbanColumn(name: "Review", sortOrder: 1, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", sortOrder: 2, isCompletedStage: true)
        let workspaceDB = try repo.saveDatabase(WorkspaceDatabase(
            title: "Release Pipeline",
            columns: [todoCol, reviewCol, doneCol]
        ))

        let linkedNoteId = UUID()
        let linkedChecklistId = UUID()

        let todoItem = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Backlog item",
            columnId: todoCol.id,
            isCompleted: false
        ))
        let reviewItem = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Verify RC",
            columnId: reviewCol.id,
            isCompleted: false,
            linkedNoteId: linkedNoteId,
            linkedChecklistItemId: linkedChecklistId
        ))
        let doneItem = try repo.saveItem(WorkspaceItem(
            databaseId: workspaceDB.id,
            title: "Shipped item",
            columnId: doneCol.id,
            isCompleted: true,
            completedAt: Date(timeIntervalSince1970: 1_735_689_600)
        ))

        // 1. Mark Review column as a completed stage -> reviewItem flips to completed & is returned
        var completedReviewCol = reviewCol
        completedReviewCol.isCompletedStage = true
        let markCompletedResult = try repo.updateColumnsSyncingItems(
            databaseId: workspaceDB.id,
            columns: [todoCol, completedReviewCol, doneCol]
        )
        XCTAssertEqual(
            markCompletedResult.database.columns.first(where: { $0.id == reviewCol.id })?.isCompletedStage,
            true
        )
        XCTAssertEqual(markCompletedResult.updatedItems.map(\.id), [reviewItem.id])
        XCTAssertTrue(markCompletedResult.updatedItems[0].isCompleted)
        XCTAssertNotNil(markCompletedResult.updatedItems[0].completedAt)
        XCTAssertEqual(markCompletedResult.updatedItems[0].linkedNoteId, linkedNoteId)
        XCTAssertEqual(markCompletedResult.updatedItems[0].linkedChecklistItemId, linkedChecklistId)

        let reloadedReview = try XCTUnwrap(try repo.fetchItem(id: reviewItem.id))
        XCTAssertTrue(reloadedReview.isCompleted)
        XCTAssertNotNil(reloadedReview.completedAt)
        XCTAssertEqual(try repo.fetchItem(id: todoItem.id)?.isCompleted, false)
        XCTAssertEqual(try repo.fetchItem(id: doneItem.id)?.isCompleted, true)

        // 2. Unmark Done column as a completed stage -> doneItem flips back to open & clears completedAt
        var reopenedDoneCol = doneCol
        reopenedDoneCol.isCompletedStage = false
        let reopenResult = try repo.updateColumnsSyncingItems(
            databaseId: workspaceDB.id,
            columns: [todoCol, completedReviewCol, reopenedDoneCol]
        )
        XCTAssertEqual(reopenResult.updatedItems.map(\.id), [doneItem.id])
        XCTAssertFalse(reopenResult.updatedItems[0].isCompleted)
        XCTAssertNil(reopenResult.updatedItems[0].completedAt)

        let reloadedDone = try XCTUnwrap(try repo.fetchItem(id: doneItem.id))
        XCTAssertFalse(reloadedDone.isCompleted)
        XCTAssertNil(reloadedDone.completedAt)
    }

    // MARK: - BackupManager v2 Workspace Archive & v1 Compatibility

    func testBackupManagerV2ExportRestoreIncludesWorkspaceAndSupportsV1Legacy() throws {
        XCTAssertEqual(BackupManager.currentSchemaVersion, 2)
        XCTAssertEqual(BackupManifest.currentSchemaVersion, 2)

        let store = AttachmentStore(baseURL: tempDir)
        let noteRepo = NoteRepository(database: db, attachmentStore: store)
        let folder = try noteRepo.createFolder(name: "Projects")
        let note = try noteRepo.createNote(inFolder: folder.id, document: .fromPlainText("Sprint Plan\nShip backup v2"))

        let todoCol = KanbanColumn(name: "To Do", colorHex: "#007AFF", sortOrder: 0, isCompletedStage: false)
        let doneCol = KanbanColumn(name: "Done", colorHex: "#34C759", sortOrder: 1, wipLimit: 5, isCompletedStage: true)
        let optA = PropertyOption(label: "Backend", colorHex: "#5856D6")
        let optB = PropertyOption(label: "High", colorHex: "#FF3B30")
        let selectProp = DatabasePropertySchema(name: "Team", type: .select, options: [optA, optB])
        let multiProp = DatabasePropertySchema(name: "Labels", type: .multiSelect, options: [optA, optB])
        let textProp = DatabasePropertySchema(name: "Owner", type: .text)
        let numProp = DatabasePropertySchema(name: "Points", type: .number)
        let dateProp = DatabasePropertySchema(name: "Launch", type: .date)
        let checkProp = DatabasePropertySchema(name: "Approved", type: .checkbox)
        let urlProp = DatabasePropertySchema(name: "Spec", type: .url)

        let remindersDB = try repo.saveDatabase(WorkspaceDatabase(
            title: "Tasks & Reminders",
            icon: "checklist",
            colorHex: "#007AFF",
            columns: [todoCol, doneCol],
            properties: [selectProp, multiProp, textProp, numProp, dateProp, checkProp, urlProp],
            views: WorkspaceDatabase.defaultViews(),
            defaultViewType: .reminders,
            isSystemRemindersList: true
        ))
        let kanbanDB = try repo.saveDatabase(WorkspaceDatabase(
            title: "Engineering Board",
            icon: "rectangle.split.3x1",
            colorHex: "#AF52DE",
            columns: [todoCol, doneCol],
            defaultViewType: .board,
            isSystemRemindersList: false
        ))

        let sampleDate = Date(timeIntervalSince1970: 1_735_689_600)
        let linkedChecklistId = UUID()
        let richItem = try repo.saveItem(WorkspaceItem(
            databaseId: remindersDB.id,
            title: "Backup Workspace Tables",
            notes: "Include custom properties and subtasks",
            columnId: todoCol.id,
            sortOrder: 0,
            isCompleted: false,
            dueDate: sampleDate,
            hasTime: true,
            priority: .high,
            isFlagged: true,
            tags: ["backup", "core"],
            coverColorHex: "#FF9500",
            subtasks: [
                TaskSubtask(title: "Export JSON v2", isCompleted: true, sortOrder: 0),
                TaskSubtask(title: "Restore atomically", isCompleted: false, sortOrder: 1)
            ],
            propertyValues: [
                selectProp.id: .select(optA.id),
                multiProp.id: .multiSelect([optA.id, optB.id]),
                textProp.id: .text("Core Team"),
                numProp.id: .number(8),
                dateProp.id: .date(sampleDate),
                checkProp.id: .checkbox(true),
                urlProp.id: .url("https://example.com/backup-v2")
            ],
            linkedNoteId: note.id,
            linkedChecklistItemId: linkedChecklistId
        ))
        let boardItem = try repo.saveItem(WorkspaceItem(
            databaseId: kanbanDB.id,
            title: "Shipped Card",
            columnId: doneCol.id,
            sortOrder: 0,
            isCompleted: true,
            completedAt: sampleDate
        ))

        let backupURL = tempDir.appendingPathComponent("WorkspaceV2.aexusbackup", isDirectory: true)
        try BackupManager().exportBackup(from: noteRepo, to: backupURL)

        // Verify manifest JSON schemaVersion == 2 and contains workspace data
        let manifestData = try Data(contentsOf: backupURL.appendingPathComponent("manifest.json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let exportedManifest = try decoder.decode(BackupManifest.self, from: manifestData)
        XCTAssertEqual(exportedManifest.schemaVersion, 2)
        XCTAssertEqual(exportedManifest.workspaceDatabases?.count, 2)
        XCTAssertEqual(exportedManifest.workspaceItems?.count, 2)

        // Restore into a second DB that already contains stale workspace rows
        let restoreRoot = tempDir.appendingPathComponent("RestoreTarget", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreRoot, withIntermediateDirectories: true)
        let restoreDB = try DatabaseManager(databaseURL: restoreRoot.appendingPathComponent("restore.sqlite"))
        let restoreNoteRepo = NoteRepository(database: restoreDB, attachmentStore: AttachmentStore(baseURL: restoreRoot))
        let restoreWSRepo = WorkspaceRepository(database: restoreDB)

        let staleCol = KanbanColumn(name: "Stale", sortOrder: 0)
        let staleDB = try restoreWSRepo.saveDatabase(WorkspaceDatabase(title: "Stale Board", columns: [staleCol]))
        _ = try restoreWSRepo.saveItem(WorkspaceItem(databaseId: staleDB.id, title: "Stale Task", columnId: staleCol.id))

        try BackupManager().restoreBackup(from: backupURL, into: restoreNoteRepo)

        // Stale rows must be gone; v2 workspace databases & items must round-trip faithfully
        XCTAssertNil(try restoreWSRepo.fetchDatabase(id: staleDB.id))
        let restoredDBs = try restoreWSRepo.fetchDatabases()
        XCTAssertEqual(Set(restoredDBs.map(\.id)), [remindersDB.id, kanbanDB.id])
        let restoredRemindersDB = try XCTUnwrap(try restoreWSRepo.fetchDatabase(id: remindersDB.id))
        XCTAssertEqual(restoredRemindersDB.properties, remindersDB.properties)
        XCTAssertEqual(restoredRemindersDB.columns, remindersDB.columns)

        let restoredRichItem = try XCTUnwrap(try restoreWSRepo.fetchItem(id: richItem.id))
        XCTAssertEqual(restoredRichItem.title, richItem.title)
        XCTAssertEqual(restoredRichItem.notes, richItem.notes)
        XCTAssertEqual(restoredRichItem.tags, ["backup", "core"])
        XCTAssertEqual(restoredRichItem.coverColorHex, "#FF9500")
        XCTAssertEqual(restoredRichItem.subtasks, richItem.subtasks)
        XCTAssertEqual(restoredRichItem.propertyValues, richItem.propertyValues)
        XCTAssertEqual(restoredRichItem.linkedNoteId, note.id)
        XCTAssertEqual(restoredRichItem.linkedChecklistItemId, linkedChecklistId)

        let restoredBoardItem = try XCTUnwrap(try restoreWSRepo.fetchItem(id: boardItem.id))
        XCTAssertTrue(restoredBoardItem.isCompleted)
        XCTAssertEqual(restoredBoardItem.columnId, doneCol.id)

        // Backward compatibility: restore a genuine legacy schemaVersion == 1 manifest without workspace keys
        let v1BundleURL = tempDir.appendingPathComponent("LegacyV1.aexusbackup", isDirectory: true)
        try FileManager.default.createDirectory(at: v1BundleURL, withIntermediateDirectories: true)
        var rawJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        rawJSON["schemaVersion"] = 1
        rawJSON.removeValue(forKey: "workspaceDatabases")
        rawJSON.removeValue(forKey: "workspaceItems")
        let v1Data = try JSONSerialization.data(withJSONObject: rawJSON, options: [.prettyPrinted])
        try v1Data.write(to: v1BundleURL.appendingPathComponent("manifest.json"))

        try BackupManager().restoreBackup(from: v1BundleURL, into: restoreNoteRepo)
        XCTAssertEqual(try restoreNoteRepo.fetchNote(id: note.id)?.title, "Sprint Plan")
        XCTAssertTrue(try restoreWSRepo.fetchDatabases().isEmpty)
        XCTAssertTrue(try restoreWSRepo.fetchAllItems().isEmpty)
    }
}
