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
    @ObservedObject private var l10n = AexusLocalization.shared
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

    private var graphSession: KnowledgeGraphSession {
        appState.knowledgeGraphSession
    }

    private var workspaceAccentColor: Color {
        WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
    }

    private var workspaceAccentHex: String {
        colorScheme == .dark ? "#0A84FF" : "#007AFF"
    }

    private var toolbarEditorController: EditorCommandController {
        focusedEditorControllerForScene ?? appState.editorCommandController
    }

    private var editableTargetNote: Note? {
        if sidebarStore.centerMode == .topologyStudio {
            return activeGraphPreviewNoteId
                .flatMap { appState.note(for: $0) }
                .flatMap { $0.isDeleted ? nil : $0 }
        }
        if sidebarStore.centerMode == .noteEditor {
            let effectiveMode: WorkspaceViewMode = appState.isFocusMode ? .list : sidebarStore.viewMode
            switch effectiveMode {
            case .list:
                return appState.activeNote
            case .graph:
                return activeGraphPreviewNoteId
                    .flatMap { appState.note(for: $0) }
                    .flatMap { $0.isDeleted ? nil : $0 }
            case .gallery, .attachments:
                return nil
            }
        }
        if sidebarStore.centerMode == .drawioStudio && appState.drawioStore.isSplitStudioVisible {
            return appState.drawioStore.resolvedEffectiveSplitNoteId
                .flatMap { appState.drawioStore.activeNote(for: $0) }
        }
        return nil
    }

    private var scenePrintableNote: Note? {
        let candidate: Note?
        switch sidebarStore.centerMode {
        case .databaseStudio, .studyStudio, .blockWorkspace, .mindmapStudio:
            candidate = nil
        case .drawioStudio, .topologyStudio:
            candidate = editableTargetNote
        case .noteEditor:
            let effectiveMode: WorkspaceViewMode = appState.isFocusMode ? .list : sidebarStore.viewMode
            switch effectiveMode {
            case .list, .gallery:
                candidate = appState.activeNote
            case .graph:
                candidate = editableTargetNote
            case .attachments:
                candidate = nil
            }
        }
        guard let note = candidate, !note.isDeleted, !appState.isNoteRedactedLocked(note) else {
            return nil
        }
        return note
    }

    private var canEditActiveNote: Bool {
        guard let active = editableTargetNote else { return false }
        return !active.isDeleted && !appState.isNoteRedactedLocked(active)
    }

    private var focusedEditorControllerForScene: EditorCommandController? {
        guard let active = editableTargetNote,
              !active.isDeleted,
              !appState.isNoteRedactedLocked(active) else {
            return nil
        }
        if sidebarStore.centerMode == .topologyStudio {
            return activeGraphPreviewNoteId != nil ? graphPreviewCommandController : nil
        }
        if sidebarStore.centerMode == .drawioStudio {
            guard drawioStore.isSplitStudioVisible else { return nil }
            return drawioStore.splitEditorCommandController
        }
        if sidebarStore.centerMode == .noteEditor {
            let effectiveMode: WorkspaceViewMode = appState.isFocusMode ? .list : sidebarStore.viewMode
            switch effectiveMode {
            case .list:
                return appState.editorCommandController
            case .graph:
                return activeGraphPreviewNoteId != nil ? graphPreviewCommandController : nil
            case .gallery, .attachments:
                return nil
            }
        }
        return nil
    }

    public var body: some View {
        let _ = l10n.language

        ZStack(alignment: .bottom) {
            workspaceLayout
                .toolbar {
                    workspaceToolbar
                }

            if let toast = appState.toastItem {
                ToastHUDView(toast: toast, accentColor: sidebarStore.accessibleAccentColor)
                    .padding(.bottom, 52)
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .scale(scale: 0.94)).combined(with: .opacity),
                            removal: .opacity.combined(with: .scale(scale: 0.96))
                        )
                    )
                    .allowsHitTesting(false)
                    .zIndex(45)
            }

            GlobalOmniSearchHostOverlay(appState: appState)
                .zIndex(55)

            if sidebarStore.isShortcutCheatSheetPresented {
                ShortcutCheatSheetHUDView(appState: appState)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    .zIndex(90)
            }

            if sidebarStore.isOnboardingPresented {
                WelcomeOnboardingOverlayView(appState: appState)
                    .zIndex(95)
            }
        }
        .observeAexusLanguage()
        .animation(AexusMotion.snappySpring, value: appState.toastItem)
        .animation(AexusMotion.panelSpring, value: sidebarStore.isShortcutCheatSheetPresented)
        .preferredColorScheme(appState.preferredColorScheme)
        .tint(appState.accentColor)
        .onChange(of: sidebarStore.searchFocusToken) { _, _ in
            if sidebarStore.viewMode == .gallery && sidebarStore.shouldFocusSearchField {
                isGallerySearchFocused = true
                sidebarStore.shouldFocusSearchField = false
            }
        }
        .alert(
            L10n.t("存储初始化提示", "Storage Initialization Warning"),
            isPresented: Binding(
                get: { appState.startupError != nil },
                set: { if !$0 { appState.startupError = nil } }
            )
        ) {
            Button(L10n.t("好", "OK"), role: .cancel) {
                appState.startupError = nil
            }
        } message: {
            Text(appState.startupError ?? "")
        }
        .sheet(isPresented: $appState.isAddLinkSheetPresented) {
            AddLinkSheet(availableNotes: appState.availableNoteSummaries) { inlineLink in
                toolbarEditorController.send(.insertInlineLink(inlineLink))
                appState.isAddLinkSheetPresented = false
            }
        }
        .sheet(isPresented: $sidebarStore.isTemplatePickerPresented) {
            TemplatePickerSheet(
                templates: appState.templates,
                onSelectTemplate: { template in
                    appState.createNoteFromTemplate(template)
                },
                onCreateCustomTemplate: { arg1, arg2, arg3 in
                    appState.createCustomTemplate(arg1: arg1, arg2: arg2, arg3: arg3)
                },
                onCancel: {
                    sidebarStore.isTemplatePickerPresented = false
                }
            )
        }
        .sheet(isPresented: $appState.isSmartFolderEditorPresented) {
            SmartFolderEditorSheet(
                existingFolder: appState.editingSmartFolder,
                allFolders: sidebarStore.snapshot.folders,
                availableTags: appState.availableTagNames,
                onSave: { folder in
                    appState.saveSmartFolder(folder)
                },
                onCancel: {
                    appState.isSmartFolderEditorPresented = false
                    appState.editingSmartFolder = nil
                }
            )
        }
        .sheet(isPresented: $appState.isSetMasterPasswordPresented) {
            SetMasterPasswordSheet(
                onSave: { password, hint in
                    try appState.setMasterPassword(password, hint: hint)
                },
                onCancel: {
                    appState.isSetMasterPasswordPresented = false
                }
            )
        }
        .sheet(isPresented: $appState.isChangeMasterPasswordPresented) {
            ChangeMasterPasswordSheet(
                onChange: { oldPassword, newPassword, hint in
                    try appState.changeMasterPassword(old: oldPassword, new: newPassword, hint: hint)
                },
                onCancel: {
                    appState.isChangeMasterPasswordPresented = false
                }
            )
        }
        .sheet(item: $appState.passwordPromptRequest) { request in
            PasswordPromptModal(
                request: request,
                hint: appState.passwordHint,
                accentColor: appState.accentColor,
                onSubmit: { password in
                    appState.submitPasswordPrompt(password: password)
                },
                onCancel: {
                    appState.passwordPromptRequest = nil
                }
            )
        }
    }

    // MARK: - VS Code-Ergonomics Luminous Paper Workspace

    private var isNoteInspectorApplicable: Bool {
        sidebarStore.centerMode == .noteEditor
            && (appState.isFocusMode || sidebarStore.viewMode != .attachments)
            && appState.isInspectorVisible
            && appState.activeNote.map { appState.isNoteUnlocked($0.id) } == true
    }

    private func shouldDockInspectorInline(for workspaceWidth: CGFloat) -> Bool {
        if appState.isFocusMode {
            return workspaceWidth >= 820
        }
        let railWidth = ActivityRailView.width(forZoomScale: sidebarStore.uiZoomScale)
        let zoomWidthFactor = max(0.85, min(1.30, 1.0 + (sidebarStore.uiZoomScale - 1.0) * 0.45))
        let sidebarPanelWidth = sidebarStore.isSidebarPanelExpanded
            ? min(600, max(252, round(CGFloat(persistedSidebarWidth) * zoomWidthFactor)))
            : 0
        let estimatedCenterIfDocked = workspaceWidth - railWidth - sidebarPanelWidth - 280 - 3
        return workspaceWidth >= 1050 && estimatedCenterIfDocked >= 540
    }

    private var workspaceLayout: some View {
        GeometryReader { geo in
            let resolvedWidth = geo.size.width > 0 ? geo.size.width : 1380
            let dockInline = shouldDockInspectorInline(for: resolvedWidth)
            let showOverlayDrawer = isNoteInspectorApplicable && !dockInline

            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    if !appState.isFocusMode {
                        SidebarView(appState: appState, graphSession: graphSession, availableWorkspaceWidth: resolvedWidth)
                    }

                    mainDetailArea
                        .focusedSceneValue(\.editorCommandController, focusedEditorControllerForScene)
                        .focusedSceneValue(\.focusedSceneNote, scenePrintableNote)
                        .focusedSceneValue(\.isMainWorkspaceScene, true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .workspaceGlobalOverlays(
                            store: appState.workspaceStore,
                            availableNotes: appState.availableNoteTuples,
                            accentColor: workspaceAccentColor,
                            accentHex: workspaceAccentHex,
                            toastBottomPadding: sidebarStore.centerMode == .noteEditor ? 44 : 18
                        )

                    if isNoteInspectorApplicable && dockInline {
                        optionalInspectorColumn
                    }
                }

                if showOverlayDrawer, let active = appState.activeNote {
                    Color.black.opacity(colorScheme == .dark ? 0.30 : 0.14)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onHover { _ in }
                        .onTapGesture {
                            withAnimation(AexusMotion.panelSpring) {
                                appState.isInspectorVisible = false
                            }
                        }
                        .zIndex(30)

                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        HairlineDivider(axis: .vertical)
                        noteInspectorView(for: active)
                            .frame(width: min(295, max(265, resolvedWidth - 80)))
                            .background(AppleNotesTheme.sidebarBackground)
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 12, x: -3, y: 0)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .onExitCommand {
                        withAnimation(AexusMotion.panelSpring) {
                            appState.isInspectorVisible = false
                        }
                    }
                    .zIndex(31)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(hasMeasuredWorkspaceWidth ? AexusMotion.panelSpring : nil, value: showOverlayDrawer)
            .onAppear {
                if geo.size.width > 0 && !hasMeasuredWorkspaceWidth {
                    DispatchQueue.main.async {
                        hasMeasuredWorkspaceWidth = true
                    }
                }
            }
            .onChange(of: geo.size.width) { _, nextWidth in
                if nextWidth > 0 && !hasMeasuredWorkspaceWidth {
                    DispatchQueue.main.async {
                        hasMeasuredWorkspaceWidth = true
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
    }

    private var mainDetailArea: some View {
        let isVisualCanvasActive = (sidebarStore.centerMode == .mindmapStudio
            || sidebarStore.centerMode == .drawioStudio
            || sidebarStore.centerMode == .topologyStudio)

        return ZStack {
            if drawioStore.hasMountedWorkspace || isVisualCanvasActive {
                VisualCanvasStudioView(
                    appState: appState,
                    isWorkspaceActive: isVisualCanvasActive,
                    graphSession: graphSession,
                    graphPreviewCommandController: graphPreviewCommandController,
                    onGraphPreviewNoteChanged: { nextId in
                        activeGraphPreviewNoteId = nextId
                    }
                )
                .opacity(isVisualCanvasActive ? 1 : 0)
                .allowsHitTesting(isVisualCanvasActive)
                .accessibilityHidden(!isVisualCanvasActive)
            }

            switch sidebarStore.centerMode {
            case .drawioStudio, .mindmapStudio, .topologyStudio:
                EmptyView()
            case .databaseStudio:
                EnhancedDatabaseStudioView(
                    store: appState.workspaceStore,
                    availableNotes: appState.availableNoteTuples,
                    accentColor: workspaceAccentColor,
                    accentHex: workspaceAccentHex,
                    uiZoomScale: sidebarStore.uiZoomScale
                )
            case .studyStudio:
                StudyStudioHostView(appState: appState)
            case .blockWorkspace:
                BlockWorkspaceStudioHostView(appState: appState)
            case .noteEditor:
                if sidebarStore.activeSidebarTab == .trash {
                    RecentlyDeletedWorkspaceView(appState: appState)
                } else if sidebarStore.activeSidebarTab == .tagsAndSmart,
                          appState.activeNote == nil || appState.activeNote?.isDeleted == true {
                    let hasFilters = !sidebarStore.selectedTags.isEmpty || {
                        if case .smartFolder = sidebarStore.selectedDestination { return true }
                        return false
                    }()
                    ContentUnavailableView(
                        hasFilters ? L10n.t("没有匹配的笔记", "No Matching Notes") : L10n.t("按标签筛选笔记", "Filter Notes by Tag"),
                        systemImage: "tag",
                        description: Text(
                            hasFilters
                                ? L10n.t("调整标签或智能文件夹的筛选条件。", "Adjust your tag or smart folder filter criteria.")
                                : L10n.t("在左侧选择标签或智能文件夹。", "Select a tag or smart folder on the left.")
                        )
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppleNotesTheme.notesListBackground)
                } else {
                    nonDrawioDetailArea
                }
            }
        }
    }

    @ViewBuilder
    private var nonDrawioDetailArea: some View {
        let effectiveMode: WorkspaceViewMode = appState.isFocusMode ? .list : sidebarStore.viewMode
        switch effectiveMode {
        case .list:
            PreparedNoteBodyHost(appState: appState, noteID: sidebarStore.selectedNoteId) { _, isPreparing in
                if isPreparing {
                    AppleNotesTheme.editorBackground
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    NoteDetailView(appState: appState)
                }
            }

            case .gallery:
                VStack(spacing: 0) {
                    galleryHeaderBar
                    HairlineDivider(axis: .horizontal)
                    PreparedGalleryNotesFeatureView(appState: appState) { previewNotesById in
                        NotesGalleryView(
                            appState: appState,
                            notes: sidebarStore.snapshot.displayedNotes,
                            previewNotesById: previewNotesById,
                            selectedNoteId: $sidebarStore.selectedNoteId,
                            selectedNoteIds: $sidebarStore.selectedNoteIds,
                            foldersById: sidebarStore.snapshot.foldersById,
                            attachmentStore: appState.attachmentStore,
                            groupByDate: appState.settings.groupByDate,
                            accentColor: sidebarStore.accentColor,
                            onSelectNote: { id in
                                sidebarStore.selectedNoteId = id
                                sidebarStore.selectedNoteIds = [id]
                            },
                            onOpenNoteInEditor: { id in
                                appState.navigateToNote(id: id)
                            },
                            onOpenInNewWindow: { id in
                                openWindow(id: "detached-note", value: id)
                            },
                            onTogglePin: { id in
                                appState.togglePin(noteId: id)
                            },
                            onToggleLock: { id in
                                appState.toggleLock(noteId: id)
                            },
                            onDuplicate: { id in
                                appState.duplicateNote(noteId: id)
                            },
                            onDelete: { id in
                                appState.deleteNote(noteId: id)
                            },
                            onRestore: { id in
                                appState.restoreNote(noteId: id)
                            }
                        )
                    }
                }
                .background(AppleNotesTheme.notesListBackground)

            case .attachments:
                AttachmentBrowserView(
                    attachments: sidebarStore.snapshot.attachments.visibleAttachments,
                    noteSummariesById: appState.persistedReferenceNoteSummariesById,
                    attachmentStore: appState.attachmentStore,
                    accentColor: sidebarStore.accentColor,
                    onOpenSource: { attachment in
                        appState.openAttachmentSource(attachment)
                    },
                    onQuickLook: { url in
                        WindowManager.shared.previewFile(at: url)
                    },
                    onDeleteAttachment: { attachment in
                        appState.deleteAttachment(attachment)
                    },
                    externalCategoryFilter: $sidebarStore.selectedAttachmentKindFilter,
                    externalSelection: $sidebarStore.attachmentBrowserSelection,
                    externalQuery: $sidebarStore.attachmentBrowserQuery,
                    showsCategoryTabs: sidebarStore.activeSidebarTab != .attachments || !sidebarStore.isSidebarPanelExpanded
                )

            case .graph:
                PreparedReadableNotesFeatureView(appState: appState) { readableNotes in
                    KnowledgeGraphView(
                        notes: readableNotes,
                        folders: sidebarStore.snapshot.folders,
                        links: appState.allLinks,
                        selectedNoteId: sidebarStore.selectedNoteId,
                        isMiniMode: false,
                        crossLinks: appState.cachedCrossLinks,
                        externalFolderFilter: $sidebarStore.highlightedGraphFolderId,
                        session: graphSession,
                        crossLinkRepository: appState.crossLinkRepository,
                        onSelectNote: { noteId in
                            appState.navigateToNote(id: noteId)
                        },
                        onConnectNotes: { sourceId, targetId in
                            appState.connectNotes(sourceId: sourceId, targetId: targetId)
                        },
                        onDisconnectNotes: { sourceId, targetId in
                            appState.disconnectNotes(sourceId: sourceId, targetId: targetId)
                        },
                        onCreateNote: { title in
                            appState.createNoteForDiagram(title: title)
                        },
                        onRenameNote: { noteId, newTitle in
                            appState.renameNoteForDiagram(noteId: noteId, newTitle: newTitle)
                        },
                        onDeleteNote: { noteId in
                            appState.deleteNote(noteId: noteId)
                        },
                        onMoveNoteToFolder: { noteId, folderId in
                            appState.moveNote(noteId: noteId, toFolder: folderId)
                        },
                        onOpenCrossLink: { endpoint in
                            appState.openEntityURI(AexusEntityURI(kind: endpoint.kind, entityId: endpoint.entityId, subId: endpoint.subId))
                        },
                        notePreviewBuilder: { noteId, onSwitchPreviewNote, onClosePreview in
                            AnyView(
                                CanvasNotePreviewHostView(
                                    appState: appState,
                                    noteId: noteId,
                                    externalCommandController: graphPreviewCommandController,
                                    onSwitchPreviewNote: { nextId in
                                        activeGraphPreviewNoteId = nextId
                                        onSwitchPreviewNote(nextId)
                                    },
                                    onClosePreview: {
                                        activeGraphPreviewNoteId = nil
                                        onClosePreview()
                                    }
                                )
                                .onAppear { activeGraphPreviewNoteId = noteId }
                                .onDisappear {
                                    if activeGraphPreviewNoteId == noteId {
                                        activeGraphPreviewNoteId = nil
                                    }
                                }
                            )
                        },
                        onDismissNotePreview: {
                            activeGraphPreviewNoteId = nil
                            appState.flushPendingSaves()
                        }
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var optionalInspectorColumn: some View {
        if appState.isInspectorVisible, let active = appState.activeNote, appState.isNoteUnlocked(active.id) {
            HairlineDivider(axis: .vertical)
            noteInspectorView(for: active)
                .frame(minWidth: 250, idealWidth: 275, maxWidth: 320)
                .background(AppleNotesTheme.sidebarBackground)
        }
    }

    private func noteInspectorView(for active: Note) -> some View {
        PreparedReadableNotesFeatureView(appState: appState) { readableNotes in
            NoteInspectorView(
                note: active,
                backlinks: appState.activeBacklinks,
                outgoingLinks: appState.activeOutgoingLinks,
                allNotes: readableNotes,
                allFolders: sidebarStore.snapshot.folders,
                versions: appState.activeVersions,
                drawioBacklinks: appState.activeDrawioBacklinks,
                crossLinks: appState.activeCrossLinks,
                onSelectNote: { targetId in
                    appState.navigateToNote(id: targetId)
                },
                onSelectHeading: { paragraphId in
                    if sidebarStore.viewMode != .list {
                        sidebarStore.viewMode = .list
                        DispatchQueue.main.async {
                            appState.editorCommandController.scrollToParagraphId = paragraphId
                        }
                    } else {
                        appState.editorCommandController.scrollToParagraphId = paragraphId
                    }
                },
                onAddTag: { tag in
                    guard !active.isDeleted else { return }
                    appState.addTagToNote(noteId: active.id, rawTag: tag)
                },
                onRemoveTag: { tag in
                    guard !active.isDeleted else { return }
                    appState.removeTagFromNote(noteId: active.id, tag: tag)
                },
                onSaveVersionSnapshot: {
                    guard !active.isDeleted else { return }
                    appState.saveManualVersionSnapshot(for: active.id)
                },
                onRestoreVersion: { version in
                    guard !active.isDeleted else { return }
                    appState.restoreVersion(version)
                },
                onOpenFullGraph: {
                    appState.openNoteTopologyStudio(focusNoteId: active.id)
                },
                onLocateInDrawio: { backlink in
                    appState.openDrawioStudio(
                        diagramId: backlink.diagramId,
                        pageId: backlink.pageId,
                        cellId: backlink.cellId,
                        spotlightNoteId: backlink.noteId
                    )
                },
                onCompileNoteToDrawio: active.isDeleted ? nil : {
                    _ = appState.drawioStore.compileNoteToDiagram(
                        note: active,
                        direction: .leftToRight,
                        splitHeadingsIntoSubNotes: true,
                        isDark: appState.preferredColorScheme == .dark
                    )
                },
                onOpenCrossLink: { summary in
                    appState.openCrossLink(summary)
                },
                onSendToStudyStudio: active.isDeleted ? nil : {
                    appState.sendNoteToStudyStudio(active)
                },
                onConvertToBlockPage: active.isDeleted ? nil : {
                    appState.convertNoteToBlockPage(active)
                },
                onGenerateMindMap: active.isDeleted ? nil : {
                    appState.generateMindMapFromNote(active)
                }
            )
        }
    }

    // MARK: - Gallery Top Bar

    private var galleryHeaderBar: some View {
        let count = sidebarStore.snapshot.displayedNotes.count
        return HStack(spacing: 10) {
            Text(sidebarStore.currentDestinationTitle)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Text(L10n.t("\(count) 篇笔记", "\(count) \(count == 1 ? "Note" : "Notes")"))
                .font(.system(size: 12))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                TextField(L10n.t("搜索画廊", "Search Gallery"), text: $sidebarStore.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .frame(minWidth: 88, idealWidth: 160, maxWidth: 210)
                    .focused($isGallerySearchFocused)
                if sidebarStore.isSearchActive {
                    Button {
                        appState.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AppleNotesTheme.secondarySurface)
            )

            if let selectedId = sidebarStore.selectedNoteId {
                ViewThatFits(in: .horizontal) {
                    Button(L10n.t("在编辑器中打开", "Open in Editor")) {
                        sidebarStore.selectedNoteId = selectedId
                        sidebarStore.viewMode = .list
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .workspacePointingHand()

                    Button(L10n.t("编辑", "Edit")) {
                        sidebarStore.selectedNoteId = selectedId
                        sidebarStore.viewMode = .list
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .workspacePointingHand()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Minimalist Native macOS Workspace Toolbar (Zero Native Dropdowns)

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
        // Left: Clean Sidebar Toggle + Native Back Button (`⌘[`)
        ToolbarItemGroup(placement: .navigation) {
            Button {
                appState.toggleSidebarPanel()
            } label: {
                ToolbarHoverIconLabel(
                    systemName: "sidebar.left",
                    isActive: sidebarStore.isSidebarPanelExpanded,
                    isEnabled: true,
                    accentColor: workspaceAccentColor
                )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
            .workspacePointingHand()
            .help(
                sidebarStore.isSidebarPanelExpanded
                    ? L10n.t("隐藏侧边栏 (⌥⌘S)", "Hide Sidebar (⌥⌘S)")
                    : L10n.t("显示侧边栏 (⌥⌘S)", "Show Sidebar (⌥⌘S)")
            )

            if sidebarStore.canNavigateBack || sidebarStore.activeDiagramReturnTarget != nil {
                let hasDiagramReturn = sidebarStore.activeDiagramReturnTarget != nil
                Button {
                    appState.navigateBack()
                } label: {
                    ToolbarHoverIconLabel(
                        systemName: hasDiagramReturn ? "arrow.uturn.backward" : "chevron.left",
                        isActive: hasDiagramReturn,
                        isEnabled: sidebarStore.canNavigateBack,
                        accentColor: workspaceAccentColor
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
                .disabled(!sidebarStore.canNavigateBack)
                .workspacePointingHand(sidebarStore.canNavigateBack)
                .help(
                    sidebarStore.activeDiagramReturnTarget.map { target in
                        L10n.t(
                            "返回节点流图 · \(target.displayLabel) (⌘[)",
                            "Back to Node Flow · \(target.displayLabel) (⌘[)"
                        )
                    } ?? L10n.t("返回上一篇 (⌘[)", "Back (⌘[)")
                )
            }
        }

        // Primary Action: New Note
        ToolbarItem(placement: .automatic) {
            if sidebarStore.centerMode != .blockWorkspace || !sidebarStore.isSidebarPanelExpanded {
                Button {
                    if sidebarStore.activeSidebarTab == .explorer, sidebarStore.explorerScope == .tree {
                        _ = appState.createPage(.notes, in: appState.pageTreeCreationDestination)
                    } else {
                        _ = appState.createNewNote()
                    }
                } label: {
                    ToolbarHoverIconLabel(
                        systemName: "square.and.pencil",
                        isActive: false,
                        isEnabled: true,
                        accentColor: workspaceAccentColor
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
                .workspacePointingHand()
                .help(L10n.t("新建笔记 (⌘N)", "New Note (⌘N)"))
            }
        }

        // Global Top Omni-Search Pill (⌘K / ⇧⌘F) — Promoted from Left Sidebar
        ToolbarItem(placement: .principal) {
            TopToolbarSearchPillView(appState: appState)
        }

        // Focused Writing Controls: Aa Formatting, Checklist, and Custom + Insert Popover
        ToolbarItemGroup(placement: .primaryAction) {
            if sidebarStore.centerMode != .blockWorkspace {
                Button {
                    appState.isFormattingPopoverPresented.toggle()
                } label: {
                    ToolbarHoverTextLabel(
                        text: "Aa",
                        isActive: appState.isFormattingPopoverPresented,
                        isEnabled: canEditActiveNote,
                        accentColor: workspaceAccentColor
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
                .disabled(!canEditActiveNote)
                .workspacePointingHand(canEditActiveNote)
                .help(L10n.t("文本样式与颜色 (Aa)", "Typography & Color (Aa)"))
                .popover(isPresented: $appState.isFormattingPopoverPresented, arrowEdge: .bottom) {
                    FormattingPopoverView(controller: toolbarEditorController)
                }

                Button {
                    toolbarEditorController.send(.toggleChecklist)
                } label: {
                    ToolbarHoverIconLabel(
                        systemName: "checklist",
                        isActive: false,
                        isEnabled: canEditActiveNote,
                        accentColor: workspaceAccentColor
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
                .disabled(!canEditActiveNote)
                .workspacePointingHand(canEditActiveNote)
                .help(L10n.t("核对清单 (⇧⌘L)", "Checklist (⇧⌘L)"))

                insertBlockDropdown
            }
        }

        // Right: Inspector Toggle & Custom More Actions Popover
        ToolbarItemGroup(placement: .primaryAction) {
            let canToggleRightPane = (sidebarStore.centerMode == .noteEditor
                || sidebarStore.centerMode == .drawioStudio
                || sidebarStore.centerMode == .mindmapStudio)
            if canToggleRightPane {
                ToolbarRightPaneToggleButton(
                    centerMode: sidebarStore.centerMode,
                    isNoteInspectorVisible: appState.isInspectorVisible,
                    drawioStore: drawioStore,
                    mindMapStore: appState.mindMapStore,
                    accentColor: workspaceAccentColor
                ) {
                    withAnimation(AexusMotion.panelSpring) {
                        appState.toggleInspector()
                    }
                }
            }

            moreActionsMenu
        }
    }

    private var insertBlockDropdown: some View {
        let dropdownAccent = workspaceAccentColor

        return WorkspacePopoverDropdown(
            arrowEdge: .bottom,
            minMenuWidth: 288,
            maxMenuWidth: 340,
            maxMenuHeight: 540,
            resignFirstResponderOnOpen: false
        ) { isOpen in
            ToolbarDropdownIconTrigger(
                systemName: "plus",
                fontSize: 15.5,
                weight: .medium,
                minWidth: 30,
                isOpen: isOpen,
                isEnabled: canEditActiveNote
            )
        } content: { dismiss in
            WorkspaceDropdownSectionHeader(L10n.t("内容与媒体", "Content & Media"))

            WorkspaceDropdownRow(
                title: L10n.t("表格", "Table"),
                systemImage: "tablecells",
                trailingBadge: "⌥⌘T",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertTable)
            }

            WorkspaceDropdownRow(
                title: L10n.t("添加附件…", "Attach File…"),
                systemImage: "paperclip",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertAttachment)
            }

            WorkspaceDropdownRow(
                title: L10n.t("添加链接…", "Add Link…"),
                systemImage: "link",
                trailingBadge: "⌘K",
                accentColor: dropdownAccent
            ) {
                dismiss()
                appState.isAddLinkSheetPresented = true
            }

            WorkspaceDropdownRow(
                title: L10n.t("手绘草图", "Sketch"),
                systemImage: "scribble.variable",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertSketch)
            }

            WorkspaceDropdownRow(
                title: L10n.t("语音录制", "Audio Recording"),
                systemImage: "waveform",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertAudio)
            }

            WorkspaceDropdownRow(
                title: L10n.t("LaTeX 公式", "LaTeX Equation"),
                systemImage: "function",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertLaTeX(nil))
            }

            WorkspaceDropdownRow(
                title: L10n.t("分隔线", "Divider"),
                systemImage: "minus",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDivider)
            }

            WorkspaceDropdownDivider()
            WorkspaceDropdownSectionHeader(L10n.t("任务与数据库", "Tasks & Databases"))

            WorkspaceDropdownRow(
                title: L10n.t("待办事项", "Checklist"),
                systemImage: "checklist",
                iconColor: dropdownAccent,
                trailingBadge: "⇧⌘L",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.toggleChecklist)
            }

            WorkspaceDropdownRow(
                title: L10n.t("嵌入列表数据库", "Inline List Database"),
                systemImage: "list.bullet",
                trailingBadge: "/list",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDatabase(.list))
            }

            WorkspaceDropdownRow(
                title: L10n.t("嵌入看板视图", "Inline Board View"),
                systemImage: "rectangle.split.3x1",
                trailingBadge: "/board",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDatabase(.board))
            }

            WorkspaceDropdownRow(
                title: L10n.t("嵌入数据表", "Inline Table Database"),
                systemImage: "tablecells",
                trailingBadge: "/database",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDatabase(.table))
            }

            WorkspaceDropdownDivider()
            WorkspaceDropdownSectionHeader(L10n.t("Pad 与跨空间联动", "Pad & Studios"))

            WorkspaceDropdownRow(
                title: L10n.t("嵌入节点流图", "Embed Node Flow"),
                systemImage: "square.on.circle",
                trailingBadge: "/drawio",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDrawioDiagram(nil))
            }

            WorkspaceDropdownRow(
                title: L10n.t("生成思维导图…", "Generate Mind Map…"),
                systemImage: "arrow.triangle.branch",
                trailingBadge: "⌘8",
                accentColor: dropdownAccent
            ) {
                dismiss()
                if let active = editableTargetNote {
                    appState.generateMindMapFromNote(active)
                } else {
                    appState.openMindMapStudio()
                }
            }

            WorkspaceDropdownRow(
                title: L10n.t("转为块页面…", "Convert to Block Page…"),
                systemImage: "square.grid.2x2",
                trailingBadge: "⌘7",
                accentColor: dropdownAccent
            ) {
                dismiss()
                if let active = editableTargetNote {
                    appState.convertNoteToBlockPage(active)
                } else {
                    appState.openBlockWorkspace()
                }
            }

            WorkspaceDropdownRow(
                title: L10n.t("发送到超级阅读器…", "Send to Super Reader…"),
                systemImage: "book.pages",
                trailingBadge: "⌘6",
                accentColor: dropdownAccent
            ) {
                dismiss()
                if let active = editableTargetNote {
                    appState.sendNoteToStudyStudio(active)
                } else {
                    appState.openStudyStudio()
                }
            }

            WorkspaceDropdownRow(
                title: L10n.t("编译为节点流图…", "Compile to Node Flow…"),
                systemImage: "flowchart",
                accentColor: dropdownAccent
            ) {
                dismiss()
                if let active = editableTargetNote {
                    _ = appState.drawioStore.compileNoteToDiagram(
                        note: active,
                        direction: .leftToRight,
                        splitHeadingsIntoSubNotes: true,
                        isDark: appState.resolvedIsDarkAppearance
                    )
                } else {
                    appState.openDrawioStudio()
                }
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
        let isGallery = sidebarStore.centerMode == .noteEditor
            && !appState.isFocusMode
            && sidebarStore.viewMode == .gallery
        let targetNoteForMenu: Note? = {
            switch sidebarStore.centerMode {
            case .databaseStudio, .studyStudio, .blockWorkspace, .mindmapStudio:
                return nil
            case .drawioStudio, .topologyStudio:
                return editableTargetNote
            case .noteEditor:
                let effectiveMode: WorkspaceViewMode = appState.isFocusMode ? .list : sidebarStore.viewMode
                switch effectiveMode {
                case .list, .gallery:
                    return appState.activeNote
                case .graph:
                    return editableTargetNote
                case .attachments:
                    return nil
                }
            }
        }()
        let usesListOrGallerySelection = sidebarStore.centerMode == .noteEditor
            && (appState.isFocusMode || sidebarStore.viewMode == .list || sidebarStore.viewMode == .gallery)
        let dropdownAccent = workspaceAccentColor

        return WorkspacePopoverDropdown(
            arrowEdge: .bottom,
            minMenuWidth: 288,
            maxMenuWidth: 340,
            maxMenuHeight: 560,
            resignFirstResponderOnOpen: true
        ) { isOpen in
            ToolbarDropdownIconTrigger(
                systemName: "ellipsis.circle",
                fontSize: 16.5,
                weight: .regular,
                minWidth: 32,
                isOpen: isOpen,
                isEnabled: true
            )
        } content: { dismiss in
            WorkspaceDropdownSectionHeader(L10n.t("工作区", "Workspace"))

            WorkspaceDropdownRow(
                title: L10n.t("从模板新建笔记…", "New Note from Template…"),
                systemImage: "doc.badge.plus",
                accentColor: dropdownAccent
            ) {
                dismiss()
                sidebarStore.isTemplatePickerPresented = true
            }

            WorkspaceDropdownRow(
                title: isGallery
                    ? L10n.t("切换到编辑器视图", "Switch to Editor View")
                    : L10n.t("切换到画廊视图", "Switch to Gallery View"),
                systemImage: isGallery ? "doc.text" : "square.grid.2x2",
                trailingBadge: isGallery ? "⌘1" : "⌘2",
                accentColor: dropdownAccent
            ) {
                dismiss()
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = isGallery ? .list : .gallery
                if sidebarStore.activeSidebarTab == .drawio
                    || sidebarStore.activeSidebarTab == .study
                    || sidebarStore.activeSidebarTab == .workspace
                    || sidebarStore.activeSidebarTab == .mindmap
                    || sidebarStore.activeSidebarTab == .graph {
                    sidebarStore.activeSidebarTab = .explorer
                }
            }

            WorkspaceDropdownRow(
                title: appState.isFocusMode
                    ? L10n.t("退出专注模式", "Exit Focus Mode")
                    : L10n.t("进入专注模式", "Enter Focus Mode"),
                systemImage: appState.isFocusMode
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                trailingBadge: "⌥⌘D",
                isSelected: appState.isFocusMode,
                accentColor: dropdownAccent
            ) {
                dismiss()
                appState.toggleFocusMode()
            }

            WorkspaceDropdownDivider()
            WorkspaceDropdownSectionHeader(L10n.t("搜索与指南", "Search & Guide"))

            WorkspaceDropdownRow(
                title: L10n.t("全局搜索…", "Global Search…"),
                systemImage: "magnifyingglass",
                trailingBadge: "⌘K",
                accentColor: dropdownAccent
            ) {
                dismiss()
                appState.presentGlobalSearch()
            }

            WorkspaceDropdownRow(
                title: L10n.t("快捷键指南…", "Keyboard Shortcuts…"),
                systemImage: "keyboard",
                trailingBadge: "⌘/",
                accentColor: dropdownAccent
            ) {
                dismiss()
                appState.toggleShortcutCheatSheet()
            }

            WorkspaceDropdownRow(
                title: L10n.t("欢迎与功能导览…", "Welcome & Tour…"),
                systemImage: "sparkles",
                accentColor: dropdownAccent
            ) {
                dismiss()
                appState.presentOnboarding()
            }

            if let active = targetNoteForMenu {
                WorkspaceDropdownDivider()
                WorkspaceDropdownSectionHeader(L10n.t("安全与锁定", "Security & Lock"))

                if active.isLocked {
                    if appState.isNoteUnlocked(active.id) {
                        WorkspaceDropdownRow(
                            title: L10n.t("锁定全部加密笔记", "Lock All Notes"),
                            systemImage: "lock.fill",
                            trailingBadge: "⌘L",
                            accentColor: dropdownAccent
                        ) {
                            dismiss()
                            appState.lockAllNotes()
                        }
                    }

                    WorkspaceDropdownRow(
                        title: L10n.t("移除锁定…", "Remove Lock…"),
                        systemImage: "lock.open",
                        accentColor: dropdownAccent
                    ) {
                        dismiss()
                        appState.requestRemoveLock(noteId: active.id)
                    }
                } else {
                    WorkspaceDropdownRow(
                        title: L10n.t("锁定笔记", "Lock Note"),
                        systemImage: "lock.fill",
                        accentColor: dropdownAccent
                    ) {
                        dismiss()
                        appState.requestLockNote(noteId: active.id)
                    }
                }

                WorkspaceDropdownRow(
                    title: appState.hasMasterPassword
                        ? L10n.t("更改主密码…", "Change Password…")
                        : L10n.t("设置主密码…", "Set Password…"),
                    systemImage: "key",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    if appState.hasMasterPassword {
                        appState.isChangeMasterPasswordPresented = true
                    } else {
                        appState.isSetMasterPasswordPresented = true
                    }
                }

                WorkspaceDropdownDivider()
                WorkspaceDropdownSectionHeader(L10n.t("分享与操作", "Share & Actions"))

                WorkspaceDropdownRow(
                    title: L10n.t("复制为 Markdown", "Copy as Markdown"),
                    systemImage: "doc.on.clipboard",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    appState.copyNoteAsMarkdown(active)
                }

                WorkspaceDropdownRow(
                    title: L10n.t("复制深层链接", "Copy Deep Link"),
                    systemImage: "link",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    appState.copyDeepLink(for: active.id)
                }

                WorkspaceDropdownRow(
                    title: L10n.t("在新窗口中打开", "Open in New Window"),
                    systemImage: "macwindow.badge.plus",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    openWindow(id: "detached-note", value: active.id)
                }

                WorkspaceDropdownRow(
                    title: L10n.t("打印 / 存储为 PDF…", "Print / Save as PDF…"),
                    systemImage: "printer",
                    trailingBadge: "⌘P",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    appState.printActiveNote(explicitNote: active)
                }

                WorkspaceDropdownDivider()
                WorkspaceDropdownSectionHeader(L10n.t("导出笔记", "Export Note"))

                ForEach(NoteExportFormat.allCases) { format in
                    WorkspaceDropdownRow(
                        title: format.displayName,
                        systemImage: Self.exportFormatIcon(for: format),
                        trailingBadge: ".\(format.fileExtension)",
                        accentColor: dropdownAccent
                    ) {
                        dismiss()
                        appState.exportNote(active, format: format)
                    }
                }

                WorkspaceDropdownDivider()

                WorkspaceDropdownRow(
                    title: active.isDeleted
                        ? L10n.t("永久删除", "Delete Permanently")
                        : L10n.t("删除笔记", "Move to Trash"),
                    systemImage: "trash",
                    trailingBadge: "⌘⌫",
                    isDestructive: true,
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    if usesListOrGallerySelection {
                        appState.deleteSelectedNotes()
                    } else {
                        appState.deleteNote(noteId: active.id)
                    }
                }
            }
        }
        .help(L10n.t("更多操作（模板、画廊、专注模式、锁定、导出、删除）", "More Actions (Templates, Gallery, Focus, Lock, Export, Delete)"))
    }
}

private struct ToolbarRightPaneToggleButton: View {
    let centerMode: WorkspaceCenterMode
    let isNoteInspectorVisible: Bool
    @ObservedObject var drawioStore: DrawioStudioStore
    @ObservedObject var mindMapStore: MindMapStudioStore
    let accentColor: Color
    let action: () -> Void

    private var isActive: Bool {
        switch centerMode {
        case .noteEditor: return isNoteInspectorVisible
        case .drawioStudio: return drawioStore.isSplitStudioVisible
        case .mindmapStudio: return mindMapStore.isFormatInspectorVisible
        default: return false
        }
    }

    var body: some View {
        Button(action: action) {
            ToolbarHoverIconLabel(
                systemName: "sidebar.trailing",
                isActive: isActive,
                isEnabled: true,
                accentColor: accentColor
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6))
        .workspacePointingHand()
        .help(L10n.t("切换右侧检查器 (⌥⌘I)", "Toggle Inspector (⌥⌘I)"))
    }
}

private struct ToolbarHoverIconLabel: View {
    let systemName: String
    let isActive: Bool
    let isEnabled: Bool
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15.5, weight: isActive ? .semibold : .regular))
            .foregroundStyle(isActive ? accentColor : .primary)
            .opacity(isEnabled ? 1.0 : 0.36)
            .frame(minWidth: 30, minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(
                        isEnabled
                            ? (isActive ? accentColor.opacity(0.14) : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear))
                            : Color.clear
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .onHover { hovering in
                withAnimation(AexusMotion.microHover) {
                    isHovered = hovering
                }
            }
    }
}

private struct ToolbarHoverTextLabel: View {
    let text: String
    let isActive: Bool
    let isEnabled: Bool
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 15.5, weight: .semibold, design: .rounded))
            .foregroundStyle(isActive ? accentColor : .primary)
            .opacity(isEnabled ? 1.0 : 0.36)
            .frame(minWidth: 32, minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(
                        isEnabled
                            ? (isActive ? accentColor.opacity(0.14) : (isHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear))
                            : Color.clear
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .onHover { hovering in
                withAnimation(AexusMotion.microHover) {
                    isHovered = hovering
                }
            }
    }
}

private struct ToolbarDropdownIconTrigger: View {
    let systemName: String
    let fontSize: CGFloat
    let weight: Font.Weight
    let minWidth: CGFloat
    let isOpen: Bool
    let isEnabled: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: fontSize, weight: weight))
            .foregroundStyle(.primary)
            .opacity(isEnabled ? 1.0 : 0.38)
            .frame(minWidth: minWidth, minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isEnabled && (isOpen || isHovered)
                            ? WorkspaceDesignTokens.hoverFill(colorScheme)
                            : Color.clear
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
    }
}

// MARK: - Password Prompt Modal (for Lock / Remove Lock verification)

private struct PasswordPromptModal: View {
    let request: PasswordPromptRequest
    let hint: String?
    let accentColor: Color
    let onSubmit: (String) -> Bool
    let onCancel: () -> Void

    @State private var password: String = ""
    @State private var showError: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.title)
                        .font(.headline)
                    Text(request.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            SecureField(L10n.t("主密码", "Master Password"), text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit { attemptSubmit() }

            if let hint, !hint.isEmpty {
                Text(L10n.t("密码提示：\(hint)", "Hint: \(hint)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if showError {
                Text(L10n.t("主密码错误，请重试。", "Incorrect master password. Please try again."))
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button(L10n.t("取消", "Cancel"), action: onCancel)
                    .buttonStyle(AexusTactileButtonStyle(cornerRadius: 8))
                    .aexusPointingHand()
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.t("继续", "Continue")) {
                    attemptSubmit()
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(password.isEmpty)
                .aexusPointingHand(!password.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func attemptSubmit() {
        showError = !onSubmit(password)
        if showError {
            password = ""
        }
    }
}

// MARK: - Toast HUD Overlay

private struct ToastHUDView: View {
    let toast: ToastItem
    let accentColor: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(toast.isError ? Color.red : accentColor)

            Text(toast.message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(AppleNotesTheme.primaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .stroke(AexusTokens.glassBorder, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
    }
}
