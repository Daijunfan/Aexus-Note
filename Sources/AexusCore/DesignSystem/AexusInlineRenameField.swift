import SwiftUI
import AppKit

/// Native AppKit inline rename text field with reliable post-Menu focus acquisition,
/// automatic select-all, full CJK IME protection, Return-to-commit, Escape-to-cancel,
/// and guaranteed commit-on-blur so rows can never become permanently stuck in rename mode.
public struct AexusInlineRenameField: NSViewRepresentable {
    public let initialText: String
    public let placeholder: String
    public let fontSize: CGFloat
    public let fontWeight: NSFont.Weight
    public let onCommit: (String, Bool) -> Void
    public let onCancel: (Bool) -> Void

    public init(
        initialText: String,
        placeholder: String = "",
        fontSize: CGFloat = 13.5,
        fontWeight: NSFont.Weight = .medium,
        onCommit: @escaping (String, Bool) -> Void,
        onCancel: @escaping (Bool) -> Void
    ) {
        self.initialText = initialText
        self.placeholder = placeholder
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.onCommit = onCommit
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(initialText: initialText, onCommit: onCommit, onCancel: onCancel)
    }

    public func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: initialText)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
        field.textColor = NSColor.labelColor
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderString = placeholder
        field.delegate = context.coordinator

        context.coordinator.textField = field
        context.coordinator.scheduleInitialFocusAttempts()
        return field
    }

    public func updateNSView(_ nsView: NSTextField, context: Context) {
        nsView.font = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
        nsView.placeholderString = placeholder
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
        context.coordinator.textField = nsView
        if !context.coordinator.hasFocusedOnce && !context.coordinator.didFinish {
            context.coordinator.scheduleFocusAttemptIfNeeded()
        }
    }

    public static func dismantleNSView(_ nsView: NSTextField, coordinator: Coordinator) {
        coordinator.didFinish = true
        coordinator.cancelPendingFocusAttempts()
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var textField: NSTextField?
        let initialText: String
        var onCommit: (String, Bool) -> Void
        var onCancel: (Bool) -> Void
        var hasFocusedOnce: Bool = false
        var didFinish: Bool = false
        private var hasUserEdited: Bool = false
        private var recoveredMenuBounce: Bool = false
        private let mountedAt: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
        private var focusWorkItems: [DispatchWorkItem] = []

        init(
            initialText: String,
            onCommit: @escaping (String, Bool) -> Void,
            onCancel: @escaping (Bool) -> Void
        ) {
            self.initialText = initialText
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func scheduleInitialFocusAttempts() {
            cancelPendingFocusAttempts()
            // macOS SwiftUI Menu / contextMenu teardown restores the previous first responder
            // asynchronously after the action closure runs; staggered attempts guarantee focus
            // lands cleanly once menu tracking finishes.
            let delays: [TimeInterval] = [0.0, 0.05, 0.14]
            for delay in delays {
                let item = DispatchWorkItem { [weak self] in
                    self?.focusAndSelectAllIfNeeded()
                }
                focusWorkItems.append(item)
                if delay == 0 {
                    DispatchQueue.main.async(execute: item)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
                }
            }
        }

        func scheduleFocusAttemptIfNeeded() {
            guard !didFinish, !hasFocusedOnce else { return }
            let item = DispatchWorkItem { [weak self] in
                self?.focusAndSelectAllIfNeeded()
            }
            focusWorkItems.append(item)
            DispatchQueue.main.async(execute: item)
        }

        func cancelPendingFocusAttempts() {
            for item in focusWorkItems {
                item.cancel()
            }
            focusWorkItems.removeAll()
        }

        func focusAndSelectAllIfNeeded() {
            guard !didFinish, let field = textField, let window = field.window else { return }
            if hasFocusedOnce, let editor = field.currentEditor(), window.firstResponder === editor {
                return
            }
            guard !hasFocusedOnce else { return }
            if window.makeFirstResponder(field) {
                hasFocusedOnce = true
                field.currentEditor()?.selectAll(nil)
            }
        }

        public func controlTextDidChange(_ obj: Notification) {
            hasUserEdited = true
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:))
                || commandSelector == #selector(NSResponder.insertLineBreak(_:)) {
                guard !textView.hasMarkedText() else { return false }
                guard !didFinish else { return true }
                didFinish = true
                cancelPendingFocusAttempts()
                onCommit(control.stringValue, true)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                guard !textView.hasMarkedText() else { return false }
                guard !didFinish else { return true }
                didFinish = true
                cancelPendingFocusAttempts()
                onCancel(true)
                return true
            }
            return false
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            guard !didFinish else { return }
            let elapsed = CFAbsoluteTimeGetCurrent() - mountedAt
            let eventType = NSApp.currentEvent?.type
            let isExplicitUserDismiss = eventType == .leftMouseDown
                || eventType == .leftMouseUp
                || eventType == .rightMouseDown
                || eventType == .rightMouseUp
                || eventType == .otherMouseDown
                || eventType == .otherMouseUp
                || eventType == .keyDown

            // Guard against spurious focus bounce right after a SwiftUI Menu closes.
            if elapsed < 0.20, !hasUserEdited, !recoveredMenuBounce, !isExplicitUserDismiss,
               let field = textField, let window = field.window, window.isKeyWindow {
                recoveredMenuBounce = true
                hasFocusedOnce = false
                let item = DispatchWorkItem { [weak self] in
                    self?.focusAndSelectAllIfNeeded()
                }
                focusWorkItems.append(item)
                DispatchQueue.main.async(execute: item)
                return
            }

            didFinish = true
            cancelPendingFocusAttempts()
            let value = textField?.stringValue ?? initialText
            onCommit(value, false)
        }
    }
}

/// Styled wrapper pairing `AexusInlineRenameField` with a crisp bordered input capsule.
public struct AexusStyledInlineRenameField: View {
    public let initialText: String
    public let placeholder: String
    public let fontSize: CGFloat
    public let fontWeight: NSFont.Weight
    public let accentColor: Color
    public let fillColor: Color
    public let height: CGFloat
    public let onCommit: (String, Bool) -> Void
    public let onCancel: (Bool) -> Void

    public init(
        initialText: String,
        placeholder: String = "",
        fontSize: CGFloat = 13.5,
        fontWeight: NSFont.Weight = .medium,
        accentColor: Color,
        fillColor: Color = AexusTokens.canvasPaper,
        height: CGFloat = 22,
        onCommit: @escaping (String, Bool) -> Void,
        onCancel: @escaping (Bool) -> Void
    ) {
        self.initialText = initialText
        self.placeholder = placeholder
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.accentColor = accentColor
        self.fillColor = fillColor
        self.height = height
        self.onCommit = onCommit
        self.onCancel = onCancel
    }

    public var body: some View {
        AexusInlineRenameField(
            initialText: initialText,
            placeholder: placeholder,
            fontSize: fontSize,
            fontWeight: fontWeight,
            onCommit: onCommit,
            onCancel: onCancel
        )
        .frame(height: height)
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .fill(fillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .strokeBorder(accentColor.opacity(0.9), lineWidth: 1.25)
        )
    }
}
