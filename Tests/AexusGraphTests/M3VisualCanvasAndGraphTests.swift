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

    func testGraphNotePreviewLayoutAdaptsToNarrowAndWideViewports() {
        let narrow = GraphNotePreviewLayout.cardSize(for: CGSize(width: 520, height: 420))
        XCTAssertLessThanOrEqual(narrow.width, 520 - 112)
        XCTAssertLessThanOrEqual(narrow.height, 420 - 72)

        let wide = GraphNotePreviewLayout.cardSize(for: CGSize(width: 1440, height: 900))
        XCTAssertEqual(wide.width, 740, accuracy: 0.1)
        XCTAssertEqual(wide.height, 720, accuracy: 0.1)
    }

    @MainActor
    func testMindMapStudioStoreDSLExportApplyDiagnosticsAndAll9Templates() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("M3MindMapDSL-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("m3mm.sqlite"))
        let store = MindMapStudioStore(database: db)
        store.bootstrapIfNeeded()

        let exported = store.exportDSL()
        XCTAssertTrue(exported.contains("aexus-canvas v1"))
        XCTAssertTrue(exported.contains("kind: mindmap"))

        let beforeTitle = store.activeDocument?.title
        let badResult = store.applyDSL("not-valid-header\n- Broken")
        if case .failure(let diags) = badResult {
            XCTAssertFalse(diags.isEmpty)
            XCTAssertGreaterThanOrEqual(diags[0].line, 1)
            XCTAssertGreaterThanOrEqual(diags[0].column, 1)
        } else {
            XCTFail("Expected invalid DSL to fail with diagnostics")
        }
        XCTAssertEqual(store.activeDocument?.title, beforeTitle)

        let validDSL = """
        aexus-canvas v1
        kind: mindmap
        title: M3 Live DSL Sync
        structure: logicChart

        - M3 Live DSL Sync [id:root]
          - Bidirectional Parser [id:b1]
          - Live Diagnostics [id:b2]
        """
        let okResult = store.applyDSL(validDSL)
        if case .failure(let diags) = okResult {
            XCTFail("Expected valid DSL apply to succeed, got \(diags)")
        }
        XCTAssertEqual(store.activeDocument?.title, "M3 Live DSL Sync")
        XCTAssertEqual(store.activeDocument?.structure, .logicChart)
        XCTAssertEqual(store.activeDocument?.nodes.count, 3)

        let templates = AexusCanvasDSL.availableTemplates()
        XCTAssertEqual(templates.count, 9)
        for tpl in templates {
            let created = store.createFromDSLTemplate(tpl)
            XCTAssertNotNil(created, "Failed to create MindMap from template \(tpl.rawValue)")
            XCTAssertGreaterThanOrEqual(created?.nodes.count ?? 0, 1)
        }
    }

    func testRelocatedMindMapSharedTypesAndHelpers() {
        XCTAssertEqual(XmindNumberingEngine.format(path: [1, 2], style: .decimal), "1.2")
        XCTAssertEqual(XmindNumberingEngine.format(path: [1], style: .roman), "I.")
        XCTAssertFalse(XmindLaTeXFormatter.prettyMath(#"\alpha + \beta \to \infty"#).isEmpty)
        XCTAssertEqual(XmindColorTheme.allCases.count, 10)
        XCTAssertEqual(XmindSticker.allCases.count, 24)
        XCTAssertEqual(XmindTopicMarker.allCases.count, 18)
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

    func testGraphNotePreviewLayoutFitsSmallCanvasesBelow392x312() {
        let tiny = GraphNotePreviewLayout.cardSize(for: CGSize(width: 240, height: 180))
        XCTAssertLessThanOrEqual(tiny.width, 240 - 16)
        XCTAssertLessThanOrEqual(tiny.height, 180 - 16)
        XCTAssertGreaterThan(tiny.width, 0)
        XCTAssertGreaterThan(tiny.height, 0)

        let small = GraphNotePreviewLayout.cardSize(for: CGSize(width: 300, height: 220))
        XCTAssertLessThanOrEqual(small.width, 300 - 16)
        XCTAssertLessThanOrEqual(small.height, 220 - 16)

        let boundary = GraphNotePreviewLayout.cardSize(for: CGSize(width: 392, height: 312))
        XCTAssertEqual(boundary.width, 280, accuracy: 0.1)
        XCTAssertEqual(boundary.height, 240, accuracy: 0.1)
    }

    @MainActor
    func testMindMapStoreApplyDSLPreservesTitleWhenOmittedAndUpdatesWhenProvided() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("M3MindMapTitle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("mm_title.sqlite"))
        let store = MindMapStudioStore(database: db)
        store.bootstrapIfNeeded()
        if let id = store.activeDocument?.id {
            store.renameDocument(id: id, newTitle: "Custom Architecture Map")
        }
        XCTAssertEqual(store.activeDocument?.title, "Custom Architecture Map")

        let dslWithoutTitle = """
        aexus-canvas v1
        kind: mindmap

        - "Root Node" [id:root]
          - "Task [WIP]" [id:c1]
          - Unquoted Task [WIP]
        """
        let res = store.applyDSL(dslWithoutTitle)
        if case .failure(let diags) = res {
            XCTFail("Expected DSL without explicit title and unquoted [WIP] to succeed, got \(diags)")
        }
        XCTAssertEqual(store.activeDocument?.title, "Custom Architecture Map")
        XCTAssertTrue(store.activeDocument?.nodes.contains(where: { $0.title == "Task [WIP]" }) == true)
        XCTAssertTrue(store.activeDocument?.nodes.contains(where: { $0.title == "Unquoted Task [WIP]" }) == true)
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
