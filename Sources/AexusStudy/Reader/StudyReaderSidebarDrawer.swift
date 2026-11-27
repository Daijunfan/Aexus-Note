import Foundation
import SwiftUI
import AppKit
@preconcurrency import PDFKit
import AexusCore

// MARK: - Thread-Safe PDF Page Thumbnail Cache (Ported from PdfThumbnailGrid.tsx & pdfThumbCache.ts)

@MainActor
public final class StudyPDFThumbnailCache: ObservableObject {
    public static let shared = StudyPDFThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()
    private var inFlightKeys: Set<String> = []
    @Published public private(set) var revision: Int = 0

    public init() {
        cache.countLimit = 180
    }

    public func cachedImage(documentId: UUID, pageIndex: Int, rotation: Int) -> NSImage? {
        let key = makeKey(documentId: documentId, pageIndex: pageIndex, rotation: rotation)
        return cache.object(forKey: key as NSString)
    }

    public func requestThumbnailIfNeeded(
        pdfDocument: PDFDocument?,
        documentId: UUID,
        pageIndex: Int,
        rotation: Int,
        targetSize: CGSize = CGSize(width: 200, height: 268)
    ) {
        guard let pdfDocument, pageIndex >= 0, pageIndex < pdfDocument.pageCount else { return }
        let key = makeKey(documentId: documentId, pageIndex: pageIndex, rotation: rotation)
        if cache.object(forKey: key as NSString) != nil || inFlightKeys.contains(key) {
            return
        }
        guard let page = pdfDocument.page(at: pageIndex) else { return }
        inFlightKeys.insert(key)
        nonisolated(unsafe) let unsafePage = page

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let rendered = unsafePage.thumbnail(of: targetSize, for: .cropBox)
            Task { @MainActor in
                guard let self else { return }
                self.inFlightKeys.remove(key)
                self.cache.setObject(rendered, forKey: key as NSString)
                self.revision &+= 1
            }
        }
    }

    public func invalidate(documentId: UUID) {
        revision &+= 1
    }

    private func makeKey(documentId: UUID, pageIndex: Int, rotation: Int) -> String {
        "\(documentId.uuidString):\(pageIndex):\(rotation)"
    }
}

// MARK: - Collapsible Left Navigator Drawer (Thumbnails · Outline · Search · Bookmarks)

public struct StudyReaderSidebarDrawer: View {
    public let document: StudyDocument
    public let pdfDocument: PDFDocument?
    public let outlineItems: [StudyOutlineItem]
    public let searchHits: [StudySearchHit]
    public let bookmarks: [StudyBookmarkItem]
    public let excerpts: [StudyExcerpt]
    @ObservedObject public var controller: StudyReaderController
    public let accentColor: Color
    public let onSelectOutline: (StudyOutlineItem) -> Void
    public let onSelectSearchHit: (StudySearchHit) -> Void
    public let onToggleBookmark: (Int) -> Void
    public let onRemoveBookmark: (UUID) -> Void

    @ObservedObject private var thumbCache = StudyPDFThumbnailCache.shared
    @State private var collapsedOutlineIds: Set<String> = []

    public init(
        document: StudyDocument,
        pdfDocument: PDFDocument?,
        outlineItems: [StudyOutlineItem],
        searchHits: [StudySearchHit],
        bookmarks: [StudyBookmarkItem],
        excerpts: [StudyExcerpt],
        controller: StudyReaderController,
        accentColor: Color,
        onSelectOutline: @escaping (StudyOutlineItem) -> Void,
        onSelectSearchHit: @escaping (StudySearchHit) -> Void,
        onToggleBookmark: @escaping (Int) -> Void,
        onRemoveBookmark: @escaping (UUID) -> Void
    ) {
        self.document = document
        self.pdfDocument = pdfDocument
        self.outlineItems = outlineItems
        self.searchHits = searchHits
        self.bookmarks = bookmarks
        self.excerpts = excerpts
        self.controller = controller
        self.accentColor = accentColor
        self.onSelectOutline = onSelectOutline
        self.onSelectSearchHit = onSelectSearchHit
        self.onToggleBookmark = onToggleBookmark
        self.onRemoveBookmark = onRemoveBookmark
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
        .frame(width: 244)
        .background(StudyDesignTokens.sidebarBackground)
    }

    // MARK: - Segmented Tab Bar

    private var drawerTabBar: some View {
        HStack(spacing: 4) {
            ForEach(availableTabs) { tab in
                let isSelected = controller.activeDrawerTab == tab
                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        controller.activeDrawerTab = tab
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        Text(tab.title)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    )
                    .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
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
        let img = thumbCache.cachedImage(
            documentId: document.id,
            pageIndex: pageIndex,
            rotation: controller.pageRotationDegrees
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
                isCurrent ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .studyPointingHand()
        .onAppear {
            thumbCache.requestThumbnailIfNeeded(
                pdfDocument: pdfDocument,
                documentId: document.id,
                pageIndex: pageIndex,
                rotation: controller.pageRotationDegrees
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
                    title: "暂无文档目录",
                    subtitle: document.format == .pdf ? "可使用「缩略图」或「搜索」快速跳转页面" : "添加 # / ## 标题即可自动生成章节导航"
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
            isActive ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }

    // MARK: - Full-Text Search Drawer

    private var searchDrawerView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                TextField("搜索全文内容…", text: $controller.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !controller.searchQuery.isEmpty {
                    Button {
                        controller.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                    }
                    .buttonStyle(.plain)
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
                    title: "全文精准检索",
                    subtitle: "输入关键词跨页/跨章节查找，点击结果脉冲定位原文"
                )
            } else if searchHits.isEmpty {
                emptyDrawerState(
                    icon: "magnifyingglass",
                    title: "未找到匹配内容",
                    subtitle: "尝试更换关键词或缩短词组"
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        Text("共找到 \(searchHits.count) 处匹配")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                            .padding(.horizontal, 4)

                        ForEach(searchHits) { hit in
                            Button {
                                onSelectSearchHit(hit)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(document.format == .pdf ? "第 \(hit.pageIndex + 1) 页" : (hit.chapterTitle ?? "章节 \(hit.pageIndex + 1)"))
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(accentColor)
                                        Spacer()
                                    }
                                    Text(hit.snippet)
                                        .font(.system(size: 12))
                                        .foregroundStyle(StudyDesignTokens.primaryText)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.6)
                                )
                            }
                            .buttonStyle(.plain)
                            .studyPointingHand()
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    // MARK: - Bookmarks Drawer

    private var bookmarksDrawerView: some View {
        VStack(spacing: 0) {
            HStack {
                Text("已收藏页签 (\(bookmarks.count))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)
                Spacer()
                Button {
                    onToggleBookmark(controller.currentPageIndex)
                } label: {
                    Label(
                        bookmarkedPageSet.contains(controller.currentPageIndex) ? "取消当前页" : "添加当前页",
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
                    title: "暂无页签",
                    subtitle: "点击右上角「添加当前页」或工具栏书签图标收藏关键页"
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
                                            Text(document.format == .pdf ? "第 \(bm.pageIndex + 1) 页" : "章节 \(bm.pageIndex + 1)")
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
