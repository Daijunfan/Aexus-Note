import Foundation
import AppKit
import AexusCore

extension AppleNotesTextView {
    // MARK: - Command Dispatching

    public func applyCommand(_ command: EditorCommand) {
        guard isEditable || command == .collapseAllHeadings || command == .expandAllHeadings || command == .openFind else {
            return
        }

        switch command {
        case .setParagraphStyle(let style):
            applyParagraphStyleToSelection(style)
        case .setAlignment(let alignment):
            applyAlignmentToSelection(alignment)
        case .bold:
            toggleInlineTrait(.bold)
        case .italic:
            toggleInlineTrait(.italic)
        case .underline:
            toggleInlineTrait(.underline)
        case .strikethrough:
            toggleInlineTrait(.strikethrough)
        case .inlineCode:
            toggleInlineTrait(.inlineCode)
        case .highlight(let color):
            applyHighlightToSelection(color)
        case .setTextColor(let hex):
            applyTextColorToSelection(hex, registerUndo: true)
        case .showCustomColorPanel:
            openCustomColorPanel()
        case .increaseFontSize:
            _ = adjustSelectionFontSize(delta: Self.selectionFontSizeStep)
        case .decreaseFontSize:
            _ = adjustSelectionFontSize(delta: -Self.selectionFontSizeStep)
        case .resetFontSize:
            _ = adjustSelectionFontSize(delta: 0, reset: true)
        case .clearFormatting:
            clearFormattingInSelection()
        case .toggleChecklist:
            handleToggleChecklistCommand()
        case .checkAll:
            setChecklistCheckedState(allChecked: true)
        case .uncheckAll:
            setChecklistCheckedState(allChecked: false)
        case .deleteChecked:
            deleteCheckedChecklistItems()
        case .editActiveTaskMetadata:
            openTaskInspectorForActiveChecklist()
        case .scrollToParagraph(let paragraphId):
            scrollToParagraph(paragraphId)
        case .moveLineUp:
            moveSelectedLines(direction: -1)
        case .moveLineDown:
            moveSelectedLines(direction: 1)
        case .indent:
            adjustIndent(delta: 1)
        case .outdent:
            adjustIndent(delta: -1)
        case .collapseAllHeadings:
            setAllHeadingsCollapsed(true)
        case .expandAllHeadings:
            setAllHeadingsCollapsed(false)
        case .insertInlineLink(let inlineLink):
            insertNoteLink(inlineLink)
        case .insertLink(let targetTitle):
            let trimmed = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let lower = trimmed.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") {
                    insertNoteLink(.url(trimmed))
                } else if let existing = availableNotes.first(where: { $0.title.lowercased() == lower }) {
                    insertNoteLink(.note(noteId: existing.id, title: existing.title))
                } else if let createdId = onCreateNoteLink?(trimmed) {
                    insertNoteLink(.note(noteId: createdId, title: trimmed))
                } else {
                    insertNoteLink(.url(trimmed))
                }
            } else {
                onOpenAddLinkRequested?()
            }
        case .focusEditor:
            window?.makeFirstResponder(self)
        case .openFind:
            onOpenFindRequested?()
        case .insertTable, .insertSketch, .insertAudio, .insertAttachment, .insertDivider, .insertDatabase, .insertDrawioDiagram, .insertLaTeX:
            onInsertBlockCommand?(command)
        }
    }

    private enum InlineTrait {
        case bold, italic, underline, strikethrough, inlineCode
    }

    private func toggleInlineTrait(_ trait: InlineTrait) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let actionName: String
        switch trait {
        case .bold: actionName = L10n.t("粗体", "Bold")
        case .italic: actionName = L10n.t("斜体", "Italic")
        case .underline: actionName = L10n.t("下划线", "Underline")
        case .strikethrough: actionName = L10n.t("删除线", "Strikethrough")
        case .inlineCode: actionName = L10n.t("行内代码", "Inline Code")
        }

        if sel.length == 0 {
            let previousTypingAttrs = typingAttributes
            let attrs = typingAttributes
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            var run = extractRunForFormatting(from: attrs)
            switch trait {
            case .bold: run.isBold.toggle()
            case .italic: run.isItalic.toggle()
            case .underline: run.isUnderline.toggle()
            case .strikethrough: run.isStrikethrough.toggle()
            case .inlineCode: run.isInlineCode.toggle()
            }
            typingAttributes = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: attrs,
                isChecked: isChecked,
                settings: settings
            )
            if let undoManager = self.undoManager {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreTypingAttributesForUndo(previousTypingAttrs, actionName: actionName)
                }
                if !undoManager.isUndoing && !undoManager.isRedoing {
                    undoManager.setActionName(actionName)
                }
            }
            publishActiveFormattingState()
            return
        }

        // Determine if entire selection already has the trait
        var allHaveTrait = true
        storage.enumerateAttributes(in: sel, options: []) { attrs, _, stop in
            let hasIt: Bool
            switch trait {
            case .bold: hasIt = (attrs[.aexusRunIsBold] as? Bool) ?? false
            case .italic: hasIt = (attrs[.aexusRunIsItalic] as? Bool) ?? false
            case .underline: hasIt = (attrs[.aexusRunIsUnderline] as? Bool) ?? false
            case .strikethrough: hasIt = (attrs[.aexusRunIsStrikethrough] as? Bool) ?? false
            case .inlineCode: hasIt = (attrs[.aexusInlineCode] as? Bool) ?? false
            }
            if !hasIt {
                allHaveTrait = false
                stop.pointee = true
            }
        }
        let targetValue = !allHaveTrait

        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            var run = extractRunForFormatting(from: attrs)
            switch trait {
            case .bold: run.isBold = targetValue
            case .italic: run.isItalic = targetValue
            case .underline: run.isUnderline = targetValue
            case .strikethrough: run.isStrikethrough = targetValue
            case .inlineCode: run.isInlineCode = targetValue
            }
            let updated = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: attrs,
                isChecked: isChecked,
                settings: settings
            )
            newSlices.append((spanRange, updated))
        }
        applyAttributeSlices(newSlices, actionName: actionName, registerUndo: true)
    }

    private func applyHighlightToSelection(_ color: HighlightColor?) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let actionName = color == nil ? L10n.t("移除高亮", "Remove Highlight") : L10n.t("高亮", "Highlight")

        if sel.length == 0 {
            let previousTypingAttrs = typingAttributes
            var attrs = typingAttributes
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            var run = extractRunForFormatting(from: attrs)
            run.highlight = color
            attrs.removeValue(forKey: .backgroundColor)
            attrs[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote ? NSColor.secondaryLabelColor : NSColor.labelColor
            typingAttributes = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: attrs,
                isChecked: isChecked,
                settings: settings
            )
            if let undoManager = self.undoManager {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreTypingAttributesForUndo(previousTypingAttrs, actionName: actionName)
                }
                if !undoManager.isUndoing && !undoManager.isRedoing {
                    undoManager.setActionName(actionName)
                }
            }
            publishActiveFormattingState()
            return
        }

        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            var base = attrs
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            base.removeValue(forKey: .backgroundColor)
            base[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote ? NSColor.secondaryLabelColor : NSColor.labelColor
            var run = extractRunForFormatting(from: attrs)
            run.highlight = color
            let updated = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: base,
                isChecked: isChecked,
                settings: settings
            )
            newSlices.append((spanRange, updated))
        }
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
            let currentTypingHex = (typingAttributes[.aexusTextColorHex] as? String)
                .flatMap(RichNoteConverter.normalizeHex)
            if currentTypingHex == normalizedHex {
                return false
            }

            let previousTypingAttrs = typingAttributes
            typingAttributes = updatedTextColorAttributes(from: typingAttributes, hex: normalizedHex)
            if registerUndo, let undoManager = self.undoManager {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreTypingAttributesForUndo(previousTypingAttrs, actionName: actionName)
                }
                if !undoManager.isUndoing && !undoManager.isRedoing {
                    undoManager.setActionName(actionName)
                }
            }
            publishActiveFormattingState()
            return true
        }

        guard NSMaxRange(sel) <= storage.length else { return false }
        var previousSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            previousSlices.append((spanRange, attrs))
        }

        let allSlicesAlreadyMatch = !previousSlices.isEmpty && previousSlices.allSatisfy { _, attrs in
            let existingHex = (attrs[.aexusTextColorHex] as? String)
                .flatMap(RichNoteConverter.normalizeHex)
            return existingHex == normalizedHex
        }
        if allSlicesAlreadyMatch {
            return false
        }

        let newSlices: [(NSRange, [NSAttributedString.Key: Any])] = previousSlices.map { spanRange, attrs in
            (spanRange, updatedTextColorAttributes(from: attrs, hex: normalizedHex))
        }

        applyAttributeSlices(
            newSlices,
            actionName: actionName,
            registerUndo: registerUndo
        )
        return true
    }

    private func applyAttributeSlices(
        _ slices: [(NSRange, [NSAttributedString.Key: Any])],
        actionName: String,
        registerUndo: Bool
    ) {
        guard let storage = textStorage else { return }

        var undoSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        if registerUndo {
            for (spanRange, _) in slices where spanRange.location >= 0 && NSMaxRange(spanRange) <= storage.length {
                storage.enumerateAttributes(in: spanRange, options: []) { attrs, subRange, _ in
                    undoSlices.append((subRange, attrs))
                }
            }
        }

        isUpdatingInternally = true
        storage.beginEditing()
        for (spanRange, attrs) in slices where spanRange.location >= 0 && NSMaxRange(spanRange) <= storage.length {
            storage.setAttributes(attrs, range: spanRange)
        }
        storage.endEditing()
        // Suppress re-entrant handleTextDidChange() so delegates forwarding textDidChange(_:)
        // do not publish formatting state or emit document changes twice.
        didChangeText()
        isUpdatingInternally = false

        if registerUndo, let undoManager = self.undoManager, !undoSlices.isEmpty {
            undoManager.registerUndo(withTarget: self) { target in
                target.applyAttributeSlices(undoSlices, actionName: actionName, registerUndo: true)
            }
            if !undoManager.isUndoing && !undoManager.isRedoing {
                undoManager.setActionName(actionName)
            }
        }

        let sel = selectedRange()
        if sel.length > 0 && sel.location < storage.length {
            typingAttributes = storage.attributes(at: sel.location, effectiveRange: nil)
        }

        publishActiveFormattingState()
        recalculateIntrinsicHeight()
        emitDocumentChange()
        needsDisplay = true
    }

    /// Adjusts (or resets) the font size of the currently selected text range (or `typingAttributes` if caret-only),
    /// persisting cleanly via `TextRun.fontSizeDelta` with full Undo/Redo and live intrinsic height reflow.
    /// Returns the resulting unzoomed point size of the first adjusted span, or `nil` if nothing changed.
    @discardableResult
    public func adjustSelectionFontSize(delta: CGFloat, reset: Bool = false, registerUndo: Bool = true) -> CGFloat? {
        guard isEditable, let storage = textStorage else { return nil }
        let unzoomedSettings = AppSettings(defaultFontSize: settings.defaultFontSize, zoomScale: 1.0)
        let actionName: String = reset
            ? L10n.t("恢复字号", "Reset Font Size")
            : (delta > 0 ? L10n.t("增大字号", "Increase Font Size") : L10n.t("减小字号", "Decrease Font Size"))
        let sel = selectedRange()

        func updatedFontSizeAttributes(from attrs: [NSAttributedString.Key: Any]) -> (attrs: [NSAttributedString.Key: Any], changed: Bool, pointSize: CGFloat) {
            if attrs[.aexusLatexExpression] != nil {
                return (attrs, false, RichNoteConverter.baseFont(for: .body, settings: unzoomedSettings).pointSize)
            }
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            var base = attrs
            if base[.paragraphStyle] == nil {
                let defaults = RichNoteConverter.baseAttributes(for: style, settings: settings, isChecked: isChecked)
                for (k, v) in defaults where base[k] == nil {
                    base[k] = v
                }
            }
            var run = extractRunForFormatting(from: base)
            let basePt = RichNoteConverter.baseFont(for: style, settings: unzoomedSettings).pointSize
            let minDelta = Self.minSelectionFontPointSize - basePt
            let maxDelta = Self.maxSelectionFontPointSize - basePt
            let rawNext: CGFloat = reset ? 0 : max(minDelta, min(maxDelta, run.fontSizeDelta + delta))
            let snappedNext: CGFloat = abs(rawNext) < 0.01 ? 0 : ((rawNext * 2.0).rounded() / 2.0)
            let changed = abs(snappedNext - run.fontSizeDelta) > 0.001
            run.fontSizeDelta = snappedNext
            let updated = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: base,
                isChecked: isChecked,
                settings: settings
            )
            return (updated, changed, basePt + snappedNext)
        }

        if sel.length == 0 {
            let result = updatedFontSizeAttributes(from: typingAttributes)
            guard result.changed else { return nil }
            let previousTypingAttrs = typingAttributes
            typingAttributes = result.attrs
            if registerUndo, let undoManager = self.undoManager {
                undoManager.registerUndo(withTarget: self) { target in
                    target.restoreTypingAttributesForUndo(previousTypingAttrs, actionName: actionName)
                }
                if !undoManager.isUndoing && !undoManager.isRedoing {
                    undoManager.setActionName(actionName)
                }
            }
            publishActiveFormattingState()
            return result.pointSize
        }

        guard NSMaxRange(sel) <= storage.length else { return nil }
        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        var anyChanged = false
        var reportedPointSize: CGFloat?

        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let res = updatedFontSizeAttributes(from: attrs)
            newSlices.append((spanRange, res.attrs))
            if res.changed {
                anyChanged = true
                if reportedPointSize == nil {
                    reportedPointSize = res.pointSize
                }
            }
        }

        guard anyChanged else { return nil }

        applyAttributeSlices(
            newSlices,
            actionName: actionName,
            registerUndo: registerUndo
        )
        return reportedPointSize
    }

    private func restoreTypingAttributesForUndo(_ restored: [NSAttributedString.Key: Any], actionName: String) {
        let current = typingAttributes
        typingAttributes = restored
        if let undoManager = self.undoManager {
            undoManager.registerUndo(withTarget: self) { target in
                target.restoreTypingAttributesForUndo(current, actionName: actionName)
            }
            if !undoManager.isUndoing && !undoManager.isRedoing {
                undoManager.setActionName(actionName)
            }
        }
        publishActiveFormattingState()
    }

    private func updatedTextColorAttributes(
        from attrs: [NSAttributedString.Key: Any],
        hex: String?
    ) -> [NSAttributedString.Key: Any] {
        let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
        var base = attrs
        if base[.paragraphStyle] == nil {
            let defaults = RichNoteConverter.baseAttributes(for: style, settings: settings, isChecked: isChecked)
            for (k, v) in defaults where base[k] == nil {
                base[k] = v
            }
        }
        var run = extractRunForFormatting(from: base)
        run.textColorHex = hex
        if hex == nil {
            base.removeValue(forKey: .aexusTextColorHex)
        }
        base[.foregroundColor] = (style == .checklist && isChecked) || style == .blockQuote
            ? NSColor.secondaryLabelColor
            : NSColor.labelColor
        return RichNoteConverter.runAttributes(
            for: run,
            paragraphStyle: style,
            paragraphBase: base,
            isChecked: isChecked,
            settings: settings
        )
    }

    private func clearFormattingInSelection() {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        if sel.length == 0 {
            if let info = activeParagraphInfo() {
                var paragraphs = currentParagraphs()
                guard paragraphs.indices.contains(info.index) else { return }
                paragraphs[info.index].style = .body
                paragraphs[info.index].isChecked = false
                paragraphs[info.index].indentLevel = 0
                paragraphs[info.index].codeLanguage = nil
                paragraphs[info.index].isCollapsed = false
                paragraphs[info.index].runs = paragraphs[info.index].runs.map { run in
                    var cleanRun = run
                    cleanRun.isBold = false
                    cleanRun.isItalic = false
                    cleanRun.isUnderline = false
                    cleanRun.isStrikethrough = false
                    cleanRun.isInlineCode = false
                    cleanRun.highlight = nil
                    cleanRun.textColorHex = nil
                    cleanRun.fontSizeDelta = 0
                    return cleanRun
                }
                replaceStorageWithParagraphs(
                    paragraphs,
                    preservingSelection: true,
                    targetParagraphIndex: info.index,
                    registerUndo: true,
                    actionName: L10n.t("清除格式", "Clear Formatting")
                )
                emitDocumentChange()
            } else {
                typingAttributes = RichNoteConverter.baseAttributes(for: .body, settings: settings)
                publishActiveFormattingState()
            }
            return
        }

        var newSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: sel, options: []) { attrs, spanRange, _ in
            let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
            let isChecked = (attrs[.aexusIsChecked] as? Bool) ?? false
            let indent = (attrs[.aexusIndentLevel] as? Int) ?? 0
            let collapsed = (attrs[.aexusIsCollapsed] as? Bool) ?? false
            let lang = attrs[.aexusCodeLanguage] as? String
            let pid = (attrs[.aexusParagraphId] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
            let align = (attrs[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
            let clean = RichNoteConverter.baseAttributes(
                for: style,
                settings: settings,
                paragraphId: pid,
                isChecked: isChecked,
                indentLevel: indent,
                isCollapsed: collapsed,
                codeLanguage: lang,
                alignment: align
            )
            newSlices.append((spanRange, clean))
        }
        applyAttributeSlices(newSlices, actionName: L10n.t("清除格式", "Clear Formatting"), registerUndo: true)
    }

    private func applyParagraphStyleToSelection(_ style: ParagraphStyle) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        for i in selectedIndices where paragraphs.indices.contains(i) {
            paragraphs[i].style = style
            if style != .checklist {
                paragraphs[i].isChecked = false
                paragraphs[i].taskMeta = nil
            }
            if style != .heading && style != .subheading {
                paragraphs[i].isCollapsed = false
            }
            if style != .monostyled {
                paragraphs[i].codeLanguage = nil
            }
        }
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: true,
            registerUndo: true,
            actionName: L10n.t("段落样式", "Paragraph Style")
        )
        emitDocumentChange()
    }

    private func applyAlignmentToSelection(_ alignment: ParagraphAlignment) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        for i in selectedIndices where paragraphs.indices.contains(i) {
            paragraphs[i].alignment = alignment
        }
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: true,
            registerUndo: true,
            actionName: L10n.t("文本对齐", "Text Alignment")
        )
        emitDocumentChange()
    }

    private func handleToggleChecklistCommand() {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        var toggledItems: [(UUID, Bool)] = []
        let allAlreadyChecklist = selectedIndices.allSatisfy { paragraphs.indices.contains($0) && paragraphs[$0].style == .checklist }
        if allAlreadyChecklist {
            let allChecked = selectedIndices.allSatisfy { paragraphs[$0].isChecked }
            let newState = !allChecked
            let now = Date()
            for i in selectedIndices {
                paragraphs[i].isChecked = newState
                var meta = paragraphs[i].taskMeta ?? TaskMetadata()
                meta.completedAt = newState ? now : nil
                paragraphs[i].taskMeta = meta
                toggledItems.append((paragraphs[i].id, newState))
            }
            if settings.sortCheckedItemsToBottom, let first = selectedIndices.first {
                paragraphs = RichNoteConverter.sortCheckedItemsToBottom(in: paragraphs, around: first)
            }
        } else {
            for i in selectedIndices where paragraphs.indices.contains(i) {
                paragraphs[i].style = .checklist
                paragraphs[i].isChecked = false
            }
        }
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: true,
            registerUndo: true,
            actionName: L10n.t("切换清单", "Toggle Checklist")
        )
        emitDocumentChange()
        for (itemId, checked) in toggledItems {
            onChecklistToggled?(itemId, checked)
        }
    }

    internal func adjustIndent(delta: Int) {
        var paragraphs = currentParagraphs()
        let selectedIndices = selectedParagraphIndices()
        guard !selectedIndices.isEmpty else { return }

        var changed = false
        for i in selectedIndices where paragraphs.indices.contains(i) {
            let next = max(0, min(6, paragraphs[i].indentLevel + delta))
            if next != paragraphs[i].indentLevel {
                paragraphs[i].indentLevel = next
                changed = true
            }
        }
        if changed {
            replaceStorageWithParagraphs(
                paragraphs,
                preservingSelection: true,
                registerUndo: true,
                actionName: delta > 0 ? L10n.t("增加缩进", "Indent") : L10n.t("减少缩进", "Outdent")
            )
            emitDocumentChange()
        }
    }

    public func moveSelectedLines(direction: Int) {
        var paragraphs = currentParagraphs()
        let indices = selectedParagraphIndices().sorted()
        guard let first = indices.first, let last = indices.last else { return }

        if direction < 0 {
            guard first > 0 else { return }
            let moved = paragraphs.remove(at: first - 1)
            paragraphs.insert(moved, at: last)
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false, registerUndo: true, actionName: L10n.t("上移行", "Move Line Up"))
            selectParagraph(at: first - 1)
        } else if direction > 0 {
            guard last + 1 < paragraphs.count else { return }
            let moved = paragraphs.remove(at: last + 1)
            paragraphs.insert(moved, at: first)
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false, registerUndo: true, actionName: L10n.t("下移行", "Move Line Down"))
            selectParagraph(at: first + 1)
        }
        emitDocumentChange()
    }

    internal enum ParagraphCaretPlacement {
        case start
        case end
    }

    private func selectParagraph(
        at index: Int,
        placement: ParagraphCaretPlacement = .end,
        preservingTypingAttributes: [NSAttributedString.Key: Any]? = nil
    ) {
        guard let storage = textStorage else { return }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: preservingTypingAttributes ?? effectiveTrailingParagraphAttributes
        )
        guard infos.indices.contains(index) else { return }
        let targetLoc: Int
        switch placement {
        case .start:
            targetLoc = infos[index].contentRange.location
        case .end:
            targetLoc = NSMaxRange(infos[index].contentRange)
        }
        setSelectedRange(NSRange(location: targetLoc, length: 0))
        if let preservingTypingAttributes {
            typingAttributes = preservingTypingAttributes
        }
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
    }

    internal func convertParagraph(
        _ info: ParagraphLayoutInfo,
        to style: ParagraphStyle,
        isChecked: Bool,
        indentLevel: Int? = nil,
        codeLanguage: String?,
        clearContent: Bool,
        caretPlacement: ParagraphCaretPlacement = .end,
        registerUndo: Bool = true,
        actionName: String? = nil
    ) {
        let resolvedActionName = actionName ?? L10n.t("段落格式", "Format Paragraph")
        var paragraphs = currentParagraphs()
        guard paragraphs.indices.contains(info.index) else { return }
        paragraphs[info.index].style = style
        paragraphs[info.index].isChecked = style == .checklist ? isChecked : false
        if style != .checklist {
            paragraphs[info.index].taskMeta = nil
        }
        if let indentLevel {
            paragraphs[info.index].indentLevel = indentLevel
        }
        paragraphs[info.index].codeLanguage = style == .monostyled ? codeLanguage : nil
        if style != .heading && style != .subheading {
            paragraphs[info.index].isCollapsed = false
        }
        if clearContent {
            paragraphs[info.index].runs = [TextRun(text: "")]
        }
        let targetParagraph = paragraphs[info.index]
        let targetBase = RichNoteConverter.baseAttributes(
            for: targetParagraph.style,
            settings: settings,
            paragraphId: targetParagraph.id,
            isChecked: targetParagraph.isChecked,
            indentLevel: targetParagraph.indentLevel,
            isCollapsed: targetParagraph.isCollapsed,
            codeLanguage: targetParagraph.codeLanguage,
            alignment: targetParagraph.alignment,
            taskMeta: targetParagraph.style == .checklist ? targetParagraph.taskMeta : nil
        )
        replaceStorageWithParagraphs(
            paragraphs,
            preservingSelection: false,
            targetParagraphIndex: info.index,
            registerUndo: registerUndo,
            actionName: resolvedActionName
        )
        selectParagraph(at: info.index, placement: caretPlacement, preservingTypingAttributes: targetBase)
        emitDocumentChange()
    }

    /// Re-applies paragraph-level metadata (`style`, `indent`, `isChecked`, `paragraphStyle`, etc.) to `range`
    /// while preserving intentional inline run traits (`isBold`, `isItalic`, `textColorHex`, `highlight`, `link`,
    /// `tagName`, `fontSizeDelta`, `latexExpression`) and cleanly removing stale checked-checklist strikethrough.
    internal func applyParagraphStyleAttributes(
        _ base: [NSAttributedString.Key: Any],
        to range: NSRange,
        in storage: NSTextStorage,
        style: ParagraphStyle
    ) {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        let isChecked = (base[.aexusIsChecked] as? Bool) ?? false
        var updatedSlices: [(NSRange, [NSAttributedString.Key: Any])] = []

        storage.enumerateAttributes(in: range, options: []) { spanAttrs, spanRange, _ in
            if (spanAttrs[.aexusMathResultOverlay] as? Bool) == true {
                var overlay = spanAttrs
                for key: NSAttributedString.Key in [
                    .aexusParagraphStyle, .aexusParagraphId, .aexusIsChecked,
                    .aexusIndentLevel, .aexusIsCollapsed, .aexusParagraphAlignment, .paragraphStyle
                ] {
                    if let val = base[key] { overlay[key] = val }
                }
                updatedSlices.append((spanRange, overlay))
                return
            }
            if let expr = spanAttrs[.aexusLatexExpression] as? String, !expr.isEmpty {
                let rebuilt = RichNoteConverter.makeInlineLaTeXAttributedString(
                    expression: expr,
                    paragraphStyle: style,
                    paragraphBase: base,
                    settings: settings
                )
                updatedSlices.append((spanRange, rebuilt.attributes(at: 0, effectiveRange: nil)))
                return
            }
            let run = extractRunForFormatting(from: spanAttrs)
            let updated = RichNoteConverter.runAttributes(
                for: run,
                paragraphStyle: style,
                paragraphBase: base,
                isChecked: isChecked,
                settings: settings
            )
            updatedSlices.append((spanRange, updated))
        }

        for (spanRange, attrs) in updatedSlices {
            storage.setAttributes(attrs, range: spanRange)
        }
    }

    /// When Backspace / Forward Delete / Cut merges two paragraphs of different styles (e.g. `.body` + `.title`,
    /// or `.body` + checked `.checklist`), harmonizes paragraph-level attributes across the merged line while
    /// preserving each span's inline formatting.
    internal func normalizeActiveParagraphAfterMergeIfNeeded() {
        guard let storage = textStorage, storage.length > 0, let info = activeParagraphInfo() else { return }
        guard info.fullRange.length > 0, NSMaxRange(info.fullRange) <= storage.length else { return }

        var needsNormalization = false
        let expectedStyle = info.style.rawValue
        let expectedId = info.id.uuidString
        let expectedIndent = info.indentLevel
        let expectedChecked = info.isChecked

        storage.enumerateAttributes(in: info.fullRange, options: []) { attrs, _, stop in
            let s = (attrs[.aexusParagraphStyle] as? String) ?? ParagraphStyle.body.rawValue
            let pid = attrs[.aexusParagraphId] as? String
            let ind = (attrs[.aexusIndentLevel] as? Int) ?? 0
            let chk = (attrs[.aexusIsChecked] as? Bool) ?? false
            if s != expectedStyle || pid != expectedId || ind != expectedIndent || chk != expectedChecked {
                needsNormalization = true
                stop.pointee = true
            }
        }
        guard needsNormalization else { return }

        let base = RichNoteConverter.baseAttributes(
            for: info.style,
            settings: settings,
            paragraphId: info.id,
            isChecked: info.isChecked,
            indentLevel: info.indentLevel,
            isCollapsed: info.isCollapsed,
            codeLanguage: info.codeLanguage,
            alignment: info.alignment
        )
        var previousSlices: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: info.fullRange, options: []) { attrs, spanRange, _ in
            previousSlices.append((spanRange, attrs))
        }
        isUpdatingInternally = true
        storage.beginEditing()
        if info.contentRange.length > 0 {
            applyParagraphStyleAttributes(base, to: info.contentRange, in: storage, style: info.style)
        }
        if NSMaxRange(info.fullRange) > NSMaxRange(info.contentRange) {
            let nlRange = NSRange(location: NSMaxRange(info.contentRange), length: NSMaxRange(info.fullRange) - NSMaxRange(info.contentRange))
            storage.setAttributes(base, range: nlRange)
        }
        storage.endEditing()
        isUpdatingInternally = false
        if let undoManager = self.undoManager, !undoManager.isUndoing && !undoManager.isRedoing && !previousSlices.isEmpty {
            undoManager.registerUndo(withTarget: self) { target in
                target.applyAttributeSlices(previousSlices, actionName: L10n.t("删除", "Delete"), registerUndo: true)
            }
        }
    }

    // MARK: - Active Formatting State Publishing

    private func activeFormattingAttributes() -> [NSAttributedString.Key: Any] {
        if let storage = textStorage, storage.length > 0 {
            let sel = selectedRange()
            if sel.length > 0 && sel.location < storage.length {
                return storage.attributes(at: sel.location, effectiveRange: nil)
            } else if !typingAttributes.isEmpty {
                return typingAttributes
            } else {
                let idx = max(0, min(sel.location - 1, storage.length - 1))
                return storage.attributes(at: idx, effectiveRange: nil)
            }
        }
        return typingAttributes
    }

    internal func currentActiveTextColorHex() -> String? {
        let raw = activeFormattingAttributes()[.aexusTextColorHex] as? String
        return (raw?.isEmpty == false) ? raw : nil
    }

    internal func currentActiveHighlight() -> HighlightColor? {
        (activeFormattingAttributes()[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:))
    }

    public func publishActiveFormattingState() {
        let attrs = activeFormattingAttributes()
        let style = (attrs[.aexusParagraphStyle] as? String).flatMap(ParagraphStyle.init(rawValue:)) ?? .body
        let align = (attrs[.aexusParagraphAlignment] as? String).flatMap(ParagraphAlignment.init(rawValue:)) ?? .leading
        let rawTextColorHex = attrs[.aexusTextColorHex] as? String
        let textColorHex = (rawTextColorHex?.isEmpty == false) ? rawTextColorHex : nil
        let state = ActiveFormattingState(
            paragraphStyle: style,
            isBold: (attrs[.aexusRunIsBold] as? Bool) ?? false,
            isItalic: (attrs[.aexusRunIsItalic] as? Bool) ?? false,
            isUnderline: (attrs[.aexusRunIsUnderline] as? Bool) ?? false,
            isStrikethrough: (attrs[.aexusRunIsStrikethrough] as? Bool) ?? false,
            isInlineCode: (attrs[.aexusInlineCode] as? Bool) ?? false,
            highlight: (attrs[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)),
            alignment: align,
            textColorHex: textColorHex
        )
        onFormattingStateChange?(state)
    }

    private func extractRunForFormatting(from attrs: [NSAttributedString.Key: Any]) -> TextRun {
        TextRun(
            text: "",
            isBold: (attrs[.aexusRunIsBold] as? Bool) ?? false,
            isItalic: (attrs[.aexusRunIsItalic] as? Bool) ?? false,
            isUnderline: (attrs[.aexusRunIsUnderline] as? Bool) ?? false,
            isStrikethrough: (attrs[.aexusRunIsStrikethrough] as? Bool) ?? false,
            isInlineCode: (attrs[.aexusInlineCode] as? Bool) ?? false,
            highlight: (attrs[.aexusHighlightColor] as? String).flatMap(HighlightColor.init(rawValue:)),
            textColorHex: attrs[.aexusTextColorHex] as? String,
            fontSizeDelta: CGFloat((attrs[.aexusFontSizeDelta] as? Double) ?? 0),
            link: (attrs[.aexusNoteLink] as? String).flatMap(RichNoteConverter.decodeInlineLink),
            tagName: attrs[.aexusTagName] as? String,
            mathResult: attrs[.aexusMathResult] as? String
        )
    }

}
