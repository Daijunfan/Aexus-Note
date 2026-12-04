import Foundation
import AexusCore

private enum DrawioNoteAccessError: Error {
    case appStateUnavailable
}

@MainActor
extension DrawioStudioStore {
    /// A missing result requires both a successful row lookup and no known catalog record.
    func existingNotesForCanvasEvents(ids: [UUID]) throws -> [UUID: Note] {
        guard let appState else { throw DrawioNoteAccessError.appStateUnavailable }

        var notes: [UUID: Note] = [:]
        notes.reserveCapacity(ids.count)
        var knownMissing: [UUID] = []
        var unknownMissing: [UUID] = []
        var seen = Set<UUID>()
        seen.reserveCapacity(ids.count)

        for id in ids where seen.insert(id).inserted {
            if let cached = appState.cachedNoteBody(for: id) {
                notes[id] = cached
            } else if appState.noteSummary(for: id) != nil {
                knownMissing.append(id)
            } else {
                unknownMissing.append(id)
            }
        }

        if !knownMissing.isEmpty {
            let loaded = try appState.hydrateNotesForAction(ids: knownMissing)
            for note in loaded {
                notes[note.id] = note
            }
            for id in knownMissing where notes[id] == nil {
                throw RepositoryError.noteNotFound(id)
            }
        }

        if !unknownMissing.isEmpty {
            let loaded = try appState.requireRepository().fetchNotes(
                ids: unknownMissing,
                includeDeleted: true
            )
            for stored in loaded {
                notes[stored.id] = appState.effectiveNoteBodyForFeature(stored)
            }
            for id in unknownMissing where notes[id] == nil {
                if appState.noteSummary(for: id) != nil {
                    throw RepositoryError.noteNotFound(id)
                }
            }
        }

        return notes
    }

    /// Preserves the old readable sequence and filters the hydrated effective bodies.
    func readableNotesForCanvasAction(folderId: UUID? = nil) throws -> [Note] {
        guard let appState else { throw DrawioNoteAccessError.appStateUnavailable }
        let ids = appState.readableActiveNoteMetadata.map(\.id)
        let notes = try appState.hydrateNotesForAction(ids: ids)
        guard let folderId else { return notes }
        return notes.filter { $0.folderId == folderId }
    }
}
