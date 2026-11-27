import Foundation
import AppKit
import CoreGraphics
import PDFKit

// MARK: - Built-in Multi-Page Vector Sample PDF Generator for Study Studio

public struct StudySampleExcerptSeed: Sendable {
    public let title: String
    public let quoteText: String
    public let commentText: String
    public let pageIndex: Int
    public let normalizedRect: CGRect
    public let colorHex: String
    public let tags: [String]
    public let isChildOfPreviousRoot: Bool
    public let clozeSource: String?
}

public enum StudySamplePDFGenerator {
    public static let sampleFileName = "Cognitive_Architecture_and_Spaced_Memory.pdf"
    public static let sampleDocumentTitle = "Cognitive Architecture & Spaced Memory Systems"

    /// Generates a crisp 4-page vector academic PDF at `destinationURL` using CoreGraphics & AppKit text drawing,
    /// returning curated MarginNote-style excerpt seeds aligned to exact normalized `[0, 1]` top-left page coordinates.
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
            StudySampleExcerptSeed(
                title: "双通道精读与外部化工作记忆",
                quoteText: "Externalizing intermediate claims into spatially anchored excerpt cards reduces cognitive load during multi-document synthesis by up to 41%.",
                commentText: "### 核心机制\n- [x] 原文页码锚点消除上下文切换损耗\n- [ ] 结合右侧大纲树按论点重组结构\n> 💡 精读不是线性摘抄，而是将线性文本重构为可检索的树状论证骨架。",
                pageIndex: 0,
                normalizedRect: CGRect(x: 0.09, y: 0.31, width: 0.82, height: 0.09),
                colorHex: "#FFD60A",
                tags: ["cognitive-load", "synthesis"],
                isChildOfPreviousRoot: false,
                clozeSource: "Externalizing intermediate claims into {{c1::spatially anchored excerpt cards::核心载体}} reduces {{c2::cognitive load}} during multi-document synthesis."
            ),
            StudySampleExcerptSeed(
                title: "框选图表：感知—摘录—大纲—闪卡闭环",
                quoteText: "Figure 1: Closed-loop pipeline connecting PDF visual perception, normalized rect anchors, hierarchical outline trees, and FSRS memory consolidation.",
                commentText: "图表框选示例：可在阅读器切换至「框选截图」工具直接截取架构图并挂载至当前章节节点下。",
                pageIndex: 0,
                normalizedRect: CGRect(x: 0.09, y: 0.56, width: 0.82, height: 0.24),
                colorHex: "#007AFF",
                tags: ["architecture", "diagram"],
                isChildOfPreviousRoot: true,
                clozeSource: nil
            ),
            StudySampleExcerptSeed(
                title: "FSRS 幂律遗忘曲线与可提取性公式",
                quoteText: "In FSRS v4.5/v5, memory retrievability decays along a power-law curve R(t, S) = (1 + F * t / S)^C, calibrated so that R(S, S) = 0.90.",
                commentText: "相比传统 SM-2 固定乘数，FSRS 将**记忆稳定性 (Stability)** 与**固有难度 (Difficulty)** 解耦建模。",
                pageIndex: 1,
                normalizedRect: CGRect(x: 0.09, y: 0.24, width: 0.82, height: 0.10),
                colorHex: "#34C759",
                tags: ["fsrs", "memory-model"],
                isChildOfPreviousRoot: false,
                clozeSource: "In FSRS, memory retrievability is modeled by {{c1::R(t, S) = (1 + F * t / S)^C::遗忘曲线方程}}, calibrated so that at elapsed time t = S, retrievability equals {{c2::90%}}."
            ),
            StudySampleExcerptSeed(
                title: "检索越接近遗忘临界点，稳定性增幅越大",
                quoteText: "Successful recall when retrievability R has dropped near the target threshold yields a substantially larger post-review stability gain S'_r than premature cramming.",
                commentText: "- [ ] 避免过度提前刷卡（过早复习的稳定性增益极低）\n> 💡 间隔效应（Spacing Effect）的数学本质。",
                pageIndex: 1,
                normalizedRect: CGRect(x: 0.09, y: 0.42, width: 0.82, height: 0.09),
                colorHex: "#AF52DE",
                tags: ["fsrs", "spacing-effect"],
                isChildOfPreviousRoot: true,
                clozeSource: "Successful recall near the forgetting threshold produces a larger {{c1::post-review stability gain::复习收益}} than premature cramming."
            ),
            StudySampleExcerptSeed(
                title: "跨模块双向溯源协议",
                quoteText: "Every distilled study card retains a lossless page-and-rect locator back to primary literature while projecting forward into Apple Notes, Notion Databases, and XMind Mind Maps.",
                commentText: "点击卡片上的 `P.3` 徽章即可一键回跳原文对应坐标并触发聚光脉冲动画。",
                pageIndex: 2,
                normalizedRect: CGRect(x: 0.09, y: 0.26, width: 0.82, height: 0.10),
                colorHex: "#FF9500",
                tags: ["bi-directional", "workflow"],
                isChildOfPreviousRoot: false,
                clozeSource: "Every distilled study card retains a lossless {{c1::page-and-rect locator}} back to primary literature."
            ),
            StudySampleExcerptSeed(
                title: "主动挖空（Cloze Deletion）最小信息原则",
                quoteText: "Atomic cloze deletions targeting a single causal relation outperform verbose multi-paragraph Q&A cards in 90-day retention benchmarks.",
                commentText: "制卡黄金法则：一张闪卡只考察一个原子因果关系。",
                pageIndex: 3,
                normalizedRect: CGRect(x: 0.09, y: 0.28, width: 0.82, height: 0.09),
                colorHex: "#FF2D55",
                tags: ["cloze", "best-practice"],
                isChildOfPreviousRoot: false,
                clozeSource: "{{c1::Atomic cloze deletions}} targeting a single causal relation outperform verbose multi-paragraph cards in long-term retention."
            )
        ]
    }

    // MARK: - CoreGraphics Vector Page Drawing

    private static func drawPage(index: Int, in ctx: CGContext, pageSize: CGSize) {
        // Clean warm-ivory academic paper fill
        ctx.saveGState()
        ctx.setFillColor(NSColor(srgbRed: 0.996, green: 0.995, blue: 0.990, alpha: 1.0).cgColor)
        ctx.fill(CGRect(origin: .zero, size: pageSize))
        ctx.restoreGState()

        let marginX: CGFloat = 56
        let contentWidth: CGFloat = pageSize.width - marginX * 2

        // Running header & footer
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
            "Cognitive Architecture & Spaced Memory Systems",
            frame: CGRect(x: marginX, y: pageSize.height - 108, width: width, height: 44),
            font: .systemFont(ofSize: 20, weight: .bold),
            color: NSColor(calibratedWhite: 0.10, alpha: 1.0)
        )
        drawText(
            "Integrated Visual Reading, Hierarchical Excerpt Synthesis, and FSRS Scheduling on Native macOS",
            frame: CGRect(x: marginX, y: pageSize.height - 134, width: width, height: 22),
            font: .systemFont(ofSize: 11.5, weight: .medium),
            color: NSColor(calibratedWhite: 0.35, alpha: 1.0)
        )

        drawText(
            "1. Externalized Working Memory in Deep Reading",
            frame: CGRect(x: marginX, y: pageSize.height - 182, width: width, height: 22),
            font: .systemFont(ofSize: 13.5, weight: .bold),
            color: NSColor(calibratedWhite: 0.12, alpha: 1.0)
        )

        let p1 = """
        Deep technical reading requires holding competing definitions, empirical bounds, and structural dependencies in working memory simultaneously. Traditional linear highlighting leaves annotations trapped inside isolated pages without hierarchical structure.

        Externalizing intermediate claims into spatially anchored excerpt cards reduces cognitive load during multi-document synthesis by up to 41%. When each card preserves a normalized geometric coordinate on its source page, readers move fluidly between macro-level argument trees and micro-level primary evidence.
        """
        drawText(
            p1,
            frame: CGRect(x: marginX, y: pageSize.height - 355, width: width, height: 165),
            font: .systemFont(ofSize: 11, weight: .regular),
            color: NSColor(calibratedWhite: 0.18, alpha: 1.0),
            lineSpacing: 4.5
        )

        // Vector Figure 1 box (y top-down ~ 0.56..0.80 => bottom-up y ~ 158..348)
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

        let stages = ["PDF / EPUB\nPerception", "Normalized\nExcerpt Card", "Outline &\nMind Map", "FSRS Spaced\nConsolidation"]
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
            "Figure 1: Closed-loop pipeline connecting PDF visual perception, normalized rect anchors, hierarchical outline trees, and FSRS memory consolidation.",
            frame: CGRect(x: marginX + 16, y: figRect.minY + 14, width: width - 32, height: 32),
            font: .systemFont(ofSize: 9.5, weight: .medium),
            color: NSColor(calibratedWhite: 0.32, alpha: 1.0),
            alignment: .center
        )
        ctx.restoreGState()
    }

    private static func drawPageTwo(in ctx: CGContext, pageSize: CGSize, marginX: CGFloat, width: CGFloat) {
        drawText(
            "2. Mathematical Dynamics of FSRS Spaced Repetition",
            frame: CGRect(x: marginX, y: pageSize.height - 96, width: width, height: 24),
            font: .systemFont(ofSize: 14.5, weight: .bold),
            color: NSColor(calibratedWhite: 0.12, alpha: 1.0)
        )

        let body = """
        The Free Spaced Repetition Scheduler (FSRS) models human long-term memory through the Three-Component Model of Memory: Retrievability (R), Stability (S), and Difficulty (D).

        In FSRS v4.5/v5, memory retrievability decays along a power-law curve R(t, S) = (1 + F * t / S)^C, calibrated so that R(S, S) = 0.90. Here t denotes elapsed days since the previous review, and S represents the interval in days at which recall probability equals 90%.

        Successful recall when retrievability R has dropped near the target threshold yields a substantially larger post-review stability gain S'_r than premature cramming. Conversely, lapses trigger a bounded relearning state whose post-lapse stability scales with prior stability and item difficulty.
        """
        drawText(
            body,
            frame: CGRect(x: marginX, y: pageSize.height - 380, width: width, height: 270),
            font: .systemFont(ofSize: 11, weight: .regular),
            color: NSColor(calibratedWhite: 0.18, alpha: 1.0),
            lineSpacing: 4.8
        )

        // Draw forgetting curve chart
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

        let stabilities: [(Double, NSColor, String)] = [
            (3.0, NSColor(srgbRed: 0.92, green: 0.34, blue: 0.30, alpha: 1.0), "S = 3d"),
            (10.0, NSColor(srgbRed: 0.90, green: 0.62, blue: 0.05, alpha: 1.0), "S = 10d"),
            (30.0, NSColor(srgbRed: 0.20, green: 0.68, blue: 0.38, alpha: 1.0), "S = 30d")
        ]
        for (sVal, strokeColor, _) in stabilities {
            ctx.setStrokeColor(strokeColor.cgColor)
            ctx.setLineWidth(2.0)
            for step in 0...60 {
                let t = Double(step) * 0.5
                let r = pow(1.0 + (19.0 / 81.0) * (t / sVal), -0.5)
                let px = plotOrigin.x + CGFloat(t / 30.0) * plotW
                let py = plotOrigin.y + CGFloat(max(0.0, min(1.0, (r - 0.5) / 0.5))) * plotH
                if step == 0 {
                    ctx.move(to: CGPoint(x: px, y: py))
                } else {
                    ctx.addLine(to: CGPoint(x: px, y: py))
                }
            }
            ctx.strokePath()
        }

        drawText(
            "Figure 2: Power-law forgetting curves across increasing memory stability horizons (S = 3d, 10d, 30d).",
            frame: CGRect(x: chartRect.minX + 16, y: chartRect.minY + 8, width: chartRect.width - 32, height: 20),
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
        Isolated reading tools create knowledge silos when highlights cannot participate in downstream writing, project execution, or structural diagramming.

        Every distilled study card retains a lossless page-and-rect locator back to primary literature while projecting forward into Apple Notes, Notion Databases, and XMind Mind Maps. Selecting any linked node or backlink immediately scrolls the reader viewport to the exact paragraph or figure and triggers an ambient spotlight pulse.

        3.1 Hierarchical Outline Restructuring
        In the Study Studio Outline view, excerpts behave as composable tree nodes: sibling cards can be indented, outdented, merged into multi-part syntheses, or batch-generated by pasting structured Markdown headings (#, ##, ###).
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
            "4. Cloze Formulation Guidelines & Export Interoperability",
            frame: CGRect(x: marginX, y: pageSize.height - 96, width: width, height: 24),
            font: .systemFont(ofSize: 14.5, weight: .bold),
            color: NSColor(calibratedWhite: 0.12, alpha: 1.0)
        )

        let body = """
        Effective spaced repetition depends critically on card formulation quality. Overloaded flashcards induce partial-recall illusions and high lapse rates.

        Atomic cloze deletions targeting a single causal relation outperform verbose multi-paragraph Q&A cards in 90-day retention benchmarks. Syntax such as {{c1::key mechanism::hint}} allows multiple masked slots per excerpt to expand into independent review schedules.

        4.1 Open Portable Exports
        All study trees and review decks remain 100% portable via structured Markdown outlines with page citations, Anki TSV/CSV flashcard tables, standalone printable HTML handouts, and vector PDF study reports.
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
