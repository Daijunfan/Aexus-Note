import SwiftUI
import AppKit
import AexusCore

// MARK: - Unified Empty State Preset Domains

/// Canonical empty-state domains across all Aexus Notes studios and panels.
public enum ModuleEmptyStateKind: String, CaseIterable, Identifiable, Sendable {
    case notes
    case emptyFolder
    case studyShelf
    case studyBoard
    case studyCaughtUp
    case mindMap
    case diagram
    case workspaceDatabase
    case searchNoResults
    case attachments
    case trash

    public var id: String { rawValue }

    public var defaultSymbol: String {
        switch self {
        case .notes: return "note.text"
        case .emptyFolder: return "folder.badge.plus"
        case .studyShelf: return "book.pages"
        case .studyBoard: return "rectangle.on.rectangle.angled"
        case .studyCaughtUp: return "checkmark.seal.fill"
        case .mindMap: return "arrow.triangle.branch"
        case .diagram: return "flowchart"
        case .workspaceDatabase: return "square.grid.2x2"
        case .searchNoResults: return "magnifyingglass"
        case .attachments: return "paperclip"
        case .trash: return "trash"
        }
    }

    public var defaultTitle: String {
        switch self {
        case .notes: return L10n.t("选择或新建一篇笔记", "Select or Create a Note")
        case .emptyFolder: return L10n.t("此文件夹暂无笔记", "No Notes in This Folder")
        case .studyShelf: return L10n.t("开启超级阅读器", "Open Super Reader")
        case .studyBoard: return L10n.t("尚无阅读摘录卡片", "No Excerpts Yet")
        case .studyCaughtUp: return L10n.t("阅读进度已全部完成", "All Caught Up")
        case .mindMap: return L10n.t("开启 Pad · 思维导图", "Start a Mind Map")
        case .diagram: return L10n.t("创建 Pad · 节点流图", "Create a Node Flow")
        case .workspaceDatabase: return L10n.t("构建多维结构化空间", "Build Your Block Workspace")
        case .searchNoResults: return L10n.t("未找到匹配内容", "No Matching Results")
        case .attachments: return L10n.t("暂无附件与媒体", "No Attachments Yet")
        case .trash: return L10n.t("最近删除为空", "Recently Deleted Is Empty")
        }
    }

    public var defaultSubtitle: String {
        switch self {
        case .notes:
            return L10n.t(
                "支持原生极速富文本、输入 = 实时推演数学公式与 [[双向链接]] 知识网络。",
                "Fast native rich text, live math with =, and [[wikilink]] knowledge networks."
            )
        case .emptyFolder:
            return L10n.t(
                "在此文件夹下创建第一篇笔记，或从模板快速生成结构化文档。",
                "Create your first note here, or start from a structured template."
            )
        case .studyShelf:
            return L10n.t(
                "导入 PDF、EPUB、网页 HTML、Markdown、RTF/DOCX 或图片，沉浸阅读并划词生成思维导图摘录。",
                "Import PDF, EPUB, Web HTML, Markdown, RTF/DOCX, or images for distraction-free reading and Mind Map excerpts."
            )
        case .studyBoard:
            return L10n.t(
                "在阅读区划选重点文字或框选图表区域，摘录卡片将自动汇聚至思维导图并支持一键回跳原文。",
                "Highlight key passages or snip figures while reading to build your Mind Map with one-click jump-back to source."
            )
        case .studyCaughtUp:
            return L10n.t(
                "当前文献已整理完毕，可继续导入新文档或回到导图梳理知识脉络。",
                "Your reading queue is complete. Import a new document or refine your Mind Map."
            )
        case .mindMap:
            return L10n.t(
                "120Hz 原生矢量画板，支持 Tab / Return 极速延展分支、7 大结构与大纲演说视图。",
                "120Hz native vector canvas with Tab / Return rapid branching, 7 layouts, and outline presentation mode."
            )
        case .diagram:
            return L10n.t(
                "无边框自由节点流图画板，支持图形与笔记 1:1 双向绑定、双击跳转与 ⌘[ 一键返回。",
                "Borderless Node Flow canvas with 1:1 shape-to-note binding, double-click jump, and ⌘[ instant return."
            )
        case .workspaceDatabase:
            return L10n.t(
                "在看板、表格、时间线、日历、画廊与列表 6 大视图间自由切换，支持公式与关联汇总。",
                "Switch freely across Board, Table, Timeline, Calendar, Gallery, and List views with formulas and rollups."
            )
        case .searchNoResults:
            return L10n.t(
                "请尝试精简关键词、清除筛选条件，或输入 #标签 跨全库笔记与 OCR 文本检索。",
                "Try shorter keywords, clear filters, or type #tag to search across notes and OCR text."
            )
        case .attachments:
            return L10n.t(
                "拖入笔记的图片、PDF 文稿、手绘草图与录音将自动归集于此，支持空格键快速预览。",
                "Images, PDFs, sketches, and recordings added to notes appear here automatically with Spacebar Quick Look."
            )
        case .trash:
            return L10n.t(
                "删除的笔记将在此保留 30 天，期间可随时一键无损恢复至原文件夹。",
                "Deleted notes stay here for 30 days and can be restored to their original folder anytime."
            )
        }
    }

    public var defaultAccentHex: String? {
        switch self {
        case .notes, .emptyFolder: return nil
        case .studyShelf, .studyBoard: return "#E5A900"
        case .studyCaughtUp: return "#34C759"
        case .mindMap: return "#AF52DE"
        case .diagram: return "#F08705"
        case .workspaceDatabase: return "#007AFF"
        case .searchNoResults: return nil
        case .attachments: return "#00C7BE"
        case .trash: return "#8E8E93"
        }
    }

    public var defaultTips: [ModuleEmptyStateTip] {
        switch self {
        case .notes, .emptyFolder:
            return [
                ModuleEmptyStateTip(icon: "function", text: L10n.t("输入算式加 = 自动求值", "End math with = to evaluate"), shortcut: "="),
                ModuleEmptyStateTip(icon: "link", text: L10n.t("双链关联任意笔记", "Link any note with wikilinks"), shortcut: "[[")
            ]
        case .studyShelf:
            return [
                ModuleEmptyStateTip(icon: "arrow.down.doc", text: L10n.t("支持拖拽 PDF / EPUB / 网页 / 文档入库", "Drop PDF, EPUB, Web HTML, MD & docs"), shortcut: nil),
                ModuleEmptyStateTip(icon: "arrow.triangle.branch", text: L10n.t("划词摘录直连思维导图", "Highlights sync to Mind Map"), shortcut: "⌘6")
            ]
        case .studyBoard:
            return [
                ModuleEmptyStateTip(icon: "highlighter", text: L10n.t("底部胶囊切换划词 / 框选 / 手写", "Use capsule to highlight, snip, or ink"), shortcut: nil),
                ModuleEmptyStateTip(icon: "arrow.up.backward.circle", text: L10n.t("点击卡片页码秒回原文", "Click page badge to jump back to source"), shortcut: nil)
            ]
        case .studyCaughtUp:
            return [
                ModuleEmptyStateTip(icon: "arrow.triangle.branch", text: L10n.t("整理导图脉络", "Organize Mind Map excerpts"), shortcut: "⌘8")
            ]
        case .mindMap:
            return [
                ModuleEmptyStateTip(icon: "plus.rectangle.on.rectangle", text: L10n.t("新建子主题", "Add child topic"), shortcut: "Tab"),
                ModuleEmptyStateTip(icon: "return", text: L10n.t("新建同级主题", "Add sibling topic"), shortcut: "↩")
            ]
        case .diagram:
            return [
                ModuleEmptyStateTip(icon: "hand.draw", text: L10n.t("底部悬浮坞一键插入现代图形", "Insert clean shapes from the floating dock"), shortcut: nil),
                ModuleEmptyStateTip(icon: "link.badge.plus", text: L10n.t("绑定笔记并双击直达正文", "Bind notes & double-click to open"), shortcut: "F2")
            ]
        case .workspaceDatabase:
            return [
                ModuleEmptyStateTip(icon: "slash.circle", text: L10n.t("页面内唤起块级命令菜单", "Open block command menu"), shortcut: "/"),
                ModuleEmptyStateTip(icon: "tablecells", text: L10n.t("6 种数据视图零损切换", "Switch seamlessly across 6 views"), shortcut: nil)
            ]
        case .searchNoResults:
            return [
                ModuleEmptyStateTip(icon: "number", text: L10n.t("按标签精准筛选", "Filter by tag"), shortcut: "#tag"),
                ModuleEmptyStateTip(icon: "text.viewfinder", text: L10n.t("支持图片与 PDF 内 OCR 检索", "Includes OCR inside images & PDFs"), shortcut: nil)
            ]
        case .attachments:
            return [
                ModuleEmptyStateTip(icon: "eye", text: L10n.t("选中附件一键快速预览", "Preview selected attachment"), shortcut: "Space")
            ]
        case .trash:
            return []
        }
    }
}

// MARK: - Supporting Value Models

/// Subtle discovery hint pill displayed inside `ModuleEmptyStateView`.
public struct ModuleEmptyStateTip: Identifiable, Equatable, Sendable {
    public let id: String
    public let icon: String
    public let text: String
    public let shortcut: String?

    public init(id: String? = nil, icon: String, text: String, shortcut: String? = nil) {
        self.id = id ?? "\(icon)-\(text)"
        self.icon = icon
        self.text = text
        self.shortcut = shortcut
    }
}

/// Primary or secondary action descriptor for `ModuleEmptyStateView`.
public struct ModuleEmptyStateAction {
    public enum Style: Equatable, Sendable {
        case prominent
        case subtle
    }

    public let title: String
    public let systemImage: String?
    public let shortcutHint: String?
    public let style: Style
    public let tooltip: String?
    public let action: () -> Void

    public init(
        title: String,
        systemImage: String? = nil,
        shortcutHint: String? = nil,
        style: Style = .prominent,
        tooltip: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.shortcutHint = shortcutHint
        self.style = style
        self.tooltip = tooltip
        self.action = action
    }
}

// MARK: - Commercial Apple-Native Empty State Card (`ModuleEmptyStateView`)

/// Universal Sequoia Light Paper & Dark Aqua empty-state presentation component.
/// Eliminates bare single-line gray placeholders across Notes, Study, MindMap, Diagram,
/// Workspace Database, Search, Attachments, and Trash with luminous icon halos, concise value guidance,
/// discovery hints, and spring-loaded primary/secondary CTAs.
public struct ModuleEmptyStateView: View {
    public let systemImage: String
    public let title: String
    public let subtitle: String
    public let tips: [ModuleEmptyStateTip]
    public let accentColor: Color
    public let accentHex: String
    public let isCompact: Bool
    public let fillsAvailableSpace: Bool
    public let primaryAction: ModuleEmptyStateAction?
    public let secondaryAction: ModuleEmptyStateAction?

    private let presetKind: ModuleEmptyStateKind?
    private let explicitTitleOverride: String?
    private let explicitSubtitleOverride: String?
    private let explicitTipsOverride: [ModuleEmptyStateTip]?

    @ObservedObject private var l10n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isIconHovered: Bool = false
    @State private var hasAppeared: Bool = false

    public init(
        systemImage: String,
        title: String,
        subtitle: String,
        tips: [ModuleEmptyStateTip] = [],
        accentColor: Color = AppleNotesTheme.goldenYellow,
        accentHex: String = AppleNotesTheme.defaultAccentHex,
        isCompact: Bool = false,
        fillsAvailableSpace: Bool = true,
        primaryAction: ModuleEmptyStateAction? = nil,
        secondaryAction: ModuleEmptyStateAction? = nil
    ) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.tips = tips
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.isCompact = isCompact
        self.fillsAvailableSpace = fillsAvailableSpace
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
        self.presetKind = nil
        self.explicitTitleOverride = nil
        self.explicitSubtitleOverride = nil
        self.explicitTipsOverride = nil
    }

    /// Preset-driven convenience initializer covering all 11 studio states in 1 call.
    public init(
        kind: ModuleEmptyStateKind,
        titleOverride: String? = nil,
        subtitleOverride: String? = nil,
        tipsOverride: [ModuleEmptyStateTip]? = nil,
        accentColor: Color? = nil,
        accentHex: String? = nil,
        isCompact: Bool = false,
        fillsAvailableSpace: Bool = true,
        primaryAction: ModuleEmptyStateAction? = nil,
        secondaryAction: ModuleEmptyStateAction? = nil
    ) {
        let resolvedHex = accentHex ?? kind.defaultAccentHex ?? AppleNotesTheme.defaultAccentHex
        let resolvedColor = accentColor ?? Color(hex: resolvedHex)
        self.systemImage = kind.defaultSymbol
        self.title = titleOverride ?? kind.defaultTitle
        self.subtitle = subtitleOverride ?? kind.defaultSubtitle
        self.tips = tipsOverride ?? (isCompact ? [] : kind.defaultTips)
        self.accentColor = resolvedColor
        self.accentHex = resolvedHex
        self.isCompact = isCompact
        self.fillsAvailableSpace = fillsAvailableSpace
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
        self.presetKind = kind
        self.explicitTitleOverride = titleOverride
        self.explicitSubtitleOverride = subtitleOverride
        self.explicitTipsOverride = tipsOverride
    }

    public var body: some View {
        let _ = l10n.language
        let resolvedTitle = explicitTitleOverride ?? presetKind?.defaultTitle ?? title
        let resolvedSubtitle = explicitSubtitleOverride ?? presetKind?.defaultSubtitle ?? subtitle
        let resolvedTips = explicitTipsOverride ?? (presetKind.map { isCompact ? [] : $0.defaultTips } ?? tips)

        let cardContent = VStack(spacing: isCompact ? 12 : 18) {
            heroIconEmblem

            VStack(spacing: isCompact ? 5 : 7) {
                Text(resolvedTitle)
                    .font(.system(size: isCompact ? 14.5 : 18, weight: .semibold))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .multilineTextAlignment(.center)

                Text(resolvedSubtitle)
                    .font(.system(size: isCompact ? 12 : 13.5, weight: .regular))
                    .foregroundStyle(AexusTokens.secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2.5)
                    .frame(maxWidth: isCompact ? 260 : 390)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !resolvedTips.isEmpty {
                discoveryTipsRow(resolvedTips)
            }

            if primaryAction != nil || secondaryAction != nil {
                actionsRow
                    .padding(.top, isCompact ? 2 : 4)
            }
        }
        .padding(.horizontal, isCompact ? 18 : 32)
        .padding(.vertical, isCompact ? 20 : 30)
        .background(
            Group {
                if !isCompact {
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xl, style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? AexusTokens.elevatedCard.opacity(0.55)
                                : AexusTokens.warmCanvasBackdrop.opacity(0.82)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.xl, style: .continuous)
                                .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.8)
                        )
                        .shadow(
                            color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.04),
                            radius: 10,
                            x: 0,
                            y: 4
                        )
                }
            }
        )
        .opacity(hasAppeared ? 1.0 : 0.0)
        .scaleEffect(hasAppeared ? 1.0 : (reduceMotion ? 1.0 : 0.975))
        .onAppear {
            if reduceMotion {
                hasAppeared = true
            } else {
                withAnimation(AexusMotion.panelSpring) {
                    hasAppeared = true
                }
            }
        }

        if fillsAvailableSpace {
            cardContent
                .padding(isCompact ? 12 : 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            cardContent
        }
    }

    // MARK: - Subviews

    private var heroIconEmblem: some View {
        let badgeSize: CGFloat = isCompact ? 44 : 58
        let glyphSize: CGFloat = isCompact ? 19 : 25

        return ZStack {
            RoundedRectangle(cornerRadius: isCompact ? 13 : 17, style: .continuous)
                .fill(AexusTokens.elevatedCard)
                .overlay(
                    RoundedRectangle(cornerRadius: isCompact ? 13 : 17, style: .continuous)
                        .fill(accentColor.opacity(colorScheme == .dark ? (isIconHovered ? 0.16 : 0.12) : (isIconHovered ? 0.12 : 0.08)))
                )
                .frame(width: badgeSize, height: badgeSize)
                .overlay(
                    RoundedRectangle(cornerRadius: isCompact ? 13 : 17, style: .continuous)
                        .strokeBorder(
                            accentColor.opacity(isIconHovered ? 0.42 : 0.24),
                            lineWidth: 0.85
                        )
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.05), radius: 6, x: 0, y: 2)

            Image(systemName: systemImage)
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(accentColor)
        }
        .animation(AexusMotion.microHover, value: isIconHovered)
        .onHover { hovering in
            isIconHovered = hovering
        }
    }

    private func discoveryTipsRow(_ items: [ModuleEmptyStateTip]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ForEach(items) { tip in
                    tipCapsule(tip)
                }
            }
            VStack(spacing: 6) {
                ForEach(items) { tip in
                    tipCapsule(tip)
                }
            }
        }
    }

    private func tipCapsule(_ tip: ModuleEmptyStateTip) -> some View {
        HStack(spacing: 5.5) {
            Image(systemName: tip.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppleNotesTheme.accessibleAccentText(for: accentHex))

            Text(tip.text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(AexusTokens.secondaryInk)
                .lineLimit(1)

            if let shortcut = tip.shortcut, !shortcut.isEmpty {
                AexusKbdBadge(shortcut, fontSize: 10)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(AexusTokens.subtleControlFill.opacity(colorScheme == .dark ? 0.80 : 0.92))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(AexusTokens.hairline, lineWidth: 0.7)
        )
    }

    private var actionsRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                actionButtonsContent
            }
            VStack(spacing: 8) {
                actionButtonsContent
            }
        }
    }

    @ViewBuilder
    private var actionButtonsContent: some View {
        if let primaryAction {
            EmptyStateActionButton(
                descriptor: primaryAction,
                accentColor: accentColor,
                accentHex: accentHex,
                isCompact: isCompact
            )
        }

        if let secondaryAction {
            EmptyStateActionButton(
                descriptor: secondaryAction,
                accentColor: accentColor,
                accentHex: accentHex,
                isCompact: isCompact
            )
        }
    }
}

// MARK: - Tactile Action Button

private struct EmptyStateActionButton: View {
    let descriptor: ModuleEmptyStateAction
    let accentColor: Color
    let accentHex: String
    let isCompact: Bool

    @State private var isHovered: Bool = false

    private var isProminent: Bool {
        descriptor.style == .prominent
    }

    private var foregroundColor: Color {
        if isProminent {
            return AppleNotesTheme.contrastingForeground(forAccentHex: accentHex)
        }
        return isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk
    }

    var body: some View {
        Button(action: descriptor.action) {
            HStack(spacing: 6) {
                if let icon = descriptor.systemImage {
                    Image(systemName: icon)
                        .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
                }

                Text(descriptor.title)
                    .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                    .lineLimit(1)

                if let shortcut = descriptor.shortcutHint, !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(
                                    isProminent
                                        ? foregroundColor.opacity(0.14)
                                        : AexusTokens.subtleControlFill
                                )
                        )
                }
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, isCompact ? 12 : 15)
            .padding(.vertical, isCompact ? 6.5 : 8.5)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .fill(
                        isProminent
                            ? accentColor.opacity(isHovered ? 0.90 : 1.0)
                            : (isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .strokeBorder(
                        isProminent
                            ? accentColor.opacity(0.35)
                            : (isHovered ? AexusTokens.glassBorder : AexusTokens.hairline),
                        lineWidth: 0.8
                    )
            )
            .shadow(
                color: isProminent ? accentColor.opacity(isHovered ? 0.28 : 0.16) : Color.clear,
                radius: isHovered ? 10 : 6,
                x: 0,
                y: 3
            )
            .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.975, cornerRadius: AexusTokens.Radius.md))
        .aexusPointingHand()
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
        .help(descriptor.tooltip ?? descriptor.title)
        .accessibilityLabel(descriptor.title)
    }
}
