import XCTest
import SQLite3
@testable import AexusCore

final class DrawioStorageAndCompilerTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var noteRepo: NoteRepository!
    private var drawioRepo: DrawioRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusDrawioCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("test.sqlite"))
        noteRepo = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: tempDir))
        drawioRepo = DrawioRepository(database: db)
    }

    override func tearDownWithError() throws {
        drawioRepo = nil
        noteRepo = nil
        db = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testSchemaV3ToV4MigrationAndDrawioCRUDWithReverseBacklinks() throws {
        XCTAssertEqual(try db.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)

        let folder = try noteRepo.createFolder(name: "Architecture")
        let noteA = try noteRepo.createNote(inFolder: folder.id, title: "Orchestrator")
        let noteB = try noteRepo.createNote(inFolder: folder.id, title: "Worker Pool")

        let diagram = try drawioRepo.createDiagram(
            title: "ADE Blueprint",
            folderId: folder.id,
            icon: "flowchart",
            accentHex: "#F08705"
        )
        XCTAssertTrue(diagram.autoBindNewNodes)
        XCTAssertTrue(diagram.syncEdgesToNoteLinks)

        let bindings = [
            DrawioNodeBinding(diagramId: diagram.id, pageId: "p1", pageName: "Overview", cellId: "c1", cellLabel: "Orchestrator", noteId: noteA.id),
            DrawioNodeBinding(diagramId: diagram.id, pageId: "p1", pageName: "Overview", cellId: "c2", cellLabel: "Worker Pool", noteId: noteB.id)
        ]
        try drawioRepo.saveDiagramSnapshotAndBindings(
            diagramId: diagram.id,
            xmlContent: "<mxfile><diagram id=\"p1\" name=\"Overview\"/></mxfile>",
            svgPreview: "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"60\"></svg>",
            nodeCount: 2,
            edgeCount: 1,
            pageCount: 1,
            bindings: bindings
        )

        let backlinksA = try drawioRepo.fetchDiagramBacklinks(forNote: noteA.id)
        XCTAssertEqual(backlinksA.count, 1)
        XCTAssertEqual(backlinksA.first?.diagramId, diagram.id)
        XCTAssertEqual(backlinksA.first?.diagramTitle, "ADE Blueprint")
        XCTAssertEqual(backlinksA.first?.cellId, "c1")
        XCTAssertNotNil(backlinksA.first?.svgPreview)

        let copy = try drawioRepo.duplicateDiagram(id: diagram.id)
        XCTAssertNotEqual(copy.id, diagram.id)
        // Duplicating a diagram strips 1:1 aexusNoteId attributes so edits in the copy never mutate original bound notes
        XCTAssertEqual(try drawioRepo.fetchBindings(forDiagram: copy.id).count, 0)
        XCTAssertFalse(copy.xmlContent.contains("aexusNoteId"))
        XCTAssertEqual(try drawioRepo.fetchDiagramBacklinks(forNote: noteA.id).count, 1)

        // Verify cross-diagram permanent note deletion scrubs both bindings AND xml_content across inactive diagrams
        let diagram2 = try drawioRepo.createDiagram(
            title: "Secondary Diagram",
            folderId: folder.id,
            xmlContent: "<mxfile><diagram id=\"p1\"><mxGraphModel><root><mxCell id=\"0\"/><mxCell id=\"1\" parent=\"0\"/><UserObject id=\"x1\" label=\"Orchestrator\" aexusNoteId=\"\(noteA.id.uuidString)\"><mxCell vertex=\"1\" parent=\"1\"/></UserObject><UserObject id=\"x2\" label=\"Worker\" aexusNoteId=\"\(noteB.id.uuidString)\"><mxCell vertex=\"1\" parent=\"1\"/></UserObject></root></mxGraphModel></diagram></mxfile>"
        )
        try drawioRepo.saveDiagramSnapshotAndBindings(
            diagramId: diagram2.id,
            xmlContent: diagram2.xmlContent,
            svgPreview: nil,
            nodeCount: 2,
            edgeCount: 0,
            pageCount: 1,
            bindings: [
                DrawioNodeBinding(diagramId: diagram2.id, pageId: "p1", pageName: "Page-1", cellId: "x1", cellLabel: "Orchestrator", noteId: noteA.id),
                DrawioNodeBinding(diagramId: diagram2.id, pageId: "p1", pageName: "Page-1", cellId: "x2", cellLabel: "Worker", noteId: noteB.id)
            ]
        )

        try noteRepo.permanentlyDeleteNote(id: noteA.id)
        try drawioRepo.stripDeletedNotesFromAllDiagrams(noteIds: [noteA.id])

        XCTAssertEqual(try drawioRepo.fetchBindings(forDiagram: diagram.id).map(\.noteId), [noteB.id])
        XCTAssertEqual(try drawioRepo.fetchBindings(forDiagram: diagram2.id).map(\.noteId), [noteB.id])
        let scrubbedDiag2 = try XCTUnwrap(drawioRepo.fetchDiagram(id: diagram2.id))
        XCTAssertFalse(scrubbedDiag2.xmlContent.localizedCaseInsensitiveContains(noteA.id.uuidString))
        XCTAssertTrue(scrubbedDiag2.xmlContent.localizedCaseInsensitiveContains(noteB.id.uuidString))
    }

    func testBackupAndRestorePreservesDrawioDiagramsAndNodeBindings() throws {
        let folder = try noteRepo.defaultNotesFolder()
        let note = try noteRepo.createNote(inFolder: folder.id, title: "Latent Encoder")
        let diag = try drawioRepo.createDiagram(title: "Paper Figure 1", folderId: folder.id)
        try drawioRepo.saveDiagramSnapshotAndBindings(
            diagramId: diag.id,
            xmlContent: DrawioDiagram.blankXML(title: "Figure 1"),
            svgPreview: "<svg xmlns=\"http://www.w3.org/2000/svg\"/>",
            nodeCount: 1,
            edgeCount: 0,
            pageCount: 1,
            bindings: [
                DrawioNodeBinding(diagramId: diag.id, pageId: "page-1", pageName: "Figure 1", cellId: "n1", cellLabel: "Latent Encoder", noteId: note.id)
            ]
        )

        let backupManager = BackupManager()
        let backupURL = tempDir.appendingPathComponent("Exported.aexusbackup", isDirectory: true)
        try backupManager.exportBackup(from: noteRepo, to: backupURL)

        let restoreDir = tempDir.appendingPathComponent("RestoredEnv", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreDir, withIntermediateDirectories: true)
        let restoredDB = try DatabaseManager(databaseURL: restoreDir.appendingPathComponent("restored.sqlite"))
        let restoredNoteRepo = NoteRepository(database: restoredDB, attachmentStore: AttachmentStore(baseURL: restoreDir))
        let restoredDrawioRepo = DrawioRepository(database: restoredDB)

        try backupManager.restoreBackup(from: backupURL, into: restoredNoteRepo)
        let diagrams = try restoredDrawioRepo.fetchAllDiagrams()
        XCTAssertEqual(diagrams.count, 1)
        XCTAssertEqual(diagrams.first?.title, "Paper Figure 1")
        let restoredBacklinks = try restoredDrawioRepo.fetchDiagramBacklinks(forNote: note.id)
        XCTAssertEqual(restoredBacklinks.count, 1)
        XCTAssertEqual(restoredBacklinks.first?.cellLabel, "Latent Encoder")
    }

    func testLabelSanitizerStripsHTMLTagsAndPreservesPrimaryTitleOnSpecCards() {
        let html1 = "Main<br><font color=\"#ff5c76\">manager</font>"
        XCTAssertEqual(DrawioLabelSanitizer.plainTitle(from: html1), "Main manager")
        XCTAssertEqual(DrawioLabelSanitizer.primaryNoteTitle(from: html1), "Main manager")

        let html2 = "<div><b>generator</b></div><div>&amp; &lt;pipeline&gt;&#160;&#x3B1;</div>"
        XCTAssertEqual(DrawioLabelSanitizer.plainTitle(from: html2), "generator & <pipeline> α")

        let specCard = "<b>Latent Encoder</b><div data-aexus-spec=\"1\">$$\\mathbf{Z} = f_\\theta(\\mathbf{X})$$</div>"
        XCTAssertEqual(DrawioLabelSanitizer.primaryNoteTitle(from: specCard), "Latent Encoder")
    }

    func testBiDirectionalCompilersPureSwiftEdgeExtractorAndLockedNoteRedaction() throws {
        let folder = try noteRepo.defaultNotesFolder()
        let docA = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "System Gateway")]),
                RichParagraph(style: .heading, runs: [TextRun(text: "Auth Layer")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Verify JWT")], isChecked: true),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Rate limit")], isChecked: false)
            ]),
            .latex(id: UUID(), expression: "\\mathcal{L}_{total} = \\mathcal{L}_1 + \\lambda \\mathcal{L}_2")
        ])
        var noteA = try noteRepo.createNote(inFolder: folder.id, document: docA)
        var noteB = try noteRepo.createNote(inFolder: folder.id, document: .fromPlainText("Secret Vault\nSensitive token details"))
        noteB.isLocked = true
        noteB.document = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Secret Vault")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Hidden secret checklist")], isChecked: false),
                RichParagraph(style: .body, runs: [TextRun(text: "Confidential body")])
            ])
        ])
        noteA.document = LinkAndTagParser.addingNoteLink(to: noteA.document, targetId: noteB.id, targetTitle: "Secret Vault")
        noteA = try noteRepo.saveNote(noteA)

        let links = try noteRepo.fetchAllLinks()
        let subgraph = DrawioCompilerEngine.compileNotesSubgraphToXML(
            notes: [noteA, noteB],
            links: links,
            diagramTitle: "Subgraph Test",
            direction: .leftToRight
        )
        XCTAssertTrue(subgraph.xml.contains("aexusNoteId=\"\(noteA.id.uuidString)\""))
        XCTAssertTrue(subgraph.xml.contains("aexusNoteId=\"\(noteB.id.uuidString)\""))
        XCTAssertEqual(subgraph.bindings.count, 2)
        XCTAssertEqual(subgraph.edgeCount, 1)

        // Verify pure-Swift XML directed edge extraction works with zero live JS snapshot
        let extractedEdges = DrawioCompilerEngine.extractDirectedEdges(fromXML: subgraph.xml)
        XCTAssertEqual(extractedEdges.count, 1)
        XCTAssertEqual(extractedEdges.first?.sourceNoteId, noteA.id)
        XCTAssertEqual(extractedEdges.first?.targetNoteId, noteB.id)

        let outlineCompiled = DrawioCompilerEngine.compileSingleNoteStructureToXML(note: noteA)
        XCTAssertTrue(outlineCompiled.xml.contains("Auth Layer"))
        XCTAssertTrue(outlineCompiled.xml.contains("$$\\mathcal{L}_{total}"))

        // Reverse synthesis document redacts locked noteB's body & checklist when not unlocked!
        let diag = DrawioDiagram(title: "Subgraph Test", xmlContent: subgraph.xml, nodeCount: 2, edgeCount: 1)
        let nodeBindings = subgraph.bindings.map {
            DrawioNodeBinding(diagramId: diag.id, pageId: "page-1", pageName: "Page-1", cellId: $0.cellId, cellLabel: $0.label, noteId: $0.noteId)
        }
        let synthesisDoc = DrawioCompilerEngine.compileDiagramToSynthesisDocument(
            diagram: diag,
            bindings: nodeBindings,
            directedEdges: [], // triggers pure-Swift XML edge extraction!
            notesById: [noteA.id: noteA, noteB.id: noteB],
            unlockedNoteIds: [noteA.id]
        )
        let plain = synthesisDoc.segments.map(\.plainText).joined(separator: "\n")
        XCTAssertTrue(plain.contains("1 flow connections · Tasks 1/2 completed."))
        XCTAssertFalse(plain.contains("Hidden secret checklist"))
        XCTAssertFalse(plain.contains("Confidential body"))

        // When noteB IS unlocked in the current session, synthesis includes noteB's body and checklist!
        let unlockedSynthesisDoc = DrawioCompilerEngine.compileDiagramToSynthesisDocument(
            diagram: diag,
            bindings: nodeBindings,
            directedEdges: [],
            notesById: [noteA.id: noteA, noteB.id: noteB],
            unlockedNoteIds: [noteA.id, noteB.id]
        )
        let unlockedPlain = unlockedSynthesisDoc.segments.map(\.plainText).joined(separator: "\n")
        XCTAssertTrue(unlockedPlain.contains("Tasks 1/3 completed."))
        XCTAssertTrue(unlockedPlain.contains("Hidden secret checklist"))

        // Verify pure-Swift SVG preview generator produces valid vector SVG
        let previewSVG = try XCTUnwrap(DrawioCompilerEngine.generatePreviewSVG(fromXML: subgraph.xml))
        XCTAssertTrue(previewSVG.hasPrefix("<svg"))
        XCTAssertTrue(previewSVG.contains("System Gateway"))

        for tpl in DrawioBuiltInTemplate.allCases where tpl != .blankCanvas {
            let built = DrawioCompilerEngine.buildTemplateXML(template: tpl) { _, _ in UUID() }
            XCTAssertFalse(built.bindings.isEmpty, "Template \(tpl) should bind module notes")
            XCTAssertTrue(built.xml.contains("<UserObject"))
        }

        let embedSeg = DocumentSegment.drawioDiagram(id: UUID(), diagramId: diag.id, caption: "Figure 1")
        let noteWithEmbed = try noteRepo.createNote(
            inFolder: folder.id,
            document: NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [RichParagraph(style: .title, runs: [TextRun(text: "Paper Draft")])]),
                embedSeg
            ])
        )
        let service = ImportExportService()
        XCTAssertTrue(service.exportMarkdown(noteWithEmbed).contains("Figure 1"))
        XCTAssertTrue(service.exportHTML(noteWithEmbed).contains("embedded-drawio"))
    }

    func testRedactLockedNotesAcrossInactiveDiagramsEdgePairsAndTransparentSVG() throws {
        let folder = try noteRepo.createFolder(name: "Security")
        let lockedNote = try noteRepo.createNote(inFolder: folder.id, title: "Vault Service")
        let unlockedNote = try noteRepo.createNote(inFolder: folder.id, title: "Public Gateway")
        let lockedNoteId = lockedNote.id
        let unlockedNoteId = unlockedNote.id

        let xmlWithProjectedSecrets = """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
          <diagram id="p1" name="Page-1">
            <mxGraphModel>
              <root>
                <mxCell id="0"/>
                <mxCell id="1" parent="0"/>
                <UserObject label="&lt;b>Vault Service&lt;/b>&lt;div data-aexus-spec=&quot;1&quot;>Secret KPI 99%&lt;/div>&lt;hr>$$E=mc^2 > 0$$" aexusNoteId="\(lockedNoteId.uuidString)" id="n_locked">
                  <mxCell style="rounded=1;whiteSpace=wrap;html=1;" vertex="1" parent="1">
                    <mxGeometry x="40" y="40" width="200" height="80" as="geometry"/>
                  </mxCell>
                </UserObject>
                <UserObject label="&lt;b&gt;Public Gateway&lt;/b&gt;&lt;div data-aexus-spec=&quot;1&quot;&gt;Public SLA&lt;/div&gt;" aexusNoteId="\(unlockedNoteId.uuidString)" id="n_public">
                  <mxCell style="rounded=1;whiteSpace=wrap;html=1;fillColor=none;strokeColor=none;" vertex="1" parent="1">
                    <mxGeometry x="300" y="40" width="200" height="80" as="geometry"/>
                  </mxCell>
                </UserObject>
                <mxCell id="n_text" value="Floating Label" style="text;html=1;align=center;" vertex="1" parent="1">
                  <mxGeometry x="120" y="180" width="140" height="30" as="geometry"/>
                </mxCell>
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """

        let inactiveDiag = try drawioRepo.createDiagram(
            title: "Inactive Secret Diagram",
            xmlContent: xmlWithProjectedSecrets,
            svgPreview: "<svg><text>Secret KPI 99% E=mc^2</text></svg>"
        )
        try drawioRepo.saveDiagramSnapshotAndBindings(
            diagramId: inactiveDiag.id,
            xmlContent: xmlWithProjectedSecrets,
            svgPreview: "<svg><text>Secret KPI 99% E=mc^2</text></svg>",
            nodeCount: 2,
            edgeCount: 0,
            pageCount: 1,
            bindings: [
                DrawioNodeBinding(diagramId: inactiveDiag.id, pageId: "p1", pageName: "Page-1", cellId: "n_locked", cellLabel: "Vault Service", noteId: lockedNoteId),
                DrawioNodeBinding(diagramId: inactiveDiag.id, pageId: "p1", pageName: "Page-1", cellId: "n_public", cellLabel: "Public Gateway", noteId: unlockedNoteId)
            ]
        )

        // 1. Redact locked note across all SQLite diagrams (even while inactive / before UI bootstrap)
        try drawioRepo.redactLockedNotesInAllDiagrams(noteIds: [lockedNoteId])
        let reloaded = try XCTUnwrap(drawioRepo.fetchDiagram(id: inactiveDiag.id))
        XCTAssertFalse(reloaded.xmlContent.contains("Secret KPI 99%"))
        XCTAssertFalse(reloaded.xmlContent.contains("E=mc^2"))
        XCTAssertTrue(reloaded.xmlContent.contains("Vault Service"))
        XCTAssertTrue(reloaded.xmlContent.contains(lockedNoteId.uuidString))
        // Unlocked note spec must remain untouched
        XCTAssertTrue(reloaded.xmlContent.contains("Public SLA"))
        // SVG preview must also be regenerated cleanly without leaked secret text
        let refreshedSVG = try XCTUnwrap(reloaded.svgPreview)
        XCTAssertFalse(refreshedSVG.contains("Secret KPI 99%"))
        XCTAssertFalse(refreshedSVG.contains("E=mc^2"))
        // Transparent `fillColor=none;strokeColor=none;` and `text;` shapes must keep `fill="none" stroke="none"`
        XCTAssertTrue(refreshedSVG.contains("fill=\"none\" stroke=\"none\""))

        // 2. Changing an edge's label must NOT change `DrawioNotePair` set membership
        let beforePairs = Set([DrawioDirectedNoteEdge(sourceNoteId: lockedNoteId, targetNoteId: unlockedNoteId, label: "")].map(DrawioNotePair.init))
        let afterPairs = Set([DrawioDirectedNoteEdge(sourceNoteId: lockedNoteId, targetNoteId: unlockedNoteId, label: "mTLS RPC")].map(DrawioNotePair.init))
        XCTAssertEqual(beforePairs, afterPairs)
        XCTAssertTrue(beforePairs.subtracting(afterPairs).isEmpty)
    }

    func testSoftDeletedTrashNotesExcludedFromSynthesisAndSubgraphCompilers() {
        let folderId = UUID()
        let liveDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Live Gateway", isBold: true)]),
                RichParagraph(style: .body, runs: [TextRun(text: "Active production gateway.")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Enable TLS")], isChecked: true)
            ])
        ])
        let trashedDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Trashed Legacy Service", isBold: true)]),
                RichParagraph(style: .body, runs: [TextRun(text: "Must never leak from Recently Deleted.")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Obsolete task")], isChecked: false)
            ])
        ])

        let liveNote = Note(id: UUID(), folderId: folderId, title: "Live Gateway", document: liveDoc, tags: ["prod"])
        let trashedNote = Note(
            id: UUID(),
            folderId: folderId,
            title: "Trashed Legacy Service",
            document: trashedDoc,
            isDeleted: true,
            deletedAt: Date(),
            tags: ["deleted-tag"]
        )
        XCTAssertTrue(trashedNote.isDeleted)

        let diagram = DrawioDiagram(title: "Trash Isolation Spec")
        let bindings = [
            DrawioNodeBinding(diagramId: diagram.id, pageId: "p1", pageName: "Page-1", cellId: "c1", cellLabel: "Live Gateway", noteId: liveNote.id),
            DrawioNodeBinding(diagramId: diagram.id, pageId: "p1", pageName: "Page-1", cellId: "c2", cellLabel: "Trashed Legacy Service", noteId: trashedNote.id)
        ]
        let edges = [
            DrawioDirectedNoteEdge(sourceNoteId: liveNote.id, targetNoteId: trashedNote.id, label: "deprecated")
        ]
        let notesById: [UUID: Note] = [
            liveNote.id: liveNote,
            trashedNote.id: trashedNote
        ]

        let synthDoc = DrawioCompilerEngine.compileDiagramToSynthesisDocument(
            diagram: diagram,
            bindings: bindings,
            directedEdges: edges,
            notesById: notesById,
            unlockedNoteIds: [liveNote.id, trashedNote.id]
        )
        let fullText = synthDoc.segments.map(\.plainText).joined(separator: "\n")
        XCTAssertTrue(fullText.contains("Live Gateway"))
        XCTAssertTrue(fullText.contains("1 linked module notes · 0 flow connections"))
        XCTAssertFalse(fullText.contains("Trashed Legacy Service"))
        XCTAssertFalse(fullText.contains("Must never leak from Recently Deleted"))
        XCTAssertFalse(fullText.contains("Obsolete task"))
        XCTAssertFalse(fullText.contains("deleted-tag"))

        let subgraph = DrawioCompilerEngine.compileNotesSubgraphToXML(
            notes: [liveNote, trashedNote],
            links: [NoteLink(sourceNoteId: liveNote.id, targetNoteId: trashedNote.id, targetTitle: "Trashed Legacy Service")],
            diagramTitle: "Subgraph Trash Filter"
        )
        XCTAssertEqual(subgraph.bindings.count, 1)
        XCTAssertEqual(subgraph.bindings.first?.noteId, liveNote.id)
        XCTAssertEqual(subgraph.edgeCount, 0)
        XCTAssertFalse(subgraph.xml.contains("Trashed Legacy Service"))
    }

    func testStorageLevelPermanentDeletePurgeAndLockCascadeToDrawioDiagrams() throws {
        let folder = try noteRepo.createFolder(name: "Lifecycle Cascade")
        let noteDirectDelete = try noteRepo.createNote(inFolder: folder.id, title: "Direct Delete Module")
        var noteExpiredTrash = try noteRepo.createNote(inFolder: folder.id, title: "Expired 35d Module")
        let noteKeepLive = try noteRepo.createNote(inFolder: folder.id, title: "Keep Live Module")

        // Backdate `noteExpiredTrash` in Recently Deleted to 35 days ago for 30-day auto-purge test
        let now = Date()
        noteExpiredTrash.isDeleted = true
        noteExpiredTrash.deletedAt = now.addingTimeInterval(-35 * 86_400)
        noteExpiredTrash = try noteRepo.saveNote(noteExpiredTrash, preserveUpdatedAt: true)

        let xml = """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
          <diagram id="p1" name="Page-1">
            <mxGraphModel>
              <root>
                <mxCell id="0"/>
                <mxCell id="1" parent="0"/>
                <UserObject label="&lt;b&gt;Direct Delete Module&lt;/b&gt;" aexusNoteId="\(noteDirectDelete.id.uuidString)" id="c_del">
                  <mxCell style="rounded=1;html=1;" vertex="1" parent="1"><mxGeometry x="20" y="20" width="160" height="60" as="geometry"/></mxCell>
                </UserObject>
                <UserObject label="&lt;b&gt;Expired 35d Module&lt;/b&gt;" aexusNoteId="\(noteExpiredTrash.id.uuidString)" id="c_exp">
                  <mxCell style="rounded=1;html=1;" vertex="1" parent="1"><mxGeometry x="220" y="20" width="160" height="60" as="geometry"/></mxCell>
                </UserObject>
                <UserObject label="&lt;b&gt;Keep Live Module&lt;/b&gt;&lt;div data-aexus-spec=&quot;1&quot;&gt;Confidential Spec&lt;/div&gt;&lt;hr&gt;$$x^2+y^2=1$$" aexusNoteId="\(noteKeepLive.id.uuidString)" id="c_keep">
                  <mxCell style="rounded=1;html=1;" vertex="1" parent="1"><mxGeometry x="420" y="20" width="160" height="60" as="geometry"/></mxCell>
                </UserObject>
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """
        let diag = try drawioRepo.createDiagram(title: "Storage Cascade Spec", xmlContent: xml)
        try drawioRepo.saveDiagramSnapshotAndBindings(
            diagramId: diag.id,
            xmlContent: xml,
            svgPreview: DrawioCompilerEngine.generatePreviewSVG(fromXML: xml),
            nodeCount: 3,
            edgeCount: 0,
            pageCount: 1,
            bindings: [
                DrawioNodeBinding(diagramId: diag.id, pageId: "p1", pageName: "Page-1", cellId: "c_del", cellLabel: "Direct Delete Module", noteId: noteDirectDelete.id),
                DrawioNodeBinding(diagramId: diag.id, pageId: "p1", pageName: "Page-1", cellId: "c_exp", cellLabel: "Expired 35d Module", noteId: noteExpiredTrash.id),
                DrawioNodeBinding(diagramId: diag.id, pageId: "p1", pageName: "Page-1", cellId: "c_keep", cellLabel: "Keep Live Module", noteId: noteKeepLive.id)
            ]
        )

        // (a) Direct storage-level `permanentlyDeleteNote` scrubs XML + bindings + updates `node_count`
        try noteRepo.permanentlyDeleteNote(id: noteDirectDelete.id)
        let afterDirect = try XCTUnwrap(drawioRepo.fetchDiagram(id: diag.id))
        XCTAssertFalse(afterDirect.xmlContent.localizedCaseInsensitiveContains(noteDirectDelete.id.uuidString))
        XCTAssertTrue(afterDirect.xmlContent.localizedCaseInsensitiveContains(noteExpiredTrash.id.uuidString))
        XCTAssertEqual(afterDirect.nodeCount, 2)

        // (b) 30-day startup `purgeDeletedNotes` scrubs expired Trash note's XML + bindings + updates `node_count`
        let purgedCount = try noteRepo.purgeDeletedNotes(olderThanDays: 30, now: now)
        XCTAssertEqual(purgedCount, 1)
        let afterPurge = try XCTUnwrap(drawioRepo.fetchDiagram(id: diag.id))
        XCTAssertFalse(afterPurge.xmlContent.localizedCaseInsensitiveContains(noteExpiredTrash.id.uuidString))
        XCTAssertTrue(afterPurge.xmlContent.localizedCaseInsensitiveContains(noteKeepLive.id.uuidString))
        XCTAssertEqual(afterPurge.nodeCount, 1)
        XCTAssertEqual(try drawioRepo.fetchBindings(forDiagram: diag.id).map(\.noteId), [noteKeepLive.id])

        // (c) Direct storage-level `lockNote` atomically scrubs projected spec & LaTeX from XML + SVG preview
        _ = try noteRepo.lockNote(id: noteKeepLive.id, password: "storage-cascade-pw")
        let afterLock = try XCTUnwrap(drawioRepo.fetchDiagram(id: diag.id))
        XCTAssertFalse(afterLock.xmlContent.contains("Confidential Spec"))
        XCTAssertFalse(afterLock.xmlContent.contains("x^2+y^2=1"))
        XCTAssertTrue(afterLock.xmlContent.contains("Keep Live Module"))
        let safeSVG = try XCTUnwrap(afterLock.svgPreview)
        XCTAssertFalse(safeSVG.contains("Confidential Spec"))
        XCTAssertFalse(safeSVG.contains("x^2+y^2=1"))
    }

    func testStudioPreferencesSQLitePersistenceAndBackwardCompatibleDecode() throws {
        // 1. Default preferences before any metadata row exists (zero schema migration)
        XCTAssertEqual(try db.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)
        let initial = try drawioRepo.fetchStudioPreferences()
        XCTAssertEqual(initial.chromeStyle, .compactClean)
        XCTAssertTrue(initial.showGrid)
        XCTAssertEqual(initial.gridSize, 10)
        XCTAssertEqual(initial.canvasLanguage, .zh)
        XCTAssertEqual(initial.canvasLanguage.resolvedCode, "zh")
        XCTAssertEqual(DrawioCanvasLanguage.en.resolvedCode, "en")
        XCTAssertTrue(["zh", "en"].contains(DrawioCanvasLanguage.system.resolvedCode))
        XCTAssertTrue(initial.defaultAutoBindNewNodes)
        XCTAssertTrue(initial.defaultSyncEdgesToNoteLinks)
        XCTAssertEqual(initial.defaultFlowDirection, .leftToRight)
        XCTAssertEqual(initial.exportScale, .retina2x)
        XCTAssertFalse(initial.transparentExportBackground)
        XCTAssertEqual(initial.shortcuts, DrawioStudioPreferences.defaultShortcuts)

        // 2. Round-trip custom preferences including cleared shortcut (`activeBinding == nil`, `binding` falls back)
        var custom = initial
        custom.chromeStyle = .minimalFloating
        custom.showGrid = false
        custom.gridSize = 20
        custom.canvasLanguage = .en
        custom.defaultAutoBindNewNodes = false
        custom.defaultSyncEdgesToNoteLinks = false
        custom.defaultFlowDirection = .topToBottom
        custom.exportScale = .print3x
        custom.transparentExportBackground = true
        custom.shortcuts.removeValue(forKey: .toggleHeatmap)
        let customWalkthroughBinding = DrawioKeyBinding(key: "p", modifiers: [.control, .option])
        custom.shortcuts[.toggleWalkthrough] = customWalkthroughBinding

        try drawioRepo.saveStudioPreferences(custom)
        XCTAssertEqual(try db.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)

        let reloaded = try drawioRepo.fetchStudioPreferences()
        XCTAssertEqual(reloaded, custom)
        XCTAssertNil(reloaded.activeBinding(for: .toggleHeatmap))
        XCTAssertEqual(reloaded.binding(for: .toggleHeatmap), DrawioShortcutAction.toggleHeatmap.defaultBinding)
        XCTAssertEqual(reloaded.activeBinding(for: .toggleWalkthrough), customWalkthroughBinding)
        XCTAssertEqual(reloaded.action(for: customWalkthroughBinding), .toggleWalkthrough)

        // 3. Backward-compatible decode of empty/partial JSON + automatic sanitization of reserved app bindings (e.g. ⌥⌘H, ⌘Q)
        let legacyJSON = """
        {
          "chromeStyle": "classicFull",
          "defaultFlowDirection": "topToBottom",
          "shortcuts": {
            "toggleHeatmap": { "key": "h", "modifiers": 5 },
            "newDiagram": { "key": "q", "modifiers": 1 },
            "openPreferences": { "key": "，", "modifiers": 5 }
          }
        }
        """
        try db.setMetadataValue(Data(legacyJSON.utf8), forKey: DrawioRepository.studioPreferencesMetadataKey)
        let migrated = try drawioRepo.fetchStudioPreferences()
        XCTAssertEqual(migrated.chromeStyle, .classicFull)
        XCTAssertTrue(migrated.showGrid)
        XCTAssertEqual(migrated.gridSize, 10)
        XCTAssertEqual(migrated.canvasLanguage, .zh)
        XCTAssertEqual(migrated.defaultFlowDirection, .topToBottom)
        XCTAssertEqual(migrated.exportScale, .retina2x)
        // Reserved ⌥⌘H (modifiers 1|4 = 5) and ⌘Q (modifiers 1) must sanitize back to safe action defaults
        XCTAssertEqual(migrated.binding(for: .toggleHeatmap), DrawioShortcutAction.toggleHeatmap.defaultBinding)
        XCTAssertEqual(migrated.binding(for: .newDiagram), DrawioShortcutAction.newDiagram.defaultBinding)
        // Chinese fullwidth comma in JSON normalizes cleanly to ASCII "," (`⌥⌘,`)
        XCTAssertEqual(
            migrated.activeBinding(for: .openPreferences),
            DrawioKeyBinding(key: ",", modifiers: [.option, .command])
        )
    }

    func testKeyBindingCJKPunctuationNormalizationANSIKeyCodeFallbackAndReservedProtection() {
        // 1. Direct CJK fullwidth punctuation & fullwidth ASCII normalization
        XCTAssertEqual(DrawioKeyBinding.normalizedBaseKey("，"), ",")
        XCTAssertEqual(DrawioKeyBinding.normalizedBaseKey("、"), "/")
        XCTAssertEqual(DrawioKeyBinding.normalizedBaseKey("。"), ".")
        XCTAssertEqual(DrawioKeyBinding.normalizedBaseKey("；"), ";")
        XCTAssertEqual(DrawioKeyBinding.normalizedBaseKey("Ａ"), "a")

        // 2. Chinese Pinyin IME event key resolution (`init?(keyCode:baseCharacters:modifiers:)`)
        let pinyinPrefs = DrawioKeyBinding(keyCode: 43, baseCharacters: "，", modifiers: [.option, .command])
        XCTAssertEqual(pinyinPrefs, DrawioShortcutAction.openPreferences.defaultBinding)
        XCTAssertEqual(pinyinPrefs?.displayString, "⌥⌘,")

        let pinyinSlash = DrawioKeyBinding(keyCode: 44, baseCharacters: "、", modifiers: [.command])
        XCTAssertEqual(pinyinSlash, DrawioKeyBinding(key: "/", modifiers: [.command]))

        let pinyinPeriod = DrawioKeyBinding(keyCode: 47, baseCharacters: "。", modifiers: [.option, .command])
        XCTAssertEqual(pinyinPeriod, DrawioKeyBinding(key: ".", modifiers: [.option, .command]))

        // Option dead-key symbol (e.g. "≤" on keyCode 43) falls back cleanly to ANSI ","
        let optionDeadKey = DrawioKeyBinding(keyCode: 43, baseCharacters: "≤", modifiers: [.option, .command])
        XCTAssertEqual(optionDeadKey, DrawioKeyBinding(key: ",", modifiers: [.option, .command]))

        // Shift-modified punctuation ("<" on keyCode 43 with [.shift, .command]) unshifts to "," -> "⇧⌘,"
        let shiftedComma = DrawioKeyBinding(keyCode: 43, baseCharacters: "<", modifiers: [.shift, .command])
        XCTAssertEqual(shiftedComma, DrawioKeyBinding(key: ",", modifiers: [.shift, .command]))
        XCTAssertEqual(shiftedComma?.displayString, "⇧⌘,")

        // Bare Command / Shift modifier keyCodes must return nil
        XCTAssertNil(DrawioKeyBinding(keyCode: 55, baseCharacters: nil, modifiers: [.command]))
        XCTAssertNil(DrawioKeyBinding(keyCode: 56, baseCharacters: "", modifiers: [.shift]))

        // 3. Reserved global shortcuts protection & zero default collisions
        let mustBeReserved: [DrawioKeyBinding] = [
            DrawioKeyBinding(key: "h", modifiers: [.option, .command]), // macOS Hide Others
            DrawioKeyBinding(key: "m", modifiers: [.command]),          // Minimize
            DrawioKeyBinding(key: "q", modifiers: [.command]),          // Quit
            DrawioKeyBinding(key: "w", modifiers: [.command]),          // Close Window
            DrawioKeyBinding(key: "n", modifiers: [.command]),          // New Note
            DrawioKeyBinding(key: "n", modifiers: [.shift, .command]),  // New Folder
            DrawioKeyBinding(key: "z", modifiers: [.command]),          // Undo
            DrawioKeyBinding(key: "z", modifiers: [.shift, .command]),  // Redo
            DrawioKeyBinding(key: "c", modifiers: [.command]),
            DrawioKeyBinding(key: "v", modifiers: [.command]),
            DrawioKeyBinding(key: "x", modifiers: [.command]),
            DrawioKeyBinding(key: "a", modifiers: [.command]),
            DrawioKeyBinding(key: "1", modifiers: [.command]),
            DrawioKeyBinding(key: "5", modifiers: [.command]),
            DrawioKeyBinding(key: "f", modifiers: [.command]),
            DrawioKeyBinding(key: "o", modifiers: [.command]),
            DrawioKeyBinding(key: ",", modifiers: [.command])
        ]
        for reserved in mustBeReserved {
            XCTAssertTrue(DrawioKeyBinding.reservedAppBindings.contains(reserved), "\(reserved.displayString) must be reserved")
            XCTAssertTrue(reserved.isReservedByApp)
        }

        var seenDefaults = Set<DrawioKeyBinding>()
        for action in DrawioShortcutAction.allCases {
            let def = action.defaultBinding
            XCTAssertFalse(def.isReservedByApp, "\(action) default \(def.displayString) collides with reservedAppBindings")
            XCTAssertTrue(seenDefaults.insert(def).inserted, "Duplicate default shortcut \(def.displayString) on \(action)")
        }

        // Verify DrawioPageSummary value semantics
        let page = DrawioPageSummary(id: "page-2", name: "System Architecture", index: 1)
        XCTAssertEqual(page.id, "page-2")
        XCTAssertEqual(page.name, "System Architecture")
        XCTAssertEqual(page.index, 1)
    }

    func testReorderDiagramsAtomicPersistenceAndDarkModePreviewSVG() throws {
        let d1 = try drawioRepo.createDiagram(title: "Alpha")
        let d2 = try drawioRepo.createDiagram(title: "Beta")
        let d3 = try drawioRepo.createDiagram(title: "Gamma")
        XCTAssertEqual(try drawioRepo.fetchAllDiagrams().map(\.id), [d1.id, d2.id, d3.id])

        // Reorder with duplicate + unknown UUIDs handled gracefully
        try drawioRepo.reorderDiagrams(orderedIds: [d3.id, UUID(), d1.id, d3.id, d2.id])
        let reordered = try drawioRepo.fetchAllDiagrams()
        XCTAssertEqual(reordered.map(\.id), [d3.id, d1.id, d2.id])
        XCTAssertEqual(reordered.map(\.sortOrder), [0, 1, 2])

        // Partial reorder preserves remaining diagrams deterministically
        try drawioRepo.reorderDiagrams(orderedIds: [d2.id])
        XCTAssertEqual(try drawioRepo.fetchAllDiagrams().map(\.id), [d2.id, d3.id, d1.id])

        // Verify Light vs Dark pure-Swift SVG preview generation
        let xml = """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
          <diagram id="p1" name="Page-1">
            <mxGraphModel>
              <root>
                <mxCell id="0"/>
                <mxCell id="1" parent="0"/>
                <UserObject label="&lt;b&gt;Gateway Node&lt;/b&gt;" id="n1">
                  <mxCell style="rounded=1;whiteSpace=wrap;html=1;fillColor=#FFFFFF;strokeColor=#000000;fontColor=#0F172A;" vertex="1" parent="1">
                    <mxGeometry x="40" y="50" width="180" height="72" as="geometry"/>
                  </mxCell>
                </UserObject>
                <UserObject label="&lt;b&gt;Worker Pool&lt;/b&gt;" id="n2">
                  <mxCell style="rounded=1;whiteSpace=wrap;html=1;fillColor=#EFF6FF;strokeColor=#2563EB;fontColor=#1E3A8A;" vertex="1" parent="1">
                    <mxGeometry x="300" y="50" width="180" height="72" as="geometry"/>
                  </mxCell>
                </UserObject>
                <mxCell id="t1" value="Transparent Note" style="text;html=1;fillColor=none;strokeColor=none;" vertex="1" parent="1">
                  <mxGeometry x="120" y="150" width="140" height="28" as="geometry"/>
                </mxCell>
                <mxCell id="e1" style="edgeStyle=orthogonalEdgeStyle;" edge="1" parent="1" source="n1" target="n2">
                  <mxGeometry relative="1" as="geometry"/>
                </mxCell>
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """

        let lightSVG = try XCTUnwrap(DrawioCompilerEngine.generatePreviewSVG(fromXML: xml))
        XCTAssertTrue(lightSVG.contains("fill=\"#FFFFFF\""))
        XCTAssertFalse(lightSVG.contains("fill=\"#1E1E22\""))

        let darkSVG = try XCTUnwrap(DrawioCompilerEngine.generatePreviewSVG(fromXML: xml, isDark: true))
        XCTAssertTrue(darkSVG.contains("fill=\"#1E1E22\""))
        // Zero blinding #FFFFFF or bright pastel #EFF6FF glare in dark mode
        XCTAssertFalse(darkSVG.localizedCaseInsensitiveContains("#FFFFFF"))
        XCTAssertFalse(darkSVG.localizedCaseInsensitiveContains("#EFF6FF"))
        // Crisp light text & connectors + preserved transparent borderless text geometry
        XCTAssertTrue(darkSVG.contains("fill=\"#F1F5F9\""))
        XCTAssertTrue(darkSVG.contains("stroke=\"#94A3B8\""))
        XCTAssertTrue(darkSVG.contains("fill=\"none\" stroke=\"none\""))
        XCTAssertTrue(darkSVG.contains("Gateway Node"))
        XCTAssertTrue(darkSVG.contains("Worker Pool"))
    }
}
