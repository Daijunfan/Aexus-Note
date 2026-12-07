import SwiftUI
import Combine
import AppKit
import PDFKit
import AexusCore

public struct AttachmentBrowserView: View {
    public let attachments: [Attachment]; public let noteSummariesById: [UUID: AexusCore.NoteSummary]
    public let attachmentStore: AttachmentStore; public let accentColor: Color
    public let onOpenSource: (Attachment) -> Void; public let onQuickLook: (URL) -> Void; public let onDeleteAttachment: (Attachment) -> Void
    public let externalCategoryFilter: Binding<AttachmentKind?>?; public let externalSelection: Binding<UUID?>?
    public let externalQuery: Binding<String>?; public let showsCategoryTabs: Bool

    @State private var localCategory: AttachmentKind?; @State private var localQuery = ""; @State private var localSelection: UUID?
    @State private var attachmentPendingDelete: Attachment?
    @State private var searchResult: (request: SearchRequest, attachments: [Attachment])?
    @State private var pendingSubmission: SearchFilter?
    @Namespace private var filterTabNamespace
    @FocusState private var isGridFocused: Bool; @FocusState private var isSearchFocused: Bool

    private var category: Binding<AttachmentKind?> { externalCategoryFilter ?? $localCategory }
    private var query: Binding<String> { externalQuery ?? $localQuery }
    private var selection: Binding<UUID?> { externalSelection ?? $localSelection }
    private var searchFilter: SearchFilter { SearchFilter(text: query.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines), kind: category.wrappedValue) }
    private let gridColumns = [GridItem(.adaptive(minimum: 180, maximum: 225), spacing: 16, alignment: .top)]

    private static let tabs: [(kind: AttachmentKind?, icon: String, zh: String, en: String)] = [
        (nil, "square.grid.2x2", "全部", "All"), (.image, "photo.on.rectangle", "图片与扫描件", "Photos & Scans"),
        (.sketch, "scribble.variable", "手绘", "Sketches"), (.pdf, "doc.richtext", "PDF", "PDFs"),
        (.audio, "waveform", "录音", "Audio"), (.file, "doc", "文件", "Files")
    ]

    public init(
        attachments: [Attachment], noteSummariesById: [UUID: AexusCore.NoteSummary], attachmentStore: AttachmentStore,
        accentColor: Color, onOpenSource: @escaping (Attachment) -> Void, onQuickLook: @escaping (URL) -> Void,
        onDeleteAttachment: @escaping (Attachment) -> Void, externalCategoryFilter: Binding<AttachmentKind?>? = nil,
        externalSelection: Binding<UUID?>? = nil, externalQuery: Binding<String>? = nil, showsCategoryTabs: Bool = true
    ) {
        self.attachments = attachments; self.noteSummariesById = noteSummariesById; self.attachmentStore = attachmentStore
        self.accentColor = accentColor; self.onOpenSource = onOpenSource; self.onQuickLook = onQuickLook
        self.onDeleteAttachment = onDeleteAttachment; self.externalCategoryFilter = externalCategoryFilter
        self.externalSelection = externalSelection; self.externalQuery = externalQuery; self.showsCategoryTabs = showsCategoryTabs
    }

    public var body: some View {
        let visible = attachments.filter { noteSummariesById[$0.noteId].map { !$0.isLocked && !$0.isDeleted } ?? true }
        let request = SearchRequest(filter: searchFilter, attachments: visible, noteSummariesById: noteSummariesById)
        let scoped = searchResult.flatMap { $0.request.hasSameScope(as: request) ? $0 : nil }
        let isSearching = !request.filter.text.isEmpty && scoped?.request.filter != request.filter
        let items = !request.filter.text.isEmpty ? (scoped?.attachments ?? []) : (request.filter.kind.map { k in visible.filter { $0.kind == k } } ?? visible)
        let counts = showsCategoryTabs ? visible.reduce(into: [AttachmentKind: Int]()) { $0[$1.kind, default: 0] += 1 } : [:]

        VStack(spacing: 0) {
            headerBar(items: items, totalCount: visible.count, counts: counts, request: request, isSearching: isSearching)
            HairlineDivider(axis: .horizontal)
            contentArea(items: items, isSearching: isSearching)
            if let selected = items.first(where: { $0.id == selection.wrappedValue }) {
                HairlineDivider(axis: .horizontal)
                selectionFooterBar(for: selected).disabled(isSearching)
            }
        }
        .background(AppleNotesTheme.notesListBackground)
        .task(id: request) { await search(request) }
        .confirmationDialog(
            L10n.t("删除附件？", "Delete Attachment?"),
            isPresented: Binding(get: { attachmentPendingDelete != nil }, set: { if !$0 { attachmentPendingDelete = nil } }),
            presenting: attachmentPendingDelete
        ) { target in
            Button(L10n.t("删除附件", "Delete Attachment"), role: .destructive) {
                onDeleteAttachment(target); if selection.wrappedValue == target.id { selection.wrappedValue = nil }; attachmentPendingDelete = nil
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) { attachmentPendingDelete = nil }
        } message: { Text(L10n.t("将从笔记库永久移除“\($0.filename)”。", "This will permanently remove \"\($0.filename)\" from your library.")) }
    }

    private func headerBar(items: [Attachment], totalCount: Int, counts: [AttachmentKind: Int], request: SearchRequest, isSearching: Bool) -> some View {
        let bytes = items.reduce(Int64(0)) { $0 + max(0, $1.byteSize) }
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("附件中心", "Attachments")).font(.title3.weight(.semibold))
                    Text(isSearching ? L10n.t("正在搜索…", "Searching…") : L10n.t("\(items.count) 个附件 · \(AttachmentFmt.bytes(bytes))", "\(items.count) \(items.count == 1 ? "attachment" : "attachments") · \(AttachmentFmt.bytes(bytes))")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                    TextField(L10n.t("搜索文件名或识别文字", "Search filename or OCR"), text: query).textFieldStyle(.plain).font(.system(size: 12.5)).focused($isSearchFocused)
                        .onSubmit {
                            let cur = searchFilter
                            if cur.text.isEmpty && cur == request.filter { selectFirst(in: items) }
                            else if let r = searchResult, r.request.filter == cur, r.request.hasSameScope(as: request) { selectFirst(in: r.attachments) }
                            else { pendingSubmission = cur }
                        }
                    if !query.wrappedValue.isEmpty { Button { query.wrappedValue = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary) }.buttonStyle(.borderless).accessibilityLabel(L10n.t("清除附件搜索", "Clear attachment search")) }
                }.padding(.horizontal, 10).padding(.vertical, 6).frame(minWidth: 230, idealWidth: 260, maxWidth: 290)
                .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.75))
            }
            if showsCategoryTabs {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(Self.tabs.enumerated()), id: \.offset) { _, tab in
                            let count = tab.kind.map { counts[$0, default: 0] } ?? totalCount, isActive = category.wrappedValue == tab.kind
                            Button { withAnimation(AexusMotion.snappySpring) { category.wrappedValue = tab.kind } } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: tab.icon).font(.system(size: 11.5, weight: .medium)); Text(L10n.t(tab.zh, tab.en)).font(.system(size: 12, weight: isActive ? .semibold : .medium))
                                    Text("\(count)").font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit()).padding(.horizontal, 5.5).padding(.vertical, 1).background(isActive ? Color.black.opacity(0.14) : Color.primary.opacity(0.08), in: Capsule())
                                }.foregroundStyle(isActive ? Color.black.opacity(0.88) : .primary).padding(.horizontal, 11.5).padding(.vertical, 6)
                                .background { if isActive { Capsule().fill(accentColor).matchedGeometryEffect(id: "attachmentTabPill", in: filterTabNamespace) } else { Capsule().fill(AexusTokens.elevatedCard) } }
                                .overlay(Capsule().strokeBorder(isActive ? .clear : AexusTokens.hairline, lineWidth: 0.75))
                            }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 14)).aexusPointingHand()
                        }
                    }
                }
            }
        }.padding(.horizontal, 20).padding(.vertical, showsCategoryTabs ? 12 : 0).frame(height: showsCategoryTabs ? nil : 58)
    }

    @ViewBuilder
    private func contentArea(items: [Attachment], isSearching: Bool) -> some View {
        if isSearching && items.isEmpty { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        else if items.isEmpty {
            let icon = Self.tabs.first { $0.kind == category.wrappedValue }?.icon ?? "square.grid.2x2"
            VStack(spacing: 14) {
                ZStack { Circle().fill(accentColor.opacity(0.10)).frame(width: 72, height: 72); RoundedRectangle(cornerRadius: 16, style: .continuous).fill(accentColor.opacity(0.16)).frame(width: 52, height: 52); Image(systemName: icon).font(.system(size: 24, weight: .semibold)).foregroundStyle(accentColor) }
                VStack(spacing: 5) {
                    Text(attachments.isEmpty ? L10n.t("暂无附件", "No Attachments Yet") : L10n.t("没有匹配的附件", "No Matching Attachments")).font(.system(size: 17, weight: .bold))
                    Text(attachments.isEmpty ? L10n.t("笔记中的图片、PDF、录音和其他文件会显示在这里。", "Images, PDFs, audio recordings, and other files from your notes will appear here.") : L10n.t("可更换分类或清除搜索。", "Try choosing another category or clearing your search.")).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
                }
                if !query.wrappedValue.isEmpty || category.wrappedValue != nil {
                    Button { withAnimation(AexusMotion.snappySpring) { query.wrappedValue = ""; category.wrappedValue = nil } } label: {
                        Text(L10n.t("重置筛选", "Reset Filters")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color.black.opacity(0.88)).padding(.horizontal, 16).padding(.vertical, 7.5).background(accentColor, in: Capsule())
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 14)).aexusPointingHand().padding(.top, 2)
                }
            }.padding(34).background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(AexusTokens.elevatedCard).shadow(color: .black.opacity(0.06), radius: 14, y: 5))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.85)).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 18) {
                        ForEach(items) { att in
                            let url = attachmentStore.fileURL(for: att), title = LaTeXDisplayFormatter.formatForDisplay(noteSummariesById[att.noteId]?.title ?? L10n.t("未知来源", "Unknown Source"))
                            let preview = { select(att.id); onQuickLook(url) }, openSrc = { select(att.id); onOpenSource(att) }
                            AttachmentBrowserTile(attachment: att, fileURL: url, noteTitle: title, accentColor: accentColor, isSelected: selection.wrappedValue == att.id, isEnglish: AexusLocalization.shared.isEnglish, onQuickLook: preview, onJumpToNote: openSrc, onRequestDelete: { attachmentPendingDelete = att })
                                .id(att.id).aexusPointingHand()
                                .onTapGesture { select(att.id); isGridFocused = true; if NSApp.currentEvent?.clickCount == 2 { preview() } }
                                .contextMenu {
                                    Button(action: preview) { Label(L10n.t("预览", "Quick Look"), systemImage: "eye") }
                                    Button(action: openSrc) { Label(L10n.t("打开源笔记", "Open Source Note"), systemImage: "doc.text") }
                                    Button { if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.activateFileViewerSelecting([url]) } } label: { Label(L10n.t("在访达中显示", "Reveal in Finder"), systemImage: "folder") }
                                    Divider()
                                    Button(role: .destructive) { attachmentPendingDelete = att } label: { Label(L10n.t("删除附件", "Delete Attachment"), systemImage: "trash") }
                                }
                        }
                    }.padding(20)
                }
                .allowsHitTesting(!isSearching).focusable().focusEffectDisabled().focused($isGridFocused)
                .onKeyPress(.space) { guard !isSearching, let s = items.first(where: { $0.id == selection.wrappedValue }) else { return .ignored }; onQuickLook(attachmentStore.fileURL(for: s)); return .handled }
                .onKeyPress(.upArrow) { moveSelection(-1, in: isSearching ? [] : items) }.onKeyPress(.leftArrow) { moveSelection(-1, in: isSearching ? [] : items) }
                .onKeyPress(.downArrow) { moveSelection(1, in: isSearching ? [] : items) }.onKeyPress(.rightArrow) { moveSelection(1, in: isSearching ? [] : items) }
                .onKeyPress(.return) { guard !isSearching, let s = items.first(where: { $0.id == selection.wrappedValue }) else { return .ignored }; onOpenSource(s); return .handled }
                .onChange(of: selection.wrappedValue) { _, next in if let next { proxy.scrollTo(next) } }.onAppear { if let id = selection.wrappedValue { proxy.scrollTo(id) } }
            }
        }
    }

    private func selectionFooterBar(for att: Attachment) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(att.filename).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(AttachmentFmt.bytes(att.byteSize)).font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                if let ocr = att.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty { Text(ocr).font(.caption).foregroundStyle(.tertiary).lineLimit(1) }
            }
            Spacer()
            Button { onQuickLook(attachmentStore.fileURL(for: att)) } label: {
                Label(L10n.t("预览", "Quick Look"), systemImage: "eye").font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary)
                    .padding(.horizontal, 11).padding(.vertical, 5.5).background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.75))
            }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7)).aexusPointingHand().fixedSize()
            Button { onOpenSource(att) } label: {
                Label(L10n.t("打开源笔记", "Open Source Note"), systemImage: "doc.text").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.black.opacity(0.88))
                    .padding(.horizontal, 11).padding(.vertical, 5.5).background(accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7)).aexusPointingHand().fixedSize()
            Button(role: .destructive) { attachmentPendingDelete = att } label: {
                Image(systemName: "trash").font(.system(size: 12, weight: .semibold)).foregroundStyle(.red).frame(width: 28, height: 28).background(Color.red.opacity(0.11), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7)).aexusPointingHand().help(L10n.t("删除附件", "Delete Attachment"))
        }.padding(.horizontal, 18).padding(.vertical, 10).background(.bar)
    }

    @MainActor
    private func search(_ request: SearchRequest) async {
        if pendingSubmission != request.filter { pendingSubmission = nil }
        guard !request.filter.text.isEmpty else {
            searchResult = nil
            if pendingSubmission == request.filter { pendingSubmission = nil; selectFirst(in: request.attachments.filter { request.filter.kind == nil || $0.kind == request.filter.kind }) }
            return
        }
        let w = Task.detached(priority: .userInitiated) { request.matches() }
        let matches = await withTaskCancellationHandler { await w.value } onCancel: { w.cancel() }
        guard !Task.isCancelled, request.filter == searchFilter, let matches else { return }
        searchResult = (request, matches); if pendingSubmission == request.filter { pendingSubmission = nil; selectFirst(in: matches) }
    }

    private func select(_ id: UUID) { if selection.wrappedValue != id { selection.wrappedValue = id } }
    private func selectFirst(in items: [Attachment]) { if let f = items.first { select(f.id); isGridFocused = true } }
    private func moveSelection(_ offset: Int, in items: [Attachment]) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let idx = items.firstIndex { $0.id == selection.wrappedValue }
        selection.wrappedValue = items[min(items.count - 1, max(0, idx.map { $0 + offset } ?? 0))].id; return .handled
    }

    private struct SearchFilter: Equatable, Sendable { let text: String; let kind: AttachmentKind? }
    private struct SearchRequest: Equatable, Sendable {
        let filter: SearchFilter; let attachments: [Attachment]; let noteTitlesById: [UUID: String]
        init(filter: SearchFilter, attachments: [Attachment], noteSummariesById: [UUID: AexusCore.NoteSummary]) {
            self.filter = filter; self.attachments = attachments
            self.noteTitlesById = attachments.reduce(into: [:]) { if $0[$1.noteId] == nil, let t = noteSummariesById[$1.noteId]?.title { $0[$1.noteId] = t } }
        }
        func hasSameScope(as o: Self) -> Bool { filter.kind == o.filter.kind && attachments == o.attachments && noteTitlesById == o.noteTitlesById }
        func matches() -> [Attachment]? {
            var res: [Attachment] = []
            for a in attachments { if Task.isCancelled { return nil }; if (filter.kind == nil || filter.kind == a.kind), a.matchesSearch(filter.text, noteTitle: noteTitlesById[a.noteId]) { res.append(a) } }
            return res
        }
    }
}

private enum AttachmentFmt {
    private static let bf: ByteCountFormatter = { let f = ByteCountFormatter(); f.countStyle = .file; return f }()
    private static let zhD: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh-Hans"); f.dateStyle = .short; return f }()
    private static let enD: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en"); f.dateStyle = .short; return f }()
    static func date(_ d: Date, en: Bool) -> String { (en ? enD : zhD).string(from: d) }
    static func bytes(_ b: Int64) -> String { bf.string(fromByteCount: max(0, b)) }
}

private struct AttachmentPreviewKey: Equatable { let id: UUID; let url: URL; let kind: AttachmentKind; let rev: UInt64 }

private struct AttachmentBrowserTile: View {
    let attachment: Attachment; let fileURL: URL; let noteTitle: String; let accentColor: Color; let isSelected: Bool; let isEnglish: Bool
    let onQuickLook: () -> Void; let onJumpToNote: () -> Void; let onRequestDelete: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var previewImage: NSImage?; @State private var pdfPageCount: Int?; @State private var previewRevision: UInt64 = 0; @State private var isHovered = false

    var body: some View {
        let req = AttachmentPreviewKey(id: attachment.id, url: fileURL, kind: attachment.kind, rev: previewRevision)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                Color(nsColor: .textBackgroundColor).frame(height: 132).frame(maxWidth: .infinity).overlay { previewContent.allowsHitTesting(false) }.clipShape(shape)
                    .overlay(alignment: .bottomLeading) {
                        if attachment.kind == .pdf, previewImage != nil {
                            Text("PDF").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 4)).padding(7)
                        }
                    }
                    .overlay(shape.fill(isHovered && !isSelected ? AexusTokens.hoverFill.opacity(0.55) : .clear))
                    .overlay(shape.strokeBorder(isSelected ? accentColor : (isHovered ? accentColor.opacity(0.48) : Color(nsColor: .separatorColor).opacity(0.55)), lineWidth: isSelected ? 1.4 : 1))
                if isHovered {
                    HStack(spacing: 4) {
                        overlayBtn("eye", help: L10n.t("预览", "Quick Look"), action: onQuickLook)
                        overlayBtn("doc.text", help: L10n.t("打开源笔记", "Open Source Note"), action: onJumpToNote)
                        overlayBtn("trash", help: L10n.t("删除附件", "Delete Attachment"), destructive: true, action: onRequestDelete)
                    }.padding(7)
                } else if attachment.ocrText?.isEmpty == false {
                    Image(systemName: "doc.text.viewfinder").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).padding(5).background(Color.black.opacity(0.55), in: Circle()).padding(7)
                }
            }.shadow(color: .black.opacity(isHovered ? 0.09 : 0.04), radius: isHovered ? 6 : 3, y: isHovered ? 2 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.filename).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Button(action: onJumpToNote) {
                    HStack(spacing: 3) {
                        Image(systemName: "note.text").font(.system(size: 9.5))
                        Text(noteTitle.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : noteTitle).font(.system(size: 11)).lineLimit(1)
                    }.foregroundStyle(colorScheme == .dark ? accentColor : Color(.sRGB, red: 0.58, green: 0.39, blue: 0.02, opacity: 1))
                }.buttonStyle(.plain).aexusPointingHand()
                HStack(spacing: 6) {
                    Text(AttachmentFmt.bytes(attachment.byteSize)); Text("•"); Text(AttachmentFmt.date(attachment.createdAt, en: isEnglish))
                    if let pdfPageCount { Text(L10n.t("• \(pdfPageCount) 页", "• \(pdfPageCount)p")) }
                }.font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            }.padding(.horizontal, 2)
        }
        .onHover { isHovered = $0 }
        .onReceive(NotificationCenter.default.publisher(for: AexusRenderCache.didInvalidateNotification, object: AexusRenderCache.shared)) { n in
            if let inv = n.userInfo?[AexusRenderCache.invalidationUserInfoKey] as? AexusRenderCache.Invalidation, inv.affects(fileURL) { previewRevision &+= 1 }
        }
        .task(id: req) { await loadPreview(req) }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch attachment.kind {
        case .image, .sketch:
            if let previewImage { Image(nsImage: previewImage).resizable().scaledToFill() }
            else { fallback(attachment.kind == .sketch ? "scribble.variable" : "photo", attachment.kind == .sketch ? L10n.t("手绘", "SKETCH") : L10n.t("图片", "IMAGE")) }
        case .pdf:
            if let previewImage { Image(nsImage: previewImage).resizable().scaledToFill() } else { fallback("doc.richtext", "PDF") }
        case .audio:
            ZStack {
                LinearGradient(colors: [accentColor.opacity(0.18), accentColor.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 8) {
                    Image(systemName: "waveform").font(.system(size: 32, weight: .medium)).foregroundStyle(accentColor)
                    Text(fileURL.pathExtension.isEmpty ? L10n.t("音频", "AUDIO") : fileURL.pathExtension.uppercased()).font(.system(size: 9.5, weight: .bold)).foregroundStyle(accentColor).padding(.horizontal, 7).padding(.vertical, 2).background(accentColor.opacity(0.15), in: Capsule())
                }
            }
        case .file:
            VStack(spacing: 6) {
                if FileManager.default.fileExists(atPath: fileURL.path) { Image(nsImage: NSWorkspace.shared.icon(forFile: fileURL.path)).resizable().aspectRatio(contentMode: .fit).frame(width: 48, height: 48) }
                else { Image(systemName: "doc.fill").font(.system(size: 32)).foregroundStyle(.secondary) }
                let ext = fileURL.pathExtension.uppercased()
                if !ext.isEmpty { Text(ext).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 2).background(Color.primary.opacity(0.07), in: Capsule()) }
            }
        }
    }

    private func fallback(_ icon: String, _ badge: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
            Text(badge).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 2).background(Color.primary.opacity(0.07), in: Capsule())
        }
    }

    private func overlayBtn(_ icon: String, help: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(destructive ? Color.red : .white).frame(width: 25, height: 25).background(.ultraThinMaterial, in: Circle()).background(Color.black.opacity(0.45), in: Circle())
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 12.5)).aexusPointingHand().help(help)
    }

    @MainActor
    private func loadPreview(_ req: AttachmentPreviewKey) async {
        guard !Task.isCancelled, previewRevision == req.rev else { return }
        if req.kind == .image || req.kind == .sketch {
            if let warm = AexusRenderCache.shared.peekThumbnail(for: req.url, maxPixelSize: 360, scale: 2) { previewImage = warm }
            let img = await AexusRenderCache.shared.thumbnailAsync(for: req.url, maxPixelSize: 360, scale: 2)
            if !Task.isCancelled, previewRevision == req.rev { previewImage = img; pdfPageCount = nil }; return
        }
        guard req.kind == .pdf else { previewImage = nil; pdfPageCount = nil; return }
        let url = req.url
        let w = Task.detached(priority: .utility) { () -> (NSImage?, Int?) in
            guard !Task.isCancelled, FileManager.default.fileExists(atPath: url.path) else { return (nil, nil) }
            let count = PDFDocument(url: url)?.pageCount
            return Task.isCancelled ? (nil, nil) : (AexusRenderCache.shared.pdfThumbnail(for: url, pageIndex: 0, maxDimension: 360, scale: 2), count)
        }
        let res = await withTaskCancellationHandler { await w.value } onCancel: { w.cancel() }
        if !Task.isCancelled, previewRevision == req.rev { previewImage = res.0; pdfPageCount = res.1 }
    }
}
