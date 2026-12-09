import Foundation
import SwiftUI
import UniformTypeIdentifiers
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

@MainActor
private final class SlashMenuKeyboardController: ObservableObject {
    var isMenuActive = false
    var allowCategoryArrowSwitch = true
    var onMoveSelection: ((Int) -> Void)?
    var onSwitchCategory: ((Int) -> Void)?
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
            if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.hasMarkedText() { return event }
            switch event.keyCode {
            case 126: self.onMoveSelection?(-1); return nil
            case 125: self.onMoveSelection?(1); return nil
            case 123: guard self.allowCategoryArrowSwitch else { return event }; self.onSwitchCategory?(-1); return nil
            case 124: guard self.allowCategoryArrowSwitch else { return event }; self.onSwitchCategory?(1); return nil
            case 36, 76: self.onConfirmSelection?(); return nil
            case 53: self.onDismiss?(); return nil
            default: return event
            }
        }
        #endif
    }

    func tearDown() {
        #if canImport(AppKit)
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor); keyMonitor = nil }
        #endif
    }
}

public struct BlockPageEditorView: View {
    private let externalBinding: Binding<BlockPage>?
    private let externalValue: BlockPage?
    private let externalOnChange: ((BlockPage) -> Void)?
    private var requestedBlock = Binding<UUID?>.constant(nil)
    private var shouldAutoFocusTitle = false
    private var onDidConsumeTitleAutoFocus: (() -> Void)?

    public let repository: BlockPageRepository?
    public let workspaceStore: WorkspaceStore?
    public let availablePages: [BlockPage]
    private let childPages: [BlockWorkspaceBreadcrumb]?
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let uiZoomScale: CGFloat
    public let isReadOnly: Bool

    public let onOpenSubpage: ((UUID) -> Void)?; public let onCreateSubpage: ((UUID) -> BlockPage?)?
    public let onOpenDatabaseFullScreen: ((UUID) -> Void)?; public let onOpenLinkedNote: ((UUID) -> Void)?
    public let onOpenMindMap: ((UUID) -> Void)?; public let onOpenTemplates: (() -> Void)?
    public let inlineDatabaseBuilder: ((UUID) -> AnyView)?

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var slashKeyboard = SlashMenuKeyboardController()
    @State private var localDraftPage: BlockPage
    @State private var isIconPickerOpen = false; @State private var isCoverPickerOpen = false
    @State private var isHeaderHovered = false; @State private var isPropertiesExpanded = false
    @State private var newPropertyKey = ""; @State private var newPropertyValue = ""
    @State private var viewportWidth: CGFloat = 1000; @State private var focusedBlockId: UUID?
    @FocusState private var isTitleFocused: Bool
    @State private var slashAnchorBlockId: UUID?; @State private var slashQuery = ""
    @State private var slashCategory: SlashCommandCategory = .all; @State private var slashSelectedIndex = 0
    @State private var isOutlinePinnedOpen = false; @State private var activeHeadingId: UUID?
    @State private var highlightedBlockId: UUID?; @State private var revealTargetId: UUID?
    @State private var temporarilyExpandedToggleIds: Set<UUID> = []
    @State private var highlightTask: Task<Void, Never>?
    @State private var draggingBlockId: UUID?; @State private var dropTargetBlockId: UUID?
    @State private var pendingSaveTask: Task<Void, Never>?

    private init(
        externalBinding: Binding<BlockPage>?, externalValue: BlockPage?, externalOnChange: ((BlockPage) -> Void)?,
        initialPage: BlockPage, repository: BlockPageRepository?, workspaceStore: WorkspaceStore?,
        availablePages: [BlockPage], childPages: [BlockWorkspaceBreadcrumb]?, availableNotes: [(id: UUID, title: String)],
        accentColor: Color, uiZoomScale: CGFloat, isReadOnly: Bool,
        onOpenSubpage: ((UUID) -> Void)?, onNavigateToPage: ((UUID) -> Void)?, onCreateSubpage: ((UUID) -> BlockPage?)?,
        onOpenDatabaseFullScreen: ((UUID) -> Void)?, onOpenLinkedNote: ((UUID) -> Void)?,
        onOpenMindMap: ((UUID) -> Void)?, onOpenTemplates: (() -> Void)?,
        inlineDatabaseBuilder: ((UUID) -> AnyView)?, inlineDatabaseRenderer: ((UUID) -> AnyView)?
    ) {
        self.externalBinding = externalBinding; self.externalValue = externalValue; self.externalOnChange = externalOnChange
        self.repository = repository; self.workspaceStore = workspaceStore; self.availablePages = availablePages
        self.childPages = childPages; self.availableNotes = availableNotes; self.accentColor = accentColor
        self.uiZoomScale = min(1.4, max(0.8, uiZoomScale)); self.isReadOnly = isReadOnly
        self.onOpenSubpage = onOpenSubpage ?? onNavigateToPage; self.onCreateSubpage = onCreateSubpage
        self.onOpenDatabaseFullScreen = onOpenDatabaseFullScreen; self.onOpenLinkedNote = onOpenLinkedNote
        self.onOpenMindMap = onOpenMindMap; self.onOpenTemplates = onOpenTemplates
        self.inlineDatabaseBuilder = inlineDatabaseBuilder ?? inlineDatabaseRenderer
        self._localDraftPage = State(initialValue: initialPage)
    }

    public init(
        page: Binding<BlockPage>, repository: BlockPageRepository? = nil, workspaceStore: WorkspaceStore? = nil,
        availablePages: [BlockPage] = [], childPages: [BlockWorkspaceBreadcrumb]? = nil,
        availableNotes: [(id: UUID, title: String)] = [], accentColor: Color = Color(wsHex: "#E5A900"),
        uiZoomScale: CGFloat = 1.0, isReadOnly: Bool = false,
        onOpenSubpage: ((UUID) -> Void)? = nil, onNavigateToPage: ((UUID) -> Void)? = nil,
        onCreateSubpage: ((UUID) -> BlockPage?)? = nil, onOpenDatabaseFullScreen: ((UUID) -> Void)? = nil,
        onOpenLinkedNote: ((UUID) -> Void)? = nil, onOpenMindMap: ((UUID) -> Void)? = nil,
        onOpenTemplates: (() -> Void)? = nil, inlineDatabaseBuilder: ((UUID) -> AnyView)? = nil,
        inlineDatabaseRenderer: ((UUID) -> AnyView)? = nil
    ) {
        self.init(externalBinding: page, externalValue: nil, externalOnChange: nil, initialPage: page.wrappedValue,
                  repository: repository, workspaceStore: workspaceStore, availablePages: availablePages, childPages: childPages,
                  availableNotes: availableNotes, accentColor: accentColor, uiZoomScale: uiZoomScale, isReadOnly: isReadOnly,
                  onOpenSubpage: onOpenSubpage, onNavigateToPage: onNavigateToPage, onCreateSubpage: onCreateSubpage,
                  onOpenDatabaseFullScreen: onOpenDatabaseFullScreen, onOpenLinkedNote: onOpenLinkedNote,
                  onOpenMindMap: onOpenMindMap, onOpenTemplates: onOpenTemplates,
                  inlineDatabaseBuilder: inlineDatabaseBuilder, inlineDatabaseRenderer: inlineDatabaseRenderer)
    }

    public init(
        page: BlockPage, onChange: @escaping (BlockPage) -> Void, repository: BlockPageRepository? = nil,
        workspaceStore: WorkspaceStore? = nil, availablePages: [BlockPage] = [],
        childPages: [BlockWorkspaceBreadcrumb]? = nil, availableNotes: [(id: UUID, title: String)] = [],
        accentColor: Color = Color(wsHex: "#E5A900"), uiZoomScale: CGFloat = 1.0, isReadOnly: Bool = false,
        onOpenSubpage: ((UUID) -> Void)? = nil, onNavigateToPage: ((UUID) -> Void)? = nil,
        onCreateSubpage: ((UUID) -> BlockPage?)? = nil, onOpenDatabaseFullScreen: ((UUID) -> Void)? = nil,
        onOpenLinkedNote: ((UUID) -> Void)? = nil, onOpenMindMap: ((UUID) -> Void)? = nil,
        onOpenTemplates: (() -> Void)? = nil, inlineDatabaseBuilder: ((UUID) -> AnyView)? = nil,
        inlineDatabaseRenderer: ((UUID) -> AnyView)? = nil
    ) {
        self.init(externalBinding: nil, externalValue: page, externalOnChange: onChange, initialPage: page,
                  repository: repository, workspaceStore: workspaceStore, availablePages: availablePages, childPages: childPages,
                  availableNotes: availableNotes, accentColor: accentColor, uiZoomScale: uiZoomScale, isReadOnly: isReadOnly,
                  onOpenSubpage: onOpenSubpage, onNavigateToPage: onNavigateToPage, onCreateSubpage: onCreateSubpage,
                  onOpenDatabaseFullScreen: onOpenDatabaseFullScreen, onOpenLinkedNote: onOpenLinkedNote,
                  onOpenMindMap: onOpenMindMap, onOpenTemplates: onOpenTemplates,
                  inlineDatabaseBuilder: inlineDatabaseBuilder, inlineDatabaseRenderer: inlineDatabaseRenderer)
    }

    private var activePage: BlockPage { externalBinding?.wrappedValue ?? localDraftPage }
    internal func revealingBlock(_ request: Binding<UUID?>) -> Self { var v = self; v.requestedBlock = request; return v }
    internal func autoFocusingTitle(_ enabled: Bool, onConsume: @escaping () -> Void) -> Self {
        var v = self; v.shouldAutoFocusTitle = enabled; v.onDidConsumeTitleAutoFocus = onConsume; return v
    }

    private func commitMutation(_ mutate: (inout BlockPage) -> Void) {
        guard !isReadOnly else { return }
        var next = activePage; mutate(&next); next.updatedAt = Date()
        localDraftPage = next; externalBinding?.wrappedValue = next; externalOnChange?(next)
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
        pendingSaveTask?.cancel(); pendingSaveTask = nil
        if let repository, externalBinding == nil && externalOnChange == nil { _ = try? repository.savePage(activePage) }
    }

    public var body: some View {
        let page = activePage, headings = page.headings
        let leftGutterOffset: CGFloat = isReadOnly ? 0 : 46
        let isCenteredLayout = (page.properties["layoutAlign"] == "centered")
        let contentMaxWidth: CGFloat = isCenteredLayout ? (708 + leftGutterOffset) : .infinity
        let outlineReserve: CGFloat = (!headings.isEmpty && isOutlinePinnedOpen) ? 236 : 0
        let hasCover = !(page.coverStyle?.isEmpty ?? true), hasHeroIcon = BlockPageIconBadge.hasExplicitHeroIcon(page.icon)
        let directSubpages = childPages ?? availablePages
            .filter { $0.parentPageId == page.id && !$0.isDeleted && !$0.isTemplate && !$0.isSyncedSource }
            .map { BlockWorkspaceBreadcrumb(destination: .page(.init(kind: .notion, id: $0.id)), title: $0.localizedDisplayTitle, icon: $0.icon) }

        ZStack(alignment: .topTrailing) {
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let cover = page.coverStyle, !cover.isEmpty {
                            BlockPageCoverBannerView(coverStyle: cover, height: 176, isEditable: !isReadOnly) { nextCover in
                                commitMutation { $0.coverStyle = nextCover }
                            }.zIndex(0)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                pageHeroHeader(page: page, hasCover: hasCover, hasHeroIcon: hasHeroIcon)
                                    .padding(.leading, leftGutterOffset).padding(.top, hasCover ? (hasHeroIcon ? -38 : 28) : 36)
                                if !page.userVisibleProperties.isEmpty || isPropertiesExpanded || page.linkedNoteId != nil {
                                    pagePropertiesSection(page: page).padding(.leading, leftGutterOffset).padding(.top, 12)
                                }
                                if !directSubpages.isEmpty { childSubpagesStrip(subpages: directSubpages).padding(.leading, leftGutterOffset).padding(.top, 12) }
                            }
                            .padding(.leading, isCenteredLayout ? 26 : 12).padding(.trailing, isCenteredLayout ? 72 : 28)
                            .padding(.trailing, outlineReserve)
                            .frame(maxWidth: contentMaxWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: isCenteredLayout ? .center : .leading)

                            blockStackList(page: page, headings: headings, scrollProxy: scrollProxy,
                                           isCenteredLayout: isCenteredLayout, contentMaxWidth: contentMaxWidth,
                                           outlineReserve: outlineReserve).padding(.top, 14).zIndex(20)

                            if !isReadOnly {
                                bottomAppendZone(page: page).padding(.leading, leftGutterOffset)
                                    .padding(.leading, isCenteredLayout ? 26 : 12).padding(.trailing, isCenteredLayout ? 72 : 28)
                                    .padding(.trailing, outlineReserve)
                                    .frame(maxWidth: contentMaxWidth, alignment: .leading)
                                    .frame(maxWidth: .infinity, alignment: isCenteredLayout ? .center : .leading)
                                    .zIndex(1)
                            }
                        }
                        .zIndex(1)
                    }.padding(.bottom, 64)
                }
                .background(BlockEditorTheme.pageCanvas(colorScheme))
                .background(GeometryReader { geo in Color.clear.onAppear { viewportWidth = geo.size.width }.onChange(of: geo.size.width) { _, w in viewportWidth = w } })
                .onChange(of: requestedBlock.wrappedValue, initial: true) { _, id in if let id, !prepareReveal(id) { requestedBlock.wrappedValue = nil } }
                .onChange(of: revealTargetId, initial: true) { _, id in guard let id else { return }; DispatchQueue.main.async { revealLaidOutBlock(id, proxy: scrollProxy) } }
                .overlay(alignment: .topTrailing) {
                    if !headings.isEmpty && (isOutlinePinnedOpen || viewportWidth >= 920) {
                        BlockPageOutlineRail(headings: headings, stats: page.stats, activeHeadingId: activeHeadingId ?? headings.first?.id,
                                             isPinnedOpen: $isOutlinePinnedOpen, accentColor: accentColor) { jumpToHeading($0) }
                            .padding(.top, hasCover ? 192 : 24).padding(.trailing, 14)
                    }
                }
            }
        }
        .onAppear { wireSlashKeyboardCallbacks(); slashKeyboard.install(); refreshSyncedStateFromRepositoryIfNewer() }
        .onDisappear { slashKeyboard.tearDown(); highlightTask?.cancel(); flushPendingSaveImmediately() }
        .onChange(of: externalValue) { _, incoming in if let incoming, incoming != localDraftPage { localDraftPage = incoming } }
        .onChange(of: slashAnchorBlockId) { _, anchor in slashKeyboard.isMenuActive = (anchor != nil) }
        .onChange(of: slashQuery) { _, query in slashKeyboard.allowCategoryArrowSwitch = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func pageHeroHeader(page: BlockPage, hasCover: Bool, hasHeroIcon: Bool) -> some View {
        let isUntitledBlank = page.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasHeroIcon && !hasCover
        let hoverBarOpacity: Double = (!isReadOnly && (isHeaderHovered || isIconPickerOpen || isCoverPickerOpen)) ? 1.0 : (isUntitledBlank ? 0.52 : 0.0)
        let titleFontSize = (page.isSmallText ? 32 : 40) * uiZoomScale
        return VStack(alignment: .leading, spacing: 6) {
            if hasHeroIcon {
                Button { if !isReadOnly { isIconPickerOpen.toggle() } } label: {
                    BlockPageIconBadge(icon: page.icon, size: hasCover ? 68 : 56, accentColor: BlockEditorTheme.notionInk(colorScheme))
                        .frame(width: hasCover ? 78 : 66, height: hasCover ? 78 : 66).contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 10, showHoverBackground: !isReadOnly))
                .aexusPointingHand(!isReadOnly).help(L10n.t("点击更换或移除页面图标", "Click to change or remove page icon")).padding(.bottom, 4)
            }
            if !isReadOnly {
                HStack(spacing: 4) {
                    hoverActionButton(hasHeroIcon ? L10n.t("更换图标", "Change Icon") : L10n.t("添加图标", "Add Icon"), icon: "face.smiling") { isIconPickerOpen.toggle() }
                        .popover(isPresented: $isIconPickerOpen, arrowEdge: .bottom) {
                            BlockPageIconPickerPopover(currentIcon: page.icon, accentColor: BlockEditorTheme.notionBlue) { chosen in commitMutation { $0.icon = chosen }; isIconPickerOpen = false }
                        }
                    hoverActionButton(hasCover ? L10n.t("更换封面", "Change Cover") : L10n.t("添加封面", "Add Cover"), icon: "photo") { isCoverPickerOpen.toggle() }
                        .popover(isPresented: $isCoverPickerOpen, arrowEdge: .bottom) {
                            BlockCoverPickerPopover(currentCover: page.coverStyle) { selected in commitMutation { $0.coverStyle = selected }; isCoverPickerOpen = false }
                        }
                    hoverActionButton(isPropertiesExpanded ? L10n.t("收起属性", "Hide Properties") : L10n.t("添加属性", "Add Property"), icon: "plus") {
                        withAnimation(AexusMotion.snappySpring) { isPropertiesExpanded.toggle() }
                    }
                }
                .frame(height: 24, alignment: .leading).opacity(hoverBarOpacity).allowsHitTesting(hoverBarOpacity > 0.05)
                .animation(.easeOut(duration: 0.14), value: hoverBarOpacity)
            }
            ZStack(alignment: .topLeading) {
                if page.title.isEmpty {
                    Text(L10n.t("新页面", "New Page")).font(.system(size: titleFontSize, weight: .bold, design: page.fontStyle.swiftUIDesign))
                        .tracking(-0.8 * uiZoomScale).foregroundStyle(BlockEditorTheme.notionTitlePlaceholderInk(colorScheme)).allowsHitTesting(false)
                }
                TextField("", text: Binding(get: { page.title }, set: { t in commitMutation { $0.title = t } }), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: titleFontSize, weight: .bold, design: page.fontStyle.swiftUIDesign))
                    .tracking(-0.8 * uiZoomScale).foregroundStyle(BlockEditorTheme.notionInk(colorScheme))
                    .focused($isTitleFocused).disabled(isReadOnly).accessibilityLabel(L10n.t("页面标题", "Page Title"))
                    .onChange(of: isTitleFocused) { _, focused in if focused && focusedBlockId != nil { focusedBlockId = nil } }
                    .task(id: page.id) {
                        if shouldAutoFocusTitle && !isReadOnly && page.title.isEmpty {
                            isTitleFocused = true
                            onDidConsumeTitleAutoFocus?()
                        }
                    }
                    .onSubmit {
                        if let first = page.blocks.first { focusedBlockId = first.id }
                        else { let s = PageBlock.paragraph(""); commitMutation { $0.blocks = [s] }; focusedBlockId = s.id }
                    }
            }
        }.contentShape(Rectangle()).onHover { isHeaderHovered = $0 }
    }

    private func hoverActionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme)).padding(.horizontal, 6).padding(.vertical, 3)
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 4, showHoverBackground: true)).aexusPointingHand()
    }

    private func pagePropertiesSection(page: BlockPage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let noteId = page.linkedNoteId {
                let noteTitle = availableNotes.first(where: { $0.id == noteId })?.title ?? L10n.t("关联笔记", "Linked Note")
                HStack(spacing: 8) {
                    Text(L10n.t("关联笔记", "Linked Note")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                    Button { onOpenLinkedNote?(noteId) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "note.text").font(.system(size: 11, weight: .semibold))
                            Text(noteTitle.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : noteTitle).font(.system(size: 12, weight: .medium))
                            Image(systemName: "arrow.up.right").font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(accentColor).padding(.horizontal, 8).padding(.vertical, 3).background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain).aexusPointingHand().help(L10n.t("打开关联笔记", "Open Linked Note"))
                }
            }
            ForEach(page.userVisibleProperties, id: \.key) { entry in
                HStack(spacing: 8) {
                    Text(entry.key).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(width: 110, alignment: .leading).lineLimit(1)
                    TextField(L10n.t("空", "Empty"), text: Binding(get: { page.properties[entry.key] ?? "" }, set: { v in commitMutation { $0.properties[entry.key] = v } }))
                        .textFieldStyle(.plain).font(.system(size: 12.5)).disabled(isReadOnly)
                    if !isReadOnly && isPropertiesExpanded {
                        Button { commitMutation { _ = $0.properties.removeValue(forKey: entry.key) } } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                        }.buttonStyle(.plain).aexusPointingHand().help(L10n.t("移除此属性", "Remove Property"))
                    }
                }.padding(.vertical, 2)
            }
            if isPropertiesExpanded && !isReadOnly {
                HStack(spacing: 8) {
                    TextField(L10n.t("属性名", "Property name"), text: $newPropertyKey).textFieldStyle(.roundedBorder).font(.system(size: 12)).frame(width: 130)
                    TextField(L10n.t("属性值", "Property value"), text: $newPropertyValue).textFieldStyle(.roundedBorder).font(.system(size: 12)).onSubmit { addCustomProperty() }
                    let canAdd = !newPropertyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button { addCustomProperty() } label: {
                        Text(L10n.t("添加", "Add")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(canAdd ? Color.white : Color.secondary)
                            .padding(.horizontal, 11).padding(.vertical, 4.5)
                            .background(canAdd ? accentColor : AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6)).aexusPointingHand(canAdd).disabled(!canAdd)
                }.padding(.top, 4)
            }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(BlockEditorTheme.elevatedSurface(colorScheme).opacity(0.65)))
    }

    private func addCustomProperty() {
        let key = newPropertyKey.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        guard !key.isEmpty else { return }
        let val = newPropertyValue.trimmingCharacters(in: .whitespacesAndNewlines)
        commitMutation { $0.properties[key] = val }; newPropertyKey = ""; newPropertyValue = ""
    }

    private func childSubpagesStrip(subpages: [BlockWorkspaceBreadcrumb]) -> some View {
        let surface = BlockEditorTheme.elevatedSurface(colorScheme)
        let border = BlockEditorTheme.subtleBorder(colorScheme)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(L10n.t("子页面索引", "Subpages"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("\(subpages.count)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)))
                Spacer()
                if !isReadOnly, let createSubpage = onCreateSubpage {
                    Button {
                        if let created = createSubpage(activePage.id) {
                            onOpenSubpage?(created.id)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                            Text(L10n.t("新建子页", "Add Subpage")).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8).padding(.vertical, 3.5)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(accentColor.opacity(colorScheme == .dark ? 0.16 : 0.09)))
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 6, showHoverBackground: false))
                    .aexusPointingHand()
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 8)

            Rectangle().fill(border.opacity(0.65)).frame(height: 0.75)

            VStack(spacing: 0) {
                ForEach(Array(subpages.enumerated()), id: \.element.id) { idx, sub in
                    let isNoteChild: Bool = {
                        if case .page(let ref) = sub.destination { return ref.kind == .notes }
                        return false
                    }()
                    Button {
                        guard case .page(let ref) = sub.destination else { return }
                        if ref.kind == .notes { onOpenLinkedNote?(ref.id) } else { onOpenSubpage?(ref.id) }
                    } label: {
                        HStack(spacing: 9) {
                            BlockPageIconBadge(icon: sub.icon, size: 15, accentColor: accentColor)
                                .frame(width: 20, height: 20)
                            Text(sub.title)
                                .font(.system(size: 13 * uiZoomScale, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 8)
                            Text(isNoteChild ? L10n.t("笔记", "Note") : L10n.t("页面", "Page"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 11).padding(.vertical, 7.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.99, cornerRadius: 6, showHoverBackground: true))
                    .aexusPointingHand()
                    .accessibilityLabel(sub.title)

                    if idx < subpages.count - 1 {
                        Rectangle().fill(border.opacity(0.45)).frame(height: 0.6).padding(.leading, 40)
                    }
                }
            }
            .padding(.vertical, 3)
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(surface.opacity(colorScheme == .dark ? 0.62 : 0.55)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(border, lineWidth: 0.85))
    }

    private func blockStackList(page: BlockPage, headings: [BlockHeadingOutlineItem], scrollProxy: ScrollViewProxy,
                                isCenteredLayout: Bool, contentMaxWidth: CGFloat, outlineReserve: CGFloat) -> some View {
        var numberedCounter = 0, ordinals: [UUID: Int] = [:]
        for item in page.blocks { if item.type == .numberedList { numberedCounter += 1; ordinals[item.id] = numberedCounter } else { numberedCounter = 0 } }
        let callbacks = makeCallbacks(page: page, headings: headings, scrollProxy: scrollProxy,
                                      availableDatabaseWidth: max(480, viewportWidth - outlineReserve - 40))
        return LazyVStack(alignment: .leading, spacing: 5) {
            ForEach(page.blocks) { block in
                let isWideBlock = (block.type == .inlineDatabase)
                VStack(alignment: .leading, spacing: 4) {
                    BlockItemRowView(block: block, numberedIndex: ordinals[block.id] ?? 1, isInsideColumn: false,
                                     callbacks: callbacks, focusedBlockId: $focusedBlockId, activeSlashAnchorId: slashAnchorBlockId)
                        .overlay(alignment: .top) {
                            if dropTargetBlockId == block.id && draggingBlockId != block.id { Capsule().fill(accentColor).frame(height: 2.5).offset(y: -3) }
                        }
                        .onDrag { draggingBlockId = block.id; return NSItemProvider(object: block.id.uuidString as NSString) }
                        .onDrop(of: [.text], isTargeted: Binding(
                            get: { dropTargetBlockId == block.id },
                            set: { if $0 { dropTargetBlockId = block.id } else if dropTargetBlockId == block.id { dropTargetBlockId = nil } }
                        )) { _ in
                            guard let draggedId = draggingBlockId, draggedId != block.id else { draggingBlockId = nil; dropTargetBlockId = nil; return false }
                            withAnimation(.snappy(duration: 0.20)) { commitMutation { $0.blocks = BlockTreeEngine.moveBlock(id: draggedId, toTarget: block.id, edge: .below, in: $0.blocks) } }
                            draggingBlockId = nil; dropTargetBlockId = nil; return true
                        }
                }
                .padding(.leading, isWideBlock ? 8 : (isCenteredLayout ? 26 : 12))
                .padding(.trailing, isWideBlock ? 24 : (isCenteredLayout ? 72 : 28))
                .padding(.trailing, outlineReserve)
                .frame(maxWidth: isWideBlock ? .infinity : contentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: (isCenteredLayout && !isWideBlock) ? .center : .leading)
                .zIndex(slashAnchorBlockId == block.id ? 200 : 0)
            }
        }
    }

    private func bottomAppendZone(page: BlockPage) -> some View {
        let isCompletelyEmpty = page.blocks.count <= 1 && page.blocks.allSatisfy { $0.type == .paragraph && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return VStack(alignment: .leading, spacing: 0) {
            if isCompletelyEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("开始使用", "Get Started")).font(.system(size: 12, weight: .medium)).foregroundStyle(BlockEditorTheme.notionInk(colorScheme).opacity(0.38))
                    HStack(spacing: 14) {
                        if let onOpenTemplates { emptyStarterLink(L10n.t("从模板开始", "Templates"), systemImage: "sparkles", action: onOpenTemplates) }
                        emptyStarterLink(L10n.t("嵌入数据库", "Embed Database"), systemImage: "tablecells") {
                            commitMutation { $0.blocks = [.inlineDatabase(nil, title: L10n.t("未命名数据库", "Untitled Database"))] }
                        }
                        emptyStarterLink(L10n.t("待办清单", "To-do List"), systemImage: "checkmark.square") {
                            let todo = PageBlock(type: .todo, text: ""); commitMutation { $0.blocks = [todo] }; focusedBlockId = todo.id
                        }
                        emptyStarterLink(L10n.t("标注块", "Callout"), systemImage: "lightbulb") {
                            let callout = PageBlock(type: .callout, text: "", colorTone: .blue); commitMutation { $0.blocks = [callout] }; focusedBlockId = callout.id
                        }
                        emptyStarterLink(L10n.t("双栏布局", "2 Columns"), systemImage: "rectangle.split.2x1") { commitMutation { $0.blocks = [.columnList(columnCount: 2)] } }
                    }
                }.padding(.top, 56).transition(.opacity)
            }
            Color.clear.frame(maxWidth: .infinity, minHeight: 220).contentShape(Rectangle()).onTapGesture { focusOrAppendTrailingParagraph() }
        }
    }

    private func emptyStarterLink(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) { Image(systemName: systemImage).font(.system(size: 12, weight: .regular)); Text(title).font(.system(size: 13, weight: .regular)) }
                .foregroundStyle(BlockEditorTheme.notionInk(colorScheme).opacity(0.45)).padding(.horizontal, 6).padding(.vertical, 4)
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 4, showHoverBackground: true)).aexusPointingHand()
    }

    private func focusOrAppendTrailingParagraph() {
        if let last = activePage.blocks.last, last.type == .paragraph, last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { focusedBlockId = last.id; return }
        let appended = PageBlock.paragraph(""); commitMutation { $0.blocks.append(appended) }; focusedBlockId = appended.id
    }

    private func wireSlashKeyboardCallbacks() {
        slashKeyboard.onMoveSelection = { delta in
            let items = SlashCommandAction.filter(query: slashQuery, category: slashCategory)
            guard !items.isEmpty else { return }
            slashSelectedIndex = (slashSelectedIndex + delta + items.count) % items.count
        }
        slashKeyboard.onSwitchCategory = { delta in
            let all = SlashCommandCategory.allCases
            guard let currentIdx = all.firstIndex(of: slashCategory) else { return }
            let nextIdx = (currentIdx + delta + all.count) % all.count
            slashCategory = all[nextIdx]
            slashSelectedIndex = 0
        }
        slashKeyboard.onConfirmSelection = {
            guard let anchorId = slashAnchorBlockId else { return }
            let items = SlashCommandAction.filter(query: slashQuery, category: slashCategory)
            let idx = min(max(0, slashSelectedIndex), max(0, items.count - 1))
            if idx < items.count { applySlashCommand(items[idx], toBlockId: anchorId) } else { slashAnchorBlockId = nil }
        }
        slashKeyboard.onDismiss = { slashAnchorBlockId = nil; slashQuery = ""; slashCategory = .all }
    }

    private func applySlashCommand(_ action: SlashCommandAction, toBlockId blockId: UUID) {
        slashAnchorBlockId = nil; slashQuery = ""; slashCategory = .all; slashSelectedIndex = 0
        if let colCount = action.columnCountOverride {
            commitMutation { p in p.blocks = BlockTreeEngine.updateBlock(id: blockId, in: p.blocks) { $0.text = "" }; p.blocks = BlockTreeEngine.turnIntoColumns(blockId: blockId, columnCount: colCount, in: p.blocks) }
            return
        }
        if action.blockType == .subpageLink, let sub = onCreateSubpage?(activePage.id) {
            commitMutation { p in
                p.blocks.removeAll { $0.id != blockId && $0.type == .subpageLink && $0.targetPageId == sub.id }
                p.blocks = BlockTreeEngine.updateBlock(id: blockId, in: p.blocks) { $0.type = .subpageLink; $0.targetPageId = sub.id; $0.text = sub.localizedDisplayTitle }
            }
            return
        }
        if action.blockType == .syncedBlock {
            commitMutation { $0.blocks = BlockTreeEngine.updateBlock(id: blockId, in: $0.blocks) { $0.type = .paragraph; $0.text = "" } }
            convertBlockToSynced(blockId); return
        }
        commitMutation { p in
            p.blocks = BlockTreeEngine.updateBlock(id: blockId, in: p.blocks) { b in
                b.type = action.blockType
                if b.text.hasPrefix("/") { b.text = "" }
                if action.blockType == .callout && b.colorTone == .default { b.colorTone = .blue }
                if action.blockType == .columnList && b.columns.isEmpty { b.columns = [PageColumn(widthRatio: 0.5), PageColumn(widthRatio: 0.5)] }
            }
        }
        if action.blockType == .divider || action.blockType == .tableOfContents {
            let next = PageBlock.paragraph("")
            commitMutation { $0.blocks = BlockTreeEngine.insertBlock(next, relativeTo: blockId, position: .after, in: $0.blocks) }
            focusedBlockId = next.id
        } else { focusedBlockId = blockId }
    }

    private func refreshSyncedStateFromRepositoryIfNewer() {
        guard externalBinding == nil, let repo = repository, let persisted = try? repo.fetchPage(id: activePage.id),
              persisted.updatedAt > activePage.updatedAt.addingTimeInterval(0.001) else { return }
        localDraftPage = persisted; externalOnChange?(persisted)
    }

    private func convertBlockToSynced(_ blockId: UUID) {
        if let repo = repository { _ = try? repo.savePage(activePage) }
        if let result = try? repository?.createSyncedBlock(inPageId: activePage.id, fromBlockIds: [blockId]) {
            localDraftPage = result.updatedPage; externalBinding?.wrappedValue = result.updatedPage; externalOnChange?(result.updatedPage)
        } else {
            let localSourceId = UUID()
            commitMutation { p in
                p.blocks = BlockTreeEngine.updateBlock(id: blockId, in: p.blocks) { b in
                    b = .syncedBlock(sourceId: localSourceId, blocks: [PageBlock.paragraph(b.ownPlainText)], title: L10n.t("同步块", "Synced Block"))
                }
            }
        }
    }

    private func jumpToHeading(_ headingId: UUID) { activeHeadingId = headingId; if revealTargetId != headingId { _ = prepareReveal(headingId) } }

    private func prepareReveal(_ blockId: UUID) -> Bool {
        let entries = BlockTreeEngine.flattenBlocks(activePage.blocks)
        guard var entry = entries.first(where: { $0.block.id == blockId }) else { return false }
        let byId = Dictionary(uniqueKeysWithValues: entries.map { ($0.block.id, $0) })
        var expanded: Set<UUID> = []
        while let parentId = entry.parentBlockId, let parent = byId[parentId] {
            if parent.block.type == .toggle && !parent.block.isExpanded { expanded.insert(parentId) }
            entry = parent
        }
        temporarilyExpandedToggleIds = expanded; revealTargetId = blockId; return true
    }

    private func revealLaidOutBlock(_ id: UUID, proxy: ScrollViewProxy) {
        guard revealTargetId == id else { return }
        let isDeepLink = requestedBlock.wrappedValue == id
        highlightTask?.cancel()
        if isDeepLink {
            var tx = Transaction(animation: nil); tx.disablesAnimations = true
            withTransaction(tx) { proxy.scrollTo(id, anchor: .center) }
            highlightedBlockId = id; requestedBlock.wrappedValue = nil
        } else {
            withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(id, anchor: .top); highlightedBlockId = id }
        }
        revealTargetId = nil
        highlightTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(isDeepLink ? 2_400 : 1_100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { highlightedBlockId = nil }
        }
    }

    private func makeCallbacks(page: BlockPage, headings: [BlockHeadingOutlineItem], scrollProxy: ScrollViewProxy, availableDatabaseWidth: CGFloat) -> BlockTreeEditingCallbacks {
        BlockTreeEditingCallbacks(
            pageId: page.id, fontDesign: page.fontStyle.swiftUIDesign, isSmallText: page.isSmallText, uiZoomScale: uiZoomScale,
            accentColor: accentColor, isReadOnly: isReadOnly, availableDatabaseWidth: availableDatabaseWidth, allHeadings: headings, repository: repository, workspaceStore: workspaceStore,
            availablePages: availablePages, availableNotes: availableNotes, temporarilyExpandedToggleIds: temporarilyExpandedToggleIds,
            highlightedBlockId: highlightedBlockId, onCloseTemporaryToggle: { temporarilyExpandedToggleIds.remove($0) },
            inlineDatabaseBuilder: inlineDatabaseBuilder,
            slashMenuBuilder: { anchorId in
                AnyView(SlashCommandMenu(query: slashQuery, selectedCategory: $slashCategory, selectedIndex: $slashSelectedIndex, accentColor: accentColor,
                                         onSelectAction: { applySlashCommand($0, toBlockId: anchorId) }, onDismiss: { slashAnchorBlockId = nil; slashQuery = ""; slashCategory = .all }))
            },
            onMutateBlock: { id, transform in
                commitMutation { page in
                    let previous = BlockTreeEngine.findBlock(id: id, in: page.blocks)
                    var updated = BlockTreeEngine.updateBlock(id: id, in: page.blocks, transform: transform)
                    if let prev = previous, prev.type == .toggle, !prev.children.isEmpty,
                       let after = BlockTreeEngine.findBlock(id: id, in: updated), after.type != .toggle, !after.children.isEmpty {
                        let hoisted = after.children
                        updated = BlockTreeEngine.updateBlock(id: id, in: updated) { $0.children = [] }
                        var anchor = id
                        for child in hoisted {
                            updated = BlockTreeEngine.insertBlock(child, relativeTo: anchor, position: .after, in: updated)
                            anchor = child.id
                        }
                    }
                    page.blocks = updated
                }
            },
            onInsertAfter: { anchorId, newBlock in commitMutation { $0.blocks = BlockTreeEngine.insertBlock(newBlock, relativeTo: anchorId, position: .after, in: $0.blocks) } },
            onInsertInsideToggle: { toggleId, child in commitMutation { $0.blocks = BlockTreeEngine.insertBlock(child, relativeTo: toggleId, position: .insideEnd, in: $0.blocks) } },
            onDeleteBlock: { id in
                let flatBefore = BlockTreeEngine.flattenBlocks(activePage.blocks).map(\.block.id)
                let deletedIdx = flatBefore.firstIndex(of: id)
                var remainingFlat: [UUID] = []
                commitMutation { page in
                    page.blocks = BlockTreeEngine.deleteBlock(id: id, in: page.blocks)
                    remainingFlat = BlockTreeEngine.flattenBlocks(page.blocks).map(\.block.id)
                }
                let remainingSet = Set(remainingFlat)
                if let anchor = slashAnchorBlockId, !remainingSet.contains(anchor) {
                    slashAnchorBlockId = nil; slashQuery = ""; slashCategory = .all
                }
                if let deletedIdx, !remainingFlat.isEmpty {
                    let prevCandidate = flatBefore[..<deletedIdx].last(where: { remainingSet.contains($0) })
                    let nextCandidate = flatBefore[(deletedIdx + 1)...].first(where: { remainingSet.contains($0) })
                    focusedBlockId = prevCandidate ?? nextCandidate
                } else if let currentFocus = focusedBlockId, !remainingSet.contains(currentFocus) {
                    focusedBlockId = nil
                }
            },
            onDuplicateBlock: { id in
                var newId: UUID?
                commitMutation { p in let dup = BlockTreeEngine.duplicateBlock(id: id, in: p.blocks); p.blocks = dup.blocks; newId = dup.duplicatedId }
                if let newId { focusedBlockId = newId }
            },
            onMoveBlockDirection: { id, dir in withAnimation(.snappy(duration: 0.18)) { commitMutation { $0.blocks = BlockTreeEngine.moveBlock(id: id, direction: dir, in: $0.blocks) } } },
            onTurnIntoColumns: { id, count in withAnimation(.snappy(duration: 0.22)) { commitMutation { $0.blocks = BlockTreeEngine.turnIntoColumns(blockId: id, columnCount: count, in: $0.blocks) } } },
            onUnwrapColumns: { id in withAnimation(.snappy(duration: 0.22)) { commitMutation { $0.blocks = BlockTreeEngine.unwrapColumns(blockId: id, in: $0.blocks) } } },
            onAdjustColumnRatio: { blockId, dividerIdx, delta in
                commitMutation { p in p.blocks = BlockTreeEngine.updateBlock(id: blockId, in: p.blocks) { $0.columns = BlockTreeEngine.adjustColumnRatio(columns: $0.columns, dividerIndex: dividerIdx, deltaRatio: delta) } }
            },
            onAppendBlockToColumn: { colListId, columnId in
                let fresh = PageBlock.paragraph("")
                commitMutation { p in p.blocks = BlockTreeEngine.updateBlock(id: colListId, in: p.blocks) { if let idx = $0.columns.firstIndex(where: { $0.id == columnId }) { $0.columns[idx].blocks.append(fresh) } } }
                focusedBlockId = fresh.id
            },
            onConvertToSyncedBlock: { convertBlockToSynced($0) },
            onUnlinkSyncedBlock: { syncedId in
                if let repo = repository { _ = try? repo.savePage(activePage) }
                if let updated = try? repository?.unlinkSyncedBlock(inPageId: activePage.id, syncedBlockId: syncedId) {
                    localDraftPage = updated; externalBinding?.wrappedValue = updated; externalOnChange?(updated)
                } else {
                    commitMutation { p in
                        if let found = BlockTreeEngine.findBlock(id: syncedId, in: p.blocks) {
                            var next = p.blocks, anchor = syncedId
                            for item in found.children.map(BlockTreeEngine.cloneWithFreshIDs) { next = BlockTreeEngine.insertBlock(item, relativeTo: anchor, position: .after, in: next); anchor = item.id }
                            p.blocks = BlockTreeEngine.deleteBlock(id: syncedId, in: next)
                        }
                    }
                }
            },
            onLinkSyncedToPage: { sourceId, targetPageId in
                if let repo = repository { _ = try? repo.savePage(activePage) }
                _ = try? repository?.linkSyncedBlock(sourceId: sourceId, intoPageId: targetPageId)
            },
            onPropagateSyncedBlocks: { sourceId, updatedBlocks in
                commitMutation { p in let r = BlockTreeEngine.replacingSyncedMirrors(sourceId: sourceId, updatedBlocks: updatedBlocks, in: p.blocks); if r.didChange { p.blocks = r.blocks } }
                _ = try? repository?.updateSyncedContent(sourceId: sourceId, blocks: updatedBlocks)
            },
            onOpenSlashMenu: { anchorId, query in
                if slashAnchorBlockId != anchorId { slashCategory = .all }
                slashAnchorBlockId = anchorId; slashQuery = query; slashSelectedIndex = 0
            },
            onCloseSlashMenu: { if slashAnchorBlockId != nil { slashAnchorBlockId = nil; slashQuery = ""; slashCategory = .all } },
            onRequestFocus: { nextId in DispatchQueue.main.async { focusedBlockId = nextId } },
            onScrollToHeading: { jumpToHeading($0) },
            onOpenSubpage: onOpenSubpage, onCreateSubpage: onCreateSubpage,
            onOpenDatabaseFullScreen: onOpenDatabaseFullScreen, onOpenLinkedNote: onOpenLinkedNote, onOpenMindMap: onOpenMindMap
        )
    }
}
