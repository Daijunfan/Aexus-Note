import XCTest
import CoreGraphics
import SwiftUI
import AexusCore
@testable import AexusGraph

final class GraphAndInspectorTests: XCTestCase {

    // MARK: - Fixtures

    private func makeUUID(_ suffix: Int) -> UUID {
        let hex = String(format: "%012X", suffix)
        return UUID(uuidString: "00000000-0000-0000-0000-\(hex)")!
    }

    private func makeFixtureSet() -> (folders: [Folder], notes: [Note], links: [NoteLink]) {
        let workFolder = Folder(id: makeUUID(100), name: "Work", icon: "briefcase.fill", colorHex: "#E5A900", sortOrder: 0)
        let personalFolder = Folder(id: makeUUID(101), name: "Personal", icon: "person.fill", colorHex: "#34C759", sortOrder: 1)
        let defaultFolder = Folder(id: makeUUID(102), name: "Notes", icon: "folder", colorHex: nil, sortOrder: 2)

        let n1 = Note(
            id: makeUUID(1),
            folderId: workFolder.id,
            title: "Architecture",
            plainText: "Architecture overview #swift #design",
            isPinned: true,
            tags: ["swift", "design"],
            wordCount: 4,
            characterCount: 36
        )
        let n2 = Note(
            id: makeUUID(2),
            folderId: workFolder.id,
            title: "Roadmap",
            plainText: "Q4 Sprint Roadmap #swift #planning",
            tags: ["SWIFT", "#planning", "swift"],
            wordCount: 5,
            characterCount: 34
        )
        let n3 = Note(
            id: makeUUID(3),
            folderId: personalFolder.id,
            title: "Journal",
            plainText: "Daily notes #personal #design",
            tags: ["personal", "design"],
            wordCount: 4,
            characterCount: 29
        )
        let n4 = Note(
            id: makeUUID(4),
            folderId: defaultFolder.id,
            title: "Vault Secret",
            plainText: "",
            isLocked: true,
            tags: []
        )
        let n5 = Note(
            id: makeUUID(5),
            folderId: personalFolder.id,
            title: "Archive Note",
            plainText: "Deep link chain #archive",
            tags: ["archive"]
        )
        let deleted = Note(
            id: makeUUID(6),
            folderId: workFolder.id,
            title: "Trashed Note",
            plainText: "Deleted",
            isDeleted: true,
            tags: ["swift"]
        )

        let links: [NoteLink] = [
            // Valid explicit links: 1 -> 2, 2 -> 3, 3 -> 5, 1 -> 4
            NoteLink(sourceNoteId: n1.id, targetNoteId: n2.id, targetTitle: n2.title, contextSnippet: "See [[Roadmap]]"),
            NoteLink(sourceNoteId: n2.id, targetNoteId: n3.id, targetTitle: n3.title, contextSnippet: "Ref [[Journal]]"),
            NoteLink(sourceNoteId: n3.id, targetNoteId: n5.id, targetTitle: n5.title, contextSnippet: "Old [[Archive Note]]"),
            NoteLink(sourceNoteId: n1.id, targetNoteId: n4.id, targetTitle: n4.title, contextSnippet: "Locked [[Vault Secret]]"),
            // Duplicate link (should be deduplicated)
            NoteLink(sourceNoteId: n1.id, targetNoteId: n2.id, targetTitle: n2.title, contextSnippet: "Duplicate"),
            // Self-loop (should be ignored)
            NoteLink(sourceNoteId: n1.id, targetNoteId: n1.id, targetTitle: n1.title, contextSnippet: "Self"),
            // Link to soft-deleted note (should be excluded when includeDeletedNotes == false)
            NoteLink(sourceNoteId: n1.id, targetNoteId: deleted.id, targetTitle: deleted.title, contextSnippet: "Deleted"),
            // Orphaned link to non-existent UUID (should be ignored)
            NoteLink(sourceNoteId: n2.id, targetNoteId: makeUUID(999), targetTitle: "Ghost", contextSnippet: "Orphan")
        ]

        return ([workFolder, personalFolder, defaultFolder], [n1, n2, n3, n4, n5, deleted], links)
    }

    // MARK: - 1. Explicit & Shared-Tag Graph Building

    func testBuildExplicitLinksExcludesDeletedOrphansSelfLoopsAndDuplicates() throws {
        let (folders, notes, links) = makeFixtureSet()
        let graph = KnowledgeGraph.build(
            notes: notes,
            folders: folders,
            links: links,
            includeSharedTagEdges: false
        )

        XCTAssertEqual(graph.nodes.count, 5)
        XCTAssertEqual(graph.edges.count, 4)
        XCTAssertEqual(graph.explicitEdgeCount, 4)
        XCTAssertEqual(graph.sharedTagEdgeCount, 0)
        XCTAssertNil(graph.node(for: makeUUID(6)), "Soft-deleted note must be excluded by default")

        let arch = try XCTUnwrap(graph.node(for: makeUUID(1)))
        XCTAssertEqual(arch.title, "Architecture")
        XCTAssertEqual(arch.folderName, "Work")
        XCTAssertEqual(arch.folderColorHex, "#E5A900")
        XCTAssertTrue(arch.isPinned)
        XCTAssertFalse(arch.isLocked)
        XCTAssertEqual(arch.outDegree, 2)
        XCTAssertEqual(arch.inDegree, 0)
        XCTAssertEqual(arch.degree, 2)

        let vault = try XCTUnwrap(graph.node(for: makeUUID(4)))
        XCTAssertTrue(vault.isLocked)
        XCTAssertEqual(vault.inDegree, 1)
        XCTAssertTrue(GraphTheme.fallbackFolderPalette.contains(vault.folderColorHex))

        // Opt-in includeDeletedNotes includes trashed node and its link
        let withDeleted = KnowledgeGraph.build(
            notes: notes,
            folders: folders,
            links: links,
            includeSharedTagEdges: false,
            includeDeletedNotes: true
        )
        XCTAssertEqual(withDeleted.nodes.count, 6)
        XCTAssertEqual(withDeleted.explicitEdgeCount, 5)
        XCTAssertNotNil(withDeleted.node(for: makeUUID(6)))
    }

    func testBuildWithSharedTagEdgesNormalizesAndConnectsPeers() {
        let (folders, notes, links) = makeFixtureSet()
        let graph = KnowledgeGraph.build(
            notes: notes,
            folders: folders,
            links: links,
            includeSharedTagEdges: true
        )

        XCTAssertEqual(graph.explicitEdgeCount, 4)
        XCTAssertEqual(graph.sharedTagEdgeCount, 2)

        let tagEdges = graph.edges.filter { $0.kind == .sharedTag }
        XCTAssertTrue(tagEdges.contains { edge in
            Set([edge.sourceId, edge.targetId]) == Set([makeUUID(1), makeUUID(2)]) &&
            edge.sharedTags == ["swift"] &&
            !edge.isDirected
        })
        XCTAssertTrue(tagEdges.contains { edge in
            Set([edge.sourceId, edge.targetId]) == Set([makeUUID(1), makeUUID(3)]) &&
            edge.sharedTags == ["design"]
        })
    }

    func testBuildFolderAndSearchFilteringDropsExternalEdges() {
        let (folders, notes, links) = makeFixtureSet()

        let workOnly = KnowledgeGraph.build(
            notes: notes,
            folders: folders,
            links: links,
            includeSharedTagEdges: false,
            folderFilterId: makeUUID(100)
        )
        XCTAssertEqual(Set(workOnly.nodes.map(\.id)), Set([makeUUID(1), makeUUID(2)]))
        XCTAssertEqual(workOnly.edges.count, 1)

        let tagSearch = KnowledgeGraph.build(
            notes: notes,
            folders: folders,
            links: links,
            searchQuery: "planning"
        )
        XCTAssertEqual(tagSearch.nodes.map(\.id), [makeUUID(2)])
        XCTAssertTrue(tagSearch.edges.isEmpty)

        let folderSearch = KnowledgeGraph.build(
            notes: notes,
            folders: folders,
            links: links,
            searchQuery: "personal"
        )
        XCTAssertEqual(Set(folderSearch.nodes.map(\.id)), Set([makeUUID(3), makeUUID(5)]))
        XCTAssertEqual(folderSearch.edges.count, 1)
    }

    func testSharedTagCliqueGuardHandlesLargeTagGroupsCleanly() {
        let folder = Folder(id: makeUUID(200), name: "Bulk", colorHex: "#007AFF")
        let notes = (1...50).map { i in
            Note(id: makeUUID(i), folderId: folder.id, title: "Note \(i)", tags: ["common"])
        }
        let graph = KnowledgeGraph.build(
            notes: notes,
            folders: [folder],
            links: [],
            includeSharedTagEdges: true,
            maxSharedTagCliqueSize: 10
        )
        XCTAssertEqual(graph.nodes.count, 50)
        XCTAssertEqual(Set(graph.edges.map(\.id)).count, graph.edges.count, "All edge IDs must be unique")
        XCTAssertTrue(graph.edges.allSatisfy { $0.sourceId != $0.targetId && $0.sharedTags == ["common"] })
        XCTAssertTrue(graph.nodes.allSatisfy { $0.degree >= 2 }, "Every member in ring guard must stay connected")
        XCTAssertEqual(graph.sharedTagEdgeCount, 100)
    }

    func testGraphThemeHexParsingAndDeterministicFolderColor() {
        let shortHex = GraphTheme.parseHexColor("#F0A")
        XCTAssertEqual(shortHex.red, 1.0, accuracy: 1e-6)
        XCTAssertEqual(shortHex.green, 0.0, accuracy: 1e-6)
        XCTAssertEqual(shortHex.blue, 10.0 / 15.0, accuracy: 1e-6)

        let fullHex = GraphTheme.parseHexColor("#E5A900")
        XCTAssertEqual(fullHex.red, 0xE5 / 255.0, accuracy: 1e-6)
        XCTAssertEqual(fullHex.green, 0xA9 / 255.0, accuracy: 1e-6)
        XCTAssertEqual(fullHex.blue, 0.0, accuracy: 1e-6)

        let alphaHex = GraphTheme.parseHexColor("#34C75980")
        XCTAssertEqual(alphaHex.alpha, 0x80 / 255.0, accuracy: 1e-6)

        let fallback = GraphTheme.parseHexColor("not-a-color")
        XCTAssertEqual(fallback.red, 0.898, accuracy: 1e-3)

        let id = makeUUID(777)
        let color1 = GraphTheme.resolvedFolderColorHex(folderId: id, explicitHex: nil)
        let color2 = GraphTheme.resolvedFolderColorHex(folderId: id, explicitHex: "  ")
        XCTAssertEqual(color1, color2)
        XCTAssertTrue(GraphTheme.fallbackFolderPalette.contains(color1))
        XCTAssertEqual(GraphTheme.resolvedFolderColorHex(folderId: id, explicitHex: "#123456"), "#123456")
    }

    // MARK: - 2. Local 1-Hop & 2-Hop Subgraph Extraction

    func testExtractLocalSubgraphOneHopAndTwoHopWithInducedEdges() {
        let folder = Folder(id: makeUUID(300), name: "Graph", colorHex: "#E5A900")
        let nA = Note(id: makeUUID(1), folderId: folder.id, title: "A")
        let nB = Note(id: makeUUID(2), folderId: folder.id, title: "B")
        let nC = Note(id: makeUUID(3), folderId: folder.id, title: "C")
        let nD = Note(id: makeUUID(4), folderId: folder.id, title: "D")
        let nE = Note(id: makeUUID(5), folderId: folder.id, title: "E")
        let nF = Note(id: makeUUID(6), folderId: folder.id, title: "F")

        let links = [
            NoteLink(sourceNoteId: nA.id, targetNoteId: nB.id, targetTitle: "B"),
            NoteLink(sourceNoteId: nB.id, targetNoteId: nC.id, targetTitle: "C"),
            NoteLink(sourceNoteId: nC.id, targetNoteId: nD.id, targetTitle: "D"),
            NoteLink(sourceNoteId: nD.id, targetNoteId: nE.id, targetTitle: "E"),
            NoteLink(sourceNoteId: nF.id, targetNoteId: nA.id, targetTitle: "A"),
            NoteLink(sourceNoteId: nB.id, targetNoteId: nF.id, targetTitle: "F")
        ]

        let full = KnowledgeGraph.build(
            notes: [nA, nB, nC, nD, nE, nF],
            folders: [folder],
            links: links
        )

        let hop0 = full.extractLocalSubgraph(centerNoteId: nA.id, depth: 0)
        XCTAssertEqual(hop0.nodes.map(\.id), [nA.id])
        XCTAssertTrue(hop0.edges.isEmpty)
        XCTAssertEqual(hop0.node(for: nA.id)?.hierarchyDepth, 0)

        let hop1 = full.extractLocalSubgraph(centerNoteId: nA.id, depth: 1)
        XCTAssertEqual(Set(hop1.nodes.map(\.id)), Set([nA.id, nB.id, nF.id]))
        XCTAssertEqual(hop1.edges.count, 3)
        XCTAssertEqual(hop1.node(for: nA.id)?.hierarchyDepth, 0)
        XCTAssertEqual(hop1.node(for: nB.id)?.hierarchyDepth, 1)
        XCTAssertEqual(hop1.node(for: nF.id)?.hierarchyDepth, 1)
        XCTAssertEqual(hop1.node(for: nB.id)?.degree, 2)

        let hop2 = full.extractLocalSubgraph(centerNoteId: nA.id, depth: 2)
        XCTAssertEqual(Set(hop2.nodes.map(\.id)), Set([nA.id, nB.id, nC.id, nF.id]))
        XCTAssertEqual(hop2.node(for: nC.id)?.hierarchyDepth, 2)
        XCTAssertNil(hop2.node(for: nD.id))
        XCTAssertNil(hop2.node(for: nE.id))

        let missing = full.extractLocalSubgraph(centerNoteId: makeUUID(999), depth: 2)
        XCTAssertTrue(missing.isEmpty)
    }

    // MARK: - 3. ForceDirectedGraphLayout Determinism, Bounds, Zero-NaN, Stability

    func testForceLayoutIsCompletelyDeterministic() {
        let folder = Folder(id: makeUUID(400), name: "Physics", colorHex: "#AF52DE")
        let notes = (1...14).map { i in
            Note(
                id: makeUUID(i),
                folderId: folder.id,
                title: "Node \(i)",
                tags: i % 2 == 0 ? ["even"] : ["odd"]
            )
        }
        let links = (1...13).map { i in
            NoteLink(sourceNoteId: makeUUID(i), targetNoteId: makeUUID(i + 1), targetTitle: "Node \(i + 1)")
        } + [
            NoteLink(sourceNoteId: makeUUID(1), targetNoteId: makeUUID(7), targetTitle: "Node 7"),
            NoteLink(sourceNoteId: makeUUID(3), targetNoteId: makeUUID(12), targetTitle: "Node 12")
        ]

        let size = CGSize(width: 900, height: 640)
        var graphA = KnowledgeGraph.build(notes: notes, folders: [folder], links: links, includeSharedTagEdges: true)
        var graphB = KnowledgeGraph.build(notes: notes, folders: [folder], links: links, includeSharedTagEdges: true)

        var layoutA = ForceDirectedGraphLayout(bounds: size)
        var layoutB = ForceDirectedGraphLayout(bounds: size)

        layoutA.prepare(graph: &graphA, centerNoteId: makeUUID(1), in: size)
        layoutB.prepare(graph: &graphB, centerNoteId: makeUUID(1), in: size)

        let energyA = layoutA.step(graph: &graphA, iterations: 120)
        let energyB = layoutB.step(graph: &graphB, iterations: 120)

        XCTAssertEqual(energyA, energyB, accuracy: 1e-12)
        XCTAssertEqual(graphA.nodes.count, graphB.nodes.count)
        for (a, b) in zip(graphA.nodes, graphB.nodes) {
            XCTAssertEqual(a.id, b.id)
            XCTAssertEqual(a.position.x, b.position.x, accuracy: 1e-9)
            XCTAssertEqual(a.position.y, b.position.y, accuracy: 1e-9)
            XCTAssertEqual(a.velocity.dx, b.velocity.dx, accuracy: 1e-9)
            XCTAssertEqual(a.velocity.dy, b.velocity.dy, accuracy: 1e-9)
        }
    }

    func testForceLayoutHandlesCoincidentAndCorruptedNaNCoordinatesWithoutNaNOrEscapingBounds() {
        let folder = Folder(id: makeUUID(401), name: "Stress", colorHex: "#FF9500")
        let notes = (1...12).map { Note(id: makeUUID($0), folderId: folder.id, title: "N\($0)") }
        let links = [
            NoteLink(sourceNoteId: makeUUID(1), targetNoteId: makeUUID(2), targetTitle: "N2"),
            NoteLink(sourceNoteId: makeUUID(2), targetNoteId: makeUUID(3), targetTitle: "N3"),
            NoteLink(sourceNoteId: makeUUID(3), targetNoteId: makeUUID(1), targetTitle: "N1")
        ]
        var graph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
        let size = CGSize(width: 600, height: 420)
        var layout = ForceDirectedGraphLayout(bounds: size)

        for idx in graph.nodes.indices {
            graph.nodes[idx].position = CGPoint(x: 300, y: 210)
            graph.nodes[idx].velocity = .zero
        }
        graph.nodes[0].position = CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
        graph.nodes[1].velocity = CGVector(dx: -CGFloat.infinity, dy: CGFloat.nan)

        let earlyEnergy = layout.step(graph: &graph, iterations: 5)
        let finalEnergy = layout.step(graph: &graph, iterations: 180)
        let rect = layout.effectiveBoundsRect(nodeCount: graph.nodes.count)

        XCTAssertTrue(earlyEnergy.isFinite)
        XCTAssertTrue(finalEnergy.isFinite)
        XCTAssertLessThanOrEqual(finalEnergy, earlyEnergy + 1.0)

        for node in graph.nodes {
            XCTAssertTrue(node.position.x.isFinite && !node.position.x.isNaN)
            XCTAssertTrue(node.position.y.isFinite && !node.position.y.isNaN)
            XCTAssertTrue(node.velocity.dx.isFinite && !node.velocity.dx.isNaN)
            XCTAssertTrue(node.velocity.dy.isFinite && !node.velocity.dy.isNaN)
            XCTAssertGreaterThanOrEqual(node.position.x, rect.minX - 0.01)
            XCTAssertLessThanOrEqual(node.position.x, rect.maxX + 0.01)
            XCTAssertGreaterThanOrEqual(node.position.y, rect.minY - 0.01)
            XCTAssertLessThanOrEqual(node.position.y, rect.maxY + 0.01)
        }

        var minPairwiseDistance = Double.greatestFiniteMagnitude
        for i in 0..<(graph.nodes.count - 1) {
            for j in (i + 1)..<graph.nodes.count {
                let d = hypot(
                    Double(graph.nodes[i].position.x - graph.nodes[j].position.x),
                    Double(graph.nodes[i].position.y - graph.nodes[j].position.y)
                )
                minPairwiseDistance = min(minPairwiseDistance, d)
            }
        }
        XCTAssertGreaterThan(minPairwiseDistance, 8.0)
    }

    func testForceLayoutRespectsFixedNodesAndSingleNodeEdgeCase() {
        let folder = Folder(id: makeUUID(402), name: "Pin")
        let n1 = Note(id: makeUUID(1), folderId: folder.id, title: "Fixed")
        let n2 = Note(id: makeUUID(2), folderId: folder.id, title: "Free")
        var graph = KnowledgeGraph.build(
            notes: [n1, n2],
            folders: [folder],
            links: [NoteLink(sourceNoteId: n1.id, targetNoteId: n2.id, targetTitle: "Free")]
        )
        let size = CGSize(width: 600, height: 400)
        var layout = ForceDirectedGraphLayout(bounds: size)
        layout.prepare(graph: &graph, centerNoteId: n1.id, in: size)

        let pinnedPosition = CGPoint(x: 150, y: 120)
        graph.nodes[0].position = pinnedPosition
        graph.nodes[0].isFixed = true

        _ = layout.step(graph: &graph, iterations: 60)
        XCTAssertEqual(graph.nodes[0].position.x, pinnedPosition.x, accuracy: 1e-6)
        XCTAssertEqual(graph.nodes[0].position.y, pinnedPosition.y, accuracy: 1e-6)
        XCTAssertEqual(graph.nodes[0].velocity, .zero)

        var single = KnowledgeGraph.build(notes: [n1], folders: [folder], links: [])
        layout.prepare(graph: &single, centerNoteId: n1.id, in: size)
        let e = layout.step(graph: &single, iterations: 10)
        XCTAssertTrue(e.isFinite)
        XCTAssertTrue(single.nodes[0].position.x.isFinite)
        XCTAssertTrue(single.nodes[0].position.y.isFinite)
    }

    // MARK: - 4. Radial, Phase 2 Mindmap Layouts, Controller & Viewport Transform

    func testRadialAndMindmapPhase2LayoutsProduceFiniteStructuredCoordinates() throws {
        let (folders, notes, links) = makeFixtureSet()
        let size = CGSize(width: 900, height: 600)

        var radialGraph = KnowledgeGraph.build(notes: notes, folders: folders, links: links)
        var radial = RadialLocalGraphLayout(bounds: size)
        radial.prepare(graph: &radialGraph, centerNoteId: makeUUID(1), in: size)
        _ = radial.step(graph: &radialGraph, iterations: 45)

        let radialRoot = try XCTUnwrap(radialGraph.node(for: makeUUID(1)))
        XCTAssertEqual(radialRoot.hierarchyDepth, 0)
        XCTAssertEqual(radialRoot.position.x, size.width * 0.5, accuracy: 1.5)
        XCTAssertEqual(radialRoot.position.y, size.height * 0.5, accuracy: 1.5)
        XCTAssertEqual(radialGraph.node(for: makeUUID(2))?.hierarchyDepth, 1)
        XCTAssertEqual(radialGraph.node(for: makeUUID(3))?.hierarchyDepth, 2)

        var mindmapGraph = KnowledgeGraph.build(notes: notes, folders: folders, links: links)
        var mindmap = MindmapPreviewLayout(bounds: size)
        mindmap.prepare(graph: &mindmapGraph, centerNoteId: makeUUID(1), in: size)
        let energy = mindmap.step(graph: &mindmapGraph, iterations: 50)

        XCTAssertTrue(energy.isFinite)
        XCTAssertEqual(mindmap.mode, .mindmapReady)
        XCTAssertEqual(mindmap.parentByNodeId[makeUUID(2)], makeUUID(1))
        XCTAssertEqual(mindmap.parentByNodeId[makeUUID(3)], makeUUID(2))
        XCTAssertEqual(mindmap.parentByNodeId[makeUUID(5)], makeUUID(3))
        for node in mindmapGraph.nodes {
            XCTAssertTrue(node.position.x.isFinite && node.position.y.isFinite)
            XCTAssertNotNil(node.hierarchyDepth)
        }
    }

    func testViewportTransformClampingRoundTripAndHitTesting() {
        let viewportSize = CGSize(width: 800, height: 600)
        var transform = GraphViewportTransform(panOffset: CGSize(width: 45, height: -30), zoomScale: 1.5)

        let worldPoint = CGPoint(x: 312.5, y: 428.0)
        let screenPoint = transform.worldToScreen(worldPoint, viewportSize: viewportSize)
        let roundTrip = transform.screenToWorld(screenPoint, viewportSize: viewportSize)
        XCTAssertEqual(roundTrip.x, worldPoint.x, accuracy: 1e-6)
        XCTAssertEqual(roundTrip.y, worldPoint.y, accuracy: 1e-6)

        XCTAssertEqual(GraphViewportTransform.clampedZoom(0.01), 0.25)
        XCTAssertEqual(GraphViewportTransform.clampedZoom(9.0), 3.0)
        XCTAssertEqual(GraphViewportTransform.clampedZoom(.nan), 1.0)

        let anchor = CGPoint(x: 520, y: 240)
        let worldAtAnchorBefore = transform.screenToWorld(anchor, viewportSize: viewportSize)
        transform.zoom(by: 1.25, around: anchor, viewportSize: viewportSize)
        let worldAtAnchorAfter = transform.screenToWorld(anchor, viewportSize: viewportSize)
        XCTAssertEqual(worldAtAnchorBefore.x, worldAtAnchorAfter.x, accuracy: 1e-5)
        XCTAssertEqual(worldAtAnchorBefore.y, worldAtAnchorAfter.y, accuracy: 1e-5)

        let node = GraphNode(id: makeUUID(1), title: "Focus", folderId: makeUUID(100), degree: 3, position: worldPoint)
        let nodeScreen = transform.worldToScreen(node.position, viewportSize: viewportSize)
        XCTAssertEqual(transform.hitTestNode(at: nodeScreen, nodes: [node], viewportSize: viewportSize, mode: .forceGraph)?.id, node.id)
        XCTAssertEqual(transform.hitTestNode(at: nodeScreen, nodes: [node], viewportSize: viewportSize, mode: .mindmapReady)?.id, node.id)
        XCTAssertNil(transform.hitTestNode(at: CGPoint(x: nodeScreen.x + 250, y: nodeScreen.y + 250), nodes: [node], viewportSize: viewportSize))
    }

    @MainActor
    func testControllerMiniModeGuardsCameraCenteringAndDragPin() throws {
        let (folders, notes, links) = makeFixtureSet()

        // Mini mode with absent/deleted selectedNoteId must remain empty rather than dumping the whole vault
        let miniController = KnowledgeGraphController(isMiniMode: true)
        miniController.updateCanvasSize(CGSize(width: 260, height: 180))
        miniController.rebuild(
            notes: notes,
            folders: folders,
            links: links,
            selectedNoteId: makeUUID(999),
            isLocalScope: true,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .forceGraph
        )
        XCTAssertTrue(miniController.graph.isEmpty)
        miniController.stopSimulation()

        // Mini mode shared-tag fallback when note has zero explicit links
        let unlinkedA = Note(id: makeUUID(80), folderId: folders[0].id, title: "Alpha", tags: ["topic"])
        let unlinkedB = Note(id: makeUUID(81), folderId: folders[0].id, title: "Beta", tags: ["topic"])
        miniController.rebuild(
            notes: [unlinkedA, unlinkedB],
            folders: folders,
            links: [],
            selectedNoteId: unlinkedA.id,
            isLocalScope: true,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .forceGraph
        )
        XCTAssertEqual(miniController.graph.nodes.count, 2)
        XCTAssertEqual(miniController.graph.sharedTagEdgeCount, 1)
        miniController.stopSimulation()

        // Full controller: centerCamera places focused node at exact screen center; drag fixes and unfixes node
        let fullController = KnowledgeGraphController(isMiniMode: false)
        let canvasSize = CGSize(width: 800, height: 600)
        fullController.updateCanvasSize(canvasSize)
        fullController.rebuild(
            notes: notes,
            folders: folders,
            links: links,
            selectedNoteId: makeUUID(1),
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .forceGraph
        )

        let targetId = makeUUID(2)
        fullController.centerCamera(on: targetId)
        let centeredNode = try XCTUnwrap(fullController.graph.node(for: targetId))
        let screenPoint = fullController.viewport.worldToScreen(centeredNode.position, viewportSize: canvasSize)
        XCTAssertEqual(screenPoint.x, canvasSize.width * 0.5, accuracy: 1e-4)
        XCTAssertEqual(screenPoint.y, canvasSize.height * 0.5, accuracy: 1e-4)

        fullController.beginDraggingNode(targetId)
        XCTAssertTrue(fullController.graph.node(for: targetId)?.isFixed == true)
        fullController.updateDraggingNode(targetId, toScreenPoint: CGPoint(x: 200, y: 150))
        fullController.endDraggingNode(targetId, keepPinned: true)
        XCTAssertTrue(fullController.graph.node(for: targetId)?.isFixed == true)

        fullController.resetAndReheat(centerNoteId: makeUUID(1))
        XCTAssertTrue(fullController.graph.nodes.allSatisfy { !$0.isFixed && $0.position.x.isFinite && $0.position.y.isFinite })
        fullController.stopSimulation()
    }

    // MARK: - 5. Outline (TOC), Stats, & Version Diff Tests

    func testOutlineExtractorBuildsHierarchyAndPreservesParagraphIDsAndCollapsedState() {
        let titleId = makeUUID(10)
        let h1Id = makeUUID(11)
        let sub1Id = makeUUID(12)
        let sub2Id = makeUUID(13)
        let h2Id = makeUUID(14)

        let doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(id: titleId, style: .title, runs: [TextRun(text: "System Design")]),
                RichParagraph(style: .body, runs: [TextRun(text: "Intro body paragraph")]),
                RichParagraph(id: h1Id, style: .heading, runs: [TextRun(text: "Storage")], isCollapsed: true),
                RichParagraph(id: sub1Id, style: .subheading, runs: [TextRun(text: "SQLite WAL")]),
                RichParagraph(id: sub2Id, style: .subheading, runs: [TextRun(text: "FTS5 Index")]),
                RichParagraph(style: .heading, runs: [TextRun(text: "   ")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Ship tests")], isChecked: true),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Polish graph")], isChecked: false)
            ]),
            .table(id: UUID(), data: TableData(rows: [["A", "B"]])),
            .richText(id: UUID(), paragraphs: [
                RichParagraph(id: h2Id, style: .heading, runs: [TextRun(text: "Knowledge Graph")])
            ])
        ])

        let flat = OutlineExtractor.extractFlat(from: doc)
        XCTAssertEqual(flat.map(\.paragraphId), [titleId, h1Id, sub1Id, sub2Id, h2Id])

        let tree = OutlineExtractor.extractHierarchy(from: doc)
        XCTAssertEqual(tree.count, 1)
        XCTAssertEqual(tree[0].paragraphId, titleId)
        XCTAssertEqual(tree[0].level, 0)
        XCTAssertEqual(tree[0].children.count, 2)

        let storage = tree[0].children[0]
        XCTAssertEqual(storage.paragraphId, h1Id)
        XCTAssertEqual(storage.level, 1)
        XCTAssertTrue(storage.isCollapsed)
        XCTAssertEqual(storage.children.map(\.paragraphId), [sub1Id, sub2Id])
        XCTAssertEqual(storage.children.map(\.level), [2, 2])

        let graphHeading = tree[0].children[1]
        XCTAssertEqual(graphHeading.paragraphId, h2Id)
        XCTAssertTrue(graphHeading.children.isEmpty)

        let progress = OutlineExtractor.checklistProgress(from: doc)
        XCTAssertEqual(progress.total, 2)
        XCTAssertEqual(progress.completed, 1)
        XCTAssertEqual(progress.percentage, 50)
        XCTAssertFalse(progress.isComplete)
    }

    func testOutlineExtractorHandlesLeadingSubheadingsWithoutParentTitle() {
        let orphanSub = makeUUID(20)
        let laterTitle = makeUUID(21)
        let doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(id: orphanSub, style: .subheading, runs: [TextRun(text: "Standalone Subheading")]),
                RichParagraph(id: laterTitle, style: .title, runs: [TextRun(text: "Main Title")])
            ])
        ])
        let tree = OutlineExtractor.extractHierarchy(from: doc)
        XCTAssertEqual(tree.count, 2)
        XCTAssertEqual(tree[0].paragraphId, orphanSub)
        XCTAssertEqual(tree[1].paragraphId, laterTitle)
    }

    func testNoteStatisticsAndVersionDiffEngineEdgeCases() {
        let doc = NoteDocument.fromPlainText("Title\n" + Array(repeating: "word", count: 420).joined(separator: " "))
        let note = Note(folderId: makeUUID(1), title: "Title", document: doc, plainText: "")
        let stats = OutlineExtractor.computeStatistics(for: note)
        XCTAssertEqual(stats.wordCount, 421)
        XCTAssertEqual(stats.readingTimeMinutes, 2)
        XCTAssertEqual(stats.readingTimeLabel, "2 min")

        // Identical diff (with CRLF normalization)
        let same = VersionDiffEngine.diff(snapshotText: "Line 1\nLine 2", currentText: "Line 1\r\nLine 2")
        XCTAssertFalse(same.hasChanges)
        XCTAssertEqual(same.addedCount, 0)
        XCTAssertEqual(same.removedCount, 0)

        // Pure additions from empty snapshot
        let pureAdd = VersionDiffEngine.diff(snapshotText: "", currentText: "One\nTwo")
        XCTAssertEqual(pureAdd.addedCount, 2)
        XCTAssertEqual(pureAdd.removedCount, 0)

        // Pure deletions to empty current note
        let pureRemove = VersionDiffEngine.diff(snapshotText: "Old 1\nOld 2\nOld 3", currentText: "")
        XCTAssertEqual(pureRemove.addedCount, 0)
        XCTAssertEqual(pureRemove.removedCount, 3)

        // Mixed add/remove/unchanged diff
        let diff = VersionDiffEngine.diff(
            snapshotText: "Alpha\nBeta\nGamma",
            currentText: "Alpha\nBeta Updated\nGamma\nDelta"
        )
        XCTAssertTrue(diff.hasChanges)
        XCTAssertEqual(diff.removedCount, 1)
        XCTAssertEqual(diff.addedCount, 2)
        XCTAssertTrue(diff.lines.contains { $0.kind == .removed && $0.text == "Beta" })
        XCTAssertTrue(diff.lines.contains { $0.kind == .added && $0.text == "Delta" })

        // Line cap guard
        let longText = (1...50).map { "Line \($0)" }.joined(separator: "\n")
        let capped = VersionDiffEngine.diff(snapshotText: "", currentText: longText, maxLines: 15)
        XCTAssertEqual(capped.addedCount, 15)
    }

    // MARK: - 6. Wave-1 Public API Signature Smoke Tests

    @MainActor
    func testWave1PublicInitializersCompileCleanly() {
        let (folders, notes, links) = makeFixtureSet()
        let firstNote = notes[0]
        let sampleVersion = NoteVersion(
            noteId: firstNote.id,
            title: firstNote.title,
            documentJSON: Data(),
            plainText: "Old snapshot",
            reason: "Manual Snapshot"
        )

        let fullGraphView = KnowledgeGraphView(
            notes: notes,
            folders: folders,
            links: links,
            selectedNoteId: firstNote.id,
            isMiniMode: false,
            onSelectNote: { _ in }
        )
        let miniGraphView = KnowledgeGraphView(
            notes: notes,
            folders: folders,
            links: links,
            selectedNoteId: firstNote.id,
            isMiniMode: true
        ) { _ in }

        let inspectorView = NoteInspectorView(
            note: firstNote,
            backlinks: [],
            outgoingLinks: Array(links.prefix(2)),
            allNotes: notes,
            allFolders: folders,
            versions: [sampleVersion],
            onSelectNote: { _ in },
            onSelectHeading: { _ in },
            onAddTag: { _ in },
            onRemoveTag: { _ in },
            onSaveVersionSnapshot: {},
            onRestoreVersion: { _ in },
            onOpenFullGraph: {}
        )

        XCTAssertFalse(fullGraphView.isMiniMode)
        XCTAssertTrue(miniGraphView.isMiniMode)
        XCTAssertEqual(inspectorView.note.id, firstNote.id)
    }

    // MARK: - 7. Wave-3 Audit Regression Tests (Inspector Link Privacy & Layout Reheat)

    func testInspectorLinkFilterExcludesDeletedLockedAndMissingPeerNotes() {
        let folderId = makeUUID(500)
        let current = Note(id: makeUUID(1), folderId: folderId, title: "Current")
        let activePeer = Note(id: makeUUID(2), folderId: folderId, title: "Active Peer")
        let deletedPeer = Note(id: makeUUID(3), folderId: folderId, title: "Trashed Peer", isDeleted: true)
        let lockedPeer = Note(id: makeUUID(4), folderId: folderId, title: "Locked Secret", isLocked: true)
        let missingPeerId = makeUUID(999)

        let notesById = Dictionary(uniqueKeysWithValues: [current, activePeer, deletedPeer, lockedPeer].map { ($0.id, $0) })

        let outgoing: [NoteLink] = [
            NoteLink(sourceNoteId: current.id, targetNoteId: activePeer.id, targetTitle: activePeer.title, contextSnippet: "Valid"),
            NoteLink(sourceNoteId: current.id, targetNoteId: deletedPeer.id, targetTitle: deletedPeer.title, contextSnippet: "Deleted"),
            NoteLink(sourceNoteId: current.id, targetNoteId: lockedPeer.id, targetTitle: lockedPeer.title, contextSnippet: "Locked"),
            NoteLink(sourceNoteId: current.id, targetNoteId: missingPeerId, targetTitle: "Ghost", contextSnippet: "Absent")
        ]

        let backlinks: [NoteLink] = [
            NoteLink(sourceNoteId: activePeer.id, targetNoteId: current.id, targetTitle: current.title, contextSnippet: "Valid backlink"),
            NoteLink(sourceNoteId: deletedPeer.id, targetNoteId: current.id, targetTitle: current.title, contextSnippet: "Deleted backlink"),
            NoteLink(sourceNoteId: lockedPeer.id, targetNoteId: current.id, targetTitle: current.title, contextSnippet: "Locked backlink"),
            NoteLink(sourceNoteId: missingPeerId, targetNoteId: current.id, targetTitle: current.title, contextSnippet: "Ghost backlink")
        ]

        let visibleOut = NoteInspectorView.filterVisibleOutgoingLinks(outgoing, notesById: notesById)
        XCTAssertEqual(visibleOut.map(\.targetNoteId), [activePeer.id], "Deleted, locked, and absent outgoing targets must be excluded")

        let visibleBack = NoteInspectorView.filterVisibleBacklinks(backlinks, notesById: notesById)
        XCTAssertEqual(visibleBack.map(\.sourceNoteId), [activePeer.id], "Deleted, locked, and absent backlink sources must be excluded")
    }

    func testRadialAndMindmapReheatReenergizesAndConvergesCleanly() {
        let (folders, notes, links) = makeFixtureSet()
        let size = CGSize(width: 900, height: 600)

        // 1. Radial layout reheat
        var radialGraph = KnowledgeGraph.build(notes: notes, folders: folders, links: links)
        var radial = RadialLocalGraphLayout(bounds: size)
        radial.prepare(graph: &radialGraph, centerNoteId: makeUUID(1), in: size)
        let settledRadialEnergy = radial.step(graph: &radialGraph, iterations: 60)
        XCTAssertTrue(radial.isSettled(energy: settledRadialEnergy))

        radial.reheat(alpha: 0.95)
        XCTAssertGreaterThanOrEqual(radial.alpha, 0.94)
        let reheatedRadialEnergy = radial.step(graph: &radialGraph, iterations: 1)
        XCTAssertTrue(reheatedRadialEnergy.isFinite)
        XCTAssertFalse(radial.isSettled(energy: reheatedRadialEnergy), "Reheat must inject real kinetic energy")
        XCTAssertGreaterThan(reheatedRadialEnergy, settledRadialEnergy)

        let reconvergedRadialEnergy = radial.step(graph: &radialGraph, iterations: 60)
        XCTAssertTrue(radial.isSettled(energy: reconvergedRadialEnergy))
        XCTAssertTrue(radialGraph.nodes.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite })

        // 2. Mindmap layout reheat
        var mindmapGraph = KnowledgeGraph.build(notes: notes, folders: folders, links: links)
        var mindmap = MindmapPreviewLayout(bounds: size)
        mindmap.prepare(graph: &mindmapGraph, centerNoteId: makeUUID(1), in: size)
        let settledMindmapEnergy = mindmap.step(graph: &mindmapGraph, iterations: 60)
        XCTAssertTrue(mindmap.isSettled(energy: settledMindmapEnergy))

        mindmap.reheat(alpha: 0.95)
        XCTAssertGreaterThanOrEqual(mindmap.alpha, 0.94)
        let reheatedMindmapEnergy = mindmap.step(graph: &mindmapGraph, iterations: 1)
        XCTAssertTrue(reheatedMindmapEnergy.isFinite)
        XCTAssertFalse(mindmap.isSettled(energy: reheatedMindmapEnergy), "Reheat must inject real kinetic energy")
        XCTAssertGreaterThan(reheatedMindmapEnergy, settledMindmapEnergy)

        let reconvergedMindmapEnergy = mindmap.step(graph: &mindmapGraph, iterations: 60)
        XCTAssertTrue(mindmap.isSettled(energy: reconvergedMindmapEnergy))
        XCTAssertTrue(mindmapGraph.nodes.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite })
    }

    // MARK: - 8. Draw.io Flow Diagram Layout (LR & TB), Orthogonal Router & Privacy Redaction

    func testDiagramFlowLayoutLeftToRightAndTopToBottomProduceOrderedNonOverlappingCards() throws {
        let folder = Folder(id: makeUUID(600), name: "Architecture", colorHex: "#007AFF")
        let n1 = Note(id: makeUUID(1), folderId: folder.id, title: "Stage 1", plainText: "Root spec", wordCount: 20)
        let n2 = Note(id: makeUUID(2), folderId: folder.id, title: "Stage 2A", plainText: "Branch A", wordCount: 30)
        let n3 = Note(id: makeUUID(3), folderId: folder.id, title: "Stage 2B", plainText: "Branch B", wordCount: 40)
        let n4 = Note(id: makeUUID(4), folderId: folder.id, title: "Stage 3", plainText: "Merge node", wordCount: 50)
        let links = [
            NoteLink(sourceNoteId: n1.id, targetNoteId: n2.id, targetTitle: "Stage 2A", contextSnippet: "spec -> A"),
            NoteLink(sourceNoteId: n1.id, targetNoteId: n3.id, targetTitle: "Stage 2B", contextSnippet: "spec -> B"),
            NoteLink(sourceNoteId: n2.id, targetNoteId: n4.id, targetTitle: "Stage 3", contextSnippet: "A -> merge"),
            NoteLink(sourceNoteId: n3.id, targetNoteId: n4.id, targetTitle: "Stage 3", contextSnippet: "B -> merge")
        ]

        // 1. Left-to-Right (LR)
        var lrGraph = KnowledgeGraph.build(notes: [n1, n2, n3, n4], folders: [folder], links: links)
        var lrLayout = DiagramFlowLayout(direction: .leftToRight, bounds: CGSize(width: 1200, height: 800))
        lrLayout.prepare(graph: &lrGraph, centerNoteId: n1.id, in: CGSize(width: 1200, height: 800))
        _ = lrLayout.step(graph: &lrGraph, iterations: 1)

        let lr1 = try XCTUnwrap(lrGraph.node(for: n1.id))
        let lr2 = try XCTUnwrap(lrGraph.node(for: n2.id))
        let lr3 = try XCTUnwrap(lrGraph.node(for: n3.id))
        let lr4 = try XCTUnwrap(lrGraph.node(for: n4.id))

        XCTAssertLessThan(lr1.position.x, lr2.position.x)
        XCTAssertLessThan(lr2.position.x, lr4.position.x)
        XCTAssertEqual(lr2.position.x, lr3.position.x, accuracy: 0.01)
        XCTAssertEqual(lr1.layerIndex, 0)
        XCTAssertEqual(lr2.layerIndex, 1)
        XCTAssertEqual(lr4.layerIndex, 2)
        XCTAssertTrue(lrGraph.nodes.allSatisfy { $0.nodeCode.hasPrefix("N") })
        assertNoCardOverlap(nodes: lrGraph.nodes, cardSize: DiagramCardMetrics.full.cardSize)

        // 2. Top-to-Bottom (TB)
        var tbGraph = KnowledgeGraph.build(notes: [n1, n2, n3, n4], folders: [folder], links: links)
        var tbLayout = DiagramFlowLayout(direction: .topToBottom, bounds: CGSize(width: 1200, height: 800))
        tbLayout.prepare(graph: &tbGraph, centerNoteId: n1.id, in: CGSize(width: 1200, height: 800))
        _ = tbLayout.step(graph: &tbGraph, iterations: 1)

        let tb1 = try XCTUnwrap(tbGraph.node(for: n1.id))
        let tb2 = try XCTUnwrap(tbGraph.node(for: n2.id))
        let tb3 = try XCTUnwrap(tbGraph.node(for: n3.id))
        let tb4 = try XCTUnwrap(tbGraph.node(for: n4.id))

        XCTAssertLessThan(tb1.position.y, tb2.position.y)
        XCTAssertLessThan(tb2.position.y, tb4.position.y)
        XCTAssertEqual(tb2.position.y, tb3.position.y, accuracy: 0.01)
        assertNoCardOverlap(nodes: tbGraph.nodes, cardSize: DiagramCardMetrics.full.cardSize)
    }

    func testDiagramFlowLayoutHandlesCyclesAndOrphansAndRoutesOrthogonalEdges() {
        let folderA = Folder(id: makeUUID(610), name: "Alpha", colorHex: "#34C759")
        let folderB = Folder(id: makeUUID(611), name: "Beta", colorHex: "#AF52DE")
        let notes = (1...9).map { i in
            Note(
                id: makeUUID(i),
                folderId: i <= 5 ? folderA.id : folderB.id,
                title: "Note \(i)",
                tags: i <= 3 ? ["core"] : []
            )
        }
        // Cycle: 1 -> 2 -> 3 -> 1, plus 6 isolated orphans (4..9)
        let links = [
            NoteLink(sourceNoteId: makeUUID(1), targetNoteId: makeUUID(2), targetTitle: "Note 2", contextSnippet: "audit"),
            NoteLink(sourceNoteId: makeUUID(2), targetNoteId: makeUUID(3), targetTitle: "Note 3", contextSnippet: "sec"),
            NoteLink(sourceNoteId: makeUUID(3), targetNoteId: makeUUID(1), targetTitle: "Note 1", contextSnippet: "loop")
        ]

        for direction in DiagramFlowDirection.allCases {
            var graph = KnowledgeGraph.build(
                notes: notes,
                folders: [folderA, folderB],
                links: links,
                includeSharedTagEdges: true
            )
            var layout = DiagramFlowLayout(direction: direction, bounds: CGSize(width: 1200, height: 800))
            layout.prepare(graph: &graph, centerNoteId: makeUUID(1), in: CGSize(width: 1200, height: 800))
            _ = layout.step(graph: &graph, iterations: 1)

            XCTAssertFalse(layout.backEdgeIds.isEmpty, "Cycle back-edge must be detected")
            assertNoCardOverlap(nodes: graph.nodes, cardSize: DiagramCardMetrics.full.cardSize)

            let routed = DiagramEdgeRouter.routeEdges(
                graph: graph,
                direction: direction,
                cardSize: DiagramCardMetrics.full.cardSize,
                backEdgeIds: layout.backEdgeIds
            )
            XCTAssertEqual(routed.count, graph.edges.count)
            for item in routed {
                XCTAssertGreaterThanOrEqual(item.waypoints.count, 2)
                for idx in 1..<item.waypoints.count {
                    let prev = item.waypoints[idx - 1]
                    let curr = item.waypoints[idx]
                    let isHorizontal = abs(prev.y - curr.y) < 0.01
                    let isVertical = abs(prev.x - curr.x) < 0.01
                    XCTAssertTrue(isHorizontal || isVertical, "Every routed segment must be strictly orthogonal")
                }
                let cgPath = DiagramEdgeRouter.roundedOrthogonalPath(points: item.waypoints, cornerRadius: 10)
                XCTAssertFalse(cgPath.isEmpty)
            }
        }
    }

    func testDiagramNodePrivacyRedactsLockedNoteMetadataAndSnapsGrid() throws {
        let folder = Folder(id: makeUUID(620), name: "Private")
        let secretDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .checklist, runs: [TextRun(text: "Top secret passcode")], isChecked: false)
            ])
        ])
        let locked = Note(
            id: makeUUID(1),
            folderId: folder.id,
            title: "Secret Vault",
            snippet: "Top secret passcode",
            document: secretDoc,
            plainText: "Top secret passcode",
            isLocked: true,
            tags: ["secret"],
            hasChecklist: true,
            wordCount: 42
        )
        let graph = KnowledgeGraph.build(notes: [locked], folders: [folder], links: [])
        let node = try XCTUnwrap(graph.node(for: locked.id))
        XCTAssertEqual(node.snippet, "")
        XCTAssertEqual(node.tags, [])
        XCTAssertEqual(node.wordCount, 0)
        XCTAssertEqual(node.checklistTotal, 0)
        XCTAssertEqual(node.checklistCompleted, 0)

        let snapped = DiagramFlowLayout.snapPoint(CGPoint(x: 23.4, y: -39.8), step: 16)
        XCTAssertEqual(snapped.x, 16, accuracy: 1e-6)
        XCTAssertEqual(snapped.y, -32, accuracy: 1e-6)
    }

    @MainActor
    func testControllerPendingRightClickSpawnPlacesNewNodeAtSnappedPointWithoutMovingExistingCards() throws {
        let folder = Folder(id: makeUUID(630), name: "Canvas", colorHex: "#E5A900")
        let n1 = Note(id: makeUUID(1), folderId: folder.id, title: "Hello")
        let n2 = Note(id: makeUUID(2), folderId: folder.id, title: "That")

        let controller = KnowledgeGraphController(isMiniMode: false)
        controller.updateCanvasSize(CGSize(width: 1000, height: 680))
        controller.rebuild(
            notes: [n1, n2],
            folders: [folder],
            links: [],
            selectedNoteId: n1.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowLeftToRight
        )

        let beforePos1 = try XCTUnwrap(controller.graph.node(for: n1.id)?.position)
        let beforePos2 = try XCTUnwrap(controller.graph.node(for: n2.id)?.position)

        // Simulate canvas right-click -> New Node at world point (713, 295)
        let newNote = Note(id: makeUUID(3), folderId: folder.id, title: "")
        controller.registerPendingSpawnPosition(CGPoint(x: 713, y: 295), for: newNote.id, pinExistingNodes: true)
        controller.rebuild(
            notes: [n1, n2, newNote],
            folders: [folder],
            links: [],
            selectedNoteId: newNote.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowLeftToRight,
            preservePositions: true,
            fitCamera: false
        )

        let placedNew = try XCTUnwrap(controller.graph.node(for: newNote.id))
        let afterPos1 = try XCTUnwrap(controller.graph.node(for: n1.id)?.position)
        let afterPos2 = try XCTUnwrap(controller.graph.node(for: n2.id)?.position)

        // Grid step is 16: round(713/16)*16 = 720, round(295/16)*16 = 288
        XCTAssertEqual(placedNew.position.x, 720, accuracy: 0.01)
        XCTAssertEqual(placedNew.position.y, 288, accuracy: 0.01)
        XCTAssertTrue(placedNew.isFixed)
        XCTAssertEqual(afterPos1.x, beforePos1.x, accuracy: 0.01, "Existing cards must stay stationary when right-click spawning a new node")
        XCTAssertEqual(afterPos1.y, beforePos1.y, accuracy: 0.01)
        XCTAssertEqual(afterPos2.x, beforePos2.x, accuracy: 0.01)
        XCTAssertEqual(afterPos2.y, beforePos2.y, accuracy: 0.01)

        // Connecting the new node routes an edge cleanly while keeping card positions stable
        let newLink = NoteLink(sourceNoteId: n1.id, targetNoteId: newNote.id, targetTitle: "Untitled Note")
        controller.rebuild(
            notes: [n1, n2, newNote],
            folders: [folder],
            links: [newLink],
            selectedNoteId: newNote.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowLeftToRight,
            preservePositions: true,
            fitCamera: false
        )
        XCTAssertEqual(controller.routedEdges.count, 1)
        XCTAssertEqual(controller.graph.node(for: newNote.id)?.position.x ?? 0, 720, accuracy: 0.01)

        // Auto Layout clears pins and aligns all cards cleanly
        controller.resetAndReheat(centerNoteId: n1.id)
        XCTAssertTrue(controller.graph.nodes.allSatisfy { !$0.isFixed })
    }

    @MainActor
    func testControllerClearSelectionAndResetZoomTo100() {
        let controller = KnowledgeGraphController(isMiniMode: false)
        controller.updateCanvasSize(CGSize(width: 960, height: 640))
        controller.focusedNodeId = makeUUID(1)
        controller.hoveredNodeId = makeUUID(2)
        controller.draggingNodeId = makeUUID(3)

        controller.clearSelection()
        XCTAssertNil(controller.focusedNodeId)
        XCTAssertNil(controller.hoveredNodeId)
        XCTAssertNil(controller.draggingNodeId)

        controller.viewport.zoomScale = 1.65
        controller.resetZoomTo100()
        XCTAssertEqual(controller.viewport.zoomScale, 1.0, accuracy: 1e-4)
    }

    private func assertNoCardOverlap(nodes: [GraphNode], cardSize: CGSize) {
        let halfW = cardSize.width * 0.5
        let halfH = cardSize.height * 0.5
        for i in 0..<nodes.count {
            XCTAssertTrue(nodes[i].position.x.isFinite && nodes[i].position.y.isFinite)
            let rectA = CGRect(
                x: nodes[i].position.x - halfW + 1,
                y: nodes[i].position.y - halfH + 1,
                width: cardSize.width - 2,
                height: cardSize.height - 2
            )
            for j in (i + 1)..<nodes.count {
                let rectB = CGRect(
                    x: nodes[j].position.x - halfW + 1,
                    y: nodes[j].position.y - halfH + 1,
                    width: cardSize.width - 2,
                    height: cardSize.height - 2
                )
                XCTAssertFalse(rectA.intersects(rectB), "Diagram cards \(nodes[i].title) and \(nodes[j].title) must not overlap")
            }
        }
    }
}
