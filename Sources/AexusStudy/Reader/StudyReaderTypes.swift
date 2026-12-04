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

    public var localizedName: String {
        L10n.t(displayName, englishName)
    }

    public static func palette(for tone: StudyPaperTone) -> StudyPaperTonePalette {
        switch tone {
        case .paper:
            return StudyPaperTonePalette(
                tone: .paper,
                displayName: "原纸",
                englishName: "Original",
                backgroundHex: "#FFFFFF",
                surfaceHex: "#F9F8F5",
                foregroundHex: "#181A1F",
                mutedForegroundHex: "#5B6270",
                dotHex: "#FFFFFF"
            )
        case .sepia:
            return StudyPaperTonePalette(
                tone: .sepia,
                displayName: "暖纸",
                englishName: "Warm Paper",
                backgroundHex: "#F6EFE2",
                surfaceHex: "#EEE4D1",
                foregroundHex: "#3B2F1E",
                mutedForegroundHex: "#705E46",
                dotHex: "#F3E7CF"
            )
        case .dark:
            return StudyPaperTonePalette(
                tone: .dark,
                displayName: "暗夜",
                englishName: "Dark Dim",
                backgroundHex: "#16181D",
                surfaceHex: "#1E2128",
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
        case .selectText: return L10n.t("划词摘录", "Select Text")
        case .rectSnapshot: return L10n.t("框选摘图", "Area Crop")
        case .inkAnnotation: return L10n.t("手写批注", "Ink")
        }
    }

    public var shortTitle: String {
        switch self {
        case .selectText: return L10n.t("划词", "Select")
        case .rectSnapshot: return L10n.t("框选", "Crop")
        case .inkAnnotation: return L10n.t("手写", "Ink")
        }
    }

    public var systemImage: String {
        switch self {
        case .selectText: return "cursorarrow"
        case .rectSnapshot: return "crop"
        case .inkAnnotation: return "pencil.tip.crop.circle"
        }
    }

    public var tooltip: String {
        switch self {
        case .selectText: return L10n.t("文本划词高亮并摘录到思维导图（按住 ⌥ 拖拽可框选截图）", "Select text to highlight and send to Mind Map (Option-drag to crop)")
        case .rectSnapshot: return L10n.t("矩形框选图表或公式，直接生成思维导图摘录卡", "Drag to capture any diagram or formula into the Mind Map")
        case .inkAnnotation: return L10n.t("压感平滑手写批注：钢笔 / 荧光笔 / 橡皮擦", "Smooth pressure-sensitive ink: Pen / Highlighter / Eraser")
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

    var excerptKind: StudyExcerptKind {
        switch self {
        case .highlight: return .text
        case .underline: return .underline
        case .strikethrough: return .strikethrough
        case .box: return .box
        }
    }

    public var title: String {
        switch self {
        case .highlight: return L10n.t("荧光", "Highlight")
        case .underline: return L10n.t("下划线", "Underline")
        case .strikethrough: return L10n.t("删除线", "Strike")
        case .box: return L10n.t("边框", "Box")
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
        case .singleContinuous: return L10n.t("单页连续", "Continuous")
        case .twoPageSpread: return L10n.t("双页对开", "Two-Page")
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
        case .thumbnails: return L10n.t("缩略图", "Pages")
        case .outline: return L10n.t("目录", "Contents")
        case .search: return L10n.t("搜索", "Search")
        case .bookmarks: return L10n.t("书签", "Bookmarks")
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

public typealias StudyOutlineItem = AexusCore.StudyOutlineItem
public typealias StudySearchHit = AexusCore.StudySearchHit

public typealias StudyBookmarkItem = StudyBookmark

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
    public let isSearchMatch: Bool
    public let triggeredAt: Date

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        rect: StudyNormalizedRect? = nil,
        chapterId: String? = nil,
        quoteText: String? = nil,
        excerptId: UUID? = nil,
        isSearchMatch: Bool = false,
        triggeredAt: Date = Date()
    ) {
        self.id = id
        self.pageIndex = max(0, pageIndex)
        self.rect = rect
        self.chapterId = chapterId
        self.quoteText = quoteText
        self.excerptId = excerptId
        self.isSearchMatch = isSearchMatch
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

    @Published public var showHighlights: Bool = true
    @Published public var showMarginNotes: Bool = true
    @Published public var useOriginalWebLayout: Bool = false
    @Published public var hasExplicitPaperToneOverride: Bool = false
    @Published public private(set) var bookmarkToggleToken: Int = 0

    @Published public private(set) var pulseTarget: StudyPulseHighlightTarget? = nil
    @Published public private(set) var navigationRequestToken: Int = 0
    @Published public private(set) var requestedPageIndex: Int? = nil
    @Published public private(set) var requestedChapterId: String? = nil
    @Published public private(set) var zoomCommandToken: Int = 0
    @Published public private(set) var zoomResetToken: Int = 0

    private var pulseDismissWorkItem: DispatchWorkItem?
    var captureViewportBeforeDrawerResize: ((CGFloat) -> Void)?

    public init() {}

    /// Scrolls the PDF / EPUB / Markdown reader to `pageIndex` and triggers a pulse spotlight animation on `rect`.
    public func scrollToPageAndHighlight(
        pageIndex: Int,
        rect: StudyNormalizedRect? = nil,
        chapterId: String? = nil,
        quoteText: String? = nil,
        excerptId: UUID? = nil,
        isSearchMatch: Bool = false
    ) {
        let clamped = max(0, min(max(0, totalPageCount - 1), pageIndex))
        currentPageIndex = clamped
        requestedPageIndex = clamped
        requestedChapterId = chapterId
        navigationRequestToken &+= 1

        let target = StudyPulseHighlightTarget(
            pageIndex: clamped,
            rect: rect,
            chapterId: chapterId,
            quoteText: quoteText,
            excerptId: excerptId,
            isSearchMatch: isSearchMatch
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
        scrollToPageAndHighlight(
            pageIndex: request.pageIndex,
            rect: request.rect,
            chapterId: request.chapterId,
            quoteText: request.quoteText,
            excerptId: request.excerptId
        )
    }

    func dismissPulse() {
        pulseDismissWorkItem?.cancel()
        pulseTarget = nil
    }

    func resetNavigation() {
        dismissPulse()
        requestedChapterId = nil
        requestedPageIndex = nil
    }

    public func goToPage(_ pageIndex: Int) {
        let clamped = max(0, min(max(0, totalPageCount - 1), pageIndex))
        resetNavigation()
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
        guard let tab else {
            isDrawerVisible.toggle()
            return
        }
        let opensDrawer = !isDrawerVisible || activeDrawerTab != tab
        if activeDrawerTab != tab { activeDrawerTab = tab }
        isDrawerVisible = opensDrawer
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

    public func requestToggleCurrentPageBookmark() {
        bookmarkToggleToken &+= 1
    }
}

// MARK: - Curated Ink Color Swatches

public enum StudyInkPalette {
    public static let swatches: [StudyColorSwatch] = [
        StudyColorSwatch(key: "crimson", label: "朱红", englishLabel: "Crimson", hex: "#FF3B30"),
        StudyColorSwatch(key: "cobalt", label: "钴蓝", englishLabel: "Cobalt", hex: "#007AFF"),
        StudyColorSwatch(key: "emerald", label: "翠绿", englishLabel: "Emerald", hex: "#34C759"),
        StudyColorSwatch(key: "amber", label: "琥珀", englishLabel: "Amber", hex: "#FF9500"),
        StudyColorSwatch(key: "violet", label: "紫罗兰", englishLabel: "Violet", hex: "#AF52DE"),
        StudyColorSwatch(key: "charcoal", label: "碳黑", englishLabel: "Charcoal", hex: "#1C1C1E")
    ]

    public static var widthPresets: [(label: String, width: Double)] {
        [
            (L10n.t("细", "Fine"), 1.8),
            (L10n.t("中", "Medium"), 2.8),
            (L10n.t("粗", "Bold"), 4.6)
        ]
    }
}

// MARK: - Precision PDF <-> Normalized [0, 1] Coordinate & Snapshot Engine

public enum StudyPDFCoordinateMapper {
    public static func normalizedRect(from pdfRect: CGRect, on page: PDFPage) -> StudyNormalizedRect {
        StudyPDFSourceGeometry.normalizedRect(from: pdfRect, on: page)
    }

    public static func pdfRect(from normalized: StudyNormalizedRect, on page: PDFPage) -> CGRect {
        StudyPDFSourceGeometry.pdfRect(from: normalized, on: page)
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

    public static func captureSnapshotPNG(
        from page: PDFPage, normalizedRect: StudyNormalizedRect, scale: CGFloat = 2.0
    ) -> (pngData: Data, extractedText: String)? {
        StudyPDFSourceGeometry.captureSnapshotPNG(from: page, normalizedRect: normalizedRect, scale: scale)
    }

    public static func saveSnapshotPNG(
        _ pngData: Data, documentId: UUID, pageIndex: Int, in directoryURL: URL?
    ) -> String? {
        StudyPDFSourceGeometry.saveSnapshotPNG(pngData, documentId: documentId, pageIndex: pageIndex, in: directoryURL)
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
