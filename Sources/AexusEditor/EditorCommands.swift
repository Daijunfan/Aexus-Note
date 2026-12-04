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

    /// Bilingual localized color name for UI controls and context menus.
    public var localizedName: String {
        switch id {
        case "default": return L10n.t("默认", "Default")
        case "graphite": return L10n.t("石墨灰", "Graphite")
        case "crimson": return L10n.t("绯红", "Crimson Red")
        case "coral": return L10n.t("珊瑚橙", "Coral Orange")
        case "amber": return L10n.t("琥珀金", "Amber Gold")
        case "emerald": return L10n.t("翠绿", "Emerald Green")
        case "teal": return L10n.t("青碧", "Teal")
        case "cobalt": return L10n.t("钴蓝", "Cobalt Blue")
        case "indigo": return L10n.t("靛蓝", "Indigo")
        case "purple": return L10n.t("绛紫", "Royal Purple")
        case "rose": return L10n.t("玫瑰粉", "Rose Pink")
        default: return name
        }
    }

    /// 11 curated presets engineered for crisp WCAG-AA+ legibility on Light Paper (#FFFFFF) and Dark Mode surfaces.
    public static let palette: [TextColorPreset] = [
        TextColorPreset(id: "default", name: "Default", lightHex: nil, darkHex: nil, swatchHex: "#1C1C1E"),
        TextColorPreset(id: "graphite", name: "Graphite", lightHex: "#4B5563", darkHex: "#9CA3AF", swatchHex: "#4B5563"),
        TextColorPreset(id: "crimson", name: "Crimson Red", lightHex: "#DC2626", darkHex: "#F87171", swatchHex: "#DC2626"),
        TextColorPreset(id: "coral", name: "Coral Orange", lightHex: "#C2410C", darkHex: "#FB923C", swatchHex: "#C2410C"),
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
        if normalized == "#EA580C" {
            return palette.first { $0.id == "coral" }
        }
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

public struct NoteSegmentScrollTarget: Equatable, Sendable {
    public let noteId: UUID
    public let segmentId: UUID

    public init(noteId: UUID, segmentId: UUID) {
        self.noteId = noteId
        self.segmentId = segmentId
    }
}

/// Observable bridge coordinating formatting state and commands between AppKit/SwiftUI toolbars and `NoteEditorView`.
public final class EditorCommandController: ObservableObject {
    @Published public var activeFormatting: ActiveFormattingState
    @Published public var scrollToParagraphId: UUID?
    @Published public var segmentScrollTarget: NoteSegmentScrollTarget?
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

// MARK: - Internal Localized Display Helpers for AexusCore Enums

internal extension HighlightColor {
    var localizedDisplayName: String {
        switch self {
        case .purple: return L10n.t("紫色", "Purple")
        case .pink: return L10n.t("粉色", "Pink")
        case .orange: return L10n.t("橙色", "Orange")
        case .mint: return L10n.t("薄荷绿", "Mint")
        case .blue: return L10n.t("蓝色", "Blue")
        }
    }
}

internal extension ParagraphStyle {
    var localizedDisplayName: String {
        switch self {
        case .title: return L10n.t("大标题", "Title")
        case .heading: return L10n.t("标题", "Heading")
        case .subheading: return L10n.t("副标题", "Subheading")
        case .body: return L10n.t("正文", "Body")
        case .monostyled: return L10n.t("等宽代码", "Monostyled")
        case .blockQuote: return L10n.t("引用块", "Block Quote")
        case .checklist: return L10n.t("清单", "Checklist")
        case .bulletList: return L10n.t("项目符号列表", "Bulleted List")
        case .dashedList: return L10n.t("短划线列表", "Dashed List")
        case .numberedList: return L10n.t("编号列表", "Numbered List")
        }
    }

    var localizedShortLabel: String {
        switch self {
        case .monostyled: return L10n.t("等宽", "Mono")
        default: return localizedDisplayName
        }
    }
}

internal extension ParagraphAlignment {
    var localizedDisplayName: String {
        switch self {
        case .leading: return L10n.t("左对齐", "Align Left")
        case .center: return L10n.t("居中对齐", "Align Center")
        case .trailing: return L10n.t("右对齐", "Align Right")
        }
    }
}

internal extension TaskPriority {
    var localizedDisplayName: String {
        switch self {
        case .none: return L10n.t("无", "None")
        case .low: return L10n.t("低", "Low")
        case .medium: return L10n.t("中", "Medium")
        case .high: return L10n.t("高", "High")
        }
    }

    var localizedBadgeLabel: String {
        switch self {
        case .none: return L10n.t("无", "None")
        case .low: return L10n.t("! 低", "! Low")
        case .medium: return L10n.t("!! 中", "!! Med")
        case .high: return L10n.t("!!! 高", "!!! High")
        }
    }
}

internal extension AttachmentKind {
    var localizedDisplayName: String {
        switch self {
        case .image: return L10n.t("图片", "Image")
        case .pdf: return L10n.t("PDF 文档", "PDF Document")
        case .audio: return L10n.t("语音录音", "Audio Recording")
        case .sketch: return L10n.t("手绘涂鸦", "Sketch")
        case .file: return L10n.t("文件", "File")
        }
    }
}

internal extension SketchPaperStyle {
    var localizedDisplayName: String {
        switch self {
        case .blank: return L10n.t("空白", "Blank")
        case .lined: return L10n.t("横线", "Lined")
        case .grid: return L10n.t("网格", "Grid")
        case .dotted: return L10n.t("点阵", "Dotted")
        }
    }
}

internal extension DatabaseViewType {
    var localizedBlockLabel: String {
        switch self {
        case .list: return L10n.t("列表视图", "List View")
        case .board: return L10n.t("看板视图", "Kanban Board")
        case .table: return L10n.t("表格数据库", "Table Database")
        case .calendar: return L10n.t("日历视图", "Calendar View")
        case .gallery: return L10n.t("画廊视图", "Gallery View")
        }
    }
}
