import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    // MARK: - 2. Canonical Formatter

    public static func format(_ doc: CanvasDSLDocument) -> String {
        var lines: [String] = [
            "aexus-canvas v1",
            "kind: \(doc.kind.rawValue)",
            "title: \"\(escapeQuotedString(doc.title))\"",
            "direction: \(doc.direction.rawValue)"
        ]

        if doc.kind == .mindmap {
            if doc.structure != .mindMap {
                lines.append("structure: \(doc.structure.rawValue)")
            }
            if doc.themeId != "classicPaper" && !doc.themeId.isEmpty {
                lines.append("theme: \(doc.themeId)")
            }
            if doc.lineStyleRaw != "tapered" && !doc.lineStyleRaw.isEmpty {
                lines.append("lineStyle: \(doc.lineStyleRaw)")
            }
            if doc.branchColorModeRaw != "rainbow" && !doc.branchColorModeRaw.isEmpty {
                lines.append("branchColor: \(doc.branchColorModeRaw)")
            }
            if doc.numberingStyleRaw != "none" && !doc.numberingStyleRaw.isEmpty {
                lines.append("numbering: \(doc.numberingStyleRaw)")
            }
            lines.append("")

            let flatNodes = flattenNodesPreservingOrder(doc.nodes)
            let childrenByParent = Dictionary(grouping: flatNodes.filter { $0.parentId != nil }, by: { $0.parentId! })
            let roots = flatNodes.filter { $0.parentId == nil && !$0.isFloating }
            let floatings = flatNodes.filter { $0.parentId == nil && $0.isFloating }

            func emitMindMapBranch(_ node: CanvasDSLNode, depth: Int, isFloatingRoot: Bool) {
                let indent = String(repeating: "  ", count: depth)
                let attrText = formatNodeAttributes(node, isMindMap: true, includeIdInline: true)
                let suffix = attrText.isEmpty ? "" : " [\(attrText)]"
                if isFloatingRoot {
                    lines.append("\(indent)floating \"\(escapeQuotedString(node.title))\"\(suffix)")
                } else {
                    lines.append("\(indent)- \"\(escapeQuotedString(node.title))\"\(suffix)")
                }
                if !node.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let noteIndent = String(repeating: "  ", count: depth + 1)
                    for noteLine in node.noteText.components(separatedBy: "\n") {
                        lines.append("\(noteIndent)> \(noteLine)")
                    }
                }
                if let quote = node.quoteText, !quote.isEmpty {
                    let quoteIndent = String(repeating: "  ", count: depth + 1)
                    let pageAttr = node.sourcePageIndex.map { " [page:\($0)]" } ?? ""
                    lines.append("\(quoteIndent)>> \"\(escapeQuotedString(quote))\"\(pageAttr)")
                }
                for child in childrenByParent[node.id] ?? [] {
                    emitMindMapBranch(child, depth: depth + 1, isFloatingRoot: false)
                }
            }

            if let primaryRoot = roots.first {
                emitMindMapBranch(primaryRoot, depth: 0, isFloatingRoot: false)
                for extraRoot in roots.dropFirst() {
                    emitMindMapBranch(extraRoot, depth: 0, isFloatingRoot: false)
                }
            } else if let firstNode = flatNodes.first {
                emitMindMapBranch(firstNode, depth: 0, isFloatingRoot: false)
            }

            if !floatings.isEmpty {
                lines.append("")
                for fl in floatings {
                    emitMindMapBranch(fl, depth: 0, isFloatingRoot: true)
                }
            }

            if !doc.boundaries.isEmpty || !doc.summaries.isEmpty || !doc.edges.isEmpty {
                lines.append("")
                for b in doc.boundaries {
                    let nodeList = b.nodeIds.joined(separator: ", ")
                    var attrs = ["color:\(b.colorHex)", "dashed:\(b.isDashed ? "true" : "false")"]
                    if !b.rootNodeId.isEmpty {
                        attrs.insert("root:\(b.rootNodeId)", at: 0)
                    }
                    lines.append("boundary \(b.id) \"\(escapeQuotedString(b.title))\" nodes:[\(nodeList)] [\(attrs.joined(separator: ", "))]")
                }
                for s in doc.summaries {
                    let nodeList = s.targetNodeIds.joined(separator: ", ")
                    lines.append("summary \(s.id) \"\(escapeQuotedString(s.title))\" parent:\(s.parentNodeId) nodes:[\(nodeList)] [color:\(s.colorHex)]")
                }
                for e in doc.edges {
                    var attrs: [String] = []
                    if !e.id.isEmpty { attrs.append("id:\(e.id)") }
                    if let c = e.colorHex, !c.isEmpty { attrs.append("color:\(c)") }
                    attrs.append("dashed:\(e.isDashed ? "true" : "false")")
                    if let bx = e.bendX { attrs.append("bendX:\(formatNumber(bx))") }
                    if let by = e.bendY { attrs.append("bendY:\(formatNumber(by))") }
                    let attrPart = attrs.isEmpty ? "" : " [\(attrs.joined(separator: ", "))]"
                    let lblPart = e.label.isEmpty ? "" : " : \"\(escapeQuotedString(e.label))\""
                    lines.append("link \(e.sourceId) -> \(e.targetId)\(lblPart)\(attrPart)")
                }
            }
        } else {
            if !doc.themeId.isEmpty && doc.themeId != "classicPaper" {
                lines.append("theme: \(doc.themeId)")
            }
            lines.append("")

            let flatNodes = flattenNodesPreservingOrder(doc.nodes)
            let showPageBlocks = doc.pages.count > 1 || doc.pages.first.map { $0.id != "page-1" || $0.name != "Page-1" } == true

            func emitDiagramPage(pageId: String, baseDepth: Int) {
                let pageGroups = doc.groups.filter { ($0.pageId ?? doc.pages.first?.id ?? "page-1") == pageId }
                let pageNodes = flatNodes.filter { ($0.pageId ?? doc.pages.first?.id ?? "page-1") == pageId }
                let pageEdges = doc.edges.filter { ($0.pageId ?? doc.pages.first?.id ?? "page-1") == pageId }

                let childGroupsByParent = Dictionary(grouping: pageGroups.filter { $0.parentGroupId != nil }, by: { $0.parentGroupId! })
                let nodesByGroup = Dictionary(grouping: pageNodes.filter { $0.parentId != nil }, by: { $0.parentId! })

                func emitGroup(_ group: CanvasDSLGroup, depth: Int) {
                    let indent = String(repeating: "  ", count: depth)
                    let gAttrs = formatGroupAttributes(group)
                    let attrPart = gAttrs.isEmpty ? "" : " [\(gAttrs)]"
                    lines.append("\(indent)group \(group.id) \"\(escapeQuotedString(group.label))\"\(attrPart) {")
                    for subGroup in childGroupsByParent[group.id] ?? [] {
                        emitGroup(subGroup, depth: depth + 1)
                    }
                    for node in nodesByGroup[group.id] ?? [] {
                        emitDiagramNode(node, depth: depth + 1)
                    }
                    lines.append("\(indent)}")
                }

                func emitDiagramNode(_ node: CanvasDSLNode, depth: Int) {
                    let indent = String(repeating: "  ", count: depth)
                    let attrText = formatNodeAttributes(node, isMindMap: false, includeIdInline: false)
                    let attrPart = attrText.isEmpty ? "" : " [\(attrText)]"
                    lines.append("\(indent)node \(node.id) \"\(escapeQuotedString(node.title))\"\(attrPart)")
                }

                let groupIds = Set(pageGroups.map(\.id))
                for rootGroup in pageGroups where rootGroup.parentGroupId == nil || !groupIds.contains(rootGroup.parentGroupId!) {
                    emitGroup(rootGroup, depth: baseDepth)
                }
                for topNode in pageNodes where topNode.parentId == nil || !groupIds.contains(topNode.parentId!) {
                    emitDiagramNode(topNode, depth: baseDepth)
                }
                for edge in pageEdges {
                    let indent = String(repeating: "  ", count: baseDepth)
                    var attrs: [String] = []
                    if !edge.id.isEmpty { attrs.append("id:\(edge.id)") }
                    if let cellId = edge.cellId { attrs.append("cellId:\"\(escapeQuotedString(cellId))\"") }
                    if let arrow = edge.arrow, !arrow.isEmpty { attrs.append("arrow:\(arrow)") }
                    if let color = edge.colorHex, !color.isEmpty { attrs.append("color:\(color)") }
                    if edge.isDashed { attrs.append("dashed:true") }
                    if let styleRaw = edge.styleRaw, !styleRaw.isEmpty {
                        attrs.append("style:\"\(escapeQuotedString(styleRaw))\"")
                    }
                    let attrPart = attrs.isEmpty ? "" : " [\(attrs.joined(separator: ", "))]"
                    let lblPart = edge.label.isEmpty ? "" : " : \"\(escapeQuotedString(edge.label))\""
                    lines.append("\(indent)edge \(edge.sourceId) -> \(edge.targetId)\(lblPart)\(attrPart)")
                }
            }

            if showPageBlocks {
                for page in doc.pages {
                    let pageToken = sanitizeIdentifier(page.id) == page.id ? page.id : "\"\(escapeQuotedString(page.id))\""
                    lines.append("page \(pageToken) \"\(escapeQuotedString(page.name))\" {")
                    emitDiagramPage(pageId: page.id, baseDepth: 1)
                    lines.append("}")
                }
            } else {
                let pageId = doc.pages.first?.id ?? "page-1"
                emitDiagramPage(pageId: pageId, baseDepth: 0)
            }
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    // MARK: - 3. Structural Diff

    public static func diff(_ lhs: CanvasDSLDocument, _ rhs: CanvasDSLDocument) -> CanvasDSLDiff {
        var headerChanges: [String] = []
        if lhs.kind != rhs.kind { headerChanges.append("kind: \(lhs.kind.rawValue) -> \(rhs.kind.rawValue)") }
        if lhs.title != rhs.title { headerChanges.append("title: \"\(lhs.title)\" -> \"\(rhs.title)\"") }
        if lhs.direction != rhs.direction { headerChanges.append("direction: \(lhs.direction.rawValue) -> \(rhs.direction.rawValue)") }
        if lhs.structure != rhs.structure { headerChanges.append("structure: \(lhs.structure.rawValue) -> \(rhs.structure.rawValue)") }
        if lhs.themeId != rhs.themeId { headerChanges.append("theme: \(lhs.themeId) -> \(rhs.themeId)") }
        if lhs.lineStyleRaw != rhs.lineStyleRaw { headerChanges.append("lineStyle: \(lhs.lineStyleRaw) -> \(rhs.lineStyleRaw)") }
        if lhs.branchColorModeRaw != rhs.branchColorModeRaw { headerChanges.append("branchColor: \(lhs.branchColorModeRaw) -> \(rhs.branchColorModeRaw)") }
        if lhs.numberingStyleRaw != rhs.numberingStyleRaw { headerChanges.append("numbering: \(lhs.numberingStyleRaw) -> \(rhs.numberingStyleRaw)") }

        let lhsNodes = Dictionary(flattenNodesPreservingOrder(lhs.nodes).map { ($0.id, normalizedNodeForDiff($0)) }, uniquingKeysWith: { first, _ in first })
        let rhsNodes = Dictionary(flattenNodesPreservingOrder(rhs.nodes).map { ($0.id, normalizedNodeForDiff($0)) }, uniquingKeysWith: { first, _ in first })
        let addedNodeIds = rhsNodes.keys.filter { lhsNodes[$0] == nil }.sorted()
        let removedNodeIds = lhsNodes.keys.filter { rhsNodes[$0] == nil }.sorted()
        let modifiedNodeIds = lhsNodes.keys.filter { id in
            guard let r = rhsNodes[id], let l = lhsNodes[id] else { return false }
            return l != r
        }.sorted()

        let lhsGroups = Dictionary(lhs.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rhsGroups = Dictionary(rhs.groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let addedGroupIds = rhsGroups.keys.filter { lhsGroups[$0] == nil }.sorted()
        let removedGroupIds = lhsGroups.keys.filter { rhsGroups[$0] == nil }.sorted()
        let modifiedGroupIds = lhsGroups.keys.filter { id in
            guard let r = rhsGroups[id], let l = lhsGroups[id] else { return false }
            return l != r
        }.sorted()

        let lhsEdges = Dictionary(lhs.edges.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rhsEdges = Dictionary(rhs.edges.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let addedEdgeIds = rhsEdges.keys.filter { lhsEdges[$0] == nil }.sorted()
        let removedEdgeIds = lhsEdges.keys.filter { rhsEdges[$0] == nil }.sorted()
        let modifiedEdgeIds = lhsEdges.keys.filter { id in
            guard let r = rhsEdges[id], let l = lhsEdges[id] else { return false }
            return l != r
        }.sorted()

        var annotationChanges: [String] = []
        let lhsBoundaries = Dictionary(lhs.boundaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rhsBoundaries = Dictionary(rhs.boundaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in rhsBoundaries.keys.sorted() where lhsBoundaries[id] == nil {
            annotationChanges.append("+ boundary \(id)")
        }
        for id in lhsBoundaries.keys.sorted() where rhsBoundaries[id] == nil {
            annotationChanges.append("- boundary \(id)")
        }
        for id in lhsBoundaries.keys.sorted() where rhsBoundaries[id] != nil && lhsBoundaries[id] != rhsBoundaries[id] {
            annotationChanges.append("~ boundary \(id)")
        }

        let lhsSummaries = Dictionary(lhs.summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rhsSummaries = Dictionary(rhs.summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in rhsSummaries.keys.sorted() where lhsSummaries[id] == nil {
            annotationChanges.append("+ summary \(id)")
        }
        for id in lhsSummaries.keys.sorted() where rhsSummaries[id] == nil {
            annotationChanges.append("- summary \(id)")
        }
        for id in lhsSummaries.keys.sorted() where rhsSummaries[id] != nil && lhsSummaries[id] != rhsSummaries[id] {
            annotationChanges.append("~ summary \(id)")
        }

        return CanvasDSLDiff(
            headerChanges: headerChanges,
            addedNodeIds: addedNodeIds,
            removedNodeIds: removedNodeIds,
            modifiedNodeIds: modifiedNodeIds,
            addedGroupIds: addedGroupIds,
            removedGroupIds: removedGroupIds,
            modifiedGroupIds: modifiedGroupIds,
            addedEdgeIds: addedEdgeIds,
            removedEdgeIds: removedEdgeIds,
            modifiedEdgeIds: modifiedEdgeIds,
            annotationChanges: annotationChanges
        )
    }

    private static func normalizedNodeForDiff(_ node: CanvasDSLNode) -> CanvasDSLNode {
        var copy = node
        copy.children = []
        copy.labels = node.labels.sorted()
        return copy
    }

    private static func formatNodeAttributes(
        _ node: CanvasDSLNode,
        isMindMap: Bool,
        includeIdInline: Bool
    ) -> String {
        var attrs: [String] = []
        if includeIdInline {
            attrs.append("id:\(node.id)")
        }
        if let shape = node.shape, !shape.isEmpty { attrs.append("shape:\(shape)") }
        if let color = node.colorHex, !color.isEmpty { attrs.append("color:\(color)") }
        if let fill = node.fillHex, !fill.isEmpty { attrs.append("fill:\(fill)") }
        if let stroke = node.strokeHex, !stroke.isEmpty { attrs.append("stroke:\(stroke)") }
        if let fontColor = node.fontColorHex, !fontColor.isEmpty { attrs.append("fontColor:\(fontColor)") }
        if let marker = node.marker { attrs.append("marker:\(marker.rawValue)") }
        if let sticker = node.stickerRaw, !sticker.isEmpty { attrs.append("sticker:\"\(escapeQuotedString(sticker))\"") }
        for lbl in node.labels.sorted() {
            if lbl.contains(",") || lbl.contains(" ") || lbl.contains(":") {
                attrs.append("tag:\"\(escapeQuotedString(lbl))\"")
            } else {
                attrs.append("tag:\(lbl)")
            }
        }
        if node.isCollapsed { attrs.append("collapsed:true") }
        if node.preferredSide != .auto { attrs.append("side:\(node.preferredSide.rawValue)") }
        if let url = node.hyperlinkURL, !url.isEmpty { attrs.append("url:\"\(escapeQuotedString(url))\"") }
        if let latex = node.equationLatex, !latex.isEmpty { attrs.append("latex:\"\(escapeQuotedString(latex))\"") }
        if let callout = node.calloutText, !callout.isEmpty { attrs.append("callout:\"\(escapeQuotedString(callout))\"") }

        if let sched = node.schedule {
            if let s = sched.startDateISO, !s.isEmpty { attrs.append("start:\(s)") }
            if let e = sched.endDateISO, !e.isEmpty { attrs.append("end:\(e)") }
            if let p = sched.progress { attrs.append("progress:\(p)") }
            if let a = sched.assignee, !a.isEmpty { attrs.append("assignee:\"\(escapeQuotedString(a))\"") }
            if sched.isMilestone { attrs.append("milestone:true") }
        }

        if let noteTitle = node.linkedNoteTitle, let noteId = node.linkedNoteId {
            attrs.append("\(formatNoteTitleAttribute(noteTitle)) | noteId:\(noteId.uuidString)")
        } else if let noteId = node.linkedNoteId {
            attrs.append("noteId:\(noteId.uuidString)")
        } else if let noteTitle = node.linkedNoteTitle, !noteTitle.isEmpty {
            attrs.append(formatNoteTitleAttribute(noteTitle))
        }
        if let sdoc = node.linkedStudyDocumentId { attrs.append("studyDocId:\(sdoc.uuidString)") }
        if let ex = node.linkedStudyExcerptId { attrs.append("excerptId:\(ex.uuidString)") }
        if let bp = node.linkedBlockPageId { attrs.append("blockPageId:\(bp.uuidString)") }

        if let frame = node.frame {
            attrs.append("x:\(formatNumber(frame.x))")
            attrs.append("y:\(formatNumber(frame.y))")
            if !isMindMap {
                attrs.append("w:\(formatNumber(frame.width))")
                attrs.append("h:\(formatNumber(frame.height))")
            }
        }
        if let style = node.styleRaw, !style.isEmpty {
            attrs.append("style:\"\(escapeQuotedString(style))\"")
        }
        if !isMindMap, let cellId = node.cellId {
            attrs.append("cellId:\"\(escapeQuotedString(cellId))\"")
        }
        return attrs.joined(separator: ", ")
    }

    private static func formatGroupAttributes(_ group: CanvasDSLGroup) -> String {
        var attrs: [String] = []
        if let frame = group.frame {
            attrs.append("x:\(formatNumber(frame.x))")
            attrs.append("y:\(formatNumber(frame.y))")
            attrs.append("w:\(formatNumber(frame.width))")
            attrs.append("h:\(formatNumber(frame.height))")
        }
        if let fill = group.fillHex, !fill.isEmpty { attrs.append("fill:\(fill)") }
        if let stroke = group.strokeHex, !stroke.isEmpty { attrs.append("stroke:\(stroke)") }
        if let style = group.styleRaw, !style.isEmpty {
            attrs.append("style:\"\(escapeQuotedString(style))\"")
        }
        if let cellId = group.cellId {
            attrs.append("cellId:\"\(escapeQuotedString(cellId))\"")
        }
        return attrs.joined(separator: ", ")
    }

    private static func formatNoteTitleAttribute(_ title: String) -> String {
        if title.contains("]]") || title.hasSuffix("]") || title.contains("\n") || title.contains("\"") {
            return "note:\"\(escapeQuotedString(title))\""
        }
        return "note:[[\(title)]]"
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value.rounded()))
        }
        return String(format: "%.2f", value)
    }
}
