import Foundation
import CoreGraphics
#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Notion Block & Page Appearance Tokens

/// Adaptive Notion-grade block & callout color tones aligned with Sequoia Light Paper & Dark surfaces.
public enum BlockColorTone: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case `default`
    case gray
    case brown
    case orange
    case yellow
    case green
    case blue
    case purple
    case pink
    case red

    // Convenience semantic aliases for cross-module & test ergonomics
    public static var amber: BlockColorTone { .yellow }
    public static var teal: BlockColorTone { .green }
    public static var emerald: BlockColorTone { .green }
    public static var indigo: BlockColorTone { .purple }
    public static var cyan: BlockColorTone { .blue }
    public static var rose: BlockColorTone { .pink }

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: return "Default"
        case .gray: return "Gray"
        case .brown: return "Brown"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .pink: return "Pink"
        case .red: return "Red"
        }
    }

    public var lightBackgroundHex: String {
        switch self {
        case .default: return "#FFFFFF00"
        case .gray: return "#F1F1EF"
        case .brown: return "#F4EEEE"
        case .orange: return "#FBECDD"
        case .yellow: return "#FBF3DB"
        case .green: return "#EDF3EC"
        case .blue: return "#E7F3F8"
        case .purple: return "#F4F0F7"
        case .pink: return "#F9EEF3"
        case .red: return "#FDEBEC"
        }
    }

    public var darkBackgroundHex: String {
        switch self {
        case .default: return "#00000000"
        case .gray: return "#2F2F32"
        case .brown: return "#3D2C24"
        case .orange: return "#49311F"
        case .yellow: return "#443721"
        case .green: return "#22382C"
        case .blue: return "#1B3548"
        case .purple: return "#362843"
        case .pink: return "#442736"
        case .red: return "#472826"
        }
    }

    public var lightInkHex: String {
        switch self {
        case .default: return "#1D1D1F"
        case .gray: return "#606663"
        case .brown: return "#876046"
        case .orange: return "#AC581C"
        case .yellow: return "#8A6C16"
        case .green: return "#2E7353"
        case .blue: return "#246BAC"
        case .purple: return "#7953A1"
        case .pink: return "#A74772"
        case .red: return "#B74940"
        }
    }

    public var darkInkHex: String {
        switch self {
        case .default: return "#ECECEE"
        case .gray: return "#C0C5C2"
        case .brown: return "#D6B599"
        case .orange: return "#F1B37E"
        case .yellow: return "#DECA79"
        case .green: return "#92C5A8"
        case .blue: return "#94BCE5"
        case .purple: return "#BCA1D8"
        case .pink: return "#E0A0BD"
        case .red: return "#E8A49B"
        }
    }

    public var swatchHex: String {
        switch self {
        case .default: return "#8E8E93"
        case .gray: return "#8E8E93"
        case .brown: return "#A27452"
        case .orange: return "#FF9500"
        case .yellow: return "#E5A900"
        case .green: return "#34C759"
        case .blue: return "#007AFF"
        case .purple: return "#AF52DE"
        case .pink: return "#FF2D55"
        case .red: return "#FF3B30"
        }
    }
}

/// Page-level typography preset matching Notion's Default / Serif / Mono page switch.
public enum BlockPageFontStyle: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case `default`
    case serif
    case mono

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: return "Sans"
        case .serif: return "Serif"
        case .mono: return "Mono"
        }
    }

    #if canImport(SwiftUI)
    public var swiftUIDesign: Font.Design {
        switch self {
        case .default: return .default
        case .serif: return .serif
        case .mono: return .monospaced
        }
    }
    #endif
}

/// Curated editorial cover banner presets for `BlockPage.coverStyle`.
public enum BlockPageCoverPreset: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case paper
    case ocean
    case sage
    case dusk
    case amber
    case royal
    case rose
    case graphite
    case sunset
    case sand
    case aurora
    case midnight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .paper: return "Warm Paper"
        case .ocean: return "Nordic Ocean"
        case .sage: return "Botanical Sage"
        case .dusk: return "Twilight Dusk"
        case .amber: return "Golden Amber"
        case .royal: return "Royal Iris"
        case .rose: return " Velvet Rose"
        case .graphite: return "Carbon Mist"
        case .sunset: return "Amber Sunset"
        case .sand: return "Golden Sand"
        case .aurora: return "Nordic Aurora"
        case .midnight: return "Midnight Ink"
        }
    }

    public var lightGradientHexes: (start: String, end: String) {
        switch self {
        case .paper: return ("#F5EFE4", "#E6DAC6")
        case .ocean: return ("#DCEBFA", "#B8D7F4")
        case .sage: return ("#DFECE2", "#BED8C5")
        case .dusk: return ("#E4E0F5", "#C5BFE8")
        case .amber: return ("#FBECC9", "#F3D18E")
        case .royal: return ("#EDE2FA", "#D3B8F3")
        case .rose: return ("#FCE2EA", "#F4B9CC")
        case .graphite: return ("#E8E9EC", "#CFD2D9")
        case .sunset: return ("#FFE5D2", "#FFF0D6")
        case .sand: return ("#FBF0D4", "#F4E1B2")
        case .aurora: return ("#D3F6F2", "#DCF0FF")
        case .midnight: return ("#DCE1F7", "#E8ECFC")
        }
    }

    public var darkGradientHexes: (start: String, end: String) {
        switch self {
        case .paper: return ("#332D24", "#24201A")
        case .ocean: return ("#182E45", "#112031")
        case .sage: return ("#1D3327", "#14241B")
        case .dusk: return ("#292442", "#1B182E")
        case .amber: return ("#3E3019", "#292011")
        case .royal: return ("#332248", "#211630")
        case .rose: return ("#40202C", "#2A151D")
        case .graphite: return ("#2B2D31", "#1D1E22")
        case .sunset: return ("#3F2519", "#462E19")
        case .sand: return ("#3B3019", "#2D2516")
        case .aurora: return ("#143437", "#1B3045")
        case .midnight: return ("#15192C", "#202746")
        }
    }
}

/// Code language normalization ported from `Aexus-Bot` `mission-notebook/core/codeLanguages.ts`.
public enum BlockCodeLanguage: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case text
    case swift
    case python
    case typescript
    case javascript
    case rust
    case go
    case sql
    case json
    case yaml
    case html
    case css
    case shellscript
    case markdown
    case mermaid

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .text: return "Plain Text"
        case .swift: return "Swift"
        case .python: return "Python"
        case .typescript: return "TypeScript"
        case .javascript: return "JavaScript"
        case .rust: return "Rust"
        case .go: return "Go"
        case .sql: return "SQL"
        case .json: return "JSON"
        case .yaml: return "YAML"
        case .html: return "HTML"
        case .css: return "CSS"
        case .shellscript: return "Shell"
        case .markdown: return "Markdown"
        case .mermaid: return "Mermaid"
        }
    }

    private static let aliases: [String: BlockCodeLanguage] = [
        "js": .javascript, "jsx": .javascript,
        "ts": .typescript, "tsx": .typescript,
        "py": .python,
        "sh": .shellscript, "bash": .shellscript, "zsh": .shellscript, "shell": .shellscript,
        "yml": .yaml,
        "md": .markdown,
        "rs": .rust,
        "golang": .go,
        "txt": .text, "plaintext": .text, "plain": .text
    ]

    public static func normalize(_ raw: String?) -> String {
        guard let raw else { return BlockCodeLanguage.text.rawValue }
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowered.isEmpty { return BlockCodeLanguage.text.rawValue }
        if let mapped = aliases[lowered] { return mapped.rawValue }
        if let exact = BlockCodeLanguage(rawValue: lowered) { return exact.rawValue }
        return lowered
    }
}

// MARK: - Slash Command Categories & Block Types

/// Category tabs inside `SlashCommandMenu` matching `Aexus-Bot` `SlashCategories.tsx`.
public enum SlashCommandCategory: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case all
    case basic
    case layout
    case database
    case embeds
    case advanced

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "All"
        case .basic: return "Basic"
        case .layout: return "Columns"
        case .database: return "Database"
        case .embeds: return "Links & Embeds"
        case .advanced: return "Advanced"
        }
    }
}

/// Complete Notion-style block types supported by `BlockPage`.
public enum PageBlockType: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case paragraph
    case heading1
    case heading2
    case heading3
    case todo
    case bulletList
    case numberedList
    case toggle
    case callout
    case quote
    case codeBlock
    case equation
    case divider
    case columnList
    case subpageLink
    case syncedBlock
    case inlineDatabase
    case mindMapEmbed
    case tableOfContents
    case bookmark
    case simpleTable

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let direct = PageBlockType(rawValue: raw) {
            self = direct
            return
        }
        switch raw {
        case "checkListItem", "checklist": self = .todo
        case "bulletListItem": self = .bulletList
        case "numberedListItem": self = .numberedList
        case "toggleListItem": self = .toggle
        case "pageLink": self = .subpageLink
        case "databaseView": self = .inlineDatabase
        case "studyExcerptEmbed": self = .quote
        case "heading": self = .heading1
        default: self = .paragraph
        }
    }

    public var displayName: String {
        switch self {
        case .paragraph: return "Text"
        case .heading1: return "Heading 1"
        case .heading2: return "Heading 2"
        case .heading3: return "Heading 3"
        case .todo: return "To-do List"
        case .bulletList: return "Bulleted List"
        case .numberedList: return "Numbered List"
        case .toggle: return "Toggle List"
        case .callout: return "Callout"
        case .quote: return "Quote"
        case .codeBlock: return "Code Block"
        case .equation: return "Math Equation"
        case .divider: return "Divider"
        case .columnList: return "Columns (2 / 3)"
        case .subpageLink: return "Sub-page Link"
        case .syncedBlock: return "Synced Block"
        case .inlineDatabase: return "Inline Database"
        case .mindMapEmbed: return "Mind Map Embed"
        case .tableOfContents: return "Table of Contents"
        case .bookmark: return "Web Bookmark"
        case .simpleTable: return "Table"
        }
    }

    public var subtitle: String {
        switch self {
        case .paragraph: return "Plain or styled body paragraph"
        case .heading1: return "Large section heading (#)"
        case .heading2: return "Medium section heading (##)"
        case .heading3: return "Compact subsection heading (###)"
        case .todo: return "Track actionable tasks with checkboxes ([])"
        case .bulletList: return "Create a simple bulleted list (-)"
        case .numberedList: return "Create an ordered numbered list (1.)"
        case .toggle: return "Collapsible header with nested child blocks"
        case .callout: return "Highlighted box with custom icon & tint"
        case .quote: return "Editorial block quotation (>)"
        case .codeBlock: return "Syntax-labeled code snippet with line numbers (```)"
        case .equation: return "Display LaTeX mathematical expression ($$)"
        case .divider: return "Crisp horizontal rule (---)"
        case .columnList: return "Side-by-side 2 or 3 column layout"
        case .subpageLink: return "Create or link a nested child page"
        case .syncedBlock: return "Mirror blocks live across multiple pages"
        case .inlineDatabase: return "Embed a multi-view Table / Board / Timeline database"
        case .mindMapEmbed: return "Embed an XMind workbook reference card"
        case .tableOfContents: return "Live auto-generated outline of page headings"
        case .bookmark: return "Rich link card with title and URL"
        case .simpleTable: return "Editable simple table with header row"
        }
    }

    public var systemImage: String {
        switch self {
        case .paragraph: return "text.alignleft"
        case .heading1: return "list.dash.header.rectangle"
        case .heading2: return "text.justify.left"
        case .heading3: return "doc.plaintext"
        case .todo: return "checkmark.square"
        case .bulletList: return "list.bullet"
        case .numberedList: return "list.number"
        case .toggle: return "chevron.right.square"
        case .callout: return "lightbulb"
        case .quote: return "text.quote"
        case .codeBlock: return "chevron.left.forwardslash.chevron.right"
        case .equation: return "function"
        case .divider: return "minus"
        case .columnList: return "rectangle.split.2x1"
        case .subpageLink: return "doc.text"
        case .syncedBlock: return "arrow.triangle.2.circlepath"
        case .inlineDatabase: return "tablecells"
        case .mindMapEmbed: return "arrow.triangle.branch"
        case .tableOfContents: return "list.bullet.indent"
        case .bookmark: return "link"
        case .simpleTable: return "tablecells"
        }
    }

    public var shortcutBadge: String? {
        switch self {
        case .heading1: return "#"
        case .heading2: return "##"
        case .heading3: return "###"
        case .todo: return "[]"
        case .bulletList: return "-"
        case .numberedList: return "1."
        case .toggle: return ">>"
        case .quote: return ">"
        case .codeBlock: return "```"
        case .equation: return "$$"
        case .divider: return "---"
        default: return nil
        }
    }

    public var slashCategory: SlashCommandCategory {
        switch self {
        case .paragraph, .heading1, .heading2, .heading3, .todo, .bulletList, .numberedList, .toggle, .quote, .callout, .divider, .simpleTable:
            return .basic
        case .columnList:
            return .layout
        case .inlineDatabase:
            return .database
        case .mindMapEmbed, .subpageLink, .bookmark:
            return .embeds
        case .codeBlock, .equation, .syncedBlock, .tableOfContents:
            return .advanced
        }
    }

    public var slashAliases: [String] {
        switch self {
        case .paragraph: return ["text", "p", "body", "paragraph", "正文", "文本"]
        case .heading1: return ["h1", "heading1", "title", "标题1", "一级标题"]
        case .heading2: return ["h2", "heading2", "subtitle", "标题2", "二级标题"]
        case .heading3: return ["h3", "heading3", "标题3", "三级标题"]
        case .todo: return ["todo", "task", "check", "checkbox", "待办", "任务"]
        case .bulletList: return ["bullet", "ul", "list", "无序列表", "列表"]
        case .numberedList: return ["number", "ol", "ordered", "有序列表", "编号"]
        case .toggle: return ["toggle", "collapse", "fold", "折叠", "展开"]
        case .callout: return ["callout", "tip", "info", "alert", "提示", "高亮框"]
        case .quote: return ["quote", "blockquote", "引用"]
        case .codeBlock: return ["code", "snippet", "swift", "python", "代码"]
        case .equation: return ["math", "latex", "equation", "formula", "公式"]
        case .divider: return ["divider", "hr", "line", "分割线"]
        case .columnList: return ["columns", "2col", "3col", "split", "grid", "分栏", "两列", "三列"]
        case .subpageLink: return ["page", "subpage", "child", "子页面", "页面"]
        case .syncedBlock: return ["sync", "synced", "mirror", "同步块"]
        case .inlineDatabase: return ["database", "db", "table", "board", "kanban", "timeline", "数据库", "看板", "表格"]
        case .mindMapEmbed: return ["mindmap", "xmind", "map", "思维导图", "导图"]
        case .tableOfContents: return ["toc", "outline", "contents", "目录", "大纲"]
        case .bookmark: return ["bookmark", "url", "link", "书签", "链接"]
        case .simpleTable: return ["table", "grid", "rows", "columns", "表格", "简易表格"]
        }
    }

    public var isHeading: Bool {
        switch self {
        case .heading1, .heading2, .heading3: return true
        default: return false
        }
    }

    public var headingLevel: Int? {
        switch self {
        case .heading1: return 1
        case .heading2: return 2
        case .heading3: return 3
        default: return nil
        }
    }

    public var isListBlock: Bool {
        switch self {
        case .todo, .bulletList, .numberedList: return true
        default: return false
        }
    }

    public var supportsInlineText: Bool {
        switch self {
        case .paragraph, .heading1, .heading2, .heading3, .todo, .bulletList, .numberedList, .toggle, .callout, .quote, .codeBlock, .equation:
            return true
        case .divider, .columnList, .subpageLink, .syncedBlock, .inlineDatabase, .mindMapEmbed, .tableOfContents, .bookmark, .simpleTable:
            return false
        }
    }
}

// MARK: - Multi-Column & Block Value Models

/// A single column inside a `.columnList` block, holding its proportional width ratio and independent block stack.
public struct PageColumn: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var widthRatio: Double
    public var blocks: [PageBlock]

    public init(
        id: UUID = UUID(),
        widthRatio: Double = 0.5,
        blocks: [PageBlock] = [.paragraph("")]
    ) {
        self.id = id
        self.widthRatio = max(0.15, widthRatio)
        self.blocks = blocks.isEmpty ? [.paragraph("")] : blocks
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case widthRatio
        case blocks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.widthRatio = max(0.15, try c.decodeIfPresent(Double.self, forKey: .widthRatio) ?? 0.5)
        let decodedBlocks = try c.decodeIfPresent([PageBlock].self, forKey: .blocks) ?? []
        self.blocks = decodedBlocks.isEmpty ? [.paragraph("")] : decodedBlocks
    }
}

/// Core Notion block unit supporting recursive nesting (`children`), multi-column stacks (`columns`),
/// rich inline spans (`richRuns`), synced blocks (`syncedSourceId`), and cross-module embeds.
public struct PageBlock: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var type: PageBlockType
    public var text: String
    public var richRuns: [TextRun]
    public var isChecked: Bool
    public var isExpanded: Bool
    public var indentLevel: Int
    public var calloutIcon: String
    public var colorTone: BlockColorTone
    public var textColorTone: BlockColorTone
    public var codeLanguage: String
    public var showLineNumbers: Bool
    public var wrapCode: Bool
    public var columns: [PageColumn]
    public var children: [PageBlock]
    public var targetPageId: UUID?
    public var syncedSourceId: UUID?
    public var inlineDatabaseId: UUID?
    public var embeddedEntityId: UUID?
    public var embeddedDocumentId: UUID?
    public var embeddedPageIndex: Int?
    public var bookmarkURL: String?
    public var metadata: [String: String]

    public init(
        id: UUID = UUID(),
        type: PageBlockType = .paragraph,
        text: String = "",
        richRuns: [TextRun] = [],
        isChecked: Bool = false,
        isExpanded: Bool = true,
        indentLevel: Int = 0,
        calloutIcon: String = "💡",
        colorTone: BlockColorTone = .default,
        textColorTone: BlockColorTone = .default,
        codeLanguage: String = "swift",
        showLineNumbers: Bool = true,
        wrapCode: Bool = false,
        columns: [PageColumn] = [],
        children: [PageBlock] = [],
        targetPageId: UUID? = nil,
        syncedSourceId: UUID? = nil,
        inlineDatabaseId: UUID? = nil,
        embeddedEntityId: UUID? = nil,
        embeddedDocumentId: UUID? = nil,
        embeddedPageIndex: Int? = nil,
        bookmarkURL: String? = nil,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.type = type
        self.text = text
        self.richRuns = richRuns
        self.isChecked = isChecked
        self.isExpanded = isExpanded
        self.indentLevel = max(0, indentLevel)
        self.calloutIcon = calloutIcon
        self.colorTone = colorTone
        self.textColorTone = textColorTone
        self.codeLanguage = BlockCodeLanguage.normalize(codeLanguage)
        self.showLineNumbers = showLineNumbers
        self.wrapCode = wrapCode
        self.columns = columns
        self.children = children
        self.targetPageId = targetPageId
        self.syncedSourceId = syncedSourceId
        self.inlineDatabaseId = inlineDatabaseId
        self.embeddedEntityId = embeddedEntityId
        self.embeddedDocumentId = embeddedDocumentId
        self.embeddedPageIndex = embeddedPageIndex
        self.bookmarkURL = bookmarkURL
        self.metadata = metadata
    }

    // MARK: - Simple Table Storage (Stored in metadata for 100% Schema Compatibility)

    public var tableRows: [[String]] {
        get {
            guard let json = metadata["tableRowsJSON"],
                  let data = json.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([[String]].self, from: data),
                  !decoded.isEmpty else {
                return [
                    [L10n.t("列 1", "Column 1"), L10n.t("列 2", "Column 2"), L10n.t("列 3", "Column 3")],
                    ["", "", ""],
                    ["", "", ""]
                ]
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                metadata["tableRowsJSON"] = String(decoding: data, as: UTF8.self)
            }
        }
    }

    public var tableHasHeaderRow: Bool {
        get { metadata["tableHasHeaderRow"] != "0" }
        set { metadata["tableHasHeaderRow"] = newValue ? "1" : "0" }
    }

    public static func simpleTable(rows: [[String]]? = nil) -> PageBlock {
        var block = PageBlock(type: .simpleTable)
        if let rows {
            block.tableRows = rows
        }
        block.tableHasHeaderRow = true
        return block
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, text, richRuns, isChecked, isExpanded, indentLevel
        case calloutIcon, colorTone, textColorTone, codeLanguage, showLineNumbers, wrapCode
        case columns, children, targetPageId, syncedSourceId, inlineDatabaseId
        case embeddedEntityId, embeddedDocumentId, embeddedPageIndex, bookmarkURL, metadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.type = try c.decodeIfPresent(PageBlockType.self, forKey: .type) ?? .paragraph
        self.text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.richRuns = try c.decodeIfPresent([TextRun].self, forKey: .richRuns) ?? []
        self.isChecked = try c.decodeIfPresent(Bool.self, forKey: .isChecked) ?? false
        self.isExpanded = try c.decodeIfPresent(Bool.self, forKey: .isExpanded) ?? true
        self.indentLevel = max(0, try c.decodeIfPresent(Int.self, forKey: .indentLevel) ?? 0)
        self.calloutIcon = try c.decodeIfPresent(String.self, forKey: .calloutIcon) ?? "💡"
        self.colorTone = try c.decodeIfPresent(BlockColorTone.self, forKey: .colorTone) ?? .default
        self.textColorTone = try c.decodeIfPresent(BlockColorTone.self, forKey: .textColorTone) ?? .default
        self.codeLanguage = BlockCodeLanguage.normalize(try c.decodeIfPresent(String.self, forKey: .codeLanguage))
        self.showLineNumbers = try c.decodeIfPresent(Bool.self, forKey: .showLineNumbers) ?? true
        self.wrapCode = try c.decodeIfPresent(Bool.self, forKey: .wrapCode) ?? false
        self.columns = try c.decodeIfPresent([PageColumn].self, forKey: .columns) ?? []
        self.children = try c.decodeIfPresent([PageBlock].self, forKey: .children) ?? []
        self.targetPageId = try c.decodeIfPresent(UUID.self, forKey: .targetPageId)
        self.syncedSourceId = try c.decodeIfPresent(UUID.self, forKey: .syncedSourceId)
        self.inlineDatabaseId = try c.decodeIfPresent(UUID.self, forKey: .inlineDatabaseId)
        self.embeddedEntityId = try c.decodeIfPresent(UUID.self, forKey: .embeddedEntityId)
        self.embeddedDocumentId = try c.decodeIfPresent(UUID.self, forKey: .embeddedDocumentId)
        self.embeddedPageIndex = try c.decodeIfPresent(Int.self, forKey: .embeddedPageIndex)
        self.bookmarkURL = try c.decodeIfPresent(String.self, forKey: .bookmarkURL)
        self.metadata = try c.decodeIfPresent([String: String].self, forKey: .metadata) ?? [:]
    }

    // MARK: Ergonomic Static Constructors

    public static func paragraph(_ text: String = "", colorTone: BlockColorTone = .default) -> PageBlock {
        PageBlock(type: .paragraph, text: text, colorTone: colorTone)
    }

    public static func heading1(_ text: String) -> PageBlock {
        PageBlock(type: .heading1, text: text)
    }

    public static func heading2(_ text: String) -> PageBlock {
        PageBlock(type: .heading2, text: text)
    }

    public static func heading3(_ text: String) -> PageBlock {
        PageBlock(type: .heading3, text: text)
    }

    public static func todo(_ text: String, isChecked: Bool = false) -> PageBlock {
        PageBlock(type: .todo, text: text, isChecked: isChecked)
    }

    public static func bulletList(_ text: String) -> PageBlock {
        PageBlock(type: .bulletList, text: text)
    }

    public static func numberedList(_ text: String) -> PageBlock {
        PageBlock(type: .numberedList, text: text)
    }

    public static func toggle(_ text: String, isExpanded: Bool = true, children: [PageBlock] = []) -> PageBlock {
        PageBlock(type: .toggle, text: text, isExpanded: isExpanded, children: children)
    }

    public static func callout(
        _ text: String,
        icon: String = "💡",
        tone: BlockColorTone = .blue
    ) -> PageBlock {
        PageBlock(type: .callout, text: text, calloutIcon: icon, colorTone: tone)
    }

    public static func quote(_ text: String) -> PageBlock {
        PageBlock(type: .quote, text: text)
    }

    public static func codeBlock(_ code: String, language: String = "swift", showLineNumbers: Bool = true) -> PageBlock {
        PageBlock(type: .codeBlock, text: code, codeLanguage: language, showLineNumbers: showLineNumbers)
    }

    public static func equation(_ latex: String) -> PageBlock {
        PageBlock(type: .equation, text: latex)
    }

    public static func divider() -> PageBlock {
        PageBlock(type: .divider)
    }

    public static func columnList(columnCount: Int = 2) -> PageBlock {
        let clamped = min(max(2, columnCount), 3)
        let ratio = 1.0 / Double(clamped)
        let cols = (0..<clamped).map { _ in
            PageColumn(widthRatio: ratio, blocks: [.paragraph("")])
        }
        return PageBlock(type: .columnList, columns: cols)
    }

    public static func columnList(columns: [PageColumn]) -> PageBlock {
        PageBlock(type: .columnList, columns: BlockTreeEngine.normalizeColumnRatios(columns))
    }

    public static func subpageLink(_ pageId: UUID, title: String = "Untitled Page") -> PageBlock {
        PageBlock(type: .subpageLink, text: title, targetPageId: pageId)
    }

    public static func syncedBlock(sourceId: UUID, blocks: [PageBlock] = [], title: String = "Synced Block") -> PageBlock {
        PageBlock(type: .syncedBlock, text: title, children: blocks, syncedSourceId: sourceId)
    }

    public static func inlineDatabase(_ databaseId: UUID?, title: String = "") -> PageBlock {
        PageBlock(type: .inlineDatabase, text: title, inlineDatabaseId: databaseId)
    }

    public static func mindMapEmbed(mindMapId: UUID, title: String, summary: String = "") -> PageBlock {
        var meta: [String: String] = [:]
        if !summary.isEmpty { meta["summary"] = summary }
        return PageBlock(
            type: .mindMapEmbed,
            text: title,
            embeddedEntityId: mindMapId,
            metadata: meta
        )
    }

    public static func tableOfContents() -> PageBlock {
        PageBlock(type: .tableOfContents)
    }

    public static func bookmark(url: String, title: String = "", description: String = "") -> PageBlock {
        var meta: [String: String] = [:]
        if !description.isEmpty { meta["description"] = description }
        return PageBlock(
            type: .bookmark,
            text: title.isEmpty ? url : title,
            bookmarkURL: url,
            metadata: meta
        )
    }

    /// Resolved plain text for this single block (excluding nested children).
    public var ownPlainText: String {
        if !text.isEmpty {
            return text
        }
        if !richRuns.isEmpty {
            return richRuns.map(\.text).joined()
        }
        return bookmarkURL ?? ""
    }

    /// Editable text for rich runs originating in Notes, without replacing the stored runs.
    public var inlineMarkdownText: String {
        guard let runs = matchingRichRuns else { return text }
        return ImportExportService().renderMarkdownRuns(runs)
    }

    fileprivate var matchingRichRuns: [TextRun]? {
        guard !richRuns.isEmpty, text.isEmpty || text == richRuns.map(\.text).joined() else { return nil }
        return richRuns
    }
}

// MARK: - BlockPage Entity (1:1 Aligned with Schema v6 `block_pages`)

/// Primary Notion-grade hierarchical block page persisted in SQLite `block_pages`.
public struct BlockPage: Identifiable, Codable, Hashable, Sendable {
    public static let syncedSourcePropertyKey = "_syncedSource"
    public static let fontStylePropertyKey = "_fontStyle"
    public static let smallTextPropertyKey = "_smallText"
    public static let descriptionPropertyKey = "_description"

    public var id: UUID
    public var parentPageId: UUID?
    public var folderId: UUID?
    public var title: String
    public var icon: String
    public var coverStyle: String?
    public var isFavorite: Bool
    public var isTemplate: Bool
    public var isFullWidth: Bool
    public var isDeleted: Bool
    public var blocks: [PageBlock]
    public var properties: [String: String]
    public var linkedNoteId: UUID?
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        parentPageId: UUID? = nil,
        folderId: UUID? = nil,
        title: String = "Untitled",
        icon: String = "",
        coverStyle: String? = nil,
        isFavorite: Bool = false,
        isTemplate: Bool = false,
        isFullWidth: Bool = false,
        isDeleted: Bool = false,
        blocks: [PageBlock] = [.paragraph("")],
        properties: [String: String] = [:],
        linkedNoteId: UUID? = nil,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.parentPageId = parentPageId
        self.folderId = folderId
        self.title = title
        self.icon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        self.coverStyle = coverStyle
        self.isFavorite = isFavorite
        self.isTemplate = isTemplate
        self.isFullWidth = isFullWidth
        self.isDeleted = isDeleted
        self.blocks = blocks.isEmpty ? [.paragraph("")] : blocks
        self.properties = properties
        self.linkedNoteId = linkedNoteId
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // MARK: Extended Page Metadata Helpers

    /// True if this page is an internal canonical Synced Block source container (hidden from user page hierarchy).
    public var isSyncedSource: Bool {
        get { properties[Self.syncedSourcePropertyKey] == "true" }
        set {
            if newValue {
                properties[Self.syncedSourcePropertyKey] = "true"
            } else {
                properties.removeValue(forKey: Self.syncedSourcePropertyKey)
            }
        }
    }

    public var fontStyle: BlockPageFontStyle {
        get {
            guard let raw = properties[Self.fontStylePropertyKey],
                  let parsed = BlockPageFontStyle(rawValue: raw) else {
                return .default
            }
            return parsed
        }
        set {
            if newValue == .default {
                properties.removeValue(forKey: Self.fontStylePropertyKey)
            } else {
                properties[Self.fontStylePropertyKey] = newValue.rawValue
            }
        }
    }

    public var isSmallText: Bool {
        get { properties[Self.smallTextPropertyKey] == "true" }
        set {
            if newValue {
                properties[Self.smallTextPropertyKey] = "true"
            } else {
                properties.removeValue(forKey: Self.smallTextPropertyKey)
            }
        }
    }

    public var pageDescription: String {
        get { properties[Self.descriptionPropertyKey] ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                properties.removeValue(forKey: Self.descriptionPropertyKey)
            } else {
                properties[Self.descriptionPropertyKey] = newValue
            }
        }
    }

    /// User-defined custom key-value properties (excluding internal `_*` system keys).
    public var userVisibleProperties: [(key: String, value: String)] {
        properties
            .filter { !$0.key.hasPrefix("_") }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { ($0.key, $0.value) }
    }

    /// Distinguishes Emoji icons (e.g. `"🚀"`) from SF Symbols (e.g. `"doc.richtext"`).
    public var isEmojiIcon: Bool {
        guard !icon.isEmpty else { return false }
        if icon.contains(".") || icon.allSatisfy({ $0.isASCII }) {
            return false
        }
        return true
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    public var plainText: String {
        BlockTreeEngine.plainText(from: blocks)
    }

    public var snippet: String {
        let collapsed = plainText
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.count <= 140 {
            return collapsed
        }
        return String(collapsed.prefix(140)) + "…"
    }

    public var headings: [BlockHeadingOutlineItem] {
        BlockTreeEngine.extractHeadings(from: blocks)
    }

    public var stats: BlockPageStats {
        BlockTreeEngine.computeStats(for: blocks)
    }

    // MARK: Markdown & Apple Note Bidirectional Conversion

    /// Exports the entire block tree (including multi-column blocks, callouts, toggles, todos, equations, and embeds) to clean Markdown.
    public func toMarkdown(includeTitleHeader: Bool = true) -> String {
        var lines: [String] = []
        if includeTitleHeader {
            lines.append("# \(displayTitle)")
            lines.append("")
        }
        for (key, value) in userVisibleProperties where !value.isEmpty {
            lines.append("- **\(key)**: \(value)")
        }
        if !userVisibleProperties.isEmpty {
            lines.append("")
        }
        lines.append(contentsOf: Self.renderBlocksMarkdown(blocks, indent: 0))
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func renderBlocksMarkdown(_ items: [PageBlock], indent: Int) -> [String] {
        let prefixPad = String(repeating: "  ", count: max(0, indent))
        var out: [String] = []
        var numberedCounter = 0

        for block in items {
            if block.type == .numberedList {
                numberedCounter += 1
            } else {
                numberedCounter = 0
            }

            let inline = block.type == .codeBlock || block.type == .equation ? "" : block.inlineMarkdownText
            let content = inline.isEmpty ? block.ownPlainText : inline
            switch block.type {
            case .paragraph:
                out.append(content.isEmpty ? "" : "\(prefixPad)\(content)")
            case .heading1:
                out.append("\(prefixPad)# \(content)")
            case .heading2:
                out.append("\(prefixPad)## \(content)")
            case .heading3:
                out.append("\(prefixPad)### \(content)")
            case .todo:
                let mark = block.isChecked ? "x" : " "
                out.append("\(prefixPad)- [\(mark)] \(content)")
            case .bulletList:
                out.append("\(prefixPad)- \(content)")
            case .numberedList:
                out.append("\(prefixPad)\(numberedCounter). \(content)")
            case .toggle:
                out.append("\(prefixPad)- **\(content.isEmpty ? "Toggle" : content)**")
                if !block.children.isEmpty {
                    out.append(contentsOf: renderBlocksMarkdown(block.children, indent: indent + 1))
                }
            case .callout:
                out.append("\(prefixPad)> \(block.calloutIcon) \(content)")
            case .quote:
                out.append("\(prefixPad)> \(content)")
            case .codeBlock:
                out.append("\(prefixPad)```\(block.codeLanguage)")
                for line in content.split(separator: "\n", omittingEmptySubsequences: false) {
                    out.append("\(prefixPad)\(line)")
                }
                out.append("\(prefixPad)```")
            case .equation:
                out.append("\(prefixPad)$$\n\(prefixPad)\(content)\n\(prefixPad)$$")
            case .divider:
                out.append("\(prefixPad)---")
            case .columnList:
                for (colIdx, col) in block.columns.enumerated() {
                    out.append("\(prefixPad)<!-- Column \(colIdx + 1) -->")
                    out.append(contentsOf: renderBlocksMarkdown(col.blocks, indent: indent))
                }
            case .subpageLink:
                let linkTitle = content.isEmpty ? "Subpage" : content
                if let targetId = block.targetPageId {
                    out.append("\(prefixPad)- [\(linkTitle)](aexus://workspace/\(targetId.uuidString))")
                } else {
                    out.append("\(prefixPad)- [[\(linkTitle)]]")
                }
            case .syncedBlock:
                out.append(contentsOf: renderBlocksMarkdown(block.children, indent: indent))
            case .inlineDatabase:
                let dbLabel = content.isEmpty ? "Embedded Database" : content
                if let dbId = block.inlineDatabaseId {
                    out.append("\(prefixPad)[Database: \(dbLabel)](aexus://database/\(dbId.uuidString))")
                } else {
                    out.append("\(prefixPad)[Database: \(dbLabel)]")
                }
            case .mindMapEmbed:
                out.append("\(prefixPad)- 🧠 Mind Map: \(content)")
            case .tableOfContents:
                out.append("\(prefixPad)*[Table of Contents]*")
            case .bookmark:
                let url = block.bookmarkURL ?? content
                out.append("\(prefixPad)[\(content.isEmpty ? url : content)](\(url))")
            case .simpleTable:
                let rows = block.tableRows
                if let header = rows.first, !header.isEmpty {
                    out.append("\(prefixPad)| " + header.joined(separator: " | ") + " |")
                    out.append("\(prefixPad)| " + header.map { _ in "---" }.joined(separator: " | ") + " |")
                    for row in rows.dropFirst() {
                        out.append("\(prefixPad)| " + row.joined(separator: " | ") + " |")
                    }
                }
            }

            if block.type != .toggle && block.type != .syncedBlock && !block.children.isEmpty {
                out.append(contentsOf: renderBlocksMarkdown(block.children, indent: indent + 1))
            }
        }
        return out
    }

    /// Losslessly converts a traditional `Note` (`NoteDocument`) into a `BlockPage`.
    public static func fromNote(_ note: Note, parentPageId: UUID? = nil) -> BlockPage {
        var convertedBlocks: [PageBlock] = []
        var skippedLeadingTitleParagraph = false

        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for para in paragraphs {
                    let text = para.plainText
                    if !skippedLeadingTitleParagraph,
                       para.style == .title,
                       text.trimmingCharacters(in: .whitespacesAndNewlines) == note.title.trimmingCharacters(in: .whitespacesAndNewlines) {
                        skippedLeadingTitleParagraph = true
                        continue
                    }
                    skippedLeadingTitleParagraph = true

                    let mappedType: PageBlockType
                    switch para.style {
                    case .title, .heading: mappedType = .heading1
                    case .subheading: mappedType = .heading2
                    case .body: mappedType = .paragraph
                    case .monostyled: mappedType = .codeBlock
                    case .blockQuote: mappedType = .quote
                    case .checklist: mappedType = .todo
                    case .bulletList, .dashedList: mappedType = .bulletList
                    case .numberedList: mappedType = .numberedList
                    }

                    convertedBlocks.append(
                        PageBlock(
                            id: para.id,
                            type: mappedType,
                            text: text,
                            richRuns: para.runs,
                            isChecked: para.isChecked,
                            isExpanded: !para.isCollapsed,
                            indentLevel: para.indentLevel,
                            codeLanguage: para.codeLanguage ?? "swift"
                        )
                    )
                }
            case .divider(let segId):
                convertedBlocks.append(PageBlock(id: segId, type: .divider))
            case .database(let segId, let databaseId, _):
                convertedBlocks.append(PageBlock(id: segId, type: .inlineDatabase, inlineDatabaseId: databaseId))
            case .latex(let segId, let expression):
                convertedBlocks.append(PageBlock(id: segId, type: .equation, text: expression))
            case .bookmark(let segId, let url, let bTitle, let desc):
                var block = PageBlock.bookmark(url: url, title: bTitle ?? url, description: desc ?? "")
                block.id = segId
                convertedBlocks.append(block)
            case .table(_, let tableData):
                let tableText = tableData.rows.map { $0.joined(separator: " | ") }.joined(separator: "\n")
                convertedBlocks.append(.codeBlock(tableText, language: "markdown", showLineNumbers: false))
            case .drawioDiagram(_, _, let caption):
                convertedBlocks.append(.callout(caption ?? "Draw.io Diagram", icon: "📐", tone: .orange))
            case .attachment, .sketch, .audio:
                let text = segment.plainText
                if !text.isEmpty {
                    convertedBlocks.append(.paragraph(text))
                }
            }
        }

        if convertedBlocks.isEmpty {
            convertedBlocks = [.paragraph("")]
        }

        var props: [String: String] = [:]
        if !note.tags.isEmpty {
            props["Tags"] = note.tags.joined(separator: ", ")
        }

        return BlockPage(
            parentPageId: parentPageId,
            folderId: note.folderId,
            title: note.title.isEmpty ? "Untitled" : note.title,
            icon: note.isPinned ? "pin.fill" : "doc.richtext",
            isFavorite: note.isPinned,
            blocks: convertedBlocks,
            properties: props,
            linkedNoteId: note.id,
            createdAt: note.createdAt,
            updatedAt: note.updatedAt
        )
    }

    /// Converts this `BlockPage` into an Apple Notes `NoteDocument` for 1-click export/sync back to Notes.
    public func toNoteDocument() -> NoteDocument {
        var segments: [DocumentSegment] = []
        let markdown = ImportExportService()
        var currentParagraphs: [RichParagraph] = [
            RichParagraph(style: .title, runs: [TextRun(text: displayTitle)])
        ]

        func flushParagraphs() {
            guard !currentParagraphs.isEmpty else { return }
            segments.append(.richText(id: UUID(), paragraphs: currentParagraphs))
            currentParagraphs.removeAll(keepingCapacity: true)
        }

        func appendBlockList(_ items: [PageBlock], extraIndent: Int = 0) {
            for block in items {
                let indent = min(6, block.indentLevel + extraIndent)
                let text = block.ownPlainText
                let runs = block.matchingRichRuns ?? markdown.parseInlineRuns(text)

                switch block.type {
                case .paragraph:
                    currentParagraphs.append(RichParagraph(id: block.id, style: .body, runs: runs, indentLevel: indent))
                case .heading1:
                    currentParagraphs.append(RichParagraph(id: block.id, style: .heading, runs: runs, indentLevel: indent))
                case .heading2, .heading3:
                    currentParagraphs.append(RichParagraph(id: block.id, style: .subheading, runs: runs, indentLevel: indent))
                case .todo:
                    currentParagraphs.append(
                        RichParagraph(id: block.id, style: .checklist, runs: runs, isChecked: block.isChecked, indentLevel: indent)
                    )
                case .bulletList:
                    currentParagraphs.append(RichParagraph(id: block.id, style: .bulletList, runs: runs, indentLevel: indent))
                case .numberedList:
                    currentParagraphs.append(RichParagraph(id: block.id, style: .numberedList, runs: runs, indentLevel: indent))
                case .toggle:
                    currentParagraphs.append(
                        RichParagraph(
                            id: block.id,
                            style: .subheading,
                            runs: [TextRun(text: text.isEmpty ? "Toggle" : text)],
                            indentLevel: indent,
                            isCollapsed: !block.isExpanded
                        )
                    )
                    appendBlockList(block.children, extraIndent: extraIndent + 1)
                case .callout:
                    currentParagraphs.append(
                        RichParagraph(
                            id: block.id,
                            style: .blockQuote,
                            runs: [TextRun(text: "\(block.calloutIcon) \(text)")],
                            indentLevel: indent
                        )
                    )
                case .quote:
                    currentParagraphs.append(RichParagraph(id: block.id, style: .blockQuote, runs: runs, indentLevel: indent))
                case .codeBlock:
                    currentParagraphs.append(
                        RichParagraph(
                            id: block.id,
                            style: .monostyled,
                            runs: [TextRun(text: text)],
                            indentLevel: indent,
                            codeLanguage: block.codeLanguage
                        )
                    )
                case .equation:
                    flushParagraphs()
                    segments.append(.latex(id: block.id, expression: text))
                case .divider:
                    flushParagraphs()
                    segments.append(.divider(id: block.id))
                case .columnList:
                    for col in block.columns {
                        appendBlockList(col.blocks, extraIndent: extraIndent)
                    }
                case .inlineDatabase:
                    if let dbId = block.inlineDatabaseId {
                        flushParagraphs()
                        segments.append(.database(id: block.id, databaseId: dbId, preferredViewType: nil))
                    }
                case .bookmark:
                    if let url = block.bookmarkURL, !url.isEmpty {
                        flushParagraphs()
                        segments.append(
                            .bookmark(
                                id: block.id,
                                url: url,
                                title: text.isEmpty ? nil : text,
                                descriptionText: block.metadata["description"]
                            )
                        )
                    }
                case .simpleTable:
                    let rows = block.tableRows
                    if !rows.isEmpty {
                        flushParagraphs()
                        let colCount = max(1, rows.map(\.count).max() ?? 1)
                        let normalized = rows.map { row -> [String] in
                            row.count >= colCount ? Array(row.prefix(colCount)) : row + Array(repeating: "", count: colCount - row.count)
                        }
                        segments.append(.table(id: block.id, data: TableData(rows: normalized, hasHeaderRow: block.tableHasHeaderRow)))
                    }
                case .subpageLink, .mindMapEmbed:
                    currentParagraphs.append(
                        RichParagraph(id: block.id, style: .bulletList, runs: [TextRun(text: text)], indentLevel: indent)
                    )
                case .syncedBlock:
                    appendBlockList(block.children, extraIndent: extraIndent)
                case .tableOfContents:
                    break
                }

                if block.type != .toggle && block.type != .syncedBlock && !block.children.isEmpty {
                    appendBlockList(block.children, extraIndent: extraIndent + 1)
                }
            }
        }

        appendBlockList(blocks)
        flushParagraphs()
        if segments.isEmpty {
            return .empty()
        }
        return NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: segments)
    }

    /// Builds a complete `Note` value from this `BlockPage`.
    public func toNote(folderId fallbackFolderId: UUID) -> Note {
        let doc = toNoteDocument()
        let statsVal = stats
        let resolvedPlain = ([displayTitle, plainText]).filter { !$0.isEmpty }.joined(separator: "\n")
        return Note(
            id: linkedNoteId ?? UUID(),
            folderId: folderId ?? fallbackFolderId,
            title: displayTitle,
            snippet: snippet,
            document: doc,
            plainText: resolvedPlain,
            isPinned: isFavorite,
            createdAt: createdAt,
            updatedAt: Date(),
            hasChecklist: statsVal.todoTotal > 0,
            hasMath: BlockTreeEngine.flattenBlocks(blocks).contains { $0.block.type == .equation },
            wordCount: statsVal.words,
            characterCount: statsVal.characters
        )
    }
}

// MARK: - Hierarchy, Outline, Stats & Synced Reference Models

/// Recursive hierarchy tree node for rendering nested sidebar page trees.
public struct BlockPageTreeNode: Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID { page.id }
    public let page: BlockPage
    public var children: [BlockPageTreeNode]

    public init(page: BlockPage, children: [BlockPageTreeNode] = []) {
        self.page = page
        self.children = children
    }
}

/// Extracted heading entry for `BlockPageOutlineRail` and `.tableOfContents` blocks.
public struct BlockHeadingOutlineItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let level: Int
    public let title: String

    public init(id: UUID, level: Int, title: String) {
        self.id = id
        self.level = min(max(1, level), 3)
        self.title = title
    }
}

/// Live word, CJK character, reading-minute, and checklist progress metrics for a `BlockPage`.
public struct BlockPageStats: Equatable, Hashable, Sendable {
    public let words: Int
    public let characters: Int
    public let readingMinutes: Int
    public let blockCount: Int
    public let todoCompleted: Int
    public let todoTotal: Int

    public init(
        words: Int = 0,
        characters: Int = 0,
        readingMinutes: Int = 0,
        blockCount: Int = 0,
        todoCompleted: Int = 0,
        todoTotal: Int = 0
    ) {
        self.words = words
        self.characters = characters
        self.readingMinutes = readingMinutes
        self.blockCount = blockCount
        self.todoCompleted = todoCompleted
        self.todoTotal = todoTotal
    }
}

/// Identifies a host `BlockPage` and block instance referencing a shared Synced Block source.
public struct SyncedBlockReference: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(pageId.uuidString):\(blockId.uuidString)" }
    public let sourceId: UUID
    public let pageId: UUID
    public let pageTitle: String
    public let pageIcon: String
    public let blockId: UUID

    public init(
        sourceId: UUID,
        pageId: UUID,
        pageTitle: String,
        pageIcon: String,
        blockId: UUID
    ) {
        self.sourceId = sourceId
        self.pageId = pageId
        self.pageTitle = pageTitle
        self.pageIcon = pageIcon
        self.blockId = blockId
    }
}

// MARK: - Pure Block Tree Manipulation Engine (`BlockTreeEngine`)

public enum BlockInsertPosition: Sendable {
    case before
    case after
    case insideEnd
}

public enum BlockMoveDirection: Sendable {
    case up
    case down
}

public enum BlockDropEdge: String, Sendable {
    case above
    case below
}

public struct FlattenedBlockEntry: Equatable, Sendable {
    public let block: PageBlock
    public let parentBlockId: UUID?
    public let columnId: UUID?
    public let depth: Int
    public let siblingIndex: Int
}

public struct BlockPageSearchMatch: Sendable {
    public let blockId: UUID?
    public let snippet: String
    public let location: String?
}

extension BlockPage {
    /// A title or property leads to the page. A body match leads to the individual block.
    public func searchMatches(terms: [String], limit: Int) -> [BlockPageSearchMatch] {
        let terms = terms.map { $0.lowercased() }.filter { !$0.isEmpty }
        guard !terms.isEmpty, limit > 0 else { return [] }
        let title = displayTitle.lowercased()
        let contentTerms = terms.filter { !title.contains($0) }
        if contentTerms.isEmpty {
            return [.init(blockId: nil, snippet: snippet, location: nil)]
        }

        func matches(_ text: String) -> Bool {
            let lower = text.lowercased()
            return contentTerms.allSatisfy { lower.contains($0) }
        }

        func excerpt(_ text: String) -> String {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let firstTerm = contentTerms[0]
            let hit = line.range(of: firstTerm, options: [.caseInsensitive])?.lowerBound ?? line.startIndex
            let start = line.index(hit, offsetBy: -32, limitedBy: line.startIndex) ?? line.startIndex
            let length = max(140, firstTerm.count + 32)
            let end = line.index(start, offsetBy: length, limitedBy: line.endIndex) ?? line.endIndex
            return (start == line.startIndex ? "" : "…") + line[start..<end] + (end == line.endIndex ? "" : "…")
        }

        let entries = BlockTreeEngine.flattenBlocks(blocks)
        var entriesById: [UUID: FlattenedBlockEntry]?
        var results: [BlockPageSearchMatch] = []
        for entry in entries {
            let text = entry.block.ownPlainText
            guard !text.isEmpty, matches(text) else { continue }
            if entriesById == nil {
                entriesById = Dictionary(uniqueKeysWithValues: entries.map { ($0.block.id, $0) })
            }
            var current = entry
            var path: [String] = []
            while let parentId = current.parentBlockId, let parent = entriesById?[parentId] {
                if let columnId = current.columnId, let index = parent.block.columns.firstIndex(where: { $0.id == columnId }) {
                    path.append("第 \(index + 1) 列")
                } else if parent.block.type == .toggle, !parent.block.ownPlainText.isEmpty {
                    path.append(String(parent.block.ownPlainText.prefix(45)))
                }
                current = parent
            }
            results.append(.init(blockId: entry.block.id, snippet: excerpt(text),
                                 location: path.isEmpty ? nil : path.reversed().joined(separator: " · ")))
            if results.count == limit { return results }
        }
        if results.isEmpty, let property = userVisibleProperties.first(where: { matches("\($0.key) \($0.value)") }) {
            return [.init(blockId: nil, snippet: excerpt("\(property.key)：\(property.value)"), location: nil)]
        }
        return results
    }
}

/// Pure, deterministic tree operations ported from `Aexus-Bot` `mission-notebook/core/blocks.ts` & `DocumentOutlineRail.tsx`.
public enum BlockTreeEngine {
    public static func parseMarkdown(_ markdown: String) -> [PageBlock] {
        let lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var blocks: [PageBlock] = []
        var inCode = false
        var codeLang = "swift"
        var codeLines: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inCode {
                if trimmed.hasPrefix("```") {
                    blocks.append(.codeBlock(codeLines.joined(separator: "\n"), language: codeLang))
                    inCode = false
                    codeLines = []
                } else {
                    codeLines.append(line)
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                inCode = true
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                codeLang = lang.isEmpty ? "swift" : lang
                codeLines = []
                continue
            }
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("### ") {
                blocks.append(.heading3(String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                blocks.append(.heading2(String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                blocks.append(.heading1(String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                blocks.append(.todo(String(trimmed.dropFirst(6)), isChecked: true))
            } else if trimmed.hasPrefix("- [ ] ") {
                blocks.append(.todo(String(trimmed.dropFirst(6)), isChecked: false))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bulletList(String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("> ") {
                blocks.append(.quote(String(trimmed.dropFirst(2))))
            } else if trimmed == "---" {
                blocks.append(.divider())
            } else {
                blocks.append(.paragraph(line))
            }
        }
        return blocks.isEmpty ? [.paragraph("")] : blocks
    }

    public static let maxTraversalDepth = 32

    /// Flattens a recursive block tree (including nested `.toggle` children and `.columnList` columns) in document order.
    public static func flattenBlocks(_ blocks: [PageBlock]) -> [FlattenedBlockEntry] {
        var results: [FlattenedBlockEntry] = []
        var visited: Set<UUID> = []

        func walk(_ items: [PageBlock], parentId: UUID?, columnId: UUID?, depth: Int) {
            guard depth < maxTraversalDepth else { return }
            for (idx, block) in items.enumerated() {
                guard visited.insert(block.id).inserted else { continue }
                results.append(
                    FlattenedBlockEntry(
                        block: block,
                        parentBlockId: parentId,
                        columnId: columnId,
                        depth: depth,
                        siblingIndex: idx
                    )
                )
                if block.type == .columnList {
                    for col in block.columns {
                        walk(col.blocks, parentId: block.id, columnId: col.id, depth: depth + 1)
                    }
                }
                if !block.children.isEmpty {
                    walk(block.children, parentId: block.id, columnId: nil, depth: depth + 1)
                }
            }
        }

        walk(blocks, parentId: nil, columnId: nil, depth: 0)
        return results
    }

    /// Finds a block anywhere in the page (including inside columns and toggles).
    public static func findBlock(id: UUID, in blocks: [PageBlock]) -> PageBlock? {
        for block in blocks {
            if block.id == id { return block }
            if block.type == .columnList {
                for col in block.columns {
                    if let hit = findBlock(id: id, in: col.blocks) { return hit }
                }
            }
            if !block.children.isEmpty, let hit = findBlock(id: id, in: block.children) {
                return hit
            }
        }
        return nil
    }

    /// Clones a block (and all nested children/columns) with brand-new UUIDs while preserving `syncedSourceId` / `targetPageId`.
    public static func cloneWithFreshIDs(_ block: PageBlock) -> PageBlock {
        cloneWithFreshIDs(block, blockIds: [:]) { _ in }
    }

    internal static func cloneWithFreshIDs(
        _ block: PageBlock, blockIds: [UUID: UUID], update: (inout PageBlock) -> Void
    ) -> PageBlock {
        var copy = block
        copy.id = blockIds[block.id] ?? UUID()
        copy.columns = block.columns.map { col in
            PageColumn(
                id: UUID(),
                widthRatio: col.widthRatio,
                blocks: col.blocks.map { cloneWithFreshIDs($0, blockIds: blockIds, update: update) }
            )
        }
        copy.children = block.children.map { cloneWithFreshIDs($0, blockIds: blockIds, update: update) }
        update(&copy)
        return copy
    }

    /// Updates a specific block in-place anywhere in the tree.
    public static func updateBlock(
        id: UUID,
        in blocks: [PageBlock],
        transform: (inout PageBlock) -> Void
    ) -> [PageBlock] {
        blocks.map { block in
            var next = block
            if next.id == id {
                transform(&next)
                return next
            }
            if next.type == .columnList && !next.columns.isEmpty {
                next.columns = next.columns.map { col in
                    var updatedCol = col
                    updatedCol.blocks = updateBlock(id: id, in: col.blocks, transform: transform)
                    return updatedCol
                }
            }
            if !next.children.isEmpty {
                next.children = updateBlock(id: id, in: next.children, transform: transform)
            }
            return next
        }
    }

    /// Inserts `newBlock` before/after/inside `anchorId` (or appends at root end if `anchorId` is nil).
    public static func insertBlock(
        _ newBlock: PageBlock,
        relativeTo anchorId: UUID?,
        position: BlockInsertPosition = .after,
        in blocks: [PageBlock]
    ) -> [PageBlock] {
        guard let anchorId else {
            return blocks + [newBlock]
        }

        if position == .insideEnd {
            return updateBlock(id: anchorId, in: blocks) { target in
                target.isExpanded = true
                target.children.append(newBlock)
            }
        }

        var didInsert = false
        func insertInList(_ list: [PageBlock]) -> [PageBlock] {
            var output: [PageBlock] = []
            output.reserveCapacity(list.count + 1)
            for item in list {
                if item.id == anchorId && !didInsert {
                    didInsert = true
                    if position == .before {
                        output.append(newBlock)
                        output.append(item)
                    } else {
                        output.append(item)
                        output.append(newBlock)
                    }
                    continue
                }
                var updated = item
                if !didInsert && updated.type == .columnList {
                    updated.columns = updated.columns.map { col in
                        var nextCol = col
                        nextCol.blocks = insertInList(col.blocks)
                        return nextCol
                    }
                }
                if !didInsert && !updated.children.isEmpty {
                    updated.children = insertInList(updated.children)
                }
                output.append(updated)
            }
            return output
        }

        let result = insertInList(blocks)
        return didInsert ? result : (result + [newBlock])
    }

    /// Deletes a block by `id` while ensuring root and every `PageColumn` keep at least one editable block.
    public static func deleteBlock(id: UUID, in blocks: [PageBlock]) -> [PageBlock] {
        func removeInList(_ list: [PageBlock]) -> [PageBlock] {
            list.compactMap { item -> PageBlock? in
                if item.id == id { return nil }
                var next = item
                if next.type == .columnList {
                    next.columns = next.columns.map { col in
                        var nextCol = col
                        let filtered = removeInList(col.blocks)
                        nextCol.blocks = filtered.isEmpty ? [.paragraph("")] : filtered
                        return nextCol
                    }
                }
                if !next.children.isEmpty {
                    next.children = removeInList(next.children)
                }
                return next
            }
        }

        let cleaned = removeInList(blocks)
        return cleaned.isEmpty ? [.paragraph("")] : cleaned
    }

    /// Duplicates `id` immediately below itself, returning the updated block tree and new block ID.
    public static func duplicateBlock(
        id: UUID,
        in blocks: [PageBlock]
    ) -> (blocks: [PageBlock], duplicatedId: UUID?) {
        guard let original = findBlock(id: id, in: blocks) else {
            return (blocks, nil)
        }
        let cloned = cloneWithFreshIDs(original)
        let next = insertBlock(cloned, relativeTo: id, position: .after, in: blocks)
        return (next, cloned.id)
    }

    /// Moves a block up or down within its immediate sibling list (root, column, or toggle children).
    public static func moveBlock(
        id: UUID,
        direction: BlockMoveDirection,
        in blocks: [PageBlock]
    ) -> [PageBlock] {
        func reorder(_ list: [PageBlock]) -> [PageBlock] {
            if let idx = list.firstIndex(where: { $0.id == id }) {
                let targetIdx = (direction == .up) ? (idx - 1) : (idx + 1)
                guard targetIdx >= 0 && targetIdx < list.count else { return list }
                var copy = list
                copy.swapAt(idx, targetIdx)
                return copy
            }
            return list.map { item in
                var next = item
                if next.type == .columnList {
                    next.columns = next.columns.map { col in
                        var nextCol = col
                        nextCol.blocks = reorder(col.blocks)
                        return nextCol
                    }
                }
                if !next.children.isEmpty {
                    next.children = reorder(next.children)
                }
                return next
            }
        }
        return reorder(blocks)
    }

    /// Drag-and-drop relocation of `movingId` above or below `targetId`, preventing cycles into own descendants.
    public static func moveBlock(
        id movingId: UUID,
        toTarget targetId: UUID,
        edge: BlockDropEdge,
        in blocks: [PageBlock]
    ) -> [PageBlock] {
        guard movingId != targetId,
              let moving = findBlock(id: movingId, in: blocks) else {
            return blocks
        }
        let subtreeIds = Set(flattenBlocks([moving]).map { $0.block.id })
        guard !subtreeIds.contains(targetId) else {
            return blocks
        }
        let withoutMoving = deleteBlock(id: movingId, in: blocks)
        return insertBlock(
            moving,
            relativeTo: targetId,
            position: edge == .above ? .before : .after,
            in: withoutMoving
        )
    }

    // MARK: Multi-Column Layout Transformations (2 / 3 Columns & Ratio Normalization)

    /// Normalizes column width ratios so they are clamped >= `minRatio` and sum strictly to `1.0`.
    public static func normalizeColumnRatios(
        _ columns: [PageColumn],
        minRatio: Double = 0.18
    ) -> [PageColumn] {
        guard !columns.isEmpty else { return [] }
        let clamped = columns.map { max(minRatio, $0.widthRatio.isFinite ? $0.widthRatio : 1.0) }
        let sum = clamped.reduce(0, +)
        guard sum > 0 else {
            let equal = 1.0 / Double(columns.count)
            return columns.map { col in
                var copy = col
                copy.widthRatio = equal
                return copy
            }
        }
        return zip(columns, clamped).map { col, raw in
            var copy = col
            copy.widthRatio = raw / sum
            return copy
        }
    }

    /// Adjusts the divider between `dividerIndex` and `dividerIndex + 1` by `deltaRatio` while preserving total width = 1.0.
    public static func adjustColumnRatio(
        columns: [PageColumn],
        dividerIndex: Int,
        deltaRatio: Double,
        minRatio: Double = 0.18
    ) -> [PageColumn] {
        var normalized = normalizeColumnRatios(columns, minRatio: minRatio)
        guard dividerIndex >= 0 && (dividerIndex + 1) < normalized.count else {
            return normalized
        }
        let left = normalized[dividerIndex].widthRatio
        let right = normalized[dividerIndex + 1].widthRatio
        let pairTotal = left + right
        guard pairTotal > minRatio * 2 else { return normalized }

        let nextLeft = min(max(minRatio, left + deltaRatio), pairTotal - minRatio)
        let nextRight = pairTotal - nextLeft
        normalized[dividerIndex].widthRatio = nextLeft
        normalized[dividerIndex + 1].widthRatio = nextRight
        return normalizeColumnRatios(normalized, minRatio: minRatio)
    }

    /// "Turn into 2 / 3 Columns": wraps a regular block into Column 1 of a new `.columnList` (or resizes an existing `.columnList` losslessly).
    public static func turnIntoColumns(
        blockId: UUID,
        columnCount: Int,
        in blocks: [PageBlock]
    ) -> [PageBlock] {
        let targetCount = min(max(2, columnCount), 3)
        return updateBlock(id: blockId, in: blocks) { block in
            if block.type == .columnList {
                var cols = block.columns
                if cols.count < targetCount {
                    while cols.count < targetCount {
                        cols.append(PageColumn(widthRatio: 1.0 / Double(targetCount), blocks: [.paragraph("")]))
                    }
                } else if cols.count > targetCount {
                    let overflowBlocks = cols[targetCount...].flatMap(\.blocks).filter {
                        !($0.type == .paragraph && $0.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    cols = Array(cols.prefix(targetCount))
                    if !overflowBlocks.isEmpty {
                        cols[targetCount - 1].blocks.append(contentsOf: overflowBlocks)
                    }
                }
                let equalRatio = 1.0 / Double(targetCount)
                for idx in cols.indices {
                    cols[idx].widthRatio = equalRatio
                }
                block.columns = normalizeColumnRatios(cols)
            } else {
                var firstBlock = block
                firstBlock.id = UUID()
                let equalRatio = 1.0 / Double(targetCount)
                var cols: [PageColumn] = [
                    PageColumn(widthRatio: equalRatio, blocks: [firstBlock])
                ]
                for _ in 1..<targetCount {
                    cols.append(PageColumn(widthRatio: equalRatio, blocks: [.paragraph("")]))
                }
                block = PageBlock(
                    id: block.id,
                    type: .columnList,
                    columns: normalizeColumnRatios(cols)
                )
            }
        }
    }

    /// Unwraps a `.columnList` block back into sequential flat sibling blocks without losing any column content.
    public static func unwrapColumns(blockId: UUID, in blocks: [PageBlock]) -> [PageBlock] {
        func expand(_ list: [PageBlock]) -> [PageBlock] {
            var out: [PageBlock] = []
            for item in list {
                if item.id == blockId && item.type == .columnList {
                    let extracted = item.columns.flatMap(\.blocks)
                    let nonBlank = extracted.filter {
                        !($0.type == .paragraph && $0.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    out.append(contentsOf: nonBlank.isEmpty ? [.paragraph("")] : nonBlank)
                } else {
                    var next = item
                    if next.type == .columnList {
                        next.columns = next.columns.map { col in
                            var c = col
                            c.blocks = expand(c.blocks)
                            return c
                        }
                    }
                    if !next.children.isEmpty {
                        next.children = expand(next.children)
                    }
                    out.append(next)
                }
            }
            return out
        }
        let result = expand(blocks)
        return result.isEmpty ? [.paragraph("")] : result
    }

    // MARK: Markdown Prefix Auto-Transform

    /// Checks if the beginning of `text` matches a Notion Markdown block prefix (e.g. `"# "`, `"[] "`, `"- "`, `"> "`, `"```"`).
    public static func detectMarkdownPrefix(in rawText: String) -> (newType: PageBlockType, isChecked: Bool, remainingText: String)? {
        if rawText.hasPrefix("### ") {
            return (.heading3, false, String(rawText.dropFirst(4)))
        }
        if rawText.hasPrefix("## ") {
            return (.heading2, false, String(rawText.dropFirst(3)))
        }
        if rawText.hasPrefix("# ") {
            return (.heading1, false, String(rawText.dropFirst(2)))
        }
        if rawText.hasPrefix("[] ") || rawText.hasPrefix("[ ] ") {
            let dropCount = rawText.hasPrefix("[] ") ? 3 : 4
            return (.todo, false, String(rawText.dropFirst(dropCount)))
        }
        if rawText.lowercased().hasPrefix("[x] ") {
            return (.todo, true, String(rawText.dropFirst(4)))
        }
        if rawText.hasPrefix("- ") || rawText.hasPrefix("* ") {
            return (.bulletList, false, String(rawText.dropFirst(2)))
        }
        if rawText.hasPrefix("1. ") {
            return (.numberedList, false, String(rawText.dropFirst(3)))
        }
        if rawText.hasPrefix(">> ") {
            return (.toggle, false, String(rawText.dropFirst(3)))
        }
        if rawText.hasPrefix("> ") {
            return (.quote, false, String(rawText.dropFirst(2)))
        }
        if rawText == "---" || rawText == "***" {
            return (.divider, false, "")
        }
        if rawText.hasPrefix("```") && rawText.count >= 3 && rawText.hasSuffix(" ") {
            let lang = String(rawText.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            var _ = lang
            return (.codeBlock, false, "")
        }
        return nil
    }

    // MARK: Plain Text, Headings & CJK/Latin Stats

    public static func plainText(from blocks: [PageBlock]) -> String {
        flattenBlocks(blocks)
            .map { $0.block.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Extracts H1 / H2 / H3 blocks in document order for `BlockPageOutlineRail` and `.tableOfContents`.
    public static func extractHeadings(from blocks: [PageBlock]) -> [BlockHeadingOutlineItem] {
        flattenBlocks(blocks).compactMap { entry in
            guard let level = entry.block.type.headingLevel else { return nil }
            let trimmed = entry.block.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return BlockHeadingOutlineItem(id: entry.block.id, level: level, title: trimmed)
        }
    }

    /// Computes accurate CJK + Latin word count, non-whitespace character count, 240 wpm reading time, and todo counts.
    public static func computeStats(for blocks: [PageBlock]) -> BlockPageStats {
        let flat = flattenBlocks(blocks)
        var textParts: [String] = []
        var todoCompleted = 0
        var todoTotal = 0

        for entry in flat {
            let own = entry.block.ownPlainText
            if !own.isEmpty {
                textParts.append(own)
            }
            if entry.block.type == .todo {
                todoTotal += 1
                if entry.block.isChecked {
                    todoCompleted += 1
                }
            }
        }

        let joined = textParts.joined(separator: " ")
        var cjkCount = 0
        var nonWhitespaceChars = 0
        var asciiBuffer = ""
        asciiBuffer.reserveCapacity(joined.count)

        for scalar in joined.unicodeScalars {
            if !scalar.properties.isWhitespace {
                nonWhitespaceChars += 1
            }
            let v = scalar.value
            let isCJK = (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
            if isCJK {
                cjkCount += 1
                asciiBuffer.append(" ")
            } else {
                asciiBuffer.unicodeScalars.append(scalar)
            }
        }

        let latinWords = asciiBuffer
            .split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
            .count
        let totalWords = cjkCount + latinWords
        let readingMinutes = totalWords == 0 ? 0 : max(1, Int(ceil(Double(totalWords) / 240.0)))

        return BlockPageStats(
            words: totalWords,
            characters: nonWhitespaceChars,
            readingMinutes: readingMinutes,
            blockCount: flat.count,
            todoCompleted: todoCompleted,
            todoTotal: todoTotal
        )
    }

    /// Replaces cached mirror children on any `.syncedBlock` referencing `sourceId` across a block tree.
    public static func replacingSyncedMirrors(
        sourceId: UUID,
        updatedBlocks: [PageBlock],
        in blocks: [PageBlock]
    ) -> (blocks: [PageBlock], didChange: Bool) {
        var changed = false
        func walk(_ list: [PageBlock]) -> [PageBlock] {
            list.map { item in
                var next = item
                if next.type == .syncedBlock && next.syncedSourceId == sourceId {
                    if next.children != updatedBlocks {
                        next.children = updatedBlocks
                        changed = true
                    }
                    return next
                }
                if next.type == .columnList {
                    next.columns = next.columns.map { col in
                        var c = col
                        c.blocks = walk(c.blocks)
                        return c
                    }
                }
                if !next.children.isEmpty {
                    next.children = walk(next.children)
                }
                return next
            }
        }
        return (walk(blocks), changed)
    }
}
