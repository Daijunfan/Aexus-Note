import Foundation

public enum EditorWriteAdmission: Sendable {
    case accepted(EditorWriteTicket, supersededPending: EditorWriteTicket?)
    case alreadyOwned(EditorWriteTicket)
    case rejected(EditorWriteTicket, reason: AdmissionFailure)
}

public enum AdmissionFailure: Sendable {
    case draining, wrongEpoch, exhaustedSequence, staleTicket, invalidCost
    case activeKeyLimit, inputBudget, completionBudget
}

public struct DrainLease: Sendable {
    fileprivate let owner: UUID
    fileprivate let token: UUID
}

public enum DrainStartFailure: Error, Sendable {
    case alreadyDraining, workerContext, writerContext
}

public enum DrainOperationFailure: Error, Sendable {
    case invalidLease, workerContext, writerContext, operationInProgress
    case acceptedWorkRemaining, wrongEpoch, staleTicket, alreadyAttempted
}

public struct AcceptedDrainResult: Sendable {
    public let outcomes: [EditorContentOutcome]
    public let attemptedTickets: Set<EditorWriteTicket>
}

/// Executes immutable editor snapshots; the caller remains the authority for unsaved drafts.
/// All mutable state is condition-protected. Repository work and notifications run without it.
public final class NoteWriteCoalescer: @unchecked Sendable {
    private final class Entry {
        var pending: EditorContentWrite?
        var failed: EditorContentWrite?
        var isInFlight = false
        var terminalCount = 0
        var latestSequence: UInt64

        init(sequence: UInt64) {
            latestSequence = sequence
        }
    }

    private struct Completion {
        let outcome: EditorContentOutcome
        let cost: Int
    }

    private final class DrainState {
        let token: UUID
        let attemptedTickets: Set<EditorWriteTicket>
        var acceptedDrained = false
        var isBusy = false

        init(token: UUID, attemptedTickets: Set<EditorWriteTicket>) {
            self.token = token
            self.attemptedTickets = attemptedTickets
        }
    }

    private let storeEpoch: UUID
    private let owner = UUID()
    private let database: DatabaseManager
    private let maximumActiveNotes: Int
    private let maximumRetainedInputBytes: Int
    private let maximumRetainedCompletionBytes: Int
    private let maximumCompletions: Int
    private let commit: @Sendable (EditorContentWrite) -> EditorContentOutcome
    private let onCompletion: @Sendable () async -> Void
    private let condition = NSCondition()
    private let worker = DispatchQueue(label: "com.aexus.notes.editor-writes", qos: .userInitiated)
    private let workerKey = DispatchSpecificKey<UInt8>()

    private var entries: [UUID: Entry] = [:]
    private var pendingOrder: [UUID] = []
    private var inFlight: EditorContentWrite?
    private var completions: [Completion] = []
    private var retainedInputBytes = 0
    // Includes reservations for runnable work, not only completed mailbox entries.
    private var retainedCompletionBytes = 0
    private var reservedCompletionCount = 0
    private var pumpScheduled = false
    private var directCommitInProgress = false
    private var drain: DrainState?
    private var notificationTaskActive = false
    private var notificationRequested = false

    public init(
        storeEpoch: UUID,
        database: DatabaseManager,
        maximumActiveNotes: Int = 64,
        maximumRetainedInputBytes: Int = 16 * 1024 * 1024,
        maximumRetainedCompletionBytes: Int = 32 * 1024 * 1024,
        maximumCompletions: Int = 128,
        commit: @escaping @Sendable (EditorContentWrite) -> EditorContentOutcome,
        onCompletion: @escaping @Sendable () async -> Void = {}
    ) {
        self.storeEpoch = storeEpoch
        self.database = database
        self.maximumActiveNotes = max(1, maximumActiveNotes)
        self.maximumRetainedInputBytes = max(1, maximumRetainedInputBytes)
        self.maximumRetainedCompletionBytes = max(1, maximumRetainedCompletionBytes)
        self.maximumCompletions = max(1, maximumCompletions)
        self.commit = commit
        self.onCompletion = onCompletion
        worker.setSpecific(key: workerKey, value: 1)
    }

    public var hasAcceptedWork: Bool {
        condition.lock()
        defer { condition.unlock() }
        return pumpScheduled || inFlight != nil || !pendingOrder.isEmpty || directCommitInProgress
    }

    /// Call from the draft owner's serial context after checking that this is its latest ticket.
    public func submit(_ write: EditorContentWrite) -> EditorWriteAdmission {
        var retired: [EditorContentWrite] = []
        condition.lock()
        let admission = admitLocked(write, retired: &retired)
        let startPump = !pumpScheduled && !pendingOrder.isEmpty
        if startPump { pumpScheduled = true }
        condition.unlock()
        if startPump {
            worker.async { [self] in pump() }
        }
        withExtendedLifetime(retired) {}
        return admission
    }

    private func admitLocked(
        _ write: EditorContentWrite, retired: inout [EditorContentWrite]
    ) -> EditorWriteAdmission {
        let ticket = write.ticket
        guard ticket.storeEpoch == storeEpoch else {
            return .rejected(ticket, reason: .wrongEpoch)
        }
        guard drain == nil else { return .rejected(ticket, reason: .draining) }
        guard write.retainedCostBytes > 0 else {
            return .rejected(ticket, reason: .invalidCost)
        }
        let previous = entries[ticket.noteID]
        if previous?.pending?.ticket == ticket || inFlight?.ticket == ticket ||
            completions.contains(where: { Self.ticket(of: $0.outcome) == ticket }) {
            return .alreadyOwned(ticket)
        }
        if let previous, ticket.sequence < previous.latestSequence {
            return .rejected(ticket, reason: .staleTicket)
        }
        guard previous != nil || entries.count < maximumActiveNotes else {
            return .rejected(ticket, reason: .activeKeyLimit)
        }

        let oldPending = previous?.pending
        let oldFailed = previous?.failed
        let oldInputCost = (oldPending?.retainedCostBytes ?? 0) + (oldFailed?.retainedCostBytes ?? 0)
        let remainingInputCost = retainedInputBytes - oldInputCost
        guard write.retainedCostBytes <= maximumRetainedInputBytes - remainingInputCost else {
            return .rejected(ticket, reason: .inputBudget)
        }
        let oldCompletionCost = oldPending.map(Self.completionCost) ?? 0
        let remainingCompletionCost = retainedCompletionBytes - oldCompletionCost
        let remainingCompletionCount = reservedCompletionCount - (oldPending == nil ? 0 : 1)
        let completionCost = Self.completionCost(write)
        guard remainingCompletionCount < maximumCompletions,
              completionCost <= maximumRetainedCompletionBytes - remainingCompletionCost else {
            return .rejected(ticket, reason: .completionBudget)
        }

        let entry = previous ?? Entry(sequence: ticket.sequence)
        if let oldPending { retired.append(oldPending) }
        if let oldFailed { retired.append(oldFailed) }
        entry.pending = write
        entry.failed = nil
        entry.latestSequence = ticket.sequence
        entries[ticket.noteID] = entry
        if oldPending == nil { pendingOrder.append(ticket.noteID) }
        retainedInputBytes = remainingInputCost + write.retainedCostBytes
        retainedCompletionBytes = remainingCompletionCost + completionCost
        reservedCompletionCount = remainingCompletionCount + 1
        return .accepted(ticket, supersededPending: oldPending?.ticket)
    }

    /// During an exclusive drain, its caller owns all terminal outcomes.
    public func takeCompletions() -> [EditorContentOutcome] {
        condition.lock()
        guard drain == nil else {
            condition.unlock()
            return []
        }
        let ready = takeCompletionsLocked()
        notificationRequested = false
        condition.unlock()
        return ready.map(\.outcome)
    }

    public func beginDrain() -> Result<DrainLease, DrainStartFailure> {
        if isOnWorker { return .failure(.workerContext) }
        if database.isExecutingOnWriterQueue { return .failure(.writerContext) }
        condition.lock()
        defer { condition.unlock() }
        guard drain == nil else { return .failure(.alreadyDraining) }
        var attempted = Set(pendingOrder.compactMap { entries[$0]?.pending?.ticket })
        if let inFlight { attempted.insert(inFlight.ticket) }
        let token = UUID()
        drain = DrainState(token: token, attemptedTickets: attempted)
        return .success(DrainLease(owner: owner, token: token))
    }

    public func drainAccepted(_ lease: DrainLease) throws -> AcceptedDrainResult {
        try checkDrainContext()
        condition.lock()
        guard let state = validDrainLocked(lease) else {
            condition.unlock()
            throw DrainOperationFailure.invalidLease
        }
        guard !state.isBusy else {
            condition.unlock()
            throw DrainOperationFailure.operationInProgress
        }
        state.isBusy = true
        while pumpScheduled || inFlight != nil || !pendingOrder.isEmpty {
            condition.wait()
        }
        let ready = takeCompletionsLocked()
        state.acceptedDrained = true
        state.isBusy = false
        notificationRequested = false
        let attempted = state.attemptedTickets
        condition.broadcast()
        condition.unlock()
        return AcceptedDrainResult(outcomes: ready.map(\.outcome), attemptedTickets: attempted)
    }

    /// The caller retains this snapshot, including an oversized or failed direct attempt.
    public func commitWhileDraining(
        _ write: EditorContentWrite, lease: DrainLease
    ) throws -> EditorContentOutcome {
        try checkDrainContext()
        guard write.ticket.storeEpoch == storeEpoch else {
            throw DrainOperationFailure.wrongEpoch
        }
        var retired: EditorContentWrite?
        condition.lock()
        guard let state = validDrainLocked(lease) else {
            condition.unlock()
            throw DrainOperationFailure.invalidLease
        }
        guard !state.isBusy else {
            condition.unlock()
            throw DrainOperationFailure.operationInProgress
        }
        guard state.acceptedDrained, !pumpScheduled, inFlight == nil, pendingOrder.isEmpty else {
            condition.unlock()
            throw DrainOperationFailure.acceptedWorkRemaining
        }
        guard !state.attemptedTickets.contains(write.ticket) else {
            condition.unlock()
            throw DrainOperationFailure.alreadyAttempted
        }
        if let entry = entries[write.ticket.noteID] {
            guard write.ticket.sequence >= entry.latestSequence else {
                condition.unlock()
                throw DrainOperationFailure.staleTicket
            }
            retired = entry.failed
            if let retired { retainedInputBytes -= retired.retainedCostBytes }
            entry.failed = nil
            removeEmptyEntryLocked(write.ticket.noteID)
        }
        state.isBusy = true
        directCommitInProgress = true
        condition.unlock()

        let outcome = worker.sync { performCommit(write) }

        condition.lock()
        directCommitInProgress = false
        state.isBusy = false
        condition.broadcast()
        condition.unlock()
        withExtendedLifetime(retired) {}
        return outcome
    }

    /// Retires failed input after confirmed durable deletion or authoritative restoration of this note.
    /// The caller must hold this same lease across that lifecycle change and drain all accepted outcomes.
    /// Unconfirmed or capacity-driven discards are not permitted.
    @discardableResult
    public func retireFailedWriteAfterConfirmedLifecycleChange(
        noteID: UUID, lease: DrainLease
    ) throws -> EditorWriteTicket? {
        try checkDrainContext()
        var retired: EditorContentWrite?
        condition.lock()
        guard let state = validDrainLocked(lease) else {
            condition.unlock()
            throw DrainOperationFailure.invalidLease
        }
        guard !state.isBusy else {
            condition.unlock()
            throw DrainOperationFailure.operationInProgress
        }
        guard state.acceptedDrained, !pumpScheduled, inFlight == nil,
              pendingOrder.isEmpty, !directCommitInProgress, completions.isEmpty,
              (entries[noteID]?.terminalCount ?? 0) == 0 else {
            condition.unlock()
            throw DrainOperationFailure.acceptedWorkRemaining
        }
        if let entry = entries[noteID] {
            retired = entry.failed
            if let retired { retainedInputBytes -= retired.retainedCostBytes }
            entry.failed = nil
            removeEmptyEntryLocked(noteID)
        }
        let ticket = retired?.ticket
        condition.unlock()
        withExtendedLifetime(retired) {}
        return ticket
    }

    public func endDrain(_ lease: DrainLease) throws {
        try checkDrainContext()
        condition.lock()
        guard let state = validDrainLocked(lease) else {
            condition.unlock()
            throw DrainOperationFailure.invalidLease
        }
        guard !state.isBusy else {
            condition.unlock()
            throw DrainOperationFailure.operationInProgress
        }
        drain = nil
        let notify = requestNotificationLocked()
        condition.broadcast()
        condition.unlock()
        if notify { startNotificationTask() }
    }

    private var isOnWorker: Bool {
        DispatchQueue.getSpecific(key: workerKey) != nil
    }

    private func checkDrainContext() throws {
        if isOnWorker { throw DrainOperationFailure.workerContext }
        if database.isExecutingOnWriterQueue { throw DrainOperationFailure.writerContext }
    }

    private func validDrainLocked(_ lease: DrainLease) -> DrainState? {
        guard lease.owner == owner, let drain, drain.token == lease.token else { return nil }
        return drain
    }

    private func pump() {
        while true {
            condition.lock()
            guard !pendingOrder.isEmpty else {
                pumpScheduled = false
                condition.broadcast()
                condition.unlock()
                return
            }
            let noteID = pendingOrder.removeFirst()
            guard let entry = entries[noteID], let write = entry.pending else {
                // The order and dictionary are mutated together under this condition.
                condition.unlock()
                continue
            }
            entry.pending = nil
            entry.isInFlight = true
            inFlight = write
            condition.unlock()

            let outcome = performCommit(write)

            condition.lock()
            entry.isInFlight = false
            inFlight = nil
            if case .committed = outcome {
                retainedInputBytes -= write.retainedCostBytes
            } else if entry.pending == nil {
                entry.failed = write
            } else {
                retainedInputBytes -= write.retainedCostBytes
            }
            completions.append(Completion(outcome: outcome, cost: Self.completionCost(write)))
            entry.terminalCount += 1
            let notify = requestNotificationLocked()
            condition.broadcast()
            condition.unlock()
            if notify { startNotificationTask() }
            withExtendedLifetime(write) {}
        }
    }

    private func performCommit(_ write: EditorContentWrite) -> EditorContentOutcome {
        let outcome = commit(write)
        guard Self.ticket(of: outcome) == write.ticket else {
            return .unconfirmed(
                write.ticket,
                EditorWriteFailure(
                    stage: .primaryTransaction,
                    description: "Persistence returned an outcome for a different editor ticket."
                )
            )
        }
        return outcome
    }

    private func takeCompletionsLocked() -> [Completion] {
        let ready = completions
        completions = []
        for completion in ready {
            let noteID = Self.ticket(of: completion.outcome).noteID
            entries[noteID]?.terminalCount -= 1
            retainedCompletionBytes -= completion.cost
            reservedCompletionCount -= 1
            removeEmptyEntryLocked(noteID)
        }
        condition.broadcast()
        return ready
    }

    private func removeEmptyEntryLocked(_ noteID: UUID) {
        guard let entry = entries[noteID],
              entry.pending == nil, entry.failed == nil,
              !entry.isInFlight, entry.terminalCount == 0 else { return }
        entries.removeValue(forKey: noteID)
    }

    private static func completionCost(_ write: EditorContentWrite) -> Int {
        max(4096, write.retainedCostBytes)
    }

    private static func ticket(of outcome: EditorContentOutcome) -> EditorWriteTicket {
        switch outcome {
        case .committed(let receipt, _): return receipt.ticket
        case .unconfirmed(let ticket, _), .rejected(let ticket, _): return ticket
        }
    }

    private func requestNotificationLocked() -> Bool {
        notificationRequested = true
        guard drain == nil, !notificationTaskActive else { return false }
        notificationTaskActive = true
        return true
    }

    private func startNotificationTask() {
        Task.detached(priority: .userInitiated) { [self] in
            while consumeNotificationRequest() {
                await onCompletion()
            }
        }
    }

    // A synchronous helper keeps NSCondition locking outside asynchronous contexts.
    private func consumeNotificationRequest() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard notificationRequested else {
            notificationTaskActive = false
            return false
        }
        notificationRequested = false
        return true
    }
}
