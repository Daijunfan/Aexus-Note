import Foundation
import SwiftUI
import Combine
import AexusCore

/// Full bodies are retained only while a legacy graph, inspector, or studio is visible.
@MainActor
final class ReadableNotesFeatureState: ObservableObject {
    @Published private(set) var notes: [Note]?
    private var storedBodies: [UUID: Note] = [:]
    private var sourceEpoch: UUID?
    private var sourceStoreEpoch: UUID?
    private var sourceReferences: [UUID: NoteRowReference] = [:]
    private var sourceGenerations: [UUID: UUID] = [:]
    private var requestToken = UUID()

    private struct Request: Equatable {
        let epoch: UUID
        let storeEpoch: UUID
        let catalog: [AexusCore.NoteSummary]
        let orderedIDs: [UUID]
        let references: [UUID: NoteRowReference]
        let generations: [UUID: UUID]
        let drafts: [UUID: EditorDraftIdentity]
        let unlockedIDs: Set<UUID>
    }

    private func request(from appState: AppState) -> Request {
        // Preserve original active positions, then resolve the session-first UUID winner.
        let ids = appState.activeNoteSummaries.compactMap { raw in
            !raw.isDeleted && appState.isNoteUnlocked(raw.id) ? raw.id : nil
        }
        var references: [UUID: NoteRowReference] = [:]
        var generations: [UUID: UUID] = [:]
        for id in ids {
            references[id] = appState.noteBodyReference(for: id)
            generations[id] = appState.nativeNoteCatalogGeneration(for: id)
        }
        var drafts = appState.nativePersistence.liveIdentities
        for (id, identity) in appState.pendingDocumentSaves.pendingState.latestIdentities {
            drafts[id] = identity
        }
        return Request(
            epoch: appState.noteCatalogMutationEpoch,
            storeEpoch: appState.pendingDocumentSaves.storeEpoch,
            catalog: appState.activeNoteSummaries,
            orderedIDs: ids,
            references: references,
            generations: generations,
            drafts: drafts,
            unlockedIDs: Set(appState.unlockedNoteCache.keys)
        )
    }

    func prepare(using appState: AppState) async throws {
        guard appState.noteCatalogStore.hasLoaded else { throw CancellationError() }
        let token = UUID()
        requestToken = token
        let captured = request(from: appState)
        let readableIDs = Set(captured.orderedIDs)
        storedBodies = storedBodies.filter { readableIDs.contains($0.key) }
        sourceReferences = sourceReferences.filter { readableIDs.contains($0.key) }
        sourceGenerations = sourceGenerations.filter { readableIDs.contains($0.key) }
        if let previous = notes {
            let retained = previous.filter { readableIDs.contains($0.id) }
            if retained.count != previous.count { notes = retained }
        }

        var bodies: [UUID: Note] = [:]
        var missing: [NoteRowReference] = []
        var seen = Set<UUID>()
        for id in captured.orderedIDs where seen.insert(id).inserted {
            guard let reference = captured.references[id] else {
                appState.requestNoteCatalogReload()
                throw CancellationError()
            }
            if sourceEpoch == captured.epoch,
               sourceStoreEpoch == captured.storeEpoch,
               sourceReferences[id] == reference,
               sourceGenerations[id] == captured.generations[id],
               let stored = storedBodies[id] {
                bodies[id] = stored
            } else {
                missing.append(reference)
            }
        }
        if !missing.isEmpty {
            let repository = try appState.requireRepository()
            let references = missing
            let worker = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let loaded = try repository.fetchNotes(references: references)
                try Task.checkCancellation()
                return loaded
            }
            let loaded = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            for (reference, note) in loaded { bodies[reference.noteID] = note }
        }
        try Task.checkCancellation()
        guard requestToken == token, captured == request(from: appState) else {
            throw CancellationError()
        }
        var complete: [Note] = []
        complete.reserveCapacity(captured.orderedIDs.count)
        for id in captured.orderedIDs {
            guard let stored = bodies[id] else {
                appState.requestNoteCatalogReload()
                throw RepositoryError.noteNotFound(id)
            }
            // A trash winner at an active raw position is part of the legacy reference rule.
            complete.append(appState.effectiveNoteBodyForFeature(stored))
        }
        storedBodies = bodies
        sourceEpoch = captured.epoch
        sourceStoreEpoch = captured.storeEpoch
        sourceReferences = captured.references
        sourceGenerations = captured.generations
        notes = complete
    }

    func release() {
        requestToken = UUID()
        notes = nil
        storedBodies.removeAll()
        sourceEpoch = nil
        sourceStoreEpoch = nil
        sourceReferences.removeAll()
        sourceGenerations.removeAll()
    }
}

/// Keeps the last complete feature content while an update is prepared off the main actor.
@MainActor
struct PreparedReadableNotesFeatureView<Content: View>: View {
    let appState: AppState
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @StateObject private var featureState = ReadableNotesFeatureState()
    @State private var requestID = UUID()
    private let content: ([Note]) -> Content

    init(appState: AppState, @ViewBuilder content: @escaping ([Note]) -> Content) {
        self.appState = appState
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self.content = content
    }

    var body: some View {
        ZStack {
            if let notes = featureState.notes { content(notes) }
        }
        .task(id: requestID) {
            do {
                try await featureState.prepare(using: appState)
            } catch is CancellationError {
                // A newer catalog/draft request owns publication.
            } catch {
                appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            }
        }
        .onReceive(noteCatalogStore.objectWillChange) { _ in
            requestID = UUID()
        }
        .onDisappear { featureState.release() }
    }
}
