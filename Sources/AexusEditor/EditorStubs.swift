import Foundation
import SwiftUI
import AexusCore

/// Lightweight note reference passed to the editor for link autocomplete and quick-open.
public struct NoteSummary: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let folderName: String

    public init(id: UUID, title: String, folderName: String) {
        self.id = id
        self.title = title
        self.folderName = folderName
    }
}

/// Commands dispatched from toolbar, menus, shortcuts, and formatting popovers into the active note editor.
public enum EditorCommand: Equatable, Sendable {
    case setParagraphStyle(ParagraphStyle)
    case setAlignment(ParagraphAlignment)
    case bold
    case italic
    case underline
    case strikethrough
    case inlineCode
    case highlight(HighlightColor?)
    case clearFormatting
    case toggleChecklist
    case checkAll
    case uncheckAll
    case deleteChecked
    case moveLineUp
    case moveLineDown
    case indent
    case outdent
    case collapseAllHeadings
    case expandAllHeadings
    case insertTable
    case insertSketch
    case insertAudio
    case insertAttachment
    case insertDivider
    case insertLink(targetTitle: String)
    case openFind
    case focusEditor

    public static var title: EditorCommand { .setParagraphStyle(.title) }
    public static var heading: EditorCommand { .setParagraphStyle(.heading) }
    public static var subheading: EditorCommand { .setParagraphStyle(.subheading) }
    public static var body: EditorCommand { .setParagraphStyle(.body) }
    public static var monostyled: EditorCommand { .setParagraphStyle(.monostyled) }
    public static var blockQuote: EditorCommand { .setParagraphStyle(.blockQuote) }
    public static var checklist: EditorCommand { .setParagraphStyle(.checklist) }
    public static var bulletList: EditorCommand { .setParagraphStyle(.bulletList) }
    public static var dashedList: EditorCommand { .setParagraphStyle(.dashedList) }
    public static var numberedList: EditorCommand { .setParagraphStyle(.numberedList) }
}

/// Current formatting attributes at the active selection/caret.
public struct ActiveFormattingState: Equatable, Sendable {
    public var paragraphStyle: ParagraphStyle
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderline: Bool
    public var isStrikethrough: Bool
    public var isInlineCode: Bool
    public var highlight: HighlightColor?
    public var alignment: ParagraphAlignment

    public init(
        paragraphStyle: ParagraphStyle = .body,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        isStrikethrough: Bool = false,
        isInlineCode: Bool = false,
        highlight: HighlightColor? = nil,
        alignment: ParagraphAlignment = .leading
    ) {
        self.paragraphStyle = paragraphStyle
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.isInlineCode = isInlineCode
        self.highlight = highlight
        self.alignment = alignment
    }
}

/// Observable bridge coordinating formatting state and commands between AppKit/SwiftUI toolbars and `NoteEditorView`.
public final class EditorCommandController: ObservableObject {
    @Published public var activeFormatting: ActiveFormattingState
    @Published public var scrollToParagraphId: UUID?
    public var commandHandler: ((EditorCommand) -> Void)?

    public init(activeFormatting: ActiveFormattingState = ActiveFormattingState()) {
        self.activeFormatting = activeFormatting
    }

    public func send(_ command: EditorCommand) {
        commandHandler?(command)
    }
}

/// Wave-1 contract stub for the rich note editor view (replaced in Wave 2 by `editor-eng`).
public struct NoteEditorView: View {
    @Binding public var document: NoteDocument
    public let noteId: UUID
    public let settings: AppSettings
    @ObservedObject public var commandController: EditorCommandController
    public let attachmentStore: AttachmentStore
    public let availableNotes: [NoteSummary]
    public let availableTags: [String]
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onSelectTag: (String) -> Void
    public let onAttachmentAdded: (Attachment) -> Void

    public init(
        document: Binding<NoteDocument>,
        noteId: UUID,
        settings: AppSettings,
        commandController: EditorCommandController,
        attachmentStore: AttachmentStore,
        availableNotes: [NoteSummary],
        availableTags: [String],
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onSelectTag: @escaping (String) -> Void,
        onAttachmentAdded: @escaping (Attachment) -> Void
    ) {
        self._document = document
        self.noteId = noteId
        self.settings = settings
        self.commandController = commandController
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onSelectTag = onSelectTag
        self.onAttachmentAdded = onAttachmentAdded
    }

    public var body: some View {
        ScrollView {
            Text(LinkAndTagParser.renderPlainText(from: document))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .textSelection(.enabled)
        }
    }
}

/// Wave-1 contract stub for the Aa formatting popover (replaced in Wave 2 by `editor-eng`).
public struct FormattingPopoverView: View {
    @ObservedObject public var controller: EditorCommandController

    public init(controller: EditorCommandController) {
        self.controller = controller
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Formatting")
                .font(.headline)
            HStack {
                Button("B") { controller.send(.bold) }
                Button("I") { controller.send(.italic) }
                Button("U") { controller.send(.underline) }
                Button("S") { controller.send(.strikethrough) }
            }
        }
        .padding()
    }
}

/// Wave-1 contract stub for inserting URL or internal note links (replaced in Wave 2 by `editor-eng`).
public struct AddLinkSheet: View {
    public let availableNotes: [NoteSummary]
    public let onInsertLink: (InlineLink) -> Void

    public init(availableNotes: [NoteSummary], onInsertLink: @escaping (InlineLink) -> Void) {
        self.availableNotes = availableNotes
        self.onInsertLink = onInsertLink
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Link")
                .font(.headline)
            List(availableNotes) { summary in
                Button(summary.title) {
                    onInsertLink(.note(noteId: summary.id, title: summary.title))
                }
            }
        }
        .padding()
    }
}
