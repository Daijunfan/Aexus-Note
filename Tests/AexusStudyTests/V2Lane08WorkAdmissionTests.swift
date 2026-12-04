import Foundation
import XCTest
@testable import AexusStudy

final class V2Lane08WorkAdmissionTests: XCTestCase {
    private typealias Kind = StudyWorkAdmission.Kind

    func testActualWorkersRespectGlobalAndPerKindLimits() async {
        let admission = StudyWorkAdmission(maximumConcurrent: 4, maximumPerKind: 2)
        let firstFour = expectation(description: "Four workers entered")
        firstFour.expectedFulfillmentCount = 4
        let release = ReleaseGate()
        let probe = ExecutionProbe { count in
            if count <= 4 { firstFour.fulfill() }
        }
        var tasks: [Task<Void, Never>] = []
        for kind in Kind.allCases {
            for index in 0..<4 {
                tasks.append(Task {
                    await admission.run(kind: kind, priority: .userInitiated) {
                        await probe.begin(kind: kind, label: "\(kind.rawValue)-\(index)")
                        await release.wait()
                        await probe.finish(kind: kind)
                    }
                })
            }
        }

        await fulfillment(of: [firstFour], timeout: 5)
        let occupied = await admission.snapshot()
        XCTAssertEqual(occupied.active, 4)
        XCTAssertTrue(occupied.activeByKind.values.allSatisfy { $0 <= 2 })
        await release.open()
        for task in tasks { await task.value }

        let measured = await probe.metrics()
        XCTAssertEqual(measured.maximumTotal, 4)
        XCTAssertTrue(measured.maximumByKind.values.allSatisfy { $0 <= 2 })
        XCTAssertEqual(measured.started.count, 12)
        let finished = await admission.snapshot()
        XCTAssertEqual(finished.active, 0)
        XCTAssertEqual(finished.pending, 0)
    }

    func testCancellationDoesNotReleaseRunningWorkerPermit() async throws {
        let admission = StudyWorkAdmission(maximumConcurrent: 1, maximumPerKind: 1)
        let firstStarted = expectation(description: "First worker entered")
        let release = ReleaseGate()
        let probe = ExecutionProbe()
        let first = Task {
            try await admission.run(kind: .content, priority: .userInitiated) { () async throws -> Int in
                await probe.begin(kind: .content, label: "first")
                firstStarted.fulfill()
                await release.wait()
                await probe.finish(kind: .content)
                return 7
            }
        }
        await fulfillment(of: [firstStarted], timeout: 5)
        first.cancel()
        let second = Task {
            await admission.run(kind: .pdf, priority: .userInitiated) {
                await probe.begin(kind: .pdf, label: "second")
                await probe.finish(kind: .pdf)
            }
        }
        let isQueued = await waitForPending(1, admission: admission)
        XCTAssertTrue(isQueued)
        let beforeRelease = await probe.metrics()
        XCTAssertEqual(beforeRelease.started, ["first"])

        await release.open()
        let result = try await first.value
        await second.value
        XCTAssertEqual(result, 7)
        let measured = await probe.metrics()
        XCTAssertEqual(measured.maximumTotal, 1)
        XCTAssertEqual(measured.started, ["first", "second"])
    }

    func testPendingKindsRotateWithoutBreakingPerKindFIFO() async {
        let admission = StudyWorkAdmission(maximumConcurrent: 1, maximumPerKind: 1)
        let firstStarted = expectation(description: "Initial content worker entered")
        let release = ReleaseGate()
        let probe = ExecutionProbe()
        let first = Task {
            await admission.run(kind: .content, priority: .userInitiated) {
                await probe.begin(kind: .content, label: "initial")
                firstStarted.fulfill()
                await release.wait()
                await probe.finish(kind: .content)
            }
        }
        await fulfillment(of: [firstStarted], timeout: 5)

        let requests: [(Kind, String)] = [
            (.content, "content-a"),
            (.content, "content-b"),
            (.pdf, "pdf"),
            (.snapshot, "snapshot")
        ]
        var tasks: [Task<Void, Never>] = []
        for (index, request) in requests.enumerated() {
            let (kind, label) = request
            tasks.append(Task {
                await admission.run(kind: kind, priority: .userInitiated) {
                    await probe.begin(kind: kind, label: label)
                    await probe.finish(kind: kind)
                }
            })
            let isQueued = await waitForPending(index + 1, admission: admission)
            XCTAssertTrue(isQueued)
        }

        await release.open()
        await first.value
        for task in tasks { await task.value }
        let measured = await probe.metrics()
        XCTAssertEqual(measured.started, ["initial", "pdf", "snapshot", "content-a", "content-b"])
        XCTAssertEqual(measured.maximumTotal, 1)
    }

    func testThrowingOperationReturnsItsPermit() async throws {
        let admission = StudyWorkAdmission(maximumConcurrent: 1, maximumPerKind: 1)
        do {
            let _: Int = try await admission.run(kind: .content, priority: .userInitiated) {
                throw FixtureError.expected
            }
            XCTFail("Expected the worker error")
        } catch {
            XCTAssertTrue(error is FixtureError)
        }
        let result: Int = try await admission.run(kind: .snapshot, priority: .utility) { 42 }
        XCTAssertEqual(result, 42)
        let state = await admission.snapshot()
        XCTAssertEqual(state.active, 0)
        XCTAssertEqual(state.pending, 0)
    }

    private func waitForPending(_ count: Int, admission: StudyWorkAdmission) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if await admission.snapshot().pending == count { return true }
            await Task.yield()
        } while Date() < deadline
        return false
    }

    private enum FixtureError: Error { case expected }

    private actor ReleaseGate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        func open() {
            isOpen = true
            let pending = waiters
            waiters.removeAll()
            for continuation in pending { continuation.resume() }
        }
    }

    private actor ExecutionProbe {
        struct Metrics: Sendable {
            let maximumTotal: Int
            let maximumByKind: [Kind: Int]
            let started: [String]
        }

        private var active = 0
        private var activeByKind: [Kind: Int] = [:]
        private var maximumTotal = 0
        private var maximumByKind: [Kind: Int] = [:]
        private var started: [String] = []
        private let onStart: @Sendable (Int) -> Void

        init(onStart: @escaping @Sendable (Int) -> Void = { _ in }) {
            self.onStart = onStart
        }

        func begin(kind: Kind, label: String) {
            active += 1
            activeByKind[kind, default: 0] += 1
            maximumTotal = max(maximumTotal, active)
            maximumByKind[kind] = max(maximumByKind[kind, default: 0], activeByKind[kind, default: 0])
            started.append(label)
            onStart(started.count)
        }

        func finish(kind: Kind) {
            active -= 1
            activeByKind[kind, default: 0] -= 1
        }

        func metrics() -> Metrics {
            Metrics(maximumTotal: maximumTotal, maximumByKind: maximumByKind, started: started)
        }
    }
}
