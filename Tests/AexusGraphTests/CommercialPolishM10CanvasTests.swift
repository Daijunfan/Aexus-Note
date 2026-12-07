import XCTest
@testable import AexusCore
@testable import AexusGraph

final class CommercialPolishM10CanvasTests: XCTestCase {

    func testDrawioNoteOutlineCompilationProducesValidXMLAndEdges() {
        let noteId = UUID()
        let h1Id = UUID()
        let h2Id = UUID()
        let childNote1 = UUID()
        let childNote2 = UUID()
        let doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "System Architecture")]),
                RichParagraph(id: h1Id, style: .heading, runs: [TextRun(text: "1. Storage Layer")]),
                RichParagraph(style: .bulletList, runs: [TextRun(text: "SQLite WAL")]),
                RichParagraph(id: h2Id, style: .heading, runs: [TextRun(text: "2. Visual Canvas")]),
                RichParagraph(style: .bulletList, runs: [TextRun(text: "120Hz MindMap + Draw.io")])
            ])
        ])
        let note = Note(id: noteId, folderId: UUID(), title: "System Architecture", document: doc)
        let compiled = DrawioCompilerEngine.compileSingleNoteStructureToXML(
            note: note,
            direction: .leftToRight,
            childNoteIdsByParagraphId: [h1Id: childNote1, h2Id: childNote2]
        )

        XCTAssertTrue(compiled.xml.contains("<mxfile"))
        XCTAssertGreaterThanOrEqual(compiled.edgeCount, 4)
        XCTAssertGreaterThanOrEqual(compiled.bindings.count, 3)
    }
}
