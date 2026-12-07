import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

extension Color {
    public init(wsHex: String) {
        let hex = wsHex.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if let v = UInt64(hex, radix: 16) {
            switch hex.count {
            case 3: self.init(.sRGB, red: Double((v >> 8) & 0xF) / 15, green: Double((v >> 4) & 0xF) / 15, blue: Double(v & 0xF) / 15, opacity: 1); return
            case 6: self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1); return
            case 8: self.init(.sRGB, red: Double((v >> 24) & 0xFF) / 255, green: Double((v >> 16) & 0xFF) / 255, blue: Double((v >> 8) & 0xFF) / 255, opacity: Double(v & 0xFF) / 255); return
            default: break
            }
        }
        self.init(.sRGB, red: 0.0, green: 0.478, blue: 1.0, opacity: 1.0)
    }
}

public enum WorkspaceDesignTokens {
    public static let headerHeight: CGFloat = 54; public static let filterStripHeight: CGFloat = 30; public static let controlHeight: CGFloat = 28; public static let pillHeight: CGFloat = 24
    public static let pageTitle: CGFloat = 21; public static let sheetTitle: CGFloat = 18; public static let rowTitle: CGFloat = 15; public static let compactRowTitle: CGFloat = 13.5
    public static let bodySecondary: CGFloat = 13; public static let pillBadge: CGFloat = 12; public static let pillSymbol: CGFloat = 10.5; public static let sectionHeader: CGFloat = 12
    public static let sectionChevron: CGFloat = 10; public static let pageBadgeSize: CGFloat = 30; public static let pageBadgeCornerRadius: CGFloat = 8; public static let pageBadgeSymbol: CGFloat = 15
    public static let headerIconButtonSize: CGFloat = 30; public static let headerIconSymbol: CGFloat = 15; public static let checkboxSize: CGFloat = 18; public static let compactCheckboxSize: CGFloat = 16
    public static let cardCornerRadius: CGFloat = 10; public static let controlCornerRadius: CGFloat = 7
    public static let sidebarSmartIconCircle: CGFloat = 28; public static let sidebarSmartCount: CGFloat = 20; public static let sidebarSmartLabel: CGFloat = 14.5; public static let sidebarSmartCornerRadius: CGFloat = 11
    public static let sidebarDatabaseIconBox: CGFloat = 30; public static let sidebarDatabaseTitle: CGFloat = 15; public static let sidebarDatabaseCount: CGFloat = 13.5

    public static func pageTitleFont() -> Font { .system(size: pageTitle, weight: .bold) }
    public static func rowTitleFont(compact: Bool = false, weight: Font.Weight = .medium) -> Font { .system(size: compact ? compactRowTitle : rowTitle, weight: weight) }
    public static func bodySecondaryFont(weight: Font.Weight = .regular) -> Font { .system(size: bodySecondary, weight: weight) }
    public static func pillBadgeFont(weight: Font.Weight = .medium) -> Font { .system(size: pillBadge, weight: weight) }
    public static func sectionHeaderFont() -> Font { .system(size: sectionHeader, weight: .semibold) }

    public static let microSpring: Animation = .snappy(duration: 0.22)
    public static let checkboxSpring: Animation = .spring(response: 0.26, dampingFraction: 0.72)

    public static func canvasBackground(_ s: ColorScheme) -> Color { s == .dark ? Color(wsHex: "#1E1E1E") : Color(wsHex: "#FFFFFF") }
    public static func canvas(_ s: ColorScheme) -> Color { canvasBackground(s) }
    public static func cardBackground(_ s: ColorScheme) -> Color { s == .dark ? Color(wsHex: "#262626") : Color(wsHex: "#FDFDFB") }
    public static func card(_ s: ColorScheme) -> Color { cardBackground(s) }
    public static func panelBackground(_ s: ColorScheme) -> Color { s == .dark ? Color(wsHex: "#232325") : Color(wsHex: "#F9F8F5") }
    public static func panel(_ s: ColorScheme) -> Color { panelBackground(s) }
    public static func columnBackground(_ s: ColorScheme) -> Color { s == .dark ? Color(wsHex: "#222224") : Color(wsHex: "#F7F6F2") }
    public static func column(_ s: ColorScheme) -> Color { columnBackground(s) }
    public static func subtleFill(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035) }
    public static func chipFill(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045) }
    public static func hoverFill(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.05) }
    public static func hover(_ s: ColorScheme) -> Color { hoverFill(s) }
    public static func selectedFill(_ s: ColorScheme, accent: Color = .accentColor) -> Color { accent.opacity(s == .dark ? 0.20 : 0.11) }
    public static func border(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    public static func strongBorder(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.14) }
    public static func hairline(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06) }
    public static func cardShadow(_ s: ColorScheme) -> Color { s == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.045) }
    public static let overdueColor = Color(wsHex: "#FF3B30"); public static let completedColor = Color(wsHex: "#34C759")
    public static func adaptiveAccentBlue(_ s: ColorScheme) -> Color { s == .dark ? Color(wsHex: "#0A84FF") : Color(wsHex: "#007AFF") }

    public static let stageColorSwatches: [(name: String, hex: String)] = [
        ("Graphite", "#8E8E93"), ("Ocean Blue", "#007AFF"), ("Amber", "#FF9500"), ("Royal Purple", "#AF52DE"), ("Forest Green", "#34C759"),
        ("Coral Red", "#FF3B30"), ("Rose Pink", "#FF2D55"), ("Teal Mint", "#00C7BE"), ("Indigo", "#5856D6"), ("Apple Gold", "#E5A900")
    ]
    private static let stageColorNamesZh: [String: String] = [
        "Graphite": "石墨灰", "Ocean Blue": "海洋蓝", "Amber": "琥珀橙", "Royal Purple": "皇家紫", "Forest Green": "森林绿",
        "Coral Red": "珊瑚红", "Rose Pink": "玫瑰粉", "Teal Mint": "薄荷青", "Indigo": "靛蓝", "Apple Gold": "琥珀金"
    ]
    public static func localizedStageColorName(_ name: String) -> String { stageColorNamesZh[name].map { L10n.t($0, name) } ?? name }
}

internal enum WorkspaceSurfacePalette {
    static func canvas(_ s: ColorScheme) -> Color { WorkspaceDesignTokens.canvasBackground(s) }
    static func card(_ s: ColorScheme) -> Color { WorkspaceDesignTokens.cardBackground(s) }
    static func panel(_ s: ColorScheme) -> Color { WorkspaceDesignTokens.panelBackground(s) }
    static func column(_ s: ColorScheme) -> Color { WorkspaceDesignTokens.columnBackground(s) }
    static func chipFill(_ s: ColorScheme) -> Color { WorkspaceDesignTokens.chipFill(s) }
    static func hover(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035) }
    static func border(_ s: ColorScheme) -> Color { WorkspaceDesignTokens.border(s) }
    static func hairline(_ s: ColorScheme) -> Color { WorkspaceDesignTokens.hairline(s) }
    static func cardShadow(_ s: ColorScheme) -> Color { WorkspaceDesignTokens.cardShadow(s) }
    static let stageColorSwatches = WorkspaceDesignTokens.stageColorSwatches
}

@MainActor
public enum WorkspaceDateFormatting {
    private static func fmt(_ locale: String, _ format: String? = nil, timeStyle: DateFormatter.Style = .none) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: locale)
        if let format { f.dateFormat = format } else { f.timeStyle = timeStyle; f.dateStyle = .none }
        return f
    }
    private static let enShort = fmt("en_US_POSIX", "MMM d"); private static let zhShort = fmt("zh_Hans", "M月d日")
    private static let enYear = fmt("en_US_POSIX", "MMM d, yyyy"); private static let zhYear = fmt("zh_Hans", "yyyy年M月d日")
    private static let enTime = fmt("en_US", timeStyle: .short); private static let zhTime = fmt("zh_Hans", "HH:mm")

    public static func formattedDueDate(_ date: Date, hasTime: Bool, referenceDate: Date = Date(), calendar: Calendar = .current) -> String {
        let isEn = L10n.isEnglish
        let day: String
        if calendar.isDateInToday(date) { day = L10n.t("今天", "Today") }
        else if calendar.isDateInTomorrow(date) { day = L10n.t("明天", "Tomorrow") }
        else if calendar.isDateInYesterday(date) { day = L10n.t("昨天", "Yesterday") }
        else if calendar.component(.year, from: date) == calendar.component(.year, from: referenceDate) { day = (isEn ? enShort : zhShort).string(from: date) }
        else { day = (isEn ? enYear : zhYear).string(from: date) }
        guard hasTime else { return day }
        let t = (isEn ? enTime : zhTime).string(from: date)
        return isEn ? "\(day), \(t)" : "\(day) \(t)"
    }
}

#if canImport(AppKit)
public final class WorkspaceCursorTrackingView: NSView {
    private struct WeakOwnerRef { weak var view: WorkspaceCursorTrackingView? }
    @MainActor internal private(set) static var activeHoverOwners: Set<ObjectIdentifier> = []
    @MainActor private static var activeHoverOwnerRefs: [ObjectIdentifier: WeakOwnerRef] = [:]
    @MainActor private static var didInstallWindowObserver = false
    @MainActor internal static var activePointerOwnerIds: Set<ObjectIdentifier> { activeHoverOwners }

    var isEnabled: Bool = true {
        didSet {
            guard oldValue != isEnabled else { return }
            updateTrackingAreas()
            if isEnabled { if Self.activeHoverOwners.isEmpty { window?.invalidateCursorRects(for: self) } }
            else { unregisterPointerOwnerAndRestoreIfNeeded(in: window) }
        }
    }
    private var trackingAreaRef: NSTrackingArea?; private var isPointerInside = false; private var isRegisteredInOwnerSet = false
    internal private(set) var hasEverMovedToWindow = false

    deinit {
        if isRegisteredInOwnerSet && Thread.isMainThread {
            let id = ObjectIdentifier(self)
            MainActor.assumeIsolated {
                let removed = Self.activeHoverOwners.remove(id) != nil; Self.activeHoverOwnerRefs.removeValue(forKey: id); Self.pruneStaleHoverOwners()
                if removed && Self.activeHoverOwners.isEmpty { NSCursor.arrow.set() }
            }
        }
    }

    @MainActor private static func ensureWindowStateObserverInstalled() {
        guard !didInstallWindowObserver else { return }; didInstallWindowObserver = true
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.pruneStaleHoverOwnersAndSyncCursor() }
        }
    }

    @MainActor internal static func pruneStaleHoverOwners() {
        guard !activeHoverOwners.isEmpty else { return }
        var staleIds: [ObjectIdentifier] = []
        for id in activeHoverOwners {
            guard let owner = activeHoverOwnerRefs[id]?.view else { staleIds.append(id); continue }
            var stale = !owner.isEnabled || owner.isHiddenOrHasHiddenAncestor
            if !stale, let win = owner.window {
                let pt = owner.convert(win.mouseLocationOutsideOfEventStream, from: nil)
                let contains = !owner.visibleRect.isEmpty && owner.visibleRect.insetBy(dx: -1, dy: -1).contains(pt)
                var w: NSWindow? = win; var isKeyOrChild = false
                if let keyWin = NSApp.keyWindow { while let c = w { if c === keyWin { isKeyOrChild = true; break }; w = c.parent } }
                stale = !win.isVisible || win.attachedSheet != nil || (NSApp.keyWindow != nil && !isKeyOrChild) || !contains
            } else if !stale && owner.hasEverMovedToWindow { stale = true }
            if stale { owner.isPointerInside = false; owner.isRegisteredInOwnerSet = false; staleIds.append(id) }
        }
        for id in staleIds { activeHoverOwners.remove(id); activeHoverOwnerRefs.removeValue(forKey: id) }
    }

    @MainActor public static func pruneStaleHoverOwnersAndSyncCursor() {
        pruneStaleHoverOwners(); (activeHoverOwners.isEmpty ? NSCursor.arrow : NSCursor.pointingHand).set()
    }

    @MainActor internal func registerPointerOwner() {
        Self.ensureWindowStateObserverInstalled(); Self.pruneStaleHoverOwners(); isPointerInside = true; isRegisteredInOwnerSet = true
        let id = ObjectIdentifier(self); Self.activeHoverOwners.insert(id); Self.activeHoverOwnerRefs[id] = WeakOwnerRef(view: self)
        NSCursor.pointingHand.set()
    }

    @MainActor internal func unregisterPointerOwnerAndRestoreIfNeeded(in targetWindow: NSWindow? = nil) {
        isPointerInside = false; isRegisteredInOwnerSet = false; let id = ObjectIdentifier(self)
        let removed = Self.activeHoverOwners.remove(id) != nil; Self.activeHoverOwnerRefs.removeValue(forKey: id)
        let hadOthers = !Self.activeHoverOwners.isEmpty; Self.pruneStaleHoverOwners()
        guard removed || hadOthers else { return }
        if Self.activeHoverOwners.isEmpty { NSCursor.arrow.set(); (targetWindow ?? window)?.invalidateCursorRects(for: self) }
        else { NSCursor.pointingHand.set() }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    public override func resetCursorRects() {
        super.resetCursorRects(); guard isEnabled, !bounds.isEmpty else { return }
        addCursorRect(visibleRect.isEmpty ? bounds : visibleRect, cursor: .pointingHand)
    }
    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing); trackingAreaRef = nil }
        guard isEnabled else { return }
        let scope: NSTrackingArea.Options = (window?.parent != nil && window?.sheetParent == nil) ? .activeInActiveApp : .activeInKeyWindow
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, scope, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area); trackingAreaRef = area
    }
    public override func mouseEntered(with event: NSEvent) { if isEnabled { registerPointerOwner() } }
    public override func cursorUpdate(with event: NSEvent) { isEnabled ? registerPointerOwner() : unregisterPointerOwnerAndRestoreIfNeeded(in: window) }
    public override func mouseExited(with event: NSEvent) { unregisterPointerOwnerAndRestoreIfNeeded(in: window) }
    public override func viewDidHide() { super.viewDidHide(); unregisterPointerOwnerAndRestoreIfNeeded(in: window) }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); if window != nil { hasEverMovedToWindow = true }; updateTrackingAreas()
        if Self.activeHoverOwners.isEmpty { window?.invalidateCursorRects(for: self) }
    }
    public override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); if Self.activeHoverOwners.isEmpty { window?.invalidateCursorRects(for: self) } }
    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { unregisterPointerOwnerAndRestoreIfNeeded(in: window) } else { hasEverMovedToWindow = true }
        super.viewWillMove(toWindow: newWindow)
    }
}

internal struct WorkspaceCursorRepresentable: NSViewRepresentable {
    let enabled: Bool
    func makeNSView(context: Context) -> WorkspaceCursorTrackingView { let v = WorkspaceCursorTrackingView(frame: .zero); v.isEnabled = enabled; return v }
    func updateNSView(_ nsView: WorkspaceCursorTrackingView, context: Context) { nsView.isEnabled = enabled }
}
#endif

public extension View {
    @ViewBuilder func workspacePointingHand(_ enabled: Bool = true) -> some View {
        #if canImport(AppKit)
        overlay(WorkspaceCursorRepresentable(enabled: enabled))
        #else
        self
        #endif
    }
}

#if canImport(AppKit)
internal final class WorkspaceFocusableTextField: NSTextField {
    weak var coordinatorRef: WorkspaceCommitTextField.Coordinator?
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { coordinatorRef?.notifyFocusChanged(true) }; return ok }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { coordinatorRef?.fulfillPendingFocusIfNeeded(on: self) } }
}

public struct WorkspaceCommitTextField: NSViewRepresentable {
    @Binding public var text: String; public var placeholder: String; public var font: NSFont; public var textColor: NSColor?; public var focusToken: Int
    public var onFocusChange: ((Bool) -> Void)?; public var onMoveUp: (() -> Void)?; public var onMoveDown: (() -> Void)?; public var onCancel: (() -> Void)?; public var onSubmit: () -> Void

    public init(
        text: Binding<String>, placeholder: String, font: NSFont = .systemFont(ofSize: WorkspaceDesignTokens.rowTitle, weight: .regular),
        textColor: NSColor? = nil, focusToken: Int = 0, onFocusChange: ((Bool) -> Void)? = nil,
        onMoveUp: (() -> Void)? = nil, onMoveDown: (() -> Void)? = nil, onCancel: (() -> Void)? = nil, onSubmit: @escaping () -> Void
    ) {
        self._text = text; self.placeholder = placeholder; self.font = font; self.textColor = textColor; self.focusToken = focusToken
        self.onFocusChange = onFocusChange; self.onMoveUp = onMoveUp; self.onMoveDown = onMoveDown; self.onCancel = onCancel; self.onSubmit = onSubmit
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> NSTextField {
        let tf = WorkspaceFocusableTextField(frame: .zero)
        tf.delegate = context.coordinator; tf.coordinatorRef = context.coordinator
        tf.isBordered = false; tf.isBezeled = false; tf.drawsBackground = false; tf.focusRingType = .none
        tf.usesSingleLineMode = true; tf.lineBreakMode = .byClipping; tf.cell?.wraps = false; tf.cell?.isScrollable = true
        tf.placeholderString = placeholder; tf.font = font; tf.textColor = textColor ?? .labelColor; tf.stringValue = text
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if focusToken > 0 { context.coordinator.pendingFocusToken = focusToken }
        return tf
    }

    public func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.placeholderString != placeholder { nsView.placeholderString = placeholder }
        if nsView.font != font { nsView.font = font }
        let targetColor = textColor ?? .labelColor; if nsView.textColor != targetColor { nsView.textColor = targetColor }
        if !Self.isComposingMarkedText(in: nsView) {
            if nsView.stringValue != text { nsView.stringValue = text }
            if let editor = nsView.currentEditor() as? NSTextView, editor.string != text {
                editor.string = text; editor.selectedRange = NSRange(location: (text as NSString).length, length: 0); editor.undoManager?.removeAllActions()
            }
        }
        if focusToken > 0 && focusToken != context.coordinator.lastHandledFocusToken {
            context.coordinator.pendingFocusToken = focusToken; context.coordinator.fulfillPendingFocusIfNeeded(on: nsView)
        }
    }

    internal static func isComposingMarkedText(in textField: NSTextField) -> Bool { (textField.currentEditor() as? NSTextView)?.hasMarkedText() == true }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: WorkspaceCommitTextField
        internal var lastHandledFocusToken = 0; internal var pendingFocusToken = 0; private var isCurrentlyFocused = false
        init(parent: WorkspaceCommitTextField) { self.parent = parent }

        internal func notifyFocusChanged(_ focused: Bool) { guard isCurrentlyFocused != focused else { return }; isCurrentlyFocused = focused; parent.onFocusChange?(focused) }
        internal func fulfillPendingFocusIfNeeded(on textField: NSTextField) {
            let requested = pendingFocusToken
            guard requested > 0, requested != lastHandledFocusToken, textField.window != nil else { return }
            lastHandledFocusToken = requested
            DispatchQueue.main.async { [weak self, weak textField] in
                guard let self, let textField, let window = textField.window else { return }
                Self.focusAndPlaceCaretAtEnd(textField, in: window); self.notifyFocusChanged(true)
            }
        }
        internal static func focusAndPlaceCaretAtEnd(_ textField: NSTextField, in window: NSWindow) {
            if textField.currentEditor() == nil || window.firstResponder !== textField.currentEditor() { window.makeFirstResponder(textField) }
            if let editor = textField.currentEditor() as? NSTextView, !editor.hasMarkedText() {
                editor.selectedRange = NSRange(location: (textField.stringValue as NSString).length, length: 0)
            }
        }
        public func controlTextDidBeginEditing(_ obj: Notification) { notifyFocusChanged(true) }
        public func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField, !WorkspaceCommitTextField.isComposingMarkedText(in: tf) else { return }
            if parent.text != tf.stringValue { parent.text = tf.stringValue }
        }
        public func controlTextDidEndEditing(_ obj: Notification) {
            if let tf = obj.object as? NSTextField, !WorkspaceCommitTextField.isComposingMarkedText(in: tf), parent.text != tf.stringValue { parent.text = tf.stringValue }
            notifyFocusChanged(false)
        }
        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() { return false }
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                let attached = (control.currentEditor() === textView); let committed = attached ? textView.string : control.stringValue
                if parent.text != committed { parent.text = committed }
                parent.onSubmit()
                let post = parent.text
                if !textView.hasMarkedText() {
                    if control.stringValue != post { control.stringValue = post }
                    if attached && textView.string != post {
                        textView.string = post; textView.selectedRange = NSRange(location: (post as NSString).length, length: 0); textView.undoManager?.removeAllActions()
                    }
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)): if let cb = parent.onCancel { cb(); return true }; return false
            case #selector(NSResponder.moveUp(_:)): if let cb = parent.onMoveUp { cb(); return true }; return false
            case #selector(NSResponder.moveDown(_:)): if let cb = parent.onMoveDown { cb(); return true }; return false
            default: return false
            }
        }
    }
}
#endif
