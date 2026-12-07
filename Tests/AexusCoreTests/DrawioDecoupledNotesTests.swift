import Foundation
import XCTest
@testable import AexusCore

final class DrawioDecoupledNotesTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var notes: NoteRepository!
    private var drawio: DrawioRepository!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DrawioDecoupledNotesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("drawio-decoupled.sqlite"))
        notes = NoteRepository(database: database, attachmentStore: AttachmentStore(baseURL: directory))
        drawio = DrawioRepository(database: database)
    }

    override func tearDownWithError() throws {
        drawio = nil
        notes = nil
        database = nil
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func notesTableRowCount() throws -> Int {
        try database.read { conn in
            Int(try conn.scalarInt("SELECT COUNT(*) FROM notes;"))
        }
    }

    private func detachedNotesTableRowCount(forDiagram diagramId: UUID) throws -> Int {
        try database.read { conn in
            Int(try conn.scalarInt(
                "SELECT COUNT(*) FROM drawio_detached_notes WHERE diagram_id = ?;",
                params: [.uuid(diagramId)]
            ))
        }
    }

    func testDetachedNotesCRUD() throws {
        let diagram = try drawio.createDiagram(title: "Architecture Pad")
        let otherDiagram = try drawio.createDiagram(title: "Other Pad")

        XCTAssertNil(try drawio.fetchDetachedNote(id: UUID()))
        XCTAssertTrue(try drawio.fetchDetachedNotes(forDiagram: diagram.id).isEmpty)

        // Create with explicit ID, trimmed title, and initial body
        let explicitId = UUID()
        let first = try drawio.createDetachedNote(
            id: explicitId,
            diagramId: diagram.id,
            title: "  API Gateway  ",
            initialBody: "Handles TLS termination and routing."
        )
        XCTAssertEqual(first.id, explicitId)
        XCTAssertEqual(first.diagramId, diagram.id)
        XCTAssertEqual(first.title, "API Gateway")
        let firstPlainText = LinkAndTagParser.renderPlainText(from: first.document)
        XCTAssertTrue(firstPlainText.contains("API Gateway"))
        XCTAssertTrue(firstPlainText.contains("Handles TLS termination and routing."))

        // Create with whitespace-only title falls back to localized default
        let second = try drawio.createDetachedNote(
            diagramId: diagram.id,
            title: "   \n  ",
            initialBody: ""
        )
        XCTAssertEqual(second.diagramId, diagram.id)
        XCTAssertEqual(second.title, L10n.t("节点笔记", "Node Note"))

        // Create on a different diagram to confirm scoping
        let otherNote = try drawio.createDetachedNote(
            diagramId: otherDiagram.id,
            title: "Other Pad Node",
            initialBody: "Isolated to otherDiagram."
        )

        // Fetch single
        let fetchedFirst = try XCTUnwrap(drawio.fetchDetachedNote(id: first.id))
        XCTAssertEqual(fetchedFirst.id, first.id)
        XCTAssertEqual(fetchedFirst.diagramId, diagram.id)
        XCTAssertEqual(fetchedFirst.title, "API Gateway")
        XCTAssertEqual(fetchedFirst.document, first.document)

        // Fetch all for diagram (scoped & ordered by created_at ASC)
        let diagramNotes = try drawio.fetchDetachedNotes(forDiagram: diagram.id)
        XCTAssertEqual(diagramNotes.map(\.id), [first.id, second.id])
        XCTAssertEqual(try drawio.fetchDetachedNotes(forDiagram: otherDiagram.id).map(\.id), [otherNote.id])

        // Update via saveDetachedNote (document change updates extracted title & persisted content)
        var edited = fetchedFirst
        edited.document = NoteDocument.fromPlainText("Edge Router\nUpdated routing rules and rate limits.")
        let saved = try drawio.saveDetachedNote(edited)
        XCTAssertEqual(saved.id, first.id)
        XCTAssertEqual(saved.title, "Edge Router")
        XCTAssertGreaterThanOrEqual(saved.updatedAt, fetchedFirst.updatedAt)

        let refetched = try XCTUnwrap(drawio.fetchDetachedNote(id: first.id))
        XCTAssertEqual(refetched.title, "Edge Router")
        XCTAssertEqual(refetched.document, edited.document)
        XCTAssertTrue(LinkAndTagParser.renderPlainText(from: refetched.document).contains("Updated routing rules and rate limits."))

        // Delete one detached note leaves sibling & other diagram untouched
        try drawio.deleteDetachedNote(id: first.id)
        XCTAssertNil(try drawio.fetchDetachedNote(id: first.id))
        XCTAssertEqual(try drawio.fetchDetachedNotes(forDiagram: diagram.id).map(\.id), [second.id])
        XCTAssertNotNil(try drawio.fetchDetachedNote(id: otherNote.id))
    }

    func testDetachedNotesAreCompletelyIsolatedFromNotesTable() throws {
        // Seed an existing regular note so we verify both non-empty and exact-preservation invariants
        let regularNote = try notes.createNote(document: .fromPlainText("Regular Workspace Note\nShould never be touched."))
        let baselineRowCount = try notesTableRowCount()
        let baselineAllNotes = try notes.fetchAllNotes()
        let baselineAllNotesIncludingDeleted = try notes.fetchAllNotes(includeDeleted: true)
        XCTAssertEqual(baselineRowCount, 1)
        XCTAssertEqual(baselineAllNotes.map(\.id), [regularNote.id])

        let diagram = try drawio.createDiagram(title: "Decoupled Pad")

        // Create detached notes
        let detachedA = try drawio.createDetachedNote(
            diagramId: diagram.id,
            title: "Pad Node A",
            initialBody: "Detached body A"
        )
        let detachedB = try drawio.createDetachedNote(
            diagramId: diagram.id,
            title: "Pad Node B",
            initialBody: "Detached body B"
        )

        XCTAssertEqual(try notesTableRowCount(), baselineRowCount)
        XCTAssertEqual(try notes.fetchAllNotes(), baselineAllNotes)
        XCTAssertEqual(try notes.fetchAllNotes(includeDeleted: true), baselineAllNotesIncludingDeleted)
        XCTAssertNil(try notes.fetchNote(id: detachedA.id))
        XCTAssertNil(try notes.fetchNote(id: detachedB.id))

        // Update detached note
        var modifiedA = detachedA
        modifiedA.document = NoteDocument.fromPlainText("Pad Node A Revised\nNew detached details")
        try drawio.saveDetachedNote(modifiedA)

        XCTAssertEqual(try notesTableRowCount(), baselineRowCount)
        XCTAssertEqual(try notes.fetchAllNotes(), baselineAllNotes)
        XCTAssertEqual(try notes.fetchAllNotes(includeDeleted: true), baselineAllNotesIncludingDeleted)

        // Delete detached notes
        try drawio.deleteDetachedNote(id: detachedA.id)
        try drawio.deleteDetachedNote(id: detachedB.id)

        XCTAssertEqual(try notesTableRowCount(), baselineRowCount)
        XCTAssertEqual(try notes.fetchAllNotes(), baselineAllNotes)
        XCTAssertEqual(try notes.fetchAllNotes(includeDeleted: true), baselineAllNotesIncludingDeleted)
    }

    func testDeletingDiagramCascadesDetachedNotesWithoutAffectingOtherDiagrams() throws {
        let diagramA = try drawio.createDiagram(title: "Diagram A")
        let diagramB = try drawio.createDiagram(title: "Diagram B")

        let noteA1 = try drawio.createDetachedNote(
            diagramId: diagramA.id,
            title: "A1",
            initialBody: "Belongs to Diagram A"
        )
        let noteA2 = try drawio.createDetachedNote(
            diagramId: diagramA.id,
            title: "A2",
            initialBody: "Also belongs to Diagram A"
        )
        let noteB1 = try drawio.createDetachedNote(
            diagramId: diagramB.id,
            title: "B1",
            initialBody: "Belongs to Diagram B"
        )
        let noteB2 = try drawio.createDetachedNote(
            diagramId: diagramB.id,
            title: "B2",
            initialBody: "Also belongs to Diagram B"
        )

        XCTAssertEqual(try detachedNotesTableRowCount(forDiagram: diagramA.id), 2)
        XCTAssertEqual(try detachedNotesTableRowCount(forDiagram: diagramB.id), 2)

        // Deleting Diagram A must cascade-delete its detached notes via ON DELETE CASCADE
        try drawio.deleteDiagram(id: diagramA.id)

        XCTAssertNil(try drawio.fetchDiagram(id: diagramA.id))
        XCTAssertEqual(try detachedNotesTableRowCount(forDiagram: diagramA.id), 0)
        XCTAssertTrue(try drawio.fetchDetachedNotes(forDiagram: diagramA.id).isEmpty)
        XCTAssertNil(try drawio.fetchDetachedNote(id: noteA1.id))
        XCTAssertNil(try drawio.fetchDetachedNote(id: noteA2.id))

        // Diagram B and its detached notes must remain completely unaffected
        XCTAssertNotNil(try drawio.fetchDiagram(id: diagramB.id))
        XCTAssertEqual(try detachedNotesTableRowCount(forDiagram: diagramB.id), 2)
        let survivingBNotes = try drawio.fetchDetachedNotes(forDiagram: diagramB.id)
        XCTAssertEqual(survivingBNotes.map(\.id), [noteB1.id, noteB2.id])
        XCTAssertEqual(try drawio.fetchDetachedNote(id: noteB1.id)?.title, "B1")
        XCTAssertEqual(try drawio.fetchDetachedNote(id: noteB2.id)?.title, "B2")
    }
}
