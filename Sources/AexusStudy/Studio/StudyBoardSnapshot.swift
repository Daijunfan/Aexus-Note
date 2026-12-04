import Foundation
import CoreGraphics

/// Immutable derived content shared by every consumer in one board render.
final class StudyBoardSnapshot: Sendable {
    let filteredNodes: [StudyTreeNodeInput]
    let layout: StudyBoardLayoutResult
    private let bounds: Bounds?

    private struct Bounds: Sendable {
        let minX: CGFloat
        let minY: CGFloat
        let maxX: CGFloat
        let maxY: CGFloat
    }

    struct Fit: Equatable, Sendable {
        /// Pan uses this unrounded value; the view retains its existing zoom rounding.
        let zoom: CGFloat
        let pan: CGSize
    }

    init(filteredNodes: [StudyTreeNodeInput]) {
        self.filteredNodes = filteredNodes
        let layout = StudyBoardLayoutEngine.computeLayout(nodes: filteredNodes)
        self.layout = layout
        if layout.placements.isEmpty {
            bounds = nil
        } else {
            var minX = CGFloat.infinity
            var minY = CGFloat.infinity
            var maxX = -CGFloat.infinity
            var maxY = -CGFloat.infinity
            for placement in layout.placements {
                minX = min(minX, placement.frame.minX)
                minY = min(minY, placement.frame.minY)
                maxX = max(maxX, placement.frame.maxX)
                maxY = max(maxY, placement.frame.maxY)
            }
            bounds = Bounds(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
        }
    }

    func fit(in viewport: CGSize) -> Fit? {
        guard let bounds, viewport.width > 40, viewport.height > 40 else { return nil }
        let contentW = max(1, bounds.maxX - bounds.minX)
        let contentH = max(1, bounds.maxY - bounds.minY)
        let horizontalInset: CGFloat = viewport.width < 360 ? 24 : 52
        let topInset: CGFloat = 56
        let bottomInset: CGFloat = 56
        let availW = max(120, viewport.width - horizontalInset)
        let availH = max(120, viewport.height - topInset - bottomInset)
        let targetZoom = min(1.0, max(0.20, min(availW / contentW, availH / contentH)))

        let contentMidX = (bounds.minX + bounds.maxX) * 0.5
        let contentMidY = (bounds.minY + bounds.maxY) * 0.5
        let centerY = topInset + availH * 0.5
        return Fit(
            zoom: targetZoom,
            pan: CGSize(
                width: viewport.width * 0.5 - contentMidX * targetZoom,
                height: centerY - contentMidY * targetZoom
            )
        )
    }
}

/// A single-entry memoizer owned by a board's State, with no publication or global lifetime.
final class StudyBoardSnapshotCache {
    private struct Entry {
        let nodes: [StudyTreeNodeInput]
        let query: String
        let color: String?
        let snapshot: StudyBoardSnapshot
    }

    private var entry: Entry?

    func resolve(
        nodes: [StudyTreeNodeInput],
        searchQuery: String,
        colorFilterHex: String?
    ) -> StudyBoardSnapshot {
        if let entry,
           entry.query == searchQuery,
           entry.color == colorFilterHex,
           entry.nodes == nodes {
            return entry.snapshot
        }
        let filtered = Self.filter(nodes, searchQuery: searchQuery, colorFilterHex: colorFilterHex)
        let snapshot = StudyBoardSnapshot(filteredNodes: filtered)
        entry = Entry(nodes: nodes, query: searchQuery, color: colorFilterHex, snapshot: snapshot)
        return snapshot
    }

    private static func filter(
        _ nodes: [StudyTreeNodeInput],
        searchQuery: String,
        colorFilterHex: String?
    ) -> [StudyTreeNodeInput] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty || colorFilterHex != nil else { return nodes }

        let existingIds = Set(nodes.map(\.id))
        let matched = nodes.filter { item in
            let colorPass: Bool = {
                guard let colorFilterHex else { return true }
                return StudyDesignTokens.normalizedHighlightHex(item.colorHex)
                    .caseInsensitiveCompare(colorFilterHex) == .orderedSame
            }()
            guard colorPass else { return false }
            guard !q.isEmpty else { return true }
            return item.title.lowercased().contains(q)
                || item.quoteText.lowercased().contains(q)
                || item.commentText.lowercased().contains(q)
                || item.tags.contains(where: { $0.lowercased().contains(q) })
        }
        let allowedIds = Set(matched.map(\.id))
        return matched.map { node in
            if let pid = node.parentId, !allowedIds.contains(pid) || !existingIds.contains(pid) {
                return StudyTreeNodeInput(
                    id: node.id,
                    parentId: nil,
                    title: node.title,
                    quoteText: node.quoteText,
                    commentText: node.commentText,
                    pageIndex: node.pageIndex,
                    colorHex: node.colorHex,
                    tags: node.tags,
                    sortOrder: node.sortOrder,
                    isCollapsed: node.isCollapsed,
                    hasSnapshot: node.hasSnapshot,
                    snapshotImagePath: node.snapshotImagePath,
                    clozeSource: node.clozeSource
                )
            }
            return node
        }
    }
}
