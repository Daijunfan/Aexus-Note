import Foundation
import SwiftUI
import AppKit
import PDFKit
import AexusCore

// MARK: - Unified Multi-Format MarginNote Study Document Reader (.pdf / .epub / .markdown / .text)

public struct StudyDocumentReaderView: View {
    public let document: StudyDocument
    public let excerpts: [StudyExcerpt]
    public let inkStrokes: [StudyInkStroke]
    public let selectedExcerptId: UUID?
    public let externalController: StudyReaderController?
    public let jumpRequest: StudyReaderJumpRequest?
    public let snapshotDirectoryURL: URL?
    public let accentColor: Color
    public let onCreateExcerpt: (StudyExcerptDraft) -> Void
    public let onSelectExcerpt: (StudyExcerpt) -> Void
    public let onDeleteExcerpt: ((UUID) -> Void)?
    public let onAddInkStroke: (StudyInkStroke) -> Void
    public let onDeleteInkStroke: (UUID) -> Void
    public let onClearPageInkStrokes: ((Int) -> Void)?
    public let onUpdateReadingPosition: (_ currentPage: Int, _ progress: Double) -> Void
    public let onChangePaperTone: (StudyPaperTone) -> Void

    @StateObject private var internalController = StudyReaderController()
    @State private var loadedPDFDocument: PDFDocument? = nil
    @State private var loadedFlowBook: StudyFlowBook = .empty()
    @State private var pdfOutlineItems: [StudyOutlineItem] = []
    @State private var searchHits: [StudySearchHit] = []
    @State private var activeSearchHitIndex: Int = 0
    @State private var bookmarks: [StudyBookmarkItem] = []
    @State private var pageInputText: String = "1"
    @State private var isColorPopoverPresented: Bool = false
    @State private var isDisplayPopoverPresented: Bool = false
    @State private var showHighlights: Bool = true
    @State private var showMarginNotes: Bool = true
    @State private var loadErrorMessage: String? = nil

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
        snapshotDirectoryURL: URL? = nil,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        onCreateExcerpt: @escaping (StudyExcerptDraft) -> Void = { _ in },
        onSelectExcerpt: @escaping (StudyExcerpt) -> Void = { _ in },
        onDeleteExcerpt: ((UUID) -> Void)? = nil,
        onAddInkStroke: @escaping (StudyInkStroke) -> Void = { _ in },
        onDeleteInkStroke: @escaping (UUID) -> Void = { _ in },
        onClearPageInkStrokes: ((Int) -> Void)? = nil,
        onUpdateReadingPosition: @escaping (_ currentPage: Int, _ progress: Double) -> Void = { _, _ in },
        onChangePaperTone: @escaping (StudyPaperTone) -> Void = { _ in }
    ) {
        self.document = document
        self.excerpts = excerpts
        self.inkStrokes = inkStrokes
        self.selectedExcerptId = selectedExcerptId
        self.externalController = controller
        self.jumpRequest = jumpRequest
        self.snapshotDirectoryURL = snapshotDirectoryURL
        self.accentColor = accentColor
        self.onCreateExcerpt = onCreateExcerpt
        self.onSelectExcerpt = onSelectExcerpt
        self.onDeleteExcerpt = onDeleteExcerpt
        self.onAddInkStroke = onAddInkStroke
        self.onDeleteInkStroke = onDeleteInkStroke
        self.onClearPageInkStrokes = onClearPageInkStrokes
        self.onUpdateReadingPosition = onUpdateReadingPosition
        self.onChangePaperTone = onChangePaperTone
    }

    /// Convenience initializer accepting `storageRootURL` (automatically scoping snapshots under `<storageRootURL>/Snapshots`).
    public init(
        document: StudyDocument,
        excerpts: [StudyExcerpt] = [],
        inkStrokes: [StudyInkStroke] = [],
        selectedExcerptId: UUID? = nil,
        controller: StudyReaderController? = nil,
        jumpRequest: StudyReaderJumpRequest? = nil,
        storageRootURL: URL?,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        onCreateExcerpt: @escaping (StudyExcerptDraft) -> Void = { _ in },
        onSelectExcerpt: @escaping (StudyExcerpt) -> Void = { _ in },
        onDeleteExcerpt: ((UUID) -> Void)? = nil,
        onAddInkStroke: @escaping (StudyInkStroke) -> Void = { _ in },
        onDeleteInkStroke: @escaping (UUID) -> Void = { _ in },
        onClearPageInkStrokes: ((Int) -> Void)? = nil,
        onUpdateReadingPosition: @escaping (_ currentPage: Int, _ progress: Double) -> Void = { _, _ in },
        onChangePaperTone: @escaping (StudyPaperTone) -> Void = { _ in }
    ) {
        self.init(
            document: document,
            excerpts: excerpts,
            inkStrokes: inkStrokes,
            selectedExcerptId: selectedExcerptId,
            controller: controller,
            jumpRequest: jumpRequest,
            snapshotDirectoryURL: storageRootURL?.appendingPathComponent("Snapshots", isDirectory: true),
            accentColor: accentColor,
            onCreateExcerpt: onCreateExcerpt,
            onSelectExcerpt: onSelectExcerpt,
            onDeleteExcerpt: onDeleteExcerpt,
            onAddInkStroke: onAddInkStroke,
            onDeleteInkStroke: onDeleteInkStroke,
            onClearPageInkStrokes: onClearPageInkStrokes,
            onUpdateReadingPosition: onUpdateReadingPosition,
            onChangePaperTone: onChangePaperTone
        )
    }

    public var body: some View {
        StudyDocumentReaderBodyView(
            document: document,
            excerpts: excerpts,
            inkStrokes: inkStrokes,
            selectedExcerptId: selectedExcerptId,
            controller: activeController,
            jumpRequest: jumpRequest,
            snapshotDirectoryURL: snapshotDirectoryURL,
            accentColor: accentColor,
            loadedPDFDocument: $loadedPDFDocument,
            loadedFlowBook: $loadedFlowBook,
            pdfOutlineItems: $pdfOutlineItems,
            searchHits: $searchHits,
            activeSearchHitIndex: $activeSearchHitIndex,
            bookmarks: $bookmarks,
            pageInputText: $pageInputText,
            isColorPopoverPresented: $isColorPopoverPresented,
            isDisplayPopoverPresented: $isDisplayPopoverPresented,
            showHighlights: $showHighlights,
            showMarginNotes: $showMarginNotes,
            loadErrorMessage: $loadErrorMessage,
            onCreateExcerpt: onCreateExcerpt,
            onSelectExcerpt: onSelectExcerpt,
            onDeleteExcerpt: onDeleteExcerpt,
            onAddInkStroke: onAddInkStroke,
            onDeleteInkStroke: onDeleteInkStroke,
            onClearPageInkStrokes: onClearPageInkStrokes,
            onUpdateReadingPosition: onUpdateReadingPosition,
            onChangePaperTone: onChangePaperTone
        )
    }
}

// MARK: - Observed Inner Container (Reacts cleanly to `@ObservedObject controller`)

private struct StudyDocumentReaderBodyView: View {
    let document: StudyDocument
    let excerpts: [StudyExcerpt]
    let inkStrokes: [StudyInkStroke]
    let selectedExcerptId: UUID?
    @ObservedObject var controller: StudyReaderController
    let jumpRequest: StudyReaderJumpRequest?
    let snapshotDirectoryURL: URL?
    let accentColor: Color

    @Binding var loadedPDFDocument: PDFDocument?
    @Binding var loadedFlowBook: StudyFlowBook
    @Binding var pdfOutlineItems: [StudyOutlineItem]
    @Binding var searchHits: [StudySearchHit]
    @Binding var activeSearchHitIndex: Int
    @Binding var bookmarks: [StudyBookmarkItem]
    @Binding var pageInputText: String
    @Binding var isColorPopoverPresented: Bool
    @Binding var isDisplayPopoverPresented: Bool
    @Binding var showHighlights: Bool
    @Binding var showMarginNotes: Bool
    @Binding var loadErrorMessage: String?

    let onCreateExcerpt: (StudyExcerptDraft) -> Void
    let onSelectExcerpt: (StudyExcerpt) -> Void
    let onDeleteExcerpt: ((UUID) -> Void)?
    let onAddInkStroke: (StudyInkStroke) -> Void
    let onDeleteInkStroke: (UUID) -> Void
    let onClearPageInkStrokes: ((Int) -> Void)?
    let onUpdateReadingPosition: (_ currentPage: Int, _ progress: Double) -> Void
    let onChangePaperTone: (StudyPaperTone) -> Void

    @State private var localPaperTone: StudyPaperTone = .paper

    private var effectiveOutline: [StudyOutlineItem] {
        document.format == .pdf ? pdfOutlineItems : loadedFlowBook.outline
    }

    private var currentPageStrokeCount: Int {
        inkStrokes.filter { $0.pageIndex == controller.currentPageIndex }.count
    }

    private var isCurrentPageBookmarked: Bool {
        bookmarks.contains { $0.pageIndex == controller.currentPageIndex }
    }

    var body: some View {
        VStack(spacing: 0) {
            readerToolbar
            readingProgressHairline

            if controller.isSearchBarVisible {
                inlineSearchBar
                StudyHairlineDivider(axis: .horizontal)
            }

            HStack(spacing: 0) {
                if controller.isDrawerVisible {
                    StudyReaderSidebarDrawer(
                        document: document,
                        pdfDocument: loadedPDFDocument,
                        outlineItems: effectiveOutline,
                        searchHits: searchHits,
                        bookmarks: bookmarks,
                        excerpts: excerpts,
                        controller: controller,
                        accentColor: accentColor,
                        onSelectOutline: { item in
                            controller.scrollToPageAndHighlight(
                                pageIndex: item.pageIndex,
                                chapterId: item.chapterId
                            )
                        },
                        onSelectSearchHit: { hit in
                            controller.scrollToPageAndHighlight(
                                pageIndex: hit.pageIndex,
                                rect: hit.normalizedRect,
                                chapterId: hit.chapterId,
                                quoteText: hit.matchedText
                            )
                        },
                        onToggleBookmark: { pageIdx in
                            toggleBookmark(at: pageIdx)
                        },
                        onRemoveBookmark: { id in
                            bookmarks.removeAll { $0.id == id }
                            persistBookmarksLocally(bookmarks, documentId: document.id)
                        }
                    )
                    StudyHairlineDivider(axis: .vertical)
                }

                ZStack(alignment: .bottom) {
                    mainDocumentStage

                    if controller.interactionMode == .inkAnnotation {
                        StudyFloatingInkPaletteView(
                            controller: controller,
                            accentColor: accentColor,
                            pageStrokeCount: currentPageStrokeCount,
                            onUndoLastStroke: undoLastStrokeOnCurrentPage,
                            onClearPageStrokes: clearStrokesOnCurrentPage,
                            onCloseInkMode: {
                                withAnimation(StudyDesignTokens.microSpring) {
                                    controller.interactionMode = .selectText
                                }
                            }
                        )
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(StudyDesignTokens.editorBackground)
        .onAppear {
            localPaperTone = document.paperTone
            reloadDocumentSource()
            if let jumpRequest {
                controller.applyJumpRequest(jumpRequest)
            }
        }
        .onChange(of: document.id) { _, _ in
            localPaperTone = document.paperTone
            reloadDocumentSource()
        }
        .onChange(of: document.filePath) { _, _ in
            reloadDocumentSource()
        }
        .onChange(of: document.paperTone) { _, newTone in
            if localPaperTone != newTone {
                localPaperTone = newTone
            }
        }
        .onChange(of: controller.currentPageIndex) { _, newIdx in
            pageInputText = "\(newIdx + 1)"
        }
        .onChange(of: controller.searchQuery) { _, newQuery in
            executeFullTextSearch(query: newQuery)
        }
        .onChange(of: jumpRequest?.id) { _, _ in
            if let jumpRequest {
                controller.applyJumpRequest(jumpRequest)
            }
        }
    }

    // MARK: - Top Toolbar (Responsive Full / Compact Split Layout)

    private var readerToolbar: some View {
        ViewThatFits(in: .horizontal) {
            readerToolbarRow(isCompact: false)
            readerToolbarRow(isCompact: true)
        }
        .frame(height: 42)
        .background(StudyDesignTokens.sidebarBackground)
    }

    private func readerToolbarRow(isCompact: Bool) -> some View {
        HStack(spacing: isCompact ? 4 : 6) {
            // 1. Left Drawer Toggle
            Button {
                controller.toggleDrawer()
            } label: {
                Image(systemName: "sidebar.leading")
                    .font(.system(size: 13.5, weight: controller.isDrawerVisible ? .semibold : .medium))
                    .foregroundStyle(controller.isDrawerVisible ? accentColor : StudyDesignTokens.secondaryText)
                    .frame(width: 27, height: 27)
                    .background(
                        controller.isDrawerVisible ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .help("目录 / 缩略图 / 搜索 / 书签导航")
            .studyPointingHand()

            StudyHairlineDivider(axis: .vertical)
                .frame(height: 15)

            // 2. Page / Chapter Stepper & Jump Input
            HStack(spacing: 2) {
                Button {
                    controller.previousPage()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(controller.currentPageIndex > 0 ? StudyDesignTokens.primaryText : StudyDesignTokens.tertiaryText)
                        .frame(width: 20, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(controller.currentPageIndex <= 0)
                .studyPointingHand(controller.currentPageIndex > 0)

                TextField("1", text: $pageInputText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 30, height: 21)
                    .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .onSubmit {
                        if let parsed = Int(pageInputText.trimmingCharacters(in: .whitespaces)), parsed >= 1 {
                            controller.goToPage(parsed - 1)
                        } else {
                            pageInputText = "\(controller.currentPageIndex + 1)"
                        }
                    }

                Text("/\(max(1, controller.totalPageCount))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .fixedSize()

                Button {
                    controller.nextPage()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(controller.currentPageIndex + 1 < controller.totalPageCount ? StudyDesignTokens.primaryText : StudyDesignTokens.tertiaryText)
                        .frame(width: 20, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(controller.currentPageIndex + 1 >= controller.totalPageCount)
                .studyPointingHand(controller.currentPageIndex + 1 < controller.totalPageCount)
            }

            StudyHairlineDivider(axis: .vertical)
                .frame(height: 15)

            // 3. Three Primary MarginNote Interaction Modes + Auto-Excerpt + Color Swatch
            HStack(spacing: 2) {
                ForEach(StudyReaderInteractionMode.allCases) { mode in
                    if mode != .rectSnapshot || document.format == .pdf {
                        let isSelected = controller.interactionMode == mode
                        Button {
                            withAnimation(StudyDesignTokens.microSpring) {
                                controller.interactionMode = mode
                            }
                        } label: {
                            HStack(spacing: 3.5) {
                                Image(systemName: mode.systemImage)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                if !isCompact {
                                    Text(mode.title)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            }
                            .padding(.horizontal, isCompact ? 7 : 8)
                            .padding(.vertical, 4.5)
                            .background(
                                isSelected ? StudyDesignTokens.cardBackground : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .help(mode.tooltip)
                        .studyPointingHand()
                    }
                }
            }
            .padding(2)
            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))

            // Auto-Excerpt (`划词即摘`) Bolt Toggle
            Button {
                controller.isAutoExcerptEnabled.toggle()
            } label: {
                HStack(spacing: 2.5) {
                    Image(systemName: controller.isAutoExcerptEnabled ? "bolt.fill" : "bolt")
                        .font(.system(size: 11.5, weight: .semibold))
                    if !isCompact {
                        Text("即摘")
                            .font(.system(size: 11, weight: .semibold))
                            .fixedSize()
                    }
                }
                .padding(.horizontal, isCompact ? 6 : 7)
                .padding(.vertical, 4.5)
                .background(
                    controller.isAutoExcerptEnabled ? accentColor.opacity(0.18) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .stroke(controller.isAutoExcerptEnabled ? accentColor.opacity(0.45) : StudyDesignTokens.subtleBorder, lineWidth: 0.6)
                )
                .foregroundStyle(controller.isAutoExcerptEnabled ? accentColor : StudyDesignTokens.secondaryText)
            }
            .buttonStyle(.plain)
            .help("划词即摘：开启后划词或框选松手立即生成摘录卡")
            .studyPointingHand()

            // Active Highlighter Swatch Picker Popover
            Button {
                isColorPopoverPresented.toggle()
            } label: {
                Circle()
                    .fill(Color(studyHex: controller.activeHighlightColorHex))
                    .frame(width: 15, height: 15)
                    .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.75))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("选择默认高亮摘录颜色与样式")
            .studyPointingHand()
            .popover(isPresented: $isColorPopoverPresented, arrowEdge: .bottom) {
                highlighterStylePopoverContent
            }

            Spacer(minLength: 2)

            // 4. Zoom Controls
            HStack(spacing: 1) {
                Button {
                    controller.zoomOut()
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(width: 20, height: 24)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Button {
                    controller.resetZoom()
                } label: {
                    Text("\(Int((controller.zoomScale * 100).rounded()))%")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .fixedSize()
                        .frame(minWidth: 36)
                }
                .buttonStyle(.plain)
                .help("点击重置为 100% 适应页宽")
                .studyPointingHand()

                Button {
                    controller.zoomIn()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(width: 20, height: 24)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
            .foregroundStyle(StudyDesignTokens.secondaryText)

            if !isCompact {
                StudyHairlineDivider(axis: .vertical)
                    .frame(height: 15)

                // 5. Paper Tone Switcher (Full mode shows labels; Compact mode puts dots in compact pill)
                paperToneSegmentSwitcher(compact: false)
            } else {
                paperToneSegmentSwitcher(compact: true)
            }

            // 6. Display & Spread Options (PDF Dual Compare, Spread, Rotate, Highlights)
            if document.format == .pdf {
                Button {
                    controller.toggleCompareSplit()
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 12.5, weight: controller.isCompareSplitVisible ? .semibold : .medium))
                        .foregroundStyle(controller.isCompareSplitVisible ? accentColor : StudyDesignTokens.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("双页同屏对照阅读")
                .studyPointingHand()
            }

            Button {
                isDisplayPopoverPresented.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("版式、旋转与标注显隐设置")
            .studyPointingHand()
            .popover(isPresented: $isDisplayPopoverPresented, arrowEdge: .bottom) {
                displayOptionsPopoverContent
            }

            // 7. Bookmark & Full-Text Search (`⌘F`)
            Button {
                toggleBookmark(at: controller.currentPageIndex)
            } label: {
                Image(systemName: isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isCurrentPageBookmarked ? accentColor : StudyDesignTokens.secondaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(isCurrentPageBookmarked ? "取消本页书签" : "添加本页书签")
            .studyPointingHand()

            Button {
                controller.toggleSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5, weight: controller.isSearchBarVisible ? .semibold : .medium))
                    .foregroundStyle(controller.isSearchBarVisible ? accentColor : StudyDesignTokens.secondaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f", modifiers: [.command])
            .help("在文献中搜索 (⌘F)")
            .studyPointingHand()
        }
        .padding(.horizontal, isCompact ? 8 : 10)
    }

    private func paperToneSegmentSwitcher(compact: Bool) -> some View {
        HStack(spacing: compact ? 2 : 3) {
            ForEach(StudyPaperTone.allCases, id: \.rawValue) { tone in
                let pal = StudyPaperTonePalette.palette(for: tone)
                let isSelected = localPaperTone == tone
                Button {
                    localPaperTone = tone
                    onChangePaperTone(tone)
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(studyHex: pal.dotHex))
                            .frame(width: compact ? 10 : 9, height: compact ? 10 : 9)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? accentColor : Color.gray.opacity(0.45), lineWidth: isSelected ? 1.5 : 0.75)
                            )
                        if !compact {
                            Text(pal.displayName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, compact ? 4.5 : 6.5)
                    .padding(.vertical, 3.5)
                    .background(
                        isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    )
                    .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .help("切换\(pal.displayName)护眼阅读模式")
                .studyPointingHand()
            }
        }
        .padding(2)
        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
    }

    private var readingProgressHairline: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(StudyDesignTokens.hairlineDivider)
                Rectangle()
                    .fill(accentColor.opacity(0.85))
                    .frame(width: max(0, min(geo.size.width, geo.size.width * CGFloat(controller.readingProgress))))
                    .animation(.easeOut(duration: 0.18), value: controller.readingProgress)
            }
        }
        .frame(height: 2)
    }

    private var inlineSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(StudyDesignTokens.secondaryText)

            TextField("在当前文献中查找关键词…", text: $controller.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit {
                    stepSearchHit(delta: 1)
                }

            if !controller.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(searchHits.isEmpty ? "0 匹配" : "\(min(activeSearchHitIndex + 1, searchHits.count)) / \(searchHits.count)")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
            }

            if searchHits.count > 1 {
                Button {
                    stepSearchHit(delta: -1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)

                Button {
                    stepSearchHit(delta: 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }

            Button {
                controller.isSearchBarVisible = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(StudyDesignTokens.listBackground)
    }

    // MARK: - Popovers

    private var highlighterStylePopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("高亮颜色")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.secondaryText)

            HStack(spacing: 8) {
                ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                    let isSelected = swatch.hex.caseInsensitiveCompare(controller.activeHighlightColorHex) == .orderedSame
                    Button {
                        controller.activeHighlightColorHex = swatch.hex
                    } label: {
                        VStack(spacing: 3) {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? StudyDesignTokens.primaryText : Color.black.opacity(0.14), lineWidth: isSelected ? 2 : 0.75)
                                )
                            Text(swatch.label)
                                .font(.system(size: 10))
                                .foregroundStyle(StudyDesignTokens.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }

            Divider()

            Text("标记样式")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.secondaryText)

            HStack(spacing: 6) {
                ForEach(StudyReaderAnnotationStyle.allCases) { style in
                    let isSelected = controller.activeAnnotationStyle == style
                    Button {
                        controller.activeAnnotationStyle = style
                    } label: {
                        Label(style.title, systemImage: style.systemImage)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.primaryText)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
        }
        .padding(12)
    }

    private var displayOptionsPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if document.format == .pdf {
                Text("PDF 页面版式")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)

                HStack(spacing: 6) {
                    ForEach(StudyReaderPageLayout.allCases) { layout in
                        let isSelected = controller.pageLayout == layout
                        Button {
                            controller.pageLayout = layout
                        } label: {
                            Label(layout.title, systemImage: layout.systemImage)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.primaryText)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }

                    Button {
                        controller.rotateClockwise()
                    } label: {
                        Label("顺时针旋转 90°", systemImage: "rotate.right")
                            .font(.system(size: 12))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }

                Divider()
            }

            Toggle("显示正文高亮与摘录框", isOn: $showHighlights)
                .font(.system(size: 12.5))

            Toggle("显示页边批注胶囊 (Margin Pills)", isOn: $showMarginNotes)
                .font(.system(size: 12.5))
        }
        .padding(12)
        .frame(minWidth: 260)
    }

    // MARK: - Main Document Stage

    @ViewBuilder
    private var mainDocumentStage: some View {
        if let err = loadErrorMessage {
            VStack(spacing: 10) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Text("无法加载文献文件")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                Text(err)
                    .font(.system(size: 12.5))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudyPaperTonePalette.palette(for: localPaperTone).backgroundColor)
        } else if document.format == .pdf, let pdfDoc = loadedPDFDocument {
            HStack(spacing: 0) {
                StudyPDFKitBridgeView(
                    document: document,
                    pdfDocument: pdfDoc,
                    excerpts: excerpts,
                    inkStrokes: inkStrokes,
                    selectedExcerptId: selectedExcerptId,
                    controller: controller,
                    paperTone: localPaperTone,
                    snapshotDirectoryURL: snapshotDirectoryURL,
                    accentColor: accentColor,
                    showHighlights: showHighlights,
                    showMarginNotes: showMarginNotes,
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
                }
            }
        } else {
            StudyFlowReaderView(
                document: document,
                book: loadedFlowBook,
                excerpts: excerpts,
                inkStrokes: inkStrokes,
                selectedExcerptId: selectedExcerptId,
                controller: controller,
                paperTone: localPaperTone,
                accentColor: accentColor,
                onCreateExcerpt: onCreateExcerpt,
                onSelectExcerpt: onSelectExcerpt,
                onAddInkStroke: onAddInkStroke,
                onDeleteInkStroke: onDeleteInkStroke,
                onUpdateReadingPosition: onUpdateReadingPosition
            )
        }
    }

    private func pdfReferenceComparePane(pdfDoc: PDFDocument) -> some View {
        let clampedIdx = min(max(0, controller.comparePageIndex), max(0, pdfDoc.pageCount - 1))
        let img = pdfDoc.page(at: clampedIdx)?.thumbnail(of: CGSize(width: 720, height: 980), for: .cropBox)

        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Label("对照页 P.\(clampedIdx + 1)", systemImage: "rectangle.split.2x1")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)

                Spacer()

                Button {
                    controller.comparePageIndex = max(0, clampedIdx - 1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(clampedIdx <= 0)

                Button {
                    controller.comparePageIndex = min(max(0, pdfDoc.pageCount - 1), clampedIdx + 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(clampedIdx + 1 >= pdfDoc.pageCount)

                Button {
                    controller.isCompareSplitVisible = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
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
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudyPaperTonePalette.palette(for: localPaperTone).backgroundColor)
        }
    }

    // MARK: - Document Loading, Outline Extraction & Full-Text Search

    private func reloadDocumentSource() {
        loadErrorMessage = nil
        searchHits = []
        activeSearchHitIndex = 0
        bookmarks = loadMergedBookmarks(for: document)

        let fileURL = URL(fileURLWithPath: document.filePath)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            loadErrorMessage = "未找到文件：\(document.filePath)"
            controller.totalPageCount = max(1, document.pageCount)
            return
        }

        switch document.format {
        case .pdf:
            guard let pdf = PDFDocument(url: fileURL), pdf.pageCount > 0 else {
                loadErrorMessage = "PDF 文件损坏或受密码保护：\(fileURL.lastPathComponent)"
                return
            }
            loadedPDFDocument = pdf
            pdfOutlineItems = extractPDFOutline(from: pdf)
            controller.totalPageCount = max(1, pdf.pageCount)
            let startPage = min(max(0, document.currentPage), max(0, pdf.pageCount - 1))
            controller.currentPageIndex = startPage
            controller.readingProgress = document.readingProgress > 0
                ? document.readingProgress
                : (pdf.pageCount > 1 ? Double(startPage + 1) / Double(pdf.pageCount) : 1.0)
            pageInputText = "\(startPage + 1)"

        case .epub:
            loadedPDFDocument = nil
            let book = StudyEPUBParser.loadBook(from: fileURL, fallbackTitle: document.title)
            loadedFlowBook = book
            let count = max(1, book.chapters.count)
            controller.totalPageCount = count
            let startCh = min(max(0, document.currentPage), count - 1)
            controller.currentPageIndex = startCh
            controller.readingProgress = count > 1 ? Double(startCh + 1) / Double(count) : 1.0
            pageInputText = "\(startCh + 1)"

        case .markdown, .text:
            loadedPDFDocument = nil
            let book = StudyMarkdownFlowParser.loadBook(from: fileURL, format: document.format, fallbackTitle: document.title)
            loadedFlowBook = book
            let count = max(1, book.chapters.count)
            controller.totalPageCount = count
            let startCh = min(max(0, document.currentPage), count - 1)
            controller.currentPageIndex = startCh
            controller.readingProgress = count > 1 ? Double(startCh + 1) / Double(count) : 1.0
            pageInputText = "\(startCh + 1)"
        }
    }

    private func extractPDFOutline(from pdf: PDFDocument) -> [StudyOutlineItem] {
        guard let root = pdf.outlineRoot else { return [] }
        func walk(_ parent: PDFOutline, level: Int) -> [StudyOutlineItem] {
            var items: [StudyOutlineItem] = []
            for idx in 0..<parent.numberOfChildren {
                guard let child = parent.child(at: idx) else { continue }
                let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let destPage = child.destination?.page.map { pdf.index(for: $0) } ?? 0
                let safePage = destPage == NSNotFound ? 0 : max(0, destPage)
                let sub = walk(child, level: level + 1)
                if !label.isEmpty || !sub.isEmpty {
                    items.append(
                        StudyOutlineItem(
                            id: "pdf-toc-\(level)-\(idx)-\(safePage)",
                            title: label.isEmpty ? "第 \(safePage + 1) 页" : label,
                            pageIndex: safePage,
                            level: level,
                            children: sub
                        )
                    )
                }
            }
            return items
        }
        return walk(root, level: 0)
    }

    private func executeFullTextSearch(query rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchHits = []
            activeSearchHitIndex = 0
            return
        }

        if document.format == .pdf, let pdf = loadedPDFDocument {
            let selections = pdf.findString(trimmed, withOptions: [.caseInsensitive, .diacriticInsensitive])
            var hits: [StudySearchHit] = []
            hits.reserveCapacity(min(150, selections.count))

            for sel in selections.prefix(150) {
                guard let page = sel.pages.first else { continue }
                let pageIdx = pdf.index(for: page)
                guard pageIdx != NSNotFound else { continue }
                let bounds = sel.bounds(for: page)
                let norm = StudyPDFCoordinateMapper.normalizedRect(from: bounds, on: page)
                let matched = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? trimmed
                let snippet = makePDFSearchSnippet(on: page, matching: matched)
                hits.append(
                    StudySearchHit(
                        pageIndex: pageIdx,
                        snippet: snippet,
                        matchedText: matched,
                        normalizedRect: norm
                    )
                )
            }
            searchHits = hits
            activeSearchHitIndex = 0
        } else {
            searchHits = loadedFlowBook.search(query: trimmed, maxResults: 150)
            activeSearchHitIndex = 0
        }
    }

    private func makePDFSearchSnippet(on page: PDFPage, matching needle: String) -> String {
        guard let pageText = page.string, !pageText.isEmpty else { return needle }
        let collapsed = pageText.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        guard let found = collapsed.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(collapsed.prefix(90))
        }
        let start = collapsed.index(found.lowerBound, offsetBy: -32, limitedBy: collapsed.startIndex) ?? collapsed.startIndex
        let end = collapsed.index(found.upperBound, offsetBy: 48, limitedBy: collapsed.endIndex) ?? collapsed.endIndex
        let lead = start > collapsed.startIndex ? "…" : ""
        let trail = end < collapsed.endIndex ? "…" : ""
        return lead + String(collapsed[start..<end]) + trail
    }

    private func stepSearchHit(delta: Int) {
        guard !searchHits.isEmpty else { return }
        let next = (activeSearchHitIndex + delta + searchHits.count) % searchHits.count
        activeSearchHitIndex = next
        let hit = searchHits[next]
        controller.scrollToPageAndHighlight(
            pageIndex: hit.pageIndex,
            rect: hit.normalizedRect,
            chapterId: hit.chapterId,
            quoteText: hit.matchedText
        )
    }

    private func toggleBookmark(at pageIndex: Int) {
        if let existingIdx = bookmarks.firstIndex(where: { $0.pageIndex == pageIndex }) {
            bookmarks.remove(at: existingIdx)
        } else {
            let label: String = {
                if document.format == .pdf {
                    return "第 \(pageIndex + 1) 页书签"
                }
                if pageIndex >= 0, pageIndex < loadedFlowBook.chapters.count {
                    return loadedFlowBook.chapters[pageIndex].title
                }
                return "章节 \(pageIndex + 1)"
            }()
            bookmarks.append(StudyBookmarkItem(pageIndex: pageIndex, label: label))
            bookmarks.sort { $0.pageIndex < $1.pageIndex }
        }
        persistBookmarksLocally(bookmarks, documentId: document.id)
    }

    private func bookmarkStorageKey(for documentId: UUID) -> String {
        "aexus.study.reader.bookmarks.\(documentId.uuidString)"
    }

    private func loadMergedBookmarks(for doc: StudyDocument) -> [StudyBookmarkItem] {
        var mergedByPage: [Int: StudyBookmarkItem] = [:]
        for bm in doc.metadata.bookmarks {
            mergedByPage[bm.pageIndex] = StudyBookmarkItem(
                id: bm.id,
                pageIndex: bm.pageIndex,
                chapterId: bm.chapterId,
                label: bm.label,
                createdAt: bm.createdAt
            )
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
            let pageIds = inkStrokes.filter { $0.pageIndex == currentIdx }.map(\.id)
            for id in pageIds {
                onDeleteInkStroke(id)
            }
        }
    }
}
