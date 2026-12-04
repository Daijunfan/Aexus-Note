import XCTest
@testable import AexusCore
@testable import AexusStudy

final class CommercialPolishM10StudyTests: XCTestCase {

    func testStudyHighlightSwatchNormalizationAndWCAGContrast() {
        XCTAssertEqual(StudyDesignTokens.highlightSwatches.count, 8)
        XCTAssertEqual(StudyDesignTokens.normalizedHighlightHex("yellow"), "#FFD60A")
        XCTAssertEqual(StudyDesignTokens.normalizedHighlightHex("34c759"), "#34C759")
        XCTAssertEqual(StudyDesignTokens.normalizedHighlightHex("invalid-color"), "#FFD60A")

        // Bright yellow swatch uses dark foreground ink; deep blue/purple uses crisp white ink
        let yellowFg = NSColor(StudyDesignTokens.contrastingForeground(forHex: "#FFD60A")).usingColorSpace(.sRGB)
        let blueFg = NSColor(StudyDesignTokens.contrastingForeground(forHex: "#007AFF")).usingColorSpace(.sRGB)
        XCTAssertNotNil(yellowFg)
        XCTAssertNotNil(blueFg)
        if let y = yellowFg, let b = blueFg {
            let yLum = 0.2126 * y.redComponent + 0.7152 * y.greenComponent + 0.0722 * y.blueComponent
            let bLum = 0.2126 * b.redComponent + 0.7152 * b.greenComponent + 0.0722 * b.blueComponent
            XCTAssertLessThan(yLum, 0.25)
            XCTAssertGreaterThan(bLum, 0.90)
        }
    }

    func testClozeExpansionAndFSRSIntervalProgression() {
        let source = "{{c1::SQLite WAL}} 配合 {{c2::FTS5 前缀索引::全文引擎}} 实现毫秒级检索。"
        let cards = ClozeParser.expandToFlashcards(
            text: source,
            extraBack: "Aexus 核心存储",
            documentId: UUID(),
            excerptId: UUID(),
            deckName: "架构精读"
        )
        XCTAssertEqual(cards.count, 2)

        let scheduler = FSRSScheduler.standard
        let now = Date()
        var card = cards[0]

        let afterGood = scheduler.schedule(card: card, rating: .good, now: now)
        let afterEasy = scheduler.schedule(card: card, rating: .easy, now: now)
        let afterAgain = scheduler.schedule(card: card, rating: .again, now: now)

        XCTAssertGreaterThan(afterEasy.dueAt, afterGood.dueAt)
        XCTAssertGreaterThan(afterGood.dueAt, afterAgain.dueAt)

        card = afterGood
        let secondGood = scheduler.schedule(card: card, rating: .good, now: afterGood.dueAt)
        XCTAssertGreaterThan(secondGood.stability, afterGood.stability)
    }
}
