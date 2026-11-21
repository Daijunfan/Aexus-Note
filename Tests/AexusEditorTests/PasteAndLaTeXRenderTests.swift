import XCTest
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import AexusCore
@testable import AexusEditor

@MainActor
final class PasteAndLaTeXRenderTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusPasteLatexTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeTestPNGData(width: Int = 32, height: Int = 24) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "Test", code: 1)
        }
        ctx.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = ctx.makeImage() else {
            throw NSError(domain: "Test", code: 2)
        }
        let mutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutable as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "Test", code: 3)
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return mutable as Data
    }

    func testLaTeXParserAndNativeRetinaRendererLightAndDark() {
        let expressions = [
            #"E = mc^2"#,
            #"x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}"#,
            #"\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}"#,
            #"\sum_{i=1}^{n} i^2 = \frac{n(n+1)(2n+1)}{6}"#,
            #"\begin{pmatrix} \alpha & \beta \\ \gamma & \delta \end{pmatrix}"#,
            #"f(x) = \begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}"#,
            #"\hat{x} + \vec{v} + \overline{AB} \in \mathbb{R}^n"#,
            #"\left( \frac{1 + x}{1 - x} \right)^3"#
        ]

        for expr in expressions {
            let ast = LaTeXParser.parse(expr)
            if case .empty = ast {
                XCTFail("AST unexpectedly empty for: \(expr)")
            }

            let light = LaTeXMathRenderer.render(expression: expr, fontSize: 18, displayMode: true, isDark: false)
            XCTAssertGreaterThan(light.size.width, 8, "Width too small for \(expr)")
            XCTAssertGreaterThan(light.size.height, 8, "Height too small for \(expr)")
            XCTAssertGreaterThan(light.ascent, 0)
            XCTAssertFalse(light.image.representations.isEmpty)

            let dark = LaTeXMathRenderer.render(expression: expr, fontSize: 18, displayMode: false, isDark: true)
            XCTAssertGreaterThan(dark.size.width, 8)
            XCTAssertGreaterThan(dark.size.height, 8)
        }
    }

    func testRichNoteConverterInlineLaTeXRoundTrip() {
        let paragraphs = [
            RichParagraph(style: .body, runs: [
                TextRun(text: "Euler's identity "),
                TextRun(text: #"e^{i\pi} + 1 = 0"#, latexExpression: #"e^{i\pi} + 1 = 0"#),
                TextRun(text: " is elegant.")
            ])
        ]

        let attr = RichNoteConverter.toAttributedString(from: paragraphs, settings: AppSettings())
        // Verify attachment exists in rendered NSAttributedString
        var foundAttachment: LaTeXInlineAttachment?
        attr.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attr.length), options: []) { val, _, _ in
            if let att = val as? LaTeXInlineAttachment {
                foundAttachment = att
            }
        }
        XCTAssertEqual(foundAttachment?.expression, #"e^{i\pi} + 1 = 0"#)

        // Round-trip back to [RichParagraph]
        let recovered = RichNoteConverter.toParagraphs(from: attr)
        XCTAssertEqual(recovered.count, 1)
        XCTAssertEqual(recovered[0].runs.count, 3)
        XCTAssertEqual(recovered[0].runs[0].text, "Euler's identity ")
        XCTAssertNil(recovered[0].runs[0].latexExpression)
        XCTAssertEqual(recovered[0].runs[1].latexExpression, #"e^{i\pi} + 1 = 0"#)
        XCTAssertEqual(recovered[0].runs[2].text, " is elegant.")
    }

    func testMarkdownSmartInputInlineLaTeXAndCurrencyGuard() {
        let storage = NSTextStorage()
        let base = RichNoteConverter.baseAttributes(for: .body, settings: AppSettings())

        // 1. Valid inline $E = mc^2$
        storage.setAttributedString(NSAttributedString(string: "Formula $E = mc^2$", attributes: base))
        let newCaret = MarkdownSmartInput.applyInlineLaTeX(
            in: storage,
            paragraphRange: NSRange(location: 0, length: storage.length),
            caretLocation: storage.length
        )
        XCTAssertNotNil(newCaret)
        let recovered = RichNoteConverter.toParagraphs(from: storage)
        XCTAssertTrue(recovered[0].runs.contains(where: { $0.latexExpression == "E = mc^2" }))

        // 2. Valid inline \(\alpha + \beta\)
        storage.setAttributedString(NSAttributedString(string: #"Sum \(\alpha + \beta\)"#, attributes: base))
        let parenCaret = MarkdownSmartInput.applyInlineLaTeX(
            in: storage,
            paragraphRange: NSRange(location: 0, length: storage.length),
            caretLocation: storage.length
        )
        XCTAssertNotNil(parenCaret)
        let recoveredParen = RichNoteConverter.toParagraphs(from: storage)
        XCTAssertTrue(recoveredParen[0].runs.contains(where: { $0.latexExpression == #"\alpha + \beta"# }))

        // 3. Currency `$100 and $200` MUST NOT trigger LaTeX
        storage.setAttributedString(NSAttributedString(string: "Price $100 and $", attributes: base))
        XCTAssertNil(MarkdownSmartInput.applyInlineLaTeX(
            in: storage,
            paragraphRange: NSRange(location: 0, length: storage.length),
            caretLocation: storage.length
        ))

        // 4. Display `$$` MUST NOT trigger inline LaTeX
        storage.setAttributedString(NSAttributedString(string: "$$", attributes: base))
        XCTAssertNil(MarkdownSmartInput.applyInlineLaTeX(
            in: storage,
            paragraphRange: NSRange(location: 0, length: storage.length),
            caretLocation: storage.length
        ))
    }

    func testClipboardImagePastePNGTIFFFinderFileAndRTFGuard() throws {
        let store = AttachmentStore(baseURL: tempDir)
        let noteId = UUID()
        let textView = AppleNotesTextView.makeTextKit1TextView()
        textView.noteId = noteId
        textView.attachmentStore = store
        textView.isEditable = true
        textView.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "")])], settings: AppSettings())

        var addedAttachments: [Attachment] = []
        textView.onAttachmentAdded = { attachment in
            addedAttachments.append(attachment)
        }

        let pngData = try makeTestPNGData()

        // 1. Screenshot / PNG-only clipboard paste
        let pngPB = NSPasteboard(name: NSPasteboard.Name("AexusTest-PNG-\(UUID().uuidString)"))
        defer { pngPB.releaseGlobally() }
        pngPB.clearContents()
        pngPB.setData(pngData, forType: .png)

        XCTAssertTrue(AppleNotesTextView.pasteboardHasImportableContent(pngPB))
        XCTAssertTrue(textView.pasteFromPasteboard(pngPB))
        XCTAssertEqual(addedAttachments.count, 1)
        XCTAssertEqual(addedAttachments[0].kind, .image)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(for: addedAttachments[0]).path))

        // 2. TIFF clipboard paste (e.g., Preview / Safari / WeChat copy) -> converted cleanly to PNG
        let tiffPB = NSPasteboard(name: NSPasteboard.Name("AexusTest-TIFF-\(UUID().uuidString)"))
        defer { tiffPB.releaseGlobally() }
        tiffPB.clearContents()
        let nsImg = try XCTUnwrap(NSImage(data: pngData))
        let tiffData = try XCTUnwrap(nsImg.tiffRepresentation)
        tiffPB.setData(tiffData, forType: .tiff)
        tiffPB.setString("https://example.com/photo.png", forType: .string) // browser image URL in string

        XCTAssertTrue(textView.pasteFromPasteboard(tiffPB))
        XCTAssertEqual(addedAttachments.count, 2)
        XCTAssertEqual(addedAttachments[1].kind, .image)
        XCTAssertEqual(addedAttachments[1].mimeType, "image/png")

        // 3. Finder copied image file URL -> imports original file
        let sampleFile = tempDir.appendingPathComponent("diagram.png")
        try pngData.write(to: sampleFile)
        let filePB = NSPasteboard(name: NSPasteboard.Name("AexusTest-File-\(UUID().uuidString)"))
        defer { filePB.releaseGlobally() }
        filePB.clearContents()
        filePB.writeObjects([sampleFile as NSURL])
        filePB.setData(tiffData, forType: .tiff) // Finder also places an icon TIFF alongside file URL

        XCTAssertTrue(textView.pasteFromPasteboard(filePB))
        XCTAssertEqual(addedAttachments.count, 3)
        XCTAssertEqual(addedAttachments[2].filename, "diagram.png")

        // 4. Rich multi-line text with RTF + incidental preview TIFF MUST paste text, NOT hijack as image
        let rtfPB = NSPasteboard(name: NSPasteboard.Name("AexusTest-RTF-\(UUID().uuidString)"))
        defer { rtfPB.releaseGlobally() }
        rtfPB.clearContents()
        let richText = NSAttributedString(string: "Line one from Pages\nLine two from Pages")
        let rtfData = try richText.data(from: NSRange(location: 0, length: richText.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        rtfPB.setData(rtfData, forType: .rtf)
        rtfPB.setString(richText.string, forType: .string)
        rtfPB.setData(tiffData, forType: .tiff)

        XCTAssertNil(AppleNotesTextView.extractImageData(from: rtfPB))
        XCTAssertTrue(textView.pasteFromPasteboard(rtfPB))
        XCTAssertEqual(addedAttachments.count, 3) // unchanged — pasted as text!
        XCTAssertTrue((textView.textStorage?.string ?? "").contains("Line one from Pages"))
    }

    func testClipboardMarkdownAndLaTeXPasteAndSplice() {
        let textView = AppleNotesTextView.makeTextKit1TextView()
        textView.isEditable = true
        textView.loadParagraphs([RichParagraph(style: .body, runs: [TextRun(text: "Intro ")])], settings: AppSettings())
        textView.setSelectedRange(NSRange(location: textView.textStorage?.length ?? 0, length: 0))

        // 1. Inline Markdown + LaTeX paste inserts directly into the current paragraph
        let inlinePB = NSPasteboard(name: NSPasteboard.Name("AexusTest-InlineMD-\(UUID().uuidString)"))
        defer { inlinePB.releaseGlobally() }
        inlinePB.clearContents()
        inlinePB.setString("**important** formula $a^2 + b^2 = c^2$", forType: .string)

        XCTAssertTrue(textView.pasteFromPasteboard(inlinePB))
        let inlineParas = textView.currentParagraphs()
        XCTAssertEqual(inlineParas.count, 1)
        XCTAssertTrue(inlineParas[0].runs.contains(where: { $0.text == "important" && $0.isBold }))
        XCTAssertTrue(inlineParas[0].runs.contains(where: { $0.latexExpression == "a^2 + b^2 = c^2" }))

        // 2. Multi-block Markdown document paste fires onPasteParsedDocument & splices cleanly
        var capturedParsed: NoteDocument?
        textView.onPasteParsedDocument = { doc in
            capturedParsed = doc
        }
        let docPB = NSPasteboard(name: NSPasteboard.Name("AexusTest-FullMD-\(UUID().uuidString)"))
        defer { docPB.releaseGlobally() }
        docPB.clearContents()
        docPB.setString("""
        # Spec Title

        $$
        F = ma
        $$

        | Key | Value |
        | --- | --- |
        | Status | Shipped |
        """, forType: .string)

        XCTAssertTrue(textView.pasteFromPasteboard(docPB))
        guard let parsed = capturedParsed else {
            XCTFail("Expected onPasteParsedDocument callback for multi-block Markdown paste")
            return
        }

        // Splice into a brand-new empty note: empty placeholder paragraph must be replaced cleanly!
        let initialSegId = UUID()
        var targetDoc = NoteDocument(segments: [
            .richText(id: initialSegId, paragraphs: [RichParagraph(style: .title, runs: [TextRun(text: "")])])
        ])
        NoteEditorView.spliceDocument(parsed, into: &targetDoc, atSegmentId: initialSegId, paragraphIndex: 0)

        // First segment keeps initialSegId and starts directly with "# Spec Title" (no blank leading paragraph!)
        if case .richText(let segId, let paras) = targetDoc.segments.first {
            XCTAssertEqual(segId, initialSegId)
            XCTAssertEqual(paras.first?.style, .title)
            XCTAssertEqual(paras.first?.plainText, "Spec Title")
        } else {
            XCTFail("Expected leading richText segment")
        }

        // Contains both the LaTeX display block and the GFM table block, plus a trailing richText block
        XCTAssertTrue(targetDoc.segments.contains(where: {
            if case .latex(_, let expr) = $0 { return expr == "F = ma" }
            return false
        }))
        XCTAssertTrue(targetDoc.segments.contains(where: {
            if case .table(_, let data) = $0 { return data.rows.count == 2 && data.rows[1] == ["Status", "Shipped"] }
            return false
        }))
        if case .richText = targetDoc.segments.last {
            // Trailing editable text block present
        } else {
            XCTFail("Expected trailing richText segment after block paste")
        }
    }
}
