import SwiftUI
import AppKit
import AexusCore

/// Authentic macOS Apple Notes Gallery View with Pinned & Date-grouped paper cards,
/// thumbnails / miniature rich-document previews / lock shields, multi-select, and context menus.
public struct NotesGalleryView: View {
    public let notes: [Note]
    @Binding public var selectedNoteId: UUID?
    @Binding public var selectedNoteIds: Set<UUID>
    public let foldersById: [UUID: Folder]
    public let attachmentStore: AttachmentStore
    public let groupByDate: Bool
    public let accentColor: Color
    public let onSelectNote: (UUID) -> Void
    public let onOpenNoteInEditor: ((UUID) -> Void)?
    public let onOpenInNewWindow: (UUID) -> Void
    public let onTogglePin: (UUID) -> Void
    public let onToggleLock: (UUID) -> Void
    public let onDuplicate: (UUID) -> Void
    public let onDelete: (UUID) -> Void
    public let onRestore: (UUID) -> Void

    @State private var hoveredNoteId: UUID?

    private let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 190, maximum: 235), spacing: 18, alignment: .top)
    ]

    public init(
        notes: [Note],
        selectedNoteId: Binding<UUID?>,
        selectedNoteIds: Binding<Set<UUID>>,
        foldersById: [UUID: Folder],
        attachmentStore: AttachmentStore,
        groupByDate: Bool,
        accentColor: Color,
        onSelectNote: @escaping (UUID) -> Void,
        onOpenNoteInEditor: ((UUID) -> Void)? = nil,
        onOpenInNewWindow: @escaping (UUID) -> Void,
        onTogglePin: @escaping (UUID) -> Void,
        onToggleLock: @escaping (UUID) -> Void,
        onDuplicate: @escaping (UUID) -> Void,
        onDelete: @escaping (UUID) -> Void,
        onRestore: @escaping (UUID) -> Void
    ) {
        self.notes = notes
        self._selectedNoteId = selectedNoteId
        self._selectedNoteIds = selectedNoteIds
        self.foldersById = foldersById
        self.attachmentStore = attachmentStore
        self.groupByDate = groupByDate
        self.accentColor = accentColor
        self.onSelectNote = onSelectNote
        self.onOpenNoteInEditor = onOpenNoteInEditor
        self.onOpenInNewWindow = onOpenInNewWindow
        self.onTogglePin = onTogglePin
        self.onToggleLock = onToggleLock
        self.onDuplicate = onDuplicate
        self.onDelete = onDelete
        self.onRestore = onRestore
    }

    public var body: some View {
        Group {
            if notes.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        let sections = buildSections()
                        let orderedIds = sections.flatMap { $0.notes.map(\.id) }

                        ForEach(sections) { section in
                            VStack(alignment: .leading, spacing: 12) {
                                if !section.title.isEmpty {
                                    sectionHeader(section)
                                }

                                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 22) {
                                    ForEach(section.notes) { note in
                                        let isSelected = selectedNoteId == note.id || selectedNoteIds.contains(note.id)
                                        GalleryNoteCard(
                                            note: note,
                                            folder: foldersById[note.folderId],
                                            attachmentStore: attachmentStore,
                                            accentColor: accentColor,
                                            isSelected: isSelected,
                                            isHovered: hoveredNoteId == note.id
                                        )
                                        .onHover { hovering in
                                            hoveredNoteId = hovering ? note.id : (hoveredNoteId == note.id ? nil : hoveredNoteId)
                                        }
                                        .onTapGesture {
                                            if NSApp.currentEvent?.clickCount == 2 {
                                                selectedNoteId = note.id
                                                selectedNoteIds = [note.id]
                                                onSelectNote(note.id)
                                                onOpenNoteInEditor?(note.id)
                                            } else {
                                                handleSelection(for: note.id, in: orderedIds)
                                            }
                                        }
                                        .contextMenu {
                                            noteContextMenu(for: note)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                }
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
    }

    // MARK: - Subviews

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No Notes")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("Create a new note or choose another folder to browse cards here.")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func sectionHeader(_ section: GallerySection) -> some View {
        HStack(spacing: 6) {
            if section.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
            Text(section.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("\(section.notes.count)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.06), in: Capsule())
            Spacer()
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func noteContextMenu(for note: Note) -> some View {
        if note.isDeleted {
            Button {
                onRestore(note.id)
            } label: {
                Label("Restore Note", systemImage: "arrow.uturn.backward")
            }

            Divider()

            Button(role: .destructive) {
                onDelete(note.id)
            } label: {
                Label("Delete Permanently", systemImage: "trash")
            }
        } else {
            Button {
                onOpenInNewWindow(note.id)
            } label: {
                Label("Open in New Window", systemImage: "macwindow.badge.plus")
            }

            Divider()

            Button {
                onTogglePin(note.id)
            } label: {
                Label(
                    note.isPinned ? "Unpin Note" : "Pin Note",
                    systemImage: note.isPinned ? "pin.slash" : "pin"
                )
            }

            Button {
                onToggleLock(note.id)
            } label: {
                Label(
                    note.isLocked ? "Remove Lock" : "Lock Note",
                    systemImage: note.isLocked ? "lock.open" : "lock"
                )
            }

            Button {
                onDuplicate(note.id)
            } label: {
                Label("Duplicate Note", systemImage: "plus.square.on.square")
            }
            .disabled(note.isLocked)

            Divider()

            Button(role: .destructive) {
                onDelete(note.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: - Selection & Grouping

    private func handleSelection(for noteId: UUID, in orderedIds: [UUID]) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        if modifiers.contains(.command) {
            if selectedNoteIds.contains(noteId) {
                selectedNoteIds.remove(noteId)
                if selectedNoteId == noteId {
                    selectedNoteId = selectedNoteIds.first
                    if let next = selectedNoteId {
                        onSelectNote(next)
                    }
                }
            } else {
                selectedNoteIds.insert(noteId)
                selectedNoteId = noteId
                onSelectNote(noteId)
            }
        } else if modifiers.contains(.shift),
                  let anchorId = selectedNoteId,
                  let anchorIdx = orderedIds.firstIndex(of: anchorId),
                  let targetIdx = orderedIds.firstIndex(of: noteId) {
            let lower = min(anchorIdx, targetIdx)
            let upper = max(anchorIdx, targetIdx)
            selectedNoteIds = Set(orderedIds[lower...upper])
            selectedNoteId = noteId
            onSelectNote(noteId)
        } else {
            selectedNoteId = noteId
            selectedNoteIds = [noteId]
            onSelectNote(noteId)
        }
    }

    private func buildSections() -> [GallerySection] {
        var result: [GallerySection] = []
        let pinned = notes.filter { $0.isPinned && !$0.isDeleted }
        let unpinned = notes.filter { !$0.isPinned || $0.isDeleted }

        if !pinned.isEmpty {
            result.append(GallerySection(id: "pinned", title: "Pinned", isPinned: true, notes: pinned))
        }

        guard !unpinned.isEmpty else { return result }

        if !groupByDate {
            let title = pinned.isEmpty ? "" : "Notes"
            result.append(GallerySection(id: "all", title: title, isPinned: false, notes: unpinned))
            return result
        }

        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday
        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: startOfToday) ?? startOfToday
        let currentYear = calendar.component(.year, from: now)

        var bucketsByKey: [String: (title: String, sortRank: Int, dateKey: Date, notes: [Note])] = [:]

        for note in unpinned {
            let date = note.isDeleted ? (note.deletedAt ?? note.updatedAt) : note.updatedAt
            let key: String
            let title: String
            let rank: Int

            if calendar.isDateInToday(date) {
                key = "today"
                title = "Today"
                rank = 0
            } else if calendar.isDateInYesterday(date) {
                key = "yesterday"
                title = "Yesterday"
                rank = 1
            } else if date >= sevenDaysAgo {
                key = "prev7"
                title = "Previous 7 Days"
                rank = 2
            } else if date >= thirtyDaysAgo {
                key = "prev30"
                title = "Previous 30 Days"
                rank = 3
            } else {
                let comps = calendar.dateComponents([.year, .month], from: date)
                let year = comps.year ?? currentYear
                let month = comps.month ?? 1
                if year == currentYear {
                    key = "ym-\(year)-\(month)"
                    title = GalleryDateHelpers.monthFormatter.string(from: date)
                    rank = 4
                } else {
                    key = "y-\(year)"
                    title = "\(year)"
                    rank = 5
                }
            }

            if var existing = bucketsByKey[key] {
                existing.notes.append(note)
                if date > existing.dateKey {
                    existing.dateKey = date
                }
                bucketsByKey[key] = existing
            } else {
                bucketsByKey[key] = (title: title, sortRank: rank, dateKey: date, notes: [note])
            }
        }

        let sortedBuckets = bucketsByKey.sorted { lhs, rhs in
            if lhs.value.sortRank != rhs.value.sortRank {
                return lhs.value.sortRank < rhs.value.sortRank
            }
            return lhs.value.dateKey > rhs.value.dateKey
        }

        for (key, value) in sortedBuckets {
            result.append(GallerySection(id: key, title: value.title, isPinned: false, notes: value.notes))
        }

        return result
    }
}

// MARK: - Private Models & Card View

private struct GallerySection: Identifiable {
    let id: String
    let title: String
    let isPinned: Bool
    let notes: [Note]
}

private enum GalleryDateHelpers {
    static let monthFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMMM"
        return df
    }()

    static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    static func formattedCardDate(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return timeFormatter.string(from: date)
        } else if cal.isDateInYesterday(date) {
            return "Yesterday"
        } else {
            return shortDateFormatter.string(from: date)
        }
    }
}

private struct GalleryNoteCard: View {
    let note: Note
    let folder: Folder?
    let attachmentStore: AttachmentStore
    let accentColor: Color
    let isSelected: Bool
    let isHovered: Bool

    @State private var thumbnailImage: NSImage?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Paper preview frame
            ZStack(alignment: .bottomTrailing) {
                paperSurface
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: isSelected ? 2.5 : 1)
                    )
                    .shadow(
                        color: shadowColor,
                        radius: isSelected ? 6 : (isHovered ? 5 : 2.5),
                        x: 0,
                        y: isSelected ? 2 : 1.5
                    )

                if !note.isLocked {
                    featureBadges
                        .padding(7)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

            // Footer metadata below card (Apple Notes gallery style)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if note.isPinned && !note.isDeleted {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                    if note.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(GalleryDateHelpers.formattedCardDate(note.isDeleted ? (note.deletedAt ?? note.updatedAt) : note.updatedAt))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    if let folder {
                        HStack(spacing: 3) {
                            Image(systemName: folder.icon.isEmpty ? "folder" : folder.icon)
                                .font(.system(size: 9.5))
                            Text(folder.name)
                                .font(.system(size: 11))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 0)

                    if !note.isLocked && !note.tags.isEmpty {
                        Text("#\(note.tags.first ?? "")")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 3)
        }
        .scaleEffect(isHovered && !isSelected ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .task(id: ThumbnailTaskKey(noteId: note.id, thumbId: note.thumbnailAttachmentId, isLocked: note.isLocked)) {
            await loadThumbnailIfNeeded()
        }
    }

    private var displayTitle: String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }

    private var borderColor: Color {
        if isSelected {
            return accentColor
        }
        if isHovered {
            return accentColor.opacity(0.5)
        }
        return Color(nsColor: .separatorColor).opacity(colorScheme == .dark ? 0.55 : 0.45)
    }

    private var shadowColor: Color {
        if isSelected {
            return accentColor.opacity(0.28)
        }
        return Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08)
    }

    @ViewBuilder
    private var paperSurface: some View {
        if note.isLocked {
            lockedCardPreview
        } else if let thumbnailImage {
            ZStack(alignment: .bottom) {
                Image(nsImage: thumbnailImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.32)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .frame(height: 36)
            }
            .background(Color(nsColor: .textBackgroundColor))
        } else {
            miniDocumentPreview
        }
    }

    private var lockedCardPreview: some View {
        ZStack {
            Color(nsColor: .textBackgroundColor)
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.14))
                        .frame(width: 48, height: 48)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(accentColor)
                }
                Text("Locked Note")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var miniDocumentPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(displayTitle)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            let previewLines = extractPreviewLines()
            if previewLines.isEmpty {
                if !note.snippet.isEmpty {
                    Text(note.snippet)
                        .font(.system(size: 8.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(7)
                } else {
                    Text("No additional text")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.quaternary)
                        .italic()
                }
            } else {
                ForEach(Array(previewLines.prefix(7).enumerated()), id: \.offset) { _, line in
                    miniLineView(line)
                }
            }

            if note.hasTables {
                miniTablePreview
                    .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder
    private func miniLineView(_ line: MiniPreviewLine) -> some View {
        switch line.kind {
        case .heading:
            Text(line.text)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(1)
        case .checklist(let checked):
            HStack(spacing: 4) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 7.5))
                    .foregroundStyle(checked ? accentColor : .secondary)
                Text(line.text)
                    .font(.system(size: 8.2))
                    .foregroundStyle(checked ? .tertiary : .secondary)
                    .strikethrough(checked)
                    .lineLimit(1)
            }
        case .bullet:
            HStack(spacing: 4) {
                Text("•")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(line.text)
                    .font(.system(size: 8.2))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        case .code:
            Text(line.text)
                .font(.system(size: 7.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 3))
        case .body:
            Text(line.text)
                .font(.system(size: 8.2))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private var miniTablePreview: some View {
        VStack(spacing: 1) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 1) {
                    ForEach(0..<3, id: \.self) { _ in
                        Rectangle()
                            .fill(row == 0 ? accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                            .frame(height: 8)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2.5))
        .overlay(
            RoundedRectangle(cornerRadius: 2.5)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private var featureBadges: some View {
        HStack(spacing: 4) {
            if note.hasChecklist {
                miniBadgeIcon("checklist")
            }
            if note.hasTables {
                miniBadgeIcon("tablecells")
            }
            if note.hasSketches {
                miniBadgeIcon("scribble.variable")
            }
            if note.hasMath {
                miniBadgeIcon("function")
            }
            if note.hasAttachments && thumbnailImage == nil {
                miniBadgeIcon("paperclip")
            }
        }
    }

    private func miniBadgeIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(thumbnailImage != nil ? Color.white : Color.secondary)
            .padding(4)
            .background(
                (thumbnailImage != nil ? Color.black.opacity(0.45) : Color(nsColor: .controlBackgroundColor).opacity(0.9)),
                in: Circle()
            )
    }

    private func extractPreviewLines() -> [MiniPreviewLine] {
        var lines: [MiniPreviewLine] = []
        var skippedTitle = false
        let normalizedTitle = displayTitle.lowercased()

        for segment in note.document.segments {
            if case .richText(_, let paragraphs) = segment {
                for paragraph in paragraphs {
                    let text = paragraph.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    if !skippedTitle && (paragraph.style == .title || text.lowercased() == normalizedTitle) {
                        skippedTitle = true
                        continue
                    }
                    let kind: MiniPreviewLine.Kind
                    switch paragraph.style {
                    case .title, .heading, .subheading:
                        kind = .heading
                    case .checklist:
                        kind = .checklist(checked: paragraph.isChecked)
                    case .bulletList, .dashedList, .numberedList:
                        kind = .bullet
                    case .monostyled:
                        kind = .code
                    case .body, .blockQuote:
                        kind = .body
                    }
                    lines.append(MiniPreviewLine(text: text, kind: kind))
                    if lines.count >= 7 {
                        return lines
                    }
                }
            }
        }
        return lines
    }

    private func loadThumbnailIfNeeded() async {
        guard !note.isLocked, let thumbId = note.thumbnailAttachmentId else {
            await MainActor.run {
                thumbnailImage = nil
            }
            return
        }
        let noteDir = attachmentStore.directoryURL(for: note.id)
        let prefix = thumbId.uuidString
        let loaded: NSImage? = await Task.detached(priority: .utility) {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: noteDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                return nil
            }
            guard let match = files.first(where: { $0.lastPathComponent.hasPrefix(prefix) }) else {
                return nil
            }
            return NSImage(contentsOf: match)
        }.value

        await MainActor.run {
            thumbnailImage = loaded
        }
    }
}

private struct ThumbnailTaskKey: Equatable {
    let noteId: UUID
    let thumbId: UUID?
    let isLocked: Bool
}

private struct MiniPreviewLine {
    enum Kind {
        case heading
        case checklist(checked: Bool)
        case bullet
        case code
        case body
    }
    let text: String
    let kind: Kind
}
