import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Internal Light Paper / Dark Mode Surface Helpers

@MainActor
internal enum NotionSurfaceStyle {
    static func canvasBackground(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.canvasBackground(scheme)
    }

    static func cardBackground(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.cardBackground(scheme)
    }

    static func panelBackground(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.panelBackground(scheme)
    }

    static func subtleFill(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.subtleFill(scheme)
    }

    static func hoverFill(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.hoverFill(scheme)
    }

    static func border(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.border(scheme)
    }

    static func strongBorder(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.strongBorder(scheme)
    }

    static let overdueColor: Color = WorkspaceDesignTokens.overdueColor

    static func adaptiveColor(forHex hex: String, scheme: ColorScheme) -> Color {
        let normalized = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .uppercased()
        if normalized == "007AFF" {
            return WorkspaceDesignTokens.adaptiveAccentBlue(scheme)
        }
        return Color(wsHex: hex)
    }

    static let swatchHexes: [String] = [
        "#007AFF", "#5856D6", "#AF52DE", "#FF2D55", "#FF3B30",
        "#FF9500", "#E5A900", "#34C759", "#00C7BE", "#8E8E93"
    ]

    static let databaseIcons: [String] = [
        "checklist", "rectangle.split.3x1", "tablecells", "calendar",
        "square.grid.2x2", "tray.full", "folder.fill", "star.fill",
        "bolt.fill", "hammer.fill", "book.fill", "flag.fill"
    ]

    static func contrastingForeground(forHex hex: String) -> Color {
        let trimmed = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard trimmed.count == 6, let value = UInt64(trimmed, radix: 16) else {
            return .white
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.56 ? Color.black.opacity(0.88) : Color.white
    }

    static func shortDateText(_ date: Date, includeTime: Bool = false) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return includeTime ? "Today, \(timeFormatter.string(from: date))" : "Today"
        }
        if calendar.isDateInTomorrow(date) {
            return includeTime ? "Tomorrow, \(timeFormatter.string(from: date))" : "Tomorrow"
        }
        if calendar.isDateInYesterday(date) {
            return includeTime ? "Yesterday, \(timeFormatter.string(from: date))" : "Yesterday"
        }
        return includeTime ? dateTimeFormatter.string(from: date) : dateFormatter.string(from: date)
    }

    static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value && abs(value) < Double(Int.max) {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
            .replacingOccurrences(of: #"(\.\d*?[1-9])0+$"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\.0+$"#, with: "", options: .regularExpression)
    }

    static func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }
        return URL(string: "https://\(trimmed)")
    }

    static func monthYearText(_ date: Date) -> String {
        monthYearFormatter.string(from: date)
    }

    private static let monthYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMMM yyyy"
        return df
    }()

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df
    }()

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .none
        df.timeStyle = .short
        return df
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()
}

// MARK: - Sheet Ownership Coordinator (Prevents Duplicate Inline Sheets)

@MainActor
internal final class WorkspaceInlineSheetCoordinator {
    static let shared = WorkspaceInlineSheetCoordinator()

    var studioMountCount: Int = 0
    private var claimedOwnerId: UUID?
    private var claimedItemId: UUID?

    private init() {}

    func claimIfAvailable(ownerId: UUID, itemId: UUID) -> Bool {
        guard studioMountCount == 0 else { return false }
        if claimedOwnerId == nil || claimedOwnerId == ownerId || claimedItemId != itemId {
            claimedOwnerId = ownerId
            claimedItemId = itemId
            return true
        }
        return false
    }

    func release(ownerId: UUID) {
        if claimedOwnerId == ownerId {
            claimedOwnerId = nil
            claimedItemId = nil
        }
    }
}

// MARK: - Global Workspace Overlays Environment & View Modifier

private struct HasWorkspaceGlobalOverlaysKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

public extension EnvironmentValues {
    var hasWorkspaceGlobalOverlays: Bool {
        get { self[HasWorkspaceGlobalOverlaysKey.self] }
        set { self[HasWorkspaceGlobalOverlaysKey.self] = newValue }
    }
}

private struct WorkspaceGlobalOverlaysModifier: ViewModifier {
    @ObservedObject var store: WorkspaceStore
    let availableNotes: [(id: UUID, title: String)]
    let accentColor: Color
    let accentHex: String
    let toastBottomPadding: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @State private var didRegisterMount: Bool = false

    func body(content: Content) -> some View {
        let resolvedBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        content
            .environment(\.hasWorkspaceGlobalOverlays, true)
            .overlay(alignment: .bottom) {
                if let banner = store.activeUndoBanner {
                    WorkspaceUndoToastOverlay(
                        banner: banner,
                        accentColor: resolvedBlue,
                        onUndo: {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                store.undoLastAction()
                            }
                        },
                        onDismiss: {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                store.dismissUndoBanner()
                            }
                        }
                    )
                    .padding(.bottom, toastBottomPadding)
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(WorkspaceDesignTokens.microSpring, value: store.activeUndoBanner)
            .onAppear {
                if !didRegisterMount {
                    didRegisterMount = true
                    WorkspaceInlineSheetCoordinator.shared.studioMountCount += 1
                }
            }
            .onDisappear {
                if didRegisterMount {
                    didRegisterMount = false
                    WorkspaceInlineSheetCoordinator.shared.studioMountCount = max(
                        0,
                        WorkspaceInlineSheetCoordinator.shared.studioMountCount - 1
                    )
                }
            }
            .sheet(item: $store.inspectedItem) { item in
                ItemDetailSheet(
                    store: store,
                    itemId: item.id,
                    availableNotes: availableNotes,
                    accentColor: resolvedBlue
                )
            }
    }
}

public extension View {
    /// Mounts global Workspace sheets (`ItemDetailSheet`), `WorkspaceUndoToastOverlay`,
    /// and `WorkspaceInlineSheetCoordinator` registration on a root container (`MainWorkspaceView`)
    /// so Studio and inline database blocks share a single conflict-free presentation layer.
    func workspaceGlobalOverlays(
        store: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        accentHex: String,
        toastBottomPadding: CGFloat = 18
    ) -> some View {
        modifier(
            WorkspaceGlobalOverlaysModifier(
                store: store,
                availableNotes: availableNotes,
                accentColor: accentColor,
                accentHex: accentHex,
                toastBottomPadding: toastBottomPadding
            )
        )
    }
}

private struct DatabaseStudioLocalSheetsModifier: ViewModifier {
    @ObservedObject var store: WorkspaceStore
    let enabled: Bool
    let availableNotes: [(id: UUID, title: String)]
    let accentColor: Color
    let accentHex: String

    func body(content: Content) -> some View {
        if enabled {
            content
                .sheet(item: $store.inspectedItem) { item in
                    ItemDetailSheet(
                        store: store,
                        itemId: item.id,
                        availableNotes: availableNotes,
                        accentColor: accentColor
                    )
                }
        } else {
            content
        }
    }
}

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
private final class StudioKeyboardMonitorController: ObservableObject {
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

// MARK: - Compact View Tab Short Labels

private extension DatabaseViewType {
    var compactLabel: String {
        switch self {
        case .list: return "List"
        case .board: return "Board"
        case .table: return "Table"
        case .calendar: return "Cal"
        case .gallery: return "Cards"
        }
    }
}

// MARK: - DatabaseStudioView

/// Full multi-view Workspace Database Studio hosting Notion-style Databases
/// across List, Board, Table, Calendar, and Gallery views.
public struct DatabaseStudioView: View {
    @ObservedObject public var store: WorkspaceStore
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let accentHex: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.hasWorkspaceGlobalOverlays) private var hasWorkspaceGlobalOverlays
    @Namespace private var viewSwitcherNamespace

    @StateObject private var studioKeyMonitor = StudioKeyboardMonitorController()
    @State private var didRegisterLocalMount = false
    @State private var showRenamePopover = false
    @State private var showSchemaPopover = false
    @State private var showNewItemPopover = false
    @State private var isTitleButtonHovered = false
    @State private var isNewButtonHovered = false
    @State private var isSearchFieldFocused = false
    @State private var isSearchClearHovered = false
    @State private var isResetFiltersHovered = false

    public init(
        store: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        accentHex: String
    ) {
        self.store = store
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
    }

    private var trimmedFilterQuery: String {
        store.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        VStack(spacing: 0) {
            switch store.selectionMode {
            case .none:
                missingDatabaseView
            case .database(let dbId):
                databaseContent(databaseId: dbId)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
        .background {
            #if canImport(AppKit)
            StudioWindowAnchorRepresentable { nsView in
                studioKeyMonitor.anchorView = nsView
            }
            .frame(width: 0, height: 0)
            #endif
        }
        .overlay(alignment: .bottom) {
            if !hasWorkspaceGlobalOverlays, let banner = store.activeUndoBanner {
                WorkspaceUndoToastOverlay(
                    banner: banner,
                    accentColor: accentColor,
                    onUndo: {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.undoLastAction()
                        }
                    },
                    onDismiss: {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.dismissUndoBanner()
                        }
                    }
                )
                .padding(.bottom, 16)
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(WorkspaceDesignTokens.microSpring, value: store.activeUndoBanner)
        .onAppear {
            if !hasWorkspaceGlobalOverlays && !didRegisterLocalMount {
                didRegisterLocalMount = true
                WorkspaceInlineSheetCoordinator.shared.studioMountCount += 1
            }
            studioKeyMonitor.isPopoverPresented = showRenamePopover || showSchemaPopover || showNewItemPopover
            studioKeyMonitor.install(store: store)
        }
        .onDisappear {
            studioKeyMonitor.tearDown()
            if didRegisterLocalMount {
                didRegisterLocalMount = false
                WorkspaceInlineSheetCoordinator.shared.studioMountCount = max(
                    0,
                    WorkspaceInlineSheetCoordinator.shared.studioMountCount - 1
                )
            }
        }
        .onChange(of: showRenamePopover) { _, _ in
            studioKeyMonitor.isPopoverPresented = showRenamePopover || showSchemaPopover || showNewItemPopover
        }
        .onChange(of: showSchemaPopover) { _, _ in
            studioKeyMonitor.isPopoverPresented = showRenamePopover || showSchemaPopover || showNewItemPopover
        }
        .onChange(of: showNewItemPopover) { _, _ in
            studioKeyMonitor.isPopoverPresented = showRenamePopover || showSchemaPopover || showNewItemPopover
        }
        .onChange(of: store.activeViewType) { _, newType in
            if newType == .list && showNewItemPopover {
                showNewItemPopover = false
            }
        }
        .modifier(
            DatabaseStudioLocalSheetsModifier(
                store: store,
                enabled: !hasWorkspaceGlobalOverlays,
                availableNotes: availableNotes,
                accentColor: accentColor,
                accentHex: accentHex
            )
        )
    }

    // MARK: - Hairline Helper (0.5pt pixel-aligned)

    private var studioHairline: some View {
        Rectangle()
            .fill(WorkspaceDesignTokens.hairline(colorScheme))
            .frame(height: 0.5)
    }

    // MARK: - Database Mode (Single Clean 54pt Header + Conditional 30pt Filter Strip)

    @ViewBuilder
    private func databaseContent(databaseId: UUID) -> some View {
        if let database = store.databases.first(where: { $0.id == databaseId }) ?? store.selectedDatabase {
            let visibleCount = store.items(forDatabase: database.id, applyCurrentFilters: true).count
            let totalCount = store.items(forDatabase: database.id, applyCurrentFilters: false).count
            let showFilterStrip = shouldShowDatabaseFilterStrip

            VStack(spacing: 0) {
                databaseHeader(database: database, visibleCount: visibleCount, totalCount: totalCount)
                studioHairline

                if showFilterStrip {
                    activeFilterStrip(database: database)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    studioHairline
                }

                activeDatabaseCanvas(database: database)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .animation(WorkspaceDesignTokens.microSpring, value: showFilterStrip)
        } else {
            missingDatabaseView
        }
    }

    private var shouldShowDatabaseFilterStrip: Bool {
        store.selectedFilterPropertyId != nil
            || !store.showCompletedItems
            || !trimmedFilterQuery.isEmpty
    }

    @ViewBuilder
    private func databaseHeader(database: WorkspaceDatabase, visibleCount: Int, totalCount: Int) -> some View {
        let dbColor = NotionSurfaceStyle.adaptiveColor(forHex: database.colorHex, scheme: colorScheme)
        let countLabel = visibleCount == totalCount ? "\(totalCount)" : "\(visibleCount)/\(totalCount)"

        HStack(spacing: 10) {
            // Left: Clickable Database Identity Trigger
            Button {
                showRenamePopover = true
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: WorkspaceDesignTokens.pageBadgeCornerRadius, style: .continuous)
                            .fill(dbColor.opacity(colorScheme == .dark ? 0.22 : 0.15))
                            .frame(
                                width: WorkspaceDesignTokens.pageBadgeSize,
                                height: WorkspaceDesignTokens.pageBadgeSize
                            )
                        Image(systemName: database.icon)
                            .font(.system(size: WorkspaceDesignTokens.pageBadgeSymbol, weight: .semibold))
                            .foregroundStyle(dbColor)
                    }

                    Text(database.title)
                        .font(WorkspaceDesignTokens.pageTitleFont())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(countLabel)
                        .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(dbColor)
                        .padding(.horizontal, 7.5)
                        .frame(height: 22)
                        .background(dbColor.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            showRenamePopover || isTitleButtonHovered
                                ? WorkspaceDesignTokens.hoverFill(colorScheme)
                                : Color.clear
                        )
                )
                .animation(.easeOut(duration: 0.14), value: isTitleButtonHovered)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isTitleButtonHovered = $0 }
            .workspacePointingHand()
            .help("Database Identity, Default View & Default Stage")
            .layoutPriority(2)
            .popover(isPresented: $showRenamePopover, arrowEdge: .bottom) {
                DatabaseIdentityPopover(store: store, database: database, accentColor: accentColor)
            }

            Spacer(minLength: 6)

            // Center: Responsive 5-View Segmented Switcher (Shows labels cleanly at 1040pt / 1280px!)
            ViewThatFits(in: .horizontal) {
                databaseViewSwitcher(mode: .full, pillNamespaceId: "studioViewPillFull")
                databaseViewSwitcher(mode: .compact, pillNamespaceId: "studioViewPillCompact")
                databaseViewSwitcher(mode: .iconOnly, pillNamespaceId: "studioViewPillIcon")
            }
            .layoutPriority(1)

            Spacer(minLength: 6)

            // Right: Decluttered Search + Filter + Sort/Group + Schema (+ New in non-List views)
            HStack(spacing: 6) {
                studioSearchField(placeholder: "Filter items…")
                    .frame(minWidth: 115, idealWidth: 145, maxWidth: 168)

                databaseFilterMenu(database: database)

                databaseSortAndGroupMenu(database: database)

                StudioHeaderIconButton(
                    systemName: "slider.horizontal.3",
                    tooltip: "Manage Stages & Custom Properties",
                    isActive: showSchemaPopover,
                    showDot: false,
                    accentColor: accentColor
                ) {
                    showSchemaPopover = true
                }
                .popover(isPresented: $showSchemaPopover, arrowEdge: .bottom) {
                    DatabaseSchemaManagerPopover(store: store, database: database, accentColor: accentColor)
                }

                // In .list view, Quick Add sits right below the header; show + New only in Board/Table/Calendar/Gallery
                if store.activeViewType != .list {
                    Button {
                        showNewItemPopover = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .bold))
                            Text("New")
                                .font(.system(size: WorkspaceDesignTokens.bodySecondary, weight: .semibold))
                                .lineLimit(1)
                        }
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .frame(height: WorkspaceDesignTokens.controlHeight)
                        .foregroundStyle(Color.white)
                        .background(
                            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                                .fill(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme).opacity(isNewButtonHovered ? 0.88 : 1.0))
                        )
                        .animation(.easeOut(duration: 0.14), value: isNewButtonHovered)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isNewButtonHovered = $0 }
                    .workspacePointingHand()
                    .help("New Database Item")
                    .popover(isPresented: $showNewItemPopover, arrowEdge: .bottom) {
                        QuickNewItemPopover(store: store, database: database, accentColor: accentColor) {
                            showNewItemPopover = false
                        }
                    }
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 18)
        .frame(height: WorkspaceDesignTokens.headerHeight)
        .background(WorkspaceDesignTokens.panelBackground(colorScheme))
    }

    private enum ViewSwitcherDensity {
        case full
        case compact
        case iconOnly
    }

    @ViewBuilder
    private func databaseViewSwitcher(mode: ViewSwitcherDensity, pillNamespaceId: String) -> some View {
        HStack(spacing: 2) {
            ForEach(DatabaseViewType.allCases) { viewType in
                StudioViewTabButton(
                    viewType: viewType,
                    labelText: mode == .full ? viewType.displayName : (mode == .compact ? viewType.compactLabel : nil),
                    isSelected: store.activeViewType == viewType,
                    pillNamespace: viewSwitcherNamespace,
                    pillId: pillNamespaceId
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.activeViewType = viewType
                    }
                }
            }
        }
        .padding(2.5)
        .frame(height: WorkspaceDesignTokens.controlHeight)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8)
        )
        .fixedSize(horizontal: true, vertical: true)
    }

    // MARK: - Database Filter & Sort Icon-Pill Menus

    @ViewBuilder
    private func databaseFilterMenu(database: WorkspaceDatabase) -> some View {
        let isFiltered = store.selectedFilterPropertyId != nil || !store.showCompletedItems
        StudioHeaderMenuPill(
            systemName: "line.3.horizontal.decrease",
            tooltip: isFiltered ? "Filter Active (Click to adjust)" : "Filter & Completed Visibility",
            isActive: isFiltered,
            showDot: isFiltered,
            accentColor: accentColor,
            minMenuWidth: 225,
            maxMenuWidth: 295
        ) { dismiss in
            WorkspaceDropdownSectionHeader("Visibility")
            WorkspaceDropdownRow(
                title: "Show Completed Items",
                systemImage: store.showCompletedItems ? "checkmark.circle.fill" : "circle",
                iconColor: store.showCompletedItems ? WorkspaceDesignTokens.completedColor : .secondary,
                isSelected: store.showCompletedItems,
                accentColor: accentColor
            ) {
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    store.showCompletedItems.toggle()
                }
                dismiss()
            }

            let filterableProps = database.properties.filter { prop in
                switch prop.type {
                case .select, .multiSelect:
                    return !prop.options.isEmpty
                case .checkbox:
                    return true
                default:
                    return false
                }
            }

            if !filterableProps.isEmpty {
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(
                    title: "All Items (No Property Filter)",
                    systemImage: "line.3.horizontal.decrease.circle",
                    isSelected: store.selectedFilterPropertyId == nil,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.selectedFilterPropertyId = nil
                        store.selectedFilterValue = nil
                    }
                    dismiss()
                }

                ForEach(filterableProps) { prop in
                    WorkspaceDropdownDivider()
                    WorkspaceDropdownSectionHeader(prop.name)
                    switch prop.type {
                    case .select, .multiSelect:
                        ForEach(prop.options) { opt in
                            WorkspaceDropdownRow(
                                title: opt.label,
                                dotColor: NotionSurfaceStyle.adaptiveColor(forHex: opt.colorHex, scheme: colorScheme),
                                isSelected: store.selectedFilterPropertyId == prop.id
                                    && store.selectedFilterValue == opt.id.uuidString,
                                accentColor: accentColor
                            ) {
                                withAnimation(WorkspaceDesignTokens.microSpring) {
                                    store.selectedFilterPropertyId = prop.id
                                    store.selectedFilterValue = opt.id.uuidString
                                }
                                dismiss()
                            }
                        }
                    case .checkbox:
                        WorkspaceDropdownRow(
                            title: "Checked (Yes)",
                            systemImage: "checkmark.square.fill",
                            iconColor: WorkspaceDesignTokens.completedColor,
                            isSelected: store.selectedFilterPropertyId == prop.id
                                && store.selectedFilterValue == "Yes",
                            accentColor: accentColor
                        ) {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                store.selectedFilterPropertyId = prop.id
                                store.selectedFilterValue = "Yes"
                            }
                            dismiss()
                        }
                        WorkspaceDropdownRow(
                            title: "Unchecked (No)",
                            systemImage: "square",
                            isSelected: store.selectedFilterPropertyId == prop.id
                                && store.selectedFilterValue == "No",
                            accentColor: accentColor
                        ) {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                store.selectedFilterPropertyId = prop.id
                                store.selectedFilterValue = "No"
                            }
                            dismiss()
                        }
                    default:
                        EmptyView()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func databaseSortAndGroupMenu(database: WorkspaceDatabase) -> some View {
        let isSortedOrGrouped = store.sortKey != .manual
            || !store.sortAscending
            || (store.activeViewType == .list && store.groupByStageInList)
        let completedInDbCount = store.allItems.filter { $0.databaseId == database.id && $0.isCompleted }.count

        StudioHeaderMenuPill(
            systemName: "arrow.up.arrow.down",
            tooltip: store.sortKey == .manual ? "Sort & Group" : "Sorted by \(store.sortKey.displayName)",
            isActive: isSortedOrGrouped,
            showDot: isSortedOrGrouped,
            accentColor: accentColor,
            minMenuWidth: 215,
            maxMenuWidth: 270
        ) { dismiss in
            WorkspaceDropdownSectionHeader("Sort By")
            ForEach(WorkspaceSortKey.allCases) { key in
                let activeKey = (store.sortKey == key)
                WorkspaceDropdownRow(
                    title: key.displayName,
                    trailingBadge: activeKey ? (store.sortAscending ? "↑" : "↓") : nil,
                    trailingBadgeColor: accentColor,
                    isSelected: activeKey,
                    accentColor: accentColor
                ) {
                    if store.sortKey == key {
                        store.sortAscending.toggle()
                    } else {
                        store.sortKey = key
                        store.sortAscending = true
                    }
                    dismiss()
                }
            }

            WorkspaceDropdownRow(
                title: store.sortAscending ? "Sort Descending" : "Sort Ascending",
                systemImage: store.sortAscending ? "arrow.down" : "arrow.up",
                accentColor: accentColor
            ) {
                store.sortAscending.toggle()
                dismiss()
            }

            if store.activeViewType == .list {
                WorkspaceDropdownDivider()

                WorkspaceDropdownRow(
                    title: "Group by Stage",
                    systemImage: "square.stack.3d.up",
                    isSelected: store.groupByStageInList,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.groupByStageInList.toggle()
                    }
                    dismiss()
                }
            }

            if completedInDbCount > 0 {
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(
                    title: "Clear Completed",
                    systemImage: "trash",
                    trailingBadge: "\(completedInDbCount)",
                    trailingBadgeColor: WorkspaceDesignTokens.overdueColor,
                    isDestructive: true,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        store.clearCompletedItems(inDatabase: database.id)
                    }
                    dismiss()
                }
            }
        }
    }

    // MARK: - Conditional 30pt Active-Filter Strip (Strictly Genuine Filters Only)

    @ViewBuilder
    private func activeFilterStrip(database: WorkspaceDatabase?) -> some View {
        let query = trimmedFilterQuery
        let hasPropFilter = (database != nil && store.selectedFilterPropertyId != nil)
        let isHidingCompleted = (database != nil && !store.showCompletedItems)

        let activeChipCount = (query.isEmpty ? 0 : 1)
            + (hasPropFilter ? 1 : 0)
            + (isHidingCompleted ? 1 : 0)

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(accentColor)

                if !query.isEmpty {
                    DismissibleFilterChip(
                        icon: "magnifyingglass",
                        label: "\"\(query)\"",
                        tint: accentColor
                    ) {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.filterQuery = ""
                        }
                    }
                }

                if let database, store.selectedFilterPropertyId != nil {
                    DismissibleFilterChip(
                        icon: "tag.fill",
                        label: activePropertyFilterLabel(database: database),
                        tint: accentColor
                    ) {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.selectedFilterPropertyId = nil
                            store.selectedFilterValue = nil
                        }
                    }
                }

                if isHidingCompleted {
                    DismissibleFilterChip(
                        icon: "eye.slash",
                        label: "Hiding Completed",
                        tint: .secondary,
                        isNeutral: true
                    ) {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.showCompletedItems = true
                        }
                    }
                }

                if activeChipCount >= 2 {
                    Button {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            store.filterQuery = ""
                            store.selectedFilterPropertyId = nil
                            store.selectedFilterValue = nil
                            store.showCompletedItems = true
                        }
                    } label: {
                        Text("Reset All")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(isResetFiltersHovered ? .primary : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(isResetFiltersHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { isResetFiltersHovered = $0 }
                    .workspacePointingHand()
                }
            }
            .padding(.horizontal, 18)
        }
        .frame(height: WorkspaceDesignTokens.filterStripHeight)
        .background(WorkspaceDesignTokens.canvasBackground(colorScheme))
    }

    private func activePropertyFilterLabel(database: WorkspaceDatabase) -> String {
        guard let propId = store.selectedFilterPropertyId,
              let prop = database.properties.first(where: { $0.id == propId }) else {
            return store.selectedFilterValue ?? "Filtered"
        }
        guard let val = store.selectedFilterValue, !val.isEmpty else {
            return prop.name
        }
        switch prop.type {
        case .select, .multiSelect:
            if let optionUUID = UUID(uuidString: val),
               let opt = prop.options.first(where: { $0.id == optionUUID }) {
                return "\(prop.name): \(opt.label)"
            }
            return "\(prop.name): \(val)"
        case .checkbox:
            let lower = val.lowercased()
            if ["yes", "true", "1", "checked"].contains(lower) {
                return "\(prop.name): Checked"
            }
            if ["no", "false", "0", "unchecked"].contains(lower) {
                return "\(prop.name): Unchecked"
            }
            return "\(prop.name): \(val)"
        default:
            return "\(prop.name): \(val)"
        }
    }

    // MARK: - IME-Safe 28pt Search Field (Focus Ring + Esc Blur + Return/↓ Select First Result)

    private func focusFirstVisibleResultFromSearch() {
        if let first = store.visibleItemsForActiveDatabase().first {
            store.selectedItemId = first.id
        }
        #if canImport(AppKit)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }

    @ViewBuilder
    private func studioSearchField(placeholder: String) -> some View {
        let searchBorderColor: Color = {
            if isSearchFieldFocused {
                return accentColor
            }
            if !trimmedFilterQuery.isEmpty {
                return accentColor.opacity(0.45)
            }
            return WorkspaceDesignTokens.border(colorScheme)
        }()

        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isSearchFieldFocused ? accentColor : .secondary)

            WorkspaceCommitTextField(
                text: $store.filterQuery,
                placeholder: placeholder,
                font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .regular),
                focusToken: store.searchFocusRequestToken,
                onFocusChange: { focused in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isSearchFieldFocused = focused
                    }
                },
                onMoveDown: {
                    focusFirstVisibleResultFromSearch()
                },
                onCancel: {
                    if !store.filterQuery.isEmpty {
                        store.filterQuery = ""
                    } else {
                        #if canImport(AppKit)
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        #endif
                    }
                },
                onSubmit: {
                    focusFirstVisibleResultFromSearch()
                }
            )
            .frame(maxWidth: .infinity)

            if !store.filterQuery.isEmpty {
                Button {
                    store.filterQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isSearchClearHovered ? .primary : .secondary)
                }
                .buttonStyle(.plain)
                .onHover { isSearchClearHovered = $0 }
                .workspacePointingHand()
                .help("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: WorkspaceDesignTokens.controlHeight)
        .background(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .stroke(searchBorderColor, lineWidth: isSearchFieldFocused ? 1.25 : 0.9)
        )
        .help("Search & Filter")
    }

    // MARK: - Active Database Canvas

    @ViewBuilder
    private func activeDatabaseCanvas(database: WorkspaceDatabase) -> some View {
        switch store.activeViewType {
        case .list:
            DatabaseListView(
                store: store,
                database: database,
                compact: false,
                accentColor: WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme),
                availableNotes: availableNotes
            )
        case .board:
            KanbanBoardView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .table:
            DatabaseTableView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .calendar:
            DatabaseCalendarView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        case .gallery:
            DatabaseGalleryView(
                store: store,
                database: database,
                compact: false,
                accentColor: accentColor
            )
        }
    }

    private var missingDatabaseView: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("No Database Selected")
                .font(.system(size: WorkspaceDesignTokens.sheetTitle, weight: .semibold))
            Text("Create a new multi-view database or select one from the Files sidebar.")
                .font(WorkspaceDesignTokens.bodySecondaryFont())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("Create New Database") {
                if let created = store.createDatabase(
                    title: "New Project Database",
                    icon: "tablecells",
                    colorHex: "#007AFF",
                    defaultView: .table
                ) {
                    store.selectDatabase(created.id, viewType: created.defaultViewType)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme))
            .workspacePointingHand()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

// MARK: - Reusable Studio Header Controls & Filter Chips

private struct StudioViewTabButton: View {
    let viewType: DatabaseViewType
    let labelText: String?
    let isSelected: Bool
    let pillNamespace: Namespace.ID
    let pillId: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: viewType.iconName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                if let labelText {
                    Text(labelText)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                }
            }
            .fixedSize()
            .padding(.horizontal, labelText == nil ? 8 : 8.5)
            .frame(height: 23)
            .foregroundStyle(isSelected ? .primary : (isHovered ? .primary : .secondary))
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(WorkspaceDesignTokens.canvasBackground(colorScheme))
                        .shadow(
                            color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08),
                            radius: 2,
                            x: 0,
                            y: 1
                        )
                        .matchedGeometryEffect(id: pillId, in: pillNamespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(WorkspaceDesignTokens.hoverFill(colorScheme))
                }
            }
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
        .help(viewType.displayName)
    }
}

private struct StudioHeaderIconButton: View {
    let systemName: String
    let tooltip: String
    let isActive: Bool
    let showDot: Bool
    let accentColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemName)
                    .font(.system(size: 13.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? accentColor : .primary)
                    .frame(width: 30, height: WorkspaceDesignTokens.controlHeight)

                if showDot {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: -4, y: 4)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .fill(
                        isActive
                            ? WorkspaceDesignTokens.selectedFill(colorScheme, accent: accentColor)
                            : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .stroke(
                        isActive ? accentColor.opacity(0.35) : WorkspaceDesignTokens.border(colorScheme),
                        lineWidth: 0.8
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
        .help(tooltip)
    }
}

private struct StudioHeaderMenuPill<MenuContent: View>: View {
    let systemName: String
    let tooltip: String
    let isActive: Bool
    let showDot: Bool
    let accentColor: Color
    var minMenuWidth: CGFloat = 200
    var maxMenuWidth: CGFloat = 280
    @ViewBuilder let menuContent: (_ dismiss: @escaping () -> Void) -> MenuContent

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        WorkspacePopoverDropdown(
            arrowEdge: .bottom,
            minMenuWidth: minMenuWidth,
            maxMenuWidth: maxMenuWidth,
            maxMenuHeight: 380
        ) { isOpen in
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemName)
                    .font(.system(size: 13.5, weight: (isActive || isOpen) ? .semibold : .medium))
                    .foregroundStyle((isActive || isOpen) ? accentColor : .primary)
                    .frame(width: 30, height: WorkspaceDesignTokens.controlHeight)

                if showDot {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: -4, y: 4)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .fill(
                        (isActive || isOpen)
                            ? WorkspaceDesignTokens.selectedFill(colorScheme, accent: accentColor)
                            : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                    .stroke(
                        (isActive || isOpen) ? accentColor.opacity(0.35) : WorkspaceDesignTokens.border(colorScheme),
                        lineWidth: 0.8
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
        } content: { dismiss in
            menuContent(dismiss)
        }
        .help(tooltip)
    }
}

private struct DismissibleFilterChip: View {
    let icon: String
    let label: String
    let tint: Color
    var isNeutral: Bool = false
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .semibold))
                Text(label)
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .medium))
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .opacity(0.75)
            }
            .padding(.horizontal, 9)
            .frame(height: 22)
            .foregroundStyle(tint)
            .background(
                Capsule()
                    .fill(
                        isNeutral
                            ? (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.chipFill(colorScheme))
                            : tint.opacity(isHovered ? 0.19 : 0.12)
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
        .help("Click to remove filter")
    }
}

// MARK: - Floating Undo / Info Toast Banner

public typealias WorkspaceUndoToastView = WorkspaceUndoToastOverlay

public struct WorkspaceUndoToastOverlay: View {
    public let banner: WorkspaceUndoBanner
    public let accentColor: Color
    public let onUndo: () -> Void
    public let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isUndoHovered = false
    @State private var isCloseHovered = false

    public init(
        banner: WorkspaceUndoBanner,
        accentColor: Color,
        onUndo: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.banner = banner
        self.accentColor = accentColor
        self.onUndo = onUndo
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let resolvedBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        HStack(spacing: 10) {
            Image(systemName: banner.canUndo ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(resolvedBlue)

            Text(banner.message)
                .font(.system(size: WorkspaceDesignTokens.bodySecondary, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if banner.canUndo {
                Button(action: onUndo) {
                    HStack(spacing: 4) {
                        Text("Undo")
                            .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .semibold))
                        Text("⌘Z")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.4)
                            .opacity(0.8)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: WorkspaceDesignTokens.pillHeight)
                    .foregroundStyle(resolvedBlue)
                    .background(
                        Capsule()
                            .fill(resolvedBlue.opacity(isUndoHovered ? 0.22 : 0.14))
                    )
                }
                .buttonStyle(.plain)
                .onHover { isUndoHovered = $0 }
                .workspacePointingHand()
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(isCloseHovered ? .primary : .secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(isCloseHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isCloseHovered = $0 }
            .workspacePointingHand()
            .help("Dismiss")
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(WorkspaceDesignTokens.cardBackground(colorScheme))
        )
        .overlay(
            Capsule()
                .stroke(WorkspaceDesignTokens.strongBorder(colorScheme), lineWidth: 0.9)
        )
        .compositingGroup()
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.12),
            radius: 10,
            x: 0,
            y: 4
        )
        .padding(.horizontal, 14)
    }
}

// MARK: - Shared Hover Swatch, Icon Cell & Focus-Aware Input Box

private struct HoverColorSwatchButton: View {
    let hex: String
    let isSelected: Bool
    var size: CGFloat = 19
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(wsHex: hex))
                .frame(width: size, height: size)
                .overlay(
                    Circle()
                        .stroke(Color.primary, lineWidth: isSelected ? 2 : (isHovered ? 1 : 0))
                        .padding(-2)
                )
                .scaleEffect(isHovered ? 1.12 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
    }
}

private struct HoverIconGridButton: View {
    let icon: String
    let isSelected: Bool
    let tintColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(isSelected ? tintColor : (isHovered ? .primary : .secondary))
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(
                            isSelected
                                ? tintColor.opacity(0.16)
                                : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                        )
                )
                .scaleEffect(isHovered ? 1.05 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
    }
}

private struct WorkspaceStyledCommitField: View {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = WorkspaceDesignTokens.bodySecondary
    var height: CGFloat = 30
    var accentColor: Color = Color(wsHex: "#007AFF")
    var focusToken: Int = 0
    var onCancel: (() -> Void)? = nil
    let onSubmit: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isFocused = false

    var body: some View {
        WorkspaceCommitTextField(
            text: $text,
            placeholder: placeholder,
            font: .systemFont(ofSize: fontSize, weight: .regular),
            focusToken: focusToken,
            onFocusChange: { focused in
                withAnimation(.easeOut(duration: 0.14)) {
                    isFocused = focused
                }
            },
            onCancel: onCancel,
            onSubmit: onSubmit
        )
        .padding(.horizontal, 9)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.controlCornerRadius, style: .continuous)
                .stroke(
                    isFocused ? accentColor : WorkspaceDesignTokens.border(colorScheme),
                    lineWidth: isFocused ? 1.2 : 0.9
                )
        )
    }
}

// MARK: - Database Identity & Rename Popover (Transactional Save / Cancel, CJK IME-Safe)

private struct DatabaseIdentityPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let accentColor: Color

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var titleDraft: String
    @State private var selectedIcon: String
    @State private var selectedColorHex: String
    @State private var selectedDefaultView: DatabaseViewType
    @State private var selectedDefaultColumnId: UUID?
    @State private var focusToken: Int = 1

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    init(store: WorkspaceStore, database: WorkspaceDatabase, accentColor: Color) {
        self.store = store
        self.database = database
        self.accentColor = accentColor
        _titleDraft = State(initialValue: database.title)
        _selectedIcon = State(initialValue: database.icon)
        _selectedColorHex = State(initialValue: database.colorHex)
        _selectedDefaultView = State(initialValue: database.defaultViewType)
        _selectedDefaultColumnId = State(initialValue: database.explicitDefaultNewItemColumn?.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Database Settings")
                .font(.system(size: 15, weight: .semibold))

            WorkspaceStyledCommitField(
                text: $titleDraft,
                placeholder: "Database title",
                fontSize: WorkspaceDesignTokens.rowTitle,
                accentColor: accentColor,
                focusToken: focusToken,
                onCancel: { dismiss() },
                onSubmit: { saveAndDismiss() }
            )

            VStack(alignment: .leading, spacing: 5) {
                Text("Default View")
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 2) {
                    ForEach(DatabaseViewType.allCases) { vt in
                        StudioSegmentedOptionPill(
                            title: vt.compactLabel,
                            isChosen: selectedDefaultView == vt,
                            accentColor: accentColor
                        ) {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                selectedDefaultView = vt
                            }
                        }
                    }
                }
                .padding(2)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8)
                )
            }

            if !liveDatabase.sortedColumns.isEmpty {
                let stageOptions: [WorkspaceSelectOption<UUID?>] = [
                    WorkspaceSelectOption(
                        value: nil,
                        title: "Automatic",
                        systemImage: "sparkles",
                        iconColor: accentColor
                    )
                ] + liveDatabase.sortedColumns.enumerated().map { idx, col in
                    WorkspaceSelectOption(
                        value: Optional(col.id),
                        title: col.name,
                        dotColor: NotionSurfaceStyle.adaptiveColor(forHex: col.colorHex, scheme: colorScheme),
                        trailingBadge: col.isCompletedStage ? "Done" : "★",
                        trailingBadgeColor: col.isCompletedStage
                            ? WorkspaceDesignTokens.completedColor
                            : Color(wsHex: "#FF9500"),
                        isDividerBefore: idx == 0
                    )
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Default Stage for New Items")
                        .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                        .foregroundStyle(.secondary)
                    WorkspaceSelectDropdown(
                        selection: $selectedDefaultColumnId,
                        options: stageOptions,
                        style: .field(height: 28),
                        placeholder: "Automatic",
                        accentColor: accentColor,
                        fillsWidth: true,
                        minMenuWidth: 260,
                        maxMenuWidth: 300
                    )
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Icon")
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 6), spacing: 6) {
                    ForEach(NotionSurfaceStyle.databaseIcons, id: \.self) { icon in
                        HoverIconGridButton(
                            icon: icon,
                            isSelected: selectedIcon == icon,
                            tintColor: Color(wsHex: selectedColorHex)
                        ) {
                            selectedIcon = icon
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Color")
                    .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    ForEach(NotionSurfaceStyle.swatchHexes, id: \.self) { hex in
                        HoverColorSwatchButton(
                            hex: hex,
                            isSelected: selectedColorHex == hex,
                            size: 19
                        ) {
                            selectedColorHex = hex
                        }
                    }
                }
            }

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                .workspacePointingHand()

                Spacer()

                Button("Save Changes") {
                    saveAndDismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .keyboardShortcut(.return, modifiers: .command)
                .workspacePointingHand()
            }
        }
        .padding(14)
        .frame(width: 312)
        .onAppear {
            focusToken &+= 1
        }
    }

    private func saveAndDismiss() {
        var updated = store.databases.first(where: { $0.id == database.id }) ?? database
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            updated.title = trimmed
        }
        updated.icon = selectedIcon
        updated.colorHex = selectedColorHex
        updated.defaultViewType = selectedDefaultView
        store.updateDatabase(updated)

        let currentExplicitId = liveDatabase.explicitDefaultNewItemColumn?.id
        if selectedDefaultColumnId != currentExplicitId {
            if let chosenId = selectedDefaultColumnId,
               liveDatabase.columns.contains(where: { $0.id == chosenId }) {
                store.setDefaultColumn(databaseId: database.id, columnId: chosenId)
            } else if selectedDefaultColumnId == nil {
                store.setDefaultColumn(databaseId: database.id, columnId: nil)
            }
        }
        dismiss()
    }
}

// MARK: - Quick New Item Popover (CJK IME-Safe Return, ⌘↩ Shortcut)

private struct QuickNewItemPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let accentColor: Color
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var title: String = ""
    @State private var selectedColumnId: UUID
    @State private var priority: TaskPriority
    @State private var dueDate: Date?
    @State private var hasTime: Bool = false
    @State private var isFlagged: Bool
    @State private var focusToken: Int = 1

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    init(store: WorkspaceStore, database: WorkspaceDatabase, accentColor: Color, onDismiss: @escaping () -> Void) {
        self.store = store
        self.database = database
        self.accentColor = accentColor
        self.onDismiss = onDismiss

        let resolvedCol = store.resolvedDefaultColumn(for: database)
            ?? database.defaultNewItemColumn
            ?? database.sortedColumns.first
        _selectedColumnId = State(initialValue: resolvedCol?.id ?? UUID())

        _priority = State(initialValue: .none)
        _dueDate = State(initialValue: nil)
        _isFlagged = State(initialValue: false)
    }

    private var isTitleEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let stageOptions: [WorkspaceSelectOption<UUID>] = liveDatabase.sortedColumns.map { col in
            WorkspaceSelectOption(
                value: col.id,
                title: col.name,
                dotColor: NotionSurfaceStyle.adaptiveColor(forHex: col.colorHex, scheme: colorScheme),
                trailingBadge: col.isCompletedStage ? "Done" : nil,
                trailingBadgeColor: WorkspaceDesignTokens.completedColor
            )
        }
        let priorityOptions: [WorkspaceSelectOption<TaskPriority>] = TaskPriority.allCases.map { level in
            WorkspaceSelectOption(
                value: level,
                title: level.displayName,
                systemImage: level == .none ? "minus.circle" : level.symbolName,
                iconColor: level == .none
                    ? .secondary
                    : NotionSurfaceStyle.adaptiveColor(forHex: level.colorHex, scheme: colorScheme),
                trailingBadge: level.badgeText.isEmpty ? nil : level.badgeText,
                trailingBadgeColor: NotionSurfaceStyle.adaptiveColor(forHex: level.colorHex, scheme: colorScheme)
            )
        }

        VStack(alignment: .leading, spacing: 12) {
            Text("New Item in \(liveDatabase.title)")
                .font(.system(size: 15, weight: .semibold))

            WorkspaceStyledCommitField(
                text: $title,
                placeholder: "Task or row title…",
                fontSize: WorkspaceDesignTokens.rowTitle,
                accentColor: accentColor,
                focusToken: focusToken,
                onCancel: onDismiss,
                onSubmit: { create(openDetail: false) }
            )

            HStack(spacing: 8) {
                WorkspaceSelectDropdown(
                    selection: $selectedColumnId,
                    options: stageOptions,
                    style: .field(height: 28),
                    placeholder: "Stage",
                    accentColor: accentColor,
                    fillsWidth: true,
                    minMenuWidth: 190
                ) { _ in
                    DispatchQueue.main.async { focusToken &+= 1 }
                }

                WorkspaceSelectDropdown(
                    selection: $priority,
                    options: priorityOptions,
                    style: .field(height: 28),
                    placeholder: "Priority",
                    accentColor: accentColor,
                    fillsWidth: true,
                    minMenuWidth: 168
                ) { _ in
                    DispatchQueue.main.async { focusToken &+= 1 }
                }
                .frame(width: 126)
            }

            HStack(spacing: 10) {
                WorkspaceDueDateDropdownPill(
                    dueDate: $dueDate,
                    hasTime: $hasTime,
                    allowsTimeSelection: true,
                    placeholder: "Add Due Date",
                    height: 26,
                    accentColor: accentColor
                )

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: isFlagged ? "flag.fill" : "flag")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isFlagged ? Color(wsHex: "#FF9500") : .secondary)
                    Text("Flagged")
                        .font(WorkspaceDesignTokens.bodySecondaryFont())
                        .foregroundStyle(.secondary)
                    WorkspaceCapsuleSwitch(
                        label: "Flagged",
                        isOn: $isFlagged,
                        accentColor: Color(wsHex: "#FF9500")
                    )
                }
            }

            HStack {
                Button("Create & Inspect") {
                    create(openDetail: true)
                }
                .buttonStyle(.bordered)
                .disabled(isTitleEmpty)
                .workspacePointingHand(!isTitleEmpty)

                Spacer()

                Button("Create") {
                    create(openDetail: false)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(isTitleEmpty)
                .keyboardShortcut(.return, modifiers: .command)
                .workspacePointingHand(!isTitleEmpty)
            }
        }
        .padding(14)
        .frame(width: 334)
        .onAppear {
            focusToken &+= 1
        }
    }

    private func create(openDetail: Bool) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let created = store.createItem(
            inDatabase: liveDatabase.id,
            title: trimmed,
            columnId: selectedColumnId,
            dueDate: dueDate,
            hasTime: dueDate != nil ? hasTime : false,
            priority: priority,
            isFlagged: isFlagged,
            inheritActiveFilter: true
        )
        onDismiss()
        if openDetail, let created {
            store.openItemDetail(created)
        }
    }
}

// MARK: - Schema & Columns Manager Popover

private struct DatabaseSchemaManagerPopover: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedTab: Int = 0
    @State private var newColumnName: String = ""
    @State private var newColumnColor: String = "#007AFF"
    @State private var newColumnIsDone: Bool = false
    @State private var newColumnIsDefault: Bool = false
    @State private var newColumnWipText: String = ""
    @State private var newColumnFocusToken: Int = 0

    @State private var newPropName: String = ""
    @State private var newPropType: PropertyType = .text
    @State private var newPropOptionsText: String = ""
    @State private var newPropFocusToken: Int = 0

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                StudioSegmentedOptionPill(
                    title: "Stages / Columns",
                    isChosen: selectedTab == 0,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        selectedTab = 0
                    }
                }
                StudioSegmentedOptionPill(
                    title: "Custom Properties",
                    isChosen: selectedTab == 1,
                    accentColor: accentColor
                ) {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        selectedTab = 1
                    }
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(WorkspaceDesignTokens.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(WorkspaceDesignTokens.border(colorScheme), lineWidth: 0.8)
            )

            if selectedTab == 0 {
                columnsTab
            } else {
                propertiesTab
            }
        }
        .padding(14)
        .frame(width: 396)
    }

    private var columnsTab: some View {
        let effectiveDefaultId = liveDatabase.defaultNewItemColumn?.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Click ★ to set the default stage for new items.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(liveDatabase.sortedColumns) { col in
                        SchemaColumnRow(
                            store: store,
                            databaseId: liveDatabase.id,
                            column: col,
                            isEffectiveDefault: effectiveDefaultId == col.id,
                            canDelete: liveDatabase.columns.count > 1
                        )
                    }
                }
            }
            .frame(maxHeight: 210)

            Divider()

            Text("Add Stage Column")
                .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                WorkspaceStyledCommitField(
                    text: $newColumnName,
                    placeholder: "Column name (e.g. In Review)",
                    accentColor: accentColor,
                    focusToken: newColumnFocusToken,
                    onSubmit: submitNewColumn
                )

                WorkspaceStyledCommitField(
                    text: $newColumnWipText,
                    placeholder: "WIP",
                    accentColor: accentColor,
                    onSubmit: submitNewColumn
                )
                .frame(width: 58)
            }

            HStack(spacing: 7) {
                ForEach(NotionSurfaceStyle.swatchHexes.prefix(7), id: \.self) { hex in
                    HoverColorSwatchButton(
                        hex: hex,
                        isSelected: newColumnColor == hex,
                        size: 16
                    ) {
                        newColumnColor = hex
                    }
                }
                Spacer()
                HStack(spacing: 5) {
                    Text("Default")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    WorkspaceCapsuleSwitch(
                        label: "Default",
                        isOn: $newColumnIsDefault,
                        accentColor: Color(wsHex: "#FF9500")
                    )
                }
                HStack(spacing: 5) {
                    Text("Done")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    WorkspaceCapsuleSwitch(
                        label: "Done",
                        isOn: $newColumnIsDone,
                        accentColor: WorkspaceDesignTokens.completedColor
                    )
                }
            }

            HStack {
                Spacer()
                let canAdd = !newColumnName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button("Add Column") {
                    submitNewColumn()
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(!canAdd)
                .workspacePointingHand(canAdd)
            }
        }
    }

    private func submitNewColumn() {
        let trimmed = newColumnName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let wip = Int(newColumnWipText.trimmingCharacters(in: .whitespacesAndNewlines))
        store.addColumn(
            databaseId: liveDatabase.id,
            name: trimmed,
            colorHex: newColumnColor,
            wipLimit: (wip ?? 0) > 0 ? wip : nil,
            isCompletedStage: newColumnIsDone,
            isDefaultNewItemStage: newColumnIsDefault
        )
        newColumnName = ""
        newColumnWipText = ""
        newColumnIsDone = false
        newColumnIsDefault = false
        newColumnFocusToken &+= 1
    }

    private var propertiesTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if liveDatabase.properties.isEmpty {
                Text("No custom properties yet. Add one below to enrich Table, Board, and Gallery views.")
                    .font(.system(size: WorkspaceDesignTokens.pillBadge))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(liveDatabase.properties) { prop in
                            SchemaPropertyRow(
                                store: store,
                                databaseId: liveDatabase.id,
                                prop: prop,
                                accentColor: accentColor
                            )
                        }
                    }
                }
                .frame(maxHeight: 190)
            }

            Divider()

            Text("Add Custom Property")
                .font(WorkspaceDesignTokens.pillBadgeFont(weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                WorkspaceStyledCommitField(
                    text: $newPropName,
                    placeholder: "Property name",
                    accentColor: accentColor,
                    focusToken: newPropFocusToken,
                    onSubmit: submitNewProperty
                )

                let propTypeOptions: [WorkspaceSelectOption<PropertyType>] = PropertyType.allCases.map { pt in
                    WorkspaceSelectOption(
                        value: pt,
                        title: pt.displayName,
                        systemImage: pt.iconName,
                        iconColor: accentColor
                    )
                }
                WorkspaceSelectDropdown(
                    selection: $newPropType,
                    options: propTypeOptions,
                    style: .field(height: 30),
                    placeholder: "Type",
                    accentColor: accentColor,
                    fillsWidth: true,
                    minMenuWidth: 175
                )
                .frame(width: 142)
            }

            if newPropType == .select || newPropType == .multiSelect {
                WorkspaceStyledCommitField(
                    text: $newPropOptionsText,
                    placeholder: "Options (comma-separated, e.g. Low, Medium, High)",
                    fontSize: WorkspaceDesignTokens.pillBadge,
                    accentColor: accentColor,
                    onSubmit: submitNewProperty
                )
            }

            HStack {
                Spacer()
                let canAdd = !newPropName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button("Add Property") {
                    submitNewProperty()
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(!canAdd)
                .workspacePointingHand(canAdd)
            }
        }
    }

    private func submitNewProperty() {
        let trimmed = newPropName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let options: [PropertyOption]
        if newPropType == .select || newPropType == .multiSelect {
            let rawLabels = newPropOptionsText
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            options = rawLabels.enumerated().map { idx, label in
                PropertyOption(
                    label: label,
                    colorHex: NotionSurfaceStyle.swatchHexes[idx % NotionSurfaceStyle.swatchHexes.count]
                )
            }
        } else {
            options = []
        }
        store.addProperty(databaseId: liveDatabase.id, name: trimmed, type: newPropType, options: options)
        newPropName = ""
        newPropOptionsText = ""
        newPropFocusToken &+= 1
    }
}

private struct SchemaPropertyRow: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID
    let prop: DatabasePropertySchema
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @State private var isTableHovered = false
    @State private var isCardHovered = false
    @State private var isDeleteHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: prop.type.iconName)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(prop.name)
                    .font(.system(size: WorkspaceDesignTokens.bodySecondary, weight: .medium))
                Text(prop.type.displayName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                var updated = prop
                updated.isVisibleInTable.toggle()
                store.updateProperty(databaseId: databaseId, property: updated)
            } label: {
                Text("Table")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .foregroundStyle(prop.isVisibleInTable ? accentColor : (isTableHovered ? .primary : .secondary))
                    .background(
                        Capsule().fill(
                            prop.isVisibleInTable
                                ? accentColor.opacity(isTableHovered ? 0.20 : 0.14)
                                : (isTableHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                        )
                    )
            }
            .buttonStyle(.plain)
            .onHover { isTableHovered = $0 }
            .workspacePointingHand()

            Button {
                var updated = prop
                updated.isVisibleInCard.toggle()
                store.updateProperty(databaseId: databaseId, property: updated)
            } label: {
                Text("Card")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .foregroundStyle(prop.isVisibleInCard ? accentColor : (isCardHovered ? .primary : .secondary))
                    .background(
                        Capsule().fill(
                            prop.isVisibleInCard
                                ? accentColor.opacity(isCardHovered ? 0.20 : 0.14)
                                : (isCardHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : WorkspaceDesignTokens.subtleFill(colorScheme))
                        )
                    )
            }
            .buttonStyle(.plain)
            .onHover { isCardHovered = $0 }
            .workspacePointingHand()

            Button(role: .destructive) {
                store.deleteProperty(databaseId: databaseId, propertyId: prop.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(isDeleteHovered ? WorkspaceDesignTokens.overdueColor : .secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(isDeleteHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isDeleteHovered = $0 }
            .workspacePointingHand()
            .help("Delete property")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            WorkspaceDesignTokens.subtleFill(colorScheme),
            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        )
    }
}

private struct SchemaColumnRow: View {
    @ObservedObject var store: WorkspaceStore
    let databaseId: UUID
    let column: KanbanColumn
    let isEffectiveDefault: Bool
    let canDelete: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var nameDraft: String
    @State private var isStarHovered = false
    @State private var isDoneHovered = false
    @State private var isDeleteHovered = false

    init(
        store: WorkspaceStore,
        databaseId: UUID,
        column: KanbanColumn,
        isEffectiveDefault: Bool,
        canDelete: Bool
    ) {
        self.store = store
        self.databaseId = databaseId
        self.column = column
        self.isEffectiveDefault = isEffectiveDefault
        self.canDelete = canDelete
        _nameDraft = State(initialValue: column.name)
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color(wsHex: column.colorHex))
                .frame(width: 9, height: 9)

            WorkspaceCommitTextField(
                text: $nameDraft,
                placeholder: "Stage name",
                font: .systemFont(ofSize: WorkspaceDesignTokens.bodySecondary, weight: .medium),
                onFocusChange: { focused in
                    if !focused {
                        commitRename()
                    }
                },
                onCancel: {
                    nameDraft = column.name
                    #if canImport(AppKit)
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    #endif
                },
                onSubmit: commitRename
            )
            .frame(maxWidth: .infinity)

            if isEffectiveDefault {
                Text("Default")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(wsHex: "#FF9500"))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(wsHex: "#FF9500").opacity(0.14), in: Capsule())
            }

            if column.isCompletedStage {
                Text("Done")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WorkspaceDesignTokens.completedColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(WorkspaceDesignTokens.completedColor.opacity(0.14), in: Capsule())
            }

            // Default Stage Star Toggle
            Button {
                if column.isDefaultNewItemStage {
                    store.setDefaultColumn(databaseId: databaseId, columnId: nil)
                } else {
                    store.setDefaultColumn(databaseId: databaseId, columnId: column.id)
                }
            } label: {
                Image(systemName: isEffectiveDefault ? "star.fill" : "star")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(
                        isEffectiveDefault
                            ? Color(wsHex: "#FF9500")
                            : (isStarHovered ? Color(wsHex: "#FF9500") : .secondary)
                    )
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(isStarHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isStarHovered = $0 }
            .workspacePointingHand()
            .help("Default stage for new items")

            // Completed Stage Toggle
            Button {
                var updated = column
                updated.isCompletedStage.toggle()
                store.updateColumn(databaseId: databaseId, column: updated)
            } label: {
                Image(systemName: column.isCompletedStage ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(
                        column.isCompletedStage
                            ? WorkspaceDesignTokens.completedColor
                            : (isDoneHovered ? .primary : .secondary)
                    )
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(isDoneHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isDoneHovered = $0 }
            .workspacePointingHand()
            .help("Toggle whether moving items here marks them completed")

            if canDelete {
                Button(role: .destructive) {
                    store.deleteColumn(databaseId: databaseId, columnId: column.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isDeleteHovered ? WorkspaceDesignTokens.overdueColor : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(isDeleteHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .onHover { isDeleteHovered = $0 }
                .workspacePointingHand()
                .help("Delete stage")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            WorkspaceDesignTokens.subtleFill(colorScheme),
            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        )
        .onChange(of: column.name) { _, newValue in
            if nameDraft != newValue {
                nameDraft = newValue
            }
        }
        .onDisappear {
            commitRename()
        }
    }

    private func commitRename() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if nameDraft != column.name {
                nameDraft = column.name
            }
            return
        }
        guard trimmed != column.name else { return }
        var updated = column
        updated.name = trimmed
        store.updateColumn(databaseId: databaseId, column: updated)
    }
}

// MARK: - Segmented Option Pill

private struct StudioSegmentedOptionPill: View {
    let title: String
    let isChosen: Bool
    let accentColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: isChosen ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(isChosen ? accentColor : (isHovered ? .primary : .secondary))
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(
                            isChosen
                                ? WorkspaceDesignTokens.cardBackground(colorScheme)
                                : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                        )
                )
                .shadow(
                    color: isChosen ? WorkspaceDesignTokens.cardShadow(colorScheme) : .clear,
                    radius: isChosen ? 1.5 : 0,
                    y: isChosen ? 0.5 : 0
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .workspacePointingHand()
    }
}

// MARK: - InlineDatabaseBlockView

/// Embedded Notion-like database block rendered inside any Note document.
public struct InlineDatabaseBlockView: View {
    @ObservedObject public var store: WorkspaceStore
    public let databaseId: UUID
    public let preferredViewType: DatabaseViewType?
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let onOpenFullStudio: (UUID, DatabaseViewType) -> Void
    public let onDeleteBlock: (() -> Void)?
    public let onUpdateBlock: ((UUID, DatabaseViewType) -> Void)?
    public let contextNoteId: UUID?

    @Environment(\.colorScheme) private var colorScheme

    @State private var activeDatabaseId: UUID
    @State private var currentViewType: DatabaseViewType
    @State private var scopeToContextNote: Bool
    @State private var didResolveInitialViewType: Bool = false
    @State private var localInspectedItem: WorkspaceItem?
    @State private var blockInstanceId = UUID()
    @State private var isSelectorHovered = false
    @State private var isOpenStudioHovered = false
    @State private var isDeleteBlockHovered = false
    @State private var hoveredViewTab: DatabaseViewType?
    @State private var hoveredScopeThisNote = false
    @State private var hoveredScopeAll = false

    public init(
        store: WorkspaceStore,
        databaseId: UUID,
        preferredViewType: DatabaseViewType?,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        onOpenFullStudio: @escaping (UUID, DatabaseViewType) -> Void,
        onDeleteBlock: (() -> Void)? = nil,
        onUpdateBlock: ((UUID, DatabaseViewType) -> Void)? = nil,
        contextNoteId: UUID? = nil
    ) {
        self.store = store
        self.databaseId = databaseId
        self.preferredViewType = preferredViewType
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.onOpenFullStudio = onOpenFullStudio
        self.onDeleteBlock = onDeleteBlock
        self.onUpdateBlock = onUpdateBlock
        self.contextNoteId = contextNoteId
        _activeDatabaseId = State(initialValue: databaseId)
        _currentViewType = State(initialValue: preferredViewType ?? .board)
        _scopeToContextNote = State(initialValue: contextNoteId != nil && (preferredViewType ?? .board) == .list)
    }

    private var resolvedBlockAccent: Color {
        WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
    }

    private var activeDatabase: WorkspaceDatabase? {
        store.databases.first(where: { $0.id == activeDatabaseId })
    }

    public var body: some View {
        VStack(spacing: 0) {
            blockHeader
            Divider()
            blockContent
        }
        .background(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous)
                .fill(NotionSurfaceStyle.cardBackground(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous)
                .stroke(NotionSurfaceStyle.border(colorScheme), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: WorkspaceDesignTokens.cardCornerRadius, style: .continuous))
        .onAppear {
            if preferredViewType == nil, let db = activeDatabase {
                currentViewType = db.defaultViewType
                if !didResolveInitialViewType && contextNoteId != nil && db.defaultViewType == .list {
                    scopeToContextNote = true
                }
            }
            didResolveInitialViewType = true
        }
        .onChange(of: databaseId) { _, newId in
            if activeDatabaseId != newId {
                activeDatabaseId = newId
            }
        }
        .onChange(of: preferredViewType) { _, newView in
            if let newView {
                if currentViewType != newView {
                    currentViewType = newView
                }
            } else if let db = activeDatabase, currentViewType != db.defaultViewType {
                currentViewType = db.defaultViewType
            }
        }
        .onChange(of: store.inspectedItem?.id) { _, _ in
            guard let item = store.inspectedItem else {
                localInspectedItem = nil
                WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
                return
            }
            if item.databaseId == activeDatabaseId,
               WorkspaceInlineSheetCoordinator.shared.claimIfAvailable(ownerId: blockInstanceId, itemId: item.id) {
                localInspectedItem = item
            }
        }
        .onDisappear {
            WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
        }
        .sheet(item: $localInspectedItem, onDismiss: {
            WorkspaceInlineSheetCoordinator.shared.release(ownerId: blockInstanceId)
            if store.inspectedItem?.databaseId == activeDatabaseId {
                store.inspectedItem = nil
            }
        }) { item in
            ItemDetailSheet(
                store: store,
                itemId: item.id,
                availableNotes: availableNotes,
                accentColor: resolvedBlockAccent
            )
        }
    }

    private var blockHeader: some View {
        HStack(spacing: 8) {
            // Database Selector Dropdown (Custom SwiftUI Popover — Zero AppKit NSMenu!)
            WorkspacePopoverDropdown(
                arrowEdge: .bottom,
                minMenuWidth: 210,
                maxMenuWidth: 280
            ) { isOpen in
                HStack(spacing: 6) {
                    if let db = activeDatabase {
                        Image(systemName: db.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(NotionSurfaceStyle.adaptiveColor(forHex: db.colorHex, scheme: colorScheme))
                        Text(db.title)
                            .font(.system(size: WorkspaceDesignTokens.compactRowTitle, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    } else {
                        Image(systemName: "tray")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text("Select Database")
                            .font(.system(size: WorkspaceDesignTokens.compactRowTitle, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isOpen ? resolvedBlockAccent : .secondary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill((isSelectorHovered || isOpen) ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                )
                .animation(.easeOut(duration: 0.14), value: isSelectorHovered)
                .contentShape(Rectangle())
                .onHover { isSelectorHovered = $0 }
            } content: { dismiss in
                WorkspaceDropdownSectionHeader("Switch Database")
                ForEach(store.databases) { db in
                    let count = store.items(forDatabase: db.id, applyCurrentFilters: false).count
                    WorkspaceDropdownRow(
                        title: db.title,
                        systemImage: db.icon,
                        iconColor: NotionSurfaceStyle.adaptiveColor(forHex: db.colorHex, scheme: colorScheme),
                        trailingBadge: "\(count)",
                        isSelected: activeDatabaseId == db.id,
                        accentColor: resolvedBlockAccent
                    ) {
                        if activeDatabaseId != db.id {
                            activeDatabaseId = db.id
                            onUpdateBlock?(db.id, currentViewType)
                        }
                        dismiss()
                    }
                }
            }
            .fixedSize()

            if let db = activeDatabase {
                let allDbItems = store.items(forDatabase: db.id, applyCurrentFilters: false)
                let itemCount: Int = {
                    if currentViewType == .list, scopeToContextNote, let contextNoteId {
                        return allDbItems.filter { $0.linkedNoteId == contextNoteId }.count
                    }
                    return allDbItems.count
                }()
                Text("\(itemCount)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
            }

            if contextNoteId != nil && currentViewType == .list {
                noteScopeSegmentedPill
            }

            Spacer(minLength: 8)

            // Compact View Switcher Pills
            HStack(spacing: 2) {
                ForEach(DatabaseViewType.allCases) { viewType in
                    let isSelected = currentViewType == viewType
                    let isHovered = hoveredViewTab == viewType
                    Button {
                        if currentViewType != viewType {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                currentViewType = viewType
                            }
                            onUpdateBlock?(activeDatabaseId, viewType)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: viewType.iconName)
                                .font(.system(size: WorkspaceDesignTokens.pillSymbol, weight: .medium))
                            if isSelected {
                                Text(viewType.displayName)
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                        }
                        .padding(.horizontal, isSelected ? 8 : 6)
                        .padding(.vertical, 4)
                        .foregroundStyle(isSelected ? resolvedBlockAccent : (isHovered ? .primary : .secondary))
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(
                                    isSelected
                                        ? resolvedBlockAccent.opacity(colorScheme == .dark ? 0.20 : 0.13)
                                        : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                                )
                        )
                        .animation(.easeOut(duration: 0.14), value: isHovered)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        if hovering {
                            hoveredViewTab = viewType
                        } else if hoveredViewTab == viewType {
                            hoveredViewTab = nil
                        }
                    }
                    .workspacePointingHand()
                    .help(viewType.displayName)
                }
            }
            .padding(2)
            .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Button {
                onOpenFullStudio(activeDatabaseId, currentViewType)
            } label: {
                HStack(spacing: 4) {
                    Text("Open Studio")
                        .font(.system(size: 11.5, weight: .medium))
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: WorkspaceDesignTokens.pillSymbol))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(resolvedBlockAccent)
                .background(
                    resolvedBlockAccent.opacity(isOpenStudioHovered ? 0.18 : 0.10),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .animation(.easeOut(duration: 0.14), value: isOpenStudioHovered)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isOpenStudioHovered = $0 }
            .workspacePointingHand()

            if let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isDeleteBlockHovered ? WorkspaceDesignTokens.adaptiveOverdueColor(colorScheme) : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(isDeleteBlockHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                        )
                        .animation(.easeOut(duration: 0.14), value: isDeleteBlockHovered)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { isDeleteBlockHovered = $0 }
                .workspacePointingHand()
                .help("Remove embedded database block")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(NotionSurfaceStyle.panelBackground(colorScheme))
    }

    @ViewBuilder
    private var noteScopeSegmentedPill: some View {
        HStack(spacing: 2) {
            Button {
                #if canImport(AppKit)
                NSApp.keyWindow?.makeFirstResponder(nil)
                #endif
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    scopeToContextNote = true
                }
            } label: {
                Text("This Note")
                    .font(.system(size: 11, weight: scopeToContextNote ? .semibold : .medium))
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .foregroundStyle(scopeToContextNote ? resolvedBlockAccent : (hoveredScopeThisNote ? .primary : .secondary))
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(
                                scopeToContextNote
                                    ? resolvedBlockAccent.opacity(colorScheme == .dark ? 0.20 : 0.13)
                                    : (hoveredScopeThisNote ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                            )
                    )
                    .animation(.easeOut(duration: 0.14), value: hoveredScopeThisNote)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveredScopeThisNote = $0 }
            .workspacePointingHand()
            .help("Show only items linked to this note")

            Button {
                #if canImport(AppKit)
                NSApp.keyWindow?.makeFirstResponder(nil)
                #endif
                withAnimation(WorkspaceDesignTokens.microSpring) {
                    scopeToContextNote = false
                }
            } label: {
                Text("All")
                    .font(.system(size: 11, weight: !scopeToContextNote ? .semibold : .medium))
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .foregroundStyle(!scopeToContextNote ? resolvedBlockAccent : (hoveredScopeAll ? .primary : .secondary))
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(
                                !scopeToContextNote
                                    ? resolvedBlockAccent.opacity(colorScheme == .dark ? 0.20 : 0.13)
                                    : (hoveredScopeAll ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                            )
                    )
                    .animation(.easeOut(duration: 0.14), value: hoveredScopeAll)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveredScopeAll = $0 }
            .workspacePointingHand()
            .help("Show all items in this list")
        }
        .padding(2)
        .background(
            NotionSurfaceStyle.subtleFill(colorScheme),
            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        )
    }

    @ViewBuilder
    private var blockContent: some View {
        if let db = activeDatabase {
            Group {
                switch currentViewType {
                case .list:
                    DatabaseListView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: resolvedBlockAccent,
                        contextNoteId: contextNoteId,
                        scopeToContextNote: scopeToContextNote,
                        availableNotes: availableNotes
                    )
                case .board:
                    KanbanBoardView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: resolvedBlockAccent
                    )
                case .table:
                    DatabaseTableView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: resolvedBlockAccent
                    )
                case .calendar:
                    DatabaseCalendarView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: resolvedBlockAccent
                    )
                case .gallery:
                    DatabaseGalleryView(
                        store: store,
                        database: db,
                        compact: true,
                        accentColor: resolvedBlockAccent
                    )
                }
            }
            .frame(minHeight: 200, maxHeight: inlineMaxHeight)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Text("This embedded database is no longer available. Choose another database above.")
                    .font(.system(size: WorkspaceDesignTokens.pillBadge))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(16)
        }
    }

    private var inlineMaxHeight: CGFloat {
        switch currentViewType {
        case .list: return 290
        case .table: return 320
        case .board: return 350
        case .calendar: return 390
        case .gallery: return 360
        }
    }
}
