import Foundation
import SwiftUI
import AppKit
import AexusCore

public typealias StudyFlowBlockKind = AexusCore.StudyFlowBlockKind
public typealias StudyFlowBlock = AexusCore.StudyFlowBlock
public typealias StudyFlowChapter = AexusCore.StudyFlowChapter
public typealias StudyFlowBook = AexusCore.StudyFlowBook
public typealias StudyNativeZipArchive = AexusCore.StudyNativeZipArchive
public typealias StudyEPUBParser = AexusCore.StudyEPUBParser
public typealias StudyMarkdownFlowParser = AexusCore.StudyMarkdownFlowParser

// MARK: - Interactive Flow Reader View (.epub / .markdown / .text)

public struct StudyFlowReaderView: View {
    public let document: StudyDocument
    public let book: StudyFlowBook
    public let excerpts: [StudyExcerpt]
    public let inkStrokes: [StudyInkStroke]
    public let selectedExcerptId: UUID?
    @ObservedObject public var controller: StudyReaderController
    public let paperTone: StudyPaperTone
    public let accentColor: Color
    public let onCreateExcerpt: (StudyExcerptDraft) -> Void
    public let onSelectExcerpt: (StudyExcerpt) -> Void
    public let onAddInkStroke: (StudyInkStroke) -> Void
    public let onDeleteInkStroke: (UUID) -> Void
    public let onUpdateReadingPosition: (_ pageIndex: Int, _ progress: Double) -> Void

    @State private var selectedQuoteDraft: String = ""
    @State private var selectedAnchor: StudyFlowAnchor?
    @State private var customCommentDraft: String = ""
    @State private var isCommentFieldVisible: Bool = false

    private var activeChapterIndex: Int {
        guard !book.chapters.isEmpty else { return 0 }
        return min(max(0, controller.currentPageIndex), book.chapters.count - 1)
    }

    private var activeChapter: StudyFlowChapter {
        guard !book.chapters.isEmpty else {
            return StudyFlowBook.empty(title: document.title).chapters[0]
        }
        return book.chapters[activeChapterIndex]
    }

    private var leadingChapterTitle: StudyFlowBlock? {
        guard let first = activeChapter.blocks.first, case .heading(_, let title) = first.kind,
              title.trimmingCharacters(in: .whitespacesAndNewlines) == activeChapter.title else { return nil }
        return first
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

    private var excerptsByBlock: [String: [StudyExcerpt]] {
        guard controller.showHighlights else { return [:] }
        let blocks = activeChapter.blocks
        let existingIds = Set(blocks.map(\.id))
        var result: [String: [StudyExcerpt]] = [:]
        for excerpt in chapterExcerpts {
            let anchor = excerpt.chapterId.map(StudyFlowAnchor.init)
            let quote = excerpt.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
            let blockId = anchor?.blockId.flatMap { existingIds.contains($0) ? $0 : nil }
                ?? (quote.count >= 2 ? blocks.first { $0.searchableText.localizedCaseInsensitiveContains(quote) }?.id : nil)
            if let blockId { result[blockId, default: []].append(excerpt) }
        }
        return result
    }

    private var pulseBlockId: String? {
        guard let pulse = controller.pulseTarget, pulse.pageIndex == activeChapterIndex else { return nil }
        if let blockId = pulse.chapterId.map(StudyFlowAnchor.init)?.blockId,
           activeChapter.blocks.contains(where: { $0.id == blockId }) { return blockId }
        if let quote = pulse.quoteText, !quote.isEmpty {
            return activeChapter.blocks.first { $0.searchableText.localizedCaseInsensitiveContains(quote) }?.id
        }
        return activeChapter.blocks.first?.id
    }

    private var searchHighlight: StudyFlowSearchHighlight? {
        guard let pulse = controller.pulseTarget, pulse.isSearchMatch, pulse.pageIndex == activeChapterIndex,
              let anchor = pulse.chapterId.map(StudyFlowAnchor.init), anchor.chapterId == activeChapter.id,
              let block = activeChapter.blocks.first(where: { $0.id == anchor.blockId }), let range = anchor.range,
              NSMaxRange(range) <= (block.searchableText as NSString).length else { return nil }
        return StudyFlowSearchHighlight(id: pulse.id, blockID: block.id, range: range,
                                        color: NSColor(accentColor).withAlphaComponent(0.42))
    }

    private var chapterInkStrokes: [StudyInkStroke] {
        inkStrokes.filter { $0.pageIndex == activeChapterIndex }
    }

    public var body: some View {
        let palette = StudyPaperTonePalette.palette(for: paperTone)
        let fontScale = max(0.8, min(1.8, controller.zoomScale))
        let titleBlock = leadingChapterTitle
        let topAnchor = titleBlock?.id ?? activeChapter.id
        let marks = excerptsByBlock
        let pulseTargetBlock = pulseBlockId
        let searchMatch = searchHighlight

        ZStack(alignment: .top) {
            palette.backgroundColor
                .ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 16 * fontScale) {
                            chapterHeader(palette: palette, scale: fontScale, titleBlock: titleBlock,
                                          marks: titleBlock.flatMap { marks[$0.id] } ?? [],
                                          isPulseMatched: titleBlock?.id == pulseTargetBlock && pulseTargetBlock != nil,
                                          searchMatch: searchMatch)
                                .id(topAnchor)

                            if controller.showHighlights && !chapterExcerpts.isEmpty {
                                chapterExcerptsRibbon(palette: palette)
                            }

                            ForEach(activeChapter.blocks.dropFirst(titleBlock == nil ? 0 : 1)) { block in
                                flowBlockRow(block: block, palette: palette, scale: fontScale,
                                             matchedExcerpts: marks[block.id] ?? [], isPulseMatched: block.id == pulseTargetBlock,
                                             searchMatch: searchMatch)
                                    .id(block.id)
                            }

                            chapterFooterNavigation(palette: palette)
                                .padding(.top, 24)
                        }
                        .padding(.horizontal, 44)
                        .padding(.top, 32)
                        .padding(.bottom, 28)
                        .frame(maxWidth: 820, alignment: .leading)
                        .frame(maxWidth: .infinity)

                        if controller.interactionMode == .inkAnnotation || !chapterInkStrokes.isEmpty {
                            StudyInkCanvasOverlay(
                                documentId: document.id,
                                pageIndex: activeChapterIndex,
                                strokes: chapterInkStrokes,
                                isInteractive: controller.interactionMode == .inkAnnotation,
                                activeTool: controller.activeInkTool,
                                activeColorHex: controller.activeInkColorHex,
                                activeLineWidth: controller.activeInkLineWidth,
                                onAddStroke: onAddInkStroke,
                                onDeleteStroke: onDeleteInkStroke
                            )
                        }
                    }
                }
                .onChange(of: controller.navigationRequestToken, initial: true) { _, _ in
                    guard controller.requestedPageIndex != nil else { return }
                    if searchMatch == nil {
                        let target = pulseTargetBlock
                        withAnimation(.easeInOut(duration: 0.22)) {
                            proxy.scrollTo(target ?? topAnchor, anchor: target == nil ? .top : .center)
                        }
                    }
                    let progress = currentFlowProgress
                    controller.readingProgress = progress
                    onUpdateReadingPosition(activeChapterIndex, progress)
                    selectedQuoteDraft = ""
                }
            }

            if !selectedQuoteDraft.isEmpty {
                floatingFlowSelectionBar(palette: palette)
                    .padding(.top, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func chapterHeader(palette: StudyPaperTonePalette, scale: CGFloat, titleBlock: StudyFlowBlock?,
                               marks: [StudyExcerpt], isPulseMatched: Bool, searchMatch: StudyFlowSearchHighlight?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(document.format.rawValue.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.6)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(accentColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(accentColor)

                Text("章节 \(activeChapterIndex + 1) / \(max(1, book.chapters.count))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.mutedForegroundColor)

                if let author = book.author, !author.isEmpty {
                    Text("· \(author)")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.mutedForegroundColor)
                }
            }

            if let titleBlock {
                flowBlockRow(block: titleBlock, palette: palette, scale: scale,
                             matchedExcerpts: marks, isPulseMatched: isPulseMatched,
                             searchMatch: searchMatch, isChapterTitle: true)
            } else {
                Text(activeChapter.title)
                    .font(.system(size: 24 * scale, weight: .bold, design: .serif))
                    .foregroundStyle(palette.foregroundColor)
            }

            Rectangle()
                .fill(palette.borderColor)
                .frame(height: 0.5)
                .padding(.top, 4)
        }
    }

    private func chapterExcerptsRibbon(palette: StudyPaperTonePalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                Label("本章摘录 \(chapterExcerpts.count)", systemImage: "highlighter")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.mutedForegroundColor)

                ForEach(chapterExcerpts) { ex in
                    let isSelected = ex.id == selectedExcerptId
                    let swatchColor = Color(studyHex: ex.colorHex)
                    Button {
                        onSelectExcerpt(ex)
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(swatchColor)
                                .frame(width: 7, height: 7)
                            Text(ex.cardTitle.isEmpty ? StudyReaderClozeHelper.conciseCardTitle(from: ex.quoteText, maxCharacters: 26) : ex.cardTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                                .foregroundStyle(palette.foregroundColor)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(swatchColor.opacity(isSelected ? 0.26 : 0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(isSelected ? swatchColor : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func flowBlockRow(block: StudyFlowBlock, palette: StudyPaperTonePalette, scale: CGFloat,
                              matchedExcerpts: [StudyExcerpt], isPulseMatched: Bool,
                              searchMatch: StudyFlowSearchHighlight?, isChapterTitle: Bool = false) -> some View {
        let match = searchMatch?.blockID == block.id ? searchMatch : nil
        let isBlockPulse = isPulseMatched && match == nil
        VStack(alignment: .leading, spacing: 6) {
            switch block.kind {
            case .heading(let level, let text):
                let size: CGFloat = (isChapterTitle ? 24 : (level == 1 ? 21 : (level == 2 ? 18 : 16))) * scale
                StudySelectableFlowText(
                    text: text,
                    font: NSFont.systemFont(ofSize: size, weight: .bold),
                    textColor: palette.nsForegroundColor,
                    highlights: matchedExcerpts,
                    searchHighlight: match,
                    onTextSelected: { text, range in
                        handleBlockTextSelection(text, blockId: block.id, range: range)
                    }
                )
                .padding(.top, isChapterTitle ? 0 : (level == 1 ? 10 : 6))

            case .paragraph(let text):
                StudySelectableFlowText(
                    text: text,
                    font: NSFont.systemFont(ofSize: 15.5 * scale, weight: .regular),
                    textColor: palette.nsForegroundColor,
                    highlights: matchedExcerpts,
                    searchHighlight: match,
                    onTextSelected: { text, range in
                        handleBlockTextSelection(text, blockId: block.id, range: range)
                    }
                )

            case .blockquote(let text):
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(accentColor.opacity(0.75))
                        .frame(width: 3.5)
                    StudySelectableFlowText(
                        text: text,
                        font: NSFont.systemFont(ofSize: 15 * scale, weight: .regular),
                        textColor: palette.nsForegroundColor.withAlphaComponent(0.88),
                        highlights: matchedExcerpts,
                        searchHighlight: match,
                        onTextSelected: { text, range in
                            handleBlockTextSelection(text, blockId: block.id, range: range)
                        }
                    )
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(palette.surfaceColor.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            case .codeBlock(let lang, let code):
                VStack(alignment: .leading, spacing: 6) {
                    if !lang.isEmpty {
                        Text(lang.uppercased())
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.mutedForegroundColor)
                    }
                    StudySelectableFlowText(
                        text: code,
                        font: NSFont.monospacedSystemFont(ofSize: 13 * scale, weight: .regular),
                        textColor: palette.nsForegroundColor,
                        highlights: matchedExcerpts,
                        searchHighlight: match,
                        onTextSelected: { text, range in
                            handleBlockTextSelection(text, blockId: block.id, range: range)
                        }
                    )
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(palette.borderColor, lineWidth: 0.75)
                )

            case .listItem(let marker, let text, _):
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(marker)
                        .font(.system(size: 14.5 * scale, weight: .semibold))
                        .foregroundStyle(accentColor)
                    StudySelectableFlowText(
                        text: text,
                        font: NSFont.systemFont(ofSize: 15.5 * scale, weight: .regular),
                        textColor: palette.nsForegroundColor,
                        highlights: matchedExcerpts,
                        searchHighlight: match,
                        onTextSelected: { text, range in
                            handleBlockTextSelection(text, blockId: block.id, range: range)
                        }
                    )
                }

            case .divider:
                Rectangle()
                    .fill(palette.borderColor)
                    .frame(height: 0.75)
                    .padding(.vertical, 8)
            }

            if !matchedExcerpts.isEmpty {
                HStack(spacing: 6) {
                    ForEach(matchedExcerpts) { ex in
                        Button {
                            onSelectExcerpt(ex)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "note.text")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(ex.cardTitle.isEmpty ? "查看摘录卡" : ex.cardTitle)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color(studyHex: ex.colorHex).opacity(0.20), in: Capsule())
                            .foregroundStyle(palette.foregroundColor)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, isBlockPulse ? 8 : 0)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isBlockPulse ? accentColor.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isBlockPulse ? accentColor : Color.clear, lineWidth: 1.5)
        )
        .animation(.easeInOut(duration: 0.25), value: isBlockPulse)
    }

    private func chapterFooterNavigation(palette: StudyPaperTonePalette) -> some View {
        HStack {
            Button {
                navigateChapter(to: activeChapterIndex - 1)
            } label: {
                Label("上一章", systemImage: "chevron.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.foregroundColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(palette.surfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(palette.borderColor, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .disabled(activeChapterIndex <= 0)
            .opacity(activeChapterIndex <= 0 ? 0.45 : 1.0)
            .studyPointingHand(activeChapterIndex > 0)
            .accessibilityLabel("上一章")

            Spacer()

            Text("\(Int(( currentFlowProgress * 100 ).rounded()))% 已读")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.mutedForegroundColor)

            Spacer()

            Button {
                navigateChapter(to: activeChapterIndex + 1)
            } label: {
                HStack(spacing: 5) {
                    Text("下一章")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.foregroundColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.surfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(palette.borderColor, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .disabled(activeChapterIndex + 1 >= book.chapters.count)
            .opacity(activeChapterIndex + 1 >= book.chapters.count ? 0.45 : 1.0)
            .studyPointingHand(activeChapterIndex + 1 < book.chapters.count)
            .accessibilityLabel("下一章")
        }
    }

    private var currentFlowProgress: Double {
        guard book.chapters.count > 1 else { return 1.0 }
        return Double(activeChapterIndex + 1) / Double(book.chapters.count)
    }

    private func navigateChapter(to nextIdx: Int) {
        let clamped = max(0, min(max(0, book.chapters.count - 1), nextIdx))
        selectedQuoteDraft = ""
        controller.goToPage(clamped)
    }

    private func handleBlockTextSelection(_ rawSelection: String, blockId: String, range: NSRange) {
        let trimmed = rawSelection
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        selectedAnchor = StudyFlowAnchor(chapterId: activeChapter.id, blockId: blockId, range: range)
        if controller.isAutoExcerptEnabled {
            emitFlowExcerpt(
                quote: trimmed,
                colorHex: controller.activeHighlightColorHex,
                createCloze: false,
                comment: ""
            )
        } else {
            withAnimation(StudyDesignTokens.microSpring) {
                selectedQuoteDraft = trimmed
            }
        }
    }

    private func emitFlowExcerpt(quote: String, colorHex: String, createCloze: Bool, comment: String) {
        let draft = StudyExcerptDraft(
            kind: .text,
            pageIndex: activeChapterIndex,
            rect: nil,
            chapterId: selectedAnchor?.stored ?? activeChapter.id,
            quoteText: quote,
            cardTitle: StudyReaderClozeHelper.conciseCardTitle(from: quote),
            commentText: comment,
            colorHex: colorHex,
            annotationStyle: controller.activeAnnotationStyle,
            createClozeFlashcard: createCloze,
            clozeSourceText: createCloze ? StudyReaderClozeHelper.makeInstantCloze(from: quote) : nil
        )
        onCreateExcerpt(draft)
        withAnimation(StudyDesignTokens.microSpring) {
            selectedQuoteDraft = ""
            selectedAnchor = nil
            customCommentDraft = ""
            isCommentFieldVisible = false
        }
    }

    private func floatingFlowSelectionBar(palette: StudyPaperTonePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                    let isCurrent = swatch.hex.caseInsensitiveCompare(controller.activeHighlightColorHex) == .orderedSame
                    Button {
                        controller.activeHighlightColorHex = swatch.hex
                        emitFlowExcerpt(
                            quote: selectedQuoteDraft,
                            colorHex: swatch.hex,
                            createCloze: false,
                            comment: customCommentDraft
                        )
                    } label: {
                        Circle()
                            .fill(swatch.color)
                            .frame(width: 17, height: 17)
                            .overlay(
                                Circle()
                                    .stroke(isCurrent ? StudyDesignTokens.primaryText : Color.black.opacity(0.15), lineWidth: isCurrent ? 2 : 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("用\(swatch.label)高亮并生成摘录卡")
                    .studyPointingHand()
                }

                StudyHairlineDivider(axis: .vertical)
                    .frame(height: 18)

                Button {
                    emitFlowExcerpt(
                        quote: selectedQuoteDraft,
                        colorHex: controller.activeHighlightColorHex,
                        createCloze: false,
                        comment: customCommentDraft
                    )
                } label: {
                    Label("建摘录卡", systemImage: "plus.rectangle.on.rectangle")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Button {
                    emitFlowExcerpt(
                        quote: selectedQuoteDraft,
                        colorHex: controller.activeHighlightColorHex,
                        createCloze: true,
                        comment: customCommentDraft
                    )
                } label: {
                    Label("一键挖空 Cloze", systemImage: "rectangle.dashed")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        isCommentFieldVisible.toggle()
                    }
                } label: {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isCommentFieldVisible ? accentColor : StudyDesignTokens.secondaryText)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("附加批注想法")
                .studyPointingHand()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(selectedQuoteDraft, forType: .string)
                    selectedQuoteDraft = ""
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("复制选中文本")
                .studyPointingHand()

                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        selectedQuoteDraft = ""
                        isCommentFieldVisible = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            if isCommentFieldVisible {
                HStack(spacing: 8) {
                    TextField("输入读书批注，回车创建卡片…", text: $customCommentDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onSubmit {
                            emitFlowExcerpt(
                                quote: selectedQuoteDraft,
                                colorHex: controller.activeHighlightColorHex,
                                createCloze: false,
                                comment: customCommentDraft
                            )
                        }

                    Button(action: {
                        emitFlowExcerpt(
                            quote: selectedQuoteDraft,
                            colorHex: controller.activeHighlightColorHex,
                            createCloze: false,
                            comment: customCommentDraft
                        )
                    }) {
                        Text("保存")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: false))
                    .studyPointingHand()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
                .shadow(color: Color.black.opacity(0.14), radius: 12, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
        )
    }
}

// MARK: - AppKit NSTextView Wrapper Supporting Native Highlighting & Mouse-Up Selection Capture

private struct StudyFlowSearchHighlight {
    let id: UUID
    let blockID: String
    let range: NSRange
    let color: NSColor
}

private struct StudySelectableFlowText: NSViewRepresentable {
    let text: String
    let font: NSFont
    let textColor: NSColor
    let highlights: [StudyExcerpt]
    let searchHighlight: StudyFlowSearchHighlight?
    let onTextSelected: (String, NSRange) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTextSelected: onTextSelected)
    }

    func makeNSView(context: Context) -> StudyIntrinsicTextView {
        let tv = StudyIntrinsicTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = true
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.onMouseUpSelection = { selected, range in
            context.coordinator.onTextSelected(selected, range)
        }
        return tv
    }

    func updateNSView(_ nsView: StudyIntrinsicTextView, context: Context) {
        context.coordinator.onTextSelected = onTextSelected
        let attr = buildAttributedString()
        if nsView.attributedString() != attr {
            nsView.textStorage?.setAttributedString(attr)
            nsView.invalidateIntrinsicContentSize()
        }
        nsView.revealSearchHighlight(searchHighlight)
    }

    private func buildAttributedString() -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 5
        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraphStyle
            ]
        )
        let nsString = text as NSString
        for excerpt in highlights {
            let trimmed = excerpt.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 else { continue }
            let anchorRange = excerpt.chapterId.map(StudyFlowAnchor.init)?.range
            let saved = anchorRange.flatMap { NSMaxRange($0) <= nsString.length ? $0 : nil }
            let matched = saved.flatMap { range -> NSRange? in
                let content = nsString.substring(with: range)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return content == trimmed ? range : nil
            }
            let found = matched ?? nsString.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive])
            guard found.location != NSNotFound, found.length > 0 else { continue }
            switch excerpt.kind {
            case .underline:
                attributed.addAttributes([
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: NSColor.fromStudyHex(excerpt.colorHex)
                ], range: found)
            case .strikethrough:
                attributed.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .strikethroughColor: NSColor.fromStudyHex(excerpt.colorHex)
                ], range: found)
            default:
                attributed.addAttribute(.backgroundColor, value: NSColor.fromStudyHex(excerpt.colorHex, alpha: 0.34), range: found)
            }
        }
        if let searchHighlight {
            attributed.addAttribute(.backgroundColor, value: searchHighlight.color, range: searchHighlight.range)
        }
        return attributed
    }

    final class Coordinator {
        var onTextSelected: (String, NSRange) -> Void
        init(onTextSelected: @escaping (String, NSRange) -> Void) {
            self.onTextSelected = onTextSelected
        }
    }
}

private final class StudyIntrinsicTextView: NSTextView {
    var onMouseUpSelection: ((String, NSRange) -> Void)?
    private var searchHighlightID: UUID?

    func revealSearchHighlight(_ highlight: StudyFlowSearchHighlight?) {
        guard searchHighlightID != highlight?.id else { return }
        searchHighlightID = highlight?.id
        guard let highlight else { return }
        let id = highlight.id
        let range = highlight.range
        DispatchQueue.main.async { [weak self] in
            guard let self, searchHighlightID == id else { return }
            scrollRangeToVisible(range)
        }
    }

    override var intrinsicContentSize: NSSize {
        guard let layoutManager = layoutManager, let textContainer = textContainer else {
            return super.intrinsicContentSize
        }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(used.height + 2))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        invalidateIntrinsicContentSize()
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage?.string as NSString? else { return }
        guard range.location + range.length <= storage.length else { return }
        let selected = storage.substring(with: range)
        if !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            onMouseUpSelection?(selected, range)
        }
    }
}
