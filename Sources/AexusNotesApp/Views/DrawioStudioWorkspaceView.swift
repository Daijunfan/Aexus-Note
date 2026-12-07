import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

public struct DrawioStudioWorkspaceView: View {
    @ObservedObject public var appState: AppState
    public let isWorkspaceActive: Bool

    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var canvasController: DrawioCanvasController
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    @AppStorage("aexus.drawio.splitNoteWidth.v1") private var persistedSplitWidth: Double = 400
    @State private var liveSplitWidth: CGFloat? = nil
    @State private var dragStartWidth: CGFloat? = nil
    @State private var isDraggingSplitter: Bool = false
    @State private var isHoveringSplitter: Bool = false
    @State private var isDropTargeted: Bool = false
    @State private var isRenamingPageSheetPresented: Bool = false
    @State private var pageRenameDraft: String = ""

    private let minSplitWidth: CGFloat = 320
    private let maxSplitWidth: CGFloat = 640

    public init(
        appState: AppState,
        isWorkspaceActive: Bool = true
    ) {
        self.appState = appState
        self.isWorkspaceActive = isWorkspaceActive
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
        self._canvasController = ObservedObject(wrappedValue: appState.drawioStore.canvasController)
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
    }

    private var isDarkAppearance: Bool {
        switch appState.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return colorScheme == .dark
        }
    }

    private var diagramAccentColor: Color {
        Color(hex: drawioStore.activeDiagram?.accentHex ?? "#F08705")
    }

    private var effectiveSplitNoteId: UUID? {
        drawioStore.resolvedEffectiveSplitNoteId
    }

    private var clampedSplitWidth: CGFloat {
        let raw = liveSplitWidth ?? CGFloat(persistedSplitWidth)
        return min(max(raw, minSplitWidth), maxSplitWidth)
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            GeometryReader { geo in
                let isSplitOpen = isWorkspaceActive && drawioStore.isSplitStudioVisible
                let useHorizontalSplit = geo.size.width >= 760
                let maxSplitAllowed = max(minSplitWidth, geo.size.width - 380 - 9)
                let splitPaneWidth = min(clampedSplitWidth, min(maxSplitAllowed, max(minSplitWidth, geo.size.width * 0.45)))
                let canvasPaneWidth = (isSplitOpen && useHorizontalSplit)
                    ? max(360, geo.size.width - splitPaneWidth - 9)
                    : geo.size.width

                let layout = isSplitOpen && !useHorizontalSplit
                    ? AnyLayout(VStackLayout(spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 0))

                layout {
                    canvasWorkspace(canvasPaneWidth: canvasPaneWidth)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if isSplitOpen {
                        if useHorizontalSplit {
                            splitResizeDivider(totalWidth: geo.size.width)
                        } else {
                            HairlineDivider(axis: .horizontal)
                        }
                        splitNoteStudioPane
                            .frame(
                                width: useHorizontalSplit ? splitPaneWidth : nil,
                                height: useHorizontalSplit ? nil : max(160, min(300, geo.size.height * 0.36))
                            )
                            .transition(.opacity)
                    }
                }
                .animation(AexusMotion.panelSpring, value: drawioStore.isSplitStudioVisible)
                .animation(AexusMotion.snappySpring, value: canvasController.isWalkthroughActive)
                .animation(AexusMotion.snappySpring, value: canvasController.activeToolMode)
                .animation(AexusMotion.snappySpring, value: shouldShowBlankCanvasGuide)
                .animation(AexusMotion.snappySpring, value: shouldShowSelectionBindingPill)
            }
        }
        .background(AexusTokens.warmCanvasBackdrop)
        .onAppear {
            drawioStore.bootstrapIfNeeded()
            drawioStore.markWorkspaceMounted()
            canvasController.setLanguage(l10n.isEnglish ? "en" : "zh")
            if let active = drawioStore.activeDiagram {
                if canvasController.activeDiagramId != active.id,
                   !drawioStore.hasPendingCanvasLoad(for: active.id) {
                    drawioStore.selectDiagram(id: active.id, isDark: isDarkAppearance)
                } else {
                    drawioStore.pushAllNoteMetadataOverlays()
                }
            }
        }
        .onChange(of: l10n.language) { _, _ in
            canvasController.setLanguage(l10n.isEnglish ? "en" : "zh")
        }
        .onChange(of: isWorkspaceActive) { _, active in
            if !active {
                appState.flushPendingSaves(flushDrawioCanvas: false)
            } else {
                drawioStore.pushAllNoteMetadataOverlays()
            }
        }
        .onChange(of: isDarkAppearance) { _, nextDark in
            canvasController.pushPreferences(darkMode: nextDark)
        }
        .onChange(of: drawioStore.isSplitStudioVisible) { _, _ in
            if isWorkspaceActive {
                canvasController.scheduleViewportRefit(delayMs: 140)
            }
        }
        .onDisappear {
            drawioStore.flushPendingDetachedNoteSaves()
            canvasController.flushSnapshotNow()
        }
        .sheet(isPresented: $drawioStore.isTemplateGalleryPresented) {
            DrawioTemplateGallerySheet(
                accentColor: sidebarStore.accentColor,
                onSelectTemplate: { template, createLinkedNotes in
                    drawioStore.isTemplateGalleryPresented = false
                    _ = drawioStore.createDiagramFromTemplate(
                        template,
                        createLinkedNotes: createLinkedNotes,
                        isDark: isDarkAppearance
                    )
                },
                onCancel: {
                    drawioStore.isTemplateGalleryPresented = false
                }
            )
        }
        .sheet(isPresented: $drawioStore.isNotePickerPresented) {
            existingNotePickerSheet
        }
        .sheet(isPresented: $isRenamingPageSheetPresented) {
            renamePageSheet
        }
    }

    private var shouldShowSelectionBindingPill: Bool {
        isWorkspaceActive
            && canvasController.selectionCount == 1
            && canvasController.isSelectedVertex
            && canvasController.activeToolMode != .connect
            && !canvasController.isWalkthroughActive
            && !isDropTargeted
    }

    private func canvasWorkspace(canvasPaneWidth: CGFloat) -> some View {
        canvasStage(canvasPaneWidth: canvasPaneWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }

    private func canvasStage(canvasPaneWidth: CGFloat) -> some View {
        ZStack {
            DrawioWebCanvasRepresentable(
                controller: canvasController,
                isDark: isDarkAppearance,
                isActive: isWorkspaceActive,
                onDropIdentifierString: { rawToken, dropPoint in
                    drawioStore.handleCanvasDropToken(rawToken, at: dropPoint)
                },
                onDropDrawioFileURLs: { urls in
                    var importedAny = false
                    for url in urls {
                        if drawioStore.importDrawioFile(at: url, autoBindVertices: false, isDark: isDarkAppearance) != nil {
                            importedAny = true
                        }
                    }
                    return importedAny
                },
                onDropTargetChanged: { targeted in
                    if isDropTargeted != targeted {
                        withAnimation(AexusMotion.microHover) {
                            isDropTargeted = targeted
                        }
                    }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onDrop(of: [.plainText, .text], isTargeted: $isDropTargeted) { providers, location in
                handleDropProviders(providers, at: location)
            }

            // Drag-and-Drop Halo Overlay
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(diagramAccentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(diagramAccentColor.opacity(0.05))
                    )
                    .overlay(alignment: .top) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.viewfinder")
                                .font(.system(size: 12, weight: .semibold))
                            Text(L10n.t("放置以关联笔记", "Drop to link note"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(diagramAccentColor)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 16)
                    }
                    .padding(10)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            // Feather-Light Blank Canvas Quick-Start Card (Auto-hides on first node!)
            if shouldShowBlankCanvasGuide {
                blankCanvasQuickStartCard
                    .offset(y: -26)
                    .transition(.scale(scale: 0.95).combined(with: .opacity))
            }

            // Commercial-Grade Floating In-Canvas Note Mini-Window (Double-Click Any Bound Node)
            if isWorkspaceActive, let floatingTarget = drawioStore.floatingNoteWindow {
                GeometryReader { overlayGeo in
                    ZStack {
                        DrawioFloatingNoteWindowView(
                            appState: appState,
                            drawioStore: drawioStore,
                            target: floatingTarget,
                            accentColor: diagramAccentColor,
                            canvasSize: overlayGeo.size
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .transition(.scale(scale: 0.95).combined(with: .opacity))
                .zIndex(25)
            }
        }
        .animation(AexusMotion.snappySpring, value: drawioStore.floatingNoteWindow)
        // Contextual Shape-to-Note Action Pill & Connect Mode Banner (Top-Center, Floating)
        .overlay(alignment: .top) {
            if shouldShowSelectionBindingPill {
                NodeFlowSelectionBindingPill(
                    appState: appState,
                    drawioStore: drawioStore,
                    canvasController: canvasController,
                    accentColor: diagramAccentColor,
                    isCompact: canvasPaneWidth < 680
                )
                .padding(.top, 12)
                .padding(.horizontal, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if canvasController.activeToolMode == .connect && !canvasController.isWalkthroughActive {
                HStack(spacing: 8) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(diagramAccentColor)
                    Text(L10n.t("选择要连接的两个形状", "Select two shapes to connect"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .lineLimit(1)
                    Button(L10n.t("完成", "Done")) {
                        withAnimation(AexusMotion.snappySpring) {
                            canvasController.setToolMode(.select)
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(diagramAccentColor)
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(AexusTokens.glassBorder, lineWidth: 0.8))
                .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Floating Freeform Bottom Glass Pills (Creation Dock + Zoom/Page Control) directly over infinite canvas
        .overlay(alignment: .bottom) {
            let ultraNarrow = canvasPaneWidth < 420
            HStack(alignment: .center, spacing: ultraNarrow ? 4 : 8) {
                if canvasController.isWalkthroughActive {
                    walkthroughFloatingHUD
                } else {
                    DrawioFloatingToolbarView(
                        canvasController: canvasController,
                        drawioStore: drawioStore,
                        accentColor: diagramAccentColor,
                        isDarkAppearance: isDarkAppearance,
                        isCompact: canvasPaneWidth < 790,
                        availableWidth: canvasPaneWidth
                    )
                }
                Spacer(minLength: ultraNarrow ? 4 : 8)
                zoomAndPageControls(canvasPaneWidth: canvasPaneWidth)
                    .fixedSize(horizontal: true, vertical: true)
            }
            .padding(.horizontal, ultraNarrow ? 8 : 14)
            .padding(.bottom, 12)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.t("节点流图画布工具", "Node Flow canvas tools"))
        }
    }

    private var shouldShowBlankCanvasGuide: Bool {
        guard let diagram = drawioStore.activeDiagram, diagram.nodeCount == 0 else { return false }
        return canvasController.isEngineReady && !canvasController.liveCanvasHasNodes
            && canvasController.selectionCount == 0 && !isDropTargeted && !canvasController.isWalkthroughActive
    }

    private var blankCanvasQuickStartCard: some View {
        VStack(spacing: 9) {
            Text(L10n.t("拖入笔记，或添加形状", "Drop a note, or add a shape"))
                .font(.callout)
                .foregroundStyle(AexusTokens.secondaryInk)
            Button {
                canvasController.insertQuickShape(.roundedCard)
            } label: {
                Label(L10n.t("添加形状", "Add Shape"), systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .aexusPointingHand()
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))
    }

    private func localizedPageDisplayName(_ rawName: String) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return L10n.t("第 1 页", "Page 1")
        }
        switch trimmed.lowercased() {
        case "architecture":
            return L10n.t("系统架构", "Architecture")
        case "overview":
            return L10n.t("总览", "Overview")
        case "backend":
            return L10n.t("后端", "Backend")
        case "frontend":
            return L10n.t("前端", "Frontend")
        case "pipeline":
            return L10n.t("管线", "Pipeline")
        case "flowchart":
            return L10n.t("流程图", "Flowchart")
        default:
            break
        }
        // Standard default page numbering: "Page-1", "Page 1", "第 1 页" -> localized cleanly
        if let range = trimmed.range(of: #"^(?:[Pp]age[\s\-]+(\d+)|第\s*(\d+)\s*页)$"#, options: .regularExpression) {
            let matched = String(trimmed[range])
            let digits = matched.filter(\.isNumber)
            if !digits.isEmpty {
                return L10n.t("第 \(digits) 页", "Page \(digits)")
            }
        }
        return rawName
    }

    private func zoomAndPageControls(canvasPaneWidth: CGFloat) -> some View {
        let ultraNarrow = canvasPaneWidth < 420
        let compact = canvasPaneWidth < 620
        let showsZoomButtons = canvasPaneWidth >= 480
        let showsPageSwitcher = !ultraNarrow || canvasController.pages.count > 1
        let showsPageName = !ultraNarrow && (!compact || canvasController.pages.count > 1)
        let pageNameWidth: CGFloat = compact ? (showsZoomButtons ? 72 : 44) : 88

        return AexusFloatingGlassBar(
            cornerRadius: 15,
            horizontalPadding: ultraNarrow ? 6 : 8,
            verticalPadding: 5
        ) {
            HStack(spacing: ultraNarrow ? 3 : 5) {
                if showsPageSwitcher {
                    pageSwitcherMenu(compact: compact, nameWidth: showsPageName ? pageNameWidth : nil)
                }
                if !compact && showsPageSwitcher {
                    Rectangle()
                        .fill(AexusTokens.hairline)
                        .frame(width: 1, height: 14)
                }
                if showsZoomButtons { zoomOutButton }
                zoomPercentMenu
                if showsZoomButtons { zoomInButton }
                fitScreenButton
            }
            .frame(height: 32)
        }
    }

    private func pageSwitcherMenu(compact: Bool, nameWidth: CGFloat?) -> some View {
        let currentDisplayName = localizedPageDisplayName(canvasController.currentPageName)
        return Menu {
            if !canvasController.pages.isEmpty {
                Section(L10n.t("画布页面 (\(canvasController.pages.count))", "Canvas Pages (\(canvasController.pages.count))")) {
                    ForEach(canvasController.pages) { pg in
                        let displayName = localizedPageDisplayName(pg.name)
                        Button {
                            canvasController.selectPage(id: pg.id)
                        } label: {
                            if pg.id == canvasController.currentPageId {
                                Label(displayName, systemImage: "checkmark")
                            } else {
                                Text(displayName)
                            }
                        }
                    }
                }
                Divider()
            }
            Button {
                canvasController.createNewPage()
            } label: {
                Label(L10n.t("新建页面", "New Page"), systemImage: "plus.rectangle.on.rectangle")
            }
            Button {
                canvasController.duplicateCurrentPage()
            } label: {
                Label(L10n.t("复制当前页", "Duplicate Page"), systemImage: "doc.on.doc")
            }
            Button {
                pageRenameDraft = canvasController.currentPageName
                isRenamingPageSheetPresented = true
            } label: {
                Label(L10n.t("重命名当前页…", "Rename Page…"), systemImage: "pencil")
            }
            if canvasController.pages.count > 1 {
                Divider()
                Button(role: .destructive) {
                    canvasController.deletePage(id: canvasController.currentPageId)
                } label: {
                    Label(L10n.t("删除当前页", "Delete Page"), systemImage: "trash")
                }
            }
        } label: {
            HStack(spacing: 4) {
                if !compact || nameWidth == nil {
                    Image(systemName: "square.stack")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AexusTokens.secondaryInk)
                }
                if nameWidth != nil {
                    Text(currentDisplayName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 4)
            .frame(height: 22)
        }
        .menuStyle(.borderlessButton)
        .tint(AexusTokens.primaryInk)
        .frame(maxWidth: nameWidth.map { $0 + (compact ? 24 : 40) })
        .fixedSize(horizontal: false, vertical: true)
        .aexusPointingHand()
        .accessibilityLabel(L10n.t("当前画布页 \(currentDisplayName)", "Current page \(currentDisplayName)"))
        .help(L10n.t("切换或管理画布页面 · \(currentDisplayName)", "Switch or manage pages · \(currentDisplayName)"))
    }

    private var zoomOutButton: some View {
        Button {
            canvasController.performCommand("zoomOut")
        } label: {
            Image(systemName: "minus")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(AexusTokens.secondaryInk)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusInteractiveHover(cornerRadius: 5.5, accentColor: diagramAccentColor)
        .help(L10n.t("缩小画布 (⌘-)", "Zoom Out (⌘-)"))
    }

    private var zoomPercentMenu: some View {
        Menu {
            ForEach([50, 75, 100, 125, 150, 200], id: \.self) { pct in
                Button("\(pct)%") {
                    canvasController.setZoomScale(Double(pct) / 100.0)
                }
            }
            Divider()
            Button {
                canvasController.performCommand("fitWindow")
            } label: {
                Label(L10n.t("适应窗口大小 (⇧⌘H)", "Fit to Window (⇧⌘H)"), systemImage: "arrow.up.left.and.arrow.down.right.square")
            }
            Button {
                canvasController.performCommand("resetZoom")
            } label: {
                Label(L10n.t("重置为 100% (⌘0)", "Reset to 100% (⌘0)"), systemImage: "1.magnifyingglass")
            }
        } label: {
            Text("\(canvasController.zoomPercent)%")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AexusTokens.primaryInk)
                .frame(minWidth: 38)
                .frame(height: 22)
        }
        .menuStyle(.borderlessButton)
        .tint(AexusTokens.primaryInk)
        .fixedSize()
        .aexusPointingHand()
        .help(L10n.t("调整缩放比例或适应屏幕", "Zoom level & fit to screen"))
    }

    private var zoomInButton: some View {
        Button {
            canvasController.performCommand("zoomIn")
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(AexusTokens.secondaryInk)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusInteractiveHover(cornerRadius: 5.5, accentColor: diagramAccentColor)
        .help(L10n.t("放大画布 (⌘+)", "Zoom In (⌘+)"))
    }

    private var fitScreenButton: some View {
        Button {
            canvasController.performCommand("fitWindow")
        } label: {
            Image(systemName: "viewfinder")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AexusTokens.secondaryInk)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusInteractiveHover(cornerRadius: 5.5, accentColor: diagramAccentColor)
        .help(L10n.t("适应窗口全览 (⇧⌘H)", "Fit Canvas to Window (⇧⌘H)"))
    }

    // MARK: - Split Note Studio Pane (Right Side, On-Demand)

    private func splitResizeDivider(totalWidth: CGFloat) -> some View {
        ZStack {
            HairlineDivider(axis: .vertical)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill((isHoveringSplitter || isDraggingSplitter) ? diagramAccentColor.opacity(0.65) : Color.clear)
                .frame(width: 2.5, height: 36)
            Color.clear
                .frame(width: 8)
                .contentShape(Rectangle())
        }
        .frame(width: 8)
        .drawioResizeLeftRight()
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHoveringSplitter = hovering
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    isDraggingSplitter = true
                    if dragStartWidth == nil {
                        dragStartWidth = clampedSplitWidth
                    }
                    let base = dragStartWidth ?? clampedSplitWidth
                    let proposed = base - value.translation.width
                    let maxAllowed = min(maxSplitWidth, max(minSplitWidth, totalWidth * 0.45))
                    liveSplitWidth = min(max(proposed, minSplitWidth), maxAllowed)
                }
                .onEnded { _ in
                    if let finalW = liveSplitWidth {
                        persistedSplitWidth = Double(finalW)
                    }
                    liveSplitWidth = nil
                    dragStartWidth = nil
                    isDraggingSplitter = false
                }
        )
    }

    private var splitNoteStudioPane: some View {
        let isDetached = effectiveSplitNoteId.map { drawioStore.isDetachedPadNote($0) } ?? false
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: isDetached ? "doc.plaintext" : "doc.text.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isDetached ? Color.purple : diagramAccentColor)

                if let noteId = effectiveSplitNoteId,
                   let detached = drawioStore.detachedNote(for: noteId) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(detached.title.isEmpty ? L10n.t("Pad 独立笔记", "Pad Note") : detached.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AexusTokens.primaryInk)
                            .lineLimit(1)
                        Text(L10n.t("Pad 独立笔记 · 与 Notes 解耦", "Pad Note · Decoupled"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.purple)
                            .lineLimit(1)
                    }
                } else if let noteId = effectiveSplitNoteId,
                          let note = appState.referenceNoteSummary(for: noteId), !note.isDeleted {
                    let formattedNoteTitle = LaTeXDisplayFormatter.formatForDisplay(note.title)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(formattedNoteTitle.isEmpty ? L10n.t("无标题节点笔记", "Untitled Node Note") : formattedNoteTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(AexusTokens.primaryInk)
                            .lineLimit(1)
                        Text(sidebarStore.snapshot.foldersById[note.folderId]?.name ?? L10n.t("笔记", "Notes"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(AexusTokens.secondaryInk)
                            .lineLimit(1)
                    }
                } else {
                    Text(L10n.t("关联笔记工作台", "Linked Note Studio"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AexusTokens.secondaryInk)
                }

                Spacer(minLength: 4)

                Button {
                    drawioStore.followCanvasSelection.toggle()
                } label: {
                    HStack(spacing: 3.5) {
                        Circle()
                            .fill(drawioStore.followCanvasSelection ? Color.green : AexusTokens.tertiaryInk)
                            .frame(width: 5.5, height: 5.5)
                        Text(L10n.t("跟随选中", "Follow"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AexusTokens.secondaryInk)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(AexusTokens.subtleControlFill))
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("点击画布形状时自动同步切换右侧笔记", "Auto-switch right pane when selecting bound shapes"))

                if let noteId = effectiveSplitNoteId {
                    TopBarIconButton(systemImage: "scope", tooltip: L10n.t("在画布聚焦定位此节点", "Locate bound shape on canvas")) {
                        canvasController.spotlight(noteId: noteId)
                    }
                    if !isDetached {
                        TopBarIconButton(systemImage: "arrow.up.left.and.arrow.down.right", tooltip: L10n.t("在笔记编辑器全屏打开", "Open in Note Editor")) {
                            appState.flushPendingSaves(flushDrawioCanvas: false)
                            drawioStore.jumpToBoundNoteFromActiveCanvas(noteId: noteId)
                        }
                    }
                }

                TopBarIconButton(systemImage: "xmark", tooltip: L10n.t("收起关联笔记分屏", "Close Split Note Pane")) {
                    withAnimation(AexusMotion.panelSpring) {
                        drawioStore.isSplitStudioVisible = false
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(AexusTokens.sidebarSurface)

            HairlineDivider(axis: .horizontal)

            if let noteId = effectiveSplitNoteId, isDetached {
                NoteEditorView(
                    document: drawioStore.detachedDocumentBinding(for: noteId),
                    noteId: noteId,
                    settings: appState.settings,
                    commandController: drawioStore.splitEditorCommandController,
                    attachmentStore: appState.attachmentStore,
                    availableNotes: appState.availableNoteSummaries,
                    availableTags: appState.availableTagNames,
                    onOpenNoteLink: { nextId in
                        appState.navigateToNote(id: nextId)
                    },
                    onCreateNoteLink: { title in
                        appState.openOrCreateNoteLink(title: title)
                    },
                    onSelectTag: { tag in
                        appState.selectSingleTag(tag)
                    },
                    onAttachmentAdded: { attachment in
                        appState.handleAttachmentAdded(attachment)
                    },
                    isReadOnly: false,
                    onQuickLook: { url in
                        WindowManager.shared.previewFile(at: url)
                    },
                    onAttachmentDeleted: { attachmentId in
                        appState.deleteAttachment(id: attachmentId)
                    }
                )
                .id(noteId)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppleNotesTheme.editorBackground)
            } else if let noteId = effectiveSplitNoteId {
                CanvasNotePreviewHostView(
                    appState: appState,
                    noteId: noteId,
                    externalCommandController: drawioStore.splitEditorCommandController,
                    onSwitchPreviewNote: { nextId in
                        drawioStore.splitStudioNoteId = nextId
                        canvasController.spotlight(noteId: nextId)
                    },
                    onClosePreview: {
                        withAnimation(AexusMotion.panelSpring) {
                            drawioStore.isSplitStudioVisible = false
                        }
                    }
                )
            } else {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(diagramAccentColor.opacity(0.12))
                            .frame(width: 56, height: 56)
                        Image(systemName: "square.on.circle")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(diagramAccentColor)
                    }
                    Text(L10n.t("选中任意形状即可绑定或预览笔记", "Select any shape to bind or preview a note"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(AexusTokens.primaryInk)
                    Text(L10n.t("选中画布上的任意形状后，可在上方操作条绑定笔记，或双击已绑定形状直接跳转到完整编辑器。", "Select any shape on the canvas to bind a note from the contextual bar, or double-click a bound shape to jump straight to the Note Editor."))
                        .font(.system(size: 12))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AexusTokens.canvasPaper)
            }
        }
        .background(SplitStudioResponderAnchor(drawioStore: drawioStore))
    }

    // MARK: - 120Hz Topological Walkthrough Floating HUD

    private var walkthroughFloatingHUD: some View {
        let steps = canvasController.walkthroughSteps
        let idx = canvasController.walkthroughIndex
        let current = (idx >= 0 && idx < steps.count) ? steps[idx] : nil

        return AexusFloatingGlassBar(cornerRadius: 22, horizontalPadding: 14, verticalPadding: 8) {
            HStack(spacing: 12) {
                Button {
                    canvasController.stepWalkthrough(delta: -1) { step in
                        if let nid = step.noteId, drawioStore.containsActiveNote(id: nid) {
                            drawioStore.splitStudioNoteId = nid
                        }
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .frame(width: 28, height: 28)
                        .background(AexusTokens.subtleControlFill, in: Circle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 14, showHoverBackground: false))
                .aexusPointingHand()

                VStack(alignment: .center, spacing: 1.5) {
                    Text(L10n.t("拓扑演示 \(min(idx + 1, max(1, steps.count))) / \(max(1, steps.count))", "Walkthrough \(min(idx + 1, max(1, steps.count))) / \(max(1, steps.count))"))
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(diagramAccentColor)
                    Text(current?.plainTitle ?? L10n.t("节点", "Node"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .lineLimit(1)
                        .frame(maxWidth: 240)
                }

                Button {
                    canvasController.stepWalkthrough(delta: 1) { step in
                        if let nid = step.noteId, drawioStore.containsActiveNote(id: nid) {
                            drawioStore.splitStudioNoteId = nid
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .frame(width: 28, height: 28)
                        .background(AexusTokens.subtleControlFill, in: Circle())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 14, showHoverBackground: false))
                .aexusPointingHand()

                Rectangle()
                    .fill(AexusTokens.hairline)
                    .frame(width: 1, height: 18)

                Button {
                    canvasController.stopWalkthrough()
                } label: {
                    Text(L10n.t("结束", "Done"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AexusTokens.subtleControlFill, in: Capsule())
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 12, showHoverBackground: false))
                .aexusPointingHand()
            }
        }
    }

    // MARK: - Rename Page Sheet & Note Picker Sheet

    private var renamePageSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("重命名画布页面", "Rename Canvas Page"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AexusTokens.primaryInk)

            TextField(L10n.t("页面名称", "Page name"), text: $pageRenameDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    canvasController.renamePage(id: canvasController.currentPageId, newName: pageRenameDraft)
                    isRenamingPageSheetPresented = false
                }

            HStack(spacing: 8) {
                Spacer()
                Button {
                    isRenamingPageSheetPresented = false
                } label: {
                    Text(L10n.t("取消", "Cancel"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(AexusTokens.subtleControlFill))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: true))
                .aexusPointingHand()
                .keyboardShortcut(.cancelAction)

                Button {
                    canvasController.renamePage(id: canvasController.currentPageId, newName: pageRenameDraft)
                    isRenamingPageSheetPresented = false
                } label: {
                    Text(L10n.t("保存", "Save"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(diagramAccentColor))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: false))
                .aexusPointingHand()
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private var existingNotePickerSheet: some View {
        let targetId = drawioStore.pendingCellIdForBinding ?? canvasController.selectedCellId
        let currentBoundId: UUID? = {
            if targetId == canvasController.selectedCellId {
                return canvasController.selectedNoteId
            }
            return drawioStore.activeDiagramBindings.first(where: { $0.cellId == targetId })?.noteId
        }()
        return NodeFlowNotePickerView(
            appState: appState,
            drawioStore: drawioStore,
            targetCellId: targetId,
            shapeLabel: drawioStore.pendingCellTitleForBinding.isEmpty
                ? canvasController.selectedCellTitle
                : drawioStore.pendingCellTitleForBinding,
            currentBoundNoteId: currentBoundId,
            accentColor: diagramAccentColor,
            isSheetStyle: true,
            onDismiss: {
                drawioStore.isNotePickerPresented = false
            }
        )
    }

    // MARK: - Drag-and-Drop Handler

    private func handleDropProviders(_ providers: [NSItemProvider], at location: CGPoint) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else {
            return false
        }
        _ = provider.loadObject(ofClass: NSString.self) { item, _ in
            guard let raw = item as? String else { return }
            Task { @MainActor in
                _ = drawioStore.handleCanvasDropToken(raw, at: location)
            }
        }
        return true
    }
}

// MARK: - Crisp Top-Bar Icon Button

struct TopBarIconButton: View {
    let systemImage: String
    var isActive: Bool = false
    var activeTint: Color = .accentColor
    let tooltip: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? activeTint : AexusTokens.secondaryInk)
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 7, showHoverBackground: false))
        .aexusInteractiveHover(cornerRadius: 7, isSelected: isActive, accentColor: activeTint)
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

// MARK: - Scientific & System Architecture Template Gallery Sheet

public struct DrawioTemplateGallerySheet: View {
    public let accentColor: Color
    public let onSelectTemplate: (DrawioBuiltInTemplate, Bool) -> Void
    public let onCancel: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var autoCreateModuleNotes: Bool = true
    @State private var hoveredTemplate: DrawioBuiltInTemplate? = nil

    public init(
        accentColor: Color,
        onSelectTemplate: @escaping (DrawioBuiltInTemplate, Bool) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.accentColor = accentColor
        self.onSelectTemplate = onSelectTemplate
        self.onCancel = onCancel
    }

    private let columns = [
        GridItem(.flexible(minimum: 290), spacing: 12),
        GridItem(.flexible(minimum: 290), spacing: 12)
    ]

    private func localizedTitle(for tpl: DrawioBuiltInTemplate) -> String {
        switch tpl {
        case .blankCanvas: return L10n.t("空白节点流图", "Blank Node Flow")
        case .scientificPipeline: return L10n.t("科研方法流水线 (MathJax)", "Scientific Paper Pipeline (MathJax)")
        case .multiAgentDAG: return L10n.t("多智能体编排 DAG", "Multi-Agent Orchestrator DAG")
        case .layeredSystemArchitecture: return L10n.t("分层系统架构图", "Layered System Architecture")
        case .researchPaperMethodology: return L10n.t("研究方法与消融实验", "Research Methodology & Ablation")
        case .swimlaneProtocol: return L10n.t("跨模块泳道协议流", "Cross-Module Swimlane Flow")
        }
    }

    private func localizedSubtitle(for tpl: DrawioBuiltInTemplate) -> String {
        switch tpl {
        case .blankCanvas: return L10n.t("纯净点阵节点流图画布，任意形状均可绑定笔记", "Clean infinite Node Flow canvas with universal shape-to-note binding")
        case .scientificPipeline: return L10n.t("包含 LaTeX 公式与阶段模块的论文级流程图", "Publication-ready figure with LaTeX equations & stage modules")
        case .multiAgentDAG: return L10n.t("规划器 → 并行工作流 → 验证器闭环 DAG", "Planner → Parallel Workers → Verifier closed-loop DAG")
        case .layeredSystemArchitecture: return L10n.t("展现层、核心引擎与存储层清晰分层", "Presentation, Core Engine, and Storage layers")
        case .researchPaperMethodology: return L10n.t("问题定义、核心方法创新与评估指标矩阵", "Problem formulation, core methodology, and evaluation matrix")
        case .swimlaneProtocol: return L10n.t("多角色泳道与清晰的正交消息路由", "Multi-actor swimlanes with orthogonal message routing")
        }
    }

    public var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("新建节点流图模板", "New Node Flow from Template"))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(AexusTokens.primaryInk)
                    Text(L10n.t("精选系统分层、多智能体流水线与学术方法图模板，开箱即享纯净点阵画布。", "Curated system architecture, multi-agent DAG, and research methodology templates."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(AexusTokens.secondaryInk)
                }
                Spacer()
                Button {
                    onCancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
            }

            Toggle(L10n.t("同时为模板中的核心模块生成关联笔记", "Auto-create bound notes for template modules"), isOn: $autoCreateModuleNotes)
                .font(.system(size: 12.5, weight: .medium))
                .tint(accentColor)

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(DrawioBuiltInTemplate.allCases) { tpl in
                    let isHovered = hoveredTemplate == tpl
                    let tint = Color(hex: tpl.accentHex)

                    Button {
                        onSelectTemplate(tpl, autoCreateModuleNotes)
                    } label: {
                        HStack(alignment: .top, spacing: 11) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(tint.opacity(isHovered ? 0.20 : 0.12))
                                    .frame(width: 40, height: 40)
                                Image(systemName: tpl.icon)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(tint)
                            }

                            VStack(alignment: .leading, spacing: 3.5) {
                                Text(localizedTitle(for: tpl))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AexusTokens.primaryInk)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(localizedSubtitle(for: tpl))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(AexusTokens.secondaryInk)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill.opacity(0.65))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(isHovered ? tint.opacity(0.48) : AexusTokens.hairline, lineWidth: 0.85)
                        )
                        .animation(AexusMotion.microHover, value: isHovered)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 12, showHoverBackground: false))
                    .onHover { hoveredTemplate = $0 ? tpl : (hoveredTemplate == tpl ? nil : hoveredTemplate) }
                    .aexusPointingHand()
                }
            }

            HStack {
                Spacer()
                Button(action: onCancel) {
                    Text(L10n.t("取消", "Cancel"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6.5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AexusTokens.subtleControlFill))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8, showHoverBackground: true))
                .aexusPointingHand()
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 700)
    }
}

// MARK: - Inline Live Synced Node Flow Card (Embedded Inside Any Aexus Note)

public struct InlineDrawioDiagramBlockView: View {
    @ObservedObject public var drawioStore: DrawioStudioStore
    public let diagramId: UUID
    public let caption: String?
    public let onOpenInStudio: (UUID) -> Void
    public let onDeleteBlock: (() -> Void)?
    public let onUpdateBlock: ((UUID, String?) -> Void)?

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isCardHovered: Bool = false
    @State private var isDiagramPickerPresented: Bool = false

    public init(
        drawioStore: DrawioStudioStore,
        diagramId: UUID,
        caption: String?,
        onOpenInStudio: @escaping (UUID) -> Void,
        onDeleteBlock: (() -> Void)? = nil,
        onUpdateBlock: ((UUID, String?) -> Void)? = nil
    ) {
        self.drawioStore = drawioStore
        self.diagramId = diagramId
        self.caption = caption
        self.onOpenInStudio = onOpenInStudio
        self.onDeleteBlock = onDeleteBlock
        self.onUpdateBlock = onUpdateBlock
    }

    private var diagram: DrawioDiagram? {
        drawioStore.diagrams.first(where: { $0.id == diagramId })
    }

    private var effectivePreviewSVG: String? {
        guard let resolved = diagram else { return nil }
        if let svg = resolved.svgPreview, !svg.isEmpty {
            return svg
        }
        return DrawioCompilerEngine.generatePreviewSVG(fromXML: resolved.xmlContent)
    }

    public var body: some View {
        let _ = l10n.language
        let resolved = diagram
        let accent = Color(hex: resolved?.accentHex ?? "#F08705")

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: resolved?.icon ?? "flowchart")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(resolved != nil ? accent : AexusTokens.secondaryInk)

                if !drawioStore.diagrams.isEmpty, let onUpdateBlock {
                    Button {
                        isDiagramPickerPresented.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text(resolved?.title ?? (caption ?? L10n.t("节点流图已删除（点击重新选择）", "Node Flow deleted (click to reselect)")))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(resolved != nil ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(AexusTokens.tertiaryInk)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(1)
                    .aexusPointingHand()
                    .popover(isPresented: $isDiagramPickerPresented, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(drawioStore.diagrams) { item in
                                let isCurrent = item.id == diagramId
                                Button {
                                    onUpdateBlock(item.id, item.title)
                                    isDiagramPickerPresented = false
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: item.icon.isEmpty ? "flowchart" : item.icon)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(Color(hex: item.accentHex.isEmpty ? "#0284C7" : item.accentHex))
                                            .frame(width: 16)
                                        Text(item.title.isEmpty ? L10n.t("未命名节点流图", "Untitled Node Flow") : item.title)
                                            .font(.system(size: 12.5, weight: isCurrent ? .semibold : .regular))
                                            .foregroundStyle(AexusTokens.primaryInk)
                                            .lineLimit(1)
                                        Spacer(minLength: 8)
                                        if isCurrent {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundStyle(accent)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5.5)
                                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .aexusInteractiveHover(cornerRadius: 6, isSelected: isCurrent, accentColor: accent)
                                .aexusPointingHand()
                            }
                        }
                        .padding(6)
                        .frame(minWidth: 200, maxWidth: 280)
                    }
                } else {
                    Text(resolved?.title ?? (caption ?? L10n.t("节点流图不可用", "Node Flow unavailable")))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(resolved != nil ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 2)

                if let targetId = resolved?.id {
                    Button {
                        onOpenInStudio(targetId)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(accent)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12, showHoverBackground: false))
                    .aexusInteractiveHover(cornerRadius: 6, accentColor: accent)
                    .help(L10n.t("在节点流图中打开", "Open in Node Flow"))
                    .accessibilityLabel(L10n.t("在节点流图中打开", "Open in Node Flow"))
                }

                if let onDeleteBlock {
                    Button(role: .destructive, action: onDeleteBlock) {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AexusTokens.secondaryInk)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(isCardHovered ? 1.0 : 0.45)
                    .aexusInteractiveHover(cornerRadius: 6, accentColor: .red)
                    .help(L10n.t("从笔记移除此内嵌卡片（不删除原节点流图）", "Remove embedded card from note (keeps Node Flow)"))
                }
            }

            if resolved != nil {
                DrawioSVGThumbnailView(
                    svgMarkup: effectivePreviewSVG,
                    fallbackIcon: resolved?.icon ?? "flowchart",
                    accentColor: accent
                )
                .frame(height: 190)
                .aexusPointingHand()
                .onTapGesture(count: 2) {
                    if let targetId = resolved?.id {
                        onOpenInStudio(targetId)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(AexusTokens.secondaryInk)
                    Text(L10n.t("关联的节点流图已被删除，可点击上方标题切换其他画布或移除此卡片。", "The linked Node Flow was deleted. Choose another canvas above or remove this card."))
                        .font(.system(size: 12))
                        .foregroundStyle(AexusTokens.secondaryInk)
                }
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(AexusTokens.subtleControlFill.opacity(0.5), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(AexusTokens.subtleControlFill.opacity(isCardHovered ? 0.65 : 0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(isCardHovered ? accent.opacity(0.32) : AexusTokens.hairline, lineWidth: 0.85)
        )
        .animation(AexusMotion.microHover, value: isCardHovered)
        .onHover { isCardHovered = $0 }
        .onAppear {
            drawioStore.bootstrapIfNeeded()
            drawioStore.markWorkspaceMounted()
        }
    }
}

// MARK: - Responder Hierarchy Anchor for Split Note Studio (`⌘P` & `⌘F` Routing)

private struct SplitStudioResponderAnchor: NSViewRepresentable {
    let drawioStore: DrawioStudioStore

    func makeNSView(context: Context) -> SplitStudioAnchorNSView {
        let view = SplitStudioAnchorNSView()
        view.onSuperviewChanged = { [weak drawioStore] host in
            drawioStore?.splitStudioHostView = host
        }
        return view
    }

    func updateNSView(_ nsView: SplitStudioAnchorNSView, context: Context) {
        drawioStore.splitStudioHostView = nsView.superview
    }

    static func dismantleNSView(_ nsView: SplitStudioAnchorNSView, coordinator: ()) {
        nsView.onSuperviewChanged?(nil)
        nsView.onSuperviewChanged = nil
    }
}

private final class SplitStudioAnchorNSView: NSView {
    var onSuperviewChanged: ((NSView?) -> Void)?

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        onSuperviewChanged?(superview)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onSuperviewChanged?(window != nil ? superview : nil)
    }
}
