import Foundation
import AppKit
import AexusCore

extension AppleNotesTextView {
    /// Computes a crisp insertion point rect tightly aligned to the active font's ascender/descender
    /// so `lineHeightMultiple` and `paragraphSpacing` never cause the caret to poke into or cover lines above/below.
    public func tightCaretRect(forProposedRect rect: NSRect) -> NSRect {
        let sel = selectedRange()
        let activeFont: NSFont
        let pStyle: NSParagraphStyle?
        if let storage = textStorage, storage.length > 0 {
            let sampleIdx = min(sel.location, storage.length - 1)
            if sel.location == storage.length && storage.string.hasSuffix("\n") {
                let trailingAttrs = effectiveTrailingParagraphAttributes
                activeFont = (trailingAttrs?[.font] as? NSFont)
                    ?? (typingAttributes[.font] as? NSFont)
                    ?? (storage.attribute(.font, at: sampleIdx, effectiveRange: nil) as? NSFont)
                    ?? RichNoteConverter.baseFont(for: .body, settings: settings)
                // TextKit 1 sizes extraLineFragmentRect using the trailing `\n`'s paragraphStyle
                pStyle = (storage.attribute(.paragraphStyle, at: sampleIdx, effectiveRange: nil) as? NSParagraphStyle)
                    ?? (trailingAttrs?[.paragraphStyle] as? NSParagraphStyle)
                    ?? (typingAttributes[.paragraphStyle] as? NSParagraphStyle)
            } else {
                activeFont = (storage.attribute(.font, at: sampleIdx, effectiveRange: nil) as? NSFont)
                    ?? (typingAttributes[.font] as? NSFont)
                    ?? RichNoteConverter.baseFont(for: .body, settings: settings)
                pStyle = (storage.attribute(.paragraphStyle, at: sampleIdx, effectiveRange: nil) as? NSParagraphStyle)
                    ?? (typingAttributes[.paragraphStyle] as? NSParagraphStyle)
            }
        } else {
            let trailingAttrs = effectiveTrailingParagraphAttributes
            activeFont = (trailingAttrs?[.font] as? NSFont)
                ?? (typingAttributes[.font] as? NSFont)
                ?? RichNoteConverter.baseFont(for: settings.newNoteStartsWith, settings: settings)
            pStyle = (trailingAttrs?[.paragraphStyle] as? NSParagraphStyle)
                ?? (typingAttributes[.paragraphStyle] as? NSParagraphStyle)
        }

        let ascender = abs(activeFont.ascender)
        let descender = abs(activeFont.descender)
        let desiredHeight = min(rect.height, ceil(ascender + descender + 3.0))

        // Determine exact baseline inside the proposed line fragment rect
        var baselineY: CGFloat? = nil
        if let layoutManager, let storage = textStorage, storage.length > 0, sel.location < storage.length {
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: sel.location)
            if glyphIndex < layoutManager.numberOfGlyphs {
                let loc = layoutManager.location(forGlyphAt: glyphIndex)
                if loc.y > 0 {
                    var eff = NSRange(location: 0, length: 0)
                    let frag = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &eff)
                    baselineY = textContainerOrigin.y + frag.minY + loc.y
                }
            }
        }

        let caretY: CGFloat
        if let baselineY {
            let rawTop = baselineY - ascender - 1.5
            caretY = max(rect.minY, min(rawTop, rect.maxY - desiredHeight))
        } else {
            let spacingBefore = pStyle?.paragraphSpacingBefore ?? 0
            let spacingAfter = pStyle?.paragraphSpacing ?? 0
            let usableHeight = max(desiredHeight, rect.height - spacingBefore - spacingAfter)
            let centeredTop = rect.minY + spacingBefore + max(0, (usableHeight - desiredHeight) * 0.5)
            caretY = max(rect.minY, min(centeredTop, rect.maxY - desiredHeight))
        }

        let caretWidth = max(rect.width, min(2.2, 1.8 * max(1.0, settings.clampedZoomScale * 0.8)))
        return NSRect(x: rect.minX, y: floor(caretY), width: caretWidth, height: max(10, ceil(desiredHeight)))
    }
    internal struct FirstLineMetrics {
        let lineRect: NSRect
        let baselineY: CGFloat
        let capMidY: CGFloat
        let font: NSFont
    }
    internal func checkboxRect(for info: ParagraphLayoutInfo, line: FirstLineMetrics, metrics: RichNoteConverter.ParagraphGutterMetrics) -> NSRect {
        let size = metrics.checkboxSize
        let x = textContainerOrigin.x + CGFloat(info.indentLevel) * metrics.indentStep + metrics.checklistLeading
        let y = line.capMidY - size * 0.5
        return NSRect(x: x, y: y, width: size, height: size)
    }

    internal func chevronRect(for info: ParagraphLayoutInfo, line: FirstLineMetrics, metrics: RichNoteConverter.ParagraphGutterMetrics) -> NSRect {
        let size = max(12.0, min(18.0, (15.0 * metrics.scale).rounded()))
        let x = max(2, textContainerOrigin.x - size - 3)
        let y = line.capMidY - size * 0.5
        return NSRect(x: x, y: y, width: size, height: size)
    }

    internal func drawCheckbox(for info: ParagraphLayoutInfo, line: FirstLineMetrics, accent: NSColor, metrics: RichNoteConverter.ParagraphGutterMetrics) {
        let rect = checkboxRect(for: info, line: line, metrics: metrics)
        let circle = NSBezierPath(ovalIn: rect)
        let meta = info.taskMeta
        let boundCategoryColor: NSColor? = meta?.categoryId
            .flatMap { taskCategoryById[$0] }
            .flatMap { RichNoteConverter.nsColor(fromHex: $0.colorHex) }

        if info.isChecked {
            (boundCategoryColor ?? accent).setFill()
            circle.fill()

            let s = rect.width / 16.0
            let check = NSBezierPath()
            check.move(to: NSPoint(x: rect.minX + 4.2 * s, y: rect.midY + 0.3 * s))
            check.line(to: NSPoint(x: rect.minX + 6.9 * s, y: rect.midY + 3.1 * s))
            check.line(to: NSPoint(x: rect.maxX - 3.8 * s, y: rect.minY + 4.8 * s))
            check.lineWidth = max(1.4, 1.85 * s)
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            NSColor.white.setStroke()
            check.stroke()
        } else {
            let ringColor: NSColor
            switch meta?.priority ?? .none {
            case .high:
                ringColor = RichNoteConverter.nsColor(fromHex: "#FF3B30") ?? .systemRed
            case .medium:
                ringColor = RichNoteConverter.nsColor(fromHex: "#FF9500") ?? .systemOrange
            case .low:
                ringColor = RichNoteConverter.nsColor(fromHex: "#007AFF") ?? .systemBlue
            case .none:
                if let boundCategoryColor {
                    ringColor = boundCategoryColor.withAlphaComponent(0.75)
                } else {
                    ringColor = NSColor.secondaryLabelColor.withAlphaComponent(0.65)
                }
            }
            ringColor.setStroke()
            circle.lineWidth = max(1.2, 1.5 * (rect.width / 16.0))
            circle.stroke()
        }
    }
    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .none
        return f
    }()

    private static let shortDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    private static let shortTimeOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private func formatTaskDueDate(_ date: Date, hasTime: Bool) -> String {
        let locale = Locale(identifier: L10n.effectiveLanguageCode)
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            if hasTime {
                Self.shortTimeOnlyFormatter.locale = locale
                let time = Self.shortTimeOnlyFormatter.string(from: date)
                return L10n.t("今天 \(time)", "Today \(time)")
            }
            return L10n.t("今天", "Today")
        }
        if cal.isDateInTomorrow(date) {
            if hasTime {
                Self.shortTimeOnlyFormatter.locale = locale
                let time = Self.shortTimeOnlyFormatter.string(from: date)
                return L10n.t("明天 \(time)", "Tomorrow \(time)")
            }
            return L10n.t("明天", "Tomorrow")
        }
        if hasTime {
            Self.shortDateTimeFormatter.locale = locale
            return Self.shortDateTimeFormatter.string(from: date)
        } else {
            Self.shortDateFormatter.locale = locale
            return Self.shortDateFormatter.string(from: date)
        }
    }

    internal func drawTaskChips(
        for info: ParagraphLayoutInfo,
        line: FirstLineMetrics,
        accent: NSColor,
        showInspectorTrigger: Bool
    ) -> [TaskChipHitRect] {
        let meta = info.taskMeta
        let hasChips = meta?.hasVisibleChips ?? false
        guard hasChips || showInspectorTrigger else { return [] }

        var hits: [TaskChipHitRect] = []
        let containerWidth = textContainer?.containerSize.width ?? bounds.width
        var cursorRightX = textContainerOrigin.x + containerWidth - 4
        let minLeftX = textContainerOrigin.x + 120
        let chipHeight: CGFloat = 18
        let chipY = line.capMidY - chipHeight * 0.5
        let chipRadius: CGFloat = 5
        let chipGap: CGFloat = 5
        let chipFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)

        // 1. Subtle `⋯` inspector trigger button (rightmost) when hovered or caret is on row
        if showInspectorTrigger {
            let btnWidth: CGFloat = 22
            let btnRect = NSRect(x: cursorRightX - btnWidth, y: chipY, width: btnWidth, height: chipHeight)
            if btnRect.minX >= minLeftX {
                let bgPath = NSBezierPath(roundedRect: btnRect, xRadius: chipRadius, yRadius: chipRadius)
                NSColor.quaternaryLabelColor.withAlphaComponent(0.35).setFill()
                bgPath.fill()
                let dots = "⋯" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
                let size = dots.size(withAttributes: attrs)
                dots.draw(
                    at: NSPoint(x: btnRect.midX - size.width * 0.5, y: btnRect.midY - size.height * 0.5),
                    withAttributes: attrs
                )
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .inspectorTrigger, rect: btnRect))
                cursorRightX = btnRect.minX - chipGap
            }
        }

        guard let meta else { return hits }

        // 2. Flag chip (orange `🚩`)
        if meta.isFlagged {
            let flagText = "🚩" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: chipFont]
            let size = flagText.size(withAttributes: attrs)
            let width = max(22, ceil(size.width + 8))
            let rect = NSRect(x: cursorRightX - width, y: chipY, width: width, height: chipHeight)
            if rect.minX >= minLeftX {
                let orange = NSColor.systemOrange
                let path = NSBezierPath(roundedRect: rect, xRadius: chipRadius, yRadius: chipRadius)
                orange.withAlphaComponent(0.16).setFill()
                path.fill()
                flagText.draw(
                    at: NSPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5),
                    withAttributes: attrs
                )
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .flag, rect: rect))
                cursorRightX = rect.minX - chipGap
            }
        }

        // 3. Priority badge (`!`, `!!`, `!!!`)
        if let symbol = meta.priority.badgeSymbol {
            let tint = RichNoteConverter.nsColor(fromHex: meta.priority.colorHex) ?? .systemBlue
            let label = symbol as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .bold),
                .foregroundColor: tint
            ]
            let size = label.size(withAttributes: attrs)
            let width = max(20, ceil(size.width + 10))
            let rect = NSRect(x: cursorRightX - width, y: chipY, width: width, height: chipHeight)
            if rect.minX >= minLeftX {
                let path = NSBezierPath(roundedRect: rect, xRadius: chipRadius, yRadius: chipRadius)
                tint.withAlphaComponent(0.15).setFill()
                path.fill()
                label.draw(
                    at: NSPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5),
                    withAttributes: attrs
                )
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .priority, rect: rect))
                cursorRightX = rect.minX - chipGap
            }
        }

        // 4. Due date chip (red tint if overdue & unchecked)
        if let dueDate = meta.dueDate {
            let now = Date()
            let isOverdue: Bool
            if info.isChecked {
                isOverdue = false
            } else if meta.hasTime {
                isOverdue = dueDate < now
            } else {
                isOverdue = Calendar.current.startOfDay(for: dueDate) < Calendar.current.startOfDay(for: now)
            }
            let tint: NSColor = isOverdue ? (RichNoteConverter.nsColor(fromHex: "#FF3B30") ?? .systemRed) : .secondaryLabelColor
            let text = formatTaskDueDate(dueDate, hasTime: meta.hasTime) as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: chipFont,
                .foregroundColor: tint
            ]
            let size = text.size(withAttributes: attrs)
            let width = ceil(size.width + 12)
            let rect = NSRect(x: cursorRightX - width, y: chipY, width: width, height: chipHeight)
            if rect.minX >= minLeftX {
                let path = NSBezierPath(roundedRect: rect, xRadius: chipRadius, yRadius: chipRadius)
                (isOverdue ? tint.withAlphaComponent(0.14) : NSColor.quaternaryLabelColor.withAlphaComponent(0.35)).setFill()
                path.fill()
                text.draw(
                    at: NSPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5),
                    withAttributes: attrs
                )
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .dueDate, rect: rect))
                cursorRightX = rect.minX - chipGap
            }
        }

        // 5. Category chip (`[● Name]` in category color)
        if let catId = meta.categoryId, let category = taskCategoryById[catId] {
            let tint = RichNoteConverter.nsColor(fromHex: category.colorHex) ?? accent
            let nameStr = category.name as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: chipFont,
                .foregroundColor: tint
            ]
            let textSize = nameStr.size(withAttributes: attrs)
            let dotSize: CGFloat = 6
            let width = min(140, ceil(dotSize + 5 + textSize.width + 12))
            let rect = NSRect(x: cursorRightX - width, y: chipY, width: width, height: chipHeight)
            if rect.minX >= minLeftX {
                let path = NSBezierPath(roundedRect: rect, xRadius: chipRadius, yRadius: chipRadius)
                tint.withAlphaComponent(0.14).setFill()
                path.fill()

                let dotRect = NSRect(x: rect.minX + 6, y: rect.midY - dotSize * 0.5, width: dotSize, height: dotSize)
                tint.setFill()
                NSBezierPath(ovalIn: dotRect).fill()

                let maxTextWidth = rect.width - (dotSize + 15)
                let drawRect = NSRect(
                    x: dotRect.maxX + 4,
                    y: rect.midY - textSize.height * 0.5,
                    width: max(8, maxTextWidth),
                    height: textSize.height
                )
                nameStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
                hits.append(TaskChipHitRect(paragraphId: info.id, kind: .category, rect: rect))
                cursorRightX = rect.minX - chipGap
            }
        }

        return hits
    }

    internal func drawHeadingChevron(for info: ParagraphLayoutInfo, line: FirstLineMetrics, accent: NSColor, metrics: RichNoteConverter.ParagraphGutterMetrics) {
        let rect = chevronRect(for: info, line: line, metrics: metrics)
        let isHovered = hoveredChevronParagraphIndex == info.index
        let color: NSColor = info.isCollapsed
            ? accent
            : (isHovered ? NSColor.labelColor : NSColor.tertiaryLabelColor)

        let s = rect.width / 16.0
        let path = NSBezierPath()
        let cx = rect.midX
        let cy = rect.midY
        if info.isCollapsed {
            // Right-pointing chevron `›`
            path.move(to: NSPoint(x: cx - 2.2 * s, y: cy - 4.0 * s))
            path.line(to: NSPoint(x: cx + 2.5 * s, y: cy))
            path.line(to: NSPoint(x: cx - 2.2 * s, y: cy + 4.0 * s))
        } else {
            // Down-pointing chevron `⌄`
            path.move(to: NSPoint(x: cx - 4.0 * s, y: cy - 2.0 * s))
            path.line(to: NSPoint(x: cx, y: cy + 2.5 * s))
            path.line(to: NSPoint(x: cx + 4.0 * s, y: cy - 2.0 * s))
        }
        path.lineWidth = max(1.3, 1.65 * s)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()

        // Draw subtle `···` badge after collapsed heading line
        if info.isCollapsed, let layoutManager, let textContainer, info.contentRange.length > 0 {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: info.contentRange, actualCharacterRange: nil)
            if glyphRange.length > 0 {
                let textBounds = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                    .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                let badge = "•••" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: max(9, 10 * min(1.4, metrics.scale)), weight: .bold),
                    .foregroundColor: accent
                ]
                let bSize = badge.size(withAttributes: attrs)
                let pillRect = NSRect(
                    x: textBounds.maxX + 8,
                    y: line.capMidY - (bSize.height + 4) / 2,
                    width: bSize.width + 10,
                    height: bSize.height + 4
                )
                let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)
                accent.withAlphaComponent(0.15).setFill()
                pillPath.fill()
                badge.draw(at: NSPoint(x: pillRect.minX + 5, y: pillRect.minY + 2), withAttributes: attrs)
            }
        }
    }

    internal func firstLineMetrics(for info: ParagraphLayoutInfo) -> FirstLineMetrics? {
        guard let layoutManager, let textContainer, let storage = textStorage else { return nil }
        guard !isParagraphHidden(info) else { return nil }
        let origin = textContainerOrigin
        let font = RichNoteConverter.baseFont(for: info.style, settings: settings)

        if info.fullRange.length == 0 {
            let extra = layoutManager.extraLineFragmentRect
            let rect: NSRect
            if extra.height > 0 {
                rect = extra.offsetBy(dx: origin.x, dy: origin.y)
            } else {
                let h = font.pointSize * 1.35
                rect = NSRect(x: origin.x, y: origin.y, width: max(100, textContainer.containerSize.width), height: h)
            }
            let pStyle = (effectiveTrailingParagraphAttributes?[.paragraphStyle] as? NSParagraphStyle)
                ?? (typingAttributes[.paragraphStyle] as? NSParagraphStyle)
            let spacingBefore = pStyle?.paragraphSpacingBefore ?? 0
            let baselineY = rect.minY + spacingBefore + font.ascender
            return FirstLineMetrics(
                lineRect: rect,
                baselineY: baselineY,
                capMidY: baselineY - font.capHeight * 0.5,
                font: font
            )
        }

        guard info.fullRange.location < storage.length else { return nil }
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: info.fullRange.location)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        var effective = NSRange(location: 0, length: 0)
        let rawRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effective)
        guard rawRect.height > 0 else { return nil }
        let rect = rawRect.offsetBy(dx: origin.x, dy: origin.y)

        let glyphLoc = layoutManager.location(forGlyphAt: glyphIndex)
        let baselineY: CGFloat
        if glyphLoc.y > 0 {
            baselineY = rect.minY + glyphLoc.y
        } else {
            let pStyle = storage.attribute(.paragraphStyle, at: info.fullRange.location, effectiveRange: nil) as? NSParagraphStyle
            let spacingBefore = pStyle?.paragraphSpacingBefore ?? 0
            baselineY = rect.minY + spacingBefore + font.ascender
        }
        return FirstLineMetrics(
            lineRect: rect,
            baselineY: baselineY,
            capMidY: baselineY - font.capHeight * 0.5,
            font: font
        )
    }

    private func firstLineRect(for info: ParagraphLayoutInfo) -> NSRect? {
        firstLineMetrics(for: info)?.lineRect
    }

    internal func boundingBlockRect(from first: ParagraphLayoutInfo, to last: ParagraphLayoutInfo) -> NSRect? {
        guard let layoutManager, let storage = textStorage else { return nil }
        guard let startRect = firstLineRect(for: first) else { return nil }
        let endRect: NSRect
        if last.fullRange.length > 0 && last.fullRange.location < storage.length {
            let lastCharIdx = max(last.fullRange.location, min(NSMaxRange(last.contentRange) - 1, storage.length - 1))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: max(0, lastCharIdx))
            if glyphIndex < layoutManager.numberOfGlyphs {
                var effective = NSRange(location: 0, length: 0)
                let lr = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &effective)
                endRect = lr.height > 0 ? lr.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) : startRect
            } else {
                endRect = startRect
            }
        } else {
            endRect = firstLineRect(for: last) ?? startRect
        }
        return startRect.union(endRect)
    }
}
