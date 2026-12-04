import Foundation
import CoreGraphics

// MARK: - Public DSL Models & Diagnostics

public enum CanvasDSLKind: String, Codable, CaseIterable, Hashable, Sendable {
    case mindmap
    case diagram
}

public enum CanvasDSLDirection: String, Codable, CaseIterable, Hashable, Sendable {
    case LR
    case TB
    case RL
    case BT
}

public enum CanvasDSLDiagnosticSeverity: String, Codable, Hashable, Sendable {
    case error
    case warning
}

public struct CanvasDSLDiagnostic: Error, Codable, Equatable, Hashable, Sendable, LocalizedError {
    public let line: Int        // 1-based
    public let column: Int      // 1-based
    public let severity: CanvasDSLDiagnosticSeverity
    public let message: String

    public init(
        line: Int,
        column: Int,
        severity: CanvasDSLDiagnosticSeverity = .error,
        message: String
    ) {
        self.line = max(1, line)
        self.column = max(1, column)
        self.severity = severity
        self.message = message
    }

    public var errorDescription: String? {
        "line \(line):\(column) [\(severity.rawValue)] \(message)"
    }
}

extension Array: @retroactive Error where Element == CanvasDSLDiagnostic {}

public struct CanvasDSLRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double = 180, height: Double = 64) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.width = width.isFinite && width > 0 ? width : 180
        self.height = height.isFinite && height > 0 ? height : 64
    }
}

public struct CanvasDSLTaskSchedule: Codable, Equatable, Hashable, Sendable {
    public var startDateISO: String?
    public var endDateISO: String?
    public var progress: Int?
    public var assignee: String?
    public var isMilestone: Bool

    public init(
        startDateISO: String? = nil,
        endDateISO: String? = nil,
        progress: Int? = nil,
        assignee: String? = nil,
        isMilestone: Bool = false
    ) {
        self.startDateISO = startDateISO
        self.endDateISO = endDateISO
        self.progress = progress.map { max(0, min(100, $0)) }
        self.assignee = assignee
        self.isMilestone = isMilestone
    }
}

public struct CanvasDSLNode: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    /// Draw.io's page-local cell ID when it differs from the DSL identifier.
    public var cellId: String?
    public var parentId: String?
    public var title: String
    public var noteText: String
    public var quoteText: String?
    public var sourcePageIndex: Int?
    public var shape: String?
    public var colorHex: String?
    public var fillHex: String?
    public var strokeHex: String?
    public var fontColorHex: String?
    public var marker: MindMapMarker?
    public var stickerRaw: String?
    public var labels: [String]
    public var hyperlinkURL: String?
    public var equationLatex: String?
    public var calloutText: String?
    public var isCollapsed: Bool
    public var isFloating: Bool
    public var preferredSide: MindMapBranchSide
    public var schedule: CanvasDSLTaskSchedule?
    public var frame: CanvasDSLRect?
    public var styleRaw: String?
    public var linkedNoteId: UUID?
    public var linkedNoteTitle: String?
    public var linkedStudyDocumentId: UUID?
    public var linkedStudyExcerptId: UUID?
    public var linkedBlockPageId: UUID?
    public var pageId: String?
    public var children: [CanvasDSLNode]

    public init(
        id: String,
        parentId: String? = nil,
        title: String,
        noteText: String = "",
        quoteText: String? = nil,
        sourcePageIndex: Int? = nil,
        shape: String? = nil,
        colorHex: String? = nil,
        fillHex: String? = nil,
        strokeHex: String? = nil,
        fontColorHex: String? = nil,
        marker: MindMapMarker? = nil,
        stickerRaw: String? = nil,
        labels: [String] = [],
        hyperlinkURL: String? = nil,
        equationLatex: String? = nil,
        calloutText: String? = nil,
        isCollapsed: Bool = false,
        isFloating: Bool = false,
        preferredSide: MindMapBranchSide = .auto,
        schedule: CanvasDSLTaskSchedule? = nil,
        frame: CanvasDSLRect? = nil,
        styleRaw: String? = nil,
        linkedNoteId: UUID? = nil,
        linkedNoteTitle: String? = nil,
        linkedStudyDocumentId: UUID? = nil,
        linkedStudyExcerptId: UUID? = nil,
        linkedBlockPageId: UUID? = nil,
        pageId: String? = nil,
        cellId: String? = nil,
        children: [CanvasDSLNode] = []
    ) {
        self.id = id
        self.parentId = parentId
        self.title = title
        self.noteText = noteText
        self.quoteText = quoteText
        self.sourcePageIndex = sourcePageIndex
        self.shape = shape
        self.colorHex = colorHex
        self.fillHex = fillHex
        self.strokeHex = strokeHex
        self.fontColorHex = fontColorHex
        self.marker = marker
        self.stickerRaw = stickerRaw
        self.labels = labels
        self.hyperlinkURL = hyperlinkURL
        self.equationLatex = equationLatex
        self.calloutText = calloutText
        self.isCollapsed = isCollapsed
        self.isFloating = isFloating
        self.preferredSide = preferredSide
        self.schedule = schedule
        self.frame = frame
        self.styleRaw = styleRaw
        self.linkedNoteId = linkedNoteId
        self.linkedNoteTitle = linkedNoteTitle
        self.linkedStudyDocumentId = linkedStudyDocumentId
        self.linkedStudyExcerptId = linkedStudyExcerptId
        self.linkedBlockPageId = linkedBlockPageId
        self.pageId = pageId
        self.cellId = cellId
        self.children = children
    }
}

public struct CanvasDSLGroup: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var cellId: String?
    public var parentGroupId: String?
    public var label: String
    public var frame: CanvasDSLRect?
    public var fillHex: String?
    public var strokeHex: String?
    public var styleRaw: String?
    public var pageId: String?

    public init(
        id: String,
        parentGroupId: String? = nil,
        label: String,
        frame: CanvasDSLRect? = nil,
        fillHex: String? = nil,
        strokeHex: String? = nil,
        styleRaw: String? = nil,
        pageId: String? = nil,
        cellId: String? = nil
    ) {
        self.id = id
        self.parentGroupId = parentGroupId
        self.label = label
        self.frame = frame
        self.fillHex = fillHex
        self.strokeHex = strokeHex
        self.styleRaw = styleRaw
        self.pageId = pageId
        self.cellId = cellId
    }
}

public struct CanvasDSLEdge: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var cellId: String?
    public var sourceId: String
    public var targetId: String
    public var label: String
    public var colorHex: String?
    public var isDashed: Bool
    public var arrow: String?
    public var bendX: Double?
    public var bendY: Double?
    public var styleRaw: String?
    public var pageId: String?

    public init(
        id: String,
        sourceId: String,
        targetId: String,
        label: String = "",
        colorHex: String? = nil,
        isDashed: Bool = false,
        arrow: String? = nil,
        bendX: Double? = nil,
        bendY: Double? = nil,
        styleRaw: String? = nil,
        pageId: String? = nil,
        cellId: String? = nil
    ) {
        self.id = id
        self.sourceId = sourceId
        self.targetId = targetId
        self.label = label
        self.colorHex = colorHex
        self.isDashed = isDashed
        self.arrow = arrow
        self.bendX = bendX
        self.bendY = bendY
        self.styleRaw = styleRaw
        self.pageId = pageId
        self.cellId = cellId
    }
}

public struct CanvasDSLBoundary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var rootNodeId: String
    public var nodeIds: [String]
    public var title: String
    public var colorHex: String
    public var isDashed: Bool

    public init(
        id: String,
        rootNodeId: String,
        nodeIds: [String] = [],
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

public struct CanvasDSLSummary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var parentNodeId: String
    public var targetNodeIds: [String]
    public var title: String
    public var colorHex: String

    public init(
        id: String,
        parentNodeId: String,
        targetNodeIds: [String] = [],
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

public struct CanvasDSLDocument: Codable, Equatable, Hashable, Sendable {
    public var version: Int
    public var kind: CanvasDSLKind
    public var title: String
    public var direction: CanvasDSLDirection
    public var structure: MindMapStructure
    public var themeId: String
    public var lineStyleRaw: String
    public var branchColorModeRaw: String
    public var numberingStyleRaw: String
    public var nodes: [CanvasDSLNode]
    public var groups: [CanvasDSLGroup]
    public var edges: [CanvasDSLEdge]
    public var boundaries: [CanvasDSLBoundary]
    public var summaries: [CanvasDSLSummary]
    public var pages: [DrawioPageSummary]
    public var linkedNoteId: UUID?
    public var linkedStudyDocId: UUID?

    public init(
        version: Int = 1,
        kind: CanvasDSLKind,
        title: String = "Untitled Canvas",
        direction: CanvasDSLDirection = .LR,
        structure: MindMapStructure = .mindMap,
        themeId: String = "classicPaper",
        lineStyleRaw: String = "tapered",
        branchColorModeRaw: String = "rainbow",
        numberingStyleRaw: String = "none",
        nodes: [CanvasDSLNode] = [],
        groups: [CanvasDSLGroup] = [],
        edges: [CanvasDSLEdge] = [],
        boundaries: [CanvasDSLBoundary] = [],
        summaries: [CanvasDSLSummary] = [],
        pages: [DrawioPageSummary] = [DrawioPageSummary(id: "page-1", name: "Page-1", index: 0)],
        linkedNoteId: UUID? = nil,
        linkedStudyDocId: UUID? = nil
    ) {
        self.version = version
        self.kind = kind
        self.title = title
        self.direction = direction
        self.structure = structure
        self.themeId = themeId
        self.lineStyleRaw = lineStyleRaw
        self.branchColorModeRaw = branchColorModeRaw
        self.numberingStyleRaw = numberingStyleRaw
        self.nodes = nodes
        self.groups = groups
        self.edges = edges
        self.boundaries = boundaries
        self.summaries = summaries
        self.pages = pages.isEmpty ? [DrawioPageSummary(id: "page-1", name: "Page-1", index: 0)] : pages
        self.linkedNoteId = linkedNoteId
        self.linkedStudyDocId = linkedStudyDocId
    }
}

public struct CanvasDSLDiff: Codable, Equatable, Sendable {
    public var headerChanges: [String]
    public var addedNodeIds: [String]
    public var removedNodeIds: [String]
    public var modifiedNodeIds: [String]
    public var addedGroupIds: [String]
    public var removedGroupIds: [String]
    public var modifiedGroupIds: [String]
    public var addedEdgeIds: [String]
    public var removedEdgeIds: [String]
    public var modifiedEdgeIds: [String]
    public var annotationChanges: [String]

    public var isEmpty: Bool {
        headerChanges.isEmpty &&
        addedNodeIds.isEmpty && removedNodeIds.isEmpty && modifiedNodeIds.isEmpty &&
        addedGroupIds.isEmpty && removedGroupIds.isEmpty && modifiedGroupIds.isEmpty &&
        addedEdgeIds.isEmpty && removedEdgeIds.isEmpty && modifiedEdgeIds.isEmpty &&
        annotationChanges.isEmpty
    }

    public func summaryText() -> String {
        if isEmpty { return "No structural differences." }
        var lines: [String] = []
        for change in headerChanges { lines.append("~ header: \(change)") }
        for id in addedNodeIds { lines.append("+ node: \(id)") }
        for id in removedNodeIds { lines.append("- node: \(id)") }
        for id in modifiedNodeIds { lines.append("~ node: \(id)") }
        for id in addedGroupIds { lines.append("+ group: \(id)") }
        for id in removedGroupIds { lines.append("- group: \(id)") }
        for id in modifiedGroupIds { lines.append("~ group: \(id)") }
        for id in addedEdgeIds { lines.append("+ edge: \(id)") }
        for id in removedEdgeIds { lines.append("- edge: \(id)") }
        for id in modifiedEdgeIds { lines.append("~ edge: \(id)") }
        for change in annotationChanges { lines.append("~ annotation: \(change)") }
        return lines.joined(separator: "\n")
    }
}

public enum CanvasDSLBuiltInTemplate: String, CaseIterable, Identifiable, Sendable {
    case architecture
    case flowchart
    case productMindmap = "product-mindmap"
    case studyTree = "study-tree"
    case sequence
    case erd
    case swot
    case okr
    case roadmap

    public var id: String { rawValue }

    public var kind: CanvasDSLKind {
        switch self {
        case .architecture, .flowchart, .sequence, .erd:
            return .diagram
        case .productMindmap, .studyTree, .swot, .okr, .roadmap:
            return .mindmap
        }
    }

    public var description: String {
        switch self {
        case .architecture: return "Layered system architecture with core, storage, and client groups"
        case .flowchart: return "Decision flowchart with validation, processing, and error paths"
        case .productMindmap: return "Product strategy mind map with boundaries, summaries, and cross-links"
        case .studyTree: return "Academic study outline tree with quotes, methodology, and open questions"
        case .sequence: return "Multi-actor request/response service sequence diagram"
        case .erd: return "Entity-relationship schema diagram with foreign-key edges"
        case .swot: return "SWOT strategic analysis mind map"
        case .okr: return "Objectives & Key Results tree with progress schedules"
        case .roadmap: return "Quarterly milestone roadmap with timeline dates and progress"
        }
    }
}
