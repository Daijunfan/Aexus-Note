import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import AexusCore

final class MathAndImportExportTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusMathImportTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testMathNotesArithmeticFunctionsPercentagesAndConversions() {
        let engine = MathNotesEngine()

        XCTAssertEqual(engine.evaluate("2 + 3 * 4 =")?.formattedResult, "14")
        XCTAssertEqual(engine.evaluate("(2 + 3) * 4 ^ 2 =")?.formattedResult, "80")
        XCTAssertEqual(engine.evaluate("-5 + abs(-12) =")?.formattedResult, "7")
        XCTAssertEqual(engine.evaluate("sqrt(144) + round(3.6) =")?.formattedResult, "16")
        XCTAssertEqual(engine.evaluate("min(10, 4, 7) + max(2, 9) =")?.formattedResult, "13")
        XCTAssertEqual(engine.evaluate("10 % 3 =")?.formattedResult, "1")
        XCTAssertEqual(engine.evaluate("15% of 240 =")?.formattedResult, "36")
        XCTAssertEqual(engine.evaluate("200 + 15% =")?.formattedResult, "230")
        XCTAssertEqual(engine.evaluate("200 - 15% =")?.formattedResult, "170")
        XCTAssertEqual(engine.evaluate("10 km to mi =")?.formattedResult, "6.21 mi")
        XCTAssertEqual(engine.evaluate("100 f to c =")?.formattedResult, "37.78 °C")
        XCTAssertEqual(engine.evaluate("5 kg to lb =")?.formattedResult, "11.02 lb")
        XCTAssertEqual(engine.evaluate("2 gb to mb =")?.formattedResult, "2048 MB")
        XCTAssertEqual(engine.evaluate("90 min to hr =")?.formattedResult, "1.5 hr")
    }

    func testMathNotesPerNoteVariables() {
        let engine = MathNotesEngine()
        let lines = [
            "rent = 2200",
            "utilities = 180",
            "total = rent + utilities + 620 =",
            "15% of total ="
        ]
        let results = engine.evaluateLines(lines)
        XCTAssertEqual(results[2].evaluation?.formattedResult, "3000")
        XCTAssertEqual(results[3].evaluation?.formattedResult, "450")
    }

    func testImportExportMarkdownHTMLRTFTxtAndPDF() throws {
        let service = ImportExportService()
        let folderId = UUID()
        let doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Quarterly Report")]),
                RichParagraph(style: .heading, runs: [TextRun(text: "Summary")]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Revenue grew "),
                    TextRun(text: "25%", isBold: true, highlight: .mint)
                ]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Finalize slides")], isChecked: true),
                RichParagraph(style: .monostyled, runs: [TextRun(text: "let x = 42")], codeLanguage: "swift")
            ]),
            .table(id: UUID(), data: TableData(rows: [["Region", "Q4"], ["NA", "$1.2M"]])),
            .divider(id: UUID())
        ])
        let note = Note(folderId: folderId, title: "Quarterly Report", document: doc)

        let md = service.exportMarkdown(note)
        XCTAssertTrue(md.contains("# Quarterly Report"))
        XCTAssertTrue(md.contains("- [x] Finalize slides"))
        XCTAssertTrue(md.contains("| Region | Q4 |"))

        let html = service.exportHTML(note)
        XCTAssertTrue(html.contains("<h1>Quarterly Report</h1>"))
        XCTAssertTrue(html.contains("<table>"))

        let txt = service.exportPlainText(note)
        XCTAssertTrue(txt.contains("Quarterly Report"))

        let rtf = try service.exportRTF(note)
        XCTAssertTrue(String(data: rtf, encoding: .ascii)?.contains("{\\rtf") ?? false)

        let pdf = try service.exportPDF(note)
        XCTAssertTrue(pdf.starts(with: Data("%PDF".utf8)))
        // Verify PDFKit can extract text back from our generated PDF!
        let extractedPDFText = OCRService().extractText(fromPDFData: pdf)
        XCTAssertTrue(extractedPDFText?.contains("Quarterly Report") == true)

        // Markdown file import + directory import
        let mdFile = tempDir.appendingPathComponent("imported.md")
        try md.write(to: mdFile, atomically: true, encoding: .utf8)
        let imported = try service.importFile(at: mdFile)
        XCTAssertEqual(imported.title, "Quarterly Report")

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("import.sqlite"))
        let repo = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: tempDir))
        let bulkExportDir = tempDir.appendingPathComponent("BulkExport", isDirectory: true)
        let folder = try repo.createFolder(name: "Reports")
        let exportedURLs = try service.exportFolder(folder, notes: [note], to: bulkExportDir)
        XCTAssertEqual(exportedURLs.count, 1)

        let dirImport = try service.importDirectory(at: bulkExportDir, into: repo)
        XCTAssertEqual(dirImport.foldersCreated, 2) // BulkExport + Reports
        XCTAssertEqual(dirImport.notesImported, 1)
    }

    func testOCRServiceRecognizesGeneratedImageText() async throws {
        let width = 520
        let height = 140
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
            XCTFail("Failed to allocate CGContext")
            return
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 42, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        ]
        let attrStr = NSAttributedString(string: "AEXUS NOTES 2026", attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        ctx.textPosition = CGPoint(x: 32, y: 54)
        CTLineDraw(line, ctx)

        guard let cgImage = ctx.makeImage() else {
            XCTFail("Failed to make CGImage")
            return
        }
        let pngData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(pngData as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            XCTFail("Failed to create PNG destination")
            return
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let recognized = await OCRService().extractText(fromImageData: pngData as Data)
        XCTAssertNotNil(recognized)
        XCTAssertTrue(recognized?.uppercased().contains("AEXUS") == true)
    }
}
