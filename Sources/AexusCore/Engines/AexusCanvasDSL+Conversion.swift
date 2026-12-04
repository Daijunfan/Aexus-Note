import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    // MARK: - 7. Cross-Kind Conversion (MindMap <-> Diagram)

    public static func convert(_ doc: CanvasDSLDocument, to targetKind: CanvasDSLKind) -> CanvasDSLDocument {
        if doc.kind == targetKind { return doc }

        switch (doc.kind, targetKind) {
        case (.mindmap, .diagram):
            let flat = flattenNodesPreservingOrder(doc.nodes)
            var diagramNodes: [CanvasDSLNode] = []
            var diagramEdges: [CanvasDSLEdge] = []
            let branchTerminals: String
            switch doc.direction {
            case .LR: branchTerminals = "exitX=1;exitY=0.5;entryX=0;entryY=0.5;"
            case .RL: branchTerminals = "exitX=0;exitY=0.5;entryX=1;entryY=0.5;"
            case .TB: branchTerminals = "exitX=0.5;exitY=1;entryX=0.5;entryY=0;"
            case .BT: branchTerminals = "exitX=0.5;exitY=0;entryX=0.5;entryY=1;"
            }

            for var node in flat {
                let parentId = node.parentId
                node.parentId = nil
                node.children = []
                node.frame = nil
                if node.shape == nil { node.shape = "roundedRect" }
                if node.fillHex == nil, let color = node.colorHex {
                    node.fillHex = lightenHex(color)
                    node.strokeHex = color
                }
                if node.styleRaw == nil {
                    node.styleRaw = resolveDrawioNodeStyle(node, fontSize: 15)
                }
                node.pageId = "page-1"
                diagramNodes.append(node)

                if let pid = parentId {
                    var edge = CanvasDSLEdge(
                        id: "tree_e\(diagramEdges.count + 1)",
                        sourceId: pid,
                        targetId: node.id,
                        colorHex: node.strokeHex ?? node.colorHex,
                        arrow: "block",
                        pageId: "page-1"
                    )
                    edge.styleRaw = resolveDrawioEdgeStyle(edge) + branchTerminals
                    diagramEdges.append(edge)
                }
            }

            let branchIds = Set(diagramEdges.map(\.id))
            for rel in doc.edges {
                var copy = rel
                copy.pageId = "page-1"
                diagramEdges.append(copy)
            }

            var groupByNodeId: [String: String] = [:]
            let diagramGroups: [CanvasDSLGroup] = doc.boundaries.map { b in
                let gid = "grp_\(b.id)"
                for nid in b.nodeIds where groupByNodeId[nid] == nil {
                    groupByNodeId[nid] = gid
                }
                return CanvasDSLGroup(
                    id: gid,
                    label: b.title,
                    fillHex: lightenHex(b.colorHex),
                    strokeHex: b.colorHex,
                    pageId: "page-1"
                )
            }
            for idx in diagramNodes.indices {
                if let gid = groupByNodeId[diagramNodes[idx].id] {
                    diagramNodes[idx].parentId = gid
                }
            }

            let diagram = CanvasDSLDocument(
                version: 1,
                kind: .diagram,
                title: doc.title,
                direction: doc.direction,
                structure: doc.structure,
                themeId: doc.themeId,
                nodes: diagramNodes,
                groups: diagramGroups,
                edges: diagramEdges,
                pages: [DrawioPageSummary(id: "page-1", name: doc.title, index: 0)],
                linkedNoteId: doc.linkedNoteId,
                linkedStudyDocId: doc.linkedStudyDocId
            )
            return resolveDiagramLayout(diagram, rankEdges: branchIds)

        case (.diagram, .mindmap):
            let flat = flattenNodesPreservingOrder(doc.nodes)
            guard !flat.isEmpty else {
                let root = CanvasDSLNode(id: "root", title: doc.title)
                return CanvasDSLDocument(kind: .mindmap, title: doc.title, nodes: [root])
            }

            // Build spanning forest from diagram edges + groups
            let nodeIds = Set(flat.map(\.id))
            var inDegree: [String: Int] = Dictionary(flat.map { ($0.id, 0) }, uniquingKeysWith: { first, _ in first })
            var outgoing: [String: [CanvasDSLEdge]] = [:]
            for edge in doc.edges where !edge.isDashed && nodeIds.contains(edge.sourceId) && nodeIds.contains(edge.targetId) && edge.sourceId != edge.targetId {
                outgoing[edge.sourceId, default: []].append(edge)
                inDegree[edge.targetId, default: 0] += 1
            }

            let rootCandidates = flat.filter { (inDegree[$0.id] ?? 0) == 0 }
            let primaryRoot = rootCandidates.first ?? flat[0]

            var parentOf: [String: String] = [:]
            var usedTreeEdges = Set<String>()
            var visited = Set<String>([primaryRoot.id])
            func traverse(from start: String) {
                var queue = [start]
                var index = 0
                while index < queue.count {
                    let cur = queue[index]
                    index += 1
                    for edge in outgoing[cur] ?? [] where visited.insert(edge.targetId).inserted {
                        parentOf[edge.targetId] = cur
                        usedTreeEdges.insert(edge.id)
                        queue.append(edge.targetId)
                    }
                }
            }
            traverse(from: primaryRoot.id)

            // Attach remaining unreachable components or group nodes cleanly under primaryRoot
            for node in flat where node.id != primaryRoot.id && parentOf[node.id] == nil {
                parentOf[node.id] = primaryRoot.id
                visited.insert(node.id)
                traverse(from: node.id)
            }

            let mmNodes: [CanvasDSLNode] = flat.map { raw in
                var copy = raw
                copy.parentId = raw.id == primaryRoot.id ? nil : parentOf[raw.id]
                copy.frame = nil
                copy.styleRaw = nil
                copy.pageId = nil
                copy.cellId = nil
                copy.colorHex = raw.strokeHex ?? raw.colorHex ?? raw.fillHex
                copy.children = []
                return copy
            }

            let relEdges = doc.edges.filter { edge in
                !usedTreeEdges.contains(edge.id)
                    && nodeIds.contains(edge.sourceId)
                    && nodeIds.contains(edge.targetId)
                    && edge.sourceId != edge.targetId
            }.map { edge -> CanvasDSLEdge in
                var copy = edge
                copy.isDashed = true
                copy.pageId = nil
                copy.cellId = nil
                return copy
            }

            // Preserve Diagram groups as MindMap boundaries when group members exist
            let groupParentById = Dictionary(doc.groups.map { ($0.id, $0.parentGroupId) }, uniquingKeysWith: { first, _ in first })
            func isNode(_ node: CanvasDSLNode, insideGroup groupId: String) -> Bool {
                var cur = node.parentId
                var visited = Set<String>()
                while let gid = cur, visited.insert(gid).inserted {
                    if gid == groupId { return true }
                    cur = groupParentById[gid] ?? nil
                }
                return false
            }
            var usedBoundaryIds = Set<String>()
            let mmBoundaries: [CanvasDSLBoundary] = doc.groups.compactMap { group in
                let members = flat.filter { isNode($0, insideGroup: group.id) }.map(\.id)
                guard let rootId = members.first else { return nil }
                var bid = "b_\(sanitizeIdentifier(group.id))"
                while !usedBoundaryIds.insert(bid).inserted {
                    bid += "_1"
                }
                return CanvasDSLBoundary(
                    id: bid,
                    rootNodeId: rootId,
                    nodeIds: members,
                    title: group.label,
                    colorHex: group.strokeHex ?? group.fillHex ?? "#3B82F6",
                    isDashed: true
                )
            }

            return CanvasDSLDocument(
                version: 1,
                kind: .mindmap,
                title: doc.title,
                direction: doc.direction,
                structure: doc.structure,
                themeId: doc.themeId,
                nodes: buildTreeChildrenIfMindmap(kind: .mindmap, flatNodes: mmNodes),
                groups: [],
                edges: relEdges,
                boundaries: mmBoundaries,
                pages: [DrawioPageSummary(id: "page-1", name: doc.title, index: 0)],
                linkedNoteId: doc.linkedNoteId,
                linkedStudyDocId: doc.linkedStudyDocId
            )

        default:
            return doc
        }
    }

    private static func lightenHex(_ hex: String) -> String {
        guard hex.hasPrefix("#"), hex.count == 7 else { return "#F8FAFC" }
        return "#F8FAFC"
    }
}
