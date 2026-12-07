import SwiftUI
import AppKit
import PDFKit
import ImageIO
import UniformTypeIdentifiers
import AexusCore

/// Resolved on-disk attachment file metadata discovered from `AttachmentStore`.
public struct ResolvedAttachmentFile: Hashable, Sendable {
    public let attachmentId: UUID; public let noteId: UUID; public let fileURL: URL
    public let filename: String; public let fileExtension: String; public let byteSize: Int64; public let kind: AttachmentKind

    public init(attachmentId: UUID, noteId: UUID, fileURL: URL, filename: String, fileExtension: String, byteSize: Int64, kind: AttachmentKind) {
        self.attachmentId = attachmentId; self.noteId = noteId; self.fileURL = fileURL
        self.filename = filename; self.fileExtension = fileExtension; self.byteSize = byteSize; self.kind = kind
    }
}

/// Locates and inspects stored attachment files in `AttachmentStore` by `(attachmentId, noteId)`.
public enum AttachmentStoreLocator {
    public static func resolve(attachmentId: UUID, noteId: UUID, in store: AttachmentStore) -> ResolvedAttachmentFile? {
        let noteDir = store.directoryURL(for: noteId)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard FileManager.default.fileExists(atPath: noteDir.path),
              let entries = try? FileManager.default.contentsOfDirectory(at: noteDir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return nil }
        let exact = attachmentId.uuidString.lowercased(), prefix = "\(exact)-"
        guard let match = entries.first(where: { let l = $0.lastPathComponent.lowercased(); return l.hasPrefix(prefix) || l == exact }) else { return nil }
        let byteSize = Int64((try? match.resourceValues(forKeys: Set(keys)))?.fileSize ?? 0)
        let name = originalFilename(from: match.lastPathComponent, attachmentId: attachmentId)
        return ResolvedAttachmentFile(
            attachmentId: attachmentId, noteId: noteId, fileURL: match, filename: name,
            fileExtension: URL(fileURLWithPath: name).pathExtension.lowercased(), byteSize: byteSize, kind: inferKind(forFilename: name)
        )
    }

    public static func originalFilename(from storedFilename: String, attachmentId: UUID) -> String {
        let prefix = "\(attachmentId.uuidString)-"
        guard storedFilename.lowercased().hasPrefix(prefix.lowercased()) else { return storedFilename }
        let stripped = String(storedFilename.dropFirst(prefix.count))
        return stripped.isEmpty ? storedFilename : stripped
    }

    public static func inferKind(forFilename filename: String) -> AttachmentKind {
        let lower = filename.lowercased(), ext = URL(fileURLWithPath: lower).pathExtension
        if lower.hasPrefix("sketch-") && ext == "png" { return .sketch }
        if let ut = ext.isEmpty ? nil : UTType(filenameExtension: ext) {
            if ut.conforms(to: .pdf) { return .pdf }
            if ut.conforms(to: .image) { return .image }
            if ut.conforms(to: .audio) { return .audio }
        }
        switch ext {
        case "pdf": return .pdf
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp", "svg": return .image
        case "m4a", "mp3", "wav", "aac", "aiff", "caf", "flac": return .audio
        default: return .file
        }
    }

    public static func formatByteSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let loc = Locale(identifier: "en_US_POSIX")
        if bytes < 1_000 { return "\(bytes) B" }
        if bytes < 1_000_000 { return String(format: "%.1f KB", locale: loc, Double(bytes) / 1_000) }
        if bytes < 1_000_000_000 { return String(format: "%.1f MB", locale: loc, Double(bytes) / 1_000_000) }
        return String(format: "%.2f GB", locale: loc, Double(bytes) / 1_000_000_000)
    }

    public static func formatPageCount(_ count: Int) -> String { let s = max(0, count); return s == 1 ? "1 page" : "\(s) pages" }
    public static func localizedPageCount(_ count: Int) -> String { let s = max(0, count); return L10n.t("\(s) 页", s == 1 ? "1 page" : "\(s) pages") }
}

/// Pure URL normalization and display formatting helpers for `WebBookmarkCardView`.
public enum WebBookmarkHelpers {
    public static func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        if let direct = URL(string: trimmed), let scheme = direct.scheme, !scheme.isEmpty {
            switch scheme.lowercased() {
            case "http", "https": return (direct.host?.isEmpty == false) ? direct : nil
            case "mailto": return trimmed.count > "mailto:".count ? direct : nil
            case "file": return !direct.path.isEmpty ? direct : nil
            default: if direct.host?.isEmpty == false { return direct }
            }
        }
        guard let withScheme = URL(string: "https://\(trimmed)"), let host = withScheme.host, host.contains(".") else { return nil }
        return withScheme
    }

    public static func displayDomain(from raw: String) -> String {
        guard let host = normalizedURL(from: raw)?.host, !host.isEmpty else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    public static func displayTitle(title: String?, url: String) -> String {
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        let d = displayDomain(from: url)
        return d.isEmpty ? url : d
    }

    public static func compactURLDisplay(from raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["https://www.", "http://www.", "https://", "http://"] where cleaned.lowercased().hasPrefix(p) {
            cleaned = String(cleaned.dropFirst(p.count)); break
        }
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        return cleaned
    }
}

// MARK: - AttachmentCardView

public struct AttachmentCardView: View {
    public let attachmentId: UUID; public let noteId: UUID
    @Binding public var displaySize: AttachmentDisplaySize
    public let attachmentStore: AttachmentStore; public let isReadOnly: Bool
    public let onQuickLook: ((URL) -> Void)?; public let onDeleteBlock: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var resolvedFile: ResolvedAttachmentFile?; @State private var hasLoaded = false
    @State private var loadedImage: NSImage?; @State private var imagePixelSize: CGSize?
    @State private var pdfDocument: PDFDocument?; @State private var pdfThumbnail: NSImage?
    @State private var currentPDFPage = 1; @State private var isHovering = false

    private let accentGold = Color(red: 0.898, green: 0.663, blue: 0.0)

    public init(
        attachmentId: UUID, noteId: UUID, displaySize: Binding<AttachmentDisplaySize>,
        attachmentStore: AttachmentStore, isReadOnly: Bool = false,
        onQuickLook: ((URL) -> Void)? = nil, onDeleteBlock: (() -> Void)? = nil
    ) {
        self.attachmentId = attachmentId; self.noteId = noteId; self._displaySize = displaySize
        self.attachmentStore = attachmentStore; self.isReadOnly = isReadOnly
        self.onQuickLook = onQuickLook; self.onDeleteBlock = onDeleteBlock
    }

    private var borderColor: Color { isHovering ? AexusTokens.glassBorder : AexusTokens.hairline }

    public var body: some View {
        Group {
            if let file = resolvedFile {
                switch file.kind {
                case .image, .sketch: imageAttachmentView(file: file)
                case .pdf: pdfAttachmentView(file: file)
                case .file, .audio: genericFileAttachmentView(file: file)
                }
            } else if hasLoaded {
                missingAttachmentView
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 52)
                    .background(AexusTokens.elevatedCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.vertical, 6).animation(AexusMotion.microHover, value: isHovering)
        .onHover { isHovering = $0 }.onAppear { loadAttachment() }
        .onChange(of: attachmentId) { _, _ in loadAttachment() }
        .onChange(of: noteId) { _, _ in loadAttachment() }
    }

    // MARK: - Image / Sketch Card

    @ViewBuilder
    private func imageAttachmentView(file: ResolvedAttachmentFile) -> some View {
        let toggleTitle = displaySize == .large ? L10n.t("以小图显示", "View as Small") : L10n.t("以大图显示", "View as Large")
        if displaySize == .large {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    if let nsImage = loadedImage {
                        Image(nsImage: nsImage).resizable().aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: 420)
                            .background(colorScheme == .dark ? Color.black.opacity(0.22) : AexusTokens.warmCanvasBackdrop)
                            .aexusPointingHand().onTapGesture(count: 2) { triggerQuickLook(file.fileURL) }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "photo").foregroundStyle(AexusTokens.secondaryInk)
                            Text(L10n.t("无法解码图片预览", "Unable to decode image preview")).font(.system(size: 12)).foregroundStyle(AexusTokens.secondaryInk)
                        }.frame(maxWidth: .infinity).frame(height: 120)
                    }
                if isHovering {
                    HStack(spacing: 4) {
                        if !isReadOnly { floatingIconButton("rectangle.compress.vertical", help: L10n.t("以小图显示", "View as Small")) { withAnimation(AexusMotion.snappySpring) { displaySize = .small } } }
                        floatingIconButton("eye", help: L10n.t("快速查看", "Quick Look")) { triggerQuickLook(file.fileURL) }
                        floatingIconButton("folder", help: L10n.t("在访达中显示", "Reveal in Finder")) { revealInFinder(file.fileURL) }
                        if !isReadOnly, let onDeleteBlock { floatingIconButton("trash", help: L10n.t("删除附件", "Delete Attachment"), isDestructive: true, action: onDeleteBlock) }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 4).background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(AexusTokens.glassBorder, lineWidth: 0.75))
                    .shadow(color: Color.black.opacity(0.10), radius: 8, x: 0, y: 3).padding(10)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                }
                }
                Rectangle().fill(AexusTokens.hairline).frame(height: 0.8)
                HStack(spacing: 8) {
                    Image(systemName: file.kind == .sketch ? "scribble" : "photo").font(.system(size: 11.5, weight: .medium)).foregroundStyle(accentGold)
                    Text(file.filename).font(.system(size: 12, weight: .medium)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                    if let px = imagePixelSize, px.width > 0, px.height > 0 {
                        Text("\(Int(px.width)) × \(Int(px.height))").font(.system(size: 11)).foregroundStyle(AexusTokens.secondaryInk)
                    }
                    Text("• \(AttachmentStoreLocator.formatByteSize(file.byteSize))").font(.system(size: 11)).foregroundStyle(AexusTokens.secondaryInk)
                    Spacer()
                    if !isReadOnly {
                        Button { withAnimation(AexusMotion.snappySpring) { displaySize = .small } } label: {
                            Text(L10n.t("小图", "Small")).font(.system(size: 11, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk).padding(.horizontal, 7).padding(.vertical, 2.5)
                        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand()
                    }
                }.padding(.horizontal, 12).padding(.vertical, 7.5).background(AexusTokens.elevatedCard)
            }
            .attachmentCardChrome(isHovering: isHovering, borderColor: borderColor, colorScheme: colorScheme, isExpanded: true)
            .contextMenu { attachmentContextMenu(file: file, toggleTitle: toggleTitle, showCopyImage: true, showOpenDefault: false) }
        } else {
            compactCardShell(file: file, padding: 10, deleteHelp: L10n.t("删除附件", "Delete Attachment"),
                             toggleTitle: toggleTitle, showCopyImage: true, showOpenDefault: false) {
                Group {
                    if let nsImage = loadedImage { Image(nsImage: nsImage).resizable().aspectRatio(contentMode: .fill) }
                    else { ZStack { AexusTokens.subtleControlFill; Image(systemName: "photo").foregroundStyle(AexusTokens.secondaryInk) } }
                }
                .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.75))
            } titleContent: {
                Text(file.filename).font(.system(size: 13, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                HStack(spacing: 6) {
                    if let px = imagePixelSize, px.width > 0, px.height > 0 { Text("\(Int(px.width)) × \(Int(px.height))"); Text("•") }
                    Text(AttachmentStoreLocator.formatByteSize(file.byteSize))
                }.font(.system(size: 11.5)).foregroundStyle(AexusTokens.secondaryInk)
            } leadingAction: {
                if !isReadOnly {
                    iconPill("rectangle.expand.vertical", help: L10n.t("以大图显示", "View as Large")) { withAnimation(AexusMotion.snappySpring) { displaySize = .large } }
                }
            }
        }
    }

    // MARK: - PDF Card

    @ViewBuilder
    private func pdfAttachmentView(file: ResolvedAttachmentFile) -> some View {
        let totalPages = pdfDocument?.pageCount ?? 0
        let subtitle = "\(AttachmentStoreLocator.localizedPageCount(totalPages)) • \(AttachmentStoreLocator.formatByteSize(file.byteSize))"
        let toggleTitle = displaySize == .large ? L10n.t("以紧凑卡片显示", "View as Compact") : L10n.t("以展开视图显示", "View as Expanded")

        if displaySize == .large {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext.fill").font(.system(size: 15)).foregroundStyle(.red)
                        .frame(width: 28, height: 28).background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.filename).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(AexusTokens.secondaryInk)
                    }
                    Spacer()
                    if totalPages > 1 {
                        HStack(spacing: 5) {
                            iconPill("chevron.left", help: L10n.t("上一页", "Previous Page"), isDisabled: currentPDFPage <= 1) { currentPDFPage = max(1, currentPDFPage - 1) }
                            Text("\(currentPDFPage) / \(totalPages)").font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(AexusTokens.secondaryInk).padding(.horizontal, 2)
                            iconPill("chevron.right", help: L10n.t("下一页", "Next Page"), isDisabled: currentPDFPage >= totalPages) { currentPDFPage = min(totalPages, currentPDFPage + 1) }
                        }
                    }
                    if !isReadOnly {
                        labelPill(L10n.t("收起", "Compact"), systemImage: "rectangle.compress.vertical", help: L10n.t("以紧凑卡片显示", "View as Compact")) {
                            withAnimation(AexusMotion.snappySpring) { displaySize = .small }
                        }
                    }
                    standardActionPills(file: file, deleteHelp: L10n.t("删除 PDF", "Delete PDF"))
                }.padding(.horizontal, 12).padding(.vertical, 8.5).background(AexusTokens.sidebarSurface)
                Rectangle().fill(AexusTokens.hairline).frame(height: 0.8)
                if let pdfDocument {
                    InlinePDFKitView(document: pdfDocument, currentPage: $currentPDFPage).frame(height: 440)
                } else {
                    Text(L10n.t("无法渲染 PDF 文档。", "Unable to render PDF document.")).font(.system(size: 12)).foregroundStyle(AexusTokens.secondaryInk).frame(maxWidth: .infinity).frame(height: 120)
                }
            }
            .attachmentCardChrome(isHovering: isHovering, borderColor: borderColor, colorScheme: colorScheme, isExpanded: true)
            .contextMenu { attachmentContextMenu(file: file, toggleTitle: toggleTitle, showCopyImage: false, showOpenDefault: true) }
        } else {
            compactCardShell(file: file, padding: 10, deleteHelp: L10n.t("删除 PDF", "Delete PDF"),
                             toggleTitle: toggleTitle, showCopyImage: false, showOpenDefault: true) {
                Group {
                    if let thumb = pdfThumbnail { Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill) }
                    else { ZStack { Color.red.opacity(0.10); Image(systemName: "doc.richtext.fill").font(.system(size: 22)).foregroundStyle(.red) } }
                }
                .frame(width: 48, height: 60).clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.75))
            } titleContent: {
                HStack(spacing: 6) {
                    Text("PDF").font(.system(size: 9.5, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        .padding(.horizontal, 5.5).padding(.vertical, 1.5).background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Text(file.filename).font(.system(size: 13, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                }
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(AexusTokens.secondaryInk)
            } leadingAction: {
                if !isReadOnly {
                    labelPill(L10n.t("展开", "Expand"), systemImage: "rectangle.expand.vertical", help: L10n.t("展开内联 PDF 预览", "View Expanded Inline PDF")) {
                        withAnimation(AexusMotion.snappySpring) { displaySize = .large }
                    }
                }
            }
        }
    }

    // MARK: - Generic File & Missing Cards

    private func genericFileAttachmentView(file: ResolvedAttachmentFile) -> some View {
        compactCardShell(file: file, padding: 11, deleteHelp: L10n.t("删除附件", "Delete Attachment"),
                         toggleTitle: nil, showCopyImage: false, showOpenDefault: true) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.fileURL.path)).resizable().interpolation(.high).frame(width: 42, height: 42)
        } titleContent: {
            Text(file.filename).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
            HStack(spacing: 6) {
                if !file.fileExtension.isEmpty {
                    Text(file.fileExtension.uppercased()).font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(AexusTokens.secondaryInk).padding(.horizontal, 5.5).padding(.vertical, 1.5)
                        .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                Text(AttachmentStoreLocator.formatByteSize(file.byteSize)).font(.system(size: 11.5)).foregroundStyle(AexusTokens.secondaryInk)
            }
        } leadingAction: { EmptyView() }
    }

    private var missingAttachmentView: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.questionmark").font(.system(size: 18, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk)
                .frame(width: 34, height: 34).background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("附件不可用", "Attachment Unavailable")).font(.system(size: 13, weight: .semibold))
                Text("ID: \(attachmentId.uuidString.prefix(8))").font(.system(size: 11, design: .monospaced)).foregroundStyle(AexusTokens.secondaryInk)
            }
            Spacer()
            if !isReadOnly, let onDeleteBlock {
                labelPill(L10n.t("移除", "Remove"), systemImage: "trash", help: L10n.t("移除缺失的附件引用", "Remove missing attachment reference"), isDestructive: true, action: onDeleteBlock)
            }
        }
        .padding(12).background(AexusTokens.elevatedCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(borderColor, lineWidth: 0.85))
    }

    // MARK: - Shared Shell, Menus, Pills & Loading

    private func compactCardShell<Thumb: View, Info: View, Lead: View>(
        file: ResolvedAttachmentFile, padding: CGFloat, deleteHelp: String,
        toggleTitle: String?, showCopyImage: Bool, showOpenDefault: Bool,
        @ViewBuilder thumbnail: () -> Thumb, @ViewBuilder titleContent: () -> Info, @ViewBuilder leadingAction: () -> Lead
    ) -> some View {
        HStack(spacing: 12) {
            thumbnail()
            VStack(alignment: .leading, spacing: 3) { titleContent() }
            Spacer()
            HStack(spacing: 5) { leadingAction(); standardActionPills(file: file, deleteHelp: deleteHelp) }.opacity(isHovering ? 1.0 : 0.72)
        }
        .padding(padding)
        .attachmentCardChrome(isHovering: isHovering, borderColor: borderColor, colorScheme: colorScheme, isExpanded: false)
        .aexusPointingHand().onTapGesture(count: 2) { triggerQuickLook(file.fileURL) }
        .contextMenu { attachmentContextMenu(file: file, toggleTitle: toggleTitle, showCopyImage: showCopyImage, showOpenDefault: showOpenDefault) }
    }

    @ViewBuilder
    private func attachmentContextMenu(file: ResolvedAttachmentFile, toggleTitle: String?, showCopyImage: Bool, showOpenDefault: Bool) -> some View {
        if !isReadOnly, let toggleTitle {
            Button(toggleTitle) { displaySize = (displaySize == .large ? .small : .large) }
        }
        Button(L10n.t("快速查看", "Quick Look")) { triggerQuickLook(file.fileURL) }
        if showOpenDefault { Button(L10n.t("在默认应用中打开", "Open in Default App")) { NSWorkspace.shared.open(file.fileURL) } }
        Button(L10n.t("在访达中显示", "Reveal in Finder")) { revealInFinder(file.fileURL) }
        if showCopyImage, let nsImage = loadedImage {
            Button(L10n.t("拷贝图片", "Copy Image")) { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([nsImage]) }
        }
        if !isReadOnly, let onDeleteBlock {
            Divider()
            Button(L10n.t("删除附件", "Delete Attachment"), role: .destructive, action: onDeleteBlock)
        }
    }

    @ViewBuilder
    private func standardActionPills(file: ResolvedAttachmentFile, deleteHelp: String) -> some View {
        iconPill("eye", help: L10n.t("快速查看", "Quick Look")) { triggerQuickLook(file.fileURL) }
        iconPill("folder", help: L10n.t("在访达中显示", "Reveal in Finder")) { revealInFinder(file.fileURL) }
        if !isReadOnly, let onDeleteBlock { iconPill("trash", help: deleteHelp, isDestructive: true, action: onDeleteBlock) }
    }

    private func floatingIconButton(_ systemImage: String, help: String, isDestructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(role: isDestructive ? .destructive : nil, action: action) {
            Image(systemName: systemImage).font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isDestructive ? Color.red.opacity(0.85) : Color.primary).frame(width: 24, height: 22)
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand().help(help)
    }

    private func iconPill(_ systemImage: String, help: String, isDestructive: Bool = false, isDisabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isDisabled ? AexusTokens.tertiaryInk : (isDestructive ? Color.red.opacity(0.85) : AexusTokens.secondaryInk))
                .frame(width: 26, height: 25)
                .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(AexusTokens.subtleControlFill))
                .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !isDisabled)).disabled(isDisabled).aexusPointingHand(!isDisabled).help(help)
    }

    private func labelPill(_ title: String, systemImage: String, help: String? = nil, isDestructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(isDestructive ? Color.red.opacity(0.85) : AexusTokens.primaryInk).padding(.horizontal, 8.5).padding(.vertical, 4.5)
            .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(isDestructive ? Color.red.opacity(0.09) : AexusTokens.subtleControlFill))
            .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(isDestructive ? Color.red.opacity(0.22) : AexusTokens.hairline, lineWidth: 0.7))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand().help(help ?? title)
    }

    private func loadAttachment() {
        let found = AttachmentStoreLocator.resolve(attachmentId: attachmentId, noteId: noteId, in: attachmentStore)
        resolvedFile = found; hasLoaded = true; loadedImage = nil; imagePixelSize = nil; pdfDocument = nil; pdfThumbnail = nil; currentPDFPage = 1
        guard let found else { return }
        switch found.kind {
        case .image, .sketch:
            if let img = AexusRenderCache.shared.thumbnail(for: found.fileURL, maxPixelSize: 1200) ?? NSImage(contentsOf: found.fileURL) {
                loadedImage = img
                if let src = CGImageSourceCreateWithURL(found.fileURL as CFURL, nil),
                   let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                   let pw = props[kCGImagePropertyPixelWidth] as? CGFloat, let ph = props[kCGImagePropertyPixelHeight] as? CGFloat, pw > 0, ph > 0 {
                    imagePixelSize = CGSize(width: pw, height: ph)
                } else if let rep = img.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
                    imagePixelSize = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                } else { imagePixelSize = img.size }
            }
        case .pdf:
            if let doc = PDFDocument(url: found.fileURL) {
                pdfDocument = doc
                pdfThumbnail = AexusRenderCache.shared.pdfThumbnail(for: found.fileURL, pageIndex: 0, maxDimension: 140)
                    ?? doc.page(at: 0)?.thumbnail(of: NSSize(width: 96, height: 120), for: .cropBox)
            }
        case .file, .audio: break
        }
    }

    private func triggerQuickLook(_ url: URL) { if let onQuickLook { onQuickLook(url) } else { NSWorkspace.shared.open(url) } }
    private func revealInFinder(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}

private extension View {
    @ViewBuilder
    func attachmentCardChrome(isHovering: Bool, borderColor: Color, colorScheme: ColorScheme, isExpanded: Bool, lift: CGFloat = -1) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let shadow = Color.black.opacity(colorScheme == .dark ? (isHovering ? 0.22 : (isExpanded ? 0.14 : 0.12)) : (isHovering ? 0.06 : (isExpanded ? 0.025 : 0.02)))
        if isExpanded {
            self.clipShape(shape).overlay(shape.strokeBorder(borderColor, lineWidth: isHovering ? 1.0 : 0.85))
                .shadow(color: shadow, radius: isHovering ? 8 : 4, x: 0, y: isHovering ? 3 : 1)
        } else {
            self.background(shape.fill(AexusTokens.elevatedCard).shadow(color: shadow, radius: isHovering ? 7 : 3, x: 0, y: isHovering ? 2.5 : 1))
                .overlay(shape.strokeBorder(borderColor, lineWidth: isHovering ? 1.0 : 0.85)).offset(y: isHovering ? lift : 0)
        }
    }
}

// MARK: - Inline PDFKit NSViewRepresentable

private struct InlinePDFKitView: NSViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true; v.displayMode = .singlePageContinuous; v.displaysPageBreaks = true; v.backgroundColor = .textBackgroundColor; v.document = document
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)), name: .PDFViewPageChanged, object: v)
        return v
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        context.coordinator.parent = self
        if nsView.document !== document { nsView.document = document }
        let idx = max(0, min(currentPage - 1, max(0, document.pageCount - 1)))
        if let cur = nsView.currentPage, document.index(for: cur) != idx, let page = document.page(at: idx) { nsView.go(to: page) }
    }

    static func dismantleNSView(_ nsView: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator, name: .PDFViewPageChanged, object: nsView)
    }

    final class Coordinator: NSObject {
        var parent: InlinePDFKitView
        init(parent: InlinePDFKitView) { self.parent = parent }
        @objc func pageChanged(_ n: Notification) {
            guard let v = n.object as? PDFView, let doc = v.document, let page = v.currentPage else { return }
            let p = doc.index(for: page) + 1
            if parent.currentPage != p { DispatchQueue.main.async { self.parent.currentPage = p } }
        }
    }
}

// MARK: - WebBookmarkCardView

public struct WebBookmarkCardView: View {
    public let url: String; public let title: String?; public let descriptionText: String?
    public let isReadOnly: Bool; public let onDeleteBlock: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false; @State private var copiedRecently = false; @State private var copyFeedbackTask: DispatchWorkItem?
    private let accentGold = Color(red: 0.898, green: 0.663, blue: 0.0)

    public init(url: String, title: String?, descriptionText: String?, isReadOnly: Bool = false, onDeleteBlock: (() -> Void)? = nil) {
        self.url = url; self.title = title; self.descriptionText = descriptionText; self.isReadOnly = isReadOnly; self.onDeleteBlock = onDeleteBlock
    }

    private var resolvedURL: URL? { WebBookmarkHelpers.normalizedURL(from: url) }
    private var domain: String { WebBookmarkHelpers.displayDomain(from: url) }
    private var domainBadgeColor: Color {
        let palette: [Color] = [
            Color(red: 0.898, green: 0.663, blue: 0.0), Color(red: 0.0, green: 0.478, blue: 1.0), Color(red: 0.686, green: 0.322, blue: 0.871),
            Color(red: 0.204, green: 0.780, blue: 0.349), Color(red: 1.0, green: 0.584, blue: 0.0), Color(red: 0.0, green: 0.780, blue: 0.745)
        ]
        return palette[Int(domain.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }.magnitude % UInt(palette.count))]
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .fill(domainBadgeColor.opacity(colorScheme == .dark ? 0.22 : 0.14)).frame(width: 46, height: 46)
                Image(systemName: "safari").font(.system(size: 20, weight: .medium)).foregroundStyle(domainBadgeColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(WebBookmarkHelpers.displayTitle(title: title, url: url)).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isHovering ? accentGold : AexusTokens.secondaryInk).offset(x: isHovering ? 1 : 0, y: isHovering ? -1 : 0)
                }
                if let descriptionText, !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(descriptionText).font(.system(size: 12)).foregroundStyle(AexusTokens.secondaryInk).lineLimit(2)
                }
                HStack(spacing: 5) {
                    Image(systemName: "globe").font(.system(size: 10)).foregroundStyle(AexusTokens.tertiaryInk)
                    Text(WebBookmarkHelpers.compactURLDisplay(from: url)).font(.system(size: 11)).foregroundStyle(AexusTokens.tertiaryInk).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                Button(action: copyLink) {
                    HStack(spacing: 3.5) {
                        Image(systemName: copiedRecently ? "checkmark" : "link").font(.system(size: 11, weight: .semibold))
                        if copiedRecently { Text(L10n.t("已拷贝", "Copied")).font(.system(size: 10.5, weight: .semibold)) }
                    }
                    .foregroundStyle(copiedRecently ? accentGold : AexusTokens.secondaryInk)
                    .padding(.horizontal, copiedRecently ? 8 : 0).frame(minWidth: 26, minHeight: 25)
                    .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(copiedRecently ? accentGold.opacity(0.14) : AexusTokens.subtleControlFill))
                    .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(copiedRecently ? accentGold.opacity(0.32) : AexusTokens.hairline, lineWidth: 0.7))
                }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand().help(L10n.t("拷贝链接", "Copy Link"))

                if !isReadOnly, let onDeleteBlock {
                    Button(role: .destructive, action: onDeleteBlock) {
                        Image(systemName: "trash").font(.system(size: 11.5, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk).frame(width: 26, height: 25)
                            .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(AexusTokens.subtleControlFill))
                            .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand().help(L10n.t("删除书签", "Delete Bookmark"))
                }
            }.opacity(isHovering || copiedRecently ? 1.0 : 0.68)
        }
        .padding(12)
        .attachmentCardChrome(isHovering: isHovering, borderColor: isHovering ? accentGold.opacity(0.50) : AexusTokens.hairline, colorScheme: colorScheme, isExpanded: false, lift: -1.2)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).aexusPointingHand()
        .onTapGesture { openInBrowser() }
        .onHover { h in withAnimation(AexusMotion.microHover) { isHovering = h } }
        .contextMenu {
            Button(L10n.t("在浏览器中打开", "Open in Browser")) { openInBrowser() }.disabled(resolvedURL == nil)
            Button(L10n.t("拷贝链接", "Copy Link")) { copyLink() }
            if !isReadOnly, let onDeleteBlock { Divider(); Button(L10n.t("删除书签", "Delete Bookmark"), role: .destructive, action: onDeleteBlock) }
        }
        .padding(.vertical, 6)
        .onDisappear { copyFeedbackTask?.cancel(); copyFeedbackTask = nil }
    }

    private func openInBrowser() { if let target = resolvedURL { NSWorkspace.shared.open(target) } }
    private func copyLink() {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(resolvedURL?.absoluteString ?? url, forType: .string)
        copyFeedbackTask?.cancel(); withAnimation { copiedRecently = true }
        let task = DispatchWorkItem { withAnimation { copiedRecently = false } }
        copyFeedbackTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: task)
    }
}
