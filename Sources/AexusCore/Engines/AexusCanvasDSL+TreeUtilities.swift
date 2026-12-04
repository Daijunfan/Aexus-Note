import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    static func buildTreeChildrenIfMindmap(kind: CanvasDSLKind, flatNodes: [CanvasDSLNode]) -> [CanvasDSLNode] {
        guard kind == .mindmap else { return flatNodes }
        var childrenMap: [String: [CanvasDSLNode]] = [:]
        for node in flatNodes where node.parentId != nil {
            childrenMap[node.parentId!, default: []].append(node)
        }
        func attach(_ node: CanvasDSLNode) -> CanvasDSLNode {
            var copy = node
            copy.children = (childrenMap[node.id] ?? []).map(attach)
            return copy
        }
        return flatNodes.filter { $0.parentId == nil }.map(attach)
    }

    static func flattenNodesPreservingOrder(_ nodes: [CanvasDSLNode]) -> [CanvasDSLNode] {
        var out: [CanvasDSLNode] = []
        var seen = Set<String>()
        func visit(_ node: CanvasDSLNode) {
            if seen.insert(node.id).inserted {
                var flatCopy = node
                flatCopy.children = []
                out.append(flatCopy)
            }
            for child in node.children {
                visit(child)
            }
        }
        for n in nodes { visit(n) }
        return out
    }

    static func sanitizeIdentifier(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-.:"))
        let mapped = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(mapped)
        return str.isEmpty ? "id" : str
    }

    static func escapeQuotedString(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}
