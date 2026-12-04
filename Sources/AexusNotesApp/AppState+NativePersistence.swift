import Foundation
import AexusCore

@MainActor
extension AppState {
    // MARK: Deferred preparation and queue admission

    func enqueueNativeDraftPreparation(noteId: UUID) {
        guard pendingDocumentSaves.currentIdentity(for: noteId) != nil else { return }
        if nativePersistence.preparingIdentity == pendingDocumentSaves.currentIdentity(for: noteId) { return }
        nativePersistence.preparationPending.insert(noteId)
        guard nativePersistence.preparationTask == nil else { return }
        let taskID = UUID()
        nativePersistence.preparationTaskID = taskID
        nativePersistence.preparationTask = Task { [weak self] in
            while !Task.isCancelled,
                  let request = self?.takeNativePreparationRequest(taskID: taskID) {
                let worker = Task.detached(priority: .userInitiated) {
                    NativeDraftPreparation.prepare(request)
                }
                let prepared = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else { worker.cancel(); break }
                self?.finishNativePreparation(prepared, taskID: taskID)
            }
            self?.finishNativePreparationPump(taskID: taskID)
        }
    }

    private func takeNativePreparationRequest(taskID: UUID) -> NativeDraftPreparationRequest? {
        guard nativePersistence.preparationTaskID == taskID else { return nil }
        while let noteId = nativePersistence.preparationPending.first {
            nativePersistence.preparationPending.remove(noteId)
            guard let identity = pendingDocumentSaves.currentIdentity(for: noteId),
                  let document = pendingDocumentSaves.latestDocument(for: noteId) else { continue }
            nativePersistence.preparingIdentity = identity
            return NativeDraftPreparationRequest(
                identity: identity, document: document, attachments: attachmentsByNoteId[noteId] ?? []
            )
        }
        return nil
    }

    private func finishNativePreparation(_ prepared: NativePreparedDraft, taskID: UUID) {
        guard nativePersistence.preparationTaskID == taskID else { return }
        nativePersistence.preparingIdentity = nil
        guard pendingDocumentSaves.isCurrentDraft(prepared.identity) else { return }
        guard publishPreparedNativeDraft(prepared) else { return }
        let noteId = prepared.identity.noteID
        if nativePersistence.autosaveDue[noteId] == prepared.identity {
            submitNativeAutosave(noteId: noteId)
        }
    }

    private func finishNativePreparationPump(taskID: UUID) {
        guard nativePersistence.preparationTaskID == taskID else { return }
        nativePersistence.preparationTask = nil
        nativePersistence.preparationTaskID = nil
        nativePersistence.preparingIdentity = nil
        if let next = nativePersistence.preparationPending.first {
            enqueueNativeDraftPreparation(noteId: next)
        }
    }

    func submitNativeAutosave(noteId: UUID) {
        guard let identity = pendingDocumentSaves.currentIdentity(for: noteId),
              nativePersistence.autosaveDue[noteId] == identity else { return }
        guard nativePersistence.barrier == nil else {
            nativePersistence.capacityWaiting.insert(noteId)
            return
        }
        guard let pending = pendingDocumentSaves.autosaveCandidate(for: noteId) else {
            nativePersistence.autosaveDue.removeValue(forKey: noteId)
            _ = flushNativeNoteWritesReportingOutcome()
            return
        }
        let isLocked = unlockedNoteCache[noteId]?.isLocked == true
        if isLocked {
            nativePersistence.autosaveDue.removeValue(forKey: noteId)
            commitDocumentSave(noteId: noteId)
            return
        }
        guard let cost = pending.retainedCostBytes else {
            enqueueNativeDraftPreparation(noteId: noteId)
            return
        }
        // A single oversized input remains caller-owned and uses the checked direct path.
        if cost > 16 * 1024 * 1024 {
            nativePersistence.autosaveDue.removeValue(forKey: noteId)
            _ = flushNativeNoteWritesReportingOutcome()
            return
        }
        do {
            let coordinator = try nativeWriteCoalescer()
            guard pendingDocumentSaves.isCurrentAutosaveTicket(pending.ticket) else { return }
            let generation = nativeNoteCatalogGeneration(for: noteId)
            let admission = coordinator.submit(EditorContentWrite(
                ticket: pending.ticket, document: pending.document, retainedCostBytes: cost
            ))
            pendingDocumentSaves.recordAdmission(admission)
            switch admission {
            case .accepted:
                nativePersistence.writeGenerations[noteId] = NativeWriteGeneration(
                    ticket: pending.ticket, catalogGeneration: generation
                )
                nativePersistence.capacityWaiting.remove(noteId)
            case .alreadyOwned:
                if nativePersistence.writeGenerations[noteId]?.ticket != pending.ticket {
                    nativePersistence.writeGenerations[noteId] = NativeWriteGeneration(
                        ticket: pending.ticket, catalogGeneration: generation
                    )
                }
                nativePersistence.capacityWaiting.remove(noteId)
            case .rejected(_, let reason):
                switch reason {
                case .activeKeyLimit, .inputBudget, .completionBudget, .draining:
                    nativePersistence.capacityWaiting.insert(noteId)
                case .wrongEpoch, .staleTicket, .exhaustedSequence, .invalidCost:
                    nativePersistence.capacityWaiting.remove(noteId)
                    nativePersistence.autosaveDue.removeValue(forKey: noteId)
                    pendingDocumentSaves.recordFailure(
                        ticket: pending.ticket, description: String(describing: reason)
                    )
                }
            }
        } catch {
            showNativeSaveFailure(error.localizedDescription)
        }
    }

    private func makeNativeWriteCoalescer(epoch: UUID) throws -> NoteWriteCoalescer {
        let repository = try requireRepository()
        let snapshots = nativePersistence.versionSnapshots
        return NoteWriteCoalescer(
            storeEpoch: epoch,
            database: repository.database,
            commit: { write in
                let outcome = repository.saveEditorContent(write)
                if case .committed(let receipt, _) = outcome {
                    snapshots.captureIfNeeded(receipt, repository: repository)
                }
                return outcome
            },
            onCompletion: { [weak self] in
                await self?.consumeNativeWriteCompletions()
            }
        )
    }

    private func nativeWriteCoalescer() throws -> NoteWriteCoalescer {
        if let coordinator = nativePersistence.coalescer {
            guard nativePersistence.coalescerEpoch == pendingDocumentSaves.storeEpoch else {
                throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(
                    drainFailure: "Native writer epoch does not match the draft store."
                ))
            }
            return coordinator
        }
        let coordinator = try makeNativeWriteCoalescer(epoch: pendingDocumentSaves.storeEpoch)
        nativePersistence.coalescer = coordinator
        nativePersistence.coalescerEpoch = pendingDocumentSaves.storeEpoch
        return coordinator
    }

    private func consumeNativeWriteCompletions() {
        guard nativePersistence.barrier == nil, let coordinator = nativePersistence.coalescer else { return }
        for outcome in coordinator.takeCompletions() { consumeNativeContentOutcome(outcome) }
        retryNativeCapacityWaiters()
    }

    private func retryNativeCapacityWaiters() {
        guard nativePersistence.barrier == nil else { return }
        let waiting = nativePersistence.capacityWaiting
        nativePersistence.capacityWaiting.removeAll()
        for noteId in waiting {
            guard let identity = pendingDocumentSaves.currentIdentity(for: noteId),
                  nativePersistence.autosaveDue[noteId] == identity,
                  pendingDocumentSaves.autosaveCandidate(for: noteId) != nil else { continue }
            submitNativeAutosave(noteId: noteId)
        }
    }

    func beginNativeActiveContextRequest() -> UUID {
        let requestID = UUID()
        nativePersistence.activeContextRequestID = requestID
        return requestID
    }

    func isCurrentNativeActiveContextRequest(_ requestID: UUID) -> Bool {
        nativePersistence.activeContextRequestID == requestID
    }

    // MARK: Checked, exclusive barriers

    func withNativeWriteBarrier<T>(_ body: () throws -> T) throws -> T {
        try performNativeWriteBarrier(allowingPendingNoteIDs: [], body).value
    }

    /// Only explicit deletion/restoration may retain these targets while all other notes drain.
    func withNativeNoteLifecycleBarrier<T>(
        allowingPendingNoteIDs: Set<UUID>,
        _ body: () throws -> T
    ) throws -> T {
        try performNativeWriteBarrier(
            allowingPendingNoteIDs: allowingPendingNoteIDs, body
        ).value
    }

    func performNativeWriteBarrier<T>(
        allowingPendingNoteIDs: Set<UUID>,
        _ body: () throws -> T
    ) throws -> (value: T, outcome: NativeNoteFlushOutcome) {
        if let context = nativePersistence.barrier {
            guard context.phase == .mutation else {
                throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(
                    context: context, drainFailure: "A native write drain is already executing."
                ))
            }
            let previousAllowance = context.allowedPendingNoteIDs
            context.allowedPendingNoteIDs.formUnion(allowingPendingNoteIDs)
            defer {
                context.allowedPendingNoteIDs = previousAllowance
                context.phase = .mutation
            }
            let before = drainNativeWriteContext(context)
            guard nativeOutcomeAllowsMutation(before, allowing: context.allowedPendingNoteIDs) else {
                throw NativeWriteBarrierError(outcome: before)
            }
            context.phase = .mutation
            let value = try body()
            let after = drainNativeWriteContext(context)
            context.phase = .mutation
            guard nativeOutcomeAllowsMutation(after, allowing: context.allowedPendingNoteIDs) else {
                throw NativeWriteBarrierError(outcome: after)
            }
            return (value, after)
        }

        guard !nativePersistence.isCapturingNativeDocuments else {
            throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(
                drainFailure: "Native editor capture is already in progress."
            ))
        }
        nativePersistence.isCapturingNativeDocuments = true
        let captureFailure = NativeEditorFlush.capturePendingDocumentChanges()
        nativePersistence.isCapturingNativeDocuments = false
        if let captureFailure {
            throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(drainFailure: captureFailure))
        }

        let coordinator: NoteWriteCoalescer
        let lease: DrainLease
        do {
            coordinator = try nativeWriteCoalescer()
            lease = try coordinator.beginDrain().get()
        } catch {
            throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(
                drainFailure: error.localizedDescription
            ))
        }
        let context = NativeWriteBarrierContext(coordinator: coordinator, lease: lease)
        context.allowedPendingNoteIDs = allowingPendingNoteIDs
        nativePersistence.barrier = context
        do {
            let before = drainNativeWriteContext(context)
            guard nativeOutcomeAllowsMutation(before, allowing: allowingPendingNoteIDs) else {
                throw NativeWriteBarrierError(outcome: before)
            }
            context.phase = .mutation
            let value = try body()
            let after = drainNativeWriteContext(context)
            guard nativeOutcomeAllowsMutation(after, allowing: allowingPendingNoteIDs) else {
                throw NativeWriteBarrierError(outcome: after)
            }
            try context.coordinator.endDrain(context.lease)
            nativePersistence.barrier = nil
            retryNativeCapacityWaiters()
            return (value, after)
        } catch {
            let primary = error
            do {
                try context.coordinator.endDrain(context.lease)
            } catch {
                nativePersistence.barrier = nil
                throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(
                    context: context,
                    drainFailure: "\(primary.localizedDescription); \(error.localizedDescription)"
                ))
            }
            nativePersistence.barrier = nil
            throw primary
        }
    }

    private func nativeOutcomeAllowsMutation(
        _ outcome: NativeNoteFlushOutcome,
        allowing noteIds: Set<UUID>
    ) -> Bool {
        Set(outcome.pendingRevisions.keys).subtracting(noteIds).isEmpty
            && Set(outcome.unissuedDrafts.keys).subtracting(noteIds).isEmpty
            && !outcome.acceptedWorkRemaining && !outcome.incomingLinkRepairPending
            && outcome.drainFailure == nil
    }

    @discardableResult
    func flushNativeNoteWritesReportingOutcome() -> NativeNoteFlushOutcome {
        do {
            return try performNativeWriteBarrier(allowingPendingNoteIDs: []) {}.outcome
        } catch let error as NativeWriteBarrierError {
            return error.outcome
        } catch {
            return nativeNoteFlushOutcome(drainFailure: error.localizedDescription)
        }
    }

    func nativeNoteFlushOutcome(
        context: NativeWriteBarrierContext? = nil,
        drainFailure: String? = nil
    ) -> NativeNoteFlushOutcome {
        let pending = pendingDocumentSaves.pendingState
        return NativeNoteFlushOutcome(
            pendingRevisions: pending.issuedTickets,
            unissuedDrafts: pending.unissuedDrafts,
            outcomes: context?.outcomes ?? [],
            attemptedTickets: context?.attemptedTickets ?? [],
            acceptedWorkRemaining: (context?.coordinator ?? nativePersistence.coalescer)?.hasAcceptedWork ?? false,
            incomingLinkRepairPending: repository?.hasPendingIncomingLinkRepair ?? false,
            incomingLinkRepairFailure: repository?.pendingIncomingLinkRepairFailure,
            drainFailure: drainFailure
        )
    }

    private func drainNativeWriteContext(_ context: NativeWriteBarrierContext) -> NativeNoteFlushOutcome {
        context.phase = .draining
        reconcileNativeCommittedOverlays()
        for task in pendingSaveTasks.values { task.cancel() }
        pendingSaveTasks.removeAll()
        let snapshot = pendingDocumentSaves.snapshot()
        do {
            if !context.acceptedDrained {
                let accepted = try context.coordinator.drainAccepted(context.lease)
                context.acceptedDrained = true
                context.attemptedTickets.formUnion(accepted.attemptedTickets)
                for outcome in accepted.outcomes {
                    context.outcomes.append(outcome)
                    consumeNativeContentOutcome(outcome)
                }
            }
            try commitNativeAnchors(snapshot, context: context)
            if let repository, repository.hasPendingIncomingLinkRepair {
                let result = nativePersistence.blockingWorker.perform {
                    repository.repairPendingIncomingLinks()
                }
                recordNativeRepairResult(result)
            }

            if pendingDocumentSaves.hasUnissuedDrafts,
               pendingDocumentSaves.pendingState.issuedTickets.isEmpty,
               !context.coordinator.hasAcceptedWork,
               repository?.hasPendingIncomingLinkRepair != true {
                try promoteNativeUnissuedDrafts(context: context)
                try commitNativeAnchors(pendingDocumentSaves.snapshot(), context: context)
                if let repository, repository.hasPendingIncomingLinkRepair {
                    let result = nativePersistence.blockingWorker.perform {
                        repository.repairPendingIncomingLinks()
                    }
                    recordNativeRepairResult(result)
                }
            }
            return nativeNoteFlushOutcome(context: context)
        } catch {
            return nativeNoteFlushOutcome(context: context, drainFailure: error.localizedDescription)
        }
    }

    private func commitNativeAnchors(
        _ snapshot: EditorDraftBuffer.Snapshot,
        context: NativeWriteBarrierContext
    ) throws {
        guard snapshot.storeEpoch == pendingDocumentSaves.storeEpoch else { return }
        for (noteId, captured) in snapshot.issuedAnchors {
            guard !context.allowedPendingNoteIDs.contains(noteId),
                  pendingDocumentSaves.isCurrentIssuedAnchor(captured.ticket),
                  !context.attemptedTickets.contains(captured.ticket),
                  let current = pendingDocumentSaves.issuedAnchor(for: noteId) else { continue }
            context.attemptedTickets.insert(current.ticket)
            let isLocked = unlockedNoteCache[noteId]?.isLocked == true
            if isLocked {
                commitNativeLockedDraft(current)
                continue
            }
            let cost: Int
            if let preparedCost = current.retainedCostBytes {
                cost = preparedCost
            } else {
                let request = NativeDraftPreparationRequest(
                    identity: .ticket(current.ticket), document: current.document,
                    attachments: attachmentsByNoteId[noteId] ?? []
                )
                let prepared = nativePersistence.blockingWorker.perform {
                    NativeDraftPreparation.prepare(request)
                }
                cost = prepared.retainedCostBytes
                pendingDocumentSaves.setRetainedCostBytes(cost, for: .ticket(current.ticket))
            }
            guard pendingDocumentSaves.isCurrentIssuedAnchor(current.ticket) else { continue }
            nativePersistence.writeGenerations[noteId] = NativeWriteGeneration(
                ticket: current.ticket, catalogGeneration: nativeNoteCatalogGeneration(for: noteId)
            )
            let outcome = try context.coordinator.commitWhileDraining(
                EditorContentWrite(ticket: current.ticket, document: current.document, retainedCostBytes: cost),
                lease: context.lease
            )
            context.outcomes.append(outcome)
            consumeNativeContentOutcome(outcome)
        }
    }

    private func promoteNativeUnissuedDrafts(context: NativeWriteBarrierContext) throws {
        let previousEpoch = pendingDocumentSaves.storeEpoch
        let nextEpoch = UUID()
        let nextCoordinator = try makeNativeWriteCoalescer(epoch: nextEpoch)
        let nextLease = try nextCoordinator.beginDrain().get()
        do {
            let rotation = try pendingDocumentSaves.promoteUnissuedAfterSuccessfulExclusiveDrain(
                drainedEpoch: previousEpoch,
                acceptedWorkDrained: context.acceptedDrained && !context.coordinator.hasAcceptedWork,
                incomingLinksRepaired: repository?.hasPendingIncomingLinkRepair != true,
                nextEpoch: nextEpoch
            )
            for (oldIdentity, ticket) in rotation.promotedTickets {
                if nativePersistence.liveIdentities[ticket.noteID] == .unissued(oldIdentity) {
                    nativePersistence.liveIdentities[ticket.noteID] = .ticket(ticket)
                }
                if nativePersistence.metricsIdentities[ticket.noteID] == .unissued(oldIdentity) {
                    nativePersistence.metricsIdentities[ticket.noteID] = .ticket(ticket)
                }
                nativePersistence.autosaveDue[ticket.noteID] = .ticket(ticket)
            }
        } catch {
            try? nextCoordinator.endDrain(nextLease)
            throw error
        }
        let previousCoordinator = context.coordinator
        let previousLease = context.lease
        context.coordinator = nextCoordinator
        context.lease = nextLease
        context.acceptedDrained = false
        nativePersistence.coalescer = nextCoordinator
        nativePersistence.coalescerEpoch = nextEpoch
        try previousCoordinator.endDrain(previousLease)
        let accepted = try nextCoordinator.drainAccepted(nextLease)
        context.acceptedDrained = true
        context.attemptedTickets.formUnion(accepted.attemptedTickets)
        for outcome in accepted.outcomes {
            context.outcomes.append(outcome)
            consumeNativeContentOutcome(outcome)
        }
    }

    func rotateNativePersistenceAfterSuccessfulStoreReplacement() throws {
        guard let context = nativePersistence.barrier, context.phase == .mutation else {
            throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(
                drainFailure: "Store replacement requires an exclusive native write barrier."
            ))
        }
        let previousEpoch = pendingDocumentSaves.storeEpoch
        let nextEpoch = UUID()
        let nextCoordinator = try makeNativeWriteCoalescer(epoch: nextEpoch)
        let nextLease = try nextCoordinator.beginDrain().get()
        do {
            _ = try pendingDocumentSaves.rotateAfterSuccessfulStoreReplacement(
                drainedEpoch: previousEpoch,
                acceptedWorkDrained: context.acceptedDrained && !context.coordinator.hasAcceptedWork,
                incomingLinksRepaired: repository?.hasPendingIncomingLinkRepair != true,
                nextEpoch: nextEpoch
            )
        } catch {
            try? nextCoordinator.endDrain(nextLease)
            throw error
        }
        let previousCoordinator = context.coordinator
        let previousLease = context.lease
        context.coordinator = nextCoordinator
        context.lease = nextLease
        context.acceptedDrained = false
        nativePersistence.coalescer = nextCoordinator
        nativePersistence.coalescerEpoch = nextEpoch
        nativePersistence.versionSnapshots.reset()
        nativePersistence.followupGeneration = UUID()
        try previousCoordinator.endDrain(previousLease)
    }

    // MARK: Durable receipts and current-view publication

    private func consumeNativeContentOutcome(_ outcome: EditorContentOutcome) {
        switch outcome {
        case .committed(let receipt, let incoming):
            guard receipt.ticket.storeEpoch == pendingDocumentSaves.storeEpoch else { return }
            rearmNativeProjectionObligations()
            if nativePersistence.versionSnapshots.consumeVersionRefresh(noteID: receipt.ticket.noteID),
               sidebarStore.selectedNoteId == receipt.ticket.noteID {
                nativePersistence.contextRefreshPending = true
            }
            nativePersistence.followupChanges.formUnion(receipt.changes.intersection([
                .title, .tags, .outgoingLinks, .tasks
            ]))
            if isSearchActive { nativePersistence.followupChanges.insert(.body) }
            nativePersistence.followupGeneration = UUID()
            if case .failed(let failure) = incoming { showNativeSaveFailure(failure.description) }
            applyNativeContentReceipt(receipt)
            scheduleNativeProjectionFollowup()
        case .unconfirmed(let ticket, let failure):
            if pendingDocumentSaves.recordFailure(ticket: ticket, description: failure.description) {
                nativePersistence.capacityWaiting.remove(ticket.noteID)
                nativePersistence.autosaveDue.removeValue(forKey: ticket.noteID)
                showNativeSaveFailure(failure.description)
            }
        case .rejected(let ticket, let reason):
            if pendingDocumentSaves.recordFailure(ticket: ticket, description: String(describing: reason)) {
                nativePersistence.capacityWaiting.remove(ticket.noteID)
                nativePersistence.autosaveDue.removeValue(forKey: ticket.noteID)
                showNativeSaveFailure(L10n.t(
                    "笔记状态已改变，保存暂未完成，请重试。",
                    "The note state changed. Saving is incomplete; please retry."
                ))
            }
        }
    }

    private func applyNativeContentReceipt(_ receipt: DurableNoteContentReceipt) {
        let ticket = receipt.ticket
        let noteId = ticket.noteID
        guard let pending = pendingDocumentSaves.issuedAnchor(for: noteId),
              pending.ticket == ticket else { return }
        if pendingDocumentSaves.currentIdentity(for: noteId) != .ticket(ticket) {
            _ = pendingDocumentSaves.acknowledge(ticket: ticket)
            nativePersistence.writeGenerations.removeValue(forKey: noteId)
            resumeDeferredNoteCatalogReload()
            return
        }

        var bodyAccepted = false
        if noteBodyReference(for: noteId)?.isCanonicalUUIDKey == true,
           let summary = referenceNoteSummary(for: noteId), !summary.isLocked, !summary.isDeleted,
           let admission = nativePersistence.writeGenerations[noteId],
           admission.ticket == ticket,
           admission.catalogGeneration == nativeNoteCatalogGeneration(for: noteId),
           var current = baseNote(for: noteId), !current.isLocked, !current.isDeleted {
            current.document = pending.document
            mergeNativeContent(receipt.content, into: &current)
            current.updatedAt = receipt.committedAt
            bodyAccepted = recordCommittedNote(
                current, expectedCatalogGeneration: admission.catalogGeneration
            )
        }
        switch pendingDocumentSaves.acknowledge(ticket: ticket) {
        case .ignored:
            return
        case .anchorCommitted:
            nativePersistence.writeGenerations.removeValue(forKey: noteId)
            resumeDeferredNoteCatalogReload()
            return
        case .latestCommitted:
            nativePersistence.writeGenerations.removeValue(forKey: noteId)
            nativePersistence.autosaveDue.removeValue(forKey: noteId)
            nativePersistence.capacityWaiting.remove(noteId)
            resumeDeferredNoteCatalogReload()
            if bodyAccepted {
                retireNativeDraftOverlay(ticket: ticket)
            } else {
                nativePersistence.committedOverlays[noteId] = ticket
                nativePersistence.projectionPending.insert(noteId)
            }
        }
        resumeDeferredNoteCatalogReload()
        if receipt.changes.contains(.title) { invalidateDerivedNoteCaches() }
        if bodyAccepted {
            rebuildSidebarSnapshot()
            if sidebarStore.selectedNoteId == noteId { syncEditorStatsFromActiveNote() }
            if drawioStore.isBootstrapped && receipt.changes.contains(.title) {
                drawioStore.notifyNativeNoteTitleOrMetricsChanged(
                    noteId: noteId, newTitle: receipt.content.title
                )
            }
        }
    }

    private func mergeNativeContent(_ content: NoteContentProjection, into note: inout Note) {
        note.title = content.title
        note.snippet = content.snippet
        note.plainText = content.plainText
        note.tags = content.tags
        note.hasChecklist = content.hasChecklist
        note.hasAttachments = content.hasAttachments
        note.hasTables = content.hasTables
        note.hasSketches = content.hasSketches
        note.hasLinks = content.hasLinks
        note.hasMath = content.hasMath
        note.wordCount = content.wordCount
        note.characterCount = content.characterCount
        note.thumbnailAttachmentId = content.thumbnailAttachmentID
    }

    private func retireNativeDraftOverlay(ticket: EditorWriteTicket) {
        let noteId = ticket.noteID
        guard nativePersistence.liveIdentities[noteId] == .ticket(ticket),
              pendingDocumentSaves.currentIdentity(for: noteId) == nil else { return }
        liveDraftDocuments.removeValue(forKey: noteId)
        liveDraftMetadata.removeValue(forKey: noteId)
        nativePersistence.liveIdentities.removeValue(forKey: noteId)
        nativePersistence.metricsIdentities.removeValue(forKey: noteId)
        nativePersistence.committedOverlays.removeValue(forKey: noteId)
        nativePersistence.projectionPending.remove(noteId)
        nativePersistence.projectionDormant.remove(noteId)
        synchronizeDraftCatalogMetadata(for: noteId)
        refreshNoteBodyPins()
    }

    private func commitNativeLockedDraft(_ pending: EditorDraftBuffer.PendingSave) {
        let noteId = pending.ticket.noteID
        guard pendingDocumentSaves.isCurrentIssuedAnchor(pending.ticket),
              let password = sessionMasterPassword,
              var target = unlockedNoteCache[noteId], target.isLocked, !target.isDeleted,
              let repository else { return }
        let generation = nativeNoteCatalogGeneration(for: noteId)
        target.document = pending.document
        do {
            let savedLocked = try repository.saveLockedNote(target, password: password)
            guard pendingDocumentSaves.isCurrentIssuedAnchor(pending.ticket) else { return }
            if pendingDocumentSaves.currentIdentity(for: noteId) != .ticket(pending.ticket) {
                _ = pendingDocumentSaves.acknowledge(ticket: pending.ticket)
                nativePersistence.writeGenerations.removeValue(forKey: noteId)
                resumeDeferredNoteCatalogReload()
                return
            }
            // The write is durable; a later metadata read must never become a body retry.
            let canonicalRead = Result { try repository.fetchNote(id: noteId) }
            let prepared = NativeDraftPreparation.prepare(NativeDraftPreparationRequest(
                identity: .ticket(pending.ticket), document: pending.document,
                attachments: attachmentsByNoteId[noteId] ?? []
            ))
            let metrics = prepared.metrics
            _ = publishPreparedNativeDraft(prepared)
            guard pendingDocumentSaves.isCurrentIssuedAnchor(pending.ticket) else { return }
            var bodyAccepted = false
            if case .success(let canonical?) = canonicalRead, canonical.isLocked, !canonical.isDeleted {
                var unlocked = canonical
                unlocked.document = pending.document
                unlocked.title = savedLocked.title
                unlocked.snippet = metrics.snippet
                unlocked.plainText = metrics.plainText
                unlocked.tags = metrics.tags
                unlocked.hasChecklist = metrics.hasChecklist
                unlocked.hasAttachments = metrics.hasAttachments
                unlocked.hasTables = metrics.hasTables
                unlocked.hasSketches = metrics.hasSketches
                unlocked.hasLinks = metrics.hasLinks
                unlocked.hasMath = metrics.hasMath
                unlocked.wordCount = metrics.wordCount
                unlocked.characterCount = metrics.characterCount
                unlocked.thumbnailAttachmentId = canonical.thumbnailAttachmentId ?? metrics.thumbnailAttachmentId
                bodyAccepted = recordCommittedNote(canonical, expectedCatalogGeneration: generation)
                if bodyAccepted { unlockedNoteCache[noteId] = unlocked }
            }
            switch pendingDocumentSaves.acknowledge(ticket: pending.ticket) {
            case .latestCommitted:
                if bodyAccepted {
                    retireNativeDraftOverlay(ticket: pending.ticket)
                } else {
                    nativePersistence.committedOverlays[noteId] = pending.ticket
                    if case .failure(let error) = canonicalRead {
                        nativePersistence.projectionDormant.insert(noteId)
                        nativePersistence.projectionFailureDescription = String(
                            decoding: error.localizedDescription.utf8.prefix(2_045), as: UTF8.self
                        )
                    } else {
                        nativePersistence.projectionPending.insert(noteId)
                    }
                }
            case .anchorCommitted, .ignored:
                break
            }
            nativePersistence.writeGenerations.removeValue(forKey: noteId)
            nativePersistence.autosaveDue.removeValue(forKey: noteId)
            nativePersistence.capacityWaiting.remove(noteId)
            resumeDeferredNoteCatalogReload()
            if bodyAccepted {
                rebuildSidebarSnapshot()
                if sidebarStore.selectedNoteId == noteId { syncEditorStatsFromActiveNote() }
                if drawioStore.isBootstrapped {
                    drawioStore.notifyNativeNoteTitleOrMetricsChanged(noteId: noteId, newTitle: savedLocked.title)
                }
            } else {
                scheduleNativeProjectionFollowup()
            }
        } catch {
            pendingDocumentSaves.recordFailure(ticket: pending.ticket, description: error.localizedDescription)
            nativePersistence.autosaveDue.removeValue(forKey: noteId)
            nativePersistence.capacityWaiting.remove(noteId)
            showNativeSaveFailure(error.localizedDescription)
        }
    }

    private func showNativeSaveFailure(_ description: String) {
        showToast(
            L10n.t("自动保存失败：\(description)", "Autosave failed: \(description)"),
            icon: "exclamationmark.triangle.fill", isError: true
        )
    }
}


@MainActor
extension AppState {
    // MARK: Coalesced, read-only projection follow-up

    private func recordNativeRepairResult(_ result: IncomingLinkFollowup) {
        switch result {
        case .failed(let failure):
            showNativeSaveFailure(failure.description)
        case .complete:
            nativePersistence.followupChanges.insert(.outgoingLinks)
            nativePersistence.followupGeneration = UUID()
            scheduleNativeProjectionFollowup()
        case .notRequired:
            break
        }
    }

    func resumeNativeCommittedOverlayRefresh() {
        reconcileNativeCommittedOverlays()
        rearmNativeProjectionObligations()
        for (noteId, ticket) in nativePersistence.committedOverlays {
            guard ticket.storeEpoch == pendingDocumentSaves.storeEpoch,
                  pendingDocumentSaves.currentIdentity(for: noteId) == nil,
                  nativePersistence.liveIdentities[noteId] == .ticket(ticket) else { continue }
            nativePersistence.projectionPending.insert(noteId)
        }
        scheduleNativeProjectionFollowup()
    }

    private func rearmNativeProjectionObligations() {
        for noteId in nativePersistence.projectionDormant {
            guard let ticket = nativePersistence.committedOverlays[noteId],
                  ticket.storeEpoch == pendingDocumentSaves.storeEpoch,
                  pendingDocumentSaves.currentIdentity(for: noteId) == nil,
                  nativePersistence.liveIdentities[noteId] == .ticket(ticket) else { continue }
            nativePersistence.projectionPending.insert(noteId)
        }
        nativePersistence.projectionDormant.removeAll()
        nativePersistence.followupChanges.formUnion(nativePersistence.dormantFollowupChanges)
        nativePersistence.dormantFollowupChanges = []
        if nativePersistence.dormantContextRefresh {
            nativePersistence.contextRefreshPending = true
            nativePersistence.dormantContextRefresh = false
        }
    }

    private func reconcileNativeCommittedOverlays() {
        for (noteId, ticket) in nativePersistence.committedOverlays {
            guard noteBodyReference(for: noteId)?.isCanonicalUUIDKey == true,
                  let summary = referenceNoteSummary(for: noteId) else { continue }
            guard summary.isDeleted || (summary.isLocked && unlockedNoteCache[noteId] == nil) else {
                continue
            }
            retireNativeDraftOverlay(ticket: ticket)
        }
    }

    private func scheduleNativeProjectionFollowup() {
        guard nativePersistence.followupTask == nil,
              !nativePersistence.projectionPending.isEmpty || !nativePersistence.followupChanges.isEmpty
                    || nativePersistence.contextRefreshPending,
              let repository else { return }
        let taskID = UUID()
        nativePersistence.followupTaskID = taskID
        nativePersistence.followupTask = Task { [weak self] in
            while !Task.isCancelled,
                  let request = self?.takeNativeProjectionRequest(taskID: taskID) {
                let worker = Task.detached(priority: .utility) {
                    NativeProjectionResult.load(request, repository: repository)
                }
                let result = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else { worker.cancel(); break }
                self?.finishNativeProjection(result, request: request, taskID: taskID)
            }
            self?.finishNativeProjectionPump(taskID: taskID)
        }
    }

    private func takeNativeProjectionRequest(taskID: UUID) -> NativeProjectionRequest? {
        guard nativePersistence.followupTaskID == taskID,
              !nativePersistence.projectionPending.isEmpty || !nativePersistence.followupChanges.isEmpty
                    || nativePersistence.contextRefreshPending else {
            return nil
        }
        var expectations: [UUID: NativeProjectionExpectation] = [:]
        for noteId in nativePersistence.projectionPending {
            guard let ticket = nativePersistence.committedOverlays[noteId],
                  ticket.storeEpoch == pendingDocumentSaves.storeEpoch,
                  pendingDocumentSaves.currentIdentity(for: noteId) == nil else { continue }
            expectations[noteId] = NativeProjectionExpectation(
                ticket: ticket, catalogGeneration: nativeNoteCatalogGeneration(for: noteId),
                reference: noteBodyReference(for: noteId),
                usesUnlockedSession: unlockedNoteCache[noteId]?.isLocked == true
            )
        }
        nativePersistence.projectionPending.removeAll()
        let changes = nativePersistence.followupChanges
        nativePersistence.followupChanges = []
        let needsContext = nativePersistence.contextRefreshPending
            || changes.contains(.title) || changes.contains(.outgoingLinks)
        nativePersistence.contextRefreshPending = false
        var activeID = needsContext ? sidebarStore.selectedNoteId : nil
        if let id = activeID, let summary = referenceNoteSummary(for: id),
           summary.isLocked && unlockedNoteCache[id] == nil {
            activeID = nil
        }
        return NativeProjectionRequest(
            storeEpoch: pendingDocumentSaves.storeEpoch,
            generation: nativePersistence.followupGeneration,
            catalogEpoch: noteCatalogMutationEpoch,
            notes: expectations, changes: changes,
            activeNoteID: activeID,
            activeNoteGeneration: activeID.map { nativeNoteCatalogGeneration(for: $0) },
            activeContextRequestID: activeID.map { _ in beginNativeActiveContextRequest() },
            unlockedNoteIDs: Set(unlockedNoteCache.keys),
            sessionPassword: expectations.values.contains(where: { $0.usesUnlockedSession }) ? sessionMasterPassword : nil,
            includeDrawio: drawioStore.isBootstrapped
        )
    }

    private func finishNativeProjection(
        _ result: NativeProjectionResult,
        request: NativeProjectionRequest,
        taskID: UUID
    ) {
        guard nativePersistence.followupTaskID == taskID,
              request.storeEpoch == pendingDocumentSaves.storeEpoch else { return }
        guard request.generation == nativePersistence.followupGeneration,
              request.catalogEpoch == noteCatalogMutationEpoch else {
            nativePersistence.followupChanges.formUnion(request.changes)
            if request.activeNoteID != nil { nativePersistence.contextRefreshPending = true }
            for noteId in request.notes.keys where nativePersistence.committedOverlays[noteId] != nil {
                nativePersistence.projectionPending.insert(noteId)
            }
            return
        }

        var sidebarChanged = false
        if let links = result.links {
            switch links {
            case .success(let values):
                if values != allLinks { allLinks = values; sidebarChanged = true }
            case .failed(let description):
                retainNativeProjectionFailure(description, changes: [.title, .outgoingLinks])
            }
        }
        if let tags = result.tags {
            switch tags {
            case .success(let values):
                if !Self.areTagCountsEqual(tagCounts, values) {
                    tagCounts = values
                    cachedAvailableTagNames = nil
                    sidebarChanged = true
                }
            case .failed(let description):
                retainNativeProjectionFailure(description, changes: .tags)
            }
        }
        if let tasks = result.tasks {
            switch tasks {
            case .success(let values):
                if values != indexedTasks { indexedTasks = values; sidebarChanged = true }
            case .failed(let description):
                retainNativeProjectionFailure(description, changes: .tasks)
            }
        }
        if let noteId = request.activeNoteID,
           let contextRequestID = request.activeContextRequestID,
           isCurrentNativeActiveContextRequest(contextRequestID),
           sidebarStore.selectedNoteId == noteId,
           request.activeNoteGeneration == nativeNoteCatalogGeneration(for: noteId),
           request.unlockedNoteIDs == Set(unlockedNoteCache.keys) {
            if let context = result.context {
                switch context {
                case .success(let value):
                    activeBacklinks = value.backlinks
                    activeOutgoingLinks = value.outgoingLinks
                    activeDrawioBacklinks = value.diagramBacklinks
                    activeCrossLinks = value.crossLinks
                case .failed(let description):
                    retainNativeContextProjectionFailure(description)
                }
            }
            if let versions = result.versions {
                switch versions {
                case .success(let values): activeVersions = values
                case .failed(let description):
                    retainNativeContextProjectionFailure(description)
                }
            }
            syncEditorStatsFromActiveNote()
        }

        var needsCatalogRefresh = false
        for (noteId, expected) in request.notes {
            guard nativePersistence.committedOverlays[noteId] == expected.ticket,
                  pendingDocumentSaves.currentIdentity(for: noteId) == nil,
                  nativePersistence.liveIdentities[noteId] == .ticket(expected.ticket) else { continue }
            guard expected.catalogGeneration == nativeNoteCatalogGeneration(for: noteId),
                  expected.usesUnlockedSession || expected.reference == noteBodyReference(for: noteId) else {
                nativePersistence.projectionPending.insert(noteId)
                continue
            }
            guard let body = result.bodies[noteId] else {
                nativePersistence.projectionDormant.insert(noteId)
                continue
            }
            switch body {
            case .failed(let description):
                nativePersistence.projectionDormant.insert(noteId)
                nativePersistence.projectionFailureDescription = description
            case .referenceUnavailable:
                nativePersistence.projectionDormant.insert(noteId)
                needsCatalogRefresh = true
            case .missing:
                if expected.usesUnlockedSession {
                    guard nativeSessionMatchesProjection(request, noteId: noteId) else {
                        retireNativeDraftOverlay(ticket: expected.ticket)
                        continue
                    }
                    unlockedNoteCache.removeValue(forKey: noteId)
                }
                noteBodyCache.removeValue(for: noteId)
                markNoteCatalogMutation(for: noteId)
                retireNativeDraftOverlay(ticket: expected.ticket)
                if sidebarStore.selectedNoteId == noteId { nativePersistence.contextRefreshPending = true }
                needsCatalogRefresh = true
                sidebarChanged = true
            case .found(let stored, let unlocked):
                if expected.usesUnlockedSession {
                    guard nativeSessionMatchesProjection(request, noteId: noteId) else {
                        retireNativeDraftOverlay(ticket: expected.ticket)
                        continue
                    }
                    guard stored.isLocked, !stored.isDeleted else {
                        unlockedNoteCache.removeValue(forKey: noteId)
                        if expected.reference?.isCanonicalUUIDKey == true {
                            noteBodyCache.removeValue(for: noteId)
                        }
                        markNoteCatalogMutation(for: noteId)
                        retireNativeDraftOverlay(ticket: expected.ticket)
                        if sidebarStore.selectedNoteId == noteId { nativePersistence.contextRefreshPending = true }
                        needsCatalogRefresh = true
                        sidebarChanged = true
                        continue
                    }
                    guard let unlocked else {
                        nativePersistence.projectionDormant.insert(noteId)
                        continue
                    }
                    if let reference = expected.reference, reference.isCanonicalUUIDKey,
                       reference == noteBodyReference(for: noteId) {
                        _ = cacheHydratedNoteBody(stored, reference: reference)
                    }
                    unlockedNoteCache[noteId] = unlocked
                } else {
                    guard let reference = expected.reference else {
                        nativePersistence.projectionDormant.insert(noteId)
                        needsCatalogRefresh = true
                        continue
                    }
                    guard cacheHydratedNoteBody(stored, reference: reference) else {
                        nativePersistence.projectionDormant.insert(noteId)
                        needsCatalogRefresh = true
                        continue
                    }
                }
                markNoteCatalogMutation(for: noteId)
                retireNativeDraftOverlay(ticket: expected.ticket)
                if sidebarStore.selectedNoteId == noteId { nativePersistence.contextRefreshPending = true }
                invalidateDerivedNoteCaches()
                needsCatalogRefresh = true
                sidebarChanged = true
                if sidebarStore.selectedNoteId == noteId { syncEditorStatsFromActiveNote() }
                if drawioStore.isBootstrapped {
                    drawioStore.notifyNativeNoteTitleOrMetricsChanged(
                        noteId: noteId, newTitle: unlocked?.title ?? stored.title
                    )
                }
            }
        }
        if needsCatalogRefresh { requestNoteCatalogReload(recoverCommittedOverlays: false) }
        if sidebarChanged { rebuildSidebarSnapshot() }
        if isSearchActive { runSearchIfNeeded() }
    }

    private func nativeSessionMatchesProjection(_ request: NativeProjectionRequest, noteId: UUID) -> Bool {
        guard let password = request.sessionPassword else { return false }
        return password == sessionMasterPassword && request.unlockedNoteIDs.contains(noteId)
            && unlockedNoteCache[noteId]?.isLocked == true
    }

    private func retainNativeProjectionFailure(_ description: String, changes: NoteContentChange) {
        nativePersistence.projectionFailureDescription = description
        nativePersistence.dormantFollowupChanges.formUnion(changes)
    }

    private func retainNativeContextProjectionFailure(_ description: String) {
        nativePersistence.projectionFailureDescription = description
        nativePersistence.dormantContextRefresh = true
    }

    private func finishNativeProjectionPump(taskID: UUID) {
        guard nativePersistence.followupTaskID == taskID else { return }
        nativePersistence.followupTask = nil
        nativePersistence.followupTaskID = nil
        if !nativePersistence.projectionPending.isEmpty || !nativePersistence.followupChanges.isEmpty
            || nativePersistence.contextRefreshPending {
            scheduleNativeProjectionFollowup()
        }
    }
}
