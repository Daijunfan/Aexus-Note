import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - MindMap Studio Modes, Adaptive AppleNotesTheme Surfaces & 8 SVIP Templates

/// Top-level studio mode switcher matching XMind Pro (`Map` / `Outliner` / `Gantt` / `Pitch`).
public enum MindMapStudioSubMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case map
    case outliner
    case gantt
    case pitch

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .map: return L10n.t("导图", "Map")
        case .outliner: return L10n.t("大纲", "Outliner")
        case .gantt: return L10n.t("甘特", "Gantt")
        case .pitch: return L10n.t("演说", "Pitch")
        }
    }

    public var englishLabel: String {
        switch self {
        case .map: return "Map"
        case .outliner: return "Outliner"
        case .gantt: return "Gantt"
        case .pitch: return "Pitch"
        }
    }

    public var systemImage: String {
        switch self {
        case .map: return "arrow.triangle.branch"
        case .outliner: return "list.bullet.indent"
        case .gantt: return "chart.bar.xaxis"
        case .pitch: return "play.rectangle.on.rectangle"
        }
    }

    public var tooltipHint: String {
        switch self {
        case .map: return L10n.t("120Hz 思维导图画布视图", "120Hz Mind Map Canvas")
        case .outliner: return L10n.t("结构化层级大纲视图", "Structured Hierarchical Outliner")
        case .gantt: return L10n.t("项目排期甘特时间线视图", "Project Schedule Gantt Timeline")
        case .pitch: return L10n.t("全屏沉浸演说演示模式", "Full-Screen Pitch Presentation Mode")
        }
    }
}

// MARK: - Localized Display Helpers for AexusCore MindMap Enums

public extension MindMapStructure {
    var localizedName: String {
        switch self {
        case .mindMap: return L10n.t("思维导图", "Mind Map")
        case .logicChart: return L10n.t("逻辑图", "Logic Chart")
        case .braceMap: return L10n.t("括号图", "Brace Map")
        case .orgChart: return L10n.t("组织架构", "Org Chart")
        case .treeChart: return L10n.t("树形图", "Tree Chart")
        case .timeline: return L10n.t("时间轴", "Timeline")
        case .fishbone: return L10n.t("鱼骨图", "Fishbone")
        }
    }

    var localizedDescription: String {
        switch self {
        case .mindMap: return L10n.t("左右均衡发散主题", "Balanced radial topics")
        case .logicChart: return L10n.t("自左向右逻辑推演", "Left-to-right reasoning")
        case .braceMap: return L10n.t("整体到局部括号拆解", "Whole-to-part curly braces")
        case .orgChart: return L10n.t("自上而下组织层级", "Top-down hierarchy")
        case .treeChart: return L10n.t("缩进大纲树形结构", "Indented outline tree")
        case .timeline: return L10n.t("按时间顺序推进里程碑", "Chronological milestones")
        case .fishbone: return L10n.t("石川因果分析图", "Ishikawa cause & effect")
        }
    }
}

public extension MindMapMarker {
    var localizedName: String {
        switch self {
        case .priority1: return L10n.t("优先级 1", "Priority 1")
        case .priority2: return L10n.t("优先级 2", "Priority 2")
        case .priority3: return L10n.t("优先级 3", "Priority 3")
        case .priority4: return L10n.t("优先级 4", "Priority 4")
        case .priority5: return L10n.t("优先级 5", "Priority 5")
        case .task0: return L10n.t("0% 待开始", "0% To Do")
        case .task25: return L10n.t("25% 已启动", "25% Started")
        case .task50: return L10n.t("50% 进行中", "50% Halfway")
        case .task75: return L10n.t("75% 接近完成", "75% Almost Done")
        case .task100: return L10n.t("100% 已完成", "100% Done")
        case .star: return L10n.t("星标", "Star")
        case .flag: return L10n.t("旗帜", "Flag")
        case .idea: return L10n.t("灵感", "Idea")
        case .fire: return L10n.t("重点聚焦", "Focus")
        case .heart: return L10n.t("喜爱", "Favorite")
        case .question: return L10n.t("疑问", "Question")
        case .warning: return L10n.t("风险提醒", "Risk")
        case .check: return L10n.t("已确认", "Verified")
        }
    }
}

public extension MindMapNodeShape {
    var localizedName: String {
        switch self {
        case .roundedRect: return L10n.t("圆角", "Rounded")
        case .capsule: return L10n.t("胶囊", "Capsule")
        case .rectangle: return L10n.t("矩形", "Rectangle")
        case .underline: return L10n.t("下划线", "Underline")
        case .diamond: return L10n.t("菱形", "Diamond")
        case .hexagon: return L10n.t("六边形", "Hexagon")
        }
    }
}

/// Interactive drop zone target when dragging topics on the MindMap canvas (inspired by Aexus-Bot `MindMapInteractionController`).
public enum MindMapDropZoneKind: String, Equatable, Hashable, Sendable {
    case child
    case before
    case after
    case merge
}

public struct MindMapDropTarget: Equatable, Sendable {
    public let targetNodeId: UUID
    public let zone: MindMapDropZoneKind

    public init(targetNodeId: UUID, zone: MindMapDropZoneKind) {
        self.targetNodeId = targetNodeId
        self.zone = zone
    }
}

// MARK: - Motion & Micro-Interaction Tokens (`01_PM_UX_DECISION` Section 6)

public enum MindMapStudioMotion {
    public static let microHover: Animation = .easeOut(duration: 0.12)
    public static let snappySpring: Animation = .spring(response: 0.24, dampingFraction: 0.82)
    public static let panelSpring: Animation = .spring(response: 0.30, dampingFraction: 0.86)
}

/// Tactile macOS spring press button style (`0.975` scale on press, zero default gray bezel).
public struct MindMapSpringButtonStyle: ButtonStyle {
    public var pressScale: CGFloat

    public init(pressScale: CGFloat = 0.975) {
        self.pressScale = pressScale
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressScale : 1.0)
            .opacity(configuration.isPressed ? 0.90 : 1.0)
            .animation(MindMapStudioMotion.snappySpring, value: configuration.isPressed)
    }
}

/// Safe pointing-hand cursor modifier that cleanly restores arrow cursor on hover exit & view disappear.
private struct MindMapPointingHandModifier: ViewModifier {
    @State private var isPushed = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside && !isPushed {
                    NSCursor.pointingHand.push()
                    isPushed = true
                } else if !inside && isPushed {
                    NSCursor.pop()
                    isPushed = false
                }
            }
            .onDisappear {
                if isPushed {
                    NSCursor.pop()
                    isPushed = false
                }
            }
    }
}

public extension View {
    func mindMapPointingHand() -> some View {
        modifier(MindMapPointingHandModifier())
    }
}

/// Reusable commercial-grade toolbar/HUD icon button with hover tint, `1.04x` micro-bounce, spring press, pointing-hand cursor, and tooltip.
public struct MindMapToolbarIconButton: View {
    public let systemImage: String
    public let tooltip: String
    public var isHighlighted: Bool = false
    public var isDisabled: Bool = false
    public var accentColor: Color
    public var size: CGSize = CGSize(width: 28, height: 26)
    public var iconSize: CGFloat = 13
    public var cornerRadius: CGFloat = 7
    public let action: () -> Void

    @State private var isHovered: Bool = false

    public init(
        systemImage: String,
        tooltip: String,
        isHighlighted: Bool = false,
        isDisabled: Bool = false,
        accentColor: Color,
        size: CGSize = CGSize(width: 28, height: 26),
        iconSize: CGFloat = 13,
        cornerRadius: CGFloat = 7,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.tooltip = tooltip
        self.isHighlighted = isHighlighted
        self.isDisabled = isDisabled
        self.accentColor = accentColor
        self.size = size
        self.iconSize = iconSize
        self.cornerRadius = cornerRadius
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: isHighlighted ? .semibold : .medium))
                .foregroundStyle(
                    isHighlighted
                        ? accentColor
                        : (isHovered ? MindMapStudioPalette.primaryInk : MindMapStudioPalette.secondaryInk)
                )
                .frame(width: size.width, height: size.height)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            isHighlighted
                                ? accentColor.opacity(0.16)
                                : (isHovered && !isDisabled ? MindMapStudioPalette.hoverSurface : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            isHighlighted ? accentColor.opacity(0.34) : Color.clear,
                            lineWidth: 0.8
                        )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.36 : 1.0)
        .animation(MindMapStudioMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .mindMapPointingHand()
        .help(tooltip)
    }
}

/// Dynamic macOS Sequoia Light Paper & Dark Aqua surfaces and curated XMind color themes.
public enum MindMapStudioPalette {
    public static let sidebarBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.133, alpha: 1.0) // #202022
            : NSColor(srgbRed: 0.976, green: 0.973, blue: 0.961, alpha: 1.0) // #F9F8F5
    })

    public static let railSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1.0) // #18181A
            : NSColor(srgbRed: 0.949, green: 0.945, blue: 0.929, alpha: 1.0) // #F2F1ED
    })

    public static let editorPaperBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.118, green: 0.118, blue: 0.122, alpha: 1.0) // #1E1E1F
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
    })

    public static let toolbarSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.125, green: 0.125, blue: 0.133, alpha: 0.96) // #202022
            : NSColor(srgbRed: 0.976, green: 0.973, blue: 0.961, alpha: 0.96) // #F9F8F5
    })

    public static let elevatedCardSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.173, green: 0.173, blue: 0.180, alpha: 1.0) // #2C2C2E
            : NSColor(srgbRed: 0.949, green: 0.949, blue: 0.961, alpha: 1.0) // #F2F2F5
    })

    public static let activeSegmentSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.235, green: 0.235, blue: 0.248, alpha: 1.0)
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0)
    })

    public static let hoverSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.07)
            : NSColor(white: 0.0, alpha: 0.045)
    })

    public static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1.0, alpha: 0.10)
            : NSColor(white: 0.0, alpha: 0.09)
    })

    public static let primaryInk = Color(nsColor: .labelColor)
    public static let secondaryInk = Color(nsColor: .secondaryLabelColor)
    public static let tertiaryInk = Color(nsColor: .tertiaryLabelColor)

    public static let quickSwatchHexes: [String] = [
        "#E5A900", "#007AFF", "#34C759", "#AF52DE",
        "#FF9500", "#FF2D55", "#00C7BE", "#FF3B30"
    ]
}

/// Curated theme presets bridging `classicPaper` (adaptive AppleNotesTheme) + all 10 XMind palettes.
public struct MindMapThemePreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let branchHexes: [String]
    public let centralFillLightHex: String
    public let centralFillDarkHex: String
    public let canvasLightHex: String
    public let canvasDarkHex: String
    public let forcedDark: Bool?

    public static let allPresets: [MindMapThemePreset] = [
        MindMapThemePreset(
            id: "classicPaper",
            displayName: "Apple Paper",
            branchHexes: ["#E5A900", "#007AFF", "#34C759", "#AF52DE", "#FF9500", "#FF2D55", "#00C7BE", "#5856D6"],
            centralFillLightHex: "#1E293B",
            centralFillDarkHex: "#E5A900",
            canvasLightHex: "#FFFFFF",
            canvasDarkHex: "#1E1E1F",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "rainbow",
            displayName: "XMind Rainbow",
            branchHexes: ["#3B82F6", "#F97316", "#10B981", "#8B5CF6", "#EC4899", "#06B6D4"],
            centralFillLightHex: "#1E293B",
            centralFillDarkHex: "#334155",
            canvasLightHex: "#F9F8F5",
            canvasDarkHex: "#1E1E1F",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "dawnPaper",
            displayName: "Warm Sepia",
            branchHexes: ["#C85A32", "#D49B27", "#3D7A5A", "#4A6FA5", "#8B5A8C", "#2A8C82"],
            centralFillLightHex: "#2C241E",
            centralFillDarkHex: "#D49B27",
            canvasLightHex: "#FAF7F2",
            canvasDarkHex: "#221E1B",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "oceanBreeze",
            displayName: "Ocean Breeze",
            branchHexes: ["#0284C7", "#0EA5E9", "#0D9488", "#2563EB", "#6366F1", "#06B6D4"],
            centralFillLightHex: "#0F4C81",
            centralFillDarkHex: "#0284C7",
            canvasLightHex: "#F4F8FB",
            canvasDarkHex: "#16202A",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "botanicalSage",
            displayName: "Botanical Sage",
            branchHexes: ["#2D6A4F", "#40916C", "#74A57F", "#D4A017", "#3A86A8", "#52B788"],
            centralFillLightHex: "#1B4332",
            centralFillDarkHex: "#40916C",
            canvasLightHex: "#F5F8F6",
            canvasDarkHex: "#18211D",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "sunsetCoral",
            displayName: "Sunset Coral",
            branchHexes: ["#E11D48", "#F97316", "#EC4899", "#D97706", "#9333EA", "#F43F5E"],
            centralFillLightHex: "#9D174D",
            centralFillDarkHex: "#FB7185",
            canvasLightHex: "#FDF7F5",
            canvasDarkHex: "#24191D",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "minimalMono",
            displayName: "Minimal Ink",
            branchHexes: ["#3F3F46", "#52525B", "#27272A", "#4B5563", "#334155", "#64748B"],
            centralFillLightHex: "#18181B",
            centralFillDarkHex: "#E4E4E7",
            canvasLightHex: "#FAFAFA",
            canvasDarkHex: "#18181A",
            forcedDark: nil
        ),
        MindMapThemePreset(
            id: "midnightAurora",
            displayName: "Midnight Aurora",
            branchHexes: ["#38BDF8", "#34D399", "#A78BFA", "#FB7185", "#FBBF24", "#22D3EE"],
            centralFillLightHex: "#4F46E5",
            centralFillDarkHex: "#4F46E5",
            canvasLightHex: "#0F172A",
            canvasDarkHex: "#0D1321",
            forcedDark: true
        )
    ]

    public var localizedDisplayName: String {
        switch id {
        case "classicPaper": return L10n.t("经典纸感", "Apple Paper")
        case "rainbow": return L10n.t("炫彩彩虹", "XMind Rainbow")
        case "dawnPaper": return L10n.t("暖色宣纸", "Warm Sepia")
        case "oceanBreeze": return L10n.t("海风澄蓝", "Ocean Breeze")
        case "botanicalSage": return L10n.t("森系鼠尾草", "Botanical Sage")
        case "sunsetCoral": return L10n.t("落日珊瑚", "Sunset Coral")
        case "minimalMono": return L10n.t("极简墨黑", "Minimal Ink")
        case "midnightAurora": return L10n.t("午夜极光", "Midnight Aurora")
        default: return displayName
        }
    }

    public static func resolve(_ id: String) -> MindMapThemePreset {
        allPresets.first(where: { $0.id == id }) ?? allPresets[0]
    }

    public var mappedXmindTheme: XmindColorTheme {
        XmindColorTheme(rawValue: id) ?? .dawnPaper
    }

    public func isDarkCanvas(systemScheme: ColorScheme) -> Bool {
        if let forcedDark { return forcedDark }
        return systemScheme == .dark
    }

    public func canvasColor(for scheme: ColorScheme) -> Color {
        let dark = isDarkCanvas(systemScheme: scheme)
        return GraphTheme.swiftUIColor(hex: dark ? canvasDarkHex : canvasLightHex)
    }

    public func centralFillHex(for scheme: ColorScheme) -> String {
        let dark = isDarkCanvas(systemScheme: scheme)
        return dark ? centralFillDarkHex : centralFillLightHex
    }
}

// MARK: - 8 Built-in Professional XMind Templates (100% Standalone MindMapDocument)

public enum MindMapBuiltInTemplate: String, CaseIterable, Hashable, Sendable, Identifiable {
    case swotAnalysis
    case quarterlyOKR
    case fiveWOneH
    case productRoadmap
    case systemArchitecture
    case ishikawaFishbone
    case cornellLiterature
    case executiveMeeting

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .swotAnalysis: return L10n.t("SWOT 战略分析", "SWOT Strategic Analysis")
        case .quarterlyOKR: return L10n.t("季度 OKR 与里程碑", "Quarterly OKR & Milestones")
        case .fiveWOneH: return L10n.t("5W1H 问题拆解", "5W1H Problem Breakdown")
        case .productRoadmap: return L10n.t("产品发布时间轴", "Product Launch Timeline")
        case .systemArchitecture: return L10n.t("系统架构组织图", "System Architecture Org")
        case .ishikawaFishbone: return L10n.t("鱼骨图根因分析", "Ishikawa Root Cause")
        case .cornellLiterature: return L10n.t("文献精读括号归纳", "Literature Synthesis Brace")
        case .executiveMeeting: return L10n.t("高层会议与行动项", "Executive Meeting & Actions")
        }
    }

    public var subtitle: String {
        switch self {
        case .swotAnalysis: return L10n.t("思维导图 · 优势、劣势、机会与威胁", "Balanced Mind Map · Strengths, Weaknesses, Opportunities, Threats")
        case .quarterlyOKR: return L10n.t("逻辑图 · 目标、关键结果与甘特排期", "Logic Chart · Objectives, Key Results & Gantt tasks")
        case .fiveWOneH: return L10n.t("思维导图 · Who, What, When, Where, Why & How", "Mind Map · Who, What, When, Where, Why & How")
        case .productRoadmap: return L10n.t("时间轴 · 阶段迭代、发布节点与负责人", "Timeline · Phased sprints, release gates & owners")
        case .systemArchitecture: return L10n.t("组织图 · 客户端、核心引擎、SQLite 与同步", "Org Chart · Client, core engines, SQLite WAL & sync")
        case .ishikawaFishbone: return L10n.t("鱼骨图 · 6M 因果诊断与改进举措", "Fishbone · 6M causal diagnosis & corrective actions")
        case .cornellLiterature: return L10n.t("括号图 · 核心论点、方法、证据与开放问题", "Brace Map · Thesis, methodology, evidence & open questions")
        case .executiveMeeting: return L10n.t("树形图 · 议程、决议、行动项与负责人", "Tree Chart · Agenda, decisions, action items & owners")
        }
    }

    public var icon: String {
        switch self {
        case .swotAnalysis: return "square.grid.2x2"
        case .quarterlyOKR: return "target"
        case .fiveWOneH: return "sparkle.magnifyingglass"
        case .productRoadmap: return "calendar.day.timeline.left"
        case .systemArchitecture: return "cpu"
        case .ishikawaFishbone: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .cornellLiterature: return "book.pages"
        case .executiveMeeting: return "person.3.sequence"
        }
    }

    public var structure: MindMapStructure {
        switch self {
        case .swotAnalysis: return .mindMap
        case .quarterlyOKR: return .logicChart
        case .fiveWOneH: return .mindMap
        case .productRoadmap: return .timeline
        case .systemArchitecture: return .orgChart
        case .ishikawaFishbone: return .fishbone
        case .cornellLiterature: return .braceMap
        case .executiveMeeting: return .treeChart
        }
    }

    public var themeId: String {
        switch self {
        case .swotAnalysis: return "oceanBreeze"
        case .quarterlyOKR: return "classicPaper"
        case .fiveWOneH: return "dawnPaper"
        case .productRoadmap: return "rainbow"
        case .systemArchitecture: return "botanicalSage"
        case .ishikawaFishbone: return "sunsetCoral"
        case .cornellLiterature: return "dawnPaper"
        case .executiveMeeting: return "classicPaper"
        }
    }

    /// Instantiates a complete, rich `MindMapDocument` with zero side effects on `notes`.
    public func instantiateDocument(folderId: UUID? = nil) -> MindMapDocument {
        let now = Date()
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let rootId = UUID()
        var doc = MindMapDocument(
            id: UUID(),
            title: title,
            icon: icon,
            folderId: folderId,
            structureRaw: structure.rawValue,
            themeId: themeId,
            rootNodeId: rootId,
            nodes: [
                MindMapNodeModel(
                    id: rootId,
                    parentId: nil,
                    title: title,
                    noteText: subtitle,
                    stickerRaw: "sparkles",
                    createdAt: now,
                    updatedAt: now
                )
            ],
            createdAt: now,
            updatedAt: now
        )

        switch self {
        case .swotAnalysis:
            let s = doc.addChildTopic(to: rootId, title: "Strengths", colorHex: "#10B981", marker: .star, labels: ["Internal"], preferredSide: .right)
            doc.addChildTopic(to: s.id, title: "120Hz Native SwiftUI + AppKit Engine", marker: .check)
            doc.addChildTopic(to: s.id, title: "Local-First SQLite WAL Privacy", marker: .check)

            let w = doc.addChildTopic(to: rootId, title: "Weaknesses", colorHex: "#F97316", marker: .warning, labels: ["Internal"], preferredSide: .right)
            doc.addChildTopic(to: w.id, title: "Cross-Platform Sync Pending")
            doc.addChildTopic(to: w.id, title: "Plugin Marketplace Ecosystem")

            let o = doc.addChildTopic(to: rootId, title: "Opportunities", colorHex: "#3B82F6", marker: .idea, labels: ["External"], preferredSide: .left)
            let o1 = doc.addChildTopic(to: o.id, title: "Integrated Notes + Pages + Pad + Map Hub", marker: .priority1)
            doc.addChildTopic(to: o.id, title: "On-Device AI Synthesis Workflows")

            let t = doc.addChildTopic(to: rootId, title: "Threats", colorHex: "#EF4444", marker: .flag, labels: ["External"], preferredSide: .left)
            let t1 = doc.addChildTopic(to: t.id, title: "Feature Bloat if UX Loses Calmness")
            doc.addChildTopic(to: t.id, title: "Format Lock-in Risks")

            doc.annotations.boundaries.append(MindMapBoundary(rootNodeId: o.id, title: "Growth Lever", colorHex: "#3B82F6"))
            doc.annotations.relationships.append(MindMapRelationship(sourceNodeId: o1.id, targetNodeId: t1.id, label: "Balance via AppleNotesTheme", colorHex: "#E5A900"))

        case .quarterlyOKR:
            doc.annotations.showMiniMap = false
            let o1 = doc.addChildTopic(to: rootId, title: L10n.t("O1：打造无缝知识融合体验", "O1: Deliver Seamless Knowledge Convergence"), colorHex: "#E5A900", marker: .priority1)
            var kr1 = doc.addChildTopic(to: o1.id, title: L10n.t("KR1：富文本笔记与离线检索体验", "KR1: Rich Notes & Instant FTS5 Search"), marker: .task75, labels: [L10n.t("笔记", "Notes")])
            var kr2 = doc.addChildTopic(to: o1.id, title: L10n.t("KR2：多栏块页面与结构化数据库", "KR2: Multi-Column Block Pages & Database V2"), marker: .task50, labels: [L10n.t("页面", "Pages")])
            var kr3 = doc.addChildTopic(to: o1.id, title: L10n.t("KR3：画板节点流图与笔记拓扑映射", "KR3: Pad Node Flow & Map Note Topology"), marker: .task100, labels: [L10n.t("画板", "Pad")])

            let o2 = doc.addChildTopic(to: rootId, title: L10n.t("O2：零回退质量与开放互操作", "O2: Zero-Regression Quality & Interop"), colorHex: "#007AFF", marker: .priority2)
            var kr4 = doc.addChildTopic(to: o2.id, title: L10n.t("KR1：100% 无损本地 SQLite 存储", "KR1: 100% Lossless Local SQLite Storage"), marker: .task100, labels: ["SQLite"])
            var kr5 = doc.addChildTopic(to: o2.id, title: L10n.t("KR2：完整 .xmind / .drawio / Markdown 互通", "KR2: Full .xmind / .drawio / Markdown Round-Trip"), marker: .task75, labels: [L10n.t("互通", "Interop")])

            if let idx = doc.indexOfNode(id: kr1.id) {
                kr1.taskInfo = MindMapNodeTaskInfo(startDate: today, endDate: cal.date(byAdding: .day, value: 5, to: today), progress: 75, assignee: L10n.t("笔记团队", "Notes Team"))
                doc.nodes[idx] = kr1
            }
            if let idx = doc.indexOfNode(id: kr2.id) {
                kr2.taskInfo = MindMapNodeTaskInfo(startDate: cal.date(byAdding: .day, value: 2, to: today) ?? today, endDate: cal.date(byAdding: .day, value: 8, to: today), progress: 50, assignee: L10n.t("页面团队", "Pages Team"))
                doc.nodes[idx] = kr2
            }
            if let idx = doc.indexOfNode(id: kr3.id) {
                kr3.taskInfo = MindMapNodeTaskInfo(startDate: today, endDate: cal.date(byAdding: .day, value: 4, to: today), progress: 100, assignee: L10n.t("画板团队", "Pad Team"), isMilestone: true)
                doc.nodes[idx] = kr3
            }
            if let idx = doc.indexOfNode(id: kr4.id) {
                kr4.taskInfo = MindMapNodeTaskInfo(startDate: today, endDate: cal.date(byAdding: .day, value: 3, to: today), progress: 100, assignee: L10n.t("核心架构", "Core QA"))
                doc.nodes[idx] = kr4
            }
            if let idx = doc.indexOfNode(id: kr5.id) {
                kr5.taskInfo = MindMapNodeTaskInfo(startDate: cal.date(byAdding: .day, value: 3, to: today) ?? today, endDate: cal.date(byAdding: .day, value: 7, to: today), progress: 75, assignee: L10n.t("画板团队", "Pad Team"))
                doc.nodes[idx] = kr5
            }
            doc.annotations.summaries.append(MindMapSummary(parentNodeId: o1.id, title: L10n.t("核心产品支柱", "Core Product Pillar"), colorHex: "#E5A900"))

        case .fiveWOneH:
            let branches: [(String, String, MindMapBranchSide, [String])] = [
                ("Why (Purpose)", "#EF4444", .right, ["Eliminate app-switching friction", "Keep writing, diagramming & mapping in one vault"]),
                ("What (Scope)", "#F97316", .right, ["Rich Notes & FTS5 Search", "Block Pages & Databases", "Pad (Node Flow) & Map (Note Topology)"]),
                ("Who (Users)", "#10B981", .right, ["Researchers & Students", "Engineers & Architects", "Product Strategists"]),
                ("When (Cadence)", "#3B82F6", .left, ["Daily capture & quick notes", "Weekly synthesis & planning"]),
                ("Where (Surface)", "#8B5CF6", .left, ["macOS 14+ Native Desktop", "Offline SQLite WAL Storage"]),
                ("How (Execution)", "#06B6D4", .left, ["Zero external dependencies", "EntityCrossLink bidirectional graph"])
            ]
            for (name, hex, side, kids) in branches {
                let b = doc.addChildTopic(to: rootId, title: name, colorHex: hex, preferredSide: side)
                for k in kids {
                    doc.addChildTopic(to: b.id, title: k)
                }
            }

        case .productRoadmap:
            let phases: [(String, Int, Int, Int, [String])] = [
                ("Phase 1 · Architecture", 0, 3, 100, ["Schema v7 & CrossLink Engine", "Streamlined Activity Rail (Notes · Pad · Map)"]),
                ("Phase 2 · Core Engines", 3, 8, 75, ["Rich Notes & Block Databases", "Pad Node Flow & Map Topology"]),
                ("Phase 3 · Deep Polish", 8, 12, 25, ["120Hz Canvas & Spring Motion", "Full .xmind / .drawio / MD Export"]),
                ("Phase 4 · Release Gate", 12, 14, 0, ["Stress Benchmarks & Zero Regression", "Signed macOS App Delivery"])
            ]
            for (pTitle, startOff, endOff, prog, items) in phases {
                var p = doc.addChildTopic(to: rootId, title: pTitle, marker: prog == 100 ? .task100 : (prog >= 75 ? .task75 : (prog >= 25 ? .task25 : .task0)))
                if let idx = doc.indexOfNode(id: p.id) {
                    p.taskInfo = MindMapNodeTaskInfo(
                        startDate: cal.date(byAdding: .day, value: startOff, to: today) ?? today,
                        endDate: cal.date(byAdding: .day, value: endOff, to: today),
                        progress: prog,
                        isMilestone: startOff == 12
                    )
                    doc.nodes[idx] = p
                }
                for item in items {
                    doc.addChildTopic(to: p.id, title: item)
                }
            }

        case .systemArchitecture:
            let app = doc.addChildTopic(to: rootId, title: "AexusNotesApp Shell", colorHex: "#0284C7", labels: ["UI Shell"])
            doc.addChildTopic(to: app.id, title: "ActivityRailView (Notes · Pad · Map)")
            doc.addChildTopic(to: app.id, title: "Top OmniSearch & QuickSwitcher")

            let engines = doc.addChildTopic(to: rootId, title: "Domain Studio Engines", colorHex: "#2D6A4F", labels: ["Modules"])
            doc.addChildTopic(to: engines.id, title: "AexusEditor (Rich Text + Math + LaTeX)")
            doc.addChildTopic(to: engines.id, title: "AexusWorkspace (Blocks + DB V2)")
            doc.addChildTopic(to: engines.id, title: "Pad (Node Flow) & Map (Note Topology)")

            let core = doc.addChildTopic(to: rootId, title: "AexusCore Persistence", colorHex: "#7C3AED", labels: ["SQLite v7"])
            doc.addChildTopic(to: core.id, title: "WAL + FTS5 Serial Queue")
            doc.addChildTopic(to: core.id, title: "EntityCrossLink Bidirectional Bus")

        case .ishikawaFishbone:
            let causes: [(String, [String])] = [
                ("Methods", ["Manual copy-paste across apps", "Unstructured literature highlights"]),
                ("Tools", ["Heavy Electron RAM overhead", "Disconnected mind-map files"]),
                ("Data Silos", ["Orphaned PDF annotations", "Tasks split from meeting notes"]),
                ("Environment", ["Context switching latency", "Inconsistent dark/light contrast"])
            ]
            for (cat, leaves) in causes {
                let b = doc.addChildTopic(to: rootId, title: cat, marker: .warning)
                for leaf in leaves {
                    doc.addChildTopic(to: b.id, title: leaf)
                }
            }

        case .cornellLiterature:
            let thesis = doc.addChildTopic(to: rootId, title: "Core Thesis & Problem", colorHex: "#C85A32", marker: .star)
            doc.addChildTopic(to: thesis.id, title: "Spatial organization boosts recall by linking visual anchors to source pages")

            let method = doc.addChildTopic(to: rootId, title: "Methodology & Architecture", colorHex: "#3D7A5A", marker: .idea)
            doc.addChildTopic(to: method.id, title: "Structured bidirectional wiki links & backlinks")
            doc.addChildTopic(to: method.id, title: "Local-first SQLite WAL + FTS5 full-text indexing")

            let synthesis = doc.addChildTopic(to: rootId, title: "Critical Synthesis & Next Steps", colorHex: "#4A6FA5", marker: .question)
            doc.addChildTopic(to: synthesis.id, title: "Verify retention gains across multi-paper review decks")
            doc.annotations.summaries.append(MindMapSummary(parentNodeId: method.id, title: "Key Technical Contribution", colorHex: "#3D7A5A"))

        case .executiveMeeting:
            let agenda = doc.addChildTopic(to: rootId, title: "1. Agenda & Context", marker: .flag)
            doc.addChildTopic(to: agenda.id, title: "Review Q4 architecture convergence milestones")
            let decisions = doc.addChildTopic(to: rootId, title: "2. Key Decisions", marker: .check)
            doc.addChildTopic(to: decisions.id, title: "Focus workspace around Notes, Pad (Node Flow) & Map (Topology)")
            let actions = doc.addChildTopic(to: rootId, title: "3. Action Items", marker: .priority1)
            doc.addChildTopic(to: actions.id, title: "Ship Notes, Pad Node Flow, Map Topology & Block Pages", marker: .task75)
            doc.addChildTopic(to: actions.id, title: "Complete 120Hz spring animation polish", marker: .task50)
        }

        doc.normalizeTreeInvariants()
        return doc
    }
}
