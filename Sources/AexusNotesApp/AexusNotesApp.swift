import SwiftUI
import AppKit
import AexusCore
import AexusEditor
import AexusGraph

/// Native macOS application delegate ensuring regular Dock/Menu Bar activation and safe autosave flush on exit.
@MainActor
public final class AexusNotesAppDelegate: NSObject, NSApplicationDelegate {
    weak var appState: AppState?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationWillResignActive(_ notification: Notification) {
        appState?.flushPendingSaves()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        appState?.flushPendingSaves()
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
        .defaultSize(width: 1180, height: 760)
        .commands {
            AexusMenuCommands(appState: appState)
        }

        // Dedicated Quick Note Window (⌃⌥⌘N)
        Window("Quick Note", id: "quick-note") {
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
                    if current.isLocked && !appState.isNoteUnlocked(noteId) {
                        LockedNoteGateView(
                            noteTitle: current.title.isEmpty ? "Locked Note" : current.title,
                            passwordHint: appState.passwordHint,
                            biometricsEnabled: appState.settings.useBiometricsForLockedNotes,
                            accentColor: appState.accentColor,
                            onUnlockWithPassword: { password in
                                appState.unlockNote(id: noteId, password: password)
                            },
                            onUnlockWithBiometrics: {
                                await appState.unlockNoteWithBiometrics(id: noteId)
                            }
                        )
                        .background(AppleNotesTheme.editorBackground)
                    } else {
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
                            }
                        )
                    }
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
    @Environment(\.openWindow) private var openWindow

    private var canEdit: Bool {
        guard let active = appState.activeNote else { return false }
        return !active.isDeleted && appState.isNoteUnlocked(active.id)
    }

    var body: some Commands {
        // File -> New / Import / Export / Print
        CommandGroup(replacing: .newItem) {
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
                appState.isTemplatePickerPresented = true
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
                if let id = appState.selectedNoteId {
                    appState.duplicateNote(noteId: id)
                }
            }
            .disabled(!canEdit)

            Button("Open Note in New Window") {
                if let id = appState.selectedNoteId {
                    openWindow(id: "detached-note", value: id)
                }
            }
            .disabled(appState.selectedNoteId == nil)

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

        // Edit -> Find Commands (⌘F, ⌥⌘F, ⇧⌘F)
        CommandGroup(after: .textEditing) {
            Divider()

            Button("Find in Note…") {
                appState.editorCommandController.send(.openFind)
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!canEdit)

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
                Button("Title") { appState.editorCommandController.send(.title) }
                    .keyboardShortcut("t", modifiers: [.shift, .command])
                    .disabled(!canEdit)

                Button("Heading") { appState.editorCommandController.send(.heading) }
                    .keyboardShortcut("h", modifiers: [.shift, .command])
                    .disabled(!canEdit)

                Button("Subheading") { appState.editorCommandController.send(.subheading) }
                    .keyboardShortcut("j", modifiers: [.shift, .command])
                    .disabled(!canEdit)

                Button("Body") { appState.editorCommandController.send(.body) }
                    .keyboardShortcut("b", modifiers: [.shift, .command])
                    .disabled(!canEdit)

                Button("Monostyled") { appState.editorCommandController.send(.monostyled) }
                    .keyboardShortcut("m", modifiers: [.shift, .command])
                    .disabled(!canEdit)

                Button("Block Quote") { appState.editorCommandController.send(.blockQuote) }
                    .keyboardShortcut("'", modifiers: .command)
                    .disabled(!canEdit)

                Divider()

                Button("Checklist") { appState.editorCommandController.send(.checklist) }
                    .keyboardShortcut("l", modifiers: [.shift, .command])
                    .disabled(!canEdit)

                Button("Bulleted List") { appState.editorCommandController.send(.bulletList) }
                    .disabled(!canEdit)

                Button("Dashed List") { appState.editorCommandController.send(.dashedList) }
                    .disabled(!canEdit)

                Button("Numbered List") { appState.editorCommandController.send(.numberedList) }
                    .disabled(!canEdit)
            }

            Divider()

            Section("Font") {
                Button("Bold") { appState.editorCommandController.send(.bold) }
                    .keyboardShortcut("b", modifiers: .command)
                    .disabled(!canEdit)

                Button("Italic") { appState.editorCommandController.send(.italic) }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(!canEdit)

                Button("Underline") { appState.editorCommandController.send(.underline) }
                    .keyboardShortcut("u", modifiers: .command)
                    .disabled(!canEdit)

                Button("Strikethrough") { appState.editorCommandController.send(.strikethrough) }
                    .disabled(!canEdit)

                Button("Inline Code") { appState.editorCommandController.send(.inlineCode) }
                    .disabled(!canEdit)

                Menu("Highlight") {
                    ForEach(HighlightColor.allCases, id: \.self) { color in
                        Button(color.displayName) {
                            appState.editorCommandController.send(.highlight(color))
                        }
                    }
                    Divider()
                    Button("Remove Highlight") {
                        appState.editorCommandController.send(.highlight(nil))
                    }
                }
                .disabled(!canEdit)

                Button("Clear Formatting") { appState.editorCommandController.send(.clearFormatting) }
                    .disabled(!canEdit)
            }

            Divider()

            Section("Insert") {
                Button("Add Link…") {
                    appState.isAddLinkSheetPresented = true
                }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(!canEdit)

                Button("Table") { appState.editorCommandController.send(.insertTable) }
                    .keyboardShortcut("t", modifiers: [.option, .command])
                    .disabled(!canEdit)

                Button("Inline Sketch") { appState.editorCommandController.send(.insertSketch) }
                    .disabled(!canEdit)

                Button("Audio Recording") { appState.editorCommandController.send(.insertAudio) }
                    .disabled(!canEdit)

                Button("Horizontal Divider") { appState.editorCommandController.send(.insertDivider) }
                    .disabled(!canEdit)
            }

            Divider()

            Menu("Checklist Actions") {
                Button("Check All") { appState.editorCommandController.send(.checkAll) }
                Button("Uncheck All") { appState.editorCommandController.send(.uncheckAll) }
                Button("Delete Checked Items") { appState.editorCommandController.send(.deleteChecked) }
            }
            .disabled(!canEdit)

            Menu("Outline & Indentation") {
                Button("Indent") { appState.editorCommandController.send(.indent) }
                Button("Outdent") { appState.editorCommandController.send(.outdent) }
                Button("Move Line Up") { appState.editorCommandController.send(.moveLineUp) }
                Button("Move Line Down") { appState.editorCommandController.send(.moveLineDown) }
                Divider()
                Button("Collapse All Headings") { appState.editorCommandController.send(.collapseAllHeadings) }
                Button("Expand All Headings") { appState.editorCommandController.send(.expandAllHeadings) }
            }
            .disabled(!canEdit)
        }

        // View Menu (⌘1/2/3/4, ⌥⌘S, ⌥⌘I, ⌥⌘D)
        CommandGroup(after: .sidebar) {
            Divider()

            Button("as List") {
                appState.isFocusMode = false
                appState.viewMode = .list
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("as Gallery") {
                appState.isFocusMode = false
                appState.viewMode = .gallery
            }
            .keyboardShortcut("2", modifiers: .command)

            Button("Show Attachments Browser") {
                appState.isFocusMode = false
                appState.viewMode = .attachments
            }
            .keyboardShortcut("3", modifiers: .command)

            Button("Show Knowledge Graph") {
                appState.isFocusMode = false
                appState.viewMode = .graph
            }
            .keyboardShortcut("4", modifiers: .command)

            Divider()

            Button("Toggle Sidebar") {
                appState.toggleSidebar()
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
        }

        // Window Menu -> Float on Top & Quick Note
        CommandGroup(after: .windowArrangement) {
            Divider()

            Toggle("Float on Top", isOn: Binding(
                get: { appState.isMainWindowFloating },
                set: { _ in appState.toggleFloatOnTop() }
            ))

            Button("Show Quick Note") {
                appState.ensureQuickNoteReady()
                openWindow(id: "quick-note")
            }
        }
    }
}
