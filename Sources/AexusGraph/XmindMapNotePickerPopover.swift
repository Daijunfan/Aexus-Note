import SwiftUI
import AexusCore

/// Searchable, folder-filterable popover for picking existing Notes to add/remove strictly on the active Map,
/// plus 1-click inline creation of a brand-new Note directly into the active Map.
public struct XmindMapNotePickerPopover: View {
    public let mapTitle: String
    public let allNotes: [Note]
    public let folders: [Folder]
    public let existingNodeIds: Set<UUID>
    public let accentColor: Color
    public let onToggleNote: (UUID) -> Void
    public let onAddBatch: ([UUID]) -> Void
    public let onCreateNewNoteAndAdd: ((String?) -> Void)?
    public let onDismiss: (() -> Void)?

    @State private var query: String = ""
    @State private var selectedFolderId: UUID? = nil
    @FocusState private var isSearchFocused: Bool

    public init(
        mapTitle: String,
        allNotes: [Note],
        folders: [Folder],
        existingNodeIds: Set<UUID>,
        accentColor: Color = .accentColor,
        onToggleNote: @escaping (UUID) -> Void,
        onAddBatch: @escaping ([UUID]) -> Void = { _ in },
        onCreateNewNoteAndAdd: ((String?) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.mapTitle = mapTitle
        self.allNotes = allNotes
        self.folders = folders
        self.existingNodeIds = existingNodeIds
        self.accentColor = accentColor
        self.onToggleNote = onToggleNote
        self.onAddBatch = onAddBatch
        self.onCreateNewNoteAndAdd = onCreateNewNoteAndAdd
        self.onDismiss = onDismiss
    }

    private var foldersById: [UUID: Folder] {
        Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
    }

    private var eligibleNotes: [Note] {
        allNotes
            .filter { !$0.isDeleted && !$0.isLocked }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private var filteredNotes: [Note] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return eligibleNotes.filter { note in
            if let folderId = selectedFolderId, note.folderId != folderId {
                return false
            }
            guard !needle.isEmpty else { return true }
            if note.title.lowercased().contains(needle) { return true }
            if note.snippet.lowercased().contains(needle) { return true }
            if note.tags.contains(where: { $0.lowercased().contains(needle) }) { return true }
            if let folderName = foldersById[note.folderId]?.name.lowercased(), folderName.contains(needle) {
                return true
            }
            return false
        }
    }

    private var unaddedFilteredIds: [UUID] {
        filteredNotes.map(\.id).filter { !existingNodeIds.contains($0) }
    }

    public var body: some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Notes to \"\(mapTitle)\"")
                        .font(.system(size: 14.5, weight: .bold))
                        .lineLimit(1)
                    Text("\(existingNodeIds.count) \(existingNodeIds.count == 1 ? "note" : "notes") on this map · click to add or remove")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if let onDismiss {
                    Button("Done") {
                        onDismiss()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Search box
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("Search notes or type a new title…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .focused($isSearchFocused)
                    .onSubmit {
                        if let firstUnadded = unaddedFilteredIds.first {
                            onToggleNote(firstUnadded)
                        } else if !trimmedQuery.isEmpty, let onCreateNewNoteAndAdd {
                            onCreateNewNoteAndAdd(trimmedQuery)
                            query = ""
                        }
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(Color.secondary.opacity(0.10))
            )
            .padding(.horizontal, 14)

            // Folder filter chips + Batch Add button
            if folders.count > 1 || !unaddedFilteredIds.isEmpty {
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            folderChip(id: nil, title: "All", colorHex: nil)
                            ForEach(folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                                folderChip(
                                    id: folder.id,
                                    title: folder.name,
                                    colorHex: GraphTheme.resolvedFolderColorHex(folderId: folder.id, explicitHex: folder.colorHex)
                                )
                            }
                        }
                    }

                    if !unaddedFilteredIds.isEmpty {
                        Button {
                            onAddBatch(unaddedFilteredIds)
                        } label: {
                            Text("Add All (\(unaddedFilteredIds.count))")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(accentColor.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 9)
                .padding(.bottom, 8)
            } else {
                Spacer().frame(height: 8)
            }

            Divider()

            // Quick inline "Create New Note & Add to This Map" action
            if let onCreateNewNoteAndAdd {
                Button {
                    onCreateNewNoteAndAdd(trimmedQuery.isEmpty ? nil : trimmedQuery)
                    query = ""
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(accentColor)
                        Text(trimmedQuery.isEmpty ? "Create New Note & Add to Map" : "Create \"\(trimmedQuery)\" & Add to Map")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(accentColor.opacity(0.07))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider()
            }

            // Notes list
            if filteredNotes.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(eligibleNotes.isEmpty ? "No notes in library yet" : "No matching notes")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if !trimmedQuery.isEmpty, onCreateNewNoteAndAdd != nil {
                        Text("Click above to create \"\(trimmedQuery)\" as a new note node.")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 150)
                .padding(.horizontal, 16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(filteredNotes) { note in
                            let isAdded = existingNodeIds.contains(note.id)
                            let folder = foldersById[note.folderId]
                            let dotHex = GraphTheme.resolvedFolderColorHex(folderId: note.folderId, explicitHex: folder?.colorHex)
                            MapNotePickerRow(
                                note: note,
                                folderName: folder?.name ?? "Notes",
                                dotHex: dotHex,
                                isAdded: isAdded,
                                accentColor: accentColor
                            ) {
                                onToggleNote(note.id)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                }
                .frame(minHeight: 180, maxHeight: 320)
            }
        }
        .frame(width: 360)
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
    }

    private func folderChip(id: UUID?, title: String, colorHex: String?) -> some View {
        let isSelected = selectedFolderId == id
        return Button {
            selectedFolderId = id
        } label: {
            HStack(spacing: 4) {
                if let colorHex {
                    Circle()
                        .fill(GraphTheme.swiftUIColor(hex: colorHex))
                        .frame(width: 6.5, height: 6.5)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? accentColor : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(isSelected ? accentColor.opacity(0.15) : Color.secondary.opacity(0.10))
            )
        }
        .buttonStyle(.plain)
    }
}

private struct MapNotePickerRow: View {
    let note: Note
    let folderName: String
    let dotHex: String
    let isAdded: Bool
    let accentColor: Color
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: isAdded ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isAdded ? accentColor : Color.secondary.opacity(0.55))

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(note.title.isEmpty ? "Untitled Note" : note.title)
                        .font(.system(size: 14, weight: isAdded ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(GraphTheme.swiftUIColor(hex: dotHex))
                            .frame(width: 6.5, height: 6.5)
                        Text(folderName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !note.snippet.isEmpty {
                            Text("·")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                            Text(note.snippet)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 4)

                Text(isAdded ? "Added" : "Add")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isAdded ? accentColor : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(isAdded ? accentColor.opacity(0.14) : Color.secondary.opacity(0.10))
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isAdded ? accentColor.opacity(0.08) : (isHovered ? Color.secondary.opacity(0.08) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
