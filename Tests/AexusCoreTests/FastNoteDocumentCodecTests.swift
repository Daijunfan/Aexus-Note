import XCTest
import Foundation
@testable import AexusCore

final class FastNoteDocumentCodecTests: XCTestCase {
    func testRichTextRoundTripMatchesFoundationJSON() throws {
        let runs: [TextRun] = [
            TextRun(text: "Plain ASCII & 中文 🎉 with \"quotes\", \\slash\\, tab\tand\nnewline"),
            TextRun(
                text: "Styled span",
                isBold: true, isItalic: true, isUnderline: true, isStrikethrough: true, isInlineCode: true,
                highlight: .mint, highlightHex: "#CCF5F2", textColorHex: "#112233", fontSizeDelta: 2.5,
                tagName: "work/perf", mathResult: "49", latexExpression: "x^2 + 1"
            ),
            TextRun(text: "")
        ]
        let paragraphs: [RichParagraph] = ParagraphStyle.allCases.enumerated().map { idx, style in
            RichParagraph(
                style: style,
                runs: idx == 0 ? runs : [TextRun(text: "Line \(idx)")],
                isChecked: style == .checklist,
                indentLevel: idx % 3,
                isCollapsed: style == .heading,
                codeLanguage: style == .monostyled ? "swift" : nil,
                alignment: ParagraphAlignment.allCases[idx % 3]
            )
        }
        let doc = NoteDocument(schemaVersion: 1, segments: [.richText(id: UUID(), paragraphs: paragraphs)])

        let foundationData = try AexusJSON.epochEncoder.encode(doc)
        let fastDecodedFromFoundation = foundationData.withUnsafeBytes { raw in
            FastNoteDocumentCodec.decodeDocument(base: raw.bindMemory(to: UInt8.self).baseAddress!, count: raw.count)
        }
        XCTAssertEqual(fastDecodedFromFoundation, doc)

        let fastData = try XCTUnwrap(FastNoteDocumentCodec.encodeDocument(doc))
        let foundationDecodedFromFast = try AexusJSON.epochDecoder.decode(NoteDocument.self, from: fastData)
        XCTAssertEqual(foundationDecodedFromFast, doc)
        let fastDecodedFromFast = fastData.withUnsafeBytes { raw in
            FastNoteDocumentCodec.decodeDocument(base: raw.bindMemory(to: UInt8.self).baseAddress!, count: raw.count)
        }
        XCTAssertEqual(fastDecodedFromFast, doc)
    }

    func testUnsupportedConstructsReturnNilForFallback() throws {
        let withLink = NoteDocument(segments: [.richText(id: UUID(), paragraphs: [
            RichParagraph(runs: [TextRun(text: "go", link: .url("https://example.com"))])
        ])])
        XCTAssertNil(FastNoteDocumentCodec.encodeDocument(withLink))
        let linkData = try AexusJSON.epochEncoder.encode(withLink)
        XCTAssertNil(linkData.withUnsafeBytes { FastNoteDocumentCodec.decodeDocument(base: $0.bindMemory(to: UInt8.self).baseAddress!, count: $0.count) })

        let withTaskMeta = NoteDocument(segments: [.richText(id: UUID(), paragraphs: [
            RichParagraph(style: .checklist, runs: [TextRun(text: "todo")], taskMeta: TaskMetadata(priority: .high, isFlagged: true))
        ])])
        XCTAssertNil(FastNoteDocumentCodec.encodeDocument(withTaskMeta))
        let taskData = try AexusJSON.epochEncoder.encode(withTaskMeta)
        XCTAssertNil(taskData.withUnsafeBytes { FastNoteDocumentCodec.decodeDocument(base: $0.bindMemory(to: UInt8.self).baseAddress!, count: $0.count) })

        let withDivider = NoteDocument(segments: [.divider(id: UUID())])
        XCTAssertNil(FastNoteDocumentCodec.encodeDocument(withDivider))
        let dividerData = try AexusJSON.epochEncoder.encode(withDivider)
        XCTAssertNil(dividerData.withUnsafeBytes { FastNoteDocumentCodec.decodeDocument(base: $0.bindMemory(to: UInt8.self).baseAddress!, count: $0.count) })

        let invalid = Data("{\"schemaVersion\":1}".utf8)
        XCTAssertNil(invalid.withUnsafeBytes { FastNoteDocumentCodec.decodeDocument(base: $0.bindMemory(to: UInt8.self).baseAddress!, count: $0.count) })
    }

    func testUUIDAndStringArrayFastPrimitives() {
        let id = UUID()
        for text in [id.uuidString, id.uuidString.lowercased()] {
            let parsed = text.utf8CString.withUnsafeBufferPointer { buf in
                buf.baseAddress!.withMemoryRebound(to: UInt8.self, capacity: text.utf8.count) {
                    FastNoteDocumentCodec.parseUUID(base: $0, count: text.utf8.count)
                }
            }
            XCTAssertEqual(parsed, id)
        }
        let tagsJSON = Data("[\"alpha\",\"中文/标签\",\"a\\\"b\"]".utf8)
        let decoded = tagsJSON.withUnsafeBytes {
            FastNoteDocumentCodec.decodeStringArray(base: $0.bindMemory(to: UInt8.self).baseAddress!, count: $0.count)
        }
        XCTAssertEqual(decoded, ["alpha", "中文/标签", "a\"b"])
    }
}
