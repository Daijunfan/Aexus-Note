import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore

// MARK: - MarginNote Multi-Format Study Export Sheet (.md / Anki .tsv / .csv / .html / .pdf)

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

    @State private var selectedFormat: StudyExportFormatKind = .markdown
    @State private var includeComments: Bool = true
    @State private var selectedSubtreeOnly: Bool = false
    @State private var exportedFileURL: URL? = nil
    @State private var statusBanner: String? = nil
    @State private var copiedFeedback: Bool = false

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

    private var effectiveFlashcards: [StudyFlashcardExportItem] {
        if !flashcardItems.isEmpty {
            return flashcardItems
        }
        // Fallback: synthesize Anki cards directly from study excerpts when no explicit FSRS deck cards exist yet
        return effectiveNodes.map { node in
            let front = node.title.isEmpty ? String(node.quoteText.prefix(80)) : node.title
            let backParts = [node.quoteText, node.commentText].filter { !$0.isEmpty }
            return StudyFlashcardExportItem(
                front: front.isEmpty ? "精读卡片" : front,
                back: backParts.joined(separator: "\n\n"),
                clozeSource: node.clozeSource,
                pageIndex: node.pageIndex,
                tags: node.tags
            )
        }
    }

    private var previewString: String {
        switch selectedFormat {
        case .markdown:
            return StudyExportFormatter.buildMarkdown(
                documentTitle: documentTitle,
                nodes: effectiveNodes,
                includeComments: includeComments
            )
        case .ankiTSV:
            return StudyExportFormatter.buildAnkiTSV(cards: effectiveFlashcards)
        case .ankiCSV:
            return StudyExportFormatter.buildAnkiCSV(cards: effectiveFlashcards)
        case .htmlReport:
            return StudyExportFormatter.buildHTMLReport(
                documentTitle: documentTitle,
                nodes: effectiveNodes,
                includeComments: includeComments
            )
        case .pdfReport:
            return """
            [矢量分页 PDF 精读报告预览]
            文献标题：\(documentTitle)
            导出卡片：\(effectiveNodes.count) 张（含层级缩进、页码引用 P.X\(includeComments ? " 与精读批注" : "")）
            纸张规格：US Letter (612 × 792 pt) 原生 CoreText 矢量排版
            """
        case .annotatedSourcePDF:
            if let sourcePDFURL {
                return """
                [带批注高亮原书 PDF 预览]
                源文献：\(sourcePDFURL.lastPathComponent)
                将直接烘焙写入 \(rawExcerpts.count) 条荧光高亮/矩形框选批注及卡片评论气泡，生成标准可跨平台阅读的 Annotated PDF。
                """
            }
            return "[当前文献非 PDF 格式，请选择 Markdown / HTML / 排版 PDF 报告导出]"
        }
    }

    public var body: some View {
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
        .frame(width: 720, height: 520)
        .background(StudyDesignTokens.editorBackground)
    }

    private var sheetHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("导出精读成果与闪卡包")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                Text("\(documentTitle) · 共 \(effectiveNodes.count) 张摘录卡 · \(effectiveFlashcards.count) 张闪卡")
                    .font(.system(size: 12))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
            }
            Spacer()
            Button {
                onClose()
            } label: {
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
                Text("导出文件格式")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)

                ForEach(StudyExportFormatKind.allCases) { kind in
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

                StudyHairlineDivider(axis: .horizontal)
                    .padding(.vertical, 4)

                Text("导出选项")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudyDesignTokens.tertiaryText)

                Toggle("包含卡片 Markdown 批注", isOn: $includeComments)
                    .font(.system(size: 12.5))

                if !selectedRootIds.isEmpty {
                    Toggle("仅导出当前选中卡片及子树", isOn: $selectedSubtreeOnly)
                        .font(.system(size: 12.5))
                }

                if onSendAllToMindMap != nil || onSendSelectedToNote != nil {
                    StudyHairlineDivider(axis: .horizontal)
                        .padding(.vertical, 4)

                    Text("工作空间联动")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)

                    if let onSendAllToMindMap {
                        Button {
                            onSendAllToMindMap()
                            statusBanner = "已将整棵精读卡片树推送到 XMind 思维导图工作台"
                        } label: {
                            Label("一键推送整树到 XMind 导图", systemImage: "arrow.triangle.branch")
                                .font(.system(size: 12, weight: .semibold))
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
                            statusBanner = "已发送到 Apple Notes 富文本笔记"
                        } label: {
                            Label("发送选中摘录至 Apple Notes", systemImage: "note.text.badge.plus")
                                .font(.system(size: 12, weight: .semibold))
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
                Text("实时内容预览")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                Spacer()
                if selectedFormat != .pdfReport {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(previewString, forType: .string)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedFeedback = false
                        }
                    } label: {
                        Label(copiedFeedback ? "已复制" : "复制源码", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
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
                Text(String(previewString.prefix(8000)))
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
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([exportedFileURL])
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accentColor)
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            Spacer()

            Button("关闭") {
                onClose()
            }
            .keyboardShortcut(.cancelAction)

            Button {
                performSaveToDisk()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                    Text("导出文件…")
                }
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .background(accentColor, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: StudyDesignTokens.defaultAccentHex))
            }
            .buttonStyle(.plain)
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
            statusBanner = "已导出：\(targetURL.lastPathComponent)"
        } catch {
            statusBanner = "导出失败：\(error.localizedDescription)"
        }
    }
}
