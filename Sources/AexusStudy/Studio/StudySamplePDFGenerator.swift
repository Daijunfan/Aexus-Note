import Foundation
import AppKit
import CoreGraphics
import PDFKit
import AexusCore

// MARK: - Built-in Multi-Page Vector Sample PDF Generator for Super Reader

public struct StudySampleExcerptSeed: Sendable {
    public let title: String
    public let quoteText: String
    public let commentText: String
    public let pageIndex: Int
    public let normalizedRect: CGRect
    public let colorHex: String
    public let tags: [String]
    public let isChildOfPreviousRoot: Bool
    public let parentSeedIndex: Int?
    public let clozeSource: String?

    public init(
        title: String,
        quoteText: String,
        commentText: String,
        pageIndex: Int,
        normalizedRect: CGRect,
        colorHex: String,
        tags: [String],
        isChildOfPreviousRoot: Bool = false,
        parentSeedIndex: Int? = nil,
        clozeSource: String? = nil
    ) {
        self.title = title
        self.quoteText = quoteText
        self.commentText = commentText
        self.pageIndex = pageIndex
        self.normalizedRect = normalizedRect
        self.colorHex = colorHex
        self.tags = tags
        self.isChildOfPreviousRoot = isChildOfPreviousRoot
        self.parentSeedIndex = parentSeedIndex
        self.clozeSource = clozeSource
    }
}

public enum StudySamplePDFGenerator {
    public static let sampleFileName = "Cognitive_Architecture_and_Visual_Reading.pdf"
    public static let sampleDocumentTitle = "Cognitive Architecture & Visual Reading Systems"

    /// Generates a crisp 4-page vector academic PDF at `destinationURL` using CoreGraphics & AppKit text drawing,
    /// returning curated Mind Map excerpt seeds forming a clean 1-root -> branches hierarchy aligned to exact page coordinates.
    @discardableResult
    public static func writeSamplePDF(to destinationURL: URL) throws -> [StudySampleExcerptSeed] {
        let dir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792) // US Letter pt
        guard let consumer = CGDataConsumer(url: destinationURL as CFURL),
              let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw NSError(
                domain: "AexusStudy.SamplePDF",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Unable to create CoreGraphics PDF context."]
            )
        }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        for page in 0..<4 {
            pdfContext.beginPDFPage(nil)
            let nsContext = NSGraphicsContext(cgContext: pdfContext, flipped: false)
            NSGraphicsContext.current = nsContext
            drawPage(index: page, in: pdfContext, pageSize: mediaBox.size)
            pdfContext.endPDFPage()
        }
        pdfContext.closePDF()

        return defaultSeeds()
    }

    public static func defaultSeeds() -> [StudySampleExcerptSeed] {
        [
            // [0] Central Root Card
            StudySampleExcerptSeed(
                title: "双通道阅读与外部化工作记忆",
                quoteText: "Externalizing intermediate claims into spatially anchored excerpt cards reduces cognitive load during multi-document synthesis by up to 41%.",
                commentText: "精读不是线性摘抄，而是将文本重构为可回跳的视觉思维导图骨架。",
                pageIndex: 0,
                normalizedRect: CGRect(x: 0.09, y: 0.34, width: 0.82, height: 0.09),
                colorHex: "#FFD60A",
                tags: ["cognitive-load", "synthesis"],
                isChildOfPreviousRoot: false,
                parentSeedIndex: nil,
                clozeSource: "Externalizing intermediate claims into {{c1::spatially anchored excerpt cards}} reduces cognitive load during synthesis."
            ),
            // [1] Branch 1 (Child of Root [0])
            StudySampleExcerptSeed(
                title: "阅读到思维导图的闭环管线",
                quoteText: "Figure 1: Closed-loop workflow connecting multi-format reading, normalized page anchors, visual mind mapping, and cross-workspace notes.",
                commentText: "支持在阅读器中划词或框选图表，直接生成带原文页码定位的思维导图分支。",
                pageIndex: 0,
                normalizedRect: CGRect(x: 0.09, y: 0.56, width: 0.82, height: 0.24),
                colorHex: "#007AFF",
                tags: ["architecture", "diagram"],
                isChildOfPreviousRoot: true,
                parentSeedIndex: 0,
                clozeSource: nil
            ),
            // [2] Branch 2 (Child of Root [0])
            StudySampleExcerptSeed(
                title: "后台零阻塞多格式文档解析",
                quoteText: "Decoupling document parsing, EPUB resource unpacking, and readability extraction onto background worker tasks keeps scrolling and zooming locked at 120 frames per second.",
                commentText: "PDF、EPUB、网页 HTML、Markdown、DOCX 与图片全部异步解析并缓存。",
                pageIndex: 1,
                normalizedRect: CGRect(x: 0.09, y: 0.24, width: 0.82, height: 0.10),
                colorHex: "#34C759",
                tags: ["performance", "async-parser"],
                isChildOfPreviousRoot: true,
                parentSeedIndex: 0,
                clozeSource: "Decoupling document parsing onto {{c1::background worker tasks}} keeps scrolling locked at 120fps."
            ),
            // [3] Leaf under Branch 2 (Child of [2])
            StudySampleExcerptSeed(
                title: "视口裁剪与 GPU 加速导图画布",
                quoteText: "Viewport-culled node mounting paired with a single-pass Bezier canvas ensures constant rendering latency regardless of total card count.",
                commentText: "只挂载当前视口内的卡片视图，避免数百张卡片同时布局抖动。",
                pageIndex: 1,
                normalizedRect: CGRect(x: 0.09, y: 0.42, width: 0.82, height: 0.09),
                colorHex: "#AF52DE",
                tags: ["rendering", "canvas"],
                isChildOfPreviousRoot: true,
                parentSeedIndex: 2,
                clozeSource: nil
            ),
            // [4] Branch 3 (Child of Root [0])
            StudySampleExcerptSeed(
                title: "跨模块双向溯源协议",
                quoteText: "Every distilled study card retains a lossless page-and-rect locator back to primary literature while projecting forward into Notes and Pad diagrams.",
                commentText: "点击卡片上的 P.3 徽章即可一键回跳原文对应坐标并触发定位脉冲。",
                pageIndex: 2,
                normalizedRect: CGRect(x: 0.09, y: 0.26, width: 0.82, height: 0.10),
                colorHex: "#FF9500",
                tags: ["bi-directional", "workflow"],
                isChildOfPreviousRoot: true,
                parentSeedIndex: 0,
                clozeSource: nil
            ),
            // [5] Leaf under Branch 3 (Child of [4])
            StudySampleExcerptSeed(
                title: "开放可移植的读书笔记导出",
                quoteText: "Structured Markdown, printable editorial HTML handouts, and annotated PDF exports preserve hierarchy and page citations without vendor lock-in.",
                commentText: "完整保留导图层级、原文引用与个人批注，便于归档与二次创作。",
                pageIndex: 3,
                normalizedRect: CGRect(x: 0.09, y: 0.26, width: 0.82, height: 0.09),
                colorHex: "#FF2D55",
                tags: ["export", "local-first"],
                isChildOfPreviousRoot: true,
                parentSeedIndex: 4,
                clozeSource: nil
            )
        ]
    }

    // MARK: - CoreGraphics Vector Page Drawing

    private static func drawPage(index: Int, in ctx: CGContext, pageSize: CGSize) {
        ctx.saveGState()
        ctx.setFillColor(NSColor(srgbRed: 0.996, green: 0.995, blue: 0.990, alpha: 1.0).cgColor)
        ctx.fill(CGRect(origin: .zero, size: pageSize))
        ctx.restoreGState()

        let marginX: CGFloat = 56
        let contentWidth: CGFloat = pageSize.width - marginX * 2

        drawText(
            "AEXUS RESEARCH MONOGRAPH · COGNITIVE SYSTEMS SERIES",
            frame: CGRect(x: marginX, y: pageSize.height - 44, width: contentWidth, height: 16),
            font: .systemFont(ofSize: 8.5, weight: .semibold),
            color: NSColor(calibratedWhite: 0.45, alpha: 1.0)
        )
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.85, alpha: 1.0).cgColor)
        ctx.setLineWidth(0.6)
        ctx.move(to: CGPoint(x: marginX, y: pageSize.height - 50))
        ctx.addLine(to: CGPoint(x: pageSize.width - marginX, y: pageSize.height - 50))
        ctx.strokePath()

        drawText(
            "Page \(index + 1) of 4",
            frame: CGRect(x: marginX, y: 26, width: contentWidth, height: 16),
            font: .monospacedDigitSystemFont(ofSize: 9.5, weight: .medium),
            color: NSColor(calibratedWhite: 0.45, alpha: 1.0),
            alignment: .right
        )

        switch index {
        case 0:
            drawPageOne(in: ctx, pageSize: pageSize, marginX: marginX, width: contentWidth)
        case 1:
            drawPageTwo(in: ctx, pageSize: pageSize, marginX: marginX, width: contentWidth)
        case 2:
            drawPageThree(in: ctx, pageSize: pageSize, marginX: marginX, width: contentWidth)
        default:
            drawPageFour(in: ctx, pageSize: pageSize, marginX: marginX, width: contentWidth)
        }
    }

    private static func drawPageOne(in ctx: CGContext, pageSize: CGSize, marginX: CGFloat, width: CGFloat) {
        drawText(
            "Cognitive Architecture & Visual Reading Systems",
            frame: CGRect(x: marginX, y: pageSize.height - 108, width: width, height: 42),
            font: .systemFont(ofSize: 20, weight: .bold),
            color: NSColor(calibratedWhite: 0.10, alpha: 1.0)
        )
        // Generous 38pt frame so 2-line subtitle never clips vertically
        drawText(
            "Integrated Multi-Format Reading, Spatially Anchored Excerpts, and Visual Mind Mapping on Native macOS",
            frame: CGRect(x: marginX, y: pageSize.height - 152, width: width, height: 38),
            font: .systemFont(ofSize: 11.5, weight: .medium),
            color: NSColor(calibratedWhite: 0.36, alpha: 1.0),
            lineSpacing: 3.5
        )

        drawText(
            "1. Externalized Working Memory in Deep Reading",
            frame: CGRect(x: marginX, y: pageSize.height - 196, width: width, height: 22),
            font: .systemFont(ofSize: 13.5, weight: .bold),
            color: NSColor(calibratedWhite: 0.12, alpha: 1.0)
        )

        let p1 = """
        Deep technical reading requires holding competing definitions, empirical bounds, and structural dependencies in working memory simultaneously. Traditional linear highlighting leaves annotations trapped inside isolated pages without spatial structure.

        Externalizing intermediate claims into spatially anchored excerpt cards reduces cognitive load during multi-document synthesis by up to 41%. When each card preserves a normalized geometric coordinate on its source page, readers move fluidly between macro-level mind maps and micro-level primary evidence.
        """
        drawText(
            p1,
            frame: CGRect(x: marginX, y: pageSize.height - 372, width: width, height: 168),
            font: .systemFont(ofSize: 11, weight: .regular),
            color: NSColor(calibratedWhite: 0.18, alpha: 1.0),
            lineSpacing: 4.5
        )

        // Vector Figure 1 box
        let figRect = CGRect(x: marginX, y: 168, width: width, height: 175)
        ctx.saveGState()
        ctx.setFillColor(NSColor(srgbRed: 0.965, green: 0.968, blue: 0.980, alpha: 1.0).cgColor)
        let path = CGPath(roundedRect: figRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor(srgbRed: 0.78, green: 0.82, blue: 0.90, alpha: 1.0).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()

        let stages = ["Multi-Format\nReader", "Normalized\nExcerpt Card", "Visual\nMind Map", "Cross-Space\nNotes & Pad"]
        let boxW: CGFloat = 104
        let boxH: CGFloat = 58
        let gap: CGFloat = (width - 36 - boxW * 4) / 3.0
        for (i, label) in stages.enumerated() {
            let bx = marginX + 18 + CGFloat(i) * (boxW + gap)
            let by = figRect.midY - 6
            let nodeRect = CGRect(x: bx, y: by, width: boxW, height: boxH)
            let nodePath = CGPath(roundedRect: nodeRect, cornerWidth: 7, cornerHeight: 7, transform: nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.addPath(nodePath)
            ctx.fillPath()
            ctx.setStrokeColor(NSColor(srgbRed: 0.22, green: 0.48, blue: 0.88, alpha: 0.75).cgColor)
            ctx.setLineWidth(1.2)
            ctx.addPath(nodePath)
            ctx.strokePath()

            drawText(
                label,
                frame: nodeRect.insetBy(dx: 6, dy: 10),
                font: .systemFont(ofSize: 9.5, weight: .semibold),
                color: NSColor(calibratedWhite: 0.15, alpha: 1.0),
                alignment: .center
            )

            if i < stages.count - 1 {
                let startX = nodeRect.maxX + 3
                let endX = nodeRect.maxX + gap - 3
                let midY = nodeRect.midY
                ctx.setStrokeColor(NSColor(srgbRed: 0.22, green: 0.48, blue: 0.88, alpha: 0.85).cgColor)
                ctx.setLineWidth(1.3)
                ctx.move(to: CGPoint(x: startX, y: midY))
                ctx.addLine(to: CGPoint(x: endX, y: midY))
                ctx.strokePath()
            }
        }

        drawText(
            "Figure 1: Closed-loop workflow connecting multi-format reading, normalized page anchors, visual mind mapping, and cross-workspace notes.",
            frame: CGRect(x: marginX + 16, y: figRect.minY + 14, width: width - 32, height: 34),
            font: .systemFont(ofSize: 9.5, weight: .medium),
            color: NSColor(calibratedWhite: 0.32, alpha: 1.0),
            alignment: .center
        )
        ctx.restoreGState()
    }

    private static func drawPageTwo(in ctx: CGContext, pageSize: CGSize, marginX: CGFloat, width: CGFloat) {
        drawText(
            "2. High-Frame-Rate Rendering & Background Document Pipelines",
            frame: CGRect(x: marginX, y: pageSize.height - 96, width: width, height: 24),
            font: .systemFont(ofSize: 14.5, weight: .bold),
            color: NSColor(calibratedWhite: 0.12, alpha: 1.0)
        )

        let body = """
        Responsive reading tools keep the main interaction thread strictly dedicated to gesture handling, text selection, and smooth frame compositing.

        Decoupling document parsing, EPUB resource unpacking, and readability extraction onto background worker tasks keeps scrolling and zooming locked at 120 frames per second. Parsed chapters and document outlines are retained inside an LRU memory cache so switching sources is instantaneous.

        Viewport-culled node mounting paired with a single-pass Bezier canvas ensures constant rendering latency regardless of total card count. Debounced SQLite persistence guarantees durable storage without introducing typing or dragging jitter.
        """
        drawText(
            body,
            frame: CGRect(x: marginX, y: pageSize.height - 380, width: width, height: 270),
            font: .systemFont(ofSize: 11, weight: .regular),
            color: NSColor(calibratedWhite: 0.18, alpha: 1.0),
            lineSpacing: 4.8
        )

        // Frame latency comparison chart
        let chartRect = CGRect(x: marginX, y: 170, width: width, height: 195)
        ctx.saveGState()
        ctx.setFillColor(NSColor(srgbRed: 0.965, green: 0.978, blue: 0.968, alpha: 1.0).cgColor)
        let boxPath = CGPath(roundedRect: chartRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.addPath(boxPath)
        ctx.fillPath()

        let plotOrigin = CGPoint(x: chartRect.minX + 46, y: chartRect.minY + 38)
        let plotW = chartRect.width - 72
        let plotH = chartRect.height - 68

        ctx.setStrokeColor(NSColor(calibratedWhite: 0.55, alpha: 1.0).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: plotOrigin.x, y: plotOrigin.y + plotH))
        ctx.addLine(to: plotOrigin)
        ctx.addLine(to: CGPoint(x: plotOrigin.x + plotW, y: plotOrigin.y))
        ctx.strokePath()

        let curves: [(Double, NSColor)] = [
            (0.82, NSColor(srgbRed: 0.20, green: 0.68, blue: 0.38, alpha: 1.0)),
            (0.45, NSColor(srgbRed: 0.90, green: 0.62, blue: 0.05, alpha: 1.0)),
            (0.22, NSColor(srgbRed: 0.92, green: 0.34, blue: 0.30, alpha: 1.0))
        ]
        for (heightScale, strokeColor) in curves {
            ctx.setStrokeColor(strokeColor.cgColor)
            ctx.setLineWidth(2.0)
            for step in 0...60 {
                let xFrac = Double(step) / 60.0
                let yFrac = min(1.0, max(0.05, heightScale * (1.0 - 0.18 * xFrac)))
                let px = plotOrigin.x + CGFloat(xFrac) * plotW
                let py = plotOrigin.y + CGFloat(yFrac) * plotH
                if step == 0 {
                    ctx.move(to: CGPoint(x: px, y: py))
                } else {
                    ctx.addLine(to: CGPoint(x: px, y: py))
                }
            }
            ctx.strokePath()
        }

        drawText(
            "Figure 2: Frame stability across increasing card counts with viewport culling and single-pass Bezier rendering.",
            frame: CGRect(x: chartRect.minX + 16, y: chartRect.minY + 8, width: chartRect.width - 32, height: 22),
            font: .systemFont(ofSize: 9.5, weight: .medium),
            color: NSColor(calibratedWhite: 0.32, alpha: 1.0),
            alignment: .center
        )
        ctx.restoreGState()
    }

    private static func drawPageThree(in ctx: CGContext, pageSize: CGSize, marginX: CGFloat, width: CGFloat) {
        drawText(
            "3. Unified Cross-Workspace Knowledge Graph & Provenance",
            frame: CGRect(x: marginX, y: pageSize.height - 96, width: width, height: 24),
            font: .systemFont(ofSize: 14.5, weight: .bold),
            color: NSColor(calibratedWhite: 0.12, alpha: 1.0)
        )

        let body = """
        Isolated reading tools create knowledge silos when highlights cannot participate in downstream writing or visual diagramming.

        Every distilled study card retains a lossless page-and-rect locator back to primary literature while projecting forward into Notes and Pad diagrams. Selecting any linked card immediately scrolls the reader viewport to the exact paragraph or figure and triggers an ambient spotlight pulse.

        3.1 Spatial Mind Map Restructuring
        In the Reader Mind Map canvas, excerpts behave as composable visual cards: drag any card onto another to form child branches, double-click to refine titles and notes inline, or group concepts by highlight color.
        """
        drawText(
            body,
            frame: CGRect(x: marginX, y: pageSize.height - 430, width: width, height: 320),
            font: .systemFont(ofSize: 11, weight: .regular),
            color: NSColor(calibratedWhite: 0.18, alpha: 1.0),
            lineSpacing: 4.8
        )
    }

    private static func drawPageFour(in ctx: CGContext, pageSize: CGSize, marginX: CGFloat, width: CGFloat) {
        drawText(
            "4. Open Portable Exports & Local-First Ownership",
            frame: CGRect(x: marginX, y: pageSize.height - 96, width: width, height: 24),
            font: .systemFont(ofSize: 14.5, weight: .bold),
            color: NSColor(calibratedWhite: 0.12, alpha: 1.0)
        )

        let body = """
        Long-lived personal research libraries depend on open file formats and offline durability.

        Structured Markdown, printable editorial HTML handouts, and annotated PDF exports preserve hierarchy and page citations without vendor lock-in. Web pages saved via Readability extraction remain readable offline alongside intact original snapshots.

        4.1 Calm Distraction-Free Typography
        Whether reading PDF monographs, EPUB books, offline web articles, Markdown specifications, Office documents, or source code, consistent paper tones and clean spacing keep attention squarely on ideas.
        """
        drawText(
            body,
            frame: CGRect(x: marginX, y: pageSize.height - 430, width: width, height: 320),
            font: .systemFont(ofSize: 11, weight: .regular),
            color: NSColor(calibratedWhite: 0.18, alpha: 1.0),
            lineSpacing: 4.8
        )
    }

    private static func drawText(
        _ string: String,
        frame: CGRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment = .left,
        lineSpacing: CGFloat = 3.0
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineSpacing = lineSpacing
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        let nsString = string as NSString
        nsString.draw(with: frame, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
    }
}
