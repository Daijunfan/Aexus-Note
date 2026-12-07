import Foundation
import SwiftUI
import AexusCore

@MainActor
extension AppState {
    // MARK: Document bindings and deferred editor preparation

    public func documentBinding(for noteId: UUID) -> Binding<NoteDocument> {
        Binding(
            get: { [weak self] in
                guard let self else { return .empty() }
                return self.liveDraftDocuments[noteId]
                    ?? self.baseNote(for: noteId)?.document
                    ?? .empty(defaultParagraphStyle: self.settings.newNoteStartsWith)
            },
            set: { [weak self] in self?.updateNoteDocument(noteId: noteId, document: $0) }
        )
    }

    public var quickNoteBinding: Binding<Note?> {
        Binding(
            get: { [weak self] in
                guard let self, let id = self.quickNoteId else { return nil }
                return self.note(for: id)
            },
            set: { [weak self] in
                guard let self, let note = $0 else { return }
                self.updateNoteDocument(note: note, document: note.document)
            }
        )
    }

    public func detachedNoteBinding(for noteId: UUID) -> Binding<Note?> {
        Binding(
            get: { [weak self] in self?.note(for: noteId) },
            set: { [weak self] in
                guard let self, let note = $0 else { return }
                self.updateNoteDocument(note: note, document: note.document)
            }
        )
    }

    public func updateNoteDocument(noteId: UUID, document: NoteDocument) {
        stageNativeNoteDocument(noteId: noteId, document: document, base: baseNote(for: noteId))
    }

    /// Explicit actions already own a real body even when a large batch exceeds the body cache.
    func updateNoteDocument(note: Note, document: NoteDocument) {
        let cached = baseNote(for: note.id)
        stageNativeNoteDocument(
            noteId: note.id, document: document, base: cached ?? note,
            deduplicateBase: cached != nil
        )
    }

    private func stageNativeNoteDocument(
        noteId: UUID, document: NoteDocument, base: Note?, deduplicateBase: Bool = true
    ) {
        if let current = liveDraftDocuments[noteId] {
            if current == document { return }
        } else if deduplicateBase && base?.document == document {
            return
        }
        recordUserActivity()
        if workspaceStore.isActiveUndoOwner { workspaceStore.clearActiveUndoOwner() }
        let identity = pendingDocumentSaves.stage(noteId: noteId, document: document)
        liveDraftDocuments[noteId] = document
        nativePersistence.liveIdentities[noteId] = identity
        nativePersistence.committedOverlays.removeValue(forKey: noteId)
        nativePersistence.projectionPending.remove(noteId)
        nativePersistence.projectionDormant.remove(noteId)
        nativePersistence.writeGenerations.removeValue(forKey: noteId)
        nativePersistence.autosaveDue.removeValue(forKey: noteId)
        nativePersistence.capacityWaiting.remove(noteId)
        refreshNoteBodyPins()
        if let base { noteBodyCache.insert(base) }

        statsDebounceTasks.removeValue(forKey: noteId)?.cancel()
        statsDebounceTasks[noteId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.pendingDocumentSaves.isCurrentDraft(identity) else { return }
            self.processDebouncedDraftMetrics(for: noteId)
        }
        pendingSaveTasks.removeValue(forKey: noteId)?.cancel()
        pendingSaveTasks[noteId] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.pendingDocumentSaves.isCurrentDraft(identity) else { return }
            self.pendingSaveTasks.removeValue(forKey: noteId)
            self.nativePersistence.autosaveDue[noteId] = identity
            self.submitNativeAutosave(noteId: noteId)
        }
    }

    func processDebouncedDraftMetrics(for noteId: UUID) {
        statsDebounceTasks.removeValue(forKey: noteId)
        enqueueNativeDraftPreparation(noteId: noteId)
    }

    @discardableResult
    func publishPreparedNativeDraft(_ prepared: NativePreparedDraft) -> Bool {
        let identity = prepared.identity
        let noteId = identity.noteID
        guard pendingDocumentSaves.isCurrentDraft(identity) else { return false }
        guard prepared.attachmentInputs == NativeDraftAttachmentInput.capture(attachmentsByNoteId[noteId] ?? []) else {
            enqueueNativeDraftPreparation(noteId: noteId)
            return false
        }
        _ = pendingDocumentSaves.setRetainedCostBytes(prepared.retainedCostBytes, for: identity)
        guard let base = baseNote(for: noteId) else { return true }
        let metrics = prepared.metrics
        let now = Date()
        let previous = liveDraftMetadata[noteId]?.sidebarSignature(isLocked: base.isLocked)
            ?? LiveDraftMetadata.sidebarSignature(for: base)
        let next = LiveDraftMetadata(
            title: metrics.title, snippet: metrics.snippet, plainText: metrics.plainText,
            tags: metrics.tags, hasChecklist: metrics.hasChecklist,
            hasAttachments: metrics.hasAttachments, hasTables: metrics.hasTables,
            hasSketches: metrics.hasSketches, hasLinks: metrics.hasLinks,
            hasMath: metrics.hasMath, wordCount: metrics.wordCount,
            characterCount: metrics.characterCount,
            thumbnailAttachmentId: base.thumbnailAttachmentId ?? metrics.thumbnailAttachmentId,
            updatedAt: now
        )
        liveDraftMetadata[noteId] = next
        nativePersistence.metricsIdentities[noteId] = identity
        synchronizeDraftCatalogMetadata(for: noteId)
        guard pendingDocumentSaves.isCurrentDraft(identity) else { return false }
        if sidebarStore.selectedNoteId == noteId {
            editorStatsStore.update(
                wordCount: metrics.wordCount, characterCount: metrics.characterCount,
                tags: metrics.tags,
                backlinksCount: isInspectorVisible ? activeBacklinks.count : editorStatsStore.backlinksCount,
                outgoingLinksCount: isInspectorVisible ? activeOutgoingLinks.count : editorStatsStore.outgoingLinksCount,
                updatedAt: now,
                createdAt: base.createdAt
            )
        }
        if previous != next.sidebarSignature(isLocked: base.isLocked) || sidebarStore.viewMode == .gallery {
            if previous.title != next.title { invalidateDerivedNoteCaches() }
            rebuildSidebarSnapshot()
            if drawioStore.isBootstrapped {
                drawioStore.notifyNativeNoteTitleOrMetricsChanged(noteId: noteId, newTitle: metrics.title)
            }
        }
        return true
    }

    /// Explicit callers wait for the checked writer barrier; the 300 ms path only submits.
    func commitDocumentSave(noteId: UUID) {
        pendingSaveTasks.removeValue(forKey: noteId)?.cancel()
        statsDebounceTasks.removeValue(forKey: noteId)?.cancel()
        _ = flushNativeNoteWritesReportingOutcome()
    }

    func permanentlyDeleteNoteAndDiscardDraft(id: UUID, repository: NoteRepository) throws {
        try withNativeNoteLifecycleBarrier(allowingPendingNoteIDs: [id]) {
            do {
                try repository.permanentlyDeleteNote(id: id)
            } catch {
                let deletionError = error
                // The row may already be gone when attachment cleanup fails.
                do {
                    if try repository.fetchNote(id: id) == nil {
                        try discardConfirmedNativeNoteDraft(noteId: id)
                        reloadAll()
                    }
                } catch {}
                throw deletionError
            }
            try discardConfirmedNativeNoteDraft(noteId: id)
        }
    }

    @discardableResult
    func retireDurableNativeNoteOverlay(noteId: UUID) -> Bool {
        guard pendingDocumentSaves.currentIdentity(for: noteId) == nil else { return false }
        liveDraftDocuments.removeValue(forKey: noteId)
        liveDraftMetadata.removeValue(forKey: noteId)
        nativePersistence.liveIdentities.removeValue(forKey: noteId)
        nativePersistence.metricsIdentities.removeValue(forKey: noteId)
        nativePersistence.writeGenerations.removeValue(forKey: noteId)
        nativePersistence.autosaveDue.removeValue(forKey: noteId)
        nativePersistence.capacityWaiting.remove(noteId)
        nativePersistence.preparationPending.remove(noteId)
        nativePersistence.projectionPending.remove(noteId)
        nativePersistence.projectionDormant.remove(noteId)
        nativePersistence.committedOverlays.removeValue(forKey: noteId)
        synchronizeDraftCatalogMetadata(for: noteId)
        refreshNoteBodyPins()
        return true
    }

    func discardConfirmedNativeNoteDraft(noteId: UUID) throws {
        guard let context = nativePersistence.barrier, context.phase == .mutation,
              context.acceptedDrained else {
            throw NativeWriteBarrierError(outcome: nativeNoteFlushOutcome(
                drainFailure: "Confirmed draft deletion requires the active native lifecycle lease."
            ))
        }
        _ = try context.coordinator.retireFailedWriteAfterConfirmedLifecycleChange(
            noteID: noteId, lease: context.lease
        )
        discardDocumentDraft(noteId: noteId)
    }

    private func discardDocumentDraft(noteId: UUID) {
        pendingSaveTasks.removeValue(forKey: noteId)?.cancel()
        statsDebounceTasks.removeValue(forKey: noteId)?.cancel()
        pendingDocumentSaves.discard(noteId: noteId)
        liveDraftDocuments.removeValue(forKey: noteId)
        liveDraftMetadata.removeValue(forKey: noteId)
        nativePersistence.liveIdentities.removeValue(forKey: noteId)
        nativePersistence.metricsIdentities.removeValue(forKey: noteId)
        nativePersistence.writeGenerations.removeValue(forKey: noteId)
        nativePersistence.autosaveDue.removeValue(forKey: noteId)
        nativePersistence.capacityWaiting.remove(noteId)
        nativePersistence.preparationPending.remove(noteId)
        nativePersistence.projectionPending.remove(noteId)
        nativePersistence.projectionDormant.remove(noteId)
        nativePersistence.committedOverlays.removeValue(forKey: noteId)
        nativePersistence.versionSnapshots.discard(noteID: noteId)
        lastAutoSnapshotDate.removeValue(forKey: noteId)
        lastAutoSnapshotCharCount.removeValue(forKey: noteId)
        synchronizeDraftCatalogMetadata(for: noteId)
        refreshNoteBodyPins()
        resumeDeferredNoteCatalogReload()
    }

    /// Store replacement has already drained and rotated the buffer before this UI cleanup.
    func discardAllDocumentDrafts() {
        guard !pendingDocumentSaves.hasPendingSaves else { return }
        for task in pendingSaveTasks.values { task.cancel() }
        for task in statsDebounceTasks.values { task.cancel() }
        pendingSaveTasks.removeAll()
        statsDebounceTasks.removeAll()
        let noteIds = Set(liveDraftMetadata.keys)
        liveDraftDocuments.removeAll()
        liveDraftMetadata.removeAll()
        nativePersistence.liveIdentities.removeAll()
        nativePersistence.metricsIdentities.removeAll()
        nativePersistence.writeGenerations.removeAll()
        nativePersistence.autosaveDue.removeAll()
        nativePersistence.capacityWaiting.removeAll()
        nativePersistence.committedOverlays.removeAll()
        nativePersistence.preparationPending.removeAll()
        nativePersistence.projectionPending.removeAll()
        nativePersistence.projectionDormant.removeAll()
        nativePersistence.dormantFollowupChanges = []
        nativePersistence.projectionFailureDescription = nil
        nativePersistence.contextRefreshPending = false
        nativePersistence.dormantContextRefresh = false
        nativePersistence.activeContextRequestID = UUID()
        nativePersistence.preparationTask?.cancel()
        nativePersistence.preparationTask = nil
        nativePersistence.preparationTaskID = nil
        nativePersistence.preparingIdentity = nil
        nativePersistence.followupTask?.cancel()
        nativePersistence.followupTask = nil
        nativePersistence.followupTaskID = nil
        nativePersistence.followupChanges = []
        nativePersistence.versionSnapshots.reset()
        lastAutoSnapshotDate.removeAll()
        lastAutoSnapshotCharCount.removeAll()
        for noteId in noteIds { synchronizeDraftCatalogMetadata(for: noteId) }
        refreshNoteBodyPins()
    }

    var pendingNativeNoteSaveRevisions: [UUID: EditorWriteTicket] {
        pendingDocumentSaves.pendingState.issuedTickets
    }

    public func flushPendingSaves(flushDrawioCanvas: Bool = true) {
        _ = flushPendingSavesReportingOutcome(flushDrawioCanvas: flushDrawioCanvas)
    }

    @discardableResult
    func flushPendingSavesReportingOutcome(
        flushDrawioCanvas: Bool = true
    ) -> NativeNoteFlushOutcome {
        do {
            return try performNativeWriteBarrier(allowingPendingNoteIDs: []) {
                blockWorkspaceStore.flushPendingPageSaves()
                if flushDrawioCanvas && drawioStore.isBootstrapped {
                    drawioStore.canvasController.flushSnapshotNow()
                }
                try? repository?.saveSettings(settings)
            }.outcome
        } catch let error as NativeWriteBarrierError {
            return error.outcome
        } catch {
            return nativeNoteFlushOutcome(drainFailure: error.localizedDescription)
        }
    }
}
