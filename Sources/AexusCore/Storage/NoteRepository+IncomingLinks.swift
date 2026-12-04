import Foundation

enum IncomingLinkAttempt {
    case notRequired
    case complete
    case failed(stage: EditorWriteFailure.Stage, error: any Error)
}

/// One repository consumer's bounded, process-local follow-up obligation.
final class IncomingLinkRepairState: @unchecked Sendable {
    fileprivate struct Pending: Sendable {
        let generation: UUID
        let failure: EditorWriteFailure
    }

    private let lock = NSLock()
    private var pending: Pending?

    fileprivate var snapshot: Pending? {
        lock.lock()
        defer { lock.unlock() }
        return pending
    }

    fileprivate func record(_ failure: EditorWriteFailure) {
        let replacement = Pending(generation: UUID(), failure: failure)
        lock.lock()
        pending = replacement
        lock.unlock()
    }

    /// A failure recorded during repair must survive that repair's completion.
    fileprivate func clear(ifGeneration generation: UUID) -> EditorWriteFailure? {
        lock.lock()
        defer { lock.unlock() }
        if pending?.generation == generation {
            pending = nil
        }
        return pending?.failure
    }
}

extension NoteRepository {
    /// Applies only to this repository instance; keep it for the consumer's lifetime.
    public var hasPendingIncomingLinkRepair: Bool {
        incomingLinkRepairState.snapshot != nil
    }

    public var pendingIncomingLinkRepairFailure: EditorWriteFailure? {
        incomingLinkRepairState.snapshot?.failure
    }

    /// Runs one explicit repair pass. It never retries or rewrites committed content.
    public func repairPendingIncomingLinks() -> IncomingLinkFollowup {
        if database.isExecutingWriterTransaction {
            return incomingLinkFollowup(for: recordIncomingLinkFailure(
                stage: .incomingLinkAcquisitionOrCommit,
                error: RepositoryError.invalidOperation(
                    "Incoming-link repair cannot run inside an existing writer transaction."
                )
            ))
        }
        guard let pending = incomingLinkRepairState.snapshot else {
            return .notRequired
        }

        switch runIncomingLinkRefresh(noteID: nil, titleHint: nil) {
        case .complete:
            if let failure = incomingLinkRepairState.clear(ifGeneration: pending.generation) {
                return .failed(failure)
            }
            return .complete
        case .notRequired:
            // A skipped pass cannot discharge an existing repair obligation.
            return .failed(incomingLinkRepairState.snapshot?.failure ?? pending.failure)
        case .failed(let stage, let error):
            return .failed(EditorWriteFailure(stage: stage, description: String(describing: error)))
        }
    }

    func editorIncomingLinkFollowup(noteID: UUID, titleHint: String?) -> IncomingLinkFollowup {
        guard let titleHint else { return .notRequired }
        return incomingLinkFollowup(for: runIncomingLinkRefresh(noteID: noteID, titleHint: titleHint))
    }

    /// Both arguments nil request a full pass; a supplied title is an invalidation hint.
    func runIncomingLinkRefresh(noteID: UUID?, titleHint: String?) -> IncomingLinkAttempt {
        let request: IncomingLinkRequest
        switch (noteID, titleHint) {
        case (nil, nil):
            request = .fullRepair
        case (let noteID?, let titleHint?):
            let title = titleHint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return .notRequired }
            request = .targeted(noteID: noteID, title: title)
        case (_?, nil):
            return .notRequired
        case (nil, _?):
            return recordIncomingLinkFailure(
                stage: .incomingLinkInput,
                error: RepositoryError.invalidOperation(
                    "A targeted incoming-link refresh requires a note ID."
                )
            )
        }

        var phase = EditorWriteFailure.Stage.incomingLinkAcquisitionOrCommit
        do {
            try database.perform { _ in
                guard !database.isExecutingWriterTransaction else {
                    throw RepositoryError.invalidOperation(
                        "Incoming-link refresh cannot run inside an existing writer transaction."
                    )
                }
                try database.inTransaction { conn in
                    phase = .incomingLinkInput
                    switch request {
                    case .targeted(let noteID, let title):
                        try refreshIncomingLinkSources(
                            noteID: noteID, title: title, on: conn, phase: &phase
                        )
                    case .fullRepair:
                        try repairIncomingLinkSources(on: conn, phase: &phase)
                    }
                    // Set only on normal return, including an empty source selection.
                    phase = .incomingLinkAcquisitionOrCommit
                }
            }
            return .complete
        } catch {
            return recordIncomingLinkFailure(stage: phase, error: error)
        }
    }

    private enum IncomingLinkRequest {
        case targeted(noteID: UUID, title: String)
        case fullRepair
    }

    private func incomingLinkFollowup(for attempt: IncomingLinkAttempt) -> IncomingLinkFollowup {
        switch attempt {
        case .notRequired:
            return .notRequired
        case .complete:
            return .complete
        case .failed(let stage, let error):
            return .failed(EditorWriteFailure(stage: stage, description: String(describing: error)))
        }
    }

    private func recordIncomingLinkFailure(
        stage: EditorWriteFailure.Stage,
        error: any Error
    ) -> IncomingLinkAttempt {
        incomingLinkRepairState.record(
            EditorWriteFailure(stage: stage, description: String(describing: error))
        )
        return .failed(stage: stage, error: error)
    }

    private func refreshIncomingLinkSources(
        noteID: UUID,
        title: String,
        on conn: DatabaseConnection,
        phase: inout EditorWriteFailure.Stage
    ) throws {
        let candidateIDs: [UUID] = try conn.query(
            """
            SELECT id, plain_text FROM notes
            WHERE id != ? AND is_deleted = 0 AND is_locked = 0 AND has_links = 1;
            """,
            params: [.uuid(noteID)]
        ) { row -> UUID? in
            guard row.string(1).localizedCaseInsensitiveContains(title) else { return nil }
            return try row.uuid(0)
        }.compactMap { $0 }
        guard !candidateIDs.isEmpty else { return }

        let targets = try Self.fetchActiveNoteLinkTargets(on: conn)
        let sources = try fetchNotes(ids: candidateIDs, includeDeleted: false)
        let updates: [(id: UUID, links: [NoteLink])] = sources.compactMap { source in
            guard !source.isLocked, !source.isDeleted else { return nil }
            return (
                source.id,
                LinkAndTagParser.extractLinks(
                    sourceNoteId: source.id, document: source.document, noteTargets: targets
                )
            )
        }
        guard !updates.isEmpty else { return }

        phase = .incomingLinkPublication
        for update in updates {
            try Self.replaceOutgoingLinks(update.links, for: update.id, on: conn)
        }
    }

    private func repairIncomingLinkSources(
        on conn: DatabaseConnection,
        phase: inout EditorWriteFailure.Stage
    ) throws {
        // Bound decoded source batches; the unchanged ordered title catalogue is shared.
        let batchSize = 128
        var afterRawID: String?
        var targetCatalogue: [(id: UUID, title: String)]?

        while true {
            phase = .incomingLinkInput
            var sql = """
                SELECT id FROM notes
                WHERE is_deleted = 0 AND is_locked = 0 AND has_links = 1
                """
            var params: [SQLiteValue] = []
            if let afterRawID {
                sql += " AND id > ?"
                params.append(.text(afterRawID))
            }
            sql += " ORDER BY id ASC LIMIT \(batchSize);"
            let rawIDs = try conn.query(sql, params: params) { row -> String in
                _ = try row.uuid(0)
                return row.string(0)
            }
            guard !rawIDs.isEmpty else { return }

            let targets: [(id: UUID, title: String)]
            if let targetCatalogue {
                targets = targetCatalogue
            } else {
                targets = try Self.fetchActiveNoteLinkTargets(on: conn)
                targetCatalogue = targets
            }

            let sources = try Self.fetchNotesWithRawIdentity(rawIDs: rawIDs, on: conn)
            for (rawID, source) in sources {
                phase = .incomingLinkInput
                let links = LinkAndTagParser.extractLinks(
                    sourceNoteId: source.id, document: source.document, noteTargets: targets
                )
                phase = .incomingLinkPublication
                // UUID decoding normalizes case; index ownership must retain the stored PK.
                try Self.replaceOutgoingLinks(
                    links, for: source.id, on: conn, rawSourceID: rawID
                )
            }
            afterRawID = rawIDs.last
        }
    }
}
