import Foundation
import SwiftUI
import AppKit
import WebKit
import AexusCore

// MARK: - Native WKWebView Super Reader (EPUB / Web / HTML / Markdown / Code / PlainText / DOCX / RTF)

public struct StudyRichWebReaderView: View {
    public let document: StudyDocument
    public let payload: StudyRichDocumentPayload
    public let excerpts: [StudyExcerpt]
    public let selectedExcerptId: UUID?
    @ObservedObject public var controller: StudyReaderController
    public let paperTone: StudyPaperTone
    public let accentColor: Color
    public let accentHex: String
    public let onCreateExcerpt: (StudyExcerptDraft) -> Void
    public let onSelectExcerpt: (StudyExcerpt) -> Void
    public let onUpdateReadingPosition: (_ pageIndex: Int, _ progress: Double) -> Void

    @ObservedObject private var i18n = AexusLocalization.shared

    @State private var pendingSelection: WebSelectionState? = nil
    @State private var commentDraft: String = ""
    @State private var isCommentFieldVisible: Bool = false

    private struct WebSelectionState: Equatable {
        let text: String
        let anchorRect: CGRect
        let chapterId: String
    }

    public init(
        document: StudyDocument,
        payload: StudyRichDocumentPayload,
        excerpts: [StudyExcerpt],
        selectedExcerptId: UUID?,
        controller: StudyReaderController,
        paperTone: StudyPaperTone,
        accentColor: Color,
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        onCreateExcerpt: @escaping (StudyExcerptDraft) -> Void,
        onSelectExcerpt: @escaping (StudyExcerpt) -> Void,
        onUpdateReadingPosition: @escaping (_ pageIndex: Int, _ progress: Double) -> Void
    ) {
        self.document = document
        self.payload = payload
        self.excerpts = excerpts
        self.selectedExcerptId = selectedExcerptId
        self.controller = controller
        self.paperTone = paperTone
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.onCreateExcerpt = onCreateExcerpt
        self.onSelectExcerpt = onSelectExcerpt
        self.onUpdateReadingPosition = onUpdateReadingPosition
    }

    private var activeChapterIndex: Int {
        guard !payload.chapters.isEmpty else { return 0 }
        return min(max(0, controller.currentPageIndex), payload.chapters.count - 1)
    }

    private var activeChapter: StudyRichChapter {
        if payload.chapters.indices.contains(activeChapterIndex) {
            return payload.chapters[activeChapterIndex]
        }
        return StudyRichChapter(id: "empty-0", index: 0, title: document.title, htmlBody: "", plainText: "")
    }

    private var chapterExcerpts: [StudyExcerpt] {
        let ch = activeChapter
        return excerpts.filter { ex in
            if let cid = ex.chapterId, !cid.isEmpty {
                return StudyFlowAnchor(cid).chapterId == ch.id
            }
            return ex.pageIndex == ch.index
        }
    }

    private var renderedHTMLDocument: String {
        let bodyHTML: String
        if controller.useOriginalWebLayout, let intact = payload.originalHTML, !intact.isEmpty {
            bodyHTML = intact
        } else {
            bodyHTML = activeChapter.htmlBody
        }
        return StudyRichWebHTMLComposer.compose(
            bodyHTML: bodyHTML,
            title: payload.title,
            style: controller.useOriginalWebLayout ? .webIntact : payload.style,
            paperTone: paperTone,
            zoomScale: max(0.75, min(2.0, controller.zoomScale)),
            accentHex: accentHex,
            chapterIndex: activeChapterIndex,
            chapterCount: payload.chapters.count,
            author: payload.author,
            sourceURL: payload.sourceURL,
            isBook: payload.style == .book
        )
    }

    private var contentSignature: String {
        "\(document.id.uuidString)::\(activeChapter.id)::\(controller.useOriginalWebLayout ? "orig" : "reader")::\(i18n.isEnglish ? "en" : "zh")"
    }

    public var body: some View {
        let _ = i18n.isEnglish
        let palette = StudyPaperTonePalette.palette(for: paperTone)

        GeometryReader { geo in
            ZStack(alignment: .top) {
                StudyWebKitReaderRepresentable(
                    contentSignature: contentSignature,
                    htmlDocument: renderedHTMLDocument,
                    baseURL: payload.baseURL,
                    paperTone: paperTone,
                    zoomScale: max(0.75, min(2.0, controller.zoomScale)),
                    accentHex: accentHex,
                    excerpts: controller.showHighlights ? chapterExcerpts : [],
                    selectedExcerptId: selectedExcerptId,
                    pulseTarget: controller.pulseTarget,
                    navigationToken: controller.navigationRequestToken,
                    requestedChapterId: controller.requestedChapterId,
                    onSelectionChanged: { text, rect in
                        handleWebSelection(text: text, rect: rect)
                    },
                    onClickHighlight: { excerptId in
                        if let match = excerpts.first(where: { $0.id == excerptId }) {
                            onSelectExcerpt(match)
                        }
                    },
                    onScrollProgress: { scrollFrac in
                        let total = max(1, payload.chapters.count)
                        let overall: Double
                        if total == 1 {
                            overall = max(0.02, min(1.0, scrollFrac))
                        } else {
                            overall = (Double(activeChapterIndex) + scrollFrac) / Double(total)
                        }
                        if abs(controller.readingProgress - overall) > 0.01 {
                            controller.readingProgress = overall
                            onUpdateReadingPosition(activeChapterIndex, overall)
                        }
                    },
                    onNavigateChapterDelta: { delta in
                        let next = max(0, min(payload.chapters.count - 1, activeChapterIndex + delta))
                        if next != activeChapterIndex {
                            pendingSelection = nil
                            controller.goToPage(next)
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.backgroundColor)

                // Floating Apple-Craft Selection Popover (Color Swatches + Excerpt to Mind Map + Note + Copy — NO Cloze/Flashcard clutter)
                if let sel = pendingSelection {
                    floatingSelectionPopover(for: sel, containerSize: geo.size)
                }
            }
        }
        .onChange(of: document.id) { _, _ in
            pendingSelection = nil
            commentDraft = ""
            isCommentFieldVisible = false
            controller.useOriginalWebLayout = false
        }
        .onChange(of: activeChapterIndex) { _, _ in
            pendingSelection = nil
        }
    }

    private func handleWebSelection(text: String?, rect: CGRect?) {
        guard let raw = text else {
            if pendingSelection != nil {
                pendingSelection = nil
                isCommentFieldVisible = false
                commentDraft = ""
            }
            return
        }
        let cleaned = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            pendingSelection = nil
            return
        }

        if controller.isAutoExcerptEnabled {
            commitExcerpt(quote: cleaned, colorHex: controller.activeHighlightColorHex, comment: "")
        } else {
            let safeRect = rect ?? CGRect(x: 240, y: 80, width: 120, height: 24)
            withAnimation(StudyDesignTokens.microSpring) {
                pendingSelection = WebSelectionState(
                    text: cleaned,
                    anchorRect: safeRect,
                    chapterId: activeChapter.id
                )
            }
        }
    }

    private func commitExcerpt(quote: String, colorHex: String, comment: String) {
        let draft = StudyExcerptDraft(
            kind: .text,
            pageIndex: activeChapterIndex,
            rect: nil,
            chapterId: activeChapter.id,
            quoteText: quote,
            cardTitle: StudyReaderClozeHelper.conciseCardTitle(from: quote),
            commentText: comment,
            colorHex: colorHex,
            annotationStyle: controller.activeAnnotationStyle,
            createClozeFlashcard: false,
            clozeSourceText: nil
        )
        onCreateExcerpt(draft)
        withAnimation(StudyDesignTokens.microSpring) {
            pendingSelection = nil
            commentDraft = ""
            isCommentFieldVisible = false
        }
    }

    private func floatingSelectionPopover(for sel: WebSelectionState, containerSize: CGSize) -> some View {
        let clampedX = min(max(195, sel.anchorRect.midX), max(195, containerSize.width - 195))
        let placeBelow = sel.anchorRect.minY < 76
        let safeBottomMaxY = max(56, containerSize.height - 86)
        let targetY = placeBelow
            ? min(safeBottomMaxY, sel.anchorRect.maxY + 34)
            : min(safeBottomMaxY, max(42, sel.anchorRect.minY - (isCommentFieldVisible ? 56 : 30)))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                ForEach(StudyDesignTokens.highlightSwatches.prefix(6)) { swatch in
                    let isCurrent = swatch.hex.caseInsensitiveCompare(controller.activeHighlightColorHex) == .orderedSame
                    Button {
                        controller.activeHighlightColorHex = swatch.hex
                        commitExcerpt(quote: sel.text, colorHex: swatch.hex, comment: commentDraft)
                    } label: {
                        Circle()
                            .fill(swatch.color)
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .stroke(isCurrent ? StudyDesignTokens.primaryText : Color.black.opacity(0.16), lineWidth: isCurrent ? 1.8 : 0.7)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(StudyL10n.t("使用\(swatch.localizedLabel)高亮并摘录到思维导图", "Highlight in \(swatch.localizedLabel) & Add to Mind Map"))
                    .studyPointingHand()
                }

                StudyHairlineDivider(axis: .vertical)
                    .frame(height: 16)

                Button {
                    commitExcerpt(quote: sel.text, colorHex: controller.activeHighlightColorHex, comment: commentDraft)
                } label: {
                    Label(StudyL10n.t("摘录到思维导图", "Add to Mind Map"), systemImage: "plus.rectangle.on.rectangle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        isCommentFieldVisible.toggle()
                    }
                } label: {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isCommentFieldVisible ? accentColor : StudyDesignTokens.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help(StudyL10n.t("附加读书批注", "Add Note"))
                .studyPointingHand()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(sel.text, forType: .string)
                    pendingSelection = nil
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help(StudyL10n.t("复制文本", "Copy Text"))
                .studyPointingHand()

                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        pendingSelection = nil
                        isCommentFieldVisible = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            if isCommentFieldVisible {
                HStack(spacing: 6) {
                    TextField(StudyL10n.t("输入批注，回车摘录到思维导图…", "Write a note and press Return…"), text: $commentDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onSubmit {
                            commitExcerpt(quote: sel.text, colorHex: controller.activeHighlightColorHex, comment: commentDraft)
                        }

                    Button {
                        commitExcerpt(quote: sel.text, colorHex: controller.activeHighlightColorHex, comment: commentDraft)
                    } label: {
                        Text(StudyL10n.t("保存", "Save"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: Color.black.opacity(0.15), radius: 14, x: 0, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .stroke(AexusTokens.glassBorder, lineWidth: 0.75)
        )
        .position(x: clampedX, y: targetY)
        .transition(.scale(scale: 0.96).combined(with: .opacity))
    }
}

// MARK: - Editorial Typography HTML Composer & JS Interaction Bridge

private enum StudyRichWebHTMLComposer {
    static func compose(
        bodyHTML: String,
        title: String,
        style: StudyRichDocumentPayload.ContentStyle,
        paperTone: StudyPaperTone,
        zoomScale: CGFloat,
        accentHex: String,
        chapterIndex: Int,
        chapterCount: Int,
        author: String?,
        sourceURL: String?,
        isBook: Bool
    ) -> String {
        let pal = StudyPaperTonePalette.palette(for: paperTone)
        let isDark = paperTone == .dark
        let isCode: Bool = {
            if case .code = style { return true }
            return false
        }()

        let fontFamily: String
        switch style {
        case .book:
            fontFamily = "\"New York\", \"Songti SC\", \"Noto Serif SC\", Georgia, \"Times New Roman\", serif"
        case .code:
            fontFamily = "\"SF Mono\", ui-monospace, Menlo, Monaco, Consolas, monospace"
        case .article, .webIntact:
            fontFamily = "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", \"PingFang SC\", \"Hiragino Sans GB\", sans-serif"
        }

        let maxWidth = isCode ? "100%" : (style == .webIntact ? "880px" : "740px")
        let bodyPad = isCode ? "18px 22px 64px" : "36px 44px 88px"
        let codeBg = isDark ? "#20232B" : (paperTone == .sepia ? "#ECE1CC" : "#F5F5F7")
        let quoteBg = isDark ? "rgba(255,255,255,0.04)" : (paperTone == .sepia ? "rgba(90,65,30,0.05)" : "rgba(0,0,0,0.025)")
        let borderCol = isDark ? "rgba(255,255,255,0.11)" : (paperTone == .sepia ? "rgba(80,60,30,0.14)" : "rgba(0,0,0,0.09)")
        let linkCol = isDark ? "#64B5FF" : "#0066CC"
        let tokKw = isDark ? "#FF7AB2" : "#AF00DB"
        let tokStr = isDark ? "#FC6A5D" : "#C41A16"
        let tokCom = isDark ? "#7F8C98" : "#6A737D"
        let tokNum = isDark ? "#D0BF69" : "#1C00CF"

        let chapterFooterHTML: String
        if chapterCount > 1 {
            let prevDisabled = chapterIndex <= 0 ? "disabled" : ""
            let nextDisabled = chapterIndex + 1 >= chapterCount ? "disabled" : ""
            let prevLabel = StudyMultiFormatParser.escapeHTML(StudyL10n.t("上一章", "Previous"))
            let nextLabel = StudyMultiFormatParser.escapeHTML(StudyL10n.t("下一章", "Next"))
            let progressLabel = "\(chapterIndex + 1) / \(chapterCount)"
            chapterFooterHTML = """
            <footer class="chapter-nav">
              <button class="nav-btn" \(prevDisabled) onclick="window.aexusNavigate(-1)">← \(prevLabel)</button>
              <span class="nav-pos">\(progressLabel)</span>
              <button class="nav-btn" \(nextDisabled) onclick="window.aexusNavigate(1)">\(nextLabel) →</button>
            </footer>
            """
        } else {
            chapterFooterHTML = ""
        }

        let bookChapterMeta: String
        if isBook && chapterCount > 1 {
            let authorBit = author.map { " · \(StudyMultiFormatParser.escapeHTML($0))" } ?? ""
            bookChapterMeta = "<div class=\"book-kicker\">\(StudyMultiFormatParser.escapeHTML(title))\(authorBit) · \(chapterIndex + 1)/\(chapterCount)</div>"
        } else {
            bookChapterMeta = ""
        }

        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="UTF-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1.0" />
        <style>
          :root {
            --bg: \(pal.backgroundHex);
            --surface: \(pal.surfaceHex);
            --fg: \(pal.foregroundHex);
            --muted: \(pal.mutedForegroundHex);
            --border: \(borderCol);
            --code-bg: \(codeBg);
            --quote-bg: \(quoteBg);
            --accent: \(accentHex);
            --link: \(linkCol);
            --font-scale: \(String(format: "%.3f", zoomScale));
            --tok-kw: \(tokKw);
            --tok-str: \(tokStr);
            --tok-com: \(tokCom);
            --tok-num: \(tokNum);
          }
          * { box-sizing: border-box; }
          html, body {
            margin: 0;
            padding: 0;
            background: var(--bg);
            color: var(--fg);
            font-family: \(fontFamily);
            font-size: calc(16px * var(--font-scale));
            line-height: 1.74;
            -webkit-font-smoothing: antialiased;
            text-rendering: optimizeLegibility;
          }
          main.aexus-doc {
            max-width: \(maxWidth);
            margin: 0 auto;
            padding: \(bodyPad);
            word-wrap: break-word;
            overflow-wrap: break-word;
          }
          .book-kicker {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
            font-size: 11.5px;
            font-weight: 600;
            letter-spacing: 0.03em;
            color: var(--muted);
            margin-bottom: 18px;
            padding-bottom: 10px;
            border-bottom: 1px solid var(--border);
          }
          .article-byline {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
            font-size: 12.5px;
            color: var(--muted);
            margin: -6px 0 24px;
            padding-bottom: 14px;
            border-bottom: 1px solid var(--border);
          }
          .article-byline a { color: var(--muted); text-decoration: none; }
          .article-byline a:hover { color: var(--link); text-decoration: underline; }
          h1, h2, h3, h4, h5, h6 {
            color: var(--fg);
            font-weight: 700;
            line-height: 1.32;
            letter-spacing: -0.015em;
            margin: 1.45em 0 0.55em;
          }
          h1 { font-size: 1.72em; margin-top: 0.2em; }
          h2 { font-size: 1.36em; }
          h3 { font-size: 1.15em; }
          h4 { font-size: 1.02em; }
          p { margin: 0 0 1.05em; }
          a { color: var(--link); text-decoration-thickness: 1px; text-underline-offset: 2px; }
          blockquote {
            margin: 1.2em 0;
            padding: 12px 16px;
            border-left: 3px solid var(--accent);
            background: var(--quote-bg);
            border-radius: 0 8px 8px 0;
            color: var(--fg);
          }
          blockquote p:last-child { margin-bottom: 0; }
          ul, ol { padding-left: 1.55em; margin: 0.6em 0 1.1em; }
          li { margin: 0.3em 0; }
          li.task-item { list-style: none; margin-left: -1.3em; }
          li.task-item.checked { color: var(--muted); text-decoration: line-through; }
          .task-box { color: var(--accent); margin-right: 4px; }
          .flow-li { padding-left: 1.2em; text-indent: -1.2em; }
          .li-mark { color: var(--accent); font-weight: 600; margin-right: 6px; }
          hr { border: none; height: 1px; background: var(--border); margin: 26px 0; }
          img {
            max-width: 100%;
            height: auto;
            border-radius: 8px;
            display: block;
            margin: 18px auto;
          }
          figure { margin: 20px 0; text-align: center; }
          figcaption { font-size: 0.84em; color: var(--muted); margin-top: 8px; }
          code {
            font-family: "SF Mono", ui-monospace, Menlo, monospace;
            font-size: 0.86em;
            padding: 2px 5px;
            border-radius: 5px;
            background: var(--code-bg);
          }
          .code-block {
            background: var(--code-bg);
            border: 1px solid var(--border);
            border-radius: 9px;
            margin: 1.15em 0;
            overflow: hidden;
          }
          .code-lang {
            font-family: "SF Mono", ui-monospace, Menlo, monospace;
            font-size: 10.5px;
            font-weight: 600;
            color: var(--muted);
            padding: 6px 16px 5px;
            border-bottom: 1px solid var(--border);
          }
          pre {
            margin: 0;
            padding: 13px 16px;
            overflow-x: auto;
            white-space: pre-wrap;
            word-break: break-word;
            line-height: 1.6;
          }
          pre code { background: transparent; padding: 0; font-size: 0.84em; white-space: pre-wrap; word-break: break-word; }
          .code-doc-header {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
            font-size: 11px;
            font-weight: 600;
            color: var(--muted);
            margin-bottom: 12px;
            padding-bottom: 8px;
            border-bottom: 1px solid var(--border);
          }
          .code-table {
            width: 100%;
            border-collapse: collapse;
            font-family: "SF Mono", ui-monospace, Menlo, monospace;
            font-size: calc(12.5px * var(--font-scale));
            line-height: 1.62;
          }
          .code-table td { border: none; padding: 0; vertical-align: top; }
          .code-table .ln {
            width: 44px;
            min-width: 44px;
            padding-right: 14px;
            text-align: right;
            color: var(--muted);
            opacity: 0.55;
            user-select: none;
            -webkit-user-select: none;
          }
          .code-table .lc { white-space: pre-wrap; word-break: break-word; }
          .tok-kw { color: var(--tok-kw); font-weight: 500; }
          .tok-str { color: var(--tok-str); }
          .tok-com { color: var(--tok-com); font-style: italic; }
          .tok-num { color: var(--tok-num); }
          .table-wrap { overflow-x: auto; margin: 1.2em 0; }
          table:not(.code-table) {
            width: 100%;
            border-collapse: collapse;
            font-size: 0.9em;
            border: 1px solid var(--border);
            border-radius: 8px;
          }
          table:not(.code-table) th, table:not(.code-table) td {
            padding: 8px 11px;
            border: 1px solid var(--border);
            text-align: left;
          }
          table:not(.code-table) th {
            background: var(--surface);
            font-weight: 600;
          }
          mark.aexus-hl {
            color: inherit;
            border-radius: 3px;
            padding: 1px 1px;
            cursor: pointer;
            transition: filter 0.14s ease, box-shadow 0.16s ease;
          }
          mark.aexus-hl:hover { filter: brightness(0.95); }
          mark.aexus-hl.selected {
            box-shadow: 0 0 0 1.5px var(--accent);
          }
          .aexus-pulse {
            animation: aexusPulseGlow 1.6s ease-out;
            border-radius: 5px;
          }
          @keyframes aexusPulseGlow {
            0% { box-shadow: 0 0 0 4px var(--accent); background: rgba(229,169,0,0.32); }
            60% { box-shadow: 0 0 0 2px var(--accent); background: rgba(229,169,0,0.18); }
            100% { box-shadow: none; }
          }
          .chapter-nav {
            display: flex;
            align-items: center;
            justify-content: space-between;
            margin-top: 44px;
            padding-top: 20px;
            border-top: 1px solid var(--border);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
          }
          .nav-btn {
            background: var(--surface);
            color: var(--fg);
            border: 1px solid var(--border);
            border-radius: 8px;
            padding: 7px 14px;
            font-size: 13px;
            font-weight: 500;
            cursor: pointer;
          }
          .nav-btn:disabled { opacity: 0.35; cursor: default; }
          .nav-pos { font-size: 12px; color: var(--muted); font-variant-numeric: tabular-nums; }
        </style>
        </head>
        <body>
          <main class="aexus-doc">
            \(bookChapterMeta)
            \(bodyHTML)
            \(chapterFooterHTML)
          </main>
          <script>
          (function() {
            const post = (payload) => {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.aexusReader) {
                window.webkit.messageHandlers.aexusReader.postMessage(payload);
              }
            };

            window.aexusNavigate = function(delta) {
              post({ type: 'navigateDelta', delta: delta });
            };

            window.aexusUpdateTheme = function(vars) {
              const root = document.documentElement;
              Object.keys(vars).forEach(k => root.style.setProperty(k, vars[k]));
            };

            // Native text selection reporting on mouseup
            let selTimer = null;
            function reportSelection() {
              const sel = window.getSelection();
              if (!sel || sel.isCollapsed) {
                post({ type: 'selection', text: null });
                return;
              }
              const text = sel.toString().replace(/\\s+/g, ' ').trim();
              if (!text) {
                post({ type: 'selection', text: null });
                return;
              }
              let rect = { x: 200, y: 80, width: 100, height: 22 };
              try {
                const r = sel.getRangeAt(0).getBoundingClientRect();
                if (r && (r.width > 0 || r.height > 0)) {
                  rect = { x: r.left, y: r.top, width: r.width, height: r.height };
                }
              } catch (e) {}
              post({ type: 'selection', text: text, rect: rect });
            }

            document.addEventListener('mouseup', () => {
              clearTimeout(selTimer);
              selTimer = setTimeout(reportSelection, 30);
            });
            document.addEventListener('keyup', (e) => {
              if (e.shiftKey || e.key === 'Escape') {
                clearTimeout(selTimer);
                selTimer = setTimeout(reportSelection, 40);
              }
            });

            // Scroll progress tracking (rAF throttled)
            let scrollRaf = false;
            window.addEventListener('scroll', () => {
              if (scrollRaf) return;
              scrollRaf = true;
              requestAnimationFrame(() => {
                scrollRaf = false;
                const docEl = document.documentElement;
                const maxScroll = Math.max(1, docEl.scrollHeight - window.innerHeight);
                const frac = Math.max(0, Math.min(1, window.scrollY / maxScroll));
                post({ type: 'scroll', progress: frac });
              });
            }, { passive: true });

            // Highlight click delegation
            document.addEventListener('click', (e) => {
              const mark = e.target.closest('mark.aexus-hl');
              if (mark && mark.dataset.excerptId) {
                e.preventDefault();
                post({ type: 'clickHighlight', id: mark.dataset.excerptId });
              }
            });

            // Clean DOM highlight injection
            function unwrapHighlights() {
              const marks = document.querySelectorAll('mark.aexus-hl');
              marks.forEach(m => {
                const parent = m.parentNode;
                if (!parent) return;
                while (m.firstChild) parent.insertBefore(m.firstChild, m);
                parent.removeChild(m);
                parent.normalize();
              });
            }

            function findAndWrapText(root, needle, id, colorHex, styleKind, isSelected) {
              if (!needle || needle.length < 2) return null;
              const lowerNeedle = needle.toLowerCase();
              const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
              let node;
              while ((node = walker.nextNode())) {
                if (!node.nodeValue || node.parentElement.closest('mark.aexus-hl, script, style')) continue;
                const idx = node.nodeValue.toLowerCase().indexOf(lowerNeedle);
                if (idx >= 0) {
                  const range = document.createRange();
                  range.setStart(node, idx);
                  range.setEnd(node, Math.min(node.nodeValue.length, idx + needle.length));
                  const mark = document.createElement('mark');
                  mark.className = 'aexus-hl' + (isSelected ? ' selected' : '');
                  mark.dataset.excerptId = id;
                  if (styleKind === 'underline') {
                    mark.style.background = 'transparent';
                    mark.style.borderBottom = '2px solid ' + colorHex;
                  } else if (styleKind === 'strikethrough') {
                    mark.style.background = 'transparent';
                    mark.style.textDecoration = 'line-through';
                    mark.style.textDecorationColor = colorHex;
                  } else {
                    mark.style.background = colorHex + '44';
                  }
                  try {
                    range.surroundContents(mark);
                    return mark;
                  } catch (e) {
                    return null;
                  }
                }
              }
              return null;
            }

            window.aexusApplyHighlights = function(items, selectedId) {
              unwrapHighlights();
              const container = document.querySelector('main.aexus-doc');
              if (!container || !Array.isArray(items)) return;
              for (const item of items) {
                const q = (item.quote || '').trim();
                if (q.length < 2) continue;
                const snippet = q.length > 90 ? q.slice(0, 90) : q;
                findAndWrapText(container, snippet, item.id, item.color || '#FFD60A', item.kind || 'text', item.id === selectedId);
              }
            };

            window.aexusScrollToTarget = function(opts) {
              if (!opts) return;
              let el = null;
              if (opts.excerptId) {
                el = document.querySelector('mark.aexus-hl[data-excerpt-id="' + opts.excerptId + '"]');
              }
              if (!el && opts.anchorId) {
                el = document.getElementById(opts.anchorId);
              }
              if (!el && opts.quote && opts.quote.length >= 2) {
                const needle = opts.quote.slice(0, 64).toLowerCase();
                const container = document.querySelector('main.aexus-doc');
                if (container) {
                  const walker = document.createTreeWalker(container, NodeFilter.SHOW_TEXT, null);
                  let node;
                  while ((node = walker.nextNode())) {
                    if (node.nodeValue && node.nodeValue.toLowerCase().includes(needle)) {
                      el = node.parentElement;
                      break;
                    }
                  }
                }
              }
              if (el) {
                el.scrollIntoView({ behavior: 'smooth', block: 'center' });
                el.classList.remove('aexus-pulse');
                void el.offsetWidth;
                el.classList.add('aexus-pulse');
                setTimeout(() => el.classList.remove('aexus-pulse'), 1700);
              } else if (opts.scrollTop) {
                window.scrollTo({ top: 0, behavior: 'smooth' });
              }
            };
          })();
          </script>
        </body>
        </html>
        """
    }
}

// MARK: - AppKit WKWebView Representable with Weak Message Proxy (Zero Retain Cycle)

private final class StudyWeakScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

private struct StudyWebKitReaderRepresentable: NSViewRepresentable {
    let contentSignature: String
    let htmlDocument: String
    let baseURL: URL?
    let paperTone: StudyPaperTone
    let zoomScale: CGFloat
    let accentHex: String
    let excerpts: [StudyExcerpt]
    let selectedExcerptId: UUID?
    let pulseTarget: StudyPulseHighlightTarget?
    let navigationToken: Int
    let requestedChapterId: String?

    let onSelectionChanged: (String?, CGRect?) -> Void
    let onClickHighlight: (UUID) -> Void
    let onScrollProgress: (Double) -> Void
    let onNavigateChapterDelta: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let ucc = WKUserContentController()
        ucc.add(StudyWeakScriptMessageProxy(delegate: context.coordinator), name: "aexusReader")
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        context.coordinator.loadIfNeeded(signature: contentSignature, html: htmlDocument, baseURL: baseURL)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        let loadedFresh = context.coordinator.loadIfNeeded(signature: contentSignature, html: htmlDocument, baseURL: baseURL)

        if !loadedFresh {
            context.coordinator.syncThemeIfNeeded(paperTone: paperTone, zoomScale: zoomScale, accentHex: accentHex)
            context.coordinator.syncHighlightsIfNeeded(excerpts: excerpts, selectedId: selectedExcerptId)
        }
        context.coordinator.handleJumpIfNeeded(
            navigationToken: navigationToken,
            pulseTarget: pulseTarget,
            requestedChapterId: requestedChapterId
        )
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "aexusReader")
        nsView.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: StudyWebKitReaderRepresentable
        weak var webView: WKWebView?

        private var loadedSignature: String = ""
        private var isPageLoaded: Bool = false
        private var appliedThemeKey: String = ""
        private var appliedHighlightsKey: String = ""
        private var lastExcerptCount: Int = 0
        private var lastHandledNavToken: Int = -1
        private var lastHandledPulseId: UUID? = nil

        init(parent: StudyWebKitReaderRepresentable) {
            self.parent = parent
        }

        @discardableResult
        func loadIfNeeded(signature: String, html: String, baseURL: URL?) -> Bool {
            guard signature != loadedSignature, let webView else { return false }
            loadedSignature = signature
            isPageLoaded = false
            appliedHighlightsKey = ""
            webView.loadHTMLString(html, baseURL: baseURL)
            return true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isPageLoaded = true
            appliedThemeKey = ""
            appliedHighlightsKey = ""
            syncThemeIfNeeded(paperTone: parent.paperTone, zoomScale: parent.zoomScale, accentHex: parent.accentHex)
            syncHighlightsIfNeeded(excerpts: parent.excerpts, selectedId: parent.selectedExcerptId)
            if let pulse = parent.pulseTarget {
                executeJump(pulseTarget: pulse, requestedChapterId: parent.requestedChapterId)
            } else if let req = parent.requestedChapterId {
                executeJump(pulseTarget: nil, requestedChapterId: req)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
                if url.scheme == "http" || url.scheme == "https" {
                    NSWorkspace.shared.open(url)
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }

        func syncThemeIfNeeded(paperTone: StudyPaperTone, zoomScale: CGFloat, accentHex: String) {
            guard isPageLoaded, let webView else { return }
            let key = "\(paperTone.rawValue)|\(String(format: "%.2f", zoomScale))|\(accentHex)"
            guard key != appliedThemeKey else { return }
            appliedThemeKey = key

            let pal = StudyPaperTonePalette.palette(for: paperTone)
            let isDark = paperTone == .dark
            let codeBg = isDark ? "#20232B" : (paperTone == .sepia ? "#ECE1CC" : "#F5F5F7")
            let quoteBg = isDark ? "rgba(255,255,255,0.04)" : (paperTone == .sepia ? "rgba(90,65,30,0.05)" : "rgba(0,0,0,0.025)")
            let borderCol = isDark ? "rgba(255,255,255,0.11)" : (paperTone == .sepia ? "rgba(80,60,30,0.14)" : "rgba(0,0,0,0.09)")
            let linkCol = isDark ? "#64B5FF" : "#0066CC"

            let payload: [String: String] = [
                "--bg": pal.backgroundHex,
                "--surface": pal.surfaceHex,
                "--fg": pal.foregroundHex,
                "--muted": pal.mutedForegroundHex,
                "--border": borderCol,
                "--code-bg": codeBg,
                "--quote-bg": quoteBg,
                "--accent": accentHex,
                "--link": linkCol,
                "--font-scale": String(format: "%.3f", zoomScale)
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload),
               let json = String(data: data, encoding: .utf8) {
                webView.evaluateJavaScript("window.aexusUpdateTheme && window.aexusUpdateTheme(\(json));")
            }
        }

        func syncHighlightsIfNeeded(excerpts: [StudyExcerpt], selectedId: UUID?) {
            guard isPageLoaded, let webView else { return }
            let key = excerpts.map { "\($0.id.uuidString):\($0.colorHex):\($0.kind.rawValue):\($0.quoteText.prefix(24))" }.joined(separator: "|")
                + "::\(selectedId?.uuidString ?? "")"
            guard key != appliedHighlightsKey else { return }
            appliedHighlightsKey = key

            let items: [[String: String]] = excerpts.compactMap { ex in
                let q = ex.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard q.count >= 2 else { return nil }
                return [
                    "id": ex.id.uuidString,
                    "quote": q,
                    "color": StudyDesignTokens.normalizedHighlightHex(ex.colorHex),
                    "kind": ex.kind.rawValue
                ]
            }
            let addedNew = excerpts.count > lastExcerptCount
            lastExcerptCount = excerpts.count
            if let data = try? JSONSerialization.data(withJSONObject: items),
               let json = String(data: data, encoding: .utf8) {
                let selArg = selectedId.map { "\"\($0.uuidString)\"" } ?? "null"
                let clearJS = addedNew ? "window.getSelection && window.getSelection().removeAllRanges();" : ""
                webView.evaluateJavaScript("window.aexusApplyHighlights && window.aexusApplyHighlights(\(json), \(selArg));\(clearJS)")
            }
        }

        func handleJumpIfNeeded(navigationToken: Int, pulseTarget: StudyPulseHighlightTarget?, requestedChapterId: String?) {
            guard isPageLoaded else { return }
            let navChanged = navigationToken != lastHandledNavToken
            let pulseChanged = pulseTarget?.id != nil && pulseTarget?.id != lastHandledPulseId
            guard navChanged || pulseChanged else { return }
            lastHandledNavToken = navigationToken
            lastHandledPulseId = pulseTarget?.id
            executeJump(pulseTarget: pulseTarget, requestedChapterId: requestedChapterId)
        }

        private func executeJump(pulseTarget: StudyPulseHighlightTarget?, requestedChapterId: String?) {
            guard let webView else { return }
            var opts: [String: Any] = ["scrollTop": true]
            if let excerptId = pulseTarget?.excerptId {
                opts["excerptId"] = excerptId.uuidString
            }
            if let quote = pulseTarget?.quoteText, !quote.isEmpty {
                opts["quote"] = quote
            }
            let chapterRef = pulseTarget?.chapterId ?? requestedChapterId
            if let chapterRef, let hashIdx = chapterRef.firstIndex(of: "#") {
                let anchor = String(chapterRef[chapterRef.index(after: hashIdx)...])
                if !anchor.isEmpty { opts["anchorId"] = anchor }
            }
            if let data = try? JSONSerialization.data(withJSONObject: opts),
               let json = String(data: data, encoding: .utf8) {
                webView.evaluateJavaScript("window.aexusScrollToTarget && window.aexusScrollToTarget(\(json));")
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }

            switch type {
            case "selection":
                if let text = body["text"] as? String, !text.isEmpty {
                    var rect: CGRect? = nil
                    if let r = body["rect"] as? [String: Double],
                       let x = r["x"], let y = r["y"], let w = r["width"], let h = r["height"] {
                        rect = CGRect(x: x, y: y, width: w, height: h)
                    }
                    parent.onSelectionChanged(text, rect)
                } else {
                    parent.onSelectionChanged(nil, nil)
                }

            case "clickHighlight":
                if let rawId = body["id"] as? String, let uuid = UUID(uuidString: rawId) {
                    parent.onClickHighlight(uuid)
                }

            case "scroll":
                if let progress = body["progress"] as? Double {
                    parent.onScrollProgress(progress)
                }

            case "navigateDelta":
                if let delta = body["delta"] as? Int {
                    parent.onNavigateChapterDelta(delta)
                }

            default:
                break
            }
        }
    }
}
