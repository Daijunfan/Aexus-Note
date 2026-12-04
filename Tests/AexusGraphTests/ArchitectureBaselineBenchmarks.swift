import XCTest
import Foundation
import CoreGraphics
import AexusCore
import AexusGraph

final class ArchitectureBaselineBenchmarks: XCTestCase {
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
    private func fixtureID(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llX", UInt64(value)))!
    }
    private func sample<T>(count: Int = 21, work: () -> T, validate: (T) -> Void = { _ in }) -> (last: T, metrics: [String: Any]) {
        var last = work(); validate(last)
        var durations: [Double] = []
        for _ in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            last = work()
            durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            validate(last)
        }
        let sorted = durations.sorted()
        func percentile(_ f: Double) -> Double { sorted[max(0, min(sorted.count - 1, Int(ceil(Double(sorted.count) * f)) - 1))] }
        return (last, ["samples_ms": durations, "median_ms": percentile(0.5), "p95_ms": percentile(0.95), "p99_ms": percentile(0.99)])
    }
    func testGraphAndDatabaseV2Baseline() throws {
        guard let reportDirectory = ProcessInfo.processInfo.environment["AEXUS_BENCH_REPORT_DIR"] else {
            throw XCTSkip("Set AEXUS_BENCH_REPORT_DIR for opt-in release measurements")
        }
        var results: [String: Any] = [:]
        let databaseID = fixtureID(80_000), rankPropertyID = fixtureID(80_001)
        let columns = (0..<3).map { KanbanColumn(id: fixtureID(80_010 + $0), name: "Stage \($0)", sortOrder: $0, isCompletedStage: $0 == 2) }
        let database = WorkspaceDatabase(id: databaseID, title: "Deterministic benchmark", columns: columns, properties: [DatabasePropertySchema(id: rankPropertyID, name: "Rank", type: .number)], views: [], defaultViewType: .table, createdAt: fixedDate, updatedAt: fixedDate)
        let items: [WorkspaceItem] = (0..<10_000).map { offset in
            let rank = (offset * 7_919) % 10_000
            return WorkspaceItem(id: fixtureID(100_000 + rank), databaseId: databaseID, title: String(format: "Row %05d", rank), notes: "Stable payload for row \(rank)", columnId: columns[rank % 3].id, sortOrder: rank, isCompleted: rank % 3 == 2, tags: ["bucket-\(rank % 20)"], propertyValues: [rankPropertyID: .number(Double(rank))], createdAt: fixedDate, updatedAt: fixedDate)
        }
        let filter = FilterGroup(id: fixtureID(80_020), conjunction: .and, rules: [FilterRule(id: fixtureID(80_021), field: .property(rankPropertyID), op: .greaterThanOrEqual, value: "5000")])
        let sorts = [SortRule(id: fixtureID(80_022), field: .property(rankPropertyID), ascending: false)]
        let grouping = GroupBySpec(field: .status, ascending: true, hideEmptyGroups: true)
        let config = DatabaseAdvancedConfig(filterGroup: filter, sortRules: sorts, groupBy: grouping, updatedAt: fixedDate)
        let expectedIDs = stride(from: 9_999, through: 5_000, by: -1).map { fixtureID(100_000 + $0) }
        let query = sample(work: { DatabaseV2QueryEngine.queryItems(items: items, database: database, config: config, showCompleted: true, now: fixedDate) }, validate: { XCTAssertEqual($0.map(\.id), expectedIDs) })
        results["database_v2_10000_filter_sort"] = query.metrics
        let groups = sample(work: { DatabaseV2QueryEngine.groupItems(query.last, spec: grouping, database: database, now: fixedDate) }, validate: {
            XCTAssertEqual($0.count, 3); XCTAssertEqual(Set($0.flatMap(\.items).map(\.id)), Set(expectedIDs))
        })
        results["database_v2_5000_group"] = groups.metrics
        results["database_v2_10000_filter_sort_group"] = sample(work: {
            let rows = DatabaseV2QueryEngine.queryItems(items: items, database: database, config: config, showCompleted: true, now: fixedDate)
            return DatabaseV2QueryEngine.groupItems(rows, spec: grouping, database: database, now: fixedDate)
        }, validate: { XCTAssertEqual(Set($0.flatMap(\.items).map(\.id)), Set(expectedIDs)) }).metrics
        let folder = Folder(id: fixtureID(200_000), name: "Benchmark", colorHex: "#007AFF")
        let notes = (0..<1_000).map { Note(id: fixtureID(210_000 + $0), folderId: folder.id, title: "Node \($0)", createdAt: fixedDate, updatedAt: fixedDate) }
        let links = (0..<999).map { NoteLink(sourceNoteId: notes[$0].id, targetNoteId: notes[$0 + 1].id, targetTitle: notes[$0 + 1].title) }
        let bounds = CGSize(width: 1440, height: 900)
        let graphBuild = sample(work: { KnowledgeGraph.build(notes: notes, folders: [folder], links: links, includeSharedTagEdges: false) }, validate: { XCTAssertEqual($0.nodes.count, 1000); XCTAssertEqual($0.edges.count, 999) })
        results["graph_1000_build"] = graphBuild.metrics
        let prepared = sample(work: {
            var graph = graphBuild.last
            var layout = ForceDirectedGraphLayout(bounds: bounds)
            layout.prepare(graph: &graph, centerNoteId: notes[0].id, in: bounds)
            return (graph: graph, layout: layout)
        }, validate: { XCTAssertTrue($0.graph.nodes.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite }) })
        results["graph_1000_prepare"] = prepared.metrics
        let step = sample(count: 31, work: {
            var graph = prepared.last.graph
            var layout = prepared.last.layout
            let energy = layout.step(graph: &graph, iterations: 1)
            return (graph: graph, energy: energy)
        }, validate: {
            XCTAssertTrue($0.energy.isFinite)
            XCTAssertTrue($0.graph.nodes.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite && $0.velocity.dx.isFinite && $0.velocity.dy.isFinite })
        })
        results["graph_1000_first_step"] = step.metrics
        var duplicateGraph = prepared.last.graph, duplicateLayout = prepared.last.layout
        let energy = duplicateLayout.step(graph: &duplicateGraph, iterations: 1)
        XCTAssertEqual(energy, step.last.energy, accuracy: 1e-12)
        for (actual, expected) in zip(duplicateGraph.nodes, step.last.graph.nodes) {
            XCTAssertEqual(actual.position.x, expected.position.x, accuracy: 1e-9)
            XCTAssertEqual(actual.position.y, expected.position.y, accuracy: 1e-9)
        }
        let directory = URL(fileURLWithPath: reportDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let report: [String: Any] = ["schema": 1, "configuration": "release", "fixture": "fixed-v1", "metrics": results, "limitations": ["Graph step measures computation, not end-to-end rendering", "Finite sample p99 is an empirical quantile"]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: directory.appendingPathComponent("graph-database-v2.json"))
    }
}
