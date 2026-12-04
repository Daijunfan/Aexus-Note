import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    // MARK: - Internal Layout & Helpers

    // Requires layout output; repeated page IDs are the only source of repeated flat nodes.
    static func resolvedDiagramNodes(_ laidOut: CanvasDSLDocument) -> [CanvasDSLNode] {
        guard laidOut.pages.count > 1 else { return laidOut.nodes }
        var seenPageIds = Set<String>()
        for page in laidOut.pages {
            if !seenPageIds.insert(page.id).inserted {
                return flattenNodesPreservingOrder(laidOut.nodes)
            }
        }
        return laidOut.nodes
    }

    static func resolveDiagramLayout(
        _ doc: CanvasDSLDocument,
        rankEdges: Set<String>? = nil
    ) -> CanvasDSLDocument {
        var copy = doc
        let flat = flattenNodesPreservingOrder(copy.nodes)
        let pages = copy.pages.isEmpty ? [DrawioPageSummary(id: "page-1", name: copy.title, index: 0)] : copy.pages

        var updatedNodes: [CanvasDSLNode] = []
        var updatedGroups: [CanvasDSLGroup] = []

        for page in pages {
            let defaultPageId = pages.first?.id ?? "page-1"
            let pageNodes = flat.filter { ($0.pageId ?? defaultPageId) == page.id }
            let pageGroups = copy.groups.filter { ($0.pageId ?? defaultPageId) == page.id }
            let pageEdges = copy.edges.filter { ($0.pageId ?? defaultPageId) == page.id }

            let validGroupIds = Set(pageGroups.map(\.id))
            let groupById = Dictionary(pageGroups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

            let anyMissingNodeFrame = pageNodes.contains { $0.frame == nil }
            let anyMissingGroupFrame = pageGroups.contains { $0.frame == nil }

            guard anyMissingNodeFrame || anyMissingGroupFrame else {
                updatedNodes.append(contentsOf: pageNodes)
                updatedGroups.append(contentsOf: pageGroups)
                continue
            }

            func hasAllAncestorsExplicitFrame(_ groupId: String?) -> Bool {
                var cur = groupId
                var visited = Set<String>()
                while let gid = cur, validGroupIds.contains(gid), visited.insert(gid).inserted {
                    guard let grp = groupById[gid], grp.frame != nil else { return false }
                    cur = grp.parentGroupId
                }
                return true
            }

            // Nodes inside an explicit-frame group hierarchy (all ancestors have explicit frames)
            // receive simple local relative slots if their own frame == nil.
            var explicitGroupAutoSlotCount: [String: Int] = [:]
            var explicitGroupChildAutoFrame: [String: CanvasDSLRect] = [:]

            // Nodes that are top-level or inside an auto-frame group get rank-laid-out in global coords.
            var autoGlobalNodes: [String: CanvasDSLRect] = [:]
            var needsGlobalRankLayout = false
            for n in pageNodes where n.frame == nil {
                if let pid = n.parentId, validGroupIds.contains(pid), hasAllAncestorsExplicitFrame(pid) {
                    let slot = explicitGroupAutoSlotCount[pid, default: 0]
                    explicitGroupAutoSlotCount[pid, default: 0] += 1
                    let w = max(140.0, min(260.0, Double(n.title.count) * 9.0 + 48.0))
                    let h = n.shape == "diamond" ? 80.0 : 64.0
                    explicitGroupChildAutoFrame[n.id] = CanvasDSLRect(x: 24.0, y: 44.0 + Double(slot) * (h + 24.0), width: w, height: h)
                } else {
                    needsGlobalRankLayout = true
                }
            }

            if needsGlobalRankLayout && !pageNodes.isEmpty {
                let ids = Set(pageNodes.map(\.id))
                var inDeg: [String: Int] = Dictionary(pageNodes.map { ($0.id, 0) }, uniquingKeysWith: { first, _ in first })
                var out: [String: [String]] = [:]
                for e in pageEdges where (rankEdges?.contains(e.id) ?? true)
                    && ids.contains(e.sourceId) && ids.contains(e.targetId) && e.sourceId != e.targetId {
                    out[e.sourceId, default: []].append(e.targetId)
                    inDeg[e.targetId, default: 0] += 1
                }

                var rank: [String: Int] = [:]
                var queue = pageNodes.filter { (inDeg[$0.id] ?? 0) == 0 }.map(\.id)
                if queue.isEmpty, let first = pageNodes.first {
                    queue.append(first.id)
                }
                var visited = Set<String>()
                var nextIndex = 0
                while nextIndex < queue.count {
                    let cur = queue[nextIndex]
                    nextIndex += 1
                    guard visited.insert(cur).inserted else { continue }
                    let r = rank[cur] ?? 0
                    rank[cur] = r
                    for nxt in out[cur] ?? [] {
                        if !visited.contains(nxt) {
                            rank[nxt] = max(rank[nxt] ?? 0, r + 1)
                        }
                        inDeg[nxt, default: 1] -= 1
                        if (inDeg[nxt] ?? 0) <= 0 && !visited.contains(nxt) {
                            queue.append(nxt)
                        }
                    }
                }
                for n in pageNodes where rank[n.id] == nil {
                    rank[n.id] = 0
                }

                var buckets: [Int: [CanvasDSLNode]] = [:]
                for n in pageNodes {
                    buckets[rank[n.id] ?? 0, default: []].append(n)
                }

                let compactTree = rankEdges != nil
                let hGap = 90.0
                let vGap = compactTree ? 16.0 : 48.0
                let baseX = 80.0
                let baseY = 80.0
                let sortedRanks = buckets.keys.sorted()

                for (rankIdx, rKey) in sortedRanks.enumerated() {
                    let colNodes = buckets[rKey] ?? []
                    var slotOffset = 0.0
                    for (slotIdx, node) in colNodes.enumerated()
                    where node.frame == nil && explicitGroupChildAutoFrame[node.id] == nil {
                        let w = max(140.0, min(260.0, Double(node.title.count) * 9.0 + 48.0))
                        let tall = node.shape == "diamond" || node.equationLatex != nil
                        let h = compactTree ? (tall ? 72.0 : 54.0) : (node.shape == "diamond" ? 80.0 : 64.0)
                        let x: Double
                        let y: Double
                        switch copy.direction {
                        case .LR:
                            x = baseX + Double(rankIdx) * (220.0 + hGap)
                            y = baseY + (compactTree ? slotOffset : Double(slotIdx) * (h + vGap))
                            slotOffset += h + vGap
                        case .RL:
                            x = baseX + Double(max(0, sortedRanks.count - 1 - rankIdx)) * (220.0 + hGap)
                            y = baseY + (compactTree ? slotOffset : Double(slotIdx) * (h + vGap))
                            slotOffset += h + vGap
                        case .TB:
                            x = baseX + (compactTree ? slotOffset : Double(slotIdx) * (220.0 + 48.0))
                            y = baseY + Double(rankIdx) * (compactTree ? 130.0 : h + 72.0)
                            slotOffset += w + 32.0
                        case .BT:
                            x = baseX + (compactTree ? slotOffset : Double(slotIdx) * (220.0 + 48.0))
                            y = baseY + Double(max(0, sortedRanks.count - 1 - rankIdx)) * (compactTree ? 130.0 : h + 72.0)
                            slotOffset += w + 32.0
                        }
                        autoGlobalNodes[node.id] = CanvasDSLRect(x: x, y: y, width: w, height: h)
                    }
                }
            }

            // Compute absolute rects for explicit groups first (top-down along explicit ancestor chains)
            let orderedGroups = topologicalOrderGroups(pageGroups)
            var explicitGroupAbs: [String: CanvasDSLRect] = [:]
            for g in orderedGroups {
                if let f = g.frame {
                    if let pid = g.parentGroupId, validGroupIds.contains(pid) {
                        if let pAbs = explicitGroupAbs[pid] {
                            explicitGroupAbs[g.id] = CanvasDSLRect(x: pAbs.x + f.x, y: pAbs.y + f.y, width: f.width, height: f.height)
                        }
                    } else {
                        explicitGroupAbs[g.id] = f
                    }
                }
            }

            // Compute global bounding boxes bottom-up for groups with frame == nil
            var autoGlobalGroups: [String: CanvasDSLRect] = [:]
            for g in orderedGroups.reversed() where g.frame == nil {
                var globalMembers: [CanvasDSLRect] = []
                for n in pageNodes where n.parentId == g.id {
                    if let gRect = autoGlobalNodes[n.id] {
                        globalMembers.append(gRect)
                    } else if n.parentId == nil, let f = n.frame {
                        globalMembers.append(f)
                    }
                }
                for sub in pageGroups where sub.parentGroupId == g.id {
                    if let subGlobal = autoGlobalGroups[sub.id] {
                        globalMembers.append(subGlobal)
                    }
                }

                // Also inspect any explicit-relative children inside this auto group
                let explicitRelChildren: [CanvasDSLRect] =
                    pageNodes.filter { $0.parentId == g.id }.compactMap(\.frame) +
                    pageGroups.filter { $0.parentGroupId == g.id }.compactMap(\.frame)
                let minReqW = (explicitRelChildren.map { $0.x + $0.width }.max() ?? 0) + 24.0
                let minReqH = (explicitRelChildren.map { $0.y + $0.height }.max() ?? 0) + 24.0

                if globalMembers.isEmpty {
                    autoGlobalGroups[g.id] = CanvasDSLRect(
                        x: 40,
                        y: 40,
                        width: max(300, minReqW),
                        height: max(180, minReqH)
                    )
                } else {
                    let minX = (globalMembers.map(\.x).min() ?? 40) - 24
                    let minY = (globalMembers.map(\.y).min() ?? 40) - 44
                    let maxX = (globalMembers.map { $0.x + $0.width }.max() ?? 340) + 24
                    let maxY = (globalMembers.map { $0.y + $0.height }.max() ?? 220) + 24
                    autoGlobalGroups[g.id] = CanvasDSLRect(
                        x: minX,
                        y: minY,
                        width: max(200, max(maxX - minX, minReqW)),
                        height: max(120, max(maxY - minY, minReqH))
                    )
                }
            }

            // Ensure all auto-computed top-level rects stay in positive canvas space (>= 40, >= 40)
            let allAutoRects = Array(autoGlobalNodes.values) + Array(autoGlobalGroups.values)
            if let minX = allAutoRects.map(\.x).min(), let minY = allAutoRects.map(\.y).min() {
                let shiftX = minX < 40 ? (40 - minX) : 0
                let shiftY = minY < 40 ? (40 - minY) : 0
                if shiftX != 0 || shiftY != 0 {
                    for (id, r) in autoGlobalNodes {
                        autoGlobalNodes[id] = CanvasDSLRect(x: r.x + shiftX, y: r.y + shiftY, width: r.width, height: r.height)
                    }
                    for (id, r) in autoGlobalGroups {
                        autoGlobalGroups[id] = CanvasDSLRect(x: r.x + shiftX, y: r.y + shiftY, width: r.width, height: r.height)
                    }
                }
            }

            // Store parent-relative coordinates for all groups and nodes
            var resolvedGroupGlobal: [String: CanvasDSLRect] = explicitGroupAbs
            for (id, r) in autoGlobalGroups {
                resolvedGroupGlobal[id] = r
            }
            // Resolve any explicit-frame child group whose parent was auto-laid-out
            for g in orderedGroups where resolvedGroupGlobal[g.id] == nil {
                let rel = g.frame ?? CanvasDSLRect(x: 24, y: 44, width: 240, height: 160)
                if let pid = g.parentGroupId, let pGlobal = resolvedGroupGlobal[pid] {
                    resolvedGroupGlobal[g.id] = CanvasDSLRect(x: pGlobal.x + rel.x, y: pGlobal.y + rel.y, width: rel.width, height: rel.height)
                } else {
                    resolvedGroupGlobal[g.id] = rel
                }
            }

            let finalizedGroups = pageGroups.map { g -> CanvasDSLGroup in
                var c = g
                if c.frame == nil, let gGlobal = autoGlobalGroups[g.id] {
                    if let pid = g.parentGroupId, validGroupIds.contains(pid), let pGlobal = resolvedGroupGlobal[pid] {
                        c.frame = CanvasDSLRect(
                            x: gGlobal.x - pGlobal.x,
                            y: gGlobal.y - pGlobal.y,
                            width: gGlobal.width,
                            height: gGlobal.height
                        )
                    } else {
                        c.frame = gGlobal
                    }
                }
                return c
            }

            let finalizedNodes = pageNodes.map { node -> CanvasDSLNode in
                var c = node
                if c.frame == nil {
                    if let rel = explicitGroupChildAutoFrame[node.id] {
                        c.frame = rel
                    } else if let nGlobal = autoGlobalNodes[node.id] {
                        if let pid = node.parentId, validGroupIds.contains(pid), let pGlobal = resolvedGroupGlobal[pid] {
                            c.frame = CanvasDSLRect(
                                x: nGlobal.x - pGlobal.x,
                                y: nGlobal.y - pGlobal.y,
                                width: nGlobal.width,
                                height: nGlobal.height
                            )
                        } else {
                            c.frame = nGlobal
                        }
                    } else {
                        c.frame = CanvasDSLRect(x: 80, y: 80, width: 180, height: 64)
                    }
                }
                return c
            }

            updatedNodes.append(contentsOf: finalizedNodes)
            updatedGroups.append(contentsOf: finalizedGroups)
        }

        copy.nodes = updatedNodes
        copy.groups = updatedGroups
        return copy
    }

    static func topologicalOrderGroups(_ groups: [CanvasDSLGroup]) -> [CanvasDSLGroup] {
        let groupMap = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var visited = Set<String>()
        var ordered: [CanvasDSLGroup] = []

        func visit(_ group: CanvasDSLGroup, stack: inout Set<String>) {
            guard !visited.contains(group.id) else { return }
            if let pid = group.parentGroupId, let parent = groupMap[pid], !stack.contains(pid) {
                stack.insert(group.id)
                visit(parent, stack: &stack)
                stack.remove(group.id)
            }
            if visited.insert(group.id).inserted {
                ordered.append(group)
            }
        }

        for g in groups {
            var stack = Set<String>()
            visit(g, stack: &stack)
        }
        return ordered
    }
}
