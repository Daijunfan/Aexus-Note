import Foundation
import AppKit
import AexusCore

extension RichNoteConverter {
    // MARK: - Inline `#tag` and `[[Note]]` Decorations

    private static let inlineTagRegex: NSRegularExpression? = {
        let pattern = #"(?:^|(?<=[\s(\[{"'“‘]))#([A-Za-z0-9_\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}][A-Za-z0-9_/\-\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]*)"#
        return try? NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let inlineWikiLinkRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"\[\[([^\[\]\n]+?)\]\]"#, options: [])
    }()

    /// Applies golden `#tag` and `[[Note Title]]` visual styling inside `range` without clobbering explicit `TextRun` metadata.
    public static func applyInlinePatternDecorations(
        to attributed: NSMutableAttributedString,
        range: NSRange,
        isChecked: Bool,
        settings: AppSettings
    ) {
        guard range.length > 0, NSMaxRange(range) <= attributed.length else { return }
        let fullText = attributed.string
        let nsText = fullText as NSString
        let golden = accentNSColor(from: settings)

        // Clear stale auto-detected decoration keys first
        attributed.removeAttribute(.aexusDetectedTagName, range: range)
        attributed.removeAttribute(.aexusWikiLinkTitle, range: range)

        // 1. Auto-style `#tag` tokens (ignoring hex colors and pure digits)
        if let tagRegex = inlineTagRegex {
            for match in tagRegex.matches(in: fullText, options: [], range: range) where match.numberOfRanges > 1 {
                let fullMatchRange = match.range(at: 0)
                let captureRange = match.range(at: 1)
                let rawTag = nsText.substring(with: captureRange)
                guard !isHexColorOrDigits(rawTag) else { continue }
                if attributed.attribute(.aexusInlineCode, at: fullMatchRange.location, effectiveRange: nil) as? Bool == true {
                    continue
                }
                if attributed.attribute(.aexusNoteLink, at: fullMatchRange.location, effectiveRange: nil) != nil {
                    continue
                }
                attributed.addAttribute(.aexusDetectedTagName, value: rawTag, range: fullMatchRange)
                if !isChecked {
                    attributed.addAttribute(.foregroundColor, value: golden, range: fullMatchRange)
                }
            }
        }

        // 2. Auto-style `[[Note Title]]` links
        if let wikiRegex = inlineWikiLinkRegex {
            for match in wikiRegex.matches(in: fullText, options: [], range: range) where match.numberOfRanges > 1 {
                let fullMatchRange = match.range(at: 0)
                let titleRange = match.range(at: 1)
                let title = nsText.substring(with: titleRange).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                if attributed.attribute(.aexusInlineCode, at: fullMatchRange.location, effectiveRange: nil) as? Bool == true {
                    continue
                }
                if attributed.attribute(.aexusNoteLink, at: fullMatchRange.location, effectiveRange: nil) != nil {
                    continue
                }
                attributed.addAttribute(.aexusWikiLinkTitle, value: title, range: fullMatchRange)
                if !isChecked {
                    attributed.addAttribute(.foregroundColor, value: golden, range: fullMatchRange)
                }
                attributed.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: fullMatchRange)
                attributed.addAttribute(.underlineColor, value: golden.withAlphaComponent(0.75), range: fullMatchRange)
                attributed.addAttribute(.cursor, value: NSCursor.pointingHand, range: fullMatchRange)
                if let encoded = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                   let url = URL(string: "aexus-wiki://\(encoded)") {
                    attributed.addAttribute(.link, value: url, range: fullMatchRange)
                }
            }
        }
    }

    /// Re-applies live visual decorations (`#tag`, `[[Note]]`, or code syntax highlighting) for a single paragraph range.
    public static func applyLiveInlineDecorations(
        to attributed: NSMutableAttributedString,
        range: NSRange,
        settings: AppSettings
    ) {
        guard range.length > 0, NSMaxRange(range) <= attributed.length else { return }
        let attrs = attributed.attributes(at: range.location, effectiveRange: nil)
        let styleRaw = attrs[.aexusParagraphStyle] as? String
        let style = styleRaw.flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false

        if style == .monostyled {
            let language = attrs[.aexusCodeLanguage] as? String
            applySyntaxHighlighting(to: attributed, range: range, language: language)
        } else {
            // Reset plain foreground color on non-tagged, non-linked, non-highlighted, non-math spans before re-decorating
            attributed.enumerateAttributes(in: range, options: []) { spanAttrs, spanRange, _ in
                let isMath = (spanAttrs[.aexusMathResultOverlay] as? Bool) == true
                let hasExplicitTag = spanAttrs[.aexusTagName] != nil
                let hasExplicitLink = spanAttrs[.aexusNoteLink] != nil
                let hasCustomColor = spanAttrs[.aexusTextColorHex] != nil
                let hasHighlight = spanAttrs[.aexusHighlightColor] != nil
                let hasExplicitUnderline = (spanAttrs[.aexusRunIsUnderline] as? Bool) == true

                if !isMath && !hasExplicitTag && !hasExplicitLink && !hasCustomColor && !hasHighlight {
                    let normalColor: NSColor = (isChecked || style == .blockQuote) ? .secondaryLabelColor : .labelColor
                    attributed.addAttribute(.foregroundColor, value: normalColor, range: spanRange)
                } else if hasCustomColor && !isChecked && !isMath && !hasExplicitTag && !hasExplicitLink,
                          let hex = spanAttrs[.aexusTextColorHex] as? String,
                          let customColor = textNSColor(forHex: hex) {
                    attributed.addAttribute(.foregroundColor, value: customColor, range: spanRange)
                }
                if !hasExplicitLink && !hasExplicitUnderline && spanAttrs[.aexusWikiLinkTitle] != nil {
                    attributed.removeAttribute(.underlineStyle, range: spanRange)
                    attributed.removeAttribute(.underlineColor, range: spanRange)
                    attributed.removeAttribute(.link, range: spanRange)
                    attributed.removeAttribute(.cursor, range: spanRange)
                }
            }
            applyInlinePatternDecorations(to: attributed, range: range, isChecked: isChecked, settings: settings)
        }
    }

    // MARK: - Monostyled Syntax Highlighting

    private struct SyntaxPalette {
        static let keyword = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 1.0, green: 0.478, blue: 0.698, alpha: 1.0)
                : NSColor(srgbRed: 0.678, green: 0.239, blue: 0.643, alpha: 1.0)
        }
        static let string = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 1.0, green: 0.506, blue: 0.439, alpha: 1.0)
                : NSColor(srgbRed: 0.820, green: 0.184, blue: 0.106, alpha: 1.0)
        }
        static let comment = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.498, green: 0.549, blue: 0.596, alpha: 1.0)
                : NSColor(srgbRed: 0.325, green: 0.396, blue: 0.475, alpha: 1.0)
        }
        static let number = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.851, green: 0.788, blue: 0.486, alpha: 1.0)
                : NSColor(srgbRed: 0.110, green: 0.0, blue: 0.812, alpha: 1.0)
        }
        static let type = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.675, green: 0.949, blue: 0.894, alpha: 1.0)
                : NSColor(srgbRed: 0.243, green: 0.502, blue: 0.529, alpha: 1.0)
        }
        static let jsonKey = NSColor(name: nil) { app in
            app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.494, green: 0.769, blue: 1.0, alpha: 1.0)
                : NSColor(srgbRed: 0.0, green: 0.369, blue: 0.745, alpha: 1.0)
        }
    }

    private enum CodeLanguageFamily {
        case swift
        case python
        case javascript
        case json
        case sql
        case rust
        case shell
        case generic

        init(raw: String?, sample: String) {
            if let lang = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !lang.isEmpty {
                switch lang {
                case "swift": self = .swift; return
                case "python", "py": self = .python; return
                case "javascript", "js", "typescript", "ts", "jsx", "tsx": self = .javascript; return
                case "json": self = .json; return
                case "sql", "sqlite", "postgres", "mysql": self = .sql; return
                case "rust", "rs": self = .rust; return
                case "shell", "sh", "bash", "zsh": self = .shell; return
                default: break
                }
            }
            // Lightweight auto-detection fallback
            let trimmed = sample.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") || trimmed.contains("\":") {
                self = .json
            } else if trimmed.range(of: #"\b(SELECT|INSERT|UPDATE|DELETE|CREATE TABLE|FROM|WHERE)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                self = .sql
            } else if trimmed.range(of: #"\b(fn |impl |pub fn|let mut|match )\b"#, options: .regularExpression) != nil {
                self = .rust
            } else if trimmed.range(of: #"\b(def |elif |from .+ import)\b"#, options: .regularExpression) != nil {
                self = .python
            } else if trimmed.range(of: #"\b(function |const |=>|console\.)"#, options: .regularExpression) != nil {
                self = .javascript
            } else if trimmed.hasPrefix("#!") || trimmed.hasPrefix("$ ") || trimmed.range(of: #"\b(echo |export |grep |chmod )\b"#, options: .regularExpression) != nil {
                self = .shell
            } else {
                self = .swift
            }
        }

        var keywords: [String] {
            switch self {
            case .swift:
                return ["import", "struct", "class", "enum", "protocol", "extension", "func", "let", "var", "if", "else", "guard", "switch", "case", "default", "for", "while", "repeat", "in", "return", "throw", "throws", "try", "catch", "async", "await", "public", "private", "internal", "fileprivate", "open", "static", "final", "override", "mutating", "init", "self", "Self", "nil", "true", "false", "some", "any", "where", "typealias"]
            case .python:
                return ["def", "class", "import", "from", "as", "if", "elif", "else", "for", "while", "in", "return", "yield", "try", "except", "finally", "with", "lambda", "pass", "break", "continue", "and", "or", "not", "is", "None", "True", "False", "async", "await", "raise"]
            case .javascript:
                return ["function", "const", "let", "var", "class", "extends", "import", "export", "from", "default", "if", "else", "switch", "case", "for", "while", "of", "in", "return", "try", "catch", "finally", "throw", "new", "this", "async", "await", "type", "interface", "enum", "implements", "readonly", "null", "undefined", "true", "false"]
            case .json:
                return ["true", "false", "null"]
            case .sql:
                return ["SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE", "INDEX", "DROP", "ALTER", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "ON", "GROUP", "BY", "ORDER", "ASC", "DESC", "LIMIT", "OFFSET", "AS", "AND", "OR", "NOT", "NULL", "PRIMARY", "KEY", "UNIQUE", "INTEGER", "TEXT", "REAL", "BLOB", "DISTINCT", "HAVING", "UNION"]
            case .rust:
                return ["fn", "let", "mut", "const", "struct", "enum", "trait", "impl", "pub", "mod", "use", "crate", "self", "Self", "super", "if", "else", "match", "for", "while", "loop", "in", "return", "break", "continue", "async", "await", "where", "type", "unsafe", "move", "ref", "true", "false", "Some", "None", "Ok", "Err"]
            case .shell:
                return ["if", "then", "else", "elif", "fi", "for", "do", "done", "while", "case", "esac", "in", "function", "export", "local", "echo", "cd", "ls", "grep", "awk", "sed", "cat", "rm", "mkdir", "cp", "mv", "exit", "return", "true", "false"]
            case .generic:
                return ["if", "else", "for", "while", "return", "func", "function", "def", "class", "struct", "let", "var", "const", "import", "true", "false", "null", "nil"]
            }
        }
    }

    private static let numberRegex = try? NSRegularExpression(pattern: #"\b\d+(?:\.\d+)?\b"#)
    private static let typeRegex = try? NSRegularExpression(pattern: #"\b[A-Z][A-Za-z0-9_]+\b"#)
    private static let stringRegex = try? NSRegularExpression(pattern: #""(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'"#)
    private static let jsonKeyRegex = try? NSRegularExpression(pattern: #""(?:\\.|[^"\\])*"(?=\s*:)"#)
    private static let slashCommentRegex = try? NSRegularExpression(pattern: #"//.*|/\*[\s\S]*?\*/"#)
    private static let hashCommentRegex = try? NSRegularExpression(pattern: #"#.*"#)
    private static let sqlCommentRegex = try? NSRegularExpression(pattern: #"--.*"#)
    private static let keywordRegexByFamily: [CodeLanguageFamily: NSRegularExpression] = {
        let families: [CodeLanguageFamily] = [.swift, .python, .javascript, .rust, .sql, .json, .shell, .generic]
        var map: [CodeLanguageFamily: NSRegularExpression] = [:]
        for family in families {
            let keywords = family.keywords
            guard !keywords.isEmpty else { continue }
            let pattern = "\\b(?:" + keywords.joined(separator: "|") + ")\\b"
            let options: NSRegularExpression.Options = (family == .sql) ? [.caseInsensitive] : []
            if let regex = try? NSRegularExpression(pattern: pattern, options: options) {
                map[family] = regex
            }
        }
        return map
    }()

    /// Applies adaptive syntax highlighting to a `.monostyled` range without changing semantic `TextRun` properties.
    public static func applySyntaxHighlighting(
        to attributed: NSMutableAttributedString,
        range: NSRange,
        language: String?
    ) {
        guard range.length > 0, NSMaxRange(range) <= attributed.length else { return }
        let fullText = attributed.string
        let snippet = (fullText as NSString).substring(with: range)
        let family = CodeLanguageFamily(raw: language, sample: snippet)

        // Reset base code foreground color
        attributed.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
        attributed.addAttribute(.aexusSyntaxHighlighted, value: true, range: range)

        // 1. Types (PascalCase identifiers, skip for JSON/SQL/Shell)
        if family == .swift || family == .rust || family == .javascript || family == .python {
            applyRegex(typeRegex, color: SyntaxPalette.type, in: attributed, fullText: fullText, range: range)
        }

        // 2. Numbers
        applyRegex(numberRegex, color: SyntaxPalette.number, in: attributed, fullText: fullText, range: range)

        // 3. Keywords (pre-compiled per CodeLanguageFamily — zero regex compilation per keystroke)
        if let kwRegex = keywordRegexByFamily[family] {
            applyRegex(kwRegex, color: SyntaxPalette.keyword, in: attributed, fullText: fullText, range: range)
        }

        // 4. Strings (and JSON keys)
        applyRegex(stringRegex, color: SyntaxPalette.string, in: attributed, fullText: fullText, range: range)
        if family == .json {
            applyRegex(jsonKeyRegex, color: SyntaxPalette.jsonKey, in: attributed, fullText: fullText, range: range)
        }

        // 5. Comments (highest precedence)
        switch family {
        case .python, .shell:
            applyRegex(hashCommentRegex, color: SyntaxPalette.comment, in: attributed, fullText: fullText, range: range)
        case .sql:
            applyRegex(sqlCommentRegex, color: SyntaxPalette.comment, in: attributed, fullText: fullText, range: range)
        case .json:
            break
        default:
            applyRegex(slashCommentRegex, color: SyntaxPalette.comment, in: attributed, fullText: fullText, range: range)
        }

        // 6. Preserve any explicit user-applied text colors over syntax defaults
        attributed.enumerateAttribute(.aexusTextColorHex, in: range, options: []) { value, spanRange, _ in
            if let hex = value as? String, !hex.isEmpty, let customColor = textNSColor(forHex: hex) {
                attributed.addAttribute(.foregroundColor, value: customColor, range: spanRange)
            }
        }
    }

    private static func applyRegex(
        _ regex: NSRegularExpression?,
        color: NSColor,
        in attributed: NSMutableAttributedString,
        fullText: String,
        range: NSRange
    ) {
        guard let regex else { return }
        for match in regex.matches(in: fullText, options: [], range: range) {
            attributed.addAttribute(.foregroundColor, value: color, range: match.range)
        }
    }

    private static func isHexColorOrDigits(_ token: String) -> Bool {
        if token.allSatisfy(\.isNumber) { return true }
        let count = token.count
        guard count == 3 || count == 4 || count == 6 || count == 8 else { return false }
        let hexChars = CharacterSet(charactersIn: "0123456789ABCDEFabcdef")
        guard token.unicodeScalars.allSatisfy({ hexChars.contains($0) }) else { return false }
        let hasDigit = token.contains(where: \.isNumber)
        let allUpper = token == token.uppercased() && token != token.lowercased()
        let isUniform = Set(token.lowercased()).count == 1
        return hasDigit || allUpper || isUniform
    }
}
