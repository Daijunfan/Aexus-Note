import Dispatch
import Foundation
import XCTest
@testable import AexusCore

/// Proposed Manager tests. Deadlines are hang guards, not performance budgets.
/// No borrowed DatabaseConnection or SQLiteRow escapes its synchronous scope.
final class V2ManagerWALPoolLifecycleTests: XCTestCase {
    private let waitSeconds: Double = 10

    func testTwoReadersCanHoldLeasesAtTheSameTime() throws {
        let fixture = try Fixture(maximumReaderCount: 2)
        let firstEntered = DispatchSemaphore(value: 0)
        let secondEntered = DispatchSemaphore(value: 0)
        let releaseFirst = DispatchSemaphore(value: 0)
        let releaseSecond = DispatchSemaphore(value: 0)
        defer { cleanUp(fixture, releasing: [releaseFirst, releaseSecond]) }

        fixture.startReader(
            id: 1, entered: firstEntered, release: releaseFirst
        )
        guard waitFor(firstEntered, "first reader acquired a lease") else { return }

        fixture.startReader(
            id: 2, entered: secondEntered, release: releaseSecond
        )
        // The first release remains unsignalled. A serialized implementation
        // cannot satisfy this handshake.
        guard waitFor(secondEntered, "second reader acquired while first was held") else { return }

        let held = fixture.observations.snapshot()
        XCTAssertEqual(held.active, Set([1, 2]))
        XCTAssertEqual(held.maximumActive, 2)
        XCTAssertEqual(held.overlappingAtEntry[2], Set([1]))

        releaseFirst.signal()
        releaseSecond.signal()
        guard waitForWorkers(fixture) else { return }
        assertSucceeded([1, 2], in: fixture)
        XCTAssertTrue(fixture.observations.snapshot().active.isEmpty)
    }

    func testReleasingOneLeaseLetsAnotherReaderFinishWhileOtherLeaseStaysHeld() throws {
        let fixture = try Fixture(maximumReaderCount: 2)
        let firstEntered = DispatchSemaphore(value: 0)
        let secondEntered = DispatchSemaphore(value: 0)
        let thirdAttempted = DispatchSemaphore(value: 0)
        let firstFinished = DispatchSemaphore(value: 0)
        let thirdFinished = DispatchSemaphore(value: 0)
        let releaseFirst = DispatchSemaphore(value: 0)
        let releaseSecond = DispatchSemaphore(value: 0)
        defer { cleanUp(fixture, releasing: [releaseFirst, releaseSecond]) }

        fixture.startReader(
            id: 1, entered: firstEntered, release: releaseFirst,
            finished: firstFinished
        )
        guard waitFor(firstEntered, "first reader acquired a lease") else { return }
        fixture.startReader(
            id: 2, entered: secondEntered, release: releaseSecond
        )
        guard waitFor(secondEntered, "second reader acquired a lease") else { return }

        fixture.startReader(
            id: 3, attempted: thirdAttempted, finished: thirdFinished
        )
        guard waitFor(thirdAttempted, "third reader began its acquisition call") else { return }

        // No sleep or elapsed-time assertion: record the leases overlapping
        // every entry and require the third reader to complete with reader 2
        // still held. The public pool API does not expose a waiter-entry hook,
        // so attempted means immediately before withConnection, not proof that
        // the thread has already reached NSCondition.wait.
        releaseFirst.signal()
        guard waitFor(firstFinished, "first reader returned its lease") else { return }
        guard waitFor(thirdFinished, "third reader finished while second stayed held") else { return }

        let afterThird = fixture.observations.snapshot()
        XCTAssertEqual(afterThird.active, Set([2]))
        XCTAssertEqual(afterThird.maximumActive, 2)
        XCTAssertEqual(afterThird.overlappingAtEntry[3], Set([2]))
        XCTAssertNil(afterThird.outcomes[2])
        assertSucceeded([1, 3], in: fixture)

        releaseSecond.signal()
        guard waitForWorkers(fixture) else { return }
        assertSucceeded([1, 2, 3], in: fixture)
    }

    func testCloseRejectsBorrowersWhileHeldLeaseCanStillQueryAndFinish() throws {
        let fixture = try Fixture(maximumReaderCount: 1)
        let firstEntered = DispatchSemaphore(value: 0)
        let secondAttempted = DispatchSemaphore(value: 0)
        let secondFinished = DispatchSemaphore(value: 0)
        let thirdFinished = DispatchSemaphore(value: 0)
        let releaseFirst = DispatchSemaphore(value: 0)
        defer { cleanUp(fixture, releasing: [releaseFirst]) }

        fixture.startReader(
            id: 1, entered: firstEntered, release: releaseFirst
        )
        guard waitFor(firstEntered, "held reader acquired its lease") else { return }

        fixture.startReader(
            id: 2, attempted: secondAttempted, finished: secondFinished,
            expectsClosedPool: true
        )
        guard waitFor(secondAttempted, "second reader began its acquisition call") else { return }

        fixture.pool.close()
        fixture.pool.close() // Repeated close must remain harmless.

        // This request is unambiguously made after close. Reader 2 covers an
        // acquisition racing close; whether it has reached the internal wait
        // is intentionally not inferred from scheduler timing.
        fixture.startReader(
            id: 3, finished: thirdFinished, expectsClosedPool: true
        )
        guard waitFor(secondFinished, "acquisition racing close returned an error") else { return }
        guard waitFor(thirdFinished, "post-close acquisition returned an error") else { return }

        let closed = fixture.observations.snapshot()
        XCTAssertEqual(closed.active, Set([1]))
        XCTAssertEqual(closed.maximumActive, 1)
        XCTAssertEqual(Set(closed.overlappingAtEntry.keys), Set([1]))
        XCTAssertEqual(closed.outcomes[2], .closed)
        XCTAssertEqual(closed.outcomes[3], .closed)

        // Reader 1 executes another real SELECT after close, before returning
        // its lease. Prematurely closing an active handle cannot pass this.
        releaseFirst.signal()
        guard waitForWorkers(fixture) else { return }
        assertSucceeded([1], in: fixture)
        XCTAssertTrue(fixture.observations.snapshot().active.isEmpty)
    }

    @discardableResult
    private func waitFor(
        _ signal: DispatchSemaphore,
        _ reason: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let result = signal.wait(timeout: .now() + waitSeconds)
        XCTAssertEqual(result, .success, reason, file: file, line: line)
        return result == .success
    }

    @discardableResult
    private func waitForWorkers(
        _ fixture: Fixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let result = fixture.workers.wait(timeout: .now() + waitSeconds)
        XCTAssertEqual(result, .success, "Reader workers did not finish", file: file, line: line)
        return result == .success
    }

    private func assertSucceeded(
        _ ids: [Int],
        in fixture: Fixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let snapshot = fixture.observations.snapshot()
        for id in ids {
            XCTAssertEqual(
                snapshot.outcomes[id],
                .succeeded(before: 41, after: 41),
                "Reader \(id) did not complete both queries",
                file: file, line: line
            )
        }
    }

    private func cleanUp(
        _ fixture: Fixture,
        releasing gates: [DispatchSemaphore],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Always release holders and close the pool, including early failures.
        // Closing also wakes any acquisitions that have reached the pool wait.
        for gate in gates { gate.signal() }
        fixture.pool.close()
        let completed = waitForWorkers(fixture, file: file, line: line)
        let errors = fixture.observations.snapshot().errors
        XCTAssertTrue(
            errors.isEmpty, errors.joined(separator: "\n"),
            file: file, line: line
        )
        if !completed {
            // Each worker retains the fixture. A failed hang guard therefore
            // cannot delete a database still being used by a surviving worker.
            return
        }
    }

    private enum Outcome: Equatable {
        case succeeded(before: Int, after: Int)
        case closed
    }

    private enum ProbeError: Error {
        case holderReleaseTimedOut(Int)
    }

    /// Every mutable result is protected by this lock. XCTest assertions run
    /// on the test thread; workers only record observations and outcomes.
    private final class Observations: @unchecked Sendable {
        struct Snapshot {
            let active: Set<Int>
            let maximumActive: Int
            let overlappingAtEntry: [Int: Set<Int>]
            let outcomes: [Int: Outcome]
            let errors: [String]
        }

        private let lock = NSLock()
        private var active: Set<Int> = []
        private var maximumActive = 0
        private var overlappingAtEntry: [Int: Set<Int>] = [:]
        private var outcomes: [Int: Outcome] = [:]
        private var errors: [String] = []

        func enter(_ id: Int) {
            lock.lock()
            defer { lock.unlock() }
            overlappingAtEntry[id] = active
            active.insert(id)
            maximumActive = max(maximumActive, active.count)
        }

        func leave(_ id: Int) {
            lock.lock()
            defer { lock.unlock() }
            active.remove(id)
        }

        func finish(_ id: Int, outcome: Outcome) {
            lock.lock()
            defer { lock.unlock() }
            outcomes[id] = outcome
        }

        func fail(_ message: String) {
            lock.lock()
            defer { lock.unlock() }
            errors.append(message)
        }

        func snapshot() -> Snapshot {
            lock.lock()
            defer { lock.unlock() }
            return Snapshot(
                active: active,
                maximumActive: maximumActive,
                overlappingAtEntry: overlappingAtEntry,
                outcomes: outcomes,
                errors: errors
            )
        }
    }

    /// The pool's API is the concurrency subject. Its immutable reference is
    /// shared here; observations synchronize themselves. writer is accessed
    /// only during initialization/deinitialization, never by reader workers.
    private final class Fixture: @unchecked Sendable {
        let pool: WALReadPool
        let workers = DispatchGroup()
        let observations = Observations()

        private let directory: URL
        private var writer: DatabaseManager?

        init(maximumReaderCount: Int) throws {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("V2ManagerWALPoolLifecycle-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            do {
                let url = directory.appendingPathComponent("probe.sqlite")
                let writer = try DatabaseManager(databaseURL: url, maximumReaderCount: 0)
                try writer.perform { connection in
                    try connection.execute(
                        "CREATE TABLE manager_pool_lifecycle_probe (value INTEGER NOT NULL);"
                    )
                    try connection.run("INSERT INTO manager_pool_lifecycle_probe VALUES (41);")
                }
                self.directory = directory
                self.writer = writer
                self.pool = WALReadPool(
                    path: url.path, maximumReaderCount: maximumReaderCount
                )
            } catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
        }

        deinit {
            pool.close()
            writer = nil
            try? FileManager.default.removeItem(at: directory)
        }

        func startReader(
            id: Int,
            attempted: DispatchSemaphore? = nil,
            entered: DispatchSemaphore? = nil,
            release: DispatchSemaphore? = nil,
            finished: DispatchSemaphore? = nil,
            expectsClosedPool: Bool = false
        ) {
            workers.enter()
            DispatchQueue(label: "com.aexus.tests.pool-lifecycle.\(id).\(UUID().uuidString)")
                .async { [self] in
                    defer {
                        finished?.signal()
                        workers.leave()
                    }
                    attempted?.signal()
                    do {
                        let values = try pool.withConnection { connection -> (Int, Int) in
                            observations.enter(id)
                            defer { observations.leave(id) }
                            let before = try connection.scalarInt(
                                "SELECT value FROM manager_pool_lifecycle_probe;"
                            )
                            entered?.signal()
                            if let release,
                               release.wait(timeout: .now() + 30) != .success {
                                throw ProbeError.holderReleaseTimedOut(id)
                            }
                            let after = try connection.scalarInt(
                                "SELECT value FROM manager_pool_lifecycle_probe;"
                            )
                            return (before, after)
                        }
                        observations.finish(id, outcome: .succeeded(before: values.0, after: values.1))
                        if expectsClosedPool {
                            observations.fail("Reader \(id) unexpectedly acquired a closed/full pool")
                        }
                    } catch DatabaseError.openFailed(let message) {
                        if expectsClosedPool && message == "Read pool is closed" {
                            observations.finish(id, outcome: .closed)
                        } else {
                            observations.fail("Reader \(id) failed to open: \(message)")
                        }
                    } catch {
                        observations.fail("Reader \(id) failed: \(error)")
                    }
                }
        }
    }
}
