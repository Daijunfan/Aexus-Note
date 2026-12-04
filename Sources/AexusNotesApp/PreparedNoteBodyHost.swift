import SwiftUI
import AppKit
import AexusCore

/// Pins a genuine note body for a window and resolves initial cache misses off the main actor.
@MainActor
struct PreparedNoteBodyHost<Content: View>: View {
    private struct Request: Hashable {
        let noteID: UUID
        let identity: NoteBodyPresentationIdentity
    }

    @ObservedObject private var appState: AppState
    @ObservedObject private var catalog: NoteCatalogStore
    private let noteID: UUID?
    private let content: (Note?, Bool) -> Content
    @State private var pinnedID: UUID?
    @State private var missingRequest: Request?
    @State private var readinessRevision: UInt64 = 0

    init(appState: AppState, noteID: UUID?, @ViewBuilder content: @escaping (Note?, Bool) -> Content) {
        self.appState = appState
        self._catalog = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self.noteID = noteID
        self.content = content
    }

    var body: some View {
        let _ = readinessRevision
        let request = noteID.map { Request(noteID: $0, identity: appState.noteBodyPresentationIdentity(for: $0)) }
        let ownsPin = noteID != nil && pinnedID == noteID
        let note = ownsPin ? noteID.flatMap { appState.cachedNoteBody(for: $0) } : nil
        let isPreparing = request != nil && (!ownsPin || (note == nil && missingRequest != request))
        content(note, isPreparing)
            .onAppear { updatePin(noteID) }
            .onChange(of: noteID) { _, id in updatePin(id) }
            .onDisappear { updatePin(nil) }
            .task(id: request) {
                guard !Task.isCancelled, let request else { return }
                updatePin(request.noteID)
                do {
                    let result = try await appState.prepareNoteBodyForPresentation(id: request.noteID)
                    try Task.checkCancellation()
                    guard request.noteID == noteID,
                          request.identity == appState.noteBodyPresentationIdentity(for: request.noteID) else { return }
                    missingRequest = result == .missing ? request : nil
                    readinessRevision &+= 1
                } catch is CancellationError {
                    // A changed catalog, draft, or window identity owns the next task.
                } catch {
                    // An I/O failure is not proof that the note is missing.
                    NSLog("Aexus-Note could not prepare a window note body: %@", error.localizedDescription)
                }
            }
    }

    private func updatePin(_ id: UUID?) {
        guard pinnedID != id else { return }
        if let pinnedID { appState.unpinNoteBody(pinnedID) }
        pinnedID = id
        if let id { appState.pinNoteBody(id) }
    }
}
