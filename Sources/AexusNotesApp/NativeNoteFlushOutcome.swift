import Foundation
import AexusCore

struct NativeNoteFlushOutcome: Sendable {
    let pendingRevisions: [UUID: EditorWriteTicket]
    let unissuedDrafts: [UUID: EditorUnissuedDraftID]
    let outcomes: [EditorContentOutcome]
    let attemptedTickets: Set<EditorWriteTicket>
    let acceptedWorkRemaining: Bool
    let incomingLinkRepairPending: Bool
    let incomingLinkRepairFailure: EditorWriteFailure?
    let drainFailure: String?

    var isDrained: Bool {
        pendingRevisions.isEmpty && unissuedDrafts.isEmpty
            && !acceptedWorkRemaining && !incomingLinkRepairPending && drainFailure == nil
    }
}

struct NativeWriteBarrierError: LocalizedError {
    let outcome: NativeNoteFlushOutcome

    var errorDescription: String? {
        outcome.drainFailure ?? outcome.incomingLinkRepairFailure?.description
            ?? L10n.t("仍有笔记未能保存，请重试保存后继续。", "Some notes could not be saved. Retry saving before continuing.")
    }
}

@MainActor
final class NativeWriteBarrierContext {
    enum Phase: Equatable { case draining, mutation }
    var coordinator: NoteWriteCoalescer
    var lease: DrainLease
    var phase: Phase = .draining
    var acceptedDrained = false
    var allowedPendingNoteIDs: Set<UUID> = []
    var attemptedTickets: Set<EditorWriteTicket> = []
    var outcomes: [EditorContentOutcome] = []

    init(coordinator: NoteWriteCoalescer, lease: DrainLease) {
        self.coordinator = coordinator
        self.lease = lease
    }
}

struct NativeWriteGeneration {
    let ticket: EditorWriteTicket
    let catalogGeneration: UUID
}

struct NativeDraftPreparationRequest: Sendable {
    let identity: EditorDraftIdentity
    let document: NoteDocument
    let attachments: [Attachment]
}

struct NativeDraftAttachmentInput: Equatable, Sendable {
    let id: UUID
    let kind: AttachmentKind

    static func capture(_ attachments: [Attachment]) -> [Self] {
        attachments.map { Self(id: $0.id, kind: $0.kind) }
    }
}

struct NativePreparedDraft: Sendable {
    let identity: EditorDraftIdentity
    let attachmentInputs: [NativeDraftAttachmentInput]
    let metrics: DocumentMetrics
    let retainedCostBytes: Int
}

enum NativeDraftPreparation {
    static func prepare(_ request: NativeDraftPreparationRequest) -> NativePreparedDraft {
        let metrics = LinkAndTagParser.analyze(
            document: request.document, attachments: request.attachments
        )
        let contentCost = NotePayloadCost.write(
            document: request.document, plainText: metrics.plainText,
            snippet: metrics.snippet, tags: metrics.tags
        )
        let titleCost = adding(32, max(16, multiplied(metrics.title.utf8.count, 2)))
        let cost = adding(4_096, adding(contentCost, titleCost))
        return NativePreparedDraft(
            identity: request.identity,
            attachmentInputs: NativeDraftAttachmentInput.capture(request.attachments),
            metrics: metrics, retainedCostBytes: cost
        )
    }

    private static func adding(_ lhs: Int, _ rhs: Int) -> Int {
        let result = lhs.addingReportingOverflow(rhs)
        return result.overflow ? Int.max : result.partialValue
    }

    private static func multiplied(_ value: Int, _ multiplier: Int) -> Int {
        let result = value.multipliedReportingOverflow(by: multiplier)
        return result.overflow ? Int.max : result.partialValue
    }
}

/// This existing best-effort side effect finishes on the same worker before its receipt is delivered.
final class NativeAutoVersionSnapshots: @unchecked Sendable {
    private struct Stamp {
        let date: Date
        let characterCount: Int
    }

    private let lock = NSLock()
    private var stamps: [UUID: Stamp] = [:]
    private var versionRefreshNotes: Set<UUID> = []

    func captureIfNeeded(_ receipt: DurableNoteContentReceipt, repository: NoteRepository) {
        let count = receipt.content.characterCount
        guard count > 0 else { return }
        let noteID = receipt.ticket.noteID
        let now = Date()
        lock.lock()
        let previous = stamps[noteID]
        lock.unlock()
        let elapsed = previous.map { now.timeIntervalSince($0.date) >= 600 } ?? true
        let delta = abs(count - (previous?.characterCount ?? 0)) >= 250
        guard (previous == nil && count >= 40) || elapsed || delta else { return }
        guard (try? repository.createVersionSnapshot(for: noteID, reason: "Auto Snapshot")) != nil else {
            return
        }
        lock.lock()
        stamps[noteID] = Stamp(date: now, characterCount: count)
        versionRefreshNotes.insert(noteID)
        lock.unlock()
    }

    func consumeVersionRefresh(noteID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return versionRefreshNotes.remove(noteID) != nil
    }

    func discard(noteID: UUID) {
        lock.lock()
        versionRefreshNotes.remove(noteID)
        stamps.removeValue(forKey: noteID)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        stamps.removeAll()
        versionRefreshNotes.removeAll()
        lock.unlock()
    }
}

@MainActor
final class NativeNotePersistenceState {
    var coalescer: NoteWriteCoalescer?
    var coalescerEpoch: UUID?
    var barrier: NativeWriteBarrierContext?
    var isCapturingNativeDocuments = false
    let versionSnapshots = NativeAutoVersionSnapshots()
    let blockingWorker = NativePersistenceWorker()

    var liveIdentities: [UUID: EditorDraftIdentity] = [:]
    var metricsIdentities: [UUID: EditorDraftIdentity] = [:]
    var writeGenerations: [UUID: NativeWriteGeneration] = [:]
    var autosaveDue: [UUID: EditorDraftIdentity] = [:]
    var capacityWaiting: Set<UUID> = []
    var committedOverlays: [UUID: EditorWriteTicket] = [:]

    var preparationPending: Set<UUID> = []
    var preparingIdentity: EditorDraftIdentity?
    var preparationTask: Task<Void, Never>?
    var preparationTaskID: UUID?

    var projectionPending: Set<UUID> = []
    var followupChanges: NoteContentChange = []
    var followupTask: Task<Void, Never>?
    var followupTaskID: UUID?
    var followupGeneration = UUID()
    var activeContextRequestID = UUID()
    var projectionDormant: Set<UUID> = []
    var dormantFollowupChanges: NoteContentChange = []
    var contextRefreshPending = false
    var dormantContextRefresh = false
    var projectionFailureDescription: String?

    deinit {
        preparationTask?.cancel()
        followupTask?.cancel()
    }
}


/// Synchronous barriers wait on a worker result that never requires MainActor publication.
final class NativePersistenceWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.aexus.notes.native-preparation", qos: .userInitiated)
    private let key = DispatchSpecificKey<Bool>()

    init() { queue.setSpecific(key: key, value: true) }

    func perform<T: Sendable>(_ work: @escaping @Sendable () -> T) -> T {
        if DispatchQueue.getSpecific(key: key) == true { return work() }
        let result = NativePersistenceWorkerResult<T>()
        queue.async { result.finish(work()) }
        return result.wait()
    }
}

private final class NativePersistenceWorkerResult<Value: Sendable>: @unchecked Sendable {
    private let condition = NSCondition()
    private var value: Value?

    func finish(_ value: Value) {
        condition.lock()
        self.value = value
        condition.broadcast()
        condition.unlock()
    }

    func wait() -> Value {
        condition.lock()
        while true {
            if let value {
                condition.unlock()
                return value
            }
            condition.wait()
        }
    }
}

struct NativeProjectionExpectation: Sendable {
    let ticket: EditorWriteTicket
    let catalogGeneration: UUID
    let reference: NoteRowReference?
    let usesUnlockedSession: Bool
}

struct NativeProjectionRequest: Sendable {
    let storeEpoch: UUID
    let generation: UUID
    let catalogEpoch: UUID
    let notes: [UUID: NativeProjectionExpectation]
    let changes: NoteContentChange
    let activeNoteID: UUID?
    let activeNoteGeneration: UUID?
    let activeContextRequestID: UUID?
    let unlockedNoteIDs: Set<UUID>
    let sessionPassword: String?
    let includeDrawio: Bool
}

enum NativeProjectionRead<Value: Sendable>: Sendable {
    case success(Value)
    case failed(String)
}

enum NativeNoteBodyProjection: Sendable {
    case found(stored: Note, unlocked: Note?)
    case missing
    case referenceUnavailable
    case failed(String)
}

struct NativeProjectionResult: Sendable {
    var bodies: [UUID: NativeNoteBodyProjection] = [:]
    var links: NativeProjectionRead<[NoteLink]>?
    var tags: NativeProjectionRead<[(tag: String, count: Int)]>?
    var tasks: NativeProjectionRead<[IndexedNoteTask]>?
    var context: NativeProjectionRead<NoteRepository.NoteContextSnapshot>?
    var versions: NativeProjectionRead<[NoteVersion]>?

    static func load(_ request: NativeProjectionRequest, repository: NoteRepository) -> Self {
        let needsRead = !request.notes.isEmpty || request.activeNoteID != nil
            || !request.changes.intersection([.title, .tags, .outgoingLinks, .tasks]).isEmpty
        guard needsRead else { return Self() }
        do {
            try Task.checkCancellation()
            return try repository.database.readTransaction { _ in
                var result = Self()
                let referenced = request.notes.filter { !$0.value.usesUnlockedSession }
                let references = referenced.values.compactMap(\.reference)
                do {
                    let loaded = try repository.fetchNotes(references: references)
                    for (id, expected) in referenced {
                        guard let reference = expected.reference else {
                            result.bodies[id] = .referenceUnavailable
                            continue
                        }
                        if let note = loaded[reference] {
                            result.bodies[id] = .found(stored: note, unlocked: nil)
                        } else {
                            result.bodies[id] = .missing
                        }
                    }
                } catch {
                    let description = boundedDescription(error)
                    for id in referenced.keys { result.bodies[id] = .failed(description) }
                }
                for (id, expected) in request.notes where expected.usesUnlockedSession {
                    try Task.checkCancellation()
                    result.bodies[id] = loadUnlockedSession(
                        id: id, password: request.sessionPassword, repository: repository
                    )
                }
                try Task.checkCancellation()
                if request.changes.contains(.outgoingLinks) || request.changes.contains(.title) {
                    result.links = read { try repository.fetchAllLinks() }
                }
                if request.changes.contains(.tags) {
                    result.tags = read { try repository.fetchAllTags() }
                }
                try Task.checkCancellation()
                if request.changes.contains(.tasks) {
                    result.tasks = read {
                        try repository.fetchIndexedTasks(
                            categoryId: nil, folderId: nil, includeCompleted: true
                        )
                    }
                }
                if let noteID = request.activeNoteID {
                    try Task.checkCancellation()
                    result.context = read {
                        try repository.fetchNoteContextSnapshot(
                            noteId: noteID, unlockedNoteIds: request.unlockedNoteIDs,
                            includeDrawio: request.includeDrawio
                        )
                    }
                    result.versions = read { try repository.fetchVersions(for: noteID) }
                }
                return result
            }
        } catch {
            return failed(request, description: boundedDescription(error))
        }
    }

    private static func failed(_ request: NativeProjectionRequest, description: String) -> Self {
        var result = Self()
        for id in request.notes.keys { result.bodies[id] = .failed(description) }
        if request.changes.contains(.outgoingLinks) || request.changes.contains(.title) {
            result.links = .failed(description)
        }
        if request.changes.contains(.tags) { result.tags = .failed(description) }
        if request.changes.contains(.tasks) { result.tasks = .failed(description) }
        if request.activeNoteID != nil {
            result.context = .failed(description)
            result.versions = .failed(description)
        }
        return result
    }

    private static func read<Value: Sendable>(_ work: () throws -> Value) -> NativeProjectionRead<Value> {
        do { return .success(try work()) }
        catch { return .failed(boundedDescription(error)) }
    }

    private static func loadUnlockedSession(
        id: UUID, password: String?, repository: NoteRepository
    ) -> NativeNoteBodyProjection {
        do {
            guard let stored = try repository.fetchNote(id: id) else { return .missing }
            guard stored.isLocked, !stored.isDeleted else {
                return .found(stored: stored, unlocked: nil)
            }
            guard let password else { return .failed("The unlocked session is no longer available.") }
            var note = try repository.unlockNote(id: id, password: password)
            let attachments = try repository.fetchAttachments(for: id)
            let metrics = LinkAndTagParser.analyze(document: note.document, attachments: attachments)
            note.title = metrics.title
            note.snippet = metrics.snippet
            note.plainText = metrics.plainText
            note.tags = metrics.tags
            note.hasChecklist = metrics.hasChecklist
            note.hasAttachments = metrics.hasAttachments
            note.hasTables = metrics.hasTables
            note.hasSketches = metrics.hasSketches
            note.hasLinks = metrics.hasLinks
            note.hasMath = metrics.hasMath
            note.wordCount = metrics.wordCount
            note.characterCount = metrics.characterCount
            note.thumbnailAttachmentId = note.thumbnailAttachmentId ?? metrics.thumbnailAttachmentId
            return .found(stored: stored, unlocked: note)
        } catch {
            return .failed(boundedDescription(error))
        }
    }

    private static func boundedDescription(_ error: Error) -> String {
        String(decoding: error.localizedDescription.utf8.prefix(2_045), as: UTF8.self)
    }
}
