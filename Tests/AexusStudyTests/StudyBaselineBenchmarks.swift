import XCTest
import Foundation
import AppKit
import SwiftUI
import CoreGraphics
import PDFKit
@testable import AexusCore
@testable import AexusStudy

final class StudyBaselineBenchmarks: XCTestCase {
    @MainActor
    func testStudyBaselineBenchmarks() async throws {
        guard let path = ProcessInfo.processInfo.environment["AEXUS_BENCH_REPORT_DIR"] else { throw XCTSkip("Opt-in release benchmark") }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let temp = output.appendingPathComponent("study-fixture", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        var samples: [String: [Double]] = [:]
        let nodes = Self.nodes(1000)
        _ = StudyBoardLayoutEngine.computeLayout(nodes: nodes)
        for _ in 0..<15 {
            let start = DispatchTime.now().uptimeNanoseconds
            let layout = StudyBoardLayoutEngine.computeLayout(nodes: nodes)
            samples["study_layout_1000", default: []].append(Self.ms(start))
            XCTAssertEqual(layout.placements.count, 1000)
            XCTAssertEqual(layout.edges.count, 997)
            XCTAssertTrue(layout.canvasSize.width.isFinite && layout.canvasSize.height.isFinite)
            XCTAssertTrue(layout.placements.allSatisfy { $0.frame.minX.isFinite && $0.frame.minY.isFinite && $0.frame.width > 0 && $0.frame.height > 0 })
        }
        let cards = Self.nodes(150)
        let previousLanguage = L10n.currentLanguage
        L10n.setLanguage(.en)
        defer { L10n.setLanguage(previousLanguage) }
        for iteration in 0..<11 {
            let duration: Double = autoreleasepool {
                var selected = cards.first?.id
                let binding = Binding<UUID?>(get: { selected }, set: { selected = $0 })
                let start = DispatchTime.now().uptimeNanoseconds
                let root = StudyCardBoardView(nodes: cards, selectedNodeId: binding)
                    .frame(width: 900, height: 760).environment(\.colorScheme, .light)
                    .environment(\.locale, Locale(identifier: "en_US_POSIX"))
                let host = NSHostingView(rootView: root)
                host.appearance = NSAppearance(named: .aqua)
                host.frame = NSRect(x: 0, y: 0, width: 900, height: 760)
                host.layoutSubtreeIfNeeded()
                let duration = Self.ms(start)
                XCTAssertEqual(host.bounds.size, NSSize(width: 900, height: 760))
                withExtendedLifetime(host) {}
                return duration
            }
            if iteration > 0 { samples["study_host_creation_layout_150", default: []].append(duration) }
        }
        let pdfURL = temp.appendingPathComponent("fixed.pdf")
        try Self.writePDF(pdfURL)
        XCTAssertEqual(try XCTUnwrap(PDFDocument(url: pdfURL)).pageCount, 32)
        let cache = AexusRenderCache(maxThumbnailBytes: 8 * 1024 * 1024, maxPDFPreviewBytes: 8 * 1024 * 1024, maxSVGBytes: 8 * 1024 * 1024, maxFormulaBytes: 8 * 1024 * 1024)
        defer { cache.removeAll() }
        for _ in 0..<10 {
            cache.invalidate(url: pdfURL)
            let start = DispatchTime.now().uptimeNanoseconds
            let image = cache.pdfThumbnail(for: pdfURL, pageIndex: 17, maxDimension: 360, scale: 2)
            samples["pdf_thumbnail_cache_miss", default: []].append(Self.ms(start))
            XCTAssertGreaterThan(try XCTUnwrap(image).size.width, 0)
        }
        for _ in 0..<30 {
            let start = DispatchTime.now().uptimeNanoseconds
            let image = cache.pdfThumbnail(for: pdfURL, pageIndex: 17, maxDimension: 360, scale: 2)
            samples["pdf_thumbnail_cache_hit", default: []].append(Self.ms(start))
            XCTAssertNotNil(image)
        }
        let contentCache = StudyDocumentContentCache.shared
        let documentID = Self.id(90_001)
        for iteration in 0..<38 {
            if iteration < 8 { await contentCache.invalidate(documentId: documentID) }
            let start = DispatchTime.now().uptimeNanoseconds
            let content = try await contentCache.load(documentId: documentID, fileURL: pdfURL, formatKind: .pdf, fallbackTitle: "Fixed PDF benchmark", sourceURL: nil)
            samples[iteration < 8 ? "pdf_content_cache_miss" : "pdf_content_cache_hit", default: []].append(Self.ms(start))
            guard case .pdf(let document, _) = content else { return XCTFail("Expected PDF content") }
            XCTAssertEqual(document.pageCount, 32)
        }
        await contentCache.invalidate(documentId: documentID)
        let report: [String: Any] = ["schema": 1, "configuration": "release", "fixture": "study-fixed-tree-pdf-v1", "metrics": samples.mapValues(Self.summary), "limitations": ["Cache miss does not purge OS filesystem cache", "Host creation/layout is not sustained frame rate"]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("study.json"))
    }
    private static func ms(_ start: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000 }
    private static func summary(_ values: [Double]) -> [String: Any] {
        let sorted = values.sorted()
        return ["samples_ms": values, "median_ms": sorted[sorted.count / 2], "p99_ms": sorted[min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.99)) - 1)]]
    }
    private static func id(_ index: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012llX", UInt64(index)))! }
    private static func nodes(_ count: Int) -> [StudyTreeNodeInput] {
        let colors = ["#FFD60A", "#34C759", "#007AFF", "#AF52DE", "#FF9500"]
        return (0..<count).map { i in
            StudyTreeNodeInput(id: id(i + 1), parentId: i < 3 ? nil : id((i - 3) / 6 + 1), title: "Evidence Card \(i + 1)", quoteText: "Fixed research excerpt \(i + 1) describing native document layout.", commentText: i % 3 == 0 ? "Deterministic synthesis commentary" : "", pageIndex: i % 32, colorHex: colors[i % 5], tags: i % 5 == 0 ? ["research"] : [], sortOrder: i, isCollapsed: false)
        }
    }
    private static func writePDF(_ url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(url: url as CFURL))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for page in 0..<32 {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(box)
            for item in 0..<128 {
                context.setFillColor(CGColor(gray: CGFloat((page + item) % 8) / 10, alpha: 1))
                context.fill(CGRect(x: 36 + CGFloat(item % 4) * 136, y: 36 + CGFloat(item / 4) * 22, width: 116, height: 10))
            }
            context.endPDFPage()
        }
        context.closePDF()
    }
}
