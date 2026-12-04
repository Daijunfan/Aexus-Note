import Foundation
import AppKit
import AexusCore

// MARK: - Custom Attributed String Keys

public extension NSAttributedString.Key {
    static let aexusParagraphStyle = NSAttributedString.Key("com.aexus.notes.paragraphStyle")
    static let aexusParagraphId = NSAttributedString.Key("com.aexus.notes.paragraphId")
    static let aexusChecklistItemId = NSAttributedString.Key("com.aexus.notes.checklistItemId")
    static let aexusIsChecked = NSAttributedString.Key("com.aexus.notes.isChecked")
    static let aexusIndentLevel = NSAttributedString.Key("com.aexus.notes.indentLevel")
    static let aexusIsCollapsed = NSAttributedString.Key("com.aexus.notes.isCollapsed")
    static let aexusCodeLanguage = NSAttributedString.Key("com.aexus.notes.codeLanguage")
    static let aexusHighlightColor = NSAttributedString.Key("com.aexus.notes.highlightColor")
    static let aexusInlineCode = NSAttributedString.Key("com.aexus.notes.inlineCode")
    static let aexusNoteLink = NSAttributedString.Key("com.aexus.notes.noteLink")
    static let aexusTagName = NSAttributedString.Key("com.aexus.notes.tagName")
    static let aexusMathResult = NSAttributedString.Key("com.aexus.notes.mathResult")

    // Internal round-trip fidelity & visual-decoration keys
    static let aexusParagraphAlignment = NSAttributedString.Key("com.aexus.notes.paragraphAlignment")
    static let aexusTextColorHex = NSAttributedString.Key("com.aexus.notes.textColorHex")
    static let aexusFontSizeDelta = NSAttributedString.Key("com.aexus.notes.fontSizeDelta")
    static let aexusRunIsBold = NSAttributedString.Key("com.aexus.notes.runIsBold")
    static let aexusRunIsItalic = NSAttributedString.Key("com.aexus.notes.runIsItalic")
    static let aexusRunIsUnderline = NSAttributedString.Key("com.aexus.notes.runIsUnderline")
    static let aexusRunIsStrikethrough = NSAttributedString.Key("com.aexus.notes.runIsStrikethrough")
    static let aexusMathResultOverlay = NSAttributedString.Key("com.aexus.notes.mathResultOverlay")
    static let aexusDetectedTagName = NSAttributedString.Key("com.aexus.notes.detectedTagName")
    static let aexusWikiLinkTitle = NSAttributedString.Key("com.aexus.notes.wikiLinkTitle")
    static let aexusSyntaxHighlighted = NSAttributedString.Key("com.aexus.notes.syntaxHighlighted")
    static let aexusLatexExpression = NSAttributedString.Key("com.aexus.notes.latexExpression")
    static let aexusTaskMetadataJSON = NSAttributedString.Key("aexus.taskMetadataJSON")
}

/// Structural descriptor for one paragraph inside an `NSAttributedString`.
public struct ParagraphLayoutInfo: Equatable, Sendable {
    public let index: Int
    public let id: UUID
    public let style: ParagraphStyle
    public let isChecked: Bool
    public let indentLevel: Int
    public let isCollapsed: Bool
    public let codeLanguage: String?
    public let alignment: ParagraphAlignment
    public let taskMeta: TaskMetadata?
    /// UTF-16 range of paragraph text excluding any trailing newline.
    public let contentRange: NSRange
    /// UTF-16 range of paragraph text including its trailing newline (if any).
    public let fullRange: NSRange

    public init(
        index: Int,
        id: UUID,
        style: ParagraphStyle,
        isChecked: Bool,
        indentLevel: Int,
        isCollapsed: Bool,
        codeLanguage: String?,
        alignment: ParagraphAlignment,
        taskMeta: TaskMetadata? = nil,
        contentRange: NSRange,
        fullRange: NSRange
    ) {
        self.index = index
        self.id = id
        self.style = style
        self.isChecked = isChecked
        self.indentLevel = indentLevel
        self.isCollapsed = isCollapsed
        self.codeLanguage = codeLanguage
        self.alignment = alignment
        self.taskMeta = taskMeta
        self.contentRange = contentRange
        self.fullRange = fullRange
    }
}

/// Lossless bidirectional converter between `NoteDocument` / `[RichParagraph]` and styled `NSAttributedString`.
public enum RichNoteConverter {
    // MARK: - Color Palette

    /// Adaptive Apple Notes golden accent color used for links, tags, checkboxes, and Math Notes answers.
    public static func accentNSColor(from settings: AppSettings) -> NSColor {
        if settings.accentColorHex.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("#E5A900") == .orderedSame {
            return defaultGoldenNSColor
        }
        if let custom = nsColor(fromHex: settings.accentColorHex) {
            return custom
        }
        return defaultGoldenNSColor
    }

    public static let defaultGoldenNSColor: NSColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 1.0, green: 0.839, blue: 0.039, alpha: 1.0) // #FFD60A
            : NSColor(srgbRed: 0.835, green: 0.592, blue: 0.0, alpha: 1.0)  // #D59700
    }

    public static let mathResultNSColor: NSColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 1.0, green: 0.80, blue: 0.16, alpha: 0.95)
            : NSColor(srgbRed: 0.78, green: 0.54, blue: 0.0, alpha: 0.95)
    }

    public static func highlightForegroundNSColor(for highlight: HighlightColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = highlight.rgbComponents
            if isDark {
                // Brighter readable pastel tint in dark mode
                return NSColor(
                    srgbRed: min(1.0, c.red * 0.65 + 0.35),
                    green: min(1.0, c.green * 0.65 + 0.35),
                    blue: min(1.0, c.blue * 0.65 + 0.35),
                    alpha: 1.0
                )
            } else {
                // Deep crisp Sequoia highlight tint in light mode
                return NSColor(
                    srgbRed: max(0.0, c.red * 0.78),
                    green: max(0.0, c.green * 0.78),
                    blue: max(0.0, c.blue * 0.78),
                    alpha: 1.0
                )
            }
        }
    }

    public static func highlightBackgroundNSColor(for highlight: HighlightColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = highlight.rgbComponents
            return NSColor(
                srgbRed: c.red,
                green: c.green,
                blue: c.blue,
                alpha: isDark ? 0.28 : 0.22
            )
        }
    }

    public static func nsColor(fromHex hex: String) -> NSColor? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6 || cleaned.count == 8, let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        if cleaned.count == 6 {
            let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
            let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
            let b = CGFloat(value & 0x0000FF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        } else {
            let r = CGFloat((value & 0xFF000000) >> 24) / 255.0
            let g = CGFloat((value & 0x00FF0000) >> 16) / 255.0
            let b = CGFloat((value & 0x0000FF00) >> 8) / 255.0
            let a = CGFloat(value & 0x000000FF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
    }

    /// Normalizes a 6-digit or 8-digit hex color string into uppercase `#RRGGBB` / `#RRGGBBAA`.
    public static func normalizeHex(_ hex: String) -> String? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6 || cleaned.count == 8, UInt64(cleaned, radix: 16) != nil else {
            return nil
        }
        return "#\(cleaned.uppercased())"
    }

    /// Converts an `NSColor` into an uppercase `#RRGGBB` hex string using the sRGB color space.
    public static func hexString(from color: NSColor) -> String? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(max(0, min(1, srgb.redComponent)) * 255.0))
        let g = Int(round(max(0, min(1, srgb.greenComponent)) * 255.0))
        let b = Int(round(max(0, min(1, srgb.blueComponent)) * 255.0))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Resolves foreground `NSColor` for a `TextRun.textColorHex`:
    /// - Known `TextColorPreset` hexes adapt smoothly between calibrated Light Paper (`lightHex`) and Dark Mode (`darkHex`).
    /// - Arbitrary custom hex colors are rendered faithfully in sRGB.
    public static func textNSColor(forHex hex: String) -> NSColor? {
        if let preset = TextColorPreset.preset(matchingHex: hex),
           let lightHex = preset.lightHex,
           let darkHex = preset.darkHex,
           let lightColor = nsColor(fromHex: lightHex),
           let darkColor = nsColor(fromHex: darkHex) {
            return NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDark ? darkColor : lightColor
            }
        }
        return nsColor(fromHex: hex)
    }

    // MARK: - InlineLink Encoding

    public static func encodeInlineLink(_ link: InlineLink) -> String {
        switch link {
        case .url(let urlString):
            return "url:\(urlString)"
        case .note(let noteId, let title):
            return "note:\(noteId.uuidString)|\(title)"
        }
    }

    public static func decodeInlineLink(_ raw: String) -> InlineLink? {
        if raw.hasPrefix("url:") {
            return .url(String(raw.dropFirst(4)))
        }
        if raw.hasPrefix("note:") {
            let payload = String(raw.dropFirst(5))
            if let sep = payload.firstIndex(of: "|") {
                let idStr = String(payload[..<sep])
                let title = String(payload[payload.index(after: sep)...])
                if let uuid = UUID(uuidString: idStr) {
                    return .note(noteId: uuid, title: title)
                }
            }
        }
        return nil
    }

    // MARK: - Model -> NSAttributedString

    /// Converts all `.richText` segments of a `NoteDocument` into a single styled `NSAttributedString`.
    public static func toAttributedString(
        from document: NoteDocument,
        settings: AppSettings = AppSettings()
    ) -> NSAttributedString {
        var allParagraphs: [RichParagraph] = []
        for segment in document.segments {
            if case .richText(_, let paragraphs) = segment {
                allParagraphs.append(contentsOf: paragraphs)
            }
        }
        return toAttributedString(from: allParagraphs, settings: settings)
    }

    /// Converts an array of `RichParagraph` models into a styled `NSAttributedString` preserving every attribute.
    public static func toAttributedString(
        from paragraphs: [RichParagraph],
        settings: AppSettings = AppSettings()
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        guard !paragraphs.isEmpty else { return result }

        for (pIndex, paragraph) in paragraphs.enumerated() {
            let paragraphStart = result.length
            let base = baseAttributes(
                for: paragraph.style,
                settings: settings,
                paragraphId: paragraph.id,
                isChecked: paragraph.isChecked,
                indentLevel: paragraph.indentLevel,
                isCollapsed: paragraph.isCollapsed,
                codeLanguage: paragraph.codeLanguage,
                alignment: paragraph.alignment,
                taskMeta: paragraph.style == .checklist ? paragraph.taskMeta : nil
            )

            let runs = paragraph.runs.isEmpty ? [TextRun(text: "")] : paragraph.runs
            for run in runs {
                if let latex = run.latexExpression, !latex.isEmpty, paragraph.style != .monostyled {
                    let latexAttr = makeInlineLaTeXAttributedString(
                        expression: latex,
                        paragraphStyle: paragraph.style,
                        paragraphBase: base,
                        settings: settings
                    )
                    result.append(latexAttr)
                    continue
                }
                let attrs = runAttributes(
                    for: run,
                    paragraphStyle: paragraph.style,
                    paragraphBase: base,
                    isChecked: paragraph.isChecked,
                    settings: settings
                )
                if !run.text.isEmpty {
                    // For expression runs like `15% of 3235 =` with `mathResult: "485.25"`, keep the expression
                    // clean and append a dedicated golden overlay span right after `=` so it displays inline
                    // and round-trips cleanly back into `run.mathResult` without mutating `run.text`.
                    let trimmed = run.text.trimmingCharacters(in: .whitespaces)
                    if let mathResult = run.mathResult, !mathResult.isEmpty, trimmed.hasSuffix("=") {
                        var exprAttrs = attrs
                        exprAttrs.removeValue(forKey: .aexusMathResult)
                        result.append(NSAttributedString(string: run.text, attributes: exprAttrs))

                        let overlayAttrs = mathOverlayAttributes(
                            result: mathResult,
                            paragraphBase: base,
                            paragraphStyle: paragraph.style,
                            settings: settings
                        )
                        result.append(NSAttributedString(string: " \(mathResult)", attributes: overlayAttrs))
                    } else {
                        result.append(NSAttributedString(string: run.text, attributes: attrs))
                    }
                }
            }

            let paragraphContentRange = NSRange(location: paragraphStart, length: result.length - paragraphStart)
            if paragraphContentRange.length > 0 {
                if paragraph.style == .monostyled {
                    applySyntaxHighlighting(to: result, range: paragraphContentRange, language: paragraph.codeLanguage)
                } else {
                    applyInlinePatternDecorations(
                        to: result,
                        range: paragraphContentRange,
                        isChecked: paragraph.style == .checklist && paragraph.isChecked,
                        settings: settings
                    )
                }
            }

            if pIndex < paragraphs.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: base))
            }
        }

        return result
    }

    public static func mathOverlayAttributes(
        result: String,
        paragraphBase: [NSAttributedString.Key: Any],
        paragraphStyle: ParagraphStyle,
        settings: AppSettings
    ) -> [NSAttributedString.Key: Any] {
        var attrs = paragraphBase
        let baseF = baseFont(for: paragraphStyle, settings: settings)
        let answerFont = NSFont.systemFont(ofSize: baseF.pointSize, weight: .semibold)
        attrs[.font] = answerFont
        attrs[.foregroundColor] = mathResultNSColor
        attrs[.aexusMathResult] = result
        attrs[.aexusMathResultOverlay] = true
        attrs.removeValue(forKey: .strikethroughStyle)
        attrs.removeValue(forKey: .underlineStyle)
        attrs.removeValue(forKey: .link)
        return attrs
    }

    // MARK: - NSAttributedString -> Model

    /// Losslessly parses a styled `NSAttributedString` back into `[RichParagraph]`.
    public static func toParagraphs(
        from attributedString: NSAttributedString,
        trailingParagraphAttributes: [NSAttributedString.Key: Any]? = nil
    ) -> [RichParagraph] {
        let nsString = attributedString.string as NSString
        let totalLength = nsString.length

        if totalLength == 0 {
            let meta = paragraphMetadata(from: trailingParagraphAttributes ?? [:])
            return [
                RichParagraph(
                    id: meta.id,
                    style: meta.style,
                    runs: [TextRun(text: "")],
                    isChecked: meta.style == .checklist ? meta.isChecked : false,
                    indentLevel: meta.indentLevel,
                    isCollapsed: (meta.style == .heading || meta.style == .subheading) ? meta.isCollapsed : false,
                    codeLanguage: meta.style == .monostyled ? meta.codeLanguage : nil,
                    alignment: meta.alignment,
                    taskMeta: meta.style == .checklist ? meta.taskMeta : nil
                )
            ]
        }

        var paragraphs: [RichParagraph] = []
        var location = 0

        while location <= totalLength {
            let remaining = NSRange(location: location, length: totalLength - location)
            let newlineRange = nsString.range(of: "\n", options: [], range: remaining)

            let contentRange: NSRange
            let fullRange: NSRange
            let nextLocation: Int

            if newlineRange.location != NSNotFound {
                contentRange = NSRange(location: location, length: newlineRange.location - location)
                fullRange = NSRange(location: location, length: newlineRange.location - location + 1)
                nextLocation = newlineRange.location + 1
            } else {
                contentRange = NSRange(location: location, length: totalLength - location)
                fullRange = contentRange
                nextLocation = totalLength + 1
            }

            let metaAttrs: [NSAttributedString.Key: Any]
            if fullRange.length > 0 {
                metaAttrs = attributedString.attributes(at: fullRange.location, effectiveRange: nil)
            } else if let trailingParagraphAttributes {
                metaAttrs = trailingParagraphAttributes
            } else if totalLength > 0 {
                // Inherit fallback style from previous newline if no trailing attributes given
                var fallback = attributedString.attributes(at: totalLength - 1, effectiveRange: nil)
                fallback[.aexusParagraphId] = UUID().uuidString
                metaAttrs = fallback
            } else {
                metaAttrs = [:]
            }

            let meta = paragraphMetadata(from: metaAttrs)
            var runs: [TextRun] = []

            if contentRange.length > 0 {
                attributedString.enumerateAttributes(in: contentRange, options: []) { attrs, spanRange, _ in
                    let text = nsString.substring(with: spanRange)
                    guard !text.isEmpty else { return }

                    // Fold inline Math Notes overlay back into preceding run's `mathResult`
                    if (attrs[.aexusMathResultOverlay] as? Bool) == true {
                        if let mathResult = attrs[.aexusMathResult] as? String, !mathResult.isEmpty {
                            if !runs.isEmpty {
                                runs[runs.count - 1].mathResult = mathResult
                            } else {
                                // Standalone copied overlay snippet should remain clean plain text rather than permanent golden math text
                                runs.append(TextRun(text: text))
                            }
                        }
                        return
                    }

                    // Preserve inline LaTeX attachments losslessly
                    if let latexExpr = (attrs[.aexusLatexExpression] as? String)
                        ?? (attrs[.attachment] as? LaTeXInlineAttachment)?.expression,
                       !latexExpr.isEmpty {
                        runs.append(TextRun(text: latexExpr, latexExpression: latexExpr))
                        return
                    }

                    let run = makeTextRun(text: text, attrs: attrs, paragraphStyle: meta.style, isChecked: meta.isChecked)
                    if let last = runs.last, canMergeRuns(last, run) {
                        runs[runs.count - 1].text += run.text
                    } else {
                        runs.append(run)
                    }
                }
            }

            if runs.isEmpty {
                runs = [TextRun(text: "")]
            }

            paragraphs.append(RichParagraph(
                id: meta.id,
                style: meta.style,
                runs: runs,
                isChecked: meta.style == .checklist ? meta.isChecked : false,
                indentLevel: meta.indentLevel,
                isCollapsed: (meta.style == .heading || meta.style == .subheading) ? meta.isCollapsed : false,
                codeLanguage: meta.style == .monostyled ? meta.codeLanguage : nil,
                alignment: meta.alignment,
                taskMeta: meta.style == .checklist ? meta.taskMeta : nil
            ))

            if nextLocation > totalLength {
                break
            }
            location = nextLocation
        }

        // Ensure unique paragraph IDs (e.g., after pressing Enter which clones paragraph attributes)
        var seenIds = Set<UUID>()
        for i in paragraphs.indices {
            if !seenIds.insert(paragraphs[i].id).inserted {
                paragraphs[i].id = UUID()
            }
        }

        return paragraphs
    }

    public static func toDocument(
        from attributedString: NSAttributedString,
        segmentId: UUID = UUID(),
        trailingParagraphAttributes: [NSAttributedString.Key: Any]? = nil
    ) -> NoteDocument {
        let paragraphs = toParagraphs(from: attributedString, trailingParagraphAttributes: trailingParagraphAttributes)
        return NoteDocument(
            schemaVersion: NoteDocument.currentSchemaVersion,
            segments: [.richText(id: segmentId, paragraphs: paragraphs)]
        )
    }

    // MARK: - Paragraph Layout Inspection

    static func paragraphInfo(
        in attributedString: NSAttributedString,
        at location: Int,
        trailingParagraphAttributes: [NSAttributedString.Key: Any]? = nil
    ) -> ParagraphLayoutInfo {
        let text = attributedString.string as NSString
        let length = text.length
        let caret = min(location, length)
        let previousNewline = text.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: caret))
        let start = previousNewline.location == NSNotFound ? 0 : NSMaxRange(previousNewline)
        let followingNewline = text.range(of: "\n", range: NSRange(location: caret, length: length - caret))
        let end = followingNewline.location == NSNotFound ? length : followingNewline.location
        let fullEnd = followingNewline.location == NSNotFound ? end : NSMaxRange(followingNewline)
        let index = text.substring(to: start).utf8.reduce(into: 0) { count, byte in
            if byte == 10 { count += 1 }
        }
        return paragraphInfo(
            in: attributedString,
            index: index,
            contentRange: NSRange(location: start, length: end - start),
            fullRange: NSRange(location: start, length: fullEnd - start),
            trailingParagraphAttributes: trailingParagraphAttributes
        )
    }

    /// Returns metadata and UTF-16 ranges for every paragraph in an `NSAttributedString`.
    public static func paragraphInfos(
        in attributedString: NSAttributedString,
        trailingParagraphAttributes: [NSAttributedString.Key: Any]? = nil
    ) -> [ParagraphLayoutInfo] {
        let nsString = attributedString.string as NSString
        let totalLength = nsString.length

        var result: [ParagraphLayoutInfo] = []
        var location = 0
        var idx = 0

        while location <= totalLength {
            let remaining = NSRange(location: location, length: totalLength - location)
            let newlineRange = nsString.range(of: "\n", options: [], range: remaining)

            let contentRange: NSRange
            let fullRange: NSRange
            let nextLocation: Int

            if newlineRange.location != NSNotFound {
                contentRange = NSRange(location: location, length: newlineRange.location - location)
                fullRange = NSRange(location: location, length: newlineRange.location - location + 1)
                nextLocation = newlineRange.location + 1
            } else {
                contentRange = NSRange(location: location, length: totalLength - location)
                fullRange = contentRange
                nextLocation = totalLength + 1
            }

            result.append(paragraphInfo(
                in: attributedString,
                index: idx,
                contentRange: contentRange,
                fullRange: fullRange,
                trailingParagraphAttributes: trailingParagraphAttributes
            ))

            idx += 1
            if nextLocation > totalLength {
                break
            }
            location = nextLocation
        }
        return result
    }

    private static func paragraphInfo(
        in attributedString: NSAttributedString,
        index: Int,
        contentRange: NSRange,
        fullRange: NSRange,
        trailingParagraphAttributes: [NSAttributedString.Key: Any]?
    ) -> ParagraphLayoutInfo {
        let attributes: [NSAttributedString.Key: Any]
        if fullRange.length > 0 {
            attributes = attributedString.attributes(at: fullRange.location, effectiveRange: nil)
        } else if let trailingParagraphAttributes {
            attributes = trailingParagraphAttributes
        } else if attributedString.length > 0 {
            attributes = attributedString.attributes(at: attributedString.length - 1, effectiveRange: nil)
        } else {
            attributes = [:]
        }
        let meta = paragraphMetadata(from: attributes)
        return ParagraphLayoutInfo(
            index: index,
            id: meta.id,
            style: meta.style,
            isChecked: meta.style == .checklist && meta.isChecked,
            indentLevel: meta.indentLevel,
            isCollapsed: (meta.style == .heading || meta.style == .subheading) && meta.isCollapsed,
            codeLanguage: meta.style == .monostyled ? meta.codeLanguage : nil,
            alignment: meta.alignment,
            taskMeta: meta.style == .checklist ? meta.taskMeta : nil,
            contentRange: contentRange,
            fullRange: fullRange
        )
    }

    // MARK: - Collapsible Heading Folding Helpers

    /// Hierarchy rank for heading styles (lower number = higher level).
    public static func headingLevel(for style: ParagraphStyle) -> Int? {
        switch style {
        case .title: return 1
        case .heading: return 2
        case .subheading: return 3
        default: return nil
        }
    }

    /// Computes indices of paragraphs hidden underneath collapsed `.heading` / `.subheading` sections.
    public static func hiddenParagraphIndices(in paragraphs: [RichParagraph]) -> Set<Int> {
        var hidden = Set<Int>()
        var collapsedLevel: Int?

        for (index, paragraph) in paragraphs.enumerated() {
            if let level = headingLevel(for: paragraph.style) {
                if let active = collapsedLevel, level <= active {
                    collapsedLevel = nil
                }
                if collapsedLevel != nil {
                    hidden.insert(index)
                } else if paragraph.isCollapsed && (paragraph.style == .heading || paragraph.style == .subheading) {
                    collapsedLevel = level
                }
            } else if collapsedLevel != nil {
                hidden.insert(index)
            }
        }
        return hidden
    }

    /// Computes UTF-16 character ranges hidden underneath collapsed headings in an `NSAttributedString`.
    public static func hiddenCharacterRanges(in attributedString: NSAttributedString) -> [NSRange] {
        var hasCollapsedHeading = false
        attributedString.enumerateAttribute(
            .aexusIsCollapsed, in: NSRange(location: 0, length: attributedString.length)
        ) { value, _, stop in
            if (value as? Bool) == true {
                hasCollapsedHeading = true
                stop.pointee = true
            }
        }
        guard hasCollapsedHeading else { return [] }

        let infos = paragraphInfos(in: attributedString)

        var collapsedLevel: Int?
        var hiddenRanges: [NSRange] = []

        for info in infos {
            var isHidden = false
            if let level = headingLevel(for: info.style) {
                if let active = collapsedLevel, level <= active {
                    collapsedLevel = nil
                }
                if collapsedLevel != nil {
                    isHidden = true
                } else if info.isCollapsed && (info.style == .heading || info.style == .subheading) {
                    collapsedLevel = level
                }
            } else if collapsedLevel != nil {
                isHidden = true
            }

            if isHidden && info.fullRange.length > 0 {
                if let last = hiddenRanges.last, NSMaxRange(last) == info.fullRange.location {
                    hiddenRanges[hiddenRanges.count - 1] = NSRange(
                        location: last.location,
                        length: last.length + info.fullRange.length
                    )
                } else {
                    hiddenRanges.append(info.fullRange)
                }
            }
        }
        return hiddenRanges
    }

    // MARK: - Checklist Auto-Sort Helper

    /// Stable-sorts checked `.checklist` paragraphs to the bottom of their contiguous checklist group(s).
    /// When `around` is supplied, only the contiguous checklist group containing `index` is sorted;
    /// when `nil`, every contiguous checklist group is sorted.
    public static func sortCheckedItemsToBottom(in paragraphs: [RichParagraph], around index: Int? = nil) -> [RichParagraph] {
        guard !paragraphs.isEmpty else { return paragraphs }
        var result = paragraphs

        if let index {
            guard paragraphs.indices.contains(index), paragraphs[index].style == .checklist else {
                return result
            }
            var start = index
            while start > 0 && result[start - 1].style == .checklist {
                start -= 1
            }
            var end = index
            while end + 1 < result.count && result[end + 1].style == .checklist {
                end += 1
            }
            let slice = result[start...end]
            let unchecked = slice.filter { !$0.isChecked }
            let checked = slice.filter { $0.isChecked }
            result.replaceSubrange(start...end, with: unchecked + checked)
            return result
        }

        var cursor = 0
        while cursor < result.count {
            if result[cursor].style == .checklist {
                let start = cursor
                while cursor < result.count && result[cursor].style == .checklist {
                    cursor += 1
                }
                let slice = result[start..<cursor]
                let unchecked = slice.filter { !$0.isChecked }
                let checked = slice.filter { $0.isChecked }
                result.replaceSubrange(start..<cursor, with: unchecked + checked)
            } else {
                cursor += 1
            }
        }
        return result
    }

    // MARK: - Private Helpers

    private struct ExtractedParagraphMeta {
        let id: UUID
        let style: ParagraphStyle
        let isChecked: Bool
        let indentLevel: Int
        let isCollapsed: Bool
        let codeLanguage: String?
        let alignment: ParagraphAlignment
        let taskMeta: TaskMetadata?
    }

    private static func paragraphMetadata(from attrs: [NSAttributedString.Key: Any]) -> ExtractedParagraphMeta {
        let id = (attrs[.aexusParagraphId] as? String).flatMap(UUID.init(uuidString:))
            ?? (attrs[.aexusChecklistItemId] as? String).flatMap(UUID.init(uuidString:))
            ?? UUID()
        let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
        let indentLevel = max(0, min((attrs[.aexusIndentLevel] as? Int) ?? 0, 6))
        let isCollapsed = (attrs[.aexusIsCollapsed] as? Bool) ?? false
        let codeLanguage = attrs[.aexusCodeLanguage] as? String
        let taskMeta: TaskMetadata? = style == .checklist
            ? decodeTaskMetadata(attrs[.aexusTaskMetadataJSON] as? String)
            : nil

        let alignment: ParagraphAlignment
        if let raw = attrs[.aexusParagraphAlignment] as? String, let parsed = ParagraphAlignment(rawValue: raw) {
            alignment = parsed
        } else if let pStyle = attrs[.paragraphStyle] as? NSParagraphStyle {
            switch pStyle.alignment {
            case .center: alignment = .center
            case .right: alignment = .trailing
            default: alignment = .leading
            }
        } else {
            alignment = .leading
        }

        return ExtractedParagraphMeta(
            id: id,
            style: style,
            isChecked: isChecked,
            indentLevel: indentLevel,
            isCollapsed: isCollapsed,
            codeLanguage: codeLanguage,
            alignment: alignment,
            taskMeta: taskMeta
        )
    }

    private static func makeTextRun(
        text: String,
        attrs: [NSAttributedString.Key: Any],
        paragraphStyle: ParagraphStyle,
        isChecked: Bool
    ) -> TextRun {
        let font = attrs[.font] as? NSFont
        let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []

        let isBold: Bool
        if let explicit = attrs[.aexusRunIsBold] as? Bool {
            isBold = explicit
        } else {
            isBold = traits.contains(.boldFontMask) && !defaultIsBold(for: paragraphStyle)
        }

        let isItalic: Bool
        if let explicit = attrs[.aexusRunIsItalic] as? Bool {
            isItalic = explicit
        } else {
            isItalic = traits.contains(.italicFontMask) && !defaultIsItalic(for: paragraphStyle)
        }

        let link: InlineLink? = (attrs[.aexusNoteLink] as? String).flatMap(decodeInlineLink) ?? {
            if let url = attrs[.link] as? URL, url.scheme != "aexus-wiki", url.scheme != "aexus-note" {
                return .url(url.absoluteString)
            }
            if let str = attrs[.link] as? String, !str.isEmpty,
               !str.hasPrefix("aexus-wiki:"), !str.hasPrefix("aexus-note:") {
                return .url(str)
            }
            return nil
        }()

        let isUnderline: Bool
        if let explicit = attrs[.aexusRunIsUnderline] as? Bool {
            isUnderline = explicit
        } else {
            let hasUnderlineAttr = ((attrs[.underlineStyle] as? Int) ?? 0) != 0
            isUnderline = hasUnderlineAttr && link == nil && attrs[.aexusWikiLinkTitle] == nil
        }

        let isStrikethrough: Bool
        if let explicit = attrs[.aexusRunIsStrikethrough] as? Bool {
            isStrikethrough = explicit
        } else {
            let hasStrikeAttr = ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0
            isStrikethrough = hasStrikeAttr && !(paragraphStyle == .checklist && isChecked)
        }

        let isInlineCode = (attrs[.aexusInlineCode] as? Bool) ?? false
        let highlight = (attrs[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:))
        let rawTextColorHex = attrs[.aexusTextColorHex] as? String
        let textColorHex = (rawTextColorHex?.isEmpty == false) ? rawTextColorHex : nil
        let fontSizeDelta: CGFloat
        if let d = attrs[.aexusFontSizeDelta] as? Double {
            fontSizeDelta = CGFloat(d)
        } else if let c = attrs[.aexusFontSizeDelta] as? CGFloat {
            fontSizeDelta = c
        } else {
            fontSizeDelta = 0
        }
        let tagName = attrs[.aexusTagName] as? String
        let mathResult = attrs[.aexusMathResult] as? String

        return TextRun(
            text: text,
            isBold: isBold,
            isItalic: isItalic,
            isUnderline: isUnderline,
            isStrikethrough: isStrikethrough,
            isInlineCode: isInlineCode,
            highlight: highlight,
            textColorHex: textColorHex,
            fontSizeDelta: fontSizeDelta,
            link: link,
            tagName: tagName,
            mathResult: mathResult
        )
    }

    private static func canMergeRuns(_ lhs: TextRun, _ rhs: TextRun) -> Bool {
        lhs.latexExpression == nil
            && rhs.latexExpression == nil
            && lhs.isBold == rhs.isBold
            && lhs.isItalic == rhs.isItalic
            && lhs.isUnderline == rhs.isUnderline
            && lhs.isStrikethrough == rhs.isStrikethrough
            && lhs.isInlineCode == rhs.isInlineCode
            && lhs.highlight == rhs.highlight
            && lhs.textColorHex == rhs.textColorHex
            && lhs.fontSizeDelta == rhs.fontSizeDelta
            && lhs.link == rhs.link
            && lhs.tagName == rhs.tagName
            && lhs.mathResult == rhs.mathResult
    }

}
