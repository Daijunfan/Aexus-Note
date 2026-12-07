import SwiftUI
import Combine
import AppKit
import AexusCore

/// Authentic macOS Apple Notes Gallery View with Pinned & Date-grouped paper cards,
/// thumbnails / miniature rich-document previews / lock shields, multi-select, and context menus.
public struct NotesGalleryView: View {
    public let appState: AppState
    public let notes: [NoteRowModel]
    public let previewNotesById: [UUID: Note]?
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

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var cachedSections: [GallerySection]
    private let previewInputGeneration: UUID

    private let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 175, maximum: 235), spacing: 16, alignment: .top)
    ]

    public init(
        appState: AppState,
        notes: [NoteRowModel],
        previewNotesById: [UUID: Note]? = nil,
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
        self.appState = appState
        self.notes = notes
        self.previewNotesById = previewNotesById
        // A fresh input may carry a different raw body with identical metadata.
        self.previewInputGeneration = UUID()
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
        self._cachedSections = State(initialValue: Self.buildSections(from: notes, groupByDate: groupByDate, isEnglish: L10n.isEnglish))
    }

    private var cacheSignature: GalleryCacheSignature {
        GalleryCacheSignature(
            groupByDate: groupByDate,
            isEnglish: l10n.isEnglish,
            notes: notes
        )
    }

    public var body: some View {
        let _ = l10n.language
        let isEnglish = l10n.isEnglish
        Group {
            if notes.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        let sections = cachedSections
                        let orderedIds = sections.flatMap { $0.notes.map(\.id) }

                        ForEach(sections) { section in
                            VStack(alignment: .leading, spacing: 12) {
                                if !section.title.isEmpty {
                                    sectionHeader(section)
                                }

                                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 18) {
                                    ForEach(section.notes) { note in
                                        let isSelected = selectedNoteId == note.id || selectedNoteIds.contains(note.id)
                                        let accessibleAccent = appState.sidebarStore.accessibleAccentColor
                                        GalleryVisibleNoteCard(
                                            note: note,
                                            previewNote: previewNotesById?[note.id],
                                            previewInputGeneration: previewInputGeneration,
                                            previewSourcesArePrepared: previewNotesById != nil,
                                            folder: foldersById[note.folderId],
                                            attachmentStore: attachmentStore,
                                            accentColor: accentColor,
                                            accessibleAccentColor: accessibleAccent,
                                            isSelected: isSelected,
                                            isEnglish: isEnglish
                                        )
                                        .aexusPointingHand()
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
                    .padding(.horizontal, 18)
                    .padding(.vertical, 18)
                }
                .background(AppleNotesTheme.notesListBackground)
            }
        }
        .onChange(of: cacheSignature) { _, _ in
            cachedSections = Self.buildSections(from: notes, groupByDate: groupByDate, isEnglish: l10n.isEnglish)
        }
    }

    // MARK: - Subviews

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.11))
                    .frame(width: 64, height: 64)
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(accentColor)
            }
            Text(L10n.t("当前视图暂无笔记", "No Notes in This View"))
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(AppleNotesTheme.primaryText)
            Text(L10n.t("新建一篇笔记或选择其他文件夹，即可在此浏览纸质卡片预览。", "Create a new note or choose another folder to browse rich paper cards here."))
                .font(.system(size: 12.5))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 290)
            HStack(spacing: 5) {
                AexusKbdBadge("⌘N")
                Text(L10n.t("新建笔记", "to create a note"))
                    .font(.system(size: 11))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.notesListBackground)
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
                .foregroundStyle(AppleNotesTheme.secondaryText)
            Text("\(section.notes.count)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 1.5)
                .background(AexusTokens.subtleControlFill, in: Capsule())
            Spacer()
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private func noteContextMenu(for note: NoteRowModel) -> some View {
        if note.isDeleted {
            Button {
                onRestore(note.id)
            } label: {
                Label(L10n.t("恢复笔记", "Restore Note"), systemImage: "arrow.uturn.backward")
            }

            Divider()

            Button(role: .destructive) {
                onDelete(note.id)
            } label: {
                Label(L10n.t("永久删除", "Delete Permanently"), systemImage: "trash")
            }
        } else {
            Button {
                onOpenInNewWindow(note.id)
            } label: {
                Label(L10n.t("在新窗口中打开", "Open in New Window"), systemImage: "macwindow.badge.plus")
            }

            Divider()

            Button {
                onTogglePin(note.id)
            } label: {
                Label(
                    note.isPinned ? L10n.t("取消置顶", "Unpin Note") : L10n.t("置顶笔记", "Pin Note"),
                    systemImage: note.isPinned ? "pin.slash" : "pin"
                )
            }

            Button {
                onToggleLock(note.id)
            } label: {
                Label(
                    note.isLocked ? L10n.t("移除锁定", "Remove Lock") : L10n.t("锁定笔记", "Lock Note"),
                    systemImage: note.isLocked ? "lock.open" : "lock"
                )
            }

            Button {
                onDuplicate(note.id)
            } label: {
                Label(L10n.t("创建副本", "Duplicate Note"), systemImage: "plus.square.on.square")
            }
            .disabled(note.isLocked)

            Divider()

            Button(role: .destructive) {
                onDelete(note.id)
            } label: {
                Label(L10n.t("删除", "Delete"), systemImage: "trash")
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

    private static func buildSections(from notes: [NoteRowModel], groupByDate: Bool, isEnglish: Bool) -> [GallerySection] {
        var result: [GallerySection] = []
        let pinned = notes.filter { $0.isPinned && !$0.isDeleted }
        let unpinned = notes.filter { !$0.isPinned || $0.isDeleted }

        if !pinned.isEmpty {
            result.append(GallerySection(id: "pinned", title: isEnglish ? "Pinned" : "置顶", isPinned: true, notes: pinned))
        }

        guard !unpinned.isEmpty else { return result }

        if !groupByDate {
            let allDeleted = unpinned.allSatisfy(\.isDeleted)
            let title: String
            if pinned.isEmpty {
                title = allDeleted ? (isEnglish ? "Deleted Notes" : "已删除笔记") : ""
            } else {
                title = isEnglish ? "Notes" : "笔记"
            }
            result.append(GallerySection(id: "all", title: title, isPinned: false, notes: unpinned))
            return result
        }

        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday
        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: startOfToday) ?? startOfToday
        let currentYear = calendar.component(.year, from: now)

        var bucketsByKey: [String: (title: String, sortRank: Int, dateKey: Date, notes: [NoteRowModel])] = [:]

        for note in unpinned {
            let date = note.isDeleted ? (note.deletedAt ?? note.updatedAt) : note.updatedAt
            let key: String
            let title: String
            let rank: Int

            if calendar.isDateInToday(date) {
                key = "today"
                title = isEnglish ? "Today" : "今天"
                rank = 0
            } else if calendar.isDateInYesterday(date) {
                key = "yesterday"
                title = isEnglish ? "Yesterday" : "昨天"
                rank = 1
            } else if date >= sevenDaysAgo {
                key = "prev7"
                title = isEnglish ? "Previous 7 Days" : "过去 7 天"
                rank = 2
            } else if date >= thirtyDaysAgo {
                key = "prev30"
                title = isEnglish ? "Previous 30 Days" : "过去 30 天"
                rank = 3
            } else {
                let comps = calendar.dateComponents([.year, .month], from: date)
                let year = comps.year ?? currentYear
                let month = comps.month ?? 1
                if year == currentYear {
                    key = "ym-\(year)-\(month)"
                    title = GalleryDateHelpers.monthFormatter(isEnglish: isEnglish).string(from: date)
                    rank = 4
                } else {
                    key = "y-\(year)"
                    title = isEnglish ? "\(year)" : "\(year)年"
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

private struct GalleryCacheSignature: Equatable {
    let groupByDate: Bool
    let isEnglish: Bool
    let notes: [NoteRowModel]
}

// MARK: - Private Models & Card View

private struct GallerySection: Identifiable {
    let id: String
    let title: String
    let isPinned: Bool
    let notes: [NoteRowModel]
}

private enum GalleryDateHelpers {
    private static let zhMonthFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh-Hans")
        df.dateFormat = "M月"
        return df
    }()

    private static let enMonthFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en")
        df.dateFormat = "MMMM"
        return df
    }()

    private static let zhTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh-Hans")
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    private static let enTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en")
        df.timeStyle = .short
        df.dateStyle = .none
        return df
    }()

    private static let zhShortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh-Hans")
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    private static let enShortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en")
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    static func monthFormatter(isEnglish: Bool) -> DateFormatter {
        isEnglish ? enMonthFormatter : zhMonthFormatter
    }

    static func formattedCardDate(_ date: Date, isEnglish: Bool) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return (isEnglish ? enTimeFormatter : zhTimeFormatter).string(from: date)
        } else if cal.isDateInYesterday(date) {
            return isEnglish ? "Yesterday" : "昨天"
        } else {
            return (isEnglish ? enShortDateFormatter : zhShortDateFormatter).string(from: date)
        }
    }
}

private struct GalleryPreviewTaskKey: Equatable, Sendable {
    let noteId: UUID
    let inputGeneration: UUID
    let title: String
    let isLocked: Bool
    let sourcesArePrepared: Bool
}

private struct GalleryPreparedPreview: Sendable {
    let request: GalleryPreviewTaskKey
    let lines: [MiniPreviewLine]
}

private enum GalleryPreviewLoadState {
    case pending(GalleryPreparedPreview?)
    case ready(GalleryPreparedPreview)
    case absent

    var preview: GalleryPreparedPreview? {
        switch self {
        case .ready(let preview):
            return preview
        case .pending(let previous):
            return previous
        case .absent:
            return nil
        }
    }
}

private struct GalleryVisibleNoteCard: View {
    let note: NoteRowModel
    let previewNote: Note?
    let previewInputGeneration: UUID
    let previewSourcesArePrepared: Bool
    let folder: Folder?
    let attachmentStore: AttachmentStore
    let accentColor: Color
    let accessibleAccentColor: Color
    let isSelected: Bool
    let isEnglish: Bool

    @State private var previewState: GalleryPreviewLoadState = .pending(nil)
    @State private var activeRequest: GalleryPreviewTaskKey?
    @State private var activeRequestToken: UUID?

    init(
        note: NoteRowModel,
        previewNote: Note?,
        previewInputGeneration: UUID,
        previewSourcesArePrepared: Bool,
        folder: Folder?,
        attachmentStore: AttachmentStore,
        accentColor: Color,
        accessibleAccentColor: Color,
        isSelected: Bool,
        isEnglish: Bool
    ) {
        self.note = note
        self.previewNote = previewNote
        self.previewInputGeneration = previewInputGeneration
        self.previewSourcesArePrepared = previewSourcesArePrepared
        self.folder = folder
        self.attachmentStore = attachmentStore
        self.accentColor = accentColor
        self.accessibleAccentColor = accessibleAccentColor
        self.isSelected = isSelected
        self.isEnglish = isEnglish
    }

    private var currentPreview: GalleryPreparedPreview? {
        guard let preview = previewState.preview, preview.request.noteId == note.id else { return nil }
        if previewSourcesArePrepared {
            guard let source = previewNote, source.id == note.id, !source.isLocked else { return nil }
        }
        return preview
    }

    var body: some View {
        let request = GalleryPreviewTaskKey(
            noteId: note.id,
            inputGeneration: previewInputGeneration,
            title: previewNote?.title ?? "",
            isLocked: note.isLocked,
            sourcesArePrepared: previewSourcesArePrepared
        )
        GalleryNoteCard(
            note: note,
            folder: folder,
            attachmentStore: attachmentStore,
            accentColor: accentColor,
            accessibleAccentColor: accessibleAccentColor,
            isSelected: isSelected,
            isEnglish: isEnglish,
            precomputedLines: currentPreview?.lines
        )
        .equatable()
        .onChange(of: request) { _, next in
            if activeRequest != next {
                activeRequest = next
                activeRequestToken = nil
            }
        }
        .task(id: request) {
            await loadPreview(request)
        }
        .onDisappear {
            activeRequest = nil
            activeRequestToken = nil
            previewState = .pending(nil)
        }
    }

    @MainActor
    private func isCurrent(_ request: GalleryPreviewTaskKey, token: UUID) -> Bool {
        activeRequest == request && activeRequestToken == token
    }

    @MainActor
    private func loadPreview(_ request: GalleryPreviewTaskKey) async {
        guard !Task.isCancelled else { return }
        let token = UUID()
        activeRequest = request
        activeRequestToken = token
        guard !request.isLocked else {
            previewState = .pending(nil)
            return
        }
        let previous = currentPreview
        guard request.sourcesArePrepared else {
            previewState = .pending(previous)
            return
        }
        guard let source = previewNote, source.id == request.noteId, !source.isLocked else {
            previewState = .absent
            return
        }
        if let previous, previous.request == request {
            previewState = .ready(previous)
            return
        }
        previewState = .pending(previous)

        let normalizedTitle = source.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let worker = Task.detached(priority: .utility) {
            Self.extractPreviewLines(for: source, normalizedTitle: normalizedTitle)
        }
        let lines = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, isCurrent(request, token: token), let lines else { return }
        previewState = .ready(GalleryPreparedPreview(request: request, lines: lines))
    }

    private nonisolated static func extractPreviewLines(for note: Note, normalizedTitle: String) -> [MiniPreviewLine]? {
        guard !Task.isCancelled else { return nil }
        var lines: [MiniPreviewLine] = []
        var skippedTitle = false

        for segment in note.document.segments {
            guard !Task.isCancelled else { return nil }
            switch segment {
            case .richText(_, let paragraphs):
                for paragraph in paragraphs {
                    guard !Task.isCancelled else { return nil }
                    let rawText = paragraph.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !rawText.isEmpty else { continue }
                    if !skippedTitle && (paragraph.style == .title || rawText.lowercased() == normalizedTitle) {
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
                    let text = kind == .code ? rawText : LaTeXDisplayFormatter.formatForDisplay(rawText)
                    lines.append(MiniPreviewLine(text: text, kind: kind))
                    if lines.count >= 7 {
                        return lines
                    }
                }
            case .latex(_, let expression):
                let rawExpr = expression.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawExpr.isEmpty else { continue }
                let formatted = LaTeXDisplayFormatter.formatForDisplay(rawExpr)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !formatted.isEmpty else { continue }
                if !skippedTitle && (rawExpr.lowercased() == normalizedTitle || formatted.lowercased() == normalizedTitle) {
                    skippedTitle = true
                    continue
                }
                lines.append(MiniPreviewLine(text: formatted, kind: .body))
                if lines.count >= 7 {
                    return lines
                }
            default:
                continue
            }
        }
        return lines
    }
}

private struct GalleryNoteCard: View, Equatable {
    let note: NoteRowModel
    let folder: Folder?
    let attachmentStore: AttachmentStore
    let accentColor: Color
    let accessibleAccentColor: Color
    let isSelected: Bool
    let isEnglish: Bool
    let precomputedLines: [MiniPreviewLine]?

    @State private var isHovered: Bool = false
    @State private var thumbnailImage: NSImage?
    @State private var thumbnailRevision: UInt64 = 0
    @Environment(\.colorScheme) private var colorScheme

    static func == (lhs: GalleryNoteCard, rhs: GalleryNoteCard) -> Bool {
        lhs.note.id == rhs.note.id
            && lhs.note.updatedAt == rhs.note.updatedAt
            && lhs.note.deletedAt == rhs.note.deletedAt
            && lhs.note.title == rhs.note.title
            && lhs.note.snippet == rhs.note.snippet
            && lhs.note.isPinned == rhs.note.isPinned
            && lhs.note.isLocked == rhs.note.isLocked
            && lhs.note.isDeleted == rhs.note.isDeleted
            && lhs.note.hasChecklist == rhs.note.hasChecklist
            && lhs.note.hasTables == rhs.note.hasTables
            && lhs.note.hasSketches == rhs.note.hasSketches
            && lhs.note.hasMath == rhs.note.hasMath
            && lhs.note.hasAttachments == rhs.note.hasAttachments
            && lhs.note.thumbnailAttachmentId == rhs.note.thumbnailAttachmentId
            && lhs.note.tags == rhs.note.tags
            && lhs.folder?.id == rhs.folder?.id
            && lhs.folder?.name == rhs.folder?.name
            && lhs.folder?.icon == rhs.folder?.icon
            && lhs.isSelected == rhs.isSelected
            && lhs.isEnglish == rhs.isEnglish
            && lhs.accentColor == rhs.accentColor
            && lhs.accessibleAccentColor == rhs.accessibleAccentColor
            && lhs.precomputedLines == rhs.precomputedLines
    }

    var body: some View {
        let request = ThumbnailTaskKey(
            noteId: note.id, thumbId: note.thumbnailAttachmentId, isLocked: note.isLocked, revision: thumbnailRevision
        )
        VStack(alignment: .leading, spacing: 8) {
            // Paper preview frame
            ZStack(alignment: .bottomTrailing) {
                paperSurface
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                            .strokeBorder(borderColor, lineWidth: isSelected ? 2.0 : (isHovered ? 1.15 : 0.85))
                    )
                    .shadow(
                        color: shadowColor,
                        radius: isSelected ? 8 : (isHovered ? 5 : 2.5),
                        x: 0,
                        y: isSelected ? 3 : (isHovered ? 2 : 1)
                    )

                if !note.isLocked {
                    featureBadges
                        .padding(7)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous))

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
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(GalleryDateHelpers.formattedCardDate(note.isDeleted ? (note.deletedAt ?? note.updatedAt) : note.updatedAt, isEnglish: isEnglish))
                        .font(.system(size: 11))
                        .foregroundStyle(AppleNotesTheme.secondaryText)

                    if let folder {
                        HStack(spacing: 3) {
                            Image(systemName: folder.icon.isEmpty ? "folder" : folder.icon)
                                .font(.system(size: 9.5))
                            Text(folder.name)
                                .font(.system(size: 11))
                                .lineLimit(1)
                        }
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }

                    Spacer(minLength: 0)

                    if !note.isLocked, let firstTag = note.tags.first {
                        Text("#\(firstTag)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(colorScheme == .dark ? accentColor : accessibleAccentColor)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 3)
        }
        .animation(AexusMotion.microHover, value: isHovered)
        .animation(AexusMotion.snappySpring, value: isSelected)
        .onHover { isHovered = $0 }
        .onReceive(NotificationCenter.default.publisher(
            for: AexusRenderCache.didInvalidateNotification, object: AexusRenderCache.shared
        )) { notification in
            guard let invalidation = notification.userInfo?[AexusRenderCache.invalidationUserInfoKey] as? AexusRenderCache.Invalidation,
                  invalidationAffectsThumbnail(invalidation) else { return }
            thumbnailRevision &+= 1
        }
        .task(id: request) {
            await loadThumbnailIfNeeded(request)
        }
    }

    private var displayTitle: String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty
            ? (isEnglish ? "New Note" : "新建笔记")
            : LaTeXDisplayFormatter.formatForDisplay(trimmed)
    }

    private var displaySnippet: String {
        LaTeXDisplayFormatter.formatForDisplay(note.snippet)
    }

    private var borderColor: Color {
        if isSelected {
            return accentColor
        }
        if isHovered {
            return accentColor.opacity(0.45)
        }
        return AexusTokens.hairline
    }

    private var shadowColor: Color {
        if isSelected {
            return accentColor.opacity(colorScheme == .dark ? 0.32 : 0.24)
        }
        if isHovered {
            return Color.black.opacity(colorScheme == .dark ? 0.34 : 0.09)
        }
        return Color.black.opacity(colorScheme == .dark ? 0.22 : 0.045)
    }

    @ViewBuilder
    private var paperSurface: some View {
        if note.isLocked {
            lockedCardPreview
        } else if let thumbnailImage {
            ZStack(alignment: .bottom) {
                Color.clear
                    .overlay {
                        Image(nsImage: thumbnailImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                    .clipped()

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.32)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .frame(height: 36)
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipped()
            .background(AexusTokens.elevatedCard)
        } else {
            miniDocumentPreview
        }
    }

    private var lockedCardPreview: some View {
        ZStack {
            AexusTokens.elevatedCard
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.14))
                        .frame(width: 48, height: 48)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(accentColor)
                }
                Text(isEnglish ? "Locked Note" : "已锁定笔记")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
        }
    }

    private var miniDocumentPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(displayTitle)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)

            if let precomputedLines {
                if precomputedLines.isEmpty {
                    let snippet = displaySnippet
                    if !snippet.isEmpty {
                        Text(snippet)
                            .font(.system(size: 8.5))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .lineLimit(7)
                    } else {
                        Text(isEnglish ? "No additional text" : "无其他文本")
                            .font(.system(size: 8.5))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                            .italic()
                    }
                } else {
                    ForEach(Array(precomputedLines.prefix(7).enumerated()), id: \.offset) { _, line in
                        miniLineView(line)
                    }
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
        .background(AexusTokens.elevatedCard)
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
            .foregroundStyle(thumbnailImage != nil ? Color.white : AppleNotesTheme.secondaryText)
            .padding(4.5)
            .background(
                (thumbnailImage != nil ? Color.black.opacity(0.45) : AexusTokens.subtleControlFill),
                in: Circle()
            )
    }

    private func invalidationAffectsThumbnail(_ invalidation: AexusRenderCache.Invalidation) -> Bool {
        guard !note.isLocked, let thumbId = note.thumbnailAttachmentId else { return false }
        let noteDir = attachmentStore.directoryURL(for: note.id).standardizedFileURL
        switch invalidation {
        case .file(let path):
            let changedURL = URL(fileURLWithPath: path).standardizedFileURL
            return changedURL.deletingLastPathComponent().path == noteDir.path
                && changedURL.lastPathComponent.hasPrefix(thumbId.uuidString)
        case .directory, .all:
            return invalidation.affects(noteDir)
        }
    }

    @MainActor
    private func loadThumbnailIfNeeded(_ request: ThumbnailTaskKey) async {
        guard !Task.isCancelled, thumbnailRevision == request.revision else { return }
        guard !request.isLocked, let thumbId = request.thumbId else {
            thumbnailImage = nil
            return
        }
        let noteDir = attachmentStore.directoryURL(for: request.noteId)
        let prefix = thumbId.uuidString
        let worker = Task.detached(priority: .utility) { () -> NSImage? in
            guard !Task.isCancelled, let files = try? FileManager.default.contentsOfDirectory(
                at: noteDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                return nil
            }
            guard !Task.isCancelled, let match = files.first(where: { $0.lastPathComponent.hasPrefix(prefix) }) else {
                return nil
            }
            if let thumbnail = AexusRenderCache.shared.thumbnail(for: match, maxPixelSize: 480) {
                return thumbnail
            }
            guard !Task.isCancelled else { return nil }
            return NSImage(contentsOf: match)
        }
        let loaded = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }

        guard !Task.isCancelled, thumbnailRevision == request.revision else { return }
        thumbnailImage = loaded
    }
}

private struct ThumbnailTaskKey: Equatable {
    let noteId: UUID
    let thumbId: UUID?
    let isLocked: Bool
    let revision: UInt64
}

private struct MiniPreviewLine: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case heading
        case checklist(checked: Bool)
        case bullet
        case code
        case body
    }
    let text: String
    let kind: Kind
}
