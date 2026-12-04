import Foundation
import PDFKit
import AppKit

public enum StudyPDFSourceGeometry {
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

    public struct SearchMatch {
        public let hit: StudySearchHit
        fileprivate let page: PDFPage
        fileprivate let selection: PDFSelection
        fileprivate let ranges: [NSRange]

        public var verifiedRect: StudyNormalizedRect? {
            let nativeBounds = selection.bounds(for: page)
            // Keep the selection's horizontal span; its font box can reach the neighboring line.
            let bounds = StudyPDFSourceGeometry.textBounds(for: ranges, on: page).flatMap { glyphs in
                let line = CGRect(x: nativeBounds.minX, y: glyphs.minY, width: nativeBounds.width, height: glyphs.height)
                return StudyPDFSourceGeometry.verifiedBounds(line.intersection(nativeBounds), for: ranges, on: page)
            } ?? StudyPDFSourceGeometry.verifiedBounds(nativeBounds, for: ranges, on: page)
            return bounds.map { StudyPDFSourceGeometry.normalizedRect(from: $0, on: page) }
        }
    }

    public static func search(
        in pdf: PDFDocument, query: String, pageIndex: Int? = nil, maxResults: Int = .max
    ) -> [StudySearchHit] {
        searchMatches(in: pdf, query: query, pageIndex: pageIndex, maxResults: maxResults).map { match in
            let hit = match.hit
            return StudySearchHit(id: hit.id, pageIndex: hit.pageIndex, snippet: hit.snippet,
                                  matchedText: hit.matchedText, normalizedRect: match.verifiedRect)
        }
    }

    public static func searchMatches(
        in pdf: PDFDocument, query rawQuery: String, pageIndex: Int? = nil, maxResults: Int = .max
    ) -> [SearchMatch] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, maxResults > 0 else { return [] }

        let selections = pdf.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive])
        var matches: [SearchMatch] = []
        var lastPageIndex: Int?
        var pageText: String?
        for selection in selections {
            guard let page = selection.pages.first else { continue }
            let index = pdf.index(for: page)
            guard index != NSNotFound, pageIndex == nil || pageIndex == index else { continue }
            if index != lastPageIndex {
                lastPageIndex = index
                pageText = page.string
            }
            let matched = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? query
            let ranges = textRanges(of: selection, on: page)
            let hit = StudySearchHit(pageIndex: index,
                                     snippet: searchSnippet(in: pageText, range: ranges.first, matching: matched),
                                     matchedText: matched)
            matches.append(SearchMatch(hit: hit, page: page, selection: selection, ranges: ranges))
            if matches.count == maxResults { break }
        }
        return matches
    }

    private static func textRanges(of selection: PDFSelection, on page: PDFPage) -> [NSRange] {
        (0..<selection.numberOfTextRanges(on: page)).map { selection.range(at: $0, on: page) }
    }

    private static func verifiedBounds(_ candidate: CGRect, for ranges: [NSRange], on page: PDFPage) -> CGRect? {
        let bounds = candidate.intersection(page.bounds(for: .cropBox))
        guard !ranges.isEmpty, !bounds.isEmpty, let reselected = page.selection(for: bounds),
              textRanges(of: reselected, on: page) == ranges else { return nil }
        return bounds
    }

    private static func textBounds(for ranges: [NSRange], on page: PDFPage) -> CGRect? {
        var bounds = CGRect.null
        for range in ranges where range.location != NSNotFound && NSMaxRange(range) <= page.numberOfCharacters {
            for index in range.location..<NSMaxRange(range) {
                let glyph = page.characterBounds(at: index)
                if glyph.size.width > 0, glyph.size.height > 0 {
                    bounds = bounds.union(glyph)
                }
            }
        }
        return bounds.isNull ? nil : bounds
    }

    private static func searchSnippet(in text: String?, range: NSRange?, matching needle: String) -> String {
        guard let text, !text.isEmpty else { return needle }
        let found = range.flatMap { Range($0, in: text) }
            ?? text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive])
        guard let found else { return String(text.prefix(90)).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }
        let start = text.index(found.lowerBound, offsetBy: -32, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(found.upperBound, offsetBy: 48, limitedBy: text.endIndex) ?? text.endIndex
        let lead = start > text.startIndex ? "…" : ""
        let trail = end < text.endIndex ? "…" : ""
        let snippet = String(text[start..<end]).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return lead + snippet + trail
    }

    public static func quoteBounds(_ rawQuote: String?, on page: PDFPage) -> CGRect? {
        guard let quote = rawQuote?.trimmingCharacters(in: .whitespacesAndNewlines),
              quote.count >= 2, let text = page.string else { return nil }
        let needle = String(quote.prefix(48))
        let range = (text as NSString).range(of: needle, options: [.caseInsensitive, .diacriticInsensitive])
        guard range.location != NSNotFound, let selection = page.selection(for: range) else { return nil }
        let bounds = selection.bounds(for: page)
        return bounds.width > 1 && bounds.height > 1 ? bounds : nil
    }

    /// Produces a new PDF with standard, editable annotations for the saved marks.
    public static func annotatedPDF(from sourceURL: URL, excerpts: [StudyExcerpt]) -> Data? {
        guard let pdf = PDFDocument(url: sourceURL) else { return nil }
        for excerpt in excerpts where excerpt.kind != .noteCard {
            guard let page = pdf.page(at: excerpt.pageIndex) else { continue }
            let target = excerpt.rect.flatMap { $0.isValid ? pdfRect(from: $0, on: page) : nil }
                ?? quoteBounds(excerpt.quoteText, on: page)
            guard let target, target.width > 1, target.height > 1 else { continue }

            let type: PDFAnnotationSubtype
            switch excerpt.kind {
            case .rectSnapshot, .box: type = .square
            case .underline: type = .underline
            case .strikethrough: type = .strikeOut
            default: type = .highlight
            }
            let mark = PDFAnnotation(bounds: target, forType: type, withProperties: nil)
            if type != .square {
                mark.quadrilateralPoints = [
                    NSValue(point: CGPoint(x: 0, y: target.height)),
                    NSValue(point: CGPoint(x: target.width, y: target.height)),
                    NSValue(point: .zero),
                    NSValue(point: CGPoint(x: target.width, y: 0))
                ]
            }
            let raw = StudyHighlightPalette.normalizedHex(excerpt.colorHex).dropFirst()
            let hex = raw.count == 3 ? raw.map { String(repeating: $0, count: 2) }.joined() : String(raw.prefix(6))
            let rgb = UInt32(hex, radix: 16) ?? 0xFFD60A
            mark.color = NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                                 green: CGFloat((rgb >> 8) & 255) / 255,
                                 blue: CGFloat(rgb & 255) / 255,
                                 alpha: type == .highlight ? 0.38 : 0.85)
            let description = [excerpt.cardTitle, excerpt.commentText]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !description.isEmpty { mark.contents = description.joined(separator: "\n") }
            page.addAnnotation(mark)
        }
        return pdf.dataRepresentation()
    }
}
