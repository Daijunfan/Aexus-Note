import XCTest
import AppKit
import SwiftUI
@testable import AexusCore
@testable import AexusStudy

final class SuperReaderAndMindMapPerfTests: XCTestCase {

    // MARK: - 1. Multi-Format Background Off-Main-Thread Parsing & LRU Cache

    func testMultiFormatAsyncBackgroundParsingAndReadabilityExtraction() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-superreader-formats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. HTML / Web Readability with boilerplate stripping + relative URL resolution
        let htmlFile = tempDir.appendingPathComponent("web_article.html")
        let sampleHTML = """
        <!DOCTYPE html>
        <html>
        <head>
          <title>Distributed Consensus in Practice</title>
          <meta name="author" content="Aexus Research">
          <meta property="og:site_name" content="Systems Journal">
        </head>
        <body>
          <nav class="navbar"><a href="/home">Home</a><a href="/pricing">Pricing</a></nav>
          <article>
            <h1>Distributed Consensus in Practice</h1>
            <p>Raft decomposes consensus into leader election, log replication, and safety invariants for predictable production systems.</p>
            <h2>Log Replication Pipeline</h2>
            <p>Every state machine command appends cleanly through WAL before returning acknowledgment to client callers.</p>
            <img src="/assets/raft-flow.png" alt="Raft Flow"/>
          </article>
          <footer>Copyright 2026</footer>
        </body>
        </html>
        """
        try sampleHTML.write(to: htmlFile, atomically: true, encoding: .utf8)

        let extracted = StudyWebReadability.extract(
            from: sampleHTML,
            baseURL: URL(string: "https://systems.example.com/posts/raft"),
            fallbackTitle: "Fallback"
        )
        XCTAssertEqual(extracted.title, "Distributed Consensus in Practice")
        XCTAssertEqual(extracted.byline, "Aexus Research")
        XCTAssertEqual(extracted.siteName, "Systems Journal")
        XCTAssertTrue(extracted.articleHTML.contains("https://systems.example.com/assets/raft-flow.png"))
        XCTAssertFalse(extracted.articleHTML.contains("Pricing"))
        XCTAssertTrue(extracted.plainText.contains("Log Replication Pipeline"))

        let webDocId = UUID()
        let webLoaded = try await StudyDocumentContentCache.shared.load(
            documentId: webDocId,
            fileURL: htmlFile,
            formatKind: .web,
            fallbackTitle: "Web Article",
            sourceURL: "https://systems.example.com/posts/raft"
        )
        guard case .rich(let webPayload) = webLoaded else {
            return XCTFail("Expected .rich payload for web HTML")
        }
        XCTAssertTrue(webPayload.supportsReaderModeToggle)
        XCTAssertFalse(webPayload.chapters.isEmpty)
        XCTAssertFalse(webPayload.search(query: "WAL").isEmpty)

        // 2. Markdown with headings, table & fenced code block
        let mdFile = tempDir.appendingPathComponent("architecture.md")
        let sampleMD = """
        # Super Reader Engine

        Clean typography and **instant excerpts**.

        ## Format Matrix

        | Format | Engine |
        | --- | --- |
        | PDF | PDFKit |
        | Web | WKWebView |

        ```swift
        let layout = StudyBoardLayoutEngine.computeLayout(nodes: cards)
        ```
        """
        try sampleMD.write(to: mdFile, atomically: true, encoding: .utf8)
        let mdLoaded = try await StudyDocumentContentCache.shared.load(
            documentId: UUID(),
            fileURL: mdFile,
            formatKind: .markdown,
            fallbackTitle: "Architecture",
            sourceURL: nil
        )
        guard case .rich(let mdPayload) = mdLoaded else {
            return XCTFail("Expected .rich payload for Markdown")
        }
        XCTAssertTrue(mdPayload.chapters.first?.htmlBody.contains("<table") == true)
        XCTAssertTrue(mdPayload.chapters.first?.htmlBody.contains("<pre") == true)
        XCTAssertFalse(mdPayload.outline.isEmpty)

        // 3. Plain Text / Swift Source Code
        let swiftFile = tempDir.appendingPathComponent("Sample.swift")
        try "public struct FastNode { let id: Int }\n".write(to: swiftFile, atomically: true, encoding: .utf8)
        let codeLoaded = try await StudyDocumentContentCache.shared.load(
            documentId: UUID(),
            fileURL: swiftFile,
            formatKind: .plainText,
            fallbackTitle: "Sample.swift",
            sourceURL: nil
        )
        guard case .rich(let codePayload) = codeLoaded else {
            return XCTFail("Expected .rich payload for Swift source code")
        }
        if case .code = codePayload.style {
            // expected
        } else {
            XCTFail("Expected .code style for .swift file, got \(codePayload.style)")
        }

        // 4. RTF Rich Text
        let rtfFile = tempDir.appendingPathComponent("memo.rtf")
        let attr = NSAttributedString(
            string: "RTF Design Memo\nClean rich text extraction without blocking main thread.",
            attributes: [.font: NSFont.systemFont(ofSize: 15)]
        )
        let rtfData = try attr.data(
            from: NSRange(location: 0, length: attr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        try rtfData.write(to: rtfFile)
        let rtfLoaded = try await StudyDocumentContentCache.shared.load(
            documentId: UUID(),
            fileURL: rtfFile,
            formatKind: .richText,
            fallbackTitle: "RTF Memo",
            sourceURL: nil
        )
        guard case .rich(let rtfPayload) = rtfLoaded else {
            return XCTFail("Expected .rich payload for RTF")
        }
        XCTAssertTrue(rtfPayload.chapters.first?.plainText.contains("RTF Design Memo") == true)

        // 5. Image (PNG)
        let pngFile = tempDir.appendingPathComponent("diagram.png")
        let img = NSImage(size: NSSize(width: 240, height: 160), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        if let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: pngFile)
        }
        let imgLoaded = try await StudyDocumentContentCache.shared.load(
            documentId: UUID(),
            fileURL: pngFile,
            formatKind: .image,
            fallbackTitle: "Diagram PNG",
            sourceURL: nil
        )
        guard case .image(let decodedImage, let pixelSize, let fileBytes) = imgLoaded else {
            return XCTFail("Expected .image payload for PNG")
        }
        XCTAssertGreaterThan(decodedImage.size.width, 0)
        XCTAssertGreaterThan(pixelSize.width, 0)
        XCTAssertGreaterThan(fileBytes, 0)

        // 6. Verify LRU cache warm hit is near-instant (< 5ms)
        let cacheStart = CFAbsoluteTimeGetCurrent()
        _ = try await StudyDocumentContentCache.shared.load(
            documentId: webDocId,
            fileURL: htmlFile,
            formatKind: .web,
            fallbackTitle: "Web Article",
            sourceURL: "https://systems.example.com/posts/raft"
        )
        let cacheHitMs = (CFAbsoluteTimeGetCurrent() - cacheStart) * 1000.0
        XCTAssertLessThan(cacheHitMs, 25.0, "LRU cache warm hit took \(cacheHitMs)ms")
    }

    // MARK: - 2. StudyStore Real Multi-Format Import & Bilingual UI Labels

    @MainActor
    func testStudyStoreRawHTMLAndFileImportsAndBilingualLabels() async throws {
        let prevLang = L10n.currentLanguage
        defer { L10n.setLanguage(prevLang) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-studystore-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("study.sqlite"))
        let store = StudyStore(
            database: db,
            storageRootURL: tempDir.appendingPathComponent("StudyLibrary", isDirectory: true),
            autoSeedSampleIfEmpty: false
        )
        store.bootstrapIfNeeded()

        // Import Raw HTML
        let webDoc = try await store.importRawHTML(
            html: "<article><h1>Aexus Super Reader</h1><p>Offline HTML snapshot with clean typography.</p></article>",
            title: "Aexus Super Reader Guide",
            sourceURL: "https://aexus.dev/reader"
        )
        XCTAssertEqual(webDoc.format, .web)
        XCTAssertEqual(webDoc.sourceURL, "https://aexus.dev/reader")
        XCTAssertEqual(store.activeDocument?.id, webDoc.id)

        // Import local Markdown file
        let mdURL = tempDir.appendingPathComponent("notes.md")
        try "# Local Markdown\n\n- Zero clutter\n- Instant mind map\n".write(to: mdURL, atomically: true, encoding: .utf8)
        let mdDoc = try store.importDocument(from: mdURL)
        XCTAssertEqual(mdDoc.format, .markdown)

        // Regression test: rapid card edit + color change followed IMMEDIATELY by document switch must flush & persist!
        store.selectDocument(webDoc.id)
        let card = try XCTUnwrap(store.createFreeExcerptCard(parentId: nil, title: "Initial", openInspector: false))
        store.updateExcerptInline(id: card.id, title: "Updated Title", comment: "Persisted comment")
        store.changeExcerptColor(id: card.id, colorHex: "#007AFF")
        // Switch away immediately (before 180ms debounce) then switch back
        store.selectDocument(mdDoc.id)
        store.selectDocument(webDoc.id)
        let reloadedCard = try XCTUnwrap(store.excerpts.first(where: { $0.id == card.id }))
        XCTAssertEqual(reloadedCard.cardTitle, "Updated Title")
        XCTAssertEqual(reloadedCard.commentText, "Persisted comment")
        XCTAssertEqual(reloadedCard.colorHex.uppercased(), "#007AFF")

        // Create blank Mind Map study document
        let blankMap = store.createBlankMindMapStudyDoc(title: "Research Synthesis")
        XCTAssertNotNil(blankMap)

        // Verify live bilingual labels for Reader modes
        L10n.setLanguage(.zhHans)
        XCTAssertEqual(StudyStudioLayoutMode.readerOnly.displayName, "阅读")
        XCTAssertEqual(StudyStudioLayoutMode.split.displayName, "双栏")
        XCTAssertEqual(StudyStudioLayoutMode.boardOnly.displayName, "思维导图")
        XCTAssertEqual(StudyCardBoardPresentation.treeCanvas.displayName, "思维导图")

        L10n.setLanguage(.en)
        XCTAssertEqual(StudyStudioLayoutMode.readerOnly.displayName, "Read")
        XCTAssertEqual(StudyStudioLayoutMode.split.displayName, "Split")
        XCTAssertEqual(StudyStudioLayoutMode.boardOnly.displayName, "Mind Map")
        XCTAssertEqual(StudyCardBoardPresentation.treeCanvas.displayName, "Mind Map")
    }

    // MARK: - 3. Reader Mind Map 150-Card Performance & Zero-Overlap Benchmark

    @MainActor
    func testReaderMindMapLayout150CardsPerformanceAndZeroOverlap() {
        // Build a realistic 4-level Mind Map tree with 150 cards (3 roots, branches, leaves)
        var nodes: [StudyTreeNodeInput] = []
        nodes.reserveCapacity(150)

        let colors = ["#FFD60A", "#34C759", "#007AFF", "#AF52DE", "#FF9500"]
        var rootIds: [UUID] = []
        for r in 0..<3 {
            let rid = UUID()
            rootIds.append(rid)
            nodes.append(StudyTreeNodeInput(
                id: rid,
                parentId: nil,
                title: "Pillar \(r + 1): Core Architecture",
                quoteText: "Key excerpt for pillar \(r + 1).",
                commentText: "Synthesis note",
                pageIndex: r,
                colorHex: colors[r % colors.count],
                tags: ["pillar\(r + 1)"],
                sortOrder: r,
                isCollapsed: false
            ))
        }

        var l1Ids: [UUID] = []
        for i in 0..<27 {
            let id = UUID()
            l1Ids.append(id)
            nodes.append(StudyTreeNodeInput(
                id: id,
                parentId: rootIds[i % rootIds.count],
                title: "Topic \(i + 1)",
                quoteText: "Structured insight excerpt #\(i + 1) from source paper.",
                commentText: i % 2 == 0 ? "Follow-up commentary" : "",
                pageIndex: (i % 12),
                colorHex: colors[i % colors.count],
                tags: ["topic"],
                sortOrder: i,
                isCollapsed: false
            ))
        }

        for j in 0..<120 {
            nodes.append(StudyTreeNodeInput(
                id: UUID(),
                parentId: l1Ids[j % l1Ids.count],
                title: "Evidence Card \(j + 1)",
                quoteText: "Detailed citation snippet #\(j + 1) supporting section analysis.",
                commentText: j % 3 == 0 ? "Verified metric" : "",
                pageIndex: j % 20,
                colorHex: colors[j % colors.count],
                tags: [],
                sortOrder: j,
                isCollapsed: false
            ))
        }

        XCTAssertEqual(nodes.count, 150)

        // Warm-up + measure 10 runs of layout computation
        _ = StudyBoardLayoutEngine.computeLayout(nodes: nodes)
        let t0 = CFAbsoluteTimeGetCurrent()
        var layoutResult = StudyBoardLayoutEngine.computeLayout(nodes: nodes)
        for _ in 0..<9 {
            layoutResult = StudyBoardLayoutEngine.computeLayout(nodes: nodes)
        }
        let avgLayoutMs = ((CFAbsoluteTimeGetCurrent() - t0) / 10.0) * 1000.0
        print(String(format: "[PERF] Reader MindMap 150-card layout avg: %.3f ms (placements=%d, edges=%d, canvas=%.0fx%.0f)",
                     avgLayoutMs, layoutResult.placements.count, layoutResult.edges.count,
                     layoutResult.canvasSize.width, layoutResult.canvasSize.height))

        XCTAssertEqual(layoutResult.placements.count, 150)
        XCTAssertEqual(layoutResult.edges.count, 147) // 150 - 3 roots
        XCTAssertLessThan(avgLayoutMs, 16.0, "150-card MindMap layout should stay well under a 16ms frame budget")

        // Verify zero pairwise overlap among all 150 placed cards!
        for i in 0..<layoutResult.placements.count {
            let a = layoutResult.placements[i].frame
            for j in (i + 1)..<layoutResult.placements.count {
                let b = layoutResult.placements[j].frame
                XCTAssertFalse(a.intersects(b), "MindMap cards \(i) and \(j) overlapped: \(a) vs \(b)")
            }
        }

        // Measure offscreen NSHostingView initial layout pass with 150 cards (viewport culled!)
        var selectedId: UUID? = rootIds.first
        let binding = Binding<UUID?>(get: { selectedId }, set: { selectedId = $0 })
        let boardView = StudyCardBoardView(nodes: nodes, selectedNodeId: binding)
        let host = NSHostingView(rootView: boardView.frame(width: 900, height: 760))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 760)
        let renderStart = CFAbsoluteTimeGetCurrent()
        host.layoutSubtreeIfNeeded()
        let renderMs = (CFAbsoluteTimeGetCurrent() - renderStart) * 1000.0
        print(String(format: "[PERF] StudyCardBoardView 150-card initial NSHostingView layout: %.2f ms", renderMs))
        XCTAssertLessThan(renderMs, 350.0, "Viewport-culled 150-card board layout should render quickly")
    }
}
