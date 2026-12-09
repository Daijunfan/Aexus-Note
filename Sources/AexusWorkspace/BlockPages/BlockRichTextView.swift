#if canImport(AppKit)
import AppKit
import SwiftUI
import AexusCore

private extension NSAttributedString.Key {
    static let aexusBlockTextColorHex = NSAttributedString.Key("aexus.block.textColorHex")
    static let aexusBlockHighlightHex = NSAttributedString.Key("aexus.block.highlightHex")
    static let aexusBlockInlineCode = NSAttributedString.Key("aexus.block.inlineCode")
}

internal struct BlockRichTextView: NSViewRepresentable {
    let blockId: UUID; let text: String; let richRuns: [TextRun]; let placeholder: String
    let fontSize: CGFloat; let fontWeight: NSFont.Weight; let fontDesign: Font.Design
    let defaultTextColor: NSColor; let isStrikethrough: Bool; let isReadOnly: Bool; let shouldFocus: Bool
    let onCommitRuns: (_ plainText: String, _ runs: [TextRun]) -> Void
    let onReturn: () -> Void; let onBackspaceWhenEmpty: () -> Void
    let onIndentDelta: (Int) -> Void; let onFocusChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> BlockRichNSTextView {
        let tv = BlockRichNSTextView()
        tv.delegate = context.coordinator; tv.coordinator = context.coordinator
        tv.isEditable = !isReadOnly; tv.isSelectable = true; tv.isRichText = true; tv.allowsUndo = true
        tv.drawsBackground = false; tv.isVerticallyResizable = true; tv.isHorizontallyResizable = false
        tv.textContainerInset = NSSize(width: 0, height: 1)
        tv.textContainer?.lineFragmentPadding = 0; tv.textContainer?.widthTracksTextView = true
        tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false; tv.isAutomaticTextReplacementEnabled = false
        context.coordinator.applyStyleAndContent(to: tv, force: true)
        return tv
    }

    func updateNSView(_ tv: BlockRichNSTextView, context: Context) {
        context.coordinator.parent = self; tv.isEditable = !isReadOnly; tv.placeholderText = placeholder
        tv.baseFont = context.coordinator.resolvedBaseFont(); tv.defaultForeground = defaultTextColor; tv.isBlockStrikethrough = isStrikethrough
        if !context.coordinator.isApplyingLocalEdit && !tv.hasMarkedText() { context.coordinator.applyStyleAndContent(to: tv, force: false) }
        if shouldFocus, !isReadOnly, let win = tv.window, win.firstResponder !== tv {
            DispatchQueue.main.async { if tv.window?.firstResponder !== tv { tv.window?.makeFirstResponder(tv) } }
        }
    }

    @available(macOS 13.0, *)
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BlockRichNSTextView, context: Context) -> CGSize? {
        let targetWidth = max(40, proposal.width ?? nsView.bounds.width)
        guard let textContainer = nsView.textContainer else {
            return CGSize(width: targetWidth, height: max(ceil(fontSize * 1.45), 22))
        }
        textContainer.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
        nsView.layoutManager?.ensureLayout(for: textContainer)
        let usedRect = nsView.layoutManager?.usedRect(for: textContainer) ?? .zero
        return CGSize(width: targetWidth, height: max(ceil(fontSize * 1.45), ceil(usedRect.height) + 4))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: BlockRichTextView; var isApplyingLocalEdit = false; private var lastSyncedSignature = ""
        init(parent: BlockRichTextView) { self.parent = parent }

        func resolvedBaseFont() -> NSFont {
            let base = NSFont.systemFont(ofSize: parent.fontSize, weight: parent.fontWeight)
            switch parent.fontDesign {
            case .serif: return NSFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: parent.fontSize) ?? base
            case .monospaced: return NSFont.monospacedSystemFont(ofSize: parent.fontSize, weight: parent.fontWeight)
            default: return base
            }
        }

        private func makeSignature(text: String, runs: [TextRun]) -> String {
            let runsSig = runs.map { "\($0.text)|\($0.isBold ? 1 : 0)\($0.isItalic ? 1 : 0)\($0.isUnderline ? 1 : 0)\($0.isStrikethrough ? 1 : 0)\($0.isInlineCode ? 1 : 0)|\($0.textColorHex ?? "")|\($0.highlightHex ?? $0.highlight?.rawValue ?? "")" }.joined(separator: "§")
            return "\(parent.blockId.uuidString)#\(parent.fontSize)#\(parent.isStrikethrough)#\(text)#\(runsSig)"
        }

        func applyStyleAndContent(to tv: BlockRichNSTextView, force: Bool) {
            let sig = makeSignature(text: parent.text, runs: parent.richRuns)
            guard force || sig != lastSyncedSignature else { return }
            lastSyncedSignature = sig
            let baseFont = resolvedBaseFont()
            tv.baseFont = baseFont; tv.defaultForeground = parent.defaultTextColor; tv.isBlockStrikethrough = parent.isStrikethrough; tv.placeholderText = parent.placeholder
            let attrStr = buildAttributedString(baseFont: baseFont), prev = tv.selectedRange()
            isApplyingLocalEdit = true
            tv.textStorage?.setAttributedString(attrStr)
            let loc = min(prev.location, attrStr.length)
            tv.setSelectedRange(NSRange(location: loc, length: min(prev.length, max(0, attrStr.length - loc))))
            tv.typingAttributes = defaultTypingAttributes(baseFont: baseFont)
            isApplyingLocalEdit = false
            tv.invalidateIntrinsicContentSize(); tv.needsDisplay = true
        }

        func defaultTypingAttributes(baseFont: NSFont) -> [NSAttributedString.Key: Any] {
            let para = NSMutableParagraphStyle(); para.lineSpacing = 4.5
            var attrs: [NSAttributedString.Key: Any] = [.font: baseFont, .foregroundColor: parent.defaultTextColor, .paragraphStyle: para]
            if parent.isStrikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            return attrs
        }

        private func buildAttributedString(baseFont: NSFont) -> NSAttributedString {
            let runsToRender: [TextRun]
            if !parent.richRuns.isEmpty { runsToRender = parent.richRuns }
            else if !parent.text.isEmpty { runsToRender = [TextRun(text: parent.text)] }
            else { return NSAttributedString(string: "", attributes: defaultTypingAttributes(baseFont: baseFont)) }

            let para = NSMutableParagraphStyle(); para.lineSpacing = 4.5
            let result = NSMutableAttributedString()
            for run in runsToRender where !run.text.isEmpty {
                var font = baseFont
                if run.isInlineCode { font = NSFont.monospacedSystemFont(ofSize: max(11, parent.fontSize - 1.5), weight: .regular) }
                else {
                    if run.isBold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
                    if run.isItalic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
                }
                var attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: para]
                if let hex = run.textColorHex, !hex.isEmpty {
                    attrs[.foregroundColor] = AexusInlineColorStripMenuView.nsColor(fromHex: hex)
                    attrs[.aexusBlockTextColorHex] = SmartColorPaletteStore.normalizeHex(hex)
                } else { attrs[.foregroundColor] = run.isInlineCode ? NSColor.systemPink : parent.defaultTextColor }
                if let hlHex = run.highlightHex, !hlHex.isEmpty {
                    attrs[.backgroundColor] = AexusInlineColorStripMenuView.nsColor(fromHex: hlHex).withAlphaComponent(0.55)
                    attrs[.aexusBlockHighlightHex] = SmartColorPaletteStore.normalizeHex(hlHex)
                } else if let hl = run.highlight {
                    let hex = Self.hexForHighlightColor(hl)
                    attrs[.backgroundColor] = AexusInlineColorStripMenuView.nsColor(fromHex: hex).withAlphaComponent(0.55)
                    attrs[.aexusBlockHighlightHex] = hex
                } else if run.isInlineCode { attrs[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.08) }
                if run.isUnderline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if run.isStrikethrough || parent.isStrikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if run.isInlineCode { attrs[.aexusBlockInlineCode] = true }
                result.append(NSAttributedString(string: run.text, attributes: attrs))
            }
            return result
        }

        func extractRuns(from storage: NSTextStorage) -> [TextRun] {
            let fullRange = NSRange(location: 0, length: storage.length); guard fullRange.length > 0 else { return [] }
            let fullString = storage.string as NSString; var runs: [TextRun] = []
            storage.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
                let sub = fullString.substring(with: range); guard !sub.isEmpty else { return }
                let traits = (attrs[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0) } ?? []
                let isCode = (attrs[.aexusBlockInlineCode] as? Bool) == true
                runs.append(TextRun(
                    text: sub, isBold: !isCode && traits.contains(.boldFontMask) && parent.fontWeight != .bold,
                    isItalic: !isCode && traits.contains(.italicFontMask), isUnderline: ((attrs[.underlineStyle] as? Int) ?? 0) != 0,
                    isStrikethrough: !parent.isStrikethrough && (((attrs[.strikethroughStyle] as? Int) ?? 0) != 0),
                    isInlineCode: isCode, highlight: nil, highlightHex: attrs[.aexusBlockHighlightHex] as? String,
                    textColorHex: attrs[.aexusBlockTextColorHex] as? String
                ))
            }
            return runs
        }

        func commitCurrentStorage(_ tv: BlockRichNSTextView) {
            guard !isApplyingLocalEdit, let storage = tv.textStorage else { return }
            let plain = storage.string, runs = extractRuns(from: storage)
            isApplyingLocalEdit = true; parent.onCommitRuns(plain, runs)
            lastSyncedSignature = makeSignature(text: plain, runs: runs)
            isApplyingLocalEdit = false; tv.invalidateIntrinsicContentSize()
        }

        func textDidChange(_ notification: Notification) { guard let tv = notification.object as? BlockRichNSTextView, !tv.hasMarkedText() else { return }; commitCurrentStorage(tv) }
        func textDidBeginEditing(_ notification: Notification) { parent.onFocusChanged(true) }
        func textDidEndEditing(_ notification: Notification) { parent.onFocusChanged(false) }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let tv = textView as? BlockRichNSTextView, !tv.hasMarkedText() else { return false }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if (NSApp.currentEvent?.modifierFlags ?? []).contains(.shift) { tv.insertNewlineIgnoringFieldEditor(nil); return true }
                parent.onReturn(); return true
            }
            if commandSelector == #selector(NSResponder.deleteBackward(_:)), tv.string.isEmpty && tv.selectedRange().location == 0 && tv.selectedRange().length == 0 {
                parent.onBackspaceWhenEmpty(); return true
            }
            if commandSelector == #selector(NSResponder.insertTab(_:)) { parent.onIndentDelta(1); return true }
            if commandSelector == #selector(NSResponder.insertBacktab(_:)) { parent.onIndentDelta(-1); return true }
            return false
        }

        static func hexForHighlightColor(_ color: HighlightColor) -> String {
            switch color { case .purple: return "#E9D5FF"; case .pink: return "#FBCFE8"; case .orange: return "#FED7AA"; case .mint: return "#BBF7D0"; case .blue: return "#BFDBFE" }
        }
    }
}

internal final class BlockRichNSTextView: NSTextView {
    weak var coordinator: BlockRichTextView.Coordinator?
    var placeholderText = ""; var baseFont: NSFont = .systemFont(ofSize: 16); var defaultForeground: NSColor = .labelColor; var isBlockStrikethrough = false
    private enum ColorPanelTarget { case textColor, highlight }
    private var activeColorPanelTarget: ColorPanelTarget = .textColor

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            NSAttributedString(string: placeholderText, attributes: [.font: baseFont, .foregroundColor: NSColor.placeholderTextColor])
                .draw(at: CGPoint(x: textContainerInset.width, y: textContainerInset.height))
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEditable, window?.firstResponder === self, !hasMarkedText() else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask), key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch key {
            case "b": applyFormat(.bold); return true; case "i": applyFormat(.italic); return true
            case "u": applyFormat(.underline); return true; case "e": applyFormat(.inlineCode); return true
            default: break
            }
        } else if flags == [.command, .shift], key == "x" { applyFormat(.strikethrough); return true }
        return super.performKeyEquivalent(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let baseMenu = super.menu(for: event) ?? NSMenu()
        guard isEditable else { return baseMenu }
        let formatItem = NSMenuItem()
        formatItem.view = AexusInlineFormatMenuView(activeActions: currentActiveFormats(), width: 296) { [weak self] in self?.applyFormat($0) }
        let textColorItem = NSMenuItem()
        textColorItem.view = AexusInlineColorStripMenuView(
            title: L10n.t("文字颜色", "Text Color"), kind: .textColor, activeHex: currentAttributeString(.aexusBlockTextColorHex), width: 296,
            onPickColor: { [weak self] in self?.applyTextColor(hex: $0) }, onOpenUniversalPicker: { [weak self] in self?.openUniversalColorPanel(target: .textColor) }
        )
        let highlightItem = NSMenuItem()
        highlightItem.view = AexusInlineColorStripMenuView(
            title: L10n.t("高亮", "Highlight"), kind: .highlight, activeHex: currentAttributeString(.aexusBlockHighlightHex), width: 296,
            onPickColor: { [weak self] in self?.applyHighlight(hex: $0) }, onOpenUniversalPicker: { [weak self] in self?.openUniversalColorPanel(target: .highlight) }
        )
        for (idx, item) in [formatItem, textColorItem, highlightItem, NSMenuItem.separator()].enumerated() { baseMenu.insertItem(item, at: idx) }
        return baseMenu
    }

    private func targetRangeForFormatting() -> NSRange { let s = selectedRange(); return s.length > 0 ? s : NSRange(location: 0, length: textStorage?.length ?? 0) }
    private func currentAttributeString(_ key: NSAttributedString.Key) -> String? {
        guard let storage = textStorage, storage.length > 0 else { return typingAttributes[key] as? String }
        return storage.attribute(key, at: min(max(0, selectedRange().location), storage.length - 1), effectiveRange: nil) as? String
    }

    private func currentActiveFormats() -> Set<InlineTextFormatAction> {
        var result: Set<InlineTextFormatAction> = []
        let attrs = (textStorage.flatMap { $0.length > 0 ? $0.attributes(at: min(max(0, selectedRange().location), $0.length - 1), effectiveRange: nil) : nil }) ?? typingAttributes
        if let font = attrs[.font] as? NSFont {
            let traits = NSFontManager.shared.traits(of: font)
            if traits.contains(.boldFontMask) { result.insert(.bold) }; if traits.contains(.italicFontMask) { result.insert(.italic) }
        }
        if (attrs[.aexusBlockInlineCode] as? Bool) == true { result.insert(.inlineCode) }
        if ((attrs[.underlineStyle] as? Int) ?? 0) != 0 { result.insert(.underline) }
        if ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0 { result.insert(.strikethrough) }
        return result
    }

    private func toggleFontTrait(_ trait: NSFontTraitMask, enable: Bool, in range: NSRange, storage: NSTextStorage) {
        storage.enumerateAttribute(.font, in: range, options: []) { val, subRange, _ in
            let f = (val as? NSFont) ?? baseFont
            storage.addAttribute(.font, value: enable ? NSFontManager.shared.convert(f, toHaveTrait: trait) : NSFontManager.shared.convert(f, toNotHaveTrait: trait), range: subRange)
        }
    }

    func applyFormat(_ action: InlineTextFormatAction) {
        guard let storage = textStorage else { return }; let range = targetRangeForFormatting(); guard range.length > 0 else { return }
        let active = currentActiveFormats(); storage.beginEditing()
        switch action {
        case .bold: toggleFontTrait(.boldFontMask, enable: !active.contains(.bold), in: range, storage: storage)
        case .italic: toggleFontTrait(.italicFontMask, enable: !active.contains(.italic), in: range, storage: storage)
        case .underline:
            if active.contains(.underline) { storage.removeAttribute(.underlineStyle, range: range) } else { storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
        case .strikethrough:
            if active.contains(.strikethrough) { storage.removeAttribute(.strikethroughStyle, range: range) } else { storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
        case .inlineCode:
            if active.contains(.inlineCode) {
                storage.removeAttribute(.aexusBlockInlineCode, range: range); storage.addAttribute(.font, value: baseFont, range: range)
                storage.addAttribute(.foregroundColor, value: defaultForeground, range: range); storage.removeAttribute(.backgroundColor, range: range)
            } else {
                storage.addAttribute(.aexusBlockInlineCode, value: true, range: range)
                storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: max(11, baseFont.pointSize - 1.5), weight: .regular), range: range)
                storage.addAttribute(.foregroundColor, value: NSColor.systemPink, range: range); storage.addAttribute(.backgroundColor, value: NSColor.labelColor.withAlphaComponent(0.08), range: range)
            }
        case .clearFormatting:
            storage.addAttribute(.font, value: baseFont, range: range); storage.addAttribute(.foregroundColor, value: defaultForeground, range: range)
            for key: NSAttributedString.Key in [.backgroundColor, .underlineStyle, .aexusBlockInlineCode, .aexusBlockTextColorHex, .aexusBlockHighlightHex] { storage.removeAttribute(key, range: range) }
            if !isBlockStrikethrough { storage.removeAttribute(.strikethroughStyle, range: range) }
        }
        storage.endEditing(); coordinator?.commitCurrentStorage(self)
    }

    func applyTextColor(hex: String?) {
        guard let storage = textStorage else { return }; let range = targetRangeForFormatting(); guard range.length > 0 else { return }
        storage.beginEditing()
        if let hex {
            let norm = SmartColorPaletteStore.normalizeHex(hex)
            storage.addAttribute(.foregroundColor, value: AexusInlineColorStripMenuView.nsColor(fromHex: norm), range: range)
            storage.addAttribute(.aexusBlockTextColorHex, value: norm, range: range)
        } else { storage.addAttribute(.foregroundColor, value: defaultForeground, range: range); storage.removeAttribute(.aexusBlockTextColorHex, range: range) }
        storage.endEditing(); coordinator?.commitCurrentStorage(self)
    }

    func applyHighlight(hex: String?) {
        guard let storage = textStorage else { return }; let range = targetRangeForFormatting(); guard range.length > 0 else { return }
        storage.beginEditing()
        if let hex {
            let norm = SmartColorPaletteStore.normalizeHex(hex)
            storage.addAttribute(.backgroundColor, value: AexusInlineColorStripMenuView.nsColor(fromHex: norm).withAlphaComponent(0.55), range: range)
            storage.addAttribute(.aexusBlockHighlightHex, value: norm, range: range)
        } else { storage.removeAttribute(.backgroundColor, range: range); storage.removeAttribute(.aexusBlockHighlightHex, range: range) }
        storage.endEditing(); coordinator?.commitCurrentStorage(self)
    }

    private func openUniversalColorPanel(target: ColorPanelTarget) {
        activeColorPanelTarget = target; window?.makeFirstResponder(self)
        let panel = NSColorPanel.shared; panel.setTarget(self); panel.setAction(#selector(handleUniversalColorPanelChange(_:))); panel.orderFront(nil)
    }

    @objc private func handleUniversalColorPanelChange(_ sender: NSColorPanel) {
        guard let rgb = sender.color.usingColorSpace(.sRGB) else { return }
        let hex = String(format: "#%02X%02X%02X", Int(round(rgb.redComponent * 255)), Int(round(rgb.greenComponent * 255)), Int(round(rgb.blueComponent * 255)))
        let isDragging = NSApp.currentEvent?.type == .leftMouseDragged
        switch activeColorPanelTarget {
        case .textColor: if !isDragging { SmartColorPaletteStore.shared.recordUsage(hex: hex, for: .textColor) }; applyTextColor(hex: hex)
        case .highlight: if !isDragging { SmartColorPaletteStore.shared.recordUsage(hex: hex, for: .highlight) }; applyHighlight(hex: hex)
        }
    }
}
#endif
