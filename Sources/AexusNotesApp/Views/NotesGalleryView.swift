import SwiftUI
import Combine
import AppKit
import AexusCore

public struct NotesGalleryView: View {
    public let appState: AppState; public let notes: [NoteRowModel]; public let previewNotesById: [UUID: Note]?
    @Binding public var selectedNoteId: UUID?; @Binding public var selectedNoteIds: Set<UUID>
    public let foldersById: [UUID: Folder]; public let attachmentStore: AttachmentStore
    public let groupByDate: Bool; public let accentColor: Color
    public let onSelectNote: (UUID) -> Void; public let onOpenNoteInEditor: ((UUID) -> Void)?
    public let onOpenInNewWindow: (UUID) -> Void; public let onTogglePin: (UUID) -> Void
    public let onToggleLock: (UUID) -> Void; public let onDuplicate: (UUID) -> Void
    public let onDelete: (UUID) -> Void; public let onRestore: (UUID) -> Void

    @State private var cachedSections: [GallerySection]
    @State private var previewInputGeneration = UUID()
    private let gridColumns = [GridItem(.adaptive(minimum: 175, maximum: 235), spacing: 16, alignment: .top)]

    public init(
        appState: AppState, notes: [NoteRowModel], previewNotesById: [UUID: Note]? = nil,
        selectedNoteId: Binding<UUID?>, selectedNoteIds: Binding<Set<UUID>>,
        foldersById: [UUID: Folder], attachmentStore: AttachmentStore, groupByDate: Bool, accentColor: Color,
        onSelectNote: @escaping (UUID) -> Void, onOpenNoteInEditor: ((UUID) -> Void)? = nil,
        onOpenInNewWindow: @escaping (UUID) -> Void, onTogglePin: @escaping (UUID) -> Void,
        onToggleLock: @escaping (UUID) -> Void, onDuplicate: @escaping (UUID) -> Void,
        onDelete: @escaping (UUID) -> Void, onRestore: @escaping (UUID) -> Void
    ) {
        self.appState = appState; self.notes = notes; self.previewNotesById = previewNotesById
        self._selectedNoteId = selectedNoteId; self._selectedNoteIds = selectedNoteIds
        self.foldersById = foldersById; self.attachmentStore = attachmentStore
        self.groupByDate = groupByDate; self.accentColor = accentColor
        self.onSelectNote = onSelectNote; self.onOpenNoteInEditor = onOpenNoteInEditor
        self.onOpenInNewWindow = onOpenInNewWindow; self.onTogglePin = onTogglePin
        self.onToggleLock = onToggleLock; self.onDuplicate = onDuplicate
        self.onDelete = onDelete; self.onRestore = onRestore
        self._cachedSections = State(initialValue: Self.buildSections(from: notes, groupByDate: groupByDate, isEnglish: L10n.isEnglish))
    }

    private var cacheSignature: GalleryCacheSignature { GalleryCacheSignature(groupByDate: groupByDate, isEnglish: AexusLocalization.shared.isEnglish, notes: notes) }

    public var body: some View {
        let isEnglish = AexusLocalization.shared.isEnglish
        Group {
            if notes.isEmpty {
                VStack(spacing: 14) {
                    ZStack { Circle().fill(accentColor.opacity(0.11)).frame(width: 64, height: 64); Image(systemName: "square.grid.2x2").font(.system(size: 26, weight: .light)).foregroundStyle(accentColor) }
                    Text(L10n.t("当前视图暂无笔记", "No Notes in This View")).font(.system(size: 16, weight: .semibold, design: .rounded)).foregroundStyle(AppleNotesTheme.primaryText)
                    Text(L10n.t("新建一篇笔记或选择其他文件夹，即可在此浏览纸质卡片预览。", "Create a new note or choose another folder to browse rich paper cards here.")).font(.system(size: 12.5)).foregroundStyle(AppleNotesTheme.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 290)
                    HStack(spacing: 5) { AexusKbdBadge("⌘N"); Text(L10n.t("新建笔记", "to create a note")).font(.system(size: 11)).foregroundStyle(AppleNotesTheme.tertiaryText) }.padding(.top, 2)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(AppleNotesTheme.notesListBackground)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        let orderedIds = cachedSections.flatMap { $0.notes.map(\.id) }
                        let accessibleAccent = appState.sidebarStore.accessibleAccentColor
                        ForEach(cachedSections) { section in
                            VStack(alignment: .leading, spacing: 12) {
                                if !section.title.isEmpty {
                                    HStack(spacing: 6) {
                                        if section.isPinned { Image(systemName: "pin.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(accentColor) }
                                        Text(section.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppleNotesTheme.secondaryText)
                                        Text("\(section.notes.count)").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(AppleNotesTheme.tertiaryText)
                                            .padding(.horizontal, 6.5).padding(.vertical, 1.5).background(AexusTokens.subtleControlFill, in: Capsule())
                                        Spacer()
                                    }.padding(.bottom, 2)
                                }
                                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 18) {
                                    ForEach(section.notes) { note in
                                        GalleryNoteCard(
                                            note: note, previewNote: previewNotesById?[note.id],
                                            previewGen: previewInputGeneration, prepared: previewNotesById != nil,
                                            folder: foldersById[note.folderId], attachmentStore: attachmentStore,
                                            accentColor: accentColor, accessibleAccentColor: accessibleAccent,
                                            isSelected: selectedNoteId == note.id || selectedNoteIds.contains(note.id),
                                            isEnglish: isEnglish
                                        )
                                        .aexusPointingHand()
                                        .onTapGesture {
                                            if NSApp.currentEvent?.clickCount == 2 {
                                                selectedNoteId = note.id; selectedNoteIds = [note.id]; onSelectNote(note.id); onOpenNoteInEditor?(note.id)
                                            } else { handleSelection(for: note.id, in: orderedIds) }
                                        }
                                        .contextMenu { noteContextMenu(for: note) }
                                    }
                                }
                            }
                        }
                    }.padding(18)
                }.background(AppleNotesTheme.notesListBackground)
            }
        }
        .onChange(of: cacheSignature) { _, _ in
            cachedSections = Self.buildSections(from: notes, groupByDate: groupByDate, isEnglish: AexusLocalization.shared.isEnglish)
        }
    }

    @ViewBuilder
    private func noteContextMenu(for note: NoteRowModel) -> some View {
        if note.isDeleted {
            Button { onRestore(note.id) } label: { Label(L10n.t("恢复笔记", "Restore Note"), systemImage: "arrow.uturn.backward") }
            Divider()
            Button(role: .destructive) { onDelete(note.id) } label: { Label(L10n.t("永久删除", "Delete Permanently"), systemImage: "trash") }
        } else {
            Button { onOpenInNewWindow(note.id) } label: { Label(L10n.t("在新窗口中打开", "Open in New Window"), systemImage: "macwindow.badge.plus") }
            Divider()
            Button { onTogglePin(note.id) } label: { Label(note.isPinned ? L10n.t("取消置顶", "Unpin Note") : L10n.t("置顶笔记", "Pin Note"), systemImage: note.isPinned ? "pin.slash" : "pin") }
            Button { onToggleLock(note.id) } label: { Label(note.isLocked ? L10n.t("移除锁定", "Remove Lock") : L10n.t("锁定笔记", "Lock Note"), systemImage: note.isLocked ? "lock.open" : "lock") }
            Button { onDuplicate(note.id) } label: { Label(L10n.t("创建副本", "Duplicate Note"), systemImage: "plus.square.on.square") }.disabled(note.isLocked)
            Divider()
            Button(role: .destructive) { onDelete(note.id) } label: { Label(L10n.t("删除", "Delete"), systemImage: "trash") }
        }
    }

    private func handleSelection(for noteId: UUID, in orderedIds: [UUID]) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        let mods = NSApp.currentEvent?.modifierFlags ?? []
        if mods.contains(.command) {
            if selectedNoteIds.contains(noteId) {
                selectedNoteIds.remove(noteId)
                if selectedNoteId == noteId { selectedNoteId = selectedNoteIds.first; if let next = selectedNoteId { onSelectNote(next) } }
            } else { selectedNoteIds.insert(noteId); selectedNoteId = noteId; onSelectNote(noteId) }
        } else if mods.contains(.shift), let a = selectedNoteId.flatMap({ orderedIds.firstIndex(of: $0) }), let t = orderedIds.firstIndex(of: noteId) {
            selectedNoteIds = Set(orderedIds[min(a, t)...max(a, t)]); selectedNoteId = noteId; onSelectNote(noteId)
        } else { selectedNoteId = noteId; selectedNoteIds = [noteId]; onSelectNote(noteId) }
    }

    private static func buildSections(from notes: [NoteRowModel], groupByDate: Bool, isEnglish: Bool) -> [GallerySection] {
        var res: [GallerySection] = []
        let pinned = notes.filter { $0.isPinned && !$0.isDeleted }, unpinned = notes.filter { !$0.isPinned || $0.isDeleted }
        if !pinned.isEmpty { res.append(GallerySection(id: "pinned", title: isEnglish ? "Pinned" : "置顶", isPinned: true, notes: pinned)) }
        guard !unpinned.isEmpty else { return res }
        if !groupByDate {
            let title = pinned.isEmpty ? (unpinned.allSatisfy(\.isDeleted) ? (isEnglish ? "Deleted Notes" : "已删除笔记") : "") : (isEnglish ? "Notes" : "笔记")
            return res + [GallerySection(id: "all", title: title, isPinned: false, notes: unpinned)]
        }
        let cal = Calendar.current, now = Date(), today = cal.startOfDay(for: now)
        let prev7 = cal.date(byAdding: .day, value: -7, to: today) ?? today
        let prev30 = cal.date(byAdding: .day, value: -30, to: today) ?? today
        let curYear = cal.component(.year, from: now)
        var buckets: [String: (title: String, rank: Int, date: Date, notes: [NoteRowModel])] = [:]
        for n in unpinned {
            let d = n.isDeleted ? (n.deletedAt ?? n.updatedAt) : n.updatedAt
            let (k, t, r): (String, String, Int)
            if cal.isDateInToday(d) { (k, t, r) = ("today", isEnglish ? "Today" : "今天", 0) }
            else if cal.isDateInYesterday(d) { (k, t, r) = ("yesterday", isEnglish ? "Yesterday" : "昨天", 1) }
            else if d >= prev7 { (k, t, r) = ("prev7", isEnglish ? "Previous 7 Days" : "过去 7 天", 2) }
            else if d >= prev30 { (k, t, r) = ("prev30", isEnglish ? "Previous 30 Days" : "过去 30 天", 3) }
            else {
                let c = cal.dateComponents([.year, .month], from: d); let y = c.year ?? curYear, m = c.month ?? 1
                (k, t, r) = y == curYear ? ("ym-\(y)-\(m)", GalleryDateFmt.month(d, en: isEnglish), 4) : ("y-\(y)", isEnglish ? "\(y)" : "\(y)年", 5)
            }
            if var b = buckets[k] { b.notes.append(n); if d > b.date { b.date = d }; buckets[k] = b }
            else { buckets[k] = (t, r, d, [n]) }
        }
        return res + buckets.sorted { $0.value.rank != $1.value.rank ? $0.value.rank < $1.value.rank : $0.value.date > $1.value.date }
            .map { GallerySection(id: $0.key, title: $0.value.title, isPinned: false, notes: $0.value.notes) }
    }
}

private struct GalleryCacheSignature: Equatable { let groupByDate: Bool; let isEnglish: Bool; let notes: [NoteRowModel] }
private struct GallerySection: Identifiable { let id: String; let title: String; let isPinned: Bool; let notes: [NoteRowModel] }
private struct GalleryPreviewKey: Equatable, Sendable { let noteId: UUID; let gen: UUID; let title: String; let isLocked: Bool; let prepared: Bool }
private struct ThumbnailKey: Equatable { let noteId: UUID; let thumbId: UUID?; let isLocked: Bool; let rev: UInt64 }
private struct MiniPreviewLine: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case heading, checklist(checked: Bool), bullet, code, body }
    let text: String; let kind: Kind
}

private enum GalleryDateFmt {
    private static func mk(_ loc: String, fmt: String? = nil, d: DateFormatter.Style = .none, t: DateFormatter.Style = .none) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: loc); if let fmt { f.dateFormat = fmt } else { f.dateStyle = d; f.timeStyle = t }; return f
    }
    private static let zhM = mk("zh-Hans", fmt: "M月"), enM = mk("en", fmt: "MMMM")
    private static let zhT = mk("zh-Hans", t: .short), enT = mk("en", t: .short)
    private static let zhD = mk("zh-Hans", d: .short), enD = mk("en", d: .short)
    static func month(_ d: Date, en: Bool) -> String { (en ? enM : zhM).string(from: d) }
    static func cardDate(_ d: Date, en: Bool) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return (en ? enT : zhT).string(from: d) }
        if cal.isDateInYesterday(d) { return en ? "Yesterday" : "昨天" }
        return (en ? enD : zhD).string(from: d)
    }
}

private struct GalleryNoteCard: View {
    let note: NoteRowModel; let previewNote: Note?; let previewGen: UUID; let prepared: Bool
    let folder: Folder?; let attachmentStore: AttachmentStore
    let accentColor: Color; let accessibleAccentColor: Color; let isSelected: Bool; let isEnglish: Bool

    @State private var isHovered = false
    @State private var thumbnailImage: NSImage?
    @State private var thumbnailRevision: UInt64 = 0
    @State private var preview: (key: GalleryPreviewKey, lines: [MiniPreviewLine])?
    @Environment(\.colorScheme) private var colorScheme

    private var displayTitle: String {
        let t = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? (isEnglish ? "New Note" : "新建笔记") : LaTeXDisplayFormatter.formatForDisplay(t)
    }

    private var precomputedLines: [MiniPreviewLine]? {
        guard let p = preview, p.key.noteId == note.id else { return nil }
        if prepared { guard let s = previewNote, s.id == note.id, !s.isLocked else { return nil } }
        return p.lines
    }

    var body: some View {
        let tReq = ThumbnailKey(noteId: note.id, thumbId: note.thumbnailAttachmentId, isLocked: note.isLocked, rev: thumbnailRevision)
        let pKey = GalleryPreviewKey(noteId: note.id, gen: previewGen, title: previewNote?.title ?? "", isLocked: note.isLocked, prepared: prepared)
        let shape = RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)

        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                paperSurface.frame(maxWidth: .infinity).frame(height: 150).clipShape(shape)
                    .overlay(shape.strokeBorder(isSelected ? accentColor : (isHovered ? accentColor.opacity(0.45) : AexusTokens.hairline), lineWidth: isSelected ? 2 : (isHovered ? 1.15 : 0.85)))
                    .shadow(color: isSelected ? accentColor.opacity(colorScheme == .dark ? 0.32 : 0.24) : Color.black.opacity(colorScheme == .dark ? (isHovered ? 0.34 : 0.22) : (isHovered ? 0.09 : 0.045)),
                            radius: isSelected ? 8 : (isHovered ? 5 : 2.5), y: isSelected ? 3 : (isHovered ? 2 : 1))
                if !note.isLocked {
                    HStack(spacing: 4) {
                        if note.hasChecklist { badge("checklist") }
                        if note.hasTables { badge("tablecells") }
                        if note.hasSketches { badge("scribble.variable") }
                        if note.hasMath { badge("function") }
                        if note.hasAttachments && thumbnailImage == nil { badge("paperclip") }
                    }.padding(7)
                }
            }.contentShape(shape)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if note.isPinned && !note.isDeleted { Image(systemName: "pin.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(accentColor) }
                    if note.isLocked { Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary) }
                    Text(displayTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(GalleryDateFmt.cardDate(note.isDeleted ? (note.deletedAt ?? note.updatedAt) : note.updatedAt, en: isEnglish))
                        .font(.system(size: 11)).foregroundStyle(AppleNotesTheme.secondaryText)
                    if let folder {
                        HStack(spacing: 3) {
                            Image(systemName: folder.icon.isEmpty ? "folder" : folder.icon).font(.system(size: 9.5))
                            Text(folder.name).font(.system(size: 11)).lineLimit(1)
                        }.foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    Spacer(minLength: 0)
                    if !note.isLocked, let tag = note.tags.first {
                        Text("#\(tag)").font(.system(size: 10, weight: .medium)).foregroundStyle(colorScheme == .dark ? accentColor : accessibleAccentColor).lineLimit(1)
                    }
                }
            }.padding(.horizontal, 3)
        }
        .onHover { isHovered = $0 }
        .onReceive(NotificationCenter.default.publisher(for: AexusRenderCache.didInvalidateNotification, object: AexusRenderCache.shared)) { n in
            guard let inv = n.userInfo?[AexusRenderCache.invalidationUserInfoKey] as? AexusRenderCache.Invalidation,
                  !note.isLocked, let tid = note.thumbnailAttachmentId else { return }
            let dir = attachmentStore.directoryURL(for: note.id).standardizedFileURL
            let hit: Bool
            switch inv {
            case .file(let p):
                let u = URL(fileURLWithPath: p).standardizedFileURL
                hit = u.deletingLastPathComponent().path == dir.path && u.lastPathComponent.hasPrefix(tid.uuidString)
            case .directory, .all:
                hit = inv.affects(dir)
            }
            if hit { thumbnailRevision &+= 1 }
        }
        .task(id: tReq) { await loadThumbnail(tReq) }
        .task(id: pKey) { await loadPreview(pKey) }
        .onDisappear { preview = nil }
    }

    @ViewBuilder
    private var paperSurface: some View {
        if note.isLocked {
            ZStack {
                AexusTokens.elevatedCard
                VStack(spacing: 8) {
                    ZStack { Circle().fill(accentColor.opacity(0.14)).frame(width: 48, height: 48); Image(systemName: "lock.shield.fill").font(.system(size: 22, weight: .medium)).foregroundStyle(accentColor) }
                    Text(isEnglish ? "Locked Note" : "已锁定笔记").font(.system(size: 11, weight: .medium)).foregroundStyle(AppleNotesTheme.secondaryText)
                }
            }
        } else if let thumbnailImage {
            ZStack(alignment: .bottom) {
                Color.clear.overlay { Image(nsImage: thumbnailImage).resizable().aspectRatio(contentMode: .fill) }.clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.32)], startPoint: .center, endPoint: .bottom).frame(height: 36)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped().background(AexusTokens.elevatedCard)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(displayTitle).font(.system(size: 10.5, weight: .bold)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
                if let lines = precomputedLines {
                    if lines.isEmpty {
                        let s = LaTeXDisplayFormatter.formatForDisplay(note.snippet)
                        Text(s.isEmpty ? (isEnglish ? "No additional text" : "无其他文本") : s).font(.system(size: 8.5)).foregroundStyle(s.isEmpty ? AppleNotesTheme.tertiaryText : AppleNotesTheme.secondaryText).italic(s.isEmpty).lineLimit(7)
                    } else { ForEach(Array(lines.prefix(7).enumerated()), id: \.offset) { _, line in miniLineView(line) } }
                }
                if note.hasTables {
                    VStack(spacing: 1) { ForEach(0..<2, id: \.self) { r in HStack(spacing: 1) { ForEach(0..<3, id: \.self) { _ in Rectangle().fill(r == 0 ? accentColor.opacity(0.16) : Color.primary.opacity(0.05)).frame(height: 8) } } } }
                        .clipShape(RoundedRectangle(cornerRadius: 2.5)).overlay(RoundedRectangle(cornerRadius: 2.5).strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)).padding(.top, 2)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 12).padding(.vertical, 11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(AexusTokens.elevatedCard)
        }
    }

    @ViewBuilder
    private func miniLineView(_ line: MiniPreviewLine) -> some View {
        switch line.kind {
        case .heading: Text(line.text).font(.system(size: 9, weight: .semibold)).foregroundStyle(.primary.opacity(0.85)).lineLimit(1)
        case .checklist(let c): HStack(spacing: 4) { Image(systemName: c ? "checkmark.circle.fill" : "circle").font(.system(size: 7.5)).foregroundStyle(c ? accentColor : .secondary); Text(line.text).font(.system(size: 8.2)).foregroundStyle(c ? .tertiary : .secondary).strikethrough(c).lineLimit(1) }
        case .bullet: HStack(spacing: 4) { Text("•").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary); Text(line.text).font(.system(size: 8.2)).foregroundStyle(.secondary).lineLimit(1) }
        case .code: Text(line.text).font(.system(size: 7.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 4).padding(.vertical, 1.5).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 3))
        case .body: Text(line.text).font(.system(size: 8.2)).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    private func badge(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 9, weight: .medium)).foregroundStyle(thumbnailImage != nil ? Color.white : AppleNotesTheme.secondaryText)
            .padding(4.5).background(thumbnailImage != nil ? Color.black.opacity(0.45) : AexusTokens.subtleControlFill, in: Circle())
    }

    @MainActor
    private func loadThumbnail(_ req: ThumbnailKey) async {
        guard !Task.isCancelled, thumbnailRevision == req.rev else { return }
        guard !req.isLocked, let tid = req.thumbId else { thumbnailImage = nil; return }
        let dir = attachmentStore.directoryURL(for: req.noteId), prefix = tid.uuidString
        let w = Task.detached(priority: .utility) { () -> NSImage? in
            guard !Task.isCancelled, let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
                  let match = files.first(where: { $0.lastPathComponent.hasPrefix(prefix) }) else { return nil }
            return AexusRenderCache.shared.thumbnail(for: match, maxPixelSize: 480) ?? (Task.isCancelled ? nil : NSImage(contentsOf: match))
        }
        let img = await withTaskCancellationHandler { await w.value } onCancel: { w.cancel() }
        if !Task.isCancelled, thumbnailRevision == req.rev { thumbnailImage = img }
    }

    @MainActor
    private func loadPreview(_ key: GalleryPreviewKey) async {
        guard !Task.isCancelled else { return }
        guard !key.isLocked else { preview = nil; return }
        guard key.prepared else { return }
        guard let src = previewNote, src.id == key.noteId, !src.isLocked else { preview = nil; return }
        if let p = preview, p.key == key { return }
        let normTitle = src.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let w = Task.detached(priority: .utility) { Self.extractLines(for: src, normTitle: normTitle) }
        let lines = await withTaskCancellationHandler { await w.value } onCancel: { w.cancel() }
        if !Task.isCancelled, let lines { preview = (key, lines) }
    }

    private nonisolated static func extractLines(for note: Note, normTitle: String) -> [MiniPreviewLine]? {
        var lines: [MiniPreviewLine] = []; var skipped = false
        for seg in note.document.segments {
            guard !Task.isCancelled else { return nil }
            switch seg {
            case .richText(_, let ps):
                for p in ps {
                    guard !Task.isCancelled else { return nil }
                    let raw = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines); guard !raw.isEmpty else { continue }
                    if !skipped && (p.style == .title || raw.lowercased() == normTitle) { skipped = true; continue }
                    let kind: MiniPreviewLine.Kind = switch p.style {
                    case .title, .heading, .subheading: .heading; case .checklist: .checklist(checked: p.isChecked)
                    case .bulletList, .dashedList, .numberedList: .bullet; case .monostyled: .code; case .body, .blockQuote: .body
                    }
                    lines.append(MiniPreviewLine(text: kind == .code ? raw : LaTeXDisplayFormatter.formatForDisplay(raw), kind: kind))
                    if lines.count >= 7 { return lines }
                }
            case .latex(_, let expr):
                let raw = expr.trimmingCharacters(in: .whitespacesAndNewlines)
                let fmt = LaTeXDisplayFormatter.formatForDisplay(raw).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !fmt.isEmpty else { continue }
                if !skipped && (raw.lowercased() == normTitle || fmt.lowercased() == normTitle) { skipped = true; continue }
                lines.append(MiniPreviewLine(text: fmt, kind: .body)); if lines.count >= 7 { return lines }
            default: continue
            }
        }
        return lines
    }
}
