import SwiftUI
import AexusCore
import AexusEditor
import AexusWorkspace

/// Lightweight, distraction-free NoteEditor host rendered directly inside the Mind Map / Flow Canvas
/// floating in-canvas preview card — zero extra windows, full rich editing, checklists, tables,
/// math, images, and instant live auto-save.
public struct CanvasNotePreviewHostView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @StateObject private var fallbackCommandController = EditorCommandController()
    private let externalCommandController: EditorCommandController?
    public let noteId: UUID
    public let onSwitchPreviewNote: (UUID) -> Void
    public let onClosePreview: () -> Void

    private var activeCommandController: EditorCommandController {
        externalCommandController ?? fallbackCommandController
    }

    public init(
        appState: AppState,
        noteId: UUID,
        externalCommandController: EditorCommandController? = nil,
        onSwitchPreviewNote: @escaping (UUID) -> Void,
        onClosePreview: @escaping () -> Void
    ) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self.noteId = noteId
        self.externalCommandController = externalCommandController
        self.onSwitchPreviewNote = onSwitchPreviewNote
        self.onClosePreview = onClosePreview
    }

    public var body: some View {
        Group {
            if let note = appState.note(for: noteId), !note.isDeleted {
                if note.isLocked && !appState.isNoteUnlocked(note.id) {
                    LockedNoteGateView(
                        noteTitle: note.title.isEmpty ? "Locked Note" : note.title,
                        passwordHint: appState.passwordHint,
                        biometricsEnabled: appState.settings.useBiometricsForLockedNotes,
                        accentColor: sidebarStore.accentColor,
                        onUnlockWithPassword: { password in
                            appState.unlockNote(id: note.id, password: password)
                        },
                        onUnlockWithBiometrics: {
                            await appState.unlockNoteWithBiometrics(id: note.id)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppleNotesTheme.editorBackground)
                } else {
                    NoteEditorView(
                        document: appState.documentBinding(for: note.id),
                        noteId: note.id,
                        settings: appState.settings,
                        commandController: activeCommandController,
                        attachmentStore: appState.attachmentStore,
                        availableNotes: appState.availableNoteSummaries,
                        availableTags: appState.availableTagNames,
                        onOpenNoteLink: { targetId in
                            appState.flushPendingSaves()
                            onSwitchPreviewNote(targetId)
                        },
                        onCreateNoteLink: { title in
                            appState.openOrCreateNoteLink(title: title)
                        },
                        onSelectTag: { tag in
                            appState.flushPendingSaves()
                            onClosePreview()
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
                        },
                        taskCategories: appState.taskCategories,
                        onCreateTaskCategory: { name, icon, colorHex in
                            appState.createTaskCategory(name: name, icon: icon, colorHex: colorHex)
                        },
                        databaseBlockBuilder: { dbId, preferredView, onDelete, onUpdate in
                            AnyView(
                                InlineDatabaseBlockView(
                                    store: appState.workspaceStore,
                                    databaseId: dbId,
                                    preferredViewType: preferredView,
                                    availableNotes: appState.availableNoteTuples,
                                    accentColor: sidebarStore.accessibleAccentColor,
                                    onOpenFullStudio: { targetDbId, viewType in
                                        appState.flushPendingSaves()
                                        onClosePreview()
                                        appState.openWorkspaceStudio(databaseId: targetDbId, viewType: viewType)
                                    },
                                    onDeleteBlock: onDelete,
                                    onUpdateBlock: onUpdate,
                                    contextNoteId: note.id
                                )
                            )
                        },
                        onRequestInsertDatabase: { viewType in
                            appState.insertInlineDatabaseBlock(
                                into: note.id,
                                preferredViewType: viewType,
                                commandController: activeCommandController
                            )
                        },
                        drawioBlockBuilder: { diagId, caption, onDelete, onUpdate in
                            AnyView(
                                InlineDrawioDiagramBlockView(
                                    drawioStore: appState.drawioStore,
                                    diagramId: diagId,
                                    caption: caption,
                                    onOpenInStudio: { targetDiagId in
                                        onClosePreview()
                                        appState.openDrawioStudio(diagramId: targetDiagId, spotlightNoteId: note.id)
                                    },
                                    onDeleteBlock: onDelete,
                                    onUpdateBlock: onUpdate
                                )
                            )
                        },
                        onRequestInsertDrawio: { explicitDiagId in
                            appState.insertInlineDrawioBlock(
                                into: note.id,
                                diagramId: explicitDiagId,
                                commandController: activeCommandController
                            )
                        }
                    )
                    .id(note.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppleNotesTheme.editorBackground)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Note unavailable")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppleNotesTheme.editorBackground)
            }
        }
    }
}
