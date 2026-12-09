import SwiftUI
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

/// Primary 3-column Apple Notes workspace shell with Focus Mode (`⌥⌘D`), full native macOS toolbar,
/// Gallery / Attachments / Knowledge Graph modes, right-hand NoteInspectorView, sheets, and toast HUD.
public struct MainWorkspaceView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var noteContextStore: NoteContextStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @ObservedObject private var drawioStore: DrawioStudioStore
    @StateObject private var graphPreviewCommandController = EditorCommandController()
    @State private var activeGraphPreviewNoteId: UUID? = nil
    @State private var hasMeasuredWorkspaceWidth: Bool = false
    @AppStorage("aexus.sidebarPanelWidth.v4") private var persistedSidebarWidth: Double = 286
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isGallerySearchFocused: Bool

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._noteContextStore = ObservedObject(wrappedValue: appState.noteContextStore)
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
    }

    private var workspaceAccentColor: Color { WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme) }
    private var workspaceAccentHex: String { colorScheme == .dark ? "#0A84FF" : "#007AFF" }
    private var toolbarEditorController: EditorCommandController { focusedEditorControllerForScene ?? appState.editorCommandController }
    private var effectiveNoteMode: WorkspaceViewMode { appState.isFocusMode ? .list : sidebarStore.viewMode }
    private var nonDeletedGraphPreviewNote: Note? { activeGraphPreviewNoteId.flatMap { appState.note(for: $0) }.flatMap { $0.isDeleted ? nil : $0 } }

    private var editableTargetNote: Note? {
        switch sidebarStore.centerMode {
        case .topologyStudio: return nonDeletedGraphPreviewNote
        case .noteEditor:
            switch effectiveNoteMode {
            case .list: return appState.activeNote
            case .graph: return nonDeletedGraphPreviewNote
            case .gallery, .attachments: return nil
            }
        case .drawioStudio where appState.drawioStore.isSplitStudioVisible:
            return appState.drawioStore.resolvedEffectiveSplitNoteId.flatMap { appState.drawioStore.activeNote(for: $0) }
        default: return nil
        }
    }

    private var sceneTargetNote: Note? {
        switch sidebarStore.centerMode {
        case .databaseStudio, .blockWorkspace: return nil
        case .drawioStudio, .topologyStudio: return editableTargetNote
        case .noteEditor:
            switch effectiveNoteMode {
            case .list, .gallery: return appState.activeNote
            case .graph: return editableTargetNote
            case .attachments: return nil
            }
        }
    }

    private var scenePrintableNote: Note? {
        guard let note = sceneTargetNote, !note.isDeleted, !appState.isNoteRedactedLocked(note) else { return nil }
        return note
    }

    private var canEditActiveNote: Bool {
        guard let active = editableTargetNote else { return false }
        return !active.isDeleted && !appState.isNoteRedactedLocked(active)
    }

    private var focusedEditorControllerForScene: EditorCommandController? {
        guard canEditActiveNote else { return nil }
        switch sidebarStore.centerMode {
        case .topologyStudio: return activeGraphPreviewNoteId != nil ? graphPreviewCommandController : nil
        case .drawioStudio: return drawioStore.isSplitStudioVisible ? drawioStore.splitEditorCommandController : nil
        case .noteEditor:
            switch effectiveNoteMode {
            case .list: return appState.editorCommandController
            case .graph: return activeGraphPreviewNoteId != nil ? graphPreviewCommandController : nil
            case .gallery, .attachments: return nil
            }
        default: return nil
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            workspaceLayout.toolbar { workspaceToolbar }

            if let toast = appState.toastItem {
                ToastHUDView(toast: toast, accentColor: sidebarStore.accessibleAccentColor)
                    .padding(.bottom, (sidebarStore.centerMode == .drawioStudio || sidebarStore.centerMode == .topologyStudio) ? 68 : 52)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .scale(scale: 0.94)).combined(with: .opacity),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    ))
                    .allowsHitTesting(false).zIndex(45)
            }

            GlobalOmniSearchHostOverlay(appState: appState).zIndex(55)

            if sidebarStore.isShortcutCheatSheetPresented {
                ShortcutCheatSheetHUDView(appState: appState)
                    .transition(.opacity.combined(with: .scale(scale: 0.97))).zIndex(90)
            }
            if sidebarStore.isOnboardingPresented { WelcomeOnboardingOverlayView(appState: appState).zIndex(95) }
        }
        .observeAexusLanguage()
        .animation(AexusMotion.snappySpring, value: appState.toastItem)
        .animation(AexusMotion.panelSpring, value: sidebarStore.isShortcutCheatSheetPresented)
        .preferredColorScheme(appState.preferredColorScheme)
        .tint(appState.accentColor)
        .onChange(of: sidebarStore.searchFocusToken) { _, _ in
            if sidebarStore.viewMode == .gallery && sidebarStore.shouldFocusSearchField {
                isGallerySearchFocused = true; sidebarStore.shouldFocusSearchField = false
            }
        }
        .onChange(of: canEditActiveNote) { _, editable in if !editable { dismissFormattingPopover() } }
        .onChange(of: sidebarStore.centerMode) { _, _ in dismissFormattingPopover() }
        .onChange(of: sidebarStore.viewMode) { _, _ in dismissFormattingPopover() }
        .onChange(of: sidebarStore.selectedNoteId) { _, _ in dismissFormattingPopover() }
        .onChange(of: sidebarStore.activeSidebarTab) { _, _ in dismissFormattingPopover() }
        .alert(L10n.t("存储初始化提示", "Storage Initialization Warning"),
               isPresented: Binding(get: { appState.startupError != nil }, set: { if !$0 { appState.startupError = nil } })) {
            Button(L10n.t("好", "OK"), role: .cancel) { appState.startupError = nil }
        } message: { Text(appState.startupError ?? "") }
        .sheet(isPresented: $appState.isAddLinkSheetPresented) {
            AddLinkSheet(availableNotes: appState.availableNoteSummaries) { inlineLink in
                toolbarEditorController.send(.insertInlineLink(inlineLink)); appState.isAddLinkSheetPresented = false
            }
        }
        .sheet(isPresented: $sidebarStore.isTemplatePickerPresented) {
            TemplatePickerSheet(
                templates: appState.templates,
                onSelectTemplate: { appState.createNoteFromTemplate($0) },
                onCreateCustomTemplate: { appState.createCustomTemplate(arg1: $0, arg2: $1, arg3: $2) },
                onCancel: { sidebarStore.isTemplatePickerPresented = false }
            )
        }
        .sheet(isPresented: $appState.isSmartFolderEditorPresented) {
            SmartFolderEditorSheet(
                existingFolder: appState.editingSmartFolder, allFolders: sidebarStore.snapshot.folders,
                availableTags: appState.availableTagNames, onSave: { appState.saveSmartFolder($0) },
                onCancel: { appState.isSmartFolderEditorPresented = false; appState.editingSmartFolder = nil }
            )
        }
        .sheet(isPresented: $appState.isSetMasterPasswordPresented) {
            SetMasterPasswordSheet(onSave: { try appState.setMasterPassword($0, hint: $1) },
                                   onCancel: { appState.isSetMasterPasswordPresented = false })
        }
        .sheet(isPresented: $appState.isChangeMasterPasswordPresented) {
            ChangeMasterPasswordSheet(onChange: { try appState.changeMasterPassword(old: $0, new: $1, hint: $2) },
                                      onCancel: { appState.isChangeMasterPasswordPresented = false })
        }
        .sheet(item: $appState.passwordPromptRequest) { request in
            PasswordPromptModal(request: request, hint: appState.passwordHint, accentColor: appState.accentColor,
                                onSubmit: { appState.submitPasswordPrompt(password: $0) },
                                onCancel: { appState.passwordPromptRequest = nil })
        }
    }

    private func dismissFormattingPopover() {
        if appState.isFormattingPopoverPresented { appState.isFormattingPopoverPresented = false }
    }

    // MARK: - VS Code-Ergonomics Luminous Paper Workspace

    private var showsNoteEditorToolbarTools: Bool {
        sidebarStore.centerMode == .noteEditor
            && effectiveNoteMode == .list
            && sidebarStore.activeSidebarTab != .trash
            && sidebarStore.selectedDestination != .recentlyDeleted
            && !(sidebarStore.activeSidebarTab == .tagsAndSmart && (appState.activeNote == nil || appState.activeNote?.isDeleted == true))
    }

    private var canShowNoteInspectorToggle: Bool {
        sidebarStore.centerMode == .noteEditor
            && sidebarStore.activeSidebarTab != .trash
            && sidebarStore.selectedDestination != .recentlyDeleted
            && (appState.isFocusMode || (sidebarStore.viewMode != .attachments && sidebarStore.viewMode != .graph))
            && appState.activeNote.map { !$0.isDeleted && appState.isNoteUnlocked($0.id) } == true
    }

    private var isNoteInspectorApplicable: Bool {
        canShowNoteInspectorToggle && appState.isInspectorVisible && appState.activeNote.map { appState.isNoteUnlocked($0.id) } == true
    }

    private func shouldDockInspectorInline(for workspaceWidth: CGFloat) -> Bool {
        if appState.isFocusMode { return workspaceWidth >= 820 }
        let railWidth = ActivityRailView.width(forZoomScale: sidebarStore.uiZoomScale)
        let zoomWidthFactor = max(0.85, min(1.30, 1.0 + (sidebarStore.uiZoomScale - 1.0) * 0.45))
        let sidebarPanelWidth = sidebarStore.isSidebarPanelExpanded ? min(600, max(252, round(CGFloat(persistedSidebarWidth) * zoomWidthFactor))) : 0
        return workspaceWidth >= 1050 && (workspaceWidth - railWidth - sidebarPanelWidth - 283) >= 540
    }

    private func markWorkspaceMeasuredIfNeeded(_ width: CGFloat) {
        if width > 0 && !hasMeasuredWorkspaceWidth {
            DispatchQueue.main.async { hasMeasuredWorkspaceWidth = true }
        }
    }

    private var workspaceLayout: some View {
        GeometryReader { geo in
            let resolvedWidth = geo.size.width > 0 ? geo.size.width : 1380
            let dockInline = shouldDockInspectorInline(for: resolvedWidth)
            let showOverlayDrawer = isNoteInspectorApplicable && !dockInline

            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    if !appState.isFocusMode { SidebarView(appState: appState, availableWorkspaceWidth: resolvedWidth) }

                    mainDetailArea
                        .focusedSceneValue(\.editorCommandController, focusedEditorControllerForScene)
                        .focusedSceneValue(\.focusedSceneNote, scenePrintableNote)
                        .focusedSceneValue(\.isMainWorkspaceScene, true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .workspaceGlobalOverlays(
                            store: appState.workspaceStore, availableNotes: appState.availableNoteTuples,
                            accentColor: workspaceAccentColor, accentHex: workspaceAccentHex,
                            toastBottomPadding: sidebarStore.centerMode == .noteEditor ? 44 : 18
                        )

                    if isNoteInspectorApplicable && dockInline, let active = appState.activeNote {
                        HairlineDivider(axis: .vertical)
                        noteInspectorView(for: active)
                            .frame(minWidth: 250, idealWidth: 275, maxWidth: 320)
                            .background(AppleNotesTheme.sidebarBackground)
                    }
                }

                if showOverlayDrawer, let active = appState.activeNote {
                    Color.black.opacity(colorScheme == .dark ? 0.30 : 0.14).ignoresSafeArea().contentShape(Rectangle())
                        .onHover { _ in }
                        .onTapGesture { withAnimation(AexusMotion.panelSpring) { appState.isInspectorVisible = false } }
                        .zIndex(30)

                    HStack(spacing: 0) {
                        Spacer(minLength: 0); HairlineDivider(axis: .vertical)
                        noteInspectorView(for: active)
                            .frame(width: min(295, max(265, resolvedWidth - 80)))
                            .background(AppleNotesTheme.sidebarBackground)
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 12, x: -3, y: 0)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .onExitCommand { withAnimation(AexusMotion.panelSpring) { appState.isInspectorVisible = false } }
                    .zIndex(31)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(hasMeasuredWorkspaceWidth ? AexusMotion.panelSpring : nil, value: showOverlayDrawer)
            .onAppear { markWorkspaceMeasuredIfNeeded(geo.size.width) }
            .onChange(of: geo.size.width) { _, w in markWorkspaceMeasuredIfNeeded(w) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
    }

    private var mainDetailArea: some View {
        let isPadActive = (sidebarStore.centerMode == .drawioStudio)
        return ZStack {
            if drawioStore.hasMountedWorkspace || isPadActive {
                VisualCanvasStudioView(appState: appState, isWorkspaceActive: isPadActive)
                    .opacity(isPadActive ? 1 : 0).allowsHitTesting(isPadActive).accessibilityHidden(!isPadActive)
            }
            switch sidebarStore.centerMode {
            case .drawioStudio: EmptyView()
            case .topologyStudio:
                NoteTopologyStudioView(appState: appState, graphPreviewCommandController: graphPreviewCommandController,
                                       onGraphPreviewNoteChanged: { activeGraphPreviewNoteId = $0 })
            case .databaseStudio:
                EnhancedDatabaseStudioView(store: appState.workspaceStore, availableNotes: appState.availableNoteTuples,
                                           accentColor: workspaceAccentColor, accentHex: workspaceAccentHex, uiZoomScale: sidebarStore.uiZoomScale)
            case .blockWorkspace:
                BlockWorkspaceStudioHostView(appState: appState)
            case .noteEditor:
                if sidebarStore.activeSidebarTab == .trash {
                    RecentlyDeletedWorkspaceView(appState: appState)
                } else if sidebarStore.activeSidebarTab == .tagsAndSmart, appState.activeNote == nil || appState.activeNote?.isDeleted == true {
                    let hasFilters = !sidebarStore.selectedTags.isEmpty || { if case .smartFolder = sidebarStore.selectedDestination { return true }; return false }()
                    ContentUnavailableView(
                        hasFilters ? L10n.t("没有匹配的笔记", "No Matching Notes") : L10n.t("按标签筛选笔记", "Filter Notes by Tag"),
                        systemImage: "tag",
                        description: Text(hasFilters
                            ? L10n.t("调整标签或智能文件夹的筛选条件。", "Adjust your tag or smart folder filter criteria.")
                            : L10n.t("在左侧选择标签或智能文件夹。", "Select a tag or smart folder on the left."))
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(AppleNotesTheme.notesListBackground)
                } else {
                    nonDrawioDetailArea
                }
            }
        }
    }

    @ViewBuilder
    private var nonDrawioDetailArea: some View {
        switch effectiveNoteMode {
        case .list:
            PreparedNoteBodyHost(appState: appState, noteID: sidebarStore.selectedNoteId) { _, isPreparing in
                if isPreparing { AppleNotesTheme.editorBackground.frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { NoteDetailView(appState: appState) }
            }
        case .gallery:
            VStack(spacing: 0) {
                galleryHeaderBar; HairlineDivider(axis: .horizontal)
                PreparedGalleryNotesFeatureView(appState: appState) { previewNotesById in
                    NotesGalleryView(
                        appState: appState, notes: sidebarStore.snapshot.displayedNotes, previewNotesById: previewNotesById,
                        selectedNoteId: $sidebarStore.selectedNoteId, selectedNoteIds: $sidebarStore.selectedNoteIds,
                        foldersById: sidebarStore.snapshot.foldersById, attachmentStore: appState.attachmentStore,
                        groupByDate: appState.settings.groupByDate, accentColor: sidebarStore.accentColor,
                        onSelectNote: { sidebarStore.selectedNoteId = $0 },
                        onOpenNoteInEditor: { appState.navigateToNote(id: $0) },
                        onOpenInNewWindow: { openWindow(id: "detached-note", value: $0) },
                        onTogglePin: { appState.togglePin(noteId: $0) }, onToggleLock: { appState.toggleLock(noteId: $0) },
                        onDuplicate: { appState.duplicateNote(noteId: $0) }, onDelete: { appState.deleteNote(noteId: $0) },
                        onRestore: { appState.restoreNote(noteId: $0) }
                    )
                }
            }
            .background(AppleNotesTheme.notesListBackground)
        case .attachments:
            AttachmentBrowserView(
                attachments: sidebarStore.snapshot.attachments.visibleAttachments,
                noteSummariesById: appState.persistedReferenceNoteSummariesById, attachmentStore: appState.attachmentStore,
                accentColor: sidebarStore.accentColor, onOpenSource: { appState.openAttachmentSource($0) },
                onQuickLook: { WindowManager.shared.previewFile(at: $0) }, onDeleteAttachment: { appState.deleteAttachment($0) },
                externalCategoryFilter: $sidebarStore.selectedAttachmentKindFilter,
                externalSelection: $sidebarStore.attachmentBrowserSelection, externalQuery: $sidebarStore.attachmentBrowserQuery,
                showsCategoryTabs: sidebarStore.activeSidebarTab != .attachments || !sidebarStore.isSidebarPanelExpanded
            )
        case .graph:
            NoteTopologyStudioView(appState: appState, graphPreviewCommandController: graphPreviewCommandController,
                                   onGraphPreviewNoteChanged: { activeGraphPreviewNoteId = $0 })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func noteInspectorView(for active: Note) -> some View {
        PreparedReadableNotesFeatureView(appState: appState) { readableNotes in
            NoteInspectorView(
                note: active, backlinks: appState.activeBacklinks, outgoingLinks: appState.activeOutgoingLinks,
                allNotes: readableNotes, allFolders: sidebarStore.snapshot.folders, versions: appState.activeVersions,
                drawioBacklinks: appState.activeDrawioBacklinks, crossLinks: appState.activeCrossLinks,
                onSelectNote: { appState.navigateToNote(id: $0) },
                onSelectHeading: { paragraphId in
                    if sidebarStore.viewMode != .list {
                        sidebarStore.viewMode = .list
                        DispatchQueue.main.async { appState.editorCommandController.scrollToParagraphId = paragraphId }
                    } else { appState.editorCommandController.scrollToParagraphId = paragraphId }
                },
                onAddTag: { if !active.isDeleted { appState.addTagToNote(noteId: active.id, rawTag: $0) } },
                onRemoveTag: { if !active.isDeleted { appState.removeTagFromNote(noteId: active.id, tag: $0) } },
                onSaveVersionSnapshot: { if !active.isDeleted { appState.saveManualVersionSnapshot(for: active.id) } },
                onRestoreVersion: { if !active.isDeleted { appState.restoreVersion($0) } },
                onOpenFullGraph: { appState.openNoteTopologyStudio(focusNoteId: active.id) },
                onLocateInDrawio: { b in appState.openDrawioStudio(diagramId: b.diagramId, pageId: b.pageId, cellId: b.cellId, spotlightNoteId: b.noteId) },
                onCompileNoteToDrawio: active.isDeleted ? nil : {
                    _ = appState.drawioStore.compileNoteToDiagram(note: active, direction: .leftToRight, splitHeadingsIntoSubNotes: true, isDark: appState.resolvedIsDarkAppearance)
                },
                onOpenCrossLink: { appState.openCrossLink($0) },
                onConvertToBlockPage: active.isDeleted ? nil : { appState.convertNoteToBlockPage(active) },
                isLockedRedacted: appState.isNoteRedactedLocked(active)
            )
        }
    }

    // MARK: - Gallery Top Bar

    private var galleryHeaderBar: some View {
        let count = sidebarStore.snapshot.displayedNotes.count
        return HStack(spacing: 10) {
            Text(sidebarStore.currentDestinationTitle).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            Text(L10n.t("\(count) 篇笔记", "\(count) \(count == 1 ? "Note" : "Notes")")).font(.system(size: 12)).lineLimit(1).fixedSize().foregroundStyle(AppleNotesTheme.secondaryText)
            Spacer(minLength: 6)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(AppleNotesTheme.secondaryText)
                TextField(L10n.t("搜索画廊", "Search Gallery"), text: $sidebarStore.searchQuery)
                    .textFieldStyle(.plain).font(.system(size: 12.5)).frame(minWidth: 88, idealWidth: 160, maxWidth: 210).focused($isGallerySearchFocused)
                if sidebarStore.isSearchActive {
                    Button { appState.clearSearch() } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .buttonStyle(.plain).workspacePointingHand()
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(AppleNotesTheme.secondarySurface))

            if let selectedId = sidebarStore.selectedNoteId {
                ViewThatFits(in: .horizontal) {
                    galleryEditButton(L10n.t("在编辑器中打开", "Open in Editor"), selectedId: selectedId)
                    galleryEditButton(L10n.t("编辑", "Edit"), selectedId: selectedId)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func galleryEditButton(_ title: String, selectedId: UUID) -> some View {
        Button(title) { sidebarStore.selectedNoteId = selectedId; sidebarStore.viewMode = .list }
            .buttonStyle(.bordered).controlSize(.small).fixedSize().workspacePointingHand()
    }

    // MARK: - Minimalist Native macOS Workspace Toolbar (Zero Native Dropdowns)

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            let sidebarVisible = !appState.isFocusMode && sidebarStore.isSidebarPanelExpanded
            Button { appState.toggleSidebarPanel() } label: {
                ToolbarHoverLabel(isActive: sidebarVisible, isEnabled: true, accentColor: workspaceAccentColor) {
                    Image(systemName: "sidebar.left").font(.system(size: 15.5, weight: sidebarVisible ? .semibold : .regular))
                }
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6)).workspacePointingHand()
            .help(sidebarVisible ? L10n.t("隐藏侧边栏 (⌥⌘S)", "Hide Sidebar (⌥⌘S)") : L10n.t("显示侧边栏 (⌥⌘S)", "Show Sidebar (⌥⌘S)"))

            if sidebarStore.canNavigateBack || sidebarStore.activeDiagramReturnTarget != nil {
                let hasDiagram = sidebarStore.activeDiagramReturnTarget != nil
                Button { appState.navigateBack() } label: {
                    ToolbarHoverLabel(isActive: hasDiagram, isEnabled: sidebarStore.canNavigateBack, accentColor: workspaceAccentColor) {
                        Image(systemName: hasDiagram ? "arrow.uturn.backward" : "chevron.left").font(.system(size: 15.5, weight: hasDiagram ? .semibold : .regular))
                    }
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
                .disabled(!sidebarStore.canNavigateBack).workspacePointingHand(sidebarStore.canNavigateBack)
                .help(sidebarStore.activeDiagramReturnTarget.map {
                    L10n.t("返回节点流图 · \($0.displayLabel) (⌘[)", "Back to Node Flow · \($0.displayLabel) (⌘[)")
                } ?? L10n.t("返回上一篇 (⌘[)", "Back (⌘[)"))
            }
        }

        ToolbarItem(placement: .automatic) {
            if sidebarStore.centerMode != .blockWorkspace || !sidebarStore.isSidebarPanelExpanded {
                Button {
                    if sidebarStore.activeSidebarTab == .explorer, sidebarStore.explorerScope == .tree {
                        _ = appState.createPage(.notes, in: appState.pageTreeCreationDestination)
                    } else { _ = appState.createNewNote() }
                } label: {
                    ToolbarHoverLabel(isActive: false, isEnabled: true, accentColor: workspaceAccentColor) {
                        Image(systemName: "square.and.pencil").font(.system(size: 15.5, weight: .regular))
                    }
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6)).workspacePointingHand()
                .help(L10n.t("新建笔记 (⌘N)", "New Note (⌘N)"))
            }
        }

        ToolbarItem(placement: .principal) { TopToolbarSearchPillView(appState: appState) }

        ToolbarItemGroup(placement: .primaryAction) {
            if showsNoteEditorToolbarTools {
                Button { appState.isFormattingPopoverPresented.toggle() } label: {
                    ToolbarHoverLabel(isActive: canEditActiveNote && appState.isFormattingPopoverPresented,
                                      isEnabled: canEditActiveNote, accentColor: workspaceAccentColor, minWidth: 32) {
                        Text("Aa").font(.system(size: 15.5, weight: .semibold, design: .rounded))
                    }
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
                .disabled(!canEditActiveNote).workspacePointingHand(canEditActiveNote)
                .help(L10n.t("文本样式与颜色 (Aa)", "Typography & Color (Aa)"))
                .popover(isPresented: $appState.isFormattingPopoverPresented, arrowEdge: .bottom) {
                    FormattingPopoverView(controller: toolbarEditorController)
                }

                Button { toolbarEditorController.send(.toggleChecklist) } label: {
                    ToolbarHoverLabel(isActive: false, isEnabled: canEditActiveNote, accentColor: workspaceAccentColor) {
                        Image(systemName: "checklist").font(.system(size: 15.5, weight: .regular))
                    }
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
                .disabled(!canEditActiveNote).workspacePointingHand(canEditActiveNote)
                .help(L10n.t("核对清单 (⇧⌘L)", "Checklist (⇧⌘L)"))

                insertBlockDropdown
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if sidebarStore.centerMode == .drawioStudio || canShowNoteInspectorToggle {
                ToolbarRightPaneToggleButton(
                    centerMode: sidebarStore.centerMode, isNoteInspectorVisible: isNoteInspectorApplicable,
                    drawioStore: drawioStore, accentColor: workspaceAccentColor
                ) { withAnimation(AexusMotion.panelSpring) { appState.toggleInspector() } }
            }
            moreActionsMenu
        }
    }

    private func dropdownRow(
        _ title: String, icon: String, badge: String? = nil, iconColor: Color? = nil,
        isSelected: Bool = false, isDestructive: Bool = false, dismiss: @escaping () -> Void, action: @escaping () -> Void
    ) -> some View {
        WorkspaceDropdownRow(
            title: title, systemImage: icon, iconColor: iconColor, trailingBadge: badge,
            isSelected: isSelected, isDestructive: isDestructive, accentColor: workspaceAccentColor
        ) { dismiss(); action() }
    }

    private var insertBlockDropdown: some View {
        let accent = workspaceAccentColor
        return WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 288, maxMenuWidth: 340, maxMenuHeight: 540, resignFirstResponderOnOpen: false) { isOpen in
            ToolbarHoverLabel(isActive: false, isEnabled: canEditActiveNote, accentColor: accent, forceHover: isOpen, cornerRadius: 6) {
                Image(systemName: "plus").font(.system(size: 15.5, weight: .medium))
            }
        } content: { dismiss in
            WorkspaceDropdownSectionHeader(L10n.t("内容与媒体", "Content & Media"))
            dropdownRow(L10n.t("表格", "Table"), icon: "tablecells", badge: "⌥⌘T", dismiss: dismiss) { toolbarEditorController.send(.insertTable) }
            dropdownRow(L10n.t("添加附件…", "Attach File…"), icon: "paperclip", dismiss: dismiss) { toolbarEditorController.send(.insertAttachment) }
            dropdownRow(L10n.t("添加链接…", "Add Link…"), icon: "link", badge: "⌥⌘K", dismiss: dismiss) { appState.isAddLinkSheetPresented = true }
            dropdownRow(L10n.t("手绘草图", "Sketch"), icon: "scribble.variable", dismiss: dismiss) { toolbarEditorController.send(.insertSketch) }
            dropdownRow(L10n.t("语音录制", "Audio Recording"), icon: "waveform", dismiss: dismiss) { toolbarEditorController.send(.insertAudio) }
            dropdownRow(L10n.t("LaTeX 公式", "LaTeX Equation"), icon: "function", dismiss: dismiss) { toolbarEditorController.send(.insertLaTeX(nil)) }
            dropdownRow(L10n.t("分隔线", "Divider"), icon: "minus", dismiss: dismiss) { toolbarEditorController.send(.insertDivider) }

            WorkspaceDropdownDivider(); WorkspaceDropdownSectionHeader(L10n.t("任务与数据库", "Tasks & Databases"))
            dropdownRow(L10n.t("待办事项", "Checklist"), icon: "checklist", badge: "⇧⌘L", iconColor: accent, dismiss: dismiss) { toolbarEditorController.send(.toggleChecklist) }
            dropdownRow(L10n.t("嵌入列表数据库", "Inline List Database"), icon: "list.bullet", badge: "/list", dismiss: dismiss) { toolbarEditorController.send(.insertDatabase(.list)) }
            dropdownRow(L10n.t("嵌入看板视图", "Inline Board View"), icon: "rectangle.split.3x1", badge: "/board", dismiss: dismiss) { toolbarEditorController.send(.insertDatabase(.board)) }
            dropdownRow(L10n.t("嵌入数据表", "Inline Table Database"), icon: "tablecells", badge: "/database", dismiss: dismiss) { toolbarEditorController.send(.insertDatabase(.table)) }

            WorkspaceDropdownDivider(); WorkspaceDropdownSectionHeader(L10n.t("Pad 与跨空间联动", "Pad & Studios"))
            dropdownRow(L10n.t("嵌入节点流图", "Embed Node Flow"), icon: "square.on.circle", badge: "/pad", dismiss: dismiss) { toolbarEditorController.send(.insertDrawioDiagram(nil)) }
            dropdownRow(L10n.t("转为块页面…", "Convert to Block Page…"), icon: "square.grid.2x2", dismiss: dismiss) {
                if let active = editableTargetNote { appState.convertNoteToBlockPage(active) } else { appState.openBlockWorkspace() }
            }
            dropdownRow(L10n.t("编译为节点流图…", "Compile to Node Flow…"), icon: "flowchart", dismiss: dismiss) {
                if let active = editableTargetNote {
                    _ = appState.drawioStore.compileNoteToDiagram(note: active, direction: .leftToRight, splitHeadingsIntoSubNotes: true, isDark: appState.resolvedIsDarkAppearance)
                } else { appState.openDrawioStudio() }
            }
        }
        .disabled(!canEditActiveNote)
        .help(L10n.t("插入待办、数据库、表格、附件、链接、手绘、语音、公式或节点流图", "Insert checklist, database, table, attachment, link, sketch, audio, math, or Node Flow"))
    }

    private static func exportFormatIcon(for format: NoteExportFormat) -> String {
        switch format {
        case .markdown: return "doc.plaintext"
        case .html: return "globe"
        case .pdf: return "doc.richtext"
        case .rtf: return "text.alignleft"
        case .plainText: return "doc.text"
        }
    }

    private var moreActionsMenu: some View {
        let isGallery = sidebarStore.centerMode == .noteEditor && !appState.isFocusMode && sidebarStore.viewMode == .gallery
        let usesListOrGallery = sidebarStore.centerMode == .noteEditor && (effectiveNoteMode == .list || effectiveNoteMode == .gallery)

        return WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 288, maxMenuWidth: 340, maxMenuHeight: 560, resignFirstResponderOnOpen: true) { isOpen in
            ToolbarHoverLabel(isActive: false, isEnabled: true, accentColor: workspaceAccentColor, minWidth: 32, forceHover: isOpen, cornerRadius: 6) {
                Image(systemName: "ellipsis.circle").font(.system(size: 16.5, weight: .regular))
            }
        } content: { dismiss in
            WorkspaceDropdownSectionHeader(L10n.t("工作区", "Workspace"))
            dropdownRow(L10n.t("从模板新建笔记…", "New Note from Template…"), icon: "doc.badge.plus", dismiss: dismiss) {
                sidebarStore.isTemplatePickerPresented = true
            }
            dropdownRow(
                isGallery ? L10n.t("切换到编辑器视图", "Switch to Editor View") : L10n.t("切换到画廊视图", "Switch to Gallery View"),
                icon: isGallery ? "doc.text" : "square.grid.2x2", badge: isGallery ? "⌘1" : "⌘2", dismiss: dismiss
            ) {
                appState.isFocusMode = false; sidebarStore.centerMode = .noteEditor; sidebarStore.viewMode = isGallery ? .list : .gallery
                if [.drawio, .workspace, .graph].contains(sidebarStore.activeSidebarTab) { sidebarStore.activeSidebarTab = .explorer }
            }
            dropdownRow(
                appState.isFocusMode ? L10n.t("退出专注模式", "Exit Focus Mode") : L10n.t("进入专注模式", "Enter Focus Mode"),
                icon: appState.isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                badge: "⌥⌘D", isSelected: appState.isFocusMode, dismiss: dismiss
            ) { appState.toggleFocusMode() }

            WorkspaceDropdownDivider(); WorkspaceDropdownSectionHeader(L10n.t("搜索与指南", "Search & Guide"))
            dropdownRow(L10n.t("全局搜索…", "Global Search…"), icon: "magnifyingglass", badge: "⌘K", dismiss: dismiss) { appState.presentGlobalSearch() }
            dropdownRow(L10n.t("快捷键指南…", "Keyboard Shortcuts…"), icon: "keyboard", badge: "⌘/", dismiss: dismiss) { appState.toggleShortcutCheatSheet() }
            dropdownRow(L10n.t("欢迎与功能导览…", "Welcome & Tour…"), icon: "sparkles", dismiss: dismiss) { appState.presentOnboarding() }

            if let active = sceneTargetNote {
                WorkspaceDropdownDivider(); WorkspaceDropdownSectionHeader(L10n.t("安全与锁定", "Security & Lock"))
                if active.isLocked {
                    if appState.isNoteUnlocked(active.id) {
                        dropdownRow(L10n.t("锁定全部加密笔记", "Lock All Notes"), icon: "lock.fill", badge: "⌘L", dismiss: dismiss) { appState.lockAllNotes() }
                    }
                    dropdownRow(L10n.t("移除锁定…", "Remove Lock…"), icon: "lock.open", dismiss: dismiss) { appState.requestRemoveLock(noteId: active.id) }
                } else {
                    dropdownRow(L10n.t("锁定笔记", "Lock Note"), icon: "lock.fill", dismiss: dismiss) { appState.requestLockNote(noteId: active.id) }
                }
                dropdownRow(appState.hasMasterPassword ? L10n.t("更改主密码…", "Change Password…") : L10n.t("设置主密码…", "Set Password…"), icon: "key", dismiss: dismiss) {
                    if appState.hasMasterPassword { appState.isChangeMasterPasswordPresented = true } else { appState.isSetMasterPasswordPresented = true }
                }

                let canExportOrPrint = (scenePrintableNote != nil)
                WorkspaceDropdownDivider(); WorkspaceDropdownSectionHeader(L10n.t("分享与操作", "Share & Actions"))
                if canExportOrPrint {
                    dropdownRow(L10n.t("复制为 Markdown", "Copy as Markdown"), icon: "doc.on.clipboard", dismiss: dismiss) { appState.copyNoteAsMarkdown(active) }
                }
                dropdownRow(L10n.t("复制深层链接", "Copy Deep Link"), icon: "link", dismiss: dismiss) { appState.copyDeepLink(for: active.id) }
                dropdownRow(L10n.t("在新窗口中打开", "Open in New Window"), icon: "macwindow.badge.plus", dismiss: dismiss) { openWindow(id: "detached-note", value: active.id) }
                if canExportOrPrint {
                    dropdownRow(L10n.t("打印 / 存储为 PDF…", "Print / Save as PDF…"), icon: "printer", badge: "⌘P", dismiss: dismiss) { appState.printActiveNote(explicitNote: active) }

                    WorkspaceDropdownDivider(); WorkspaceDropdownSectionHeader(L10n.t("导出笔记", "Export Note"))
                    ForEach(NoteExportFormat.allCases) { format in
                        dropdownRow(format.displayName, icon: Self.exportFormatIcon(for: format), badge: ".\(format.fileExtension)", dismiss: dismiss) {
                            appState.exportNote(active, format: format)
                        }
                    }
                }

                WorkspaceDropdownDivider()
                dropdownRow(active.isDeleted ? L10n.t("永久删除", "Delete Permanently") : L10n.t("删除笔记", "Move to Trash"),
                            icon: "trash", badge: "⌘⌫", isDestructive: true, dismiss: dismiss) {
                    if (sidebarStore.activeSidebarTab == .explorer || sidebarStore.activeSidebarTab == .workspace),
                       sidebarStore.explorerScope == .tree,
                       sidebarStore.canHandlePageLibraryCommandDelete?() == true {
                        appState.handleCommandDelete()
                    } else if usesListOrGallery {
                        appState.deleteSelectedNotes()
                        appState.retainSidebarFocusAfterAction()
                    } else {
                        appState.deleteNote(noteId: active.id)
                        appState.retainSidebarFocusAfterAction()
                    }
                }
            }
        }
        .help(L10n.t("更多操作（模板、画廊、专注模式、锁定、导出、删除）", "More Actions (Templates, Gallery, Focus, Lock, Export, Delete)"))
    }
}

private struct ToolbarRightPaneToggleButton: View {
    let centerMode: WorkspaceCenterMode; let isNoteInspectorVisible: Bool
    @ObservedObject var drawioStore: DrawioStudioStore
    let accentColor: Color; let action: () -> Void

    private var isActive: Bool {
        switch centerMode {
        case .noteEditor: return isNoteInspectorVisible
        case .drawioStudio: return drawioStore.isSplitStudioVisible
        default: return false
        }
    }

    var body: some View {
        Button(action: action) {
            ToolbarHoverLabel(isActive: isActive, isEnabled: true, accentColor: accentColor) {
                Image(systemName: "sidebar.trailing").font(.system(size: 15.5, weight: isActive ? .semibold : .regular))
            }
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6)).workspacePointingHand()
        .help(L10n.t("切换右侧检查器 (⌥⌘I)", "Toggle Inspector (⌥⌘I)"))
    }
}

private struct ToolbarHoverLabel<Content: View>: View {
    let isActive: Bool; let isEnabled: Bool; let accentColor: Color
    var minWidth: CGFloat = 30; var forceHover: Bool = false; var cornerRadius: CGFloat = 6.5
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        content()
            .foregroundStyle(isActive ? accentColor : .primary)
            .opacity(isEnabled ? 1.0 : 0.36)
            .frame(minWidth: minWidth, minHeight: 28)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(
                isEnabled ? (isActive ? accentColor.opacity(0.14) : ((isHovered || forceHover) ? WorkspaceDesignTokens.hoverFill(colorScheme) : .clear)) : .clear
            ))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { hovering in withAnimation(AexusMotion.microHover) { isHovered = hovering } }
    }
}

private struct PasswordPromptModal: View {
    let request: PasswordPromptRequest; let hint: String?; let accentColor: Color
    let onSubmit: (String) -> Bool; let onCancel: () -> Void
    @State private var password = ""; @State private var showError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill").font(.system(size: 24)).foregroundStyle(accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.title).font(.headline)
                    Text(request.subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            SecureField(L10n.t("主密码", "Master Password"), text: $password).textFieldStyle(.roundedBorder).onSubmit { attemptSubmit() }
            if let hint, !hint.isEmpty { Text(L10n.t("密码提示：\(hint)", "Hint: \(hint)")).font(.caption).foregroundStyle(.secondary) }
            if showError { Text(L10n.t("主密码错误，请重试。", "Incorrect master password. Please try again.")).font(.caption).foregroundStyle(.red) }
            HStack {
                Button(L10n.t("取消", "Cancel"), action: onCancel)
                    .buttonStyle(AexusTactileButtonStyle(cornerRadius: 8)).aexusPointingHand().keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.t("继续", "Continue")) { attemptSubmit() }
                    .buttonStyle(.borderedProminent).tint(accentColor).disabled(password.isEmpty)
                    .aexusPointingHand(!password.isEmpty).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 360)
    }

    private func attemptSubmit() {
        showError = !onSubmit(password)
        if showError { password = "" }
    }
}

private struct ToastHUDView: View {
    let toast: ToastItem; let accentColor: Color
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(toast.isError ? Color.red : accentColor)
            Text(toast.message).font(.system(size: 12.5, weight: .medium)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(AexusTokens.glassBorder, lineWidth: 0.75))
        .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
    }
}
