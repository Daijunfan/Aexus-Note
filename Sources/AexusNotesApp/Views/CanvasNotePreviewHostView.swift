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
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @ObservedObject private var l10n = AexusLocalization.shared
    @StateObject private var fallbackCommandController = EditorCommandController()
    @State private var presentation = PresentationState()
    @State private var pinnedNoteId: UUID?
    @State private var activePreparationId: UUID?
    @State private var isVisible = false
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
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self.noteId = noteId
        self.externalCommandController = externalCommandController
        self.onSwitchPreviewNote = onSwitchPreviewNote
        self.onClosePreview = onClosePreview
    }

    public var body: some View {
        let _ = l10n.language
        let taskKey = PresentationTaskKey(
            noteId: noteId,
            identity: appState.noteBodyPresentationIdentity(for: noteId)
        )
        let note = preparedNote
        ZStack {
            if let note, !note.isDeleted {
                if note.isLocked && !appState.isNoteUnlocked(note.id) {
                    LockedNoteGateView(
                        noteTitle: note.title.isEmpty ? L10n.t("已锁定笔记", "Locked Note") : note.title,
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
            } else if isConfirmedMissing || note?.isDeleted == true {
                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(sidebarStore.accentColor.opacity(0.12))
                            .frame(width: 56, height: 56)
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(sidebarStore.accessibleAccentColor)
                    }

                    VStack(spacing: 4) {
                        Text(L10n.t("关联笔记暂不可用", "Linked Note Unavailable"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AexusTokens.primaryInk)
                        Text(L10n.t("该节点绑定的原笔记可能已移入废纸篓，你可以立即新建关联笔记或收起分屏。", "The note bound to this node may have been moved to Trash. You can create a new linked note or close the split preview."))
                            .font(.system(size: 12))
                            .foregroundStyle(AexusTokens.secondaryInk)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 240)
                    }

                    HStack(spacing: 8) {
                        Button {
                            _ = appState.createNewNote()
                            if let createdId = sidebarStore.selectedNoteId {
                                onSwitchPreviewNote(createdId)
                            }
                        } label: {
                            Label(L10n.t("新建笔记", "New Note"), systemImage: "square.and.pencil")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(sidebarStore.accentColor, in: Capsule())
                                .foregroundStyle(Color.black.opacity(0.86))
                        }
                        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 999))
                        .aexusPointingHand()

                        Button(action: onClosePreview) {
                            Text(L10n.t("收起分屏", "Close Preview"))
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(AexusTokens.subtleControlFill, in: Capsule())
                                .foregroundStyle(AexusTokens.primaryInk)
                        }
                        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 999))
                        .aexusPointingHand()
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppleNotesTheme.editorBackground)
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppleNotesTheme.editorBackground)
            }
        }
        .onAppear {
            isVisible = true
            acquirePresentationPin(for: noteId)
        }
        .onChange(of: noteId) { _, nextId in
            if isVisible || pinnedNoteId != nil {
                acquirePresentationPin(for: nextId)
            }
        }
        .onDisappear {
            isVisible = false
            releasePresentationPin()
        }
        .task(id: taskKey) {
            await preparePresentation(for: taskKey)
        }
    }

    private struct PresentationTaskKey: Hashable, Sendable {
        let noteId: UUID
        let identity: NoteBodyPresentationIdentity
    }

    private struct PresentationState {
        var noteId: UUID?
        var isReady = false
        var missingIdentity: NoteBodyPresentationIdentity?
        var errorMessage: String?
        var revision = UUID()
    }

    @MainActor
    private var preparedNote: Note? {
        guard pinnedNoteId == noteId,
              presentation.noteId == noteId,
              presentation.isReady else { return nil }
        return appState.cachedNoteBody(for: noteId)
    }

    @MainActor
    private var isConfirmedMissing: Bool {
        guard pinnedNoteId == noteId,
              presentation.noteId == noteId,
              let identity = presentation.missingIdentity else { return false }
        return identity == appState.noteBodyPresentationIdentity(for: noteId)
    }

    @MainActor
    private func acquirePresentationPin(for targetId: UUID) {
        guard pinnedNoteId != targetId else { return }
        releasePresentationPin()
        appState.pinNoteBody(targetId)
        pinnedNoteId = targetId
        presentation = PresentationState(noteId: targetId)
    }

    @MainActor
    private func releasePresentationPin() {
        activePreparationId = nil
        if let pinnedId = pinnedNoteId {
            pinnedNoteId = nil
            appState.unpinNoteBody(pinnedId)
        }
        presentation = PresentationState()
    }

    @MainActor
    private func preparePresentation(for key: PresentationTaskKey) async {
        guard !Task.isCancelled else { return }
        acquirePresentationPin(for: key.noteId)
        let requestId = UUID()
        activePreparationId = requestId
        defer {
            if activePreparationId == requestId {
                activePreparationId = nil
                // Visible revisions share the appearance pin; pre-appearance cancellation owns cleanup.
                if Task.isCancelled && !isVisible && pinnedNoteId == key.noteId {
                    releasePresentationPin()
                }
            }
        }

        do {
            let result = try await appState.prepareNoteBodyForPresentation(id: key.noteId)
            guard !Task.isCancelled,
                  activePreparationId == requestId,
                  pinnedNoteId == key.noteId else { return }
            var next = presentation
            next.revision = UUID()
            if result == .missing,
               key.identity != appState.noteBodyPresentationIdentity(for: key.noteId) {
                presentation = next
                return
            }
            next.isReady = result == .ready
            next.missingIdentity = result == .missing ? key.identity : nil
            next.errorMessage = nil
            presentation = next
        } catch is CancellationError {
            guard !Task.isCancelled,
                  activePreparationId == requestId,
                  pinnedNoteId == key.noteId else { return }
            // Supersession must recompute the task identity without declaring absence.
            var next = presentation
            next.revision = UUID()
            presentation = next
        } catch {
            guard !Task.isCancelled,
                  activePreparationId == requestId,
                  pinnedNoteId == key.noteId else { return }
            var next = presentation
            next.revision = UUID()
            guard key.identity == appState.noteBodyPresentationIdentity(for: key.noteId) else {
                presentation = next
                return
            }
            next.missingIdentity = nil
            next.errorMessage = error.localizedDescription
            presentation = next
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }
}
