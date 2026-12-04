import XCTest
import AppKit
import SwiftUI
import WebKit
@testable import AexusCore
@testable import AexusGraph

@MainActor
final class DrawioWebBridgeIntegrationTests: XCTestCase {
    private func waitUntil(timeout: TimeInterval = 12.0, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.025))
        }
        return condition()
    }

    func testOfflineWebappBundleAndLiveWKWebViewFullEdgeCaseSuite() throws {
        guard let rootURL = DrawioSchemeHandler.resolveWebappRootURL() else {
            XCTFail("Expected offline drawio-webapp directory to resolve")
            return
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("index.html").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("open.html").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("js/app.min.js").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("js/PostConfig.js").path))

        let controller = DrawioCanvasController()
        var createdEvents: [DrawioCreatedNodeEvent] = []
        var restoredEvents: [DrawioCreatedNodeEvent] = []
        var removedNoteBatches: [[UUID]] = []
        var renamedEvents: [DrawioRenamedNodeEvent] = []
        var snapshots: [DrawioSnapshotEvent] = []
        var exportedFiles: [DrawioExportFileEvent] = []

        controller.onNodesCreated = { events in
            createdEvents.append(contentsOf: events)
        }
        controller.onNodesRestored = { events in
            restoredEvents.append(contentsOf: events)
        }
        controller.onNodesRemovedFromDiagram = { _, ids in
            removedNoteBatches.append(ids)
        }
        controller.onNodesRenamed = { events in
            renamedEvents.append(contentsOf: events)
        }
        controller.onDiagramSnapshot = { snap in
            snapshots.append(snap)
        }
        controller.onSaveExportedFile = { exp in
            exportedFiles.append(exp)
        }

        let representable = DrawioWebCanvasRepresentable(controller: controller, isDark: false)
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1100, height: 760),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760))
        let hostingView = NSHostingView(rootView: representable)
        hostingView.frame = NSRect(x: 0, y: 0, width: 1000, height: 760)
        let siblingField = NSTextField(frame: NSRect(x: 1004, y: 20, width: 90, height: 24))
        containerView.addSubview(hostingView)
        containerView.addSubview(siblingField)
        window.contentView = containerView
        containerView.layoutSubtreeIfNeeded()

        XCTAssertTrue(
            waitUntil(timeout: 15.0) { controller.isEngineReady },
            "Draw.io v32.7.4 offline WKWebView engine failed to signal ready"
        )

        // 1. Load a multi-page diagram with an UNVISITED Page-2 + composite container=1 vertex (xhs.drawio pattern)
        let page1NoteId = UUID()
        let page2NoteId = UUID()
        let multiPageXML = """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
          <diagram id="p1" name="Overview">
            <mxGraphModel dx="1200" dy="800" grid="1" math="1">
              <root>
                <mxCell id="0"/>
                <mxCell id="1" parent="0"/>
                <UserObject label="&lt;b&gt;Gateway&lt;/b&gt;&lt;div data-aexus-spec=&quot;1&quot;&gt;$$\\alpha + \\beta$$&lt;/div&gt;" aexusNoteId="\(page1NoteId.uuidString)" id="v_spec">
                  <mxCell style="rounded=1;whiteSpace=wrap;html=1;" vertex="1" parent="1">
                    <mxGeometry x="80" y="80" width="220" height="96" as="geometry"/>
                  </mxCell>
                </UserObject>
                <mxCell id="v_container" value="" style="whiteSpace=wrap;html=1;container=1;" vertex="1" parent="1">
                  <mxGeometry x="380" y="80" width="240" height="120" as="geometry"/>
                </mxCell>
                <mxCell id="v_container_caption" value="PublishProcess" style="text;html=1;strokeColor=none;fillColor=none;" vertex="1" parent="v_container">
                  <mxGeometry x="10" y="8" width="120" height="24" as="geometry"/>
                </mxCell>
              </root>
            </mxGraphModel>
          </diagram>
          <diagram id="p2" name="Backend">
            <mxGraphModel dx="1200" dy="800" grid="1" math="1">
              <root>
                <mxCell id="0"/>
                <mxCell id="1" parent="0"/>
                <UserObject label="&lt;b&gt;Storage Node&lt;/b&gt;" aexusNoteId="\(page2NoteId.uuidString)" id="v_p2">
                  <mxCell style="rounded=1;whiteSpace=wrap;html=1;" vertex="1" parent="1">
                    <mxGeometry x="100" y="100" width="200" height="80" as="geometry"/>
                  </mxCell>
                </UserObject>
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """
        let diag = DrawioDiagram(title: "MultiPage Test", xmlContent: multiPageXML, pageCount: 2)
        // Push initial overlay metadata BEFORE and AFTER loadDiagram (mirroring real app `DrawioStudioStore`)
        // to ensure `refreshAllCellOverlays` NEVER strips `aexusNoteId` on subsequently created/cloned vertices (`CR1-01`)!
        controller.syncNoteMetadataOverlays([
            DrawioNoteOverlayMetadata(
                noteId: page1NoteId,
                title: "Gateway",
                snippet: "Gateway snippet",
                folderName: "Notes",
                folderColorHex: "#2563EB",
                tags: ["arch"],
                wordCount: 42,
                checklistDone: 1,
                checklistTotal: 2,
                hasMath: true,
                hasTables: false,
                hasAttachments: false,
                isPinned: false,
                isLocked: false,
                isRedacted: false,
                isDeleted: false
            ),
            DrawioNoteOverlayMetadata(
                noteId: page2NoteId,
                title: "Storage Node",
                snippet: "Storage snippet",
                folderName: "Notes",
                folderColorHex: "#059669",
                tags: [],
                wordCount: 18,
                checklistDone: 0,
                checklistTotal: 0,
                hasMath: false,
                hasTables: false,
                hasAttachments: false,
                isPinned: false,
                isLocked: false,
                isRedacted: false,
                isDeleted: false
            )
        ])
        controller.loadDiagram(diag, darkMode: false)
        _ = waitUntil(timeout: 0.6) { false }

        guard let webView = findWebView(in: hostingView) else {
            XCTFail("Expected AexusDrawioWKWebView inside hostingView")
            return
        }

        // Verify live `pages` summary emission (`[{id, name, index}]`) right after loading multi-page diagram
        XCTAssertTrue(waitUntil(timeout: 3.0) {
            controller.pages.count == 2
                && controller.pages.first?.id == "p1"
                && controller.pages.first?.name == "Overview"
                && controller.pages.last?.id == "p2"
                && controller.pages.last?.name == "Backend"
        })

        // 2. Verify:
        //    - silent 1:1 stamping + clone deduplication + single-step Undo
        //    - autoBindNewNodes=false clone strips existing aexusNoteId
        //    - cross-page clone of unvisited Page-2's noteId gets deduplicated!
        //    - <input> focus does NOT delete selected canvas cell on deleteOrDeleteLine!
        //    - autoBindAllUnboundPrimaryVertices binds v_container with plainTitle "PublishProcess" (skipping child text caption)!
        var edgeSuiteResult: [String: Any] = [:]
        var jsError: Error?
        var doneSuite = false

        webView.callAsyncJavaScript(
            """
            const bridge = window.AexusDrawioBridge;
            const ui = bridge.ui;
            const graph = ui.editor.graph;
            const model = graph.getModel();
            const parent = graph.getDefaultParent();

            // A. Insert new vertex -> 1:1 auto-note + clone dedup + 1-step Undo
            model.beginUpdate();
            let v1;
            try {
              v1 = graph.insertVertex(parent, null, '<b>Encoder</b><br><font color="#ff5c76">Block</font>', 80, 260, 180, 70, 'rounded=1;html=1;');
            } finally {
              model.endUpdate();
            }
            const v1Id = v1.value.getAttribute('aexusNoteId');
            const addedClone = graph.addCells(graph.cloneCells([v1]), parent)[0];
            const cloneId = addedClone.value.getAttribute('aexusNoteId');
            ui.actions.get('undo').funct();
            const cloneUndone = model.getParent(addedClone) == null && model.getParent(v1) === parent;

            // B. autoBindNewNodes=false clone strips noteId
            bridge.setDiagramPreferences({ autoBindNewNodes: false });
            const manualClone = graph.addCells(graph.cloneCells([v1]), parent)[0];
            const manualCloneId = manualClone.value && manualClone.value.getAttribute ? manualClone.value.getAttribute('aexusNoteId') : null;
            bridge.setDiagramPreferences({ autoBindNewNodes: true });

            // C. Paste a cell carrying Page-2's noteId onto Page-1 -> must deduplicate because Page-2 was materialized!
            const doc = mxUtils.createXmlDocument();
            const uoCross = doc.createElement('UserObject');
            uoCross.setAttribute('label', '<b>Cross Page Paste</b>');
            uoCross.setAttribute('aexusNoteId', p2NoteId);
            model.beginUpdate();
            let vCross;
            try {
              vCross = graph.insertVertex(parent, null, uoCross, 340, 260, 180, 70, 'rounded=1;html=1;');
            } finally {
              model.endUpdate();
            }
            const crossAssignedId = vCross.value.getAttribute('aexusNoteId');

            // D. Focus an HTML <input> while v1 is selected -> deleteOrDeleteLine edits input text, NOT v1!
            graph.setSelectionCell(v1);
            const input = document.createElement('input');
            input.type = 'text';
            input.value = 'hello world';
            document.body.appendChild(input);
            input.focus();
            input.setSelectionRange(11, 11);
            bridge.performCommand('deleteOrDeleteLine');
            const inputAfterDelete = input.value;
            const v1SurvivedInputDelete = model.getParent(v1) === parent;
            input.blur();
            document.body.removeChild(input);

            // E. Batch bind unbound vertices -> binds v_container with child caption "PublishProcess", NOT v_container_caption!
            const vCont = model.getCell('v_container');
            const vCap = model.getCell('v_container_caption');
            bridge.autoBindAllUnboundPrimaryVertices();
            const contNoteId = vCont.value && vCont.value.getAttribute ? vCont.value.getAttribute('aexusNoteId') : null;
            const capNoteId = vCap.value && vCap.value.getAttribute ? vCap.value.getAttribute('aexusNoteId') : null;

            return {
              v1Id: v1Id,
              cloneId: cloneId,
              cloneUndone: cloneUndone,
              manualCloneId: manualCloneId,
              crossAssignedId: crossAssignedId,
              inputAfterDelete: inputAfterDelete,
              v1SurvivedInputDelete: v1SurvivedInputDelete,
              contNoteId: contNoteId,
              capNoteId: capNoteId
            };
            """,
            arguments: ["p2NoteId": page2NoteId.uuidString.uppercased()],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            switch res {
            case .success(let val):
                edgeSuiteResult = (val as? [String: Any]) ?? [:]
            case .failure(let err):
                jsError = err
            }
            doneSuite = true
        }

        XCTAssertTrue(waitUntil(timeout: 6.0) { doneSuite })
        XCTAssertNil(jsError)
        let v1Id = edgeSuiteResult["v1Id"] as? String ?? ""
        let cloneId = edgeSuiteResult["cloneId"] as? String ?? ""
        XCTAssertFalse(v1Id.isEmpty)
        XCTAssertFalse(cloneId.isEmpty)
        XCTAssertNotEqual(v1Id, cloneId)
        XCTAssertEqual(edgeSuiteResult["cloneUndone"] as? Bool, true)
        XCTAssertNil(edgeSuiteResult["manualCloneId"] as? String, "Clone under autoBindNewNodes=false must strip aexusNoteId")
        let crossId = edgeSuiteResult["crossAssignedId"] as? String ?? ""
        XCTAssertFalse(crossId.isEmpty)
        XCTAssertNotEqual(crossId, page2NoteId.uuidString.uppercased(), "Cross-page paste from unvisited Page-2 must deduplicate UUID")
        XCTAssertEqual(edgeSuiteResult["inputAfterDelete"] as? String, "")
        XCTAssertEqual(edgeSuiteResult["v1SurvivedInputDelete"] as? Bool, true)
        XCTAssertNotNil(edgeSuiteResult["contNoteId"] as? String)
        XCTAssertNil(edgeSuiteResult["capNoteId"] as? String)
        XCTAssertTrue(waitUntil(timeout: 3.0) {
            createdEvents.contains(where: { $0.plainTitle == "PublishProcess" })
        })

        // 3. Verify Native -> Canvas title update:
        //    - preserves $$\alpha + \beta$$ Spec block on Page-1's v_spec!
        //    - updates Storage Node on INACTIVE Page-2!
        snapshots.removeAll()
        controller.updateNoteTitleFromNative(noteId: page1NoteId, newTitle: "API Gateway v2")
        controller.updateNoteTitleFromNative(noteId: page2NoteId, newTitle: "Distributed KV Store")
        controller.flushSnapshotNow()

        XCTAssertTrue(waitUntil(timeout: 4.0) {
            snapshots.contains(where: {
                $0.xmlContent.contains("API Gateway v2")
                    && $0.xmlContent.contains("\\alpha + \\beta")
                    && $0.xmlContent.contains("Distributed KV Store")
            })
        })

        // 4. Verify cross-page spotlightTarget(noteId: page2NoteId) with pageId=nil switches to Page-2 ("Backend")!
        controller.spotlight(pageId: nil, cellId: nil, noteId: page2NoteId)
        XCTAssertTrue(waitUntil(timeout: 3.0) {
            controller.currentPageId == "p2" && controller.selectedNoteId == page2NoteId
        })

        // 5. Verify LaTeX HTML escaping in projectNoteSpecOntoCell (`<`, `>`, `&`),
        //    multi-page `duplicatePage` (`ChangePage.relatedPage`) 1:1 deduplication,
        //    `redactLockedNotesAcrossAllPages` spec scrubbing,
        //    `flushSnapshotNow(completion:)` synchronous ingestion,
        //    and offline vector PDF export!
        controller.projectNoteSpecOntoCell(
            cellId: "v_p2",
            noteId: page2NoteId,
            title: "Distributed KV Store",
            specSubtitle: "Secret replica metric",
            latexFormula: "x < y & z > 0"
        )
        var completionSnapshotFired = false
        controller.flushSnapshotNow {
            completionSnapshotFired = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { completionSnapshotFired })
        let escapedSnap = try XCTUnwrap(snapshots.last)
        XCTAssertTrue(escapedSnap.xmlContent.contains("x &amp;lt; y &amp;amp; z &amp;gt; 0") || escapedSnap.xmlContent.contains("x &lt; y &amp; z &gt; 0"))

        // Duplicate Page-2 (`Backend`) via real Draw.io `ui.duplicatePage` -> ChangePage.relatedPage must deduplicate UUID!
        var dupDone = false
        var dupPageResult: [String: Any] = [:]
        webView.callAsyncJavaScript(
            """
            const ui = window.AexusDrawioBridge.ui;
            ui.duplicatePage(ui.currentPage, 'Backend Copy');
            const snap = window.AexusDrawioBridge.flushSnapshotNow(true);
            return {
              pageCount: snap.pageCount,
              bindingNoteIds: snap.bindings.map(b => b.noteId)
            };
            """,
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let dict = val as? [String: Any] {
                dupPageResult = dict
            }
            dupDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { dupDone })
        XCTAssertEqual(dupPageResult["pageCount"] as? Int, 3)
        let allBoundIdsAfterDup = (dupPageResult["bindingNoteIds"] as? [String]) ?? []
        XCTAssertEqual(allBoundIdsAfterDup.count, Set(allBoundIdsAfterDup).count, "duplicatePage must keep strict 1:1 unique noteIds across all pages")

        // Remove `Backend Copy` page and press Undo (`CR1-07a`): must emit `nodesRemovedFromDiagram` then `nodesRestored`!
        removedNoteBatches.removeAll()
        restoredEvents.removeAll()
        var removePageDone = false
        var removedPageNoteIdStr = ""
        webView.callAsyncJavaScript(
            """
            const ui = window.AexusDrawioBridge.ui;
            const copyPage = ui.pages[ui.pages.length - 1];
            const snapBefore = window.AexusDrawioBridge.flushSnapshotNow(true);
            const copyBinding = snapBefore.bindings.find(b => b.pageId === copyPage.getId());
            ui.removePage(copyPage);
            return copyBinding ? copyBinding.noteId : '';
            """,
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let s = val as? String {
                removedPageNoteIdStr = s
            }
            removePageDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { removePageDone })
        let removedPageNoteUUID = try XCTUnwrap(UUID(uuidString: removedPageNoteIdStr))
        XCTAssertTrue(waitUntil(timeout: 3.0) {
            removedNoteBatches.flatMap { $0 }.contains(removedPageNoteUUID)
        })
        controller.performCommand("undo")
        XCTAssertTrue(waitUntil(timeout: 3.0) {
            restoredEvents.contains(where: { $0.noteId == removedPageNoteUUID })
        })

        // Start active inline cell editing on `v_p2` BEFORE redaction (`RCR1-02`) to prove:
        // (1) non-destructive `flushSnapshotNow(keepActiveEditor: true)` keeps inline cell editing open (`⌘Tab` safety!), AND
        // (2) `redactLockedNotesAcrossAllPages` (`stopEditing(true)`) discards the plaintext editor buffer AND scrubs inactive `pg.node` + undo history!
        var startedInlineEdit = false
        webView.callAsyncJavaScript(
            """
            const ui = window.AexusDrawioBridge.ui;
            ui.selectPage(ui.pages.find(p => p.getId() === 'p2'));
            const cell = ui.editor.graph.getModel().getCell('v_p2');
            ui.editor.graph.startEditingAtCell(cell);
            return ui.editor.graph.isEditing();
            """,
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let editing = val as? Bool {
                startedInlineEdit = editing
            }
        }
        XCTAssertTrue(waitUntil(timeout: 3.0) { startedInlineEdit })

        var nonDestructiveFlushDone = false
        controller.flushSnapshotNow(keepActiveEditor: true) {
            nonDestructiveFlushDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 3.0) { nonDestructiveFlushDone })

        var stillEditingAfterKeepFlush = false
        var checkedEditingState = false
        webView.callAsyncJavaScript(
            "return window.AexusDrawioBridge.ui.editor.graph.isEditing();",
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let flag = val as? Bool {
                stillEditingAfterKeepFlush = flag
            }
            checkedEditingState = true
        }
        XCTAssertTrue(waitUntil(timeout: 3.0) { checkedEditingState })
        XCTAssertTrue(stillEditingAfterKeepFlush, "flushSnapshotNow(keepActiveEditor: true) must NOT close active inline cell editing")

        // Redact locked note across all pages -> projected spec block on Page-1 (`v_spec`) and Page-2 (`v_p2`) must be scrubbed!
        snapshots.removeAll()
        controller.redactLockedNotesAcrossAllPages([page1NoteId, page2NoteId])
        var redactFlushDone = false
        controller.flushSnapshotNow {
            redactFlushDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { redactFlushDone })
        let redactedSnap = try XCTUnwrap(snapshots.last)
        XCTAssertFalse(redactedSnap.xmlContent.contains("\\alpha + \\beta"))
        XCTAssertFalse(redactedSnap.xmlContent.contains("Secret replica metric"))
        XCTAssertFalse(redactedSnap.xmlContent.contains("x &lt; y"))
        XCTAssertTrue(redactedSnap.xmlContent.contains("API Gateway v2"))
        XCTAssertTrue(redactedSnap.xmlContent.contains("Distributed KV Store"))

        // Pressing Undo after locking must NEVER resurrect projected secrets from undoManager history!
        controller.performCommand("undo")
        var postUndoFlushDone = false
        controller.flushSnapshotNow {
            postUndoFlushDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { postUndoFlushDone })
        let postUndoSnap = try XCTUnwrap(snapshots.last)
        XCTAssertFalse(postUndoSnap.xmlContent.contains("Secret replica metric"))
        XCTAssertFalse(postUndoSnap.xmlContent.contains("x &lt; y"))

        exportedFiles.removeAll()
        controller.performCommand("exportPdf")
        XCTAssertTrue(waitUntil(timeout: 6.0) {
            exportedFiles.contains(where: { $0.format == "pdf" && $0.isBase64 })
        })
        if let pdfEvent = exportedFiles.first(where: { $0.format == "pdf" }),
           let pdfData = Data(base64Encoded: pdfEvent.rawDataString) {
            let header = String(decoding: pdfData.prefix(4), as: UTF8.self)
            XCTAssertEqual(header, "%PDF")
        } else {
            XCTFail("Expected valid base64 PDF export payload")
        }

        // Verify 100% offline 2x Retina PNG export (`exportRetinaPNG`) produces valid PNG magic bytes (`89 50 4E 47`)
        exportedFiles.removeAll()
        controller.exportRetinaPNG(scale: 2, transparent: false)
        XCTAssertTrue(waitUntil(timeout: 6.0) {
            exportedFiles.contains(where: { $0.format == "png" && $0.isBase64 })
        })
        if let pngEvent = exportedFiles.first(where: { $0.format == "png" }),
           let pngData = Data(base64Encoded: pngEvent.rawDataString),
           pngData.count >= 8 {
            XCTAssertEqual(Array(pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        } else {
            XCTFail("Expected valid base64 Retina PNG export payload")
        }

        // 6. Verify deleted-cell (`mxChildChange`), deleted-page (`ChangePage`), and unbound-cell (`mxValueChange`)
        // undo history scrubbing (`NCR1-02`) AND soft-deleted note rebinding (`NCR1-04`)!
        let delCellNoteId = UUID()
        let delPageNoteId = UUID()
        let unbindNoteId = UUID()
        let trashedRebindNoteId = UUID()
        var setupHistoryCasesDone = false
        var undoMarkAfterSetup = 0
        webView.callAsyncJavaScript(
            """
            const b = window.AexusDrawioBridge;
            const ui = b.ui;
            const graph = ui.editor.graph;
            const model = graph.getModel();
            ui.selectPage(ui.pages[0]);
            const parent = graph.getDefaultParent();

            const mkUO = (title, secret, nid) => {
              const doc = mxUtils.createXmlDocument();
              const uo = doc.createElement('UserObject');
              uo.setAttribute('label', '<b>' + title + '</b><div data-aexus-spec="1">' + secret + '</div>');
              uo.setAttribute('aexusNoteId', nid);
              return uo;
            };

            // (a) Insert 3 vertices on Page-1 + 1 vertex on a temporary page, then record `indexOfNextAdd`!
            let vDelCell, vUnbind;
            model.beginUpdate();
            try {
              vDelCell = graph.insertVertex(parent, 'v_del_cell', mkUO('DelCellNode', 'TOP_SECRET_DEL_CELL', delCellNid), 40, 260, 160, 70, 'rounded=1;html=1;');
              vUnbind = graph.insertVertex(parent, 'v_unbind_cell', mkUO('UnbindNode', 'TOP_SECRET_UNBOUND', unbindNid), 240, 260, 160, 70, 'rounded=1;html=1;');
              graph.insertVertex(parent, 'v_trashed_cell', mkUO('TrashedNode', 'Public text', trashedNid), 440, 260, 160, 70, 'rounded=1;html=1;');
            } finally {
              model.endUpdate();
            }

            const tempPage = ui.insertPage();
            ui.selectPage(tempPage);
            model.beginUpdate();
            try {
              graph.insertVertex(graph.getDefaultParent(), 'v_del_page', mkUO('DelPageNode', '$$TOP_SECRET_DEL_PAGE$$', delPageNid), 60, 60, 160, 70, 'rounded=1;html=1;');
            } finally {
              model.endUpdate();
            }
            ui.selectPage(ui.pages[0]);
            const markAfterSetup = ui.editor.undoManager.indexOfNextAdd;

            // (b) Perform 3 destructive/unbinding edits that push pre-lock secret states into `undoManager.history`:
            graph.removeCells([vDelCell]);
            model.beginUpdate();
            try {
              model.setValue(vUnbind, '<b>UnbindNode</b>');
            } finally {
              model.endUpdate();
            }
            ui.removePage(tempPage);
            return markAfterSetup;
            """,
            arguments: [
                "delCellNid": delCellNoteId.uuidString.uppercased(),
                "delPageNid": delPageNoteId.uuidString.uppercased(),
                "unbindNid": unbindNoteId.uuidString.uppercased(),
                "trashedNid": trashedRebindNoteId.uuidString.uppercased()
            ],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let m = val as? Int {
                undoMarkAfterSetup = m
            }
            setupHistoryCasesDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { setupHistoryCasesDone })

        // Sync metadata marking those 3 notes as locked/redacted and `trashedRebindNoteId` as `isDeleted: true`
        controller.syncNoteMetadataOverlays([
            DrawioNoteOverlayMetadata(
                noteId: delCellNoteId, title: "DelCellNode", snippet: "Locked Note", folderName: "Notes",
                folderColorHex: "#F08705", tags: [], wordCount: 0, checklistDone: 0, checklistTotal: 0,
                hasMath: false, hasTables: false, hasAttachments: false, isPinned: false,
                isLocked: true, isRedacted: true, isDeleted: false
            ),
            DrawioNoteOverlayMetadata(
                noteId: delPageNoteId, title: "DelPageNode", snippet: "Locked Note", folderName: "Notes",
                folderColorHex: "#F08705", tags: [], wordCount: 0, checklistDone: 0, checklistTotal: 0,
                hasMath: false, hasTables: false, hasAttachments: false, isPinned: false,
                isLocked: true, isRedacted: true, isDeleted: false
            ),
            DrawioNoteOverlayMetadata(
                noteId: unbindNoteId, title: "UnbindNode", snippet: "Locked Note", folderName: "Notes",
                folderColorHex: "#F08705", tags: [], wordCount: 0, checklistDone: 0, checklistTotal: 0,
                hasMath: false, hasTables: false, hasAttachments: false, isPinned: false,
                isLocked: true, isRedacted: true, isDeleted: false
            ),
            DrawioNoteOverlayMetadata(
                noteId: trashedRebindNoteId, title: "TrashedNode", snippet: "", folderName: "Notes",
                folderColorHex: "#F08705", tags: [], wordCount: 0, checklistDone: 0, checklistTotal: 0,
                hasMath: false, hasTables: false, hasAttachments: false, isPinned: false,
                isLocked: false, isRedacted: false, isDeleted: true
            )
        ])
        controller.redactLockedNotesAcrossAllPages([delCellNoteId, delPageNoteId, unbindNoteId])

        // Undo exact destructive edits back to `undoMarkAfterSetup` so `tempPage`/`v_del_page`, `v_del_cell`, AND `v_unbind_cell`
        // are all restored LIVE on the diagram, AND rebind `v_trashed_cell` -> ZERO secrets may reappear!
        var multiUndoDone = false
        webView.callAsyncJavaScript(
            """
            const ui = window.AexusDrawioBridge.ui;
            const um = ui.editor.undoManager;
            let guard = 0;
            while (um.indexOfNextAdd > targetMark && guard < 12) {
              if (ui.actions.get('undo')) ui.actions.get('undo').funct();
              guard++;
            }
            ui.selectPage(ui.pages[0]);
            const freshRebound = window.AexusDrawioBridge.createAndBindNoteForCell('v_trashed_cell');
            return freshRebound || '';
            """,
            arguments: ["targetMark": undoMarkAfterSetup],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let reboundStr = val as? String {
                XCTAssertFalse(reboundStr.isEmpty)
                XCTAssertNotEqual(reboundStr.uppercased(), trashedRebindNoteId.uuidString.uppercased())
            } else {
                XCTFail("Expected createAndBindNoteForCell to mint a new UUID over a soft-deleted noteId")
            }
            multiUndoDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { multiUndoDone })

        snapshots.removeAll()
        var afterMultiUndoFlush = false
        controller.flushSnapshotNow {
            afterMultiUndoFlush = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { afterMultiUndoFlush })
        let scrubbedUndoSnap = try XCTUnwrap(snapshots.last)
        XCTAssertTrue(scrubbedUndoSnap.xmlContent.contains("DelCellNode"))
        XCTAssertTrue(scrubbedUndoSnap.xmlContent.contains("DelPageNode"))
        XCTAssertTrue(scrubbedUndoSnap.xmlContent.contains("UnbindNode"))
        XCTAssertFalse(scrubbedUndoSnap.xmlContent.contains("TOP_SECRET_DEL_CELL"))
        XCTAssertFalse(scrubbedUndoSnap.xmlContent.contains("TOP_SECRET_DEL_PAGE"))
        XCTAssertFalse(scrubbedUndoSnap.xmlContent.contains("TOP_SECRET_UNBOUND"))

        // 7. Verify KVO `isCanvasFirstResponder`, Multi-Window Key Transition (`NCR1-01`), and hidden keep-alive release!
        let secondaryWindow = NSWindow(
            contentRect: NSRect(x: 50, y: 50, width: 420, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        _ = window.makeFirstResponder(webView)
        XCTAssertTrue(webView.hasResponderFocus)
        XCTAssertTrue(controller.isCanvasFirstResponder)
        _ = window.makeFirstResponder(siblingField)
        XCTAssertFalse(controller.isCanvasFirstResponder)
        _ = window.makeFirstResponder(webView)
        XCTAssertTrue(controller.isCanvasFirstResponder)

        // Simulate main window resigning key while `NSApp.keyWindow == nil` (exact `didResignKey` window-switch moment!)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(controller.isCanvasFirstResponder)

        // Simulate main window becoming key again -> canvas focus restores
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertTrue(controller.isCanvasFirstResponder)

        // Simulate secondary Quick Note / Detached window becoming key -> canvas focus immediately clears
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: secondaryWindow)
        XCTAssertFalse(controller.isCanvasFirstResponder)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertTrue(controller.isCanvasFirstResponder)

        // 8. Verify F1-01: Dangling/foreign `aexusNoteId` recovery + `unbindNotesFromAllPages` scrubbing `undoManager.history`!
        let foreignOrphanId1 = UUID()
        let foreignOrphanId2 = UUID()
        let purgedHistoryNoteId = UUID()
        controller.syncNoteMetadataOverlays([
            DrawioNoteOverlayMetadata(
                noteId: purgedHistoryNoteId, title: "PurgeUndoNode", snippet: "", folderName: "Notes",
                folderColorHex: "#F08705", tags: [], wordCount: 2, checklistDone: 0, checklistTotal: 0,
                hasMath: false, hasTables: false, hasAttachments: false, isPinned: false,
                isLocked: false, isRedacted: false, isDeleted: false
            )
        ])

        var f101SetupDone = false
        var markBeforeLabelEdit: Int = 0
        var reboundSingleId: String = ""
        var batchBoundCount: Int = -1
        var pendingRecognizedBeforeSync: Bool = false
        webView.callAsyncJavaScript(
            """
            const bridge = window.AexusDrawioBridge;
            const ui = bridge.ui;
            const graph = ui.editor.graph;
            const model = graph.getModel();
            const mkForeignUO = (title, nid) => {
              const doc = mxUtils.createXmlDocument();
              const uo = doc.createElement('UserObject');
              uo.setAttribute('label', '<b>' + title + '</b>');
              uo.setAttribute('aexusNoteId', nid);
              return uo;
            };
            bridge.isApplyingExternalSync = true;
            model.beginUpdate();
            let vOrphan1, vOrphan2, vPurgeHist;
            try {
              vOrphan1 = graph.insertVertex(graph.getDefaultParent(), 'v_orphan_1', mkForeignUO('Foreign1', orphan1), 40, 320, 150, 60, 'rounded=1;html=1;');
              vOrphan2 = graph.insertVertex(graph.getDefaultParent(), 'v_orphan_2', mkForeignUO('Foreign2', orphan2), 220, 320, 150, 60, 'rounded=1;html=1;');
              vPurgeHist = graph.insertVertex(graph.getDefaultParent(), 'v_purge_hist', mkForeignUO('PurgeBeforeEdit', purgeNid), 400, 320, 160, 60, 'rounded=1;html=1;');
            } finally {
              model.endUpdate();
              bridge.isApplyingExternalSync = false;
            }

            // (a) Dangling/foreign UUIDs absent from `noteMetadataMap` must NOT deadlock `createAndBindNoteForCell` or `autoBindAllUnboundPrimaryVertices`
            const mintedSingle = bridge.createAndBindNoteForCell('v_orphan_1') || '';
            // Immediately after minting (before Native replies with `syncNoteMetadataOverlays`), `_pendingCreatedNoteIds` must recognize `mintedSingle` as live!
            const recognizedImmediately = (bridge.createAndBindNoteForCell('v_orphan_1') === mintedSingle);
            const batchMinted = bridge.autoBindAllUnboundPrimaryVertices();

            // (b) Record a label edit on `v_purge_hist` so `mxValueChange.previous` holds `aexusNoteId=purgeNid` in `undoManager.history`
            const mark = ui.editor.undoManager.indexOfNextAdd;
            model.beginUpdate();
            try {
              model.setValue(vPurgeHist, '<b>PurgeAfterEdit</b>');
            } finally {
              model.endUpdate();
            }
            return {
              mark: mark,
              mintedSingle: mintedSingle,
              recognizedImmediately: recognizedImmediately,
              batchMinted: batchMinted
            };
            """,
            arguments: [
                "orphan1": foreignOrphanId1.uuidString.uppercased(),
                "orphan2": foreignOrphanId2.uuidString.uppercased(),
                "purgeNid": purgedHistoryNoteId.uuidString.uppercased()
            ],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let dict = val as? [String: Any] {
                markBeforeLabelEdit = (dict["mark"] as? Int) ?? 0
                reboundSingleId = (dict["mintedSingle"] as? String) ?? ""
                pendingRecognizedBeforeSync = (dict["recognizedImmediately"] as? Bool) ?? false
                batchBoundCount = (dict["batchMinted"] as? Int) ?? -1
            }
            f101SetupDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { f101SetupDone })
        XCTAssertFalse(reboundSingleId.isEmpty)
        XCTAssertNotEqual(reboundSingleId.uppercased(), foreignOrphanId1.uuidString.uppercased())
        XCTAssertTrue(pendingRecognizedBeforeSync)
        XCTAssertGreaterThanOrEqual(batchBoundCount, 1)

        // Permanently unbind `purgedHistoryNoteId` and then press Undo -> `purgedHistoryNoteId` MUST NOT resurrect!
        controller.unbindNotesFromAllPages([purgedHistoryNoteId])
        var undoAfterPurgeDone = false
        var cellNoteIdAfterUndo: String = "UNSET"
        webView.callAsyncJavaScript(
            """
            const bridge = window.AexusDrawioBridge;
            const ui = bridge.ui;
            const um = ui.editor.undoManager;
            let guard = 0;
            while (um.indexOfNextAdd > targetMark && guard < 6) {
              if (ui.actions.get('undo')) ui.actions.get('undo').funct();
              guard++;
            }
            const c = ui.editor.graph.getModel().getCell('v_purge_hist');
            const v = c ? c.value : null;
            return (v && v.nodeType === 1 && v.getAttribute) ? (v.getAttribute('aexusNoteId') || '') : '';
            """,
            arguments: ["targetMark": markBeforeLabelEdit],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let s = val as? String {
                cellNoteIdAfterUndo = s
            }
            undoAfterPurgeDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { undoAfterPurgeDone })
        XCTAssertEqual(cellNoteIdAfterUndo, "", "Undo after permanent note deletion must never resurrect purged aexusNoteId from mxValueChange.previous / repairIntent")

        snapshots.removeAll()
        var postPurgeFlush = false
        controller.flushSnapshotNow {
            postPurgeFlush = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { postPurgeFlush })
        let postPurgeSnap = try XCTUnwrap(snapshots.last)
        XCTAssertFalse(postPurgeSnap.xmlContent.localizedCaseInsensitiveContains(purgedHistoryNoteId.uuidString))
        XCTAssertFalse(postPurgeSnap.xmlContent.localizedCaseInsensitiveContains(foreignOrphanId1.uuidString))
        XCTAssertFalse(postPurgeSnap.xmlContent.localizedCaseInsensitiveContains(foreignOrphanId2.uuidString))

        hostingView.rootView = DrawioWebCanvasRepresentable(controller: controller, isDark: false, isActive: false)
        hostingView.layoutSubtreeIfNeeded()
        _ = waitUntil(timeout: 0.2) { webView.isHidden }
        XCTAssertFalse(webView.isCanvasActive)
        XCTAssertTrue(webView.isHidden)
        XCTAssertFalse(webView.hasResponderFocus)
        XCTAssertFalse(controller.isCanvasFirstResponder)
        XCTAssertNil(AexusDrawioWKWebView.focusedController)
    }

    func testNodeFlowUniversalBindingDoubleClickJumpEditLabelAndReturnLanding() throws {
        let prevLang = L10n.currentLanguage
        defer { L10n.setLanguage(prevLang) }
        L10n.setLanguage(.zhHans)

        let controller = DrawioCanvasController()
        var openedEvents: [DrawioOpenBoundNoteEvent] = []
        controller.onOpenBoundNote = { ev in
            openedEvents.append(ev)
        }

        let representable = DrawioWebCanvasRepresentable(controller: controller, isDark: false)
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1080, height: 740),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let hostingView = NSHostingView(rootView: representable)
        hostingView.frame = NSRect(x: 0, y: 0, width: 1080, height: 740)
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertTrue(
            waitUntil(timeout: 15.0) { controller.isEngineReady },
            "Draw.io offline WKWebView engine must signal ready"
        )

        let targetNoteId = UUID()
        let xml = """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
          <diagram id="nf_p1" name="Flow">
            <mxGraphModel dx="1200" dy="800" grid="1" math="1">
              <root>
                <mxCell id="0"/>
                <mxCell id="1" parent="0"/>
                <mxCell id="shape_diamond" value="Decision Gate" style="rhombus;whiteSpace=wrap;html=1;" vertex="1" parent="1">
                  <mxGeometry x="120" y="140" width="160" height="90" as="geometry"/>
                </mxCell>
                <mxCell id="shape_unbound" value="Free Note Box" style="rounded=1;whiteSpace=wrap;html=1;" vertex="1" parent="1">
                  <mxGeometry x="380" y="140" width="180" height="80" as="geometry"/>
                </mxCell>
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """
        let diagram = DrawioDiagram(title: "Order Pipeline", xmlContent: xml, pageCount: 1)
        controller.syncNoteMetadataOverlays([
            DrawioNoteOverlayMetadata(
                noteId: targetNoteId,
                title: "Decision Gate Spec",
                snippet: "Routing criteria",
                folderName: "Architecture",
                folderColorHex: "#007AFF",
                tags: ["flow"],
                wordCount: 84,
                checklistDone: 0,
                checklistTotal: 0,
                hasMath: false,
                hasTables: false,
                hasAttachments: false,
                isPinned: false,
                isLocked: false,
                isRedacted: false,
                isDeleted: false
            )
        ])
        controller.loadDiagram(diagram, darkMode: false)
        _ = waitUntil(timeout: 0.7) { false }

        guard let webView = findWebView(in: hostingView) else {
            XCTFail("Expected AexusDrawioWKWebView inside hostingView")
            return
        }

        // 1. Bind arbitrary diamond shape to targetNoteId -> verify aexusNoteId + overlay badge rendered
        controller.bindCellToExistingNote(cellId: "shape_diamond", noteId: targetNoteId, noteTitle: "Decision Gate Spec")
        var bindCheck: [String: Any] = [:]
        var bindDone = false
        _ = waitUntil(timeout: 0.35) { false }
        webView.callAsyncJavaScript(
            """
            const b = window.AexusDrawioBridge;
            const g = b.ui.editor.graph;
            const m = g.getModel();
            const cell = m.getCell('shape_diamond');
            const noteId = (cell && cell.value && cell.value.getAttribute) ? cell.value.getAttribute('aexusNoteId') : null;
            const overlays = g.getCellOverlays(cell) || [];
            return { noteId: noteId, overlayCount: overlays.length };
            """,
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let dict = val as? [String: Any] {
                bindCheck = dict
            }
            bindDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { bindDone })
        XCTAssertEqual((bindCheck["noteId"] as? String)?.uppercased(), targetNoteId.uuidString.uppercased())
        XCTAssertGreaterThan(bindCheck["overlayCount"] as? Int ?? 0, 0, "Bound shape must render a link badge overlay")

        // 2. Double-click BOUND diamond shape -> consumes inline editing & emits openBoundNote!
        openedEvents.removeAll()
        var dblBoundResult: [String: Any] = [:]
        var dblBoundDone = false
        webView.callAsyncJavaScript(
            """
            const g = window.AexusDrawioBridge.ui.editor.graph;
            const cell = g.getModel().getCell('shape_diamond');
            g.setSelectionCell(cell);
            const ev = new mxEventObject(mxEvent.DOUBLE_CLICK, 'event', new MouseEvent('dblclick', { bubbles: true }), 'cell', cell);
            g.fireEvent(ev);
            return { isEditing: g.isEditing(), consumed: !!ev.isConsumed() };
            """,
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let dict = val as? [String: Any] {
                dblBoundResult = dict
            }
            dblBoundDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { dblBoundDone })
        XCTAssertEqual(dblBoundResult["isEditing"] as? Bool, false, "Double-clicking bound shape must NOT enter inline text editing")
        XCTAssertEqual(dblBoundResult["consumed"] as? Bool, true)
        XCTAssertTrue(waitUntil(timeout: 3.0) {
            openedEvents.contains(where: { $0.cellId == "shape_diamond" && $0.noteId == targetNoteId })
        }, "Double-clicking bound shape must emit openBoundNote event to Swift")

        // 3. Double-click UNBOUND shape -> preserves normal Draw.io inline editing
        var dblUnboundEditing = false
        var dblUnboundDone = false
        webView.callAsyncJavaScript(
            """
            const g = window.AexusDrawioBridge.ui.editor.graph;
            const cell = g.getModel().getCell('shape_unbound');
            g.setSelectionCell(cell);
            g.dblClick(new MouseEvent('dblclick', { bubbles: true }), cell);
            const editing = g.isEditing();
            if (editing) g.stopEditing(true);
            return editing;
            """,
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let flag = val as? Bool {
                dblUnboundEditing = flag
            }
            dblUnboundDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { dblUnboundDone })
        XCTAssertTrue(dblUnboundEditing, "Double-clicking unbound shape must keep standard inline label editing")

        // 4. Edit label on bound shape via explicit F2 / editSelectedCellLabel works
        controller.editSelectedCellLabel(cellId: "shape_diamond")
        _ = waitUntil(timeout: 0.35) { false }
        var boundEditStarted = false
        var boundEditDone = false
        webView.callAsyncJavaScript(
            """
            const g = window.AexusDrawioBridge.ui.editor.graph;
            const editing = g.isEditing();
            if (editing) g.stopEditing(true);
            return editing;
            """,
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let flag = val as? Bool {
                boundEditStarted = flag
            }
            boundEditDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { boundEditDone })
        XCTAssertTrue(boundEditStarted, "Bound shape must remain editable via F2 / editSelectedCellLabel")

        // 5. Return landing (`focusAndSelectCell`) + zero-flicker live language switch (`setLanguage`)
        controller.setLanguage("en")
        controller.focusAndSelectCell(cellId: "shape_diamond", pageId: "nf_p1", haloDurationMs: 820)
        _ = waitUntil(timeout: 0.4) { false }
        var returnCheck: [String: Any] = [:]
        var returnDone = false
        webView.callAsyncJavaScript(
            """
            const b = window.AexusDrawioBridge;
            const g = b.ui.editor.graph;
            const sel = g.getSelectionCell();
            return {
              selectedId: sel ? String(sel.id) : '',
              lang: b.language || ''
            };
            """,
            arguments: [:],
            in: nil as WKFrameInfo?,
            in: WKContentWorld.page
        ) { res in
            if case .success(let val) = res, let dict = val as? [String: Any] {
                returnCheck = dict
            }
            returnDone = true
        }
        XCTAssertTrue(waitUntil(timeout: 4.0) { returnDone })
        XCTAssertEqual(returnCheck["selectedId"] as? String, "shape_diamond")
        XCTAssertEqual(returnCheck["lang"] as? String, "en")
    }

    func testSchemeHandlerHeadRequestOmitsBodyAndDevBridgeOverrideResolves() throws {
        let handler = DrawioSchemeHandler()
        XCTAssertNotNil(handler.webappRootURL)
        XCTAssertNotNil(handler.bridgeOverrideRootURL, "Repo dev mode should resolve Resources/drawio-bridge live overlay directory")

        let urlZh = DrawioSchemeHandler.makeEntryURL(isDark: true, languageCode: "zh")
        XCTAssertTrue(urlZh.absoluteString.contains("lang=zh"))
        XCTAssertTrue(urlZh.absoluteString.contains("dark=1"))
        let urlEn = DrawioSchemeHandler.makeEntryURL(isDark: false, languageCode: "en")
        XCTAssertTrue(urlEn.absoluteString.contains("lang=en"))
        XCTAssertTrue(urlEn.absoluteString.contains("dark=0"))

        let dummyWebView = WKWebView(frame: .zero)
        let targetURL = try XCTUnwrap(URL(string: "aexus-drawio://app/js/PostConfig.js"))

        final class MockSchemeTask: NSObject, WKURLSchemeTask {
            let request: URLRequest
            var receivedResponse: URLResponse?
            var receivedData = Data()
            var didFinishCalled = false
            var failedError: Error?

            init(request: URLRequest) {
                self.request = request
            }

            func didReceive(_ response: URLResponse) {
                self.receivedResponse = response
            }

            func didReceive(_ data: Data) {
                self.receivedData.append(data)
            }

            func didFinish() {
                self.didFinishCalled = true
            }

            func didFailWithError(_ error: any Error) {
                self.failedError = error
            }
        }

        var headReq = URLRequest(url: targetURL)
        headReq.httpMethod = "HEAD"
        let headTask = MockSchemeTask(request: headReq)
        handler.webView(dummyWebView, start: headTask)
        XCTAssertTrue(waitUntil(timeout: 3.0) { headTask.didFinishCalled })
        XCTAssertNil(headTask.failedError)
        let httpResp = try XCTUnwrap(headTask.receivedResponse as? HTTPURLResponse)
        XCTAssertEqual(httpResp.statusCode, 200)
        let contentLen = Int(httpResp.value(forHTTPHeaderField: "Content-Length") ?? "0") ?? 0
        XCTAssertGreaterThan(contentLen, 1000)
        XCTAssertEqual(headTask.receivedData.count, 0, "HEAD requests must NOT emit body bytes")

        var getReq = URLRequest(url: targetURL)
        getReq.httpMethod = "GET"
        let getTask = MockSchemeTask(request: getReq)
        handler.webView(dummyWebView, start: getTask)
        XCTAssertTrue(waitUntil(timeout: 3.0) { getTask.didFinishCalled })
        XCTAssertEqual(getTask.receivedData.count, contentLen)
    }

    private func findWebView(in root: NSView) -> AexusDrawioWKWebView? {
        if let w = root as? AexusDrawioWKWebView { return w }
        for sub in root.subviews {
            if let found = findWebView(in: sub) { return found }
        }
        return nil
    }
}
