import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Design Token Extensions for Custom Dropdowns

public extension WorkspaceDesignTokens {
    /// Canonical Apple Blue accent (`#007AFF`); automatically adapts to `#0A84FF` in Dark Mode inside `WorkspaceDropdownKit`.
    static let accentBlue: Color = Color(wsHex: "#007AFF")

    /// Resolves `accentBlue` (`#007AFF`) to vibrant `#0A84FF` in Dark Mode while preserving custom caller-supplied accents.
    static func resolvedDropdownAccent(_ accent: Color, scheme: ColorScheme) -> Color {
        if accent == accentBlue {
            return adaptiveAccentBlue(scheme)
        }
        return accent
    }

    /// Adaptive Apple Red (`#FF3B30` light / `#FF453A` dark) for overdue badges and destructive actions.
    static func adaptiveOverdueColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#FF453A") : overdueColor
    }

    /// Adaptive Apple Green (`#34C759` light / `#30D158` dark) for completed indicators.
    static func adaptiveCompletedColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#30D158") : completedColor
    }
}

/// Natural-hugging horizontal max-width layout for compact metadata pills (`min(ideal.width, maxWidth)`),
/// eliminating greedy centered blank space on short labels (`"To Do"`) while capping very long labels cleanly.
private struct WorkspaceNaturalCappedWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let ideal = subview.sizeThatFits(.unspecified)
        let cap = min(proposal.width ?? maxWidth, maxWidth)
        let targetWidth = min(ideal.width, cap)
        let fitted = subview.sizeThatFits(ProposedViewSize(width: targetWidth, height: proposal.height))
        return CGSize(width: min(fitted.width, cap), height: fitted.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

public extension View {
    /// Hugs intrinsic text width when narrower than `maxWidth`, and truncates cleanly only when wider than `maxWidth`.
    func workspacePillMaxWidth(_ maxWidth: CGFloat) -> some View {
        WorkspaceNaturalCappedWidthLayout(maxWidth: maxWidth) {
            self
        }
    }
}

// MARK: - Tight Auto-Sizing & Bounded Scroll Layout for Popovers

/// Hugs a label's natural width when shorter than `maxWidth` (eliminating stretched capsule whitespace)
/// while clamping longer labels cleanly at `maxWidth` so `.lineLimit(1)` truncates gracefully.
internal struct WorkspaceNaturalMaxWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let ideal = subview.sizeThatFits(.unspecified)
        let allowed = min(proposal.width ?? maxWidth, maxWidth)
        let targetWidth = min(ideal.width, allowed)
        let measured = subview.sizeThatFits(ProposedViewSize(width: targetWidth, height: proposal.height))
        return CGSize(width: min(measured.width, targetWidth), height: measured.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .leading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

internal extension View {
    func workspaceNaturalMaxWidth(_ maxWidth: CGFloat) -> some View {
        WorkspaceNaturalMaxWidthLayout(maxWidth: maxWidth) {
            self
        }
    }
}

/// Measures natural content width/height so short menus hug their items with zero wasted whitespace,
/// while menus taller than `maxHeight` automatically transition to smooth vertical scrolling.
private struct WorkspaceBoundedMenuLayout: Layout {
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let clampedMaxW = max(minWidth, maxWidth)
        let ideal = subview.sizeThatFits(.unspecified)
        let resolvedWidth: CGFloat = {
            if let proposedWidth = proposal.width, proposedWidth.isFinite {
                return min(max(proposedWidth, minWidth), clampedMaxW)
            }
            return min(max(ideal.width, minWidth), clampedMaxW)
        }()
        let resolvedHeightCap: CGFloat = {
            if let proposedHeight = proposal.height, proposedHeight.isFinite {
                return min(proposedHeight, maxHeight)
            }
            return maxHeight
        }()

        let fitted = subview.sizeThatFits(
            ProposedViewSize(width: resolvedWidth, height: resolvedHeightCap)
        )
        return CGSize(
            width: min(max(fitted.width, minWidth), clampedMaxW),
            height: min(fitted.height, resolvedHeightCap)
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

// MARK: - 1. WorkspacePopoverDropdown

/// Zero-AppKit-NSMenu SwiftUI popover dropdown container with Light Paper / Deep Charcoal Dark surface styling,
/// pointing-hand cursor tracking, automatic first-responder resignation, and tight-to-content vertical sizing.
public struct WorkspacePopoverDropdown<Trigger: View, MenuContent: View>: View {
    private let externalIsPresented: Binding<Bool>?
    @State private var internalPresented: Bool = false

    public let arrowEdge: Edge
    public let minMenuWidth: CGFloat
    public let maxMenuWidth: CGFloat
    public let maxMenuHeight: CGFloat
    public let resignFirstResponderOnOpen: Bool
    private let trigger: (_ isOpen: Bool) -> Trigger
    private let content: (_ dismiss: @escaping () -> Void) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(
        isPresented: Binding<Bool>,
        arrowEdge: Edge = .bottom,
        minMenuWidth: CGFloat = 180,
        maxMenuWidth: CGFloat = 280,
        maxMenuHeight: CGFloat = 320,
        resignFirstResponderOnOpen: Bool = true,
        @ViewBuilder trigger: @escaping (_ isOpen: Bool) -> Trigger,
        @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> MenuContent
    ) {
        self.externalIsPresented = isPresented
        self.arrowEdge = arrowEdge
        self.minMenuWidth = minMenuWidth
        self.maxMenuWidth = maxMenuWidth
        self.maxMenuHeight = maxMenuHeight
        self.resignFirstResponderOnOpen = resignFirstResponderOnOpen
        self.trigger = trigger
        self.content = content
    }

    public init(
        arrowEdge: Edge = .bottom,
        minMenuWidth: CGFloat = 180,
        maxMenuWidth: CGFloat = 280,
        maxMenuHeight: CGFloat = 320,
        resignFirstResponderOnOpen: Bool = true,
        @ViewBuilder trigger: @escaping (_ isOpen: Bool) -> Trigger,
        @ViewBuilder content: @escaping (_ dismiss: @escaping () -> Void) -> MenuContent
    ) {
        self.externalIsPresented = nil
        self.arrowEdge = arrowEdge
        self.minMenuWidth = minMenuWidth
        self.maxMenuWidth = maxMenuWidth
        self.maxMenuHeight = maxMenuHeight
        self.resignFirstResponderOnOpen = resignFirstResponderOnOpen
        self.trigger = trigger
        self.content = content
    }

    private var activeBinding: Binding<Bool> {
        externalIsPresented ?? $internalPresented
    }

    public var body: some View {
        let _ = l10n.language
        let isOpen = activeBinding.wrappedValue
        let surfaceColor = NotionSurfaceStyle.cardBackground(colorScheme)

        Button {
            let nextOpen = !activeBinding.wrappedValue
            if nextOpen && resignFirstResponderOnOpen {
                #if canImport(AppKit)
                NSApp.keyWindow?.makeFirstResponder(nil)
                #endif
            }
            withAnimation(WorkspaceDesignTokens.microSpring) {
                activeBinding.wrappedValue = nextOpen
            }
        } label: {
            trigger(isOpen)
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .popover(isPresented: activeBinding, arrowEdge: arrowEdge) {
            let dismissClosure: () -> Void = {
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    activeBinding.wrappedValue = false
                }
            }

            WorkspaceBoundedMenuLayout(
                minWidth: minMenuWidth,
                maxWidth: maxMenuWidth,
                maxHeight: maxMenuHeight
            ) {
                ViewThatFits(in: .vertical) {
                    popoverMenuStack(dismiss: dismissClosure)

                    ScrollView(.vertical, showsIndicators: true) {
                        popoverMenuStack(dismiss: dismissClosure)
                    }
                }
            }
            .background(surfaceColor)
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(NotionSurfaceStyle.border(colorScheme), lineWidth: 0.75)
                    .allowsHitTesting(false)
            )
            .presentationBackground(surfaceColor)
        }
    }

    @ViewBuilder
    private func popoverMenuStack(dismiss: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            content(dismiss)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 2. WorkspaceDropdownRow

/// Linear / Craft-grade interactive dropdown menu row with fixed icon/dot gutter, optional subtitle,
/// trailing shortcut/count badge pill, adaptive selection checkmark, and pointing-hand hover pill.
public struct WorkspaceDropdownRow: View {
    public let title: String
    public let subtitle: String?
    public let systemImage: String?
    public let dotColor: Color?
    public let iconColor: Color?
    public let trailingBadge: String?
    public let trailingBadgeColor: Color?
    public let isSelected: Bool
    public let isDestructive: Bool
    public let isDisabled: Bool
    public let accentColor: Color
    public let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering: Bool = false

    public init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        dotColor: Color? = nil,
        iconColor: Color? = nil,
        trailingBadge: String? = nil,
        trailingBadgeColor: Color? = nil,
        isSelected: Bool = false,
        isDestructive: Bool = false,
        isDisabled: Bool = false,
        accentColor: Color = WorkspaceDesignTokens.accentBlue,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.dotColor = dotColor
        self.iconColor = iconColor
        self.trailingBadge = trailingBadge
        self.trailingBadgeColor = trailingBadgeColor
        self.isSelected = isSelected
        self.isDestructive = isDestructive
        self.isDisabled = isDisabled
        self.accentColor = accentColor
        self.action = action
    }

    public var body: some View {
        let _ = l10n.language
        let resolvedAccent = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        let destructiveColor = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
        let hasLeadingVisual = (dotColor != nil) || (systemImage != nil)

        Button {
            guard !isDisabled else { return }
            #if canImport(AppKit)
            NSApp.keyWindow?.makeFirstResponder(nil)
            #endif
            action()
        } label: {
            HStack(spacing: 8) {
                if hasLeadingVisual {
                    leadingVisualSlot(resolvedAccent: resolvedAccent, destructiveColor: destructiveColor)
                        .frame(width: 16, height: 16, alignment: .center)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isDestructive ? destructiveColor : .primary)
                        .lineLimit(1)
                        .layoutPriority(1)

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                if let trailingBadge, !trailingBadge.isEmpty {
                    Text(trailingBadge)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(trailingBadgeColor ?? .secondary)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            (trailingBadgeColor?.opacity(colorScheme == .dark ? 0.20 : 0.12))
                                ?? WorkspaceDesignTokens.subtleFill(colorScheme),
                            in: Capsule(style: .continuous)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                }

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(isDestructive ? destructiveColor : resolvedAccent)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(minHeight: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(rowBackgroundFill(resolvedAccent: resolvedAccent, destructiveColor: destructiveColor))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .workspacePointingHand(!isDisabled)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
    }

    @ViewBuilder
    private func leadingVisualSlot(resolvedAccent: Color, destructiveColor: Color) -> some View {
        if let dotColor {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
        } else if let systemImage {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(
                    isDestructive
                        ? destructiveColor
                        : (iconColor ?? (isSelected ? resolvedAccent : .secondary))
                )
        }
    }

    private func rowBackgroundFill(resolvedAccent: Color, destructiveColor: Color) -> Color {
        guard !isDisabled else { return .clear }
        if isHovering {
            if isDestructive {
                return destructiveColor.opacity(0.12)
            }
            if isSelected {
                return resolvedAccent.opacity(0.14)
            }
            return WorkspaceDesignTokens.hoverFill(colorScheme)
        }
        if isSelected && !isDestructive {
            return resolvedAccent.opacity(colorScheme == .dark ? 0.10 : 0.065)
        }
        return .clear
    }
}

// MARK: - 3. Section Header & Hairline Divider

/// Compact uppercase section label inside custom popover menus.
public struct WorkspaceDropdownSectionHeader: View {
    public let title: String

    public init(_ title: String) {
        self.title = title
    }

    public init(title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title)
            .textCase(.uppercase)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.top, 5)
            .padding(.bottom, 2)
    }
}

/// Crisp `0.75pt` hairline menu divider matching `NotionSurfaceStyle.border`.
public struct WorkspaceDropdownDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        Rectangle()
            .fill(NotionSurfaceStyle.border(colorScheme).opacity(0.75))
            .frame(height: 0.75)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
    }
}

// MARK: - 4. WorkspaceSelectOption

/// Value-typed option descriptor for `WorkspaceSelectDropdown`.
public struct WorkspaceSelectOption<Value: Hashable>: Identifiable {
    public let id: Value
    public var value: Value { id }
    public let title: String
    public let subtitle: String?
    public let systemImage: String?
    public let dotColor: Color?
    public let iconColor: Color?
    public let trailingBadge: String?
    public let trailingBadgeColor: Color?
    public let isDividerBefore: Bool
    public let sectionTitle: String?
    public let isDestructive: Bool
    public let isDisabled: Bool

    public init(
        value: Value,
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        dotColor: Color? = nil,
        iconColor: Color? = nil,
        trailingBadge: String? = nil,
        trailingBadgeColor: Color? = nil,
        isDividerBefore: Bool = false,
        sectionTitle: String? = nil,
        isDestructive: Bool = false,
        isDisabled: Bool = false
    ) {
        self.id = value
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.dotColor = dotColor
        self.iconColor = iconColor
        self.trailingBadge = trailingBadge
        self.trailingBadgeColor = trailingBadgeColor
        self.isDividerBefore = isDividerBefore
        self.sectionTitle = sectionTitle
        self.isDestructive = isDestructive
        self.isDisabled = isDisabled
    }

    public init(
        id: Value,
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        dotColor: Color? = nil,
        iconColor: Color? = nil,
        trailingBadge: String? = nil,
        trailingBadgeColor: Color? = nil,
        isDividerBefore: Bool = false,
        sectionTitle: String? = nil,
        isDestructive: Bool = false,
        isDisabled: Bool = false
    ) {
        self.init(
            value: id,
            title: title,
            subtitle: subtitle,
            systemImage: systemImage,
            dotColor: dotColor,
            iconColor: iconColor,
            trailingBadge: trailingBadge,
            trailingBadgeColor: trailingBadgeColor,
            isDividerBefore: isDividerBefore,
            sectionTitle: sectionTitle,
            isDestructive: isDestructive,
            isDisabled: isDisabled
        )
    }
}

// MARK: - 5. WorkspaceSelectDropdown & Trigger Style

/// Visual chrome variants for `WorkspaceSelectDropdown`.
public enum WorkspaceDropdownTriggerStyle: Equatable, Sendable {
    case pill(height: CGFloat = 26)
    case field(height: CGFloat = 28)
    case compactHeader

    public static var pill: WorkspaceDropdownTriggerStyle { .pill(height: 26) }
    public static var field: WorkspaceDropdownTriggerStyle { .field(height: 28) }
}

/// Drop-in custom SwiftUI replacement for macOS `Picker` and `Menu` pills (`Linked Note`, `Default View`,
/// `Default Stage`, `Stage`, `Priority`, `Property Type`, custom `.select` properties, and inline block headers).
public struct WorkspaceSelectDropdown<Value: Hashable>: View {
    @Binding public var selection: Value
    public let options: [WorkspaceSelectOption<Value>]
    public let style: WorkspaceDropdownTriggerStyle
    public let placeholder: String
    public let fallbackSystemImage: String?
    public let tintColor: Color?
    public let textColor: Color?
    public let accentColor: Color
    public let fillsWidth: Bool
    public let searchablePlaceholder: String?
    public let minMenuWidth: CGFloat
    public let maxMenuWidth: CGFloat
    public let maxMenuHeight: CGFloat
    public let arrowEdge: Edge
    public let onSelect: ((Value) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isPresented: Bool = false
    @State private var isTriggerHovered: Bool = false
    @State private var searchQuery: String = ""
    @FocusState private var isSearchFieldFocused: Bool

    public init(
        selection: Binding<Value>,
        options: [WorkspaceSelectOption<Value>],
        style: WorkspaceDropdownTriggerStyle = .field(height: 28),
        placeholder: String = L10n.t("选择…", "Select…"),
        fallbackSystemImage: String? = nil,
        tintColor: Color? = nil,
        textColor: Color? = nil,
        accentColor: Color = WorkspaceDesignTokens.accentBlue,
        fillsWidth: Bool = false,
        searchablePlaceholder: String? = nil,
        minMenuWidth: CGFloat = 188,
        maxMenuWidth: CGFloat = 300,
        maxMenuHeight: CGFloat = 320,
        arrowEdge: Edge = .bottom,
        onSelect: ((Value) -> Void)? = nil
    ) {
        self._selection = selection
        self.options = options
        self.style = style
        self.placeholder = placeholder
        self.fallbackSystemImage = fallbackSystemImage
        self.tintColor = tintColor
        self.textColor = textColor
        self.accentColor = accentColor
        self.fillsWidth = fillsWidth
        self.searchablePlaceholder = searchablePlaceholder
        self.minMenuWidth = minMenuWidth
        self.maxMenuWidth = maxMenuWidth
        self.maxMenuHeight = maxMenuHeight
        self.arrowEdge = arrowEdge
        self.onSelect = onSelect
    }

    private var selectedOption: WorkspaceSelectOption<Value>? {
        options.first(where: { $0.id == selection })
    }

    private var resolvedPlaceholder: String {
        placeholder == "Select…" ? L10n.t("选择…", "Select…") : placeholder
    }

    private var shouldShowSearchBar: Bool {
        guard let searchablePlaceholder, !searchablePlaceholder.isEmpty else { return false }
        return options.count > 6
    }

    private var filteredOptions: [WorkspaceSelectOption<Value>] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return options }
        return options.filter { option in
            if option.title.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            if let subtitle = option.subtitle, subtitle.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            if let section = option.sectionTitle, section.localizedCaseInsensitiveContains(trimmed) {
                return true
            }
            return false
        }
    }

    public var body: some View {
        let _ = l10n.language
        let resolvedAccent = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)

        WorkspacePopoverDropdown(
            isPresented: $isPresented,
            arrowEdge: arrowEdge,
            minMenuWidth: minMenuWidth,
            maxMenuWidth: maxMenuWidth,
            maxMenuHeight: maxMenuHeight
        ) { isOpen in
            triggerView(isOpen: isOpen, resolvedAccent: resolvedAccent)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isTriggerHovered = hovering
                    }
                }
        } content: { dismiss in
            if shouldShowSearchBar, let searchablePlaceholder {
                searchFilterField(placeholder: searchablePlaceholder, resolvedAccent: resolvedAccent)
                WorkspaceDropdownDivider()
            }

            let visibleOptions = filteredOptions
            if visibleOptions.isEmpty {
                Text(L10n.t("无匹配选项", "No matching options"))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 10)
            } else {
                let isFiltering = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ForEach(Array(visibleOptions.enumerated()), id: \.element.id) { index, option in
                    if !isFiltering {
                        if option.isDividerBefore && index > 0 {
                            WorkspaceDropdownDivider()
                        }
                        if let sectionTitle = option.sectionTitle, !sectionTitle.isEmpty {
                            WorkspaceDropdownSectionHeader(sectionTitle)
                        }
                    }

                    WorkspaceDropdownRow(
                        title: option.title,
                        subtitle: option.subtitle,
                        systemImage: option.systemImage,
                        dotColor: option.dotColor,
                        iconColor: option.iconColor,
                        trailingBadge: option.trailingBadge,
                        trailingBadgeColor: option.trailingBadgeColor,
                        isSelected: option.id == selection,
                        isDestructive: option.isDestructive,
                        isDisabled: option.isDisabled,
                        accentColor: resolvedAccent
                    ) {
                        selection = option.value
                        onSelect?(option.value)
                        dismiss()
                    }
                }
            }
        }
        .onChange(of: isPresented) { _, open in
            if !open && !searchQuery.isEmpty {
                searchQuery = ""
            }
        }
    }

    // MARK: Inline Search Bar

    @ViewBuilder
    private func searchFilterField(placeholder: String, resolvedAccent: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isSearchFieldFocused ? resolvedAccent : .secondary)

            TextField(placeholder, text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, weight: .regular))
                .focused($isSearchFieldFocused)

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 27)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(NotionSurfaceStyle.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isSearchFieldFocused ? resolvedAccent : NotionSurfaceStyle.border(colorScheme),
                    lineWidth: 0.75
                )
        )
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }

    // MARK: Trigger Chrome Variants

    @ViewBuilder
    private func triggerView(isOpen: Bool, resolvedAccent: Color) -> some View {
        switch style {
        case .pill(let height):
            pillTrigger(height: height, isOpen: isOpen, resolvedAccent: resolvedAccent)
        case .field(let height):
            fieldTrigger(height: height, isOpen: isOpen, resolvedAccent: resolvedAccent)
        case .compactHeader:
            compactHeaderTrigger(isOpen: isOpen, resolvedAccent: resolvedAccent)
        }
    }

    @ViewBuilder
    private func pillTrigger(height: CGFloat, isOpen: Bool, resolvedAccent: Color) -> some View {
        let activeTint = tintColor ?? selectedOption?.dotColor ?? selectedOption?.iconColor
        let foreground: Color = {
            if let textColor { return textColor }
            if let activeTint { return activeTint }
            return selectedOption != nil ? .primary : .secondary
        }()
        let fill: Color = {
            if let activeTint {
                let alpha: Double = colorScheme == .dark
                    ? ((isOpen || isTriggerHovered) ? 0.26 : 0.18)
                    : ((isOpen || isTriggerHovered) ? 0.20 : 0.12)
                return activeTint.opacity(alpha)
            }
            return (isOpen || isTriggerHovered)
                ? WorkspaceDesignTokens.hoverFill(colorScheme)
                : WorkspaceDesignTokens.chipFill(colorScheme)
        }()
        let stroke: Color = {
            if let activeTint {
                let alpha: Double = colorScheme == .dark
                    ? (isOpen ? 0.42 : 0.28)
                    : (isOpen ? 0.30 : 0.16)
                return activeTint.opacity(alpha)
            }
            return isOpen ? resolvedAccent.opacity(0.55) : WorkspaceDesignTokens.border(colorScheme)
        }()

        HStack(spacing: 5) {
            triggerLeadingIcon(size: 11, dotSize: 6.5, defaultColor: foreground)

            Text(selectedOption?.title ?? resolvedPlaceholder)
                .font(WorkspaceDesignTokens.pillBadgeFont(weight: selectedOption != nil ? .medium : .regular))
                .foregroundStyle(foreground)
                .lineLimit(1)

            if fillsWidth {
                Spacer(minLength: 4)
            }

            rotatingChevron(isOpen: isOpen, color: foreground.opacity(0.85))
        }
        .padding(.horizontal, 9)
        .frame(height: height)
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        .background(fill, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(stroke, lineWidth: 0.75)
        )
        .contentShape(Capsule(style: .continuous))
    }

    @ViewBuilder
    private func fieldTrigger(height: CGFloat, isOpen: Bool, resolvedAccent: Color) -> some View {
        let labelColor: Color = {
            if let textColor { return textColor }
            return selectedOption != nil ? .primary : .secondary
        }()
        let iconTint = selectedOption?.iconColor ?? tintColor ?? .secondary

        HStack(spacing: 7) {
            triggerLeadingIcon(size: 12, dotSize: 7.5, defaultColor: iconTint)

            Text(selectedOption?.title ?? resolvedPlaceholder)
                .font(.system(size: 13, weight: selectedOption != nil ? .medium : .regular))
                .foregroundStyle(labelColor)
                .lineLimit(1)

            if fillsWidth {
                Spacer(minLength: 8)
            } else {
                Spacer(minLength: 4)
            }

            rotatingChevron(
                isOpen: isOpen,
                color: isOpen ? resolvedAccent : .secondary
            )
        }
        .padding(.horizontal, 10)
        .frame(height: height)
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .fill(
                    (isOpen || isTriggerHovered)
                        ? NotionSurfaceStyle.hoverFill(colorScheme)
                        : NotionSurfaceStyle.subtleFill(colorScheme)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .strokeBorder(
                    isOpen
                        ? resolvedAccent
                        : (isTriggerHovered ? NotionSurfaceStyle.strongBorder(colorScheme) : NotionSurfaceStyle.border(colorScheme)),
                    lineWidth: isOpen ? 1.0 : 0.75
                )
        )
        .background(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius + 1.5, style: .continuous)
                .stroke(
                    isOpen ? resolvedAccent.opacity(colorScheme == .dark ? 0.22 : 0.14) : Color.clear,
                    lineWidth: 2.5
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func compactHeaderTrigger(isOpen: Bool, resolvedAccent: Color) -> some View {
        let labelColor: Color = {
            if let textColor { return textColor }
            return selectedOption != nil ? .primary : .secondary
        }()
        let iconTint = selectedOption?.iconColor ?? tintColor ?? resolvedAccent

        HStack(spacing: 6) {
            triggerLeadingIcon(size: 12, dotSize: 7.5, defaultColor: iconTint, weight: .semibold)

            Text(selectedOption?.title ?? resolvedPlaceholder)
                .font(.system(size: WorkspaceDesignTokens.compactRowTitle, weight: .semibold))
                .foregroundStyle(labelColor)
                .lineLimit(1)

            if fillsWidth {
                Spacer(minLength: 6)
            }

            rotatingChevron(
                isOpen: isOpen,
                color: isOpen ? resolvedAccent : .secondary
            )
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill((isOpen || isTriggerHovered) ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isOpen ? WorkspaceDesignTokens.border(colorScheme) : Color.clear,
                    lineWidth: 0.75
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    @ViewBuilder
    private func triggerLeadingIcon(
        size: CGFloat,
        dotSize: CGFloat,
        defaultColor: Color,
        weight: Font.Weight = .medium
    ) -> some View {
        if let dotColor = selectedOption?.dotColor {
            Circle()
                .fill(dotColor)
                .frame(width: dotSize, height: dotSize)
        } else if let symbol = selectedOption?.systemImage ?? fallbackSystemImage {
            Image(systemName: symbol)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(selectedOption?.iconColor ?? defaultColor)
        }
    }

    @ViewBuilder
    private func rotatingChevron(isOpen: Bool, color: Color) -> some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .rotationEffect(.degrees(isOpen ? 180 : 0))
            .animation(WorkspaceDesignTokens.microSpring, value: isOpen)
    }
}

// MARK: - Vibrant Blue Custom Capsule Switch

/// Vibrant Apple-grade `34×20` capsule switch (`#007AFF` light / `#0A84FF` dark).
public struct WorkspaceCapsuleSwitch: View {
    public let label: String
    @Binding public var isOn: Bool
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    public init(
        label: String = "",
        isOn: Binding<Bool>,
        accentColor: Color = WorkspaceDesignTokens.accentBlue
    ) {
        self.label = label
        self._isOn = isOn
        self.accentColor = accentColor
    }

    public var body: some View {
        let _ = l10n.language
        let onColor = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        let offFill = colorScheme == .dark
            ? Color.white.opacity(isHovered ? 0.22 : 0.16)
            : Color.black.opacity(isHovered ? 0.16 : 0.11)

        Button {
            #if canImport(AppKit)
            NSApp.keyWindow?.makeFirstResponder(nil)
            #endif
            withAnimation(.snappy(duration: 0.18)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? onColor.opacity(isHovered ? 0.90 : 1.0) : offFill)
                    .frame(width: 34, height: 20)
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(
                                isOn ? Color.clear : WorkspaceDesignTokens.border(colorScheme),
                                lineWidth: 0.8
                            )
                    )

                Circle()
                    .fill(Color.white)
                    .frame(width: 16, height: 16)
                    .shadow(color: Color.black.opacity(0.20), radius: 1.5, x: 0, y: 0.8)
                    .padding(.horizontal, 2)
            }
            .animation(.snappy(duration: 0.18), value: isOn)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
        .accessibilityLabel(label.isEmpty ? L10n.t("开关", "Toggle") : label)
        .accessibilityValue(isOn ? L10n.t("开", "On") : L10n.t("关", "Off"))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - 6. WorkspaceCustomDatePopover & Companion Pill

/// Non-native Due Date selector popover content with Quick-Pick rows (`Today`, `Tomorrow`, `Next Week`, `No Due Date`),
/// embedded graphical calendar, vibrant blue `Include Time` switch, and zero-clipping hour/minute stepper pills.
public struct WorkspaceCustomDatePopover: View {
    @Binding public var dueDate: Date?
    @Binding public var hasTime: Bool
    public let allowsTimeSelection: Bool
    public let showsClearOption: Bool
    public let dismissOnQuickPick: Bool
    public let accentColor: Color
    public let onDateAndTimeChange: ((Date?, Bool) -> Void)?
    public let onDismiss: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    private static let enWeekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    private static let zhWeekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    private static let enShortMonthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let zhShortMonthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    public init(
        dueDate: Binding<Date?>,
        hasTime: Binding<Bool>,
        allowsTimeSelection: Bool = true,
        showsClearOption: Bool = true,
        dismissOnQuickPick: Bool = true,
        accentColor: Color = WorkspaceDesignTokens.accentBlue,
        onDateAndTimeChange: ((Date?, Bool) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self._dueDate = dueDate
        self._hasTime = hasTime
        self.allowsTimeSelection = allowsTimeSelection
        self.showsClearOption = showsClearOption
        self.dismissOnQuickPick = dismissOnQuickPick
        self.accentColor = accentColor
        self.onDateAndTimeChange = onDateAndTimeChange
        self.onDismiss = onDismiss
    }

    public init(
        dueDate: Binding<Date?>,
        showsClearOption: Bool = true,
        dismissOnQuickPick: Bool = true,
        accentColor: Color = WorkspaceDesignTokens.accentBlue,
        onDateAndTimeChange: ((Date?, Bool) -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.init(
            dueDate: dueDate,
            hasTime: .constant(false),
            allowsTimeSelection: false,
            showsClearOption: showsClearOption,
            dismissOnQuickPick: dismissOnQuickPick,
            accentColor: accentColor,
            onDateAndTimeChange: onDateAndTimeChange,
            onDismiss: onDismiss
        )
    }

    public var body: some View {
        let _ = l10n.language
        let isEn = l10n.isEnglish
        let weekdayFormatter = isEn ? Self.enWeekdayFormatter : Self.zhWeekdayFormatter
        let shortMonthDayFormatter = isEn ? Self.enShortMonthDayFormatter : Self.zhShortMonthDayFormatter
        let cal = Calendar.current
        let now = Date()
        let today = cal.startOfDay(for: now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        let nextWeek = cal.date(byAdding: .day, value: 7, to: today) ?? today.addingTimeInterval(7 * 86_400)
        let resolvedAccent = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)

        VStack(alignment: .leading, spacing: 2) {
            WorkspaceDropdownSectionHeader(L10n.t("快速选择", "Quick Pick"))

            WorkspaceDropdownRow(
                title: L10n.t("今天", "Today"),
                systemImage: "sun.max.fill",
                iconColor: Color(wsHex: "#FF9500"),
                trailingBadge: weekdayFormatter.string(from: today),
                isSelected: isSameDay(dueDate, as: today, calendar: cal),
                accentColor: resolvedAccent
            ) {
                applyQuickDate(today, calendar: cal)
            }

            WorkspaceDropdownRow(
                title: L10n.t("明天", "Tomorrow"),
                systemImage: "sunrise.fill",
                iconColor: Color(wsHex: "#FF9500"),
                trailingBadge: weekdayFormatter.string(from: tomorrow),
                isSelected: isSameDay(dueDate, as: tomorrow, calendar: cal),
                accentColor: resolvedAccent
            ) {
                applyQuickDate(tomorrow, calendar: cal)
            }

            WorkspaceDropdownRow(
                title: L10n.t("下周", "Next Week"),
                systemImage: "calendar.badge.clock",
                iconColor: Color(wsHex: "#AF52DE"),
                trailingBadge: shortMonthDayFormatter.string(from: nextWeek),
                isSelected: isSameDay(dueDate, as: nextWeek, calendar: cal),
                accentColor: resolvedAccent
            ) {
                applyQuickDate(nextWeek, calendar: cal)
            }

            if showsClearOption {
                WorkspaceDropdownRow(
                    title: L10n.t("无截止日期", "No Due Date"),
                    systemImage: "xmark.circle",
                    iconColor: .secondary,
                    isSelected: dueDate == nil,
                    accentColor: resolvedAccent
                ) {
                    commitDateAndTime(nil, false)
                    if dismissOnQuickPick {
                        onDismiss?()
                    }
                }
            }

            WorkspaceDropdownDivider()

            DatePicker(
                "",
                selection: Binding<Date>(
                    get: { dueDate ?? today },
                    set: { pickedDay in
                        let keep = hasTime && allowsTimeSelection
                        let merged = mergedDay(pickedDay, preservingTimeFrom: dueDate, keepTime: keep, calendar: cal)
                        commitDateAndTime(merged, keep)
                    }
                ),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            .environment(\.locale, l10n.effectiveLocale)
            .tint(resolvedAccent)
            .padding(.horizontal, 4)

            if allowsTimeSelection {
                WorkspaceDropdownDivider()
                timeControlsSection(resolvedAccent: resolvedAccent, now: now, calendar: cal)
            }
        }
        .frame(width: 256)
    }

    // MARK: Custom Time Toggle & Stepper Pills

    @ViewBuilder
    private func timeControlsSection(resolvedAccent: Color, now: Date, calendar: Calendar) -> some View {
        let includeTimeBinding = Binding<Bool>(
            get: { hasTime && dueDate != nil },
            set: { enabled in
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    if enabled {
                        let base = dueDate ?? calendar.startOfDay(for: now)
                        let timed = Self.smartDefaultTimedDate(from: base, now: now, calendar: calendar)
                        commitDateAndTime(timed, true)
                    } else if let existing = dueDate {
                        commitDateAndTime(calendar.startOfDay(for: existing), false)
                    } else {
                        commitDateAndTime(nil, false)
                    }
                }
            }
        )

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle((hasTime && dueDate != nil) ? resolvedAccent : .secondary)
                    .frame(width: 16, height: 16)

                Text(L10n.t("包含时间", "Include Time"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                WorkspaceCapsuleSwitch(
                    label: L10n.t("包含时间", "Include Time"),
                    isOn: includeTimeBinding,
                    accentColor: resolvedAccent
                )
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 3)

            if hasTime, let activeDate = dueDate {
                customHourMinuteBar(activeDate: activeDate, resolvedAccent: resolvedAccent, calendar: calendar)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private func customHourMinuteBar(activeDate: Date, resolvedAccent: Color, calendar: Calendar) -> some View {
        let hour24 = calendar.component(.hour, from: activeDate)
        let minute = calendar.component(.minute, from: activeDate)
        let isPM = hour24 >= 12
        let displayHour12: Int = {
            let mod = hour24 % 12
            return mod == 0 ? 12 : mod
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                DateTimeUnitStepperPill(
                    displayText: String(format: "%d", displayHour12),
                    accessibilityTitle: L10n.t("小时", "Hour"),
                    onDecrement: { stepHour(by: -1, from: activeDate, calendar: calendar) },
                    onIncrement: { stepHour(by: 1, from: activeDate, calendar: calendar) }
                )

                Text(":")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)

                DateTimeUnitStepperPill(
                    displayText: String(format: "%02d", minute),
                    accessibilityTitle: L10n.t("分钟", "Minute"),
                    onDecrement: { stepMinute(by: -5, from: activeDate, calendar: calendar) },
                    onIncrement: { stepMinute(by: 5, from: activeDate, calendar: calendar) }
                )

                Spacer(minLength: 4)

                DateTimeMeridiemPill(
                    isPM: isPM,
                    accentColor: resolvedAccent
                ) {
                    toggleMeridiem(from: activeDate, calendar: calendar)
                }
            }

            HStack(spacing: 5) {
                ForEach(
                    [
                        (L10n.t("09:00", "9 AM"), 9, 0),
                        (L10n.t("13:00", "1 PM"), 13, 0),
                        (L10n.t("17:00", "5 PM"), 17, 0),
                        (L10n.t("20:00", "8 PM"), 20, 0)
                    ],
                    id: \.0
                ) { preset in
                    let isPresetSelected = (hour24 == preset.1 && minute == preset.2)
                    DateTimeQuickPresetChip(
                        label: preset.0,
                        isSelected: isPresetSelected,
                        accentColor: resolvedAccent
                    ) {
                        setExactTime(hour: preset.1, minute: preset.2, on: activeDate, calendar: calendar)
                    }
                }
            }
        }
    }

    // MARK: Date Math Helpers

    private func commitDateAndTime(_ nextDate: Date?, _ nextHasTime: Bool) {
        let normalizedHasTime = (nextDate != nil && allowsTimeSelection) ? nextHasTime : false
        if let onDateAndTimeChange {
            onDateAndTimeChange(nextDate, normalizedHasTime)
        } else {
            dueDate = nextDate
            if allowsTimeSelection {
                hasTime = normalizedHasTime
            }
        }
    }

    private func isSameDay(_ candidate: Date?, as target: Date, calendar: Calendar) -> Bool {
        guard let candidate else { return false }
        return calendar.isDate(candidate, inSameDayAs: target)
    }

    private func applyQuickDate(_ day: Date, calendar: Calendar) {
        let keep = hasTime && allowsTimeSelection
        let merged = mergedDay(day, preservingTimeFrom: dueDate, keepTime: keep, calendar: calendar)
        commitDateAndTime(merged, keep)
        if dismissOnQuickPick {
            onDismiss?()
        }
    }

    private func mergedDay(
        _ newDay: Date,
        preservingTimeFrom previous: Date?,
        keepTime: Bool,
        calendar: Calendar
    ) -> Date {
        let dayStart = calendar.startOfDay(for: newDay)
        guard keepTime else { return dayStart }
        let timeSource = previous ?? Self.smartDefaultTimedDate(from: dayStart, now: Date(), calendar: calendar)
        let hour = calendar.component(.hour, from: timeSource)
        let minute = calendar.component(.minute, from: timeSource)
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart) ?? dayStart
    }

    private static func smartDefaultTimedDate(from baseDate: Date, now: Date, calendar: Calendar) -> Date {
        let existingHour = calendar.component(.hour, from: baseDate)
        let existingMinute = calendar.component(.minute, from: baseDate)
        if existingHour != 0 || existingMinute != 0 {
            return baseDate
        }
        let dayStart = calendar.startOfDay(for: baseDate)
        if calendar.isDate(dayStart, inSameDayAs: now) {
            let nextHour = min(max(calendar.component(.hour, from: now) + 1, 9), 23)
            return calendar.date(bySettingHour: nextHour, minute: 0, second: 0, of: dayStart) ?? dayStart
        }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dayStart) ?? dayStart
    }

    private func stepHour(by delta: Int, from current: Date, calendar: Calendar) {
        let dayStart = calendar.startOfDay(for: current)
        let curHour = calendar.component(.hour, from: current)
        let curMin = calendar.component(.minute, from: current)
        let wrappedHour = ((curHour + delta) % 24 + 24) % 24
        let next = calendar.date(bySettingHour: wrappedHour, minute: curMin, second: 0, of: dayStart) ?? current
        commitDateAndTime(next, true)
    }

    private func stepMinute(by delta: Int, from current: Date, calendar: Calendar) {
        let dayStart = calendar.startOfDay(for: current)
        let curHour = calendar.component(.hour, from: current)
        let curMin = calendar.component(.minute, from: current)
        let snappedBase: Int = (curMin % 5 == 0)
            ? (curMin + delta)
            : (delta > 0 ? ((curMin / 5) + 1) * 5 : (curMin / 5) * 5)
        let wrappedMin = ((snappedBase % 60) + 60) % 60
        let next = calendar.date(bySettingHour: curHour, minute: wrappedMin, second: 0, of: dayStart) ?? current
        commitDateAndTime(next, true)
    }

    private func toggleMeridiem(from current: Date, calendar: Calendar) {
        let dayStart = calendar.startOfDay(for: current)
        let curHour = calendar.component(.hour, from: current)
        let curMin = calendar.component(.minute, from: current)
        let nextHour = curHour >= 12 ? (curHour - 12) : (curHour + 12)
        let next = calendar.date(bySettingHour: nextHour, minute: curMin, second: 0, of: dayStart) ?? current
        commitDateAndTime(next, true)
    }

    private func setExactTime(hour: Int, minute: Int, on current: Date, calendar: Calendar) {
        let dayStart = calendar.startOfDay(for: current)
        let next = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart) ?? current
        commitDateAndTime(next, true)
    }
}

/// Ready-to-use Due Date pill button presenting `WorkspaceCustomDatePopover` in a clean SwiftUI popover.
public struct WorkspaceDueDateDropdownPill: View {
    @Binding public var dueDate: Date?
    @Binding public var hasTime: Bool
    public let allowsTimeSelection: Bool
    public let placeholder: String
    public let isCompleted: Bool
    public let height: CGFloat
    public let accentColor: Color
    public let arrowEdge: Edge
    public let onDateAndTimeChange: ((Date?, Bool) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isPresented: Bool = false
    @State private var isHovering: Bool = false

    public init(
        dueDate: Binding<Date?>,
        hasTime: Binding<Bool>,
        allowsTimeSelection: Bool = true,
        placeholder: String = L10n.t("添加日期", "Add Date"),
        isCompleted: Bool = false,
        height: CGFloat = 26,
        accentColor: Color = WorkspaceDesignTokens.accentBlue,
        arrowEdge: Edge = .bottom,
        onDateAndTimeChange: ((Date?, Bool) -> Void)? = nil
    ) {
        self._dueDate = dueDate
        self._hasTime = hasTime
        self.allowsTimeSelection = allowsTimeSelection
        self.placeholder = placeholder
        self.isCompleted = isCompleted
        self.height = height
        self.accentColor = accentColor
        self.arrowEdge = arrowEdge
        self.onDateAndTimeChange = onDateAndTimeChange
    }

    public var body: some View {
        let _ = l10n.language
        let resolvedAccent = WorkspaceDesignTokens.resolvedDropdownAccent(accentColor, scheme: colorScheme)
        let overdueTint = WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme)
        let isOverdue: Bool = {
            guard !isCompleted, let dueDate else { return false }
            if hasTime { return dueDate < Date() }
            return dueDate < Calendar.current.startOfDay(for: Date())
        }()

        let activeTint: Color? = {
            guard dueDate != nil else { return nil }
            return isOverdue ? overdueTint : resolvedAccent
        }()
        let foreground: Color = activeTint ?? .secondary
        let fill: Color = {
            if let activeTint {
                let alpha: Double = colorScheme == .dark
                    ? ((isPresented || isHovering) ? 0.26 : 0.18)
                    : ((isPresented || isHovering) ? 0.20 : 0.12)
                return activeTint.opacity(alpha)
            }
            return (isPresented || isHovering)
                ? WorkspaceDesignTokens.hoverFill(colorScheme)
                : WorkspaceDesignTokens.chipFill(colorScheme)
        }()

        WorkspacePopoverDropdown(
            isPresented: $isPresented,
            arrowEdge: arrowEdge,
            minMenuWidth: 268,
            maxMenuWidth: 268,
            maxMenuHeight: 540
        ) { isOpen in
            HStack(spacing: 5) {
                Image(systemName: isOverdue ? "calendar.badge.exclamationmark" : "calendar")
                    .font(.system(size: 11, weight: .medium))

                Text(formattedLabel)
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: dueDate != nil ? .medium : .regular))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(WorkspaceDesignTokens.microSpring, value: isOpen)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .frame(height: height)
            .background(fill, in: Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        activeTint?.opacity(colorScheme == .dark ? 0.30 : 0.18)
                            ?? (isOpen ? resolvedAccent.opacity(0.55) : WorkspaceDesignTokens.border(colorScheme)),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule(style: .continuous))
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovering = hovering
                }
            }
        } content: { dismiss in
            WorkspaceCustomDatePopover(
                dueDate: $dueDate,
                hasTime: $hasTime,
                allowsTimeSelection: allowsTimeSelection,
                accentColor: resolvedAccent,
                onDateAndTimeChange: onDateAndTimeChange,
                onDismiss: dismiss
            )
        }
    }

    private var formattedLabel: String {
        guard let dueDate else {
            return placeholder == "Add Date" ? L10n.t("添加日期", "Add Date") : placeholder
        }
        return WorkspaceDateFormatting.formattedDueDate(dueDate, hasTime: hasTime && allowsTimeSelection)
    }
}

// MARK: - Private Time Stepper Subcomponents

private struct DateTimeUnitStepperPill: View {
    let displayText: String
    let accessibilityTitle: String
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var hoverMinus: Bool = false
    @State private var hoverPlus: Bool = false

    var body: some View {
        let _ = l10n.language
        HStack(spacing: 0) {
            Button(action: onDecrement) {
                Image(systemName: "minus")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(hoverMinus ? .primary : .secondary)
                    .frame(width: 24, height: 26)
                    .background(hoverMinus ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hoverMinus = $0 }
            .accessibilityLabel(L10n.t("减少\(accessibilityTitle)", "Decrease \(accessibilityTitle)"))

            Text(displayText)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .frame(minWidth: 26)

            Button(action: onIncrement) {
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(hoverPlus ? .primary : .secondary)
                    .frame(width: 24, height: 26)
                    .background(hoverPlus ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
            .onHover { hoverPlus = $0 }
            .accessibilityLabel(L10n.t("增加\(accessibilityTitle)", "Increase \(accessibilityTitle)"))
        }
        .background(NotionSurfaceStyle.subtleFill(colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .strokeBorder(NotionSurfaceStyle.border(colorScheme), lineWidth: 0.75)
        )
    }
}

private struct DateTimeMeridiemPill: View {
    let isPM: Bool
    let accentColor: Color
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: onToggle) {
            HStack(spacing: 2) {
                meridiemSegment(L10n.t("上午", "AM"), active: !isPM)
                meridiemSegment(L10n.t("下午", "PM"), active: isPM)
            }
            .padding(2)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(isHovered ? NotionSurfaceStyle.hoverFill(colorScheme) : NotionSurfaceStyle.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .strokeBorder(NotionSurfaceStyle.border(colorScheme), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { isHovered = $0 }
        .accessibilityLabel(L10n.t("上午或下午", "AM or PM"))
        .accessibilityValue(isPM ? L10n.t("下午", "PM") : L10n.t("上午", "AM"))
    }

    @ViewBuilder
    private func meridiemSegment(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: active ? .bold : .medium, design: .rounded))
            .foregroundStyle(active ? Color.white : .secondary)
            .padding(.horizontal, 6)
            .frame(maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(active ? accentColor : Color.clear)
            )
    }
}

private struct DateTimeQuickPresetChip: View {
    let label: String
    let isSelected: Bool
    let accentColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isSelected ? accentColor : .secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(
                            isSelected
                                ? accentColor.opacity(colorScheme == .dark ? 0.22 : 0.13)
                                : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : NotionSurfaceStyle.subtleFill(colorScheme))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .strokeBorder(
                            isSelected ? accentColor.opacity(0.35) : NotionSurfaceStyle.border(colorScheme),
                            lineWidth: 0.75
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .workspacePointingHand()
        .onHover { isHovered = $0 }
    }
}
