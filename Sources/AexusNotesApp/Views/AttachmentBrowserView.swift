import SwiftUI
import Combine
import AppKit
import PDFKit
import AexusCore

/// Authentic macOS Apple Notes Attachment Browser with category tabs, search (including OCR text),
/// rich thumbnail grid, Quick Look, Jump to Note, and deletion.
public struct AttachmentBrowserView: View {
    public let attachments: [Attachment]
    public let noteSummariesById: [UUID: AexusCore.NoteSummary]
    public let attachmentStore: AttachmentStore
    public let accentColor: Color
    public let onOpenSource: (Attachment) -> Void
    public let onQuickLook: (URL) -> Void
    public let onDeleteAttachment: (Attachment) -> Void
    public let externalCategoryFilter: Binding<AttachmentKind?>?
    public let externalSelection: Binding<UUID?>?
    public let externalQuery: Binding<String>?
    public let showsCategoryTabs: Bool

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var localCategory: AttachmentKind?
    @State private var localQuery = ""
    @State private var localSelection: UUID?
    @State private var hoveredTab: AttachmentFilterTab?
    @State private var attachmentPendingDelete: Attachment?
    @State private var searchResult: SearchResult?
    @State private var pendingSubmission: SearchFilter?
    @Namespace private var filterTabNamespace
    @FocusState private var isGridFocused: Bool
    @FocusState private var isSearchFocused: Bool

    private var category: Binding<AttachmentKind?> { externalCategoryFilter ?? $localCategory }
    private var activeTab: AttachmentFilterTab { AttachmentFilterTab.from(category.wrappedValue) }
    private var query: Binding<String> { externalQuery ?? $localQuery }
    private var searchQuery: String { query.wrappedValue }
    private var searchFilter: SearchFilter {
        SearchFilter(text: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines), kind: category.wrappedValue)
    }
    private var selection: Binding<UUID?> { externalSelection ?? $localSelection }
    private var selectedAttachmentId: UUID? { selection.wrappedValue }

    private let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 180, maximum: 225), spacing: 16, alignment: .top)
    ]

    public init(
        attachments: [Attachment],
        noteSummariesById: [UUID: AexusCore.NoteSummary],
        attachmentStore: AttachmentStore,
        accentColor: Color,
        onOpenSource: @escaping (Attachment) -> Void,
        onQuickLook: @escaping (URL) -> Void,
        onDeleteAttachment: @escaping (Attachment) -> Void,
        externalCategoryFilter: Binding<AttachmentKind?>? = nil,
        externalSelection: Binding<UUID?>? = nil,
        externalQuery: Binding<String>? = nil,
        showsCategoryTabs: Bool = true
    ) {
        self.attachments = attachments
        self.noteSummariesById = noteSummariesById
        self.attachmentStore = attachmentStore
        self.accentColor = accentColor
        self.onOpenSource = onOpenSource
        self.onQuickLook = onQuickLook
        self.onDeleteAttachment = onDeleteAttachment
        self.externalCategoryFilter = externalCategoryFilter
        self.externalSelection = externalSelection
        self.externalQuery = externalQuery
        self.showsCategoryTabs = showsCategoryTabs
    }

    public var body: some View {
        let _ = l10n.language
        let visible = visibleAttachments
        let request = SearchRequest(
            filter: searchFilter,
            attachments: visible,
            noteSummariesById: noteSummariesById
        )
        let scopedResult = searchResult.flatMap { $0.request.hasSameScope(as: request) ? $0 : nil }
        let isSearching = !request.filter.text.isEmpty && scopedResult?.request.filter != request.filter
        let items: [Attachment]
        if !request.filter.text.isEmpty {
            items = scopedResult?.attachments ?? []
        } else if let kind = request.filter.kind {
            items = visible.filter { $0.kind == kind }
        } else {
            items = visible
        }
        let counts = showsCategoryTabs ? visible.reduce(into: [AttachmentKind: Int]()) {
            $0[$1.kind, default: 0] += 1
        } : [:]

        return VStack(spacing: 0) {
            headerBar(items: items, totalCount: visible.count, counts: counts, request: request, isSearching: isSearching)
            HairlineDivider(axis: .horizontal)
            contentArea(items: items, isSearching: isSearching)
            if let selected = items.first(where: { $0.id == selectedAttachmentId }) {
                HairlineDivider(axis: .horizontal)
                selectionFooterBar(for: selected)
                    .disabled(isSearching)
            }
        }
        .background(AppleNotesTheme.notesListBackground)
        .task(id: request) {
            await search(request)
        }
        .confirmationDialog(
            L10n.t("删除附件？", "Delete Attachment?"),
            isPresented: Binding(
                get: { attachmentPendingDelete != nil },
                set: { if !$0 { attachmentPendingDelete = nil } }
            ),
            presenting: attachmentPendingDelete
        ) { target in
            Button(L10n.t("删除附件", "Delete Attachment"), role: .destructive) {
                onDeleteAttachment(target)
                if selectedAttachmentId == target.id {
                    selection.wrappedValue = nil
                }
                attachmentPendingDelete = nil
            }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {
                attachmentPendingDelete = nil
            }
        } message: { target in
            Text(L10n.t("将从笔记库永久移除“\(target.filename)”。", "This will permanently remove \"\(target.filename)\" from your library."))
        }
    }

    // MARK: - Header & Filters

    private func headerBar(
        items: [Attachment], totalCount: Int, counts: [AttachmentKind: Int], request: SearchRequest, isSearching: Bool
    ) -> some View {
        let bytes = items.reduce(Int64(0)) { $0 + max(0, $1.byteSize) }
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("附件中心", "Attachments"))
                        .font(.title3.weight(.semibold))
                    Text(
                        isSearching
                            ? L10n.t("正在搜索…", "Searching…")
                            : L10n.t(
                                "\(items.count) 个附件 · \(AttachmentBrowserFormatters.byteSize(bytes))",
                                "\(items.count) \(items.count == 1 ? "attachment" : "attachments") · \(AttachmentBrowserFormatters.byteSize(bytes))"
                            )
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField(L10n.t("搜索文件名或识别文字", "Search filename or OCR"), text: query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .focused($isSearchFocused)
                        .onSubmit {
                            let current = searchFilter
                            if current.text.isEmpty && current == request.filter {
                                selectFirst(in: items)
                            } else if let result = searchResult,
                                      result.request.filter == current,
                                      result.request.hasSameScope(as: request) {
                                selectFirst(in: result.attachments)
                            } else {
                                pendingSubmission = current
                            }
                        }
                    if !searchQuery.isEmpty {
                        Button {
                            query.wrappedValue = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L10n.t("清除附件搜索", "Clear attachment search"))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(minWidth: 230, idealWidth: 260, maxWidth: 290)
                .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(AexusTokens.hairline, lineWidth: 0.75)
                )
            }

            if showsCategoryTabs {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(AttachmentFilterTab.allCases) { tab in
                            let count = tab.attachmentKind.map { counts[$0, default: 0] } ?? totalCount
                            let isActive = activeTab == tab
                            let isTabHovered = hoveredTab == tab
                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    category.wrappedValue = tab.attachmentKind
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: tab.iconName)
                                        .font(.system(size: 11.5, weight: .medium))
                                    Text(tab.title)
                                        .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                                    Text("\(count)")
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(
                                            isActive ? Color.black.opacity(0.14) : Color.primary.opacity(0.08),
                                            in: Capsule()
                                        )
                                }
                                .foregroundStyle(isActive ? Color.black.opacity(0.88) : Color.primary)
                                .padding(.horizontal, 11.5)
                                .padding(.vertical, 6)
                                .background {
                                    if isActive {
                                        Capsule()
                                            .fill(accentColor)
                                            .matchedGeometryEffect(id: "attachmentTabPill", in: filterTabNamespace)
                                    } else {
                                        Capsule()
                                            .fill(isTabHovered ? AexusTokens.hoverFill : AexusTokens.elevatedCard)
                                    }
                                }
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            isActive ? Color.clear : AexusTokens.hairline,
                                            lineWidth: 0.75
                                        )
                                )
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 14))
                            .aexusPointingHand()
                            .onHover { hovering in
                                withAnimation(AexusMotion.microHover) {
                                    if hovering { hoveredTab = tab }
                                    else if hoveredTab == tab { hoveredTab = nil }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, showsCategoryTabs ? 12 : 0)
        .frame(height: showsCategoryTabs ? nil : 58)
    }

    // MARK: - Grid Content

    @ViewBuilder
    private func contentArea(items: [Attachment], isSearching: Bool) -> some View {
        if isSearching && items.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.10))
                        .frame(width: 72, height: 72)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(accentColor.opacity(0.16))
                        .frame(width: 52, height: 52)
                    Image(systemName: activeTab.iconName)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(spacing: 5) {
                    Text(attachments.isEmpty ? L10n.t("暂无附件", "No Attachments Yet") : L10n.t("没有匹配的附件", "No Matching Attachments"))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(
                        attachments.isEmpty
                            ? L10n.t("笔记中的图片、PDF、录音和其他文件会显示在这里。", "Images, PDFs, audio recordings, and other files from your notes will appear here.")
                            : L10n.t("可更换分类或清除搜索。", "Try choosing another category or clearing your search.")
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                }

                if !searchQuery.isEmpty || activeTab != .all {
                    Button {
                        withAnimation(AexusMotion.snappySpring) {
                            query.wrappedValue = ""
                            category.wrappedValue = nil
                        }
                    } label: {
                        Text(L10n.t("重置筛选", "Reset Filters"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.black.opacity(0.88))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7.5)
                            .background(accentColor, in: Capsule())
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 14))
                    .aexusPointingHand()
                    .padding(.top, 2)
                }
            }
            .padding(34)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AexusTokens.elevatedCard)
                    .shadow(color: Color.black.opacity(0.06), radius: 14, y: 5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(AexusTokens.hairline, lineWidth: 0.85)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 18) {
                        ForEach(items) { attachment in
                            let url = attachmentStore.fileURL(for: attachment)
                            let rawNoteTitle = noteSummariesById[attachment.noteId]?.title ?? L10n.t("未知来源", "Unknown Source")
                            let noteTitle = LaTeXDisplayFormatter.formatForDisplay(rawNoteTitle)
                            let preview = {
                                selectAttachment(attachment.id)
                                onQuickLook(url)
                            }
                            let openSource = {
                                selectAttachment(attachment.id)
                                onOpenSource(attachment)
                            }
                            AttachmentBrowserTile(
                                attachment: attachment,
                                fileURL: url,
                                noteTitle: noteTitle,
                                accentColor: accentColor,
                                isSelected: selectedAttachmentId == attachment.id,
                                isEnglish: l10n.isEnglish,
                                onQuickLook: preview,
                                onJumpToNote: openSource,
                                onRequestDelete: { attachmentPendingDelete = attachment }
                            )
                            .id(attachment.id)
                            .aexusPointingHand()
                            .onTapGesture {
                                selectAttachment(attachment.id)
                                isGridFocused = true
                                if NSApp.currentEvent?.clickCount == 2 {
                                    preview()
                                }
                            }
                            .contextMenu {
                                Button(action: preview) {
                                    Label(L10n.t("预览", "Quick Look"), systemImage: "eye")
                                }

                                Button(action: openSource) {
                                    Label(L10n.t("打开源笔记", "Open Source Note"), systemImage: "doc.text")
                                }

                                Button {
                                    if FileManager.default.fileExists(atPath: url.path) {
                                        NSWorkspace.shared.activateFileViewerSelecting([url])
                                    }
                                } label: {
                                    Label(L10n.t("在访达中显示", "Reveal in Finder"), systemImage: "folder")
                                }

                                Divider()

                                Button(role: .destructive) {
                                    attachmentPendingDelete = attachment
                                } label: {
                                    Label(L10n.t("删除附件", "Delete Attachment"), systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(20)
                }
                .allowsHitTesting(!isSearching)
                .focusable()
                .focusEffectDisabled()
                .focused($isGridFocused)
                .onKeyPress(.space) {
                    guard !isSearching, let selected = items.first(where: { $0.id == selectedAttachmentId }) else { return .ignored }
                    onQuickLook(attachmentStore.fileURL(for: selected))
                    return .handled
                }
                .onKeyPress(.upArrow) { moveSelection(by: -1, in: isSearching ? [] : items) }
                .onKeyPress(.leftArrow) { moveSelection(by: -1, in: isSearching ? [] : items) }
                .onKeyPress(.downArrow) { moveSelection(by: 1, in: isSearching ? [] : items) }
                .onKeyPress(.rightArrow) { moveSelection(by: 1, in: isSearching ? [] : items) }
                .onKeyPress(.return) {
                    guard !isSearching, let selected = items.first(where: { $0.id == selectedAttachmentId }) else { return .ignored }
                    onOpenSource(selected)
                    return .handled
                }
                .onChange(of: selectedAttachmentId) { _, next in
                    if let next { proxy.scrollTo(next) }
                }
                .onAppear {
                    if let selectedAttachmentId { proxy.scrollTo(selectedAttachmentId) }
                }
            }
        }
    }

    private func selectionFooterBar(for attachment: Attachment) -> some View {
        let url = attachmentStore.fileURL(for: attachment)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(attachment.filename)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(AttachmentBrowserFormatters.byteSize(attachment.byteSize))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()

                }
                if let ocr = attachment.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
                    Text(ocr)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                onQuickLook(url)
            } label: {
                Label(L10n.t("预览", "Quick Look"), systemImage: "eye")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(AexusTokens.hairline, lineWidth: 0.75)
                    )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
            .aexusPointingHand()
            .fixedSize()

            Button {
                onOpenSource(attachment)
            } label: {
                Label(L10n.t("打开源笔记", "Open Source Note"), systemImage: "doc.text")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.88))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
            .aexusPointingHand()
            .fixedSize()

            Button(role: .destructive) {
                attachmentPendingDelete = attachment
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.red)
                    .frame(width: 28, height: 28)
                    .background(Color.red.opacity(0.11), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7))
            .aexusPointingHand()
            .help(L10n.t("删除附件", "Delete Attachment"))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Filtering

    private var visibleAttachments: [Attachment] {
        // Hide attachments whose owning note is locked or soft-deleted when note metadata is provided.
        attachments.filter { att in
            if let note = noteSummariesById[att.noteId] {
                return !note.isLocked && !note.isDeleted
            }
            return true
        }
    }

    @MainActor
    private func search(_ request: SearchRequest) async {
        if pendingSubmission != request.filter { pendingSubmission = nil }
        guard !request.filter.text.isEmpty else {
            searchResult = nil
            if pendingSubmission == request.filter {
                pendingSubmission = nil
                selectFirst(in: request.attachments.filter { request.filter.kind == nil || $0.kind == request.filter.kind })
            }
            return
        }
        let worker = Task.detached(priority: .userInitiated) { request.matches() }
        let matches = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, request.filter == searchFilter, let matches else { return }
        searchResult = SearchResult(request: request, attachments: matches)
        if pendingSubmission == request.filter {
            pendingSubmission = nil
            selectFirst(in: matches)
        }
    }

    private func selectAttachment(_ id: UUID) {
        if selectedAttachmentId != id {
            selection.wrappedValue = id
        }
    }

    private func selectFirst(in items: [Attachment]) {
        if let first = items.first {
            selectAttachment(first.id)
            isGridFocused = true
        }
    }

    private func moveSelection(by offset: Int, in items: [Attachment]) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let current = items.firstIndex { $0.id == selectedAttachmentId }
        let next = min(items.count - 1, max(0, current.map { $0 + offset } ?? 0))
        selection.wrappedValue = items[next].id
        return .handled
    }

    private struct SearchFilter: Equatable, Sendable {
        let text: String
        let kind: AttachmentKind?
    }

    private struct SearchRequest: Equatable, Sendable {
        let filter: SearchFilter
        let attachments: [Attachment]
        let noteTitlesById: [UUID: String]

        init(filter: SearchFilter, attachments: [Attachment], noteSummariesById: [UUID: AexusCore.NoteSummary]) {
            self.filter = filter
            self.attachments = attachments
            var titles: [UUID: String] = [:]
            titles.reserveCapacity(min(attachments.count, noteSummariesById.count))
            for attachment in attachments {
                guard titles[attachment.noteId] == nil,
                      let title = noteSummariesById[attachment.noteId]?.title else { continue }
                titles[attachment.noteId] = title
            }
            self.noteTitlesById = titles
        }

        func hasSameScope(as other: Self) -> Bool {
            filter.kind == other.filter.kind && attachments == other.attachments && noteTitlesById == other.noteTitlesById
        }

        func matches() -> [Attachment]? {
            var matches: [Attachment] = []
            for attachment in attachments {
                if Task.isCancelled { return nil }
                if (filter.kind == nil || filter.kind == attachment.kind),
                   attachment.matchesSearch(filter.text, noteTitle: noteTitlesById[attachment.noteId]) {
                    matches.append(attachment)
                }
            }
            return matches
        }
    }

    private struct SearchResult {
        let request: SearchRequest
        let attachments: [Attachment]
    }
}

// MARK: - Private Filter Tabs & Tile View

private enum AttachmentFilterTab: String, CaseIterable, Identifiable {
    case all
    case photosAndScans
    case sketches
    case pdfsAndDocs
    case audio
    case otherFiles

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L10n.t("全部", "All")
        case .photosAndScans: return L10n.t("图片与扫描件", "Photos & Scans")
        case .sketches: return L10n.t("手绘", "Sketches")
        case .pdfsAndDocs: return L10n.t("PDF", "PDFs")
        case .audio: return L10n.t("录音", "Audio")
        case .otherFiles: return L10n.t("文件", "Files")
        }
    }

    var iconName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .photosAndScans: return "photo.on.rectangle"
        case .sketches: return "scribble.variable"
        case .pdfsAndDocs: return "doc.richtext"
        case .audio: return "waveform"
        case .otherFiles: return "doc"
        }
    }

    var attachmentKind: AttachmentKind? {
        switch self {
        case .all: return nil
        case .photosAndScans: return .image
        case .sketches: return .sketch
        case .pdfsAndDocs: return .pdf
        case .audio: return .audio
        case .otherFiles: return .file
        }
    }

    static func from(_ kind: AttachmentKind?) -> AttachmentFilterTab {
        switch kind {
        case nil: return .all
        case .image: return .photosAndScans
        case .sketch: return .sketches
        case .pdf: return .pdfsAndDocs
        case .audio: return .audio
        case .file: return .otherFiles
        }
    }

}

private enum AttachmentBrowserFormatters {
    static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private static let zhDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh-Hans")
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    private static let enDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en")
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    static func dateString(_ date: Date, isEnglish: Bool) -> String {
        (isEnglish ? enDateFormatter : zhDateFormatter).string(from: date)
    }

    static func byteSize(_ bytes: Int64) -> String {
        byteFormatter.string(fromByteCount: max(0, bytes))
    }
}

private struct AttachmentPreviewTaskKey: Equatable {
    let attachmentId: UUID
    let url: URL
    let kind: AttachmentKind
    let revision: UInt64
}

private struct AttachmentBrowserTile: View {
    let attachment: Attachment
    let fileURL: URL
    let noteTitle: String
    let accentColor: Color
    let isSelected: Bool
    let isEnglish: Bool
    let onQuickLook: () -> Void
    let onJumpToNote: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    let onRequestDelete: () -> Void

    @State private var previewImage: NSImage?
    @State private var pdfPageCount: Int?
    @State private var previewRevision: UInt64 = 0
    @State private var isHovered = false

    var body: some View {
        let request = AttachmentPreviewTaskKey(
            attachmentId: attachment.id, url: fileURL, kind: attachment.kind, revision: previewRevision
        )
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                // The grid owns the preview size. Aspect-fill artwork only draws inside its overlay.
                Color(nsColor: .textBackgroundColor)
                    .frame(height: 132)
                    .frame(maxWidth: .infinity)
                    .overlay {
                        previewContent
                            .allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        if attachment.kind == .pdf, previewImage != nil {
                            Text("PDF")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                                .padding(7)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isHovered && !isSelected ? AexusTokens.hoverFill.opacity(0.55) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected ? accentColor : (isHovered ? accentColor.opacity(0.48) : Color(nsColor: .separatorColor).opacity(0.55)),
                                lineWidth: isSelected ? 1.4 : 1
                            )
                    )

                if isHovered {
                    HStack(spacing: 4) {
                        tileOverlayButton("eye", help: L10n.t("预览", "Quick Look"), action: onQuickLook)
                        tileOverlayButton("doc.text", help: L10n.t("打开源笔记", "Open Source Note"), action: onJumpToNote)
                        tileOverlayButton("trash", help: L10n.t("删除附件", "Delete Attachment"), isDestructive: true, action: onRequestDelete)
                    }
                    .padding(7)
                    .transition(.opacity)
                } else if attachment.ocrText?.isEmpty == false {
                    Image(systemName: "doc.text.viewfinder")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(Color.black.opacity(0.55), in: Circle())
                        .padding(7)
                }
            }
            .shadow(
                color: Color.black.opacity(isHovered ? 0.09 : 0.04),
                radius: isHovered ? 6 : 3,
                y: isHovered ? 2 : 1
            )
            .animation(AexusMotion.microHover, value: isHovered)

            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.filename)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Button {
                    onJumpToNote()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "note.text")
                            .font(.system(size: 9.5))
                        Text(noteTitle.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : noteTitle)
                            .font(.system(size: 11))
                            .lineLimit(1)
                    }
                    .foregroundStyle(colorScheme == .dark ? accentColor : Color(.sRGB, red: 0.58, green: 0.39, blue: 0.02, opacity: 1.0))
                }
                .buttonStyle(.plain)
                .aexusPointingHand()

                HStack(spacing: 6) {
                    Text(AttachmentBrowserFormatters.byteSize(attachment.byteSize))
                    Text("•")
                    Text(AttachmentBrowserFormatters.dateString(attachment.createdAt, isEnglish: isEnglish))
                    if let pdfPageCount {
                        Text(L10n.t("• \(pdfPageCount) 页", "• \(pdfPageCount)p"))
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .onHover { isHovered = $0 }
        .onReceive(NotificationCenter.default.publisher(
            for: AexusRenderCache.didInvalidateNotification, object: AexusRenderCache.shared
        )) { notification in
            guard let invalidation = notification.userInfo?[AexusRenderCache.invalidationUserInfoKey] as? AexusRenderCache.Invalidation,
                  invalidation.affects(fileURL) else { return }
            previewRevision &+= 1
        }
        .task(id: request) {
            await loadPreview(request)
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch attachment.kind {
        case .image, .sketch:
            if let previewImage {
                Image(nsImage: previewImage)
                    .resizable()
                    .scaledToFill()
            } else {
                fallbackSymbolView(
                    attachment.kind == .sketch ? "scribble.variable" : "photo",
                    badge: attachment.kind == .sketch ? L10n.t("手绘", "SKETCH") : L10n.t("图片", "IMAGE")
                )
            }

        case .pdf:
            if let previewImage {
                Image(nsImage: previewImage)
                    .resizable()
                    .scaledToFill()
            } else {
                fallbackSymbolView("doc.richtext", badge: "PDF")
            }

        case .audio:
            ZStack {
                LinearGradient(
                    colors: [accentColor.opacity(0.18), accentColor.opacity(0.05)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(accentColor)
                    Text(fileURL.pathExtension.isEmpty ? L10n.t("音频", "AUDIO") : fileURL.pathExtension.uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(0.15), in: Capsule())
                }
            }

        case .file:
            let icon = FileManager.default.fileExists(atPath: fileURL.path)
                ? NSWorkspace.shared.icon(forFile: fileURL.path)
                : nil
            VStack(spacing: 6) {
                if let icon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 48, height: 48)
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                }
                let ext = fileURL.pathExtension.uppercased()
                if !ext.isEmpty {
                    Text(ext)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
            }
        }
    }

    private func fallbackSymbolView(_ systemName: String, badge: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: systemName)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text(badge)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.07), in: Capsule())
        }
    }

    private func tileOverlayButton(_ systemName: String, help: String, isDestructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isDestructive ? Color.red : Color.white)
                .frame(width: 25, height: 25)
                .background(.ultraThinMaterial, in: Circle())
                .background(Color.black.opacity(0.45), in: Circle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 12.5))
        .aexusPointingHand()
        .help(help)
    }

    @MainActor
    private func loadPreview(_ request: AttachmentPreviewTaskKey) async {
        guard !Task.isCancelled, previewRevision == request.revision else { return }
        let kind = request.kind
        let url = request.url

        if kind == .image || kind == .sketch {
            if let warm = AexusRenderCache.shared.peekThumbnail(for: url, maxPixelSize: 360, scale: 2.0) {
                previewImage = warm
            }
            let loaded = await AexusRenderCache.shared.thumbnailAsync(for: url, maxPixelSize: 360, scale: 2.0)
            guard !Task.isCancelled, previewRevision == request.revision else { return }
            previewImage = loaded
            pdfPageCount = nil
            return
        }

        guard kind == .pdf else {
            previewImage = nil
            pdfPageCount = nil
            return
        }
        let worker = Task.detached(priority: .utility) { () -> (NSImage?, Int?) in
            guard !Task.isCancelled, FileManager.default.fileExists(atPath: url.path) else {
                return (nil, nil)
            }
            let pageCount = PDFDocument(url: url)?.pageCount
            guard !Task.isCancelled else { return (nil, nil) }
            let thumb = AexusRenderCache.shared.pdfThumbnail(for: url, pageIndex: 0, maxDimension: 360, scale: 2.0)
            return (thumb, pageCount)
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }

        guard !Task.isCancelled, previewRevision == request.revision else { return }
        previewImage = result.0
        pdfPageCount = result.1
    }
}
