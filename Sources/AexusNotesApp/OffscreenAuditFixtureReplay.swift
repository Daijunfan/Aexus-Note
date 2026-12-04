#if DEBUG
import Foundation
import AppKit
import SwiftUI
import WebKit
import CryptoKit
import AexusCore
import AexusGraph
import AexusWorkspace

/// Candidate audit-only support. Install unchanged in BOTH the saved original tree and current tree.
/// A record run supplies immutable scene INPUTS; only original-tree replay A/B are visual baselines.
/// No production views, graph positions, reference pixels or persistent preferences are modified.
@MainActor
enum OffscreenAuditFixtureReplay {
    struct AuditFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private struct Environment: Codable, Equatable {
        var os: String
        var locale: String
        var calendar: String
        var timezone: String
        var localDay: String
        var language: String
        var deterministicHashing: String

        static func current(language: String) -> Self {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar.current
            formatter.timeZone = TimeZone.current
            formatter.dateFormat = "yyyy-MM-dd"
            return Self(
                os: ProcessInfo.processInfo.operatingSystemVersionString,
                locale: Locale.current.identifier,
                calendar: String(describing: Calendar.current.identifier),
                timezone: TimeZone.current.identifier,
                localDay: formatter.string(from: Date()),
                language: language,
                deterministicHashing: ProcessInfo.processInfo.environment["SWIFT_DETERMINISTIC_HASHING"] ?? ""
            )
        }
    }

    private struct UIState: Codable {
        var settings: AppSettings
        var strings: [String: String] = [:]
        var flags: [String: Bool] = [:]
        var numbers: [String: Double] = [:]
        var lists: [String: [String]] = [:]
    }

    private struct Scene: Codable {
        var filename: String
        var kind: String
        var width: Double
        var height: Double
        var dark: Bool
        var sourceBasePath: String
        var state: UIState
        var files: [String: String]
    }

    private struct Manifest: Codable {
        var version = 1
        var environment: Environment
        var argumentDefaults: Data
        var scenes: [Scene] = []
    }

    private struct CaptureEvidence: Codable {
        var filename: String
        var widthPixels: Int
        var heightPixels: Int
        var consecutiveIdenticalLiveFrames: Int
        var elapsedSeconds: Double
        var pixelSHA256: String
    }

    private final class Context {
        let root: URL
        let output: URL
        let recording: Bool
        var manifest: Manifest
        var currentState: AppState?
        var evidence: [CaptureEvidence] = []
        var replayScene: Scene?
        init(root: URL, output: URL, recording: Bool, manifest: Manifest) {
            self.root = root
            self.output = output
            self.recording = recording
            self.manifest = manifest
        }
    }

    private static var context: Context?
    private static var originalArgumentDomain: [String: Any]?
    private static var originalLanguage: AppLanguage?
    private static let fm = FileManager.default

    static var isActive: Bool { context != nil }
    static var locale: Locale {
        guard let context else { return L10n.currentLanguage.effectiveLocale }
        let language = AppLanguage.fromStorageString(context.manifest.environment.language)
        return language.effectiveLocale
    }
    static var timeZone: TimeZone {
        guard let context else { return .current }
        return TimeZone(identifier: context.manifest.environment.timezone) ?? .current
    }

    /// Returns true when replay has fully handled the default suite.
    static func begin(outputDirectory: String) -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["AEXUS_AUDIT_FIXTURE_MODE"], !mode.isEmpty else { return false }
        do {
            guard mode == "record" || mode == "replay" else {
                throw AuditFailure("AEXUS_AUDIT_FIXTURE_MODE must be record or replay")
            }
            guard env["AEXUS_AUDIT_SUITE"] == nil || env["AEXUS_AUDIT_SUITE"] == "" else {
                throw AuditFailure("Fixture replay supports the full DEFAULT suite only")
            }
            guard env["AEXUS_ATTACHMENTS_DIR"] == nil else {
                throw AuditFailure("Unset AEXUS_ATTACHMENTS_DIR: fixture attachment roots must be isolated")
            }
            guard let rawRoot = env["AEXUS_AUDIT_FIXTURE_DIR"], rawRoot.hasPrefix("/") else {
                throw AuditFailure("AEXUS_AUDIT_FIXTURE_DIR must be an absolute path")
            }
            NSApplication.shared.setActivationPolicy(.prohibited)
            let root = URL(fileURLWithPath: rawRoot, isDirectory: true).standardizedFileURL
            let output = URL(fileURLWithPath: outputDirectory, isDirectory: true).standardizedFileURL
            guard root != output else { throw AuditFailure("Fixture and screenshot directories must differ") }
            try fm.createDirectory(at: output, withIntermediateDirectories: true)
            if mode == "record" {
                if fm.fileExists(atPath: root.path),
                   !(try fm.contentsOfDirectory(atPath: root.path)).isEmpty {
                    throw AuditFailure("Refusing to overwrite an existing fixture directory")
                }
                try fm.createDirectory(at: root, withIntermediateDirectories: true)
                let language: AppLanguage = L10n.isEnglish ? .en : .zhHans
                var defaults = UserDefaults.standard.dictionaryRepresentation().filter {
                    $0.key.hasPrefix("aexus.")
                }
                defaults["aexus.appLanguage"] = language.rawValue
                defaults["aexus.typographyDefaultsMigration.v3"] = true
                if defaults["aexus.sidebarPanelWidth.v4"] == nil {
                    defaults["aexus.sidebarPanelWidth.v4"] = 286.0
                }
                let data = try PropertyListSerialization.data(
                    fromPropertyList: defaults, format: .binary, options: 0)
                let manifest = Manifest(
                    environment: .current(language: language.rawValue),
                    argumentDefaults: data
                )
                context = Context(root: root, output: output, recording: true, manifest: manifest)
                try installArgumentDefaults(manifest)
                if let requestedSuite = env["AEXUS_AUDIT_FIXTURE_SUITE"], !requestedSuite.isEmpty {
                    guard requestedSuite == OffscreenSupplementaryAudit.suite else {
                        throw AuditFailure("Unknown supplementary fixture suite")
                    }
                    let seedRoot = output.appendingPathComponent("_supplementary_seed", isDirectory: true)
                    defer { try? fm.removeItem(at: seedRoot) }
                    try OffscreenSupplementaryAudit.record(output: output, seedRoot: seedRoot)
                    try finishThrowing(expectedSceneCount: OffscreenSupplementaryAudit.sceneCount)
                    return true
                }
                return false
            }

            let data = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
            let manifest = try JSONDecoder().decode(Manifest.self, from: data)
            guard manifest.version == 1, !manifest.scenes.isEmpty else {
                throw AuditFailure("Unsupported or empty fixture manifest")
            }
            guard Environment.current(language: manifest.environment.language) == manifest.environment else {
                throw AuditFailure("Fixture environment changed: require identical OS, locale, calendar, timezone and local calendar day")
            }
            guard Set(manifest.scenes.map(\.filename)).count == manifest.scenes.count else {
                throw AuditFailure("Duplicate fixture scene filenames")
            }
            context = Context(root: root, output: output, recording: false, manifest: manifest)
            try installArgumentDefaults(manifest)
            try replay()
            try finishThrowing(expectedSceneCount: manifest.scenes.count)
            return true
        } catch {
            fail(error)
        }
    }

    static func attach(_ appState: AppState) {
        guard let context else { return }
        context.currentState = appState
        if appState.settings.language.rawValue != context.manifest.environment.language {
            fail(AuditFailure("Fixture AppSettings language differs from the pinned effective language"))
        }
    }

    static func finish(expectedSceneCount: Int) {
        guard context != nil else { return }
        do { try finishThrowing(expectedSceneCount: expectedSceneCount) }
        catch { fail(error) }
    }

    private static func finishThrowing(expectedSceneCount: Int) throws {
        guard let current = context else { return }
        try validateDay()
        let count = current.recording ? current.manifest.scenes.count : current.evidence.count
        guard count == expectedSceneCount else {
            throw AuditFailure("Expected \(expectedSceneCount) scenes, captured \(count)")
        }
        if current.recording {
            try writeJSON(current.manifest, to: current.root.appendingPathComponent("manifest.json"))
        }
        try writeJSON(current.evidence, to: current.output.appendingPathComponent("fixture-capture-evidence.json"))
        current.currentState = nil
        context = nil
        restoreArgumentDefaults()
        print("AEXUS_AUDIT_FIXTURE \(current.recording ? "RECORDED" : "REPLAYED") \(count) scenes")
    }

    private static func installArgumentDefaults(_ manifest: Manifest) throws {
        guard originalArgumentDomain == nil else {
            throw AuditFailure("Nested fixture contexts are unsupported")
        }
        let defaults = UserDefaults.standard
        originalArgumentDomain = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        originalLanguage = AexusLocalization.shared.language
        guard let pinned = try PropertyListSerialization.propertyList(
            from: manifest.argumentDefaults, options: [], format: nil) as? [String: Any] else {
            throw AuditFailure("Malformed argument defaults fixture")
        }
        var arguments = originalArgumentDomain ?? [:]
        for (key, value) in pinned { arguments[key] = value }
        // Pin BEFORE L10n.setLanguage. Its conditional set then observes an equal value,
        // so no persistent UserDefaults write occurs.
        arguments["aexus.appLanguage"] = manifest.environment.language
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        L10n.setLanguage(AppLanguage.fromStorageString(manifest.environment.language))
    }

    private static func restoreArgumentDefaults() {
        guard let saved = originalArgumentDomain else { return }
        let defaults = UserDefaults.standard
        if let prior = originalLanguage {
            var temporary = saved
            temporary["aexus.appLanguage"] = prior.rawValue
            defaults.setVolatileDomain(temporary, forName: UserDefaults.argumentDomain)
            L10n.setLanguage(prior)
        }
        defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain)
        originalArgumentDomain = nil
        originalLanguage = nil
    }

    private static func validateDay() throws {
        guard let context else { return }
        guard Environment.current(language: context.manifest.environment.language)
                == context.manifest.environment else {
            throw AuditFailure("Audit crossed a calendar day or its environment changed; rebuild the original-tree fixture")
        }
    }

    // These wrappers preserve the existing audit navigation while avoiding the production
    // entry points' unconditional writes to the user's preferred Pad-mode preference.
    static func openTopology(_ app: AppState) {
        guard isActive else { app.openNoteTopologyStudio(); return }
        if app.sidebarStore.centerMode == .drawioStudio { app.drawioStore.canvasController.flushSnapshotNow() }
        app.isFocusMode = false
        app.sidebarStore.visualCanvasSubMode = .topology
        app.sidebarStore.activeSidebarTab = .graph
        app.sidebarStore.centerMode = .topologyStudio
        app.sidebarStore.isSidebarPanelExpanded = true
        app.reloadAll()
    }

    static func openMindMap(_ app: AppState) {
        guard isActive else { app.openMindMapStudio(); return }
        if app.sidebarStore.centerMode == .drawioStudio { app.drawioStore.canvasController.flushSnapshotNow() }
        app.mindMapStore.bootstrapIfNeeded() // Only the original record run reaches this wrapper.
        app.isFocusMode = false
        app.sidebarStore.visualCanvasSubMode = .mindmap
        app.sidebarStore.activeSidebarTab = .mindmap
        app.sidebarStore.centerMode = .mindmapStudio
        app.sidebarStore.isSidebarPanelExpanded = true
        app.reloadAll()
    }

    static func openDrawio(_ app: AppState, diagramId: UUID? = nil, spotlightNoteId: UUID? = nil) {
        guard isActive else {
            app.openDrawioStudio(diagramId: diagramId, spotlightNoteId: spotlightNoteId)
            return
        }
        app.flushPendingSaves(flushDrawioCanvas: false)
        app.drawioStore.bootstrapIfNeeded()
        app.isFocusMode = false
        app.sidebarStore.visualCanvasSubMode = .diagram
        app.sidebarStore.activeSidebarTab = .drawio
        app.sidebarStore.centerMode = .drawioStudio
        app.sidebarStore.isSidebarPanelExpanded = true
        if let id = diagramId ?? app.drawioStore.activeDiagramId {
            let spotlight = spotlightNoteId.map {
                DrawioSpotlightTarget(diagramId: id, pageId: nil, cellId: nil, noteId: $0)
            }
            app.drawioStore.selectDiagram(id: id, isDark: false, spotlight: spotlight)
        }
    }

    /// Called only after mounting a real offscreen view. Never uses a reference screenshot.
    static func capture<V: View>(view: V, host: NSView, size: CGSize, dark: Bool, to url: URL) {
        do {
            if let workspace = view as? MainWorkspaceView {
                context?.currentState = workspace.appState
            }
            try captureStable(host: host, to: url)
            guard let current = context, current.recording else { return }
            let kind: String
            if view is MainWorkspaceView { kind = "workspace" }
            else if view is SettingsView { kind = "settings" }
            else { throw AuditFailure("Unrecorded view type in default fixture suite: \(type(of: view))") }
            try recordScene(kind: kind, size: size, dark: dark, url: url)
        } catch { fail(error) }
    }

    static func captureEditor(host: NSView, size: CGSize, to url: URL) {
        do {
            try captureStable(host: host, to: url)
            if context?.recording == true {
                try recordScene(kind: "editorQA", size: size, dark: false, url: url)
            }
        } catch { fail(error) }
    }

    static func fail(_ error: Error) -> Never {
        let message = "AEXUS_AUDIT_FIXTURE_FAILED: \(error)\n"
        if let current = context {
            try? message.write(
                to: current.output.appendingPathComponent("fixture-failure.txt"),
                atomically: true, encoding: .utf8)
        }
        context?.currentState = nil
        context = nil
        restoreArgumentDefaults()
        FileHandle.standardError.write(Data(message.utf8))
        exit(2)
    }

    private static func captureStable(host: NSView, to url: URL) throws {
        guard let current = context else {
            try OffscreenVisualAudit.writeRetinaPNGStrict(from: host, to: url)
            return
        }
        try validateDay()
        guard host.window?.isKeyWindow != true, host.window?.isMainWindow != true else {
            throw AuditFailure("Audit window unexpectedly became key/main")
        }
        let started = ProcessInfo.processInfo.systemUptime
        let deadline = started + 45
        // A short-lived unchanged frame is insufficient: observe real readiness first,
        // then allow the existing <=140-step live graph simulation and delayed view tasks.
        try waitUntilReady(host: host, deadline: deadline)
        pump(4.0)
        var previous: Data?
        var identical = 0
        while ProcessInfo.processInfo.systemUptime < deadline {
            try waitUntilReady(host: host, deadline: deadline)
            host.layoutSubtreeIfNeeded()
            try OffscreenVisualAudit.writeRetinaPNGStrict(from: host, to: url)
            let rgba = try canonicalRGBA(url: url, pointSize: host.bounds.size)
            identical = previous == rgba ? identical + 1 : 1
            previous = rgba
            if identical >= 3 {
                try validateDay()
                current.evidence.append(CaptureEvidence(
                    filename: url.lastPathComponent,
                    widthPixels: Int((host.bounds.width * 2).rounded()),
                    heightPixels: Int((host.bounds.height * 2).rounded()),
                    consecutiveIdenticalLiveFrames: identical,
                    elapsedSeconds: ProcessInfo.processInfo.systemUptime - started,
                    pixelSHA256: digest(rgba)
                ))
                return
            }
            pump(0.25)
        }
        throw AuditFailure("Live pixels never reached 3 identical frames: \(url.lastPathComponent). Caret/animation differences are NOT masked.")
    }

    private static func waitUntilReady(host: NSView, deadline: Double) throws {
        while ProcessInfo.processInfo.systemUptime < deadline {
            host.layoutSubtreeIfNeeded()
            let app = context?.currentState
            var ready = true
            if app?.sidebarStore.centerMode == .topologyStudio {
                if let expected = context?.replayScene?.state.numbers["graph.nodeCount"] {
                    ready = Double(app?.knowledgeGraphSession.nodeCount ?? -1) == expected
                } else {
                    ready = (app?.knowledgeGraphSession.nodeCount ?? 0) > 0
                }
            }
            for web in visibleWebViews(host) {
                if web.isLoading { ready = false; continue }
                let requiresDrawioBridge = String(reflecting: type(of: web)).contains("AexusDrawioWKWebView")
                let script = """
                (function () {
                  if (document.readyState !== 'complete') return false;
                  if (document.fonts && document.fonts.status !== 'loaded') return false;
                  var bridge = window.AexusDrawioBridge;
                  if (!bridge) return \(requiresDrawioBridge ? "false" : "true");
                  if (bridge) {
                    var graph = bridge.ui && bridge.ui.editor && bridge.ui.editor.graph;
                    return !!(graph && graph.getModel && graph.getModel().getRoot()
                      && graph.view && Number.isFinite(graph.view.scale));
                  }
                  return true;
                })();
                """
                if !(try evaluateBoolean(script, in: web, deadline: deadline)) { ready = false }
            }
            // The native controller's engine handshake is a stronger readiness gate for
            // the full Studio; embedded viewers use their live WebKit readiness above.
            if app?.sidebarStore.centerMode == .drawioStudio,
               app?.drawioStore.canvasController.isEngineReady != true {
                ready = false
            }
            let supplementaryScene = context?.replayScene?.state.strings[OffscreenSupplementaryAudit.stateKey] != nil
                || (context?.recording == true
                    && ProcessInfo.processInfo.environment["AEXUS_AUDIT_FIXTURE_SUITE"] == OffscreenSupplementaryAudit.suite)
            if supplementaryScene, let app,
               !(try OffscreenSupplementaryAudit.isReady(app: app, host: host)) {
                ready = false
            }
            if ready { return }
            pump(0.05)
        }
        let app = context?.currentState
        let expectedGraphNodes = context?.replayScene?.state.numbers["graph.nodeCount"] ?? -1
        throw AuditFailure("Timed out waiting for graph/WebKit/font readiness; graphNodes=\(app?.knowledgeGraphSession.nodeCount ?? -1), expectedGraphNodes=\(expectedGraphNodes), activeCatalog=\(app?.activeNoteSummaries.count ?? -1), catalogLoaded=\(app?.noteCatalogStore.hasLoaded ?? false), visibleWebViews=\(visibleWebViews(host).count)")
    }

    private static func evaluateBoolean(_ script: String, in web: WKWebView, deadline: Double) throws -> Bool {
        var finished = false
        var answer = false
        var failure: Error?
        web.evaluateJavaScript(script) { result, error in
            answer = (result as? Bool) ?? false
            failure = error
            finished = true
        }
        let callbackDeadline = min(deadline, ProcessInfo.processInfo.systemUptime + 5)
        while !finished && ProcessInfo.processInfo.systemUptime < callbackDeadline { pump(0.02) }
        guard finished else { throw AuditFailure("WebKit readiness callback timed out") }
        if let failure { throw failure }
        return answer
    }

    private static func visibleWebViews(_ root: NSView) -> [WKWebView] {
        guard !root.isHiddenOrHasHiddenAncestor else { return [] }
        var result: [WKWebView] = []
        if let web = root as? WKWebView, web.bounds.width > 12, web.bounds.height > 12 {
            result.append(web)
        }
        for child in root.subviews { result.append(contentsOf: visibleWebViews(child)) }
        return result
    }

    private static func canonicalRGBA(url: URL, pointSize: CGSize) throws -> Data {
        guard let rep = NSBitmapImageRep(data: try Data(contentsOf: url)),
              let image = rep.cgImage else { throw AuditFailure("PNG decode failed: \(url.lastPathComponent)") }
        let width = Int((pointSize.width * 2).rounded())
        let height = Int((pointSize.height * 2).rounded())
        guard width > 0, height > 0, image.width == width, image.height == height else {
            throw AuditFailure("Capture is not exact 2x: \(url.lastPathComponent)")
        }
        var result = Data(count: width * height * 4)
        let rendered = result.withUnsafeMutableBytes { bytes -> Bool in
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let cg = CGContext(
                    data: bytes.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            cg.setBlendMode(.copy)
            cg.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { throw AuditFailure("Could not normalize live RGBA pixels") }
        return result
    }

    private static func recordScene(kind: String, size: CGSize, dark: Bool, url: URL) throws {
        guard let current = context, let app = current.currentState,
              let db = app.database else { throw AuditFailure("No fixture AppState/database") }
        let filename = url.lastPathComponent
        guard !current.manifest.scenes.contains(where: { $0.filename == filename }) else {
            throw AuditFailure("Duplicate capture \(filename)")
        }
        app.flushPendingSaves(flushDrawioCanvas: false)
        if app.drawioStore.canvasController.isEngineReady {
            var done = false
            app.drawioStore.canvasController.flushSnapshotNow { done = true }
            let end = ProcessInfo.processInfo.systemUptime + 8
            while !done && ProcessInfo.processInfo.systemUptime < end { pump(0.02) }
            guard done else { throw AuditFailure("Drawio snapshot flush timed out before fixture save") }
        }
        let directory = current.root.appendingPathComponent(filename, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("audit.sqlite")
        guard !fm.fileExists(atPath: databaseURL.path) else {
            throw AuditFailure("Refusing to replace immutable scene database")
        }
        // SQLite makes a consistent standalone snapshot including committed WAL data.
        // No models are decoded/re-encoded, and UUID/date/JSON/XML fields are retained.
        try db.perform { connection in
            _ = try connection.run("VACUUM main INTO ?;", params: [.text(databaseURL.path)])
        }
        for name in ["Attachments", "StudyLibrary"] {
            let source = app.attachmentStore.baseURL.appendingPathComponent(name, isDirectory: true)
            if fm.fileExists(atPath: source.path) {
                try fm.copyItem(at: source, to: directory.appendingPathComponent(name, isDirectory: true))
            }
        }
        let state = try captureState(app)
        let files = try fileDigests(in: directory)
        let scene = Scene(
            filename: filename, kind: kind, width: Double(size.width), height: Double(size.height),
            dark: dark, sourceBasePath: app.attachmentStore.baseURL.path,
            state: state, files: files
        )
        current.manifest.scenes.append(scene)
        // Durable checkpoint: a crashed/incomplete record is rejected by expected scene count at finish.
        try writeJSON(current.manifest, to: current.root.appendingPathComponent("manifest.incomplete.json"))
    }

    private static func captureState(_ app: AppState) throws -> UIState {
        let side = app.sidebarStore
        guard side.activeReturnTarget == nil, side.activeDiagramReturnTarget == nil else {
            throw AuditFailure("Default suite unexpectedly contains a return-target overlay; add an explicit fixture serializer")
        }
        guard side.activeSearchFilters.isEmpty, side.selectedAttachmentKindFilter == nil else {
            throw AuditFailure("Default suite unexpectedly uses note-search/attachment filters")
        }
        var state = UIState(settings: app.settings)
        state.strings = [
            "sidebar.tab": side.activeSidebarTab.rawValue,
            "sidebar.center": side.centerMode.rawValue,
            "sidebar.canvas": side.visualCanvasSubMode.rawValue,
            "sidebar.scope": side.explorerScope.rawValue,
            "sidebar.destination": side.selectedDestination.id,
            "sidebar.view": side.viewMode.rawValue,
            "sidebar.sort": side.activeSortOption.rawValue,
            "sidebar.search": side.searchQuery,
            "mindmap.mode": String(describing: app.mindMapStore.activeSubMode),
            "mindmap.query": app.mindMapStore.searchQuery,
            "mindmap.draft": app.mindMapStore.inlineEditDraft,
            "graph.mode": String(describing: app.knowledgeGraphSession.mode),
            "graph.search": app.knowledgeGraphSession.search,
            "workspace.view": app.workspaceStore.activeViewType.rawValue,
            "workspace.sort": app.workspaceStore.sortKey.rawValue,
            "workspace.filter": app.workspaceStore.filterQuery
        ]
        func id(_ key: String, _ value: UUID?) { if let value { state.strings[key] = value.uuidString } }
        id("sidebar.note", side.selectedNoteId)
        id("sidebar.graphFolder", side.highlightedGraphFolderId)
        id("mindmap.document", app.mindMapStore.activeDocumentId)
        id("mindmap.focus", app.mindMapStore.focusedNodeId)
        id("mindmap.edit", app.mindMapStore.editingNodeId)
        id("graph.focus", app.knowledgeGraphSession.focusNoteId)
        id("graph.folder", app.knowledgeGraphSession.folderId)
        id("drawio.diagram", app.drawioStore.activeDiagramId)
        id("drawio.splitNote", app.drawioStore.splitStudioNoteId)
        id("drawio.selectedNote", app.drawioStore.canvasController.selectedNoteId)
        if let cell = app.drawioStore.canvasController.selectedCellId { state.strings["drawio.selectedCell"] = cell }
        id("workspace.database", app.workspaceStore.selectedDatabase?.id)
        id("workspace.item", app.workspaceStore.selectedItemId)
        id("workspace.property", app.workspaceStore.selectedFilterPropertyId)
        if let value = app.workspaceStore.selectedFilterValue { state.strings["workspace.value"] = value }
        state.flags = [
            "sidebar.expanded": side.isSidebarPanelExpanded,
            "sidebar.splitList": side.isSplitNotesListVisible,
            "sidebar.groupByDate": side.groupByDate,
            "sidebar.searchInFolder": side.searchInCurrentFolderOnly,
            "sidebar.searchActive": side.isSearchActive,
            "sidebar.searchFocus": side.shouldFocusSearchField,
            "sidebar.globalSearch": side.isGlobalSearchPresented,
            "sidebar.onboarding": side.isOnboardingPresented,
            "sidebar.back": side.canNavigateBack,
            "sidebar.forward": side.canNavigateForward,
            "sidebar.dsl": side.isVisualCanvasDSLPaneVisible,
            "app.inspector": app.isInspectorVisible,
            "app.focus": app.isFocusMode,
            "app.masterPassword": app.hasMasterPassword,
            "mindmap.searchVisible": app.mindMapStore.isSearchBarVisible,
            "mindmap.inspector": app.mindMapStore.isFormatInspectorVisible,
            "mindmap.minimap": app.mindMapStore.isMiniMapVisible,
            "graph.tags": app.knowledgeGraphSession.includeSharedTags,
            "graph.crosslinks": app.knowledgeGraphSession.showCrossLinks,
            "drawio.split": app.drawioStore.isSplitStudioVisible,
            "drawio.follow": app.drawioStore.followCanvasSelection,
            "workspace.completed": app.workspaceStore.showCompletedItems,
            "workspace.grouped": app.workspaceStore.groupByStageInList,
            "workspace.ascending": app.workspaceStore.sortAscending
        ]
        state.numbers = [
            "sidebar.zoom": Double(side.zoomScale),
            "sidebar.returnHops": Double(side.returnHopsSinceDiagram),
            "mindmap.scale": Double(app.mindMapStore.canvasScale),
            "mindmap.offsetX": Double(app.mindMapStore.canvasOffset.width),
            "mindmap.offsetY": Double(app.mindMapStore.canvasOffset.height),
            "graph.depth": Double(app.knowledgeGraphSession.depth),
            "graph.nodeCount": Double(app.knowledgeGraphSession.nodeCount)
        ]
        state.lists = [
            "sidebar.notes": side.selectedNoteIds.map(\.uuidString).sorted(),
            "sidebar.tags": side.selectedTags.sorted(),
            "mindmap.nodes": app.mindMapStore.selectedNodeIds.map(\.uuidString).sorted()
        ]
        if ProcessInfo.processInfo.environment["AEXUS_AUDIT_FIXTURE_SUITE"] == OffscreenSupplementaryAudit.suite,
           let supplementary = try OffscreenSupplementaryAudit.stateJSON(app) {
            state.strings[OffscreenSupplementaryAudit.stateKey] = supplementary
        }
        return state
    }

    private static func replay() throws {
        guard let current = context else { return }
        let workRoot = current.output.appendingPathComponent(".fixture-work-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workRoot, withIntermediateDirectories: true)
        defer {
            current.currentState = nil
            current.replayScene = nil
            try? fm.removeItem(at: workRoot)
        }
        for scene in current.manifest.scenes {
            try validateDay()
            guard scene.filename == URL(fileURLWithPath: scene.filename).lastPathComponent,
                  scene.filename.hasSuffix(".png"),
                  scene.width > 0, scene.height > 0 else { throw AuditFailure("Invalid scene filename/size") }
            let master = current.root.appendingPathComponent(scene.filename, isDirectory: true)
            guard try fileDigests(in: master) == scene.files else {
                throw AuditFailure("Immutable fixture changed: \(scene.filename)")
            }
            let working = workRoot.appendingPathComponent(scene.filename, isDirectory: true)
            try fm.copyItem(at: master, to: working)
            // Adapt only known absolute file paths in the writable copy. The immutable raw
            // database is retained, and the underlying PDF/attachment bytes are identical.
            do {
                let db = try DatabaseManager(databaseURL: working.appendingPathComponent("audit.sqlite"))
                try relocateFilePaths(db, from: scene.sourceBasePath, to: working.path)
            }
            let app = AppState(
                databaseURL: working.appendingPathComponent("audit.sqlite"),
                attachmentsBaseURL: working
            )
            guard app.startupError == nil else { throw AuditFailure("Fixture database failed to open") }
            current.currentState = app
            current.replayScene = scene
            try restoreState(scene.state, to: app, isDark: scene.dark)
            let destination = current.output.appendingPathComponent(scene.filename)
            let size = CGSize(width: scene.width, height: scene.height)
            switch scene.kind {
            case "workspace":
                OffscreenVisualAudit.captureRetina(
                    view: MainWorkspaceView(appState: app), size: size, isDark: scene.dark, to: destination)
            case "settings":
                var settings = scene.state.settings
                let binding = Binding<AppSettings>(get: { settings }, set: { settings = $0 })
                OffscreenVisualAudit.captureRetina(
                    view: SettingsView(
                        settings: binding, hasMasterPassword: scene.state.flags["app.masterPassword"] ?? false,
                        onOpenSetPassword: {}, onOpenChangePassword: {}, onImportFiles: {}, onImportFolder: {},
                        onExportAllMarkdown: {}, onCreateBackup: {}, onRestoreBackup: {}),
                    size: size, isDark: scene.dark, to: destination)
            case "editorQA":
                // Run the real paste/newline/backspace operations again; do not replay rendered text.
                OffscreenVisualAudit.captureEditorBackspaceAndPasteQA(to: destination)
            default:
                throw AuditFailure("Unsupported fixture scene kind \(scene.kind)")
            }
            if app.sidebarStore.isGlobalSearchPresented { app.dismissGlobalSearch() }
            current.currentState = nil
            current.replayScene = nil
            pump(0.10)
        }
        // Verify again after replay, so accidental writes to a master cannot be overlooked.
        for scene in current.manifest.scenes {
            guard try fileDigests(in: current.root.appendingPathComponent(scene.filename)) == scene.files else {
                throw AuditFailure("Replay modified an immutable fixture")
            }
        }
    }

    private static func restoreState(_ state: UIState, to app: AppState, isDark: Bool) throws {
        let s = state.strings, f = state.flags, n = state.numbers, lists = state.lists
        func uuid(_ key: String) -> UUID? { s[key].flatMap(UUID.init(uuidString:)) }
        func ids(_ key: String) -> Set<UUID> { Set((lists[key] ?? []).compactMap(UUID.init(uuidString:))) }
        app.settings = state.settings
        let side = app.sidebarStore
        side.selectedDestination = try decodeDestination(s["sidebar.destination"] ?? "allNotes")
        side.selectedTags = Set(lists["sidebar.tags"] ?? [])
        // Set canvas before viewMode, avoiding the production .graph preference write.
        try assign(s["sidebar.canvas"], to: &side.visualCanvasSubMode)
        try assign(s["sidebar.view"], to: &side.viewMode)
        side.selectedNoteId = uuid("sidebar.note")
        side.selectedNoteIds = ids("sidebar.notes")
        try assign(s["sidebar.scope"], to: &side.explorerScope)
        try assign(s["sidebar.sort"], to: &side.activeSortOption)
        side.searchQuery = s["sidebar.search"] ?? ""
        side.searchInCurrentFolderOnly = f["sidebar.searchInFolder"] ?? false
        side.isSearchActive = f["sidebar.searchActive"] ?? false
        side.shouldFocusSearchField = f["sidebar.searchFocus"] ?? false
        side.groupByDate = f["sidebar.groupByDate"] ?? true
        side.zoomScale = CGFloat(n["sidebar.zoom"] ?? 1)
        side.isSplitNotesListVisible = f["sidebar.splitList"] ?? false
        side.highlightedGraphFolderId = uuid("sidebar.graphFolder")
        side.isVisualCanvasDSLPaneVisible = f["sidebar.dsl"] ?? false
        side.isOnboardingPresented = f["sidebar.onboarding"] ?? false
        side.returnHopsSinceDiagram = Int(n["sidebar.returnHops"] ?? 0)
        app.isInspectorVisible = f["app.inspector"] ?? false
        app.isFocusMode = f["app.focus"] ?? false
        app.toastItem = nil

        let mind = app.mindMapStore
        mind.reloadDocuments()
        if let document = uuid("mindmap.document"),
           !mind.documents.contains(where: { $0.id == document }) {
            throw AuditFailure("Recorded MindMap document is absent from raw fixture")
        }
        mind.activeDocumentId = uuid("mindmap.document")
        switch s["mindmap.mode"] {
        case "map": mind.activeSubMode = .map
        case "gantt": mind.activeSubMode = .gantt
        case "outliner": mind.activeSubMode = .outliner
        default: throw AuditFailure("Unknown MindMap mode")
        }
        mind.selectedNodeIds = ids("mindmap.nodes")
        mind.focusedNodeId = uuid("mindmap.focus")
        mind.editingNodeId = uuid("mindmap.edit")
        mind.inlineEditDraft = s["mindmap.draft"] ?? ""
        mind.searchQuery = s["mindmap.query"] ?? ""
        mind.isSearchBarVisible = f["mindmap.searchVisible"] ?? false
        mind.isFormatInspectorVisible = f["mindmap.inspector"] ?? false
        mind.isMiniMapVisible = f["mindmap.minimap"] ?? false
        // These are persisted UI camera inputs, never graph-node coordinates or reference pixels.
        mind.canvasScale = CGFloat(n["mindmap.scale"] ?? 1)
        mind.canvasOffset = CGSize(width: n["mindmap.offsetX"] ?? 0, height: n["mindmap.offsetY"] ?? 0)

        let graph = app.knowledgeGraphSession
        switch s["graph.mode"] {
        case "forceGraph": graph.mode = .forceGraph
        case "radialLocal": graph.mode = .radialLocal
        case "mindmapReady": graph.mode = .mindmapReady
        default: throw AuditFailure("Unknown topology mode")
        }
        graph.depth = Int(n["graph.depth"] ?? 1)
        graph.includeSharedTags = f["graph.tags"] ?? false
        graph.showCrossLinks = f["graph.crosslinks"] ?? true
        graph.folderId = uuid("graph.folder")
        graph.search = s["graph.search"] ?? ""
        graph.focus(on: uuid("graph.focus"))

        let workspace = app.workspaceStore
        workspace.reloadAll()
        workspace.selectionMode = uuid("workspace.database").map { .database($0) } ?? .none
        try assign(s["workspace.view"], to: &workspace.activeViewType)
        try assign(s["workspace.sort"], to: &workspace.sortKey)
        workspace.filterQuery = s["workspace.filter"] ?? ""
        workspace.showCompletedItems = f["workspace.completed"] ?? true
        workspace.groupByStageInList = f["workspace.grouped"] ?? false
        workspace.selectedFilterPropertyId = uuid("workspace.property")
        workspace.selectedFilterValue = s["workspace.value"]
        workspace.sortAscending = f["workspace.ascending"] ?? true
        workspace.selectedItemId = uuid("workspace.item")

        let drawio = app.drawioStore
        drawio.reloadDiagramsAndBindings()
        if let diagram = uuid("drawio.diagram") {
            guard drawio.diagrams.contains(where: { $0.id == diagram }) else {
                throw AuditFailure("Recorded Drawio diagram is absent from raw fixture")
            }
            let spotlight = DrawioSpotlightTarget(
                diagramId: diagram, pageId: nil, cellId: s["drawio.selectedCell"],
                noteId: uuid("drawio.selectedNote"))
            drawio.selectDiagram(
                id: diagram, isDark: isDark, spotlight: spotlight,
                autoBindImportedVertices: false, forceReload: true, skipPreFlush: true)
        }
        drawio.followCanvasSelection = f["drawio.follow"] ?? true
        drawio.splitStudioNoteId = uuid("drawio.splitNote")
        drawio.isSplitStudioVisible = f["drawio.split"] ?? false

        // Observer-sensitive assignments MUST be last.
        try assign(s["sidebar.tab"], to: &side.activeSidebarTab)
        try assign(s["sidebar.canvas"], to: &side.visualCanvasSubMode)
        try assign(s["sidebar.center"], to: &side.centerMode)
        side.isSidebarPanelExpanded = f["sidebar.expanded"] ?? true
        app.reloadAll() // Rebuild the sidebar graph projection after restoring topology center mode.
        try OffscreenSupplementaryAudit.restoreState(
            state.strings[OffscreenSupplementaryAudit.stateKey], to: app
        )
        side.canNavigateBack = f["sidebar.back"] ?? false
        side.canNavigateForward = f["sidebar.forward"] ?? false
        if f["sidebar.globalSearch"] == true {
            GlobalOmniSearchController.shared.present(initialQuery: ">", category: .commands, appState: app)
        }
        app.toastItem = nil
    }

    private static func assign<T: RawRepresentable>(_ raw: String?, to value: inout T) throws where T.RawValue == String {
        guard let raw, let decoded = T(rawValue: raw) else {
            throw AuditFailure("Missing/unknown enum value \(raw ?? "<nil>") for \(T.self)")
        }
        value = decoded
    }

    private static func decodeDestination(_ raw: String) throws -> SidebarDestination {
        switch raw {
        case "allNotes": return .allNotes
        case "quickNotes": return .quickNotes
        case "locked": return .locked
        case "recentlyDeleted": return .recentlyDeleted
        default:
            let components = raw.split(separator: ":", maxSplits: 1).map(String.init)
            guard components.count == 2, let id = UUID(uuidString: components[1]) else {
                throw AuditFailure("Invalid sidebar destination")
            }
            switch components[0] {
            case "folder": return .folder(id)
            case "smartFolder": return .smartFolder(id)
            case "taskCategory": return .taskCategory(id)
            default: throw AuditFailure("Unsupported sidebar destination")
            }
        }
    }

    private static func relocateFilePaths(_ database: DatabaseManager, from oldRoot: String, to newRoot: String) throws {
        let oldPrefix = oldRoot.hasSuffix("/") ? oldRoot : oldRoot + "/"
        let newPrefix = newRoot.hasSuffix("/") ? newRoot : newRoot + "/"
        try database.perform { connection in
            for (table, column) in [
                ("study_documents", "file_path"),
                ("study_excerpts", "snapshot_image_path")
            ] {
                _ = try connection.run(
                    "UPDATE \(table) SET \(column) = ? || substr(\(column), ?) WHERE substr(\(column), 1, ?) = ?;",
                    params: [.text(newPrefix), .int(Int64(oldPrefix.count + 1)),
                             .int(Int64(oldPrefix.count)), .text(oldPrefix)])
            }
        }
    }

    private static func fileDigests(in directory: URL) throws -> [String: String] {
        guard let enumerator = fm.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey],
            options: [], errorHandler: nil) else { throw AuditFailure("Cannot enumerate fixture resources") }
        var result: [String: String] = [:]
        for case let url as URL in enumerator {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                let relative = String(url.path.dropFirst(directory.path.count + 1))
                result[relative] = digest(try Data(contentsOf: url))
            }
        }
        guard result["audit.sqlite"] != nil else { throw AuditFailure("Missing standalone fixture SQLite database") }
        return result
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    private static func pump(_ seconds: Double) {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }
}
#endif
