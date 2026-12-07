import Foundation
import AexusCore

/// Retains genuine bodies only while Draw.io needs complete note overlays.
@MainActor
final class DrawioNoteOverlayProjection {
    private struct CachedBody {
        let identity: NoteBodyPresentationIdentity
        let note: Note
        let checklist: (done: Int, total: Int)
    }

    private struct Request: Equatable {
        let orderedIDs: [UUID]
        let summariesByID: [UUID: AexusCore.NoteSummary]
        let identities: [UUID: NoteBodyPresentationIdentity]
        let requiredBodyIDs: [UUID]
    }

    private struct Projection {
        let metadata: [DrawioNoteOverlayMetadata]
        let bodies: [UUID: CachedBody]
    }

    private var cachedBodies: [UUID: CachedBody] = [:]
    private var requestToken = UUID()
    private var pendingWorker: Task<[Note], Error>?

    /// Returns a complete projection only when every required body is already in memory.
    func cachedMetadata(using appState: AppState) -> [DrawioNoteOverlayMetadata]? {
        guard let request = captureRequest(using: appState) else { return nil }
        trimCache(to: request)
        let bodies = availableBodies(for: request, using: appState)
        do {
            let projection = try project(request, bodies: bodies, using: appState)
            cachedBodies = projection.bodies
            return projection.metadata
        } catch {
            return nil
        }
    }

    /// The scoped fallback never treats an evicted or stale body as a missing note.
    func cachedNote(using appState: AppState, id: UUID) -> Note? {
        guard appState.noteCatalogStore.hasLoaded,
              let summary = appState.referenceNoteSummary(for: id),
              let cached = cachedBodies[id] else { return nil }
        let identity = appState.noteBodyPresentationIdentity(for: id)
        guard cached.identity == identity,
              !summary.isLocked || identity.isSessionUnlocked else { return nil }
        let note = appState.effectiveNoteBodyForFeature(cached.note)
        guard note.id == id, note.isLocked == summary.isLocked else { return nil }
        return note
    }

    /// Prepares missing, unredacted bodies through an explicit cancellable feature read.
    func prepare(using appState: AppState) async throws -> [DrawioNoteOverlayMetadata] {
        let token = UUID()
        requestToken = token
        pendingWorker?.cancel()
        pendingWorker = nil
        defer {
            if requestToken == token { pendingWorker = nil }
        }

        try Task.checkCancellation()
        guard let captured = captureRequest(using: appState) else { throw CancellationError() }
        trimCache(to: captured)
        var bodies = availableBodies(for: captured, using: appState)
        let missing = captured.requiredBodyIDs.filter { bodies[$0] == nil }
        if !missing.isEmpty {
            let repository = try appState.requireRepository()
            let requestedIDs = missing
            let references = requestedIDs.compactMap { captured.identities[$0]?.reference }
            let fallbackIDs = Set(requestedIDs.filter { captured.identities[$0]?.reference == nil })
            let worker = Task.detached(priority: .userInitiated) { () throws -> [Note] in
                try Task.checkCancellation()
                var winners: [UUID: Note] = [:]
                winners.reserveCapacity(requestedIDs.count)
                if !references.isEmpty {
                    let loaded = try repository.fetchNotes(references: references)
                    for (index, reference) in references.enumerated() {
                        if index.isMultiple(of: 64) { try Task.checkCancellation() }
                        if let note = loaded[reference] { winners[reference.noteID] = note }
                    }
                }
                if !fallbackIDs.isEmpty {
                    // A known row without a captured reference still requires a genuine read.
                    // Preserve the legacy active-then-trash winner only for unresolved references.
                    try Task.checkCancellation()
                    let active = try repository.fetchAllNotes()
                    for (index, note) in active.enumerated() {
                        if index.isMultiple(of: 64) { try Task.checkCancellation() }
                        if fallbackIDs.contains(note.id) { winners[note.id] = note }
                    }
                    try Task.checkCancellation()
                    let deleted = try repository.fetchRecentlyDeletedNotes()
                    for (index, note) in deleted.enumerated() {
                        if index.isMultiple(of: 64) { try Task.checkCancellation() }
                        if fallbackIDs.contains(note.id) { winners[note.id] = note }
                    }
                }
                try Task.checkCancellation()
                return requestedIDs.compactMap { winners[$0] }
            }
            pendingWorker = worker
            let loaded = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            for note in loaded { bodies[note.id] = note }
        }

        try Task.checkCancellation()
        guard requestToken == token,
              let current = captureRequest(using: appState),
              current == captured else { throw CancellationError() }

        // A current cache/session value takes precedence over a completed repository read.
        for id in captured.requiredBodyIDs {
            if let cached = appState.cachedNoteBody(for: id) { bodies[id] = cached }
        }
        let projection = try project(captured, bodies: bodies, using: appState, allowSummaryFallback: true)
        try Task.checkCancellation()
        cachedBodies = projection.bodies
        return projection.metadata
    }

    func release() {
        requestToken = UUID()
        pendingWorker?.cancel()
        pendingWorker = nil
        cachedBodies.removeAll()
    }

    private func captureRequest(using appState: AppState) -> Request? {
        guard appState.noteCatalogStore.hasLoaded else { return nil }
        let summaries = appState.activeNoteSummaries + appState.recentlyDeletedNoteSummaries
        let orderedIDs = summaries.map(\.id)
        let summariesByID = appState.referenceNoteSummariesById

        var identities: [UUID: NoteBodyPresentationIdentity] = [:]
        var requiredBodyIDs: [UUID] = []
        identities.reserveCapacity(summariesByID.count)
        requiredBodyIDs.reserveCapacity(summariesByID.count)
        for id in orderedIDs where identities[id] == nil {
            let identity = appState.noteBodyPresentationIdentity(for: id)
            identities[id] = identity
            if let summary = summariesByID[id],
               !summary.isLocked || identity.isSessionUnlocked {
                requiredBodyIDs.append(id)
            }
        }
        return Request(
            orderedIDs: orderedIDs,
            summariesByID: summariesByID,
            identities: identities,
            requiredBodyIDs: requiredBodyIDs
        )
    }

    private func trimCache(to request: Request) {
        let requiredIDs = Set(request.requiredBodyIDs)
        cachedBodies = cachedBodies.filter { entry in
            guard requiredIDs.contains(entry.key),
                  let identity = request.identities[entry.key] else { return false }
            return entry.value.identity == identity
        }
    }

    private func availableBodies(for request: Request, using appState: AppState) -> [UUID: Note] {
        var bodies: [UUID: Note] = [:]
        bodies.reserveCapacity(request.requiredBodyIDs.count)
        for id in request.requiredBodyIDs {
            if let cached = appState.cachedNoteBody(for: id) {
                bodies[id] = cached
            } else if let scoped = cachedBodies[id],
                      let identity = request.identities[id], scoped.identity == identity {
                bodies[id] = scoped.note
            }
        }
        return bodies
    }

    private func project(
        _ request: Request,
        bodies: [UUID: Note],
        using appState: AppState,
        allowSummaryFallback: Bool = false
    ) throws -> Projection {
        let folders = appState.foldersById
        var metadata: [DrawioNoteOverlayMetadata] = []
        var metadataByID: [UUID: DrawioNoteOverlayMetadata] = [:]
        var nextBodies: [UUID: CachedBody] = [:]
        metadata.reserveCapacity(request.orderedIDs.count)
        metadataByID.reserveCapacity(request.summariesByID.count)
        nextBodies.reserveCapacity(request.requiredBodyIDs.count)

        for id in request.orderedIDs {
            if let existing = metadataByID[id] {
                metadata.append(existing)
                continue
            }
            guard let summary = request.summariesByID[id],
                  let identity = request.identities[id] else {
                throw RepositoryError.noteNotFound(id)
            }

            let overlay: DrawioNoteOverlayMetadata
            if summary.isLocked && !identity.isSessionUnlocked {
                let rawTitle = appState.liveNoteTitle(for: id) ?? summary.title
                let displayTitle = LaTeXDisplayFormatter.formatForDisplay(rawTitle)
                let folder = folders[summary.folderId]
                overlay = DrawioNoteOverlayMetadata(
                    noteId: id,
                    title: displayTitle.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : displayTitle,
                    snippet: "Locked Note",
                    folderName: folder?.name ?? L10n.t("笔记", "Notes"),
                    folderColorHex: folder?.colorHex ?? "#F08705",
                    tags: [],
                    wordCount: 0,
                    checklistDone: 0,
                    checklistTotal: 0,
                    hasMath: false,
                    hasTables: false,
                    hasAttachments: false,
                    isPinned: summary.isPinned,
                    isLocked: summary.isLocked,
                    isRedacted: true,
                    isDeleted: summary.isDeleted
                )
            } else {
                if let stored = bodies[id] {
                    let note = appState.effectiveNoteBodyForFeature(stored)
                    guard note.id == id, note.isLocked == summary.isLocked else { throw CancellationError() }
                    let checklist: (done: Int, total: Int)
                    if let previous = cachedBodies[id], previous.identity == identity {
                        checklist = previous.checklist
                    } else {
                        checklist = DrawioCompilerEngine.countChecklist(in: note.document)
                    }
                    let folder = folders[note.folderId]
                    let displayTitle = LaTeXDisplayFormatter.formatForDisplay(note.title)
                    let displaySnippet = LaTeXDisplayFormatter.formatForDisplay(note.snippet)
                    overlay = DrawioNoteOverlayMetadata(
                        noteId: note.id,
                        title: displayTitle.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : displayTitle,
                        snippet: displaySnippet,
                        folderName: folder?.name ?? L10n.t("笔记", "Notes"),
                        folderColorHex: folder?.colorHex ?? "#F08705",
                        tags: note.tags,
                        wordCount: note.wordCount,
                        checklistDone: checklist.done,
                        checklistTotal: checklist.total,
                        hasMath: note.hasMath,
                        hasTables: note.hasTables,
                        hasAttachments: note.hasAttachments,
                        isPinned: note.isPinned,
                        isLocked: note.isLocked,
                        isRedacted: false,
                        isDeleted: note.isDeleted
                    )
                    nextBodies[id] = CachedBody(identity: identity, note: note, checklist: checklist)
                } else if allowSummaryFallback {
                    let rawTitle = appState.liveNoteTitle(for: id) ?? summary.title
                    let displayTitle = LaTeXDisplayFormatter.formatForDisplay(rawTitle)
                    let displaySnippet = LaTeXDisplayFormatter.formatForDisplay(summary.snippet)
                    let folder = folders[summary.folderId]
                    overlay = DrawioNoteOverlayMetadata(
                        noteId: summary.id,
                        title: displayTitle.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : displayTitle,
                        snippet: displaySnippet,
                        folderName: folder?.name ?? L10n.t("笔记", "Notes"),
                        folderColorHex: folder?.colorHex ?? "#F08705",
                        tags: summary.tags,
                        wordCount: summary.wordCount,
                        checklistDone: 0,
                        checklistTotal: 0,
                        hasMath: summary.hasMath,
                        hasTables: summary.hasTables,
                        hasAttachments: summary.hasAttachments,
                        isPinned: summary.isPinned,
                        isLocked: summary.isLocked,
                        isRedacted: false,
                        isDeleted: summary.isDeleted
                    )
                } else {
                    throw RepositoryError.noteNotFound(id)
                }
            }
            metadataByID[id] = overlay
            metadata.append(overlay)
        }
        return Projection(metadata: metadata, bodies: nextBodies)
    }
}
