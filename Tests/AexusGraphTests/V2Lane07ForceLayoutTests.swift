import XCTest
import Foundation
import CoreGraphics
import AexusGraph

final class V2Lane07ForceLayoutTests: XCTestCase {
    func testMutableGraphAndConfigurationPreserveTrajectoryAcrossEmptyInterleaving() {
        var graph = makeGraph(count: 5)
        var cached = ForceDirectedGraphLayout()
        cached.prepare(graph: &graph, centerNoteId: nil, in: CGSize(width: 800, height: 600))
        var referenceGraph = graph
        var reference = cached
        assertMatchingStep(&cached, graph: &graph, reference: &reference, referenceGraph: &referenceGraph)

        graph.edges[0].weight = 4.5
        let edge = graph.edges[1]
        graph.edges[1] = GraphEdge(
            id: edge.id, sourceId: edge.sourceId, targetId: edge.targetId,
            kind: .sharedTag, weight: 0.35
        )
        referenceGraph = graph
        assertMatchingStep(&cached, graph: &graph, reference: &reference, referenceGraph: &referenceGraph)

        graph.nodes[0].degree = 81
        graph.nodes[0].isPinned = true
        graph.nodes[0].position = CGPoint(x: 360, y: 260)
        graph.nodes[1].position = CGPoint(x: 365, y: 264)
        graph.nodes[1].isFixed = true
        graph.nodes[2].position = CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
        graph.nodes[2].velocity = CGVector(dx: CGFloat.nan, dy: 4)
        referenceGraph = graph
        assertMatchingStep(&cached, graph: &graph, reference: &reference, referenceGraph: &referenceGraph)

        graph.nodes.swapAt(0, 4)
        graph.edges.reverse()
        referenceGraph = graph
        assertMatchingStep(&cached, graph: &graph, reference: &reference, referenceGraph: &referenceGraph)

        graph.nodes[1] = graph.nodes[0]
        graph.edges.append(GraphEdge(sourceId: graph.nodes[0].id, targetId: nodeID(99), kind: .explicitLink))
        graph.edges.append(GraphEdge(sourceId: graph.nodes[0].id, targetId: graph.nodes[0].id, kind: .explicitLink))
        referenceGraph = graph
        assertMatchingStep(&cached, graph: &graph, reference: &reference, referenceGraph: &referenceGraph)

        graph.nodes.append(GraphNode(id: nodeID(99), title: "Added", folderId: nodeID(9000)))
        referenceGraph = graph
        assertMatchingStep(&cached, graph: &graph, reference: &reference, referenceGraph: &referenceGraph)

        graph.nodes.removeLast(2)
        graph.edges.removeFirst()
        referenceGraph = graph
        cached.bounds = CGSize(width: 1024, height: 720)
        cached.configuration.repulsionStrength = 2400
        cached.configuration.idealEdgeLength = 75
        cached.configuration.collisionPadding = 13
        reference.bounds = cached.bounds
        reference.configuration = cached.configuration
        cached.reheat(alpha: 0.7)
        reference.reheat(alpha: 0.7)
        assertMatchingStep(&cached, graph: &graph, reference: &reference, referenceGraph: &referenceGraph)
    }

    func testRepulsionThresholdAndGraphSizeTransitionsPreserveTrajectory() {
        var cached = ForceDirectedGraphLayout()
        var reference = cached
        let size = CGSize(width: 1200, height: 800)
        for count in [192, 193, 256, 193, 192, 0, 1, 193] {
            var graph = makeGraph(count: count)
            var referenceGraph = graph
            cached.prepare(graph: &graph, centerNoteId: nil, in: size)
            reference.prepare(graph: &referenceGraph, centerNoteId: nil, in: size)
            for _ in 0..<3 {
                assertMatchingStep(&cached, graph: &graph, reference: &reference, referenceGraph: &referenceGraph)
            }
        }
    }

    private func assertMatchingStep(
        _ layout: inout ForceDirectedGraphLayout,
        graph: inout KnowledgeGraph,
        reference: inout ForceDirectedGraphLayout,
        referenceGraph: inout KnowledgeGraph,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Interleaving an empty simulation must not influence another graph's trajectory.
        var empty = KnowledgeGraph()
        let alphaBeforeEmptyStep = reference.alpha
        XCTAssertEqual(reference.step(graph: &empty), 0.0, file: file, line: line)
        XCTAssertEqual(reference.alpha, alphaBeforeEmptyStep, file: file, line: line)

        let expectedEnergy = reference.step(graph: &referenceGraph, iterations: 2)
        let energy = layout.step(graph: &graph, iterations: 2)
        XCTAssertEqual(energy, expectedEnergy, file: file, line: line)
        XCTAssertEqual(graph, referenceGraph, file: file, line: line)
        XCTAssertEqual(layout.alpha, reference.alpha, file: file, line: line)
    }

    private func makeGraph(count: Int) -> KnowledgeGraph {
        let nodes = (0..<count).map { index in
            GraphNode(
                id: nodeID(index),
                title: "Node \(index)",
                folderId: nodeID(9000),
                degree: 2
            )
        }
        let edges = nodes.indices.dropFirst().map { index in
            GraphEdge(
                sourceId: nodes[index - 1].id,
                targetId: nodes[index].id,
                kind: .explicitLink
            )
        }
        return KnowledgeGraph(nodes: nodes, edges: edges)
    }

    private func nodeID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llX", UInt64(index + 1)))!
    }
}
