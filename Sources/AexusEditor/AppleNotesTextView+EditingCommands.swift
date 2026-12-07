import Foundation
import AppKit
import AexusCore

extension AppleNotesTextView {
    // MARK: - Command Dispatching

    public func applyCommand(_ command: EditorCommand) {
        guard isEditable || command == .collapseAllHeadings || command == .expandAllHeadings || command == .openFind else { return }

        switch command {
        case .setParagraphStyle(let style): applyParagraphStyleToSelection(style)
        case .setAlignment(let alignment): applyAlignmentToSelection(alignment)
        case .bold: toggleInlineTrait(.bold); case .italic: toggleInlineTrait(.italic); case .underline: toggleInlineTrait(.underline)
        case .strikethrough: toggleInlineTrait(.strikethrough); case .inlineCode: toggleInlineTrait(.inlineCode)
        case .highlight(let color): applyHighlightToSelection(color)
        case .setTextColor(let hex): applyTextColorToSelection(hex, registerUndo: true)
        case .showCustomColorPanel: openCustomColorPanel()
        case .increaseFontSize: _ = adjustSelectionFontSize(delta: Self.selectionFontSizeStep)
        case .decreaseFontSize: _ = adjustSelectionFontSize(delta: -Self.selectionFontSizeStep)
        case .resetFontSize: _ = adjustSelectionFontSize(delta: 0, reset: true)
        case .clearFormatting: clearFormattingInSelection()
        case .toggleChecklist: handleToggleChecklistCommand()
        case .checkAll: setChecklistCheckedState(allChecked: true); case .uncheckAll: setChecklistCheckedState(allChecked: false)
        case .deleteChecked: deleteCheckedChecklistItems(); case .editActiveTaskMetadata: openTaskInspectorForActiveChecklist()
        case .scrollToParagraph(let paragraphId): scrollToParagraph(paragraphId)
        case .moveLineUp: moveSelectedLines(direction: -1); case .moveLineDown: moveSelectedLines(direction: 1)
        case .indent: adjustIndent(delta: 1); case .outdent: adjustIndent(delta: -1)
        case .collapseAllHeadings: setAllHeadingsCollapsed(true); case .expandAllHeadings: setAllHeadingsCollapsed(false)
        case .insertInlineLink(let inlineLink): insertNoteLink(inlineLink)
        case .insertLink(let targetTitle):
            let t = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { onOpenAddLinkRequested?(); return }
            let lower = t.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") { insertNoteLink(.url(t)) }
            else if let ex = availableNotes.first(where: { $0.title.lowercased() == lower }) { insertNoteLink(.note(noteId: ex.id, title: ex.title)) }
            else if let cid = onCreateNoteLink?(t) { insertNoteLink(.note(noteId: cid, title: t)) }
            else { insertNoteLink(.url(t)) }
        case .focusEditor: window?.makeFirstResponder(self)
        case .openFind: onOpenFindRequested?()
        case .insertTable, .insertSketch, .insertAudio, .insertAttachment, .insertDivider, .insertDatabase, .insertDrawioDiagram, .insertLaTeX:
            onInsertBlockCommand?(command)
        }
    }

    private enum InlineTrait { case bold, italic, underline, strikethrough, inlineCode }

    private func registerTypingUndo(previous: [NSAttributedString.Key: Any], actionName: String, enabled: Bool = true) {
        guard enabled, let undoManager = self.undoManager else { return }
        undoManager.registerUndo(withTarget: self) { $0.restoreTypingAttributesForUndo(previous, actionName: actionName) }
        if !undoManager.isUndoing && !undoManager.isRedoing { undoManager.setActionName(actionName) }
    }

    private func styleAndChecked(from attrs: [NSAttributedString.Key: Any]) -> (ParagraphStyle, Bool) {
        ((attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body, (attrs[.aexusIsChecked] as? Bool) ?? false)
    }

    private func ensureParagraphBase(_ attrs: [NSAttributedString.Key: Any], style: ParagraphStyle, isChecked: Bool) -> [NSAttributedString.Key: Any] {
        var base = attrs
        if base[.paragraphStyle] == nil {
            for (k, v) in RichNoteConverter.baseAttributes(for: style, settings: settings, isChecked: isChecked) where base[k] == nil { base[k] = v }
        }
        return base
    }

    private func toggleInlineTrait(_ trait: InlineTrait) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let (actionName, attrKey): (String, NSAttributedString.Key) = {
            switch trait {
            case .bold: return (L10n.t("粗体", "Bold"), .aexusRunIsBold)
            case .italic: return (L10n.t("斜体", "Italic"), .aexusRunIsItalic)
            case .underline: return (L10n.t("下划线", "Underline"), .aexusRunIsUnderline)
            case .strikethrough: return (L10n.t("删除线", "Strikethrough"), .aexusRunIsStrikethrough)
            case .inlineCode: return (L10n.t("行内代码", "Inline Code"), .aexusInlineCode)
            }
        }()
        func applyTrait(_ run: inout TextRun, value: Bool?) {
            switch trait {
            case .bold: run.isBold = value ?? !run.isBold
            case .italic: run.isItalic = value ?? !run.isItalic
            case .underline: run.isUnderline = value ?? !run.isUnderline
            case .strikethrough: run.isStrikethrough = value ?? !run.isStrikethrough
            case .inlineCode: run.isInlineCode = value ?? !run.isInlineCode
            }
        }
        if sel.length == 0 {
            let prev = typingAttributes, (style, isChecked) = styleAndChecked(from: prev)
            var run = extractRunForFormatting(from: prev); applyTrait(&run, value: nil)
            typingAttributes = RichNoteConverter.runAttributes(for: run, paragraphStyle: style, paragraphBase: prev, isChecked: isChecked, settings: settings)
            registerTypingUndo(previous: prev, actionName: actionName); publishActiveFormattingState(); return
        }
        var allHaveTrait = true
        storage.enumerateAttributes(in: sel, options: []) { attrs, _, stop in
            if !((attrs[attrKey] as? Bool) ?? false) { allHaveTrait = false; stop.pointee = true }
        }
        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let (style, isChecked) = styleAndChecked(from: attrs)
            var run = extractRunForFormatting(from: attrs); applyTrait(&run, value: !allHaveTrait)
            newSlices.append((spanRange, RichNoteConverter.runAttributes(for: run, paragraphStyle: style, paragraphBase: attrs, isChecked: isChecked, settings: settings)))
        }
        applyAttributeSlices(newSlices, actionName: actionName, registerUndo: true)
    }

    private func applyHighlightToSelection(_ color: HighlightColor?) {
        guard let storage = textStorage else { return }
        let sel = selectedRange(), actionName = color == nil ? L10n.t("移除高亮", "Remove Highlight") : L10n.t("高亮", "Highlight")
        func updated(_ attrs: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            var base = attrs; let (style, isChecked) = styleAndChecked(from: attrs)
            base.removeValue(forKey: .backgroundColor)
            base[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote ? NSColor.secondaryLabelColor : NSColor.labelColor
            var run = extractRunForFormatting(from: attrs); run.highlight = color
            return RichNoteConverter.runAttributes(for: run, paragraphStyle: style, paragraphBase: base, isChecked: isChecked, settings: settings)
        }
        if sel.length == 0 {
            let prev = typingAttributes; typingAttributes = updated(prev)
            registerTypingUndo(previous: prev, actionName: actionName); publishActiveFormattingState(); return
        }
        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, range, _ in newSlices.append((range, updated(attrs))) }
        applyAttributeSlices(newSlices, actionName: actionName, registerUndo: true)
    }

    @discardableResult
    internal func applyTextColorToSelection(_ rawHex: String?, registerUndo: Bool = true) -> Bool {
        guard let storage = textStorage else { return false }
        let normalizedHex: String?
        if let rawHex, !rawHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let valid = RichNoteConverter.normalizeHex(rawHex) else { return false }
            normalizedHex = valid
        } else {
            normalizedHex = nil
        }

        let actionName = normalizedHex == nil ? L10n.t("恢复文字颜色", "Reset Text Color") : L10n.t("更改文字颜色", "Change Text Color")
        let sel = selectedRange()

        if sel.length == 0 {
            if (typingAttributes[.aexusTextColorHex] as? String).flatMap(RichNoteConverter.normalizeHex) == normalizedHex { return false }
            let prev = typingAttributes
            typingAttributes = updatedTextColorAttributes(from: prev, hex: normalizedHex)
            registerTypingUndo(previous: prev, actionName: actionName, enabled: registerUndo)
            publishActiveFormattingState()
            return true
        }

        guard NSMaxRange(sel) <= storage.length else { return false }
        var previousSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, range, _ in previousSlices.append((range, attrs)) }
        if !previousSlices.isEmpty && previousSlices.allSatisfy({ ($0.1[.aexusTextColorHex] as? String).flatMap(RichNoteConverter.normalizeHex) == normalizedHex }) {
            return false
        }

        let newSlices = previousSlices.map { ($0.0, updatedTextColorAttributes(from: $0.1, hex: normalizedHex)) }
        applyAttributeSlices(newSlices, actionName: actionName, registerUndo: registerUndo)
        return true
    }

    private func applyAttributeSlices(_ slices: [(NSRange, [NSAttributedString.Key: Any])], actionName: String, registerUndo: Bool) {
        guard let storage = textStorage else { return }
        var undoSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        if registerUndo {
            for (r, _) in slices where r.location >= 0 && NSMaxRange(r) <= storage.length {
                storage.enumerateAttributes(in: r, options: []) { attrs, range, _ in undoSlices.append((range, attrs)) }
            }
        }
        isUpdatingInternally = true
        storage.beginEditing()
        for (r, attrs) in slices where r.location >= 0 && NSMaxRange(r) <= storage.length { storage.setAttributes(attrs, range: r) }
        storage.endEditing(); didChangeText(); isUpdatingInternally = false
        if registerUndo, let um = self.undoManager, !undoSlices.isEmpty {
            um.registerUndo(withTarget: self) { $0.applyAttributeSlices(undoSlices, actionName: actionName, registerUndo: true) }
            if !um.isUndoing && !um.isRedoing { um.setActionName(actionName) }
        }
        let sel = selectedRange()
        if sel.length > 0 && sel.location < storage.length { typingAttributes = storage.attributes(at: sel.location, effectiveRange: nil) }
        publishActiveFormattingState(); recalculateIntrinsicHeight(); emitDocumentChange(); needsDisplay = true
    }

    @discardableResult
    public func adjustSelectionFontSize(delta: CGFloat, reset: Bool = false, registerUndo: Bool = true) -> CGFloat? {
        guard isEditable, let storage = textStorage else { return nil }
        let unzoomed = AppSettings(defaultFontSize: settings.defaultFontSize, zoomScale: 1.0)
        let actionName = reset ? L10n.t("恢复字号", "Reset Font Size") : (delta > 0 ? L10n.t("增大字号", "Increase Font Size") : L10n.t("减小字号", "Decrease Font Size"))
        let sel = selectedRange()

        func updated(_ attrs: [NSAttributedString.Key: Any]) -> (attrs: [NSAttributedString.Key: Any], changed: Bool, pointSize: CGFloat) {
            if attrs[.aexusLatexExpression] != nil { return (attrs, false, RichNoteConverter.baseFont(for: .body, settings: unzoomed).pointSize) }
            let (style, isChecked) = styleAndChecked(from: attrs)
            let base = ensureParagraphBase(attrs, style: style, isChecked: isChecked)
            var run = extractRunForFormatting(from: base)
            let basePt = RichNoteConverter.baseFont(for: style, settings: unzoomed).pointSize
            let rawNext: CGFloat = reset ? 0 : max(Self.minSelectionFontPointSize - basePt, min(Self.maxSelectionFontPointSize - basePt, run.fontSizeDelta + delta))
            let snapped: CGFloat = abs(rawNext) < 0.01 ? 0 : ((rawNext * 2.0).rounded() / 2.0)
            let changed = abs(snapped - run.fontSizeDelta) > 0.001
            run.fontSizeDelta = snapped
            return (RichNoteConverter.runAttributes(for: run, paragraphStyle: style, paragraphBase: base, isChecked: isChecked, settings: settings), changed, basePt + snapped)
        }

        if sel.length == 0 {
            let res = updated(typingAttributes); guard res.changed else { return nil }
            let prev = typingAttributes; typingAttributes = res.attrs
            registerTypingUndo(previous: prev, actionName: actionName, enabled: registerUndo); publishActiveFormattingState()
            return res.pointSize
        }
        guard NSMaxRange(sel) <= storage.length else { return nil }
        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = [], anyChanged = false, reported: CGFloat?
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let res = updated(attrs); newSlices.append((spanRange, res.attrs))
            if res.changed { anyChanged = true; reported = reported ?? res.pointSize }
        }
        guard anyChanged else { return nil }
        applyAttributeSlices(newSlices, actionName: actionName, registerUndo: registerUndo)
        return reported
    }

    private func restoreTypingAttributesForUndo(_ restored: [NSAttributedString.Key: Any], actionName: String) {
        let current = typingAttributes; typingAttributes = restored
        registerTypingUndo(previous: current, actionName: actionName); publishActiveFormattingState()
    }

    private func updatedTextColorAttributes(from attrs: [NSAttributedString.Key: Any], hex: String?) -> [NSAttributedString.Key: Any] {
        let (style, isChecked) = styleAndChecked(from: attrs)
        var base = ensureParagraphBase(attrs, style: style, isChecked: isChecked)
        var run = extractRunForFormatting(from: base); run.textColorHex = hex
        if hex == nil { base.removeValue(forKey: .aexusTextColorHex) }
        base[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote ? NSColor.secondaryLabelColor : NSColor.labelColor
        return RichNoteConverter.runAttributes(for: run, paragraphStyle: style, paragraphBase: base, isChecked: isChecked, settings: settings)
    }

    private func clearFormattingInSelection() {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        if sel.length == 0 {
            if let info = activeParagraphInfo() {
                var paragraphs = currentParagraphs()
                guard paragraphs.indices.contains(info.index) else { return }
                paragraphs[info.index].style = .body; paragraphs[info.index].isChecked = false; paragraphs[info.index].indentLevel = 0
                paragraphs[info.index].codeLanguage = nil; paragraphs[info.index].isCollapsed = false
                paragraphs[info.index].runs = paragraphs[info.index].runs.map {
                    var r = $0; r.isBold = false; r.isItalic = false; r.isUnderline = false; r.isStrikethrough = false
                    r.isInlineCode = false; r.highlight = nil; r.textColorHex = nil; r.fontSizeDelta = 0; return r
                }
                replaceStorageWithParagraphs(paragraphs, preservingSelection: true, targetParagraphIndex: info.index, registerUndo: true, actionName: L10n.t("清除格式", "Clear Formatting"))
                emitDocumentChange()
            } else {
                typingAttributes = RichNoteConverter.baseAttributes(for: .body, settings: settings); publishActiveFormattingState()
            }
            return
        }
        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let (style, isChecked) = styleAndChecked(from: attrs)
            newSlices.append((spanRange, RichNoteConverter.baseAttributes(
                for: style, settings: settings, paragraphId: (attrs[.aexusParagraphId] as? String).flatMap(UUID.init(uuidString:)) ?? UUID(),
                isChecked: isChecked, indentLevel: (attrs[.aexusIndentLevel] as? Int) ?? 0, isCollapsed: (attrs[.aexusIsCollapsed] as? Bool) ?? false,
                codeLanguage: attrs[.aexusCodeLanguage] as? String, alignment: (attrs[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
            )))
        }
        applyAttributeSlices(newSlices, actionName: L10n.t("清除格式", "Clear Formatting"), registerUndo: true)
    }

    private func mutateSelectedParagraphs(actionName: String, _ mutate: (inout [RichParagraph], [Int]) -> Bool) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty, mutate(&paragraphs, selectedIndices) else { return }
        replaceStorageWithParagraphs(paragraphs, preservingSelection: true, registerUndo: true, actionName: actionName)
        emitDocumentChange()
    }

    private func applyParagraphStyleToSelection(_ style: ParagraphStyle) {
        mutateSelectedParagraphs(actionName: L10n.t("段落样式", "Paragraph Style")) { paragraphs, indices in
            for i in indices where paragraphs.indices.contains(i) {
                paragraphs[i].style = style
                if style != .checklist { paragraphs[i].isChecked = false; paragraphs[i].taskMeta = nil }
                if style != .heading && style != .subheading { paragraphs[i].isCollapsed = false }
                if style != .monostyled { paragraphs[i].codeLanguage = nil }
            }
            return true
        }
    }

    private func applyAlignmentToSelection(_ alignment: ParagraphAlignment) {
        mutateSelectedParagraphs(actionName: L10n.t("文本对齐", "Text Alignment")) { paragraphs, indices in
            for i in indices where paragraphs.indices.contains(i) { paragraphs[i].alignment = alignment }
            return true
        }
    }

    private func handleToggleChecklistCommand() {
        var toggledItems: [(UUID, Bool)] = []
        mutateSelectedParagraphs(actionName: L10n.t("切换清单", "Toggle Checklist")) { paragraphs, indices in
            if indices.allSatisfy({ paragraphs.indices.contains($0) && paragraphs[$0].style == .checklist }) {
                let newState = !indices.allSatisfy { paragraphs[$0].isChecked }, now = Date()
                for i in indices {
                    paragraphs[i].isChecked = newState
                    var meta = paragraphs[i].taskMeta ?? TaskMetadata(); meta.completedAt = newState ? now : nil
                    paragraphs[i].taskMeta = meta; toggledItems.append((paragraphs[i].id, newState))
                }
                if settings.sortCheckedItemsToBottom, let first = indices.first {
                    paragraphs = RichNoteConverter.sortCheckedItemsToBottom(in: paragraphs, around: first)
                }
            } else {
                for i in indices where paragraphs.indices.contains(i) { paragraphs[i].style = .checklist; paragraphs[i].isChecked = false }
            }
            return true
        }
        for (itemId, checked) in toggledItems { onChecklistToggled?(itemId, checked) }
    }

    internal func adjustIndent(delta: Int) {
        mutateSelectedParagraphs(actionName: delta > 0 ? L10n.t("增加缩进", "Indent") : L10n.t("减少缩进", "Outdent")) { paragraphs, indices in
            var changed = false
            for i in indices where paragraphs.indices.contains(i) {
                let next = max(0, min(6, paragraphs[i].indentLevel + delta))
                if next != paragraphs[i].indentLevel { paragraphs[i].indentLevel = next; changed = true }
            }
            return changed
        }
    }

    public func moveSelectedLines(direction: Int) {
        var paragraphs = currentParagraphs()
        let indices = selectedParagraphIndices().sorted()
        guard let first = indices.first, let last = indices.last else { return }
        if direction < 0 {
            guard first > 0 else { return }
            paragraphs.insert(paragraphs.remove(at: first - 1), at: last)
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false, registerUndo: true, actionName: L10n.t("上移行", "Move Line Up"))
            selectParagraph(at: first - 1)
        } else if direction > 0 {
            guard last + 1 < paragraphs.count else { return }
            paragraphs.insert(paragraphs.remove(at: last + 1), at: first)
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false, registerUndo: true, actionName: L10n.t("下移行", "Move Line Down"))
            selectParagraph(at: first + 1)
        }
        emitDocumentChange()
    }

    internal enum ParagraphCaretPlacement { case start, end }

    private func selectParagraph(at index: Int, placement: ParagraphCaretPlacement = .end, preservingTypingAttributes: [NSAttributedString.Key: Any]? = nil) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(in: storage, trailingParagraphAttributes: preservingTypingAttributes ?? effectiveTrailingParagraphAttributes)
        guard infos.indices.contains(index) else { return }
        setSelectedRange(NSRange(location: placement == .start ? infos[index].contentRange.location : NSMaxRange(infos[index].contentRange), length: 0))
        if let preservingTypingAttributes { typingAttributes = preservingTypingAttributes }
        publishActiveFormattingState(); updateInsertionPointStateAndRestartTimer(true)
    }

    internal func convertParagraph(
        _ info: ParagraphLayoutInfo, to style: ParagraphStyle, isChecked: Bool,
        indentLevel: Int? = nil, codeLanguage: String?, clearContent: Bool,
        caretPlacement: ParagraphCaretPlacement = .end, registerUndo: Bool = true, actionName: String? = nil
    ) {
        var paragraphs = currentParagraphs()
        guard paragraphs.indices.contains(info.index) else { return }
        paragraphs[info.index].style = style; paragraphs[info.index].isChecked = style == .checklist ? isChecked : false
        if style != .checklist { paragraphs[info.index].taskMeta = nil }
        if let indentLevel { paragraphs[info.index].indentLevel = indentLevel }
        paragraphs[info.index].codeLanguage = style == .monostyled ? codeLanguage : nil
        if style != .heading && style != .subheading { paragraphs[info.index].isCollapsed = false }
        if clearContent { paragraphs[info.index].runs = [TextRun(text: "")] }
        let p = paragraphs[info.index]
        let targetBase = RichNoteConverter.baseAttributes(for: p.style, settings: settings, paragraphId: p.id, isChecked: p.isChecked, indentLevel: p.indentLevel, isCollapsed: p.isCollapsed, codeLanguage: p.codeLanguage, alignment: p.alignment, taskMeta: p.style == .checklist ? p.taskMeta : nil)
        replaceStorageWithParagraphs(paragraphs, preservingSelection: false, targetParagraphIndex: info.index, registerUndo: registerUndo, actionName: actionName ?? L10n.t("段落格式", "Format Paragraph"))
        selectParagraph(at: info.index, placement: caretPlacement, preservingTypingAttributes: targetBase)
        emitDocumentChange()
    }

    internal func applyParagraphStyleAttributes(
        _ base: [NSAttributedString.Key: Any], to range: NSRange, in storage: NSTextStorage, style: ParagraphStyle
    ) {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        let isChecked = (base[.aexusIsChecked] as? Bool) ?? false
        var updatedSlices: [(NSRange, [NSAttributedString.Key: Any])] = []

        storage.enumerateAttributes(in: range, options: []) { spanAttrs, spanRange, _ in
            if (spanAttrs[.aexusMathResultOverlay] as? Bool) == true {
                var overlay = spanAttrs
                for key: NSAttributedString.Key in [.aexusParagraphStyle, .aexusParagraphId, .aexusIsChecked, .aexusIndentLevel, .aexusIsCollapsed, .aexusParagraphAlignment, .paragraphStyle] {
                    if let val = base[key] { overlay[key] = val }
                }
                updatedSlices.append((spanRange, overlay))
                return
            }
            if let expr = spanAttrs[.aexusLatexExpression] as? String, !expr.isEmpty {
                let rebuilt = RichNoteConverter.makeInlineLaTeXAttributedString(expression: expr, paragraphStyle: style, paragraphBase: base, settings: settings)
                updatedSlices.append((spanRange, rebuilt.attributes(at: 0, effectiveRange: nil)))
                return
            }
            let updated = RichNoteConverter.runAttributes(for: extractRunForFormatting(from: spanAttrs), paragraphStyle: style, paragraphBase: base, isChecked: isChecked, settings: settings)
            updatedSlices.append((spanRange, updated))
        }
        for (spanRange, attrs) in updatedSlices { storage.setAttributes(attrs, range: spanRange) }
    }

    internal func normalizeActiveParagraphAfterMergeIfNeeded() {
        guard let storage = textStorage, storage.length > 0, let info = activeParagraphInfo(),
              info.fullRange.length > 0, NSMaxRange(info.fullRange) <= storage.length else { return }

        var needsNormalization = false
        storage.enumerateAttributes(in: info.fullRange, options: []) { attrs, _, stop in
            if ((attrs[.aexusParagraphStyle] as? String) ?? ParagraphStyle.body.rawValue) != info.style.rawValue
                || (attrs[.aexusParagraphId] as? String) != info.id.uuidString
                || ((attrs[.aexusIndentLevel] as? Int) ?? 0) != info.indentLevel
                || ((attrs[.aexusIsChecked] as? Bool) ?? false) != info.isChecked {
                needsNormalization = true; stop.pointee = true
            }
        }
        guard needsNormalization else { return }

        let base = RichNoteConverter.baseAttributes(
            for: info.style, settings: settings, paragraphId: info.id, isChecked: info.isChecked,
            indentLevel: info.indentLevel, isCollapsed: info.isCollapsed, codeLanguage: info.codeLanguage, alignment: info.alignment
        )
        var previousSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: info.fullRange, options: []) { attrs, range, _ in previousSlices.append((range, attrs)) }
        isUpdatingInternally = true
        storage.beginEditing()
        if info.contentRange.length > 0 { applyParagraphStyleAttributes(base, to: info.contentRange, in: storage, style: info.style) }
        if NSMaxRange(info.fullRange) > NSMaxRange(info.contentRange) {
            storage.setAttributes(base, range: NSRange(location: NSMaxRange(info.contentRange), length: NSMaxRange(info.fullRange) - NSMaxRange(info.contentRange)))
        }
        storage.endEditing()
        isUpdatingInternally = false
        if let undoManager = self.undoManager, !undoManager.isUndoing && !undoManager.isRedoing && !previousSlices.isEmpty {
            undoManager.registerUndo(withTarget: self) { $0.applyAttributeSlices(previousSlices, actionName: L10n.t("删除", "Delete"), registerUndo: true) }
        }
    }

    // MARK: - Active Formatting State Publishing

    private func activeFormattingAttributes() -> [NSAttributedString.Key: Any] {
        guard let storage = textStorage, storage.length > 0 else { return typingAttributes }
        let sel = selectedRange()
        if sel.length > 0 && sel.location < storage.length { return storage.attributes(at: sel.location, effectiveRange: nil) }
        return !typingAttributes.isEmpty ? typingAttributes : storage.attributes(at: max(0, min(sel.location - 1, storage.length - 1)), effectiveRange: nil)
    }
    internal func currentActiveTextColorHex() -> String? { (activeFormattingAttributes()[.aexusTextColorHex] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    internal func currentActiveHighlight() -> HighlightColor? { (activeFormattingAttributes()[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)) }

    public func publishActiveFormattingState() {
        let a = activeFormattingAttributes(), rawHex = a[.aexusTextColorHex] as? String
        onFormattingStateChange?(ActiveFormattingState(
            paragraphStyle: (a[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body,
            isBold: (a[.aexusRunIsBold] as? Bool) ?? false, isItalic: (a[.aexusRunIsItalic] as? Bool) ?? false,
            isUnderline: (a[.aexusRunIsUnderline] as? Bool) ?? false, isStrikethrough: (a[.aexusRunIsStrikethrough] as? Bool) ?? false,
            isInlineCode: (a[.aexusInlineCode] as? Bool) ?? false,
            highlight: (a[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)),
            alignment: (a[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading,
            textColorHex: (rawHex?.isEmpty == false) ? rawHex : nil
        ))
    }

    private func extractRunForFormatting(from a: [NSAttributedString.Key: Any]) -> TextRun {
        TextRun(
            text: "", isBold: (a[.aexusRunIsBold] as? Bool) ?? false, isItalic: (a[.aexusRunIsItalic] as? Bool) ?? false,
            isUnderline: (a[.aexusRunIsUnderline] as? Bool) ?? false, isStrikethrough: (a[.aexusRunIsStrikethrough] as? Bool) ?? false,
            isInlineCode: (a[.aexusInlineCode] as? Bool) ?? false,
            highlight: (a[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)),
            textColorHex: a[.aexusTextColorHex] as? String, fontSizeDelta: CGFloat((a[.aexusFontSizeDelta] as? Double) ?? 0),
            link: (a[.aexusNoteLink] as? String).flatMap(RichNoteConverter.decodeInlineLink),
            tagName: a[.aexusTagName] as? String, mathResult: a[.aexusMathResult] as? String
        )
    }
}
