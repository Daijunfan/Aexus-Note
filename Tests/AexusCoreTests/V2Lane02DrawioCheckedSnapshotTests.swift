import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02DrawioCheckedSnapshotTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var notes: NoteRepository!
    private var drawio: DrawioRepository!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02DrawioChecked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("drawio.sqlite"))
        notes = NoteRepository(database: database, attachmentStore: AttachmentStore(baseURL: directory))
        drawio = DrawioRepository(database: database)
    }

    override func tearDownWithError() throws {
        drawio = nil
        notes = nil
        database = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func seededDiagram() throws -> (diagram: DrawioDiagram, first: Note, second: Note) {
        let folder = try notes.createFolder(name: "Diagram folder")
        let first = try notes.createNote(document: .fromPlainText("First bound note"))
        let second = try notes.createNote(document: .fromPlainText("Second bound note"))
        let diagram = try drawio.createDiagram(
            title: "Original diagram", folderId: folder.id,
            xmlContent: "<mxfile><diagram id=\"p1\" name=\"Original\"/></mxfile>",
            svgPreview: "<svg id=\"original\"/>", icon: "flowchart", accentHex: "#112233",
            isPinned: true, autoBindNewNodes: false, syncEdgesToNoteLinks: false
        )
        try drawio.saveDiagramSnapshotAndBindings(
            diagramId: diagram.id, xmlContent: diagram.xmlContent, svgPreview: nil,
            nodeCount: 2, edgeCount: 1, pageCount: 2,
            bindings: [DrawioNodeBinding(
                diagramId: diagram.id, pageId: "p1", pageName: "Original",
                cellId: "original", cellLabel: "Original label", noteId: first.id
            )]
        )
        return (try XCTUnwrap(drawio.fetchDiagram(id: diagram.id)), first, second)
    }

    func testMissingDiagramThrowsWhileLegacyEmptyAndFilteredBindingsRemainNoops() throws {
        let diagram = try drawio.createDiagram(title: "Deleted before flush")
        try drawio.deleteDiagram(id: diagram.id)
        let invalidBinding = DrawioNodeBinding(
            diagramId: diagram.id, pageId: "p1", cellId: "missing-note", noteId: UUID()
        )
        let cases: [[DrawioNodeBinding]] = [[], [invalidBinding]]
        for bindings in cases {
            XCTAssertNoThrow(try drawio.saveDiagramSnapshotAndBindings(
                diagramId: diagram.id, xmlContent: "<mxfile/>", svgPreview: nil,
                nodeCount: 0, edgeCount: 0, pageCount: 1, bindings: bindings
            ))
            XCTAssertThrowsError(try drawio.saveDiagramSnapshotAndBindingsChecked(
                diagramId: diagram.id, xmlContent: "<mxfile/>", svgPreview: nil,
                nodeCount: 0, edgeCount: 0, pageCount: 1, bindings: bindings
            )) { error in
                guard case DatabaseError.invalidData(let message) = error else {
                    XCTFail("Expected an affected-row validation error, received \(error)")
                    return
                }
                XCTAssertTrue(message.contains(diagram.id.uuidString))
            }
        }
        XCTAssertNil(try drawio.fetchDiagram(id: diagram.id))
        XCTAssertTrue(try drawio.fetchBindings(forDiagram: diagram.id).isEmpty)
    }

    func testCheckedSnapshotPreservesNormalizationPreviewAndBindingReplacement() throws {
        let fixture = try seededDiagram()
        let before = fixture.diagram
        let xml = "<mxfile><diagram id=\"p2\" name=\"Replacement\"/></mxfile>"
        let replacement = DrawioNodeBinding(
            diagramId: UUID(), pageId: "p2", pageName: "Replacement",
            cellId: "replacement", cellLabel: "Second label", noteId: fixture.second.id
        )
        let nonexistentNote = DrawioNodeBinding(
            diagramId: before.id, pageId: "p2", cellId: "filtered", noteId: UUID()
        )
        try drawio.saveDiagramSnapshotAndBindingsChecked(
            diagramId: before.id, xmlContent: xml, svgPreview: nil,
            nodeCount: -7, edgeCount: -3, pageCount: 0,
            bindings: [replacement, nonexistentNote]
        )
        let after = try XCTUnwrap(drawio.fetchDiagram(id: before.id))
        var expected = before
        expected.xmlContent = xml
        expected.nodeCount = 0
        expected.edgeCount = 0
        expected.pageCount = 1
        expected.updatedAt = after.updatedAt
        XCTAssertEqual(after, expected)
        XCTAssertEqual(after.svgPreview, "<svg id=\"original\"/>")

        var expectedBinding = replacement
        expectedBinding.diagramId = before.id
        expectedBinding.updatedAt = after.updatedAt
        XCTAssertEqual(try drawio.fetchBindings(forDiagram: before.id), [expectedBinding])
        XCTAssertTrue(try drawio.fetchDiagramBacklinks(forNote: fixture.first.id).isEmpty)
        XCTAssertEqual(
            try drawio.fetchDiagramBacklinks(forNote: fixture.second.id).map(\.diagramId), [before.id]
        )

        try drawio.saveDiagramSnapshotAndBindingsChecked(
            diagramId: before.id, xmlContent: xml, svgPreview: "<svg id=\"replacement\"/>",
            nodeCount: 0, edgeCount: 0, pageCount: 1, bindings: []
        )
        XCTAssertEqual(
            try drawio.fetchDiagram(id: before.id)?.svgPreview, "<svg id=\"replacement\"/>"
        )
        XCTAssertTrue(try drawio.fetchBindings(forDiagram: before.id).isEmpty)
    }

    func testZeroRowUpdateFailsBeforeReplacingExistingBindings() throws {
        let fixture = try seededDiagram()
        let before = fixture.diagram
        let beforeBindings = try drawio.fetchBindings(forDiagram: before.id)
        try database.inTransaction { conn in
            try conn.run(
                """
                CREATE TRIGGER checked_drawio_ignore_snapshot
                BEFORE UPDATE OF xml_content ON drawio_diagrams
                WHEN NEW.id = '\(before.id.uuidString)'
                BEGIN
                    SELECT RAISE(IGNORE);
                END;
                """
            )
        }
        XCTAssertThrowsError(try drawio.saveDiagramSnapshotAndBindingsChecked(
            diagramId: before.id, xmlContent: "<mxfile><diagram id=\"ignored\"/></mxfile>",
            svgPreview: "<svg id=\"ignored\"/>", nodeCount: 9, edgeCount: 8, pageCount: 7,
            bindings: [DrawioNodeBinding(
                diagramId: before.id, pageId: "p2", cellId: "replacement", noteId: fixture.second.id
            )]
        )) { error in
            guard case DatabaseError.invalidData = error else {
                XCTFail("Expected zero-row validation before binding replacement, received \(error)")
                return
            }
        }
        XCTAssertEqual(try drawio.fetchDiagram(id: before.id), before)
        XCTAssertEqual(try drawio.fetchBindings(forDiagram: before.id), beforeBindings)
    }

    func testBindingInsertFailureRollsBackSnapshotAndPreviousBindings() throws {
        let fixture = try seededDiagram()
        let before = fixture.diagram
        let beforeBindings = try drawio.fetchBindings(forDiagram: before.id)
        try database.inTransaction { conn in
            try conn.run(
                """
                CREATE TRIGGER checked_drawio_fail_binding
                BEFORE INSERT ON drawio_node_bindings
                WHEN NEW.diagram_id = '\(before.id.uuidString)'
                BEGIN
                    SELECT RAISE(ABORT, 'checked snapshot binding failure');
                END;
                """
            )
        }
        XCTAssertThrowsError(try drawio.saveDiagramSnapshotAndBindingsChecked(
            diagramId: before.id, xmlContent: "<mxfile><diagram id=\"failed\"/></mxfile>",
            svgPreview: "<svg id=\"failed\"/>", nodeCount: 9, edgeCount: 8, pageCount: 7,
            bindings: [DrawioNodeBinding(
                diagramId: before.id, pageId: "p2", cellId: "replacement", noteId: fixture.second.id
            )]
        ))
        XCTAssertEqual(try drawio.fetchDiagram(id: before.id), before)
        XCTAssertEqual(try drawio.fetchBindings(forDiagram: before.id), beforeBindings)
    }
}
