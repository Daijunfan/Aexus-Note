import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore

// MARK: - Clean Bilingual Multi-Format Study Notes Export Sheet (.md / .html / .pdf / Annotated PDF — No Flashcard Clutter)

public struct StudyExportSheet: View {
    public let documentTitle: String
    public let sourcePDFURL: URL?
    public let rawExcerpts: [StudyExcerpt]
    public let allNodes: [StudyTreeNodeInput]
    public let selectedRootIds: [UUID]
    public let flashcardItems: [StudyFlashcardExportItem]
    public let accentColor: Color
    public var onSendAllToMindMap: (() -> Void)?
    public var onSendSelectedToNote: (() -> Void)?
    public var onClose: () -> Void

    @ObservedObject private var i18n = AexusLocalization.shared

    @State private var selectedFormat: StudyExportFormatKind = .markdown
    @State private var includeComments: Bool = true
    @State private var selectedSubtreeOnly: Bool = false
    @State private var exportedFileURL: URL? = nil
    @State private var statusBanner: String? = nil
    @State private var copiedFeedback: Bool = false

    private var visibleFormats: [StudyExportFormatKind] {
        var list: [StudyExportFormatKind] = [.markdown, .htmlReport, .pdfReport]
        if sourcePDFURL != nil {
            list.append(.annotatedSourcePDF)
        }
        return list
    }

    public init(
        documentTitle: String,
        sourcePDFURL: URL? = nil,
        rawExcerpts: [StudyExcerpt] = [],
        allNodes: [StudyTreeNodeInput],
        selectedRootIds: [UUID] = [],
        flashcardItems: [StudyFlashcardExportItem] = [],
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        onSendAllToMindMap: (() -> Void)? = nil,
        onSendSelectedToNote: (() -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.documentTitle = documentTitle
        self.sourcePDFURL = sourcePDFURL
        self.rawExcerpts = rawExcerpts
        self.allNodes = allNodes
        self.selectedRootIds = selectedRootIds
        self.flashcardItems = flashcardItems
        self.accentColor = accentColor
        self.onSendAllToMindMap = onSendAllToMindMap
        self.onSendSelectedToNote = onSendSelectedToNote
        self.onClose = onClose
    }

    private var effectiveNodes: [StudyTreeNodeInput] {
        guard selectedSubtreeOnly, !selectedRootIds.isEmpty else { return allNodes }
        var childrenMap: [UUID?: [UUID]] = [:]
        for n in allNodes {
            childrenMap[n.parentId, default: []].append(n.id)
        }
        let allowed = Set(StudyOutlineTreeEngine.collectSubtreeIds(rootIds: selectedRootIds, childrenByParent: childrenMap))
        return allNodes.filter { allowed.contains($0.id) }
    }

    private var previewString: String {
        switch selectedFormat {
        case .markdown:
            return StudyExportFormatter.buildMarkdown(
                documentTitle: documentTitle,
                nodes: effectiveNodes,
                includeComments: includeComments,
                excerpts: rawExcerpts
            )
        case .htmlReport:
            return StudyExportFormatter.buildHTMLReport(
                documentTitle: documentTitle,
                nodes: effectiveNodes,
                includeComments: includeComments
            )
        case .pdfReport:
            return L10n.t(
                """
                [排版 PDF 读书报告]
                文档标题：\(documentTitle)
                包含卡片：\(effectiveNodes.count) 张（含思维导图层级、页码锚点\(includeComments ? "与阅读批注" : "")）
                """,
                """
                [Typeset PDF Study Report]
                Title: \(documentTitle)
                Cards: \(effectiveNodes.count) (hierarchy, page anchors\(includeComments ? ", and notes" : ""))
                """
            )
        case .annotatedSourcePDF:
            if let sourcePDFURL {
                return L10n.t(
                    """
                    [带批注高亮原书 PDF]
                    源文档：\(sourcePDFURL.lastPathComponent)
                    将直接写入 \(rawExcerpts.count) 条高亮与矩形批注，生成标准 Annotated PDF。
                    """,
                    """
                    [Annotated Source PDF]
                    Source: \(sourcePDFURL.lastPathComponent)
                    Embeds \(rawExcerpts.count) highlights, crops, and comments directly into a standard PDF.
                    """
                )
            }
            return L10n.t("[当前文档非 PDF 格式]", "[Current document is not a PDF]")
        default:
            return StudyExportFormatter.buildMarkdown(
                documentTitle: documentTitle,
                nodes: effectiveNodes,
                includeComments: includeComments,
                excerpts: rawExcerpts
            )
        }
    }

    public var body: some View {
        let _ = i18n.isEnglish
        VStack(spacing: 0) {
            sheetHeader
            StudyHairlineDivider(axis: .horizontal)

            HStack(spacing: 0) {
                leftFormatColumn
                    .frame(width: 268)
                StudyHairlineDivider(axis: .vertical)
                rightPreviewColumn
            }

            StudyHairlineDivider(axis: .horizontal)
            sheetFooter
        }
        .frame(width: 700, height: 490)
        .background(StudyDesignTokens.editorBackground)
    }

    private var sheetHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t("导出阅读与思维导图笔记", "Export Reading & Mind Map Notes"))
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                Text(L10n.t("\(documentTitle) · 共 \(effectiveNodes.count) 张卡片", "\(documentTitle) · \(effectiveNodes.count) cards"))
                    .font(.system(size: 12))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)
            }
            .buttonStyle(.plain)
            .studyPointingHand()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var leftFormatColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("导出格式", "Format"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)

                ForEach(visibleFormats) { kind in
                    let isSelected = selectedFormat == kind
                    Button {
                        selectedFormat = kind
                        statusBanner = nil
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: kind.systemImage)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.secondaryText)
                                .frame(width: 22, height: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(kind.displayName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(StudyDesignTokens.primaryText)
                                Text(kind.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(StudyDesignTokens.secondaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(9)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.cardBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(isSelected ? StudyDesignTokens.selectedBorder(accent: accentColor) : StudyDesignTokens.subtleBorder, lineWidth: isSelected ? 1.2 : 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }

                StudyHairlineDivider(axis: .horizontal).padding(.vertical, 4)

                Text(L10n.t("选项", "Options"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)

                Toggle(L10n.t("包含卡片阅读批注", "Include Card Notes"), isOn: $includeComments)
                    .font(.system(size: 12.5))

                if !selectedRootIds.isEmpty {
                    Toggle(L10n.t("仅导出选中分支", "Selected Branch Only"), isOn: $selectedSubtreeOnly)
                        .font(.system(size: 12.5))
                }

                if onSendAllToMindMap != nil || onSendSelectedToNote != nil {
                    StudyHairlineDivider(axis: .horizontal).padding(.vertical, 4)

                    Text(L10n.t("工作区联动", "Workspace Actions"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)

                    if let onSendAllToMindMap {
                        Button {
                            onSendAllToMindMap()
                            statusBanner = L10n.t("已推送到 Pad 思维导图", "Sent to Pad Mind Map")
                        } label: {
                            Label(L10n.t("推送整棵导图至 Pad 思维导图", "Send All to Pad Mind Map"), systemImage: "arrow.triangle.branch")
                                .font(.system(size: 12, weight: .medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }

                    if let onSendSelectedToNote {
                        Button {
                            onSendSelectedToNote()
                            statusBanner = L10n.t("已发送到笔记", "Sent to Notes")
                        } label: {
                            Label(L10n.t("发送选中卡片至笔记", "Send Selected to Notes"), systemImage: "note.text.badge.plus")
                                .font(.system(size: 12, weight: .medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }
                }
            }
            .padding(14)
        }
        .background(StudyDesignTokens.sidebarBackground)
    }

    private var rightPreviewColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.t("内容预览", "Preview"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                Spacer()
                if selectedFormat == .markdown || selectedFormat == .htmlReport {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(previewString, forType: .string)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedFeedback = false }
                    } label: {
                        Label(
                            copiedFeedback ? L10n.t("已复制", "Copied") : L10n.t("复制", "Copy"),
                            systemImage: copiedFeedback ? "checkmark" : "doc.on.doc"
                        )
                        .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accentColor)
                    .studyPointingHand()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(StudyDesignTokens.listBackground)

            StudyHairlineDivider(axis: .horizontal)

            ScrollView {
                let raw = previewString
                let visible = selectedFormat == .markdown ? StudyMarkdownReport.visibleMarkdown(in: raw) : raw
                Text(String(visible.prefix(8000)))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
        }
    }

    private var sheetFooter: some View {
        HStack(spacing: 10) {
            if let statusBanner {
                Text(statusBanner)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .lineLimit(1)
            }

            if let exportedFileURL {
                Button(L10n.t("在访达中显示", "Reveal in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([exportedFileURL])
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            Spacer()

            Button(action: onClose) {
                Text(L10n.t("关闭", "Close"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: false))
            .keyboardShortcut(.cancelAction)
            .studyPointingHand()

            Button(action: performSaveToDisk) {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                    Text(L10n.t("导出文件…", "Export…"))
                }
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .background(accentColor, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: StudyDesignTokens.defaultAccentHex))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: false))
            .studyPointingHand()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(StudyDesignTokens.sidebarBackground)
    }

    private func performSaveToDisk() {
        let stem = StudyExportFormatter.sanitizeFileName(documentTitle)
        let ext = selectedFormat.fileExtension
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(stem).\(ext)"
        panel.canCreateDirectories = true
        if let utType = UTType(filenameExtension: ext) {
            panel.allowedContentTypes = [utType]
        }

        guard panel.runModal() == .OK, let targetURL = panel.url else { return }

        do {
            switch selectedFormat {
            case .pdfReport:
                let data = StudyExportFormatter.renderPDFReportData(
                    documentTitle: documentTitle,
                    nodes: effectiveNodes,
                    includeComments: includeComments
                )
                try data.write(to: targetURL, options: .atomic)
            case .annotatedSourcePDF:
                if let sourcePDFURL,
                   let annotatedData = StudyExportFormatter.renderAnnotatedSourcePDFData(
                       sourcePDFURL: sourcePDFURL,
                       excerpts: rawExcerpts
                   ) {
                    try annotatedData.write(to: targetURL, options: .atomic)
                } else {
                    let fallback = StudyExportFormatter.renderPDFReportData(
                        documentTitle: documentTitle,
                        nodes: effectiveNodes,
                        includeComments: includeComments
                    )
                    try fallback.write(to: targetURL, options: .atomic)
                }
            default:
                try previewString.write(to: targetURL, atomically: true, encoding: .utf8)
            }
            exportedFileURL = targetURL
            statusBanner = L10n.t("已导出：\(targetURL.lastPathComponent)", "Exported: \(targetURL.lastPathComponent)")
        } catch {
            statusBanner = L10n.t("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)")
        }
    }
}
