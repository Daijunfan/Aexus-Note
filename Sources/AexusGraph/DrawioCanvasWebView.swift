import Foundation
import SwiftUI
import AppKit
import WebKit
import UniformTypeIdentifiers
import AexusCore

// MARK: - Bridge Event Payloads & Walkthrough Models

public struct DrawioCreatedNodeEvent: Equatable, Sendable {
    public let diagramId: UUID?
    public let pageId: String
    public let pageName: String
    public let cellId: String
    public let rawLabel: String
    public let plainTitle: String
    public let noteId: UUID
    public let clonedFromNoteId: UUID?
}

public struct DrawioRenamedNodeEvent: Equatable, Sendable {
    public let diagramId: UUID?
    public let pageId: String
    public let pageName: String
    public let cellId: String
    public let rawLabel: String
    public let plainTitle: String
    public let noteId: UUID
}

public struct DrawioOpenBoundNoteEvent: Equatable, Sendable {
    public let diagramId: UUID?
    public let pageId: String
    public let cellId: String
    public let noteId: UUID
    public let shapeLabel: String
}

public struct DrawioSnapshotEvent: Sendable {
    public let diagramId: UUID
    public let xmlContent: String
    public let svgPreview: String?
    public let nodeCount: Int
    public let edgeCount: Int
    public let pageCount: Int
    public let bindings: [DrawioNodeBinding]
    public let directedEdges: [DrawioDirectedNoteEdge]
}

public struct DrawioExportFileEvent: Sendable {
    public let diagramId: UUID?
    public let filename: String
    public let format: String
    public let mimeType: String
    public let isBase64: Bool
    public let rawDataString: String
}

public struct DrawioWalkthroughStep: Identifiable, Equatable, Sendable {
    public var id: String { "\(pageId):\(cellId)" }
    public let pageId: String
    public let pageName: String
    public let cellId: String
    public let plainTitle: String
    public let noteId: UUID?
}

public struct DrawioCanvasInsertNotePayload: Sendable {
    public let noteId: UUID
    public let title: String
    public let subtitle: String

    public init(noteId: UUID, title: String, subtitle: String = "") {
        self.noteId = noteId
        self.title = title
        self.subtitle = subtitle
    }

    var dictionaryRepresentation: [String: Any] {
        [
            "noteId": noteId.uuidString,
            "title": title,
            "subtitle": subtitle
        ]
    }
}

// MARK: - Freeform Clean Canvas Tool, Stencil, Semantic Style & Alignment Models

public enum DrawioCanvasToolMode: String, CaseIterable, Identifiable, Sendable {
    case select = "select"
    case pan = "pan"
    case connect = "connect"

    public var id: String { rawValue }
}

public enum DrawioQuickShapeKind: String, CaseIterable, Identifiable, Sendable {
    case roundedCard
    case rectangle
    case pill
    case diamond
    case circle
    case database
    case text
    case container
    case parallelogram
    case hexagon
    case cloud
    case document
    case actor
    case queue
    case callout
    case smartEdge

    public var id: String { rawValue }
}

public enum DrawioEdgeRoutingKind: String, CaseIterable, Identifiable, Sendable {
    case orthogonal = "orthogonal"
    case curved = "curved"
    case straight = "straight"

    public var id: String { rawValue }
}

public enum DrawioAlignAction: String, CaseIterable, Identifiable, Sendable {
    case left
    case center
    case right
    case top
    case middle
    case bottom
    case distributeH
    case distributeV

    public var id: String { rawValue }
}

public struct DrawioSemanticStylePreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let fillHex: String
    public let strokeHex: String
    public let fontHex: String

    public init(id: String, name: String, fillHex: String, strokeHex: String, fontHex: String) {
        self.id = id
        self.name = name
        self.fillHex = fillHex
        self.strokeHex = strokeHex
        self.fontHex = fontHex
    }

    public static let curated: [DrawioSemanticStylePreset] = [
        DrawioSemanticStylePreset(id: "paper", name: "纯白", fillHex: "#FFFFFF", strokeHex: "#CBD5E1", fontHex: "#1E293B"),
        DrawioSemanticStylePreset(id: "ocean", name: "晴蓝", fillHex: "#EFF6FF", strokeHex: "#2563EB", fontHex: "#1E3A8A"),
        DrawioSemanticStylePreset(id: "iris", name: "鸢紫", fillHex: "#F5F3FF", strokeHex: "#7C3AED", fontHex: "#4C1D95"),
        DrawioSemanticStylePreset(id: "emerald", name: "翠绿", fillHex: "#ECFDF5", strokeHex: "#059669", fontHex: "#064E3B"),
        DrawioSemanticStylePreset(id: "amber", name: "琥珀", fillHex: "#FFFBEB", strokeHex: "#D97706", fontHex: "#78350F"),
        DrawioSemanticStylePreset(id: "coral", name: "绯红", fillHex: "#FFF1F2", strokeHex: "#E11D48", fontHex: "#881337"),
        DrawioSemanticStylePreset(id: "teal", name: "青碧", fillHex: "#F0FDFA", strokeHex: "#0D9488", fontHex: "#134E4A"),
        DrawioSemanticStylePreset(id: "slate", name: "石墨", fillHex: "#F1F5F9", strokeHex: "#475569", fontHex: "#0F172A")
    ]

    public var localizedName: String {
        switch id {
        case "paper": return L10n.t("纯白", "Paper")
        case "ocean": return L10n.t("晴蓝", "Ocean")
        case "iris": return L10n.t("鸢紫", "Iris")
        case "emerald": return L10n.t("翠绿", "Emerald")
        case "amber": return L10n.t("琥珀", "Amber")
        case "coral": return L10n.t("绯红", "Coral")
        case "teal": return L10n.t("青碧", "Teal")
        case "slate": return L10n.t("石墨", "Slate")
        default: return name
        }
    }
}

public struct DrawioSelectedStyleSummary: Equatable, Sendable {
    public var fillHex: String
    public var strokeHex: String
    public var strokeWidth: Double
    public var isDashed: Bool
    public var isRounded: Bool
    public var edgeRouting: DrawioEdgeRoutingKind

    public init(
        fillHex: String = "#FFFFFF",
        strokeHex: String = "#CBD5E1",
        strokeWidth: Double = 1.6,
        isDashed: Bool = false,
        isRounded: Bool = true,
        edgeRouting: DrawioEdgeRoutingKind = .orthogonal
    ) {
        self.fillHex = fillHex
        self.strokeHex = strokeHex
        self.strokeWidth = strokeWidth
        self.isDashed = isDashed
        self.isRounded = isRounded
        self.edgeRouting = edgeRouting
    }
}

// MARK: - Leak-Free Weak WKScriptMessageHandler Proxy

private final class WeakDrawioMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: DrawioCanvasController?

    init(target: DrawioCanvasController) {
        self.target = target
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        let senderWebView = message.webView
        Task { @MainActor [weak target, weak senderWebView] in
            guard let senderWebView else { return }
            target?.handleScriptMessage(body, from: senderWebView)
        }
    }
}

// MARK: - Custom AppKit WKWebView Subclass (Menu Shortcut, IME Isolation & Finder/Aexus Drag-Drop)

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
        let mergedTypes = Array(Set(registeredDraggedTypes + [.fileURL, .string]))
        registerForDraggedTypes(mergedTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        let mergedTypes = Array(Set(registeredDraggedTypes + [.fileURL, .string]))
        registerForDraggedTypes(mergedTypes)
    }

    deinit {
        windowResponderObservation?.invalidate()
        for obs in windowKeyObservers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        installWindowFocusObservers()
    }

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

    @MainActor
    fileprivate func tearDownWindowFocusObservers() {
        windowResponderObservation?.invalidate()
        windowResponderObservation = nil
        for obs in windowKeyObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        windowKeyObservers.removeAll()
    }

    @MainActor
    fileprivate func installWindowFocusObservers() {
        tearDownWindowFocusObservers()
        windowDidResignKey = false

        guard let win = self.window else {
            canvasController?.setCanvasFirstResponder(false)
            return
        }

        windowResponderObservation = win.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.refreshCanvasFirstResponderState()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.refreshCanvasFirstResponderState()
                }
            }
        }

        let center = NotificationCenter.default
        windowKeyObservers.append(
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] notification in
                let notifiedObj = notification.object as? NSWindow
                let applyOnMain: @MainActor () -> Void = { [weak self] in
                    guard let self, let myWindow = self.window else { return }
                    if notifiedObj === myWindow {
                        self.windowDidResignKey = false
                    } else if notifiedObj != nil {
                        self.windowDidResignKey = true
                    }
                    self.refreshCanvasFirstResponderState()
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated(applyOnMain)
                } else {
                    Task { @MainActor in applyOnMain() }
                }
            }
        )
        windowKeyObservers.append(
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] notification in
                let notifiedObj = notification.object as? NSWindow
                let applyOnMain: @MainActor () -> Void = { [weak self] in
                    guard let self, let myWindow = self.window else { return }
                    if notifiedObj === myWindow {
                        self.windowDidResignKey = true
                    }
                    self.refreshCanvasFirstResponderState()
                }
                if Thread.isMainThread {
                    MainActor.assumeIsolated(applyOnMain)
                } else {
                    Task { @MainActor in applyOnMain() }
                }
            }
        )
        refreshCanvasFirstResponderState()
    }

    @MainActor
    fileprivate func refreshCanvasFirstResponderState() {
        guard let win = self.window else {
            canvasController?.setCanvasFirstResponder(false)
            return
        }
        let isRelevantWindow: Bool
        if win.isKeyWindow || NSApp.keyWindow === win {
            windowDidResignKey = false
            isRelevantWindow = true
        } else if NSApp.keyWindow != nil || windowDidResignKey {
            isRelevantWindow = false
        } else {
            // Offscreen unit-test window where NSApp.keyWindow is nil and this window has not resigned key
            isRelevantWindow = true
        }
        canvasController?.setCanvasFirstResponder(isRelevantWindow && hasResponderFocus)
    }

    /// Returns `true` if the active `firstResponder` in the key window is currently composing CJK IME marked text.
    @MainActor
    public static var isResponderComposingMarkedText: Bool {
        (NSApp.keyWindow?.firstResponder as? any NSTextInputClient)?.hasMarkedText() == true
    }

    @MainActor
    public var isComposingMarkedText: Bool {
        (self.window?.firstResponder as? any NSTextInputClient)?.hasMarkedText() == true
    }

    /// Returns the active `DrawioCanvasController` if and only if the key window's `firstResponder`
    /// currently resides inside an active, visible `AexusDrawioWKWebView`.
    @MainActor
    public static var focusedController: DrawioCanvasController? {
        guard let window = NSApp.keyWindow,
              let responder = window.firstResponder as? NSView else {
            return nil
        }
        var cur: NSView? = responder
        while let view = cur {
            if let drawioWeb = view as? AexusDrawioWKWebView {
                guard drawioWeb.isCanvasActive && !drawioWeb.isHiddenOrHasHiddenAncestor else {
                    return nil
                }
                return drawioWeb.canvasController
            }
            cur = view.superview
        }
        return nil
    }

    @MainActor
    public var hasResponderFocus: Bool {
        guard isCanvasActive && !isHiddenOrHasHiddenAncestor,
              let window = self.window,
              let responder = window.firstResponder as? NSView else {
            return false
        }
        return responder === self || responder.isDescendant(of: self)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard hasResponderFocus, !isComposingMarkedText else {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let inHtmlInput = canvasController?.isHtmlTextInputFocused == true

        // Keep unmodified Backspace / Forward-Delete strictly inside WebKit so outer SwiftUI commands never steal it
        if flags.isEmpty && (event.keyCode == 51 || event.keyCode == 117) {
            self.window?.firstResponder?.keyDown(with: event)
            return true
        }

        // Route Command shortcuts directly to WebKit / Draw.io before SwiftUI menu bar swallows them
        if flags == [.command] {
            switch key {
            case "c":
                NSApp.sendAction(#selector(NSText.copy(_:)), to: self, from: nil)
                return true
            case "x":
                NSApp.sendAction(#selector(NSText.cut(_:)), to: self, from: nil)
                return true
            case "v":
                NSApp.sendAction(#selector(NSText.paste(_:)), to: self, from: nil)
                return true
            case "a":
                canvasController?.performCommand("selectAll")
                return true
            case "z":
                canvasController?.performCommand("undo")
                return true
            case "y":
                canvasController?.performCommand("redo")
                return true
            case "s":
                canvasController?.flushSnapshotNow()
                canvasController?.onManualSaveFeedback?()
                return true
            case "f":
                canvasController?.performCommand("find")
                return true
            case "b":
                canvasController?.performCommand("bold")
                return true
            case "i":
                canvasController?.performCommand("italic")
                return true
            case "u":
                canvasController?.performCommand("underline")
                return true
            case "d":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("duplicate")
                return true
            case "g":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("group")
                return true
            case "e":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("editStyle")
                return true
            case "k":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("editLink")
                return true
            case "=", "+":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("zoomIn")
                return true
            case "-":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("zoomOut")
                return true
            case "0":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("resetZoom")
                return true
            default:
                // ⌘⌫ inside Draw.io deletes to line start in text inputs or deletes selected shapes on canvas
                if event.keyCode == 51 || event.keyCode == 117 {
                    canvasController?.performCommand("deleteOrDeleteLine")
                    return true
                }
            }
        } else if flags == [.command, .shift] {
            switch key {
            case "+", "=":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("zoomIn")
                return true
            case "z":
                canvasController?.performCommand("redo")
                return true
            case "v":
                if !NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: self, from: nil) {
                    _ = NSApp.sendAction(#selector(NSText.paste(_:)), to: self, from: nil)
                }
                return true
            case "b":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("toBack")
                return true
            case "f":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("toFront")
                return true
            case "u", "g":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("ungroup")
                return true
            case "h":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("fitWindow")
                return true
            case "l":
                guard !inHtmlInput else { return super.performKeyEquivalent(with: event) }
                canvasController?.performCommand("layers")
                return true
            default:
                break
            }
        }

        return super.performKeyEquivalent(with: event)
    }

    // MARK: - Native AppKit Drag-and-Drop Interception (Aexus Note/Folder Tokens + Finder .drawio/.dio/.xml Files)

    private static let supportedDrawioExtensions: Set<String> = ["drawio", "dio", "xml"]

    private static func extractAexusDragToken(from pasteboard: NSPasteboard) -> String? {
        guard let raw = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("aexus-note:") ||
           raw.hasPrefix("note:") ||
           raw.hasPrefix("aexus-folder:") ||
           raw.hasPrefix("folder:") {
            return raw
        }
        return nil
    }

    private static func extractDrawioFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        guard let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return urls.filter { url in
            Self.supportedDrawioExtensions.contains(url.pathExtension.lowercased())
        }
    }

    private func topLeftViewPoint(from sender: any NSDraggingInfo) -> CGPoint {
        let local = convert(sender.draggingLocation, from: nil)
        let topY = isFlipped ? local.y : (bounds.height - local.y)
        return CGPoint(x: max(0, local.x), y: max(0, topY))
    }

    public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let pb = sender.draggingPasteboard
        if Self.extractAexusDragToken(from: pb) != nil || !Self.extractDrawioFileURLs(from: pb).isEmpty {
            onDropTargetChanged?(true)
            return .copy
        }
        return super.draggingEntered(sender)
    }

    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let pb = sender.draggingPasteboard
        if Self.extractAexusDragToken(from: pb) != nil || !Self.extractDrawioFileURLs(from: pb).isEmpty {
            onDropTargetChanged?(true)
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    public override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDropTargetChanged?(false)
        super.draggingExited(sender)
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDropTargetChanged?(false)
        let pb = sender.draggingPasteboard
        if let token = Self.extractAexusDragToken(from: pb),
           let handler = onDropIdentifierString {
            let pt = topLeftViewPoint(from: sender)
            if handler(token, pt) {
                return true
            }
        }
        let fileURLs = Self.extractDrawioFileURLs(from: pb)
        if !fileURLs.isEmpty {
            let fileHandler = onDropDrawioFileURLs ?? canvasController?.onDropDrawioFileURLs
            if let fileHandler, fileHandler(fileURLs) {
                return true
            }
        }
        return super.performDragOperation(sender)
    }
}

// MARK: - Offscreen Vector PDF Renderer Helper

@MainActor
private final class OffscreenVectorPDFExportJob: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private let pageWidth: CGFloat
    private let pageHeight: CGFloat
    private let onComplete: (Data?) -> Void

    init(
        schemeHandler: DrawioSchemeHandler,
        svgMarkup: String,
        width: CGFloat,
        height: CGFloat,
        onComplete: @escaping (Data?) -> Void
    ) {
        self.pageWidth = max(240, ceil(width))
        self.pageHeight = max(180, ceil(height))
        self.onComplete = onComplete

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(schemeHandler, forURLScheme: DrawioSchemeHandler.scheme)
        self.webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: self.pageWidth, height: self.pageHeight),
            configuration: config
        )
        super.init()
        self.webView.navigationDelegate = self

        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8"/>
        <style>
          @page { margin: 0; size: \(Int(self.pageWidth))px \(Int(self.pageHeight))px; }
          html, body { margin: 0; padding: 0; width: \(Int(self.pageWidth))px; height: \(Int(self.pageHeight))px; background: #FFFFFF; overflow: hidden; }
          svg { display: block; width: \(Int(self.pageWidth))px; height: \(Int(self.pageHeight))px; }
        </style>
        </head>
        <body>\(svgMarkup)</body>
        </html>
        """
        let baseURL = URL(string: "\(DrawioSchemeHandler.scheme)://\(DrawioSchemeHandler.host)/")
        self.webView.loadHTMLString(html, baseURL: baseURL)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let pdfConfig = WKPDFConfiguration()
        pdfConfig.rect = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        webView.createPDF(configuration: pdfConfig) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success(let data):
                    self.onComplete(data)
                case .failure:
                    self.onComplete(nil)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        onComplete(nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        onComplete(nil)
    }
}

// MARK: - Observable Draw.io Canvas Controller

@MainActor
public final class DrawioCanvasController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    public static let messageHandlerName = "aexusDrawio"

    // Published live canvas, multi-page & selection state
    @Published public private(set) var isEngineReady: Bool = false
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
    @Published public var isHeatmapEnabled: Bool = false {
        didSet {
            if oldValue != isHeatmapEnabled {
                pushPreferences(heatmapMode: isHeatmapEnabled)
            }
        }
    }

    // 120Hz Topological Walkthrough State
    @Published public private(set) var isWalkthroughActive: Bool = false
    @Published public private(set) var walkthroughSteps: [DrawioWalkthroughStep] = []
    @Published public private(set) var walkthroughIndex: Int = 0

    // Callbacks wired to DrawioStudioStore / AppState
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
        let diagram: DrawioDiagram
        let darkMode: Bool
        let spotlight: DrawioSpotlightTarget?
        let autoBindImportedVertices: Bool
        let focusCellId: String?
        let haloDurationMs: Int
    }
    private struct PendingCanvasInsert {
        let notes: [DrawioCanvasInsertNotePayload]
        let edges: [DrawioDirectedNoteEdge]
        let dropPoint: CGPoint?
    }
    private var pendingLoad: PendingDiagramLoad?
    private var lastLoadedRequest: PendingDiagramLoad?
    private var pendingMetadataOverlays: [DrawioNoteOverlayMetadata]?
    private var pendingCanvasInserts: [PendingCanvasInsert] = []
    private var pendingFocusOnActivate: (cellId: String, pageId: String?, haloDurationMs: Int)?
    private var scheduledViewportRefitTask: Task<Void, Never>?
    private var cachedStudioPreferences: DrawioStudioPreferences?
    private var lastPushedDarkMode: Bool?
    private var currentLoadedLanguageCode: String?
    private var snapshotLifecycleID = UUID()
    private var snapshotMutationDispatchGeneration: UInt64 = 0
    private var detachedSnapshotIsPersisted = false
    private var currentSnapshotReceiptID: UUID?
    private var currentSnapshotDiagramID: UUID?
    private var persistedSnapshotReceiptID: UUID?

    /// Opaque identity of the current native/bridge canvas lifetime.
    public var snapshotLifecycleIdentifier: UUID { snapshotLifecycleID }

    /// Retires captures and detached receipts belonging to the previous backing store.
    public func invalidateSnapshotCapturesAfterStoreReplacement() {
        snapshotLifecycleID = UUID()
        detachedSnapshotIsPersisted = false
    }

    /// Tracks native bridge dispatches that may change the snapshot before capture returns.
    @discardableResult
    fileprivate func recordSnapshotMutationDispatch() -> UInt64 {
        snapshotMutationDispatchGeneration &+= 1
        return snapshotMutationDispatchGeneration
    }

    fileprivate func hasSnapshotMutationDispatchGeneration(_ generation: UInt64) -> Bool {
        snapshotMutationDispatchGeneration == generation
    }

    /// Called synchronously by the snapshot consumer only after repository persistence succeeds.
    public func acknowledgeSnapshotPersistence(diagramId: UUID) {
        guard currentSnapshotDiagramID == diagramId else { return }
        persistedSnapshotReceiptID = currentSnapshotReceiptID
    }

    public override init() {
        super.init()
        languageObserver = NotificationCenter.default.addObserver(
            forName: .aexusLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let code = L10n.isEnglish ? "en" : "zh"
                self.setLanguage(code)
            }
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    fileprivate func setCanvasFirstResponder(_ focused: Bool) {
        if isCanvasFirstResponder != focused {
            isCanvasFirstResponder = focused
        }
    }

    fileprivate func isCurrentWebView(_ view: WKWebView) -> Bool {
        self.webView === view
    }

    private func resetSelectionState() {
        if selectionCount != 0 { selectionCount = 0 }
        if selectedCellId != nil { selectedCellId = nil }
        if selectedNoteId != nil { selectedNoteId = nil }
        if hasSelectedLiveBoundNote { hasSelectedLiveBoundNote = false }
        if !selectedCellTitle.isEmpty { selectedCellTitle = "" }
        if isSelectedVertex { isSelectedVertex = false }
        if isSelectedEdge { isSelectedEdge = false }
    }

    fileprivate func attachWebView(_ view: AexusDrawioWKWebView, initialDark: Bool) {
        snapshotLifecycleID = UUID()
        detachedSnapshotIsPersisted = false
        if let previous = self.webView, previous !== view {
            detachWebView(previous)
        }
        self.isEngineReady = false
        self.isHtmlTextInputFocused = false
        self.lastPushedDarkMode = nil
        self.resetSelectionState()
        self.webView = view
        view.canvasController = self
        view.navigationDelegate = self
        view.uiDelegate = self
        view.installWindowFocusObservers()
        if pendingLoad == nil, let last = lastLoadedRequest {
            pendingLoad = PendingDiagramLoad(
                diagram: last.diagram,
                darkMode: initialDark,
                spotlight: nil,
                autoBindImportedVertices: false,
                focusCellId: nil,
                haloDurationMs: 820
            )
        }
        let langCode = L10n.isEnglish ? "en" : "zh"
        currentLoadedLanguageCode = langCode
        let entryURL = DrawioSchemeHandler.makeEntryURL(isDark: initialDark, languageCode: langCode)
        view.load(URLRequest(url: entryURL))
    }

    fileprivate func detachWebView(_ view: AexusDrawioWKWebView, snapshotPersisted: Bool = false) {
        view.tearDownWindowFocusObservers()
        let wasCurrent = self.webView === view
        if wasCurrent {
            scheduledViewportRefitTask?.cancel()
            scheduledViewportRefitTask = nil
            snapshotLifecycleID = UUID()
            detachedSnapshotIsPersisted = snapshotPersisted
            self.isEngineReady = false
            self.isCanvasFirstResponder = false
            self.isHtmlTextInputFocused = false
            self.lastPushedDarkMode = nil
            self.currentLoadedLanguageCode = nil
            self.resetSelectionState()
            self.webView = nil
        }
        view.canvasController = nil
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: Self.messageHandlerName)
        if wasCurrent {
            onCanvasActivityChanged?(false)
        }
    }

    fileprivate func makeSchemeHandler() -> DrawioSchemeHandler {
        schemeHandler
    }

    // MARK: - WKNavigationDelegate (Auto-Recovery on WebContent Process Termination)

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let drawioWeb = webView as? AexusDrawioWKWebView, drawioWeb === self.webView else { return }
        snapshotLifecycleID = UUID()
        detachedSnapshotIsPersisted = false
        isEngineReady = false
        isHtmlTextInputFocused = false
        let dark = lastPushedDarkMode ?? lastLoadedRequest?.darkMode ?? false
        if pendingLoad == nil, let last = lastLoadedRequest {
            pendingLoad = PendingDiagramLoad(
                diagram: last.diagram,
                darkMode: dark,
                spotlight: nil,
                autoBindImportedVertices: false,
                focusCellId: nil,
                haloDurationMs: 820
            )
        }
        let langCode = L10n.isEnglish ? "en" : "zh"
        currentLoadedLanguageCode = langCode
        let entryURL = DrawioSchemeHandler.makeEntryURL(isDark: dark, languageCode: langCode)
        drawioWeb.load(URLRequest(url: entryURL))
    }

    // MARK: - Native -> JS Bridge Calls (Safe `callAsyncJavaScript` Parameter Passing)

    public func loadDiagram(
        _ diagram: DrawioDiagram,
        darkMode: Bool,
        spotlight: DrawioSpotlightTarget? = nil,
        autoBindImportedVertices: Bool = false,
        focusCellId: String? = nil,
        haloDurationMs: Int = 820
    ) {
        snapshotLifecycleID = UUID()
        detachedSnapshotIsPersisted = false
        activeDiagramId = diagram.id
        liveCanvasHasNodes = (diagram.nodeCount > 0 || diagram.edgeCount > 0)
        isHtmlTextInputFocused = false
        let loadSpec = PendingDiagramLoad(
            diagram: diagram,
            darkMode: darkMode,
            spotlight: spotlight,
            autoBindImportedVertices: autoBindImportedVertices,
            focusCellId: focusCellId,
            haloDurationMs: haloDurationMs
        )
        lastLoadedRequest = loadSpec
        guard isEngineReady, let webView else {
            pendingLoad = loadSpec
            return
        }

        let langCode = L10n.isEnglish ? "en" : "zh"
        currentLoadedLanguageCode = langCode
        var options: [String: Any] = [
            "title": diagram.title,
            "language": langCode,
            "autoBindNewNodes": diagram.autoBindNewNodes,
            "heatmapMode": isHeatmapEnabled,
            "darkMode": darkMode,
            "autoBindImportedVertices": autoBindImportedVertices,
            "chromeStyle": resolvedChromeStyleToken(from: cachedStudioPreferences?.chromeStyle)
        ]
        if let prefs = cachedStudioPreferences {
            options["showGrid"] = prefs.showGrid
            options["gridSize"] = prefs.gridSize
        } else {
            options["showGrid"] = showCanvasGrid
        }
        if let cachedMeta = pendingMetadataOverlays {
            options["metadataOverlays"] = Self.serializeOverlayMetadata(cachedMeta)
        }
        lastPushedDarkMode = darkMode
        if let focusCellId, !focusCellId.isEmpty {
            if let pageId = spotlight?.pageId { options["targetPageId"] = pageId }
            options["focusAndSelectCellId"] = focusCellId
            options["haloDurationMs"] = haloDurationMs
        } else if let spotlight, spotlight.diagramId == diagram.id {
            if let pageId = spotlight.pageId { options["targetPageId"] = pageId }
            if let cellId = spotlight.cellId { options["spotlightCellId"] = cellId }
            if let noteId = spotlight.noteId { options["spotlightNoteId"] = noteId.uuidString }
        }

        let targetWebView = webView
        recordSnapshotMutationDispatch()
        webView.callAsyncJavaScript(
            "return window.AexusDrawioBridge ? window.AexusDrawioBridge.loadDiagram(diagramId, xmlContent, options) : false;",
            arguments: [
                "diagramId": diagram.id.uuidString,
                "xmlContent": diagram.xmlContent,
                "options": options
            ],
            in: nil,
            in: .page
        ) { [weak self, weak targetWebView] result in
            Task { @MainActor [weak self, weak targetWebView] in
                guard let self, let targetWebView, targetWebView === self.webView else { return }
                let succeeded: Bool
                if case .success(let val) = result, let ok = val as? Bool, ok {
                    succeeded = true
                } else {
                    succeeded = false
                }
                if !succeeded {
                    if self.pendingLoad == nil && self.activeDiagramId == loadSpec.diagram.id {
                        self.pendingLoad = loadSpec
                    }
                    self.isEngineReady = false
                }
            }
        }
    }

    /// Gently re-fits and centers the canvas after split-pane or inline-DSL layout transitions settle.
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
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.setLanguage(langCode) : null;",
            arguments: ["langCode": normalized]
        )
    }

    public func editSelectedCellLabel(cellId: String? = nil) {
        guard isEngineReady, let webView else { return }
        if let window = webView.window, window.firstResponder !== webView {
            window.makeFirstResponder(webView)
        }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.editCellLabel(cellId) : false;",
            arguments: ["cellId": cellId ?? NSNull()]
        )
    }

    public func focusAndSelectCell(cellId: String, pageId: String? = nil, haloDurationMs: Int = 820) {
        guard !cellId.isEmpty else { return }
        guard isEngineReady, let webView else {
            if let pending = pendingLoad {
                pendingLoad = PendingDiagramLoad(
                    diagram: pending.diagram,
                    darkMode: pending.darkMode,
                    spotlight: pageId.map { DrawioSpotlightTarget(diagramId: pending.diagram.id, pageId: $0, cellId: cellId) } ?? pending.spotlight,
                    autoBindImportedVertices: pending.autoBindImportedVertices,
                    focusCellId: cellId,
                    haloDurationMs: haloDurationMs
                )
            } else {
                pendingFocusOnActivate = (cellId: cellId, pageId: pageId, haloDurationMs: haloDurationMs)
            }
            return
        }
        if !webView.isCanvasActive || webView.isHidden {
            pendingFocusOnActivate = (cellId: cellId, pageId: pageId, haloDurationMs: haloDurationMs)
            return
        }
        pendingFocusOnActivate = nil
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.focusAndSelectCell(pageId, cellId, haloDurationMs) : false;",
            arguments: [
                "pageId": pageId ?? NSNull(),
                "cellId": cellId,
                "haloDurationMs": haloDurationMs
            ]
        )
    }

    fileprivate func consumePendingFocusOnActivate() {
        guard let pending = pendingFocusOnActivate else { return }
        pendingFocusOnActivate = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.focusAndSelectCell(
                cellId: pending.cellId,
                pageId: pending.pageId,
                haloDurationMs: pending.haloDurationMs
            )
        }
    }

    public func pushStudioPreferences(_ prefs: DrawioStudioPreferences) {
        cachedStudioPreferences = prefs
        let nextLang: String
        switch prefs.canvasLanguage {
        case .system:
            nextLang = L10n.isEnglish ? "en" : "zh"
        case .zh:
            nextLang = "zh"
        case .en:
            nextLang = "en"
        }
        if currentLoadedLanguageCode != nextLang {
            setLanguage(nextLang)
        }

        pushPreferences(
            chromeStyle: prefs.chromeStyle,
            showGrid: prefs.showGrid,
            gridSize: prefs.gridSize
        )
    }

    public func pushPreferences(
        autoBindNewNodes: Bool? = nil,
        heatmapMode: Bool? = nil,
        darkMode: Bool? = nil,
        chromeStyle: DrawioEditorChromeStyle? = nil,
        showGrid: Bool? = nil,
        gridSize: Int? = nil
    ) {
        guard isEngineReady, let webView else { return }
        var prefs: [String: Any] = [:]
        if let autoBindNewNodes { prefs["autoBindNewNodes"] = autoBindNewNodes }
        if let heatmapMode { prefs["heatmapMode"] = heatmapMode }
        if let darkMode, darkMode != lastPushedDarkMode {
            prefs["darkMode"] = darkMode
            lastPushedDarkMode = darkMode
        }
        if let chromeStyle {
            prefs["chromeStyle"] = resolvedChromeStyleToken(from: chromeStyle)
        }
        if let showGrid {
            showCanvasGrid = showGrid
            prefs["showGrid"] = showGrid
        }
        if let gridSize { prefs["gridSize"] = gridSize }
        guard !prefs.isEmpty else { return }
        callBridge(
            on: webView,
            body: "if (window.AexusDrawioBridge) { window.AexusDrawioBridge.setDiagramPreferences(prefs); }",
            arguments: ["prefs": prefs]
        )
    }

    // MARK: - Multi-Page CRUD & Offline Retina PNG Export

    public func selectPage(id: String) {
        guard isEngineReady, let webView, !id.isEmpty else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.selectPageById(pageId) : false;",
            arguments: ["pageId": id]
        )
    }

    public func createNewPage(name: String? = nil) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.insertNewPage(name) : null;",
            arguments: ["name": name ?? NSNull()]
        )
    }

    public func duplicateCurrentPage() {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.duplicateCurrentPage() : null;",
            arguments: [:]
        )
    }

    public func renamePage(id: String? = nil, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEngineReady, let webView, !trimmed.isEmpty else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.renamePageById(pageId, newName) : false;",
            arguments: [
                "pageId": id ?? currentPageId,
                "newName": trimmed
            ]
        )
    }

    public func deletePage(id: String? = nil) {
        guard isEngineReady, let webView, pages.count > 1 else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.removePageById(pageId) : false;",
            arguments: [
                "pageId": id ?? currentPageId
            ]
        )
    }

    public func exportRetinaPNG(scale: Int = 2, transparent: Bool = false) {
        guard isEngineReady, let webView else { return }
        let clampedScale = max(1, min(4, scale))
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.exportRasterPng(scale, transparent) : false;",
            arguments: [
                "scale": clampedScale,
                "transparent": transparent
            ]
        )
    }

    private static func serializeOverlayMetadata(_ metadata: [DrawioNoteOverlayMetadata]) -> [[String: Any]] {
        metadata.map { item in
            [
                "noteId": item.noteId.uuidString,
                "title": item.title,
                "snippet": item.snippet,
                "folderName": item.folderName,
                "folderColorHex": item.folderColorHex,
                "tags": item.tags,
                "wordCount": item.wordCount,
                "checklistDone": item.checklistDone,
                "checklistTotal": item.checklistTotal,
                "hasMath": item.hasMath,
                "hasTables": item.hasTables,
                "hasAttachments": item.hasAttachments,
                "isPinned": item.isPinned,
                "isLocked": item.isLocked,
                "isRedacted": item.isRedacted,
                "isDeleted": item.isDeleted
            ]
        }
    }

    public func syncNoteMetadataOverlays(_ metadata: [DrawioNoteOverlayMetadata]) {
        pendingMetadataOverlays = metadata
        guard isEngineReady, let webView else { return }
        let serialized = Self.serializeOverlayMetadata(metadata)
        callBridge(
            on: webView,
            body: "if (window.AexusDrawioBridge) { window.AexusDrawioBridge.syncNoteMetadataOverlays(items, heatmap); }",
            arguments: [
                "items": serialized,
                "heatmap": isHeatmapEnabled
            ]
        )
    }

    public func updateNoteTitleFromNative(noteId: UUID, newTitle: String) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.updateNoteTitleFromNative(noteId, newTitle) : false;",
            arguments: [
                "noteId": noteId.uuidString,
                "newTitle": newTitle
            ]
        )
    }

    public func unbindNotesFromAllPages(_ noteIds: [UUID]) {
        guard !noteIds.isEmpty else { return }
        let upperIds = Set(noteIds.map { $0.uuidString.uppercased() })
        if let pending = pendingLoad {
            var diag = pending.diagram
            diag.xmlContent = DrawioRepository.stripNoteBindingsFromXML(diag.xmlContent, matchingNoteIds: upperIds)
            pendingLoad = PendingDiagramLoad(
                diagram: diag,
                darkMode: pending.darkMode,
                spotlight: pending.spotlight,
                autoBindImportedVertices: pending.autoBindImportedVertices,
                focusCellId: pending.focusCellId,
                haloDurationMs: pending.haloDurationMs
            )
        }
        if let last = lastLoadedRequest {
            var diag = last.diagram
            diag.xmlContent = DrawioRepository.stripNoteBindingsFromXML(diag.xmlContent, matchingNoteIds: upperIds)
            lastLoadedRequest = PendingDiagramLoad(
                diagram: diag,
                darkMode: last.darkMode,
                spotlight: last.spotlight,
                autoBindImportedVertices: last.autoBindImportedVertices,
                focusCellId: last.focusCellId,
                haloDurationMs: last.haloDurationMs
            )
        }
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.unbindNotesFromAllPages(ids) : 0;",
            arguments: [
                "ids": noteIds.map(\.uuidString)
            ]
        )
    }

    public func redactLockedNotesAcrossAllPages(_ noteIds: [UUID]) {
        guard !noteIds.isEmpty else { return }
        let upperIds = Set(noteIds.map { $0.uuidString.uppercased() })
        if let pending = pendingLoad {
            var diag = pending.diagram
            diag.xmlContent = DrawioRepository.redactProjectedSpecFromXML(diag.xmlContent, matchingNoteIds: upperIds)
            pendingLoad = PendingDiagramLoad(
                diagram: diag,
                darkMode: pending.darkMode,
                spotlight: pending.spotlight,
                autoBindImportedVertices: pending.autoBindImportedVertices,
                focusCellId: pending.focusCellId,
                haloDurationMs: pending.haloDurationMs
            )
        }
        if let last = lastLoadedRequest {
            var diag = last.diagram
            diag.xmlContent = DrawioRepository.redactProjectedSpecFromXML(diag.xmlContent, matchingNoteIds: upperIds)
            lastLoadedRequest = PendingDiagramLoad(
                diagram: diag,
                darkMode: last.darkMode,
                spotlight: last.spotlight,
                autoBindImportedVertices: last.autoBindImportedVertices,
                focusCellId: last.focusCellId,
                haloDurationMs: last.haloDurationMs
            )
        }
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.redactLockedNotesAcrossAllPages(ids) : 0;",
            arguments: [
                "ids": noteIds.map(\.uuidString)
            ]
        )
    }

    public func autoBindAllUnboundVertices() {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.autoBindAllUnboundPrimaryVertices() : 0;",
            arguments: [:]
        )
    }

    public func insertNotesOnCanvas(
        notes: [DrawioCanvasInsertNotePayload],
        edges: [DrawioDirectedNoteEdge] = [],
        dropPoint: CGPoint? = nil
    ) {
        guard !notes.isEmpty else { return }
        guard isEngineReady, let webView else {
            pendingCanvasInserts.append(PendingCanvasInsert(notes: notes, edges: edges, dropPoint: dropPoint))
            return
        }
        let notesArr = notes.map(\.dictionaryRepresentation)
        let edgesArr: [[String: Any]] = edges.map {
            [
                "sourceNoteId": $0.sourceNoteId.uuidString,
                "targetNoteId": $0.targetNoteId.uuidString,
                "label": $0.label
            ]
        }
        var args: [String: Any] = [
            "notesList": notesArr,
            "edgesList": edgesArr
        ]
        if let dropPoint {
            args["dropPoint"] = ["x": Double(dropPoint.x), "y": Double(dropPoint.y)]
        } else {
            args["dropPoint"] = NSNull()
        }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.insertNotesOnCanvas(notesList, edgesList, dropPoint) : 0;",
            arguments: args
        )
    }

    public func createAndBindNoteForSelectedOrSpecificCell(cellId: String? = nil) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.createAndBindNoteForCell(cellId) : null;",
            arguments: ["cellId": cellId ?? NSNull()]
        )
    }

    public func bindCellToExistingNote(cellId: String?, noteId: UUID, noteTitle: String) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.bindCellToExistingNote(cellId, noteId, noteTitle) : false;",
            arguments: [
                "cellId": cellId ?? NSNull(),
                "noteId": noteId.uuidString,
                "noteTitle": noteTitle
            ]
        )
    }

    public func unbindCell(cellId: String? = nil) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.unbindCell(cellId) : false;",
            arguments: ["cellId": cellId ?? NSNull()]
        )
    }

    public func projectNoteSpecOntoCell(
        cellId: String?,
        noteId: UUID,
        title: String,
        specSubtitle: String,
        latexFormula: String?
    ) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.projectNoteSpecOntoCell(cellId, noteId, title, specSubtitle, latexFormula) : false;",
            arguments: [
                "cellId": cellId ?? NSNull(),
                "noteId": noteId.uuidString,
                "title": title,
                "specSubtitle": specSubtitle,
                "latexFormula": latexFormula ?? NSNull()
            ]
        )
    }

    public func expandDownstreamChildren(
        parentCellId: String,
        children: [(title: String, noteId: UUID?)]
    ) {
        guard isEngineReady, let webView, !children.isEmpty else { return }
        let specs: [[String: Any]] = children.map { item in
            var dict: [String: Any] = ["title": item.title]
            if let nid = item.noteId {
                dict["noteId"] = nid.uuidString
            }
            return dict
        }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.expandDownstreamChildren(parentCellId, childSpecs) : 0;",
            arguments: [
                "parentCellId": parentCellId,
                "childSpecs": specs
            ]
        )
    }

    public func spotlight(pageId: String? = nil, cellId: String? = nil, noteId: UUID? = nil, preferReadableZoom: Bool = false) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.spotlightTarget(pageId, cellId, noteId, preferReadableZoom) : false;",
            arguments: [
                "pageId": pageId ?? NSNull(),
                "cellId": cellId ?? NSNull(),
                "noteId": noteId?.uuidString ?? NSNull(),
                "preferReadableZoom": preferReadableZoom
            ]
        )
    }

    public func runAutoLayout(direction: DrawioFlowDirection) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.runAutoLayout(dir) : false;",
            arguments: ["dir": direction.rawValue]
        )
    }

    private func resolvedChromeStyleToken(from style: DrawioEditorChromeStyle?) -> String {
        if isFreeformCleanMode {
            if style == .classicFull {
                return DrawioEditorChromeStyle.classicFull.rawValue
            }
            return "freeformClean"
        }
        return (style ?? .compactClean).rawValue
    }

    // MARK: - Freeform Clean Dock, Stencil, Style & Alignment Commands

    public func setToolMode(_ mode: DrawioCanvasToolMode) {
        activeToolMode = mode
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.setToolMode(mode) : false;",
            arguments: ["mode": mode.rawValue]
        )
    }

    public func insertQuickShape(_ kind: DrawioQuickShapeKind, customTitle: String? = nil) {
        guard isEngineReady, let webView else { return }
        if kind != .smartEdge && !liveCanvasHasNodes {
            liveCanvasHasNodes = true
        }
        var opts: [String: Any] = [:]
        if let customTitle, !customTitle.isEmpty {
            opts["title"] = customTitle
        }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.insertQuickShape(shapeKind, options) : null;",
            arguments: [
                "shapeKind": kind.rawValue,
                "options": opts
            ]
        )
    }

    public func applySemanticStylePreset(_ preset: DrawioSemanticStylePreset) {
        guard isEngineReady, let webView else { return }
        let dict: [String: Any] = [
            "fillColor": preset.fillHex,
            "strokeColor": preset.strokeHex,
            "fontColor": preset.fontHex
        ]
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.applyStylePreset(preset) : false;",
            arguments: ["preset": dict]
        )
    }

    public func updateSelectedStyle(
        strokeWidth: Double? = nil,
        isDashed: Bool? = nil,
        isRounded: Bool? = nil,
        edgeRouting: DrawioEdgeRoutingKind? = nil
    ) {
        guard isEngineReady, let webView else { return }
        var patch: [String: Any] = [:]
        if let strokeWidth { patch["strokeWidth"] = strokeWidth }
        if let isDashed { patch["isDashed"] = isDashed }
        if let isRounded { patch["isRounded"] = isRounded }
        if let edgeRouting { patch["edgeRouting"] = edgeRouting.rawValue }
        guard !patch.isEmpty else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.updateSelectionStyle(patch) : false;",
            arguments: ["patch": patch]
        )
    }

    public func alignOrDistribute(_ action: DrawioAlignAction) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.alignOrDistributeSelection(action) : false;",
            arguments: ["action": action.rawValue]
        )
    }

    public func setZoomScale(_ scale: Double) {
        let clamped = max(0.2, min(4.0, scale))
        zoomPercent = Int((clamped * 100.0).rounded())
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.setZoomScale(scale) : false;",
            arguments: ["scale": clamped]
        )
    }

    public func setAdvancedShapeDrawerVisible(_ visible: Bool) {
        isAdvancedShapeDrawerVisible = visible
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.setAdvancedShapesDrawerVisible(visible) : false;",
            arguments: ["visible": visible]
        )
    }

    public func toggleAdvancedShapeDrawer() {
        setAdvancedShapeDrawerVisible(!isAdvancedShapeDrawerVisible)
    }

    public func toggleCanvasGrid() {
        let next = !showCanvasGrid
        showCanvasGrid = next
        pushPreferences(showGrid: next)
    }

    public func performCommand(_ command: String) {
        guard isEngineReady, let webView else { return }
        callBridge(
            on: webView,
            body: "return window.AexusDrawioBridge ? window.AexusDrawioBridge.performCommand(cmd) : false;",
            arguments: ["cmd": command]
        )
    }

    public func flushSnapshotNow(keepActiveEditor: Bool = false, completion: (() -> Void)? = nil) {
        guard isEngineReady, let webView else {
            completion?()
            return
        }
        guard let completion else {
            callBridge(
                on: webView,
                body: "if (window.AexusDrawioBridge) window.AexusDrawioBridge.flushSnapshotNow(false, keepActiveEditor, true);",
                arguments: ["keepActiveEditor": keepActiveEditor]
            )
            return
        }
        recordSnapshotMutationDispatch()
        webView.callAsyncJavaScript(
            "return window.AexusDrawioBridge ? window.AexusDrawioBridge.flushSnapshotNow(true, keepActiveEditor) : null;",
            arguments: ["keepActiveEditor": keepActiveEditor],
            in: nil,
            in: .page
        ) { [weak self] result in
            Task { @MainActor [weak self] in
                if case .success(let val) = result, let dict = val as? [String: Any] {
                    self?.ingestSnapshotPayload(dict)
                }
                completion()
            }
        }
    }

    /// Captures a complete current snapshot and awaits its synchronous persistence consumer.
    /// Existing Void flush callbacks retain their original best-effort behavior.
    public func flushSnapshotChecked(
        consumeSnapshot: @escaping @MainActor (DrawioSnapshotEvent) throws -> Void,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        if activeDiagramId == nil, pendingLoad == nil, lastLoadedRequest == nil,
           pendingCanvasInserts.isEmpty {
            completion(.success(()))
            return
        }
        if webView == nil, detachedSnapshotIsPersisted, pendingLoad == nil,
           pendingCanvasInserts.isEmpty {
            completion(.success(()))
            return
        }
        guard isEngineReady, let webView, let expectedDiagramId = activeDiagramId else {
            completion(.failure(DrawioSnapshotFlushError.canvasUnavailable))
            return
        }
        guard pendingLoad == nil, pendingCanvasInserts.isEmpty else {
            completion(.failure(DrawioSnapshotFlushError.canvasBusy))
            return
        }
        let lifecycleID = snapshotLifecycleID
        let dispatchGeneration = recordSnapshotMutationDispatch()
        let gate = DrawioSnapshotFlushCompletion(completion)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard gate.isPending else { return }
            self?.restoreSnapshotDirty(diagramId: expectedDiagramId)
            gate.finish(.failure(DrawioSnapshotFlushError.timedOut))
        }
        webView.callAsyncJavaScript(
            """
            const bridge = window.AexusDrawioBridge;
            if (!bridge || typeof bridge.flushSnapshotNow !== 'function' ||
                typeof bridge.isComposing !== 'function' ||
                !bridge.ui || !bridge.ui.editor || !bridge.ui.editor.graph) {
                return {status: 'unavailable'};
            }
            if (String(bridge.diagramId).toUpperCase() !== expectedDiagramId) {
                return {status: 'changed'};
            }
            if (bridge.isApplyingExternalSync) return {status: 'busy'};
            if (bridge.isComposing()) return {status: 'composing'};
            return {status: 'captured', payload: bridge.flushSnapshotNow(true, false)};
            """,
            arguments: ["expectedDiagramId": expectedDiagramId.uuidString],
            in: nil,
            in: .page
        ) { [weak self, weak webView] result in
            Task { @MainActor [weak self, weak webView] in
                guard gate.isPending else { return }
                guard let self, let webView else {
                    gate.finish(.failure(DrawioSnapshotFlushError.captureUnconfirmed))
                    return
                }
                let fail: (Error) -> Void = { error in
                    self.restoreSnapshotDirty(diagramId: expectedDiagramId)
                    gate.finish(.failure(error))
                }
                guard self.webView === webView,
                      self.snapshotLifecycleID == lifecycleID,
                      self.snapshotMutationDispatchGeneration == dispatchGeneration,
                      self.activeDiagramId == expectedDiagramId else {
                    fail(DrawioSnapshotFlushError.captureUnconfirmed)
                    return
                }
                guard self.isEngineReady, self.pendingLoad == nil,
                      self.pendingCanvasInserts.isEmpty else {
                    fail(DrawioSnapshotFlushError.captureUnconfirmed)
                    return
                }
                switch result {
                case .failure(let error):
                    fail(error)
                case .success(let value):
                    guard let response = value as? [String: Any],
                          let status = response["status"] as? String else {
                        fail(DrawioSnapshotFlushError.malformedSnapshot)
                        return
                    }
                    switch status {
                    case "unavailable":
                        fail(DrawioSnapshotFlushError.canvasUnavailable)
                        return
                    case "changed":
                        fail(DrawioSnapshotFlushError.canvasChanged)
                        return
                    case "busy":
                        fail(DrawioSnapshotFlushError.canvasBusy)
                        return
                    case "composing":
                        fail(DrawioSnapshotFlushError.compositionInProgress)
                        return
                    case "captured":
                        break
                    default:
                        fail(DrawioSnapshotFlushError.malformedSnapshot)
                        return
                    }
                    guard let payload = response["payload"] as? [String: Any],
                          self.isCompleteSnapshotPayload(payload, diagramId: expectedDiagramId) else {
                        fail(DrawioSnapshotFlushError.malformedSnapshot)
                        return
                    }
                    var persistence: Result<Void, Error> = .failure(DrawioSnapshotFlushError.malformedSnapshot)
                    self.ingestSnapshotPayload(payload, consumeSnapshot: { snapshot in
                        do {
                            try consumeSnapshot(snapshot)
                            persistence = .success(())
                        } catch {
                            persistence = .failure(error)
                        }
                    })
                    switch persistence {
                    case .success:
                        guard self.snapshotLifecycleID == lifecycleID,
                              self.activeDiagramId == expectedDiagramId,
                              self.webView === webView else {
                            fail(DrawioSnapshotFlushError.canvasChanged)
                            return
                        }
                        gate.finish(.success(()))
                    case .failure(let error):
                        fail(error)
                    }
                }
            }
        }
    }

    fileprivate func isCompleteSnapshotPayload(_ payload: [String: Any], diagramId: UUID) -> Bool {
        guard let id = payload["diagramId"] as? String, UUID(uuidString: id) == diagramId,
              let xml = payload["xmlContent"] as? String, !xml.isEmpty,
              let nodeCount = payload["nodeCount"] as? Int, nodeCount >= 0,
              let edgeCount = payload["edgeCount"] as? Int, edgeCount >= 0,
              let pageCount = payload["pageCount"] as? Int, pageCount >= 1,
              let bindings = payload["bindings"] as? [[String: Any]],
              let edges = payload["directedEdges"] as? [[String: Any]] else {
            return false
        }
        return bindings.allSatisfy { binding in
            guard binding["cellId"] is String,
                  let noteId = binding["noteId"] as? String else { return false }
            return UUID(uuidString: noteId) != nil
        } && edges.allSatisfy { edge in
            guard let source = edge["sourceNoteId"] as? String,
                  let target = edge["targetNoteId"] as? String else { return false }
            return UUID(uuidString: source) != nil && UUID(uuidString: target) != nil
        }
    }

    public func restoreSnapshotDirty(diagramId: UUID) {
        guard isEngineReady, activeDiagramId == diagramId, let webView else { return }
        callBridge(
            on: webView,
            body: "if (window.AexusDrawioBridge) window.AexusDrawioBridge.restoreSnapshotDirty(diagramId);",
            arguments: ["diagramId": diagramId.uuidString]
        )
    }

    public func flushSnapshotAsync(keepActiveEditor: Bool = false) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            flushSnapshotNow(keepActiveEditor: keepActiveEditor) {
                continuation.resume()
            }
        }
    }

    // MARK: - 120Hz Topological Walkthrough Controls

    public func startWalkthrough(onStepSelected: ((DrawioWalkthroughStep) -> Void)? = nil) {
        guard isEngineReady, let webView else { return }
        webView.callAsyncJavaScript(
            "return window.AexusDrawioBridge ? window.AexusDrawioBridge.getTopologicalWalkthroughSteps() : [];",
            arguments: [:],
            in: nil,
            in: .page
        ) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard case .success(let rawValue) = result,
                      let list = rawValue as? [[String: Any]] else {
                    return
                }
                let parsed: [DrawioWalkthroughStep] = list.compactMap { dict in
                    guard let cellId = dict["cellId"] as? String else { return nil }
                    let pageId = (dict["pageId"] as? String) ?? "page-1"
                    let pageName = (dict["pageName"] as? String) ?? "Page-1"
                    let title = (dict["plainTitle"] as? String) ?? "Node"
                    let noteId = (dict["noteId"] as? String).flatMap(UUID.init(uuidString:))
                    return DrawioWalkthroughStep(
                        pageId: pageId,
                        pageName: pageName,
                        cellId: cellId,
                        plainTitle: title,
                        noteId: noteId
                    )
                }
                guard !parsed.isEmpty else { return }
                withAnimation(.snappy(duration: 0.22)) {
                    self.walkthroughSteps = parsed
                    self.walkthroughIndex = 0
                    self.isWalkthroughActive = true
                }
                self.focusWalkthroughStep(at: 0, onStepSelected: onStepSelected)
            }
        }
    }

    public func stepWalkthrough(delta: Int, onStepSelected: ((DrawioWalkthroughStep) -> Void)? = nil) {
        guard isWalkthroughActive, !walkthroughSteps.isEmpty else { return }
        let count = walkthroughSteps.count
        let next = ((walkthroughIndex + delta) % count + count) % count
        withAnimation(.snappy(duration: 0.18)) {
            walkthroughIndex = next
        }
        focusWalkthroughStep(at: next, onStepSelected: onStepSelected)
    }

    public func stopWalkthrough() {
        withAnimation(.snappy(duration: 0.22)) {
            isWalkthroughActive = false
            walkthroughSteps = []
            walkthroughIndex = 0
        }
    }

    private func focusWalkthroughStep(at index: Int, onStepSelected: ((DrawioWalkthroughStep) -> Void)?) {
        guard index >= 0 && index < walkthroughSteps.count else { return }
        let step = walkthroughSteps[index]
        spotlight(pageId: step.pageId, cellId: step.cellId, noteId: step.noteId)
        onStepSelected?(step)
    }

    private func callBridge(
        on webView: WKWebView,
        body: String,
        arguments: [String: Any]
    ) {
        recordSnapshotMutationDispatch()
        webView.callAsyncJavaScript(
            body,
            arguments: arguments,
            in: nil,
            in: .page,
            completionHandler: nil
        )
    }

    // MARK: - Incoming JS -> Swift Message Router

    private static func parsePagesList(from payload: [String: Any]) -> [DrawioPageSummary]? {
        guard let rawPages = payload["pages"] as? [[String: Any]] else { return nil }
        var out: [DrawioPageSummary] = []
        out.reserveCapacity(rawPages.count)
        for (idx, item) in rawPages.enumerated() {
            let id = (item["id"] as? String) ?? "page-\(idx + 1)"
            let name = (item["name"] as? String) ?? "Page-\(idx + 1)"
            let parsedIdx = (item["index"] as? Int) ?? idx
            out.append(DrawioPageSummary(id: id, name: name, index: parsedIdx))
        }
        return out
    }

    @discardableResult
    fileprivate func ingestSnapshotPayload(
        _ payload: [String: Any],
        consumeSnapshot: (@MainActor (DrawioSnapshotEvent) -> Void)? = nil
    ) -> Bool {
        guard let diagIdStr = payload["diagramId"] as? String,
              let diagId = UUID(uuidString: diagIdStr),
              let xmlContent = payload["xmlContent"] as? String else {
            return false
        }
        let svgPreview = payload["svgPreview"] as? String
        let nodeCount = (payload["nodeCount"] as? Int) ?? 0
        let edgeCount = (payload["edgeCount"] as? Int) ?? 0
        let nextHasNodes = (nodeCount > 0 || edgeCount > 0)
        if liveCanvasHasNodes != nextHasNodes {
            liveCanvasHasNodes = nextHasNodes
        }
        let pageCount = max(1, (payload["pageCount"] as? Int) ?? 1)
        let rawBindings = (payload["bindings"] as? [[String: Any]]) ?? []
        let bindings: [DrawioNodeBinding] = rawBindings.compactMap { b in
            guard let cellId = b["cellId"] as? String,
                  let noteStr = b["noteId"] as? String,
                  let noteId = UUID(uuidString: noteStr) else {
                return nil
            }
            return DrawioNodeBinding(
                diagramId: diagId,
                pageId: (b["pageId"] as? String) ?? "page-1",
                pageName: (b["pageName"] as? String) ?? "Page-1",
                cellId: cellId,
                cellLabel: (b["cellLabel"] as? String) ?? "",
                noteId: noteId
            )
        }
        let rawEdges = (payload["directedEdges"] as? [[String: Any]]) ?? []
        let edges: [DrawioDirectedNoteEdge] = rawEdges.compactMap { e in
            guard let srcStr = e["sourceNoteId"] as? String,
                  let dstStr = e["targetNoteId"] as? String,
                  let src = UUID(uuidString: srcStr),
                  let dst = UUID(uuidString: dstStr) else {
                return nil
            }
            return DrawioDirectedNoteEdge(
                sourceNoteId: src,
                targetNoteId: dst,
                label: (e["label"] as? String) ?? ""
            )
        }

        if let last = lastLoadedRequest, last.diagram.id == diagId {
            var updatedDiag = last.diagram
            updatedDiag.xmlContent = xmlContent
            if let svgPreview { updatedDiag.svgPreview = svgPreview }
            updatedDiag.nodeCount = nodeCount
            updatedDiag.edgeCount = edgeCount
            updatedDiag.pageCount = pageCount
            lastLoadedRequest = PendingDiagramLoad(
                diagram: updatedDiag,
                darkMode: last.darkMode,
                spotlight: nil,
                autoBindImportedVertices: false,
                focusCellId: nil,
                haloDurationMs: 820
            )
        }

        let receiptID = UUID()
        currentSnapshotReceiptID = receiptID
        currentSnapshotDiagramID = diagId
        persistedSnapshotReceiptID = nil
        let snapshot = DrawioSnapshotEvent(
            diagramId: diagId,
            xmlContent: xmlContent,
            svgPreview: svgPreview,
            nodeCount: nodeCount,
            edgeCount: edgeCount,
            pageCount: pageCount,
            bindings: bindings,
            directedEdges: edges
        )
        if let consumeSnapshot {
            consumeSnapshot(snapshot)
        } else {
            onDiagramSnapshot?(snapshot)
        }
        return persistedSnapshotReceiptID == receiptID
    }

    fileprivate func handleScriptMessage(_ rawBody: Any, from senderWebView: WKWebView) {
        guard senderWebView === self.webView else {
            return
        }
        guard let envelope = rawBody as? [String: Any],
              let type = envelope["type"] as? String else {
            return
        }
        let payload = (envelope["payload"] as? [String: Any]) ?? [:]

        switch type {
        case "ready":
            snapshotLifecycleID = UUID()
            detachedSnapshotIsPersisted = false
            isEngineReady = true
            setLanguage(L10n.isEnglish ? "en" : "zh")
            if let prefs = cachedStudioPreferences {
                pushPreferences(
                    chromeStyle: prefs.chromeStyle,
                    showGrid: prefs.showGrid,
                    gridSize: prefs.gridSize
                )
            }
            if let pending = pendingLoad {
                pendingLoad = nil
                loadDiagram(
                    pending.diagram,
                    darkMode: pending.darkMode,
                    spotlight: pending.spotlight,
                    autoBindImportedVertices: pending.autoBindImportedVertices,
                    focusCellId: pending.focusCellId,
                    haloDurationMs: pending.haloDurationMs
                )
            } else if let cached = pendingMetadataOverlays {
                syncNoteMetadataOverlays(cached)
            }
            if webView?.isCanvasActive == true && pendingFocusOnActivate != nil {
                consumePendingFocusOnActivate()
            }
            if !pendingCanvasInserts.isEmpty {
                let queued = pendingCanvasInserts
                pendingCanvasInserts.removeAll()
                for item in queued {
                    insertNotesOnCanvas(notes: item.notes, edges: item.edges, dropPoint: item.dropPoint)
                }
            }

        case "htmlInputFocusChanged":
            let nextFocused = (payload["focused"] as? Bool) ?? false
            if isHtmlTextInputFocused != nextFocused {
                isHtmlTextInputFocused = nextFocused
            }

        case "selectionChanged":
            selectionCount = (payload["selectionCount"] as? Int) ?? 0
            selectedCellId = payload["cellId"] as? String
            selectedNoteId = (payload["noteId"] as? String).flatMap(UUID.init(uuidString:))
            hasSelectedLiveBoundNote = (payload["hasLiveBoundNote"] as? Bool) ?? (selectedNoteId != nil)
            selectedCellTitle = (payload["plainTitle"] as? String) ?? ""
            isSelectedVertex = (payload["isVertex"] as? Bool) ?? false
            isSelectedEdge = (payload["isEdge"] as? Bool) ?? false
            if let z = payload["zoomPercent"] as? Int {
                zoomPercent = max(10, min(400, z))
            }
            if selectionCount > 0 {
                let fill = (payload["fillColor"] as? String) ?? "#FFFFFF"
                let stroke = (payload["strokeColor"] as? String) ?? "#CBD5E1"
                let sw = (payload["strokeWidth"] as? Double) ?? Double((payload["strokeWidth"] as? Int) ?? 2)
                let dashed = (payload["isDashed"] as? Bool) ?? false
                let rounded = (payload["isRounded"] as? Bool) ?? true
                let routingRaw = (payload["edgeRouting"] as? String) ?? "orthogonal"
                let routing = DrawioEdgeRoutingKind(rawValue: routingRaw) ?? .orthogonal
                let nextStyle = DrawioSelectedStyleSummary(
                    fillHex: fill,
                    strokeHex: stroke,
                    strokeWidth: sw,
                    isDashed: dashed,
                    isRounded: rounded,
                    edgeRouting: routing
                )
                if selectedStyle != nextStyle {
                    selectedStyle = nextStyle
                }
            }
            if let pid = payload["pageId"] as? String { currentPageId = pid }
            if let pname = payload["pageName"] as? String { currentPageName = pname }
            if let nextPages = Self.parsePagesList(from: payload), pages != nextPages {
                pages = nextPages
            }

        case "zoomChanged":
            if let z = payload["zoomPercent"] as? Int, zoomPercent != z {
                zoomPercent = max(10, min(400, z))
            }

        case "chromeStateChanged":
            if let z = payload["zoomPercent"] as? Int, zoomPercent != z {
                zoomPercent = max(10, min(400, z))
            }
            if let modeStr = payload["toolMode"] as? String,
               let mode = DrawioCanvasToolMode(rawValue: modeStr),
               activeToolMode != mode {
                activeToolMode = mode
            }
            if let drawer = payload["advancedShapesOpen"] as? Bool,
               isAdvancedShapeDrawerVisible != drawer {
                isAdvancedShapeDrawerVisible = drawer
            }
            if let grid = payload["showGrid"] as? Bool,
               showCanvasGrid != grid {
                showCanvasGrid = grid
            }

        case "pagesChanged":
            if let pid = payload["pageId"] as? String { currentPageId = pid }
            if let pname = payload["pageName"] as? String { currentPageName = pname }
            if let nextPages = Self.parsePagesList(from: payload), pages != nextPages {
                pages = nextPages
            }

        case "diagramRenamed":
            let diagId = (payload["diagramId"] as? String).flatMap(UUID.init(uuidString:)) ?? activeDiagramId
            let title = ((payload["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                onDiagramRenamedFromCanvas?(diagId, title)
            }

        case "nodesCreated":
            let parsed = Self.parseCreatedNodes(from: payload)
            if !parsed.isEmpty {
                if !liveCanvasHasNodes { liveCanvasHasNodes = true }
                onNodesCreated?(parsed)
            }

        case "nodesRestored":
            let parsed = Self.parseCreatedNodes(from: payload)
            if !parsed.isEmpty {
                onNodesRestored?(parsed)
            }

        case "nodesRenamed":
            guard let rawList = payload["nodes"] as? [[String: Any]] else { return }
            let renamed: [DrawioRenamedNodeEvent] = rawList.compactMap { item in
                guard let cellId = item["cellId"] as? String,
                      let noteIdStr = item["noteId"] as? String,
                      let noteId = UUID(uuidString: noteIdStr) else {
                    return nil
                }
                let diagId = (item["diagramId"] as? String).flatMap(UUID.init(uuidString:))
                return DrawioRenamedNodeEvent(
                    diagramId: diagId,
                    pageId: (item["pageId"] as? String) ?? "page-1",
                    pageName: (item["pageName"] as? String) ?? "Page-1",
                    cellId: cellId,
                    rawLabel: (item["label"] as? String) ?? "",
                    plainTitle: (item["plainTitle"] as? String) ?? "",
                    noteId: noteId
                )
            }
            if !renamed.isEmpty {
                onNodesRenamed?(renamed)
            }

        case "nodesRemovedFromDiagram":
            let diagId = (payload["diagramId"] as? String).flatMap(UUID.init(uuidString:))
            let ids = ((payload["unreferencedNoteIds"] as? [String]) ?? []).compactMap(UUID.init(uuidString:))
            if !ids.isEmpty {
                onNodesRemovedFromDiagram?(diagId, ids)
            }

        case "diagramSnapshot":
            ingestSnapshotPayload(payload)

        case "openNoteInSplitStudio":
            if let noteStr = payload["noteId"] as? String,
               let noteId = UUID(uuidString: noteStr) {
                let cellId = payload["cellId"] as? String
                onOpenNoteInSplitStudio?(noteId, cellId)
            }

        case "openBoundNote":
            if let noteStr = payload["noteId"] as? String,
               let noteId = UUID(uuidString: noteStr),
               let cellId = payload["cellId"] as? String {
                let diagId = (payload["diagramId"] as? String).flatMap(UUID.init(uuidString:)) ?? activeDiagramId
                let pageId = (payload["pageId"] as? String) ?? currentPageId
                let shapeLabel = (payload["shapeLabel"] as? String) ?? selectedCellTitle
                onOpenBoundNote?(
                    DrawioOpenBoundNoteEvent(
                        diagramId: diagId,
                        pageId: pageId,
                        cellId: cellId,
                        noteId: noteId,
                        shapeLabel: shapeLabel
                    )
                )
            }

        case "jumpToFullNoteEditor":
            if let noteStr = payload["noteId"] as? String,
               let noteId = UUID(uuidString: noteStr) {
                onJumpToFullNoteEditor?(noteId)
            }

        case "requestProjectNoteSpec":
            if let noteStr = payload["noteId"] as? String,
               let noteId = UUID(uuidString: noteStr),
               let cellId = payload["cellId"] as? String {
                onRequestProjectNoteSpec?(noteId, cellId)
            }

        case "expandNoteOutlineDownstream":
            if let noteStr = payload["noteId"] as? String,
               let noteId = UUID(uuidString: noteStr),
               let cellId = payload["cellId"] as? String {
                onExpandNoteOutlineDownstream?(noteId, cellId)
            }

        case "requestPickExistingNoteForCell":
            if let cellId = payload["cellId"] as? String {
                let title = (payload["plainTitle"] as? String) ?? ""
                onRequestPickExistingNoteForCell?(cellId, title)
            }

        case "saveExportedFile":
            let diagId = (payload["diagramId"] as? String).flatMap(UUID.init(uuidString:))
            let filename = (payload["filename"] as? String) ?? "diagram.drawio"
            let format = (payload["format"] as? String) ?? "drawio"
            let mimeType = (payload["mimeType"] as? String) ?? "application/xml"
            let isBase64 = (payload["isBase64"] as? Bool) ?? false
            let dataStr = (payload["data"] as? String) ?? ""
            onSaveExportedFile?(
                DrawioExportFileEvent(
                    diagramId: diagId,
                    filename: filename,
                    format: format,
                    mimeType: mimeType,
                    isBase64: isBase64,
                    rawDataString: dataStr
                )
            )

        case "exportVectorPdf":
            guard let svgMarkup = payload["svgMarkup"] as? String, !svgMarkup.isEmpty else { return }
            let diagId = (payload["diagramId"] as? String).flatMap(UUID.init(uuidString:))
            let filename = (payload["filename"] as? String) ?? "diagram.pdf"
            let width = CGFloat((payload["width"] as? Double) ?? 800.0)
            let height = CGFloat((payload["height"] as? Double) ?? 600.0)
            renderAndExportVectorPDF(
                diagramId: diagId,
                filename: filename,
                svgMarkup: svgMarkup,
                width: width,
                height: height
            )

        case "manualSaveTriggered":
            onManualSaveFeedback?()

        default:
            break
        }
    }

    private func renderAndExportVectorPDF(
        diagramId: UUID?,
        filename: String,
        svgMarkup: String,
        width: CGFloat,
        height: CGFloat
    ) {
        var jobBox: OffscreenVectorPDFExportJob?
        let job = OffscreenVectorPDFExportJob(
            schemeHandler: DrawioSchemeHandler(explicitRootURL: schemeHandler.webappRootURL),
            svgMarkup: svgMarkup,
            width: width,
            height: height
        ) { [weak self] pdfData in
            if let createdJob = jobBox {
                self?.activePdfJobs.removeValue(forKey: ObjectIdentifier(createdJob))
            }
            guard let self, let pdfData, !pdfData.isEmpty else { return }
            self.onSaveExportedFile?(
                DrawioExportFileEvent(
                    diagramId: diagramId,
                    filename: filename,
                    format: "pdf",
                    mimeType: "application/pdf",
                    isBase64: true,
                    rawDataString: pdfData.base64EncodedString()
                )
            )
        }
        jobBox = job
        activePdfJobs[ObjectIdentifier(job)] = job
    }

    private static func parseCreatedNodes(from payload: [String: Any]) -> [DrawioCreatedNodeEvent] {
        guard let rawList = payload["nodes"] as? [[String: Any]] else { return [] }
        return rawList.compactMap { item in
            guard let cellId = item["cellId"] as? String,
                  let noteIdStr = item["noteId"] as? String,
                  let noteId = UUID(uuidString: noteIdStr) else {
                return nil
            }
            let diagId = (item["diagramId"] as? String).flatMap(UUID.init(uuidString:))
            let clonedFrom = (item["clonedFromNoteId"] as? String).flatMap(UUID.init(uuidString:))
            return DrawioCreatedNodeEvent(
                diagramId: diagId,
                pageId: (item["pageId"] as? String) ?? "page-1",
                pageName: (item["pageName"] as? String) ?? "Page-1",
                cellId: cellId,
                rawLabel: (item["label"] as? String) ?? "",
                plainTitle: (item["plainTitle"] as? String) ?? "",
                noteId: noteId,
                clonedFromNoteId: clonedFrom
            )
        }
    }

    // MARK: - WKUIDelegate (Native JS prompt/confirm/alert + Auto-Focused Prompt Input + File Open Panel)

    public func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        guard let window = webView.window, window.isVisible else {
            completionHandler()
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.t("节点流图", "Node Flow")
        alert.informativeText = message
        alert.addButton(withTitle: L10n.t("确定", "OK"))
        alert.beginSheetModal(for: window) { _ in completionHandler() }
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        guard let window = webView.window, window.isVisible else {
            completionHandler(true)
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.t("确认", "Confirm")
        alert.informativeText = message
        alert.addButton(withTitle: L10n.t("确定", "OK"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        alert.beginSheetModal(for: window) { resp in
            completionHandler(resp == .alertFirstButtonReturn)
        }
    }

    public func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        guard let window = webView.window, window.isVisible else {
            completionHandler(defaultText)
            return
        }
        let alert = NSAlert()
        alert.messageText = prompt
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.usesSingleLineMode = true
        input.lineBreakMode = .byTruncatingTail
        input.stringValue = defaultText ?? ""
        alert.accessoryView = input
        alert.addButton(withTitle: L10n.t("确定", "OK"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        alert.layout()
        alert.window.initialFirstResponder = input
        alert.beginSheetModal(for: window) { resp in
            completionHandler(resp == .alertFirstButtonReturn ? input.stringValue : nil)
        }
        DispatchQueue.main.async {
            alert.window.makeFirstResponder(input)
            input.currentEditor()?.selectAll(nil)
        }
    }

    public func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        guard let window = webView.window, window.isVisible else {
            completionHandler(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.beginSheetModal(for: window) { resp in
            completionHandler(resp == .OK ? panel.urls : nil)
        }
    }
}

// MARK: - SwiftUI NSViewRepresentable Wrapper

public struct DrawioWebCanvasRepresentable: NSViewRepresentable {
    public let controller: DrawioCanvasController
    public let isDark: Bool
    public let isActive: Bool
    public let onDropIdentifierString: ((String, CGPoint) -> Bool)?
    public let onDropDrawioFileURLs: (([URL]) -> Bool)?
    public let onDropTargetChanged: ((Bool) -> Void)?

    public init(
        controller: DrawioCanvasController,
        isDark: Bool,
        isActive: Bool = true,
        onDropIdentifierString: ((String, CGPoint) -> Bool)? = nil,
        onDropDrawioFileURLs: (([URL]) -> Bool)? = nil,
        onDropTargetChanged: ((Bool) -> Void)? = nil
    ) {
        self.controller = controller
        self.isDark = isDark
        self.isActive = isActive
        self.onDropIdentifierString = onDropIdentifierString
        self.onDropDrawioFileURLs = onDropDrawioFileURLs
        self.onDropTargetChanged = onDropTargetChanged
    }

    public func makeNSView(context: Context) -> AexusDrawioWKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.setURLSchemeHandler(controller.makeSchemeHandler(), forURLScheme: DrawioSchemeHandler.scheme)

        let userContent = WKUserContentController()
        userContent.add(WeakDrawioMessageHandler(target: controller), name: DrawioCanvasController.messageHandlerName)
        config.userContentController = userContent
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")

        let webView = AexusDrawioWKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        webView.isCanvasActive = isActive
        webView.isHidden = !isActive
        webView.onDropIdentifierString = onDropIdentifierString
        webView.onDropDrawioFileURLs = onDropDrawioFileURLs
        webView.onDropTargetChanged = onDropTargetChanged
        controller.attachWebView(webView, initialDark: isDark)
        controller.onCanvasActivityChanged?(isActive)
        return webView
    }

    public func updateNSView(_ nsView: AexusDrawioWKWebView, context: Context) {
        nsView.onDropIdentifierString = onDropIdentifierString
        nsView.onDropDrawioFileURLs = onDropDrawioFileURLs
        nsView.onDropTargetChanged = onDropTargetChanged

        guard controller.isCurrentWebView(nsView) else { return }

        let activityChanged = nsView.isCanvasActive != isActive
        if activityChanged {
            if !isActive {
                let responderInSubtree: Bool = {
                    guard let responder = nsView.window?.firstResponder as? NSView else { return false }
                    return responder === nsView || responder.isDescendant(of: nsView)
                }()
                controller.flushSnapshotNow()
                nsView.isCanvasActive = false
                nsView.isHidden = true
                if responderInSubtree {
                    nsView.window?.makeFirstResponder(nil)
                }
                nsView.refreshCanvasFirstResponderState()
            } else {
                nsView.isHidden = false
                nsView.isCanvasActive = true
                nsView.refreshCanvasFirstResponderState()
                controller.consumePendingFocusOnActivate()
            }
        } else if nsView.isHidden != !isActive {
            nsView.isHidden = !isActive
            nsView.refreshCanvasFirstResponderState()
        }

        controller.pushPreferences(darkMode: isDark)
        if activityChanged {
            controller.onCanvasActivityChanged?(isActive)
        }
    }

    public static func dismantleNSView(_ nsView: AexusDrawioWKWebView, coordinator: ()) {
        let owner = nsView.canvasController
        if let owner, owner.isEngineReady, owner.isCurrentWebView(nsView) {
            let lifecycleID = owner.snapshotLifecycleIdentifier
            let diagramId = owner.activeDiagramId
            let reportFailure: (@MainActor () -> Void)?
            if let diagramId {
                reportFailure = owner.makeSnapshotFailureReporter?(diagramId, lifecycleID)
            } else {
                reportFailure = nil
            }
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
                arguments: [:],
                in: nil,
                in: .page
            ) { result in
                Task { @MainActor in
                    guard owner.isCurrentWebView(nsView) else {
                        reportFailure?()
                        owner.detachWebView(nsView)
                        return
                    }
                    // Validate before ingestion: it synchronously persists and updates recovery state.
                    guard owner.snapshotLifecycleIdentifier == lifecycleID,
                          owner.activeDiagramId == diagramId,
                          owner.hasSnapshotMutationDispatchGeneration(dispatchGeneration) else {
                        reportFailure?()
                        if let currentDiagramId = owner.activeDiagramId {
                            owner.restoreSnapshotDirty(diagramId: currentDiagramId)
                        }
                        owner.detachWebView(nsView)
                        return
                    }

                    var persisted = false
                    if case .success(let val) = result,
                       let dict = val as? [String: Any],
                       let diagramId,
                       owner.isCompleteSnapshotPayload(dict, diagramId: diagramId) {
                        let compositionIsSettled = (dict["__aexusWasComposing"] as? Bool) == false
                        // The consumer may push derived metadata after its save; dispatch was checked above.
                        let acknowledged = owner.ingestSnapshotPayload(dict)
                        if !compositionIsSettled {
                            reportFailure?()
                        }
                        // A complete settled capture without acknowledgement has a known persistence failure.
                        persisted = acknowledged
                            && compositionIsSettled
                            && owner.isCurrentWebView(nsView)
                            && owner.snapshotLifecycleIdentifier == lifecycleID
                            && owner.activeDiagramId == diagramId
                    } else {
                        reportFailure?()
                    }
                    if !persisted, owner.isCurrentWebView(nsView),
                       let currentDiagramId = owner.activeDiagramId {
                        owner.restoreSnapshotDirty(diagramId: currentDiagramId)
                    }
                    owner.detachWebView(nsView, snapshotPersisted: persisted)
                }
            }
        } else {
            owner?.detachWebView(nsView)
        }
    }
}

// MARK: - Crisp Native Vector SVG Thumbnail Renderer (Light Paper & Dark Aqua #222225 Harmonized)

public struct DrawioSVGThumbnailView: View {
    public let svgMarkup: String?
    public let fallbackIcon: String
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(svgMarkup: String?, fallbackIcon: String = "square.on.circle", accentColor: Color = Color.orange) {
        self.svgMarkup = svgMarkup
        self.fallbackIcon = fallbackIcon
        self.accentColor = accentColor
    }

    private static let bgRectRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"<rect[^>]*\bwidth=["']100%["'][^>]*\bheight=["']100%["'][^>]*\bfill=["'](?:#fff(?:fff)?|white|rgb\(255,\s*255,\s*255\))["'][^>]*/?>"#,
        options: [.caseInsensitive]
    )

    @MainActor
    private static let imageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    private static func normalizedSVGMarkup(_ raw: String, isDark: Bool) -> String {
        guard isDark else { return raw }
        var cleaned = raw
            .replacingOccurrences(of: "background-color: rgb(255, 255, 255);", with: "")
            .replacingOccurrences(of: "background-color:#ffffff;", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "background-color: #ffffff;", with: "", options: .caseInsensitive)
        if let bgRectRegex = Self.bgRectRegex {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = bgRectRegex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
        }
        return cleaned
    }

    @MainActor
    private var renderedImage: NSImage? {
        guard let svg = svgMarkup, !svg.isEmpty else {
            return nil
        }
        let isDark = (colorScheme == .dark)
        let cacheKey = "\(isDark ? "D" : "L"):\(svg.count):\(svg.hashValue)" as NSString
        if let cached = Self.imageCache.object(forKey: cacheKey) {
            return cached
        }
        let prepared = Self.normalizedSVGMarkup(svg, isDark: isDark)
        guard let data = prepared.data(using: .utf8),
              let decoded = NSImage(data: data) else {
            return nil
        }
        Self.imageCache.setObject(decoded, forKey: cacheKey)
        return decoded
    }

    private var surfaceColor: Color {
        colorScheme == .dark
            ? Color(red: 0.133, green: 0.133, blue: 0.145) // #222225 soft dark canvas surface
            : Color(red: 0.992, green: 0.988, blue: 0.980) // #FDFCF9 warm paper surface
    }

    private var borderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.08)
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(surfaceColor)

            if let image = renderedImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(6)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: fallbackIcon)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(accentColor.opacity(colorScheme == .dark ? 0.90 : 0.82))
                    Text(L10n.t("节点流图", "Node Flow"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.75)
        )
    }
}

// MARK: - Rock-Solid AppKit Cursor Primitives (.overlay + Ref-Counted Active Owner Set)

#if canImport(AppKit)
public enum DrawioCursorKind: Equatable, Sendable {
    case pointingHand
    case resizeLeftRight

    @MainActor
    var nsCursor: NSCursor {
        switch self {
        case .pointingHand:
            return .pointingHand
        case .resizeLeftRight:
            return .resizeLeftRight
        }
    }
}

internal final class DrawioCursorTrackingView: NSView {
    @MainActor
    internal private(set) static var activeHoverOwners: [ObjectIdentifier: DrawioCursorKind] = [:]

    @MainActor
    internal static var activePointerOwnerIds: Set<ObjectIdentifier> {
        Set(activeHoverOwners.keys)
    }

    @MainActor
    private static var resolvedActiveCursor: NSCursor {
        if activeHoverOwners.values.contains(.resizeLeftRight) {
            return .resizeLeftRight
        }
        return .pointingHand
    }

    var cursorKind: DrawioCursorKind = .pointingHand {
        didSet {
            guard oldValue != cursorKind else { return }
            if isRegisteredInOwnerSet {
                Self.activeHoverOwners[ObjectIdentifier(self)] = cursorKind
                Self.resolvedActiveCursor.set()
            }
            window?.invalidateCursorRects(for: self)
        }
    }

    var isEnabled: Bool = true {
        didSet {
            guard oldValue != isEnabled else { return }
            updateTrackingAreas()
            if isEnabled {
                if Self.activeHoverOwners.isEmpty {
                    window?.invalidateCursorRects(for: self)
                }
            } else {
                unregisterOwnerAndRestoreIfNeeded(in: window)
            }
        }
    }

    private var trackingAreaRef: NSTrackingArea?
    private var isRegisteredInOwnerSet: Bool = false

    deinit {
        if isRegisteredInOwnerSet && Thread.isMainThread {
            let ownerId = ObjectIdentifier(self)
            MainActor.assumeIsolated {
                let removed = Self.activeHoverOwners.removeValue(forKey: ownerId) != nil
                if removed && Self.activeHoverOwners.isEmpty {
                    NSCursor.arrow.set()
                } else if removed {
                    Self.resolvedActiveCursor.set()
                }
            }
        }
    }

    @MainActor
    internal func registerOwner() {
        isRegisteredInOwnerSet = true
        Self.activeHoverOwners[ObjectIdentifier(self)] = cursorKind
        Self.resolvedActiveCursor.set()
    }

    @MainActor
    internal func unregisterOwnerAndRestoreIfNeeded(in targetWindow: NSWindow? = nil) {
        isRegisteredInOwnerSet = false
        let removed = Self.activeHoverOwners.removeValue(forKey: ObjectIdentifier(self)) != nil
        guard removed else { return }
        if Self.activeHoverOwners.isEmpty {
            NSCursor.arrow.set()
            (targetWindow ?? window)?.invalidateCursorRects(for: self)
        } else {
            Self.resolvedActiveCursor.set()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard isEnabled, !bounds.isEmpty else { return }
        let targetRect = visibleRect.isEmpty ? bounds : visibleRect
        addCursorRect(targetRect, cursor: cursorKind.nsCursor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
            trackingAreaRef = nil
        }
        guard isEnabled else { return }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        if isEnabled {
            registerOwner()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isEnabled {
            registerOwner()
        } else {
            unregisterOwnerAndRestoreIfNeeded(in: window)
        }
    }

    override func mouseExited(with event: NSEvent) {
        unregisterOwnerAndRestoreIfNeeded(in: window)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if Self.activeHoverOwners.isEmpty {
            window?.invalidateCursorRects(for: self)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if Self.activeHoverOwners.isEmpty {
            window?.invalidateCursorRects(for: self)
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            let previousWindow = window
            unregisterOwnerAndRestoreIfNeeded(in: previousWindow)
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

internal struct DrawioCursorRepresentable: NSViewRepresentable {
    let kind: DrawioCursorKind
    let enabled: Bool

    func makeNSView(context: Context) -> DrawioCursorTrackingView {
        let view = DrawioCursorTrackingView(frame: .zero)
        view.cursorKind = kind
        view.isEnabled = enabled
        return view
    }

    func updateNSView(_ nsView: DrawioCursorTrackingView, context: Context) {
        nsView.cursorKind = kind
        nsView.isEnabled = enabled
    }
}
#endif

public extension View {
    /// Displays `NSCursor.pointingHand` via `.overlay(...)` (`hitTest -> nil`) with `@MainActor` ref-counted hover tracking
    /// so native AppKit controls (`Button`, `Menu`, `Picker`, `Toggle`) never occlude it and unmounting views never clobber cursors.
    @ViewBuilder
    func drawioPointingHand(_ enabled: Bool = true) -> some View {
        #if canImport(AppKit)
        overlay(DrawioCursorRepresentable(kind: .pointingHand, enabled: enabled))
        #else
        self
        #endif
    }

    /// Displays `NSCursor.resizeLeftRight` via `.overlay(...)` (`hitTest -> nil`) with ref-counted hover cleanup
    /// so split-pane dividers never leak stuck `↔` cursors when panes collapse mid-hover.
    @ViewBuilder
    func drawioResizeLeftRight(_ enabled: Bool = true) -> some View {
        #if canImport(AppKit)
        overlay(DrawioCursorRepresentable(kind: .resizeLeftRight, enabled: enabled))
        #else
        self
        #endif
    }
}

// MARK: - CJK IME-Safe Single-Line Commit TextField (Focus Token, Caret-at-End & Field-Editor Sync)

#if canImport(AppKit)
internal final class DrawioFocusableTextField: NSTextField {
    weak var coordinatorRef: DrawioCommitTextField.Coordinator?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            coordinatorRef?.notifyFocusChanged(true)
        }
        return accepted
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            coordinatorRef?.fulfillPendingFocusIfNeeded(on: self)
        }
    }
}

/// AppKit-backed single-line `NSTextField` with full CJK IME `hasMarkedText()` protection,
/// reliable Return/Numpad-Enter commit without parent `.defaultAction` hijacking,
/// caret-at-end focus restoration (`focusToken`), field-editor clear sync, and `Esc` / `↑` / `↓` command hooks.
public struct DrawioCommitTextField: NSViewRepresentable {
    @Binding public var text: String
    public var placeholder: String
    public var font: NSFont
    public var textColor: NSColor?
    public var alignment: NSTextAlignment
    public var focusToken: Int
    public var selectAllOnFocus: Bool
    public var onFocusChange: ((Bool) -> Void)?
    public var onMoveUp: (() -> Void)?
    public var onMoveDown: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onSubmit: () -> Void

    public init(
        text: Binding<String>,
        placeholder: String = "",
        font: NSFont = .systemFont(ofSize: 13.5, weight: .regular),
        textColor: NSColor? = nil,
        alignment: NSTextAlignment = .left,
        focusToken: Int = 0,
        selectAllOnFocus: Bool = false,
        onFocusChange: ((Bool) -> Void)? = nil,
        onMoveUp: (() -> Void)? = nil,
        onMoveDown: (() -> Void)? = nil,
        onCancel: (() -> Void)? = nil,
        onSubmit: @escaping () -> Void
    ) {
        self._text = text
        self.placeholder = placeholder
        self.font = font
        self.textColor = textColor
        self.alignment = alignment
        self.focusToken = focusToken
        self.selectAllOnFocus = selectAllOnFocus
        self.onFocusChange = onFocusChange
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.onCancel = onCancel
        self.onSubmit = onSubmit
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSTextField {
        let textField = DrawioFocusableTextField(frame: .zero)
        textField.delegate = context.coordinator
        textField.coordinatorRef = context.coordinator
        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.usesSingleLineMode = true
        textField.lineBreakMode = .byClipping
        textField.cell?.wraps = false
        textField.cell?.isScrollable = true
        textField.placeholderString = placeholder
        textField.font = font
        textField.textColor = textColor ?? .labelColor
        textField.alignment = alignment
        textField.stringValue = text
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        if focusToken > 0 {
            context.coordinator.pendingFocusToken = focusToken
        }
        return textField
    }

    public func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self

        if nsView.placeholderString != placeholder {
            nsView.placeholderString = placeholder
        }
        if nsView.font != font {
            nsView.font = font
        }
        let targetColor = textColor ?? .labelColor
        if nsView.textColor != targetColor {
            nsView.textColor = targetColor
        }
        if nsView.alignment != alignment {
            nsView.alignment = alignment
        }

        // Never overwrite stringValue mid-IME composition (protects CJK Pinyin & candidate selection).
        // When not composing, also sync active NSTextView field editor so clearing after Return leaves zero ghost text.
        if !Self.isComposingMarkedText(in: nsView) {
            if nsView.stringValue != text {
                nsView.stringValue = text
            }
            if let editor = nsView.currentEditor() as? NSTextView,
               editor.string != text {
                editor.string = text
                let endLocation = (text as NSString).length
                editor.selectedRange = NSRange(location: endLocation, length: 0)
            }
        }

        if focusToken > 0 && focusToken != context.coordinator.lastHandledFocusToken {
            context.coordinator.pendingFocusToken = focusToken
            context.coordinator.fulfillPendingFocusIfNeeded(on: nsView)
        }
    }

    internal static func isComposingMarkedText(in textField: NSTextField) -> Bool {
        (textField.currentEditor() as? NSTextView)?.hasMarkedText() == true
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: DrawioCommitTextField
        internal var lastHandledFocusToken: Int = 0
        internal var pendingFocusToken: Int = 0
        private var isCurrentlyFocused: Bool = false

        init(parent: DrawioCommitTextField) {
            self.parent = parent
        }

        internal func notifyFocusChanged(_ focused: Bool) {
            guard isCurrentlyFocused != focused else { return }
            isCurrentlyFocused = focused
            parent.onFocusChange?(focused)
        }

        internal func fulfillPendingFocusIfNeeded(on textField: NSTextField) {
            let requestedToken = pendingFocusToken
            guard requestedToken > 0, requestedToken != lastHandledFocusToken else { return }
            guard textField.window != nil else { return }
            lastHandledFocusToken = requestedToken
            let shouldSelectAll = parent.selectAllOnFocus

            DispatchQueue.main.async { [weak self, weak textField] in
                guard let self, let textField, let window = textField.window else { return }
                Self.focusTextField(textField, in: window, selectAll: shouldSelectAll)
                self.notifyFocusChanged(true)
            }
        }

        internal static func focusTextField(_ textField: NSTextField, in window: NSWindow, selectAll: Bool) {
            let alreadyFirstResponder = (textField.currentEditor() != nil)
                && (window.firstResponder === textField.currentEditor())
            if !alreadyFirstResponder {
                window.makeFirstResponder(textField)
            }
            if let editor = textField.currentEditor() as? NSTextView,
               !editor.hasMarkedText() {
                let endLocation = (textField.stringValue as NSString).length
                if selectAll && endLocation > 0 {
                    editor.selectedRange = NSRange(location: 0, length: endLocation)
                } else {
                    editor.selectedRange = NSRange(location: endLocation, length: 0)
                }
            }
        }

        public func controlTextDidBeginEditing(_ obj: Notification) {
            notifyFocusChanged(true)
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            guard !DrawioCommitTextField.isComposingMarkedText(in: textField) else { return }
            let current = textField.stringValue
            if parent.text != current {
                parent.text = current
            }
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            if let textField = obj.object as? NSTextField,
               !DrawioCommitTextField.isComposingMarkedText(in: textField) {
                let current = textField.stringValue
                if parent.text != current {
                    parent.text = current
                }
            }
            notifyFocusChanged(false)
        }

        public func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            // Let CJK IME commit marked candidates cleanly without premature submission or navigation.
            if textView.hasMarkedText() {
                return false
            }

            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)),
                 #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                let isAttachedEditor = (control.currentEditor() === textView)
                let committed = isAttachedEditor ? textView.string : control.stringValue
                if parent.text != committed {
                    parent.text = committed
                }
                parent.onSubmit()
                let postSubmit = self.parent.text
                if !textView.hasMarkedText() {
                    if control.stringValue != postSubmit {
                        control.stringValue = postSubmit
                    }
                    if isAttachedEditor && textView.string != postSubmit {
                        textView.string = postSubmit
                        let endLocation = (postSubmit as NSString).length
                        textView.selectedRange = NSRange(location: endLocation, length: 0)
                    }
                }
                return true

            case #selector(NSResponder.cancelOperation(_:)):
                if let onCancel = parent.onCancel {
                    onCancel()
                    return true
                }
                return false

            case #selector(NSResponder.moveUp(_:)):
                if let onMoveUp = parent.onMoveUp {
                    onMoveUp()
                    return true
                }
                return false

            case #selector(NSResponder.moveDown(_:)):
                if let onMoveDown = parent.onMoveDown {
                    onMoveDown()
                    return true
                }
                return false

            default:
                return false
            }
        }
    }
}
#endif
