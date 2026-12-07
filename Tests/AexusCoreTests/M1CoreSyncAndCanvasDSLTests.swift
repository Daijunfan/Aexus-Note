import XCTest
import Compression
@testable import AexusCore

final class M1CoreSyncAndCanvasDSLTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusM1Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testCustomAttachmentsRootValidationAndTraversalProtection() throws {
        let customAttDir = tempDir.appendingPathComponent("CustomAtt", isDirectory: true)
        let store = AttachmentStore(baseURL: tempDir, attachmentsRootURL: customAttDir)
        let noteId = UUID()
        let payload = Data("hello attachment".utf8)
        let att = try store.saveData(payload, noteId: noteId, filename: "test.txt")

        XCTAssertTrue(att.relativePath.hasPrefix("Attachments/\(noteId.uuidString)/"))
        let resolved = try store.validatedFileURL(relativePath: att.relativePath)
        XCTAssertTrue(resolved.path.hasPrefix(customAttDir.standardizedFileURL.resolvingSymlinksInPath().path))
        XCTAssertEqual(try store.readData(for: att), payload)

        XCTAssertThrowsError(try store.validatedFileURL(relativePath: "../escape.txt"))
        XCTAssertThrowsError(try store.validatedFileURL(relativePath: "Attachments/../../etc/passwd"))
        XCTAssertThrowsError(try store.validatedFileURL(relativePath: "/etc/passwd"))
        XCTAssertThrowsError(try store.validatedFileURL(relativePath: "Attachments"))
    }

    func testDatabaseDataVersionIntegrityCheckAndFetchVersionById() throws {
        let dbURL = tempDir.appendingPathComponent("sync_test.sqlite")
        let db1 = try DatabaseManager(databaseURL: dbURL)
        let db2 = try DatabaseManager(databaseURL: dbURL)
        let coordinator = DatabaseSyncCoordinator()
        coordinator.resetTracking(forDatabasePath: dbURL.path)

        XCTAssertEqual(try db1.integrityCheck().lowercased(), "ok")
        XCTAssertFalse(try coordinator.consumeExternalMutationIfNeeded(on: db1))

        let repo2 = NoteRepository(database: db2, attachmentStore: AttachmentStore(baseURL: tempDir))
        let note = try repo2.createNote(title: "Versioned Note")
        let snap = try repo2.createVersionSnapshot(for: note.id, reason: "Checkpoint")

        // External write on db2 must advance PRAGMA data_version seen by db1
        XCTAssertTrue(try coordinator.consumeExternalMutationIfNeeded(on: db1))
        XCTAssertFalse(try coordinator.consumeExternalMutationIfNeeded(on: db1))

        let repo1 = NoteRepository(database: db1, attachmentStore: AttachmentStore(baseURL: tempDir))
        let fetchedSnap = try repo1.fetchVersion(id: snap.id)
        XCTAssertEqual(fetchedSnap?.id, snap.id)
        XCTAssertEqual(fetchedSnap?.reason, "Checkpoint")
        XCTAssertNil(try repo1.fetchVersion(id: UUID()))
    }

    func testCanvasDSLParseDiagnosticsAndIdempotentFormatting() throws {
        let invalidDSL = """
        aexus-canvas v1
        kind: diagram
        title: "Broken"
        group g1 "Layer" {
          node n1 "Node A"
          edge n1 -> missing_node : "bad"
        """
        if case .success = AexusCanvasDSL.parse(invalidDSL) {
            XCTFail("Expected parse failure for unclosed brace & dangling edge")
        } else if case .failure(let diags) = AexusCanvasDSL.parse(invalidDSL) {
            XCTAssertTrue(diags.contains { $0.message.contains("Unclosed block") && $0.line == 4 })
            XCTAssertTrue(diags.contains { $0.message.contains("missing_node") && $0.line == 6 })
        }

        // Duplicate ID diagnostic
        let dupDSL = """
        aexus-canvas v1
        kind: mindmap
        - "Root" [id:root]
          - "Child" [id:root]
        """
        if case .failure(let diags) = AexusCanvasDSL.parse(dupDSL) {
            XCTAssertTrue(diags.contains { $0.message.contains("Duplicate identifier") && $0.line == 4 })
        } else {
            XCTFail("Expected duplicate ID error")
        }

        // All 9 templates parse and format idempotently
        for tpl in AexusCanvasDSL.availableTemplates() {
            let res = AexusCanvasDSL.applyTemplate(tpl.rawValue, variables: ["title": "Demo \(tpl.rawValue)"])
            let doc = try res.get()
            let formattedOnce = AexusCanvasDSL.format(doc)
            let reparsed = try AexusCanvasDSL.parse(formattedOnce).get()
            let formattedTwice = AexusCanvasDSL.format(reparsed)
            XCTAssertEqual(formattedOnce, formattedTwice, "Formatter must be idempotent for \(tpl.rawValue)")
            let svg = AexusCanvasDSL.renderSVG(reparsed, isDark: false)
            XCTAssertTrue(svg.contains("<svg"))
            XCTAssertTrue(svg.contains("</svg>"))
        }
    }

    func testCanvasAnnotationsKeepDefaultsAndEscapedSeparators() throws {
        let input = #"""
        aexus-canvas v1
        kind: mindmap
        - "Root" [id:root, note:[[甲,乙 | 丁]]]
          - "Child" [id:child, tag:"a,\"b|c\""]
        boundary b nodes:[child] [root:root, dashed:0]
        summary s parent:root nodes:[child]
        """#
        let doc = try AexusCanvasDSL.parse(input).get()
        XCTAssertEqual(doc.nodes.first?.linkedNoteTitle, "甲,乙 | 丁")
        let child = try XCTUnwrap(doc.nodes.first?.children.first)
        XCTAssertEqual(child.id, "child")
        XCTAssertEqual(child.labels, [#"a,"b|c""#])
        let boundary = try XCTUnwrap(doc.boundaries.first)
        XCTAssertEqual(boundary.title, "Boundary")
        XCTAssertEqual(boundary.rootNodeId, "root")
        XCTAssertFalse(boundary.isDashed)
        let summary = try XCTUnwrap(doc.summaries.first)
        XCTAssertEqual(summary.title, "Summary")
        XCTAssertEqual(summary.parentNodeId, "root")
        XCTAssertEqual(summary.targetNodeIds, ["child"])
    }

    func testCanvasDSLMindMapAndDrawioRoundTripAndDiff() throws {
        let noteUUID = UUID()
        let studyDocUUID = UUID()
        let excerptUUID = UUID()
        let blockPageUUID = UUID()

        let mmText = """
        aexus-canvas v1
        kind: mindmap
        title: "Research Map"
        direction: LR
        structure: logicChart

        - "Thesis" [id:11111111-1111-4111-8111-111111111111, marker:star, note:[[Main Thesis]] | noteId:\(noteUUID.uuidString), studyDocId:\(studyDocUUID.uuidString), excerptId:\(excerptUUID.uuidString), blockPageId:\(blockPageUUID.uuidString)]
          > Supporting note body
          >> "Verbatim quote from paper" [page:4]
          - "Experiment" [id:22222222-2222-4222-8222-222222222222, start:2026-11-28, end:2026-12-02, progress:50, assignee:"Alice"]

        floating "Side Idea" [id:33333333-3333-4333-8333-333333333333, x:320, y:-120]

        boundary b1 "Core" nodes:[22222222-2222-4222-8222-222222222222] [color:#3B82F6, dashed:true]
        summary s1 "Summary" parent:11111111-1111-4111-8111-111111111111 nodes:[22222222-2222-4222-8222-222222222222] [color:#8B5CF6]
        link 22222222-2222-4222-8222-222222222222 -> 33333333-3333-4333-8333-333333333333 : "inspires" [color:#F97316, dashed:true]
        """

        let parsedMM = try AexusCanvasDSL.parse(mmText).get()
        let jsonData = AexusCanvasDSL.toMindMapJSON(parsedMM)
        let roundTrippedMM = try AexusCanvasDSL.parseMindMapJSON(jsonData)

        XCTAssertEqual(roundTrippedMM.structure, .logicChart)
        XCTAssertEqual(roundTrippedMM.boundaries.count, 1)
        XCTAssertEqual(roundTrippedMM.summaries.count, 1)
        XCTAssertEqual(roundTrippedMM.edges.count, 1)
        let root = try XCTUnwrap(roundTrippedMM.nodes.first)
        XCTAssertEqual(root.linkedNoteId, noteUUID)
        XCTAssertEqual(root.linkedStudyDocumentId, studyDocUUID)
        XCTAssertEqual(root.linkedStudyExcerptId, excerptUUID)
        XCTAssertEqual(root.linkedBlockPageId, blockPageUUID)
        XCTAssertEqual(root.quoteText, "Verbatim quote from paper")
        XCTAssertEqual(root.sourcePageIndex, 4)

        // Convert MindMap -> Diagram -> Draw.io XML -> DSL
        let diagram = AexusCanvasDSL.convert(roundTrippedMM, to: .diagram)
        let xml = AexusCanvasDSL.toDrawioXML(diagram)
        XCTAssertTrue(xml.contains("<mxfile"))
        XCTAssertTrue(xml.contains("aexusNoteId=\"\(noteUUID.uuidString)\""))

        let fromXML = AexusCanvasDSL.fromDrawioXML(xml)
        XCTAssertEqual(fromXML.kind, .diagram)
        XCTAssertEqual(fromXML.nodes.count, diagram.nodes.count)

        // Nested group & multi-page Draw.io XML round-trip
        let nestedDiagramDSL = """
        aexus-canvas v1
        kind: diagram
        title: "Multi-Page Arch"
        direction: LR

        page p1 "Overview" {
          group g_outer "Outer" [x:40, y:40, w:500, h:280, fill:#EFF6FF, stroke:#2563EB] {
            group g_inner "Inner" [x:20, y:44, w:240, h:180, fill:#ECFDF5, stroke:#059669] {
              node n_api "API" [x:20, y:40, w:160, h:60, noteId:\(noteUUID.uuidString)]
            }
          }
          node n_cli "CLI" [x:600, y:100, w:160, h:60]
          edge n_api -> n_cli : "calls" [arrow:block]
        }

        page p2 "Detail" {
          node n_detail "Detail Node" [x:80, y:80, w:180, h:64]
        }
        """
        let parsedNested = try AexusCanvasDSL.parse(nestedDiagramDSL).get()
        let nestedXML = AexusCanvasDSL.toDrawioXML(parsedNested)
        let reparsedXML = AexusCanvasDSL.fromDrawioXML(nestedXML)
        XCTAssertEqual(reparsedXML.pages.count, 2)
        XCTAssertEqual(reparsedXML.groups.count, 2)
        XCTAssertEqual(reparsedXML.nodes.first(where: { $0.id == "n_api" })?.parentId, "g_inner")
        XCTAssertEqual(reparsedXML.nodes.first(where: { $0.id == "n_api" })?.linkedNoteId, noteUUID)

        // Structural diff
        var modified = parsedNested
        modified.nodes[0].title = "API v2"
        let diff = AexusCanvasDSL.diff(parsedNested, modified)
        XCTAssertFalse(diff.isEmpty)
        XCTAssertTrue(diff.modifiedNodeIds.contains("n_api"))
    }

    func testNestedGroupAndArchitectureDrawioXMLAndSVGRoundTripCoordinates() throws {
        // 1. Hand-authored nested DSL -> XML1 -> DSL -> XML2 coordinate invariance + SVG absolute placement
        let nestedDSL = """
        aexus-canvas v1
        kind: diagram
        title: "Nested Coords"
        direction: LR

        group g_outer "Outer" [x:100, y:100, w:500, h:400] {
          group g_inner "Inner" [x:40, y:60, w:300, h:220] {
            node n_in "Inside" [x:20, y:30, w:140, h:60]
          }
        }
        """
        let parsed = try AexusCanvasDSL.parse(nestedDSL).get()
        let xml1 = AexusCanvasDSL.toDrawioXML(parsed)
        let fromXML = AexusCanvasDSL.fromDrawioXML(xml1)
        let xml2 = AexusCanvasDSL.toDrawioXML(fromXML)

        XCTAssertEqual(xml1, xml2)
        let gOuter = try XCTUnwrap(fromXML.groups.first(where: { $0.id == "g_outer" }))
        let gInner = try XCTUnwrap(fromXML.groups.first(where: { $0.id == "g_inner" }))
        let nIn = try XCTUnwrap(fromXML.nodes.first(where: { $0.id == "n_in" }))
        XCTAssertEqual(gOuter.frame, CanvasDSLRect(x: 100, y: 100, width: 500, height: 400))
        XCTAssertEqual(gInner.frame, CanvasDSLRect(x: 40, y: 60, width: 300, height: 220))
        XCTAssertEqual(nIn.frame, CanvasDSLRect(x: 20, y: 30, width: 140, height: 60))

        let svg = AexusCanvasDSL.renderSVG(fromXML)
        XCTAssertTrue(svg.contains("<rect x=\"100\" y=\"100\" width=\"500\" height=\"400\""))
        XCTAssertTrue(svg.contains("<rect x=\"140\" y=\"160\" width=\"300\" height=\"220\""))
        XCTAssertTrue(svg.contains("<rect x=\"160\" y=\"190\" width=\"140\" height=\"60\""))

        // 2. Architecture template XML1 -> fromDrawioXML -> XML2 invariance
        let arch = try AexusCanvasDSL.applyTemplate("architecture").get()
        let archXML1 = AexusCanvasDSL.toDrawioXML(arch)
        let archFromXML = AexusCanvasDSL.fromDrawioXML(archXML1)
        let archXML2 = AexusCanvasDSL.toDrawioXML(archFromXML)
        XCTAssertEqual(archXML1, archXML2)

        // 3. Auto-laid-out nested groups (frame == nil) yield strictly positive parent-relative coords inside enclosing group
        let autoNestedDSL = """
        aexus-canvas v1
        kind: diagram
        title: "Nested Auto"
        direction: LR

        group g_outer "Outer" {
          group g_inner "Inner" {
            node n_a "Alpha"
            node n_b "Beta"
          }
        }
        """
        let autoParsed = try AexusCanvasDSL.parse(autoNestedDSL).get()
        let autoXML = AexusCanvasDSL.toDrawioXML(autoParsed)
        let autoBack = AexusCanvasDSL.fromDrawioXML(autoXML)
        let autoOuter = try XCTUnwrap(autoBack.groups.first(where: { $0.id == "g_outer" })?.frame)
        let autoInner = try XCTUnwrap(autoBack.groups.first(where: { $0.id == "g_inner" })?.frame)
        let autoA = try XCTUnwrap(autoBack.nodes.first(where: { $0.id == "n_a" })?.frame)
        let autoB = try XCTUnwrap(autoBack.nodes.first(where: { $0.id == "n_b" })?.frame)
        XCTAssertGreaterThan(autoInner.x, 0)
        XCTAssertGreaterThan(autoInner.y, 0)
        XCTAssertLessThanOrEqual(autoInner.x + autoInner.width, autoOuter.width)
        XCTAssertLessThanOrEqual(autoInner.y + autoInner.height, autoOuter.height)
        XCTAssertGreaterThan(autoA.x, 0)
        XCTAssertGreaterThan(autoA.y, 0)
        XCTAssertLessThanOrEqual(autoA.x + autoA.width, autoInner.width)
        XCTAssertLessThanOrEqual(autoA.y + autoA.height, autoInner.height)
        XCTAssertGreaterThan(autoB.y, autoA.y)
    }

    func testCanvasDSLParserAndRoundTripEdgeCases() throws {
        // 1. Group & Edge <...> label preservation through Draw.io XML
        let specialLabelsDSL = """
        aexus-canvas v1
        kind: diagram
        title: "Special Labels"
        direction: LR

        group g1 "Group <Tag> & \\"Q\\" \\\\B 中文" {
          node n1 "Node <Alpha>" [x:20, y:40, w:160, h:60]
          node n2 "Node <Beta>" [x:240, y:40, w:160, h:60]
        }
        edge n1 -> n2 : "if x < y && y > z \\"ok\\"" [arrow:block]
        """
        let parsedSpecial = try AexusCanvasDSL.parse(specialLabelsDSL).get()
        let xml = AexusCanvasDSL.toDrawioXML(parsedSpecial)
        let roundTripped = AexusCanvasDSL.fromDrawioXML(xml)
        XCTAssertEqual(roundTripped.groups.first?.label, "Group <Tag> & \"Q\" \\B 中文")
        XCTAssertEqual(roundTripped.edges.first?.label, "if x < y && y > z \"ok\"")

        // 2. boundary & summary without trailing [...]
        let mmNoTrailingAttrs = """
        aexus-canvas v1
        kind: mindmap
        title: "Boundary Summary"
        direction: LR

        - "Root" [id:root]
          - "Child 1" [id:c1]
          - "Child 2" [id:c2]

        boundary b1 "Group AB" nodes:[c1, c2]
        summary s1 "Sum AB" parent:root nodes:[c1, c2]
        """
        let parsedBS = try AexusCanvasDSL.parse(mmNoTrailingAttrs).get()
        XCTAssertEqual(parsedBS.boundaries.count, 1)
        XCTAssertEqual(parsedBS.boundaries.first?.nodeIds, ["c1", "c2"])
        XCTAssertEqual(parsedBS.summaries.count, 1)
        XCTAssertEqual(parsedBS.summaries.first?.parentNodeId, "root")
        XCTAssertEqual(parsedBS.summaries.first?.targetNodeIds, ["c1", "c2"])

        // 3. linkedNoteTitle containing | and [ ]
        let noteId = UUID()
        for weirdTitle in ["Spec [v1] | Draft", "Trailing [0]", "Double ]] | Pipe"] {
            let doc = CanvasDSLDocument(
                kind: .mindmap,
                title: "Link Title",
                nodes: [
                    CanvasDSLNode(
                        id: "r",
                        title: "Root",
                        linkedNoteId: noteId,
                        linkedNoteTitle: weirdTitle
                    )
                ]
            )
            let formatted = AexusCanvasDSL.format(doc)
            let reparsed = try AexusCanvasDSL.parse(formatted).get()
            XCTAssertEqual(reparsed.nodes.first?.linkedNoteTitle, weirdTitle)
            XCTAssertEqual(reparsed.nodes.first?.linkedNoteId, noteId)
        }

        // 4. diff detects MindMap styling headers
        let d1 = CanvasDSLDocument(kind: .mindmap, title: "Style", nodes: [CanvasDSLNode(id: "r", title: "Root")])
        var d2 = d1
        d2.lineStyleRaw = "uniform"
        d2.branchColorModeRaw = "monochrome"
        d2.numberingStyleRaw = "numeric"
        let styleDiff = AexusCanvasDSL.diff(d1, d2)
        XCTAssertFalse(styleDiff.isEmpty)
        XCTAssertEqual(styleDiff.headerChanges.count, 3)

        // 5. Mismatched MindMap sibling indentation (0 -> 4 -> 2) emits error diagnostic
        let badIndentDSL = """
        aexus-canvas v1
        kind: mindmap
        - "Root" [id:root]
            - "Child" [id:c1]
          - "Mismatched" [id:c2]
        """
        if case .success = AexusCanvasDSL.parse(badIndentDSL) {
            XCTFail("Expected indentation error for 0 -> 4 -> 2")
        } else if case .failure(let diags) = AexusCanvasDSL.parse(badIndentDSL) {
            XCTAssertTrue(diags.contains { $0.severity == .error && $0.line == 5 })
        }

        // 6. drawioDiagram CrossLinkEntityKind & AexusEntityURI
        XCTAssertEqual(CrossLinkEntityKind.parse("drawio"), .drawioDiagram)
        XCTAssertEqual(CrossLinkEntityKind.parse("drawio_diagram"), .drawioDiagram)
        let uri = AexusEntityURI.parse("aexus://drawioDiagram/\(noteId.uuidString)")
        XCTAssertEqual(uri?.kind, .drawioDiagram)
        XCTAssertEqual(uri?.entityId, noteId)

        // 7. Unquoted topic title containing [WIP] succeeds while invalid quoted attribute still fails
        let wipDSL = """
        aexus-canvas v1
        kind: mindmap
        title: "WIP Test"

        - Root [id:r]
          - Task [WIP]
          - Feature [Draft] [id:f1]
        """
        let wipDoc = try AexusCanvasDSL.parse(wipDSL).get()
        XCTAssertEqual(wipDoc.nodes.first?.children.map(\.title), ["Task [WIP]", "Feature [Draft]"])
        XCTAssertEqual(wipDoc.nodes.first?.children.last?.id, "f1")

        let badAttrQuotedDSL = """
        aexus-canvas v1
        kind: mindmap
        - "Task" [bad_attr]
        """
        if case .success = AexusCanvasDSL.parse(badAttrQuotedDSL) {
            XCTFail("Expected quoted topic with invalid [bad_attr] to fail")
        }

        // 8. Compressed Draw.io <diagram> payload inflates authentically; corrupt payload throws
        let innerModelXML = """
        <mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><mxCell id="c1" value="Compressed Node" style="rounded=1;" vertex="1" parent="1"><mxGeometry x="40" y="60" width="160" height="50" as="geometry"/></mxCell></root></mxGraphModel>
        """
        let encodedPayload = innerModelXML.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? innerModelXML
        let rawBytes = Data(encodedPayload.utf8)
        let dstCapacity = rawBytes.count * 2 + 512
        var dst = Data(count: dstCapacity)
        let encodedCount = dst.withUnsafeMutableBytes { dstPtr in
            rawBytes.withUnsafeBytes { srcPtr in
                compression_encode_buffer(
                    dstPtr.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    dstCapacity,
                    srcPtr.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    rawBytes.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        XCTAssertGreaterThan(encodedCount, 0)
        let b64 = dst.prefix(encodedCount).base64EncodedString()
        let compressedDrawioXML = "<mxfile><diagram id=\"p1\" name=\"Compressed Page\">\(b64)</diagram></mxfile>"
        let parsedCompressed = try AexusCanvasDSL.parseDrawioXML(compressedDrawioXML)
        XCTAssertEqual(parsedCompressed.nodes.count, 1)
        XCTAssertEqual(parsedCompressed.nodes.first?.title, "Compressed Node")

        let corruptCompressedXML = "<mxfile><diagram id=\"p1\" name=\"Corrupt\">eJzLSM3JyQcABJgB8Q==</diagram></mxfile>"
        XCTAssertThrowsError(try AexusCanvasDSL.parseDrawioXML(corruptCompressedXML))
    }

    func testMultiPageDrawioDuplicateIDsDisambiguationAndConvertToMindMapAndSVG() throws {
        let multiPageXML = """
        <mxfile>
          <diagram id="p1" name="Page One">
            <mxGraphModel>
              <root>
                <mxCell id="0"/>
                <mxCell id="1" parent="0"/>
                <mxCell id="g1" value="Cluster One" style="swimlane;" vertex="1" parent="1">
                  <mxGeometry x="40" y="40" width="320" height="200" as="geometry"/>
                </mxCell>
                <mxCell id="n1" value="Node P1 A" style="rounded=1;" vertex="1" parent="g1">
                  <mxGeometry x="20" y="40" width="120" height="50" as="geometry"/>
                </mxCell>
                <mxCell id="n2" value="Node P1 B" style="rounded=1;" vertex="1" parent="g1">
                  <mxGeometry x="160" y="40" width="120" height="50" as="geometry"/>
                </mxCell>
                <mxCell id="e1" value="flow1" style="edgeStyle=orthogonalEdgeStyle;" edge="1" parent="1" source="n1" target="n2">
                  <mxGeometry relative="1" as="geometry"/>
                </mxCell>
              </root>
            </mxGraphModel>
          </diagram>
          <diagram id="p2" name="Page Two">
            <mxGraphModel>
              <root>
                <mxCell id="0"/>
                <mxCell id="1" parent="0"/>
                <mxCell id="g1" value="Cluster Two" style="swimlane;" vertex="1" parent="1">
                  <mxGeometry x="60" y="60" width="320" height="200" as="geometry"/>
                </mxCell>
                <mxCell id="n1" value="Node P2 A" style="rounded=1;" vertex="1" parent="g1">
                  <mxGeometry x="20" y="40" width="120" height="50" as="geometry"/>
                </mxCell>
                <mxCell id="n2" value="Node P2 B" style="rounded=1;" vertex="1" parent="g1">
                  <mxGeometry x="160" y="40" width="120" height="50" as="geometry"/>
                </mxCell>
                <mxCell id="e1" value="flow2" style="edgeStyle=orthogonalEdgeStyle;" edge="1" parent="1" source="n1" target="n2">
                  <mxGeometry relative="1" as="geometry"/>
                </mxCell>
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """

        let doc = try AexusCanvasDSL.parseDrawioXML(multiPageXML)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.groups.count, 2)
        XCTAssertEqual(doc.nodes.count, 4)
        XCTAssertEqual(doc.edges.count, 2)

        // All group and node IDs must be globally unique across pages
        XCTAssertEqual(Set(doc.groups.map(\.id)).count, 2)
        XCTAssertEqual(Set(doc.nodes.map(\.id)).count, 4)
        XCTAssertEqual(Set(doc.groups.map(\.id) + doc.nodes.map(\.id)).count, 6)

        // Page 2 nodes and edges must point to Page 2's disambiguated group & nodes
        let p2Group = try XCTUnwrap(doc.groups.first(where: { $0.pageId == "p2" }))
        let p2Nodes = doc.nodes.filter { $0.pageId == "p2" }
        XCTAssertEqual(p2Nodes.count, 2)
        XCTAssertTrue(p2Nodes.allSatisfy { $0.parentId == p2Group.id })
        let p2Edge = try XCTUnwrap(doc.edges.first(where: { $0.pageId == "p2" }))
        XCTAssertTrue(Set(p2Nodes.map(\.id)).contains(p2Edge.sourceId))
        XCTAssertTrue(Set(p2Nodes.map(\.id)).contains(p2Edge.targetId))

        // Formatting must produce valid parseable DSL without duplicate identifier errors
        let formatted = AexusCanvasDSL.format(doc)
        let reparsed = try AexusCanvasDSL.parse(formatted).get()
        XCTAssertEqual(reparsed.groups.count, 2)

        // Convert to mindmap without SIGTRAP and render SVG for both
        let mindmapDoc = AexusCanvasDSL.convert(doc, to: .mindmap)
        XCTAssertEqual(mindmapDoc.kind, .mindmap)
        XCTAssertEqual(mindmapDoc.boundaries.count, 2)
        XCTAssertEqual(Set(mindmapDoc.boundaries.map(\.title)), ["Cluster One", "Cluster Two"])

        let diagramSVG = AexusCanvasDSL.renderSVG(doc)
        let mindmapSVG = AexusCanvasDSL.renderSVG(mindmapDoc)
        XCTAssertTrue(diagramSVG.contains("<svg") && diagramSVG.contains("</svg>"))
        XCTAssertTrue(mindmapSVG.contains("<svg") && mindmapSVG.contains("</svg>"))

        // Also check sanitizeIdentifier collision on same page ("g 1" vs "g/1")
        let sanitizeCollisionXML = """
        <mxfile><diagram id="p1" name="SamePage">
          <mxGraphModel><root>
            <mxCell id="0"/><mxCell id="1" parent="0"/>
            <mxCell id="g 1" value="Group Space" style="swimlane;" vertex="1" parent="1"/>
            <mxCell id="g/1" value="Group Slash" style="swimlane;" vertex="1" parent="1"/>
            <mxCell id="c1" value="Child" vertex="1" parent="g/1"/>
          </root></mxGraphModel>
        </diagram></mxfile>
        """
        let collisionDoc = try AexusCanvasDSL.parseDrawioXML(sanitizeCollisionXML)
        XCTAssertEqual(collisionDoc.groups.count, 2)
        XCTAssertEqual(Set(collisionDoc.groups.map(\.id)).count, 2)
        let slashGroup = try XCTUnwrap(collisionDoc.groups.first(where: { $0.label == "Group Slash" }))
        XCTAssertEqual(collisionDoc.nodes.first?.parentId, slashGroup.id)
    }

    func testZlibWrappedDrawioPayloadInflatesAndCorruptChecksumsThrow() throws {
        let innerModelXML = """
        <mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/><mxCell id="z1" value="Zlib Wrapped Node" style="rounded=1;" vertex="1" parent="1"><mxGeometry x="20" y="30" width="150" height="50" as="geometry"/></mxCell></root></mxGraphModel>
        """
        let encodedPayload = innerModelXML.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? innerModelXML
        let rawBytes = Data(encodedPayload.utf8)

        // Raw deflate stream
        let dstCapacity = rawBytes.count * 2 + 512
        var dst = Data(count: dstCapacity)
        let encodedCount = dst.withUnsafeMutableBytes { dstPtr in
            rawBytes.withUnsafeBytes { srcPtr in
                compression_encode_buffer(
                    dstPtr.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    dstCapacity,
                    srcPtr.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    rawBytes.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        XCTAssertGreaterThan(encodedCount, 0)

        // Wrap with RFC 1950 zlib header (0x78 0x9C) + big-endian Adler-32 trailer
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        for b in rawBytes {
            s1 = (s1 + UInt32(b)) % 65521
            s2 = (s2 + s1) % 65521
        }
        let adler = (s2 << 16) | s1
        var zlibWrapped = Data([0x78, 0x9C])
        zlibWrapped.append(dst.prefix(encodedCount))
        zlibWrapped.append(contentsOf: [
            UInt8((adler >> 24) & 0xFF),
            UInt8((adler >> 16) & 0xFF),
            UInt8((adler >> 8) & 0xFF),
            UInt8(adler & 0xFF)
        ])

        let zlibXML = "<mxfile><diagram id=\"zpage\" name=\"Zlib Page\">\(zlibWrapped.base64EncodedString())</diagram></mxfile>"
        let parsed = try AexusCanvasDSL.parseDrawioXML(zlibXML)
        XCTAssertEqual(parsed.nodes.count, 1)
        XCTAssertEqual(parsed.nodes.first?.title, "Zlib Wrapped Node")

        // Corrupting trailer Adler-32 byte must throw
        var badTrailer = zlibWrapped
        badTrailer[badTrailer.count - 1] ^= 0xFF
        let badChecksumXML = "<mxfile><diagram id=\"zpage\" name=\"Bad Adler\">\(badTrailer.base64EncodedString())</diagram></mxfile>"
        XCTAssertThrowsError(try AexusCanvasDSL.parseDrawioXML(badChecksumXML))

        // Corrupt non-XML payload must throw
        let corruptXML = "<mxfile><diagram id=\"p1\" name=\"Corrupt\">eJzLSM3JyQcABJgB8Q==</diagram></mxfile>"
        XCTAssertThrowsError(try AexusCanvasDSL.parseDrawioXML(corruptXML))
    }

    func testCLICanvasUpdateXMLRejectsCorruptPayloadAndPreservesNodeCount() throws {
        let testBundleDir = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let candidateBins = [
            testBundleDir.appendingPathComponent("aexus"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(".build/arm64-apple-macosx/debug/aexus")
        ]
        guard let cliURL = candidateBins.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw XCTSkip("aexus CLI binary not built yet in \(testBundleDir.path)")
        }

        let dbURL = tempDir.appendingPathComponent("cli_probe.sqlite")
        let attURL = tempDir.appendingPathComponent("cli_att", isDirectory: true)

        func runCLI(_ args: [String], stdin: String? = nil) throws -> (exitCode: Int32, stdout: String, stderr: String) {
            let proc = Process()
            proc.executableURL = cliURL
            proc.arguments = ["--db", dbURL.path, "--attachments", attURL.path] + args
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            if let stdin {
                let inPipe = Pipe()
                proc.standardInput = inPipe
                try proc.run()
                inPipe.fileHandleForWriting.write(Data(stdin.utf8))
                try inPipe.fileHandleForWriting.close()
            } else {
                try proc.run()
            }
            proc.waitUntilExit()
            let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return (proc.terminationStatus, stdout, stderr)
        }

        let createRes = try runCLI(["canvas", "create", "--kind", "diagram", "--title", "KeepMe", "--json"])
        XCTAssertEqual(createRes.exitCode, 0, createRes.stderr)
        let createObj = try JSONSerialization.jsonObject(with: Data(createRes.stdout.utf8)) as? [String: Any]
        let createData = createObj?["data"] as? [String: Any]
        let diagramId = try XCTUnwrap(createData?["id"] as? String)

        let seedDSL = "aexus-canvas v1\nkind: diagram\nnode a \"Alpha\"\n"
        let seedRes = try runCLI(["canvas", "update", diagramId, "--dsl", "-", "--json"], stdin: seedDSL)
        XCTAssertEqual(seedRes.exitCode, 0, seedRes.stderr)

        let corruptXML = "<mxfile><diagram id=\"p1\" name=\"Page-1\">eJzLSM3JyQcABJgB8Q==</diagram></mxfile>"
        let badUpdate = try runCLI(["canvas", "update", diagramId, "--xml", "-", "--json"], stdin: corruptXML)
        XCTAssertEqual(badUpdate.exitCode, 2, "Corrupt compressed XML must fail with usage exit code 2")

        let getRes = try runCLI(["canvas", "get", diagramId, "--json"])
        XCTAssertEqual(getRes.exitCode, 0, getRes.stderr)
        let getObj = try JSONSerialization.jsonObject(with: Data(getRes.stdout.utf8)) as? [String: Any]
        let getData = getObj?["data"] as? [String: Any]
        let getNodes = getData?["nodes"] as? [[String: Any]]
        XCTAssertEqual(getNodes?.count, 1, "Failed update --xml must preserve existing nodes")
        XCTAssertEqual(getNodes?.first?["title"] as? String, "Alpha")

        let listRes = try runCLI(["canvas", "list", "--kind", "diagram", "--json"])
        XCTAssertEqual(listRes.exitCode, 0, listRes.stderr)
        let listObj = try JSONSerialization.jsonObject(with: Data(listRes.stdout.utf8)) as? [String: Any]
        let listItems = listObj?["data"] as? [[String: Any]]
        let matching = listItems?.first(where: { ($0["id"] as? String) == diagramId })
        XCTAssertEqual(matching?["nodeCount"] as? Int, 1, "Failed update --xml must preserve existing nodeCount=1")
    }
}
