import SwiftUI
import AppKit
import AexusCore

// MARK: - Global Shortcut Catalog Models

public enum ShortcutCheatCategory: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case globalAndNav = "全局与导航"
    case notesAndMath = "笔记与公式"
    case canvasAndWorkspace = "画布与图谱"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return L10n.t("全部", "All")
        case .globalAndNav: return L10n.t("全局与导航", "Global & Navigation")
        case .notesAndMath: return L10n.t("笔记与公式", "Notes & Math")
        case .canvasAndWorkspace: return L10n.t("Pad 画板与 Map 图谱", "Pad & Map")
        }
    }

    public var systemImage: String {
        switch self {
        case .all: return "sparkles"
        case .globalAndNav: return "command"
        case .notesAndMath: return "doc.richtext"
        case .canvasAndWorkspace: return "flowchart"
        }
    }
}

public struct ShortcutCheatEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let category: ShortcutCheatCategory
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let keyTokens: [String]
    public let keywords: [String]

    public init(
        id: String,
        category: ShortcutCheatCategory,
        title: String,
        subtitle: String,
        systemImage: String,
        keyTokens: [String],
        keywords: [String] = []
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.keyTokens = keyTokens
        self.keywords = keywords
    }
}

public struct ShortcutCheatSection: Identifiable, Equatable, Sendable {
    public let category: ShortcutCheatCategory
    public let entries: [ShortcutCheatEntry]
    public var id: String { category.id }
}

// MARK: - Frosted-Glass Global Shortcut Cheat Sheet HUD (`⌘/`)

/// Apple-native frosted-glass keyboard shortcut HUD (`⌘/`).
/// Features instant fuzzy filtering, `matchedGeometryEffect` category pills, sculpted multi-keycap badges,
/// tactile row hover highlights, and `Esc` / backdrop click dismissal.
public struct ShortcutCheatSheetHUDView: View {
    private let externalIsPresented: Binding<Bool>?
    private let onDismissCallback: (() -> Void)?
    public let accentColor: Color
    public let accentHex: String
    public let onReopenWelcomeGuide: (() -> Void)?

    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var categoryPillNamespace

    @State private var searchQuery: String = ""
    @State private var selectedCategory: ShortcutCheatCategory = .all
    @State private var copiedShortcutBanner: String? = nil
    @State private var isCloseHovered: Bool = false
    @State private var isGuideButtonHovered: Bool = false
    @State private var keyMonitor: Any? = nil
    @FocusState private var isSearchFocused: Bool

    /// Direct `AppState` convenience initializer (`ShortcutCheatSheetHUDView(appState: appState)`).
    public init(appState: AppState) {
        self.externalIsPresented = nil
        self.onDismissCallback = { [weak appState] in
            appState?.sidebarStore.isShortcutCheatSheetPresented = false
        }
        self.accentColor = appState.accentColor
        self.accentHex = appState.sidebarStore.snapshot.accentHex
        self.onReopenWelcomeGuide = { [weak appState] in
            appState?.presentOnboarding()
        }
    }

    /// Binding-based initializer for direct `ZStack` / state mounting.
    public init(
        isPresented: Binding<Bool>,
        accentColor: Color = AppleNotesTheme.goldenYellow,
        accentHex: String = AppleNotesTheme.defaultAccentHex,
        onReopenWelcomeGuide: (() -> Void)? = nil
    ) {
        self.externalIsPresented = isPresented
        self.onDismissCallback = nil
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.onReopenWelcomeGuide = onReopenWelcomeGuide
    }

    /// Closure-based initializer matching `GlobalOmniSearchOverlay` convention.
    public init(
        accentColor: Color = AppleNotesTheme.goldenYellow,
        accentHex: String = AppleNotesTheme.defaultAccentHex,
        onReopenWelcomeGuide: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.externalIsPresented = nil
        self.onDismissCallback = onDismiss
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.onReopenWelcomeGuide = onReopenWelcomeGuide
    }

    private func dismissHUD() {
        removeEscapeMonitor()
        let performDismiss = {
            externalIsPresented?.wrappedValue = false
            onDismissCallback?()
        }
        if reduceMotion {
            performDismiss()
        } else {
            withAnimation(AexusMotion.panelSpring) {
                performDismiss()
            }
        }
    }

    private var filteredSections: [ShortcutCheatSection] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let activeCategories: [ShortcutCheatCategory] = selectedCategory == .all
            ? [.globalAndNav, .notesAndMath, .canvasAndWorkspace]
            : [selectedCategory]

        var sections: [ShortcutCheatSection] = []
        for cat in activeCategories {
            let matching = Self.allEntries.filter { entry in
                guard entry.category == cat else { return false }
                guard !trimmed.isEmpty else { return true }
                if entry.title.lowercased().contains(trimmed) { return true }
                if entry.subtitle.lowercased().contains(trimmed) { return true }
                if entry.keyTokens.joined(separator: " ").lowercased().contains(trimmed) { return true }
                if entry.keyTokens.joined().lowercased().contains(trimmed) { return true }
                return entry.keywords.contains { $0.lowercased().contains(trimmed) }
            }
            if !matching.isEmpty {
                sections.append(ShortcutCheatSection(category: cat, entries: matching))
            }
        }
        return sections
    }

    public var body: some View {
        let _ = l10n.language
        GeometryReader { geo in
            let cardWidth = min(780, max(560, geo.size.width - 44))
            let cardHeight = min(548, max(420, geo.size.height - 36))

            ZStack {
                // Soft ambient backdrop
                Button {
                    dismissHUD()
                } label: {
                    Color.black.opacity(colorScheme == .dark ? 0.44 : 0.20)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("关闭快捷键速查背景遮罩", "Dismiss keyboard shortcuts overlay"))

                // Frosted Glass HUD Card
                VStack(spacing: 0) {
                    hudHeader
                    HairlineDivider(axis: .horizontal)
                    filterAndCategoryBar
                    HairlineDivider(axis: .horizontal)
                    shortcutsGridBody
                    HairlineDivider(axis: .horizontal)
                    hudFooter
                }
                .frame(width: cardWidth, height: cardHeight)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(
                                colorScheme == .dark
                                    ? AexusTokens.elevatedCard.opacity(0.86)
                                    : AexusTokens.canvasPaper.opacity(0.88)
                            )
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(.ultraThinMaterial)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.9)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.48 : 0.16), radius: 32, x: 0, y: 16)
                .shadow(color: Color.black.opacity(0.06), radius: 4, x: 0, y: 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .transition(
            reduceMotion
                ? .opacity
                : .scale(scale: 0.96).combined(with: .opacity)
        )
        .zIndex(90)
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
            installEscapeMonitor()
        }
        .onDisappear {
            removeEscapeMonitor()
        }
    }

    // MARK: - Header

    private var hudHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accentColor.opacity(colorScheme == .dark ? 0.20 : 0.13))
                    .frame(width: 34, height: 34)
                Image(systemName: "keyboard")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.accessibleAccentText(for: accentHex))
            }

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 8) {
                    Text(L10n.t("全局快捷键与效率速查", "Keyboard Shortcuts"))
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(AexusTokens.primaryInk)
                    SculptedKeycapRow(tokens: ["⌘", "/"])
                }
                Text(L10n.t("全键盘驱动笔记、数学公式、Pad 节点流图与 Map 笔记拓扑", "Keyboard-first flow across Notes, Math, Pad Node Flow, and Map Note Topology"))
                    .font(.system(size: 12))
                    .foregroundStyle(AexusTokens.secondaryInk)
            }

            Spacer()

            if let onReopenWelcomeGuide {
                Button {
                    dismissHUD()
                    onReopenWelcomeGuide()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(L10n.t("重看欢迎导览", "Welcome Tour"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(AppleNotesTheme.accessibleAccentText(for: accentHex))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                            .fill(isGuideButtonHovered ? accentColor.opacity(0.18) : accentColor.opacity(0.11))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.75)
                    )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: AexusTokens.Radius.sm))
                .aexusPointingHand()
                .onHover { hovering in
                    withAnimation(AexusMotion.microHover) {
                        isGuideButtonHovered = hovering
                    }
                }
                .help(L10n.t("重新打开三步交互特性欢迎导览", "Reopen the 3-step interactive welcome tour"))
            }

            Button {
                dismissHUD()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(isCloseHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(isCloseHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
                    )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 14))
            .aexusPointingHand()
            .onHover { hovering in
                withAnimation(AexusMotion.microHover) {
                    isCloseHovered = hovering
                }
            }
            .help(L10n.t("关闭速查面板 (Esc)", "Close shortcuts panel (Esc)"))
            .accessibilityLabel(L10n.t("关闭快捷键速查", "Close keyboard shortcuts"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Search & Animated Category Pills

    private var filterAndCategoryBar: some View {
        HStack(spacing: 12) {
            // Instant search box
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSearchFocused || !searchQuery.isEmpty ? AppleNotesTheme.accessibleAccentText(for: accentHex) : AexusTokens.secondaryInk)

                TextField(L10n.t("搜索快捷键，如 ⌘K、流图、拓扑…", "Search keys, e.g. ⌘K, Pad, Map…"), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .focused($isSearchFocused)

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(AexusTokens.tertiaryInk)
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                    .help(L10n.t("清空筛选词", "Clear search"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .frame(width: 255)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                    .fill(AexusTokens.subtleControlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                    .strokeBorder(
                        isSearchFocused ? accentColor.opacity(0.65) : AexusTokens.hairline,
                        lineWidth: isSearchFocused ? 1.2 : 0.75
                    )
            )

            Spacer(minLength: 4)

            // Smooth matchedGeometryEffect category capsules
            HStack(spacing: 3) {
                ForEach(ShortcutCheatCategory.allCases) { cat in
                    ShortcutCategoryTabPill(
                        category: cat,
                        isSelected: selectedCategory == cat,
                        accentColor: accentColor,
                        namespace: categoryPillNamespace
                    ) {
                        withAnimation(AexusMotion.snappySpring) {
                            selectedCategory = cat
                        }
                    }
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .fill(AexusTokens.subtleControlFill.opacity(0.85))
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    // MARK: - Grid Content

    @ViewBuilder
    private var shortcutsGridBody: some View {
        let sections = filteredSections
        if sections.isEmpty {
            ModuleEmptyStateView(
                kind: .searchNoResults,
                titleOverride: L10n.t("未匹配到相关快捷键", "No Matching Shortcuts"),
                subtitleOverride: L10n.t("尝试输入「搜索」「新建」「流图」「拓扑」或键位符号（如 K、F2）。", "Try searching for \"Search\", \"Node Flow\", \"Map\", or a key (e.g. K, F2)."),
                accentColor: accentColor,
                accentHex: accentHex,
                isCompact: true,
                primaryAction: ModuleEmptyStateAction(
                    title: L10n.t("重置筛选", "Reset Filter"),
                    systemImage: "arrow.counterclockwise",
                    style: .subtle
                ) {
                    withAnimation(AexusMotion.snappySpring) {
                        searchQuery = ""
                        selectedCategory = .all
                    }
                }
            )
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 14, alignment: .top),
                        GridItem(.flexible(), spacing: 14, alignment: .top)
                    ],
                    spacing: 14
                ) {
                    ForEach(sections) { section in
                        ShortcutGroupCard(
                            section: section,
                            accentColor: accentColor,
                            colorScheme: colorScheme
                        ) { entry in
                            let chord = entry.keyTokens.joined(separator: " ")
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("\(entry.title): \(chord)", forType: .string)
                            withAnimation(AexusMotion.snappySpring) {
                                copiedShortcutBanner = L10n.t("已复制 \(chord)", "Copied \(chord)")
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                withAnimation(AexusMotion.microHover) {
                                    copiedShortcutBanner = nil
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
    }

    // MARK: - Footer

    private var hudFooter: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppleNotesTheme.accessibleAccentText(for: accentHex))
                Text(L10n.t("提示：在正文输入 / 唤起块命令菜单，输入 [[ 关联任意笔记，输入算式加 = 即刻自动求值。", "Tip: Type / for block commands, [[ to link any note, or end a math expression with = to evaluate."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AexusTokens.secondaryInk)
                    .lineLimit(1)
            }

            Spacer()

            if let copied = copiedShortcutBanner {
                Text(copied)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.accessibleAccentText(for: accentHex))
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3)
                    .background(accentColor.opacity(0.14), in: Capsule())
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }

            HStack(spacing: 5) {
                Text(L10n.t("按", "Press"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AexusTokens.tertiaryInk)
                SculptedKeycapRow(tokens: ["Esc"])
                Text(L10n.t("关闭", "to close"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(AexusTokens.tertiaryInk)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(AexusTokens.sidebarSurface.opacity(0.65))
    }

    // MARK: - Keyboard Escape Handling

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if (NSApp.keyWindow?.firstResponder as? any NSTextInputClient)?.hasMarkedText() == true {
                return event
            }
            if event.keyCode == 53 { // Escape
                if !searchQuery.isEmpty {
                    searchQuery = ""
                    return nil
                }
                dismissHUD()
                return nil
            }
            return event
        }
    }

    private func removeEscapeMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    // MARK: - Curated Commercial Shortcut Definitions

    public static var allEntries: [ShortcutCheatEntry] {
        [
            // 1. 全局与导航
            ShortcutCheatEntry(
                id: "omni-search",
                category: .globalAndNav,
                title: L10n.t("统一全局搜索与命令中心", "Global Omni-Search & Commands"),
                subtitle: L10n.t("跨笔记、OCR、Pad 节点流图与文件夹检索；输入 > 执行命令", "Search notes, OCR, Pad Node Flow & folders; type > for commands"),
                systemImage: "magnifyingglass",
                keyTokens: ["⌘", "K"],
                keywords: ["search", "omni", "quick", "switcher", "command", "全局搜索", "快速跳转", "命令", "⇧⌘F", "⌘O"]
            ),
            ShortcutCheatEntry(
                id: "quick-switcher",
                category: .globalAndNav,
                title: L10n.t("快速跳转（直达顶部 OmniSearch）", "Quick Switcher"),
                subtitle: L10n.t("模糊与首字母缩写匹配任意笔记、文件夹与工作室", "Fuzzy-match any note, folder, or studio instantly"),
                systemImage: "bolt.horizontal.circle",
                keyTokens: ["⌘", "O"],
                keywords: ["switcher", "jump", "快速切换", "omnisearch"]
            ),
            ShortcutCheatEntry(
                id: "nav-notes",
                category: .globalAndNav,
                title: L10n.t("切换至 Notes 笔记目录树", "Switch to Notes"),
                subtitle: L10n.t("打开核心富文本与实时数学工作区", "Open rich-text notes and live math workspace"),
                systemImage: "folder",
                keyTokens: ["⌃", "1"],
                keywords: ["files", "explorer", "notes", "笔记"]
            ),
            ShortcutCheatEntry(
                id: "nav-canvas-diagram",
                category: .globalAndNav,
                title: L10n.t("Pad · 节点流图", "Pad · Node Flow"),
                subtitle: L10n.t("无边框节点流图画板，支持图形绑定笔记与双击跳转", "Borderless Node Flow canvas with shape-to-note binding & double-click jump"),
                systemImage: "flowchart",
                keyTokens: ["⌘", "5"],
                keywords: ["pad", "node flow", "nodeflow", "drawio", "diagram", "canvas", "节点流图", "流程图", "画板"]
            ),
            ShortcutCheatEntry(
                id: "nav-graph",
                category: .globalAndNav,
                title: L10n.t("Map · 笔记拓扑", "Map · Note Topology"),
                subtitle: L10n.t("可视化探索全库笔记双链星系与局部拓扑网络", "Explore vault-wide backlink constellations and local note topology"),
                systemImage: "point.3.connected.trianglepath.dotted",
                keyTokens: ["⌘", "4"],
                keywords: ["map", "topology", "note topology", "graph", "笔记拓扑", "图谱", "双链"]
            ),
            ShortcutCheatEntry(
                id: "nav-back",
                category: .globalAndNav,
                title: L10n.t("后退 / 返回节点流图", "Back / Return to Node Flow"),
                subtitle: L10n.t("沿浏览历史返回上一页，或从绑定笔记一键回到来源流图节点", "Step back in history or return to the source Node Flow shape"),
                systemImage: "chevron.backward.circle",
                keyTokens: ["⌘", "["],
                keywords: ["back", "return", "history", "node flow", "返回", "后退", "节点流图"]
            ),
            ShortcutCheatEntry(
                id: "nav-forward",
                category: .globalAndNav,
                title: L10n.t("前进至下一页", "Navigate Forward"),
                subtitle: L10n.t("在浏览历史记录中向前跳转", "Step forward in navigation history"),
                systemImage: "chevron.forward.circle",
                keyTokens: ["⌘", "]"],
                keywords: ["forward", "history", "前进"]
            ),
            ShortcutCheatEntry(
                id: "nav-views",
                category: .globalAndNav,
                title: L10n.t("切换列表 / 画廊 / 附件视图", "List / Gallery / Attachments View"),
                subtitle: L10n.t("快速在笔记列表 (⌘1)、卡片画廊 (⌘2) 与附件中心 (⌘3) 之间切换", "Switch between Notes List (⌘1), Gallery (⌘2), and Attachments (⌘3)"),
                systemImage: "square.grid.2x2",
                keyTokens: ["⌘", "1 / 2 / 3"],
                keywords: ["list", "gallery", "attachments", "view", "列表", "画廊", "附件"]
            ),
            ShortcutCheatEntry(
                id: "toggle-inspector",
                category: .globalAndNav,
                title: L10n.t("切换右侧检查器 / 分屏笔记", "Toggle Inspector / Split Note"),
                subtitle: L10n.t("在笔记中展开详情检查器，或在 Pad 中切换右侧分屏笔记", "Toggle Note Inspector in Notes or Split Note in Pad"),
                systemImage: "sidebar.trailing",
                keyTokens: ["⌥", "⌘", "I"],
                keywords: ["inspector", "split", "outline", "backlinks", "检查器", "分屏"]
            ),
            ShortcutCheatEntry(
                id: "focus-mode",
                category: .globalAndNav,
                title: L10n.t("沉浸专注写作模式", "Focus Mode"),
                subtitle: L10n.t("收起侧栏干扰，聚焦当前创作页面", "Hide sidebars for distraction-free writing"),
                systemImage: "arrow.up.left.and.arrow.down.right",
                keyTokens: ["⌥", "⌘", "D"],
                keywords: ["focus", "zen", "专注"]
            ),
            ShortcutCheatEntry(
                id: "quick-note-win",
                category: .globalAndNav,
                title: L10n.t("悬浮速记便签窗", "Floating Quick Note"),
                subtitle: L10n.t("随时捕捉闪念灵感并沉淀入库", "Capture fleeting ideas in an always-on-top window"),
                systemImage: "macwindow.on.rectangle",
                keyTokens: ["⌃", "⌥", "⌘", "N"],
                keywords: ["quick note", "速记", "便签"]
            ),
            ShortcutCheatEntry(
                id: "shortcut-hud",
                category: .globalAndNav,
                title: L10n.t("全局快捷键速查浮层", "Keyboard Shortcuts HUD"),
                subtitle: L10n.t("随时呼出或收起本快捷键参考面板", "Toggle this keyboard shortcuts reference"),
                systemImage: "keyboard",
                keyTokens: ["⌘", "/"],
                keywords: ["shortcut", "help", "cheatsheet", "快捷键", "帮助"]
            ),
            ShortcutCheatEntry(
                id: "app-settings",
                category: .globalAndNav,
                title: L10n.t("打开应用偏好设置", "Preferences"),
                subtitle: L10n.t("自定义主题外观、中英双语、字号缩放与安全锁", "Customize theme, language, zoom scale, and note locks"),
                systemImage: "gearshape",
                keyTokens: ["⌘", ","],
                keywords: ["settings", "preferences", "language", "设置", "偏好", "语言"]
            ),

            // 2. 笔记与公式
            ShortcutCheatEntry(
                id: "new-note",
                category: .notesAndMath,
                title: L10n.t("新建笔记", "New Note"),
                subtitle: L10n.t("在当前选中文件夹内即刻新建笔记", "Create a new note in the selected folder"),
                systemImage: "square.and.pencil",
                keyTokens: ["⌘", "N"],
                keywords: ["create", "new", "note", "新建"]
            ),
            ShortcutCheatEntry(
                id: "new-folder",
                category: .notesAndMath,
                title: L10n.t("新建文件夹", "New Folder"),
                subtitle: L10n.t("创建层级子文件夹组织知识体系", "Create a nested folder to organize notes"),
                systemImage: "folder.badge.plus",
                keyTokens: ["⇧", "⌘", "N"],
                keywords: ["folder", "文件夹"]
            ),
            ShortcutCheatEntry(
                id: "slash-menu",
                category: .notesAndMath,
                title: L10n.t("唤起斜杠富媒体菜单", "Slash Command Menu"),
                subtitle: L10n.t("快速插入标题、表格、LaTeX、草图与流图", "Insert headings, tables, LaTeX, sketches & diagrams"),
                systemImage: "slash.circle",
                keyTokens: ["/"],
                keywords: ["slash", "table", "latex", "斜杠"]
            ),
            ShortcutCheatEntry(
                id: "wikilink-trigger",
                category: .notesAndMath,
                title: L10n.t("插入双向笔记引用", "Insert WikiLink"),
                subtitle: L10n.t("自动补全并建立跨文档双链回链", "Autocomplete and link any note with automatic backlinks"),
                systemImage: "link",
                keyTokens: ["[", "["],
                keywords: ["wikilink", "backlink", "双链"]
            ),
            ShortcutCheatEntry(
                id: "insert-link",
                category: .notesAndMath,
                title: L10n.t("添加链接…", "Add Link…"),
                subtitle: L10n.t("插入外部网址或内部笔记超链接", "Insert a web URL or internal note hyperlink"),
                systemImage: "link.badge.plus",
                keyTokens: ["⌥", "⌘", "K"],
                keywords: ["link", "url", "hyperlink", "链接", "超链接"]
            ),
            ShortcutCheatEntry(
                id: "math-eval",
                category: .notesAndMath,
                title: L10n.t("Math Notes 实时公式推演", "Live Math Evaluation"),
                subtitle: L10n.t("算式末尾输入等号自动计算支持变量链", "End any expression with = to evaluate chained variables"),
                systemImage: "function",
                keyTokens: ["="],
                keywords: ["math", "calculate", "数学", "公式"]
            ),
            ShortcutCheatEntry(
                id: "checklist-toggle",
                category: .notesAndMath,
                title: L10n.t("切换交互待办清单", "Toggle Checklist"),
                subtitle: L10n.t("支持优先级、截止日期与自定义分类", "Toggle interactive checklist items with priorities & due dates"),
                systemImage: "checklist",
                keyTokens: ["⇧", "⌘", "L"],
                keywords: ["todo", "task", "checklist", "待办", "清单"]
            ),
            ShortcutCheatEntry(
                id: "find-in-note",
                category: .notesAndMath,
                title: L10n.t("页内查找与替换", "Find & Replace"),
                subtitle: L10n.t("高亮定位当前笔记中的所有匹配段落", "Highlight and jump through matches in the current note"),
                systemImage: "text.magnifyingglass",
                keyTokens: ["⌘", "F"],
                keywords: ["find", "replace", "查找"]
            ),
            ShortcutCheatEntry(
                id: "move-to-trash",
                category: .notesAndMath,
                title: L10n.t("移至最近删除", "Move to Recently Deleted"),
                subtitle: L10n.t("安全移入废纸篓（支持 30 天内恢复）", "Safely move to Trash (recoverable for 30 days)"),
                systemImage: "trash",
                keyTokens: ["⌘", "⌫"],
                keywords: ["delete", "trash", "删除"]
            ),

            // 3. Pad 画板与 Map 图谱
            ShortcutCheatEntry(
                id: "nodeflow-edit-label",
                category: .canvasAndWorkspace,
                title: L10n.t("编辑节点流图绑定图形标题", "Edit Bound Shape Label (Node Flow)"),
                subtitle: L10n.t("直接重命名已绑定笔记的节点图形（双击图形直达笔记）", "Edit label of a note-bound shape in Node Flow (double-click opens note)"),
                systemImage: "pencil.line",
                keyTokens: ["F2"],
                keywords: ["f2", "node flow", "nodeflow", "shape", "label", "rename", "bind", "节点流图", "绑定", "标题", "编辑"]
            ),
            ShortcutCheatEntry(
                id: "canvas-duplicate",
                category: .canvasAndWorkspace,
                title: L10n.t("节点流图克隆选中图形", "Duplicate Shape (Node Flow)"),
                subtitle: L10n.t("保留样式快速复制节点流图图形组件", "Clone selected Node Flow shapes with styling intact"),
                systemImage: "plus.square.on.square",
                keyTokens: ["⌘", "D"],
                keywords: ["duplicate", "copy", "node flow", "复制", "克隆", "节点流图"]
            ),
            ShortcutCheatEntry(
                id: "canvas-fit",
                category: .canvasAndWorkspace,
                title: L10n.t("画板自适应居中缩放", "Fit & Center Canvas"),
                subtitle: L10n.t("一键将节点流图或笔记拓扑优雅居中呈现", "Fit Node Flow or Note Topology cleanly into view"),
                systemImage: "viewfinder",
                keyTokens: ["⌘", "0"],
                keywords: ["fit", "zoom", "reset", "pad", "居中", "缩放"]
            ),
            ShortcutCheatEntry(
                id: "canvas-zoom",
                category: .canvasAndWorkspace,
                title: L10n.t("无级放大 / 缩小视图", "Smooth Zoom In / Out"),
                subtitle: L10n.t("适配全应用字号与画板平滑镜头缩放", "Scale app typography and canvas zoom smoothly"),
                systemImage: "plus.magnifyingglass",
                keyTokens: ["⌘", "+ / -"],
                keywords: ["zoom in", "zoom out", "放大", "缩小"]
            )
        ]
    }
}

// MARK: - Category Pill with Matched Geometry Slider

private struct ShortcutCategoryTabPill: View {
    let category: ShortcutCheatCategory
    let isSelected: Bool
    let accentColor: Color
    let namespace: Namespace.ID
    let action: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: category.systemImage)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                Text(category.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? AexusTokens.primaryInk : (isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk))
            .padding(.horizontal, 9.5)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(AexusTokens.elevatedCard)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(0.06), radius: 3, x: 0, y: 1)
                        .matchedGeometryEffect(id: "shortcut_cat_pill", in: namespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(AexusTokens.hoverFill)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Group Card & Tactile Shortcut Row

private struct ShortcutGroupCard: View {
    let section: ShortcutCheatSection
    let accentColor: Color
    let colorScheme: ColorScheme
    let onSelectEntry: (ShortcutCheatEntry) -> Void

    @ObservedObject private var l10n = AexusLocalization.shared

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: section.category.systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(section.category.title)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AexusTokens.secondaryInk)
                Spacer()
                Text("\(section.entries.count)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AexusTokens.tertiaryInk)
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)

            VStack(spacing: 3) {
                ForEach(section.entries) { entry in
                    ShortcutItemRow(entry: entry, accentColor: accentColor) {
                        onSelectEntry(entry)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .fill(
                    colorScheme == .dark
                        ? AexusTokens.sidebarSurface.opacity(0.75)
                        : AexusTokens.warmCanvasBackdrop.opacity(0.92)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .strokeBorder(AexusTokens.hairline, lineWidth: 0.75)
        )
    }
}

private struct ShortcutItemRow: View {
    let entry: ShortcutCheatEntry
    let accentColor: Color
    let action: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false

    var body: some View {
        let _ = l10n.language
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: entry.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isHovered ? accentColor : AexusTokens.secondaryInk)
                    .frame(width: 20, height: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .lineLimit(1)

                    Text(entry.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                SculptedKeycapRow(tokens: entry.keyTokens, isHighlighted: isHovered, accentColor: accentColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                    .fill(isHovered ? AexusTokens.hoverFill : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: AexusTokens.Radius.sm))
        .aexusPointingHand()
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(L10n.t("\(entry.title) (\(entry.keyTokens.joined(separator: " "))) · 点击复制快捷键", "\(entry.title) (\(entry.keyTokens.joined(separator: " "))) · Click to copy"))
    }
}

// MARK: - Sculpted Tactile Keycap Renderer

internal struct SculptedKeycapRow: View {
    let tokens: [String]
    var isHighlighted: Bool = false
    var accentColor: Color = AppleNotesTheme.goldenYellow

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                Text(token)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isHighlighted ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                    .frame(minWidth: token.count == 1 ? 21 : nil)
                    .padding(.horizontal, token.count == 1 ? 4 : 6.5)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(AexusTokens.elevatedCard)
                            .shadow(color: Color.black.opacity(0.10), radius: 0.5, x: 0, y: 1.2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(
                                isHighlighted ? accentColor.opacity(0.45) : AexusTokens.hairline,
                                lineWidth: 0.8
                            )
                    )
            }
        }
    }
}
