import SwiftUI
import AppKit
import Combine
import AexusCore
import AexusEditor

// MARK: - Quick Note Floating Window

/// Dedicated Apple Notes-style Quick Note floating window view for rapid capture.
public struct QuickNoteWindowView: View {
    @Binding public var note: Note?
    public let settings: AppSettings
    @ObservedObject public var commandController: EditorCommandController
    public let attachmentStore: AttachmentStore
    public let availableNotes: [NoteSummary]
    public let availableTags: [String]
    public let taskCategories: [TaskCategory]
    public let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?
    public let onDocumentChange: (NoteDocument) -> Void
    public let onCreateNewQuickNote: () -> Void
    public let onOpenInMainWindow: (UUID) -> Void
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onAttachmentAdded: (Attachment) -> Void
    public let isLockedRedacted: Bool
    public let onUnlockWithPassword: ((String) -> Bool)?
    public let onUnlockWithBiometrics: (() async -> Bool)?
    public let onSelectTag: ((String) -> Void)?
    public let onQuickLook: ((URL) -> Void)?
    public let onAttachmentDeleted: ((UUID) -> Void)?
    public let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    public let onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)?
    public let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    public let onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)?

    @State private var isFloatingOnTop: Bool = true
    @State private var showFormattingPopover: Bool = false
    @State private var showAddLinkSheet: Bool = false

    public init(
        note: Binding<Note?>,
        settings: AppSettings,
        commandController: EditorCommandController,
        attachmentStore: AttachmentStore,
        availableNotes: [NoteSummary],
        availableTags: [String],
        taskCategories: [TaskCategory] = [],
        onCreateTaskCategory: ((String, String, String) -> TaskCategory?)? = nil,
        onDocumentChange: @escaping (NoteDocument) -> Void,
        onCreateNewQuickNote: @escaping () -> Void,
        onOpenInMainWindow: @escaping (UUID) -> Void,
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onAttachmentAdded: @escaping (Attachment) -> Void,
        isLockedRedacted: Bool = false,
        onUnlockWithPassword: ((String) -> Bool)? = nil,
        onUnlockWithBiometrics: (() async -> Bool)? = nil,
        onSelectTag: ((String) -> Void)? = nil,
        onQuickLook: ((URL) -> Void)? = nil,
        onAttachmentDeleted: ((UUID) -> Void)? = nil,
        databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)? = nil,
        onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)? = nil,
        drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)? = nil,
        onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)? = nil
    ) {
        self._note = note
        self.settings = settings
        self.commandController = commandController
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.taskCategories = taskCategories
        self.onCreateTaskCategory = onCreateTaskCategory
        self.onDocumentChange = onDocumentChange
        self.onCreateNewQuickNote = onCreateNewQuickNote
        self.onOpenInMainWindow = onOpenInMainWindow
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onAttachmentAdded = onAttachmentAdded
        self.isLockedRedacted = isLockedRedacted
        self.onUnlockWithPassword = onUnlockWithPassword
        self.onUnlockWithBiometrics = onUnlockWithBiometrics
        self.onSelectTag = onSelectTag
        self.onQuickLook = onQuickLook
        self.onAttachmentDeleted = onAttachmentDeleted
        self.databaseBlockBuilder = databaseBlockBuilder
        self.onRequestInsertDatabase = onRequestInsertDatabase
        self.drawioBlockBuilder = drawioBlockBuilder
        self.onRequestInsertDrawio = onRequestInsertDrawio
    }

    public var body: some View {
        let accent = QuickWindowHelpers.color(fromHex: settings.accentColorHex)

        VStack(spacing: 0) {
            // Compact Quick Note toolbar
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Quick Note")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }

                Spacer()

                if let activeNote = note, !isLockedRedacted, !activeNote.isDeleted {
                    Button {
                        showFormattingPopover.toggle()
                    } label: {
                        Text("Aa")
                            .font(.system(size: 12.5, weight: .semibold))
                            .frame(width: 26, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help("Formatting")
                    .popover(isPresented: $showFormattingPopover, arrowEdge: .bottom) {
                        FormattingPopoverView(controller: commandController)
                    }

                    Button {
                        commandController.send(.toggleChecklist)
                    } label: {
                        Image(systemName: "checklist")
                            .font(.system(size: 12.5))
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help("Toggle Checklist")

                    Button {
                        commandController.send(.insertTable)
                    } label: {
                        Image(systemName: "tablecells")
                            .font(.system(size: 12.5))
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help("Insert Table")

                    Button {
                        showAddLinkSheet.toggle()
                    } label: {
                        Image(systemName: "link")
                            .font(.system(size: 12.5))
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help("Add Link")
                    .popover(isPresented: $showAddLinkSheet, arrowEdge: .bottom) {
                        AddLinkSheet(availableNotes: availableNotes) { inlineLink in
                            commandController.send(.insertInlineLink(inlineLink))
                            showAddLinkSheet = false
                        }
                        .frame(minWidth: 340, minHeight: 280)
                    }

                    Divider()
                        .frame(height: 14)
                }

                Button {
                    isFloatingOnTop.toggle()
                } label: {
                    Image(systemName: isFloatingOnTop ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isFloatingOnTop ? accent : Color.secondary)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.borderless)
                .help(isFloatingOnTop ? "Floating on Top (Click to Unpin)" : "Float on Top")

                Button {
                    onCreateNewQuickNote()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12.5))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.borderless)
                .help("New Quick Note")

                if let activeNote = note {
                    Button {
                        onOpenInMainWindow(activeNote.id)
                    } label: {
                        Image(systemName: "macwindow")
                            .font(.system(size: 12.5))
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help("Open in Main Window")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            if let activeNote = note {
                if isLockedRedacted {
                    LockedNoteGateView(
                        noteTitle: activeNote.title,
                        passwordHint: nil,
                        biometricsEnabled: settings.useBiometricsForLockedNotes && onUnlockWithBiometrics != nil,
                        accentColor: accent,
                        onUnlockWithPassword: { password in
                            onUnlockWithPassword?(password) ?? false
                        },
                        onUnlockWithBiometrics: {
                            await onUnlockWithBiometrics?() ?? false
                        }
                    )
                } else {
                    VStack(spacing: 0) {
                        if activeNote.isDeleted {
                            HStack(spacing: 6) {
                                Image(systemName: "trash")
                                    .font(.caption2)
                                Text("Recently Deleted — Read Only")
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(Color.orange.opacity(0.12))
                        }

                        HStack {
                            Spacer()
                            Text("Edited \(QuickWindowHelpers.dateFormatter.string(from: activeNote.updatedAt))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Spacer()
                        }
                        .padding(.top, 6)
                        .background(Color(nsColor: .textBackgroundColor))

                        NoteEditorView(
                            document: documentBinding(fallback: activeNote.document),
                            noteId: activeNote.id,
                            settings: settings,
                            commandController: commandController,
                            attachmentStore: attachmentStore,
                            availableNotes: availableNotes,
                            availableTags: availableTags,
                            onOpenNoteLink: onOpenNoteLink,
                            onCreateNoteLink: onCreateNoteLink,
                            onSelectTag: { onSelectTag?($0) },
                            onAttachmentAdded: onAttachmentAdded,
                            isReadOnly: activeNote.isDeleted,
                            onQuickLook: onQuickLook,
                            onAttachmentDeleted: onAttachmentDeleted,
                            taskCategories: taskCategories,
                            onCreateTaskCategory: onCreateTaskCategory,
                            databaseBlockBuilder: databaseBlockBuilder,
                            onRequestInsertDatabase: onRequestInsertDatabase.map { handler in
                                { viewType in
                                    handler(activeNote.id, viewType, commandController)
                                }
                            },
                            drawioBlockBuilder: drawioBlockBuilder,
                            onRequestInsertDrawio: onRequestInsertDrawio.map { handler in
                                { explicitDiagId in
                                    handler(activeNote.id, explicitDiagId, commandController)
                                }
                            }
                        )
                        .id(activeNote.id)

                        if settings.showWordCountBar {
                            Divider()
                            HStack(spacing: 10) {
                                Text("\(activeNote.wordCount) \(activeNote.wordCount == 1 ? "word" : "words")")
                                Text("•")
                                Text("\(activeNote.characterCount) chars")
                                Spacer()
                                if isFloatingOnTop {
                                    Label("Floating", systemImage: "pin.fill")
                                        .foregroundStyle(accent)
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(.bar)
                        }
                    }
                }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "note.text.badge.plus")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(accent)
                    Text("Capture a Quick Note")
                        .font(.title3.weight(.semibold))
                    Text("Jot down links, ideas, or checklists anytime in a floating note.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 260)
                    Button {
                        onCreateNewQuickNote()
                    } label: {
                        Label("New Quick Note", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
        .frame(minWidth: 380, minHeight: 340)
        .focusedSceneValue(\.editorCommandController, (note != nil && !isLockedRedacted && note?.isDeleted != true) ? commandController : nil)
        .focusedSceneValue(\.focusedSceneNote, (!isLockedRedacted && note?.isDeleted == false) ? note : nil)
        .focusedSceneValue(\.isMainWorkspaceScene, false)
        .background(
            QuickWindowFloatingBridge(
                isFloating: $isFloatingOnTop,
                windowTitle: note.map { $0.title.isEmpty ? "Quick Note" : "Quick Note — \($0.title)" } ?? "Quick Note"
            )
        )

    }

    private func documentBinding(fallback: NoteDocument) -> Binding<NoteDocument> {
        Binding(
            get: { note?.document ?? fallback },
            set: { updatedDoc in
                guard var current = note, !isLockedRedacted, !current.isDeleted else { return }
                current.document = updatedDoc
                note = current
                onDocumentChange(updatedDoc)
            }
        )
    }
}

// MARK: - Detached Standalone Note Window

/// Standalone detached window for editing an individual note side-by-side with Float-on-Top support.
public struct DetachedNoteWindowView: View {
    @Binding public var note: Note?
    public let settings: AppSettings
    public let attachmentStore: AttachmentStore
    public let availableNotes: [NoteSummary]
    public let availableTags: [String]
    public let taskCategories: [TaskCategory]
    public let onCreateTaskCategory: ((String, String, String) -> TaskCategory?)?
    public let onDocumentChange: (NoteDocument) -> Void
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onAttachmentAdded: (Attachment) -> Void
    public let isLockedRedacted: Bool
    public let onUnlockWithPassword: ((String) -> Bool)?
    public let onUnlockWithBiometrics: (() async -> Bool)?
    public let onSelectTag: ((String) -> Void)?
    public let onQuickLook: ((URL) -> Void)?
    public let onAttachmentDeleted: ((UUID) -> Void)?
    public let databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)?
    public let onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)?
    public let drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)?
    public let onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)?

    @StateObject private var commandController = EditorCommandController()
    @State private var isFloatingOnTop: Bool = false
    @State private var showFormattingPopover: Bool = false
    @State private var showAddLinkSheet: Bool = false
    @State private var showCreatedDate: Bool = false

    public init(
        note: Binding<Note?>,
        settings: AppSettings,
        attachmentStore: AttachmentStore,
        availableNotes: [NoteSummary],
        availableTags: [String],
        taskCategories: [TaskCategory] = [],
        onCreateTaskCategory: ((String, String, String) -> TaskCategory?)? = nil,
        onDocumentChange: @escaping (NoteDocument) -> Void,
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onAttachmentAdded: @escaping (Attachment) -> Void,
        isLockedRedacted: Bool = false,
        onUnlockWithPassword: ((String) -> Bool)? = nil,
        onUnlockWithBiometrics: (() async -> Bool)? = nil,
        onSelectTag: ((String) -> Void)? = nil,
        onQuickLook: ((URL) -> Void)? = nil,
        onAttachmentDeleted: ((UUID) -> Void)? = nil,
        databaseBlockBuilder: ((UUID, DatabaseViewType?, @escaping () -> Void, @escaping (UUID, DatabaseViewType) -> Void) -> AnyView)? = nil,
        onRequestInsertDatabase: ((UUID, DatabaseViewType?, EditorCommandController) -> Void)? = nil,
        drawioBlockBuilder: ((UUID, String?, @escaping () -> Void, @escaping (UUID, String?) -> Void) -> AnyView)? = nil,
        onRequestInsertDrawio: ((UUID, UUID?, EditorCommandController) -> Void)? = nil
    ) {
        self._note = note
        self.settings = settings
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.taskCategories = taskCategories
        self.onCreateTaskCategory = onCreateTaskCategory
        self.onDocumentChange = onDocumentChange
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onAttachmentAdded = onAttachmentAdded
        self.isLockedRedacted = isLockedRedacted
        self.onUnlockWithPassword = onUnlockWithPassword
        self.onUnlockWithBiometrics = onUnlockWithBiometrics
        self.onSelectTag = onSelectTag
        self.onQuickLook = onQuickLook
        self.onAttachmentDeleted = onAttachmentDeleted
        self.databaseBlockBuilder = databaseBlockBuilder
        self.onRequestInsertDatabase = onRequestInsertDatabase
        self.drawioBlockBuilder = drawioBlockBuilder
        self.onRequestInsertDrawio = onRequestInsertDrawio
    }

    public var body: some View {
        let accent = QuickWindowHelpers.color(fromHex: settings.accentColorHex)

        let isEditingDisabled = note == nil || isLockedRedacted || note?.isDeleted == true

        VStack(spacing: 0) {
            // Detached Window Toolbar
            HStack(spacing: 8) {
                Button {
                    showFormattingPopover.toggle()
                } label: {
                    Text("Aa")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(isEditingDisabled)
                .help("Format Text")
                .popover(isPresented: $showFormattingPopover, arrowEdge: .bottom) {
                    FormattingPopoverView(controller: commandController)
                }

                Button {
                    commandController.send(.toggleChecklist)
                } label: {
                    Image(systemName: "checklist")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(isEditingDisabled)
                .help("Checklist (⇧⌘L)")

                Button {
                    commandController.send(.insertTable)
                } label: {
                    Image(systemName: "tablecells")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(isEditingDisabled)
                .help("Insert Table")

                Button {
                    commandController.send(.insertSketch)
                } label: {
                    Image(systemName: "scribble.variable")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(isEditingDisabled)
                .help("Insert Sketch")

                Button {
                    showAddLinkSheet.toggle()
                } label: {
                    Image(systemName: "link")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(isEditingDisabled)
                .help("Add Link (⌘K)")
                .popover(isPresented: $showAddLinkSheet, arrowEdge: .bottom) {
                    AddLinkSheet(availableNotes: availableNotes) { inlineLink in
                        commandController.send(.insertInlineLink(inlineLink))
                        showAddLinkSheet = false
                    }
                    .frame(minWidth: 340, minHeight: 280)
                }

                Spacer()

                if let activeNote = note {
                    Button {
                        showCreatedDate.toggle()
                    } label: {
                        Text(
                            showCreatedDate
                                ? "Created \(QuickWindowHelpers.dateFormatter.string(from: activeNote.createdAt))"
                                : "Edited \(QuickWindowHelpers.dateFormatter.string(from: activeNote.updatedAt))"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Click to switch between Edited and Created date")
                }

                Spacer()

                Button {
                    isFloatingOnTop.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isFloatingOnTop ? "pin.fill" : "pin")
                            .font(.system(size: 12, weight: .semibold))
                        Text(isFloatingOnTop ? "On Top" : "Float")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(isFloatingOnTop ? accent : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        isFloatingOnTop ? accent.opacity(0.14) : Color.primary.opacity(0.05),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .help(isFloatingOnTop ? "Disable Float on Top" : "Keep Window Floating on Top")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            if let activeNote = note {
                if isLockedRedacted {
                    LockedNoteGateView(
                        noteTitle: activeNote.title,
                        passwordHint: nil,
                        biometricsEnabled: settings.useBiometricsForLockedNotes && onUnlockWithBiometrics != nil,
                        accentColor: accent,
                        onUnlockWithPassword: { password in
                            onUnlockWithPassword?(password) ?? false
                        },
                        onUnlockWithBiometrics: {
                            await onUnlockWithBiometrics?() ?? false
                        }
                    )
                } else {
                    if activeNote.isDeleted {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                                .font(.caption2)
                            Text("Recently Deleted — Read Only")
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.12))
                    }

                    NoteEditorView(
                        document: documentBinding(fallback: activeNote.document),
                        noteId: activeNote.id,
                        settings: settings,
                        commandController: commandController,
                        attachmentStore: attachmentStore,
                        availableNotes: availableNotes,
                        availableTags: availableTags,
                        onOpenNoteLink: onOpenNoteLink,
                        onCreateNoteLink: onCreateNoteLink,
                        onSelectTag: { onSelectTag?($0) },
                        onAttachmentAdded: onAttachmentAdded,
                        isReadOnly: activeNote.isDeleted,
                        onQuickLook: onQuickLook,
                        onAttachmentDeleted: onAttachmentDeleted,
                        taskCategories: taskCategories,
                        onCreateTaskCategory: onCreateTaskCategory,
                        databaseBlockBuilder: databaseBlockBuilder,
                        onRequestInsertDatabase: onRequestInsertDatabase.map { handler in
                            { viewType in
                                handler(activeNote.id, viewType, commandController)
                            }
                        },
                        drawioBlockBuilder: drawioBlockBuilder,
                        onRequestInsertDrawio: onRequestInsertDrawio.map { handler in
                            { explicitDiagId in
                                handler(activeNote.id, explicitDiagId, commandController)
                            }
                        }
                    )
                    .id(activeNote.id)

                    if settings.showWordCountBar {
                        Divider()
                        HStack(spacing: 10) {
                            Text("\(activeNote.wordCount) \(activeNote.wordCount == 1 ? "word" : "words")")
                            Text("•")
                            Text("\(activeNote.characterCount) \(activeNote.characterCount == 1 ? "character" : "characters")")
                            if !activeNote.tags.isEmpty {
                                Text("•")
                                Text(activeNote.tags.prefix(4).map { "#\($0)" }.joined(separator: " "))
                                    .foregroundStyle(accent)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(.bar)
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.questionmark")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("Note Unavailable")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text("This note may have been deleted or closed.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
        .frame(minWidth: 460, minHeight: 400)
        .focusedSceneValue(\.editorCommandController, (note != nil && !isLockedRedacted && note?.isDeleted != true) ? commandController : nil)
        .focusedSceneValue(\.focusedSceneNote, (!isLockedRedacted && note?.isDeleted == false) ? note : nil)
        .focusedSceneValue(\.isMainWorkspaceScene, false)
        .background(
            QuickWindowFloatingBridge(
                isFloating: $isFloatingOnTop,
                windowTitle: note.map { $0.title.isEmpty ? "Untitled Note" : $0.title } ?? "Note"
            )
        )

    }

    private func documentBinding(fallback: NoteDocument) -> Binding<NoteDocument> {
        Binding(
            get: { note?.document ?? fallback },
            set: { updatedDoc in
                guard var current = note, !isLockedRedacted, !current.isDeleted else { return }
                current.document = updatedDoc
                note = current
                onDocumentChange(updatedDoc)
            }
        )
    }
}

// MARK: - Private Window Helpers

private enum QuickWindowHelpers {
    static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    static func color(fromHex hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return Color(.sRGB, red: 0.898, green: 0.663, blue: 0.0, opacity: 1.0)
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

private final class QuickWindowObserverNSView: NSView {
    var onMoveToWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            onMoveToWindow?(window)
        }
    }
}

private struct QuickWindowFloatingBridge: NSViewRepresentable {
    @Binding var isFloating: Bool
    let windowTitle: String

    final class Coordinator {
        var lastAppliedFloating: Bool?
        var cancellable: AnyCancellable?
        weak var hostedView: QuickWindowObserverNSView?
        var syncBinding: ((Bool) -> Void)?

        @MainActor
        func syncFromExternalWindowChange() {
            guard let window = hostedView?.window else { return }
            let actualFloating = (window.level == .floating)
            if let last = lastAppliedFloating, last != actualFloating {
                lastAppliedFloating = actualFloating
                syncBinding?(actualFloating)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> QuickWindowObserverNSView {
        let view = QuickWindowObserverNSView(frame: .zero)
        let coordinator = context.coordinator
        let floatingBinding = _isFloating
        coordinator.hostedView = view
        coordinator.syncBinding = { newValue in
            if floatingBinding.wrappedValue != newValue {
                floatingBinding.wrappedValue = newValue
            }
        }

        let initialFloating = isFloating
        let initialTitle = windowTitle
        view.onMoveToWindow = { [weak coordinator] window in
            Task { @MainActor in
                guard let coordinator else { return }
                window.identifier = NSUserInterfaceItemIdentifier("aexus.secondaryNoteWindow")
                if !initialTitle.isEmpty && window.title != initialTitle {
                    window.title = initialTitle
                }
                if coordinator.lastAppliedFloating == nil {
                    coordinator.lastAppliedFloating = initialFloating
                    WindowManager.shared.setWindowFloating(window, floating: initialFloating)
                }
            }
        }

        coordinator.cancellable = WindowManager.shared.$isKeyWindowFloating
            .receive(on: RunLoop.main)
            .sink { [weak coordinator] _ in
                Task { @MainActor in
                    coordinator?.syncFromExternalWindowChange()
                }
            }

        return view
    }

    func updateNSView(_ nsView: QuickWindowObserverNSView, context: Context) {
        let coordinator = context.coordinator
        let floatingBinding = _isFloating
        coordinator.hostedView = nsView
        coordinator.syncBinding = { newValue in
            if floatingBinding.wrappedValue != newValue {
                floatingBinding.wrappedValue = newValue
            }
        }

        let desiredFloating = isFloating
        let desiredTitle = windowTitle
        Task { @MainActor [weak nsView, weak coordinator] in
            guard let window = nsView?.window, let coordinator else { return }
            if !desiredTitle.isEmpty && window.title != desiredTitle {
                window.title = desiredTitle
            }

            let actualFloating = (window.level == .floating)
            if coordinator.lastAppliedFloating == nil {
                coordinator.lastAppliedFloating = desiredFloating
                WindowManager.shared.setWindowFloating(window, floating: desiredFloating)
            } else if coordinator.lastAppliedFloating != desiredFloating {
                // SwiftUI pin button toggled `isFloating`: apply to NSWindow & WindowManager.
                coordinator.lastAppliedFloating = desiredFloating
                WindowManager.shared.setWindowFloating(window, floating: desiredFloating)
            } else if actualFloating != desiredFloating {
                // External change (e.g. Menu Bar `Window -> Float on Top`): keep SwiftUI binding in sync.
                coordinator.lastAppliedFloating = actualFloating
                coordinator.syncBinding?(actualFloating)
            }
        }
    }
}
