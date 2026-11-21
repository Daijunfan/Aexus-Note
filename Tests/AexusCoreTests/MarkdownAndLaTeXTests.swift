import XCTest
@testable import AexusCore

final class MarkdownAndLaTeXTests: XCTestCase {
    func testGFMMarkdownFullParsingAndRoundTrip() {
        let service = ImportExportService()
        let markdown = """
        # Physics Notes

        ## Core Laws
        ### Energy & Momentum
        This has **bold**, *italic*, ***both***, `inlineCode`, ~~removed~~, ==highlighted==, and [Apple](https://apple.com).

        Einstein showed $E = mc^2$ and geometry gives \\(a^2 + b^2 = c^2\\), costing $100 and $200 total.

        $$
        \\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}
        $$

        \\[\\sum_{i=1}^{n} i^2 = \\frac{n(n+1)(2n+1)}{6}\\]

        | Quantity | Symbol | Unit |
        | :--- | :---: | ---: |
        | Energy | E | Joule |
        | Mass | m | kg |

        - [ ] Derive Lorentz factor
        - [x] Verify units
        - Bullet item
        1. Numbered step
        > Quoted principle

        ```swift
        let c = 299_792_458
        ```

        ---
        """

        let doc = service.parseMarkdown(markdown)

        // Verify block segments: richText, display latex #1, display latex #2, table, richText, divider
        let latexSegments = doc.segments.compactMap { seg -> String? in
            if case .latex(_, let expr) = seg { return expr }
            return nil
        }
        XCTAssertEqual(latexSegments.count, 2)
        XCTAssertTrue(latexSegments[0].contains(#"\int_{-\infty}^{\infty}"#))
        XCTAssertTrue(latexSegments[1].contains(#"\sum_{i=1}^{n}"#))

        let tables = doc.segments.compactMap { seg -> TableData? in
            if case .table(_, let data) = seg { return data }
            return nil
        }
        XCTAssertEqual(tables.count, 1)
        XCTAssertTrue(tables[0].hasHeaderRow)
        XCTAssertEqual(tables[0].rows.count, 3)
        XCTAssertEqual(tables[0].rows[0], ["Quantity", "Symbol", "Unit"])
        XCTAssertEqual(tables[0].rows[1], ["Energy", "E", "Joule"])
        XCTAssertEqual(tables[0].rows[2], ["Mass", "m", "kg"])

        let dividerCount = doc.segments.filter {
            if case .divider = $0 { return true }
            return false
        }.count
        XCTAssertEqual(dividerCount, 1)

        let allParagraphs = doc.segments.flatMap { seg -> [RichParagraph] in
            if case .richText(_, let paras) = seg { return paras }
            return []
        }

        // Headings
        XCTAssertEqual(allParagraphs.first?.style, .title)
        XCTAssertEqual(allParagraphs.first?.plainText, "Physics Notes")
        XCTAssertTrue(allParagraphs.contains(where: { $0.style == .heading && $0.plainText == "Core Laws" }))
        XCTAssertTrue(allParagraphs.contains(where: { $0.style == .subheading && $0.plainText == "Energy & Momentum" }))

        // Inline styles
        let inlinePara = allParagraphs.first(where: { $0.plainText.contains("inlineCode") })
        XCTAssertNotNil(inlinePara)
        let runs = inlinePara?.runs ?? []
        XCTAssertTrue(runs.contains(where: { $0.text == "bold" && $0.isBold && !$0.isItalic }))
        XCTAssertTrue(runs.contains(where: { $0.text == "italic" && $0.isItalic && !$0.isBold }))
        XCTAssertTrue(runs.contains(where: { $0.text == "both" && $0.isBold && $0.isItalic }))
        XCTAssertTrue(runs.contains(where: { $0.text == "inlineCode" && $0.isInlineCode }))
        XCTAssertTrue(runs.contains(where: { $0.text == "removed" && $0.isStrikethrough }))
        XCTAssertTrue(runs.contains(where: { $0.text == "highlighted" && $0.highlight == .orange }))
        XCTAssertTrue(runs.contains(where: { $0.text == "Apple" && $0.link == .url("https://apple.com") }))

        // Inline LaTeX + Currency guard ($100 and $200 must NOT become LaTeX!)
        let mathPara = allParagraphs.first(where: { $0.plainText.contains("Einstein") })
        XCTAssertNotNil(mathPara)
        let latexRuns = mathPara?.runs.compactMap(\.latexExpression) ?? []
        XCTAssertEqual(latexRuns, ["E = mc^2", "a^2 + b^2 = c^2"])
        XCTAssertTrue(mathPara?.plainText.contains("$100 and $200") == true)

        // Checklists, lists, quote, code block
        XCTAssertTrue(allParagraphs.contains(where: { $0.style == .checklist && !$0.isChecked && $0.plainText == "Derive Lorentz factor" }))
        XCTAssertTrue(allParagraphs.contains(where: { $0.style == .checklist && $0.isChecked && $0.plainText == "Verify units" }))
        XCTAssertTrue(allParagraphs.contains(where: { $0.style == .bulletList && $0.plainText == "Bullet item" }))
        XCTAssertTrue(allParagraphs.contains(where: { $0.style == .numberedList && $0.plainText == "Numbered step" }))
        XCTAssertTrue(allParagraphs.contains(where: { $0.style == .blockQuote && $0.plainText == "Quoted principle" }))
        XCTAssertTrue(allParagraphs.contains(where: { $0.style == .monostyled && $0.codeLanguage == "swift" && $0.plainText == "let c = 299_792_458" }))

        // Export Markdown round-trip preserves LaTeX & tables
        let note = Note(folderId: UUID(), title: "Physics Notes", document: doc)
        let exported = service.exportMarkdown(note)
        XCTAssertTrue(exported.contains("$E = mc^2$"))
        XCTAssertTrue(exported.contains("$$"))
        XCTAssertTrue(exported.contains("| Quantity | Symbol | Unit |"))
        XCTAssertTrue(exported.contains("**bold**"))
        XCTAssertTrue(exported.contains("[Apple](https://apple.com)"))
    }

    func testLooksLikeMarkdownOrLaTeXDetection() {
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("# Title\nBody"))
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("Check **important** update"))
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("Formula $E = mc^2$ inline"))
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("$$\nx^2 + y^2 = r^2\n$$"))
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("| A | B |\n|---|---|\n| 1 | 2 |"))
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("Visit [Docs](https://example.com)"))
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("- [ ] Ship fix\n- [x] Write tests"))
        XCTAssertTrue(ImportExportService.looksLikeMarkdownOrLaTeX("Use `swift test` here"))

        // Plain prose, prices, and snake_case identifiers should NOT falsely trigger Markdown parsing
        XCTAssertFalse(ImportExportService.looksLikeMarkdownOrLaTeX("Just a plain sentence with no syntax."))
        XCTAssertFalse(ImportExportService.looksLikeMarkdownOrLaTeX("Budget is $100 and $250 for Q4."))
        XCTAssertFalse(ImportExportService.looksLikeMarkdownOrLaTeX("file_name_with_underscores.txt"))
    }

    func testLaTeXDocumentAnalysisAndBackwardCompatibleDecoding() throws {
        // Legacy TextRun JSON without latexExpression must decode seamlessly
        let legacyJSON = #"{"text":"Legacy run","isBold":true,"isItalic":false,"isUnderline":false,"isStrikethrough":false,"isInlineCode":false,"fontSizeDelta":0}"#
        let decoded = try JSONDecoder().decode(TextRun.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.text, "Legacy run")
        XCTAssertTrue(decoded.isBold)
        XCTAssertNil(decoded.latexExpression)

        // Document with display LaTeX sets hasMath = true
        let docBlock = NoteDocument(segments: [
            .latex(id: UUID(), expression: #"\nabla \cdot \mathbf{E} = \frac{\rho}{\varepsilon_0}"#)
        ])
        let analysisBlock = LinkAndTagParser.analyze(document: docBlock)
        XCTAssertTrue(analysisBlock.hasMath)
        XCTAssertFalse(analysisBlock.snippet.isEmpty)

        // Document with inline LaTeX sets hasMath = true
        let docInline = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Area is "),
                    TextRun(text: #"\pi r^2"#, latexExpression: #"\pi r^2"#)
                ])
            ])
        ])
        let analysisInline = LinkAndTagParser.analyze(document: docInline)
        XCTAssertTrue(analysisInline.hasMath)
    }
}
