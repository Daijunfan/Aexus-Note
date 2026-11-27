import XCTest
import AppKit
import AexusCore
@testable import AexusEditor

@MainActor
final class EditorEditingAndPasteRegressionTests: XCTestCase {

    @MainActor
    private final class UndoForwardingDelegate: NSObject, NSTextViewDelegate {
        let customUndoManager = UndoManager()

        override init() {
            super.init()
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            customUndoManager
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? AppleNotesTextView else { return }
            tv.handleTextDidChange()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? AppleNotesTextView else { return }
            tv.handleSelectionDidChange()
        }
    }

    private func makeEditor(
        paragraphs: [RichParagraph],
        settings: AppSettings = AppSettings(),
        delegate: UndoForwardingDelegate? = nil
    ) -> AppleNotesTextView {
        let tv = AppleNotesTextView.makeTextKit1TextView(frame: NSRect(x: 0, y: 0, width: 720, height: 320))
        tv.isEditable = true
        if let delegate {
            delegate.customUndoManager.groupsByEvent = false
            tv.delegate = delegate
        }
        tv.loadParagraphs(paragraphs, settings: settings, resetSelection: true)
        return tv
    }

    // MARK: - 1. Exact `| 7.` Trailing Empty List Backspace Bug + Undo + Second Backspace

    func testBackspaceOnTrailingEmptyNumberedListDeletesMarkerSyncsCaretAndUndoes() throws {
        let delegate = UndoForwardingDelegate()
        let initial: [RichParagraph] = [
            RichParagraph(style: .title, runs: [TextRun(text: "ADE 设计哲学")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "基础工作节点上下文干净")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "工作是下级，上级是验收")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "提供全套CLI接口，和API说明文档")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "API说明文档统一放在一个地方")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "API还有更新接口")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "初始化时只告诉角色背景")])
        ]
        let tv = makeEditor(paragraphs: initial, delegate: delegate)

        // Move caret to end of item 6 and press Return -> creates empty trailing line `7.`
        let endOfDoc = tv.textStorage!.length
        tv.setSelectedRange(NSRange(location: endOfDoc, length: 0))
        delegate.customUndoManager.beginUndoGrouping()
        tv.insertNewline(nil)
        delegate.customUndoManager.endUndoGrouping()

        let afterEnter = tv.currentParagraphs()
        XCTAssertEqual(afterEnter.count, 8)
        XCTAssertEqual(afterEnter[7].style, .numberedList)
        XCTAssertEqual(afterEnter[7].plainText, "")
        XCTAssertEqual(tv.selectedRange().location, tv.textStorage!.length)

        // Press Backspace ONCE on empty trailing `7.`:
        // MUST convert trailing line from `.numberedList` -> `.body`, clear stale `7.` in model & draw,
        // move caret cleanly to body indent (0), and NEVER leave `| 7.`!
        delegate.customUndoManager.beginUndoGrouping()
        tv.deleteBackward(nil)
        delegate.customUndoManager.endUndoGrouping()

        let afterFirstBackspace = tv.currentParagraphs()
        XCTAssertEqual(afterFirstBackspace.count, 8)
        XCTAssertEqual(afterFirstBackspace[7].style, .body, "Empty trailing `7.` must become `.body` immediately after Backspace")
        XCTAssertEqual(afterFirstBackspace[7].plainText, "")
        XCTAssertEqual(tv.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)
        let bodyPStyle = tv.typingAttributes[.paragraphStyle] as? NSParagraphStyle
        XCTAssertEqual(bodyPStyle?.firstLineHeadIndent ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(tv.selectedRange(), NSRange(location: tv.textStorage!.length, length: 0))

        // Navigating up to Title and back down to the empty trailing line MUST preserve `.body` (never resurrect `7.`)
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.handleSelectionDidChange()
        XCTAssertEqual(tv.currentParagraphs()[7].style, .body)
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))
        tv.handleSelectionDidChange()
        XCTAssertEqual(tv.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)
        XCTAssertEqual(tv.currentParagraphs()[7].style, .body)

        // Undo (`⌘Z`) cleanly restores `7.` (`.numberedList`), Redo (`⇧⌘Z`) returns to `.body`
        XCTAssertTrue(delegate.customUndoManager.canUndo)
        delegate.customUndoManager.undo()
        XCTAssertEqual(tv.currentParagraphs()[7].style, .numberedList)
        delegate.customUndoManager.redo()
        XCTAssertEqual(tv.currentParagraphs()[7].style, .body)

        // Second Backspace on the now-`.body` empty line deletes the newline cleanly back onto item 6
        delegate.customUndoManager.beginUndoGrouping()
        tv.deleteBackward(nil)
        delegate.customUndoManager.endUndoGrouping()
        let afterSecondBackspace = tv.currentParagraphs()
        XCTAssertEqual(afterSecondBackspace.count, 7)
        XCTAssertEqual(afterSecondBackspace[6].style, .numberedList)
        XCTAssertEqual(afterSecondBackspace[6].plainText, "初始化时只告诉角色背景")
    }

    func testBackspaceAtStartOfNonEmptyListAndCodeBlockKeepsCaretAtStart() {
        let styles: [ParagraphStyle] = [.numberedList, .bulletList, .dashedList, .checklist, .blockQuote, .monostyled]
        for style in styles {
            let tv = makeEditor(paragraphs: [
                RichParagraph(style: .body, runs: [TextRun(text: "Above")]),
                RichParagraph(style: style, runs: [TextRun(text: "Keep caret at start")], indentLevel: 1)
            ])
            let infos = RichNoteConverter.paragraphInfos(in: tv.textStorage!)
            let lineStart = infos[1].contentRange.location
            tv.setSelectedRange(NSRange(location: lineStart, length: 0))

            // 1st Backspace outdents from indent 1 -> 0 while keeping caret at start
            tv.deleteBackward(nil)
            XCTAssertEqual(tv.currentParagraphs()[1].indentLevel, 0, "Failed outdent for \(style)")
            XCTAssertEqual(tv.currentParagraphs()[1].style, style, "Style should remain \(style) after outdent")
            XCTAssertEqual(tv.selectedRange(), NSRange(location: lineStart, length: 0), "Caret must stay at start on outdent for \(style)")

            // 2nd Backspace converts style -> .body while keeping caret at START (NOT jumping to end of line!)
            tv.deleteBackward(nil)
            XCTAssertEqual(tv.currentParagraphs()[1].style, .body, "Failed revert to body for \(style)")
            XCTAssertEqual(tv.currentParagraphs()[1].plainText, "Keep caret at start")
            XCTAssertEqual(tv.selectedRange(), NSRange(location: lineStart, length: 0), "Caret must stay at column 0 for \(style), NOT jump to end")
        }
    }

    func testEnterAndTabOnTrailingEmptyListItemSyncProperly() {
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .bulletList, runs: [TextRun(text: "First")], indentLevel: 0)
        ])
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))

        // Return -> empty trailing bullet
        tv.insertNewline(nil)
        XCTAssertEqual(tv.currentParagraphs().count, 2)
        XCTAssertEqual(tv.currentParagraphs()[1].style, .bulletList)
        XCTAssertEqual(tv.currentParagraphs()[1].indentLevel, 0)

        // Tab on empty trailing bullet -> persists indentLevel == 1
        tv.insertTab(nil)
        XCTAssertEqual(tv.currentParagraphs()[1].indentLevel, 1)
        XCTAssertEqual(tv.currentParagraphs()[1].style, .bulletList)

        // Return on indented empty trailing bullet -> outdents 1 -> 0 first
        tv.insertNewline(nil)
        XCTAssertEqual(tv.currentParagraphs().count, 2)
        XCTAssertEqual(tv.currentParagraphs()[1].style, .bulletList)
        XCTAssertEqual(tv.currentParagraphs()[1].indentLevel, 0)

        // Return again at indent 0 -> exits cleanly to `.body`
        tv.insertNewline(nil)
        XCTAssertEqual(tv.currentParagraphs().count, 2)
        XCTAssertEqual(tv.currentParagraphs()[1].style, .body)
        XCTAssertEqual(tv.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)
    }

    func testTripleClickSelectionDoesNotBleedIntoNextParagraph() {
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .body, runs: [TextRun(text: "Alpha")]),
            RichParagraph(style: .body, runs: [TextRun(text: "Beta")])
        ])
        // Select entire Line 0 including its trailing `\n` (UTF-16 range 0..<6, where Line 1 starts at 6)
        tv.setSelectedRange(NSRange(location: 0, length: 6))
        tv.applyCommand(.indent)

        let paras = tv.currentParagraphs()
        XCTAssertEqual(paras[0].indentLevel, 1, "Selected Line 0 must indent")
        XCTAssertEqual(paras[1].indentLevel, 0, "Unselected Line 1 must NOT be affected by triple-click selection on Line 0")
    }

    // MARK: - 2. Copy / Cut / Paste Inline & Multi-Line Hygiene (Zero Scrambling, Zero Leaked Block Style)

    func testCopyPartialSubstringFromNumberedListAndTitlePastesInlineAtExactCaret() {
        let delegate = UndoForwardingDelegate()
        let initial: [RichParagraph] = [
            RichParagraph(style: .title, runs: [TextRun(text: "ADE 设计哲学")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "基础工作节点上下文干净")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "工作是下级，上级是验收")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "提供全套CLI接口，和API说明文档")]),
            RichParagraph(style: .body, runs: [TextRun(text: "")])
        ]
        let tv = makeEditor(paragraphs: initial, delegate: delegate)

        var splicedDocumentCount = 0
        tv.onPasteParsedDocument = { _ in splicedDocumentCount += 1 }

        let pb = NSPasteboard(name: NSPasteboard.Name("AexusTest-InlineCopy-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }

        // 1. Copy "基础工作节点" from numbered list item 1
        let fullStr = tv.textStorage!.string as NSString
        let copyRange = fullStr.range(of: "基础工作节点")
        XCTAssertNotEqual(copyRange.location, NSNotFound)
        tv.setSelectedRange(copyRange)
        tv.copySelection(to: pb)

        // Paste into MIDDLE of numbered list item 3 right after "提供全套CLI接口，"
        let anchorRange = fullStr.range(of: "提供全套CLI接口，")
        let pasteCaret = NSMaxRange(anchorRange)
        tv.setSelectedRange(NSRange(location: pasteCaret, length: 0))

        delegate.customUndoManager.beginUndoGrouping()
        XCTAssertTrue(tv.pasteFromPasteboard(pb))
        delegate.customUndoManager.endUndoGrouping()

        XCTAssertEqual(splicedDocumentCount, 0, "Inline copy/paste must NEVER call onPasteParsedDocument/spliceDocument")
        let afterPaste = tv.currentParagraphs()
        XCTAssertEqual(afterPaste.count, 5, "Must NOT spawn an extra numbered list item")
        XCTAssertEqual(afterPaste[3].style, .numberedList)
        XCTAssertEqual(afterPaste[3].plainText, "提供全套CLI接口，基础工作节点和API说明文档")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: pasteCaret + ("基础工作节点" as NSString).length, length: 0))

        // Undo (`⌘Z`) cleanly restores item 3!
        delegate.customUndoManager.undo()
        XCTAssertEqual(tv.currentParagraphs()[3].plainText, "提供全套CLI接口，和API说明文档")

        // 2. Copy "ADE 设计哲学" from `.title` and paste onto empty `.body` line -> MUST stay `.body`!
        let titleRange = (tv.textStorage!.string as NSString).range(of: "ADE 设计哲学")
        tv.setSelectedRange(titleRange)
        tv.copySelection(to: pb)

        let emptyBodyEnd = tv.textStorage!.length
        tv.setSelectedRange(NSRange(location: emptyBodyEnd, length: 0))
        delegate.customUndoManager.beginUndoGrouping()
        XCTAssertTrue(tv.pasteFromPasteboard(pb))
        delegate.customUndoManager.endUndoGrouping()

        let afterTitlePaste = tv.currentParagraphs()
        XCTAssertEqual(afterTitlePaste.count, 5)
        XCTAssertEqual(afterTitlePaste[4].style, .body, "Pasting single-line snippet copied from Title must NOT turn destination body line into Title")
        XCTAssertEqual(afterTitlePaste[4].plainText, "ADE 设计哲学")
        XCTAssertFalse(afterTitlePaste[4].runs[0].isBold)
    }

    func testMultiLineCopyPasteSplitsAtExactCaretReplacesSelectionAndUndoes() {
        let delegate = UndoForwardingDelegate()
        let initial: [RichParagraph] = [
            RichParagraph(style: .numberedList, runs: [TextRun(text: "第一行内容")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "第二行内容")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "前面OLD后面")])
        ]
        let tv = makeEditor(paragraphs: initial, delegate: delegate)

        var splicedDocumentCount = 0
        tv.onPasteParsedDocument = { _ in splicedDocumentCount += 1 }

        let pb = NSPasteboard(name: NSPasteboard.Name("AexusTest-MultiCopy-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }

        // Select "内容\n第二行" spanning two numbered lines
        let ns = tv.textStorage!.string as NSString
        let start = ns.range(of: "内容").location
        let end = NSMaxRange(ns.range(of: "第二行"))
        tv.setSelectedRange(NSRange(location: start, length: end - start))
        tv.copySelection(to: pb)

        // Select "OLD" in item 3 and paste!
        let oldRange = ns.range(of: "OLD")
        tv.setSelectedRange(oldRange)
        delegate.customUndoManager.beginUndoGrouping()
        XCTAssertTrue(tv.pasteFromPasteboard(pb))
        delegate.customUndoManager.endUndoGrouping()

        XCTAssertEqual(splicedDocumentCount, 0)
        let after = tv.currentParagraphs()
        XCTAssertEqual(after.count, 4)
        XCTAssertEqual(after[2].plainText, "前面内容")
        XCTAssertEqual(after[3].plainText, "第二行后面")
        XCTAssertNotEqual(after[2].id, after[3].id, "Split lines must have distinct UUIDs")

        // Caret must sit right between "第二行" and "后面"
        let updatedStr = tv.textStorage!.string as NSString
        let expectedCaret = updatedStr.range(of: "后面").location
        XCTAssertEqual(tv.selectedRange(), NSRange(location: expectedCaret, length: 0))

        // Undo restores "前面OLD后面" cleanly
        delegate.customUndoManager.undo()
        let undone = tv.currentParagraphs()
        XCTAssertEqual(undone.count, 3)
        XCTAssertEqual(undone[2].plainText, "前面OLD后面")
        XCTAssertEqual(tv.selectedRange(), oldRange)
    }

    func testExternalRTFHTMLFalsePositiveMarkdownAndCodeBlockPasteSanitization() throws {
        // 1. RTF-only pasteboard (no .string) with huge font & hardcoded red color -> pasted cleanly matching destination style
        let tv = makeEditor(paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "Start ")])])
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))

        let rtfPB = NSPasteboard(name: NSPasteboard.Name("AexusTest-RTFOnly-\(UUID().uuidString)"))
        defer { rtfPB.releaseGlobally() }
        rtfPB.clearContents()
        let foreignAttr = NSAttributedString(string: "Clean Text", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 42),
            .foregroundColor: NSColor.systemRed,
            .backgroundColor: NSColor.systemYellow
        ])
        let rtfData = try foreignAttr.data(
            from: NSRange(location: 0, length: foreignAttr.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        rtfPB.setData(rtfData, forType: .rtf)
        XCTAssertTrue(tv.pasteFromPasteboard(rtfPB))
        let afterRTF = tv.currentParagraphs()
        XCTAssertEqual(afterRTF.count, 1)
        XCTAssertEqual(afterRTF[0].plainText, "Start Clean Text")
        XCTAssertNil(afterRTF[0].runs.first?.textColorHex)
        XCTAssertEqual(afterRTF[0].runs.first?.fontSizeDelta ?? 0, 0)

        // 2. HTML-only pasteboard reports importable
        let htmlPB = NSPasteboard(name: NSPasteboard.Name("AexusTest-HTMLOnly-\(UUID().uuidString)"))
        defer { htmlPB.releaseGlobally() }
        htmlPB.clearContents()
        htmlPB.setData(Data("<p><b>Hello</b> HTML</p>".utf8), forType: .html)
        XCTAssertTrue(AppleNotesTextView.pasteboardHasImportableContent(htmlPB))

        // 3. Math expression `2*x + 3*y` and shell `$PATH:$HOME` MUST NOT trigger false-positive Markdown/LaTeX
        XCTAssertFalse(ImportExportService.looksLikeMarkdownOrLaTeX("2*x + 3*y"))
        XCTAssertFalse(ImportExportService.looksLikeMarkdownOrLaTeX("$PATH:$HOME"))
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("**bold** and $a^2 + b^2 = c^2$"))

        // 4. Single-line `# comment` pasted mid-sentence MUST stay inline plain text (NOT turn into `.title`)
        let midTV = makeEditor(paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "Run now")])])
        midTV.setSelectedRange(NSRange(location: 4, length: 0))
        let hashPB = NSPasteboard(name: NSPasteboard.Name("AexusTest-Hash-\(UUID().uuidString)"))
        defer { hashPB.releaseGlobally() }
        hashPB.clearContents()
        hashPB.setString("# comment ", forType: .string)
        XCTAssertTrue(midTV.pasteFromPasteboard(hashPB))
        XCTAssertEqual(midTV.currentParagraphs().count, 1)
        XCTAssertEqual(midTV.currentParagraphs()[0].style, .body)
        XCTAssertEqual(midTV.currentParagraphs()[0].plainText, "Run # comment now")

        // 5. Pasting Markdown inside a `.monostyled` code block MUST stay verbatim `.monostyled` code
        let codeTV = makeEditor(paragraphs: [RichParagraph(style: .monostyled, runs: [TextRun(text: "")], codeLanguage: "python")])
        let codePB = NSPasteboard(name: NSPasteboard.Name("AexusTest-Code-\(UUID().uuidString)"))
        defer { codePB.releaseGlobally() }
        codePB.clearContents()
        codePB.setString("# python comment\nx = 2*a + 3*b\n---", forType: .string)
        XCTAssertTrue(codeTV.pasteFromPasteboard(codePB))
        let codeParas = codeTV.currentParagraphs()
        XCTAssertEqual(codeParas.count, 3)
        XCTAssertTrue(codeParas.allSatisfy { $0.style == .monostyled })
        XCTAssertEqual(codeParas.map(\.plainText), ["# python comment", "x = 2*a + 3*b", "---"])

        // 6. Normal webpage URL + incidental TIFF preview MUST NOT be hijacked as an image attachment
        let urlPB = NSPasteboard(name: NSPasteboard.Name("AexusTest-URL-\(UUID().uuidString)"))
        defer { urlPB.releaseGlobally() }
        urlPB.clearContents()
        urlPB.setString("https://apple.com", forType: .string)
        let img = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        if let tiff = img.tiffRepresentation {
            urlPB.setData(tiff, forType: .tiff)
        }
        XCTAssertNil(AppleNotesTextView.extractImageData(from: urlPB))
    }

    // MARK: - 3. Split-Line Formatting, Cross-Style Merges, Forward Delete, Tags, IME & Undo

    func testSplitCheckedChecklistPreservesInlineBoldAndClearsStrikethrough() {
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .checklist, runs: [
                TextRun(text: "Buy milk and "),
                TextRun(text: "eggs", isBold: true)
            ], isChecked: true)
        ])
        let splitLoc = ("Buy milk " as NSString).length
        tv.setSelectedRange(NSRange(location: splitLoc, length: 0))
        tv.insertNewline(nil)

        let paras = tv.currentParagraphs()
        XCTAssertEqual(paras.count, 2)
        XCTAssertTrue(paras[0].isChecked)
        XCTAssertFalse(paras[1].isChecked, "Split child checklist item must start unchecked")
        XCTAssertTrue(paras[1].runs.contains(where: { $0.text == "eggs" && $0.isBold }), "Inline bold must survive Enter split")
        XCTAssertTrue(paras[1].runs.allSatisfy { !$0.isStrikethrough }, "Unchecked split checklist item must NOT retain strikethrough")
    }

    func testCrossStyleBackspaceAndForwardDeleteHarmonizeParagraphAndProtectCollapsedHeadings() {
        // 1. Backspace merging `.title` onto `.body` harmonizes font/style cleanly
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .body, runs: [TextRun(text: "Hello")]),
            RichParagraph(style: .title, runs: [TextRun(text: "World")])
        ])
        let infos = RichNoteConverter.paragraphInfos(in: tv.textStorage!)
        tv.setSelectedRange(NSRange(location: infos[1].contentRange.location, length: 0))
        tv.deleteBackward(nil)

        let merged = tv.currentParagraphs()
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].style, .body)
        XCTAssertEqual(merged[0].plainText, "HelloWorld")
        let lastStyle = tv.textStorage!.attribute(.aexusParagraphStyle, at: tv.textStorage!.length - 1, effectiveRange: nil) as? String
        XCTAssertEqual(lastStyle, ParagraphStyle.body.rawValue, "Merged tail must harmonize to Paragraph 0's `.body` style")

        // 2. Forward Delete at end of collapsed heading MUST NOT splice hidden body onto heading
        let foldTV = makeEditor(paragraphs: [
            RichParagraph(style: .heading, runs: [TextRun(text: "Section")], isCollapsed: true),
            RichParagraph(style: .body, runs: [TextRun(text: "Hidden secret")])
        ])
        let foldInfos = RichNoteConverter.paragraphInfos(in: foldTV.textStorage!)
        foldTV.setSelectedRange(NSRange(location: NSMaxRange(foldInfos[0].contentRange), length: 0))
        foldTV.deleteForward(nil)
        XCTAssertEqual(foldTV.currentParagraphs().count, 2, "Forward Delete at end of collapsed heading must protect hidden section")
        XCTAssertEqual(foldTV.currentParagraphs()[0].plainText, "Section")
        XCTAssertEqual(foldTV.currentParagraphs()[1].plainText, "Hidden secret")
    }

    func testInsertTextStripsTransientTagAndLinkAttributesAndGuardsChineseIME() {
        let tv = makeEditor(paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "")])])

        // Insert a tag then type normal text directly adjacent -> normal text must NOT inherit `.aexusTagName` or golden color
        tv.insertTag("swift")
        tv.insertText("normal", replacementRange: tv.selectedRange())
        let runs = tv.currentParagraphs()[0].runs
        XCTAssertTrue(runs.contains(where: { $0.tagName == "swift" }))
        XCTAssertTrue(runs.contains(where: { $0.text.contains("normal") && $0.tagName == nil }))

        // Simulate active Chinese Pinyin IME marked text (`hasMarkedText() == true`)
        let imeTV = makeEditor(paragraphs: [RichParagraph(style: .numberedList, runs: [TextRun(text: "")])])
        imeTV.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(imeTV.hasMarkedText())

        // Calling handleTextDidChange during marked text must NOT clear marked text or mutate style
        imeTV.handleTextDidChange()
        XCTAssertTrue(imeTV.hasMarkedText())
        XCTAssertEqual(imeTV.string, "nihao")
    }

    func testUndoRedoForInlineFormattingAndParagraphStyleOperations() {
        let delegate = UndoForwardingDelegate()
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .body, runs: [TextRun(text: "Undo me")])
        ], delegate: delegate)

        tv.setSelectedRange(NSRange(location: 0, length: 4)) // "Undo"
        delegate.customUndoManager.beginUndoGrouping()
        tv.applyCommand(.bold)
        delegate.customUndoManager.endUndoGrouping()
        XCTAssertTrue(tv.currentParagraphs()[0].runs[0].isBold)

        delegate.customUndoManager.undo()
        XCTAssertFalse(tv.currentParagraphs()[0].runs[0].isBold)

        delegate.customUndoManager.redo()
        XCTAssertTrue(tv.currentParagraphs()[0].runs[0].isBold)

        // Paragraph style change + Undo + Redo
        delegate.customUndoManager.beginUndoGrouping()
        tv.applyCommand(.numberedList)
        delegate.customUndoManager.endUndoGrouping()
        XCTAssertEqual(tv.currentParagraphs()[0].style, .numberedList)

        delegate.customUndoManager.undo()
        XCTAssertEqual(tv.currentParagraphs()[0].style, .body)

        delegate.customUndoManager.redo()
        XCTAssertEqual(tv.currentParagraphs()[0].style, .numberedList)
    }

    func testDedicatedUndoManagerCmdZCmdYShiftCmdZAndExactLine1ToLine2CopyPasteWithoutSpawningLine3() throws {
        // Real-app setup: NO custom test delegate (relies on AppleNotesTextView's built-in dedicatedUndoManager!)
        let tv = AppleNotesTextView.makeTextKit1TextView(frame: NSRect(x: 0, y: 0, width: 720, height: 320))
        tv.isEditable = true
        tv.loadParagraphs([
            RichParagraph(style: .numberedList, runs: [TextRun(text: "你好，这是一个测试")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "测试第二天")])
        ], settings: AppSettings(), resetSelection: true)

        XCTAssertNotNil(tv.undoManager, "AppleNotesTextView must always provide a non-nil dedicated UndoManager even without a custom delegate")
        tv.undoManager?.groupsByEvent = false

        let pb = NSPasteboard(name: NSPasteboard.Name("AexusTest-ExactUserRepro-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }

        // Case A: Copy Line 1 INCLUDING trailing `\n` (drag past end of line / triple-click!)
        let ns1 = tv.textStorage!.string as NSString
        let line1WithNewline = NSRange(location: 0, length: ("你好，这是一个测试\n" as NSString).length)
        XCTAssertEqual(ns1.substring(with: line1WithNewline), "你好，这是一个测试\n")
        tv.setSelectedRange(line1WithNewline)
        tv.copySelection(to: pb)

        // Place caret at the END of Line 2 (`2. 测试第二天|`) and paste!
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))
        tv.undoManager?.beginUndoGrouping()
        XCTAssertTrue(tv.pasteFromPasteboard(pb))
        tv.undoManager?.endUndoGrouping()

        // MUST still be ONLY 2 items (NO phantom item `3.`!) and Line 2 must have the pasted text inline at the end!
        let afterPaste = tv.currentParagraphs()
        XCTAssertEqual(afterPaste.count, 2, "Pasting single copied Line 1 after Line 2 must NEVER create a 3rd numbered item")
        XCTAssertEqual(afterPaste[0].plainText, "你好，这是一个测试")
        XCTAssertEqual(afterPaste[1].plainText, "测试第二天你好，这是一个测试")
        XCTAssertEqual(afterPaste[1].style, .numberedList)
        XCTAssertEqual(tv.selectedRange(), NSRange(location: tv.textStorage!.length, length: 0))

        // Verify `⌘Z` (Undo) via `undo(nil)` cleanly reverts Line 2 back to `"测试第二天"`
        XCTAssertTrue(tv.undoManager?.canUndo == true)
        tv.undo(nil)
        XCTAssertEqual(tv.currentParagraphs().count, 2)
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天")

        // Verify `⌘Y` / `⇧⌘Z` (Redo) via `redo(nil)` cleanly restores `"测试第二天你好，这是一个测试"`
        XCTAssertTrue(tv.undoManager?.canRedo == true)
        tv.redo(nil)
        XCTAssertEqual(tv.currentParagraphs().count, 2)
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天你好，这是一个测试")

        // Verify `performKeyEquivalent` with physical `⌘Z` and `⌘Y` inside a real offscreen NSWindow!
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 720, height: 320),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(tv)
        window.makeFirstResponder(tv)
        defer {
            tv.removeFromSuperview()
            window.close()
        }

        let cmdZ = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "z",
            charactersIgnoringModifiers: "z",
            isARepeat: false,
            keyCode: 6
        ))
        XCTAssertTrue(tv.performKeyEquivalent(with: cmdZ), "⌘Z must be handled directly by AppleNotesTextView")
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天")

        let cmdY = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "y",
            charactersIgnoringModifiers: "y",
            isARepeat: false,
            keyCode: 16
        ))
        XCTAssertTrue(tv.performKeyEquivalent(with: cmdY), "⌘Y must redo directly in AppleNotesTextView")
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天你好，这是一个测试")

        // Also test `⇧⌘Z` Redo after another `⌘Z`
        XCTAssertTrue(tv.performKeyEquivalent(with: cmdZ))
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天")
        let shiftCmdZ = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "Z",
            charactersIgnoringModifiers: "z",
            isARepeat: false,
            keyCode: 6
        ))
        XCTAssertTrue(tv.performKeyEquivalent(with: shiftCmdZ), "⇧⌘Z must redo directly in AppleNotesTextView")
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天你好，这是一个测试")

        // Also test native typing Undo + Redo with dedicatedUndoManager!
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))
        tv.undoManager?.beginUndoGrouping()
        tv.insertText("！", replacementRange: tv.selectedRange())
        tv.undoManager?.endUndoGrouping()
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天你好，这是一个测试！")

        XCTAssertTrue(tv.performKeyEquivalent(with: cmdZ))
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天你好，这是一个测试")

        XCTAssertTrue(tv.performKeyEquivalent(with: cmdY))
        XCTAssertEqual(tv.currentParagraphs()[1].plainText, "测试第二天你好，这是一个测试！")
    }

    func testReturnAfterTitleAlwaysTransitionsToBodyEvenWithExistingBlankLineTrailingSpaceClickOrBackspace() {
        // 1. Note created with initialTitle (`[Title("AGENTS.md"), Body("")]`, so storage is `"AGENTS.md\n"` where `\n` has `.title`!)
        // Pressing Return at end of `"AGENTS.md"` MUST create a `.body` line — NEVER a `.title` line!
        let tv1 = makeEditor(paragraphs: [
            RichParagraph(style: .title, runs: [TextRun(text: "AGENTS.md")]),
            RichParagraph(style: .body, runs: [TextRun(text: "")])
        ])
        let titleEnd = ("AGENTS.md" as NSString).length
        tv1.setSelectedRange(NSRange(location: titleEnd, length: 0))
        tv1.insertNewline(nil)

        let parasAfterEnter = tv1.currentParagraphs()
        XCTAssertEqual(parasAfterEnter.count, 3)
        XCTAssertEqual(parasAfterEnter[0].style, .title)
        XCTAssertEqual(parasAfterEnter[1].style, .body, "Inserted line right below Title must be `.body`, NOT `.title`!")
        XCTAssertEqual(parasAfterEnter[2].style, .body)
        XCTAssertEqual(tv1.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)

        // Typing on that inserted line MUST be normal body font, not 26pt bold Title!
        tv1.insertText("正文内容", replacementRange: tv1.selectedRange())
        let afterType = tv1.currentParagraphs()
        XCTAssertEqual(afterType[1].style, .body)
        XCTAssertEqual(afterType[1].plainText, "正文内容")

        // 2. Single-line Title `"AGENTS.md"` -> Return -> click blank space below (`setSelectedRange(end)`)
        // -> type Chinese IME / text -> MUST remain `.body`!
        let tv2 = makeEditor(paragraphs: [
            RichParagraph(style: .title, runs: [TextRun(text: "AGENTS.md")])
        ])
        tv2.setSelectedRange(NSRange(location: tv2.textStorage!.length, length: 0))
        tv2.insertNewline(nil)
        // Simulate clicking empty space below note (focusOrAppendTrailingRichText calls setSelectedRange(end, 0))
        tv2.setSelectedRange(NSRange(location: tv2.textStorage!.length, length: 0))
        XCTAssertEqual(tv2.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)

        // Type 'x', then Backspace to empty line 1, then start Chinese IME & commit -> MUST stay `.body` (never snap to `.title`!)
        tv2.insertText("x", replacementRange: tv2.selectedRange())
        XCTAssertEqual(tv2.currentParagraphs()[1].style, .body)
        tv2.deleteBackward(nil)
        XCTAssertEqual(tv2.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)
        XCTAssertEqual(tv2.currentParagraphs()[1].style, .body)
        tv2.setMarkedText("ceshi", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(tv2.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)
        tv2.insertText("测试", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(tv2.currentParagraphs()[1].style, .body)
        XCTAssertEqual(tv2.currentParagraphs()[1].plainText, "测试")

        // 3. Title with trailing space `"AGENTS.md "` -> Return before space -> MUST still transition to `.body`!
        let tv3 = makeEditor(paragraphs: [
            RichParagraph(style: .title, runs: [TextRun(text: "AGENTS.md ")])
        ])
        tv3.setSelectedRange(NSRange(location: ("AGENTS.md" as NSString).length, length: 0))
        tv3.insertNewline(nil)
        XCTAssertEqual(tv3.currentParagraphs()[1].style, .body)
        XCTAssertEqual(tv3.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)

        // 4. Undo (`⌘Z`) back to empty trailing line below Title and Option+Return (`insertNewlineIgnoringFieldEditor`)
        // MUST NEVER revert the empty line below Title back to `.title`!
        let tv4 = makeEditor(paragraphs: [
            RichParagraph(style: .title, runs: [TextRun(text: "AGENTS.md")])
        ])
        tv4.undoManager?.groupsByEvent = false
        tv4.setSelectedRange(NSRange(location: tv4.textStorage!.length, length: 0))
        tv4.undoManager?.beginUndoGrouping()
        tv4.insertNewlineIgnoringFieldEditor(nil)
        tv4.undoManager?.endUndoGrouping()
        XCTAssertEqual(tv4.currentParagraphs()[1].style, .body)

        tv4.undoManager?.beginUndoGrouping()
        tv4.insertText("abc", replacementRange: tv4.selectedRange())
        tv4.undoManager?.endUndoGrouping()
        XCTAssertEqual(tv4.currentParagraphs()[1].style, .body)

        // Undo deleting "abc" back to `"AGENTS.md\n"` -> MUST remain `.body`, NOT snap to `.title`!
        tv4.undo(nil)
        XCTAssertEqual(tv4.currentParagraphs()[1].style, .body)
        XCTAssertEqual(tv4.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)

        // 5. `insertParagraphSeparator`, IME cancel (`setMarkedText` -> clear), and Forward Delete
        // on the empty line below Title MUST keep `.body`!
        let tv5 = makeEditor(paragraphs: [
            RichParagraph(style: .title, runs: [TextRun(text: "AGENTS.md")])
        ])
        tv5.setSelectedRange(NSRange(location: tv5.textStorage!.length, length: 0))
        tv5.insertParagraphSeparator(nil)
        XCTAssertEqual(tv5.currentParagraphs()[1].style, .body)

        tv5.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        tv5.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        tv5.handleTextDidChange()
        XCTAssertEqual(tv5.currentParagraphs()[1].style, .body)
        XCTAssertEqual(tv5.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)

        tv5.insertText("x", replacementRange: tv5.selectedRange())
        tv5.setSelectedRange(NSRange(location: tv5.textStorage!.length - 1, length: 0))
        tv5.deleteForward(nil)
        XCTAssertEqual(tv5.currentParagraphs()[1].style, .body)
        XCTAssertEqual(tv5.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)
    }

    func testNewEmptyDocumentDefaultsToBodyFontSize() {
        let settings = AppSettings()
        let emptyDoc = NoteDocument.empty()
        let firstParagraph: RichParagraph?
        if case .richText(_, let paragraphs) = emptyDoc.segments.first {
            firstParagraph = paragraphs.first
        } else {
            firstParagraph = nil
        }
        XCTAssertEqual(firstParagraph?.style, .body)

        let tv = makeEditor(paragraphs: [firstParagraph ?? RichParagraph(style: .body, runs: [TextRun(text: "")])], settings: settings)
        let expectedBodyFont = RichNoteConverter.baseFont(for: .body, settings: settings)
        let actualFont = tv.typingAttributes[.font] as? NSFont
        XCTAssertEqual(tv.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)
        XCTAssertEqual(actualFont?.pointSize ?? 0, expectedBodyFont.pointSize, accuracy: 0.01)
    }

    func testSelectAllDeleteOnTitleNoteResetsTypingAttributesToBody() {
        let settings = AppSettings()
        XCTAssertEqual(settings.newNoteStartsWith, .body)

        // 1. Select-All + Delete on a `.title` note resets typingAttributes to `.body`
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .title, runs: [TextRun(text: "Legacy Title Note")])
        ], settings: settings)
        XCTAssertEqual(tv.currentParagraphs()[0].style, .title)

        tv.setSelectedRange(NSRange(location: 0, length: tv.textStorage!.length))
        tv.deleteBackward(nil)

        XCTAssertEqual(tv.textStorage?.length, 0)
        XCTAssertEqual(tv.typingAttributes[.aexusParagraphStyle] as? String, ParagraphStyle.body.rawValue)
        XCTAssertEqual(tv.currentParagraphs()[0].style, .body)

        // 2. Backspace at column 0 on a `.title` line downgrades it to `.body`
        let tv2 = makeEditor(paragraphs: [
            RichParagraph(style: .title, runs: [TextRun(text: "Heading Text")])
        ], settings: settings)
        tv2.setSelectedRange(NSRange(location: 0, length: 0))
        tv2.deleteBackward(nil)
        XCTAssertEqual(tv2.currentParagraphs()[0].style, .body)
        XCTAssertEqual(tv2.currentParagraphs()[0].plainText, "Heading Text")
    }
}
