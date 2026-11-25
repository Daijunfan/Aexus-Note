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

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        installZoomKeyMonitor()
        installTermSignalHandler()
    }

    public func applicationWillResignActive(_ notification: Notification) {
        appState?.flushPendingSaves()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let monitor = zoomKeyMonitor {
            NSEvent.removeMonitor(monitor)
            zoomKeyMonitor = nil
        }
        termSignalSource?.cancel()
        termSignalSource = nil
        appState?.flushPendingSaves()
    }

    /// Ensures external `SIGTERM` (e.g. from update/install scripts) flushes all pending edits to SQLite before exiting.
    private func installTermSignalHandler() {
        guard termSignalSource == nil else { return }
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { [weak self] in
            self?.appState?.flushPendingSaves()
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
            // Intercept ⌘Z / ⇧⌘Z / ⌘Y (Undo/Redo across English, Chinese IME, and non-QWERTY layouts),
            // ⌘+/⌘=/⌘-/⌘0 (selected-text font resize when text is selected, otherwise global/diagram zoom),
            // and ⌘⌫ / ⌘⌦ (native Finder/Notes file & folder Move to Trash when not typing in a text field/editor).
            let lowerChars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if (lowerChars == "z" || (lowerChars.isEmpty && event.keyCode == 6))
                && (flags == [.command] || flags == [.command, .shift]) {
                guard let keyWindow = NSApp.keyWindow,
                      keyWindow.attachedSheet == nil,
                      let textView = keyWindow.firstResponder as? NSTextView,
                      textView.isEditable,
                      !textView.hasMarkedText() else {
                    return event
                }
                if flags.contains(.shift) {
                    if let appleTV = textView as? AppleNotesTextView {
                        appleTV.redo(nil)
                    } else {
                        textView.undoManager?.redo()
                    }
                } else {
                    if let appleTV = textView as? AppleNotesTextView {
                        appleTV.undo(nil)
                    } else {
                        textView.undoManager?.undo()
                    }
                }
                return nil
            }
            if (lowerChars == "y" || (lowerChars.isEmpty && event.keyCode == 16))
                && flags == [.command] {
                guard let keyWindow = NSApp.keyWindow,
                      keyWindow.attachedSheet == nil,
                      let textView = keyWindow.firstResponder as? NSTextView,
                      textView.isEditable,
                      !textView.hasMarkedText() else {
                    return event
                }
                if let appleTV = textView as? AppleNotesTextView {
                    appleTV.redo(nil)
                } else {
                    textView.undoManager?.redo()
                }
                return nil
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
                let keyTitle = keyWindow.title
                if keyTitle != "Quick Note" && keyTitle != "Note",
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
                onChecklistToggled: { noteId, checklistId, checked in
                    appState.handleEditorChecklistToggled(
                        noteId: noteId,
                        checklistItemId: checklistId,
                        isCompleted: checked
                    )
                },
                onSendChecklistToReminders: { noteId, checklistId, title, checked in
                    appState.handleSendChecklistToReminders(
                        noteId: noteId,
                        checklistItemId: checklistId,
                        title: title,
                        isCompleted: checked
                    )
                },
                databaseBlockBuilder: { dbId, preferredView, onDelete, onUpdate in
                    let isReadOnly = activeQuickNote?.isDeleted == true
                    return AnyView(
                        InlineDatabaseBlockView(
                            store: appState.workspaceStore,
                            databaseId: dbId,
                            preferredViewType: preferredView,
                            availableNotes: appState.availableNoteTuples,
                            accentColor: appState.sidebarStore.accessibleAccentColor,
                            onOpenFullStudio: { targetDbId, viewType in
                                appState.openWorkspaceStudio(databaseId: targetDbId, viewType: viewType)
                                WindowManager.shared.bringMainWindowToFront()
                            },
                            onDeleteBlock: isReadOnly ? nil : onDelete,
                            onUpdateBlock: isReadOnly ? nil : onUpdate
                        )
                    )
                },
                onRequestInsertDatabase: { noteId, viewType, controller in
                    appState.insertInlineDatabaseBlock(
                        into: noteId,
                        preferredViewType: viewType,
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
                        onChecklistToggled: { targetNoteId, checklistId, checked in
                            appState.handleEditorChecklistToggled(
                                noteId: targetNoteId,
                                checklistItemId: checklistId,
                                isCompleted: checked
                            )
                        },
                        onSendChecklistToReminders: { targetNoteId, checklistId, title, checked in
                            appState.handleSendChecklistToReminders(
                                noteId: targetNoteId,
                                checklistItemId: checklistId,
                                title: title,
                                isCompleted: checked
                            )
                        },
                        databaseBlockBuilder: { dbId, preferredView, onDelete, onUpdate in
                            AnyView(
                                InlineDatabaseBlockView(
                                    store: appState.workspaceStore,
                                    databaseId: dbId,
                                    preferredViewType: preferredView,
                                    availableNotes: appState.availableNoteTuples,
                                    accentColor: appState.sidebarStore.accessibleAccentColor,
                                    onOpenFullStudio: { targetDbId, viewType in
                                        appState.openWorkspaceStudio(databaseId: targetDbId, viewType: viewType)
                                        WindowManager.shared.bringMainWindowToFront()
                                    },
                                    onDeleteBlock: current.isDeleted ? nil : onDelete,
                                    onUpdateBlock: current.isDeleted ? nil : onUpdate
                                )
                            )
                        },
                        onRequestInsertDatabase: { targetNoteId, viewType, controller in
                            appState.insertInlineDatabaseBlock(
                                into: targetNoteId,
                                preferredViewType: viewType,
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
    @ObservedObject private var windowManager = WindowManager.shared
    @FocusedValue(\.editorCommandController) private var focusedController: EditorCommandController?
    @Environment(\.openWindow) private var openWindow

    init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var canEdit: Bool {
        guard sidebarStore.centerMode == .noteEditor else { return false }
        guard let active = appState.activeNote else { return false }
        return !active.isDeleted && appState.isNoteUnlocked(active.id)
    }

    private var activeEditorController: EditorCommandController {
        focusedController ?? appState.editorCommandController
    }

    private var canFormat: Bool {
        focusedController != nil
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
                if let id = sidebarStore.selectedNoteId {
                    appState.duplicateNote(noteId: id)
                }
            }
            .disabled(!canEdit)

            Button(sidebarStore.selectedDestination == .recentlyDeleted ? "Delete Permanently" : "Move to Trash") {
                appState.handleCommandDelete()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(!appState.canHandleCommandDelete)

            Button("Open Note in New Window") {
                if let id = sidebarStore.selectedNoteId {
                    openWindow(id: "detached-note", value: id)
                }
            }
            .disabled(sidebarStore.centerMode == .databaseStudio || sidebarStore.selectedNoteId == nil)

            Divider()

            Menu("Import") {
                Button("Import Files…") { appState.importFiles() }
                Button("Import Folder…") { appState.importFolder() }
            }

            Menu("Export") {
                ForEach(NoteExportFormat.allCases) { format in
                    Button(format.displayName) {
                        if let active = appState.activeNote {
                            appState.exportNote(active, format: format)
                        }
                    }
                    .disabled(!canEdit)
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
                appState.attachFilesFromPanelToActiveNote()
            }
            .disabled(!canEdit)

            Button("Close All Locked Notes") {
                appState.lockAllNotes()
            }
            .keyboardShortcut("l", modifiers: .command)
        }

        // File -> Print (⌘P)
        CommandGroup(replacing: .printItem) {
            Button("Print / Save as PDF…") {
                appState.printActiveNote()
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(!canEdit)
        }

        // Edit -> Undo / Redo (⌘Z, ⇧⌘Z, ⌘Y) wired directly to active AppleNotesTextView / NSTextView / window responder
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                if let tv = NSApp.keyWindow?.firstResponder as? AppleNotesTextView {
                    tv.undo(nil)
                } else if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                    if tv.isEditable && !tv.hasMarkedText() {
                        tv.undoManager?.undo()
                    }
                } else {
                    NSApp.keyWindow?.undoManager?.undo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button("Redo") {
                if let tv = NSApp.keyWindow?.firstResponder as? AppleNotesTextView {
                    tv.redo(nil)
                } else if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                    if tv.isEditable && !tv.hasMarkedText() {
                        tv.undoManager?.redo()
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
                activeEditorController.send(.openFind)
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!canFormat)

            Button("Search Notes…") {
                appState.focusSearch(allNotesScope: false)
            }
            .keyboardShortcut("f", modifiers: [.option, .command])

            Button("Search All Notes…") {
                appState.focusSearch(allNotesScope: true)
            }
            .keyboardShortcut("f", modifiers: [.shift, .command])
        }

        // Format Menu (Apple Notes Sequoia exact shortcuts)
        CommandMenu("Format") {
            Section("Paragraph Style") {
                Button("Title") { activeEditorController.send(.title) }
                    .keyboardShortcut("t", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Heading") { activeEditorController.send(.heading) }
                    .keyboardShortcut("h", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Subheading") { activeEditorController.send(.subheading) }
                    .keyboardShortcut("j", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Body") { activeEditorController.send(.body) }
                    .keyboardShortcut("b", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Monostyled") { activeEditorController.send(.monostyled) }
                    .keyboardShortcut("m", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Block Quote") { activeEditorController.send(.blockQuote) }
                    .keyboardShortcut("'", modifiers: .command)
                    .disabled(!canFormat)

                Divider()

                Button("Checklist") { activeEditorController.send(.checklist) }
                    .keyboardShortcut("l", modifiers: [.shift, .command])
                    .disabled(!canFormat)

                Button("Bulleted List") { activeEditorController.send(.bulletList) }
                    .disabled(!canFormat)

                Button("Dashed List") { activeEditorController.send(.dashedList) }
                    .disabled(!canFormat)

                Button("Numbered List") { activeEditorController.send(.numberedList) }
                    .disabled(!canFormat)
            }

            Divider()

            Section("Font") {
                Button("Bold") { activeEditorController.send(.bold) }
                    .keyboardShortcut("b", modifiers: .command)
                    .disabled(!canFormat)

                Button("Italic") { activeEditorController.send(.italic) }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(!canFormat)

                Button("Underline") { activeEditorController.send(.underline) }
                    .keyboardShortcut("u", modifiers: .command)
                    .disabled(!canFormat)

                Button("Strikethrough") { activeEditorController.send(.strikethrough) }
                    .disabled(!canFormat)

                Button("Inline Code") { activeEditorController.send(.inlineCode) }
                    .disabled(!canFormat)

                Divider()

                Button("Bigger") { activeEditorController.send(.increaseFontSize) }
                    .disabled(!canFormat)

                Button("Smaller") { activeEditorController.send(.decreaseFontSize) }
                    .disabled(!canFormat)

                Button("Reset Font Size") { activeEditorController.send(.resetFontSize) }
                    .disabled(!canFormat)

                Menu("Highlight") {
                    ForEach(HighlightColor.allCases, id: \.self) { color in
                        Button(color.displayName) {
                            activeEditorController.send(.highlight(color))
                        }
                    }
                    Divider()
                    Button("Remove Highlight") {
                        activeEditorController.send(.highlight(nil))
                    }
                }
                .disabled(!canFormat)

                Menu("Text Color") {
                    ForEach(TextColorPreset.colorPresets) { preset in
                        Button(preset.name) {
                            activeEditorController.send(.setTextColor(preset.hex))
                        }
                    }
                    Divider()
                    Button("Custom Color…") {
                        activeEditorController.send(.showCustomColorPanel)
                    }
                    Button("Reset to Default") {
                        activeEditorController.send(.setTextColor(nil))
                    }
                }
                .disabled(!canFormat)

                Button("Clear Formatting") { activeEditorController.send(.clearFormatting) }
                    .disabled(!canFormat)
            }

            Divider()

            Section("Insert") {
                Button("Add Link…") {
                    if let focused = focusedController, focused !== appState.editorCommandController {
                        focused.send(.insertLink(targetTitle: ""))
                    } else {
                        appState.isAddLinkSheetPresented = true
                    }
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(!canFormat)

                Button("Table") { activeEditorController.send(.insertTable) }
                    .keyboardShortcut("t", modifiers: [.option, .command])
                    .disabled(!canFormat)

                Button("Inline Sketch") { activeEditorController.send(.insertSketch) }
                    .disabled(!canFormat)

                Button("Audio Recording") { activeEditorController.send(.insertAudio) }
                    .disabled(!canFormat)

                Button("LaTeX Equation") { activeEditorController.send(.insertLaTeX(nil)) }
                    .disabled(!canFormat)

                Button("Horizontal Divider") { activeEditorController.send(.insertDivider) }
                    .disabled(!canFormat)

                Divider()

                Button("Inline Database Block") {
                    activeEditorController.send(.insertDatabase(.table))
                }
                .disabled(!canFormat)

                Button("Kanban Board Block") {
                    activeEditorController.send(.insertDatabase(.board))
                }
                .disabled(!canFormat)

                Button("Reminders Block") {
                    activeEditorController.send(.insertDatabase(.reminders))
                }
                .disabled(!canFormat)
            }

            Divider()

            Menu("Checklist Actions") {
                Button("Check All") { activeEditorController.send(.checkAll) }
                Button("Uncheck All") { activeEditorController.send(.uncheckAll) }
                Button("Delete Checked Items") { activeEditorController.send(.deleteChecked) }
                Divider()
                Button("Send to Reminders & Board") { activeEditorController.send(.sendChecklistToReminders) }
            }
            .disabled(!canFormat)

            Menu("Outline & Indentation") {
                Button("Indent") { activeEditorController.send(.indent) }
                Button("Outdent") { activeEditorController.send(.outdent) }
                Button("Move Line Up") { activeEditorController.send(.moveLineUp) }
                Button("Move Line Down") { activeEditorController.send(.moveLineDown) }
                Divider()
                Button("Collapse All Headings") { activeEditorController.send(.collapseAllHeadings) }
                Button("Expand All Headings") { activeEditorController.send(.expandAllHeadings) }
            }
            .disabled(!canFormat)
        }

        // View Menu (⌘1/2/3/4, ⌥⌘S, ⌥⌘I, ⌥⌘D, ⌃1-6 Sidebar Tabs)
        CommandGroup(after: .sidebar) {
            Divider()

            Button("as List") {
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .list
                if sidebarStore.activeSidebarTab == .tasks {
                    sidebarStore.activeSidebarTab = .explorer
                }
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("as Gallery") {
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .gallery
                if sidebarStore.activeSidebarTab == .tasks {
                    sidebarStore.activeSidebarTab = .explorer
                }
            }
            .keyboardShortcut("2", modifiers: .command)

            Button("Show Attachments Browser") {
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .attachments
            }
            .keyboardShortcut("3", modifiers: .command)

            Button("Show Knowledge Graph") {
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .graph
            }
            .keyboardShortcut("4", modifiers: .command)

            Button("Tasks & Databases Studio") {
                appState.openWorkspaceStudio()
            }
            .keyboardShortcut("5", modifiers: [.command, .option])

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

            Button(sidebarStore.isSplitNotesListVisible ? "Hide Split Notes List" : "Show Split Notes List") {
                if !sidebarStore.isSplitNotesListVisible {
                    if appState.isFocusMode {
                        appState.isFocusMode = false
                    }
                    if sidebarStore.viewMode != .list {
                        sidebarStore.viewMode = .list
                    }
                }
                sidebarStore.isSplitNotesListVisible.toggle()
            }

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

            Button("Recently Deleted") {
                appState.selectSidebarTab(.trash)
            }
            .keyboardShortcut("6", modifiers: .control)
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
