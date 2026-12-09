import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

private func resignWorkspaceFirstResponder() {
    #if canImport(AppKit)
    NSApp.keyWindow?.makeFirstResponder(nil)
    #endif
}

private func makeLocaleFormatter(_ localeId: String, _ format: String) -> DateFormatter {
    let f = DateFormatter(); f.locale = Locale(identifier: localeId); f.dateFormat = format; return f
}

public extension WorkspaceDesignTokens {
    static let accentBlue: Color = Color(wsHex: "#007AFF")
    static func resolvedDropdownAccent(_ accent: Color, scheme: ColorScheme) -> Color { accent == accentBlue ? adaptiveAccentBlue(scheme) : accent }
    static func adaptiveOverdueColor(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(wsHex: "#FF453A") : overdueColor }
    static func adaptiveCompletedColor(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(wsHex: "#30D158") : completedColor }
}

internal struct WorkspaceNaturalMaxWidthLayout: Layout {
    let maxWidth: CGFloat, anchor: UnitPoint
    init(maxWidth: CGFloat, anchor: UnitPoint = .leading) { self.maxWidth = maxWidth; self.anchor = anchor }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let sub = subviews.first else { return .zero }
        let targetW = min(sub.sizeThatFits(.unspecified).width, min(proposal.width ?? maxWidth, maxWidth))
        let fitted = sub.sizeThatFits(ProposedViewSize(width: targetW, height: proposal.height))
        return CGSize(width: min(fitted.width, targetW), height: fitted.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: anchor, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

public extension View {
    func workspacePillMaxWidth(_ maxWidth: CGFloat) -> some View { WorkspaceNaturalMaxWidthLayout(maxWidth: maxWidth, anchor: .topLeading) { self } }
}

internal extension View {
    func workspaceNaturalMaxWidth(_ maxWidth: CGFloat) -> some View { WorkspaceNaturalMaxWidthLayout(maxWidth: maxWidth) { self } }
}

private struct WorkspaceBoundedMenuLayout: Layout {
    let minWidth: CGFloat, maxWidth: CGFloat, maxHeight: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let sub = subviews.first else { return .zero }
        let maxW = max(minWidth, maxWidth)
        let resW = min(max((proposal.width?.isFinite == true) ? proposal.width! : sub.sizeThatFits(.unspecified).width, minWidth), maxW)
        let resH = (proposal.height?.isFinite == true) ? min(proposal.height!, maxHeight) : maxHeight
        let fitted = sub.sizeThatFits(ProposedViewSize(width: resW, height: resH))
        return CGSize(width: min(max(fitted.width, minWidth), maxW), height: min(fitted.height, resH))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

// MARK: - 1. WorkspacePopoverDropdown

public struct WorkspacePopoverDropdown<Trigger: View, MenuContent: View>: View {
    private let externalIsPresented: Binding<Bool>?
    @State private var internalPresented = false
    public let arrowEdge: Edge, minMenuWidth: CGFloat, maxMenuWidth: CGFloat, maxMenuHeight: CGFloat, resignFirstResponderOnOpen: Bool
    private let trigger: (_ isOpen: Bool) -> Trigger, content: (_ dismiss: @escaping () -> Void) -> MenuContent
    @Environment(\.colorScheme) private var colorScheme

    public init(isPresented: Binding<Bool>, arrowEdge: Edge = .bottom, minMenuWidth: CGFloat = 180, maxMenuWidth: CGFloat = 280, maxMenuHeight: CGFloat = 560, resignFirstResponderOnOpen: Bool = true, @ViewBuilder trigger: @escaping (_ isOpen: Bool) -> Trigger, @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> MenuContent) {
        self.externalIsPresented = isPresented; self.arrowEdge = arrowEdge; self.minMenuWidth = minMenuWidth; self.maxMenuWidth = maxMenuWidth; self.maxMenuHeight = maxMenuHeight; self.resignFirstResponderOnOpen = resignFirstResponderOnOpen; self.trigger = trigger; self.content = content
    }
    public init(arrowEdge: Edge = .bottom, minMenuWidth: CGFloat = 180, maxMenuWidth: CGFloat = 280, maxMenuHeight: CGFloat = 560, resignFirstResponderOnOpen: Bool = true, @ViewBuilder trigger: @escaping (_ isOpen: Bool) -> Trigger, @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> MenuContent) {
        self.externalIsPresented = nil; self.arrowEdge = arrowEdge; self.minMenuWidth = minMenuWidth; self.maxMenuWidth = maxMenuWidth; self.maxMenuHeight = maxMenuHeight; self.resignFirstResponderOnOpen = resignFirstResponderOnOpen; self.trigger = trigger; self.content = content
    }

    private var activeBinding: Binding<Bool> { externalIsPresented ?? $internalPresented }

    public var body: some View {
        Button {
            let nextOpen = !activeBinding.wrappedValue
            if nextOpen && resignFirstResponderOnOpen { resignWorkspaceFirstResponder() }
            activeBinding.wrappedValue = nextOpen
        } label: { trigger(activeBinding.wrappedValue) }
        .buttonStyle(.plain).workspacePointingHand()
        .background(
            WorkspaceCustomFloatingMenuAnchor(
                isPresented: activeBinding,
                arrowEdge: arrowEdge,
                minMenuWidth: minMenuWidth,
                maxMenuWidth: maxMenuWidth,
                maxMenuHeight: maxMenuHeight,
                colorScheme: colorScheme,
                menuBuilder: { dismiss, resolvedMaxHeight in
                    AnyView(menuCard(dismiss: dismiss, resolvedMaxHeight: resolvedMaxHeight))
                }
            )
        )
    }

    private func menuCard(dismiss: @escaping () -> Void, resolvedMaxHeight: CGFloat) -> some View {
        let surface = NotionSurfaceStyle.cardBackground(colorScheme)
        let radius: CGFloat = 10
        return WorkspaceBoundedMenuLayout(minWidth: minMenuWidth, maxWidth: maxMenuWidth, maxHeight: resolvedMaxHeight) {
            ViewThatFits(in: .vertical) {
                menuStack(dismiss: dismiss)
                ScrollView(.vertical, showsIndicators: true) { menuStack(dismiss: dismiss) }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(surface)
        )
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(NotionSurfaceStyle.border(colorScheme), lineWidth: 0.85)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.14), radius: 14, x: 0, y: 6)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.05), radius: 2.5, x: 0, y: 1)
        .padding(18)
    }

    private func menuStack(dismiss: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) { content(dismiss) }.padding(5).frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if canImport(AppKit)
/// Custom borderless floating menu panel (zero macOS native NSPopover pill/arrow chrome).
private struct WorkspaceCustomFloatingMenuAnchor: NSViewRepresentable {
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let minMenuWidth: CGFloat
    let maxMenuWidth: CGFloat
    let maxMenuHeight: CGFloat
    let colorScheme: ColorScheme
    let menuBuilder: (_ dismiss: @escaping () -> Void, _ resolvedMaxHeight: CGFloat) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.anchorView = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.anchorView = nsView
        if isPresented {
            context.coordinator.showOrUpdatePanel()
        } else {
            context.coordinator.closePanel()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.closePanel()
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: WorkspaceCustomFloatingMenuAnchor
        weak var anchorView: NSView?
        private var panel: NSPanel?
        private var hostingView: NSHostingView<AnyView>?
        private var localClickMonitor: Any?
        private var globalClickMonitor: Any?
        private var keyMonitor: Any?
        private var resizeObserver: NSObjectProtocol?

        init(parent: WorkspaceCustomFloatingMenuAnchor) {
            self.parent = parent
        }

        func showOrUpdatePanel() {
            guard let anchor = anchorView, let parentWindow = anchor.window else { return }
            let visible = (parentWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let effectiveMaxHeight = min(parent.maxMenuHeight, max(240, visible.height - 56))
            let dismissAction: () -> Void = { [weak self] in
                self?.closePanel()
                if self?.parent.isPresented == true {
                    self?.parent.isPresented = false
                }
            }
            let root = AnyView(
                parent.menuBuilder(dismissAction, effectiveMaxHeight)
                    .environment(\.colorScheme, parent.colorScheme)
            )

            if let panel, let hostingView {
                let appearance = NSAppearance(named: parent.colorScheme == .dark ? .darkAqua : .aqua)
                hostingView.appearance = appearance
                panel.appearance = appearance
                hostingView.rootView = root
                let fit = hostingView.fittingSize
                if fit.width > 10 && fit.height > 10 {
                    let resolvedSize = NSSize(
                        width: max(parent.minMenuWidth + 36, min(parent.maxMenuWidth + 36, fit.width)),
                        height: max(48, min(effectiveMaxHeight + 36, fit.height))
                    )
                    let frame = computeFrame(anchor: anchor, parentWindow: parentWindow, contentSize: resolvedSize)
                    panel.setFrame(frame, display: true)
                }
                return
            }

            let hv = NSHostingView(rootView: root)
            hv.appearance = NSAppearance(named: parent.colorScheme == .dark ? .darkAqua : .aqua)
            let fitSize = hv.fittingSize
            let resolvedSize = NSSize(
                width: max(parent.minMenuWidth + 36, min(parent.maxMenuWidth + 36, fitSize.width)),
                height: max(48, min(effectiveMaxHeight + 36, fitSize.height))
            )
            let frame = computeFrame(anchor: anchor, parentWindow: parentWindow, contentSize: resolvedSize)

            let p = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .popUpMenu
            p.isMovable = false
            p.hidesOnDeactivate = true
            p.appearance = hv.appearance
            p.contentView = hv
            parentWindow.addChildWindow(p, ordered: .above)
            p.orderFront(nil)

            self.panel = p
            self.hostingView = hv
            installDismissMonitors(panel: p, anchor: anchor)
        }

        private func computeFrame(anchor: NSView, parentWindow: NSWindow, contentSize: NSSize) -> NSRect {
            let shadowInset: CGFloat = 18
            let gap: CGFloat = 4
            let anchorInWin = anchor.convert(anchor.bounds, to: nil)
            let anchorScreen = parentWindow.convertToScreen(anchorInWin)
            let visible = (parentWindow.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var originX: CGFloat
            var originY: CGFloat
            switch parent.arrowEdge {
            case .trailing:
                originX = anchorScreen.maxX + gap - shadowInset
                originY = anchorScreen.maxY - (contentSize.height - shadowInset)
            case .leading:
                originX = anchorScreen.minX - gap - (contentSize.width - shadowInset)
                originY = anchorScreen.maxY - (contentSize.height - shadowInset)
            case .top:
                originX = anchorScreen.minX - shadowInset
                originY = anchorScreen.maxY + gap - shadowInset
            case .bottom:
                originX = anchorScreen.minX - shadowInset
                originY = anchorScreen.minY - gap - (contentSize.height - shadowInset)
            }

            // Flip horizontally if overflowing right edge
            if originX + contentSize.width - shadowInset > visible.maxX - 8 {
                if parent.arrowEdge == .trailing {
                    originX = anchorScreen.minX - gap - (contentSize.width - shadowInset)
                } else {
                    originX = visible.maxX - 8 - (contentSize.width - shadowInset)
                }
            }
            if originX + shadowInset < visible.minX + 8 {
                originX = visible.minX + 8 - shadowInset
            }

            // Flip vertically if overflowing bottom or top edge
            if originY + shadowInset < visible.minY + 8 {
                if parent.arrowEdge == .bottom {
                    originY = anchorScreen.maxY + gap - shadowInset
                } else {
                    originY = visible.minY + 8 - shadowInset
                }
            }
            if originY + contentSize.height - shadowInset > visible.maxY - 8 {
                originY = visible.maxY - 8 - (contentSize.height - shadowInset)
            }

            return NSRect(origin: NSPoint(x: round(originX), y: round(originY)), size: contentSize)
        }

        private func installDismissMonitors(panel: NSPanel, anchor: NSView) {
            removeDismissMonitors()
            localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, let panel = self.panel else { return event }
                if event.window === panel {
                    let cardRect = panel.contentView?.bounds.insetBy(dx: 14, dy: 14) ?? .zero
                    if cardRect.contains(event.locationInWindow) { return event }
                }
                if let win = event.window, let anchor = self.anchorView, win === anchor.window {
                    let ptInAnchor = anchor.convert(event.locationInWindow, from: nil)
                    if anchor.bounds.contains(ptInAnchor) { return event }
                }
                self.closePanel()
                if self.parent.isPresented { self.parent.isPresented = false }
                return event
            }
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.closePanel()
                    if self.parent.isPresented { self.parent.isPresented = false }
                }
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.panel != nil, event.keyCode == 53 else { return event }
                self.closePanel()
                if self.parent.isPresented { self.parent.isPresented = false }
                return nil
            }
            if let parentWindow = anchor.window {
                resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: parentWindow, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.panel != nil else { return }
                        self.closePanel()
                        if self.parent.isPresented { self.parent.isPresented = false }
                    }
                }
            }
        }

        private func removeDismissMonitors() {
            if let m = localClickMonitor { NSEvent.removeMonitor(m); localClickMonitor = nil }
            if let m = globalClickMonitor { NSEvent.removeMonitor(m); globalClickMonitor = nil }
            if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
            if let o = resizeObserver { NotificationCenter.default.removeObserver(o); resizeObserver = nil }
        }

        func closePanel() {
            removeDismissMonitors()
            if let panel {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
            panel = nil
            hostingView = nil
        }
    }
}
#endif

// MARK: - 2. WorkspaceDropdownRow, SectionHeader & Divider

public struct WorkspaceDropdownRow: View {
    public let title: String, subtitle: String?, systemImage: String?, dotColor: Color?, iconColor: Color?, trailingBadge: String?, trailingBadgeColor: Color?
    public let isSelected: Bool, isDestructive: Bool, isDisabled: Bool, accentColor: Color, action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    public init(title: String, subtitle: String? = nil, systemImage: String? = nil, dotColor: Color? = nil, iconColor: Color? = nil, trailingBadge: String? = nil, trailingBadgeColor: Color? = nil, isSelected: Bool = false, isDestructive: Bool = false, isDisabled: Bool = false, accentColor: Color = WorkspaceDesignTokens.accentBlue, action: @escaping () -> Void) {
        self.title = title; self.subtitle = subtitle; self.systemImage = systemImage; self.dotColor = dotColor; self.iconColor = iconColor; self.trailingBadge = trailingBadge; self.trailingBadgeColor = trailingBadgeColor; self.isSelected = isSelected; self.isDestructive = isDestructive; self.isDisabled = isDisabled; self.accentColor = accentColor; self.action = action
    }

    public var body: some View {
        let accent = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        let destructive = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
        Button { guard !isDisabled else { return }; resignWorkspaceFirstResponder(); action() } label: {
            HStack(spacing: 8) {
                if dotColor != nil || systemImage != nil {
                    Group {
                        if let dotColor { Circle().fill(dotColor).frame(width: 8, height: 8).overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)) }
                        else if let systemImage { Image(systemName: systemImage).font(.system(size: 12.5, weight: .medium)).foregroundStyle(isDestructive ? destructive : (iconColor ?? (isSelected ? accent : .secondary))) }
                    }.frame(width: 16, height: 16)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title).font(.system(size: 13, weight: isSelected ? .semibold : .medium)).foregroundStyle(isDestructive ? destructive : .primary).lineLimit(1).layoutPriority(1)
                    if let subtitle, !subtitle.isEmpty { Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                }.layoutPriority(1)
                Spacer(minLength: 8)
                if let trailingBadge, !trailingBadge.isEmpty {
                    Text(trailingBadge).font(.system(size: 10.5, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(trailingBadgeColor ?? .secondary).padding(.horizontal, 5.5).padding(.vertical, 1.5)
                        .background((trailingBadgeColor?.opacity(colorScheme == .dark ? 0.20 : 0.12)) ?? WorkspaceDesignTokens.subtleFill(colorScheme), in: Capsule(style: .continuous))
                        .fixedSize(horizontal: true, vertical: false)
                }
                if isSelected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(isDestructive ? destructive : accent).fixedSize() }
            }
            .padding(.horizontal, 9).padding(.vertical, 5).frame(minHeight: 30).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(rowFill(accent: accent, destructive: destructive)))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain).disabled(isDisabled).opacity(isDisabled ? 0.45 : 1.0).workspacePointingHand(!isDisabled)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { isHovering = h } }
    }

    private func rowFill(accent: Color, destructive: Color) -> Color {
        guard !isDisabled else { return .clear }
        if isHovering { return isDestructive ? destructive.opacity(0.12) : (isSelected ? accent.opacity(0.14) : WorkspaceDesignTokens.hoverFill(colorScheme)) }
        return (isSelected && !isDestructive) ? accent.opacity(colorScheme == .dark ? 0.10 : 0.065) : .clear
    }
}

public struct WorkspaceDropdownSectionHeader: View {
    public let title: String
    public init(_ title: String) { self.title = title }
    public init(title: String) { self.title = title }
    public var body: some View {
        Text(title).textCase(.uppercase).font(.system(size: 10.5, weight: .semibold)).tracking(0.5)
            .foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.top, 5).padding(.bottom, 2)
    }
}

public struct WorkspaceDropdownDivider: View {
    @Environment(\.colorScheme) private var colorScheme
    public init() {}
    public var body: some View {
        Rectangle().fill(NotionSurfaceStyle.border(colorScheme).opacity(0.75)).frame(height: 0.75).frame(maxWidth: .infinity).padding(.horizontal, 6).padding(.vertical, 4)
    }
}

// MARK: - 3. WorkspaceSelectOption & WorkspaceSelectDropdown

public struct WorkspaceSelectOption<Value: Hashable>: Identifiable {
    public let id: Value
    public var value: Value { id }
    public let title: String, subtitle: String?, systemImage: String?, dotColor: Color?, iconColor: Color?, trailingBadge: String?, trailingBadgeColor: Color?
    public let isDividerBefore: Bool, sectionTitle: String?, isDestructive: Bool, isDisabled: Bool

    public init(value: Value, title: String, subtitle: String? = nil, systemImage: String? = nil, dotColor: Color? = nil, iconColor: Color? = nil, trailingBadge: String? = nil, trailingBadgeColor: Color? = nil, isDividerBefore: Bool = false, sectionTitle: String? = nil, isDestructive: Bool = false, isDisabled: Bool = false) {
        self.id = value; self.title = title; self.subtitle = subtitle; self.systemImage = systemImage; self.dotColor = dotColor; self.iconColor = iconColor; self.trailingBadge = trailingBadge; self.trailingBadgeColor = trailingBadgeColor; self.isDividerBefore = isDividerBefore; self.sectionTitle = sectionTitle; self.isDestructive = isDestructive; self.isDisabled = isDisabled
    }
    public init(id: Value, title: String, subtitle: String? = nil, systemImage: String? = nil, dotColor: Color? = nil, iconColor: Color? = nil, trailingBadge: String? = nil, trailingBadgeColor: Color? = nil, isDividerBefore: Bool = false, sectionTitle: String? = nil, isDestructive: Bool = false, isDisabled: Bool = false) {
        self.init(value: id, title: title, subtitle: subtitle, systemImage: systemImage, dotColor: dotColor, iconColor: iconColor, trailingBadge: trailingBadge, trailingBadgeColor: trailingBadgeColor, isDividerBefore: isDividerBefore, sectionTitle: sectionTitle, isDestructive: isDestructive, isDisabled: isDisabled)
    }
}

public enum WorkspaceDropdownTriggerStyle: Equatable, Sendable {
    case pill(height: CGFloat = 26), field(height: CGFloat = 28), compactHeader
    public static var pill: WorkspaceDropdownTriggerStyle { .pill(height: 26) }
    public static var field: WorkspaceDropdownTriggerStyle { .field(height: 28) }
}

public struct WorkspaceSelectDropdown<Value: Hashable>: View {
    @Binding public var selection: Value
    public let options: [WorkspaceSelectOption<Value>], style: WorkspaceDropdownTriggerStyle, placeholder: String, fallbackSystemImage: String?
    public let tintColor: Color?, textColor: Color?, accentColor: Color, fillsWidth: Bool, searchablePlaceholder: String?
    public let minMenuWidth: CGFloat, maxMenuWidth: CGFloat, maxMenuHeight: CGFloat, arrowEdge: Edge, onSelect: ((Value) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isPresented = false
    @State private var isTriggerHovered = false
    @State private var searchQuery = ""
    @FocusState private var isSearchFieldFocused: Bool

    public init(selection: Binding<Value>, options: [WorkspaceSelectOption<Value>], style: WorkspaceDropdownTriggerStyle = .field(height: 28), placeholder: String = L10n.t("选择…", "Select…"), fallbackSystemImage: String? = nil, tintColor: Color? = nil, textColor: Color? = nil, accentColor: Color = WorkspaceDesignTokens.accentBlue, fillsWidth: Bool = false, searchablePlaceholder: String? = nil, minMenuWidth: CGFloat = 188, maxMenuWidth: CGFloat = 300, maxMenuHeight: CGFloat = 320, arrowEdge: Edge = .bottom, onSelect: ((Value) -> Void)? = nil) {
        self._selection = selection; self.options = options; self.style = style; self.placeholder = placeholder; self.fallbackSystemImage = fallbackSystemImage; self.tintColor = tintColor; self.textColor = textColor; self.accentColor = accentColor; self.fillsWidth = fillsWidth; self.searchablePlaceholder = searchablePlaceholder; self.minMenuWidth = minMenuWidth; self.maxMenuWidth = maxMenuWidth; self.maxMenuHeight = maxMenuHeight; self.arrowEdge = arrowEdge; self.onSelect = onSelect
    }

    private var selectedOption: WorkspaceSelectOption<Value>? { options.first { $0.id == selection } }
    private var resolvedPlaceholder: String { placeholder == "Select…" ? L10n.t("选择…", "Select…") : placeholder }
    private var trimmedQuery: String { searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filteredOptions: [WorkspaceSelectOption<Value>] {
        guard !trimmedQuery.isEmpty else { return options }
        return options.filter { $0.title.localizedCaseInsensitiveContains(trimmedQuery) || ($0.subtitle?.localizedCaseInsensitiveContains(trimmedQuery) ?? false) || ($0.sectionTitle?.localizedCaseInsensitiveContains(trimmedQuery) ?? false) }
    }

    public var body: some View {
        let accent = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        WorkspacePopoverDropdown(isPresented: $isPresented, arrowEdge: arrowEdge, minMenuWidth: minMenuWidth, maxMenuWidth: maxMenuWidth, maxMenuHeight: maxMenuHeight) { isOpen in
            triggerView(isOpen: isOpen, accent: accent).onHover { h in withAnimation(.easeOut(duration: 0.14)) { isTriggerHovered = h } }
        } content: { dismiss in
            if let sp = searchablePlaceholder, !sp.isEmpty, options.count > 6 { searchBar(placeholder: sp, accent: accent); WorkspaceDropdownDivider() }
            let visible = filteredOptions
            if visible.isEmpty {
                Text(L10n.t("无匹配选项", "No matching options")).font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 14).padding(.horizontal, 10)
            } else {
                let filtering = !trimmedQuery.isEmpty
                ForEach(Array(visible.enumerated()), id: \.element.id) { idx, opt in
                    if !filtering {
                        if opt.isDividerBefore && idx > 0 { WorkspaceDropdownDivider() }
                        if let sec = opt.sectionTitle, !sec.isEmpty { WorkspaceDropdownSectionHeader(sec) }
                    }
                    WorkspaceDropdownRow(title: opt.title, subtitle: opt.subtitle, systemImage: opt.systemImage, dotColor: opt.dotColor, iconColor: opt.iconColor,
                                         trailingBadge: opt.trailingBadge, trailingBadgeColor: opt.trailingBadgeColor, isSelected: opt.id == selection,
                                         isDestructive: opt.isDestructive, isDisabled: opt.isDisabled, accentColor: accent) {
                        selection = opt.value; onSelect?(opt.value); dismiss()
                    }
                }
            }
        }
        .onChange(of: isPresented) { _, open in if !open && !searchQuery.isEmpty { searchQuery = "" } }
    }

    private func searchBar(placeholder: String, accent: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium)).foregroundStyle(isSearchFieldFocused ? accent : .secondary)
            TextField(placeholder, text: $searchQuery).textFieldStyle(.plain).font(.system(size: 12.5)).focused($isSearchFieldFocused)
            if !searchQuery.isEmpty {
                Button { searchQuery = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11.5)).foregroundStyle(.secondary) }.buttonStyle(.plain).workspacePointingHand()
            }
        }
        .padding(.horizontal, 8).frame(height: 27)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(NotionSurfaceStyle.subtleFill(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isSearchFieldFocused ? accent : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.75))
        .padding(.horizontal, 2).padding(.top, 2)
    }

    @ViewBuilder
    private func triggerView(isOpen: Bool, accent: Color) -> some View {
        let titleText = selectedOption?.title ?? resolvedPlaceholder, active = isOpen || isTriggerHovered
        switch style {
        case .pill(let height):
            let tint = tintColor ?? selectedOption?.dotColor ?? selectedOption?.iconColor
            let fg: Color = textColor ?? tint ?? (selectedOption != nil ? .primary : .secondary)
            let fill = tint.map { $0.opacity(colorScheme == .dark ? (active ? 0.26 : 0.18) : (active ? 0.20 : 0.12)) } ?? (active ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.chipFill(colorScheme))
            let stroke = tint.map { $0.opacity(colorScheme == .dark ? (isOpen ? 0.42 : 0.28) : (isOpen ? 0.30 : 0.16)) } ?? (isOpen ? accent.opacity(0.55) : WorkspaceDesignTokens.border(colorScheme))
            HStack(spacing: 5) {
                leadingIcon(size: 11, dotSize: 6.5, defaultColor: fg)
                Text(titleText).font(WorkspaceDesignTokens.pillBadgeFont(weight: selectedOption != nil ? .medium : .regular)).foregroundStyle(fg).lineLimit(1)
                if fillsWidth { Spacer(minLength: 4) }
                chevron(isOpen: isOpen, color: fg.opacity(0.85))
            }
            .padding(.horizontal, 9).frame(height: height).frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
            .background(fill, in: Capsule(style: .continuous)).overlay(Capsule(style: .continuous).strokeBorder(stroke, lineWidth: 0.75)).contentShape(Capsule(style: .continuous))

        case .field(let height):
            let r = WorkspaceDesignTokens.controlCornerRadius
            HStack(spacing: 7) {
                leadingIcon(size: 12, dotSize: 7.5, defaultColor: selectedOption?.iconColor ?? tintColor ?? .secondary)
                Text(titleText).font(.system(size: 13, weight: selectedOption != nil ? .medium : .regular)).foregroundStyle(textColor ?? (selectedOption != nil ? .primary : .secondary)).lineLimit(1)
                Spacer(minLength: fillsWidth ? 8 : 4)
                chevron(isOpen: isOpen, color: isOpen ? accent : .secondary)
            }
            .padding(.horizontal, 10).frame(height: height).frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(active ? NotionSurfaceStyle.hoverFill(colorScheme) : NotionSurfaceStyle.subtleFill(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(isOpen ? accent : (isTriggerHovered ? NotionSurfaceStyle.strongBorder(colorScheme) : NotionSurfaceStyle.border(colorScheme)), lineWidth: isOpen ? 1.0 : 0.75))
            .background(RoundedRectangle(cornerRadius: r + 1.5, style: .continuous).stroke(isOpen ? accent.opacity(colorScheme == .dark ? 0.22 : 0.14) : .clear, lineWidth: 2.5))
            .contentShape(RoundedRectangle(cornerRadius: r, style: .continuous))

        case .compactHeader:
            HStack(spacing: 6) {
                leadingIcon(size: 12, dotSize: 7.5, defaultColor: selectedOption?.iconColor ?? tintColor ?? accent, weight: .semibold)
                Text(titleText).font(.system(size: WorkspaceDesignTokens.compactRowTitle, weight: .semibold)).foregroundStyle(textColor ?? (selectedOption != nil ? .primary : .secondary)).lineLimit(1)
                if fillsWidth { Spacer(minLength: 6) }
                chevron(isOpen: isOpen, color: isOpen ? accent : .secondary)
            }
            .padding(.horizontal, 7).padding(.vertical, 4).frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(active ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(isOpen ? WorkspaceDesignTokens.border(colorScheme) : .clear, lineWidth: 0.75))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    @ViewBuilder
    private func leadingIcon(size: CGFloat, dotSize: CGFloat, defaultColor: Color, weight: Font.Weight = .medium) -> some View {
        if let dotColor = selectedOption?.dotColor { Circle().fill(dotColor).frame(width: dotSize, height: dotSize) }
        else if let symbol = selectedOption?.systemImage ?? fallbackSystemImage {
            Image(systemName: symbol).font(.system(size: size, weight: weight)).foregroundStyle(selectedOption?.iconColor ?? defaultColor)
        }
    }

    private func chevron(isOpen: Bool, color: Color) -> some View {
        Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(color)
            .rotationEffect(.degrees(isOpen ? 180 : 0)).animation(WorkspaceDesignTokens.microSpring, value: isOpen)
    }
}

// MARK: - 4. WorkspaceCapsuleSwitch

public struct WorkspaceCapsuleSwitch: View {
    public let label: String
    @Binding public var isOn: Bool
    public let accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    public init(label: String = "", isOn: Binding<Bool>, accentColor: Color = WorkspaceDesignTokens.accentBlue) {
        self.label = label; self._isOn = isOn; self.accentColor = accentColor
    }

    public var body: some View {
        let onColor = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        let offFill = colorScheme == .dark ? Color.white.opacity(isHovered ? 0.22 : 0.16) : Color.black.opacity(isHovered ? 0.16 : 0.11)
        Button { resignWorkspaceFirstResponder(); withAnimation(.snappy(duration: 0.18)) { isOn.toggle() } } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous).fill(isOn ? onColor.opacity(isHovered ? 0.90 : 1.0) : offFill).frame(width: 34, height: 20)
                    .overlay(Capsule(style: .continuous).stroke(isOn ? .clear : WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8))
                Circle().fill(.white).frame(width: 16, height: 16).shadow(color: .black.opacity(0.20), radius: 1.5, x: 0, y: 0.8).padding(.horizontal, 2)
            }
            .animation(.snappy(duration: 0.18), value: isOn).animation(.easeOut(duration: 0.14), value: isHovered).contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }.workspacePointingHand()
        .accessibilityLabel(label.isEmpty ? L10n.t("开关", "Toggle") : label)
        .accessibilityValue(isOn ? L10n.t("开", "On") : L10n.t("关", "Off")).accessibilityAddTraits(.isButton)
    }
}

// MARK: - 5. WorkspaceCustomDatePopover & WorkspaceDueDateDropdownPill

public struct WorkspaceCustomDatePopover: View {
    @Binding public var dueDate: Date?
    @Binding public var hasTime: Bool
    public let allowsTimeSelection: Bool, showsClearOption: Bool, dismissOnQuickPick: Bool, accentColor: Color
    public let onDateAndTimeChange: ((Date?, Bool) -> Void)?, onDismiss: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    private static let enWeekday = makeLocaleFormatter("en_US_POSIX", "EEE"), zhWeekday = makeLocaleFormatter("zh_Hans", "EEE")
    private static let enMonthDay = makeLocaleFormatter("en_US_POSIX", "MMM d"), zhMonthDay = makeLocaleFormatter("zh_Hans", "M月d日")

    public init(dueDate: Binding<Date?>, hasTime: Binding<Bool>, allowsTimeSelection: Bool = true, showsClearOption: Bool = true, dismissOnQuickPick: Bool = true, accentColor: Color = WorkspaceDesignTokens.accentBlue, onDateAndTimeChange: ((Date?, Bool) -> Void)? = nil, onDismiss: (() -> Void)? = nil) {
        self._dueDate = dueDate; self._hasTime = hasTime; self.allowsTimeSelection = allowsTimeSelection; self.showsClearOption = showsClearOption; self.dismissOnQuickPick = dismissOnQuickPick; self.accentColor = accentColor; self.onDateAndTimeChange = onDateAndTimeChange; self.onDismiss = onDismiss
    }
    public init(dueDate: Binding<Date?>, showsClearOption: Bool = true, dismissOnQuickPick: Bool = true, accentColor: Color = WorkspaceDesignTokens.accentBlue, onDateAndTimeChange: ((Date?, Bool) -> Void)? = nil, onDismiss: (() -> Void)? = nil) {
        self.init(dueDate: dueDate, hasTime: .constant(false), allowsTimeSelection: false, showsClearOption: showsClearOption, dismissOnQuickPick: dismissOnQuickPick, accentColor: accentColor, onDateAndTimeChange: onDateAndTimeChange, onDismiss: onDismiss)
    }

    public var body: some View {
        let isEn = AexusLocalization.shared.isEnglish, wf = isEn ? Self.enWeekday : Self.zhWeekday, mdf = isEn ? Self.enMonthDay : Self.zhMonthDay
        let cal = Calendar.current, now = Date(), today = cal.startOfDay(for: now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        let nextWeek = cal.date(byAdding: .day, value: 7, to: today) ?? today.addingTimeInterval(7 * 86_400)
        let accent = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)

        VStack(alignment: .leading, spacing: 2) {
            WorkspaceDropdownSectionHeader(L10n.t("快速选择", "Quick Pick"))
            quickRow(L10n.t("今天", "Today"), "sun.max.fill", Color(wsHex: "#FF9500"), wf.string(from: today), today, cal, accent)
            quickRow(L10n.t("明天", "Tomorrow"), "sunrise.fill", Color(wsHex: "#FF9500"), wf.string(from: tomorrow), tomorrow, cal, accent)
            quickRow(L10n.t("下周", "Next Week"), "calendar.badge.clock", Color(wsHex: "#AF52DE"), mdf.string(from: nextWeek), nextWeek, cal, accent)
            if showsClearOption {
                WorkspaceDropdownRow(title: L10n.t("无截止日期", "No Due Date"), systemImage: "xmark.circle", iconColor: .secondary, isSelected: dueDate == nil, accentColor: accent) {
                    commit(nil, false); if dismissOnQuickPick { onDismiss?() }
                }
            }
            WorkspaceDropdownDivider()
            DatePicker("", selection: Binding(get: { dueDate ?? today }, set: { let k = hasTime && allowsTimeSelection; commit(mergedDay($0, preserving: dueDate, keepTime: k, cal: cal), k) }), displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden().environment(\.locale, AexusLocalization.shared.effectiveLocale).tint(accent).padding(.horizontal, 4)
            if allowsTimeSelection { WorkspaceDropdownDivider(); timeControls(accent: accent, now: now, cal: cal) }
        }.frame(width: 256)
    }

    private func quickRow(_ title: String, _ icon: String, _ color: Color, _ badge: String, _ day: Date, _ cal: Calendar, _ accent: Color) -> some View {
        WorkspaceDropdownRow(title: title, systemImage: icon, iconColor: color, trailingBadge: badge,
                             isSelected: dueDate.map { cal.isDate($0, inSameDayAs: day) } ?? false, accentColor: accent) {
            let k = hasTime && allowsTimeSelection; commit(mergedDay(day, preserving: dueDate, keepTime: k, cal: cal), k); if dismissOnQuickPick { onDismiss?() }
        }
    }

    private func timeControls(accent: Color, now: Date, cal: Calendar) -> some View {
        let includeTime = Binding<Bool>(get: { hasTime && dueDate != nil }, set: { en in
            withAnimation(WorkspaceDesignTokens.microSpring) {
                if en { commit(Self.smartDefaultTimedDate(from: dueDate ?? cal.startOfDay(for: now), now: now, cal: cal), true) }
                else if let ex = dueDate { commit(cal.startOfDay(for: ex), false) } else { commit(nil, false) }
            }
        })
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "clock").font(.system(size: 12.5, weight: .medium)).foregroundStyle((hasTime && dueDate != nil) ? accent : .secondary).frame(width: 16, height: 16)
                Text(L10n.t("包含时间", "Include Time")).font(.system(size: 13, weight: .medium))
                Spacer(minLength: 8)
                WorkspaceCapsuleSwitch(label: L10n.t("包含时间", "Include Time"), isOn: includeTime, accentColor: accent)
            }.padding(.horizontal, 9).padding(.vertical, 3)

            if hasTime, let d = dueDate {
                let h24 = cal.component(.hour, from: d), m = cal.component(.minute, from: d), h12 = (h24 % 12 == 0) ? 12 : (h24 % 12)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        stepperPill("\(h12)", L10n.t("小时", "Hour"), dec: { adjustTime(d, cal: cal, hour: ((h24 - 1) % 24 + 24) % 24, minute: m) }, inc: { adjustTime(d, cal: cal, hour: (h24 + 1) % 24, minute: m) })
                        Text(":").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                        stepperPill(String(format: "%02d", m), L10n.t("分钟", "Minute"), dec: { stepMinute(-5, from: d, cal: cal) }, inc: { stepMinute(5, from: d, cal: cal) })
                        Spacer(minLength: 4)
                        meridiemPill(isPM: h24 >= 12, accent: accent) { adjustTime(d, cal: cal, hour: h24 >= 12 ? h24 - 12 : h24 + 12, minute: m) }
                    }
                    HStack(spacing: 5) {
                        ForEach([(L10n.t("09:00", "9 AM"), 9, 0), (L10n.t("13:00", "1 PM"), 13, 0), (L10n.t("17:00", "5 PM"), 17, 0), (L10n.t("20:00", "8 PM"), 20, 0)], id: \.0) { p in
                            let sel = h24 == p.1 && m == p.2
                            Button { adjustTime(d, cal: cal, hour: p.1, minute: p.2) } label: {
                                Text(p.0).font(.system(size: 10.5, weight: sel ? .semibold : .medium, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(sel ? accent : .secondary).frame(maxWidth: .infinity).frame(height: 22)
                                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(sel ? accent.opacity(colorScheme == .dark ? 0.22 : 0.13) : NotionSurfaceStyle.subtleFill(colorScheme)))
                                    .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(sel ? accent.opacity(0.35) : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.75))
                                    .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                            }.buttonStyle(.plain).workspacePointingHand()
                        }
                    }
                }.padding(.horizontal, 6).padding(.bottom, 4).transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func stepperPill(_ text: String, _ title: String, dec: @escaping () -> Void, inc: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: dec) { Image(systemName: "minus").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.secondary).frame(width: 24, height: 26).contentShape(Rectangle()) }
                .buttonStyle(.plain).workspacePointingHand().accessibilityLabel(L10n.t("减少\(title)", "Decrease \(title)"))
            Text(text).font(.system(size: 12.5, weight: .semibold, design: .rounded)).monospacedDigit().frame(minWidth: 26)
            Button(action: inc) { Image(systemName: "plus").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.secondary).frame(width: 24, height: 26).contentShape(Rectangle()) }
                .buttonStyle(.plain).workspacePointingHand().accessibilityLabel(L10n.t("增加\(title)", "Increase \(title)"))
        }
        .background(NotionSurfaceStyle.subtleFill(colorScheme)).clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(NotionSurfaceStyle.border(colorScheme), lineWidth: 0.75))
    }

    private func meridiemPill(isPM: Bool, accent: Color, onToggle: @escaping () -> Void) -> some View {
        Button(action: onToggle) {
            HStack(spacing: 2) {
                ForEach([(L10n.t("上午", "AM"), !isPM), (L10n.t("下午", "PM"), isPM)], id: \.0) { seg in
                    Text(seg.0).font(.system(size: 10.5, weight: seg.1 ? .bold : .medium, design: .rounded))
                        .foregroundStyle(seg.1 ? .white : .secondary).padding(.horizontal, 6).frame(maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(seg.1 ? accent : .clear))
                }
            }.padding(2).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(NotionSurfaceStyle.subtleFill(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(NotionSurfaceStyle.border(colorScheme), lineWidth: 0.75))
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }.buttonStyle(.plain).workspacePointingHand()
        .accessibilityLabel(L10n.t("上午或下午", "AM or PM")).accessibilityValue(isPM ? L10n.t("下午", "PM") : L10n.t("上午", "AM"))
    }

    private func commit(_ nextDate: Date?, _ nextHasTime: Bool) {
        let norm = (nextDate != nil && allowsTimeSelection) ? nextHasTime : false
        if let onDateAndTimeChange { onDateAndTimeChange(nextDate, norm) } else { dueDate = nextDate; if allowsTimeSelection { hasTime = norm } }
    }
    private func mergedDay(_ day: Date, preserving prev: Date?, keepTime: Bool, cal: Calendar) -> Date {
        let start = cal.startOfDay(for: day); guard keepTime else { return start }
        let src = prev ?? Self.smartDefaultTimedDate(from: start, now: Date(), cal: cal)
        return cal.date(bySettingHour: cal.component(.hour, from: src), minute: cal.component(.minute, from: src), second: 0, of: start) ?? start
    }
    private static func smartDefaultTimedDate(from base: Date, now: Date, cal: Calendar) -> Date {
        if cal.component(.hour, from: base) != 0 || cal.component(.minute, from: base) != 0 { return base }
        let start = cal.startOfDay(for: base)
        return cal.date(bySettingHour: cal.isDate(start, inSameDayAs: now) ? min(max(cal.component(.hour, from: now) + 1, 9), 23) : 9, minute: 0, second: 0, of: start) ?? start
    }
    private func adjustTime(_ current: Date, cal: Calendar, hour: Int, minute: Int) {
        commit(cal.date(bySettingHour: hour, minute: minute, second: 0, of: cal.startOfDay(for: current)) ?? current, true)
    }
    private func stepMinute(_ delta: Int, from current: Date, cal: Calendar) {
        let m = cal.component(.minute, from: current), snapped = (m % 5 == 0) ? (m + delta) : (delta > 0 ? ((m / 5) + 1) * 5 : (m / 5) * 5)
        adjustTime(current, cal: cal, hour: cal.component(.hour, from: current), minute: ((snapped % 60) + 60) % 60)
    }
}

public struct WorkspaceDueDateDropdownPill: View {
    @Binding public var dueDate: Date?
    @Binding public var hasTime: Bool
    public let allowsTimeSelection: Bool, placeholder: String, isCompleted: Bool, height: CGFloat, accentColor: Color, arrowEdge: Edge, onDateAndTimeChange: ((Date?, Bool) -> Void)?
    @Environment(\.colorScheme) private var colorScheme
    @State private var isPresented = false
    @State private var isHovering = false

    public init(dueDate: Binding<Date?>, hasTime: Binding<Bool>, allowsTimeSelection: Bool = true, placeholder: String = L10n.t("添加日期", "Add Date"), isCompleted: Bool = false, height: CGFloat = 26, accentColor: Color = WorkspaceDesignTokens.accentBlue, arrowEdge: Edge = .bottom, onDateAndTimeChange: ((Date?, Bool) -> Void)? = nil) {
        self._dueDate = dueDate; self._hasTime = hasTime; self.allowsTimeSelection = allowsTimeSelection; self.placeholder = placeholder; self.isCompleted = isCompleted; self.height = height; self.accentColor = accentColor; self.arrowEdge = arrowEdge; self.onDateAndTimeChange = onDateAndTimeChange
    }

    public var body: some View {
        let accent = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        let overdue = !isCompleted && (dueDate.map { hasTime ? $0 < Date() : $0 < Calendar.current.startOfDay(for: Date()) } ?? false)
        let tint: Color? = dueDate == nil ? nil : (overdue ? WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme) : accent)
        let active = isPresented || isHovering
        let fill = tint.map { $0.opacity(colorScheme == .dark ? (active ? 0.26 : 0.18) : (active ? 0.20 : 0.12)) } ?? (active ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.chipFill(colorScheme))

        WorkspacePopoverDropdown(isPresented: $isPresented, arrowEdge: arrowEdge, minMenuWidth: 268, maxMenuWidth: 268, maxMenuHeight: 540) { isOpen in
            HStack(spacing: 5) {
                Image(systemName: overdue ? "calendar.badge.exclamationmark" : "calendar").font(.system(size: 11, weight: .medium))
                Text(dueDate.map { WorkspaceDateFormatting.formattedDueDate($0, hasTime: hasTime && allowsTimeSelection) } ?? (placeholder == "Add Date" ? L10n.t("添加日期", "Add Date") : placeholder))
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: dueDate != nil ? .medium : .regular)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold)).rotationEffect(.degrees(isOpen ? 180 : 0)).animation(WorkspaceDesignTokens.microSpring, value: isOpen)
            }
            .foregroundStyle(tint ?? .secondary).padding(.horizontal, 9).frame(height: height)
            .background(fill, in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(tint?.opacity(colorScheme == .dark ? 0.30 : 0.18) ?? (isOpen ? accent.opacity(0.55) : WorkspaceDesignTokens.border(colorScheme)), lineWidth: 0.75))
            .contentShape(Capsule(style: .continuous)).onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHovering = h } }
        } content: { dismiss in
            WorkspaceCustomDatePopover(dueDate: $dueDate, hasTime: $hasTime, allowsTimeSelection: allowsTimeSelection, accentColor: accent, onDateAndTimeChange: onDateAndTimeChange, onDismiss: dismiss)
        }
    }
}
