import XCTest
import Foundation
import AppKit
import AexusCore
import AexusEditor

@MainActor
final class V2Lane05InlineUndoCompatibilityTests: XCTestCase {
    @MainActor
    private final class UndoDelegate: NSObject, NSTextViewDelegate {
        let manager = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? {
            manager
        }
    }

    func testInlineConversionUndoRetainsClosingDelimiter() throws {
        let cases: [(initial: String, closing: String, source: String, converted: String)] = [
            ("**bold*", "*", "**bold**", "bold"),
            ("$x^2", "$", "$x^2$", "\u{FFFC}")
        ]
        for item in cases {
            var settings = AppSettings()
            settings.enableMarkdownShortcuts = true
            settings.enableMathNotes = false
            let paragraphID = UUID(uuidString: "00000000-0000-0000-0000-000000000041")!
            let view = AppleNotesTextView.makeTextKit1TextView(
                frame: NSRect(x: 0, y: 0, width: 720, height: 320)
            )
            view.isEditable = true
            view.loadParagraphs([
                RichParagraph(id: paragraphID, style: .body, runs: [TextRun(text: item.initial)])
            ], settings: settings, resetSelection: true)
            let textStorage = try XCTUnwrap(view.textStorage)
            view.setSelectedRange(NSRange(location: textStorage.length, length: 0))

            let delegate = UndoDelegate()
            withExtendedLifetime(delegate) {
                view.delegate = delegate
                defer { view.delegate = nil }
                delegate.manager.groupsByEvent = true
                view.insertText(item.closing, replacementRange: view.selectedRange())

                XCTAssertEqual(view.string, item.converted)
                XCTAssertEqual(view.selectedRange(), NSRange(location: (item.converted as NSString).length, length: 0))
                XCTAssertEqual(view.currentParagraphs().first?.id, paragraphID)
                if item.closing == "*" {
                    XCTAssertTrue(view.currentParagraphs().first?.runs.contains(where: { $0.isBold }) == true)
                } else {
                    XCTAssertEqual(view.currentParagraphs().first?.runs.first?.latexExpression, "x^2")
                }

                // Complete AppKit's automatic event boundary before conversion Undo.
                let deadline = Date().addingTimeInterval(1)
                while delegate.manager.groupingLevel > 0 && Date() < deadline {
                    _ = RunLoop.current.run(
                        mode: .default,
                        before: min(deadline, Date().addingTimeInterval(0.005))
                    )
                }
                guard delegate.manager.groupingLevel == 0 else {
                    XCTFail("The automatic Undo group did not close within one second")
                    return
                }

                XCTAssertTrue(delegate.manager.canUndo)
                view.undo(nil)
                XCTAssertEqual(view.string, item.source)
                XCTAssertEqual(view.selectedRange(), NSRange(location: (item.source as NSString).length, length: 0))
                XCTAssertEqual(view.currentParagraphs().first?.id, paragraphID)

                XCTAssertTrue(delegate.manager.canRedo)
                view.redo(nil)
                XCTAssertEqual(view.string, item.converted)
                XCTAssertEqual(view.selectedRange(), NSRange(location: (item.converted as NSString).length, length: 0))
                XCTAssertEqual(view.currentParagraphs().first?.id, paragraphID)
                if item.closing == "*" {
                    XCTAssertTrue(view.currentParagraphs().first?.runs.contains(where: { $0.isBold }) == true)
                } else {
                    XCTAssertEqual(view.currentParagraphs().first?.runs.first?.latexExpression, "x^2")
                }
            }
        }
    }
}
