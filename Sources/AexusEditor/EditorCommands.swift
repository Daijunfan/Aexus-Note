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

/// Curated text color preset with Light Paper & Dark Mode calibrated sRGB hex values.
public struct TextColorPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let lightHex: String?
    public let darkHex: String?
    public let swatchHex: String

    public init(
        id: String,
        name: String,
        lightHex: String?,
        darkHex: String?,
        swatchHex: String
    ) {
        self.id = id
        self.name = name
        self.lightHex = lightHex
        self.darkHex = darkHex
        self.swatchHex = swatchHex
    }

    /// True for the "Default (Reset)" preset that clears custom foreground color.
    public var isDefault: Bool {
        lightHex == nil && darkHex == nil
    }

    /// Canonical hex persisted in `TextRun.textColorHex` (`nil` resets to adaptive default).
    public var hex: String? {
        lightHex
    }

    /// 11 curated presets engineered for crisp WCAG-AA+ legibility on Light Paper (#FFFFFF) and Dark Mode surfaces.
    public static let palette: [TextColorPreset] = [
        TextColorPreset(id: "default", name: "Default", lightHex: nil, darkHex: nil, swatchHex: "#1C1C1E"),
        TextColorPreset(id: "graphite", name: "Graphite", lightHex: "#4B5563", darkHex: "#9CA3AF", swatchHex: "#4B5563"),
        TextColorPreset(id: "crimson", name: "Crimson Red", lightHex: "#DC2626", darkHex: "#F87171", swatchHex: "#DC2626"),
        TextColorPreset(id: "coral", name: "Coral Orange", lightHex: "#EA580C", darkHex: "#FB923C", swatchHex: "#EA580C"),
        TextColorPreset(id: "amber", name: "Amber Gold", lightHex: "#B45309", darkHex: "#FBBF24", swatchHex: "#B45309"),
        TextColorPreset(id: "emerald", name: "Emerald Green", lightHex: "#047857", darkHex: "#34D399", swatchHex: "#047857"),
        TextColorPreset(id: "teal", name: "Teal", lightHex: "#0F766E", darkHex: "#2DD4BF", swatchHex: "#0F766E"),
        TextColorPreset(id: "cobalt", name: "Cobalt Blue", lightHex: "#2563EB", darkHex: "#60A5FA", swatchHex: "#2563EB"),
        TextColorPreset(id: "indigo", name: "Indigo", lightHex: "#4F46E5", darkHex: "#818CF8", swatchHex: "#4F46E5"),
        TextColorPreset(id: "purple", name: "Royal Purple", lightHex: "#7C3AED", darkHex: "#A78BFA", swatchHex: "#7C3AED"),
        TextColorPreset(id: "rose", name: "Rose Pink", lightHex: "#E11D48", darkHex: "#FB7185", swatchHex: "#E11D48")
    ]

    /// The 10 non-default color presets (excluding Default/Reset).
    public static var colorPresets: [TextColorPreset] {
        palette.filter { !$0.isDefault }
    }

    /// Finds a preset matching a hex string (case-insensitive against `lightHex` or `darkHex`).
    public static func preset(matchingHex hex: String) -> TextColorPreset? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.hasPrefix("#") ? trimmed.uppercased() : "#\(trimmed.uppercased())"
        return palette.first { preset in
            if let light = preset.lightHex, light.caseInsensitiveCompare(normalized) == .orderedSame {
                return true
            }
            if let dark = preset.darkHex, dark.caseInsensitiveCompare(normalized) == .orderedSame {
                return true
            }
            return false
        }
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
    case setTextColor(String?)
    case showCustomColorPanel
    case increaseFontSize
    case decreaseFontSize
    case resetFontSize
    case clearFormatting
    case toggleChecklist
    case checkAll
    case uncheckAll
    case deleteChecked
    case editActiveTaskMetadata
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
    case insertLaTeX(String?)
    case insertDatabase(DatabaseViewType?)
    case insertDrawioDiagram(UUID?)
    case insertLink(targetTitle: String)
    case insertInlineLink(InlineLink)
    case openFind
    case scrollToParagraph(UUID)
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
    public var textColorHex: String?

    public init(
        paragraphStyle: ParagraphStyle = .body,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        isStrikethrough: Bool = false,
        isInlineCode: Bool = false,
        highlight: HighlightColor? = nil,
        alignment: ParagraphAlignment = .leading,
        textColorHex: String? = nil
    ) {
        self.paragraphStyle = paragraphStyle
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.isInlineCode = isInlineCode
        self.highlight = highlight
        self.alignment = alignment
        self.textColorHex = textColorHex
    }
}

/// Observable bridge coordinating formatting state and commands between AppKit/SwiftUI toolbars and `NoteEditorView`.
public final class EditorCommandController: ObservableObject {
    @Published public var activeFormatting: ActiveFormattingState
    @Published public var scrollToParagraphId: UUID?
    public var activeSegmentId: UUID? = nil
    public var activeParagraphIndex: Int? = nil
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

/// SwiftUI focused value key exposing the currently active, unlocked, non-deleted `Note` in the focused window scene.
public struct FocusedSceneNoteKey: FocusedValueKey {
    public typealias Value = Note
}

/// SwiftUI focused value key distinguishing the primary 3-column workspace scene (`true`) from Quick/Detached note windows (`false`).
public struct FocusedIsMainWorkspaceSceneKey: FocusedValueKey {
    public typealias Value = Bool
}

public extension FocusedValues {
    var editorCommandController: EditorCommandController? {
        get { self[FocusedEditorCommandControllerKey.self] }
        set { self[FocusedEditorCommandControllerKey.self] = newValue }
    }

    var focusedSceneNote: Note? {
        get { self[FocusedSceneNoteKey.self] }
        set { self[FocusedSceneNoteKey.self] = newValue }
    }

    var isMainWorkspaceScene: Bool? {
        get { self[FocusedIsMainWorkspaceSceneKey.self] }
        set { self[FocusedIsMainWorkspaceSceneKey.self] = newValue }
    }
}
