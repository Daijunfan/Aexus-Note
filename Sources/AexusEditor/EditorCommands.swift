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
    case insertInlineLink(InlineLink)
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
    internal var handlerOwnerToken: UUID?

    public init(activeFormatting: ActiveFormattingState = ActiveFormattingState()) {
        self.activeFormatting = activeFormatting
    }

    public func send(_ command: EditorCommand) {
        commandHandler?(command)
    }
}

/// SwiftUI focused value key routing menu bar commands to the active editor window (Main, Quick Note, or Detached).
public struct FocusedEditorCommandControllerKey: FocusedValueKey {
    public typealias Value = EditorCommandController
}

public extension FocusedValues {
    var editorCommandController: EditorCommandController? {
        get { self[FocusedEditorCommandControllerKey.self] }
        set { self[FocusedEditorCommandControllerKey.self] = newValue }
    }
}
