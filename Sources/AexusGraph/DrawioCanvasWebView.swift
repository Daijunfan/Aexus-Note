import Foundation
import SwiftUI
import AppKit
import WebKit
import UniformTypeIdentifiers
import AexusCore

// MARK: - Bridge Event Payloads & Walkthrough Models

public struct DrawioCreatedNodeEvent: Equatable, Sendable {
    public let diagramId: UUID?, pageId: String, pageName: String, cellId: String
    public let rawLabel: String, plainTitle: String, noteId: UUID, clonedFromNoteId: UUID?
}

public struct DrawioRenamedNodeEvent: Equatable, Sendable {
    public let diagramId: UUID?, pageId: String, pageName: String, cellId: String
    public let rawLabel: String, plainTitle: String, noteId: UUID
}

public struct DrawioOpenBoundNoteEvent: Equatable, Sendable {
    public let diagramId: UUID?, pageId: String, cellId: String, noteId: UUID, shapeLabel: String
}

public struct DrawioSnapshotEvent: Sendable {
    public let diagramId: UUID, xmlContent: String, svgPreview: String?
    public let nodeCount: Int, edgeCount: Int, pageCount: Int
    public let bindings: [DrawioNodeBinding], directedEdges: [DrawioDirectedNoteEdge]
}

public struct DrawioExportFileEvent: Sendable {
    public let diagramId: UUID?, filename: String, format: String, mimeType: String, isBase64: Bool, rawDataString: String
}

public struct DrawioWalkthroughStep: Identifiable, Equatable, Sendable {
    public var id: String { "\(pageId):\(cellId)" }
    public let pageId: String, pageName: String, cellId: String, plainTitle: String, noteId: UUID?
}

public struct DrawioCanvasInsertNotePayload: Sendable {
    public let noteId: UUID, title: String, subtitle: String
    public init(noteId: UUID, title: String, subtitle: String = "") { self.noteId = noteId; self.title = title; self.subtitle = subtitle }
    var dictionaryRepresentation: [String: Any] { ["noteId": noteId.uuidString, "title": title, "subtitle": subtitle] }
}

// MARK: - Freeform Clean Canvas Tool, Stencil, Semantic Style & Alignment Models

public enum DrawioCanvasToolMode: String, CaseIterable, Identifiable, Sendable {
    case select = "select", pan = "pan", connect = "connect"
    public var id: String { rawValue }
}

public enum DrawioQuickShapeKind: String, CaseIterable, Identifiable, Sendable {
    case roundedCard, rectangle, pill, diamond, circle, database, text, container
    case parallelogram, hexagon, cloud, document, actor, queue, callout, smartEdge
    public var id: String { rawValue }
}

public enum DrawioEdgeRoutingKind: String, CaseIterable, Identifiable, Sendable {
    case orthogonal = "orthogonal", curved = "curved", straight = "straight"
    public var id: String { rawValue }
}

public enum DrawioAlignAction: String, CaseIterable, Identifiable, Sendable {
    case left, center, right, top, middle, bottom, distributeH, distributeV
    public var id: String { rawValue }
}

public struct DrawioSemanticStylePreset: Identifiable, Equatable, Sendable {
    public let id: String, name: String, fillHex: String, strokeHex: String, fontHex: String
    public init(id: String, name: String, fillHex: String, strokeHex: String, fontHex: String) {
        self.id = id; self.name = name; self.fillHex = fillHex; self.strokeHex = strokeHex; self.fontHex = fontHex
    }
    public static let curated: [DrawioSemanticStylePreset] = [
        .init(id: "paper", name: "纯白", fillHex: "#FFFFFF", strokeHex: "#CBD5E1", fontHex: "#1E293B"),
        .init(id: "ocean", name: "晴蓝", fillHex: "#EFF6FF", strokeHex: "#2563EB", fontHex: "#1E3A8A"),
        .init(id: "iris", name: "鸢紫", fillHex: "#F5F3FF", strokeHex: "#7C3AED", fontHex: "#4C1D95"),
        .init(id: "emerald", name: "翠绿", fillHex: "#ECFDF5", strokeHex: "#059669", fontHex: "#064E3B"),
        .init(id: "amber", name: "琥珀", fillHex: "#FFFBEB", strokeHex: "#D97706", fontHex: "#78350F"),
        .init(id: "coral", name: "绯红", fillHex: "#FFF1F2", strokeHex: "#E11D48", fontHex: "#881337"),
        .init(id: "teal", name: "青碧", fillHex: "#F0FDFA", strokeHex: "#0D9488", fontHex: "#134E4A"),
        .init(id: "slate", name: "石墨", fillHex: "#F1F5F9", strokeHex: "#475569", fontHex: "#0F172A")
    ]
    public var localizedName: String {
        switch id {
        case "paper": return L10n.t("纯白", "Paper"); case "ocean": return L10n.t("晴蓝", "Ocean")
        case "iris": return L10n.t("鸢紫", "Iris"); case "emerald": return L10n.t("翠绿", "Emerald")
        case "amber": return L10n.t("琥珀", "Amber"); case "coral": return L10n.t("绯红", "Coral")
        case "teal": return L10n.t("青碧", "Teal"); case "slate": return L10n.t("石墨", "Slate")
        default: return name
        }
    }
}

public struct DrawioSelectedStyleSummary: Equatable, Sendable {
    public var fillHex: String, strokeHex: String, strokeWidth: Double
    public var isDashed: Bool, isRounded: Bool, edgeRouting: DrawioEdgeRoutingKind
    public init(fillHex: String = "#FFFFFF", strokeHex: String = "#CBD5E1", strokeWidth: Double = 1.6,
                isDashed: Bool = false, isRounded: Bool = true, edgeRouting: DrawioEdgeRoutingKind = .orthogonal) {
        self.fillHex = fillHex; self.strokeHex = strokeHex; self.strokeWidth = strokeWidth
        self.isDashed = isDashed; self.isRounded = isRounded; self.edgeRouting = edgeRouting
    }
}

// MARK: - Leak-Free Weak WKScriptMessageHandler Proxy

private final class WeakDrawioMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: DrawioCanvasController?
    init(target: DrawioCanvasController) { self.target = target; super.init() }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body, senderWebView = message.webView
        Task { @MainActor [weak target, weak senderWebView] in
            if let senderWebView { target?.handleScriptMessage(body, from: senderWebView) }
        }
    }
}

// MARK: - Custom AppKit WKWebView Subclass

public final class AexusDrawioWKWebView: WKWebView {
    weak var canvasController: DrawioCanvasController?
    public var isCanvasActive: Bool = true
    var onDropIdentifierString: ((String, CGPoint) -> Bool)?
    var onDropDrawioFileURLs: (([URL]) -> Bool)?
    var onDropTargetChanged: ((Bool) -> Void)?

    private var windowResponderObservation: NSKeyValueObservation?
    private var windowKeyObservers: [NSObjectProtocol] = []
    private var windowDidResignKey: Bool = false
    private var viewportRefitTask: Task<Void, Never>?

    public override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes(Array(Set(registeredDraggedTypes + [.fileURL, .string])))
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(Array(Set(registeredDraggedTypes + [.fileURL, .string])))
    }
    deinit {
        windowResponderObservation?.invalidate()
        windowKeyObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
    public override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); installWindowFocusObservers() }

    public override func setFrameSize(_ newSize: NSSize) {
        let resized = frame.size != newSize
        super.setFrameSize(newSize)
        guard resized, isCanvasActive, canvasController != nil else { return }
        viewportRefitTask?.cancel()
        viewportRefitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(340))
            guard !Task.isCancelled, let self, self.isCanvasActive else { return }
            self.canvasController?.performCommand("refitCanvas")
        }
    }

    private static func runOnMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(work) } else { Task { @MainActor in work() } }
    }

    @MainActor fileprivate func tearDownWindowFocusObservers() {
        windowResponderObservation?.invalidate(); windowResponderObservation = nil
        windowKeyObservers.forEach { NotificationCenter.default.removeObserver($0) }
        windowKeyObservers.removeAll()
    }

    @MainActor fileprivate func installWindowFocusObservers() {
        tearDownWindowFocusObservers(); windowDidResignKey = false
        guard let win = self.window else { canvasController?.setCanvasFirstResponder(false); return }
        windowResponderObservation = win.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
            Self.runOnMain { self?.refreshCanvasFirstResponderState() }
        }
        let center = NotificationCenter.default
        windowKeyObservers = [
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] n in
                let notified = n.object as? NSWindow
                Self.runOnMain {
                    guard let self, let myWindow = self.window else { return }
                    if notified === myWindow { self.windowDidResignKey = false }
                    else if notified != nil { self.windowDidResignKey = true }
                    self.refreshCanvasFirstResponderState()
                }
            },
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] n in
                let notified = n.object as? NSWindow
                Self.runOnMain {
                    guard let self, let myWindow = self.window else { return }
                    if notified === myWindow { self.windowDidResignKey = true }
                    self.refreshCanvasFirstResponderState()
                }
            }
        ]
        refreshCanvasFirstResponderState()
    }

    @MainActor fileprivate func refreshCanvasFirstResponderState() {
        guard let win = self.window else { canvasController?.setCanvasFirstResponder(false); return }
        let isRelevant: Bool
        if win.isKeyWindow || NSApp.keyWindow === win { windowDidResignKey = false; isRelevant = true }
        else if NSApp.keyWindow != nil || windowDidResignKey { isRelevant = false }
        else { isRelevant = true }
        canvasController?.setCanvasFirstResponder(isRelevant && hasResponderFocus)
    }

    @MainActor public static var isResponderComposingMarkedText: Bool {
        (NSApp.keyWindow?.firstResponder as? any NSTextInputClient)?.hasMarkedText() == true
    }
    @MainActor public var isComposingMarkedText: Bool {
        (self.window?.firstResponder as? any NSTextInputClient)?.hasMarkedText() == true
    }
    @MainActor public static var focusedController: DrawioCanvasController? {
        var cur: NSView? = NSApp.keyWindow?.firstResponder as? NSView
        while let view = cur {
            if let web = view as? AexusDrawioWKWebView {
                return (web.isCanvasActive && !web.isHiddenOrHasHiddenAncestor) ? web.canvasController : nil
            }
            cur = view.superview
        }
        return nil
    }
    @MainActor public var hasResponderFocus: Bool {
        guard isCanvasActive && !isHiddenOrHasHiddenAncestor, let r = self.window?.firstResponder as? NSView else { return false }
        return r === self || r.isDescendant(of: self)
    }

    private static let cmdAlways = ["a": "selectAll", "z": "undo", "y": "redo", "f": "find", "b": "bold", "i": "italic", "u": "underline"]
    private static let cmdCanvas = ["d": "duplicate", "g": "group", "e": "editStyle", "k": "editLink", "=": "zoomIn", "+": "zoomIn", "-": "zoomOut", "0": "resetZoom"]
    private static let cmdShiftCanvas = ["+": "zoomIn", "=": "zoomIn", "b": "toBack", "f": "toFront", "u": "ungroup", "g": "ungroup", "h": "fitWindow", "l": "layers"]

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard hasResponderFocus, !isComposingMarkedText else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let inHtmlInput = canvasController?.isHtmlTextInputFocused == true

        if flags.isEmpty && (event.keyCode == 51 || event.keyCode == 117) {
            self.window?.firstResponder?.keyDown(with: event); return true
        }
        if flags == [.command] {
            switch key {
            case "c": NSApp.sendAction(#selector(NSText.copy(_:)), to: self, from: nil); return true
            case "x": NSApp.sendAction(#selector(NSText.cut(_:)), to: self, from: nil); return true
            case "v": NSApp.sendAction(#selector(NSText.paste(_:)), to: self, from: nil); return true
            case "s": canvasController?.flushSnapshotNow(); canvasController?.onManualSaveFeedback?(); return true
            default:
                if let cmd = Self.cmdAlways[key] { canvasController?.performCommand(cmd); return true }
                if let cmd = Self.cmdCanvas[key] {
                    guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                    canvasController?.performCommand(cmd); return true
                }
                if event.keyCode == 51 || event.keyCode == 117 { canvasController?.performCommand("deleteOrDeleteLine"); return true }
            }
        } else if flags == [.command, .shift] {
            if key == "z" { canvasController?.performCommand("redo"); return true }
            if key == "v" {
                if !NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: self, from: nil) {
                    _ = NSApp.sendAction(#selector(NSText.paste(_:)), to: self, from: nil)
                }
                return true
            }
            if let cmd = Self.cmdShiftCanvas[key] {
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand(cmd); return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private static let supportedDrawioExtensions: Set<String> = ["drawio", "dio", "xml"]
    private static let dragTokenPrefixes = ["aexus-note:", "note:", "aexus-folder:", "folder:"]

    private static func extractAexusDragToken(from pb: NSPasteboard) -> String? {
        guard let raw = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, dragTokenPrefixes.contains(where: raw.hasPrefix) else { return nil }
        return raw
    }
    private static func extractDrawioFileURLs(from pb: NSPasteboard) -> [URL] {
        (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { Self.supportedDrawioExtensions.contains($0.pathExtension.lowercased()) }
    }
    private func canAcceptDrag(_ pb: NSPasteboard) -> Bool {
        Self.extractAexusDragToken(from: pb) != nil || !Self.extractDrawioFileURLs(from: pb).isEmpty
    }
    private func topLeftViewPoint(from sender: any NSDraggingInfo) -> CGPoint {
        let local = convert(sender.draggingLocation, from: nil)
        return CGPoint(x: max(0, local.x), y: max(0, isFlipped ? local.y : (bounds.height - local.y)))
    }
    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if canAcceptDrag(sender.draggingPasteboard) { onDropTargetChanged?(true); return .copy }
        return super.draggingEntered(sender)
    }
    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if canAcceptDrag(sender.draggingPasteboard) { onDropTargetChanged?(true); return .copy }
        return super.draggingUpdated(sender)
    }
    public override func draggingExited(_ sender: (any NSDraggingInfo)?) { onDropTargetChanged?(false); super.draggingExited(sender) }
    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDropTargetChanged?(false)
        let pb = sender.draggingPasteboard
        if let token = Self.extractAexusDragToken(from: pb), let h = onDropIdentifierString, h(token, topLeftViewPoint(from: sender)) { return true }
        let urls = Self.extractDrawioFileURLs(from: pb)
        if !urls.isEmpty, let h = onDropDrawioFileURLs ?? canvasController?.onDropDrawioFileURLs, h(urls) { return true }
        return super.performDragOperation(sender)
    }
}

// MARK: - Offscreen Vector PDF Renderer Helper

@MainActor
private final class OffscreenVectorPDFExportJob: NSObject, WKNavigationDelegate {
    private let webView: WKWebView, pageWidth: CGFloat, pageHeight: CGFloat, onComplete: (Data?) -> Void

    init(schemeHandler: DrawioSchemeHandler, svgMarkup: String, width: CGFloat, height: CGFloat, onComplete: @escaping (Data?) -> Void) {
        self.pageWidth = max(240, ceil(width)); self.pageHeight = max(180, ceil(height)); self.onComplete = onComplete
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(schemeHandler, forURLScheme: DrawioSchemeHandler.scheme)
        self.webView = WKWebView(frame: NSRect(x: 0, y: 0, width: self.pageWidth, height: self.pageHeight), configuration: config)
        super.init()
        self.webView.navigationDelegate = self
        let w = Int(self.pageWidth), h = Int(self.pageHeight)
        let html = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"/><style>@page{margin:0;size:\(w)px \(h)px;}html,body{margin:0;padding:0;width:\(w)px;height:\(h)px;background:#FFFFFF;overflow:hidden;}svg{display:block;width:\(w)px;height:\(h)px;}</style></head><body>\(svgMarkup)</body></html>"
        self.webView.loadHTMLString(html, baseURL: URL(string: "\(DrawioSchemeHandler.scheme)://\(DrawioSchemeHandler.host)/"))
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let cfg = WKPDFConfiguration(); cfg.rect = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        webView.createPDF(configuration: cfg) { [weak self] res in Task { @MainActor [weak self] in self?.onComplete(try? res.get()) } }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { onComplete(nil) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { onComplete(nil) }
}

// MARK: - Observable Draw.io Canvas Controller

@MainActor
public final class DrawioCanvasController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    public static let messageHandlerName = "aexusDrawio"

    @Published public private(set) var isEngineReady: Bool = false
    @Published public private(set) var isCanvasVisualReady: Bool = false
    private var visualReadyFallbackTask: Task<Void, Never>?
    @Published public private(set) var isCanvasFirstResponder: Bool = false
    @Published public private(set) var isHtmlTextInputFocused: Bool = false
    @Published public private(set) var activeDiagramId: UUID? = nil
    @Published public private(set) var selectedCellId: String? = nil
    @Published public private(set) var selectedNoteId: UUID? = nil
    @Published public private(set) var hasSelectedLiveBoundNote: Bool = false
    @Published public private(set) var selectedCellTitle: String = ""
    @Published public private(set) var selectionCount: Int = 0
    @Published public private(set) var isSelectedVertex: Bool = false
    @Published public private(set) var isSelectedEdge: Bool = false
    @Published public private(set) var selectedStyle: DrawioSelectedStyleSummary = DrawioSelectedStyleSummary()
    @Published public private(set) var activeToolMode: DrawioCanvasToolMode = .select
    @Published public private(set) var zoomPercent: Int = 100
    @Published public private(set) var liveCanvasHasNodes: Bool = false
    @Published public var isFreeformCleanMode: Bool = true
    @Published public var isAdvancedShapeDrawerVisible: Bool = false
    @Published public var showCanvasGrid: Bool = true
    @Published public private(set) var currentPageId: String = "page-1"
    @Published public private(set) var currentPageName: String = "Page-1"
    @Published public private(set) var pages: [DrawioPageSummary] = []
    @Published public var isHeatmapEnabled: Bool = false { didSet { if oldValue != isHeatmapEnabled { pushPreferences(heatmapMode: isHeatmapEnabled) } } }
    @Published public private(set) var isWalkthroughActive: Bool = false
    @Published public private(set) var walkthroughSteps: [DrawioWalkthroughStep] = []
    @Published public private(set) var walkthroughIndex: Int = 0

    public var onNodesCreated: (([DrawioCreatedNodeEvent]) -> Void)?
    public var onNodesRestored: (([DrawioCreatedNodeEvent]) -> Void)?
    public var onNodesRenamed: (([DrawioRenamedNodeEvent]) -> Void)?
    public var onNodesRemovedFromDiagram: ((UUID?, [UUID]) -> Void)?
    public var onDiagramSnapshot: ((DrawioSnapshotEvent) -> Void)?
    public var onDiagramRenamedFromCanvas: ((UUID?, String) -> Void)?
    public var onDropDrawioFileURLs: (([URL]) -> Bool)?
    public var onOpenNoteInSplitStudio: ((UUID, String?) -> Void)?
    public var onOpenBoundNote: ((DrawioOpenBoundNoteEvent) -> Void)?
    public var onJumpToFullNoteEditor: ((UUID) -> Void)?
    public var onRequestProjectNoteSpec: ((UUID, String) -> Void)?
    public var onExpandNoteOutlineDownstream: ((UUID, String) -> Void)?
    public var onRequestPickExistingNoteForCell: ((String, String) -> Void)?
    public var onSaveExportedFile: ((DrawioExportFileEvent) -> Void)?
    public var onManualSaveFeedback: (() -> Void)?
    public var onCanvasActivityChanged: ((Bool) -> Void)?
    public var makeSnapshotFailureReporter: (@MainActor (UUID, UUID) -> (@MainActor () -> Void))?

    fileprivate weak var webView: AexusDrawioWKWebView?
    private let schemeHandler = DrawioSchemeHandler()
    private var activePdfJobs: [ObjectIdentifier: OffscreenVectorPDFExportJob] = [:]
    private var languageObserver: NSObjectProtocol?

    private struct PendingDiagramLoad {
        var diagram: DrawioDiagram, darkMode: Bool, spotlight: DrawioSpotlightTarget?
        var autoBindImportedVertices: Bool, focusCellId: String?, haloDurationMs: Int
    }
    private struct PendingCanvasInsert { let notes: [DrawioCanvasInsertNotePayload], edges: [DrawioDirectedNoteEdge], dropPoint: CGPoint? }
    private var pendingLoad: PendingDiagramLoad?, lastLoadedRequest: PendingDiagramLoad?
    private var pendingMetadataOverlays: [DrawioNoteOverlayMetadata]?, pendingCanvasInserts: [PendingCanvasInsert] = []
    private var pendingFocusOnActivate: (cellId: String, pageId: String?, haloDurationMs: Int)?
    private var scheduledViewportRefitTask: Task<Void, Never>?, cachedStudioPreferences: DrawioStudioPreferences?
    private var lastPushedDarkMode: Bool?, currentLoadedLanguageCode: String?
    private var snapshotLifecycleID = UUID(), snapshotMutationDispatchGeneration: UInt64 = 0
    private var detachedSnapshotIsPersisted = false
    private var currentSnapshotReceiptID: UUID?, currentSnapshotDiagramID: UUID?, persistedSnapshotReceiptID: UUID?

    public var snapshotLifecycleIdentifier: UUID { snapshotLifecycleID }
    public func invalidateSnapshotCapturesAfterStoreReplacement() { snapshotLifecycleID = UUID(); detachedSnapshotIsPersisted = false }
    @discardableResult fileprivate func recordSnapshotMutationDispatch() -> UInt64 { snapshotMutationDispatchGeneration &+= 1; return snapshotMutationDispatchGeneration }
    fileprivate func hasSnapshotMutationDispatchGeneration(_ generation: UInt64) -> Bool { snapshotMutationDispatchGeneration == generation }
    public func acknowledgeSnapshotPersistence(diagramId: UUID) { if currentSnapshotDiagramID == diagramId { persistedSnapshotReceiptID = currentSnapshotReceiptID } }

    public override init() {
        super.init()
        languageObserver = NotificationCenter.default.addObserver(forName: .aexusLanguageDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.setLanguage(L10n.isEnglish ? "en" : "zh") }
        }
    }
    deinit { if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) } }

    fileprivate func setCanvasFirstResponder(_ focused: Bool) { if isCanvasFirstResponder != focused { isCanvasFirstResponder = focused } }
    fileprivate func isCurrentWebView(_ view: WKWebView) -> Bool { self.webView === view }
    fileprivate func makeSchemeHandler() -> DrawioSchemeHandler { schemeHandler }

    private func resetSelectionState() {
        if selectionCount != 0 { selectionCount = 0 }
        if selectedCellId != nil { selectedCellId = nil }
        if selectedNoteId != nil { selectedNoteId = nil }
        if hasSelectedLiveBoundNote { hasSelectedLiveBoundNote = false }
        if !selectedCellTitle.isEmpty { selectedCellTitle = "" }
        if isSelectedVertex { isSelectedVertex = false }
        if isSelectedEdge { isSelectedEdge = false }
    }

    private func reloadEntry(on view: AexusDrawioWKWebView, isDark: Bool) {
        if pendingLoad == nil, let last = lastLoadedRequest {
            pendingLoad = PendingDiagramLoad(diagram: last.diagram, darkMode: isDark, spotlight: nil, autoBindImportedVertices: false, focusCellId: nil, haloDurationMs: 820)
        }
        let lang = L10n.isEnglish ? "en" : "zh"
        currentLoadedLanguageCode = lang
        view.load(URLRequest(url: DrawioSchemeHandler.makeEntryURL(isDark: isDark, languageCode: lang)))
    }

    fileprivate func attachWebView(_ view: AexusDrawioWKWebView, initialDark: Bool) {
        snapshotLifecycleID = UUID(); detachedSnapshotIsPersisted = false
        if let prev = self.webView, prev !== view { detachWebView(prev) }
        visualReadyFallbackTask?.cancel(); visualReadyFallbackTask = nil
        isEngineReady = false; isCanvasVisualReady = false; isHtmlTextInputFocused = false; lastPushedDarkMode = nil; resetSelectionState()
        self.webView = view; view.canvasController = self; view.navigationDelegate = self; view.uiDelegate = self
        view.installWindowFocusObservers()
        reloadEntry(on: view, isDark: initialDark)
    }

    fileprivate func detachWebView(_ view: AexusDrawioWKWebView, snapshotPersisted: Bool = false) {
        view.tearDownWindowFocusObservers()
        let wasCurrent = self.webView === view
        if wasCurrent {
            scheduledViewportRefitTask?.cancel(); scheduledViewportRefitTask = nil
            snapshotLifecycleID = UUID(); detachedSnapshotIsPersisted = snapshotPersisted
            visualReadyFallbackTask?.cancel(); visualReadyFallbackTask = nil
            isEngineReady = false; isCanvasVisualReady = false; isCanvasFirstResponder = false; isHtmlTextInputFocused = false
            lastPushedDarkMode = nil; currentLoadedLanguageCode = nil; resetSelectionState(); self.webView = nil
        }
        view.canvasController = nil; view.navigationDelegate = nil; view.uiDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
        if wasCurrent { onCanvasActivityChanged?(false) }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let drawioWeb = webView as? AexusDrawioWKWebView, drawioWeb === self.webView else { return }
        visualReadyFallbackTask?.cancel(); visualReadyFallbackTask = nil
        snapshotLifecycleID = UUID(); detachedSnapshotIsPersisted = false; isEngineReady = false; isCanvasVisualReady = false; isHtmlTextInputFocused = false
        reloadEntry(on: drawioWeb, isDark: lastPushedDarkMode ?? lastLoadedRequest?.darkMode ?? false)
    }

    // MARK: - Native -> JS Bridge Calls

    private func invokeBridge(_ jsCall: String, arguments: [String: Any] = [:]) {
        guard isEngineReady, let webView else { return }
        recordSnapshotMutationDispatch()
        webView.callAsyncJavaScript("return window.AexusDrawioBridge ? window.AexusDrawioBridge.\(jsCall) : null;", arguments: arguments, in: nil, in: .page, completionHandler: nil)
    }

    private func transformCachedXML(_ transform: (String) -> String) {
        if var p = pendingLoad { p.diagram.xmlContent = transform(p.diagram.xmlContent); pendingLoad = p }
        if var l = lastLoadedRequest { l.diagram.xmlContent = transform(l.diagram.xmlContent); lastLoadedRequest = l }
    }

    public func loadDiagram(_ diagram: DrawioDiagram, darkMode: Bool, spotlight: DrawioSpotlightTarget? = nil,
                            autoBindImportedVertices: Bool = false, focusCellId: String? = nil, haloDurationMs: Int = 820) {
        snapshotLifecycleID = UUID(); detachedSnapshotIsPersisted = false; activeDiagramId = diagram.id
        liveCanvasHasNodes = (diagram.nodeCount > 0 || diagram.edgeCount > 0); isHtmlTextInputFocused = false
        let loadSpec = PendingDiagramLoad(diagram: diagram, darkMode: darkMode, spotlight: spotlight,
                                          autoBindImportedVertices: autoBindImportedVertices, focusCellId: focusCellId, haloDurationMs: haloDurationMs)
        lastLoadedRequest = loadSpec
        guard isEngineReady, let webView else { pendingLoad = loadSpec; return }

        let langCode = L10n.isEnglish ? "en" : "zh"
        currentLoadedLanguageCode = langCode
        var options: [String: Any] = [
            "title": diagram.title, "language": langCode, "autoBindNewNodes": diagram.autoBindNewNodes,
            "heatmapMode": isHeatmapEnabled, "darkMode": darkMode, "autoBindImportedVertices": autoBindImportedVertices,
            "chromeStyle": resolvedChromeStyleToken(from: cachedStudioPreferences?.chromeStyle)
        ]
        if let prefs = cachedStudioPreferences { options["showGrid"] = prefs.showGrid; options["gridSize"] = prefs.gridSize }
        else { options["showGrid"] = showCanvasGrid }
        if let cachedMeta = pendingMetadataOverlays { options["metadataOverlays"] = Self.serializeOverlayMetadata(cachedMeta) }
        lastPushedDarkMode = darkMode
        if let focusCellId, !focusCellId.isEmpty {
            if let pageId = spotlight?.pageId { options["targetPageId"] = pageId }
            options["focusAndSelectCellId"] = focusCellId; options["haloDurationMs"] = haloDurationMs
        } else if let spotlight, spotlight.diagramId == diagram.id {
            if let pageId = spotlight.pageId { options["targetPageId"] = pageId }
            if let cellId = spotlight.cellId { options["spotlightCellId"] = cellId }
            if let noteId = spotlight.noteId { options["spotlightNoteId"] = noteId.uuidString }
        }

        let targetWebView = webView
        recordSnapshotMutationDispatch()
        webView.callAsyncJavaScript(
            "return window.AexusDrawioBridge ? window.AexusDrawioBridge.loadDiagram(diagramId, xmlContent, options) : false;",
            arguments: ["diagramId": diagram.id.uuidString, "xmlContent": diagram.xmlContent, "options": options], in: nil, in: .page
        ) { [weak self, weak targetWebView] result in
            Task { @MainActor [weak self, weak targetWebView] in
                guard let self, let targetWebView, targetWebView === self.webView else { return }
                if (try? result.get() as? Bool) != true {
                    if self.pendingLoad == nil && self.activeDiagramId == loadSpec.diagram.id { self.pendingLoad = loadSpec }
                    self.isEngineReady = false
                }
            }
        }
    }

    public func scheduleViewportRefit(delayMs: Int = 140) {
        scheduledViewportRefitTask?.cancel()
        scheduledViewportRefitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(max(40, delayMs)))
            guard !Task.isCancelled, let self, self.isEngineReady, self.liveCanvasHasNodes else { return }
            self.performCommand("fitWindow")
        }
    }

    public func setLanguage(_ languageCode: String) {
        let normalized = languageCode.lowercased().hasPrefix("en") ? "en" : "zh"
        currentLoadedLanguageCode = normalized
        invokeBridge("setLanguage(langCode)", arguments: ["langCode": normalized])
    }

    public func editSelectedCellLabel(cellId: String? = nil) {
        guard isEngineReady, let webView else { return }
        if let window = webView.window, window.firstResponder !== webView { window.makeFirstResponder(webView) }
        invokeBridge("editCellLabel(cellId)", arguments: ["cellId": cellId ?? NSNull()])
    }

    public func focusAndSelectCell(cellId: String, pageId: String? = nil, haloDurationMs: Int = 820) {
        guard !cellId.isEmpty else { return }
        guard isEngineReady, let webView else {
            if var p = pendingLoad {
                p.spotlight = pageId.map { DrawioSpotlightTarget(diagramId: p.diagram.id, pageId: $0, cellId: cellId) } ?? p.spotlight
                p.focusCellId = cellId; p.haloDurationMs = haloDurationMs; pendingLoad = p
            } else { pendingFocusOnActivate = (cellId, pageId, haloDurationMs) }
            return
        }
        guard webView.isCanvasActive && !webView.isHidden else { pendingFocusOnActivate = (cellId, pageId, haloDurationMs); return }
        pendingFocusOnActivate = nil
        invokeBridge("focusAndSelectCell(pageId, cellId, haloDurationMs)", arguments: ["pageId": pageId ?? NSNull(), "cellId": cellId, "haloDurationMs": haloDurationMs])
    }

    fileprivate func consumePendingFocusOnActivate() {
        guard let pending = pendingFocusOnActivate else { return }
        pendingFocusOnActivate = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.focusAndSelectCell(cellId: pending.cellId, pageId: pending.pageId, haloDurationMs: pending.haloDurationMs)
        }
    }

    public func pushStudioPreferences(_ prefs: DrawioStudioPreferences) {
        cachedStudioPreferences = prefs
        let nextLang: String = switch prefs.canvasLanguage { case .system: L10n.isEnglish ? "en" : "zh"; case .zh: "zh"; case .en: "en" }
        if currentLoadedLanguageCode != nextLang { setLanguage(nextLang) }
        pushPreferences(chromeStyle: prefs.chromeStyle, showGrid: prefs.showGrid, gridSize: prefs.gridSize)
    }

    public func pushPreferences(autoBindNewNodes: Bool? = nil, heatmapMode: Bool? = nil, darkMode: Bool? = nil,
                                chromeStyle: DrawioEditorChromeStyle? = nil, showGrid: Bool? = nil, gridSize: Int? = nil) {
        guard isEngineReady, webView != nil else { return }
        var prefs: [String: Any] = [:]
        if let autoBindNewNodes { prefs["autoBindNewNodes"] = autoBindNewNodes }
        if let heatmapMode { prefs["heatmapMode"] = heatmapMode }
        if let darkMode, darkMode != lastPushedDarkMode { prefs["darkMode"] = darkMode; lastPushedDarkMode = darkMode }
        if let chromeStyle { prefs["chromeStyle"] = resolvedChromeStyleToken(from: chromeStyle) }
        if let showGrid { showCanvasGrid = showGrid; prefs["showGrid"] = showGrid }
        if let gridSize { prefs["gridSize"] = gridSize }
        if !prefs.isEmpty { invokeBridge("setDiagramPreferences(prefs)", arguments: ["prefs": prefs]) }
    }

    public func selectPage(id: String) { if !id.isEmpty { invokeBridge("selectPageById(pageId)", arguments: ["pageId": id]) } }
    public func createNewPage(name: String? = nil) { invokeBridge("insertNewPage(name)", arguments: ["name": name ?? NSNull()]) }
    public func duplicateCurrentPage() { invokeBridge("duplicateCurrentPage()") }
    public func renamePage(id: String? = nil, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { invokeBridge("renamePageById(pageId, newName)", arguments: ["pageId": id ?? currentPageId, "newName": trimmed]) }
    }
    public func deletePage(id: String? = nil) { if pages.count > 1 { invokeBridge("removePageById(pageId)", arguments: ["pageId": id ?? currentPageId]) } }
    public func exportRetinaPNG(scale: Int = 2, transparent: Bool = false) {
        invokeBridge("exportRasterPng(scale, transparent)", arguments: ["scale": max(1, min(4, scale)), "transparent": transparent])
    }

    private static func serializeOverlayMetadata(_ metadata: [DrawioNoteOverlayMetadata]) -> [[String: Any]] {
        metadata.map {
            ["noteId": $0.noteId.uuidString, "title": $0.title, "snippet": $0.snippet, "folderName": $0.folderName,
             "folderColorHex": $0.folderColorHex, "tags": $0.tags, "wordCount": $0.wordCount,
             "checklistDone": $0.checklistDone, "checklistTotal": $0.checklistTotal, "hasMath": $0.hasMath,
             "hasTables": $0.hasTables, "hasAttachments": $0.hasAttachments, "isPinned": $0.isPinned,
             "isLocked": $0.isLocked, "isRedacted": $0.isRedacted, "isDeleted": $0.isDeleted]
        }
    }

    public func syncNoteMetadataOverlays(_ metadata: [DrawioNoteOverlayMetadata]) {
        pendingMetadataOverlays = metadata
        invokeBridge("syncNoteMetadataOverlays(items, heatmap)", arguments: ["items": Self.serializeOverlayMetadata(metadata), "heatmap": isHeatmapEnabled])
    }
    public func updateNoteTitleFromNative(noteId: UUID, newTitle: String) {
        invokeBridge("updateNoteTitleFromNative(noteId, newTitle)", arguments: ["noteId": noteId.uuidString, "newTitle": newTitle])
    }
    public func unbindNotesFromAllPages(_ noteIds: [UUID]) {
        guard !noteIds.isEmpty else { return }
        let upper = Set(noteIds.map { $0.uuidString.uppercased() })
        transformCachedXML { DrawioRepository.stripNoteBindingsFromXML($0, matchingNoteIds: upper) }
        invokeBridge("unbindNotesFromAllPages(ids)", arguments: ["ids": noteIds.map(\.uuidString)])
    }
    public func redactLockedNotesAcrossAllPages(_ noteIds: [UUID]) {
        guard !noteIds.isEmpty else { return }
        let upper = Set(noteIds.map { $0.uuidString.uppercased() })
        transformCachedXML { DrawioRepository.redactProjectedSpecFromXML($0, matchingNoteIds: upper) }
        invokeBridge("redactLockedNotesAcrossAllPages(ids)", arguments: ["ids": noteIds.map(\.uuidString)])
    }
    public func autoBindAllUnboundVertices() { invokeBridge("autoBindAllUnboundPrimaryVertices()") }

    public func insertNotesOnCanvas(notes: [DrawioCanvasInsertNotePayload], edges: [DrawioDirectedNoteEdge] = [], dropPoint: CGPoint? = nil) {
        guard !notes.isEmpty else { return }
        guard isEngineReady, webView != nil else { pendingCanvasInserts.append(.init(notes: notes, edges: edges, dropPoint: dropPoint)); return }
        invokeBridge("insertNotesOnCanvas(notesList, edgesList, dropPoint)", arguments: [
            "notesList": notes.map(\.dictionaryRepresentation),
            "edgesList": edges.map { ["sourceNoteId": $0.sourceNoteId.uuidString, "targetNoteId": $0.targetNoteId.uuidString, "label": $0.label] },
            "dropPoint": dropPoint.map { ["x": Double($0.x), "y": Double($0.y)] } ?? NSNull()
        ])
    }

    public func createAndBindNoteForSelectedOrSpecificCell(cellId: String? = nil) {
        invokeBridge("createAndBindNoteForCell(cellId)", arguments: ["cellId": cellId ?? NSNull()])
    }
    public func bindCellToExistingNote(cellId: String?, noteId: UUID, noteTitle: String) {
        invokeBridge("bindCellToExistingNote(cellId, noteId, noteTitle)", arguments: ["cellId": cellId ?? NSNull(), "noteId": noteId.uuidString, "noteTitle": noteTitle])
    }
    public func unbindCell(cellId: String? = nil) { invokeBridge("unbindCell(cellId)", arguments: ["cellId": cellId ?? NSNull()]) }
    public func projectNoteSpecOntoCell(cellId: String?, noteId: UUID, title: String, specSubtitle: String, latexFormula: String?) {
        invokeBridge("projectNoteSpecOntoCell(cellId, noteId, title, specSubtitle, latexFormula)", arguments: [
            "cellId": cellId ?? NSNull(), "noteId": noteId.uuidString, "title": title, "specSubtitle": specSubtitle, "latexFormula": latexFormula ?? NSNull()
        ])
    }
    public func expandDownstreamChildren(parentCellId: String, children: [(title: String, noteId: UUID?)]) {
        guard !children.isEmpty else { return }
        let specs: [[String: Any]] = children.map { item in
            var d: [String: Any] = ["title": item.title]; if let nid = item.noteId { d["noteId"] = nid.uuidString }; return d
        }
        invokeBridge("expandDownstreamChildren(parentCellId, childSpecs)", arguments: ["parentCellId": parentCellId, "childSpecs": specs])
    }
    public func spotlight(pageId: String? = nil, cellId: String? = nil, noteId: UUID? = nil, preferReadableZoom: Bool = false) {
        invokeBridge("spotlightTarget(pageId, cellId, noteId, preferReadableZoom)", arguments: [
            "pageId": pageId ?? NSNull(), "cellId": cellId ?? NSNull(), "noteId": noteId?.uuidString ?? NSNull(), "preferReadableZoom": preferReadableZoom
        ])
    }
    public func runAutoLayout(direction: DrawioFlowDirection) { invokeBridge("runAutoLayout(dir)", arguments: ["dir": direction.rawValue]) }
    private func resolvedChromeStyleToken(from style: DrawioEditorChromeStyle?) -> String {
        isFreeformCleanMode ? (style == .classicFull ? DrawioEditorChromeStyle.classicFull.rawValue : "freeformClean") : (style ?? .compactClean).rawValue
    }
    public func setToolMode(_ mode: DrawioCanvasToolMode) { activeToolMode = mode; invokeBridge("setToolMode(mode)", arguments: ["mode": mode.rawValue]) }
    public func insertQuickShape(_ kind: DrawioQuickShapeKind, customTitle: String? = nil) {
        guard isEngineReady, webView != nil else { return }
        if kind != .smartEdge && !liveCanvasHasNodes { liveCanvasHasNodes = true }
        var opts: [String: Any] = [:]; if let customTitle, !customTitle.isEmpty { opts["title"] = customTitle }
        invokeBridge("insertQuickShape(shapeKind, options)", arguments: ["shapeKind": kind.rawValue, "options": opts])
    }
    public func applySemanticStylePreset(_ preset: DrawioSemanticStylePreset) {
        invokeBridge("applyStylePreset(preset)", arguments: ["preset": ["fillColor": preset.fillHex, "strokeColor": preset.strokeHex, "fontColor": preset.fontHex]])
    }
    public func updateSelectedStyle(strokeWidth: Double? = nil, isDashed: Bool? = nil, isRounded: Bool? = nil, edgeRouting: DrawioEdgeRoutingKind? = nil) {
        var patch: [String: Any] = [:]
        if let strokeWidth { patch["strokeWidth"] = strokeWidth }
        if let isDashed { patch["isDashed"] = isDashed }
        if let isRounded { patch["isRounded"] = isRounded }
        if let edgeRouting { patch["edgeRouting"] = edgeRouting.rawValue }
        if !patch.isEmpty { invokeBridge("updateSelectionStyle(patch)", arguments: ["patch": patch]) }
    }
    public func alignOrDistribute(_ action: DrawioAlignAction) { invokeBridge("alignOrDistributeSelection(action)", arguments: ["action": action.rawValue]) }
    public func setZoomScale(_ scale: Double) {
        let clamped = max(0.2, min(4.0, scale))
        zoomPercent = Int((clamped * 100.0).rounded())
        invokeBridge("setZoomScale(scale)", arguments: ["scale": clamped])
    }
    public func setAdvancedShapeDrawerVisible(_ visible: Bool) {
        isAdvancedShapeDrawerVisible = visible
        invokeBridge("setAdvancedShapesDrawerVisible(visible)", arguments: ["visible": visible])
    }
    public func toggleAdvancedShapeDrawer() { setAdvancedShapeDrawerVisible(!isAdvancedShapeDrawerVisible) }
    public func toggleCanvasGrid() { showCanvasGrid.toggle(); pushPreferences(showGrid: showCanvasGrid) }
    public func performCommand(_ command: String) { invokeBridge("performCommand(cmd)", arguments: ["cmd": command]) }

    public func flushSnapshotNow(keepActiveEditor: Bool = false, completion: (() -> Void)? = nil) {
        guard isEngineReady, let webView else { completion?(); return }
        guard let completion else { invokeBridge("flushSnapshotNow(false, keepActiveEditor, true)", arguments: ["keepActiveEditor": keepActiveEditor]); return }
        recordSnapshotMutationDispatch()
        webView.callAsyncJavaScript("return window.AexusDrawioBridge ? window.AexusDrawioBridge.flushSnapshotNow(true, keepActiveEditor) : null;",
                                    arguments: ["keepActiveEditor": keepActiveEditor], in: nil, in: .page) { [weak self] result in
            Task { @MainActor [weak self] in
                if case .success(let val) = result, let dict = val as? [String: Any] { self?.ingestSnapshotPayload(dict) }
                completion()
            }
        }
    }

    public func flushSnapshotChecked(consumeSnapshot: @escaping @MainActor (DrawioSnapshotEvent) throws -> Void,
                                     completion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        if activeDiagramId == nil, pendingLoad == nil, lastLoadedRequest == nil, pendingCanvasInserts.isEmpty { completion(.success(())); return }
        if webView == nil, detachedSnapshotIsPersisted, pendingLoad == nil, pendingCanvasInserts.isEmpty { completion(.success(())); return }
        guard isEngineReady, let webView, let expectedDiagramId = activeDiagramId else { completion(.failure(DrawioSnapshotFlushError.canvasUnavailable)); return }
        guard pendingLoad == nil, pendingCanvasInserts.isEmpty else { completion(.failure(DrawioSnapshotFlushError.canvasBusy)); return }
        let lifecycleID = snapshotLifecycleID, dispatchGeneration = recordSnapshotMutationDispatch()
        let gate = DrawioSnapshotFlushCompletion(completion)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard gate.isPending else { return }
            self?.restoreSnapshotDirty(diagramId: expectedDiagramId)
            gate.finish(.failure(DrawioSnapshotFlushError.timedOut))
        }
        webView.callAsyncJavaScript(
            """
            const bridge = window.AexusDrawioBridge;
            if (!bridge || typeof bridge.flushSnapshotNow !== 'function' || typeof bridge.isComposing !== 'function' || !bridge.ui || !bridge.ui.editor || !bridge.ui.editor.graph) return {status: 'unavailable'};
            if (String(bridge.diagramId).toUpperCase() !== expectedDiagramId) return {status: 'changed'};
            if (bridge.isApplyingExternalSync) return {status: 'busy'};
            if (bridge.isComposing()) return {status: 'composing'};
            return {status: 'captured', payload: bridge.flushSnapshotNow(true, false)};
            """,
            arguments: ["expectedDiagramId": expectedDiagramId.uuidString], in: nil, in: .page
        ) { [weak self, weak webView] result in
            Task { @MainActor [weak self, weak webView] in
                guard gate.isPending else { return }
                guard let self, let webView else { gate.finish(.failure(DrawioSnapshotFlushError.captureUnconfirmed)); return }
                let fail: (Error) -> Void = { self.restoreSnapshotDirty(diagramId: expectedDiagramId); gate.finish(.failure($0)) }
                guard self.webView === webView, self.snapshotLifecycleID == lifecycleID,
                      self.snapshotMutationDispatchGeneration == dispatchGeneration, self.activeDiagramId == expectedDiagramId,
                      self.isEngineReady, self.pendingLoad == nil, self.pendingCanvasInserts.isEmpty else {
                    fail(DrawioSnapshotFlushError.captureUnconfirmed); return
                }
                switch result {
                case .failure(let error): fail(error)
                case .success(let value):
                    guard let resp = value as? [String: Any], let status = resp["status"] as? String else { fail(DrawioSnapshotFlushError.malformedSnapshot); return }
                    switch status {
                    case "unavailable": fail(DrawioSnapshotFlushError.canvasUnavailable); return
                    case "changed": fail(DrawioSnapshotFlushError.canvasChanged); return
                    case "busy": fail(DrawioSnapshotFlushError.canvasBusy); return
                    case "composing": fail(DrawioSnapshotFlushError.compositionInProgress); return
                    case "captured": break
                    default: fail(DrawioSnapshotFlushError.malformedSnapshot); return
                    }
                    guard let payload = resp["payload"] as? [String: Any], self.isCompleteSnapshotPayload(payload, diagramId: expectedDiagramId) else {
                        fail(DrawioSnapshotFlushError.malformedSnapshot); return
                    }
                    var persistence: Result<Void, Error> = .failure(DrawioSnapshotFlushError.malformedSnapshot)
                    self.ingestSnapshotPayload(payload) { snapshot in persistence = Result { try consumeSnapshot(snapshot) } }
                    switch persistence {
                    case .success:
                        guard self.snapshotLifecycleID == lifecycleID, self.activeDiagramId == expectedDiagramId, self.webView === webView else {
                            fail(DrawioSnapshotFlushError.canvasChanged); return
                        }
                        gate.finish(.success(()))
                    case .failure(let error): fail(error)
                    }
                }
            }
        }
    }

    fileprivate func isCompleteSnapshotPayload(_ payload: [String: Any], diagramId: UUID) -> Bool {
        guard let id = payload["diagramId"] as? String, UUID(uuidString: id) == diagramId,
              let xml = payload["xmlContent"] as? String, !xml.isEmpty,
              let nc = payload["nodeCount"] as? Int, nc >= 0, let ec = payload["edgeCount"] as? Int, ec >= 0,
              let pc = payload["pageCount"] as? Int, pc >= 1,
              let bindings = payload["bindings"] as? [[String: Any]], let edges = payload["directedEdges"] as? [[String: Any]] else { return false }
        return bindings.allSatisfy { $0["cellId"] is String && ($0["noteId"] as? String).flatMap(UUID.init) != nil }
            && edges.allSatisfy { ($0["sourceNoteId"] as? String).flatMap(UUID.init) != nil && ($0["targetNoteId"] as? String).flatMap(UUID.init) != nil }
    }

    public func restoreSnapshotDirty(diagramId: UUID) { if activeDiagramId == diagramId { invokeBridge("restoreSnapshotDirty(diagramId)", arguments: ["diagramId": diagramId.uuidString]) } }
    public func flushSnapshotAsync(keepActiveEditor: Bool = false) async {
        await withCheckedContinuation { cont in flushSnapshotNow(keepActiveEditor: keepActiveEditor) { cont.resume() } }
    }

    // MARK: - 120Hz Topological Walkthrough Controls

    public func startWalkthrough(onStepSelected: ((DrawioWalkthroughStep) -> Void)? = nil) {
        guard isEngineReady, let webView else { return }
        webView.callAsyncJavaScript("return window.AexusDrawioBridge ? window.AexusDrawioBridge.getTopologicalWalkthroughSteps() : [];",
                                    arguments: [:], in: nil, in: .page) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, case .success(let raw) = result, let list = raw as? [[String: Any]] else { return }
                let parsed: [DrawioWalkthroughStep] = list.compactMap { d in
                    guard let cellId = d["cellId"] as? String else { return nil }
                    return DrawioWalkthroughStep(pageId: (d["pageId"] as? String) ?? "page-1", pageName: (d["pageName"] as? String) ?? "Page-1",
                                                 cellId: cellId, plainTitle: (d["plainTitle"] as? String) ?? "Node", noteId: (d["noteId"] as? String).flatMap(UUID.init))
                }
                guard !parsed.isEmpty else { return }
                withAnimation(.snappy(duration: 0.22)) { self.walkthroughSteps = parsed; self.walkthroughIndex = 0; self.isWalkthroughActive = true }
                self.focusWalkthroughStep(at: 0, onStepSelected: onStepSelected)
            }
        }
    }

    public func stepWalkthrough(delta: Int, onStepSelected: ((DrawioWalkthroughStep) -> Void)? = nil) {
        guard isWalkthroughActive, !walkthroughSteps.isEmpty else { return }
        let next = ((walkthroughIndex + delta) % walkthroughSteps.count + walkthroughSteps.count) % walkthroughSteps.count
        withAnimation(.snappy(duration: 0.18)) { walkthroughIndex = next }
        focusWalkthroughStep(at: next, onStepSelected: onStepSelected)
    }
    public func stopWalkthrough() { withAnimation(.snappy(duration: 0.22)) { isWalkthroughActive = false; walkthroughSteps = []; walkthroughIndex = 0 } }
    private func focusWalkthroughStep(at index: Int, onStepSelected: ((DrawioWalkthroughStep) -> Void)?) {
        guard walkthroughSteps.indices.contains(index) else { return }
        let step = walkthroughSteps[index]
        spotlight(pageId: step.pageId, cellId: step.cellId, noteId: step.noteId)
        onStepSelected?(step)
    }

    // MARK: - Incoming JS -> Swift Message Router

    private static func parsePagesList(from payload: [String: Any]) -> [DrawioPageSummary]? {
        (payload["pages"] as? [[String: Any]])?.enumerated().map { idx, item in
            DrawioPageSummary(id: (item["id"] as? String) ?? "page-\(idx + 1)", name: (item["name"] as? String) ?? "Page-\(idx + 1)", index: (item["index"] as? Int) ?? idx)
        }
    }

    @discardableResult
    fileprivate func ingestSnapshotPayload(_ payload: [String: Any], consumeSnapshot: (@MainActor (DrawioSnapshotEvent) -> Void)? = nil) -> Bool {
        guard let diagId = (payload["diagramId"] as? String).flatMap(UUID.init), let xmlContent = payload["xmlContent"] as? String else { return false }
        let svgPreview = payload["svgPreview"] as? String
        let nodeCount = (payload["nodeCount"] as? Int) ?? 0, edgeCount = (payload["edgeCount"] as? Int) ?? 0
        let nextHasNodes = nodeCount > 0 || edgeCount > 0
        if liveCanvasHasNodes != nextHasNodes { liveCanvasHasNodes = nextHasNodes }
        let pageCount = max(1, (payload["pageCount"] as? Int) ?? 1)
        let bindings: [DrawioNodeBinding] = ((payload["bindings"] as? [[String: Any]]) ?? []).compactMap { b in
            guard let cellId = b["cellId"] as? String, let noteId = (b["noteId"] as? String).flatMap(UUID.init) else { return nil }
            return DrawioNodeBinding(diagramId: diagId, pageId: (b["pageId"] as? String) ?? "page-1", pageName: (b["pageName"] as? String) ?? "Page-1",
                                     cellId: cellId, cellLabel: (b["cellLabel"] as? String) ?? "", noteId: noteId)
        }
        let edges: [DrawioDirectedNoteEdge] = ((payload["directedEdges"] as? [[String: Any]]) ?? []).compactMap { e in
            guard let src = (e["sourceNoteId"] as? String).flatMap(UUID.init), let dst = (e["targetNoteId"] as? String).flatMap(UUID.init) else { return nil }
            return DrawioDirectedNoteEdge(sourceNoteId: src, targetNoteId: dst, label: (e["label"] as? String) ?? "")
        }
        if var last = lastLoadedRequest, last.diagram.id == diagId {
            last.diagram.xmlContent = xmlContent; if let svgPreview { last.diagram.svgPreview = svgPreview }
            last.diagram.nodeCount = nodeCount; last.diagram.edgeCount = edgeCount; last.diagram.pageCount = pageCount
            last.spotlight = nil; last.autoBindImportedVertices = false; last.focusCellId = nil; last.haloDurationMs = 820
            lastLoadedRequest = last
        }
        let receiptID = UUID()
        currentSnapshotReceiptID = receiptID; currentSnapshotDiagramID = diagId; persistedSnapshotReceiptID = nil
        let snapshot = DrawioSnapshotEvent(diagramId: diagId, xmlContent: xmlContent, svgPreview: svgPreview,
                                           nodeCount: nodeCount, edgeCount: edgeCount, pageCount: pageCount, bindings: bindings, directedEdges: edges)
        if let consumeSnapshot { consumeSnapshot(snapshot) } else { onDiagramSnapshot?(snapshot) }
        return persistedSnapshotReceiptID == receiptID
    }

    private func applyPagePayload(_ payload: [String: Any]) {
        if let pid = payload["pageId"] as? String { currentPageId = pid }
        if let pname = payload["pageName"] as? String { currentPageName = pname }
        if let nextPages = Self.parsePagesList(from: payload), pages != nextPages { pages = nextPages }
    }

    fileprivate func handleScriptMessage(_ rawBody: Any, from senderWebView: WKWebView) {
        guard senderWebView === self.webView, let env = rawBody as? [String: Any], let type = env["type"] as? String else { return }
        let payload = (env["payload"] as? [String: Any]) ?? [:]

        switch type {
        case "ready":
            snapshotLifecycleID = UUID(); detachedSnapshotIsPersisted = false; isEngineReady = true
            setLanguage(L10n.isEnglish ? "en" : "zh")
            if let p = cachedStudioPreferences { pushPreferences(chromeStyle: p.chromeStyle, showGrid: p.showGrid, gridSize: p.gridSize) }
            if let p = pendingLoad {
                pendingLoad = nil
                loadDiagram(p.diagram, darkMode: p.darkMode, spotlight: p.spotlight, autoBindImportedVertices: p.autoBindImportedVertices,
                            focusCellId: p.focusCellId, haloDurationMs: p.haloDurationMs)
                visualReadyFallbackTask?.cancel()
                visualReadyFallbackTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !Task.isCancelled, let self, self.isEngineReady else { return }
                    self.isCanvasVisualReady = true
                }
            } else {
                if let cached = pendingMetadataOverlays { syncNoteMetadataOverlays(cached) }
                isCanvasVisualReady = true
            }
            if webView?.isCanvasActive == true && pendingFocusOnActivate != nil { consumePendingFocusOnActivate() }
            if !pendingCanvasInserts.isEmpty {
                let queued = pendingCanvasInserts; pendingCanvasInserts.removeAll()
                queued.forEach { insertNotesOnCanvas(notes: $0.notes, edges: $0.edges, dropPoint: $0.dropPoint) }
            }
        case "firstFrameReady":
            visualReadyFallbackTask?.cancel(); visualReadyFallbackTask = nil
            if !isCanvasVisualReady { isCanvasVisualReady = true }
        case "htmlInputFocusChanged":
            let next = (payload["focused"] as? Bool) ?? false; if isHtmlTextInputFocused != next { isHtmlTextInputFocused = next }
        case "selectionChanged":
            selectionCount = (payload["selectionCount"] as? Int) ?? 0
            selectedCellId = payload["cellId"] as? String
            selectedNoteId = (payload["noteId"] as? String).flatMap(UUID.init)
            hasSelectedLiveBoundNote = (payload["hasLiveBoundNote"] as? Bool) ?? (selectedNoteId != nil)
            selectedCellTitle = (payload["plainTitle"] as? String) ?? ""
            isSelectedVertex = (payload["isVertex"] as? Bool) ?? false
            isSelectedEdge = (payload["isEdge"] as? Bool) ?? false
            if let z = payload["zoomPercent"] as? Int { zoomPercent = max(10, min(400, z)) }
            if selectionCount > 0 {
                let nextStyle = DrawioSelectedStyleSummary(
                    fillHex: (payload["fillColor"] as? String) ?? "#FFFFFF", strokeHex: (payload["strokeColor"] as? String) ?? "#CBD5E1",
                    strokeWidth: (payload["strokeWidth"] as? Double) ?? Double((payload["strokeWidth"] as? Int) ?? 2),
                    isDashed: (payload["isDashed"] as? Bool) ?? false, isRounded: (payload["isRounded"] as? Bool) ?? true,
                    edgeRouting: DrawioEdgeRoutingKind(rawValue: (payload["edgeRouting"] as? String) ?? "orthogonal") ?? .orthogonal
                )
                if selectedStyle != nextStyle { selectedStyle = nextStyle }
            }
            applyPagePayload(payload)
        case "zoomChanged":
            if let z = payload["zoomPercent"] as? Int, zoomPercent != z { zoomPercent = max(10, min(400, z)) }
        case "chromeStateChanged":
            if let z = payload["zoomPercent"] as? Int, zoomPercent != z { zoomPercent = max(10, min(400, z)) }
            if let m = (payload["toolMode"] as? String).flatMap(DrawioCanvasToolMode.init), activeToolMode != m { activeToolMode = m }
            if let d = payload["advancedShapesOpen"] as? Bool, isAdvancedShapeDrawerVisible != d { isAdvancedShapeDrawerVisible = d }
            if let g = payload["showGrid"] as? Bool, showCanvasGrid != g { showCanvasGrid = g }
        case "pagesChanged": applyPagePayload(payload)
        case "diagramRenamed":
            let title = ((payload["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { onDiagramRenamedFromCanvas?((payload["diagramId"] as? String).flatMap(UUID.init) ?? activeDiagramId, title) }
        case "nodesCreated":
            let parsed = Self.parseCreatedNodes(from: payload)
            if !parsed.isEmpty { if !liveCanvasHasNodes { liveCanvasHasNodes = true }; onNodesCreated?(parsed) }
        case "nodesRestored":
            let parsed = Self.parseCreatedNodes(from: payload); if !parsed.isEmpty { onNodesRestored?(parsed) }
        case "nodesRenamed":
            let renamed: [DrawioRenamedNodeEvent] = ((payload["nodes"] as? [[String: Any]]) ?? []).compactMap { item in
                guard let cellId = item["cellId"] as? String, let noteId = (item["noteId"] as? String).flatMap(UUID.init) else { return nil }
                return DrawioRenamedNodeEvent(diagramId: (item["diagramId"] as? String).flatMap(UUID.init),
                                              pageId: (item["pageId"] as? String) ?? "page-1", pageName: (item["pageName"] as? String) ?? "Page-1",
                                              cellId: cellId, rawLabel: (item["label"] as? String) ?? "", plainTitle: (item["plainTitle"] as? String) ?? "", noteId: noteId)
            }
            if !renamed.isEmpty { onNodesRenamed?(renamed) }
        case "nodesRemovedFromDiagram":
            let ids = ((payload["unreferencedNoteIds"] as? [String]) ?? []).compactMap(UUID.init)
            if !ids.isEmpty { onNodesRemovedFromDiagram?((payload["diagramId"] as? String).flatMap(UUID.init), ids) }
        case "diagramSnapshot": ingestSnapshotPayload(payload)
        case "openNoteInSplitStudio":
            if let noteId = (payload["noteId"] as? String).flatMap(UUID.init) { onOpenNoteInSplitStudio?(noteId, payload["cellId"] as? String) }
        case "openBoundNote":
            if let noteId = (payload["noteId"] as? String).flatMap(UUID.init), let cellId = payload["cellId"] as? String {
                onOpenBoundNote?(DrawioOpenBoundNoteEvent(diagramId: (payload["diagramId"] as? String).flatMap(UUID.init) ?? activeDiagramId,
                                                          pageId: (payload["pageId"] as? String) ?? currentPageId, cellId: cellId, noteId: noteId,
                                                          shapeLabel: (payload["shapeLabel"] as? String) ?? selectedCellTitle))
            }
        case "jumpToFullNoteEditor":
            if let noteId = (payload["noteId"] as? String).flatMap(UUID.init) { onJumpToFullNoteEditor?(noteId) }
        case "requestProjectNoteSpec":
            if let noteId = (payload["noteId"] as? String).flatMap(UUID.init), let cellId = payload["cellId"] as? String { onRequestProjectNoteSpec?(noteId, cellId) }
        case "expandNoteOutlineDownstream":
            if let noteId = (payload["noteId"] as? String).flatMap(UUID.init), let cellId = payload["cellId"] as? String { onExpandNoteOutlineDownstream?(noteId, cellId) }
        case "requestPickExistingNoteForCell":
            if let cellId = payload["cellId"] as? String { onRequestPickExistingNoteForCell?(cellId, (payload["plainTitle"] as? String) ?? "") }
        case "saveExportedFile":
            onSaveExportedFile?(DrawioExportFileEvent(
                diagramId: (payload["diagramId"] as? String).flatMap(UUID.init), filename: (payload["filename"] as? String) ?? "diagram.drawio",
                format: (payload["format"] as? String) ?? "drawio", mimeType: (payload["mimeType"] as? String) ?? "application/xml",
                isBase64: (payload["isBase64"] as? Bool) ?? false, rawDataString: (payload["data"] as? String) ?? ""
            ))
        case "exportVectorPdf":
            guard let svgMarkup = payload["svgMarkup"] as? String, !svgMarkup.isEmpty else { return }
            renderAndExportVectorPDF(diagramId: (payload["diagramId"] as? String).flatMap(UUID.init),
                                     filename: (payload["filename"] as? String) ?? "diagram.pdf", svgMarkup: svgMarkup,
                                     width: CGFloat((payload["width"] as? Double) ?? 800.0), height: CGFloat((payload["height"] as? Double) ?? 600.0))
        case "manualSaveTriggered": onManualSaveFeedback?()
        default: break
        }
    }

    private func renderAndExportVectorPDF(diagramId: UUID?, filename: String, svgMarkup: String, width: CGFloat, height: CGFloat) {
        var jobBox: OffscreenVectorPDFExportJob?
        let job = OffscreenVectorPDFExportJob(schemeHandler: DrawioSchemeHandler(explicitRootURL: schemeHandler.webappRootURL),
                                              svgMarkup: svgMarkup, width: width, height: height) { [weak self] pdfData in
            if let created = jobBox { self?.activePdfJobs.removeValue(forKey: ObjectIdentifier(created)) }
            guard let self, let pdfData, !pdfData.isEmpty else { return }
            self.onSaveExportedFile?(DrawioExportFileEvent(diagramId: diagramId, filename: filename, format: "pdf", mimeType: "application/pdf",
                                                           isBase64: true, rawDataString: pdfData.base64EncodedString()))
        }
        jobBox = job; activePdfJobs[ObjectIdentifier(job)] = job
    }

    private static func parseCreatedNodes(from payload: [String: Any]) -> [DrawioCreatedNodeEvent] {
        ((payload["nodes"] as? [[String: Any]]) ?? []).compactMap { item in
            guard let cellId = item["cellId"] as? String, let noteId = (item["noteId"] as? String).flatMap(UUID.init) else { return nil }
            return DrawioCreatedNodeEvent(diagramId: (item["diagramId"] as? String).flatMap(UUID.init),
                                          pageId: (item["pageId"] as? String) ?? "page-1", pageName: (item["pageName"] as? String) ?? "Page-1",
                                          cellId: cellId, rawLabel: (item["label"] as? String) ?? "", plainTitle: (item["plainTitle"] as? String) ?? "",
                                          noteId: noteId, clonedFromNoteId: (item["clonedFromNoteId"] as? String).flatMap(UUID.init))
        }
    }

    // MARK: - WKUIDelegate

    public func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let win = webView.window, win.isVisible else { completionHandler(); return }
        let a = NSAlert(); a.messageText = L10n.t("节点流图", "Node Flow"); a.informativeText = message
        a.addButton(withTitle: L10n.t("确定", "OK")); a.beginSheetModal(for: win) { _ in completionHandler() }
    }
    public func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let win = webView.window, win.isVisible else { completionHandler(true); return }
        let a = NSAlert(); a.messageText = L10n.t("确认", "Confirm"); a.informativeText = message
        a.addButton(withTitle: L10n.t("确定", "OK")); a.addButton(withTitle: L10n.t("取消", "Cancel"))
        a.beginSheetModal(for: win) { completionHandler($0 == .alertFirstButtonReturn) }
    }
    public func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        guard let win = webView.window, win.isVisible else { completionHandler(defaultText); return }
        let a = NSAlert(); a.messageText = prompt
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.usesSingleLineMode = true; input.lineBreakMode = .byTruncatingTail; input.stringValue = defaultText ?? ""
        a.accessoryView = input; a.addButton(withTitle: L10n.t("确定", "OK")); a.addButton(withTitle: L10n.t("取消", "Cancel"))
        a.layout(); a.window.initialFirstResponder = input
        a.beginSheetModal(for: win) { completionHandler($0 == .alertFirstButtonReturn ? input.stringValue : nil) }
        DispatchQueue.main.async { a.window.makeFirstResponder(input); input.currentEditor()?.selectAll(nil) }
    }
    public func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard let win = webView.window, win.isVisible else { completionHandler(nil); return }
        let p = NSOpenPanel(); p.canChooseFiles = true; p.canChooseDirectories = parameters.allowsDirectories; p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.beginSheetModal(for: win) { completionHandler($0 == .OK ? p.urls : nil) }
    }
}

// MARK: - SwiftUI NSViewRepresentable Wrapper

public struct DrawioWebCanvasRepresentable: NSViewRepresentable {
    public let controller: DrawioCanvasController, isDark: Bool, isActive: Bool
    public let onDropIdentifierString: ((String, CGPoint) -> Bool)?
    public let onDropDrawioFileURLs: (([URL]) -> Bool)?
    public let onDropTargetChanged: ((Bool) -> Void)?

    public init(controller: DrawioCanvasController, isDark: Bool, isActive: Bool = true,
                onDropIdentifierString: ((String, CGPoint) -> Bool)? = nil,
                onDropDrawioFileURLs: (([URL]) -> Bool)? = nil, onDropTargetChanged: ((Bool) -> Void)? = nil) {
        self.controller = controller; self.isDark = isDark; self.isActive = isActive
        self.onDropIdentifierString = onDropIdentifierString; self.onDropDrawioFileURLs = onDropDrawioFileURLs; self.onDropTargetChanged = onDropTargetChanged
    }

    public func makeNSView(context: Context) -> AexusDrawioWKWebView {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .default()
        config.setURLSchemeHandler(controller.makeSchemeHandler(), forURLScheme: DrawioSchemeHandler.scheme)
        let uc = WKUserContentController(); uc.add(WeakDrawioMessageHandler(target: controller), name: DrawioCanvasController.messageHandlerName)
        let bootShieldJS = """
        (function(){
          if (document.getElementById('aexus-boot-shield')) return;
          var s = document.createElement('style');
          s.id = 'aexus-boot-shield';
          s.textContent = 'html,body,body.geEditor{background:transparent!important}#geInfo,#geStatus,.geSplashLogo,.geAppIcon{display:none!important;visibility:hidden!important;opacity:0!important}body:not([data-aexus-chrome]) .geMenubarContainer,body:not([data-aexus-chrome]) .geToolbarContainer,body:not([data-aexus-chrome]) .geSidebarContainer,body:not([data-aexus-chrome]) .geFormatContainer,body:not([data-aexus-chrome]) .geTabContainer,body:not([data-aexus-chrome]) .geFooterContainer,body:not([data-aexus-chrome]) .geHsplit{display:none!important;visibility:hidden!important;opacity:0!important}';
          (document.head || document.documentElement).appendChild(s);
        })();
        """
        uc.addUserScript(WKUserScript(source: bootShieldJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = uc; config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let webView = AexusDrawioWKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground"); webView.allowsMagnification = false
        webView.isCanvasActive = isActive; webView.isHidden = !isActive
        webView.onDropIdentifierString = onDropIdentifierString; webView.onDropDrawioFileURLs = onDropDrawioFileURLs; webView.onDropTargetChanged = onDropTargetChanged
        controller.attachWebView(webView, initialDark: isDark); controller.onCanvasActivityChanged?(isActive)
        return webView
    }

    public func updateNSView(_ nsView: AexusDrawioWKWebView, context: Context) {
        nsView.onDropIdentifierString = onDropIdentifierString; nsView.onDropDrawioFileURLs = onDropDrawioFileURLs; nsView.onDropTargetChanged = onDropTargetChanged
        guard controller.isCurrentWebView(nsView) else { return }
        let activityChanged = nsView.isCanvasActive != isActive
        if activityChanged {
            if !isActive {
                let inSubtree = (nsView.window?.firstResponder as? NSView).map { $0 === nsView || $0.isDescendant(of: nsView) } ?? false
                controller.flushSnapshotNow(); nsView.isCanvasActive = false; nsView.isHidden = true
                if inSubtree { nsView.window?.makeFirstResponder(nil) }
                nsView.refreshCanvasFirstResponderState()
            } else {
                nsView.isHidden = false; nsView.isCanvasActive = true; nsView.refreshCanvasFirstResponderState(); controller.consumePendingFocusOnActivate()
            }
        } else if nsView.isHidden != !isActive {
            nsView.isHidden = !isActive; nsView.refreshCanvasFirstResponderState()
        }
        controller.pushPreferences(darkMode: isDark)
        if activityChanged { controller.onCanvasActivityChanged?(isActive) }
    }

    public static func dismantleNSView(_ nsView: AexusDrawioWKWebView, coordinator: ()) {
        let owner = nsView.canvasController
        guard let owner, owner.isEngineReady, owner.isCurrentWebView(nsView) else { owner?.detachWebView(nsView); return }
        let lifecycleID = owner.snapshotLifecycleIdentifier, diagramId = owner.activeDiagramId
        let reportFailure = diagramId.flatMap { owner.makeSnapshotFailureReporter?($0, lifecycleID) }
        let dispatchGeneration = owner.recordSnapshotMutationDispatch()
        nsView.callAsyncJavaScript(
            """
            const bridge = window.AexusDrawioBridge;
            if (!bridge) return null;
            const wasComposing = typeof bridge.isComposing !== 'function' || bridge.isComposing();
            const snapshot = bridge.flushSnapshotNow(true, false);
            if (snapshot) snapshot.__aexusWasComposing = wasComposing;
            return snapshot;
            """,
            arguments: [:], in: nil, in: .page
        ) { result in
            Task { @MainActor in
                guard owner.isCurrentWebView(nsView) else { reportFailure?(); owner.detachWebView(nsView); return }
                guard owner.snapshotLifecycleIdentifier == lifecycleID, owner.activeDiagramId == diagramId,
                      owner.hasSnapshotMutationDispatchGeneration(dispatchGeneration) else {
                    reportFailure?(); if let curId = owner.activeDiagramId { owner.restoreSnapshotDirty(diagramId: curId) }
                    owner.detachWebView(nsView); return
                }
                var persisted = false
                if case .success(let val) = result, let dict = val as? [String: Any], let diagramId, owner.isCompleteSnapshotPayload(dict, diagramId: diagramId) {
                    let settled = (dict["__aexusWasComposing"] as? Bool) == false
                    let ack = owner.ingestSnapshotPayload(dict)
                    if !settled { reportFailure?() }
                    persisted = ack && settled && owner.isCurrentWebView(nsView) && owner.snapshotLifecycleIdentifier == lifecycleID && owner.activeDiagramId == diagramId
                } else { reportFailure?() }
                if !persisted, owner.isCurrentWebView(nsView), let curId = owner.activeDiagramId { owner.restoreSnapshotDirty(diagramId: curId) }
                owner.detachWebView(nsView, snapshotPersisted: persisted)
            }
        }
    }
}

// MARK: - Native Vector SVG Thumbnail Renderer

public struct DrawioSVGThumbnailView: View {
    public let svgMarkup: String?, fallbackIcon: String, accentColor: Color
    @Environment(\.colorScheme) private var colorScheme

    public init(svgMarkup: String?, fallbackIcon: String = "square.on.circle", accentColor: Color = Color.orange) {
        self.svgMarkup = svgMarkup; self.fallbackIcon = fallbackIcon; self.accentColor = accentColor
    }

    private static let bgRectRegex = try? NSRegularExpression(
        pattern: #"<rect[^>]*\bwidth=["']100%["'][^>]*\bheight=["']100%["'][^>]*\bfill=["'](?:#fff(?:fff)?|white|rgb\(255,\s*255,\s*255\))["'][^>]*/?>"#,
        options: [.caseInsensitive]
    )
    @MainActor private static let imageCache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 64; return c }()

    private static func normalizedSVGMarkup(_ raw: String, isDark: Bool) -> String {
        guard isDark else { return raw }
        var cleaned = raw.replacingOccurrences(of: "background-color: rgb(255, 255, 255);", with: "")
            .replacingOccurrences(of: "background-color:#ffffff;", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "background-color: #ffffff;", with: "", options: .caseInsensitive)
        if let regex = Self.bgRectRegex { cleaned = regex.stringByReplacingMatches(in: cleaned, range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned), withTemplate: "") }
        return cleaned
    }

    @MainActor private var renderedImage: NSImage? {
        guard let svg = svgMarkup, !svg.isEmpty else { return nil }
        let isDark = colorScheme == .dark, key = "\(isDark ? "D" : "L"):\(svg.count):\(svg.hashValue)" as NSString
        if let cached = Self.imageCache.object(forKey: key) { return cached }
        guard let data = Self.normalizedSVGMarkup(svg, isDark: isDark).data(using: .utf8), let img = NSImage(data: data) else { return nil }
        Self.imageCache.setObject(img, forKey: key); return img
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isDark ? Color(red: 0.133, green: 0.133, blue: 0.145) : Color(red: 0.992, green: 0.988, blue: 0.980))
            if let image = renderedImage {
                Image(nsImage: image).resizable().scaledToFit().padding(6)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: fallbackIcon).font(.system(size: 20, weight: .medium)).foregroundStyle(accentColor.opacity(isDark ? 0.90 : 0.82))
                    Text(L10n.t("节点流图", "Node Flow")).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.secondary)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.08), lineWidth: 0.75))
    }
}

// MARK: - AppKit Cursor Primitives

#if canImport(AppKit)
public enum DrawioCursorKind: Equatable, Sendable {
    case pointingHand, resizeLeftRight
    @MainActor var nsCursor: NSCursor { self == .resizeLeftRight ? .resizeLeftRight : .pointingHand }
}

internal final class DrawioCursorTrackingView: NSView {
    @MainActor internal private(set) static var activeHoverOwners: [ObjectIdentifier: DrawioCursorKind] = [:]
    @MainActor internal static var activePointerOwnerIds: Set<ObjectIdentifier> { Set(activeHoverOwners.keys) }
    @MainActor private static var resolvedActiveCursor: NSCursor { activeHoverOwners.values.contains(.resizeLeftRight) ? .resizeLeftRight : .pointingHand }

    var cursorKind: DrawioCursorKind = .pointingHand {
        didSet {
            guard oldValue != cursorKind else { return }
            if isRegisteredInOwnerSet { Self.activeHoverOwners[ObjectIdentifier(self)] = cursorKind; Self.resolvedActiveCursor.set() }
            window?.invalidateCursorRects(for: self)
        }
    }
    var isEnabled: Bool = true {
        didSet {
            guard oldValue != isEnabled else { return }
            updateTrackingAreas()
            if isEnabled { if Self.activeHoverOwners.isEmpty { window?.invalidateCursorRects(for: self) } }
            else { unregisterOwnerAndRestoreIfNeeded(in: window) }
        }
    }
    private var trackingAreaRef: NSTrackingArea?, isRegisteredInOwnerSet: Bool = false

    deinit {
        if isRegisteredInOwnerSet && Thread.isMainThread {
            let ownerId = ObjectIdentifier(self)
            MainActor.assumeIsolated {
                guard Self.activeHoverOwners.removeValue(forKey: ownerId) != nil else { return }
                (Self.activeHoverOwners.isEmpty ? NSCursor.arrow : Self.resolvedActiveCursor).set()
            }
        }
    }
    @MainActor internal func registerOwner() {
        isRegisteredInOwnerSet = true; Self.activeHoverOwners[ObjectIdentifier(self)] = cursorKind; Self.resolvedActiveCursor.set()
    }
    @MainActor internal func unregisterOwnerAndRestoreIfNeeded(in targetWindow: NSWindow? = nil) {
        isRegisteredInOwnerSet = false
        guard Self.activeHoverOwners.removeValue(forKey: ObjectIdentifier(self)) != nil else { return }
        if Self.activeHoverOwners.isEmpty { NSCursor.arrow.set(); (targetWindow ?? window)?.invalidateCursorRects(for: self) }
        else { Self.resolvedActiveCursor.set() }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func resetCursorRects() {
        super.resetCursorRects(); guard isEnabled, !bounds.isEmpty else { return }
        addCursorRect(visibleRect.isEmpty ? bounds : visibleRect, cursor: cursorKind.nsCursor)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing); trackingAreaRef = nil }
        guard isEnabled else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area); trackingAreaRef = area
    }
    override func mouseEntered(with event: NSEvent) { if isEnabled { registerOwner() } }
    override func cursorUpdate(with event: NSEvent) { if isEnabled { registerOwner() } else { unregisterOwnerAndRestoreIfNeeded(in: window) } }
    override func mouseExited(with event: NSEvent) { unregisterOwnerAndRestoreIfNeeded(in: window) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if Self.activeHoverOwners.isEmpty { window?.invalidateCursorRects(for: self) } }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); if Self.activeHoverOwners.isEmpty { window?.invalidateCursorRects(for: self) } }
    override func viewWillMove(toWindow newWindow: NSWindow?) { if newWindow == nil { unregisterOwnerAndRestoreIfNeeded(in: window) }; super.viewWillMove(toWindow: newWindow) }
}

internal struct DrawioCursorRepresentable: NSViewRepresentable {
    let kind: DrawioCursorKind, enabled: Bool
    func makeNSView(context: Context) -> DrawioCursorTrackingView { let v = DrawioCursorTrackingView(frame: .zero); v.cursorKind = kind; v.isEnabled = enabled; return v }
    func updateNSView(_ nsView: DrawioCursorTrackingView, context: Context) { nsView.cursorKind = kind; nsView.isEnabled = enabled }
}
#endif

public extension View {
    @ViewBuilder func drawioPointingHand(_ enabled: Bool = true) -> some View {
        #if canImport(AppKit)
        overlay(DrawioCursorRepresentable(kind: .pointingHand, enabled: enabled))
        #else
        self
        #endif
    }
    @ViewBuilder func drawioResizeLeftRight(_ enabled: Bool = true) -> some View {
        #if canImport(AppKit)
        overlay(DrawioCursorRepresentable(kind: .resizeLeftRight, enabled: enabled))
        #else
        self
        #endif
    }
}

// MARK: - CJK IME-Safe Single-Line Commit TextField

#if canImport(AppKit)
internal final class DrawioFocusableTextField: NSTextField {
    weak var coordinatorRef: DrawioCommitTextField.Coordinator?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder(); if accepted { coordinatorRef?.notifyFocusChanged(true) }; return accepted
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { coordinatorRef?.fulfillPendingFocusIfNeeded(on: self) } }
}

public struct DrawioCommitTextField: NSViewRepresentable {
    @Binding public var text: String
    public var placeholder: String, font: NSFont, textColor: NSColor?, alignment: NSTextAlignment
    public var focusToken: Int, selectAllOnFocus: Bool
    public var onFocusChange: ((Bool) -> Void)?, onMoveUp: (() -> Void)?, onMoveDown: (() -> Void)?, onCancel: (() -> Void)?, onSubmit: () -> Void

    public init(
        text: Binding<String>, placeholder: String = "", font: NSFont = .systemFont(ofSize: 13.5, weight: .regular),
        textColor: NSColor? = nil, alignment: NSTextAlignment = .left, focusToken: Int = 0, selectAllOnFocus: Bool = false,
        onFocusChange: ((Bool) -> Void)? = nil, onMoveUp: (() -> Void)? = nil, onMoveDown: (() -> Void)? = nil,
        onCancel: (() -> Void)? = nil, onSubmit: @escaping () -> Void
    ) {
        self._text = text; self.placeholder = placeholder; self.font = font; self.textColor = textColor; self.alignment = alignment
        self.focusToken = focusToken; self.selectAllOnFocus = selectAllOnFocus; self.onFocusChange = onFocusChange
        self.onMoveUp = onMoveUp; self.onMoveDown = onMoveDown; self.onCancel = onCancel; self.onSubmit = onSubmit
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> NSTextField {
        let tf = DrawioFocusableTextField(frame: .zero)
        tf.delegate = context.coordinator; tf.coordinatorRef = context.coordinator
        tf.isBordered = false; tf.isBezeled = false; tf.drawsBackground = false; tf.focusRingType = .none
        tf.usesSingleLineMode = true; tf.lineBreakMode = .byClipping; tf.cell?.wraps = false; tf.cell?.isScrollable = true
        tf.placeholderString = placeholder; tf.font = font; tf.textColor = textColor ?? .labelColor; tf.alignment = alignment; tf.stringValue = text
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if focusToken > 0 { context.coordinator.pendingFocusToken = focusToken }
        return tf
    }

    public func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.placeholderString != placeholder { nsView.placeholderString = placeholder }
        if nsView.font != font { nsView.font = font }
        let targetColor = textColor ?? .labelColor; if nsView.textColor != targetColor { nsView.textColor = targetColor }
        if nsView.alignment != alignment { nsView.alignment = alignment }
        if !Self.isComposingMarkedText(in: nsView) {
            if nsView.stringValue != text { nsView.stringValue = text }
            if let ed = nsView.currentEditor() as? NSTextView, ed.string != text {
                ed.string = text; ed.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            }
        }
        if focusToken > 0 && focusToken != context.coordinator.lastHandledFocusToken {
            context.coordinator.pendingFocusToken = focusToken; context.coordinator.fulfillPendingFocusIfNeeded(on: nsView)
        }
    }

    internal static func isComposingMarkedText(in textField: NSTextField) -> Bool {
        (textField.currentEditor() as? NSTextView)?.hasMarkedText() == true
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: DrawioCommitTextField
        internal var lastHandledFocusToken: Int = 0, pendingFocusToken: Int = 0
        private var isCurrentlyFocused: Bool = false
        init(parent: DrawioCommitTextField) { self.parent = parent }

        internal func notifyFocusChanged(_ focused: Bool) {
            guard isCurrentlyFocused != focused else { return }; isCurrentlyFocused = focused; parent.onFocusChange?(focused)
        }
        internal func fulfillPendingFocusIfNeeded(on textField: NSTextField) {
            let req = pendingFocusToken
            guard req > 0, req != lastHandledFocusToken, textField.window != nil else { return }
            lastHandledFocusToken = req
            let selectAll = parent.selectAllOnFocus
            DispatchQueue.main.async { [weak self, weak textField] in
                guard let self, let textField, let win = textField.window else { return }
                Self.focusTextField(textField, in: win, selectAll: selectAll); self.notifyFocusChanged(true)
            }
        }
        internal static func focusTextField(_ textField: NSTextField, in window: NSWindow, selectAll: Bool) {
            if !(textField.currentEditor() != nil && window.firstResponder === textField.currentEditor()) { window.makeFirstResponder(textField) }
            if let ed = textField.currentEditor() as? NSTextView, !ed.hasMarkedText() {
                let end = (textField.stringValue as NSString).length
                ed.selectedRange = (selectAll && end > 0) ? NSRange(location: 0, length: end) : NSRange(location: end, length: 0)
            }
        }
        public func controlTextDidBeginEditing(_ obj: Notification) { notifyFocusChanged(true) }
        public func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField, !DrawioCommitTextField.isComposingMarkedText(in: tf) else { return }
            if parent.text != tf.stringValue { parent.text = tf.stringValue }
        }
        public func controlTextDidEndEditing(_ obj: Notification) {
            if let tf = obj.object as? NSTextField, !DrawioCommitTextField.isComposingMarkedText(in: tf), parent.text != tf.stringValue { parent.text = tf.stringValue }
            notifyFocusChanged(false)
        }
        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() { return false }
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                let isAttached = control.currentEditor() === textView
                let committed = isAttached ? textView.string : control.stringValue
                if parent.text != committed { parent.text = committed }
                parent.onSubmit()
                let post = parent.text
                if !textView.hasMarkedText() {
                    if control.stringValue != post { control.stringValue = post }
                    if isAttached && textView.string != post { textView.string = post; textView.selectedRange = NSRange(location: (post as NSString).length, length: 0) }
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)): guard let fn = parent.onCancel else { return false }; fn(); return true
            case #selector(NSResponder.moveUp(_:)): guard let fn = parent.onMoveUp else { return false }; fn(); return true
            case #selector(NSResponder.moveDown(_:)): guard let fn = parent.onMoveDown else { return false }; fn(); return true
            default: return false
            }
        }
    }
}
#endif
