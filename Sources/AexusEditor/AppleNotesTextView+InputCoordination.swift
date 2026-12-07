import Foundation
import AppKit
import AexusCore

extension AppleNotesTextView {
    private static let sharedMathEngine = MathNotesEngine()
    // MARK: - Post-Edit Hook (Decorations, Math Notes, Smart Triggers, Sync)

    public func handleTextDidChange() {
        guard !isUpdatingInternally else { return }
        // Never mutate storage, open smart triggers, or emit SwiftUI document updates mid-IME composition!
        if hasMarkedText() {
            recalculateIntrinsicHeight()
            return
        }
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        normalizeActiveParagraphAfterMergeIfNeeded()
        redecorateActiveParagraph()
        if settings.enableMathNotes {
            evaluateAndApplyMathNotes()
        }
        if !hiddenCharacterRanges.isEmpty {
            refreshFoldingState(notifyLayout: false)
        }
        recalculateIntrinsicHeight()
        updateSmartTrigger()
        publishActiveFormattingState()
        needsDisplay = true
        scheduleCoalescedDocumentChange()
    }

    public func handleSelectionDidChange() {
        guard !isUpdatingInternally else { return }
        isCoalescingColorPanelDrag = false
        colorPanelDragSelectionRange = nil
        clampSelectionOutOfHiddenRanges()
        // If caret navigated back down onto an empty trailing paragraph after `\n`, keep its intended paragraph attributes
        if let storage = textStorage,
           selectedRange().length == 0,
           selectedRange().location == storage.length,
           storage.string.hasSuffix("\n"),
           let trailingAttrs = trailingEmptyParagraphAttributes {
            typingAttributes = trailingAttrs
        }
        publishActiveFormattingState()
        // Never spontaneously open a floating autocomplete popover on pure ↑/↓ caret navigation
        // (which would pop over and cover lines below); only update/dismiss an already-open trigger.
        if isSmartTriggerActive {
            updateSmartTrigger()
        } else {
            onSmartTriggerChange?(nil)
        }
    }

    // MARK: - Markdown Block Prefix Conversion

    @discardableResult
    public func tryApplyMarkdownParagraphPrefix(triggerOnSpace: Bool = true) -> Bool {
        guard let storage = textStorage, let info = activeParagraphInfo() else { return false }
        let caret = selectedRange().location
        guard selectedRange().length == 0, caret > info.contentRange.location else { return false }

        let prefixRange = NSRange(location: info.contentRange.location, length: caret - info.contentRange.location)
        let prefixText = (storage.string as NSString).substring(with: prefixRange)

        guard let match = MarkdownSmartInput.matchParagraphPrefix(prefixText) else {
            return false
        }

        // Capture complete pre-conversion snapshot so ⌘Z cleanly restores the typed Markdown prefix (`1.`, `-`, `##`)
        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())

        // Remove the prefix characters and convert paragraph style
        isUpdatingInternally = true
        storage.beginEditing()
        storage.deleteCharacters(in: prefixRange)
        storage.endEditing()
        isUpdatingInternally = false

        let updatedInfos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        if updatedInfos.indices.contains(info.index) {
            convertParagraph(
                updatedInfos[info.index],
                to: match.style,
                isChecked: match.isChecked,
                indentLevel: info.indentLevel,
                codeLanguage: match.codeLanguage,
                clearContent: false,
                caretPlacement: .start,
                registerUndo: false
            )
            registerUndoSnapshot(beforeSnapshot, actionName: L10n.t("段落格式", "Format Paragraph"))
        }
        return true
    }

    // MARK: - Inline Task Metadata Shortcuts (`@today`, `@tomorrow`, `@YYYY-MM-DD`, `!1/!2/!3`, `!low/!med/!high`, `!flag`)

    private static let isoDateShortcutRegex = try? NSRegularExpression(
        pattern: #"(?:^|\s)(@(\d{4})-(\d{2})-(\d{2})(?:\s+(\d{1,2}):(\d{2}))?)$"#
    )

    @discardableResult
    public func tryApplyInlineTaskShortcutOnSpace() -> Bool {
        guard let storage = textStorage,
              let info = activeParagraphInfo(),
              info.style == .checklist else { return false }
        let sel = selectedRange()
        guard sel.length == 0, sel.location > info.contentRange.location else { return false }

        let beforeRange = NSRange(location: info.contentRange.location, length: sel.location - info.contentRange.location)
        let beforeText = (storage.string as NSString).substring(with: beforeRange)

        var tokenLengthUTF16: Int = 0
        var mutation: ((inout TaskMetadata) -> Void)?

        // 1. Check `@YYYY-MM-DD` or `@YYYY-MM-DD HH:mm`
        if let regex = Self.isoDateShortcutRegex {
            let nsBefore = beforeText as NSString
            let fullRange = NSRange(location: 0, length: nsBefore.length)
            if let match = regex.firstMatch(in: beforeText, options: [], range: fullRange),
               match.numberOfRanges >= 5 {
                let tokenRange = match.range(at: 1)
                let year = Int(nsBefore.substring(with: match.range(at: 2))) ?? 0
                let month = Int(nsBefore.substring(with: match.range(at: 3))) ?? 0
                let day = Int(nsBefore.substring(with: match.range(at: 4))) ?? 0
                var hasTime = false
                var hour = 0
                var minute = 0
                if match.numberOfRanges >= 7,
                   match.range(at: 5).location != NSNotFound,
                   match.range(at: 6).location != NSNotFound {
                    hour = Int(nsBefore.substring(with: match.range(at: 5))) ?? 0
                    minute = Int(nsBefore.substring(with: match.range(at: 6))) ?? 0
                    hasTime = (0...23).contains(hour) && (0...59).contains(minute)
                }
                var comps = DateComponents()
                comps.year = year
                comps.month = month
                comps.day = day
                comps.hour = hasTime ? hour : 0
                comps.minute = hasTime ? minute : 0
                comps.second = 0
                if (1...12).contains(month), (1...31).contains(day),
                   let parsedDate = Calendar.current.date(from: comps) {
                    tokenLengthUTF16 = tokenRange.length
                    mutation = { meta in
                        meta.dueDate = parsedDate
                        meta.hasTime = hasTime
                    }
                }
            }
        }

        // 2. Single-word tokens (`@today`, `@tomorrow`, `!1`/`!low`, `!2`/`!med`, `!3`/`!high`, `!flag`)
        if mutation == nil {
            let token: String
            if let lastSpace = beforeText.lastIndex(where: { $0 == " " || $0 == "\t" }) {
                token = String(beforeText[beforeText.index(after: lastSpace)...])
            } else {
                token = beforeText
            }
            let lower = token.lowercased()
            let cal = Calendar.current
            switch lower {
            case "@today":
                let today = cal.startOfDay(for: Date())
                tokenLengthUTF16 = (token as NSString).length
                mutation = { meta in
                    meta.dueDate = today
                    meta.hasTime = false
                }
            case "@tomorrow":
                let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
                tokenLengthUTF16 = (token as NSString).length
                mutation = { meta in
                    meta.dueDate = tomorrow
                    meta.hasTime = false
                }
            case "!1", "!low":
                tokenLengthUTF16 = (token as NSString).length
                mutation = { $0.priority = .low }
            case "!2", "!med", "!medium":
                tokenLengthUTF16 = (token as NSString).length
                mutation = { $0.priority = .medium }
            case "!3", "!high":
                tokenLengthUTF16 = (token as NSString).length
                mutation = { $0.priority = .high }
            case "!flag":
                tokenLengthUTF16 = (token as NSString).length
                mutation = { $0.isFlagged = true }
            default:
                break
            }
        }

        guard let mutateMeta = mutation, tokenLengthUTF16 > 0 else { return false }

        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: sel)
        var deleteStart = sel.location - tokenLengthUTF16
        var deleteLen = tokenLengthUTF16
        // Also eat one preceding space if there was one right before the token (so we don't leave trailing double space)
        if deleteStart > info.contentRange.location && (storage.string as NSString).character(at: deleteStart - 1) == 32 {
            deleteStart -= 1
            deleteLen += 1
        }

        isUpdatingInternally = true
        storage.beginEditing()
        storage.deleteCharacters(in: NSRange(location: deleteStart, length: deleteLen))
        storage.endEditing()
        isUpdatingInternally = false

        var paragraphs = currentParagraphs()
        if let idx = paragraphs.firstIndex(where: { $0.id == info.id }) {
            var meta = paragraphs[idx].taskMeta ?? TaskMetadata()
            mutateMeta(&meta)
            paragraphs[idx].taskMeta = meta
            replaceStorageWithParagraphs(paragraphs, preservingSelection: false, registerUndo: false)
            let safeCaret = min(deleteStart, textStorage?.length ?? 0)
            setSelectedRange(NSRange(location: safeCaret, length: 0))
            registerUndoSnapshot(beforeSnapshot, actionName: L10n.t("更新任务", "Update Task"))
            emitDocumentChange()
        }
        return true
    }

    // MARK: - Live Math Notes Evaluation

    public func evaluateAndApplyMathNotes() {
        guard let storage = textStorage else { return }
        // Fast-path: a result needs an `=` sign or an existing overlay (e.g. after deleting `=`).
        let nsStr = storage.string as NSString
        guard nsStr.range(of: "=", options: .literal).location != NSNotFound
            || findMathOverlayRange(in: NSRange(location: 0, length: storage.length), storage: storage) != nil else {
            return
        }
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        guard !infos.isEmpty else { return }

        let segmentCleanLines = infos.map { cleanTextExcludingMathOverlay(for: $0, in: storage) }
        let allLines = siblingLinesBefore + segmentCleanLines + siblingLinesAfter
        let offset = siblingLinesBefore.count

        let evaluations = Self.sharedMathEngine.evaluateLines(allLines)

        let originalCaret = selectedRange().location
        var updatedCaret = originalCaret
        var didMutate = false

        isUpdatingInternally = true
        storage.beginEditing()

        for info in infos.reversed() {
            let lineIdx = offset + info.index
            guard evaluations.indices.contains(lineIdx) else { continue }
            let cleanLine = segmentCleanLines[info.index].trimmingCharacters(in: .whitespaces)
            let existingOverlay = findMathOverlayRange(in: info.contentRange, storage: storage)

            if cleanLine.hasSuffix("="), let eval = evaluations[lineIdx].evaluation {
                let desiredText = " \(eval.formattedResult)"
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
                let overlayAttrs = RichNoteConverter.mathOverlayAttributes(
                    result: eval.formattedResult,
                    paragraphBase: base,
                    paragraphStyle: info.style,
                    settings: settings
                )

                if let existingOverlay {
                    let currentOverlayStr = (storage.string as NSString).substring(with: existingOverlay)
                    if currentOverlayStr != desiredText {
                        let delta = (desiredText as NSString).length - existingOverlay.length
                        storage.replaceCharacters(in: existingOverlay, with: NSAttributedString(string: desiredText, attributes: overlayAttrs))
                        if updatedCaret >= NSMaxRange(existingOverlay) {
                            updatedCaret += delta
                        }
                        didMutate = true
                    }
                } else {
                    let insertLoc = NSMaxRange(info.contentRange)
                    let attr = NSAttributedString(string: desiredText, attributes: overlayAttrs)
                    storage.insert(attr, at: insertLoc)
                    if updatedCaret >= insertLoc {
                        updatedCaret += attr.length
                    }
                    didMutate = true
                }
            } else if let existingOverlay {
                let delta = -existingOverlay.length
                storage.deleteCharacters(in: existingOverlay)
                if updatedCaret >= NSMaxRange(existingOverlay) {
                    updatedCaret += delta
                } else if updatedCaret > existingOverlay.location {
                    updatedCaret = existingOverlay.location
                }
                didMutate = true
            }
        }

        storage.endEditing()
        isUpdatingInternally = false

        if didMutate {
            let clamped = max(0, min(updatedCaret, storage.length))
            setSelectedRange(NSRange(location: clamped, length: 0))
            if typingAttributes[.aexusMathResultOverlay] != nil {
                typingAttributes.removeValue(forKey: .aexusMathResultOverlay)
                typingAttributes.removeValue(forKey: .aexusMathResult)
                typingAttributes[.foregroundColor] = NSColor.labelColor
            }
            recalculateIntrinsicHeight()
            emitDocumentChange()
        }
    }

    private func cleanTextExcludingMathOverlay(for info: ParagraphLayoutInfo, in storage: NSAttributedString) -> String {
        guard info.contentRange.length > 0 else { return "" }
        let nsStr = storage.string as NSString
        var clean = ""
        storage.enumerateAttributes(in: info.contentRange, options: []) { attrs, spanRange, _ in
            if (attrs[.aexusMathResultOverlay] as? Bool) == true { return }
            clean += nsStr.substring(with: spanRange)
        }
        return clean
    }

    private func findMathOverlayRange(in contentRange: NSRange, storage: NSAttributedString) -> NSRange? {
        guard contentRange.length > 0 else { return nil }
        var found: NSRange?
        storage.enumerateAttribute(.aexusMathResultOverlay, in: contentRange, options: []) { value, range, stop in
            if (value as? Bool) == true {
                found = range
                stop.pointee = true
            }
        }
        return found
    }

    // MARK: - Smart Trigger Detection (`>>`, `[[`, `#`, `/`)

    public func updateSmartTrigger() {
        guard isEditable, let storage = textStorage, selectedRange().length == 0 else {
            onSmartTriggerChange?(nil)
            return
        }
        let caret = selectedRange().location
        guard let info = activeParagraphInfo(), info.style != .monostyled else {
            onSmartTriggerChange?(nil)
            return
        }
        let lineStart = info.contentRange.location
        guard caret >= lineStart && caret <= storage.length else {
            onSmartTriggerChange?(nil)
            return
        }

        let prefixLen = caret - lineStart
        guard prefixLen > 0 else {
            onSmartTriggerChange?(nil)
            return
        }
        let beforeCaret = (storage.string as NSString).substring(with: NSRange(location: lineStart, length: prefixLen))
        guard let match = SmartTriggerMatcher.match(in: beforeCaret, paragraphStyle: info.style) else {
            onSmartTriggerChange?(nil)
            return
        }

        let triggerLoc = lineStart + match.utf16Offset
        let caretRects = currentCaretRects()
        onSmartTriggerChange?(SmartTriggerState(
            segmentId: segmentId,
            kind: match.kind,
            triggerRange: NSRange(location: triggerLoc, length: caret - triggerLoc),
            caretRectInScreen: caretRects.screen,
            caretRectInTextView: caretRects.view
        ))
    }

    private func currentCaretRects() -> (screen: CGRect, view: CGRect) {
        let sel = selectedRange()
        let screenRect = firstRect(forCharacterRange: sel, actualRange: nil)
        var viewRect = CGRect(x: textContainerOrigin.x, y: textContainerOrigin.y + 20, width: 2, height: 18)
        if let layoutManager, let textContainer {
            let storageLen = textStorage?.length ?? 0
            if storageLen > 0 {
                let charIdx = min(sel.location, storageLen - 1)
                let glyphIdx = layoutManager.glyphIndexForCharacter(at: charIdx)
                if glyphIdx < layoutManager.numberOfGlyphs {
                    let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIdx, length: 1), in: textContainer)
                    viewRect = glyphRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                }
            } else if layoutManager.extraLineFragmentRect.height > 0 {
                viewRect = layoutManager.extraLineFragmentRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            }
        }
        return (screenRect, viewRect)
    }

    // MARK: - Trigger Insertion Helpers

    public func insertNoteLink(_ link: InlineLink, replacing triggerRange: NSRange? = nil) {
        guard isEditable, let storage = textStorage else { return }
        let replaceRange = validReplaceRange(triggerRange)
        let displayTitle: String
        switch link {
        case .note(_, let title): displayTitle = title
        case .url(let urlString): displayTitle = urlString
        }

        let info = activeParagraphInfo()
        let style = info?.style ?? .body
        let base = RichNoteConverter.baseAttributes(
            for: style,
            settings: settings,
            paragraphId: info?.id ?? UUID(),
            isChecked: info?.isChecked ?? false,
            indentLevel: info?.indentLevel ?? 0,
            isCollapsed: info?.isCollapsed ?? false,
            codeLanguage: info?.codeLanguage,
            alignment: info?.alignment ?? .leading
        )

        let linkRun = TextRun(text: displayTitle, link: link)
        let linkAttrs = RichNoteConverter.runAttributes(
            for: linkRun,
            paragraphStyle: style,
            paragraphBase: base,
            isChecked: info?.isChecked ?? false,
            settings: settings
        )

        let composite = NSMutableAttributedString(string: displayTitle, attributes: linkAttrs)
        composite.append(NSAttributedString(string: " ", attributes: base))

        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        isUpdatingInternally = true
        storage.beginEditing()
        storage.replaceCharacters(in: replaceRange, with: composite)
        storage.endEditing()
        isUpdatingInternally = false

        let newCaret = replaceRange.location + composite.length
        setSelectedRange(NSRange(location: newCaret, length: 0))
        typingAttributes = base
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        registerUndoSnapshot(beforeSnapshot, actionName: L10n.t("插入链接", "Insert Link"))
        onSmartTriggerChange?(nil)
        recalculateIntrinsicHeight()
        emitDocumentChange()
    }

    public func insertTag(_ rawTagName: String, replacing triggerRange: NSRange? = nil) {
        guard isEditable, let storage = textStorage else { return }
        let cleaned = rawTagName.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        guard !cleaned.isEmpty else { return }
        let replaceRange = validReplaceRange(triggerRange)

        let info = activeParagraphInfo()
        let style = info?.style ?? .body
        let base = RichNoteConverter.baseAttributes(
            for: style,
            settings: settings,
            paragraphId: info?.id ?? UUID(),
            isChecked: info?.isChecked ?? false,
            indentLevel: info?.indentLevel ?? 0,
            isCollapsed: info?.isCollapsed ?? false,
            codeLanguage: info?.codeLanguage,
            alignment: info?.alignment ?? .leading
        )

        let tagRun = TextRun(text: "#\(cleaned)", tagName: cleaned)
        let tagAttrs = RichNoteConverter.runAttributes(
            for: tagRun,
            paragraphStyle: style,
            paragraphBase: base,
            isChecked: info?.isChecked ?? false,
            settings: settings
        )

        let composite = NSMutableAttributedString(string: "#\(cleaned)", attributes: tagAttrs)
        composite.append(NSAttributedString(string: " ", attributes: base))

        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        isUpdatingInternally = true
        storage.beginEditing()
        storage.replaceCharacters(in: replaceRange, with: composite)
        storage.endEditing()
        isUpdatingInternally = false

        let newCaret = replaceRange.location + composite.length
        setSelectedRange(NSRange(location: newCaret, length: 0))
        typingAttributes = base
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        registerUndoSnapshot(beforeSnapshot, actionName: L10n.t("插入标签", "Insert Tag"))
        onSmartTriggerChange?(nil)
        recalculateIntrinsicHeight()
        emitDocumentChange()
    }

    public func removeTriggerRange(_ triggerRange: NSRange) {
        guard isEditable,
              let storage = textStorage,
              triggerRange.location >= 0,
              NSMaxRange(triggerRange) <= storage.length else { return }
        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        isUpdatingInternally = true
        storage.beginEditing()
        storage.deleteCharacters(in: triggerRange)
        storage.endEditing()
        isUpdatingInternally = false
        setSelectedRange(NSRange(location: triggerRange.location, length: 0))
        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
        registerUndoSnapshot(beforeSnapshot, actionName: L10n.t("移除触发词", "Remove Trigger"))
        onSmartTriggerChange?(nil)
        recalculateIntrinsicHeight()
        emitDocumentChange()
    }

    private func redecorateActiveParagraph() {
        guard let storage = textStorage, let info = activeParagraphInfo(), info.contentRange.length > 0 else { return }
        isUpdatingInternally = true
        storage.beginEditing()
        RichNoteConverter.applyLiveInlineDecorations(to: storage, range: info.contentRange, settings: settings)
        storage.endEditing()
        isUpdatingInternally = false
    }
}
