import XCTest
@testable import AexusCore

final class TopologyMapAndCodeTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var store: AttachmentStore!
    private var noteRepo: NoteRepository!
    private var topologyRepo: TopologyMapRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TopologyMapAndCodeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let dbURL = tempDir.appendingPathComponent("topology-test.sqlite")
        db = try DatabaseManager(databaseURL: dbURL)
        store = AttachmentStore(baseURL: tempDir)
        noteRepo = NoteRepository(database: db, attachmentStore: store)
        topologyRepo = TopologyMapRepository(database: db)
    }

    override func tearDownWithError() throws {
        topologyRepo = nil
        noteRepo = nil
        store = nil
        db = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - TopologyMapRepository: Folder CRUD

    func testFolderCreateNestedRenameMoveWithCycleGuardAndDeleteReparenting() throws {
        let root = try topologyRepo.createFolder(name: "Architecture")
        let child = try topologyRepo.createFolder(name: "Backend", parentId: root.id)
        let grandchild = try topologyRepo.createFolder(name: "Services", parentId: child.id)
        let otherRoot = try topologyRepo.createFolder(name: "Infrastructure")

        var folders = try topologyRepo.fetchAllFolders()
        XCTAssertEqual(folders.count, 4)
        XCTAssertEqual(folders.first(where: { $0.id == child.id })?.parentId, root.id)
        XCTAssertEqual(folders.first(where: { $0.id == grandchild.id })?.parentId, child.id)

        // Rename
        try topologyRepo.renameFolder(id: child.id, name: "Core Backend")
        folders = try topologyRepo.fetchAllFolders()
        XCTAssertEqual(folders.first(where: { $0.id == child.id })?.name, "Core Backend")

        // Blank rename is ignored
        try topologyRepo.renameFolder(id: child.id, name: "   ")
        folders = try topologyRepo.fetchAllFolders()
        XCTAssertEqual(folders.first(where: { $0.id == child.id })?.name, "Core Backend")

        // Cycle guards: move to self and move to descendant should be no-ops
        try topologyRepo.moveFolder(id: root.id, toParent: root.id)
        try topologyRepo.moveFolder(id: root.id, toParent: grandchild.id)
        folders = try topologyRepo.fetchAllFolders()
        XCTAssertNil(folders.first(where: { $0.id == root.id })?.parentId)

        // Valid move: move grandchild under otherRoot
        try topologyRepo.moveFolder(id: grandchild.id, toParent: otherRoot.id)
        folders = try topologyRepo.fetchAllFolders()
        XCTAssertEqual(folders.first(where: { $0.id == grandchild.id })?.parentId, otherRoot.id)

        // Move grandchild back under child to test nested reparenting on delete
        try topologyRepo.moveFolder(id: grandchild.id, toParent: child.id)

        let mapInChild = try topologyRepo.createMap(title: "API Flow", folderId: child.id)
        let mapInGrandchild = try topologyRepo.createMap(title: "Auth Flow", folderId: grandchild.id)

        // Deleting `child` cascades subfolder `grandchild`, while reparenting maps to `child.parentId` (`root.id`)
        try topologyRepo.deleteFolder(id: child.id)

        folders = try topologyRepo.fetchAllFolders()
        XCTAssertNil(folders.first(where: { $0.id == child.id }))
        XCTAssertNil(folders.first(where: { $0.id == grandchild.id }))

        let reloadedChildMap = try topologyRepo.fetchMap(id: mapInChild.id)
        let reloadedGrandchildMap = try topologyRepo.fetchMap(id: mapInGrandchild.id)
        XCTAssertEqual(reloadedChildMap?.folderId, root.id)
        XCTAssertEqual(reloadedGrandchildMap?.folderId, root.id)
    }

    // MARK: - TopologyMapRepository: Map CRUD, Duplicate & Cascade

    func testMapCRUDSaveRenameMoveDuplicateCloningDetachedNotesAndCascadeDelete() throws {
        let folderA = try topologyRepo.createFolder(name: "Folder A")
        let folderB = try topologyRepo.createFolder(name: "Folder B")
        let linkedNote = try noteRepo.createNote(document: .fromPlainText("Gateway Spec\nSpec details"))

        var map = try topologyRepo.createMap(title: "Service Mesh", folderId: folderA.id)
        XCTAssertEqual(map.title, "Service Mesh")
        XCTAssertEqual(map.folderId, folderA.id)

        let detached = try topologyRepo.createDetachedNote(
            mapId: map.id,
            title: "Worker Scratchpad",
            initialBody: "Internal queue notes"
        )

        let n1 = TopologyNode(
            code: "gw",
            title: "Gateway",
            x: 100,
            y: 120,
            colorHex: "#007AFF",
            noteBinding: .linkedNote(noteId: linkedNote.id)
        )
        let n2 = TopologyNode(
            code: "wrk",
            title: "Worker",
            x: 360,
            y: 120,
            colorHex: "#34C759",
            noteBinding: .detachedMapNote(mapNoteId: detached.id)
        )
        let edge = TopologyEdge(sourceNodeId: n1.id, targetNodeId: n2.id, label: "gRPC")

        map.nodes = [n1, n2]
        map.edges = [edge]
        map = try topologyRepo.saveMap(map)

        let fetched = try topologyRepo.fetchMap(id: map.id)
        XCTAssertEqual(fetched?.nodes.count, 2)
        XCTAssertEqual(fetched?.edges.count, 1)
        XCTAssertEqual(fetched?.edges.first?.label, "gRPC")
        XCTAssertEqual(fetched?.nodes.first(where: { $0.code == "gw" })?.noteBinding, .linkedNote(noteId: linkedNote.id))
        XCTAssertEqual(fetched?.nodes.first(where: { $0.code == "wrk" })?.noteBinding, .detachedMapNote(mapNoteId: detached.id))

        // Rename & Move
        try topologyRepo.renameMap(id: map.id, title: "Production Mesh")
        try topologyRepo.moveMap(id: map.id, toFolder: folderB.id)
        let renamedMoved = try topologyRepo.fetchMap(id: map.id)
        XCTAssertEqual(renamedMoved?.title, "Production Mesh")
        XCTAssertEqual(renamedMoved?.folderId, folderB.id)

        // Duplicate clones nodes, edges, and detached notes with remapped IDs
        let duplicated = try XCTUnwrap(try topologyRepo.duplicateMap(id: map.id))
        XCTAssertNotEqual(duplicated.id, map.id)
        XCTAssertEqual(duplicated.folderId, folderB.id)
        XCTAssertTrue(duplicated.title.hasPrefix("Production Mesh"))
        XCTAssertEqual(duplicated.nodes.count, 2)
        XCTAssertEqual(duplicated.edges.count, 1)

        let origNodeIds = Set([n1.id, n2.id])
        for dupNode in duplicated.nodes {
            XCTAssertFalse(origNodeIds.contains(dupNode.id))
        }

        let dupGw = try XCTUnwrap(duplicated.nodes.first(where: { $0.code == "gw" }))
        let dupWrk = try XCTUnwrap(duplicated.nodes.first(where: { $0.code == "wrk" }))
        XCTAssertEqual(dupGw.noteBinding, .linkedNote(noteId: linkedNote.id))

        let clonedDetachedId = try XCTUnwrap(dupWrk.noteBinding.detachedMapNoteId)
        XCTAssertNotEqual(clonedDetachedId, detached.id)

        let clonedDetached = try XCTUnwrap(try topologyRepo.fetchDetachedNote(id: clonedDetachedId))
        XCTAssertEqual(clonedDetached.mapId, duplicated.id)
        XCTAssertEqual(clonedDetached.title, detached.title)
        XCTAssertTrue(clonedDetached.document.segments.map(\.plainText).joined(separator: "\n").contains("Internal queue notes"))

        let dupEdge = try XCTUnwrap(duplicated.edges.first)
        XCTAssertNotEqual(dupEdge.id, edge.id)
        XCTAssertEqual(dupEdge.sourceNodeId, dupGw.id)
        XCTAssertEqual(dupEdge.targetNodeId, dupWrk.id)
        XCTAssertEqual(dupEdge.label, "gRPC")

        // Delete original map cascades its detached notes without affecting duplicated map's detached notes
        try topologyRepo.deleteMap(id: map.id)
        XCTAssertNil(try topologyRepo.fetchMap(id: map.id))
        XCTAssertNil(try topologyRepo.fetchDetachedNote(id: detached.id))
        XCTAssertTrue(try topologyRepo.fetchDetachedNotes(forMap: map.id).isEmpty)

        XCTAssertNotNil(try topologyRepo.fetchMap(id: duplicated.id))
        XCTAssertEqual(try topologyRepo.fetchDetachedNotes(forMap: duplicated.id).map(\.id), [clonedDetachedId])
    }

    // MARK: - TopologyMapRepository: Detached Notes Separation from `notes` Table

    func testDetachedMapOwnedNotesCRUDAndIsolationFromNotesTable() throws {
        let initialNotesCount = try db.read { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM notes;")
        }
        let map = try topologyRepo.createMap(title: "Standalone Map")

        var detached = try topologyRepo.createDetachedNote(
            mapId: map.id,
            title: "Detached Spec",
            initialBody: "Line one"
        )
        XCTAssertEqual(detached.mapId, map.id)
        XCTAssertEqual(detached.title, "Detached Spec")

        // Verify `notes` table is completely untouched
        let countAfterCreate = try db.read { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM notes;")
        }
        XCTAssertEqual(countAfterCreate, initialNotesCount)
        XCTAssertTrue(try noteRepo.fetchAllNotes().isEmpty)

        // Fetch by ID and by Map
        XCTAssertEqual(try topologyRepo.fetchDetachedNote(id: detached.id)?.title, "Detached Spec")
        XCTAssertEqual(try topologyRepo.fetchDetachedNotes(forMap: map.id).count, 1)

        // Update detached note
        detached.document = NoteDocument.fromPlainText("Updated Spec\nSecond line body")
        let saved = try topologyRepo.saveDetachedNote(detached)
        XCTAssertEqual(saved.title, "Updated Spec")

        let refetched = try XCTUnwrap(try topologyRepo.fetchDetachedNote(id: detached.id))
        XCTAssertEqual(refetched.title, "Updated Spec")
        XCTAssertTrue(refetched.document.segments.map(\.plainText).joined(separator: "\n").contains("Second line body"))

        // Still isolated from `notes` table
        let countAfterSave = try db.read { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM notes;")
        }
        XCTAssertEqual(countAfterSave, initialNotesCount)

        // Delete detached note
        try topologyRepo.deleteDetachedNote(id: detached.id)
        XCTAssertNil(try topologyRepo.fetchDetachedNote(id: detached.id))
        XCTAssertTrue(try topologyRepo.fetchDetachedNotes(forMap: map.id).isEmpty)
    }

    func testPruneOrphanedDetachedNotesRemovesOnlyUnreferencedRows() throws {
        var map = try topologyRepo.createMap(title: "Orphan Cleanup Map")
        let keptNote = try topologyRepo.createDetachedNote(mapId: map.id, title: "Kept")
        let orphanNote = try topologyRepo.createDetachedNote(mapId: map.id, title: "Orphan")

        map.nodes = [
            TopologyNode(code: "n1", title: "Bound Node", x: 100, y: 100, noteBinding: .detachedMapNote(mapNoteId: keptNote.id)),
            TopologyNode(code: "n2", title: "Unbound Node", x: 300, y: 100, noteBinding: .none)
        ]
        try topologyRepo.saveMap(map)

        let deleted = try topologyRepo.pruneOrphanedDetachedNotes()
        XCTAssertEqual(deleted, 1)
        XCTAssertNotNil(try topologyRepo.fetchDetachedNote(id: keptNote.id))
        XCTAssertNil(try topologyRepo.fetchDetachedNote(id: orphanNote.id))
    }

    // MARK: - TopologyCodeCodec: Round-Trip

    func testCodecRoundTripExportAndParsePreservesAttributesAndBindings() throws {
        let linkedNote = try noteRepo.createNote(document: .fromPlainText("Auth Spec\nOAuth2"))
        let mapId = UUID()
        let detachedNoteId = UUID()

        let n1 = TopologyNode(
            code: "n1",
            title: "API Gateway",
            x: 140,
            y: 180,
            colorHex: "#007AFF",
            noteBinding: .none
        )
        let n2 = TopologyNode(
            code: "n2",
            title: "Auth Service",
            x: 420,
            y: 100,
            colorHex: "#FF9500",
            noteBinding: .linkedNote(noteId: linkedNote.id)
        )
        let n3 = TopologyNode(
            code: "n3",
            title: "Local Notes",
            x: 420,
            y: 260,
            colorHex: "#34C759",
            noteBinding: .detachedMapNote(mapNoteId: detachedNoteId)
        )
        let edges = [
            TopologyEdge(sourceNodeId: n1.id, targetNodeId: n2.id, label: "JWT"),
            TopologyEdge(sourceNodeId: n1.id, targetNodeId: n3.id, label: "")
        ]
        let map = TopologyMapDocument(
            id: mapId,
            title: "System Architecture",
            nodes: [n1, n2, n3],
            edges: edges
        )

        let code = TopologyCodeCodec.exportCode(map: map) { id in
            id == linkedNote.id ? linkedNote.title : nil
        }

        XCTAssertTrue(code.contains("map \"System Architecture\""))
        XCTAssertTrue(code.contains("node n1 \"API Gateway\" @ (140, 180) [color: #007AFF]"))
        XCTAssertTrue(code.contains("node n2 \"Auth Service\" @ (420, 100) [color: #FF9500, note: \"Auth Spec\"]"))
        XCTAssertTrue(code.contains("node n3 \"Local Notes\" @ (420, 260) [color: #34C759, map-note]"))
        XCTAssertTrue(code.contains("n1 -> n2 : \"JWT\""))
        XCTAssertTrue(code.contains("n1 -> n3"))

        // Parse onto fresh context (no existingMap)
        let parsedResult = TopologyCodeCodec.parseCode(code) { title in
            title == "Auth Spec" ? linkedNote.id : nil
        }
        guard case .success(let parsed) = parsedResult else {
            XCTFail("Expected parseCode to succeed, got \(parsedResult)")
            return
        }

        XCTAssertEqual(parsed.title, "System Architecture")
        XCTAssertEqual(parsed.nodes.count, 3)
        XCTAssertEqual(parsed.edges.count, 2)

        let p1 = try XCTUnwrap(parsed.nodes.first(where: { $0.code == "n1" }))
        let p2 = try XCTUnwrap(parsed.nodes.first(where: { $0.code == "n2" }))
        let p3 = try XCTUnwrap(parsed.nodes.first(where: { $0.code == "n3" }))

        XCTAssertEqual(p1.title, "API Gateway")
        XCTAssertEqual(p1.x, 140)
        XCTAssertEqual(p1.y, 180)
        XCTAssertEqual(p1.colorHex, "#007AFF")
        XCTAssertEqual(p1.noteBinding, .none)

        XCTAssertEqual(p2.title, "Auth Service")
        XCTAssertEqual(p2.x, 420)
        XCTAssertEqual(p2.y, 100)
        XCTAssertEqual(p2.colorHex, "#FF9500")
        XCTAssertEqual(p2.noteBinding, .linkedNote(noteId: linkedNote.id))

        XCTAssertEqual(p3.title, "Local Notes")
        XCTAssertEqual(p3.x, 420)
        XCTAssertEqual(p3.y, 260)
        XCTAssertEqual(p3.colorHex, "#34C759")
        XCTAssertEqual(parsed.nodeIdsNeedingDetachedNote, [p3.id])

        XCTAssertTrue(parsed.edges.contains(where: { $0.sourceNodeId == p1.id && $0.targetNodeId == p2.id && $0.label == "JWT" }))
        XCTAssertTrue(parsed.edges.contains(where: { $0.sourceNodeId == p1.id && $0.targetNodeId == p3.id && $0.label == "" }))
    }

    // MARK: - TopologyCodeCodec: Minimal Hand-Written Syntax & Auto-Layout

    func testMinimalHandWrittenSyntaxAutoCreatesNodesAndNonOverlappingCoordinates() throws {
        let code = """
        A["Client"] -> B["Server"] : "HTTP"
        B -> C
        """

        let result = TopologyCodeCodec.parseCode(code)
        guard case .success(let parsed) = result else {
            XCTFail("Expected parseCode to succeed, got \(result)")
            return
        }

        XCTAssertNil(parsed.title)
        XCTAssertEqual(parsed.nodes.map(\.code), ["A", "B", "C"])
        XCTAssertEqual(parsed.nodes.map(\.title), ["Client", "Server", "C"])
        XCTAssertEqual(parsed.edges.count, 2)

        let nodeA = try XCTUnwrap(parsed.nodes.first(where: { $0.code == "A" }))
        let nodeB = try XCTUnwrap(parsed.nodes.first(where: { $0.code == "B" }))
        let nodeC = try XCTUnwrap(parsed.nodes.first(where: { $0.code == "C" }))

        XCTAssertTrue(parsed.edges.contains(where: { $0.sourceNodeId == nodeA.id && $0.targetNodeId == nodeB.id && $0.label == "HTTP" }))
        XCTAssertTrue(parsed.edges.contains(where: { $0.sourceNodeId == nodeB.id && $0.targetNodeId == nodeC.id && $0.label == "" }))

        // Auto-layout assigns non-overlapping coordinates left-to-right
        let coords = parsed.nodes.map { "\($0.x),\($0.y)" }
        XCTAssertEqual(Set(coords).count, parsed.nodes.count)
        XCTAssertLessThan(nodeA.x, nodeB.x)
        XCTAssertLessThan(nodeB.x, nodeC.x)
    }

    // MARK: - TopologyCodeCodec: Preserving UUIDs & Bindings on Existing Map

    func testReapplyingEditedCodePreservesExistingNodeUUIDsAndNoteBindings() throws {
        let linkedId = UUID()
        let detachedId = UUID()

        let existingA = TopologyNode(
            code: "api",
            title: "API",
            x: 100,
            y: 200,
            colorHex: "#007AFF",
            noteBinding: .linkedNote(noteId: linkedId)
        )
        let existingB = TopologyNode(
            code: "db",
            title: "Database",
            x: 400,
            y: 200,
            colorHex: "#FF3B30",
            noteBinding: .detachedMapNote(mapNoteId: detachedId)
        )
        let existingMap = TopologyMapDocument(
            title: "Original Map",
            nodes: [existingA, existingB],
            edges: [TopologyEdge(sourceNodeId: existingA.id, targetNodeId: existingB.id, label: "SQL")]
        )

        // Edit titles, add a new node `cache`, keep `api` and `db` without re-specifying bindings/colors
        let editedCode = """
        map "Updated Map"
        node API "API v2" @ (120, 220)
        node db "Primary DB" @ (460, 220) [map-note]
        node cache "Redis Cache" @ (460, 80)
        API -> db : "Postgres"
        API -> cache : "TCP"
        """

        let result = TopologyCodeCodec.parseCode(editedCode, existingMap: existingMap)
        guard case .success(let parsed) = result else {
            XCTFail("Expected parseCode to succeed, got \(result)")
            return
        }

        XCTAssertEqual(parsed.title, "Updated Map")
        XCTAssertEqual(parsed.nodes.count, 3)

        let parsedApi = try XCTUnwrap(parsed.nodes.first(where: { $0.code.lowercased() == "api" }))
        let parsedDb = try XCTUnwrap(parsed.nodes.first(where: { $0.code.lowercased() == "db" }))
        let parsedCache = try XCTUnwrap(parsed.nodes.first(where: { $0.code == "cache" }))

        // Existing UUIDs, bindings, and fallback colors preserved
        XCTAssertEqual(parsedApi.id, existingA.id)
        XCTAssertEqual(parsedApi.title, "API v2")
        XCTAssertEqual(parsedApi.x, 120)
        XCTAssertEqual(parsedApi.y, 220)
        XCTAssertEqual(parsedApi.colorHex, "#007AFF")
        XCTAssertEqual(parsedApi.noteBinding, .linkedNote(noteId: linkedId))

        XCTAssertEqual(parsedDb.id, existingB.id)
        XCTAssertEqual(parsedDb.title, "Primary DB")
        XCTAssertEqual(parsedDb.colorHex, "#FF3B30")
        XCTAssertEqual(parsedDb.noteBinding, .detachedMapNote(mapNoteId: detachedId))
        XCTAssertTrue(parsed.nodeIdsNeedingDetachedNote.isEmpty)

        // New node gets a fresh UUID
        XCTAssertNotEqual(parsedCache.id, existingA.id)
        XCTAssertNotEqual(parsedCache.id, existingB.id)
        XCTAssertEqual(parsedCache.noteBinding, .none)
    }

    // MARK: - TopologyCodeCodec: Diagnostics

    func testDiagnosticsOnEmptyCodeAndInvalidSyntaxLines() {
        // Empty and comment-only code
        for emptySample in ["", "   \n\n  ", "// only a comment\n# another comment"] {
            let result = TopologyCodeCodec.parseCode(emptySample)
            guard case .failure(let error) = result else {
                XCTFail("Expected failure for empty code sample: \(emptySample.debugDescription)")
                continue
            }
            XCTAssertFalse(error.diagnostics.isEmpty)
            XCTAssertEqual(error.diagnostics.first?.line, 1)
        }

        // Invalid node declaration, invalid edge syntax, and unrecognized statement
        let invalidCode = """
        map "Broken"
        node ??? "Bad Node"
        -> B
        unrecognized statement here
        """
        let result = TopologyCodeCodec.parseCode(invalidCode)
        guard case .failure(let error) = result else {
            XCTFail("Expected failure diagnostics for invalid syntax lines")
            return
        }

        XCTAssertEqual(error.diagnostics.map(\.line), [2, 3, 4])
    }

    // MARK: - TopologyEdge: Codable & Backward Compatibility

    func testTopologyEdgeCodableRoundTripAllStylesArrowsAndColorHex() throws {
        let srcId = UUID()
        let dstId = UUID()
        let samples: [TopologyEdge] = [
            TopologyEdge(sourceNodeId: srcId, targetNodeId: dstId, label: "solid-dir", style: .solid, arrowStyle: .directed, colorHex: "#007AFF"),
            TopologyEdge(sourceNodeId: srcId, targetNodeId: dstId, label: "solid-bi", style: .solid, arrowStyle: .bidirectional, colorHex: "#34C759"),
            TopologyEdge(sourceNodeId: srcId, targetNodeId: dstId, label: "solid-undir", style: .solid, arrowStyle: .undirected, colorHex: nil),
            TopologyEdge(sourceNodeId: srcId, targetNodeId: dstId, label: "dashed-dir", style: .dashed, arrowStyle: .directed, colorHex: "#FF9500"),
            TopologyEdge(sourceNodeId: srcId, targetNodeId: dstId, label: "dashed-bi", style: .dashed, arrowStyle: .bidirectional, colorHex: "#AF52DE"),
            TopologyEdge(sourceNodeId: srcId, targetNodeId: dstId, label: "", style: .dashed, arrowStyle: .undirected, colorHex: "#FF2D55")
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for original in samples {
            let data = try encoder.encode(original)
            let decoded = try decoder.decode(TopologyEdge.self, from: data)
            XCTAssertEqual(decoded, original)
            XCTAssertEqual(decoded.style, original.style)
            XCTAssertEqual(decoded.arrowStyle, original.arrowStyle)
            XCTAssertEqual(decoded.colorHex, original.colorHex)
            XCTAssertEqual(decoded.label, original.label)
        }
    }

    func testTopologyEdgeLegacyJSONDecodingDefaultsMissingFields() throws {
        let edgeId = UUID()
        let srcId = UUID()
        let dstId = UUID()

        let legacyJSONWithLabel = """
        {
            "id": "\(edgeId.uuidString)",
            "sourceNodeId": "\(srcId.uuidString)",
            "targetNodeId": "\(dstId.uuidString)",
            "label": "legacy-link"
        }
        """
        let decodedWithLabel = try JSONDecoder().decode(TopologyEdge.self, from: Data(legacyJSONWithLabel.utf8))
        XCTAssertEqual(decodedWithLabel.id, edgeId)
        XCTAssertEqual(decodedWithLabel.sourceNodeId, srcId)
        XCTAssertEqual(decodedWithLabel.targetNodeId, dstId)
        XCTAssertEqual(decodedWithLabel.label, "legacy-link")
        XCTAssertEqual(decodedWithLabel.style, .solid)
        XCTAssertEqual(decodedWithLabel.arrowStyle, .directed)
        XCTAssertNil(decodedWithLabel.colorHex)

        // Also verify omitting `label` defaults to empty string
        let legacyJSONMinimal = """
        {
            "id": "\(edgeId.uuidString)",
            "sourceNodeId": "\(srcId.uuidString)",
            "targetNodeId": "\(dstId.uuidString)"
        }
        """
        let decodedMinimal = try JSONDecoder().decode(TopologyEdge.self, from: Data(legacyJSONMinimal.utf8))
        XCTAssertEqual(decodedMinimal.label, "")
        XCTAssertEqual(decodedMinimal.style, .solid)
        XCTAssertEqual(decodedMinimal.arrowStyle, .directed)
        XCTAssertNil(decodedMinimal.colorHex)
    }

    // MARK: - TopologyCodeCodec: All 6 Connector Forms

    func testCodecRoundTripAllSixConnectorFormsWithAndWithoutLabels() throws {
        let cases: [(token: String, style: TopologyEdgeStyle, arrowStyle: TopologyEdgeArrowStyle)] = [
            ("->", .solid, .directed),
            ("<->", .solid, .bidirectional),
            ("--", .solid, .undirected),
            ("-.->", .dashed, .directed),
            ("<-.->", .dashed, .bidirectional),
            ("-.-", .dashed, .undirected)
        ]

        // Create pairs of nodes for labeled and unlabeled variants of each connector form
        var nodes: [TopologyNode] = []
        var edges: [TopologyEdge] = []

        for (index, item) in cases.enumerated() {
            let srcL = TopologyNode(code: "s\(index)l", title: "SrcL\(index)", x: Double(index * 200), y: 100)
            let dstL = TopologyNode(code: "d\(index)l", title: "DstL\(index)", x: Double(index * 200 + 100), y: 100)
            let srcU = TopologyNode(code: "s\(index)u", title: "SrcU\(index)", x: Double(index * 200), y: 260)
            let dstU = TopologyNode(code: "d\(index)u", title: "DstU\(index)", x: Double(index * 200 + 100), y: 260)
            nodes.append(contentsOf: [srcL, dstL, srcU, dstU])

            edges.append(TopologyEdge(
                sourceNodeId: srcL.id,
                targetNodeId: dstL.id,
                label: "lbl-\(index)",
                style: item.style,
                arrowStyle: item.arrowStyle
            ))
            edges.append(TopologyEdge(
                sourceNodeId: srcU.id,
                targetNodeId: dstU.id,
                label: "",
                style: item.style,
                arrowStyle: item.arrowStyle
            ))
        }

        let map = TopologyMapDocument(title: "All Connectors", nodes: nodes, edges: edges)
        let exported = TopologyCodeCodec.exportCode(map: map)
        let exportedLines = Set(exported.components(separatedBy: .newlines))

        for (index, item) in cases.enumerated() {
            XCTAssertTrue(
                exportedLines.contains("s\(index)l \(item.token) d\(index)l : \"lbl-\(index)\""),
                "Missing expected labeled connector line for \(item.token) in:\n\(exported)"
            )
            XCTAssertTrue(
                exportedLines.contains("s\(index)u \(item.token) d\(index)u"),
                "Missing expected unlabeled connector line for \(item.token) in:\n\(exported)"
            )
        }

        let parsedResult = TopologyCodeCodec.parseCode(exported)
        guard case .success(let parsed) = parsedResult else {
            XCTFail("Expected parseCode to succeed for all 6 connectors, got \(parsedResult)")
            return
        }

        XCTAssertEqual(parsed.edges.count, cases.count * 2)
        let idByCode = Dictionary(uniqueKeysWithValues: parsed.nodes.map { ($0.code, $0.id) })

        for (index, item) in cases.enumerated() {
            let sL = try XCTUnwrap(idByCode["s\(index)l"])
            let dL = try XCTUnwrap(idByCode["d\(index)l"])
            let labeledEdge = try XCTUnwrap(parsed.edges.first(where: { $0.sourceNodeId == sL && $0.targetNodeId == dL }))
            XCTAssertEqual(labeledEdge.label, "lbl-\(index)")
            XCTAssertEqual(labeledEdge.style, item.style)
            XCTAssertEqual(labeledEdge.arrowStyle, item.arrowStyle)

            let sU = try XCTUnwrap(idByCode["s\(index)u"])
            let dU = try XCTUnwrap(idByCode["d\(index)u"])
            let unlabeledEdge = try XCTUnwrap(parsed.edges.first(where: { $0.sourceNodeId == sU && $0.targetNodeId == dU }))
            XCTAssertEqual(unlabeledEdge.label, "")
            XCTAssertEqual(unlabeledEdge.style, item.style)
            XCTAssertEqual(unlabeledEdge.arrowStyle, item.arrowStyle)
        }
    }
}
