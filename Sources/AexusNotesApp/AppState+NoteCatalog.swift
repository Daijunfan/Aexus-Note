import Foundation
import AexusCore

private enum NoteCatalogProjectionError: Error {
    case missingSmartFolderResult(UUID)
    case needsFreshCarrier
}

private enum NoteCatalogAdmission {
    case admitted
    case stale
    case deferred
}

struct NoteCatalogPreparedDraftInput: Equatable {
    let identity: EditorDraftIdentity
    let attachments: [NativeDraftAttachmentInput]
}

@MainActor
final class NoteCatalogRuntime {
    var referencesByID: [UUID: NoteRowReference] = [:]
    var bodyReferences: [UUID: NoteRowReference] = [:]
    var canonicalBodyIDs: Set<UUID> = []
    var explicitRecoveryRequest: UUID?
    var deferredFullReload = false
    var fullReloadAfterCarrierEpoch: UUID?
    var freshDraftCarriers: [UUID: AexusCore.NoteSummary] = [:]
    var preparedDraftInputs: [UUID: NoteCatalogPreparedDraftInput] = [:]
}

struct NoteCatalogProjectionFrame: Equatable, Sendable {
    let storeEpoch: UUID
    let mutationGeneration: UUID
    let smartFolders: [SmartFolder]
    let attachments: [Attachment]
    let draftIdentities: [UUID: EditorDraftIdentity]
    let draftPatches: [UUID: NoteCatalogDraftPatch]
    let unlockedNoteIDs: Set<UUID>

    func matchesRuleInputs(of other: Self) -> Bool {
        storeEpoch == other.storeEpoch
            && mutationGeneration == other.mutationGeneration
            && smartFolders == other.smartFolders
            && attachments == other.attachments
            && draftIdentities == other.draftIdentities
            && draftPatches == other.draftPatches
    }
}

struct NoteCatalogProjectionState {
    let snapshot: SmartFolderCatalogSnapshot
    let frame: NoteCatalogProjectionFrame
    let referenceDate: Date
    var contentRevisionPending = false
}

private struct NoteCatalogProjectionDraft: Sendable {
    let baseline: AexusCore.NoteSummary?
    let metadata: NoteCatalogDraftPatch?
    let plainText: String?
    let document: NoteDocument?
}

private typealias NoteCatalogProjectionResult = NoteCatalogSnapshot

private struct NoteCatalogProjectionRequest: Sendable {
    let frame: NoteCatalogProjectionFrame
    let drafts: [UUID: NoteCatalogProjectionDraft]
    let referenceDate: Date

    func makePlans() -> [UUID: SmartFolderEvaluationPlan] {
        var result: [UUID: SmartFolderEvaluationPlan] = [:]
        for folder in frame.smartFolders {
            result[folder.id] = SmartFolderEvaluationPlan(smartFolder: folder, referenceDate: referenceDate)
        }
        return result
    }

    func makeOverlays(
        repository: NoteRepository,
        requirements: SmartFolderInputRequirements,
        refreshLockedDraftCarriers: Bool
    ) throws -> [UUID: SmartFolderDraftOverlay] {
        guard !drafts.isEmpty else { return [:] }
        var missing: [UUID] = []
        var bases: [UUID: AexusCore.NoteSummary] = [:]
        var refreshIDs = Set<UUID>()
        for (id, draft) in drafts {
            if let baseline = draft.baseline {
                bases[id] = baseline
            } else {
                missing.append(id)
            }
            if refreshLockedDraftCarriers, draft.baseline?.isLocked != false {
                refreshIDs.insert(id)
            }
        }
        if !missing.isEmpty {
            for summary in try repository.fetchNoteSummaries(ids: missing, includeDeleted: true) {
                bases[summary.id] = summary
            }
        }
        if !refreshIDs.isEmpty {
            // Only the background caller can refresh carriers from this same read transaction.
            for summary in try repository.fetchNoteSummaries()
                where !summary.isLocked && refreshIDs.contains(summary.id) {
                bases[summary.id] = summary
            }
        }
        var kindsByNote: [UUID: Set<AttachmentKind>] = [:]
        if requirements.contains(.attachmentKinds) {
            for attachment in frame.attachments where drafts[attachment.noteId] != nil {
                kindsByNote[attachment.noteId, default: []].insert(attachment.kind)
            }
        }
        let needsChecklist = requirements.contains(.checklist)
        let needsAudio = requirements.contains(.audioSegment)
        var result: [UUID: SmartFolderDraftOverlay] = [:]
        for (id, draft) in drafts {
            guard let stored = bases[id] else { continue }
            var checklist: SmartFolderChecklistState?
            var hasAudio: Bool?
            if (needsChecklist || needsAudio), let document = draft.document {
                var hasAny = false
                var hasUnchecked = false
                var audio = false
                for segment in document.segments {
                    switch segment {
                    case .richText(_, let paragraphs):
                        if needsChecklist {
                            for paragraph in paragraphs where paragraph.style == .checklist {
                                hasAny = true
                                if !paragraph.isChecked { hasUnchecked = true }
                            }
                        }
                    case .audio:
                        if needsAudio { audio = true }
                    default:
                        break
                    }
                }
                if needsChecklist {
                    checklist = SmartFolderChecklistState(hasAny: hasAny, hasUnchecked: hasUnchecked)
                }
                if needsAudio { hasAudio = audio }
            }
            result[id] = SmartFolderDraftOverlay(
                input: SmartFolderRuleInput(
                    summary: draft.metadata?.applying(to: stored) ?? stored,
                    plainText: stored.isLocked ? "" : draft.plainText,
                    checklist: checklist,
                    hasAudioSegment: hasAudio,
                    attachmentKinds: requirements.contains(.attachmentKinds) ? (kindsByNote[id] ?? []) : nil
                ),
                replacesMetadata: draft.metadata != nil
            )
        }
        return result
    }

    func load(
        repository: NoteRepository,
        refreshLockedDraftCarriers: Bool = false
    ) throws -> NoteCatalogProjectionResult {
        try Task.checkCancellation()
        return try repository.database.readTransaction { _ in
            let plans = makePlans()
            let requirements = plans.values.reduce(into: SmartFolderInputRequirements()) { inputs, plan in
                inputs.formUnion(plan.requiredInputs)
            }
            let overlays = try makeOverlays(
                repository: repository, requirements: requirements,
                refreshLockedDraftCarriers: refreshLockedDraftCarriers
            )
            let snapshot = try repository.fetchNoteCatalogSnapshot(plans: plans, overlays: overlays)
            if !refreshLockedDraftCarriers,
               snapshot.smartFolders.persistedSummaries.contains(where: {
                   !$0.isLocked && drafts[$0.id] != nil && overlays[$0.id]?.input.summary.isLocked != false
               }) {
                throw NoteCatalogProjectionError.needsFreshCarrier
            }
            try Task.checkCancellation()
            return snapshot
        }
    }
}

@MainActor
extension AppState {
    var activeNoteSummaries: [AexusCore.NoteSummary] { noteCatalogStore.activeSummaries }
    var activeListNoteSummaries: [AexusCore.NoteSummary] { noteCatalogStore.activeListSummaries }
    var recentlyDeletedNoteSummaries: [AexusCore.NoteSummary] { noteCatalogStore.recentlyDeletedSummaries }
    var noteSummariesById: [UUID: AexusCore.NoteSummary] { noteCatalogStore.summariesById }
    var readableActiveNoteMetadata: [ReadableNoteMetadata] {
        activeNoteSummaries.compactMap { readableNoteMetadata(for: $0.id) }
    }
    var displayedNoteRows: [NoteRowModel] { sidebarStore.snapshot.displayedNotes }
    var pinnedNoteRows: [NoteRowModel] { sidebarStore.snapshot.pinnedNotes }

    func noteRows(inFolder id: UUID) -> [NoteRowModel] {
        sidebarStore.snapshot.directNotesByFolder[id] ?? []
    }

    func noteSummary(for id: UUID) -> AexusCore.NoteSummary? {
        noteCatalogStore.summary(for: id)
    }

    func noteBodyReference(for id: UUID) -> NoteRowReference? {
        noteCatalogRuntime.referencesByID[id]
    }

    /// Reference consumers retain the complete session identity above the persisted raw winner.
    func referenceNoteSummary(for id: UUID) -> AexusCore.NoteSummary? {
        if let session = unlockedNoteCache[id] {
            let summary = AexusCore.NoteSummary(session)
            return noteCatalogStore.draftMetadata(for: id)?.applying(to: summary) ?? summary
        }
        return noteCatalogStore.listSummary(for: id)
    }

    var referenceNoteSummariesById: [UUID: AexusCore.NoteSummary] {
        var result = noteCatalogStore.summariesById
        for id in result.keys {
            if let patch = noteCatalogStore.draftMetadata(for: id), let summary = result[id] {
                result[id] = patch.applying(to: summary)
            }
        }
        for id in unlockedNoteCache.keys { result[id] = referenceNoteSummary(for: id) }
        return result
    }

    /// Legacy notesById metadata keeps only persisted keys and does not apply draft patches.
    var persistedReferenceNoteSummariesById: [UUID: AexusCore.NoteSummary] {
        var result = noteCatalogStore.summariesById
        for (id, session) in unlockedNoteCache where result[id] != nil {
            result[id] = AexusCore.NoteSummary(session)
        }
        return result
    }

    func persistedReferenceNoteSummary(for id: UUID) -> AexusCore.NoteSummary? {
        guard let stored = noteCatalogStore.summary(for: id) else { return nil }
        return unlockedNoteCache[id].map { AexusCore.NoteSummary($0) } ?? stored
    }

    /// Admission after a caller has checked its async generation/draft/session frame.
    @discardableResult
    func cacheHydratedNoteBody(_ note: Note, reference: NoteRowReference) -> Bool {
        guard note.id == reference.noteID, noteBodyReference(for: note.id) == reference else { return false }
        noteCatalogRuntime.canonicalBodyIDs.remove(note.id)
        let retained = noteBodyCache.insert(note)
        if retained {
            noteCatalogRuntime.bodyReferences[note.id] = reference
        } else {
            noteCatalogRuntime.bodyReferences.removeValue(forKey: note.id)
        }
        pruneNoteBodyProvenance()
        return retained
    }

    @discardableResult
    private func cacheCanonicalActionBody(_ note: Note) -> Bool {
        if let reference = noteBodyReference(for: note.id) {
            guard reference.isCanonicalUUIDKey else { return false }
            return cacheHydratedNoteBody(note, reference: reference)
        }
        let retained = noteBodyCache.insert(note)
        noteCatalogRuntime.bodyReferences.removeValue(forKey: note.id)
        if retained { noteCatalogRuntime.canonicalBodyIDs.insert(note.id) }
        pruneNoteBodyProvenance()
        return retained
    }

    private func pruneNoteBodyProvenance() {
        noteCatalogRuntime.bodyReferences = noteCatalogRuntime.bodyReferences.filter {
            noteBodyCache.peek(for: $0.key) != nil
        }
        noteCatalogRuntime.canonicalBodyIDs = Set(noteCatalogRuntime.canonicalBodyIDs.filter {
            noteBodyCache.peek(for: $0) != nil
        })
    }

    @discardableResult
    private func installNoteBodyReferences(
        _ references: [UUID: NoteRowReference],
        advanceChangedGenerations: Bool
    ) -> Bool {
        let previous = noteCatalogRuntime.referencesByID
        let changedIDs = Set(previous.keys).union(references.keys).filter { previous[$0] != references[$0] }
        for id in changedIDs {
            let keepsDraftBase = pendingDocumentSaves.currentIdentity(for: id) != nil
                || liveDraftDocuments[id] != nil
                || nativePersistence.committedOverlays[id] != nil
                || unlockedNoteCache[id] != nil
            if let source = noteCatalogRuntime.bodyReferences[id], source != references[id], !keepsDraftBase {
                noteBodyCache.removeValue(for: id)
                noteCatalogRuntime.bodyReferences.removeValue(forKey: id)
            }
            if noteCatalogRuntime.canonicalBodyIDs.contains(id), let reference = references[id] {
                noteCatalogRuntime.canonicalBodyIDs.remove(id)
                if reference.isCanonicalUUIDKey {
                    noteCatalogRuntime.bodyReferences[id] = reference
                } else if !keepsDraftBase {
                    noteBodyCache.removeValue(for: id)
                }
            }
        }
        noteCatalogRuntime.referencesByID = references
        if advanceChangedGenerations, !changedIDs.isEmpty {
            for id in changedIDs { noteCatalogMutationGenerations[id] = UUID() }
            nativePersistence.followupGeneration = UUID()
            invalidateDerivedNoteCaches()
        }
        pruneNoteBodyProvenance()
        return !changedIDs.isEmpty
    }

    private func invalidateChangedReferenceBodies(_ catalog: NoteCatalogSnapshot) {
        var next: [UUID: AexusCore.NoteSummary] = [:]
        for summary in catalog.smartFolders.persistedSummaries { next[summary.id] = summary }
        for summary in catalog.recentlyDeletedSummaries { next[summary.id] = summary }
        let previous = noteCatalogStore.summariesById
        var changed = false
        for (id, summary) in next {
            guard let old = previous[id], old != summary,
                  let reference = noteBodyReference(for: id),
                  catalog.referencesByID[id] == reference else { continue }
            noteCatalogMutationGenerations[id] = UUID()
            changed = true
            guard unlockedNoteCache[id] == nil,
                  pendingDocumentSaves.currentIdentity(for: id) == nil,
                  nativePersistence.committedOverlays[id] == nil,
                  liveDraftDocuments[id] == nil else { continue }
            if let cached = noteBodyCache.peek(for: id),
               noteCatalogRuntime.bodyReferences[id] == reference,
               AexusCore.NoteSummary(cached) == summary {
                // The accepted receipt already supplied the real body for this metadata.
                continue
            }
            noteBodyCache.removeValue(for: id)
            noteCatalogRuntime.bodyReferences.removeValue(forKey: id)
            noteCatalogRuntime.canonicalBodyIDs.remove(id)
        }
        if changed {
            nativePersistence.followupGeneration = UUID()
            invalidateDerivedNoteCaches()
        }
    }

    func liveNoteTitle(for id: UUID) -> String? {
        referenceNoteSummary(for: id)?.title
    }

    func readableNoteMetadata(for id: UUID) -> ReadableNoteMetadata? {
        guard let session = unlockedNoteCache[id] else { return noteCatalogStore.readableMetadata(for: id) }
        let draft = noteCatalogStore.draftMetadata(for: id)
        return ReadableNoteMetadata(
            id: session.id, folderId: session.folderId,
            title: draft?.title ?? session.title,
            snippet: draft?.snippet ?? session.snippet,
            tags: draft?.tags ?? session.tags,
            isLocked: session.isLocked, isDeleted: session.isDeleted,
            updatedAt: draft?.updatedAt ?? session.updatedAt
        )
    }

    func nativeNoteCatalogGeneration(for id: UUID) -> UUID {
        noteCatalogMutationGenerations[id] ?? noteCatalogMutationEpoch
    }

    /// Draft UI patches do not advance this persisted-metadata generation.
    func markNoteCatalogMutation(for id: UUID? = nil) {
        if let id {
            noteCatalogMutationGenerations[id] = UUID()
        } else {
            noteCatalogMutationEpoch = UUID()
            noteCatalogMutationGenerations.removeAll(keepingCapacity: true)
        }
        nativePersistence.followupGeneration = UUID()
        invalidateDerivedNoteCaches()
    }

    private var noteCatalogPublicationIsDeferred: Bool {
        noteCatalogRuntime.deferredFullReload
            || noteCatalogRuntime.fullReloadAfterCarrierEpoch == pendingDocumentSaves.storeEpoch
    }

    /// True accepts the genuine body for this generation; visible metadata publishes with its complete sidebar frame.
    @discardableResult
    func recordCommittedNote(_ note: Note, expectedCatalogGeneration: UUID) -> Bool {
        guard nativeNoteCatalogGeneration(for: note.id) == expectedCatalogGeneration else { return false }
        let summary = AexusCore.NoteSummary(note)
        guard noteCatalogStore.canUpdateCommittedMetadata(summary),
              noteBodyReference(for: note.id)?.isCanonicalUUIDKey == true else {
            requestNoteCatalogReload(recoverCommittedOverlays: false)
            return false
        }
        refreshNoteBodyPins()
        guard cacheCanonicalActionBody(note) else { return false }
        if smartFolders.isEmpty, !noteCatalogPublicationIsDeferred {
            _ = noteCatalogStore.updateCommittedMetadata(summary)
        }
        markNoteCatalogMutation(for: note.id)
        if !smartFolders.isEmpty || noteCatalogPublicationIsDeferred { requestNoteCatalogProjectionRefresh() }
        return true
    }

    /// Explicit action receipt. Metadata requiring rule evaluation joins the complete-frame queue.
    func recordCommittedNote(_ note: Note) {
        refreshNoteBodyPins()
        cacheCanonicalActionBody(note)
        let requiresProjection: Bool
        if smartFolders.isEmpty, !noteCatalogPublicationIsDeferred,
           noteBodyReference(for: note.id)?.isCanonicalUUIDKey != false {
            if case .requiresReload = noteCatalogStore.updateCommittedMetadata(AexusCore.NoteSummary(note)) {
                requiresProjection = true
            } else {
                requiresProjection = false
            }
        } else {
            requiresProjection = true
        }
        markNoteCatalogMutation(for: note.id)
        if requiresProjection { requestNoteCatalogReload(recoverCommittedOverlays: false) }
    }

    func pinNoteBody(_ id: UUID) {
        noteBodyPinCounts[id, default: 0] += 1
        refreshNoteBodyPins()
    }

    func unpinNoteBody(_ id: UUID) {
        guard let count = noteBodyPinCounts[id] else { return }
        if count <= 1 {
            noteBodyPinCounts.removeValue(forKey: id)
        } else {
            noteBodyPinCounts[id] = count - 1
        }
        refreshNoteBodyPins()
    }

    func refreshNoteBodyPins() {
        noteBodyCache.setPinnedIDs(requiredNoteBodyPins)
    }

    private var requiredNoteBodyPins: Set<UUID> {
        var ids = Set(noteBodyPinCounts.keys)
        ids.formUnion(liveDraftDocuments.keys)
        ids.formUnion(pendingDocumentSaves.pendingNoteIds)
        ids.formUnion(nativePersistence.committedOverlays.keys)
        ids.formUnion(unlockedNoteCache.keys)
        if let selectedNoteId { ids.insert(selectedNoteId) }
        return ids
    }

    /// A cache miss is never interpreted as repository absence.
    func cachedBaseNoteBody(for id: UUID) -> Note? {
        // A real unlocked session overrides the whole persisted identity, not just its text.
        if let session = unlockedNoteCache[id] { return session }
        guard var note = noteBodyCache.value(for: id) else { return nil }
        let reference = noteBodyReference(for: id)
        let source = noteCatalogRuntime.bodyReferences[id]
        if let reference {
            guard source == reference
                || (noteCatalogRuntime.canonicalBodyIDs.contains(id) && reference.isCanonicalUUIDKey) else {
                // The explicit action supplied this genuine base while its new reference frame is pending.
                if pendingDocumentSaves.currentIdentity(for: id) != nil
                    || nativePersistence.committedOverlays[id] != nil { return note }
                return nil
            }
        } else {
            guard noteCatalogRuntime.canonicalBodyIDs.contains(id)
                || pendingDocumentSaves.currentIdentity(for: id) != nil
                || liveDraftDocuments[id] != nil else { return nil }
        }
        if let stored = noteCatalogStore.summary(for: id), reference != nil {
            guard stored.isLocked == note.isLocked else {
                noteBodyCache.removeValue(for: id)
                noteCatalogRuntime.bodyReferences.removeValue(forKey: id)
                return nil
            }
            note.folderId = stored.folderId
            note.isPinned = stored.isPinned
            note.isQuickNote = stored.isQuickNote
            note.isDeleted = stored.isDeleted
            note.deletedAt = stored.deletedAt
            note.createdAt = stored.createdAt
            note.updatedAt = stored.updatedAt
            note.sortOrder = stored.sortOrder
        }
        return note
    }

    /// Presentation cache hits require the current reference; writer draft bases have a separate boundary.
    func cachedNoteBody(for id: UUID) -> Note? {
        if let session = unlockedNoteCache[id] { return applyingLiveDraft(to: session) }
        if let reference = noteBodyReference(for: id) {
            guard noteCatalogRuntime.bodyReferences[id] == reference
                || (noteCatalogRuntime.canonicalBodyIDs.contains(id) && reference.isCanonicalUUIDKey) else {
                return nil
            }
        } else {
            // Only a genuine newly created canonical action body can precede catalog membership.
            guard noteCatalogRuntime.canonicalBodyIDs.contains(id) else { return nil }
        }
        return cachedBaseNoteBody(for: id).map { applyingLiveDraft(to: $0) }
    }

    /// An explicit action may refresh a missing reference; it never falls back to a canonical twin.
    func hydrateNoteForAction(id: UUID) throws -> Note? {
        refreshNoteBodyPins()
        if let cached = cachedNoteBody(for: id) { return cached }
        let repository = try requireRepository()
        if let reference = noteBodyReference(for: id),
           let loaded = try repository.fetchNote(reference: reference) {
            cacheHydratedNoteBody(loaded, reference: reference)
            return applyingLiveDraft(to: unlockedNoteCache[id] ?? loaded)
        }
        let resolved = try fetchCurrentReferenceBodies(ids: [id], repository: repository)
        requestNoteCatalogReload()
        guard let reference = resolved.references[id], let loaded = resolved.bodies[reference] else { return nil }
        cacheActionReferenceBody(loaded, reference: reference)
        return applyingLiveDraft(to: unlockedNoteCache[id] ?? loaded)
    }

    private func cacheActionReferenceBody(_ note: Note, reference: NoteRowReference) {
        guard note.id == reference.noteID else { return }
        if cacheHydratedNoteBody(note, reference: reference) { return }
        noteCatalogRuntime.canonicalBodyIDs.remove(note.id)
        if noteBodyCache.insert(note) {
            noteCatalogRuntime.bodyReferences[note.id] = reference
        }
        pruneNoteBodyProvenance()
    }

    /// Complete requested reference sequence, including repeated IDs. Raw-position features load separately.
    func hydrateNotesForAction(ids: [UUID]) throws -> [Note] {
        guard !ids.isEmpty else { return [] }
        refreshNoteBodyPins()
        var bodies: [UUID: Note] = [:]
        var missing: [UUID] = []
        var seen: Set<UUID> = []
        for id in ids where seen.insert(id).inserted {
            if let cached = cachedNoteBody(for: id) {
                bodies[id] = cached
            } else {
                missing.append(id)
            }
        }
        if !missing.isEmpty {
            let repository = try requireRepository()
            let references = missing.compactMap { noteBodyReference(for: $0) }
            let loaded = try repository.fetchNotes(references: references)
            for (reference, note) in loaded {
                cacheHydratedNoteBody(note, reference: reference)
                bodies[reference.noteID] = applyingLiveDraft(to: unlockedNoteCache[reference.noteID] ?? note)
            }
            let unresolved = missing.filter { bodies[$0] == nil }
            if !unresolved.isEmpty {
                let current = try fetchCurrentReferenceBodies(ids: unresolved, repository: repository)
                requestNoteCatalogReload()
                for id in unresolved {
                    guard let reference = current.references[id], let note = current.bodies[reference] else { continue }
                    cacheActionReferenceBody(note, reference: reference)
                    bodies[id] = applyingLiveDraft(to: unlockedNoteCache[id] ?? note)
                }
            }
        }
        return try ids.map { id in
            guard let note = bodies[id] else { throw RepositoryError.noteNotFound(id) }
            return note
        }
    }

    private func fetchCurrentReferenceBodies(
        ids: [UUID], repository: NoteRepository
    ) throws -> (references: [UUID: NoteRowReference], bodies: [NoteRowReference: Note]) {
        try repository.database.readTransaction { _ in
            let catalog = try repository.fetchNoteCatalogSnapshot(plans: [:])
            let references = ids.compactMap { catalog.referencesByID[$0] }
            return (catalog.referencesByID, try repository.fetchNotes(references: references))
        }
    }

    /// Maps explicitly loaded feature bodies without populating the ordinary body cache.
    func effectiveNoteBodyForFeature(_ stored: Note) -> Note {
        applyingLiveDraft(to: unlockedNoteCache[stored.id] ?? stored)
    }

    private func applyingLiveDraft(to original: Note) -> Note {
        var note = original
        let canRead = !note.isLocked || unlockedNoteCache[note.id] != nil
        if let document = liveDraftDocuments[note.id] ?? pendingDocumentSaves.latestDocument(for: note.id), canRead {
            note.document = document
        }
        if let metadata = liveDraftMetadata[note.id] {
            note.title = metadata.title
            note.hasChecklist = metadata.hasChecklist
            note.hasAttachments = metadata.hasAttachments
            note.hasTables = metadata.hasTables
            note.hasSketches = metadata.hasSketches
            note.hasLinks = metadata.hasLinks
            note.hasMath = metadata.hasMath
            note.wordCount = metadata.wordCount
            note.characterCount = metadata.characterCount
            note.updatedAt = metadata.updatedAt
            if canRead {
                note.snippet = metadata.snippet
                note.plainText = metadata.plainText
                note.tags = metadata.tags
            }
        }
        return note
    }

    /// Defers an external reload until pending metrics describe its actual attachment inputs.
    func prepareNoteCatalogReload(attachments: [Attachment]) -> Bool {
        let grouped = Dictionary(grouping: attachments, by: \.noteId)
        let waiting = unpreparedNoteCatalogDraftIDs(attachmentsByNote: grouped)
        guard !waiting.isEmpty else {
            noteCatalogRuntime.deferredFullReload = false
            return true
        }
        noteCatalogRuntime.deferredFullReload = true
        attachmentsByNoteId = grouped
        for id in waiting { enqueueNativeDraftPreparation(noteId: id) }
        return false
    }

    private func unpreparedNoteCatalogDraftIDs(
        attachmentsByNote: [UUID: [Attachment]]
    ) -> [UUID] {
        pendingDocumentSaves.pendingNoteIds.filter { id in
            guard let identity = pendingDocumentSaves.currentIdentity(for: id) else { return false }
            let expected = NoteCatalogPreparedDraftInput(
                identity: identity,
                attachments: NativeDraftAttachmentInput.capture(attachmentsByNote[id] ?? [])
            )
            return nativePersistence.metricsIdentities[id] != identity
                || noteCatalogRuntime.preparedDraftInputs[id] != expected
        }
    }

    func resumeDeferredNoteCatalogReload() {
        requestDeferredNoteCatalogReloadIfReady()
    }

    private func requestDeferredNoteCatalogReloadIfReady() {
        guard noteCatalogRuntime.deferredFullReload,
              unpreparedNoteCatalogDraftIDs(attachmentsByNote: attachmentsByNoteId).isEmpty,
              noteCatalogReloadTask == nil else { return }
        noteCatalogReloadTask = Task { [weak self] in
            await Task.yield()
            guard let self else { return }
            self.noteCatalogReloadTask = nil
            guard !Task.isCancelled, self.noteCatalogRuntime.deferredFullReload,
                  self.unpreparedNoteCatalogDraftIDs(attachmentsByNote: self.attachmentsByNoteId).isEmpty else { return }
            self.reloadAll()
        }
    }

    /// False keeps every published domain intact until a genuine carrier is prepared off-main.
    @discardableResult
    func reloadNoteCatalog(
        smartFolders requestedFolders: [SmartFolder],
        attachments: [Attachment],
        referenceDate: Date = Date()
    ) throws -> Bool {
        let repository = try requireRepository()
        let request = captureNoteCatalogProjection(
            smartFolders: requestedFolders, attachments: attachments, referenceDate: referenceDate
        )
        let pins = requiredNoteBodyPins
        let loaded: (NoteCatalogProjectionResult, [NoteRowReference: Note])
        do {
            loaded = try repository.database.readTransaction { _ in
                let result = try request.load(repository: repository)
                let references = pins.compactMap { result.referencesByID[$0] }
                return (result, try repository.fetchNotes(references: references))
            }
        } catch NoteCatalogProjectionError.needsFreshCarrier {
            noteCatalogRuntime.fullReloadAfterCarrierEpoch = pendingDocumentSaves.storeEpoch
            requestNoteCatalogReload(recoverCommittedOverlays: false)
            return false
        }
        let (result, pinnedBodies) = loaded
        var pendingBases: [UUID: Note] = [:]
        let previousBodyReferences = noteCatalogRuntime.bodyReferences
        let previousCanonicalIDs = noteCatalogRuntime.canonicalBodyIDs
        for id in pins where liveDraftDocuments[id] != nil || pendingDocumentSaves.currentIdentity(for: id) != nil {
            if let note = noteBodyCache.peek(for: id) { pendingBases[id] = note }
        }
        markNoteCatalogMutation()
        installNoteBodyReferences(result.referencesByID, advanceChangedGenerations: false)
        noteCatalogStore.replacePersisted(
            active: result.smartFolders.persistedSummaries, recentlyDeleted: result.recentlyDeletedSummaries
        )
        publishDraftCatalogMetadata(request.frame.draftPatches)
        noteBodyCache.removeAll()
        noteCatalogRuntime.bodyReferences.removeAll(keepingCapacity: true)
        noteCatalogRuntime.canonicalBodyIDs.removeAll(keepingCapacity: true)
        noteBodyCache.setPinnedIDs(pins)
        for (reference, note) in pinnedBodies {
            cacheHydratedNoteBody(note, reference: reference)
            pendingBases.removeValue(forKey: note.id)
        }
        for (id, note) in pendingBases {
            guard noteBodyCache.insert(note) else { continue }
            noteCatalogRuntime.bodyReferences[id] = previousBodyReferences[id]
            if previousCanonicalIDs.contains(id) { noteCatalogRuntime.canonicalBodyIDs.insert(id) }
        }
        noteCatalogProjectionState = NoteCatalogProjectionState(
            snapshot: result.smartFolders,
            frame: projectionFrame(smartFolders: requestedFolders, attachments: attachments),
            referenceDate: referenceDate,
            contentRevisionPending: true
        )
        noteCatalogRuntime.explicitRecoveryRequest = nil
        noteCatalogRuntime.fullReloadAfterCarrierEpoch = nil
        noteCatalogRuntime.freshDraftCarriers.removeAll(keepingCapacity: true)
        resumeNativeCommittedOverlayRefresh()
        return true
    }

    func evaluateSmartFolderMatchCount(_ smartFolder: SmartFolder) throws -> Int {
        let repository = try requireRepository()
        let request = captureNoteCatalogProjection(smartFolders: [smartFolder])
        let snapshot: SmartFolderCatalogSnapshot
        do {
            snapshot = try request.load(repository: repository).smartFolders
        } catch NoteCatalogProjectionError.needsFreshCarrier {
            requestNoteCatalogReload(recoverCommittedOverlays: false)
            throw NoteCatalogProjectionError.needsFreshCarrier
        }
        guard let indices = snapshot.matchingIndicesByFolder[smartFolder.id] else {
            throw NoteCatalogProjectionError.missingSmartFolderResult(smartFolder.id)
        }
        return indices.count
    }

    /// Coalesces explicit metadata discovery with ordinary rule projection; never reads SQL on the caller.
    func requestNoteCatalogReload(recoverCommittedOverlays: Bool = true) {
        if recoverCommittedOverlays { noteCatalogRuntime.explicitRecoveryRequest = UUID() }
        requestNoteCatalogProjectionRefresh()
    }

    private func requestNoteCatalogProjectionRefresh() {
        guard noteCatalogProjectionTask == nil, let repository else { return }
        noteCatalogProjectionTask = Task { [weak self] in
            await Task.yield()
            defer { self?.noteCatalogProjectionTask = nil }
            projectionLoop: while !Task.isCancelled {
                if self?.noteCatalogRuntime.deferredFullReload == true {
                    self?.requestDeferredNoteCatalogReloadIfReady()
                    break
                }
                guard self?.canPrepareNoteCatalogProjection == true,
                      let request = self?.captureNoteCatalogProjection() else { break }
                let recoveryRequest = self?.noteCatalogRuntime.explicitRecoveryRequest
                let worker = Task.detached(priority: .userInitiated) {
                    Result { try request.load(repository: repository, refreshLockedDraftCarriers: true) }
                }
                let result = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled, let currentFrame = self?.projectionFrame() else { break }
                guard request.frame == currentFrame,
                      recoveryRequest == self?.noteCatalogRuntime.explicitRecoveryRequest else { continue }
                do {
                    let snapshot = try result.get()
                    if self?.noteCatalogRuntime.fullReloadAfterCarrierEpoch == request.frame.storeEpoch {
                        self?.prepareFreshNoteCatalogCarriers(snapshot, request: request)
                    } else {
                        var retryDelay: UInt64 = 200_000_000
                        admissionLoop: while !Task.isCancelled {
                            guard let admission = try self?.publishNoteCatalogProjection(
                                snapshot, request: request, recoveryRequest: recoveryRequest
                            ) else { break projectionLoop }
                            switch admission {
                            case .admitted:
                                break admissionLoop
                            case .stale:
                                continue projectionLoop
                            case .deferred:
                                try await Task.sleep(nanoseconds: retryDelay)
                                retryDelay = min(retryDelay * 2, 1_000_000_000)
                            }
                        }
                    }
                } catch is CancellationError {
                    break
                } catch {
                    self?.showNoteCatalogRefreshFailure(error)
                }
                break
            }
        }
    }

    private func prepareFreshNoteCatalogCarriers(
        _ result: NoteCatalogProjectionResult,
        request: NoteCatalogProjectionRequest
    ) {
        var carriers: [UUID: AexusCore.NoteSummary] = [:]
        for summary in result.smartFolders.persistedSummaries
            where !summary.isLocked && request.drafts[summary.id] != nil {
            carriers[summary.id] = summary
        }
        // This seed is private: the full reload still owns every attachment/domain publication.
        noteCatalogRuntime.freshDraftCarriers = carriers
        noteCatalogRuntime.deferredFullReload = true
        requestDeferredNoteCatalogReloadIfReady()
    }

    private func catalogAdmissionMayReplacePresentedBody(_ result: NoteCatalogProjectionResult) -> Bool {
        var presentedIDs = Set(noteBodyPinCounts.keys)
        if let selectedNoteId { presentedIDs.insert(selectedNoteId) }
        presentedIDs = Set(presentedIDs.filter {
            unlockedNoteCache[$0] == nil && noteBodyCache.peek(for: $0) != nil
        })
        guard !presentedIDs.isEmpty else { return false }
        var next: [UUID: AexusCore.NoteSummary] = [:]
        for summary in result.smartFolders.persistedSummaries where presentedIDs.contains(summary.id) {
            next[summary.id] = summary
        }
        for summary in result.recentlyDeletedSummaries where presentedIDs.contains(summary.id) {
            next[summary.id] = summary
        }
        for id in presentedIDs {
            if noteBodyReference(for: id) != result.referencesByID[id]
                || noteCatalogStore.summary(for: id) != next[id] {
                return true
            }
            if noteCatalogRuntime.canonicalBodyIDs.contains(id),
               result.referencesByID[id]?.isCanonicalUUIDKey == false {
                return true
            }
        }
        return false
    }

    private func prepareNoteCatalogAdmission(
        _ result: NoteCatalogProjectionResult,
        request: NoteCatalogProjectionRequest,
        recoveryRequest: UUID?
    ) -> NoteCatalogAdmission {
        guard request.frame == projectionFrame(),
              recoveryRequest == noteCatalogRuntime.explicitRecoveryRequest else { return .stale }
        if catalogAdmissionMayReplacePresentedBody(result) {
            guard !nativePersistence.isCapturingNativeDocuments else { return .deferred }
            #if DEBUG
            AppStateRegressionRunner.beforeNoteCatalogAdmission?(self)
            #endif
            nativePersistence.isCapturingNativeDocuments = true
            let failure = NativeEditorFlush.capturePendingDocumentChanges()
            nativePersistence.isCapturingNativeDocuments = false
            guard failure == nil else { return .deferred }
        }
        // Capture can stage genuine drafts, so the pre-capture frame is never sufficient.
        guard request.frame == projectionFrame(),
              recoveryRequest == noteCatalogRuntime.explicitRecoveryRequest else { return .stale }
        return .admitted
    }

    private func publishNoteCatalogProjection(
        _ result: NoteCatalogProjectionResult,
        request: NoteCatalogProjectionRequest,
        recoveryRequest: UUID?
    ) throws -> NoteCatalogAdmission {
        let admission = prepareNoteCatalogAdmission(result, request: request, recoveryRequest: recoveryRequest)
        guard case .admitted = admission else { return admission }
        // Construct every row and every smart-folder count before changing observable metadata.
        let next = try makeSidebarSnapshot(
            projection: result.smartFolders, recentlyDeleted: result.recentlyDeletedSummaries
        )
        let previousMutation = noteCatalogProjectionState?.frame.mutationGeneration
        invalidateChangedReferenceBodies(result)
        let referencesChanged = installNoteBodyReferences(
            result.referencesByID, advanceChangedGenerations: noteCatalogStore.hasLoaded
        )
        let changed = noteCatalogStore.replacePersisted(
            active: result.smartFolders.persistedSummaries, recentlyDeleted: result.recentlyDeletedSummaries
        )
        publishDraftCatalogMetadata(request.frame.draftPatches)
        noteCatalogProjectionState = NoteCatalogProjectionState(
            snapshot: result.smartFolders, frame: projectionFrame(), referenceDate: request.referenceDate,
            contentRevisionPending: changed || referencesChanged
                || previousMutation != request.frame.mutationGeneration
        )
        invalidateDerivedNoteCaches()
        publishSidebarSnapshot(next)
        if sidebarStore.selectedNoteId != nil {
            syncEditorStatsFromActiveNote()
        }
        let explicitRecovery = recoveryRequest != nil
            && recoveryRequest == noteCatalogRuntime.explicitRecoveryRequest
        if explicitRecovery { noteCatalogRuntime.explicitRecoveryRequest = nil }
        if changed || referencesChanged || explicitRecovery { resumeNativeCommittedOverlayRefresh() }
        return .admitted
    }

    private func showNoteCatalogRefreshFailure(_ error: Error) {
        showToast(
            L10n.t("刷新失败：\(error.localizedDescription)", "Refresh failed: \(error.localizedDescription)"),
            icon: "exclamationmark.triangle.fill", isError: true
        )
    }

    func rebuildSidebarSnapshot(
        selectedDestinationOverride: SidebarDestination? = nil,
        selectedTagsOverride: Set<String>? = nil,
        isSearchActiveOverride: Bool? = nil,
        searchResultsOverride: [SearchResult]? = nil,
        defaultSortOverride: NoteSortOption? = nil,
        sortDirectionOverride: SortDirection? = nil,
        accentHexOverride: String? = nil,
        fullDisplayedNotesOverride: [Note]? = nil
    ) {
        guard let state = currentNoteCatalogProjection() else { return }
        do {
            let next = try makeSidebarSnapshot(
                projection: state.snapshot,
                recentlyDeleted: recentlyDeletedNoteSummaries,
                selectedDestinationOverride: selectedDestinationOverride,
                selectedTagsOverride: selectedTagsOverride,
                isSearchActiveOverride: isSearchActiveOverride,
                searchResultsOverride: searchResultsOverride,
                defaultSortOverride: defaultSortOverride,
                sortDirectionOverride: sortDirectionOverride,
                accentHexOverride: accentHexOverride,
                fullDisplayedNotesOverride: fullDisplayedNotesOverride
            )
            publishDraftCatalogMetadata(state.frame.draftPatches)
            noteCatalogProjectionState = state
            publishSidebarSnapshot(next)
        } catch {
            showNoteCatalogRefreshFailure(error)
        }
    }

    private func makeSidebarSnapshot(
        projection: SmartFolderCatalogSnapshot,
        recentlyDeleted: [AexusCore.NoteSummary],
        selectedDestinationOverride: SidebarDestination? = nil,
        selectedTagsOverride: Set<String>? = nil,
        isSearchActiveOverride: Bool? = nil,
        searchResultsOverride: [SearchResult]? = nil,
        defaultSortOverride: NoteSortOption? = nil,
        sortDirectionOverride: SortDirection? = nil,
        accentHexOverride: String? = nil,
        fullDisplayedNotesOverride: [Note]? = nil
    ) throws -> SidebarSnapshot {
        let shouldBuildGraph = sidebarStore.activeSidebarTab == .graph
            || sidebarStore.viewMode == .graph
            || sidebarStore.centerMode == .topologyStudio
        let graph = shouldBuildGraph
            ? SidebarStore.buildGraphSnapshot(
                noteSummaries: projection.summaries, folders: folders, allLinks: allLinks
            )
            : sidebarStore.snapshot.graph
        let searchActive = isSearchActiveOverride ?? sidebarStore.isSearchActive
        let results = searchResultsOverride ?? sidebarStore.searchResults
        return try SidebarStore.buildSnapshot(
            folders: folders,
            noteSummaries: projection.summaries,
            recentlyDeletedNoteSummaries: recentlyDeleted,
            smartFolders: smartFolders,
            matchingIndicesBySmartFolder: projection.matchingIndicesByFolder,
            allAttachments: allAttachments,
            tagCounts: tagCounts,
            taskCategories: taskCategories,
            indexedTasks: indexedTasks,
            unlockedNoteIds: Set(unlockedNoteCache.keys),
            selectedDestination: selectedDestinationOverride ?? sidebarStore.selectedDestination,
            selectedTags: selectedTagsOverride ?? sidebarStore.selectedTags,
            isSearchActive: searchActive,
            searchSummaries: searchActive ? results.map { AexusCore.NoteSummary($0.note) } : [],
            defaultSort: defaultSortOverride ?? settings.defaultSort,
            sortDirection: sortDirectionOverride ?? settings.sortDirection,
            accentHex: accentHexOverride ?? settings.accentColorHex,
            defaultFolderId: defaultFolderId,
            graphSnapshot: graph,
            fullDisplayedNotes: fullDisplayedNotesOverride
        )
    }

    private func publishSidebarSnapshot(_ next: SidebarSnapshot) {
        if sidebarStore.snapshot != next { sidebarStore.snapshot = next }
        let resolvedSort = activeSortOption
        if sidebarStore.activeSortOption != resolvedSort {
            sidebarStore.activeSortOption = resolvedSort
        }
        if sidebarStore.groupByDate != settings.groupByDate {
            sidebarStore.groupByDate = settings.groupByDate
        }
        if var state = noteCatalogProjectionState, state.contentRevisionPending {
            state.contentRevisionPending = false
            noteCatalogProjectionState = state
            noteCatalogStore.publishContentRevision()
        }
    }

    private var currentNoteCatalogDraftIdentities: [UUID: EditorDraftIdentity] {
        var identities = nativePersistence.liveIdentities
        for (id, identity) in pendingDocumentSaves.pendingState.latestIdentities {
            identities[id] = identity
        }
        return identities
    }

    private func projectionFrame(
        smartFolders requestedFolders: [SmartFolder]? = nil,
        attachments requestedAttachments: [Attachment]? = nil
    ) -> NoteCatalogProjectionFrame {
        NoteCatalogProjectionFrame(
            storeEpoch: pendingDocumentSaves.storeEpoch,
            mutationGeneration: nativePersistence.followupGeneration,
            smartFolders: requestedFolders ?? smartFolders,
            attachments: requestedAttachments ?? allAttachments,
            draftIdentities: currentNoteCatalogDraftIdentities,
            draftPatches: liveDraftMetadata
                .filter { pendingDocumentSaves.currentIdentity(for: $0.key) != nil
                    || nativePersistence.committedOverlays[$0.key] == nil }
                .mapValues { catalogPatch(from: $0) },
            unlockedNoteIDs: Set(unlockedNoteCache.keys)
        )
    }

    /// A cache miss schedules one exact background frame; no partial counts are published.
    private func currentNoteCatalogProjection() -> NoteCatalogProjectionState? {
        guard !noteCatalogPublicationIsDeferred else { return nil }
        let frame = projectionFrame()
        if let state = noteCatalogProjectionState,
           state.frame.matchesRuleInputs(of: frame),
           state.contentRevisionPending || !smartFolders.contains(where: { SidebarStore.usesCurrentTime($0) }) {
            return NoteCatalogProjectionState(
                snapshot: state.snapshot, frame: frame, referenceDate: state.referenceDate,
                contentRevisionPending: state.contentRevisionPending
            )
        }
        guard smartFolders.isEmpty else {
            requestNoteCatalogProjectionRefresh()
            return nil
        }
        let persisted = activeNoteSummaries
        let summaries = persisted.map { stored in
            frame.draftPatches[stored.id]?.applying(to: stored) ?? stored
        }
        return NoteCatalogProjectionState(
            snapshot: SmartFolderCatalogSnapshot(
                persistedSummaries: persisted,
                summaries: summaries,
                matchingIndicesByFolder: [:]
            ),
            frame: frame,
            referenceDate: Date(),
            contentRevisionPending: noteCatalogProjectionState?.contentRevisionPending == true
                || noteCatalogProjectionState?.frame.mutationGeneration != frame.mutationGeneration
        )
    }

    private var canPrepareNoteCatalogProjection: Bool {
        guard !noteCatalogRuntime.deferredFullReload else { return false }
        guard !smartFolders.isEmpty else { return true }
        return unpreparedNoteCatalogDraftIDs(attachmentsByNote: attachmentsByNoteId).isEmpty
    }

    private func captureNoteCatalogProjection(
        smartFolders requestedFolders: [SmartFolder]? = nil,
        attachments requestedAttachments: [Attachment]? = nil,
        referenceDate: Date = Date()
    ) -> NoteCatalogProjectionRequest {
        if let epoch = noteCatalogRuntime.fullReloadAfterCarrierEpoch, epoch != pendingDocumentSaves.storeEpoch {
            noteCatalogRuntime.fullReloadAfterCarrierEpoch = nil
            noteCatalogRuntime.freshDraftCarriers.removeAll(keepingCapacity: true)
        }
        let frame = projectionFrame(
            smartFolders: requestedFolders, attachments: requestedAttachments
        )
        let draftIDs = Set(liveDraftDocuments.keys)
            .union(liveDraftMetadata.keys)
            .union(pendingDocumentSaves.pendingNoteIds)
            .union(nativePersistence.committedOverlays.keys)
        var unlockedActiveBaselines: [UUID: AexusCore.NoteSummary] = [:]
        if !draftIDs.isEmpty {
            for summary in activeNoteSummaries where !summary.isLocked && draftIDs.contains(summary.id) {
                unlockedActiveBaselines[summary.id] = summary
            }
        }
        var drafts: [UUID: NoteCatalogProjectionDraft] = [:]
        for id in draftIDs {
            // Durable overlays retain editor bodies, but rules must use their committed SQL facts.
            guard pendingDocumentSaves.currentIdentity(for: id) != nil
                || nativePersistence.committedOverlays[id] == nil else { continue }
            let cached = unlockedNoteCache[id] ?? noteBodyCache.peek(for: id)
            let freshCarrier = noteCatalogRuntime.fullReloadAfterCarrierEpoch == frame.storeEpoch
                ? noteCatalogRuntime.freshDraftCarriers[id] : nil
            let baseline = freshCarrier
                ?? unlockedActiveBaselines[id]
                ?? noteCatalogStore.summary(for: id)
                ?? cached.map { AexusCore.NoteSummary($0) }
            drafts[id] = NoteCatalogProjectionDraft(
                baseline: baseline,
                metadata: frame.draftPatches[id],
                plainText: liveDraftMetadata[id]?.plainText ?? cached?.plainText,
                document: liveDraftDocuments[id]
                    ?? pendingDocumentSaves.latestDocument(for: id)
                    ?? cached?.document
            )
        }
        return NoteCatalogProjectionRequest(frame: frame, drafts: drafts, referenceDate: referenceDate)
    }

    private func publishDraftCatalogMetadata(_ patches: [UUID: NoteCatalogDraftPatch]) {
        noteCatalogStore.replaceDraftMetadata(patches)
    }

    private func catalogPatch(from metadata: LiveDraftMetadata) -> NoteCatalogDraftPatch {
        NoteCatalogDraftPatch(
            title: metadata.title, snippet: metadata.snippet, tags: metadata.tags,
            hasChecklist: metadata.hasChecklist, hasAttachments: metadata.hasAttachments,
            hasTables: metadata.hasTables, hasSketches: metadata.hasSketches,
            hasLinks: metadata.hasLinks, hasMath: metadata.hasMath,
            wordCount: metadata.wordCount, characterCount: metadata.characterCount,
            thumbnailAttachmentId: metadata.thumbnailAttachmentId, updatedAt: metadata.updatedAt
        )
    }

    func synchronizeDraftCatalogMetadata(for id: UUID) {
        if let identity = pendingDocumentSaves.currentIdentity(for: id),
           nativePersistence.metricsIdentities[id] == identity {
            noteCatalogRuntime.preparedDraftInputs[id] = NoteCatalogPreparedDraftInput(
                identity: identity,
                attachments: NativeDraftAttachmentInput.capture(attachmentsByNoteId[id] ?? [])
            )
        } else if pendingDocumentSaves.currentIdentity(for: id) == nil {
            noteCatalogRuntime.preparedDraftInputs.removeValue(forKey: id)
        }
        if noteCatalogRuntime.deferredFullReload {
            requestDeferredNoteCatalogReloadIfReady()
            return
        }
        if noteCatalogPublicationIsDeferred {
            requestNoteCatalogProjectionRefresh()
            return
        }
        if smartFolders.isEmpty {
            noteCatalogStore.setDraftMetadata(
                liveDraftMetadata[id].map { catalogPatch(from: $0) }, for: id
            )
        } else {
            requestNoteCatalogProjectionRefresh()
        }
    }

    func synchronizeSessionCatalogMetadata(removing previousIds: Set<UUID>) {
        for id in previousIds where unlockedNoteCache[id] == nil {
            noteCatalogStore.clearSessionReadableMetadata(for: id)
        }
        for note in unlockedNoteCache.values {
            noteCatalogStore.setSessionReadableMetadata(from: note)
        }
        refreshNoteBodyPins()
    }
}
