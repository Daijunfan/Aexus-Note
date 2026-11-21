import SwiftUI
import AppKit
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
    public let onDocumentChange: (NoteDocument) -> Void
    public let onCreateNewQuickNote: () -> Void
    public let onOpenInMainWindow: (UUID) -> Void
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onAttachmentAdded: (Attachment) -> Void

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
        onDocumentChange: @escaping (NoteDocument) -> Void,
        onCreateNewQuickNote: @escaping () -> Void,
        onOpenInMainWindow: @escaping (UUID) -> Void,
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onAttachmentAdded: @escaping (Attachment) -> Void
    ) {
        self._note = note
        self.settings = settings
        self.commandController = commandController
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.onDocumentChange = onDocumentChange
        self.onCreateNewQuickNote = onCreateNewQuickNote
        self.onOpenInMainWindow = onOpenInMainWindow
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onAttachmentAdded = onAttachmentAdded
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

                if let activeNote = note, !activeNote.isLocked {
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
                            switch inlineLink {
                            case .url(let urlString):
                                commandController.send(.insertLink(targetTitle: urlString))
                            case .note(_, let title):
                                commandController.send(.insertLink(targetTitle: title))
                            }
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
                if activeNote.isLocked {
                    VStack(spacing: 12) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(accent)
                        Text("This Quick Note is Locked")
                            .font(.headline)
                        Text("Open it in the main window to unlock and edit.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Open in Main Window") {
                            onOpenInMainWindow(activeNote.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                } else {
                    VStack(spacing: 0) {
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
                            onSelectTag: { _ in },
                            onAttachmentAdded: onAttachmentAdded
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
        .background(
            QuickWindowFloatingBridge(
                isFloating: isFloatingOnTop,
                windowTitle: note.map { $0.title.isEmpty ? "Quick Note" : "Quick Note — \($0.title)" } ?? "Quick Note"
            )
        )

    }

    private func documentBinding(fallback: NoteDocument) -> Binding<NoteDocument> {
        Binding(
            get: { note?.document ?? fallback },
            set: { updatedDoc in
                if var current = note {
                    current.document = updatedDoc
                    note = current
                }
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
    public let onDocumentChange: (NoteDocument) -> Void
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onAttachmentAdded: (Attachment) -> Void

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
        onDocumentChange: @escaping (NoteDocument) -> Void,
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onAttachmentAdded: @escaping (Attachment) -> Void
    ) {
        self._note = note
        self.settings = settings
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.onDocumentChange = onDocumentChange
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onAttachmentAdded = onAttachmentAdded
    }

    public var body: some View {
        let accent = QuickWindowHelpers.color(fromHex: settings.accentColorHex)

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
                .disabled(note == nil || note?.isLocked == true)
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
                .disabled(note == nil || note?.isLocked == true)
                .help("Checklist (⇧⌘L)")

                Button {
                    commandController.send(.insertTable)
                } label: {
                    Image(systemName: "tablecells")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(note == nil || note?.isLocked == true)
                .help("Insert Table")

                Button {
                    commandController.send(.insertSketch)
                } label: {
                    Image(systemName: "scribble.variable")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(note == nil || note?.isLocked == true)
                .help("Insert Sketch")

                Button {
                    showAddLinkSheet.toggle()
                } label: {
                    Image(systemName: "link")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(note == nil || note?.isLocked == true)
                .help("Add Link (⌘K)")
                .popover(isPresented: $showAddLinkSheet, arrowEdge: .bottom) {
                    AddLinkSheet(availableNotes: availableNotes) { inlineLink in
                        switch inlineLink {
                        case .url(let urlString):
                            commandController.send(.insertLink(targetTitle: urlString))
                        case .note(_, let title):
                            commandController.send(.insertLink(targetTitle: title))
                        }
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
                if activeNote.isLocked {
                    VStack(spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(accent)
                        Text("This Note is Locked")
                            .font(.title3.weight(.semibold))
                        Text("Unlock this note in the main Aexus Notes window to view or edit it here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 300)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                } else {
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
                        onSelectTag: { _ in },
                        onAttachmentAdded: onAttachmentAdded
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
        .background(
            QuickWindowFloatingBridge(
                isFloating: isFloatingOnTop,
                windowTitle: note.map { $0.title.isEmpty ? "Untitled Note" : $0.title } ?? "Note"
            )
        )

    }

    private func documentBinding(fallback: NoteDocument) -> Binding<NoteDocument> {
        Binding(
            get: { note?.document ?? fallback },
            set: { updatedDoc in
                if var current = note {
                    current.document = updatedDoc
                    note = current
                }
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

private struct QuickWindowFloatingBridge: NSViewRepresentable {
    let isFloating: Bool
    let windowTitle: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            apply(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            guard let window = nsView?.window else { return }
            apply(to: window)
        }
    }

    private func apply(to window: NSWindow) {
        let targetLevel: NSWindow.Level = isFloating ? .floating : .normal
        if window.level != targetLevel {
            window.level = targetLevel
        }
        if !windowTitle.isEmpty && window.title != windowTitle {
            window.title = windowTitle
        }
    }
}
