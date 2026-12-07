import XCTest
import CoreGraphics
@testable import AexusCore
@testable import AexusGraph

final class M3VisualCanvasAndGraphTests: XCTestCase {

    func testKnowledgeGraphTopologyBuildAndNHopSubgraph() {
        let fId = UUID()
        let folder = Folder(id: fId, name: "Architecture")
        let n1 = Note(id: UUID(), folderId: fId, title: "Hub", document: .fromPlainText("[[SpokeA]] [[SpokeB]] #core"), tags: ["core"])
        let n2 = Note(id: UUID(), folderId: fId, title: "SpokeA", document: .fromPlainText("[[Leaf]]"))
        let n3 = Note(id: UUID(), folderId: fId, title: "SpokeB", document: .fromPlainText("Content"))
        let n4 = Note(id: UUID(), folderId: fId, title: "Leaf", document: .fromPlainText("Deep"))
        let orphan = Note(id: UUID(), folderId: fId, title: "Orphan", document: .fromPlainText("Alone #core"), tags: ["core"])

        let links = [
            NoteLink(sourceNoteId: n1.id, targetNoteId: n2.id, targetTitle: n2.title),
            NoteLink(sourceNoteId: n1.id, targetNoteId: n3.id, targetTitle: n3.title),
            NoteLink(sourceNoteId: n2.id, targetNoteId: n4.id, targetTitle: n4.title)
        ]

        let global = KnowledgeGraph.build(
            notes: [n1, n2, n3, n4, orphan],
            folders: [folder],
            links: links,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: ""
        )
        XCTAssertEqual(global.nodes.count, 5)
        XCTAssertEqual(global.explicitEdgeCount, 3)

        let oneHop = global.extractLocalSubgraph(centerNoteId: n1.id, depth: 1)
        XCTAssertEqual(Set(oneHop.nodes.map { $0.id }), Set([n1.id, n2.id, n3.id]))

        let twoHop = global.extractLocalSubgraph(centerNoteId: n1.id, depth: 2)
        XCTAssertEqual(Set(twoHop.nodes.map { $0.id }), Set([n1.id, n2.id, n3.id, n4.id]))

        let withTags = KnowledgeGraph.build(
            notes: [n1, n2, n3, n4, orphan],
            folders: [folder],
            links: links,
            includeSharedTagEdges: true,
            folderFilterId: nil,
            searchQuery: ""
        )
        XCTAssertTrue(withTags.edges.contains(where: { $0.kind == .sharedTag }))
    }

    func testLockedNoteExcludedFromSharedTagEdgesAndTagSearch() {
        let folder = Folder(id: UUID(), name: "Security")
        let pub1 = Note(id: UUID(), folderId: folder.id, title: "Public One", tags: ["secretTag", "shared"])
        let pub2 = Note(id: UUID(), folderId: folder.id, title: "Public Two", tags: ["shared"])
        let locked = Note(id: UUID(), folderId: folder.id, title: "Vault Note", isLocked: true, tags: ["secretTag", "shared"])

        let graph = KnowledgeGraph.build(
            notes: [pub1, pub2, locked],
            folders: [folder],
            links: [],
            includeSharedTagEdges: true
        )
        XCTAssertEqual(graph.nodes.count, 3)
        XCTAssertEqual(graph.sharedTagEdgeCount, 1)
        XCTAssertFalse(
            graph.edges.contains(where: { $0.sourceId == locked.id || $0.targetId == locked.id }),
            "Locked notes must never emit shared-tag edges even when tags exist in memory"
        )

        let searchOnlySecretTag = KnowledgeGraph.build(
            notes: [pub1, pub2, locked],
            folders: [folder],
            links: [],
            searchQuery: "secrettag"
        )
        XCTAssertEqual(searchOnlySecretTag.nodes.map(\.id), [pub1.id])
    }

    func testCanvasDSLDrawioRoundTripPreservesNoteTitleLatexDirectionAndGroupsToBoundaries() throws {
        let noteId = UUID()
        let diagramDSL = """
        aexus-canvas v1
        kind: diagram
        title: "Service Map"
        direction: LR

        group g_core "Core Cluster" [fill:#EFF6FF, stroke:#2563EB] {
          node n1 "Auth Service" [shape:roundedRect, note:[[PublicHub]] | noteId:\(noteId.uuidString), latex:"E=mc^2"]
          node n2 "Token Store" [shape:cylinder]
        }
        edge n1 -> n2 : "issues" [arrow:block]
        """
        let parsedDiag = try AexusCanvasDSL.parse(diagramDSL).get()
        let xml = AexusCanvasDSL.toDrawioXML(parsedDiag)
        let fromXML = AexusCanvasDSL.fromDrawioXML(xml)

        let n1 = try XCTUnwrap(fromXML.nodes.first(where: { $0.id == "n1" }))
        XCTAssertEqual(n1.title, "Auth Service")
        XCTAssertEqual(n1.linkedNoteId, noteId)
        XCTAssertEqual(n1.linkedNoteTitle, "PublicHub")
        XCTAssertEqual(n1.equationLatex, "E=mc^2")

        // Diagram -> MindMap preserves groups as boundaries
        let convertedMM = AexusCanvasDSL.convert(fromXML, to: .mindmap)
        XCTAssertEqual(convertedMM.boundaries.count, 1)
        XCTAssertEqual(convertedMM.boundaries.first?.title, "Core Cluster")
        XCTAssertEqual(Set(convertedMM.boundaries.first?.nodeIds ?? []), Set(["n1", "n2"]))

        // MindMap direction RL / BT round-trip
        for dir in [CanvasDSLDirection.RL, CanvasDSLDirection.BT] {
            let mmDSL = """
            aexus-canvas v1
            kind: mindmap
            title: "Directional Map"
            direction: \(dir.rawValue)

            - "Center" [id:root]
              - "Branch" [id:b1]
            """
            let parsedMM = try AexusCanvasDSL.parse(mmDSL).get()
            let mmDoc = AexusCanvasDSL.toMindMapDocument(parsedMM)
            let exported = AexusCanvasDSL.fromMindMapDocument(mmDoc)
            XCTAssertEqual(exported.direction, dir)
        }

        // Empty diagram remains 0 nodes
        let emptyDiag = try AexusCanvasDSL.parse("aexus-canvas v1\nkind: diagram\ntitle: \"Empty Diagram\"\n").get()
        XCTAssertEqual(emptyDiag.nodes.count, 0)
    }
}
