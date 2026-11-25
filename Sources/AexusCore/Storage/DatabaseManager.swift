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
        return String(cString: cString)
    }

    public func optionalString(_ column: Int32) -> String? {
        guard !isNull(column), let cString = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: cString)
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

/// Non-reentrant database connection passed inside serialized queue closures.
public struct DatabaseConnection {
    private let db: OpaquePointer

    fileprivate init(db: OpaquePointer) {
        self.db = db
    }

    public func execute(_ sql: String) throws {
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
        defer { sqlite3_finalize(statement) }
        let rc = sqlite3_step(statement)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw DatabaseError.stepFailed(currentErrorMessage())
        }
        return Int(sqlite3_changes(db))
    }

    public func query<T>(_ sql: String, params: [SQLiteValue] = [], map: (SQLiteRow) throws -> T) throws -> [T] {
        let statement = try prepare(sql, params: params)
        defer { sqlite3_finalize(statement) }
        var results: [T] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                results.append(try map(SQLiteRow(statement: statement)))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw DatabaseError.stepFailed(currentErrorMessage())
            }
        }
        return results
    }

    public func queryOne<T>(_ sql: String, params: [SQLiteValue] = [], map: (SQLiteRow) throws -> T) throws -> T? {
        try query(sql, params: params, map: map).first
    }

    public func scalarInt(_ sql: String, params: [SQLiteValue] = []) throws -> Int {
        try queryOne(sql, params: params) { $0.int(0) } ?? 0
    }

    private func prepare(_ sql: String, params: [SQLiteValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard rc == SQLITE_OK, let prepared = statement else {
            throw DatabaseError.prepareFailed(currentErrorMessage())
        }
        for (offset, value) in params.enumerated() {
            let index = Int32(offset + 1)
            let bindRC = bind(value, at: index, in: prepared)
            if bindRC != SQLITE_OK {
                sqlite3_finalize(prepared)
                throw DatabaseError.prepareFailed("Bind failed at parameter \(index): \(currentErrorMessage())")
            }
        }
        return prepared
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
    public static let currentSchemaVersion: Int = 3

    public let databaseURL: URL
    private let queue = DispatchQueue(label: "com.aexus.notes.database")
    private var db: OpaquePointer?

    public static func defaultDatabaseURL() -> URL {
        AttachmentStore.defaultBaseURL().appendingPathComponent("aexus_notes.sqlite")
    }

    public init(databaseURL: URL = DatabaseManager.defaultDatabaseURL()) throws {
        self.databaseURL = databaseURL
        if !databaseURL.path.contains(":memory:") {
            let parentDir = databaseURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        let path = databaseURL.path.contains(":memory:") ? ":memory:" : databaseURL.path
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let openedDB = handle else {
            let msg = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "Error code \(rc)"
            if let handle { sqlite3_close(handle) }
            throw DatabaseError.openFailed(msg)
        }
        self.db = openedDB
        sqlite3_busy_timeout(openedDB, 5000)

        try perform { conn in
            try conn.execute("PRAGMA journal_mode = WAL;")
            try conn.execute("PRAGMA foreign_keys = ON;")
            try Self.createSchema(on: conn)
            try Self.migrateIfNeeded(on: conn)
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    /// Executes database operations synchronously on the serial DB queue.
    @discardableResult
    public func perform<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        try queue.sync {
            guard let db else {
                throw DatabaseError.openFailed("Database connection is closed")
            }
            return try work(DatabaseConnection(db: db))
        }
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
            try conn.execute("PRAGMA user_version = \(currentSchemaVersion);")
            try conn.execute("COMMIT;")
        } catch {
            try? conn.execute("ROLLBACK;")
            throw error
        }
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
    }
}
