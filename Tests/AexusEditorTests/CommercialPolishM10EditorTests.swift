import XCTest
import AppKit
import AexusCore
@testable import AexusEditor

final class CommercialPolishM10EditorTests: XCTestCase {

    func testSlashCommandFuzzyFilteringCoversMathDrawioDatabaseAndTodo() {
        let allItems = SlashCommandItem.matching(query: "")
        XCTAssertGreaterThanOrEqual(allItems.count, 15)

        let drawioHits = SlashCommandItem.matching(query: "drawio")
        XCTAssertTrue(drawioHits.contains { $0.id == "drawio" })

        let latexHits = SlashCommandItem.matching(query: "math")
        XCTAssertTrue(latexHits.contains { $0.id == "latex" })

        let todoHits = SlashCommandItem.matching(query: "todo")
        XCTAssertTrue(todoHits.contains { $0.id == "todo" || $0.id == "checklist" })
    }

    func testRichNoteConverterPreservesMathResultsAndCJKTypography() {
        let settings = AppSettings(defaultFontSize: 16)
        let p1 = RichParagraph(
            style: .body,
            runs: [TextRun(text: "预算合计 = 2400 + 650 =", mathResult: "3050")]
        )
        let p2 = RichParagraph(
            style: .checklist,
            runs: [TextRun(text: "打磨 Apple Sequoia 毛玻璃与弹簧动效")],
            isChecked: false
        )

        let attr = RichNoteConverter.toAttributedString(from: [p1, p2], settings: settings)
        let restored = RichNoteConverter.toParagraphs(from: attr)

        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored[0].runs.first?.mathResult, "3050")
        XCTAssertEqual(restored[1].style, .checklist)
        XCTAssertTrue(restored[1].plainText.contains("毛玻璃"))
    }
}
