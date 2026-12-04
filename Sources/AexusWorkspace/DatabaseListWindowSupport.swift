import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

// MARK: - Live Keyboard Monitor Controller & Lightweight Zero-Hit Window Observer

#if canImport(AppKit)
@MainActor
internal final class DatabaseListKeyMonitorController: ObservableObject {
    var handler: ((NSEvent) -> NSEvent?)?
    weak var hostWindow: NSWindow?
    nonisolated(unsafe) private var keyEventMonitor: Any?

    func update(handler: @escaping (NSEvent) -> NSEvent?, enabled: Bool) {
        guard enabled else {
            tearDown()
            return
        }
        self.handler = handler
        if keyEventMonitor == nil {
            keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handler?(event) ?? event
            }
        }
    }

    func tearDown() {
        handler = nil
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
            keyEventMonitor = nil
        }
    }

    deinit {
        if let monitor = keyEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

internal final class DatabaseListWindowObserverView: NSView {
    weak var controller: DatabaseListKeyMonitorController?
    var onWindowChange: ((NSWindow?) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let currentWindow = window
        onWindowChange?(currentWindow)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            onWindowChange?(nil)
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

internal struct DatabaseListWindowObserverRepresentable: NSViewRepresentable {
    let controller: DatabaseListKeyMonitorController
    let isMonitorEnabled: Bool
    let onKeyDown: (NSEvent) -> NSEvent?
    let onWindowChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> DatabaseListWindowObserverView {
        let view = DatabaseListWindowObserverView(frame: .zero)
        view.controller = controller
        let targetController = controller
        let windowCallback = onWindowChange
        view.onWindowChange = { [weak targetController] newWindow in
            targetController?.hostWindow = newWindow
            DispatchQueue.main.async {
                windowCallback(newWindow)
            }
        }
        controller.hostWindow = view.window
        controller.update(handler: onKeyDown, enabled: isMonitorEnabled)
        return view
    }

    func updateNSView(_ nsView: DatabaseListWindowObserverView, context: Context) {
        nsView.controller = controller
        let targetController = controller
        let windowCallback = onWindowChange
        nsView.onWindowChange = { [weak targetController] newWindow in
            targetController?.hostWindow = newWindow
            DispatchQueue.main.async {
                windowCallback(newWindow)
            }
        }
        if let currentWindow = nsView.window {
            controller.hostWindow = currentWindow
        }
        controller.update(handler: onKeyDown, enabled: isMonitorEnabled)
    }

    static func dismantleNSView(_ nsView: DatabaseListWindowObserverView, coordinator: ()) {
        nsView.onWindowChange = nil
        nsView.controller?.tearDown()
        nsView.controller = nil
    }
}
#endif
