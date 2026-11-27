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
    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var workspaceStore: WorkspaceStore
    @StateObject private var graphPreviewCommandController = EditorCommandController()
    @State private var activeGraphPreviewNoteId: UUID? = nil
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isGallerySearchFocused: Bool

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
        self._workspaceStore = ObservedObject(wrappedValue: appState.workspaceStore)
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
        case .drawioStudio:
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
        ZStack(alignment: .bottom) {
            workspaceLayout
                .toolbar {
                    workspaceToolbar
                }

            if let toast = appState.toastItem {
                ToastHUDView(toast: toast, accentColor: appState.accentColor)
                    .padding(.bottom, 52)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }

            if sidebarStore.isQuickSwitcherPresented {
                QuickSwitcherOverlay(appState: appState) {
                    sidebarStore.isQuickSwitcherPresented = false
                }
                .zIndex(50)
            }
        }
        .preferredColorScheme(appState.preferredColorScheme)
        .tint(appState.accentColor)
        .onChange(of: sidebarStore.searchFocusToken) { _, _ in
            guard !(sidebarStore.activeSidebarTab == .search && sidebarStore.isSidebarPanelExpanded) else { return }
            if sidebarStore.viewMode == .gallery && sidebarStore.shouldFocusSearchField {
                isGallerySearchFocused = true
                sidebarStore.shouldFocusSearchField = false
            }
        }
        .alert(
            "Storage Initialization Warning",
            isPresented: Binding(
                get: { appState.startupError != nil },
                set: { if !$0 { appState.startupError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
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

    private var workspaceLayout: some View {
        HStack(spacing: 0) {
            if !appState.isFocusMode {
                SidebarView(appState: appState)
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

            if sidebarStore.centerMode == .noteEditor
                && (appState.isFocusMode || sidebarStore.viewMode != .attachments) {
                optionalInspectorColumn
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
    }

    private var mainDetailArea: some View {
        ZStack {
            if drawioStore.hasMountedWorkspace || sidebarStore.centerMode == .drawioStudio {
                let isDrawioActive = (sidebarStore.centerMode == .drawioStudio)
                DrawioStudioWorkspaceView(appState: appState, isWorkspaceActive: isDrawioActive)
                    .opacity(isDrawioActive ? 1 : 0)
                    .allowsHitTesting(isDrawioActive)
                    .accessibilityHidden(!isDrawioActive)
            }

            switch sidebarStore.centerMode {
            case .drawioStudio:
                EmptyView()
            case .databaseStudio:
                EnhancedDatabaseStudioView(
                    store: appState.workspaceStore,
                    availableNotes: appState.availableNoteTuples,
                    accentColor: workspaceAccentColor,
                    accentHex: workspaceAccentHex
                )
            case .studyStudio:
                StudyStudioHostView(appState: appState)
            case .blockWorkspace:
                BlockWorkspaceStudioHostView(appState: appState)
            case .mindmapStudio:
                MindMapStudioHostView(appState: appState)
            case .noteEditor:
                nonDrawioDetailArea
            }
        }
    }

    @ViewBuilder
    private var nonDrawioDetailArea: some View {
        let effectiveMode: WorkspaceViewMode = appState.isFocusMode ? .list : sidebarStore.viewMode
        switch effectiveMode {
        case .list:
            NoteDetailView(appState: appState)

            case .gallery:
                VStack(spacing: 0) {
                    galleryHeaderBar
                    HairlineDivider(axis: .horizontal)
                    NotesGalleryView(
                        notes: sidebarStore.snapshot.displayedFullNotes,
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
                .background(AppleNotesTheme.notesListBackground)

            case .attachments:
                AttachmentBrowserView(
                    attachments: sidebarStore.snapshot.attachments.visibleAttachments,
                    notesById: appState.notesById,
                    attachmentStore: appState.attachmentStore,
                    accentColor: sidebarStore.accentColor,
                    onJumpToNote: { noteId in
                        appState.navigateToNote(id: noteId)
                    },
                    onQuickLook: { url in
                        WindowManager.shared.previewFile(at: url)
                    },
                    onDeleteAttachment: { attachment in
                        appState.deleteAttachment(attachment)
                    },
                    externalCategoryFilter: $sidebarStore.selectedAttachmentKindFilter
                )

            case .graph:
                KnowledgeGraphView(
                    notes: appState.readableActiveNotes,
                    folders: sidebarStore.snapshot.folders,
                    links: appState.allLinks,
                    selectedNoteId: sidebarStore.selectedNoteId,
                    isMiniMode: false,
                    styleStore: appState.mapStore,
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
                    onReparentNotes: { plan in
                        let draggedTitle = appState.note(for: plan.draggedId)?.title ?? ""
                        let targetTitle = appState.note(for: plan.targetId)?.title ?? ""
                        let dLabel = draggedTitle.isEmpty ? "Untitled Note" : draggedTitle
                        let tLabel = targetTitle.isEmpty ? "Untitled Note" : targetTitle
                        let message = plan.isReversal
                            ? "Reversed: \(tLabel) → \(dLabel)"
                            : "Connected: \(tLabel) → \(dLabel)"
                        appState.applyDiagramLinkMutations(
                            disconnect: plan.edgesToDisconnect.map { ($0.sourceId, $0.targetId) },
                            connect: plan.edgesToConnect.map { ($0.sourceId, $0.targetId) },
                            toastMessage: message,
                            toastIcon: plan.isReversal ? "arrow.triangle.2.circlepath" : "arrow.triangle.branch"
                        )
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
                    },
                    onImportWorkbook: { workbook in
                        appState.importXmindWorkbook(workbook)
                    }
                )
        }
    }

    @ViewBuilder
    private var optionalInspectorColumn: some View {
        if appState.isInspectorVisible, let active = appState.activeNote, appState.isNoteUnlocked(active.id) {
            HairlineDivider(axis: .vertical)
            NoteInspectorView(
                note: active,
                backlinks: appState.activeBacklinks,
                outgoingLinks: appState.activeOutgoingLinks,
                allNotes: appState.readableActiveNotes,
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
                    appState.isFocusMode = false
                    sidebarStore.viewMode = .graph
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
            .frame(minWidth: 250, idealWidth: 275, maxWidth: 320)
            .background(AppleNotesTheme.sidebarBackground)
        }
    }

    // MARK: - Gallery Top Bar

    private var galleryHeaderBar: some View {
        HStack(spacing: 12) {
            Text(sidebarStore.currentDestinationTitle)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
            Text("\(sidebarStore.snapshot.displayedFullNotes.count) notes")
                .font(.system(size: 12))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                TextField("Search Gallery", text: $sidebarStore.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .frame(minWidth: 120, idealWidth: 180, maxWidth: 210)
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
                Button("Open in Editor") {
                    sidebarStore.selectedNoteId = selectedId
                    sidebarStore.viewMode = .list
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .workspacePointingHand()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Minimalist Native macOS Workspace Toolbar (Zero Native Dropdowns)

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
        // Left: Clean Sidebar Toggle
        ToolbarItem(placement: .navigation) {
            Button {
                appState.toggleSidebarPanel()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 16, weight: .regular))
                    .frame(minWidth: 30, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .workspacePointingHand()
            .help(sidebarStore.isSidebarPanelExpanded ? "Hide Sidebar (⌥⌘S)" : "Show Sidebar (⌥⌘S)")
        }

        // Primary Action: New Note
        ToolbarItem(placement: .automatic) {
            Button {
                _ = appState.createNewNote()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 16, weight: .regular))
                    .frame(minWidth: 30, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .workspacePointingHand()
            .help("New Note (⌘N)")
        }

        // Focused Writing Controls: Aa Formatting, Checklist, and Custom + Insert Popover
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                appState.isFormattingPopoverPresented.toggle()
            } label: {
                Text("Aa")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .frame(minWidth: 32, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .disabled(!canEditActiveNote)
            .workspacePointingHand(canEditActiveNote)
            .help("Text Style & Color (Aa)")
            .popover(isPresented: $appState.isFormattingPopoverPresented, arrowEdge: .bottom) {
                FormattingPopoverView(controller: toolbarEditorController)
            }

            Button {
                toolbarEditorController.send(.toggleChecklist)
            } label: {
                Image(systemName: "checklist")
                    .font(.system(size: 16, weight: .regular))
                    .frame(minWidth: 30, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .disabled(!canEditActiveNote)
            .workspacePointingHand(canEditActiveNote)
            .help("Make Checklist (⇧⌘L)")

            insertBlockDropdown
        }

        // Right: Inspector Toggle & Custom More Actions Popover
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                appState.toggleInspector()
            } label: {
                Image(systemName: "sidebar.trailing")
                    .font(.system(size: 16, weight: .regular))
                    .frame(minWidth: 30, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .disabled(sidebarStore.centerMode != .noteEditor)
            .workspacePointingHand(sidebarStore.centerMode == .noteEditor)
            .help("Toggle Inspector (⌥⌘I)")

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
            WorkspaceDropdownSectionHeader("Content & Media")

            WorkspaceDropdownRow(
                title: "Table",
                systemImage: "tablecells",
                trailingBadge: "⌥⌘T",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertTable)
            }

            WorkspaceDropdownRow(
                title: "Attach File…",
                systemImage: "paperclip",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertAttachment)
            }

            WorkspaceDropdownRow(
                title: "Add Link…",
                systemImage: "link",
                trailingBadge: "⌘K",
                accentColor: dropdownAccent
            ) {
                dismiss()
                appState.isAddLinkSheetPresented = true
            }

            WorkspaceDropdownRow(
                title: "Inline Sketch",
                systemImage: "scribble.variable",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertSketch)
            }

            WorkspaceDropdownRow(
                title: "Record Audio",
                systemImage: "waveform",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertAudio)
            }

            WorkspaceDropdownRow(
                title: "LaTeX Equation",
                systemImage: "function",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertLaTeX(nil))
            }

            WorkspaceDropdownRow(
                title: "Divider",
                systemImage: "minus",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDivider)
            }

            WorkspaceDropdownDivider()
            WorkspaceDropdownSectionHeader("Tasks & Databases")

            WorkspaceDropdownRow(
                title: "Todo Item",
                systemImage: "checklist",
                iconColor: dropdownAccent,
                trailingBadge: "⇧⌘L",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.toggleChecklist)
            }

            WorkspaceDropdownRow(
                title: "Embed List Database",
                systemImage: "list.bullet",
                trailingBadge: "/list",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDatabase(.list))
            }

            WorkspaceDropdownRow(
                title: "Embed Kanban Board",
                systemImage: "rectangle.split.3x1",
                trailingBadge: "/board",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDatabase(.board))
            }

            WorkspaceDropdownRow(
                title: "Embed Database Table",
                systemImage: "tablecells",
                trailingBadge: "/database",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDatabase(.table))
            }

            WorkspaceDropdownDivider()
            WorkspaceDropdownSectionHeader("Diagrams")

            WorkspaceDropdownRow(
                title: "Embed Draw.io Diagram",
                systemImage: "square.on.circle",
                trailingBadge: "/drawio",
                accentColor: dropdownAccent
            ) {
                dismiss()
                toolbarEditorController.send(.insertDrawioDiagram(nil))
            }

            WorkspaceDropdownRow(
                title: "Generate XMind Mind Map…",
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
                title: "Open Note in Block Pages…",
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
                title: "Send Note to Study Studio…",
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
                title: "Compile Note to Draw.io…",
                systemImage: "flowchart",
                accentColor: dropdownAccent
            ) {
                dismiss()
                if let active = editableTargetNote {
                    _ = appState.drawioStore.compileNoteToDiagram(
                        note: active,
                        direction: .leftToRight,
                        splitHeadingsIntoSubNotes: true,
                        isDark: appState.preferredColorScheme == .dark
                    )
                } else {
                    appState.openDrawioStudio()
                }
            }
        }
        .disabled(!canEditActiveNote)
        .help("Insert Todo, Database, Table, Attachment, Link, Sketch, Audio, LaTeX, or Draw.io")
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
            case .drawioStudio:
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
            WorkspaceDropdownSectionHeader("Workspace")

            WorkspaceDropdownRow(
                title: "New Note from Template…",
                systemImage: "doc.badge.plus",
                accentColor: dropdownAccent
            ) {
                dismiss()
                sidebarStore.isTemplatePickerPresented = true
            }

            WorkspaceDropdownRow(
                title: isGallery ? "Switch to Editor View" : "Switch to Gallery View",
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
                    || sidebarStore.activeSidebarTab == .mindmap {
                    sidebarStore.activeSidebarTab = .explorer
                }
            }

            WorkspaceDropdownRow(
                title: appState.isFocusMode ? "Exit Focus Mode" : "Enter Focus Mode",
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

            if let active = targetNoteForMenu {
                WorkspaceDropdownDivider()
                WorkspaceDropdownSectionHeader("Security & Lock")

                if active.isLocked {
                    if appState.isNoteUnlocked(active.id) {
                        WorkspaceDropdownRow(
                            title: "Close All Locked Notes",
                            systemImage: "lock.fill",
                            trailingBadge: "⌘L",
                            accentColor: dropdownAccent
                        ) {
                            dismiss()
                            appState.lockAllNotes()
                        }
                    }

                    WorkspaceDropdownRow(
                        title: "Remove Lock…",
                        systemImage: "lock.open",
                        accentColor: dropdownAccent
                    ) {
                        dismiss()
                        appState.requestRemoveLock(noteId: active.id)
                    }
                } else {
                    WorkspaceDropdownRow(
                        title: "Lock Note",
                        systemImage: "lock.fill",
                        accentColor: dropdownAccent
                    ) {
                        dismiss()
                        appState.requestLockNote(noteId: active.id)
                    }
                }

                WorkspaceDropdownRow(
                    title: appState.hasMasterPassword ? "Change Master Password…" : "Set Master Password…",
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
                WorkspaceDropdownSectionHeader("Share & Actions")

                WorkspaceDropdownRow(
                    title: "Copy as Markdown",
                    systemImage: "doc.on.clipboard",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    appState.copyNoteAsMarkdown(active)
                }

                WorkspaceDropdownRow(
                    title: "Copy Deep Link",
                    systemImage: "link",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    appState.copyDeepLink(for: active.id)
                }

                WorkspaceDropdownRow(
                    title: "Open in New Window",
                    systemImage: "macwindow.badge.plus",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    openWindow(id: "detached-note", value: active.id)
                }

                WorkspaceDropdownRow(
                    title: "Print / Save as PDF…",
                    systemImage: "printer",
                    trailingBadge: "⌘P",
                    accentColor: dropdownAccent
                ) {
                    dismiss()
                    appState.printActiveNote(explicitNote: active)
                }

                WorkspaceDropdownDivider()
                WorkspaceDropdownSectionHeader("Export Note")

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
                    title: active.isDeleted ? "Delete Permanently" : "Delete Note",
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
        .help("More Actions (Templates, Gallery, Focus, Preferences, Lock, Export, Delete)")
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

            SecureField("Master Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit { attemptSubmit() }

            if let hint, !hint.isEmpty {
                Text("Hint: \(hint)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if showError {
                Text("Incorrect master password. Please try again.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Continue") {
                    attemptSubmit()
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(password.isEmpty)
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
                .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
    }
}
