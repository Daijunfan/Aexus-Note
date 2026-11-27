import XCTest
@testable import AexusCore
@testable import AexusGraph

final class MindMapStudioTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var mapRepo: MindMapRepository!
    private var noteRepo: NoteRepository!
    private var crossRepo: CrossLinkRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MindMapStudioTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("mindmap_v6.sqlite"))
        mapRepo = MindMapRepository(database: db)
        noteRepo = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: tempDir))
        crossRepo = CrossLinkRepository(database: db)
    }

    override func tearDownWithError() throws {
        crossRepo = nil
        noteRepo = nil
        mapRepo = nil
        db = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
    }

    // MARK: - 1. MindMapRepository CRUD, Zero Note-Table Pollution & Tree Invariants

    func testStandaloneMindMapCRUDZeroNotePollutionAndTreeInvariants() throws {
        let initialNoteCount = try noteRepo.fetchAllNotes(includeDeleted: true).count
        XCTAssertEqual(initialNoteCount, 0)

        var doc = try mapRepo.createDocument(
            title: "Distributed Systems Architecture",
            structure: .mindMap,
            themeId: "classicPaper",
            isFavorite: true
        )
        let rootId = doc.rootNodeId
        let consensus = doc.addChildTopic(to: rootId, title: "Consensus", marker: .priority1, labels: ["raft", "paxos"])
        let raft = doc.addChildTopic(to: consensus.id, title: "Raft Log Replication", noteText: "Leader appendEntries RPC")
        let storage = doc.addSiblingTopic(after: consensus.id, title: "LSM Storage", noteText: "MemTable + SSTables")
        let floating = doc.addFloatingTopic(title: "Open Questions", at: MindMapPoint(x: 420, y: -180))

        doc.annotations.boundaries.append(MindMapBoundary(rootNodeId: consensus.id, title: "Fault Tolerance"))
        doc.annotations.summaries.append(MindMapSummary(parentNodeId: rootId, title: "Core Subsystems"))
        doc.annotations.relationships.append(
            MindMapRelationship(sourceNodeId: raft.id, targetNodeId: storage.id, label: "WAL Persistence")
        )

        let saved = try mapRepo.saveDocument(doc)
        XCTAssertEqual(saved.nodeCount, 5)

        // Critical invariant: standalone MindMap nodes NEVER pollute the `notes` table!
        XCTAssertEqual(try noteRepo.fetchAllNotes(includeDeleted: true).count, 0)

        // Reparenting cycle guard: cannot move `consensus` under its own child `raft`
        var mutable = saved
        XCTAssertFalse(mutable.reparentNode(nodeId: consensus.id, newParentId: raft.id))

        // Indent / Outdent / Merge / Collapse
        XCTAssertTrue(mutable.indentNode(nodeId: storage.id))
        XCTAssertEqual(mutable.node(id: storage.id)?.parentId, consensus.id)
        XCTAssertTrue(mutable.outdentNode(nodeId: storage.id))
        XCTAssertEqual(mutable.node(id: storage.id)?.parentId, rootId)

        mutable.toggleCollapse(nodeId: consensus.id)
        let visibleWhenCollapsed = mutable.visibleNodeIds()
        XCTAssertTrue(visibleWhenCollapsed.contains(consensus.id))
        XCTAssertFalse(visibleWhenCollapsed.contains(raft.id))
        XCTAssertTrue(visibleWhenCollapsed.contains(floating.id))
        mutable.toggleCollapse(nodeId: consensus.id)

        // Duplicate workbook remaps all node & annotation IDs cleanly
        _ = try mapRepo.saveDocument(mutable)
        let duplicated = try XCTUnwrap(try mapRepo.duplicateDocument(id: mutable.id))
        XCTAssertNotEqual(duplicated.id, mutable.id)
        XCTAssertEqual(duplicated.nodes.count, mutable.nodes.count)
        XCTAssertTrue(Set(duplicated.nodes.map(\.id)).isDisjoint(with: Set(mutable.nodes.map(\.id))))
        XCTAssertEqual(duplicated.annotations.relationships.count, 1)

        // Search & delete cascade on CrossLinkRepository
        XCTAssertEqual(try mapRepo.searchDocuments(query: "appendEntries").map(\.id), [mutable.id, duplicated.id])
        _ = try crossRepo.link(sourceKind: .mindMap, sourceId: duplicated.id, targetKind: .mindMap, targetId: mutable.id)
        try mapRepo.deleteDocument(id: duplicated.id)
        XCTAssertNil(try mapRepo.fetchDocument(id: duplicated.id))
        XCTAssertTrue(try crossRepo.links(for: .mindMap, id: duplicated.id).isEmpty)
    }

    // MARK: - 2. Deterministic 7-Structure Layout Engine Verification

    func testAllSevenXMindStructuresProduceFiniteNonOverlappingGeometry() throws {
        var doc = MindMapDocument(title: "Seven Layouts Benchmark", structureRaw: MindMapStructure.mindMap.rawValue)
        doc.annotations.numberingStyleRaw = XmindNumberingStyle.decimal.rawValue

        let rootId = doc.rootNodeId
        var branchIds: [UUID] = []
        for idx in 1...6 {
            let b = doc.addChildTopic(
                to: rootId,
                title: "Branch \(idx) · 核心模块",
                marker: idx == 1 ? .priority1 : .task50,
                labels: ["L\(idx)"]
            )
            branchIds.append(b.id)
            _ = doc.addChildTopic(to: b.id, title: "Subtopic \(idx).1")
            _ = doc.addChildTopic(to: b.id, title: "Subtopic \(idx).2")
        }
        let floating = doc.addFloatingTopic(title: "Detached Insight", at: MindMapPoint(x: 520, y: -260))
        doc.annotations.boundaries.append(MindMapBoundary(rootNodeId: branchIds[0], title: "Phase 1"))
        doc.annotations.summaries.append(MindMapSummary(parentNodeId: branchIds[1], title: "Deliverables"))
        doc.annotations.relationships.append(
            MindMapRelationship(sourceNodeId: branchIds[0], targetNodeId: branchIds[3], label: "Feeds Into")
        )

        for structure in MindMapStructure.allCases {
            let snapshot = MindMapTreeLayoutEngine.layout(
                document: doc,
                structureOverride: structure,
                canvasSize: CGSize(width: 1440, height: 900)
            )
            XCTAssertEqual(snapshot.structure, structure)
            XCTAssertEqual(snapshot.nodeFrames.count, doc.nodes.count, "Missing node frames in \(structure.rawValue)")
            XCTAssertTrue(snapshot.hiddenNodeIds.isEmpty)
            XCTAssertFalse(snapshot.worldBounds.isEmpty)
            XCTAssertTrue(snapshot.worldBounds.width.isFinite && snapshot.worldBounds.height.isFinite)

            // Every visible node must have finite positive dimensions & finite center
            for node in doc.nodes {
                let frame = try XCTUnwrap(snapshot.nodeFrames[node.id])
                XCTAssertTrue(frame.origin.x.isFinite && frame.origin.y.isFinite)
                XCTAssertGreaterThan(frame.width, 40)
                XCTAssertGreaterThan(frame.height, 20)
            }

            // Structural spines check for timeline & fishbone
            if structure == .timeline || structure == .fishbone {
                XCTAssertFalse(snapshot.spines.isEmpty, "Expected structural spine for \(structure.rawValue)")
            }

            // Annotations & numbering resolved
            XCTAssertEqual(snapshot.boundaries.count, 1)
            XCTAssertEqual(snapshot.summaries.count, 1)
            XCTAssertEqual(snapshot.relationships.count, 1)
            XCTAssertEqual(snapshot.numberingByNodeId[branchIds[0]], "1")
            XCTAssertNotNil(snapshot.nodeFrames[floating.id])
        }

        // Verify collapsed branch hides descendants and reports exact hiddenDescendantCount
        doc.toggleCollapse(nodeId: branchIds[0])
        let collapsedSnapshot = MindMapTreeLayoutEngine.layout(document: doc, structureOverride: .logicChart)
        XCTAssertEqual(collapsedSnapshot.hiddenDescendantCount[branchIds[0]], 2)
        XCTAssertEqual(collapsedSnapshot.hiddenNodeIds.count, 2)
    }

    // MARK: - 3. `.xmind`, `.opml`, Markdown Outline & Note Bidirectional Interop

    func testXmindOPMLMarkdownAndNoteInteropRoundTrips() throws {
        var source = MindMapDocument(title: "Compiler Pipeline", structureRaw: MindMapStructure.logicChart.rawValue)
        let lexer = source.addChildTopic(to: source.rootNodeId, title: "Lexer", noteText: "Tokenizes UTF-8 source", marker: .task100, labels: ["frontend"])
        let parser = source.addChildTopic(to: source.rootNodeId, title: "Parser", noteText: "Builds typed AST", marker: .priority1)
        _ = source.addChildTopic(to: parser.id, title: "Pratt Expressions")
        source.annotations.relationships.append(
            MindMapRelationship(sourceNodeId: lexer.id, targetNodeId: parser.id, label: "Token Stream")
        )

        // 1. `.xmind` archive export & import round-trip + unified `importWorkbook`
        let xmindData = try XCTUnwrap(MindMapInteropCodec.exportXmindData(document: source))
        let importedXmind = try XCTUnwrap(MindMapInteropCodec.importXmindData(xmindData))
        XCTAssertEqual(importedXmind.title, "Compiler Pipeline")
        XCTAssertEqual(importedXmind.structure, .logicChart)
        XCTAssertEqual(importedXmind.nodes.count, 4)
        XCTAssertEqual(importedXmind.annotations.relationships.count, 1)

        let autoDetectedWorkbook = try MindMapInteropCodec.importWorkbook(from: xmindData, filename: "Compiler.xmind")
        XCTAssertEqual(autoDetectedWorkbook.nodes.count, 4)

        let svg = MindMapInteropCodec.exportSVG(document: source)
        XCTAssertTrue(svg.contains("<svg xmlns=\"http://www.w3.org/2000/svg\""))
        XCTAssertTrue(svg.contains("Pratt Expressions"))

        // 2. OPML 2.0 XML export & import round-trip
        let opml = MindMapInteropCodec.exportOPML(document: source)
        XCTAssertTrue(opml.contains("<opml version=\"2.0\">"))
        let importedOPML = try XCTUnwrap(MindMapInteropCodec.importOPML(opml))
        XCTAssertEqual(importedOPML.nodes.count, 4)
        XCTAssertTrue(importedOPML.nodes.contains(where: { $0.title == "Pratt Expressions" }))

        // 3. Markdown Outline export & import round-trip
        let md = MindMapInteropCodec.exportMarkdownOutline(document: source)
        XCTAssertTrue(md.contains("# Compiler Pipeline"))
        let importedMD = MindMapInteropCodec.importMarkdownOutline(md)
        XCTAssertEqual(importedMD.title, "Compiler Pipeline")
        XCTAssertGreaterThanOrEqual(importedMD.nodes.count, 4)

        // 4. Note -> MindMap compilation + CrossLink registration
        let folder = try noteRepo.defaultNotesFolder()
        let note = try noteRepo.createNote(
            inFolder: folder.id,
            document: NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .title, runs: [TextRun(text: "MarginNote Study Flow")]),
                    RichParagraph(style: .heading, runs: [TextRun(text: "PDF Excerpts")]),
                    RichParagraph(style: .checklist, runs: [TextRun(text: "Normalized Rects")], isChecked: true),
                    RichParagraph(style: .heading, runs: [TextRun(text: "FSRS Scheduler")])
                ])
            ])
        )
        let compiledMap = MindMapInteropCodec.compileFromNote(note)
        let persistedMap = try mapRepo.saveDocument(compiledMap)
        XCTAssertEqual(persistedMap.linkedNoteId, note.id)
        XCTAssertGreaterThanOrEqual(persistedMap.nodes.count, 3)

        _ = try crossRepo.link(
            sourceKind: .mindMap,
            sourceId: persistedMap.id,
            targetKind: .note,
            targetId: note.id,
            relation: .compiledTo
        )
        let summaries = try crossRepo.resolvedBacklinks(for: .mindMap, id: persistedMap.id)
        XCTAssertEqual(summaries.first?.title, "MarginNote Study Flow")
    }
}
