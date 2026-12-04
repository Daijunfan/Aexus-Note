import Foundation
import AppKit
import AexusCore

// MARK: - Native Clipboard Transfer

extension AppleNotesTextView {
    private struct AexusClipboardPayload: Codable {
        let paragraphs: [RichParagraph]
        let isInlineFragment: Bool
        let endsWithNewline: Bool
    }

    /// Extracts clean normalized plain text from `.string`, or falls back to sanitized `.rtfd` / `.rtf` / `.html`
    /// so external rich formats NEVER inject foreign fonts, hardcoded black/white colors, or broken indents.
    internal static func extractPlainText(from pb: NSPasteboard) -> String? {
        let raw: String?
        if let str = pb.string(forType: .string) {
            raw = str
        } else if let rtfd = pb.data(forType: .rtfd),
                  let attr = NSAttributedString(rtfd: rtfd, documentAttributes: nil) {
            raw = attr.string
        } else if let rtf = pb.data(forType: .rtf),
                  let attr = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            raw = attr.string
        } else if let html = pb.data(forType: .html),
                  let attr = try? NSAttributedString(
                    data: html,
                    options: [
                        .documentType: NSAttributedString.DocumentType.html,
                        .characterEncoding: String.Encoding.utf8.rawValue
                    ],
                    documentAttributes: nil
                  ) {
            raw = attr.string
        } else {
            raw = nil
        }
        guard let raw else { return nil }
        return raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FFFC}", with: "")
    }

    internal func writeSelectionToPasteboard(_ pb: NSPasteboard, range sel: NSRange) {
        guard sel.length > 0, let storage = textStorage, NSMaxRange(sel) <= storage.length else { return }
        let sub = storage.attributedSubstring(from: sel)
        let rawStr = sub.string
        let containsNewline = rawStr.contains("\n")
        let endsWithNewline = rawStr.hasSuffix("\n")

        // Avoid inventing a phantom styled trailing paragraph when a selection ends with `\n` (e.g. triple-click)
        let paragraphs: [RichParagraph]
        if rawStr == "\n" {
            paragraphs = [RichParagraph(style: .body, runs: [TextRun(text: "")])]
        } else if endsWithNewline {
            let trimmedSub = sub.attributedSubstring(from: NSRange(location: 0, length: sub.length - 1))
            paragraphs = RichNoteConverter.toParagraphs(from: trimmedSub)
        } else {
            paragraphs = RichNoteConverter.toParagraphs(from: sub)
        }

        // Single-line selection (even if user dragged past line end or triple-clicked including the single trailing `\n`)
        // is an inline fragment: pasting it MUST insert inline at the caret adopting the destination paragraph's style,
        // NEVER cloning `.numberedList` / `.title` / `.heading` block styles or spawning an unwanted new list item!
        let isSingleLineWithOptionalTrailingNewline = paragraphs.count == 1
            && !(rawStr == "\n")
            && (!containsNewline || (endsWithNewline && !paragraphs[0].plainText.isEmpty))
        let isInlineFragment = isSingleLineWithOptionalTrailingNewline
        let effectiveEndsWithNewline = isInlineFragment ? false : endsWithNewline
        let payload = AexusClipboardPayload(
            paragraphs: paragraphs,
            isInlineFragment: isInlineFragment,
            endsWithNewline: effectiveEndsWithNewline
        )

        // Build clean plain text preserving inline LaTeX (`$...$`) and Math Notes answers (`= 4`)
        var plainText = paragraphs.map { p in
            p.runs.map { run in
                if let latex = run.latexExpression, !latex.isEmpty {
                    return "$\(latex)$"
                }
                if let mathResult = run.mathResult, !mathResult.isEmpty,
                   run.text.trimmingCharacters(in: .whitespaces).hasSuffix("=") {
                    return "\(run.text) \(mathResult)"
                }
                return run.text
            }.joined()
        }.joined(separator: "\n")
        if endsWithNewline {
            plainText += "\n"
        }

        let hasInlineLaTeX = paragraphs.contains { p in
            p.runs.contains { ($0.latexExpression?.isEmpty == false) }
        }

        pb.clearContents()
        pb.setString(plainText, forType: .string)
        if let encoded = try? JSONEncoder().encode(payload) {
            pb.setData(encoded, forType: Self.aexusParagraphsPasteboardType)
        }
        if !hasInlineLaTeX,
           let rtf = try? sub.data(from: NSRange(location: 0, length: sub.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtf, forType: .rtf)
        }
    }

    /// Public helper so tests can copy the active selection into an isolated `NSPasteboard`.
    public func copySelection(to pb: NSPasteboard) {
        let sel = selectedRange()
        guard sel.length > 0 else { return }
        writeSelectionToPasteboard(pb, range: sel)
    }

    /// Processes a pasteboard through the native media / lossless-rich / Markdown / LaTeX / clean plain-text pipeline.
    /// Guarantees inline fragments ALWAYS paste at the exact caret adopting the destination block style, multi-line
    /// rich text splits cleanly at the caret with Undo support, and external RTF/HTML never injects foreign styles.
    @discardableResult
    public func pasteFromPasteboard(_ pb: NSPasteboard) -> Bool {
        guard isEditable else { return false }

        let activeInfo = activeParagraphInfo()
        let isInCodeBlock = (activeInfo?.style == .monostyled)

        // 1. Internal Aexus clipboard payload (lossless inline runs + clean multi-paragraph insertion at caret)
        if let data = pb.data(forType: Self.aexusParagraphsPasteboardType) {
            let payload: AexusClipboardPayload?
            if let decoded = try? JSONDecoder().decode(AexusClipboardPayload.self, from: data) {
                payload = decoded
            } else if let legacyParagraphs = try? JSONDecoder().decode([RichParagraph].self, from: data),
                      !legacyParagraphs.isEmpty {
                payload = AexusClipboardPayload(
                    paragraphs: legacyParagraphs,
                    isInlineFragment: legacyParagraphs.count == 1,
                    endsWithNewline: false
                )
            } else {
                payload = nil
            }

            if let payload, !payload.paragraphs.isEmpty {
                if isInCodeBlock {
                    var plain = payload.paragraphs.map(\.plainText).joined(separator: "\n")
                    if payload.endsWithNewline { plain += "\n" }
                    insertPlainTextMatchingParagraphStyle(plain)
                    return true
                }
                insertRichParagraphsAtSelection(
                    payload.paragraphs,
                    isInlineFragment: payload.isInlineFragment,
                    endsWithNewline: payload.endsWithNewline,
                    forcePlainStyle: false,
                    actionName: L10n.t("粘贴", "Paste")
                )
                return true
            }
        }

        // 2. Finder files (images, PDFs, documents) & raw clipboard images (screenshots, browser/WeChat/Figma images)
        if importPasteboardMedia(from: pb, ignoreTextGuard: false) {
            return true
        }

        // 3. External Text (`.string` or sanitized `.rtfd`/`.rtf`/`.html`) + Intelligent Markdown/LaTeX paste
        if let rawNormalized = Self.extractPlainText(from: pb) {
            if isInCodeBlock {
                insertPlainTextMatchingParagraphStyle(rawNormalized)
                return true
            }

            // If user copied a single external line with an incidental trailing `\n` (e.g. `"hello\n"` or `"**bold**\n"`),
            // trim that trailing newline so pasting never spawns an unwanted empty 3rd paragraph.
            let isSingleLineWithTrailingNewline = rawNormalized.hasSuffix("\n")
                && rawNormalized != "\n"
                && !String(rawNormalized.dropLast()).contains("\n")
                && !String(rawNormalized.dropLast()).isEmpty
            let normalized = isSingleLineWithTrailingNewline ? String(rawNormalized.dropLast()) : rawNormalized

            if ImportExportService.looksLikeMarkdownOrLaTeX(normalized) {
                let isSingleLine = !normalized.contains("\n")
                let currentLineText: String = {
                    guard let storage = textStorage, let info = activeInfo else { return "" }
                    return (storage.string as NSString).substring(with: info.contentRange)
                }()
                let sel = selectedRange()
                let replacingEntireLine = (activeInfo != nil && sel.location == activeInfo!.contentRange.location && NSMaxRange(sel) == NSMaxRange(activeInfo!.contentRange))
                let targetLineEmpty = currentLineText.trimmingCharacters(in: .whitespaces).isEmpty || replacingEntireLine

                let parsed = ImportExportService().parseMarkdown(normalized)
                let hasNonRichBlockSegments = parsed.segments.contains { seg in
                    if case .richText = seg { return false }
                    return true
                }

                // Single-line block-only prefix pasted mid-sentence (e.g. `# comment`, `> foo`, `---`) MUST stay plain text!
                if isSingleLine && !targetLineEmpty {
                    let hasOnlyRichBodyWithInline = !hasNonRichBlockSegments && {
                        if case .richText(_, let paras) = parsed.segments.first,
                           paras.count == 1,
                           paras[0].style == .body {
                            return true
                        }
                        return false
                    }()
                    if hasOnlyRichBodyWithInline,
                       case .richText(_, let paras) = parsed.segments.first {
                        insertRichParagraphsAtSelection(
                            paras,
                            isInlineFragment: true,
                            endsWithNewline: false,
                            forcePlainStyle: false,
                            actionName: L10n.t("粘贴", "Paste")
                        )
                        return true
                    } else {
                        insertPlainTextMatchingParagraphStyle(normalized)
                        return true
                    }
                }

                if hasNonRichBlockSegments {
                    // Genuine multi-block document (contains GFM Table, Display LaTeX `$$...$$`, or Divider):
                    // delete any active selection first so it never stays orphaned, then splice cleanly!
                    if sel.length > 0, let storage = textStorage, NSMaxRange(sel) <= storage.length {
                        isUpdatingInternally = true
                        storage.beginEditing()
                        storage.deleteCharacters(in: sel)
                        storage.endEditing()
                        isUpdatingInternally = false
                        setSelectedRange(NSRange(location: sel.location, length: 0))
                        syncTrailingEmptyParagraphAttributesAfterDirectEdit()
                    }
                    emitDocumentChange()
                    onPasteParsedDocument?(parsed)
                    return true
                }

                // Pure rich-text Markdown (headings, lists, bold, links, inline LaTeX):
                // ALWAYS insert directly at the exact caret with full Undo — never scramble via spliceDocument!
                let allParas: [RichParagraph] = parsed.segments.flatMap { seg -> [RichParagraph] in
                    if case .richText(_, let paras) = seg { return paras }
                    return []
                }
                if !allParas.isEmpty {
                    let treatInline = isSingleLine && allParas.count == 1 && allParas[0].style == .body
                    insertRichParagraphsAtSelection(
                        allParas,
                        isInlineFragment: treatInline,
                        endsWithNewline: normalized.hasSuffix("\n"),
                        forcePlainStyle: false,
                        actionName: L10n.t("粘贴", "Paste")
                    )
                    return true
                }
            }

            // 4. Clean plain text matching active paragraph typography (with unique IDs & smart multi-line styles)
            insertPlainTextMatchingParagraphStyle(normalized)
            return true
        }

        return false
    }

    @discardableResult
    internal func importPasteboardMedia(from pb: NSPasteboard, ignoreTextGuard: Bool) -> Bool {
        guard let store = attachmentStore else { return false }

        // Check Finder file URLs first (Finder puts both fileURL AND an icon TIFF on the pasteboard)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let existingURLs = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
            var importedAny = false
            for url in existingURLs {
                if let attachment = try? store.importFile(from: url, noteId: noteId) {
                    onAttachmentAdded?(attachment)
                    importedAny = true
                }
            }
            if importedAny {
                return true
            }
        }

        // Check raw clipboard image data (PNG, JPEG, HEIC, WebP, GIF, TIFF, NSImage)
        if let extracted = Self.extractImageData(from: pb, ignoreTextGuard: ignoreTextGuard) {
            let stamp = Int(Date().timeIntervalSince1970)
            let filename = "Image-\(stamp).\(extracted.fileExtension)"
            if let attachment = try? store.saveData(
                extracted.data,
                noteId: noteId,
                filename: filename,
                kind: .image,
                mimeType: extracted.mimeType,
                utTypeIdentifier: extracted.utTypeIdentifier
            ) {
                onAttachmentAdded?(attachment)
                return true
            }
        }

        return false
    }

    /// Sanitizes copied inline runs when pasting into a destination paragraph:
    /// strips transient math results and (for plain/code paste) all inline traits.
    private func sanitizedRunsForPaste(_ runs: [TextRun], stripInlineFormatting: Bool, targetStyle: ParagraphStyle) -> [TextRun] {
        var result: [TextRun] = []
        for run in runs {
            if stripInlineFormatting || targetStyle == .monostyled {
                let text: String
                if let latex = run.latexExpression, !latex.isEmpty {
                    text = "$\(latex)$"
                } else {
                    text = run.text
                }
                if !text.isEmpty {
                    result.append(TextRun(text: text))
                }
            } else {
                var clean = run
                // Never carry transient fontSizeDelta from a resized snippet unless explicitly desired;
                // preserve semantic inline emphasis, highlight, color, link, tag, and inline LaTeX.
                clean.mathResult = nil
                if clean.latexExpression != nil || !clean.text.isEmpty {
                    result.append(clean)
                }
            }
        }
        return result
    }

    /// Unified, caret-exact, Undo-safe insertion of single- or multi-paragraph content directly into `textStorage`.
    /// - Replaces any active selection `selectedRange()` cleanly.
    /// - Splits the current paragraph at the exact caret position (`prefixRuns` + pasted + `suffixRuns`).
    /// - Inline fragments ALWAYS adopt the destination paragraph's block style (never spawning orphan `.numberedList`/`.title` lines).
    /// - Multi-line pastes assign unique `UUID()`s, place the caret at the exact end of pasted text, synchronize
    ///   `trailingEmptyParagraphAttributes`, redecorate all affected paragraphs, and support full `⌘Z` / `⇧⌘Z`.
    private func insertRichParagraphsAtSelection(
        _ pastedParagraphs: [RichParagraph],
        isInlineFragment: Bool,
        endsWithNewline: Bool,
        forcePlainStyle: Bool,
        actionName: String = L10n.t("粘贴", "Paste")
    ) {
        guard let storage = textStorage, !pastedParagraphs.isEmpty else { return }

        let beforeSnapshot = EditorDocumentSnapshot(paragraphs: currentParagraphs(), selectedRange: selectedRange())
        let replaceRange = validReplaceRange(nil)
        let infos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        guard !infos.isEmpty else { return }

        let startParaIdx = infos.first(where: {
            replaceRange.location >= $0.fullRange.location && replaceRange.location <= NSMaxRange($0.contentRange)
        })?.index ?? max(0, infos.count - 1)

        let selEnd = NSMaxRange(replaceRange)
        let endParaIdx = infos.first(where: {
            selEnd >= $0.fullRange.location && selEnd <= NSMaxRange($0.contentRange)
        })?.index ?? max(startParaIdx, infos.count - 1)

        let startInfo = infos[startParaIdx]
        let endInfo = infos[endParaIdx]

        // Extract exact prefix runs before `replaceRange.location` and suffix runs after `NSMaxRange(replaceRange)`
        let prefixLen = max(0, replaceRange.location - startInfo.contentRange.location)
        let prefixRuns: [TextRun]
        if prefixLen > 0 && startInfo.contentRange.location + prefixLen <= storage.length {
            let prefixSub = storage.attributedSubstring(from: NSRange(location: startInfo.contentRange.location, length: prefixLen))
            prefixRuns = RichNoteConverter.toParagraphs(from: prefixSub).first?.runs.filter { !$0.text.isEmpty || $0.latexExpression != nil } ?? []
        } else {
            prefixRuns = []
        }

        let suffixLen = max(0, NSMaxRange(endInfo.contentRange) - selEnd)
        let suffixRuns: [TextRun]
        if suffixLen > 0 && selEnd + suffixLen <= storage.length {
            let suffixSub = storage.attributedSubstring(from: NSRange(location: selEnd, length: suffixLen))
            suffixRuns = RichNoteConverter.toParagraphs(from: suffixSub).first?.runs.filter { !$0.text.isEmpty || $0.latexExpression != nil } ?? []
        } else {
            suffixRuns = []
        }

        let hasPrefix = !prefixRuns.isEmpty
        let hasSuffix = !suffixRuns.isEmpty
        let destStyle = startInfo.style
        let destIndent = startInfo.indentLevel
        let destAlign = startInfo.alignment
        let destCodeLang = startInfo.codeLanguage
        let destChecked = startInfo.isChecked
        let targetLineCompletelyEmpty = !hasPrefix && !hasSuffix && startParaIdx == endParaIdx

        var items = pastedParagraphs
        if endsWithNewline {
            if hasSuffix {
                // Preserve the surviving tail paragraph's original style/id when pasting newline-terminated text
                // (e.g. triple-click copy `"LineX\n"` pasted over `"Line0\n"` keeps Line 1's style intact!)
                items.append(RichParagraph(
                    id: endInfo.id,
                    style: endInfo.style,
                    runs: [TextRun(text: "")],
                    isChecked: endInfo.isChecked,
                    indentLevel: endInfo.indentLevel,
                    isCollapsed: endInfo.isCollapsed,
                    codeLanguage: endInfo.codeLanguage,
                    alignment: endInfo.alignment
                ))
            } else {
                let trailingStyle: ParagraphStyle = (destStyle == .monostyled) ? .monostyled : .body
                items.append(RichParagraph(style: trailingStyle, runs: [TextRun(text: "")], codeLanguage: destStyle == .monostyled ? destCodeLang : nil))
            }
        }

        var spliced: [RichParagraph] = []
        var caretOffsetInLastPastedPara = 0

        if isInlineFragment && items.count == 1 {
            // Single-line inline paste: ALWAYS stays inside destination paragraph adopting its block style!
            let pastedRuns = sanitizedRunsForPaste(items[0].runs, stripInlineFormatting: forcePlainStyle, targetStyle: destStyle)
            let beforeCaretRuns = prefixRuns + pastedRuns
            let combinedRuns = beforeCaretRuns + suffixRuns
            let finalRuns = combinedRuns.isEmpty ? [TextRun(text: "")] : combinedRuns

            let para = RichParagraph(
                id: startInfo.id,
                style: destStyle,
                runs: finalRuns,
                isChecked: destStyle == .checklist ? destChecked : false,
                indentLevel: destIndent,
                isCollapsed: (destStyle == .heading || destStyle == .subheading) ? startInfo.isCollapsed : false,
                codeLanguage: destStyle == .monostyled ? destCodeLang : nil,
                alignment: destAlign
            )
            spliced = [para]

            let prefixAndPastePara = RichParagraph(
                id: startInfo.id,
                style: destStyle,
                runs: beforeCaretRuns.isEmpty ? [TextRun(text: "")] : beforeCaretRuns,
                isChecked: para.isChecked,
                indentLevel: para.indentLevel,
                isCollapsed: para.isCollapsed,
                codeLanguage: para.codeLanguage,
                alignment: para.alignment
            )
            caretOffsetInLastPastedPara = RichNoteConverter.toAttributedString(from: [prefixAndPastePara], settings: settings).length
        } else {
            for (idx, item) in items.enumerated() {
                let isFirst = (idx == 0)
                let isLast = (idx == items.count - 1)

                let paraStyle: ParagraphStyle
                let paraIndent: Int
                let paraChecked: Bool
                let paraCollapsed: Bool
                let paraCodeLang: String?
                let paraAlign: ParagraphAlignment
                let paraId: UUID

                if destStyle == .monostyled {
                    paraStyle = .monostyled
                    paraIndent = destIndent
                    paraChecked = false
                    paraCollapsed = false
                    paraCodeLang = destCodeLang
                    paraAlign = destAlign
                    paraId = isFirst ? startInfo.id : UUID()
                } else if forcePlainStyle {
                    if isFirst {
                        paraStyle = destStyle
                        paraIndent = destIndent
                        paraChecked = destStyle == .checklist ? destChecked : false
                        paraCollapsed = (destStyle == .heading || destStyle == .subheading) ? startInfo.isCollapsed : false
                        paraCodeLang = destStyle == .monostyled ? destCodeLang : nil
                        paraAlign = destAlign
                        paraId = startInfo.id
                    } else {
                        // Headings/Titles continue as `.body` on subsequent plain lines; lists continue as unchecked same-list!
                        if destStyle == .title || destStyle == .heading || destStyle == .subheading {
                            paraStyle = .body
                            paraIndent = 0
                        } else {
                            paraStyle = destStyle
                            paraIndent = destIndent
                        }
                        paraChecked = false
                        paraCollapsed = false
                        paraCodeLang = nil
                        paraAlign = destAlign
                        paraId = UUID()
                    }
                } else {
                    if isFirst && (hasPrefix || (targetLineCompletelyEmpty && destStyle.isListStyle && item.style == .body)) {
                        paraStyle = destStyle
                        paraIndent = destIndent
                        paraChecked = destStyle == .checklist ? destChecked : false
                        paraCollapsed = (destStyle == .heading || destStyle == .subheading) ? startInfo.isCollapsed : false
                        paraCodeLang = destStyle == .monostyled ? destCodeLang : nil
                        paraAlign = destAlign
                        paraId = startInfo.id
                    } else if !isFirst && targetLineCompletelyEmpty && destStyle.isListStyle && item.style == .body {
                        paraStyle = destStyle
                        paraIndent = destIndent
                        paraChecked = false
                        paraCollapsed = false
                        paraCodeLang = nil
                        paraAlign = destAlign
                        paraId = UUID()
                    } else {
                        paraStyle = item.style
                        paraIndent = item.indentLevel
                        paraChecked = item.style == .checklist ? item.isChecked : false
                        paraCollapsed = (item.style == .heading || item.style == .subheading) ? item.isCollapsed : false
                        paraCodeLang = item.style == .monostyled ? item.codeLanguage : nil
                        paraAlign = item.alignment
                        paraId = isFirst ? startInfo.id : UUID()
                    }
                }

                let sanitized = sanitizedRunsForPaste(item.runs, stripInlineFormatting: forcePlainStyle, targetStyle: paraStyle)
                let beforeCaretRuns: [TextRun] = isFirst ? (prefixRuns + sanitized) : sanitized
                if isLast {
                    let measurePara = RichParagraph(
                        id: paraId,
                        style: paraStyle,
                        runs: beforeCaretRuns.isEmpty ? [TextRun(text: "")] : beforeCaretRuns,
                        isChecked: paraChecked,
                        indentLevel: paraIndent,
                        isCollapsed: paraCollapsed,
                        codeLanguage: paraCodeLang,
                        alignment: paraAlign
                    )
                    caretOffsetInLastPastedPara = RichNoteConverter.toAttributedString(from: [measurePara], settings: settings).length
                }

                let finalRuns = isLast ? (beforeCaretRuns + suffixRuns) : beforeCaretRuns
                spliced.append(RichParagraph(
                    id: paraId,
                    style: paraStyle,
                    runs: finalRuns.isEmpty ? [TextRun(text: "")] : finalRuns,
                    isChecked: paraChecked,
                    indentLevel: paraIndent,
                    isCollapsed: paraCollapsed,
                    codeLanguage: paraCodeLang,
                    alignment: paraAlign
                ))
            }
        }

        var allParagraphs = beforeSnapshot.paragraphs
        let clampedStart = min(max(0, startParaIdx), max(0, allParagraphs.count - 1))
        let clampedEnd = min(max(clampedStart, endParaIdx), max(0, allParagraphs.count - 1))
        if allParagraphs.isEmpty {
            allParagraphs = spliced
        } else {
            allParagraphs.replaceSubrange(clampedStart...clampedEnd, with: spliced)
        }

        let targetLastParaIdx = clampedStart + spliced.count - 1
        replaceStorageWithParagraphs(
            allParagraphs,
            preservingSelection: false,
            targetParagraphIndex: targetLastParaIdx,
            registerUndo: false
        )

        let updatedInfos = RichNoteConverter.paragraphInfos(
            in: storage,
            trailingParagraphAttributes: effectiveTrailingParagraphAttributes
        )
        let newCaret: Int
        if updatedInfos.indices.contains(targetLastParaIdx) {
            let paraStart = updatedInfos[targetLastParaIdx].contentRange.location
            let paraEnd = NSMaxRange(updatedInfos[targetLastParaIdx].contentRange)
            newCaret = min(paraEnd, paraStart + caretOffsetInLastPastedPara)
        } else {
            newCaret = storage.length
        }

        setSelectedRange(NSRange(location: newCaret, length: 0))
        clampSelectionOutOfHiddenRanges()
        if allParagraphs.indices.contains(targetLastParaIdx) {
            let p = allParagraphs[targetLastParaIdx]
            typingAttributes = RichNoteConverter.baseAttributes(
                for: p.style,
                settings: settings,
                paragraphId: p.id,
                isChecked: p.isChecked,
                indentLevel: p.indentLevel,
                isCollapsed: p.isCollapsed,
                codeLanguage: p.codeLanguage,
                alignment: p.alignment
            )
        }

        registerUndoSnapshot(beforeSnapshot, actionName: actionName)
        publishActiveFormattingState()
        updateInsertionPointStateAndRestartTimer(true)
        needsDisplay = true
        emitDocumentChange()
    }

    internal func insertPlainTextMatchingParagraphStyle(_ text: String) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawEndsWithNewline = normalized.hasSuffix("\n")
        let body = rawEndsWithNewline ? String(normalized.dropLast()) : normalized
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let paragraphs = (lines.isEmpty ? [""] : lines).map { line in
            RichParagraph(style: .body, runs: [TextRun(text: line)])
        }
        // If user copied a single line with an incidental trailing `\n` (e.g. dragged past line end in another app),
        // keep it inline instead of spawning an unwanted extra empty paragraph/list item.
        let suppressSingleTrailingNewline = rawEndsWithNewline
            && normalized != "\n"
            && lines.count == 1
            && !lines[0].isEmpty
        let effectiveEndsWithNewline = suppressSingleTrailingNewline ? false : rawEndsWithNewline
        let isInline = !effectiveEndsWithNewline && paragraphs.count == 1
        insertRichParagraphsAtSelection(
            paragraphs,
            isInlineFragment: isInline,
            endsWithNewline: effectiveEndsWithNewline,
            forcePlainStyle: true,
            actionName: L10n.t("粘贴", "Paste")
        )
    }
}
