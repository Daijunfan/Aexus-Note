import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Left Sidebar Panel for MarginNote Study Studio (.study Tab)

public struct StudySidebarPanel: View {
    @ObservedObject public var store: StudyStore
    public let accentColor: Color
    public let accentHex: String
    public let uiZoomScale: CGFloat
    public var onActivateStudio: (() -> Void)?

    @State private var searchText: String = ""
    @State private var isShelfExpanded: Bool = true
    @State private var isFiltersExpanded: Bool = true
    @State private var renamingDocId: UUID? = nil
    @State private var renameDraft: String = ""

    public init(
        store: StudyStore,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        uiZoomScale: CGFloat = 1.0,
        onActivateStudio: (() -> Void)? = nil
    ) {
        self.store = store
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.uiZoomScale = uiZoomScale
        self.onActivateStudio = onActivateStudio
    }

    private var filteredDocuments: [StudyDocument] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.documents }
        return store.documents.filter { doc in
            if doc.title.lowercased().contains(q) { return true }
            if doc.metadata.tags.contains(where: { $0.lowercased().contains(q) }) { return true }
            return false
        }
    }

    public var body: some View {
        let z = min(1.30, max(1.0, uiZoomScale))

        VStack(spacing: 0) {
            panelHeader(z: z)
            StudyHairlineDivider(axis: .horizontal)

            searchBar(z: z)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 14 * min(1.2, z)) {
                    fsrsDueReviewCard(z: z)

                    StudyHairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)

                    bookshelfSection(z: z)

                    StudyHairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)

                    facetsFilterSection(z: z)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyDesignTokens.sidebarBackground)
        .onAppear {
            store.bootstrapIfNeeded()
        }
        .dropDestination(for: URL.self) { urls, _ in
            var imported = false
            for url in urls where url.isFileURL {
                if let doc = try? store.importDocument(from: url, copyToLibrary: true) {
                    store.selectDocument(doc.id)
                    onActivateStudio?()
                    imported = true
                }
            }
            return imported
        }
    }

    // MARK: - Header & Search

    private func panelHeader(z: CGFloat) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "book.pages.fill")
                    .font(.system(size: 14 * min(1.15, z), weight: .semibold))
                    .foregroundStyle(accentColor)
                Text("STUDY STUDIO")
                    .font(StudyDesignTokens.panelHeaderFont(scale: min(1.15, z)))
                    .tracking(0.5)
                    .foregroundStyle(StudyDesignTokens.secondaryText)
            }

            Spacer(minLength: 4)

            Button {
                onActivateStudio?()
                store.importDocumentPanel()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 14 * min(1.15, z), weight: .medium))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help("导入本地 PDF / EPUB / Markdown / TXT 文献")

            Button {
                onActivateStudio?()
                _ = store.createSampleStudyDocument()
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 14 * min(1.15, z), weight: .medium))
                    .foregroundStyle(accentColor)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help("生成内置学术精读示例文献与配套闪卡")

            Button {
                onActivateStudio?()
                _ = store.createBlankMarkdownStudyDoc()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15.5 * min(1.15, z), weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help("新建 Markdown 流式精读文稿")
        }
        .padding(.horizontal, 14)
        .frame(height: round(54 * min(1.2, z)))
    }

    private func searchBar(z: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12 * min(1.1, z)))
                .foregroundStyle(StudyDesignTokens.secondaryText)
            TextField("搜索书架文献或标签…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5 * min(1.1, z)))
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    // MARK: - Today's FSRS Spaced Repetition Entry Card

    private func fsrsDueReviewCard(z: CGFloat) -> some View {
        let breakdown = store.masteryBreakdown
        let isReviewActive = store.rightPaneMode == .flashcardReview

        return Button {
            onActivateStudio?()
            if store.layoutMode == .readerOnly {
                store.layoutMode = .split
            }
            store.rightPaneMode = .flashcardReview
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(accentColor.opacity(0.18))
                            .frame(width: 28, height: 28)
                        Image(systemName: "rectangle.stack.badge.play")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("今日 FSRS 间隔复习")
                            .font(.system(size: 13 * min(1.1, z), weight: .semibold))
                            .foregroundStyle(StudyDesignTokens.primaryText)
                        Text("新卡 \(breakdown.newCount) · 学习中 \(breakdown.learningCount + breakdown.relearningCount) · 巩固 \(breakdown.reviewCount)")
                            .font(.system(size: 10.5 * min(1.08, z)))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                    }

                    Spacer()

                    Text("\(breakdown.dueCount) 待复习")
                        .font(.system(size: 11 * min(1.08, z), weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            breakdown.dueCount > 0 ? accentColor : StudyDesignTokens.secondarySurface,
                            in: Capsule()
                        )
                        .foregroundStyle(
                            breakdown.dueCount > 0
                                ? StudyDesignTokens.contrastingForeground(forHex: accentHex)
                                : StudyDesignTokens.secondaryText
                        )
                }

                if breakdown.totalCount > 0 {
                    GeometryReader { geo in
                        let total = CGFloat(max(1, breakdown.totalCount))
                        let wNew = geo.size.width * CGFloat(breakdown.newCount) / total
                        let wLearn = geo.size.width * CGFloat(breakdown.learningCount + breakdown.relearningCount) / total
                        let wRev = max(0, geo.size.width - wNew - wLearn)
                        HStack(spacing: 1) {
                            if wRev > 0 {
                                Rectangle().fill(Color(studyHex: "#34C759")).frame(width: wRev)
                            }
                            if wLearn > 0 {
                                Rectangle().fill(Color(studyHex: "#FF9500")).frame(width: wLearn)
                            }
                            if wNew > 0 {
                                Rectangle().fill(Color(studyHex: "#007AFF")).frame(width: wNew)
                            }
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 4)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isReviewActive ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isReviewActive ? StudyDesignTokens.selectedBorder(accent: accentColor) : StudyDesignTokens.subtleBorder, lineWidth: isReviewActive ? 1.2 : 0.7)
            )
        }
        .buttonStyle(.plain)
        .studyPointingHand()
    }

    // MARK: - Bookshelf Literature List

    private func bookshelfSection(z: CGFloat) -> some View {
        let items = filteredDocuments
        let activeId = store.activeDocument?.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        isShelfExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isShelfExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("文献书架")
                            .font(StudyDesignTokens.sidebarSectionFont(scale: min(1.1, z)))
                    }
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Text("\(items.count)")
                    .font(.system(size: 11.5 * min(1.1, z), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(StudyDesignTokens.tertiaryText)

                Spacer()

                Button {
                    onActivateStudio?()
                    store.importDocumentPanel()
                } label: {
                    Text("+ 导入")
                        .font(.system(size: 11.5 * min(1.1, z), weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
            .padding(.horizontal, 4)

            if isShelfExpanded {
                if items.isEmpty {
                    Text("点击右上角导入 PDF / EPUB / Markdown 文献，或点击 ✨ 生成示例文献。")
                        .font(.system(size: 12))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                } else {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { doc in
                            documentRow(doc: doc, isSelected: doc.id == activeId, z: z)
                        }
                    }
                }
            }
        }
    }

    private func documentRow(doc: StudyDocument, isSelected: Bool, z: CGFloat) -> some View {
        let formatBadgeColor = formatTintColor(for: doc.format)

        return HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(formatBadgeColor.opacity(0.15))
                    .frame(width: 28, height: 32)
                VStack(spacing: 1) {
                    Image(systemName: doc.format.systemImage)
                        .font(.system(size: 11, weight: .semibold))
                    Text(doc.format.badgeLabel)
                        .font(.system(size: 7.5, weight: .bold))
                }
                .foregroundStyle(formatBadgeColor)
            }

            if renamingDocId == doc.id {
                TextField("文献标题", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .onSubmit {
                        store.renameDocument(id: doc.id, newTitle: renameDraft)
                        renamingDocId = nil
                    }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(doc.title)
                        .font(.system(size: 13 * min(1.1, z), weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text("P.\(doc.currentPage + 1)/\(doc.pageCount)")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(StudyDesignTokens.secondaryText)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(StudyDesignTokens.secondarySurface)
                                Capsule()
                                    .fill(accentColor)
                                    .frame(width: geo.size.width * CGFloat(doc.clampedProgress))
                            }
                        }
                        .frame(width: 44, height: 4)

                        Text(doc.progressBadgeText)
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(StudyDesignTokens.tertiaryText)

                        if doc.linkedMindmapId != nil {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 9.5))
                                .foregroundStyle(accentColor)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .stroke(isSelected ? StudyDesignTokens.selectedBorder(accent: accentColor) : Color.clear, lineWidth: 0.9)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .onTapGesture {
            store.selectDocument(doc.id)
            onActivateStudio?()
        }
        .contextMenu {
            Button("打开精读") {
                store.selectDocument(doc.id)
                onActivateStudio?()
            }
            Button("重命名文献…") {
                renamingDocId = doc.id
                renameDraft = doc.title
            }
            Button("批量提取 FSRS 闪卡") {
                store.selectDocument(doc.id)
                _ = store.batchGenerateFlashcardsForActiveDocument()
            }
            Button("推送全部摘录至 XMind 导图") {
                store.selectDocument(doc.id)
                store.sendSubtreeToMindMap(rootExcerptId: nil)
            }
            Button("在 Finder 中显示源文件") {
                NSWorkspace.shared.activateFileViewerSelecting([doc.fileURL])
            }
            Divider()
            Button(role: .destructive) {
                store.deleteDocument(id: doc.id)
            } label: {
                Label("移除文献与批注", systemImage: "trash")
            }
        }
    }

    // MARK: - Highlight Color & Tag Filters

    private func facetsFilterSection(z: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        isFiltersExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isFiltersExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("颜色与标签过滤")
                            .font(StudyDesignTokens.sidebarSectionFont(scale: min(1.1, z)))
                    }
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Spacer()

                if store.activeColorFilter != nil || store.activeTagFilter != nil {
                    Button("重置") {
                        store.activeColorFilter = nil
                        store.activeTagFilter = nil
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(.horizontal, 4)

            if isFiltersExpanded {
                HStack(spacing: 8) {
                    ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                        let isSelected = store.activeColorFilter?.caseInsensitiveCompare(swatch.hex) == .orderedSame
                        Button {
                            if isSelected {
                                store.activeColorFilter = nil
                            } else {
                                store.activeColorFilter = swatch.hex
                            }
                        } label: {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 17, height: 17)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? StudyDesignTokens.primaryText : Color.black.opacity(0.12), lineWidth: isSelected ? 2.0 : 0.6)
                                )
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                        .help("筛选\(swatch.label)摘录")
                    }
                }
                .padding(.horizontal, 4)

                let tags = store.availableTags
                if !tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(tags, id: \.self) { tag in
                                let active = store.activeTagFilter?.caseInsensitiveCompare(tag) == .orderedSame
                                Button {
                                    store.activeTagFilter = active ? nil : tag
                                } label: {
                                    Text("#\(tag)")
                                        .font(.system(size: 11, weight: active ? .semibold : .medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(
                                            active ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
                                            in: Capsule()
                                        )
                                        .foregroundStyle(active ? StudyDesignTokens.accessibleAccentText(for: accentHex) : StudyDesignTokens.secondaryText)
                                }
                                .buttonStyle(.plain)
                                .studyPointingHand()
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                }
            }
        }
    }

    private func formatTintColor(for format: StudyDocumentFormat) -> Color {
        switch format {
        case .pdf: return Color(studyHex: "#FF3B30")
        case .epub: return Color(studyHex: "#AF52DE")
        case .markdown: return Color(studyHex: "#007AFF")
        case .text: return Color(studyHex: "#8E8E93")
        }
    }
}
