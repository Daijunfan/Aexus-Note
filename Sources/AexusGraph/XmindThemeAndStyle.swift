import Foundation
import CoreGraphics
import SwiftUI
import AexusCore

// MARK: - Xmind Canvas View Mode, Visual Styles, Shapes, Markers & Annotations

/// Primary top-level view mode matching Xmind Pro's Map / Outliner / Gantt workflow.
public enum XmindCanvasViewMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case map
    case outline
    case gantt

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .map: return "Map"
        case .outline: return "Outliner"
        case .gantt: return "Gantt"
        }
    }

    public var systemImage: String {
        switch self {
        case .map: return "point.3.connected.trianglepath.dotted"
        case .outline: return "list.bullet.indent"
        case .gantt: return "chart.bar.xaxis"
        }
    }
}

/// Global typography family for Xmind Pro theme customization.
public enum XmindFontFamily: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case system
    case rounded
    case serif
    case monospaced

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "Sans"
        case .rounded: return "Rounded"
        case .serif: return "Editorial"
        case .monospaced: return "Mono"
        }
    }

    public var swiftUIDesign: Font.Design {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}

/// Xmind Pro automatic hierarchical topic numbering format.
public enum XmindNumberingStyle: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case none
    case decimal
    case roman
    case legal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "Off"
        case .decimal: return "1.1.2"
        case .roman: return "I.A.1"
        case .legal: return "1.a.i"
        }
    }
}

/// Global branch line stroke weight preset.
public enum XmindBranchWeight: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case thin
    case regular
    case bold

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .thin: return "Fine"
        case .regular: return "Medium"
        case .bold: return "Bold"
        }
    }

    public var scaleFactor: CGFloat {
        switch self {
        case .thin: return 0.76
        case .regular: return 1.0
        case .bold: return 1.38
        }
    }
}

/// Visual rendering density for canvas nodes: sleek Xmind topic capsules vs full note preview cards.
public enum XmindNodeVisualStyle: String, CaseIterable, Hashable, Sendable, Identifiable {
    case topic
    case card

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .topic: return "Xmind Topic"
        case .card: return "Note Card"
        }
    }

    public var systemImage: String {
        switch self {
        case .topic: return "capsule.portrait"
        case .card: return "rectangle.text.magnifyingglass"
        }
    }
}

/// Per-topic custom Xmind silhouette shape.
public enum XmindTopicShape: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case roundedRect
    case capsule
    case rectangle
    case underline
    case diamond
    case hexagon

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .roundedRect: return "Rounded"
        case .capsule: return "Capsule"
        case .rectangle: return "Box"
        case .underline: return "Underline"
        case .diamond: return "Diamond"
        case .hexagon: return "Hexagon"
        }
    }

    public var systemImage: String {
        switch self {
        case .roundedRect: return "rectangle.roundedtop"
        case .capsule: return "capsule"
        case .rectangle: return "rectangle"
        case .underline: return "underline"
        case .diamond: return "diamond"
        case .hexagon: return "hexagon"
        }
    }
}

/// Branch color assignment strategy across the mind map.
public enum XmindBranchColorMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case rainbow
    case folder
    case monochrome

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rainbow: return "Rainbow Branches"
        case .folder: return "Folder Colors"
        case .monochrome: return "Minimal Mono"
        }
    }
}

/// Connector curve rendering override.
public enum XmindLineStyle: String, CaseIterable, Hashable, Sendable, Identifiable {
    case automatic
    case tapered
    case curved
    case orthogonal
    case straight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: return "Auto"
        case .tapered: return "Tapered"
        case .curved: return "Curved"
        case .orthogonal: return "Elbow"
        case .straight: return "Straight"
        }
    }
}

/// Category grouping for Xmind Pro topic markers in the Format Inspector.
public enum XmindMarkerCategory: String, CaseIterable, Hashable, Sendable, Identifiable {
    case priority
    case progress
    case symbol

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .priority: return "Priority"
        case .progress: return "Task Progress"
        case .symbol: return "Symbols"
        }
    }
}

/// Full Xmind Pro topic markers (Priority 1–5, Task Progress 0%–100%, and Symbols).
public enum XmindTopicMarker: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    // Priority
    case priority1
    case priority2
    case priority3
    case priority4
    case priority5
    // Task progress
    case task0
    case task25
    case task50
    case task75
    case task100
    // Symbols & flags
    case star
    case flag
    case idea
    case fire
    case heart
    case question
    case warning
    case check

    public var id: String { rawValue }

    public var category: XmindMarkerCategory {
        switch self {
        case .priority1, .priority2, .priority3, .priority4, .priority5:
            return .priority
        case .task0, .task25, .task50, .task75, .task100:
            return .progress
        case .star, .flag, .idea, .fire, .heart, .question, .warning, .check:
            return .symbol
        }
    }

    public static func markers(in category: XmindMarkerCategory) -> [XmindTopicMarker] {
        allCases.filter { $0.category == category }
    }

    public var displayName: String {
        switch self {
        case .priority1: return "Priority 1"
        case .priority2: return "Priority 2"
        case .priority3: return "Priority 3"
        case .priority4: return "Priority 4"
        case .priority5: return "Priority 5"
        case .task0: return "Not Started (0%)"
        case .task25: return "25% Complete"
        case .task50: return "50% Complete"
        case .task75: return "75% Complete"
        case .task100: return "Completed (100%)"
        case .star: return "Star"
        case .flag: return "Flag"
        case .idea: return "Idea"
        case .fire: return "Urgent"
        case .heart: return "Favorite"
        case .question: return "Question"
        case .warning: return "Warning"
        case .check: return "Done"
        }
    }

    public var shortBadgeText: String {
        switch self {
        case .priority1: return "P1"
        case .priority2: return "P2"
        case .priority3: return "P3"
        case .priority4: return "P4"
        case .priority5: return "P5"
        case .task0: return "0%"
        case .task25: return "25%"
        case .task50: return "50%"
        case .task75: return "75%"
        case .task100: return "100%"
        case .star: return "★"
        case .flag: return "⚑"
        case .idea: return "!"
        case .fire: return "🔥"
        case .heart: return "♥"
        case .question: return "?"
        case .warning: return "⚠"
        case .check: return "✓"
        }
    }

    public var systemImage: String {
        switch self {
        case .priority1: return "1.circle.fill"
        case .priority2: return "2.circle.fill"
        case .priority3: return "3.circle.fill"
        case .priority4: return "4.circle.fill"
        case .priority5: return "5.circle.fill"
        case .task0: return "circle.dotted"
        case .task25: return "chart.pie"
        case .task50: return "circle.lefthalf.filled"
        case .task75: return "circle.inset.filled"
        case .task100: return "checkmark.circle.fill"
        case .star: return "star.fill"
        case .flag: return "flag.fill"
        case .idea: return "lightbulb.fill"
        case .fire: return "flame.fill"
        case .heart: return "heart.fill"
        case .question: return "questionmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .check: return "checkmark.seal.fill"
        }
    }

    public var colorHex: String {
        switch self {
        case .priority1: return "#EF4444"
        case .priority2: return "#F97316"
        case .priority3: return "#3B82F6"
        case .priority4: return "#10B981"
        case .priority5: return "#64748B"
        case .task0: return "#94A3B8"
        case .task25: return "#F59E0B"
        case .task50: return "#3B82F6"
        case .task75: return "#8B5CF6"
        case .task100: return "#10B981"
        case .star: return "#F59E0B"
        case .flag: return "#EF4444"
        case .idea: return "#EAB308"
        case .fire: return "#F97316"
        case .heart: return "#EC4899"
        case .question: return "#6366F1"
        case .warning: return "#F59E0B"
        case .check: return "#10B981"
        }
    }
}

// MARK: - Xmind Pro Structural Annotations (Boundaries, Summaries & Relationships)

/// Xmind Boundary (外框): visually encloses a topic and all of its visible descendants inside a labeled rounded container.
public struct XmindBoundary: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public let rootNodeId: UUID
    public var title: String
    public var colorHex: String
    public var isDashed: Bool
    public var sheetId: UUID?

    public init(
        id: UUID = UUID(),
        rootNodeId: UUID,
        title: String = "Boundary",
        colorHex: String = "#3B82F6",
        isDashed: Bool = true,
        sheetId: UUID? = nil
    ) {
        self.id = id
        self.rootNodeId = rootNodeId
        self.title = title
        self.colorHex = colorHex
        self.isDashed = isDashed
        self.sheetId = sheetId
    }
}

/// Xmind Summary (概要): draws a signature curly brace `{` / `}` spanning a parent topic's visible children with a summary label pill.
public struct XmindSummary: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public let parentNodeId: UUID
    public var title: String
    public var colorHex: String
    public var sheetId: UUID?

    public init(
        id: UUID = UUID(),
        parentNodeId: UUID,
        title: String = "Summary",
        colorHex: String = "#8B5CF6",
        sheetId: UUID? = nil
    ) {
        self.id = id
        self.parentNodeId = parentNodeId
        self.title = title
        self.colorHex = colorHex
        self.sheetId = sheetId
    }
}

/// Xmind Relationship (自由关联线): a labeled curved dashed callout arrow connecting ANY two topics across branches.
public struct XmindRelationship: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public let sourceNodeId: UUID
    public let targetNodeId: UUID
    public var label: String
    public var colorHex: String
    public var bendOffsetX: Double
    public var bendOffsetY: Double
    public var sheetId: UUID?

    public init(
        id: UUID = UUID(),
        sourceNodeId: UUID,
        targetNodeId: UUID,
        label: String = "Related",
        colorHex: String = "#F97316",
        bendOffsetX: Double = 0,
        bendOffsetY: Double = -64,
        sheetId: UUID? = nil
    ) {
        self.id = id
        self.sourceNodeId = sourceNodeId
        self.targetNodeId = targetNodeId
        self.label = label
        self.colorHex = colorHex
        self.bendOffsetX = bendOffsetX
        self.bendOffsetY = bendOffsetY
        self.sheetId = sheetId
    }

    public var bendOffset: CGSize {
        get { CGSize(width: bendOffsetX, height: bendOffsetY) }
        set {
            bendOffsetX = Double(newValue.width)
            bendOffsetY = Double(newValue.height)
        }
    }
}

/// Xmind Pro Callout (标注气泡): pointed speech-bubble note attached directly to any topic.
public struct XmindCallout: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public let nodeId: UUID
    public var text: String
    public var colorHex: String
    public var sheetId: UUID?

    public init(
        id: UUID = UUID(),
        nodeId: UUID,
        text: String = "Key insight",
        colorHex: String = "#F59E0B",
        sheetId: UUID? = nil
    ) {
        self.id = id
        self.nodeId = nodeId
        self.text = text
        self.colorHex = colorHex
        self.sheetId = sheetId
    }
}

/// Xmind Pro Task & Gantt metadata synced bi-directionally with progress markers & interactive Gantt view.
public struct XmindTaskInfo: Equatable, Hashable, Codable, Sendable {
    public var startDate: Date
    public var endDate: Date
    /// Completion percentage from 0 to 100.
    public var progress: Int
    public var assignee: String
    public var isMilestone: Bool

    public init(
        startDate: Date = Calendar.current.startOfDay(for: Date()),
        endDate: Date? = nil,
        progress: Int = 0,
        assignee: String = "",
        isMilestone: Bool = false
    ) {
        let safeStart = Calendar.current.startOfDay(for: startDate)
        let defaultEnd = Calendar.current.date(byAdding: .day, value: isMilestone ? 0 : 4, to: safeStart) ?? safeStart
        self.startDate = safeStart
        self.endDate = max(safeStart, Calendar.current.startOfDay(for: endDate ?? defaultEnd))
        self.progress = max(0, min(100, progress))
        self.assignee = assignee
        self.isMilestone = isMilestone
    }

    public var durationDays: Int {
        if isMilestone { return 1 }
        let days = Calendar.current.dateComponents([.day], from: startDate, to: endDate).day ?? 0
        return max(1, days + 1)
    }

    public var isOverdue: Bool {
        progress < 100 && endDate < Calendar.current.startOfDay(for: Date())
    }

    public var matchingProgressMarker: XmindTopicMarker {
        if progress >= 100 { return .task100 }
        if progress >= 75 { return .task75 }
        if progress >= 50 { return .task50 }
        if progress >= 25 { return .task25 }
        return .task0
    }
}

/// Copied Xmind Pro topic style payload for `⌥⌘C` / `⌥⌘V` Format Painter.
public struct XmindTopicStyleClipboard: Equatable, Sendable {
    public let shape: XmindTopicShape?
    public let customColorHex: String?
    public let marker: XmindTopicMarker?
    public let sticker: XmindSticker?
    public let labels: [String]
}

/// 24 Curated Xmind SVIP Illustrated Dual-Tone Vector Stickers (Zero External Image Assets!).
public enum XmindSticker: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case rocket, target, trophy, brain, chart, calendar
    case palette, shield, sparkles, lightbulb, crown, compass
    case gear, bug, code, book, team, money
    case clock, checkSeal, lock, globe, megaphone, flag

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rocket: return "Launch"
        case .target: return "Goal"
        case .trophy: return "Win"
        case .brain: return "AI / Think"
        case .chart: return "Growth"
        case .calendar: return "Schedule"
        case .palette: return "Design"
        case .shield: return "Security"
        case .sparkles: return "Magic"
        case .lightbulb: return "Idea"
        case .crown: return "SVIP"
        case .compass: return "Strategy"
        case .gear: return "Engine"
        case .bug: return "Bug"
        case .code: return "Code"
        case .book: return "Knowledge"
        case .team: return "Team"
        case .money: return "Revenue"
        case .clock: return "Deadline"
        case .checkSeal: return "Approved"
        case .lock: return "Private"
        case .globe: return "Global"
        case .megaphone: return "Marketing"
        case .flag: return "Milestone"
        }
    }

    public var systemImage: String {
        switch self {
        case .rocket: return "flame.fill"
        case .target: return "scope"
        case .trophy: return "trophy.fill"
        case .brain: return "brain.head.profile"
        case .chart: return "chart.line.uptrend.xyaxis"
        case .calendar: return "calendar.badge.clock"
        case .palette: return "paintpalette.fill"
        case .shield: return "checkmark.shield.fill"
        case .sparkles: return "sparkles"
        case .lightbulb: return "lightbulb.max.fill"
        case .crown: return "crown.fill"
        case .compass: return "safari.fill"
        case .gear: return "gearshape.2.fill"
        case .bug: return "ant.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .book: return "book.closed.fill"
        case .team: return "person.3.fill"
        case .money: return "dollarsign.circle.fill"
        case .clock: return "alarm.fill"
        case .checkSeal: return "checkmark.seal.fill"
        case .lock: return "lock.shield.fill"
        case .globe: return "globe.asia.australia.fill"
        case .megaphone: return "megaphone.fill"
        case .flag: return "flag.checkered"
        }
    }

    public var badgeGlyph: String {
        switch self {
        case .rocket: return "🚀"
        case .target: return "🎯"
        case .trophy: return "🏆"
        case .brain: return "🧠"
        case .chart: return "📈"
        case .calendar: return "📅"
        case .palette: return "🎨"
        case .shield: return "🛡️"
        case .sparkles: return "✨"
        case .lightbulb: return "💡"
        case .crown: return "👑"
        case .compass: return "🧭"
        case .gear: return "⚙️"
        case .bug: return "🐞"
        case .code: return "💻"
        case .book: return "📚"
        case .team: return "👥"
        case .money: return "💰"
        case .clock: return "⏰"
        case .checkSeal: return "✅"
        case .lock: return "🔒"
        case .globe: return "🌍"
        case .megaphone: return "📣"
        case .flag: return "🏁"
        }
    }

    public var primaryHex: String {
        switch self {
        case .rocket: return "#F97316"
        case .target: return "#EF4444"
        case .trophy: return "#EAB308"
        case .brain: return "#8B5CF6"
        case .chart: return "#10B981"
        case .calendar: return "#3B82F6"
        case .palette: return "#EC4899"
        case .shield: return "#0EA5E9"
        case .sparkles: return "#A855F7"
        case .lightbulb: return "#F59E0B"
        case .crown: return "#D97706"
        case .compass: return "#06B6D4"
        case .gear: return "#64748B"
        case .bug: return "#DC2626"
        case .code: return "#2563EB"
        case .book: return "#0D9488"
        case .team: return "#6366F1"
        case .money: return "#16A34A"
        case .clock: return "#F43F5E"
        case .checkSeal: return "#059669"
        case .lock: return "#475569"
        case .globe: return "#0284C7"
        case .megaphone: return "#EA580C"
        case .flag: return "#7C3AED"
        }
    }

    public var secondaryHex: String {
        switch self {
        case .rocket: return "#EF4444"
        case .target: return "#F97316"
        case .trophy: return "#F59E0B"
        case .brain: return "#EC4899"
        case .chart: return "#06B6D4"
        case .calendar: return "#6366F1"
        case .palette: return "#F43F5E"
        case .shield: return "#2563EB"
        case .sparkles: return "#6366F1"
        case .lightbulb: return "#F97316"
        case .crown: return "#F59E0B"
        case .compass: return "#3B82F6"
        case .gear: return "#334155"
        case .bug: return "#991B1B"
        case .code: return "#4F46E5"
        case .book: return "#10B981"
        case .team: return "#8B5CF6"
        case .money: return "#10B981"
        case .clock: return "#FB7185"
        case .checkSeal: return "#10B981"
        case .lock: return "#1E293B"
        case .globe: return "#0EA5E9"
        case .megaphone: return "#F59E0B"
        case .flag: return "#A855F7"
        }
    }
}

/// Directed connection scoped strictly to a single Map (`sourceId -> targetId`), ensuring maps never cross-contaminate.
public struct XmindMapEdge: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var sourceId: UUID
    public var targetId: UUID

    public var id: String { "\(sourceId.uuidString)->\(targetId.uuidString)" }

    public init(sourceId: UUID, targetId: UUID) {
        self.sourceId = sourceId
        self.targetId = targetId
    }
}

/// Serializable 2D world coordinate saved per-node inside each individual Map.
public struct XmindStoredPoint: Equatable, Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.x = Double(point.x)
        self.y = Double(point.y)
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

/// Curated SF Symbols for categorizing independent Maps in the left sidebar.
public enum XmindMapIconPalette {
    public static let icons: [(name: String, symbol: String)] = [
        ("Mind Map", "rectangle.3.group"),
        ("Network", "point.3.connected.trianglepath.dotted"),
        ("Ideas", "lightbulb.fill"),
        ("Goal", "target"),
        ("Architecture", "cpu.fill"),
        ("Study", "book.closed.fill"),
        ("Project", "briefcase.fill"),
        ("Roadmap", "map.fill"),
        ("Workflow", "arrow.triangle.branch"),
        ("Spark", "sparkles")
    ]
}

/// Independent Xmind Map Workspace (strictly isolated node membership, connections, positions, structure, theme & icon).
public struct XmindCanvasSheet: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public var title: String
    public var accentHex: String
    public var icon: String
    public var flowDirectionRaw: String
    public var themeRaw: String
    public var folderFilterId: UUID?
    public var drillDownRootId: UUID?
    public var handDrawnStyle: Bool
    /// Explicit ordered Note IDs placed on THIS Map ONLY (brand-new maps start empty `[]`).
    public var nodeIds: [UUID]
    /// Directed edges scoped strictly to THIS Map ONLY.
    public var edges: [XmindMapEdge]
    /// Saved manual card coordinates scoped strictly to THIS Map ONLY.
    public var nodePositions: [UUID: XmindStoredPoint]
    /// Collapsed branch root IDs scoped strictly to THIS Map ONLY.
    public var collapsedNodeIds: [UUID]
    /// One-time migration flag ONLY for legacy pre-isolation `"Main Map"` data; always `false` for newly created maps.
    public var needsLegacyBootstrap: Bool

    public init(
        id: UUID = UUID(),
        title: String = "Map 1",
        accentHex: String = "#3B82F6",
        icon: String = "rectangle.3.group",
        flowDirectionRaw: String = DiagramFlowDirection.mindMap.rawValue,
        themeRaw: String = XmindColorTheme.rainbow.rawValue,
        folderFilterId: UUID? = nil,
        drillDownRootId: UUID? = nil,
        handDrawnStyle: Bool = false,
        nodeIds: [UUID] = [],
        edges: [XmindMapEdge] = [],
        nodePositions: [UUID: XmindStoredPoint] = [:],
        collapsedNodeIds: [UUID] = [],
        needsLegacyBootstrap: Bool = false
    ) {
        self.id = id
        self.title = title
        self.accentHex = accentHex
        self.icon = icon
        self.flowDirectionRaw = flowDirectionRaw
        self.themeRaw = themeRaw
        self.folderFilterId = folderFilterId
        self.drillDownRootId = drillDownRootId
        self.handDrawnStyle = handDrawnStyle
        self.nodeIds = nodeIds
        self.edges = edges
        self.nodePositions = nodePositions
        self.collapsedNodeIds = collapsedNodeIds
        self.needsLegacyBootstrap = needsLegacyBootstrap
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, accentHex, icon, flowDirectionRaw, themeRaw
        case folderFilterId, drillDownRootId, handDrawnStyle
        case nodeIds, edges, nodePositions, collapsedNodeIds, needsLegacyBootstrap
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Main Map"
        self.accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#3B82F6"
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "rectangle.3.group"
        self.flowDirectionRaw = try c.decodeIfPresent(String.self, forKey: .flowDirectionRaw) ?? DiagramFlowDirection.mindMap.rawValue
        self.themeRaw = try c.decodeIfPresent(String.self, forKey: .themeRaw) ?? XmindColorTheme.rainbow.rawValue
        self.folderFilterId = try c.decodeIfPresent(UUID.self, forKey: .folderFilterId)
        self.drillDownRootId = try c.decodeIfPresent(UUID.self, forKey: .drillDownRootId)
        self.handDrawnStyle = try c.decodeIfPresent(Bool.self, forKey: .handDrawnStyle) ?? false
        let decodedNodeIds = try c.decodeIfPresent([UUID].self, forKey: .nodeIds)
        self.nodeIds = decodedNodeIds ?? []
        self.edges = try c.decodeIfPresent([XmindMapEdge].self, forKey: .edges) ?? []
        self.nodePositions = try c.decodeIfPresent([UUID: XmindStoredPoint].self, forKey: .nodePositions) ?? [:]
        self.collapsedNodeIds = try c.decodeIfPresent([UUID].self, forKey: .collapsedNodeIds) ?? []
        // If decoding legacy persisted JSON that predates per-map nodeIds, mark for one-time bootstrap.
        self.needsLegacyBootstrap = try c.decodeIfPresent(Bool.self, forKey: .needsLegacyBootstrap) ?? (decodedNodeIds == nil)
    }
}

/// Saved point-in-time Mind Map Style & Structure Snapshot for Xmind SVIP Version Time-Machine!
public struct XmindSavedMapSnapshot: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public let createdAt: Date
    public let structureRaw: String
    public let themeRaw: String
    public let topicCount: Int
    public let annotationCount: Int
    public let styleSnapshot: XmindNodeStyleStore.Snapshot

    public init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        structureRaw: String,
        themeRaw: String,
        topicCount: Int,
        annotationCount: Int,
        styleSnapshot: XmindNodeStyleStore.Snapshot
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.structureRaw = structureRaw
        self.themeRaw = themeRaw
        self.topicCount = topicCount
        self.annotationCount = annotationCount
        self.styleSnapshot = styleSnapshot
    }
}

/// Quick smart-filter criterion for Xmind Pro Filter & Spotlight Bar.
public enum XmindSmartFilter: Equatable, Hashable, Sendable {
    case none
    case priority(XmindTopicMarker)
    case incompleteTasks
    case completedTasks
    case overdueTasks
    case label(String)
    case hasAnnotations

    public var displayLabel: String {
        switch self {
        case .none: return "All"
        case .priority(let m): return m.shortBadgeText
        case .incompleteTasks: return "Active Tasks"
        case .completedTasks: return "Done Tasks"
        case .overdueTasks: return "Overdue"
        case .label(let tag): return "#\(tag)"
        case .hasAnnotations: return "Annotated"
        }
    }
}

// MARK: - Curated Xmind Pro Color Themes (10 Editorial & Dark Studio Palettes)

/// Curated Xmind-grade color themes covering luminous editorial paper palettes, hand-drawn sketch notebooks, and rich dark studio palettes.
public enum XmindColorTheme: String, CaseIterable, Hashable, Sendable, Identifiable {
    case rainbow
    case dawnPaper
    case oceanBreeze
    case botanicalSage
    case sunsetCoral
    case minimalMono
    case paperSketch
    case midnightAurora
    case obsidianStudio
    case executiveSlate

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rainbow: return "Xmind Rainbow"
        case .dawnPaper: return "Dawn Paper"
        case .oceanBreeze: return "Ocean Breeze"
        case .botanicalSage: return "Botanical Sage"
        case .sunsetCoral: return "Sunset Coral"
        case .minimalMono: return "Minimal Ink"
        case .paperSketch: return "Atelier Sketch"
        case .midnightAurora: return "Midnight Aurora"
        case .obsidianStudio: return "Obsidian Gold"
        case .executiveSlate: return "Executive Navy"
        }
    }

    public var isDark: Bool {
        switch self {
        case .midnightAurora, .obsidianStudio, .executiveSlate: return true
        default: return false
        }
    }

    public var canvasBackgroundHex: String {
        switch self {
        case .rainbow: return "#F8FAFC"
        case .dawnPaper: return "#FAF7F2"
        case .oceanBreeze: return "#F3F8FC"
        case .botanicalSage: return "#F4F8F5"
        case .sunsetCoral: return "#FDF7F5"
        case .minimalMono: return "#FAFAFA"
        case .paperSketch: return "#FBF8F1"
        case .midnightAurora: return "#0D1321"
        case .obsidianStudio: return "#14161A"
        case .executiveSlate: return "#0B1622"
        }
    }

    public var toolbarBackgroundHex: String {
        switch self {
        case .rainbow: return "#FFFFFF"
        case .dawnPaper: return "#FCF9F5"
        case .oceanBreeze: return "#F8FBFE"
        case .botanicalSage: return "#F8FBF9"
        case .sunsetCoral: return "#FFFBF9"
        case .minimalMono: return "#FFFFFF"
        case .paperSketch: return "#FDFBF7"
        case .midnightAurora: return "#121A2C"
        case .obsidianStudio: return "#1B1E24"
        case .executiveSlate: return "#101E2E"
        }
    }

    public var cardFillHex: String {
        switch self {
        case .rainbow: return "#FFFFFF"
        case .dawnPaper: return "#FFFDF9"
        case .oceanBreeze: return "#FFFFFF"
        case .botanicalSage: return "#FFFFFF"
        case .sunsetCoral: return "#FFFFFF"
        case .minimalMono: return "#FFFFFF"
        case .paperSketch: return "#FFFDF7"
        case .midnightAurora: return "#162036"
        case .obsidianStudio: return "#1E222B"
        case .executiveSlate: return "#15263B"
        }
    }

    /// Hero fill color for Central Topic (depth 0) in Xmind Topic mode.
    public var centralTopicHex: String {
        switch self {
        case .rainbow: return "#1E293B"
        case .dawnPaper: return "#2C241E"
        case .oceanBreeze: return "#0F4C81"
        case .botanicalSage: return "#1B4332"
        case .sunsetCoral: return "#9D174D"
        case .minimalMono: return "#18181B"
        case .paperSketch: return "#2D3142"
        case .midnightAurora: return "#4F46E5"
        case .obsidianStudio: return "#D97706"
        case .executiveSlate: return "#0EA5E9"
        }
    }

    /// Secondary gradient stop for Central Topic hero capsule.
    public var centralTopicSecondaryHex: String {
        switch self {
        case .rainbow: return "#334155"
        case .dawnPaper: return "#4A3B31"
        case .oceanBreeze: return "#1D6FA5"
        case .botanicalSage: return "#2D6A4F"
        case .sunsetCoral: return "#BE185D"
        case .minimalMono: return "#27272A"
        case .paperSketch: return "#4F5D75"
        case .midnightAurora: return "#7C3AED"
        case .obsidianStudio: return "#F59E0B"
        case .executiveSlate: return "#2563EB"
        }
    }

    /// Six curated harmonious branch hues that cycle across main branches and cascade cleanly down subtrees.
    public var branchPaletteHexes: [String] {
        switch self {
        case .rainbow:
            return ["#3B82F6", "#F97316", "#10B981", "#8B5CF6", "#EC4899", "#06B6D4"]
        case .dawnPaper:
            return ["#C85A32", "#D49B27", "#3D7A5A", "#4A6FA5", "#8B5A8C", "#2A8C82"]
        case .oceanBreeze:
            return ["#0284C7", "#0EA5E9", "#0D9488", "#2563EB", "#6366F1", "#06B6D4"]
        case .botanicalSage:
            return ["#2D6A4F", "#40916C", "#74A57F", "#D4A017", "#3A86A8", "#52B788"]
        case .sunsetCoral:
            return ["#E11D48", "#F97316", "#EC4899", "#D97706", "#9333EA", "#F43F5E"]
        case .minimalMono:
            return ["#27272A", "#3F3F46", "#52525B", "#18181B", "#4B5563", "#334155"]
        case .paperSketch:
            return ["#E07A5F", "#3D405B", "#81B29A", "#E9C46A", "#457B9D", "#9B5DE5"]
        case .midnightAurora:
            return ["#38BDF8", "#34D399", "#A78BFA", "#FB7185", "#FBBF24", "#22D3EE"]
        case .obsidianStudio:
            return ["#F59E0B", "#60A5FA", "#34D399", "#C084FC", "#F472B6", "#2DD4BF"]
        case .executiveSlate:
            return ["#38BDF8", "#2DD4BF", "#818CF8", "#F59E0B", "#FB7185", "#34D399"]
        }
    }

    public func branchColorHex(at index: Int) -> String {
        let palette = branchPaletteHexes
        guard !palette.isEmpty else { return GraphTheme.accentYellowHex }
        let safeIdx = ((index % palette.count) + palette.count) % palette.count
        return palette[safeIdx]
    }

    /// Standard custom swatch choices offered in card right-click & Format Inspector.
    public static let customColorSwatches: [(name: String, hex: String)] = [
        ("Azure", "#3B82F6"),
        ("Coral", "#F97316"),
        ("Emerald", "#10B981"),
        ("Violet", "#8B5CF6"),
        ("Rose", "#EC4899"),
        ("Teal", "#06B6D4"),
        ("Amber", "#E5A900"),
        ("Slate", "#475569")
    ]
}

// MARK: - Per-Node Xmind Style, Sibling Order & Structural Annotations Store (with Undo / Redo)

/// Persists per-node custom topic colors, shapes, markers, sibling branch ordering, boundaries,
/// summaries, and relationships cleanly in UserDefaults with full Undo/Redo support.
@MainActor
public final class XmindNodeStyleStore: ObservableObject {
    public struct Snapshot: Equatable, Codable, Sendable {
        public var customColorByNodeId: [UUID: String]
        public var markerByNodeId: [UUID: XmindTopicMarker]
        public var shapeByNodeId: [UUID: XmindTopicShape]
        public var stickerByNodeId: [UUID: XmindSticker]
        public var hyperlinkByNodeId: [UUID: String]
        public var imagePathByNodeId: [UUID: String]
        public var siblingOrderByNodeId: [UUID: Int]
        public var boundaries: [XmindBoundary]
        public var summaries: [XmindSummary]
        public var relationships: [XmindRelationship]
        public var callouts: [XmindCallout]
        public var labelsByNodeId: [UUID: [String]]
        public var equationByNodeId: [UUID: String]
        public var taskByNodeId: [UUID: XmindTaskInfo]
        public var branchStructureByNodeId: [UUID: DiagramFlowDirection]

        public init(
            customColorByNodeId: [UUID: String] = [:],
            markerByNodeId: [UUID: XmindTopicMarker] = [:],
            shapeByNodeId: [UUID: XmindTopicShape] = [:],
            stickerByNodeId: [UUID: XmindSticker] = [:],
            hyperlinkByNodeId: [UUID: String] = [:],
            imagePathByNodeId: [UUID: String] = [:],
            siblingOrderByNodeId: [UUID: Int] = [:],
            boundaries: [XmindBoundary] = [],
            summaries: [XmindSummary] = [],
            relationships: [XmindRelationship] = [],
            callouts: [XmindCallout] = [],
            labelsByNodeId: [UUID: [String]] = [:],
            equationByNodeId: [UUID: String] = [:],
            taskByNodeId: [UUID: XmindTaskInfo] = [:],
            branchStructureByNodeId: [UUID: DiagramFlowDirection] = [:]
        ) {
            self.customColorByNodeId = customColorByNodeId
            self.markerByNodeId = markerByNodeId
            self.shapeByNodeId = shapeByNodeId
            self.stickerByNodeId = stickerByNodeId
            self.hyperlinkByNodeId = hyperlinkByNodeId
            self.imagePathByNodeId = imagePathByNodeId
            self.siblingOrderByNodeId = siblingOrderByNodeId
            self.boundaries = boundaries
            self.summaries = summaries
            self.relationships = relationships
            self.callouts = callouts
            self.labelsByNodeId = labelsByNodeId
            self.equationByNodeId = equationByNodeId
            self.taskByNodeId = taskByNodeId
            self.branchStructureByNodeId = branchStructureByNodeId
        }
    }

    @Published public private(set) var customColorByNodeId: [UUID: String] = [:]
    @Published public private(set) var markerByNodeId: [UUID: XmindTopicMarker] = [:]
    @Published public private(set) var shapeByNodeId: [UUID: XmindTopicShape] = [:]
    @Published public private(set) var stickerByNodeId: [UUID: XmindSticker] = [:]
    @Published public private(set) var hyperlinkByNodeId: [UUID: String] = [:]
    @Published public private(set) var imagePathByNodeId: [UUID: String] = [:]
    @Published public private(set) var siblingOrderByNodeId: [UUID: Int] = [:]
    @Published public private(set) var boundaries: [XmindBoundary] = []
    @Published public private(set) var summaries: [XmindSummary] = []
    @Published public private(set) var relationships: [XmindRelationship] = []
    @Published public private(set) var callouts: [XmindCallout] = []
    @Published public private(set) var labelsByNodeId: [UUID: [String]] = [:]
    @Published public private(set) var equationByNodeId: [UUID: String] = [:]
    @Published public private(set) var taskByNodeId: [UUID: XmindTaskInfo] = [:]
    @Published public private(set) var branchStructureByNodeId: [UUID: DiagramFlowDirection] = [:]
    @Published public private(set) var sheets: [XmindCanvasSheet] = []
    @Published public private(set) var activeSheetId: UUID = UUID()
    @Published public private(set) var savedSnapshots: [XmindSavedMapSnapshot] = []
    @Published public private(set) var styleClipboard: XmindTopicStyleClipboard? = nil

    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private let maxHistory = 40

    private let colorKey: String
    private let markerKey: String
    private let shapeKey: String
    private let stickerKey: String
    private let hyperlinkKey: String
    private let imagePathKey: String
    private let orderKey: String
    private let boundaryKey: String
    private let summaryKey: String
    private let relationshipKey: String
    private let calloutKey: String
    private let labelsKey: String
    private let equationKey: String
    private let taskKey: String
    private let branchStructureKey: String
    private let sheetsKey: String
    private let activeSheetKey: String
    private let snapshotsKey: String
    private let defaults: UserDefaults

    public init(
        defaults: UserDefaults = .standard,
        colorKey: String = "aexus.xmind.nodeCustomColors",
        markerKey: String = "aexus.xmind.nodeMarkers",
        shapeKey: String = "aexus.xmind.nodeShapes",
        stickerKey: String = "aexus.xmind.nodeStickers",
        hyperlinkKey: String = "aexus.xmind.nodeHyperlinks",
        imagePathKey: String = "aexus.xmind.nodeImages",
        orderKey: String = "aexus.xmind.siblingOrders",
        boundaryKey: String = "aexus.xmind.boundaries",
        summaryKey: String = "aexus.xmind.summaries",
        relationshipKey: String = "aexus.xmind.relationships",
        calloutKey: String = "aexus.xmind.callouts",
        labelsKey: String = "aexus.xmind.topicLabels",
        equationKey: String = "aexus.xmind.topicEquations",
        taskKey: String = "aexus.xmind.topicTasks",
        branchStructureKey: String = "aexus.xmind.branchStructures",
        sheetsKey: String = "aexus.xmind.canvasSheets",
        activeSheetKey: String = "aexus.xmind.activeSheetId",
        snapshotsKey: String = "aexus.xmind.savedSnapshots"
    ) {
        self.defaults = defaults
        self.colorKey = colorKey
        self.markerKey = markerKey
        self.shapeKey = shapeKey
        self.stickerKey = stickerKey
        self.hyperlinkKey = hyperlinkKey
        self.imagePathKey = imagePathKey
        self.orderKey = orderKey
        self.boundaryKey = boundaryKey
        self.summaryKey = summaryKey
        self.relationshipKey = relationshipKey
        self.calloutKey = calloutKey
        self.labelsKey = labelsKey
        self.equationKey = equationKey
        self.taskKey = taskKey
        self.branchStructureKey = branchStructureKey
        self.sheetsKey = sheetsKey
        self.activeSheetKey = activeSheetKey
        self.snapshotsKey = snapshotsKey
        load()
        if sheets.isEmpty {
            let initial = XmindCanvasSheet(title: "Main Map", accentHex: "#3B82F6", needsLegacyBootstrap: true)
            sheets = [initial]
            activeSheetId = initial.id
            saveSheets()
        } else if !sheets.contains(where: { $0.id == activeSheetId }) {
            activeSheetId = sheets[0].id
        }
        migrateLegacyAnnotationsToPrimarySheet()
    }

    /// Assigns any pre-multi-map (`sheetId == nil`) annotations strictly to the primary sheet so they never leak into newly created Maps.
    private func migrateLegacyAnnotationsToPrimarySheet() {
        guard let primaryId = sheets.first?.id else { return }
        var migratedBoundaries = false
        for idx in boundaries.indices where boundaries[idx].sheetId == nil {
            boundaries[idx].sheetId = primaryId
            migratedBoundaries = true
        }
        if migratedBoundaries { saveBoundaries() }

        var migratedSummaries = false
        for idx in summaries.indices where summaries[idx].sheetId == nil {
            summaries[idx].sheetId = primaryId
            migratedSummaries = true
        }
        if migratedSummaries { saveSummaries() }

        var migratedRelationships = false
        for idx in relationships.indices where relationships[idx].sheetId == nil {
            relationships[idx].sheetId = primaryId
            migratedRelationships = true
        }
        if migratedRelationships { saveRelationships() }

        var migratedCallouts = false
        for idx in callouts.indices where callouts[idx].sheetId == nil {
            callouts[idx].sheetId = primaryId
            migratedCallouts = true
        }
        if migratedCallouts { saveCallouts() }
    }

    public var currentSnapshot: Snapshot {
        Snapshot(
            customColorByNodeId: customColorByNodeId,
            markerByNodeId: markerByNodeId,
            shapeByNodeId: shapeByNodeId,
            stickerByNodeId: stickerByNodeId,
            hyperlinkByNodeId: hyperlinkByNodeId,
            imagePathByNodeId: imagePathByNodeId,
            siblingOrderByNodeId: siblingOrderByNodeId,
            boundaries: boundaries,
            summaries: summaries,
            relationships: relationships,
            callouts: callouts,
            labelsByNodeId: labelsByNodeId,
            equationByNodeId: equationByNodeId,
            taskByNodeId: taskByNodeId,
            branchStructureByNodeId: branchStructureByNodeId
        )
    }

    private func recordUndoSnapshot() {
        undoStack.append(currentSnapshot)
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
        canUndo = !undoStack.isEmpty
        canRedo = false
    }

    private func applySnapshot(_ snap: Snapshot) {
        customColorByNodeId = snap.customColorByNodeId
        markerByNodeId = snap.markerByNodeId
        shapeByNodeId = snap.shapeByNodeId
        stickerByNodeId = snap.stickerByNodeId
        hyperlinkByNodeId = snap.hyperlinkByNodeId
        imagePathByNodeId = snap.imagePathByNodeId
        siblingOrderByNodeId = snap.siblingOrderByNodeId
        boundaries = snap.boundaries
        summaries = snap.summaries
        relationships = snap.relationships
        callouts = snap.callouts
        labelsByNodeId = snap.labelsByNodeId
        equationByNodeId = snap.equationByNodeId
        taskByNodeId = snap.taskByNodeId
        branchStructureByNodeId = snap.branchStructureByNodeId
        saveAll()
    }

    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(currentSnapshot)
        applySnapshot(previous)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(currentSnapshot)
        applySnapshot(next)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: - Colors, Markers & Shapes

    public func setCustomColor(_ hex: String?, for nodeId: UUID) {
        let normalized = hex?.trimmingCharacters(in: .whitespacesAndNewlines)
        let target: String? = (normalized?.isEmpty == false) ? normalized : nil
        guard customColorByNodeId[nodeId] != target else { return }
        recordUndoSnapshot()
        if let target {
            customColorByNodeId[nodeId] = target
        } else {
            customColorByNodeId.removeValue(forKey: nodeId)
        }
        saveColors()
    }

    public func setMarker(_ marker: XmindTopicMarker?, for nodeId: UUID) {
        guard markerByNodeId[nodeId] != marker else { return }
        recordUndoSnapshot()
        if let marker {
            markerByNodeId[nodeId] = marker
        } else {
            markerByNodeId.removeValue(forKey: nodeId)
        }
        saveMarkers()
    }

    public func setShape(_ shape: XmindTopicShape?, for nodeId: UUID) {
        guard shapeByNodeId[nodeId] != shape else { return }
        recordUndoSnapshot()
        if let shape {
            shapeByNodeId[nodeId] = shape
        } else {
            shapeByNodeId.removeValue(forKey: nodeId)
        }
        saveShapes()
    }

    // MARK: - Sibling Reordering

    /// Reorders `nodeId` relative to its siblings (`orderedSiblingIds` in current visual order) by `delta` (`-1` = earlier, `+1` = later).
    @discardableResult
    public func reorderSibling(_ nodeId: UUID, among orderedSiblingIds: [UUID], delta: Int) -> Bool {
        guard let currentIndex = orderedSiblingIds.firstIndex(of: nodeId) else { return false }
        let targetIndex = max(0, min(orderedSiblingIds.count - 1, currentIndex + delta))
        guard targetIndex != currentIndex else { return false }
        recordUndoSnapshot()
        var next = orderedSiblingIds
        let item = next.remove(at: currentIndex)
        next.insert(item, at: targetIndex)
        for (idx, id) in next.enumerated() {
            siblingOrderByNodeId[id] = idx
        }
        saveOrders()
        return true
    }

    // MARK: - Boundaries (外框)

    public func boundaries(forSheet sheetId: UUID) -> [XmindBoundary] {
        boundaries.filter { $0.sheetId == sheetId }
    }

    public func boundary(for rootNodeId: UUID, inSheet sheetId: UUID? = nil) -> XmindBoundary? {
        let targetSheetId = sheetId ?? activeSheetId
        return boundaries.first(where: { $0.rootNodeId == rootNodeId && $0.sheetId == targetSheetId })
    }

    public func toggleBoundary(for rootNodeId: UUID, defaultTitle: String = "Group", colorHex: String, sheetId: UUID? = nil) {
        let targetSheetId = sheetId ?? activeSheetId
        recordUndoSnapshot()
        if let idx = boundaries.firstIndex(where: { $0.rootNodeId == rootNodeId && $0.sheetId == targetSheetId }) {
            boundaries.remove(at: idx)
        } else {
            boundaries.append(XmindBoundary(rootNodeId: rootNodeId, title: defaultTitle, colorHex: colorHex, isDashed: true, sheetId: targetSheetId))
        }
        saveBoundaries()
    }

    public func updateBoundary(id: UUID, title: String? = nil, colorHex: String? = nil, isDashed: Bool? = nil) {
        guard let idx = boundaries.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        if let title { boundaries[idx].title = title }
        if let colorHex { boundaries[idx].colorHex = colorHex }
        if let isDashed { boundaries[idx].isDashed = isDashed }
        saveBoundaries()
    }

    public func removeBoundary(id: UUID) {
        guard let idx = boundaries.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        boundaries.remove(at: idx)
        saveBoundaries()
    }

    // MARK: - Summaries (概要)

    public func summaries(forSheet sheetId: UUID) -> [XmindSummary] {
        summaries.filter { $0.sheetId == sheetId }
    }

    public func summary(for parentNodeId: UUID, inSheet sheetId: UUID? = nil) -> XmindSummary? {
        let targetSheetId = sheetId ?? activeSheetId
        return summaries.first(where: { $0.parentNodeId == parentNodeId && $0.sheetId == targetSheetId })
    }

    public func toggleSummary(for parentNodeId: UUID, defaultTitle: String = "Summary", colorHex: String, sheetId: UUID? = nil) {
        let targetSheetId = sheetId ?? activeSheetId
        recordUndoSnapshot()
        if let idx = summaries.firstIndex(where: { $0.parentNodeId == parentNodeId && $0.sheetId == targetSheetId }) {
            summaries.remove(at: idx)
        } else {
            summaries.append(XmindSummary(parentNodeId: parentNodeId, title: defaultTitle, colorHex: colorHex, sheetId: targetSheetId))
        }
        saveSummaries()
    }

    public func updateSummary(id: UUID, title: String? = nil, colorHex: String? = nil) {
        guard let idx = summaries.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        if let title { summaries[idx].title = title }
        if let colorHex { summaries[idx].colorHex = colorHex }
        saveSummaries()
    }

    public func removeSummary(id: UUID) {
        guard let idx = summaries.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        summaries.remove(at: idx)
        saveSummaries()
    }

    // MARK: - Relationships (自由关联线)

    public func relationships(forSheet sheetId: UUID) -> [XmindRelationship] {
        relationships.filter { $0.sheetId == sheetId }
    }

    @discardableResult
    public func addRelationship(
        from sourceId: UUID,
        to targetId: UUID,
        label: String = "Related",
        colorHex: String = "#F97316",
        sheetId: UUID? = nil
    ) -> XmindRelationship? {
        guard sourceId != targetId else { return nil }
        let targetSheetId = sheetId ?? activeSheetId
        if let existing = relationships.first(where: { r in
            r.sourceNodeId == sourceId && r.targetNodeId == targetId && r.sheetId == targetSheetId
        }) {
            return existing
        }
        recordUndoSnapshot()
        let rel = XmindRelationship(sourceNodeId: sourceId, targetNodeId: targetId, label: label, colorHex: colorHex, sheetId: targetSheetId)
        relationships.append(rel)
        saveRelationships()
        return rel
    }

    public func updateRelationship(id: UUID, label: String? = nil, colorHex: String? = nil, bendOffset: CGSize? = nil) {
        guard let idx = relationships.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        if let label { relationships[idx].label = label }
        if let colorHex { relationships[idx].colorHex = colorHex }
        if let bendOffset { relationships[idx].bendOffset = bendOffset }
        saveRelationships()
    }

    /// 120Hz live control-point bending for Relationship curves (records a single undo frame on drag begin and persists on end).
    public func setRelationshipBendLive(id: UUID, bendOffset: CGSize, recordUndo: Bool, persist: Bool) {
        guard let idx = relationships.firstIndex(where: { $0.id == id }) else { return }
        if recordUndo {
            recordUndoSnapshot()
        }
        relationships[idx].bendOffset = bendOffset
        if persist {
            saveRelationships()
        }
    }

    public func removeRelationship(id: UUID) {
        guard let idx = relationships.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        relationships.remove(at: idx)
        saveRelationships()
    }

    // MARK: - Callouts (标注气泡 — Xmind Pro)

    public func callouts(forSheet sheetId: UUID) -> [XmindCallout] {
        callouts.filter { $0.sheetId == sheetId }
    }

    public func callout(for nodeId: UUID, inSheet sheetId: UUID? = nil) -> XmindCallout? {
        let targetSheetId = sheetId ?? activeSheetId
        return callouts.first(where: { $0.nodeId == nodeId && $0.sheetId == targetSheetId })
    }

    public func toggleCallout(for nodeId: UUID, defaultText: String = "Key note", colorHex: String = "#F59E0B", sheetId: UUID? = nil) {
        let targetSheetId = sheetId ?? activeSheetId
        recordUndoSnapshot()
        if let idx = callouts.firstIndex(where: { $0.nodeId == nodeId && $0.sheetId == targetSheetId }) {
            callouts.remove(at: idx)
        } else {
            callouts.append(XmindCallout(nodeId: nodeId, text: defaultText, colorHex: colorHex, sheetId: targetSheetId))
        }
        saveCallouts()
    }

    public func updateCallout(id: UUID, text: String? = nil, colorHex: String? = nil) {
        guard let idx = callouts.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        if let text { callouts[idx].text = text }
        if let colorHex { callouts[idx].colorHex = colorHex }
        saveCallouts()
    }

    public func removeCallout(id: UUID) {
        guard let idx = callouts.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        callouts.remove(at: idx)
        saveCallouts()
    }

    // MARK: - Topic Labels (主题彩色标签 — Xmind Pro)

    public var allUniqueLabels: [String] {
        Array(Set(labelsByNodeId.values.flatMap { $0 })).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public func labels(for nodeId: UUID) -> [String] {
        labelsByNodeId[nodeId] ?? []
    }

    public func addLabel(_ rawLabel: String, to nodeId: UUID) {
        let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var current = labelsByNodeId[nodeId] ?? []
        guard !current.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        recordUndoSnapshot()
        current.append(trimmed)
        labelsByNodeId[nodeId] = current
        saveLabels()
    }

    public func removeLabel(_ label: String, from nodeId: UUID) {
        guard var current = labelsByNodeId[nodeId] else { return }
        let before = current.count
        current.removeAll { $0 == label }
        guard current.count != before else { return }
        recordUndoSnapshot()
        if current.isEmpty {
            labelsByNodeId.removeValue(forKey: nodeId)
        } else {
            labelsByNodeId[nodeId] = current
        }
        saveLabels()
    }

    public func setLabels(_ labels: [String], for nodeId: UUID) {
        let cleaned = labels.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard (labelsByNodeId[nodeId] ?? []) != cleaned else { return }
        recordUndoSnapshot()
        if cleaned.isEmpty {
            labelsByNodeId.removeValue(forKey: nodeId)
        } else {
            labelsByNodeId[nodeId] = cleaned
        }
        saveLabels()
    }

    // MARK: - Topic LaTeX Equations (主题公式 — Xmind Pro)

    public func equation(for nodeId: UUID) -> String? {
        equationByNodeId[nodeId]
    }

    public func setEquation(_ rawEquation: String?, for nodeId: UUID) {
        let trimmed = rawEquation?.trimmingCharacters(in: .whitespacesAndNewlines)
        let target: String? = (trimmed?.isEmpty == false) ? trimmed : nil
        guard equationByNodeId[nodeId] != target else { return }
        recordUndoSnapshot()
        if let target {
            equationByNodeId[nodeId] = target
        } else {
            equationByNodeId.removeValue(forKey: nodeId)
        }
        saveEquations()
    }

    // MARK: - Topic Tasks & Gantt Schedule (任务与甘特图 — Xmind Pro Exclusive)

    public func task(for nodeId: UUID) -> XmindTaskInfo? {
        taskByNodeId[nodeId]
    }

    public func setTask(_ task: XmindTaskInfo?, for nodeId: UUID, syncProgressMarker: Bool = true) {
        guard taskByNodeId[nodeId] != task else { return }
        recordUndoSnapshot()
        if let task {
            taskByNodeId[nodeId] = task
            if syncProgressMarker {
                let existing = markerByNodeId[nodeId]
                if existing == nil || existing?.category == .progress {
                    markerByNodeId[nodeId] = task.matchingProgressMarker
                    saveMarkers()
                }
            }
        } else {
            taskByNodeId.removeValue(forKey: nodeId)
        }
        saveTasks()
    }

    public func ensureDefaultTask(for nodeId: UUID, offsetDays: Int = 0) -> XmindTaskInfo {
        if let existing = taskByNodeId[nodeId] { return existing }
        let start = Calendar.current.date(byAdding: .day, value: offsetDays, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let end = Calendar.current.date(byAdding: .day, value: 4, to: start) ?? start
        let initialProgress: Int = {
            switch markerByNodeId[nodeId] {
            case .task100, .check: return 100
            case .task75: return 75
            case .task50: return 50
            case .task25: return 25
            default: return 0
            }
        }()
        let info = XmindTaskInfo(startDate: start, endDate: end, progress: initialProgress)
        setTask(info, for: nodeId)
        return info
    }

    // MARK: - Per-Branch Mixed Structure Override (混合结构 — Xmind Pro Exclusive)

    public func branchStructure(for nodeId: UUID) -> DiagramFlowDirection? {
        branchStructureByNodeId[nodeId]
    }

    public func setBranchStructure(_ structure: DiagramFlowDirection?, for nodeId: UUID) {
        guard branchStructureByNodeId[nodeId] != structure else { return }
        recordUndoSnapshot()
        if let structure {
            branchStructureByNodeId[nodeId] = structure
        } else {
            branchStructureByNodeId.removeValue(forKey: nodeId)
        }
        saveBranchStructures()
    }

    // MARK: - SVIP Stickers, Hyperlinks & Topic Cover Images

    public func setSticker(_ sticker: XmindSticker?, for nodeId: UUID) {
        guard stickerByNodeId[nodeId] != sticker else { return }
        recordUndoSnapshot()
        if let sticker { stickerByNodeId[nodeId] = sticker } else { stickerByNodeId.removeValue(forKey: nodeId) }
        saveStickers()
    }

    public func setHyperlink(_ rawURL: String?, for nodeId: UUID) {
        let trimmed = rawURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        var target: String? = (trimmed?.isEmpty == false) ? trimmed : nil
        if let t = target, !t.contains("://") {
            target = "https://\(t)"
        }
        guard hyperlinkByNodeId[nodeId] != target else { return }
        recordUndoSnapshot()
        if let target { hyperlinkByNodeId[nodeId] = target } else { hyperlinkByNodeId.removeValue(forKey: nodeId) }
        saveHyperlinks()
    }

    public func setImagePath(_ path: String?, for nodeId: UUID) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        let target: String? = (trimmed?.isEmpty == false) ? trimmed : nil
        guard imagePathByNodeId[nodeId] != target else { return }
        recordUndoSnapshot()
        if let target { imagePathByNodeId[nodeId] = target } else { imagePathByNodeId.removeValue(forKey: nodeId) }
        saveImagePaths()
    }

    // MARK: - SVIP Multi-Select Batch Styling (Single Atomic Undo Step!)

    public func batchSetColor(_ hex: String?, for nodeIds: Set<UUID>) {
        guard !nodeIds.isEmpty else { return }
        recordUndoSnapshot()
        for id in nodeIds {
            if let hex, !hex.isEmpty { customColorByNodeId[id] = hex } else { customColorByNodeId.removeValue(forKey: id) }
        }
        saveColors()
    }

    public func batchSetShape(_ shape: XmindTopicShape?, for nodeIds: Set<UUID>) {
        guard !nodeIds.isEmpty else { return }
        recordUndoSnapshot()
        for id in nodeIds {
            if let shape { shapeByNodeId[id] = shape } else { shapeByNodeId.removeValue(forKey: id) }
        }
        saveShapes()
    }

    public func batchSetMarker(_ marker: XmindTopicMarker?, for nodeIds: Set<UUID>) {
        guard !nodeIds.isEmpty else { return }
        recordUndoSnapshot()
        for id in nodeIds {
            if let marker { markerByNodeId[id] = marker } else { markerByNodeId.removeValue(forKey: id) }
        }
        saveMarkers()
    }

    public func batchSetSticker(_ sticker: XmindSticker?, for nodeIds: Set<UUID>) {
        guard !nodeIds.isEmpty else { return }
        recordUndoSnapshot()
        for id in nodeIds {
            if let sticker { stickerByNodeId[id] = sticker } else { stickerByNodeId.removeValue(forKey: id) }
        }
        saveStickers()
    }

    // MARK: - SVIP Independent Multi-Map Workspaces (Zero Cross-Contamination)

    public var activeSheet: XmindCanvasSheet {
        sheets.first(where: { $0.id == activeSheetId }) ?? sheets.first ?? XmindCanvasSheet()
    }

    public func sheet(for id: UUID) -> XmindCanvasSheet? {
        sheets.first(where: { $0.id == id })
    }

    /// Creates a brand-new Map workspace. By default starts 100% BLANK (`nodeIds: []`, `edges: []`)
    /// so maps never cross-contaminate.
    @discardableResult
    public func addSheet(
        title: String? = nil,
        accentHex: String? = nil,
        icon: String = "rectangle.3.group",
        flowDirectionRaw: String = DiagramFlowDirection.mindMap.rawValue,
        themeRaw: String = XmindColorTheme.rainbow.rawValue,
        folderFilterId: UUID? = nil,
        drillDownRootId: UUID? = nil,
        handDrawnStyle: Bool = false,
        nodeIds: [UUID] = [],
        edges: [XmindMapEdge] = []
    ) -> XmindCanvasSheet {
        let palette = XmindColorTheme.customColorSwatches
        let hex = accentHex ?? palette[sheets.count % palette.count].hex
        var dedupedNodes: [UUID] = []
        var seen = Set<UUID>()
        for nid in nodeIds where seen.insert(nid).inserted {
            dedupedNodes.append(nid)
        }
        let validNodeSet = seen
        var dedupedEdges: [XmindMapEdge] = []
        var seenEdges = Set<String>()
        for edge in edges where edge.sourceId != edge.targetId
            && validNodeSet.contains(edge.sourceId)
            && validNodeSet.contains(edge.targetId)
            && seenEdges.insert(edge.id).inserted {
            dedupedEdges.append(edge)
        }
        let sheet = XmindCanvasSheet(
            title: title ?? "Map \(sheets.count + 1)",
            accentHex: hex,
            icon: icon,
            flowDirectionRaw: flowDirectionRaw,
            themeRaw: themeRaw,
            folderFilterId: folderFilterId,
            drillDownRootId: drillDownRootId,
            handDrawnStyle: handDrawnStyle,
            nodeIds: dedupedNodes,
            edges: dedupedEdges,
            nodePositions: [:],
            collapsedNodeIds: [],
            needsLegacyBootstrap: false
        )
        sheets.append(sheet)
        activeSheetId = sheet.id
        saveSheets()
        return sheet
    }

    public func selectSheet(id: UUID) {
        guard sheets.contains(where: { $0.id == id }) else { return }
        if activeSheetId != id {
            activeSheetId = id
            saveActiveSheetId()
        }
    }

    public func updateActiveSheet(
        title: String? = nil,
        flowDirectionRaw: String? = nil,
        themeRaw: String? = nil,
        folderFilterId: UUID?? = nil,
        drillDownRootId: UUID?? = nil,
        handDrawnStyle: Bool? = nil
    ) {
        guard let idx = sheets.firstIndex(where: { $0.id == activeSheetId }) else { return }
        if let title { sheets[idx].title = title }
        if let flowDirectionRaw { sheets[idx].flowDirectionRaw = flowDirectionRaw }
        if let themeRaw { sheets[idx].themeRaw = themeRaw }
        if let folderFilterId { sheets[idx].folderFilterId = folderFilterId }
        if let drillDownRootId { sheets[idx].drillDownRootId = drillDownRootId }
        if let handDrawnStyle { sheets[idx].handDrawnStyle = handDrawnStyle }
        saveSheets()
    }

    public func updateSheetAppearance(id: UUID, accentHex: String? = nil, icon: String? = nil) {
        guard let idx = sheets.firstIndex(where: { $0.id == id }) else { return }
        if let accentHex, !accentHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sheets[idx].accentHex = accentHex
        }
        if let icon, !icon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sheets[idx].icon = icon
        }
        saveSheets()
    }

    public func renameSheet(id: UUID, title: String) {
        guard let idx = sheets.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        sheets[idx].title = trimmed
        saveSheets()
    }

    public func duplicateSheet(id: UUID) {
        guard let source = sheets.first(where: { $0.id == id }) else { return }
        let duplicated = addSheet(
            title: "\(source.title) Copy",
            accentHex: source.accentHex,
            icon: source.icon,
            flowDirectionRaw: source.flowDirectionRaw,
            themeRaw: source.themeRaw,
            folderFilterId: source.folderFilterId,
            drillDownRootId: source.drillDownRootId,
            handDrawnStyle: source.handDrawnStyle,
            nodeIds: source.nodeIds,
            edges: source.edges
        )
        if let idx = sheets.firstIndex(where: { $0.id == duplicated.id }) {
            sheets[idx].nodePositions = source.nodePositions
            sheets[idx].collapsedNodeIds = source.collapsedNodeIds
            saveSheets()
        }
    }

    public func deleteSheet(id: UUID) {
        guard sheets.count > 1, let idx = sheets.firstIndex(where: { $0.id == id }) else { return }
        sheets.remove(at: idx)
        // Clean sheet-scoped annotations belonging solely to the deleted map
        boundaries.removeAll { $0.sheetId == id }
        summaries.removeAll { $0.sheetId == id }
        relationships.removeAll { $0.sheetId == id }
        callouts.removeAll { $0.sheetId == id }
        if activeSheetId == id {
            activeSheetId = sheets[max(0, idx - 1)].id
        }
        saveSheets()
        saveBoundaries()
        saveSummaries()
        saveRelationships()
        saveCallouts()
    }

    // MARK: - Per-Map Node Membership, Isolated Connections & Legacy One-Time Bootstrap

    /// One-time migration for a legacy pre-isolation `"Main Map"` sheet so existing user notes & links appear once
    /// without ever re-importing after the user edits or empties the map.
    @discardableResult
    public func bootstrapLegacySheetIfNeeded(
        sheetId: UUID,
        noteIds: [UUID],
        links: [NoteLink]
    ) -> Bool {
        guard let idx = sheets.firstIndex(where: { $0.id == sheetId }),
              sheets[idx].needsLegacyBootstrap else {
            return false
        }
        var dedupedNodes: [UUID] = []
        var seen = Set<UUID>()
        for nid in noteIds where seen.insert(nid).inserted {
            dedupedNodes.append(nid)
        }
        var dedupedEdges: [XmindMapEdge] = []
        var seenEdges = Set<String>()
        for link in links where link.sourceNoteId != link.targetNoteId
            && seen.contains(link.sourceNoteId)
            && seen.contains(link.targetNoteId) {
            let edge = XmindMapEdge(sourceId: link.sourceNoteId, targetId: link.targetNoteId)
            if seenEdges.insert(edge.id).inserted {
                dedupedEdges.append(edge)
            }
        }
        sheets[idx].nodeIds = dedupedNodes
        sheets[idx].edges = dedupedEdges
        sheets[idx].needsLegacyBootstrap = false
        saveSheets()
        return true
    }

    /// Adds one or more Note IDs strictly to the specified Map (never touching any other Map).
    public func addNodes(_ ids: [UUID], toSheet sheetId: UUID? = nil) {
        let targetId = sheetId ?? activeSheetId
        guard let idx = sheets.firstIndex(where: { $0.id == targetId }), !ids.isEmpty else { return }
        var existing = Set(sheets[idx].nodeIds)
        var changed = false
        for id in ids where existing.insert(id).inserted {
            sheets[idx].nodeIds.append(id)
            changed = true
        }
        if sheets[idx].needsLegacyBootstrap {
            sheets[idx].needsLegacyBootstrap = false
            changed = true
        }
        if changed {
            saveSheets()
        }
    }

    /// Removes Note IDs strictly from the specified Map (pruning local edges/positions/sheet-annotations,
    /// while leaving the underlying Notes and all other Maps completely untouched).
    public func removeNodes(_ ids: Set<UUID>, fromSheet sheetId: UUID? = nil) {
        let targetId = sheetId ?? activeSheetId
        guard let idx = sheets.firstIndex(where: { $0.id == targetId }), !ids.isEmpty else { return }
        let beforeCount = sheets[idx].nodeIds.count
        sheets[idx].nodeIds.removeAll { ids.contains($0) }
        sheets[idx].edges.removeAll { ids.contains($0.sourceId) || ids.contains($0.targetId) }
        sheets[idx].collapsedNodeIds.removeAll { ids.contains($0) }
        for id in ids {
            sheets[idx].nodePositions.removeValue(forKey: id)
        }
        if let drill = sheets[idx].drillDownRootId, ids.contains(drill) {
            sheets[idx].drillDownRootId = nil
        }
        sheets[idx].needsLegacyBootstrap = false
        if sheets[idx].nodeIds.count != beforeCount {
            boundaries.removeAll { $0.sheetId == targetId && ids.contains($0.rootNodeId) }
            summaries.removeAll { $0.sheetId == targetId && ids.contains($0.parentNodeId) }
            relationships.removeAll { $0.sheetId == targetId && (ids.contains($0.sourceNodeId) || ids.contains($0.targetNodeId)) }
            callouts.removeAll { $0.sheetId == targetId && ids.contains($0.nodeId) }
            saveSheets()
            saveBoundaries()
            saveSummaries()
            saveRelationships()
            saveCallouts()
        }
    }

    /// Replaces the nodes & edges of a Map atomically (used when filling a blank Map from a Template or Import).
    public func populateSheet(
        id sheetId: UUID,
        title: String? = nil,
        flowDirectionRaw: String? = nil,
        themeRaw: String? = nil,
        handDrawnStyle: Bool? = nil,
        nodeIds: [UUID],
        edges: [XmindMapEdge]
    ) {
        guard let idx = sheets.firstIndex(where: { $0.id == sheetId }) else { return }
        if let title { sheets[idx].title = title }
        if let flowDirectionRaw { sheets[idx].flowDirectionRaw = flowDirectionRaw }
        if let themeRaw { sheets[idx].themeRaw = themeRaw }
        if let handDrawnStyle { sheets[idx].handDrawnStyle = handDrawnStyle }
        var dedupedNodes: [UUID] = []
        var seen = Set<UUID>()
        for nid in nodeIds where seen.insert(nid).inserted {
            dedupedNodes.append(nid)
        }
        var dedupedEdges: [XmindMapEdge] = []
        var seenEdges = Set<String>()
        for e in edges where e.sourceId != e.targetId && seen.contains(e.sourceId) && seen.contains(e.targetId) && seenEdges.insert(e.id).inserted {
            dedupedEdges.append(e)
        }
        sheets[idx].nodeIds = dedupedNodes
        sheets[idx].edges = dedupedEdges
        sheets[idx].nodePositions = [:]
        sheets[idx].collapsedNodeIds = []
        sheets[idx].drillDownRootId = nil
        sheets[idx].needsLegacyBootstrap = false
        saveSheets()
    }

    /// Connects two nodes strictly inside the specified Map (automatically ensuring both nodes belong to that Map).
    public func connectNodes(sourceId: UUID, targetId: UUID, inSheet sheetId: UUID? = nil) {
        guard sourceId != targetId else { return }
        let targetSheetId = sheetId ?? activeSheetId
        guard let idx = sheets.firstIndex(where: { $0.id == targetSheetId }) else { return }
        if !sheets[idx].nodeIds.contains(sourceId) {
            sheets[idx].nodeIds.append(sourceId)
        }
        if !sheets[idx].nodeIds.contains(targetId) {
            sheets[idx].nodeIds.append(targetId)
        }
        let edge = XmindMapEdge(sourceId: sourceId, targetId: targetId)
        guard !sheets[idx].edges.contains(edge) else { return }
        sheets[idx].edges.append(edge)
        sheets[idx].needsLegacyBootstrap = false
        saveSheets()
    }

    /// Disconnects a directed edge strictly inside the specified Map.
    public func disconnectNodes(sourceId: UUID, targetId: UUID, inSheet sheetId: UUID? = nil) {
        let targetSheetId = sheetId ?? activeSheetId
        guard let idx = sheets.firstIndex(where: { $0.id == targetSheetId }) else { return }
        let before = sheets[idx].edges.count
        sheets[idx].edges.removeAll { $0.sourceId == sourceId && $0.targetId == targetId }
        if sheets[idx].edges.count != before {
            saveSheets()
        }
    }

    /// Atomically applies drag-reparenting or link reversal strictly inside the specified Map.
    public func applyEdgeMutations(
        disconnect: [(UUID, UUID)],
        connect: [(UUID, UUID)],
        inSheet sheetId: UUID? = nil
    ) {
        guard !disconnect.isEmpty || !connect.isEmpty else { return }
        let targetSheetId = sheetId ?? activeSheetId
        guard let idx = sheets.firstIndex(where: { $0.id == targetSheetId }) else { return }
        let removeSet = Set(disconnect.map { "\($0.0.uuidString)->\($0.1.uuidString)" })
        sheets[idx].edges.removeAll { removeSet.contains($0.id) }
        var existingEdges = Set(sheets[idx].edges.map(\.id))
        var existingNodes = Set(sheets[idx].nodeIds)
        for (src, dst) in connect where src != dst {
            if existingNodes.insert(src).inserted { sheets[idx].nodeIds.append(src) }
            if existingNodes.insert(dst).inserted { sheets[idx].nodeIds.append(dst) }
            let edge = XmindMapEdge(sourceId: src, targetId: dst)
            if existingEdges.insert(edge.id).inserted {
                sheets[idx].edges.append(edge)
            }
        }
        sheets[idx].needsLegacyBootstrap = false
        saveSheets()
    }

    /// Saves manual node coordinates strictly for the specified Map.
    public func saveNodePositions(_ positions: [UUID: CGPoint], forSheet sheetId: UUID? = nil) {
        let targetSheetId = sheetId ?? activeSheetId
        guard let idx = sheets.firstIndex(where: { $0.id == targetSheetId }) else { return }
        let validNodes = Set(sheets[idx].nodeIds)
        var encoded: [UUID: XmindStoredPoint] = [:]
        encoded.reserveCapacity(positions.count)
        for (nid, pt) in positions where validNodes.contains(nid) && pt.x.isFinite && pt.y.isFinite {
            encoded[nid] = XmindStoredPoint(pt)
        }
        sheets[idx].nodePositions = encoded
        saveSheets()
    }

    public func setCollapsedNodeIds(_ ids: Set<UUID>, forSheet sheetId: UUID? = nil) {
        let targetSheetId = sheetId ?? activeSheetId
        guard let idx = sheets.firstIndex(where: { $0.id == targetSheetId }) else { return }
        let sorted = ids.sorted { $0.uuidString < $1.uuidString }
        guard sheets[idx].collapsedNodeIds != sorted else { return }
        sheets[idx].collapsedNodeIds = sorted
        saveSheets()
    }

    /// Resolves ONLY the active, non-deleted Notes belonging to the specified Map (preserving Map order).
    public func resolvedNotes(from allNotes: [Note], forSheet sheetId: UUID? = nil) -> [Note] {
        let targetSheet = sheet(for: sheetId ?? activeSheetId) ?? activeSheet
        guard !targetSheet.nodeIds.isEmpty else { return [] }
        let notesById = Dictionary(uniqueKeysWithValues: allNotes.filter { !$0.isDeleted }.map { ($0.id, $0) })
        var ordered: [Note] = []
        ordered.reserveCapacity(targetSheet.nodeIds.count)
        for nid in targetSheet.nodeIds {
            if let note = notesById[nid] {
                ordered.append(note)
            }
        }
        return ordered
    }

    /// Resolves ONLY the `NoteLink` edges scoped strictly to the specified Map.
    public func resolvedLinks(from resolvedMapNotes: [Note], forSheet sheetId: UUID? = nil) -> [NoteLink] {
        let targetSheet = sheet(for: sheetId ?? activeSheetId) ?? activeSheet
        guard !targetSheet.edges.isEmpty else { return [] }
        let notesById = Dictionary(uniqueKeysWithValues: resolvedMapNotes.map { ($0.id, $0) })
        var result: [NoteLink] = []
        result.reserveCapacity(targetSheet.edges.count)
        for edge in targetSheet.edges {
            guard edge.sourceId != edge.targetId,
                  notesById[edge.sourceId] != nil,
                  let targetNote = notesById[edge.targetId] else { continue }
            result.append(
                NoteLink(
                    sourceNoteId: edge.sourceId,
                    targetNoteId: edge.targetId,
                    targetTitle: targetNote.title.isEmpty ? "Untitled Note" : targetNote.title,
                    contextSnippet: ""
                )
            )
        }
        return result
    }

    /// Counts how many valid active unlocked notes currently belong to a specific Map.
    public func validNodeCount(forSheet sheetId: UUID, among activeNoteIds: Set<UUID>) -> Int {
        guard let target = sheet(for: sheetId) else { return 0 }
        return target.nodeIds.reduce(0) { $0 + (activeNoteIds.contains($1) ? 1 : 0) }
    }

    // MARK: - SVIP Map Version Snapshots (Time-Machine)

    @discardableResult
    public func createMapSnapshot(
        name: String,
        structureRaw: String,
        themeRaw: String,
        topicCount: Int
    ) -> XmindSavedMapSnapshot {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let annCount = boundaries.count + summaries.count + relationships.count + callouts.count + taskByNodeId.count
        let snap = XmindSavedMapSnapshot(
            name: trimmed.isEmpty ? "Snapshot \(savedSnapshots.count + 1)" : trimmed,
            structureRaw: structureRaw,
            themeRaw: themeRaw,
            topicCount: topicCount,
            annotationCount: annCount,
            styleSnapshot: currentSnapshot
        )
        savedSnapshots.insert(snap, at: 0)
        if savedSnapshots.count > 25 {
            savedSnapshots = Array(savedSnapshots.prefix(25))
        }
        saveSnapshots()
        return snap
    }

    @discardableResult
    public func restoreMapSnapshot(id: UUID) -> XmindSavedMapSnapshot? {
        guard let snap = savedSnapshots.first(where: { $0.id == id }) else { return nil }
        recordUndoSnapshot()
        applySnapshot(snap.styleSnapshot)
        return snap
    }

    public func deleteMapSnapshot(id: UUID) {
        savedSnapshots.removeAll { $0.id == id }
        saveSnapshots()
    }

    // MARK: - Format Painter: Copy & Paste Topic Style (⌥⌘C / ⌥⌘V)

    public func copyStyle(from nodeId: UUID) {
        styleClipboard = XmindTopicStyleClipboard(
            shape: shapeByNodeId[nodeId],
            customColorHex: customColorByNodeId[nodeId],
            marker: markerByNodeId[nodeId],
            sticker: stickerByNodeId[nodeId],
            labels: labelsByNodeId[nodeId] ?? []
        )
    }

    @discardableResult
    public func pasteStyle(to nodeId: UUID) -> Bool {
        guard let clip = styleClipboard else { return false }
        recordUndoSnapshot()
        if let shape = clip.shape { shapeByNodeId[nodeId] = shape } else { shapeByNodeId.removeValue(forKey: nodeId) }
        if let hex = clip.customColorHex { customColorByNodeId[nodeId] = hex } else { customColorByNodeId.removeValue(forKey: nodeId) }
        if let marker = clip.marker { markerByNodeId[nodeId] = marker } else { markerByNodeId.removeValue(forKey: nodeId) }
        if let sticker = clip.sticker { stickerByNodeId[nodeId] = sticker } else { stickerByNodeId.removeValue(forKey: nodeId) }
        if !clip.labels.isEmpty { labelsByNodeId[nodeId] = clip.labels } else { labelsByNodeId.removeValue(forKey: nodeId) }
        saveColors()
        saveMarkers()
        saveShapes()
        saveStickers()
        saveLabels()
        return true
    }

    /// Resets all custom styling on a single topic back to clean theme defaults.
    public func resetTopicStyle(for nodeId: UUID) {
        recordUndoSnapshot()
        customColorByNodeId.removeValue(forKey: nodeId)
        shapeByNodeId.removeValue(forKey: nodeId)
        markerByNodeId.removeValue(forKey: nodeId)
        stickerByNodeId.removeValue(forKey: nodeId)
        hyperlinkByNodeId.removeValue(forKey: nodeId)
        imagePathByNodeId.removeValue(forKey: nodeId)
        labelsByNodeId.removeValue(forKey: nodeId)
        equationByNodeId.removeValue(forKey: nodeId)
        branchStructureByNodeId.removeValue(forKey: nodeId)
        saveAll()
    }

    // MARK: - Color Resolution

    public func resolvedAccentHex(
        for node: GraphNode,
        theme: XmindColorTheme,
        branchColorMode: XmindBranchColorMode
    ) -> String {
        if let custom = customColorByNodeId[node.id] {
            return custom
        }
        switch branchColorMode {
        case .rainbow:
            if node.layerIndex == 0 && node.outDegree > 0 {
                return theme.centralTopicHex
            }
            return theme.branchColorHex(at: node.branchColorIndex)
        case .folder:
            return node.folderColorHex
        case .monochrome:
            return theme.isDark ? "#94A3B8" : "#334155"
        }
    }

    // MARK: - Persistence

    private func load() {
        if let data = defaults.data(forKey: colorKey),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var map: [UUID: String] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            customColorByNodeId = map
        }
        if let data = defaults.data(forKey: markerKey),
           let raw = try? JSONDecoder().decode([String: XmindTopicMarker].self, from: data) {
            var map: [UUID: XmindTopicMarker] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            markerByNodeId = map
        }
        if let data = defaults.data(forKey: shapeKey),
           let raw = try? JSONDecoder().decode([String: XmindTopicShape].self, from: data) {
            var map: [UUID: XmindTopicShape] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            shapeByNodeId = map
        }
        if let data = defaults.data(forKey: orderKey),
           let raw = try? JSONDecoder().decode([String: Int].self, from: data) {
            var map: [UUID: Int] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            siblingOrderByNodeId = map
        }
        if let data = defaults.data(forKey: boundaryKey),
           let decoded = try? JSONDecoder().decode([XmindBoundary].self, from: data) {
            boundaries = decoded
        }
        if let data = defaults.data(forKey: summaryKey),
           let decoded = try? JSONDecoder().decode([XmindSummary].self, from: data) {
            summaries = decoded
        }
        if let data = defaults.data(forKey: relationshipKey),
           let decoded = try? JSONDecoder().decode([XmindRelationship].self, from: data) {
            relationships = decoded
        }
        if let data = defaults.data(forKey: calloutKey),
           let decoded = try? JSONDecoder().decode([XmindCallout].self, from: data) {
            callouts = decoded
        }
        if let data = defaults.data(forKey: labelsKey),
           let raw = try? JSONDecoder().decode([String: [String]].self, from: data) {
            var map: [UUID: [String]] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            labelsByNodeId = map
        }
        if let data = defaults.data(forKey: equationKey),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var map: [UUID: String] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            equationByNodeId = map
        }
        if let data = defaults.data(forKey: taskKey),
           let raw = try? JSONDecoder().decode([String: XmindTaskInfo].self, from: data) {
            var map: [UUID: XmindTaskInfo] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            taskByNodeId = map
        }
        if let data = defaults.data(forKey: branchStructureKey),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var map: [UUID: DiagramFlowDirection] = [:]
            for (k, v) in raw {
                if let id = UUID(uuidString: k), let dir = DiagramFlowDirection(rawValue: v) {
                    map[id] = dir
                }
            }
            branchStructureByNodeId = map
        }
        if let data = defaults.data(forKey: stickerKey),
           let raw = try? JSONDecoder().decode([String: XmindSticker].self, from: data) {
            var map: [UUID: XmindSticker] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            stickerByNodeId = map
        }
        if let data = defaults.data(forKey: hyperlinkKey),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var map: [UUID: String] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            hyperlinkByNodeId = map
        }
        if let data = defaults.data(forKey: imagePathKey),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var map: [UUID: String] = [:]
            for (k, v) in raw { if let id = UUID(uuidString: k) { map[id] = v } }
            imagePathByNodeId = map
        }
        if let data = defaults.data(forKey: sheetsKey),
           var decoded = try? JSONDecoder().decode([XmindCanvasSheet].self, from: data) {
            // If legacy multi-sheet JSON lacked `nodeIds`, only allow the first sheet to bootstrap legacy notes once.
            if decoded.count > 1 {
                for idx in 1..<decoded.count where decoded[idx].needsLegacyBootstrap {
                    decoded[idx].needsLegacyBootstrap = false
                }
            }
            sheets = decoded
        }
        if let rawActiveId = defaults.string(forKey: activeSheetKey),
           let parsedActiveId = UUID(uuidString: rawActiveId) {
            activeSheetId = parsedActiveId
        }
        if let data = defaults.data(forKey: snapshotsKey),
           let decoded = try? JSONDecoder().decode([XmindSavedMapSnapshot].self, from: data) {
            savedSnapshots = decoded
        }
    }

    private func saveAll() {
        saveColors()
        saveMarkers()
        saveShapes()
        saveStickers()
        saveHyperlinks()
        saveImagePaths()
        saveOrders()
        saveBoundaries()
        saveSummaries()
        saveRelationships()
        saveCallouts()
        saveLabels()
        saveEquations()
        saveTasks()
        saveBranchStructures()
    }

    private func saveStickers() {
        let raw = Dictionary(uniqueKeysWithValues: stickerByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: stickerKey) }
    }

    private func saveHyperlinks() {
        let raw = Dictionary(uniqueKeysWithValues: hyperlinkByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: hyperlinkKey) }
    }

    private func saveImagePaths() {
        let raw = Dictionary(uniqueKeysWithValues: imagePathByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: imagePathKey) }
    }

    private func saveSheets() {
        if let data = try? JSONEncoder().encode(sheets) { defaults.set(data, forKey: sheetsKey) }
        saveActiveSheetId()
    }

    private func saveActiveSheetId() {
        defaults.set(activeSheetId.uuidString, forKey: activeSheetKey)
    }

    private func saveSnapshots() {
        if let data = try? JSONEncoder().encode(savedSnapshots) { defaults.set(data, forKey: snapshotsKey) }
    }

    private func saveColors() {
        let raw = Dictionary(uniqueKeysWithValues: customColorByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: colorKey) }
    }

    private func saveMarkers() {
        let raw = Dictionary(uniqueKeysWithValues: markerByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: markerKey) }
    }

    private func saveShapes() {
        let raw = Dictionary(uniqueKeysWithValues: shapeByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: shapeKey) }
    }

    private func saveOrders() {
        let raw = Dictionary(uniqueKeysWithValues: siblingOrderByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: orderKey) }
    }

    private func saveBoundaries() {
        if let data = try? JSONEncoder().encode(boundaries) { defaults.set(data, forKey: boundaryKey) }
    }

    private func saveSummaries() {
        if let data = try? JSONEncoder().encode(summaries) { defaults.set(data, forKey: summaryKey) }
    }

    private func saveRelationships() {
        if let data = try? JSONEncoder().encode(relationships) { defaults.set(data, forKey: relationshipKey) }
    }

    private func saveCallouts() {
        if let data = try? JSONEncoder().encode(callouts) { defaults.set(data, forKey: calloutKey) }
    }

    private func saveLabels() {
        let raw = Dictionary(uniqueKeysWithValues: labelsByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: labelsKey) }
    }

    private func saveEquations() {
        let raw = Dictionary(uniqueKeysWithValues: equationByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: equationKey) }
    }

    private func saveTasks() {
        let raw = Dictionary(uniqueKeysWithValues: taskByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: taskKey) }
    }

    private func saveBranchStructures() {
        let raw = Dictionary(uniqueKeysWithValues: branchStructureByNodeId.map { ($0.key.uuidString, $0.value.rawValue) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: branchStructureKey) }
    }
}
