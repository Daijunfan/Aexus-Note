import Foundation
import AppKit
import AexusCore

// MARK: - Markdown Smart Input Engine

public struct MarkdownParagraphMatch: Equatable, Sendable {
    public let style: ParagraphStyle
    public let isChecked: Bool
    public let codeLanguage: String?
}

/// Stateless parser for Apple Notes-style Markdown smart input (block prefixes, inline formatting, & inline LaTeX).
public enum MarkdownSmartInput {
    private static let numberedPrefixRegex = try? NSRegularExpression(pattern: #"^\d+\.$"#)
    private static let boldRegex = try? NSRegularExpression(pattern: #"\*\*([^*\n]+)\*\*$"#)
    private static let boldUnderscoreRegex = try? NSRegularExpression(pattern: #"__([^_\n]+)__$"#)
    private static let strikeRegex = try? NSRegularExpression(pattern: #"~~([^~\n]+)~~$"#)
    private static let highlightRegex = try? NSRegularExpression(pattern: #"==([^=\n]+)==$"#)
    private static let inlineCodeRegex = try? NSRegularExpression(pattern: #"`([^`\n]+)`$"#)
    private static let italicRegex = try? NSRegularExpression(pattern: #"(?<!\*)\*([^*\n]+)\*$"#)

    /// Matches a paragraph-start Markdown token typed just before Space (or Return for code fences).
    public static func matchParagraphPrefix(_ rawPrefix: String) -> MarkdownParagraphMatch? {
        let trimmed = rawPrefix.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        switch trimmed {
        case "#":
            return MarkdownParagraphMatch(style: .title, isChecked: false, codeLanguage: nil)
        case "##":
            return MarkdownParagraphMatch(style: .heading, isChecked: false, codeLanguage: nil)
        case "###", "####", "#####", "######":
            return MarkdownParagraphMatch(style: .subheading, isChecked: false, codeLanguage: nil)
        case "-", "*", "+":
            return MarkdownParagraphMatch(style: .bulletList, isChecked: false, codeLanguage: nil)
        case "--":
            return MarkdownParagraphMatch(style: .dashedList, isChecked: false, codeLanguage: nil)
        case "[]", "[ ]", "- []", "- [ ]":
            return MarkdownParagraphMatch(style: .checklist, isChecked: false, codeLanguage: nil)
        case "[x]", "[X]", "- [x]", "- [X]":
            return MarkdownParagraphMatch(style: .checklist, isChecked: true, codeLanguage: nil)
        case ">":
            return MarkdownParagraphMatch(style: .blockQuote, isChecked: false, codeLanguage: nil)
        default:
            break
        }

        if trimmed.hasPrefix("```") {
            let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            return MarkdownParagraphMatch(style: .monostyled, isChecked: false, codeLanguage: lang.isEmpty ? nil : lang)
        }

        if let regex = numberedPrefixRegex {
            let ns = trimmed as NSString
            let range = NSRange(location: 0, length: ns.length)
            if regex.firstMatch(in: trimmed, options: [], range: range) != nil {
                return MarkdownParagraphMatch(style: .numberedList, isChecked: false, codeLanguage: nil)
            }
        }

        return nil
    }

    enum InlineMarkdownKind {
        case bold, italic, code, strike, highlight
    }

    struct InlineMarkdownMatch {
        let range: NSRange
        let innerText: String
        let kind: InlineMarkdownKind
    }

    struct InlineLaTeXMatch {
        let range: NSRange
        let expression: String
    }

    /// Detects and converts trailing `**bold**`, `__bold__`, `*italic*`, `` `code` ``, `~~strike~~`, or `==highlight==`
    /// ending at `caretLocation`. Returns the new caret UTF-16 offset if a conversion occurred, or `nil` otherwise.
    @discardableResult
    public static func applyInlineMarkdown(
        in textStorage: NSTextStorage,
        paragraphRange: NSRange,
        caretLocation: Int,
        settings: AppSettings = AppSettings()
    ) -> Int? {
        guard let match = prepareInlineMarkdown(
            in: textStorage, paragraphRange: paragraphRange, caretLocation: caretLocation
        ) else { return nil }
        return applyInlineMarkdown(match, in: textStorage, settings: settings)
    }

    /// Read-only match phase; the caller may capture Undo state before applying.
    static func prepareInlineMarkdown(
        in textStorage: NSTextStorage,
        paragraphRange: NSRange,
        caretLocation: Int
    ) -> InlineMarkdownMatch? {
        guard caretLocation > paragraphRange.location,
              caretLocation <= NSMaxRange(paragraphRange),
              NSMaxRange(paragraphRange) <= textStorage.length else {
            return nil
        }

        // Do not apply inline Markdown inside monostyled code blocks
        if paragraphRange.length > 0 {
            let styleRaw = textStorage.attribute(.aexusParagraphStyle, at: paragraphRange.location, effectiveRange: nil) as? String
            if styleRaw == ParagraphStyle.monostyled.rawValue {
                return nil
            }
        }

        let scanRange = NSRange(location: paragraphRange.location, length: caretLocation - paragraphRange.location)
        let fullText = textStorage.string
        let nsText = fullText as NSString

        let candidates: [(NSRegularExpression?, InlineMarkdownKind)] = [
            (boldRegex, .bold),
            (boldUnderscoreRegex, .bold),
            (strikeRegex, .strike),
            (highlightRegex, .highlight),
            (inlineCodeRegex, .code),
            (italicRegex, .italic)
        ]

        for (regex, kind) in candidates {
            guard let regex,
                  let match = regex.firstMatch(in: fullText, options: [], range: scanRange),
                  match.numberOfRanges > 1 else {
                continue
            }
            let fullMatchRange = match.range(at: 0)
            let innerRange = match.range(at: 1)
            let innerText = nsText.substring(with: innerRange)
            guard !innerText.isEmpty else { continue }

            return InlineMarkdownMatch(range: fullMatchRange, innerText: innerText, kind: kind)
        }

        return nil
    }

    @discardableResult
    static func applyInlineMarkdown(
        _ match: InlineMarkdownMatch,
        in textStorage: NSTextStorage,
        settings: AppSettings
    ) -> Int {
        let fullMatchRange = match.range
        let innerText = match.innerText
        let baseAttrs = textStorage.attributes(at: fullMatchRange.location, effectiveRange: nil)
        let styleRaw = baseAttrs[.aexusParagraphStyle] as? String
        let style = styleRaw.flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let isChecked = (baseAttrs[.aexusIsChecked] as? Bool) ?? false

        var run = TextRun(
            text: innerText,
            isBold: (baseAttrs[.aexusRunIsBold] as? Bool) ?? false,
            isItalic: (baseAttrs[.aexusRunIsItalic] as? Bool) ?? false,
            isUnderline: (baseAttrs[.aexusRunIsUnderline] as? Bool) ?? false,
            isStrikethrough: (baseAttrs[.aexusRunIsStrikethrough] as? Bool) ?? false,
            isInlineCode: (baseAttrs[.aexusInlineCode] as? Bool) ?? false,
            highlight: (baseAttrs[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)),
            textColorHex: baseAttrs[.aexusTextColorHex] as? String,
            fontSizeDelta: CGFloat((baseAttrs[.aexusFontSizeDelta] as? Double) ?? 0),
            link: (baseAttrs[.aexusNoteLink] as? String).flatMap(RichNoteConverter.decodeInlineLink),
            tagName: baseAttrs[.aexusTagName] as? String,
            mathResult: baseAttrs[.aexusMathResult] as? String
        )

        switch match.kind {
        case .bold: run.isBold = true
        case .italic: run.isItalic = true
        case .code: run.isInlineCode = true
        case .strike: run.isStrikethrough = true
        case .highlight: run.highlight = .orange
        }

        let newAttrs = RichNoteConverter.runAttributes(
            for: run,
            paragraphStyle: style,
            paragraphBase: baseAttrs,
            isChecked: isChecked,
            settings: settings
        )

        textStorage.beginEditing()
        textStorage.replaceCharacters(in: fullMatchRange, with: NSAttributedString(string: innerText, attributes: newAttrs))
        textStorage.endEditing()

        return fullMatchRange.location + (innerText as NSString).length
    }

    /// Detects and renders trailing inline LaTeX (`$...$` or `\(...\)`) ending at `caretLocation`,
    /// replacing the source delimiter span with a crisp baseline-aligned `LaTeXInlineAttachment`.
    /// Ignores display `$$`, escaped `\$`, and currency amounts such as `$100 and $200`.
    @discardableResult
    public static func applyInlineLaTeX(
        in textStorage: NSTextStorage,
        paragraphRange: NSRange,
        caretLocation: Int,
        settings: AppSettings = AppSettings()
    ) -> Int? {
        guard let match = prepareInlineLaTeX(
            in: textStorage, paragraphRange: paragraphRange, caretLocation: caretLocation
        ) else { return nil }
        return applyInlineLaTeX(match, in: textStorage, settings: settings)
    }

    /// A prepared range must be applied synchronously to the same unchanged storage.
    static func prepareInlineLaTeX(
        in textStorage: NSTextStorage,
        paragraphRange: NSRange,
        caretLocation: Int
    ) -> InlineLaTeXMatch? {
        guard caretLocation > paragraphRange.location,
              caretLocation <= NSMaxRange(paragraphRange),
              NSMaxRange(paragraphRange) <= textStorage.length else {
            return nil
        }

        if paragraphRange.length > 0 {
            let styleRaw = textStorage.attribute(.aexusParagraphStyle, at: paragraphRange.location, effectiveRange: nil) as? String
            if styleRaw == ParagraphStyle.monostyled.rawValue {
                return nil
            }
        }

        let scanRange = NSRange(location: paragraphRange.location, length: caretLocation - paragraphRange.location)
        let nsText = textStorage.string as NSString
        let prefix = nsText.substring(with: scanRange)

        var fullMatchRange: NSRange?
        var expression: String?

        // Pattern A: `\(...\)`
        if prefix.hasSuffix(#"\)"#), prefix.count >= 5 {
            let searchArea = String(prefix.dropLast(2))
            if let openRange = searchArea.range(of: #"\("#, options: .backwards) {
                let candidate = String(searchArea[openRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty && !candidate.contains("\n") {
                    let utf16PrefixLen = (String(searchArea[..<openRange.lowerBound]) as NSString).length
                    let matchLoc = paragraphRange.location + utf16PrefixLen
                    fullMatchRange = NSRange(location: matchLoc, length: caretLocation - matchLoc)
                    expression = candidate
                }
            }
        }

        // Pattern B: `$...$` (strict Pandoc/KaTeX rule: no space right after opening `$` or right before closing `$`)
        if fullMatchRange == nil, prefix.hasSuffix("$"), !prefix.hasSuffix("\\$"), !prefix.hasSuffix("$$") {
            let bodyBeforeClose = String(prefix.dropLast())
            guard let lastChar = bodyBeforeClose.last, !lastChar.isWhitespace else { return nil }

            // Walk backward to find an unescaped single `$`
            var idx = bodyBeforeClose.endIndex
            while idx > bodyBeforeClose.startIndex {
                idx = bodyBeforeClose.index(before: idx)
                if bodyBeforeClose[idx] == "$" {
                    // Reject escaped `\$` or `$$`
                    let prevChar: Character? = idx > bodyBeforeClose.startIndex ? bodyBeforeClose[bodyBeforeClose.index(before: idx)] : nil
                    if prevChar == "\\" || prevChar == "$" {
                        return nil
                    }
                    let nextIdx = bodyBeforeClose.index(after: idx)
                    guard nextIdx < bodyBeforeClose.endIndex else { return nil }
                    if bodyBeforeClose[nextIdx].isWhitespace {
                        return nil
                    }
                    let expr = String(bodyBeforeClose[nextIdx...])
                    if !expr.isEmpty && !expr.contains("\n") && !expr.contains("\u{FFFC}") {
                        let utf16Offset = (String(bodyBeforeClose[..<idx]) as NSString).length
                        let matchLoc = paragraphRange.location + utf16Offset
                        fullMatchRange = NSRange(location: matchLoc, length: caretLocation - matchLoc)
                        expression = expr
                    }
                    break
                }
            }
        }

        guard let matchRange = fullMatchRange, let expr = expression, !expr.isEmpty else {
            return nil
        }

        return InlineLaTeXMatch(range: matchRange, expression: expr)
    }

    @discardableResult
    static func applyInlineLaTeX(
        _ match: InlineLaTeXMatch,
        in textStorage: NSTextStorage,
        settings: AppSettings
    ) -> Int {
        let matchRange = match.range
        let expr = match.expression
        let baseAttrs = textStorage.attributes(at: matchRange.location, effectiveRange: nil)
        let styleRaw = baseAttrs[.aexusParagraphStyle] as? String
        let style = styleRaw.flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let latexAttr = RichNoteConverter.makeInlineLaTeXAttributedString(
            expression: expr,
            paragraphStyle: style,
            paragraphBase: baseAttrs,
            settings: settings
        )

        textStorage.beginEditing()
        textStorage.replaceCharacters(in: matchRange, with: latexAttr)
        textStorage.endEditing()

        return matchRange.location + latexAttr.length
    }
}
