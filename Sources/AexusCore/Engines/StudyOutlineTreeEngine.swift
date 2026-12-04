import Foundation

public struct StudyTreeNodeInput: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let parentId: UUID?
    public let title: String
    public let quoteText: String
    public let commentText: String
    public let pageIndex: Int
    public let colorHex: String
    public let tags: [String]
    public let sortOrder: Int
    public let isCollapsed: Bool
    public let hasSnapshot: Bool
    public let snapshotImagePath: String?
    public let clozeSource: String?

    public init(
        id: UUID,
        parentId: UUID?,
        title: String,
        quoteText: String,
        commentText: String,
        pageIndex: Int,
        colorHex: String,
        tags: [String],
        sortOrder: Int,
        isCollapsed: Bool,
        hasSnapshot: Bool = false,
        snapshotImagePath: String? = nil,
        clozeSource: String? = nil
    ) {
        self.id = id
        self.parentId = parentId
        self.title = title
        self.quoteText = quoteText
        self.commentText = commentText
        self.pageIndex = pageIndex
        self.colorHex = colorHex
        self.tags = tags
        self.sortOrder = sortOrder
        self.isCollapsed = isCollapsed
        self.hasSnapshot = hasSnapshot
        self.snapshotImagePath = snapshotImagePath
        self.clozeSource = clozeSource
    }
}

public extension StudyTreeNodeInput {
    init(excerpt: StudyExcerpt, clozeSource: String? = nil) {
        self.init(
            id: excerpt.id, parentId: excerpt.parentId, title: excerpt.cardTitle,
            quoteText: excerpt.quoteText, commentText: excerpt.commentText, pageIndex: excerpt.pageIndex,
            colorHex: excerpt.colorHex, tags: excerpt.tags, sortOrder: excerpt.sortOrder, isCollapsed: excerpt.isCollapsed,
            hasSnapshot: excerpt.kind == .rectSnapshot || excerpt.snapshotImagePath?.isEmpty == false,
            snapshotImagePath: excerpt.snapshotImagePath, clozeSource: clozeSource
        )
    }
}

public struct StudyFlatOutlineRow: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let node: StudyTreeNodeInput
    public let depth: Int
    public let hasChildren: Bool
    public let directChildCount: Int
    public let totalDescendantCount: Int
    public let siblingIndex: Int
    public let siblingCount: Int
    public let resolvedParentId: UUID?

    public var canIndent: Bool { siblingIndex > 0 }
    public var canOutdent: Bool { resolvedParentId != nil }
    public var canMoveUp: Bool { siblingIndex > 0 }
    public var canMoveDown: Bool { siblingIndex + 1 < siblingCount }
}

public enum StudyOutlineTreeEngine {
    /// Flattens an arbitrary set of tree nodes in O(N log N) time with cycle protection and ancestor-preserving filters.
    public static func buildFlatOutline(
        nodes: [StudyTreeNodeInput],
        searchQuery: String = "",
        colorHexFilter: String? = nil,
        tagFilter: String? = nil
    ) -> [StudyFlatOutlineRow] {
        guard !nodes.isEmpty else { return [] }

        var byId: [UUID: StudyTreeNodeInput] = [:]
        byId.reserveCapacity(nodes.count)
        for node in nodes {
            byId[node.id] = node
        }

        // Resolve valid parent pointers in O(N) using 3-color cycle detection (0=unvisited, 1=visiting, 2=safe, 3=cycle).
        var validParentById: [UUID: UUID?] = [:]
        validParentById.reserveCapacity(nodes.count)
        var visitState: [UUID: UInt8] = [:]
        visitState.reserveCapacity(nodes.count)

        for node in nodes {
            guard let pid = node.parentId, pid != node.id, byId[pid] != nil else {
                validParentById[node.id] = nil
                visitState[node.id] = 2
                continue
            }
            if visitState[node.id] != nil { continue }

            var path: [UUID] = []
            var cursor: UUID? = node.id
            var isCycle = false
            while let cur = cursor {
                if let state = visitState[cur] {
                    if state == 1 || state == 3 {
                        isCycle = true
                    }
                    break
                }
                visitState[cur] = 1
                path.append(cur)
                guard let nextPid = byId[cur]?.parentId, nextPid != cur, byId[nextPid] != nil else {
                    break
                }
                cursor = nextPid
            }

            if isCycle {
                for id in path {
                    visitState[id] = 3
                    validParentById[id] = nil
                }
            } else {
                for id in path {
                    visitState[id] = 2
                    let resolved = byId[id]?.parentId
                    validParentById[id] = (resolved != nil && resolved != id && byId[resolved!] != nil) ? resolved : nil
                }
            }
        }

        var childrenByParent: [UUID?: [StudyTreeNodeInput]] = [:]
        for node in nodes {
            let pid = validParentById[node.id] ?? nil
            childrenByParent[pid, default: []].append(node)
        }
        for key in childrenByParent.keys {
            childrenByParent[key]?.sort { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }

        // Precompute descendant counts
        var descendantCountById: [UUID: Int] = [:]
        func countDescendants(_ id: UUID, visiting: inout Set<UUID>) -> Int {
            if let cached = descendantCountById[id] { return cached }
            guard visiting.insert(id).inserted else { return 0 }
            let kids = childrenByParent[id] ?? []
            var total = kids.count
            for kid in kids {
                total += countDescendants(kid.id, visiting: &visiting)
            }
            visiting.remove(id)
            descendantCountById[id] = total
            return total
        }
        var countVisiting = Set<UUID>()
        for node in nodes {
            _ = countDescendants(node.id, visiting: &countVisiting)
        }

        let cleanQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedColor = colorHexFilter.map { StudyHighlightPalette.normalizedOutlineHex($0) }
        let cleanTag = tagFilter?.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines)).lowercased()
        let isFiltering = !cleanQuery.isEmpty || normalizedColor != nil || (cleanTag != nil && !cleanTag!.isEmpty)

        var visibleSubtreeIds = Set<UUID>()
        if isFiltering {
            var matchMemo: [UUID: Bool] = [:]
            var matchVisiting = Set<UUID>()

            func matchesSelf(_ node: StudyTreeNodeInput) -> Bool {
                if let normalizedColor {
                    let nodeHex = StudyHighlightPalette.normalizedOutlineHex(node.colorHex)
                    if nodeHex.caseInsensitiveCompare(normalizedColor) != .orderedSame {
                        return false
                    }
                }
                if let cleanTag, !cleanTag.isEmpty {
                    let hasTag = node.tags.contains { tag in
                        let lower = tag.lowercased()
                        return lower == cleanTag || lower.hasPrefix(cleanTag + "/")
                    }
                    if !hasTag { return false }
                }
                if !cleanQuery.isEmpty {
                    let matchedText = node.title.localizedCaseInsensitiveContains(cleanQuery)
                        || node.quoteText.localizedCaseInsensitiveContains(cleanQuery)
                        || node.commentText.localizedCaseInsensitiveContains(cleanQuery)
                        || node.tags.contains(where: { $0.localizedCaseInsensitiveContains(cleanQuery) })
                    if !matchedText {
                        return false
                    }
                }
                return true
            }

            func checkSubtree(_ id: UUID) -> Bool {
                if let cached = matchMemo[id] { return cached }
                guard matchVisiting.insert(id).inserted else { return false }
                var matched = byId[id].map(matchesSelf) ?? false
                for kid in childrenByParent[id] ?? [] {
                    if checkSubtree(kid.id) {
                        matched = true
                    }
                }
                matchVisiting.remove(id)
                matchMemo[id] = matched
                if matched { visibleSubtreeIds.insert(id) }
                return matched
            }

            for node in nodes {
                _ = checkSubtree(node.id)
            }
        }

        var rows: [StudyFlatOutlineRow] = []
        rows.reserveCapacity(nodes.count)
        var visited = Set<UUID>()

        func walk(parentId: UUID?, depth: Int) {
            let siblings = (childrenByParent[parentId] ?? []).filter {
                !isFiltering || visibleSubtreeIds.contains($0.id)
            }
            for (idx, item) in siblings.enumerated() {
                guard visited.insert(item.id).inserted else { continue }
                let allKids = childrenByParent[item.id] ?? []
                rows.append(
                    StudyFlatOutlineRow(
                        id: item.id,
                        node: item,
                        depth: depth,
                        hasChildren: !allKids.isEmpty,
                        directChildCount: allKids.count,
                        totalDescendantCount: descendantCountById[item.id, default: 0],
                        siblingIndex: idx,
                        siblingCount: siblings.count,
                        resolvedParentId: parentId
                    )
                )
                if !item.isCollapsed || isFiltering {
                    walk(parentId: item.id, depth: depth + 1)
                }
            }
        }

        walk(parentId: nil, depth: 0)
        return rows
    }

    public static func isDescendantOrSelf(
        candidateId: UUID,
        ancestorId: UUID,
        parentById: [UUID: UUID?]
    ) -> Bool {
        var current: UUID? = candidateId
        var seen = Set<UUID>()
        while let id = current, seen.insert(id).inserted {
            if id == ancestorId { return true }
            current = parentById[id] ?? nil
        }
        return false
    }

    public static func collectSubtreeIds(rootIds: [UUID], childrenByParent: [UUID?: [UUID]]) -> [UUID] {
        var result: [UUID] = []
        var visited = Set<UUID>()
        func visit(_ id: UUID) {
            guard visited.insert(id).inserted else { return }
            result.append(id)
            for child in childrenByParent[id] ?? [] {
                visit(child)
            }
        }
        for id in rootIds {
            visit(id)
        }
        return result
    }
}
