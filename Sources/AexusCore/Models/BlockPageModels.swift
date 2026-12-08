import Foundation
import CoreGraphics
#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Notion Block & Page Appearance Tokens

public enum BlockColorTone: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case `default`, gray, brown, orange, yellow, green, blue, purple, pink, red

    public static var amber: BlockColorTone { .yellow }
    public static var teal: BlockColorTone { .green }
    public static var emerald: BlockColorTone { .green }
    public static var indigo: BlockColorTone { .purple }
    public static var cyan: BlockColorTone { .blue }
    public static var rose: BlockColorTone { .pink }

    public var id: String { rawValue }
    public var displayName: String { palette.name }
    public var lightBackgroundHex: String { palette.lightBg }
    public var darkBackgroundHex: String { palette.darkBg }
    public var lightInkHex: String { palette.lightInk }
    public var darkInkHex: String { palette.darkInk }
    public var swatchHex: String { palette.swatch }

    private var palette: (name: String, lightBg: String, darkBg: String, lightInk: String, darkInk: String, swatch: String) {
        switch self {
        case .default: return ("Default", "#FFFFFF00", "#00000000", "#1D1D1F", "#ECECEE", "#8E8E93")
        case .gray:    return ("Gray",    "#F1F1EF",   "#2F2F32",   "#606663", "#C0C5C2", "#8E8E93")
        case .brown:   return ("Brown",   "#F4EEEE",   "#3D2C24",   "#876046", "#D6B599", "#A27452")
        case .orange:  return ("Orange",  "#FBECDD",   "#49311F",   "#AC581C", "#F1B37E", "#FF9500")
        case .yellow:  return ("Yellow",  "#FBF3DB",   "#443721",   "#8A6C16", "#DECA79", "#E5A900")
        case .green:   return ("Green",   "#EDF3EC",   "#22382C",   "#2E7353", "#92C5A8", "#34C759")
        case .blue:    return ("Blue",    "#E7F3F8",   "#1B3548",   "#246BAC", "#94BCE5", "#007AFF")
        case .purple:  return ("Purple",  "#F4F0F7",   "#362843",   "#7953A1", "#BCA1D8", "#AF52DE")
        case .pink:    return ("Pink",    "#F9EEF3",   "#442736",   "#A74772", "#E0A0BD", "#FF2D55")
        case .red:     return ("Red",     "#FDEBEC",   "#472826",   "#B74940", "#E8A49B", "#FF3B30")
        }
    }
}

public enum BlockPageFontStyle: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case `default`, serif, mono
    public var id: String { rawValue }
    public var displayName: String {
        switch self { case .default: "Sans"; case .serif: "Serif"; case .mono: "Mono" }
    }
    #if canImport(SwiftUI)
    public var swiftUIDesign: Font.Design {
        switch self { case .default: .default; case .serif: .serif; case .mono: .monospaced }
    }
    #endif
}

public enum BlockPageCoverPreset: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case paper, ocean, sage, dusk, amber, royal, rose, graphite, sunset, sand, aurora, midnight

    public var id: String { rawValue }
    public var displayName: String { spec.name }
    public var lightGradientHexes: (start: String, end: String) { spec.light }
    public var darkGradientHexes: (start: String, end: String) { spec.dark }

    private var spec: (name: String, light: (String, String), dark: (String, String)) {
        switch self {
        case .paper:    return ("Warm Paper",     ("#F5EFE4", "#E6DAC6"), ("#332D24", "#24201A"))
        case .ocean:    return ("Nordic Ocean",   ("#DCEBFA", "#B8D7F4"), ("#182E45", "#112031"))
        case .sage:     return ("Botanical Sage", ("#DFECE2", "#BED8C5"), ("#1D3327", "#14241B"))
        case .dusk:     return ("Twilight Dusk",  ("#E4E0F5", "#C5BFE8"), ("#292442", "#1B182E"))
        case .amber:    return ("Golden Amber",   ("#FBECC9", "#F3D18E"), ("#3E3019", "#292011"))
        case .royal:    return ("Royal Iris",     ("#EDE2FA", "#D3B8F3"), ("#332248", "#211630"))
        case .rose:     return (" Velvet Rose",   ("#FCE2EA", "#F4B9CC"), ("#40202C", "#2A151D"))
        case .graphite: return ("Carbon Mist",    ("#E8E9EC", "#CFD2D9"), ("#2B2D31", "#1D1E22"))
        case .sunset:   return ("Amber Sunset",   ("#FFE5D2", "#FFF0D6"), ("#3F2519", "#462E19"))
        case .sand:     return ("Golden Sand",    ("#FBF0D4", "#F4E1B2"), ("#3B3019", "#2D2516"))
        case .aurora:   return ("Nordic Aurora",  ("#D3F6F2", "#DCF0FF"), ("#143437", "#1B3045"))
        case .midnight: return ("Midnight Ink",   ("#DCE1F7", "#E8ECFC"), ("#15192C", "#202746"))
        }
    }
}

public enum BlockCodeLanguage: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case text, swift, python, typescript, javascript, rust, go, sql, json, yaml, html, css, shellscript, markdown, mermaid

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .text: "Plain Text"; case .swift: "Swift"; case .python: "Python"
        case .typescript: "TypeScript"; case .javascript: "JavaScript"; case .rust: "Rust"
        case .go: "Go"; case .sql: "SQL"; case .json: "JSON"; case .yaml: "YAML"
        case .html: "HTML"; case .css: "CSS"; case .shellscript: "Shell"
        case .markdown: "Markdown"; case .mermaid: "Mermaid"
        }
    }

    private static let aliases: [String: BlockCodeLanguage] = [
        "js": .javascript, "jsx": .javascript, "ts": .typescript, "tsx": .typescript,
        "py": .python, "sh": .shellscript, "bash": .shellscript, "zsh": .shellscript,
        "shell": .shellscript, "yml": .yaml, "md": .markdown, "rs": .rust,
        "golang": .go, "txt": .text, "plaintext": .text, "plain": .text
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

public enum SlashCommandCategory: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case all, basic, layout, database, embeds, advanced
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .all: "All"; case .basic: "Basic"; case .layout: "Columns"
        case .database: "Database"; case .embeds: "Links & Embeds"; case .advanced: "Advanced"
        }
    }
}

public enum PageBlockType: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case paragraph, heading1, heading2, heading3, todo, bulletList, numberedList
    case toggle, callout, quote, codeBlock, equation, divider, columnList
    case subpageLink, syncedBlock, inlineDatabase, mindMapEmbed, tableOfContents, bookmark, simpleTable

    public var id: String { rawValue }
    public var displayName: String { meta.name }
    public var subtitle: String { meta.subtitle }
    public var systemImage: String { meta.image }
    public var shortcutBadge: String? { meta.badge }
    public var slashCategory: SlashCommandCategory { meta.category }
    public var slashAliases: [String] { meta.aliases }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let direct = PageBlockType(rawValue: raw) { self = direct; return }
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

    private var meta: (name: String, subtitle: String, image: String, badge: String?, category: SlashCommandCategory, aliases: [String]) {
        switch self {
        case .paragraph: return ("Text", "Plain or styled body paragraph", "text.alignleft", nil, .basic, ["text", "p", "body", "paragraph", "正文", "文本"])
        case .heading1: return ("Heading 1", "Large section heading (#)", "list.dash.header.rectangle", "#", .basic, ["h1", "heading1", "title", "标题1", "一级标题"])
        case .heading2: return ("Heading 2", "Medium section heading (##)", "text.justify.left", "##", .basic, ["h2", "heading2", "subtitle", "标题2", "二级标题"])
        case .heading3: return ("Heading 3", "Compact subsection heading (###)", "doc.plaintext", "###", .basic, ["h3", "heading3", "标题3", "三级标题"])
        case .todo: return ("To-do List", "Track actionable tasks with checkboxes ([])", "checkmark.square", "[]", .basic, ["todo", "task", "check", "checkbox", "待办", "任务"])
        case .bulletList: return ("Bulleted List", "Create a simple bulleted list (-)", "list.bullet", "-", .basic, ["bullet", "ul", "list", "无序列表", "列表"])
        case .numberedList: return ("Numbered List", "Create an ordered numbered list (1.)", "list.number", "1.", .basic, ["number", "ol", "ordered", "有序列表", "编号"])
        case .toggle: return ("Toggle List", "Collapsible header with nested child blocks", "chevron.right.square", ">>", .basic, ["toggle", "collapse", "fold", "折叠", "展开"])
        case .callout: return ("Callout", "Highlighted box with custom icon & tint", "lightbulb", nil, .basic, ["callout", "tip", "info", "alert", "提示", "高亮框"])
        case .quote: return ("Quote", "Editorial block quotation (>)", "text.quote", ">", .basic, ["quote", "blockquote", "引用"])
        case .codeBlock: return ("Code Block", "Syntax-labeled code snippet with line numbers (```)", "chevron.left.forwardslash.chevron.right", "```", .advanced, ["code", "snippet", "swift", "python", "代码"])
        case .equation: return ("Math Equation", "Display LaTeX mathematical expression ($$)", "function", "$$", .advanced, ["math", "latex", "equation", "formula", "公式"])
        case .divider: return ("Divider", "Crisp horizontal rule (---)", "minus", "---", .basic, ["divider", "hr", "line", "分割线"])
        case .columnList: return ("Columns (2 / 3)", "Side-by-side 2 or 3 column layout", "rectangle.split.2x1", nil, .layout, ["columns", "2col", "3col", "split", "grid", "分栏", "两列", "三列"])
        case .subpageLink: return ("Sub-page Link", "Create or link a nested child page", "doc.text", nil, .embeds, ["page", "subpage", "child", "子页面", "页面"])
        case .syncedBlock: return ("Synced Block", "Mirror blocks live across multiple pages", "arrow.triangle.2.circlepath", nil, .advanced, ["sync", "synced", "mirror", "同步块"])
        case .inlineDatabase: return ("Inline Database", "Embed a multi-view Table / Board / Timeline database", "tablecells", nil, .database, ["database", "db", "table", "board", "kanban", "timeline", "数据库", "看板", "表格"])
        case .mindMapEmbed: return ("Mind Map Embed", "Embed a Mind Map workbook reference card", "arrow.triangle.branch", nil, .embeds, ["mindmap", "xmind", "map", "思维导图", "导图"])
        case .tableOfContents: return ("Table of Contents", "Live auto-generated outline of page headings", "list.bullet.indent", nil, .advanced, ["toc", "outline", "contents", "目录", "大纲"])
        case .bookmark: return ("Web Bookmark", "Rich link card with title and URL", "link", nil, .embeds, ["bookmark", "url", "link", "书签", "链接"])
        case .simpleTable: return ("Table", "Editable simple table with header row", "tablecells", nil, .basic, ["table", "grid", "rows", "columns", "表格", "简易表格"])
        }
    }

    public var isHeading: Bool { headingLevel != nil }
    public var headingLevel: Int? {
        switch self { case .heading1: 1; case .heading2: 2; case .heading3: 3; default: nil }
    }
    public var isListBlock: Bool { self == .todo || self == .bulletList || self == .numberedList }
    public var supportsInlineText: Bool {
        switch self {
        case .paragraph, .heading1, .heading2, .heading3, .todo, .bulletList, .numberedList, .toggle, .callout, .quote, .codeBlock, .equation: true
        default: false
        }
    }
}

// MARK: - Multi-Column & Block Value Models

public struct PageColumn: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var widthRatio: Double
    public var blocks: [PageBlock]

    public init(id: UUID = UUID(), widthRatio: Double = 0.5, blocks: [PageBlock] = [.paragraph("")]) {
        self.id = id
        self.widthRatio = max(0.15, widthRatio)
        self.blocks = blocks.isEmpty ? [.paragraph("")] : blocks
    }

    private enum CodingKeys: String, CodingKey { case id, widthRatio, blocks }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        widthRatio = max(0.15, try c.decodeIfPresent(Double.self, forKey: .widthRatio) ?? 0.5)
        let decoded = try c.decodeIfPresent([PageBlock].self, forKey: .blocks) ?? []
        blocks = decoded.isEmpty ? [.paragraph("")] : decoded
    }
}

public struct PageBlock: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var type: PageBlockType
    public var text, calloutIcon, codeLanguage: String
    public var richRuns: [TextRun]
    public var isChecked, isExpanded, showLineNumbers, wrapCode: Bool
    public var indentLevel: Int
    public var colorTone, textColorTone: BlockColorTone
    public var columns: [PageColumn]
    public var children: [PageBlock]
    public var targetPageId, syncedSourceId, inlineDatabaseId, embeddedEntityId, embeddedDocumentId: UUID?
    public var embeddedPageIndex: Int?
    public var bookmarkURL: String?
    public var metadata: [String: String]

    public init(
        id: UUID = UUID(), type: PageBlockType = .paragraph, text: String = "",
        richRuns: [TextRun] = [], isChecked: Bool = false, isExpanded: Bool = true,
        indentLevel: Int = 0, calloutIcon: String = "💡",
        colorTone: BlockColorTone = .default, textColorTone: BlockColorTone = .default,
        codeLanguage: String = "swift", showLineNumbers: Bool = true, wrapCode: Bool = false,
        columns: [PageColumn] = [], children: [PageBlock] = [],
        targetPageId: UUID? = nil, syncedSourceId: UUID? = nil, inlineDatabaseId: UUID? = nil,
        embeddedEntityId: UUID? = nil, embeddedDocumentId: UUID? = nil,
        embeddedPageIndex: Int? = nil, bookmarkURL: String? = nil, metadata: [String: String] = [:]
    ) {
        self.id = id; self.type = type; self.text = text; self.richRuns = richRuns
        self.isChecked = isChecked; self.isExpanded = isExpanded; self.indentLevel = max(0, indentLevel)
        self.calloutIcon = calloutIcon; self.colorTone = colorTone; self.textColorTone = textColorTone
        self.codeLanguage = BlockCodeLanguage.normalize(codeLanguage)
        self.showLineNumbers = showLineNumbers; self.wrapCode = wrapCode
        self.columns = columns; self.children = children
        self.targetPageId = targetPageId; self.syncedSourceId = syncedSourceId
        self.inlineDatabaseId = inlineDatabaseId; self.embeddedEntityId = embeddedEntityId
        self.embeddedDocumentId = embeddedDocumentId; self.embeddedPageIndex = embeddedPageIndex
        self.bookmarkURL = bookmarkURL; self.metadata = metadata
    }

    public var tableRows: [[String]] {
        get {
            guard let json = metadata["tableRowsJSON"],
                  let decoded = try? AexusJSON.decode([[String]].self, from: json),
                  !decoded.isEmpty else {
                return [[L10n.t("列 1", "Column 1"), L10n.t("列 2", "Column 2"), L10n.t("列 3", "Column 3")], ["", "", ""], ["", "", ""]]
            }
            return decoded
        }
        set { if let encoded = try? AexusJSON.encodeString(newValue) { metadata["tableRowsJSON"] = encoded } }
    }

    public var tableHasHeaderRow: Bool {
        get { metadata["tableHasHeaderRow"] != "0" }
        set { metadata["tableHasHeaderRow"] = newValue ? "1" : "0" }
    }

    public static func simpleTable(rows: [[String]]? = nil) -> PageBlock {
        var block = PageBlock(type: .simpleTable)
        if let rows { block.tableRows = rows }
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
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try c.decodeIfPresent(PageBlockType.self, forKey: .type) ?? .paragraph
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        richRuns = try c.decodeIfPresent([TextRun].self, forKey: .richRuns) ?? []
        isChecked = try c.decodeIfPresent(Bool.self, forKey: .isChecked) ?? false
        isExpanded = try c.decodeIfPresent(Bool.self, forKey: .isExpanded) ?? true
        indentLevel = max(0, try c.decodeIfPresent(Int.self, forKey: .indentLevel) ?? 0)
        calloutIcon = try c.decodeIfPresent(String.self, forKey: .calloutIcon) ?? "💡"
        colorTone = try c.decodeIfPresent(BlockColorTone.self, forKey: .colorTone) ?? .default
        textColorTone = try c.decodeIfPresent(BlockColorTone.self, forKey: .textColorTone) ?? .default
        codeLanguage = BlockCodeLanguage.normalize(try c.decodeIfPresent(String.self, forKey: .codeLanguage))
        showLineNumbers = try c.decodeIfPresent(Bool.self, forKey: .showLineNumbers) ?? true
        wrapCode = try c.decodeIfPresent(Bool.self, forKey: .wrapCode) ?? false
        columns = try c.decodeIfPresent([PageColumn].self, forKey: .columns) ?? []
        children = try c.decodeIfPresent([PageBlock].self, forKey: .children) ?? []
        targetPageId = try c.decodeIfPresent(UUID.self, forKey: .targetPageId); syncedSourceId = try c.decodeIfPresent(UUID.self, forKey: .syncedSourceId)
        inlineDatabaseId = try c.decodeIfPresent(UUID.self, forKey: .inlineDatabaseId); embeddedEntityId = try c.decodeIfPresent(UUID.self, forKey: .embeddedEntityId)
        embeddedDocumentId = try c.decodeIfPresent(UUID.self, forKey: .embeddedDocumentId); embeddedPageIndex = try c.decodeIfPresent(Int.self, forKey: .embeddedPageIndex)
        bookmarkURL = try c.decodeIfPresent(String.self, forKey: .bookmarkURL)
        metadata = try c.decodeIfPresent([String: String].self, forKey: .metadata) ?? [:]
    }

    public static func paragraph(_ text: String = "", colorTone: BlockColorTone = .default) -> PageBlock { PageBlock(type: .paragraph, text: text, colorTone: colorTone) }
    public static func heading1(_ text: String) -> PageBlock { PageBlock(type: .heading1, text: text) }
    public static func heading2(_ text: String) -> PageBlock { PageBlock(type: .heading2, text: text) }
    public static func heading3(_ text: String) -> PageBlock { PageBlock(type: .heading3, text: text) }
    public static func todo(_ text: String, isChecked: Bool = false) -> PageBlock { PageBlock(type: .todo, text: text, isChecked: isChecked) }
    public static func bulletList(_ text: String) -> PageBlock { PageBlock(type: .bulletList, text: text) }
    public static func numberedList(_ text: String) -> PageBlock { PageBlock(type: .numberedList, text: text) }
    public static func toggle(_ text: String, isExpanded: Bool = true, children: [PageBlock] = []) -> PageBlock { PageBlock(type: .toggle, text: text, isExpanded: isExpanded, children: children) }
    public static func callout(_ text: String, icon: String = "💡", tone: BlockColorTone = .blue) -> PageBlock { PageBlock(type: .callout, text: text, calloutIcon: icon, colorTone: tone) }
    public static func quote(_ text: String) -> PageBlock { PageBlock(type: .quote, text: text) }
    public static func codeBlock(_ code: String, language: String = "swift", showLineNumbers: Bool = true) -> PageBlock { PageBlock(type: .codeBlock, text: code, codeLanguage: language, showLineNumbers: showLineNumbers) }
    public static func equation(_ latex: String) -> PageBlock { PageBlock(type: .equation, text: latex) }
    public static func divider() -> PageBlock { PageBlock(type: .divider) }
    public static func tableOfContents() -> PageBlock { PageBlock(type: .tableOfContents) }
    public static func columnList(columns: [PageColumn]) -> PageBlock { PageBlock(type: .columnList, columns: BlockTreeEngine.normalizeColumnRatios(columns)) }
    public static func subpageLink(_ pageId: UUID, title: String = "Untitled Page") -> PageBlock { PageBlock(type: .subpageLink, text: title, targetPageId: pageId) }
    public static func syncedBlock(sourceId: UUID, blocks: [PageBlock] = [], title: String = "Synced Block") -> PageBlock { PageBlock(type: .syncedBlock, text: title, children: blocks, syncedSourceId: sourceId) }
    public static func inlineDatabase(_ databaseId: UUID?, title: String = "") -> PageBlock { PageBlock(type: .inlineDatabase, text: title, inlineDatabaseId: databaseId) }
    public static func mindMapEmbed(mindMapId: UUID, title: String, summary: String = "") -> PageBlock { PageBlock(type: .mindMapEmbed, text: title, embeddedEntityId: mindMapId, metadata: summary.isEmpty ? [:] : ["summary": summary]) }
    public static func bookmark(url: String, title: String = "", description: String = "") -> PageBlock { PageBlock(type: .bookmark, text: title.isEmpty ? url : title, bookmarkURL: url, metadata: description.isEmpty ? [:] : ["description": description]) }
    public static func columnList(columnCount: Int = 2) -> PageBlock {
        let clamped = min(max(2, columnCount), 3), ratio = 1.0 / Double(clamped)
        return PageBlock(type: .columnList, columns: (0..<clamped).map { _ in PageColumn(widthRatio: ratio, blocks: [.paragraph("")]) })
    }

    public var ownPlainText: String { !text.isEmpty ? text : (!richRuns.isEmpty ? richRuns.map(\.text).joined() : (bookmarkURL ?? "")) }
    public var inlineMarkdownText: String { matchingRichRuns.map { ImportExportService().renderMarkdownRuns($0) } ?? text }
    fileprivate var matchingRichRuns: [TextRun]? { (!richRuns.isEmpty && (text.isEmpty || text == richRuns.map(\.text).joined())) ? richRuns : nil }
}

// MARK: - BlockPage Entity

public struct BlockPage: Identifiable, Codable, Hashable, Sendable {
    public static let syncedSourcePropertyKey = "_syncedSource", fontStylePropertyKey = "_fontStyle", smallTextPropertyKey = "_smallText", descriptionPropertyKey = "_description"

    public var id: UUID
    public var parentPageId, folderId, linkedNoteId: UUID?
    public var title, icon: String
    public var coverStyle: String?
    public var isFavorite, isTemplate, isFullWidth, isDeleted: Bool
    public var blocks: [PageBlock]
    public var properties: [String: String]
    public var sortOrder: Int
    public var createdAt, updatedAt: Date

    public init(
        id: UUID = UUID(), parentPageId: UUID? = nil, folderId: UUID? = nil,
        title: String = "Untitled", icon: String = "", coverStyle: String? = nil,
        isFavorite: Bool = false, isTemplate: Bool = false, isFullWidth: Bool = false, isDeleted: Bool = false,
        blocks: [PageBlock] = [.paragraph("")], properties: [String: String] = [:],
        linkedNoteId: UUID? = nil, sortOrder: Int = 0, createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.id = id; self.parentPageId = parentPageId; self.folderId = folderId
        self.title = title; self.icon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        self.coverStyle = coverStyle; self.isFavorite = isFavorite; self.isTemplate = isTemplate
        self.isFullWidth = isFullWidth; self.isDeleted = isDeleted
        self.blocks = blocks.isEmpty ? [.paragraph("")] : blocks
        self.properties = properties; self.linkedNoteId = linkedNoteId
        self.sortOrder = sortOrder; self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    public var isSyncedSource: Bool {
        get { properties[Self.syncedSourcePropertyKey] == "true" }
        set { properties[Self.syncedSourcePropertyKey] = newValue ? "true" : nil }
    }

    public var fontStyle: BlockPageFontStyle {
        get { properties[Self.fontStylePropertyKey].flatMap(BlockPageFontStyle.init(rawValue:)) ?? .default }
        set { properties[Self.fontStylePropertyKey] = newValue == .default ? nil : newValue.rawValue }
    }

    public var isSmallText: Bool {
        get { properties[Self.smallTextPropertyKey] == "true" }
        set { properties[Self.smallTextPropertyKey] = newValue ? "true" : nil }
    }

    public var pageDescription: String {
        get { properties[Self.descriptionPropertyKey] ?? "" }
        set { properties[Self.descriptionPropertyKey] = newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : newValue }
    }

    public var userVisibleProperties: [(key: String, value: String)] {
        properties.filter { !$0.key.hasPrefix("_") }
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { ($0.key, $0.value) }
    }

    public var isEmojiIcon: Bool { !icon.isEmpty && !icon.contains(".") && !icon.allSatisfy(\.isASCII) }
    public var displayTitle: String { let t = title.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? "Untitled" : t }
    public var plainText: String { BlockTreeEngine.plainText(from: blocks) }
    public var headings: [BlockHeadingOutlineItem] { BlockTreeEngine.extractHeadings(from: blocks) }
    public var stats: BlockPageStats { BlockTreeEngine.computeStats(for: blocks) }

    public var snippet: String {
        let collapsed = plainText.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.count <= 140 ? collapsed : String(collapsed.prefix(140)) + "…"
    }

    // MARK: Markdown & Apple Note Bidirectional Conversion

    public func toMarkdown(includeTitleHeader: Bool = true) -> String {
        var lines: [String] = includeTitleHeader ? ["# \(displayTitle)", ""] : []
        for (key, value) in userVisibleProperties where !value.isEmpty { lines.append("- **\(key)**: \(value)") }
        if !userVisibleProperties.isEmpty { lines.append("") }
        lines.append(contentsOf: Self.renderBlocksMarkdown(blocks, indent: 0))
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func renderBlocksMarkdown(_ items: [PageBlock], indent: Int) -> [String] {
        let pad = String(repeating: "  ", count: max(0, indent))
        var out: [String] = []
        var numberedCounter = 0

        for block in items {
            numberedCounter = block.type == .numberedList ? numberedCounter + 1 : 0
            let inline = (block.type == .codeBlock || block.type == .equation) ? "" : block.inlineMarkdownText
            let content = inline.isEmpty ? block.ownPlainText : inline
            switch block.type {
            case .paragraph: out.append(content.isEmpty ? "" : "\(pad)\(content)")
            case .heading1: out.append("\(pad)# \(content)")
            case .heading2: out.append("\(pad)## \(content)")
            case .heading3: out.append("\(pad)### \(content)")
            case .todo: out.append("\(pad)- [\(block.isChecked ? "x" : " ")] \(content)")
            case .bulletList: out.append("\(pad)- \(content)")
            case .numberedList: out.append("\(pad)\(numberedCounter). \(content)")
            case .toggle:
                out.append("\(pad)- **\(content.isEmpty ? "Toggle" : content)**")
                if !block.children.isEmpty { out.append(contentsOf: renderBlocksMarkdown(block.children, indent: indent + 1)) }
            case .callout: out.append("\(pad)> \(block.calloutIcon) \(content)")
            case .quote: out.append("\(pad)> \(content)")
            case .codeBlock:
                out.append("\(pad)```\(block.codeLanguage)")
                out.append(contentsOf: content.split(separator: "\n", omittingEmptySubsequences: false).map { "\(pad)\($0)" })
                out.append("\(pad)```")
            case .equation: out.append("\(pad)$$\n\(pad)\(content)\n\(pad)$$")
            case .divider: out.append("\(pad)---")
            case .columnList:
                for (i, col) in block.columns.enumerated() {
                    out.append("\(pad)<!-- Column \(i + 1) -->")
                    out.append(contentsOf: renderBlocksMarkdown(col.blocks, indent: indent))
                }
            case .subpageLink:
                let title = content.isEmpty ? "Subpage" : content
                out.append(block.targetPageId.map { "\(pad)- [\(title)](aexus://workspace/\($0.uuidString))" } ?? "\(pad)- [[\(title)]]")
            case .syncedBlock: out.append(contentsOf: renderBlocksMarkdown(block.children, indent: indent))
            case .inlineDatabase:
                let label = content.isEmpty ? "Embedded Database" : content
                out.append(block.inlineDatabaseId.map { "\(pad)[Database: \(label)](aexus://database/\($0.uuidString))" } ?? "\(pad)[Database: \(label)]")
            case .mindMapEmbed: out.append("\(pad)- 🧠 Mind Map: \(content)")
            case .tableOfContents: out.append("\(pad)*[Table of Contents]*")
            case .bookmark:
                let url = block.bookmarkURL ?? content
                out.append("\(pad)[\(content.isEmpty ? url : content)](\(url))")
            case .simpleTable:
                let rows = block.tableRows
                if let header = rows.first, !header.isEmpty {
                    out.append("\(pad)| " + header.joined(separator: " | ") + " |")
                    out.append("\(pad)| " + header.map { _ in "---" }.joined(separator: " | ") + " |")
                    for row in rows.dropFirst() { out.append("\(pad)| " + row.joined(separator: " | ") + " |") }
                }
            }
            if block.type != .toggle && block.type != .syncedBlock && !block.children.isEmpty {
                out.append(contentsOf: renderBlocksMarkdown(block.children, indent: indent + 1))
            }
        }
        return out
    }

    public static func fromNote(_ note: Note, parentPageId: UUID? = nil) -> BlockPage {
        var converted: [PageBlock] = []
        var skippedTitle = false
        let trimmedNoteTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines)

        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for para in paragraphs {
                    let text = para.plainText
                    if !skippedTitle, para.style == .title, text.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedNoteTitle {
                        skippedTitle = true; continue
                    }
                    skippedTitle = true
                    let mapped: PageBlockType = switch para.style {
                    case .title, .heading: .heading1
                    case .subheading: .heading2
                    case .body: .paragraph
                    case .monostyled: .codeBlock
                    case .blockQuote: .quote
                    case .checklist: .todo
                    case .bulletList, .dashedList: .bulletList
                    case .numberedList: .numberedList
                    }
                    converted.append(PageBlock(id: para.id, type: mapped, text: text, richRuns: para.runs, isChecked: para.isChecked, isExpanded: !para.isCollapsed, indentLevel: para.indentLevel, codeLanguage: para.codeLanguage ?? "swift"))
                }
            case .divider(let segId): converted.append(PageBlock(id: segId, type: .divider))
            case .database(let segId, let databaseId, _): converted.append(PageBlock(id: segId, type: .inlineDatabase, inlineDatabaseId: databaseId))
            case .latex(let segId, let expr): converted.append(PageBlock(id: segId, type: .equation, text: expr))
            case .bookmark(let segId, let url, let bTitle, let desc):
                var block = PageBlock.bookmark(url: url, title: bTitle ?? url, description: desc ?? "")
                block.id = segId; converted.append(block)
            case .table(_, let tableData):
                converted.append(.codeBlock(tableData.rows.map { $0.joined(separator: " | ") }.joined(separator: "\n"), language: "markdown", showLineNumbers: false))
            case .drawioDiagram(_, _, let caption):
                converted.append(.callout(caption ?? "Aexus Pad Diagram", icon: "📐", tone: .orange))
            case .attachment, .sketch, .audio:
                let text = segment.plainText
                if !text.isEmpty { converted.append(.paragraph(text)) }
            }
        }

        let props: [String: String] = note.tags.isEmpty ? [:] : ["Tags": note.tags.joined(separator: ", ")]
        return BlockPage(
            parentPageId: parentPageId, folderId: note.folderId,
            title: note.title.isEmpty ? "Untitled" : note.title,
            icon: note.isPinned ? "pin.fill" : "doc.richtext", isFavorite: note.isPinned,
            blocks: converted.isEmpty ? [.paragraph("")] : converted, properties: props,
            linkedNoteId: note.id, createdAt: note.createdAt, updatedAt: note.updatedAt
        )
    }

    public func toNoteDocument() -> NoteDocument {
        var segments: [DocumentSegment] = []
        let markdown = ImportExportService()
        var currentParagraphs: [RichParagraph] = [RichParagraph(style: .title, runs: [TextRun(text: displayTitle)])]

        func flush() {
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
                case .paragraph: currentParagraphs.append(RichParagraph(id: block.id, style: .body, runs: runs, indentLevel: indent))
                case .heading1: currentParagraphs.append(RichParagraph(id: block.id, style: .heading, runs: runs, indentLevel: indent))
                case .heading2, .heading3: currentParagraphs.append(RichParagraph(id: block.id, style: .subheading, runs: runs, indentLevel: indent))
                case .todo: currentParagraphs.append(RichParagraph(id: block.id, style: .checklist, runs: runs, isChecked: block.isChecked, indentLevel: indent))
                case .bulletList: currentParagraphs.append(RichParagraph(id: block.id, style: .bulletList, runs: runs, indentLevel: indent))
                case .numberedList: currentParagraphs.append(RichParagraph(id: block.id, style: .numberedList, runs: runs, indentLevel: indent))
                case .toggle:
                    currentParagraphs.append(RichParagraph(id: block.id, style: .subheading, runs: [TextRun(text: text.isEmpty ? "Toggle" : text)], indentLevel: indent, isCollapsed: !block.isExpanded))
                    appendBlockList(block.children, extraIndent: extraIndent + 1)
                case .callout: currentParagraphs.append(RichParagraph(id: block.id, style: .blockQuote, runs: [TextRun(text: "\(block.calloutIcon) \(text)")], indentLevel: indent))
                case .quote: currentParagraphs.append(RichParagraph(id: block.id, style: .blockQuote, runs: runs, indentLevel: indent))
                case .codeBlock: currentParagraphs.append(RichParagraph(id: block.id, style: .monostyled, runs: [TextRun(text: text)], indentLevel: indent, codeLanguage: block.codeLanguage))
                case .equation: flush(); segments.append(.latex(id: block.id, expression: text))
                case .divider: flush(); segments.append(.divider(id: block.id))
                case .columnList: for col in block.columns { appendBlockList(col.blocks, extraIndent: extraIndent) }
                case .inlineDatabase:
                    if let dbId = block.inlineDatabaseId { flush(); segments.append(.database(id: block.id, databaseId: dbId, preferredViewType: nil)) }
                case .bookmark:
                    if let url = block.bookmarkURL, !url.isEmpty {
                        flush(); segments.append(.bookmark(id: block.id, url: url, title: text.isEmpty ? nil : text, descriptionText: block.metadata["description"]))
                    }
                case .simpleTable:
                    let rows = block.tableRows
                    if !rows.isEmpty {
                        flush()
                        let cols = max(1, rows.map(\.count).max() ?? 1)
                        let normalized = rows.map { $0.count >= cols ? Array($0.prefix(cols)) : $0 + Array(repeating: "", count: cols - $0.count) }
                        segments.append(.table(id: block.id, data: TableData(rows: normalized, hasHeaderRow: block.tableHasHeaderRow)))
                    }
                case .subpageLink, .mindMapEmbed: currentParagraphs.append(RichParagraph(id: block.id, style: .bulletList, runs: [TextRun(text: text)], indentLevel: indent))
                case .syncedBlock: appendBlockList(block.children, extraIndent: extraIndent)
                case .tableOfContents: break
                }
                if block.type != .toggle && block.type != .syncedBlock && !block.children.isEmpty {
                    appendBlockList(block.children, extraIndent: extraIndent + 1)
                }
            }
        }

        appendBlockList(blocks)
        flush()
        return segments.isEmpty ? .empty() : NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: segments)
    }

    public func toNote(folderId fallbackFolderId: UUID) -> Note {
        let doc = toNoteDocument()
        let statsVal = stats
        let resolvedPlain = [displayTitle, plainText].filter { !$0.isEmpty }.joined(separator: "\n")
        return Note(
            id: linkedNoteId ?? UUID(), folderId: folderId ?? fallbackFolderId,
            title: displayTitle, snippet: snippet, document: doc, plainText: resolvedPlain,
            isPinned: isFavorite, createdAt: createdAt, updatedAt: Date(),
            hasChecklist: statsVal.todoTotal > 0,
            hasMath: BlockTreeEngine.flattenBlocks(blocks).contains { $0.block.type == .equation },
            wordCount: statsVal.words, characterCount: statsVal.characters
        )
    }
}

// MARK: - Hierarchy, Outline, Stats & Synced Reference Models

public struct BlockPageTreeNode: Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID { page.id }
    public let page: BlockPage
    public var children: [BlockPageTreeNode]
    public init(page: BlockPage, children: [BlockPageTreeNode] = []) { self.page = page; self.children = children }
}

public struct BlockHeadingOutlineItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let level: Int
    public let title: String
    public init(id: UUID, level: Int, title: String) { self.id = id; self.level = min(max(1, level), 3); self.title = title }
}

public struct BlockPageStats: Equatable, Hashable, Sendable {
    public let words, characters, readingMinutes, blockCount, todoCompleted, todoTotal: Int
    public init(words: Int = 0, characters: Int = 0, readingMinutes: Int = 0, blockCount: Int = 0, todoCompleted: Int = 0, todoTotal: Int = 0) {
        self.words = words; self.characters = characters; self.readingMinutes = readingMinutes
        self.blockCount = blockCount; self.todoCompleted = todoCompleted; self.todoTotal = todoTotal
    }
}

public struct SyncedBlockReference: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(pageId.uuidString):\(blockId.uuidString)" }
    public let sourceId, pageId, blockId: UUID
    public let pageTitle, pageIcon: String
    public init(sourceId: UUID, pageId: UUID, pageTitle: String, pageIcon: String, blockId: UUID) {
        self.sourceId = sourceId; self.pageId = pageId; self.pageTitle = pageTitle; self.pageIcon = pageIcon; self.blockId = blockId
    }
}

// MARK: - Pure Block Tree Manipulation Engine

public enum BlockInsertPosition: Sendable { case before, after, insideEnd }
public enum BlockMoveDirection: Sendable { case up, down }
public enum BlockDropEdge: String, Sendable { case above, below }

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
    public func searchMatches(terms: [String], limit: Int) -> [BlockPageSearchMatch] {
        let terms = terms.map { $0.lowercased() }.filter { !$0.isEmpty }
        guard !terms.isEmpty, limit > 0 else { return [] }
        let lowerTitle = displayTitle.lowercased()
        let contentTerms = terms.filter { !lowerTitle.contains($0) }
        if contentTerms.isEmpty { return [.init(blockId: nil, snippet: snippet, location: nil)] }

        func matches(_ text: String) -> Bool { let l = text.lowercased(); return contentTerms.allSatisfy { l.contains($0) } }
        func excerpt(_ text: String) -> String {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let first = contentTerms[0]
            let hit = line.range(of: first, options: [.caseInsensitive])?.lowerBound ?? line.startIndex
            let start = line.index(hit, offsetBy: -32, limitedBy: line.startIndex) ?? line.startIndex
            let end = line.index(start, offsetBy: max(140, first.count + 32), limitedBy: line.endIndex) ?? line.endIndex
            return (start == line.startIndex ? "" : "…") + line[start..<end] + (end == line.endIndex ? "" : "…")
        }

        let entries = BlockTreeEngine.flattenBlocks(blocks)
        var entriesById: [UUID: FlattenedBlockEntry]?
        var results: [BlockPageSearchMatch] = []
        for entry in entries {
            let text = entry.block.ownPlainText
            guard !text.isEmpty, matches(text) else { continue }
            if entriesById == nil { entriesById = Dictionary(uniqueKeysWithValues: entries.map { ($0.block.id, $0) }) }
            var current = entry
            var path: [String] = []
            while let parentId = current.parentBlockId, let parent = entriesById?[parentId] {
                if let colId = current.columnId, let idx = parent.block.columns.firstIndex(where: { $0.id == colId }) {
                    path.append("第 \(idx + 1) 列")
                } else if parent.block.type == .toggle, !parent.block.ownPlainText.isEmpty {
                    path.append(String(parent.block.ownPlainText.prefix(45)))
                }
                current = parent
            }
            results.append(.init(blockId: entry.block.id, snippet: excerpt(text), location: path.isEmpty ? nil : path.reversed().joined(separator: " · ")))
            if results.count == limit { return results }
        }
        if results.isEmpty, let prop = userVisibleProperties.first(where: { matches("\($0.key) \($0.value)") }) {
            return [.init(blockId: nil, snippet: excerpt("\(prop.key)：\(prop.value)"), location: nil)]
        }
        return results
    }
}

public enum BlockTreeEngine {
    public static let maxTraversalDepth = 32

    private static func mapNested(_ block: PageBlock, ensureColumnNonEmpty: Bool = false, _ fn: ([PageBlock]) -> [PageBlock]) -> PageBlock {
        var next = block
        if next.type == .columnList && !next.columns.isEmpty {
            next.columns = next.columns.map { col in
                var c = col
                let mapped = fn(col.blocks)
                c.blocks = (ensureColumnNonEmpty && mapped.isEmpty) ? [.paragraph("")] : mapped
                return c
            }
        }
        if !next.children.isEmpty { next.children = fn(next.children) }
        return next
    }

    private static func isBlankParagraph(_ block: PageBlock) -> Bool {
        block.type == .paragraph && block.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func parseMarkdown(_ markdown: String) -> [PageBlock] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [PageBlock] = []
        var inCode = false, codeLang = "swift", codeLines: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inCode {
                if trimmed.hasPrefix("```") {
                    blocks.append(.codeBlock(codeLines.joined(separator: "\n"), language: codeLang))
                    inCode = false; codeLines = []
                } else { codeLines.append(line) }
                continue
            }
            if trimmed.hasPrefix("```") {
                inCode = true
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                codeLang = lang.isEmpty ? "swift" : lang; codeLines = []; continue
            }
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("### ") { blocks.append(.heading3(String(trimmed.dropFirst(4)))) }
            else if trimmed.hasPrefix("## ") { blocks.append(.heading2(String(trimmed.dropFirst(3)))) }
            else if trimmed.hasPrefix("# ") { blocks.append(.heading1(String(trimmed.dropFirst(2)))) }
            else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") { blocks.append(.todo(String(trimmed.dropFirst(6)), isChecked: true)) }
            else if trimmed.hasPrefix("- [ ] ") { blocks.append(.todo(String(trimmed.dropFirst(6)), isChecked: false)) }
            else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { blocks.append(.bulletList(String(trimmed.dropFirst(2)))) }
            else if trimmed.hasPrefix("> ") { blocks.append(.quote(String(trimmed.dropFirst(2)))) }
            else if trimmed == "---" { blocks.append(.divider()) }
            else { blocks.append(.paragraph(line)) }
        }
        return blocks.isEmpty ? [.paragraph("")] : blocks
    }

    public static func flattenBlocks(_ blocks: [PageBlock]) -> [FlattenedBlockEntry] {
        var results: [FlattenedBlockEntry] = []
        var visited: Set<UUID> = []
        func walk(_ items: [PageBlock], parentId: UUID?, columnId: UUID?, depth: Int) {
            guard depth < maxTraversalDepth else { return }
            for (idx, block) in items.enumerated() where visited.insert(block.id).inserted {
                results.append(FlattenedBlockEntry(block: block, parentBlockId: parentId, columnId: columnId, depth: depth, siblingIndex: idx))
                if block.type == .columnList {
                    for col in block.columns { walk(col.blocks, parentId: block.id, columnId: col.id, depth: depth + 1) }
                }
                if !block.children.isEmpty { walk(block.children, parentId: block.id, columnId: nil, depth: depth + 1) }
            }
        }
        walk(blocks, parentId: nil, columnId: nil, depth: 0)
        return results
    }

    public static func findBlock(id: UUID, in blocks: [PageBlock]) -> PageBlock? {
        for block in blocks {
            if block.id == id { return block }
            if block.type == .columnList {
                for col in block.columns { if let hit = findBlock(id: id, in: col.blocks) { return hit } }
            }
            if !block.children.isEmpty, let hit = findBlock(id: id, in: block.children) { return hit }
        }
        return nil
    }

    public static func cloneWithFreshIDs(_ block: PageBlock) -> PageBlock {
        cloneWithFreshIDs(block, blockIds: [:]) { _ in }
    }

    internal static func cloneWithFreshIDs(_ block: PageBlock, blockIds: [UUID: UUID], update: (inout PageBlock) -> Void) -> PageBlock {
        var copy = block
        copy.id = blockIds[block.id] ?? UUID()
        copy.columns = block.columns.map { PageColumn(id: UUID(), widthRatio: $0.widthRatio, blocks: $0.blocks.map { cloneWithFreshIDs($0, blockIds: blockIds, update: update) }) }
        copy.children = block.children.map { cloneWithFreshIDs($0, blockIds: blockIds, update: update) }
        update(&copy)
        return copy
    }

    public static func updateBlock(id: UUID, in blocks: [PageBlock], transform: (inout PageBlock) -> Void) -> [PageBlock] {
        blocks.map { block in
            if block.id == id { var next = block; transform(&next); return next }
            return mapNested(block) { updateBlock(id: id, in: $0, transform: transform) }
        }
    }

    public static func insertBlock(_ newBlock: PageBlock, relativeTo anchorId: UUID?, position: BlockInsertPosition = .after, in blocks: [PageBlock]) -> [PageBlock] {
        guard let anchorId else { return blocks + [newBlock] }
        if position == .insideEnd {
            return updateBlock(id: anchorId, in: blocks) { $0.isExpanded = true; $0.children.append(newBlock) }
        }
        var didInsert = false
        func insertInList(_ list: [PageBlock]) -> [PageBlock] {
            var output: [PageBlock] = []
            output.reserveCapacity(list.count + 1)
            for item in list {
                if item.id == anchorId && !didInsert {
                    didInsert = true
                    output.append(contentsOf: position == .before ? [newBlock, item] : [item, newBlock])
                    continue
                }
                output.append(didInsert ? item : mapNested(item, insertInList))
            }
            return output
        }
        let result = insertInList(blocks)
        return didInsert ? result : (result + [newBlock])
    }

    public static func deleteBlock(id: UUID, in blocks: [PageBlock]) -> [PageBlock] {
        func removeInList(_ list: [PageBlock]) -> [PageBlock] {
            list.compactMap { $0.id == id ? nil : mapNested($0, ensureColumnNonEmpty: true, removeInList) }
        }
        let cleaned = removeInList(blocks)
        return cleaned.isEmpty ? [.paragraph("")] : cleaned
    }

    public static func duplicateBlock(id: UUID, in blocks: [PageBlock]) -> (blocks: [PageBlock], duplicatedId: UUID?) {
        guard let original = findBlock(id: id, in: blocks) else { return (blocks, nil) }
        let cloned = cloneWithFreshIDs(original)
        return (insertBlock(cloned, relativeTo: id, position: .after, in: blocks), cloned.id)
    }

    public static func moveBlock(id: UUID, direction: BlockMoveDirection, in blocks: [PageBlock]) -> [PageBlock] {
        func reorder(_ list: [PageBlock]) -> [PageBlock] {
            if let idx = list.firstIndex(where: { $0.id == id }) {
                let targetIdx = direction == .up ? idx - 1 : idx + 1
                guard targetIdx >= 0 && targetIdx < list.count else { return list }
                var copy = list; copy.swapAt(idx, targetIdx); return copy
            }
            return list.map { mapNested($0, reorder) }
        }
        return reorder(blocks)
    }

    public static func moveBlock(id movingId: UUID, toTarget targetId: UUID, edge: BlockDropEdge, in blocks: [PageBlock]) -> [PageBlock] {
        guard movingId != targetId, let moving = findBlock(id: movingId, in: blocks) else { return blocks }
        guard !Set(flattenBlocks([moving]).map(\.block.id)).contains(targetId) else { return blocks }
        return insertBlock(moving, relativeTo: targetId, position: edge == .above ? .before : .after, in: deleteBlock(id: movingId, in: blocks))
    }

    // MARK: Multi-Column Layout Transformations

    public static func normalizeColumnRatios(_ columns: [PageColumn], minRatio: Double = 0.18) -> [PageColumn] {
        guard !columns.isEmpty else { return [] }
        let clamped = columns.map { max(minRatio, $0.widthRatio.isFinite ? $0.widthRatio : 1.0) }
        let sum = clamped.reduce(0, +)
        guard sum > 0 else {
            let equal = 1.0 / Double(columns.count)
            return columns.map { var c = $0; c.widthRatio = equal; return c }
        }
        return zip(columns, clamped).map { var c = $0; c.widthRatio = $1 / sum; return c }
    }

    public static func adjustColumnRatio(columns: [PageColumn], dividerIndex: Int, deltaRatio: Double, minRatio: Double = 0.18) -> [PageColumn] {
        var normalized = normalizeColumnRatios(columns, minRatio: minRatio)
        guard dividerIndex >= 0 && (dividerIndex + 1) < normalized.count else { return normalized }
        let pairTotal = normalized[dividerIndex].widthRatio + normalized[dividerIndex + 1].widthRatio
        guard pairTotal > minRatio * 2 else { return normalized }
        let nextLeft = min(max(minRatio, normalized[dividerIndex].widthRatio + deltaRatio), pairTotal - minRatio)
        normalized[dividerIndex].widthRatio = nextLeft
        normalized[dividerIndex + 1].widthRatio = pairTotal - nextLeft
        return normalizeColumnRatios(normalized, minRatio: minRatio)
    }

    public static func turnIntoColumns(blockId: UUID, columnCount: Int, in blocks: [PageBlock]) -> [PageBlock] {
        let target = min(max(2, columnCount), 3)
        let equal = 1.0 / Double(target)
        return updateBlock(id: blockId, in: blocks) { block in
            if block.type == .columnList {
                var cols = block.columns
                if cols.count < target {
                    while cols.count < target { cols.append(PageColumn(widthRatio: equal, blocks: [.paragraph("")])) }
                } else if cols.count > target {
                    let overflow = cols[target...].flatMap(\.blocks).filter { !isBlankParagraph($0) }
                    cols = Array(cols.prefix(target))
                    if !overflow.isEmpty { cols[target - 1].blocks.append(contentsOf: overflow) }
                }
                for idx in cols.indices { cols[idx].widthRatio = equal }
                block.columns = normalizeColumnRatios(cols)
            } else {
                var first = block; first.id = UUID()
                var cols = [PageColumn(widthRatio: equal, blocks: [first])]
                for _ in 1..<target { cols.append(PageColumn(widthRatio: equal, blocks: [.paragraph("")])) }
                block = PageBlock(id: block.id, type: .columnList, columns: normalizeColumnRatios(cols))
            }
        }
    }

    public static func unwrapColumns(blockId: UUID, in blocks: [PageBlock]) -> [PageBlock] {
        func expand(_ list: [PageBlock]) -> [PageBlock] {
            var out: [PageBlock] = []
            for item in list {
                if item.id == blockId && item.type == .columnList {
                    let nonBlank = item.columns.flatMap(\.blocks).filter { !isBlankParagraph($0) }
                    out.append(contentsOf: nonBlank.isEmpty ? [.paragraph("")] : nonBlank)
                } else {
                    out.append(mapNested(item, expand))
                }
            }
            return out
        }
        let result = expand(blocks)
        return result.isEmpty ? [.paragraph("")] : result
    }

    // MARK: Markdown Prefix Auto-Transform

    public static func detectMarkdownPrefix(in rawText: String) -> (newType: PageBlockType, isChecked: Bool, remainingText: String)? {
        if rawText.hasPrefix("### ") { return (.heading3, false, String(rawText.dropFirst(4))) }
        if rawText.hasPrefix("## ") { return (.heading2, false, String(rawText.dropFirst(3))) }
        if rawText.hasPrefix("# ") { return (.heading1, false, String(rawText.dropFirst(2))) }
        if rawText.hasPrefix("[] ") || rawText.hasPrefix("[ ] ") { return (.todo, false, String(rawText.dropFirst(rawText.hasPrefix("[] ") ? 3 : 4))) }
        if rawText.lowercased().hasPrefix("[x] ") { return (.todo, true, String(rawText.dropFirst(4))) }
        if rawText.hasPrefix("- ") || rawText.hasPrefix("* ") { return (.bulletList, false, String(rawText.dropFirst(2))) }
        if rawText.hasPrefix("1. ") { return (.numberedList, false, String(rawText.dropFirst(3))) }
        if rawText.hasPrefix(">> ") { return (.toggle, false, String(rawText.dropFirst(3))) }
        if rawText.hasPrefix("> ") { return (.quote, false, String(rawText.dropFirst(2))) }
        if rawText == "---" || rawText == "***" { return (.divider, false, "") }
        if rawText.hasPrefix("```") && rawText.count >= 3 && rawText.hasSuffix(" ") { return (.codeBlock, false, "") }
        return nil
    }

    // MARK: Plain Text, Headings & CJK/Latin Stats

    public static func plainText(from blocks: [PageBlock]) -> String {
        flattenBlocks(blocks).map { $0.block.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    public static func extractHeadings(from blocks: [PageBlock]) -> [BlockHeadingOutlineItem] {
        flattenBlocks(blocks).compactMap { entry in
            guard let level = entry.block.type.headingLevel else { return nil }
            let trimmed = entry.block.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : BlockHeadingOutlineItem(id: entry.block.id, level: level, title: trimmed)
        }
    }

    public static func computeStats(for blocks: [PageBlock]) -> BlockPageStats {
        let flat = flattenBlocks(blocks)
        var textParts: [String] = [], todoCompleted = 0, todoTotal = 0
        for entry in flat {
            let own = entry.block.ownPlainText
            if !own.isEmpty { textParts.append(own) }
            if entry.block.type == .todo {
                todoTotal += 1
                if entry.block.isChecked { todoCompleted += 1 }
            }
        }
        let joined = textParts.joined(separator: " ")
        var cjkCount = 0, nonWhitespaceChars = 0, asciiBuffer = ""
        asciiBuffer.reserveCapacity(joined.count)
        for scalar in joined.unicodeScalars {
            if !scalar.properties.isWhitespace { nonWhitespaceChars += 1 }
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v) {
                cjkCount += 1; asciiBuffer.append(" ")
            } else {
                asciiBuffer.unicodeScalars.append(scalar)
            }
        }
        let totalWords = cjkCount + asciiBuffer.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).count
        let readingMinutes = totalWords == 0 ? 0 : max(1, Int(ceil(Double(totalWords) / 240.0)))
        return BlockPageStats(words: totalWords, characters: nonWhitespaceChars, readingMinutes: readingMinutes, blockCount: flat.count, todoCompleted: todoCompleted, todoTotal: todoTotal)
    }

    public static func replacingSyncedMirrors(sourceId: UUID, updatedBlocks: [PageBlock], in blocks: [PageBlock]) -> (blocks: [PageBlock], didChange: Bool) {
        var changed = false
        func walk(_ list: [PageBlock]) -> [PageBlock] {
            list.map { item in
                if item.type == .syncedBlock && item.syncedSourceId == sourceId {
                    var next = item
                    if next.children != updatedBlocks { next.children = updatedBlocks; changed = true }
                    return next
                }
                return mapNested(item, walk)
            }
        }
        return (walk(blocks), changed)
    }
}
