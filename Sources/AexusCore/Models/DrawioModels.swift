import Foundation
#if canImport(AppKit)
import AppKit
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Draw.io Native Diagram & Node-Note Organic Fusion Models

/// Dedicated VS Code-style folder in the Pad sidebar, completely independent from Notes & Map folders.
public struct DrawioFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var parentId: UUID?
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        parentId: UUID? = nil,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.parentId = parentId
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Persisted Draw.io multi-page diagram board stored in SQLite (`drawio_diagrams`).
public struct DrawioDiagram: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var folderId: UUID?
    /// Dedicated Pad sidebar folder (`drawio_folders`), completely decoupled from Notes `folders`.
    public var padFolderId: UUID?
    public var title: String
    /// Full uncompressed `<mxfile>...</mxfile>` XML across all diagram pages.
    public var xmlContent: String
    /// Cached vector SVG preview of the primary/active page for instant rendering in sidebars, notes, and inspectors.
    public var svgPreview: String?
    public var icon: String
    public var accentHex: String
    public var isPinned: Bool
    /// When `true` (default), every newly added primary vertex on the Draw.io canvas automatically creates & binds a 1:1 Aexus Note.
    public var autoBindNewNodes: Bool
    /// When `true` (default), connecting or disconnecting two note-bound vertices in Draw.io syncs directed `NoteLink` edges.
    public var syncEdgesToNoteLinks: Bool
    public var nodeCount: Int
    public var edgeCount: Int
    public var pageCount: Int
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        folderId: UUID? = nil,
        padFolderId: UUID? = nil,
        title: String = "Untitled Diagram",
        xmlContent: String = DrawioDiagram.blankXML(title: "Page-1"),
        svgPreview: String? = nil,
        icon: String = "square.on.circle",
        accentHex: String = "#F08705",
        isPinned: Bool = false,
        autoBindNewNodes: Bool = true,
        syncEdgesToNoteLinks: Bool = true,
        nodeCount: Int = 0,
        edgeCount: Int = 0,
        pageCount: Int = 1,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.folderId = folderId
        self.padFolderId = padFolderId
        self.title = title
        self.xmlContent = xmlContent
        self.svgPreview = svgPreview
        self.icon = icon
        self.accentHex = accentHex
        self.isPinned = isPinned
        self.autoBindNewNodes = autoBindNewNodes
        self.syncEdgesToNoteLinks = syncEdgesToNoteLinks
        self.nodeCount = nodeCount
        self.edgeCount = edgeCount
        self.pageCount = max(1, pageCount)
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public static func blankXML(title: String = "Page-1", pageId: String = "page-1") -> String {
        let escapedName = DrawioLabelSanitizer.escapeXMLAttribute(title.isEmpty ? "Page-1" : title)
        let escapedId = DrawioLabelSanitizer.escapeXMLAttribute(pageId.isEmpty ? "page-1" : pageId)
        return """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
          <diagram id="\(escapedId)" name="\(escapedName)">
            <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="1600" pageHeight="1000" math="1" shadow="0">
              <root>
                <mxCell id="0" />
                <mxCell id="1" parent="0" />
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """
    }
}

/// Persisted 1:1 / N:1 binding index mapping a specific Draw.io `(diagramId, pageId, cellId)` vertex to an Aexus `Note`.
/// Enables O(1) reverse lookup ("Which Draw.io diagrams and pages contain this Note?") and instant spotlight jump.
public struct DrawioNodeBinding: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(diagramId.uuidString):\(pageId):\(cellId)" }
    public var diagramId: UUID
    public var pageId: String
    public var pageName: String
    public var cellId: String
    public var cellLabel: String
    public var noteId: UUID
    public var updatedAt: Date

    public init(
        diagramId: UUID,
        pageId: String,
        pageName: String = "Page-1",
        cellId: String,
        cellLabel: String = "",
        noteId: UUID,
        updatedAt: Date = Date()
    ) {
        self.diagramId = diagramId
        self.pageId = pageId
        self.pageName = pageName
        self.cellId = cellId
        self.cellLabel = cellLabel
        self.noteId = noteId
        self.updatedAt = updatedAt
    }
}

/// A standalone, rich `NoteDocument` owned exclusively by a Pad (Draw.io) diagram shape,
/// stored in `drawio_detached_notes` and completely decoupled from the Notes page (`notes` table).
public struct DrawioDetachedNote: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var diagramId: UUID
    public var title: String
    public var document: NoteDocument
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        diagramId: UUID,
        title: String,
        document: NoteDocument = NoteDocument.fromPlainText(""),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.diagramId = diagramId
        self.title = title
        self.document = document
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Enriched reverse-backlink record showing where a given `Note` appears across all Draw.io diagrams.
public struct DrawioNoteBacklink: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(diagramId.uuidString):\(pageId):\(cellId)" }
    public let diagramId: UUID
    public let diagramTitle: String
    public let diagramIcon: String
    public let diagramAccentHex: String
    public let svgPreview: String?
    public let pageId: String
    public let pageName: String
    public let cellId: String
    public let cellLabel: String
    public let noteId: UUID
    public let updatedAt: Date

    public init(
        diagramId: UUID,
        diagramTitle: String,
        diagramIcon: String,
        diagramAccentHex: String,
        svgPreview: String?,
        pageId: String,
        pageName: String,
        cellId: String,
        cellLabel: String,
        noteId: UUID,
        updatedAt: Date
    ) {
        self.diagramId = diagramId
        self.diagramTitle = diagramTitle
        self.diagramIcon = diagramIcon
        self.diagramAccentHex = diagramAccentHex
        self.svgPreview = svgPreview
        self.pageId = pageId
        self.pageName = pageName
        self.cellId = cellId
        self.cellLabel = cellLabel
        self.noteId = noteId
        self.updatedAt = updatedAt
    }
}

/// Directed edge between two Note-bound Draw.io vertices extracted from the live graph model.
public struct DrawioDirectedNoteEdge: Codable, Equatable, Hashable, Sendable {
    public let sourceNoteId: UUID
    public let targetNoteId: UUID
    public let label: String

    public init(sourceNoteId: UUID, targetNoteId: UUID, label: String = "") {
        self.sourceNoteId = sourceNoteId
        self.targetNoteId = targetNoteId
        self.label = label
    }
}

/// Unlabeled directed `(sourceNoteId -> targetNoteId)` pair used for WikiLink edge diffing so changing
/// an edge's visual label or maintaining parallel labeled edges never falsely disconnects `[[WikiLink]]`s.
public struct DrawioNotePair: Codable, Equatable, Hashable, Sendable {
    public let sourceNoteId: UUID
    public let targetNoteId: UUID

    public init(sourceNoteId: UUID, targetNoteId: UUID) {
        self.sourceNoteId = sourceNoteId
        self.targetNoteId = targetNoteId
    }

    public init(_ edge: DrawioDirectedNoteEdge) {
        self.sourceNoteId = edge.sourceNoteId
        self.targetNoteId = edge.targetNoteId
    }
}

/// Live Note metadata summary pushed from Swift to Draw.io (`aexus-bridge.js`) to render real-time visual badges,
/// checklist completion rings, tag color pills, and rich hover tooltips directly on bound Draw.io shapes.
public struct DrawioNoteOverlayMetadata: Codable, Equatable, Hashable, Sendable {
    public let noteId: UUID
    public let title: String
    public let snippet: String
    public let folderName: String
    public let folderColorHex: String
    public let tags: [String]
    public let wordCount: Int
    public let checklistDone: Int
    public let checklistTotal: Int
    public let hasMath: Bool
    public let hasTables: Bool
    public let hasAttachments: Bool
    public let isPinned: Bool
    public let isLocked: Bool
    public let isRedacted: Bool
    public let isDeleted: Bool

    public init(
        noteId: UUID,
        title: String,
        snippet: String,
        folderName: String,
        folderColorHex: String,
        tags: [String],
        wordCount: Int,
        checklistDone: Int,
        checklistTotal: Int,
        hasMath: Bool,
        hasTables: Bool,
        hasAttachments: Bool,
        isPinned: Bool,
        isLocked: Bool,
        isRedacted: Bool = false,
        isDeleted: Bool
    ) {
        self.noteId = noteId
        self.title = title
        self.snippet = snippet
        self.folderName = folderName
        self.folderColorHex = folderColorHex
        self.tags = tags
        self.wordCount = wordCount
        self.checklistDone = checklistDone
        self.checklistTotal = checklistTotal
        self.hasMath = hasMath
        self.hasTables = hasTables
        self.hasAttachments = hasAttachments
        self.isPinned = isPinned
        self.isLocked = isLocked
        self.isRedacted = isRedacted
        self.isDeleted = isDeleted
    }
}

/// Request to jump straight to a specific Draw.io diagram, page, and cell with smooth pan/zoom + spotlight pulse.
public struct DrawioSpotlightTarget: Equatable, Sendable {
    public let token: UUID
    public let diagramId: UUID
    public let pageId: String?
    public let cellId: String?
    public let noteId: UUID?

    public init(
        token: UUID = UUID(),
        diagramId: UUID,
        pageId: String? = nil,
        cellId: String? = nil,
        noteId: UUID? = nil
    ) {
        self.token = token
        self.diagramId = diagramId
        self.pageId = pageId
        self.cellId = cellId
        self.noteId = noteId
    }
}

// MARK: - Bidirectional HTML Label <-> Note Plain Title Sanitizer

public enum DrawioLabelSanitizer {
    private static let specFooter = try? NSRegularExpression(pattern: #"(?is)<div[^>]*\bdata-aexus-spec\s*=\s*["']1["'][^>]*>.*?</div>"#)
    private static let latexFooter = try? NSRegularExpression(pattern: #"(?is)<hr\b[^>]*>\s*\$\$.*$"#)
    private static let blockBreak = try? NSRegularExpression(pattern: #"(?i)<\s*(br\s*/?|hr\b[^>]*/?|/div|/p|/li|/tr|/h[1-6])\s*>"#)
    private static let anyTag = try? NSRegularExpression(pattern: #"<[^>]+>"#)
    private static let formattingTag = try? NSRegularExpression(pattern: #"(?is)</?(?:br|hr|div|span|b|strong|i|em|u|s|strike|sub|sup|p|font|ul|ol|li|table|thead|tbody|tr|td|th|h[1-6]|pre|code|blockquote|a|img|small|big|center)\b[^>]*>"#)
    private static let numericEntity = try? NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]+);"#)

    /// A note title excludes the projected spec card or LaTeX footer.
    public static func primaryNoteTitle(from rawLabel: String) -> String {
        normalize(rawLabel, primaryOnly: true, tags: anyTag)
    }

    public static func plainTitle(from rawLabel: String) -> String {
        normalize(rawLabel, primaryOnly: false, tags: anyTag)
    }

    /// Canvas labels may contain literal angle-bracket text. Remove only known formatting tags.
    static func canvasLabel(from rawLabel: String, primaryOnly: Bool) -> String {
        normalize(rawLabel, primaryOnly: primaryOnly, tags: formattingTag)
    }

    private static func normalize(_ rawLabel: String, primaryOnly: Bool, tags: NSRegularExpression?) -> String {
        guard !rawLabel.isEmpty else { return "" }
        var text = rawLabel
        if text.utf8.contains(0x3C) {
            func replace(_ regex: NSRegularExpression?, with replacement: String) {
                guard let regex else { return }
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
            }
            if primaryOnly {
                replace(specFooter, with: "")
                replace(latexFooter, with: "")
            }
            replace(blockBreak, with: " ")
            replace(tags, with: "")
        }

        return decodeHTMLEntities(text)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var s = input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#160;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
        // Decode numeric entities &#NNN; and &#xHHH;
        if let numRegex = numericEntity {
            let matches = numRegex.matches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s)).reversed()
            for match in matches {
                guard let codeRange = Range(match.range(at: 1), in: s),
                      let fullRange = Range(match.range(at: 0), in: s) else { continue }
                let token = String(s[codeRange])
                let codePoint: UInt32?
                if token.lowercased().hasPrefix("x") {
                    codePoint = UInt32(token.dropFirst(), radix: 16)
                } else {
                    codePoint = UInt32(token, radix: 10)
                }
                if let cp = codePoint, let scalar = UnicodeScalar(cp) {
                    s.replaceSubrange(fullRange, with: String(Character(scalar)))
                }
            }
        }
        s = s.replacingOccurrences(of: "&amp;", with: "&")
        return s
    }

    public static func escapeXMLAttribute(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    public static func escapeHTMLText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

// MARK: - Multi-Page Summary, Studio Chrome Preferences & Customizable Shortcuts

/// Lightweight page descriptor emitted by the Draw.io bridge (`pages` array) for native multi-page switching & CRUD.
public struct DrawioPageSummary: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let index: Int

    public init(id: String, name: String, index: Int) {
        self.id = id
        self.name = name
        self.index = index
    }
}

/// Embedded Draw.io web editor chrome density harmonized with Aexus Light Paper and Dark Aqua themes.
public enum DrawioEditorChromeStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case compactClean
    case minimalFloating
    case classicFull

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .compactClean:
            return "Compact Clean"
        case .minimalFloating:
            return "Minimal Floating"
        case .classicFull:
            return "Classic Full"
        }
    }

    public var subtitle: String {
        switch self {
        case .compactClean:
            return "Slim menu & toolbar harmonized with Aexus Paper & Dark Aqua (hides duplicate title header)"
        case .minimalFloating:
            return "Distraction-free infinite canvas with floating shape & format palettes"
        case .classicFull:
            return "Traditional full Draw.io desktop chrome with complete menu & toolbar rows"
        }
    }
}

/// Default raster PNG export resolution scale for 1-click offline diagram export.
public enum DrawioExportScale: Int, Codable, CaseIterable, Identifiable, Sendable {
    case standard1x = 1
    case retina2x = 2
    case print3x = 3

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .standard1x:
            return "1x Standard (72 DPI)"
        case .retina2x:
            return "2x Retina (144 DPI)"
        case .print3x:
            return "3x Publication (216 DPI)"
        }
    }
}

/// Preferred UI language for the embedded Draw.io web editor.
public enum DrawioCanvasLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case zh
    case en

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system:
            return "Follow System"
        case .zh:
            return "简体中文 (zh)"
        case .en:
            return "English (en)"
        }
    }

    public var resolvedCode: String {
        switch self {
        case .zh:
            return "zh"
        case .en:
            return "en"
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh"
            return preferred.hasPrefix("zh") ? "zh" : "en"
        }
    }
}

/// Modifier bitmask for user-configurable Draw.io Studio keyboard shortcuts.
public struct DrawioKeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let command = DrawioKeyModifiers(rawValue: 1 << 0)
    public static let shift   = DrawioKeyModifiers(rawValue: 1 << 1)
    public static let option  = DrawioKeyModifiers(rawValue: 1 << 2)
    public static let control = DrawioKeyModifiers(rawValue: 1 << 3)

    /// Standard macOS modifier glyph order (`⌃⌥⇧⌘`).
    public var displaySymbols: String {
        var result = ""
        if contains(.control) { result.append("⌃") }
        if contains(.option)  { result.append("⌥") }
        if contains(.shift)   { result.append("⇧") }
        if contains(.command) { result.append("⌘") }
        return result
    }

    #if canImport(SwiftUI)
    public var swiftUIEventModifiers: EventModifiers {
        var mods: EventModifiers = []
        if contains(.command) { mods.insert(.command) }
        if contains(.shift)   { mods.insert(.shift) }
        if contains(.option)  { mods.insert(.option) }
        if contains(.control) { mods.insert(.control) }
        return mods
    }
    #endif

    #if canImport(AppKit)
    public init(nsEventModifierFlags flags: NSEvent.ModifierFlags) {
        let relevant = flags.intersection([.command, .shift, .option, .control])
        var raw = 0
        if relevant.contains(.command) { raw |= Self.command.rawValue }
        if relevant.contains(.shift)   { raw |= Self.shift.rawValue }
        if relevant.contains(.option)  { raw |= Self.option.rawValue }
        if relevant.contains(.control) { raw |= Self.control.rawValue }
        self.rawValue = raw
    }

    public var nsEventModifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.command) { flags.insert(.command) }
        if contains(.shift)   { flags.insert(.shift) }
        if contains(.option)  { flags.insert(.option) }
        if contains(.control) { flags.insert(.control) }
        return flags
    }
    #endif
}

/// Canonical keyboard shortcut binding for a `DrawioShortcutAction`, with CJK Pinyin IME fullwidth normalization
/// and hardware US-ANSI `keyCode` fallback.
public struct DrawioKeyBinding: Codable, Hashable, Sendable {
    public var key: String
    public var modifiers: DrawioKeyModifiers

    public init(key: String, modifiers: DrawioKeyModifiers) {
        self.key = Self.normalizedBaseKey(key)
        self.modifiers = modifiers
    }

    /// Constructs a normalized `DrawioKeyBinding` from a hardware `keyCode`, optional base character string, and modifiers.
    /// Returns `nil` for bare modifier presses or non-bindable keys.
    public init?(
        keyCode: UInt16,
        baseCharacters: String?,
        modifiers: DrawioKeyModifiers
    ) {
        guard let resolved = Self.resolveEventKey(
            unmodifiedCharacters: baseCharacters,
            ignoringModifiers: nil,
            keyCode: keyCode,
            modifiers: modifiers
        ), !resolved.isEmpty else {
            return nil
        }
        self.key = resolved
        self.modifiers = modifiers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKey = try container.decode(String.self, forKey: .key)
        let mods = try container.decode(DrawioKeyModifiers.self, forKey: .modifiers)
        self.key = Self.normalizedBaseKey(rawKey)
        self.modifiers = mods
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case modifiers
    }

    /// Normalizes key tokens, converting CJK Pinyin fullwidth punctuation (`，`→`,`, `、`→`/`, `。`→`.`, etc.),
    /// fullwidth ASCII (`0xFF01...0xFF5E`), and special key glyphs into canonical lowercase tokens.
    public static func normalizedBaseKey(_ raw: String) -> String {
        if raw == " " || raw == "\u{3000}" { return "space" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // Convert fullwidth ASCII characters (e.g. Ａ-Ｚ, ０-９, ，, ．, ／, ＋, ＝) when single scalar in FF01...FF5E
        if trimmed.unicodeScalars.count == 1,
           let scalar = trimmed.unicodeScalars.first,
           scalar.value >= 0xFF01 && scalar.value <= 0xFF5E,
           let asciiScalar = UnicodeScalar(scalar.value - 0xFEE0) {
            return String(Character(asciiScalar)).lowercased()
        }

        let lower = trimmed.lowercased()
        switch lower {
        case "\r", "\n", "\u{03}", "enter", "↩", "⏎":
            return "return"
        case "\u{7f}", "\u{08}", "backspace", "⌫":
            return "delete"
        case "\u{f728}", "⌦", "forwarddelete":
            return "forwarddelete"
        case "\u{1b}", "esc", "⎋":
            return "escape"
        case "\t", "⇥":
            return "tab"
        case "\u{f700}", "uparrow", "↑":
            return "up"
        case "\u{f701}", "downarrow", "↓":
            return "down"
        case "\u{f702}", "leftarrow", "←":
            return "left"
        case "\u{f703}", "rightarrow", "→":
            return "right"
        case "␣":
            return "space"
        case "，":
            return ","
        case "、":
            return "/"
        case "。":
            return "."
        case "；":
            return ";"
        case "：":
            return ":"
        case "‘", "’":
            return "'"
        case "“", "”":
            return "\""
        case "【", "「", "『":
            return "["
        case "】", "」", "』":
            return "]"
        case "（":
            return "("
        case "）":
            return ")"
        case "《":
            return "<"
        case "》":
            return ">"
        case "？":
            return "?"
        case "！":
            return "!"
        case "·", "｀":
            return "`"
        case "—", "－":
            return "-"
        default:
            return lower
        }
    }

    /// Alias matching `ReminderKeyBinding.normalizeKeyToken(_:)` for uniform callers.
    public static func normalizeKeyToken(_ raw: String) -> String {
        normalizedBaseKey(raw)
    }

    /// Hardware US-ANSI `keyCode` fallback used when CJK IME, Option dead-keys, Control, or Shift alters character strings.
    public static func ansiKeyToken(forKeyCode keyCode: UInt16) -> String? {
        switch keyCode {
        case 0: return "a"
        case 1: return "s"
        case 2: return "d"
        case 3: return "f"
        case 4: return "h"
        case 5: return "g"
        case 6: return "z"
        case 7: return "x"
        case 8: return "c"
        case 9: return "v"
        case 11: return "b"
        case 12: return "q"
        case 13: return "w"
        case 14: return "e"
        case 15: return "r"
        case 16: return "y"
        case 17: return "t"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "o"
        case 32: return "u"
        case 33: return "["
        case 34: return "i"
        case 35: return "p"
        case 37: return "l"
        case 38: return "j"
        case 39: return "'"
        case 40: return "k"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "n"
        case 46: return "m"
        case 47: return "."
        case 50: return "`"
        default: return nil
        }
    }

    private static func unshiftedPunctuationToken(_ token: String) -> String? {
        switch token {
        case "<": return ","
        case ">": return "."
        case "?": return "/"
        case ":": return ";"
        case "\"": return "'"
        case "{": return "["
        case "}": return "]"
        case "|": return "\\"
        case "~": return "`"
        case "!": return "1"
        case "@": return "2"
        case "#": return "3"
        case "$": return "4"
        case "%": return "5"
        case "^": return "6"
        case "&": return "7"
        case "*": return "8"
        case "(": return "9"
        case ")": return "0"
        case "_": return "-"
        case "+": return "="
        default: return nil
        }
    }

    public var displayString: String {
        let keyLabel: String
        switch key {
        case "return": keyLabel = "↩"
        case "delete": keyLabel = "⌫"
        case "forwarddelete": keyLabel = "⌦"
        case "escape": keyLabel = "⎋"
        case "space": keyLabel = "Space"
        case "tab": keyLabel = "⇥"
        case "up": keyLabel = "↑"
        case "down": keyLabel = "↓"
        case "left": keyLabel = "←"
        case "right": keyLabel = "→"
        default: keyLabel = key.uppercased()
        }
        return "\(modifiers.displaySymbols)\(keyLabel)"
    }

    /// Resolves a canonical key token from event characters and hardware `keyCode`, handling Shift-modified symbols and CJK IME punctuation.
    public static func resolveEventKey(
        unmodifiedCharacters: String?,
        ignoringModifiers: String?,
        keyCode: UInt16,
        modifiers: DrawioKeyModifiers
    ) -> String? {
        switch keyCode {
        case 54, 55, 56, 57, 58, 59, 60, 61, 62, 63:
            return nil
        case 36, 76:
            return "return"
        case 51:
            return "delete"
        case 117:
            return "forwarddelete"
        case 53:
            return "escape"
        case 49:
            return "space"
        case 48:
            return "tab"
        case 126:
            return "up"
        case 125:
            return "down"
        case 123:
            return "left"
        case 124:
            return "right"
        default:
            break
        }

        let baseApplied = unmodifiedCharacters.map(Self.normalizedBaseKey)
        let ignoringMods = ignoringModifiers.map(Self.normalizedBaseKey)
        let ansiFallback = Self.ansiKeyToken(forKeyCode: keyCode)

        func isUsableSinglePrintableASCII(_ s: String?) -> Bool {
            guard let s, s.count == 1, let scalar = s.unicodeScalars.first else { return false }
            return scalar.value >= 0x21 && scalar.value <= 0x7E
        }

        var candidate: String?
        if isUsableSinglePrintableASCII(baseApplied) {
            candidate = baseApplied
        } else if isUsableSinglePrintableASCII(ignoringMods) {
            candidate = ignoringMods
        } else if let ansiFallback {
            candidate = ansiFallback
        } else if let baseApplied, !baseApplied.isEmpty,
                  baseApplied.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value != 0x7F }) {
            candidate = baseApplied
        } else if let ignoringMods, !ignoringMods.isEmpty,
                  ignoringMods.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value != 0x7F }) {
            candidate = ignoringMods
        }

        if modifiers.contains(.shift),
           let current = candidate,
           let unshifted = Self.unshiftedPunctuationToken(current),
           ansiFallback == nil || ansiFallback == unshifted {
            candidate = unshifted
        }

        guard let finalKey = candidate, !finalKey.isEmpty else {
            return nil
        }
        return finalKey
    }

    #if canImport(AppKit)
    /// Constructs a normalized `DrawioKeyBinding` from an `NSEvent` keyDown/keyUp event (returns `nil` for bare modifier presses).
    public init?(event: NSEvent) {
        guard event.type == .keyDown || event.type == .keyUp else {
            return nil
        }
        let mods = DrawioKeyModifiers(nsEventModifierFlags: event.modifierFlags)
        let unmodified = event.characters(byApplyingModifiers: [])
        guard let resolvedKey = Self.resolveEventKey(
            unmodifiedCharacters: unmodified,
            ignoringModifiers: event.charactersIgnoringModifiers,
            keyCode: event.keyCode,
            modifiers: mods
        ), !resolvedKey.isEmpty else {
            return nil
        }
        self.key = resolvedKey
        self.modifiers = mods
    }

    public func matches(_ event: NSEvent) -> Bool {
        guard let candidate = DrawioKeyBinding(event: event) else { return false }
        return candidate == self
    }
    #endif

    public var isReservedByApp: Bool {
        Self.reservedAppBindings.contains(self)
    }

    /// Global macOS system, Aexus Notes menu, and core Draw.io canvas editing shortcuts that cannot be overridden.
    public static let reservedAppBindings: Set<DrawioKeyBinding> = [
        // Standard App / Window / macOS System
        DrawioKeyBinding(key: "q", modifiers: [.command]),
        DrawioKeyBinding(key: "w", modifiers: [.command]),
        DrawioKeyBinding(key: "w", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "m", modifiers: [.command]),
        DrawioKeyBinding(key: "m", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "h", modifiers: [.command]),
        DrawioKeyBinding(key: "h", modifiers: [.option, .command]),
        DrawioKeyBinding(key: ",", modifiers: [.command]),
        // File Menu
        DrawioKeyBinding(key: "o", modifiers: [.command]),
        DrawioKeyBinding(key: "n", modifiers: [.command]),
        DrawioKeyBinding(key: "n", modifiers: [.control, .option, .command]),
        DrawioKeyBinding(key: "n", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "delete", modifiers: [.command]),
        DrawioKeyBinding(key: "forwarddelete", modifiers: [.command]),
        DrawioKeyBinding(key: "l", modifiers: [.command]),
        DrawioKeyBinding(key: "p", modifiers: [.command]),
        // Edit / Undo / Clipboard / Find
        DrawioKeyBinding(key: "z", modifiers: [.command]),
        DrawioKeyBinding(key: "z", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "y", modifiers: [.command]),
        DrawioKeyBinding(key: "c", modifiers: [.command]),
        DrawioKeyBinding(key: "v", modifiers: [.command]),
        DrawioKeyBinding(key: "v", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "x", modifiers: [.command]),
        DrawioKeyBinding(key: "a", modifiers: [.command]),
        DrawioKeyBinding(key: "f", modifiers: [.command]),
        DrawioKeyBinding(key: "f", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "f", modifiers: [.shift, .command]),
        // Format Menu & Core Canvas Shortcuts
        DrawioKeyBinding(key: "t", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "h", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "j", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "b", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "m", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "'", modifiers: [.command]),
        DrawioKeyBinding(key: "l", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "b", modifiers: [.command]),
        DrawioKeyBinding(key: "i", modifiers: [.command]),
        DrawioKeyBinding(key: "u", modifiers: [.command]),
        DrawioKeyBinding(key: "k", modifiers: [.command]),
        DrawioKeyBinding(key: "d", modifiers: [.command]),
        DrawioKeyBinding(key: "g", modifiers: [.command]),
        DrawioKeyBinding(key: "g", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "u", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "e", modifiers: [.command]),
        DrawioKeyBinding(key: "t", modifiers: [.option, .command]),
        // View Menu, Zoom & Sidebar Tabs
        DrawioKeyBinding(key: "1", modifiers: [.command]),
        DrawioKeyBinding(key: "2", modifiers: [.command]),
        DrawioKeyBinding(key: "3", modifiers: [.command]),
        DrawioKeyBinding(key: "4", modifiers: [.command]),
        DrawioKeyBinding(key: "5", modifiers: [.command]),
        DrawioKeyBinding(key: "5", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "=", modifiers: [.command]),
        DrawioKeyBinding(key: "+", modifiers: [.command]),
        DrawioKeyBinding(key: "=", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "-", modifiers: [.command]),
        DrawioKeyBinding(key: "-", modifiers: [.shift, .command]),
        DrawioKeyBinding(key: "0", modifiers: [.command]),
        DrawioKeyBinding(key: "left", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "right", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "s", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "i", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "d", modifiers: [.option, .command]),
        DrawioKeyBinding(key: "1", modifiers: [.control]),
        DrawioKeyBinding(key: "2", modifiers: [.control]),
        DrawioKeyBinding(key: "3", modifiers: [.control]),
        DrawioKeyBinding(key: "4", modifiers: [.control]),
        DrawioKeyBinding(key: "5", modifiers: [.control]),
        DrawioKeyBinding(key: "6", modifiers: [.control]),
        DrawioKeyBinding(key: "7", modifiers: [.control])
    ]
}

/// User-customizable Draw.io Studio actions with conflict-free default bindings.
public enum DrawioShortcutAction: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case toggleSplitStudio
    case newDiagram
    case openTemplateGallery
    case toggleHeatmap
    case toggleWalkthrough
    case autoLayoutLR
    case synthesizeToNote
    case openPreferences

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .toggleSplitStudio:
            return "Toggle Split Note Pane"
        case .newDiagram:
            return "New Blank Diagram"
        case .openTemplateGallery:
            return "Open Template Gallery"
        case .toggleHeatmap:
            return "Toggle Task Status Heatmap"
        case .toggleWalkthrough:
            return "Start / Stop Walkthrough"
        case .autoLayoutLR:
            return "Auto-Layout Left → Right"
        case .synthesizeToNote:
            return "Synthesize Diagram to Note"
        case .openPreferences:
            return "Studio Preferences & Shortcuts"
        }
    }

    public var subtitle: String {
        switch self {
        case .toggleSplitStudio:
            return "Show or hide the side-by-side linked Note editor"
        case .newDiagram:
            return "Create a new Draw.io diagram board in the active folder"
        case .openTemplateGallery:
            return "Browse built-in scientific, multi-agent, and architecture templates"
        case .toggleHeatmap:
            return "Highlight bound shapes with live checklist completion & task progress"
        case .toggleWalkthrough:
            return "Step through connected nodes in topological flow order"
        case .autoLayoutLR:
            return "Arrange diagram vertices cleanly from left to right"
        case .synthesizeToNote:
            return "Compile the active diagram into a structured Architecture Synthesis note"
        case .openPreferences:
            return "Configure canvas chrome, grid, fusion defaults, export scale, and shortcuts"
        }
    }

    public var icon: String {
        switch self {
        case .toggleSplitStudio:
            return "rectangle.split.2x1"
        case .newDiagram:
            return "plus.rectangle.on.rectangle"
        case .openTemplateGallery:
            return "sparkles.rectangle.stack"
        case .toggleHeatmap:
            return "flame"
        case .toggleWalkthrough:
            return "play.rectangle"
        case .autoLayoutLR:
            return "arrow.right.square"
        case .synthesizeToNote:
            return "doc.richtext"
        case .openPreferences:
            return "gearshape"
        }
    }

    /// Default studio shortcut guaranteed never to collide with macOS `⌥⌘H` ("Hide Others") or `reservedAppBindings`.
    public var defaultBinding: DrawioKeyBinding {
        switch self {
        case .toggleSplitStudio:
            return DrawioKeyBinding(key: "e", modifiers: [.option, .command])
        case .newDiagram:
            return DrawioKeyBinding(key: "n", modifiers: [.option, .command])
        case .openTemplateGallery:
            return DrawioKeyBinding(key: "g", modifiers: [.option, .command])
        case .toggleHeatmap:
            return DrawioKeyBinding(key: "h", modifiers: [.control, .option])
        case .toggleWalkthrough:
            return DrawioKeyBinding(key: "w", modifiers: [.control, .option])
        case .autoLayoutLR:
            return DrawioKeyBinding(key: "l", modifiers: [.control, .option])
        case .synthesizeToNote:
            return DrawioKeyBinding(key: "m", modifiers: [.control, .option])
        case .openPreferences:
            return DrawioKeyBinding(key: ",", modifiers: [.option, .command])
        }
    }
}

/// Persisted Draw.io Studio preferences stored in SQLite `metadata` (`drawio.studio_preferences.v1`).
public struct DrawioStudioPreferences: Codable, Hashable, Sendable {
    public var chromeStyle: DrawioEditorChromeStyle
    public var showGrid: Bool
    public var gridSize: Int
    public var canvasLanguage: DrawioCanvasLanguage
    public var defaultAutoBindNewNodes: Bool
    public var defaultSyncEdgesToNoteLinks: Bool
    public var defaultFlowDirection: DrawioFlowDirection
    public var exportScale: DrawioExportScale
    public var transparentExportBackground: Bool
    public var shortcuts: [DrawioShortcutAction: DrawioKeyBinding]

    public static let defaultShortcuts: [DrawioShortcutAction: DrawioKeyBinding] = {
        var map: [DrawioShortcutAction: DrawioKeyBinding] = [:]
        for action in DrawioShortcutAction.allCases {
            map[action] = action.defaultBinding
        }
        return map
    }()

    private enum CodingKeys: String, CodingKey {
        case chromeStyle
        case showGrid
        case gridSize
        case canvasLanguage
        case defaultAutoBindNewNodes
        case defaultSyncEdgesToNoteLinks
        case defaultFlowDirection
        case exportScale
        case transparentExportBackground
        case shortcuts
    }

    public init(
        chromeStyle: DrawioEditorChromeStyle = .compactClean,
        showGrid: Bool = true,
        gridSize: Int = 10,
        canvasLanguage: DrawioCanvasLanguage = .zh,
        defaultAutoBindNewNodes: Bool = true,
        defaultSyncEdgesToNoteLinks: Bool = true,
        defaultFlowDirection: DrawioFlowDirection = .leftToRight,
        exportScale: DrawioExportScale = .retina2x,
        transparentExportBackground: Bool = false,
        shortcuts: [DrawioShortcutAction: DrawioKeyBinding] = DrawioStudioPreferences.defaultShortcuts
    ) {
        self.chromeStyle = chromeStyle
        self.showGrid = showGrid
        self.gridSize = max(2, min(100, gridSize))
        self.canvasLanguage = canvasLanguage
        self.defaultAutoBindNewNodes = defaultAutoBindNewNodes
        self.defaultSyncEdgesToNoteLinks = defaultSyncEdgesToNoteLinks
        self.defaultFlowDirection = defaultFlowDirection
        self.exportScale = exportScale
        self.transparentExportBackground = transparentExportBackground
        self.shortcuts = Self.sanitizeShortcuts(shortcuts)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.chromeStyle = (try? container.decodeIfPresent(DrawioEditorChromeStyle.self, forKey: .chromeStyle)) ?? .compactClean
        self.showGrid = (try? container.decodeIfPresent(Bool.self, forKey: .showGrid)) ?? true
        let decodedGridSize = (try? container.decodeIfPresent(Int.self, forKey: .gridSize)) ?? 10
        self.gridSize = max(2, min(100, decodedGridSize))
        self.canvasLanguage = (try? container.decodeIfPresent(DrawioCanvasLanguage.self, forKey: .canvasLanguage)) ?? .zh
        self.defaultAutoBindNewNodes = (try? container.decodeIfPresent(Bool.self, forKey: .defaultAutoBindNewNodes)) ?? true
        self.defaultSyncEdgesToNoteLinks = (try? container.decodeIfPresent(Bool.self, forKey: .defaultSyncEdgesToNoteLinks)) ?? true
        self.defaultFlowDirection = (try? container.decodeIfPresent(DrawioFlowDirection.self, forKey: .defaultFlowDirection)) ?? .leftToRight
        self.exportScale = (try? container.decodeIfPresent(DrawioExportScale.self, forKey: .exportScale)) ?? .retina2x
        self.transparentExportBackground = (try? container.decodeIfPresent(Bool.self, forKey: .transparentExportBackground)) ?? false

        if container.contains(.shortcuts) {
            if let stringMap = try? container.decode([String: DrawioKeyBinding].self, forKey: .shortcuts) {
                var parsed: [DrawioShortcutAction: DrawioKeyBinding] = [:]
                for (rawAction, binding) in stringMap {
                    if let action = DrawioShortcutAction(rawValue: rawAction) {
                        parsed[action] = binding
                    }
                }
                self.shortcuts = Self.sanitizeShortcuts(parsed)
            } else if let directMap = try? container.decode([DrawioShortcutAction: DrawioKeyBinding].self, forKey: .shortcuts) {
                self.shortcuts = Self.sanitizeShortcuts(directMap)
            } else {
                self.shortcuts = Self.defaultShortcuts
            }
        } else {
            self.shortcuts = Self.defaultShortcuts
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(chromeStyle, forKey: .chromeStyle)
        try container.encode(showGrid, forKey: .showGrid)
        try container.encode(gridSize, forKey: .gridSize)
        try container.encode(canvasLanguage, forKey: .canvasLanguage)
        try container.encode(defaultAutoBindNewNodes, forKey: .defaultAutoBindNewNodes)
        try container.encode(defaultSyncEdgesToNoteLinks, forKey: .defaultSyncEdgesToNoteLinks)
        try container.encode(defaultFlowDirection, forKey: .defaultFlowDirection)
        try container.encode(exportScale, forKey: .exportScale)
        try container.encode(transparentExportBackground, forKey: .transparentExportBackground)

        var stringKeyed: [String: DrawioKeyBinding] = [:]
        stringKeyed.reserveCapacity(shortcuts.count)
        for (action, binding) in shortcuts {
            stringKeyed[action.rawValue] = binding
        }
        try container.encode(stringKeyed, forKey: .shortcuts)
    }

    private static func sanitizeShortcuts(
        _ raw: [DrawioShortcutAction: DrawioKeyBinding]
    ) -> [DrawioShortcutAction: DrawioKeyBinding] {
        var sanitized: [DrawioShortcutAction: DrawioKeyBinding] = [:]
        sanitized.reserveCapacity(raw.count)
        for (action, binding) in raw {
            if DrawioKeyBinding.reservedAppBindings.contains(binding) {
                sanitized[action] = action.defaultBinding
            } else {
                sanitized[action] = binding
            }
        }
        return sanitized
    }

    /// Returns the configured binding for `action`, falling back to `action.defaultBinding` if unset/cleared.
    public func binding(for action: DrawioShortcutAction) -> DrawioKeyBinding {
        shortcuts[action] ?? action.defaultBinding
    }

    /// Returns the explicitly active binding in `shortcuts` (`nil` if explicitly cleared by the user).
    public func activeBinding(for action: DrawioShortcutAction) -> DrawioKeyBinding? {
        shortcuts[action]
    }

    /// Finds the active `DrawioShortcutAction` bound to `binding`, if any.
    public func action(for binding: DrawioKeyBinding) -> DrawioShortcutAction? {
        DrawioShortcutAction.allCases.first { activeBinding(for: $0) == binding }
    }
}
