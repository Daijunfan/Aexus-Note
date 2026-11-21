import SwiftUI
import AppKit
import PDFKit
import AexusCore

/// Authentic macOS Apple Notes Attachment Browser with category tabs, search (including OCR text),
/// rich thumbnail grid, Quick Look, Jump to Note, and deletion.
public struct AttachmentBrowserView: View {
    public let attachments: [Attachment]
    public let notesById: [UUID: Note]
    public let attachmentStore: AttachmentStore
    public let accentColor: Color
    public let onJumpToNote: (UUID) -> Void
    public let onQuickLook: (URL) -> Void
    public let onDeleteAttachment: (Attachment) -> Void
    public let externalCategoryFilter: Binding<AttachmentKind?>?

    @State private var activeTab: AttachmentFilterTab = .all
    @State private var searchQuery: String = ""
    @State private var selectedAttachmentId: UUID?
    @State private var hoveredAttachmentId: UUID?
    @State private var attachmentPendingDelete: Attachment?
    @FocusState private var isGridFocused: Bool

    private let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 180, maximum: 225), spacing: 16, alignment: .top)
    ]

    public init(
        attachments: [Attachment],
        notesById: [UUID: Note],
        attachmentStore: AttachmentStore,
        accentColor: Color,
        onJumpToNote: @escaping (UUID) -> Void,
        onQuickLook: @escaping (URL) -> Void,
        onDeleteAttachment: @escaping (Attachment) -> Void,
        externalCategoryFilter: Binding<AttachmentKind?>? = nil
    ) {
        self.attachments = attachments
        self.notesById = notesById
        self.attachmentStore = attachmentStore
        self.accentColor = accentColor
        self.onJumpToNote = onJumpToNote
        self.onQuickLook = onQuickLook
        self.onDeleteAttachment = onDeleteAttachment
        self.externalCategoryFilter = externalCategoryFilter
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            HairlineDivider(axis: .horizontal)
            contentArea
            if let selected = selectedAttachment {
                HairlineDivider(axis: .horizontal)
                selectionFooterBar(for: selected)
            }
        }
        .background(AppleNotesTheme.notesListBackground)
        .onAppear {
            if let externalKind = externalCategoryFilter?.wrappedValue {
                syncFromExternalFilter(externalKind)
            } else if externalCategoryFilter != nil {
                syncFromExternalFilter(nil)
            }
        }
        .onChange(of: externalCategoryFilter?.wrappedValue) { _, newKind in
            guard externalCategoryFilter != nil else { return }
            syncFromExternalFilter(newKind)
        }
        .onChange(of: activeTab) { _, newTab in
            guard let external = externalCategoryFilter else { return }
            let targetKind = newTab.attachmentKind
            if external.wrappedValue != targetKind {
                external.wrappedValue = targetKind
            }
        }
        .confirmationDialog(
            "Delete Attachment?",
            isPresented: Binding(
                get: { attachmentPendingDelete != nil },
                set: { if !$0 { attachmentPendingDelete = nil } }
            ),
            presenting: attachmentPendingDelete
        ) { target in
            Button("Delete Attachment", role: .destructive) {
                onDeleteAttachment(target)
                if selectedAttachmentId == target.id {
                    selectedAttachmentId = nil
                }
                attachmentPendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                attachmentPendingDelete = nil
            }
        } message: { target in
            Text("“\(target.filename)” will be permanently removed from your notes library.")
        }
    }

    // MARK: - Header & Filters

    private var headerBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Attachments")
                        .font(.title3.weight(.semibold))
                    Text("\(filteredAttachments.count) \(filteredAttachments.count == 1 ? "item" : "items") • \(formattedTotalBytes)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("Search attachments or OCR text…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(width: 240)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.75)
                )
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AttachmentFilterTab.allCases) { tab in
                        let count = countForTab(tab)
                        let isActive = activeTab == tab
                        Button {
                            activeTab = tab
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: tab.iconName)
                                    .font(.system(size: 11.5, weight: .medium))
                                Text(tab.title)
                                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                                Text("\(count)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        isActive ? Color.black.opacity(0.14) : Color.primary.opacity(0.08),
                                        in: Capsule()
                                    )
                            }
                            .foregroundStyle(isActive ? Color.black.opacity(0.88) : Color.primary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                isActive ? accentColor : Color(nsColor: .controlBackgroundColor),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isActive ? Color.clear : Color(nsColor: .separatorColor).opacity(0.55),
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Grid Content

    @ViewBuilder
    private var contentArea: some View {
        if filteredAttachments.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: activeTab.iconName)
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(attachments.isEmpty ? "No Attachments Yet" : "No Matching Attachments")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(
                    attachments.isEmpty
                        ? "Images, PDFs, sketches, audio recordings, and files added to your notes will appear here."
                        : "Try switching filter tabs or clearing your search query."
                )
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

                if !searchQuery.isEmpty || activeTab != .all {
                    Button("Reset Filters") {
                        searchQuery = ""
                        activeTab = .all
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 18) {
                    ForEach(filteredAttachments) { attachment in
                        let url = attachmentStore.fileURL(for: attachment)
                        let noteTitle = notesById[attachment.noteId]?.title ?? "Unknown Note"
                        AttachmentBrowserTile(
                            attachment: attachment,
                            fileURL: url,
                            noteTitle: noteTitle,
                            accentColor: accentColor,
                            isSelected: selectedAttachmentId == attachment.id,
                            isHovered: hoveredAttachmentId == attachment.id,
                            onQuickLook: { onQuickLook(url) },
                            onJumpToNote: { onJumpToNote(attachment.noteId) },
                            onRequestDelete: { attachmentPendingDelete = attachment }
                        )
                        .onHover { hovering in
                            hoveredAttachmentId = hovering ? attachment.id : (hoveredAttachmentId == attachment.id ? nil : hoveredAttachmentId)
                        }
                        .onTapGesture(count: 2) {
                            selectedAttachmentId = attachment.id
                            isGridFocused = true
                            onQuickLook(url)
                        }
                        .onTapGesture(count: 1) {
                            selectedAttachmentId = attachment.id
                            isGridFocused = true
                        }
                        .contextMenu {
                            Button {
                                onQuickLook(url)
                            } label: {
                                Label("Quick Look", systemImage: "eye")
                            }

                            Button {
                                onJumpToNote(attachment.noteId)
                            } label: {
                                Label("Show in Note", systemImage: "doc.text")
                            }

                            Button {
                                if FileManager.default.fileExists(atPath: url.path) {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                            } label: {
                                Label("Reveal in Finder", systemImage: "folder")
                            }

                            Divider()

                            Button(role: .destructive) {
                                attachmentPendingDelete = attachment
                            } label: {
                                Label("Delete Attachment", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(20)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isGridFocused)
            .onKeyPress(.space) {
                guard let selected = selectedAttachment else { return .ignored }
                onQuickLook(attachmentStore.fileURL(for: selected))
                return .handled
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
                    if let ocr = attachment.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
                        Label("OCR Indexed", systemImage: "doc.text.viewfinder")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(accentColor.opacity(0.14), in: Capsule())
                    }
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
                Label("Quick Look", systemImage: "eye")
            }
            .controlSize(.small)

            Button {
                onJumpToNote(attachment.noteId)
            } label: {
                Label("Show in Note", systemImage: "doc.text")
            }
            .controlSize(.small)

            Button(role: .destructive) {
                attachmentPendingDelete = attachment
            } label: {
                Image(systemName: "trash")
            }
            .controlSize(.small)
            .help("Delete Attachment")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Filtering

    private var visibleAttachments: [Attachment] {
        // Hide attachments whose owning note is locked or soft-deleted when note metadata is provided.
        attachments.filter { att in
            if let note = notesById[att.noteId] {
                return !note.isLocked && !note.isDeleted
            }
            return true
        }
    }

    private var filteredAttachments: [Attachment] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return visibleAttachments.filter { att in
            guard activeTab.matches(att.kind) else { return false }
            guard !trimmed.isEmpty else { return true }
            if att.filename.localizedCaseInsensitiveContains(trimmed) { return true }
            if att.mimeType.localizedCaseInsensitiveContains(trimmed) { return true }
            if let ocr = att.ocrText, ocr.localizedCaseInsensitiveContains(trimmed) { return true }
            if let noteTitle = notesById[att.noteId]?.title, noteTitle.localizedCaseInsensitiveContains(trimmed) { return true }
            return false
        }
    }

    private var selectedAttachment: Attachment? {
        guard let id = selectedAttachmentId else { return nil }
        return filteredAttachments.first(where: { $0.id == id })
    }

    private var formattedTotalBytes: String {
        let total = filteredAttachments.reduce(Int64(0)) { $0 + max(0, $1.byteSize) }
        return AttachmentBrowserFormatters.byteSize(total)
    }

    private func countForTab(_ tab: AttachmentFilterTab) -> Int {
        visibleAttachments.filter { tab.matches($0.kind) }.count
    }

    private func syncFromExternalFilter(_ kind: AttachmentKind?) {
        let mapped = AttachmentFilterTab.from(kind)
        if activeTab != mapped {
            activeTab = mapped
        }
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
        case .all: return "All"
        case .photosAndScans: return "Photos & Scans"
        case .sketches: return "Sketches"
        case .pdfsAndDocs: return "PDFs"
        case .audio: return "Audio"
        case .otherFiles: return "Files"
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

    func matches(_ kind: AttachmentKind) -> Bool {
        switch self {
        case .all: return true
        case .photosAndScans: return kind == .image
        case .sketches: return kind == .sketch
        case .pdfsAndDocs: return kind == .pdf
        case .audio: return kind == .audio
        case .otherFiles: return kind == .file
        }
    }
}

private enum AttachmentBrowserFormatters {
    static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .none
        return df
    }()

    static func byteSize(_ bytes: Int64) -> String {
        byteFormatter.string(fromByteCount: max(0, bytes))
    }
}

private struct AttachmentBrowserTile: View {
    let attachment: Attachment
    let fileURL: URL
    let noteTitle: String
    let accentColor: Color
    let isSelected: Bool
    let isHovered: Bool
    let onQuickLook: () -> Void
    let onJumpToNote: () -> Void
    let onRequestDelete: () -> Void

    @State private var previewImage: NSImage?
    @State private var pdfPageCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                previewContent
                    .frame(height: 132)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected ? accentColor : (isHovered ? accentColor.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.55)),
                                lineWidth: isSelected ? 2.5 : 1
                            )
                    )

                if isHovered {
                    HStack(spacing: 4) {
                        tileOverlayButton("eye", help: "Quick Look", action: onQuickLook)
                        tileOverlayButton("doc.text", help: "Show in Note", action: onJumpToNote)
                        tileOverlayButton("trash", help: "Delete Attachment", isDestructive: true, action: onRequestDelete)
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
            .animation(.easeOut(duration: 0.12), value: isHovered)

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
                        Text(noteTitle.isEmpty ? "Untitled Note" : noteTitle)
                            .font(.system(size: 11))
                            .lineLimit(1)
                    }
                    .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    Text(AttachmentBrowserFormatters.byteSize(attachment.byteSize))
                    Text("•")
                    Text(AttachmentBrowserFormatters.dateFormatter.string(from: attachment.createdAt))
                    if let pdfPageCount {
                        Text("• \(pdfPageCount)p")
                    }
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .task(id: attachment.id) {
            await loadPreview()
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        switch attachment.kind {
        case .image, .sketch:
            if let previewImage {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                fallbackSymbolView(attachment.kind == .sketch ? "scribble.variable" : "photo", badge: attachment.kind.displayName.uppercased())
            }

        case .pdf:
            if let previewImage {
                ZStack(alignment: .bottomLeading) {
                    Image(nsImage: previewImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()

                    Text("PDF")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                        .padding(7)
                }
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
                    Text(fileURL.pathExtension.isEmpty ? "AUDIO" : fileURL.pathExtension.uppercased())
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
                .frame(width: 24, height: 24)
                .background(Color.black.opacity(0.62), in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func loadPreview() async {
        let kind = attachment.kind
        let url = fileURL

        let result: (NSImage?, Int?) = await Task.detached(priority: .utility) {
            guard FileManager.default.fileExists(atPath: url.path) else {
                return (nil, nil)
            }
            switch kind {
            case .image, .sketch:
                return (NSImage(contentsOf: url), nil)
            case .pdf:
                guard let pdf = PDFDocument(url: url) else { return (nil, nil) }
                let thumb = pdf.page(at: 0)?.thumbnail(of: NSSize(width: 360, height: 280), for: .cropBox)
                return (thumb, pdf.pageCount)
            case .audio, .file:
                return (nil, nil)
            }
        }.value

        await MainActor.run {
            previewImage = result.0
            pdfPageCount = result.1
        }
    }
}
