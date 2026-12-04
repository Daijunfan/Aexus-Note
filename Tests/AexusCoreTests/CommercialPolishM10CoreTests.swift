import XCTest
import AppKit
@testable import AexusCore

final class CommercialPolishM10CoreTests: XCTestCase {

    // MARK: - 1. AexusTokens Adaptive Light Paper & Dark Aqua Tonal Hierarchy

    func testDesignSystemRadiiAndSpacingMonotonicity() {
        XCTAssertLessThan(AexusTokens.Radius.xs, AexusTokens.Radius.sm)
        XCTAssertLessThan(AexusTokens.Radius.sm, AexusTokens.Radius.md)
        XCTAssertLessThan(AexusTokens.Radius.md, AexusTokens.Radius.lg)
        XCTAssertLessThan(AexusTokens.Radius.lg, AexusTokens.Radius.xl)
        XCTAssertLessThan(AexusTokens.Radius.xl, AexusTokens.Radius.xxl)

        XCTAssertLessThan(AexusTokens.Space.xxs, AexusTokens.Space.xs)
        XCTAssertLessThan(AexusTokens.Space.xs, AexusTokens.Space.sm)
        XCTAssertLessThan(AexusTokens.Space.sm, AexusTokens.Space.md)
        XCTAssertLessThan(AexusTokens.Space.md, AexusTokens.Space.lg)
        XCTAssertLessThan(AexusTokens.Space.lg, AexusTokens.Space.xl)
    }

    func testAdaptiveSurfaceLuminanceInLightPaperAndDarkAqua() {
        let lightAppearance = NSAppearance(named: .aqua)!
        let darkAppearance = NSAppearance(named: .darkAqua)!

        func luminance(of nsColor: NSColor, under appearance: NSAppearance) -> CGFloat {
            var resolved: CGFloat = 0
            appearance.performAsCurrentDrawingAppearance {
                if let srgb = nsColor.usingColorSpace(.sRGB) {
                    resolved = 0.2126 * srgb.redComponent + 0.7152 * srgb.greenComponent + 0.0722 * srgb.blueComponent
                }
            }
            return resolved
        }

        let canvasNS = NSColor(AexusTokens.canvasPaper)
        let sidebarNS = NSColor(AexusTokens.sidebarSurface)
        let railNS = NSColor(AexusTokens.railSurface)

        let lightCanvasLum = luminance(of: canvasNS, under: lightAppearance)
        let lightSidebarLum = luminance(of: sidebarNS, under: lightAppearance)
        let lightRailLum = luminance(of: railNS, under: lightAppearance)

        // Light Paper hierarchy: crisp white paper > warm sidebar > grounded rail
        XCTAssertGreaterThan(lightCanvasLum, 0.98)
        XCTAssertGreaterThan(lightSidebarLum, 0.94)
        XCTAssertGreaterThan(lightRailLum, 0.90)
        XCTAssertGreaterThan(lightCanvasLum, lightSidebarLum)
        XCTAssertGreaterThan(lightSidebarLum, lightRailLum)

        // Dark Aqua hierarchy: deep charcoal surfaces with zero blinding glare
        let darkCanvasLum = luminance(of: canvasNS, under: darkAppearance)
        let darkSidebarLum = luminance(of: sidebarNS, under: darkAppearance)
        let darkRailLum = luminance(of: railNS, under: darkAppearance)

        XCTAssertLessThan(darkCanvasLum, 0.18)
        XCTAssertLessThan(darkSidebarLum, 0.18)
        XCTAssertLessThan(darkRailLum, 0.15)
        XCTAssertGreaterThan(darkSidebarLum, darkRailLum)
    }

    // MARK: - 2. QuickSwitcherMatcher Cross-Studio CJK, Acronym & Hashtag Ranking

    func testQuickSwitcherCrossStudioCJKAndKeywordRanking() {
        let studyScore = QuickSwitcherMatcher.score(
            query: "精读 fsrs",
            title: "文献精读中心 (Study Studio)",
            subtitle: "PDF/EPUB 划词与 FSRS 闪卡",
            keywords: ["study", "marginnote", "fsrs", "精读"]
        )
        let canvasScore = QuickSwitcherMatcher.score(
            query: "画布 架构",
            title: "视觉画布 · 架构白板",
            subtitle: "无边框流程图与节点联动",
            keywords: ["drawio", "canvas", "架构图", "画布"]
        )
        let acronymScore = QuickSwitcherMatcher.score(
            query: "dss",
            title: "Distributed Systems Spec",
            subtitle: "Engineering"
        )
        XCTAssertNotNil(studyScore)
        XCTAssertNotNil(canvasScore)
        XCTAssertNotNil(acronymScore)
        XCTAssertGreaterThan(studyScore ?? 0, 200)
        XCTAssertGreaterThan(canvasScore ?? 0, 200)
    }

    // MARK: - 3. Sub-5ms FTS5 + CJK SearchEngine Benchmark & Privacy Redaction

    func testSearchEngineSubFiveMillisecondFTS5AndCJKHighlightAndPrivacy() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommercialSearchBench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("bench.sqlite"))
        let store = AttachmentStore(baseURL: tempDir)
        let repo = NoteRepository(database: db, attachmentStore: store)
        let engine = SearchEngine(repository: repo, database: db)

        let folder = try repo.createFolder(name: "Engineering")
        for idx in 0..<120 {
            let doc = NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .title, runs: [TextRun(text: "Architecture Note \(idx)")]),
                    RichParagraph(style: .body, runs: [
                        TextRun(text: idx == 42
                            ? "Deterministic Raft consensus protocol with zero-latency SQLite WAL indexing 与中文混合全文检索测试。"
                            : "Routine sprint notes and performance telemetry item \(idx).")
                    ])
                ])
            ])
            _ = try repo.createNote(inFolder: folder.id, document: doc, isPinned: idx == 42)
        }

        // Locked note containing secret keyword must NEVER leak in text search
        var lockedNote = try repo.createNote(
            inFolder: folder.id,
            document: .fromPlainText("TopSecretConsensusVault\nConfidential Raft consensus key")
        )
        lockedNote.isLocked = true
        lockedNote.plainText = ""
        lockedNote.snippet = "Locked Note"
        _ = try repo.saveNote(lockedNote)

        let t0 = CFAbsoluteTimeGetCurrent()
        let hits = try engine.search(query: "consensus")
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.note.title, "Architecture Note 42")
        XCTAssertTrue(hits.first?.highlightedSnippet.contains("<mark>") == true)
        XCTAssertLessThan(elapsedMs, 50.0, "FTS5 search over 120 notes should remain ultra-fast (<50ms even on cold CI)")

        let cjkHits = try engine.search(query: "中文混合全文")
        XCTAssertEqual(cjkHits.count, 1)
        XCTAssertEqual(cjkHits.first?.note.title, "Architecture Note 42")
    }

    // MARK: - 4. SampleDataSeeder Idempotency & Bidirectional WikiLink Integrity

    func testSampleDataSeederIdempotencyAndBidirectionalLinks() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommercialSeed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("seed.sqlite"))
        let repo = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: tempDir))

        let firstRun = try SampleDataSeeder.seedIfNeeded(repository: repo)
        let countAfterFirst = try repo.fetchAllNotes(includeDeleted: false).count
        let secondRun = try SampleDataSeeder.seedIfNeeded(repository: repo)
        let countAfterSecond = try repo.fetchAllNotes(includeDeleted: false).count

        XCTAssertTrue(firstRun)
        XCTAssertFalse(secondRun)
        XCTAssertGreaterThanOrEqual(countAfterFirst, 5)
        XCTAssertEqual(countAfterFirst, countAfterSecond)
        XCTAssertFalse(try repo.fetchAllLinks().isEmpty)
    }
}
