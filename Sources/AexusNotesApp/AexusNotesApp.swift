import SwiftUI
import AppKit
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

/// Native macOS application delegate ensuring regular Dock/Menu Bar activation, global ⌘+/⌘-/⌘0 zoom keys, and safe autosave flush on exit.
@MainActor
public final class AexusNotesAppDelegate: NSObject, NSApplicationDelegate {
    weak var appState: AppState?
    private var zoomKeyMonitor: Any?
    private var termSignalSource: DispatchSourceSignal?
    private var isAwaitingDrawioTerminationFlush = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        installZoomKeyMonitor()
        installTermSignalHandler()
    }

    public func applicationWillResignActive(_ notification: Notification) {
        appState?.flushPendingSaves()
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isAwaitingDrawioTerminationFlush else { return .terminateNow }
        appState?.flushPendingSaves(flushDrawioCanvas: false)
        guard let appState,
              appState.drawioStore.isBootstrapped,
              appState.drawioStore.canvasController.isEngineReady,
              appState.drawioStore.canvasController.activeDiagramId != nil else {
            return .terminateNow
        }
        isAwaitingDrawioTerminationFlush = true
        final class ReplyGate { var replied = false }
        let gate = ReplyGate()
        let finish: @MainActor () -> Void = { [weak self] in
            guard !gate.replied else { return }
            gate.replied = true
            self?.isAwaitingDrawioTerminationFlush = false
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        appState.drawioStore.canvasController.flushSnapshotNow {
            finish()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            finish()
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let monitor = zoomKeyMonitor {
            NSEvent.removeMonitor(monitor)
            zoomKeyMonitor = nil
        }
        termSignalSource?.cancel()
        termSignalSource = nil
        appState?.flushPendingSaves(flushDrawioCanvas: false)
    }

    /// Ensures external `SIGTERM` (e.g. from update/install scripts) flushes all pending edits (including live Draw.io WKWebView state) before exiting.
    private func installTermSignalHandler() {
        guard termSignalSource == nil else { return }
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.appState?.flushPendingSaves(flushDrawioCanvas: false)
            NSApp.terminate(nil)
        }
        source.resume()
        termSignalSource = source
    }

    private func installZoomKeyMonitor() {
        guard zoomKeyMonitor == nil else { return }
        zoomKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard flags.contains(.command),
                  !flags.contains(.option),
                  !flags.contains(.control) else {
                return event
            }
            // Intercept ⌘Z / ⇧⌘Z / ⌘Y (Draw.io, native NSTextView/AppleNotesTextView in noteEditor, WorkspaceStore only in databaseStudio),
            // ⌘+/⌘=/⌘-/⌘0 (selected-text font resize when text is selected, otherwise global/diagram zoom),
            // and ⌘⌫ / ⌘⌦ (native Finder/Notes file & folder Move to Trash when not typing in a text field/editor).
            let lowerChars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if (lowerChars == "z" || (lowerChars.isEmpty && event.keyCode == 6))
                && (flags == [.command] || flags == [.command, .shift]) {
                if let drawio = AexusDrawioWKWebView.focusedController {
                    guard !AexusDrawioWKWebView.isResponderComposingMarkedText else { return event }
                    drawio.performCommand(flags.contains(.shift) ? "redo" : "undo")
                    return nil
                }
                guard let keyWindow = NSApp.keyWindow,
                      keyWindow.attachedSheet == nil else {
                    return event
                }
                if let appleTV = keyWindow.firstResponder as? AppleNotesTextView {
                    guard appleTV.isEditable, !appleTV.hasMarkedText() else { return event }
                    if flags.contains(.shift) {
                        appleTV.redo(nil)
                    } else {
                        appleTV.undo(nil)
                    }
                    return nil
                }
                if let textView = keyWindow.firstResponder as? NSTextView {
                    guard textView.isEditable, !textView.hasMarkedText() else { return event }
                    if flags.contains(.shift) {
                        textView.undoManager?.redo()
                    } else {
                        textView.undoManager?.undo()
                    }
                    return nil
                }
                if let appState = self?.appState,
                   appState.sidebarStore.centerMode == .mindmapStudio {
                    if flags.contains(.shift) {
                        if appState.mindMapStore.canRedo {
                            appState.mindMapStore.redo()
                            return nil
                        }
                    } else {
                        if appState.mindMapStore.canUndo {
                            appState.mindMapStore.undo()
                            return nil
                        }
                    }
                }
                if let appState = self?.appState,
                   appState.sidebarStore.centerMode == .databaseStudio {
                    if flags.contains(.shift) {
                        if appState.workspaceStore.canRedo {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                appState.workspaceStore.redoLastAction()
                            }
                            return nil
                        }
                    } else {
                        if appState.workspaceStore.canUndo {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                appState.workspaceStore.undoLastAction()
                            }
                            return nil
                        }
                    }
                }
                return event
            }
            if (lowerChars == "y" || (lowerChars.isEmpty && event.keyCode == 16))
                && flags == [.command] {
                if let drawio = AexusDrawioWKWebView.focusedController {
                    guard !AexusDrawioWKWebView.isResponderComposingMarkedText else { return event }
                    drawio.performCommand("redo")
                    return nil
                }
                guard let keyWindow = NSApp.keyWindow,
                      keyWindow.attachedSheet == nil else {
                    return event
                }
                if let appleTV = keyWindow.firstResponder as? AppleNotesTextView {
                    guard appleTV.isEditable, !appleTV.hasMarkedText() else { return event }
                    appleTV.redo(nil)
                    return nil
                }
                if let textView = keyWindow.firstResponder as? NSTextView {
                    guard textView.isEditable, !textView.hasMarkedText() else { return event }
                    textView.undoManager?.redo()
                    return nil
                }
                if let appState = self?.appState,
                   appState.sidebarStore.centerMode == .mindmapStudio,
                   appState.mindMapStore.canRedo {
                    appState.mindMapStore.redo()
                    return nil
                }
                if let appState = self?.appState,
                   appState.sidebarStore.centerMode == .databaseStudio,
                   appState.workspaceStore.canRedo {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        appState.workspaceStore.redoLastAction()
                    }
                    return nil
                }
                return event
            }
            switch event.keyCode {
            case 24, 69: // ⌘= / ⇧⌘= (⌘+) / Numpad +
                DispatchQueue.main.async { [weak self] in
                    self?.appState?.zoomIn()
                }
                return nil
            case 27, 78: // ⌘- / ⇧⌘- / Numpad -
                DispatchQueue.main.async { [weak self] in
                    self?.appState?.zoomOut()
                }
                return nil
            case 29 where !flags.contains(.shift), 82: // ⌘0 / Numpad 0
                DispatchQueue.main.async { [weak self] in
                    self?.appState?.resetZoom()
                }
                return nil
            case 51 where !flags.contains(.shift), 117 where !flags.contains(.shift): // ⌘⌫ (Delete) / ⌘⌦ (Forward Delete)
                guard !event.isARepeat,
                      let keyWindow = NSApp.keyWindow,
                      keyWindow.attachedSheet == nil else {
                    return event
                }
                // 0. Draw.io WKWebView focused -> delete to line start in text input or delete selected canvas cells
                if let drawio = AexusDrawioWKWebView.focusedController {
                    guard !AexusDrawioWKWebView.isResponderComposingMarkedText else { return event }
                    drawio.performCommand("deleteOrDeleteLine")
                    return nil
                }
                // 1. Explorer folder tree focused -> delete focused folder cleanly
                if let explorerView = keyWindow.firstResponder as? ExplorerKeyResponderView,
                   explorerView.triggerCommandDelete() {
                    return nil
                }
                // 2. Active editable text input / editor -> preserve standard macOS ⌘⌫ delete-to-line-start
                if let textView = keyWindow.firstResponder as? NSTextView, textView.isEditable {
                    if textView.hasMarkedText() {
                        return event
                    }
                    if event.keyCode == 51 {
                        textView.deleteToBeginningOfLine(nil)
                    } else {
                        textView.deleteToEndOfParagraph(nil)
                    }
                    return nil
                }
                // 3. Main window file/note selection -> Move to Trash (or Permanently Delete in Recently Deleted)
                let isSecondaryNoteWindow = (keyWindow.identifier?.rawValue == "aexus.secondaryNoteWindow")
                    || keyWindow.title.hasPrefix("Quick Note")
                if !isSecondaryNoteWindow && keyWindow.title == "Aexus Notes",
                   let appState = self?.appState,
                   appState.canHandleCommandDelete {
                    DispatchQueue.main.async {
                        appState.handleCommandDelete()
                    }
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            WindowManager.shared.bringMainWindowToFront()
        }
        return true
    }
}

@main
enum AexusNotesEntryPoint {
    @MainActor
    static func main() {
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["AEXUS_FUSION_AUDIT_DIR"], !dir.isEmpty {
            OffscreenVisualAudit.runFusionAudit(outputDirectory: dir)
            Foundation.exit(0)
        }
        if let dir = ProcessInfo.processInfo.environment["AEXUS_AUDIT_DIR"], !dir.isEmpty {
            OffscreenVisualAudit.run(outputDirectory: dir)
            Foundation.exit(0)
        }
        #endif
        AexusNotesApp.main()
    }
}

struct AexusNotesApp: App {
    @NSApplicationDelegateAdaptor(AexusNotesAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        // Primary 3-Pane Workspace Window
        WindowGroup("Aexus Notes", id: "main") {
            MainWorkspaceView(appState: appState)
                .frame(minWidth: 860, minHeight: 540)
                .onAppear {
                    appDelegate.appState = appState
                }
                .onOpenURL { url in
                    appState.handleOpenURL(url)
                }
        }
        .defaultSize(width: 1380, height: 860)
        .commands {
            AexusMenuCommands(appState: appState)
        }

        // Dedicated Quick Note Window (⌃⌥⌘N)
        Window("Quick Note", id: "quick-note") {
            let activeQuickNote = appState.quickNoteId.flatMap { appState.note(for: $0) }
            QuickNoteWindowView(
                note: appState.quickNoteBinding,
                settings: appState.settings,
                commandController: appState.quickNoteCommandController,
                attachmentStore: appState.attachmentStore,
                availableNotes: appState.availableNoteSummaries,
                availableTags: appState.availableTagNames,
                taskCategories: appState.taskCategories,
                onCreateTaskCategory: { name, icon, colorHex in
                    appState.createTaskCategory(name: name, icon: icon, colorHex: colorHex)
                },
                onDocumentChange: { updatedDoc in
                    if let quickId = appState.quickNoteId {
                        appState.updateNoteDocument(noteId: quickId, document: updatedDoc)
                    }
                },
                onCreateNewQuickNote: {
                    appState.createNewQuickNote()
                },
                onOpenInMainWindow: { noteId in
                    appState.openNoteInMainWindow(id: noteId)
                },
                onOpenNoteLink: { targetId in
                    appState.openNoteInMainWindow(id: targetId)
                },
                onCreateNoteLink: { title in
                    appState.openOrCreateNoteLink(title: title)
                },
                onAttachmentAdded: { attachment in
                    appState.handleAttachmentAdded(attachment)
                },
                isLockedRedacted: activeQuickNote.map { appState.isNoteRedactedLocked($0) } ?? false,
                onUnlockWithPassword: { password in
                    guard let quickId = appState.quickNoteId else { return false }
                    return appState.unlockNote(id: quickId, password: password)
                },
                onUnlockWithBiometrics: {
                    guard let quickId = appState.quickNoteId else { return false }
                    return await appState.unlockNoteWithBiometrics(id: quickId)
                },
                onSelectTag: { tag in
                    appState.selectTagFromEditor(tag)
                },
                onQuickLook: { url in
                    WindowManager.shared.previewFile(at: url)
                },
                onAttachmentDeleted: { attachmentId in
                    appState.deleteAttachment(id: attachmentId)
                },
                databaseBlockBuilder: { dbId, preferredView, onDelete, onUpdate in
                    let isReadOnly = activeQuickNote?.isDeleted == true
                    return AnyView(
                        InlineDatabaseBlockView(
                            store: appState.workspaceStore,
                            databaseId: dbId,
                            preferredViewType: preferredView,
                            availableNotes: appState.availableNoteTuples,
                            accentColor: WorkspaceDesignTokens.accentBlue,
                            onOpenFullStudio: { targetDbId, viewType in
                                appState.openWorkspaceStudio(databaseId: targetDbId, viewType: viewType)
                                WindowManager.shared.bringMainWindowToFront()
                            },
                            onDeleteBlock: isReadOnly ? nil : onDelete,
                            onUpdateBlock: isReadOnly ? nil : onUpdate,
                            contextNoteId: activeQuickNote?.id
                        )
                    )
                },
                onRequestInsertDatabase: { noteId, viewType, controller in
                    appState.insertInlineDatabaseBlock(
                        into: noteId,
                        preferredViewType: viewType,
                        commandController: controller
                    )
                },
                drawioBlockBuilder: { diagId, caption, onDelete, onUpdate in
                    let isReadOnly = activeQuickNote?.isDeleted == true
                    return AnyView(
                        InlineDrawioDiagramBlockView(
                            drawioStore: appState.drawioStore,
                            diagramId: diagId,
                            caption: caption,
                            onOpenInStudio: { targetDiagId in
                                appState.openDrawioStudio(diagramId: targetDiagId, spotlightNoteId: activeQuickNote?.id)
                                WindowManager.shared.bringMainWindowToFront()
                            },
                            onDeleteBlock: isReadOnly ? nil : onDelete,
                            onUpdateBlock: isReadOnly ? nil : onUpdate
                        )
                    )
                },
                onRequestInsertDrawio: { noteId, explicitDiagId, controller in
                    appState.insertInlineDrawioBlock(
                        into: noteId,
                        diagramId: explicitDiagId,
                        commandController: controller
                    )
                }
            )
            .preferredColorScheme(appState.preferredColorScheme)
            .tint(appState.accentColor)
            .frame(minWidth: 360, minHeight: 340)
            .onAppear {
                appState.ensureQuickNoteReady()
            }
        }
        .defaultSize(width: 440, height: 520)

        // Detached Individual Note Windows (double-click or Open in New Window)
        WindowGroup("Note", id: "detached-note", for: UUID.self) { $noteId in
            Group {
                if let noteId, let current = appState.note(for: noteId) {
                    DetachedNoteWindowView(
                        note: appState.detachedNoteBinding(for: noteId),
                        settings: appState.settings,
                        attachmentStore: appState.attachmentStore,
                        availableNotes: appState.availableNoteSummaries,
                        availableTags: appState.availableTagNames,
                        taskCategories: appState.taskCategories,
                        onCreateTaskCategory: { name, icon, colorHex in
                            appState.createTaskCategory(name: name, icon: icon, colorHex: colorHex)
                        },
                        onDocumentChange: { updatedDoc in
                            appState.updateNoteDocument(noteId: noteId, document: updatedDoc)
                        },
                        onOpenNoteLink: { targetId in
                            appState.openNoteInMainWindow(id: targetId)
                        },
                        onCreateNoteLink: { title in
                            appState.openOrCreateNoteLink(title: title)
                        },
                        onAttachmentAdded: { attachment in
                            appState.handleAttachmentAdded(attachment)
                        },
                        isLockedRedacted: appState.isNoteRedactedLocked(current),
                        onUnlockWithPassword: { password in
                            appState.unlockNote(id: noteId, password: password)
                        },
                        onUnlockWithBiometrics: {
                            await appState.unlockNoteWithBiometrics(id: noteId)
                        },
                        onSelectTag: { tag in
                            appState.selectTagFromEditor(tag)
                        },
                        onQuickLook: { url in
                            WindowManager.shared.previewFile(at: url)
                        },
                        onAttachmentDeleted: { attachmentId in
                            appState.deleteAttachment(id: attachmentId)
                        },
                        databaseBlockBuilder: { dbId, preferredView, onDelete, onUpdate in
                            AnyView(
                                InlineDatabaseBlockView(
                                    store: appState.workspaceStore,
                                    databaseId: dbId,
                                    preferredViewType: preferredView,
                                    availableNotes: appState.availableNoteTuples,
                                    accentColor: WorkspaceDesignTokens.accentBlue,
                                    onOpenFullStudio: { targetDbId, viewType in
                                        appState.openWorkspaceStudio(databaseId: targetDbId, viewType: viewType)
                                        WindowManager.shared.bringMainWindowToFront()
                                    },
                                    onDeleteBlock: current.isDeleted ? nil : onDelete,
                                    onUpdateBlock: current.isDeleted ? nil : onUpdate,
                                    contextNoteId: current.id
                                )
                            )
                        },
                        onRequestInsertDatabase: { targetNoteId, viewType, controller in
                            appState.insertInlineDatabaseBlock(
                                into: targetNoteId,
                                preferredViewType: viewType,
                                commandController: controller
                            )
                        },
                        drawioBlockBuilder: { diagId, caption, onDelete, onUpdate in
                            AnyView(
                                InlineDrawioDiagramBlockView(
                                    drawioStore: appState.drawioStore,
                                    diagramId: diagId,
                                    caption: caption,
                                    onOpenInStudio: { targetDiagId in
                                        appState.openDrawioStudio(diagramId: targetDiagId, spotlightNoteId: current.id)
                                        WindowManager.shared.bringMainWindowToFront()
                                    },
                                    onDeleteBlock: current.isDeleted ? nil : onDelete,
                                    onUpdateBlock: current.isDeleted ? nil : onUpdate
                                )
                            )
                        },
                        onRequestInsertDrawio: { targetNoteId, explicitDiagId, controller in
                            appState.insertInlineDrawioBlock(
                                into: targetNoteId,
                                diagramId: explicitDiagId,
                                commandController: controller
                            )
                        }
                    )
                } else {
                    Text("No note selected")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .preferredColorScheme(appState.preferredColorScheme)
            .tint(appState.accentColor)
            .frame(minWidth: 420, minHeight: 380)
        }
        .defaultSize(width: 580, height: 640)

        // Native macOS Settings Scene (⌘,)
        Settings {
            SettingsView(
                settings: $appState.settings,
                hasMasterPassword: appState.hasMasterPassword,
                onOpenSetPassword: {
                    appState.isSetMasterPasswordPresented = true
                    WindowManager.shared.bringMainWindowToFront()
                },
                onOpenChangePassword: {
                    appState.isChangeMasterPasswordPresented = true
                    WindowManager.shared.bringMainWindowToFront()
                },
                onImportFiles: {
                    appState.importFiles()
                },
                onImportFolder: {
                    appState.importFolder()
                },
                onExportAllMarkdown: {
                    appState.exportAllMarkdown()
                },
                onCreateBackup: {
                    appState.createBackup()
                },
                onRestoreBackup: {
                    appState.restoreBackup()
                }
            )
            .preferredColorScheme(appState.preferredColorScheme)
            .tint(appState.accentColor)
        }
    }
}

// MARK: - Complete Native Apple Notes Menu Bar Commands

private struct AexusMenuCommands: Commands {
    @ObservedObject var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var drawioCanvasController: DrawioCanvasController
    @ObservedObject private var windowManager = WindowManager.shared
    @FocusedValue(\.editorCommandController) private var focusedController: EditorCommandController?
    @FocusedValue(\.focusedSceneNote) private var focusedSceneNote: Note?
    @FocusedValue(\.isMainWorkspaceScene) private var isMainWorkspaceScene: Bool?
    @Environment(\.openWindow) private var openWindow

    init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._drawioCanvasController = ObservedObject(wrappedValue: appState.drawioStore.canvasController)
    }

    private var isMainSceneActive: Bool {
        isMainWorkspaceScene != false
    }

    private var canEdit: Bool {
        if !isMainSceneActive {
            return focusedSceneNote != nil
        }
        guard sidebarStore.centerMode == .noteEditor else { return false }
        guard let active = appState.activeNote else { return false }
        return !active.isDeleted && appState.isNoteUnlocked(active.id)
    }

    private var effectiveMenuNote: Note? {
        if let focusedSceneNote {
            return focusedSceneNote
        }
        guard isMainSceneActive && sidebarStore.centerMode == .noteEditor,
              let active = appState.activeNote,
              !active.isDeleted,
              appState.isNoteUnlocked(active.id) else {
            return nil
        }
        return active
    }

    private var canPrintOrExportPDF: Bool {
        if !isMainSceneActive {
            return focusedSceneNote != nil
        }
        if sidebarStore.centerMode == .drawioStudio {
            return true
        }
        return focusedSceneNote != nil || canEdit
    }

    private var activeEditorController: EditorCommandController {
        focusedController ?? appState.editorCommandController
    }

    private var isDrawioCanvasFocused: Bool {
        drawioCanvasController.isCanvasFirstResponder
    }

    private var canFormat: Bool {
        focusedController != nil && !isDrawioCanvasFocused
    }

    private func sendFormat(_ command: EditorCommand) {
        guard !isDrawioCanvasFocused && AexusDrawioWKWebView.focusedController == nil else { return }
        activeEditorController.send(command)
    }

    var body: some Commands {
        // File -> New / Import / Export / Print
        CommandGroup(replacing: .newItem) {
            Button("Quick Open…") {
                appState.toggleQuickSwitcher()
            }
            .keyboardShortcut("o", modifiers: .command)

            Divider()

            Button("New Note") {
                _ = appState.createNewNote()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("New Quick Note") {
                appState.ensureQuickNoteReady()
                openWindow(id: "quick-note")
            }
            .keyboardShortcut("n", modifiers: [.control, .option, .command])

            Button("New Note from Template…") {
                sidebarStore.isTemplatePickerPresented = true
            }

            Divider()

            Button("New Folder") {
                _ = appState.createFolder(name: "New Folder")
            }
            .keyboardShortcut("n", modifiers: [.shift, .command])

            Button("New Smart Folder…") {
                appState.openNewSmartFolderSheet()
            }

            Divider()

            Button("Duplicate Note") {
                if let target = effectiveMenuNote {
                    appState.duplicateNote(noteId: target.id)
                }
            }
            .disabled(effectiveMenuNote == nil || (isMainSceneActive && isDrawioCanvasFocused))

            Button(sidebarStore.selectedDestination == .recentlyDeleted ? "Delete Permanently" : "Move to Trash") {
                appState.handleCommandDelete()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(!isMainSceneActive || !appState.canHandleCommandDelete)

            Button("Open Note in New Window") {
                if let target = effectiveMenuNote {
                    openWindow(id: "detached-note", value: target.id)
                } else if isMainSceneActive, let id = sidebarStore.selectedNoteId {
                    openWindow(id: "detached-note", value: id)
                }
            }
            .disabled(effectiveMenuNote == nil && (!isMainSceneActive || sidebarStore.centerMode != .noteEditor || sidebarStore.selectedNoteId == nil))

            Divider()

            Menu("Import") {
                Button("Import Files…") { appState.importFiles() }
                Button("Import Folder…") { appState.importFolder() }
            }

            Menu("Export") {
                ForEach(NoteExportFormat.allCases) { format in
                    Button(format.displayName) {
                        if let active = effectiveMenuNote {
                            appState.exportNote(active, format: format)
                        }
                    }
                    .disabled(effectiveMenuNote == nil || (isMainSceneActive && isDrawioCanvasFocused))
                }
                Divider()
                Button("Export All Notes as Markdown…") {
                    appState.exportAllMarkdown()
                }
            }

            Menu("Backup") {
                Button("Create Backup (.aexusbackup)…") { appState.createBackup() }
                Button("Restore Backup…") { appState.restoreBackup() }
            }

            Divider()

            Button("Attach File…") {
                sendFormat(.insertAttachment)
            }
            .disabled(!canFormat)

            Button("Close All Locked Notes") {
                appState.lockAllNotes()
            }
            .keyboardShortcut("l", modifiers: .command)
        }

        // File -> Print (⌘P)
        CommandGroup(replacing: .printItem) {
            Button("Print / Save as PDF…") {
                if !isMainSceneActive {
                    if let sceneNote = focusedSceneNote {
                        appState.printActiveNote(explicitNote: sceneNote)
                    }
                } else if sidebarStore.centerMode == .drawioStudio {
                    if !isDrawioCanvasFocused
                        && AexusDrawioWKWebView.focusedController == nil
                        && appState.drawioStore.isResponderInsideSplitStudio,
                       let sceneNote = focusedSceneNote {
                        appState.printActiveNote(explicitNote: sceneNote)
                    } else {
                        appState.drawioStore.canvasController.performCommand("exportPdf")
                    }
                } else if let sceneNote = focusedSceneNote {
                    appState.printActiveNote(explicitNote: sceneNote)
                } else {
                    appState.printActiveNote()
                }
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(!canPrintOrExportPDF)
        }

        // Edit -> Undo / Redo (⌘Z, ⇧⌘Z) — Draw.io -> native NSTextView in noteEditor -> WorkspaceStore only in databaseStudio
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                if let drawio = AexusDrawioWKWebView.focusedController {
                    guard !AexusDrawioWKWebView.isResponderComposingMarkedText else { return }
                    drawio.performCommand("undo")
                } else if let tv = NSApp.keyWindow?.firstResponder as? AppleNotesTextView {
                    tv.undo(nil)
                } else if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                    guard tv.isEditable && !tv.hasMarkedText() else { return }
                    tv.undoManager?.undo()
                } else if sidebarStore.centerMode == .mindmapStudio && appState.mindMapStore.canUndo {
                    appState.mindMapStore.undo()
                } else if sidebarStore.centerMode == .databaseStudio && appState.workspaceStore.canUndo {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        appState.workspaceStore.undoLastAction()
                    }
                } else {
                    NSApp.keyWindow?.undoManager?.undo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button("Redo") {
                if let drawio = AexusDrawioWKWebView.focusedController {
                    guard !AexusDrawioWKWebView.isResponderComposingMarkedText else { return }
                    drawio.performCommand("redo")
                } else if let tv = NSApp.keyWindow?.firstResponder as? AppleNotesTextView {
                    tv.redo(nil)
                } else if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                    guard tv.isEditable && !tv.hasMarkedText() else { return }
                    tv.undoManager?.redo()
                } else if sidebarStore.centerMode == .mindmapStudio && appState.mindMapStore.canRedo {
                    appState.mindMapStore.redo()
                } else if sidebarStore.centerMode == .databaseStudio && appState.workspaceStore.canRedo {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        appState.workspaceStore.redoLastAction()
                    }
                } else {
                    NSApp.keyWindow?.undoManager?.redo()
                }
            }
            .keyboardShortcut("z", modifiers: [.shift, .command])
        }

        // Edit -> Find Commands (⌘F, ⌥⌘F, ⇧⌘F)
        CommandGroup(after: .textEditing) {
            Divider()

            Button("Find in Note…") {
                if let drawio = AexusDrawioWKWebView.focusedController {
                    drawio.performCommand("find")
                } else if isMainSceneActive
                            && sidebarStore.centerMode == .drawioStudio
                            && !appState.drawioStore.isResponderInsideSplitStudio {
                    appState.drawioStore.canvasController.performCommand("find")
                } else {
                    activeEditorController.send(.openFind)
                }
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!(canFormat || (isMainSceneActive && sidebarStore.centerMode == .drawioStudio)))

            Button("Search Notes…") {
                appState.focusSearch(allNotesScope: false)
            }
            .keyboardShortcut("f", modifiers: [.option, .command])

            Button("Search All Notes…") {
                appState.focusSearch(allNotesScope: true)
            }
            .keyboardShortcut("f", modifiers: [.shift, .command])
        }

        // Format Menu (Apple Notes Sequoia exact shortcuts; isolated from focused Draw.io canvas)
        CommandMenu("Format") {
            Section("Paragraph Style") {
                Button("Title") { sendFormat(.title) }
                    .keyboardShortcut("t", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Heading") { sendFormat(.heading) }
                    .keyboardShortcut("h", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Subheading") { sendFormat(.subheading) }
                    .keyboardShortcut("j", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Body") { sendFormat(.body) }
                    .keyboardShortcut("b", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Monostyled") { sendFormat(.monostyled) }
                    .keyboardShortcut("m", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Block Quote") { sendFormat(.blockQuote) }
                    .keyboardShortcut("'", modifiers: .command)
                    .disabled(!canFormat)

                Divider()

                Button("Checklist") { sendFormat(.checklist) }
                    .keyboardShortcut("l", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Bulleted List") { sendFormat(.bulletList) }
                    .disabled(!canFormat)

                Button("Dashed List") { sendFormat(.dashedList) }
                    .disabled(!canFormat)

                Button("Numbered List") { sendFormat(.numberedList) }
                    .disabled(!canFormat)
            }

            Divider()

            Section("Font") {
                Button("Bold") { sendFormat(.bold) }
                    .keyboardShortcut("b", modifiers: .command)
                    .disabled(!canFormat)

                Button("Italic") { sendFormat(.italic) }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(!canFormat)

                Button("Underline") { sendFormat(.underline) }
                    .keyboardShortcut("u", modifiers: .command)
                    .disabled(!canFormat)

                Button("Strikethrough") { sendFormat(.strikethrough) }
                    .disabled(!canFormat)

                Button("Inline Code") { sendFormat(.inlineCode) }
                    .disabled(!canFormat)

                Divider()

                Button("Bigger") { sendFormat(.increaseFontSize) }
                    .disabled(!canFormat)

                Button("Smaller") { sendFormat(.decreaseFontSize) }
                    .disabled(!canFormat)

                Button("Reset Font Size") { sendFormat(.resetFontSize) }
                    .disabled(!canFormat)

                Menu("Highlight") {
                    ForEach(HighlightColor.allCases, id: \.self) { color in
                        Button(color.displayName) {
                            sendFormat(.highlight(color))
                        }
                    }
                    Divider()
                    Button("Remove Highlight") {
                        sendFormat(.highlight(nil))
                    }
                }
                .disabled(!canFormat)

                Menu("Text Color") {
                    ForEach(TextColorPreset.colorPresets) { preset in
                        Button(preset.name) {
                            sendFormat(.setTextColor(preset.hex))
                        }
                    }
                    Divider()
                    Button("Custom Color…") {
                        sendFormat(.showCustomColorPanel)
                    }
                    Button("Reset to Default") {
                        sendFormat(.setTextColor(nil))
                    }
                }
                .disabled(!canFormat)

                Button("Clear Formatting") { sendFormat(.clearFormatting) }
                    .disabled(!canFormat)
            }

            Divider()

            Section("Insert") {
                Button("Add Link…") {
                    if isDrawioCanvasFocused || AexusDrawioWKWebView.focusedController != nil {
                        drawioCanvasController.performCommand("editLink")
                        return
                    }
                    if let focused = focusedController, focused !== appState.editorCommandController {
                        focused.send(.insertLink(targetTitle: ""))
                    } else {
                        appState.isAddLinkSheetPresented = true
                    }
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(!(canFormat || isDrawioCanvasFocused))

                Button("Table") { sendFormat(.insertTable) }
                    .keyboardShortcut("t", modifiers: [.option, .command])
                    .disabled(!canFormat)

                Button("Inline Sketch") { sendFormat(.insertSketch) }
                    .disabled(!canFormat)

                Button("Audio Recording") { sendFormat(.insertAudio) }
                    .disabled(!canFormat)

                Button("LaTeX Equation") { sendFormat(.insertLaTeX(nil)) }
                    .disabled(!canFormat)

                Button("Horizontal Divider") { sendFormat(.insertDivider) }
                    .disabled(!canFormat)

                Divider()

                Button("Inline Database Block") {
                    sendFormat(.insertDatabase(.table))
                }
                .disabled(!canFormat)

                Button("Kanban Board Block") {
                    sendFormat(.insertDatabase(.board))
                }
                .disabled(!canFormat)

                Button("List Database Block") {
                    sendFormat(.insertDatabase(.list))
                }
                .disabled(!canFormat)
            }

            Divider()

            Menu("Checklist Actions") {
                Button("Check All") { sendFormat(.checkAll) }
                Button("Uncheck All") { sendFormat(.uncheckAll) }
                Button("Delete Checked Items") { sendFormat(.deleteChecked) }
            }
            .disabled(!canFormat)

            Menu("Outline & Indentation") {
                Button("Indent") { sendFormat(.indent) }
                Button("Outdent") { sendFormat(.outdent) }
                Button("Move Line Up") { sendFormat(.moveLineUp) }
                Button("Move Line Down") { sendFormat(.moveLineDown) }
                Divider()
                Button("Collapse All Headings") { sendFormat(.collapseAllHeadings) }
                Button("Expand All Headings") { sendFormat(.expandAllHeadings) }
            }
            .disabled(!canFormat)
        }

        // View Menu (⌘1/2/3/4, ⌥⌘S, ⌥⌘I, ⌥⌘D, ⌃1-6 Sidebar Tabs)
        CommandGroup(after: .sidebar) {
            Divider()

            Button("as List") {
                if sidebarStore.centerMode == .drawioStudio {
                    appState.drawioStore.canvasController.flushSnapshotNow()
                }
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .list
                if sidebarStore.activeSidebarTab == .drawio
                    || sidebarStore.activeSidebarTab == .study
                    || sidebarStore.activeSidebarTab == .workspace
                    || sidebarStore.activeSidebarTab == .mindmap {
                    sidebarStore.activeSidebarTab = .explorer
                }
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("as Gallery") {
                if sidebarStore.centerMode == .drawioStudio {
                    appState.drawioStore.canvasController.flushSnapshotNow()
                }
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .gallery
                if sidebarStore.activeSidebarTab == .drawio
                    || sidebarStore.activeSidebarTab == .study
                    || sidebarStore.activeSidebarTab == .workspace
                    || sidebarStore.activeSidebarTab == .mindmap {
                    sidebarStore.activeSidebarTab = .explorer
                }
            }
            .keyboardShortcut("2", modifiers: .command)

            Button("Show Attachments Browser") {
                if sidebarStore.centerMode == .drawioStudio {
                    appState.drawioStore.canvasController.flushSnapshotNow()
                }
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .attachments
            }
            .keyboardShortcut("3", modifiers: .command)

            Button("Show Knowledge Graph") {
                if sidebarStore.centerMode == .drawioStudio {
                    appState.drawioStore.canvasController.flushSnapshotNow()
                }
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .graph
            }
            .keyboardShortcut("4", modifiers: .command)

            Button("Draw.io Studio") {
                appState.openDrawioStudio()
            }
            .keyboardShortcut("5", modifiers: .command)

            Button("Study Studio") {
                appState.openStudyStudio()
            }
            .keyboardShortcut("6", modifiers: .command)

            Button("Pages & Databases") {
                appState.openBlockWorkspace()
            }
            .keyboardShortcut("7", modifiers: .command)

            Button("Mind Maps") {
                appState.openMindMapStudio()
            }
            .keyboardShortcut("8", modifiers: .command)

            Divider()

            Button("Zoom In") {
                appState.zoomIn()
            }
            .keyboardShortcut("=", modifiers: .command)

            Button("Zoom Out") {
                appState.zoomOut()
            }
            .keyboardShortcut("-", modifiers: .command)

            Button("Actual Size") {
                appState.resetZoom()
            }
            .keyboardShortcut("0", modifiers: .command)

            Divider()

            Button("Back") {
                appState.navigateBack()
            }
            .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
            .disabled(!sidebarStore.canNavigateBack)

            Button("Forward") {
                appState.navigateForward()
            }
            .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
            .disabled(!sidebarStore.canNavigateForward)

            Divider()

            Button("Toggle Sidebar") {
                appState.toggleSidebarPanel()
            }
            .keyboardShortcut("s", modifiers: [.option, .command])

            Button(appState.isInspectorVisible ? "Hide Inspector" : "Show Inspector") {
                appState.toggleInspector()
            }
            .keyboardShortcut("i", modifiers: [.option, .command])

            Button(appState.isFocusMode ? "Exit Focus Mode" : "Enter Focus Mode") {
                appState.toggleFocusMode()
            }
            .keyboardShortcut("d", modifiers: [.option, .command])

            Divider()

            Button("Explorer") {
                appState.selectSidebarTab(.explorer)
            }
            .keyboardShortcut("1", modifiers: .control)

            Button("Search") {
                appState.selectSidebarTab(.search)
            }
            .keyboardShortcut("2", modifiers: .control)

            Button("Tags & Smart Folders") {
                appState.selectSidebarTab(.tagsAndSmart)
            }
            .keyboardShortcut("3", modifiers: .control)

            Button("Attachments") {
                appState.selectSidebarTab(.attachments)
            }
            .keyboardShortcut("4", modifiers: .control)

            Button("Knowledge Graph") {
                appState.selectSidebarTab(.graph)
            }
            .keyboardShortcut("5", modifiers: .control)

            Button("Draw.io Studio") {
                appState.selectSidebarTab(.drawio)
            }
            .keyboardShortcut("7", modifiers: .control)

            Button("Recently Deleted") {
                appState.selectSidebarTab(.trash)
            }
            .keyboardShortcut("6", modifiers: .control)

            Button("Study Studio Panel") {
                appState.selectSidebarTab(.study)
            }
            .keyboardShortcut("8", modifiers: .control)

            Button("Pages & Databases Panel") {
                appState.selectSidebarTab(.workspace)
            }
            .keyboardShortcut("9", modifiers: .control)

            Button("Mind Maps Panel") {
                appState.selectSidebarTab(.mindmap)
            }
            .keyboardShortcut("0", modifiers: .control)
        }

        // Window Menu -> Float on Top & Quick Note
        CommandGroup(after: .windowArrangement) {
            Divider()

            Toggle("Float on Top", isOn: Binding(
                get: { windowManager.isKeyWindowFloating || (NSApp.keyWindow?.level == .floating) },
                set: { _ in
                    let isFloating = WindowManager.shared.toggleKeyWindowFloating()
                    appState.isMainWindowFloating = NSApp.mainWindow?.level == .floating
                    appState.showToast(
                        isFloating ? "Window floating on top" : "Float on Top disabled",
                        icon: isFloating ? "pin.fill" : "pin.slash"
                    )
                }
            ))

            Button("Show Quick Note") {
                appState.ensureQuickNoteReady()
                openWindow(id: "quick-note")
            }
        }
    }
}
