import Foundation
#if canImport(AppKit)
import AppKit
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Draw.io Native Diagram & Node-Note Organic Fusion Models

public struct DrawioFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var parentId: UUID?
    public var sortOrder: Int
    public var createdAt, updatedAt: Date

    public init(id: UUID = UUID(), name: String, parentId: UUID? = nil, sortOrder: Int = 0, createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id; self.name = name; self.parentId = parentId
        self.sortOrder = sortOrder; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

public struct DrawioDiagram: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var folderId, padFolderId: UUID?
    public var title, xmlContent, icon, accentHex: String
    public var svgPreview: String?
    public var isPinned, autoBindNewNodes, syncEdgesToNoteLinks: Bool
    public var nodeCount, edgeCount, pageCount, sortOrder: Int
    public var createdAt, updatedAt: Date

    public init(
        id: UUID = UUID(), folderId: UUID? = nil, padFolderId: UUID? = nil,
        title: String = "Untitled Diagram", xmlContent: String = DrawioDiagram.blankXML(title: "Page-1"),
        svgPreview: String? = nil, icon: String = "square.on.circle", accentHex: String = "#F08705",
        isPinned: Bool = false, autoBindNewNodes: Bool = true, syncEdgesToNoteLinks: Bool = true,
        nodeCount: Int = 0, edgeCount: Int = 0, pageCount: Int = 1, sortOrder: Int = 0,
        createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.id = id; self.folderId = folderId; self.padFolderId = padFolderId
        self.title = title; self.xmlContent = xmlContent; self.svgPreview = svgPreview
        self.icon = icon; self.accentHex = accentHex; self.isPinned = isPinned
        self.autoBindNewNodes = autoBindNewNodes; self.syncEdgesToNoteLinks = syncEdgesToNoteLinks
        self.nodeCount = nodeCount; self.edgeCount = edgeCount; self.pageCount = max(1, pageCount)
        self.sortOrder = sortOrder; self.createdAt = createdAt; self.updatedAt = updatedAt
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

public struct DrawioNodeBinding: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(diagramId.uuidString):\(pageId):\(cellId)" }
    public var diagramId, noteId: UUID
    public var pageId, pageName, cellId, cellLabel: String
    public var updatedAt: Date

    public init(diagramId: UUID, pageId: String, pageName: String = "Page-1", cellId: String, cellLabel: String = "", noteId: UUID, updatedAt: Date = Date()) {
        self.diagramId = diagramId; self.pageId = pageId; self.pageName = pageName
        self.cellId = cellId; self.cellLabel = cellLabel; self.noteId = noteId; self.updatedAt = updatedAt
    }
}

public struct DrawioDetachedNote: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var diagramId: UUID
    public var title: String
    public var document: NoteDocument
    public var createdAt, updatedAt: Date

    public init(id: UUID = UUID(), diagramId: UUID, title: String, document: NoteDocument = NoteDocument.fromPlainText(""), createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id; self.diagramId = diagramId; self.title = title
        self.document = document; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

public struct DrawioNoteBacklink: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(diagramId.uuidString):\(pageId):\(cellId)" }
    public let diagramId, noteId: UUID
    public let diagramTitle, diagramIcon, diagramAccentHex, pageId, pageName, cellId, cellLabel: String
    public let svgPreview: String?
    public let updatedAt: Date

    public init(
        diagramId: UUID, diagramTitle: String, diagramIcon: String, diagramAccentHex: String,
        svgPreview: String?, pageId: String, pageName: String, cellId: String, cellLabel: String,
        noteId: UUID, updatedAt: Date
    ) {
        self.diagramId = diagramId; self.diagramTitle = diagramTitle; self.diagramIcon = diagramIcon
        self.diagramAccentHex = diagramAccentHex; self.svgPreview = svgPreview
        self.pageId = pageId; self.pageName = pageName; self.cellId = cellId
        self.cellLabel = cellLabel; self.noteId = noteId; self.updatedAt = updatedAt
    }
}

public struct DrawioDirectedNoteEdge: Codable, Equatable, Hashable, Sendable {
    public let sourceNoteId, targetNoteId: UUID
    public let label: String

    public init(sourceNoteId: UUID, targetNoteId: UUID, label: String = "") {
        self.sourceNoteId = sourceNoteId; self.targetNoteId = targetNoteId; self.label = label
    }
}

public struct DrawioNotePair: Codable, Equatable, Hashable, Sendable {
    public let sourceNoteId, targetNoteId: UUID

    public init(sourceNoteId: UUID, targetNoteId: UUID) {
        self.sourceNoteId = sourceNoteId; self.targetNoteId = targetNoteId
    }

    public init(_ edge: DrawioDirectedNoteEdge) {
        self.sourceNoteId = edge.sourceNoteId; self.targetNoteId = edge.targetNoteId
    }
}

public struct DrawioNoteOverlayMetadata: Codable, Equatable, Hashable, Sendable {
    public let noteId: UUID
    public let title, snippet, folderName, folderColorHex: String
    public let tags: [String]
    public let wordCount, checklistDone, checklistTotal: Int
    public let hasMath, hasTables, hasAttachments, isPinned, isLocked, isRedacted, isDeleted: Bool

    public init(
        noteId: UUID, title: String, snippet: String, folderName: String, folderColorHex: String,
        tags: [String], wordCount: Int, checklistDone: Int, checklistTotal: Int,
        hasMath: Bool, hasTables: Bool, hasAttachments: Bool, isPinned: Bool, isLocked: Bool,
        isRedacted: Bool = false, isDeleted: Bool
    ) {
        self.noteId = noteId; self.title = title; self.snippet = snippet
        self.folderName = folderName; self.folderColorHex = folderColorHex; self.tags = tags
        self.wordCount = wordCount; self.checklistDone = checklistDone; self.checklistTotal = checklistTotal
        self.hasMath = hasMath; self.hasTables = hasTables; self.hasAttachments = hasAttachments
        self.isPinned = isPinned; self.isLocked = isLocked; self.isRedacted = isRedacted; self.isDeleted = isDeleted
    }
}

public struct DrawioSpotlightTarget: Equatable, Sendable {
    public let token, diagramId: UUID
    public let pageId, cellId: String?
    public let noteId: UUID?

    public init(token: UUID = UUID(), diagramId: UUID, pageId: String? = nil, cellId: String? = nil, noteId: UUID? = nil) {
        self.token = token; self.diagramId = diagramId; self.pageId = pageId; self.cellId = cellId; self.noteId = noteId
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

    public static func primaryNoteTitle(from rawLabel: String) -> String { normalize(rawLabel, primaryOnly: true, tags: anyTag) }
    public static func plainTitle(from rawLabel: String) -> String { normalize(rawLabel, primaryOnly: false, tags: anyTag) }
    static func canvasLabel(from rawLabel: String, primaryOnly: Bool) -> String { normalize(rawLabel, primaryOnly: primaryOnly, tags: formattingTag) }

    private static func normalize(_ rawLabel: String, primaryOnly: Bool, tags: NSRegularExpression?) -> String {
        guard !rawLabel.isEmpty else { return "" }
        var text = rawLabel
        if text.utf8.contains(0x3C) {
            func replace(_ regex: NSRegularExpression?, with replacement: String) {
                guard let regex else { return }
                text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: replacement)
            }
            if primaryOnly { replace(specFooter, with: ""); replace(latexFooter, with: "") }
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
        var s = [("&nbsp;", " "), ("&#160;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'")]
            .reduce(input) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        if let numRegex = numericEntity {
            for match in numRegex.matches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s)).reversed() {
                guard let codeRange = Range(match.range(at: 1), in: s), let fullRange = Range(match.range(at: 0), in: s) else { continue }
                let token = String(s[codeRange])
                let cp = token.lowercased().hasPrefix("x") ? UInt32(token.dropFirst(), radix: 16) : UInt32(token, radix: 10)
                if let cp, let scalar = UnicodeScalar(cp) { s.replaceSubrange(fullRange, with: String(Character(scalar))) }
            }
        }
        return s.replacingOccurrences(of: "&amp;", with: "&")
    }

    public static func escapeXMLAttribute(_ raw: String) -> String {
        escapeHTMLText(raw).replacingOccurrences(of: "\"", with: "&quot;")
    }

    public static func escapeHTMLText(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

// MARK: - Multi-Page Summary, Studio Chrome Preferences & Customizable Shortcuts

public struct DrawioPageSummary: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id, name: String
    public let index: Int

    public init(id: String, name: String, index: Int) {
        self.id = id; self.name = name; self.index = index
    }
}

public enum DrawioEditorChromeStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case compactClean, minimalFloating, classicFull

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .compactClean: return "Compact Clean"
        case .minimalFloating: return "Minimal Floating"
        case .classicFull: return "Classic Full"
        }
    }
    public var subtitle: String {
        switch self {
        case .compactClean: return "Slim menu & toolbar harmonized with Aexus Paper & Dark Aqua (hides duplicate title header)"
        case .minimalFloating: return "Distraction-free infinite canvas with floating shape & format palettes"
        case .classicFull: return "Traditional full Aexus Pad desktop chrome with complete menu & toolbar rows"
        }
    }
}

public enum DrawioExportScale: Int, Codable, CaseIterable, Identifiable, Sendable {
    case standard1x = 1, retina2x = 2, print3x = 3

    public var id: Int { rawValue }
    public var displayName: String {
        switch self {
        case .standard1x: return "1x Standard (72 DPI)"
        case .retina2x: return "2x Retina (144 DPI)"
        case .print3x: return "3x Publication (216 DPI)"
        }
    }
}

public enum DrawioCanvasLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, zh, en

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .system: return "Follow System"
        case .zh: return "简体中文 (zh)"
        case .en: return "English (en)"
        }
    }
    public var resolvedCode: String {
        switch self {
        case .zh: return "zh"
        case .en: return "en"
        case .system: return (Locale.preferredLanguages.first?.lowercased() ?? "zh").hasPrefix("zh") ? "zh" : "en"
        }
    }
}

public struct DrawioKeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = DrawioKeyModifiers(rawValue: 1 << 0)
    public static let shift   = DrawioKeyModifiers(rawValue: 1 << 1)
    public static let option  = DrawioKeyModifiers(rawValue: 1 << 2)
    public static let control = DrawioKeyModifiers(rawValue: 1 << 3)

    public var displaySymbols: String {
        [(Self.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .compactMap { contains($0.0) ? $0.1 : nil }.joined()
    }

    #if canImport(SwiftUI)
    public var swiftUIEventModifiers: EventModifiers {
        [(Self.command, EventModifiers.command), (.shift, .shift), (.option, .option), (.control, .control)]
            .reduce(into: EventModifiers()) { if contains($1.0) { $0.insert($1.1) } }
    }
    #endif

    #if canImport(AppKit)
    public init(nsEventModifierFlags flags: NSEvent.ModifierFlags) {
        let pairs: [(NSEvent.ModifierFlags, DrawioKeyModifiers)] = [(.command, .command), (.shift, .shift), (.option, .option), (.control, .control)]
        self.rawValue = pairs.reduce(0) { flags.contains($1.0) ? ($0 | $1.1.rawValue) : $0 }
    }

    public var nsEventModifierFlags: NSEvent.ModifierFlags {
        [(Self.command, NSEvent.ModifierFlags.command), (.shift, .shift), (.option, .option), (.control, .control)]
            .reduce(into: NSEvent.ModifierFlags()) { if contains($1.0) { $0.insert($1.1) } }
    }
    #endif
}

public struct DrawioKeyBinding: Codable, Hashable, Sendable {
    public var key: String
    public var modifiers: DrawioKeyModifiers

    public init(key: String, modifiers: DrawioKeyModifiers) {
        self.key = Self.normalizedBaseKey(key)
        self.modifiers = modifiers
    }

    public init?(keyCode: UInt16, baseCharacters: String?, modifiers: DrawioKeyModifiers) {
        guard let resolved = Self.resolveEventKey(
            unmodifiedCharacters: baseCharacters, ignoringModifiers: nil, keyCode: keyCode, modifiers: modifiers
        ), !resolved.isEmpty else { return nil }
        self.key = resolved; self.modifiers = modifiers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.key = Self.normalizedBaseKey(try c.decode(String.self, forKey: .key))
        self.modifiers = try c.decode(DrawioKeyModifiers.self, forKey: .modifiers)
    }

    private enum CodingKeys: String, CodingKey { case key, modifiers }

    private static let keyAliasMap: [String: String] = [
        "\r": "return", "\n": "return", "\u{03}": "return", "enter": "return", "↩": "return", "⏎": "return",
        "\u{7f}": "delete", "\u{08}": "delete", "backspace": "delete", "⌫": "delete",
        "\u{f728}": "forwarddelete", "⌦": "forwarddelete", "forwarddelete": "forwarddelete",
        "\u{1b}": "escape", "esc": "escape", "⎋": "escape", "\t": "tab", "⇥": "tab",
        "\u{f700}": "up", "uparrow": "up", "↑": "up", "\u{f701}": "down", "downarrow": "down", "↓": "down",
        "\u{f702}": "left", "leftarrow": "left", "←": "left", "\u{f703}": "right", "rightarrow": "right", "→": "right",
        "␣": "space", "，": ",", "、": "/", "。": ".", "；": ";", "：": ":",
        "‘": "'", "’": "'", "“": "\"", "”": "\"", "【": "[", "「": "[", "『": "[", "】": "]", "」": "]", "』": "]",
        "（": "(", "）": ")", "《": "<", "》": ">", "？": "?", "！": "!", "·": "`", "｀": "`", "—": "-", "－": "-"
    ]

    private static let ansiKeyMap: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x", 8: "c", 9: "v",
        11: "b", 12: "q", 13: "w", 14: "e", 15: "r", 16: "y", 17: "t", 18: "1", 19: "2", 20: "3",
        21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]",
        31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l", 38: "j", 39: "'", 40: "k", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "n", 46: "m", 47: ".", 50: "`"
    ]

    private static let unshiftedMap: [String: String] = [
        "<": ",", ">": ".", "?": "/", ":": ";", "\"": "'", "{": "[", "}": "]", "|": "\\", "~": "`",
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "="
    ]

    private static let keyDisplayMap: [String: String] = [
        "return": "↩", "delete": "⌫", "forwarddelete": "⌦", "escape": "⎋",
        "space": "Space", "tab": "⇥", "up": "↑", "down": "↓", "left": "←", "right": "→"
    ]

    private static let specialKeyCodes: [UInt16: String] = [
        36: "return", 76: "return", 51: "delete", 117: "forwarddelete", 53: "escape",
        49: "space", 48: "tab", 126: "up", 125: "down", 123: "left", 124: "right"
    ]

    public static func normalizedBaseKey(_ raw: String) -> String {
        if raw == " " || raw == "\u{3000}" { return "space" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.unicodeScalars.count == 1, let scalar = trimmed.unicodeScalars.first,
           (0xFF01...0xFF5E).contains(scalar.value), let ascii = UnicodeScalar(scalar.value - 0xFEE0) {
            return String(Character(ascii)).lowercased()
        }
        let lower = trimmed.lowercased()
        return keyAliasMap[lower] ?? lower
    }

    public static func normalizeKeyToken(_ raw: String) -> String { normalizedBaseKey(raw) }
    public static func ansiKeyToken(forKeyCode keyCode: UInt16) -> String? { ansiKeyMap[keyCode] }
    public var displayString: String { "\(modifiers.displaySymbols)\(Self.keyDisplayMap[key] ?? key.uppercased())" }

    public static func resolveEventKey(
        unmodifiedCharacters: String?, ignoringModifiers: String?, keyCode: UInt16, modifiers: DrawioKeyModifiers
    ) -> String? {
        if (54...63).contains(keyCode) { return nil }
        if let special = specialKeyCodes[keyCode] { return special }

        let baseApplied = unmodifiedCharacters.map(Self.normalizedBaseKey)
        let ignoringMods = ignoringModifiers.map(Self.normalizedBaseKey)
        let ansiFallback = Self.ansiKeyToken(forKeyCode: keyCode)

        func isPrintableASCII(_ s: String?) -> Bool {
            guard let s, s.count == 1, let v = s.unicodeScalars.first?.value else { return false }
            return (0x21...0x7E).contains(v)
        }
        func isNonControl(_ s: String?) -> Bool {
            guard let s, !s.isEmpty else { return false }
            return s.unicodeScalars.allSatisfy { $0.value >= 0x21 && $0.value != 0x7F }
        }

        var candidate: String? =
            isPrintableASCII(baseApplied) ? baseApplied :
            isPrintableASCII(ignoringMods) ? ignoringMods :
            ansiFallback ?? (isNonControl(baseApplied) ? baseApplied : isNonControl(ignoringMods) ? ignoringMods : nil)

        if modifiers.contains(.shift), let current = candidate, let unshifted = unshiftedMap[current],
           ansiFallback == nil || ansiFallback == unshifted {
            candidate = unshifted
        }
        guard let finalKey = candidate, !finalKey.isEmpty else { return nil }
        return finalKey
    }

    #if canImport(AppKit)
    public init?(event: NSEvent) {
        guard event.type == .keyDown || event.type == .keyUp else { return nil }
        let mods = DrawioKeyModifiers(nsEventModifierFlags: event.modifierFlags)
        guard let resolvedKey = Self.resolveEventKey(
            unmodifiedCharacters: event.characters(byApplyingModifiers: []),
            ignoringModifiers: event.charactersIgnoringModifiers,
            keyCode: event.keyCode, modifiers: mods
        ), !resolvedKey.isEmpty else { return nil }
        self.key = resolvedKey; self.modifiers = mods
    }

    public func matches(_ event: NSEvent) -> Bool { DrawioKeyBinding(event: event) == self }
    #endif

    public var isReservedByApp: Bool { Self.reservedAppBindings.contains(self) }

    public static let reservedAppBindings: Set<DrawioKeyBinding> = {
        let groups: [(DrawioKeyModifiers, [String])] = [
            ([.command], ["q", "w", "m", "h", ",", "o", "n", "delete", "forwarddelete", "l", "p", "z", "y", "c", "v", "x", "a", "f", "'", "b", "i", "u", "k", "d", "g", "e", "1", "2", "3", "4", "5", "=", "+", "-", "0"]),
            ([.option, .command], ["w", "m", "h", "f", "t", "5", "left", "right", "s", "i", "d"]),
            ([.shift, .command], ["n", "z", "v", "f", "t", "h", "j", "b", "m", "l", "g", "u", "=", "-"]),
            ([.control, .option, .command], ["n"]),
            ([.control], ["1", "2", "3", "4", "5", "6", "7"])
        ]
        return Set(groups.flatMap { mods, keys in keys.map { DrawioKeyBinding(key: $0, modifiers: mods) } })
    }()
}

public enum DrawioShortcutAction: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case toggleSplitStudio, newDiagram, openTemplateGallery, toggleHeatmap
    case toggleWalkthrough, autoLayoutLR, synthesizeToNote, openPreferences

    public var id: String { rawValue }
    public var displayName: String { meta.name }
    public var subtitle: String { meta.subtitle }
    public var icon: String { meta.icon }
    public var defaultBinding: DrawioKeyBinding { DrawioKeyBinding(key: meta.key, modifiers: meta.mods) }

    private var meta: (name: String, subtitle: String, icon: String, key: String, mods: DrawioKeyModifiers) {
        switch self {
        case .toggleSplitStudio: return ("Toggle Split Note Pane", "Show or hide the side-by-side linked Note editor", "rectangle.split.2x1", "e", [.option, .command])
        case .newDiagram: return ("New Blank Diagram", "Create a new Aexus Pad diagram board in the active folder", "plus.rectangle.on.rectangle", "n", [.option, .command])
        case .openTemplateGallery: return ("Open Template Gallery", "Browse built-in scientific, multi-agent, and architecture templates", "sparkles.rectangle.stack", "g", [.option, .command])
        case .toggleHeatmap: return ("Toggle Task Status Heatmap", "Highlight bound shapes with live checklist completion & task progress", "flame", "h", [.control, .option])
        case .toggleWalkthrough: return ("Start / Stop Walkthrough", "Step through connected nodes in topological flow order", "play.rectangle", "w", [.control, .option])
        case .autoLayoutLR: return ("Auto-Layout Left → Right", "Arrange diagram vertices cleanly from left to right", "arrow.right.square", "l", [.control, .option])
        case .synthesizeToNote: return ("Synthesize Diagram to Note", "Compile the active diagram into a structured Architecture Synthesis note", "doc.richtext", "m", [.control, .option])
        case .openPreferences: return ("Studio Preferences & Shortcuts", "Configure canvas chrome, grid, fusion defaults, export scale, and shortcuts", "gearshape", ",", [.option, .command])
        }
    }
}

public struct DrawioStudioPreferences: Codable, Hashable, Sendable {
    public var chromeStyle: DrawioEditorChromeStyle
    public var showGrid, defaultAutoBindNewNodes, defaultSyncEdgesToNoteLinks, transparentExportBackground: Bool
    public var gridSize: Int
    public var canvasLanguage: DrawioCanvasLanguage
    public var defaultFlowDirection: DrawioFlowDirection
    public var exportScale: DrawioExportScale
    public var shortcuts: [DrawioShortcutAction: DrawioKeyBinding]

    public static let defaultShortcuts: [DrawioShortcutAction: DrawioKeyBinding] =
        Dictionary(uniqueKeysWithValues: DrawioShortcutAction.allCases.map { ($0, $0.defaultBinding) })

    private enum CodingKeys: String, CodingKey {
        case chromeStyle, showGrid, gridSize, canvasLanguage, defaultAutoBindNewNodes
        case defaultSyncEdgesToNoteLinks, defaultFlowDirection, exportScale, transparentExportBackground, shortcuts
    }

    public init(
        chromeStyle: DrawioEditorChromeStyle = .compactClean, showGrid: Bool = true, gridSize: Int = 10,
        canvasLanguage: DrawioCanvasLanguage = .zh, defaultAutoBindNewNodes: Bool = true,
        defaultSyncEdgesToNoteLinks: Bool = true, defaultFlowDirection: DrawioFlowDirection = .leftToRight,
        exportScale: DrawioExportScale = .retina2x, transparentExportBackground: Bool = false,
        shortcuts: [DrawioShortcutAction: DrawioKeyBinding] = DrawioStudioPreferences.defaultShortcuts
    ) {
        self.chromeStyle = chromeStyle; self.showGrid = showGrid; self.gridSize = max(2, min(100, gridSize))
        self.canvasLanguage = canvasLanguage; self.defaultAutoBindNewNodes = defaultAutoBindNewNodes
        self.defaultSyncEdgesToNoteLinks = defaultSyncEdgesToNoteLinks; self.defaultFlowDirection = defaultFlowDirection
        self.exportScale = exportScale; self.transparentExportBackground = transparentExportBackground
        self.shortcuts = Self.sanitizeShortcuts(shortcuts)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chromeStyle = (try? c.decodeIfPresent(DrawioEditorChromeStyle.self, forKey: .chromeStyle)) ?? .compactClean
        showGrid = (try? c.decodeIfPresent(Bool.self, forKey: .showGrid)) ?? true
        gridSize = max(2, min(100, (try? c.decodeIfPresent(Int.self, forKey: .gridSize)) ?? 10))
        canvasLanguage = (try? c.decodeIfPresent(DrawioCanvasLanguage.self, forKey: .canvasLanguage)) ?? .zh
        defaultAutoBindNewNodes = (try? c.decodeIfPresent(Bool.self, forKey: .defaultAutoBindNewNodes)) ?? true
        defaultSyncEdgesToNoteLinks = (try? c.decodeIfPresent(Bool.self, forKey: .defaultSyncEdgesToNoteLinks)) ?? true
        defaultFlowDirection = (try? c.decodeIfPresent(DrawioFlowDirection.self, forKey: .defaultFlowDirection)) ?? .leftToRight
        exportScale = (try? c.decodeIfPresent(DrawioExportScale.self, forKey: .exportScale)) ?? .retina2x
        transparentExportBackground = (try? c.decodeIfPresent(Bool.self, forKey: .transparentExportBackground)) ?? false

        if c.contains(.shortcuts), let stringMap = try? c.decode([String: DrawioKeyBinding].self, forKey: .shortcuts) {
            shortcuts = Self.sanitizeShortcuts(Dictionary(uniqueKeysWithValues: stringMap.compactMap { k, v in DrawioShortcutAction(rawValue: k).map { ($0, v) } }))
        } else if c.contains(.shortcuts), let directMap = try? c.decode([DrawioShortcutAction: DrawioKeyBinding].self, forKey: .shortcuts) {
            shortcuts = Self.sanitizeShortcuts(directMap)
        } else {
            shortcuts = Self.defaultShortcuts
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(chromeStyle, forKey: .chromeStyle); try c.encode(showGrid, forKey: .showGrid)
        try c.encode(gridSize, forKey: .gridSize); try c.encode(canvasLanguage, forKey: .canvasLanguage)
        try c.encode(defaultAutoBindNewNodes, forKey: .defaultAutoBindNewNodes)
        try c.encode(defaultSyncEdgesToNoteLinks, forKey: .defaultSyncEdgesToNoteLinks)
        try c.encode(defaultFlowDirection, forKey: .defaultFlowDirection); try c.encode(exportScale, forKey: .exportScale)
        try c.encode(transparentExportBackground, forKey: .transparentExportBackground)
        try c.encode(Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) }), forKey: .shortcuts)
    }

    private static func sanitizeShortcuts(_ raw: [DrawioShortcutAction: DrawioKeyBinding]) -> [DrawioShortcutAction: DrawioKeyBinding] {
        Dictionary(uniqueKeysWithValues: raw.map { ($0.key, DrawioKeyBinding.reservedAppBindings.contains($0.value) ? $0.key.defaultBinding : $0.value) })
    }

    public func binding(for action: DrawioShortcutAction) -> DrawioKeyBinding { shortcuts[action] ?? action.defaultBinding }
    public func activeBinding(for action: DrawioShortcutAction) -> DrawioKeyBinding? { shortcuts[action] }
    public func action(for binding: DrawioKeyBinding) -> DrawioShortcutAction? { DrawioShortcutAction.allCases.first { activeBinding(for: $0) == binding } }
}
