import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Clean Bilingual Slide-Out Card Inspector Drawer (No Cloze / Flashcard Clutter)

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
    public let crossLinks: [ResolvedCrossLinkSummary]

    public var onCommitChanges: (StudyInspectorCardPayload) -> Void
    public var onJumpToSource: () -> Void
    /// Retained for signature compatibility only — not exposed in UI.
    public var onGenerateClozeFlashcard: (_ clozeSource: String) -> Void
    public var onSendToNote: (() -> Void)?
    public var onOpenLinkedNote: ((UUID) -> Void)?
    public var onOpenCrossLink: ((ResolvedCrossLinkSummary) -> Void)?
    public var onSendToMindMap: (() -> Void)?
    public var onDeleteCard: () -> Void
    public var onClose: () -> Void

    @ObservedObject private var i18n = AexusLocalization.shared

    @State private var loadedCardId: UUID? = nil
    @State private var titleDraft: String = ""
    @State private var quoteDraft: String = ""
    @State private var commentDraft: String = ""
    @State private var colorHexDraft: String = "#FFD60A"
    @State private var tagsDraft: [String] = []
    @State private var newTagInput: String = ""
    @State private var isCommentPreviewMode: Bool = false
    @State private var copiedSourceLink = false
    @State private var pendingFlushWorkItem: DispatchWorkItem? = nil

    public init(
        card: StudyInspectorCardPayload,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        crossLinks: [ResolvedCrossLinkSummary] = [],
        onCommitChanges: @escaping (StudyInspectorCardPayload) -> Void,
        onJumpToSource: @escaping () -> Void,
        onGenerateClozeFlashcard: @escaping (_ clozeSource: String) -> Void = { _ in },
        onSendToNote: (() -> Void)? = nil,
        onOpenLinkedNote: ((UUID) -> Void)? = nil,
        onOpenCrossLink: ((ResolvedCrossLinkSummary) -> Void)? = nil,
        onSendToMindMap: (() -> Void)? = nil,
        onDeleteCard: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.card = card
        self.accentColor = accentColor
        self.crossLinks = crossLinks
        self.onCommitChanges = onCommitChanges
        self.onJumpToSource = onJumpToSource
        self.onGenerateClozeFlashcard = onGenerateClozeFlashcard
        self.onSendToNote = onSendToNote
        self.onOpenLinkedNote = onOpenLinkedNote
        self.onOpenCrossLink = onOpenCrossLink
        self.onSendToMindMap = onSendToMindMap
        self.onDeleteCard = onDeleteCard
        self.onClose = onClose
    }

    public var body: some View {
        let _ = i18n.isEnglish
        VStack(spacing: 0) {
            drawerHeader
            StudyHairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    colorSwatchSection

                    if let snapPath = card.snapshotImagePath, !snapPath.isEmpty {
                        snapshotPreviewSection(path: snapPath)
                    }

                    titleSection
                    quoteExcerptSection
                    markdownCommentSection
                    tagsSection
                    crossModuleBridgeSection

                    if !crossLinks.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("关联实体 (\(crossLinks.count))", "Linked Items (\(crossLinks.count))"))
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(StudyDesignTokens.tertiaryText)

                            ForEach(crossLinks) { item in
                                Button {
                                    onOpenCrossLink?(item)
                                } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: item.iconName)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(accentColor)
                                            .frame(width: 16)
                                        Text(item.title)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(StudyDesignTokens.primaryText)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .studyPointingHand()
                            }
                        }
                    }

                    StudyHairlineDivider(axis: .horizontal)

                    Button(role: .destructive) {
                        onDeleteCard()
                    } label: {
                        HStack {
                            Image(systemName: "trash")
                            Text(L10n.t("删除此卡片", "Delete Card"))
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
        .frame(idealWidth: 312, maxWidth: 312)
        .frame(maxHeight: .infinity)
        .background(StudyDesignTokens.sidebarBackground)
        .onAppear { syncDraftsFromCard(force: true) }
        .onDisappear { flushDraftChanges() }
        .onChange(of: card) { _, _ in syncDraftsFromCard(force: loadedCardId != card.id) }
    }

    // MARK: - Sections

    private var drawerHeader: some View {
        let barColor = Color(studyHex: StudyDesignTokens.normalizedHighlightHex(colorHexDraft))
        return HStack(spacing: 8) {
            Circle()
                .fill(barColor)
                .frame(width: 9, height: 9)

            Text(L10n.t("卡片详情", "Card Details"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            Spacer()

            Button {
                flushDraftChanges()
                onJumpToSource()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.backward.circle.fill")
                        .font(.system(size: 11))
                    Text(L10n.t("原文 P.\(card.pageIndex + 1)", "Source P.\(card.pageIndex + 1)"))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(barColor.opacity(0.18), in: Capsule())
                .foregroundStyle(StudyDesignTokens.primaryText)
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help(L10n.t("跳回原文第 \(card.pageIndex + 1) 页", "Jump to Source Page \(card.pageIndex + 1)"))

            Button {
                let uri = AexusEntityURI(kind: .studyExcerpt, entityId: card.id, pageIndex: card.pageIndex)
                NSPasteboard.general.clearContents()
                copiedSourceLink = NSPasteboard.general.setString(uri.urlString, forType: .string)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedSourceLink = false }
            } label: {
                Image(systemName: copiedSourceLink ? "checkmark" : "link")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(StudyDesignTokens.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help(L10n.t("复制来源链接", "Copy Source Link"))

            Button {
                flushDraftChanges()
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .frame(width: 24, height: 24)
                    .background(StudyDesignTokens.secondarySurface, in: Circle())
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help(L10n.t("关闭", "Close"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var colorSwatchSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("标记色标", "Accent Tag Color"))
                .font(.system(size: 11.5, weight: .semibold))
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
                            .frame(width: 19, height: 19)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? StudyDesignTokens.primaryText : Color.black.opacity(0.12), lineWidth: isSelected ? 1.8 : 0.6)
                            )
                            .overlay {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: swatch.hex))
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                    .help(swatch.localizedLabel)
                }
            }
        }
    }

    private func snapshotPreviewSection(path: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("截图摘录", "Cropped Snapshot"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Spacer()
                Button(L10n.t("预览大图", "Open")) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            StudyAsyncSnapshotImageView(path: path, height: 140, cornerRadius: 8)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7)
                )
        }
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.t("卡片标题", "Title"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.tertiaryText)

            TextField(L10n.t("提炼核心论点标题…", "Card title…"), text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7))
                .onSubmit { flushDraftChanges() }
                .onChange(of: titleDraft) { _, _ in scheduleDraftFlush() }
        }
    }

    private var quoteExcerptSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(L10n.t("原文摘录", "Excerpt"))
                    .font(.system(size: 11.5, weight: .semibold))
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
                    .help(L10n.t("复制原文", "Copy Excerpt"))
                }
            }

            TextEditor(text: $quoteDraft)
                .scrollContentBackground(.hidden)
                .font(.system(size: 12.5))
                .frame(minHeight: 74, maxHeight: 120)
                .padding(6)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7))
                .onChange(of: quoteDraft) { _, _ in scheduleDraftFlush() }
        }
    }

    private var markdownCommentSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("阅读批注", "Notes"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
                Spacer()
                Button(isCommentPreviewMode ? L10n.t("编辑", "Edit") : L10n.t("预览", "Preview")) {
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
                                    Image(systemName: cmd.icon).font(.system(size: 10))
                                    Text(cmd.label).font(.system(size: 10.5, weight: .medium))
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
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 12.5))
                    .frame(minHeight: 88, maxHeight: 140)
                    .padding(6)
                    .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7))
                    .onChange(of: commentDraft) { _, _ in scheduleDraftFlush() }
            } else {
                let parsed = StudyCommentNoteHelper.parse(commentDraft)
                VStack(alignment: .leading, spacing: 6) {
                    if parsed.blocks.isEmpty {
                        Text(L10n.t("暂无批注内容，点击「编辑」记录你的想法。", "No notes yet. Click Edit to add thoughts."))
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
                .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7))
            }
        }
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("标签", "Tags"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.tertiaryText)

            if !tagsDraft.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(tagsDraft, id: \.self) { tag in
                            HStack(spacing: 3) {
                                Text("#\(tag)").font(.system(size: 11, weight: .medium))
                                Button {
                                    tagsDraft.removeAll { $0 == tag }
                                    flushDraftChanges()
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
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
                TextField(L10n.t("输入标签回车添加…", "Add tag…"), text: $newTagInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .onSubmit { appendNewTag() }
                Button(L10n.t("添加", "Add")) { appendNewTag() }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .buttonStyle(.plain)
                    .disabled(newTagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .studyPointingHand()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.7))
        }
    }

    private var crossModuleBridgeSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let noteId = card.linkedNoteId, let onOpenLinkedNote {
                bridgeButton(L10n.t("打开关联笔记", "Open Linked Note"), icon: "note.text") { onOpenLinkedNote(noteId) }
            } else if let onSendToNote {
                bridgeButton(L10n.t("发送到笔记", "Send to Note"), icon: "note.text.badge.plus", action: onSendToNote)
            }
            if let onSendToMindMap {
                bridgeButton(
                    card.linkedMindMapNodeId == nil ? L10n.t("推送到 Pad 思维导图", "Send to Pad Mind Map") : L10n.t("在 Pad 思维导图中查看", "Open in Pad Mind Map"),
                    icon: "arrow.triangle.branch",
                    action: onSendToMindMap
                )
            }
        }
    }

    private func bridgeButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            flushDraftChanges()
            action()
        } label: {
            HStack(spacing: 8) {
                Label(title, systemImage: icon)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: true))
        .studyPointingHand()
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

    private func scheduleDraftFlush() {
        pendingFlushWorkItem?.cancel()
        let work = DispatchWorkItem { flushDraftChanges() }
        pendingFlushWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func flushDraftChanges() {
        pendingFlushWorkItem?.cancel()
        pendingFlushWorkItem = nil
        var updated = card
        updated.title = titleDraft
        updated.quoteText = quoteDraft
        updated.commentText = commentDraft
        updated.colorHex = colorHexDraft
        updated.tags = tagsDraft
        if updated != card {
            onCommitChanges(updated)
        }
    }

    public static func buildSmartCloze(title: String, quote: String, comment: String) -> String {
        let base = !quote.isEmpty ? quote : (!comment.isEmpty ? comment : title)
        return StudyReaderClozeHelper.makeInstantCloze(from: base)
    }
}
