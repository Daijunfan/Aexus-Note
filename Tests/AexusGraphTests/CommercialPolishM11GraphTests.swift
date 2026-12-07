import XCTest
import CoreGraphics
@testable import AexusCore
@testable import AexusGraph

final class CommercialPolishM11GraphTests: XCTestCase {

    // MARK: - 1. Native .xmind Archive, OPML 2.0 & Markdown Interop Round-Trip Fidelity

    func testXmindArchiveOPMLAndMarkdownWorkbookRoundTripWithCJKAndAnnotations() throws {
        var original = MindMapDocument(
            title: "视觉画布统一架构 2026 🚀",
            structureRaw: MindMapStructure.logicChart.rawValue,
            themeId: "classicPaper"
        )
        let rootId = original.rootNodeId
        let branchA = original.addChildTopic(
            to: rootId,
            title: "思维导图引擎 (120Hz)",
            noteText: "纯 SwiftUI Canvas 矢量渲染",
            marker: .priority1,
            labels: ["canvas", "swiftui"]
        )
        _ = original.addChildTopic(to: branchA.id, title: "7 大经典结构")
        original.toggleCollapse(nodeId: branchA.id)

        let branchB = original.addChildTopic(
            to: rootId,
            title: "Draw.io 纯净白板",
            noteText: "Freeform 悬浮毛玻璃工具坞",
            marker: .task100,
            labels: ["drawio"]
        )
        let floating = original.addFloatingTopic(
            title: "跨画布一键互转",
            at: MindMapPoint(x: 480, y: -210)
        )
        original.annotations.boundaries.append(MindMapBoundary(rootNodeId: branchA.id, title: "Core Engine"))
        original.annotations.summaries.append(MindMapSummary(parentNodeId: rootId, title: "Visual Canvas Studio"))
        original.annotations.relationships.append(
            MindMapRelationship(sourceNodeId: branchA.id, targetNodeId: branchB.id, label: "双向编译")
        )

        // 1. Export to .xmind ZIP and re-import via unified auto-detecting `importWorkbook`
        let xmindData = try XCTUnwrap(MindMapInteropCodec.exportXmindData(document: original))
        let reimported = try MindMapInteropCodec.importWorkbook(from: xmindData, filename: "visual_canvas.xmind")

        XCTAssertEqual(reimported.title, "视觉画布统一架构 2026 🚀")
        XCTAssertEqual(reimported.structure, .logicChart)
        XCTAssertEqual(reimported.nodes.count, original.nodes.count)
        XCTAssertEqual(reimported.floatingTopics.count, 1)
        if let flPos = reimported.floatingTopics.first?.floatingPosition, let origPos = floating.floatingPosition {
            XCTAssertEqual(flPos.x, origPos.x, accuracy: 0.5)
            XCTAssertEqual(flPos.y, origPos.y, accuracy: 0.5)
        }
        XCTAssertEqual(reimported.annotations.boundaries.count, 1)
        XCTAssertEqual(reimported.annotations.summaries.count, 1)
        XCTAssertEqual(reimported.annotations.relationships.count, 1)
        XCTAssertEqual(reimported.annotations.relationships.first?.label, "双向编译")

        // 2. OPML 2.0 XML import
        let opmlXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>Aexus Product Spec</title></head>
          <body>
            <outline text="Aexus Product Spec">
              <outline text="Top Omni-Search ⌘K" _note="FTS5 + OCR instant results"/>
              <outline text="MarginNote Immersion">
                <outline text="Bottom Floating Glass Pill"/>
              </outline>
            </outline>
          </body>
        </opml>
        """
        let opmlDoc = try MindMapInteropCodec.importWorkbook(from: Data(opmlXML.utf8), filename: "spec.opml")
        XCTAssertGreaterThanOrEqual(opmlDoc.nodes.count, 4)

        // 3. Markdown Outline import
        let mdOutline = """
        # 核心架构演进
        ## 导航瘦身 (5 图标)
        - 笔记 (Files)
        - 节点流图 (Node Flow)
        ## 视觉画布合并
        - MindMap ⇄ Diagram
        """
        let mdDoc = try MindMapInteropCodec.importWorkbook(from: Data(mdOutline.utf8), filename: "roadmap.md")
        XCTAssertEqual(mdDoc.rootNode?.title, "核心架构演进")
        XCTAssertGreaterThanOrEqual(mdDoc.nodes.count, 5)
    }

    // MARK: - 2. 120fps O(N) Layout Engine Stress Benchmark (180 Nodes × 7 Structures)

    func testLarge180NodeLayoutPerformanceAcrossAllSevenStructures() {
        var doc = MindMapDocument(title: "180-Node Stress Graph")
        let rootId = doc.rootNodeId
        for b in 0..<6 {
            let l1 = doc.addChildTopic(to: rootId, title: "Domain \(b)")
            for c in 0..<5 {
                let l2 = doc.addChildTopic(to: l1.id, title: "Module \(b).\(c)")
                for leaf in 0..<4 {
                    _ = doc.addChildTopic(to: l2.id, title: "Item \(b).\(c).\(leaf)")
                }
            }
        }
        XCTAssertGreaterThanOrEqual(doc.nodes.count, 150)

        // Warm up AppKit/CoreText font metrics once before measuring per-structure layout latency
        _ = MindMapTreeLayoutEngine.layout(
            document: doc,
            structureOverride: .mindMap,
            canvasSize: CGSize(width: 1600, height: 1000)
        )

        for structure in MindMapStructure.allCases {
            let t0 = CFAbsoluteTimeGetCurrent()
            let snapshot = MindMapTreeLayoutEngine.layout(
                document: doc,
                structureOverride: structure,
                canvasSize: CGSize(width: 1600, height: 1000)
            )
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

            XCTAssertEqual(snapshot.nodeFrames.count, doc.nodes.count)
            XCTAssertTrue(snapshot.worldBounds.width.isFinite && snapshot.worldBounds.height.isFinite)
            XCTAssertGreaterThan(snapshot.worldBounds.width, 100)
            XCTAssertLessThan(
                elapsedMs,
                200.0,
                "Structure \(structure.rawValue) layout for \(doc.nodes.count) nodes took \(elapsedMs)ms in Debug build"
            )
        }
    }

    // MARK: - 3. MindMap Theme Preset Palette Completeness

    func testMindMapThemePresetsHaveValidBranchPalettes() {
        XCTAssertGreaterThanOrEqual(MindMapThemePreset.allPresets.count, 8)
        for preset in MindMapThemePreset.allPresets {
            XCTAssertFalse(preset.displayName.isEmpty)
            XCTAssertGreaterThanOrEqual(preset.branchHexes.count, 5, "Preset \(preset.id) needs >= 5 branch colors")
            XCTAssertTrue(preset.centralFillLightHex.hasPrefix("#"))
            XCTAssertTrue(preset.centralFillDarkHex.hasPrefix("#"))
            XCTAssertTrue(preset.canvasLightHex.hasPrefix("#"))
            XCTAssertTrue(preset.canvasDarkHex.hasPrefix("#"))
        }
    }

    // MARK: - 4. Visual Canvas Studio Bidirectional MindMap <-> Draw.io Conversion & Default Pure-Canvas Store

    @MainActor
    func testMindMapToDrawioAndBackBidirectionalConversionAndPureCanvasDefaults() {
        let store = MindMapStudioStore()
        XCTAssertFalse(
            store.isFormatInspectorVisible,
            "MindMapStudioStore must hide the format inspector by default to preserve 100% pure canvas breathing room"
        )

        let boundNoteA = UUID()
        let boundNoteB = UUID()
        var sourceMap = MindMapDocument(
            title: "AI OS 视觉画布双向互转验证",
            structureRaw: MindMapStructure.logicChart.rawValue,
            themeId: "classicPaper"
        )
        let rootId = sourceMap.rootNodeId
        let gateway = sourceMap.addChildTopic(
            to: rootId,
            title: "Gateway 接入层",
            noteText: "QUIC 零拷贝帧路由"
        )
        let compute = sourceMap.addChildTopic(
            to: rootId,
            title: "推理调度核",
            noteText: "KV Cache 分页池"
        )
        if let gIdx = sourceMap.nodes.firstIndex(where: { $0.id == gateway.id }) {
            sourceMap.nodes[gIdx].linkedNoteId = boundNoteA
            sourceMap.nodes[gIdx].shapeHex = MindMapNodeShape.capsule.rawValue
        }
        if let cIdx = sourceMap.nodes.firstIndex(where: { $0.id == compute.id }) {
            sourceMap.nodes[cIdx].linkedNoteId = boundNoteB
            sourceMap.nodes[cIdx].shapeHex = MindMapNodeShape.diamond.rawValue
            sourceMap.nodes[cIdx].equationLatex = "L = \\sum_{i=1}^{N} w_i x_i"
        }
        sourceMap.annotations.boundaries.append(
            MindMapBoundary(rootNodeId: gateway.id, title: "边缘安全域")
        )
        sourceMap.annotations.relationships.append(
            MindMapRelationship(
                sourceNodeId: gateway.id,
                targetNodeId: compute.id,
                label: "异步背压信号"
            )
        )

        let compiled = MindMapInteropCodec.compileMindMapToDrawioXML(document: sourceMap)
        XCTAssertTrue(compiled.xml.contains("<mxfile"))
        XCTAssertEqual(compiled.nodeCount, 3)
        XCTAssertGreaterThanOrEqual(compiled.edgeCount, 3, "2 tree edges + 1 cross-branch relationship edge")
        XCTAssertEqual(Set(compiled.bindings.map(\.noteId)), Set([boundNoteA, boundNoteB]))

        let diagramId = UUID()
        let diagram = DrawioDiagram(
            id: diagramId,
            title: sourceMap.title,
            xmlContent: compiled.xml,
            nodeCount: compiled.nodeCount,
            edgeCount: compiled.edgeCount
        )
        let nodeBindings = compiled.bindings.map { item in
            DrawioNodeBinding(
                diagramId: diagramId,
                pageId: "page-1",
                cellId: item.cellId,
                cellLabel: item.label,
                noteId: item.noteId
            )
        }

        let roundTrippedMap = MindMapInteropCodec.compileDrawioDiagramToMindMap(
            diagram: diagram,
            bindings: nodeBindings
        )
        XCTAssertEqual(roundTrippedMap.nodes.count, 3, "Boundary container frame must not pollute topic node count")
        let extractedNoteIds = Set(roundTrippedMap.nodes.compactMap(\.linkedNoteId))
        XCTAssertEqual(extractedNoteIds, Set([boundNoteA, boundNoteB]))

        let computeRecovered = roundTrippedMap.nodes.first(where: { $0.linkedNoteId == boundNoteB })
        XCTAssertEqual(computeRecovered?.shapeHex, MindMapNodeShape.diamond.rawValue)
        XCTAssertEqual(computeRecovered?.equationLatex, "L = \\sum_{i=1}^{N} w_i x_i")
        XCTAssertEqual(roundTrippedMap.annotations.relationships.count, 1)
    }

    // MARK: - 5. Freeform Draw.io Clean-Canvas Tool Modes, Stencils & Semantic Palette Contrast

    func testFreeformDrawioToolModesQuickShapesAndSemanticPaletteContrast() {
        XCTAssertEqual(DrawioCanvasToolMode.allCases.count, 3)
        XCTAssertEqual(DrawioQuickShapeKind.allCases.count, 16)
        XCTAssertEqual(DrawioAlignAction.allCases.count, 8)
        XCTAssertEqual(DrawioEdgeRoutingKind.allCases.count, 3)
        XCTAssertEqual(DrawioSemanticStylePreset.curated.count, 8)

        func luminance(_ hex: String) -> Double {
            var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.hasPrefix("#") { clean.removeFirst() }
            guard clean.count == 6, let val = UInt32(clean, radix: 16) else { return 0 }
            func lin(_ byte: UInt32) -> Double {
                let c = Double(byte) / 255.0
                return c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * lin((val >> 16) & 0xFF) + 0.7152 * lin((val >> 8) & 0xFF) + 0.0722 * lin(val & 0xFF)
        }

        for preset in DrawioSemanticStylePreset.curated {
            let lFill = luminance(preset.fillHex)
            let lFont = luminance(preset.fontHex)
            let ratio = (max(lFill, lFont) + 0.05) / (min(lFill, lFont) + 0.05)
            XCTAssertGreaterThan(
                ratio,
                4.5,
                "DrawioSemanticStylePreset '\(preset.id)' must satisfy WCAG AA 4.5:1 text contrast on its fill (got \(ratio))"
            )
        }
    }
}
