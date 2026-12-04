import XCTest
import AppKit
import SwiftUI
import WebKit
@testable import AexusCore
@testable import AexusGraph

/// Exercises the actual hidden WKWebView -> checked capture -> SQLite COMMIT boundary.
@MainActor
final class V2ManagerDrawioCheckedFlushTests: XCTestCase {
    private enum FixtureFailure: Error { case timeout, javaScript, unexpectedSuccess }
    private func waitUntil(_ timeout: TimeInterval = 12, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        return condition()
    }

    private func webView(in view: NSView) -> AexusDrawioWKWebView? {
        if let web = view as? AexusDrawioWKWebView { return web }
        for child in view.subviews {
            if let found = webView(in: child) { return found }
        }
        return nil
    }

    @discardableResult
    private func script(_ source: String, on web: WKWebView) throws -> Any {
        var outcome: Result<Any, Error>?
        web.callAsyncJavaScript(source, arguments: [:], in: nil, in: .page) { outcome = $0 }
        guard waitUntil(6, { outcome != nil }), let outcome else { throw FixtureFailure.timeout }
        return try outcome.get()
    }

    private func checked(
        _ controller: DrawioCanvasController,
        consumer: @escaping @MainActor (DrawioSnapshotEvent) throws -> Void
    ) throws -> Result<Void, Error> {
        var outcome: Result<Void, Error>?
        var callbacks = 0
        controller.flushSnapshotChecked(consumeSnapshot: consumer) {
            callbacks += 1
            outcome = $0
        }
        guard waitUntil(7, { outcome != nil }), let outcome else { throw FixtureFailure.timeout }
        XCTAssertEqual(callbacks, 1)
        return outcome
    }

    private func requireFailure(_ result: Result<Void, Error>, file: StaticString = #filePath, line: UInt = #line) {
        if case .success = result { XCTFail("Unconfirmed capture must not succeed", file: file, line: line) }
    }

    func testNeverOpenedSucceedsAndQueuedUnreadyCanvasFailsWithoutConsumer() throws {
        let controller = DrawioCanvasController()
        var consumes = 0
        try checked(controller) { _ in consumes += 1 }.get()
        XCTAssertEqual(consumes, 0)
        controller.loadDiagram(DrawioDiagram(title: "Not yet attached"), darkMode: false)
        requireFailure(try checked(controller) { _ in consumes += 1 })
        XCTAssertEqual(consumes, 0)
    }

    func testLiveCheckedCaptureCommitsRetriesFaultsAndRejectsUnconfirmedOrDeletedState() throws {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusManagerCheckedDrawio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try DatabaseManager(databaseURL: directory.appendingPathComponent("test.sqlite"))
        let repository = DrawioRepository(database: database)
        let xml = """
        <mxfile host="AexusNotes" type="device">
          <diagram id="page-1" name="Page-1"><mxGraphModel><root>
          <mxCell id="0"/><mxCell id="1" parent="0"/>
          <mxCell id="node-one" value="Durable source" style="rounded=1;whiteSpace=wrap;html=1;" vertex="1" parent="1">
          <mxGeometry x="80" y="80" width="180" height="70" as="geometry"/>
          </mxCell></root></mxGraphModel></diagram>
        </mxfile>
        """
        let diagram = try repository.createDiagram(title: "Checked canvas", xmlContent: xml,
                                                    autoBindNewNodes: false, syncEdgesToNoteLinks: false)
        let controller = DrawioCanvasController()
        let host = NSHostingView(rootView: DrawioWebCanvasRepresentable(controller: controller, isDark: false))
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1000, height: 700),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        host.layoutSubtreeIfNeeded()
        defer { window.contentView = nil; window.close() }
        XCTAssertFalse(window.isVisible)
        guard waitUntil(20, { controller.isEngineReady }) else { throw FixtureFailure.timeout }
        let web = try XCTUnwrap(webView(in: host))
        controller.loadDiagram(diagram, darkMode: false)
        guard waitUntil(8, { controller.activeDiagramId == diagram.id && !controller.pages.isEmpty }) else {
            throw FixtureFailure.timeout
        }
        // Await the real bridge's matching graph, without relying on a screenshot or fabricated payload.
        let loadDeadline = Date().addingTimeInterval(8)
        var loaded = false
        while Date() < loadDeadline && !loaded {
            loaded = (try script("""
                const b = window.AexusDrawioBridge;
                return b && String(b.diagramId).toUpperCase() === '\(diagram.id.uuidString)' &&
                       !!b.ui.editor.graph.getModel().getCell('node-one');
                """, on: web) as? Bool) == true
            if !loaded { RunLoop.current.run(until: Date().addingTimeInterval(0.025)) }
        }
        guard loaded else { throw FixtureFailure.timeout }

        var consumers = 0
        var committedXML: String?
        let persist: @MainActor (DrawioSnapshotEvent) throws -> Void = { snapshot in
            consumers += 1
            try repository.saveDiagramSnapshotAndBindingsChecked(
                diagramId: snapshot.diagramId, xmlContent: snapshot.xmlContent,
                svgPreview: snapshot.svgPreview, nodeCount: snapshot.nodeCount,
                edgeCount: snapshot.edgeCount, pageCount: snapshot.pageCount, bindings: snapshot.bindings
            )
            // This read occurs only after the repository's actual COMMIT returns.
            let stored = try XCTUnwrap(repository.fetchDiagram(id: diagram.id))
            XCTAssertEqual(stored.xmlContent, snapshot.xmlContent)
            committedXML = snapshot.xmlContent
        }
        try checked(controller, consumer: persist).get()
        XCTAssertEqual(consumers, 1)
        XCTAssertNotNil(committedXML)

        try database.inTransaction { connection in
            try connection.execute("""
                CREATE TRIGGER manager_reject_drawio BEFORE UPDATE ON drawio_diagrams
                BEGIN SELECT RAISE(ABORT, 'manager checked snapshot fault'); END;
                """)
        }
        let beforeFailure = try repository.fetchDiagram(id: diagram.id)
        requireFailure(try checked(controller, consumer: persist))
        XCTAssertEqual(try repository.fetchDiagram(id: diagram.id), beforeFailure)
        try database.inTransaction { try $0.execute("DROP TRIGGER manager_reject_drawio;") }
        try checked(controller, consumer: persist).get()

        let priorConsumers = consumers
        try script("""
            const b = window.AexusDrawioBridge;
            window.__managerOriginalComposition = b.isComposing;
            b.isComposing = function() { return true; };
            return true;
            """, on: web)
        requireFailure(try checked(controller, consumer: persist))
        XCTAssertEqual(consumers, priorConsumers)
        try script("""
            const b = window.AexusDrawioBridge;
            b.isComposing = window.__managerOriginalComposition;
            delete window.__managerOriginalComposition;
            window.__managerOriginalFlush = b.flushSnapshotNow;
            b.flushSnapshotNow = function() { return {diagramId: b.diagramId}; };
            return true;
            """, on: web)
        requireFailure(try checked(controller, consumer: persist))
        XCTAssertEqual(consumers, priorConsumers)
        try script("""
            const b = window.AexusDrawioBridge;
            b.flushSnapshotNow = window.__managerOriginalFlush;
            delete window.__managerOriginalFlush;
            return true;
            """, on: web)
        try checked(controller, consumer: persist).get()

        try repository.deleteDiagram(id: diagram.id)
        requireFailure(try checked(controller, consumer: persist))
        XCTAssertNil(try repository.fetchDiagram(id: diagram.id))
        XCTAssertFalse(window.isVisible)
    }
}

@MainActor
extension V2ManagerDrawioCheckedFlushTests {
    /// Real hidden WKWebView checked-capture lifecycle regression.
    /// This models a same-ID store replacement boundary; it does not exercise BackupManager
    /// or inject a native-persistence rotation failure.
    func testCheckedCaptureFromPriorStoreLifetimeCannotOverwriteSameIDRestoredXML() throws {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusManagerDrawioReplacement-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let database = try DatabaseManager(databaseURL: directory.appendingPathComponent("test.sqlite"))
        let repository = DrawioRepository(database: database)
        let originalValue = "Before-store-replacement"
        let restoredValue = "After-store-replacement"
        let originalXML = """
        <mxfile host="AexusNotes" type="device">
          <diagram id="page-1" name="Page-1"><mxGraphModel><root>
          <mxCell id="0"/><mxCell id="1" parent="0"/>
          <mxCell id="node-one" value="Before-store-replacement" style="rounded=1;whiteSpace=wrap;html=1;" vertex="1" parent="1">
          <mxGeometry x="80" y="80" width="180" height="70" as="geometry"/>
          </mxCell></root></mxGraphModel></diagram>
        </mxfile>
        """
        let restoredXML = originalXML.replacingOccurrences(of: originalValue, with: restoredValue)
        XCTAssertNotEqual(originalXML, restoredXML)
        let diagram = try repository.createDiagram(
            title: "Store replacement capture", xmlContent: originalXML,
            autoBindNewNodes: false, syncEdgesToNoteLinks: false
        )

        let controller = DrawioCanvasController()
        let host = NSHostingView(rootView: DrawioWebCanvasRepresentable(controller: controller, isDark: false))
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1000, height: 700),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        host.layoutSubtreeIfNeeded()
        defer { window.contentView = nil; window.close() }
        XCTAssertFalse(window.isVisible)
        guard waitUntil(20, { controller.isEngineReady }) else { throw FixtureFailure.timeout }
        let web = try XCTUnwrap(webView(in: host))

        @MainActor
        func waitForLoadedValue(_ expectedValue: String) throws {
            // Values are fixed ASCII fixture literals; UUID text is generated by Foundation.
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                let matches = (try script("""
                    const b = window.AexusDrawioBridge;
                    if (!b || !b.ui || !b.ui.editor || !b.ui.editor.graph ||
                        String(b.diagramId).toUpperCase() !== '\(diagram.id.uuidString)' ||
                        b.isApplyingExternalSync) return false;
                    const cell = b.ui.editor.graph.getModel().getCell('node-one');
                    return !!cell && String(cell.value) === '\(expectedValue)';
                    """, on: web) as? Bool) == true
                if matches { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.025))
            }
            throw FixtureFailure.timeout
        }

        controller.loadDiagram(diagram, darkMode: false)
        try waitForLoadedValue(originalValue)
        var persistenceCalls = 0
        var committedXML: String?
        let persist: @MainActor (DrawioSnapshotEvent) throws -> Void = { snapshot in
            persistenceCalls += 1
            XCTAssertEqual(snapshot.diagramId, diagram.id)
            try repository.saveDiagramSnapshotAndBindingsChecked(
                diagramId: snapshot.diagramId, xmlContent: snapshot.xmlContent,
                svgPreview: snapshot.svgPreview, nodeCount: snapshot.nodeCount,
                edgeCount: snapshot.edgeCount, pageCount: snapshot.pageCount,
                bindings: snapshot.bindings
            )
            let stored = try XCTUnwrap(repository.fetchDiagram(id: diagram.id))
            XCTAssertEqual(stored.xmlContent, snapshot.xmlContent)
            committedXML = snapshot.xmlContent
        }

        // Positive control: the real loaded bridge and actual SQLite consumer work.
        try checked(controller, consumer: persist).get()
        XCTAssertEqual(persistenceCalls, 1)
        let originalCapturedXML = try XCTUnwrap(committedXML)
        let priorLifecycle = controller.snapshotLifecycleIdentifier
        let restoredRow = try XCTUnwrap(repository.fetchDiagram(id: diagram.id))
        var replacement = restoredRow
        replacement.xmlContent = restoredXML

        var obsoleteConsumers = 0
        var obsoleteCompletions = 0
        var obsoleteOutcome: Result<Void, Error>?
        controller.flushSnapshotChecked(consumeSnapshot: { snapshot in
            obsoleteConsumers += 1
            try persist(snapshot)
        }, completion: { result in
            obsoleteCompletions += 1
            obsoleteOutcome = result
        })

        // Deliberately do not pump the run loop, await, dispatch another Controller command,
        // load a diagram, or detach WebKit between issuing this capture and invalidation.
        // Its native receipt cannot execute until this uninterrupted MainActor turn yields.
        // The real WebKit graph remains the original graph throughout the obsolete capture.
        XCTAssertNil(obsoleteOutcome)
        try repository.saveDiagram(replacement, preserveUpdatedAt: true)
        controller.invalidateSnapshotCapturesAfterStoreReplacement()
        XCTAssertNotEqual(controller.snapshotLifecycleIdentifier, priorLifecycle)
        XCTAssertEqual(controller.activeDiagramId, diagram.id)
        XCTAssertTrue(controller.isEngineReady)
        XCTAssertNil(obsoleteOutcome)
        XCTAssertEqual(obsoleteConsumers, 0)
        XCTAssertEqual(try XCTUnwrap(repository.fetchDiagram(id: diagram.id)).xmlContent, restoredXML)

        guard waitUntil(7, { obsoleteOutcome != nil }) else { throw FixtureFailure.timeout }
        let obsoleteResult = try XCTUnwrap(obsoleteOutcome)
        switch obsoleteResult {
        case .success:
            XCTFail("A capture issued in the retired store lifetime must not succeed")
        case .failure(let error):
            switch error as? DrawioSnapshotFlushError {
            case .some(.captureUnconfirmed):
                break
            default:
                XCTFail("Expected lifecycle rejection, received \(error)")
            }
        }
        XCTAssertEqual(obsoleteCompletions, 1)
        XCTAssertEqual(obsoleteConsumers, 0, "An obsolete response must never invoke persistence")
        XCTAssertEqual(persistenceCalls, 1)
        XCTAssertEqual(try XCTUnwrap(repository.fetchDiagram(id: diagram.id)).xmlContent, restoredXML)

        // Only now may the restored diagram replace the old live graph. Loading earlier
        // would invalidate the old capture independently and make this regression vacuous.
        let restored = try XCTUnwrap(repository.fetchDiagram(id: diagram.id))
        controller.loadDiagram(restored, darkMode: false)
        try waitForLoadedValue(restoredValue)
        try checked(controller, consumer: persist).get()
        XCTAssertEqual(persistenceCalls, 2)
        let freshCapturedXML = try XCTUnwrap(committedXML)
        XCTAssertNotEqual(freshCapturedXML, originalCapturedXML)
        XCTAssertEqual(try XCTUnwrap(repository.fetchDiagram(id: diagram.id)).xmlContent, freshCapturedXML)
        XCTAssertEqual(obsoleteCompletions, 1)
        XCTAssertEqual(obsoleteConsumers, 0)
        XCTAssertFalse(window.isVisible)
    }
}
