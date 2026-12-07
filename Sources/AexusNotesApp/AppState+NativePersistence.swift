import Foundation
import AexusCore

@MainActor
extension AppState {
    // MARK: Deferred preparation and queue admission

    func enqueueNativeDraftPreparation(noteId: UUID) {
        guard let id = pendingDocumentSaves.currentIdentity(for: noteId), nativePersistence.preparingIdentity != id else { return }
        nativePersistence.preparationPending.insert(noteId)
        guard nativePersistence.preparationTask == nil else { return }
        let taskID = UUID(); nativePersistence.preparationTaskID = taskID
        nativePersistence.preparationTask = Task { [weak self] in
            while !Task.isCancelled, let req = self?.takeNativePreparationRequest(taskID: taskID) {
                let worker = Task.detached(priority: .userInitiated) { NativeDraftPreparation.prepare(req) }
                let prepared = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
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
            guard let id = pendingDocumentSaves.currentIdentity(for: noteId), let doc = pendingDocumentSaves.latestDocument(for: noteId) else { continue }
            nativePersistence.preparingIdentity = id
            return NativeDraftPreparationRequest(identity: id, document: doc, attachments: attachmentsByNoteId[noteId] ?? [])
        }
        return nil
    }
    private func finishNativePreparation(_ prepared: NativePreparedDraft, taskID: UUID) {
        guard nativePersistence.preparationTaskID == taskID else { return }
        nativePersistence.preparingIdentity = nil
        guard pendingDocumentSaves.isCurrentDraft(prepared.identity), publishPreparedNativeDraft(prepared) else { return }
        if nativePersistence.autosaveDue[prepared.identity.noteID] == prepared.identity { submitNativeAutosave(noteId: prepared.identity.noteID) }
    }
    private func finishNativePreparationPump(taskID: UUID) {
        guard nativePersistence.preparationTaskID == taskID else { return }
        nativePersistence.preparationTask = nil; nativePersistence.preparationTaskID = nil; nativePersistence.preparingIdentity = nil
        if let next = nativePersistence.preparationPending.first { enqueueNativeDraftPreparation(noteId: next) }
    }

    func submitNativeAutosave(noteId: UUID) {
        guard let id = pendingDocumentSaves.currentIdentity(for: noteId), nativePersistence.autosaveDue[noteId] == id else { return }
        guard nativePersistence.barrier == nil else { nativePersistence.capacityWaiting.insert(noteId); return }
        guard let pending = pendingDocumentSaves.autosaveCandidate(for: noteId) else {
            nativePersistence.autosaveDue.removeValue(forKey: noteId); _ = flushNativeNoteWritesReportingOutcome(); return
        }
        if unlockedNoteCache[noteId]?.isLocked == true { nativePersistence.autosaveDue.removeValue(forKey: noteId); commitDocumentSave(noteId: noteId); return }
        guard let cost = pending.retainedCostBytes else { enqueueNativeDraftPreparation(noteId: noteId); return }
        if cost > 16 * 1024 * 1024 { nativePersistence.autosaveDue.removeValue(forKey: noteId); _ = flushNativeNoteWritesReportingOutcome(); return }
        do {
            let coordinator = try nativeWriteCoalescer()
            guard pendingDocumentSaves.isCurrentAutosaveTicket(pending.ticket) else { return }
            let gen = nativeNoteCatalogGeneration(for: noteId)
            let admission = coordinator.submit(EditorContentWrite(ticket: pending.ticket, document: pending.document, retainedCostBytes: cost))
            pendingDocumentSaves.recordAdmission(admission)
            switch admission {
            case .accepted:
                nativePersistence.writeGenerations[noteId] = NativeWriteGeneration(ticket: pending.ticket, catalogGeneration: gen)
                nativePersistence.capacityWaiting.remove(noteId)
            case .alreadyOwned:
                if nativePersistence.writeGenerations[noteId]?.ticket != pending.ticket {
                    nativePersistence.writeGenerations[noteId] = NativeWriteGeneration(ticket: pending.ticket, catalogGeneration: gen)
                }
                nativePersistence.capacityWaiting.remove(noteId)
            case .rejected(_, let reason):
                switch reason {
                case .activeKeyLimit, .inputBudget, .completionBudget, .draining: nativePersistence.capacityWaiting.insert(noteId)
                case .wrongEpoch, .staleTicket, .exhaustedSequence, .invalidCost:
                    nativePersistence.capacityWaiting.remove(noteId); nativePersistence.autosaveDue.removeValue(forKey: noteId)
                    pendingDocumentSaves.recordFailure(ticket: pending.ticket, description: String(describing: reason))
                }
            }
        } catch { showNativeSaveFailure(error.localizedDescription) }
    }

    private func makeNativeWriteCoalescer(epoch: UUID) throws -> NoteWriteCoalescer {
        let repo = try requireRepository(), snapshots = nativePersistence.versionSnapshots
        return NoteWriteCoalescer(storeEpoch: epoch, database: repo.database, commit: { write in
            let out = repo.saveEditorContent(write)
            if case .committed(let r, _) = out { snapshots.captureIfNeeded(r, repository: repo) }
            return out
        }, onCompletion: { [weak self] in await self?.consumeNativeWriteCompletions() })
    }
    private func nativeWriteCoalescer() throws -> NoteWriteCoalescer {
        if let c = nativePersistence.coalescer {
            guard nativePersistence.coalescerEpoch == pendingDocumentSaves.storeEpoch else {
                throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(drainFailure: "Native writer epoch does not match the draft store."))
            }
            return c
        }
        let c = try makeNativeWriteCoalescer(epoch: pendingDocumentSaves.storeEpoch)
        nativePersistence.coalescer = c; nativePersistence.coalescerEpoch = pendingDocumentSaves.storeEpoch; return c
    }
    private func consumeNativeWriteCompletions() {
        guard nativePersistence.barrier == nil, let c = nativePersistence.coalescer else { return }
        for o in c.takeCompletions() { consumeNativeContentOutcome(o) }
        retryNativeCapacityWaiters()
    }
    private func retryNativeCapacityWaiters() {
        guard nativePersistence.barrier == nil else { return }
        let waiting = nativePersistence.capacityWaiting; nativePersistence.capacityWaiting.removeAll()
        for id in waiting where pendingDocumentSaves.currentIdentity(for: id).map({ nativePersistence.autosaveDue[id] == $0 }) == true && pendingDocumentSaves.autosaveCandidate(for: id) != nil {
            submitNativeAutosave(noteId: id)
        }
    }
    func beginNativeActiveContextRequest() -> UUID { let id = UUID(); nativePersistence.activeContextRequestID = id; return id }
    func isCurrentNativeActiveContextRequest(_ requestID: UUID) -> Bool { nativePersistence.activeContextRequestID == requestID }

    // MARK: Checked, exclusive barriers
    func withNativeWriteBarrier<T>(_ body: () throws -> T) throws -> T { try performNativeWriteBarrier(allowingPendingNoteIDs: [], body).value }
    func withNativeNoteLifecycleBarrier<T>(allowingPendingNoteIDs: Set<UUID>, _ body: () throws -> T) throws -> T { try performNativeWriteBarrier(allowingPendingNoteIDs: allowingPendingNoteIDs, body).value }
    private func runNativeBarrierBody<T>(context: NativeWriteBarrierContext, allowing: Set<UUID>, restoreMutationPhase: Bool, _ body: () throws -> T) throws -> (value: T, outcome: NativeNoteFlushOutcome) {
        let before = drainNativeWriteContext(context)
        guard nativeOutcomeAllowsMutation(before, allowing: allowing) else { throw NativeWriteBarrierError(outcome: before) }
        context.phase = .mutation; let value = try body(); let after = drainNativeWriteContext(context)
        if restoreMutationPhase { context.phase = .mutation }
        guard nativeOutcomeAllowsMutation(after, allowing: allowing) else { throw NativeWriteBarrierError(outcome: after) }
        return (value, after)
    }

    func performNativeWriteBarrier<T>(allowingPendingNoteIDs: Set<UUID>, _ body: () throws -> T) throws -> (value: T, outcome: NativeNoteFlushOutcome) {
        if let context = nativePersistence.barrier {
            guard context.phase == .mutation else {
                throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(context: context, drainFailure: "A native write drain is already executing."))
            }
            let prev = context.allowedPendingNoteIDs; context.allowedPendingNoteIDs.formUnion(allowingPendingNoteIDs)
            defer { context.allowedPendingNoteIDs = prev; context.phase = .mutation }
            return try runNativeBarrierBody(context: context, allowing: context.allowedPendingNoteIDs, restoreMutationPhase: true, body)
        }
        guard !nativePersistence.isCapturingNativeDocuments else {
            throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(drainFailure: "Native editor capture is already in progress."))
        }
        nativePersistence.isCapturingNativeDocuments = true
        let captureFailure = NativeEditorFlush.capturePendingDocumentChanges()
        nativePersistence.isCapturingNativeDocuments = false
        if let captureFailure { throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(drainFailure: captureFailure)) }
        let coordinator: NoteWriteCoalescer, lease: DrainLease
        do { coordinator = try nativeWriteCoalescer(); lease = try coordinator.beginDrain().get() }
        catch { throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(drainFailure: error.localizedDescription)) }
        let context = NativeWriteBarrierContext(coordinator: coordinator, lease: lease)
        context.allowedPendingNoteIDs = allowingPendingNoteIDs; nativePersistence.barrier = context
        do {
            let result = try runNativeBarrierBody(context: context, allowing: allowingPendingNoteIDs, restoreMutationPhase: false, body)
            try context.coordinator.endDrain(context.lease); nativePersistence.barrier = nil; retryNativeCapacityWaiters()
            return result
        } catch {
            let primary = error
            do { try context.coordinator.endDrain(context.lease) } catch {
                nativePersistence.barrier = nil
                throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(context: context, drainFailure: "\(primary.localizedDescription); \(error.localizedDescription)"))
            }
            nativePersistence.barrier = nil; throw primary
        }
    }

    private func nativeOutcomeAllowsMutation(_ o: NativeNoteFlushOutcome, allowing noteIds: Set<UUID>) -> Bool {
        Set(o.pendingRevisions.keys).subtracting(noteIds).isEmpty && Set(o.unissuedDrafts.keys).subtracting(noteIds).isEmpty
            && !o.acceptedWorkRemaining && !o.incomingLinkRepairPending && o.drainFailure == nil
    }
    @discardableResult
    func flushNativeNoteWritesReportingOutcome() -> NativeNoteFlushOutcome {
        do { return try performNativeWriteBarrier(allowingPendingNoteIDs: []) {}.outcome }
        catch let error as NativeWriteBarrierError { return error.outcome }
        catch { return nativeNoteFlushOutcome(drainFailure: error.localizedDescription) }
    }
    func nativeNoteFlushOutcome(context: NativeWriteBarrierContext? = nil, drainFailure: String? = nil) -> NativeNoteFlushOutcome {
        let p = pendingDocumentSaves.pendingState
        return NativeNoteFlushOutcome(
            pendingRevisions: p.issuedTickets, unissuedDrafts: p.unissuedDrafts, outcomes: context?.outcomes ?? [],
            attemptedTickets: context?.attemptedTickets ?? [], acceptedWorkRemaining: (context?.coordinator ?? nativePersistence.coalescer)?.hasAcceptedWork ?? false,
            incomingLinkRepairPending: repository?.hasPendingIncomingLinkRepair ?? false,
            incomingLinkRepairFailure: repository?.pendingIncomingLinkRepairFailure, drainFailure: drainFailure
        )
    }
    private func drainAcceptedIntoContext(_ context: NativeWriteBarrierContext) throws {
        let accepted = try context.coordinator.drainAccepted(context.lease)
        context.acceptedDrained = true; context.attemptedTickets.formUnion(accepted.attemptedTickets)
        for outcome in accepted.outcomes { context.outcomes.append(outcome); consumeNativeContentOutcome(outcome) }
    }
    private func repairNativeIncomingLinksIfNeeded() {
        guard let repository, repository.hasPendingIncomingLinkRepair else { return }
        recordNativeRepairResult(nativePersistence.blockingWorker.perform { repository.repairPendingIncomingLinks() })
    }
    private func drainNativeWriteContext(_ context: NativeWriteBarrierContext) -> NativeNoteFlushOutcome {
        context.phase = .draining; reconcileNativeCommittedOverlays()
        for t in pendingSaveTasks.values { t.cancel() }; pendingSaveTasks.removeAll()
        let snapshot = pendingDocumentSaves.snapshot()
        do {
            if !context.acceptedDrained { try drainAcceptedIntoContext(context) }
            try commitNativeAnchors(snapshot, context: context); repairNativeIncomingLinksIfNeeded()
            if pendingDocumentSaves.hasUnissuedDrafts, pendingDocumentSaves.pendingState.issuedTickets.isEmpty,
               !context.coordinator.hasAcceptedWork, repository?.hasPendingIncomingLinkRepair != true {
                try promoteNativeUnissuedDrafts(context: context)
                try commitNativeAnchors(pendingDocumentSaves.snapshot(), context: context); repairNativeIncomingLinksIfNeeded()
            }
            return nativeNoteFlushOutcome(context: context)
        } catch { return nativeNoteFlushOutcome(context: context, drainFailure: error.localizedDescription) }
    }

    private func commitNativeAnchors(_ snapshot: EditorDraftBuffer.Snapshot, context: NativeWriteBarrierContext) throws {
        guard snapshot.storeEpoch == pendingDocumentSaves.storeEpoch else { return }
        for (noteId, captured) in snapshot.issuedAnchors {
            guard !context.allowedPendingNoteIDs.contains(noteId), pendingDocumentSaves.isCurrentIssuedAnchor(captured.ticket),
                  !context.attemptedTickets.contains(captured.ticket), let current = pendingDocumentSaves.issuedAnchor(for: noteId) else { continue }
            context.attemptedTickets.insert(current.ticket)
            if unlockedNoteCache[noteId]?.isLocked == true { commitNativeLockedDraft(current); continue }
            let cost: Int
            if let preparedCost = current.retainedCostBytes { cost = preparedCost } else {
                let req = NativeDraftPreparationRequest(identity: .ticket(current.ticket), document: current.document, attachments: attachmentsByNoteId[noteId] ?? [])
                cost = nativePersistence.blockingWorker.perform { NativeDraftPreparation.prepare(req) }.retainedCostBytes
                pendingDocumentSaves.setRetainedCostBytes(cost, for: .ticket(current.ticket))
            }
            guard pendingDocumentSaves.isCurrentIssuedAnchor(current.ticket) else { continue }
            nativePersistence.writeGenerations[noteId] = NativeWriteGeneration(ticket: current.ticket, catalogGeneration: nativeNoteCatalogGeneration(for: noteId))
            let outcome = try context.coordinator.commitWhileDraining(
                EditorContentWrite(ticket: current.ticket, document: current.document, retainedCostBytes: cost), lease: context.lease
            )
            context.outcomes.append(outcome); consumeNativeContentOutcome(outcome)
        }
    }

    private func rotateNativeCoalescer(
        context: NativeWriteBarrierContext,
        rotate: (_ previousEpoch: UUID, _ nextEpoch: UUID, _ acceptedDrained: Bool, _ linksRepaired: Bool) throws -> Void,
        afterSwap: () -> Void = {}
    ) throws {
        let prevEpoch = pendingDocumentSaves.storeEpoch, nextEpoch = UUID()
        let nextCoord = try makeNativeWriteCoalescer(epoch: nextEpoch), nextLease = try nextCoord.beginDrain().get()
        do { try rotate(prevEpoch, nextEpoch, context.acceptedDrained && !context.coordinator.hasAcceptedWork, repository?.hasPendingIncomingLinkRepair != true) }
        catch { try? nextCoord.endDrain(nextLease); throw error }
        let prevCoord = context.coordinator, prevLease = context.lease
        context.coordinator = nextCoord; context.lease = nextLease; context.acceptedDrained = false
        nativePersistence.coalescer = nextCoord; nativePersistence.coalescerEpoch = nextEpoch
        afterSwap(); try prevCoord.endDrain(prevLease)
    }

    private func promoteNativeUnissuedDrafts(context: NativeWriteBarrierContext) throws {
        try rotateNativeCoalescer(context: context, rotate: { prevEpoch, nextEpoch, acceptedDrained, linksRepaired in
            let rotation = try pendingDocumentSaves.promoteUnissuedAfterSuccessfulExclusiveDrain(
                drainedEpoch: prevEpoch, acceptedWorkDrained: acceptedDrained, incomingLinksRepaired: linksRepaired, nextEpoch: nextEpoch
            )
            for (oldId, ticket) in rotation.promotedTickets {
                if nativePersistence.liveIdentities[ticket.noteID] == .unissued(oldId) { nativePersistence.liveIdentities[ticket.noteID] = .ticket(ticket) }
                if nativePersistence.metricsIdentities[ticket.noteID] == .unissued(oldId) { nativePersistence.metricsIdentities[ticket.noteID] = .ticket(ticket) }
                nativePersistence.autosaveDue[ticket.noteID] = .ticket(ticket)
            }
        })
        try drainAcceptedIntoContext(context)
    }

    func rotateNativePersistenceAfterSuccessfulStoreReplacement() throws {
        guard let context = nativePersistence.barrier, context.phase == .mutation else {
            throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(drainFailure: "Store replacement requires an exclusive native write barrier."))
        }
        try rotateNativeCoalescer(context: context, rotate: { prevEpoch, nextEpoch, acceptedDrained, linksRepaired in
            _ = try pendingDocumentSaves.rotateAfterSuccessfulStoreReplacement(
                drainedEpoch: prevEpoch, acceptedWorkDrained: acceptedDrained, incomingLinksRepaired: linksRepaired, nextEpoch: nextEpoch
            )
        }, afterSwap: { nativePersistence.versionSnapshots.reset(); nativePersistence.followupGeneration = UUID() })
    }

    // MARK: Durable receipts and current-view publication

    private func consumeNativeContentOutcome(_ outcome: EditorContentOutcome) {
        switch outcome {
        case .committed(let receipt, let incoming):
            guard receipt.ticket.storeEpoch == pendingDocumentSaves.storeEpoch else { return }
            rearmNativeProjectionObligations()
            if nativePersistence.versionSnapshots.consumeVersionRefresh(noteID: receipt.ticket.noteID),
               sidebarStore.selectedNoteId == receipt.ticket.noteID { nativePersistence.contextRefreshPending = true }
            nativePersistence.followupChanges.formUnion(receipt.changes.intersection([.title, .tags, .outgoingLinks, .tasks]))
            if isSearchActive { nativePersistence.followupChanges.insert(.body) }
            nativePersistence.followupGeneration = UUID()
            if case .failed(let f) = incoming { showNativeSaveFailure(f.description) }
            applyNativeContentReceipt(receipt); scheduleNativeProjectionFollowup()
        case .unconfirmed(let ticket, let f):
            if pendingDocumentSaves.recordFailure(ticket: ticket, description: f.description) {
                nativePersistence.capacityWaiting.remove(ticket.noteID); nativePersistence.autosaveDue.removeValue(forKey: ticket.noteID)
                showNativeSaveFailure(f.description)
            }
        case .rejected(let ticket, let reason):
            if pendingDocumentSaves.recordFailure(ticket: ticket, description: String(describing: reason)) {
                nativePersistence.capacityWaiting.remove(ticket.noteID); nativePersistence.autosaveDue.removeValue(forKey: ticket.noteID)
                showNativeSaveFailure(L10n.t("笔记状态已改变，保存暂未完成，请重试。", "The note state changed. Saving is incomplete; please retry."))
            }
        }
    }

    private func clearNativeCommitTracking(for noteId: UUID) {
        nativePersistence.writeGenerations.removeValue(forKey: noteId)
        nativePersistence.autosaveDue.removeValue(forKey: noteId); nativePersistence.capacityWaiting.remove(noteId)
    }
    private func publishCommittedBodyUI(noteId: UUID, notifyDrawioTitle: String?) {
        rebuildSidebarSnapshot()
        if sidebarStore.selectedNoteId == noteId { syncEditorStatsFromActiveNote() }
        if let title = notifyDrawioTitle, drawioStore.isBootstrapped { drawioStore.notifyNativeNoteTitleOrMetricsChanged(noteId: noteId, newTitle: title) }
    }
    private func applyNativeContentReceipt(_ receipt: DurableNoteContentReceipt) {
        let ticket = receipt.ticket, noteId = ticket.noteID
        guard let pending = pendingDocumentSaves.issuedAnchor(for: noteId), pending.ticket == ticket else { return }
        if pendingDocumentSaves.currentIdentity(for: noteId) != .ticket(ticket) {
            _ = pendingDocumentSaves.acknowledge(ticket: ticket); nativePersistence.writeGenerations.removeValue(forKey: noteId)
            resumeDeferredNoteCatalogReload(); return
        }
        var bodyAccepted = false
        if noteBodyReference(for: noteId)?.isCanonicalUUIDKey == true,
           let summary = referenceNoteSummary(for: noteId), !summary.isLocked, !summary.isDeleted,
           let admission = nativePersistence.writeGenerations[noteId], admission.ticket == ticket,
           admission.catalogGeneration == nativeNoteCatalogGeneration(for: noteId),
           var current = baseNote(for: noteId), !current.isLocked, !current.isDeleted {
            current.document = pending.document; mergeNativeContent(receipt.content, into: &current); current.updatedAt = receipt.committedAt
            bodyAccepted = recordCommittedNote(current, expectedCatalogGeneration: admission.catalogGeneration)
        }
        switch pendingDocumentSaves.acknowledge(ticket: ticket) {
        case .ignored: return
        case .anchorCommitted: nativePersistence.writeGenerations.removeValue(forKey: noteId); resumeDeferredNoteCatalogReload(); return
        case .latestCommitted:
            clearNativeCommitTracking(for: noteId); resumeDeferredNoteCatalogReload()
            if bodyAccepted { retireNativeDraftOverlay(ticket: ticket) }
            else { nativePersistence.committedOverlays[noteId] = ticket; nativePersistence.projectionPending.insert(noteId) }
        }
        resumeDeferredNoteCatalogReload()
        if receipt.changes.contains(.title) { invalidateDerivedNoteCaches() }
        if bodyAccepted { publishCommittedBodyUI(noteId: noteId, notifyDrawioTitle: receipt.changes.contains(.title) ? receipt.content.title : nil) }
    }
    private func mergeNativeContent(_ c: NoteContentProjection, into n: inout Note) {
        n.title = c.title; n.snippet = c.snippet; n.plainText = c.plainText; n.tags = c.tags; n.hasChecklist = c.hasChecklist
        n.hasAttachments = c.hasAttachments; n.hasTables = c.hasTables; n.hasSketches = c.hasSketches; n.hasLinks = c.hasLinks
        n.hasMath = c.hasMath; n.wordCount = c.wordCount; n.characterCount = c.characterCount; n.thumbnailAttachmentId = c.thumbnailAttachmentID
    }
    private func retireNativeDraftOverlay(ticket: EditorWriteTicket) {
        let noteId = ticket.noteID
        guard nativePersistence.liveIdentities[noteId] == .ticket(ticket), pendingDocumentSaves.currentIdentity(for: noteId) == nil else { return }
        liveDraftDocuments.removeValue(forKey: noteId); liveDraftMetadata.removeValue(forKey: noteId)
        nativePersistence.liveIdentities.removeValue(forKey: noteId); nativePersistence.metricsIdentities.removeValue(forKey: noteId)
        nativePersistence.committedOverlays.removeValue(forKey: noteId); nativePersistence.projectionPending.remove(noteId)
        nativePersistence.projectionDormant.remove(noteId); synchronizeDraftCatalogMetadata(for: noteId); refreshNoteBodyPins()
    }

    private func commitNativeLockedDraft(_ pending: EditorDraftBuffer.PendingSave) {
        let noteId = pending.ticket.noteID
        guard pendingDocumentSaves.isCurrentIssuedAnchor(pending.ticket), let password = sessionMasterPassword,
              var target = unlockedNoteCache[noteId], target.isLocked, !target.isDeleted, let repository else { return }
        let generation = nativeNoteCatalogGeneration(for: noteId); target.document = pending.document
        do {
            let savedLocked = try repository.saveLockedNote(target, password: password)
            guard pendingDocumentSaves.isCurrentIssuedAnchor(pending.ticket) else { return }
            if pendingDocumentSaves.currentIdentity(for: noteId) != .ticket(pending.ticket) {
                _ = pendingDocumentSaves.acknowledge(ticket: pending.ticket); nativePersistence.writeGenerations.removeValue(forKey: noteId)
                resumeDeferredNoteCatalogReload(); return
            }
            let canonicalRead = Result { try repository.fetchNote(id: noteId) }
            let prepared = NativeDraftPreparation.prepare(NativeDraftPreparationRequest(
                identity: .ticket(pending.ticket), document: pending.document, attachments: attachmentsByNoteId[noteId] ?? []
            ))
            let m = prepared.metrics; _ = publishPreparedNativeDraft(prepared)
            guard pendingDocumentSaves.isCurrentIssuedAnchor(pending.ticket) else { return }
            var bodyAccepted = false
            if case .success(let canonical?) = canonicalRead, canonical.isLocked, !canonical.isDeleted {
                var u = canonical; u.document = pending.document; u.title = savedLocked.title; u.snippet = m.snippet
                u.plainText = m.plainText; u.tags = m.tags; u.hasChecklist = m.hasChecklist; u.hasAttachments = m.hasAttachments
                u.hasTables = m.hasTables; u.hasSketches = m.hasSketches; u.hasLinks = m.hasLinks; u.hasMath = m.hasMath
                u.wordCount = m.wordCount; u.characterCount = m.characterCount; u.thumbnailAttachmentId = canonical.thumbnailAttachmentId ?? m.thumbnailAttachmentId
                bodyAccepted = recordCommittedNote(canonical, expectedCatalogGeneration: generation)
                if bodyAccepted { unlockedNoteCache[noteId] = u }
            }
            if case .latestCommitted = pendingDocumentSaves.acknowledge(ticket: pending.ticket) {
                if bodyAccepted { retireNativeDraftOverlay(ticket: pending.ticket) } else {
                    nativePersistence.committedOverlays[noteId] = pending.ticket
                    if case .failure(let error) = canonicalRead {
                        nativePersistence.projectionDormant.insert(noteId)
                        nativePersistence.projectionFailureDescription = String(decoding: error.localizedDescription.utf8.prefix(2_045), as: UTF8.self)
                    } else { nativePersistence.projectionPending.insert(noteId) }
                }
            }
            clearNativeCommitTracking(for: noteId); resumeDeferredNoteCatalogReload()
            if bodyAccepted { publishCommittedBodyUI(noteId: noteId, notifyDrawioTitle: savedLocked.title) } else { scheduleNativeProjectionFollowup() }
        } catch {
            pendingDocumentSaves.recordFailure(ticket: pending.ticket, description: error.localizedDescription)
            nativePersistence.autosaveDue.removeValue(forKey: noteId); nativePersistence.capacityWaiting.remove(noteId)
            showNativeSaveFailure(error.localizedDescription)
        }
    }

    private func showNativeSaveFailure(_ description: String) {
        showToast(L10n.t("自动保存失败：\(description)", "Autosave failed: \(description)"), icon: "exclamationmark.triangle.fill", isError: true)
    }
    // MARK: Coalesced, read-only projection follow-up
    private var hasPendingNativeFollowup: Bool {
        !nativePersistence.projectionPending.isEmpty || !nativePersistence.followupChanges.isEmpty || nativePersistence.contextRefreshPending
    }
    private func recordNativeRepairResult(_ result: IncomingLinkFollowup) {
        switch result {
        case .failed(let f): showNativeSaveFailure(f.description)
        case .complete: nativePersistence.followupChanges.insert(.outgoingLinks); nativePersistence.followupGeneration = UUID(); scheduleNativeProjectionFollowup()
        case .notRequired: break
        }
    }
    func resumeNativeCommittedOverlayRefresh() {
        reconcileNativeCommittedOverlays(); rearmNativeProjectionObligations()
        for (noteId, ticket) in nativePersistence.committedOverlays
            where ticket.storeEpoch == pendingDocumentSaves.storeEpoch && pendingDocumentSaves.currentIdentity(for: noteId) == nil
                && nativePersistence.liveIdentities[noteId] == .ticket(ticket) { nativePersistence.projectionPending.insert(noteId) }
        scheduleNativeProjectionFollowup()
    }
    private func rearmNativeProjectionObligations() {
        for noteId in nativePersistence.projectionDormant {
            guard let ticket = nativePersistence.committedOverlays[noteId], ticket.storeEpoch == pendingDocumentSaves.storeEpoch,
                  pendingDocumentSaves.currentIdentity(for: noteId) == nil, nativePersistence.liveIdentities[noteId] == .ticket(ticket) else { continue }
            nativePersistence.projectionPending.insert(noteId)
        }
        nativePersistence.projectionDormant.removeAll()
        nativePersistence.followupChanges.formUnion(nativePersistence.dormantFollowupChanges); nativePersistence.dormantFollowupChanges = []
        if nativePersistence.dormantContextRefresh { nativePersistence.contextRefreshPending = true; nativePersistence.dormantContextRefresh = false }
    }
    private func reconcileNativeCommittedOverlays() {
        for (noteId, ticket) in nativePersistence.committedOverlays {
            guard noteBodyReference(for: noteId)?.isCanonicalUUIDKey == true, let s = referenceNoteSummary(for: noteId),
                  s.isDeleted || (s.isLocked && unlockedNoteCache[noteId] == nil) else { continue }
            retireNativeDraftOverlay(ticket: ticket)
        }
    }
    private func scheduleNativeProjectionFollowup() {
        guard nativePersistence.followupTask == nil, hasPendingNativeFollowup, let repository else { return }
        let taskID = UUID(); nativePersistence.followupTaskID = taskID
        nativePersistence.followupTask = Task { [weak self] in
            while !Task.isCancelled, let req = self?.takeNativeProjectionRequest(taskID: taskID) {
                let worker = Task.detached(priority: .utility) { NativeProjectionResult.load(req, repository: repository) }
                let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled else { worker.cancel(); break }
                self?.finishNativeProjection(result, request: req, taskID: taskID)
            }
            self?.finishNativeProjectionPump(taskID: taskID)
        }
    }
    private func takeNativeProjectionRequest(taskID: UUID) -> NativeProjectionRequest? {
        guard nativePersistence.followupTaskID == taskID, hasPendingNativeFollowup else { return nil }
        var expectations: [UUID: NativeProjectionExpectation] = [:]
        for noteId in nativePersistence.projectionPending {
            guard let ticket = nativePersistence.committedOverlays[noteId], ticket.storeEpoch == pendingDocumentSaves.storeEpoch,
                  pendingDocumentSaves.currentIdentity(for: noteId) == nil else { continue }
            expectations[noteId] = NativeProjectionExpectation(ticket: ticket, catalogGeneration: nativeNoteCatalogGeneration(for: noteId),
                                                               reference: noteBodyReference(for: noteId), usesUnlockedSession: unlockedNoteCache[noteId]?.isLocked == true)
        }
        nativePersistence.projectionPending.removeAll()
        let changes = nativePersistence.followupChanges; nativePersistence.followupChanges = []
        let needsContext = nativePersistence.contextRefreshPending || changes.contains(.title) || changes.contains(.outgoingLinks)
        nativePersistence.contextRefreshPending = false
        var activeID = needsContext ? sidebarStore.selectedNoteId : nil
        if let id = activeID, let s = referenceNoteSummary(for: id), s.isLocked && unlockedNoteCache[id] == nil { activeID = nil }
        return NativeProjectionRequest(
            storeEpoch: pendingDocumentSaves.storeEpoch, generation: nativePersistence.followupGeneration, catalogEpoch: noteCatalogMutationEpoch,
            notes: expectations, changes: changes, activeNoteID: activeID, activeNoteGeneration: activeID.map { nativeNoteCatalogGeneration(for: $0) },
            activeContextRequestID: activeID.map { _ in beginNativeActiveContextRequest() }, unlockedNoteIDs: Set(unlockedNoteCache.keys),
            sessionPassword: expectations.values.contains(where: { $0.usesUnlockedSession }) ? sessionMasterPassword : nil, includeDrawio: drawioStore.isBootstrapped
        )
    }
    private func finishNativeProjection(_ result: NativeProjectionResult, request: NativeProjectionRequest, taskID: UUID) {
        guard nativePersistence.followupTaskID == taskID, request.storeEpoch == pendingDocumentSaves.storeEpoch else { return }
        guard request.generation == nativePersistence.followupGeneration, request.catalogEpoch == noteCatalogMutationEpoch else {
            nativePersistence.followupChanges.formUnion(request.changes)
            if request.activeNoteID != nil { nativePersistence.contextRefreshPending = true }
            for id in request.notes.keys where nativePersistence.committedOverlays[id] != nil { nativePersistence.projectionPending.insert(id) }
            return
        }
        var sidebarChanged = false
        if case .success(let v) = result.links { if v != allLinks { allLinks = v; sidebarChanged = true } }
        else if case .failed(let d) = result.links { retainNativeProjectionFailure(d, changes: [.title, .outgoingLinks]) }
        if case .success(let v) = result.tags { if !Self.areTagCountsEqual(tagCounts, v) { tagCounts = v; cachedAvailableTagNames = nil; sidebarChanged = true } }
        else if case .failed(let d) = result.tags { retainNativeProjectionFailure(d, changes: .tags) }
        if case .success(let v) = result.tasks { if v != indexedTasks { indexedTasks = v; sidebarChanged = true } }
        else if case .failed(let d) = result.tasks { retainNativeProjectionFailure(d, changes: .tasks) }
        if let noteId = request.activeNoteID, let ctxReqID = request.activeContextRequestID,
           isCurrentNativeActiveContextRequest(ctxReqID), sidebarStore.selectedNoteId == noteId,
           request.activeNoteGeneration == nativeNoteCatalogGeneration(for: noteId), request.unlockedNoteIDs == Set(unlockedNoteCache.keys) {
            if case .success(let v) = result.context {
                activeBacklinks = v.backlinks; activeOutgoingLinks = v.outgoingLinks; activeDrawioBacklinks = v.diagramBacklinks; activeCrossLinks = v.crossLinks
            } else if case .failed(let d) = result.context { retainNativeContextProjectionFailure(d) }
            if case .success(let v) = result.versions { activeVersions = v }
            else if case .failed(let d) = result.versions { retainNativeContextProjectionFailure(d) }
            syncEditorStatsFromActiveNote()
        }
        var needsCatalogRefresh = false
        for (noteId, expected) in request.notes {
            guard nativePersistence.committedOverlays[noteId] == expected.ticket, pendingDocumentSaves.currentIdentity(for: noteId) == nil,
                  nativePersistence.liveIdentities[noteId] == .ticket(expected.ticket) else { continue }
            guard expected.catalogGeneration == nativeNoteCatalogGeneration(for: noteId),
                  expected.usesUnlockedSession || expected.reference == noteBodyReference(for: noteId) else { nativePersistence.projectionPending.insert(noteId); continue }
            guard let body = result.bodies[noteId] else { nativePersistence.projectionDormant.insert(noteId); continue }
            func finalizeProjectedBody() {
                markNoteCatalogMutation(for: noteId); retireNativeDraftOverlay(ticket: expected.ticket)
                if sidebarStore.selectedNoteId == noteId { nativePersistence.contextRefreshPending = true }
                needsCatalogRefresh = true; sidebarChanged = true
            }
            switch body {
            case .failed(let d): nativePersistence.projectionDormant.insert(noteId); nativePersistence.projectionFailureDescription = d
            case .referenceUnavailable: nativePersistence.projectionDormant.insert(noteId); needsCatalogRefresh = true
            case .missing:
                if expected.usesUnlockedSession {
                    guard nativeSessionMatchesProjection(request, noteId: noteId) else { retireNativeDraftOverlay(ticket: expected.ticket); continue }
                    unlockedNoteCache.removeValue(forKey: noteId)
                }
                noteBodyCache.removeValue(for: noteId); finalizeProjectedBody()
            case .found(let stored, let unlocked):
                if expected.usesUnlockedSession {
                    guard nativeSessionMatchesProjection(request, noteId: noteId) else { retireNativeDraftOverlay(ticket: expected.ticket); continue }
                    guard stored.isLocked, !stored.isDeleted else {
                        unlockedNoteCache.removeValue(forKey: noteId)
                        if expected.reference?.isCanonicalUUIDKey == true { noteBodyCache.removeValue(for: noteId) }
                        finalizeProjectedBody(); continue
                    }
                    guard let unlocked else { nativePersistence.projectionDormant.insert(noteId); continue }
                    if let ref = expected.reference, ref.isCanonicalUUIDKey, ref == noteBodyReference(for: noteId) { _ = cacheHydratedNoteBody(stored, reference: ref) }
                    unlockedNoteCache[noteId] = unlocked
                } else {
                    guard let ref = expected.reference, cacheHydratedNoteBody(stored, reference: ref) else {
                        nativePersistence.projectionDormant.insert(noteId); needsCatalogRefresh = true; continue
                    }
                }
                finalizeProjectedBody(); invalidateDerivedNoteCaches()
                if sidebarStore.selectedNoteId == noteId { syncEditorStatsFromActiveNote() }
                if drawioStore.isBootstrapped { drawioStore.notifyNativeNoteTitleOrMetricsChanged(noteId: noteId, newTitle: unlocked?.title ?? stored.title) }
            }
        }
        if needsCatalogRefresh { requestNoteCatalogReload(recoverCommittedOverlays: false) }
        if sidebarChanged { rebuildSidebarSnapshot() }
        if isSearchActive { runSearchIfNeeded() }
    }

    private func nativeSessionMatchesProjection(_ r: NativeProjectionRequest, noteId: UUID) -> Bool {
        guard let pw = r.sessionPassword else { return false }
        return pw == sessionMasterPassword && r.unlockedNoteIDs.contains(noteId) && unlockedNoteCache[noteId]?.isLocked == true
    }
    private func retainNativeProjectionFailure(_ d: String, changes: NoteContentChange) {
        nativePersistence.projectionFailureDescription = d; nativePersistence.dormantFollowupChanges.formUnion(changes)
    }
    private func retainNativeContextProjectionFailure(_ d: String) { nativePersistence.projectionFailureDescription = d; nativePersistence.dormantContextRefresh = true }
    private func finishNativeProjectionPump(taskID: UUID) {
        guard nativePersistence.followupTaskID == taskID else { return }
        nativePersistence.followupTask = nil; nativePersistence.followupTaskID = nil
        if hasPendingNativeFollowup { scheduleNativeProjectionFollowup() }
    }
}
