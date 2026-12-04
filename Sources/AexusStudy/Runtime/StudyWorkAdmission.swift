import Foundation

/// Study decoding admission. Callers coalesce identical work before entering this queue.
actor StudyWorkAdmission {
    enum Kind: Int, CaseIterable, Hashable, Sendable {
        case content
        case pdf
        case snapshot
    }

    struct Snapshot: Sendable {
        let active: Int
        let pending: Int
        let activeByKind: [Kind: Int]
        let pendingByKind: [Kind: Int]
        let maximumObserved: Int
    }

    static let shared = StudyWorkAdmission()

    private struct WaitQueue {
        private var elements: [CheckedContinuation<Void, Never>?] = []
        private var head = 0

        var count: Int { elements.count - head }

        mutating func append(_ continuation: CheckedContinuation<Void, Never>) {
            elements.append(continuation)
        }

        mutating func popFirst() -> CheckedContinuation<Void, Never> {
            precondition(head < elements.count)
            guard let continuation = elements[head] else {
                preconditionFailure("Admission queue contains an empty pending slot")
            }
            elements[head] = nil
            head += 1
            if head == elements.count {
                elements.removeAll(keepingCapacity: elements.capacity <= 128)
                head = 0
            } else if head >= 32, head >= elements.count / 2 {
                elements.removeFirst(head)
                head = 0
            }
            return continuation
        }
    }

    private let maximumConcurrent: Int
    private let maximumPerKind: Int
    private var active = 0
    private var maximumObserved = 0
    private var activeByKind = Array(repeating: 0, count: Kind.allCases.count)
    private var pending = Array(repeating: WaitQueue(), count: Kind.allCases.count)
    private var nextKind = 0

    init(maximumConcurrent: Int = 4, maximumPerKind: Int = 2) {
        precondition(maximumConcurrent > 0 && maximumPerKind > 0)
        self.maximumConcurrent = maximumConcurrent
        self.maximumPerKind = min(maximumConcurrent, maximumPerKind)
    }

    /// A cancelled waiter does not release a permit while its worker is still running.
    func run(
        kind: Kind,
        priority: TaskPriority,
        operation: @escaping @Sendable () async -> Void
    ) async {
        await acquire(kind)
        defer { release(kind) }
        await Task.detached(priority: priority, operation: operation).value
    }

    func run<Output: Sendable>(
        kind: Kind,
        priority: TaskPriority,
        operation: @escaping @Sendable () async throws -> Output
    ) async throws -> Output {
        await acquire(kind)
        defer { release(kind) }
        return try await Task.detached(priority: priority, operation: operation).value
    }

    func snapshot() -> Snapshot {
        var activeCounts: [Kind: Int] = [:]
        var pendingCounts: [Kind: Int] = [:]
        for kind in Kind.allCases {
            activeCounts[kind] = activeByKind[kind.rawValue]
            pendingCounts[kind] = pending[kind.rawValue].count
        }
        return Snapshot(
            active: active,
            pending: pending.reduce(0) { $0 + $1.count },
            activeByKind: activeCounts,
            pendingByKind: pendingCounts,
            maximumObserved: maximumObserved
        )
    }

    private func acquire(_ kind: Kind) async {
        await withCheckedContinuation { continuation in
            pending[kind.rawValue].append(continuation)
            admitPendingWork()
        }
    }

    private func release(_ kind: Kind) {
        precondition(active > 0 && activeByKind[kind.rawValue] > 0)
        active -= 1
        activeByKind[kind.rawValue] -= 1
        admitPendingWork()
    }

    private func admitPendingWork() {
        while active < maximumConcurrent {
            var selected: Int?
            for offset in 0..<pending.count {
                let index = (nextKind + offset) % pending.count
                if activeByKind[index] < maximumPerKind, pending[index].count > 0 {
                    selected = index
                    break
                }
            }
            guard let index = selected else { return }
            let continuation = pending[index].popFirst()
            active += 1
            activeByKind[index] += 1
            maximumObserved = max(maximumObserved, active)
            nextKind = (index + 1) % pending.count
            continuation.resume()
        }
    }
}
