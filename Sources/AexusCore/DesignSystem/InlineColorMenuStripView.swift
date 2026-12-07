#if canImport(AppKit)
import AppKit
import Foundation

// MARK: - Inline Format Action Identifiers

public enum InlineTextFormatAction: String, CaseIterable, Sendable {
    case bold
    case italic
    case underline
    case strikethrough
    case inlineCode
    case clearFormatting
}

// MARK: - 1. Inline Format Strip (`NSMenuItem.view`)

/// Sleek horizontal 1-click formatting bar (`B` `I` `U` `S` `</>` `Tx`) embedded directly inside a macOS `NSMenu`.
public final class AexusInlineFormatMenuView: NSView {
    private let activeActions: Set<InlineTextFormatAction>
    private let onSelect: (InlineTextFormatAction) -> Void
    private var hoveredIndex: Int? = nil
    private var buttonRects: [CGRect] = []
    private var trackingAreaRef: NSTrackingArea?

    private let items: [(action: InlineTextFormatAction, label: String, tooltip: String)] = [
        (.bold, "B", L10n.t("粗体 (⌘B)", "Bold (⌘B)")),
        (.italic, "I", L10n.t("斜体 (⌘I)", "Italic (⌘I)")),
        (.underline, "U", L10n.t("下划线 (⌘U)", "Underline (⌘U)")),
        (.strikethrough, "S", L10n.t("删除线 (⇧⌘X)", "Strikethrough (⇧⌘X)")),
        (.inlineCode, "</>", L10n.t("行内代码 (⌘E)", "Inline Code (⌘E)")),
        (.clearFormatting, "Tx", L10n.t("清除格式", "Clear Formatting"))
    ]

    public init(
        activeActions: Set<InlineTextFormatAction> = [],
        width: CGFloat = 286,
        onSelect: @escaping (InlineTextFormatAction) -> Void
    ) {
        self.activeActions = activeActions
        self.onSelect = onSelect
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 34))
        recomputeLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func recomputeLayout() {
        let horizontalInset: CGFloat = 14
        let spacing: CGFloat = 5
        let count = CGFloat(items.count)
        let totalSpacing = spacing * (count - 1)
        let btnW = floor((bounds.width - horizontalInset * 2 - totalSpacing) / count)
        let btnH: CGFloat = 24
        let y = floor((bounds.height - btnH) / 2)

        buttonRects = (0..<items.count).map { idx in
            CGRect(
                x: horizontalInset + CGFloat(idx) * (btnW + spacing),
                y: y,
                width: btnW,
                height: btnH
            )
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        for (idx, item) in items.enumerated() {
            let rect = buttonRects[idx]
            let isActive = activeActions.contains(item.action)
            let isHovered = hoveredIndex == idx

            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            if isActive {
                NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.34 : 0.18).setFill()
                path.fill()
                NSColor.controlAccentColor.withAlphaComponent(0.55).setStroke()
                path.lineWidth = 0.85
                path.stroke()
            } else if isHovered {
                (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08)).setFill()
                path.fill()
            } else {
                (isDark ? NSColor.white.withAlphaComponent(0.05) : NSColor.black.withAlphaComponent(0.035)).setFill()
                path.fill()
            }

            let fgColor: NSColor = isActive ? NSColor.controlAccentColor : NSColor.labelColor
            let font: NSFont
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: fgColor]
            switch item.action {
            case .bold:
                font = .systemFont(ofSize: 12.5, weight: .bold)
            case .italic:
                let base = NSFont.systemFont(ofSize: 12.5, weight: .medium)
                font = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
            case .underline:
                font = .systemFont(ofSize: 12.5, weight: .medium)
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            case .strikethrough:
                font = .systemFont(ofSize: 12.5, weight: .medium)
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            case .inlineCode:
                font = .monospacedSystemFont(ofSize: 10.5, weight: .semibold)
            case .clearFormatting:
                font = .systemFont(ofSize: 11.5, weight: .medium)
                attrs[.foregroundColor] = NSColor.secondaryLabelColor
            }
            attrs[.font] = font

            let str = NSAttributedString(string: item.label, attributes: attrs)
            let size = str.size()
            let drawPt = CGPoint(
                x: rect.midX - size.width / 2,
                y: rect.midY - size.height / 2
            )
            str.draw(at: drawPt)
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let next = buttonRects.firstIndex(where: { $0.contains(pt) })
        if next != hoveredIndex {
            hoveredIndex = next
            toolTip = next.map { items[$0].tooltip }
            needsDisplay = true
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if hoveredIndex != nil {
            hoveredIndex = nil
            toolTip = nil
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = buttonRects.firstIndex(where: { $0.contains(pt) }) else { return }
        let action = items[idx].action
        enclosingMenuItem?.menu?.cancelTracking()
        onSelect(action)
    }
}

// MARK: - 2. Inline Smart Color Swatch Strip (`NSMenuItem.view`)

/// Commercial-grade horizontal color swatch bar embedded directly inside `NSMenu`:
/// - Leading Reset (`⊘`) dot
/// - Smart Frecency + Pinned circular color dots (right-click or ⌥-click any dot to Pin/Unpin!)
/// - Smooth horizontal drag-to-reorder right inside the open menu!
/// - Trailing Rainbow Universal Color Wheel (`万能色`) opening macOS `NSColorPanel`!
public final class AexusInlineColorStripMenuView: NSView {
    private let title: String
    private let kind: SmartColorPaletteKind
    private let activeHex: String?
    private let onPickColor: (String?) -> Void
    private let onOpenUniversalPicker: () -> Void

    private var swatches: [SmartColorSwatch] = []
    private var resetRect: CGRect = .zero
    private var swatchRects: [CGRect] = []
    private var rainbowRect: CGRect = .zero

    private var hoveredSlot: Slot? = nil
    private var draggingHex: String? = nil
    private var dragStartPoint: CGPoint = .zero
    private var dragCurrentPoint: CGPoint = .zero
    private var dragPreviewIndex: Int? = nil
    private var didDragMove: Bool = false
    private var trackingAreaRef: NSTrackingArea?

    private enum Slot: Equatable {
        case reset
        case swatch(Int)
        case rainbow
    }

    public init(
        title: String,
        kind: SmartColorPaletteKind,
        activeHex: String?,
        width: CGFloat = 286,
        onPickColor: @escaping (String?) -> Void,
        onOpenUniversalPicker: @escaping () -> Void
    ) {
        self.title = title
        self.kind = kind
        self.activeHex = activeHex.map { SmartColorPaletteStore.normalizeHex($0) }
        self.onPickColor = onPickColor
        self.onOpenUniversalPicker = onOpenUniversalPicker
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 50))
        reloadSwatches()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }

    private func reloadSwatches() {
        swatches = SmartColorPaletteStore.shared.orderedStripSwatches(for: kind)
        recomputeRects()
        needsDisplay = true
    }

    private func recomputeRects() {
        let insetX: CGFloat = 14
        let dotSize: CGFloat = 17
        let y: CGFloat = 25
        let totalSlots = 1 + swatches.count + 1 // reset + swatches + rainbow
        let availW = bounds.width - insetX * 2
        let spacing = totalSlots > 1
            ? min(6.5, max(2.5, (availW - CGFloat(totalSlots) * dotSize) / CGFloat(totalSlots - 1)))
            : 0

        resetRect = CGRect(x: insetX, y: y, width: dotSize, height: dotSize)
        swatchRects = (0..<swatches.count).map { i in
            CGRect(
                x: insetX + CGFloat(i + 1) * (dotSize + spacing),
                y: y,
                width: dotSize,
                height: dotSize
            )
        }
        rainbowRect = CGRect(
            x: insetX + CGFloat(swatches.count + 1) * (dotSize + spacing),
            y: y,
            width: dotSize,
            height: dotSize
        )
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        // 1. Header Row (Title + Subtle Hint)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        NSAttributedString(string: title, attributes: titleAttrs)
            .draw(at: CGPoint(x: 14, y: 5))

        let hintText = L10n.t("右键固定 · 拖拽排序", "Right-click pin · Drag")
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let hintStr = NSAttributedString(string: hintText, attributes: hintAttrs)
        hintStr.draw(at: CGPoint(x: bounds.width - 14 - hintStr.size().width, y: 6.5))

        // 2. Leading Reset (Default) Dot
        drawResetDot(in: resetRect, isActive: activeHex == nil, isHovered: hoveredSlot == .reset, isDark: isDark)

        // 3. Smart Swatch Dots
        for (idx, swatch) in swatches.enumerated() {
            let rect = swatchRects[idx]
            let isBeingDragged = (draggingHex == swatch.hex && didDragMove)
            let isActive = (activeHex == swatch.hex)
            let isHovered = (hoveredSlot == .swatch(idx))

            if isBeingDragged {
                // Draw subtle ghost slot
                let ghost = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
                NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
                ghost.fill()
            } else {
                drawColorDot(
                    hex: swatch.hex,
                    in: rect,
                    isActive: isActive,
                    isHovered: isHovered,
                    isPinned: swatch.isPinned,
                    isDark: isDark
                )
            }
        }

        // Draw insertion indicator during drag-reorder
        if didDragMove, let targetIdx = dragPreviewIndex, targetIdx < swatchRects.count {
            let targetRect = swatchRects[targetIdx]
            let bar = NSBezierPath(roundedRect: CGRect(x: targetRect.minX - 2.5, y: targetRect.minY - 2, width: 2, height: targetRect.height + 4), xRadius: 1, yRadius: 1)
            NSColor.controlAccentColor.setFill()
            bar.fill()
        }

        // 4. Trailing Universal Rainbow Color Wheel ("万能色")
        drawRainbowWheelDot(in: rainbowRect, isHovered: hoveredSlot == .rainbow, isDark: isDark)

        // 5. Floating Dragged Dot on Top
        if didDragMove, let hex = draggingHex {
            let floatingRect = CGRect(
                x: dragCurrentPoint.x - 9.5,
                y: resetRect.midY - 9.5,
                width: 19,
                height: 19
            )
            drawColorDot(hex: hex, in: floatingRect, isActive: true, isHovered: true, isPinned: false, isDark: isDark)
        }
    }

    private func drawResetDot(in rect: CGRect, isActive: Bool, isHovered: Bool, isDark: Bool) {
        let drawRect = isHovered ? rect.insetBy(dx: -1.2, dy: -1.2) : rect
        let bg = NSBezierPath(ovalIn: drawRect)
        (isDark ? NSColor.white.withAlphaComponent(0.10) : NSColor.black.withAlphaComponent(0.05)).setFill()
        bg.fill()

        (isActive ? NSColor.controlAccentColor : (isDark ? NSColor.white.withAlphaComponent(0.28) : NSColor.black.withAlphaComponent(0.22))).setStroke()
        bg.lineWidth = isActive ? 1.8 : 1.0
        bg.stroke()

        // Diagonal slash
        let slash = NSBezierPath()
        let inset = drawRect.insetBy(dx: 4.2, dy: 4.2)
        slash.move(to: CGPoint(x: inset.minX, y: inset.maxY))
        slash.line(to: CGPoint(x: inset.maxX, y: inset.minY))
        NSColor.systemRed.withAlphaComponent(0.85).setStroke()
        slash.lineWidth = 1.4
        slash.lineCapStyle = .round
        slash.stroke()
    }

    private func drawColorDot(
        hex: String,
        in rect: CGRect,
        isActive: Bool,
        isHovered: Bool,
        isPinned: Bool,
        isDark: Bool
    ) {
        let drawRect = isHovered ? rect.insetBy(dx: -1.3, dy: -1.3) : rect
        let fillColor = Self.nsColor(fromHex: hex)
        let circle = NSBezierPath(ovalIn: drawRect)
        fillColor.setFill()
        circle.fill()

        // Crisp subtle rim for contrast
        let rimColor: NSColor = isActive
            ? NSColor.controlAccentColor
            : (isDark ? NSColor.white.withAlphaComponent(0.26) : NSColor.black.withAlphaComponent(0.16))
        rimColor.setStroke()
        circle.lineWidth = isActive ? 2.0 : 0.85
        circle.stroke()

        if isActive {
            let innerRing = NSBezierPath(ovalIn: drawRect.insetBy(dx: 2.0, dy: 2.0))
            NSColor.white.withAlphaComponent(0.9).setStroke()
            innerRing.lineWidth = 1.2
            innerRing.stroke()
        }

        // Tiny pin indicator badge at top-right when pinned
        if isPinned {
            let pinSize: CGFloat = 6.0
            let pinRect = CGRect(
                x: drawRect.maxX - pinSize + 1.5,
                y: drawRect.minY - 1.5,
                width: pinSize,
                height: pinSize
            )
            let pinBg = NSBezierPath(ovalIn: pinRect)
            NSColor.systemOrange.setFill()
            pinBg.fill()
            (isDark ? NSColor.black : NSColor.white).setStroke()
            pinBg.lineWidth = 1.1
            pinBg.stroke()
        }
    }

    private func drawRainbowWheelDot(in rect: CGRect, isHovered: Bool, isDark: Bool) {
        let drawRect = isHovered ? rect.insetBy(dx: -1.3, dy: -1.3) : rect
        let center = CGPoint(x: drawRect.midX, y: drawRect.midY)
        let radius = drawRect.width / 2

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: drawRect).addClip()
        let segments = 24
        for i in 0..<segments {
            let startDeg = CGFloat(i) * (360.0 / CGFloat(segments))
            let endDeg = CGFloat(i + 1) * (360.0 / CGFloat(segments)) + 1.0
            let hue = CGFloat(i) / CGFloat(segments)
            let segPath = NSBezierPath()
            segPath.move(to: center)
            segPath.appendArc(withCenter: center, radius: radius + 1, startAngle: startDeg, endAngle: endDeg, clockwise: false)
            segPath.close()
            NSColor(hue: hue, saturation: 0.88, brightness: 0.96, alpha: 1.0).setFill()
            segPath.fill()
        }
        // Clean white center dot for jewel-like Apple color wheel look
        let inner = NSBezierPath(ovalIn: drawRect.insetBy(dx: 5.5, dy: 5.5))
        NSColor.white.withAlphaComponent(0.92).setFill()
        inner.fill()
        NSGraphicsContext.restoreGraphicsState()

        let rim = NSBezierPath(ovalIn: drawRect)
        (isDark ? NSColor.white.withAlphaComponent(0.35) : NSColor.black.withAlphaComponent(0.18)).setStroke()
        rim.lineWidth = 0.9
        rim.stroke()
    }

    // MARK: - Mouse Interaction (Click, Right-Click Pin, Drag-to-Reorder)

    private func slot(at point: CGPoint) -> Slot? {
        if resetRect.insetBy(dx: -2, dy: -4).contains(point) { return .reset }
        if rainbowRect.insetBy(dx: -2, dy: -4).contains(point) { return .rainbow }
        for (idx, rect) in swatchRects.enumerated() {
            if rect.insetBy(dx: -2, dy: -4).contains(point) {
                return .swatch(idx)
            }
        }
        return nil
    }

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let next = slot(at: pt)
        if next != hoveredSlot {
            hoveredSlot = next
            updateTooltip(for: next)
            needsDisplay = true
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if hoveredSlot != nil {
            hoveredSlot = nil
            toolTip = nil
            needsDisplay = true
        }
    }

    private func updateTooltip(for slot: Slot?) {
        switch slot {
        case .reset:
            toolTip = L10n.t("恢复默认颜色", "Reset to Default")
        case .rainbow:
            toolTip = L10n.t("万能取色器（自选任意颜色并自动记忆）", "Universal Color Picker (remembers custom colors)")
        case .swatch(let idx) where idx < swatches.count:
            let s = swatches[idx]
            let pinHint = s.isPinned
                ? L10n.t("已固定 · 右键取消固定 · 拖拽排序", "Pinned · Right-click to unpin · Drag to reorder")
                : L10n.t("右键固定 · 拖拽排序", "Right-click to pin · Drag to reorder")
            toolTip = "\(s.name) (\(s.hex)) · \(pinHint)"
        default:
            toolTip = nil
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if case .swatch(let idx) = slot(at: pt), idx < swatches.count {
            let hex = swatches[idx].hex
            SmartColorPaletteStore.shared.togglePin(hex: hex, for: kind)
            reloadSwatches()
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        dragStartPoint = pt
        dragCurrentPoint = pt
        didDragMove = false
        dragPreviewIndex = nil
        draggingHex = nil

        if case .swatch(let idx) = slot(at: pt), idx < swatches.count {
            // Option-click also toggles pin for trackpad convenience
            if event.modifierFlags.contains(.option) {
                SmartColorPaletteStore.shared.togglePin(hex: swatches[idx].hex, for: kind)
                reloadSwatches()
                return
            }
            draggingHex = swatches[idx].hex
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard draggingHex != nil else { return }
        let pt = convert(event.locationInWindow, from: nil)
        dragCurrentPoint = pt
        if abs(pt.x - dragStartPoint.x) > 5 {
            didDragMove = true
            // Determine closest target swatch index
            var bestIdx = 0
            var bestDist = CGFloat.greatestFiniteMagnitude
            for (idx, rect) in swatchRects.enumerated() {
                let d = abs(pt.x - rect.midX)
                if d < bestDist {
                    bestDist = d
                    bestIdx = idx
                }
            }
            dragPreviewIndex = bestIdx
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)

        if didDragMove, let hex = draggingHex, let targetIdx = dragPreviewIndex {
            SmartColorPaletteStore.shared.reorder(sourceHex: hex, toVisibleIndex: targetIdx, for: kind)
            draggingHex = nil
            didDragMove = false
            dragPreviewIndex = nil
            reloadSwatches()
            return
        }

        draggingHex = nil
        didDragMove = false
        dragPreviewIndex = nil

        switch slot(at: pt) {
        case .reset:
            enclosingMenuItem?.menu?.cancelTracking()
            onPickColor(nil)
        case .rainbow:
            enclosingMenuItem?.menu?.cancelTracking()
            onOpenUniversalPicker()
        case .swatch(let idx) where idx < swatches.count:
            let swatch = swatches[idx]
            SmartColorPaletteStore.shared.recordUsage(hex: swatch.hex, name: swatch.name, for: kind)
            enclosingMenuItem?.menu?.cancelTracking()
            onPickColor(swatch.hex)
        default:
            break
        }
    }

    // MARK: - Hex Color Helper

    public static func nsColor(fromHex hex: String) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value), cleaned.count == 6 else {
            return .labelColor
        }
        let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
        let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
        let b = CGFloat(value & 0x0000FF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
#endif
