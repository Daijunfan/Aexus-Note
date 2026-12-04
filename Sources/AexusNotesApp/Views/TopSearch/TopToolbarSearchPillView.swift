import SwiftUI
import AppKit
import AexusCore

// MARK: - Omni-Search Categories & Shared Presentation Controller

/// Cross-studio search scope categories for `GlobalOmniSearchOverlay`.
public enum OmniSearchCategory: String, CaseIterable, Identifiable, Sendable {
    case all
    case notes
    case study
    case workspace
    case canvas
    case commands
    case attachments

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return L10n.t("全部", "All")
        case .notes: return L10n.t("笔记", "Notes")
        case .study: return L10n.t("阅读", "Reader")
        case .workspace: return L10n.t("空间", "Workspace")
        case .canvas: return L10n.t("画板", "Pad")
        case .commands: return L10n.t("命令", "Commands")
        case .attachments: return L10n.t("附件", "Attachments")
        }
    }

    public var systemImage: String {
        switch self {
        case .all: return "sparkles"
        case .notes: return "doc.text"
        case .study: return "book.pages"
        case .workspace: return "square.grid.2x2"
        case .canvas: return "scribble.variable"
        case .commands: return "command"
        case .attachments: return "paperclip"
        }
    }
}

/// Lightweight `@MainActor` coordinator driving the Top Toolbar Omni-Search Pill,
/// `GlobalOmniSearchOverlay`, and global `⌘K` (when no editor text is selected) / `⇧⌘F` shortcuts.
@MainActor
public final class GlobalOmniSearchController: ObservableObject {
    public static let shared = GlobalOmniSearchController()

    @Published public var isPresented: Bool = false
    @Published public var activeCategory: OmniSearchCategory = .all
    @Published public var initialSeedQuery: String? = nil
    @Published public var focusToken: UUID = UUID()

    private var keyMonitor: Any?
    private weak var monitoredAppState: AppState?

    public init() {}

    public func present(
        initialQuery: String? = nil,
        category: OmniSearchCategory? = nil,
        appState: AppState? = nil
    ) {
        let resolvedApp = appState ?? monitoredAppState
        if let resolvedApp {
            monitoredAppState = resolvedApp
            resolvedApp.studyStore.bootstrapIfNeeded()
            resolvedApp.blockWorkspaceStore.bootstrapIfNeeded()
            resolvedApp.mindMapStore.bootstrapIfNeeded()
            resolvedApp.drawioStore.bootstrapIfNeeded()
            if resolvedApp.sidebarStore.isShortcutCheatSheetPresented {
                resolvedApp.sidebarStore.isShortcutCheatSheetPresented = false
            }
            if !resolvedApp.sidebarStore.isGlobalSearchPresented {
                resolvedApp.sidebarStore.isGlobalSearchPresented = true
            }
        }
        if let category {
            activeCategory = category
        } else if activeCategory == .commands {
            activeCategory = .all
        }
        if let initialQuery {
            initialSeedQuery = initialQuery
        } else if let resolvedApp,
                  resolvedApp.sidebarStore.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(">") {
            resolvedApp.sidebarStore.searchQuery = ""
        }
        focusToken = UUID()
        withAnimation(AexusMotion.panelSpring) {
            isPresented = true
        }
    }

    public func dismiss() {
        if activeCategory == .commands {
            activeCategory = .all
        }
        if let monitoredAppState,
           monitoredAppState.sidebarStore.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(">") {
            monitoredAppState.sidebarStore.searchQuery = ""
        }
        if monitoredAppState?.sidebarStore.isGlobalSearchPresented == true {
            withAnimation(AexusMotion.snappySpring) {
                monitoredAppState?.sidebarStore.isGlobalSearchPresented = false
            }
        }
        guard isPresented else { return }
        withAnimation(AexusMotion.snappySpring) {
            isPresented = false
        }
    }

    public func toggle(appState: AppState? = nil) {
        let resolvedApp = appState ?? monitoredAppState
        if isPresented || resolvedApp?.sidebarStore.isGlobalSearchPresented == true {
            dismiss()
        } else {
            present(appState: resolvedApp)
        }
    }

    /// Installs a single idempotent local key monitor for `⇧⌘F` and `⌘K` (respecting Draw.io node selection, editable text selection, and Onboarding/Sheets).
    public func installShortcutMonitorIfNeeded(appState: AppState) {
        monitoredAppState = appState
        guard keyMonitor == nil else { return }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let lowerChars = event.charactersIgnoringModifiers?.lowercased() ?? ""

            // Never steal shortcuts while onboarding or a modal sheet is active
            if self.monitoredAppState?.sidebarStore.isOnboardingPresented == true {
                return event
            }
            if NSApp.keyWindow?.attachedSheet != nil {
                return event
            }

            // 1. ⇧⌘F -> Always toggle / focus Global Omni-Search in all-notes scope
            let isShiftCmdF = (flags == [.command, .shift]) && (lowerChars == "f" || event.keyCode == 3)
            if isShiftCmdF {
                guard !Self.isResponderComposingIME() else { return event }
                if self.isPresented || self.monitoredAppState?.sidebarStore.isGlobalSearchPresented == true {
                    self.dismiss()
                } else if let app = self.monitoredAppState {
                    app.presentGlobalSearch(allNotesScope: true)
                } else {
                    self.present()
                }
                return nil
            }

            // 2. ⌘K -> Toggle Global Omni-Search when NO Draw.io shape or editable NSTextView range is selected
            let isCmdK = (flags == [.command]) && (lowerChars == "k" || event.keyCode == 40)
            if isCmdK {
                guard !Self.isResponderComposingIME() else { return event }
                if !self.isPresented && self.monitoredAppState?.sidebarStore.isGlobalSearchPresented != true {
                    if let app = self.monitoredAppState,
                       app.sidebarStore.centerMode == .drawioStudio,
                       app.drawioStore.canvasController.selectionCount > 0 {
                        // Let ⌘K pass through to Draw.io "Edit Link" on selected shape
                        return event
                    }
                    if Self.hasActiveEditableTextSelection() {
                        // Let ⌘K pass through to Rich Text "Add Inline Link…" when text is highlighted
                        return event
                    }
                }
                if let app = self.monitoredAppState {
                    app.toggleGlobalSearch()
                } else {
                    self.toggle()
                }
                return nil
            }

            return event
        }
    }

    public func removeShortcutMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private static func isResponderComposingIME() -> Bool {
        (NSApp.keyWindow?.firstResponder as? any NSTextInputClient)?.hasMarkedText() == true
    }

    private static func hasActiveEditableTextSelection() -> Bool {
        guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
              tv.isEditable,
              !tv.isFieldEditor else {
            return false
        }
        return tv.selectedRange().length > 0
    }
}

// MARK: - Top Toolbar Frosted-Glass Omni-Search Pill (`TopToolbarSearchPillView`)

/// Commercial-grade Apple Sequoia frosted-glass search capsule placed in the main window toolbar.
/// Displays `🔍 搜索笔记、画布与文献… ⌘K` when idle, and surfaces live query + match count + 1-click clear when active.
public struct TopToolbarSearchPillView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var controller: GlobalOmniSearchController
    @ObservedObject private var l10n = AexusLocalization.shared
    private let externalBinding: Binding<Bool>?
    private let onActivateOverride: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false
    @State private var isClearHovered: Bool = false

    public init(
        appState: AppState,
        controller: GlobalOmniSearchController? = nil,
        onActivate: (() -> Void)? = nil
    ) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._controller = ObservedObject(wrappedValue: controller ?? .shared)
        self.externalBinding = nil
        self.onActivateOverride = onActivate
    }

    public init(
        appState: AppState,
        isPresented: Binding<Bool>
    ) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._controller = ObservedObject(wrappedValue: GlobalOmniSearchController.shared)
        self.externalBinding = isPresented
        self.onActivateOverride = nil
    }

    private var isOverlayPresented: Bool {
        externalBinding?.wrappedValue ?? (controller.isPresented || sidebarStore.isGlobalSearchPresented)
    }

    private var trimmedActiveQuery: String {
        sidebarStore.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activeFilterCount: Int {
        sidebarStore.activeSearchFilters.count
    }

    private var hasActiveSearchState: Bool {
        !trimmedActiveQuery.isEmpty || activeFilterCount > 0
    }

    private var activeSummaryLabel: String {
        if !trimmedActiveQuery.isEmpty {
            return trimmedActiveQuery
        }
        return L10n.t(
            "已筛选 \(activeFilterCount) 项",
            "\(activeFilterCount) \(activeFilterCount == 1 ? "filter" : "filters")"
        )
    }

    public var body: some View {
        let _ = l10n.language
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor
        let activeCount = sidebarStore.searchResults.count
        let highlighted = isOverlayPresented || hasActiveSearchState
        let scale = min(1.12, max(0.95, sidebarStore.uiZoomScale))

        HStack(spacing: 6) {
            Button {
                triggerOpenSearch()
            } label: {
                ViewThatFits(in: .horizontal) {
                    pillLabelContent(
                        placeholder: L10n.t("搜索笔记、画板与文献…", "Search notes, Pad & Reader…"),
                        accentColor: accentColor,
                        accessibleAccent: accessibleAccent,
                        activeCount: activeCount,
                        highlighted: highlighted,
                        scale: scale,
                        minWidth: round(218 * scale),
                        maxWidth: round(268 * scale),
                        showShortcutBadge: true
                    )

                    pillLabelContent(
                        placeholder: L10n.t("搜索…", "Search…"),
                        accentColor: accentColor,
                        accessibleAccent: accessibleAccent,
                        activeCount: activeCount,
                        highlighted: highlighted,
                        scale: scale,
                        minWidth: round(146 * scale),
                        maxWidth: round(184 * scale),
                        showShortcutBadge: true
                    )

                    pillLabelContent(
                        placeholder: L10n.t("搜索", "Search"),
                        accentColor: accentColor,
                        accessibleAccent: accessibleAccent,
                        activeCount: activeCount,
                        highlighted: highlighted,
                        scale: scale,
                        minWidth: round(84 * scale),
                        maxWidth: round(132 * scale),
                        showShortcutBadge: false
                    )
                }
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.975, cornerRadius: 14))
            .aexusPointingHand()
            .help(L10n.t("全局搜索笔记、超级阅读器、多维空间与 Pad 画板 (⌘K / ⌘O / ⇧⌘F)", "Search notes, Super Reader, Workspace & Pad (⌘K / ⌘O / ⇧⌘F)"))
            .accessibilityLabel(L10n.t("全局搜索", "Global Search"))

            if hasActiveSearchState {
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        appState.clearSearch()
                        controller.initialSeedQuery = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5 * scale, weight: .medium))
                        .foregroundStyle(isClearHovered ? AexusTokens.primaryInk : AexusTokens.tertiaryInk)
                        .animation(AexusMotion.microHover, value: isClearHovered)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 7)
                .onHover { isClearHovered = $0 }
                .aexusPointingHand()
                .help(L10n.t("清除当前搜索与筛选", "Clear search and filters"))
                .accessibilityLabel(L10n.t("清除当前搜索与筛选", "Clear search and filters"))
            }
        }
        .frame(height: round(28 * scale))
        .background(
            ZStack {
                Capsule(style: .continuous)
                    .fill(.regularMaterial)
                Capsule(style: .continuous)
                    .fill(
                        highlighted
                            ? accentColor.opacity(colorScheme == .dark ? 0.14 : 0.09)
                            : (isHovered
                                ? AexusTokens.hoverFill
                                : AexusTokens.subtleControlFill.opacity(colorScheme == .dark ? 0.56 : 0.72))
                    )
            }
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    isOverlayPresented
                        ? accentColor.opacity(0.68)
                        : (isHovered || hasActiveSearchState
                            ? accentColor.opacity(0.38)
                            : AexusTokens.glassBorder),
                    lineWidth: isOverlayPresented ? 1.15 : 0.8
                )
        )
        .shadow(
            color: Color.black.opacity(isHovered || isOverlayPresented ? 0.07 : 0.025),
            radius: isHovered || isOverlayPresented ? 5 : 2,
            x: 0,
            y: 1
        )
        .animation(AexusMotion.microHover, value: isHovered)
        .animation(AexusMotion.snappySpring, value: isOverlayPresented)
        .animation(AexusMotion.snappySpring, value: hasActiveSearchState)
        .onHover { hovering in
            isHovered = hovering
        }
        .onAppear {
            controller.installShortcutMonitorIfNeeded(appState: appState)
        }
    }

    @ViewBuilder
    private func pillLabelContent(
        placeholder: String,
        accentColor: Color,
        accessibleAccent: Color,
        activeCount: Int,
        highlighted: Bool,
        scale: CGFloat,
        minWidth: CGFloat,
        maxWidth: CGFloat,
        showShortcutBadge: Bool
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5 * scale, weight: highlighted ? .semibold : .medium))
                .foregroundStyle(
                    highlighted || isHovered
                        ? accessibleAccent
                        : AexusTokens.secondaryInk
                )

            Text(hasActiveSearchState ? activeSummaryLabel : placeholder)
                .font(.system(size: 12.5 * scale, weight: hasActiveSearchState ? .semibold : .regular))
                .foregroundStyle(hasActiveSearchState ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                .lineLimit(1)

            Spacer(minLength: 4)

            if hasActiveSearchState {
                Text("\(activeCount)")
                    .font(.system(size: 10.5 * scale, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accessibleAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(accentColor.opacity(0.16))
                    )
            } else if showShortcutBadge {
                AexusKbdBadge("⌘K", fontSize: 10 * scale)
                    .padding(.trailing, 3)
            }
        }
        .padding(.leading, showShortcutBadge ? 10 : 8.5)
        .padding(.trailing, hasActiveSearchState ? 2 : (showShortcutBadge ? 5 : 8))
        .frame(minWidth: minWidth, maxWidth: maxWidth, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func triggerOpenSearch() {
        if let onActivateOverride {
            onActivateOverride()
            return
        }
        if let externalBinding {
            withAnimation(AexusMotion.panelSpring) {
                externalBinding.wrappedValue = true
            }
            return
        }
        controller.present(appState: appState)
    }
}
