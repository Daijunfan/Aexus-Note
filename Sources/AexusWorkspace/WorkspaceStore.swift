import Combine
import Foundation
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

// MARK: - Selection, Sort & Undo Banner Models

/// Active selection state inside `WorkspaceStore`: either no database selected or a specific `WorkspaceDatabase`.
public enum WorkspaceSelectionMode: Hashable, Sendable {
    case none
    case database(UUID)
}

/// Sorting criterion for database views (`List`, `Table`, `Gallery`, etc.).
public enum WorkspaceSortKey: String, CaseIterable, Identifiable, Hashable, Sendable {
    case manual
    case dueDate
    case priority
    case title
    case createdAt

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .manual: return "Manual"
        case .dueDate: return "Due Date"
        case .priority: return "Priority"
        case .title: return "Title"
        case .createdAt: return "Date Created"
        }
    }
}

/// Ephemeral toast banner surfaced after destructive or completion actions with 1-click Undo.
public struct WorkspaceUndoBanner: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let message: String
    public let canUndo: Bool

    public init(id: UUID = UUID(), message: String, canUndo: Bool = true) {
        self.id = id
        self.message = message
        self.canUndo = canUndo
    }
}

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
    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let shortDateYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    public static func formattedDueDate(
        _ date: Date,
        hasTime: Bool,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let dayLabel: String
        if calendar.isDateInToday(date) {
            dayLabel = "Today"
        } else if calendar.isDateInTomorrow(date) {
            dayLabel = "Tomorrow"
        } else if calendar.isDateInYesterday(date) {
            dayLabel = "Yesterday"
        } else if calendar.component(.year, from: date) == calendar.component(.year, from: referenceDate) {
            dayLabel = shortDateFormatter.string(from: date)
        } else {
            dayLabel = shortDateYearFormatter.string(from: date)
        }

        if hasTime {
            return "\(dayLabel), \(timeFormatter.string(from: date))"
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

// MARK: - WorkspaceStore

/// Central `@MainActor` observable store driving Kanban Boards,
/// Multi-View Databases, Undo/Redo, and bi-directional Note Checklist sync.
@MainActor
public final class WorkspaceStore: ObservableObject {
    private enum UndoActionEntry {
        case createItem(WorkspaceItem)
        case deleteItem(WorkspaceItem)
        case updateItem(before: WorkspaceItem, after: WorkspaceItem)
        case batchUpdateItems(before: [WorkspaceItem], after: [WorkspaceItem])
        case clearCompleted([WorkspaceItem])
    }

    private static let maxUndoStackDepth = 30
    private static let undoBannerAutoDismissNanoseconds: UInt64 = 4_500_000_000
    private static let transientBannerAutoDismissNanoseconds: UInt64 = 3_500_000_000

    public let repository: WorkspaceRepository

    @Published public private(set) var databases: [WorkspaceDatabase] = []
    @Published public private(set) var allItems: [WorkspaceItem] = []
    @Published public var selectedItemId: UUID? = nil
    @Published public var lastQuickAddColumnByDatabase: [UUID: UUID] = [:]

    @Published public private(set) var activeUndoBanner: WorkspaceUndoBanner? = nil
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false
    @Published public private(set) var isActiveUndoOwner: Bool = false

    @Published public var quickAddFocusRequestToken: Int = 0
    @Published public var searchFocusRequestToken: Int = 0

    @Published public var selectionMode: WorkspaceSelectionMode = .none
    @Published public var activeViewType: DatabaseViewType = .list
    @Published public var filterQuery: String = ""
    @Published public var showCompletedItems: Bool = true
    @Published public var groupByStageInList: Bool = false
    @Published public var selectedFilterPropertyId: UUID? = nil
    @Published public var selectedFilterValue: String? = nil
    @Published public var sortKey: WorkspaceSortKey = .manual
    @Published public var sortAscending: Bool = true
    @Published public var inspectedItem: WorkspaceItem? = nil

    private var undoStack: [UndoActionEntry] = []
    private var redoStack: [UndoActionEntry] = []
    private var undoBannerDismissTask: Task<Void, Never>? = nil

    /// Invoked whenever a linked workspace item's completion state flips (`noteId`, `checklistItemId`, `isCompleted`).
    public var onItemCompletionSyncedToNote: ((UUID, UUID, Bool) -> Void)?

    /// Invoked when the user clicks a linked note chip to jump directly to that note.
    public var onOpenLinkedNote: ((UUID) -> Void)?

    public init(repository: WorkspaceRepository) {
        self.repository = repository
        reloadAll()
    }

    deinit {
        undoBannerDismissTask?.cancel()
    }

    // MARK: - Computed Properties

    public var selectedDatabase: WorkspaceDatabase? {
        guard case .database(let id) = selectionMode else { return nil }
        return databases.first(where: { $0.id == id })
    }

    // MARK: - Focus Request Triggers

    public func requestQuickAddFocus() {
        quickAddFocusRequestToken &+= 1
    }

    public func requestSearchFocus() {
        searchFocusRequestToken &+= 1
    }

    /// Relinquishes Workspace Undo/Redo responder priority when prose/text editing takes over.
    public func clearActiveUndoOwner() {
        if isActiveUndoOwner {
            isActiveUndoOwner = false
        }
    }

    public func clearActiveUndoOwnership() {
        clearActiveUndoOwner()
    }

    // MARK: - Default Stage Resolution

    public func setDefaultColumn(databaseId: UUID, columnId: UUID?) {
        lastQuickAddColumnByDatabase.removeValue(forKey: databaseId)
        _ = try? repository.setDefaultNewItemColumn(databaseId: databaseId, columnId: columnId)
        reloadAll()
    }

    /// Resolves the target database for new items:
    /// `explicit` -> active `.database` selection -> `databases.first`.
    public func resolvedDefaultDatabase(explicit: WorkspaceDatabase? = nil) -> WorkspaceDatabase? {
        if let explicit {
            return databases.first(where: { $0.id == explicit.id }) ?? explicit
        }
        if case .database(let selectedId) = selectionMode,
           let selectedDb = databases.first(where: { $0.id == selectedId }) {
            return selectedDb
        }
        return databases.first
    }

    /// Resolves the default stage for new items in `database` following strict priority order:
    /// 1. Sticky session column (`lastQuickAddColumnByDatabase`)
    /// 2. Explicit per-database default stage (`isDefaultNewItemStage` via `explicitDefaultNewItemColumn`)
    /// 3. `database.defaultNewItemColumn` (`firstOpenColumn` -> `sortedColumns.first`)
    public func resolvedDefaultColumn(for database: WorkspaceDatabase) -> KanbanColumn? {
        let liveDb = databases.first(where: { $0.id == database.id }) ?? database
        let ordered = liveDb.sortedColumns

        // 1. Sticky session Quick-Add stage
        if let stickyId = lastQuickAddColumnByDatabase[liveDb.id],
           let stickyCol = ordered.first(where: { $0.id == stickyId && !$0.isCompletedStage })
                ?? ordered.first(where: { $0.id == stickyId }) {
            return stickyCol
        }

        // 2. Explicit per-database default stage (`isDefaultNewItemStage == true`)
        if let explicitDefault = liveDb.explicitDefaultNewItemColumn {
            return explicitDefault
        }

        // 3. First open column (or first column)
        return liveDb.defaultNewItemColumn
    }

    // MARK: - Loading & Selection

    public func reloadAll() {
        let fetchedDatabases = (try? repository.fetchDatabases()) ?? []
        let fetchedItems = (try? repository.fetchAllItems()) ?? []

        if databases != fetchedDatabases {
            databases = fetchedDatabases
        }
        if allItems != fetchedItems {
            allItems = fetchedItems
        }

        switch selectionMode {
        case .database(let selectedId):
            if !fetchedDatabases.contains(where: { $0.id == selectedId }) {
                if let first = fetchedDatabases.first {
                    selectionMode = .database(first.id)
                    activeViewType = first.defaultViewType
                } else {
                    selectionMode = .none
                    activeViewType = .list
                }
            }
        case .none:
            if let first = fetchedDatabases.first {
                selectionMode = .database(first.id)
                activeViewType = first.defaultViewType
            }
        }

        if let selId = selectedItemId,
           !fetchedItems.contains(where: { $0.id == selId }) {
            selectedItemId = nil
        }

        // Prune stale column IDs from session map if a database or column was deleted.
        if !lastQuickAddColumnByDatabase.isEmpty {
            let dbMap = Dictionary(uniqueKeysWithValues: fetchedDatabases.map { ($0.id, $0) })
            for (dbId, colId) in lastQuickAddColumnByDatabase {
                guard let db = dbMap[dbId],
                      db.columns.contains(where: { $0.id == colId }) else {
                    lastQuickAddColumnByDatabase.removeValue(forKey: dbId)
                    continue
                }
            }
        }

        if let currentInspected = inspectedItem {
            if let refreshed = fetchedItems.first(where: { $0.id == currentInspected.id }) {
                if refreshed != currentInspected {
                    inspectedItem = refreshed
                }
            } else {
                inspectedItem = nil
            }
        }

        if undoStack.isEmpty && redoStack.isEmpty && isActiveUndoOwner {
            isActiveUndoOwner = false
        }
    }

    public func selectDatabase(_ databaseId: UUID, viewType: DatabaseViewType? = nil) {
        selectionMode = .database(databaseId)
        let targetDb = databases.first(where: { $0.id == databaseId })
        if let viewType {
            activeViewType = viewType
        } else if let targetDb {
            activeViewType = targetDb.defaultViewType
        }

        if let propId = selectedFilterPropertyId,
           let targetDb,
           !targetDb.properties.contains(where: { $0.id == propId }) {
            selectedFilterPropertyId = nil
            selectedFilterValue = nil
        }
    }

    // MARK: - Querying & Filtering

    public func items(forDatabase databaseId: UUID, applyCurrentFilters: Bool = false) -> [WorkspaceItem] {
        var result = allItems.filter { $0.databaseId == databaseId }
        let db = databases.first(where: { $0.id == databaseId })

        if !applyCurrentFilters {
            return result.sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
        }

        if !showCompletedItems {
            result = result.filter { !$0.isCompleted }
        }

        let trimmedQuery = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            result = result.filter { item in
                matchesSearchQuery(trimmedQuery, item: item, database: db)
            }
        }

        if let propId = selectedFilterPropertyId,
           let rawVal = selectedFilterValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawVal.isEmpty {
            let schema = db?.properties.first(where: { $0.id == propId })
            result = result.filter { item in
                matchesPropertyFilter(item: item, propertyId: propId, filterValue: rawVal, schema: schema)
            }
        }

        return sortItems(result, by: sortKey, ascending: sortAscending)
    }

    public func visibleItemsForActiveDatabase() -> [WorkspaceItem] {
        switch selectionMode {
        case .none:
            return []
        case .database(let databaseId):
            return items(forDatabase: databaseId, applyCurrentFilters: true)
        }
    }

    // MARK: - Database CRUD

    @discardableResult
    public func createDatabase(
        title: String,
        icon: String = "tray.full",
        colorHex: String = "#007AFF",
        defaultView: DatabaseViewType = .board,
        folderId: UUID? = nil
    ) -> WorkspaceDatabase? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? "Untitled Database" : trimmed
        let newDatabase = WorkspaceDatabase(
            title: resolvedTitle,
            icon: icon,
            colorHex: colorHex,
            folderId: folderId,
            columns: WorkspaceDatabase.defaultColumns(),
            properties: [],
            views: WorkspaceDatabase.defaultViews(),
            defaultViewType: defaultView
        )

        guard let saved = try? repository.saveDatabase(newDatabase) else {
            return nil
        }
        reloadAll()
        return saved
    }

    public func updateDatabase(_ database: WorkspaceDatabase) {
        _ = try? repository.saveDatabase(database)
        reloadAll()
    }

    public func moveDatabase(_ databaseId: UUID, toFolder folderId: UUID?) {
        _ = try? repository.moveDatabase(id: databaseId, toFolder: folderId)
        reloadAll()
    }

    @discardableResult
    public func createDatabase(
        title: String,
        icon: String = "tray.full",
        colorHex: String = "#007AFF",
        defaultViewType: DatabaseViewType,
        folderId: UUID? = nil
    ) -> WorkspaceDatabase {
        if let created = createDatabase(title: title, icon: icon, colorHex: colorHex, defaultView: defaultViewType, folderId: folderId) {
            return created
        }
        return WorkspaceDatabase(title: title, icon: icon, colorHex: colorHex, folderId: folderId, defaultViewType: defaultViewType)
    }

    public func deleteDatabase(id: UUID) {
        try? repository.deleteDatabase(id: id)
        reloadAll()
    }

    public func deleteDatabase(_ id: UUID) {
        deleteDatabase(id: id)
    }

    // MARK: - Column CRUD

    public func addColumn(
        databaseId: UUID,
        name: String,
        colorHex: String = "#007AFF",
        wipLimit: Int? = nil,
        isCompletedStage: Bool = false,
        isDefaultNewItemStage: Bool = false
    ) {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? "New Column" : trimmed
        let nextOrder = (db.columns.map(\.sortOrder).max() ?? -1) + 1
        let normalizedWip = wipLimit.flatMap { $0 > 0 ? $0 : nil }

        var updatedColumns = db.columns
        if isDefaultNewItemStage {
            lastQuickAddColumnByDatabase.removeValue(forKey: databaseId)
            for idx in updatedColumns.indices {
                updatedColumns[idx].isDefaultNewItemStage = false
            }
        }
        updatedColumns.append(
            KanbanColumn(
                name: resolvedName,
                colorHex: colorHex,
                sortOrder: nextOrder,
                wipLimit: normalizedWip,
                isCompletedStage: isCompletedStage,
                isDefaultNewItemStage: isDefaultNewItemStage
            )
        )

        _ = try? repository.updateColumns(databaseId: databaseId, columns: updatedColumns)
        reloadAll()
    }

    public func updateColumn(databaseId: UUID, column: KanbanColumn) {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        var updatedColumns = db.columns
        guard let idx = updatedColumns.firstIndex(where: { $0.id == column.id }) else {
            return
        }

        let previousCompletionById = Dictionary(
            uniqueKeysWithValues: allItems
                .filter { $0.databaseId == databaseId }
                .map { ($0.id, $0.isCompleted) }
        )

        if updatedColumns[idx].isDefaultNewItemStage != column.isDefaultNewItemStage {
            lastQuickAddColumnByDatabase.removeValue(forKey: databaseId)
        }
        if column.isDefaultNewItemStage {
            for otherIdx in updatedColumns.indices where otherIdx != idx {
                updatedColumns[otherIdx].isDefaultNewItemStage = false
            }
        }
        updatedColumns[idx] = column
        guard let result = try? repository.updateColumnsSyncingItems(
            databaseId: databaseId,
            columns: updatedColumns
        ) else {
            return
        }

        reloadAll()

        for item in result.updatedItems {
            let didFlip = previousCompletionById[item.id].map { $0 != item.isCompleted } ?? true
            if didFlip,
               let noteId = item.linkedNoteId,
               let checklistId = item.linkedChecklistItemId {
                onItemCompletionSyncedToNote?(noteId, checklistId, item.isCompleted)
            }
        }
    }

    public func deleteColumn(databaseId: UUID, columnId: UUID) {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }
        guard db.columns.count > 1 else {
            return
        }

        let remaining = db.sortedColumns
            .filter { $0.id != columnId }
            .enumerated()
            .map { idx, col -> KanbanColumn in
                var copy = col
                copy.sortOrder = idx
                return copy
            }

        guard let fallbackColumn = remaining.first(where: { $0.isDefaultNewItemStage && !$0.isCompletedStage })
                ?? remaining.first(where: { !$0.isCompletedStage })
                ?? remaining.first else {
            return
        }

        // Reassign any items residing in the deleted column before removing it so no cards are orphaned.
        let orphanedItems = allItems.filter { $0.databaseId == databaseId && $0.columnId == columnId }
        var completionNotifications: [(UUID, UUID, Bool)] = []
        for item in orphanedItems {
            let previousCompleted = item.isCompleted
            if let moved = try? repository.moveItemToColumn(itemId: item.id, columnId: fallbackColumn.id),
               previousCompleted != moved.isCompleted,
               let noteId = moved.linkedNoteId,
               let checklistId = moved.linkedChecklistItemId {
                completionNotifications.append((noteId, checklistId, moved.isCompleted))
            }
        }

        _ = try? repository.updateColumns(databaseId: databaseId, columns: remaining)
        reloadAll()

        for (noteId, checklistId, isCompleted) in completionNotifications {
            onItemCompletionSyncedToNote?(noteId, checklistId, isCompleted)
        }
    }

    // MARK: - Property CRUD

    public func addProperty(
        databaseId: UUID,
        name: String,
        type: PropertyType,
        options: [PropertyOption] = []
    ) {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? type.displayName : trimmed
        var updatedProperties = db.properties
        updatedProperties.append(
            DatabasePropertySchema(
                name: resolvedName,
                type: type,
                options: options,
                isVisibleInTable: true,
                isVisibleInCard: false
            )
        )

        _ = try? repository.updateProperties(databaseId: databaseId, properties: updatedProperties)
        reloadAll()
    }

    public func updateProperty(databaseId: UUID, property: DatabasePropertySchema) {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        var updatedProperties = db.properties
        guard let idx = updatedProperties.firstIndex(where: { $0.id == property.id }) else {
            return
        }
        updatedProperties[idx] = property
        _ = try? repository.updateProperties(databaseId: databaseId, properties: updatedProperties)
        reloadAll()
    }

    public func deleteProperty(databaseId: UUID, propertyId: UUID) {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return
        }

        let updatedProperties = db.properties.filter { $0.id != propertyId }
        if selectedFilterPropertyId == propertyId {
            selectedFilterPropertyId = nil
            selectedFilterValue = nil
        }

        _ = try? repository.updateProperties(databaseId: databaseId, properties: updatedProperties)
        reloadAll()
    }

    // MARK: - Item CRUD, Completion Sync & Undo/Redo

    @discardableResult
    public func createItem(
        inDatabase databaseId: UUID,
        title: String,
        columnId: UUID? = nil,
        dueDate: Date? = nil,
        hasTime: Bool = false,
        priority: TaskPriority = .none,
        isFlagged: Bool = false,
        linkedNoteId: UUID? = nil,
        linkedChecklistItemId: UUID? = nil,
        forceCompleted: Bool = false,
        inheritActiveFilter: Bool = false,
        recordUndo: Bool = true
    ) -> WorkspaceItem? {
        guard let db = databases.first(where: { $0.id == databaseId })
                ?? (try? repository.fetchDatabase(id: databaseId)) else {
            return nil
        }

        let now = Date()
        let effectiveForceCompleted = forceCompleted
        let resolvedDueDate = dueDate
        let resolvedIsFlagged = isFlagged
        var initialPropertyValues: [UUID: PropertyValue] = [:]

        if inheritActiveFilter {
            if let propId = selectedFilterPropertyId,
               let rawVal = selectedFilterValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawVal.isEmpty {
                if let schema = db.properties.first(where: { $0.id == propId }),
                   let inheritedValue = Self.coercedPropertyValue(forFilter: rawVal, schema: schema) {
                    initialPropertyValues[propId] = inheritedValue
                } else {
                    selectedFilterPropertyId = nil
                    selectedFilterValue = nil
                }
            }
        }

        let explicitColumn = columnId.flatMap { cid in db.columns.first(where: { $0.id == cid }) }
        let targetColumn: KanbanColumn?
        if let explicitColumn {
            targetColumn = explicitColumn
            if !effectiveForceCompleted && !explicitColumn.isCompletedStage {
                lastQuickAddColumnByDatabase[databaseId] = explicitColumn.id
            }
        } else if effectiveForceCompleted {
            targetColumn = db.completedColumn
                ?? resolvedDefaultColumn(for: db)
                ?? db.defaultNewItemColumn
        } else {
            targetColumn = resolvedDefaultColumn(for: db)
                ?? db.defaultNewItemColumn
        }

        guard let resolvedColumn = targetColumn else {
            return nil
        }

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? "Untitled Task" : trimmed
        let nextOrder = (allItems
            .filter { $0.databaseId == databaseId && $0.columnId == resolvedColumn.id }
            .map(\.sortOrder)
            .max() ?? -1) + 1

        let resolvedIsCompleted = effectiveForceCompleted || resolvedColumn.isCompletedStage
        let resolvedCompletedAt = resolvedIsCompleted ? now : nil

        let item = WorkspaceItem(
            databaseId: databaseId,
            title: resolvedTitle,
            columnId: resolvedColumn.id,
            sortOrder: nextOrder,
            isCompleted: resolvedIsCompleted,
            completedAt: resolvedCompletedAt,
            dueDate: resolvedDueDate,
            hasTime: hasTime,
            priority: priority,
            isFlagged: resolvedIsFlagged,
            propertyValues: initialPropertyValues,
            linkedNoteId: linkedNoteId,
            linkedChecklistItemId: linkedChecklistItemId,
            createdAt: now,
            updatedAt: now
        )

        if inheritActiveFilter {
            if resolvedIsCompleted && !showCompletedItems {
                showCompletedItems = true
            }
            let trimmedQuery = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedQuery.isEmpty && !matchesSearchQuery(trimmedQuery, item: item, database: db) {
                filterQuery = ""
            }
        }

        guard let saved = try? repository.saveItem(item) else {
            return nil
        }
        reloadAll()

        if recordUndo {
            pushUndo(.createItem(saved))
        }
        return saved
    }

    public func saveItem(_ item: WorkspaceItem) {
        let existing = allItems.first(where: { $0.id == item.id })
            ?? (try? repository.fetchItem(id: item.id))
        let previousIsCompleted = existing?.isCompleted
        guard let saved = try? repository.saveItem(item) else {
            return
        }
        applySavedItem(saved)

        if let existing {
            if Self.hasMeaningfulItemChange(existing, saved) {
                pushUndo(.updateItem(before: existing, after: saved))
            }
        } else {
            pushUndo(.createItem(saved))
        }

        if let previousIsCompleted,
           previousIsCompleted != saved.isCompleted,
           let noteId = saved.linkedNoteId,
           let checklistId = saved.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, saved.isCompleted)
        }
    }

    private func applySavedItem(_ saved: WorkspaceItem) {
        if let index = allItems.firstIndex(where: { $0.id == saved.id }) {
            if allItems[index] != saved {
                allItems[index] = saved
            }
        } else {
            allItems.append(saved)
        }

        if inspectedItem?.id == saved.id, inspectedItem != saved {
            inspectedItem = saved
        }
    }

    public func deleteItem(id: UUID) {
        let existing = allItems.first(where: { $0.id == id })
            ?? (try? repository.fetchItem(id: id))
        try? repository.deleteItem(id: id)
        if inspectedItem?.id == id {
            inspectedItem = nil
        }
        if selectedItemId == id {
            selectedItemId = nil
        }
        reloadAll()

        if let existing {
            pushUndo(.deleteItem(existing))
            presentUndoBanner("Deleted \"\(Self.truncatedBannerTitle(existing.title))\"")
        }
    }

    public func toggleItemCompleted(id: UUID) {
        guard let existing = allItems.first(where: { $0.id == id })
                ?? (try? repository.fetchItem(id: id)) else {
            return
        }

        let targetCompleted = !existing.isCompleted
        guard let updated = try? repository.setItemCompleted(itemId: id, isCompleted: targetCompleted) else {
            return
        }

        reloadAll()
        if inspectedItem?.id == id {
            inspectedItem = updated
        }

        pushUndo(.updateItem(before: existing, after: updated))
        let verb = updated.isCompleted ? "Completed" : "Reopened"
        presentUndoBanner("\(verb) \"\(Self.truncatedBannerTitle(updated.title))\"")

        if let noteId = updated.linkedNoteId,
           let checklistId = updated.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    public func moveItemToColumn(itemId: UUID, columnId: UUID, sortOrder: Int? = nil) {
        let existing = allItems.first(where: { $0.id == itemId })
            ?? (try? repository.fetchItem(id: itemId))
        let previousIsCompleted = existing?.isCompleted

        guard let updated = try? repository.moveItemToColumn(
            itemId: itemId,
            columnId: columnId,
            sortOrder: sortOrder
        ) else {
            return
        }

        reloadAll()
        if inspectedItem?.id == itemId {
            inspectedItem = updated
        }

        if let existing, Self.hasMeaningfulItemChange(existing, updated) {
            pushUndo(.updateItem(before: existing, after: updated))
            if existing.columnId != updated.columnId,
               let colName = column(for: updated)?.name {
                presentUndoBanner("Moved \"\(Self.truncatedBannerTitle(updated.title))\" to \(colName)")
            }
        }

        if let previousIsCompleted,
           previousIsCompleted != updated.isCompleted,
           let noteId = updated.linkedNoteId,
           let checklistId = updated.linkedChecklistItemId {
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    public func reorderItems(databaseId: UUID, columnId: UUID, orderedItemIds: [UUID]) {
        var beforeItems: [WorkspaceItem] = []
        beforeItems.reserveCapacity(orderedItemIds.count)
        var previousStates: [UUID: Bool] = [:]
        previousStates.reserveCapacity(orderedItemIds.count)
        for itemId in orderedItemIds {
            if let existing = allItems.first(where: { $0.id == itemId }) {
                beforeItems.append(existing)
                previousStates[itemId] = existing.isCompleted
            } else if let fetched = try? repository.fetchItem(id: itemId) {
                beforeItems.append(fetched)
                previousStates[itemId] = fetched.isCompleted
            }
        }

        try? repository.reorderItems(
            databaseId: databaseId,
            columnId: columnId,
            orderedItemIds: orderedItemIds
        )
        reloadAll()

        var afterItems: [WorkspaceItem] = []
        afterItems.reserveCapacity(beforeItems.count)
        var didChangeAny = false
        for before in beforeItems {
            if let updated = allItems.first(where: { $0.id == before.id }) {
                afterItems.append(updated)
                if Self.hasMeaningfulItemChange(before, updated) {
                    didChangeAny = true
                }
            }
        }
        if didChangeAny && beforeItems.count == afterItems.count {
            pushUndo(.batchUpdateItems(before: beforeItems, after: afterItems))
        }

        for itemId in orderedItemIds {
            guard let prevCompleted = previousStates[itemId],
                  let updated = allItems.first(where: { $0.id == itemId }),
                  prevCompleted != updated.isCompleted,
                  let noteId = updated.linkedNoteId,
                  let checklistId = updated.linkedChecklistItemId else {
                continue
            }
            onItemCompletionSyncedToNote?(noteId, checklistId, updated.isCompleted)
        }
    }

    /// Reorders items in a flat ungrouped database list by assigning monotonic `sortOrder` values
    /// while preserving each item's existing Kanban stage (`columnId`) and completion state (`isCompleted`).
    public func reorderDatabaseItems(databaseId: UUID, orderedItemIds: [UUID]) {
        guard !orderedItemIds.isEmpty else { return }
        let beforeById = Dictionary(
            uniqueKeysWithValues: allItems
                .filter { $0.databaseId == databaseId }
                .map { ($0.id, $0) }
        )

        try? repository.reorderDatabaseItemsPreservingColumns(
            databaseId: databaseId,
            orderedItemIds: orderedItemIds
        )
        reloadAll()

        var changedBefore: [WorkspaceItem] = []
        var changedAfter: [WorkspaceItem] = []
        for updated in allItems where updated.databaseId == databaseId {
            if let before = beforeById[updated.id],
               Self.hasMeaningfulItemChange(before, updated) {
                changedBefore.append(before)
                changedAfter.append(updated)
            }
        }
        if !changedBefore.isEmpty && changedBefore.count == changedAfter.count {
            pushUndo(.batchUpdateItems(before: changedBefore, after: changedAfter))
        }
    }

    public func reorderItemsFlat(databaseId: UUID, orderedItemIds: [UUID]) {
        reorderDatabaseItems(databaseId: databaseId, orderedItemIds: orderedItemIds)
    }

    public func clearCompletedItems(inDatabase databaseId: UUID? = nil) {
        let targets: [WorkspaceItem]
        if let databaseId {
            targets = allItems.filter { $0.databaseId == databaseId && $0.isCompleted }
        } else {
            targets = allItems.filter(\.isCompleted)
        }
        guard !targets.isEmpty else { return }

        let targetIds = Set(targets.map(\.id))
        for item in targets {
            try? repository.deleteItem(id: item.id)
        }

        if let currentInspected = inspectedItem, targetIds.contains(currentInspected.id) {
            inspectedItem = nil
        }
        if let selId = selectedItemId, targetIds.contains(selId) {
            selectedItemId = nil
        }

        reloadAll()
        pushUndo(.clearCompleted(targets))
        let count = targets.count
        presentUndoBanner("Cleared \(count) completed item\(count == 1 ? "" : "s")")
    }

    // MARK: - Undo / Redo Stack Controls

    public func undoLastAction() {
        guard let entry = undoStack.popLast() else { return }
        dismissUndoBanner()

        switch entry {
        case .createItem(let created):
            try? repository.deleteItem(id: created.id)
            if inspectedItem?.id == created.id { inspectedItem = nil }
            if selectedItemId == created.id { selectedItemId = nil }
            reloadAll()

        case .deleteItem(let deleted):
            _ = try? repository.saveItem(deleted)
            reloadAll()

        case .updateItem(let before, let after):
            if let restored = try? repository.saveItem(before) {
                reloadAll()
                if inspectedItem?.id == restored.id {
                    inspectedItem = restored
                }
                if after.isCompleted != restored.isCompleted,
                   let noteId = restored.linkedNoteId,
                   let checklistId = restored.linkedChecklistItemId {
                    onItemCompletionSyncedToNote?(noteId, checklistId, restored.isCompleted)
                }
            }

        case .batchUpdateItems(let beforeItems, let afterItems):
            let afterCompletionById = Dictionary(uniqueKeysWithValues: afterItems.map { ($0.id, $0.isCompleted) })
            var completionCallbacks: [(UUID, UUID, Bool)] = []
            for snapshot in beforeItems {
                if let restored = try? repository.saveItem(snapshot) {
                    if let prevCompleted = afterCompletionById[restored.id],
                       prevCompleted != restored.isCompleted,
                       let noteId = restored.linkedNoteId,
                       let checklistId = restored.linkedChecklistItemId {
                        completionCallbacks.append((noteId, checklistId, restored.isCompleted))
                    }
                }
            }
            reloadAll()
            for (noteId, checklistId, completed) in completionCallbacks {
                onItemCompletionSyncedToNote?(noteId, checklistId, completed)
            }

        case .clearCompleted(let clearedItems):
            for item in clearedItems {
                _ = try? repository.saveItem(item)
            }
            reloadAll()
        }

        redoStack.append(entry)
        if redoStack.count > Self.maxUndoStackDepth {
            redoStack.removeFirst(redoStack.count - Self.maxUndoStackDepth)
        }
        isActiveUndoOwner = true
        syncUndoRedoFlags()
    }

    public func redoLastAction() {
        guard let entry = redoStack.popLast() else { return }
        dismissUndoBanner()

        switch entry {
        case .createItem(let created):
            _ = try? repository.saveItem(created)
            reloadAll()

        case .deleteItem(let deleted):
            try? repository.deleteItem(id: deleted.id)
            if inspectedItem?.id == deleted.id { inspectedItem = nil }
            if selectedItemId == deleted.id { selectedItemId = nil }
            reloadAll()

        case .updateItem(let before, let after):
            if let reapplied = try? repository.saveItem(after) {
                reloadAll()
                if inspectedItem?.id == reapplied.id {
                    inspectedItem = reapplied
                }
                if before.isCompleted != reapplied.isCompleted,
                   let noteId = reapplied.linkedNoteId,
                   let checklistId = reapplied.linkedChecklistItemId {
                    onItemCompletionSyncedToNote?(noteId, checklistId, reapplied.isCompleted)
                }
            }

        case .batchUpdateItems(let beforeItems, let afterItems):
            let beforeCompletionById = Dictionary(uniqueKeysWithValues: beforeItems.map { ($0.id, $0.isCompleted) })
            var completionCallbacks: [(UUID, UUID, Bool)] = []
            for snapshot in afterItems {
                if let reapplied = try? repository.saveItem(snapshot) {
                    if let prevCompleted = beforeCompletionById[reapplied.id],
                       prevCompleted != reapplied.isCompleted,
                       let noteId = reapplied.linkedNoteId,
                       let checklistId = reapplied.linkedChecklistItemId {
                        completionCallbacks.append((noteId, checklistId, reapplied.isCompleted))
                    }
                }
            }
            reloadAll()
            for (noteId, checklistId, completed) in completionCallbacks {
                onItemCompletionSyncedToNote?(noteId, checklistId, completed)
            }

        case .clearCompleted(let clearedItems):
            let ids = Set(clearedItems.map(\.id))
            for item in clearedItems {
                try? repository.deleteItem(id: item.id)
            }
            if let currentInspected = inspectedItem, ids.contains(currentInspected.id) {
                inspectedItem = nil
            }
            if let selId = selectedItemId, ids.contains(selId) {
                selectedItemId = nil
            }
            reloadAll()
        }

        undoStack.append(entry)
        if undoStack.count > Self.maxUndoStackDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoStackDepth)
        }
        isActiveUndoOwner = true
        syncUndoRedoFlags()
    }

    public func dismissUndoBanner() {
        undoBannerDismissTask?.cancel()
        undoBannerDismissTask = nil
        if activeUndoBanner != nil {
            activeUndoBanner = nil
        }
    }

    private func pushUndo(_ entry: UndoActionEntry) {
        undoStack.append(entry)
        if undoStack.count > Self.maxUndoStackDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoStackDepth)
        }
        redoStack.removeAll()
        isActiveUndoOwner = true
        syncUndoRedoFlags()
    }

    private func syncUndoRedoFlags() {
        let nextCanUndo = !undoStack.isEmpty
        let nextCanRedo = !redoStack.isEmpty
        if canUndo != nextCanUndo { canUndo = nextCanUndo }
        if canRedo != nextCanRedo { canRedo = nextCanRedo }
    }

    /// Displays an informational or undoable bottom banner for 3.5 seconds without modifying `undoStack`.
    public func showTransientBanner(message: String, canUndo: Bool = false) {
        undoBannerDismissTask?.cancel()
        let banner = WorkspaceUndoBanner(message: message, canUndo: canUndo)
        activeUndoBanner = banner
        let delayNs = Self.transientBannerAutoDismissNanoseconds
        undoBannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.activeUndoBanner?.id == banner.id else { return }
            self.activeUndoBanner = nil
        }
    }

    public func showTransientBanner(_ message: String) {
        showTransientBanner(message: message, canUndo: false)
    }

    private func presentUndoBanner(_ message: String) {
        undoBannerDismissTask?.cancel()
        let banner = WorkspaceUndoBanner(message: message, canUndo: true)
        activeUndoBanner = banner
        let delayNs = Self.undoBannerAutoDismissNanoseconds
        undoBannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.activeUndoBanner?.id == banner.id else { return }
            self.activeUndoBanner = nil
        }
    }

    // MARK: - Subtask Helpers

    public func addSubtask(itemId: UUID, title: String) {
        let before = allItems.first(where: { $0.id == itemId })
            ?? (try? repository.fetchItem(id: itemId))
        guard let updated = try? repository.addSubtask(itemId: itemId, title: title) else {
            return
        }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) {
            pushUndo(.updateItem(before: before, after: updated))
        }
    }

    public func toggleSubtask(itemId: UUID, subtaskId: UUID) {
        let before = allItems.first(where: { $0.id == itemId })
            ?? (try? repository.fetchItem(id: itemId))
        guard let updated = try? repository.toggleSubtask(itemId: itemId, subtaskId: subtaskId) else {
            return
        }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) {
            pushUndo(.updateItem(before: before, after: updated))
        }
    }

    public func updateSubtaskTitle(itemId: UUID, subtaskId: UUID, title: String) {
        let before = allItems.first(where: { $0.id == itemId })
            ?? (try? repository.fetchItem(id: itemId))
        guard let updated = try? repository.updateSubtaskTitle(
            itemId: itemId,
            subtaskId: subtaskId,
            title: title
        ) else {
            return
        }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) {
            pushUndo(.updateItem(before: before, after: updated))
        }
    }

    public func deleteSubtask(itemId: UUID, subtaskId: UUID) {
        let before = allItems.first(where: { $0.id == itemId })
            ?? (try? repository.fetchItem(id: itemId))
        let deletedSubtaskTitle = before?.subtasks.first(where: { $0.id == subtaskId })?.title
        guard let updated = try? repository.deleteSubtask(itemId: itemId, subtaskId: subtaskId) else {
            return
        }
        reloadAll()
        if let before, Self.hasMeaningfulItemChange(before, updated) {
            pushUndo(.updateItem(before: before, after: updated))
            if let subTitle = deletedSubtaskTitle {
                presentUndoBanner("Deleted subtask \"\(Self.truncatedBannerTitle(subTitle))\"")
            }
        }
    }

    // MARK: - Bi-Directional Note Checklist Sync

    public func syncFromNoteChecklist(noteId: UUID, checklistItemId: UUID, isCompleted: Bool) {
        _ = try? repository.syncChecklistStateFromNote(
            noteId: noteId,
            checklistItemId: checklistItemId,
            isCompleted: isCompleted
        )
        reloadAll()
    }

    // MARK: - Lookup & Inspection Helpers

    public func database(for item: WorkspaceItem) -> WorkspaceDatabase? {
        databases.first(where: { $0.id == item.databaseId })
    }

    public func column(for item: WorkspaceItem) -> KanbanColumn? {
        database(for: item)?.columns.first(where: { $0.id == item.columnId })
    }

    public func openItemDetail(_ item: WorkspaceItem) {
        inspectedItem = allItems.first(where: { $0.id == item.id }) ?? item
    }

    // MARK: - Private Filtering, Coercion & Sorting Helpers

    private static func truncatedBannerTitle(_ raw: String, maxLength: Int = 28) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxLength else { return trimmed }
        let prefix = trimmed.prefix(maxLength)
        return "\(prefix)…"
    }

    private static func hasMeaningfulItemChange(_ lhs: WorkspaceItem, _ rhs: WorkspaceItem) -> Bool {
        var normalizedRhs = rhs
        normalizedRhs.updatedAt = lhs.updatedAt
        return lhs != normalizedRhs
    }

    private static func coercedPropertyValue(
        forFilter rawFilter: String,
        schema: DatabasePropertySchema
    ) -> PropertyValue? {
        let trimmed = rawFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        switch schema.type {
        case .text:
            return .text(trimmed)

        case .url:
            return .url(trimmed)

        case .number:
            guard let parsed = Double(trimmed) else { return nil }
            return .number(parsed)

        case .checkbox:
            let lower = trimmed.lowercased()
            if ["yes", "true", "1", "checked"].contains(lower) {
                return .checkbox(true)
            }
            if ["no", "false", "0", "unchecked"].contains(lower) {
                return .checkbox(false)
            }
            return nil

        case .select:
            if let uuid = UUID(uuidString: trimmed),
               schema.options.contains(where: { $0.id == uuid }) {
                return .select(uuid)
            }
            if let option = schema.options.first(where: {
                $0.label.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                    || $0.id.uuidString.caseInsensitiveCompare(trimmed) == .orderedSame
            }) {
                return .select(option.id)
            }
            return nil

        case .multiSelect:
            if let uuid = UUID(uuidString: trimmed),
               schema.options.contains(where: { $0.id == uuid }) {
                return .multiSelect([uuid])
            }
            if let option = schema.options.first(where: {
                $0.label.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
                    || $0.id.uuidString.caseInsensitiveCompare(trimmed) == .orderedSame
            }) {
                return .multiSelect([option.id])
            }
            return nil

        case .date:
            let formatter = ISO8601DateFormatter()
            if let parsed = formatter.date(from: trimmed) {
                return .date(parsed)
            }
            return nil
        }
    }

    private func matchesSearchQuery(_ query: String, item: WorkspaceItem, database: WorkspaceDatabase?) -> Bool {
        if item.title.localizedCaseInsensitiveContains(query) { return true }
        if item.notes.localizedCaseInsensitiveContains(query) { return true }
        if item.tags.contains(where: { $0.localizedCaseInsensitiveContains(query) }) { return true }
        if item.subtasks.contains(where: { $0.title.localizedCaseInsensitiveContains(query) }) { return true }
        if let db = database {
            if db.title.localizedCaseInsensitiveContains(query) { return true }
            if let col = db.columns.first(where: { $0.id == item.columnId }),
               col.name.localizedCaseInsensitiveContains(query) {
                return true
            }
            for schema in db.properties {
                if let val = item.propertyValues[schema.id],
                   val.displayText(schema: schema).localizedCaseInsensitiveContains(query) {
                    return true
                }
            }
        }
        return false
    }

    private func matchesPropertyFilter(
        item: WorkspaceItem,
        propertyId: UUID,
        filterValue: String,
        schema: DatabasePropertySchema?
    ) -> Bool {
        let normalizedFilter = filterValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedFilter.isEmpty else { return true }

        let value = item.propertyValues[propertyId]

        let isCheckboxProperty: Bool = {
            if schema?.type == .checkbox { return true }
            if case .checkbox = value { return true }
            return false
        }()

        if isCheckboxProperty {
            let checked: Bool
            if case .checkbox(let flag) = value {
                checked = flag
            } else {
                checked = false
            }
            let lower = normalizedFilter.lowercased()
            if ["yes", "true", "1", "checked"].contains(lower) {
                return checked
            }
            if ["no", "false", "0", "unchecked"].contains(lower) {
                return !checked
            }
            return (checked ? "Yes" : "No").localizedCaseInsensitiveCompare(normalizedFilter) == .orderedSame
        }

        guard let value else {
            return false
        }

        switch value {
        case .select(let optionId):
            guard let optionId else { return false }
            if let filterUUID = UUID(uuidString: normalizedFilter) {
                return optionId == filterUUID
            }
            if optionId.uuidString.caseInsensitiveCompare(normalizedFilter) == .orderedSame {
                return true
            }
            guard let option = schema?.options.first(where: { $0.id == optionId }) else {
                return false
            }
            return option.label.localizedCaseInsensitiveCompare(normalizedFilter) == .orderedSame

        case .multiSelect(let optionIds):
            guard !optionIds.isEmpty else { return false }
            if let filterUUID = UUID(uuidString: normalizedFilter) {
                return optionIds.contains(filterUUID)
            }
            if optionIds.contains(where: { $0.uuidString.caseInsensitiveCompare(normalizedFilter) == .orderedSame }) {
                return true
            }
            guard let schema else { return false }
            return optionIds.contains { optId in
                guard let opt = schema.options.first(where: { $0.id == optId }) else { return false }
                return opt.label.localizedCaseInsensitiveCompare(normalizedFilter) == .orderedSame
            }

        case .checkbox(let checked):
            let lower = normalizedFilter.lowercased()
            if ["yes", "true", "1", "checked"].contains(lower) {
                return checked
            }
            if ["no", "false", "0", "unchecked"].contains(lower) {
                return !checked
            }
            return (checked ? "Yes" : "No").localizedCaseInsensitiveCompare(normalizedFilter) == .orderedSame

        case .text, .number, .date, .url:
            return value.displayText(schema: schema).localizedCaseInsensitiveContains(normalizedFilter)
        }
    }

    private func sortItems(
        _ items: [WorkspaceItem],
        by key: WorkspaceSortKey,
        ascending: Bool
    ) -> [WorkspaceItem] {
        items.sorted { lhs, rhs in
            switch key {
            case .manual:
                if lhs.sortOrder != rhs.sortOrder {
                    return ascending ? (lhs.sortOrder < rhs.sortOrder) : (lhs.sortOrder > rhs.sortOrder)
                }
                if lhs.createdAt != rhs.createdAt {
                    return ascending ? (lhs.createdAt < rhs.createdAt) : (lhs.createdAt > rhs.createdAt)
                }
                return lhs.id.uuidString < rhs.id.uuidString

            case .dueDate:
                switch (lhs.dueDate, rhs.dueDate) {
                case (let l?, let r?) where l != r:
                    return ascending ? (l < r) : (l > r)
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                    if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                    if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                    return lhs.id.uuidString < rhs.id.uuidString
                }

            case .priority:
                if lhs.priority != rhs.priority {
                    return ascending ? (lhs.priority < rhs.priority) : (lhs.priority > rhs.priority)
                }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString

            case .title:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame {
                    return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
                }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString

            case .createdAt:
                if lhs.createdAt != rhs.createdAt {
                    return ascending ? (lhs.createdAt < rhs.createdAt) : (lhs.createdAt > rhs.createdAt)
                }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }
    }
}
