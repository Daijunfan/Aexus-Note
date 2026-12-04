import Foundation
import AppKit
import AexusCore

extension RichNoteConverter {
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
        let rawBody = max(11, settings.defaultFontSize > 0 ? settings.defaultFontSize : 15.5)
        return max(0.55, (rawBody / 15.5) * zoom)
    }

    public static func gutterMetrics(for settings: AppSettings) -> ParagraphGutterMetrics {
        let s = typographyScale(for: settings)
        let indentStep = max(14, (22.0 * s).rounded())
        let monostyledIndentStep = max(12, (18.0 * s).rounded())
        let checklistLeading = max(2, (4.0 * s).rounded())
        let checkboxSize = max(11, (15.5 * s).rounded())
        let markerGap = max(6, (8.5 * s).rounded())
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
        let rawBody = max(11, settings.defaultFontSize > 0 ? settings.defaultFontSize : 15.5)
        let bodySize = max(9.0, (rawBody * zoom * 2.0).rounded() / 2.0)
        let scale = (rawBody / 15.5) * zoom
        switch style {
        case .title:
            return NSFont.systemFont(ofSize: max(13.0, (25.0 * scale * 2.0).rounded() / 2.0), weight: .bold)
        case .heading:
            return NSFont.systemFont(ofSize: max(11.5, (20.0 * scale * 2.0).rounded() / 2.0), weight: .bold)
        case .subheading:
            return NSFont.systemFont(ofSize: max(10.0, (17.0 * scale * 2.0).rounded() / 2.0), weight: .semibold)
        case .body, .checklist, .bulletList, .dashedList, .numberedList:
            return NSFont.systemFont(ofSize: bodySize, weight: .regular)
        case .monostyled:
            let monoSize = max(8.5, (13.5 * scale * 2.0).rounded() / 2.0)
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

}
