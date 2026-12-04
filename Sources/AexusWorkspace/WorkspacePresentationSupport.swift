import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

// MARK: - Unified Design Tokens & Color Helpers

extension Color {
    /// Parses `#RGB`, `#RRGGBB`, or `#RRGGBBAA` hex strings into a SwiftUI `Color`,
    /// safely falling back to Apple Blue (`#007AFF`) for invalid inputs.
    public init(wsHex: String) {
        let trimmed = wsHex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))

        if let value = UInt64(trimmed, radix: 16) {
            switch trimmed.count {
            case 3:
                let r = Double((value >> 8) & 0xF) / 15.0
                let g = Double((value >> 4) & 0xF) / 15.0
                let b = Double(value & 0xF) / 15.0
                self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
                return
            case 6:
                let r = Double((value >> 16) & 0xFF) / 255.0
                let g = Double((value >> 8) & 0xFF) / 255.0
                let b = Double(value & 0xFF) / 255.0
                self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
                return
            case 8:
                let r = Double((value >> 24) & 0xFF) / 255.0
                let g = Double((value >> 16) & 0xFF) / 255.0
                let b = Double((value >> 8) & 0xFF) / 255.0
                let a = Double(value & 0xFF) / 255.0
                self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
                return
            default:
                break
            }
        }

        // Safe fallback to Apple Blue (#007AFF)
        self.init(.sRGB, red: 0.0, green: 0.478, blue: 1.0, opacity: 1.0)
    }
}

/// Unified Apple-grade typography, layout metrics, springs, and Light Paper / Dark Mode surface tokens
/// shared across `DatabaseStudioView`, `DatabaseListView`, and `ItemDetailSheet`.
public enum WorkspaceDesignTokens {
    // Aligned Header & Chrome Metrics
    public static let headerHeight: CGFloat = 54
    public static let filterStripHeight: CGFloat = 30
    public static let controlHeight: CGFloat = 28
    public static let pillHeight: CGFloat = 24

    // Legible 6-Step Typography Scale
    public static let pageTitle: CGFloat = 21
    public static let sheetTitle: CGFloat = 18
    public static let rowTitle: CGFloat = 15
    public static let compactRowTitle: CGFloat = 13.5
    public static let bodySecondary: CGFloat = 13
    public static let pillBadge: CGFloat = 12
    public static let pillSymbol: CGFloat = 10.5
    public static let sectionHeader: CGFloat = 12
    public static let sectionChevron: CGFloat = 10

    // Icon & Badge Metrics
    public static let pageBadgeSize: CGFloat = 30
    public static let pageBadgeCornerRadius: CGFloat = 8
    public static let pageBadgeSymbol: CGFloat = 15
    public static let headerIconButtonSize: CGFloat = 30
    public static let headerIconSymbol: CGFloat = 15
    public static let checkboxSize: CGFloat = 18
    public static let compactCheckboxSize: CGFloat = 16
    public static let cardCornerRadius: CGFloat = 10
    public static let controlCornerRadius: CGFloat = 7

    // Sidebar Base Metrics (multiply by uiZoomScale `z`)
    public static let sidebarSmartIconCircle: CGFloat = 28
    public static let sidebarSmartCount: CGFloat = 20
    public static let sidebarSmartLabel: CGFloat = 14.5
    public static let sidebarSmartCornerRadius: CGFloat = 11
    public static let sidebarDatabaseIconBox: CGFloat = 30
    public static let sidebarDatabaseTitle: CGFloat = 15
    public static let sidebarDatabaseCount: CGFloat = 13.5

    // Typography Helpers
    public static func pageTitleFont() -> Font {
        .system(size: pageTitle, weight: .bold)
    }

    public static func rowTitleFont(compact: Bool = false, weight: Font.Weight = .medium) -> Font {
        .system(size: compact ? compactRowTitle : rowTitle, weight: weight)
    }

    public static func bodySecondaryFont(weight: Font.Weight = .regular) -> Font {
        .system(size: bodySecondary, weight: weight)
    }

    public static func pillBadgeFont(weight: Font.Weight = .medium) -> Font {
        .system(size: pillBadge, weight: weight)
    }

    public static func sectionHeaderFont() -> Font {
        .system(size: sectionHeader, weight: .semibold)
    }

    // Motion Springs
    public static let microSpring: Animation = .snappy(duration: 0.22)
    public static let checkboxSpring: Animation = .spring(response: 0.26, dampingFraction: 0.72)

    // Unified Surface Colors
    public static func canvasBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#1E1E1E") : Color(wsHex: "#FFFFFF")
    }

    public static func canvas(_ scheme: ColorScheme) -> Color {
        canvasBackground(scheme)
    }

    public static func cardBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#262626") : Color(wsHex: "#FDFDFB")
    }

    public static func card(_ scheme: ColorScheme) -> Color {
        cardBackground(scheme)
    }

    public static func panelBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#232325") : Color(wsHex: "#F9F8F5")
    }

    public static func panel(_ scheme: ColorScheme) -> Color {
        panelBackground(scheme)
    }

    public static func columnBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#222224") : Color(wsHex: "#F7F6F2")
    }

    public static func column(_ scheme: ColorScheme) -> Color {
        columnBackground(scheme)
    }

    public static func subtleFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035)
    }

    public static func chipFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
    }

    public static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.05)
    }

    public static func hover(_ scheme: ColorScheme) -> Color {
        hoverFill(scheme)
    }

    public static func selectedFill(_ scheme: ColorScheme, accent: Color = .accentColor) -> Color {
        accent.opacity(scheme == .dark ? 0.20 : 0.11)
    }

    public static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    public static func strongBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.14)
    }

    public static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    public static func cardShadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.24) : Color.black.opacity(0.045)
    }

    public static let overdueColor: Color = Color(wsHex: "#FF3B30")
    public static let completedColor: Color = Color(wsHex: "#34C759")

    public static func adaptiveAccentBlue(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#0A84FF") : Color(wsHex: "#007AFF")
    }

    public static let stageColorSwatches: [(name: String, hex: String)] = [
        ("Graphite", "#8E8E93"),
        ("Ocean Blue", "#007AFF"),
        ("Amber", "#FF9500"),
        ("Royal Purple", "#AF52DE"),
        ("Forest Green", "#34C759"),
        ("Coral Red", "#FF3B30"),
        ("Rose Pink", "#FF2D55"),
        ("Teal Mint", "#00C7BE"),
        ("Indigo", "#5856D6"),
        ("Apple Gold", "#E5A900")
    ]

    public static func localizedStageColorName(_ name: String) -> String {
        switch name {
        case "Graphite": return L10n.t("石墨灰", "Graphite")
        case "Ocean Blue": return L10n.t("海洋蓝", "Ocean Blue")
        case "Amber": return L10n.t("琥珀橙", "Amber")
        case "Royal Purple": return L10n.t("皇家紫", "Royal Purple")
        case "Forest Green": return L10n.t("森林绿", "Forest Green")
        case "Coral Red": return L10n.t("珊瑚红", "Coral Red")
        case "Rose Pink": return L10n.t("玫瑰粉", "Rose Pink")
        case "Teal Mint": return L10n.t("薄荷青", "Teal Mint")
        case "Indigo": return L10n.t("靛蓝", "Indigo")
        case "Apple Gold": return L10n.t("琥珀金", "Apple Gold")
        default: return name
        }
    }
}

/// Internal Light Paper / Dark Mode surface palette scoped to `AexusWorkspace` (bridging to `WorkspaceDesignTokens`).
internal enum WorkspaceSurfacePalette {
    static func canvas(_ colorScheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.canvasBackground(colorScheme)
    }

    static func card(_ colorScheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.cardBackground(colorScheme)
    }

    static func panel(_ colorScheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.panelBackground(colorScheme)
    }

    static func column(_ colorScheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.columnBackground(colorScheme)
    }

    static func chipFill(_ colorScheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.chipFill(colorScheme)
    }

    static func hover(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035)
    }

    static func border(_ colorScheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.border(colorScheme)
    }

    static func hairline(_ colorScheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.hairline(colorScheme)
    }

    static func cardShadow(_ colorScheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.cardShadow(colorScheme)
    }

    static let stageColorSwatches: [(name: String, hex: String)] = WorkspaceDesignTokens.stageColorSwatches
}

/// Shared date formatting helpers for workspace views (cached formatters, MainActor-isolated).
@MainActor
public enum WorkspaceDateFormatting {
    private static let enShortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let zhShortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let enShortDateYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    private static let zhShortDateYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    private static let enTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    private static let zhTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    public static func formattedDueDate(
        _ date: Date,
        hasTime: Bool,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let isEn = L10n.isEnglish
        let dayLabel: String
        if calendar.isDateInToday(date) {
            dayLabel = L10n.t("今天", "Today")
        } else if calendar.isDateInTomorrow(date) {
            dayLabel = L10n.t("明天", "Tomorrow")
        } else if calendar.isDateInYesterday(date) {
            dayLabel = L10n.t("昨天", "Yesterday")
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: referenceDate) {
            dayLabel = (isEn ? enShortDateFormatter : zhShortDateFormatter).string(from: date)
        } else {
            dayLabel = (isEn ? enShortDateYearFormatter : zhShortDateYearFormatter).string(from: date)
        }

        if hasTime {
            let timeStr = (isEn ? enTimeFormatter : zhTimeFormatter).string(from: date)
            return isEn ? "\(dayLabel), \(timeStr)" : "\(dayLabel) \(timeStr)"
        }
        return dayLabel
    }
}

// MARK: - Pointing-Hand Cursor Primitive (Zero Hit-Interference, Zero Stuck Cursors)

#if canImport(AppKit)
public final class WorkspaceCursorTrackingView: NSView {
    private struct WeakOwnerRef {
        weak var view: WorkspaceCursorTrackingView?
    }

    @MainActor
    internal private(set) static var activeHoverOwners: Set<ObjectIdentifier> = []

    @MainActor
    private static var activeHoverOwnerRefs: [ObjectIdentifier: WeakOwnerRef] = [:]

    @MainActor
    private static var didInstallWindowObserver: Bool = false

    @MainActor
    internal static var activePointerOwnerIds: Set<ObjectIdentifier> {
        activeHoverOwners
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
                unregisterPointerOwnerAndRestoreIfNeeded(in: window)
            }
        }
    }

    private var trackingAreaRef: NSTrackingArea?
    private var isPointerInside: Bool = false
    private var isRegisteredInOwnerSet: Bool = false
    internal private(set) var hasEverMovedToWindow: Bool = false

    deinit {
        if isRegisteredInOwnerSet && Thread.isMainThread {
            let ownerId = ObjectIdentifier(self)
            MainActor.assumeIsolated {
                let removed = Self.activeHoverOwners.remove(ownerId) != nil
                Self.activeHoverOwnerRefs.removeValue(forKey: ownerId)
                Self.pruneStaleHoverOwners()
                if removed && Self.activeHoverOwners.isEmpty {
                    NSCursor.arrow.set()
                }
            }
        }
    }

    @MainActor
    private static func ensureWindowStateObserverInstalled() {
        guard !didInstallWindowObserver else { return }
        didInstallWindowObserver = true
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                Self.pruneStaleHoverOwnersAndSyncCursor()
            }
        }
    }

    @MainActor
    internal static func pruneStaleHoverOwners() {
        guard !activeHoverOwners.isEmpty else { return }
        var staleIds: [ObjectIdentifier] = []
        for ownerId in activeHoverOwners {
            guard let ref = activeHoverOwnerRefs[ownerId], let owner = ref.view else {
                staleIds.append(ownerId)
                continue
            }
            if !owner.isEnabled || owner.isHiddenOrHasHiddenAncestor {
                owner.isPointerInside = false
                owner.isRegisteredInOwnerSet = false
                staleIds.append(ownerId)
                continue
            }
            if let win = owner.window {
                let pointerInWindow = win.mouseLocationOutsideOfEventStream
                let pointerInOwner = owner.convert(pointerInWindow, from: nil)
                let visible = owner.visibleRect
                let containsPointer = !visible.isEmpty
                    && visible.insetBy(dx: -1, dy: -1).contains(pointerInOwner)
                let isKeyOrChildOfKey: Bool = {
                    guard let keyWin = NSApp.keyWindow else { return false }
                    var cursorWin: NSWindow? = win
                    while let candidate = cursorWin {
                        if candidate === keyWin { return true }
                        cursorWin = candidate.parent
                    }
                    return false
                }()
                let occludedByAnotherKeyWindow = (NSApp.keyWindow != nil && !isKeyOrChildOfKey)
                if !win.isVisible || win.attachedSheet != nil || occludedByAnotherKeyWindow || !containsPointer {
                    owner.isPointerInside = false
                    owner.isRegisteredInOwnerSet = false
                    staleIds.append(ownerId)
                }
            } else if owner.hasEverMovedToWindow {
                owner.isPointerInside = false
                owner.isRegisteredInOwnerSet = false
                staleIds.append(ownerId)
            }
        }
        for staleId in staleIds {
            activeHoverOwners.remove(staleId)
            activeHoverOwnerRefs.removeValue(forKey: staleId)
        }
    }

    @MainActor
    public static func pruneStaleHoverOwnersAndSyncCursor() {
        pruneStaleHoverOwners()
        if activeHoverOwners.isEmpty {
            NSCursor.arrow.set()
        } else {
            NSCursor.pointingHand.set()
        }
    }

    @MainActor
    internal func registerPointerOwner() {
        Self.ensureWindowStateObserverInstalled()
        Self.pruneStaleHoverOwners()
        isPointerInside = true
        isRegisteredInOwnerSet = true
        let ownerId = ObjectIdentifier(self)
        Self.activeHoverOwners.insert(ownerId)
        Self.activeHoverOwnerRefs[ownerId] = WeakOwnerRef(view: self)
        NSCursor.pointingHand.set()
    }

    @MainActor
    internal func unregisterPointerOwnerAndRestoreIfNeeded(in targetWindow: NSWindow? = nil) {
        isPointerInside = false
        isRegisteredInOwnerSet = false
        let ownerId = ObjectIdentifier(self)
        let removed = Self.activeHoverOwners.remove(ownerId) != nil
        Self.activeHoverOwnerRefs.removeValue(forKey: ownerId)
        let hadOtherOwnersBeforePrune = !Self.activeHoverOwners.isEmpty
        Self.pruneStaleHoverOwners()
        guard removed || hadOtherOwnersBeforePrune else { return }
        if Self.activeHoverOwners.isEmpty {
            NSCursor.arrow.set()
            (targetWindow ?? window)?.invalidateCursorRects(for: self)
        } else {
            NSCursor.pointingHand.set()
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        guard isEnabled, !bounds.isEmpty else { return }
        let targetRect = visibleRect.isEmpty ? bounds : visibleRect
        addCursorRect(targetRect, cursor: .pointingHand)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
            trackingAreaRef = nil
        }
        guard isEnabled else { return }
        let activeScope: NSTrackingArea.Options = (window?.parent != nil && window?.sheetParent == nil)
            ? .activeInActiveApp
            : .activeInKeyWindow
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .cursorUpdate, activeScope, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseEntered(with event: NSEvent) {
        if isEnabled {
            registerPointerOwner()
        }
    }

    public override func cursorUpdate(with event: NSEvent) {
        if isEnabled {
            registerPointerOwner()
        } else {
            unregisterPointerOwnerAndRestoreIfNeeded(in: window)
        }
    }

    public override func mouseExited(with event: NSEvent) {
        unregisterPointerOwnerAndRestoreIfNeeded(in: window)
    }

    public override func viewDidHide() {
        super.viewDidHide()
        unregisterPointerOwnerAndRestoreIfNeeded(in: window)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            hasEverMovedToWindow = true
        }
        updateTrackingAreas()
        if Self.activeHoverOwners.isEmpty {
            window?.invalidateCursorRects(for: self)
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if Self.activeHoverOwners.isEmpty {
            window?.invalidateCursorRects(for: self)
        }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            let previousWindow = window
            unregisterPointerOwnerAndRestoreIfNeeded(in: previousWindow)
        } else {
            hasEverMovedToWindow = true
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

internal struct WorkspaceCursorRepresentable: NSViewRepresentable {
    let enabled: Bool

    func makeNSView(context: Context) -> WorkspaceCursorTrackingView {
        let view = WorkspaceCursorTrackingView(frame: .zero)
        view.isEnabled = enabled
        return view
    }

    func updateNSView(_ nsView: WorkspaceCursorTrackingView, context: Context) {
        nsView.isEnabled = enabled
    }
}
#endif

public extension View {
    /// Displays `NSCursor.pointingHand` while hovering over interactive controls (`Button`, `Menu`, pills, checkboxes, tiles)
    /// without intercepting clicks/scrolls or leaving stuck cursors on hover-out or unmount.
    @ViewBuilder
    func workspacePointingHand(_ enabled: Bool = true) -> some View {
        #if canImport(AppKit)
        overlay(WorkspaceCursorRepresentable(enabled: enabled))
        #else
        self
        #endif
    }
}

// MARK: - CJK IME-Safe Single-Line Commit TextField

#if canImport(AppKit)
internal final class WorkspaceFocusableTextField: NSTextField {
    weak var coordinatorRef: WorkspaceCommitTextField.Coordinator?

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
/// caret-at-end focus restoration (`focusToken`), and `Esc` / `↑` / `↓` command hooks.
public struct WorkspaceCommitTextField: NSViewRepresentable {
    @Binding public var text: String
    public var placeholder: String
    public var font: NSFont
    public var textColor: NSColor?
    public var focusToken: Int
    public var onFocusChange: ((Bool) -> Void)?
    public var onMoveUp: (() -> Void)?
    public var onMoveDown: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onSubmit: () -> Void

    public init(
        text: Binding<String>,
        placeholder: String,
        font: NSFont = .systemFont(ofSize: WorkspaceDesignTokens.rowTitle, weight: .regular),
        textColor: NSColor? = nil,
        focusToken: Int = 0,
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
        self.focusToken = focusToken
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
        let textField = WorkspaceFocusableTextField(frame: .zero)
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

        // Never overwrite stringValue mid-IME composition (protects Chinese/Japanese/Korean Pinyin & candidate selection).
        // When not composing, also sync the active NSTextView field editor so clearing after Return leaves zero ghost text.
        let isComposing = Self.isComposingMarkedText(in: nsView)
        if !isComposing {
            if nsView.stringValue != text {
                nsView.stringValue = text
            }
            if let editor = nsView.currentEditor() as? NSTextView,
               editor.string != text {
                editor.string = text
                let endLocation = (text as NSString).length
                editor.selectedRange = NSRange(location: endLocation, length: 0)
                editor.undoManager?.removeAllActions()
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
        var parent: WorkspaceCommitTextField
        internal var lastHandledFocusToken: Int = 0
        internal var pendingFocusToken: Int = 0
        private var isCurrentlyFocused: Bool = false

        init(parent: WorkspaceCommitTextField) {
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

            DispatchQueue.main.async { [weak self, weak textField] in
                guard let self, let textField, let window = textField.window else { return }
                Self.focusAndPlaceCaretAtEnd(textField, in: window)
                self.notifyFocusChanged(true)
            }
        }

        internal static func focusAndPlaceCaretAtEnd(_ textField: NSTextField, in window: NSWindow) {
            let alreadyFirstResponder = (textField.currentEditor() != nil)
                && (window.firstResponder === textField.currentEditor())
            if !alreadyFirstResponder {
                window.makeFirstResponder(textField)
            }
            if let editor = textField.currentEditor() as? NSTextView,
               !editor.hasMarkedText() {
                let endLocation = (textField.stringValue as NSString).length
                editor.selectedRange = NSRange(location: endLocation, length: 0)
            }
        }

        public func controlTextDidBeginEditing(_ obj: Notification) {
            notifyFocusChanged(true)
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            guard !WorkspaceCommitTextField.isComposingMarkedText(in: textField) else { return }
            let current = textField.stringValue
            if parent.text != current {
                parent.text = current
            }
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            if let textField = obj.object as? NSTextField,
               !WorkspaceCommitTextField.isComposingMarkedText(in: textField) {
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
                        textView.undoManager?.removeAllActions()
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

