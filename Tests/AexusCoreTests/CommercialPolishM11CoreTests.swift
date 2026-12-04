import XCTest
import AppKit
import SwiftUI
@testable import AexusCore

final class CommercialPolishM11CoreTests: XCTestCase {

    // MARK: - 1. AexusDesignSystem Tokens & Light Paper / Dark Aqua Luminance Invariants

    private func relativeLuminance(of nsColor: NSColor, in appearanceName: NSAppearance.Name) -> Double {
        let appearance = NSAppearance(named: appearanceName)!
        var resolvedRGB: (Double, Double, Double) = (0, 0, 0)
        appearance.performAsCurrentDrawingAppearance {
            if let srgb = nsColor.usingColorSpace(.sRGB) {
                resolvedRGB = (
                    Double(srgb.redComponent),
                    Double(srgb.greenComponent),
                    Double(srgb.blueComponent)
                )
            }
        }
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(resolvedRGB.0)
            + 0.7152 * linearize(resolvedRGB.1)
            + 0.0722 * linearize(resolvedRGB.2)
    }

    func testDesignSystemRadiiSpacingAndAdaptiveSurfaceLuminanceHierarchy() {
        XCTAssertEqual(AexusTokens.defaultAccentHex, "#E5A900")

        // Continuous squircle radius ladder must be strictly monotonic
        XCTAssertLessThan(AexusTokens.Radius.xs, AexusTokens.Radius.sm)
        XCTAssertLessThan(AexusTokens.Radius.sm, AexusTokens.Radius.md)
        XCTAssertLessThan(AexusTokens.Radius.md, AexusTokens.Radius.lg)
        XCTAssertLessThan(AexusTokens.Radius.lg, AexusTokens.Radius.xl)
        XCTAssertLessThan(AexusTokens.Radius.xl, AexusTokens.Radius.xxl)

        // Spacing scale must be strictly monotonic
        XCTAssertLessThan(AexusTokens.Space.xxs, AexusTokens.Space.xs)
        XCTAssertLessThan(AexusTokens.Space.xs, AexusTokens.Space.sm)
        XCTAssertLessThan(AexusTokens.Space.sm, AexusTokens.Space.md)
        XCTAssertLessThan(AexusTokens.Space.md, AexusTokens.Space.lg)
        XCTAssertLessThan(AexusTokens.Space.lg, AexusTokens.Space.xl)

        // Verify Light Paper (.aqua) vs Dark Aqua (.darkAqua) tonal luminance separation
        let surfaces: [(String, Color)] = [
            ("canvasPaper", AexusTokens.canvasPaper),
            ("warmCanvasBackdrop", AexusTokens.warmCanvasBackdrop),
            ("sidebarSurface", AexusTokens.sidebarSurface),
            ("railSurface", AexusTokens.railSurface),
            ("elevatedCard", AexusTokens.elevatedCard),
            ("subtleControlFill", AexusTokens.subtleControlFill)
        ]

        for (name, color) in surfaces {
            let ns = NSColor(color)
            let lightLum = relativeLuminance(of: ns, in: .aqua)
            let darkLum = relativeLuminance(of: ns, in: .darkAqua)
            XCTAssertGreaterThan(lightLum, 0.84, "\(name) in Light Paper should remain luminous (>0.84), got \(lightLum)")
            XCTAssertLessThan(darkLum, 0.04, "\(name) in Dark Aqua should remain deep dark (<0.04), got \(darkLum)")
        }

        // Paper > Sidebar > Rail subtle tonal depth in Light Paper
        let paperLight = relativeLuminance(of: NSColor(AexusTokens.canvasPaper), in: .aqua)
        let sidebarLight = relativeLuminance(of: NSColor(AexusTokens.sidebarSurface), in: .aqua)
        let railLight = relativeLuminance(of: NSColor(AexusTokens.railSurface), in: .aqua)
        XCTAssertGreaterThan(paperLight, sidebarLight)
        XCTAssertGreaterThan(sidebarLight, railLight)
    }

    // MARK: - 2. Omni-Search FTS5 + CJK Substring Speed, Highlighting & Locked Privacy

    func testFTS5AndCJKSearchLatencyHighlightingAndFilterIntersections() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("M11CoreSearch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("search_bench.sqlite"))
        let attStore = AttachmentStore(baseURL: tempDir)
        let repo = NoteRepository(database: db, attachmentStore: attStore)
        let engine = SearchEngine(repository: repo, database: db)

        let folderA = try repo.createFolder(name: "Architecture", icon: "cpu.fill", colorHex: "#007AFF")
        let folderB = try repo.createFolder(name: "Research", icon: "book.closed.fill", colorHex: "#AF52DE")

        // Seed 160 diverse notes (ASCII FTS5 + CJK + Math + Checklist + Locked)
        for i in 0..<160 {
            let isResearch = (i % 2 == 0)
            let paragraphs: [RichParagraph] = [
                RichParagraph(style: .title, runs: [TextRun(text: "System Module \(i) 分布式共识引擎")]),
                RichParagraph(
                    style: i % 3 == 0 ? .checklist : .body,
                    runs: [
                        TextRun(text: "Benchmark latency target \(i)ms with Raft quorum and SQLite WAL. "),
                        TextRun(text: "#perf", tagName: "perf")
                    ],
                    isChecked: i % 6 == 0
                )
            ]
            var doc = NoteDocument(segments: [.richText(id: UUID(), paragraphs: paragraphs)])
            if i % 5 == 0 {
                doc.segments.append(.latex(id: UUID(), expression: "E = mc^2 + \\alpha_{\(i)}"))
            }
            let note = Note(
                folderId: isResearch ? folderB.id : folderA.id,
                title: "System Module \(i) 分布式共识引擎",
                document: doc,
                isPinned: i < 5,
                isLocked: i == 7
            )
            _ = try repo.saveNote(note)
        }

        // 1. Measure ASCII FTS5 prefix search speed
        let t0 = CFAbsoluteTimeGetCurrent()
        let asciiHits = try engine.search(query: "quorum Engine*", limit: 50)
        let asciiMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        // Note: "Engine*" vs "引擎": test pure ASCII prefix "quorum Module"
        let fastHits = try engine.search(query: "quorum Module", limit: 50)
        let totalElapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

        XCTAssertLessThan(asciiMs, 80.0, "FTS5 search should stay snappy")
        XCTAssertLessThan(totalElapsedMs, 150.0)
        XCTAssertEqual(fastHits.count, 50)
        XCTAssertTrue(fastHits.first?.highlightedSnippet.contains("<mark>") == true)
        _ = asciiHits

        // 2. Locked note #7 must NEVER leak through text search even when its title matches
        let module7Hits = try engine.search(query: "Module 7", limit: 20)
        XCTAssertFalse(module7Hits.contains(where: { $0.note.isLocked }))

        // 3. CJK + Compound filter (.math + .checklists + folder scope)
        let filteredHits = try engine.search(
            query: "分布式共识",
            filters: [.math, .checklists, .tag("perf")],
            folderId: folderB.id,
            limit: 50
        )
        XCTAssertFalse(filteredHits.isEmpty)
        for hit in filteredHits {
            XCTAssertEqual(hit.note.folderId, folderB.id)
            XCTAssertTrue(hit.note.hasMath)
            XCTAssertTrue(hit.note.hasChecklist)
            XCTAssertFalse(hit.note.isLocked)
        }
    }

    // MARK: - 3. Draw.io Compiler Direction Codable & Template Metadata Completeness

    func testDrawioFlowDirectionFlexibleDecodingAndTemplateIntegrity() throws {
        let lrVariants = [#" "LR" "#, #" "lr" "#, #" "leftToRight" "#]
        for raw in lrVariants {
            let decoded = try JSONDecoder().decode(DrawioFlowDirection.self, from: Data(raw.utf8))
            XCTAssertEqual(decoded, .leftToRight)
        }

        let tbVariants = [#" "TB" "#, #" "tb" "#, #" "topToBottom" "#]
        for raw in tbVariants {
            let decoded = try JSONDecoder().decode(DrawioFlowDirection.self, from: Data(raw.utf8))
            XCTAssertEqual(decoded, .topToBottom)
        }

        XCTAssertThrowsError(try JSONDecoder().decode(DrawioFlowDirection.self, from: Data(#""DIAGONAL""#.utf8)))

        for template in DrawioBuiltInTemplate.allCases {
            XCTAssertFalse(template.title.isEmpty)
            XCTAssertFalse(template.subtitle.isEmpty)
            XCTAssertFalse(template.icon.isEmpty)
            XCTAssertTrue(template.accentHex.hasPrefix("#") && template.accentHex.count == 7)
        }
    }

    // MARK: - 4. AexusLRUCache Concurrent Thread-Safety, Cost Eviction & AexusPerfMetrics Ring Buffer

    func testLRUCacheEvictionConcurrencyAndPerfMetricsPercentiles() {
        let cache = AexusLRUCache<String, String>(maxCount: 4, maxCostBytes: 2048)
        cache.insert("A", forKey: "k1", costBytes: 600)
        cache.insert("B", forKey: "k2", costBytes: 600)
        cache.insert("C", forKey: "k3", costBytes: 600)

        // Promote k1 to MRU so k2 becomes LRU
        XCTAssertEqual(cache.value(forKey: "k1"), "A")

        // Inserting k4 (600B) pushes total over 2048B -> must evict k2 (LRU), keeping k1, k3, k4
        cache.insert("D", forKey: "k4", costBytes: 600)
        XCTAssertNil(cache.value(forKey: "k2"))
        XCTAssertEqual(cache.value(forKey: "k1"), "A")
        XCTAssertEqual(cache.value(forKey: "k3"), "C")
        XCTAssertEqual(cache.value(forKey: "k4"), "D")

        let statsAfterEvict = cache.stats()
        XCTAssertLessThanOrEqual(statsAfterEvict.totalCostBytes, 2048)
        XCTAssertGreaterThanOrEqual(statsAfterEvict.evictions, 1)
        XCTAssertGreaterThan(statsAfterEvict.hitRate, 0.5)

        // Multi-threaded 500-iteration read/write/trim stress test
        let concurrentCache = AexusLRUCache<Int, Int>(maxCount: 32, maxCostBytes: 4096)
        DispatchQueue.concurrentPerform(iterations: 500) { idx in
            let key = idx % 48
            _ = concurrentCache.getOrInsert(forKey: key, costEstimator: { _ in 128 }) {
                key * 10
            }
            if idx % 97 == 0 {
                concurrentCache.trim(toFraction: 0.5)
            }
        }
        let finalStats = concurrentCache.stats()
        XCTAssertLessThanOrEqual(finalStats.count, 32)
        XCTAssertLessThanOrEqual(finalStats.totalCostBytes, 4096)

        // AexusPerfMetrics ring-buffer wraparound (>128 samples) and NaN resilience
        let metrics = AexusPerfMetrics()
        for sample in 1...200 {
            metrics.record(.ftsSearch, durationMs: Double(sample) * 0.02)
        }
        metrics.record(.ftsSearch, durationMs: .nan)
        let snap = metrics.snapshot(for: .ftsSearch)
        XCTAssertEqual(snap.sampleCount, 128)
        XCTAssertEqual(snap.totalCount, 201)
        XCTAssertTrue(snap.p50Ms.isFinite && snap.p95Ms.isFinite && snap.maxMs.isFinite)
        XCTAssertLessThanOrEqual(snap.p50Ms, snap.p95Ms)
        XCTAssertLessThanOrEqual(snap.p95Ms, snap.maxMs)
    }

    // MARK: - 5. Onboarding Showcase Seeder Idempotency & Live Math Notes Verification

    func testSampleDataSeederShowcaseWorkspaceIdempotencyAndSmartFolderCoverage() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("M11Seeder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("seeder.sqlite"))
        let att = AttachmentStore(baseURL: tempDir)
        let repo = NoteRepository(database: db, attachmentStore: att)

        let firstWelcomeId = try SampleDataSeeder.seedShowcaseWorkspaceIfNeeded(repository: repo)
        let secondWelcomeId = try SampleDataSeeder.seedShowcaseWorkspaceIfNeeded(repository: repo)
        XCTAssertEqual(firstWelcomeId, secondWelcomeId, "Repeated onboarding showcase seed must be strictly idempotent")

        let secondAutoSeed = try SampleDataSeeder.seedIfNeeded(repository: repo)
        XCTAssertFalse(secondAutoSeed, "seedIfNeeded must return false once showcase notes exist")

        let notes = try repo.fetchAllNotes(includeDeleted: false)
        XCTAssertEqual(notes.count, 5, "Commercial showcase workspace should provision 5 curated notes")

        let smartFolders = try repo.fetchAllSmartFolders()
        let smartNames = Set(smartFolders.map(\.name))
        XCTAssertTrue(smartNames.contains("Open Checklists"))
        XCTAssertTrue(smartNames.contains("Work & Engineering"))
    }
}
