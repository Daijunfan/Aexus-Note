import Foundation
import CoreGraphics
import SwiftUI
import AexusCore

// MARK: - Xmind Canvas View Mode, Visual Styles, Shapes, Markers & Annotations

/// Primary top-level view mode matching Xmind's Map vs Outliner workflow.
public enum XmindCanvasViewMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case map
    case outline

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .map: return "Map"
        case .outline: return "Outliner"
        }
    }

    public var systemImage: String {
        switch self {
        case .map: return "point.3.connected.trianglepath.dotted"
        case .outline: return "list.bullet.indent"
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

    public init(
        id: UUID = UUID(),
        rootNodeId: UUID,
        title: String = "Boundary",
        colorHex: String = "#3B82F6",
        isDashed: Bool = true
    ) {
        self.id = id
        self.rootNodeId = rootNodeId
        self.title = title
        self.colorHex = colorHex
        self.isDashed = isDashed
    }
}

/// Xmind Summary (概要): draws a signature curly brace `{` / `}` spanning a parent topic's visible children with a summary label pill.
public struct XmindSummary: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public let parentNodeId: UUID
    public var title: String
    public var colorHex: String

    public init(
        id: UUID = UUID(),
        parentNodeId: UUID,
        title: String = "Summary",
        colorHex: String = "#8B5CF6"
    ) {
        self.id = id
        self.parentNodeId = parentNodeId
        self.title = title
        self.colorHex = colorHex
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

    public init(
        id: UUID = UUID(),
        sourceNodeId: UUID,
        targetNodeId: UUID,
        label: String = "Related",
        colorHex: String = "#F97316",
        bendOffsetX: Double = 0,
        bendOffsetY: Double = -64
    ) {
        self.id = id
        self.sourceNodeId = sourceNodeId
        self.targetNodeId = targetNodeId
        self.label = label
        self.colorHex = colorHex
        self.bendOffsetX = bendOffsetX
        self.bendOffsetY = bendOffsetY
    }

    public var bendOffset: CGSize {
        get { CGSize(width: bendOffsetX, height: bendOffsetY) }
        set {
            bendOffsetX = Double(newValue.width)
            bendOffsetY = Double(newValue.height)
        }
    }
}

// MARK: - Curated Xmind Color Themes

/// Curated Xmind-grade color themes covering luminous editorial paper palettes and rich dark studio palettes.
public enum XmindColorTheme: String, CaseIterable, Hashable, Sendable, Identifiable {
    case rainbow
    case dawnPaper
    case oceanBreeze
    case botanicalSage
    case sunsetCoral
    case minimalMono
    case midnightAurora
    case obsidianStudio

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rainbow: return "Xmind Rainbow"
        case .dawnPaper: return "Dawn Paper"
        case .oceanBreeze: return "Ocean Breeze"
        case .botanicalSage: return "Botanical Sage"
        case .sunsetCoral: return "Sunset Coral"
        case .minimalMono: return "Minimal Ink"
        case .midnightAurora: return "Midnight Aurora"
        case .obsidianStudio: return "Obsidian Gold"
        }
    }

    public var isDark: Bool {
        switch self {
        case .midnightAurora, .obsidianStudio: return true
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
        case .midnightAurora: return "#0D1321"
        case .obsidianStudio: return "#14161A"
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
        case .midnightAurora: return "#121A2C"
        case .obsidianStudio: return "#1B1E24"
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
        case .midnightAurora: return "#162036"
        case .obsidianStudio: return "#1E222B"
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
        case .midnightAurora: return "#4F46E5"
        case .obsidianStudio: return "#D97706"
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
        case .midnightAurora: return "#7C3AED"
        case .obsidianStudio: return "#F59E0B"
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
        case .midnightAurora:
            return ["#38BDF8", "#34D399", "#A78BFA", "#FB7185", "#FBBF24", "#22D3EE"]
        case .obsidianStudio:
            return ["#F59E0B", "#60A5FA", "#34D399", "#C084FC", "#F472B6", "#2DD4BF"]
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
        public var siblingOrderByNodeId: [UUID: Int]
        public var boundaries: [XmindBoundary]
        public var summaries: [XmindSummary]
        public var relationships: [XmindRelationship]

        public init(
            customColorByNodeId: [UUID: String] = [:],
            markerByNodeId: [UUID: XmindTopicMarker] = [:],
            shapeByNodeId: [UUID: XmindTopicShape] = [:],
            siblingOrderByNodeId: [UUID: Int] = [:],
            boundaries: [XmindBoundary] = [],
            summaries: [XmindSummary] = [],
            relationships: [XmindRelationship] = []
        ) {
            self.customColorByNodeId = customColorByNodeId
            self.markerByNodeId = markerByNodeId
            self.shapeByNodeId = shapeByNodeId
            self.siblingOrderByNodeId = siblingOrderByNodeId
            self.boundaries = boundaries
            self.summaries = summaries
            self.relationships = relationships
        }
    }

    @Published public private(set) var customColorByNodeId: [UUID: String] = [:]
    @Published public private(set) var markerByNodeId: [UUID: XmindTopicMarker] = [:]
    @Published public private(set) var shapeByNodeId: [UUID: XmindTopicShape] = [:]
    @Published public private(set) var siblingOrderByNodeId: [UUID: Int] = [:]
    @Published public private(set) var boundaries: [XmindBoundary] = []
    @Published public private(set) var summaries: [XmindSummary] = []
    @Published public private(set) var relationships: [XmindRelationship] = []

    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private let maxHistory = 40

    private let colorKey: String
    private let markerKey: String
    private let shapeKey: String
    private let orderKey: String
    private let boundaryKey: String
    private let summaryKey: String
    private let relationshipKey: String
    private let defaults: UserDefaults

    public init(
        defaults: UserDefaults = .standard,
        colorKey: String = "aexus.xmind.nodeCustomColors",
        markerKey: String = "aexus.xmind.nodeMarkers",
        shapeKey: String = "aexus.xmind.nodeShapes",
        orderKey: String = "aexus.xmind.siblingOrders",
        boundaryKey: String = "aexus.xmind.boundaries",
        summaryKey: String = "aexus.xmind.summaries",
        relationshipKey: String = "aexus.xmind.relationships"
    ) {
        self.defaults = defaults
        self.colorKey = colorKey
        self.markerKey = markerKey
        self.shapeKey = shapeKey
        self.orderKey = orderKey
        self.boundaryKey = boundaryKey
        self.summaryKey = summaryKey
        self.relationshipKey = relationshipKey
        load()
    }

    public var currentSnapshot: Snapshot {
        Snapshot(
            customColorByNodeId: customColorByNodeId,
            markerByNodeId: markerByNodeId,
            shapeByNodeId: shapeByNodeId,
            siblingOrderByNodeId: siblingOrderByNodeId,
            boundaries: boundaries,
            summaries: summaries,
            relationships: relationships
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
        siblingOrderByNodeId = snap.siblingOrderByNodeId
        boundaries = snap.boundaries
        summaries = snap.summaries
        relationships = snap.relationships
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

    public func boundary(for rootNodeId: UUID) -> XmindBoundary? {
        boundaries.first(where: { $0.rootNodeId == rootNodeId })
    }

    public func toggleBoundary(for rootNodeId: UUID, defaultTitle: String = "Group", colorHex: String) {
        recordUndoSnapshot()
        if let idx = boundaries.firstIndex(where: { $0.rootNodeId == rootNodeId }) {
            boundaries.remove(at: idx)
        } else {
            boundaries.append(XmindBoundary(rootNodeId: rootNodeId, title: defaultTitle, colorHex: colorHex, isDashed: true))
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

    public func summary(for parentNodeId: UUID) -> XmindSummary? {
        summaries.first(where: { $0.parentNodeId == parentNodeId })
    }

    public func toggleSummary(for parentNodeId: UUID, defaultTitle: String = "Summary", colorHex: String) {
        recordUndoSnapshot()
        if let idx = summaries.firstIndex(where: { $0.parentNodeId == parentNodeId }) {
            summaries.remove(at: idx)
        } else {
            summaries.append(XmindSummary(parentNodeId: parentNodeId, title: defaultTitle, colorHex: colorHex))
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

    @discardableResult
    public func addRelationship(
        from sourceId: UUID,
        to targetId: UUID,
        label: String = "Related",
        colorHex: String = "#F97316"
    ) -> XmindRelationship? {
        guard sourceId != targetId else { return nil }
        if let existing = relationships.first(where: { $0.sourceNodeId == sourceId && $0.targetNodeId == targetId }) {
            return existing
        }
        recordUndoSnapshot()
        let rel = XmindRelationship(sourceNodeId: sourceId, targetNodeId: targetId, label: label, colorHex: colorHex)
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

    public func removeRelationship(id: UUID) {
        guard let idx = relationships.firstIndex(where: { $0.id == id }) else { return }
        recordUndoSnapshot()
        relationships.remove(at: idx)
        saveRelationships()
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
    }

    private func saveAll() {
        saveColors()
        saveMarkers()
        saveShapes()
        saveOrders()
        saveBoundaries()
        saveSummaries()
        saveRelationships()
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
}
