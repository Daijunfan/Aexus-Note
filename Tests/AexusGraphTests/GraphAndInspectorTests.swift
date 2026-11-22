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
                if item.curveStyle == .orthogonal {
                    for idx in 1..<item.waypoints.count {
                        let prev = item.waypoints[idx - 1]
                        let curr = item.waypoints[idx]
                        let isHorizontal = abs(prev.y - curr.y) < 0.01
                        let isVertical = abs(prev.x - curr.x) < 0.01
                        XCTAssertTrue(isHorizontal || isVertical, "Every orthogonal routed segment must be strictly horizontal or vertical in \(direction)")
                    }
                }
                let cgPath: CGPath
                if item.curveStyle == .smoothBezier {
                    cgPath = DiagramEdgeRouter.smoothBezierPath(
                        from: item.sourcePort,
                        to: item.targetPort,
                        sourceSide: item.sourceSide,
                        targetSide: item.targetSide
                    )
                } else if item.curveStyle == .curlyBrace {
                    cgPath = DiagramEdgeRouter.curlyBracePath(from: item.sourcePort, to: item.targetPort)
                } else {
                    cgPath = DiagramEdgeRouter.roundedOrthogonalPath(points: item.waypoints, cornerRadius: 10)
                }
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
        controller.snapToGrid = true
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

    // MARK: - 9. Xmind Structures, Drag-Drop Reparenting, Father→Son Reversal & Branch Folding Tests

    func testAllSevenXmindStructuresProduceNonOverlappingCardsAndExpectedGeometry() throws {
        let folder = Folder(id: makeUUID(700), name: "Xmind", colorHex: "#007AFF")
        let root = Note(id: makeUUID(1), folderId: folder.id, title: "Central Topic")
        let b1 = Note(id: makeUUID(2), folderId: folder.id, title: "Branch 1")
        let b2 = Note(id: makeUUID(3), folderId: folder.id, title: "Branch 2")
        let b3 = Note(id: makeUUID(4), folderId: folder.id, title: "Branch 3")
        let b4 = Note(id: makeUUID(5), folderId: folder.id, title: "Branch 4")
        let sub1 = Note(id: makeUUID(6), folderId: folder.id, title: "Subtopic 1A")
        let sub2 = Note(id: makeUUID(7), folderId: folder.id, title: "Subtopic 2A")
        let orphan = Note(id: makeUUID(8), folderId: folder.id, title: "Floating Idea")

        let links = [
            NoteLink(sourceNoteId: root.id, targetNoteId: b1.id, targetTitle: b1.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b2.id, targetTitle: b2.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b3.id, targetTitle: b3.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b4.id, targetTitle: b4.title),
            NoteLink(sourceNoteId: b1.id, targetNoteId: sub1.id, targetTitle: sub1.title),
            NoteLink(sourceNoteId: b2.id, targetNoteId: sub2.id, targetTitle: sub2.title)
        ]
        let allNotes = [root, b1, b2, b3, b4, sub1, sub2, orphan]

        XCTAssertEqual(DiagramFlowDirection.allCases.count, 10)

        for structure in DiagramFlowDirection.allCases {
            var graph = KnowledgeGraph.build(notes: allNotes, folders: [folder], links: links)
            var layout = DiagramFlowLayout(direction: structure, bounds: CGSize(width: 1400, height: 900))
            layout.prepare(graph: &graph, centerNoteId: root.id, in: CGSize(width: 1400, height: 900))
            _ = layout.step(graph: &graph, iterations: 1)

            assertNoCardOverlap(nodes: graph.nodes, cardSize: DiagramCardMetrics.full.cardSize)

            // Verify deterministic rainbow branch color inheritance: sub1 inherits b1's color, sub2 inherits b2's color!
            let b1Node = try XCTUnwrap(graph.node(for: b1.id))
            let sub1Node = try XCTUnwrap(graph.node(for: sub1.id))
            let b2Node = try XCTUnwrap(graph.node(for: b2.id))
            let sub2Node = try XCTUnwrap(graph.node(for: sub2.id))
            XCTAssertEqual(sub1Node.branchColorIndex, b1Node.branchColorIndex)
            XCTAssertEqual(sub2Node.branchColorIndex, b2Node.branchColorIndex)
            XCTAssertNotEqual(b1Node.branchColorIndex, b2Node.branchColorIndex)

            let routed = DiagramEdgeRouter.routeEdges(
                graph: graph,
                direction: structure,
                cardSize: DiagramCardMetrics.full.cardSize,
                backEdgeIds: layout.backEdgeIds
            )
            XCTAssertEqual(routed.count, 6)

            switch structure {
            case .mindMap:
                // Balanced Mind Map must place children on BOTH left (-1) and right (+1) of central root
                let leftBranches = graph.nodes.filter { $0.branchSide < 0 && [b1.id, b2.id, b3.id, b4.id].contains($0.id) }
                let rightBranches = graph.nodes.filter { $0.branchSide > 0 && [b1.id, b2.id, b3.id, b4.id].contains($0.id) }
                XCTAssertFalse(leftBranches.isEmpty, "Mind Map must balance branches onto the left side")
                XCTAssertFalse(rightBranches.isEmpty, "Mind Map must balance branches onto the right side")
                XCTAssertTrue(routed.allSatisfy { $0.curveStyle == .smoothBezier })
                for item in routed {
                    let tapered = DiagramEdgeRouter.taperedBezierPolygonPath(
                        from: item.sourcePort,
                        to: item.targetPort,
                        sourceSide: item.sourceSide,
                        targetSide: item.targetSide,
                        startWidth: 6.5,
                        endWidth: 2.0
                    )
                    XCTAssertFalse(tapered.isEmpty)
                }

            case .rightToLeft:
                let rNode = try XCTUnwrap(graph.node(for: root.id))
                let childNode = try XCTUnwrap(graph.node(for: b1.id))
                XCTAssertGreaterThan(rNode.position.x, childNode.position.x, "Right-to-Left flow must place children to the left of root")

            case .bottomToTop:
                let rNode = try XCTUnwrap(graph.node(for: root.id))
                let childNode = try XCTUnwrap(graph.node(for: b1.id))
                XCTAssertGreaterThan(rNode.position.y, childNode.position.y, "Bottom-to-Top Org Chart must place children above root")

            case .braceMap:
                XCTAssertTrue(routed.allSatisfy { $0.curveStyle == .curlyBrace })
                for item in routed {
                    XCTAssertFalse(DiagramEdgeRouter.curlyBracePath(from: item.sourcePort, to: item.targetPort).isEmpty)
                }

            case .treeChart:
                let rNode = try XCTUnwrap(graph.node(for: root.id))
                let childNode = try XCTUnwrap(graph.node(for: b1.id))
                let grandChild = try XCTUnwrap(graph.node(for: sub1.id))
                XCTAssertLessThan(rNode.position.x, childNode.position.x)
                XCTAssertLessThan(childNode.position.x, grandChild.position.x)
                XCTAssertLessThan(rNode.position.y, childNode.position.y)
                XCTAssertLessThan(childNode.position.y, grandChild.position.y)

            case .fishbone:
                XCTAssertEqual(layout.structuralGuide?.kind, .fishboneSpine)
                let head = try XCTUnwrap(graph.node(for: root.id))
                let topRibs = graph.nodes.filter { $0.branchSide < 0 }
                let bottomRibs = graph.nodes.filter { $0.branchSide > 0 }
                XCTAssertFalse(topRibs.isEmpty)
                XCTAssertFalse(bottomRibs.isEmpty)
                XCTAssertTrue(topRibs.allSatisfy { $0.position.x < head.position.x })

            case .timeline:
                XCTAssertEqual(layout.structuralGuide?.kind, .timelineRail)
                XCTAssertGreaterThanOrEqual(layout.structuralGuide?.anchorPoints.count ?? 0, 5)

            case .matrix:
                let rNode = try XCTUnwrap(graph.node(for: root.id))
                let childNode = try XCTUnwrap(graph.node(for: b1.id))
                XCTAssertLessThan(rNode.position.y, childNode.position.y)

            case .leftToRight, .topToBottom:
                break
            }
        }
    }

    @MainActor
    func testXmindColorThemesStylePersistenceAndSmoothSpringTransitionConvergence() async throws {
        XCTAssertEqual(XmindColorTheme.allCases.count, 10)
        for theme in XmindColorTheme.allCases {
            XCTAssertGreaterThanOrEqual(theme.branchPaletteHexes.count, 6)
            let palette = DiagramCanvasPalette.from(theme: theme)
            XCTAssertEqual(palette.isDark, theme.isDark)
        }

        // Verify per-node custom color & marker persistence in isolated UserDefaults suite
        let suiteName = "com.aexus.tests.xmindStyle.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let noteId = makeUUID(50)
        let store1 = XmindNodeStyleStore(defaults: defaults)
        store1.setCustomColor("#EC4899", for: noteId)
        store1.setMarker(.star, for: noteId)

        let store2 = XmindNodeStyleStore(defaults: defaults)
        XCTAssertEqual(store2.customColorByNodeId[noteId], "#EC4899")
        XCTAssertEqual(store2.markerByNodeId[noteId], .star)

        // Verify 120Hz smooth layout morph transitions cleanly from Mind Map -> Fishbone and settles accurately
        let folder = Folder(id: makeUUID(750), name: "Anim")
        let n1 = Note(id: makeUUID(1), folderId: folder.id, title: "Root")
        let n2 = Note(id: makeUUID(2), folderId: folder.id, title: "Child A")
        let n3 = Note(id: makeUUID(3), folderId: folder.id, title: "Child B")
        let links = [
            NoteLink(sourceNoteId: n1.id, targetNoteId: n2.id, targetTitle: "Child A"),
            NoteLink(sourceNoteId: n1.id, targetNoteId: n3.id, targetTitle: "Child B")
        ]

        let controller = KnowledgeGraphController(isMiniMode: false)
        controller.nodeVisualStyle = .topic
        controller.updateCanvasSize(CGSize(width: 1200, height: 800))
        controller.rebuild(
            notes: [n1, n2, n3],
            folders: [folder],
            links: links,
            selectedNoteId: n1.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowMindMap,
            preservePositions: false,
            fitCamera: true,
            animateTransition: false
        )
        let mindMapPos = try XCTUnwrap(controller.graph.node(for: n2.id)?.position)

        // Trigger smooth animated morph to Fishbone
        controller.rebuild(
            notes: [n1, n2, n3],
            folders: [folder],
            links: links,
            selectedNoteId: n1.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowFishbone,
            preservePositions: false,
            fitCamera: true,
            animateTransition: true
        )
        // Wait for 0.42s spring morph to settle cleanly
        try await Task.sleep(nanoseconds: 560_000_000)
        let fishbonePos = try XCTUnwrap(controller.graph.node(for: n2.id)?.position)
        XCTAssertTrue(fishbonePos.x.isFinite && fishbonePos.y.isFinite)
        XCTAssertGreaterThan(hypot(fishbonePos.x - mindMapPos.x, fishbonePos.y - mindMapPos.y), 10.0)
        XCTAssertEqual(controller.routedEdges.count, 2)
        controller.stopSimulation()
    }

    @MainActor
    func testInCanvasFloatingNotePreviewMetricsLeaveGenerousSurroundingAirOnAllCanvasSizes() {
        let sizes: [CGSize] = [
            CGSize(width: 640, height: 480),
            CGSize(width: 1000, height: 760),
            CGSize(width: 1440, height: 920)
        ]
        for canvas in sizes {
            let card = XmindNotePreviewLayout.cardSize(for: canvas)
            let horizontalAirPerSide = (canvas.width - card.width) * 0.5
            let verticalAirPerSide = (canvas.height - card.height) * 0.5
            XCTAssertGreaterThanOrEqual(horizontalAirPerSide, 56.0, "Must preserve clickable surrounding air on left & right")
            XCTAssertGreaterThanOrEqual(verticalAirPerSide, 36.0, "Must preserve clickable surrounding air on top & bottom")
            XCTAssertLessThanOrEqual(card.width, 740.0)
            XCTAssertLessThanOrEqual(card.height, 760.0)
            XCTAssertGreaterThan(card.width, 280.0)
            XCTAssertGreaterThan(card.height, 240.0)
        }

        // Verify public KnowledgeGraphView initializer accepts custom in-canvas preview builder cleanly
        let (folders, notes, links) = makeFixtureSet()
        let view = KnowledgeGraphView(
            notes: notes,
            folders: folders,
            links: links,
            selectedNoteId: notes.first?.id,
            onSelectNote: { _ in },
            notePreviewBuilder: { _, _, _ in AnyView(EmptyView()) },
            onDismissNotePreview: {}
        )
        XCTAssertNotNil(view.notePreviewBuilder)
        XCTAssertNotNil(view.onDismissNotePreview)
    }

    func testXmindDragOntoNodeReparentingAndFatherOntoSonReversal() {
        let folder = Folder(id: makeUUID(710), name: "Tree")
        let nG = Note(id: makeUUID(1), folderId: folder.id, title: "Grandfather")
        let nF = Note(id: makeUUID(2), folderId: folder.id, title: "Father")
        let nS = Note(id: makeUUID(3), folderId: folder.id, title: "Son")
        let nD = Note(id: makeUUID(4), folderId: folder.id, title: "Daughter")
        let nX = Note(id: makeUUID(5), folderId: folder.id, title: "Unlinked")

        // Graph: G -> F -> S, F -> D, X (unlinked)
        let graph = KnowledgeGraph.build(
            notes: [nG, nF, nS, nD, nX],
            folders: [folder],
            links: [
                NoteLink(sourceNoteId: nG.id, targetNoteId: nF.id, targetTitle: "Father"),
                NoteLink(sourceNoteId: nF.id, targetNoteId: nS.id, targetTitle: "Son"),
                NoteLink(sourceNoteId: nF.id, targetNoteId: nD.id, targetTitle: "Daughter")
            ]
        )

        // 1. Drag unlinked node X onto S -> S points to X (S -> X)
        let attachPlan = DiagramReparentEngine.planReparent(draggedId: nX.id, targetId: nS.id, graph: graph)
        XCTAssertFalse(attachPlan.isReversal)
        XCTAssertEqual(attachPlan.edgesToDisconnect, [])
        XCTAssertEqual(attachPlan.edgesToConnect, [DiagramEdgePair(sourceId: nS.id, targetId: nX.id)])

        // 2. Drag child D onto sibling S -> detaches F -> D and connects S -> D
        let reparentPlan = DiagramReparentEngine.planReparent(draggedId: nD.id, targetId: nS.id, graph: graph)
        XCTAssertFalse(reparentPlan.isReversal)
        XCTAssertEqual(reparentPlan.edgesToDisconnect, [DiagramEdgePair(sourceId: nF.id, targetId: nD.id)])
        XCTAssertEqual(reparentPlan.edgesToConnect, [DiagramEdgePair(sourceId: nS.id, targetId: nD.id)])

        // 3. Drag child S onto its OWN current parent F -> No-Op
        let noopPlan = DiagramReparentEngine.planReparent(draggedId: nS.id, targetId: nF.id, graph: graph)
        XCTAssertTrue(noopPlan.isNoOp)

        // 4. Drag FATHER (F) onto SON (S) with Grandfather (G -> F -> S):
        //    Reverses cleanly to G -> S -> F (disconnects F->S and G->F, connects G->S and S->F; keeps F->D!)
        let fatherOntoSon = DiagramReparentEngine.planReparent(draggedId: nF.id, targetId: nS.id, graph: graph)
        XCTAssertTrue(fatherOntoSon.isReversal)
        XCTAssertEqual(
            Set(fatherOntoSon.edgesToDisconnect),
            Set([DiagramEdgePair(sourceId: nF.id, targetId: nS.id), DiagramEdgePair(sourceId: nG.id, targetId: nF.id)])
        )
        XCTAssertEqual(
            Set(fatherOntoSon.edgesToConnect),
            Set([DiagramEdgePair(sourceId: nG.id, targetId: nS.id), DiagramEdgePair(sourceId: nS.id, targetId: nF.id)])
        )

        // 5. Drag GRANDFATHER (G) onto GRANDSON (S) in G -> F -> S:
        //    Reverses cleanly without cycle: disconnects F->S, connects S->G (forming S -> G -> F -> D)
        let grandOntoGrandson = DiagramReparentEngine.planReparent(draggedId: nG.id, targetId: nS.id, graph: graph)
        XCTAssertTrue(grandOntoGrandson.isReversal)
        XCTAssertEqual(grandOntoGrandson.edgesToDisconnect, [DiagramEdgePair(sourceId: nF.id, targetId: nS.id)])
        XCTAssertEqual(grandOntoGrandson.edgesToConnect, [DiagramEdgePair(sourceId: nS.id, targetId: nG.id)])

        // 6. Direct 2-node Father -> Son reversal without grandparent
        let simpleGraph = KnowledgeGraph.build(
            notes: [nF, nS],
            folders: [folder],
            links: [NoteLink(sourceNoteId: nF.id, targetNoteId: nS.id, targetTitle: "Son")]
        )
        let simpleReverse = DiagramReparentEngine.planReparent(draggedId: nF.id, targetId: nS.id, graph: simpleGraph)
        XCTAssertTrue(simpleReverse.isReversal)
        XCTAssertEqual(simpleReverse.edgesToDisconnect, [DiagramEdgePair(sourceId: nF.id, targetId: nS.id)])
        XCTAssertEqual(simpleReverse.edgesToConnect, [DiagramEdgePair(sourceId: nS.id, targetId: nF.id)])

        // 7. 1-click edge reverse helper
        let edgeFlip = DiagramReparentEngine.planReverseEdge(sourceId: nF.id, targetId: nS.id, graph: simpleGraph)
        XCTAssertEqual(edgeFlip.edgesToDisconnect, [DiagramEdgePair(sourceId: nF.id, targetId: nS.id)])
        XCTAssertEqual(edgeFlip.edgesToConnect, [DiagramEdgePair(sourceId: nS.id, targetId: nF.id)])
    }

    @MainActor
    func testXmindBranchCollapseExpandAndSpatialArrowNavigation() {
        let folder = Folder(id: makeUUID(720), name: "Mind")
        let nRoot = Note(id: makeUUID(1), folderId: folder.id, title: "Root")
        let nA = Note(id: makeUUID(2), folderId: folder.id, title: "Branch A")
        let nA1 = Note(id: makeUUID(3), folderId: folder.id, title: "Leaf A1")
        let nA2 = Note(id: makeUUID(4), folderId: folder.id, title: "Leaf A2")
        let nB = Note(id: makeUUID(5), folderId: folder.id, title: "Branch B")
        let links = [
            NoteLink(sourceNoteId: nRoot.id, targetNoteId: nA.id, targetTitle: "Branch A"),
            NoteLink(sourceNoteId: nA.id, targetNoteId: nA1.id, targetTitle: "Leaf A1"),
            NoteLink(sourceNoteId: nA.id, targetNoteId: nA2.id, targetTitle: "Leaf A2"),
            NoteLink(sourceNoteId: nRoot.id, targetNoteId: nB.id, targetTitle: "Branch B")
        ]

        let controller = KnowledgeGraphController(isMiniMode: false)
        controller.updateCanvasSize(CGSize(width: 1200, height: 800))
        controller.rebuild(
            notes: [nRoot, nA, nA1, nA2, nB],
            folders: [folder],
            links: links,
            selectedNoteId: nRoot.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowLeftToRight
        )
        XCTAssertEqual(controller.graph.nodes.count, 5)
        XCTAssertTrue(controller.hasExplicitChildren(nA.id))
        XCTAssertEqual(controller.firstExplicitParentId(of: nA1.id), nA.id)

        // Spatial navigation: moving Right from Root finds a child in layer 1
        let rightTarget = controller.nearestNode(from: nRoot.id, direction: CGVector(dx: 1, dy: 0))
        XCTAssertTrue(rightTarget == nA.id || rightTarget == nB.id)

        // Collapse Branch A -> hides A1 and A2, reports hidden count = 2
        controller.toggleCollapseBranch(nA.id)
        controller.rebuild(
            notes: [nRoot, nA, nA1, nA2, nB],
            folders: [folder],
            links: links,
            selectedNoteId: nRoot.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowLeftToRight
        )
        XCTAssertEqual(controller.graph.nodes.count, 3)
        XCTAssertNil(controller.graph.node(for: nA1.id))
        XCTAssertNil(controller.graph.node(for: nA2.id))
        XCTAssertEqual(controller.hiddenCountByParent[nA.id], 2)

        // Expand All -> restores all 5 nodes cleanly
        controller.expandAllBranches()
        controller.rebuild(
            notes: [nRoot, nA, nA1, nA2, nB],
            folders: [folder],
            links: links,
            selectedNoteId: nRoot.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowLeftToRight
        )
        XCTAssertEqual(controller.graph.nodes.count, 5)
        XCTAssertTrue(controller.hiddenCountByParent.isEmpty)
    }

    @MainActor
    func testMultiTargetFanOutOptionDragMultiParentCleanSnippetsAndZeroLagLiveDrag() throws {
        let folder = Folder(id: makeUUID(790), name: "Xmind2024", colorHex: "#2563EB")
        // 1. Clean snippet filtering: auto-generated "→ Child1 · Child2" flow-link lines must NEVER leak into topic pills!
        let rootNote = Note(
            id: makeUUID(1),
            folderId: folder.id,
            title: "Hello",
            snippet: "→ Child 1 · Child 2",
            plainText: "Hello\n→ Child 1  ·  Child 2"
        )
        let children = (2...6).map { i in
            Note(id: makeUUID(i), folderId: folder.id, title: "Branch \(i - 1)", plainText: "Branch \(i - 1)\nDetails \(i)")
        }
        let allNotes = [rootNote] + children
        // 1 parent pointing to 5 distinct targets simultaneously (A -> B, C, D, E, F)
        let fanOutLinks = children.map { child in
            NoteLink(sourceNoteId: rootNote.id, targetNoteId: child.id, targetTitle: child.title, contextSnippet: "→ \(child.title)")
        }

        let built = KnowledgeGraph.build(notes: allNotes, folders: [folder], links: fanOutLinks)
        let rootNode = try XCTUnwrap(built.node(for: rootNote.id))
        XCTAssertEqual(rootNode.outDegree, 5, "One node must cleanly point to 5 distinct target nodes")
        XCTAssertEqual(rootNode.snippet, "", "Auto-generated '→ ...' flow-link footer must be stripped from topic snippet")

        // Verify all 10 structures lay out 1->5 fan-out cleanly with zero overlap and zero '[→]' branch pill clutter
        for structure in DiagramFlowDirection.allCases {
            var g = built
            var layout = DiagramFlowLayout(direction: structure, bounds: CGSize(width: 1400, height: 900), metrics: .topic)
            layout.prepare(graph: &g, centerNoteId: rootNote.id, in: CGSize(width: 1400, height: 900))
            _ = layout.step(graph: &g, iterations: 1)

            assertNoDynamicCardOverlap(nodes: g.nodes, fallbackCardSize: DiagramCardMetrics.topic.cardSize)
            let routes = DiagramEdgeRouter.routeEdges(
                graph: g,
                direction: structure,
                cardSize: DiagramCardMetrics.topic.cardSize,
                backEdgeIds: layout.backEdgeIds
            )
            XCTAssertEqual(routes.count, 5, "All 5 outgoing targets must route cleanly in \(structure)")
            XCTAssertTrue(routes.allSatisfy { $0.labelText.isEmpty }, "Explicit mind-map branches must have zero '[→]' label clutter")
        }

        // 2. Option-drag multi-parent attachment: Child 3 already has parent Root; Option-drag onto Child 1 adds Child 1 -> Child 3 while preserving Root -> Child 3!
        let child1 = children[0]
        let child3 = children[2]
        let multiParentPlan = DiagramReparentEngine.planReparent(
            draggedId: child3.id,
            targetId: child1.id,
            graph: built,
            preserveExistingParents: true
        )
        XCTAssertFalse(multiParentPlan.isNoOp)
        XCTAssertFalse(multiParentPlan.isReversal)
        XCTAssertTrue(multiParentPlan.edgesToDisconnect.isEmpty, "Option-drag multi-parent link must preserve existing parents")
        XCTAssertEqual(multiParentPlan.edgesToConnect, [DiagramEdgePair(sourceId: child1.id, targetId: child3.id)])

        // Verify DAG with multi-parent (Root -> Child 3 AND Child 1 -> Child 3) routes BOTH as forward non-cycle Mind Map edges
        let multiParentGraph = KnowledgeGraph.build(
            notes: allNotes,
            folders: [folder],
            links: fanOutLinks + [NoteLink(sourceNoteId: child1.id, targetNoteId: child3.id, targetTitle: child3.title)]
        )
        var mpLayout = DiagramFlowLayout(direction: .mindMap, bounds: CGSize(width: 1400, height: 900), metrics: .topic)
        var mpPositioned = multiParentGraph
        mpLayout.prepare(graph: &mpPositioned, centerNoteId: rootNote.id, in: CGSize(width: 1400, height: 900))
        _ = mpLayout.step(graph: &mpPositioned, iterations: 1)
        XCTAssertTrue(mpLayout.backEdgeIds.isEmpty, "Multi-parent DAG edge must not be falsely flagged as a cycle back-edge")
        let mpRoutes = DiagramEdgeRouter.routeEdges(
            graph: mpPositioned,
            direction: .mindMap,
            cardSize: DiagramCardMetrics.topic.cardSize,
            backEdgeIds: mpLayout.backEdgeIds
        )
        XCTAssertEqual(mpRoutes.count, 6)

        // 3. Mind Map vertical-stack routing switches cleanly to top<->bottom instead of horizontal S-kink
        var verticalPair = KnowledgeGraph.build(
            notes: [rootNote, child1],
            folders: [folder],
            links: [NoteLink(sourceNoteId: rootNote.id, targetNoteId: child1.id, targetTitle: child1.title)]
        )
        verticalPair.nodes[0].position = CGPoint(x: 400, y: 460)
        verticalPair.nodes[1].position = CGPoint(x: 420, y: 260) // Stacked directly above root!
        let vRoutes = DiagramEdgeRouter.routeEdges(
            graph: verticalPair,
            direction: .mindMap,
            cardSize: DiagramCardMetrics.topic.cardSize,
            backEdgeIds: []
        )
        let vEdge = try XCTUnwrap(vRoutes.first)
        XCTAssertEqual(vEdge.sourceSide, .top, "Vertically stacked Mind Map cards must exit smoothly from top port")
        XCTAssertEqual(vEdge.targetSide, .bottom, "Vertically stacked Mind Map cards must enter smoothly at bottom port")

        // 4. Zero-lag live drag: snapToGrid defaults to false, AND even when snapToGrid == true live drag stays raw/unquantized and only snaps on drop!
        let controller = KnowledgeGraphController(isMiniMode: false)
        XCTAssertFalse(controller.snapToGrid, "Live dragging must default to silky unquantized movement")
        controller.nodeVisualStyle = .topic
        controller.updateCanvasSize(CGSize(width: 1200, height: 800))
        controller.rebuild(
            notes: [rootNote, child1],
            folders: [folder],
            links: [NoteLink(sourceNoteId: rootNote.id, targetNoteId: child1.id, targetTitle: child1.title)],
            selectedNoteId: rootNote.id,
            isLocalScope: false,
            localDepth: 1,
            includeSharedTagEdges: false,
            folderFilterId: nil,
            searchQuery: "",
            visualizationMode: .flowMindMap
        )

        controller.snapToGrid = true
        let startWorld = try XCTUnwrap(controller.graph.node(for: child1.id)?.position)
        controller.viewport.zoomScale = 1.0
        controller.beginDraggingNode(child1.id)
        // Small sub-grid movement (+5.25pt, +3.75pt): MUST track raw position with zero 16pt quantization during drag!
        controller.updateDraggingCard(child1.id, fromWorldStart: startWorld, screenTranslation: CGSize(width: 5.25, height: 3.75))
        let midDragPos = try XCTUnwrap(controller.graph.node(for: child1.id)?.position)
        XCTAssertEqual(midDragPos.x, startWorld.x + 5.25, accuracy: 0.01, "Live drag must NEVER quantize to 16pt staircase steps")
        XCTAssertEqual(midDragPos.y, startWorld.y + 3.75, accuracy: 0.01)

        // Dropping with snapToGrid == true snaps cleanly once on release
        controller.endDraggingNode(child1.id, keepPinned: true)
        let dropPos = try XCTUnwrap(controller.graph.node(for: child1.id)?.position)
        let expectedSnap = DiagramFlowLayout.snapPoint(midDragPos, step: DiagramCardMetrics.topic.gridSnapStep)
        XCTAssertEqual(dropPos.x, expectedSnap.x, accuracy: 0.01)
        XCTAssertEqual(dropPos.y, expectedSnap.y, accuracy: 0.01)
    }

    @MainActor
    func testXmindDynamicTopicSizingZeroOverlapAcrossMixedCJKAndLatinInAllTenStructures() throws {
        let folder = Folder(id: makeUUID(810), name: "XmindPro", colorHex: "#3B82F6")
        let root = Note(id: makeUUID(1), folderId: folder.id, title: "Aexus Xmind Pro 架构蓝图")
        let shortChild = Note(id: makeUUID(2), folderId: folder.id, title: "Hi")
        let longCJK = Note(id: makeUUID(3), folderId: folder.id, title: "1. 我会给你创造一个真正对标 Xmind 的专业级思维导图系统")
        let medEng = Note(id: makeUUID(4), folderId: folder.id, title: "120Hz ProMotion Dragging & Engine")
        let subA = Note(id: makeUUID(5), folderId: folder.id, title: "API")
        let subB = Note(id: makeUUID(6), folderId: folder.id, title: "动态测量中英文宽度与两行优雅换行")
        let floating = Note(id: makeUUID(7), folderId: folder.id, title: "灵感便签")
        let notes = [root, shortChild, longCJK, medEng, subA, subB, floating]
        let links = [
            NoteLink(sourceNoteId: root.id, targetNoteId: shortChild.id, targetTitle: shortChild.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: longCJK.id, targetTitle: longCJK.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: medEng.id, targetTitle: medEng.title),
            NoteLink(sourceNoteId: shortChild.id, targetNoteId: subA.id, targetTitle: subA.title),
            NoteLink(sourceNoteId: longCJK.id, targetNoteId: subB.id, targetTitle: subB.title)
        ]

        let shapes: [UUID: XmindTopicShape] = [
            shortChild.id: .capsule,
            medEng.id: .hexagon,
            subA.id: .diamond
        ]
        let markers: [UUID: XmindTopicMarker] = [
            root.id: .star,
            longCJK.id: .priority1,
            subB.id: .task75
        ]

        for structure in DiagramFlowDirection.allCases {
            var graph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
            var layout = DiagramFlowLayout(direction: structure, bounds: CGSize(width: 1500, height: 920), metrics: .topic)
            layout.shapesByNodeId = shapes
            layout.markersByNodeId = markers
            layout.prepare(graph: &graph, centerNoteId: root.id, in: CGSize(width: 1500, height: 920))
            _ = layout.step(graph: &graph, iterations: 1)

            // Verify dynamic sizing tightly hugs short titles and expands gracefully for long CJK titles
            let shortNode = try XCTUnwrap(graph.node(for: shortChild.id))
            let longNode = try XCTUnwrap(graph.node(for: longCJK.id))
            XCTAssertLessThan(shortNode.visualSize.width, 132, "Short title 'Hi' must hug tightly without huge blank box padding")
            XCTAssertGreaterThan(longNode.visualSize.width, 210, "Long CJK title must expand wide enough for crisp readability")
            XCTAssertGreaterThanOrEqual(longNode.visualSize.height, 48, "Long CJK title should allow comfortable 2-line height")

            // Assert strictly ZERO overlap across mixed dynamic node dimensions!
            assertNoDynamicCardOverlap(nodes: graph.nodes, fallbackCardSize: DiagramCardMetrics.topic.cardSize)

            // Assert routed edges dock cleanly to each node's exact dynamic rectangle
            let routes = DiagramEdgeRouter.routeEdges(
                graph: graph,
                direction: structure,
                cardSize: DiagramCardMetrics.topic.cardSize,
                backEdgeIds: layout.backEdgeIds
            )
            XCTAssertEqual(routes.count, 5)
            XCTAssertTrue(routes.allSatisfy { $0.sourcePort.x.isFinite && $0.targetPort.x.isFinite })
        }
    }

    @MainActor
    func testXmindBoundariesSummariesRelationshipsSiblingReorderUndoRedoAndExportFormats() throws {
        let suiteName = "com.aexus.tests.xmindPro.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let folder = Folder(id: makeUUID(820), name: "Strategy", colorHex: "#3B82F6")
        let root = Note(id: makeUUID(1), folderId: folder.id, title: "2026 产品战略规划")
        let b1 = Note(id: makeUUID(2), folderId: folder.id, title: "核心体验")
        let b2 = Note(id: makeUUID(3), folderId: folder.id, title: "视觉与主题")
        let b3 = Note(id: makeUUID(4), folderId: folder.id, title: "高效协作与导出")
        let b4 = Note(id: makeUUID(5), folderId: folder.id, title: "性能优化 120Hz")
        let s1 = Note(id: makeUUID(6), folderId: folder.id, title: "悬停加号极速扩展分支")
        let s2 = Note(id: makeUUID(7), folderId: folder.id, title: "Option 拖拽多父节点连线")
        let s3 = Note(id: makeUUID(8), folderId: folder.id, title: "PNG / PDF / SVG 矢量导出")
        let notes = [root, b1, b2, b3, b4, s1, s2, s3]
        let links = [
            NoteLink(sourceNoteId: root.id, targetNoteId: b1.id, targetTitle: b1.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b2.id, targetTitle: b2.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b3.id, targetTitle: b3.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b4.id, targetTitle: b4.title),
            NoteLink(sourceNoteId: b1.id, targetNoteId: s1.id, targetTitle: s1.title),
            NoteLink(sourceNoteId: b1.id, targetNoteId: s2.id, targetTitle: s2.title),
            NoteLink(sourceNoteId: b3.id, targetNoteId: s3.id, targetTitle: s3.title)
        ]

        // 1. StyleStore persistence for Shapes, 18 Markers, Boundaries, Summaries, Relationships & Sibling Order + Undo/Redo
        XCTAssertEqual(XmindTopicMarker.allCases.count, 18)
        XCTAssertEqual(XmindTopicShape.allCases.count, 6)
        XCTAssertEqual(XmindLineStyle.allCases.count, 5)

        let store = XmindNodeStyleStore(defaults: defaults)
        store.setShape(.capsule, for: b2.id)
        store.setShape(.hexagon, for: b4.id)
        store.setMarker(.priority1, for: b1.id)
        store.setMarker(.task75, for: b3.id)
        store.setCustomColor("#EC4899", for: b2.id)
        store.toggleBoundary(for: b1.id, defaultTitle: "Phase 1 核心", colorHex: "#3B82F6")
        store.toggleSummary(for: b1.id, defaultTitle: "交互里程碑", colorHex: "#8B5CF6")
        let rel = try XCTUnwrap(store.addRelationship(from: s2.id, to: b4.id, label: "驱动 120Hz", colorHex: "#F97316"))
        XCTAssertTrue(store.canUndo)

        // Undo & Redo round-trip verification
        store.undo()
        XCTAssertTrue(store.relationships.isEmpty, "Undo must cleanly revert last annotation mutation")
        XCTAssertTrue(store.canRedo)
        store.redo()
        XCTAssertEqual(store.relationships.count, 1)
        XCTAssertEqual(store.relationships.first?.id, rel.id)

        // Sibling reorder persistence
        XCTAssertTrue(store.reorderSibling(s2.id, among: [s1.id, s2.id], delta: -1))
        XCTAssertEqual(store.siblingOrderByNodeId[s2.id], 0)
        XCTAssertEqual(store.siblingOrderByNodeId[s1.id], 1)

        // Fresh store reload from UserDefaults must match 100%
        let reloaded = XmindNodeStyleStore(defaults: defaults)
        XCTAssertEqual(reloaded.shapeByNodeId[b2.id], .capsule)
        XCTAssertEqual(reloaded.markerByNodeId[b3.id], .task75)
        XCTAssertEqual(reloaded.boundaries.count, 1)
        XCTAssertEqual(reloaded.summaries.count, 1)
        XCTAssertEqual(reloaded.relationships.count, 1)
        XCTAssertEqual(reloaded.siblingOrderByNodeId[s2.id], 0)

        // 2. Layout with custom sibling order + Annotations geometry verification
        var graph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
        var layout = DiagramFlowLayout(direction: .mindMap, bounds: CGSize(width: 1400, height: 860), metrics: .topic)
        layout.siblingOrderByNodeId = reloaded.siblingOrderByNodeId
        layout.shapesByNodeId = reloaded.shapeByNodeId
        layout.markersByNodeId = reloaded.markerByNodeId
        layout.prepare(graph: &graph, centerNoteId: root.id, in: CGSize(width: 1400, height: 860))
        _ = layout.step(graph: &graph, iterations: 1)

        // Verify custom sibling reorder placed s2 ABOVE s1!
        let posS1 = try XCTUnwrap(graph.node(for: s1.id)?.position)
        let posS2 = try XCTUnwrap(graph.node(for: s2.id)?.position)
        XCTAssertLessThan(posS2.y, posS1.y, "Custom sibling order must place s2 above s1 in Mind Map")

        let routes = DiagramEdgeRouter.routeEdges(graph: graph, direction: .mindMap, cardSize: DiagramCardMetrics.topic.cardSize, backEdgeIds: layout.backEdgeIds)
        let boundaries = XmindAnnotationsEngine.resolveBoundaries(reloaded.boundaries, in: graph, fallbackCardSize: DiagramCardMetrics.topic.cardSize)
        let summaries = XmindAnnotationsEngine.resolveSummaries(reloaded.summaries, in: graph, fallbackCardSize: DiagramCardMetrics.topic.cardSize)
        let relationships = XmindAnnotationsEngine.resolveRelationships(reloaded.relationships, in: graph, fallbackCardSize: DiagramCardMetrics.topic.cardSize)

        XCTAssertEqual(boundaries.count, 1)
        XCTAssertEqual(boundaries[0].memberNodeIds, Set([b1.id, s1.id, s2.id]), "Boundary must enclose root topic + all visible descendants")
        XCTAssertTrue(boundaries[0].rect.contains(posS1))
        XCTAssertTrue(boundaries[0].rect.contains(posS2))

        XCTAssertEqual(summaries.count, 1)
        let braceCG = XmindAnnotationsEngine.summaryBracePath(start: summaries[0].braceStart, tip: summaries[0].braceTip, end: summaries[0].braceEnd)
        XCTAssertFalse(braceCG.isEmpty)

        XCTAssertEqual(relationships.count, 1)
        XCTAssertTrue(relationships[0].labelAnchor.x.isFinite && relationships[0].labelAnchor.y.isFinite)

        // 3. Headless High-DPI 2x PNG, Vector PDF, Pure Vector SVG & Markdown Outline Export
        let snapshot = XmindExportSnapshot(
            graph: graph,
            routedEdges: routes,
            structuralGuide: layout.structuralGuide,
            direction: .mindMap,
            theme: .rainbow,
            nodeVisualStyle: .topic,
            branchColorMode: .rainbow,
            lineStyle: .automatic,
            fallbackCardSize: DiagramCardMetrics.topic.cardSize,
            customColorByNodeId: reloaded.customColorByNodeId,
            markerByNodeId: reloaded.markerByNodeId,
            shapeByNodeId: reloaded.shapeByNodeId,
            boundaries: boundaries,
            summaries: summaries,
            relationships: relationships,
            showDotGrid: true
        )

        let pngData = try XCTUnwrap(XmindCanvasExporter.renderPNG(snapshot: snapshot, scale: 2.0))
        XCTAssertGreaterThan(pngData.count, 4096)
        XCTAssertEqual(Array(pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "PNG export must emit valid PNG signature")

        if let dumpDir = ProcessInfo.processInfo.environment["AEXUS_DUMP_XMIND_AUDIT_DIR"], !dumpDir.isEmpty {
            let dirURL = URL(fileURLWithPath: dumpDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try? pngData.write(to: dirURL.appendingPathComponent("audit_mindmap_light_rainbow.png"), options: .atomic)

            let darkSnap = XmindExportSnapshot(
                graph: graph,
                routedEdges: routes,
                structuralGuide: layout.structuralGuide,
                direction: .mindMap,
                theme: .midnightAurora,
                nodeVisualStyle: .topic,
                branchColorMode: .rainbow,
                lineStyle: .automatic,
                fallbackCardSize: DiagramCardMetrics.topic.cardSize,
                customColorByNodeId: reloaded.customColorByNodeId,
                markerByNodeId: reloaded.markerByNodeId,
                shapeByNodeId: reloaded.shapeByNodeId,
                boundaries: boundaries,
                summaries: summaries,
                relationships: relationships,
                showDotGrid: true
            )
            if let darkPng = XmindCanvasExporter.renderPNG(snapshot: darkSnap, scale: 2.0) {
                try? darkPng.write(to: dirURL.appendingPathComponent("audit_mindmap_dark_aurora.png"), options: .atomic)
            }

            var fishGraph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
            var fishLayout = DiagramFlowLayout(direction: .fishbone, bounds: CGSize(width: 1500, height: 900), metrics: .topic)
            fishLayout.markersByNodeId = reloaded.markerByNodeId
            fishLayout.prepare(graph: &fishGraph, centerNoteId: root.id, in: CGSize(width: 1500, height: 900))
            _ = fishLayout.step(graph: &fishGraph, iterations: 1)
            let fishRoutes = DiagramEdgeRouter.routeEdges(graph: fishGraph, direction: .fishbone, cardSize: DiagramCardMetrics.topic.cardSize, backEdgeIds: fishLayout.backEdgeIds)
            let fishSnap = XmindExportSnapshot(
                graph: fishGraph,
                routedEdges: fishRoutes,
                structuralGuide: fishLayout.structuralGuide,
                direction: .fishbone,
                theme: .dawnPaper,
                nodeVisualStyle: .topic,
                branchColorMode: .rainbow,
                lineStyle: .automatic,
                fallbackCardSize: DiagramCardMetrics.topic.cardSize,
                markerByNodeId: reloaded.markerByNodeId,
                showDotGrid: true
            )
            if let fishPng = XmindCanvasExporter.renderPNG(snapshot: fishSnap, scale: 2.0) {
                try? fishPng.write(to: dirURL.appendingPathComponent("audit_fishbone_dawn.png"), options: .atomic)
            }

            var orgGraph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
            var orgLayout = DiagramFlowLayout(direction: .topToBottom, bounds: CGSize(width: 1500, height: 900), metrics: .topic)
            orgLayout.markersByNodeId = reloaded.markerByNodeId
            orgLayout.prepare(graph: &orgGraph, centerNoteId: root.id, in: CGSize(width: 1500, height: 900))
            _ = orgLayout.step(graph: &orgGraph, iterations: 1)
            let orgRoutes = DiagramEdgeRouter.routeEdges(graph: orgGraph, direction: .topToBottom, cardSize: DiagramCardMetrics.topic.cardSize, backEdgeIds: orgLayout.backEdgeIds)
            let orgSnap = XmindExportSnapshot(
                graph: orgGraph,
                routedEdges: orgRoutes,
                direction: .topToBottom,
                theme: .oceanBreeze,
                nodeVisualStyle: .topic,
                branchColorMode: .rainbow,
                lineStyle: .automatic,
                fallbackCardSize: DiagramCardMetrics.topic.cardSize,
                markerByNodeId: reloaded.markerByNodeId,
                showDotGrid: true
            )
            if let orgPng = XmindCanvasExporter.renderPNG(snapshot: orgSnap, scale: 2.0) {
                try? orgPng.write(to: dirURL.appendingPathComponent("audit_org_chart.png"), options: .atomic)
            }

            var braceGraph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
            var braceLayout = DiagramFlowLayout(direction: .braceMap, bounds: CGSize(width: 1500, height: 900), metrics: .topic)
            braceLayout.markersByNodeId = reloaded.markerByNodeId
            braceLayout.prepare(graph: &braceGraph, centerNoteId: root.id, in: CGSize(width: 1500, height: 900))
            _ = braceLayout.step(graph: &braceGraph, iterations: 1)
            let braceRoutes = DiagramEdgeRouter.routeEdges(graph: braceGraph, direction: .braceMap, cardSize: DiagramCardMetrics.topic.cardSize, backEdgeIds: braceLayout.backEdgeIds)
            let braceSnap = XmindExportSnapshot(
                graph: braceGraph,
                routedEdges: braceRoutes,
                direction: .braceMap,
                theme: .botanicalSage,
                nodeVisualStyle: .topic,
                branchColorMode: .rainbow,
                lineStyle: .automatic,
                fallbackCardSize: DiagramCardMetrics.topic.cardSize,
                markerByNodeId: reloaded.markerByNodeId,
                showDotGrid: true
            )
            if let bracePng = XmindCanvasExporter.renderPNG(snapshot: braceSnap, scale: 2.0) {
                try? bracePng.write(to: dirURL.appendingPathComponent("audit_brace_map.png"), options: .atomic)
            }
        }

        let pdfData = try XCTUnwrap(XmindCanvasExporter.renderPDF(snapshot: snapshot))
        XCTAssertGreaterThan(pdfData.count, 2048)
        XCTAssertEqual(String(data: pdfData.prefix(5), encoding: .ascii), "%PDF-", "PDF export must emit valid vector PDF header")

        let svg = XmindCanvasExporter.renderSVG(snapshot: snapshot)
        XCTAssertTrue(svg.contains("<svg"))
        XCTAssertTrue(svg.contains("</svg>"))
        XCTAssertTrue(svg.contains("2026 产品战略规划"))
        XCTAssertTrue(svg.contains("交互里程碑"))
        XCTAssertTrue(svg.contains("驱动 120Hz"))

        let md = XmindCanvasExporter.renderMarkdownOutline(snapshot: snapshot)
        XCTAssertTrue(md.contains("# 2026 产品战略规划"))
        XCTAssertTrue(md.contains("[P1] 核心体验"))
        XCTAssertTrue(md.contains("> **Summary:** 交互里程碑"))
        XCTAssertTrue(md.contains("## Relationships"))
        XCTAssertTrue(md.contains("驱动 120Hz"))

        // Verify Org Chart (Top-to-Bottom) centers every parent over its own children with disjoint sibling subtrees (zero colliding buses!)
        var orgCheckGraph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
        var orgCheckLayout = DiagramFlowLayout(direction: .topToBottom, bounds: CGSize(width: 1500, height: 900), metrics: .topic)
        orgCheckLayout.markersByNodeId = reloaded.markerByNodeId
        orgCheckLayout.prepare(graph: &orgCheckGraph, centerNoteId: root.id, in: CGSize(width: 1500, height: 900))
        _ = orgCheckLayout.step(graph: &orgCheckGraph, iterations: 1)
        assertNoDynamicCardOverlap(nodes: orgCheckGraph.nodes, fallbackCardSize: DiagramCardMetrics.topic.cardSize)
        let orgB1 = try XCTUnwrap(orgCheckGraph.node(for: b1.id))
        let orgB3 = try XCTUnwrap(orgCheckGraph.node(for: b3.id))
        let orgS1 = try XCTUnwrap(orgCheckGraph.node(for: s1.id))
        let orgS2 = try XCTUnwrap(orgCheckGraph.node(for: s2.id))
        let orgS3 = try XCTUnwrap(orgCheckGraph.node(for: s3.id))
        let s1MidX = (orgS1.position.x + orgS2.position.x) * 0.5
        XCTAssertLessThan(abs(orgB1.position.x - s1MidX), 24.0, "Org Chart parent must center over its own children")
        XCTAssertEqual(orgB3.position.x, orgS3.position.x, accuracy: 0.5, "Single-child Org Chart parent must align directly above its child")
        let b1SubtreeRight = max(
            orgS1.position.x + orgS1.resolvedSize(fallback: DiagramCardMetrics.topic.cardSize).width * 0.5,
            orgS2.position.x + orgS2.resolvedSize(fallback: DiagramCardMetrics.topic.cardSize).width * 0.5
        )
        let b3SubtreeLeft = min(
            orgB3.position.x - orgB3.resolvedSize(fallback: DiagramCardMetrics.topic.cardSize).width * 0.5,
            orgS3.position.x - orgS3.resolvedSize(fallback: DiagramCardMetrics.topic.cardSize).width * 0.5
        )
        XCTAssertLessThan(b1SubtreeRight, b3SubtreeLeft, "Sibling Org Chart subtrees must stay horizontally disjoint so buses never cross")
    }

    @MainActor
    func testXmindProPremiumSuitePitchGanttCalloutsNumberingLaTeXSketchAndWorkbookInterop() throws {
        let suiteName = "com.aexus.tests.xmindProPremium.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let folder = Folder(id: makeUUID(910), name: "Xmind Pro", colorHex: "#3B82F6")
        let root = Note(id: makeUUID(1), folderId: folder.id, title: "Xmind 高级会员架构", snippet: "完整演说模式、甘特排期、手绘风格与公式引擎")
        let b1 = Note(id: makeUUID(2), folderId: folder.id, title: "Pitch 演说模式", snippet: "自动生成电影级演示幻灯片")
        let b2 = Note(id: makeUUID(3), folderId: folder.id, title: "Gantt 甘特任务排期", snippet: "父节点自动汇总起止时间与进度")
        let b3 = Note(id: makeUUID(4), folderId: folder.id, title: "公式与手绘美学", snippet: "LaTeX 渲染与确定性手绘笔触")
        let s1 = Note(id: makeUUID(5), folderId: folder.id, title: "渐进揭示与地图总览")
        let s2 = Note(id: makeUUID(6), folderId: folder.id, title: "拖拽调期与里程碑 ◆")
        let s3 = Note(id: makeUUID(7), folderId: folder.id, title: "质能与求和公式")
        let s4 = Note(id: makeUUID(8), folderId: folder.id, title: "原生 .xmind / OPML 互通")
        let notes = [root, b1, b2, b3, s1, s2, s3, s4]
        let links = [
            NoteLink(sourceNoteId: root.id, targetNoteId: b1.id, targetTitle: b1.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b2.id, targetTitle: b2.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b3.id, targetTitle: b3.title),
            NoteLink(sourceNoteId: b1.id, targetNoteId: s1.id, targetTitle: s1.title),
            NoteLink(sourceNoteId: b2.id, targetNoteId: s2.id, targetTitle: s2.title),
            NoteLink(sourceNoteId: b3.id, targetNoteId: s3.id, targetTitle: s3.title),
            NoteLink(sourceNoteId: b3.id, targetNoteId: s4.id, targetTitle: s4.title)
        ]

        // 1. Verify Xmind Pro enums & StyleStore persistence for Callouts, Labels, LaTeX Equations, Tasks, Branch Mixed Structures & Copy/Paste Style
        XCTAssertEqual(XmindCanvasViewMode.allCases, [.map, .outline, .gantt])
        XCTAssertEqual(XmindExportFormat.allCases.count, 7)
        XCTAssertEqual(XmindPitchTheme.allCases.count, 5)
        XCTAssertEqual(XmindFontFamily.allCases.count, 4)
        XCTAssertEqual(XmindNumberingStyle.allCases.count, 4)

        let store = XmindNodeStyleStore(defaults: defaults)
        store.setMarker(.priority1, for: b1.id)
        store.setLabels(["Pro", "Slides"], for: b1.id)
        store.toggleCallout(for: b1.id, defaultText: "一键 ⌥⌘P 演说!", colorHex: "#F59E0B")
        store.setEquation(#"E = mc^2, \sum_{i=1}^n x_i"#, for: s3.id)
        store.setLabels(["LaTeX", "Math"], for: s3.id)
        store.setBranchStructure(.treeChart, for: b3.id)

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let dayStart = cal.date(byAdding: .day, value: -1, to: today)!
        let dayEnd = cal.date(byAdding: .day, value: 5, to: today)!
        store.setTask(XmindTaskInfo(startDate: dayStart, endDate: dayEnd, progress: 75, assignee: "Alice", isMilestone: false), for: s2.id)
        store.setTask(XmindTaskInfo(startDate: today, endDate: today, progress: 100, assignee: "Bob", isMilestone: true), for: s1.id)
        XCTAssertEqual(store.markerByNodeId[s2.id], .task75, "Task progress must bi-directionally sync to progress marker")

        // Copy & Paste Style (Format Painter)
        store.setShape(.capsule, for: b1.id)
        store.setCustomColor("#EC4899", for: b1.id)
        store.copyStyle(from: b1.id)
        XCTAssertTrue(store.pasteStyle(to: b2.id))
        XCTAssertEqual(store.shapeByNodeId[b2.id], .capsule)
        XCTAssertEqual(store.customColorByNodeId[b2.id], "#EC4899")
        store.undo()
        XCTAssertNil(store.shapeByNodeId[b2.id], "Undo must cleanly revert pasted topic style")

        // Reload persistence check
        let reloaded = XmindNodeStyleStore(defaults: defaults)
        XCTAssertEqual(reloaded.callout(for: b1.id)?.text, "一键 ⌥⌘P 演说!")
        XCTAssertEqual(reloaded.labels(for: b1.id), ["Pro", "Slides"])
        XCTAssertEqual(reloaded.equation(for: s3.id), #"E = mc^2, \sum_{i=1}^n x_i"#)
        XCTAssertEqual(reloaded.task(for: s2.id)?.progress, 75)
        XCTAssertEqual(reloaded.branchStructure(for: b3.id), .treeChart)

        // 2. Verify LaTeX Formatter & Smart Hierarchical Numbering
        let prettyEq = XmindLaTeXFormatter.prettyMath(#"E = mc^2, \sum_{i=1}^n x_i + \frac{\alpha}{\beta}"#)
        XCTAssertTrue(prettyEq.contains("mc²"))
        XCTAssertTrue(prettyEq.contains("∑"))
        XCTAssertTrue(prettyEq.contains("α"))
        XCTAssertTrue(prettyEq.contains("β"))

        var graph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
        let decimalNums = XmindNumberingEngine.computeNumbers(in: graph, style: .decimal)
        let romanNums = XmindNumberingEngine.computeNumbers(in: graph, style: .roman)
        XCTAssertEqual(decimalNums.count, 7)
        XCTAssertTrue(decimalNums.values.contains("1."))
        XCTAssertTrue(decimalNums.values.contains("1.1"))
        XCTAssertTrue(romanNums.values.contains("I."))
        XCTAssertTrue(romanNums.values.contains("A."))

        // 3. Layout with Dynamic Pro Sizing (Numbering + Labels + LaTeX + Mixed Branch Structure!) -> ZERO Overlap!
        var layout = DiagramFlowLayout(direction: .mindMap, bounds: CGSize(width: 1600, height: 960), metrics: .topic)
        layout.shapesByNodeId = reloaded.shapeByNodeId
        layout.markersByNodeId = reloaded.markerByNodeId
        layout.numbersByNodeId = decimalNums
        layout.labelsByNodeId = reloaded.labelsByNodeId
        layout.equationsByNodeId = reloaded.equationByNodeId
        layout.branchStructureByNodeId = reloaded.branchStructureByNodeId
        layout.prepare(graph: &graph, centerNoteId: root.id, in: CGSize(width: 1600, height: 960))
        _ = layout.step(graph: &graph, iterations: 1)
        assertNoDynamicCardOverlap(nodes: graph.nodes, fallbackCardSize: DiagramCardMetrics.topic.cardSize)

        let routed = DiagramEdgeRouter.routeEdges(graph: graph, direction: .mindMap, cardSize: DiagramCardMetrics.topic.cardSize, backEdgeIds: layout.backEdgeIds)
        let resolvedCallouts = XmindAnnotationsEngine.resolveCallouts(reloaded.callouts, in: graph, fallbackCardSize: DiagramCardMetrics.topic.cardSize)
        XCTAssertEqual(resolvedCallouts.count, 1)
        XCTAssertFalse(XmindAnnotationsEngine.calloutBubblePath(bubbleRect: resolvedCallouts[0].bubbleRect, anchorPoint: resolvedCallouts[0].anchorPoint).isEmpty)
        for node in graph.nodes where node.id != resolvedCallouts[0].callout.nodeId {
            let sz = node.resolvedSize(fallback: DiagramCardMetrics.topic.cardSize)
            let nodeRect = CGRect(x: node.position.x - sz.width * 0.5, y: node.position.y - sz.height * 0.5, width: sz.width, height: sz.height)
            XCTAssertFalse(resolvedCallouts[0].bubbleRect.intersects(nodeRect), "Callout bubble must automatically avoid colliding with neighboring topic '\(node.title)'")
        }

        // 4. Verify Pitch Mode Deck Compiler (Title + Branch Slides + Detail Slides + Closing Slide)
        let slides = XmindPitchDeckCompiler.compile(
            graph: graph,
            styleStore: reloaded,
            theme: .paperSketch,
            branchColorMode: .rainbow,
            numberingStyle: .decimal
        )
        XCTAssertGreaterThanOrEqual(slides.count, 5)
        XCTAssertEqual(slides.first?.kind, .title)
        XCTAssertEqual(slides.first?.title, root.title)
        XCTAssertEqual(slides.last?.kind, .closing)
        XCTAssertTrue(slides.contains { $0.calloutText == "一键 ⌥⌘P 演说!" })
        XCTAssertTrue(slides.contains { ($0.equation ?? "").contains("mc²") })

        // 5. Verify Interactive Gantt Schedule Engine & Parent Summary Rollup!
        let schedule = XmindGanttEngine.buildSchedule(
            graph: graph,
            tasks: reloaded.taskByNodeId,
            markers: reloaded.markerByNodeId,
            customColors: reloaded.customColorByNodeId,
            customOrder: reloaded.siblingOrderByNodeId,
            collapsedNodeIds: [],
            theme: .rainbow,
            branchColorMode: .rainbow,
            numberingStyle: .decimal,
            filter: .all,
            referenceDate: today
        )
        XCTAssertEqual(schedule.scheduledCount, 2)
        let b2Row = try XCTUnwrap(schedule.rows.first(where: { $0.id == b2.id }))
        XCTAssertTrue(b2Row.isSummaryRollup, "Parent branch with scheduled child must auto-compute a Gantt summary rollup bar")
        XCTAssertEqual(b2Row.startDate, dayStart)
        XCTAssertEqual(b2Row.endDate, dayEnd)
        XCTAssertEqual(b2Row.progress, 75)

        // 6. Verify Authentic `.xmind` ZIP Export -> Import Round-Trip AND `.opml` 2.0 Export -> Import Round-Trip!
        let snap = XmindExportSnapshot(
            graph: graph,
            routedEdges: routed,
            direction: .mindMap,
            theme: .paperSketch,
            nodeVisualStyle: .topic,
            branchColorMode: .rainbow,
            lineStyle: .automatic,
            fallbackCardSize: DiagramCardMetrics.topic.cardSize,
            customColorByNodeId: reloaded.customColorByNodeId,
            markerByNodeId: reloaded.markerByNodeId,
            shapeByNodeId: reloaded.shapeByNodeId,
            callouts: resolvedCallouts,
            numbersByNodeId: decimalNums,
            labelsByNodeId: reloaded.labelsByNodeId,
            equationByNodeId: reloaded.equationByNodeId,
            fontFamily: .rounded,
            branchWeight: .regular,
            handDrawnStyle: true,
            showDotGrid: true,
            transparentBackground: false
        )

        let xmindArchive = try XCTUnwrap(XmindWorkbookInterop.renderXmindArchiveData(snapshot: snap))
        XCTAssertGreaterThan(xmindArchive.count, 300)
        // ZIP magic header `PK\x03\x04`
        XCTAssertEqual(Array(xmindArchive.prefix(2)), [0x50, 0x4B])
        let importedXmind = try XCTUnwrap(XmindWorkbookInterop.importXmindArchive(data: xmindArchive))
        XCTAssertEqual(importedXmind.rootTopic.title, root.title)
        XCTAssertEqual(importedXmind.rootTopic.totalNodeCount, notes.count)
        let importedB1 = importedXmind.rootTopic.children.first(where: { $0.title == b1.title })
        XCTAssertEqual(importedB1?.marker, .priority1)
        XCTAssertEqual(importedB1?.calloutText, "一键 ⌥⌘P 演说!")
        XCTAssertTrue(importedB1?.labels.contains("Pro") == true)

        let opmlXML = XmindWorkbookInterop.renderOPML(snapshot: snap, title: root.title)
        XCTAssertTrue(opmlXML.contains("<opml version=\"2.0\">"))
        let importedOPML = try XCTUnwrap(XmindWorkbookInterop.importOPML(data: Data(opmlXML.utf8)))
        XCTAssertEqual(importedOPML.rootTopic.title, root.title)
        XCTAssertEqual(importedOPML.rootTopic.totalNodeCount, notes.count)

        // 7. Verify 3x Ultra-HD Transparent PNG Export + Hand-Drawn Sketch Audit PNG!
        let transparentSnap = XmindExportSnapshot(
            graph: graph,
            routedEdges: routed,
            direction: .mindMap,
            theme: .executiveSlate,
            nodeVisualStyle: .topic,
            branchColorMode: .rainbow,
            lineStyle: .automatic,
            fallbackCardSize: DiagramCardMetrics.topic.cardSize,
            customColorByNodeId: reloaded.customColorByNodeId,
            markerByNodeId: reloaded.markerByNodeId,
            shapeByNodeId: reloaded.shapeByNodeId,
            callouts: resolvedCallouts,
            numbersByNodeId: decimalNums,
            labelsByNodeId: reloaded.labelsByNodeId,
            equationByNodeId: reloaded.equationByNodeId,
            fontFamily: .serif,
            branchWeight: .bold,
            handDrawnStyle: false,
            showDotGrid: false,
            transparentBackground: true
        )
        let transparentPNG = try XCTUnwrap(XmindCanvasExporter.renderPNG(snapshot: transparentSnap, scale: 3.0))
        XCTAssertGreaterThan(transparentPNG.count, 8000)

        let sketchPNG = try XCTUnwrap(XmindCanvasExporter.renderPNG(snapshot: snap, scale: 2.0))
        XCTAssertGreaterThan(sketchPNG.count, 5000)

        if let dumpDir = ProcessInfo.processInfo.environment["AEXUS_DUMP_XMIND_AUDIT_DIR"], !dumpDir.isEmpty {
            let dirURL = URL(fileURLWithPath: dumpDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try? sketchPNG.write(to: dirURL.appendingPathComponent("audit_pro_handdrawn_sketch.png"), options: .atomic)
            let darkExecSnap = XmindExportSnapshot(
                graph: graph,
                routedEdges: routed,
                direction: .mindMap,
                theme: .executiveSlate,
                nodeVisualStyle: .topic,
                branchColorMode: .rainbow,
                lineStyle: .automatic,
                fallbackCardSize: DiagramCardMetrics.topic.cardSize,
                customColorByNodeId: reloaded.customColorByNodeId,
                markerByNodeId: reloaded.markerByNodeId,
                shapeByNodeId: reloaded.shapeByNodeId,
                callouts: resolvedCallouts,
                numbersByNodeId: decimalNums,
                labelsByNodeId: reloaded.labelsByNodeId,
                equationByNodeId: reloaded.equationByNodeId,
                fontFamily: .serif,
                branchWeight: .bold,
                handDrawnStyle: false,
                showDotGrid: true,
                transparentBackground: false
            )
            if let darkExecPNG = XmindCanvasExporter.renderPNG(snapshot: darkExecSnap, scale: 2.0) {
                try? darkExecPNG.write(to: dirURL.appendingPathComponent("audit_pro_executive_dark.png"), options: .atomic)
            }
        }
    }

    @MainActor
    func testXmindSVIPSuiteTemplatesStickersHyperlinksCoverImagesSheetsSnapshotsGanttCPMAndHTMLDeck() throws {
        let suiteName = "com.aexus.tests.xmindSVIP.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 1. Verify all 8 SVIP Executive Templates build rich hierarchical workbooks
        XCTAssertEqual(XmindSVIPTemplate.allCases.count, 8)
        for tpl in XmindSVIPTemplate.allCases {
            let wb = tpl.buildWorkbook()
            XCTAssertFalse(wb.rootTopic.title.isEmpty)
            XCTAssertGreaterThanOrEqual(wb.rootTopic.totalNodeCount, 6, "Template \(tpl.title) should build a rich multi-level mind map")
        }

        // 2. Create a realistic bilingual SVIP showcase mind map + real temporary cover image PNG!
        let folder = Folder(id: makeUUID(950), name: "SVIP", colorHex: "#8B5CF6")
        let root = Note(id: makeUUID(101), folderId: folder.id, title: "Aexus SVIP 超级架构", snippet: "100% 本地离线全面超越 Xmind 高级 SVIP 会员")
        let b1 = Note(id: makeUUID(102), folderId: folder.id, title: "模板库与命令面板", snippet: "8 套高管模板 + ⌘⇧P 全局指令速搜")
        let b2 = Note(id: makeUUID(103), folderId: folder.id, title: "甘特关键路径 (CPM)", snippet: "正交依赖箭头 + CSV/ICS 导出")
        let b3 = Note(id: makeUUID(104), folderId: folder.id, title: "贴纸、封面图与超链接", snippet: "24 枚双色贴纸 + 可点击外链")
        let b4 = Note(id: makeUUID(105), folderId: folder.id, title: "多画布与时间机器", snippet: "独立工作区 + 一键快照回滚")
        let s1 = Note(id: makeUUID(106), folderId: folder.id, title: "HTML5 离线演说导出")
        let s2 = Note(id: makeUUID(107), folderId: folder.id, title: "Shift 框选批量对齐")
        let s3 = Note(id: makeUUID(108), folderId: folder.id, title: "关联线贝塞尔手绘弯折")
        let s4 = Note(id: makeUUID(109), folderId: folder.id, title: "核心缩放律方程")
        let notes = [root, b1, b2, b3, b4, s1, s2, s3, s4]
        let links = [
            NoteLink(sourceNoteId: root.id, targetNoteId: b1.id, targetTitle: b1.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b2.id, targetTitle: b2.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b3.id, targetTitle: b3.title),
            NoteLink(sourceNoteId: root.id, targetNoteId: b4.id, targetTitle: b4.title),
            NoteLink(sourceNoteId: b1.id, targetNoteId: s1.id, targetTitle: s1.title),
            NoteLink(sourceNoteId: b2.id, targetNoteId: s2.id, targetTitle: s2.title),
            NoteLink(sourceNoteId: b3.id, targetNoteId: s3.id, targetTitle: s3.title),
            NoteLink(sourceNoteId: b4.id, targetNoteId: s4.id, targetTitle: s4.title)
        ]

        // Generate a real crisp gradient PNG cover image on disk for visual audit & sizing tests!
        let coverURL = FileManager.default.temporaryDirectory.appendingPathComponent("aexus_svip_cover_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: coverURL) }
        #if canImport(AppKit)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 320,
            pixelsHigh: 140,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let grad = NSGradient(colors: [
            NSColor(calibratedRed: 0.22, green: 0.34, blue: 0.94, alpha: 1.0),
            NSColor(calibratedRed: 0.58, green: 0.25, blue: 0.92, alpha: 1.0),
            NSColor(calibratedRed: 0.93, green: 0.33, blue: 0.62, alpha: 1.0)
        ])!
        grad.draw(in: NSRect(x: 0, y: 0, width: 320, height: 140), angle: 28)
        NSColor.white.withAlphaComponent(0.22).setFill()
        NSBezierPath(ovalIn: NSRect(x: 210, y: 36, width: 88, height: 88)).fill()
        NSBezierPath(ovalIn: NSRect(x: 18, y: -16, width: 72, height: 72)).fill()
        NSGraphicsContext.restoreGraphicsState()
        if let pngData = rep.representation(using: .png, properties: [:]) {
            try pngData.write(to: coverURL, options: .atomic)
        }
        #endif

        let store = XmindNodeStyleStore(defaults: defaults)
        XCTAssertEqual(XmindSticker.allCases.count, 24)
        store.setSticker(.rocket, for: root.id)
        store.setSticker(.brain, for: b1.id)
        store.setSticker(.calendar, for: b2.id)
        store.setSticker(.crown, for: b3.id)
        store.setSticker(.compass, for: b4.id)
        store.setHyperlink("https://aexus.app/svip-guide", for: b3.id)
        store.setImagePath(coverURL.path, for: b3.id)
        store.setMarker(.priority1, for: b1.id)
        store.setMarker(.star, for: b2.id)
        store.setLabels(["SVIP", "Local"], for: b1.id)
        store.setLabels(["CPM", "Gantt"], for: b2.id)
        store.setEquation(#"L(N) = \left(\frac{N_c}{N}\right)^{\alpha}"#, for: s4.id)
        store.toggleBoundary(for: b1.id, defaultTitle: "效率模板区", colorHex: "#8B5CF6")
        store.toggleSummary(for: b2.id, defaultTitle: "关键路径里程碑", colorHex: "#10B981")
        store.toggleCallout(for: b4.id, defaultText: "随时回滚任意快照", colorHex: "#F59E0B")
        let rel = try XCTUnwrap(store.addRelationship(from: b1.id, to: b2.id, label: "模板 → 排期", colorHex: "#EC4899"))
        store.setRelationshipBendLive(id: rel.id, bendOffset: CGSize(width: 24, height: -48), recordUndo: true, persist: true)

        // 3. Test Multi-Select Batch Styling + Single-Step Undo
        let batchIds: Set<UUID> = [s1.id, s2.id, s3.id]
        store.batchSetShape(.capsule, for: batchIds)
        store.batchSetColor("#3B82F6", for: batchIds)
        store.batchSetMarker(.check, for: batchIds)
        store.batchSetSticker(.target, for: [s1.id, s2.id])
        XCTAssertEqual(store.shapeByNodeId[s1.id], .capsule)
        XCTAssertEqual(store.stickerByNodeId[s2.id], .target)
        store.undo()
        XCTAssertNil(store.stickerByNodeId[s2.id], "Single undo must revert batchSetSticker atomically")

        // 4. Test Multi-Sheet CRUD & Map Version Snapshots Time-Machine
        XCTAssertEqual(store.sheets.count, 1)
        let sSheet = store.addSheet(title: "Architecture", flowDirectionRaw: DiagramFlowDirection.topToBottom.rawValue, themeRaw: XmindColorTheme.midnightAurora.rawValue)
        XCTAssertEqual(store.sheets.count, 2)
        XCTAssertEqual(store.activeSheetId, sSheet.id)
        store.renameSheet(id: sSheet.id, title: "Core Arch")
        XCTAssertEqual(store.activeSheet.title, "Core Arch")
        store.duplicateSheet(id: sSheet.id)
        XCTAssertEqual(store.sheets.count, 3)
        store.deleteSheet(id: store.activeSheetId)
        XCTAssertEqual(store.sheets.count, 2)

        let savedSnap = store.createMapSnapshot(name: "Before Color Change", structureRaw: DiagramFlowDirection.mindMap.rawValue, themeRaw: XmindColorTheme.rainbow.rawValue, topicCount: notes.count)
        store.setCustomColor("#EF4444", for: b4.id)
        XCTAssertEqual(store.customColorByNodeId[b4.id], "#EF4444")
        let restored = store.restoreMapSnapshot(id: savedSnap.id)
        XCTAssertNotNil(restored)
        XCTAssertNil(store.customColorByNodeId[b4.id], "Restoring saved snapshot must roll back styles cleanly")

        // 5. Build Graph & Schedule Tasks for Insights Analytics & Gantt CPM
        var graph = KnowledgeGraph.build(notes: notes, folders: [folder], links: links)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let t1End = cal.date(byAdding: .day, value: 3, to: today)!
        let t2End = cal.date(byAdding: .day, value: 7, to: today)!
        store.setTask(XmindTaskInfo(startDate: today, endDate: t1End, progress: 50, assignee: "PM"), for: b1.id)
        store.setTask(XmindTaskInfo(startDate: t1End, endDate: t2End, progress: 25, assignee: "Eng"), for: b2.id)
        store.setTask(XmindTaskInfo(startDate: today, endDate: cal.date(byAdding: .day, value: 1, to: today)!, progress: 100), for: s2.id)

        // 6. Dynamic Sizing & Layout with Stickers + Hyperlinks + Real Cover Image -> ZERO Overlap!
        let numbers = XmindNumberingEngine.computeNumbers(in: graph, style: .decimal)
        var layout = DiagramFlowLayout(direction: .mindMap, bounds: CGSize(width: 1700, height: 1000), metrics: .topic)
        layout.shapesByNodeId = store.shapeByNodeId
        layout.markersByNodeId = store.markerByNodeId
        layout.stickersByNodeId = store.stickerByNodeId
        layout.hyperlinksByNodeId = store.hyperlinkByNodeId
        layout.imagePathsByNodeId = store.imagePathByNodeId
        layout.numbersByNodeId = numbers
        layout.labelsByNodeId = store.labelsByNodeId
        layout.equationsByNodeId = store.equationByNodeId
        layout.prepare(graph: &graph, centerNoteId: root.id, in: CGSize(width: 1700, height: 1000))
        _ = layout.step(graph: &graph, iterations: 1)
        assertNoDynamicCardOverlap(nodes: graph.nodes, fallbackCardSize: DiagramCardMetrics.topic.cardSize)

        let b3Node = try XCTUnwrap(graph.node(for: b3.id))
        XCTAssertGreaterThanOrEqual(b3Node.resolvedSize(fallback: DiagramCardMetrics.topic.cardSize).height, 118, "Cover image + hyperlink topic must reserve full banner + pill height")

        // Insights Analytics check
        let analytics = XmindMapAnalytics.compute(graph: graph, tasks: store.taskByNodeId, annotationCount: 5)
        XCTAssertEqual(analytics.totalTopics, notes.count)
        XCTAssertEqual(analytics.scheduledTaskCount, 3)
        XCTAssertGreaterThan(analytics.balanceScore, 0)

        // 7. Gantt CPM Critical Path + Dependency Arrows + CSV & RFC 5545 iCalendar (.ics) Export
        let schedule = XmindGanttEngine.buildSchedule(
            graph: graph,
            tasks: store.taskByNodeId,
            relationships: store.relationships,
            markers: store.markerByNodeId,
            customColors: store.customColorByNodeId,
            customOrder: store.siblingOrderByNodeId,
            collapsedNodeIds: [],
            theme: .rainbow,
            branchColorMode: .rainbow,
            numberingStyle: .decimal,
            filter: .all,
            referenceDate: today
        )
        XCTAssertFalse(schedule.dependencyEdges.isEmpty, "Relationship between scheduled tasks must emit a Gantt dependency arrow")
        XCTAssertTrue(schedule.criticalNodeIds.contains(b1.id) && schedule.criticalNodeIds.contains(b2.id), "Longest dependency chain b1 -> b2 must be highlighted on CPM Critical Path")

        let csv = XmindGanttEngine.exportCSV(schedule: schedule)
        XCTAssertTrue(csv.contains("Number,Topic,Start Date,Due Date,Duration (Days),Progress %,Assignee,Milestone,Critical Path"))
        XCTAssertTrue(csv.contains("模板库与命令面板"))
        let prettyScaling = XmindLaTeXFormatter.prettyMath(#"L(N) = \left(\frac{N_c}{N}\right)^{\alpha}"#)
        XCTAssertFalse(prettyScaling.contains("≤ft"), "LaTeX \\left must never collide with \\le!")
        XCTAssertFalse(prettyScaling.contains("\\right"), "LaTeX \\right must be stripped cleanly!")
        XCTAssertTrue(prettyScaling.contains("ᵅ"))
        let ics = XmindGanttEngine.exportICS(schedule: schedule, calendarName: "Aexus SVIP")
        XCTAssertTrue(ics.contains("BEGIN:VCALENDAR"))
        XCTAssertTrue(ics.contains("BEGIN:VEVENT"))
        XCTAssertTrue(ics.contains("END:VCALENDAR"))

        // 8. Standalone Interactive Offline HTML5 Presentation Deck Export + .xmind Hyperlink Fidelity!
        let slides = XmindPitchDeckCompiler.compile(graph: graph, styleStore: store, theme: .rainbow, branchColorMode: .rainbow, numberingStyle: .decimal)
        let htmlDeck = XmindPitchDeckCompiler.exportInteractiveHTML(slides: slides, pitchTheme: .midnightCinema)
        XCTAssertTrue(htmlDeck.contains("<!DOCTYPE html>"))
        XCTAssertTrue(htmlDeck.contains("ArrowRight"))
        XCTAssertTrue(htmlDeck.contains("Aexus SVIP"))

        let routed = DiagramEdgeRouter.routeEdges(graph: graph, direction: .mindMap, cardSize: DiagramCardMetrics.topic.cardSize, backEdgeIds: layout.backEdgeIds)
        let resolvedBoundaries = XmindAnnotationsEngine.resolveBoundaries(store.boundaries, in: graph, fallbackCardSize: DiagramCardMetrics.topic.cardSize)
        let resolvedSummaries = XmindAnnotationsEngine.resolveSummaries(store.summaries, in: graph, fallbackCardSize: DiagramCardMetrics.topic.cardSize)
        let resolvedRelationships = XmindAnnotationsEngine.resolveRelationships(store.relationships, in: graph, fallbackCardSize: DiagramCardMetrics.topic.cardSize)
        let resolvedCallouts = XmindAnnotationsEngine.resolveCallouts(store.callouts, in: graph, fallbackCardSize: DiagramCardMetrics.topic.cardSize)

        let svipSnap = XmindExportSnapshot(
            graph: graph,
            routedEdges: routed,
            direction: .mindMap,
            theme: .rainbow,
            nodeVisualStyle: .topic,
            branchColorMode: .rainbow,
            lineStyle: .automatic,
            fallbackCardSize: DiagramCardMetrics.topic.cardSize,
            customColorByNodeId: store.customColorByNodeId,
            markerByNodeId: store.markerByNodeId,
            shapeByNodeId: store.shapeByNodeId,
            stickerByNodeId: store.stickerByNodeId,
            hyperlinkByNodeId: store.hyperlinkByNodeId,
            imagePathByNodeId: store.imagePathByNodeId,
            boundaries: resolvedBoundaries,
            summaries: resolvedSummaries,
            relationships: resolvedRelationships,
            callouts: resolvedCallouts,
            numbersByNodeId: numbers,
            labelsByNodeId: store.labelsByNodeId,
            equationByNodeId: store.equationByNodeId,
            fontFamily: .system,
            branchWeight: .regular,
            handDrawnStyle: false,
            showDotGrid: true,
            transparentBackground: false
        )

        let xmindData = try XCTUnwrap(XmindWorkbookInterop.renderXmindArchiveData(snapshot: svipSnap))
        XCTAssertTrue(String(decoding: xmindData, as: UTF8.self).contains("https://aexus.app/svip-guide") || xmindData.count > 400)

        let svipPNG = try XCTUnwrap(XmindCanvasExporter.renderPNG(snapshot: svipSnap, scale: 2.0))
        XCTAssertGreaterThan(svipPNG.count, 10_000)

        if let dumpDir = ProcessInfo.processInfo.environment["AEXUS_DUMP_XMIND_AUDIT_DIR"], !dumpDir.isEmpty {
            let dirURL = URL(fileURLWithPath: dumpDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try? svipPNG.write(to: dirURL.appendingPathComponent("audit_svip_full_showcase.png"), options: .atomic)
        }
    }

    @MainActor
    func testIndependentMultiMapIsolationBlankCreationEdgesAnnotationsAndPersistence() throws {
        let suiteName = "com.aexus.tests.multiMapIsolation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let folder = Folder(id: makeUUID(910), name: "Study", colorHex: "#3B82F6")
        let nA = Note(id: makeUUID(1), folderId: folder.id, title: "ADE 设计哲学")
        let nB = Note(id: makeUUID(2), folderId: folder.id, title: "存储架构")
        let nC = Note(id: makeUUID(3), folderId: folder.id, title: "算法笔记")
        let nD = Note(id: makeUUID(4), folderId: folder.id, title: "新建节点")
        let allNotes = [nA, nB, nC, nD]
        let legacyLinks = [NoteLink(sourceNoteId: nA.id, targetNoteId: nB.id, targetTitle: nB.title)]

        let store = XmindNodeStyleStore(defaults: defaults)
        XCTAssertEqual(store.sheets.count, 1)
        let mainMapId = store.activeSheetId

        // 1. One-time legacy bootstrap populates Main Map once and never re-populates after edits
        let bootstrapped = store.bootstrapLegacySheetIfNeeded(sheetId: mainMapId, noteIds: [nA.id, nB.id], links: legacyLinks)
        XCTAssertTrue(bootstrapped)
        XCTAssertFalse(store.bootstrapLegacySheetIfNeeded(sheetId: mainMapId, noteIds: [nA.id, nB.id, nC.id], links: legacyLinks))
        XCTAssertEqual(store.resolvedNotes(from: allNotes, forSheet: mainMapId).map(\.id), [nA.id, nB.id])
        XCTAssertEqual(store.resolvedLinks(from: allNotes, forSheet: mainMapId).count, 1)

        // 2. Creating a new Map starts 100% BLANK (zero notes, zero edges, zero leakage!)
        let map2 = store.addSheet(title: "Architecture Map", accentHex: "#10B981", icon: "cpu.fill")
        XCTAssertEqual(store.activeSheetId, map2.id)
        XCTAssertTrue(map2.nodeIds.isEmpty)
        XCTAssertTrue(map2.edges.isEmpty)
        XCTAssertFalse(map2.needsLegacyBootstrap)
        XCTAssertTrue(store.resolvedNotes(from: allNotes, forSheet: map2.id).isEmpty)
        XCTAssertTrue(store.resolvedLinks(from: allNotes, forSheet: map2.id).isEmpty)

        // 3. Adding existing notes + newly created note to Map 2 NEVER affects Main Map
        store.addNodes([nA.id, nC.id, nD.id], toSheet: map2.id)
        store.connectNodes(sourceId: nC.id, targetId: nA.id, inSheet: map2.id)
        store.connectNodes(sourceId: nC.id, targetId: nD.id, inSheet: map2.id)

        XCTAssertEqual(store.resolvedNotes(from: allNotes, forSheet: mainMapId).map(\.id), [nA.id, nB.id])
        XCTAssertEqual(store.resolvedNotes(from: allNotes, forSheet: map2.id).map(\.id), [nA.id, nC.id, nD.id])

        // Reversing / disconnecting in Map 2 leaves Main Map's A -> B edge 100% untouched!
        store.applyEdgeMutations(
            disconnect: [(nC.id, nA.id)],
            connect: [(nA.id, nC.id)],
            inSheet: map2.id
        )
        let mainLinks = store.resolvedLinks(from: store.resolvedNotes(from: allNotes, forSheet: mainMapId), forSheet: mainMapId)
        XCTAssertEqual(mainLinks.count, 1)
        XCTAssertEqual(mainLinks.first?.sourceNoteId, nA.id)
        XCTAssertEqual(mainLinks.first?.targetNoteId, nB.id)

        let map2Links = store.resolvedLinks(from: store.resolvedNotes(from: allNotes, forSheet: map2.id), forSheet: map2.id)
        XCTAssertEqual(map2Links.count, 2)
        XCTAssertTrue(map2Links.contains(where: { $0.sourceNoteId == nA.id && $0.targetNoteId == nC.id }))
        XCTAssertTrue(map2Links.contains(where: { $0.sourceNoteId == nC.id && $0.targetNoteId == nD.id }))

        // 4. Removing nA from Map 2 prunes its edge ONLY in Map 2 while keeping nA & its edge intact on Main Map!
        store.removeNodes([nA.id], fromSheet: map2.id)
        XCTAssertEqual(store.resolvedNotes(from: allNotes, forSheet: map2.id).map(\.id), [nC.id, nD.id])
        XCTAssertEqual(store.resolvedLinks(from: store.resolvedNotes(from: allNotes, forSheet: map2.id), forSheet: map2.id).count, 1)
        XCTAssertEqual(store.resolvedNotes(from: allNotes, forSheet: mainMapId).map(\.id), [nA.id, nB.id])
        XCTAssertEqual(store.resolvedLinks(from: store.resolvedNotes(from: allNotes, forSheet: mainMapId), forSheet: mainMapId).count, 1)

        // 5. Sheet-scoped annotations stay isolated per Map
        store.toggleBoundary(for: nA.id, defaultTitle: "Main Boundary", colorHex: "#3B82F6", sheetId: mainMapId)
        store.toggleCallout(for: nC.id, defaultText: "Map 2 Note", colorHex: "#10B981", sheetId: map2.id)
        XCTAssertEqual(store.boundaries(forSheet: mainMapId).count, 1)
        XCTAssertEqual(store.boundaries(forSheet: map2.id).count, 0)
        XCTAssertEqual(store.callouts(forSheet: map2.id).count, 1)
        XCTAssertEqual(store.callouts(forSheet: mainMapId).count, 0)

        // 6. Save positions & reload fresh store from UserDefaults -> full state + activeSheetId persisted!
        store.saveNodePositions([nC.id: CGPoint(x: 420, y: 180)], forSheet: map2.id)

        // 7. Legacy pre-multi-map annotation (`sheetId == nil`) migrates strictly to Main Map and never leaks into Map 2!
        let legacyBoundary = XmindBoundary(rootNodeId: nC.id, title: "Legacy Group", colorHex: "#F59E0B", isDashed: true, sheetId: nil)
        let encodedLegacyBoundaries = try JSONEncoder().encode([legacyBoundary])
        defaults.set(encodedLegacyBoundaries, forKey: "aexus.xmind.boundaries")

        let reloaded = XmindNodeStyleStore(defaults: defaults)
        XCTAssertEqual(reloaded.sheets.count, 2)
        XCTAssertEqual(reloaded.activeSheetId, map2.id)
        XCTAssertEqual(reloaded.activeSheet.title, "Architecture Map")
        XCTAssertEqual(reloaded.activeSheet.icon, "cpu.fill")
        XCTAssertEqual(reloaded.activeSheet.nodeIds, [nC.id, nD.id])
        XCTAssertEqual(reloaded.activeSheet.nodePositions[nC.id]?.cgPoint, CGPoint(x: 420, y: 180))
        XCTAssertEqual(reloaded.boundaries(forSheet: mainMapId).count, 1)
        XCTAssertEqual(reloaded.boundaries(forSheet: mainMapId).first?.sheetId, mainMapId)
        XCTAssertEqual(reloaded.boundaries(forSheet: map2.id).count, 0)
    }

    private func assertNoDynamicCardOverlap(nodes: [GraphNode], fallbackCardSize: CGSize) {
        for i in 0..<nodes.count {
            let szA = nodes[i].resolvedSize(fallback: fallbackCardSize)
            XCTAssertTrue(nodes[i].position.x.isFinite && nodes[i].position.y.isFinite)
            let rectA = CGRect(
                x: nodes[i].position.x - szA.width * 0.5 + 1,
                y: nodes[i].position.y - szA.height * 0.5 + 1,
                width: szA.width - 2,
                height: szA.height - 2
            )
            for j in (i + 1)..<nodes.count {
                let szB = nodes[j].resolvedSize(fallback: fallbackCardSize)
                let rectB = CGRect(
                    x: nodes[j].position.x - szB.width * 0.5 + 1,
                    y: nodes[j].position.y - szB.height * 0.5 + 1,
                    width: szB.width - 2,
                    height: szB.height - 2
                )
                XCTAssertFalse(rectA.intersects(rectB), "Dynamic Xmind topics '\(nodes[i].title)' and '\(nodes[j].title)' must not overlap")
            }
        }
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
