import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Window-Scoped Slash Menu Keyboard Controller (↑ / ↓ / Return / Esc + CJK IME Safe)

@MainActor
private final class SlashMenuKeyboardController: ObservableObject {
    var isMenuActive: Bool = false
    var onMoveSelection: ((Int) -> Void)?
    var onConfirmSelection: (() -> Void)?
    var onDismiss: (() -> Void)?

    #if canImport(AppKit)
    private var keyMonitor: Any?
    #endif

    func install() {
        tearDown()
        #if canImport(AppKit)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isMenuActive else { return event }
            if let keyWin = NSApp.keyWindow,
               let tv = keyWin.firstResponder as? NSTextView,
               tv.hasMarkedText() {
                return event
            }
            switch event.keyCode {
            case 126: // Up arrow
                self.onMoveSelection?(-1)
                return nil
            case 125: // Down arrow
                self.onMoveSelection?(1)
                return nil
            case 36, 76: // Return / Enter
                self.onConfirmSelection?()
                return nil
            case 53: // Escape
                self.onDismiss?()
                return nil
            default:
                return event
            }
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

// MARK: - Notion-Grade Multi-Column Block Page Editor (`BlockPageEditorView`)

/// Full Notion block-based page canvas supporting:
/// - Editorial Cover Banner & Clickable Emoji / SF Symbol Hero Icon
/// - Full-Width vs Standard Editorial Column (`760pt`) & Sans / Serif / Mono Typography Switch
/// - Page-level Custom Properties Strip & Linked Apple Note Badge
/// - Hover `+` & `⋮⋮` Block Action Handle Menu (Turn into, Turn into 2/3 Columns, Color, Synced Block, Move, Duplicate, Delete)
/// - Keyboard-Navigable `/` `SlashCommandMenu`
/// - Drag-and-Drop Block Reordering
/// - Live Embedded `WorkspaceDatabase` Multi-View Blocks & Synced Block Cross-Page Propagation
/// - Floating Right-Margin `BlockPageOutlineRail` Table of Contents
public struct BlockPageEditorView: View {
    private let externalBinding: Binding<BlockPage>?
    private let externalValue: BlockPage?
    private let externalOnChange: ((BlockPage) -> Void)?
    private var requestedBlock = Binding<UUID?>.constant(nil)

    public let repository: BlockPageRepository?
    public let workspaceStore: WorkspaceStore?
    public let availablePages: [BlockPage]
    private let childPages: [BlockWorkspaceBreadcrumb]?
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let uiZoomScale: CGFloat
    public let isReadOnly: Bool

    public let onOpenSubpage: ((UUID) -> Void)?
    public let onCreateSubpage: ((UUID) -> BlockPage?)?
    public let onOpenDatabaseFullScreen: ((UUID) -> Void)?
    public let onOpenLinkedNote: ((UUID) -> Void)?
    public let onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)?
    public let onOpenMindMap: ((UUID) -> Void)?
    public let onOpenTemplates: (() -> Void)?
    public let inlineDatabaseBuilder: ((UUID) -> AnyView)?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @StateObject private var slashKeyboard = SlashMenuKeyboardController()

    @State private var localDraftPage: BlockPage
    @State private var isIconPickerOpen: Bool = false
    @State private var isCoverPickerOpen: Bool = false
    @State private var isHeaderHovered: Bool = false
    @State private var isPropertiesExpanded: Bool = false
    @State private var newPropertyKey: String = ""
    @State private var newPropertyValue: String = ""
    @State private var viewportWidth: CGFloat = 1000

    @State private var focusedBlockId: UUID? = nil
    @FocusState private var isTitleFocused: Bool

    // Slash Command Menu State
    @State private var slashAnchorBlockId: UUID? = nil
    @State private var slashQuery: String = ""
    @State private var slashCategory: SlashCommandCategory = .all
    @State private var slashSelectedIndex: Int = 0

    // Outline & Highlight State
    @State private var isOutlinePinnedOpen: Bool = false
    @State private var activeHeadingId: UUID? = nil
    @State private var highlightedBlockId: UUID? = nil
    @State private var revealTargetId: UUID?
    @State private var temporarilyExpandedToggleIds: Set<UUID> = []
    @State private var highlightTask: Task<Void, Never>?

    // Drag Reorder State
    @State private var draggingBlockId: UUID? = nil
    @State private var dropTargetBlockId: UUID? = nil

    // Debounced Repository Save Task
    @State private var pendingSaveTask: Task<Void, Never>? = nil

    /// Primary `Binding<BlockPage>` initializer.
    public init(
        page: Binding<BlockPage>,
        repository: BlockPageRepository? = nil,
        workspaceStore: WorkspaceStore? = nil,
        availablePages: [BlockPage] = [],
        childPages: [BlockWorkspaceBreadcrumb]? = nil,
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#E5A900"),
        uiZoomScale: CGFloat = 1.0,
        isReadOnly: Bool = false,
        onOpenSubpage: ((UUID) -> Void)? = nil,
        onNavigateToPage: ((UUID) -> Void)? = nil,
        onCreateSubpage: ((UUID) -> BlockPage?)? = nil,
        onOpenDatabaseFullScreen: ((UUID) -> Void)? = nil,
        onOpenLinkedNote: ((UUID) -> Void)? = nil,
        onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)? = nil,
        onOpenMindMap: ((UUID) -> Void)? = nil,
        onOpenTemplates: (() -> Void)? = nil,
        inlineDatabaseBuilder: ((UUID) -> AnyView)? = nil,
        inlineDatabaseRenderer: ((UUID) -> AnyView)? = nil
    ) {
        self.externalBinding = page
        self.externalValue = nil
        self.externalOnChange = nil
        self.repository = repository
        self.workspaceStore = workspaceStore
        self.availablePages = availablePages
        self.childPages = childPages
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.uiZoomScale = min(1.4, max(0.8, uiZoomScale))
        self.isReadOnly = isReadOnly
        self.onOpenSubpage = onOpenSubpage ?? onNavigateToPage
        self.onCreateSubpage = onCreateSubpage
        self.onOpenDatabaseFullScreen = onOpenDatabaseFullScreen
        self.onOpenLinkedNote = onOpenLinkedNote
        self.onOpenStudyExcerpt = onOpenStudyExcerpt
        self.onOpenMindMap = onOpenMindMap
        self.onOpenTemplates = onOpenTemplates
        self.inlineDatabaseBuilder = inlineDatabaseBuilder ?? inlineDatabaseRenderer
        self._localDraftPage = State(initialValue: page.wrappedValue)
    }

    /// Value + `onChange` callback initializer for unidirectional store architectures (`BlockWorkspaceStore`).
    public init(
        page: BlockPage,
        onChange: @escaping (BlockPage) -> Void,
        repository: BlockPageRepository? = nil,
        workspaceStore: WorkspaceStore? = nil,
        availablePages: [BlockPage] = [],
        childPages: [BlockWorkspaceBreadcrumb]? = nil,
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#E5A900"),
        uiZoomScale: CGFloat = 1.0,
        isReadOnly: Bool = false,
        onOpenSubpage: ((UUID) -> Void)? = nil,
        onNavigateToPage: ((UUID) -> Void)? = nil,
        onCreateSubpage: ((UUID) -> BlockPage?)? = nil,
        onOpenDatabaseFullScreen: ((UUID) -> Void)? = nil,
        onOpenLinkedNote: ((UUID) -> Void)? = nil,
        onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)? = nil,
        onOpenMindMap: ((UUID) -> Void)? = nil,
        onOpenTemplates: (() -> Void)? = nil,
        inlineDatabaseBuilder: ((UUID) -> AnyView)? = nil,
        inlineDatabaseRenderer: ((UUID) -> AnyView)? = nil
    ) {
        self.externalBinding = nil
        self.externalValue = page
        self.externalOnChange = onChange
        self.repository = repository
        self.workspaceStore = workspaceStore
        self.availablePages = availablePages
        self.childPages = childPages
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.uiZoomScale = min(1.4, max(0.8, uiZoomScale))
        self.isReadOnly = isReadOnly
        self.onOpenSubpage = onOpenSubpage ?? onNavigateToPage
        self.onCreateSubpage = onCreateSubpage
        self.onOpenDatabaseFullScreen = onOpenDatabaseFullScreen
        self.onOpenLinkedNote = onOpenLinkedNote
        self.onOpenStudyExcerpt = onOpenStudyExcerpt
        self.onOpenMindMap = onOpenMindMap
        self.onOpenTemplates = onOpenTemplates
        self.inlineDatabaseBuilder = inlineDatabaseBuilder ?? inlineDatabaseRenderer
        self._localDraftPage = State(initialValue: page)
    }

    private var activePage: BlockPage {
        externalBinding?.wrappedValue ?? localDraftPage
    }

    internal func revealingBlock(_ request: Binding<UUID?>) -> Self {
        var view = self
        view.requestedBlock = request
        return view
    }

    private func commitMutation(_ mutate: (inout BlockPage) -> Void) {
        guard !isReadOnly else { return }
        var next = activePage
        mutate(&next)
        next.updatedAt = Date()
        localDraftPage = next
        externalBinding?.wrappedValue = next
        externalOnChange?(next)
        scheduleRepositorySave()
    }

    private func scheduleRepositorySave() {
        guard repository != nil, externalBinding == nil && externalOnChange == nil else { return }
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled, let repo = repository else { return }
            _ = try? repo.savePage(activePage)
        }
    }

    private func flushPendingSaveImmediately() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        if let repository, externalBinding == nil && externalOnChange == nil {
            _ = try? repository.savePage(activePage)
        }
    }

    // MARK: - Body

    public var body: some View {
        let _ = l10n.language
        let page = activePage
        let headings = page.headings
        let pageStats = page.stats
        let leftGutterOffset: CGFloat = isReadOnly ? 0 : 46
        let contentMaxWidth: CGFloat = page.isFullWidth ? .infinity : (708 + leftGutterOffset)
        let hasCover = (page.coverStyle != nil && !(page.coverStyle?.isEmpty ?? true))
        let hasHeroIcon = BlockPageIconBadge.hasExplicitHeroIcon(page.icon)

        ZStack(alignment: .topTrailing) {
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        // 1. Full-Bleed Editorial Cover Banner (Native Notion)
                        if let cover = page.coverStyle, !cover.isEmpty {
                            BlockPageCoverBannerView(
                                coverStyle: cover,
                                height: 176,
                                isEditable: !isReadOnly
                            ) { nextCover in
                                commitMutation { $0.coverStyle = nextCover }
                            }
                            .zIndex(0)
                        }

                        // 2. Centered 708pt / Full-Width Native Notion Editorial Column
                        VStack(alignment: .leading, spacing: 0) {
                            pageHeroHeader(page: page, hasCover: hasCover, hasHeroIcon: hasHeroIcon)
                                .padding(.leading, leftGutterOffset)
                                .padding(.top, hasCover ? (hasHeroIcon ? -38 : 28) : 64)

                            if !page.userVisibleProperties.isEmpty || isPropertiesExpanded || page.linkedNoteId != nil {
                                pagePropertiesSection(page: page)
                                    .padding(.leading, leftGutterOffset)
                                    .padding(.top, 12)
                            }

                            let directSubpages = childPages ?? availablePages.filter {
                                $0.parentPageId == page.id && !$0.isDeleted && !$0.isTemplate && !$0.isSyncedSource
                            }.map {
                                BlockWorkspaceBreadcrumb(destination: .page(.init(kind: .notion, id: $0.id)),
                                                         title: $0.localizedDisplayTitle, icon: $0.icon)
                            }
                            if !directSubpages.isEmpty {
                                childSubpagesStrip(subpages: directSubpages)
                                    .padding(.leading, leftGutterOffset)
                                    .padding(.top, 12)
                            }

                            // 3. Interactive Root Block Stack (clean 14pt breathing room, zero divider line)
                            blockStackList(page: page, headings: headings, scrollProxy: scrollProxy)
                                .padding(.top, 14)

                            // 4. Native Notion Click-Anywhere Empty Canvas (no "+ 添加块" footer bar!)
                            if !isReadOnly {
                                bottomAppendZone(page: page)
                                    .padding(.leading, leftGutterOffset)
                            }
                        }
                        .padding(.leading, page.isFullWidth ? 24 : 26)
                        .padding(.trailing, page.isFullWidth ? 44 : 72)
                        .padding(.trailing, !headings.isEmpty && isOutlinePinnedOpen ? 236 : 0)
                        .frame(maxWidth: contentMaxWidth, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .zIndex(1)
                    }
                    .padding(.bottom, 64)
                }
                .background(BlockEditorTheme.pageCanvas(colorScheme))
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { viewportWidth = geo.size.width }
                            .onChange(of: geo.size.width) { _, w in viewportWidth = w }
                    }
                )
                .onChange(of: requestedBlock.wrappedValue, initial: true) { _, id in
                    if let id, !prepareReveal(id) {
                        requestedBlock.wrappedValue = nil
                    }
                }
                .onChange(of: revealTargetId, initial: true) { _, id in
                    guard let id else { return }
                    // Let this update install the expanded rows and their scroll anchors first.
                    DispatchQueue.main.async {
                        revealLaidOutBlock(id, proxy: scrollProxy)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if !headings.isEmpty && (isOutlinePinnedOpen || viewportWidth >= 920) {
                        BlockPageOutlineRail(
                            headings: headings,
                            stats: pageStats,
                            activeHeadingId: activeHeadingId ?? headings.first?.id,
                            isPinnedOpen: $isOutlinePinnedOpen,
                            accentColor: accentColor
                        ) { targetId in
                            jumpToHeading(targetId)
                        }
                        .padding(.top, hasCover ? 192 : 24)
                        .padding(.trailing, 14)
                    }
                }
            }
        }
        .onAppear {
            wireSlashKeyboardCallbacks()
            slashKeyboard.install()
            refreshSyncedStateFromRepositoryIfNewer()
        }
        .onDisappear {
            slashKeyboard.tearDown()
            highlightTask?.cancel()
            flushPendingSaveImmediately()
        }
        .onChange(of: externalValue) { _, incoming in
            if let incoming, incoming != localDraftPage {
                localDraftPage = incoming
            }
        }
        .onChange(of: slashAnchorBlockId) { _, anchor in
            slashKeyboard.isMenuActive = (anchor != nil)
        }
    }

    // MARK: - 100% Native Notion Hero Icon (Optional), Hover Action Bar & 40pt Bold Title

    private func pageHeroHeader(page: BlockPage, hasCover: Bool, hasHeroIcon: Bool) -> some View {
        let isUntitledBlank = page.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasHeroIcon && !hasCover
        let isHoverBarActive = !isReadOnly && (isHeaderHovered || isIconPickerOpen || isCoverPickerOpen)
        let hoverBarOpacity: Double = isHoverBarActive ? 1.0 : (isUntitledBlank ? 0.52 : 0.0)
        let titleFontSize = (page.isSmallText ? 32 : 40) * uiZoomScale

        return VStack(alignment: .leading, spacing: 6) {
            // 1. Optional Hero Icon — ONLY shown when the user explicitly chose an emoji/custom icon!
            if hasHeroIcon {
                Button {
                    guard !isReadOnly else { return }
                    isIconPickerOpen.toggle()
                } label: {
                    BlockPageIconBadge(
                        icon: page.icon,
                        size: hasCover ? 68 : 56,
                        accentColor: BlockEditorTheme.notionInk(colorScheme)
                    )
                    .frame(width: hasCover ? 78 : 66, height: hasCover ? 78 : 66)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 10, showHoverBackground: !isReadOnly))
                .aexusPointingHand(!isReadOnly)
                .help(L10n.t("点击更换或移除页面图标", "Click to change or remove page icon"))
                .padding(.bottom, 4)
            }

            // 2. Native Notion Hover Action Strip right above the title (fixed height -> zero jump)
            if !isReadOnly {
                HStack(spacing: 4) {
                    Button {
                        isIconPickerOpen.toggle()
                    } label: {
                        Label(hasHeroIcon ? L10n.t("更换图标", "Change Icon") : L10n.t("添加图标", "Add Icon"), systemImage: "face.smiling")
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 4, showHoverBackground: true))
                    .aexusPointingHand()
                    .popover(isPresented: $isIconPickerOpen, arrowEdge: .bottom) {
                        BlockPageIconPickerPopover(currentIcon: page.icon, accentColor: BlockEditorTheme.notionBlue) { chosen in
                            commitMutation { $0.icon = chosen }
                            isIconPickerOpen = false
                        }
                    }

                    Button {
                        isCoverPickerOpen.toggle()
                    } label: {
                        Label(hasCover ? L10n.t("更换封面", "Change Cover") : L10n.t("添加封面", "Add Cover"), systemImage: "photo")
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 4, showHoverBackground: true))
                    .aexusPointingHand()
                    .popover(isPresented: $isCoverPickerOpen, arrowEdge: .bottom) {
                        BlockCoverPickerPopover(currentCover: page.coverStyle) { selected in
                            commitMutation { $0.coverStyle = selected }
                            isCoverPickerOpen = false
                        }
                    }

                    Button {
                        withAnimation(AexusMotion.snappySpring) { isPropertiesExpanded.toggle() }
                    } label: {
                        Label(isPropertiesExpanded ? L10n.t("收起属性", "Hide Properties") : L10n.t("添加属性", "Add Property"), systemImage: "plus")
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 4, showHoverBackground: true))
                    .aexusPointingHand()
                }
                .frame(height: 24, alignment: .leading)
                .opacity(hoverBarOpacity)
                .allowsHitTesting(hoverBarOpacity > 0.05)
                .animation(.easeOut(duration: 0.14), value: hoverBarOpacity)
            }

            // 3. Native Notion 40pt Bold Title with Ultra-Light Placeholder
            let titleBinding = Binding<String>(
                get: { page.title },
                set: { updatedTitle in
                    commitMutation { $0.title = updatedTitle }
                }
            )
            ZStack(alignment: .topLeading) {
                if page.title.isEmpty {
                    Text(L10n.t("新页面", "New Page"))
                        .font(.system(size: titleFontSize, weight: .bold, design: page.fontStyle.swiftUIDesign))
                        .tracking(-0.8 * uiZoomScale)
                        .foregroundStyle(BlockEditorTheme.notionTitlePlaceholderInk(colorScheme))
                        .allowsHitTesting(false)
                }

                TextField("", text: titleBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(
                        size: titleFontSize,
                        weight: .bold,
                        design: page.fontStyle.swiftUIDesign
                    ))
                    .tracking(-0.8 * uiZoomScale)
                    .foregroundStyle(BlockEditorTheme.notionInk(colorScheme))
                    .focused($isTitleFocused)
                    .disabled(isReadOnly)
                    .accessibilityLabel(L10n.t("页面标题", "Page Title"))
                    .task(id: page.id) {
                        if !isReadOnly && page.title.isEmpty { isTitleFocused = true }
                    }
                    .onSubmit {
                        if let first = page.blocks.first {
                            focusedBlockId = first.id
                        } else {
                            let starter = PageBlock.paragraph("")
                            commitMutation { $0.blocks = [starter] }
                            focusedBlockId = starter.id
                        }
                    }
            }
        }
        .contentShape(Rectangle())
        .onHover { isHeaderHovered = $0 }
    }

    // MARK: - Page Properties & Linked Note Strip

    private func pagePropertiesSection(page: BlockPage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let noteId = page.linkedNoteId {
                let noteTitle = availableNotes.first(where: { $0.id == noteId })?.title ?? L10n.t("关联笔记", "Linked Note")
                HStack(spacing: 8) {
                    Text(L10n.t("关联笔记", "Linked Note"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .leading)

                    Button {
                        onOpenLinkedNote?(noteId)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "note.text")
                                .font(.system(size: 11, weight: .semibold))
                            Text(noteTitle.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : noteTitle)
                                .font(.system(size: 12, weight: .medium))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                    .help(L10n.t("打开关联笔记", "Open Linked Note"))
                }
            }

            ForEach(page.userVisibleProperties, id: \.key) { entry in
                HStack(spacing: 8) {
                    Text(entry.key)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .leading)
                        .lineLimit(1)

                    let valBinding = Binding<String>(
                        get: { page.properties[entry.key] ?? "" },
                        set: { newVal in
                            commitMutation { $0.properties[entry.key] = newVal }
                        }
                    )
                    TextField(L10n.t("空", "Empty"), text: valBinding)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .disabled(isReadOnly)

                    if !isReadOnly && isPropertiesExpanded {
                        Button {
                            commitMutation { _ = $0.properties.removeValue(forKey: entry.key) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .aexusPointingHand()
                        .help(L10n.t("移除此属性", "Remove Property"))
                    }
                }
                .padding(.vertical, 2)
            }

            if isPropertiesExpanded && !isReadOnly {
                HStack(spacing: 8) {
                    TextField(L10n.t("属性名", "Property name"), text: $newPropertyKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(width: 130)

                    TextField(L10n.t("属性值", "Property value"), text: $newPropertyValue)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit {
                            addCustomProperty()
                        }

                    let canAddProp = !newPropertyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button {
                        addCustomProperty()
                    } label: {
                        Text(L10n.t("添加", "Add"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(canAddProp ? Color.white : Color.secondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 4.5)
                            .background(
                                canAddProp ? accentColor : AexusTokens.subtleControlFill,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6))
                    .aexusPointingHand(canAddProp)
                    .disabled(!canAddProp)
                }
                .padding(.top, 4)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(BlockEditorTheme.elevatedSurface(colorScheme).opacity(0.65))
        )
    }

    private func addCustomProperty() {
        let key = newPropertyKey
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        guard !key.isEmpty else { return }
        let val = newPropertyValue.trimmingCharacters(in: .whitespacesAndNewlines)
        commitMutation { $0.properties[key] = val }
        newPropertyKey = ""
        newPropertyValue = ""
    }

    private func childSubpagesStrip(subpages: [BlockWorkspaceBreadcrumb]) -> some View {
        let chips = HStack(spacing: 8) {
            ForEach(subpages) { sub in
                Button {
                    guard case .page(let reference) = sub.destination else { return }
                    switch reference.kind {
                    case .notes: onOpenLinkedNote?(reference.id)
                    case .notion: onOpenSubpage?(reference.id)
                    }
                } label: {
                    HStack(spacing: 6) {
                        BlockPageIconBadge(icon: sub.icon, size: 14, accentColor: accentColor)
                        Text(sub.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(BlockEditorTheme.elevatedSurface(colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 8, showHoverBackground: true))
                .aexusPointingHand()
                .accessibilityLabel(sub.title)
            }
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("子页面", "Sub-pages"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            ViewThatFits(in: .horizontal) {
                chips.fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal, showsIndicators: false) { chips }
            }
        }
    }

    // MARK: - Block Stack & Slash Popover Host

    private func blockStackList(
        page: BlockPage,
        headings: [BlockHeadingOutlineItem],
        scrollProxy: ScrollViewProxy
    ) -> some View {
        var numberedCounter = 0
        let ordinals: [UUID: Int] = {
            var map: [UUID: Int] = [:]
            for item in page.blocks {
                if item.type == .numberedList {
                    numberedCounter += 1
                    map[item.id] = numberedCounter
                } else {
                    numberedCounter = 0
                }
            }
            return map
        }()

        let callbacks = makeCallbacks(page: page, headings: headings, scrollProxy: scrollProxy)

        return LazyVStack(alignment: .leading, spacing: 5) {
            ForEach(page.blocks) { block in
                VStack(alignment: .leading, spacing: 4) {
                    BlockItemRowView(
                        block: block,
                        numberedIndex: ordinals[block.id] ?? 1,
                        isInsideColumn: false,
                        callbacks: callbacks,
                        focusedBlockId: $focusedBlockId,
                        activeSlashAnchorId: slashAnchorBlockId
                    )
                    .overlay(alignment: .top) {
                        if dropTargetBlockId == block.id && draggingBlockId != block.id {
                            Capsule()
                                .fill(accentColor)
                                .frame(height: 2.5)
                                .offset(y: -3)
                        }
                    }
                    .onDrag {
                        draggingBlockId = block.id
                        return NSItemProvider(object: block.id.uuidString as NSString)
                    }
                    .onDrop(of: [.text], isTargeted: Binding(
                        get: { dropTargetBlockId == block.id },
                        set: { targeted in
                            if targeted {
                                dropTargetBlockId = block.id
                            } else if dropTargetBlockId == block.id {
                                dropTargetBlockId = nil
                            }
                        }
                    )) { _ in
                        guard let draggedId = draggingBlockId, draggedId != block.id else {
                            draggingBlockId = nil
                            dropTargetBlockId = nil
                            return false
                        }
                        withAnimation(.snappy(duration: 0.20)) {
                            commitMutation { p in
                                p.blocks = BlockTreeEngine.moveBlock(
                                    id: draggedId,
                                    toTarget: block.id,
                                    edge: .below,
                                    in: p.blocks
                                )
                            }
                        }
                        draggingBlockId = nil
                        dropTargetBlockId = nil
                        return true
                    }
                }
            }
        }
    }

    private func bottomAppendZone(page: BlockPage) -> some View {
        let isCompletelyEmpty = page.blocks.count <= 1 && page.blocks.allSatisfy {
            $0.type == .paragraph && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        return VStack(alignment: .leading, spacing: 0) {
            if isCompletelyEmpty {
                // Native Notion subtle borderless empty-page quick starters (vanish on first keystroke)
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("开始使用", "Get Started"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(BlockEditorTheme.notionInk(colorScheme).opacity(0.38))

                    HStack(spacing: 14) {
                        if let onOpenTemplates {
                            emptyStarterLink(L10n.t("从模板开始", "Templates"), systemImage: "sparkles") {
                                onOpenTemplates()
                            }
                        }
                        emptyStarterLink(L10n.t("嵌入数据库", "Embed Database"), systemImage: "tablecells") {
                            commitMutation { $0.blocks = [.inlineDatabase(nil, title: L10n.t("未命名数据库", "Untitled Database"))] }
                        }
                        emptyStarterLink(L10n.t("待办清单", "To-do List"), systemImage: "checkmark.square") {
                            let todo = PageBlock(type: .todo, text: "")
                            commitMutation { $0.blocks = [todo] }
                            focusedBlockId = todo.id
                        }
                        emptyStarterLink(L10n.t("标注块", "Callout"), systemImage: "lightbulb") {
                            let callout = PageBlock(type: .callout, text: "", colorTone: .blue)
                            commitMutation { $0.blocks = [callout] }
                            focusedBlockId = callout.id
                        }
                        emptyStarterLink(L10n.t("双栏布局", "2 Columns"), systemImage: "rectangle.split.2x1") {
                            commitMutation { $0.blocks = [.columnList(columnCount: 2)] }
                        }
                    }
                }
                .padding(.top, 56)
                .transition(.opacity)
            }

            // Native Notion behavior: clicking blank space below content focuses or appends a paragraph
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 220)
                .contentShape(Rectangle())
                .onTapGesture {
                    focusOrAppendTrailingParagraph()
                }
        }
    }

    private func emptyStarterLink(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .regular))
                Text(title)
                    .font(.system(size: 13, weight: .regular))
            }
            .foregroundStyle(BlockEditorTheme.notionInk(colorScheme).opacity(0.45))
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 4, showHoverBackground: true))
        .aexusPointingHand()
    }

    private func focusOrAppendTrailingParagraph() {
        if let last = activePage.blocks.last,
           last.type == .paragraph,
           last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            focusedBlockId = last.id
            return
        }
        let appended = PageBlock.paragraph("")
        commitMutation { $0.blocks.append(appended) }
        focusedBlockId = appended.id
    }

    // MARK: - Slash Menu Execution & Callback Wiring

    private func wireSlashKeyboardCallbacks() {
        slashKeyboard.onMoveSelection = { delta in
            let items = SlashCommandAction.filter(query: slashQuery, category: slashCategory)
            guard !items.isEmpty else { return }
            let count = items.count
            slashSelectedIndex = (slashSelectedIndex + delta + count) % count
        }
        slashKeyboard.onConfirmSelection = {
            guard let anchorId = slashAnchorBlockId else { return }
            let items = SlashCommandAction.filter(query: slashQuery, category: slashCategory)
            let clampedIdx = min(max(0, slashSelectedIndex), max(0, items.count - 1))
            if clampedIdx < items.count {
                applySlashCommand(items[clampedIdx], toBlockId: anchorId)
            } else {
                slashAnchorBlockId = nil
            }
        }
        slashKeyboard.onDismiss = {
            slashAnchorBlockId = nil
        }
    }

    private func applySlashCommand(_ action: SlashCommandAction, toBlockId blockId: UUID) {
        slashAnchorBlockId = nil
        slashQuery = ""
        slashSelectedIndex = 0

        if let colCount = action.columnCountOverride {
            commitMutation { page in
                page.blocks = BlockTreeEngine.updateBlock(id: blockId, in: page.blocks) { $0.text = "" }
                page.blocks = BlockTreeEngine.turnIntoColumns(blockId: blockId, columnCount: colCount, in: page.blocks)
            }
            return
        }

        if action.blockType == .subpageLink, let createSub = onCreateSubpage {
            if let sub = createSub(activePage.id) {
                commitMutation { page in
                    page.blocks.removeAll { $0.id != blockId && $0.type == .subpageLink && $0.targetPageId == sub.id }
                    page.blocks = BlockTreeEngine.updateBlock(id: blockId, in: page.blocks) { b in
                        b.type = .subpageLink
                        b.targetPageId = sub.id
                        b.text = sub.localizedDisplayTitle
                    }
                }
                return
            }
        }

        if action.blockType == .syncedBlock {
            commitMutation { page in
                page.blocks = BlockTreeEngine.updateBlock(id: blockId, in: page.blocks) { b in
                    b.type = .paragraph
                    b.text = ""
                }
            }
            convertBlockToSynced(blockId)
            return
        }

        commitMutation { page in
            page.blocks = BlockTreeEngine.updateBlock(id: blockId, in: page.blocks) { b in
                b.type = action.blockType
                if b.text.hasPrefix("/") {
                    b.text = ""
                }
                if action.blockType == .callout && b.colorTone == .default {
                    b.colorTone = .blue
                }
                if action.blockType == .columnList && b.columns.isEmpty {
                    b.columns = [PageColumn(widthRatio: 0.5), PageColumn(widthRatio: 0.5)]
                }
            }
        }

        if action.blockType == .divider || action.blockType == .tableOfContents {
            let next = PageBlock.paragraph("")
            commitMutation { page in
                page.blocks = BlockTreeEngine.insertBlock(next, relativeTo: blockId, position: .after, in: page.blocks)
            }
            focusedBlockId = next.id
        } else {
            focusedBlockId = blockId
        }
    }

    private func refreshSyncedStateFromRepositoryIfNewer() {
        // When driven by a live BlockWorkspaceStore binding, in-memory state is already authoritative —
        // avoid a synchronous SQLite fetch on every page switch.
        guard externalBinding == nil,
              let repo = repository,
              let persisted = try? repo.fetchPage(id: activePage.id),
              persisted.updatedAt > activePage.updatedAt.addingTimeInterval(0.001) else {
            return
        }
        localDraftPage = persisted
        externalOnChange?(persisted)
    }

    private func convertBlockToSynced(_ blockId: UUID) {
        if let repo = repository {
            _ = try? repo.savePage(activePage)
        }
        if let repo = repository,
           let result = try? repo.createSyncedBlock(inPageId: activePage.id, fromBlockIds: [blockId]) {
            localDraftPage = result.updatedPage
            externalBinding?.wrappedValue = result.updatedPage
            externalOnChange?(result.updatedPage)
        } else {
            let localSourceId = UUID()
            commitMutation { page in
                page.blocks = BlockTreeEngine.updateBlock(id: blockId, in: page.blocks) { b in
                    let inner = PageBlock.paragraph(b.ownPlainText)
                    b = .syncedBlock(sourceId: localSourceId, blocks: [inner], title: L10n.t("同步块", "Synced Block"))
                }
            }
        }
    }

    private func jumpToHeading(_ headingId: UUID) {
        activeHeadingId = headingId
        if revealTargetId == headingId { return }
        _ = prepareReveal(headingId)
    }

    private func prepareReveal(_ blockId: UUID) -> Bool {
        let entries = BlockTreeEngine.flattenBlocks(activePage.blocks)
        guard var entry = entries.first(where: { $0.block.id == blockId }) else { return false }
        let byId = Dictionary(uniqueKeysWithValues: entries.map { ($0.block.id, $0) })
        var expanded: Set<UUID> = []
        while let parentId = entry.parentBlockId, let parent = byId[parentId] {
            if parent.block.type == .toggle && !parent.block.isExpanded {
                expanded.insert(parentId)
            }
            entry = parent
        }
        temporarilyExpandedToggleIds = expanded
        revealTargetId = blockId
        return true
    }

    private func revealLaidOutBlock(_ id: UUID, proxy: ScrollViewProxy) {
        guard revealTargetId == id else { return }
        let isDeepLink = requestedBlock.wrappedValue == id
        highlightTask?.cancel()
        if isDeepLink {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(id, anchor: .center)
            }
            highlightedBlockId = id
            requestedBlock.wrappedValue = nil
        } else {
            withAnimation(.snappy(duration: 0.25)) {
                proxy.scrollTo(id, anchor: .top)
                highlightedBlockId = id
            }
        }
        revealTargetId = nil
        highlightTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(isDeepLink ? 2_400 : 1_100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                highlightedBlockId = nil
            }
        }
    }

    private func makeCallbacks(
        page: BlockPage,
        headings: [BlockHeadingOutlineItem],
        scrollProxy: ScrollViewProxy
    ) -> BlockTreeEditingCallbacks {
        BlockTreeEditingCallbacks(
            pageId: page.id,
            fontDesign: page.fontStyle.swiftUIDesign,
            isSmallText: page.isSmallText,
            uiZoomScale: uiZoomScale,
            accentColor: accentColor,
            isReadOnly: isReadOnly,
            allHeadings: headings,
            repository: repository,
            workspaceStore: workspaceStore,
            availablePages: availablePages,
            availableNotes: availableNotes,
            temporarilyExpandedToggleIds: temporarilyExpandedToggleIds,
            highlightedBlockId: highlightedBlockId,
            onCloseTemporaryToggle: { temporarilyExpandedToggleIds.remove($0) },
            inlineDatabaseBuilder: inlineDatabaseBuilder,
            slashMenuBuilder: { anchorId in
                AnyView(
                    SlashCommandMenu(
                        query: slashQuery,
                        selectedCategory: $slashCategory,
                        selectedIndex: $slashSelectedIndex,
                        accentColor: accentColor,
                        onSelectAction: { action in
                            applySlashCommand(action, toBlockId: anchorId)
                        },
                        onDismiss: {
                            slashAnchorBlockId = nil
                            slashQuery = ""
                        }
                    )
                )
            },
            onMutateBlock: { id, transform in
                commitMutation { p in
                    p.blocks = BlockTreeEngine.updateBlock(id: id, in: p.blocks, transform: transform)
                }
            },
            onInsertAfter: { anchorId, newBlock in
                commitMutation { p in
                    p.blocks = BlockTreeEngine.insertBlock(newBlock, relativeTo: anchorId, position: .after, in: p.blocks)
                }
            },
            onInsertInsideToggle: { toggleId, child in
                commitMutation { p in
                    p.blocks = BlockTreeEngine.insertBlock(child, relativeTo: toggleId, position: .insideEnd, in: p.blocks)
                }
            },
            onDeleteBlock: { id in
                commitMutation { p in
                    p.blocks = BlockTreeEngine.deleteBlock(id: id, in: p.blocks)
                }
            },
            onDuplicateBlock: { id in
                var newId: UUID?
                commitMutation { p in
                    let dup = BlockTreeEngine.duplicateBlock(id: id, in: p.blocks)
                    p.blocks = dup.blocks
                    newId = dup.duplicatedId
                }
                if let newId {
                    focusedBlockId = newId
                }
            },
            onMoveBlockDirection: { id, dir in
                withAnimation(.snappy(duration: 0.18)) {
                    commitMutation { p in
                        p.blocks = BlockTreeEngine.moveBlock(id: id, direction: dir, in: p.blocks)
                    }
                }
            },
            onTurnIntoColumns: { id, count in
                withAnimation(.snappy(duration: 0.22)) {
                    commitMutation { p in
                        p.blocks = BlockTreeEngine.turnIntoColumns(blockId: id, columnCount: count, in: p.blocks)
                    }
                }
            },
            onUnwrapColumns: { id in
                withAnimation(.snappy(duration: 0.22)) {
                    commitMutation { p in
                        p.blocks = BlockTreeEngine.unwrapColumns(blockId: id, in: p.blocks)
                    }
                }
            },
            onAdjustColumnRatio: { blockId, dividerIdx, delta in
                commitMutation { p in
                    p.blocks = BlockTreeEngine.updateBlock(id: blockId, in: p.blocks) { target in
                        target.columns = BlockTreeEngine.adjustColumnRatio(
                            columns: target.columns,
                            dividerIndex: dividerIdx,
                            deltaRatio: delta
                        )
                    }
                }
            },
            onAppendBlockToColumn: { colListId, columnId in
                let fresh = PageBlock.paragraph("")
                commitMutation { p in
                    p.blocks = BlockTreeEngine.updateBlock(id: colListId, in: p.blocks) { target in
                        if let idx = target.columns.firstIndex(where: { $0.id == columnId }) {
                            target.columns[idx].blocks.append(fresh)
                        }
                    }
                }
                focusedBlockId = fresh.id
            },
            onConvertToSyncedBlock: { blockId in
                convertBlockToSynced(blockId)
            },
            onUnlinkSyncedBlock: { syncedId in
                if let repo = repository {
                    _ = try? repo.savePage(activePage)
                }
                if let repo = repository,
                   let updated = try? repo.unlinkSyncedBlock(inPageId: activePage.id, syncedBlockId: syncedId) {
                    localDraftPage = updated
                    externalBinding?.wrappedValue = updated
                    externalOnChange?(updated)
                } else {
                    commitMutation { p in
                        if let found = BlockTreeEngine.findBlock(id: syncedId, in: p.blocks) {
                            var next = p.blocks
                            var anchor = syncedId
                            for item in found.children.map(BlockTreeEngine.cloneWithFreshIDs) {
                                next = BlockTreeEngine.insertBlock(item, relativeTo: anchor, position: .after, in: next)
                                anchor = item.id
                            }
                            p.blocks = BlockTreeEngine.deleteBlock(id: syncedId, in: next)
                        }
                    }
                }
            },
            onLinkSyncedToPage: { sourceId, targetPageId in
                if let repo = repository {
                    _ = try? repo.savePage(activePage)
                }
                _ = try? repository?.linkSyncedBlock(sourceId: sourceId, intoPageId: targetPageId)
            },
            onPropagateSyncedBlocks: { sourceId, updatedBlocks in
                commitMutation { p in
                    let replaced = BlockTreeEngine.replacingSyncedMirrors(
                        sourceId: sourceId,
                        updatedBlocks: updatedBlocks,
                        in: p.blocks
                    )
                    if replaced.didChange {
                        p.blocks = replaced.blocks
                    }
                }
                _ = try? repository?.updateSyncedContent(sourceId: sourceId, blocks: updatedBlocks)
            },
            onOpenSlashMenu: { anchorId, query in
                slashAnchorBlockId = anchorId
                slashQuery = query
                slashSelectedIndex = 0
            },
            onCloseSlashMenu: {
                if slashAnchorBlockId != nil {
                    slashAnchorBlockId = nil
                    slashQuery = ""
                }
            },
            onRequestFocus: { nextId in
                DispatchQueue.main.async {
                    focusedBlockId = nextId
                }
            },
            onScrollToHeading: { hid in
                jumpToHeading(hid)
            },
            onOpenSubpage: onOpenSubpage,
            onCreateSubpage: onCreateSubpage,
            onOpenDatabaseFullScreen: onOpenDatabaseFullScreen,
            onOpenLinkedNote: onOpenLinkedNote,
            onOpenStudyExcerpt: onOpenStudyExcerpt,
            onOpenMindMap: onOpenMindMap
        )
    }
}
