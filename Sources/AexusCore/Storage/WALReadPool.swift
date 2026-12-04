import Foundation
import SQLite3

/// A connection-owned LRU. Checked-out statements are absent from its idle list.
final class SQLiteStatementCache {
    final class Statement {
        let pointer: OpaquePointer
        fileprivate let sql: String
        fileprivate let generation: UInt64
        fileprivate var isCheckedOut = true
        fileprivate weak var previous: Statement?
        fileprivate var next: Statement?

        fileprivate init(pointer: OpaquePointer, sql: String, generation: UInt64) {
            self.pointer = pointer
            self.sql = sql
            self.generation = generation
        }

        deinit { sqlite3_finalize(pointer) }
    }

    let capacity: Int
    private var statements: [String: Statement] = [:]
    private var newest: Statement?
    private var oldest: Statement?
    private var generation: UInt64 = 0

    init(maxEntries: Int = 128) {
        capacity = max(1, maxEntries)
        statements.reserveCapacity(capacity)
    }

    var count: Int { statements.count }

    // Diagnostics stay connection-scoped and never expose SQLite pointers.
    var recencyCount: Int {
        var count = 0
        var cursor = newest
        while let statement = cursor {
            count += 1
            cursor = statement.next
        }
        return count
    }

    var cachedSQLs: [String] {
        var sql: [String] = []
        sql.reserveCapacity(statements.count)
        var cursor = newest
        while let statement = cursor {
            sql.append(statement.sql)
            cursor = statement.next
        }
        return sql
    }

    func checkout(_ sql: String, on database: OpaquePointer) throws -> Statement {
        if let statement = statements[sql], !statement.isCheckedOut {
            statement.isCheckedOut = true
            unlink(statement)
            return statement
        }
        var pointer: OpaquePointer?
        let result = sqlite3_prepare_v2(database, sql, -1, &pointer, nil)
        guard result == SQLITE_OK, let pointer else {
            let message = sqlite3_errmsg(database).map { String(cString: $0) } ?? "Unknown SQLite error"
            if let pointer { sqlite3_finalize(pointer) }
            throw DatabaseError.prepareFailed(message)
        }
        return Statement(pointer: pointer, sql: sql, generation: generation)
    }

    func checkin(_ statement: Statement) {
        let resetResult = sqlite3_reset(statement.pointer)
        let clearResult = sqlite3_clear_bindings(statement.pointer)
        let resident = statements[statement.sql]
        guard resetResult == SQLITE_OK, clearResult == SQLITE_OK,
              statement.generation == generation else {
            // An invalidated active token must not remove a newer same-SQL resident.
            if resident === statement { statements.removeValue(forKey: statement.sql) }
            return
        }
        statement.isCheckedOut = false
        if resident === statement {
            prepend(statement)
            return
        }
        if let resident {
            // Recursive identical SQL uses an uncached token while the resident is busy.
            if !resident.isCheckedOut, newest !== resident {
                unlink(resident)
                prepend(resident)
            }
            return
        }
        if statements.count >= capacity {
            guard let victim = oldest else { return } // Every resident is in use.
            unlink(victim)
            statements.removeValue(forKey: victim.sql)
        }
        statements[statement.sql] = statement
        prepend(statement)
    }

    func invalidateAll() {
        generation &+= 1
        while let statement = oldest {
            unlink(statement)
            statements.removeValue(forKey: statement.sql)
        }
        statements.removeAll(keepingCapacity: true)
    }

    private func prepend(_ statement: Statement) {
        statement.previous = nil
        statement.next = newest
        newest?.previous = statement
        newest = statement
        if oldest == nil { oldest = statement }
    }

    private func unlink(_ statement: Statement) {
        let previous = statement.previous
        let next = statement.next
        if let previous { previous.next = next } else { newest = next }
        if let next { next.previous = previous } else { oldest = previous }
        statement.previous = nil
        statement.next = nil
    }

    deinit { invalidateAll() }
}

/// A NOMUTEX handle is accessed only by its current exclusive pool lease.
private final class WALReadConnection {
    private var handle: OpaquePointer?
    private let statementCache: SQLiteStatementCache

    init(path: String, readerCapacity: Int) throws {
        guard (1...16).contains(readerCapacity) else {
            throw DatabaseError.openFailed("Invalid WAL reader capacity: \(readerCapacity)")
        }
        // Split fixed pool budgets by maximum capacity, not the current open count.
        // Round mappings down so page alignment cannot exceed the aggregate allowance.
        let mmapBudgetBytes = 64 * 1024 * 1024
        let mmapGranularityBytes = 64 * 1024
        let mmapLimitBytes = (mmapBudgetBytes / readerCapacity / mmapGranularityBytes) * mmapGranularityBytes
        let pageCacheKiB = (16 * 1024) / readerCapacity
        var rawHandle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let result = sqlite3_open_v2(path, &rawHandle, flags, nil)
        guard result == SQLITE_OK, let opened = rawHandle else {
            let message = rawHandle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) }
                ?? "Error code \(result)"
            if let rawHandle { sqlite3_close_v2(rawHandle) }
            throw DatabaseError.openFailed(message)
        }
        let cache = SQLiteStatementCache(maxEntries: 128)
        sqlite3_busy_timeout(opened, 5000)
        do {
            let connection = DatabaseConnection(db: opened, statementCache: cache)
            try connection.execute("PRAGMA query_only = ON;")
            try connection.execute("PRAGMA foreign_keys = ON;")
            try connection.execute("PRAGMA temp_store = MEMORY;")
            try connection.execute("PRAGMA cache_size = -\(pageCacheKiB);")
            try connection.execute("PRAGMA mmap_size = \(mmapLimitBytes);")
        } catch {
            cache.invalidateAll()
            sqlite3_close_v2(opened)
            throw error
        }
        handle = opened
        statementCache = cache
    }

    func withConnection<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        guard let handle else { throw DatabaseError.openFailed("Read connection is closed") }
        return try work(DatabaseConnection(db: handle, statementCache: statementCache))
    }

    func restoreAutocommit() -> Bool {
        guard let handle else { return false }
        if sqlite3_get_autocommit(handle) == 0 {
            sqlite3_exec(handle, "ROLLBACK;", nil, nil, nil)
        }
        return sqlite3_get_autocommit(handle) != 0
    }

    func close() {
        guard let handle else { return }
        self.handle = nil
        statementCache.invalidateAll()
        sqlite3_close_v2(handle)
    }

    deinit { close() }
}

/// Bounds idle, leased, and opening handles together. SQL never runs under the pool lock.
final class WALReadPool {
    private let path: String
    private let capacity: Int
    private let condition = NSCondition()
    private let threadKey = "com.aexus.notes.read-lease.\(UUID().uuidString)"
    private var idle: [WALReadConnection] = []
    private var connectionCount = 0
    private var isClosed = false

    init(path: String, maximumReaderCount: Int) {
        self.path = path
        capacity = max(1, min(16, maximumReaderCount))
        idle.reserveCapacity(capacity)
    }

    func withConnection<T>(_ work: (DatabaseConnection) throws -> T) throws -> T {
        try withExtendedLifetime(self) {
            let threadStorage = Thread.current.threadDictionary
            if let active = threadStorage[threadKey] as? WALReadConnection {
                return try active.withConnection(work)
            }
            let connection = try acquire()
            threadStorage[threadKey] = connection
            defer {
                threadStorage.removeObject(forKey: threadKey)
                release(connection)
            }
            return try connection.withConnection(work)
        }
    }

    private func acquire() throws -> WALReadConnection {
        condition.lock()
        while true {
            if isClosed {
                condition.unlock()
                throw DatabaseError.openFailed("Read pool is closed")
            }
            if let connection = idle.popLast() {
                condition.unlock()
                return connection
            }
            if connectionCount < capacity {
                connectionCount += 1
                condition.unlock()
                let connection: WALReadConnection
                do {
                    connection = try WALReadConnection(path: path, readerCapacity: capacity)
                } catch {
                    condition.lock()
                    connectionCount -= 1
                    condition.signal()
                    condition.unlock()
                    throw error
                }
                condition.lock()
                let closedDuringOpen = isClosed
                if closedDuringOpen {
                    connectionCount -= 1
                    condition.signal()
                }
                condition.unlock()
                if closedDuringOpen {
                    connection.close()
                    throw DatabaseError.openFailed("Read pool is closed")
                }
                return connection
            }
            condition.wait()
        }
    }

    private func release(_ connection: WALReadConnection) {
        let reusable = connection.restoreAutocommit()
        condition.lock()
        let retire = isClosed || !reusable
        if retire {
            connectionCount -= 1
        } else {
            idle.append(connection)
        }
        condition.signal()
        condition.unlock()
        if retire { connection.close() }
    }

    func close() {
        condition.lock()
        guard !isClosed else {
            condition.unlock()
            return
        }
        isClosed = true
        let retired = idle
        idle.removeAll(keepingCapacity: false)
        connectionCount -= retired.count
        condition.broadcast()
        condition.unlock()
        for connection in retired { connection.close() }
    }

    deinit { close() }
}
