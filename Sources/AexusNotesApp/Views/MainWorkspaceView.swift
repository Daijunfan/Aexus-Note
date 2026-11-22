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
                let splitWidth = round(320 * (1.0 + max(0, sidebarStore.uiZoomScale - 1.0) * 0.35))
                NotesListView(appState: appState, isEmbeddedInSidebar: false)
                    .frame(width: splitWidth)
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
                    notes: appState.unlockedActiveNotes,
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
                                onSwitchPreviewNote: onSwitchPreviewNote,
                                onClosePreview: onClosePreview
                            )
                        )
                    },
                    onDismissNotePreview: {
                        appState.flushPendingSaves()
                    },
                    onImportWorkbook: { workbook in
                        appState.importXmindWorkbook(workbook)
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
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Minimalist Native macOS Workspace Toolbar (7 Clean Controls)

    @ToolbarContentBuilder
    private var workspaceToolbar: some ToolbarContent {
        // Left: Clean Sidebar Toggle
        ToolbarItem(placement: .navigation) {
            Button {
                appState.toggleSidebarPanel()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 16.5, weight: .regular))
                    .imageScale(.large)
                    .frame(minWidth: 32, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .help(sidebarStore.isSidebarPanelExpanded ? "Hide Sidebar (⌥⌘S)" : "Show Sidebar (⌥⌘S)")
        }

        // Primary Action: New Note
        ToolbarItem(placement: .automatic) {
            Button {
                _ = appState.createNewNote()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 16.5, weight: .regular))
                    .imageScale(.large)
                    .frame(minWidth: 32, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .help("New Note (⌘N)")
        }

        // Focused Writing Controls: Aa Formatting, Checklist, and unified + Insert Menu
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
            .help("Text Style & Color (Aa)")
            .popover(isPresented: $appState.isFormattingPopoverPresented, arrowEdge: .bottom) {
                FormattingPopoverView(controller: appState.editorCommandController)
            }

            Button {
                appState.editorCommandController.send(.toggleChecklist)
            } label: {
                Image(systemName: "checklist")
                    .font(.system(size: 16.5, weight: .regular))
                    .imageScale(.large)
                    .frame(minWidth: 32, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .disabled(!canEditActiveNote)
            .help("Make Checklist (⇧⌘L)")

            Menu {
                Button {
                    appState.editorCommandController.send(.insertTable)
                } label: {
                    Label("Table", systemImage: "tablecells")
                }

                Button {
                    appState.editorCommandController.send(.insertAttachment)
                } label: {
                    Label("Attach File…", systemImage: "paperclip")
                }

                Button {
                    appState.isAddLinkSheetPresented = true
                } label: {
                    Label("Add Link…", systemImage: "link")
                }

                Divider()

                Button {
                    appState.editorCommandController.send(.insertSketch)
                } label: {
                    Label("Inline Sketch", systemImage: "scribble.variable")
                }

                Button {
                    appState.editorCommandController.send(.insertAudio)
                } label: {
                    Label("Record Audio", systemImage: "waveform")
                }

                Button {
                    appState.editorCommandController.send(.insertLaTeX(nil))
                } label: {
                    Label("LaTeX Equation", systemImage: "function")
                }

                Button {
                    appState.editorCommandController.send(.insertDivider)
                } label: {
                    Label("Divider", systemImage: "minus")
                }

                Divider()

                Menu("Embed Database") {
                    Button {
                        appState.editorCommandController.send(.insertDatabase(.reminders))
                    } label: {
                        Label("Reminders List", systemImage: "checklist")
                    }
                    Button {
                        appState.editorCommandController.send(.insertDatabase(.board))
                    } label: {
                        Label("Kanban Board", systemImage: "rectangle.split.3x1")
                    }
                    Button {
                        appState.editorCommandController.send(.insertDatabase(.table))
                    } label: {
                        Label("Database Table", systemImage: "tablecells")
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16.5, weight: .medium))
                    .imageScale(.large)
                    .frame(minWidth: 32, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .disabled(!canEditActiveNote)
            .help("Insert Table, Attachment, LaTeX Equation, Link, Sketch, Audio, or Database")
        }

        // Right: Inspector Toggle & Unified More Actions Menu
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                appState.toggleInspector()
            } label: {
                Image(systemName: "sidebar.trailing")
                    .font(.system(size: 16.5, weight: .regular))
                    .imageScale(.large)
                    .frame(minWidth: 32, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .disabled(sidebarStore.centerMode == .databaseStudio)
            .help("Toggle Inspector (⌥⌘I)")

            moreActionsMenu
        }
    }

    private var moreActionsMenu: some View {
        let isStudio = sidebarStore.centerMode == .databaseStudio
        let isGallery = !isStudio && sidebarStore.viewMode == .gallery

        return Menu {
            Button {
                sidebarStore.isTemplatePickerPresented = true
            } label: {
                Label("New Note from Template…", systemImage: "doc.badge.plus")
            }

            Divider()

            Button {
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = isGallery ? .list : .gallery
                if sidebarStore.activeSidebarTab == .tasks {
                    sidebarStore.activeSidebarTab = .explorer
                }
            } label: {
                Label(
                    isGallery ? "Switch to Editor View" : "Switch to Gallery View",
                    systemImage: isGallery ? "doc.text" : "square.grid.2x2"
                )
            }

            Button {
                appState.toggleFocusMode()
            } label: {
                Label(
                    appState.isFocusMode ? "Exit Focus Mode" : "Enter Focus Mode",
                    systemImage: appState.isFocusMode
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right"
                )
            }

            if !isStudio, let active = appState.activeNote {
                Divider()

                // Security Lock submenu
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
                    Label(active.isLocked ? "Lock Options" : "Lock Note", systemImage: active.isLocked ? "lock.fill" : "lock")
                }

                // Share & Export submenu
                Menu {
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
                } label: {
                    Label("Share & Export", systemImage: "square.and.arrow.up")
                }

                Divider()

                Button(role: .destructive) {
                    appState.deleteSelectedNotes()
                } label: {
                    Label(active.isDeleted ? "Delete Permanently" : "Delete Note", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16.5, weight: .regular))
                .imageScale(.large)
                .frame(minWidth: 32, minHeight: 28)
                .contentShape(Rectangle())
        }
        .help("More Actions (Templates, Gallery, Focus, Lock, Export, Delete)")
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
