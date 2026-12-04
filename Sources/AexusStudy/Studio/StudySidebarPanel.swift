import SwiftUI
import AppKit
import AexusCore

// MARK: - Clean Bilingual Super Reader Library Sidebar (NO Review/Flashcard Clutter)

public struct StudySidebarPanel: View {
    @ObservedObject public var store: StudyStore
    public let accentColor: Color
    public let accentHex: String
    public let uiZoomScale: CGFloat
    public var onActivateStudio: (() -> Void)?

    @ObservedObject private var i18n = AexusLocalization.shared

    @State private var searchText = ""
    @State private var renamingDocId: UUID?
    @State private var renameDraft = ""
    @State private var isDropTargeted = false
    @FocusState private var isRenaming: Bool

    public init(
        store: StudyStore,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        uiZoomScale: CGFloat = 1.0,
        onActivateStudio: (() -> Void)? = nil
    ) {
        self.store = store
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.uiZoomScale = uiZoomScale
        self.onActivateStudio = onActivateStudio
    }

    private var filteredDocuments: [StudyDocument] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.documents }
        return store.documents.filter { document in
            document.title.localizedCaseInsensitiveContains(query)
                || (document.sourceDomain?.localizedCaseInsensitiveContains(query) ?? false)
                || document.format.displayName.localizedCaseInsensitiveContains(query)
                || document.metadata.tags.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    public var body: some View {
        let _ = i18n.isEnglish
        let scale = min(1.35, max(0.85, uiZoomScale))

        VStack(spacing: 0) {
            // Header with unified `+` Import menu
            HStack {
                Text(L10n.t("阅读器", "Reader"))
                    .font(.system(size: 15 * scale, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                Spacer()
                Menu {
                    Button {
                        onActivateStudio?()
                        store.importDocumentPanel()
                    } label: {
                        Label(L10n.t("导入本地文件…", "Import Local Files…"), systemImage: "doc.badge.plus")
                    }

                    Button {
                        onActivateStudio?()
                        store.presentWebImportSheet()
                    } label: {
                        Label(L10n.t("导入网页…", "Import Web Page…"), systemImage: "globe")
                    }

                    Button {
                        onActivateStudio?()
                        _ = store.createBlankMindMapStudyDoc()
                    } label: {
                        Label(L10n.t("新建思维导图", "New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
                    }

                    Divider()

                    Button {
                        onActivateStudio?()
                        _ = store.createSampleStudyDocument()
                    } label: {
                        Label(L10n.t("添加示例文献", "Add Sample Document"), systemImage: "sparkles")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13.5 * scale, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L10n.t("导入或新建", "Import or New"))
                .help(L10n.t("导入文件、导入网页或新建思维导图", "Import Files, Web Page, or New Mind Map"))
            }
            .padding(.horizontal, 14)
            .frame(height: 44)

            // Search Field (No "Today's Review" clutter!)
            searchField(scale: scale)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)

            StudyHairlineDivider(axis: .horizontal)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if filteredDocuments.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: searchText.isEmpty ? "tray.and.arrow.down" : "magnifyingglass")
                                .font(.system(size: 20, weight: .light))
                                .foregroundStyle(StudyDesignTokens.tertiaryText)
                            Text(searchText.isEmpty
                                 ? L10n.t("拖入文件或网页链接即可导入\n支持 PDF / EPUB / HTML / Markdown / DOCX / 图片", "Drop files or web URLs here\nPDF · EPUB · HTML · Markdown · DOCX · Images")
                                 : L10n.t("没有匹配的文档", "No matching documents"))
                                .font(.system(size: 11.5 * scale))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .lineSpacing(2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                        .padding(.horizontal, 12)
                    } else {
                        ForEach(filteredDocuments) { document in
                            documentRow(document, scale: scale)
                        }
                    }
                }
                .padding(8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyDesignTokens.sidebarBackground)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(accentColor, style: StrokeStyle(lineWidth: 1.8, dash: [6, 4]))
                    .background(accentColor.opacity(0.05))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onAppear { store.bootstrapIfNeeded() }
        .dropDestination(for: URL.self) { urls, _ in
            isDropTargeted = false
            let imported = store.importDroppedURLs(urls)
            if imported { onActivateStudio?() }
            return imported
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    private func searchField(scale: CGFloat) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5 * scale))
                .foregroundStyle(.secondary)
            TextField(L10n.t("搜索阅读库…", "Search library…"), text: $searchText)
                .textFieldStyle(.plain)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("清除搜索", "Clear Search"))
            }
        }
        .font(.system(size: 12 * scale))
        .padding(.horizontal, 9)
        .frame(height: max(26, round(28 * scale)))
        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    @ViewBuilder
    private func documentRow(_ document: StudyDocument, scale: CGFloat) -> some View {
        let isSelected = store.activeDocument?.id == document.id
        let iconTint = StudyDesignTokens.formatTint(for: document.format)

        if renamingDocId == document.id {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(iconTint.opacity(0.18))
                        .frame(width: 26, height: 26)
                    Image(systemName: document.format.systemImage)
                        .font(.system(size: 12 * scale, weight: .medium))
                        .foregroundStyle(iconTint)
                }

                AexusStyledInlineRenameField(
                    initialText: renameDraft.isEmpty ? document.title : renameDraft,
                    placeholder: L10n.t("文档标题", "Document Title"),
                    fontSize: 12.5 * scale,
                    fontWeight: .semibold,
                    accentColor: accentColor,
                    fillColor: StudyDesignTokens.cardBackground,
                    height: 22,
                    onCommit: { newTitle, _ in
                        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            store.renameDocument(id: document.id, newTitle: trimmed)
                        }
                        if renamingDocId == document.id {
                            renamingDocId = nil
                        }
                    },
                    onCancel: { _ in
                        if renamingDocId == document.id {
                            renamingDocId = nil
                        }
                    }
                )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(StudyDesignTokens.selectedFill(accent: accentColor), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        } else {

            Button {
                open(document)
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? iconTint.opacity(0.18) : iconTint.opacity(0.10))
                            .frame(width: 26, height: 26)
                        Image(systemName: document.format.systemImage)
                            .font(.system(size: 12 * scale, weight: .medium))
                            .foregroundStyle(iconTint)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(document.title)
                            .font(.system(size: 12.5 * scale, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(StudyDesignTokens.primaryText)
                            .lineLimit(1)

                        Text(subtitleText(for: document))
                            .font(.system(size: 10.5 * scale))
                            .monospacedDigit()
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)

                    if document.clampedProgress > 0.02 && document.format != .image {
                        StudyCircularProgressRing(
                            progress: document.clampedProgress,
                            size: 14,
                            lineWidth: 1.8,
                            accentColor: isSelected ? accentColor : StudyDesignTokens.tertiaryText
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : .clear, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 7.5, showHoverBackground: !isSelected))
            .studyPointingHand()
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .contextMenu {
                Button(L10n.t("打开阅读", "Open")) { open(document) }
                Button(L10n.t("重命名…", "Rename…")) {
                    renameDraft = document.title
                    renamingDocId = document.id
                }
                if let raw = document.sourceURL ?? document.metadata.sourceURL, let url = URL(string: raw) {
                    Button(L10n.t("在浏览器中打开原网页", "Open Source URL")) {
                        NSWorkspace.shared.open(url)
                    }
                }
                if let mapId = document.linkedMindmapId, let openMap = store.onOpenLinkedMindMap {
                    Button(L10n.t("在 Pad 思维导图中打开", "Open in Pad Mind Map")) { openMap(mapId) }
                }
                Button(L10n.t("在访达中显示", "Reveal in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([document.fileURL])
                }
                Divider()
                Button(L10n.t("移除文档与思维导图", "Remove Document & Mind Map"), role: .destructive) {
                    store.deleteDocument(id: document.id)
                }
            }
        }
    }

    private func subtitleText(for document: StudyDocument) -> String {
        if let domain = document.sourceDomain {
            return "\(document.format.badgeLabel) · \(domain)"
        }
        if document.format == .pdf || document.pageCount > 1 {
            return "\(document.format.badgeLabel) · \(document.currentPage + 1)/\(max(1, document.pageCount))"
        }
        if let ext = document.resolvedFileExtension, !ext.isEmpty, ext.uppercased() != document.format.badgeLabel {
            return "\(document.format.badgeLabel) · .\(ext)"
        }
        return document.format.displayName
    }

    private func open(_ document: StudyDocument) {
        store.selectDocument(document.id)
        store.showReading()
        onActivateStudio?()
    }
}
