import Foundation
import CoreGraphics

// MARK: - XMind Standalone MindMap Core Models (Schema v6 — Zero Note Table Pollution)

/// Seven classic XMind structural layouts supported by `MindMapTreeLayoutEngine`.
public enum MindMapStructure: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case mindMap
    case logicChart
    case braceMap
    case orgChart
    case treeChart
    case timeline
    case fishbone

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mindMap: return "Mind Map"
        case .logicChart: return "Logic Chart"
        case .braceMap: return "Brace Map"
        case .orgChart: return "Org Chart"
        case .treeChart: return "Tree Chart"
        case .timeline: return "Timeline"
        case .fishbone: return "Fishbone"
        }
    }

    public var localizedSubtitle: String {
        switch self {
        case .mindMap: return "Balanced radial topics"
        case .logicChart: return "Left-to-right reasoning"
        case .braceMap: return "Whole-to-part curly braces"
        case .orgChart: return "Top-down hierarchy"
        case .treeChart: return "Indented outline tree"
        case .timeline: return "Chronological milestones"
        case .fishbone: return "Ishikawa cause & effect"
        }
    }

    public var systemImage: String {
        switch self {
        case .mindMap: return "arrow.triangle.branch"
        case .logicChart: return "arrow.right.to.line.compact"
        case .braceMap: return "curlybraces"
        case .orgChart: return "rectangle.3.group"
        case .treeChart: return "list.bullet.indent"
        case .timeline: return "calendar.day.timeline.left"
        case .fishbone: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        }
    }

    /// Lenient parser accepting legacy/alias identifiers from XMind, Aexus-Bot, and Graph Flow modes.
    public static func fromRaw(_ raw: String) -> MindMapStructure {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = MindMapStructure(rawValue: trimmed) {
            return exact
        }
        switch trimmed.lowercased() {
        case "mindmap", "balanced", "flowmindmap", "org.xmind.ui.map.unbalanced", "org.xmind.ui.map.clockwise":
            return .mindMap
        case "logic", "logicchart", "lefttoright", "flowlefttoright", "org.xmind.ui.logic.right":
            return .logicChart
        case "brace", "bracemap", "flowbracemap", "org.xmind.ui.brace.right":
            return .braceMap
        case "org", "orgchart", "toptobottom", "flowtoptobottom", "org.xmind.ui.org-chart.down":
            return .orgChart
        case "tree", "treechart", "flowtreechart", "org.xmind.ui.tree.right":
            return .treeChart
        case "timeline", "flowtimeline", "org.xmind.ui.timeline.horizontal":
            return .timeline
        case "fishbone", "ishikawa", "flowfishbone", "org.xmind.ui.fishbone.leftheaded":
            return .fishbone
        default:
            return .mindMap
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? "mindMap"
        self = Self.fromRaw(raw)
    }
}

/// Topic marker badges (Priority 1–5, Task Progress 0%–100%, and Semantic Symbols).
/// Raw values match `XmindTopicMarker` 1:1 for zero-cost bridging in `AexusGraph`.
public enum MindMapMarker: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case priority1
    case priority2
    case priority3
    case priority4
    case priority5
    case task0
    case task25
    case task50
    case task75
    case task100
    case star
    case flag
    case idea
    case fire
    case heart
    case question
    case warning
    case check

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .priority1: return "Priority 1"
        case .priority2: return "Priority 2"
        case .priority3: return "Priority 3"
        case .priority4: return "Priority 4"
        case .priority5: return "Priority 5"
        case .task0: return "0% To Do"
        case .task25: return "25% Started"
        case .task50: return "50% Halfway"
        case .task75: return "75% Almost Done"
        case .task100: return "100% Done"
        case .star: return "Star"
        case .flag: return "Flag"
        case .idea: return "Idea"
        case .fire: return "Focus"
        case .heart: return "Favorite"
        case .question: return "Question"
        case .warning: return "Risk"
        case .check: return "Verified"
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
        case .idea: return "💡"
        case .fire: return "🔥"
        case .heart: return "♥"
        case .question: return "?"
        case .warning: return "!"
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
        case .task25: return "circle.bottomhalf.filled"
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

    public var badgeColorHex: String {
        switch self {
        case .priority1: return "#EF4444"
        case .priority2: return "#F97316"
        case .priority3: return "#EAB308"
        case .priority4: return "#3B82F6"
        case .priority5: return "#64748B"
        case .task0: return "#94A3B8"
        case .task25: return "#38BDF8"
        case .task50: return "#F59E0B"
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

    public var impliedProgress: Int? {
        switch self {
        case .task0: return 0
        case .task25: return 25
        case .task50: return 50
        case .task75: return 75
        case .task100: return 100
        default: return nil
        }
    }
}

/// Topic geometric silhouette shape. Raw values match `XmindTopicShape` 1:1.
public enum MindMapNodeShape: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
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
        case .rectangle: return "Rectangle"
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

/// Preferred horizontal branch placement in balanced Mind Map mode.
public enum MindMapBranchSide: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case auto
    case left
    case right

    public var id: String { rawValue }
}

/// Pure Codable 2D canvas coordinate.
public struct MindMapPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
    }

    public init(_ point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x.isFinite ? x : 0, y: y.isFinite ? y : 0)
    }
}

/// Gantt scheduling metadata stored directly on a `MindMapNodeModel`.
public struct MindMapNodeTaskInfo: Codable, Equatable, Hashable, Sendable {
    public var startDate: Date
    public var endDate: Date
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
        let start = Calendar.current.startOfDay(for: startDate)
        let fallbackEnd = Calendar.current.date(byAdding: .day, value: isMilestone ? 0 : 3, to: start) ?? start
        self.startDate = start
        self.endDate = max(start, Calendar.current.startOfDay(for: endDate ?? fallbackEnd))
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
}

/// Pure data-driven topic node inside a `MindMapDocument`.
/// Creating or editing nodes NEVER creates junk rows in `notes`; cross-space bindings are strictly opt-in.
public struct MindMapNodeModel: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var parentId: UUID?
    public var title: String
    public var noteText: String
    public var quoteText: String?
    public var sourcePageIndex: Int?
    public var marker: MindMapMarker?
    public var stickerRaw: String?
    public var labels: [String]
    public var shapeHex: String?
    public var colorHex: String?
    public var hyperlinkURL: String?
    public var equationLatex: String?
    public var calloutText: String?
    public var isCollapsed: Bool
    public var sortOrder: Int
    public var preferredSide: MindMapBranchSide
    public var floatingPosition: MindMapPoint?
    public var taskInfo: MindMapNodeTaskInfo?
    public var linkedNoteId: UUID?
    public var linkedStudyDocumentId: UUID?
    public var linkedStudyExcerptId: UUID?
    public var linkedBlockPageId: UUID?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        parentId: UUID? = nil,
        title: String,
        noteText: String = "",
        quoteText: String? = nil,
        sourcePageIndex: Int? = nil,
        marker: MindMapMarker? = nil,
        stickerRaw: String? = nil,
        labels: [String] = [],
        shapeHex: String? = nil,
        colorHex: String? = nil,
        hyperlinkURL: String? = nil,
        equationLatex: String? = nil,
        calloutText: String? = nil,
        isCollapsed: Bool = false,
        sortOrder: Int = 0,
        preferredSide: MindMapBranchSide = .auto,
        floatingPosition: MindMapPoint? = nil,
        taskInfo: MindMapNodeTaskInfo? = nil,
        linkedNoteId: UUID? = nil,
        linkedStudyDocumentId: UUID? = nil,
        linkedStudyExcerptId: UUID? = nil,
        linkedBlockPageId: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.parentId = parentId
        self.title = title
        self.noteText = noteText
        self.quoteText = quoteText
        self.sourcePageIndex = sourcePageIndex
        self.marker = marker
        self.stickerRaw = stickerRaw
        self.labels = labels
        self.shapeHex = shapeHex
        self.colorHex = colorHex
        self.hyperlinkURL = hyperlinkURL
        self.equationLatex = equationLatex
        self.calloutText = calloutText
        self.isCollapsed = isCollapsed
        self.sortOrder = sortOrder
        self.preferredSide = preferredSide
        self.floatingPosition = floatingPosition
        self.taskInfo = taskInfo
        self.linkedNoteId = linkedNoteId
        self.linkedStudyDocumentId = linkedStudyDocumentId
        self.linkedStudyExcerptId = linkedStudyExcerptId
        self.linkedBlockPageId = linkedBlockPageId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var resolvedShape: MindMapNodeShape? {
        get {
            guard let raw = shapeHex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return nil
            }
            return MindMapNodeShape(rawValue: raw)
        }
        set {
            shapeHex = newValue?.rawValue
        }
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Topic" : trimmed
    }

    public var hasCrossSpaceLink: Bool {
        linkedNoteId != nil || linkedStudyExcerptId != nil || linkedBlockPageId != nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, parentId, title, noteText, quoteText, sourcePageIndex
        case marker, stickerRaw, labels, shapeHex, colorHex
        case hyperlinkURL, equationLatex, calloutText
        case isCollapsed, sortOrder, preferredSide, floatingPosition, taskInfo
        case linkedNoteId, linkedStudyDocumentId, linkedStudyExcerptId, linkedBlockPageId
        case createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.parentId = try? c.decodeIfPresent(UUID.self, forKey: .parentId)
        self.title = (try? c.decode(String.self, forKey: .title)) ?? "Topic"
        self.noteText = (try? c.decode(String.self, forKey: .noteText)) ?? ""
        self.quoteText = try? c.decodeIfPresent(String.self, forKey: .quoteText)
        self.sourcePageIndex = try? c.decodeIfPresent(Int.self, forKey: .sourcePageIndex)
        self.marker = try? c.decodeIfPresent(MindMapMarker.self, forKey: .marker)
        self.stickerRaw = try? c.decodeIfPresent(String.self, forKey: .stickerRaw)
        self.labels = (try? c.decode([String].self, forKey: .labels)) ?? []
        self.shapeHex = try? c.decodeIfPresent(String.self, forKey: .shapeHex)
        self.colorHex = try? c.decodeIfPresent(String.self, forKey: .colorHex)
        self.hyperlinkURL = try? c.decodeIfPresent(String.self, forKey: .hyperlinkURL)
        self.equationLatex = try? c.decodeIfPresent(String.self, forKey: .equationLatex)
        self.calloutText = try? c.decodeIfPresent(String.self, forKey: .calloutText)
        self.isCollapsed = (try? c.decode(Bool.self, forKey: .isCollapsed)) ?? false
        self.sortOrder = (try? c.decode(Int.self, forKey: .sortOrder)) ?? 0
        self.preferredSide = (try? c.decode(MindMapBranchSide.self, forKey: .preferredSide)) ?? .auto
        self.floatingPosition = try? c.decodeIfPresent(MindMapPoint.self, forKey: .floatingPosition)
        self.taskInfo = try? c.decodeIfPresent(MindMapNodeTaskInfo.self, forKey: .taskInfo)
        self.linkedNoteId = try? c.decodeIfPresent(UUID.self, forKey: .linkedNoteId)
        self.linkedStudyDocumentId = try? c.decodeIfPresent(UUID.self, forKey: .linkedStudyDocumentId)
        self.linkedStudyExcerptId = try? c.decodeIfPresent(UUID.self, forKey: .linkedStudyExcerptId)
        self.linkedBlockPageId = try? c.decodeIfPresent(UUID.self, forKey: .linkedBlockPageId)
        let now = Date()
        self.createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? now
        self.updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? self.createdAt
    }
}

// MARK: - Canvas-Level Structural Annotations

/// XMind Boundary (外框): encloses a subtree (`rootNodeId`) or explicit `nodeIds` in a labeled container.
public struct MindMapBoundary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var rootNodeId: UUID
    public var nodeIds: [UUID]
    public var title: String
    public var colorHex: String
    public var isDashed: Bool

    public init(
        id: UUID = UUID(),
        rootNodeId: UUID,
        nodeIds: [UUID] = [],
        title: String = "Boundary",
        colorHex: String = "#3B82F6",
        isDashed: Bool = true
    ) {
        self.id = id
        self.rootNodeId = rootNodeId
        self.nodeIds = nodeIds
        self.title = title
        self.colorHex = colorHex
        self.isDashed = isDashed
    }
}

/// XMind Summary (概要): curly brace `{` / `}` spanning a parent's children (or subset `targetNodeIds`) with a summary pill.
public struct MindMapSummary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var parentNodeId: UUID
    public var targetNodeIds: [UUID]
    public var title: String
    public var colorHex: String

    public init(
        id: UUID = UUID(),
        parentNodeId: UUID,
        targetNodeIds: [UUID] = [],
        title: String = "Summary",
        colorHex: String = "#8B5CF6"
    ) {
        self.id = id
        self.parentNodeId = parentNodeId
        self.targetNodeIds = targetNodeIds
        self.title = title
        self.colorHex = colorHex
    }
}

/// XMind Relationship (跨分支贝塞尔关联线): connects any two topics with a curved dashed arrow and label.
public struct MindMapRelationship: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var sourceNodeId: UUID
    public var targetNodeId: UUID
    public var label: String
    public var colorHex: String
    public var bendOffset: MindMapPoint
    public var isDashed: Bool

    public init(
        id: UUID = UUID(),
        sourceNodeId: UUID,
        targetNodeId: UUID,
        label: String = "Related",
        colorHex: String = "#F97316",
        bendOffset: MindMapPoint = MindMapPoint(x: 0, y: -56),
        isDashed: Bool = true
    ) {
        self.id = id
        self.sourceNodeId = sourceNodeId
        self.targetNodeId = targetNodeId
        self.label = label
        self.colorHex = colorHex
        self.bendOffset = bendOffset
        self.isDashed = isDashed
    }
}

/// Serialized `annotations_json` payload on `mindmap_documents`, storing structural annotations + per-map style options.
public struct MindMapAnnotationsPayload: Codable, Equatable, Hashable, Sendable {
    public var boundaries: [MindMapBoundary]
    public var summaries: [MindMapSummary]
    public var relationships: [MindMapRelationship]
    public var lineStyleRaw: String
    public var branchColorModeRaw: String
    public var fontFamilyRaw: String
    public var numberingStyleRaw: String
    public var branchWeightRaw: String
    public var showDotGrid: Bool
    public var showMiniMap: Bool
    public var directionRaw: String?

    public init(
        boundaries: [MindMapBoundary] = [],
        summaries: [MindMapSummary] = [],
        relationships: [MindMapRelationship] = [],
        lineStyleRaw: String = "tapered",
        branchColorModeRaw: String = "rainbow",
        fontFamilyRaw: String = "rounded",
        numberingStyleRaw: String = "none",
        branchWeightRaw: String = "regular",
        showDotGrid: Bool = true,
        showMiniMap: Bool = true,
        directionRaw: String? = nil
    ) {
        self.boundaries = boundaries
        self.summaries = summaries
        self.relationships = relationships
        self.lineStyleRaw = lineStyleRaw
        self.branchColorModeRaw = branchColorModeRaw
        self.fontFamilyRaw = fontFamilyRaw
        self.numberingStyleRaw = numberingStyleRaw
        self.branchWeightRaw = branchWeightRaw
        self.showDotGrid = showDotGrid
        self.showMiniMap = showMiniMap
        self.directionRaw = directionRaw
    }

    private enum CodingKeys: String, CodingKey {
        case boundaries, summaries, relationships
        case lineStyleRaw, branchColorModeRaw, fontFamilyRaw, numberingStyleRaw, branchWeightRaw
        case showDotGrid, showMiniMap, directionRaw
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.boundaries = (try? c.decode([MindMapBoundary].self, forKey: .boundaries)) ?? []
        self.summaries = (try? c.decode([MindMapSummary].self, forKey: .summaries)) ?? []
        self.relationships = (try? c.decode([MindMapRelationship].self, forKey: .relationships)) ?? []
        self.lineStyleRaw = (try? c.decode(String.self, forKey: .lineStyleRaw)) ?? "tapered"
        self.branchColorModeRaw = (try? c.decode(String.self, forKey: .branchColorModeRaw)) ?? "rainbow"
        self.fontFamilyRaw = (try? c.decode(String.self, forKey: .fontFamilyRaw)) ?? "rounded"
        self.numberingStyleRaw = (try? c.decode(String.self, forKey: .numberingStyleRaw)) ?? "none"
        self.branchWeightRaw = (try? c.decode(String.self, forKey: .branchWeightRaw)) ?? "regular"
        self.showDotGrid = (try? c.decode(Bool.self, forKey: .showDotGrid)) ?? true
        self.showMiniMap = (try? c.decode(Bool.self, forKey: .showMiniMap)) ?? true
        self.directionRaw = try? c.decodeIfPresent(String.self, forKey: .directionRaw)
    }
}

/// Lightweight cross-module excerpt seed for pushing MarginNote Study excerpts into a MindMap.
public struct MindMapExcerptImportItem: Equatable, Hashable, Sendable {
    public var excerptId: UUID
    public var parentExcerptId: UUID?
    public var title: String
    public var quoteText: String
    public var commentText: String
    public var pageIndex: Int?
    public var colorHex: String?
    public var tags: [String]
    public var linkedNoteId: UUID?

    public init(
        excerptId: UUID = UUID(),
        parentExcerptId: UUID? = nil,
        title: String,
        quoteText: String = "",
        commentText: String = "",
        pageIndex: Int? = nil,
        colorHex: String? = nil,
        tags: [String] = [],
        linkedNoteId: UUID? = nil
    ) {
        self.excerptId = excerptId
        self.parentExcerptId = parentExcerptId
        self.title = title
        self.quoteText = quoteText
        self.commentText = commentText
        self.pageIndex = pageIndex
        self.colorHex = colorHex
        self.tags = tags
        self.linkedNoteId = linkedNoteId
    }
}

// MARK: - Standalone MindMap Workbook Document (Maps 1:1 to `mindmap_documents`)

public struct MindMapDocument: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var icon: String
    public var folderId: UUID?
    public var structureRaw: String
    public var themeId: String
    public var rootNodeId: UUID
    public var nodes: [MindMapNodeModel]
    public var annotations: MindMapAnnotationsPayload
    public var linkedStudyDocId: UUID?
    public var linkedNoteId: UUID?
    public var isFavorite: Bool
    public var nodeCount: Int
    public var createdAt: Date
    public var updatedAt: Date

    public var structure: MindMapStructure {
        get { MindMapStructure.fromRaw(structureRaw) }
        set { structureRaw = newValue.rawValue }
    }

    public init(
        id: UUID = UUID(),
        title: String = "Untitled Mind Map",
        icon: String = "arrow.triangle.branch",
        folderId: UUID? = nil,
        structureRaw: String = MindMapStructure.mindMap.rawValue,
        themeId: String = "classicPaper",
        rootNodeId: UUID? = nil,
        nodes: [MindMapNodeModel]? = nil,
        annotations: MindMapAnnotationsPayload = MindMapAnnotationsPayload(),
        linkedStudyDocId: UUID? = nil,
        linkedNoteId: UUID? = nil,
        isFavorite: Bool = false,
        nodeCount: Int? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        let resolvedRootId: UUID
        var resolvedNodes: [MindMapNodeModel]
        if let providedNodes = nodes, !providedNodes.isEmpty {
            resolvedNodes = providedNodes
            if let explicitRoot = rootNodeId, providedNodes.contains(where: { $0.id == explicitRoot }) {
                resolvedRootId = explicitRoot
            } else if let firstRoot = providedNodes.first(where: { $0.parentId == nil }) {
                resolvedRootId = firstRoot.id
            } else {
                resolvedRootId = providedNodes[0].id
                resolvedNodes[0].parentId = nil
            }
        } else {
            let rid = rootNodeId ?? UUID()
            resolvedRootId = rid
            resolvedNodes = [
                MindMapNodeModel(
                    id: rid,
                    parentId: nil,
                    title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Central Topic" : title,
                    sortOrder: 0,
                    createdAt: createdAt,
                    updatedAt: updatedAt
                )
            ]
        }

        self.id = id
        self.title = title
        self.icon = icon
        self.folderId = folderId
        self.structureRaw = structureRaw
        self.themeId = themeId
        self.rootNodeId = resolvedRootId
        self.nodes = resolvedNodes
        self.annotations = annotations
        self.linkedStudyDocId = linkedStudyDocId
        self.linkedNoteId = linkedNoteId
        self.isFavorite = isFavorite
        self.nodeCount = nodeCount ?? resolvedNodes.count
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.normalizeTreeInvariants()
    }

    // MARK: - Tree Queries

    public var rootNode: MindMapNodeModel? {
        nodes.first(where: { $0.id == rootNodeId }) ?? nodes.first
    }

    public func node(id: UUID) -> MindMapNodeModel? {
        nodes.first(where: { $0.id == id })
    }

    public func indexOfNode(id: UUID) -> Int? {
        nodes.firstIndex(where: { $0.id == id })
    }

    public func children(of parentId: UUID) -> [MindMapNodeModel] {
        nodes
            .filter { $0.parentId == parentId }
            .sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
    }

    /// Detached free-floating root topics (`parentId == nil` and `id != rootNodeId`).
    public var floatingTopics: [MindMapNodeModel] {
        nodes
            .filter { $0.parentId == nil && $0.id != rootNodeId }
            .sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.createdAt < rhs.createdAt
            }
    }

    /// Cycle-guarded descendant UUID set (strictly excluding `nodeId` itself).
    public func descendantIds(of nodeId: UUID) -> Set<UUID> {
        var childrenMap: [UUID: [UUID]] = [:]
        for n in nodes {
            if let pid = n.parentId {
                childrenMap[pid, default: []].append(n.id)
            }
        }
        var result = Set<UUID>()
        var queue = childrenMap[nodeId] ?? []
        while let current = queue.first {
            queue.removeFirst()
            guard current != nodeId, result.insert(current).inserted else { continue }
            if let grandKids = childrenMap[current] {
                queue.append(contentsOf: grandKids)
            }
        }
        return result
    }

    /// Returns `true` if `candidateAncestorId` is `nodeId` or an ancestor of `nodeId` (cycle-safe).
    public func isAncestor(_ candidateAncestorId: UUID, of nodeId: UUID) -> Bool {
        if candidateAncestorId == nodeId { return true }
        let parentById = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.parentId) })
        var visited = Set<UUID>([nodeId])
        var cursor = parentById[nodeId] ?? nil
        while let current = cursor {
            if current == candidateAncestorId { return true }
            if !visited.insert(current).inserted { break }
            cursor = parentById[current] ?? nil
        }
        return false
    }

    /// Returns all currently visible node IDs (hiding descendants of collapsed nodes).
    public func visibleNodeIds() -> Set<UUID> {
        var childrenMap: [UUID: [MindMapNodeModel]] = [:]
        for n in nodes {
            if let pid = n.parentId {
                childrenMap[pid, default: []].append(n)
            }
        }
        var visible = Set<UUID>()
        func visit(_ node: MindMapNodeModel) {
            guard visible.insert(node.id).inserted else { return }
            guard !node.isCollapsed else { return }
            for child in childrenMap[node.id] ?? [] {
                visit(child)
            }
        }
        if let root = rootNode {
            visit(root)
        }
        for floating in floatingTopics {
            visit(floating)
        }
        return visible
    }

    // MARK: - Pure Tree Mutations

    @discardableResult
    public mutating func addChildTopic(
        to parentId: UUID,
        title: String = "Subtopic",
        noteText: String = "",
        colorHex: String? = nil,
        marker: MindMapMarker? = nil,
        labels: [String] = [],
        preferredSide: MindMapBranchSide = .auto,
        linkedNoteId: UUID? = nil,
        linkedStudyDocumentId: UUID? = nil,
        linkedStudyExcerptId: UUID? = nil,
        linkedBlockPageId: UUID? = nil,
        sourcePageIndex: Int? = nil,
        quoteText: String? = nil
    ) -> MindMapNodeModel {
        let resolvedParentId = nodes.contains(where: { $0.id == parentId }) ? parentId : rootNodeId
        if let pIdx = indexOfNode(id: resolvedParentId) {
            nodes[pIdx].isCollapsed = false
        }
        let nextOrder = (children(of: resolvedParentId).map(\.sortOrder).max() ?? -1) + 1
        let now = Date()
        let child = MindMapNodeModel(
            id: UUID(),
            parentId: resolvedParentId,
            title: title,
            noteText: noteText,
            quoteText: quoteText,
            sourcePageIndex: sourcePageIndex,
            marker: marker,
            labels: labels,
            colorHex: colorHex,
            isCollapsed: false,
            sortOrder: nextOrder,
            preferredSide: preferredSide,
            linkedNoteId: linkedNoteId,
            linkedStudyDocumentId: linkedStudyDocumentId,
            linkedStudyExcerptId: linkedStudyExcerptId,
            linkedBlockPageId: linkedBlockPageId,
            createdAt: now,
            updatedAt: now
        )
        nodes.append(child)
        nodeCount = nodes.count
        updatedAt = now
        return child
    }

    @discardableResult
    public mutating func addSiblingTopic(
        after siblingId: UUID,
        title: String = "Main Topic",
        noteText: String = ""
    ) -> MindMapNodeModel {
        guard let target = node(id: siblingId), target.id != rootNodeId, let parentId = target.parentId else {
            return addChildTopic(to: rootNodeId, title: title, noteText: noteText)
        }
        var currentSiblings = children(of: parentId)
        let insertIdx = (currentSiblings.firstIndex(where: { $0.id == siblingId }).map { $0 + 1 }) ?? currentSiblings.count
        let now = Date()
        let newNode = MindMapNodeModel(
            id: UUID(),
            parentId: parentId,
            title: title,
            noteText: noteText,
            colorHex: target.colorHex,
            sortOrder: insertIdx,
            preferredSide: target.preferredSide,
            createdAt: now,
            updatedAt: now
        )
        currentSiblings.insert(newNode, at: insertIdx)
        let orderLookup = Dictionary(uniqueKeysWithValues: currentSiblings.enumerated().map { ($0.element.id, $0.offset) })
        nodes.append(newNode)
        for i in nodes.indices {
            if let ord = orderLookup[nodes[i].id] {
                nodes[i].sortOrder = ord
            }
        }
        nodeCount = nodes.count
        updatedAt = now
        return newNode
    }

    @discardableResult
    public mutating func addFloatingTopic(
        title: String = "Floating Topic",
        at position: MindMapPoint = MindMapPoint(x: 360, y: -220)
    ) -> MindMapNodeModel {
        let now = Date()
        let nextOrder = (floatingTopics.map(\.sortOrder).max() ?? -1) + 1
        let floating = MindMapNodeModel(
            id: UUID(),
            parentId: nil,
            title: title,
            sortOrder: nextOrder,
            floatingPosition: position,
            createdAt: now,
            updatedAt: now
        )
        nodes.append(floating)
        nodeCount = nodes.count
        updatedAt = now
        return floating
    }

    @discardableResult
    public mutating func deleteSubtree(nodeId: UUID) -> Set<UUID> {
        guard nodeId != rootNodeId, nodes.contains(where: { $0.id == nodeId }) else {
            return []
        }
        var removed = descendantIds(of: nodeId)
        removed.insert(nodeId)
        nodes.removeAll { removed.contains($0.id) }
        annotations.boundaries.removeAll { removed.contains($0.rootNodeId) && $0.nodeIds.allSatisfy({ removed.contains($0) }) }
        for i in annotations.boundaries.indices {
            annotations.boundaries[i].nodeIds.removeAll { removed.contains($0) }
        }
        annotations.summaries.removeAll { removed.contains($0.parentNodeId) }
        for i in annotations.summaries.indices {
            annotations.summaries[i].targetNodeIds.removeAll { removed.contains($0) }
        }
        annotations.relationships.removeAll {
            removed.contains($0.sourceNodeId) || removed.contains($0.targetNodeId)
        }
        normalizeTreeInvariants()
        updatedAt = Date()
        return removed
    }

    @discardableResult
    public mutating func reparentNode(
        nodeId: UUID,
        newParentId: UUID?,
        insertIndex: Int? = nil,
        preferredSide: MindMapBranchSide? = nil,
        floatingPosition: MindMapPoint? = nil
    ) -> Bool {
        guard nodeId != rootNodeId, let idx = indexOfNode(id: nodeId) else { return false }
        if let targetParent = newParentId {
            guard nodes.contains(where: { $0.id == targetParent }) else { return false }
            if isAncestor(nodeId, of: targetParent) {
                return false
            }
            if let pIdx = indexOfNode(id: targetParent) {
                nodes[pIdx].isCollapsed = false
            }
            var siblings = children(of: targetParent).filter { $0.id != nodeId }
            nodes[idx].parentId = targetParent
            nodes[idx].floatingPosition = nil
            if let preferredSide {
                nodes[idx].preferredSide = preferredSide
            }
            let clamped = max(0, min(insertIndex ?? siblings.count, siblings.count))
            siblings.insert(nodes[idx], at: clamped)
            let orderById = Dictionary(uniqueKeysWithValues: siblings.enumerated().map { ($0.element.id, $0.offset) })
            for i in nodes.indices {
                if let ord = orderById[nodes[i].id] {
                    nodes[i].sortOrder = ord
                }
            }
        } else {
            nodes[idx].parentId = nil
            nodes[idx].floatingPosition = floatingPosition ?? MindMapPoint(x: 320, y: -180)
        }
        nodes[idx].updatedAt = Date()
        normalizeTreeInvariants()
        updatedAt = Date()
        return true
    }

    @discardableResult
    public mutating func indentNode(nodeId: UUID) -> Bool {
        guard nodeId != rootNodeId,
              let node = node(id: nodeId),
              let parentId = node.parentId else { return false }
        let siblings = children(of: parentId)
        guard let myIndex = siblings.firstIndex(where: { $0.id == nodeId }), myIndex > 0 else {
            return false
        }
        let prevSibling = siblings[myIndex - 1]
        return reparentNode(nodeId: nodeId, newParentId: prevSibling.id)
    }

    @discardableResult
    public mutating func outdentNode(nodeId: UUID) -> Bool {
        guard nodeId != rootNodeId,
              let node = node(id: nodeId),
              let parentId = node.parentId,
              parentId != rootNodeId,
              let parentNode = self.node(id: parentId),
              let grandParentId = parentNode.parentId else { return false }
        let grandChildren = children(of: grandParentId)
        let afterParentIdx = (grandChildren.firstIndex(where: { $0.id == parentId }).map { $0 + 1 }) ?? grandChildren.count
        return reparentNode(nodeId: nodeId, newParentId: grandParentId, insertIndex: afterParentIdx)
    }

    public mutating func toggleCollapse(nodeId: UUID) {
        guard nodeId != rootNodeId, let idx = indexOfNode(id: nodeId) else { return }
        guard !children(of: nodeId).isEmpty else {
            nodes[idx].isCollapsed = false
            return
        }
        nodes[idx].isCollapsed.toggle()
        updatedAt = Date()
    }

    @discardableResult
    public mutating func mergeNodes(primaryId: UUID, secondaryId: UUID) -> Bool {
        guard primaryId != secondaryId,
              secondaryId != rootNodeId,
              !isAncestor(secondaryId, of: primaryId),
              let primaryIdx = indexOfNode(id: primaryId),
              let secondary = node(id: secondaryId) else {
            return false
        }
        let secTitle = secondary.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secTitle.isEmpty {
            nodes[primaryIdx].title = "\(nodes[primaryIdx].displayTitle) · \(secTitle)"
        }
        if !secondary.noteText.isEmpty {
            nodes[primaryIdx].noteText = nodes[primaryIdx].noteText.isEmpty
                ? secondary.noteText
                : "\(nodes[primaryIdx].noteText)\n\n\(secondary.noteText)"
        }
        for label in secondary.labels where !nodes[primaryIdx].labels.contains(label) {
            nodes[primaryIdx].labels.append(label)
        }
        let secChildren = children(of: secondaryId)
        var nextOrd = (children(of: primaryId).map(\.sortOrder).max() ?? -1) + 1
        for child in secChildren {
            if let cIdx = indexOfNode(id: child.id) {
                nodes[cIdx].parentId = primaryId
                nodes[cIdx].sortOrder = nextOrd
                nextOrd += 1
            }
        }
        nodes.removeAll { $0.id == secondaryId }
        normalizeTreeInvariants()
        updatedAt = Date()
        return true
    }

    /// Repairs missing root, self-parents, cycles, dangling parent pointers, and keeps `nodeCount` exact.
    public mutating func normalizeTreeInvariants() {
        if nodes.isEmpty {
            let rid = rootNodeId
            nodes = [MindMapNodeModel(id: rid, parentId: nil, title: title.isEmpty ? "Central Topic" : title)]
        }
        // Deduplicate node IDs if malformed input had duplicates
        var seen = Set<UUID>()
        nodes = nodes.filter { seen.insert($0.id).inserted }

        let indicesById = Dictionary(uniqueKeysWithValues: nodes.indices.map { (nodes[$0].id, $0) })
        if indicesById[rootNodeId] == nil {
            if let firstRoot = nodes.first(where: { $0.parentId == nil }) {
                rootNodeId = firstRoot.id
            } else {
                rootNodeId = nodes[0].id
            }
        }
        if let rIdx = indicesById[rootNodeId] {
            nodes[rIdx].parentId = nil
            nodes[rIdx].floatingPosition = nil
            nodes[rIdx].isCollapsed = false
        }

        for i in nodes.indices where nodes[i].id != rootNodeId {
            if let pid = nodes[i].parentId {
                if pid == nodes[i].id || indicesById[pid] == nil {
                    nodes[i].parentId = rootNodeId
                }
            } else if nodes[i].floatingPosition == nil {
                // Non-root without floatingPosition attaches cleanly to root
                nodes[i].parentId = rootNodeId
            }
        }

        // Break any parent cycles deterministically by attaching cycle head to rootNodeId
        for i in nodes.indices where nodes[i].id != rootNodeId {
            var visited = Set<UUID>([nodes[i].id])
            var cursor = nodes[i].parentId
            while let cur = cursor {
                if cur == rootNodeId { break }
                if !visited.insert(cur).inserted {
                    nodes[i].parentId = rootNodeId
                    break
                }
                cursor = indicesById[cur].flatMap { nodes[$0].parentId }
            }
        }

        // Normalize contiguous sibling sortOrders per parent bucket
        var groupedIndices: [UUID?: [Int]] = [:]
        for idx in nodes.indices where nodes[idx].id != rootNodeId {
            groupedIndices[nodes[idx].parentId, default: []].append(idx)
        }
        for (_, bucket) in groupedIndices {
            let sorted = bucket.sorted { lhs, rhs in
                if nodes[lhs].sortOrder != nodes[rhs].sortOrder {
                    return nodes[lhs].sortOrder < nodes[rhs].sortOrder
                }
                return nodes[lhs].createdAt < nodes[rhs].createdAt
            }
            for (ord, nodeIdx) in sorted.enumerated() {
                nodes[nodeIdx].sortOrder = ord
            }
        }

        nodeCount = nodes.count
    }
}
