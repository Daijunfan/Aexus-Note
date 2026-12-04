import Foundation
import XCTest
@testable import AexusCore

final class V2Lane01SQLiteConcurrencyTests: XCTestCase {
    private enum ProbeError: Error { case rollback }

    private var directory: URL!
    private var database: DatabaseManager!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane01SQLite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(
            databaseURL: directory.appendingPathComponent("probe.sqlite"),
            maximumReaderCount: 1
        )
        try database.perform { connection in
            try connection.execute("CREATE TABLE v2_pool_probe (id INTEGER PRIMARY KEY, value INTEGER NOT NULL);")
            try connection.run("INSERT INTO v2_pool_probe VALUES (1, 1);")
        }
    }

    override func tearDownWithError() throws {
        database = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
    }

    func testWALWriterCommitsWhileReaderKeepsItsSnapshot() throws {
        let database = try XCTUnwrap(self.database)
        let readerReady = DispatchSemaphore(value: 0)
        let releaseReader = DispatchSemaphore(value: 0)
        let writerCommitted = DispatchSemaphore(value: 0)
        let readerFinished = expectation(description: "reader finished")
        defer { releaseReader.signal() }

        DispatchQueue.global(qos: .userInitiated).async {
            defer { readerFinished.fulfill() }
            do {
                try database.readTransaction { connection in
                    XCTAssertEqual(try connection.scalarInt("SELECT value FROM v2_pool_probe;"), 1)
                    readerReady.signal()
                    guard releaseReader.wait(timeout: .now() + 15) == .success else {
                        XCTFail("Reader release timed out")
                        return
                    }
                    XCTAssertEqual(try connection.scalarInt("SELECT value FROM v2_pool_probe;"), 1)
                }
            } catch {
                XCTFail("Reader failed: \(error)")
            }
        }

        guard readerReady.wait(timeout: .now() + 5) == .success else {
            XCTFail("Reader did not establish its snapshot")
            releaseReader.signal()
            wait(for: [readerFinished], timeout: 5)
            return
        }
        let writerFinished = expectation(description: "writer finished")
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                writerCommitted.signal()
                writerFinished.fulfill()
            }
            do {
                try database.inTransaction { connection in
                    try connection.run("UPDATE v2_pool_probe SET value = 2;")
                }
            } catch {
                XCTFail("Writer failed: \(error)")
            }
        }

        let completedBeforeRelease = writerCommitted.wait(timeout: .now() + 5)
        releaseReader.signal()
        XCTAssertEqual(completedBeforeRelease, .success, "A held WAL reader must not serialize the writer")
        let completion = XCTWaiter.wait(for: [readerFinished, writerFinished], timeout: 5)
        XCTAssertEqual(completion, .completed)
        guard completion == .completed else { return }
        assertCompletes {
            XCTAssertEqual(try database.read { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 2)
        }
    }

    func testNestedReadsReuseOneLeaseAndWriterContextTakesPrecedence() throws {
        let database = try XCTUnwrap(self.database)
        assertCompletes {
            try database.readTransaction { outer in
                XCTAssertEqual(try outer.scalarInt("SELECT value FROM v2_pool_probe;"), 1)
                try database.inTransaction { writer in
                    try writer.run("UPDATE v2_pool_probe SET value = 2;")
                    XCTAssertEqual(try database.perform { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 2)
                    XCTAssertEqual(try database.read { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 2)
                    XCTAssertEqual(try database.readTransaction { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 2)
                    XCTAssertTrue(writer.isInTransaction)
                }
                XCTAssertEqual(try database.read { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 1)
                XCTAssertThrowsError(try database.readTransaction { inner -> Void in
                    XCTAssertEqual(try inner.scalarInt("SELECT value FROM v2_pool_probe;"), 1)
                    throw ProbeError.rollback
                })
                XCTAssertTrue(outer.isInTransaction, "A nested failure must not roll back the owning snapshot")
                XCTAssertEqual(try outer.scalarInt("SELECT value FROM v2_pool_probe;"), 1)
            }
            XCTAssertEqual(try database.read { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 2)
        }
    }

    func testWriterNestedReadsObserveUncommittedDataAndOuterRollbackStillWorks() throws {
        let database = try XCTUnwrap(self.database)
        assertCompletes {
            XCTAssertThrowsError(try database.inTransaction { writer -> Void in
                try writer.run("UPDATE v2_pool_probe SET value = 7;")
                XCTAssertEqual(try database.read { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 7)
                XCTAssertEqual(try database.readTransaction { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 7)
                XCTAssertTrue(writer.isInTransaction)
                throw ProbeError.rollback
            })
            XCTAssertEqual(try database.read { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 1)
        }
    }

    func testMemoryDatabaseReadsUseTheSameDatabaseAndReenterWriter() throws {
        let memory = try DatabaseManager(
            databaseURL: URL(fileURLWithPath: ":memory:"),
            maximumReaderCount: 4
        )
        try memory.perform { connection in
            try connection.execute("CREATE TABLE memory_probe (value INTEGER NOT NULL);")
            try connection.run("INSERT INTO memory_probe VALUES (3);")
        }
        assertCompletes {
            XCTAssertEqual(try memory.read { try $0.scalarInt("SELECT value FROM memory_probe;") }, 3)
            try memory.inTransaction { writer in
                try writer.run("UPDATE memory_probe SET value = 4;")
                XCTAssertEqual(try memory.readTransaction { try $0.scalarInt("SELECT value FROM memory_probe;") }, 4)
                XCTAssertTrue(writer.isInTransaction)
            }
            XCTAssertEqual(try memory.readTransaction { try $0.scalarInt("SELECT value FROM memory_probe;") }, 4)
        }
    }

    func testFileReadLeaseRejectsWritesAndWriterRemainsUsable() throws {
        try database.read { connection in
            XCTAssertEqual(try connection.scalarInt("PRAGMA query_only;"), 1)
            XCTAssertThrowsError(try connection.run("UPDATE v2_pool_probe SET value = 9;"))
        }
        try database.perform { try $0.run("UPDATE v2_pool_probe SET value = 2;") }
        XCTAssertEqual(try database.read { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 2)
    }

    func testThrowingMapperBindFailureAndAbandonedTransactionReleaseCleanly() throws {
        let sql = "SELECT ?;"
        XCTAssertThrowsError(try database.readTransaction { connection -> Void in
            XCTAssertThrowsError(try connection.query(sql, params: [.int(4)]) { _ -> Int in
                throw ProbeError.rollback
            })
            XCTAssertThrowsError(try connection.scalarInt(sql, params: [.int(1), .int(2)]))
            XCTAssertEqual(try connection.scalarInt(sql, params: [.int(9)]), 9)
            XCTAssertEqual(try connection.queryOne(sql) { $0.isNull(0) }, true)
            throw ProbeError.rollback
        })
        try database.read { connection in
            XCTAssertFalse(connection.isInTransaction)
            try connection.execute("BEGIN DEFERRED;")
            XCTAssertEqual(try connection.scalarInt("SELECT value FROM v2_pool_probe;"), 1)
        }
        try database.perform { try $0.run("UPDATE v2_pool_probe SET value = 2;") }
        try database.read { connection in
            XCTAssertFalse(connection.isInTransaction)
            XCTAssertEqual(try connection.scalarInt("SELECT value FROM v2_pool_probe;"), 2)
        }
    }

    func testStatementCacheAndRecencyRemainBoundedAndEvictLeastRecentSQL() throws {
        try database.read { connection in
            try connection.execute("SELECT 0;")
            for value in 0..<5_000 {
                XCTAssertEqual(try connection.scalarInt("SELECT ?;", params: [.int(Int64(value))]), value)
            }
            XCTAssertEqual(connection.cachedStatementCount, 1)
            XCTAssertEqual(connection.statementRecencyCount, 1)

            let capacity = connection.statementCacheCapacity
            for value in 0..<capacity {
                XCTAssertEqual(try connection.scalarInt("SELECT \(value) AS cache_probe;"), value)
            }
            _ = try connection.scalarInt("SELECT 0 AS cache_probe;")
            _ = try connection.scalarInt("SELECT \(capacity) AS cache_probe;")
            XCTAssertEqual(connection.cachedStatementCount, capacity)
            XCTAssertEqual(connection.statementRecencyCount, capacity)
            XCTAssertTrue(connection.cachedStatementSQLs.contains("SELECT 0 AS cache_probe;"))
            XCTAssertFalse(connection.cachedStatementSQLs.contains("SELECT 1 AS cache_probe;"))
        }
    }

    func testRecursiveIdenticalSQLAndInvalidationDoNotRecycleActiveStatements() throws {
        try database.read { connection in
            try connection.execute("SELECT 0;")
            let sql = "SELECT 1 AS value UNION ALL SELECT 2;"
            let values = try connection.query(sql) { row in
                let value = row.int(0)
                XCTAssertEqual(try connection.query(sql) { $0.int(0) }, [1, 2])
                return value
            }
            XCTAssertEqual(values, [1, 2])
            XCTAssertEqual(connection.cachedStatementSQLs.filter { $0 == sql }.count, 1)
            XCTAssertEqual(connection.cachedStatementCount, connection.statementRecencyCount)

            let afterInvalidation = try connection.query(sql) { row in
                let value = row.int(0)
                try connection.execute("SELECT 1;")
                return value
            }
            XCTAssertEqual(afterInvalidation, [1, 2])
            XCTAssertEqual(connection.cachedStatementCount, 0)
            XCTAssertEqual(connection.statementRecencyCount, 0)
        }
    }

    func testReadTransactionKeepsPreparedStatementsAcrossSnapshots() throws {
        let sql = "SELECT value FROM v2_pool_probe WHERE id = ?;"
        try database.readTransaction { connection in
            XCTAssertEqual(try connection.scalarInt(sql, params: [.int(1)]), 1)
        }
        try database.readTransaction { connection in
            XCTAssertTrue(connection.cachedStatementSQLs.contains(sql))
            XCTAssertEqual(try connection.scalarInt(sql, params: [.int(1)]), 1)
        }
    }

    func testDataVersionUsesOneStableWriterAcrossReadLeases() throws {
        let other = try DatabaseManager(databaseURL: database.databaseURL, maximumReaderCount: 0)
        let original = try database.dataVersion()
        try database.perform { try $0.run("UPDATE v2_pool_probe SET value = 2;") }
        XCTAssertEqual(try database.dataVersion(), original)

        try other.perform { try $0.run("UPDATE v2_pool_probe SET value = 3;") }
        let external = try database.dataVersion()
        XCTAssertNotEqual(external, original)
        for _ in 0..<8 {
            XCTAssertEqual(try database.read { try $0.scalarInt("SELECT value FROM v2_pool_probe;") }, 3)
            XCTAssertEqual(try database.dataVersion(), external)
        }
    }

    private func assertCompletes(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: @escaping @Sendable () throws -> Void
    ) {
        let finished = expectation(description: "reentrant operation completed")
        DispatchQueue.global(qos: .userInitiated).async {
            defer { finished.fulfill() }
            do {
                try work()
            } catch {
                XCTFail("Unexpected failure: \(error)", file: file, line: line)
            }
        }
        wait(for: [finished], timeout: 10)
    }
}
