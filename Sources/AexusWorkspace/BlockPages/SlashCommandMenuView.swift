import Foundation
import SwiftUI
import AexusCore

// MARK: - Slash Command Item & Fuzzy Catalog (Ported from Aexus-Bot `SlashCategories.tsx`)

/// Actionable command entry surfaced inside `SlashCommandMenu` when typing `/`.
public struct SlashCommandAction: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let badge: String?
    public let category: SlashCommandCategory
    public let aliases: [String]
    public let blockType: PageBlockType
    public let columnCountOverride: Int?

    public init(
        id: String,
        title: String,
        subtitle: String,
        systemImage: String,
        badge: String? = nil,
        category: SlashCommandCategory,
        aliases: [String] = [],
        blockType: PageBlockType,
        columnCountOverride: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.badge = badge
        self.category = category
        self.aliases = aliases
        self.blockType = blockType
        self.columnCountOverride = columnCountOverride
    }

    public static var defaultCatalog: [SlashCommandAction] {
        [
            SlashCommandAction(
                id: "paragraph",
                title: PageBlockType.paragraph.localizedDisplayName,
                subtitle: PageBlockType.paragraph.localizedSubtitle,
                systemImage: PageBlockType.paragraph.systemImage,
                category: .basic,
                aliases: PageBlockType.paragraph.slashAliases,
                blockType: .paragraph
            ),
            SlashCommandAction(
                id: "heading1",
                title: PageBlockType.heading1.localizedDisplayName,
                subtitle: PageBlockType.heading1.localizedSubtitle,
                systemImage: PageBlockType.heading1.systemImage,
                badge: "#",
                category: .basic,
                aliases: PageBlockType.heading1.slashAliases,
                blockType: .heading1
            ),
            SlashCommandAction(
                id: "heading2",
                title: PageBlockType.heading2.localizedDisplayName,
                subtitle: PageBlockType.heading2.localizedSubtitle,
                systemImage: PageBlockType.heading2.systemImage,
                badge: "##",
                category: .basic,
                aliases: PageBlockType.heading2.slashAliases,
                blockType: .heading2
            ),
            SlashCommandAction(
                id: "heading3",
                title: PageBlockType.heading3.localizedDisplayName,
                subtitle: PageBlockType.heading3.localizedSubtitle,
                systemImage: PageBlockType.heading3.systemImage,
                badge: "###",
                category: .basic,
                aliases: PageBlockType.heading3.slashAliases,
                blockType: .heading3
            ),
            SlashCommandAction(
                id: "todo",
                title: PageBlockType.todo.localizedDisplayName,
                subtitle: PageBlockType.todo.localizedSubtitle,
                systemImage: PageBlockType.todo.systemImage,
                badge: "[]",
                category: .basic,
                aliases: PageBlockType.todo.slashAliases,
                blockType: .todo
            ),
            SlashCommandAction(
                id: "bulletList",
                title: PageBlockType.bulletList.localizedDisplayName,
                subtitle: PageBlockType.bulletList.localizedSubtitle,
                systemImage: PageBlockType.bulletList.systemImage,
                badge: "-",
                category: .basic,
                aliases: PageBlockType.bulletList.slashAliases,
                blockType: .bulletList
            ),
            SlashCommandAction(
                id: "numberedList",
                title: PageBlockType.numberedList.localizedDisplayName,
                subtitle: PageBlockType.numberedList.localizedSubtitle,
                systemImage: PageBlockType.numberedList.systemImage,
                badge: "1.",
                category: .basic,
                aliases: PageBlockType.numberedList.slashAliases,
                blockType: .numberedList
            ),
            SlashCommandAction(
                id: "toggle",
                title: PageBlockType.toggle.localizedDisplayName,
                subtitle: PageBlockType.toggle.localizedSubtitle,
                systemImage: PageBlockType.toggle.systemImage,
                badge: ">>",
                category: .basic,
                aliases: PageBlockType.toggle.slashAliases,
                blockType: .toggle
            ),
            SlashCommandAction(
                id: "callout",
                title: PageBlockType.callout.localizedDisplayName,
                subtitle: PageBlockType.callout.localizedSubtitle,
                systemImage: PageBlockType.callout.systemImage,
                category: .basic,
                aliases: PageBlockType.callout.slashAliases,
                blockType: .callout
            ),
            SlashCommandAction(
                id: "quote",
                title: PageBlockType.quote.localizedDisplayName,
                subtitle: PageBlockType.quote.localizedSubtitle,
                systemImage: PageBlockType.quote.systemImage,
                badge: ">",
                category: .basic,
                aliases: PageBlockType.quote.slashAliases,
                blockType: .quote
            ),
            SlashCommandAction(
                id: "divider",
                title: PageBlockType.divider.localizedDisplayName,
                subtitle: PageBlockType.divider.localizedSubtitle,
                systemImage: PageBlockType.divider.systemImage,
                badge: "---",
                category: .basic,
                aliases: PageBlockType.divider.slashAliases,
                blockType: .divider
            ),
            SlashCommandAction(
                id: "columns2",
                title: L10n.t("两栏布局", "2 Columns"),
                subtitle: L10n.t("并排可拖拽宽度的 2 栏布局", "Side-by-side 2-column resizable layout"),
                systemImage: "rectangle.split.2x1",
                badge: "2x",
                category: .layout,
                aliases: ["2col", "columns", "two columns", "split", "两列", "两栏", "分栏"],
                blockType: .columnList,
                columnCountOverride: 2
            ),
            SlashCommandAction(
                id: "columns3",
                title: L10n.t("三栏布局", "3 Columns"),
                subtitle: L10n.t("并排可拖拽宽度的 3 栏布局", "Side-by-side 3-column resizable layout"),
                systemImage: "rectangle.split.3x1",
                badge: "3x",
                category: .layout,
                aliases: ["3col", "three columns", "grid", "三列", "三栏", "三分栏"],
                blockType: .columnList,
                columnCountOverride: 3
            ),
            SlashCommandAction(
                id: "inlineDatabase",
                title: PageBlockType.inlineDatabase.localizedDisplayName,
                subtitle: PageBlockType.inlineDatabase.localizedSubtitle,
                systemImage: PageBlockType.inlineDatabase.systemImage,
                badge: "DB",
                category: .database,
                aliases: PageBlockType.inlineDatabase.slashAliases,
                blockType: .inlineDatabase
            ),
            SlashCommandAction(
                id: "subpageLink",
                title: L10n.t("子页面", "Sub-page"),
                subtitle: PageBlockType.subpageLink.localizedSubtitle,
                systemImage: PageBlockType.subpageLink.systemImage,
                category: .embeds,
                aliases: PageBlockType.subpageLink.slashAliases,
                blockType: .subpageLink
            ),
            SlashCommandAction(
                id: "studyExcerptEmbed",
                title: L10n.t("MarginNote 精读摘录", "MarginNote Study Excerpt"),
                subtitle: PageBlockType.studyExcerptEmbed.localizedSubtitle,
                systemImage: PageBlockType.studyExcerptEmbed.systemImage,
                category: .embeds,
                aliases: PageBlockType.studyExcerptEmbed.slashAliases,
                blockType: .studyExcerptEmbed
            ),
            SlashCommandAction(
                id: "mindMapEmbed",
                title: L10n.t("XMind 思维导图", "XMind Mind Map"),
                subtitle: PageBlockType.mindMapEmbed.localizedSubtitle,
                systemImage: PageBlockType.mindMapEmbed.systemImage,
                category: .embeds,
                aliases: PageBlockType.mindMapEmbed.slashAliases,
                blockType: .mindMapEmbed
            ),
            SlashCommandAction(
                id: "bookmark",
                title: PageBlockType.bookmark.localizedDisplayName,
                subtitle: PageBlockType.bookmark.localizedSubtitle,
                systemImage: PageBlockType.bookmark.systemImage,
                category: .embeds,
                aliases: PageBlockType.bookmark.slashAliases,
                blockType: .bookmark
            ),
            SlashCommandAction(
                id: "codeBlock",
                title: PageBlockType.codeBlock.localizedDisplayName,
                subtitle: PageBlockType.codeBlock.localizedSubtitle,
                systemImage: PageBlockType.codeBlock.systemImage,
                badge: "```",
                category: .advanced,
                aliases: PageBlockType.codeBlock.slashAliases,
                blockType: .codeBlock
            ),
            SlashCommandAction(
                id: "equation",
                title: L10n.t("数学公式 (LaTeX)", "Math Equation (LaTeX)"),
                subtitle: PageBlockType.equation.localizedSubtitle,
                systemImage: PageBlockType.equation.systemImage,
                badge: "$$",
                category: .advanced,
                aliases: PageBlockType.equation.slashAliases,
                blockType: .equation
            ),
            SlashCommandAction(
                id: "syncedBlock",
                title: PageBlockType.syncedBlock.localizedDisplayName,
                subtitle: PageBlockType.syncedBlock.localizedSubtitle,
                systemImage: PageBlockType.syncedBlock.systemImage,
                category: .advanced,
                aliases: PageBlockType.syncedBlock.slashAliases,
                blockType: .syncedBlock
            ),
            SlashCommandAction(
                id: "tableOfContents",
                title: PageBlockType.tableOfContents.localizedDisplayName,
                subtitle: PageBlockType.tableOfContents.localizedSubtitle,
                systemImage: PageBlockType.tableOfContents.systemImage,
                badge: "TOC",
                category: .advanced,
                aliases: PageBlockType.tableOfContents.slashAliases,
                blockType: .tableOfContents
            )
        ]
    }

    public static func filter(
        query rawQuery: String,
        category: SlashCommandCategory = .all,
        catalog: [SlashCommandAction] = defaultCatalog
    ) -> [SlashCommandAction] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = (category == .all || !query.isEmpty)
            ? catalog
            : catalog.filter { $0.category == category }

        guard !query.isEmpty else { return pool }

        let scored: [(action: SlashCommandAction, score: Int)] = pool.compactMap { item in
            if let s = QuickSwitcherMatcher.score(
                query: query,
                title: item.title,
                subtitle: item.subtitle,
                keywords: item.aliases + [item.id]
            ) {
                return (item, s)
            }
            return nil
        }
        return scored.sorted { $0.score > $1.score }.map(\.action)
    }
}

// MARK: - Keyboard-Navigable Categorized Slash Command Menu

public struct SlashCommandMenu: View {
    public let query: String
    @Binding public var selectedCategory: SlashCommandCategory
    @Binding public var selectedIndex: Int
    public var accentColor: Color
    public let onSelectAction: (SlashCommandAction) -> Void
    public let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @Namespace private var categorySliderNamespace
    @State private var hoveredCategory: SlashCommandCategory? = nil

    public init(
        query: String,
        selectedCategory: Binding<SlashCommandCategory>,
        selectedIndex: Binding<Int>,
        accentColor: Color = Color(wsHex: "#007AFF"),
        onSelectAction: @escaping (SlashCommandAction) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.query = query
        self._selectedCategory = selectedCategory
        self._selectedIndex = selectedIndex
        self.accentColor = accentColor
        self.onSelectAction = onSelectAction
        self.onDismiss = onDismiss
    }

    public var filteredItems: [SlashCommandAction] {
        SlashCommandAction.filter(query: query, category: selectedCategory)
    }

    public var body: some View {
        let _ = l10n.language
        let items = filteredItems

        VStack(alignment: .leading, spacing: 0) {
            // Category Strip with matchedGeometryEffect sliding capsule
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(SlashCommandCategory.allCases) { category in
                        let isSelected = (selectedCategory == category)
                        let isHovered = (hoveredCategory == category)
                        Button {
                            withAnimation(AexusMotion.snappySpring) {
                                selectedCategory = category
                                selectedIndex = 0
                            }
                        } label: {
                            Text(category.localizedDisplayName)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? accentColor : (isHovered ? .primary : .secondary))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background {
                                    if isSelected {
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .fill(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.13))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                                    .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.75)
                                            )
                                            .matchedGeometryEffect(id: "slashCategoryPill", in: categorySliderNamespace)
                                    } else if isHovered {
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .fill(AexusTokens.hoverFill)
                                    }
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 6.5))
                        .aexusPointingHand()
                        .onHover { hovering in
                            withAnimation(AexusMotion.microHover) {
                                if hovering {
                                    hoveredCategory = category
                                } else if hoveredCategory == category {
                                    hoveredCategory = nil
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }

            Rectangle()
                .fill(AexusTokens.hairline)
                .frame(height: 0.75)

            // Filtered Command List
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2.5) {
                        if items.isEmpty {
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle()
                                        .fill(accentColor.opacity(0.12))
                                        .frame(width: 28, height: 28)
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(accentColor)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L10n.t("未找到匹配的块命令", "No matching commands"))
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(L10n.t("试试其他关键词，或按 Esc 继续输入", "Try another keyword, or press Esc to keep typing"))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(14)
                        } else {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                Button {
                                    onSelectAction(item)
                                } label: {
                                    slashRow(item: item, isSelected: idx == selectedIndex)
                                }
                                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 8))
                                .aexusPointingHand()
                                .id(item.id)
                                .onHover { hovering in
                                    if hovering && selectedIndex != idx {
                                        withAnimation(AexusMotion.microHover) {
                                            selectedIndex = idx
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(6.5)
                }
                .frame(maxHeight: 294)
                .onChange(of: selectedIndex) { _, newIdx in
                    guard newIdx >= 0 && newIdx < items.count else { return }
                    withAnimation(AexusMotion.microHover) {
                        proxy.scrollTo(items[newIdx].id, anchor: .center)
                    }
                }
            }

            Rectangle()
                .fill(AexusTokens.hairline)
                .frame(height: 0.75)

            // Keyboard Shortcuts Footer
            HStack(spacing: 12) {
                shortcutLegend(key: "↑↓", label: L10n.t("选择", "Select"))
                shortcutLegend(key: "↵", label: L10n.t("插入", "Insert"))
                shortcutLegend(key: "Esc", label: L10n.t("关闭", "Close"))
                Spacer()
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(AexusTokens.subtleControlFill, in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.02))
        }
        .frame(width: 356)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.85)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.44 : 0.14), radius: 18, x: 0, y: 8)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.16 : 0.04), radius: 3, x: 0, y: 1)
    }

    private func slashRow(item: SlashCommandAction, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                            ? accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)
                            : AexusTokens.elevatedCard.opacity(colorScheme == .dark ? 0.75 : 0.92)
                    )
                    .frame(width: 31, height: 31)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                isSelected ? accentColor.opacity(0.38) : AexusTokens.hairline,
                                lineWidth: 0.75
                            )
                    )

                Image(systemName: item.systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isSelected ? accentColor : .primary)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                highlightedText(item.title, query: query)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(item.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let badge = item.badge {
                AexusKbdBadge(badge, fontSize: 10)
            }
        }
        .padding(.horizontal, 8.5)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isSelected
                        ? accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11)
                        : Color.clear
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isSelected ? accentColor.opacity(0.28) : Color.clear,
                    lineWidth: 0.75
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func highlightedText(_ source: String, query rawQuery: String) -> Text {
        let needle = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty,
              let range = source.range(of: needle, options: .caseInsensitive) else {
            return Text(source)
        }
        let prefix = String(source[..<range.lowerBound])
        let matched = String(source[range])
        let suffix = String(source[range.upperBound...])
        return Text(prefix) + Text(matched).foregroundColor(accentColor) + Text(suffix)
    }

    private func shortcutLegend(key: String, label: String) -> some View {
        HStack(spacing: 4) {
            AexusKbdBadge(key, fontSize: 9.5)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}
