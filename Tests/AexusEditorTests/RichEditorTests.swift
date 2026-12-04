import XCTest
import AppKit
import SwiftUI
import AexusCore
@testable import AexusEditor

final class RichEditorTests: XCTestCase {

    // MARK: - 1. RichNoteConverter Lossless Bidirectional Round-Trip

    func testRichParagraphLosslessRoundTripAllStylesAndAttributes() {
        let settings = AppSettings(defaultFontSize: 15)
        let linkedNoteId = UUID()
        let p0Id = UUID()
        let p1Id = UUID()
        let p2Id = UUID()
        let p3Id = UUID()
        let p4Id = UUID()
        let p5Id = UUID()
        let p6Id = UUID()
        let p7Id = UUID()
        let p8Id = UUID()
        let p9Id = UUID()

        let original: [RichParagraph] = [
            RichParagraph(id: p0Id, style: .title, runs: [TextRun(text: "Aexus Notes Title 🎉")], alignment: .leading),
            RichParagraph(id: p1Id, style: .heading, runs: [TextRun(text: "Collapsible Section")], isCollapsed: true),
            RichParagraph(id: p2Id, style: .subheading, runs: [TextRun(text: "Subheading Details")], isCollapsed: false),
            RichParagraph(
                id: p3Id,
                style: .body,
                runs: [
                    TextRun(text: "Bold", isBold: true),
                    TextRun(text: " "),
                    TextRun(text: "Italic", isItalic: true),
                    TextRun(text: " "),
                    TextRun(text: "Under", isUnderline: true),
                    TextRun(text: " "),
                    TextRun(text: "Strike", isStrikethrough: true),
                    TextRun(text: " "),
                    TextRun(text: "code()", isInlineCode: true),
                    TextRun(text: " "),
                    TextRun(text: "Purple", highlight: .purple),
                    TextRun(text: "Pink", highlight: .pink),
                    TextRun(text: "Orange", highlight: .orange),
                    TextRun(text: "Mint", highlight: .mint),
                    TextRun(text: "Blue", highlight: .blue),
                    TextRun(text: "Custom", textColorHex: "#336699", fontSizeDelta: 2),
                    TextRun(text: "Apple", link: .url("https://apple.com")),
                    TextRun(text: "Roadmap", link: .note(noteId: linkedNoteId, title: "Roadmap")),
                    TextRun(text: "#swift", tagName: "swift")
                ],
                indentLevel: 1,
                alignment: .center
            ),
            RichParagraph(
                id: p4Id,
                style: .monostyled,
                runs: [TextRun(text: "let answer = 42 // swift syntax")],
                codeLanguage: "swift"
            ),
            RichParagraph(id: p5Id, style: .blockQuote, runs: [TextRun(text: "Local-first architecture quote")], indentLevel: 1),
            RichParagraph(id: p6Id, style: .checklist, runs: [TextRun(text: "Completed task")], isChecked: true, indentLevel: 2),
            RichParagraph(id: p7Id, style: .bulletList, runs: [TextRun(text: "Bullet 中文 item")], indentLevel: 1),
            RichParagraph(id: p8Id, style: .dashedList, runs: [TextRun(text: "Dashed item")], indentLevel: 0),
            RichParagraph(id: p9Id, style: .numberedList, runs: [TextRun(text: "Numbered item")], indentLevel: 0, alignment: .trailing)
        ]

        let attributed = RichNoteConverter.toAttributedString(from: original, settings: settings)
        let roundTripped = RichNoteConverter.toParagraphs(from: attributed)

        XCTAssertEqual(roundTripped.count, original.count)

        for (lhs, rhs) in zip(original, roundTripped) {
            XCTAssertEqual(rhs.id, lhs.id)
            XCTAssertEqual(rhs.style, lhs.style)
            XCTAssertEqual(rhs.isChecked, lhs.isChecked)
            XCTAssertEqual(rhs.indentLevel, lhs.indentLevel)
            XCTAssertEqual(rhs.isCollapsed, lhs.isCollapsed)
            XCTAssertEqual(rhs.codeLanguage, lhs.codeLanguage)
            XCTAssertEqual(rhs.alignment, lhs.alignment)
            XCTAssertEqual(rhs.plainText, lhs.plainText)
            XCTAssertEqual(rhs.runs.count, lhs.runs.count, "Run count mismatch on paragraph style \(lhs.style)")

            for (lr, rr) in zip(lhs.runs, rhs.runs) {
                XCTAssertEqual(rr.text, lr.text)
                XCTAssertEqual(rr.isBold, lr.isBold)
                XCTAssertEqual(rr.isItalic, lr.isItalic)
                XCTAssertEqual(rr.isUnderline, lr.isUnderline)
                XCTAssertEqual(rr.isStrikethrough, lr.isStrikethrough)
                XCTAssertEqual(rr.isInlineCode, lr.isInlineCode)
                XCTAssertEqual(rr.highlight, lr.highlight)
                XCTAssertEqual(rr.textColorHex, lr.textColorHex)
                XCTAssertEqual(rr.fontSizeDelta, lr.fontSizeDelta, accuracy: 0.01)
                XCTAssertEqual(rr.link, lr.link)
                XCTAssertEqual(rr.tagName, lr.tagName)
                XCTAssertEqual(rr.mathResult, lr.mathResult)
            }
        }
    }

    func testMathResultExpressionRoundTripAndDisplayOverlay() {
        let settings = AppSettings()
        let original: [RichParagraph] = [
            RichParagraph(style: .body, runs: [TextRun(text: "rent = 2400")]),
            RichParagraph(style: .body, runs: [TextRun(text: "total = rent + 650 =", mathResult: "3050")]),
            RichParagraph(style: .body, runs: [TextRun(text: "15% of 3050 =", mathResult: "457.5")])
        ]

        let attributed = RichNoteConverter.toAttributedString(from: original, settings: settings)
        // Visual attributed string displays the inline golden answers right after `=`
        XCTAssertTrue(attributed.string.contains("total = rent + 650 = 3050"))
        XCTAssertTrue(attributed.string.contains("15% of 3050 = 457.5"))

        // Converting back restores exact run.text & run.mathResult without duplicating the answer into run.text
        let roundTripped = RichNoteConverter.toParagraphs(from: attributed)
        XCTAssertEqual(roundTripped.count, 3)
        XCTAssertEqual(roundTripped[1].plainText, "total = rent + 650 =")
        XCTAssertEqual(roundTripped[1].runs.first?.mathResult, "3050")
        XCTAssertEqual(roundTripped[2].plainText, "15% of 3050 =")
        XCTAssertEqual(roundTripped[2].runs.first?.mathResult, "457.5")
    }

    func testSyntaxHighlightingAllSupportedLanguagesPreservesCleanRuns() {
        let samples: [(lang: String, code: String)] = [
            ("swift", "struct Note { let id = 1 // comment }"),
            ("python", "def compute(x): return x + 2 # comment"),
            ("js", "const msg = \"hello\"; // js"),
            ("ts", "interface User { readonly id: number }"),
            ("json", "{\"title\": \"Aexus\", \"count\": 42, \"active\": true}"),
            ("sql", "SELECT id, title FROM notes WHERE is_deleted = 0 -- active"),
            ("rust", "pub fn main() { let mut x = 10; }"),
            ("shell", "export NAME=\"aexus\" && echo $NAME # shell")
        ]

        for sample in samples {
            let paragraph = RichParagraph(
                style: .monostyled,
                runs: [TextRun(text: sample.code)],
                codeLanguage: sample.lang
            )
            let attr = RichNoteConverter.toAttributedString(from: [paragraph])
            XCTAssertEqual(attr.attribute(.aexusSyntaxHighlighted, at: 0, effectiveRange: nil) as? Bool, true)
            XCTAssertEqual(attr.attribute(.aexusCodeLanguage, at: 0, effectiveRange: nil) as? String, sample.lang)

            let back = RichNoteConverter.toParagraphs(from: attr)
            XCTAssertEqual(back.count, 1)
            XCTAssertEqual(back[0].style, .monostyled)
            XCTAssertEqual(back[0].codeLanguage, sample.lang)
            XCTAssertEqual(back[0].runs.count, 1, "Syntax highlighting must not split runs for \(sample.lang)")
            XCTAssertEqual(back[0].runs[0].text, sample.code)
            XCTAssertNil(back[0].runs[0].textColorHex)
        }
    }

    func testEmptyMiddleParagraphPreservesMetadata() {
        let p0 = RichParagraph(style: .title, runs: [TextRun(text: "Title")])
        let p1 = RichParagraph(style: .checklist, runs: [TextRun(text: "")], isChecked: true, indentLevel: 1)
        let p2 = RichParagraph(style: .body, runs: [TextRun(text: "After")])

        let attr = RichNoteConverter.toAttributedString(from: [p0, p1, p2])
        let back = RichNoteConverter.toParagraphs(from: attr)

        XCTAssertEqual(back.count, 3)
        XCTAssertEqual(back[1].id, p1.id)
        XCTAssertEqual(back[1].style, .checklist)
        XCTAssertEqual(back[1].isChecked, true)
        XCTAssertEqual(back[1].indentLevel, 1)
        XCTAssertEqual(back[1].plainText, "")
    }

    // MARK: - 2. TextKit 1 & Checklist Toggle + Auto-Sort

    func testTextKit1LayoutManagerIsActive() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        XCTAssertNotNil(tv.layoutManager)
        XCTAssertTrue(tv.layoutManager?.delegate === tv)

        let tv2 = AppleNotesTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        XCTAssertNotNil(tv2.layoutManager)
        XCTAssertTrue(tv2.layoutManager?.delegate === tv2)
    }

    func testChecklistSortCheckedItemsToBottomPreservesGroupBoundaries() {
        let paragraphs: [RichParagraph] = [
            RichParagraph(style: .heading, runs: [TextRun(text: "Group 1")]),
            RichParagraph(style: .checklist, runs: [TextRun(text: "A")], isChecked: true),
            RichParagraph(style: .checklist, runs: [TextRun(text: "B")], isChecked: false),
            RichParagraph(style: .checklist, runs: [TextRun(text: "C")], isChecked: true),
            RichParagraph(style: .checklist, runs: [TextRun(text: "D")], isChecked: false),
            RichParagraph(style: .heading, runs: [TextRun(text: "Group 2")]),
            RichParagraph(style: .checklist, runs: [TextRun(text: "X")], isChecked: true),
            RichParagraph(style: .checklist, runs: [TextRun(text: "Y")], isChecked: false)
        ]

        // Sorting around index 1 only sorts Group 1, preserving relative order
        let sortedGroup1 = RichNoteConverter.sortCheckedItemsToBottom(in: paragraphs, around: 1)
        XCTAssertEqual(sortedGroup1[1].plainText, "B")
        XCTAssertEqual(sortedGroup1[2].plainText, "D")
        XCTAssertEqual(sortedGroup1[3].plainText, "A")
        XCTAssertEqual(sortedGroup1[4].plainText, "C")
        // Group 2 untouched
        XCTAssertEqual(sortedGroup1[6].plainText, "X")
        XCTAssertEqual(sortedGroup1[7].plainText, "Y")
    }

    func testAppleNotesTextViewChecklistToggleAndAutoSort() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        var settings = AppSettings()
        settings.sortCheckedItemsToBottom = true

        let initial: [RichParagraph] = [
            RichParagraph(style: .checklist, runs: [TextRun(text: "First")], isChecked: false),
            RichParagraph(style: .checklist, runs: [TextRun(text: "Second")], isChecked: false),
            RichParagraph(style: .checklist, runs: [TextRun(text: "Third")], isChecked: false)
        ]
        tv.loadParagraphs(initial, settings: settings)

        // Checking "First" should move it to the bottom of the checklist group
        let newState = tv.toggleChecklistItem(atParagraphIndex: 0)
        XCTAssertTrue(newState)

        let updated = tv.currentParagraphs()
        XCTAssertEqual(updated.map(\.plainText), ["Second", "Third", "First"])
        XCTAssertEqual(updated.map(\.isChecked), [false, false, true])

        // Check visual strikethrough on the checked item in textStorage
        let infos = RichNoteConverter.paragraphInfos(in: tv.textStorage!)
        let checkedRange = infos[2].contentRange
        let strike = tv.textStorage!.attribute(.strikethroughStyle, at: checkedRange.location, effectiveRange: nil) as? Int
        XCTAssertEqual(strike, NSUnderlineStyle.single.rawValue)

        // Check all, uncheck all, delete checked
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.applyCommand(.checkAll)
        XCTAssertEqual(tv.currentParagraphs().map(\.isChecked), [true, true, true])

        tv.applyCommand(.uncheckAll)
        XCTAssertEqual(tv.currentParagraphs().map(\.isChecked), [false, false, false])

        _ = tv.toggleChecklistItem(atParagraphIndex: 1) // checks "Third" and moves to bottom
        tv.applyCommand(.deleteChecked)
        XCTAssertEqual(tv.currentParagraphs().map(\.plainText), ["Second", "First"])
    }

    // MARK: - 3. Collapsible Headings Range Hiding

    func testCollapsibleHeadingRangeHidingAndHierarchy() {
        let paragraphs: [RichParagraph] = [
            RichParagraph(style: .title, runs: [TextRun(text: "Doc Title")]),                  // 0 - visible
            RichParagraph(style: .heading, runs: [TextRun(text: "Section 1")], isCollapsed: true), // 1 - visible (collapsed)
            RichParagraph(style: .body, runs: [TextRun(text: "Body under S1")]),              // 2 - hidden
            RichParagraph(style: .subheading, runs: [TextRun(text: "Sub 1.1")]),              // 3 - hidden (subordinate to heading)
            RichParagraph(style: .bulletList, runs: [TextRun(text: "Bullet under Sub 1.1")]), // 4 - hidden
            RichParagraph(style: .heading, runs: [TextRun(text: "Section 2")], isCollapsed: false), // 5 - visible (equal level breaks collapse)
            RichParagraph(style: .subheading, runs: [TextRun(text: "Sub 2.1")], isCollapsed: true), // 6 - visible (collapsed)
            RichParagraph(style: .body, runs: [TextRun(text: "Body under Sub 2.1")]),         // 7 - hidden
            RichParagraph(style: .subheading, runs: [TextRun(text: "Sub 2.2")]),              // 8 - visible (equal subheading breaks collapse)
            RichParagraph(style: .body, runs: [TextRun(text: "Visible body")])                // 9 - visible
        ]

        let hiddenIndices = RichNoteConverter.hiddenParagraphIndices(in: paragraphs)
        XCTAssertEqual(hiddenIndices, Set([2, 3, 4, 7]))

        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.loadParagraphs(paragraphs, settings: AppSettings())
        XCTAssertFalse(tv.hiddenCharacterRanges.isEmpty)

        // Expand Section 1 via toggleHeadingCollapse
        let nowCollapsed = tv.toggleHeadingCollapse(atParagraphIndex: 1)
        XCTAssertFalse(nowCollapsed)
        let afterExpand = tv.currentParagraphs()
        XCTAssertFalse(afterExpand[1].isCollapsed)
        XCTAssertEqual(RichNoteConverter.hiddenParagraphIndices(in: afterExpand), Set([7]))

        // Collapse all / expand all commands
        tv.applyCommand(.collapseAllHeadings)
        let allCollapsed = tv.currentParagraphs()
        XCTAssertTrue(allCollapsed[1].isCollapsed)
        XCTAssertTrue(allCollapsed[5].isCollapsed)
        XCTAssertTrue(allCollapsed[6].isCollapsed)
        XCTAssertTrue(allCollapsed[8].isCollapsed)

        tv.applyCommand(.expandAllHeadings)
        XCTAssertTrue(tv.hiddenCharacterRanges.isEmpty)
        XCTAssertTrue(tv.currentParagraphs().allSatisfy { !$0.isCollapsed })
    }

    // MARK: - 4. Markdown Smart Input (Block & Inline)

    func testMarkdownParagraphPrefixMatching() {
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("#")?.style, .title)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("##")?.style, .heading)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("###")?.style, .subheading)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("-")?.style, .bulletList)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("--")?.style, .dashedList)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("1.")?.style, .numberedList)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("[]")?.style, .checklist)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("[]")?.isChecked, false)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("[x]")?.style, .checklist)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("[x]")?.isChecked, true)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix(">")?.style, .blockQuote)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("```swift")?.style, .monostyled)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("```swift")?.codeLanguage, "swift")
    }

    func testAppleNotesTextViewMarkdownSmartInputBlockAndInline() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        var settings = AppSettings()
        settings.enableMarkdownShortcuts = true
        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "")])], settings: settings)

        // Type `## ` -> converts paragraph to `.heading` and strips `##`
        tv.insertText("##", replacementRange: tv.selectedRange())
        tv.insertText(" ", replacementRange: tv.selectedRange())
        tv.insertText("My Heading", replacementRange: tv.selectedRange())

        let afterHeading = tv.currentParagraphs()
        XCTAssertEqual(afterHeading[0].style, .heading)
        XCTAssertEqual(afterHeading[0].plainText, "My Heading")

        // Newline after heading transitions to `.body`
        tv.insertNewline(nil)
        tv.insertText("Hello **bold** and *italic* and `code` and ~~gone~~", replacementRange: tv.selectedRange())

        // Test direct inline conversion character-by-character closing delimiter trigger
        let tvInline = AppleNotesTextView.makeTextKit1TextView()
        tvInline.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "")])], settings: settings)
        for ch in "See **bold** *ital* `fn()` ~~old~~" {
            tvInline.insertText(String(ch), replacementRange: tvInline.selectedRange())
        }
        let runs = tvInline.currentParagraphs()[0].runs
        XCTAssertTrue(runs.contains(where: { $0.text == "bold" && $0.isBold }))
        XCTAssertTrue(runs.contains(where: { $0.text == "ital" && $0.isItalic }))
        XCTAssertTrue(runs.contains(where: { $0.text == "fn()" && $0.isInlineCode }))
        XCTAssertTrue(runs.contains(where: { $0.text == "old" && $0.isStrikethrough }))
    }

    // MARK: - 5. Live Math Notes Inline Evaluation

    func testLiveMathNotesMultiLineVariablesAndUnitConversion() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        var settings = AppSettings()
        settings.enableMathNotes = true
        tv.loadParagraphs([
            RichParagraph(style: .body, runs: [TextRun(text: "rent = 2400")]),
            RichParagraph(style: .body, runs: [TextRun(text: "utilities = 185")]),
            RichParagraph(style: .body, runs: [TextRun(text: "total = rent + utilities + 650 ")])
        ], settings: settings)

        // Move caret to end of line 2 and type `=`
        let endLoc = tv.textStorage!.length
        tv.setSelectedRange(NSRange(location: endLoc, length: 0))
        tv.insertText("=", replacementRange: tv.selectedRange())

        // Golden answer ` 3235` is displayed in textStorage
        XCTAssertTrue(tv.string.contains("total = rent + utilities + 650 = 3235"))
        // Structured model stores clean expression + mathResult metadata
        let paragraphs = tv.currentParagraphs()
        XCTAssertEqual(paragraphs[2].plainText, "total = rent + utilities + 650 =")
        XCTAssertEqual(paragraphs[2].runs.first?.mathResult, "3235")

        // Also verify sibling lines from earlier segments feed variables into this text view
        let tv2 = AppleNotesTextView.makeTextKit1TextView()
        tv2.siblingLinesBefore = ["taxRate = 0.2", "price = 500"]
        tv2.loadParagraphs([
            RichParagraph(style: .body, runs: [TextRun(text: "price * taxRate ")])
        ], settings: settings)
        tv2.setSelectedRange(NSRange(location: tv2.textStorage!.length, length: 0))
        tv2.insertText("=", replacementRange: tv2.selectedRange())

        XCTAssertTrue(tv2.string.contains("price * taxRate = 100"))
        XCTAssertEqual(tv2.currentParagraphs()[0].runs.first?.mathResult, "100")
    }

    // MARK: - 6. Smart Triggers, Commands & Contract Verification

    func testSmartTriggersAndLineMovementCommands() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        var lastTrigger: SmartTriggerState?
        tv.onSmartTriggerChange = { lastTrigger = $0 }
        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "")])], settings: AppSettings())

        // Slash command trigger
        tv.insertText("/head", replacementRange: tv.selectedRange())
        tv.handleTextDidChange()
        XCTAssertEqual(lastTrigger?.kind, .slashCommand(query: "head"))
        XCTAssertTrue(SlashCommandItem.matching(query: "head").contains(where: { $0.slashKey == "heading" }))

        // Clear and test `[[` note link trigger
        if let trigger = lastTrigger {
            tv.removeTriggerRange(trigger.triggerRange)
        }
        tv.insertText("Open [[Road", replacementRange: tv.selectedRange())
        tv.handleTextDidChange()
        XCTAssertEqual(lastTrigger?.kind, .noteLink(prefix: "[[", query: "Road"))

        // Insert note link replacing trigger
        let targetId = UUID()
        tv.insertNoteLink(.note(noteId: targetId, title: "Product Roadmap"), replacing: lastTrigger?.triggerRange)
        XCTAssertTrue(tv.currentParagraphs()[0].runs.contains(where: {
            $0.link == .note(noteId: targetId, title: "Product Roadmap")
        }))

        // Test moveLineUp / moveLineDown
        tv.loadParagraphs([
            RichParagraph(style: .body, runs: [TextRun(text: "Line 1")]),
            RichParagraph(style: .body, runs: [TextRun(text: "Line 2")]),
            RichParagraph(style: .body, runs: [TextRun(text: "Line 3")])
        ], settings: AppSettings())
        let infos = RichNoteConverter.paragraphInfos(in: tv.textStorage!)
        tv.setSelectedRange(NSRange(location: infos[1].contentRange.location, length: 0))
        tv.applyCommand(.moveLineUp)
        XCTAssertEqual(tv.currentParagraphs().map(\.plainText), ["Line 2", "Line 1", "Line 3"])
        tv.applyCommand(.moveLineDown)
        XCTAssertEqual(tv.currentParagraphs().map(\.plainText), ["Line 1", "Line 2", "Line 3"])
    }

    func testWave1AndMediaStubPublicContractsCompile() {
        let controller = EditorCommandController()
        var received: [EditorCommand] = []
        controller.commandHandler = { received.append($0) }
        controller.send(.title)
        controller.send(.highlight(.mint))
        XCTAssertEqual(received, [.setParagraphStyle(.title), .highlight(.mint)])

        let doc = NoteDocument.empty()
        let noteId = UUID()
        let store = AttachmentStore(baseURL: FileManager.default.temporaryDirectory)
        let summary = AexusEditor.NoteSummary(id: UUID(), title: "Demo", folderName: "Notes")

        let _ = NoteEditorView(
            document: .constant(doc),
            noteId: noteId,
            settings: AppSettings(),
            commandController: controller,
            attachmentStore: store,
            availableNotes: [summary],
            availableTags: ["swift"],
            onOpenNoteLink: { _ in },
            onCreateNoteLink: { _ in nil },
            onSelectTag: { _ in },
            onAttachmentAdded: { _ in }
        )
        let _ = FormattingPopoverView(controller: controller)
        let _ = AddLinkSheet(availableNotes: [summary], onInsertLink: { _ in })

        let _ = TableEditorView(data: .constant(TableData()))
        let _ = SketchCanvasView(sketch: .constant(SketchPayload()), noteId: noteId, attachmentStore: store)
        let _ = AudioRecorderView(noteId: noteId, attachmentId: .constant(nil), duration: .constant(0), transcript: .constant(nil), attachmentStore: store)
        let _ = AttachmentCardView(attachmentId: UUID(), noteId: noteId, displaySize: .constant(.large), attachmentStore: store)
        let _ = WebBookmarkCardView(url: "https://apple.com", title: "Apple", descriptionText: nil)
    }

    // MARK: - 7. Additional Ergonomics, List Continuation, Formatting & SampleData Round-Trip

    func testListContinuationEmptyEnterExitAndTabIndentation() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        let settings = AppSettings(enableMarkdownShortcuts: true)
        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "")])], settings: settings)

        // Start bulleted list via `- `
        tv.insertText("-", replacementRange: tv.selectedRange())
        tv.insertText(" ", replacementRange: tv.selectedRange())
        tv.insertText("First item", replacementRange: tv.selectedRange())
        XCTAssertEqual(tv.currentParagraphs()[0].style, .bulletList)

        // Indent via Tab, outdent via Shift-Tab
        tv.insertTab(nil)
        XCTAssertEqual(tv.currentParagraphs()[0].indentLevel, 1)
        tv.insertBacktab(nil)
        XCTAssertEqual(tv.currentParagraphs()[0].indentLevel, 0)

        // Pressing Return continues bullet list
        tv.insertNewline(nil)
        tv.insertText("Second item", replacementRange: tv.selectedRange())
        XCTAssertEqual(tv.currentParagraphs().count, 2)
        XCTAssertEqual(tv.currentParagraphs()[1].style, .bulletList)

        // Pressing Return then Return on empty list line exits back to `.body`
        tv.insertNewline(nil)
        tv.insertNewline(nil)
        tv.insertText("Back to body", replacementRange: tv.selectedRange())
        let finalParagraphs = tv.currentParagraphs()
        XCTAssertEqual(finalParagraphs.count, 3)
        XCTAssertEqual(finalParagraphs[2].style, .body)
        XCTAssertEqual(finalParagraphs[2].plainText, "Back to body")
    }

    func testFormattingCommandsToggleSelectionAndUpdateActiveFormattingState() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        var latestState = ActiveFormattingState()
        tv.onFormattingStateChange = { latestState = $0 }
        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "Format this word")])], settings: AppSettings())

        // Select "this" (UTF-16 range 7..<11)
        tv.setSelectedRange(NSRange(location: 7, length: 4))
        tv.applyCommand(.bold)
        tv.applyCommand(.italic)
        tv.applyCommand(.underline)
        tv.applyCommand(.strikethrough)
        tv.applyCommand(.highlight(.purple))

        XCTAssertTrue(latestState.isBold)
        XCTAssertTrue(latestState.isItalic)
        XCTAssertTrue(latestState.isUnderline)
        XCTAssertTrue(latestState.isStrikethrough)
        XCTAssertEqual(latestState.highlight, .purple)

        let runs = tv.currentParagraphs()[0].runs
        XCTAssertTrue(runs.contains(where: {
            $0.text == "this" && $0.isBold && $0.isItalic && $0.isUnderline && $0.isStrikethrough && $0.highlight == .purple
        }))

        // Clear formatting strips all inline styles cleanly
        tv.applyCommand(.clearFormatting)
        XCTAssertFalse(latestState.isBold)
        XCTAssertNil(latestState.highlight)
        XCTAssertEqual(tv.currentParagraphs()[0].runs.count, 1)
        XCTAssertEqual(tv.currentParagraphs()[0].plainText, "Format this word")
    }

    func testLiveMathNotesReactivityAndUnitConversion() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        let settings = AppSettings(enableMathNotes: true)
        tv.loadParagraphs([
            RichParagraph(style: .body, runs: [TextRun(text: "10 km to mi ")])
        ], settings: settings)
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))
        tv.insertText("=", replacementRange: tv.selectedRange())

        let unitResult = tv.currentParagraphs()[0].runs.first?.mathResult
        XCTAssertNotNil(unitResult)
        XCTAssertTrue(unitResult?.contains("mi") == true)
        XCTAssertTrue(tv.string.contains("mi"))

        // Verify disabling Markdown shortcuts leaves literal `## ` intact
        let tvNoMd = AppleNotesTextView.makeTextKit1TextView()
        let disabledMd = AppSettings(enableMarkdownShortcuts: false)
        tvNoMd.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "")])], settings: disabledMd)
        tvNoMd.insertText("##", replacementRange: tvNoMd.selectedRange())
        tvNoMd.insertText(" ", replacementRange: tvNoMd.selectedRange())
        XCTAssertEqual(tvNoMd.currentParagraphs()[0].style, .body)
        XCTAssertEqual(tvNoMd.currentParagraphs()[0].plainText, "## ")
    }

    func testSampleDataNotesRoundTripThroughRichNoteConverter() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("aexus-editor-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try DatabaseManager(databaseURL: tmpDir.appendingPathComponent("test.sqlite"))
        let repo = NoteRepository(database: db)
        _ = try SampleDataSeeder.seedIfNeeded(repository: repo)
        let seeded = try repo.fetchAllNotes()
        XCTAssertGreaterThanOrEqual(seeded.count, 5)

        let settings = AppSettings()
        for note in seeded {
            for segment in note.document.segments {
                guard case .richText(_, let paragraphs) = segment else { continue }
                let attr = RichNoteConverter.toAttributedString(from: paragraphs, settings: settings)
                let roundTripped = RichNoteConverter.toParagraphs(from: attr)
                XCTAssertEqual(roundTripped.count, paragraphs.count, "Paragraph count mismatch in \(note.title)")
                for (orig, rt) in zip(paragraphs, roundTripped) {
                    XCTAssertEqual(rt.style, orig.style, "Style mismatch in \(note.title)")
                    XCTAssertEqual(rt.isChecked, orig.isChecked, "isChecked mismatch in \(note.title)")
                    XCTAssertEqual(rt.plainText, orig.plainText, "plainText mismatch in \(note.title)")
                    XCTAssertEqual(rt.codeLanguage, orig.codeLanguage, "codeLanguage mismatch in \(note.title)")
                }
            }
        }
    }

    // MARK: - 8. Wave-3 Regression Tests (Links, Inline Code Background, Attachment Cleanup, FocusedValues)

    func testInsertInlineLinkURLDoesNotCreateNewNoteAndPreservesExactNoteId() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        let firstId = UUID()
        let secondId = UUID()
        tv.availableNotes = [
            AexusEditor.NoteSummary(id: firstId, title: "Duplicate Title", folderName: "Work"),
            AexusEditor.NoteSummary(id: secondId, title: "Duplicate Title", folderName: "Personal")
        ]
        var createdTitles: [String] = []
        tv.onCreateNoteLink = { title in
            createdTitles.append(title)
            return UUID()
        }
        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "")])], settings: AppSettings())

        // 1. `.insertInlineLink(.url(...))` must insert a URL link directly and NEVER invoke `onCreateNoteLink`
        tv.applyCommand(.insertInlineLink(.url("https://example.com")))
        XCTAssertTrue(createdTitles.isEmpty, "Inserting a web URL must never create a new note")
        XCTAssertTrue(tv.currentParagraphs()[0].runs.contains(where: { $0.link == .url("https://example.com") }))

        // 2. `.insertInlineLink(.note(noteId: secondId, ...))` must preserve exact secondId despite duplicate title
        tv.applyCommand(.insertInlineLink(.note(noteId: secondId, title: "Duplicate Title")))
        XCTAssertTrue(createdTitles.isEmpty)
        XCTAssertTrue(tv.currentParagraphs()[0].runs.contains(where: {
            $0.link == .note(noteId: secondId, title: "Duplicate Title")
        }))

        // 3. `.insertLink(targetTitle: "https://apple.com")` must detect URL scheme and NOT call `onCreateNoteLink`
        tv.applyCommand(.insertLink(targetTitle: "https://apple.com"))
        tv.applyCommand(.insertLink(targetTitle: "mailto:hi@aexus.app"))
        XCTAssertTrue(createdTitles.isEmpty, "URL schemes in insertLink must not trigger note creation")
        let allRuns = tv.currentParagraphs()[0].runs
        XCTAssertTrue(allRuns.contains(where: { $0.link == .url("https://apple.com") }))
        XCTAssertTrue(allRuns.contains(where: { $0.link == .url("mailto:hi@aexus.app") }))
    }

    func testToggleInlineCodeOnThenOffRemovesBackgroundColor() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "Hello world")])], settings: AppSettings())

        // Select "world" (range 6..<11) and toggle Inline Code ON
        let wordRange = NSRange(location: 6, length: 5)
        tv.setSelectedRange(wordRange)
        tv.applyCommand(.inlineCode)

        XCTAssertEqual(tv.textStorage?.attribute(.aexusInlineCode, at: 6, effectiveRange: nil) as? Bool, true)
        XCTAssertNotNil(tv.textStorage?.attribute(.backgroundColor, at: 6, effectiveRange: nil))

        // Toggle Inline Code OFF — background color must be completely removed
        tv.applyCommand(.inlineCode)

        XCTAssertEqual(tv.textStorage?.attribute(.aexusInlineCode, at: 6, effectiveRange: nil) as? Bool, false)
        XCTAssertNil(tv.textStorage?.attribute(.backgroundColor, at: 6, effectiveRange: nil), "Turning off inline code must remove stale backgroundColor")
        XCTAssertEqual(tv.currentParagraphs()[0].runs.count, 1)
        XCTAssertFalse(tv.currentParagraphs()[0].runs[0].isInlineCode)

        // Also test empty-caret typingAttributes toggle ON -> OFF
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.applyCommand(.inlineCode)
        XCTAssertNotNil(tv.typingAttributes[.backgroundColor])
        tv.applyCommand(.inlineCode)
        XCTAssertNil(tv.typingAttributes[.backgroundColor])
    }

    func testDeletingMediaBlocksTriggersOnAttachmentDeleted() {
        let attachmentSegId = UUID()
        let attachmentFileId = UUID()
        let audioSegId = UUID()
        let audioFileId = UUID()
        let sketchSegId = UUID()
        let sketchPreviewId = UUID()

        var doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [RichParagraph(style: .title, runs: [TextRun(text: "Media")])]),
            .attachment(id: attachmentSegId, attachmentId: attachmentFileId, displaySize: .large),
            .audio(id: audioSegId, attachmentId: audioFileId, duration: 12, transcript: "Hello"),
            .sketch(id: sketchSegId, sketchData: SketchPayload(previewAttachmentId: sketchPreviewId)),
            .richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "End")])])
        ])

        var deletedIds: [UUID] = []
        NoteEditorView.removeSegment(id: attachmentSegId, from: &doc, onAttachmentDeleted: { deletedIds.append($0) })
        NoteEditorView.removeSegment(id: audioSegId, from: &doc, onAttachmentDeleted: { deletedIds.append($0) })
        NoteEditorView.removeSegment(id: sketchSegId, from: &doc, onAttachmentDeleted: { deletedIds.append($0) })

        XCTAssertEqual(deletedIds, [attachmentFileId, audioFileId, sketchPreviewId])
        // Adjacent richText segments should merge cleanly back into 1 segment with 2 paragraphs
        XCTAssertEqual(doc.segments.count, 1)
        if case .richText(_, let paragraphs) = doc.segments[0] {
            XCTAssertEqual(paragraphs.map(\.plainText), ["Media", "End"])
        } else {
            XCTFail("Expected merged richText segment")
        }

        // Verify NoteEditorView init with new default-valued `onAttachmentDeleted` & FocusedValues key compile
        let controller = EditorCommandController()
        let _ = NoteEditorView(
            document: .constant(doc),
            noteId: UUID(),
            settings: AppSettings(),
            commandController: controller,
            attachmentStore: AttachmentStore(baseURL: FileManager.default.temporaryDirectory),
            availableNotes: [],
            availableTags: [],
            onOpenNoteLink: { _ in },
            onCreateNoteLink: { _ in nil },
            onSelectTag: { _ in },
            onAttachmentAdded: { _ in },
            onAttachmentDeleted: { _ in }
        )
        let _ = FocusedEditorCommandControllerKey.self
    }

    func testReadOnlyTextViewIgnoresInsertNoteLinkAndInsertInlineLinkCommands() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        var createdNoteCount = 0
        var openSheetCount = 0
        tv.onCreateNoteLink = { _ in
            createdNoteCount += 1
            return UUID()
        }
        tv.onOpenAddLinkRequested = {
            openSheetCount += 1
        }

        let initial = [RichParagraph(style: .body, runs: [TextRun(text: "Deleted note content")])]
        tv.loadParagraphs(initial, settings: AppSettings())
        tv.isEditable = false

        tv.insertNoteLink(.url("https://example.com"))
        tv.insertNoteLink(.note(noteId: UUID(), title: "Other Note"))
        tv.applyCommand(.insertInlineLink(.url("https://apple.com")))
        tv.applyCommand(.insertLink(targetTitle: "Brand New Note"))
        tv.applyCommand(.insertLink(targetTitle: ""))
        tv.insertTag("readonly")

        XCTAssertEqual(tv.string, "Deleted note content")
        XCTAssertEqual(tv.currentParagraphs().map(\.plainText), ["Deleted note content"])
        XCTAssertEqual(createdNoteCount, 0)
        XCTAssertEqual(openSheetCount, 0)
    }

    // MARK: - 9. Reused TextView Note-Switch & Segment-Swap Regression Test

    private final class TestUndoTextViewDelegate: NSObject, NSTextViewDelegate {
        let customUndoManager = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? {
            customUndoManager
        }
    }

    func testReusedTextViewResetSegmentSwapAndStaleHeightGuard() {
        let registry = SegmentTextViewRegistry()
        let undoDelegate = TestUndoTextViewDelegate()
        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.delegate = undoDelegate
        let noteA = UUID()
        let noteB = UUID()
        let segA = UUID()
        let segB = UUID()

        // 1. Load Note A with non-zero selection, collapsed heading, find highlight, undo action, and height
        tv.segmentId = segA
        tv.noteId = noteA
        registry.register(tv, for: segA)

        let paragraphsA: [RichParagraph] = [
            RichParagraph(style: .title, runs: [TextRun(text: "Note Alpha Title")]),
            RichParagraph(style: .heading, runs: [TextRun(text: "Section A")], isCollapsed: true),
            RichParagraph(style: .body, runs: [TextRun(text: "Hidden body under Section A")])
        ]
        tv.loadParagraphs(paragraphsA, settings: AppSettings())
        tv.setSelectedRange(NSRange(location: 5, length: 5))
        tv.applyFindHighlights(matches: [NSRange(location: 0, length: 4)], activeMatch: NSRange(location: 0, length: 4))
        undoDelegate.customUndoManager.groupsByEvent = false
        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.undoManager?.registerUndo(withTarget: tv) { _ in }
        undoDelegate.customUndoManager.endUndoGrouping()

        XCTAssertEqual(tv.selectedRange(), NSRange(location: 5, length: 5))
        XCTAssertTrue(registry.textView(for: segA) === tv)
        XCTAssertGreaterThan(tv.lastReportedHeight, 0)
        XCTAssertFalse(tv.hiddenCharacterRanges.isEmpty)
        XCTAssertNotNil(tv.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil))
        XCTAssertTrue(tv.undoManager?.canUndo == true)

        // 2. Queue an async height callback for segA, then immediately swap segmentId to segB
        var deliveredHeightsForSegB: [CGFloat] = []
        tv.resetLastReportedHeight()
        tv.onHeightChange = { height in
            deliveredHeightsForSegB.append(height)
        }
        tv.recalculateIntrinsicHeight() // schedules async callback expecting segA

        AppleNotesTextViewRepresentable.syncSegmentRegistration(for: tv, newSegmentId: segB, in: registry)
        XCTAssertNil(registry.textView(for: segA), "Previous segmentId must be unregistered on reuse")
        XCTAssertTrue(registry.textView(for: segB) === tv)
        XCTAssertEqual(registry.allTextViews().count, 1)
        XCTAssertEqual(tv.lastReportedHeight, 0, "Segment swap must reset lastReportedHeight")

        // Drain main queue: queued segA height callback MUST be dropped because segmentId is now segB
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(deliveredHeightsForSegB.isEmpty, "Stale height callback from previous segment must not fire for new segment")

        // 3. Reset reused textView for Note B and load Note B paragraphs with resetSelection: true
        tv.noteId = noteB
        tv.resetForReusedNote()
        XCTAssertEqual(tv.lastReportedHeight, 0)
        XCTAssertNil(tv.hoveredChevronParagraphIndex)
        XCTAssertTrue(tv.hiddenCharacterRanges.isEmpty)
        XCTAssertNil(tv.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil))
        XCTAssertFalse(tv.undoManager?.canUndo == true)

        let paragraphsB: [RichParagraph] = [
            RichParagraph(style: .title, runs: [TextRun(text: "Note Beta Title")]),
            RichParagraph(style: .body, runs: [TextRun(text: "Fresh body text for Note Beta")])
        ]
        tv.loadParagraphs(paragraphsB, settings: AppSettings(), resetSelection: true)
        XCTAssertEqual(tv.selectedRange(), NSRange(location: 0, length: 0), "Note switch must reset selection to (0, 0)")
        XCTAssertGreaterThan(tv.lastReportedHeight, 0, "Reused textView must recompute and record height for Note B")

        // Drain main queue: fresh segB height callback SHOULD now be delivered
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(deliveredHeightsForSegB.count, 1, "New segment height callback must be delivered after note switch")
        XCTAssertEqual(deliveredHeightsForSegB[0], tv.lastReportedHeight, accuracy: 0.5)
    }

    // MARK: - 10. Rich Text Color, Context Menu, NSColorPanel, Checklist UUID & Database Hooks

    func testSetTextColorSelectionTypingAttributesUndoRedoAndRoundTrip() {
        let undoDelegate = TestUndoTextViewDelegate()
        undoDelegate.customUndoManager.groupsByEvent = false
        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.delegate = undoDelegate

        var latestState = ActiveFormattingState()
        tv.onFormattingStateChange = { latestState = $0 }

        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "Color this word")])], settings: AppSettings())

        // 1. Apply #DC2626 to selection "this" (UTF-16 range 6..<10)
        tv.setSelectedRange(NSRange(location: 6, length: 4))
        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.applyCommand(.setTextColor("#DC2626"))
        undoDelegate.customUndoManager.endUndoGrouping()

        XCTAssertEqual(latestState.textColorHex, "#DC2626")
        XCTAssertEqual(tv.textStorage?.attribute(.aexusTextColorHex, at: 6, effectiveRange: nil) as? String, "#DC2626")
        XCTAssertNil(tv.textStorage?.attribute(.aexusTextColorHex, at: 0, effectiveRange: nil))

        let paragraphs = tv.currentParagraphs()
        XCTAssertTrue(paragraphs[0].runs.contains(where: { $0.text == "this" && $0.textColorHex == "#DC2626" }))

        // Round-trip through RichNoteConverter
        let attr = RichNoteConverter.toAttributedString(from: paragraphs, settings: AppSettings())
        let roundTripped = RichNoteConverter.toParagraphs(from: attr)
        XCTAssertEqual(roundTripped[0].runs.count, 3)
        XCTAssertNil(roundTripped[0].runs[0].textColorHex)
        XCTAssertEqual(roundTripped[0].runs[1].text, "this")
        XCTAssertEqual(roundTripped[0].runs[1].textColorHex, "#DC2626")
        XCTAssertNil(roundTripped[0].runs[2].textColorHex)

        // 2. Undo reverts #DC2626 back to default nil; Redo reapplies #DC2626
        XCTAssertTrue(undoDelegate.customUndoManager.canUndo)
        undoDelegate.customUndoManager.undo()
        XCTAssertNil(latestState.textColorHex)
        XCTAssertNil(tv.textStorage?.attribute(.aexusTextColorHex, at: 6, effectiveRange: nil))
        XCTAssertTrue(tv.currentParagraphs()[0].runs.allSatisfy { $0.textColorHex == nil })

        XCTAssertTrue(undoDelegate.customUndoManager.canRedo)
        undoDelegate.customUndoManager.redo()
        XCTAssertEqual(latestState.textColorHex, "#DC2626")
        XCTAssertEqual(tv.textStorage?.attribute(.aexusTextColorHex, at: 6, effectiveRange: nil) as? String, "#DC2626")

        // 3. Reset selection color via .setTextColor(nil) + Undo restores it
        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.applyCommand(.setTextColor(nil))
        undoDelegate.customUndoManager.endUndoGrouping()
        XCTAssertNil(latestState.textColorHex)
        XCTAssertNil(tv.textStorage?.attribute(.aexusTextColorHex, at: 6, effectiveRange: nil))

        undoDelegate.customUndoManager.undo()
        XCTAssertEqual(latestState.textColorHex, "#DC2626")

        // 4. Zero-length caret updates typingAttributes, applies to typed text, and resets cleanly
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.applyCommand(.setTextColor("#2563EB"))
        undoDelegate.customUndoManager.endUndoGrouping()
        XCTAssertEqual(tv.typingAttributes[.aexusTextColorHex] as? String, "#2563EB")
        XCTAssertEqual(latestState.textColorHex, "#2563EB")

        undoDelegate.customUndoManager.undo()
        XCTAssertNil(tv.typingAttributes[.aexusTextColorHex])
        XCTAssertNil(latestState.textColorHex)

        undoDelegate.customUndoManager.redo()
        XCTAssertEqual(tv.typingAttributes[.aexusTextColorHex] as? String, "#2563EB")

        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.insertText("Blue ", replacementRange: tv.selectedRange())
        undoDelegate.customUndoManager.endUndoGrouping()
        XCTAssertEqual(tv.currentParagraphs()[0].runs.first?.textColorHex, "#2563EB")

        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.applyCommand(.setTextColor(nil))
        undoDelegate.customUndoManager.endUndoGrouping()
        XCTAssertNil(tv.typingAttributes[.aexusTextColorHex])
        XCTAssertNil(latestState.textColorHex)

        // 5. Custom non-preset hex renders faithfully and round-trips
        let customPara = RichParagraph(style: .body, runs: [TextRun(text: "Tealish", textColorHex: "#12AB34")])
        let customAttr = RichNoteConverter.toAttributedString(from: [customPara], settings: AppSettings())
        let renderedColor = customAttr.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertNotNil(renderedColor)
        XCTAssertEqual(renderedColor.flatMap(RichNoteConverter.hexString(from:)), "#12AB34")
        XCTAssertEqual(RichNoteConverter.toParagraphs(from: customAttr)[0].runs[0].textColorHex, "#12AB34")
    }

    func testContextMenuIncludesTextColorHighlightAndTaskInspector() throws {
        let prevLang = L10n.currentLanguage
        L10n.setLanguage(.en)
        defer { L10n.setLanguage(prevLang) }

        XCTAssertEqual(TextColorPreset.palette.count, 11)
        XCTAssertEqual(TextColorPreset.colorPresets.count, 10)

        let tv = AppleNotesTextView.makeTextKit1TextView()
        let checklistId = UUID()
        tv.loadParagraphs([
            RichParagraph(id: checklistId, style: .checklist, runs: [TextRun(text: "Ship color picker")], isChecked: false)
        ], settings: AppSettings())
        tv.setSelectedRange(NSRange(location: 0, length: 4))

        var requestedInspector: [(UUID, NSRect)] = []
        tv.onRequestTaskInspector = { id, rect in
            requestedInspector.append((id, rect))
        }

        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: NSPoint(x: 16, y: 16),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1.0
        ))

        let menu = try XCTUnwrap(tv.menu(for: event))

        // 1. Text Color submenu
        let textColorItem = try XCTUnwrap(menu.items.first(where: { $0.title == "Text Color" }))
        let textColorMenu = try XCTUnwrap(textColorItem.submenu)
        let defaultItem = try XCTUnwrap(textColorMenu.items.first(where: { $0.title == "Default (Reset)" }))
        let customItem = try XCTUnwrap(textColorMenu.items.first(where: { $0.title == "Custom Color…" }))
        XCTAssertNotNil(defaultItem.action)
        XCTAssertNotNil(customItem.action)

        let presetItems = textColorMenu.items.filter { item in
            !item.isSeparatorItem && item.title != "Default (Reset)" && item.title != "Custom Color…"
        }
        XCTAssertEqual(presetItems.count, TextColorPreset.colorPresets.count)
        for (item, preset) in zip(presetItems, TextColorPreset.colorPresets) {
            XCTAssertEqual(item.title, preset.name)
            XCTAssertEqual(item.representedObject as? String, preset.lightHex)
            XCTAssertNotNil(item.image, "Preset \(preset.name) must render a swatch NSImage")
            XCTAssertEqual(item.image?.size.width ?? 0, 12, accuracy: 0.5)
            XCTAssertEqual(item.image?.size.height ?? 0, 12, accuracy: 0.5)
        }

        // Invoke Crimson Red preset menu item directly
        let crimsonItem = try XCTUnwrap(presetItems.first(where: { $0.title == "Crimson Red" }))
        if let action = crimsonItem.action {
            tv.perform(action, with: crimsonItem)
        }
        XCTAssertEqual(tv.textStorage?.attribute(.aexusTextColorHex, at: 0, effectiveRange: nil) as? String, "#DC2626")

        // Invoke Default (Reset) item
        if let resetAction = defaultItem.action {
            tv.perform(resetAction)
        }
        XCTAssertNil(tv.textStorage?.attribute(.aexusTextColorHex, at: 0, effectiveRange: nil))

        // 2. Highlight submenu
        let highlightItem = try XCTUnwrap(menu.items.first(where: { $0.title == "Highlight" }))
        let highlightMenu = try XCTUnwrap(highlightItem.submenu)
        for color in HighlightColor.allCases {
            XCTAssertTrue(highlightMenu.items.contains(where: { $0.title == color.displayName && $0.image != nil }))
        }
        XCTAssertTrue(highlightMenu.items.contains(where: { $0.title == "Remove Highlight" }))

        // 3. Set Category & Due Date… (top-level contextual + inside Checklist submenu)
        let topEditTaskItem = try XCTUnwrap(menu.items.first(where: { $0.title == "Set Category & Due Date…" }))
        let checklistMenu = try XCTUnwrap(menu.items.first(where: { $0.title == "Checklist" })?.submenu)
        XCTAssertTrue(checklistMenu.items.contains(where: { $0.title == "Set Category & Due Date…" }))
        XCTAssertFalse(menu.items.contains(where: { $0.title.localizedCaseInsensitiveContains("Reminder") }))

        if let editAction = topEditTaskItem.action {
            tv.perform(editAction, with: topEditTaskItem)
        }
        XCTAssertEqual(requestedInspector.count, 1)
        XCTAssertEqual(requestedInspector[0].0, checklistId)
    }

    func testChangeColorAppliesColorPanelSRGBHexUndoably() {
        let undoDelegate = TestUndoTextViewDelegate()
        undoDelegate.customUndoManager.groupsByEvent = false
        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.delegate = undoDelegate

        var latestState = ActiveFormattingState()
        tv.onFormattingStateChange = { latestState = $0 }

        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "Custom panel text")])], settings: AppSettings())
        tv.setSelectedRange(NSRange(location: 7, length: 5)) // "panel"

        let panel = NSColorPanel.shared
        let originalPanelColor = panel.color
        defer { panel.color = originalPanelColor }

        panel.color = NSColor(srgbRed: 0x12 / 255.0, green: 0xAB / 255.0, blue: 0x34 / 255.0, alpha: 1.0)
        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.changeColor(panel)
        undoDelegate.customUndoManager.endUndoGrouping()

        XCTAssertEqual(latestState.textColorHex, "#12AB34")
        XCTAssertEqual(tv.textStorage?.attribute(.aexusTextColorHex, at: 7, effectiveRange: nil) as? String, "#12AB34")
        XCTAssertTrue(tv.currentParagraphs()[0].runs.contains(where: { $0.text == "panel" && $0.textColorHex == "#12AB34" }))

        undoDelegate.customUndoManager.undo()
        XCTAssertNil(latestState.textColorHex)
        XCTAssertNil(tv.textStorage?.attribute(.aexusTextColorHex, at: 7, effectiveRange: nil))

        undoDelegate.customUndoManager.redo()
        XCTAssertEqual(latestState.textColorHex, "#12AB34")
        XCTAssertEqual(tv.textStorage?.attribute(.aexusTextColorHex, at: 7, effectiveRange: nil) as? String, "#12AB34")
    }

    func testChecklistStableUUIDPropagationToggledCallbackAndDatabaseSegmentHooks() {
        let id1 = UUID()
        let id2 = UUID()
        var settings = AppSettings()
        settings.sortCheckedItemsToBottom = true

        let initial: [RichParagraph] = [
            RichParagraph(id: id1, style: .checklist, runs: [TextRun(text: "First task")], isChecked: false),
            RichParagraph(id: id2, style: .checklist, runs: [TextRun(text: "Second task")], isChecked: false)
        ]

        // 1. RichNoteConverter propagates stable aexusChecklistItemId
        let attr = RichNoteConverter.toAttributedString(from: initial, settings: settings)
        let infos = RichNoteConverter.paragraphInfos(in: attr)
        XCTAssertEqual(attr.attribute(.aexusChecklistItemId, at: infos[0].contentRange.location, effectiveRange: nil) as? String, id1.uuidString)
        XCTAssertEqual(attr.attribute(.aexusChecklistItemId, at: infos[1].contentRange.location, effectiveRange: nil) as? String, id2.uuidString)

        // 2. Toggling fires onChecklistToggled with exact UUID and preserves UUID across auto-sort
        let tv = AppleNotesTextView.makeTextKit1TextView()
        var toggledEvents: [(UUID, Bool)] = []
        tv.onChecklistToggled = { itemId, isChecked in
            toggledEvents.append((itemId, isChecked))
        }
        var inspectorRequests: [(UUID, NSRect)] = []
        tv.onRequestTaskInspector = { itemId, rect in
            inspectorRequests.append((itemId, rect))
        }

        tv.loadParagraphs(initial, settings: settings)
        let checked = tv.toggleChecklistItem(atParagraphIndex: 0)
        XCTAssertTrue(checked)
        XCTAssertEqual(toggledEvents.count, 1)
        XCTAssertEqual(toggledEvents[0].0, id1)
        XCTAssertEqual(toggledEvents[0].1, true)

        let afterSort = tv.currentParagraphs()
        XCTAssertEqual(afterSort.map(\.id), [id2, id1])
        XCTAssertEqual(afterSort.map(\.isChecked), [false, true])
        XCTAssertNotNil(afterSort[1].taskMeta?.completedAt)

        // Check aexusChecklistItemId still matches moved item's UUID in textStorage
        let updatedInfos = RichNoteConverter.paragraphInfos(in: tv.textStorage!)
        XCTAssertEqual(tv.textStorage?.attribute(.aexusChecklistItemId, at: updatedInfos[1].contentRange.location, effectiveRange: nil) as? String, id1.uuidString)

        // 3. EditorCommand.editActiveTaskMetadata fires inspector callback for active checklist line
        tv.setSelectedRange(NSRange(location: updatedInfos[0].contentRange.location, length: 0))
        tv.applyCommand(.editActiveTaskMetadata)
        XCTAssertEqual(inspectorRequests.count, 1)
        XCTAssertEqual(inspectorRequests[0].0, id2)

        // 4. Slash commands for /database, /board, /todo (and zero /reminders)
        XCTAssertTrue(SlashCommandItem.matching(query: "database").contains(where: { $0.command == .insertDatabase(nil) }))
        XCTAssertTrue(SlashCommandItem.matching(query: "board").contains(where: { $0.command == .insertDatabase(.board) }))
        XCTAssertTrue(SlashCommandItem.matching(query: "todo").contains(where: { $0.command == .checklist }))
        XCTAssertTrue(SlashCommandItem.matching(query: "reminders").isEmpty)

        // 5. NoteEditorView new trailing optional hooks & DocumentSegment.database removal
        let dbSegId = UUID()
        let dbId = UUID()
        var doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [RichParagraph(style: .title, runs: [TextRun(text: "Before")])]),
            .database(id: dbSegId, databaseId: dbId, preferredViewType: .board),
            .richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "After")])])
        ])

        let controller = EditorCommandController()
        let _ = NoteEditorView(
            document: .constant(doc),
            noteId: UUID(),
            settings: settings,
            commandController: controller,
            attachmentStore: AttachmentStore(baseURL: FileManager.default.temporaryDirectory),
            availableNotes: [],
            availableTags: [],
            onOpenNoteLink: { _ in },
            onCreateNoteLink: { _ in nil },
            onSelectTag: { _ in },
            onAttachmentAdded: { _ in },
            onChecklistToggled: { _, _ in },
            taskCategories: [],
            databaseBlockBuilder: { _, _, _, _ in AnyView(EmptyView()) },
            onRequestInsertDatabase: { _ in }
        )

        // Persist updated databaseId / preferredViewType back into DocumentSegment.database (and skip no-ops)
        let otherDbId = UUID()
        XCTAssertTrue(NoteEditorView.updateDatabaseSegment(
            id: dbSegId,
            databaseId: otherDbId,
            preferredViewType: .table,
            in: &doc
        ))
        if case .database(let segId, let persistedDbId, let persistedViewType) = doc.segments[1] {
            XCTAssertEqual(segId, dbSegId)
            XCTAssertEqual(persistedDbId, otherDbId)
            XCTAssertEqual(persistedViewType, .table)
        } else {
            XCTFail("Expected updated .database segment")
        }
        XCTAssertFalse(NoteEditorView.updateDatabaseSegment(
            id: dbSegId,
            databaseId: otherDbId,
            preferredViewType: .table,
            in: &doc
        ))

        let deletedAtts = NoteEditorView.removeSegment(id: dbSegId, from: &doc)
        XCTAssertTrue(deletedAtts.isEmpty)
        XCTAssertEqual(doc.segments.count, 1)
        if case .richText(_, let mergedParagraphs) = doc.segments[0] {
            XCTAssertEqual(mergedParagraphs.map(\.plainText), ["Before", "After"])
        } else {
            XCTFail("Expected adjacent richText segments to merge after removing database block")
        }
    }

    func testInPageTaskMetadataRoundtripUndoRedoAndNewlineInheritance() throws {
        let catId = UUID()
        let taskId = UUID()
        let dueDate = Date(timeIntervalSince1970: 1_800_000_000)
        let meta = TaskMetadata(
            categoryId: catId,
            dueDate: dueDate,
            hasTime: true,
            priority: .high,
            isFlagged: true,
            completedAt: nil
        )

        // 1. Lossless RichNoteConverter roundtrip + reserved tailIndent for chips
        let original: [RichParagraph] = [
            RichParagraph(id: taskId, style: .checklist, runs: [TextRun(text: "Ship native tasks")], isChecked: false, taskMeta: meta),
            RichParagraph(style: .body, runs: [TextRun(text: "Plain body")], taskMeta: meta)
        ]
        let attr = RichNoteConverter.toAttributedString(from: original, settings: AppSettings())
        let pStyle = try XCTUnwrap(attr.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertLessThan(pStyle.tailIndent, 0, "Checklist with visible chips must reserve negative tailIndent")
        XCTAssertNotNil(attr.attribute(.aexusTaskMetadataJSON, at: 0, effectiveRange: nil) as? String)

        let roundtripped = RichNoteConverter.toParagraphs(from: attr)
        XCTAssertEqual(roundtripped.count, 2)
        XCTAssertEqual(roundtripped[0].taskMeta?.categoryId, catId)
        XCTAssertEqual(roundtripped[0].taskMeta?.hasTime, true)
        XCTAssertEqual(roundtripped[0].taskMeta?.priority, .high)
        XCTAssertEqual(roundtripped[0].taskMeta?.isFlagged, true)
        XCTAssertEqual(roundtripped[0].taskMeta?.dueDate?.timeIntervalSince1970 ?? 0, dueDate.timeIntervalSince1970, accuracy: 1.0)
        XCTAssertNil(roundtripped[1].taskMeta, "Non-checklist paragraph must never retain taskMeta")

        // 2. Single-stack Undo/Redo via updateTaskMetadata
        let undoDelegate = TestUndoTextViewDelegate()
        undoDelegate.customUndoManager.groupsByEvent = false
        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.delegate = undoDelegate
        tv.loadParagraphs([
            RichParagraph(id: taskId, style: .checklist, runs: [TextRun(text: "Ship native tasks")], isChecked: false)
        ], settings: AppSettings())

        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.updateTaskMetadata(for: taskId) { m in
            m.categoryId = catId
            m.priority = .high
            m.isFlagged = true
        }
        undoDelegate.customUndoManager.endUndoGrouping()
        XCTAssertEqual(tv.currentParagraphs()[0].taskMeta?.categoryId, catId)
        XCTAssertEqual(tv.currentParagraphs()[0].taskMeta?.priority, .high)
        XCTAssertEqual(tv.currentParagraphs()[0].taskMeta?.isFlagged, true)

        undoDelegate.customUndoManager.undo()
        XCTAssertNil(tv.currentParagraphs()[0].taskMeta)

        undoDelegate.customUndoManager.redo()
        XCTAssertEqual(tv.currentParagraphs()[0].taskMeta?.categoryId, catId)
        XCTAssertEqual(tv.currentParagraphs()[0].taskMeta?.priority, .high)
        XCTAssertEqual(tv.currentParagraphs()[0].taskMeta?.isFlagged, true)

        // 3. Pressing Enter on non-empty checklist inherits ONLY categoryId (clears priority/flag/dueDate)
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))
        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.insertNewline(nil)
        undoDelegate.customUndoManager.endUndoGrouping()
        let afterEnter = tv.currentParagraphs()
        XCTAssertEqual(afterEnter.count, 2)
        XCTAssertEqual(afterEnter[1].style, .checklist)
        XCTAssertEqual(afterEnter[1].taskMeta?.categoryId, catId)
        XCTAssertEqual(afterEnter[1].taskMeta?.priority, TaskPriority.none)
        XCTAssertEqual(afterEnter[1].taskMeta?.isFlagged, false)
        XCTAssertNil(afterEnter[1].taskMeta?.dueDate)

        // 4. Pressing Enter on empty checklist downgrades to `.body` and clears taskMeta
        undoDelegate.customUndoManager.beginUndoGrouping()
        tv.insertNewline(nil)
        undoDelegate.customUndoManager.endUndoGrouping()
        let afterEmptyEnter = tv.currentParagraphs()
        XCTAssertEqual(afterEmptyEnter[1].style, .body)
        XCTAssertNil(afterEmptyEnter[1].taskMeta)
    }

    private final class TestForwardingUndoTextViewDelegate: NSObject, NSTextViewDelegate {
        let customUndoManager = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? {
            customUndoManager
        }

        func textDidChange(_ notification: Notification) {
            guard let appleTV = notification.object as? AppleNotesTextView else { return }
            appleTV.handleTextDidChange()
        }
    }

    private final class DummyColorPanelTarget: NSObject {
        var didHijack = false
        @objc func hijackColor(_ sender: Any?) {
            didHijack = true
        }
    }

    func testClearFormattingWithZeroLengthCaretClearsParagraphAndInlineTextColor() {
        let tv = AppleNotesTextView.makeTextKit1TextView()
        var latestState = ActiveFormattingState()
        tv.onFormattingStateChange = { latestState = $0 }

        tv.loadParagraphs([
            RichParagraph(
                style: .heading,
                runs: [
                    TextRun(
                        text: "Styled heading",
                        isBold: true,
                        isItalic: true,
                        isUnderline: true,
                        isStrikethrough: true,
                        highlight: .purple,
                        textColorHex: "#DC2626"
                    )
                ]
            )
        ], settings: AppSettings())

        // Zero-length caret inside the formatted paragraph
        tv.setSelectedRange(NSRange(location: 4, length: 0))
        tv.applyCommand(.clearFormatting)

        let paragraphs = tv.currentParagraphs()
        XCTAssertEqual(paragraphs.count, 1)
        XCTAssertEqual(paragraphs[0].style, .body)
        XCTAssertEqual(paragraphs[0].plainText, "Styled heading")
        XCTAssertTrue(paragraphs[0].runs.allSatisfy {
            $0.textColorHex == nil && !$0.isBold && !$0.isItalic && !$0.isUnderline && !$0.isStrikethrough && !$0.isInlineCode && $0.highlight == nil
        })
        XCTAssertNil(tv.textStorage?.attribute(.aexusTextColorHex, at: 0, effectiveRange: nil))
        XCTAssertNil(tv.typingAttributes[.aexusTextColorHex])
        XCTAssertNil(latestState.textColorHex)
        XCTAssertEqual(latestState.paragraphStyle, .body)

        // Setting caret-only text color and clearing formatting resets typingAttributes textColorHex too
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.applyCommand(.setTextColor("#2563EB"))
        XCTAssertEqual(tv.typingAttributes[.aexusTextColorHex] as? String, "#2563EB")
        tv.applyCommand(.clearFormatting)
        XCTAssertNil(tv.typingAttributes[.aexusTextColorHex])
        XCTAssertNil(latestState.textColorHex)
    }

    func testOpenCustomColorPanelDoesNotCreateSpuriousUndoAndClearsStaleTarget() {
        _ = NSApplication.shared
        let undoDelegate = TestUndoTextViewDelegate()
        undoDelegate.customUndoManager.groupsByEvent = false
        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.delegate = undoDelegate
        tv.loadParagraphs([
            RichParagraph(style: .body, runs: [TextRun(text: "Crimson text", textColorHex: "#DC2626")])
        ], settings: AppSettings())
        tv.setSelectedRange(NSRange(location: 0, length: 7))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(tv)
        undoDelegate.customUndoManager.removeAllActions()

        let panel = NSColorPanel.shared
        let originalColor = panel.color
        let hijacker = DummyColorPanelTarget()
        panel.setTarget(hijacker)
        panel.setAction(#selector(DummyColorPanelTarget.hijackColor(_:)))
        defer {
            panel.orderOut(nil)
            panel.setTarget(nil)
            panel.setAction(nil)
            panel.color = originalColor
            tv.removeFromSuperview()
            window.orderOut(nil)
            window.close()
        }

        tv.openCustomColorPanel()

        XCTAssertFalse(undoDelegate.customUndoManager.canUndo, "Opening NSColorPanel must not push a spurious undo entry")
        XCTAssertTrue(window.firstResponder === tv)

        // Updating panel color after openCustomColorPanel must not route to stale hijacker target
        panel.color = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1.0)
        XCTAssertFalse(hijacker.didHijack)
    }

    func testSameHexChangeColorIsNoOpAndApplyAttributeSlicesEmitsOnce() {
        let delegate = TestForwardingUndoTextViewDelegate()
        delegate.customUndoManager.groupsByEvent = false
        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.delegate = delegate

        var emitCount = 0
        var formattingPublishCount = 0
        var latestState = ActiveFormattingState()
        tv.onParagraphsChange = { _ in emitCount += 1 }
        tv.onFormattingStateChange = { state in
            formattingPublishCount += 1
            latestState = state
        }

        tv.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "Check dedup color")])], settings: AppSettings())
        tv.setSelectedRange(NSRange(location: 6, length: 5)) // "dedup"
        emitCount = 0
        formattingPublishCount = 0

        let panel = NSColorPanel.shared
        let originalColor = panel.color
        defer { panel.color = originalColor }
        panel.color = NSColor(srgbRed: 0x12 / 255.0, green: 0xAB / 255.0, blue: 0x34 / 255.0, alpha: 1.0)

        delegate.customUndoManager.beginUndoGrouping()
        tv.changeColor(panel)
        delegate.customUndoManager.endUndoGrouping()

        XCTAssertEqual(latestState.textColorHex, "#12AB34")
        XCTAssertEqual(emitCount, 1, "applyAttributeSlices must emit document change exactly once")
        XCTAssertEqual(formattingPublishCount, 1, "applyAttributeSlices must publish formatting state exactly once")

        // Single undo reverts back to default and redo restores #12AB34
        delegate.customUndoManager.undo()
        XCTAssertNil(latestState.textColorHex)
        XCTAssertNil(tv.textStorage?.attribute(.aexusTextColorHex, at: 6, effectiveRange: nil))
        delegate.customUndoManager.redo()
        XCTAssertEqual(latestState.textColorHex, "#12AB34")

        // Re-applying identical hex (via NSColorPanel or lowercase .setTextColor) must be a complete no-op with zero undo entries
        delegate.customUndoManager.removeAllActions()
        delegate.customUndoManager.groupsByEvent = true
        let emitBeforeNoOp = emitCount
        let publishBeforeNoOp = formattingPublishCount
        tv.changeColor(panel)
        tv.applyCommand(.setTextColor("#12ab34"))

        XCTAssertEqual(emitCount, emitBeforeNoOp)
        XCTAssertEqual(formattingPublishCount, publishBeforeNoOp)
        XCTAssertFalse(delegate.customUndoManager.canUndo, "Identical hex changeColor/setTextColor must not register undo")

        // Zero-length caret same-hex guard
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        delegate.customUndoManager.groupsByEvent = false
        delegate.customUndoManager.removeAllActions()
        delegate.customUndoManager.beginUndoGrouping()
        tv.applyCommand(.setTextColor("#2563EB"))
        delegate.customUndoManager.endUndoGrouping()
        XCTAssertEqual(tv.typingAttributes[.aexusTextColorHex] as? String, "#2563EB")

        delegate.customUndoManager.removeAllActions()
        delegate.customUndoManager.groupsByEvent = true
        tv.applyCommand(.setTextColor("#2563eb"))
        XCTAssertFalse(delegate.customUndoManager.canUndo, "Identical caret hex must not register undo")
    }

    func testContextMenuCheckmarksDarkPresetHexMatch() throws {
        let previousLanguage = L10n.currentLanguage
        L10n.setLanguage(.en)
        defer { L10n.setLanguage(previousLanguage) }
        let tv = AppleNotesTextView.makeTextKit1TextView()
        tv.loadParagraphs([
            RichParagraph(style: .body, runs: [TextRun(text: "Dark mode crimson", textColorHex: "#F87171")])
        ], settings: AppSettings())
        tv.setSelectedRange(NSRange(location: 0, length: 4))

        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: NSPoint(x: 16, y: 16),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1.0
        ))
        let menu = try XCTUnwrap(tv.menu(for: event))
        let textColorMenu = try XCTUnwrap(menu.items.first(where: { $0.title == "Text Color" })?.submenu)
        let crimsonItem = try XCTUnwrap(textColorMenu.items.first(where: { $0.title == "Crimson Red" }))
        XCTAssertEqual(crimsonItem.state, .on)
    }

    func testAppSettingsZoomScaleClampingLegacyDecodeAndTypographyScaling() throws {
        // 1. Clamping & percentage helpers
        XCTAssertEqual(AppSettings.clampedZoomScale(0.2), AppSettings.minZoomScale)
        XCTAssertEqual(AppSettings.clampedZoomScale(4.5), AppSettings.maxZoomScale)
        XCTAssertEqual(AppSettings.clampedZoomScale(.nan), 1.0)

        // 2. Legacy JSON without zoomScale decodes safely to 1.0
        let legacyJSON = """
        {
            "appearance": "light",
            "accentColorHex": "#E5A900",
            "defaultSort": "dateEdited",
            "sortDirection": "descending",
            "groupByDate": true,
            "newNoteStartsWith": "title",
            "defaultFontSize": 15,
            "sortCheckedItemsToBottom": false,
            "enableMarkdownShortcuts": true,
            "enableMathNotes": true,
            "showWordCountBar": true,
            "useBiometricsForLockedNotes": true,
            "autoLockMinutes": 5
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        XCTAssertEqual(decoded.zoomScale, 1.0, accuracy: 1e-6)
        XCTAssertEqual(decoded.zoomPercentage, 100)

        // 3. RichNoteConverter scales all paragraph styles and inline deltas smoothly
        let normalSettings = AppSettings(defaultFontSize: 15, zoomScale: 1.0)
        let zoomedInSettings = AppSettings(defaultFontSize: 15, zoomScale: 1.4)
        let zoomedOutSettings = AppSettings(defaultFontSize: 15, zoomScale: 0.8)

        let normalBody = RichNoteConverter.baseFont(for: .body, settings: normalSettings).pointSize
        let bigBody = RichNoteConverter.baseFont(for: .body, settings: zoomedInSettings).pointSize
        let smallBody = RichNoteConverter.baseFont(for: .body, settings: zoomedOutSettings).pointSize
        XCTAssertGreaterThan(bigBody, normalBody)
        XCTAssertLessThan(smallBody, normalBody)

        let normalTitle = RichNoteConverter.baseFont(for: .title, settings: normalSettings).pointSize
        let bigTitle = RichNoteConverter.baseFont(for: .title, settings: zoomedInSettings).pointSize
        XCTAssertGreaterThan(bigTitle, normalTitle)

        let run = TextRun(text: "Custom", fontSizeDelta: 4)
        let normalRunFont = RichNoteConverter.font(for: run, paragraphStyle: .body, settings: normalSettings).pointSize
        let bigRunFont = RichNoteConverter.font(for: run, paragraphStyle: .body, settings: zoomedInSettings).pointSize
        XCTAssertGreaterThan(bigRunFont, normalRunFont)
    }

    func testSymmetricZoomStepsAndProportionalGutterMetricsAcrossRange() {
        // 1. Exact symmetric step traversal across [minZoomScale, maxZoomScale]
        var scale: CGFloat = 1.0
        var downSteps = 0
        while scale > AppSettings.minZoomScale {
            scale = AppSettings.clampedZoomScale(scale - AppSettings.zoomStep)
            downSteps += 1
        }
        XCTAssertEqual(scale, AppSettings.minZoomScale, accuracy: 1e-6)
        for _ in 0..<downSteps {
            scale = AppSettings.clampedZoomScale(scale + AppSettings.zoomStep)
        }
        XCTAssertEqual(scale, 1.0, accuracy: 1e-6, "Zooming out N steps then zooming in N steps must land back at exact 1.0")

        var upSteps = 0
        while scale < AppSettings.maxZoomScale {
            scale = AppSettings.clampedZoomScale(scale + AppSettings.zoomStep)
            upSteps += 1
        }
        XCTAssertEqual(scale, AppSettings.maxZoomScale, accuracy: 1e-6)
        for _ in 0..<upSteps {
            scale = AppSettings.clampedZoomScale(scale - AppSettings.zoomStep)
        }
        XCTAssertEqual(scale, 1.0, accuracy: 1e-6, "Zooming in N steps then zooming out N steps must land back at exact 1.0")

        // 2. Proportional scaling of gutter metrics & paragraph styles at 70%, 100%, 150%, 200%
        let zoomLevels: [CGFloat] = [0.70, 1.00, 1.50, 2.00]
        var prevChecklistIndent: CGFloat = 0
        var prevNumberedIndent: CGFloat = 0
        var prevTitleFont: CGFloat = 0

        for z in zoomLevels {
            let s = AppSettings(defaultFontSize: 15, zoomScale: z)
            let metrics = RichNoteConverter.gutterMetrics(for: s)
            let checkStyle = RichNoteConverter.makeNSParagraphStyle(for: .checklist, indentLevel: 0, alignment: .leading, settings: s)
            let numStyle = RichNoteConverter.makeNSParagraphStyle(for: .numberedList, indentLevel: 0, alignment: .leading, settings: s)
            let titleFont = RichNoteConverter.baseFont(for: .title, settings: s).pointSize

            XCTAssertGreaterThan(checkStyle.headIndent, prevChecklistIndent)
            XCTAssertGreaterThan(numStyle.headIndent, prevNumberedIndent)
            XCTAssertGreaterThan(titleFont, prevTitleFont)

            // Guarantee checkbox never collides with checklist text
            XCTAssertGreaterThanOrEqual(
                checkStyle.headIndent,
                metrics.checklistLeading + metrics.checkboxSize + metrics.markerGap
            )

            // Guarantee numbered label ("10.") never collides with numbered list text
            let numFont = NSFont.monospacedDigitSystemFont(ofSize: max(8.5, RichNoteConverter.baseFont(for: .numberedList, settings: s).pointSize * 0.96), weight: .regular)
            let sampleWidth = ("1." as NSString).size(withAttributes: [.font: numFont]).width
            XCTAssertGreaterThan(numStyle.headIndent, sampleWidth + metrics.markerGap * 0.75)

            prevChecklistIndent = checkStyle.headIndent
            prevNumberedIndent = numStyle.headIndent
            prevTitleFont = titleFont
        }
    }

    func testCaretNavigationAndZoomNeverOverlapOrMutateContent() throws {
        let tv = AppleNotesTextView.makeTextKit1TextView(frame: NSRect(x: 0, y: 0, width: 720, height: 200))
        XCTAssertFalse(tv.isVerticallyResizable, "SwiftUI owns frame height so AppKit cannot overlap sibling segments")
        XCTAssertTrue(tv.clipsToBounds, "TextView must clip to bounds to guarantee zero painting over sibling views")

        let paragraphs: [RichParagraph] = [
            RichParagraph(style: .title, runs: [TextRun(text: "标题一")]),
            RichParagraph(style: .body, runs: [TextRun(text: "1.我会给你创造一个有我的世界")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "列表一")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "列表二")]),
            RichParagraph(style: .checklist, runs: [TextRun(text: "待办事项一")]),
            RichParagraph(style: .body, runs: [TextRun(text: "#tag /path/to/file")])
        ]

        var triggerStates: [SmartTriggerState?] = []
        tv.onSmartTriggerChange = { triggerStates.append($0) }

        let s100 = AppSettings(defaultFontSize: 15, zoomScale: 1.0)
        tv.loadParagraphs(paragraphs, settings: s100, resetSelection: true)
        let originalString = try XCTUnwrap(tv.textStorage?.string)
        let h100 = tv.computeContentHeight()

        // Zoom in to 180% while caret is on Title (index 0) -> typingAttributes MUST stay .title, NOT paragraphs.last!
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        let s180 = AppSettings(defaultFontSize: 15, zoomScale: 1.8)
        tv.loadParagraphs(paragraphs, settings: s180, resetSelection: false)
        XCTAssertEqual(tv.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.title.rawValue)

        let h180 = tv.computeContentHeight()
        XCTAssertGreaterThan(h180, h100 * 1.4, "Zooming to 180% must expand measured content height proportionally")
        if let lm = tv.layoutManager, let tc = tv.textContainer {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc)
            XCTAssertGreaterThanOrEqual(h180, ceil(used.maxY + tv.textContainerInset.height * 2), "Height must cover used.maxY + insets with zero clipping")
        }

        // Tight caret rect must stay strictly inside the proposed line fragment rect and never exceed it
        let proposedLine = NSRect(x: 30, y: 100, width: 1, height: 64)
        let tight = tv.tightCaretRect(forProposedRect: proposedLine)
        XCTAssertGreaterThanOrEqual(tight.minY, proposedLine.minY)
        XCTAssertLessThanOrEqual(tight.maxY, proposedLine.maxY)
        XCTAssertLessThan(tight.height, proposedLine.height, "Caret must exclude paragraphSpacing/extra leading so it never pokes into adjacent lines")

        // Moving caret across every paragraph including `#tag /path` must NOT open smart triggers or alter textStorage
        triggerStates.removeAll()
        let infos = RichNoteConverter.paragraphInfos(in: try XCTUnwrap(tv.textStorage))
        for info in infos {
            tv.setSelectedRange(NSRange(location: NSMaxRange(info.contentRange), length: 0))
            tv.handleSelectionDidChange()
            XCTAssertEqual(tv.bounds.origin, .zero, "Caret movement must never shift textView bounds.origin")
        }
        for info in infos.reversed() {
            tv.setSelectedRange(NSRange(location: info.contentRange.location, length: 0))
            tv.handleSelectionDidChange()
        }
        XCTAssertEqual(tv.textStorage?.string, originalString, "Repeated up/down caret navigation must never overwrite or mutate content")
        XCTAssertTrue(triggerStates.allSatisfy { $0 == nil }, "Pure caret navigation must not spontaneously open autocomplete overlays covering lines below")

        // Zoom back out to 70% -> height shrinks cleanly below 100% height
        let s70 = AppSettings(defaultFontSize: 15, zoomScale: 0.7)
        tv.loadParagraphs(paragraphs, settings: s70, resetSelection: false)
        let h70 = tv.computeContentHeight()
        XCTAssertLessThan(h70, h100, "Zooming out to 70% must shrink content height cleanly")
    }

    func testPerSelectionFontSizeIncreaseDecreaseResetUndoAndRoundTripPersistence() throws {
        let tv = AppleNotesTextView.makeTextKit1TextView(frame: NSRect(x: 0, y: 0, width: 640, height: 180))
        let settings = AppSettings(defaultFontSize: 15, zoomScale: 1.0)
        let paragraphs: [RichParagraph] = [
            RichParagraph(style: .body, runs: [TextRun(text: "Hello World Testing")])
        ]
        tv.loadParagraphs(paragraphs, settings: settings, resetSelection: true)

        // Select ONLY "World" (location 6, length 5) and grow twice (+4 pt)
        let worldRange = NSRange(location: 6, length: 5)
        tv.setSelectedRange(worldRange)

        let pt1 = try XCTUnwrap(tv.adjustSelectionFontSize(delta: AppleNotesTextView.selectionFontSizeStep))
        XCTAssertEqual(pt1, 17.0, accuracy: 0.01)
        let pt2 = try XCTUnwrap(tv.adjustSelectionFontSize(delta: AppleNotesTextView.selectionFontSizeStep))
        XCTAssertEqual(pt2, 19.0, accuracy: 0.01)
        // Selection must remain intact after resizing!
        XCTAssertEqual(tv.selectedRange(), worldRange)

        // Verify ONLY "World" grew while "Hello " and " Testing" stayed at delta 0!
        let exported = tv.currentParagraphs()
        XCTAssertEqual(exported.count, 1)
        let runs = exported[0].runs
        XCTAssertEqual(runs.count, 3)
        XCTAssertEqual(runs[0].text, "Hello ")
        XCTAssertEqual(runs[0].fontSizeDelta, 0)
        XCTAssertEqual(runs[1].text, "World")
        XCTAssertEqual(runs[1].fontSizeDelta, 4.0)
        XCTAssertEqual(runs[2].text, " Testing")
        XCTAssertEqual(runs[2].fontSizeDelta, 0)

        // Verify JSON Codable persistence (simulates ⌘Q quit + relaunch from SQLite!)
        let doc = NoteDocument(segments: [.richText(id: UUID(), paragraphs: exported)])
        let encoded = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(NoteDocument.self, from: encoded)
        guard case .richText(_, let reloadedParas) = decoded.segments.first else {
            return XCTFail("Expected richText segment")
        }
        XCTAssertEqual(reloadedParas[0].runs[1].fontSizeDelta, 4.0)

        // Reload into fresh text view & verify shrink and reset
        let tv2 = AppleNotesTextView.makeTextKit1TextView(frame: NSRect(x: 0, y: 0, width: 640, height: 180))
        tv2.loadParagraphs(reloadedParas, settings: settings, resetSelection: true)
        tv2.setSelectedRange(worldRange)

        let shrunk = try XCTUnwrap(tv2.adjustSelectionFontSize(delta: -AppleNotesTextView.selectionFontSizeStep))
        XCTAssertEqual(shrunk, 17.0, accuracy: 0.01)
        XCTAssertEqual(tv2.currentParagraphs()[0].runs[1].fontSizeDelta, 2.0)

        let resetPt = try XCTUnwrap(tv2.adjustSelectionFontSize(delta: 0, reset: true))
        XCTAssertEqual(resetPt, 15.0, accuracy: 0.01)
        XCTAssertEqual(tv2.currentParagraphs()[0].runs.count, 1, "Resetting delta back to 0 must cleanly merge adjacent runs")
        XCTAssertEqual(tv2.currentParagraphs()[0].runs[0].fontSizeDelta, 0)

        // Resetting again when already at delta 0 returns nil (allowing ⌘0 to fall through to global zoom reset)
        XCTAssertNil(tv2.adjustSelectionFontSize(delta: 0, reset: true))
    }
}
