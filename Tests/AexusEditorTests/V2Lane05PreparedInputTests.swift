import XCTest
import Foundation
import AppKit
import AexusCore
@testable import AexusEditor

@MainActor
final class V2Lane05PreparedInputTests: XCTestCase {
    private func storage(_ text: String, style: ParagraphStyle = .body) -> NSTextStorage {
        let attributes = RichNoteConverter.baseAttributes(
            for: style,
            paragraphId: UUID(uuidString: "00000000-0000-0000-0000-000000000031")!
        )
        let storage = NSTextStorage(string: text, attributes: attributes)
        storage.addAttribute(.aexusRunIsItalic, value: true, range: NSRange(location: 0, length: storage.length))
        return storage
    }

    func testPreparingInlineMarkupDoesNotMutateStorage() throws {
        let markdown = storage("lead **bold**")
        let markdownBefore = NSAttributedString(attributedString: markdown)
        let markdownMatch = try XCTUnwrap(MarkdownSmartInput.prepareInlineMarkdown(
            in: markdown, paragraphRange: NSRange(location: 0, length: markdown.length),
            caretLocation: markdown.length
        ))
        XCTAssertEqual(markdownMatch.range, NSRange(location: 5, length: 8))
        XCTAssertEqual(markdownMatch.innerText, "bold")
        XCTAssertTrue(markdown.isEqual(to: markdownBefore))

        let latex = storage("lead $x^2$")
        let latexBefore = NSAttributedString(attributedString: latex)
        let latexMatch = try XCTUnwrap(MarkdownSmartInput.prepareInlineLaTeX(
            in: latex, paragraphRange: NSRange(location: 0, length: latex.length),
            caretLocation: latex.length
        ))
        XCTAssertEqual(latexMatch.range, NSRange(location: 5, length: 5))
        XCTAssertEqual(latexMatch.expression, "x^2")
        XCTAssertTrue(latex.isEqual(to: latexBefore))
        XCTAssertNil(latex.attribute(.attachment, at: latexMatch.range.location, effectiveRange: nil))

        for (text, style) in [("ordinary =", ParagraphStyle.body), ("**bold**", .monostyled)] {
            let unmatched = storage(text, style: style)
            let before = NSAttributedString(attributedString: unmatched)
            XCTAssertNil(MarkdownSmartInput.prepareInlineMarkdown(
                in: unmatched, paragraphRange: NSRange(location: 0, length: unmatched.length),
                caretLocation: unmatched.length
            ))
            XCTAssertTrue(unmatched.isEqual(to: before))
        }
        let code = storage("$x^2$", style: .monostyled)
        let codeBefore = NSAttributedString(attributedString: code)
        XCTAssertNil(MarkdownSmartInput.prepareInlineLaTeX(
            in: code, paragraphRange: NSRange(location: 0, length: code.length),
            caretLocation: code.length
        ))
        XCTAssertTrue(code.isEqual(to: codeBefore))
    }

    func testUnmatchedMarkdownDelimiterContinuesToMathNotes() throws {
        var settings = AppSettings()
        settings.enableMarkdownShortcuts = true
        settings.enableMathNotes = true
        let view = AppleNotesTextView.makeTextKit1TextView()
        view.isEditable = true
        // A forwarding delegate would evaluate math independently and mask a broken insertText fallthrough.
        view.delegate = nil
        view.loadParagraphs([
            RichParagraph(style: .body, runs: [TextRun(text: "2 + 2 ")])
        ], settings: settings, resetSelection: true)
        let textStorage = try XCTUnwrap(view.textStorage)
        view.setSelectedRange(NSRange(location: textStorage.length, length: 0))
        view.insertText("=", replacementRange: view.selectedRange())

        XCTAssertEqual(view.string, "2 + 2 = 4")
        let paragraph = try XCTUnwrap(view.currentParagraphs().first)
        XCTAssertEqual(paragraph.plainText, "2 + 2 =")
        XCTAssertEqual(paragraph.runs.first?.mathResult, "4")
    }
}
