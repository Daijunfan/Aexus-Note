#if DEBUG
import AppKit
import SwiftUI
import Combine
import Foundation
import Darwin
import AexusCore

/// Opt-in offscreen instrumentation. No normal application entry point uses this.
@MainActor
enum AppStateBenchmarkRunner {
    static func run(outputDirectory: String) {
        do { try execute(outputDirectory: outputDirectory) }
        catch {
            fputs("AppState benchmark failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func execute(outputDirectory: String) throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["AEXUS_APPSTATE_BENCH_DB"], path.hasPrefix("/") else {
            throw Failure.invalid("AEXUS_APPSTATE_BENCH_DB must be an isolated absolute fixture path")
        }
        let output = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let databaseURL = URL(fileURLWithPath: path)
        let attachmentBase = databaseURL.deletingLastPathComponent().appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentBase, withIntermediateDirectories: true)
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        guard NSApplication.shared.activationPolicy() == .prohibited else { throw Failure.invalid("Activation was not suppressed") }
        let doc = NoteDocument.fromPlainText("Benchmark document\n" + (0..<24).map { "Paragraph \($0): architecture concurrency indexing and editor preservation #benchmark [[Reference]]." }.joined(separator: "\n"))
        if env["AEXUS_APPSTATE_BENCH_PREPARE"] == "1" {
            let db = try DatabaseManager(databaseURL: databaseURL)
            let repository = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: attachmentBase))
            let folder = try repository.defaultNotesFolder()
            let count = try db.perform { try $0.query("SELECT count(*) AS count FROM notes;") { $0.int(0) }.first ?? 0 }
            guard count == 0 else { throw Failure.invalid("Preparation requires an empty isolated fixture") }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            let payload = try encoder.encode(doc)
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let body = doc.segments.map(\.plainText).joined(separator: "\n")
            try db.inTransaction { connection in
                for index in 0..<10_000 {
                    let title = "Benchmark \(index) token\(index % 100)"
                    try connection.run("INSERT INTO notes (id, folder_id, title, snippet, document_json, plain_text, created_at, updated_at, tags_json, is_pinned, sort_order) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", params: [.uuid(id(index)), .uuid(folder.id), .text(title), .text(String(body.prefix(160))), .blob(payload), .text(title + "\n" + body), .date(date), .date(date.addingTimeInterval(Double(index))), .text("[\"benchmark\"]"), .int(index % 17 == 0 ? 1 : 0), .int(Int64(index))])
                    try connection.run("INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES (?, ?, ?, ?, '');", params: [.uuid(id(index)), .text(title), .text(body), .text("benchmark")])
                }
            }
            try db.perform { try $0.execute("PRAGMA wal_checkpoint(TRUNCATE);") }
            try write(["schema": 1, "fixture_notes": 10_000, "document_bytes": payload.count, "prepared": true], to: output.appendingPathComponent("appstate-fixture.json"))
            return
        }

        let priorArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        var arguments = priorArguments
        arguments["aexus.appLanguage"] = "en"
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(priorArguments, forName: UserDefaults.argumentDomain) }
        let start = DispatchTime.now().uptimeNanoseconds
        let state = AppState(databaseURL: databaseURL, attachmentsBaseURL: attachmentBase)
        let initializationMS = elapsed(start)
        let initializationRSS = peakRSS()
        state.sidebarStore.isOnboardingPresented = false
        state.sidebarStore.activeSidebarTab = .explorer
        state.sidebarStore.centerMode = .noteEditor
        state.sidebarStore.explorerScope = .all
        state.sidebarStore.selectedDestination = .allNotes
        state.sidebarStore.isSidebarPanelExpanded = true
        state.navigateToNote(id: id(0))

        let size = NSSize(width: 1220, height: 780)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        let host = NSHostingView(rootView: MainWorkspaceView(appState: state).environment(\.colorScheme, .light).environment(\.locale, Locale(identifier: "en_US")))
        host.frame = NSRect(origin: .zero, size: size)
        let layoutStart = DispatchTime.now().uptimeNanoseconds
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let initialLayoutMS = elapsed(layoutStart)
        pump(0.5)
        host.layoutSubtreeIfNeeded()
        guard !window.isVisible else { throw Failure.invalid("Offscreen window became visible") }
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Failure.invalid("Cannot allocate native raster") }
        let rasterStart = DispatchTime.now().uptimeNanoseconds
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let rasterMS = elapsed(rasterStart)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure.invalid("Cannot encode scene") }
        try png.write(to: output.appendingPathComponent("appstate-10000.png"), options: .atomic)

        var stateChanges = 0
        var sidebarChanges = 0
        let stateSubscription = state.objectWillChange.sink { _ in stateChanges += 1 }
        let sidebarSubscription = state.sidebarStore.objectWillChange.sink { _ in sidebarChanges += 1 }
        var editsMS: [Double] = []
        for index in 0..<100 {
            var edited = doc
            guard case .richText(let segmentID, var paragraphs) = edited.segments[0], !paragraphs.isEmpty, !paragraphs[paragraphs.count - 1].runs.isEmpty else { throw Failure.invalid("Expected rich text fixture") }
            let paragraphIndex = paragraphs.count - 1
            let runIndex = paragraphs[paragraphIndex].runs.count - 1
            paragraphs[paragraphIndex].runs[runIndex].text += String(repeating: "x", count: index + 1)
            edited.segments[0] = .richText(id: segmentID, paragraphs: paragraphs)
            let editStart = DispatchTime.now().uptimeNanoseconds
            state.updateNoteDocument(noteId: id(0), document: edited)
            editsMS.append(elapsed(editStart))
            pump(0.01)
        }
        let duringState = stateChanges, duringSidebar = sidebarChanges
        pump(0.6)
        state.flushPendingSaves(flushDrawioCanvas: false)
        let deferredState = stateChanges - duringState, deferredSidebar = sidebarChanges - duringSidebar
        stateSubscription.cancel()
        sidebarSubscription.cancel()
        let rss = peakRSS()

        let check = try DatabaseManager(databaseURL: databaseURL)
        let repository = NoteRepository(database: check, attachmentStore: AttachmentStore(baseURL: attachmentBase))
        guard let saved = try repository.fetchNote(id: id(0)),
              saved.document.segments.map(\.plainText).joined(separator: "\n") == doc.segments.map(\.plainText).joined(separator: "\n") + String(repeating: "x", count: 100) else {
            throw Failure.invalid("Final edit was not durably persisted")
        }
        let count = try check.perform { try $0.query("SELECT count(*) AS count FROM notes;") { $0.int(0) }.first ?? 0 }
        guard count == 10_000 else { throw Failure.invalid("Fixture note count changed") }
        let sorted = editsMS.sorted()
        try write([
            "schema": "aexus.appstate-benchmark.v1",
            "build_configuration": "debug",
            "fixture_notes": count,
            "window_visible": window.isVisible,
            "metrics": [
                "appstate_initialization_10000": ["median_ms": initializationMS, "samples_ms": [initializationMS]],
                "initial_host_layout_10000": ["median_ms": initialLayoutMS, "samples_ms": [initialLayoutMS]],
                "settled_native_raster_10000": ["median_ms": rasterMS, "samples_ms": [rasterMS]],
                "appstate_edit_submit_100": ["median_ms": (sorted[49] + sorted[50]) / 2, "p99_ms": sorted[98], "samples_ms": editsMS]
            ],
            "notifications": ["appstate_during_typing": duringState, "sidebar_during_typing": duringSidebar, "appstate_after_typing": deferredState, "sidebar_after_typing": deferredSidebar],
            "initialization_peak_rss_bytes": initializationRSS,
            "process_peak_rss_bytes": rss,
            "correctness": ["durable_final_edit": true, "note_count": count],
            "limitations": ["Debug headless application state/layout instrumentation, not installed Release GUI cold launch", "Host layout and settled CPU raster are separate from async content readiness and GPU presentation", "Notification counts are publisher events, not SwiftUI body recomputation or GPU draw counts", "OS file caches are not purged"]
        ], to: output.appendingPathComponent("appstate.json"))
    }

    private enum Failure: Error { case invalid(String) }
    private static func id(_ value: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", value + 1))! }
    private static func elapsed(_ start: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000 }
    private static func peakRSS() -> Int64 { var usage = rusage(); getrusage(RUSAGE_SELF, &usage); return Int64(usage.ru_maxrss) }
    private static func pump(_ seconds: TimeInterval) { let end = Date().addingTimeInterval(seconds); while Date() < end { RunLoop.current.run(mode: .default, before: min(end, Date().addingTimeInterval(0.01))) } }
    private static func write(_ value: [String: Any], to url: URL) throws { try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic) }
}
#endif
