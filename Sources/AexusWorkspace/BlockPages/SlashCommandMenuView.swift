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

    public static let defaultCatalog: [SlashCommandAction] = [
        SlashCommandAction(
            id: "paragraph",
            title: "Text",
            subtitle: PageBlockType.paragraph.subtitle,
            systemImage: PageBlockType.paragraph.systemImage,
            category: .basic,
            aliases: PageBlockType.paragraph.slashAliases,
            blockType: .paragraph
        ),
        SlashCommandAction(
            id: "heading1",
            title: "Heading 1",
            subtitle: PageBlockType.heading1.subtitle,
            systemImage: PageBlockType.heading1.systemImage,
            badge: "#",
            category: .basic,
            aliases: PageBlockType.heading1.slashAliases,
            blockType: .heading1
        ),
        SlashCommandAction(
            id: "heading2",
            title: "Heading 2",
            subtitle: PageBlockType.heading2.subtitle,
            systemImage: PageBlockType.heading2.systemImage,
            badge: "##",
            category: .basic,
            aliases: PageBlockType.heading2.slashAliases,
            blockType: .heading2
        ),
        SlashCommandAction(
            id: "heading3",
            title: "Heading 3",
            subtitle: PageBlockType.heading3.subtitle,
            systemImage: PageBlockType.heading3.systemImage,
            badge: "###",
            category: .basic,
            aliases: PageBlockType.heading3.slashAliases,
            blockType: .heading3
        ),
        SlashCommandAction(
            id: "todo",
            title: "To-do List",
            subtitle: PageBlockType.todo.subtitle,
            systemImage: PageBlockType.todo.systemImage,
            badge: "[]",
            category: .basic,
            aliases: PageBlockType.todo.slashAliases,
            blockType: .todo
        ),
        SlashCommandAction(
            id: "bulletList",
            title: "Bulleted List",
            subtitle: PageBlockType.bulletList.subtitle,
            systemImage: PageBlockType.bulletList.systemImage,
            badge: "-",
            category: .basic,
            aliases: PageBlockType.bulletList.slashAliases,
            blockType: .bulletList
        ),
        SlashCommandAction(
            id: "numberedList",
            title: "Numbered List",
            subtitle: PageBlockType.numberedList.subtitle,
            systemImage: PageBlockType.numberedList.systemImage,
            badge: "1.",
            category: .basic,
            aliases: PageBlockType.numberedList.slashAliases,
            blockType: .numberedList
        ),
        SlashCommandAction(
            id: "toggle",
            title: "Toggle List",
            subtitle: PageBlockType.toggle.subtitle,
            systemImage: PageBlockType.toggle.systemImage,
            badge: ">>",
            category: .basic,
            aliases: PageBlockType.toggle.slashAliases,
            blockType: .toggle
        ),
        SlashCommandAction(
            id: "callout",
            title: "Callout",
            subtitle: PageBlockType.callout.subtitle,
            systemImage: PageBlockType.callout.systemImage,
            category: .basic,
            aliases: PageBlockType.callout.slashAliases,
            blockType: .callout
        ),
        SlashCommandAction(
            id: "quote",
            title: "Quote",
            subtitle: PageBlockType.quote.subtitle,
            systemImage: PageBlockType.quote.systemImage,
            badge: ">",
            category: .basic,
            aliases: PageBlockType.quote.slashAliases,
            blockType: .quote
        ),
        SlashCommandAction(
            id: "divider",
            title: "Divider",
            subtitle: PageBlockType.divider.subtitle,
            systemImage: PageBlockType.divider.systemImage,
            badge: "---",
            category: .basic,
            aliases: PageBlockType.divider.slashAliases,
            blockType: .divider
        ),
        SlashCommandAction(
            id: "columns2",
            title: "2 Columns",
            subtitle: "Side-by-side 2-column resizable layout",
            systemImage: "rectangle.split.2x1",
            badge: "2x",
            category: .layout,
            aliases: ["2col", "columns", "two columns", "split", "两列", "分栏"],
            blockType: .columnList,
            columnCountOverride: 2
        ),
        SlashCommandAction(
            id: "columns3",
            title: "3 Columns",
            subtitle: "Side-by-side 3-column resizable layout",
            systemImage: "rectangle.split.3x1",
            badge: "3x",
            category: .layout,
            aliases: ["3col", "three columns", "grid", "三列", "三分栏"],
            blockType: .columnList,
            columnCountOverride: 3
        ),
        SlashCommandAction(
            id: "inlineDatabase",
            title: "Inline Database",
            subtitle: PageBlockType.inlineDatabase.subtitle,
            systemImage: PageBlockType.inlineDatabase.systemImage,
            badge: "DB",
            category: .database,
            aliases: PageBlockType.inlineDatabase.slashAliases,
            blockType: .inlineDatabase
        ),
        SlashCommandAction(
            id: "subpageLink",
            title: "Sub-page",
            subtitle: PageBlockType.subpageLink.subtitle,
            systemImage: PageBlockType.subpageLink.systemImage,
            category: .embeds,
            aliases: PageBlockType.subpageLink.slashAliases,
            blockType: .subpageLink
        ),
        SlashCommandAction(
            id: "studyExcerptEmbed",
            title: "MarginNote Study Excerpt",
            subtitle: PageBlockType.studyExcerptEmbed.subtitle,
            systemImage: PageBlockType.studyExcerptEmbed.systemImage,
            category: .embeds,
            aliases: PageBlockType.studyExcerptEmbed.slashAliases,
            blockType: .studyExcerptEmbed
        ),
        SlashCommandAction(
            id: "mindMapEmbed",
            title: "XMind Mind Map",
            subtitle: PageBlockType.mindMapEmbed.subtitle,
            systemImage: PageBlockType.mindMapEmbed.systemImage,
            category: .embeds,
            aliases: PageBlockType.mindMapEmbed.slashAliases,
            blockType: .mindMapEmbed
        ),
        SlashCommandAction(
            id: "bookmark",
            title: "Web Bookmark",
            subtitle: PageBlockType.bookmark.subtitle,
            systemImage: PageBlockType.bookmark.systemImage,
            category: .embeds,
            aliases: PageBlockType.bookmark.slashAliases,
            blockType: .bookmark
        ),
        SlashCommandAction(
            id: "codeBlock",
            title: "Code Block",
            subtitle: PageBlockType.codeBlock.subtitle,
            systemImage: PageBlockType.codeBlock.systemImage,
            badge: "```",
            category: .advanced,
            aliases: PageBlockType.codeBlock.slashAliases,
            blockType: .codeBlock
        ),
        SlashCommandAction(
            id: "equation",
            title: "Math Equation (LaTeX)",
            subtitle: PageBlockType.equation.subtitle,
            systemImage: PageBlockType.equation.systemImage,
            badge: "$$",
            category: .advanced,
            aliases: PageBlockType.equation.slashAliases,
            blockType: .equation
        ),
        SlashCommandAction(
            id: "syncedBlock",
            title: "Synced Block",
            subtitle: PageBlockType.syncedBlock.subtitle,
            systemImage: PageBlockType.syncedBlock.systemImage,
            category: .advanced,
            aliases: PageBlockType.syncedBlock.slashAliases,
            blockType: .syncedBlock
        ),
        SlashCommandAction(
            id: "tableOfContents",
            title: "Table of Contents",
            subtitle: PageBlockType.tableOfContents.subtitle,
            systemImage: PageBlockType.tableOfContents.systemImage,
            badge: "TOC",
            category: .advanced,
            aliases: PageBlockType.tableOfContents.slashAliases,
            blockType: .tableOfContents
        )
    ]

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
        let items = filteredItems

        VStack(alignment: .leading, spacing: 0) {
            // Category Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(SlashCommandCategory.allCases) { category in
                        let isSelected = (selectedCategory == category)
                        Button {
                            selectedCategory = category
                            selectedIndex = 0
                        } label: {
                            Text(category.displayName)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? accentColor : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    isSelected
                                        ? accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }

            Divider()

            // Filtered Command List
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if items.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("No matching block commands")
                                        .font(.system(size: 12.5, weight: .medium))
                                    Text("Try another keyword or press Esc to keep typing")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(14)
                        } else {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                slashRow(item: item, isSelected: idx == selectedIndex)
                                    .id(item.id)
                                    .onTapGesture {
                                        onSelectAction(item)
                                    }
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 288)
                .onChange(of: selectedIndex) { _, newIdx in
                    guard newIdx >= 0 && newIdx < items.count else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(items[newIdx].id, anchor: .center)
                    }
                }
            }

            Divider()

            // Keyboard Shortcuts Footer
            HStack(spacing: 12) {
                shortcutLegend(key: "↑↓", label: "Navigate")
                shortcutLegend(key: "↵", label: "Insert")
                shortcutLegend(key: "Esc", label: "Close")
                Spacer()
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(BlockEditorTheme.elevatedSurface(colorScheme).opacity(0.6))
        }
        .frame(width: 348)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(BlockEditorTheme.elevatedSurface(colorScheme))
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.14), radius: 16, x: 0, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
        )
    }

    private func slashRow(item: SlashCommandAction, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)
                            : BlockEditorTheme.pageCanvas(colorScheme)
                    )
                    .frame(width: 30, height: 30)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.6)
                    )

                Image(systemName: item.systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isSelected ? accentColor : .primary)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                highlightedText(item.title, query: query)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                Text(item.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let badge = item.badge {
                Text(badge)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        BlockEditorTheme.hoverFill(colorScheme),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(
            isSelected
                ? accentColor.opacity(colorScheme == .dark ? 0.16 : 0.10)
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .contentShape(Rectangle())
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
        HStack(spacing: 3.5) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 4.5)
                .padding(.vertical, 1.5)
                .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 3.5))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }
}
