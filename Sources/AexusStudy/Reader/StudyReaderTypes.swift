import Foundation
import SwiftUI
import AppKit
import PDFKit
import AexusCore

// MARK: - Paper Tone Visual Palette (Ported from reader-paper-tone.css & AppleNotesTheme)

public struct StudyPaperTonePalette: Equatable, Sendable {
    public let tone: StudyPaperTone
    public let displayName: String
    public let englishName: String
    public let backgroundHex: String
    public let surfaceHex: String
    public let foregroundHex: String
    public let mutedForegroundHex: String
    public let dotHex: String

    public var backgroundColor: Color { Color(studyHex: backgroundHex) }
    public var surfaceColor: Color { Color(studyHex: surfaceHex) }
    public var foregroundColor: Color { Color(studyHex: foregroundHex) }
    public var mutedForegroundColor: Color { Color(studyHex: mutedForegroundHex) }

    public var borderColor: Color {
        switch tone {
        case .paper:
            return Color.black.opacity(0.09)
        case .sepia:
            return Color(red: 0.231, green: 0.184, blue: 0.118).opacity(0.15)
        case .dark:
            return Color.white.opacity(0.12)
        }
    }

    public var nsBackgroundColor: NSColor {
        NSColor.fromStudyHex(backgroundHex)
    }

    public var nsForegroundColor: NSColor {
        NSColor.fromStudyHex(foregroundHex)
    }

    public static func palette(for tone: StudyPaperTone) -> StudyPaperTonePalette {
        switch tone {
        case .paper:
            return StudyPaperTonePalette(
                tone: .paper,
                displayName: "原纸",
                englishName: "Light Paper",
                backgroundHex: "#FFFFFF",
                surfaceHex: "#F9F8F5",
                foregroundHex: "#181A1F",
                mutedForegroundHex: "#5B6270",
                dotHex: "#FFFFFF"
            )
        case .sepia:
            return StudyPaperTonePalette(
                tone: .sepia,
                displayName: "护眼羊皮",
                englishName: "Warm Sepia",
                backgroundHex: "#F6EFE2",
                surfaceHex: "#EEE4D1",
                foregroundHex: "#3B2F1E",
                mutedForegroundHex: "#705E46",
                dotHex: "#F3E7CF"
            )
        case .dark:
            return StudyPaperTonePalette(
                tone: .dark,
                displayName: "夜间墨黑",
                englishName: "Night Dark",
                backgroundHex: "#15171C",
                surfaceHex: "#1D2028",
                foregroundHex: "#E2E6EE",
                mutedForegroundHex: "#98A1B3",
                dotHex: "#1A1D24"
            )
        }
    }
}

public extension NSColor {
    static func fromStudyHex(_ hex: String, alpha overrideAlpha: CGFloat? = nil) -> NSColor {
        guard let parsed = Color.parseStudyHexRGBA(hex) else {
            return NSColor(srgbRed: 0.898, green: 0.663, blue: 0.0, alpha: overrideAlpha ?? 1.0)
        }
        return NSColor(
            srgbRed: CGFloat(parsed.red),
            green: CGFloat(parsed.green),
            blue: CGFloat(parsed.blue),
            alpha: overrideAlpha ?? CGFloat(parsed.alpha)
        )
    }
}

// MARK: - Reader Interaction Enums & Value Models

/// Three primary MarginNote interaction states inside `StudyDocumentReaderView`.
public enum StudyReaderInteractionMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case selectText
    case rectSnapshot
    case inkAnnotation

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .selectText: return "划词摘录"
        case .rectSnapshot: return "框选摘图"
        case .inkAnnotation: return "手写批注"
        }
    }

    public var systemImage: String {
        switch self {
        case .selectText: return "character.cursor.ibeam"
        case .rectSnapshot: return "crop"
        case .inkAnnotation: return "pencil.tip.crop.circle"
        }
    }

    public var tooltip: String {
        switch self {
        case .selectText: return "阅读与文本划词高亮摘录（按住 ⌥ 拖拽可临时框选截图）"
        case .rectSnapshot: return "矩形框选截图摘录：拖拽框选任意图表/公式生成高清摘录卡"
        case .inkAnnotation: return "压感平滑手写批注：钢笔 / 荧光笔 / 橡皮擦"
        }
    }
}

/// Visual mark style for text excerpts (matching Aexus-Bot `AnnotationStyleKind`).
public enum StudyReaderAnnotationStyle: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case highlight
    case underline
    case strikethrough
    case box

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .highlight: return "荧光"
        case .underline: return "下划线"
        case .strikethrough: return "删除线"
        case .box: return "边框"
        }
    }

    public var systemImage: String {
        switch self {
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikethrough: return "strikethrough"
        case .box: return "rectangle.dashed"
        }
    }
}

/// PDF page layout mode.
public enum StudyReaderPageLayout: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case singleContinuous
    case twoPageSpread

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .singleContinuous: return "单页连续"
        case .twoPageSpread: return "双页对开"
        }
    }

    public var systemImage: String {
        switch self {
        case .singleContinuous: return "doc.text"
        case .twoPageSpread: return "book"
        }
    }
}

/// Collapsible left-hand navigator drawer tabs.
public enum StudyReaderDrawerTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case thumbnails
    case outline
    case search
    case bookmarks

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .thumbnails: return "缩略图"
        case .outline: return "目录"
        case .search: return "搜索"
        case .bookmarks: return "书签"
        }
    }

    public var systemImage: String {
        switch self {
        case .thumbnails: return "square.grid.2x2"
        case .outline: return "list.bullet.indent"
        case .search: return "magnifyingglass"
        case .bookmarks: return "bookmark"
        }
    }
}

/// Hierarchical Table of Contents item across PDF `PDFOutline`, EPUB NCX/Nav, and Markdown headings.
public struct StudyOutlineItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let pageIndex: Int
    public let chapterId: String?
    public let level: Int
    public let children: [StudyOutlineItem]

    public init(
        id: String = UUID().uuidString,
        title: String,
        pageIndex: Int,
        chapterId: String? = nil,
        level: Int = 0,
        children: [StudyOutlineItem] = []
    ) {
        self.id = id
        self.title = title
        self.pageIndex = max(0, pageIndex)
        self.chapterId = chapterId
        self.level = max(0, level)
        self.children = children
    }
}

/// Full-text search hit within a PDF, EPUB, Markdown, or plain-text document.
public struct StudySearchHit: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let pageIndex: Int
    public let chapterId: String?
    public let chapterTitle: String?
    public let snippet: String
    public let matchedText: String
    public let normalizedRect: StudyNormalizedRect?

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        chapterId: String? = nil,
        chapterTitle: String? = nil,
        snippet: String,
        matchedText: String,
        normalizedRect: StudyNormalizedRect? = nil
    ) {
        self.id = id
        self.pageIndex = max(0, pageIndex)
        self.chapterId = chapterId
        self.chapterTitle = chapterTitle
        self.snippet = snippet
        self.matchedText = matchedText
        self.normalizedRect = normalizedRect
    }
}

/// Reader bookmark item persisted inside `StudyDocument.metadataJSON` or local state.
public struct StudyBookmarkItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var pageIndex: Int
    public var chapterId: String?
    public var label: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        chapterId: String? = nil,
        label: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.pageIndex = max(0, pageIndex)
        self.chapterId = chapterId
        self.label = label
        self.createdAt = createdAt
    }
}

/// Declarative jump & pulse-highlight request (alternative or companion to `StudyReaderController`).
public struct StudyReaderJumpRequest: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let pageIndex: Int
    public let rect: StudyNormalizedRect?
    public let chapterId: String?
    public let quoteText: String?
    public let excerptId: UUID?

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        rect: StudyNormalizedRect? = nil,
        chapterId: String? = nil,
        quoteText: String? = nil,
        excerptId: UUID? = nil
    ) {
        self.id = id
        self.pageIndex = max(0, pageIndex)
        self.rect = rect
        self.chapterId = chapterId
        self.quoteText = quoteText
        self.excerptId = excerptId
    }
}

/// Active animated pulse locator ring rendered over the target excerpt / search hit.
public struct StudyPulseHighlightTarget: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let pageIndex: Int
    public let rect: StudyNormalizedRect?
    public let chapterId: String?
    public let quoteText: String?
    public let excerptId: UUID?
    public let triggeredAt: Date

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        rect: StudyNormalizedRect? = nil,
        chapterId: String? = nil,
        quoteText: String? = nil,
        excerptId: UUID? = nil,
        triggeredAt: Date = Date()
    ) {
        self.id = id
        self.pageIndex = max(0, pageIndex)
        self.rect = rect
        self.chapterId = chapterId
        self.quoteText = quoteText
        self.excerptId = excerptId
        self.triggeredAt = triggeredAt
    }
}

/// Payload emitted when the user creates a text highlight, rectangle image snapshot, or instant Cloze excerpt.
public struct StudyExcerptDraft: Equatable, Sendable {
    public var kind: StudyExcerptKind
    public var pageIndex: Int
    public var rect: StudyNormalizedRect?
    public var lineRects: [StudyNormalizedRect]
    public var chapterId: String?
    public var quoteText: String
    public var cardTitle: String
    public var commentText: String
    public var colorHex: String
    public var annotationStyle: StudyReaderAnnotationStyle
    public var tags: [String]
    public var createClozeFlashcard: Bool
    public var clozeSourceText: String?
    public var parentExcerptId: UUID?
    public var snapshotPNGData: Data?
    public var snapshotImagePath: String?

    public init(
        kind: StudyExcerptKind = .text,
        pageIndex: Int = 0,
        rect: StudyNormalizedRect? = nil,
        lineRects: [StudyNormalizedRect] = [],
        chapterId: String? = nil,
        quoteText: String = "",
        cardTitle: String = "",
        commentText: String = "",
        colorHex: String = "#FFD60A",
        annotationStyle: StudyReaderAnnotationStyle = .highlight,
        tags: [String] = [],
        createClozeFlashcard: Bool = false,
        clozeSourceText: String? = nil,
        parentExcerptId: UUID? = nil,
        snapshotPNGData: Data? = nil,
        snapshotImagePath: String? = nil
    ) {
        self.kind = kind
        self.pageIndex = max(0, pageIndex)
        self.rect = rect
        self.lineRects = lineRects
        self.chapterId = chapterId
        self.quoteText = quoteText
        self.cardTitle = cardTitle
        self.commentText = commentText
        self.colorHex = StudyDesignTokens.normalizedHighlightHex(colorHex)
        self.annotationStyle = annotationStyle
        self.tags = tags
        self.createClozeFlashcard = createClozeFlashcard
        self.clozeSourceText = clozeSourceText
        self.parentExcerptId = parentExcerptId
        self.snapshotPNGData = snapshotPNGData
        self.snapshotImagePath = snapshotImagePath
    }

    /// Converts this reader draft directly into a persisted `StudyExcerpt` model.
    public func makeStudyExcerpt(documentId: UUID, sortOrder: Int = 0) -> StudyExcerpt {
        StudyExcerpt(
            documentId: documentId,
            parentId: parentExcerptId,
            kind: kind,
            pageIndex: pageIndex,
            rect: rect,
            chapterId: chapterId,
            quoteText: quoteText,
            cardTitle: cardTitle,
            commentText: commentText,
            colorHex: colorHex,
            tags: tags,
            snapshotImagePath: snapshotImagePath,
            sortOrder: sortOrder
        )
    }
}

// MARK: - Imperative Reader Controller (Public API for M2 StudyStudioWorkspaceView)

@MainActor
public final class StudyReaderController: ObservableObject {
    @Published public var currentPageIndex: Int = 0
    @Published public var totalPageCount: Int = 1
    @Published public var readingProgress: Double = 0.0
    @Published public var zoomScale: CGFloat = 1.0

    @Published public var interactionMode: StudyReaderInteractionMode = .selectText
    @Published public var activeHighlightColorHex: String = "#FFD60A"
    @Published public var activeAnnotationStyle: StudyReaderAnnotationStyle = .highlight
    @Published public var isAutoExcerptEnabled: Bool = false

    @Published public var activeInkTool: StudyInkTool = .pen
    @Published public var activeInkColorHex: String = "#FF3B30"
    @Published public var activeInkLineWidth: Double = 2.6

    @Published public var pageLayout: StudyReaderPageLayout = .singleContinuous
    @Published public var pageRotationDegrees: Int = 0

    @Published public var isDrawerVisible: Bool = false
    @Published public var activeDrawerTab: StudyReaderDrawerTab = .outline

    @Published public var isCompareSplitVisible: Bool = false
    @Published public var comparePageIndex: Int = 0

    @Published public var isSearchBarVisible: Bool = false
    @Published public var searchQuery: String = ""

    @Published public private(set) var pulseTarget: StudyPulseHighlightTarget? = nil
    @Published public private(set) var navigationRequestToken: Int = 0
    @Published public private(set) var requestedPageIndex: Int? = nil
    @Published public private(set) var requestedChapterId: String? = nil
    @Published public private(set) var zoomCommandToken: Int = 0
    @Published public private(set) var zoomResetToken: Int = 0

    private var pulseDismissWorkItem: DispatchWorkItem?

    public init() {}

    /// Scrolls the PDF / EPUB / Markdown reader to `pageIndex` and triggers a pulse spotlight animation on `rect`.
    public func scrollToPageAndHighlight(
        pageIndex: Int,
        rect: StudyNormalizedRect? = nil,
        chapterId: String? = nil,
        quoteText: String? = nil,
        excerptId: UUID? = nil
    ) {
        let clamped = max(0, pageIndex)
        currentPageIndex = clamped
        requestedPageIndex = clamped
        requestedChapterId = chapterId
        navigationRequestToken &+= 1

        let target = StudyPulseHighlightTarget(
            pageIndex: clamped,
            rect: rect,
            chapterId: chapterId,
            quoteText: quoteText,
            excerptId: excerptId
        )
        pulseTarget = target

        pulseDismissWorkItem?.cancel()
        let targetId = target.id
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.pulseTarget?.id == targetId else { return }
                withAnimation(.easeOut(duration: 0.35)) {
                    self.pulseTarget = nil
                }
            }
        }
        pulseDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: item)
    }

    /// Convenience jump directly to a `StudyExcerpt`.
    public func scrollToExcerpt(_ excerpt: StudyExcerpt) {
        scrollToPageAndHighlight(
            pageIndex: excerpt.pageIndex,
            rect: excerpt.rect,
            chapterId: excerpt.chapterId,
            quoteText: excerpt.quoteText,
            excerptId: excerpt.id
        )
    }

    public func applyJumpRequest(_ request: StudyReaderJumpRequest) {
        if let existing = pulseTarget,
           existing.pageIndex == request.pageIndex,
           existing.rect == request.rect,
           existing.chapterId == request.chapterId,
           Date().timeIntervalSince(existing.triggeredAt) < 0.20 {
            return
        }
        scrollToPageAndHighlight(
            pageIndex: request.pageIndex,
            rect: request.rect,
            chapterId: request.chapterId,
            quoteText: request.quoteText,
            excerptId: request.excerptId
        )
    }

    public func goToPage(_ pageIndex: Int) {
        let clamped = max(0, min(max(0, totalPageCount - 1), pageIndex))
        currentPageIndex = clamped
        requestedPageIndex = clamped
        navigationRequestToken &+= 1
    }

    public func nextPage() {
        guard currentPageIndex + 1 < totalPageCount else { return }
        goToPage(currentPageIndex + 1)
    }

    public func previousPage() {
        guard currentPageIndex > 0 else { return }
        goToPage(currentPageIndex - 1)
    }

    public func zoomIn() {
        zoomScale = min(3.0, (zoomScale * 100 + 15).rounded() / 100)
        zoomCommandToken &+= 1
    }

    public func zoomOut() {
        zoomScale = max(0.45, (zoomScale * 100 - 15).rounded() / 100)
        zoomCommandToken &+= 1
    }

    public func setZoom(_ scale: CGFloat) {
        zoomScale = min(3.0, max(0.35, scale))
        zoomCommandToken &+= 1
    }

    public func resetZoom() {
        zoomScale = 1.0
        zoomResetToken &+= 1
    }

    public func rotateClockwise() {
        pageRotationDegrees = (pageRotationDegrees + 90) % 360
    }

    public func toggleDrawer(tab: StudyReaderDrawerTab? = nil) {
        if let tab {
            if isDrawerVisible && activeDrawerTab == tab {
                withAnimation(StudyDesignTokens.panelSpring) {
                    isDrawerVisible = false
                }
            } else {
                activeDrawerTab = tab
                withAnimation(StudyDesignTokens.panelSpring) {
                    isDrawerVisible = true
                }
            }
        } else {
            withAnimation(StudyDesignTokens.panelSpring) {
                isDrawerVisible.toggle()
            }
        }
    }

    public func toggleSearch() {
        withAnimation(StudyDesignTokens.microSpring) {
            isSearchBarVisible.toggle()
        }
    }

    public func toggleCompareSplit() {
        withAnimation(StudyDesignTokens.panelSpring) {
            if !isCompareSplitVisible {
                comparePageIndex = currentPageIndex
            }
            isCompareSplitVisible.toggle()
        }
    }
}

// MARK: - Curated Ink Color Swatches

public enum StudyInkPalette {
    public static let swatches: [StudyColorSwatch] = [
        StudyColorSwatch(key: "crimson", label: "朱红", hex: "#FF3B30"),
        StudyColorSwatch(key: "cobalt", label: "钴蓝", hex: "#007AFF"),
        StudyColorSwatch(key: "emerald", label: "翠绿", hex: "#34C759"),
        StudyColorSwatch(key: "amber", label: "琥珀", hex: "#FF9500"),
        StudyColorSwatch(key: "violet", label: "紫罗兰", hex: "#AF52DE"),
        StudyColorSwatch(key: "charcoal", label: "碳黑", hex: "#1C1C1E")
    ]

    public static let widthPresets: [(label: String, width: Double)] = [
        ("细", 1.8),
        ("中", 2.8),
        ("粗", 4.6)
    ]
}

// MARK: - Precision PDF <-> Normalized [0, 1] Coordinate & Snapshot Engine

public enum StudyPDFCoordinateMapper {
    /// Converts a `PDFPage`-space `CGRect` (bottom-left origin, respecting cropBox origin)
    /// into a top-left origin normalized `[0, 1]` `StudyNormalizedRect`.
    public static func normalizedRect(from pdfRect: CGRect, on page: PDFPage) -> StudyNormalizedRect {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 0.5, bounds.height > 0.5 else {
            return StudyNormalizedRect(x: 0, y: 0, width: 0, height: 0)
        }

        let localMinX = (pdfRect.minX - bounds.minX) / bounds.width
        let localMaxX = (pdfRect.maxX - bounds.minX) / bounds.width
        // PDF Y grows upward; normalized Y grows downward from top-left!
        let localTopY = 1.0 - ((pdfRect.maxY - bounds.minY) / bounds.height)
        let localBottomY = 1.0 - ((pdfRect.minY - bounds.minY) / bounds.height)

        let clampedX = min(1.0, max(0.0, Double(min(localMinX, localMaxX))))
        let clampedY = min(1.0, max(0.0, Double(min(localTopY, localBottomY))))
        let clampedMaxX = min(1.0, max(clampedX, Double(max(localMinX, localMaxX))))
        let clampedMaxY = min(1.0, max(clampedY, Double(max(localTopY, localBottomY))))

        return StudyNormalizedRect(
            x: clampedX,
            y: clampedY,
            width: max(0.0, clampedMaxX - clampedX),
            height: max(0.0, clampedMaxY - clampedY)
        )
    }

    /// Converts a top-left normalized `[0, 1]` `StudyNormalizedRect` back into `PDFPage` cropBox coordinates.
    public static func pdfRect(from normalized: StudyNormalizedRect, on page: PDFPage) -> CGRect {
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 0.5, bounds.height > 0.5 else { return .zero }

        let x = bounds.minX + CGFloat(normalized.x) * bounds.width
        let w = CGFloat(normalized.width) * bounds.width
        let h = CGFloat(normalized.height) * bounds.height
        let y = bounds.maxY - CGFloat(normalized.y) * bounds.height - h
        return CGRect(x: x, y: y, width: max(0, w), height: max(0, h))
    }

    /// Converts a top-left normalized `[0, 1]` rect into a top-left SwiftUI/flipped-NSView rect inside `pageFrame`.
    public static func overlayRect(from normalized: StudyNormalizedRect, in pageFrame: CGRect) -> CGRect {
        guard pageFrame.width > 0, pageFrame.height > 0 else { return .zero }
        return CGRect(
            x: pageFrame.minX + CGFloat(normalized.x) * pageFrame.width,
            y: pageFrame.minY + CGFloat(normalized.y) * pageFrame.height,
            width: CGFloat(normalized.width) * pageFrame.width,
            height: CGFloat(normalized.height) * pageFrame.height
        )
    }

    /// Converts a top-left drag rect inside `pageFrame` into a clamped `[0, 1]` `StudyNormalizedRect`.
    public static func normalizedRect(fromOverlayRect rect: CGRect, in pageFrame: CGRect) -> StudyNormalizedRect {
        guard pageFrame.width > 1, pageFrame.height > 1 else {
            return StudyNormalizedRect(x: 0, y: 0, width: 0, height: 0)
        }
        let std = rect.standardized
        let rawX = (std.minX - pageFrame.minX) / pageFrame.width
        let rawY = (std.minY - pageFrame.minY) / pageFrame.height
        let rawMaxX = (std.maxX - pageFrame.minX) / pageFrame.width
        let rawMaxY = (std.maxY - pageFrame.minY) / pageFrame.height

        let x = min(1.0, max(0.0, Double(rawX)))
        let y = min(1.0, max(0.0, Double(rawY)))
        let maxX = min(1.0, max(x, Double(rawMaxX)))
        let maxY = min(1.0, max(y, Double(rawMaxY)))
        return StudyNormalizedRect(
            x: x,
            y: y,
            width: max(0.0, maxX - x),
            height: max(0.0, maxY - y)
        )
    }

    /// Renders a high-resolution (2x Retina) cropped PNG snapshot of `normalizedRect` on `page`,
    /// and simultaneously extracts any underlying selectable text inside the region.
    public static func captureSnapshotPNG(
        from page: PDFPage,
        normalizedRect: StudyNormalizedRect,
        scale: CGFloat = 2.0
    ) -> (pngData: Data, extractedText: String)? {
        guard normalizedRect.width > 0.005, normalizedRect.height > 0.005 else { return nil }
        let targetPDFRect = pdfRect(from: normalizedRect, on: page)
        guard targetPDFRect.width >= 2, targetPDFRect.height >= 2 else { return nil }

        let maxPixelDimension: CGFloat = 1800
        let rawPixelW = ceil(targetPDFRect.width * scale)
        let rawPixelH = ceil(targetPDFRect.height * scale)
        let downscale = min(1.0, maxPixelDimension / max(rawPixelW, rawPixelH))
        let pixelW = max(2, Int((rawPixelW * downscale).rounded()))
        let pixelH = max(2, Int((rawPixelH * downscale).rounded()))
        let effectiveScale = scale * downscale

        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let nsContext = NSGraphicsContext(bitmapImageRep: bitmapRep) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext
        let cg = nsContext.cgContext

        cg.setFillColor(NSColor.white.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: CGFloat(pixelW), height: CGFloat(pixelH)))

        cg.saveGState()
        cg.scaleBy(x: effectiveScale, y: effectiveScale)
        cg.translateBy(x: -targetPDFRect.minX, y: -targetPDFRect.minY)
        page.draw(with: .cropBox, to: cg)
        cg.restoreGState()

        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = bitmapRep.representation(using: .png, properties: [:]) else {
            return nil
        }

        let extracted = page.selection(for: targetPDFRect)?
            .string?
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return (pngData, extracted)
    }

    /// Writes snapshot PNG bytes into `directoryURL` and returns the absolute file path.
    public static func saveSnapshotPNG(
        _ pngData: Data,
        documentId: UUID,
        pageIndex: Int,
        in directoryURL: URL?
    ) -> String? {
        let baseDir: URL = directoryURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusStudySnapshots", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
            let filename = "snap_\(documentId.uuidString.prefix(8))_p\(pageIndex + 1)_\(UUID().uuidString.prefix(8)).png"
            let fileURL = baseDir.appendingPathComponent(filename)
            try pngData.write(to: fileURL, options: .atomic)
            return fileURL.path
        } catch {
            return nil
        }
    }
}

// MARK: - Catmull-Rom Spline Smoothing & Eraser Geometry Engine

public enum StudySplineSmoother {
    /// Converts normalized `[0, 1]` `StudyInkPoint` samples into a smooth Catmull-Rom -> Cubic Bezier `Path`.
    public static func smoothedPath(from points: [StudyInkPoint], in size: CGSize) -> Path {
        var path = Path()
        guard size.width > 0, size.height > 0, !points.isEmpty else { return path }

        let mapped: [CGPoint] = points.map {
            CGPoint(x: CGFloat($0.x) * size.width, y: CGFloat($0.y) * size.height)
        }

        if mapped.count == 1 {
            let p = mapped[0]
            path.addEllipse(in: CGRect(x: p.x - 1.2, y: p.y - 1.2, width: 2.4, height: 2.4))
            return path
        }

        if mapped.count == 2 {
            path.move(to: mapped[0])
            path.addLine(to: mapped[1])
            return path
        }

        path.move(to: mapped[0])
        // Catmull-Rom spline converted to standard Cubic Bezier control points (alpha = 1/6)
        for i in 0..<(mapped.count - 1) {
            let p0 = i > 0 ? mapped[i - 1] : mapped[i]
            let p1 = mapped[i]
            let p2 = mapped[i + 1]
            let p3 = (i + 2 < mapped.count) ? mapped[i + 2] : p2

            let cp1 = CGPoint(
                x: p1.x + (p2.x - p0.x) / 6.0,
                y: p1.y + (p2.y - p0.y) / 6.0
            )
            let cp2 = CGPoint(
                x: p2.x - (p3.x - p1.x) / 6.0,
                y: p2.y - (p3.y - p1.y) / 6.0
            )
            path.addCurve(to: p2, control1: cp1, control2: cp2)
        }
        return path
    }

    /// Computes average pressure multiplier in `[0.65, 1.45]` across recorded ink points.
    public static func pressureWidthFactor(for points: [StudyInkPoint]) -> CGFloat {
        guard !points.isEmpty else { return 1.0 }
        let sum = points.reduce(0.0) { $0 + max(0.1, min(1.0, $1.pressure)) }
        let avg = sum / Double(points.count)
        return CGFloat(0.68 + avg * 0.64)
    }

    /// Hit-tests whether an eraser circle at `center` (in view coordinates) intersects `stroke`.
    public static func strokeIntersectsEraser(
        points: [StudyInkPoint],
        in size: CGSize,
        eraserCenter: CGPoint,
        eraserRadius: CGFloat
    ) -> Bool {
        guard !points.isEmpty, size.width > 0, size.height > 0 else { return false }
        let rSq = eraserRadius * eraserRadius
        var prevPoint: CGPoint?
        for pt in points {
            let cur = CGPoint(x: CGFloat(pt.x) * size.width, y: CGFloat(pt.y) * size.height)
            let dx = cur.x - eraserCenter.x
            let dy = cur.y - eraserCenter.y
            if dx * dx + dy * dy <= rSq {
                return true
            }
            if let prev = prevPoint {
                if distanceSquaredFromPoint(eraserCenter, toSegmentStart: prev, end: cur) <= rSq {
                    return true
                }
            }
            prevPoint = cur
        }
        return false
    }

    private static func distanceSquaredFromPoint(
        _ p: CGPoint,
        toSegmentStart a: CGPoint,
        end b: CGPoint
    ) -> CGFloat {
        let abX = b.x - a.x
        let abY = b.y - a.y
        let lenSq = abX * abX + abY * abY
        if lenSq <= 0.0001 {
            let dx = p.x - a.x
            let dy = p.y - a.y
            return dx * dx + dy * dy
        }
        let t = min(1.0, max(0.0, ((p.x - a.x) * abX + (p.y - a.y) * abY) / lenSq))
        let projX = a.x + t * abX
        let projY = a.y + t * abY
        let dx = p.x - projX
        let dy = p.y - projY
        return dx * dx + dy * dy
    }
}

// MARK: - Instant Cloze Wrapper Utility for Reader Text Selection

public enum StudyReaderClozeHelper {
    /// Wraps selected quote text into a MarginNote / Anki `{{c1::...}}` cloze template.
    public static func makeInstantCloze(from quote: String) -> String {
        let cleaned = quote
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }
        if cleaned.contains("{{c1::") {
            return cleaned
        }
        // If quote is a sentence with key terms, wrap either the key phrase before/after colon or the concise span
        if let colonRange = cleaned.range(of: "：") ?? cleaned.range(of: ": ") {
            let prefix = String(cleaned[..<colonRange.upperBound])
            let target = String(cleaned[colonRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !target.isEmpty && target.count <= 120 {
                return "\(prefix){{c1::\(target)}}"
            }
        }
        return "{{c1::\(cleaned)}}"
    }

    /// Generates a concise card title from a selected quote.
    public static func conciseCardTitle(from quote: String, maxCharacters: Int = 44) -> String {
        let cleaned = quote
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > maxCharacters else { return cleaned }
        let idx = cleaned.index(cleaned.startIndex, offsetBy: maxCharacters)
        return String(cleaned[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
