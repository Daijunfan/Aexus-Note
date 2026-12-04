import Foundation
import AexusCore

struct EditorUnissuedDraftID: Hashable, Sendable {
    let storeEpoch: UUID
    let noteID: UUID
    let generation: UUID
}

enum EditorDraftIdentity: Hashable, Sendable {
    case ticket(EditorWriteTicket)
    case unissued(EditorUnissuedDraftID)

    var noteID: UUID {
        switch self {
        case .ticket(let ticket): return ticket.noteID
        case .unissued(let identity): return identity.noteID
        }
    }
}

/// Main-actor intent. Execution ownership never replaces the latest visible draft.
@MainActor
struct EditorDraftBuffer {
    struct PendingSave: Sendable {
        let ticket: EditorWriteTicket
        let document: NoteDocument
        var retainedCostBytes: Int? = nil
        var lastAdmission: EditorWriteAdmission? = nil
        var failureDescription: String? = nil
    }

    struct UnissuedDraft: Sendable {
        let identity: EditorUnissuedDraftID
        let document: NoteDocument
        var retainedCostBytes: Int? = nil
    }

    struct Snapshot: Sendable {
        let storeEpoch: UUID
        let issuedAnchors: [UUID: PendingSave]
        let unissuedDrafts: [UUID: UnissuedDraft]
    }

    struct PendingState: Sendable {
        let issuedTickets: [UUID: EditorWriteTicket]
        let unissuedDrafts: [UUID: EditorUnissuedDraftID]

        var isEmpty: Bool { issuedTickets.isEmpty && unissuedDrafts.isEmpty }

        var latestIdentities: [UUID: EditorDraftIdentity] {
            var result = issuedTickets.mapValues { EditorDraftIdentity.ticket($0) }
            for (noteID, identity) in unissuedDrafts {
                result[noteID] = .unissued(identity)
            }
            return result
        }
    }

    enum Acknowledgement {
        case ignored
        case latestCommitted(EditorWriteTicket)
        case anchorCommitted(retaining: EditorUnissuedDraftID)
    }

    struct EpochRotation: Sendable {
        let previousEpoch: UUID
        let storeEpoch: UUID
        let promotedTickets: [EditorUnissuedDraftID: EditorWriteTicket]
    }

    enum EpochBoundaryFailure: Error {
        case wrongEpoch
        case acceptedWorkNotDrained
        case incomingRepairPending
        case issuedDraftsRemain
        case unissuedDraftsRemain
        case sequenceNotExhausted
        case noUnissuedDrafts
        case promotionCapacityExhausted
    }

    private struct UndrainedSaveError: LocalizedError {
        var errorDescription: String? {
            L10n.t("仍有笔记未能保存，请重试保存后继续。", "Some notes could not be saved. Retry saving before continuing.")
        }
    }

    private(set) var storeEpoch: UUID
    private(set) var lastIssuedSequence: UInt64
    private var issuedAnchors: [UUID: PendingSave] = [:]
    private var unissuedDrafts: [UUID: UnissuedDraft] = [:]

    init(storeEpoch: UUID = UUID(), lastIssuedSequence: UInt64 = 0) {
        self.storeEpoch = storeEpoch
        self.lastIssuedSequence = lastIssuedSequence
    }

    var hasPendingSaves: Bool { !issuedAnchors.isEmpty || !unissuedDrafts.isEmpty }
    var hasUnissuedDrafts: Bool { !unissuedDrafts.isEmpty }

    var pendingNoteIds: [UUID] {
        Array(Set(issuedAnchors.keys).union(unissuedDrafts.keys))
    }

    var pendingState: PendingState {
        PendingState(
            issuedTickets: issuedAnchors.mapValues(\.ticket),
            unissuedDrafts: unissuedDrafts.mapValues(\.identity)
        )
    }

    func snapshot() -> Snapshot {
        Snapshot(
            storeEpoch: storeEpoch,
            issuedAnchors: issuedAnchors,
            unissuedDrafts: unissuedDrafts
        )
    }

    /// Ordinary autosave must not submit an older anchor behind an unissued edit.
    subscript(noteId: UUID) -> PendingSave? {
        autosaveCandidate(for: noteId)
    }

    func autosaveCandidate(for noteId: UUID) -> PendingSave? {
        guard unissuedDrafts[noteId] == nil else { return nil }
        return issuedAnchors[noteId]
    }

    /// Only an exclusive drain may retry this exact ticket and its original body.
    func issuedAnchor(for noteId: UUID) -> PendingSave? {
        issuedAnchors[noteId]
    }

    func latestDocument(for noteId: UUID) -> NoteDocument? {
        unissuedDrafts[noteId]?.document ?? issuedAnchors[noteId]?.document
    }

    func currentIdentity(for noteId: UUID) -> EditorDraftIdentity? {
        if let unissued = unissuedDrafts[noteId] { return .unissued(unissued.identity) }
        return issuedAnchors[noteId].map { EditorDraftIdentity.ticket($0.ticket) }
    }

    func isCurrentDraft(_ identity: EditorDraftIdentity) -> Bool {
        currentIdentity(for: identity.noteID) == identity
    }

    func isCurrentAutosaveTicket(_ ticket: EditorWriteTicket) -> Bool {
        unissuedDrafts[ticket.noteID] == nil && isCurrentIssuedAnchor(ticket)
    }

    func isCurrentIssuedAnchor(_ ticket: EditorWriteTicket) -> Bool {
        ticket.storeEpoch == storeEpoch && issuedAnchors[ticket.noteID]?.ticket == ticket
    }

    @discardableResult
    mutating func stage(noteId: UUID, document: NoteDocument) -> EditorDraftIdentity {
        guard lastIssuedSequence < UInt64.max else {
            let identity = EditorUnissuedDraftID(
                storeEpoch: storeEpoch, noteID: noteId, generation: UUID()
            )
            unissuedDrafts[noteId] = UnissuedDraft(identity: identity, document: document)
            return .unissued(identity)
        }
        lastIssuedSequence += 1
        let ticket = EditorWriteTicket(
            storeEpoch: storeEpoch, sequence: lastIssuedSequence, noteID: noteId
        )
        issuedAnchors[noteId] = PendingSave(ticket: ticket, document: document)
        return .ticket(ticket)
    }

    /// Cost preparation may finish for a retained anchor; UI metrics still require isCurrentDraft.
    @discardableResult
    mutating func setRetainedCostBytes(_ cost: Int, for identity: EditorDraftIdentity) -> Bool {
        guard cost > 0 else { return false }
        switch identity {
        case .ticket(let ticket):
            guard isCurrentIssuedAnchor(ticket) else { return false }
            issuedAnchors[ticket.noteID]?.retainedCostBytes = cost
        case .unissued(let unissued):
            guard unissuedDrafts[unissued.noteID]?.identity == unissued else { return false }
            unissuedDrafts[unissued.noteID]?.retainedCostBytes = cost
        }
        return true
    }

    /// Diagnostic state only; queue ownership and drain progress come from the coordinator.
    @discardableResult
    mutating func recordAdmission(_ admission: EditorWriteAdmission) -> Bool {
        let ticket: EditorWriteTicket
        switch admission {
        case .accepted(let accepted, _): ticket = accepted
        case .alreadyOwned(let owned): ticket = owned
        case .rejected(let rejected, _): ticket = rejected
        }
        guard isCurrentIssuedAnchor(ticket) else { return false }
        issuedAnchors[ticket.noteID]?.lastAdmission = admission
        return true
    }

    @discardableResult
    mutating func recordFailure(ticket: EditorWriteTicket, description: String) -> Bool {
        guard isCurrentIssuedAnchor(ticket) else { return false }
        issuedAnchors[ticket.noteID]?.failureDescription = String(
            decoding: description.utf8.prefix(2_045), as: UTF8.self
        )
        return true
    }

    /// Call only after durable success. An anchor receipt never clears the unissued overlay.
    @discardableResult
    mutating func acknowledge(ticket: EditorWriteTicket) -> Acknowledgement {
        guard isCurrentIssuedAnchor(ticket) else { return .ignored }
        issuedAnchors.removeValue(forKey: ticket.noteID)
        if let unissued = unissuedDrafts[ticket.noteID] {
            return .anchorCommitted(retaining: unissued.identity)
        }
        return .latestCommitted(ticket)
    }

    func requireDrained() throws {
        guard !hasPendingSaves else { throw UndrainedSaveError() }
    }

    /// The caller has confirmed durable deletion/absence while holding its drain lease.
    mutating func discard(noteId: UUID) {
        issuedAnchors.removeValue(forKey: noteId)
        unissuedDrafts.removeValue(forKey: noteId)
    }

    /// Caller still holds the old coordinator lease and has consumed its complete drain result.
    mutating func promoteUnissuedAfterSuccessfulExclusiveDrain(
        drainedEpoch: UUID,
        acceptedWorkDrained: Bool,
        incomingLinksRepaired: Bool,
        nextEpoch: UUID = UUID()
    ) throws -> EpochRotation {
        try requireEpochBoundary(
            drainedEpoch: drainedEpoch,
            acceptedWorkDrained: acceptedWorkDrained,
            incomingLinksRepaired: incomingLinksRepaired
        )
        guard lastIssuedSequence == UInt64.max else {
            throw EpochBoundaryFailure.sequenceNotExhausted
        }
        guard !unissuedDrafts.isEmpty else { throw EpochBoundaryFailure.noUnissuedDrafts }

        guard nextEpoch != storeEpoch else { throw EpochBoundaryFailure.wrongEpoch }
        var nextSequence: UInt64 = 0
        var nextIssued: [UUID: PendingSave] = [:]
        var promoted: [EditorUnissuedDraftID: EditorWriteTicket] = [:]
        for (noteID, unissued) in unissuedDrafts {
            guard nextSequence < UInt64.max else {
                throw EpochBoundaryFailure.promotionCapacityExhausted
            }
            nextSequence += 1
            let ticket = EditorWriteTicket(
                storeEpoch: nextEpoch, sequence: nextSequence, noteID: noteID
            )
            var pending = PendingSave(ticket: ticket, document: unissued.document)
            pending.retainedCostBytes = unissued.retainedCostBytes
            nextIssued[noteID] = pending
            promoted[unissued.identity] = ticket
        }

        let previousEpoch = storeEpoch
        storeEpoch = nextEpoch
        lastIssuedSequence = nextSequence
        issuedAnchors = nextIssued
        unissuedDrafts.removeAll()
        return EpochRotation(
            previousEpoch: previousEpoch,
            storeEpoch: nextEpoch,
            promotedTickets: promoted
        )
    }

    /// Call after the repository replacement succeeded; never use this to discard dirty input.
    mutating func rotateAfterSuccessfulStoreReplacement(
        drainedEpoch: UUID,
        acceptedWorkDrained: Bool,
        incomingLinksRepaired: Bool,
        nextEpoch: UUID = UUID()
    ) throws -> UUID {
        try requireEpochBoundary(
            drainedEpoch: drainedEpoch,
            acceptedWorkDrained: acceptedWorkDrained,
            incomingLinksRepaired: incomingLinksRepaired
        )
        guard unissuedDrafts.isEmpty else { throw EpochBoundaryFailure.unissuedDraftsRemain }
        guard nextEpoch != storeEpoch else { throw EpochBoundaryFailure.wrongEpoch }
        storeEpoch = nextEpoch
        lastIssuedSequence = 0
        return storeEpoch
    }

    private func requireEpochBoundary(
        drainedEpoch: UUID,
        acceptedWorkDrained: Bool,
        incomingLinksRepaired: Bool
    ) throws {
        guard drainedEpoch == storeEpoch else { throw EpochBoundaryFailure.wrongEpoch }
        guard acceptedWorkDrained else { throw EpochBoundaryFailure.acceptedWorkNotDrained }
        guard incomingLinksRepaired else { throw EpochBoundaryFailure.incomingRepairPending }
        guard issuedAnchors.isEmpty else { throw EpochBoundaryFailure.issuedDraftsRemain }
    }
}
