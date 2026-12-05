import SQLite3
import XCTest
@testable import AexusCore

final class V2Lane01StatementCacheTests: XCTestCase {
    func testBusyResidentSurvivesRecursiveSameSQLAndCapacityOverflow() throws {
        try withConnection { connection in
            let sql = "SELECT ? AS value UNION ALL SELECT ?;"
            XCTAssertEqual(
                try connection.query(sql, params: [.int(1), .int(2)]) { $0.int(0) },
                [1, 2]
            )
            XCTAssertEqual(connection.cachedStatementCount, 1)
            XCTAssertEqual(connection.statementRecencyCount, 1)

            let values = try connection.query(sql, params: [.int(10), .int(20)]) { row in
                let value = row.int(0)
                XCTAssertEqual(connection.cachedStatementCount, 1, "A busy resident still occupies its cache slot")
                XCTAssertEqual(connection.statementRecencyCount, 0)
                XCTAssertTrue(connection.cachedStatementSQLs.isEmpty)

                XCTAssertEqual(
                    try connection.query(sql, params: [.int(100), .int(200)]) { $0.int(0) },
                    [100, 200]
                )
                XCTAssertEqual(try connection.scalarInt("SELECT 99;"), 99)
                XCTAssertEqual(row.int(0), value, "Nested statements must not reset the outer cursor")
                XCTAssertEqual(connection.cachedStatementCount, 1)
                XCTAssertEqual(connection.statementRecencyCount, 0)
                XCTAssertTrue(connection.cachedStatementSQLs.isEmpty)
                return value
            }

            XCTAssertEqual(values, [10, 20])
            XCTAssertEqual(connection.cachedStatementCount, 1)
            XCTAssertEqual(connection.statementRecencyCount, 1)
            XCTAssertEqual(connection.cachedStatementSQLs, [sql])
        }
    }

    func testInvalidatedActiveStatementDoesNotRemoveItsSameSQLReplacement() throws {
        try withConnection { connection in
            let sql = "SELECT ? AS value UNION ALL SELECT ?;"
            XCTAssertEqual(
                try connection.query(sql, params: [.int(1), .int(2)]) { $0.int(0) },
                [1, 2]
            )

            var replaced = false
            let values = try connection.query(sql, params: [.int(10), .int(20)]) { row in
                let value = row.int(0)
                if !replaced {
                    replaced = true
                    try connection.execute("SELECT 0;")
                    XCTAssertEqual(connection.cachedStatementCount, 0)
                    XCTAssertEqual(connection.statementRecencyCount, 0)

                    XCTAssertEqual(
                        try connection.query(sql, params: [.int(30), .int(40)]) { $0.int(0) },
                        [30, 40]
                    )
                    XCTAssertEqual(connection.cachedStatementCount, 1)
                    XCTAssertEqual(connection.statementRecencyCount, 1)
                    XCTAssertEqual(connection.cachedStatementSQLs, [sql])
                    XCTAssertEqual(row.int(0), value, "Invalidation must preserve the active cursor")
                }
                return value
            }

            XCTAssertTrue(replaced)
            XCTAssertEqual(values, [10, 20])
            XCTAssertEqual(connection.cachedStatementCount, 1, "Returning an old generation must not evict its replacement")
            XCTAssertEqual(connection.statementRecencyCount, 1)
            XCTAssertEqual(connection.cachedStatementSQLs, [sql])
            XCTAssertEqual(
                try connection.query(sql, params: [.int(50), .int(60)]) { $0.int(0) },
                [50, 60]
            )
            XCTAssertEqual(connection.cachedStatementCount, 1)
            XCTAssertEqual(connection.statementRecencyCount, 1)
        }
    }

    func testWarmedStepErrorEvictsResidentAndLaterBindingsAreCleared() throws {
        try withConnection { connection in
            let sql = """
                SELECT CASE
                    WHEN ?1 IS NULL THEN NULL
                    WHEN ?1 = 0 THEN 7
                    ELSE abs(-9223372036854775808)
                END;
                """
            XCTAssertEqual(try connection.scalarInt(sql, params: [.int(0)]), 7)
            XCTAssertEqual(connection.cachedStatementCount, 1)

            XCTAssertThrowsError(try connection.scalarInt(sql, params: [.int(1)])) { error in
                guard let failure = error as? DatabaseError else {
                    XCTFail("Expected a SQLite step failure, received: \(error)")
                    return
                }
                guard case .stepFailed = failure else {
                    XCTFail("Expected a SQLite step failure, received: \(failure)")
                    return
                }
            }
            XCTAssertEqual(connection.cachedStatementCount, 0)
            XCTAssertEqual(connection.statementRecencyCount, 0)
            XCTAssertTrue(connection.cachedStatementSQLs.isEmpty)

            XCTAssertEqual(try connection.scalarInt(sql, params: [.int(0)]), 7)
            XCTAssertEqual(try connection.queryOne(sql) { $0.isNull(0) }, true)
            XCTAssertEqual(connection.cachedStatementCount, 1)
            XCTAssertEqual(connection.statementRecencyCount, 1)
            XCTAssertEqual(connection.cachedStatementSQLs, [sql])
        }
    }

    func testTextAndBlobBindingsPreserveEmbeddedZeros() throws {
        try withConnection { connection in
            let title = "前\0后🙂"
            let bytes = Data([0, 255, 0, 1])
            let lengths = try connection.query("SELECT ?1, ?2, ?3, ?4, ?5;", params: [
                .text(title), .blob(bytes), .text(""), .blob(Data()), .null
            ]) { row in
                XCTAssertEqual(row.string(0), title)
                XCTAssertEqual(row.blob(1), bytes)
                XCTAssertEqual(row.optionalString(2), "")
                XCTAssertEqual(row.blob(3), Data())
                XCTAssertNil(row.optionalString(4))
                return row.string(0).utf8.count
            }
            XCTAssertEqual(lengths, [title.utf8.count])
        }
    }

    func testUnavailableStorageRejectsWorkWithoutEnteringItsClosures() throws {
        let temporary = DatabaseManager.inMemoryOrUnavailable()
        XCTAssertEqual(try temporary.read { try $0.scalarInt("SELECT 1") }, 1)

        let closed = DatabaseManager(unavailableAt: URL(fileURLWithPath: ":memory:"))
        var entered = false
        let work: (DatabaseConnection) -> Void = { _ in entered = true }
        func verifyOpenFailure(_ error: Error) {
            guard case DatabaseError.openFailed = error else {
                XCTFail("Expected an unavailable database, got \(error)")
                return
            }
        }
        XCTAssertThrowsError(try closed.read(work), "", verifyOpenFailure)
        XCTAssertThrowsError(try closed.perform(work), "", verifyOpenFailure)
        XCTAssertThrowsError(try closed.inTransaction(work), "", verifyOpenFailure)
        XCTAssertFalse(entered)
    }

    private func withConnection(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: (DatabaseConnection) throws -> Void
    ) throws {
        var rawHandle: OpaquePointer?
        let result = sqlite3_open_v2(
            ":memory:", &rawHandle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil
        )
        guard result == SQLITE_OK, let handle = rawHandle else {
            if let rawHandle { sqlite3_close_v2(rawHandle) }
            throw DatabaseError.openFailed("Statement-cache fixture could not open SQLite: \(result)")
        }
        let cache = SQLiteStatementCache(maxEntries: 1)
        defer {
            cache.invalidateAll()
            let closeResult = sqlite3_close(handle)
            XCTAssertEqual(closeResult, SQLITE_OK, file: file, line: line)
            if closeResult != SQLITE_OK { sqlite3_close_v2(handle) }
        }
        try work(DatabaseConnection(db: handle, statementCache: cache))
    }
}
