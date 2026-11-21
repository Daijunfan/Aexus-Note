import Foundation
import SwiftUI
import AexusCore

/// Wave-1 contract stub for the right-hand inspector panel (replaced in Wave 2 by `graph-eng`).
public struct NoteInspectorView: View {
    public let note: Note
    public let backlinks: [NoteLink]
    public let outgoingLinks: [NoteLink]
    public let allNotes: [Note]
    public let allFolders: [Folder]
    public let versions: [NoteVersion]
    public let onSelectNote: (UUID) -> Void
    public let onSelectHeading: (UUID) -> Void
    public let onAddTag: (String) -> Void
    public let onRemoveTag: (String) -> Void
    public let onSaveVersionSnapshot: () -> Void
    public let onRestoreVersion: (NoteVersion) -> Void
    public let onOpenFullGraph: () -> Void

    public init(
        note: Note,
        backlinks: [NoteLink],
        outgoingLinks: [NoteLink],
        allNotes: [Note],
        allFolders: [Folder],
        versions: [NoteVersion],
        onSelectNote: @escaping (UUID) -> Void,
        onSelectHeading: @escaping (UUID) -> Void,
        onAddTag: @escaping (String) -> Void,
        onRemoveTag: @escaping (String) -> Void,
        onSaveVersionSnapshot: @escaping () -> Void,
        onRestoreVersion: @escaping (NoteVersion) -> Void,
        onOpenFullGraph: @escaping () -> Void
    ) {
        self.note = note
        self.backlinks = backlinks
        self.outgoingLinks = outgoingLinks
        self.allNotes = allNotes
        self.allFolders = allFolders
        self.versions = versions
        self.onSelectNote = onSelectNote
        self.onSelectHeading = onSelectHeading
        self.onAddTag = onAddTag
        self.onRemoveTag = onRemoveTag
        self.onSaveVersionSnapshot = onSaveVersionSnapshot
        self.onRestoreVersion = onRestoreVersion
        self.onOpenFullGraph = onOpenFullGraph
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Inspector")
                .font(.headline)
            Text("Words: \(note.wordCount) · Characters: \(note.characterCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Backlinks: \(backlinks.count) · Outgoing: \(outgoingLinks.count)")
                .font(.caption)
            Button("Open Knowledge Graph", action: onOpenFullGraph)
            Spacer()
        }
        .padding()
        .frame(minWidth: 240)
    }
}

/// Wave-1 contract stub for the interactive knowledge graph canvas (replaced in Wave 2 by `graph-eng`).
public struct KnowledgeGraphView: View {
    public let notes: [Note]
    public let folders: [Folder]
    public let links: [NoteLink]
    public let selectedNoteId: UUID?
    public let isMiniMode: Bool
    public let onSelectNote: (UUID) -> Void

    public init(
        notes: [Note],
        folders: [Folder],
        links: [NoteLink],
        selectedNoteId: UUID?,
        isMiniMode: Bool = false,
        onSelectNote: @escaping (UUID) -> Void
    ) {
        self.notes = notes
        self.folders = folders
        self.links = links
        self.selectedNoteId = selectedNoteId
        self.isMiniMode = isMiniMode
        self.onSelectNote = onSelectNote
    }

    public var body: some View {
        VStack(spacing: 8) {
            Text("Knowledge Graph (\(notes.count) notes, \(links.count) links)")
                .font(.headline)
            List(notes) { note in
                Button(note.title) {
                    onSelectNote(note.id)
                }
            }
        }
        .padding()
    }
}
