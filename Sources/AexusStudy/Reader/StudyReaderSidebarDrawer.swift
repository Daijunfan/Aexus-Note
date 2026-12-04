import Foundation
import SwiftUI
import AppKit
@preconcurrency import PDFKit
import AexusCore

// MARK: - Collapsible Left Navigator Drawer (Thumbnails · Outline · Search · Bookmarks)

public struct StudyReaderSidebarDrawer: View {
    static let drawerWidth: CGFloat = 244
    public let document: StudyDocument
    public let pdfDocument: PDFDocument?
    public let outlineItems: [StudyOutlineItem]
    public let searchHits: [StudySearchHit]
    public let bookmarks: [StudyBookmarkItem]
    public let excerpts: [StudyExcerpt]
    @ObservedObject public var controller: StudyReaderController
    public let accentColor: Color
    private let fillsWidth: Bool
    private let activeSearchHitID: UUID?
    public let onSelectOutline: (StudyOutlineItem) -> Void
    public let onSelectSearchHit: (StudySearchHit) -> Void
    public let onToggleBookmark: (Int) -> Void
    public let onRemoveBookmark: (UUID) -> Void
    private let onSubmitSearch: () -> Void

    @Namespace private var drawerTabNamespace
    @ObservedObject private var thumbCache = StudyPDFThumbnailCache.shared
    @ObservedObject private var i18n = AexusLocalization.shared
    @State private var collapsedOutlineIds: Set<String> = []
    @State private var hoveredThumbIndex: Int? = nil
    @State private var hoveredOutlineId: String? = nil
    @State private var hoveredSearchHitId: UUID? = nil
    @State private var searchScrollTargetID: UUID?
    @FocusState private var isSearchInputFocused: Bool

    public init(
        document: StudyDocument,
        pdfDocument: PDFDocument?,
        outlineItems: [StudyOutlineItem],
        searchHits: [StudySearchHit],
        bookmarks: [StudyBookmarkItem],
        excerpts: [StudyExcerpt],
        controller: StudyReaderController,
        accentColor: Color,
        fillsWidth: Bool = false,
        activeSearchHitID: UUID? = nil,
        onSelectOutline: @escaping (StudyOutlineItem) -> Void,
        onSelectSearchHit: @escaping (StudySearchHit) -> Void,
        onToggleBookmark: @escaping (Int) -> Void,
        onRemoveBookmark: @escaping (UUID) -> Void,
        onSubmitSearch: @escaping () -> Void = {}
    ) {
        self.document = document
        self.pdfDocument = pdfDocument
        self.outlineItems = outlineItems
        self.searchHits = searchHits
        self.bookmarks = bookmarks
        self.excerpts = excerpts
        self.controller = controller
        self.accentColor = accentColor
        self.fillsWidth = fillsWidth
        self.activeSearchHitID = activeSearchHitID
        self.onSelectOutline = onSelectOutline
        self.onSelectSearchHit = onSelectSearchHit
        self.onToggleBookmark = onToggleBookmark
        self.onRemoveBookmark = onRemoveBookmark
        self.onSubmitSearch = onSubmitSearch
    }

    private var availableTabs: [StudyReaderDrawerTab] {
        if document.format == .pdf {
            return StudyReaderDrawerTab.allCases
        }
        return [.outline, .search, .bookmarks]
    }

    private var highlightColorsByPage: [Int: [String]] {
        var map: [Int: [String]] = [:]
        for ex in excerpts {
            let normHex = StudyDesignTokens.normalizedHighlightHex(ex.colorHex)
            var list = map[ex.pageIndex] ?? []
            if !list.contains(normHex) {
                list.append(normHex)
            }
            map[ex.pageIndex] = list
        }
        return map
    }

    private var bookmarkedPageSet: Set<Int> {
        Set(bookmarks.map(\.pageIndex))
    }

    public var body: some View {
        let _ = i18n.isEnglish
        VStack(spacing: 0) {
            drawerTabBar
            StudyHairlineDivider(axis: .horizontal)

            Group {
                switch controller.activeDrawerTab {
                case .thumbnails:
                    if document.format == .pdf {
                        pdfThumbnailGrid
                    } else {
                        outlineListView
                    }
                case .outline:
                    outlineListView
                case .search:
                    searchDrawerView
                case .bookmarks:
                    bookmarksDrawerView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: fillsWidth ? nil : Self.drawerWidth)
        .background(StudyDesignTokens.sidebarBackground)
    }

    // MARK: - Segmented Tab Bar

    private var drawerTabBar: some View {
        HStack(spacing: 2) {
            ForEach(availableTabs) { tab in
                let isSelected = controller.activeDrawerTab == tab
                Button(action: {
                    withAnimation(StudyDesignTokens.microSpring) {
                        controller.activeDrawerTab = tab
                    }
                }) {
                    drawerTabPillLabel(tab: tab, isSelected: isSelected)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
        }
        .padding(3)
        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
    }

    private func drawerTabPillLabel(tab: StudyReaderDrawerTab, isSelected: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: tab.systemImage)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
            Text(tab.title)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(StudyDesignTokens.cardBackground)
                    .shadow(color: Color.black.opacity(0.06), radius: 2, y: 1)
                    .matchedGeometryEffect(id: "reader_drawer_tab_pill", in: drawerTabNamespace)
            }
        }
        .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.secondaryText)
    }

    // MARK: - 2-Column PDF Thumbnail Grid

    private var pdfThumbnailGrid: some View {
        let count = max(0, pdfDocument?.pageCount ?? document.pageCount)
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]
        let pageColors = highlightColorsByPage
        let bmSet = bookmarkedPageSet
        let _ = thumbCache.revision

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<count, id: \.self) { pageIdx in
                        pdfThumbnailTile(
                            pageIndex: pageIdx,
                            isCurrent: controller.currentPageIndex == pageIdx,
                            isBookmarked: bmSet.contains(pageIdx),
                            colors: pageColors[pageIdx] ?? []
                        )
                        .id(pageIdx)
                    }
                }
                .padding(10)
            }
            .onAppear {
                proxy.scrollTo(controller.currentPageIndex, anchor: .center)
            }
            .onChange(of: controller.currentPageIndex) { _, newPage in
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(newPage, anchor: .center)
                }
            }
        }
    }

    private func pdfThumbnailTile(
        pageIndex: Int,
        isCurrent: Bool,
        isBookmarked: Bool,
        colors: [String]
    ) -> some View {
        let targetSize = CGSize(width: 200, height: 268)
        let request = StudyPDFThumbnailRequestID(
            document: pdfDocument,
            documentId: document.id,
            pageIndex: pageIndex,
            rotation: controller.pageRotationDegrees,
            targetSize: targetSize,
            generation: thumbCache.generation(
                pdfDocument: pdfDocument, documentId: document.id
            )
        )
        let img = thumbCache.cachedImage(
            pdfDocument: pdfDocument,
            documentId: document.id,
            pageIndex: pageIndex,
            rotation: controller.pageRotationDegrees,
            targetSize: targetSize
        )

        return Button {
            controller.goToPage(pageIndex)
        } label: {
            VStack(spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white)
                        .aspectRatio(0.75, contentMode: .fit)
                        .overlay {
                            if let img {
                                Image(nsImage: img)
                                    .resizable()
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            } else {
                                Text("\(pageIndex + 1)")
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color.gray.opacity(0.6))
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(
                                    isCurrent ? accentColor : StudyDesignTokens.subtleBorder,
                                    lineWidth: isCurrent ? 2.0 : 0.75
                                )
                        )
                        .shadow(color: Color.black.opacity(isCurrent ? 0.12 : 0.05), radius: 3, x: 0, y: 1)

                    if isBookmarked {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(accentColor)
                            .padding(4)
                    }
                }

                HStack(spacing: 4) {
                    Text("\(pageIndex + 1)")
                        .font(.system(size: 11, weight: isCurrent ? .bold : .medium, design: .monospaced))
                        .foregroundStyle(isCurrent ? accentColor : StudyDesignTokens.secondaryText)

                    if !colors.isEmpty {
                        HStack(spacing: 2.5) {
                            ForEach(Array(colors.prefix(4).enumerated()), id: \.offset) { _, hex in
                                Circle()
                                    .fill(Color(studyHex: hex))
                                    .frame(width: 5.5, height: 5.5)
                            }
                        }
                    }
                }
            }
            .padding(4)
            .background(
                isCurrent
                    ? StudyDesignTokens.selectedFill(accent: accentColor)
                    : (hoveredThumbIndex == pageIndex ? StudyDesignTokens.hoverSurface : Color.clear),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(StudyDesignTokens.hoverAnimation) {
                hoveredThumbIndex = hovering ? pageIndex : (hoveredThumbIndex == pageIndex ? nil : hoveredThumbIndex)
            }
        }
        .studyPointingHand()
        .task(id: request) {
            guard !Task.isCancelled, controller.pageRotationDegrees == request.rotation else { return }
            thumbCache.requestThumbnailIfNeeded(
                pdfDocument: request.document,
                documentId: request.documentId,
                pageIndex: request.pageIndex,
                rotation: request.rotation,
                targetSize: request.targetSize
            )
        }
    }

    // MARK: - Hierarchical Outline Tree

    private var flattenedOutline: [StudyOutlineItem] {
        var result: [StudyOutlineItem] = []
        func visit(_ items: [StudyOutlineItem]) {
            for item in items {
                result.append(item)
                if !item.children.isEmpty && !collapsedOutlineIds.contains(item.id) {
                    visit(item.children)
                }
            }
        }
        visit(outlineItems)
        return result
    }

    private var outlineListView: some View {
        Group {
            if outlineItems.isEmpty {
                emptyDrawerState(
                    icon: "list.bullet.indent",
                    title: L10n.t("暂无文档目录", "No Table of Contents"),
                    subtitle: document.format == .pdf
                        ? L10n.t("可使用「缩略图」或「搜索」快速跳转页面", "Use Pages or Search to jump quickly")
                        : L10n.t("文档中未包含章节标题", "No headings detected in this document")
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(flattenedOutline) { item in
                            outlineRow(item)
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private func outlineRow(_ item: StudyOutlineItem) -> some View {
        let isActive = controller.currentPageIndex == item.pageIndex
        let isCollapsed = collapsedOutlineIds.contains(item.id)

        return HStack(spacing: 4) {
            if !item.children.isEmpty {
                Button {
                    if isCollapsed {
                        collapsedOutlineIds.remove(item.id)
                    } else {
                        collapsedOutlineIds.insert(item.id)
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 16)
            }

            Button {
                onSelectOutline(item)
            } label: {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: isActive ? .semibold : (item.level == 0 ? .medium : .regular)))
                        .foregroundStyle(isActive ? accentColor : StudyDesignTokens.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    Text(document.format == .pdf ? "P.\(item.pageIndex + 1)" : "§\(item.pageIndex + 1)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                }
                .padding(.vertical, 5)
                .padding(.trailing, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .studyPointingHand()
        }
        .padding(.leading, CGFloat(min(4, item.level)) * 12)
        .background(
            isActive
                ? StudyDesignTokens.selectedFill(accent: accentColor)
                : (hoveredOutlineId == item.id ? StudyDesignTokens.hoverSurface : Color.clear),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .onHover { hovering in
            withAnimation(StudyDesignTokens.hoverAnimation) {
                hoveredOutlineId = hovering ? item.id : (hoveredOutlineId == item.id ? nil : hoveredOutlineId)
            }
        }
    }

    // MARK: - Full-Text Search Drawer

    private var searchDrawerView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextField(L10n.t("搜索全文内容…", "Search document…"), text: $controller.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($isSearchInputFocused)
                    .onSubmit(onSubmitSearch)
                if !controller.searchQuery.isEmpty {
                    Button {
                        controller.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.t("清空搜索", "Clear Search"))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .padding(8)

            StudyHairlineDivider(axis: .horizontal)

            if controller.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptyDrawerState(
                    icon: "text.magnifyingglass",
                    title: L10n.t("全文检索", "Full-Text Search"),
                    subtitle: L10n.t("输入关键词跨页或跨章节查找内容", "Type keywords to search across pages or chapters")
                )
            } else if searchHits.isEmpty {
                emptyDrawerState(
                    icon: "magnifyingglass",
                    title: L10n.t("未找到匹配内容", "No Matches Found"),
                    subtitle: L10n.t("尝试更换关键词或缩短词组", "Try a different keyword or shorter phrase")
                )
            } else {
                searchResults
            }
        }
        .onAppear { isSearchInputFocused = true }
        .onChange(of: controller.isSearchBarVisible) { _, visible in
            if visible { isSearchInputFocused = true }
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        if fillsWidth {
            ScrollViewReader { proxy in
                ScrollView { searchResultRows.padding(8) }
                    .onChange(of: activeSearchHitID, initial: true) { _, id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id, anchor: .center) }
                    }
            }
        } else {
            ScrollView { searchResultRows.scrollTargetLayout().padding(8) }
                .scrollPosition(id: $searchScrollTargetID, anchor: .center)
                .onChange(of: activeSearchHitID, initial: true) { _, id in
                    withAnimation(.easeOut(duration: 0.18)) { searchScrollTargetID = id }
                }
        }
    }

    private var searchResultRows: some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            if !controller.isSearchBarVisible {
                Text(L10n.t("共找到 \(searchHits.count) 处匹配", "\(searchHits.count) matches"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                    .padding(.horizontal, 4)
            }

            ForEach(searchHits) { hit in
                searchResultRow(hit).id(hit.id)
            }
        }
    }

    private func searchResultRow(_ hit: StudySearchHit) -> some View {
        let selected = activeSearchHitID == hit.id
        return Button {
            onSelectSearchHit(hit)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(document.format == .pdf
                     ? L10n.t("第 \(hit.pageIndex + 1) 页", "Page \(hit.pageIndex + 1)")
                     : (hit.chapterTitle ?? L10n.t("章节 \(hit.pageIndex + 1)", "Chapter \(hit.pageIndex + 1)")))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                Text(hit.snippet)
                    .font(.system(size: 12))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                    .lineLimit(fillsWidth ? 2 : 3, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.cardBackground,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(selected ? accentColor : (hoveredSearchHitId == hit.id ? accentColor.opacity(0.45) : StudyDesignTokens.subtleBorder),
                            lineWidth: selected ? 1 : 0.7)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 7, showHoverBackground: false))
        .onHover { hovering in
            withAnimation(StudyDesignTokens.hoverAnimation) {
                hoveredSearchHitId = hovering ? hit.id : (hoveredSearchHitId == hit.id ? nil : hoveredSearchHitId)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .studyPointingHand()
    }

    // MARK: - Bookmarks Drawer

    private var bookmarksDrawerView: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.t("书签 (\(bookmarks.count))", "Bookmarks (\(bookmarks.count))"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                Spacer()
                Button {
                    onToggleBookmark(controller.currentPageIndex)
                } label: {
                    Label(
                        bookmarkedPageSet.contains(controller.currentPageIndex)
                            ? L10n.t("取消当前页", "Remove")
                            : L10n.t("收藏当前页", "Add Current"),
                        systemImage: bookmarkedPageSet.contains(controller.currentPageIndex) ? "bookmark.slash" : "bookmark.fill"
                    )
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            StudyHairlineDivider(axis: .horizontal)

            if bookmarks.isEmpty {
                emptyDrawerState(
                    icon: "bookmark",
                    title: L10n.t("暂无书签", "No Bookmarks"),
                    subtitle: L10n.t("点击右上角收藏重要页码或章节", "Bookmark important pages or chapters for quick return")
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(bookmarks) { bm in
                            HStack(spacing: 8) {
                                Button {
                                    controller.scrollToPageAndHighlight(pageIndex: bm.pageIndex, chapterId: bm.chapterId)
                                } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: "bookmark.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(accentColor)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(bm.label)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(StudyDesignTokens.primaryText)
                                                .lineLimit(1)
                                            Text(document.format == .pdf
                                                 ? L10n.t("第 \(bm.pageIndex + 1) 页", "Page \(bm.pageIndex + 1)")
                                                 : L10n.t("章节 \(bm.pageIndex + 1)", "Chapter \(bm.pageIndex + 1)"))
                                                .font(.system(size: 11))
                                                .foregroundStyle(StudyDesignTokens.tertiaryText)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .studyPointingHand()

                                Button {
                                    onRemoveBookmark(bm.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                                        .frame(width: 20, height: 20)
                                }
                                .buttonStyle(.plain)
                                .studyPointingHand()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private func emptyDrawerState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(StudyDesignTokens.tertiaryText)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.secondaryText)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(StudyDesignTokens.tertiaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
