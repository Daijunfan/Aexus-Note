import SwiftUI
import AexusCore
import AexusEditor
import AexusGraph

@main
struct AexusNotesApp: App {
    @State private var notes: [Note] = []
    @State private var selectedNoteId: UUID?
    @State private var statusMessage: String = "Initializing Aexus Notes…"

    var body: some Scene {
        WindowGroup("Aexus Notes") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Aexus Notes")
                    .font(.title2.bold())
                Text(statusMessage)
                    .foregroundStyle(.secondary)
                List(notes, selection: $selectedNoteId) { note in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title)
                            .font(.headline)
                        Text(note.snippet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding()
            .frame(minWidth: 680, minHeight: 460)
            .task {
                loadInitialNotes()
            }
        }
    }

    private func loadInitialNotes() {
        do {
            let db = try DatabaseManager()
            let repo = NoteRepository(database: db)
            _ = try SampleDataSeeder.seedIfNeeded(repository: repo)
            let loaded = try repo.fetchAllNotes()
            notes = loaded
            selectedNoteId = loaded.first?.id
            statusMessage = "\(loaded.count) notes ready"
        } catch {
            statusMessage = "Storage error: \(error.localizedDescription)"
        }
    }
}
