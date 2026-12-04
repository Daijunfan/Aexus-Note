import XCTest
@testable import AexusCore
@testable import AexusGraph

final class CommercialPolishM10CanvasTests: XCTestCase {

    @MainActor
    func testMindMapStudioStoreUndoRedoAndStructureSwitch() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CommercialMindMap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("mm.sqlite"))
        let store = MindMapStudioStore(database: db)
        store.bootstrapIfNeeded()

        XCTAssertNotNil(store.activeDocument)
        let initialCount = store.activeDocument?.nodes.count ?? 0

        store.addChildToFocused()
        XCTAssertEqual(store.activeDocument?.nodes.count, initialCount + 1)
        XCTAssertTrue(store.canUndo)

        store.undo()
        XCTAssertEqual(store.activeDocument?.nodes.count, initialCount)
        XCTAssertTrue(store.canRedo)

        store.redo()
        XCTAssertEqual(store.activeDocument?.nodes.count, initialCount + 1)

        for structure in MindMapStructure.allCases {
            store.setStructure(structure)
            XCTAssertEqual(store.activeDocument?.structure, structure)
            XCTAssertFalse(store.activeLayout.nodeFrames.isEmpty)
        }
    }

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
