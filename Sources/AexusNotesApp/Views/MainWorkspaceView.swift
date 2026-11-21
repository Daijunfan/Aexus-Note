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
    @Environment(\.openWindow) private var openWindow
    @FocusState private var isGallerySearchFocused: Bool

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var canEditActiveNote: Bool {
        guard sidebarStore.centerMode == .noteEditor else { return false }
        guard let active = appState.activeNote else { return false }
        return !active.isDeleted && !appState.isNoteRedactedLocked(active)
    }

    private var focusedEditorControllerForScene: EditorCommandController? {
        guard sidebarStore.centerMode == .noteEditor else { return nil }
        guard let active = appState.activeNote,
              !active.isDeleted,
              !appState.isNoteRedactedLocked(active) else {
            return nil
        }
        return appState.editorCommandController
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            workspaceLayout
                .toolbar {
                    workspaceToolbar
                }

            if let toast = appState.toastItem {
                ToastHUDView(toast: toast, accentColor: appState.accentColor)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .preferredColorScheme(appState.preferredColorScheme)
        .tint(appState.accentColor)
        .focusedSceneValue(\.editorCommandController, focusedEditorControllerForScene)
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
                appState.editorCommandController.send(.insertInlineLink(inlineLink))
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

            if sidebarStore.centerMode == .noteEditor
                && sidebarStore.viewMode == .list
                && !appState.isFocusMode
                && sidebarStore.isSplitNotesListVisible {
                NotesListView(appState: appState, isEmbeddedInSidebar: false)
                    .frame(width: 280)
                HairlineDivider(axis: .vertical)
            }

            mainDetailArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if sidebarStore.centerMode == .noteEditor
                && (appState.isFocusMode || sidebarStore.viewMode != .attachments) {
                optionalInspectorColumn
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.editorBackground)
    }

    @ViewBuilder
    private var mainDetailArea: some View {
        if sidebarStore.centerMode == .databaseStudio {
            DatabaseStudioView(
                store: appState.workspaceStore,
                availableNotes: appState.availableNoteTuples,
                accentColor: sidebarStore.accessibleAccentColor,
                accentHex: appState.settings.accentColorHex
            )
        } else {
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
                    notes: appState.unlockedActiveNotes,
                    folders: sidebarStore.snapshot.folders,
                    links: appState.allLinks,
                    selectedNoteId: sidebarStore.selectedNoteId,
                    isMiniMode: false,
                    onSelectNote: { noteId in
                        appState.navigateToNote(id: noteId)
                    }
                )
            }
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
                allNotes: appState.unlockedActiveNotes,
                allFolders: sidebarStore.snapshot.folders,
                versions: appState.activeVersions,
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
            Text("\(sidebarStore.snapshot.displayedFullNotes.count) notes")
                .font(.system(size: 12))
                .foregroundStyle(AppleNotesTheme.secondaryText)

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                TextField("Search Gallery", text: $sidebarStore.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .frame(width: 190)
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
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Decluttered macOS Workspace Toolbar

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
        // Sidebar Panel Toggle + Sleek Editor / Gallery Segmented Switcher
        ToolbarItemGroup(placement: .navigation) {
            Button {
                appState.toggleSidebarPanel()
            } label: {
                Image(systemName: "sidebar.left")
            }
            .help(sidebarStore.isSidebarPanelExpanded ? "Hide Sidebar (⌥⌘S)" : "Show Sidebar (⌥⌘S)")

            HStack(spacing: 2) {
                toolbarViewModeButton(mode: .list, icon: "list.bullet", help: "Editor View (⌘1)")
                toolbarViewModeButton(mode: .gallery, icon: "square.grid.2x2", help: "Gallery View (⌘2)")
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(AppleNotesTheme.secondarySurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 0.75)
            )
        }

        // Delete & New Note
        ToolbarItemGroup(placement: .automatic) {
            Button {
                appState.deleteSelectedNotes()
            } label: {
                Image(systemName: "trash")
            }
            .disabled(
                sidebarStore.centerMode == .databaseStudio
                    || (sidebarStore.selectedNoteId == nil && sidebarStore.selectedNoteIds.isEmpty)
            )
            .help(appState.activeNote?.isDeleted == true ? "Delete Permanently" : "Delete Note")

            Button {
                _ = appState.createNewNote()
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .help("New Note (⌘N)")

            Button {
                sidebarStore.isTemplatePickerPresented = true
            } label: {
                Image(systemName: "doc.badge.plus")
            }
            .help("New Note from Template…")
        }

        // Rich Editing Controls: Aa Popover, Checklist, Table, Sketch, Audio, Attachment, Add Link
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                appState.isFormattingPopoverPresented.toggle()
            } label: {
                Text("Aa")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
            }
            .disabled(!canEditActiveNote)
            .help("Formatting (Aa)")
            .popover(isPresented: $appState.isFormattingPopoverPresented, arrowEdge: .bottom) {
                FormattingPopoverView(controller: appState.editorCommandController)
            }

            Button {
                appState.editorCommandController.send(.toggleChecklist)
            } label: {
                Image(systemName: "checklist")
            }
            .disabled(!canEditActiveNote)
            .help("Make Checklist (⇧⌘L)")

            Button {
                appState.editorCommandController.send(.insertTable)
            } label: {
                Image(systemName: "tablecells")
            }
            .disabled(!canEditActiveNote)
            .help("Insert Table (⌥⌘T)")

            Button {
                appState.editorCommandController.send(.insertSketch)
            } label: {
                Image(systemName: "scribble.variable")
            }
            .disabled(!canEditActiveNote)
            .help("Insert Inline Sketch")

            Button {
                appState.editorCommandController.send(.insertAudio)
            } label: {
                Image(systemName: "waveform")
            }
            .disabled(!canEditActiveNote)
            .help("Record Audio")

            Button {
                appState.editorCommandController.send(.insertAttachment)
            } label: {
                Image(systemName: "paperclip")
            }
            .disabled(!canEditActiveNote)
            .help("Attach File")

            Button {
                appState.isAddLinkSheetPresented = true
            } label: {
                Image(systemName: "link")
            }
            .disabled(!canEditActiveNote)
            .help("Add Link (⌘K)")
        }

        // Security Lock, Share/Export Menu, Inspector Toggle, Focus Mode Toggle
        ToolbarItemGroup(placement: .primaryAction) {
            lockToolbarControl
            shareExportMenu

            Button {
                appState.toggleInspector()
            } label: {
                Image(systemName: "sidebar.trailing")
            }
            .disabled(sidebarStore.centerMode == .databaseStudio)
            .help("Toggle Inspector (⌥⌘I)")

            Button {
                appState.toggleFocusMode()
            } label: {
                Image(systemName: appState.isFocusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .help("Toggle Focus Mode (⌥⌘D)")
        }
    }

    private func toolbarViewModeButton(mode: WorkspaceViewMode, icon: String, help: String) -> some View {
        let isActive = !appState.isFocusMode && sidebarStore.centerMode == .noteEditor && sidebarStore.viewMode == mode
        return Button {
            appState.isFocusMode = false
            sidebarStore.centerMode = .noteEditor
            sidebarStore.viewMode = mode
            if sidebarStore.activeSidebarTab == .tasks {
                sidebarStore.activeSidebarTab = .explorer
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                .frame(width: 28, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isActive ? AppleNotesTheme.editorBackground : Color.clear)
                        .shadow(color: isActive ? Color.black.opacity(0.08) : Color.clear, radius: 1.5, x: 0, y: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private var lockToolbarControl: some View {
        if sidebarStore.centerMode == .noteEditor, let active = appState.activeNote {
            Menu {
                if active.isLocked {
                    if appState.isNoteUnlocked(active.id) {
                        Button {
                            appState.lockAllNotes()
                        } label: {
                            Label("Close All Locked Notes (⌘L)", systemImage: "lock.fill")
                        }
                    }
                    Button {
                        appState.requestRemoveLock(noteId: active.id)
                    } label: {
                        Label("Remove Lock…", systemImage: "lock.open")
                    }
                } else {
                    Button {
                        appState.requestLockNote(noteId: active.id)
                    } label: {
                        Label("Lock Note", systemImage: "lock.fill")
                    }
                }
                Divider()
                if appState.hasMasterPassword {
                    Button("Change Master Password…") {
                        appState.isChangeMasterPasswordPresented = true
                    }
                } else {
                    Button("Set Master Password…") {
                        appState.isSetMasterPasswordPresented = true
                    }
                }
            } label: {
                Image(systemName: active.isLocked ? (appState.isNoteUnlocked(active.id) ? "lock.open.fill" : "lock.fill") : "lock")
            }
            .help("Lock or Unlock Note")
        } else {
            Button {} label: {
                Image(systemName: "lock")
            }
            .disabled(true)
        }
    }

    private var shareExportMenu: some View {
        Menu {
            if let active = appState.activeNote {
                Section("Export Note") {
                    ForEach(NoteExportFormat.allCases) { format in
                        Button(format.displayName) {
                            appState.exportNote(active, format: format)
                        }
                    }
                }
                Divider()
                Button {
                    appState.copyNoteAsMarkdown(active)
                } label: {
                    Label("Copy as Markdown", systemImage: "doc.on.clipboard")
                }
                Button {
                    appState.copyDeepLink(for: active.id)
                } label: {
                    Label("Copy Deep Link", systemImage: "link")
                }
                Button {
                    openWindow(id: "detached-note", value: active.id)
                } label: {
                    Label("Open in New Window", systemImage: "macwindow.badge.plus")
                }
                Divider()
                Button {
                    appState.printActiveNote()
                } label: {
                    Label("Print / Save as PDF…", systemImage: "printer")
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .disabled(sidebarStore.centerMode == .databaseStudio || appState.activeNote == nil)
        .help("Share & Export")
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
