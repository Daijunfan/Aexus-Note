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

    public let repository: BlockPageRepository?
    public let workspaceStore: WorkspaceStore?
    public let availablePages: [BlockPage]
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let isReadOnly: Bool

    public let onOpenSubpage: ((UUID) -> Void)?
    public let onCreateSubpage: ((UUID) -> BlockPage?)?
    public let onOpenDatabaseFullScreen: ((UUID) -> Void)?
    public let onOpenLinkedNote: ((UUID) -> Void)?
    public let onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)?
    public let onOpenMindMap: ((UUID) -> Void)?
    public let inlineDatabaseBuilder: ((UUID) -> AnyView)?

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var slashKeyboard = SlashMenuKeyboardController()

    @State private var localDraftPage: BlockPage
    @State private var isHeaderHovered: Bool = false
    @State private var isIconPickerOpen: Bool = false
    @State private var isCoverPickerOpen: Bool = false
    @State private var isStyleMenuOpen: Bool = false
    @State private var isPropertiesExpanded: Bool = false
    @State private var newPropertyKey: String = ""
    @State private var newPropertyValue: String = ""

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
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#E5A900"),
        isReadOnly: Bool = false,
        onOpenSubpage: ((UUID) -> Void)? = nil,
        onNavigateToPage: ((UUID) -> Void)? = nil,
        onCreateSubpage: ((UUID) -> BlockPage?)? = nil,
        onOpenDatabaseFullScreen: ((UUID) -> Void)? = nil,
        onOpenLinkedNote: ((UUID) -> Void)? = nil,
        onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)? = nil,
        onOpenMindMap: ((UUID) -> Void)? = nil,
        inlineDatabaseBuilder: ((UUID) -> AnyView)? = nil,
        inlineDatabaseRenderer: ((UUID) -> AnyView)? = nil
    ) {
        self.externalBinding = page
        self.externalValue = nil
        self.externalOnChange = nil
        self.repository = repository
        self.workspaceStore = workspaceStore
        self.availablePages = availablePages
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.isReadOnly = isReadOnly
        self.onOpenSubpage = onOpenSubpage ?? onNavigateToPage
        self.onCreateSubpage = onCreateSubpage
        self.onOpenDatabaseFullScreen = onOpenDatabaseFullScreen
        self.onOpenLinkedNote = onOpenLinkedNote
        self.onOpenStudyExcerpt = onOpenStudyExcerpt
        self.onOpenMindMap = onOpenMindMap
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
        availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#E5A900"),
        isReadOnly: Bool = false,
        onOpenSubpage: ((UUID) -> Void)? = nil,
        onNavigateToPage: ((UUID) -> Void)? = nil,
        onCreateSubpage: ((UUID) -> BlockPage?)? = nil,
        onOpenDatabaseFullScreen: ((UUID) -> Void)? = nil,
        onOpenLinkedNote: ((UUID) -> Void)? = nil,
        onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)? = nil,
        onOpenMindMap: ((UUID) -> Void)? = nil,
        inlineDatabaseBuilder: ((UUID) -> AnyView)? = nil,
        inlineDatabaseRenderer: ((UUID) -> AnyView)? = nil
    ) {
        self.externalBinding = nil
        self.externalValue = page
        self.externalOnChange = onChange
        self.repository = repository
        self.workspaceStore = workspaceStore
        self.availablePages = availablePages
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.isReadOnly = isReadOnly
        self.onOpenSubpage = onOpenSubpage ?? onNavigateToPage
        self.onCreateSubpage = onCreateSubpage
        self.onOpenDatabaseFullScreen = onOpenDatabaseFullScreen
        self.onOpenLinkedNote = onOpenLinkedNote
        self.onOpenStudyExcerpt = onOpenStudyExcerpt
        self.onOpenMindMap = onOpenMindMap
        self.inlineDatabaseBuilder = inlineDatabaseBuilder ?? inlineDatabaseRenderer
        self._localDraftPage = State(initialValue: page)
    }

    private var activePage: BlockPage {
        externalBinding?.wrappedValue ?? localDraftPage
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
        let page = activePage
        let headings = page.headings
        let pageStats = page.stats
        let contentMaxWidth: CGFloat = page.isFullWidth ? .infinity : 780

        ZStack(alignment: .topTrailing) {
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        // 1. Optional Editorial Cover Banner
                        if let cover = page.coverStyle, !cover.isEmpty {
                            BlockPageCoverBannerView(
                                coverStyle: cover,
                                height: 152,
                                isEditable: !isReadOnly
                            ) { nextCover in
                                commitMutation { $0.coverStyle = nextCover }
                            }
                        }

                        // 2. Centered / Full-Width Page Column
                        VStack(alignment: .leading, spacing: 0) {
                            pageHeroHeader(page: page)
                                .padding(.top, page.coverStyle != nil ? -26 : 30)

                            if !page.userVisibleProperties.isEmpty || isPropertiesExpanded || page.linkedNoteId != nil {
                                pagePropertiesSection(page: page)
                                    .padding(.top, 10)
                            }

                            let directSubpages = availablePages.filter {
                                $0.parentPageId == page.id && !$0.isDeleted && !$0.isTemplate && !$0.isSyncedSource
                            }
                            if !directSubpages.isEmpty {
                                childSubpagesStrip(subpages: directSubpages)
                                    .padding(.top, 10)
                            }

                            Rectangle()
                                .fill(BlockEditorTheme.subtleBorder(colorScheme))
                                .frame(height: 0.5)
                                .padding(.vertical, 14)

                            // 3. Interactive Root Block Stack
                            blockStackList(page: page, headings: headings, scrollProxy: scrollProxy)

                            // 4. Trailing Empty Click-to-Append Area
                            if !isReadOnly {
                                bottomAppendZone
                            }
                        }
                        .padding(.horizontal, page.isFullWidth ? 44 : 52)
                        .padding(.trailing, !headings.isEmpty && isOutlinePinnedOpen ? 236 : 0)
                        .frame(maxWidth: contentMaxWidth, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .padding(.bottom, 84)
                }
                .background(BlockEditorTheme.pageCanvas(colorScheme))
                .overlay(alignment: .topTrailing) {
                    if !headings.isEmpty {
                        BlockPageOutlineRail(
                            headings: headings,
                            stats: pageStats,
                            activeHeadingId: activeHeadingId ?? headings.first?.id,
                            isPinnedOpen: $isOutlinePinnedOpen,
                            accentColor: accentColor
                        ) { targetId in
                            jumpToHeading(targetId, proxy: scrollProxy)
                        }
                        .padding(.top, page.coverStyle != nil ? 168 : 24)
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

    // MARK: - Hero Icon, Page Controls & Large Title

    private func pageHeroHeader(page: BlockPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 12) {
                Button {
                    guard !isReadOnly else { return }
                    isIconPickerOpen.toggle()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(BlockEditorTheme.elevatedSurface(colorScheme))
                            .frame(width: 54, height: 54)
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 6, x: 0, y: 2)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
                            )

                        BlockPageIconBadge(icon: page.icon, size: 28, accentColor: accentColor)
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $isIconPickerOpen, arrowEdge: .bottom) {
                    BlockPageIconPickerPopover(currentIcon: page.icon, accentColor: accentColor) { chosen in
                        commitMutation { $0.icon = chosen }
                        isIconPickerOpen = false
                    }
                }
                .help("Click to change page icon")

                if !isReadOnly {
                    headerQuickActionStrip(page: page)
                        .opacity(isHeaderHovered || isCoverPickerOpen || isStyleMenuOpen ? 1 : 0.55)
                }

                Spacer()
            }

            // Editable Hero Page Title
            let titleBinding = Binding<String>(
                get: { page.title },
                set: { updatedTitle in
                    commitMutation { $0.title = updatedTitle }
                }
            )
            TextField("Untitled", text: titleBinding)
                .textFieldStyle(.plain)
                .font(.system(
                    size: page.isSmallText ? 28 : 33,
                    weight: .bold,
                    design: page.fontStyle.swiftUIDesign
                ))
                .foregroundStyle(.primary)
                .focused($isTitleFocused)
                .disabled(isReadOnly)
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
        .onHover { isHeaderHovered = $0 }
    }

    private func headerQuickActionStrip(page: BlockPage) -> some View {
        HStack(spacing: 6) {
            if page.coverStyle == nil {
                Button {
                    isCoverPickerOpen.toggle()
                } label: {
                    headerChipLabel("Add cover", systemImage: "photo")
                }
                .buttonStyle(.plain)
                .popover(isPresented: $isCoverPickerOpen, arrowEdge: .bottom) {
                    BlockCoverPickerPopover(currentCover: nil) { next in
                        commitMutation { $0.coverStyle = next ?? "paper" }
                        isCoverPickerOpen = false
                    }
                }
            }

            Button {
                withAnimation(.snappy(duration: 0.18)) {
                    isPropertiesExpanded.toggle()
                }
            } label: {
                headerChipLabel("Properties", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.snappy(duration: 0.20)) {
                    commitMutation { $0.isFullWidth.toggle() }
                }
            } label: {
                headerChipLabel(
                    page.isFullWidth ? "Standard width" : "Full width",
                    systemImage: page.isFullWidth ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.line.vertical.and.arrow.right"
                )
            }
            .buttonStyle(.plain)

            Menu {
                Section("Typography") {
                    ForEach(BlockPageFontStyle.allCases) { style in
                        Button {
                            commitMutation { $0.fontStyle = style }
                        } label: {
                            HStack {
                                Text(style.displayName)
                                if page.fontStyle == style {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Divider()
                Button {
                    commitMutation { $0.isSmallText.toggle() }
                } label: {
                    HStack {
                        Text("Small Text")
                        if page.isSmallText {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                Button {
                    commitMutation { $0.isFavorite.toggle() }
                } label: {
                    Label(page.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: page.isFavorite ? "star.slash" : "star")
                }
            } label: {
                headerChipLabel("Style", systemImage: "textformat")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        }
    }

    private func headerChipLabel(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    // MARK: - Page Properties & Linked Note Strip

    private func pagePropertiesSection(page: BlockPage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let noteId = page.linkedNoteId {
                let noteTitle = availableNotes.first(where: { $0.id == noteId })?.title ?? "Linked Apple Note"
                HStack(spacing: 8) {
                    Text("Linked Note")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .leading)

                    Button {
                        onOpenLinkedNote?(noteId)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "note.text")
                                .font(.system(size: 11, weight: .semibold))
                            Text(noteTitle.isEmpty ? "Untitled Note" : noteTitle)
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
                    TextField("Empty", text: valBinding)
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
                    }
                }
                .padding(.vertical, 2)
            }

            if isPropertiesExpanded && !isReadOnly {
                HStack(spacing: 8) {
                    TextField("Property name", text: $newPropertyKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(width: 130)

                    TextField("Value", text: $newPropertyValue)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit {
                            addCustomProperty()
                        }

                    Button("Add") {
                        addCustomProperty()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(newPropertyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

    private func childSubpagesStrip(subpages: [BlockPage]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SUBPAGES")
                .font(.system(size: 10.5, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(subpages) { sub in
                        Button {
                            onOpenSubpage?(sub.id)
                        } label: {
                            HStack(spacing: 6) {
                                BlockPageIconBadge(icon: sub.icon, size: 14, accentColor: accentColor)
                                Text(sub.displayTitle)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(BlockEditorTheme.elevatedSurface(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.7)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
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

        return VStack(alignment: .leading, spacing: 5) {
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
                    .id(block.id)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(highlightedBlockId == block.id ? accentColor.opacity(0.18) : Color.clear)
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

    private var bottomAppendZone: some View {
        HStack(spacing: 8) {
            Button {
                let appended = PageBlock.paragraph("")
                commitMutation { $0.blocks.append(appended) }
                focusedBlockId = appended.id
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Click to add a block, or type '/' for commands")
                        .font(.system(size: 12.5))
                }
                .foregroundStyle(.tertiary)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                let cols = PageBlock.columnList(columnCount: 2)
                commitMutation { $0.blocks.append(cols) }
            } label: {
                Label("2 Columns", systemImage: "rectangle.split.2x1")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)

            Button {
                let dbBlock = PageBlock.inlineDatabase(nil, title: "Project Database")
                commitMutation { $0.blocks.append(dbBlock) }
            } label: {
                Label("Inline DB", systemImage: "tablecells")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 40)
        .padding(.top, 6)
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
                        b.text = sub.displayTitle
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
        guard let repo = repository,
              let persisted = try? repo.fetchPage(id: activePage.id),
              persisted.updatedAt > activePage.updatedAt.addingTimeInterval(0.001) else {
            return
        }
        localDraftPage = persisted
        externalBinding?.wrappedValue = persisted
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
                    b = .syncedBlock(sourceId: localSourceId, blocks: [inner], title: "Synced Block")
                }
            }
        }
    }

    private func jumpToHeading(_ headingId: UUID, proxy: ScrollViewProxy) {
        activeHeadingId = headingId
        withAnimation(.snappy(duration: 0.25)) {
            proxy.scrollTo(headingId, anchor: .top)
            highlightedBlockId = headingId
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
            if highlightedBlockId == headingId {
                withAnimation(.easeOut(duration: 0.3)) {
                    highlightedBlockId = nil
                }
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
            accentColor: accentColor,
            isReadOnly: isReadOnly,
            allHeadings: headings,
            repository: repository,
            workspaceStore: workspaceStore,
            availablePages: availablePages,
            availableNotes: availableNotes,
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
                jumpToHeading(hid, proxy: scrollProxy)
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
