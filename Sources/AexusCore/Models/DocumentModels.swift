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
    case purple, pink, orange, mint, blue

    public var displayName: String { meta.name }
    public var hex: String { meta.hex }
    public var backgroundHex: String { meta.bgHex }
    public var rgbComponents: (red: Double, green: Double, blue: Double) { meta.rgb }

    private var meta: (name: String, hex: String, bgHex: String, rgb: (red: Double, green: Double, blue: Double)) {
        switch self {
        case .purple: return ("Purple", "#AF52DE", "#EBD9FA", (0.686, 0.322, 0.871))
        case .pink: return ("Pink", "#FF2D55", "#FFD6E0", (1.0, 0.176, 0.333))
        case .orange: return ("Orange", "#FF9500", "#FFE5C2", (1.0, 0.584, 0.0))
        case .mint: return ("Mint", "#00C7BE", "#CCF5F2", (0.0, 0.780, 0.745))
        case .blue: return ("Blue", "#007AFF", "#D1E7FF", (0.0, 0.478, 1.0))
        }
    }

    #if canImport(AppKit)
    public var nsColor: NSColor { let c = rgbComponents; return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1.0) }
    public var nsBackgroundColor: NSColor { let c = rgbComponents; return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 0.24) }
    #endif

    #if canImport(SwiftUI)
    public var swiftUIColor: Color { let c = rgbComponents; return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1.0) }
    public var swiftUIBackgroundColor: Color { let c = rgbComponents; return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 0.24) }
    #endif
}

/// Target of an inline link inside a text run.
public enum InlineLink: Codable, Hashable, Sendable {
    case url(String), note(noteId: UUID, title: String)
}

/// Inline styled span within a `RichParagraph`.
public struct TextRun: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID, text: String, isBold: Bool, isItalic: Bool, isUnderline: Bool, isStrikethrough: Bool, isInlineCode: Bool
    public var highlight: HighlightColor?, highlightHex: String?, textColorHex: String?, fontSizeDelta: CGFloat
    public var link: InlineLink?, tagName: String?, mathResult: String?, latexExpression: String?

    public init(
        id: UUID = UUID(), text: String = "", isBold: Bool = false, isItalic: Bool = false,
        isUnderline: Bool = false, isStrikethrough: Bool = false, isInlineCode: Bool = false,
        highlight: HighlightColor? = nil, highlightHex: String? = nil, textColorHex: String? = nil,
        fontSizeDelta: CGFloat = 0, link: InlineLink? = nil, tagName: String? = nil,
        mathResult: String? = nil, latexExpression: String? = nil
    ) {
        self.id = id; self.text = text; self.isBold = isBold; self.isItalic = isItalic
        self.isUnderline = isUnderline; self.isStrikethrough = isStrikethrough; self.isInlineCode = isInlineCode
        self.highlight = highlight; self.highlightHex = highlightHex; self.textColorHex = textColorHex
        self.fontSizeDelta = fontSizeDelta; self.link = link; self.tagName = tagName
        self.mathResult = mathResult; self.latexExpression = latexExpression
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, isBold, isItalic, isUnderline, isStrikethrough, isInlineCode
        case highlight, highlightHex, textColorHex, fontSizeDelta, link, tagName, mathResult, latexExpression
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        isUnderline = try c.decodeIfPresent(Bool.self, forKey: .isUnderline) ?? false
        isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough) ?? false
        isInlineCode = try c.decodeIfPresent(Bool.self, forKey: .isInlineCode) ?? false
        highlight = try c.decodeIfPresent(HighlightColor.self, forKey: .highlight)
        highlightHex = try c.decodeIfPresent(String.self, forKey: .highlightHex)
        textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex)
        fontSizeDelta = try c.decodeIfPresent(CGFloat.self, forKey: .fontSizeDelta) ?? 0
        link = try c.decodeIfPresent(InlineLink.self, forKey: .link)
        tagName = try c.decodeIfPresent(String.self, forKey: .tagName)
        mathResult = try c.decodeIfPresent(String.self, forKey: .mathResult)
        latexExpression = try c.decodeIfPresent(String.self, forKey: .latexExpression)
    }
}

/// Apple Notes-compatible paragraph styles.
public enum ParagraphStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case title, heading, subheading, body, monostyled, blockQuote, checklist, bulletList, dashedList, numberedList

    public var displayName: String {
        switch self {
        case .title: return "Title"; case .heading: return "Heading"; case .subheading: return "Subheading"
        case .body: return "Body"; case .monostyled: return "Monostyled"; case .blockQuote: return "Block Quote"
        case .checklist: return "Checklist"; case .bulletList: return "Bulleted List"
        case .dashedList: return "Dashed List"; case .numberedList: return "Numbered List"
        }
    }

    public var isListStyle: Bool { self == .checklist || self == .bulletList || self == .dashedList || self == .numberedList }
    public var isCollapsibleHeading: Bool { self == .title || self == .heading || self == .subheading }
}

/// Horizontal text alignment for a rich paragraph.
public enum ParagraphAlignment: String, Codable, CaseIterable, Hashable, Sendable { case leading, center, trailing }

/// Priority level for an in-page task or database item.
public enum TaskPriority: Int, Codable, CaseIterable, Comparable, Hashable, Sendable {
    case none = 0, low = 1, medium = 2, high = 3

    public static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool { lhs.rawValue < rhs.rawValue }
    public var displayName: String { meta.name }
    public var badgeSymbol: String? { meta.badge }
    public var badgeText: String { badgeSymbol ?? "" }
    public var symbolName: String { meta.symbol }
    public var colorHex: String { meta.hex }
    public var rgbComponents: (red: Double, green: Double, blue: Double) { meta.rgb }

    private var meta: (name: String, badge: String?, symbol: String, hex: String, rgb: (red: Double, green: Double, blue: Double)) {
        switch self {
        case .none: return ("None", nil, "minus", "#8E8E93", (0.557, 0.557, 0.576))
        case .low: return ("Low", "!", "exclamationmark", "#007AFF", (0.0, 0.478, 1.0))
        case .medium: return ("Medium", "!!", "exclamationmark.2", "#FF9500", (1.0, 0.584, 0.0))
        case .high: return ("High", "!!!", "exclamationmark.3", "#FF3B30", (1.0, 0.231, 0.188))
        }
    }

    #if canImport(SwiftUI)
    public var swiftUIColor: Color { let c = rgbComponents; return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1.0) }
    #endif
}

/// Optional structured task metadata attached to a `.checklist` `RichParagraph`.
public struct TaskMetadata: Codable, Hashable, Sendable {
    public var categoryId: UUID?, dueDate: Date?, hasTime: Bool, priority: TaskPriority, isFlagged: Bool, completedAt: Date?

    public init(
        categoryId: UUID? = nil, dueDate: Date? = nil, hasTime: Bool = false,
        priority: TaskPriority = .none, isFlagged: Bool = false, completedAt: Date? = nil
    ) {
        self.categoryId = categoryId; self.dueDate = dueDate; self.hasTime = hasTime
        self.priority = priority; self.isFlagged = isFlagged; self.completedAt = completedAt
    }

    public var hasVisibleChips: Bool { categoryId != nil || dueDate != nil || priority != .none || isFlagged }
    private enum CodingKeys: String, CodingKey { case categoryId, dueDate, hasTime, priority, isFlagged, completedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        categoryId = try c.decodeIfPresent(UUID.self, forKey: .categoryId)
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        hasTime = try c.decodeIfPresent(Bool.self, forKey: .hasTime) ?? false
        priority = try c.decodeIfPresent(TaskPriority.self, forKey: .priority) ?? .none
        isFlagged = try c.decodeIfPresent(Bool.self, forKey: .isFlagged) ?? false
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
    }
}

/// A single structured paragraph inside a rich text document segment.
public struct RichParagraph: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID, style: ParagraphStyle, runs: [TextRun], isChecked: Bool, indentLevel: Int
    public var isCollapsed: Bool, codeLanguage: String?, alignment: ParagraphAlignment, taskMeta: TaskMetadata?

    public init(
        id: UUID = UUID(), style: ParagraphStyle = .body, runs: [TextRun] = [TextRun()],
        isChecked: Bool = false, indentLevel: Int = 0, isCollapsed: Bool = false,
        codeLanguage: String? = nil, alignment: ParagraphAlignment = .leading, taskMeta: TaskMetadata? = nil
    ) {
        self.id = id; self.style = style; self.runs = runs; self.isChecked = isChecked
        self.indentLevel = indentLevel; self.isCollapsed = isCollapsed; self.codeLanguage = codeLanguage
        self.alignment = alignment; self.taskMeta = taskMeta
    }

    private enum CodingKeys: String, CodingKey { case id, style, runs, isChecked, indentLevel, isCollapsed, codeLanguage, alignment, taskMeta }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        style = try c.decodeIfPresent(ParagraphStyle.self, forKey: .style) ?? .body
        runs = try c.decodeIfPresent([TextRun].self, forKey: .runs) ?? [TextRun()]
        isChecked = try c.decodeIfPresent(Bool.self, forKey: .isChecked) ?? false
        indentLevel = try c.decodeIfPresent(Int.self, forKey: .indentLevel) ?? 0
        isCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        codeLanguage = try c.decodeIfPresent(String.self, forKey: .codeLanguage)
        alignment = try c.decodeIfPresent(ParagraphAlignment.self, forKey: .alignment) ?? .leading
        taskMeta = try c.decodeIfPresent(TaskMetadata.self, forKey: .taskMeta)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(style, forKey: .style); try c.encode(runs, forKey: .runs)
        try c.encode(isChecked, forKey: .isChecked); try c.encode(indentLevel, forKey: .indentLevel)
        try c.encode(isCollapsed, forKey: .isCollapsed); try c.encodeIfPresent(codeLanguage, forKey: .codeLanguage)
        try c.encode(alignment, forKey: .alignment); try c.encodeIfPresent(taskMeta, forKey: .taskMeta)
    }

    public var plainText: String {
        if runs.isEmpty { return "" }
        if runs.count == 1 { return runs[0].text }
        return runs.map(\.text).joined()
    }
}

/// Embedded grid table data inside a note document.
public struct TableData: Codable, Hashable, Sendable {
    public var rows: [[String]], hasHeaderRow: Bool, columnWidths: [CGFloat]?
    public init(rows: [[String]] = [["", ""], ["", ""]], hasHeaderRow: Bool = true, columnWidths: [CGFloat]? = nil) {
        self.rows = rows; self.hasHeaderRow = hasHeaderRow; self.columnWidths = columnWidths
    }
    public var rowCount: Int { rows.count }
    public var columnCount: Int { rows.map(\.count).max() ?? 0 }
    public var plainText: String { rows.map { $0.joined(separator: "\t") }.joined(separator: "\n") }
}

public enum SketchTool: String, Codable, CaseIterable, Hashable, Sendable { case pen, marker, highlighter }
public enum SketchPaperStyle: String, Codable, CaseIterable, Hashable, Sendable { case blank, lined, grid, dotted }
public enum AttachmentDisplaySize: String, Codable, CaseIterable, Hashable, Sendable { case small, large }

public struct SketchPoint: Codable, Hashable, Sendable {
    public var x: CGFloat, y: CGFloat, pressure: CGFloat
    public init(x: CGFloat, y: CGFloat, pressure: CGFloat = 1.0) { self.x = x; self.y = y; self.pressure = pressure }
}

public struct SketchStroke: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID, tool: SketchTool, colorHex: String, lineWidth: CGFloat, opacity: CGFloat, points: [SketchPoint]
    public init(id: UUID = UUID(), tool: SketchTool = .pen, colorHex: String = "#1C1C1E", lineWidth: CGFloat = 2.5, opacity: CGFloat = 1.0, points: [SketchPoint] = []) {
        self.id = id; self.tool = tool; self.colorHex = colorHex; self.lineWidth = lineWidth; self.opacity = opacity; self.points = points
    }
}

public struct SketchPayload: Codable, Hashable, Sendable {
    public var strokes: [SketchStroke], paperStyle: SketchPaperStyle, previewAttachmentId: UUID?, canvasHeight: CGFloat
    public init(strokes: [SketchStroke] = [], paperStyle: SketchPaperStyle = .blank, previewAttachmentId: UUID? = nil, canvasHeight: CGFloat = 240) {
        self.strokes = strokes; self.paperStyle = paperStyle; self.previewAttachmentId = previewAttachmentId; self.canvasHeight = canvasHeight
    }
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
    case drawioDiagram(id: UUID, diagramId: UUID, caption: String?)
    case latex(id: UUID, expression: String)

    public var id: UUID {
        switch self {
        case .richText(let id, _), .table(let id, _), .attachment(let id, _, _), .sketch(let id, _),
             .audio(let id, _, _, _), .bookmark(let id, _, _, _), .divider(let id),
             .database(let id, _, _), .drawioDiagram(let id, _, _), .latex(let id, _): return id
        }
    }

    fileprivate var referencedAttachmentId: UUID? {
        switch self {
        case .attachment(_, let id, _), .audio(_, let id, _, _): return id
        case .sketch(_, let sketch): return sketch.previewAttachmentId
        default: return nil
        }
    }

    public var plainText: String {
        switch self {
        case .richText(_, let paragraphs): return paragraphs.map(\.plainText).joined(separator: "\n")
        case .table(_, let data): return data.plainText
        case .audio(_, _, _, let transcript): return transcript ?? ""
        case .bookmark(_, let url, let title, let descriptionText):
            return [title, descriptionText, url].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " — ")
        case .drawioDiagram(_, _, let caption): return caption ?? ""
        case .latex(_, let expression): return expression
        case .attachment, .sketch, .divider, .database: return ""
        }
    }
}

/// Versioned structured representation of a note's body.
public struct NoteDocument: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int, segments: [DocumentSegment]

    public init(schemaVersion: Int = NoteDocument.currentSchemaVersion, segments: [DocumentSegment] = []) {
        self.schemaVersion = schemaVersion; self.segments = segments
    }

    public var extractedTitle: String {
        for segment in segments {
            for rawLine in segment.plainText.split(separator: "\n", omittingEmptySubsequences: true) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return ""
    }

    public var referencedAttachmentIds: [UUID] { segments.compactMap(\.referencedAttachmentId) }
    public func segmentId(forAttachment attachmentId: UUID) -> UUID? { segments.first { $0.referencedAttachmentId == attachmentId }?.id }

    public func paragraphId(matchingSearchSnippet snippet: String, terms: [String]) -> UUID? {
        guard let line = snippet.split(separator: "\n").first(where: { $0.contains("<mark>") }),
              let opening = line.range(of: "<mark>"),
              let closing = line.range(of: "</mark>", range: opening.upperBound..<line.endIndex) else { return nil }
        let term = String(line[opening.upperBound..<closing.lowerBound])
        guard terms.contains(where: { !$0.isEmpty && term.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }) else { return nil }

        let context = line.replacingOccurrences(of: "<mark>", with: "").replacingOccurrences(of: "</mark>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "…")))
        var matches: [UUID] = [], contextualMatches: [UUID] = []
        for segment in segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs {
                let text = paragraph.plainText
                guard text.localizedCaseInsensitiveContains(term) else { continue }
                matches.append(paragraph.id)
                if !context.isEmpty && text.localizedCaseInsensitiveContains(context) { contextualMatches.append(paragraph.id) }
            }
        }
        if contextualMatches.count == 1 { return contextualMatches.first }
        return matches.count == 1 ? matches.first : nil
    }

    mutating func remapAttachmentReferences(_ ids: [UUID: UUID]) {
        segments = segments.map { segment in
            switch segment {
            case .attachment(let id, let attachmentId, let size): return .attachment(id: id, attachmentId: ids[attachmentId] ?? attachmentId, displaySize: size)
            case .audio(let id, let attachmentId, let duration, let transcript): return .audio(id: id, attachmentId: ids[attachmentId] ?? attachmentId, duration: duration, transcript: transcript)
            case .sketch(let id, var sketch):
                if let oldId = sketch.previewAttachmentId, let newId = ids[oldId] { sketch.previewAttachmentId = newId }
                return .sketch(id: id, sketchData: sketch)
            default: return segment
            }
        }
    }

    public mutating func removeAttachmentReferences(to attachmentId: UUID) {
        segments = segments.compactMap { segment in
            switch segment {
            case .attachment(_, let id, _) where id == attachmentId: return nil
            case .audio(_, let id, _, _) where id == attachmentId: return nil
            case .sketch(let id, var payload) where payload.previewAttachmentId == attachmentId:
                payload.previewAttachmentId = nil; return .sketch(id: id, sketchData: payload)
            default: return segment
            }
        }
    }

    public static func empty(defaultParagraphStyle: ParagraphStyle = .body) -> NoteDocument {
        NoteDocument(schemaVersion: currentSchemaVersion, segments: [.richText(id: UUID(), paragraphs: [RichParagraph(style: defaultParagraphStyle, runs: [TextRun(text: "")])])])
    }

    public static func fromPlainText(_ text: String) -> NoteDocument {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let paragraphs = lines.map { RichParagraph(style: .body, runs: [TextRun(text: $0)]) }
        return NoteDocument(schemaVersion: currentSchemaVersion, segments: [.richText(id: UUID(), paragraphs: paragraphs.isEmpty ? [RichParagraph(style: .body)] : paragraphs)])
    }
}
