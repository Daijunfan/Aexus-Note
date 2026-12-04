import XCTest
import SQLite3
@testable import AexusCore

final class SchemaV6MigrationAndCrossLinkTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusV6Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
    }

    // MARK: - 1. Fresh Schema v6 Verification

    func testFreshDatabaseInitializesSchemaV6WithAllTablesAndColumns() throws {
        let dbURL = tempDir.appendingPathComponent("fresh_v6.sqlite")
        let db = try DatabaseManager(databaseURL: dbURL)

        XCTAssertEqual(try db.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)
        XCTAssertEqual(try db.currentJournalMode().lowercased(), "wal")

        let tables = try fetchTableNames(in: db)
        let expectedTables: Set<String> = [
            "folders", "notes", "smart_folders", "attachments", "note_links",
            "note_versions", "templates", "metadata", "notes_fts",
            "workspace_databases", "workspace_items",
            "drawio_diagrams", "drawio_node_bindings",
            "task_categories", "note_tasks_index",
            "study_documents", "study_excerpts", "study_ink_strokes", "study_flashcards",
            "block_pages", "mindmap_documents", "entity_cross_links"
        ]
        for table in expectedTables {
            XCTAssertTrue(tables.contains(table), "Missing expected Schema v6 table: \(table)")
        }

        let wsColumns = try fetchColumnNames(table: "workspace_databases", in: db)
        XCTAssertTrue(wsColumns.contains("folder_id"))
        XCTAssertTrue(wsColumns.contains("advanced_config_json"))
        XCTAssertTrue(wsColumns.contains("parent_page_id"))
    }

    // MARK: - 2. Legacy v4 -> v6 Lossless Migration

    func testLegacyV4DatabaseMigratesLosslesslyToV6() throws {
        let dbURL = tempDir.appendingPathComponent("legacy_v4.sqlite")
        let rootFolderId = UUID()
        let childFolderId = UUID()
        let unlockedNoteId = UUID()
        let lockedNoteId = UUID()
        let attachmentId = UUID()
        let smartFolderId = UUID()
        let diagramId = UUID()
        let workspaceDbId = UUID()
        let workspaceItemId = UUID()
        let legacyReminderDbId = UUID()
        let legacyReminderItemId = UUID()

        let doc = NoteDocument.fromPlainText("Architecture Blueprint\nMigrating v4 to v6 cleanly #migration")
        let docBlob = try JSONEncoder().encode(doc)
        let fakeEncryptedPayload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x42, 0x99])
        let fakeSalt = Data([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])
        let now = Date().timeIntervalSince1970

        try executeRawSQL(at: dbURL) { rawDB in
            try execSQL(rawDB, """
            PRAGMA journal_mode = WAL;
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
                thumbnail_attachment_id TEXT,
                sort_order INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE smart_folders (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                icon TEXT NOT NULL,
                match_mode TEXT NOT NULL,
                rules_json TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );

            CREATE TABLE attachments (
                id TEXT PRIMARY KEY,
                note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                kind TEXT NOT NULL,
                filename TEXT NOT NULL,
                mime_type TEXT NOT NULL,
                ut_type_identifier TEXT,
                byte_size INTEGER NOT NULL,
                relative_path TEXT NOT NULL,
                ocr_text TEXT,
                created_at REAL NOT NULL
            );

            CREATE TABLE note_links (
                source_note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                target_note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                target_title TEXT NOT NULL,
                context_snippet TEXT NOT NULL DEFAULT '',
                PRIMARY KEY (source_note_id, target_note_id)
            );

            CREATE TABLE note_versions (
                id TEXT PRIMARY KEY,
                note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                title TEXT NOT NULL,
                document_json BLOB NOT NULL,
                plain_text TEXT NOT NULL,
                reason TEXT NOT NULL,
                created_at REAL NOT NULL
            );

            CREATE TABLE templates (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                icon TEXT NOT NULL,
                description TEXT NOT NULL,
                document_json BLOB NOT NULL,
                is_built_in INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE metadata (
                key TEXT PRIMARY KEY,
                value BLOB NOT NULL
            );

            CREATE VIRTUAL TABLE notes_fts USING fts5(
                note_id UNINDEXED,
                title,
                plain_text,
                tags,
                ocr_text,
                tokenize='unicode61'
            );

            CREATE TABLE workspace_databases (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                icon TEXT NOT NULL,
                color_hex TEXT NOT NULL,
                columns_json TEXT NOT NULL,
                properties_json TEXT NOT NULL,
                views_json TEXT NOT NULL,
                default_view TEXT NOT NULL,
                is_system_reminders INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );

            CREATE TABLE workspace_items (
                id TEXT PRIMARY KEY,
                database_id TEXT NOT NULL REFERENCES workspace_databases(id) ON DELETE CASCADE,
                title TEXT NOT NULL,
                notes TEXT NOT NULL DEFAULT '',
                column_id TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0,
                is_completed INTEGER NOT NULL DEFAULT 0,
                completed_at REAL,
                due_date REAL,
                has_time INTEGER NOT NULL DEFAULT 0,
                priority INTEGER NOT NULL DEFAULT 0,
                is_flagged INTEGER NOT NULL DEFAULT 0,
                tags_json TEXT NOT NULL DEFAULT '[]',
                cover_color_hex TEXT,
                subtasks_json TEXT NOT NULL DEFAULT '[]',
                property_values_json TEXT NOT NULL DEFAULT '{}',
                linked_note_id TEXT,
                linked_checklist_item_id TEXT,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );

            CREATE TABLE drawio_diagrams (
                id TEXT PRIMARY KEY,
                folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
                title TEXT NOT NULL,
                xml_content TEXT NOT NULL,
                svg_preview TEXT,
                icon TEXT NOT NULL DEFAULT 'square.on.circle',
                accent_hex TEXT NOT NULL DEFAULT '#F08705',
                is_pinned INTEGER NOT NULL DEFAULT 0,
                auto_bind_new_nodes INTEGER NOT NULL DEFAULT 1,
                sync_edges_to_links INTEGER NOT NULL DEFAULT 1,
                node_count INTEGER NOT NULL DEFAULT 1,
                edge_count INTEGER NOT NULL DEFAULT 0,
                page_count INTEGER NOT NULL DEFAULT 1,
                sort_order INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );

            CREATE TABLE drawio_node_bindings (
                diagram_id TEXT NOT NULL REFERENCES drawio_diagrams(id) ON DELETE CASCADE,
                page_id TEXT NOT NULL,
                page_name TEXT NOT NULL DEFAULT 'Page-1',
                cell_id TEXT NOT NULL,
                cell_label TEXT NOT NULL DEFAULT '',
                note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                updated_at REAL NOT NULL,
                PRIMARY KEY (diagram_id, page_id, cell_id)
            );

            PRAGMA user_version = 4;
            """)

            try execSQL(rawDB, """
            INSERT INTO folders VALUES ('\(rootFolderId.uuidString)', 'Work', NULL, 'briefcase.fill', '#007AFF', 0, NULL, \(now), \(now));
            INSERT INTO folders VALUES ('\(childFolderId.uuidString)', 'Specs', '\(rootFolderId.uuidString)', 'folder', '#E5A900', 1, NULL, \(now), \(now));
            INSERT INTO smart_folders VALUES ('\(smartFolderId.uuidString)', 'Migration Watch', 'sparkles', 'all', '[]', \(now), \(now));
            INSERT INTO drawio_diagrams VALUES ('\(diagramId.uuidString)', '\(rootFolderId.uuidString)', 'System Topology', '<mxfile></mxfile>', NULL, 'flowchart', '#F08705', 1, 0, 1, 1, 0, 1, 0, \(now), \(now));
            INSERT INTO workspace_databases VALUES ('\(workspaceDbId.uuidString)', 'Product Roadmap', 'tablecells', '#007AFF', '[]', '[]', '[]', 'board', 0, \(now), \(now));
            INSERT INTO workspace_items VALUES ('\(workspaceItemId.uuidString)', '\(workspaceDbId.uuidString)', 'Ship Study Studio', 'Native PDFKit', '\(UUID().uuidString)', 0, 0, NULL, NULL, 0, 2, 1, '["v6"]', NULL, '[]', '{}', NULL, NULL, \(now), \(now));
            INSERT INTO workspace_databases VALUES ('\(legacyReminderDbId.uuidString)', 'System Reminders', 'checklist', '#FF9500', '[]', '[]', '[]', 'reminders', 1, \(now), \(now));
            INSERT INTO workspace_items VALUES ('\(legacyReminderItemId.uuidString)', '\(legacyReminderDbId.uuidString)', 'Anti-Eng-Verify Migration', 'Check WAL', '\(UUID().uuidString)', 0, 0, NULL, \(now + 3600), 1, 1, 1, '[]', NULL, '[]', '{}', NULL, NULL, \(now), \(now));
            """)
        }

        // Insert binary BLOB notes via temporary connection before v6 upgrade using raw sqlite3 bind
        try insertLegacyNotesIntoV4(
            at: dbURL,
            folderId: childFolderId,
            unlockedNoteId: unlockedNoteId,
            unlockedDocBlob: docBlob,
            lockedNoteId: lockedNoteId,
            encryptedPayload: fakeEncryptedPayload,
            salt: fakeSalt,
            attachmentId: attachmentId,
            diagramId: diagramId,
            now: now
        )

        // Trigger v4 -> v5 -> v6+ migration!
        let migratedDB = try DatabaseManager(databaseURL: dbURL)
        XCTAssertEqual(try migratedDB.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)

        let store = AttachmentStore(baseURL: tempDir)
        let noteRepo = NoteRepository(database: migratedDB, attachmentStore: store)
        let wsRepo = WorkspaceRepository(database: migratedDB)
        let drawioRepo = DrawioRepository(database: migratedDB)

        // 1. Verify Folders & Hierarchy preserved
        let folders = try noteRepo.fetchAllFolders()
        XCTAssertTrue(folders.contains(where: { $0.id == rootFolderId && $0.name == "Work" }))
        XCTAssertTrue(folders.contains(where: { $0.id == childFolderId && $0.parentId == rootFolderId }))

        // 2. Verify Unlocked Note & Tags & Attachment & Link preserved (and privacy-redacted in NoteRepository while intact in SQLite)
        let unlocked = try XCTUnwrap(try noteRepo.fetchNote(id: unlockedNoteId))
        XCTAssertEqual(unlocked.title, "Architecture Blueprint")
        XCTAssertEqual(unlocked.tags, ["migration"])
        XCTAssertEqual(try noteRepo.fetchAttachments(for: unlockedNoteId).map(\.id), [attachmentId])
        XCTAssertTrue(try noteRepo.fetchOutgoingLinks(for: unlockedNoteId).isEmpty)
        let persistedLinkTargets = try migratedDB.perform { conn in
            try conn.query(
                "SELECT target_note_id FROM note_links WHERE source_note_id = ?;",
                params: [.uuid(unlockedNoteId)]
            ) { try $0.uuid(0) }
        }
        XCTAssertEqual(persistedLinkTargets, [lockedNoteId])

        // 3. Verify Encrypted Note payload & salt preserved byte-for-byte
        let locked = try XCTUnwrap(try noteRepo.fetchNote(id: lockedNoteId))
        XCTAssertTrue(locked.isLocked)
        let rawCrypto = try migratedDB.perform { conn in
            try conn.queryOne(
                "SELECT encrypted_payload, salt FROM notes WHERE id = ?;",
                params: [.uuid(lockedNoteId)]
            ) { ($0.blob(0), $0.blob(1)) }
        }
        XCTAssertEqual(rawCrypto?.0, fakeEncryptedPayload)
        XCTAssertEqual(rawCrypto?.1, fakeSalt)

        // 4. Verify SmartFolder & Draw.io Diagram + Binding preserved
        XCTAssertTrue(try noteRepo.fetchAllSmartFolders().contains(where: { $0.id == smartFolderId }))
        let diag = try XCTUnwrap(try drawioRepo.fetchDiagram(id: diagramId))
        XCTAssertEqual(diag.title, "System Topology")
        XCTAssertEqual(try drawioRepo.fetchBindings(forDiagram: diagramId).count, 1)

        // 5. Verify User WorkspaceDatabase preserved AND enriched with v6 columns
        let userDB = try XCTUnwrap(try wsRepo.fetchDatabase(id: workspaceDbId))
        XCTAssertEqual(userDB.title, "Product Roadmap")
        XCTAssertEqual(try wsRepo.fetchItems(databaseId: workspaceDbId).map(\.id), [workspaceItemId])

        let v6RowMeta = try migratedDB.perform { conn in
            try conn.queryOne(
                "SELECT advanced_config_json, parent_page_id FROM workspace_databases WHERE id = ?;",
                params: [.uuid(workspaceDbId)]
            ) { ($0.string(0), $0.optionalString(1)) }
        }
        XCTAssertEqual(v6RowMeta?.0, "{}")
        XCTAssertNil(v6RowMeta?.1)

        // 6. Verify v5 system-reminders migration also succeeded en route to v6
        XCTAssertNil(try wsRepo.fetchDatabase(id: legacyReminderDbId))
        let migratedTasks = try migratedDB.perform { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM note_tasks_index WHERE title LIKE '%Verify Migration%';")
        }
        XCTAssertEqual(migratedTasks, 1)

        // 7. Reopen a second time to verify migration idempotency
        let reopenedDB = try DatabaseManager(databaseURL: dbURL)
        XCTAssertEqual(try reopenedDB.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)
    }

    // MARK: - 3. Legacy v5 -> v6 Lossless Migration & Foreign-Key Cascade Verification

    func testLegacyV5DatabaseMigratesLosslesslyAndEnforcesV6ForeignKeyCascades() throws {
        let dbURL = tempDir.appendingPathComponent("legacy_v5.sqlite")
        let folderId = UUID()
        let noteId = UUID()
        let catId = UUID()
        let paraId = UUID()
        let wsDbId = UUID()
        let now = Date().timeIntervalSince1970

        try executeRawSQL(at: dbURL) { rawDB in
            try execSQL(rawDB, """
            PRAGMA journal_mode = WAL;
            PRAGMA foreign_keys = ON;
            CREATE TABLE folders (
                id TEXT PRIMARY KEY, name TEXT NOT NULL, parent_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
                icon TEXT NOT NULL DEFAULT 'folder', color_hex TEXT, sort_order INTEGER NOT NULL DEFAULT 0,
                sort_preference TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL
            );
            CREATE TABLE notes (
                id TEXT PRIMARY KEY, folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE RESTRICT,
                title TEXT NOT NULL, snippet TEXT NOT NULL, document_json BLOB, plain_text TEXT NOT NULL DEFAULT '',
                encrypted_payload BLOB, salt BLOB, is_pinned INTEGER NOT NULL DEFAULT 0, is_locked INTEGER NOT NULL DEFAULT 0,
                is_quick_note INTEGER NOT NULL DEFAULT 0, is_deleted INTEGER NOT NULL DEFAULT 0, deleted_at REAL,
                created_at REAL NOT NULL, updated_at REAL NOT NULL, tags_json TEXT NOT NULL DEFAULT '[]',
                has_checklist INTEGER NOT NULL DEFAULT 0, has_attachments INTEGER NOT NULL DEFAULT 0,
                has_tables INTEGER NOT NULL DEFAULT 0, has_sketches INTEGER NOT NULL DEFAULT 0,
                has_links INTEGER NOT NULL DEFAULT 0, has_math INTEGER NOT NULL DEFAULT 0,
                word_count INTEGER NOT NULL DEFAULT 0, character_count INTEGER NOT NULL DEFAULT 0,
                thumbnail_attachment_id TEXT, sort_order INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE smart_folders (
                id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL, match_mode TEXT NOT NULL,
                rules_json TEXT NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL
            );
            CREATE TABLE attachments (
                id TEXT PRIMARY KEY, note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                kind TEXT NOT NULL, filename TEXT NOT NULL, mime_type TEXT NOT NULL, ut_type_identifier TEXT,
                byte_size INTEGER NOT NULL, relative_path TEXT NOT NULL, ocr_text TEXT, created_at REAL NOT NULL
            );
            CREATE TABLE note_links (
                source_note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                target_note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                target_title TEXT NOT NULL, context_snippet TEXT NOT NULL DEFAULT '',
                PRIMARY KEY (source_note_id, target_note_id)
            );
            CREATE TABLE note_versions (
                id TEXT PRIMARY KEY, note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                title TEXT NOT NULL, document_json BLOB NOT NULL, plain_text TEXT NOT NULL,
                reason TEXT NOT NULL, created_at REAL NOT NULL
            );
            CREATE TABLE templates (
                id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL, description TEXT NOT NULL,
                document_json BLOB NOT NULL, is_built_in INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE metadata (key TEXT PRIMARY KEY, value BLOB NOT NULL);
            CREATE VIRTUAL TABLE notes_fts USING fts5(note_id UNINDEXED, title, plain_text, tags, ocr_text, tokenize='unicode61');
            CREATE TABLE workspace_databases (
                id TEXT PRIMARY KEY, title TEXT NOT NULL, icon TEXT NOT NULL, color_hex TEXT NOT NULL,
                columns_json TEXT NOT NULL, properties_json TEXT NOT NULL, views_json TEXT NOT NULL,
                default_view TEXT NOT NULL, is_system_reminders INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL, updated_at REAL NOT NULL,
                folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL
            );
            CREATE TABLE workspace_items (
                id TEXT PRIMARY KEY, database_id TEXT NOT NULL REFERENCES workspace_databases(id) ON DELETE CASCADE,
                title TEXT NOT NULL, notes TEXT NOT NULL DEFAULT '', column_id TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0, is_completed INTEGER NOT NULL DEFAULT 0,
                completed_at REAL, due_date REAL, has_time INTEGER NOT NULL DEFAULT 0,
                priority INTEGER NOT NULL DEFAULT 0, is_flagged INTEGER NOT NULL DEFAULT 0,
                tags_json TEXT NOT NULL DEFAULT '[]', cover_color_hex TEXT, subtasks_json TEXT NOT NULL DEFAULT '[]',
                property_values_json TEXT NOT NULL DEFAULT '{}', linked_note_id TEXT, linked_checklist_item_id TEXT,
                created_at REAL NOT NULL, updated_at REAL NOT NULL
            );
            CREATE TABLE drawio_diagrams (
                id TEXT PRIMARY KEY, folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
                title TEXT NOT NULL, xml_content TEXT NOT NULL, svg_preview TEXT,
                icon TEXT NOT NULL DEFAULT 'square.on.circle', accent_hex TEXT NOT NULL DEFAULT '#F08705',
                is_pinned INTEGER NOT NULL DEFAULT 0, auto_bind_new_nodes INTEGER NOT NULL DEFAULT 1,
                sync_edges_to_links INTEGER NOT NULL DEFAULT 1, node_count INTEGER NOT NULL DEFAULT 0,
                edge_count INTEGER NOT NULL DEFAULT 0, page_count INTEGER NOT NULL DEFAULT 1,
                sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL
            );
            CREATE TABLE drawio_node_bindings (
                diagram_id TEXT NOT NULL REFERENCES drawio_diagrams(id) ON DELETE CASCADE,
                page_id TEXT NOT NULL, page_name TEXT NOT NULL DEFAULT 'Page-1',
                cell_id TEXT NOT NULL, cell_label TEXT NOT NULL DEFAULT '',
                note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                updated_at REAL NOT NULL, PRIMARY KEY (diagram_id, page_id, cell_id)
            );
            CREATE TABLE task_categories (
                id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL DEFAULT 'sparkles',
                color_hex TEXT NOT NULL DEFAULT '#5856D6', sort_order INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL, updated_at REAL NOT NULL
            );
            CREATE TABLE note_tasks_index (
                note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                paragraph_id TEXT NOT NULL, title TEXT NOT NULL, indent_level INTEGER NOT NULL DEFAULT 0,
                is_checked INTEGER NOT NULL DEFAULT 0, completed_at REAL, due_date REAL,
                has_time INTEGER NOT NULL DEFAULT 0, priority INTEGER NOT NULL DEFAULT 0,
                is_flagged INTEGER NOT NULL DEFAULT 0,
                category_id TEXT REFERENCES task_categories(id) ON DELETE SET NULL,
                sort_order INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (note_id, paragraph_id)
            );

            INSERT INTO folders VALUES ('\(folderId.uuidString)', 'Research', NULL, 'book.closed.fill', '#AF52DE', 0, NULL, \(now), \(now));
            INSERT INTO notes VALUES ('\(noteId.uuidString)', '\(folderId.uuidString)', 'V5 Note', 'Task host', NULL, 'V5 Note', NULL, NULL, 1, 0, 0, 0, NULL, \(now), \(now), '["v5"]', 1, 0, 0, 0, 0, 0, 3, 12, NULL, 0);
            INSERT INTO task_categories VALUES ('\(catId.uuidString)', '网页端-Research', 'sparkles', '#5856D6', 0, \(now), \(now));
            INSERT INTO note_tasks_index VALUES ('\(noteId.uuidString)', '\(paraId.uuidString)', 'Read MarginNote Spec', 0, 0, NULL, NULL, 0, 2, 1, '\(catId.uuidString)', 0);
            INSERT INTO workspace_databases VALUES ('\(wsDbId.uuidString)', 'Literature DB', 'book.fill', '#AF52DE', '[]', '[]', '[]', 'table', 0, \(now), \(now), '\(folderId.uuidString)');

            PRAGMA user_version = 5;
            """)
        }

        let db = try DatabaseManager(databaseURL: dbURL)
        XCTAssertEqual(try db.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)

        // Verify v5 rows survived untouched
        try db.perform { conn in
            XCTAssertEqual(try conn.scalarInt("SELECT COUNT(*) FROM task_categories WHERE id = ?;", params: [.uuid(catId)]), 1)
            XCTAssertEqual(try conn.scalarInt("SELECT COUNT(*) FROM note_tasks_index WHERE note_id = ?;", params: [.uuid(noteId)]), 1)
            let dbFolder = try conn.queryOne("SELECT folder_id, advanced_config_json FROM workspace_databases WHERE id = ?;", params: [.uuid(wsDbId)]) {
                ($0.optionalString(0), $0.string(1))
            }
            XCTAssertEqual(dbFolder?.0, folderId.uuidString)
            XCTAssertEqual(dbFolder?.1, "{}")
        }

        // Verify v6 foreign key cascades across study_documents -> excerpts / ink / flashcards & note SET NULL
        let studyDocId = UUID()
        let parentExcerptId = UUID()
        let childExcerptId = UUID()
        let strokeId = UUID()
        let flashcardId = UUID()
        let blockPageId = UUID()
        let mindmapId = UUID()

        try db.inTransaction { conn in
            try conn.run(
                """
                INSERT INTO study_documents (id, title, file_path, format, page_count, current_page, reading_progress, paper_tone, folder_id, linked_mindmap_id, linked_note_id, metadata_json, created_at, updated_at)
                VALUES (?, 'Attention Is All You Need', '/tmp/paper.pdf', 'pdf', 15, 2, 0.2, 'paper', ?, ?, ?, '{}', ?, ?);
                """,
                params: [.uuid(studyDocId), .uuid(folderId), .text(mindmapId.uuidString), .uuid(noteId), .double(now), .double(now)]
            )
            try conn.run(
                """
                INSERT INTO study_excerpts (id, document_id, parent_id, kind, page_index, rect_json, chapter_id, quote_text, card_title, comment_text, color_hex, tags_json, snapshot_image_path, sort_order, is_collapsed, linked_note_id, linked_mindmap_node_id, created_at, updated_at)
                VALUES (?, ?, NULL, 'text', 2, NULL, NULL, 'Scaled Dot-Product Attention', 'Core Attention', '', '#FFD60A', '[]', NULL, 0, 0, ?, NULL, ?, ?);
                """,
                params: [.uuid(parentExcerptId), .uuid(studyDocId), .uuid(noteId), .double(now), .double(now)]
            )
            try conn.run(
                """
                INSERT INTO study_excerpts (id, document_id, parent_id, kind, page_index, rect_json, chapter_id, quote_text, card_title, comment_text, color_hex, tags_json, snapshot_image_path, sort_order, is_collapsed, linked_note_id, linked_mindmap_node_id, created_at, updated_at)
                VALUES (?, ?, ?, 'text', 3, NULL, NULL, 'Multi-Head Attention', 'MHA', '', '#34C759', '[]', NULL, 1, 0, NULL, NULL, ?, ?);
                """,
                params: [.uuid(childExcerptId), .uuid(studyDocId), .uuid(parentExcerptId), .double(now), .double(now)]
            )
            try conn.run(
                """
                INSERT INTO study_ink_strokes (id, document_id, page_index, tool, color_hex, line_width, opacity, points_json, created_at)
                VALUES (?, ?, 2, 'pen', '#FF3B30', 2.5, 1.0, '[]', ?);
                """,
                params: [.uuid(strokeId), .uuid(studyDocId), .double(now)]
            )
            try conn.run(
                """
                INSERT INTO study_flashcards (id, document_id, excerpt_id, front, back, cloze_source, deck_name, state, stability, difficulty, elapsed_days, scheduled_days, reps, lapses, due_at, last_review_at, created_at, updated_at)
                VALUES (?, ?, ?, 'What scales QK^T?', '1/sqrt(d_k)', NULL, 'Transformers', 'new', 0, 5.0, 0, 0, 0, 0, ?, NULL, ?, ?);
                """,
                params: [.uuid(flashcardId), .uuid(studyDocId), .uuid(parentExcerptId), .double(now), .double(now), .double(now)]
            )
            try conn.run(
                """
                INSERT INTO block_pages (id, parent_page_id, folder_id, title, icon, cover_style, is_favorite, is_template, is_full_width, is_deleted, blocks_json, properties_json, linked_note_id, sort_order, created_at, updated_at)
                VALUES (?, NULL, ?, 'Transformer Wiki', 'sparkles', 'paper', 1, 0, 0, 0, '[]', '{}', ?, 0, ?, ?);
                """,
                params: [.uuid(blockPageId), .uuid(folderId), .uuid(noteId), .double(now), .double(now)]
            )
            try conn.run(
                """
                INSERT INTO mindmap_documents (id, title, icon, folder_id, structure_raw, theme_id, root_node_id, nodes_json, annotations_json, linked_study_doc_id, linked_note_id, is_favorite, node_count, created_at, updated_at)
                VALUES (?, 'Attention Map', 'arrow.triangle.branch', ?, 'mindMap', 'classicPaper', 'root-1', '[]', '{}', ?, ?, 1, 5, ?, ?);
                """,
                params: [.uuid(mindmapId), .uuid(folderId), .uuid(studyDocId), .uuid(noteId), .double(now), .double(now)]
            )
        }

        // Deleting parent excerpt sets child excerpt's parent_id and flashcard's excerpt_id to NULL without deleting them
        try db.inTransaction { conn in
            try conn.run("DELETE FROM study_excerpts WHERE id = ?;", params: [.uuid(parentExcerptId)])
            let childParent = try XCTUnwrap(
                try conn.queryOne("SELECT parent_id FROM study_excerpts WHERE id = ?;", params: [.uuid(childExcerptId)]) { $0.optionalString(0) }
            )
            XCTAssertNil(childParent)

            let cardExcerpt = try XCTUnwrap(
                try conn.queryOne("SELECT excerpt_id FROM study_flashcards WHERE id = ?;", params: [.uuid(flashcardId)]) { $0.optionalString(0) }
            )
            XCTAssertNil(cardExcerpt)
        }

        // Deleting study_document cascades excerpts, ink strokes, and flashcards, and sets mindmap_documents.linked_study_doc_id = NULL
        try db.inTransaction { conn in
            try conn.run("DELETE FROM study_documents WHERE id = ?;", params: [.uuid(studyDocId)])
            XCTAssertEqual(try conn.scalarInt("SELECT COUNT(*) FROM study_excerpts WHERE document_id = ?;", params: [.uuid(studyDocId)]), 0)
            XCTAssertEqual(try conn.scalarInt("SELECT COUNT(*) FROM study_ink_strokes WHERE document_id = ?;", params: [.uuid(studyDocId)]), 0)
            XCTAssertEqual(try conn.scalarInt("SELECT COUNT(*) FROM study_flashcards WHERE document_id = ?;", params: [.uuid(studyDocId)]), 0)

            let mapLinkedDoc = try XCTUnwrap(
                try conn.queryOne("SELECT linked_study_doc_id FROM mindmap_documents WHERE id = ?;", params: [.uuid(mindmapId)]) { $0.optionalString(0) }
            )
            XCTAssertNil(mapLinkedDoc)
        }

        // Deleting note sets block_pages.linked_note_id & mindmap_documents.linked_note_id = NULL
        try db.inTransaction { conn in
            try conn.run("DELETE FROM notes WHERE id = ?;", params: [.uuid(noteId)])
            let pageLinkedNote = try XCTUnwrap(
                try conn.queryOne("SELECT linked_note_id FROM block_pages WHERE id = ?;", params: [.uuid(blockPageId)]) { $0.optionalString(0) }
            )
            XCTAssertNil(pageLinkedNote)
        }
    }

    // MARK: - 4. CrossLinkRepository Idempotency, Bidirectional Lookup & URI Tests

    func testCrossLinkRepositoryIdempotencyBidirectionalQueriesAndSelfLoopGuard() throws {
        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("cross_links.sqlite"))
        let crossRepo = CrossLinkRepository(database: db)

        let noteId = UUID()
        let studyDocId = UUID()
        let excerptId = UUID()
        let pageId = UUID()
        let mapId = UUID()

        // 1. Exact self-loop must throw
        XCTAssertThrowsError(
            try crossRepo.link(sourceKind: .note, sourceId: noteId, targetKind: .note, targetId: noteId)
        ) { error in
            guard case CrossLinkRepositoryError.selfReferenceNotAllowed = error else {
                XCTFail("Expected selfReferenceNotAllowed, got \(error)")
                return
            }
        }

        // 2. Intra-document distinct sub-anchors ARE allowed (e.g., Block A -> Block B inside the same BlockPage)
        let intraPage = try crossRepo.link(
            sourceKind: .blockPage,
            sourceId: pageId,
            sourceSubId: "block-intro",
            targetKind: .blockPage,
            targetId: pageId,
            targetSubId: "block-conclusion",
            relation: .reference
        )
        XCTAssertEqual(intraPage.sourceSubId, "block-intro")
        XCTAssertEqual(intraPage.targetSubId, "block-conclusion")

        // 3. Idempotent creation across Note <-> StudyExcerpt <-> MindMap <-> BlockPage
        let firstEdge = try crossRepo.link(
            sourceKind: .mindMapNode,
            sourceId: mapId,
            sourceSubId: "topic-42",
            targetKind: .studyExcerpt,
            targetId: excerptId,
            targetSubId: "page:7",
            relation: .excerptSource
        )
        let duplicateEdge = try crossRepo.link(
            sourceKind: .mindMapNode,
            sourceId: mapId,
            sourceSubId: "topic-42",
            targetKind: .studyExcerpt,
            targetId: excerptId,
            targetSubId: "page:7",
            relation: .excerptSource
        )
        XCTAssertEqual(firstEdge.id, duplicateEdge.id)

        let pageToStudy = try crossRepo.link(
            from: CrossLinkEndpoint(kind: .blockPage, id: pageId, subId: "embed-1"),
            to: CrossLinkEndpoint(kind: .studyDocument, id: studyDocId),
            relation: .embed
        )
        let studyToNote = try crossRepo.link(
            sourceKind: .studyExcerpt,
            sourceId: excerptId,
            targetKind: .note,
            targetId: noteId,
            relation: .derivedFrom
        )
        XCTAssertNotEqual(pageToStudy.id, studyToNote.id)

        // 4. Bidirectional queries on `excerptId` (has 1 incoming from MindMapNode + 1 outgoing to Note)
        let excerptAll = try crossRepo.links(for: .studyExcerpt, id: excerptId)
        XCTAssertEqual(excerptAll.count, 2)
        XCTAssertEqual(try crossRepo.incomingLinks(to: .studyExcerpt, id: excerptId).map(\.id), [firstEdge.id])
        XCTAssertEqual(try crossRepo.outgoingLinks(from: .studyExcerpt, id: excerptId).map(\.id), [studyToNote.id])

        let excerptCounterparts = try crossRepo.relatedEntities(for: .studyExcerpt, id: excerptId)
        XCTAssertEqual(Set(excerptCounterparts.map(\.kind)), Set([.mindMapNode, .note]))

        // 5. Sub-anchor scoped query
        let subFiltered = try crossRepo.links(for: .mindMapNode, id: mapId, subId: "topic-42")
        XCTAssertEqual(subFiltered.map(\.id), [firstEdge.id])
        XCTAssertTrue(try crossRepo.links(for: .mindMapNode, id: mapId, subId: "topic-999").isEmpty)

        // 6. `aexus://` URI round-trip & alias parsing
        let uri = AexusEntityURI(kind: .studyExcerpt, entityId: excerptId, subId: "page-7", pageIndex: 6, title: "Transformer Attention")
        let encoded = uri.urlString
        XCTAssertTrue(encoded.hasPrefix("aexus://studyExcerpt/"))
        let decoded = try XCTUnwrap(AexusEntityURI.parse(encoded))
        XCTAssertEqual(decoded, uri)

        let aliasDecoded = try XCTUnwrap(
            AexusEntityURI.parse("aexus://mind_map/\(mapId.uuidString)?node=topic-42&page=2")
        )
        XCTAssertEqual(aliasDecoded.kind, .mindMap)
        XCTAssertEqual(aliasDecoded.entityId, mapId)
        XCTAssertEqual(aliasDecoded.subId, "topic-42")
        XCTAssertEqual(aliasDecoded.pageIndex, 2)
    }

    // MARK: - 5. Atomic Sync, Redacted Provenance Resolution & Orphan Pruning

    func testCrossLinkReplaceOutgoingResolvedBacklinksPrivacyAndOrphanPruning() throws {
        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("cross_privacy.sqlite"))
        let store = AttachmentStore(baseURL: tempDir)
        let noteRepo = NoteRepository(database: db, attachmentStore: store)
        let crossRepo = CrossLinkRepository(database: db)

        let folder = try noteRepo.defaultNotesFolder()
        let openNote = try noteRepo.createNote(inFolder: folder.id, document: .fromPlainText("Open Research Note\nKey findings"))
        let secretNote = try noteRepo.createNote(inFolder: folder.id, document: .fromPlainText("Top Secret Salary\nConfidential"))
        try db.perform { conn in
            try conn.run(
                "UPDATE notes SET is_locked = 1, snippet = '' WHERE id = ?;",
                params: [.uuid(secretNote.id)]
            )
        }

        let pageId = UUID()
        let mapId = UUID()
        let ghostDocId = UUID()
        let now = Date().timeIntervalSince1970

        try db.inTransaction { conn in
            try conn.run(
                """
                INSERT INTO block_pages (id, parent_page_id, folder_id, title, icon, cover_style, is_favorite, is_template, is_full_width, is_deleted, blocks_json, properties_json, linked_note_id, sort_order, created_at, updated_at)
                VALUES (?, NULL, ?, 'Q4 Strategy Page', 'sparkles', NULL, 0, 0, 0, 0, '[]', '{}', NULL, 0, ?, ?);
                """,
                params: [.uuid(pageId), .uuid(folder.id), .double(now), .double(now)]
            )
            try conn.run(
                """
                INSERT INTO mindmap_documents (id, title, icon, folder_id, structure_raw, theme_id, root_node_id, nodes_json, annotations_json, linked_study_doc_id, linked_note_id, is_favorite, node_count, created_at, updated_at)
                VALUES (?, 'Architecture MindMap', 'arrow.triangle.branch', ?, 'logicChart', 'classicPaper', 'root', '[]', '{}', NULL, NULL, 0, 12, ?, ?);
                """,
                params: [.uuid(mapId), .uuid(folder.id), .double(now), .double(now)]
            )
        }

        // 1. Atomic replaceOutgoingLinks preserves kept link IDs and removes stale targets
        let initialSync = try crossRepo.replaceOutgoingLinks(
            sourceKind: .blockPage,
            sourceId: pageId,
            targets: [
                CrossLinkEndpoint(kind: .note, id: openNote.id),
                CrossLinkEndpoint(kind: .note, id: secretNote.id)
            ]
        )
        XCTAssertEqual(initialSync.count, 2)
        let keptOpenEdgeId = try XCTUnwrap(initialSync.first(where: { $0.targetId == openNote.id })?.id)

        let secondSync = try crossRepo.replaceOutgoingLinks(
            sourceKind: .blockPage,
            sourceId: pageId,
            targets: [
                CrossLinkEndpoint(kind: .note, id: openNote.id),
                CrossLinkEndpoint(kind: .note, id: secretNote.id),
                CrossLinkEndpoint(kind: .mindMap, id: mapId)
            ]
        )
        XCTAssertEqual(secondSync.count, 3)
        XCTAssertEqual(secondSync.first(where: { $0.targetId == openNote.id })?.id, keptOpenEdgeId)

        // 2. Privacy check: locked note title MUST be redacted when locked, and shown when unlocked
        let redactedSummaries = try crossRepo.resolvedBacklinks(for: .blockPage, id: pageId, unlockedNoteIds: [])
        let lockedSummary = try XCTUnwrap(redactedSummaries.first(where: { $0.counterpart.entityId == secretNote.id }))
        XCTAssertTrue(lockedSummary.isRedactedLocked)
        XCTAssertEqual(lockedSummary.title, "Locked Note")
        XCTAssertFalse(lockedSummary.title.contains("Secret"))

        let unlockedSummaries = try crossRepo.resolvedBacklinks(
            for: .blockPage,
            id: pageId,
            unlockedNoteIds: [secretNote.id]
        )
        let revealedSummary = try XCTUnwrap(unlockedSummaries.first(where: { $0.counterpart.entityId == secretNote.id }))
        XCTAssertFalse(revealedSummary.isRedactedLocked)
        XCTAssertEqual(revealedSummary.title, "Top Secret Salary")

        // 3. Orphan pruning removes links to non-existent study_documents while keeping valid links
        _ = try crossRepo.link(sourceKind: .blockPage, sourceId: pageId, targetKind: .studyDocument, targetId: ghostDocId)
        XCTAssertEqual(try crossRepo.outgoingLinks(from: .blockPage, id: pageId).count, 4)

        let pruned = try crossRepo.pruneOrphanedLinks()
        XCTAssertEqual(pruned, 1)
        XCTAssertEqual(try crossRepo.outgoingLinks(from: .blockPage, id: pageId).count, 3)

        // 4. Cascade delete for entity removes all incoming & outgoing links
        let removedCount = try crossRepo.deleteLinksForEntity(kind: .blockPage, id: pageId)
        XCTAssertEqual(removedCount, 3)
        XCTAssertTrue(try crossRepo.links(for: .blockPage, id: pageId).isEmpty)
    }

    // MARK: - 6. Full Schema v6 BackupManager Export & Restore Round-Trip

    func testBackupManagerV6ExportAndRestorePreservesAllStudiosAndCrossLinks() throws {
        let srcDir = tempDir.appendingPathComponent("src-v6", isDirectory: true)
        let dstDir = tempDir.appendingPathComponent("dst-v6", isDirectory: true)
        let backupURL = tempDir.appendingPathComponent("FullSuiteV6.aexusbackup", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)

        let srcDB = try DatabaseManager(databaseURL: srcDir.appendingPathComponent("notes.sqlite"))
        let srcNoteRepo = NoteRepository(database: srcDB, attachmentStore: AttachmentStore(baseURL: srcDir))
        let srcStudyRepo = StudyRepository(database: srcDB)
        let srcPageRepo = BlockPageRepository(database: srcDB)
        let srcWsRepo = WorkspaceRepository(database: srcDB)
        let srcMapRepo = MindMapRepository(database: srcDB)
        let srcCrossRepo = CrossLinkRepository(database: srcDB)

        let folder = try srcNoteRepo.defaultNotesFolder()
        let note = try srcNoteRepo.createNote(inFolder: folder.id, document: .fromPlainText("Unified Provenance Note\nBody"))

        // 1. Study Studio entities (Document + Parent/Child Excerpts + Ink Stroke + Flashcard)
        let studyDoc = try srcStudyRepo.saveDocument(
            StudyDocument(
                title: "MarginNote Native Spec",
                filePath: "/tmp/spec.pdf",
                format: .pdf,
                pageCount: 24,
                currentPage: 5,
                readingProgress: 0.25,
                paperTone: .sepia,
                folderId: folder.id,
                linkedNoteId: note.id
            )
        )
        let rootExcerpt = try srcStudyRepo.saveExcerpt(
            StudyExcerpt(
                documentId: studyDoc.id,
                pageIndex: 5,
                rect: StudyNormalizedRect(x: 0.1, y: 0.2, width: 0.6, height: 0.08),
                quoteText: "Normalized coordinates survive Retina scaling.",
                cardTitle: "Coordinate Invariant",
                colorHex: "#FFD60A",
                tags: ["pdf", "geometry"],
                linkedNoteId: note.id
            )
        )
        let childExcerpt = try srcStudyRepo.saveExcerpt(
            StudyExcerpt(
                documentId: studyDoc.id,
                parentId: rootExcerpt.id,
                pageIndex: 6,
                quoteText: "FSRS v4 power-law forgetting curve.",
                cardTitle: "Spaced Repetition"
            )
        )
        try srcStudyRepo.saveInkStrokesBatch([
            StudyInkStroke(
                documentId: studyDoc.id,
                pageIndex: 5,
                tool: .pen,
                colorHex: "#FF3B30",
                points: [StudyInkPoint(x: 0.15, y: 0.22, pressure: 0.8), StudyInkPoint(x: 0.45, y: 0.25, pressure: 0.6)]
            )
        ])
        try srcStudyRepo.saveFlashcardsBatch([
            StudyFlashcard(
                documentId: studyDoc.id,
                excerptId: rootExcerpt.id,
                front: "What range does StudyNormalizedRect use?",
                back: "[0, 1] unit square",
                deckName: "Architecture",
                state: .review,
                stability: 8.5,
                difficulty: 4.2,
                reps: 3
            )
        ])

        // 2. Block Workspace (Parent & Child BlockPages + DatabaseV2 AdvancedConfig)
        let rootPage = try srcPageRepo.createPage(
            title: "Workspace Hub",
            folderId: folder.id,
            blocks: [.heading1("Overview"), .studyExcerptEmbed(excerptId: rootExcerpt.id, quote: "Coordinate Invariant")]
        )
        let childPage = try srcPageRepo.createPage(title: "Nested Subpage", parentPageId: rootPage.id, folderId: folder.id)
        let wsDB = try srcWsRepo.saveDatabase(
            WorkspaceDatabase(title: "Engineering Matrix", folderId: folder.id, defaultViewType: .table)
        )
        try srcWsRepo.saveAdvancedConfig(
            DatabaseAdvancedConfig(
                activeViewType: .timeline,
                formulas: [FormulaPropertySpec(name: "Score", expression: "42")]
            ),
            forDatabase: wsDB.id
        )

        // 3. MindMap Studio workbook & CrossLinks
        var mapDoc = try srcMapRepo.createDocument(
            title: "XMind Knowledge Synthesis",
            folderId: folder.id,
            structure: .logicChart,
            themeId: "midnightNeon"
        )
        _ = mapDoc.addChildTopic(to: mapDoc.rootNodeId, title: "Study Excerpt Node", linkedStudyExcerptId: rootExcerpt.id)
        mapDoc.linkedStudyDocId = studyDoc.id
        mapDoc.linkedNoteId = note.id
        mapDoc = try srcMapRepo.saveDocument(mapDoc)

        _ = try srcCrossRepo.link(sourceKind: .blockPage, sourceId: rootPage.id, targetKind: .studyExcerpt, targetId: rootExcerpt.id, relation: .embed)
        _ = try srcCrossRepo.link(sourceKind: .mindMap, sourceId: mapDoc.id, targetKind: .note, targetId: note.id, relation: .compiledTo)

        // Export & Restore into clean destination database
        let backupManager = BackupManager()
        try backupManager.exportBackup(from: srcNoteRepo, to: backupURL)

        let dstDB = try DatabaseManager(databaseURL: dstDir.appendingPathComponent("restored.sqlite"))
        let dstNoteRepo = NoteRepository(database: dstDB, attachmentStore: AttachmentStore(baseURL: dstDir))
        try backupManager.restoreBackup(from: backupURL, into: dstNoteRepo)

        let dstStudyRepo = StudyRepository(database: dstDB)
        let dstPageRepo = BlockPageRepository(database: dstDB)
        let dstWsRepo = WorkspaceRepository(database: dstDB)
        let dstMapRepo = MindMapRepository(database: dstDB)
        let dstCrossRepo = CrossLinkRepository(database: dstDB)

        XCTAssertEqual(try dstStudyRepo.fetchDocument(id: studyDoc.id)?.paperTone, .sepia)
        let restoredExcerpts = try dstStudyRepo.fetchExcerpts(documentId: studyDoc.id)
        XCTAssertEqual(restoredExcerpts.count, 2)
        XCTAssertEqual(restoredExcerpts.first(where: { $0.id == childExcerpt.id })?.parentId, rootExcerpt.id)
        XCTAssertEqual(try dstStudyRepo.fetchInkStrokes(documentId: studyDoc.id).count, 1)
        XCTAssertEqual(try dstStudyRepo.fetchAllFlashcards().first?.stability, 8.5)

        XCTAssertEqual(try dstPageRepo.fetchPage(id: childPage.id)?.parentPageId, rootPage.id)
        XCTAssertEqual(try dstWsRepo.fetchAdvancedConfig(databaseId: wsDB.id).activeViewType, .timeline)
        XCTAssertEqual(try dstMapRepo.fetchDocument(id: mapDoc.id)?.nodeCount, 2)
        XCTAssertEqual(try dstCrossRepo.fetchAllLinks().count, 2)
    }

    // MARK: - Private Raw SQLite Helpers

    private func fetchTableNames(in db: DatabaseManager) throws -> Set<String> {
        try db.perform { conn in
            let names = try conn.query("SELECT name FROM sqlite_master WHERE type = 'table';") { $0.string(0) }
            return Set(names)
        }
    }

    private func fetchColumnNames(table: String, in db: DatabaseManager) throws -> Set<String> {
        try db.perform { conn in
            let cols = try conn.query("PRAGMA table_info(\(table));") { $0.string(1) }
            return Set(cols)
        }
    }

    private func executeRawSQL(at url: URL, _ body: (OpaquePointer) throws -> Void) throws {
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard rc == SQLITE_OK, let rawDB = handle else {
            if let handle { sqlite3_close(handle) }
            XCTFail("Failed to open raw SQLite DB at \(url.path)")
            return
        }
        defer { sqlite3_close(rawDB) }
        try body(rawDB)
    }

    private func execSQL(_ db: OpaquePointer, _ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite error \(rc)"
            if let errMsg { sqlite3_free(errMsg) }
            throw DatabaseError.executionFailed(msg)
        }
    }

    private func insertLegacyNotesIntoV4(
        at url: URL,
        folderId: UUID,
        unlockedNoteId: UUID,
        unlockedDocBlob: Data,
        lockedNoteId: UUID,
        encryptedPayload: Data,
        salt: Data,
        attachmentId: UUID,
        diagramId: UUID,
        now: Double
    ) throws {
        try executeRawSQL(at: url) { rawDB in
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

            // Unlocked note
            var stmt1: OpaquePointer?
            let sql1 = """
            INSERT INTO notes VALUES (
                ?, ?, 'Architecture Blueprint', 'Migrating v4 to v6 cleanly #migration',
                ?, 'Architecture Blueprint\nMigrating v4 to v6 cleanly #migration',
                NULL, NULL, 1, 0, 0, 0, NULL, ?, ?, '["migration"]',
                0, 1, 0, 0, 1, 0, 7, 58, ?, 0
            );
            """
            XCTAssertEqual(sqlite3_prepare_v2(rawDB, sql1, -1, &stmt1, nil), SQLITE_OK)
            sqlite3_bind_text(stmt1, 1, unlockedNoteId.uuidString, -1, transient)
            sqlite3_bind_text(stmt1, 2, folderId.uuidString, -1, transient)
            _ = unlockedDocBlob.withUnsafeBytes { buf in
                sqlite3_bind_blob(stmt1, 3, buf.baseAddress, Int32(unlockedDocBlob.count), transient)
            }
            sqlite3_bind_double(stmt1, 4, now)
            sqlite3_bind_double(stmt1, 5, now)
            sqlite3_bind_text(stmt1, 6, attachmentId.uuidString, -1, transient)
            XCTAssertEqual(sqlite3_step(stmt1), SQLITE_DONE)
            sqlite3_finalize(stmt1)

            // Locked note
            var stmt2: OpaquePointer?
            let sql2 = """
            INSERT INTO notes VALUES (
                ?, ?, 'Locked Vault', '',
                NULL, '',
                ?, ?, 0, 1, 0, 0, NULL, ?, ?, '[]',
                0, 0, 0, 0, 0, 0, 0, 0, NULL, 1
            );
            """
            XCTAssertEqual(sqlite3_prepare_v2(rawDB, sql2, -1, &stmt2, nil), SQLITE_OK)
            sqlite3_bind_text(stmt2, 1, lockedNoteId.uuidString, -1, transient)
            sqlite3_bind_text(stmt2, 2, folderId.uuidString, -1, transient)
            _ = encryptedPayload.withUnsafeBytes { buf in
                sqlite3_bind_blob(stmt2, 3, buf.baseAddress, Int32(encryptedPayload.count), transient)
            }
            _ = salt.withUnsafeBytes { buf in
                sqlite3_bind_blob(stmt2, 4, buf.baseAddress, Int32(salt.count), transient)
            }
            sqlite3_bind_double(stmt2, 5, now)
            sqlite3_bind_double(stmt2, 6, now)
            XCTAssertEqual(sqlite3_step(stmt2), SQLITE_DONE)
            sqlite3_finalize(stmt2)

            try execSQL(rawDB, """
            INSERT INTO attachments VALUES ('\(attachmentId.uuidString)', '\(unlockedNoteId.uuidString)', 'image', 'arch.png', 'image/png', 'public.png', 128, 'attachments/arch.png', 'System Diagram OCR', \(now));
            INSERT INTO note_links VALUES ('\(unlockedNoteId.uuidString)', '\(lockedNoteId.uuidString)', 'Locked Vault', 'See [[Locked Vault]]');
            INSERT INTO drawio_node_bindings VALUES ('\(diagramId.uuidString)', 'page-1', 'Page-1', 'cell-2', 'Architecture Blueprint', '\(unlockedNoteId.uuidString)', \(now));
            INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES ('\(unlockedNoteId.uuidString)', 'Architecture Blueprint', 'Migrating v4 to v6 cleanly', 'migration', 'System Diagram OCR');
            """)
        }
    }
}
