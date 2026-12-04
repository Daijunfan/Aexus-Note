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
        if WindowManager.isActivationSuppressed {
            let env = ProcessInfo.processInfo.environment
            let isOffscreenAudit = (env["AEXUS_AUDIT_DIR"]?.isEmpty == false)
                || (env["AEXUS_FUSION_AUDIT_DIR"]?.isEmpty == false)
                || (env["AEXUS_COMMERCIAL_AUDIT_DIR"]?.isEmpty == false)
                || env["XCTestConfigurationFilePath"] != nil
            NSApp.setActivationPolicy(isOffscreenAudit ? .prohibited : .accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        installZoomKeyMonitor()
        installTermSignalHandler()
    }

    public func applicationWillResignActive(_ notification: Notification) {
        appState?.flushPendingSaves()
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isAwaitingDrawioTerminationFlush else { return .terminateLater }
        guard let appState else { return .terminateNow }
        if let failure = NativeEditorFlush.capturePendingDocumentChanges() {
            recordTerminationFailure(failure)
            return .terminateCancel
        }
        let initial = appState.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        guard initial.isDrained else {
            recordTerminationFailure(NativeWriteBarrierError(outcome: initial).localizedDescription)
            return .terminateCancel
        }
        guard appState.drawioStore.isBootstrapped else { return .terminateNow }
        isAwaitingDrawioTerminationFlush = true
        // The checked canvas callback may be synchronous when no canvas is active.
        // Start it on the next main-queue turn, after returning terminateLater.
        DispatchQueue.main.async { [weak self, weak appState] in
            guard let self, let appState else {
                self?.isAwaitingDrawioTerminationFlush = false
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            appState.drawioStore.flushSnapshotForTermination { [weak self, weak appState] result in
                guard let self, let appState else {
                    self?.isAwaitingDrawioTerminationFlush = false
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                self.isAwaitingDrawioTerminationFlush = false
                if case .failure(let error) = result {
                    self.recordTerminationFailure(error.localizedDescription)
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                if let failure = NativeEditorFlush.capturePendingDocumentChanges() {
                    self.recordTerminationFailure(failure)
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                let final = appState.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
                guard final.isDrained else {
                    self.recordTerminationFailure(NativeWriteBarrierError(outcome: final).localizedDescription)
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    private func recordTerminationFailure(_ description: String) {
        // Keep failure observable without presenting a modal window during SIGTERM/update.
        NSLog("Aexus-Note retained pending changes; termination cancelled: %@", description)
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
        source.setEventHandler {
            // SIGTERM follows the same checked native/canvas durability path as ordinary Quit.
            NSApp.terminate(nil)
        }
        source.resume()
        termSignalSource = source
    }

    private func installZoomKeyMonitor() {
        guard zoomKeyMonitor == nil else { return }
        zoomKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            // Support ⌥⌘← / ⌥⌘→ Back / Forward alongside ⌘[ / ⌘]
            if flags == [.command, .option] && (event.keyCode == 123 || event.keyCode == 124) {
                guard let appState = self?.appState, NSApp.keyWindow?.attachedSheet == nil else { return event }
                if event.keyCode == 123 && appState.sidebarStore.canNavigateBack {
                    DispatchQueue.main.async { appState.navigateBack() }
                    return nil
                }
                if event.keyCode == 124 && appState.sidebarStore.canNavigateForward {
                    DispatchQueue.main.async { appState.navigateForward() }
                    return nil
                }
                return event
            }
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
                if let appState = self?.appState {
                    let isWorkspaceDatabaseActive: Bool = {
                        if appState.sidebarStore.centerMode == .databaseStudio { return true }
                        if appState.sidebarStore.centerMode == .blockWorkspace,
                           case .database = appState.blockWorkspaceStore.activeSurface {
                            return true
                        }
                        return false
                    }()
                    if isWorkspaceDatabaseActive {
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
                if let appState = self?.appState {
                    let isWorkspaceDatabaseActive: Bool = {
                        if appState.sidebarStore.centerMode == .databaseStudio { return true }
                        if appState.sidebarStore.centerMode == .blockWorkspace,
                           case .database = appState.blockWorkspaceStore.activeSurface {
                            return true
                        }
                        return false
                    }()
                    if isWorkspaceDatabaseActive, appState.workspaceStore.canRedo {
                        withAnimation(WorkspaceDesignTokens.microSpring) {
                            appState.workspaceStore.redoLastAction()
                        }
                        return nil
                    }
                }
                return event
            }
            // Match zoom shortcuts by BOTH physical keyCode (US/IME-safe) AND charactersIgnoringModifiers (non-US layouts).
            // Never swallow the event if `appState` is nil so SwiftUI Menu `.keyboardShortcut` can still handle it.
            let isZoomInKey = event.keyCode == 24 || event.keyCode == 69 || lowerChars == "=" || lowerChars == "+"
            let isZoomOutKey = event.keyCode == 27 || event.keyCode == 78 || lowerChars == "-" || lowerChars == "_"
            let isResetZoomKey = (!flags.contains(.shift) && (event.keyCode == 29 || lowerChars == "0")) || event.keyCode == 82

            if isZoomInKey {
                guard let appState = self?.appState else { return event }
                DispatchQueue.main.async {
                    appState.zoomIn()
                }
                return nil
            }
            if isZoomOutKey {
                guard let appState = self?.appState else { return event }
                DispatchQueue.main.async {
                    appState.zoomOut()
                }
                return nil
            }
            if isResetZoomKey {
                guard let appState = self?.appState else { return event }
                DispatchQueue.main.async {
                    appState.resetZoom()
                }
                return nil
            }

            switch event.keyCode {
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
                // 3. Main window file/folder/note selection -> Move to Trash (or Permanently Delete in Recently Deleted)
                let isSecondaryNoteWindow = (keyWindow.identifier?.rawValue == "aexus.secondaryNoteWindow")
                    || keyWindow.title.hasPrefix("Quick Note")
                    || keyWindow.title.hasPrefix("快速笔记")
                    || keyWindow.title == "Settings"
                    || keyWindow.title == "设置"
                if !isSecondaryNoteWindow && (keyWindow.title == "Aexus-Note" || keyWindow === NSApp.mainWindow),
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
        if let dir = ProcessInfo.processInfo.environment["AEXUS_APPSTATE_REGRESSION_REPORT_DIR"], !dir.isEmpty {
            AppStateRegressionRunner.run(outputDirectory: dir)
            Foundation.exit(0)
        }
        if let dir = ProcessInfo.processInfo.environment["AEXUS_FUSION_AUDIT_DIR"], !dir.isEmpty {
            OffscreenVisualAudit.runFusionAudit(outputDirectory: dir)
            Foundation.exit(0)
        }
        if let dir = ProcessInfo.processInfo.environment["AEXUS_COMMERCIAL_AUDIT_DIR"], !dir.isEmpty {
            OffscreenVisualAudit.runCommercialPolishAudit(outputDirectory: dir)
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
    @ObservedObject private var l10n = AexusLocalization.shared

    var body: some Scene {
        let _ = l10n.language

        // Primary 3-Pane Workspace Window
        WindowGroup("Aexus-Note", id: "main") {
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
        Window(L10n.t("快速笔记", "Quick Note"), id: "quick-note") {
            PreparedNoteBodyHost(appState: appState, noteID: appState.quickNoteId) { activeQuickNote, isPreparing in
                Group {
                    if isPreparing {
                        AexusTokens.canvasPaper
                    } else {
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
                    }
                }
            }
            .observeAexusLanguage()
            .preferredColorScheme(appState.preferredColorScheme)
            .tint(appState.accentColor)
            .frame(minWidth: 360, minHeight: 340)
            .onAppear {
                appDelegate.appState = appState
                appState.ensureQuickNoteReady()
            }
        }
        .defaultSize(width: 440, height: 520)

        // Detached Individual Note Windows (double-click or Open in New Window)
        WindowGroup(L10n.t("笔记", "Note"), id: "detached-note", for: UUID.self) { $noteId in
            PreparedNoteBodyHost(appState: appState, noteID: noteId) { preparedNote, isPreparing in
            Group {
                if let noteId, let current = preparedNote {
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
                } else if isPreparing {
                    AexusTokens.canvasPaper
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "note.text")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(appState.sidebarStore.accessibleAccentColor)
                        Text(L10n.t("未选择独立窗口笔记", "No Note Selected"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AexusTokens.primaryInk)
                        Button {
                            WindowManager.shared.bringMainWindowToFront()
                        } label: {
                            Text(L10n.t("返回主工作台", "Return to Main Window"))
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(AexusTokens.subtleControlFill, in: Capsule())
                                .foregroundStyle(AexusTokens.primaryInk)
                        }
                        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 999))
                        .aexusPointingHand()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AexusTokens.canvasPaper)
                }
            }
            }
            .observeAexusLanguage()
            .preferredColorScheme(appState.preferredColorScheme)
            .tint(appState.accentColor)
            .frame(minWidth: 420, minHeight: 380)
            .onAppear {
                appDelegate.appState = appState
            }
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
            .observeAexusLanguage()
            .preferredColorScheme(appState.preferredColorScheme)
            .tint(appState.accentColor)
        }
    }
}

// MARK: - Complete Native Apple Notes Menu Bar Commands

private struct AexusMenuCommands: Commands {
    @ObservedObject var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var pageLibraryStore: PageLibraryStore
    @ObservedObject private var drawioCanvasController: DrawioCanvasController
    @ObservedObject private var windowManager = WindowManager.shared
    @ObservedObject private var l10n = AexusLocalization.shared
    @FocusedValue(\.editorCommandController) private var focusedController: EditorCommandController?
    @FocusedValue(\.focusedSceneNote) private var focusedSceneNote: Note?
    @FocusedValue(\.isMainWorkspaceScene) private var isMainWorkspaceScene: Bool?
    @Environment(\.openWindow) private var openWindow

    init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._pageLibraryStore = ObservedObject(wrappedValue: appState.pageLibraryStore)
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

    private static func localizedHighlightName(_ color: HighlightColor) -> String {
        switch color {
        case .purple: return L10n.t("紫色", "Purple")
        case .pink: return L10n.t("粉色", "Pink")
        case .orange: return L10n.t("橙色", "Orange")
        case .mint: return L10n.t("薄荷绿", "Mint")
        case .blue: return L10n.t("蓝色", "Blue")
        }
    }

    private static func localizedTextColorName(_ preset: TextColorPreset) -> String {
        switch preset.name.lowercased() {
        case "red": return L10n.t("红色", "Red")
        case "orange": return L10n.t("橙色", "Orange")
        case "amber", "yellow": return L10n.t("琥珀黄", "Amber")
        case "green": return L10n.t("绿色", "Green")
        case "teal", "mint": return L10n.t("青色", "Teal")
        case "blue": return L10n.t("蓝色", "Blue")
        case "indigo": return L10n.t("靛蓝", "Indigo")
        case "purple": return L10n.t("紫色", "Purple")
        case "pink": return L10n.t("粉色", "Pink")
        case "brown": return L10n.t("棕色", "Brown")
        case "gray", "grey", "graphite": return L10n.t("灰色", "Gray")
        default: return preset.name
        }
    }

    var body: some Commands {
        let _ = l10n.language

        // File -> New / Import / Export / Print
        CommandGroup(replacing: .newItem) {
            Button(L10n.t("快速跳转…", "Quick Open…")) {
                appState.toggleQuickSwitcher()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(sidebarStore.isOnboardingPresented)

            Divider()

            Button(L10n.t("新建笔记", "New Note")) {
                let destination = sidebarStore.activeSidebarTab == .explorer && sidebarStore.explorerScope == .tree
                    ? appState.pageTreeCreationDestination : nil
                if sidebarStore.activeSidebarTab == .explorer && sidebarStore.explorerScope != .tree {
                    _ = appState.createNewNote()
                } else {
                    _ = appState.createPage(.notes, in: destination)
                }
            }
            .keyboardShortcut("n", modifiers: .command)

            Button(L10n.t("新建块页面", "New Block Page")) {
                let destination = sidebarStore.activeSidebarTab == .explorer && sidebarStore.explorerScope == .tree
                    ? appState.pageTreeCreationDestination : nil
                _ = appState.createPage(.notion, in: destination)
            }
            .keyboardShortcut("n", modifiers: [.option, .command])

            Button(L10n.t("新建快速笔记", "New Quick Note")) {
                guard appState.flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained,
                      appState.ensureQuickNoteReadyReportingSuccess() else { return }
                openWindow(id: "quick-note")
            }
            .keyboardShortcut("n", modifiers: [.control, .option, .command])

            Button(L10n.t("从模板新建笔记…", "New Note from Template…")) {
                sidebarStore.isTemplatePickerPresented = true
            }

            Divider()

            Button(L10n.t("新建文件夹", "New Folder")) {
                _ = appState.createFolderAndBeginInlineRename()
            }
            .keyboardShortcut("n", modifiers: [.shift, .command])

            Button(L10n.t("新建智能文件夹…", "New Smart Folder…")) {
                appState.openNewSmartFolderSheet()
            }

            Divider()

            Button(L10n.t("复制笔记副本", "Duplicate Note")) {
                if let target = effectiveMenuNote {
                    appState.duplicateNote(noteId: target.id)
                }
            }
            .disabled(effectiveMenuNote == nil || (isMainSceneActive && isDrawioCanvasFocused))

            Button(
                sidebarStore.selectedDestination == .recentlyDeleted
                    ? L10n.t("永久删除", "Delete Permanently")
                    : L10n.t("移到废纸篓", "Move to Trash")
            ) {
                appState.handleCommandDelete()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(!isMainSceneActive || !appState.canHandleCommandDelete)

            Button(L10n.t("在新窗口中打开笔记", "Open Note in New Window")) {
                if let target = effectiveMenuNote {
                    openWindow(id: "detached-note", value: target.id)
                } else if isMainSceneActive, let id = sidebarStore.selectedNoteId {
                    openWindow(id: "detached-note", value: id)
                }
            }
            .disabled(effectiveMenuNote == nil && (!isMainSceneActive || sidebarStore.centerMode != .noteEditor || sidebarStore.selectedNoteId == nil))

            Divider()

            Menu(L10n.t("导入", "Import")) {
                Button(L10n.t("导入文件…", "Import Files…")) { appState.importFiles() }
                Button(L10n.t("导入文件夹…", "Import Folder…")) { appState.importFolder() }
            }

            Menu(L10n.t("导出", "Export")) {
                ForEach(NoteExportFormat.allCases) { format in
                    Button(format.displayName) {
                        if let active = effectiveMenuNote {
                            appState.exportNote(active, format: format)
                        }
                    }
                    .disabled(effectiveMenuNote == nil || (isMainSceneActive && isDrawioCanvasFocused))
                }
                Divider()
                Button(L10n.t("导出全部笔记为 Markdown…", "Export All Notes as Markdown…")) {
                    appState.exportAllMarkdown()
                }
            }

            Menu(L10n.t("备份", "Backup")) {
                Button(L10n.t("创建备份 (.aexusbackup)…", "Create Backup (.aexusbackup)…")) { appState.createBackup() }
                Button(L10n.t("恢复备份…", "Restore Backup…")) { appState.restoreBackup() }
            }

            Divider()

            Button(L10n.t("添加附件…", "Attach File…")) {
                sendFormat(.insertAttachment)
            }
            .disabled(!canFormat)

            Button(L10n.t("锁定全部加密笔记", "Close All Locked Notes")) {
                appState.lockAllNotes()
            }
            .keyboardShortcut("l", modifiers: .command)
        }

        // File -> Print (⌘P)
        CommandGroup(replacing: .printItem) {
            Button(L10n.t("打印 / 存储为 PDF…", "Print / Save as PDF…")) {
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

        // Edit -> Undo / Redo (⌘Z, ⇧⌘Z)
        CommandGroup(replacing: .undoRedo) {
            let isWorkspaceDatabaseActive: Bool = {
                if sidebarStore.centerMode == .databaseStudio { return true }
                if sidebarStore.centerMode == .blockWorkspace,
                   case .database = appState.blockWorkspaceStore.activeSurface {
                    return true
                }
                return false
            }()

            Button(L10n.t("撤销", "Undo")) {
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
                } else if isWorkspaceDatabaseActive && appState.workspaceStore.canUndo {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        appState.workspaceStore.undoLastAction()
                    }
                } else {
                    NSApp.keyWindow?.undoManager?.undo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button(L10n.t("重做", "Redo")) {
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
                } else if isWorkspaceDatabaseActive && appState.workspaceStore.canRedo {
                    withAnimation(WorkspaceDesignTokens.microSpring) {
                        appState.workspaceStore.redoLastAction()
                    }
                } else {
                    NSApp.keyWindow?.undoManager?.redo()
                }
            }
            .keyboardShortcut("z", modifiers: [.shift, .command])
        }

        // Edit -> Find & Global Omni-Search Commands (⌘K, ⌘F, ⌥⌘F, ⇧⌘F)
        CommandGroup(after: .textEditing) {
            Divider()

            Button(L10n.t("全局搜索…", "Global Search…")) {
                if (isDrawioCanvasFocused || AexusDrawioWKWebView.focusedController != nil),
                   drawioCanvasController.selectionCount > 0 {
                    drawioCanvasController.performCommand("editLink")
                    return
                }
                if canFormat,
                   let tv = NSApp.keyWindow?.firstResponder as? NSTextView,
                   tv.isEditable,
                   tv.selectedRange().length > 0 {
                    if let focused = focusedController, focused !== appState.editorCommandController {
                        focused.send(.insertLink(targetTitle: ""))
                    } else {
                        appState.isAddLinkSheetPresented = true
                    }
                    return
                }
                appState.toggleGlobalSearch()
            }
            .keyboardShortcut("k", modifiers: .command)
            .disabled(sidebarStore.isOnboardingPresented)

            Button(L10n.t("在笔记中查找…", "Find in Note…")) {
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

            Button(L10n.t("搜索笔记…", "Search Notes…")) {
                appState.focusSearch(allNotesScope: false)
            }
            .keyboardShortcut("f", modifiers: [.option, .command])
            .disabled(sidebarStore.isOnboardingPresented)

            Button(L10n.t("搜索全部内容…", "Search Everything…")) {
                appState.focusSearch(allNotesScope: true)
            }
            .keyboardShortcut("f", modifiers: [.shift, .command])
            .disabled(sidebarStore.isOnboardingPresented)
        }

        // Format Menu
        CommandMenu(L10n.t("格式", "Format")) {
            Section(L10n.t("段落样式", "Paragraph Style")) {
                Button(L10n.t("标题", "Title")) { sendFormat(.title) }
                    .keyboardShortcut("t", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button(L10n.t("一级标题", "Heading")) { sendFormat(.heading) }
                    .keyboardShortcut("h", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button(L10n.t("二级标题", "Subheading")) { sendFormat(.subheading) }
                    .keyboardShortcut("j", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button(L10n.t("正文", "Body")) { sendFormat(.body) }
                    .keyboardShortcut("b", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button(L10n.t("等宽文本", "Monostyled")) { sendFormat(.monostyled) }
                    .keyboardShortcut("m", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button(L10n.t("引用", "Block Quote")) { sendFormat(.blockQuote) }
                    .keyboardShortcut("'", modifiers: .command)
                    .disabled(!canFormat)

                Divider()

                Button(L10n.t("核对清单", "Checklist")) { sendFormat(.checklist) }
                    .keyboardShortcut("l", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button(L10n.t("项目符号列表", "Bulleted List")) { sendFormat(.bulletList) }
                    .disabled(!canFormat)

                Button(L10n.t("短横线列表", "Dashed List")) { sendFormat(.dashedList) }
                    .disabled(!canFormat)

                Button(L10n.t("编号列表", "Numbered List")) { sendFormat(.numberedList) }
                    .disabled(!canFormat)
            }

            Divider()

            Section(L10n.t("字体", "Font")) {
                Button(L10n.t("粗体", "Bold")) { sendFormat(.bold) }
                    .keyboardShortcut("b", modifiers: .command)
                    .disabled(!canFormat)

                Button(L10n.t("斜体", "Italic")) { sendFormat(.italic) }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(!canFormat)

                Button(L10n.t("下划线", "Underline")) { sendFormat(.underline) }
                    .keyboardShortcut("u", modifiers: .command)
                    .disabled(!canFormat)

                Button(L10n.t("删除线", "Strikethrough")) { sendFormat(.strikethrough) }
                    .disabled(!canFormat)

                Button(L10n.t("行内代码", "Inline Code")) { sendFormat(.inlineCode) }
                    .disabled(!canFormat)

                Divider()

                Button(L10n.t("增大字号", "Bigger")) { sendFormat(.increaseFontSize) }
                    .disabled(!canFormat)

                Button(L10n.t("减小字号", "Smaller")) { sendFormat(.decreaseFontSize) }
                    .disabled(!canFormat)

                Button(L10n.t("重置字号", "Reset Font Size")) { sendFormat(.resetFontSize) }
                    .disabled(!canFormat)

                Menu(L10n.t("高亮", "Highlight")) {
                    ForEach(HighlightColor.allCases, id: \.self) { color in
                        Button(Self.localizedHighlightName(color)) {
                            sendFormat(.highlight(color))
                        }
                    }
                    Divider()
                    Button(L10n.t("移除高亮", "Remove Highlight")) {
                        sendFormat(.highlight(nil))
                    }
                }
                .disabled(!canFormat)

                Menu(L10n.t("文字颜色", "Text Color")) {
                    ForEach(TextColorPreset.colorPresets) { preset in
                        Button(Self.localizedTextColorName(preset)) {
                            sendFormat(.setTextColor(preset.hex))
                        }
                    }
                    Divider()
                    Button(L10n.t("自定颜色…", "Custom Color…")) {
                        sendFormat(.showCustomColorPanel)
                    }
                    Button(L10n.t("恢复默认颜色", "Reset to Default")) {
                        sendFormat(.setTextColor(nil))
                    }
                }
                .disabled(!canFormat)

                Button(L10n.t("清除格式", "Clear Formatting")) { sendFormat(.clearFormatting) }
                    .disabled(!canFormat)
            }

            Divider()

            Section(L10n.t("插入", "Insert")) {
                Button(L10n.t("添加链接…", "Add Link…")) {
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
                .keyboardShortcut("k", modifiers: [.option, .command])
                .disabled(!(canFormat || isDrawioCanvasFocused))

                Button(L10n.t("表格", "Table")) { sendFormat(.insertTable) }
                    .keyboardShortcut("t", modifiers: [.option, .command])
                    .disabled(!canFormat)

                Button(L10n.t("手绘草图", "Inline Sketch")) { sendFormat(.insertSketch) }
                    .disabled(!canFormat)

                Button(L10n.t("语音录制", "Audio Recording")) { sendFormat(.insertAudio) }
                    .disabled(!canFormat)

                Button(L10n.t("LaTeX 公式", "LaTeX Equation")) { sendFormat(.insertLaTeX(nil)) }
                    .disabled(!canFormat)

                Button(L10n.t("分隔线", "Horizontal Divider")) { sendFormat(.insertDivider) }
                    .disabled(!canFormat)

                Divider()

                Button(L10n.t("嵌入数据表", "Inline Database Block")) {
                    sendFormat(.insertDatabase(.table))
                }
                .disabled(!canFormat)

                Button(L10n.t("嵌入看板块", "Kanban Board Block")) {
                    sendFormat(.insertDatabase(.board))
                }
                .disabled(!canFormat)

                Button(L10n.t("嵌入列表数据库", "List Database Block")) {
                    sendFormat(.insertDatabase(.list))
                }
                .disabled(!canFormat)
            }

            Divider()

            Menu(L10n.t("清单操作", "Checklist Actions")) {
                Button(L10n.t("全部勾选", "Check All")) { sendFormat(.checkAll) }
                Button(L10n.t("全部取消勾选", "Uncheck All")) { sendFormat(.uncheckAll) }
                Button(L10n.t("删除已勾选项目", "Delete Checked Items")) { sendFormat(.deleteChecked) }
            }
            .disabled(!canFormat)

            Menu(L10n.t("大纲与缩进", "Outline & Indentation")) {
                Button(L10n.t("增加缩进", "Indent")) { sendFormat(.indent) }
                Button(L10n.t("减少缩进", "Outdent")) { sendFormat(.outdent) }
                Button(L10n.t("上移一行", "Move Line Up")) { sendFormat(.moveLineUp) }
                Button(L10n.t("下移一行", "Move Line Down")) { sendFormat(.moveLineDown) }
                Divider()
                Button(L10n.t("折叠全部标题", "Collapse All Headings")) { sendFormat(.collapseAllHeadings) }
                Button(L10n.t("展开全部标题", "Expand All Headings")) { sendFormat(.expandAllHeadings) }
            }
            .disabled(!canFormat)
        }

        // View Menu (⌘1/2/3/4/5/6/7/8, ⌘[/⌘], ⌥⌘S, ⌥⌘I, ⌥⌘D, Language Switcher)
        CommandGroup(after: .sidebar) {
            Divider()

            Button(L10n.t("列表视图", "as List")) {
                if sidebarStore.centerMode == .drawioStudio {
                    appState.drawioStore.canvasController.flushSnapshotNow()
                }
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .list
                if sidebarStore.activeSidebarTab == .drawio
                    || sidebarStore.activeSidebarTab == .study
                    || sidebarStore.activeSidebarTab == .workspace
                    || sidebarStore.activeSidebarTab == .mindmap
                    || sidebarStore.activeSidebarTab == .graph {
                    sidebarStore.activeSidebarTab = .explorer
                }
            }
            .keyboardShortcut("1", modifiers: .command)

            Button(L10n.t("画廊视图", "as Gallery")) {
                if sidebarStore.centerMode == .drawioStudio {
                    appState.drawioStore.canvasController.flushSnapshotNow()
                }
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .gallery
                if sidebarStore.activeSidebarTab == .drawio
                    || sidebarStore.activeSidebarTab == .study
                    || sidebarStore.activeSidebarTab == .workspace
                    || sidebarStore.activeSidebarTab == .mindmap
                    || sidebarStore.activeSidebarTab == .graph {
                    sidebarStore.activeSidebarTab = .explorer
                }
            }
            .keyboardShortcut("2", modifiers: .command)

            Button(L10n.t("附件中心", "Show Attachments Browser")) {
                if sidebarStore.centerMode == .drawioStudio {
                    appState.drawioStore.canvasController.flushSnapshotNow()
                }
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .attachments
            }
            .keyboardShortcut("3", modifiers: .command)

            Divider()

            Button(L10n.t("超级阅读器 (Reader)", "Super Reader (Reader)")) {
                appState.openStudyStudio()
            }
            .keyboardShortcut("6", modifiers: .command)

            Button(L10n.t("页面与数据库", "Pages & Databases")) {
                appState.openBlockWorkspace()
            }
            .keyboardShortcut("7", modifiers: .command)

            Button(L10n.t("Pad · 思维导图", "Pad · Mind Map")) {
                appState.openMindMapStudio()
            }
            .keyboardShortcut("8", modifiers: .command)

            Button(L10n.t("Pad · 节点流图", "Pad · Node Flow")) {
                appState.openDrawioStudio()
            }
            .keyboardShortcut("5", modifiers: .command)

            Button(L10n.t("Pad · 笔记拓扑", "Pad · Note Topology")) {
                appState.openNoteTopologyStudio()
            }
            .keyboardShortcut("4", modifiers: .command)

            Divider()

            Button(L10n.t("放大", "Zoom In")) {
                appState.zoomIn()
            }
            .keyboardShortcut("=", modifiers: .command)

            Button(L10n.t("缩小", "Zoom Out")) {
                appState.zoomOut()
            }
            .keyboardShortcut("-", modifiers: .command)

            Button(L10n.t("实际大小", "Actual Size")) {
                appState.resetZoom()
            }
            .keyboardShortcut("0", modifiers: .command)

            Divider()

            Button(
                sidebarStore.activeDiagramReturnTarget.map { target in
                    L10n.t("返回节点流图 · \(target.displayLabel)", "Back to Node Flow · \(target.displayLabel)")
                } ?? L10n.t("返回", "Back")
            ) {
                appState.navigateBack()
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!sidebarStore.canNavigateBack)

            Button(L10n.t("前进", "Forward")) {
                appState.navigateForward()
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(!sidebarStore.canNavigateForward)

            Divider()

            Button(L10n.t("切换侧边栏", "Toggle Sidebar")) {
                appState.toggleSidebarPanel()
            }
            .keyboardShortcut("s", modifiers: [.option, .command])

            Button(
                appState.isInspectorVisible
                    ? L10n.t("隐藏右侧检查器", "Hide Inspector")
                    : L10n.t("显示右侧检查器", "Show Inspector")
            ) {
                appState.toggleInspector()
            }
            .keyboardShortcut("i", modifiers: [.option, .command])

            Button(
                appState.isFocusMode
                    ? L10n.t("退出专注模式", "Exit Focus Mode")
                    : L10n.t("进入专注模式", "Enter Focus Mode")
            ) {
                appState.toggleFocusMode()
            }
            .keyboardShortcut("d", modifiers: [.option, .command])

            Divider()

            Menu(L10n.t("语言 / Language", "Language / 语言")) {
                ForEach(AppLanguage.allCases) { lang in
                    Button {
                        l10n.setLanguage(lang)
                    } label: {
                        if l10n.language == lang {
                            Label(lang.displayName, systemImage: "checkmark")
                        } else {
                            Text(lang.displayName)
                        }
                    }
                }
            }

            Divider()

            Button(L10n.t("Notes · 笔记与页面", "Notes & Pages")) {
                appState.selectSidebarTab(.explorer)
            }
            .keyboardShortcut("1", modifiers: .control)

            Button(L10n.t("标签与智能文件夹", "Tags & Smart Folders")) {
                appState.selectSidebarTab(.tagsAndSmart)
            }
            .keyboardShortcut("3", modifiers: .control)

            Button(L10n.t("附件中心", "Attachments")) {
                appState.selectSidebarTab(.attachments)
            }
            .keyboardShortcut("4", modifiers: .control)

            Button(L10n.t("最近删除", "Recently Deleted")) {
                appState.selectSidebarTab(.trash)
            }
            .keyboardShortcut("6", modifiers: .control)
        }

        // Window Menu -> Float on Top & Quick Note
        CommandGroup(after: .windowArrangement) {
            Divider()

            Toggle(L10n.t("窗口置顶", "Float on Top"), isOn: Binding(
                get: { windowManager.isKeyWindowFloating || (NSApp.keyWindow?.level == .floating) },
                set: { _ in
                    let isFloating = WindowManager.shared.toggleKeyWindowFloating()
                    appState.isMainWindowFloating = NSApp.mainWindow?.level == .floating
                    appState.showToast(
                        isFloating
                            ? L10n.t("窗口已置顶显示", "Window floating on top")
                            : L10n.t("已取消窗口置顶", "Float on Top disabled"),
                        icon: isFloating ? "pin.fill" : "pin.slash"
                    )
                }
            ))

            Button(L10n.t("显示快速笔记窗口", "Show Quick Note")) {
                guard appState.flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained,
                      appState.ensureQuickNoteReadyReportingSuccess() else { return }
                openWindow(id: "quick-note")
            }
        }

        // Help Menu -> Interactive Welcome Guide, Keyboard Shortcuts (`⌘/`), & Sample Workspace
        CommandGroup(replacing: .help) {
            Button(L10n.t("欢迎与交互功能导览…", "Welcome & Interactive Tour…")) {
                appState.presentOnboarding()
            }

            Button(L10n.t("快捷键速查…", "Keyboard Shortcuts…")) {
                appState.toggleShortcutCheatSheet()
            }
            .keyboardShortcut("/", modifiers: .command)

            Divider()

            Button(L10n.t("载入全功能示例工作区", "Load Showcase Sample Workspace")) {
                appState.seedFullShowcaseWorkspace()
            }
        }
    }
}
