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

    // MARK: - Typography & Paragraph Attributes

    /// Unified visual metrics shared by `NSParagraphStyle` indentation and `AppleNotesTextView` gutter drawing,
    /// guaranteeing list markers, checkboxes, quotes, and indents scale strictly proportionally at every zoom level.
    public struct ParagraphGutterMetrics: Equatable, Sendable {
        public let scale: CGFloat
        public let indentStep: CGFloat
        public let monostyledIndentStep: CGFloat
        public let checklistLeading: CGFloat
        public let checkboxSize: CGFloat
        public let markerGap: CGFloat
        public let checklistIndent: CGFloat
        public let bulletIndent: CGFloat
        public let numberedIndent: CGFloat
        public let blockQuoteIndent: CGFloat
        public let monostyledIndent: CGFloat
    }

    public static func typographyScale(for settings: AppSettings) -> CGFloat {
        let zoom = settings.clampedZoomScale
        let rawBody = max(11, settings.defaultFontSize > 0 ? settings.defaultFontSize : 18)
        return max(0.55, (rawBody / 15.0) * zoom)
    }

    public static func gutterMetrics(for settings: AppSettings) -> ParagraphGutterMetrics {
        let s = typographyScale(for: settings)
        let indentStep = max(14, (22.0 * s).rounded())
        let monostyledIndentStep = max(12, (18.0 * s).rounded())
        let checklistLeading = max(2, (4.0 * s).rounded())
        let checkboxSize = max(11, (16.0 * s).rounded())
        let markerGap = max(6, (9.0 * s).rounded())
        let checklistIndent = checklistLeading + checkboxSize + markerGap
        let bulletIndent = max(16, (24.0 * s).rounded())
        let numberedIndent = max(24, (36.0 * s).rounded())
        let blockQuoteIndent = max(12, (18.0 * s).rounded())
        let monostyledIndent = max(10, (14.0 * s).rounded())
        return ParagraphGutterMetrics(
            scale: s,
            indentStep: indentStep,
            monostyledIndentStep: monostyledIndentStep,
            checklistLeading: checklistLeading,
            checkboxSize: checkboxSize,
            markerGap: markerGap,
            checklistIndent: checklistIndent,
            bulletIndent: bulletIndent,
            numberedIndent: numberedIndent,
            blockQuoteIndent: blockQuoteIndent,
            monostyledIndent: monostyledIndent
        )
    }

    public static func baseFont(for style: ParagraphStyle, settings: AppSettings) -> NSFont {
        let zoom = settings.clampedZoomScale
        let rawBody = max(11, settings.defaultFontSize > 0 ? settings.defaultFontSize : 18)
        let bodySize = max(9.0, (rawBody * zoom * 2.0).rounded() / 2.0)
        let scale = (rawBody / 15.0) * zoom
        switch style {
        case .title:
            return NSFont.systemFont(ofSize: max(13.0, (26.0 * scale * 2.0).rounded() / 2.0), weight: .bold)
        case .heading:
            return NSFont.systemFont(ofSize: max(11.5, (20.0 * scale * 2.0).rounded() / 2.0), weight: .bold)
        case .subheading:
            return NSFont.systemFont(ofSize: max(10.0, (16.5 * scale * 2.0).rounded() / 2.0), weight: .semibold)
        case .body, .checklist, .bulletList, .dashedList, .numberedList:
            return NSFont.systemFont(ofSize: bodySize, weight: .regular)
        case .monostyled:
            let monoSize = max(8.5, (13.0 * scale * 2.0).rounded() / 2.0)
            return NSFont(name: "Menlo", size: monoSize) ?? NSFont.monospacedSystemFont(ofSize: monoSize, weight: .regular)
        case .blockQuote:
            let base = NSFont.systemFont(ofSize: bodySize, weight: .regular)
            return NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
        }
    }

    public static func defaultIsBold(for style: ParagraphStyle) -> Bool {
        style == .title || style == .heading
    }

    public static func defaultIsItalic(for style: ParagraphStyle) -> Bool {
        style == .blockQuote
    }

    // MARK: - TaskMetadata Encoding & Layout

    private static let taskMetaEncoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private static let taskMetaDecoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    public static func encodeTaskMetadata(_ meta: TaskMetadata?) -> String? {
        guard let meta else { return nil }
        guard let data = try? taskMetaEncoder.encode(meta) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decodeTaskMetadata(_ json: String?) -> TaskMetadata? {
        guard let json, !json.isEmpty, let data = json.data(using: .utf8) else { return nil }
        return try? taskMetaDecoder.decode(TaskMetadata.self, from: data)
    }

    /// Computes trailing horizontal width reserved for in-page task chips so text wraps cleanly without overlapping chips.
    public static func reservedTaskChipsWidth(
        for taskMeta: TaskMetadata?,
        settings: AppSettings = AppSettings()
    ) -> CGFloat {
        guard let taskMeta, taskMeta.hasVisibleChips else { return 0 }
        let s = min(1.35, max(0.85, typographyScale(for: settings)))
        var width: CGFloat = 24 * s // hover `⋯` trigger + breathing room
        let gap: CGFloat = 5 * s
        if taskMeta.isFlagged {
            width += 24 * s + gap
        }
        if let badge = taskMeta.priority.badgeSymbol {
            width += (16 + CGFloat(badge.count) * 5.5) * s + gap
        }
        if taskMeta.dueDate != nil {
            width += (taskMeta.hasTime ? 98 : 66) * s + gap
        }
        if taskMeta.categoryId != nil {
            width += 96 * s + gap
        }
        return min(280, max(56, width.rounded()))
    }

    public static func makeNSParagraphStyle(
        for style: ParagraphStyle,
        indentLevel: Int,
        alignment: ParagraphAlignment,
        settings: AppSettings = AppSettings(),
        taskMeta: TaskMetadata? = nil
    ) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        let clampedIndent = max(0, min(indentLevel, 6))
        let metrics = gutterMetrics(for: settings)
        let s = metrics.scale
        let indentStep = metrics.indentStep

        switch alignment {
        case .leading: p.alignment = .natural
        case .center: p.alignment = .center
        case .trailing: p.alignment = .right
        }

        switch style {
        case .title:
            p.paragraphSpacing = (8.0 * s).rounded()
            p.paragraphSpacingBefore = (2.0 * s).rounded()
            p.lineHeightMultiple = 1.06
            p.lineSpacing = max(2, (3.0 * s).rounded())
            p.firstLineHeadIndent = CGFloat(clampedIndent) * indentStep
            p.headIndent = CGFloat(clampedIndent) * indentStep
        case .heading:
            p.paragraphSpacing = (5.0 * s).rounded()
            p.paragraphSpacingBefore = (12.0 * s).rounded()
            p.lineHeightMultiple = 1.06
            p.lineSpacing = max(2, (3.0 * s).rounded())
            p.firstLineHeadIndent = CGFloat(clampedIndent) * indentStep
            p.headIndent = CGFloat(clampedIndent) * indentStep
        case .subheading:
            p.paragraphSpacing = (4.0 * s).rounded()
            p.paragraphSpacingBefore = (8.0 * s).rounded()
            p.lineHeightMultiple = 1.06
            p.lineSpacing = max(2, (3.0 * s).rounded())
            p.firstLineHeadIndent = CGFloat(clampedIndent) * indentStep
            p.headIndent = CGFloat(clampedIndent) * indentStep
        case .body:
            p.paragraphSpacing = (4.0 * s).rounded()
            p.paragraphSpacingBefore = 0
            p.lineHeightMultiple = 1.06
            p.lineSpacing = max(2, (4.0 * s).rounded())
            p.firstLineHeadIndent = CGFloat(clampedIndent) * indentStep
            p.headIndent = CGFloat(clampedIndent) * indentStep
        case .monostyled:
            p.paragraphSpacing = max(1, (2.0 * s).rounded())
            p.paragraphSpacingBefore = max(1, (2.0 * s).rounded())
            p.lineHeightMultiple = 1.08
            p.lineSpacing = max(2, (3.5 * s).rounded())
            let baseIndent = metrics.monostyledIndent + CGFloat(clampedIndent) * metrics.monostyledIndentStep
            p.firstLineHeadIndent = baseIndent
            p.headIndent = baseIndent
            p.tailIndent = -metrics.monostyledIndent
        case .blockQuote:
            p.paragraphSpacing = (6.0 * s).rounded()
            p.paragraphSpacingBefore = (4.0 * s).rounded()
            p.lineHeightMultiple = 1.06
            p.lineSpacing = max(2, (4.0 * s).rounded())
            let baseIndent = metrics.blockQuoteIndent + CGFloat(clampedIndent) * indentStep
            p.firstLineHeadIndent = baseIndent
            p.headIndent = baseIndent
        case .checklist:
            p.paragraphSpacing = (5.0 * s).rounded()
            p.paragraphSpacingBefore = max(1, (1.0 * s).rounded())
            p.lineHeightMultiple = 1.06
            p.lineSpacing = max(2, (4.0 * s).rounded())
            let baseIndent = metrics.checklistIndent + CGFloat(clampedIndent) * indentStep
            p.firstLineHeadIndent = baseIndent
            p.headIndent = baseIndent
            if let taskMeta, taskMeta.hasVisibleChips {
                p.tailIndent = -reservedTaskChipsWidth(for: taskMeta, settings: settings)
            }
        case .bulletList, .dashedList:
            p.paragraphSpacing = (4.0 * s).rounded()
            p.paragraphSpacingBefore = max(1, (1.0 * s).rounded())
            p.lineHeightMultiple = 1.06
            p.lineSpacing = max(2, (4.0 * s).rounded())
            let baseIndent = metrics.bulletIndent + CGFloat(clampedIndent) * indentStep
            p.firstLineHeadIndent = baseIndent
            p.headIndent = baseIndent
        case .numberedList:
            p.paragraphSpacing = (4.0 * s).rounded()
            p.paragraphSpacingBefore = max(1, (1.0 * s).rounded())
            p.lineHeightMultiple = 1.06
            p.lineSpacing = max(2, (4.0 * s).rounded())
            let baseIndent = metrics.numberedIndent + CGFloat(clampedIndent) * indentStep
            p.firstLineHeadIndent = baseIndent
            p.headIndent = baseIndent
        }

        return p
    }

    public static func baseAttributes(
        for style: ParagraphStyle,
        settings: AppSettings = AppSettings(),
        paragraphId: UUID = UUID(),
        isChecked: Bool = false,
        indentLevel: Int = 0,
        isCollapsed: Bool = false,
        codeLanguage: String? = nil,
        alignment: ParagraphAlignment = .leading,
        taskMeta: TaskMetadata? = nil
    ) -> [NSAttributedString.Key: Any] {
        let clampedIndent = max(0, min(indentLevel, 6))
        let effectiveTaskMeta = style == .checklist ? taskMeta : nil
        let font = baseFont(for: style, settings: settings)
        let nsParagraphStyle = makeNSParagraphStyle(
            for: style,
            indentLevel: clampedIndent,
            alignment: alignment,
            settings: settings,
            taskMeta: effectiveTaskMeta
        )

        let textColor: NSColor
        if style == .checklist && isChecked {
            textColor = .secondaryLabelColor
        } else if style == .blockQuote {
            textColor = .secondaryLabelColor
        } else {
            textColor = .labelColor
        }

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: nsParagraphStyle,
            .aexusParagraphStyle: style.rawValue,
            .aexusParagraphId: paragraphId.uuidString,
            .aexusIsChecked: style == .checklist ? isChecked : false,
            .aexusIndentLevel: clampedIndent,
            .aexusIsCollapsed: (style == .heading || style == .subheading) ? isCollapsed : false,
            .aexusParagraphAlignment: alignment.rawValue,
            .aexusRunIsBold: false,
            .aexusRunIsItalic: false,
            .aexusRunIsUnderline: false,
            .aexusRunIsStrikethrough: false,
            .aexusInlineCode: false
        ]

        if style == .checklist {
            attrs[.aexusChecklistItemId] = paragraphId.uuidString
            if let encodedMeta = encodeTaskMetadata(effectiveTaskMeta) {
                attrs[.aexusTaskMetadataJSON] = encodedMeta
            }
        }
        if let codeLanguage, !codeLanguage.isEmpty, style == .monostyled {
            attrs[.aexusCodeLanguage] = codeLanguage
        }
        if style == .checklist && isChecked {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attrs[.strikethroughColor] = NSColor.secondaryLabelColor
        }
        return attrs
    }

    public static func font(
        for run: TextRun,
        paragraphStyle: ParagraphStyle,
        settings: AppSettings
    ) -> NSFont {
        let base = baseFont(for: paragraphStyle, settings: settings)
        let scaledDelta = run.fontSizeDelta * settings.clampedZoomScale
        let targetSize = max(8, base.pointSize + scaledDelta)

        var workingFont: NSFont
        if run.isInlineCode && paragraphStyle != .monostyled {
            let codeSize = max(8.5, targetSize - max(1.0, settings.clampedZoomScale.rounded()))
            workingFont = NSFont(name: "Menlo", size: codeSize) ?? NSFont.monospacedSystemFont(ofSize: codeSize, weight: .regular)
        } else if run.fontSizeDelta != 0 {
            workingFont = NSFontManager.shared.convert(base, toSize: targetSize)
        } else {
            workingFont = base
        }

        if run.isBold || defaultIsBold(for: paragraphStyle) {
            workingFont = NSFontManager.shared.convert(workingFont, toHaveTrait: .boldFontMask)
        }
        if run.isItalic || defaultIsItalic(for: paragraphStyle) {
            workingFont = NSFontManager.shared.convert(workingFont, toHaveTrait: .italicFontMask)
        }
        if run.tagName != nil && !run.isBold && paragraphStyle != .title && paragraphStyle != .heading {
            workingFont = NSFont.systemFont(ofSize: targetSize, weight: .medium)
            if run.isItalic {
                workingFont = NSFontManager.shared.convert(workingFont, toHaveTrait: .italicFontMask)
            }
        }
        return workingFont
    }

    public static func runAttributes(
        for run: TextRun,
        paragraphStyle: ParagraphStyle,
        paragraphBase: [NSAttributedString.Key: Any],
        isChecked: Bool,
        settings: AppSettings
    ) -> [NSAttributedString.Key: Any] {
        var attrs = paragraphBase
        let golden = accentNSColor(from: settings)
        let defaultTextColor: NSColor = (paragraphStyle == .checklist && isChecked) || paragraphStyle == .blockQuote
            ? .secondaryLabelColor
            : .labelColor

        attrs[.font] = font(for: run, paragraphStyle: paragraphStyle, settings: settings)
        attrs[.foregroundColor] = defaultTextColor
        attrs[.aexusRunIsBold] = run.isBold
        attrs[.aexusRunIsItalic] = run.isItalic
        attrs[.aexusRunIsUnderline] = run.isUnderline
        attrs[.aexusRunIsStrikethrough] = run.isStrikethrough
        attrs[.aexusInlineCode] = run.isInlineCode

        if run.fontSizeDelta != 0 {
            attrs[.aexusFontSizeDelta] = Double(run.fontSizeDelta)
        } else {
            attrs.removeValue(forKey: .aexusFontSizeDelta)
        }

        if let hex = run.textColorHex, !hex.isEmpty {
            attrs[.aexusTextColorHex] = hex
            if let customColor = textNSColor(forHex: hex), !(paragraphStyle == .checklist && isChecked) {
                attrs[.foregroundColor] = customColor
            }
        } else {
            attrs.removeValue(forKey: .aexusTextColorHex)
        }

        if run.isUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        } else {
            attrs.removeValue(forKey: .underlineStyle)
        }

        if run.isStrikethrough || (paragraphStyle == .checklist && isChecked) {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            if paragraphStyle == .checklist && isChecked {
                attrs[.strikethroughColor] = NSColor.secondaryLabelColor
            }
        } else {
            attrs.removeValue(forKey: .strikethroughStyle)
        }

        // Always reset stale backgroundColor before applying inline-code or highlight background
        attrs.removeValue(forKey: .backgroundColor)

        if run.isInlineCode && paragraphStyle != .monostyled {
            attrs[.backgroundColor] = NSColor.quaternaryLabelColor.withAlphaComponent(0.32)
        }

        if let highlight = run.highlight {
            attrs[.aexusHighlightColor] = highlight.rawValue
            attrs[.backgroundColor] = highlightBackgroundNSColor(for: highlight)
            if !(paragraphStyle == .checklist && isChecked) && (run.textColorHex?.isEmpty ?? true) {
                attrs[.foregroundColor] = highlightForegroundNSColor(for: highlight)
            }
        } else {
            attrs.removeValue(forKey: .aexusHighlightColor)
        }

        if let tagName = run.tagName, !tagName.isEmpty {
            attrs[.aexusTagName] = tagName
            if !(paragraphStyle == .checklist && isChecked) {
                attrs[.foregroundColor] = golden
            }
        } else {
            attrs.removeValue(forKey: .aexusTagName)
        }

        if let link = run.link {
            attrs[.aexusNoteLink] = encodeInlineLink(link)
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attrs[.underlineColor] = golden.withAlphaComponent(0.75)
            attrs[.cursor] = NSCursor.pointingHand
            if !(paragraphStyle == .checklist && isChecked) {
                attrs[.foregroundColor] = golden
            }
            switch link {
            case .note(let noteId, _):
                attrs[.link] = URL(string: "aexus-note://\(noteId.uuidString)")
            case .url(let urlString):
                if let url = URL(string: urlString) {
                    attrs[.link] = url
                } else if let encoded = urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                          let url = URL(string: encoded) {
                    attrs[.link] = url
                }
            }
        } else {
            attrs.removeValue(forKey: .aexusNoteLink)
            attrs.removeValue(forKey: .link)
        }

        if let mathResult = run.mathResult, !mathResult.isEmpty {
            attrs[.aexusMathResult] = mathResult
            let trimmedText = run.text.trimmingCharacters(in: .whitespaces)
            // If this run IS the standalone math result text (not ending in `=`), style it golden directly.
            if !trimmedText.hasSuffix("=") {
                attrs[.foregroundColor] = mathResultNSColor
            }
        } else {
            attrs.removeValue(forKey: .aexusMathResult)
        }

        return attrs
    }

    /// Resolves whether dark ink polarity should be used for rasterized inline math attachments.
    public static func resolvesDarkAppearance(for settings: AppSettings) -> Bool {
        switch settings.appearance {
        case .dark: return true
        case .light: return false
        case .system:
            return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    /// Creates a styled baseline-aligned inline LaTeX `NSAttributedString` attachment run.
    public static func makeInlineLaTeXAttributedString(
        expression: String,
        paragraphStyle: ParagraphStyle,
        paragraphBase: [NSAttributedString.Key: Any],
        settings: AppSettings
    ) -> NSAttributedString {
        let baseFontSize = baseFont(for: paragraphStyle, settings: settings).pointSize
        let isDark = resolvesDarkAppearance(for: settings)
        let attachment = LaTeXInlineAttachment(
            expression: expression,
            fontSize: max(9.5, baseFontSize * 1.08),
            isDark: isDark
        )
        var attrs = paragraphBase
        attrs[.attachment] = attachment
        attrs[.aexusLatexExpression] = expression
        attrs[.cursor] = NSCursor.pointingHand
        attrs.removeValue(forKey: .link)
        attrs.removeValue(forKey: .aexusNoteLink)
        attrs.removeValue(forKey: .aexusMathResultOverlay)
        return NSAttributedString(string: "\u{FFFC}", attributes: attrs)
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

    /// Returns metadata and UTF-16 ranges for every paragraph in an `NSAttributedString`.
    public static func paragraphInfos(
        in attributedString: NSAttributedString,
        trailingParagraphAttributes: [NSAttributedString.Key: Any]? = nil
    ) -> [ParagraphLayoutInfo] {
        let nsString = attributedString.string as NSString
        let totalLength = nsString.length
        if totalLength == 0 {
            let meta = paragraphMetadata(from: trailingParagraphAttributes ?? [:])
            return [
                ParagraphLayoutInfo(
                    index: 0,
                    id: meta.id,
                    style: meta.style,
                    isChecked: meta.style == .checklist ? meta.isChecked : false,
                    indentLevel: meta.indentLevel,
                    isCollapsed: (meta.style == .heading || meta.style == .subheading) ? meta.isCollapsed : false,
                    codeLanguage: meta.style == .monostyled ? meta.codeLanguage : nil,
                    alignment: meta.alignment,
                    taskMeta: meta.style == .checklist ? meta.taskMeta : nil,
                    contentRange: NSRange(location: 0, length: 0),
                    fullRange: NSRange(location: 0, length: 0)
                )
            ]
        }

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

            let metaAttrs: [NSAttributedString.Key: Any]
            if fullRange.length > 0 {
                metaAttrs = attributedString.attributes(at: fullRange.location, effectiveRange: nil)
            } else if let trailingParagraphAttributes {
                metaAttrs = trailingParagraphAttributes
            } else {
                metaAttrs = attributedString.attributes(at: max(0, totalLength - 1), effectiveRange: nil)
            }
            let meta = paragraphMetadata(from: metaAttrs)

            result.append(ParagraphLayoutInfo(
                index: idx,
                id: meta.id,
                style: meta.style,
                isChecked: meta.style == .checklist ? meta.isChecked : false,
                indentLevel: meta.indentLevel,
                isCollapsed: (meta.style == .heading || meta.style == .subheading) ? meta.isCollapsed : false,
                codeLanguage: meta.style == .monostyled ? meta.codeLanguage : nil,
                alignment: meta.alignment,
                taskMeta: meta.style == .checklist ? meta.taskMeta : nil,
                contentRange: contentRange,
                fullRange: fullRange
            ))

            idx += 1
            if nextLocation > totalLength {
                break
            }
            location = nextLocation
        }
        return result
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
        let infos = paragraphInfos(in: attributedString)
        guard !infos.isEmpty else { return [] }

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

        // 3. Keywords
        let kwPattern = "\\b(?:" + family.keywords.joined(separator: "|") + ")\\b"
        let kwOptions: NSRegularExpression.Options = (family == .sql) ? [.caseInsensitive] : []
        if let kwRegex = try? NSRegularExpression(pattern: kwPattern, options: kwOptions) {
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
