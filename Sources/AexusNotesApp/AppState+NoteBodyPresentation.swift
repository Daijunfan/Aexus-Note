import Foundation
import AexusCore

struct NoteBodyPresentationIdentity: Hashable, Sendable {
    let storeEpoch: UUID
    let catalogGeneration: UUID
    let reference: NoteRowReference?
    let draftIdentity: EditorDraftIdentity?
    let isSessionUnlocked: Bool
}

enum NoteBodyPreparationResult: Equatable, Sendable {
    case ready
    case missing
}

@MainActor
extension AppState {
    func noteBodyPresentationIdentity(for id: UUID) -> NoteBodyPresentationIdentity {
        NoteBodyPresentationIdentity(
            storeEpoch: pendingDocumentSaves.storeEpoch,
            catalogGeneration: nativeNoteCatalogGeneration(for: id),
            reference: noteBodyReference(for: id),
            draftIdentity: pendingDocumentSaves.currentIdentity(for: id),
            isSessionUnlocked: unlockedNoteCache[id] != nil
        )
    }

    /// The presentation owns a pin from appearance through disappearance.
    /// A missing cache entry is resolved off the main actor before editor construction.
    func prepareNoteBodyForPresentation(id: UUID) async throws -> NoteBodyPreparationResult {
        if cachedNoteBody(for: id) != nil {
            if id == sidebarStore.selectedNoteId,
               editorStatsStore.wordCount == 0,
               editorStatsStore.characterCount == 0 {
                syncEditorStatsFromActiveNote()
            }
            return .ready
        }
        let repository = try requireRepository()
        let identity = noteBodyPresentationIdentity(for: id)
        let worker = Task.detached(priority: .userInitiated) { () throws -> (NoteRowReference?, Note?) in
            try Task.checkCancellation()
            if let reference = identity.reference {
                let note = try repository.fetchNote(reference: reference)
                try Task.checkCancellation()
                return (reference, note)
            }
            // A missing cached reference alone is not evidence that the row is absent.
            let catalog = try repository.fetchNoteCatalogSnapshot(plans: [:])
            try Task.checkCancellation()
            return (catalog.referencesByID[id], nil)
        }
        let loaded = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()
        guard identity == noteBodyPresentationIdentity(for: id) else {
            throw CancellationError()
        }
        guard let reference = identity.reference else {
            if loaded.0 != nil {
                requestNoteCatalogReload()
                throw CancellationError()
            }
            return .missing
        }
        guard loaded.0 == reference else { throw NoteBodyPreparationError.invalidIdentity }
        guard let note = loaded.1 else {
            requestNoteCatalogReload()
            return .missing
        }
        guard note.id == id else { throw NoteBodyPreparationError.invalidIdentity }
        cacheHydratedNoteBody(note, reference: reference)
        guard cachedNoteBody(for: id) != nil else {
            // A stale catalog lifecycle or an unretained body is not proof of absence.
            requestNoteCatalogReload(recoverCommittedOverlays: false)
            throw NoteBodyPreparationError.presentationNotReady
        }
        if id == sidebarStore.selectedNoteId {
            syncEditorStatsFromActiveNote()
        }
        return .ready
    }
}

private enum NoteBodyPreparationError: LocalizedError {
    case presentationNotReady
    case invalidIdentity

    var errorDescription: String? {
        L10n.t("笔记正文尚未准备完成。", "The note body is not ready yet.")
    }
}
