import Foundation
import SwiftUI
import AppKit

// MARK: - MarginNote Slide-Out Card Inspector Drawer (Ported from CardInspectorDrawer.tsx)

public struct StudyInspectorCardPayload: Equatable, Sendable {
    public var id: UUID
    public var pageIndex: Int
    public var title: String
    public var quoteText: String
    public var commentText: String
    public var colorHex: String
    public var tags: [String]
    public var snapshotImagePath: String?
    public var clozeSource: String?
    public var linkedNoteId: UUID?
    public var linkedMindMapNodeId: String?

    public init(
        id: UUID,
        pageIndex: Int,
        title: String,
        quoteText: String,
        commentText: String,
        colorHex: String,
        tags: [String],
        snapshotImagePath: String? = nil,
        clozeSource: String? = nil,
        linkedNoteId: UUID? = nil,
        linkedMindMapNodeId: String? = nil
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.title = title
        self.quoteText = quoteText
        self.commentText = commentText
        self.colorHex = colorHex
        self.tags = tags
        self.snapshotImagePath = snapshotImagePath
        self.clozeSource = clozeSource
        self.linkedNoteId = linkedNoteId
        self.linkedMindMapNodeId = linkedMindMapNodeId
    }
}

public struct StudyCardInspectorDrawer: View {
    public let card: StudyInspectorCardPayload
    public let accentColor: Color

    public var onCommitChanges: (StudyInspectorCardPayload) -> Void
    public var onJumpToSource: () -> Void
    public var onGenerateClozeFlashcard: (_ clozeSource: String) -> Void
    public var onSendToNote: (() -> Void)?
    public var onOpenLinkedNote: ((UUID) -> Void)?
    public var onSendToMindMap: (() -> Void)?
    public var onDeleteCard: () -> Void
    public var onClose: () -> Void

    @State private var loadedCardId: UUID? = nil
    @State private var titleDraft: String = ""
    @State private var quoteDraft: String = ""
    @State private var commentDraft: String = ""
    @State private var colorHexDraft: String = "#FFD60A"
    @State private var tagsDraft: [String] = []
    @State private var newTagInput: String = ""
    @State private var clozeDraft: String = ""
    @State private var isCommentPreviewMode: Bool = false
    @State private var flashcardSavedFeedback: Bool = false

    public init(
        card: StudyInspectorCardPayload,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        onCommitChanges: @escaping (StudyInspectorCardPayload) -> Void,
        onJumpToSource: @escaping () -> Void,
        onGenerateClozeFlashcard: @escaping (_ clozeSource: String) -> Void,
        onSendToNote: (() -> Void)? = nil,
        onOpenLinkedNote: ((UUID) -> Void)? = nil,
        onSendToMindMap: (() -> Void)? = nil,
        onDeleteCard: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.card = card
        self.accentColor = accentColor
        self.onCommitChanges = onCommitChanges
        self.onJumpToSource = onJumpToSource
        self.onGenerateClozeFlashcard = onGenerateClozeFlashcard
        self.onSendToNote = onSendToNote
        self.onOpenLinkedNote = onOpenLinkedNote
        self.onSendToMindMap = onSendToMindMap
        self.onDeleteCard = onDeleteCard
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            drawerHeader
            StudyHairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    colorSwatchSection

                    if let snapPath = card.snapshotImagePath,
                       !snapPath.isEmpty,
                       let nsImg = NSImage(contentsOfFile: snapPath) {
                        snapshotPreviewSection(image: nsImg, path: snapPath)
                    }

                    titleSection
                    quoteExcerptSection
                    markdownCommentSection
                    clozeFlashcardSection
                    tagsSection
                    crossModuleBridgeSection

                    StudyHairlineDivider(axis: .horizontal)

                    Button(role: .destructive) {
                        onDeleteCard()
                    } label: {
                        HStack {
                            Image(systemName: "trash")
                            Text("删除此摘录卡片")
                            Spacer()
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.red)
                        .padding(9)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
                .padding(14)
            }
        }
        .frame(width: 326)
        .frame(maxHeight: .infinity)
        .background(StudyDesignTokens.sidebarBackground)
        .onAppear {
            syncDraftsFromCard(force: true)
        }
        .onChange(of: card) { _, _ in
            syncDraftsFromCard(force: loadedCardId != card.id)
        }
    }

    // MARK: - Sections

    private var drawerHeader: some View {
        let barColor = Color(studyHex: StudyDesignTokens.normalizedHighlightHex(colorHexDraft))
        return HStack(spacing: 8) {
            Circle()
                .fill(barColor)
                .frame(width: 9, height: 9)

            Text("卡片详情")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            Spacer()

            Button {
                flushDraftChanges()
                onJumpToSource()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.backward.circle.fill")
                        .font(.system(size: 11))
                    Text("原文 P.\(card.pageIndex + 1)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(barColor.opacity(0.18), in: Capsule())
                .foregroundStyle(StudyDesignTokens.primaryText)
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help("滚动左屏文献至第 \(card.pageIndex + 1) 页对应摘录位置")

            Button {
                flushDraftChanges()
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(StudyDesignTokens.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain)
            .studyPointingHand()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var colorSwatchSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("高亮色彩")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(StudyDesignTokens.tertiaryText)

            HStack(spacing: 8) {
                ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                    let isSelected = StudyDesignTokens.normalizedHighlightHex(colorHexDraft).caseInsensitiveCompare(swatch.hex) == .orderedSame
                    Button {
                        colorHexDraft = swatch.hex
                        flushDraftChanges()
                    } label: {
                        Circle()
                            .fill(swatch.color)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? StudyDesignTokens.primaryText : Color.black.opacity(0.12), lineWidth: isSelected ? 2.0 : 0.6)
                            )
                            .overlay {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: swatch.hex))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                    .help(swatch.label)
                }
            }
        }
    }

    private func snapshotPreviewSection(image: NSImage, path: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("框选区域快照")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Spacer()
                Button("预览大图") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 160)
                .frame(maxWidth: .infinity)
                .padding(6)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7)
                )
        }
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("卡片标题")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(StudyDesignTokens.tertiaryText)

            TextField("提炼核心论点标题…", text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7)
                )
                .onSubmit {
                    flushDraftChanges()
                }
                .onChange(of: titleDraft) { _, _ in
                    flushDraftChanges()
                }
        }
    }

    private var quoteExcerptSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("原文摘录")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Spacer()
                if !quoteDraft.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(quoteDraft, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                    .help("复制原文摘录")
                }
            }

            TextEditor(text: $quoteDraft)
                .font(.system(size: 12.5))
                .frame(minHeight: 74, maxHeight: 120)
                .padding(6)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7)
                )
                .onChange(of: quoteDraft) { _, _ in
                    flushDraftChanges()
                }
        }
    }

    private var markdownCommentSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Markdown 精读批注")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Spacer()
                Button(isCommentPreviewMode ? "编辑" : "预览待办") {
                    isCommentPreviewMode.toggle()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            if !isCommentPreviewMode {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(StudyCommentNoteHelper.quickCommands) { cmd in
                            Button {
                                let prefix = commentDraft.isEmpty || commentDraft.hasSuffix("\n") ? "" : "\n"
                                commentDraft += prefix + cmd.snippet
                                flushDraftChanges()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: cmd.icon)
                                        .font(.system(size: 10))
                                    Text(cmd.label)
                                        .font(.system(size: 10.5, weight: .medium))
                                }
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 3)
                                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .foregroundStyle(StudyDesignTokens.secondaryText)
                            }
                            .buttonStyle(.plain)
                            .studyPointingHand()
                        }
                    }
                }

                TextEditor(text: $commentDraft)
                    .font(.system(size: 12.5))
                    .frame(minHeight: 88, maxHeight: 140)
                    .padding(6)
                    .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7)
                    )
                    .onChange(of: commentDraft) { _, _ in
                        flushDraftChanges()
                    }
            } else {
                let parsed = StudyCommentNoteHelper.parse(commentDraft)
                VStack(alignment: .leading, spacing: 6) {
                    if parsed.blocks.isEmpty {
                        Text("暂无批注内容，切换至编辑添加批判性思考或待办。")
                            .font(.system(size: 12))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                    } else {
                        ForEach(parsed.blocks) { block in
                            switch block {
                            case .heading(_, let level, let text):
                                Text(text)
                                    .font(.system(size: level == 1 ? 14 : 13, weight: .bold))
                                    .foregroundStyle(StudyDesignTokens.primaryText)
                            case .todo(let lineIdx, let checked, let text):
                                Button {
                                    commentDraft = StudyCommentNoteHelper.toggleChecklistLine(in: commentDraft, lineIndex: lineIdx)
                                    flushDraftChanges()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(checked ? accentColor : StudyDesignTokens.secondaryText)
                                        Text(text)
                                            .font(.system(size: 12.5))
                                            .strikethrough(checked)
                                            .foregroundStyle(checked ? StudyDesignTokens.secondaryText : StudyDesignTokens.primaryText)
                                    }
                                }
                                .buttonStyle(.plain)
                                .studyPointingHand()
                            case .callout(_, let text):
                                Text(text)
                                    .font(.system(size: 12))
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            case .divider:
                                StudyHairlineDivider(axis: .horizontal)
                            case .paragraph(_, let text):
                                Text(text)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(StudyDesignTokens.primaryText)
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7)
                )
            }
        }
    }

    private var clozeFlashcardSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("FSRS 挖空闪卡 (Cloze)", systemImage: "rectangle.stack.badge.play")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Spacer()
                Button("一键智能挖空") {
                    clozeDraft = Self.buildSmartCloze(title: titleDraft, quote: quoteDraft, comment: commentDraft)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            TextEditor(text: $clozeDraft)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 68)
                .padding(6)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7)
                )

            Button {
                let effectiveCloze = clozeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? Self.buildSmartCloze(title: titleDraft, quote: quoteDraft, comment: commentDraft)
                    : clozeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                clozeDraft = effectiveCloze
                flushDraftChanges()
                onGenerateClozeFlashcard(effectiveCloze)
                flashcardSavedFeedback = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    flashcardSavedFeedback = false
                }
            } label: {
                HStack {
                    Image(systemName: flashcardSavedFeedback ? "checkmark.circle.fill" : "sparkles.rectangle.stack")
                    Text(flashcardSavedFeedback ? "已加入 FSRS 复习队列" : "生成 / 更新 FSRS 闪卡")
                    Spacer()
                }
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .foregroundStyle(accentColor)
            }
            .buttonStyle(.plain)
            .studyPointingHand()
        }
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("标签 (#Tags)")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(StudyDesignTokens.tertiaryText)

            if !tagsDraft.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(tagsDraft, id: \.self) { tag in
                            HStack(spacing: 3) {
                                Text("#\(tag)")
                                    .font(.system(size: 11, weight: .medium))
                                Button {
                                    tagsDraft.removeAll { $0 == tag }
                                    flushDraftChanges()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(StudyDesignTokens.secondarySurface, in: Capsule())
                            .foregroundStyle(StudyDesignTokens.primaryText)
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                TextField("输入新标签回车添加…", text: $newTagInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .onSubmit {
                        appendNewTag()
                    }
                Button("添加") {
                    appendNewTag()
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .disabled(newTagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .studyPointingHand()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7)
            )
        }
    }

    private var crossModuleBridgeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("跨空间双向联动")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(StudyDesignTokens.tertiaryText)

            if let noteId = card.linkedNoteId, let onOpenLinkedNote {
                Button {
                    onOpenLinkedNote(noteId)
                } label: {
                    Label("打开已关联的 Apple Notes 笔记", systemImage: "arrow.up.right.square")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            } else if let onSendToNote {
                Button {
                    flushDraftChanges()
                    onSendToNote()
                } label: {
                    Label("将摘录与批注发送为 Apple Note", systemImage: "note.text.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            if let onSendToMindMap {
                Button {
                    flushDraftChanges()
                    onSendToMindMap()
                } label: {
                    Label("推送此卡片分支到 XMind 思维导图", systemImage: "arrow.triangle.branch")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
        }
    }

    // MARK: - Internal Helpers

    private func syncDraftsFromCard(force: Bool) {
        if force || loadedCardId != card.id {
            loadedCardId = card.id
            titleDraft = card.title
            quoteDraft = card.quoteText
            commentDraft = card.commentText
            colorHexDraft = StudyDesignTokens.normalizedHighlightHex(card.colorHex)
            tagsDraft = card.tags
            clozeDraft = card.clozeSource ?? ""
            newTagInput = ""
        }
    }

    private func appendNewTag() {
        let cleaned = newTagInput
            .trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        newTagInput = ""
        guard !cleaned.isEmpty else { return }
        if !tagsDraft.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            tagsDraft.append(cleaned)
            flushDraftChanges()
        }
    }

    private func flushDraftChanges() {
        var updated = card
        updated.title = titleDraft
        updated.quoteText = quoteDraft
        updated.commentText = commentDraft
        updated.colorHex = colorHexDraft
        updated.tags = tagsDraft
        let cleanCloze = clozeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.clozeSource = cleanCloze.isEmpty ? nil : cleanCloze
        if updated != card {
            onCommitChanges(updated)
        }
    }

    /// Ported from `buildInstantFsrsCloze` in Aexus-Bot `studyHelpers.ts`.
    public static func buildSmartCloze(title: String, quote: String, comment: String) -> String {
        let cleanTitle = title.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanQuote = quote.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanComment = comment.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)

        if !cleanTitle.isEmpty && !cleanQuote.isEmpty && cleanTitle != cleanQuote {
            let concise = String(cleanQuote.prefix(220))
            return "\(cleanTitle)：{{c1::\(concise)}}"
        }

        let base = !cleanQuote.isEmpty ? cleanQuote : (!cleanComment.isEmpty ? cleanComment : cleanTitle)
        guard !base.isEmpty else { return "{{c1::核心概念}}" }

        let words = base.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count >= 6 {
            let start = max(1, Int(Double(words.count) * 0.32))
            let span = min(4, max(2, Int(Double(words.count) * 0.28)))
            let head = words[..<start].joined(separator: " ")
            let mid = words[start..<min(words.count, start + span)].joined(separator: " ")
            let tail = words[min(words.count, start + span)...].joined(separator: " ")
            return tail.isEmpty ? "\(head) {{c1::\(mid)}}" : "\(head) {{c1::\(mid)}} \(tail)"
        }

        if base.count >= 10 {
            let chars = Array(base)
            let s = max(1, chars.count / 3)
            let e = min(chars.count, s + max(3, chars.count / 3))
            let head = String(chars[..<s])
            let mid = String(chars[s..<e])
            let tail = String(chars[e...])
            return "\(head){{c1::\(mid)}}\(tail)"
        }
        return "{{c1::\(base)}}"
    }
}
