import Foundation
import XCTest
@testable import AexusCore

final class V2Lane01RowVisitorTests: XCTestCase {
    private enum ProbeError: Error { case callback }

    func testEarlyStopDoesNotExecuteTheFollowingSQLiteExpression() throws {
        let database = try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:"))
        try database.read { connection in
            let sql = "SELECT 1 UNION ALL SELECT abs(-9223372036854775808);"
            var values: [Int] = []
            try connection.visitRows(sql) { row in
                values.append(row.int(0))
                return false
            }
            XCTAssertEqual(values, [1])

            XCTAssertThrowsError(try connection.visitRows(sql) { _ in true }) { error in
                guard case DatabaseError.stepFailed = error else {
                    return XCTFail("Expected the later SQLite integer overflow, got \(error)")
                }
            }
            XCTAssertEqual(try connection.scalarInt("SELECT 7;"), 7)
        }
    }

    func testEarlyStopAndThrowReleaseStatementAndClearBindings() throws {
        let database = try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:"))
        try database.read { connection in
            let sql = "SELECT ?1 UNION ALL SELECT ?2;"
            var first: [Int] = []
            try connection.visitRows(sql, params: [.int(11), .int(12)]) { row in
                first.append(row.int(0))
                return false
            }
            XCTAssertEqual(first, [11])

            XCTAssertThrowsError(try connection.visitRows(sql, params: [.int(21), .int(22)]) { _ in
                throw ProbeError.callback
            }) { error in
                guard case ProbeError.callback = error else {
                    return XCTFail("The visitor's original error must propagate: \(error)")
                }
            }

            var next: [Int] = []
            try connection.visitRows(sql, params: [.int(31), .int(32)]) { row in
                next.append(row.int(0))
                return true
            }
            XCTAssertEqual(next, [31, 32])

            var missing: [String?] = []
            try connection.visitRows(sql) { row in
                missing.append(row.optionalString(0))
                return true
            }
            XCTAssertEqual(missing.count, 2)
            XCTAssertTrue(missing.allSatisfy { $0 == nil })
        }
    }

    func testRecursiveIdenticalSQLKeepsIndependentActiveCursors() throws {
        let database = try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:"))
        try database.read { connection in
            let sql = "SELECT ?1 UNION ALL SELECT ?1 + 1;"
            var outer: [Int] = []
            var inner: [Int] = []
            try connection.visitRows(sql, params: [.int(10)]) { row in
                let value = row.int(0)
                outer.append(value)
                if value == 10 {
                    try connection.visitRows(sql, params: [.int(90)]) { nested in
                        inner.append(nested.int(0))
                        return false
                    }
                }
                return true
            }
            XCTAssertEqual(outer, [10, 11])
            XCTAssertEqual(inner, [90])
            var reused: [Int] = []
            try connection.visitRows(sql, params: [.int(50)]) { row in
                reused.append(row.int(0))
                return true
            }
            XCTAssertEqual(reused, [50, 51])
        }
    }
}
