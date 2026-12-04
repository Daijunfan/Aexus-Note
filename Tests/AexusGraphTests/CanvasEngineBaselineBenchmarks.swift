import XCTest
import Foundation
import CoreGraphics
import AexusCore
import AexusGraph

final class CanvasEngineBaselineBenchmarks: XCTestCase {
    func testThousandNodeCanvasEngines() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["AEXUS_BENCH_REPORT_DIR"] else { throw XCTSkip("Opt-in release benchmark") }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let reference = env["AEXUS_BENCH_REFERENCE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        var metrics: [String: Any] = [:]
        func save(_ name: String, _ data: Data) throws {
            if let reference { XCTAssertTrue(try Data(contentsOf: reference.appendingPathComponent(name)) == data, "Golden output changed: \(name)") }
            try data.write(to: output.appendingPathComponent(name), options: .atomic)
        }
        func encoded<T: Encodable>(_ value: T) throws -> Data {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; encoder.dateEncodingStrategy = .secondsSince1970
            return try encoder.encode(value)
        }
        func bench<T: Equatable>(_ name: String, expected: T, work: () throws -> T) throws -> T {
            var result = try work()
            XCTAssertEqual(result, expected)
            var samples: [Double] = []
            for _ in 0..<11 {
                let start = DispatchTime.now().uptimeNanoseconds
                result = try work()
                samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                XCTAssertEqual(result, expected)
            }
            let sorted = samples.sorted()
            metrics[name] = ["samples_ms": samples, "median_ms": sorted[5], "p99_ms": sorted[10]]
            return result
        }
        var lines = ["aexus-canvas v1", "kind: diagram", "title: \"Canvas 1000 baseline\"", "direction: LR", ""]
        for i in 0..<1000 { lines.append("node n\(i) \"Node \(i)\" [shape:roundedRect]") }
        for i in 1..<1000 { lines.append("edge n\((i - 1) / 4) -> n\(i) : \"Branch \(i)\" [id:e\(i)]") }
        let source = lines.joined(separator: "\n") + "\n"
        let expected = try AexusCanvasDSL.parse(source).get()
        XCTAssertEqual(expected.kind, .diagram)
        XCTAssertEqual(expected.nodes.map(\.id), (0..<1000).map { "n\($0)" })
        XCTAssertEqual(expected.edges.count, 999)
        let diagram = try bench("canvas_1000_parse", expected: expected) { try AexusCanvasDSL.parse(source).get() }
        let xml = try bench("canvas_1000_auto_layout_xml", expected: AexusCanvasDSL.toDrawioXML(diagram)) { AexusCanvasDSL.toDrawioXML(diagram) }
        let decoded = try AexusCanvasDSL.parseDrawioXML(xml)
        XCTAssertEqual(Set(decoded.nodes.map(\.id)), Set(diagram.nodes.map(\.id)))
        XCTAssertEqual(decoded.edges.count, 999)
        XCTAssertTrue(decoded.nodes.allSatisfy { node in
            guard let f = node.frame else { return false }
            return f.x.isFinite && f.y.isFinite && f.width > 0 && f.height > 0
        })
        let svg = try bench("canvas_1000_auto_layout_svg", expected: AexusCanvasDSL.renderSVG(diagram, isDark: false)) { AexusCanvasDSL.renderSVG(diagram, isDark: false) }
        XCTAssertTrue(svg.contains("<svg") && svg.contains("</svg>"))
        try save("canvas1000.source.aexuscanvas", Data(source.utf8))
        try save("canvas1000.parsed.json", encoded(diagram))
        try save("canvas1000.drawio", Data(xml.utf8))
        try save("canvas1000.svg", Data(svg.utf8))
        func id(_ i: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llX", UInt64(300_000 + i)))! }
        var mindLines = ["aexus-canvas v1", "kind: mindmap", "title: \"MindMap 1000 baseline\"", "direction: LR", "structure: logicChart", ""]
        func emit(_ i: Int, depth: Int) {
            mindLines.append(String(repeating: "  ", count: depth) + "- \"Topic \(i)\" [id:\(id(i).uuidString)]")
            for child in (4 * i + 1)...(4 * i + 4) where child < 1000 { emit(child, depth: depth + 1) }
        }
        emit(0, depth: 0)
        let mindSource = mindLines.joined(separator: "\n") + "\n"
        let mindDSL = try AexusCanvasDSL.parse(mindSource).get()
        var model = AexusCanvasDSL.toMindMapDocument(mindDSL, existingId: id(10_000))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        model.createdAt = date; model.updatedAt = date
        for i in model.nodes.indices { model.nodes[i].createdAt = date; model.nodes[i].updatedAt = date }
        XCTAssertEqual(model.rootNodeId, id(0)); XCTAssertEqual(model.nodes.count, 1000)
        let byID = Dictionary(uniqueKeysWithValues: model.nodes.map { ($0.id, $0) })
        for i in 0..<1000 {
            let node = try XCTUnwrap(byID[id(i)])
            XCTAssertEqual(node.title, "Topic \(i)")
            XCTAssertEqual(node.parentId, i == 0 ? nil : id((i - 1) / 4))
        }
        let size = CGSize(width: 1440, height: 900)
        let expectedLayout = MindMapTreeLayoutEngine.layout(document: model, canvasSize: size)
        let layout = try bench("mindmap_1000_logic_chart_layout", expected: expectedLayout) { MindMapTreeLayoutEngine.layout(document: model, canvasSize: size) }
        XCTAssertEqual(layout.nodeFrames.count, 1000); XCTAssertEqual(layout.edges.count, 999)
        XCTAssertTrue(layout.hiddenNodeIds.isEmpty)
        func point(_ p: CGPoint) -> [Double] { [Double(p.x), Double(p.y)] }
        func optional(_ x: CGFloat?) -> Any {
            if let x { return Double(x) }
            return NSNull()
        }
        let frames: [[String: Any]] = try (0..<1000).map { i in
            let f = try XCTUnwrap(layout.nodeFrames[id(i)]), c = try XCTUnwrap(layout.nodeCenters[id(i)])
            XCTAssertTrue(f.minX.isFinite && f.minY.isFinite && f.width > 0 && f.height > 0)
            return ["id": id(i).uuidString, "frame": [Double(f.minX), Double(f.minY), Double(f.width), Double(f.height)], "center": point(c), "depth": layout.nodeDepths[id(i)] ?? -1, "side": layout.nodeSides[id(i)]?.rawValue ?? "", "color": layout.branchColorByNodeId[id(i)] ?? "", "numbering": layout.numberingByNodeId[id(i)] ?? ""]
        }
        let edges: [[String: Any]] = layout.edges.sorted { $0.id < $1.id }.map {
            ["id": $0.id, "source": $0.sourceId.uuidString, "target": $0.targetId.uuidString, "start": point($0.start), "control1": point($0.control1), "control2": point($0.control2), "end": point($0.end), "elbowMidX": optional($0.elbowMidX), "elbowMidY": optional($0.elbowMidY), "startWidth": Double($0.startWidth), "endWidth": Double($0.endWidth), "depth": $0.depth, "color": $0.colorHex, "kind": $0.kind.rawValue]
        }
        let b = layout.worldBounds
        let geometry: [String: Any] = ["structure": layout.structure.rawValue, "frames": frames, "edges": edges, "worldBounds": [Double(b.minX), Double(b.minY), Double(b.width), Double(b.height)], "hiddenNodeIds": layout.hiddenNodeIds.map(\.uuidString).sorted(), "parentNodeIds": layout.parentNodeIds.map(\.uuidString).sorted()]
        XCTAssertTrue(layout.boundaries.isEmpty && layout.summaries.isEmpty && layout.relationships.isEmpty && layout.spines.isEmpty)
        try save("mindmap1000.source.aexuscanvas", Data(mindSource.utf8))
        try save("mindmap1000.model.json", encoded(model))
        try save("mindmap1000.geometry.json", JSONSerialization.data(withJSONObject: geometry, options: [.sortedKeys]))
        let report: [String: Any] = ["schema": 1, "configuration": "release", "fixture": "canvas-mindmap-1000-v1", "reference_comparison": reference != nil, "metrics": metrics, "limitations": ["SVG generation and layout computation are not screen rendering frame time"]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("canvas-mindmap.json"))
    }
}
