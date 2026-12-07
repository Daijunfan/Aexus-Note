import Foundation
import AexusCore

private enum NoteCatalogProjectionError: Error { case missingSmartFolderResult(UUID), needsFreshCarrier }
private enum NoteCatalogAdmission { case admitted, stale, deferred }
struct NoteCatalogPreparedDraftInput: Equatable { let identity: EditorDraftIdentity; let attachments: [NativeDraftAttachmentInput] }

@MainActor
final class NoteCatalogRuntime {
    var referencesByID: [UUID: NoteRowReference] = [:], bodyReferences: [UUID: NoteRowReference] = [:]
    var canonicalBodyIDs: Set<UUID> = [], explicitRecoveryRequest: UUID?, deferredFullReload = false
    var fullReloadAfterCarrierEpoch: UUID?, freshDraftCarriers: [UUID: AexusCore.NoteSummary] = [:]
    var preparedDraftInputs: [UUID: NoteCatalogPreparedDraftInput] = [:]
}

struct NoteCatalogProjectionFrame: Equatable, Sendable {
    let storeEpoch: UUID, mutationGeneration: UUID, smartFolders: [SmartFolder], attachments: [Attachment]
    let draftIdentities: [UUID: EditorDraftIdentity], draftPatches: [UUID: NoteCatalogDraftPatch], unlockedNoteIDs: Set<UUID>
    func matchesRuleInputs(of other: Self) -> Bool {
        storeEpoch == other.storeEpoch && mutationGeneration == other.mutationGeneration && smartFolders == other.smartFolders
            && attachments == other.attachments && draftIdentities == other.draftIdentities && draftPatches == other.draftPatches
    }
}

struct NoteCatalogProjectionState {
    let snapshot: SmartFolderCatalogSnapshot, frame: NoteCatalogProjectionFrame, referenceDate: Date; var contentRevisionPending = false
}
private struct NoteCatalogProjectionDraft: Sendable {
    let baseline: AexusCore.NoteSummary?, metadata: NoteCatalogDraftPatch?, plainText: String?, document: NoteDocument?
}
private typealias NoteCatalogProjectionResult = NoteCatalogSnapshot

private struct NoteCatalogProjectionRequest: Sendable {
    let frame: NoteCatalogProjectionFrame, drafts: [UUID: NoteCatalogProjectionDraft], referenceDate: Date

    func makePlans() -> [UUID: SmartFolderEvaluationPlan] {
        Dictionary(uniqueKeysWithValues: frame.smartFolders.map { ($0.id, SmartFolderEvaluationPlan(smartFolder: $0, referenceDate: referenceDate)) })
    }

    func makeOverlays(repository: NoteRepository, requirements: SmartFolderInputRequirements, refreshLockedDraftCarriers: Bool) throws -> [UUID: SmartFolderDraftOverlay] {
        guard !drafts.isEmpty else { return [:] }
        var missing: [UUID] = [], bases: [UUID: AexusCore.NoteSummary] = [:], refreshIDs = Set<UUID>()
        for (id, d) in drafts {
            if let b = d.baseline { bases[id] = b } else { missing.append(id) }
            if refreshLockedDraftCarriers, d.baseline?.isLocked != false { refreshIDs.insert(id) }
        }
        if !missing.isEmpty { for s in try repository.fetchNoteSummaries(ids: missing, includeDeleted: true) { bases[s.id] = s } }
        if !refreshIDs.isEmpty { for s in try repository.fetchNoteSummaries() where !s.isLocked && refreshIDs.contains(s.id) { bases[s.id] = s } }
        var kindsByNote: [UUID: Set<AttachmentKind>] = [:]
        if requirements.contains(.attachmentKinds) {
            for a in frame.attachments where drafts[a.noteId] != nil { kindsByNote[a.noteId, default: []].insert(a.kind) }
        }
        let needsChecklist = requirements.contains(.checklist), needsAudio = requirements.contains(.audioSegment)
        var result: [UUID: SmartFolderDraftOverlay] = [:]
        for (id, d) in drafts {
            guard let stored = bases[id] else { continue }
            var checklist: SmartFolderChecklistState?, hasAudio: Bool?
            if (needsChecklist || needsAudio), let doc = d.document {
                var hasAny = false, hasUnchecked = false, audio = false
                for seg in doc.segments {
                    switch seg {
                    case .richText(_, let paras) where needsChecklist:
                        for p in paras where p.style == .checklist { hasAny = true; if !p.isChecked { hasUnchecked = true } }
                    case .audio where needsAudio: audio = true
                    default: break
                    }
                }
                if needsChecklist { checklist = SmartFolderChecklistState(hasAny: hasAny, hasUnchecked: hasUnchecked) }
                if needsAudio { hasAudio = audio }
            }
            result[id] = SmartFolderDraftOverlay(
                input: SmartFolderRuleInput(
                    summary: d.metadata?.applying(to: stored) ?? stored, plainText: stored.isLocked ? "" : d.plainText,
                    checklist: checklist, hasAudioSegment: hasAudio, attachmentKinds: requirements.contains(.attachmentKinds) ? (kindsByNote[id] ?? []) : nil
                ), replacesMetadata: d.metadata != nil
            )
        }
        return result
    }

    func load(repository: NoteRepository, refreshLockedDraftCarriers: Bool = false) throws -> NoteCatalogProjectionResult {
        try Task.checkCancellation()
        return try repository.database.readTransaction { _ in
            let plans = makePlans()
            let reqs = plans.values.reduce(into: SmartFolderInputRequirements()) { $0.formUnion($1.requiredInputs) }
            let overlays = try makeOverlays(repository: repository, requirements: reqs, refreshLockedDraftCarriers: refreshLockedDraftCarriers)
            let snapshot = try repository.fetchNoteCatalogSnapshot(plans: plans, overlays: overlays)
            if !refreshLockedDraftCarriers, snapshot.smartFolders.persistedSummaries.contains(where: {
                !$0.isLocked && drafts[$0.id] != nil && overlays[$0.id]?.input.summary.isLocked != false
            }) { throw NoteCatalogProjectionError.needsFreshCarrier }
            try Task.checkCancellation(); return snapshot
        }
    }
}

@MainActor
extension AppState {
    var activeNoteSummaries: [AexusCore.NoteSummary] { noteCatalogStore.activeSummaries }
    var activeListNoteSummaries: [AexusCore.NoteSummary] { noteCatalogStore.activeListSummaries }
    var recentlyDeletedNoteSummaries: [AexusCore.NoteSummary] { noteCatalogStore.recentlyDeletedSummaries }
    var noteSummariesById: [UUID: AexusCore.NoteSummary] { noteCatalogStore.summariesById }
    var readableActiveNoteMetadata: [ReadableNoteMetadata] { activeNoteSummaries.compactMap { readableNoteMetadata(for: $0.id) } }
    var displayedNoteRows: [NoteRowModel] { sidebarStore.snapshot.displayedNotes }
    var pinnedNoteRows: [NoteRowModel] { sidebarStore.snapshot.pinnedNotes }
    func noteRows(inFolder id: UUID) -> [NoteRowModel] { sidebarStore.snapshot.directNotesByFolder[id] ?? [] }
    func noteSummary(for id: UUID) -> AexusCore.NoteSummary? { noteCatalogStore.summary(for: id) }
    func noteBodyReference(for id: UUID) -> NoteRowReference? { noteCatalogRuntime.referencesByID[id] }
    func liveNoteTitle(for id: UUID) -> String? { referenceNoteSummary(for: id)?.title }
    func nativeNoteCatalogGeneration(for id: UUID) -> UUID { noteCatalogMutationGenerations[id] ?? noteCatalogMutationEpoch }

    func referenceNoteSummary(for id: UUID) -> AexusCore.NoteSummary? {
        if let s = unlockedNoteCache[id] { let sum = AexusCore.NoteSummary(s); return noteCatalogStore.draftMetadata(for: id)?.applying(to: sum) ?? sum }
        return noteCatalogStore.listSummary(for: id)
    }
    var referenceNoteSummariesById: [UUID: AexusCore.NoteSummary] {
        var r = noteCatalogStore.summariesById
        for id in r.keys { if let p = noteCatalogStore.draftMetadata(for: id), let s = r[id] { r[id] = p.applying(to: s) } }
        for id in unlockedNoteCache.keys { r[id] = referenceNoteSummary(for: id) }
        return r
    }
    var persistedReferenceNoteSummariesById: [UUID: AexusCore.NoteSummary] {
        var r = noteCatalogStore.summariesById
        for (id, s) in unlockedNoteCache where r[id] != nil { r[id] = AexusCore.NoteSummary(s) }
        return r
    }
    func persistedReferenceNoteSummary(for id: UUID) -> AexusCore.NoteSummary? {
        guard let stored = noteCatalogStore.summary(for: id) else { return nil }
        return unlockedNoteCache[id].map { AexusCore.NoteSummary($0) } ?? stored
    }

    @discardableResult
    func cacheHydratedNoteBody(_ note: Note, reference: NoteRowReference) -> Bool {
        guard note.id == reference.noteID, noteBodyReference(for: note.id) == reference else { return false }
        noteCatalogRuntime.canonicalBodyIDs.remove(note.id)
        let retained = noteBodyCache.insert(note)
        noteCatalogRuntime.bodyReferences[note.id] = retained ? reference : nil
        pruneNoteBodyProvenance(); return retained
    }
    @discardableResult
    private func cacheCanonicalActionBody(_ note: Note) -> Bool {
        if let ref = noteBodyReference(for: note.id) { guard ref.isCanonicalUUIDKey else { return false }; return cacheHydratedNoteBody(note, reference: ref) }
        let retained = noteBodyCache.insert(note); noteCatalogRuntime.bodyReferences.removeValue(forKey: note.id)
        if retained { noteCatalogRuntime.canonicalBodyIDs.insert(note.id) }
        pruneNoteBodyProvenance(); return retained
    }
    private func pruneNoteBodyProvenance() {
        noteCatalogRuntime.bodyReferences = noteCatalogRuntime.bodyReferences.filter { noteBodyCache.peek(for: $0.key) != nil }
        noteCatalogRuntime.canonicalBodyIDs = Set(noteCatalogRuntime.canonicalBodyIDs.filter { noteBodyCache.peek(for: $0) != nil })
    }
    private func hasActiveDraftOrSession(for id: UUID) -> Bool {
        pendingDocumentSaves.currentIdentity(for: id) != nil || liveDraftDocuments[id] != nil
            || nativePersistence.committedOverlays[id] != nil || unlockedNoteCache[id] != nil
    }

    @discardableResult
    private func installNoteBodyReferences(_ references: [UUID: NoteRowReference], advanceChangedGenerations: Bool) -> Bool {
        let prev = noteCatalogRuntime.referencesByID
        let changedIDs = Set(prev.keys).union(references.keys).filter { prev[$0] != references[$0] }
        for id in changedIDs {
            let keepsBase = hasActiveDraftOrSession(for: id)
            if let src = noteCatalogRuntime.bodyReferences[id], src != references[id], !keepsBase {
                noteBodyCache.removeValue(for: id); noteCatalogRuntime.bodyReferences.removeValue(forKey: id)
            }
            if noteCatalogRuntime.canonicalBodyIDs.contains(id), let ref = references[id] {
                noteCatalogRuntime.canonicalBodyIDs.remove(id)
                if ref.isCanonicalUUIDKey { noteCatalogRuntime.bodyReferences[id] = ref } else if !keepsBase { noteBodyCache.removeValue(for: id) }
            }
        }
        noteCatalogRuntime.referencesByID = references
        if advanceChangedGenerations, !changedIDs.isEmpty {
            for id in changedIDs { noteCatalogMutationGenerations[id] = UUID() }
            nativePersistence.followupGeneration = UUID(); invalidateDerivedNoteCaches()
        }
        pruneNoteBodyProvenance(); return !changedIDs.isEmpty
    }

    private func invalidateChangedReferenceBodies(_ catalog: NoteCatalogSnapshot) {
        var next: [UUID: AexusCore.NoteSummary] = [:]
        for s in catalog.smartFolders.persistedSummaries { next[s.id] = s }
        for s in catalog.recentlyDeletedSummaries { next[s.id] = s }
        let prev = noteCatalogStore.summariesById; var changed = false
        for (id, s) in next {
            guard let old = prev[id], old != s, let ref = noteBodyReference(for: id), catalog.referencesByID[id] == ref else { continue }
            noteCatalogMutationGenerations[id] = UUID(); changed = true
            guard !hasActiveDraftOrSession(for: id) else { continue }
            if let c = noteBodyCache.peek(for: id), noteCatalogRuntime.bodyReferences[id] == ref, AexusCore.NoteSummary(c) == s { continue }
            noteBodyCache.removeValue(for: id); noteCatalogRuntime.bodyReferences.removeValue(forKey: id); noteCatalogRuntime.canonicalBodyIDs.remove(id)
        }
        if changed { nativePersistence.followupGeneration = UUID(); invalidateDerivedNoteCaches() }
    }

    func readableNoteMetadata(for id: UUID) -> ReadableNoteMetadata? {
        guard let s = unlockedNoteCache[id] else { return noteCatalogStore.readableMetadata(for: id) }
        let d = noteCatalogStore.draftMetadata(for: id)
        return ReadableNoteMetadata(id: s.id, folderId: s.folderId, title: d?.title ?? s.title, snippet: d?.snippet ?? s.snippet,
                                    tags: d?.tags ?? s.tags, isLocked: s.isLocked, isDeleted: s.isDeleted, updatedAt: d?.updatedAt ?? s.updatedAt)
    }

    func markNoteCatalogMutation(for id: UUID? = nil) {
        if let id { noteCatalogMutationGenerations[id] = UUID() }
        else { noteCatalogMutationEpoch = UUID(); noteCatalogMutationGenerations.removeAll(keepingCapacity: true) }
        nativePersistence.followupGeneration = UUID(); invalidateDerivedNoteCaches()
    }

    private var noteCatalogPublicationIsDeferred: Bool {
        noteCatalogRuntime.deferredFullReload || noteCatalogRuntime.fullReloadAfterCarrierEpoch == pendingDocumentSaves.storeEpoch
    }

    @discardableResult
    func recordCommittedNote(_ note: Note, expectedCatalogGeneration: UUID) -> Bool {
        guard nativeNoteCatalogGeneration(for: note.id) == expectedCatalogGeneration else { return false }
        let summary = AexusCore.NoteSummary(note)
        guard noteCatalogStore.canUpdateCommittedMetadata(summary), noteBodyReference(for: note.id)?.isCanonicalUUIDKey == true else {
            requestNoteCatalogReload(recoverCommittedOverlays: false); return false
        }
        refreshNoteBodyPins(); guard cacheCanonicalActionBody(note) else { return false }
        if smartFolders.isEmpty, !noteCatalogPublicationIsDeferred { _ = noteCatalogStore.updateCommittedMetadata(summary) }
        markNoteCatalogMutation(for: note.id)
        if !smartFolders.isEmpty || noteCatalogPublicationIsDeferred { requestNoteCatalogProjectionRefresh() }
        return true
    }

    func recordCommittedNote(_ note: Note) {
        refreshNoteBodyPins(); cacheCanonicalActionBody(note)
        var requiresProjection = true
        if smartFolders.isEmpty, !noteCatalogPublicationIsDeferred, noteBodyReference(for: note.id)?.isCanonicalUUIDKey != false {
            if case .requiresReload = noteCatalogStore.updateCommittedMetadata(AexusCore.NoteSummary(note)) {} else { requiresProjection = false }
        }
        markNoteCatalogMutation(for: note.id)
        if requiresProjection { requestNoteCatalogReload(recoverCommittedOverlays: false) }
    }

    func pinNoteBody(_ id: UUID) { noteBodyPinCounts[id, default: 0] += 1; refreshNoteBodyPins() }
    func unpinNoteBody(_ id: UUID) { guard let c = noteBodyPinCounts[id] else { return }; noteBodyPinCounts[id] = c <= 1 ? nil : c - 1; refreshNoteBodyPins() }
    func refreshNoteBodyPins() { noteBodyCache.setPinnedIDs(requiredNoteBodyPins) }

    private var requiredNoteBodyPins: Set<UUID> {
        var ids = Set(noteBodyPinCounts.keys)
        ids.formUnion(liveDraftDocuments.keys); ids.formUnion(pendingDocumentSaves.pendingNoteIds)
        ids.formUnion(nativePersistence.committedOverlays.keys); ids.formUnion(unlockedNoteCache.keys)
        if let selectedNoteId { ids.insert(selectedNoteId) }
        return ids
    }

    func cachedBaseNoteBody(for id: UUID) -> Note? {
        if let s = unlockedNoteCache[id] { return s }
        guard var note = noteBodyCache.value(for: id) else { return nil }
        let ref = noteBodyReference(for: id), src = noteCatalogRuntime.bodyReferences[id]
        if let ref {
            guard src == ref || (noteCatalogRuntime.canonicalBodyIDs.contains(id) && ref.isCanonicalUUIDKey) else {
                return (pendingDocumentSaves.currentIdentity(for: id) != nil || nativePersistence.committedOverlays[id] != nil) ? note : nil
            }
        } else {
            guard noteCatalogRuntime.canonicalBodyIDs.contains(id) || pendingDocumentSaves.currentIdentity(for: id) != nil || liveDraftDocuments[id] != nil else { return nil }
        }
        if let stored = noteCatalogStore.summary(for: id), ref != nil {
            guard stored.isLocked == note.isLocked else { noteBodyCache.removeValue(for: id); noteCatalogRuntime.bodyReferences.removeValue(forKey: id); return nil }
            note.folderId = stored.folderId; note.isPinned = stored.isPinned; note.isQuickNote = stored.isQuickNote
            note.isDeleted = stored.isDeleted; note.deletedAt = stored.deletedAt; note.createdAt = stored.createdAt; note.updatedAt = stored.updatedAt; note.sortOrder = stored.sortOrder
        }
        return note
    }

    func cachedNoteBody(for id: UUID) -> Note? {
        if let s = unlockedNoteCache[id] { return applyingLiveDraft(to: s) }
        if let ref = noteBodyReference(for: id) {
            guard noteCatalogRuntime.bodyReferences[id] == ref || (noteCatalogRuntime.canonicalBodyIDs.contains(id) && ref.isCanonicalUUIDKey) else { return nil }
        } else { guard noteCatalogRuntime.canonicalBodyIDs.contains(id) else { return nil } }
        return cachedBaseNoteBody(for: id).map { applyingLiveDraft(to: $0) }
    }

    func hydrateNoteForAction(id: UUID) throws -> Note? {
        refreshNoteBodyPins()
        if let cached = cachedNoteBody(for: id) { return cached }
        let repo = try requireRepository()
        if let ref = noteBodyReference(for: id), let loaded = try repo.fetchNote(reference: ref) {
            cacheHydratedNoteBody(loaded, reference: ref); return applyingLiveDraft(to: unlockedNoteCache[id] ?? loaded)
        }
        let resolved = try fetchCurrentReferenceBodies(ids: [id], repository: repo); requestNoteCatalogReload()
        guard let ref = resolved.references[id], let loaded = resolved.bodies[ref] else { return nil }
        cacheActionReferenceBody(loaded, reference: ref); return applyingLiveDraft(to: unlockedNoteCache[id] ?? loaded)
    }

    private func cacheActionReferenceBody(_ note: Note, reference: NoteRowReference) {
        guard note.id == reference.noteID, !cacheHydratedNoteBody(note, reference: reference) else { return }
        noteCatalogRuntime.canonicalBodyIDs.remove(note.id)
        if noteBodyCache.insert(note) { noteCatalogRuntime.bodyReferences[note.id] = reference }
        pruneNoteBodyProvenance()
    }

    func hydrateNotesForAction(ids: [UUID]) throws -> [Note] {
        guard !ids.isEmpty else { return [] }
        refreshNoteBodyPins()
        var bodies: [UUID: Note] = [:], missing: [UUID] = [], seen: Set<UUID> = []
        for id in ids where seen.insert(id).inserted { if let c = cachedNoteBody(for: id) { bodies[id] = c } else { missing.append(id) } }
        if !missing.isEmpty {
            let repo = try requireRepository()
            for (ref, note) in try repo.fetchNotes(references: missing.compactMap { noteBodyReference(for: $0) }) {
                cacheHydratedNoteBody(note, reference: ref); bodies[ref.noteID] = applyingLiveDraft(to: unlockedNoteCache[ref.noteID] ?? note)
            }
            let unresolved = missing.filter { bodies[$0] == nil }
            if !unresolved.isEmpty {
                let current = try fetchCurrentReferenceBodies(ids: unresolved, repository: repo); requestNoteCatalogReload()
                for id in unresolved {
                    guard let ref = current.references[id], let note = current.bodies[ref] else { continue }
                    cacheActionReferenceBody(note, reference: ref); bodies[id] = applyingLiveDraft(to: unlockedNoteCache[id] ?? note)
                }
            }
        }
        return try ids.map { guard let note = bodies[$0] else { throw RepositoryError.noteNotFound($0) }; return note }
    }

    private func fetchCurrentReferenceBodies(ids: [UUID], repository: NoteRepository) throws -> (references: [UUID: NoteRowReference], bodies: [NoteRowReference: Note]) {
        try repository.database.readTransaction { _ in
            let catalog = try repository.fetchNoteCatalogSnapshot(plans: [:])
            return (catalog.referencesByID, try repository.fetchNotes(references: ids.compactMap { catalog.referencesByID[$0] }))
        }
    }

    func effectiveNoteBodyForFeature(_ stored: Note) -> Note { applyingLiveDraft(to: unlockedNoteCache[stored.id] ?? stored) }

    private func applyingLiveDraft(to original: Note) -> Note {
        var note = original; let canRead = !note.isLocked || unlockedNoteCache[note.id] != nil
        if let doc = liveDraftDocuments[note.id] ?? pendingDocumentSaves.latestDocument(for: note.id), canRead { note.document = doc }
        if let m = liveDraftMetadata[note.id] {
            note.title = m.title; note.hasChecklist = m.hasChecklist; note.hasAttachments = m.hasAttachments; note.hasTables = m.hasTables
            note.hasSketches = m.hasSketches; note.hasLinks = m.hasLinks; note.hasMath = m.hasMath; note.wordCount = m.wordCount
            note.characterCount = m.characterCount; note.updatedAt = m.updatedAt
            if canRead { note.snippet = m.snippet; note.plainText = m.plainText; note.tags = m.tags }
        }
        return note
    }

    func prepareNoteCatalogReload(attachments: [Attachment]) -> Bool {
        let grouped = Dictionary(grouping: attachments, by: \.noteId), waiting = unpreparedNoteCatalogDraftIDs(attachmentsByNote: grouped)
        guard !waiting.isEmpty else { noteCatalogRuntime.deferredFullReload = false; return true }
        noteCatalogRuntime.deferredFullReload = true; attachmentsByNoteId = grouped
        for id in waiting { enqueueNativeDraftPreparation(noteId: id) }
        return false
    }

    private func unpreparedNoteCatalogDraftIDs(attachmentsByNote: [UUID: [Attachment]]) -> [UUID] {
        pendingDocumentSaves.pendingNoteIds.filter { id in
            guard let identity = pendingDocumentSaves.currentIdentity(for: id) else { return false }
            let expected = NoteCatalogPreparedDraftInput(identity: identity, attachments: NativeDraftAttachmentInput.capture(attachmentsByNote[id] ?? []))
            return nativePersistence.metricsIdentities[id] != identity || noteCatalogRuntime.preparedDraftInputs[id] != expected
        }
    }

    func resumeDeferredNoteCatalogReload() { requestDeferredNoteCatalogReloadIfReady() }

    private func requestDeferredNoteCatalogReloadIfReady() {
        guard noteCatalogRuntime.deferredFullReload, unpreparedNoteCatalogDraftIDs(attachmentsByNote: attachmentsByNoteId).isEmpty,
              noteCatalogReloadTask == nil else { return }
        noteCatalogReloadTask = Task { [weak self] in
            await Task.yield(); guard let self else { return }
            self.noteCatalogReloadTask = nil
            guard !Task.isCancelled, self.noteCatalogRuntime.deferredFullReload,
                  self.unpreparedNoteCatalogDraftIDs(attachmentsByNote: self.attachmentsByNoteId).isEmpty else { return }
            self.reloadAll()
        }
    }

    @discardableResult
    func reloadNoteCatalog(smartFolders requestedFolders: [SmartFolder], attachments: [Attachment], referenceDate: Date = Date()) throws -> Bool {
        let repo = try requireRepository(), pins = requiredNoteBodyPins
        let request = captureNoteCatalogProjection(smartFolders: requestedFolders, attachments: attachments, referenceDate: referenceDate)
        let loaded: (NoteCatalogProjectionResult, [NoteRowReference: Note])
        do {
            loaded = try repo.database.readTransaction { _ in
                let r = try request.load(repository: repo)
                return (r, try repo.fetchNotes(references: pins.compactMap { r.referencesByID[$0] }))
            }
        } catch NoteCatalogProjectionError.needsFreshCarrier {
            noteCatalogRuntime.fullReloadAfterCarrierEpoch = pendingDocumentSaves.storeEpoch
            requestNoteCatalogReload(recoverCommittedOverlays: false); return false
        }
        let (result, pinnedBodies) = loaded
        var pendingBases: [UUID: Note] = [:]
        let prevRefs = noteCatalogRuntime.bodyReferences, prevCanonical = noteCatalogRuntime.canonicalBodyIDs
        for id in pins where liveDraftDocuments[id] != nil || pendingDocumentSaves.currentIdentity(for: id) != nil {
            if let note = noteBodyCache.peek(for: id) { pendingBases[id] = note }
        }
        markNoteCatalogMutation(); installNoteBodyReferences(result.referencesByID, advanceChangedGenerations: false)
        noteCatalogStore.replacePersisted(active: result.smartFolders.persistedSummaries, recentlyDeleted: result.recentlyDeletedSummaries)
        publishDraftCatalogMetadata(request.frame.draftPatches)
        noteBodyCache.removeAll(); noteCatalogRuntime.bodyReferences.removeAll(keepingCapacity: true)
        noteCatalogRuntime.canonicalBodyIDs.removeAll(keepingCapacity: true); noteBodyCache.setPinnedIDs(pins)
        for (ref, note) in pinnedBodies { cacheHydratedNoteBody(note, reference: ref); pendingBases.removeValue(forKey: note.id) }
        for (id, note) in pendingBases where noteBodyCache.insert(note) {
            noteCatalogRuntime.bodyReferences[id] = prevRefs[id]
            if prevCanonical.contains(id) { noteCatalogRuntime.canonicalBodyIDs.insert(id) }
        }
        noteCatalogProjectionState = NoteCatalogProjectionState(
            snapshot: result.smartFolders, frame: projectionFrame(smartFolders: requestedFolders, attachments: attachments),
            referenceDate: referenceDate, contentRevisionPending: true
        )
        noteCatalogRuntime.explicitRecoveryRequest = nil; noteCatalogRuntime.fullReloadAfterCarrierEpoch = nil
        noteCatalogRuntime.freshDraftCarriers.removeAll(keepingCapacity: true); resumeNativeCommittedOverlayRefresh()
        return true
    }

    func evaluateSmartFolderMatchCount(_ smartFolder: SmartFolder) throws -> Int {
        let repo = try requireRepository(), request = captureNoteCatalogProjection(smartFolders: [smartFolder])
        let snapshot: SmartFolderCatalogSnapshot
        do { snapshot = try request.load(repository: repo).smartFolders }
        catch NoteCatalogProjectionError.needsFreshCarrier { requestNoteCatalogReload(recoverCommittedOverlays: false); throw NoteCatalogProjectionError.needsFreshCarrier }
        guard let indices = snapshot.matchingIndicesByFolder[smartFolder.id] else { throw NoteCatalogProjectionError.missingSmartFolderResult(smartFolder.id) }
        return indices.count
    }

    func requestNoteCatalogReload(recoverCommittedOverlays: Bool = true) {
        if recoverCommittedOverlays { noteCatalogRuntime.explicitRecoveryRequest = UUID() }
        requestNoteCatalogProjectionRefresh()
    }

    private func requestNoteCatalogProjectionRefresh() {
        guard noteCatalogProjectionTask == nil, let repository else { return }
        noteCatalogProjectionTask = Task { [weak self] in
            await Task.yield(); defer { self?.noteCatalogProjectionTask = nil }
            projectionLoop: while !Task.isCancelled {
                if self?.noteCatalogRuntime.deferredFullReload == true { self?.requestDeferredNoteCatalogReloadIfReady(); break }
                guard self?.canPrepareNoteCatalogProjection == true, let req = self?.captureNoteCatalogProjection() else { break }
                let recoveryReq = self?.noteCatalogRuntime.explicitRecoveryRequest
                let worker = Task.detached(priority: .userInitiated) { Result { try req.load(repository: repository, refreshLockedDraftCarriers: true) } }
                let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, let curFrame = self?.projectionFrame() else { break }
                guard req.frame == curFrame, recoveryReq == self?.noteCatalogRuntime.explicitRecoveryRequest else { continue }
                do {
                    let snapshot = try result.get()
                    if self?.noteCatalogRuntime.fullReloadAfterCarrierEpoch == req.frame.storeEpoch {
                        self?.prepareFreshNoteCatalogCarriers(snapshot, request: req)
                    } else {
                        var delay: UInt64 = 200_000_000
                        admissionLoop: while !Task.isCancelled {
                            guard let admission = try self?.publishNoteCatalogProjection(snapshot, request: req, recoveryRequest: recoveryReq) else { break projectionLoop }
                            switch admission {
                            case .admitted: break admissionLoop
                            case .stale: continue projectionLoop
                            case .deferred: try await Task.sleep(nanoseconds: delay); delay = min(delay * 2, 1_000_000_000)
                            }
                        }
                    }
                } catch is CancellationError { break } catch { self?.showNoteCatalogRefreshFailure(error) }
                break
            }
        }
    }

    private func prepareFreshNoteCatalogCarriers(_ result: NoteCatalogProjectionResult, request: NoteCatalogProjectionRequest) {
        var carriers: [UUID: AexusCore.NoteSummary] = [:]
        for s in result.smartFolders.persistedSummaries where !s.isLocked && request.drafts[s.id] != nil { carriers[s.id] = s }
        noteCatalogRuntime.freshDraftCarriers = carriers; noteCatalogRuntime.deferredFullReload = true; requestDeferredNoteCatalogReloadIfReady()
    }

    private func catalogAdmissionMayReplacePresentedBody(_ result: NoteCatalogProjectionResult) -> Bool {
        var ids = Set(noteBodyPinCounts.keys); if let selectedNoteId { ids.insert(selectedNoteId) }
        ids = Set(ids.filter { unlockedNoteCache[$0] == nil && noteBodyCache.peek(for: $0) != nil })
        guard !ids.isEmpty else { return false }
        var next: [UUID: AexusCore.NoteSummary] = [:]
        for s in result.smartFolders.persistedSummaries where ids.contains(s.id) { next[s.id] = s }
        for s in result.recentlyDeletedSummaries where ids.contains(s.id) { next[s.id] = s }
        return ids.contains { id in
            noteBodyReference(for: id) != result.referencesByID[id] || noteCatalogStore.summary(for: id) != next[id]
                || (noteCatalogRuntime.canonicalBodyIDs.contains(id) && result.referencesByID[id]?.isCanonicalUUIDKey == false)
        }
    }

    private func prepareNoteCatalogAdmission(_ result: NoteCatalogProjectionResult, request: NoteCatalogProjectionRequest, recoveryRequest: UUID?) -> NoteCatalogAdmission {
        guard request.frame == projectionFrame(), recoveryRequest == noteCatalogRuntime.explicitRecoveryRequest else { return .stale }
        if catalogAdmissionMayReplacePresentedBody(result) {
            guard !nativePersistence.isCapturingNativeDocuments else { return .deferred }
            nativePersistence.isCapturingNativeDocuments = true
            let failure = NativeEditorFlush.capturePendingDocumentChanges()
            nativePersistence.isCapturingNativeDocuments = false
            guard failure == nil else { return .deferred }
        }
        guard request.frame == projectionFrame(), recoveryRequest == noteCatalogRuntime.explicitRecoveryRequest else { return .stale }
        return .admitted
    }

    private func publishNoteCatalogProjection(_ result: NoteCatalogProjectionResult, request: NoteCatalogProjectionRequest, recoveryRequest: UUID?) throws -> NoteCatalogAdmission {
        let admission = prepareNoteCatalogAdmission(result, request: request, recoveryRequest: recoveryRequest)
        guard case .admitted = admission else { return admission }
        let next = try makeSidebarSnapshot(projection: result.smartFolders, recentlyDeleted: result.recentlyDeletedSummaries)
        let prevMutation = noteCatalogProjectionState?.frame.mutationGeneration
        invalidateChangedReferenceBodies(result)
        let refsChanged = installNoteBodyReferences(result.referencesByID, advanceChangedGenerations: noteCatalogStore.hasLoaded)
        let changed = noteCatalogStore.replacePersisted(active: result.smartFolders.persistedSummaries, recentlyDeleted: result.recentlyDeletedSummaries)
        publishDraftCatalogMetadata(request.frame.draftPatches)
        noteCatalogProjectionState = NoteCatalogProjectionState(
            snapshot: result.smartFolders, frame: projectionFrame(), referenceDate: request.referenceDate,
            contentRevisionPending: changed || refsChanged || prevMutation != request.frame.mutationGeneration
        )
        invalidateDerivedNoteCaches(); publishSidebarSnapshot(next)
        if sidebarStore.selectedNoteId != nil { syncEditorStatsFromActiveNote() }
        let explicitRecovery = recoveryRequest != nil && recoveryRequest == noteCatalogRuntime.explicitRecoveryRequest
        if explicitRecovery { noteCatalogRuntime.explicitRecoveryRequest = nil }
        if changed || refsChanged || explicitRecovery { resumeNativeCommittedOverlayRefresh() }
        return .admitted
    }

    private func showNoteCatalogRefreshFailure(_ error: Error) {
        showToast(L10n.t("刷新失败：\(error.localizedDescription)", "Refresh failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
    }
    func rebuildSidebarSnapshot(
        selectedDestinationOverride: SidebarDestination? = nil, selectedTagsOverride: Set<String>? = nil, isSearchActiveOverride: Bool? = nil,
        searchResultsOverride: [SearchResult]? = nil, defaultSortOverride: NoteSortOption? = nil, sortDirectionOverride: SortDirection? = nil,
        accentHexOverride: String? = nil, fullDisplayedNotesOverride: [Note]? = nil
    ) {
        guard let state = currentNoteCatalogProjection() else { return }
        do {
            let next = try makeSidebarSnapshot(
                projection: state.snapshot, recentlyDeleted: recentlyDeletedNoteSummaries, selectedDestinationOverride: selectedDestinationOverride,
                selectedTagsOverride: selectedTagsOverride, isSearchActiveOverride: isSearchActiveOverride, searchResultsOverride: searchResultsOverride,
                defaultSortOverride: defaultSortOverride, sortDirectionOverride: sortDirectionOverride, accentHexOverride: accentHexOverride, fullDisplayedNotesOverride: fullDisplayedNotesOverride
            )
            publishDraftCatalogMetadata(state.frame.draftPatches); noteCatalogProjectionState = state; publishSidebarSnapshot(next)
        } catch { showNoteCatalogRefreshFailure(error) }
    }
    private func makeSidebarSnapshot(
        projection: SmartFolderCatalogSnapshot, recentlyDeleted: [AexusCore.NoteSummary], selectedDestinationOverride: SidebarDestination? = nil,
        selectedTagsOverride: Set<String>? = nil, isSearchActiveOverride: Bool? = nil, searchResultsOverride: [SearchResult]? = nil,
        defaultSortOverride: NoteSortOption? = nil, sortDirectionOverride: SortDirection? = nil, accentHexOverride: String? = nil, fullDisplayedNotesOverride: [Note]? = nil
    ) throws -> SidebarSnapshot {
        let shouldBuildGraph = sidebarStore.activeSidebarTab == .graph || sidebarStore.viewMode == .graph || sidebarStore.centerMode == .topologyStudio
        let graph = shouldBuildGraph ? SidebarStore.buildGraphSnapshot(noteSummaries: projection.summaries, folders: folders, allLinks: allLinks) : sidebarStore.snapshot.graph
        let searchActive = isSearchActiveOverride ?? sidebarStore.isSearchActive, results = searchResultsOverride ?? sidebarStore.searchResults
        return try SidebarStore.buildSnapshot(
            folders: folders, noteSummaries: projection.summaries, recentlyDeletedNoteSummaries: recentlyDeleted, smartFolders: smartFolders,
            matchingIndicesBySmartFolder: projection.matchingIndicesByFolder, allAttachments: allAttachments, tagCounts: tagCounts, taskCategories: taskCategories,
            indexedTasks: indexedTasks, unlockedNoteIds: Set(unlockedNoteCache.keys), selectedDestination: selectedDestinationOverride ?? sidebarStore.selectedDestination,
            selectedTags: selectedTagsOverride ?? sidebarStore.selectedTags, isSearchActive: searchActive,
            searchSummaries: searchActive ? results.map { AexusCore.NoteSummary($0.note) } : [], defaultSort: defaultSortOverride ?? settings.defaultSort,
            sortDirection: sortDirectionOverride ?? settings.sortDirection, accentHex: accentHexOverride ?? settings.accentColorHex,
            defaultFolderId: defaultFolderId, graphSnapshot: graph, fullDisplayedNotes: fullDisplayedNotesOverride
        )
    }
    private func publishSidebarSnapshot(_ next: SidebarSnapshot) {
        if sidebarStore.snapshot != next { sidebarStore.snapshot = next }
        let resolvedSort = activeSortOption
        if sidebarStore.activeSortOption != resolvedSort { sidebarStore.activeSortOption = resolvedSort }
        if sidebarStore.groupByDate != settings.groupByDate { sidebarStore.groupByDate = settings.groupByDate }
        if var state = noteCatalogProjectionState, state.contentRevisionPending {
            state.contentRevisionPending = false; noteCatalogProjectionState = state; noteCatalogStore.publishContentRevision()
        }
    }
    private var currentNoteCatalogDraftIdentities: [UUID: EditorDraftIdentity] {
        var ids = nativePersistence.liveIdentities
        for (id, identity) in pendingDocumentSaves.pendingState.latestIdentities { ids[id] = identity }
        return ids
    }
    private func projectionFrame(smartFolders requestedFolders: [SmartFolder]? = nil, attachments requestedAttachments: [Attachment]? = nil) -> NoteCatalogProjectionFrame {
        NoteCatalogProjectionFrame(
            storeEpoch: pendingDocumentSaves.storeEpoch, mutationGeneration: nativePersistence.followupGeneration,
            smartFolders: requestedFolders ?? smartFolders, attachments: requestedAttachments ?? allAttachments, draftIdentities: currentNoteCatalogDraftIdentities,
            draftPatches: liveDraftMetadata.filter { pendingDocumentSaves.currentIdentity(for: $0.key) != nil || nativePersistence.committedOverlays[$0.key] == nil }.mapValues { catalogPatch(from: $0) },
            unlockedNoteIDs: Set(unlockedNoteCache.keys)
        )
    }
    private func currentNoteCatalogProjection() -> NoteCatalogProjectionState? {
        guard !noteCatalogPublicationIsDeferred else { return nil }
        let frame = projectionFrame()
        if let state = noteCatalogProjectionState, state.frame.matchesRuleInputs(of: frame),
           state.contentRevisionPending || !smartFolders.contains(where: { SidebarStore.usesCurrentTime($0) }) {
            return NoteCatalogProjectionState(snapshot: state.snapshot, frame: frame, referenceDate: state.referenceDate, contentRevisionPending: state.contentRevisionPending)
        }
        guard smartFolders.isEmpty else { requestNoteCatalogProjectionRefresh(); return nil }
        let persisted = activeNoteSummaries
        return NoteCatalogProjectionState(
            snapshot: SmartFolderCatalogSnapshot(persistedSummaries: persisted, summaries: persisted.map { frame.draftPatches[$0.id]?.applying(to: $0) ?? $0 }, matchingIndicesByFolder: [:]),
            frame: frame, referenceDate: Date(),
            contentRevisionPending: noteCatalogProjectionState?.contentRevisionPending == true || noteCatalogProjectionState?.frame.mutationGeneration != frame.mutationGeneration
        )
    }
    private var canPrepareNoteCatalogProjection: Bool {
        !noteCatalogRuntime.deferredFullReload && (smartFolders.isEmpty || unpreparedNoteCatalogDraftIDs(attachmentsByNote: attachmentsByNoteId).isEmpty)
    }
    private func captureNoteCatalogProjection(smartFolders requestedFolders: [SmartFolder]? = nil, attachments requestedAttachments: [Attachment]? = nil, referenceDate: Date = Date()) -> NoteCatalogProjectionRequest {
        if let epoch = noteCatalogRuntime.fullReloadAfterCarrierEpoch, epoch != pendingDocumentSaves.storeEpoch {
            noteCatalogRuntime.fullReloadAfterCarrierEpoch = nil; noteCatalogRuntime.freshDraftCarriers.removeAll(keepingCapacity: true)
        }
        let frame = projectionFrame(smartFolders: requestedFolders, attachments: requestedAttachments)
        let draftIDs = Set(liveDraftDocuments.keys).union(liveDraftMetadata.keys).union(pendingDocumentSaves.pendingNoteIds).union(nativePersistence.committedOverlays.keys)
        var unlockedActive: [UUID: AexusCore.NoteSummary] = [:]
        if !draftIDs.isEmpty { for s in activeNoteSummaries where !s.isLocked && draftIDs.contains(s.id) { unlockedActive[s.id] = s } }
        var drafts: [UUID: NoteCatalogProjectionDraft] = [:]
        for id in draftIDs where pendingDocumentSaves.currentIdentity(for: id) != nil || nativePersistence.committedOverlays[id] == nil {
            let cached = unlockedNoteCache[id] ?? noteBodyCache.peek(for: id)
            let freshCarrier = noteCatalogRuntime.fullReloadAfterCarrierEpoch == frame.storeEpoch ? noteCatalogRuntime.freshDraftCarriers[id] : nil
            let baseline = freshCarrier ?? unlockedActive[id] ?? noteCatalogStore.summary(for: id) ?? cached.map { AexusCore.NoteSummary($0) }
            drafts[id] = NoteCatalogProjectionDraft(
                baseline: baseline, metadata: frame.draftPatches[id], plainText: liveDraftMetadata[id]?.plainText ?? cached?.plainText,
                document: liveDraftDocuments[id] ?? pendingDocumentSaves.latestDocument(for: id) ?? cached?.document
            )
        }
        return NoteCatalogProjectionRequest(frame: frame, drafts: drafts, referenceDate: referenceDate)
    }
    private func publishDraftCatalogMetadata(_ patches: [UUID: NoteCatalogDraftPatch]) { noteCatalogStore.replaceDraftMetadata(patches) }
    private func catalogPatch(from m: LiveDraftMetadata) -> NoteCatalogDraftPatch {
        NoteCatalogDraftPatch(title: m.title, snippet: m.snippet, tags: m.tags, hasChecklist: m.hasChecklist, hasAttachments: m.hasAttachments,
                              hasTables: m.hasTables, hasSketches: m.hasSketches, hasLinks: m.hasLinks, hasMath: m.hasMath,
                              wordCount: m.wordCount, characterCount: m.characterCount, thumbnailAttachmentId: m.thumbnailAttachmentId, updatedAt: m.updatedAt)
    }
    func synchronizeDraftCatalogMetadata(for id: UUID) {
        if let identity = pendingDocumentSaves.currentIdentity(for: id), nativePersistence.metricsIdentities[id] == identity {
            noteCatalogRuntime.preparedDraftInputs[id] = NoteCatalogPreparedDraftInput(identity: identity, attachments: NativeDraftAttachmentInput.capture(attachmentsByNoteId[id] ?? []))
        } else if pendingDocumentSaves.currentIdentity(for: id) == nil { noteCatalogRuntime.preparedDraftInputs.removeValue(forKey: id) }
        if noteCatalogRuntime.deferredFullReload { requestDeferredNoteCatalogReloadIfReady(); return }
        if noteCatalogPublicationIsDeferred { requestNoteCatalogProjectionRefresh(); return }
        if smartFolders.isEmpty { noteCatalogStore.setDraftMetadata(liveDraftMetadata[id].map { catalogPatch(from: $0) }, for: id) }
        else { requestNoteCatalogProjectionRefresh() }
    }
    func synchronizeSessionCatalogMetadata(removing previousIds: Set<UUID>) {
        for id in previousIds where unlockedNoteCache[id] == nil { noteCatalogStore.clearSessionReadableMetadata(for: id) }
        for note in unlockedNoteCache.values { noteCatalogStore.setSessionReadableMetadata(from: note) }
        refreshNoteBodyPins()
    }
}
