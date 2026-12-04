import Foundation
import SwiftUI
import AppKit
import CoreGraphics
import PDFKit
import AexusCore

// MARK: - Pure Outline Tree, Spatial Card Board & Multi-Format Export Engines

public typealias StudyTreeNodeInput = AexusCore.StudyTreeNodeInput
public typealias StudyFlatOutlineRow = AexusCore.StudyFlatOutlineRow
public typealias StudyOutlineTreeEngine = AexusCore.StudyOutlineTreeEngine

public typealias ParsedMarkdownOutlineEntry = AexusCore.ParsedMarkdownOutlineEntry
public typealias StudyMarkdownOutlineImporter = AexusCore.StudyMarkdownOutlineImporter

// MARK: - Spatial MindMap Card Board Layout Engine

public struct StudyBoardCardPlacement: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let node: StudyTreeNodeInput
    public let frame: CGRect
    public let depth: Int
    public let childCount: Int
    public let hiddenCount: Int
}

public struct StudyBoardConnectorEdge: Identifiable, Equatable, Sendable {
    public var id: String { "\(fromId.uuidString)->\(toId.uuidString)" }
    public let fromId: UUID
    public let toId: UUID
    public let start: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let end: CGPoint
    public let colorHex: String
}

public struct StudyBoardLayoutResult: Equatable, Sendable {
    public let placements: [StudyBoardCardPlacement]
    public let edges: [StudyBoardConnectorEdge]
    public let canvasSize: CGSize
}

public enum StudyBoardLayoutEngine {
    public static let cardWidth: CGFloat = 256
    public static let baseCardHeight: CGFloat = 116
    public static let snapshotCardHeight: CGFloat = 186
    public static let horizontalGap: CGFloat = 64
    public static let verticalGap: CGFloat = 20
    public static let canvasPadding: CGFloat = 56

    /// Deterministic left-to-right MarginNote MindMap tree card layout with zero node overlap.
    public static func computeLayout(nodes: [StudyTreeNodeInput]) -> StudyBoardLayoutResult {
        guard !nodes.isEmpty else {
            return StudyBoardLayoutResult(placements: [], edges: [], canvasSize: CGSize(width: 720, height: 480))
        }

        var byId: [UUID: StudyTreeNodeInput] = [:]
        for n in nodes { byId[n.id] = n }

        var childrenByParent: [UUID?: [StudyTreeNodeInput]] = [:]
        for n in nodes {
            let pid: UUID? = {
                guard let raw = n.parentId, raw != n.id, byId[raw] != nil else { return nil }
                return raw
            }()
            childrenByParent[pid, default: []].append(n)
        }
        for key in childrenByParent.keys {
            childrenByParent[key]?.sort { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }

        func cardHeight(for node: StudyTreeNodeInput) -> CGFloat {
            if node.hasSnapshot { return snapshotCardHeight }
            if !node.commentText.isEmpty && !node.quoteText.isEmpty { return 134 }
            return baseCardHeight
        }

        var subtreeHeightById: [UUID: CGFloat] = [:]
        var visiting = Set<UUID>()
        func measureSubtree(_ node: StudyTreeNodeInput) -> CGFloat {
            if let cached = subtreeHeightById[node.id] { return cached }
            guard visiting.insert(node.id).inserted else { return cardHeight(for: node) }
            let ownH = cardHeight(for: node)
            let kids = node.isCollapsed ? [] : (childrenByParent[node.id] ?? [])
            if kids.isEmpty {
                visiting.remove(node.id)
                subtreeHeightById[node.id] = ownH
                return ownH
            }
            var kidsTotal: CGFloat = 0
            for (i, kid) in kids.enumerated() {
                if i > 0 { kidsTotal += verticalGap }
                kidsTotal += measureSubtree(kid)
            }
            let resolved = max(ownH, kidsTotal)
            visiting.remove(node.id)
            subtreeHeightById[node.id] = resolved
            return resolved
        }

        let roots = childrenByParent[nil] ?? nodes
        for root in roots {
            _ = measureSubtree(root)
        }

        var placements: [StudyBoardCardPlacement] = []
        var placementById: [UUID: StudyBoardCardPlacement] = [:]
        var edges: [StudyBoardConnectorEdge] = []
        var placedSet = Set<UUID>()

        func placeSubtree(_ node: StudyTreeNodeInput, depth: Int, topY: CGFloat) {
            guard placedSet.insert(node.id).inserted else { return }
            let subH = subtreeHeightById[node.id] ?? cardHeight(for: node)
            let ownH = cardHeight(for: node)
            let x = canvasPadding + CGFloat(depth) * (cardWidth + horizontalGap)
            let y = topY + (subH - ownH) * 0.5
            let allKids = childrenByParent[node.id] ?? []
            let visibleKids = node.isCollapsed ? [] : allKids
            let hidden = node.isCollapsed ? allKids.count : 0

            let placement = StudyBoardCardPlacement(
                id: node.id,
                node: node,
                frame: CGRect(x: x, y: y, width: cardWidth, height: ownH),
                depth: depth,
                childCount: allKids.count,
                hiddenCount: hidden
            )
            placements.append(placement)
            placementById[node.id] = placement

            guard !visibleKids.isEmpty else { return }
            var kidsStackH: CGFloat = 0
            for (i, kid) in visibleKids.enumerated() {
                if i > 0 { kidsStackH += verticalGap }
                kidsStackH += subtreeHeightById[kid.id] ?? cardHeight(for: kid)
            }
            var cursorY = topY + max(0, (subH - kidsStackH) * 0.5)
            for kid in visibleKids {
                let kidSubH = subtreeHeightById[kid.id] ?? cardHeight(for: kid)
                placeSubtree(kid, depth: depth + 1, topY: cursorY)
                if let childPlacement = placementById[kid.id] {
                    let start = CGPoint(x: placement.frame.maxX, y: placement.frame.midY)
                    let end = CGPoint(x: childPlacement.frame.minX, y: childPlacement.frame.midY)
                    let dx = max(28, (end.x - start.x) * 0.52)
                    edges.append(
                        StudyBoardConnectorEdge(
                            fromId: node.id,
                            toId: kid.id,
                            start: start,
                            control1: CGPoint(x: start.x + dx, y: start.y),
                            control2: CGPoint(x: end.x - dx, y: end.y),
                            end: end,
                            colorHex: StudyDesignTokens.normalizedHighlightHex(kid.colorHex)
                        )
                    )
                }
                cursorY += kidSubH + verticalGap
            }
        }

        var rootCursorY = canvasPadding
        for root in roots {
            let h = subtreeHeightById[root.id] ?? cardHeight(for: root)
            placeSubtree(root, depth: 0, topY: rootCursorY)
            rootCursorY += h + verticalGap * 1.6
        }

        // Catch any orphaned cycle nodes safely
        for node in nodes where !placedSet.contains(node.id) {
            let ownH = cardHeight(for: node)
            let frame = CGRect(x: canvasPadding, y: rootCursorY, width: cardWidth, height: ownH)
            placements.append(
                StudyBoardCardPlacement(
                    id: node.id,
                    node: node,
                    frame: frame,
                    depth: 0,
                    childCount: 0,
                    hiddenCount: 0
                )
            )
            rootCursorY += ownH + verticalGap
        }

        let maxX = placements.map(\.frame.maxX).max() ?? 640
        let maxY = placements.map(\.frame.maxY).max() ?? 420
        return StudyBoardLayoutResult(
            placements: placements,
            edges: edges,
            canvasSize: CGSize(width: max(760, maxX + canvasPadding), height: max(500, maxY + canvasPadding))
        )
    }
}

// MARK: - Multi-Format Study Export Engine (Markdown / Anki TSV / CSV / HTML / Vector PDF)

public enum StudyExportFormatKind: String, CaseIterable, Identifiable, Sendable {
    case markdown
    case ankiTSV
    case ankiCSV
    case htmlReport
    case pdfReport
    case annotatedSourcePDF

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .markdown: return L10n.t("Markdown 读书笔记 (.md)", "Markdown Notes (.md)")
        case .ankiTSV: return L10n.t("制表符表格 (.tsv)", "Tab-Separated (.tsv)")
        case .ankiCSV: return L10n.t("通用表格 (.csv)", "CSV Table (.csv)")
        case .htmlReport: return L10n.t("可打印 HTML 讲义 (.html)", "Printable HTML Handout (.html)")
        case .pdfReport: return L10n.t("排版 PDF 阅读报告 (.pdf)", "Typeset PDF Report (.pdf)")
        case .annotatedSourcePDF: return L10n.t("带批注高亮原书 PDF (.pdf)", "Annotated Source PDF (.pdf)")
        }
    }

    public var subtitle: String {
        switch self {
        case .markdown: return L10n.t("保留思维导图层级、原文引用、页码锚点 (P.X)、批注与标签", "Preserves hierarchy, quotes, page anchors (P.X), notes, and tags")
        case .ankiTSV: return L10n.t("标准 UTF-8 制表符分隔导出", "Standard UTF-8 tab-separated export")
        case .ankiCSV: return L10n.t("UTF-8 标准 CSV 表格", "Standard UTF-8 CSV table")
        case .htmlReport: return L10n.t("精致排版讲义，内嵌框选截图，适合打印与分享", "Clean editorial handout with embedded snapshots for printing")
        case .pdfReport: return L10n.t("高分辨率矢量排版 PDF 读书报告", "High-resolution vector PDF study report")
        case .annotatedSourcePDF: return L10n.t("将高亮、框选矩形与批注直接写入原 PDF 页面", "Bakes highlights, crops, and comments directly into source PDF")
        }
    }

    public var systemImage: String {
        switch self {
        case .markdown: return "doc.plaintext"
        case .ankiTSV: return "rectangle.stack.badge.play"
        case .ankiCSV: return "tablecells"
        case .htmlReport: return "safari"
        case .pdfReport: return "doc.richtext"
        case .annotatedSourcePDF: return "highlighter"
        }
    }

    public var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .ankiTSV: return "tsv"
        case .ankiCSV: return "csv"
        case .htmlReport: return "html"
        case .pdfReport, .annotatedSourcePDF: return "pdf"
        }
    }
}

public struct StudyFlashcardExportItem: Sendable {
    public let front: String
    public let back: String
    public let clozeSource: String?
    public let pageIndex: Int?
    public let tags: [String]

    public init(front: String, back: String, clozeSource: String?, pageIndex: Int?, tags: [String]) {
        self.front = front
        self.back = back
        self.clozeSource = clozeSource
        self.pageIndex = pageIndex
        self.tags = tags
    }
}

public enum StudyExportFormatter {
    public static func sanitizeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let parts = raw.components(separatedBy: invalid).joined(separator: "-")
        let collapsed = parts.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? "Study-Notes" : String(collapsed.prefix(80))
    }

    /// Builds hierarchical Markdown with source references, comments, and tags.
    public static func buildMarkdown(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        includeComments: Bool = true,
        excerpts: [StudyExcerpt] = []
    ) -> String {
        StudyMarkdownReport.markdown(
            documentTitle: documentTitle, nodes: nodes, excerpts: excerpts, includeComments: includeComments
        )
    }

    /// Builds Anki-ready `.tsv` with `#separator:tab`, `#html:true`, `#tags column:3`.
    public static func buildAnkiTSV(cards: [StudyFlashcardExportItem]) -> String {
        var lines: [String] = [
            "#separator:tab",
            "#html:true",
            "#tags column:3"
        ]
        for card in cards {
            let frontRaw = resolvedFrontText(for: card)
            guard !frontRaw.isEmpty else { continue }
            let front = sanitizeTSVField(escapeHTML(frontRaw))
            var backParts: [String] = [escapeHTML(card.back.isEmpty ? frontRaw : card.back)]
            if let page = card.pageIndex {
                backParts.append("<small>(P.\(page + 1))</small>")
            }
            let back = sanitizeTSVField(backParts.joined(separator: "<br>"))
            let tags = card.tags
                .map { $0.replacingOccurrences(of: #"\s+"#, with: "_", options: .regularExpression) }
                .joined(separator: " ")
            lines.append("\(front)\t\(back)\t\(tags)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Builds standard RFC-4180 CSV flashcard table (`Front,Back,Cloze,Page,Tags`).
    public static func buildAnkiCSV(cards: [StudyFlashcardExportItem]) -> String {
        var rows: [String] = ["Front,Back,ClozeSource,Page,Tags"]
        for card in cards {
            let front = csvCell(resolvedFrontText(for: card))
            let back = csvCell(card.back)
            let cloze = csvCell(card.clozeSource ?? "")
            let page = card.pageIndex.map { "P.\($0 + 1)" } ?? ""
            let tags = csvCell(card.tags.joined(separator: " "))
            rows.append("\(front),\(back),\(cloze),\(page),\(tags)")
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// Builds a standalone editorial Apple Light Paper HTML study report with embedded snapshot images.
    public static func buildHTMLReport(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        includeComments: Bool = true
    ) -> String {
        let flat = StudyOutlineTreeEngine.buildFlatOutline(nodes: nodes)
        let safeTitle = escapeHTML(documentTitle.isEmpty ? "Study Notes" : documentTitle)

        var cardsHTML: [String] = []
        for row in flat {
            let item = row.node
            let hex = StudyDesignTokens.normalizedHighlightHex(item.colorHex)
            let indentPx = min(row.depth * 24, 144)
            let heading = escapeHTML(item.title.isEmpty ? L10n.t("摘录卡片", "Excerpt Card") : item.title)
            let quote = escapeHTML(item.quoteText).replacingOccurrences(of: "\n", with: "<br>")
            let comment = escapeHTML(item.commentText).replacingOccurrences(of: "\n", with: "<br>")
            let tagsHTML = item.tags.map { "<span class=\"tag\">#\(escapeHTML($0))</span>" }.joined(separator: " ")

            var imgTag = ""
            if let snapPath = item.snapshotImagePath,
               !snapPath.isEmpty,
               let data = try? Data(contentsOf: URL(fileURLWithPath: snapPath)),
               !data.isEmpty {
                let b64 = data.base64EncodedString()
                imgTag = "<div class=\"snapshot\"><img src=\"data:image/png;base64,\(b64)\" alt=\"Excerpt Snapshot\" /></div>"
            }

            let quoteBlock = quote.isEmpty ? "" : "<blockquote>\(quote)</blockquote>"
            let commentBlock = (includeComments && !comment.isEmpty) ? "<div class=\"comment\">\(comment)</div>" : ""

            cardsHTML.append("""
            <article class="card" style="margin-left:\(indentPx)px; border-left-color:\(hex);">
              <header>
                <h3>\(heading)</h3>
                <span class="page">P.\(item.pageIndex + 1)</span>
              </header>
              \(quoteBlock)
              \(imgTag)
              \(commentBlock)
              \(tagsHTML.isEmpty ? "" : "<footer class=\"tags\">\(tagsHTML)</footer>")
            </article>
            """)
        }

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta charset="UTF-8" />
          <title>\(safeTitle) — \(L10n.t("阅读报告", "Study Report"))</title>
          <style>
            :root { color-scheme: light dark; }
            body {
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
              max-width: 840px; margin: 40px auto; padding: 0 28px;
              background: #F9F8F5; color: #1D1D1F; line-height: 1.62;
            }
            h1 { font-size: 28px; letter-spacing: -0.02em; margin-bottom: 6px; }
            .meta { color: #6E6E73; font-size: 13px; margin-bottom: 28px; padding-bottom: 14px; border-bottom: 1px solid rgba(0,0,0,0.09); }
            .card {
              background: #FFFFFF; border-radius: 10px; padding: 14px 18px; margin-bottom: 14px;
              border: 1px solid rgba(0,0,0,0.07); border-left-width: 4px;
              box-shadow: 0 1px 3px rgba(0,0,0,0.03);
            }
            .card header { display: flex; justify-content: space-between; align-items: baseline; gap: 12px; }
            .card h3 { margin: 0; font-size: 15.5px; font-weight: 600; }
            .page { font-size: 12px; font-weight: 600; color: #8F6000; background: rgba(229,169,0,0.14); padding: 2px 8px; border-radius: 999px; }
            blockquote { margin: 10px 0 0; padding: 8px 12px; background: #F5F4F0; border-radius: 6px; font-size: 13.5px; color: #3A3A3C; }
            .comment { margin-top: 10px; font-size: 13.5px; color: #1D1D1F; }
            .snapshot img { max-width: 100%; border-radius: 6px; margin-top: 10px; border: 1px solid rgba(0,0,0,0.08); }
            .tags { margin-top: 8px; display: flex; flex-wrap: wrap; gap: 6px; }
            .tag { font-size: 11.5px; color: #515154; background: #EFEFF4; padding: 1px 7px; border-radius: 5px; }
            @media print { body { background: #FFFFFF; margin: 0; } .card { break-inside: avoid; } }
          </style>
        </head>
        <body>
          <h1>\(safeTitle)</h1>
          <div class="meta">\(L10n.t("共 \(flat.count) 张阅读思维导图卡片 · 由 Aexus-Note 导出", "\(flat.count) reading mind map cards · Exported by Aexus-Note"))</div>
          \(cardsHTML.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    public static func renderPDFReportData(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        includeComments: Bool = true
    ) -> Data {
        StudyPDFReport.renderPDFReportData(documentTitle: documentTitle, nodes: nodes, includeComments: includeComments)
    }

    /// Bakes `StudyExcerpt` highlights, snapshot boxes, and comment notes directly into a copy of `sourcePDFURL` via `PDFKit`.
    public static func renderAnnotatedSourcePDFData(
        sourcePDFURL: URL,
        excerpts: [StudyExcerpt]
    ) -> Data? {
        StudyPDFSourceGeometry.annotatedPDF(from: sourcePDFURL, excerpts: excerpts)
    }

    // MARK: - Internal String Escaping Helpers

    private static func resolvedFrontText(for card: StudyFlashcardExportItem) -> String {
        if let cloze = card.clozeSource, !cloze.isEmpty,
           let regex = try? NSRegularExpression(pattern: #"\{\{(?:c\d+::)?([^{}:]+)(?:::([^{}]+))?\}\}"#) {
            let ns = cloze as NSString
            let matches = regex.matches(in: cloze, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var out = ""
                var cursor = 0
                for match in matches {
                    if match.range.location > cursor {
                        out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                    }
                    let hintRange = match.range(at: 2)
                    let hint = hintRange.location != NSNotFound ? ns.substring(with: hintRange) : "…"
                    out += "[\(hint)]"
                    cursor = match.range.location + match.range.length
                }
                if cursor < ns.length {
                    out += ns.substring(from: cursor)
                }
                return out.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return card.front.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escapeHTML(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func sanitizeTSVField(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func csvCell(_ raw: String) -> String {
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
