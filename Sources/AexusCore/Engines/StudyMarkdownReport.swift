import Foundation
import PDFKit

public enum StudyMarkdownReport {
    private static let start = "<!-- aexus-study-outline -->"
    private static let end = "<!-- /aexus-study-outline -->"
    private static let cardPrefix = "<!-- aexus-study-card "
    private static let markerEnd = " -->"

    private struct Card: Codable {
        let depth: Int
        let pageIndex: Int
        let quoteLineCount: Int
        let tags: [String]
        let colorHex: String
        let kind: StudyExcerptKind
        let sourceDocumentId: UUID?
        let rect: StudyNormalizedRect?
        let chapterId: String?

        var pageBadge: String { " *(P.\(pageIndex + 1))*" }
        var indent: String { String(repeating: "  ", count: depth) }
        var markerIndent: String { String(indent.dropLast(2)) }
        var headingPrefix: String { depth == 0 ? "## " : markerIndent + "- **" }
    }

    public static func markdown(
        documentTitle: String, nodes: [StudyTreeNodeInput], excerpts: [StudyExcerpt] = [], includeComments: Bool = true
    ) -> String {
        let byID = Dictionary(uniqueKeysWithValues: excerpts.map { ($0.id, $0) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var lines = ["# \(documentTitle.isEmpty ? "Study Notes" : documentTitle)", "", start]

        for row in StudyOutlineTreeEngine.buildFlatOutline(nodes: nodes) {
            let node = row.node
            let excerpt = byID[node.id]
            let quote = node.quoteText.replacingOccurrences(of: "\r\n", with: "\n")
            let quoteLines = quote.isEmpty ? [] : quote.components(separatedBy: "\n")
            let marker = Card(depth: row.depth, pageIndex: node.pageIndex, quoteLineCount: quoteLines.count,
                              tags: node.tags, colorHex: node.colorHex,
                              kind: excerpt?.kind ?? (quote.isEmpty ? .noteCard : .text),
                              sourceDocumentId: excerpt?.documentId, rect: excerpt?.rect, chapterId: excerpt?.chapterId)
            guard let encoded = try? encoder.encode(marker) else { continue }
            lines.append(marker.markerIndent + cardPrefix + encoded.base64EncodedString() + markerEnd)

            let rawTitle = node.title.isEmpty ? String(quote.prefix(48)) : node.title
            let title = rawTitle.components(separatedBy: .newlines).joined(separator: " ")
            let badges = node.tags.map { " `#\($0)`" }.joined()
            let heading = marker.headingPrefix + (title.isEmpty ? "摘录卡片" : title) + (row.depth == 0 ? "" : "**")
            lines.append(heading + marker.pageBadge + badges)
            if let excerpt {
                lines.append(marker.indent + "[打开原文](\(excerpt.sourceURI.urlString))")
            }
            lines.append(contentsOf: quoteLines.map { marker.indent + "> " + $0 })
            if includeComments && !node.commentText.isEmpty {
                if !quoteLines.isEmpty { lines.append(marker.indent) }
                lines.append(contentsOf: node.commentText.replacingOccurrences(of: "\r\n", with: "\n")
                    .components(separatedBy: "\n").map { marker.indent + $0 })
            }
            lines.append("")
        }
        lines.append(end)
        return lines.joined(separator: "\n") + "\n"
    }

    public static func visibleMarkdown(in markdown: String) -> String {
        markdown.components(separatedBy: "\n").filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed != start && trimmed != end && !trimmed.hasPrefix(cardPrefix)
        }.joined(separator: "\n")
    }

    static func importExcerpts(
        from markdown: String, document: StudyDocument, pageIndex: Int, preferOriginalPage: Bool,
        parentId: UUID?, startingSortOrder: Int, snapshotDirectory: URL?
    ) -> [StudyExcerpt]? {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let first = lines.firstIndex(of: start), let last = lines[(first + 1)...].firstIndex(of: end) else { return nil }

        let decoder = JSONDecoder()
        let sections = lines.indices[(first + 1)..<last].filter {
            lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix(cardPrefix) && lines[$0].hasSuffix(markerEnd)
        }
        var parents: [UUID] = []
        var excerpts: [StudyExcerpt] = []
        var pdf: PDFDocument?

        for (position, index) in sections.enumerated() {
            let boundary = position + 1 < sections.count ? sections[position + 1] : last
            let marker = lines[index].trimmingCharacters(in: .whitespaces)
            let payload = String(marker.dropFirst(cardPrefix.count).dropLast(markerEnd.count))
            guard let data = Data(base64Encoded: payload), let card = try? decoder.decode(Card.self, from: data),
                  (0...parents.count).contains(card.depth), (0..<Int.max).contains(card.pageIndex), index + 1 < boundary else { continue }
            let heading = lines[index + 1]
            guard heading.hasPrefix(card.headingPrefix), let badge = heading.range(of: card.pageBadge, options: .backwards) else { continue }
            let visibleTitle = heading[..<badge.lowerBound].dropFirst(card.headingPrefix.count)
            let title = String(card.depth == 0 ? visibleTitle : visibleTitle.dropLast(2))
            var body = lines[(index + 2)..<boundary]
            if body.first?.trimmingCharacters(in: .whitespaces).hasPrefix("[打开原文](aexus://studyExcerpt/") == true {
                body = body.dropFirst()
            }
            if body.last == "" { body = body.dropLast() }
            guard (0...body.count).contains(card.quoteLineCount) else { continue }
            let quote = body.prefix(card.quoteLineCount).map { String($0.dropFirst(card.indent.count + 2)) }.joined(separator: "\n")
            var commentLines = body.dropFirst(card.quoteLineCount)
            if card.quoteLineCount > 0 && commentLines.first == card.indent { commentLines = commentLines.dropFirst() }
            let comment = commentLines.map { String($0.dropFirst(card.indent.count)) }.joined(separator: "\n")
            let keepSource = card.sourceDocumentId == document.id && (0..<document.pageCount).contains(card.pageIndex)
                && (preferOriginalPage || pageIndex == card.pageIndex)
            let targetPage = keepSource ? card.pageIndex : pageIndex
            let kind = keepSource ? card.kind : (quote.isEmpty ? .noteCard : .text)
            let rect = keepSource ? card.rect : nil
            var snapshotPath: String?
            if document.format == .pdf, kind == .rectSnapshot, let rect, let snapshotDirectory {
                if pdf == nil { pdf = PDFDocument(url: document.fileURL) }
                if let page = pdf?.page(at: targetPage), let image = StudyPDFSourceGeometry.captureSnapshotPNG(from: page, normalizedRect: rect) {
                    snapshotPath = StudyPDFSourceGeometry.saveSnapshotPNG(image.pngData, documentId: document.id,
                                                                        pageIndex: targetPage, in: snapshotDirectory)
                }
            }

            parents = Array(parents.prefix(card.depth))
            let excerpt = StudyExcerpt(documentId: document.id, parentId: parents.last ?? parentId, kind: kind,
                                       pageIndex: targetPage, rect: rect, chapterId: keepSource ? card.chapterId : nil,
                                       quoteText: quote, cardTitle: title, commentText: comment, colorHex: card.colorHex,
                                       tags: card.tags, snapshotImagePath: snapshotPath, sortOrder: startingSortOrder + excerpts.count)
            excerpts.append(excerpt)
            parents.append(excerpt.id)
        }
        return excerpts
    }
}
