import Foundation
import CoreGraphics
#if canImport(AppKit)
import AppKit
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif

/// The five Apple Notes Sequoia highlight colors.
public enum HighlightColor: String, Codable, CaseIterable, Hashable, Sendable {
    case purple
    case pink
    case orange
    case mint
    case blue

    public var displayName: String {
        switch self {
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .orange: return "Orange"
        case .mint: return "Mint"
        case .blue: return "Blue"
        }
    }

    /// Foreground/tint hex color matching Apple Notes highlight accents.
    public var hex: String {
        switch self {
        case .purple: return "#AF52DE"
        case .pink: return "#FF2D55"
        case .orange: return "#FF9500"
        case .mint: return "#00C7BE"
        case .blue: return "#007AFF"
        }
    }

    /// Translucent highlight wash hex color.
    public var backgroundHex: String {
        switch self {
        case .purple: return "#EBD9FA"
        case .pink: return "#FFD6E0"
        case .orange: return "#FFE5C2"
        case .mint: return "#CCF5F2"
        case .blue: return "#D1E7FF"
        }
    }

    /// RGB components (0...1) for the highlight tint.
    public var rgbComponents: (red: Double, green: Double, blue: Double) {
        switch self {
        case .purple: return (0.686, 0.322, 0.871)
        case .pink: return (1.0, 0.176, 0.333)
        case .orange: return (1.0, 0.584, 0.0)
        case .mint: return (0.0, 0.780, 0.745)
        case .blue: return (0.0, 0.478, 1.0)
        }
    }

    #if canImport(AppKit)
    public var nsColor: NSColor {
        let c = rgbComponents
        return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1.0)
    }

    public var nsBackgroundColor: NSColor {
        let c = rgbComponents
        return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 0.24)
    }
    #endif

    #if canImport(SwiftUI)
    public var swiftUIColor: Color {
        let c = rgbComponents
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1.0)
    }

    public var swiftUIBackgroundColor: Color {
        let c = rgbComponents
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 0.24)
    }
    #endif
}

/// Target of an inline link inside a text run.
public enum InlineLink: Codable, Hashable, Sendable {
    case url(String)
    case note(noteId: UUID, title: String)
}

/// Inline styled span within a `RichParagraph`.
public struct TextRun: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var text: String
    public var isBold: Bool
    public var isItalic: Bool
    public var isUnderline: Bool
    public var isStrikethrough: Bool
    public var isInlineCode: Bool
    public var highlight: HighlightColor?
    public var textColorHex: String?
    public var fontSizeDelta: CGFloat
    public var link: InlineLink?
    public var tagName: String?
    public var mathResult: String?
    public var latexExpression: String?

    public init(
        id: UUID = UUID(),
        text: String = "",
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderline: Bool = false,
        isStrikethrough: Bool = false,
        isInlineCode: Bool = false,
        highlight: HighlightColor? = nil,
        textColorHex: String? = nil,
        fontSizeDelta: CGFloat = 0,
        link: InlineLink? = nil,
        tagName: String? = nil,
        mathResult: String? = nil,
        latexExpression: String? = nil
    ) {
        self.id = id
        self.text = text
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.isInlineCode = isInlineCode
        self.highlight = highlight
        self.textColorHex = textColorHex
        self.fontSizeDelta = fontSizeDelta
        self.link = link
        self.tagName = tagName
        self.mathResult = mathResult
        self.latexExpression = latexExpression
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, isBold, isItalic, isUnderline, isStrikethrough, isInlineCode
        case highlight, textColorHex, fontSizeDelta, link, tagName, mathResult, latexExpression
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        self.isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        self.isUnderline = try c.decodeIfPresent(Bool.self, forKey: .isUnderline) ?? false
        self.isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough) ?? false
        self.isInlineCode = try c.decodeIfPresent(Bool.self, forKey: .isInlineCode) ?? false
        self.highlight = try c.decodeIfPresent(HighlightColor.self, forKey: .highlight)
        self.textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex)
        self.fontSizeDelta = try c.decodeIfPresent(CGFloat.self, forKey: .fontSizeDelta) ?? 0
        self.link = try c.decodeIfPresent(InlineLink.self, forKey: .link)
        self.tagName = try c.decodeIfPresent(String.self, forKey: .tagName)
        self.mathResult = try c.decodeIfPresent(String.self, forKey: .mathResult)
        self.latexExpression = try c.decodeIfPresent(String.self, forKey: .latexExpression)
    }
}

/// Apple Notes-compatible paragraph styles.
public enum ParagraphStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case title
    case heading
    case subheading
    case body
    case monostyled
    case blockQuote
    case checklist
    case bulletList
    case dashedList
    case numberedList

    public var displayName: String {
        switch self {
        case .title: return "Title"
        case .heading: return "Heading"
        case .subheading: return "Subheading"
        case .body: return "Body"
        case .monostyled: return "Monostyled"
        case .blockQuote: return "Block Quote"
        case .checklist: return "Checklist"
        case .bulletList: return "Bulleted List"
        case .dashedList: return "Dashed List"
        case .numberedList: return "Numbered List"
        }
    }

    public var isListStyle: Bool {
        switch self {
        case .checklist, .bulletList, .dashedList, .numberedList:
            return true
        default:
            return false
        }
    }

    public var isCollapsibleHeading: Bool {
        switch self {
        case .title, .heading, .subheading:
            return true
        default:
            return false
        }
    }
}

/// Horizontal text alignment for a rich paragraph.
public enum ParagraphAlignment: String, Codable, CaseIterable, Hashable, Sendable {
    case leading
    case center
    case trailing
}

/// A single structured paragraph inside a rich text document segment.
public struct RichParagraph: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var style: ParagraphStyle
    public var runs: [TextRun]
    public var isChecked: Bool
    public var indentLevel: Int
    public var isCollapsed: Bool
    public var codeLanguage: String?
    public var alignment: ParagraphAlignment

    public init(
        id: UUID = UUID(),
        style: ParagraphStyle = .body,
        runs: [TextRun] = [TextRun()],
        isChecked: Bool = false,
        indentLevel: Int = 0,
        isCollapsed: Bool = false,
        codeLanguage: String? = nil,
        alignment: ParagraphAlignment = .leading
    ) {
        self.id = id
        self.style = style
        self.runs = runs
        self.isChecked = isChecked
        self.indentLevel = indentLevel
        self.isCollapsed = isCollapsed
        self.codeLanguage = codeLanguage
        self.alignment = alignment
    }

    public var plainText: String {
        runs.map(\.text).joined()
    }
}

/// Embedded grid table data inside a note document.
public struct TableData: Codable, Hashable, Sendable {
    public var rows: [[String]]
    public var hasHeaderRow: Bool
    public var columnWidths: [CGFloat]?

    public init(
        rows: [[String]] = [["", ""], ["", ""]],
        hasHeaderRow: Bool = true,
        columnWidths: [CGFloat]? = nil
    ) {
        self.rows = rows
        self.hasHeaderRow = hasHeaderRow
        self.columnWidths = columnWidths
    }

    public var rowCount: Int { rows.count }
    public var columnCount: Int { rows.map(\.count).max() ?? 0 }

    public var plainText: String {
        rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
    }
}

/// Drawing tool type for inline sketches.
public enum SketchTool: String, Codable, CaseIterable, Hashable, Sendable {
    case pen
    case marker
    case highlighter
}

/// Sampled stroke vertex for inline sketches.
public struct SketchPoint: Codable, Hashable, Sendable {
    public var x: CGFloat
    public var y: CGFloat
    public var pressure: CGFloat

    public init(x: CGFloat, y: CGFloat, pressure: CGFloat = 1.0) {
        self.x = x
        self.y = y
        self.pressure = pressure
    }
}

/// A single vector stroke within a sketch canvas.
public struct SketchStroke: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var tool: SketchTool
    public var colorHex: String
    public var lineWidth: CGFloat
    public var opacity: CGFloat
    public var points: [SketchPoint]

    public init(
        id: UUID = UUID(),
        tool: SketchTool = .pen,
        colorHex: String = "#1C1C1E",
        lineWidth: CGFloat = 2.5,
        opacity: CGFloat = 1.0,
        points: [SketchPoint] = []
    ) {
        self.id = id
        self.tool = tool
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.opacity = opacity
        self.points = points
    }
}

/// Background paper grid style for inline sketches.
public enum SketchPaperStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case blank
    case lined
    case grid
    case dotted
}

/// Complete inline drawing payload.
public struct SketchPayload: Codable, Hashable, Sendable {
    public var strokes: [SketchStroke]
    public var paperStyle: SketchPaperStyle
    public var previewAttachmentId: UUID?
    public var canvasHeight: CGFloat

    public init(
        strokes: [SketchStroke] = [],
        paperStyle: SketchPaperStyle = .blank,
        previewAttachmentId: UUID? = nil,
        canvasHeight: CGFloat = 240
    ) {
        self.strokes = strokes
        self.paperStyle = paperStyle
        self.previewAttachmentId = previewAttachmentId
        self.canvasHeight = canvasHeight
    }
}

/// Display density for inline attachments inside the note canvas.
public enum AttachmentDisplaySize: String, Codable, CaseIterable, Hashable, Sendable {
    case small
    case large
}

/// Polymorphic block segment inside a `NoteDocument`.
public enum DocumentSegment: Codable, Identifiable, Hashable, Sendable {
    case richText(id: UUID, paragraphs: [RichParagraph])
    case table(id: UUID, data: TableData)
    case attachment(id: UUID, attachmentId: UUID, displaySize: AttachmentDisplaySize)
    case sketch(id: UUID, sketchData: SketchPayload)
    case audio(id: UUID, attachmentId: UUID, duration: TimeInterval, transcript: String?)
    case bookmark(id: UUID, url: String, title: String?, descriptionText: String?)
    case divider(id: UUID)
    case database(id: UUID, databaseId: UUID, preferredViewType: DatabaseViewType?)
    case latex(id: UUID, expression: String)

    public var id: UUID {
        switch self {
        case .richText(let id, _): return id
        case .table(let id, _): return id
        case .attachment(let id, _, _): return id
        case .sketch(let id, _): return id
        case .audio(let id, _, _, _): return id
        case .bookmark(let id, _, _, _): return id
        case .divider(let id): return id
        case .database(let id, _, _): return id
        case .latex(let id, _): return id
        }
    }

    public var plainText: String {
        switch self {
        case .richText(_, let paragraphs):
            return paragraphs.map(\.plainText).joined(separator: "\n")
        case .table(_, let data):
            return data.plainText
        case .audio(_, _, _, let transcript):
            return transcript ?? ""
        case .bookmark(_, let url, let title, let descriptionText):
            return [title, descriptionText, url]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " — ")
        case .latex(_, let expression):
            return expression
        case .attachment, .sketch, .divider, .database:
            return ""
        }
    }
}

/// Versioned structured representation of a note's body.
public struct NoteDocument: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var segments: [DocumentSegment]

    public init(
        schemaVersion: Int = NoteDocument.currentSchemaVersion,
        segments: [DocumentSegment] = []
    ) {
        self.schemaVersion = schemaVersion
        self.segments = segments
    }

    public static func empty(defaultParagraphStyle: ParagraphStyle = .title) -> NoteDocument {
        NoteDocument(
            schemaVersion: currentSchemaVersion,
            segments: [
                .richText(
                    id: UUID(),
                    paragraphs: [
                        RichParagraph(style: defaultParagraphStyle, runs: [TextRun(text: "")])
                    ]
                )
            ]
        )
    }

    public static func fromPlainText(_ text: String) -> NoteDocument {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let paragraphs: [RichParagraph] = lines.enumerated().map { index, line in
            let style: ParagraphStyle = index == 0 ? .title : .body
            return RichParagraph(style: style, runs: [TextRun(text: line)])
        }
        return NoteDocument(
            schemaVersion: currentSchemaVersion,
            segments: [.richText(id: UUID(), paragraphs: paragraphs.isEmpty ? [RichParagraph(style: .title)] : paragraphs)]
        )
    }
}
