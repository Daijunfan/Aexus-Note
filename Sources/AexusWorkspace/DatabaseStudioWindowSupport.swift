import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Window-Scoped Studio Keyboard Monitor (All 5 Views + CJK IME Safe + Undo/Redo)

#if canImport(AppKit)
internal final class StudioWindowAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

internal struct StudioWindowAnchorRepresentable: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> StudioWindowAnchorView {
        let view = StudioWindowAnchorView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            if let view {
                onResolve(view)
            }
        }
        return view
    }

    func updateNSView(_ nsView: StudioWindowAnchorView, context: Context) {
        onResolve(nsView)
    }
}
#endif

@MainActor
internal final class StudioKeyboardMonitorController: ObservableObject {
    var isPopoverPresented: Bool = false

    #if canImport(AppKit)
    weak var anchorView: NSView?
    private var keyMonitor: Any?
    #endif

    func install(store: WorkspaceStore) {
        tearDown()
        #if canImport(AppKit)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak store] event in
            guard let self, let store else { return event }
            guard !self.isPopoverPresented,
                  store.inspectedItem == nil,
                  let hostWindow = self.anchorView?.window,
                  hostWindow.isKeyWindow,
                  NSApp.keyWindow === hostWindow,
                  hostWindow.attachedSheet == nil else {
                return event
            }

            // Never intercept while CJK IME is composing marked text.
            if let activeTextView = hostWindow.firstResponder as? NSTextView,
               activeTextView.hasMarkedText() {
                return event
            }

            let isEditingText = (hostWindow.firstResponder is NSTextView)
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

            // 1. Studio-isolated Undo / Redo when no text editor is first responder
            if !isEditingText {
                if key == "z" && modifiers == [.command] {
                    if store.canUndo {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.undoLastAction()
                        }
                    }
                    return nil
                }
                if (key == "z" && modifiers == [.command, .shift])
                    || (key == "y" && modifiers == [.command]) {
                    if store.canRedo {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.redoLastAction()
                        }
                    }
                    return nil
                }
            }

            return event
        }
        #endif
    }

    func tearDown() {
        #if canImport(AppKit)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        #endif
    }
}
