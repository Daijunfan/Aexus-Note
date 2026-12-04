import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Errors thrown by the SQLite storage layer.
public enum DatabaseError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case executionFailed(String)
    case invalidData(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open SQLite database: \(msg)"
        case .prepareFailed(let msg): return "Failed to prepare SQLite statement: \(msg)"
        case .stepFailed(let msg): return "Failed to execute SQLite statement: \(msg)"
        case .executionFailed(let msg): return "SQLite execution failed: \(msg)"
        case .invalidData(let msg): return "Invalid database data: \(msg)"
        }
    }
}

/// Bound parameter value for SQLite prepared statements.
public enum SQLiteValue: Sendable {
    case null
    case text(String)
    case int(Int64)
    case double(Double)
    case blob(Data)

    public static func bool(_ value: Bool) -> SQLiteValue {
        .int(value ? 1 : 0)
    }

    public static func date(_ value: Date) -> SQLiteValue {
        .double(value.timeIntervalSince1970)
    }

    public static func optionalDate(_ value: Date?) -> SQLiteValue {
        value.map { .double($0.timeIntervalSince1970) } ?? .null
    }

    public static func optionalText(_ value: String?) -> SQLiteValue {
        value.map { .text($0) } ?? .null
    }

    public static func optionalBlob(_ value: Data?) -> SQLiteValue {
        value.map { .blob($0) } ?? .null
    }

    public static func uuid(_ value: UUID) -> SQLiteValue {
        .text(value.uuidString)
    }

    public static func optionalUUID(_ value: UUID?) -> SQLiteValue {
        value.map { .text($0.uuidString) } ?? .null
    }
}

/// Read-only cursor wrapper around a single `sqlite3_stmt` row.
public struct SQLiteRow {
    private let statement: OpaquePointer

    fileprivate init(statement: OpaquePointer) {
        self.statement = statement
    }

    public func isNull(_ column: Int32) -> Bool {
        sqlite3_column_type(statement, column) == SQLITE_NULL
    }

    public func string(_ column: Int32) -> String {
        guard let cString = sqlite3_column_text(statement, column) else { return "" }
        let length = Int(sqlite3_column_bytes(statement, column))
        guard length > 0 else { return "" }
        return String(decoding: UnsafeBufferPointer(start: cString, count: length), as: UTF8.self)
    }

    public func optionalString(_ column: Int32) -> String? {
        guard !isNull(column), let cString = sqlite3_column_text(statement, column) else { return nil }
        let length = Int(sqlite3_column_bytes(statement, column))
        guard length > 0 else { return "" }
        return String(decoding: UnsafeBufferPointer(start: cString, count: length), as: UTF8.self)
    }

    public func int(_ column: Int32) -> Int {
        Int(sqlite3_column_int64(statement, column))
    }

    public func int64(_ column: Int32) -> Int64 {
        sqlite3_column_int64(statement, column)
    }

    public func bool(_ column: Int32) -> Bool {
        sqlite3_column_int64(statement, column) != 0
    }

    public func double(_ column: Int32) -> Double {
        sqlite3_column_double(statement, column)
    }

    public func date(_ column: Int32) -> Date {
        Date(timeIntervalSince1970: sqlite3_column_double(statement, column))
    }

    public func optionalDate(_ column: Int32) -> Date? {
        isNull(column) ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, column))
    }

    public func blob(_ column: Int32) -> Data? {
        guard !isNull(column) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, column))
        if count == 0 {
            return Data()
        }
        guard let pointer = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: pointer, count: count)
    }

    public func uuid(_ column: Int32) throws -> UUID {
        let raw = string(column)
        guard let parsed = UUID(uuidString: raw) else {
            throw DatabaseError.invalidData("Invalid UUID at column \(column): \(raw)")
        }
        return parsed
    }

    public func optionalUUID(_ column: Int32) -> UUID? {
        optionalString(column).flatMap { UUID(uuidString: $0) }
    }
}

/// A connection valid only within its synchronous writer or read-lease closure.
/// Neither this wrapper nor SQLiteRow values may escape that scope or change threads.
public struct DatabaseConnection {
    private let db: OpaquePointer
    private let statementCache: SQLiteStatementCache

    init(db: OpaquePointer, statementCache: SQLiteStatementCache) {
        self.db = db
        self.statementCache = statementCache
    }

    var cachedStatementCount: Int { statementCache.count }
    var statementRecencyCount: Int { statementCache.recencyCount }
    var statementCacheCapacity: Int { statementCache.capacity }
    var cachedStatementSQLs: [String] { statementCache.cachedSQLs }
    var isInTransaction: Bool { sqlite3_get_autocommit(db) == 0 }

    public func execute(_ sql: String) throws {
        let isTransactionControl = sql == "BEGIN IMMEDIATE;" || sql == "BEGIN DEFERRED;"
            || sql == "COMMIT;" || sql == "ROLLBACK;"
        if !isTransactionControl { statementCache.invalidateAll() }
        try executeSQL(sql)
    }

    /// Joins an existing snapshot; only the scope opening it commits or rolls back.
    func withReadTransaction<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        if isInTransaction { return try work(self) }
        try executeSQL("BEGIN DEFERRED;")
        do {
            let value = try work(self)
            try executeSQL("COMMIT;")
            return value
        } catch {
            try? executeSQL("ROLLBACK;")
            throw error
        }
    }

    private func executeSQL(_ sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errorMessage)
        if rc != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? currentErrorMessage()
            if let errorMessage { sqlite3_free(errorMessage) }
            throw DatabaseError.executionFailed(message)
        }
    }

    @discardableResult
    public func run(_ sql: String, params: [SQLiteValue] = []) throws -> Int {
        let statement = try prepare(sql, params: params)
        defer { statementCache.checkin(statement) }
        let rc = sqlite3_step(statement.pointer)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw DatabaseError.stepFailed(currentErrorMessage())
        }
        return Int(sqlite3_changes(db))
    }

    public func query<T>(_ sql: String, params: [SQLiteValue] = [], map: (SQLiteRow) throws -> T) throws -> [T] {
        let statement = try prepare(sql, params: params)
        defer { statementCache.checkin(statement) }
        var results: [T] = []
        while true {
            let rc = sqlite3_step(statement.pointer)
            if rc == SQLITE_ROW {
                results.append(try map(SQLiteRow(statement: statement.pointer)))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw DatabaseError.stepFailed(currentErrorMessage())
            }
        }
        return results
    }

    /// Visits borrowed rows until exhaustion or until visit returns false.
    /// False stops after the current row without another SQLite step.
    func visitRows(
        _ sql: String,
        params: [SQLiteValue] = [],
        visit: (SQLiteRow) throws -> Bool
    ) throws {
        let statement = try prepare(sql, params: params)
        defer { statementCache.checkin(statement) }
        while true {
            let result = sqlite3_step(statement.pointer)
            if result == SQLITE_ROW {
                guard try visit(SQLiteRow(statement: statement.pointer)) else { return }
            } else if result == SQLITE_DONE {
                return
            } else {
                throw DatabaseError.stepFailed(currentErrorMessage())
            }
        }
    }

    public func queryOne<T>(_ sql: String, params: [SQLiteValue] = [], map: (SQLiteRow) throws -> T) throws -> T? {
        let statement = try prepare(sql, params: params)
        defer { statementCache.checkin(statement) }
        let rc = sqlite3_step(statement.pointer)
        if rc == SQLITE_ROW {
            return try map(SQLiteRow(statement: statement.pointer))
        } else if rc == SQLITE_DONE {
            return nil
        } else {
            throw DatabaseError.stepFailed(currentErrorMessage())
        }
    }

    public func scalarInt(_ sql: String, params: [SQLiteValue] = []) throws -> Int {
        try queryOne(sql, params: params) { $0.int(0) } ?? 0
    }

    private func prepare(_ sql: String, params: [SQLiteValue]) throws -> SQLiteStatementCache.Statement {
        let statement = try statementCache.checkout(sql, on: db)
        for (offset, value) in params.enumerated() {
            let index = Int32(offset + 1)
            let bindRC = bind(value, at: index, in: statement.pointer)
            if bindRC != SQLITE_OK {
                let message = currentErrorMessage()
                statementCache.checkin(statement)
                throw DatabaseError.prepareFailed("Bind failed at parameter \(index): \(message)")
            }
        }
        return statement
    }

    private func bind(_ value: SQLiteValue, at index: Int32, in statement: OpaquePointer) -> Int32 {
        switch value {
        case .null:
            return sqlite3_bind_null(statement, index)
        case .text(let string):
            return sqlite3_bind_text(statement, index, string, -1, SQLITE_TRANSIENT)
        case .int(let number):
            return sqlite3_bind_int64(statement, index, number)
        case .double(let number):
            return sqlite3_bind_double(statement, index, number)
        case .blob(let data):
            if data.isEmpty {
                var emptyByte: UInt8 = 0
                return sqlite3_bind_blob(statement, index, &emptyByte, 0, SQLITE_TRANSIENT)
            }
            return data.withUnsafeBytes { rawBuffer in
                sqlite3_bind_blob(statement, index, rawBuffer.baseAddress, Int32(data.count), SQLITE_TRANSIENT)
            }
        }
    }

    private func currentErrorMessage() -> String {
        sqlite3_errmsg(db).map { String(cString: $0) } ?? "Unknown SQLite error"
    }
}

/// Thread-safe SQLite3 manager with WAL mode, foreign keys, and FTS5 indexing.
public final class DatabaseManager: @unchecked Sendable {
    public static let currentSchemaVersion: Int = 7

    public let databaseURL: URL
    private let queue = DispatchQueue(label: "com.aexus.notes.database")
    private let writerQueueKey = DispatchSpecificKey<UInt8>()
    private var db: OpaquePointer?
    private let statementCache = SQLiteStatementCache(maxEntries: 128)
    // Installed after migrations, before this instance is published; never reassigned.
    private var readPool: WALReadPool?

    public static func defaultAppSupportURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("AexusNotes", isDirectory: true)
    }

    public static func resolveEnvironmentPath(_ raw: String, isDirectory: Bool = false) -> URL {
        let expanded = (raw as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded, isDirectory: isDirectory).standardizedFileURL
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return URL(fileURLWithPath: expanded, isDirectory: isDirectory, relativeTo: cwd).standardizedFileURL
    }

    public static func defaultDatabaseURL() -> URL {
        if let raw = ProcessInfo.processInfo.environment["AEXUS_DB_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return resolveEnvironmentPath(raw, isDirectory: false)
        }
        return defaultAppSupportURL().appendingPathComponent("aexus_notes.sqlite")
    }

    public convenience init(databaseURL: URL = DatabaseManager.defaultDatabaseURL()) throws {
        try self.init(databaseURL: databaseURL, maximumReaderCount: 4)
    }

    /// A zero reader limit retains serialized access; file-backed WAL stores default to four.
    public init(databaseURL: URL, maximumReaderCount: Int) throws {
        self.databaseURL = databaseURL
        queue.setSpecific(key: writerQueueKey, value: 1)
        let isMemory = databaseURL.path.contains(":memory:")
        if !isMemory {
            let parentDir = databaseURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        let path = isMemory ? ":memory:" : databaseURL.path
        // The writer queue and each exclusive read lease own separate NOMUTEX handles.
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let openedDB = handle else {
            let msg = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "Error code \(rc)"
            if let handle { sqlite3_close_v2(handle) }
            throw DatabaseError.openFailed(msg)
        }
        db = openedDB
        sqlite3_busy_timeout(openedDB, 5000)

        do {
            let journalMode = try perform { conn in
                try conn.execute("PRAGMA journal_mode = WAL;")
                try conn.execute("PRAGMA synchronous = NORMAL;")
                try conn.execute("PRAGMA foreign_keys = ON;")
                try conn.execute("PRAGMA temp_store = MEMORY;")
                try conn.execute("PRAGMA cache_size = -32000;")
                if !isMemory {
                    // Pooled reads own file mappings; avoid mapping the same database on the writer.
                    let currentJournalMode = try conn.queryOne("PRAGMA journal_mode;") { $0.string(0) } ?? ""
                    let writerMappingLimit = maximumReaderCount > 0 && currentJournalMode.lowercased() == "wal" ? 0 : 268435456
                    try conn.execute("PRAGMA mmap_size = \(writerMappingLimit);")
                    try conn.execute("PRAGMA wal_autocheckpoint = 1000;")
                }
                try Self.createSchema(on: conn)
                try Self.migrateIfNeeded(on: conn)
                try Self.ensureStudyDocumentColumns(on: conn)
                try Self.ensurePerformanceIndexes(on: conn)
                return try conn.queryOne("PRAGMA journal_mode;") { $0.string(0) } ?? ""
            }
            let readerCount = max(0, min(16, maximumReaderCount))
            if !isMemory, readerCount > 0, journalMode.lowercased() == "wal" {
                readPool = WALReadPool(path: path, maximumReaderCount: readerCount)
            }
        } catch {
            statementCache.invalidateAll()
            sqlite3_close_v2(openedDB)
            db = nil
            throw error
        }
    }

    deinit {
        readPool?.close()
        statementCache.invalidateAll()
        if let db {
            sqlite3_exec(db, "PRAGMA optimize;", nil, nil, nil)
            sqlite3_close_v2(db)
        }
    }

    /// Queue-local checks used by durable write endpoints and synchronous drain barriers.
    var isExecutingOnWriterQueue: Bool {
        DispatchQueue.getSpecific(key: writerQueueKey) != nil
    }

    var isExecutingWriterTransaction: Bool {
        guard isExecutingOnWriterQueue, let db else { return false }
        return sqlite3_get_autocommit(db) == 0
    }

    /// Synchronous writer access. Reentrant calls share the current writer transaction.
    @discardableResult
    public func perform<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        if DispatchQueue.getSpecific(key: writerQueueKey) != nil {
            return try withWriterConnection(work)
        }
        return try queue.sync { try withWriterConnection(work) }
    }

    private func withWriterConnection<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        guard let db else {
            throw DatabaseError.openFailed("Database connection is closed")
        }
        return try work(DatabaseConnection(db: db, statementCache: statementCache))
    }

    /// Borrows a read-only WAL connection, or the writer for memory/non-WAL stores.
    /// Calls made inside writer work always observe that writer's uncommitted changes.
    @discardableResult
    public func read<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        if DispatchQueue.getSpecific(key: writerQueueKey) != nil {
            return try withWriterConnection(work)
        }
        guard let readPool else { return try perform(work) }
        return try readPool.withConnection(work)
    }

    /// Pins one snapshot across all queries and nested reads in this synchronous scope.
    @discardableResult
    public func readTransaction<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        try read { try $0.withReadTransaction(work) }
    }

    /// Runs a block inside an explicit SQLite `BEGIN IMMEDIATE` transaction.
    @discardableResult
    public func inTransaction<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        try perform { conn in
            try conn.execute("BEGIN IMMEDIATE;")
            do {
                let result = try work(conn)
                try conn.execute("COMMIT;")
                return result
            } catch {
                try? conn.execute("ROLLBACK;")
                throw error
            }
        }
    }

    /// Reads an arbitrary blob from the `metadata` key-value table.
    public func metadataValue(forKey key: String) throws -> Data? {
        try perform { conn in
            try conn.queryOne(
                "SELECT value FROM metadata WHERE key = ?;",
                params: [.text(key)]
            ) { row in
                row.blob(0)
            } ?? nil
        }
    }

    /// Writes or deletes a blob in the `metadata` key-value table.
    public func setMetadataValue(_ value: Data?, forKey key: String) throws {
        try perform { conn in
            if let value {
                try conn.run(
                    "INSERT INTO metadata (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                    params: [.text(key), .blob(value)]
                )
            } else {
                try conn.run("DELETE FROM metadata WHERE key = ?;", params: [.text(key)])
            }
        }
    }

    /// Returns the active SQLite journal mode (e.g. `"wal"`).
    public func currentJournalMode() throws -> String {
        try perform { conn in
            try conn.queryOne("PRAGMA journal_mode;") { $0.string(0) } ?? ""
        }
    }

    /// Returns the SQLite `PRAGMA user_version` schema revision number.
    public func currentSchemaVersion() throws -> Int {
        try perform { conn in
            try conn.scalarInt("PRAGMA user_version;")
        }
    }

    /// Returns SQLite `PRAGMA data_version` for detecting writes committed by other connections/processes.
    public func dataVersion() throws -> Int {
        try perform { conn in
            try conn.scalarInt("PRAGMA data_version;")
        }
    }

    /// Runs `PRAGMA integrity_check;` and returns `"ok"` when healthy or newline-joined diagnostics otherwise.
    public func integrityCheck() throws -> String {
        try perform { conn in
            let rows = try conn.query("PRAGMA integrity_check;") { $0.string(0) }
            return rows.isEmpty ? "ok" : rows.joined(separator: "\n")
        }
    }

    private static func migrateIfNeeded(on conn: DatabaseConnection) throws {
        let existingVersion = try conn.scalarInt("PRAGMA user_version;")
        guard existingVersion < currentSchemaVersion else { return }

        try conn.execute("BEGIN IMMEDIATE;")
        do {
            if existingVersion < 2 {
                try migrateToV2(on: conn)
            }
            if existingVersion < 3 {
                try migrateToV3(on: conn)
            }
            if existingVersion < 4 {
                try migrateToV4(on: conn)
            }
            if existingVersion < 5 {
                try migrateToV5(on: conn)
            }
            if existingVersion < 6 {
                try migrateToV6(on: conn)
            }
            if try conn.scalarInt("PRAGMA user_version;") < 7 {
                try migrateToV7(on: conn)
            }
            try conn.execute("PRAGMA user_version = \(currentSchemaVersion);")
            try conn.execute("COMMIT;")
        } catch {
            try? conn.execute("ROLLBACK;")
            throw error
        }
    }

    /// Idempotently ensures Super Reader multi-format columns (`source_url`, `file_extension`) exist
    /// on both newly created and existing databases without breaking legacy schema versions.
    private static func ensureStudyDocumentColumns(on conn: DatabaseConnection) throws {
        let cols: [String] = try conn.query("PRAGMA table_info(study_documents);") { $0.string(1) }
        guard !cols.isEmpty else { return }
        if !cols.contains("source_url") {
            try conn.execute("ALTER TABLE study_documents ADD COLUMN source_url TEXT;")
        }
        if !cols.contains("file_extension") {
            try conn.execute("ALTER TABLE study_documents ADD COLUMN file_extension TEXT;")
        }
    }

    /// Idempotently creates non-breaking performance indexes on both newly created and existing v7 databases
    /// without bumping `currentSchemaVersion`.
    private static func ensurePerformanceIndexes(on conn: DatabaseConnection) throws {
        try conn.execute("""
        CREATE INDEX IF NOT EXISTS idx_notes_deleted_pinned_updated
            ON notes(is_deleted, is_pinned DESC, updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_notes_has_links
            ON notes(is_deleted, is_locked, has_links) WHERE has_links = 1;
        CREATE INDEX IF NOT EXISTS idx_cross_links_source_upper
            ON entity_cross_links(source_kind, UPPER(source_id));
        CREATE INDEX IF NOT EXISTS idx_cross_links_target_upper
            ON entity_cross_links(target_kind, UPPER(target_id));
        CREATE INDEX IF NOT EXISTS idx_study_excerpts_doc_page
            ON study_excerpts(document_id, page_index, sort_order ASC);
        CREATE INDEX IF NOT EXISTS idx_study_flashcards_doc_due
            ON study_flashcards(document_id, due_at ASC);
        CREATE INDEX IF NOT EXISTS idx_study_flashcards_excerpt
            ON study_flashcards(excerpt_id);
        CREATE INDEX IF NOT EXISTS idx_block_pages_active_sort
            ON block_pages(is_deleted, is_template, sort_order ASC, created_at ASC);
        """)
    }

    private static func migrateToV7(on conn: DatabaseConnection) throws {
        try conn.execute("""
        ALTER TABLE notes ADD COLUMN parent_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL;
        ALTER TABLE notes ADD COLUMN parent_page_id TEXT REFERENCES block_pages(id) ON DELETE SET NULL;
        ALTER TABLE notes ADD COLUMN page_trash_root_id TEXT;
        ALTER TABLE block_pages ADD COLUMN parent_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL;
        ALTER TABLE block_pages ADD COLUMN page_trash_root_id TEXT;
        CREATE INDEX idx_notes_parent_note ON notes(parent_note_id);
        CREATE INDEX idx_notes_parent_page ON notes(parent_page_id);
        CREATE INDEX idx_block_pages_parent_note ON block_pages(parent_note_id);
        """)
    }

    /// Idempotent, non-destructive v5 -> v6 migration introducing MarginNote Study Studio tables,
    /// Notion Block Pages & DatabaseV2 config columns, XMind standalone MindMap workbooks, and Entity Cross-Links.
    private static func migrateToV6(on conn: DatabaseConnection) throws {
        try migrateToV2(on: conn)
        try conn.execute("""
        CREATE TABLE IF NOT EXISTS study_documents (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            file_path TEXT NOT NULL,
            format TEXT NOT NULL DEFAULT 'pdf',
            page_count INTEGER NOT NULL DEFAULT 1,
            current_page INTEGER NOT NULL DEFAULT 0,
            reading_progress REAL NOT NULL DEFAULT 0,
            paper_tone TEXT NOT NULL DEFAULT 'paper',
            folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
            linked_mindmap_id TEXT,
            linked_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL,
            metadata_json TEXT NOT NULL DEFAULT '{}',
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            source_url TEXT,
            file_extension TEXT
        );

        CREATE INDEX IF NOT EXISTS idx_study_documents_updated
            ON study_documents(updated_at DESC);

        CREATE TABLE IF NOT EXISTS study_excerpts (
            id TEXT PRIMARY KEY,
            document_id TEXT NOT NULL REFERENCES study_documents(id) ON DELETE CASCADE,
            parent_id TEXT REFERENCES study_excerpts(id) ON DELETE SET NULL,
            kind TEXT NOT NULL DEFAULT 'text',
            page_index INTEGER NOT NULL DEFAULT 0,
            rect_json TEXT,
            chapter_id TEXT,
            quote_text TEXT NOT NULL DEFAULT '',
            card_title TEXT NOT NULL DEFAULT '',
            comment_text TEXT NOT NULL DEFAULT '',
            color_hex TEXT NOT NULL DEFAULT '#FFD60A',
            tags_json TEXT NOT NULL DEFAULT '[]',
            snapshot_image_path TEXT,
            sort_order INTEGER NOT NULL DEFAULT 0,
            is_collapsed INTEGER NOT NULL DEFAULT 0,
            linked_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL,
            linked_mindmap_node_id TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_study_excerpts_doc
            ON study_excerpts(document_id, sort_order ASC);

        CREATE TABLE IF NOT EXISTS study_ink_strokes (
            id TEXT PRIMARY KEY,
            document_id TEXT NOT NULL REFERENCES study_documents(id) ON DELETE CASCADE,
            page_index INTEGER NOT NULL DEFAULT 0,
            tool TEXT NOT NULL DEFAULT 'pen',
            color_hex TEXT NOT NULL DEFAULT '#FF3B30',
            line_width REAL NOT NULL DEFAULT 2.5,
            opacity REAL NOT NULL DEFAULT 1.0,
            points_json TEXT NOT NULL DEFAULT '[]',
            created_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_study_ink_doc_page
            ON study_ink_strokes(document_id, page_index);

        CREATE TABLE IF NOT EXISTS study_flashcards (
            id TEXT PRIMARY KEY,
            document_id TEXT REFERENCES study_documents(id) ON DELETE CASCADE,
            excerpt_id TEXT REFERENCES study_excerpts(id) ON DELETE SET NULL,
            front TEXT NOT NULL,
            back TEXT NOT NULL,
            cloze_source TEXT,
            deck_name TEXT NOT NULL DEFAULT 'Default',
            state TEXT NOT NULL DEFAULT 'new',
            stability REAL NOT NULL DEFAULT 0,
            difficulty REAL NOT NULL DEFAULT 5.0,
            elapsed_days REAL NOT NULL DEFAULT 0,
            scheduled_days REAL NOT NULL DEFAULT 0,
            reps INTEGER NOT NULL DEFAULT 0,
            lapses INTEGER NOT NULL DEFAULT 0,
            due_at REAL NOT NULL,
            last_review_at REAL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_study_flashcards_due
            ON study_flashcards(due_at ASC);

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

        CREATE TABLE IF NOT EXISTS mindmap_documents (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            icon TEXT NOT NULL DEFAULT 'arrow.triangle.branch',
            folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
            structure_raw TEXT NOT NULL DEFAULT 'mindMap',
            theme_id TEXT NOT NULL DEFAULT 'classicPaper',
            root_node_id TEXT NOT NULL,
            nodes_json TEXT NOT NULL DEFAULT '[]',
            annotations_json TEXT NOT NULL DEFAULT '{}',
            linked_study_doc_id TEXT REFERENCES study_documents(id) ON DELETE SET NULL,
            linked_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL,
            is_favorite INTEGER NOT NULL DEFAULT 0,
            node_count INTEGER NOT NULL DEFAULT 1,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_mindmap_docs_updated
            ON mindmap_documents(updated_at DESC);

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

        let wsCols: [String] = try conn.query("PRAGMA table_info(workspace_databases);") { $0.string(1) }
        if !wsCols.isEmpty {
            if !wsCols.contains("advanced_config_json") {
                try conn.execute("ALTER TABLE workspace_databases ADD COLUMN advanced_config_json TEXT NOT NULL DEFAULT '{}';")
            }
            if !wsCols.contains("parent_page_id") {
                try conn.execute("ALTER TABLE workspace_databases ADD COLUMN parent_page_id TEXT;")
            }
        }
    }

    /// Idempotent, non-destructive v4 -> v5 migration introducing custom `task_categories`,
    /// `note_tasks_index`, `workspace_databases.folder_id`, and lossless migration of legacy
    /// system reminders into native in-page checklist tasks.
    private static func migrateToV5(on conn: DatabaseConnection) throws {
        // Ensure workspace tables exist even if an older partial v2/v3 DB skipped v2 DDL.
        try migrateToV2(on: conn)
        try conn.execute("""
        CREATE TABLE IF NOT EXISTS task_categories (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            icon TEXT NOT NULL DEFAULT 'folder.badge.gearshape',
            color_hex TEXT NOT NULL DEFAULT '#007AFF',
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_task_categories_sort
            ON task_categories(sort_order ASC, created_at ASC);

        CREATE TABLE IF NOT EXISTS note_tasks_index (
            note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            paragraph_id TEXT NOT NULL,
            title TEXT NOT NULL,
            indent_level INTEGER NOT NULL DEFAULT 0,
            is_checked INTEGER NOT NULL DEFAULT 0,
            completed_at REAL,
            due_date REAL,
            has_time INTEGER NOT NULL DEFAULT 0,
            priority INTEGER NOT NULL DEFAULT 0,
            is_flagged INTEGER NOT NULL DEFAULT 0,
            category_id TEXT REFERENCES task_categories(id) ON DELETE SET NULL,
            sort_order INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (note_id, paragraph_id)
        );

        CREATE INDEX IF NOT EXISTS idx_note_tasks_category
            ON note_tasks_index(category_id, is_checked);
        CREATE INDEX IF NOT EXISTS idx_note_tasks_due
            ON note_tasks_index(due_date) WHERE due_date IS NOT NULL;
        """)

        let wsCols: [String] = try conn.query("PRAGMA table_info(workspace_databases);") { $0.string(1) }
        if !wsCols.isEmpty && !wsCols.contains("folder_id") {
            try conn.execute("ALTER TABLE workspace_databases ADD COLUMN folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL;")
        }

        try migrateSystemRemindersToFilesInV5(on: conn)
    }

    private struct LegacyReminderRow {
        let id: UUID
        let databaseId: UUID
        let title: String
        let notes: String
        let isCompleted: Bool
        let completedAt: Date?
        let dueDate: Date?
        let hasTime: Bool
        let priority: TaskPriority
        let isFlagged: Bool
        let subtasks: [TaskSubtask]
        let propertyValues: [UUID: PropertyValue]
        let linkedNoteId: UUID?
        let linkedChecklistItemId: UUID?
        let createdAt: Date
        let updatedAt: Date
    }

    private static func migrateSystemRemindersToFilesInV5(on conn: DatabaseConnection) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let now = Date()

        // 1. Query legacy system reminders databases (if any exist).
        let systemDBs: [(id: UUID, propertiesJSON: String)] = try conn.query(
            """
            SELECT id, properties_json
            FROM workspace_databases
            WHERE is_system_reminders = 1
            ORDER BY created_at ASC;
            """
        ) { row in
            (try row.uuid(0), row.string(1))
        }

        if !systemDBs.isEmpty {
            // Map databaseId -> select property options for optional category extraction.
            var selectOptionByDBAndOptionId: [UUID: [UUID: PropertyOption]] = [:]
            for dbRow in systemDBs {
                if let data = dbRow.propertiesJSON.data(using: .utf8),
                   let schemas = try? decoder.decode([DatabasePropertySchema].self, from: data) {
                    var optionMap: [UUID: PropertyOption] = [:]
                    let selectSchemas = schemas.filter { $0.type == .select }
                    let prioritized = selectSchemas.sorted { lhs, rhs in
                        let lMatch = lhs.name.localizedCaseInsensitiveContains("category")
                        let rMatch = rhs.name.localizedCaseInsensitiveContains("category")
                        if lMatch != rMatch { return lMatch }
                        return false
                    }
                    for schema in prioritized {
                        for opt in schema.options where optionMap[opt.id] == nil {
                            optionMap[opt.id] = opt
                        }
                    }
                    selectOptionByDBAndOptionId[dbRow.id] = optionMap
                }
            }

            let systemDBIds = systemDBs.map(\.id)
            var allItems: [LegacyReminderRow] = []
            for dbId in systemDBIds {
                let rows: [LegacyReminderRow] = try conn.query(
                    """
                    SELECT id, database_id, title, notes, is_completed, completed_at,
                           due_date, has_time, priority, is_flagged, subtasks_json,
                           property_values_json, linked_note_id, linked_checklist_item_id,
                           created_at, updated_at
                    FROM workspace_items
                    WHERE database_id = ?
                    ORDER BY is_completed ASC, sort_order ASC, created_at ASC;
                    """,
                    params: [.uuid(dbId)]
                ) { row in
                    let subtasksData = Data(row.string(10).utf8)
                    let subtasks = (try? decoder.decode([TaskSubtask].self, from: subtasksData)) ?? []
                    let propValues = Self.decodeLegacyPropertyValues(row.string(11), decoder: decoder)
                    return LegacyReminderRow(
                        id: try row.uuid(0),
                        databaseId: try row.uuid(1),
                        title: row.string(2),
                        notes: row.string(3),
                        isCompleted: row.bool(4),
                        completedAt: row.optionalDate(5),
                        dueDate: row.optionalDate(6),
                        hasTime: row.bool(7),
                        priority: TaskPriority(rawValue: row.int(8)) ?? .none,
                        isFlagged: row.bool(9),
                        subtasks: subtasks,
                        propertyValues: propValues,
                        linkedNoteId: row.optionalUUID(12),
                        linkedChecklistItemId: row.optionalUUID(13),
                        createdAt: row.date(14),
                        updatedAt: row.date(15)
                    )
                }
                allItems.append(contentsOf: rows)
            }

            // Load any pre-existing categories so migration is idempotent.
            var categoryIdByName: [String: UUID] = [:]
            let existingCats: [(id: UUID, name: String)] = try conn.query(
                "SELECT id, name FROM task_categories ORDER BY sort_order ASC, created_at ASC;"
            ) { (try $0.uuid(0), $0.string(1)) }
            for cat in existingCats {
                categoryIdByName[cat.name.lowercased()] = cat.id
            }
            var nextCategorySortOrder = try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM task_categories;")

            let fallbackPalette: [(icon: String, colorHex: String)] = [
                ("folder.badge.gearshape", "#007AFF"),
                ("sparkles", "#5856D6"),
                ("hammer.fill", "#FF9500"),
                ("bolt.shield.fill", "#34C759"),
                ("star.fill", "#AF52DE"),
                ("flag.fill", "#FF2D55"),
                ("bookmark.fill", "#00C7BE"),
                ("tray.full.fill", "#E5A900")
            ]

            func ensureCategory(name rawName: String, preferredColorHex: String? = nil) throws -> UUID {
                let cleanName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = cleanName.lowercased()
                if let existingId = categoryIdByName[key] {
                    return existingId
                }
                let style = Self.categoryStyle(
                    for: cleanName,
                    preferredColorHex: preferredColorHex,
                    fallbackIndex: nextCategorySortOrder,
                    palette: fallbackPalette
                )
                let catId = UUID()
                try conn.run(
                    """
                    INSERT INTO task_categories (id, name, icon, color_hex, sort_order, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        .uuid(catId),
                        .text(cleanName),
                        .text(style.icon),
                        .text(style.colorHex),
                        .int(Int64(nextCategorySortOrder)),
                        .date(now),
                        .date(now)
                    ]
                )
                categoryIdByName[key] = catId
                nextCategorySortOrder += 1
                return catId
            }

            func resolveCategoryId(for item: LegacyReminderRow) throws -> UUID? {
                // 1. Prefer explicit select property value from property_values_json if present.
                if let optionMap = selectOptionByDBAndOptionId[item.databaseId] {
                    for value in item.propertyValues.values {
                        if case .select(let optId) = value,
                           let optId,
                           let option = optionMap[optId] {
                            let label = option.label.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !label.isEmpty {
                                return try ensureCategory(name: label, preferredColorHex: option.colorHex)
                            }
                        }
                    }
                }
                // 2. Otherwise detect "<L1>-<L2>-<rest>" hyphen prefix in item title.
                if let prefix = Self.extractHyphenCategoryPrefix(from: item.title) {
                    return try ensureCategory(name: prefix)
                }
                return nil
            }

            var standaloneItems: [(item: LegacyReminderRow, meta: TaskMetadata)] = []
            var linkedItemsByNoteId: [UUID: [(item: LegacyReminderRow, meta: TaskMetadata)]] = [:]
            var linkedNoteOrder: [UUID] = []

            for item in allItems {
                let categoryId = try resolveCategoryId(for: item)
                let meta = TaskMetadata(
                    categoryId: categoryId,
                    dueDate: item.dueDate,
                    hasTime: item.hasTime,
                    priority: item.priority,
                    isFlagged: item.isFlagged,
                    completedAt: item.isCompleted ? (item.completedAt ?? now) : nil
                )

                if let linkedNoteId = item.linkedNoteId {
                    let noteUnlockedExists = try conn.scalarInt(
                        "SELECT COUNT(*) FROM notes WHERE id = ? AND is_locked = 0;",
                        params: [.uuid(linkedNoteId)]
                    ) > 0
                    if noteUnlockedExists {
                        if linkedItemsByNoteId[linkedNoteId] == nil {
                            linkedNoteOrder.append(linkedNoteId)
                        }
                        linkedItemsByNoteId[linkedNoteId, default: []].append((item, meta))
                        continue
                    }
                }
                standaloneItems.append((item, meta))
            }

            // Case A: Merge linked items into their existing unlocked notes.
            for noteId in linkedNoteOrder {
                guard let entries = linkedItemsByNoteId[noteId], !entries.isEmpty else { continue }
                guard let noteRow: (docBlob: Data?, isDeleted: Bool) = try conn.queryOne(
                    "SELECT document_json, is_deleted FROM notes WHERE id = ? AND is_locked = 0;",
                    params: [.uuid(noteId)],
                    map: { ($0.blob(0), $0.bool(1)) }
                ) else {
                    continue
                }
                var document: NoteDocument
                if let blob = noteRow.docBlob, let decoded = try? decoder.decode(NoteDocument.self, from: blob) {
                    document = decoded
                } else {
                    document = .empty()
                }

                for (item, meta) in entries {
                    let sortedSubtasks = item.subtasks.sorted { $0.sortOrder < $1.sortOrder }
                    var matched = false
                    if let targetParagraphId = item.linkedChecklistItemId {
                        for segIdx in document.segments.indices {
                            if case .richText(let segId, var paragraphs) = document.segments[segIdx],
                               let pIdx = paragraphs.firstIndex(where: { $0.id == targetParagraphId }) {
                                paragraphs[pIdx].style = .checklist
                                paragraphs[pIdx].isChecked = item.isCompleted
                                paragraphs[pIdx].taskMeta = meta
                                let baseIndent = paragraphs[pIdx].indentLevel
                                var insertOffset = pIdx + 1
                                for sub in sortedSubtasks {
                                    let subPara = RichParagraph(
                                        style: .checklist,
                                        runs: [TextRun(text: sub.title)],
                                        isChecked: sub.isCompleted,
                                        indentLevel: baseIndent + 1
                                    )
                                    paragraphs.insert(subPara, at: insertOffset)
                                    insertOffset += 1
                                }
                                document.segments[segIdx] = .richText(id: segId, paragraphs: paragraphs)
                                matched = true
                                break
                            }
                        }
                    }

                    if !matched {
                        var newParagraphs: [RichParagraph] = [
                            RichParagraph(
                                style: .checklist,
                                runs: [TextRun(text: item.title)],
                                isChecked: item.isCompleted,
                                indentLevel: 0,
                                taskMeta: meta
                            )
                        ]
                        let trimmedNotes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedNotes.isEmpty {
                            newParagraphs.append(RichParagraph(style: .body, runs: [TextRun(text: item.notes)], indentLevel: 1))
                        }
                        for sub in sortedSubtasks {
                            newParagraphs.append(
                                RichParagraph(
                                    style: .checklist,
                                    runs: [TextRun(text: sub.title)],
                                    isChecked: sub.isCompleted,
                                    indentLevel: 1
                                )
                            )
                        }

                        if let lastRichIdx = document.segments.lastIndex(where: {
                            if case .richText = $0 { return true }
                            return false
                        }), case .richText(let segId, var paragraphs) = document.segments[lastRichIdx] {
                            paragraphs.append(contentsOf: newParagraphs)
                            document.segments[lastRichIdx] = .richText(id: segId, paragraphs: paragraphs)
                        } else {
                            document.segments.append(.richText(id: UUID(), paragraphs: newParagraphs))
                        }
                    }
                }

                let metrics = LinkAndTagParser.analyze(document: document)
                let docData = try encoder.encode(document)
                let tagsData = try encoder.encode(metrics.tags)
                let tagsJSON = String(data: tagsData, encoding: .utf8) ?? "[]"

                try conn.run(
                    """
                    UPDATE notes
                    SET title = ?, snippet = ?, document_json = ?, plain_text = ?, tags_json = ?,
                        has_checklist = ?, has_attachments = ?, has_tables = ?, has_sketches = ?,
                        has_links = ?, has_math = ?, word_count = ?, character_count = ?, updated_at = ?
                    WHERE id = ?;
                    """,
                    params: [
                        .text(metrics.title),
                        .text(metrics.snippet),
                        .blob(docData),
                        .text(metrics.plainText),
                        .text(tagsJSON),
                        .bool(metrics.hasChecklist),
                        .bool(metrics.hasAttachments),
                        .bool(metrics.hasTables),
                        .bool(metrics.hasSketches),
                        .bool(metrics.hasLinks),
                        .bool(metrics.hasMath),
                        .int(Int64(metrics.wordCount)),
                        .int(Int64(metrics.characterCount)),
                        .date(now),
                        .uuid(noteId)
                    ]
                )

                try conn.run("DELETE FROM notes_fts WHERE note_id = ?;", params: [.uuid(noteId)])
                if !noteRow.isDeleted {
                    let ocrPieces: [String] = try conn.query(
                        "SELECT ocr_text FROM attachments WHERE note_id = ? AND ocr_text IS NOT NULL ORDER BY created_at ASC;",
                        params: [.uuid(noteId)]
                    ) { $0.string(0) }
                    try conn.run(
                        "INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES (?, ?, ?, ?, ?);",
                        params: [
                            .uuid(noteId),
                            .text(metrics.title),
                            .text(metrics.plainText),
                            .text(metrics.tags.joined(separator: " ")),
                            .text(ocrPieces.joined(separator: "\n"))
                        ]
                    )
                }
            }

            // Case B: Migrate standalone items into a pinned "待办事项" note in Work (or default Notes) folder.
            if !standaloneItems.isEmpty {
                let targetFolderId = try Self.resolveMigrationTargetFolderId(on: conn, now: now)
                var paragraphs: [RichParagraph] = [
                    RichParagraph(style: .body, runs: [TextRun(text: "待办事项")])
                ]
                for (item, meta) in standaloneItems {
                    paragraphs.append(
                        RichParagraph(
                            style: .checklist,
                            runs: [TextRun(text: item.title)],
                            isChecked: item.isCompleted,
                            indentLevel: 0,
                            taskMeta: meta
                        )
                    )
                    let trimmedNotes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedNotes.isEmpty {
                        paragraphs.append(
                            RichParagraph(
                                style: .body,
                                runs: [TextRun(text: item.notes)],
                                indentLevel: 1
                            )
                        )
                    }
                    let sortedSubtasks = item.subtasks.sorted { $0.sortOrder < $1.sortOrder }
                    for sub in sortedSubtasks {
                        paragraphs.append(
                            RichParagraph(
                                style: .checklist,
                                runs: [TextRun(text: sub.title)],
                                isChecked: sub.isCompleted,
                                indentLevel: 1
                            )
                        )
                    }
                }

                let todoDoc = NoteDocument(
                    schemaVersion: NoteDocument.currentSchemaVersion,
                    segments: [.richText(id: UUID(), paragraphs: paragraphs)]
                )
                let metrics = LinkAndTagParser.analyze(document: todoDoc)
                let docData = try encoder.encode(todoDoc)
                let tagsData = try encoder.encode(metrics.tags)
                let tagsJSON = String(data: tagsData, encoding: .utf8) ?? "[]"
                let noteId = UUID()
                let nextSortOrder = try conn.scalarInt(
                    "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM notes WHERE folder_id = ? AND is_deleted = 0;",
                    params: [.uuid(targetFolderId)]
                )

                try conn.run(
                    """
                    INSERT INTO notes (
                        id, folder_id, title, snippet, document_json, plain_text,
                        encrypted_payload, salt, is_pinned, is_locked, is_quick_note,
                        is_deleted, deleted_at, created_at, updated_at, tags_json,
                        has_checklist, has_attachments, has_tables, has_sketches,
                        has_links, has_math, word_count, character_count, thumbnail_attachment_id,
                        sort_order
                    ) VALUES (?, ?, ?, ?, ?, ?, NULL, NULL, 1, 0, 0, 0, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?);
                    """,
                    params: [
                        .uuid(noteId),
                        .uuid(targetFolderId),
                        .text(metrics.title),
                        .text(metrics.snippet),
                        .blob(docData),
                        .text(metrics.plainText),
                        .date(now),
                        .date(now),
                        .text(tagsJSON),
                        .bool(metrics.hasChecklist),
                        .bool(metrics.hasAttachments),
                        .bool(metrics.hasTables),
                        .bool(metrics.hasSketches),
                        .bool(metrics.hasLinks),
                        .bool(metrics.hasMath),
                        .int(Int64(metrics.wordCount)),
                        .int(Int64(metrics.characterCount)),
                        .int(Int64(nextSortOrder))
                    ]
                )

                try conn.run(
                    "INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES (?, ?, ?, ?, '');",
                    params: [
                        .uuid(noteId),
                        .text(metrics.title),
                        .text(metrics.plainText),
                        .text(metrics.tags.joined(separator: " "))
                    ]
                )
            }

            // Delete old system reminders databases (cascades workspace_items).
            try conn.run("DELETE FROM workspace_databases WHERE is_system_reminders = 1;")
        }

        // Normalize legacy default_view & delete obsolete reminder preferences metadata.
        try conn.run("UPDATE workspace_databases SET default_view = 'list' WHERE default_view = 'reminders';")
        try conn.run("DELETE FROM metadata WHERE key = 'workspace.reminder_preferences.v1';")

        // Rebuild note_tasks_index across all active, unlocked notes.
        try conn.run("DELETE FROM note_tasks_index;")
        let activeNotes: [(id: UUID, docBlob: Data?)] = try conn.query(
            "SELECT id, document_json FROM notes WHERE is_deleted = 0 AND is_locked = 0;"
        ) { (try $0.uuid(0), $0.blob(1)) }

        for entry in activeNotes {
            guard let blob = entry.docBlob,
                  let doc = try? decoder.decode(NoteDocument.self, from: blob) else {
                continue
            }
            try NoteRepository.syncNoteTasksIndexOnConnection(
                conn,
                noteId: entry.id,
                document: doc,
                isDeleted: false,
                isLocked: false
            )
        }
    }

    private static func resolveMigrationTargetFolderId(on conn: DatabaseConnection, now: Date) throws -> UUID {
        // 1. Prefer folder matching "work" (case-insensitive).
        if let workId = try conn.queryOne(
            "SELECT id FROM folders WHERE LOWER(name) = 'work' ORDER BY sort_order ASC, created_at ASC LIMIT 1;",
            map: { try $0.uuid(0) }
        ) {
            return workId
        }
        // 2. Fallback to stored default Notes folder.
        if let metaBlob = (try conn.queryOne(
            "SELECT value FROM metadata WHERE key = 'default_notes_folder_id';",
            map: { $0.blob(0) }
        )) ?? nil,
           let rawId = String(data: metaBlob, encoding: .utf8),
           let folderId = UUID(uuidString: rawId),
           try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(folderId)]) > 0 {
            return folderId
        }
        // 3. Fallback to root "Notes" folder.
        if let notesId = try conn.queryOne(
            "SELECT id FROM folders WHERE LOWER(name) = 'notes' AND parent_id IS NULL ORDER BY sort_order ASC, created_at ASC LIMIT 1;",
            map: { try $0.uuid(0) }
        ) {
            return notesId
        }
        // 4. Fallback to first existing folder.
        if let anyId = try conn.queryOne(
            "SELECT id FROM folders ORDER BY sort_order ASC, created_at ASC LIMIT 1;",
            map: { try $0.uuid(0) }
        ) {
            return anyId
        }
        // 5. Create default "Notes" folder if DB has no folders yet.
        let newId = UUID()
        try conn.run(
            """
            INSERT INTO folders (id, name, parent_id, icon, color_hex, sort_order, sort_preference, created_at, updated_at)
            VALUES (?, 'Notes', NULL, 'folder', NULL, 0, NULL, ?, ?);
            """,
            params: [.uuid(newId), .date(now), .date(now)]
        )
        try conn.run(
            "INSERT INTO metadata (key, value) VALUES ('default_notes_folder_id', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
            params: [.blob(Data(newId.uuidString.utf8))]
        )
        return newId
    }

    private static func extractHyphenCategoryPrefix(from title: String) -> String? {
        let parts = title.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        let l1 = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let l2 = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !l1.isEmpty, !l2.isEmpty else { return nil }
        return "\(l1)-\(l2)"
    }

    private static func categoryStyle(
        for name: String,
        preferredColorHex: String?,
        fallbackIndex: Int,
        palette: [(icon: String, colorHex: String)]
    ) -> (icon: String, colorHex: String) {
        switch name {
        case "网页端-Research":
            return ("sparkles", "#5856D6")
        case "网页端-Eng":
            return ("hammer.fill", "#007AFF")
        case "Anti-Eng":
            return ("bolt.shield.fill", "#FF9500")
        default:
            let lower = name.lowercased()
            let fallback = palette[abs(fallbackIndex) % palette.count]
            let color = preferredColorHex ?? fallback.colorHex
            if lower.contains("research") {
                return ("sparkles", preferredColorHex ?? "#5856D6")
            } else if lower.contains("anti") || lower.contains("security") {
                return ("bolt.shield.fill", preferredColorHex ?? "#FF9500")
            } else if lower.contains("eng") || lower.contains("dev") {
                return ("hammer.fill", preferredColorHex ?? "#007AFF")
            }
            return (fallback.icon, color)
        }
    }

    private static func decodeLegacyPropertyValues(_ json: String, decoder: JSONDecoder) -> [UUID: PropertyValue] {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "{}", trimmed != "[]",
              let data = trimmed.data(using: .utf8) else {
            return [:]
        }
        if let stringKeyed = try? decoder.decode([String: PropertyValue].self, from: data) {
            var resolved: [UUID: PropertyValue] = [:]
            for (k, v) in stringKeyed {
                if let uuid = UUID(uuidString: k) {
                    resolved[uuid] = v
                }
            }
            return resolved
        }
        return (try? decoder.decode([UUID: PropertyValue].self, from: data)) ?? [:]
    }

    /// Idempotent, non-destructive v3 -> v4 migration introducing native Draw.io multi-page diagrams & 1:1 node-note bindings.
    private static func migrateToV4(on conn: DatabaseConnection) throws {
        try conn.execute("""
        CREATE TABLE IF NOT EXISTS drawio_diagrams (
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
            node_count INTEGER NOT NULL DEFAULT 0,
            edge_count INTEGER NOT NULL DEFAULT 0,
            page_count INTEGER NOT NULL DEFAULT 1,
            sort_order INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS drawio_node_bindings (
            diagram_id TEXT NOT NULL REFERENCES drawio_diagrams(id) ON DELETE CASCADE,
            page_id TEXT NOT NULL,
            page_name TEXT NOT NULL DEFAULT 'Page-1',
            cell_id TEXT NOT NULL,
            cell_label TEXT NOT NULL DEFAULT '',
            note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            updated_at REAL NOT NULL,
            PRIMARY KEY (diagram_id, page_id, cell_id)
        );

        CREATE INDEX IF NOT EXISTS idx_drawio_diagrams_sort
            ON drawio_diagrams(is_pinned DESC, sort_order ASC, updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_drawio_bindings_note
            ON drawio_node_bindings(note_id);
        """)
    }

    /// Idempotent, non-destructive v2 -> v3 migration adding per-folder manual `sort_order` on `notes`.
    private static func migrateToV3(on conn: DatabaseConnection) throws {
        let existingColumns: [String] = try conn.query("PRAGMA table_info(notes);") { $0.string(1) }
        if !existingColumns.contains("sort_order") {
            try conn.execute("ALTER TABLE notes ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0;")
        }
        try conn.execute("CREATE INDEX IF NOT EXISTS idx_notes_folder_sort ON notes(folder_id, sort_order);")
    }

    /// Idempotent, non-destructive v1 -> v2 migration introducing unified Workspace Databases & Items.
    private static func migrateToV2(on conn: DatabaseConnection) throws {
        try conn.execute("""
        CREATE TABLE IF NOT EXISTS workspace_databases (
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

        CREATE TABLE IF NOT EXISTS workspace_items (
            id TEXT PRIMARY KEY,
            database_id TEXT NOT NULL,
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
            updated_at REAL NOT NULL,
            FOREIGN KEY(database_id) REFERENCES workspace_databases(id) ON DELETE CASCADE
        );

        CREATE INDEX IF NOT EXISTS idx_workspace_items_db_col_sort
            ON workspace_items(database_id, column_id, sort_order);
        CREATE INDEX IF NOT EXISTS idx_workspace_items_due_date
            ON workspace_items(due_date);
        CREATE INDEX IF NOT EXISTS idx_workspace_items_linked_checklist
            ON workspace_items(linked_note_id, linked_checklist_item_id);
        CREATE INDEX IF NOT EXISTS idx_workspace_items_completed_flagged
            ON workspace_items(is_completed, is_flagged);
        """)
    }

    private static func createSchema(on conn: DatabaseConnection) throws {
        try conn.execute("""
        CREATE TABLE IF NOT EXISTS folders (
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

        CREATE TABLE IF NOT EXISTS notes (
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

        CREATE TABLE IF NOT EXISTS smart_folders (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            icon TEXT NOT NULL,
            match_mode TEXT NOT NULL,
            rules_json TEXT NOT NULL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS attachments (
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

        CREATE TABLE IF NOT EXISTS note_links (
            source_note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            target_note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            target_title TEXT NOT NULL,
            context_snippet TEXT NOT NULL DEFAULT '',
            PRIMARY KEY (source_note_id, target_note_id)
        );

        CREATE TABLE IF NOT EXISTS note_versions (
            id TEXT PRIMARY KEY,
            note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            document_json BLOB NOT NULL,
            plain_text TEXT NOT NULL,
            reason TEXT NOT NULL,
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS templates (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            icon TEXT NOT NULL,
            description TEXT NOT NULL,
            document_json BLOB NOT NULL,
            is_built_in INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS metadata (
            key TEXT PRIMARY KEY,
            value BLOB NOT NULL
        );

        CREATE VIRTUAL TABLE IF NOT EXISTS notes_fts USING fts5(
            note_id UNINDEXED,
            title,
            plain_text,
            tags,
            ocr_text,
            tokenize='unicode61'
        );

        CREATE INDEX IF NOT EXISTS idx_notes_folder_id ON notes(folder_id);
        CREATE INDEX IF NOT EXISTS idx_notes_updated_at ON notes(updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_attachments_note_id ON attachments(note_id);
        CREATE INDEX IF NOT EXISTS idx_note_links_target ON note_links(target_note_id);
        CREATE INDEX IF NOT EXISTS idx_note_versions_note_id ON note_versions(note_id, created_at DESC);
        """)
        try migrateToV4(on: conn)
    }
}
