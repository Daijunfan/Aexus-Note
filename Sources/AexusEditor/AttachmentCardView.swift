import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers
import AexusCore

// MARK: - Attachment Locator & Formatting Helpers

/// Resolved on-disk attachment file metadata discovered from `AttachmentStore`.
public struct ResolvedAttachmentFile: Hashable, Sendable {
    public let attachmentId: UUID
    public let noteId: UUID
    public let fileURL: URL
    public let filename: String
    public let fileExtension: String
    public let byteSize: Int64
    public let kind: AttachmentKind

    public init(
        attachmentId: UUID,
        noteId: UUID,
        fileURL: URL,
        filename: String,
        fileExtension: String,
        byteSize: Int64,
        kind: AttachmentKind
    ) {
        self.attachmentId = attachmentId
        self.noteId = noteId
        self.fileURL = fileURL
        self.filename = filename
        self.fileExtension = fileExtension
        self.byteSize = byteSize
        self.kind = kind
    }
}

/// Locates and inspects stored attachment files in `AttachmentStore` by `(attachmentId, noteId)`.
public enum AttachmentStoreLocator {
    /// Finds the stored file corresponding to `attachmentId` inside `store.directoryURL(for: noteId)`.
    public static func resolve(
        attachmentId: UUID,
        noteId: UUID,
        in store: AttachmentStore
    ) -> ResolvedAttachmentFile? {
        let noteDir = store.directoryURL(for: noteId)
        guard FileManager.default.fileExists(atPath: noteDir.path) else {
            return nil
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: noteDir,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let prefixLower = "\(attachmentId.uuidString.lowercased())-"
        let exactLower = attachmentId.uuidString.lowercased()

        guard let match = entries.first(where: { url in
            let lower = url.lastPathComponent.lowercased()
            return lower.hasPrefix(prefixLower) || lower == exactLower
        }) else {
            return nil
        }

        let resourceValues = try? match.resourceValues(forKeys: Set(keys))
        let byteSize = Int64(resourceValues?.fileSize ?? 0)
        let originalName = originalFilename(from: match.lastPathComponent, attachmentId: attachmentId)
        let ext = URL(fileURLWithPath: originalName).pathExtension.lowercased()
        let kind = inferKind(forFilename: originalName)

        return ResolvedAttachmentFile(
            attachmentId: attachmentId,
            noteId: noteId,
            fileURL: match,
            filename: originalName,
            fileExtension: ext,
            byteSize: byteSize,
            kind: kind
        )
    }

    /// Strips the leading `<UUID>-` prefix applied by `AttachmentStore.saveData`.
    public static func originalFilename(from storedFilename: String, attachmentId: UUID) -> String {
        let prefix = "\(attachmentId.uuidString)-"
        if storedFilename.lowercased().hasPrefix(prefix.lowercased()) {
            let stripped = String(storedFilename.dropFirst(prefix.count))
            return stripped.isEmpty ? storedFilename : stripped
        }
        return storedFilename
    }

    /// Infers `AttachmentKind` from a filename's extension and naming pattern.
    public static func inferKind(forFilename filename: String) -> AttachmentKind {
        let lower = filename.lowercased()
        let ext = URL(fileURLWithPath: lower).pathExtension

        if lower.hasPrefix("sketch-") && ext == "png" {
            return .sketch
        }
        if let utType = ext.isEmpty ? nil : UTType(filenameExtension: ext) {
            if utType.conforms(to: .pdf) { return .pdf }
            if utType.conforms(to: .image) { return .image }
            if utType.conforms(to: .audio) { return .audio }
        }
        switch ext {
        case "pdf":
            return .pdf
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp", "svg":
            return .image
        case "m4a", "mp3", "wav", "aac", "aiff", "caf", "flac":
            return .audio
        default:
            return .file
        }
    }

    /// Formats a byte size deterministically using decimal macOS Finder units (`B`, `KB`, `MB`, `GB`).
    public static func formatByteSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let locale = Locale(identifier: "en_US_POSIX")
        if bytes < 1_000 {
            return "\(bytes) B"
        } else if bytes < 1_000_000 {
            return String(format: "%.1f KB", locale: locale, Double(bytes) / 1_000.0)
        } else if bytes < 1_000_000_000 {
            return String(format: "%.1f MB", locale: locale, Double(bytes) / 1_000_000.0)
        } else {
            return String(format: "%.2f GB", locale: locale, Double(bytes) / 1_000_000_000.0)
        }
    }

    /// Formats a PDF page count label (`"1 page"`, `"12 pages"`).
    public static func formatPageCount(_ count: Int) -> String {
        let safe = max(0, count)
        return safe == 1 ? "1 page" : "\(safe) pages"
    }
}

// MARK: - Web Bookmark Helpers

/// Pure URL normalization and display formatting helpers for `WebBookmarkCardView`.
public enum WebBookmarkHelpers {
    /// Normalizes a user-supplied URL string, adding `https://` when no scheme is present.
    public static func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return nil
        }

        if let direct = URL(string: trimmed), let scheme = direct.scheme, !scheme.isEmpty {
            let lowerScheme = scheme.lowercased()
            if lowerScheme == "http" || lowerScheme == "https" {
                guard let host = direct.host, !host.isEmpty else { return nil }
                return direct
            }
            if lowerScheme == "mailto" {
                return trimmed.count > "mailto:".count ? direct : nil
            }
            if lowerScheme == "file" {
                return !direct.path.isEmpty ? direct : nil
            }
            if let host = direct.host, !host.isEmpty {
                return direct
            }
        }

        guard let withScheme = URL(string: "https://\(trimmed)"),
              let host = withScheme.host,
              host.contains(".") else {
            return nil
        }
        return withScheme
    }

    /// Extracts a clean display domain (stripping a leading `www.`).
    public static func displayDomain(from raw: String) -> String {
        guard let url = normalizedURL(from: raw), let host = url.host, !host.isEmpty else {
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let lower = host.lowercased()
        if lower.hasPrefix("www.") {
            return String(lower.dropFirst(4))
        }
        return lower
    }

    /// Chooses the best display title (explicit title if non-empty, otherwise display domain, otherwise raw URL).
    public static func displayTitle(title: String?, url: String) -> String {
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        let domain = displayDomain(from: url)
        return domain.isEmpty ? url : domain
    }

    /// Returns a compact readable URL string omitting `https://`, `http://`, and trailing `/`.
    public static func compactURLDisplay(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleaned = trimmed
        for prefix in ["https://www.", "http://www.", "https://", "http://"] {
            if cleaned.lowercased().hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        return cleaned
    }
}

// MARK: - AttachmentCardView

/// Inline macOS attachment card supporting Images (Small/Large + Quick Look + Reveal in Finder),
/// PDFs (inline `PDFKit` preview + page count + Compact/Expanded toggle),
/// and Generic Files (`NSWorkspace` icon + size + Quick Look + Reveal in Finder).
public struct AttachmentCardView: View {
    public let attachmentId: UUID
    public let noteId: UUID
    @Binding public var displaySize: AttachmentDisplaySize
    public let attachmentStore: AttachmentStore
    public let isReadOnly: Bool
    public let onQuickLook: ((URL) -> Void)?
    public let onDeleteBlock: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    @State private var resolvedFile: ResolvedAttachmentFile?
    @State private var hasLoaded = false
    @State private var loadedImage: NSImage?
    @State private var imagePixelSize: CGSize?
    @State private var pdfDocument: PDFDocument?
    @State private var pdfThumbnail: NSImage?
    @State private var currentPDFPage: Int = 1
    @State private var isHovering = false

    private let accentGold = Color(red: 0.898, green: 0.663, blue: 0.0)

    public init(
        attachmentId: UUID,
        noteId: UUID,
        displaySize: Binding<AttachmentDisplaySize>,
        attachmentStore: AttachmentStore,
        isReadOnly: Bool = false,
        onQuickLook: ((URL) -> Void)? = nil,
        onDeleteBlock: (() -> Void)? = nil
    ) {
        self.attachmentId = attachmentId
        self.noteId = noteId
        self._displaySize = displaySize
        self.attachmentStore = attachmentStore
        self.isReadOnly = isReadOnly
        self.onQuickLook = onQuickLook
        self.onDeleteBlock = onDeleteBlock
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(nsColor: .controlBackgroundColor)
            : Color(nsColor: .windowBackgroundColor)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.11)
    }

    public var body: some View {
        Group {
            if let file = resolvedFile {
                switch file.kind {
                case .image, .sketch:
                    imageAttachmentView(file: file)
                case .pdf:
                    pdfAttachmentView(file: file)
                case .file, .audio:
                    genericFileAttachmentView(file: file)
                }
            } else if hasLoaded {
                missingAttachmentView
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(.vertical, 6)
        .onHover { hovering in
            isHovering = hovering
        }
        .onAppear {
            loadAttachment()
        }
        .onChange(of: attachmentId) { _, _ in
            loadAttachment()
        }
        .onChange(of: noteId) { _, _ in
            loadAttachment()
        }
    }

    // MARK: - Image / Sketch Card

    @ViewBuilder
    private func imageAttachmentView(file: ResolvedAttachmentFile) -> some View {
        if displaySize == .large {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    if let nsImage = loadedImage {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 420)
                            .background(
                                colorScheme == .dark
                                    ? Color.black.opacity(0.25)
                                    : Color.black.opacity(0.025)
                            )
                            .onTapGesture(count: 2) {
                                triggerQuickLook(file.fileURL)
                            }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                            Text("Unable to decode image preview")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 120)
                    }

                    // Hover floating action pill
                    if isHovering {
                        HStack(spacing: 6) {
                            if !isReadOnly {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        displaySize = .small
                                    }
                                } label: {
                                    Image(systemName: "rectangle.compress.vertical")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .buttonStyle(.plain)
                                .help("View as Small")
                            }

                            Button {
                                triggerQuickLook(file.fileURL)
                            } label: {
                                Image(systemName: "eye")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .help("Quick Look")

                            Button {
                                revealInFinder(file.fileURL)
                            } label: {
                                Image(systemName: "folder")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .help("Reveal in Finder")

                            if !isReadOnly, let onDeleteBlock {
                                Button(role: .destructive, action: onDeleteBlock) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                                .help("Delete Attachment")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(borderColor, lineWidth: 0.75))
                        .padding(10)
                        .transition(.opacity)
                    }
                }

                Divider()

                // Caption footer
                HStack(spacing: 8) {
                    Image(systemName: file.kind == .sketch ? "scribble" : "photo")
                        .font(.system(size: 11.5))
                        .foregroundStyle(accentGold)
                    Text(file.filename)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    if let px = imagePixelSize, px.width > 0, px.height > 0 {
                        Text("\(Int(px.width)) × \(Int(px.height))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Text("• \(AttachmentStoreLocator.formatByteSize(file.byteSize))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()

                    if !isReadOnly {
                        Button("Small") {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                displaySize = .small
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(cardBackground)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .contextMenu {
                imageContextMenu(file: file)
            }
        } else {
            // Small compact image card
            HStack(spacing: 12) {
                Group {
                    if let nsImage = loadedImage {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Color.secondary.opacity(0.12)
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(borderColor, lineWidth: 0.75)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(file.filename)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let px = imagePixelSize, px.width > 0, px.height > 0 {
                            Text("\(Int(px.width)) × \(Int(px.height))")
                            Text("•")
                        }
                        Text(AttachmentStoreLocator.formatByteSize(file.byteSize))
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    if !isReadOnly {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                displaySize = .large
                            }
                        } label: {
                            Image(systemName: "rectangle.expand.vertical")
                                .font(.system(size: 12.5))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("View as Large")
                    }

                    Button {
                        triggerQuickLook(file.fileURL)
                    } label: {
                        Image(systemName: "eye")
                            .font(.system(size: 12.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Quick Look")

                    Button {
                        revealInFinder(file.fileURL)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 12.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reveal in Finder")

                    if !isReadOnly, let onDeleteBlock {
                        Button(role: .destructive, action: onDeleteBlock) {
                            Image(systemName: "trash")
                                .font(.system(size: 12.5))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Delete Attachment")
                    }
                }
            }
            .padding(10)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .onTapGesture(count: 2) {
                triggerQuickLook(file.fileURL)
            }
            .contextMenu {
                imageContextMenu(file: file)
            }
        }
    }

    @ViewBuilder
    private func imageContextMenu(file: ResolvedAttachmentFile) -> some View {
        if !isReadOnly {
            Button(displaySize == .large ? "View as Small" : "View as Large") {
                displaySize = (displaySize == .large ? .small : .large)
            }
        }
        Button("Quick Look") {
            triggerQuickLook(file.fileURL)
        }
        Button("Reveal in Finder") {
            revealInFinder(file.fileURL)
        }
        if let nsImage = loadedImage {
            Button("Copy Image") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([nsImage])
            }
        }
        if !isReadOnly, let onDeleteBlock {
            Divider()
            Button("Delete Attachment", role: .destructive, action: onDeleteBlock)
        }
    }

    // MARK: - PDF Card

    @ViewBuilder
    private func pdfAttachmentView(file: ResolvedAttachmentFile) -> some View {
        let totalPages = pdfDocument?.pageCount ?? 0

        if displaySize == .large {
            VStack(spacing: 0) {
                // PDF Header Bar
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.red)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.filename)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text("\(AttachmentStoreLocator.formatPageCount(totalPages)) • \(AttachmentStoreLocator.formatByteSize(file.byteSize))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if totalPages > 1 {
                        HStack(spacing: 4) {
                            Button {
                                currentPDFPage = max(1, currentPDFPage - 1)
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(currentPDFPage <= 1)

                            Text("\(currentPDFPage) / \(totalPages)")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)

                            Button {
                                currentPDFPage = min(totalPages, currentPDFPage + 1)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(currentPDFPage >= totalPages)
                        }
                    }

                    if !isReadOnly {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                displaySize = .small
                            }
                        } label: {
                            Label("Compact", systemImage: "rectangle.compress.vertical")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Button {
                        triggerQuickLook(file.fileURL)
                    } label: {
                        Image(systemName: "eye")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Quick Look")

                    Button {
                        revealInFinder(file.fileURL)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Reveal in Finder")

                    if !isReadOnly, let onDeleteBlock {
                        Button(role: .destructive, action: onDeleteBlock) {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Delete PDF")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(cardBackground)

                Divider()

                // Inline PDFKit PDFView
                if let pdfDocument {
                    InlinePDFKitView(document: pdfDocument, currentPage: $currentPDFPage)
                        .frame(height: 440)
                } else {
                    Text("Unable to render PDF document.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 120)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .contextMenu {
                pdfContextMenu(file: file)
            }
        } else {
            // Compact PDF Card
            HStack(spacing: 12) {
                Group {
                    if let thumb = pdfThumbnail {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Color.red.opacity(0.10)
                            Image(systemName: "doc.richtext.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.red)
                        }
                    }
                }
                .frame(width: 48, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(borderColor, lineWidth: 0.75)
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("PDF")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                        Text(file.filename)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                    }
                    Text("\(AttachmentStoreLocator.formatPageCount(totalPages)) • \(AttachmentStoreLocator.formatByteSize(file.byteSize))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    if !isReadOnly {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                displaySize = .large
                            }
                        } label: {
                            Label("Expand", systemImage: "rectangle.expand.vertical")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        triggerQuickLook(file.fileURL)
                    } label: {
                        Image(systemName: "eye")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Quick Look")

                    Button {
                        revealInFinder(file.fileURL)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reveal in Finder")

                    if !isReadOnly, let onDeleteBlock {
                        Button(role: .destructive, action: onDeleteBlock) {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Delete PDF")
                    }
                }
            }
            .padding(10)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .onTapGesture(count: 2) {
                triggerQuickLook(file.fileURL)
            }
            .contextMenu {
                pdfContextMenu(file: file)
            }
        }
    }

    @ViewBuilder
    private func pdfContextMenu(file: ResolvedAttachmentFile) -> some View {
        if !isReadOnly {
            Button(displaySize == .large ? "View as Compact" : "View as Expanded") {
                displaySize = (displaySize == .large ? .small : .large)
            }
        }
        Button("Quick Look") {
            triggerQuickLook(file.fileURL)
        }
        Button("Reveal in Finder") {
            revealInFinder(file.fileURL)
        }
        Button("Open in Default App") {
            NSWorkspace.shared.open(file.fileURL)
        }
        if !isReadOnly, let onDeleteBlock {
            Divider()
            Button("Delete Attachment", role: .destructive, action: onDeleteBlock)
        }
    }

    // MARK: - Generic File Card

    private func genericFileAttachmentView(file: ResolvedAttachmentFile) -> some View {
        let icon = NSWorkspace.shared.icon(forFile: file.fileURL.path)

        return HStack(spacing: 12) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(file.filename)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if !file.fileExtension.isEmpty {
                        Text(file.fileExtension.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                    }
                    Text(AttachmentStoreLocator.formatByteSize(file.byteSize))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 6) {
                Button {
                    triggerQuickLook(file.fileURL)
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Quick Look")

                Button {
                    revealInFinder(file.fileURL)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Reveal in Finder")

                if !isReadOnly, let onDeleteBlock {
                    Button(role: .destructive, action: onDeleteBlock) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Delete Attachment")
                }
            }
        }
        .padding(11)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .onTapGesture(count: 2) {
            triggerQuickLook(file.fileURL)
        }
        .contextMenu {
            Button("Quick Look") {
                triggerQuickLook(file.fileURL)
            }
            Button("Open in Default App") {
                NSWorkspace.shared.open(file.fileURL)
            }
            Button("Reveal in Finder") {
                revealInFinder(file.fileURL)
            }
            if !isReadOnly, let onDeleteBlock {
                Divider()
                Button("Delete Attachment", role: .destructive, action: onDeleteBlock)
            }
        }
    }

    // MARK: - Missing Attachment Fallback

    private var missingAttachmentView: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.questionmark")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Attachment Unavailable")
                    .font(.system(size: 13, weight: .semibold))
                Text("ID: \(attachmentId.uuidString.prefix(8))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !isReadOnly, let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Label("Remove", systemImage: "trash")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
    }

    // MARK: - Loading & System Actions

    private func loadAttachment() {
        let found = AttachmentStoreLocator.resolve(attachmentId: attachmentId, noteId: noteId, in: attachmentStore)
        resolvedFile = found
        hasLoaded = true
        loadedImage = nil
        imagePixelSize = nil
        pdfDocument = nil
        pdfThumbnail = nil
        currentPDFPage = 1

        guard let found else { return }

        switch found.kind {
        case .image, .sketch:
            if let img = NSImage(contentsOf: found.fileURL) {
                loadedImage = img
                if let rep = img.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
                    imagePixelSize = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                } else {
                    imagePixelSize = img.size
                }
            }
        case .pdf:
            if let doc = PDFDocument(url: found.fileURL) {
                pdfDocument = doc
                pdfThumbnail = doc.page(at: 0)?.thumbnail(of: NSSize(width: 96, height: 120), for: .cropBox)
            }
        case .file, .audio:
            break
        }
    }

    private func triggerQuickLook(_ url: URL) {
        if let onQuickLook {
            onQuickLook(url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - Inline PDFKit NSViewRepresentable

private struct InlinePDFKitView: NSViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = .textBackgroundColor
        pdfView.document = document

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.pageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )
        return pdfView
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        context.coordinator.parent = self

        if nsView.document !== document {
            nsView.document = document
        }

        let targetIndex = max(0, min(currentPage - 1, max(0, document.pageCount - 1)))
        if let current = nsView.currentPage,
           document.index(for: current) != targetIndex,
           let targetPage = document.page(at: targetIndex) {
            nsView.go(to: targetPage)
        }
    }

    static func dismantleNSView(_ nsView: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator, name: .PDFViewPageChanged, object: nsView)
    }

    final class Coordinator: NSObject {
        var parent: InlinePDFKitView

        init(parent: InlinePDFKitView) {
            self.parent = parent
        }

        @objc func pageChanged(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView,
                  let doc = pdfView.document,
                  let page = pdfView.currentPage else {
                return
            }
            let pageOneBased = doc.index(for: page) + 1
            if parent.currentPage != pageOneBased {
                DispatchQueue.main.async {
                    self.parent.currentPage = pageOneBased
                }
            }
        }
    }
}

// MARK: - WebBookmarkCardView

/// Rich Apple Notes-style inline web bookmark preview card with domain badge, title,
/// description, click-to-open in browser, Copy Link, and Delete actions.
public struct WebBookmarkCardView: View {
    public let url: String
    public let title: String?
    public let descriptionText: String?
    public let isReadOnly: Bool
    public let onDeleteBlock: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false
    @State private var copiedRecently = false
    @State private var copyFeedbackTask: DispatchWorkItem?

    private let accentGold = Color(red: 0.898, green: 0.663, blue: 0.0)

    public init(
        url: String,
        title: String?,
        descriptionText: String?,
        isReadOnly: Bool = false,
        onDeleteBlock: (() -> Void)? = nil
    ) {
        self.url = url
        self.title = title
        self.descriptionText = descriptionText
        self.isReadOnly = isReadOnly
        self.onDeleteBlock = onDeleteBlock
    }

    private var resolvedURL: URL? {
        WebBookmarkHelpers.normalizedURL(from: url)
    }

    private var domain: String {
        WebBookmarkHelpers.displayDomain(from: url)
    }

    private var displayTitle: String {
        WebBookmarkHelpers.displayTitle(title: title, url: url)
    }

    private var compactURL: String {
        WebBookmarkHelpers.compactURLDisplay(from: url)
    }

    private var cardBackground: Color {
        if colorScheme == .dark {
            return isHovering
                ? Color(nsColor: .controlBackgroundColor).opacity(1.0)
                : Color(nsColor: .controlBackgroundColor).opacity(0.82)
        } else {
            return isHovering
                ? Color(nsColor: .windowBackgroundColor)
                : Color(nsColor: .controlBackgroundColor).opacity(0.65)
        }
    }

    private var borderColor: Color {
        if isHovering {
            return accentGold.opacity(0.55)
        }
        return colorScheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.11)
    }

    private var domainBadgeColor: Color {
        let palette: [Color] = [
            Color(red: 0.898, green: 0.663, blue: 0.0),
            Color(red: 0.0, green: 0.478, blue: 1.0),
            Color(red: 0.686, green: 0.322, blue: 0.871),
            Color(red: 0.204, green: 0.780, blue: 0.349),
            Color(red: 1.0, green: 0.584, blue: 0.0),
            Color(red: 0.0, green: 0.780, blue: 0.745)
        ]
        let hash = domain.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return palette[Int(hash.magnitude % UInt(palette.count))]
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // Left Safari / Domain badge
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(domainBadgeColor.opacity(colorScheme == .dark ? 0.22 : 0.14))
                    .frame(width: 46, height: 46)
                Image(systemName: "safari")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(domainBadgeColor)
            }

            // Title, description, domain/URL
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(displayTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                if let descriptionText, !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(descriptionText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Text(compactURL)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            // Quick Actions
            HStack(spacing: 6) {
                Button {
                    copyLink()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copiedRecently ? "checkmark" : "link")
                            .font(.system(size: 11.5, weight: .medium))
                        if copiedRecently {
                            Text("Copied")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(copiedRecently ? accentGold : .secondary)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Copy Link")

                if !isReadOnly, let onDeleteBlock {
                    Button(role: .destructive, action: onDeleteBlock) {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Delete Bookmark")
                }
            }
            .opacity(isHovering || copiedRecently ? 1.0 : 0.72)
        }
        .padding(11)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            openInBrowser()
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .contextMenu {
            Button("Open in Browser") {
                openInBrowser()
            }
            .disabled(resolvedURL == nil)

            Button("Copy Link") {
                copyLink()
            }

            if !isReadOnly, let onDeleteBlock {
                Divider()
                Button("Delete Bookmark", role: .destructive, action: onDeleteBlock)
            }
        }
        .padding(.vertical, 6)
        .onDisappear {
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
        }
    }

    private func openInBrowser() {
        guard let target = resolvedURL else { return }
        NSWorkspace.shared.open(target)
    }

    private func copyLink() {
        let stringToCopy = resolvedURL?.absoluteString ?? url
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(stringToCopy, forType: .string)
        copyFeedbackTask?.cancel()
        withAnimation {
            copiedRecently = true
        }
        let task = DispatchWorkItem {
            withAnimation {
                copiedRecently = false
            }
        }
        copyFeedbackTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: task)
    }
}
