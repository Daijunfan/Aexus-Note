import Foundation
import CoreGraphics

// MARK: - XMind Standalone MindMap Core Models (Schema v6 — Zero Note Table Pollution)

/// Seven classic XMind structural layouts supported by `MindMapTreeLayoutEngine`.
public enum MindMapStructure: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case mindMap, logicChart, braceMap, orgChart, treeChart, timeline, fishbone

    public var id: String { rawValue }
    public var displayName: String { meta.name }
    public var localizedSubtitle: String { meta.subtitle }
    public var systemImage: String { meta.icon }

    private var meta: (name: String, subtitle: String, icon: String) {
        switch self {
        case .mindMap: return ("Mind Map", "Balanced radial topics", "arrow.triangle.branch")
        case .logicChart: return ("Logic Chart", "Left-to-right reasoning", "arrow.right.to.line.compact")
        case .braceMap: return ("Brace Map", "Whole-to-part curly braces", "curlybraces")
        case .orgChart: return ("Org Chart", "Top-down hierarchy", "rectangle.3.group")
        case .treeChart: return ("Tree Chart", "Indented outline tree", "list.bullet.indent")
        case .timeline: return ("Timeline", "Chronological milestones", "calendar.day.timeline.left")
        case .fishbone: return ("Fishbone", "Ishikawa cause & effect", "arrow.left.and.right.righttriangle.left.righttriangle.right")
        }
    }

    public static func fromRaw(_ raw: String) -> MindMapStructure {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = MindMapStructure(rawValue: trimmed) { return exact }
        switch trimmed.lowercased() {
        case "mindmap", "balanced", "flowmindmap", "org.xmind.ui.map.unbalanced", "org.xmind.ui.map.clockwise": return .mindMap
        case "logic", "logicchart", "lefttoright", "flowlefttoright", "org.xmind.ui.logic.right": return .logicChart
        case "brace", "bracemap", "flowbracemap", "org.xmind.ui.brace.right": return .braceMap
        case "org", "orgchart", "toptobottom", "flowtoptobottom", "org.xmind.ui.org-chart.down": return .orgChart
        case "tree", "treechart", "flowtreechart", "org.xmind.ui.tree.right": return .treeChart
        case "timeline", "flowtimeline", "org.xmind.ui.timeline.horizontal": return .timeline
        case "fishbone", "ishikawa", "flowfishbone", "org.xmind.ui.fishbone.leftheaded": return .fishbone
        default: return .mindMap
        }
    }

    public init(from decoder: Decoder) throws {
        self = Self.fromRaw((try? decoder.singleValueContainer().decode(String.self)) ?? "mindMap")
    }
}

/// Topic marker badges (Priority 1–5, Task Progress 0%–100%, and Semantic Symbols).
public enum MindMapMarker: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case priority1, priority2, priority3, priority4, priority5
    case task0, task25, task50, task75, task100
    case star, flag, idea, fire, heart, question, warning, check

    public var id: String { rawValue }
    public var displayName: String { meta.name }
    public var shortBadgeText: String { meta.badge }
    public var systemImage: String { meta.icon }
    public var badgeColorHex: String { meta.hex }
    public var impliedProgress: Int? { meta.progress }

    private var meta: (name: String, badge: String, icon: String, hex: String, progress: Int?) {
        switch self {
        case .priority1: return ("Priority 1", "P1", "1.circle.fill", "#EF4444", nil); case .priority2: return ("Priority 2", "P2", "2.circle.fill", "#F97316", nil)
        case .priority3: return ("Priority 3", "P3", "3.circle.fill", "#EAB308", nil); case .priority4: return ("Priority 4", "P4", "4.circle.fill", "#3B82F6", nil)
        case .priority5: return ("Priority 5", "P5", "5.circle.fill", "#64748B", nil); case .task0: return ("0% To Do", "0%", "circle.dotted", "#94A3B8", 0)
        case .task25: return ("25% Started", "25%", "circle.bottomhalf.filled", "#38BDF8", 25); case .task50: return ("50% Halfway", "50%", "circle.lefthalf.filled", "#F59E0B", 50)
        case .task75: return ("75% Almost Done", "75%", "circle.inset.filled", "#8B5CF6", 75); case .task100: return ("100% Done", "100%", "checkmark.circle.fill", "#10B981", 100)
        case .star: return ("Star", "★", "star.fill", "#F59E0B", nil); case .flag: return ("Flag", "⚑", "flag.fill", "#EF4444", nil)
        case .idea: return ("Idea", "💡", "lightbulb.fill", "#EAB308", nil); case .fire: return ("Focus", "🔥", "flame.fill", "#F97316", nil)
        case .heart: return ("Favorite", "♥", "heart.fill", "#EC4899", nil); case .question: return ("Question", "?", "questionmark.circle.fill", "#6366F1", nil)
        case .warning: return ("Risk", "!", "exclamationmark.triangle.fill", "#F59E0B", nil); case .check: return ("Verified", "✓", "checkmark.seal.fill", "#10B981", nil)
        }
    }
}

/// Topic geometric silhouette shape. Raw values match `XmindTopicShape` 1:1.
public enum MindMapNodeShape: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case roundedRect, capsule, rectangle, underline, diamond, hexagon

    public var id: String { rawValue }
    public var displayName: String { meta.name }
    public var systemImage: String { meta.icon }

    private var meta: (name: String, icon: String) {
        switch self {
        case .roundedRect: return ("Rounded", "rectangle.roundedtop"); case .capsule: return ("Capsule", "capsule")
        case .rectangle: return ("Rectangle", "rectangle"); case .underline: return ("Underline", "underline")
        case .diamond: return ("Diamond", "diamond"); case .hexagon: return ("Hexagon", "hexagon")
        }
    }
}

/// Preferred horizontal branch placement in balanced Mind Map mode.
public enum MindMapBranchSide: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case auto, left, right
    public var id: String { rawValue }
}

/// Pure Codable 2D canvas coordinate.
public struct MindMapPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double, y: Double
    public init(x: Double, y: Double) { self.x = x.isFinite ? x : 0; self.y = y.isFinite ? y : 0 }
    public init(_ point: CGPoint) { self.init(x: Double(point.x), y: Double(point.y)) }
    public var cgPoint: CGPoint { CGPoint(x: x.isFinite ? x : 0, y: y.isFinite ? y : 0) }
}

/// Gantt scheduling metadata stored directly on a `MindMapNodeModel`.
public struct MindMapNodeTaskInfo: Codable, Equatable, Hashable, Sendable {
    public var startDate: Date, endDate: Date, progress: Int, assignee: String, isMilestone: Bool

    public init(
        startDate: Date = Calendar.current.startOfDay(for: Date()), endDate: Date? = nil,
        progress: Int = 0, assignee: String = "", isMilestone: Bool = false
    ) {
        let start = Calendar.current.startOfDay(for: startDate)
        let fallbackEnd = Calendar.current.date(byAdding: .day, value: isMilestone ? 0 : 3, to: start) ?? start
        self.startDate = start
        self.endDate = max(start, Calendar.current.startOfDay(for: endDate ?? fallbackEnd))
        self.progress = max(0, min(100, progress))
        self.assignee = assignee; self.isMilestone = isMilestone
    }

    public var durationDays: Int {
        if isMilestone { return 1 }
        return max(1, (Calendar.current.dateComponents([.day], from: startDate, to: endDate).day ?? 0) + 1)
    }
    public var isOverdue: Bool { progress < 100 && endDate < Calendar.current.startOfDay(for: Date()) }
}

/// Pure data-driven topic node inside a `MindMapDocument`.
public struct MindMapNodeModel: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID, parentId: UUID?, title: String, noteText: String, quoteText: String?, sourcePageIndex: Int?
    public var marker: MindMapMarker?, stickerRaw: String?, labels: [String], shapeHex: String?, colorHex: String?
    public var hyperlinkURL: String?, equationLatex: String?, calloutText: String?
    public var isCollapsed: Bool, sortOrder: Int, preferredSide: MindMapBranchSide
    public var floatingPosition: MindMapPoint?, taskInfo: MindMapNodeTaskInfo?
    public var linkedNoteId: UUID?, linkedStudyDocumentId: UUID?, linkedStudyExcerptId: UUID?, linkedBlockPageId: UUID?
    public var createdAt: Date, updatedAt: Date

    public init(
        id: UUID = UUID(), parentId: UUID? = nil, title: String, noteText: String = "",
        quoteText: String? = nil, sourcePageIndex: Int? = nil, marker: MindMapMarker? = nil,
        stickerRaw: String? = nil, labels: [String] = [], shapeHex: String? = nil,
        colorHex: String? = nil, hyperlinkURL: String? = nil, equationLatex: String? = nil,
        calloutText: String? = nil, isCollapsed: Bool = false, sortOrder: Int = 0,
        preferredSide: MindMapBranchSide = .auto, floatingPosition: MindMapPoint? = nil,
        taskInfo: MindMapNodeTaskInfo? = nil, linkedNoteId: UUID? = nil,
        linkedStudyDocumentId: UUID? = nil, linkedStudyExcerptId: UUID? = nil,
        linkedBlockPageId: UUID? = nil, createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.id = id; self.parentId = parentId; self.title = title; self.noteText = noteText
        self.quoteText = quoteText; self.sourcePageIndex = sourcePageIndex; self.marker = marker
        self.stickerRaw = stickerRaw; self.labels = labels; self.shapeHex = shapeHex
        self.colorHex = colorHex; self.hyperlinkURL = hyperlinkURL; self.equationLatex = equationLatex
        self.calloutText = calloutText; self.isCollapsed = isCollapsed; self.sortOrder = sortOrder
        self.preferredSide = preferredSide; self.floatingPosition = floatingPosition; self.taskInfo = taskInfo
        self.linkedNoteId = linkedNoteId; self.linkedStudyDocumentId = linkedStudyDocumentId
        self.linkedStudyExcerptId = linkedStudyExcerptId; self.linkedBlockPageId = linkedBlockPageId
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    public var resolvedShape: MindMapNodeShape? {
        get {
            guard let raw = shapeHex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            return MindMapNodeShape(rawValue: raw)
        }
        set { shapeHex = newValue?.rawValue }
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Topic" : trimmed
    }

    public var hasCrossSpaceLink: Bool { linkedNoteId != nil || linkedStudyExcerptId != nil || linkedBlockPageId != nil }

    private enum CodingKeys: String, CodingKey {
        case id, parentId, title, noteText, quoteText, sourcePageIndex
        case marker, stickerRaw, labels, shapeHex, colorHex, hyperlinkURL, equationLatex, calloutText
        case isCollapsed, sortOrder, preferredSide, floatingPosition, taskInfo
        case linkedNoteId, linkedStudyDocumentId, linkedStudyExcerptId, linkedBlockPageId, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), now = Date()
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID(); parentId = try? c.decodeIfPresent(UUID.self, forKey: .parentId)
        title = (try? c.decode(String.self, forKey: .title)) ?? "Topic"; noteText = (try? c.decode(String.self, forKey: .noteText)) ?? ""
        quoteText = try? c.decodeIfPresent(String.self, forKey: .quoteText); sourcePageIndex = try? c.decodeIfPresent(Int.self, forKey: .sourcePageIndex)
        marker = try? c.decodeIfPresent(MindMapMarker.self, forKey: .marker); stickerRaw = try? c.decodeIfPresent(String.self, forKey: .stickerRaw)
        labels = (try? c.decode([String].self, forKey: .labels)) ?? []; shapeHex = try? c.decodeIfPresent(String.self, forKey: .shapeHex)
        colorHex = try? c.decodeIfPresent(String.self, forKey: .colorHex); hyperlinkURL = try? c.decodeIfPresent(String.self, forKey: .hyperlinkURL)
        equationLatex = try? c.decodeIfPresent(String.self, forKey: .equationLatex); calloutText = try? c.decodeIfPresent(String.self, forKey: .calloutText)
        isCollapsed = (try? c.decode(Bool.self, forKey: .isCollapsed)) ?? false; sortOrder = (try? c.decode(Int.self, forKey: .sortOrder)) ?? 0
        preferredSide = (try? c.decode(MindMapBranchSide.self, forKey: .preferredSide)) ?? .auto
        floatingPosition = try? c.decodeIfPresent(MindMapPoint.self, forKey: .floatingPosition)
        taskInfo = try? c.decodeIfPresent(MindMapNodeTaskInfo.self, forKey: .taskInfo)
        linkedNoteId = try? c.decodeIfPresent(UUID.self, forKey: .linkedNoteId); linkedStudyDocumentId = try? c.decodeIfPresent(UUID.self, forKey: .linkedStudyDocumentId)
        linkedStudyExcerptId = try? c.decodeIfPresent(UUID.self, forKey: .linkedStudyExcerptId); linkedBlockPageId = try? c.decodeIfPresent(UUID.self, forKey: .linkedBlockPageId)
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? now; updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? createdAt
    }
}

// MARK: - Canvas-Level Structural Annotations

public struct MindMapBoundary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID, rootNodeId: UUID, nodeIds: [UUID], title: String, colorHex: String, isDashed: Bool
    public init(id: UUID = UUID(), rootNodeId: UUID, nodeIds: [UUID] = [], title: String = "Boundary", colorHex: String = "#3B82F6", isDashed: Bool = true) {
        self.id = id; self.rootNodeId = rootNodeId; self.nodeIds = nodeIds; self.title = title; self.colorHex = colorHex; self.isDashed = isDashed
    }
}

public struct MindMapSummary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID, parentNodeId: UUID, targetNodeIds: [UUID], title: String, colorHex: String
    public init(id: UUID = UUID(), parentNodeId: UUID, targetNodeIds: [UUID] = [], title: String = "Summary", colorHex: String = "#8B5CF6") {
        self.id = id; self.parentNodeId = parentNodeId; self.targetNodeIds = targetNodeIds; self.title = title; self.colorHex = colorHex
    }
}

public struct MindMapRelationship: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID, sourceNodeId: UUID, targetNodeId: UUID, label: String, colorHex: String, bendOffset: MindMapPoint, isDashed: Bool
    public init(
        id: UUID = UUID(), sourceNodeId: UUID, targetNodeId: UUID, label: String = "Related",
        colorHex: String = "#F97316", bendOffset: MindMapPoint = MindMapPoint(x: 0, y: -56), isDashed: Bool = true
    ) {
        self.id = id; self.sourceNodeId = sourceNodeId; self.targetNodeId = targetNodeId
        self.label = label; self.colorHex = colorHex; self.bendOffset = bendOffset; self.isDashed = isDashed
    }
}

public struct MindMapAnnotationsPayload: Codable, Equatable, Hashable, Sendable {
    public var boundaries: [MindMapBoundary], summaries: [MindMapSummary], relationships: [MindMapRelationship]
    public var lineStyleRaw: String, branchColorModeRaw: String, fontFamilyRaw: String, numberingStyleRaw: String, branchWeightRaw: String
    public var showDotGrid: Bool, showMiniMap: Bool, directionRaw: String?

    public init(
        boundaries: [MindMapBoundary] = [], summaries: [MindMapSummary] = [], relationships: [MindMapRelationship] = [],
        lineStyleRaw: String = "tapered", branchColorModeRaw: String = "rainbow", fontFamilyRaw: String = "rounded",
        numberingStyleRaw: String = "none", branchWeightRaw: String = "regular",
        showDotGrid: Bool = true, showMiniMap: Bool = true, directionRaw: String? = nil
    ) {
        self.boundaries = boundaries; self.summaries = summaries; self.relationships = relationships
        self.lineStyleRaw = lineStyleRaw; self.branchColorModeRaw = branchColorModeRaw; self.fontFamilyRaw = fontFamilyRaw
        self.numberingStyleRaw = numberingStyleRaw; self.branchWeightRaw = branchWeightRaw
        self.showDotGrid = showDotGrid; self.showMiniMap = showMiniMap; self.directionRaw = directionRaw
    }

    private enum CodingKeys: String, CodingKey {
        case boundaries, summaries, relationships, lineStyleRaw, branchColorModeRaw
        case fontFamilyRaw, numberingStyleRaw, branchWeightRaw, showDotGrid, showMiniMap, directionRaw
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        boundaries = (try? c.decode([MindMapBoundary].self, forKey: .boundaries)) ?? []; summaries = (try? c.decode([MindMapSummary].self, forKey: .summaries)) ?? []
        relationships = (try? c.decode([MindMapRelationship].self, forKey: .relationships)) ?? []; lineStyleRaw = (try? c.decode(String.self, forKey: .lineStyleRaw)) ?? "tapered"
        branchColorModeRaw = (try? c.decode(String.self, forKey: .branchColorModeRaw)) ?? "rainbow"; fontFamilyRaw = (try? c.decode(String.self, forKey: .fontFamilyRaw)) ?? "rounded"
        numberingStyleRaw = (try? c.decode(String.self, forKey: .numberingStyleRaw)) ?? "none"; branchWeightRaw = (try? c.decode(String.self, forKey: .branchWeightRaw)) ?? "regular"
        showDotGrid = (try? c.decode(Bool.self, forKey: .showDotGrid)) ?? true; showMiniMap = (try? c.decode(Bool.self, forKey: .showMiniMap)) ?? true
        directionRaw = try? c.decodeIfPresent(String.self, forKey: .directionRaw)
    }
}

public struct MindMapExcerptImportItem: Equatable, Hashable, Sendable {
    public var excerptId: UUID, parentExcerptId: UUID?, title: String, quoteText: String, commentText: String
    public var pageIndex: Int?, colorHex: String?, tags: [String], linkedNoteId: UUID?

    public init(
        excerptId: UUID = UUID(), parentExcerptId: UUID? = nil, title: String, quoteText: String = "",
        commentText: String = "", pageIndex: Int? = nil, colorHex: String? = nil, tags: [String] = [], linkedNoteId: UUID? = nil
    ) {
        self.excerptId = excerptId; self.parentExcerptId = parentExcerptId; self.title = title
        self.quoteText = quoteText; self.commentText = commentText; self.pageIndex = pageIndex
        self.colorHex = colorHex; self.tags = tags; self.linkedNoteId = linkedNoteId
    }
}

// MARK: - Standalone MindMap Workbook Document (Maps 1:1 to `mindmap_documents`)

public struct MindMapDocument: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID, title: String, icon: String, folderId: UUID?, structureRaw: String, themeId: String
    public var rootNodeId: UUID, nodes: [MindMapNodeModel], annotations: MindMapAnnotationsPayload
    public var linkedStudyDocId: UUID?, linkedNoteId: UUID?, isFavorite: Bool, nodeCount: Int, createdAt: Date, updatedAt: Date

    public var structure: MindMapStructure {
        get { MindMapStructure.fromRaw(structureRaw) }
        set { structureRaw = newValue.rawValue }
    }

    public init(
        id: UUID = UUID(), title: String = "Untitled Mind Map", icon: String = "arrow.triangle.branch",
        folderId: UUID? = nil, structureRaw: String = MindMapStructure.mindMap.rawValue,
        themeId: String = "classicPaper", rootNodeId: UUID? = nil, nodes: [MindMapNodeModel]? = nil,
        annotations: MindMapAnnotationsPayload = MindMapAnnotationsPayload(), linkedStudyDocId: UUID? = nil,
        linkedNoteId: UUID? = nil, isFavorite: Bool = false, nodeCount: Int? = nil,
        createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        let resolvedRootId: UUID
        var resolvedNodes: [MindMapNodeModel]
        if let providedNodes = nodes, !providedNodes.isEmpty {
            resolvedNodes = providedNodes
            if let explicitRoot = rootNodeId, providedNodes.contains(where: { $0.id == explicitRoot }) { resolvedRootId = explicitRoot }
            else if let firstRoot = providedNodes.first(where: { $0.parentId == nil }) { resolvedRootId = firstRoot.id }
            else { resolvedRootId = providedNodes[0].id; resolvedNodes[0].parentId = nil }
        } else {
            let rid = rootNodeId ?? UUID(); resolvedRootId = rid
            let rootTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Central Topic" : title
            resolvedNodes = [MindMapNodeModel(id: rid, parentId: nil, title: rootTitle, sortOrder: 0, createdAt: createdAt, updatedAt: updatedAt)]
        }

        self.id = id; self.title = title; self.icon = icon; self.folderId = folderId
        self.structureRaw = structureRaw; self.themeId = themeId; self.rootNodeId = resolvedRootId
        self.nodes = resolvedNodes; self.annotations = annotations; self.linkedStudyDocId = linkedStudyDocId
        self.linkedNoteId = linkedNoteId; self.isFavorite = isFavorite
        self.nodeCount = nodeCount ?? resolvedNodes.count
        self.createdAt = createdAt; self.updatedAt = updatedAt
        self.normalizeTreeInvariants()
    }

    // MARK: - Tree Queries

    private static func orderBefore(_ lhs: MindMapNodeModel, _ rhs: MindMapNodeModel) -> Bool {
        lhs.sortOrder != rhs.sortOrder ? lhs.sortOrder < rhs.sortOrder : lhs.createdAt < rhs.createdAt
    }

    public var rootNode: MindMapNodeModel? { nodes.first(where: { $0.id == rootNodeId }) ?? nodes.first }
    public func node(id: UUID) -> MindMapNodeModel? { nodes.first(where: { $0.id == id }) }
    public func indexOfNode(id: UUID) -> Int? { nodes.firstIndex(where: { $0.id == id }) }
    public func children(of parentId: UUID) -> [MindMapNodeModel] { nodes.filter { $0.parentId == parentId }.sorted(by: Self.orderBefore) }
    public var floatingTopics: [MindMapNodeModel] { nodes.filter { $0.parentId == nil && $0.id != rootNodeId }.sorted(by: Self.orderBefore) }

    public func descendantIds(of nodeId: UUID) -> Set<UUID> {
        var childrenMap: [UUID: [UUID]] = [:]
        for n in nodes { if let pid = n.parentId { childrenMap[pid, default: []].append(n.id) } }
        var result = Set<UUID>(), queue = childrenMap[nodeId] ?? []
        while let current = queue.popLast() {
            guard current != nodeId, result.insert(current).inserted else { continue }
            if let grandKids = childrenMap[current] { queue.append(contentsOf: grandKids) }
        }
        return result
    }

    public func isAncestor(_ candidateAncestorId: UUID, of nodeId: UUID) -> Bool {
        if candidateAncestorId == nodeId { return true }
        let parentById = Dictionary(nodes.lazy.map { ($0.id, $0.parentId) }, uniquingKeysWith: { first, _ in first })
        var visited = Set<UUID>([nodeId]), cursor = parentById[nodeId] ?? nil
        while let current = cursor {
            if current == candidateAncestorId { return true }
            if !visited.insert(current).inserted { break }
            cursor = parentById[current] ?? nil
        }
        return false
    }

    public func visibleNodeIds() -> Set<UUID> {
        let children = Dictionary(grouping: nodes, by: \.parentId)
        var pending = Array(floatingTopics.reversed()), visible = Set<UUID>()
        if let root = rootNode { pending.append(root) }
        while let node = pending.popLast() {
            guard visible.insert(node.id).inserted, !node.isCollapsed else { continue }
            if let kids = children[node.id] { pending.append(contentsOf: kids.reversed()) }
        }
        return visible
    }

    // MARK: - Pure Tree Mutations

    private mutating func applySiblingOrder(_ siblings: [MindMapNodeModel]) {
        let orderById = Dictionary(siblings.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for i in nodes.indices { if let order = orderById[nodes[i].id] { nodes[i].sortOrder = order } }
    }

    @discardableResult
    public mutating func addChildTopic(
        to parentId: UUID, title: String = "Subtopic", noteText: String = "", colorHex: String? = nil,
        marker: MindMapMarker? = nil, labels: [String] = [], preferredSide: MindMapBranchSide = .auto,
        linkedNoteId: UUID? = nil, linkedStudyDocumentId: UUID? = nil, linkedStudyExcerptId: UUID? = nil,
        linkedBlockPageId: UUID? = nil, sourcePageIndex: Int? = nil, quoteText: String? = nil
    ) -> MindMapNodeModel {
        let resolvedParentId = nodes.contains(where: { $0.id == parentId }) ? parentId : rootNodeId
        if let pIdx = indexOfNode(id: resolvedParentId) { nodes[pIdx].isCollapsed = false }
        let now = Date()
        let child = MindMapNodeModel(
            id: UUID(), parentId: resolvedParentId, title: title, noteText: noteText, quoteText: quoteText,
            sourcePageIndex: sourcePageIndex, marker: marker, labels: labels, colorHex: colorHex, isCollapsed: false,
            sortOrder: (children(of: resolvedParentId).map(\.sortOrder).max() ?? -1) + 1, preferredSide: preferredSide,
            linkedNoteId: linkedNoteId, linkedStudyDocumentId: linkedStudyDocumentId, linkedStudyExcerptId: linkedStudyExcerptId,
            linkedBlockPageId: linkedBlockPageId, createdAt: now, updatedAt: now
        )
        nodes.append(child); nodeCount = nodes.count; updatedAt = now
        return child
    }

    @discardableResult
    public mutating func addSiblingTopic(after siblingId: UUID, title: String = "Main Topic", noteText: String = "") -> MindMapNodeModel {
        guard let target = node(id: siblingId), target.id != rootNodeId, let parentId = target.parentId else {
            return addChildTopic(to: rootNodeId, title: title, noteText: noteText)
        }
        var currentSiblings = children(of: parentId)
        let insertIdx = (currentSiblings.firstIndex(where: { $0.id == siblingId }).map { $0 + 1 }) ?? currentSiblings.count
        let now = Date()
        let newNode = MindMapNodeModel(
            id: UUID(), parentId: parentId, title: title, noteText: noteText, colorHex: target.colorHex,
            sortOrder: insertIdx, preferredSide: target.preferredSide, createdAt: now, updatedAt: now
        )
        currentSiblings.insert(newNode, at: insertIdx)
        nodes.append(newNode); applySiblingOrder(currentSiblings); nodeCount = nodes.count; updatedAt = now
        return newNode
    }

    @discardableResult
    public mutating func addFloatingTopic(title: String = "Floating Topic", at position: MindMapPoint = MindMapPoint(x: 360, y: -220)) -> MindMapNodeModel {
        let now = Date()
        let floating = MindMapNodeModel(
            id: UUID(), parentId: nil, title: title, sortOrder: (floatingTopics.map(\.sortOrder).max() ?? -1) + 1,
            floatingPosition: position, createdAt: now, updatedAt: now
        )
        nodes.append(floating); nodeCount = nodes.count; updatedAt = now
        return floating
    }

    @discardableResult
    public mutating func deleteSubtree(nodeId: UUID) -> Set<UUID> {
        guard nodeId != rootNodeId, nodes.contains(where: { $0.id == nodeId }) else { return [] }
        var removed = descendantIds(of: nodeId); removed.insert(nodeId)
        nodes.removeAll { removed.contains($0.id) }
        annotations.boundaries.removeAll { removed.contains($0.rootNodeId) && $0.nodeIds.allSatisfy(removed.contains) }
        for i in annotations.boundaries.indices { annotations.boundaries[i].nodeIds.removeAll(where: removed.contains) }
        annotations.summaries.removeAll { removed.contains($0.parentNodeId) }
        for i in annotations.summaries.indices { annotations.summaries[i].targetNodeIds.removeAll(where: removed.contains) }
        annotations.relationships.removeAll { removed.contains($0.sourceNodeId) || removed.contains($0.targetNodeId) }
        normalizeTreeInvariants(); updatedAt = Date()
        return removed
    }

    @discardableResult
    public mutating func reparentNode(
        nodeId: UUID, newParentId: UUID?, insertIndex: Int? = nil,
        preferredSide: MindMapBranchSide? = nil, floatingPosition: MindMapPoint? = nil
    ) -> Bool {
        guard nodeId != rootNodeId, let idx = indexOfNode(id: nodeId) else { return false }
        if let targetParent = newParentId {
            guard let parentIndex = indexOfNode(id: targetParent), !isAncestor(nodeId, of: targetParent) else { return false }
            nodes[parentIndex].isCollapsed = false
            var siblings = children(of: targetParent).filter { $0.id != nodeId }
            nodes[idx].parentId = targetParent; nodes[idx].floatingPosition = nil
            if let preferredSide { nodes[idx].preferredSide = preferredSide }
            siblings.insert(nodes[idx], at: max(0, min(insertIndex ?? siblings.count, siblings.count)))
            applySiblingOrder(siblings)
        } else {
            nodes[idx].parentId = nil; nodes[idx].floatingPosition = floatingPosition ?? MindMapPoint(x: 320, y: -180)
        }
        nodes[idx].updatedAt = Date(); normalizeTreeInvariants(); updatedAt = Date()
        return true
    }

    @discardableResult
    public mutating func indentNode(nodeId: UUID) -> Bool {
        guard nodeId != rootNodeId, let parentId = node(id: nodeId)?.parentId else { return false }
        let siblings = children(of: parentId)
        guard let myIndex = siblings.firstIndex(where: { $0.id == nodeId }), myIndex > 0 else { return false }
        return reparentNode(nodeId: nodeId, newParentId: siblings[myIndex - 1].id)
    }

    @discardableResult
    public mutating func outdentNode(nodeId: UUID) -> Bool {
        guard nodeId != rootNodeId, let parentId = node(id: nodeId)?.parentId, parentId != rootNodeId,
              let grandParentId = node(id: parentId)?.parentId else { return false }
        let grandChildren = children(of: grandParentId)
        let afterParentIdx = (grandChildren.firstIndex(where: { $0.id == parentId }).map { $0 + 1 }) ?? grandChildren.count
        return reparentNode(nodeId: nodeId, newParentId: grandParentId, insertIndex: afterParentIdx)
    }

    public mutating func toggleCollapse(nodeId: UUID) {
        guard nodeId != rootNodeId, let idx = indexOfNode(id: nodeId) else { return }
        guard !children(of: nodeId).isEmpty else { nodes[idx].isCollapsed = false; return }
        nodes[idx].isCollapsed.toggle(); updatedAt = Date()
    }

    @discardableResult
    public mutating func mergeNodes(primaryId: UUID, secondaryId: UUID) -> Bool {
        guard primaryId != secondaryId, secondaryId != rootNodeId, !isAncestor(secondaryId, of: primaryId),
              let primaryIdx = indexOfNode(id: primaryId), let secondary = node(id: secondaryId) else { return false }
        let secTitle = secondary.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secTitle.isEmpty { nodes[primaryIdx].title = "\(nodes[primaryIdx].displayTitle) · \(secTitle)" }
        if !secondary.noteText.isEmpty {
            nodes[primaryIdx].noteText = nodes[primaryIdx].noteText.isEmpty ? secondary.noteText : "\(nodes[primaryIdx].noteText)\n\n\(secondary.noteText)"
        }
        for label in secondary.labels where !nodes[primaryIdx].labels.contains(label) { nodes[primaryIdx].labels.append(label) }
        var nextOrd = (children(of: primaryId).map(\.sortOrder).max() ?? -1) + 1
        for child in children(of: secondaryId) {
            if let cIdx = indexOfNode(id: child.id) { nodes[cIdx].parentId = primaryId; nodes[cIdx].sortOrder = nextOrd; nextOrd += 1 }
        }
        nodes.removeAll { $0.id == secondaryId }
        normalizeTreeInvariants(); updatedAt = Date()
        return true
    }

    /// Repairs missing root, self-parents, cycles, dangling parent pointers, and keeps `nodeCount` exact.
    public mutating func normalizeTreeInvariants() {
        if nodes.isEmpty { nodes = [MindMapNodeModel(id: rootNodeId, title: title.isEmpty ? "Central Topic" : title)] }
        var seen = Set<UUID>()
        nodes.removeAll { !seen.insert($0.id).inserted }
        if !seen.contains(rootNodeId) { rootNodeId = (nodes.first { $0.parentId == nil } ?? nodes[0]).id }
        guard let root = indexOfNode(id: rootNodeId) else { return }
        nodes[root].parentId = nil; nodes[root].floatingPosition = nil; nodes[root].isCollapsed = false

        let children = nodes.indices.filter { $0 != root }
        for i in children {
            if let parent = nodes[i].parentId {
                if parent == nodes[i].id || !seen.contains(parent) { nodes[i].parentId = rootNodeId }
            } else if nodes[i].floatingPosition == nil { nodes[i].parentId = rootNodeId }
        }

        var siblings = Dictionary(grouping: children) { nodes[$0].parentId }
        var anchored = Array(repeating: false, count: nodes.count), pending = [root] + (siblings[nil] ?? [])
        func markDescendantsAnchored() {
            while let i = pending.popLast() {
                guard !anchored[i] else { continue }; anchored[i] = true
                if let kids = siblings[nodes[i].id] { pending.append(contentsOf: kids) }
            }
        }
        markDescendantsAnchored()

        var repairedCycle = false
        for i in children where !anchored[i] {
            nodes[i].parentId = rootNodeId; pending.append(i); markDescendantsAnchored(); repairedCycle = true
        }
        if repairedCycle { siblings = Dictionary(grouping: children) { nodes[$0].parentId } }

        for bucket in siblings.values {
            for (order, i) in bucket.sorted(by: { Self.orderBefore(nodes[$0], nodes[$1]) }).enumerated() where nodes[i].sortOrder != order {
                nodes[i].sortOrder = order
            }
        }
        nodeCount = nodes.count
    }
}
