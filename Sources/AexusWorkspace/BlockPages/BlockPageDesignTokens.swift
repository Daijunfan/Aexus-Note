import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
import UniformTypeIdentifiers
#endif

// MARK: - BlockPage Core Model Localized Display Helpers (Internal)

internal extension BlockColorTone {
    var localizedDisplayName: String {
        switch self {
        case .default: return L10n.t("默认", "Default")
        case .gray: return L10n.t("灰色", "Gray")
        case .brown: return L10n.t("棕色", "Brown")
        case .orange: return L10n.t("橙色", "Orange")
        case .yellow: return L10n.t("黄色", "Yellow")
        case .green: return L10n.t("绿色", "Green")
        case .blue: return L10n.t("蓝色", "Blue")
        case .purple: return L10n.t("紫色", "Purple")
        case .pink: return L10n.t("粉色", "Pink")
        case .red: return L10n.t("红色", "Red")
        }
    }
}

internal extension BlockPageFontStyle {
    var localizedDisplayName: String {
        switch self {
        case .default: return L10n.t("无衬线", "Sans")
        case .serif: return L10n.t("衬线", "Serif")
        case .mono: return L10n.t("等宽", "Mono")
        }
    }
}

internal extension BlockPageCoverPreset {
    var localizedDisplayName: String {
        switch self {
        case .paper: return L10n.t("暖纸", "Warm Paper")
        case .ocean: return L10n.t("北欧海蓝", "Nordic Ocean")
        case .sage: return L10n.t("鼠尾草绿", "Botanical Sage")
        case .dusk: return L10n.t("暮色紫", "Twilight Dusk")
        case .amber: return L10n.t("暖琥珀", "Golden Amber")
        case .royal: return L10n.t("鸢尾紫", "Royal Iris")
        case .rose: return L10n.t("丝绒玫瑰", "Velvet Rose")
        case .graphite: return L10n.t("碳雾灰", "Carbon Mist")
        case .sunset: return L10n.t("琥珀日落", "Amber Sunset")
        case .sand: return L10n.t("流沙金", "Golden Sand")
        case .aurora: return L10n.t("北境极光", "Nordic Aurora")
        case .midnight: return L10n.t("午夜墨蓝", "Midnight Ink")
        }
    }
}

internal extension BlockCodeLanguage {
    var localizedDisplayName: String {
        switch self {
        case .text: return L10n.t("纯文本", "Plain Text")
        default: return displayName
        }
    }
}

internal extension SlashCommandCategory {
    var localizedDisplayName: String {
        switch self {
        case .all: return L10n.t("全部", "All")
        case .basic: return L10n.t("基础", "Basic")
        case .layout: return L10n.t("分栏", "Columns")
        case .database: return L10n.t("数据库", "Database")
        case .embeds: return L10n.t("精读与导图", "Study & Map")
        case .advanced: return L10n.t("高级", "Advanced")
        }
    }
}

internal extension PageBlockType {
    var localizedDisplayName: String {
        switch self {
        case .paragraph: return L10n.t("正文", "Text")
        case .heading1: return L10n.t("一级标题", "Heading 1")
        case .heading2: return L10n.t("二级标题", "Heading 2")
        case .heading3: return L10n.t("三级标题", "Heading 3")
        case .todo: return L10n.t("待办事项", "To-do List")
        case .bulletList: return L10n.t("无序列表", "Bulleted List")
        case .numberedList: return L10n.t("有序列表", "Numbered List")
        case .toggle: return L10n.t("折叠列表", "Toggle List")
        case .callout: return L10n.t("标注块", "Callout")
        case .quote: return L10n.t("引用", "Quote")
        case .codeBlock: return L10n.t("代码块", "Code Block")
        case .equation: return L10n.t("数学公式", "Math Equation")
        case .divider: return L10n.t("分割线", "Divider")
        case .columnList: return L10n.t("多栏布局 (2 / 3 栏)", "Columns (2 / 3)")
        case .subpageLink: return L10n.t("子页面链接", "Sub-page Link")
        case .syncedBlock: return L10n.t("同步块", "Synced Block")
        case .inlineDatabase: return L10n.t("内嵌数据库", "Inline Database")
        case .studyExcerptEmbed: return L10n.t("精读摘录", "Study Excerpt")
        case .mindMapEmbed: return L10n.t("思维导图", "Mind Map Embed")
        case .tableOfContents: return L10n.t("页面目录", "Table of Contents")
        case .bookmark: return L10n.t("网页书签", "Web Bookmark")
        }
    }

    var localizedSubtitle: String {
        switch self {
        case .paragraph: return L10n.t("普通或富文本正文段落", "Plain or styled body paragraph")
        case .heading1: return L10n.t("大号章节标题 (#)", "Large section heading (#)")
        case .heading2: return L10n.t("中号小节标题 (##)", "Medium section heading (##)")
        case .heading3: return L10n.t("紧凑子标题 (###)", "Compact subsection heading (###)")
        case .todo: return L10n.t("使用复选框跟踪待办任务 ([])", "Track actionable tasks with checkboxes ([])")
        case .bulletList: return L10n.t("创建简洁的项目符号列表 (-)", "Create a simple bulleted list (-)")
        case .numberedList: return L10n.t("创建有序编号列表 (1.)", "Create an ordered numbered list (1.)")
        case .toggle: return L10n.t("可展开和收起的嵌套折叠块", "Collapsible header with nested child blocks")
        case .callout: return L10n.t("带自定义图标与配色的高亮提示框", "Highlighted box with custom icon & tint")
        case .quote: return L10n.t("引用或摘录内容 (>)", "Editorial block quotation (>)")
        case .codeBlock: return L10n.t("支持语言标识与行号的代码片段 (```)", "Syntax-labeled code snippet with line numbers (```)")
        case .equation: return L10n.t("展示 LaTeX 数学公式 ($$)", "Display LaTeX mathematical expression ($$)")
        case .divider: return L10n.t("插入简洁的水平分割线 (---)", "Crisp horizontal rule (---)")
        case .columnList: return L10n.t("并排的 2 栏或 3 栏布局", "Side-by-side 2 or 3 column layout")
        case .subpageLink: return L10n.t("新建或关联嵌套子页面", "Create or link a nested child page")
        case .syncedBlock: return L10n.t("在多个页面间实时镜像同步内容", "Mirror blocks live across multiple pages")
        case .inlineDatabase: return L10n.t("嵌入多视图表格 / 看板 / 时间线数据库", "Embed a multi-view Table / Board / Timeline database")
        case .studyExcerptEmbed: return L10n.t("引用 MarginNote 精读摘录卡片", "Reference a MarginNote PDF/EPUB excerpt card")
        case .mindMapEmbed: return L10n.t("嵌入 XMind 思维导图引用卡片", "Embed an XMind workbook reference card")
        case .tableOfContents: return L10n.t("根据页面标题自动生成实时目录", "Live auto-generated outline of page headings")
        case .bookmark: return L10n.t("带标题与链接的网页书签卡片", "Rich link card with title and URL")
        }
    }
}

internal extension BlockPage {
    var localizedDisplayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L10n.t("无标题页面", "Untitled") : trimmed
    }
}

internal extension BlockWorkspaceTemplateCategory {
    var localizedTitle: String {
        switch self {
        case .all: return L10n.t("全部", "All")
        case .essentials: return L10n.t("每日效率", "Daily Essentials")
        case .engineering: return L10n.t("研发与项目", "Engineering")
        case .research: return L10n.t("学术精读", "Research")
        case .reflection: return L10n.t("复盘手记", "Reflection")
        case .databases: return L10n.t("多视图数据库", "Databases")
        }
    }
}

// MARK: - Block Editor Visual Tokens (Aligned with AppleNotesTheme & Sequoia Light Paper)

@MainActor
public enum BlockEditorTheme {
    public static let notionBlue = Color(wsHex: "#2383E2")

    public static func pageCanvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#191919") : Color(wsHex: "#FFFFFF")
    }

    public static func elevatedSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#202020") : Color(wsHex: "#F7F6F3")
    }

    public static func codeSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#252525") : Color(wsHex: "#F7F6F3")
    }

    public static func notionInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.81) : Color(wsHex: "#37352F")
    }

    public static func notionSecondaryInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.50) : Color(wsHex: "#37352F").opacity(0.60)
    }

    public static func notionTitlePlaceholderInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.22) : Color(wsHex: "#37352F").opacity(0.22)
    }

    public static func notionBodyPlaceholderInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.28) : Color(wsHex: "#37352F").opacity(0.32)
    }

    public static func subtleBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color(wsHex: "#37352F").opacity(0.09)
    }

    public static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color(wsHex: "#37352F").opacity(0.06)
    }

    public static func syncedRingColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#FF7A59") : Color(wsHex: "#E8593C")
    }

    public static func blockBackground(for tone: BlockColorTone, scheme: ColorScheme) -> Color {
        guard tone != .default else { return .clear }
        return Color(wsHex: scheme == .dark ? tone.darkBackgroundHex : tone.lightBackgroundHex)
    }

    public static func blockTextForeground(for tone: BlockColorTone, scheme: ColorScheme) -> Color {
        guard tone != .default else { return notionInk(scheme) }
        return Color(wsHex: scheme == .dark ? tone.darkInkHex : tone.lightInkHex)
    }

    public static var emojiGroups: [(title: String, emojis: [String])] {
        [
            (L10n.t("常用", "Frequent"), ["📝", "📄", "💡", "✨", "🔥", "🎯", "⚡️", "✅"]),
            (L10n.t("工作", "Work"), ["🚀", "📊", "📈", "🗓️", "🗂️", "🛠️", "💻", "📌"]),
            (L10n.t("学习", "Study"), ["📚", "📖", "🧠", "🔬", "🧪", "📐", "🧭", "🏆"]),
            (L10n.t("符号", "Symbols"), ["🧩", "🎨", "🏛️", "🌿", "☕️", "🔒", "🌟", "💬"])
        ]
    }

    public static let curatedEmojis: [String] = [
        "📝", "📄", "📚", "📖", "💡", "🚀", "🎯", "⚡️",
        "🧠", "🔬", "🧪", "📐", "🗂️", "📊", "📈", "🗓️",
        "✅", "🔥", "✨", "🌟", "🧭", "🛠️", "💻", "🧩",
        "🎨", "🏛️", "🌿", "☕️", "🔒", "📌", "🏆", "💬"
    ]

    public static let curatedSFSymbols: [String] = [
        "doc.richtext", "doc.text.fill", "book.pages", "books.vertical.fill",
        "sparkles", "lightbulb.fill", "bolt.fill", "flame.fill",
        "hammer.fill", "cpu.fill", "terminal.fill", "chevron.left.forwardslash.chevron.right",
        "tablecells", "rectangle.split.3x1", "calendar", "checklist",
        "arrow.triangle.branch", "brain.head.profile", "graduationcap.fill", "scope",
        "flag.fill", "star.fill", "bookmark.fill", "folder.fill"
    ]

    public static var coverOptions: [(id: String, name: String, previewHex: String)] {
        [
            ("paper", L10n.t("暖纸", "Warm Paper"), "#E6DAC6"),
            ("ocean", L10n.t("北欧海蓝", "Nordic Ocean"), "#8CC2F2"),
            ("sage", L10n.t("鼠尾草绿", "Botanical Sage"), "#9ED1AE"),
            ("dusk", L10n.t("暮色紫", "Royal Dusk"), "#B5A8EC"),
            ("sunset", L10n.t("琥珀日落", "Amber Sunset"), "#F5B88E"),
            ("sand", L10n.t("流沙金", "Golden Sand"), "#ECD08B"),
            ("rose", L10n.t("丝绒玫瑰", "Velvet Rose"), "#EEA6BD"),
            ("aurora", L10n.t("北境极光", "Nordic Aurora"), "#8EDAD4"),
            ("midnight", L10n.t("午夜墨蓝", "Midnight Ink"), "#4C588E"),
            ("graphite", L10n.t("碳雾灰", "Carbon Mist"), "#B9BEC8")
        ]
    }
}

// MARK: - Adaptive Page Icon View (Emoji or SF Symbol)

public struct BlockPageIconBadge: View {
    public let icon: String
    public var size: CGFloat = 20
    public var accentColor: Color = Color(wsHex: "#37352F")

    private static let defaultPlaceholderSymbols: Set<String> = [
        "doc", "doc.text", "doc.richtext", "note.text"
    ]

    public static func hasExplicitHeroIcon(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !defaultPlaceholderSymbols.contains(trimmed)
    }

    public init(icon: String, size: CGFloat = 20, accentColor: Color = Color(wsHex: "#37352F")) {
        self.icon = icon
        self.size = size
        self.accentColor = accentColor
    }

    private var trimmedIcon: String {
        icon.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isEmoji: Bool {
        guard !trimmedIcon.isEmpty, !trimmedIcon.hasPrefix("icon:") else { return false }
        if trimmedIcon.contains(".") || trimmedIcon.allSatisfy({ $0.isASCII }) {
            return false
        }
        return true
    }

    private var resolvedSFSymbol: String {
        let candidate: String
        if trimmedIcon.isEmpty {
            candidate = "doc.richtext"
        } else if trimmedIcon.hasPrefix("icon:") {
            let parts = trimmedIcon.split(separator: ":").map(String.init)
            if parts.count >= 2 {
                switch parts[1].lowercased() {
                case "sun", "cloudsun": candidate = "sun.max.fill"
                case "calendardays", "calendar": candidate = "calendar"
                case "target": candidate = "target"
                case "bookopen", "book": candidate = "book.pages"
                case "clipboardlist", "database": candidate = "tablecells"
                case "leaf", "sprout": candidate = "leaf.fill"
                case "microscope": candidate = "sparkles.rectangle.stack"
                case "graduationcap": candidate = "graduationcap.fill"
                case "compass": candidate = "safari"
                case "scale": candidate = "scalemass.fill"
                case "sparkles", "lightbulb": candidate = "lightbulb.fill"
                default: candidate = "doc.richtext"
                }
            } else {
                candidate = "doc.richtext"
            }
        } else {
            candidate = trimmedIcon
        }
        #if canImport(AppKit)
        if !Self.isValidSystemSymbol(candidate) {
            return "doc.richtext"
        }
        #endif
        return candidate
    }

    #if canImport(AppKit)
    @MainActor
    private static var symbolValidityCache: [String: Bool] = [:]

    @MainActor
    private static func isValidSystemSymbol(_ name: String) -> Bool {
        if let cached = symbolValidityCache[name] {
            return cached
        }
        let valid = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        symbolValidityCache[name] = valid
        return valid
    }
    #endif

    public var body: some View {
        if isEmoji {
            Text(trimmedIcon)
                .font(.system(size: size))
        } else {
            Image(systemName: resolvedSFSymbol)
                .font(.system(size: size * 0.86, weight: .semibold))
                .foregroundStyle(accentColor)
        }
    }
}

// MARK: - Editorial Page Cover Banner View

public struct BlockPageCoverBannerView: View {
    public let coverStyle: String
    public var height: CGFloat = 148
    public var isEditable: Bool = true
    public var onChangeCover: ((String?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false
    @State private var isPickerPresented: Bool = false

    public init(
        coverStyle: String,
        height: CGFloat = 148,
        isEditable: Bool = true,
        onChangeCover: ((String?) -> Void)? = nil
    ) {
        self.coverStyle = coverStyle
        self.height = height
        self.isEditable = isEditable
        self.onChangeCover = onChangeCover
    }

    public var body: some View {
        let _ = l10n.language
        ZStack(alignment: .bottomTrailing) {
            coverSurface
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()

            LinearGradient(
                colors: [
                    Color.clear,
                    BlockEditorTheme.pageCanvas(colorScheme).opacity(0.18)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 44)
            .allowsHitTesting(false)

            if isEditable && (isHovered || isPickerPresented) {
                HStack(spacing: 6) {
                    Button {
                        isPickerPresented.toggle()
                    } label: {
                        Label(L10n.t("更换封面", "Change Cover"), systemImage: "photo.on.rectangle.angled")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.8)
                            )
                            .shadow(color: Color.black.opacity(0.12), radius: 6, y: 2)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                    .aexusPointingHand()
                    .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) {
                        BlockCoverPickerPopover(
                            currentCover: coverStyle,
                            onSelect: { next in
                                onChangeCover?(next)
                                isPickerPresented = false
                            }
                        )
                    }

                    Button {
                        onChangeCover?(nil)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.8)
                            )
                            .shadow(color: Color.black.opacity(0.12), radius: 6, y: 2)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                    .aexusPointingHand()
                    .help(L10n.t("移除封面", "Remove Cover"))
                }
                .padding(.trailing, 20)
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(BlockEditorTheme.subtleBorder(colorScheme))
                .frame(height: 0.5)
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    @ViewBuilder
    private var coverSurface: some View {
        let trimmed = coverStyle.trimmingCharacters(in: .whitespacesAndNewlines)
        #if canImport(AppKit)
        if trimmed.hasPrefix("file://"),
           let url = URL(string: trimmed),
           let nsImg = NSImage(contentsOf: url) {
            Image(nsImage: nsImg)
                .resizable()
                .scaledToFill()
        } else if trimmed.hasPrefix("/"),
                  let nsImg = NSImage(contentsOfFile: trimmed) {
            Image(nsImage: nsImg)
                .resizable()
                .scaledToFill()
        } else {
            gradientCover(for: trimmed)
        }
        #else
        gradientCover(for: trimmed)
        #endif
    }

    @ViewBuilder
    private func gradientCover(for raw: String) -> some View {
        if raw.hasPrefix("#") {
            let base = Color(wsHex: raw)
            LinearGradient(
                colors: [base.opacity(colorScheme == .dark ? 0.55 : 0.35), base.opacity(colorScheme == .dark ? 0.25 : 0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            resolvedGradient(for: raw.lowercased())
        }
    }

    private func resolvedGradient(for key: String) -> LinearGradient {
        let isDark = (colorScheme == .dark)
        let stops: [Color]
        switch key {
        case "ocean", "blue":
            stops = isDark
                ? [Color(wsHex: "#152F4A"), Color(wsHex: "#1C3F60"), Color(wsHex: "#112236")]
                : [Color(wsHex: "#D8ECFF"), Color(wsHex: "#C2E0FC"), Color(wsHex: "#EAF4FF")]
        case "sage", "green":
            stops = isDark
                ? [Color(wsHex: "#1B3326"), Color(wsHex: "#233E2F"), Color(wsHex: "#15261D")]
                : [Color(wsHex: "#DCF0E2"), Color(wsHex: "#C7E4D0"), Color(wsHex: "#EDF7F0")]
        case "dusk", "royal", "purple":
            stops = isDark
                ? [Color(wsHex: "#2B2246"), Color(wsHex: "#21284A"), Color(wsHex: "#352140")]
                : [Color(wsHex: "#E7E0FA"), Color(wsHex: "#D7E3FF"), Color(wsHex: "#F3E0F7")]
        case "sunset", "orange":
            stops = isDark
                ? [Color(wsHex: "#3F2519"), Color(wsHex: "#462E19"), Color(wsHex: "#2E1C24")]
                : [Color(wsHex: "#FFE5D2"), Color(wsHex: "#FFF0D6"), Color(wsHex: "#FFD9DE")]
        case "sand", "amber", "yellow":
            stops = isDark
                ? [Color(wsHex: "#3B3019"), Color(wsHex: "#2D2516"), Color(wsHex: "#3E321C")]
                : [Color(wsHex: "#FBF0D4"), Color(wsHex: "#F4E1B2"), Color(wsHex: "#FDF7E7")]
        case "rose", "pink":
            stops = isDark
                ? [Color(wsHex: "#3E1E2C"), Color(wsHex: "#2F1B29"), Color(wsHex: "#44212B")]
                : [Color(wsHex: "#FFDDE7"), Color(wsHex: "#FCE8F1"), Color(wsHex: "#FFD4DD")]
        case "aurora", "teal":
            stops = isDark
                ? [Color(wsHex: "#143437"), Color(wsHex: "#1B3045"), Color(wsHex: "#19392F")]
                : [Color(wsHex: "#D3F6F2"), Color(wsHex: "#DCF0FF"), Color(wsHex: "#D8F7E6")]
        case "midnight":
            stops = isDark
                ? [Color(wsHex: "#15192C"), Color(wsHex: "#202746"), Color(wsHex: "#111420")]
                : [Color(wsHex: "#DCE1F7"), Color(wsHex: "#E8ECFC"), Color(wsHex: "#CDD6F2")]
        case "graphite", "gray":
            stops = isDark
                ? [Color(wsHex: "#2B2D32"), Color(wsHex: "#212327"), Color(wsHex: "#1B1C20")]
                : [Color(wsHex: "#EAECEF"), Color(wsHex: "#D7DBE2"), Color(wsHex: "#F4F5F7")]
        default: // "paper"
            stops = isDark
                ? [Color(wsHex: "#2E2821"), Color(wsHex: "#211E1B"), Color(wsHex: "#2A241D")]
                : [Color(wsHex: "#F6EFE4"), Color(wsHex: "#EAE0CE"), Color(wsHex: "#FAF6F0")]
        }
        return LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Cover Style & Icon Picker Popovers

public struct BlockCoverPickerPopover: View {
    public let currentCover: String?
    public let onSelect: (String?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(currentCover: String?, onSelect: @escaping (String?) -> Void) {
        self.currentCover = currentCover
        self.onSelect = onSelect
    }

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    public var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.t("页面封面", "Page Cover"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if currentCover != nil {
                    Button(L10n.t("移除", "Remove")) {
                        onSelect(nil)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .aexusPointingHand()
                }
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(BlockEditorTheme.coverOptions, id: \.id) { option in
                    let isSelected = currentCover?.lowercased() == option.id
                    Button {
                        onSelect(option.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(wsHex: option.previewHex), Color(wsHex: option.previewHex).opacity(0.55)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(height: 36)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(isSelected ? Color.accentColor : BlockEditorTheme.subtleBorder(colorScheme), lineWidth: isSelected ? 2 : 0.75)
                                )

                            Text(option.name)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            #if canImport(AppKit)
            Divider()
            Button {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.image]
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false
                if panel.runModal() == .OK, let url = panel.url {
                    onSelect(url.absoluteString)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                    Text(L10n.t("选择本地图片…", "Choose Local Image…"))
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            #endif
        }
        .padding(14)
        .frame(width: 280)
    }
}

public struct BlockPageIconPickerPopover: View {
    public let currentIcon: String
    public let accentColor: Color
    public let onSelect: (String) -> Void

    @State private var tab: Int = 0
    @State private var filterText: String = ""
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(
        currentIcon: String,
        accentColor: Color = Color(wsHex: "#E5A900"),
        onSelect: @escaping (String) -> Void
    ) {
        self.currentIcon = currentIcon
        self.accentColor = accentColor
        self.onSelect = onSelect
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)

    private var filteredSymbols: [String] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return BlockEditorTheme.curatedSFSymbols }
        return BlockEditorTheme.curatedSFSymbols.filter { $0.lowercased().contains(q) }
    }

    public var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Picker("", selection: $tab) {
                    Text(L10n.t("表情", "Emoji")).tag(0)
                    Text(L10n.t("图标", "Icons")).tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Button {
                    let pool = tab == 0 ? BlockEditorTheme.curatedEmojis : BlockEditorTheme.curatedSFSymbols
                    if let random = pool.randomElement() {
                        onSelect(random)
                    }
                } label: {
                    Image(systemName: "dice")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme))
                        .padding(5)
                        .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
                .help(L10n.t("随机图标", "Random Icon"))

                if BlockPageIconBadge.hasExplicitHeroIcon(currentIcon) {
                    Button {
                        onSelect("")
                    } label: {
                        Text(L10n.t("移除", "Remove"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                    .help(L10n.t("移除页面图标", "Remove Page Icon"))
                }
            }

            if tab == 1 {
                TextField(L10n.t("筛选图标…", "Filter icons…"), text: $filterText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }

            if tab == 0 {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(BlockEditorTheme.emojiGroups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(BlockEditorTheme.notionSecondaryInk(colorScheme))
                            LazyVGrid(columns: gridColumns, spacing: 4) {
                                ForEach(group.emojis, id: \.self) { emoji in
                                    Button {
                                        onSelect(emoji)
                                    } label: {
                                        Text(emoji)
                                            .font(.system(size: 20))
                                            .frame(width: 30, height: 30)
                                            .background(
                                                currentIcon == emoji ? BlockEditorTheme.notionBlue.opacity(0.16) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: currentIcon != emoji))
                                    .aexusPointingHand()
                                }
                            }
                        }
                    }
                }
            } else {
                LazyVGrid(columns: gridColumns, spacing: 6) {
                    ForEach(filteredSymbols, id: \.self) { sym in
                        Button {
                            onSelect(sym)
                        } label: {
                            Image(systemName: sym)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(currentIcon == sym ? BlockEditorTheme.notionBlue : BlockEditorTheme.notionInk(colorScheme))
                                .frame(width: 28, height: 28)
                                .background(
                                    currentIcon == sym ? BlockEditorTheme.notionBlue.opacity(0.16) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: currentIcon != sym))
                        .aexusPointingHand()
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 292)
    }
}
