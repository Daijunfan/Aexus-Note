import Foundation
import SwiftUI
import AppKit
import PDFKit
import AexusCore

// MARK: - Super Reader Multi-Format Document View (.pdf / .epub / .web / .html / .markdown / .plainText / .richText / .image)

public struct StudyDocumentReaderView: View {
    public let document: StudyDocument
    public let excerpts: [StudyExcerpt]
    public let inkStrokes: [StudyInkStroke]
    public let selectedExcerptId: UUID?
    public let externalController: StudyReaderController?
    public let jumpRequest: StudyReaderJumpRequest?
    public let onApplyJumpRequest: (UUID) -> Void
    public let snapshotDirectoryURL: URL?
    public let accentColor: Color
    public let accentHex: String
    public let onCreateExcerpt: (StudyExcerptDraft) -> Void
    public let onSelectExcerpt: (StudyExcerpt) -> Void
    public let onDeleteExcerpt: ((UUID) -> Void)?
    public let onAddInkStroke: (StudyInkStroke) -> Void
    public let onDeleteInkStroke: (UUID) -> Void
    public let onClearPageInkStrokes: ((Int) -> Void)?
    public let onUpdateReadingPosition: (_ currentPage: Int, _ progress: Double) -> Void
    public let onChangePaperTone: (StudyPaperTone) -> Void
    public let onBookmarkChange: ((StudyBookmark, Bool) -> Void)?

    @StateObject private var internalController = StudyReaderController()

    private var activeController: StudyReaderController {
        externalController ?? internalController
    }

    public init(
        document: StudyDocument,
        excerpts: [StudyExcerpt] = [],
        inkStrokes: [StudyInkStroke] = [],
        selectedExcerptId: UUID? = nil,
        controller: StudyReaderController? = nil,
        jumpRequest: StudyReaderJumpRequest? = nil,
        onApplyJumpRequest: @escaping (UUID) -> Void = { _ in },
        snapshotDirectoryURL: URL? = nil,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        onCreateExcerpt: @escaping (StudyExcerptDraft) -> Void = { _ in },
        onSelectExcerpt: @escaping (StudyExcerpt) -> Void = { _ in },
        onDeleteExcerpt: ((UUID) -> Void)? = nil,
        onAddInkStroke: @escaping (StudyInkStroke) -> Void = { _ in },
        onDeleteInkStroke: @escaping (UUID) -> Void = { _ in },
        onClearPageInkStrokes: ((Int) -> Void)? = nil,
        onUpdateReadingPosition: @escaping (_ currentPage: Int, _ progress: Double) -> Void = { _, _ in },
        onChangePaperTone: @escaping (StudyPaperTone) -> Void = { _ in },
        onBookmarkChange: ((StudyBookmark, Bool) -> Void)? = nil
    ) {
        self.document = document
        self.excerpts = excerpts
        self.inkStrokes = inkStrokes
        self.selectedExcerptId = selectedExcerptId
        self.externalController = controller
        self.jumpRequest = jumpRequest
        self.onApplyJumpRequest = onApplyJumpRequest
        self.snapshotDirectoryURL = snapshotDirectoryURL
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.onCreateExcerpt = onCreateExcerpt
        self.onSelectExcerpt = onSelectExcerpt
        self.onDeleteExcerpt = onDeleteExcerpt
        self.onAddInkStroke = onAddInkStroke
        self.onDeleteInkStroke = onDeleteInkStroke
        self.onClearPageInkStrokes = onClearPageInkStrokes
        self.onUpdateReadingPosition = onUpdateReadingPosition
        self.onChangePaperTone = onChangePaperTone
        self.onBookmarkChange = onBookmarkChange
    }

    /// Convenience initializer accepting `storageRootURL` (automatically scoping snapshots under `<storageRootURL>/Snapshots`).
    public init(
        document: StudyDocument,
        excerpts: [StudyExcerpt] = [],
        inkStrokes: [StudyInkStroke] = [],
        selectedExcerptId: UUID? = nil,
        controller: StudyReaderController? = nil,
        jumpRequest: StudyReaderJumpRequest? = nil,
        onApplyJumpRequest: @escaping (UUID) -> Void = { _ in },
        storageRootURL: URL?,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        onCreateExcerpt: @escaping (StudyExcerptDraft) -> Void = { _ in },
        onSelectExcerpt: @escaping (StudyExcerpt) -> Void = { _ in },
        onDeleteExcerpt: ((UUID) -> Void)? = nil,
        onAddInkStroke: @escaping (StudyInkStroke) -> Void = { _ in },
        onDeleteInkStroke: @escaping (UUID) -> Void = { _ in },
        onClearPageInkStrokes: ((Int) -> Void)? = nil,
        onUpdateReadingPosition: @escaping (_ currentPage: Int, _ progress: Double) -> Void = { _, _ in },
        onChangePaperTone: @escaping (StudyPaperTone) -> Void = { _ in },
        onBookmarkChange: ((StudyBookmark, Bool) -> Void)? = nil
    ) {
        self.init(
            document: document,
            excerpts: excerpts,
            inkStrokes: inkStrokes,
            selectedExcerptId: selectedExcerptId,
            controller: controller,
            jumpRequest: jumpRequest,
            onApplyJumpRequest: onApplyJumpRequest,
            snapshotDirectoryURL: storageRootURL?.appendingPathComponent("Snapshots", isDirectory: true),
            accentColor: accentColor,
            accentHex: accentHex,
            onCreateExcerpt: onCreateExcerpt,
            onSelectExcerpt: onSelectExcerpt,
            onDeleteExcerpt: onDeleteExcerpt,
            onAddInkStroke: onAddInkStroke,
            onDeleteInkStroke: onDeleteInkStroke,
            onClearPageInkStrokes: onClearPageInkStrokes,
            onUpdateReadingPosition: onUpdateReadingPosition,
            onChangePaperTone: onChangePaperTone,
            onBookmarkChange: onBookmarkChange
        )
    }

    public var body: some View {
        StudyDocumentReaderBodyView(
            document: document,
            excerpts: excerpts,
            inkStrokes: inkStrokes,
            selectedExcerptId: selectedExcerptId,
            controller: activeController,
            showsStandaloneProgressHairline: externalController == nil,
            jumpRequest: jumpRequest,
            onApplyJumpRequest: onApplyJumpRequest,
            snapshotDirectoryURL: snapshotDirectoryURL,
            accentColor: accentColor,
            accentHex: accentHex,
            onCreateExcerpt: onCreateExcerpt,
            onSelectExcerpt: onSelectExcerpt,
            onDeleteExcerpt: onDeleteExcerpt,
            onAddInkStroke: onAddInkStroke,
            onDeleteInkStroke: onDeleteInkStroke,
            onClearPageInkStrokes: onClearPageInkStrokes,
            onUpdateReadingPosition: onUpdateReadingPosition,
            onChangePaperTone: onChangePaperTone,
            onBookmarkChange: onBookmarkChange
        )
    }
}

// MARK: - Observed Inner Container (Background Cached Loading + Quiet Distraction-Free Reader Surface)

private struct StudyDocumentReaderBodyView: View {
    let document: StudyDocument
    let excerpts: [StudyExcerpt]
    let inkStrokes: [StudyInkStroke]
    let selectedExcerptId: UUID?
    @ObservedObject var controller: StudyReaderController
    let showsStandaloneProgressHairline: Bool
    let jumpRequest: StudyReaderJumpRequest?
    let onApplyJumpRequest: (UUID) -> Void
    let snapshotDirectoryURL: URL?
    let accentColor: Color
    let accentHex: String

    let onCreateExcerpt: (StudyExcerptDraft) -> Void
    let onSelectExcerpt: (StudyExcerpt) -> Void
    let onDeleteExcerpt: ((UUID) -> Void)?
    let onAddInkStroke: (StudyInkStroke) -> Void
    let onDeleteInkStroke: (UUID) -> Void
    let onClearPageInkStrokes: ((Int) -> Void)?
    let onUpdateReadingPosition: (_ currentPage: Int, _ progress: Double) -> Void
    let onChangePaperTone: (StudyPaperTone) -> Void
    let onBookmarkChange: ((StudyBookmark, Bool) -> Void)?

    @ObservedObject private var i18n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    private enum ToolbarPanel { case page, annotation, more }

    private struct CompareThumbnail {
        weak var document: PDFDocument?
        var pageIndex = -1
        var rotation = 0
        var image: NSImage?

        func matches(_ document: PDFDocument, pageIndex: Int, rotation: Int) -> Bool {
            self.document === document
                && self.pageIndex == pageIndex
                && self.rotation == rotation
                && image != nil
        }
    }

    @MainActor
    private final class CompareThumbnailResult {
        var image: NSImage?
    }

    @State private var localPaperTone: StudyPaperTone = .paper
    @State private var loadedContent: StudyLoadedDocumentContent? = nil
    @State private var isLoadingDocument: Bool = false
    @State private var loadTask: Task<Void, Never>? = nil
    @State private var loadedSourceIdentity: [String] = []
    @State private var loadErrorMessage: String? = nil

    @State private var searchHits: [StudySearchHit] = []
    @State private var pdfSearchMatches: [UUID: StudyPDFSourceGeometry.SearchMatch] = [:]
    @State private var activeSearchHitIndex: Int = 0
    @State private var searchDebounceTask: Task<Void, Never>? = nil

    @State private var bookmarks: [StudyBookmarkItem] = []
    @State private var pageInputText: String = "1"
    @State private var toolbarPanel: ToolbarPanel? = nil
    @State private var compareThumbnailCache = CompareThumbnail()

    @FocusState private var isSearchInputFocused: Bool
    @FocusState private var isPageInputFocused: Bool

    private var effectivePaperTone: StudyPaperTone {
        if localPaperTone == .paper && colorScheme == .dark && !controller.hasExplicitPaperToneOverride {
            return .dark
        }
        return localPaperTone
    }

    private var sourceIdentity: [String] { [document.id.uuidString, document.filePath, document.format.rawValue] }

    private var loadedPDFDocument: PDFDocument? {
        if case .pdf(let pdf, _) = loadedContent { return pdf }
        return nil
    }

    private var loadedRichPayload: StudyRichDocumentPayload? {
        if case .rich(let payload) = loadedContent { return payload }
        return nil
    }

    private var effectiveOutline: [StudyOutlineItem] {
        switch loadedContent {
        case .pdf(_, let outline): return outline
        case .rich(let payload): return payload.outline
        case .image, .none: return []
        }
    }

    private var availableModes: [StudyReaderInteractionMode] {
        switch document.format {
        case .pdf:
            return StudyReaderInteractionMode.allCases
        case .image:
            return []
        default:
            return [.selectText]
        }
    }

    private var currentPageStrokeCount: Int {
        inkStrokes.filter { $0.pageIndex == controller.currentPageIndex }.count
    }

    private var isCurrentPageBookmarked: Bool {
        bookmarks.contains { $0.pageIndex == controller.currentPageIndex }
    }

    var body: some View {
        let _ = i18n.isEnglish
        GeometryReader { geometry in
            let width = geometry.size.width
            let sideDrawer = canDockDrawerToSide(in: width)
            let readerLayout = sideDrawer ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))

            VStack(spacing: 0) {
                if showsStandaloneProgressHairline { readingProgressHairline }
                if controller.isSearchBarVisible { readerSearchBar }

                readerLayout {
                    if controller.isDrawerVisible {
                        readerDrawer(fillsWidth: !sideDrawer)
                            .frame(height: sideDrawer ? nil : min(170, max(110, geometry.size.height * 0.30)))
                        StudyHairlineDivider(axis: sideDrawer ? .vertical : .horizontal)
                    }
                    mainDocumentStage
                        .frame(width: readerViewportWidth(in: width, drawerVisible: controller.isDrawerVisible))
                        .frame(maxHeight: .infinity)
                }
                .clipped()

                if document.format != .image {
                    readerBottomStrip(width: width)
                }
            }
        }
        .background(StudyPaperTonePalette.palette(for: effectivePaperTone).backgroundColor)
        .onAppear {
            localPaperTone = document.paperTone
            controller.hasExplicitPaperToneOverride = false
            startAsyncDocumentLoad()
        }
        .onChange(of: sourceIdentity) { _, _ in
            localPaperTone = document.paperTone
            controller.hasExplicitPaperToneOverride = false
            controller.useOriginalWebLayout = false
            toolbarPanel = nil
            compareThumbnailCache = CompareThumbnail()
            startAsyncDocumentLoad()
        }
        .onChange(of: document.metadata.bookmarks) { _, updated in
            if onBookmarkChange != nil { bookmarks = updated }
        }
        .onChange(of: document.paperTone) { _, newTone in
            controller.hasExplicitPaperToneOverride = true
            if localPaperTone != newTone { localPaperTone = newTone }
        }
        .onChange(of: colorScheme) { _, _ in
            controller.hasExplicitPaperToneOverride = false
        }
        .onChange(of: controller.currentPageIndex) { _, newIdx in
            pageInputText = "\(newIdx + 1)"
        }
        .onDisappear {
            cancelPendingSearch()
            loadTask?.cancel()
        }
        .onChange(of: controller.searchQuery) { _, newQuery in
            if controller.pulseTarget?.isSearchMatch == true {
                controller.dismissPulse()
            }
            scheduleSearch(query: newQuery)
        }
        .onChange(of: isDocumentSearchVisible) { _, _ in
            restoreVisibleSearch()
        }
        .onChange(of: controller.isSearchBarVisible) { _, visible in
            if visible && !isDrawerSearchVisible { isSearchInputFocused = true }
        }
        .onChange(of: isDrawerSearchVisible) { _, visible in
            if !visible && controller.isSearchBarVisible { isSearchInputFocused = true }
        }
        .onChange(of: controller.bookmarkToggleToken) { _, _ in
            toggleBookmark(at: controller.currentPageIndex)
        }
        .onChange(of: jumpRequest?.id) { _, _ in
            applyPendingJump()
        }
    }

    private func applyPendingJump() {
        guard let jumpRequest, loadErrorMessage == nil, loadedContent != nil else { return }
        controller.applyJumpRequest(jumpRequest)
        onApplyJumpRequest(jumpRequest.id)
    }

    // MARK: - Optional Compact Reader Navigation Drawer (Thumbnails / Contents / Search / Bookmarks)

    private func readerDrawer(fillsWidth: Bool) -> some View {
        StudyReaderSidebarDrawer(
            document: document,
            pdfDocument: loadedPDFDocument,
            outlineItems: effectiveOutline,
            searchHits: searchHits,
            bookmarks: bookmarks,
            excerpts: excerpts,
            controller: controller,
            accentColor: accentColor,
            fillsWidth: fillsWidth,
            activeSearchHitID: searchHits.indices.contains(activeSearchHitIndex) ? searchHits[activeSearchHitIndex].id : nil,
            onSelectOutline: { item in
                controller.scrollToPageAndHighlight(pageIndex: item.pageIndex, chapterId: item.chapterId)
            },
            onSelectSearchHit: { hit in
                if let index = searchHits.firstIndex(where: { $0.id == hit.id }) {
                    activeSearchHitIndex = index
                }
                openSearchHit(hit)
            },
            onToggleBookmark: toggleBookmark,
            onRemoveBookmark: removeBookmark,
            onSubmitSearch: { stepSearchHit(delta: 1) }
        )
    }

    // MARK: - Quiet Single-Row Bottom Reader Controls (Ultra-Low Chrome)

    private func readerBottomStrip(width: CGFloat) -> some View {
        let labeled = width >= 540
        let compact = width < 360
        let showPaging = document.format == .pdf || (loadedRichPayload?.chapters.count ?? 1) > 1
        let showPDFZoom = document.format == .pdf && width >= 430
        let supportsWebToggle = loadedRichPayload?.supportsReaderModeToggle == true

        return VStack(spacing: 0) {
            StudyHairlineDivider(axis: .horizontal)

            if let toolbarPanel {
                switch toolbarPanel {
                case .page:
                    pageJumpControls
                case .annotation:
                    annotationControls
                case .more:
                    HStack(spacing: 6) {
                        ForEach(availableModes.filter { $0 != .selectText }) { mode in
                            modeButton(mode, labeled: true)
                        }
                        autoExcerptButton(labeled: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                }
                StudyHairlineDivider(axis: .horizontal)
            } else if document.format == .pdf && controller.interactionMode == .inkAnnotation {
                StudyFloatingInkPaletteView(
                    controller: controller,
                    accentColor: accentColor,
                    pageStrokeCount: currentPageStrokeCount,
                    onUndoLastStroke: undoLastStrokeOnCurrentPage,
                    onClearPageStrokes: clearStrokesOnCurrentPage,
                    onCloseInkMode: { setMode(.selectText) }
                )
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .frame(width: width)
                StudyHairlineDivider(axis: .horizontal)
            }

            HStack(spacing: compact ? 3 : 6) {
                if document.format == .pdf {
                    if compact {
                        modeButton(.selectText, labeled: false)
                    } else {
                        ForEach(availableModes) { mode in
                            modeButton(mode, labeled: labeled)
                        }
                    }
                }

                annotationButton(labeled: labeled)

                if compact && document.format == .pdf {
                    readerButton(L10n.t("更多", "More"), icon: "ellipsis", selected: toolbarPanel == .more) {
                        toggleToolbarPanel(.more)
                    }
                } else {
                    autoExcerptButton(labeled: labeled)
                }

                Spacer(minLength: 4)

                // Calm non-overlapping Web Reader / Original toggle right inside bottom strip
                if supportsWebToggle {
                    HStack(spacing: 2) {
                        webLayoutModeChip(L10n.t("纯净阅读", "Reader"), active: !controller.useOriginalWebLayout) {
                            controller.useOriginalWebLayout = false
                        }
                        webLayoutModeChip(L10n.t("原始网页", "Original"), active: controller.useOriginalWebLayout) {
                            controller.useOriginalWebLayout = true
                        }
                    }
                    .padding(2)
                    .background(StudyDesignTokens.secondarySurface, in: Capsule())
                }

                if showPDFZoom {
                    pdfCompactZoomControl
                }

                if showPaging {
                    pageStepper
                } else if let domain = document.sourceDomain {
                    Button {
                        if let raw = document.sourceURL, let url = URL(string: raw) {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "globe")
                                .font(.system(size: 10.5))
                            Text(domain)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .padding(.horizontal, 6)
                        .frame(height: 24)
                    }
                    .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
                    .help(L10n.t("在浏览器中打开原网页", "Open Original Web Page in Browser"))
                    .studyPointingHand()
                } else {
                    Text(document.format.displayName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, compact ? 8 : 12)
            .frame(height: 32)
        }
        .background(StudyDesignTokens.listBackground)
    }

    private func webLayoutModeChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                .padding(.horizontal, 7.5)
                .padding(.vertical, 2.5)
                .background(active ? StudyDesignTokens.cardBackground : Color.clear, in: Capsule())
                .foregroundStyle(active ? accentColor : StudyDesignTokens.secondaryText)
        }
        .buttonStyle(.plain)
        .studyPointingHand()
    }

    private var pdfCompactZoomControl: some View {
        HStack(spacing: 1) {
            Button(action: controller.zoomOut) {
                Image(systemName: "minus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 5, showHoverBackground: true))
            .help(L10n.t("缩小页面", "Zoom Out"))
            .studyPointingHand()

            Button(action: controller.resetZoom) {
                Text("\(Int((controller.zoomScale * 100).rounded()))%")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .frame(minWidth: 34, minHeight: 22)
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 5, showHoverBackground: true))
            .help(L10n.t("重置缩放以适应宽度", "Reset Zoom to Fit"))
            .studyPointingHand()

            Button(action: controller.zoomIn) {
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 5, showHoverBackground: true))
            .help(L10n.t("放大页面", "Zoom In"))
            .studyPointingHand()
        }
        .foregroundStyle(StudyDesignTokens.secondaryText)
    }

    private func readerViewportWidth(in width: CGFloat, drawerVisible: Bool) -> CGFloat {
        let drawerWidth = StudyReaderSidebarDrawer.drawerWidth + StudyHairlineDivider.thickness
        return max(1, width - (drawerVisible && canDockDrawerToSide(in: width) ? drawerWidth : 0))
    }

    private func canDockDrawerToSide(in width: CGFloat) -> Bool {
        width >= StudyReaderSidebarDrawer.drawerWidth + StudyHairlineDivider.thickness + 320
    }

    private var pageStepper: some View {
        HStack(spacing: 0) {
            readerButton(L10n.t("上一页", "Previous"), icon: "chevron.left",
                         help: L10n.t("上一页 / 上一章", "Previous Page / Chapter"),
                         enabled: controller.currentPageIndex > 0, action: controller.previousPage)

            Button {
                pageInputText = "\(controller.currentPageIndex + 1)"
                toggleToolbarPanel(.page)
            } label: {
                HStack(spacing: 3) {
                    if isCurrentPageBookmarked {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(accentColor)
                    }
                    Text("\(controller.currentPageIndex + 1) / \(max(1, controller.totalPageCount))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .fixedSize()
                }
                .padding(.horizontal, 6)
                .frame(minWidth: 34, minHeight: 24)
                .background(toolbarPanel == .page ? StudyDesignTokens.selectedFill(accent: accentColor) : .clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
            .studyPointingHand()
            .accessibilityLabel(L10n.t("跳页或书签", "Jump to Page or Bookmark"))
            .help(L10n.t("快速跳页或收藏当前页", "Jump to Page or Bookmark"))

            readerButton(L10n.t("下一页", "Next"), icon: "chevron.right",
                         help: L10n.t("下一页 / 下一章", "Next Page / Chapter"),
                         enabled: controller.currentPageIndex + 1 < controller.totalPageCount, action: controller.nextPage)
        }
    }

    private func modeButton(_ mode: StudyReaderInteractionMode, labeled: Bool) -> some View {
        readerButton(mode.shortTitle, icon: mode.systemImage, labeled: labeled,
                     selected: mode == controller.interactionMode, help: mode.tooltip) {
            setMode(mode)
        }
    }

    private func setMode(_ mode: StudyReaderInteractionMode) {
        toolbarPanel = nil
        controller.interactionMode = mode
    }

    private func annotationButton(labeled: Bool) -> some View {
        Button { toggleToolbarPanel(.annotation) } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(studyHex: controller.activeHighlightColorHex))
                    .frame(width: 10.5, height: 10.5)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.18), lineWidth: 0.9))
                if labeled {
                    Text(L10n.t("高亮", "Highlight"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                }
            }
            .fixedSize()
            .padding(.horizontal, labeled ? 6 : 4)
            .frame(minWidth: 24, minHeight: 24)
            .background(toolbarPanel == .annotation ? StudyDesignTokens.selectedFill(accent: accentColor) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
        .studyPointingHand()
        .help(L10n.t("选择高亮颜色与标记样式", "Highlight Color & Style"))
    }

    private func autoExcerptButton(labeled: Bool) -> some View {
        readerButton(
            L10n.t("即摘", "Auto"),
            icon: controller.isAutoExcerptEnabled ? "bolt.fill" : "bolt",
            labeled: labeled,
            selected: controller.isAutoExcerptEnabled,
            help: L10n.t("划词即摘：选中文本松手立即发送到思维导图", "Instant Excerpt: auto-send selected text straight to Mind Map")
        ) {
            withAnimation(StudyDesignTokens.microSpring) { controller.isAutoExcerptEnabled.toggle() }
        }
    }

    private func readerButton(
        _ title: String, icon: String, labeled: Bool = false, selected: Bool = false,
        help: String? = nil, enabled: Bool = true, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                if labeled { Text(title).font(.system(size: 11.5, weight: .medium)) }
            }
            .fixedSize()
            .padding(.horizontal, labeled ? 6 : 3.5)
            .frame(minWidth: 24, minHeight: 24)
            .background(selected ? StudyDesignTokens.selectedFill(accent: accentColor) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .foregroundStyle(selected ? accentColor : StudyDesignTokens.secondaryText)
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: !selected && enabled))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        .studyPointingHand(enabled)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(help ?? title)
    }

    private func toggleToolbarPanel(_ panel: ToolbarPanel) {
        toolbarPanel = toolbarPanel == panel ? nil : panel
    }

    private var readerSearchBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if isDrawerSearchVisible {
                    Spacer(minLength: 0)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5))
                            .foregroundStyle(accentColor)
                        TextField(L10n.t("在当前文档中查找…", "Find in document…"), text: $controller.searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .focused($isSearchInputFocused)
                            .onSubmit { stepSearchHit(delta: 1) }
                    }
                    .transition(.identity)
                }

                let hasQuery = !controller.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if !searchHits.isEmpty || (hasQuery && !isDrawerSearchVisible) {
                    Text(searchHits.isEmpty ? L10n.t("无匹配", "No matches") : "\(min(activeSearchHitIndex + 1, searchHits.count))/\(searchHits.count)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .fixedSize()
                }
                if searchHits.count > 1 {
                    readerButton(L10n.t("上一个", "Previous"), icon: "chevron.up") { stepSearchHit(delta: -1) }
                    readerButton(L10n.t("下一个", "Next"), icon: "chevron.down") { stepSearchHit(delta: 1) }
                }
                readerButton(L10n.t("关闭搜索", "Close Find"), icon: "xmark") { controller.isSearchBarVisible = false }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            StudyHairlineDivider(axis: .horizontal)
        }
        .background(StudyDesignTokens.listBackground)
    }

    private var readingProgressHairline: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(StudyDesignTokens.hairlineDivider)
                Rectangle()
                    .fill(accentColor.opacity(0.88))
                    .frame(width: max(0, min(geo.size.width, geo.size.width * CGFloat(controller.readingProgress))))
                    .animation(.easeOut(duration: 0.18), value: controller.readingProgress)
            }
        }
        .frame(height: 1.5)
    }

    private var annotationControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                annotationSwatches
                annotationStyles(labeled: true)
            }
            HStack(spacing: 5) {
                annotationSwatches
                annotationStyles(labeled: false)
            }
            VStack(spacing: 2) {
                annotationSwatches
                annotationStyles(labeled: false)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity)
    }

    private var annotationSwatches: some View {
        HStack(spacing: 2) {
            ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                let selected = swatch.hex.caseInsensitiveCompare(controller.activeHighlightColorHex) == .orderedSame
                Button { controller.activeHighlightColorHex = swatch.hex } label: {
                    Circle()
                        .fill(swatch.color)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(.primary.opacity(selected ? 0.85 : 0.16),
                                                       lineWidth: selected ? 1.5 : 0.9))
                        .frame(width: 22, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
                .studyPointingHand()
                .accessibilityLabel(swatch.localizedLabel)
                .help(swatch.localizedLabel)
            }
        }
        .fixedSize()
    }

    private func annotationStyles(labeled: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(StudyReaderAnnotationStyle.allCases.filter { $0 != .box || document.format == .pdf }) { style in
                readerButton(style.title, icon: style.systemImage, labeled: labeled,
                             selected: controller.activeAnnotationStyle == style) {
                    controller.activeAnnotationStyle = style
                }
            }
        }
        .fixedSize()
    }

    private var pageJumpControls: some View {
        HStack(spacing: 7) {
            Text(document.format == .pdf ? L10n.t("跳转到页", "Go to Page") : L10n.t("跳转到章", "Go to Chapter"))
                .font(.system(size: 12, weight: .medium))
                .fixedSize()
            TextField(L10n.t("页码", "Page"), text: $pageInputText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .focused($isPageInputFocused)
                .frame(width: 52)
                .onSubmit(commitPageJump)
            Button(L10n.t("前往", "Go"), action: commitPageJump)
                .buttonStyle(.bordered)
                .controlSize(.small)
            Spacer(minLength: 0)
            readerButton(
                isCurrentPageBookmarked ? L10n.t("取消书签", "Remove Bookmark") : L10n.t("收藏本页", "Bookmark Page"),
                icon: isCurrentPageBookmarked ? "bookmark.fill" : "bookmark",
                labeled: true,
                selected: isCurrentPageBookmarked
            ) {
                toggleBookmark(at: controller.currentPageIndex)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .onAppear { isPageInputFocused = true }
    }

    private func commitPageJump() {
        if let parsed = Int(pageInputText.trimmingCharacters(in: .whitespaces)), parsed >= 1 {
            controller.goToPage(parsed - 1)
            toolbarPanel = nil
        } else {
            pageInputText = "\(controller.currentPageIndex + 1)"
        }
    }

    // MARK: - Main Multi-Format Document Stage

    @ViewBuilder
    private var mainDocumentStage: some View {
        if isLoadingDocument || loadedSourceIdentity != sourceIdentity {
            loadingSkeletonView
        } else if let err = loadErrorMessage {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(StudyDesignTokens.secondarySurface)
                        .frame(width: 52, height: 52)
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                }
                Text(L10n.t("无法加载文档", "Unable to Load Document"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                Text(err)
                    .font(.system(size: 12.5))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudyPaperTonePalette.palette(for: effectivePaperTone).backgroundColor)
        } else {
            switch loadedContent {
            case .pdf(let pdfDoc, _):
                HStack(spacing: 0) {
                    StudyPDFKitBridgeView(
                        document: document,
                        pdfDocument: pdfDoc,
                        excerpts: excerpts,
                        inkStrokes: inkStrokes,
                        selectedExcerptId: selectedExcerptId,
                        controller: controller,
                        paperTone: effectivePaperTone,
                        snapshotDirectoryURL: snapshotDirectoryURL,
                        accentColor: accentColor,
                        showHighlights: controller.showHighlights,
                        showMarginNotes: controller.showMarginNotes,
                        onCreateExcerpt: onCreateExcerpt,
                        onSelectExcerpt: onSelectExcerpt,
                        onDeleteExcerpt: onDeleteExcerpt,
                        onAddInkStroke: onAddInkStroke,
                        onDeleteInkStroke: onDeleteInkStroke,
                        onUpdateReadingPosition: onUpdateReadingPosition
                    )

                    if controller.isCompareSplitVisible {
                        StudyHairlineDivider(axis: .vertical)
                        pdfReferenceComparePane(pdfDoc: pdfDoc)
                            .frame(minWidth: 240, idealWidth: 320, maxWidth: 420)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }

            case .rich(let payload):
                StudyRichWebReaderView(
                    document: document,
                    payload: payload,
                    excerpts: excerpts,
                    selectedExcerptId: selectedExcerptId,
                    controller: controller,
                    paperTone: effectivePaperTone,
                    accentColor: accentColor,
                    accentHex: accentHex,
                    onCreateExcerpt: onCreateExcerpt,
                    onSelectExcerpt: onSelectExcerpt,
                    onUpdateReadingPosition: onUpdateReadingPosition
                )

            case .image(let img, let pixelSize, _):
                StudyImageReaderView(
                    document: document,
                    image: img,
                    pixelSize: pixelSize,
                    excerpts: excerpts,
                    selectedExcerptId: selectedExcerptId,
                    controller: controller,
                    paperTone: effectivePaperTone,
                    snapshotDirectoryURL: snapshotDirectoryURL,
                    accentColor: accentColor,
                    onCreateExcerpt: onCreateExcerpt,
                    onSelectExcerpt: onSelectExcerpt
                )

            case .none:
                loadingSkeletonView
            }
        }
    }

    private var loadingSkeletonView: some View {
        let palette = StudyPaperTonePalette.palette(for: effectivePaperTone)
        return VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.surfaceColor)
                .frame(width: 240, height: 22)
            ForEach(0..<5, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(palette.surfaceColor.opacity(0.85))
                    .frame(height: 13)
                    .frame(maxWidth: idx == 4 ? 320 : .infinity)
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.t("正在解析文档…", "Preparing document…"))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.mutedForegroundColor)
            }
            .padding(.top, 8)
            Spacer()
        }
        .padding(.horizontal, 44)
        .padding(.top, 42)
        .frame(maxWidth: 740, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.backgroundColor)
    }

    private func pdfReferenceComparePane(pdfDoc: PDFDocument) -> some View {
        let clampedIdx = min(max(0, controller.comparePageIndex), max(0, pdfDoc.pageCount - 1))
        let requestedRotation = controller.pageRotationDegrees
        let request = StudyPDFThumbnailRequestID(
            document: pdfDoc,
            documentId: document.id,
            pageIndex: clampedIdx,
            rotation: requestedRotation,
            targetSize: CGSize(width: 720, height: 980),
            generation: nil
        )
        let img = compareThumbnailCache.matches(
            pdfDoc, pageIndex: clampedIdx, rotation: requestedRotation
        ) ? compareThumbnailCache.image : nil

        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Label(L10n.t("对照页 P.\(clampedIdx + 1)", "Compare P.\(clampedIdx + 1)"), systemImage: "rectangle.split.2x1")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)

                Spacer()

                Button { controller.comparePageIndex = max(0, clampedIdx - 1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 5))
                .disabled(clampedIdx <= 0)
                .studyPointingHand(clampedIdx > 0)

                Button { controller.comparePageIndex = min(max(0, pdfDoc.pageCount - 1), clampedIdx + 1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 5))
                .disabled(clampedIdx + 1 >= pdfDoc.pageCount)
                .studyPointingHand(clampedIdx + 1 < pdfDoc.pageCount)

                Button {
                    withAnimation(StudyDesignTokens.panelSpring) {
                        controller.isCompareSplitVisible = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 5))
                .studyPointingHand()
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(StudyDesignTokens.sidebarBackground)

            StudyHairlineDivider(axis: .horizontal)

            ScrollView {
                if let img {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding(12)
                        .shadow(color: Color.black.opacity(0.08), radius: 5, x: 0, y: 2)
                } else {
                    ProgressView()
                        .padding(.top, 60)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudyPaperTonePalette.palette(for: effectivePaperTone).backgroundColor)
        }
        .task(id: request) {
            guard !Task.isCancelled,
                  !compareThumbnailCache.matches(
                    pdfDoc, pageIndex: clampedIdx, rotation: requestedRotation
                  ) else { return }
            guard let page = pdfDoc.page(at: clampedIdx) else { return }
            let targetSourceIdentity = sourceIdentity
            let result = CompareThumbnailResult()
            nonisolated(unsafe) let unsafePage = page
            await StudyWorkAdmission.shared.run(kind: .pdf, priority: .userInitiated) {
                let rendered = unsafePage.thumbnail(of: CGSize(width: 720, height: 980), for: .cropBox)
                await MainActor.run { result.image = rendered }
            }
            let currentIndex = min(max(0, controller.comparePageIndex), max(0, pdfDoc.pageCount - 1))
            guard !Task.isCancelled,
                  targetSourceIdentity == sourceIdentity,
                  loadedPDFDocument === pdfDoc,
                  controller.pageRotationDegrees == requestedRotation,
                  currentIndex == clampedIdx,
                  let rendered = result.image else { return }
            compareThumbnailCache = CompareThumbnail(
                document: pdfDoc,
                pageIndex: clampedIdx,
                rotation: requestedRotation,
                image: rendered
            )
        }
    }

    // MARK: - Asynchronous Cached Off-Main-Thread Document Loading

    private func startAsyncDocumentLoad() {
        loadTask?.cancel()
        cancelPendingSearch()
        loadErrorMessage = nil
        controller.resetNavigation()
        if document.format != .pdf {
            if controller.activeAnnotationStyle == .box { controller.activeAnnotationStyle = .highlight }
            if controller.interactionMode == .rectSnapshot || controller.interactionMode == .inkAnnotation {
                controller.interactionMode = .selectText
            }
        }
        pdfSearchMatches = [:]
        searchHits = []
        activeSearchHitIndex = 0
        bookmarks = loadMergedBookmarks(for: document)

        let targetIdentity = sourceIdentity
        let doc = document
        let fileURL = URL(fileURLWithPath: doc.filePath)
        let formatKind = StudyReaderContentKind.resolve(format: doc.format, fileURL: fileURL)

        isLoadingDocument = true
        loadTask = Task {
            do {
                let content = try await StudyDocumentContentCache.shared.load(
                    documentId: doc.id,
                    fileURL: fileURL,
                    formatKind: formatKind,
                    fallbackTitle: doc.title,
                    sourceURL: doc.sourceURL ?? doc.metadata.sourceURL
                )
                guard !Task.isCancelled, targetIdentity == sourceIdentity else { return }

                loadedContent = content
                loadedSourceIdentity = targetIdentity
                isLoadingDocument = false

                switch content {
                case .pdf(let pdf, _):
                    let count = max(1, pdf.pageCount)
                    controller.totalPageCount = count
                    let startPage = min(max(0, doc.currentPage), count - 1)
                    controller.currentPageIndex = startPage
                    controller.readingProgress = doc.readingProgress > 0
                        ? doc.readingProgress
                        : (count > 1 ? Double(startPage + 1) / Double(count) : 1.0)
                    pageInputText = "\(startPage + 1)"

                case .rich(let payload):
                    let count = max(1, payload.chapters.count)
                    controller.totalPageCount = count
                    let startCh = min(max(0, doc.currentPage), count - 1)
                    controller.currentPageIndex = startCh
                    controller.readingProgress = doc.readingProgress > 0
                        ? doc.readingProgress
                        : (count > 1 ? Double(startCh + 1) / Double(count) : 1.0)
                    pageInputText = "\(startCh + 1)"

                case .image:
                    controller.totalPageCount = 1
                    controller.currentPageIndex = 0
                    controller.readingProgress = 1.0
                    pageInputText = "1"
                }

                if doc.pageCount != controller.totalPageCount {
                    onUpdateReadingPosition(controller.currentPageIndex, controller.readingProgress)
                }
                applyPendingJump()
                restoreVisibleSearch()
            } catch {
                guard !Task.isCancelled, targetIdentity == sourceIdentity else { return }
                loadedContent = nil
                loadedSourceIdentity = targetIdentity
                isLoadingDocument = false
                loadErrorMessage = error.localizedDescription
                controller.totalPageCount = max(1, doc.pageCount)
            }
        }
    }

    // MARK: - Asynchronous Full-Text Search

    private var isDrawerSearchVisible: Bool { controller.isDrawerVisible && controller.activeDrawerTab == .search }
    private var isDocumentSearchVisible: Bool { controller.isSearchBarVisible || isDrawerSearchVisible }

    private func cancelPendingSearch() {
        searchDebounceTask?.cancel()
        searchDebounceTask = nil
    }

    private func restoreVisibleSearch() {
        guard isDocumentSearchVisible, searchDebounceTask == nil else { return }
        scheduleSearch(query: controller.searchQuery)
    }

    private func scheduleSearch(query rawQuery: String) {
        cancelPendingSearch()
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            pdfSearchMatches = [:]
            searchHits = []
            activeSearchHitIndex = 0
            return
        }
        guard loadErrorMessage == nil, let content = loadedContent else { return }

        searchDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            switch content {
            case .pdf(let pdf, _):
                nonisolated(unsafe) let unsafePDF = pdf
                let matches = await Task.detached(priority: .userInitiated) {
                    StudyPDFSourceGeometry.searchMatches(in: unsafePDF, query: query)
                }.value
                guard !Task.isCancelled else { return }
                pdfSearchMatches = Dictionary(uniqueKeysWithValues: matches.map { ($0.hit.id, $0) })
                searchHits = matches.map(\.hit)
                activeSearchHitIndex = 0

            case .rich(let payload):
                let hits = await Task.detached(priority: .userInitiated) {
                    payload.search(query: query)
                }.value
                guard !Task.isCancelled else { return }
                pdfSearchMatches = [:]
                searchHits = hits
                activeSearchHitIndex = 0

            case .image:
                searchHits = []
                activeSearchHitIndex = 0
            }
        }
    }

    private func stepSearchHit(delta: Int) {
        guard !searchHits.isEmpty else { return }
        let next = (activeSearchHitIndex + delta + searchHits.count) % searchHits.count
        activeSearchHitIndex = next
        openSearchHit(searchHits[next])
    }

    private func openSearchHit(_ hit: StudySearchHit) {
        controller.scrollToPageAndHighlight(
            pageIndex: hit.pageIndex,
            rect: pdfSearchMatches[hit.id]?.verifiedRect,
            chapterId: hit.chapterId,
            quoteText: hit.matchedText,
            isSearchMatch: true
        )
    }

    // MARK: - Bookmarks & Ink Helpers

    private func toggleBookmark(at pageIndex: Int) {
        if let existing = bookmarks.first(where: { $0.pageIndex == pageIndex }) {
            removeBookmark(existing.id)
        } else {
            let label: String = {
                if document.format == .pdf {
                    return L10n.t("第 \(pageIndex + 1) 页书签", "Page \(pageIndex + 1)")
                }
                if let payload = loadedRichPayload, payload.chapters.indices.contains(pageIndex) {
                    return payload.chapters[pageIndex].title
                }
                return L10n.t("章节 \(pageIndex + 1)", "Chapter \(pageIndex + 1)")
            }()
            let chapterId = document.format == .pdf ? nil : loadedRichPayload?.chapters.first(where: { $0.index == pageIndex })?.id
            let bookmark = StudyBookmarkItem(pageIndex: pageIndex, chapterId: chapterId, label: label)
            if let onBookmarkChange {
                onBookmarkChange(bookmark, false)
            } else {
                bookmarks.append(bookmark)
                bookmarks.sort { $0.pageIndex < $1.pageIndex }
                persistBookmarksLocally(bookmarks, documentId: document.id)
            }
        }
    }

    private func removeBookmark(_ id: UUID) {
        guard let index = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        if let onBookmarkChange {
            onBookmarkChange(bookmarks[index], true)
        } else {
            bookmarks.remove(at: index)
            persistBookmarksLocally(bookmarks, documentId: document.id)
        }
    }

    private func bookmarkStorageKey(for documentId: UUID) -> String {
        "aexus.study.reader.bookmarks.\(documentId.uuidString)"
    }

    private func loadMergedBookmarks(for doc: StudyDocument) -> [StudyBookmarkItem] {
        if onBookmarkChange != nil { return doc.metadata.bookmarks }
        var mergedByPage: [Int: StudyBookmarkItem] = [:]
        for bm in doc.metadata.bookmarks {
            mergedByPage[bm.pageIndex] = bm
        }
        if let raw = UserDefaults.standard.data(forKey: bookmarkStorageKey(for: doc.id)),
           let stored = try? JSONDecoder().decode([StudyBookmarkItem].self, from: raw) {
            for bm in stored {
                mergedByPage[bm.pageIndex] = bm
            }
        }
        return mergedByPage.values.sorted { $0.pageIndex < $1.pageIndex }
    }

    private func persistBookmarksLocally(_ list: [StudyBookmarkItem], documentId: UUID) {
        if let encoded = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(encoded, forKey: bookmarkStorageKey(for: documentId))
        }
    }

    private func undoLastStrokeOnCurrentPage() {
        let currentIdx = controller.currentPageIndex
        if let last = inkStrokes.last(where: { $0.pageIndex == currentIdx }) {
            onDeleteInkStroke(last.id)
        }
    }

    private func clearStrokesOnCurrentPage() {
        let currentIdx = controller.currentPageIndex
        if let onClearPageInkStrokes {
            onClearPageInkStrokes(currentIdx)
        } else {
            for id in inkStrokes.filter({ $0.pageIndex == currentIdx }).map(\.id) {
                onDeleteInkStroke(id)
            }
        }
    }
}
